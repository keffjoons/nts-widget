import Foundation

struct NTSNowPlaying: Sendable, Equatable {
    var nts1Title: String?
    var nts2Title: String?
    var nts1Location: String?
    var nts2Location: String?
    var nts1End: Date?
    var nts2End: Date?
    var nts1NextTitle: String?
    var nts2NextTitle: String?
    var nts1NextStart: Date?
    var nts2NextStart: Date?

    static let empty = NTSNowPlaying()
}

protocol NTSLiveMetadataFetching: Sendable {
    func fetchNowPlaying() async throws -> NTSNowPlaying
}

struct NTSLiveMetadataService: NTSLiveMetadataFetching {
    private let url: URL
    private let session: URLSession

    init(
        url: URL = AppConstants.ntsLiveAPIURL,
        session: URLSession = .shared
    ) {
        self.url = url
        self.session = session
    }

    /// The live-metadata request, built so it cannot be answered from a cache.
    ///
    /// The API responds with `Cache-Control: public, max-age=900`, so
    /// `URLSession.shared` will happily replay a previous body — observed in
    /// practice serving a 40-minute-old show title from
    /// `~/Library/Caches/com.calebsmiler.NTSWidget/fsCachedData`, which is how a
    /// finished show kept showing in the widget. "Now playing" must never come
    /// from a cache.
    ///
    /// Note this only defeats the *local* cache; the endpoint also sits behind
    /// CloudFront (`x-cache: Hit from cloudfront`), so the origin's own value
    /// can still lag by up to its max-age. Nothing client-side can fix that.
    func makeRequest() -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return request
    }

    func fetchNowPlaying() async throws -> NTSNowPlaying {
        let request = makeRequest()

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(LiveResponse.self, from: data)

        var result = NTSNowPlaying.empty
        for channel in decoded.results {
            // Prefer embeds.details.name (show's own casing) over broadcast_title
            // (which NTS shouts in caps), matching joeparkerrees/nts.
            let nowTitle = (channel.now.showName ?? channel.now.broadcastTitle)
                .map { $0.decodingHTMLEntities() }
            let nextTitle = (channel.next?.showName ?? channel.next?.broadcastTitle)
                .map { $0.decodingHTMLEntities() }

            switch channel.channelName {
            case "1":
                result.nts1Title = nowTitle
                result.nts1Location = channel.now.location
                result.nts1End = channel.now.end
                result.nts1NextTitle = nextTitle
                result.nts1NextStart = channel.next?.start
            case "2":
                result.nts2Title = nowTitle
                result.nts2Location = channel.now.location
                result.nts2End = channel.now.end
                result.nts2NextTitle = nextTitle
                result.nts2NextStart = channel.next?.start
            default:
                continue
            }
        }

        return result
    }
}

// MARK: - HTML entity decoding

extension String {
    /// Decodes the HTML entities the NTS API embeds in show titles, e.g.
    /// `GOD&#039;S WAITING ROOM` -> `GOD'S WAITING ROOM`.
    ///
    /// Deliberately hand-rolled rather than using `NSAttributedString`'s HTML
    /// importer: that pulls in WebKit, must run on the main thread, and is far
    /// too heavy for a metadata fetch feeding a widget. This covers numeric
    /// entities (decimal and hex) plus the named ones that occur in practice.
    ///
    /// Single-pass by design — output is never re-scanned, so a title that
    /// legitimately contains an ampersand (`AT&amp;T` -> `AT&T`) cannot be
    /// mangled by a second decode round.
    func decodingHTMLEntities() -> String {
        guard contains("&") else {
            return self
        }

        // Longest body we support ("#x1F3B5") plus slack.
        let maxEntityLength = 10

        var output = ""
        output.reserveCapacity(count)

        var index = startIndex
        while index < endIndex {
            let character = self[index]
            guard character == "&" else {
                output.append(character)
                index = self.index(after: index)
                continue
            }

            let searchEnd = self.index(index, offsetBy: maxEntityLength + 1, limitedBy: endIndex) ?? endIndex
            let bodyStart = self.index(after: index)

            guard bodyStart < endIndex,
                  let semicolon = self[bodyStart..<searchEnd].firstIndex(of: ";"),
                  let decoded = Self.decodeHTMLEntityBody(String(self[bodyStart..<semicolon])) else {
                output.append(character)
                index = self.index(after: index)
                continue
            }

            output.append(decoded)
            index = self.index(after: semicolon)
        }

        return output
    }

    private static func decodeHTMLEntityBody(_ body: String) -> String? {
        if body.isEmpty {
            return nil
        }

        if body.hasPrefix("#") {
            let digits = body.dropFirst()
            let scalarValue: UInt32?

            if digits.first == "x" || digits.first == "X" {
                scalarValue = UInt32(digits.dropFirst(), radix: 16)
            } else {
                scalarValue = UInt32(digits, radix: 10)
            }

            guard let scalarValue, let scalar = Unicode.Scalar(scalarValue) else {
                return nil
            }

            return String(Character(scalar))
        }

        return namedHTMLEntities[body.lowercased()]
    }

    private static let namedHTMLEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": "\u{00A0}",
        "ndash": "–",
        "mdash": "—",
        "hellip": "…",
        "lsquo": "‘",
        "rsquo": "’",
        "ldquo": "“",
        "rdquo": "”",
        "eacute": "é",
        "egrave": "è",
        "agrave": "à",
        "ouml": "ö",
        "uuml": "ü",
        "auml": "ä",
        "ccedil": "ç",
        "ntilde": "ñ"
    ]
}


// MARK: - DTOs
//
// Shape matches nts.live's /api/v2/live, decoded the same way as joeparkerrees/nts:
// embeds may be an object or an empty array; prefer details.name for casing.

private struct LiveResponse: Decodable {
    let results: [Channel]
}

private struct Channel: Decodable {
    let channelName: String
    let now: Broadcast
    let next: Broadcast?

    enum CodingKeys: String, CodingKey {
        case channelName = "channel_name"
        case now, next
    }
}

private struct Broadcast: Decodable {
    let broadcastTitle: String?
    let start: Date?
    let end: Date?
    let location: String?
    let showName: String?

    enum CodingKeys: String, CodingKey {
        case broadcastTitle = "broadcast_title"
        case startTimestamp = "start_timestamp"
        case endTimestamp = "end_timestamp"
        case embeds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        broadcastTitle = try container.decodeIfPresent(String.self, forKey: .broadcastTitle)
        start = try container.decodeIfPresent(Date.self, forKey: .startTimestamp)
        end = try container.decodeIfPresent(Date.self, forKey: .endTimestamp)

        // embeds is an object when NTS has episode details, and an empty array otherwise.
        let details = try? container.decodeIfPresent(Embeds.self, forKey: .embeds)
        showName = details?.details?.name
        location = details?.details?.locationLong
    }
}

private struct Embeds: Decodable {
    let details: Details?

    init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        details = try? container?.decodeIfPresent(Details.self, forKey: .details)
    }

    enum CodingKeys: String, CodingKey { case details }
}

private struct Details: Decodable {
    let name: String?
    let locationLong: String?

    enum CodingKeys: String, CodingKey {
        case name
        case locationLong = "location_long"
    }
}

import Foundation

struct RebroadcastTrack: Codable, Equatable, Sendable {
    static let gapGrace: TimeInterval = 180

    var artist: String
    var title: String
    var start: Date
    var end: Date?

    static func activeTrack(in tracks: [Self], at now: Date) -> Self? {
        guard let latest = tracks.lazy.filter({ $0.start <= now }).max(by: { $0.start < $1.start }) else {
            return nil
        }
        if let end = latest.end, now >= end.addingTimeInterval(gapGrace) { return nil }
        return latest
    }

    static func transitionDates(
        in tracks: [Self],
        from now: Date,
        horizon: TimeInterval = 30 * 60,
        limit: Int = 11
    ) -> [Date] {
        guard limit > 0 else { return [] }

        let cutoff = now.addingTimeInterval(horizon)
        let byStart = Dictionary(tracks.map { ($0.start, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = byStart.values.sorted { $0.start < $1.start }
        var dates: Set<Date> = []
        for (index, track) in ordered.enumerated() {
            if track.start > cutoff { break }
            if track.start > now { dates.insert(track.start) }
            if let clearDate = track.end?.addingTimeInterval(gapGrace), clearDate > now, clearDate <= cutoff,
               index + 1 == ordered.count || clearDate < ordered[index + 1].start {
                dates.insert(clearDate)
            }
        }
        return Array(dates.sorted().prefix(limit))
    }

    static func normalized(_ tracks: [Self]) -> [Self] {
        tracks.compactMap { track -> Self? in
            var track = track
            track.artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            track.title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return track.artist.isEmpty && track.title.isEmpty ? nil : track
        }
        .sorted { $0.start < $1.start }
    }
}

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
    var nts1Tracks: [RebroadcastTrack] = []
    var nts2Tracks: [RebroadcastTrack] = []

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
        uncachedRequest(url)
    }

    private func uncachedRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return request
    }

    func fetchNowPlaying() async throws -> NTSNowPlaying {
        let data = try await responseData(for: makeRequest())
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(LiveResponse.self, from: data)
        async let nts1Tracks = fetchTracks(for: decoded.results.last { $0.channelName == "1" }?.now)
        async let nts2Tracks = fetchTracks(for: decoded.results.last { $0.channelName == "2" }?.now)

        var result = NTSNowPlaying.empty
        for channel in decoded.results {
            let nowTitle = channel.now.displayTitle
            let nextTitle = channel.next?.displayTitle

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

        (result.nts1Tracks, result.nts2Tracks) = await (nts1Tracks, nts2Tracks)
        return result
    }

    private func fetchTracks(for broadcast: Broadcast?) async -> [RebroadcastTrack] {
        guard let start = broadcast?.start, let href = broadcast?.tracklistHref, !href.isEmpty,
              let tracklistURL = URL(string: href, relativeTo: url)?.absoluteURL,
              let host = tracklistURL.host,
              tracklistURL.scheme == "https" || (tracklistURL.scheme == "http" && host == url.host),
              let data = try? await responseData(for: uncachedRequest(tracklistURL)),
              let tracklist = try? JSONDecoder().decode(TracklistResponse.self, from: data) else { return [] }

        return RebroadcastTrack.normalized(tracklist.results.compactMap { $0.track(broadcastStart: start) })
    }

    private func responseData(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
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
    let tracklistHref: String?

    var displayTitle: String? {
        guard let title = (showName ?? broadcastTitle)?.decodingHTMLEntities()
            .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        // Keep the episode's original casing and the schedule's rebroadcast marker.
        let isRebroadcast = broadcastTitle?.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("(R)") == true
        return isRebroadcast && !title.hasSuffix("(R)")
            ? "\(title) (R)"
            : title
    }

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
        tracklistHref = details?.details?.links.first { $0.rel == "tracklist" }?.href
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
    let links: [Link]

    enum CodingKeys: String, CodingKey {
        case name, links
        case locationLong = "location_long"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        locationLong = try container.decodeIfPresent(String.self, forKey: .locationLong)
        links = (try? container.decode([Link].self, forKey: .links)) ?? []
    }

    struct Link: Decodable {
        let rel: String?
        let href: String?
    }
}

private struct TracklistResponse: Decodable {
    let results: [Item]

    struct Item: Decodable {
        let artist: String?
        let title: String?
        let offset: TimeInterval?
        let duration: TimeInterval?
        let offsetEstimate: TimeInterval?
        let durationEstimate: TimeInterval?

        enum CodingKeys: String, CodingKey {
            case artist, title, offset, duration
            case offsetEstimate = "offset_estimate"
            case durationEstimate = "duration_estimate"
        }

        func track(broadcastStart: Date) -> RebroadcastTrack? {
            guard let effectiveOffset = offset ?? offsetEstimate, effectiveOffset >= 0 else { return nil }
            let start = broadcastStart.addingTimeInterval(effectiveOffset)
            let end = (duration ?? durationEstimate).flatMap { $0 > 0 ? start.addingTimeInterval($0) : nil }
            return RebroadcastTrack(
                artist: artist?.decodingHTMLEntities() ?? "",
                title: title?.decodingHTMLEntities() ?? "",
                start: start,
                end: end
            )
        }
    }
}

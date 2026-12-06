import XCTest
@testable import NTSWidgetHost

final class HTMLEntityDecodingTests: XCTestCase {
    /// The exact title the NTS API served while this was being fixed; it was
    /// reaching the widget as "GOD&#039;S WAITING ROOM W/ DAVID HOLMES".
    func testDecodesTheRealWorldApostropheCase() {
        XCTAssertEqual(
            "GOD&#039;S WAITING ROOM W/ DAVID HOLMES".decodingHTMLEntities(),
            "GOD'S WAITING ROOM W/ DAVID HOLMES"
        )
    }

    func testDecodesDecimalHexAndNamedForms() {
        XCTAssertEqual("&#039;".decodingHTMLEntities(), "'")
        XCTAssertEqual("&#39;".decodingHTMLEntities(), "'")
        XCTAssertEqual("&#x27;".decodingHTMLEntities(), "'")
        XCTAssertEqual("&#X27;".decodingHTMLEntities(), "'")
        XCTAssertEqual("&apos;".decodingHTMLEntities(), "'")
        XCTAssertEqual("&quot;a&quot;".decodingHTMLEntities(), "\"a\"")
        XCTAssertEqual("&rsquo;".decodingHTMLEntities(), "’")
        XCTAssertEqual("&hellip;".decodingHTMLEntities(), "…")
        XCTAssertEqual("Jos&eacute;".decodingHTMLEntities(), "José")
    }

    func testNamedEntitiesAreCaseInsensitive() {
        XCTAssertEqual("&AMP;".decodingHTMLEntities(), "&")
        XCTAssertEqual("&Quot;".decodingHTMLEntities(), "\"")
    }

    /// Decoding is single-pass, so a decoded ampersand must not be re-read as
    /// the start of another entity.
    func testDecodedAmpersandIsNotRescanned() {
        XCTAssertEqual("AT&amp;T".decodingHTMLEntities(), "AT&T")
        XCTAssertEqual("&amp;#039;".decodingHTMLEntities(), "&#039;")
    }

    func testLeavesPlainTextAndUnknownOrMalformedEntitiesAlone() {
        XCTAssertEqual("SKYAPNEA w/ Memotone".decodingHTMLEntities(), "SKYAPNEA w/ Memotone")
        XCTAssertEqual("Rock & Roll".decodingHTMLEntities(), "Rock & Roll")
        XCTAssertEqual("&notarealentity;".decodingHTMLEntities(), "&notarealentity;")
        XCTAssertEqual("&".decodingHTMLEntities(), "&")
        XCTAssertEqual("&;".decodingHTMLEntities(), "&;")
        XCTAssertEqual("&#;".decodingHTMLEntities(), "&#;")
        XCTAssertEqual("&#xZZ;".decodingHTMLEntities(), "&#xZZ;")
        // No terminating semicolon within the lookahead window.
        XCTAssertEqual("&#039 missing".decodingHTMLEntities(), "&#039 missing")
        XCTAssertEqual("100% &#037; done".decodingHTMLEntities(), "100% % done")
    }

    func testHandlesMultipleEntitiesAndAdjacentText() {
        XCTAssertEqual(
            "A&#039;B&#039;C".decodingHTMLEntities(),
            "A'B'C"
        )
        XCTAssertEqual(
            "&lt;b&gt;LOUD&lt;/b&gt;".decodingHTMLEntities(),
            "<b>LOUD</b>"
        )
    }

    /// Out-of-range scalars must not crash or produce garbage.
    func testRejectsInvalidScalars() {
        XCTAssertEqual("&#xD800;".decodingHTMLEntities(), "&#xD800;")   // surrogate
        XCTAssertEqual("&#99999999;".decodingHTMLEntities(), "&#99999999;")
    }

    func testDecodesNonBMPScalar() {
        XCTAssertEqual("&#x1F3B5;".decodingHTMLEntities(), "🎵")
    }
}

final class NTSLiveMetadataRequestTests: XCTestCase {
    /// "Now playing" must never be answered from a cache: the API sends
    /// `Cache-Control: max-age=900`, and URLSession.shared was observed
    /// replaying a 40-minute-old show title into the widget.
    func testRequestBypassesTheLocalCache() {
        let request = NTSLiveMetadataService().makeRequest()

        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache")
    }

    func testRequestTargetsTheLiveEndpointWithATimeout() {
        let request = NTSLiveMetadataService().makeRequest()

        XCTAssertEqual(request.url, AppConstants.ntsLiveAPIURL)
        XCTAssertEqual(request.timeoutInterval, 5)
    }
}

final class RebroadcastTrackTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func track(_ start: TimeInterval, end: TimeInterval? = nil) -> RebroadcastTrack {
        RebroadcastTrack(
            artist: "",
            title: "\(start)",
            start: now.addingTimeInterval(start),
            end: end.map { now.addingTimeInterval($0) }
        )
    }

    func testActiveTrackClearsAfterGraceWithoutRevivingAnOlderTrack() {
        let early = track(0, end: 100)
        let overlap = track(10, end: 20)
        let last = track(201)
        let tracks = [last, early, overlap]

        XCTAssertNil(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(-1)))
        XCTAssertEqual(RebroadcastTrack.activeTrack(in: tracks, at: now), early)
        XCTAssertEqual(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(10)), overlap)
        XCTAssertEqual(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(20)), overlap)
        XCTAssertEqual(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(199)), overlap)
        XCTAssertNil(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(200)))
        XCTAssertEqual(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(201)), last)
        XCTAssertEqual(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(900)), last)
    }

    func testActiveTrackHoldsUntilNextStartForGapsUpToThreeMinutes() {
        let current = track(0, end: 20)
        for nextStart: TimeInterval in [30, 200] {
            let next = track(nextStart)
            let tracks = [next, current]
            XCTAssertEqual(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(nextStart - 0.5)), current)
            XCTAssertEqual(RebroadcastTrack.activeTrack(in: tracks, at: now.addingTimeInterval(nextStart)), next)
        }
    }

    func testTransitionsIncludeOnlyUpcomingStartsAndGraceExpirationsWithinLimits() {
        let tracks = [
            track(1801), track(1800), track(240, end: 1800),
            track(10, end: 30), track(0, end: 10),
            track(-60, end: 40), track(10, end: 35)
        ]
        let expected = [10.0, 210, 240, 1800].map(now.addingTimeInterval)
        XCTAssertEqual(RebroadcastTrack.transitionDates(in: tracks, from: now), expected)
        XCTAssertEqual(RebroadcastTrack.transitionDates(in: tracks, from: now, horizon: 210), Array(expected.prefix(2)))
        XCTAssertEqual(RebroadcastTrack.transitionDates(in: tracks, from: now, limit: 1), Array(expected.prefix(1)))
        XCTAssertTrue(RebroadcastTrack.transitionDates(in: tracks, from: now, limit: 0).isEmpty)
    }

    func testTransitionsSuppressClearsForShortAndExactGraceGaps() {
        let tracks = [track(-10, end: 3), track(183, end: 190), track(200, end: 201)]
        XCTAssertEqual(
            RebroadcastTrack.transitionDates(in: tracks, from: now),
            [183.0, 200, 381].map(now.addingTimeInterval)
        )
    }

    func testTransitionsIncludeGraceExpirationWhenTrackHasAlreadyEnded() {
        let tracks = [track(-20, end: -10), track(171)]
        XCTAssertEqual(
            RebroadcastTrack.transitionDates(in: tracks, from: now),
            [170.0, 171].map(now.addingTimeInterval)
        )
    }
}

final class NTSLiveTracklistTests: XCTestCase {
    private let broadcastStart = Date(timeIntervalSince1970: 1_796_551_200) // 2026-12-06T10:00:00Z

    func testFetchesBothChannelsAndUsesActualThenEstimatedTiming() async throws {
        let playing = try await fetch("success")
        XCTAssertEqual(playing.nts1Title, "Show & Friends")
        XCTAssertEqual(playing.nts2Title, "Italian Library (R)")
        XCTAssertEqual(playing.nts2Location, "London")
        XCTAssertEqual(playing.nts1Tracks, [
            RebroadcastTrack(artist: "", title: "Opening", start: broadcastStart, end: nil)
        ])
        let channelTwoStart = broadcastStart.addingTimeInterval(3600)
        XCTAssertEqual(playing.nts2Tracks, [
            RebroadcastTrack(
                artist: "Antonino & Friends", title: "Il respiro del mare",
                start: channelTwoStart.addingTimeInterval(10), end: channelTwoStart.addingTimeInterval(183)
            ),
            RebroadcastTrack(
                artist: "Artist's Name", title: "",
                start: channelTwoStart.addingTimeInterval(150.5), end: channelTwoStart.addingTimeInterval(175.5)
            ),
            RebroadcastTrack(artist: "", title: "Untimed end", start: channelTwoStart.addingTimeInterval(180), end: nil)
        ])
    }

    func testTrimsDisplayTitlesAndKeepsExactlyOneRebroadcastMarker() async throws {
        let playing = try await fetch("padded-titles")
        XCTAssertEqual(playing.nts1Title, "Show & Friends")
        XCTAssertEqual(playing.nts1NextTitle, "Italian Library (R)")
        XCTAssertEqual(playing.nts2Title, "Guest Show (R)")
        XCTAssertEqual(playing.nts2NextTitle, "Fallback (R)")
    }

    func testFailedTracklistKeepsBothShowTitlesAndOtherChannelTracks() async throws {
        let playing = try await fetch("server-error")
        XCTAssertEqual(playing.nts1Title, "Show & Friends")
        XCTAssertEqual(playing.nts2Title, "Italian Library (R)")
        XCTAssertEqual(playing.nts1Tracks.count, 1)
        XCTAssertTrue(playing.nts2Tracks.isEmpty)
    }

    func testTransportAndDecodingErrorsLeaveShowMetadataIntact() async throws {
        let playing = try await fetch("bad-responses")
        XCTAssertEqual(playing.nts1Title, "Show & Friends")
        XCTAssertEqual(playing.nts2Title, "Italian Library (R)")
        XCTAssertTrue(playing.nts1Tracks.isEmpty)
        XCTAssertTrue(playing.nts2Tracks.isEmpty)
    }

    func testMissingStartAndUntrustedHTTPLinkSkipTracklists() async throws {
        let playing = try await fetch("ineligible")
        XCTAssertEqual(playing.nts1Title, "Show & Friends")
        XCTAssertEqual(playing.nts2Title, "Italian Library (R)")
        XCTAssertTrue(playing.nts1Tracks.isEmpty)
        XCTAssertTrue(playing.nts2Tracks.isEmpty)
    }

    private func fetch(_ fixture: String) async throws -> NTSNowPlaying {
        let url = try XCTUnwrap(URL(string: "http://nts-fixture.invalid/live/\(fixture)"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TracklistURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        return try await NTSLiveMetadataService(url: url, session: session).fetchNowPlaying()
    }
}

private final class TracklistURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        XCTAssertEqual(request.timeoutInterval, 5)
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache")

        let body: String
        let status: Int
        switch url.path {
        case "/tracks/one":
            status = 200
            body = #"{"results":[{"title":"Opening","offset":0}]}"#
        case "/tracks/two":
            status = 200
            body = """
            {"results":[
                {"title":"Untimed end","offset":180,"duration":0,"duration_estimate":20},
                {"artist":" Artist&#039;s Name ","offset_estimate":150.5,"duration_estimate":25},
                {"artist":" Antonino &amp; Friends ","title":" Il respiro del mare ","offset":10,"offset_estimate":9,"duration":173,"duration_estimate":120},
                {"artist":" &nbsp; ","title":"  ","offset":50},
                {"title":"Missing offset"},
                {"title":"Negative offset","offset":-1,"offset_estimate":25}
            ]}
            """
        case "/tracks/unavailable":
            status = 503
            body = #"{"results":[{"title":"Ignored HTTP body","offset":0}]}"#
        case "/tracks/offline":
            client.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        case "/tracks/malformed":
            status = 200
            body = #"{"results":{}}"#
        case "/live/success", "/live/server-error", "/live/bad-responses", "/live/ineligible":
            status = 200
            body = Self.liveResponse(scenario: url.lastPathComponent)
        case "/live/padded-titles":
            status = 200
            body = #"""
            {"results":[
              {"channel_name":"1",
               "now":{"broadcast_title":"SHOW","embeds":{"details":{"name":"  Show &amp; Friends\n"}}},
               "next":{"broadcast_title":"ITALIAN LIBRARY (R)  ","embeds":{"details":{"name":"\tItalian Library  "}}}},
              {"channel_name":"2",
               "now":{"broadcast_title":"GUEST SHOW (R)","embeds":{"details":{"name":"  Guest Show (R)\n"}}},
               "next":{"broadcast_title":"  Fallback (R)  "}}
            ]}
            """#
        default:
            XCTFail("Unexpected request to \(url)")
            client.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }

        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    private static func liveResponse(scenario: String) -> String {
        let startOne = scenario == "ineligible" ? "null" : #""2026-12-06T10:00:00Z""#
        let tracklistOne = scenario == "bad-responses" ? "tracks/offline" : "tracks/one"
        let tracklistTwo: String
        switch scenario {
        case "server-error": tracklistTwo = "https://archive.invalid/tracks/unavailable"
        case "bad-responses": tracklistTwo = "https://archive.invalid/tracks/malformed"
        case "ineligible": tracklistTwo = "http://archive.invalid/tracks/two"
        default: tracklistTwo = "https://archive.invalid/tracks/two"
        }
        return """
        {"results":[
          {"channel_name":"1","now":{"broadcast_title":"SHOW","start_timestamp":\(startOne),
           "embeds":{"details":{"name":"Show &amp; Friends","links":[{"rel":"tracklist","href":"http://nts-fixture.invalid/\(tracklistOne)"}]}}}},
          {"channel_name":"2","now":{"broadcast_title":"ITALIAN LIBRARY (R)","start_timestamp":"2026-12-06T11:00:00Z",
           "embeds":{"details":{"name":"Italian Library","location_long":"London",
           "links":[{"rel":"self","href":"https://archive.invalid/episode"},{"rel":"tracklist","href":"\(tracklistTwo)"}]}}}}
        ]}
        """
    }
}

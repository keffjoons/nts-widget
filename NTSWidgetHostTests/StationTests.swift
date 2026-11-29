import XCTest
@testable import NTSWidgetHost

final class StationTests: XCTestCase {
    func testDisplayNamesMatchExpectedStations() {
        XCTAssertEqual(Station.nts1.displayName, "NTS 1")
        XCTAssertEqual(Station.nts2.displayName, "NTS 2")
    }

    func testStreamURLsUsePublishedLiveEndpoints() {
        XCTAssertEqual(Station.nts1.streamURL.absoluteString, "https://stream-relay-geo.ntslive.net/stream?client=direct")
        XCTAssertEqual(Station.nts2.streamURL.absoluteString, "https://stream-relay-geo.ntslive.net/stream2?client=direct")
    }

    func testSixteenMixtapesWithStreams() {
        XCTAssertEqual(Station.mixtapes.count, 16)
        XCTAssertEqual(Station.poolside.streamURL.absoluteString, "https://stream-mixtape-geo.ntslive.net/mixtape4")
        XCTAssertEqual(Set(Station.mixtapes.map(\.streamURL)).count, 16)
    }

    func testMixtapeStepWraps() {
        XCTAssertEqual(Station.fieldRecordings.steppedMixtape(1), .poolside)
        XCTAssertEqual(Station.poolside.steppedMixtape(-1), .fieldRecordings)
    }
}

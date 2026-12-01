import WidgetKit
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

    func testAtonemoDialOrderCoversEveryMixtapeOnce() {
        let order = Station.atonemoDialOrder

        XCTAssertEqual(order.count, 16)
        XCTAssertEqual(Set(order).count, 16)
        XCTAssertEqual(Set(order), Set(Station.mixtapes))
        XCTAssertFalse(order.contains { $0.isLive })
    }

    /// Clockwise from 12 o'clock as on the hardware, matched by glyph to the
    /// NTS artwork: palm (Poolside) at the top, waveform (Field Recordings) last.
    func testAtonemoDialOrderMatchesTheHardwareSilkscreen() {
        let order = Station.atonemoDialOrder

        XCTAssertEqual(order.first, .poolside)
        XCTAssertEqual(order.last, .fieldRecordings)
        XCTAssertEqual(order[2], .lowKey)       // 45°, microphone
        XCTAssertEqual(order[5], .islandTime)   // 112.5°, sun
        XCTAssertEqual(order[8], .feelings)     // 180°, heart
        XCTAssertEqual(order[14], .rapHouse)    // 315°, flame
    }

    /// The default dialed mixtape sits under the pointer at 12 o'clock, like
    /// the reference photo.
    func testDefaultDialPointsStraightUp() {
        XCTAssertEqual(TunerSnapshot.from(.idle()).dialPosition, 0)
        var state = SharedPlayerState.idle()
        state.dialedMixtape = .sheetMusic
        XCTAssertEqual(TunerSnapshot.from(state).dialPosition, 7)
    }

    func testDialOrderLeavesAPIOrderAlone() {
        XCTAssertEqual(Station.mixtapes.first, .poolside)
        XCTAssertEqual(Station.mixtapes.last, .fieldRecordings)
        XCTAssertEqual(Station.mixtapes[2], .lowKey)
        XCTAssertEqual(Station.mixtapes[10], .rapHouse)
    }

    func testMixtapeGlowRequiresActivePlayback() {
        var state = SharedPlayerState.idle()
        state.currentStation = .islandTime
        state.dialedMixtape = .islandTime
        state.isPlaying = true
        state.statusText = "Playing"
        XCTAssertTrue(TunerSnapshot.from(state).mixtapeGlows(.islandTime))
        XCTAssertFalse(TunerSnapshot.from(state).mixtapeGlows(.poolside))

        state.statusText = "Connecting"
        XCTAssertTrue(TunerSnapshot.from(state).mixtapeGlows(.islandTime))

        state.isPlaying = false
        state.statusText = "Paused"
        let paused = TunerSnapshot.from(state)
        XCTAssertFalse(paused.mixtapeIsOn)
        XCTAssertFalse(paused.mixtapeGlows(.islandTime))

        state.isPlaying = true
        state.statusText = "Unavailable"
        XCTAssertFalse(TunerSnapshot.from(state).mixtapeGlows(.islandTime))
    }

    func testMixtapeIsOnWhilePlayingOrConnectingAMixtape() {
        var state = SharedPlayerState.idle()
        state.currentStation = .islandTime
        state.isPlaying = true
        state.statusText = "Playing"
        XCTAssertTrue(TunerSnapshot.from(state).mixtapeIsOn)

        state.statusText = "Connecting"
        XCTAssertTrue(TunerSnapshot.from(state).mixtapeIsOn)

        state.currentStation = .nts1
        XCTAssertFalse(TunerSnapshot.from(state).mixtapeIsOn, "a live channel is not a mixtape")
    }

    func testActiveMixtapeRequiresPlayingOrConnectingMixtape() {
        XCTAssertNil(TunerSnapshot.from(.idle()).activeMixtape)

        var state = SharedPlayerState.idle()
        state.currentStation = .fieldRecordings
        state.dialedMixtape = .fieldRecordings
        state.isPlaying = true
        state.statusText = "Playing Field Recordings"
        XCTAssertEqual(TunerSnapshot.from(state).activeMixtape, .fieldRecordings)

        state.statusText = "Connecting Field Recordings"
        XCTAssertEqual(TunerSnapshot.from(state).activeMixtape, .fieldRecordings)

        state.isPlaying = false
        state.statusText = "Paused"
        XCTAssertNil(TunerSnapshot.from(state).activeMixtape)

        state.isPlaying = true
        state.statusText = "Unavailable"
        XCTAssertNil(TunerSnapshot.from(state).activeMixtape)

        state.statusText = "Playing NTS 1"
        state.currentStation = .nts1
        state.lastError = nil
        XCTAssertNil(TunerSnapshot.from(state).activeMixtape, "live channel must not expose dialedMixtape as active")
    }

    func testFaultFlagsTheFailedSource() {
        var state = SharedPlayerState.idle()
        state.currentStation = .islandTime
        state.statusText = "Unavailable"
        XCTAssertTrue(TunerSnapshot.from(state).failed)

        state.statusText = "Paused"
        state.lastError = "Stream unavailable"
        XCTAssertTrue(TunerSnapshot.from(state).failed)

        state.lastError = ""
        XCTAssertFalse(TunerSnapshot.from(state).failed)
    }
}

/// Every faceplate control is a `Link`, and overlapping links steal each
/// other's taps, so the AirPlay target must not touch any mixtape glyph's.
final class FaceplateLayoutTests: XCTestCase {
    private let medium = FaceplateLayout(widgetSize: CGSize(width: 338, height: 148), family: .systemMedium)
    private let large = FaceplateLayout(widgetSize: CGSize(width: 338, height: 354), family: .systemLarge)

    func testLargeFaceplateIsTheTopOfTheWidget() {
        XCTAssertEqual(large.size, CGSize(width: 338, height: 250))
        XCTAssertEqual(medium.size, CGSize(width: 338, height: 148))
    }

    func testPlateSpansFullWidgetWidthWithoutSideGutter() {
        XCTAssertEqual(medium.plateWidth, medium.size.width)
        XCTAssertEqual(large.plateWidth, large.size.width)
        XCTAssertEqual(medium.dialFrame.maxX, medium.size.width)
        XCTAssertEqual(large.dialFrame.maxX, large.size.width)
    }

    func testIconsAndRecessedAirPlayFitFaceplateGeometry() {
        XCTAssertGreaterThanOrEqual(medium.mixtapeIconSize, 14.5)
        XCTAssertGreaterThanOrEqual(large.mixtapeIconSize, 19.5)
        XCTAssertLessThanOrEqual(medium.airplayWellSize, FaceplateLayout.airplayButtonSide)
        XCTAssertLessThanOrEqual(large.airplayWellSize, FaceplateLayout.airplayButtonSide)
        XCTAssertLessThan(medium.airplayIconSize, medium.airplayWellSize - 6)
        XCTAssertLessThan(large.airplayIconSize, large.airplayWellSize - 6)
    }

    func testMediumTickerFitsInsideLeftPanelBelowButtons() {
        XCTAssertEqual(medium.mediumTickerFrame.minX, 0)
        XCTAssertEqual(medium.mediumTickerFrame.width, medium.leftWidth)
        XCTAssertGreaterThan(medium.mediumTickerFrame.height, 55)
        XCTAssertLessThanOrEqual(medium.mediumTickerFrame.maxY, medium.size.height)
        XCTAssertFalse(medium.mediumTickerFrame.intersects(medium.dialFrame))
    }

    /// Sweeps widths around the real widget sizes to ensure the bottom-right
    /// AirPlay button stays inside the dial plate and never overlaps any of
    /// the 16 mixtape tap targets.
    func testAirPlayTargetNeverOverlapsAMixtapeKey() {
        let layouts = stride(from: 300, through: 380, by: 2).flatMap { width in [
            ("medium \(width)", FaceplateLayout(widgetSize: CGSize(width: width, height: 148), family: .systemMedium)),
            ("large \(width)", FaceplateLayout(widgetSize: CGSize(width: width, height: 354), family: .systemLarge)),
        ] }
        for (name, layout) in layouts {
            let keys = layout.mixtapeKeyFrames
            XCTAssertEqual(keys.count, 16, name)
            let airplay = layout.airplayButtonFrame
            XCTAssertTrue(layout.dialFrame.contains(airplay), "\(name) AirPlay button outside dialFrame: \(airplay)")
            for (position, key) in keys.enumerated() {
                XCTAssertTrue(layout.dialFrame.contains(key), "\(name) key \(position) outside dialFrame: \(key)")
                XCTAssertFalse(airplay.intersects(key), "\(name) AirPlay button overlaps key \(position): \(airplay) vs \(key)")
            }
        }
    }

    /// Overlapping glyph `Link`s steal each other's taps, so every pair of the
    /// 16 medium targets must be disjoint at any plausible width.
    func testMediumMixtapeKeysArePairwiseDisjoint() {
        for width in stride(from: 300, through: 380, by: 1) {
            let layout = FaceplateLayout(widgetSize: CGSize(width: CGFloat(width), height: 148), family: .systemMedium)
            let keys = layout.mixtapeKeyFrames
            XCTAssertEqual(keys.count, 16)
            for i in keys.indices {
                for j in keys.indices where j > i {
                    XCTAssertTrue(
                        keys[i].intersection(keys[j]).isNull,
                        "medium \(width): key \(i) \(keys[i]) overlaps key \(j) \(keys[j])"
                    )
                }
            }
        }
    }

    func testLargeMixtapeKeysKeepTheirFullSize() {
        XCTAssertEqual(large.mixtapeKeySide, large.mixtapeIconSize + 8)
    }
}

final class NowPlayingTickerTests: XCTestCase {
    func testTickerUsesRealMetadataAndFallsBackWhenMissingOrBlank() {
        var state = SharedPlayerState.idle()
        state.currentStation = .poolside
        state.isPlaying = true
        state.statusText = "Playing Poolside"
        state.nts1NowTitle = "  Soup To Nuts w/ babyschön  "
        state.nts2NowTitle = "   "

        let snapshot = TunerSnapshot.from(state)
        let item1 = snapshot.tickerItem(for: .nts1)
        let item2 = snapshot.tickerItem(for: .nts2)

        XCTAssertEqual(item1.station, .nts1)
        XCTAssertEqual(item1.title, "Soup To Nuts w/ babyschön")
        XCTAssertFalse(item1.isFallbackTitle)
        XCTAssertFalse(item1.isActive, "live channel LED stays off while a mixtape plays")

        XCTAssertEqual(item2.station, .nts2)
        XCTAssertEqual(item2.title, NowPlayingTickerItem.fallbackTitle)
        XCTAssertTrue(item2.isFallbackTitle)
        XCTAssertFalse(item2.isActive)
    }

    func testTickerActiveAndFaultFlagsTrackMatchingStationOnly() {
        var state = SharedPlayerState.idle()
        state.currentStation = .nts1
        state.isPlaying = true
        state.statusText = "Playing NTS 1"
        state.nts1NowTitle = "Show 1"
        state.nts2NowTitle = "Show 2"

        let playing = TunerSnapshot.from(state)
        XCTAssertTrue(playing.tickerItem(for: .nts1).isActive)
        XCTAssertFalse(playing.tickerItem(for: .nts2).isActive)

        state.isPlaying = false
        state.statusText = "Unavailable"
        state.lastError = "Network down"
        let failed = TunerSnapshot.from(state)
        XCTAssertTrue(failed.tickerItem(for: .nts1).isFault)
        XCTAssertFalse(failed.tickerItem(for: .nts2).isFault)
    }

    func testScheduleRotatesBetweenBothStationsIndependentOfActiveStream() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        var mixtapeState = SharedPlayerState.idle()
        mixtapeState.currentStation = .islandTime
        mixtapeState.isPlaying = true
        mixtapeState.statusText = "Playing Island Time"

        let mixtapeSteps = NowPlayingTickerSchedule.steps(startingAt: start, state: mixtapeState)
        XCTAssertEqual(mixtapeSteps.count, 60)
        XCTAssertEqual(mixtapeSteps[0].channel, .nts1)
        XCTAssertEqual(mixtapeSteps[1].channel, .nts2)
        XCTAssertEqual(mixtapeSteps[2].channel, .nts1)
        XCTAssertEqual(mixtapeSteps[1].date.timeIntervalSince(mixtapeSteps[0].date), NowPlayingTickerSchedule.dwellInterval)
        XCTAssertEqual(Set(mixtapeSteps.map(\.channel)), Set(LiveTickerChannel.allCases))

        var nts2State = SharedPlayerState.idle()
        nts2State.currentStation = .nts2
        nts2State.isPlaying = true
        nts2State.statusText = "Playing NTS 2"

        let nts2Steps = NowPlayingTickerSchedule.steps(startingAt: start, state: nts2State)
        XCTAssertEqual(nts2Steps[0].channel, .nts2)
        XCTAssertEqual(nts2Steps[1].channel, .nts1)
        XCTAssertEqual(nts2Steps[2].channel, .nts2)
    }
}

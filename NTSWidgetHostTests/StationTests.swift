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
/// other's taps, so the volume targets must not touch any mixtape glyph's.
final class FaceplateLayoutTests: XCTestCase {
    private let medium = FaceplateLayout(widgetSize: CGSize(width: 338, height: 148), family: .systemMedium)
    private let large = FaceplateLayout(widgetSize: CGSize(width: 338, height: 354), family: .systemLarge)

    func testLargeFaceplateIsTheTopOfTheWidget() {
        XCTAssertEqual(large.size, CGSize(width: 338, height: 218))
        XCTAssertEqual(medium.size, CGSize(width: 338, height: 148))
    }

    /// Sweeps widths around the real widget sizes: a narrower widget pulls the
    /// ring toward the plate edge (330 pt once overlapped 4 To The Floor).
    func testVolumeTargetsNeverOverlapAMixtapeKey() {
        let layouts = stride(from: 300, through: 380, by: 2).flatMap { width in [
            ("medium \(width)", FaceplateLayout(widgetSize: CGSize(width: width, height: 148), family: .systemMedium)),
            ("large \(width)", FaceplateLayout(widgetSize: CGSize(width: width, height: 354), family: .systemLarge)),
        ] }
        for (name, layout) in layouts {
            let keys = layout.mixtapeKeyFrames
            XCTAssertEqual(keys.count, 16, name)
            for (target, frame) in [("up", layout.volumeUpFrame), ("down", layout.volumeDownFrame)] {
                XCTAssertLessThan(frame.minX, layout.plateEdge, "\(name) volume \(target) must still reach over the plate")
                for (position, key) in keys.enumerated() {
                    XCTAssertFalse(frame.intersects(key), "\(name) volume \(target) overlaps key \(position): \(frame) vs \(key)")
                }
            }
        }
    }

    func testVolumeTargetsCoverTheProtrudingWheelInsideTheFaceplate() {
        for (name, layout) in [("medium", medium), ("large", large)] {
            let bounds = CGRect(origin: .zero, size: layout.size)
            let up = layout.volumeUpFrame
            let down = layout.volumeDownFrame
            XCTAssertTrue(bounds.contains(up), name)
            XCTAssertTrue(bounds.contains(down), name)
            XCTAssertEqual(up.maxY, down.minY, name)
            XCTAssertLessThanOrEqual(up.minX, layout.plateEdge, name)
            XCTAssertEqual(up.maxX, layout.size.width, name)
            XCTAssertEqual(layout.wheelCenter.y, up.maxY, name)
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

    /// Narrow large widths push `volumeHitMinX` right to clear the ring; the
    /// printed + / − must follow so they still sit inside their own targets.
    func testVolumeLabelsStayInsideTheirTargets() {
        for width in stride(from: 300, through: 380, by: 1) {
            let layout = FaceplateLayout(widgetSize: CGSize(width: CGFloat(width), height: 354), family: .systemLarge)
            for (name, label, frame) in [
                ("+", layout.volumeUpLabelCenter, layout.volumeUpFrame),
                ("−", layout.volumeDownLabelCenter, layout.volumeDownFrame),
            ] {
                XCTAssertGreaterThanOrEqual(label.x, layout.volumeHitMinX, "large \(width) \(name)")
                XCTAssertLessThanOrEqual(label.x, layout.plateEdge, "large \(width) \(name)")
                XCTAssertTrue(frame.contains(label), "large \(width) \(name) at \(label) outside \(frame)")
            }
        }
    }

    /// The clamp must not move the labels on the standard large widget.
    func testStandardLargeVolumeLabelsKeepTheirPosition() {
        XCTAssertEqual(large.volumeLabelX, large.plateEdge - 7)
        XCTAssertEqual(medium.volumeLabelX, medium.plateEdge - 7)
    }

    /// In medium the faceplate's bottom edge is the widget's, so the wheel and
    /// its down target stay above the rounded bottom-right corner.
    func testMediumThumbwheelClearsTheWidgetCorner() {
        let limit = medium.size.height - FaceplateLayout.widgetCornerRadius
        XCTAssertLessThanOrEqual(medium.volumeDownFrame.maxY, limit)
        XCTAssertLessThanOrEqual(medium.wheelCenter.y + medium.wheelRadius, limit)
    }
}

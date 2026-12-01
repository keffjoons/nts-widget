import AppKit
import AVFoundation
import AVKit
import CoreText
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

    func testAllMixtapeGlyphNamesExistInTheAssetCatalog() throws {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Assets.xcassets")
        let imageSets = Set(try FileManager.default.contentsOfDirectory(atPath: catalog.path))
        let names = Station.mixtapes.map(\.assetName)

        XCTAssertEqual(Set(names).count, 16)
        for name in names {
            XCTAssertTrue(imageSets.contains("\(name).imageset"), "Missing mixtape glyph: \(name)")
        }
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

    func testShortestDialDeltaAcrossTwelveOClockAndAtHalfTurns() {
        XCTAssertEqual(Station.shortestDialDelta(from: 15, to: 0), 1)
        XCTAssertEqual(Station.shortestDialDelta(from: 0, to: 15), -1)
        XCTAssertEqual(Station.shortestDialDelta(from: 2, to: 14), -4)
        XCTAssertEqual(Station.shortestDialDelta(from: 14, to: 2), 4)
        XCTAssertEqual(Station.shortestDialDelta(from: 3, to: 11), 8)
        XCTAssertEqual(Station.shortestDialDelta(from: 11, to: 3), -8)
        XCTAssertEqual(Station.shortestDialDelta(from: 4, to: 4), 0)
    }

    func testWeightedDialDurationsAndDeceleratingClickOffsets() {
        XCTAssertEqual(DialMotion.duration(forSteps: 0), 0.29, accuracy: 0.000001)
        XCTAssertEqual(DialMotion.duration(forSteps: 1), 0.29, accuracy: 0.000001)
        XCTAssertEqual(DialMotion.duration(forSteps: 4), 0.515, accuracy: 0.000001)
        XCTAssertEqual(DialMotion.duration(forSteps: 8), 0.815, accuracy: 0.000001)
        XCTAssertEqual(DialMotion.duration(forSteps: 9), 0.815, accuracy: 0.000001)
        XCTAssertEqual(DialMotion.clickOffsets(forSteps: -1), [])
        XCTAssertEqual(DialMotion.clickOffsets(forSteps: 0), [])
        XCTAssertEqual(DialMotion.clickOffsets(forSteps: 1), [0])
        for steps in 2...8 {
            let offsets = DialMotion.clickOffsets(forSteps: steps)
            XCTAssertEqual(offsets.count, steps)
            XCTAssertEqual(offsets.first, 0)
            XCTAssertEqual(offsets.last, DialMotion.duration(forSteps: steps))
            let intervals = zip(offsets, offsets.dropFirst()).map { $1 - $0 }
            XCTAssertTrue(intervals.allSatisfy { $0 > 0 })
            XCTAssertTrue(zip(intervals, intervals.dropFirst()).allSatisfy { $0 < $1 })
        }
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
/// other's taps, so the AirPlay target must not touch any mixtape glyph's.
final class FaceplateLayoutTests: XCTestCase {
    private let medium = FaceplateLayout(widgetSize: CGSize(width: 344, height: 164), family: .systemMedium)
    private let large = FaceplateLayout(widgetSize: CGSize(width: 344, height: 344), family: .systemLarge)

    func testLargeFaceplateIsTheTopOfTheWidget() {
        XCTAssertEqual(large.size, CGSize(width: 344, height: 241))
        XCTAssertEqual(medium.size, CGSize(width: 344, height: 164))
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

    func testChannelButtonsAreCenteredAndClearOfTheirLEDs() {
        let cases = [
            (medium.channelModule, CGSize(width: 75.75, height: 81.25), 11.0),
            (large.channelModule, CGSize(width: 104, height: 119.75), 13.0),
        ]
        for (cell, size, inset) in cases {
            XCTAssertEqual(cell.size, size)
            XCTAssertEqual(cell.buttonCenter, CGPoint(x: size.width / 2, y: size.height / 2))
            XCTAssertEqual(cell.ledCenter, CGPoint(x: size.width - inset, y: inset))
            let distance = hypot(cell.ledCenter.x - cell.buttonCenter.x, cell.ledCenter.y - cell.buttonCenter.y)
            let ledBezelDiameter = cell.ledSize + 1.5
            XCTAssertGreaterThan(distance, (cell.buttonDiameter + ledBezelDiameter) / 2)
        }
    }

    func testDialIsCenteredInBothPlatesAndKeepsItsFullHeightAtDesktopWidth() {
        for layout in [medium, large] {
            XCTAssertEqual(layout.dialCenter, CGPoint(x: layout.dialFrame.width / 2, y: layout.dialFrame.height / 2))
        }
        XCTAssertEqual(medium.dialSide, 164)
        let narrow = FaceplateLayout(widgetSize: CGSize(width: 300, height: 164), family: .systemMedium)
        XCTAssertLessThan(narrow.dialSide, narrow.dialFrame.height)
    }

    func testMediumReadoutFitsInsideLeftPanelBelowButtons() {
        XCTAssertEqual(medium.mediumButtonsHeight, 81.25)
        XCTAssertEqual(medium.mediumButtonsHeight, medium.mediumReadoutHeight)
        XCTAssertEqual(medium.channelModule.buttonDiameter, 49.24, accuracy: 0.01)
        XCTAssertEqual(medium.mediumReadoutFrame.minX, 0)
        XCTAssertEqual(medium.mediumReadoutFrame.width, medium.leftWidth)
        XCTAssertEqual(medium.mediumReadoutFrame.minY, medium.mediumButtonsHeight + FaceplateLayout.seamWidth)
        XCTAssertEqual(medium.mediumReadoutFrame.maxY, medium.size.height)
        XCTAssertFalse(medium.mediumReadoutFrame.intersects(medium.dialFrame))
    }

    /// The readout box holds both lanes and never reaches the dial, the
    /// channel buttons, or (on large) the faceplate, across widths.
    func testReadoutBoxStaysInItsPanelAtEveryWidth() {
        for width in stride(from: 300, through: 380, by: 2) {
            let mediumSize = CGSize(width: CGFloat(width), height: 164)
            let faceplate = FaceplateLayout(widgetSize: mediumSize, family: .systemMedium)
            let box = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium).boxFrame
            XCTAssertTrue(faceplate.mediumReadoutFrame.contains(box), "medium \(width): \(box)")
            XCTAssertFalse(box.intersects(faceplate.dialFrame), "medium \(width)")
            XCTAssertFalse(box.intersects(faceplate.airplayButtonFrame), "medium \(width)")

            let largeSize = CGSize(width: CGFloat(width), height: 344)
            let largeFaceplate = FaceplateLayout(widgetSize: largeSize, family: .systemLarge)
            let largeBox = ReadoutLayout(widgetSize: largeSize, family: .systemLarge).boxFrame
            XCTAssertGreaterThan(largeBox.minY, largeFaceplate.size.height, "large \(width)")
            XCTAssertLessThanOrEqual(largeBox.maxY, largeSize.height, "large \(width)")
            XCTAssertLessThanOrEqual(largeBox.maxX, largeSize.width, "large \(width)")
        }
    }

    func testReadoutUsesUniformConcentricCorners() {
        let outerRadius = FaceplateLayout.widgetCornerRadius
        XCTAssertEqual(outerRadius, 28)
        let mediumReadout = ReadoutLayout(widgetSize: medium.size, family: .systemMedium)
        XCTAssertEqual(mediumReadout.boxFrame, medium.mediumReadoutFrame.insetBy(dx: 8, dy: 8))
        XCTAssertEqual(mediumReadout.cornerRadius, 20)
        XCTAssertEqual(mediumReadout.cornerRadius, outerRadius - 8)
        XCTAssertEqual(mediumReadout.boxFrame.minX + mediumReadout.cornerRadius, outerRadius)
        XCTAssertEqual(mediumReadout.boxFrame.maxY - mediumReadout.cornerRadius, medium.size.height - outerRadius)

        let largeSize = CGSize(width: 344, height: 344)
        let largeReadout = ReadoutLayout(widgetSize: largeSize, family: .systemLarge)
        let top = large.size.height + FaceplateLayout.seamWidth
        let deck = CGRect(x: 0, y: top, width: largeSize.width, height: largeSize.height - top)
        XCTAssertEqual(largeReadout.boxFrame, deck.insetBy(dx: 12, dy: 12))
        XCTAssertEqual(largeReadout.cornerRadius, 16)
        XCTAssertEqual(largeReadout.cornerRadius, outerRadius - 12)
        XCTAssertEqual(largeReadout.boxFrame.minX + largeReadout.cornerRadius, outerRadius)
        XCTAssertEqual(largeReadout.boxFrame.maxX - largeReadout.cornerRadius, largeSize.width - outerRadius)
        XCTAssertEqual(largeReadout.boxFrame.maxY - largeReadout.cornerRadius, largeSize.height - outerRadius)
    }

    func testBothReadoutSizesLeaveRoomForATitleAndDetail() {
        let size = CGSize(width: 344, height: 164)
        let mediumReadout = ReadoutLayout(widgetSize: size, family: .systemMedium)
        let largeReadout = ReadoutLayout(widgetSize: CGSize(width: 344, height: 344), family: .systemLarge)
        XCTAssertEqual(mediumReadout.rowHeight, 32.375)
        XCTAssertEqual(mediumReadout.boxFrame.height, 65.25)
        XCTAssertGreaterThanOrEqual(largeReadout.rowHeight, 38)
        XCTAssertEqual(mediumReadout.cueDiameter, 5.5)
        XCTAssertEqual(largeReadout.cueDiameter, 6.5)
        XCTAssertEqual(mediumReadout.rowInset, 10)
        XCTAssertEqual(mediumReadout.laneWidth, 105)
        XCTAssertGreaterThan(largeReadout.laneWidth, 260)
        XCTAssertEqual(mediumReadout.detailFontSize, 8)
        XCTAssertEqual(largeReadout.detailFontSize, 9)
        XCTAssertEqual(
            2 * mediumReadout.rowHeight + ReadoutLayout.dividerHeight,
            mediumReadout.boxFrame.height,
            accuracy: 0.001
        )
    }

    /// Sweeps widths around the real widget sizes to ensure the bottom-right
    /// AirPlay button stays inside the dial plate and never overlaps any of
    /// the 16 mixtape tap targets.
    func testAirPlayTargetNeverOverlapsAMixtapeKey() {
        let layouts = (300...380).flatMap { width in [
            ("medium \(width)", FaceplateLayout(widgetSize: CGSize(width: width, height: 164), family: .systemMedium)),
            ("large \(width)", FaceplateLayout(widgetSize: CGSize(width: width, height: 344), family: .systemLarge)),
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
    func testMixtapeKeysArePairwiseDisjoint() {
        for width in stride(from: 300, through: 380, by: 1) {
            for (name, family, height) in [("medium", WidgetFamily.systemMedium, 164.0), ("large", .systemLarge, 344.0)] {
                let layout = FaceplateLayout(widgetSize: CGSize(width: CGFloat(width), height: height), family: family)
                let keys = layout.mixtapeKeyFrames
                XCTAssertEqual(keys.count, 16)
                for i in keys.indices {
                    for j in keys.indices where j > i {
                        XCTAssertTrue(
                            keys[i].intersection(keys[j]).isNull,
                            "\(name) \(width): key \(i) \(keys[i]) overlaps key \(j) \(keys[j])"
                        )
                    }
                }
            }
        }
    }

    func testLargeMixtapeKeysKeepTheirFullSize() {
        XCTAssertEqual(large.mixtapeKeySide, large.mixtapeIconSize + 8)
    }
}

final class AirPlayRoutePickerPresenterTests: XCTestCase {
    @MainActor
    func testAnchorPanelIsTransparentAndMatchesTheWidgetButton() throws {
        let presenter = AirPlayRoutePickerPresenter()
        let player = AVPlayer()
        let panel = presenter.ensurePanel(for: player)
        let container = try XCTUnwrap(panel.contentView)
        let picker = try XCTUnwrap(container.subviews.first as? AVRoutePickerView)
        let size = CGSize(width: 24, height: 24)

        XCTAssertEqual(size.width, FaceplateLayout.airplayButtonSide)
        XCTAssertEqual(panel.frame.size, size)
        XCTAssertEqual(panel.styleMask, .borderless)
        XCTAssertFalse(panel.isOpaque)
        XCTAssertEqual(panel.backgroundColor, .clear)
        XCTAssertFalse(panel.hasShadow)
        XCTAssertEqual(panel.alphaValue, 1)
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(container.wantsLayer)
        XCTAssertNil(container.layer)
        XCTAssertEqual(container.subviews.count, 1)
        XCTAssertEqual(picker.frame, CGRect(origin: .zero, size: size))
        XCTAssertEqual(picker.alphaValue, 0.001, accuracy: 0.000001)
        XCTAssertFalse(picker.isRoutePickerButtonBordered)
        for state: AVRoutePickerView.ButtonState in [.normal, .normalHighlighted, .active, .activeHighlighted] {
            XCTAssertEqual(picker.routePickerButtonColor(for: state), .clear)
        }
        XCTAssertTrue(picker.player === player)

        let replacement = AVPlayer()
        XCTAssertTrue(presenter.ensurePanel(for: replacement) === panel)
        XCTAssertTrue(picker.player === replacement)
    }
}

/// The readout's two permanent lanes and their right-to-left marquee.
final class LiveReadoutTests: XCTestCase {
    private let mediumSize = CGSize(width: 344, height: 164)
    private let largeSize = CGSize(width: 344, height: 344)
    private let longTitle = "GOD'S WAITING ROOM W/ DAVID HOLMES & SPECIAL GUESTS EXTENDED ARCHIVE"

    private func state(
        _ station: Station?,
        playing: Bool,
        status: String,
        nts1: String? = "Soup To Nuts",
        nts2: String? = "Zakia"
    ) -> SharedPlayerState {
        var state = SharedPlayerState.idle()
        state.currentStation = station
        if let station, !station.isLive { state.dialedMixtape = station }
        state.isPlaying = playing
        state.statusText = status
        state.nts1NowTitle = nts1
        state.nts1Location = "London"
        state.nts2NowTitle = nts2
        return state
    }

    private var everyState: [(String, SharedPlayerState)] {
        [
            ("nts1 playing", state(.nts1, playing: true, status: "Playing NTS 1")),
            ("nts2 playing", state(.nts2, playing: true, status: "Playing NTS 2")),
            ("mixtape playing", state(.islandTime, playing: true, status: "Playing Island Time")),
            ("mixtape connecting", state(.fieldRecordings, playing: true, status: "Connecting Field Recordings")),
            ("mixtape paused", state(.islandTime, playing: false, status: "Paused")),
            ("idle", state(nil, playing: false, status: "Idle")),
        ]
    }

    func testLanesAreRedNTS1OverBoneNTS2() {
        XCTAssertEqual(LiveLane.allCases, [.nts1, .nts2])
        XCTAssertEqual(LiveLane.nts1.station, .nts1)
        XCTAssertEqual(LiveLane.nts2.station, .nts2)
        XCTAssertEqual(LiveLane.nts1.cueColor, Theme.Hardware.redBowlBottom)
        XCTAssertEqual(LiveLane.nts2.cueColor, Theme.Hardware.boneRim)
    }

    func testBothLanesShowTheirLiveTitleInEveryState() {
        for (name, state) in everyState {
            let snapshot = TunerSnapshot.from(state)
            let nts1 = snapshot.laneItem(for: .nts1)
            let nts2 = snapshot.laneItem(for: .nts2)
            XCTAssertEqual(nts1.station, .nts1, name)
            XCTAssertEqual(nts1.title, "Soup To Nuts", name)
            XCTAssertEqual(nts2.station, .nts2, name)
            XCTAssertEqual(nts2.title, "Zakia", name)
            XCTAssertEqual(nts1.isActive, state.currentStation == .nts1 && state.isPlaying, name)
            XCTAssertEqual(nts2.isActive, state.currentStation == .nts2 && state.isPlaying, name)
        }
    }

    func testMissingOrBlankTitleFallsBackToMutedLiveRadio() {
        let snapshot = TunerSnapshot.from(state(.islandTime, playing: true, status: "Playing Island Time", nts1: "   ", nts2: nil))
        for lane in LiveLane.allCases {
            let item = snapshot.laneItem(for: lane)
            XCTAssertEqual(item.title, LiveLaneItem.fallbackTitle)
            XCTAssertTrue(item.isFallbackTitle)
        }
        let withLocation = snapshot.laneItem(for: .nts1)
        XCTAssertEqual(withLocation.detail, "London")
        XCTAssertEqual(withLocation.mediumDetailSuffix, " · London")
        XCTAssertEqual(withLocation.mediumLine, "Live radio · London")
        let withoutDetail = snapshot.laneItem(for: .nts2)
        XCTAssertNil(withoutDetail.detail)
        XCTAssertNil(withoutDetail.mediumDetailSuffix)
        XCTAssertEqual(withoutDetail.mediumLine, "Live radio")
        let titled = TunerSnapshot.from(state(.nts1, playing: true, status: "Playing NTS 1", nts1: "  Show  "))
        XCTAssertEqual(titled.laneItem(for: .nts1).title, "Show")
        XCTAssertFalse(titled.laneItem(for: .nts1).isFallbackTitle)
    }

    func testReadoutNeverShowsAMixtapeName() {
        for mixtape in Station.mixtapes {
            let playing = state(mixtape, playing: true, status: "Playing \(mixtape.displayName)", nts1: nil, nts2: nil)
            let paused = state(mixtape, playing: false, status: "Paused", nts1: nil, nts2: nil)
            for snapshot in [TunerSnapshot.from(playing), TunerSnapshot.from(paused)] {
                for lane in LiveLane.allCases {
                    let item = snapshot.laneItem(for: lane)
                    XCTAssertEqual(item.station, lane.station)
                    XCTAssertFalse(item.title.contains(mixtape.displayName), "\(mixtape) leaked into \(lane)")
                    XCTAssertFalse(item.detail?.contains(mixtape.displayName) ?? false, "\(mixtape) leaked into \(lane)")
                }
            }
        }
    }

    func testFaultMarksOnlyTheFailedLane() {
        var failed = state(.nts1, playing: false, status: "Unavailable")
        failed.lastError = "Network down"
        let snapshot = TunerSnapshot.from(failed)
        XCTAssertTrue(snapshot.laneItem(for: .nts1).isFault)
        XCTAssertFalse(snapshot.laneItem(for: .nts2).isFault)
        XCTAssertEqual(snapshot.laneItem(for: .nts1).title, "Soup To Nuts", "a fault keeps the show title")
        XCTAssertEqual(snapshot.laneItem(for: .nts1).detail, "No signal — tap to retry")
        XCTAssertEqual(snapshot.laneItem(for: .nts1).mediumDetailSuffix, " · No signal — tap to retry")
        XCTAssertEqual(snapshot.laneItem(for: .nts1).mediumLine, "Soup To Nuts · No signal — tap to retry")
    }

    func testBundledPixelFontCoversReadoutSamples() throws {
        let fontURL = try XCTUnwrap(Bundle.main.url(
            forResource: TunerFont.postScriptName, withExtension: "otf", subdirectory: "Fonts"
        ))
        XCTAssertTrue(TunerFont.ensureRegistered())
        XCTAssertTrue(TunerFont.isLoaded)
        XCTAssertEqual(TunerFont.nsFont(size: 12).fontName, TunerFont.postScriptName)

        let descriptors = try XCTUnwrap(CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as? [CTFontDescriptor])
        let descriptor = try XCTUnwrap(descriptors.first)
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        XCTAssertEqual(CTFontCopyPostScriptName(font) as String, TunerFont.postScriptName)

        for sample in [
            "Soup To Nuts w/ babyschön", "Bibio & Dorian Concept", "London · until 13:00",
            "Los Angeles · until 13:00 • ", "No signal — tap to retry", longTitle,
        ] {
            let characters = Array(sample.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            XCTAssertTrue(CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count), sample)
            XCTAssertFalse(glyphs.contains(0), sample)
        }
    }

    func testTitleWidthIsDeterministicAndDrivesOverflow() {
        let medium = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium)
        let large = ReadoutLayout(widgetSize: largeSize, family: .systemLarge)
        for layout in [medium, large] {
            let font = TunerFont.nsFont(size: layout.titleFontSize)
            for title in ["Zakia", "Soup To Nuts w/ babyschön", longTitle] {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: font]))
                XCTAssertEqual(layout.titleWidth(title), ceil(CTLineGetTypographicBounds(line, nil, nil, nil)))
            }
        }
        XCTAssertGreaterThan(medium.titleWidth("Soup To Nuts w/ babyschön"), medium.titleWidth("Zakia"))
        XCTAssertEqual(medium.titleWidth("Zakia"), medium.titleWidth("Zakia").rounded(.up))
        XCTAssertGreaterThan(large.titleWidth("Zakia"), medium.titleWidth("Zakia"), "large uses a bigger font")

        XCTAssertFalse(medium.overflows("Zakia"))
        XCTAssertFalse(medium.overflows("Lower Leisure"))
        XCTAssertFalse(medium.overflows(LiveLaneItem.fallbackTitle))
        XCTAssertTrue(medium.overflows("Soup To Nuts w/ babyschön"))
        XCTAssertTrue(medium.overflows(longTitle))
        XCTAssertFalse(large.overflows("Soup To Nuts w/ babyschön"))
        XCTAssertFalse(large.overflows("Bibio & Dorian Concept"))
        XCTAssertTrue(large.overflows(longTitle))
    }

    func testShortTitleStaysStationaryAtEveryStep() {
        let medium = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium)
        for title in ["Lower Leisure", "Zakia · London", "Live radio"] {
            for step in [0, 1, 7, 1_000_000] {
                XCTAssertEqual(
                    LiveMarquee.presentation(
                        text: title, fontSize: medium.titleFontSize, layout: medium,
                        position: MarqueePosition(step: step), reduceMotion: false
                    ),
                    .stationary(text: title)
                )
            }
        }
    }

    func testMarqueeProgressScrubCoversExactlyOneLoopWithBulletSeparator() {
        let large = ReadoutLayout(widgetSize: largeSize, family: .systemLarge)
        let loop = longTitle + " • "
        let cycle = large.titleWidth(loop)
        func travel(_ progress: Double) -> CGFloat? {
            let presentation = LiveMarquee.presentation(
                text: longTitle, fontSize: large.titleFontSize, layout: large,
                position: MarqueePosition(progress: progress), reduceMotion: false
            )
            guard case let .scrolling(text, offset, firstVisibleCopy, cycleLength) = presentation else { return nil }
            XCTAssertEqual(text, loop)
            XCTAssertEqual(cycleLength, cycle)
            return CGFloat(firstVisibleCopy) * cycleLength + offset
        }
        XCTAssertEqual(travel(0), 0)
        XCTAssertEqual(travel(0.5), cycle / 2)
        XCTAssertEqual(travel(1), cycle)
        XCTAssertEqual(travel(4), cycle, "progress clamps to one loop")
    }

    func testReduceMotionKeepsATruncatedTitleStill() {
        for (size, family) in [(mediumSize, WidgetFamily.systemMedium), (largeSize, .systemLarge)] {
            let layout = ReadoutLayout(widgetSize: size, family: family)
            for position in [MarqueePosition(step: 0), MarqueePosition(step: 12), MarqueePosition(progress: 0.5)] {
                XCTAssertEqual(
                    LiveMarquee.presentation(
                        text: longTitle, fontSize: layout.titleFontSize, layout: layout,
                        position: position, reduceMotion: true
                    ),
                    .stationary(text: longTitle)
                )
            }
        }
    }

    func testLargeKeepsTheTitleAndDetailOnSeparateLines() {
        let large = ReadoutLayout(widgetSize: largeSize, family: .systemLarge)
        let london = "London · until 13:00"
        let longDetail = String(repeating: "Los Angeles · ", count: 5) + "until 13:00"
        let midpoint = MarqueePosition(progress: 0.5)

        func detailPresentation(_ text: String, reduceMotion: Bool = false) -> LiveMarquee.Presentation {
            LiveMarquee.presentation(
                text: text, fontSize: large.detailFontSize, layout: large,
                position: midpoint, reduceMotion: reduceMotion
            )
        }

        XCTAssertEqual(large.titleFontSize, 11)
        XCTAssertEqual(large.detailFontSize, 9)
        XCTAssertEqual(detailPresentation(london), .stationary(text: london))
        let track = longDetail + " • "
        let cycle = large.textWidth(track, fontSize: large.detailFontSize)
        XCTAssertEqual(detailPresentation(longDetail), .scrolling(text: track, offset: cycle / 2, firstVisibleCopy: 0, cycleLength: cycle))
        XCTAssertEqual(detailPresentation(longDetail, reduceMotion: true), .stationary(text: longDetail))
        XCTAssertEqual(
            LiveMarquee.presentation(
                text: "Zakia", fontSize: large.titleFontSize, layout: large,
                position: midpoint, reduceMotion: false
            ),
            .stationary(text: "Zakia")
        )
    }

    func testMediumCombinedLineScrollsEvenWhenTheTitleAndDetailFitSeparately() throws {
        let layout = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium)
        var playback = state(.nts1, playing: true, status: "Playing NTS 1", nts1: "Lower Leisure", nts2: "Zakia")
        playback.nts1Location = "London"
        let item = TunerSnapshot.from(playback).laneItem(for: .nts1)
        XCTAssertEqual(item.mediumDetailSuffix, " · London")
        XCTAssertEqual(item.mediumLine, "Lower Leisure · London")
        XCTAssertEqual(layout.titleFontSize, 9.5)
        XCTAssertFalse(layout.overflows(item.title))
        XCTAssertFalse(layout.overflows(try XCTUnwrap(item.detail)))
        XCTAssertTrue(layout.overflows(item.mediumLine))

        let track = item.mediumLine + " • "
        let cycle = layout.textWidth(track, fontSize: layout.titleFontSize)
        let midpoint = MarqueePosition(progress: 0.5)
        XCTAssertEqual(
            LiveMarquee.presentation(
                text: item.mediumLine, fontSize: layout.titleFontSize, layout: layout,
                position: midpoint, reduceMotion: false
            ),
            .scrolling(text: track, offset: cycle / 2, firstVisibleCopy: 0, cycleLength: cycle)
        )
        XCTAssertEqual(
            LiveMarquee.presentation(
                text: item.mediumLine, fontSize: layout.titleFontSize, layout: layout,
                position: midpoint, reduceMotion: true
            ),
            .stationary(text: item.mediumLine)
        )
        XCTAssertTrue(LiveMarqueeSchedule.needsMotion(state: playback, widgetSize: mediumSize, family: .systemMedium))
        XCTAssertFalse(LiveMarqueeSchedule.needsMotion(state: playback, widgetSize: largeSize, family: .systemLarge))

        playback.nts2Location = playback.nts1Location
        playback.nts1Location = nil
        XCTAssertFalse(LiveMarqueeSchedule.needsMotion(state: playback, widgetSize: mediumSize, family: .systemMedium))
        playback.nts2NowTitle = "Test Pressing"
        XCTAssertTrue(LiveMarqueeSchedule.needsMotion(state: playback, widgetSize: mediumSize, family: .systemMedium))

        playback.nts2Location = String(repeating: "Los Angeles ", count: 8)
        XCTAssertTrue(LiveMarqueeSchedule.needsMotion(state: playback, widgetSize: largeSize, family: .systemLarge))
    }

    func testScheduleHasOneEntryWhenEveryLineFits() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_001)
        let fits = state(.nts1, playing: true, status: "Playing NTS 1", nts1: "Zakia", nts2: nil)
        XCTAssertFalse(LiveMarqueeSchedule.needsMotion(state: fits, widgetSize: mediumSize, family: .systemMedium))
        let schedule = LiveMarqueeSchedule(startingAt: start, needsMotion: false)
        XCTAssertEqual(schedule.steps.count, 1)
        XCTAssertEqual(schedule.steps.first?.date, start)
        XCTAssertEqual(schedule.steps.first?.position.step, 0)
        XCTAssertEqual(schedule.nextRefresh, start.addingTimeInterval(15 * 60))
    }

    func testConnectingGetsThreeGridEntriesAndPauseKeepsScrolling() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_031.5)
        var playback = state(.nts1, playing: true, status: "Connecting NTS 1", nts1: longTitle, nts2: longTitle)
        func schedule() -> LiveMarqueeSchedule {
            let needsMotion = LiveMarqueeSchedule.needsMotion(state: playback, widgetSize: mediumSize, family: .systemMedium)
            return LiveMarqueeSchedule(startingAt: start, needsMotion: needsMotion, interactive: playback.isConnecting)
        }

        let connecting = schedule()
        XCTAssertEqual(connecting.steps.map(\.date.timeIntervalSinceReferenceDate), [800_000_030, 800_000_032, 800_000_034])
        XCTAssertEqual(connecting.steps.map(\.position.step), [15, 0, 1])
        XCTAssertEqual(connecting.steps.map(\.position.burstID), [25_000_000, 25_000_001, 25_000_001])
        XCTAssertEqual(connecting.nextRefresh, connecting.steps.last?.date)

        playback.statusText = "Playing NTS 1"
        let playing = schedule()
        XCTAssertEqual(playing.steps.count, 31)
        XCTAssertEqual(Array(playing.steps.prefix(3)), connecting.steps)
        playback.isPlaying = false
        playback.statusText = "Paused"
        playback.deferMarquee = true
        XCTAssertEqual(schedule().steps, playing.steps)
    }

    func testWallClockRolloverKeepsVisibleCopiesMovingForward() throws {
        let epochStart = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let start = epochStart.addingTimeInterval(30.75)
        let schedule = LiveMarqueeSchedule(startingAt: start, needsMotion: true)
        let reloaded = LiveMarqueeSchedule(startingAt: start.addingTimeInterval(0.5), needsMotion: true)
        XCTAssertEqual(reloaded.steps, schedule.steps)
        XCTAssertEqual(schedule.steps.first?.position, MarqueePosition(step: 15, burstID: 25_000_000))
        XCTAssertEqual(schedule.steps[1].position, MarqueePosition(step: 0, burstID: 25_000_001))
        XCTAssertEqual(schedule.steps.count, 31)
        let firstDate = try XCTUnwrap(schedule.steps.first?.date)
        let lastDate = try XCTUnwrap(schedule.steps.last?.date)
        XCTAssertEqual(lastDate.timeIntervalSince(firstDate), 60)
        XCTAssertEqual(lastDate, epochStart.addingTimeInterval(90))
        XCTAssertEqual(schedule.steps[17].position, MarqueePosition(step: 0, burstID: 25_000_002))
        XCTAssertEqual(schedule.nextRefresh, schedule.steps.last?.date)
        for (index, entry) in schedule.steps.enumerated() {
            XCTAssertEqual(entry.date, epochStart.addingTimeInterval(30 + Double(index) * 2))
            XCTAssertEqual(entry.position.burstID * 16 + entry.position.step, 400_000_015 + index)
        }

        for (size, family) in [(mediumSize, WidgetFamily.systemMedium), (largeSize, .systemLarge)] {
            let track = state(.islandTime, playing: false, status: "Paused", nts1: "Zakia", nts2: longTitle)
            XCTAssertTrue(LiveMarqueeSchedule.needsMotion(state: track, widgetSize: size, family: family))
            let layout = ReadoutLayout(widgetSize: size, family: family)
            let titles = family == .systemMedium ? [longTitle, "Soup To Nuts · London"] : [longTitle]
            for title in titles {
                func presentation(_ position: MarqueePosition) -> LiveMarquee.Presentation {
                    LiveMarquee.presentation(
                        text: title, fontSize: layout.titleFontSize, layout: layout,
                        position: position, reduceMotion: false
                    )
                }
                let end = MarqueePosition(step: 16, burstID: 25_000_000)
                XCTAssertEqual(presentation(end), presentation(schedule.steps[1].position))
                let nextEnd = MarqueePosition(step: 16, burstID: 25_000_001)
                XCTAssertEqual(presentation(nextEnd), presentation(schedule.steps[17].position))

                var previous: (copy: Int, offset: CGFloat)?
                for entry in schedule.steps {
                    guard case let .scrolling(_, offset, copy, cycle) = presentation(entry.position) else {
                        return XCTFail("expected \(title) to scroll")
                    }
                    if let previous {
                        XCTAssertGreaterThanOrEqual(copy, previous.copy)
                        let advance = CGFloat(copy - previous.copy) * cycle + offset - previous.offset
                        XCTAssertGreaterThan(advance, 0)
                        XCTAssertLessThan(advance, cycle)
                    }
                    previous = (copy, offset)
                }
            }
        }
    }

    /// Timeline steps only change the marquee position: every entry carries
    /// the unchanged state, both lanes keep linking to their own channel, and
    /// building the schedule never reaches the playback controller.
    @MainActor
    func testTimelineStepsNeverSwitchPlayback() {
        let spy = MockPlaybackController()
        let original = PlaybackControllerLocator.controller
        PlaybackControllerLocator.controller = spy
        defer { PlaybackControllerLocator.controller = original }

        let playing = state(.islandTime, playing: true, status: "Playing Island Time", nts1: longTitle, nts2: longTitle)
        let before = playing
        let needsMotion = LiveMarqueeSchedule.needsMotion(state: playing, widgetSize: mediumSize, family: .systemMedium)
        let steps = LiveMarqueeSchedule(startingAt: .now, needsMotion: needsMotion).steps
        XCTAssertGreaterThan(steps.count, 1)

        let snapshot = TunerSnapshot.from(playing)
        let layout = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium)
        for step in steps {
            for lane in LiveLane.allCases {
                let item = snapshot.laneItem(for: lane)
                _ = LiveMarquee.presentation(
                    text: item.mediumLine, fontSize: layout.titleFontSize, layout: layout,
                    position: step.position, reduceMotion: false
                )
                XCTAssertEqual(TunerActions.widget.play(item.station), WidgetAction.play(lane.station).url)
            }
        }

        XCTAssertEqual(playing, before)
        XCTAssertEqual(snapshot.current, .islandTime)
        XCTAssertTrue(spy.playedStations.isEmpty)
        XCTAssertEqual(spy.toggleCallCount, 0)
        XCTAssertTrue(spy.volumeDeltas.isEmpty)
    }
}

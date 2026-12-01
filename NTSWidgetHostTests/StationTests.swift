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

    func testMediumReadoutFitsInsideLeftPanelBelowButtons() {
        XCTAssertEqual(medium.mediumReadoutFrame.minX, 0)
        XCTAssertEqual(medium.mediumReadoutFrame.width, medium.leftWidth)
        XCTAssertGreaterThan(medium.mediumReadoutFrame.height, 55)
        XCTAssertLessThanOrEqual(medium.mediumReadoutFrame.maxY, medium.size.height)
        XCTAssertFalse(medium.mediumReadoutFrame.intersects(medium.dialFrame))
    }

    /// The readout box holds both lanes and never reaches the dial, the
    /// channel buttons, or (on large) the faceplate, across widths.
    func testReadoutBoxStaysInItsPanelAtEveryWidth() {
        for width in stride(from: 300, through: 380, by: 2) {
            let mediumSize = CGSize(width: CGFloat(width), height: 148)
            let faceplate = FaceplateLayout(widgetSize: mediumSize, family: .systemMedium)
            let box = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium).boxFrame
            XCTAssertTrue(faceplate.mediumReadoutFrame.contains(box), "medium \(width): \(box)")
            XCTAssertFalse(box.intersects(faceplate.dialFrame), "medium \(width)")
            XCTAssertFalse(box.intersects(faceplate.airplayButtonFrame), "medium \(width)")

            let largeSize = CGSize(width: CGFloat(width), height: 354)
            let largeFaceplate = FaceplateLayout(widgetSize: largeSize, family: .systemLarge)
            let largeBox = ReadoutLayout(widgetSize: largeSize, family: .systemLarge).boxFrame
            XCTAssertGreaterThan(largeBox.minY, largeFaceplate.size.height, "large \(width)")
            XCTAssertLessThanOrEqual(largeBox.maxY, largeSize.height, "large \(width)")
            XCTAssertLessThanOrEqual(largeBox.maxX, largeSize.width, "large \(width)")
        }
    }

    func testBothLanesGetARoomyRowAndATitleLane() {
        let size = CGSize(width: 338, height: 148)
        let mediumReadout = ReadoutLayout(widgetSize: size, family: .systemMedium)
        let largeReadout = ReadoutLayout(widgetSize: CGSize(width: 338, height: 354), family: .systemLarge)
        XCTAssertGreaterThanOrEqual(mediumReadout.rowHeight, 24)
        XCTAssertGreaterThanOrEqual(largeReadout.rowHeight, 38)
        XCTAssertGreaterThan(mediumReadout.laneWidth, 100)
        XCTAssertGreaterThan(largeReadout.laneWidth, 260)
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
    func testMixtapeKeysArePairwiseDisjoint() {
        for width in stride(from: 300, through: 380, by: 1) {
            for (name, family, height) in [("medium", WidgetFamily.systemMedium, 148.0), ("large", .systemLarge, 354.0)] {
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

/// The readout's two permanent lanes and their right-to-left marquee.
final class LiveReadoutTests: XCTestCase {
    private let mediumSize = CGSize(width: 338, height: 148)
    private let largeSize = CGSize(width: 338, height: 354)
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
    }

    func testTitleWidthIsDeterministicAndDrivesOverflow() {
        let medium = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium)
        let large = ReadoutLayout(widgetSize: largeSize, family: .systemLarge)
        XCTAssertEqual(medium.titleWidth(longTitle), medium.titleWidth(longTitle))
        XCTAssertGreaterThan(medium.titleWidth("Soup To Nuts w/ babyschön"), medium.titleWidth("Zakia"))
        XCTAssertEqual(medium.titleWidth("Zakia"), medium.titleWidth("Zakia").rounded(.up))
        XCTAssertGreaterThan(large.titleWidth("Zakia"), medium.titleWidth("Zakia"), "large uses a bigger font")

        XCTAssertFalse(medium.overflows("Zakia"))
        XCTAssertFalse(medium.overflows(LiveLaneItem.fallbackTitle))
        XCTAssertTrue(medium.overflows(longTitle))
        XCTAssertFalse(large.overflows("Bibio & Dorian Concept"))
        XCTAssertTrue(large.overflows(longTitle))
    }

    func testShortTitleStaysStationaryAtEveryStep() {
        let medium = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium)
        for step in [0, 1, 7, 1_000_000] {
            XCTAssertEqual(
                LiveMarquee.presentation(title: "Zakia", layout: medium, position: MarqueePosition(step: step), reduceMotion: false),
                .stationary
            )
        }
    }

    func testTruncatedTitleLoopsRightToLeft() {
        let medium = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium)
        let cycle = medium.titleWidth(longTitle) + LiveMarquee.gap
        var previousOffset: CGFloat = -1
        var previousLoop = 0
        var wrapped = false
        let stepsPerLoop = Int((cycle / LiveMarquee.stepDistance).rounded(.up))
        for step in 0...(stepsPerLoop * 2) {
            let presentation = LiveMarquee.presentation(title: longTitle, layout: medium, position: MarqueePosition(step: step), reduceMotion: false)
            guard case let .scrolling(offset, loop, cycleLength) = presentation else {
                return XCTFail("step \(step) should scroll")
            }
            XCTAssertEqual(cycleLength, cycle)
            XCTAssertGreaterThanOrEqual(offset, 0)
            XCTAssertLessThan(offset, cycleLength)
            XCTAssertEqual(CGFloat(loop) * cycleLength + offset, CGFloat(step) * LiveMarquee.stepDistance, accuracy: 0.001)
            if loop == previousLoop {
                // Growing leftward offset moves the text right to left.
                XCTAssertGreaterThan(offset, previousOffset, "step \(step)")
            } else {
                XCTAssertEqual(loop, previousLoop + 1, "loops advance one at a time")
                wrapped = true
            }
            previousOffset = offset
            previousLoop = loop
        }
        XCTAssertTrue(wrapped, "the marquee must wrap into a new loop")
        XCTAssertGreaterThanOrEqual(LiveMarquee.gap, LiveMarquee.stepDistance, "a wrap step must never expose the track end")
    }

    func testMarqueeProgressScrubCoversExactlyOneLoop() {
        let large = ReadoutLayout(widgetSize: largeSize, family: .systemLarge)
        let cycle = large.titleWidth(longTitle) + LiveMarquee.gap
        func offset(_ progress: Double) -> CGFloat? {
            let presentation = LiveMarquee.presentation(title: longTitle, layout: large, position: MarqueePosition(progress: progress), reduceMotion: false)
            guard case let .scrolling(offset, _, _) = presentation else { return nil }
            return offset
        }
        XCTAssertEqual(offset(0), 0)
        XCTAssertEqual(offset(0.5), cycle / 2)
        XCTAssertEqual(offset(1), cycle, "progress 1 is one whole loop, drawn identically to 0")
        XCTAssertEqual(offset(4), cycle, "progress clamps to one loop")
    }

    func testReduceMotionKeepsATruncatedTitleStill() {
        for (size, family) in [(mediumSize, WidgetFamily.systemMedium), (largeSize, .systemLarge)] {
            let layout = ReadoutLayout(widgetSize: size, family: family)
            for position in [MarqueePosition(step: 0), MarqueePosition(step: 12), MarqueePosition(progress: 0.5)] {
                XCTAssertEqual(
                    LiveMarquee.presentation(title: longTitle, layout: layout, position: position, reduceMotion: true),
                    .stationary
                )
            }
        }
    }

    func testScheduleHasOneEntryWhenEveryTitleFits() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_001)
        let fits = state(.nts1, playing: true, status: "Playing NTS 1", nts1: "Zakia", nts2: nil)
        XCTAssertFalse(LiveMarqueeSchedule.needsMotion(state: fits, widgetSize: mediumSize, family: .systemMedium))
        let steps = LiveMarqueeSchedule.steps(startingAt: start, needsMotion: false)
        XCTAssertEqual(steps, [LiveMarqueeSchedule.Step(date: start, step: 400_000_000)])
    }

    func testScheduleStepsAcrossTheRefreshWindowWhenALaneOverflows() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_001)
        let overflowing = state(.islandTime, playing: true, status: "Playing Island Time", nts1: "Zakia", nts2: longTitle)
        XCTAssertTrue(LiveMarqueeSchedule.needsMotion(state: overflowing, widgetSize: mediumSize, family: .systemMedium))
        XCTAssertTrue(LiveMarqueeSchedule.needsMotion(state: overflowing, widgetSize: largeSize, family: .systemLarge))

        let steps = LiveMarqueeSchedule.steps(startingAt: start, needsMotion: true)
        // An unaligned start adds one entry before the first aligned step.
        XCTAssertEqual(steps.count, Int(LiveMarqueeSchedule.refreshWindow / LiveMarquee.stepInterval) + 1)
        XCTAssertEqual(steps.first?.date, start)
        XCTAssertEqual(steps.first?.step, 400_000_000)
        for (previous, next) in zip(steps, steps.dropFirst()) {
            XCTAssertEqual(next.step, previous.step + 1)
            XCTAssertLessThanOrEqual(next.date.timeIntervalSince(previous.date), LiveMarquee.stepInterval)
            XCTAssertEqual(next.date.timeIntervalSinceReferenceDate, Double(next.step) * LiveMarquee.stepInterval)
        }
        XCTAssertLessThan(steps.last!.date, start.addingTimeInterval(LiveMarqueeSchedule.refreshWindow))

        // A reload later in the window continues the same loop position.
        let reload = LiveMarqueeSchedule.steps(startingAt: start.addingTimeInterval(61), needsMotion: true)
        XCTAssertEqual(reload.first?.step, steps.first { $0.date >= start.addingTimeInterval(60) }?.step)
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
        let steps = LiveMarqueeSchedule.steps(startingAt: .now, needsMotion: needsMotion)
        XCTAssertGreaterThan(steps.count, 1)

        let snapshot = TunerSnapshot.from(playing)
        let layout = ReadoutLayout(widgetSize: mediumSize, family: .systemMedium)
        for step in steps {
            for lane in LiveLane.allCases {
                let item = snapshot.laneItem(for: lane)
                _ = LiveMarquee.presentation(title: item.title, layout: layout, position: MarqueePosition(step: step.step), reduceMotion: false)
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

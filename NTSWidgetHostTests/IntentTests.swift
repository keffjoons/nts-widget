import XCTest
@testable import NTSWidgetHost

final class FirstLaunchSetupPolicyTests: XCTestCase {
    func testLaunchOnlyPresentsForFirstDirectLaunchOutsideTests() {
        let flags = [false, true]
        for isTest in flags {
            for skipEnv in flags {
                for receivedURL in flags {
                    for hasShownBefore in flags {
                        let presents = FirstLaunchSetupPolicy.shouldPresentOnLaunch(
                            isTest: isTest,
                            skipEnv: skipEnv,
                            receivedURL: receivedURL,
                            hasShownBefore: hasShownBefore
                        )
                        XCTAssertEqual(
                            presents,
                            [isTest, skipEnv, receivedURL, hasShownBefore] == [false, false, false, false],
                            "isTest=\(isTest) skipEnv=\(skipEnv) receivedURL=\(receivedURL) hasShownBefore=\(hasShownBefore)"
                        )
                    }
                }
            }
        }
    }

    func testReopenHonorsTestAndEnvironmentOptOuts() {
        XCTAssertTrue(FirstLaunchSetupPolicy.shouldPresentOnReopen(isTest: false, skipEnv: false))
        XCTAssertFalse(FirstLaunchSetupPolicy.shouldPresentOnReopen(isTest: true, skipEnv: false))
        XCTAssertFalse(FirstLaunchSetupPolicy.shouldPresentOnReopen(isTest: false, skipEnv: true))
        XCTAssertFalse(FirstLaunchSetupPolicy.shouldPresentOnReopen(isTest: true, skipEnv: true))
    }
}

final class IntentTests: XCTestCase {
    func testIntentsRemainHostRoutedForDurablePlayback() {
        XCTAssertTrue(PlayStationIntent.openAppWhenRun)
        XCTAssertTrue(TogglePlaybackIntent.openAppWhenRun)
    }

    @MainActor
    func testHostRequiredControllerDoesNotMutateStateOutsideHost() async throws {
        let initialState = SharedPlayerState(
            currentStation: .nts1,
            isPlaying: false,
            statusText: "Paused",
            lastError: nil,
            updatedAt: .now
        )
        let store = InMemorySharedPlayerStateStore(initialState: initialState)
        let sut = HostRequiredPlaybackController(stateStore: store)

        _ = try await sut.play(station: .nts2)
        _ = try await sut.togglePlayback()

        XCTAssertEqual(store.savedStates.count, 0)
        XCTAssertFalse(sut.currentState().isPlaying)
        XCTAssertEqual(sut.currentState().currentStation, .nts1)
    }

    @MainActor
    func testPlayStationIntentSelectsRequestedStation() async throws {
        let mock = MockPlaybackController()
        PlaybackControllerLocator.controller = mock

        let intent = PlayStationIntent(station: .nts2)
        _ = try await intent.perform()

        XCTAssertEqual(mock.playedStations, [.nts2])
        XCTAssertEqual(mock.currentState().currentStation, .nts2)
    }

    @MainActor
    func testTogglePlaybackIntentKeepsCurrentStation() async throws {
        let initialState = SharedPlayerState(
            currentStation: .nts1,
            isPlaying: true,
            statusText: "Playing NTS 1",
            lastError: nil,
            updatedAt: .now
        )
        let mock = MockPlaybackController(initialState: initialState)
        PlaybackControllerLocator.controller = mock

        let intent = TogglePlaybackIntent()
        _ = try await intent.perform()

        XCTAssertEqual(mock.toggleCallCount, 1)
        XCTAssertEqual(mock.currentState().currentStation, .nts1)
    }
}

/// The widget's controls are `ntsradio://` links, not App Intents — see
/// `WidgetAction` for why. These guard the encoding both sides depend on.
final class WidgetActionTests: XCTestCase {
    func testPlayActionRoundTripsPerStation() {
        for station in Station.allCases {
            let action = WidgetAction.play(station)

            XCTAssertEqual(WidgetAction(url: action.url), action, station.rawValue)
        }
    }

    func testToggleActionRoundTrips() {
        XCTAssertEqual(WidgetAction(url: WidgetAction.toggle.url), .toggle)
    }

    func testToggleMixtapeActionRoundTrips() {
        let action = WidgetAction.toggleMixtape
        XCTAssertEqual(action.url.absoluteString, "ntsradio://mixtape")
        XCTAssertEqual(WidgetAction(url: action.url), action)
        XCTAssertEqual(TunerActions.widget.toggleMixtape, action.url)
    }

    /// The scheme is declared in NTSWidgetHost/Info.plist; if these drift, taps
    /// stop reaching the app and the widget silently does nothing.
    func testURLsUseTheDeclaredScheme() {
        XCTAssertEqual(WidgetAction.toggle.url.scheme, "ntsradio")
        XCTAssertEqual(WidgetAction.play(.nts2).url.scheme, "ntsradio")
        XCTAssertEqual(AppConstants.urlScheme, "ntsradio")
    }

    func testPlayURLNamesTheStation() {
        XCTAssertEqual(WidgetAction.play(.nts2).url.absoluteString, "ntsradio://play?station=nts2")
        XCTAssertEqual(WidgetAction.toggle.url.absoluteString, "ntsradio://toggle")
    }

    func testUnrelatedOrMalformedURLsAreRejected() {
        let rejected = [
            "https://play?station=nts1",      // wrong scheme
            "ntsradio://unknown",             // unknown action
            "ntsradio://play",                // missing station
            "ntsradio://play?station=nts9",   // unknown station
            "ntsradio://volume",              // missing delta
            "ntsradio://volume?delta=left",   // unknown delta
            "ntsradio://volume?delta=",       // empty delta
            "ntsradio://vol?delta=up",        // wrong host
            "https://volume?delta=up"         // wrong scheme
        ]

        for raw in rejected {
            let url = URL(string: raw)!
            XCTAssertNil(WidgetAction(url: url), raw)
        }
    }

    func testVolumeActionsRoundTrip() {
        for direction in [VolumeDirection.up, .down] {
            let action = WidgetAction.adjustVolume(direction)

            XCTAssertEqual(WidgetAction(url: action.url), action, direction.rawValue)
        }
    }

    func testVolumeURLsNameTheDelta() {
        XCTAssertEqual(WidgetAction.adjustVolume(.up).url.absoluteString, "ntsradio://volume?delta=up")
        XCTAssertEqual(WidgetAction.adjustVolume(.down).url.absoluteString, "ntsradio://volume?delta=down")
        XCTAssertEqual(WidgetAction(url: URL(string: "ntsradio://volume?delta=up")!), .adjustVolume(.up))
        XCTAssertEqual(WidgetAction(url: URL(string: "ntsradio://volume?delta=down")!), .adjustVolume(.down))
    }

    func testVolumeDirectionStepsOneDetent() {
        XCTAssertEqual(VolumeDirection.up.delta, 0.1, accuracy: 0.0001)
        XCTAssertEqual(VolumeDirection.down.delta, -0.1, accuracy: 0.0001)
    }

    func testAirPlayActionRoundTrips() {
        XCTAssertEqual(WidgetAction.airplay.url.absoluteString, "ntsradio://airplay")
        XCTAssertEqual(WidgetAction(url: WidgetAction.airplay.url), .airplay)
    }

    /// The widget's AirPlay icon must open the AirPlay URL.
    func testWidgetActionsWireAirPlayLink() {
        XCTAssertEqual(TunerActions.widget.airplay, WidgetAction.airplay.url)
    }
}

@MainActor
final class WidgetActionURLHandlerTests: XCTestCase {
    func testMixtapeLinkTargetsTheDialedStationAndPlaysTheCapCue() async {
        let cases: [(String, Station?, Bool, Station, Station, HardwareSoundCue)] = [
            ("NTS 1 playing", .nts1, true, .islandTime, .islandTime, .capPlay),
            ("NTS 2 paused", .nts2, false, .islandTime, .islandTime, .capPlay),
            ("Idle", nil, false, .islandTime, .islandTime, .capPlay),
            ("Dialed mixtape paused", .islandTime, false, .islandTime, .islandTime, .capPlay),
            ("Dialed mixtape playing", .islandTime, true, .islandTime, .islandTime, .capPause),
            ("Live station stored as mixtape", .nts2, true, .nts2, .poolside, .capPlay),
        ]

        for (name, station, isPlaying, dialedMixtape, expectedStation, cue) in cases {
            var state = SharedPlayerState.idle()
            state.currentStation = station
            state.isPlaying = isPlaying
            state.dialedMixtape = dialedMixtape
            let controller = MockPlaybackController(initialState: state)
            let sounds = RecordingSounds()
            let handler = WidgetActionURLHandler(
                controller: { controller },
                soundEffects: sounds,
                currentState: { controller.currentState() }
            )

            let playback = handler.perform(.toggleMixtape)
            XCTAssertEqual(sounds.events, [.play(cue)], name)
            XCTAssertTrue(controller.playedStations.isEmpty, name)

            await playback.value

            XCTAssertEqual(controller.playedStations, [expectedStation], name)
            XCTAssertEqual(controller.toggleCallCount, 0, name)
            XCTAssertEqual(sounds.events, [.play(cue)], name)
        }
    }

    func testAirPlayLinkInvokesPresenter() async {
        let controller = MockPlaybackController()
        var airplayCalls = 0
        let handler = WidgetActionURLHandler(
            controller: { controller },
            presentAirPlay: { airplayCalls += 1 }
        )

        await handler.perform(.airplay).value

        XCTAssertEqual(airplayCalls, 1)
        XCTAssertTrue(controller.playedStations.isEmpty)
        XCTAssertEqual(controller.toggleCallCount, 0)
    }

    func testVolumeLinksStepTheHostController() async {
        var initial = SharedPlayerState.idle()
        initial.volume = 0.5
        let controller = MockPlaybackController(initialState: initial)
        let handler = WidgetActionURLHandler(controller: { controller })

        await handler.perform(.adjustVolume(.up)).value
        XCTAssertEqual(controller.currentState().volume, 0.6, accuracy: 0.0001)

        await handler.perform(.adjustVolume(.down)).value
        await handler.perform(.adjustVolume(.down)).value
        XCTAssertEqual(controller.currentState().volume, 0.4, accuracy: 0.0001)

        XCTAssertEqual(controller.volumeDeltas.count, 3)
        XCTAssertEqual(controller.volumeDeltas[0], VolumeDirection.up.delta, accuracy: 0.0001)
        XCTAssertEqual(controller.volumeDeltas[1], VolumeDirection.down.delta, accuracy: 0.0001)
        XCTAssertTrue(controller.playedStations.isEmpty)
        XCTAssertEqual(controller.toggleCallCount, 0)
    }
}

import AVFoundation
import XCTest
@testable import NTSWidgetHost

final class RadioPlayerServiceTests: XCTestCase {
    private static var offlineMetadata: StubMetadataService {
        StubMetadataService(results: [.failure(URLError(.notConnectedToInternet))])
    }

    @MainActor
    func testIdleToPlayNTS1() async throws {
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sounds = RecordingSounds()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata,
            initialState: .idle(),
            soundEffects: sounds
        )

        // `play` reports Connecting synchronously so the widget gets immediate
        // feedback; Playing only arrives once the engine confirms it.
        let connecting = try await sut.play(station: .nts1)

        XCTAssertEqual(connecting.currentStation, .nts1)
        XCTAssertEqual(connecting.statusText, "Connecting NTS 1")
        XCTAssertEqual(engine.loadedURLs.last, Station.nts1.streamURL)
        XCTAssertEqual(engine.playCallCount, 1)
        XCTAssertEqual(reloader.reloadCallCount, 1)
        XCTAssertEqual(sounds.events, [.stopDial, .start])

        await simulateAndDrain(engine, .playing)

        XCTAssertEqual(sut.currentState().currentStation, .nts1)
        XCTAssertTrue(sut.currentState().isPlaying)
        XCTAssertEqual(sut.currentState().statusText, "Playing NTS 1")
        XCTAssertEqual(reloader.reloadCallCount, 2)
        XCTAssertEqual(sounds.events, [.stopDial, .start, .stop(playLock: true)])

        await simulateAndDrain(engine, .playing)
        XCTAssertEqual(sounds.events, [.stopDial, .start, .stop(playLock: true)])
        XCTAssertEqual(reloader.reloadCallCount, 2)

        await simulateAndDrain(engine, .connecting)
        XCTAssertEqual(sounds.events.last, .start)
        await simulateAndDrain(engine, .playing)
        XCTAssertEqual(sounds.events.last, .stop(playLock: true))
        await simulateAndDrain(engine, .connecting)
        await simulateAndDrain(engine, .failed("No signal"))
        XCTAssertEqual(sounds.events.suffix(3), [.start, .stopDial, .stop(playLock: false)])
    }

    @MainActor
    func testSwitchFromNTS1ToNTS2() async throws {
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata,
            initialState: .idle()
        )

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        _ = try await sut.play(station: .nts2)
        await simulateAndDrain(engine, .playing)

        let state = sut.currentState()
        XCTAssertEqual(state.currentStation, .nts2)
        XCTAssertTrue(state.isPlaying)
        XCTAssertEqual(state.statusText, "Playing NTS 2")
        XCTAssertEqual(engine.loadedURLs, [Station.nts1.streamURL, Station.nts2.streamURL])
    }

    @MainActor
    func testPlayingAndPausingTheDialedMixtapeKeepsTheDialStill() async throws {
        var initial = SharedPlayerState.idle()
        initial.dialedMixtape = .islandTime
        initial.dialStepOffset = initial.dialPosition + Station.mixtapes.count
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: initial)
        let sounds = RecordingSounds()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: MockWidgetReloader(),
            metadataService: Self.offlineMetadata,
            soundEffects: sounds
        )

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        let live = sut.currentState()
        XCTAssertEqual(live.currentStation, .nts1)
        XCTAssertTrue(live.isPlaying)
        XCTAssertEqual(live.dialStepOffset, initial.dialStepOffset)
        let liveSoundCount = sounds.events.count

        _ = try await sut.play(station: live.dialedMixtape)
        await simulateAndDrain(engine, .playing)
        let mixtape = sut.currentState()
        XCTAssertEqual(mixtape.currentStation, initial.dialedMixtape)
        XCTAssertTrue(mixtape.isPlaying)
        XCTAssertEqual(mixtape.dialStepOffset, live.dialStepOffset)
        XCTAssertEqual(engine.loadedURLs, [Station.nts1.streamURL, initial.dialedMixtape.streamURL])
        XCTAssertEqual(engine.pauseCallCount, 0)

        let paused = try await sut.play(station: mixtape.dialedMixtape)
        XCTAssertEqual(paused.currentStation, initial.dialedMixtape)
        XCTAssertFalse(paused.isPlaying)
        XCTAssertEqual(paused.dialStepOffset, live.dialStepOffset)
        XCTAssertEqual(store.load().dialStepOffset, live.dialStepOffset)
        XCTAssertEqual(engine.playCallCount, 2)
        XCTAssertEqual(engine.pauseCallCount, 1)
        XCTAssertEqual(Array(sounds.events.dropFirst(liveSoundCount)), [
            .start, .stop(playLock: true), .stopDial, .stop(playLock: false),
        ])
    }

    @MainActor
    func testPlayingToPaused() async throws {
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sounds = RecordingSounds()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata,
            initialState: .idle(),
            soundEffects: sounds
        )

        _ = try await sut.play(station: .nts1)
        engine.simulateEngineState(.playing)
        let paused = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .paused)
        await simulateAndDrain(engine, .playing)

        XCTAssertFalse(paused.isPlaying)
        XCTAssertEqual(paused.statusText, "Paused")
        XCTAssertEqual(paused.currentStation, .nts1)
        XCTAssertEqual(engine.pauseCallCount, 1)
        XCTAssertFalse(store.load().deferMarquee)
        XCTAssertFalse(sut.state.isPlaying)
        XCTAssertEqual(sounds.events, [.stopDial, .start, .stopDial, .stop(playLock: false)])
        XCTAssertEqual(reloader.reloadCallCount, 2)
    }

    @MainActor
    func testMixtapeTurnsPersistAcrossWrapsAndLiveSwitches() async throws {
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let sounds = RecordingSounds()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: MockWidgetReloader(),
            metadataService: Self.offlineMetadata,
            soundEffects: sounds
        )

        func checkDial(_ station: Station, _ offset: Int, _ steps: Int, file: StaticString = #filePath, line: UInt = #line) {
            let saved = store.load()
            let snapshot = TunerSnapshot.from(saved)
            XCTAssertEqual(saved.dialedMixtape, station, file: file, line: line)
            XCTAssertEqual(saved.dialStepOffset, offset, file: file, line: line)
            XCTAssertEqual(saved.lastDialTurnSteps, steps, file: file, line: line)
            XCTAssertEqual(snapshot.dialStepOffset, offset, file: file, line: line)
            XCTAssertEqual(snapshot.lastDialTurnSteps, steps, file: file, line: line)
        }

        _ = try await sut.play(station: .fieldRecordings)
        checkDial(.fieldRecordings, -1, 1)
        _ = try await sut.play(station: .poolside)
        checkDial(.poolside, 0, 1)
        _ = try await sut.play(station: .feelings)
        checkDial(.feelings, 8, 8)
        _ = try await sut.play(station: .fieldRecordings)
        checkDial(.fieldRecordings, 15, 7)
        _ = try await sut.play(station: .slowFocus)
        checkDial(.slowFocus, 17, 2)
        XCTAssertEqual(sounds.events, [
            .turn(1), .start,
            .stop(playLock: false), .turn(1), .start,
            .stop(playLock: false), .turn(8), .start,
            .stop(playLock: false), .turn(7), .start,
            .stop(playLock: false), .turn(2), .start,
        ])

        _ = try await sut.play(station: .nts2)
        checkDial(.slowFocus, 17, 2)
        XCTAssertEqual(sounds.events.suffix(3), [.stop(playLock: false), .stopDial, .start])
        await simulateAndDrain(engine, .playing)
        XCTAssertEqual(sounds.events.last, .stop(playLock: true))
        checkDial(.slowFocus, 17, 2)

        _ = try await sut.togglePlayback()
        XCTAssertEqual(sounds.events.suffix(2), [.stopDial, .stop(playLock: false)])
        checkDial(.slowFocus, 17, 2)
    }

    @MainActor
    func testPausedToResumed() async throws {
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata,
            initialState: .idle()
        )

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        _ = try await sut.togglePlayback()
        _ = try await sut.togglePlayback()
        await simulateAndDrain(engine, .playing)

        let resumed = sut.currentState()
        XCTAssertTrue(resumed.isPlaying)
        XCTAssertEqual(resumed.currentStation, .nts1)
        XCTAssertEqual(resumed.statusText, "Playing NTS 1")
        XCTAssertEqual(engine.playCallCount, 2)
    }

    @MainActor
    func testLaunchDoesNotAutoplayPersistedPlayingState() async throws {
        let persistedPlayingState = SharedPlayerState(
            currentStation: .nts1,
            isPlaying: true,
            statusText: "Playing NTS 1",
            lastError: nil,
            updatedAt: .now
        )
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: persistedPlayingState)
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata
        )

        XCTAssertEqual(engine.playCallCount, 0)
        XCTAssertEqual(engine.pauseCallCount, 1)
        XCTAssertFalse(sut.currentState().isPlaying)
        XCTAssertEqual(sut.currentState().currentStation, .nts1)
        XCTAssertEqual(sut.currentState().statusText, "Paused")
        XCTAssertFalse(store.load().isPlaying)
        XCTAssertEqual(store.load().currentStation, .nts1)
        XCTAssertEqual(store.load().statusText, "Paused")
    }

    @MainActor
    func testLaunchClearsPersistedMarqueeDeferralAndReloads() {
        var persisted = SharedPlayerState.idle()
        persisted.deferMarquee = true
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: persisted)
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata
        )

        XCTAssertFalse(sut.state.deferMarquee)
        XCTAssertFalse(store.load().deferMarquee)
        XCTAssertEqual(reloader.reloadCallCount, 1)
        XCTAssertEqual(engine.playCallCount, 0)
        XCTAssertEqual(engine.pauseCallCount, 0)
    }

    @MainActor
    func testFailureTransitionsToErrorIdleState() async throws {
        let engine = MockRadioPlaybackEngine()
        engine.loadError = DummyPlaybackError.streamUnavailable
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sounds = RecordingSounds()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata,
            initialState: .idle(),
            soundEffects: sounds
        )

        let failed = try await sut.play(station: .nts1)

        XCTAssertFalse(failed.isPlaying)
        XCTAssertEqual(failed.statusText, "Unavailable")
        XCTAssertEqual(failed.lastError, "Stream unavailable")
        // The station stays selected so the widget can say which stream failed
        // rather than falling back to a blank idle state.
        XCTAssertEqual(failed.currentStation, .nts1)
        // Connecting, then Unavailable — both are meaningful transitions.
        XCTAssertEqual(reloader.reloadCallCount, 2)
        XCTAssertEqual(sounds.events, [.stopDial, .start, .stopDial, .stop(playLock: false)])
    }

    @MainActor
    func testLaunchSetsEngineToFullVolume() {
        var persisted = SharedPlayerState.idle()
        persisted.volume = 0.4
        let engine = MockRadioPlaybackEngine()

        _ = RadioPlayerService(
            engine: engine,
            stateStore: InMemorySharedPlayerStateStore(initialState: persisted),
            widgetReloader: MockWidgetReloader(),
            metadataService: Self.offlineMetadata
        )

        XCTAssertEqual(engine.recordedVolumes, [1.0])
    }

    @MainActor
    func testAdjustVolumeStepsPersistsAndReloads() async {
        var initial = SharedPlayerState.idle()
        initial.volume = 0.8
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: initial)
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata,
            initialState: initial
        )

        let up = await sut.adjustVolume(delta: 0.1)
        let down = await sut.adjustVolume(delta: -0.1)
        _ = await sut.adjustVolume(delta: -0.1)

        XCTAssertEqual(up.volume, 0.9, accuracy: 0.0001)
        XCTAssertEqual(down.volume, 0.8, accuracy: 0.0001)
        XCTAssertEqual(sut.currentState().volume, 0.7, accuracy: 0.0001)
        // Initial launch value, then one per step.
        XCTAssertEqual(engine.recordedVolumes.count, 4)
        XCTAssertEqual(engine.recordedVolumes.last ?? -1, 0.7, accuracy: 0.0001)
        XCTAssertEqual(store.load().volume, 0.7, accuracy: 0.0001)
        // Volume-only changes must not be deduped away.
        XCTAssertEqual(reloader.reloadCallCount, 3)
        XCTAssertEqual(store.savedStates.count, 3)
    }

    @MainActor
    func testAdjustVolumeClampsAndDedupesAtTheLimits() async {
        var loud = SharedPlayerState.idle()
        loud.volume = 0.95
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: loud)
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata,
            initialState: loud
        )

        _ = await sut.adjustVolume(delta: 0.1)
        _ = await sut.adjustVolume(delta: 0.1)

        XCTAssertEqual(sut.currentState().volume, 1.0)
        XCTAssertEqual(engine.recordedVolumes.last, 1.0)
        // The second step is a no-op at the ceiling: no extra save or reload.
        XCTAssertEqual(reloader.reloadCallCount, 1)

        for _ in 0..<12 {
            _ = await sut.adjustVolume(delta: -0.1)
        }

        XCTAssertEqual(sut.currentState().volume, 0.0)
        XCTAssertEqual(engine.recordedVolumes.last, 0.0)
        XCTAssertEqual(store.load().volume, 0.0)
        XCTAssertEqual(reloader.reloadCallCount, 11)
    }

    /// Regression: an off-grid value just under the ceiling used to be
    /// treated as equivalent to 1.0, so volume-up set the engine to 1.0 but
    /// never saved it, leaving the widget showing the stale 0.99995.
    @MainActor
    func testAdjustVolumeUpFromJustBelowCeilingSavesOne() async {
        var nearlyMax = SharedPlayerState.idle()
        nearlyMax.volume = 0.99995
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: nearlyMax)
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: Self.offlineMetadata,
            initialState: nearlyMax
        )

        _ = await sut.adjustVolume(delta: 0.1)

        XCTAssertEqual(sut.currentState().volume, 1.0)
        XCTAssertEqual(engine.recordedVolumes.last, 1.0)
        XCTAssertEqual(store.load().volume, 1.0)
        XCTAssertEqual(store.savedStates.count, 1)
        XCTAssertEqual(reloader.reloadCallCount, 1)
    }

    func testClampedVolumeSnapsToHundredths() {
        XCTAssertEqual(SharedPlayerState.clampedVolume(0.99995), 1.0)
        XCTAssertEqual(SharedPlayerState.clampedVolume(0.00004), 0.0)
        XCTAssertEqual(SharedPlayerState.clampedVolume(0.7000000001), 0.7)
        XCTAssertEqual(SharedPlayerState.clampedVolume(1.4), 1.0)
        XCTAssertEqual(SharedPlayerState.clampedVolume(-0.2), 0.0)
        XCTAssertEqual(SharedPlayerState.clampedVolume(.nan), SharedPlayerState.defaultVolume)
    }

    func testDecoderSnapsOffGridVolume() throws {
        var state = SharedPlayerState.idle()
        state.volume = 0.99995
        let data = try JSONEncoder().encode(state)

        let decoded = try JSONDecoder().decode(SharedPlayerState.self, from: data)

        XCTAssertEqual(decoded.volume, 1.0)
    }

    @MainActor
    func testVolumeSurvivesPlaybackTransitions() async throws {
        var initial = SharedPlayerState.idle()
        initial.volume = 0.8
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: initial)
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: MockWidgetReloader(),
            metadataService: Self.offlineMetadata,
            initialState: initial
        )

        _ = await sut.adjustVolume(delta: -0.1)
        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        _ = try await sut.togglePlayback()

        XCTAssertEqual(sut.currentState().volume, 0.7, accuracy: 0.0001)
        XCTAssertEqual(store.load().volume, 0.7, accuracy: 0.0001)
    }

    // MARK: Live show rollover refresh

    fileprivate static let referenceNow = Date(timeIntervalSince1970: 1_800_000_000)

    private static func show(_ title: String, endingIn seconds: TimeInterval) -> NTSNowPlaying {
        var nowPlaying = NTSNowPlaying()
        nowPlaying.nts1Title = title
        nowPlaying.nts1End = referenceNow.addingTimeInterval(seconds)
        nowPlaying.nts2Title = "NTS 2 show"
        return nowPlaying
    }

    @MainActor
    private func makeLiveRefreshService(
        metadata: NTSLiveMetadataFetching,
        sleeper: ManualSleeper,
        engine: MockRadioPlaybackEngine,
        store: InMemorySharedPlayerStateStore,
        reloader: MockWidgetReloader,
        now: @escaping @Sendable () -> Date = { RadioPlayerServiceTests.referenceNow }
    ) -> RadioPlayerService {
        RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            metadataService: metadata,
            now: now,
            sleep: { try await sleeper.sleep($0) }
        )
    }

    @MainActor
    func testColdIdlePopulatesBothLiveTitlesWithoutStartingAudio() async {
        let metadata = StubMetadataService([Self.show("NTS 1 show", endingIn: 120)])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(metadata: metadata, sleeper: sleeper, engine: engine, store: store, reloader: reloader)

        await drain { sleeper.isSleeping }

        XCTAssertEqual(store.load().nts1NowTitle, "NTS 1 show")
        XCTAssertEqual(store.load().nts2NowTitle, "NTS 2 show")
        XCTAssertNil(sut.currentState().currentStation)
        XCTAssertFalse(sut.currentState().isPlaying)
        XCTAssertTrue(engine.loadedURLs.isEmpty)
        XCTAssertEqual(engine.playCallCount, 0)
        XCTAssertEqual(reloader.reloadCallCount, 1)
    }

    @MainActor
    func testLiveShowRolloverRefreshesMetadataWithOneReload() async throws {
        let metadata = StubMetadataService([
            Self.show("Morning Show", endingIn: 120),
            Self.show("Afternoon Show", endingIn: 3_720),
        ])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(metadata: metadata, sleeper: sleeper, engine: engine, store: store, reloader: reloader)

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        await drain { sleeper.isSleeping }

        XCTAssertEqual(sut.currentState().nts1NowTitle, "Morning Show")
        // Waits until 15 s after the show's end.
        XCTAssertEqual(sleeper.requestedWaits, [135])
        let reloadsBeforeRollover = reloader.reloadCallCount
        let savesBeforeRollover = store.savedStates.count

        sleeper.wake()
        await drain { sleeper.requestedWaits.count == 2 }

        XCTAssertEqual(metadata.fetchCount, 2)
        XCTAssertEqual(sut.currentState().nts1NowTitle, "Afternoon Show")
        XCTAssertEqual(store.load().nts1NowTitle, "Afternoon Show")
        XCTAssertEqual(reloader.reloadCallCount, reloadsBeforeRollover + 1)
        XCTAssertEqual(store.savedStates.count, savesBeforeRollover + 1)
        // The next show ends in an hour, so the wait is capped at 5 min.
        XCTAssertEqual(sleeper.requestedWaits.last, 300)
    }

    @MainActor
    func testUnchangedLiveMetadataCausesNoWriteOrReload() async throws {
        let metadata = StubMetadataService([Self.show("Long Show", endingIn: 10)])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(metadata: metadata, sleeper: sleeper, engine: engine, store: store, reloader: reloader)

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        await drain { sleeper.isSleeping }
        let reloads = reloader.reloadCallCount
        let saves = store.savedStates.count
        let snapshot = sut.currentState()

        sleeper.wake()
        await drain { sleeper.requestedWaits.count == 2 }

        XCTAssertEqual(metadata.fetchCount, 2)
        XCTAssertEqual(reloader.reloadCallCount, reloads)
        XCTAssertEqual(store.savedStates.count, saves)
        XCTAssertEqual(sut.currentState(), snapshot)
        // The API still reports the ended show, so retry no sooner than 30 s.
        XCTAssertEqual(sleeper.requestedWaits, [30, 30])
    }

    @MainActor
    func testEngineFailureKeepsRefreshingLiveTitles() async throws {
        let metadata = StubMetadataService([
            Self.show("Show", endingIn: 600),
            Self.show("Next Show", endingIn: 1_200),
        ])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let sut = makeLiveRefreshService(
            metadata: metadata, sleeper: sleeper, engine: engine,
            store: InMemorySharedPlayerStateStore(), reloader: MockWidgetReloader()
        )

        _ = try await sut.play(station: .nts2)
        await simulateAndDrain(engine, .playing)
        await drain { sleeper.isSleeping }

        await simulateAndDrain(engine, .connecting)
        await simulateAndDrain(engine, .failed("Stream dropped"))
        sleeper.wake()
        await drain { sleeper.requestedWaits.count == 2 }

        XCTAssertEqual(sleeper.cancelledCount, 0)
        XCTAssertEqual(metadata.fetchCount, 2)
        XCTAssertEqual(sut.currentState().nts1NowTitle, "Next Show")
        XCTAssertEqual(sut.currentState().currentStation, .nts2)
        XCTAssertFalse(sut.currentState().isPlaying)
        XCTAssertEqual(sut.currentState().statusText, "Unavailable")
        XCTAssertEqual(sut.currentState().lastError, "Stream dropped")
    }

    @MainActor
    func testMixtapePlaybackContinuesRefreshingBothLiveTitles() async throws {
        var first = Self.show("NTS 1 show", endingIn: 600)
        first.nts2End = Self.referenceNow.addingTimeInterval(60)
        var next = Self.show("Next NTS 1 show", endingIn: 120)
        next.nts2Title = "Next NTS 2 show"
        next.nts2End = Self.referenceNow.addingTimeInterval(600)
        let metadata = StubMetadataService([first, next])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(
            metadata: metadata, sleeper: sleeper, engine: engine,
            store: store, reloader: reloader
        )

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        await drain { sleeper.isSleeping }
        XCTAssertEqual(sleeper.requestedWaits, [75], "NTS 2 ends first while NTS 1 plays")

        _ = try await sut.play(station: .poolside)
        await simulateAndDrain(engine, .playing)
        let saves = store.savedStates.count
        let reloads = reloader.reloadCallCount

        sleeper.wake()
        await drain { sleeper.requestedWaits.count == 2 }

        XCTAssertEqual(sleeper.cancelledCount, 0)
        XCTAssertEqual(metadata.fetchCount, 2)
        XCTAssertEqual(sleeper.requestedWaits, [75, 135], "NTS 1 now ends first")
        XCTAssertEqual(store.load().nts1NowTitle, "Next NTS 1 show")
        XCTAssertEqual(store.load().nts2NowTitle, "Next NTS 2 show")
        XCTAssertEqual(store.savedStates.count, saves + 1)
        XCTAssertEqual(reloader.reloadCallCount, reloads + 1)
        XCTAssertEqual(sut.currentState().currentStation, .poolside)
        XCTAssertTrue(sut.currentState().isPlaying)
        XCTAssertEqual(engine.playCallCount, 2)
    }

    @MainActor
    func testStalePlayingCallbackAfterPauseIsIgnored() async throws {
        let metadata = StubMetadataService([Self.show("Show", endingIn: 600)])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(metadata: metadata, sleeper: sleeper, engine: engine, store: store, reloader: reloader)

        await drain { sleeper.isSleeping }
        _ = try await sut.play(station: .nts1)
        // `.playing` is emitted for the old generation, but its main-actor
        // hop lands only after the user has already paused.
        engine.simulateEngineState(.playing)
        _ = try await sut.togglePlayback()
        let reloads = reloader.reloadCallCount
        let saves = store.savedStates.count
        await simulateAndDrain(engine, .idle)

        XCTAssertFalse(sut.currentState().isPlaying)
        XCTAssertEqual(sut.currentState().statusText, "Paused")
        XCTAssertEqual(metadata.fetchCount, 1)
        XCTAssertEqual(sleeper.requestedWaits, [300])
        XCTAssertEqual(reloader.reloadCallCount, reloads)
        XCTAssertEqual(store.savedStates.count, saves)
    }

    @MainActor
    func testStalePlayingCallbackAfterSwitchIsIgnored() async throws {
        let metadata = StubMetadataService([Self.show("Show", endingIn: 600)])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(metadata: metadata, sleeper: sleeper, engine: engine, store: store, reloader: reloader)

        await drain { sleeper.isSleeping }
        _ = try await sut.play(station: .nts1)
        engine.simulateEngineState(.playing) // NTS 1's, now stale
        _ = try await sut.play(station: .nts2)
        await simulateAndDrain(engine, .idle)

        XCTAssertEqual(sut.currentState().currentStation, .nts2)
        XCTAssertEqual(sut.currentState().statusText, "Connecting NTS 2")

        await simulateAndDrain(engine, .playing)
        XCTAssertEqual(sut.currentState().statusText, "Playing NTS 2")
        XCTAssertEqual(metadata.fetchCount, 1)
        XCTAssertEqual(sleeper.requestedWaits, [300])
    }

    @MainActor
    func testPauseDuringInFlightFetchMergesTitlesIntoPausedState() async throws {
        let metadata = GatedMetadataService()
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(metadata: metadata, sleeper: sleeper, engine: engine, store: store, reloader: reloader)

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        await drain { metadata.isFetching }
        XCTAssertTrue(metadata.isFetching)

        _ = try await sut.togglePlayback()
        let reloads = reloader.reloadCallCount
        let saves = store.savedStates.count
        metadata.release(with: Self.show("New Show", endingIn: 600))
        await drain { sleeper.isSleeping }

        XCTAssertEqual(metadata.fetchCount, 1)
        XCTAssertEqual(store.load().nts1NowTitle, "New Show")
        XCTAssertEqual(store.load().nts2NowTitle, "NTS 2 show")
        XCTAssertEqual(sut.currentState().currentStation, .nts1)
        XCTAssertFalse(sut.currentState().isPlaying)
        XCTAssertEqual(sut.currentState().statusText, "Paused")
        XCTAssertEqual(reloader.reloadCallCount, reloads + 1)
        XCTAssertEqual(store.savedStates.count, saves + 1)
        XCTAssertEqual(sleeper.requestedWaits, [300])
    }

    @MainActor
    func testDeinitCancelsLiveRefresh() async {
        let metadata = StubMetadataService([Self.show("Show", endingIn: 600)])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        weak var weakService: RadioPlayerService?

        do {
            let sut = makeLiveRefreshService(
                metadata: metadata, sleeper: sleeper, engine: engine,
                store: InMemorySharedPlayerStateStore(), reloader: MockWidgetReloader()
            )
            weakService = sut
            await drain { sleeper.isSleeping }
            XCTAssertTrue(sleeper.isSleeping)
        }

        // The sleeping loop holds only a weak reference, so dropping the last
        // strong one deallocates the service and `deinit` cancels the loop.
        await drain { sleeper.cancelledCount == 1 }
        XCTAssertNil(weakService)
        XCTAssertEqual(sleeper.cancelledCount, 1)
        XCTAssertFalse(sleeper.isSleeping)
        XCTAssertEqual(metadata.fetchCount, 1)
    }

    @MainActor
    func testDeinitDuringFetchDiscardsLateTitles() async {
        let metadata = GatedMetadataService()
        let sleeper = ManualSleeper()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        weak var weakService: RadioPlayerService?

        do {
            let sut = makeLiveRefreshService(
                metadata: metadata, sleeper: sleeper, engine: MockRadioPlaybackEngine(),
                store: store, reloader: reloader
            )
            weakService = sut
            await drain { metadata.isFetching }
            XCTAssertTrue(metadata.isFetching)
            withExtendedLifetime(sut) {}
        }

        XCTAssertNil(weakService)
        metadata.release(with: Self.show("Late Show", endingIn: 600))
        await Task.yield()

        XCTAssertTrue(store.savedStates.isEmpty)
        XCTAssertEqual(reloader.reloadCallCount, 0)
        XCTAssertTrue(sleeper.requestedWaits.isEmpty)
    }

    @MainActor
    func testWhitespacePaddedUnchangedMetadataCausesNoWriteOrReload() async throws {
        var clean = Self.show("Morning Show", endingIn: 120)
        clean.nts1Location = "London"
        clean.nts1NextTitle = "Afternoon Show"
        clean.nts1Tracks = [RebroadcastTrack(artist: "Artist", title: "Song", start: Self.referenceNow, end: nil)]
        var padded = clean
        padded.nts1Title = "  Morning Show \n"
        padded.nts1Location = "\tLondon  "
        padded.nts1NextTitle = " Afternoon Show"
        padded.nts2Title = "NTS 2 show  "
        padded.nts2Location = "   "
        padded.nts1Tracks[0].artist = " Artist "
        padded.nts1Tracks[0].title = "\tSong\n"
        let metadata = StubMetadataService([clean, padded])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        // An advancing clock: a spurious "changed" merge would re-stamp
        // `metadataUpdatedAt` and show up as a write.
        let clock = SteppingClock(start: Self.referenceNow)
        let sut = makeLiveRefreshService(
            metadata: metadata, sleeper: sleeper, engine: engine, store: store, reloader: reloader,
            now: { clock.now() }
        )

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        await drain { sleeper.isSleeping }
        let reloads = reloader.reloadCallCount
        let saves = store.savedStates.count
        let snapshot = sut.currentState()
        XCTAssertEqual(snapshot.nts1Location, "London")
        XCTAssertEqual(snapshot.nts1Tracks, clean.nts1Tracks)

        sleeper.wake()
        await drain { sleeper.requestedWaits.count == 2 }

        XCTAssertEqual(metadata.fetchCount, 2)
        XCTAssertEqual(sut.currentState(), snapshot)
        XCTAssertEqual(reloader.reloadCallCount, reloads)
        XCTAssertEqual(store.savedStates.count, saves)
    }

    @MainActor
    func testTracklistOnlyChangePersistsStateAndReloadsWidget() async throws {
        let first = Self.show("Morning Show", endingIn: 120)
        let track = RebroadcastTrack(artist: "Artist", title: "Song", start: Self.referenceNow, end: nil)
        var second = first
        second.nts1Tracks = [track]
        let metadata = StubMetadataService([first, second])
        let sleeper = ManualSleeper()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(
            metadata: metadata, sleeper: sleeper, engine: MockRadioPlaybackEngine(),
            store: store, reloader: reloader
        )
        await drain { sleeper.isSleeping }
        let reloads = reloader.reloadCallCount
        let saves = store.savedStates.count

        sleeper.wake()
        await drain { sleeper.requestedWaits.count == 2 }

        XCTAssertEqual(sut.currentState().nts1NowTitle, "Morning Show")
        XCTAssertEqual(sut.currentState().nts1Tracks, [track])
        XCTAssertEqual(store.savedStates.last?.nts1Tracks, [track])
        XCTAssertEqual(store.savedStates.count, saves + 1)
        XCTAssertEqual(reloader.reloadCallCount, reloads + 1)
    }

    @MainActor
    func testFetchFailureWithExpiredStoredEndBacksOffFiveMinutes() async throws {
        let unparseableEnd = DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "end_timestamp is not ISO-8601")
        )
        let metadata = StubMetadataService(results: [
            // Rollover pending: the fetch succeeds but the show already ended.
            .success(Self.show("Ended Show", endingIn: -60)),
            .failure(unparseableEnd),
        ])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore()
        let reloader = MockWidgetReloader()
        let sut = makeLiveRefreshService(metadata: metadata, sleeper: sleeper, engine: engine, store: store, reloader: reloader)

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        await drain { sleeper.isSleeping }
        XCTAssertEqual(sleeper.requestedWaits, [30], "successful, rollover pending: 30 s clamp")
        let reloads = reloader.reloadCallCount
        let saves = store.savedStates.count

        sleeper.wake()
        await drain { sleeper.requestedWaits.count == 2 }

        XCTAssertEqual(metadata.fetchCount, 2)
        XCTAssertEqual(sleeper.requestedWaits, [30, 300], "failed fetch, expired stored end: 5 min fallback")
        XCTAssertEqual(sut.currentState().nts1NowTitle, "Ended Show", "old metadata is kept")
        XCTAssertEqual(reloader.reloadCallCount, reloads)
        XCTAssertEqual(store.savedStates.count, saves)
    }

    @MainActor
    func testFetchFailureWithNoStoredEndBacksOffFiveMinutes() async throws {
        let metadata = StubMetadataService(results: [.failure(URLError(.notConnectedToInternet))])
        let sleeper = ManualSleeper()
        let engine = MockRadioPlaybackEngine()
        let sut = makeLiveRefreshService(
            metadata: metadata, sleeper: sleeper, engine: engine,
            store: InMemorySharedPlayerStateStore(), reloader: MockWidgetReloader()
        )

        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        await drain { sleeper.isSleeping }

        XCTAssertEqual(sleeper.requestedWaits, [300])
    }

    @MainActor
    func testFetchFailureUsesOtherChannelsFutureEnd() async {
        var shows = Self.show("Ended Show", endingIn: -60)
        shows.nts2End = Self.referenceNow.addingTimeInterval(100)
        let metadata = StubMetadataService(results: [
            .success(shows),
            .failure(URLError(.notConnectedToInternet)),
        ])
        let sleeper = ManualSleeper()
        let sut = makeLiveRefreshService(
            metadata: metadata, sleeper: sleeper, engine: MockRadioPlaybackEngine(),
            store: InMemorySharedPlayerStateStore(), reloader: MockWidgetReloader()
        )

        await drain { sleeper.isSleeping }
        sleeper.wake()
        await drain { sleeper.requestedWaits.count == 2 }

        XCTAssertEqual(sleeper.requestedWaits, [30, 115])
        XCTAssertEqual(sut.currentState().nts1NowTitle, "Ended Show")
        XCTAssertEqual(sut.currentState().nts2NowTitle, "NTS 2 show")
    }

    func testLiveRefreshWaitAfterFetchFailure() {
        let now = Self.referenceNow
        let wait = { (end: Date?) in RadioPlayerService.liveRefreshWait(until: end, now: now, fetchFailed: true) }

        XCTAssertEqual(wait(nil), 300, "no stored end")
        XCTAssertEqual(wait(now.addingTimeInterval(-600)), 300, "expired stored end")
        XCTAssertEqual(wait(now), 300, "stored end is now")
        XCTAssertEqual(wait(now.addingTimeInterval(100)), 115, "future stored end still times the retry")
        XCTAssertEqual(wait(now.addingTimeInterval(5)), 30)
    }

    func testNormalizedTrimsAndDropsBlankStrings() {
        var raw = NTSNowPlaying()
        raw.nts1Title = "  Show \n"
        raw.nts2Location = "   "
        raw.nts2NextTitle = "\tNext"
        let start = Self.referenceNow
        raw.nts1Tracks = [
            RebroadcastTrack(artist: "   ", title: " Title only ", start: start + 20, end: nil),
            RebroadcastTrack(artist: " Artist only ", title: "\t", start: start, end: start + 10),
            RebroadcastTrack(artist: " ", title: "\t", start: start, end: nil)
        ]
        raw.nts2Tracks = [RebroadcastTrack(artist: "  Second ", title: " Other song\n", start: start, end: nil)]

        let normalized = RadioPlayerService.normalized(raw)

        XCTAssertEqual(normalized.nts1Title, "Show")
        XCTAssertNil(normalized.nts2Location)
        XCTAssertEqual(normalized.nts2NextTitle, "Next")
        XCTAssertEqual(normalized.nts1Tracks, [
            RebroadcastTrack(artist: "Artist only", title: "", start: start, end: start + 10),
            RebroadcastTrack(artist: "", title: "Title only", start: start + 20, end: nil)
        ])
        XCTAssertEqual(normalized.nts2Tracks, [
            RebroadcastTrack(artist: "Second", title: "Other song", start: start, end: nil)
        ])
    }

    func testLiveRefreshWaitClampsToThirtySecondsThroughFiveMinutes() {
        let now = Self.referenceNow
        let wait = { (end: Date?) in RadioPlayerService.liveRefreshWait(until: end, now: now) }

        XCTAssertEqual(wait(now.addingTimeInterval(100)), 115, "15 s after the show ends")
        XCTAssertEqual(wait(now.addingTimeInterval(1)), 30, "never sooner than 30 s")
        XCTAssertEqual(wait(now.addingTimeInterval(-600)), 30, "an ended show retries at 30 s")
        XCTAssertEqual(wait(now.addingTimeInterval(285)), 300)
        XCTAssertEqual(wait(now.addingTimeInterval(3_600)), 300, "never later than 5 min")
        XCTAssertEqual(wait(nil), 300, "no end time falls back to 5 min")
        XCTAssertEqual(wait(.distantFuture), 300)
    }

    /// Yields the main actor until `condition` holds (or a generous bound),
    /// so background fetch/sleep hops have landed before asserting.
    @MainActor
    private func drain(until condition: @MainActor () -> Bool) async {
        for _ in 0..<1_000 where !condition() {
            await Task.yield()
        }
    }

    /// `RadioPlayerService` forwards engine callbacks through
    /// `Task { @MainActor in … }`, so a simulated engine state only lands after
    /// the current actor turn yields. Drive it and then drain the actor.
    @MainActor
    private func simulateAndDrain(
        _ engine: MockRadioPlaybackEngine,
        _ state: RadioEngineState
    ) async {
        engine.simulateEngineState(state)
        for _ in 0..<10 {
            await Task.yield()
        }
    }
}

final class AVPlayerEngineVolumeTests: XCTestCase {
    func testVolumeIsKeptAcrossItemSwaps() throws {
        let player = AVPlayer()
        let engine = AVPlayerEngine(player: player)

        engine.setVolume(0.3)
        try engine.load(url: Station.nts1.streamURL)
        XCTAssertEqual(player.volume, 0.3, accuracy: 0.0001)

        player.volume = 1 // anything that resets the player's level
        try engine.load(url: Station.nts2.streamURL)
        XCTAssertEqual(player.volume, 0.3, accuracy: 0.0001)

        engine.pause()
    }

    func testSetVolumeClamps() {
        let player = AVPlayer()
        let engine = AVPlayerEngine(player: player)

        engine.setVolume(1.5)
        XCTAssertEqual(player.volume, 1)
        engine.setVolume(-0.2)
        XCTAssertEqual(player.volume, 0)
    }
}

import AVFoundation
import XCTest
@testable import NTSWidgetHost

final class RadioPlayerServiceTests: XCTestCase {
    @MainActor
    func testIdleToPlayNTS1() async throws {
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            initialState: .idle()
        )

        // `play` reports Connecting synchronously so the widget gets immediate
        // feedback; Playing only arrives once the engine confirms it.
        let connecting = try await sut.play(station: .nts1)

        XCTAssertEqual(connecting.currentStation, .nts1)
        XCTAssertEqual(connecting.statusText, "Connecting NTS 1")
        XCTAssertEqual(engine.loadedURLs.last, Station.nts1.streamURL)
        XCTAssertEqual(engine.playCallCount, 1)
        XCTAssertEqual(reloader.reloadCallCount, 1)

        await simulateAndDrain(engine, .playing)

        XCTAssertEqual(sut.currentState().currentStation, .nts1)
        XCTAssertTrue(sut.currentState().isPlaying)
        XCTAssertEqual(sut.currentState().statusText, "Playing NTS 1")
        XCTAssertEqual(reloader.reloadCallCount, 2)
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
    func testPlayingToPaused() async throws {
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            initialState: .idle()
        )

        _ = try await sut.play(station: .nts1)
        let paused = try await sut.togglePlayback()

        XCTAssertFalse(paused.isPlaying)
        XCTAssertEqual(paused.statusText, "Paused")
        XCTAssertEqual(paused.currentStation, .nts1)
        XCTAssertEqual(engine.pauseCallCount, 1)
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
            widgetReloader: reloader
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
    func testFailureTransitionsToErrorIdleState() async throws {
        let engine = MockRadioPlaybackEngine()
        engine.loadError = DummyPlaybackError.streamUnavailable
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            initialState: .idle()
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
    }

    @MainActor
    func testLaunchAppliesPersistedVolumeToEngine() {
        var persisted = SharedPlayerState.idle()
        persisted.volume = 0.4
        let engine = MockRadioPlaybackEngine()

        _ = RadioPlayerService(
            engine: engine,
            stateStore: InMemorySharedPlayerStateStore(initialState: persisted),
            widgetReloader: MockWidgetReloader()
        )

        XCTAssertEqual(engine.recordedVolumes, [0.4])
    }

    @MainActor
    func testAdjustVolumeStepsPersistsAndReloads() async {
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let reloader = MockWidgetReloader()
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: reloader,
            initialState: .idle()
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
        let engine = MockRadioPlaybackEngine()
        let store = InMemorySharedPlayerStateStore(initialState: .idle())
        let sut = RadioPlayerService(
            engine: engine,
            stateStore: store,
            widgetReloader: MockWidgetReloader(),
            initialState: .idle()
        )

        _ = await sut.adjustVolume(delta: -0.1)
        _ = try await sut.play(station: .nts1)
        await simulateAndDrain(engine, .playing)
        _ = try await sut.togglePlayback()

        XCTAssertEqual(sut.currentState().volume, 0.7, accuracy: 0.0001)
        XCTAssertEqual(store.load().volume, 0.7, accuracy: 0.0001)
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

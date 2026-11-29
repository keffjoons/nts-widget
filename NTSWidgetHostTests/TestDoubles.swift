import Foundation
@testable import NTSWidgetHost

enum DummyPlaybackError: Error, LocalizedError {
    case streamUnavailable

    var errorDescription: String? {
        switch self {
        case .streamUnavailable:
            return "Stream unavailable"
        }
    }
}

final class MockRadioPlaybackEngine: RadioPlaybackEngine {
    private(set) var loadedURLs: [URL] = []
    private(set) var playCallCount = 0
    private(set) var pauseCallCount = 0
    private(set) var recordedVolumes: [Float] = []

    var loadError: Error?
    var playError: Error?
    var onStateChange: ((RadioEngineState) -> Void)?

    func load(url: URL) throws {
        if let loadError {
            throw loadError
        }
        loadedURLs.append(url)
    }

    func play() throws {
        if let playError {
            throw playError
        }
        playCallCount += 1
    }

    func pause() {
        pauseCallCount += 1
    }

    func setVolume(_ volume: Float) {
        recordedVolumes.append(volume)
    }

    func simulateEngineState(_ state: RadioEngineState) {
        onStateChange?(state)
    }
}

final class InMemorySharedPlayerStateStore: SharedPlayerStateStoring {
    private(set) var savedStates: [SharedPlayerState] = []
    private var currentState: SharedPlayerState

    init(initialState: SharedPlayerState = .idle()) {
        currentState = initialState
    }

    func load() -> SharedPlayerState {
        currentState
    }

    func save(_ state: SharedPlayerState) {
        currentState = state
        savedStates.append(state)
    }
}

final class MockWidgetReloader: WidgetReloading {
    private(set) var reloadCallCount = 0

    func reloadTimelines() {
        reloadCallCount += 1
    }
}

@MainActor
final class MockPlaybackController: PlaybackControlling {
    private(set) var playedStations: [Station] = []
    private(set) var toggleCallCount = 0
    private(set) var volumeDeltas: [Double] = []
    private(set) var state: SharedPlayerState

    init(initialState: SharedPlayerState = .idle()) {
        state = initialState
    }

    func play(station: Station) async throws -> SharedPlayerState {
        playedStations.append(station)
        state = SharedPlayerState(
            currentStation: station,
            isPlaying: true,
            statusText: "Playing \(station.displayName)",
            lastError: nil,
            updatedAt: .now
        )
        return state
    }

    func togglePlayback() async throws -> SharedPlayerState {
        toggleCallCount += 1
        state = SharedPlayerState(
            currentStation: state.currentStation,
            isPlaying: !state.isPlaying,
            statusText: state.isPlaying ? "Paused" : "Playing \(state.currentStation?.displayName ?? "NTS 1")",
            lastError: nil,
            updatedAt: .now
        )
        return state
    }

    func adjustVolume(delta: Double) async -> SharedPlayerState {
        volumeDeltas.append(delta)
        state.volume = SharedPlayerState.clampedVolume(state.volume + delta)
        return state
    }

    func currentState() -> SharedPlayerState {
        state
    }
}

/// Returns canned live metadata (or errors) in order, repeating the last one.
final class StubMetadataService: NTSLiveMetadataFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [Result<NTSNowPlaying, Error>]
    private var _fetchCount = 0

    convenience init(_ responses: [NTSNowPlaying]) {
        self.init(results: responses.map { .success($0) })
    }

    init(results: [Result<NTSNowPlaying, Error>]) {
        precondition(!results.isEmpty)
        self.responses = results
    }

    var fetchCount: Int {
        lock.withLock { _fetchCount }
    }

    func fetchNowPlaying() async throws -> NTSNowPlaying {
        let result = lock.withLock {
            _fetchCount += 1
            return responses.count > 1 ? responses.removeFirst() : responses[0]
        }
        return try result.get()
    }
}

/// A fetch that suspends until the test calls `release(with:)`. It ignores
/// task cancellation on purpose, like a URLSession response that is already
/// in flight, so tests prove the service itself drops the late result.
final class GatedMetadataService: NTSLiveMetadataFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: CheckedContinuation<NTSNowPlaying, Error>?
    private var _fetchCount = 0

    var fetchCount: Int {
        lock.withLock { _fetchCount }
    }

    var isFetching: Bool {
        lock.withLock { pending != nil }
    }

    func fetchNowPlaying() async throws -> NTSNowPlaying {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                _fetchCount += 1
                pending = continuation
            }
        }
    }

    func release(with nowPlaying: NTSNowPlaying) {
        let continuation = lock.withLock {
            let continuation = pending
            pending = nil
            return continuation
        }
        continuation?.resume(returning: nowPlaying)
    }
}

/// Stands in for `Task.sleep`: records each requested wait and suspends until
/// the test calls `wake()`, or throws if the sleeping task is cancelled.
@MainActor
final class ManualSleeper {
    private(set) var requestedWaits: [TimeInterval] = []
    private(set) var cancelledCount = 0
    private var pending: CheckedContinuation<Void, Error>?

    var isSleeping: Bool { pending != nil }

    func sleep(_ seconds: TimeInterval) async throws {
        requestedWaits.append(seconds)
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { pending = $0 }
        } onCancel: {
            Task { @MainActor in self.cancelPending() }
        }
    }

    func wake() {
        let continuation = pending
        pending = nil
        continuation?.resume()
    }

    private func cancelPending() {
        guard let continuation = pending else {
            return
        }
        pending = nil
        cancelledCount += 1
        continuation.resume(throwing: CancellationError())
    }
}

/// A clock that moves forward one second on every read, so a merge that
/// re-stamps `metadataUpdatedAt` is visible as a state change.
final class SteppingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(start: Date) {
        current = start
    }

    func now() -> Date {
        lock.withLock {
            current = current.addingTimeInterval(1)
            return current
        }
    }
}

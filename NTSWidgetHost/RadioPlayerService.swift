import AVFoundation
import Foundation
import os
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
final class RadioPlayerService: ObservableObject, PlaybackControlling {
    static let shared = RadioPlayerService()

    @Published private(set) var state: SharedPlayerState

    var routingPlayer: AVPlayer? { engine.routingPlayer }

    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "RadioPlayerService")
    private let engine: RadioPlaybackEngine
    private let stateStore: SharedPlayerStateStoring
    private let widgetReloader: WidgetReloading
    private let metadataService: NTSLiveMetadataFetching
    private var pendingStation: Station?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    /// The metadata fetch for the current playback, which keeps re-fetching
    /// at each show rollover while a live channel plays. `nonisolated(unsafe)`
    /// only so `deinit` can cancel it; it is otherwise touched on the main actor.
    nonisolated(unsafe) private var metadataTask: Task<Void, Never>?
    /// Monotonic playback generation, bumped on every play/switch, pause,
    /// stop and error. Engine callbacks are stamped with the generation
    /// current when they were emitted, so a stale `.playing` that lands on the
    /// main actor after a pause or switch is dropped instead of restarting the
    /// live loop. Lock-protected because the engine can emit off the main actor.
    private nonisolated let generationLock = OSAllocatedUnfairLock(initialState: UInt64(0))
    private nonisolated var playbackGeneration: UInt64 { generationLock.withLock { $0 } }

    /// Re-fetch this long after the active show's scheduled end, giving the
    /// API (behind CloudFront) a moment to roll over to the next show.
    nonisolated static let rolloverGrace: TimeInterval = 15
    /// Never re-fetch sooner than 30 s (a just-ended show the API has not yet
    /// rolled over) nor later than 5 min (also the fallback with no end time).
    nonisolated static let liveRefreshInterval: ClosedRange<TimeInterval> = 30...300

    init(
        engine: RadioPlaybackEngine = AVPlayerEngine(),
        stateStore: SharedPlayerStateStoring = SharedPlayerStateFileStore(),
        widgetReloader: WidgetReloading = WidgetReloader(),
        metadataService: NTSLiveMetadataFetching = NTSLiveMetadataService(),
        initialState: SharedPlayerState? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.engine = engine
        self.stateStore = stateStore
        self.widgetReloader = widgetReloader
        self.metadataService = metadataService
        self.now = now
        self.sleep = sleep
        self.state = RadioPlayerService.launchState(
            initialState: initialState,
            stateStore: stateStore,
            engine: engine
        )
        engine.setVolume(1.0)

        self.engine.onStateChange = { [weak self] engineState in
            guard let self else {
                return
            }

            let generation = self.playbackGeneration
            Task { @MainActor in
                guard generation == self.playbackGeneration else {
                    self.logger.log("engine state=\(String(describing: engineState), privacy: .public) dropped (stale generation)")
                    return
                }
                self.handleEngineState(engineState)
            }
        }
    }

    deinit {
        metadataTask?.cancel()
    }

    /// How long to wait before re-fetching live metadata: until
    /// `rolloverGrace` after `end`, clamped to `liveRefreshInterval`, or the
    /// upper bound when the show has no (parseable) end time.
    ///
    /// The 30 s floor is for a *successful* fetch whose active show has
    /// already ended (the feed has not rolled over yet). After a failed
    /// fetch or decode (`fetchFailed`), a stored end that is absent or already
    /// past says nothing about when the API will recover, so it backs off to
    /// the 5 min upper bound instead of hammering it every 30 s.
    nonisolated static func liveRefreshWait(until end: Date?, now: Date, fetchFailed: Bool = false) -> TimeInterval {
        let bounds = liveRefreshInterval
        guard let end else {
            return bounds.upperBound
        }
        if fetchFailed, end <= now {
            return bounds.upperBound
        }
        let wait = end.timeIntervalSince(now) + rolloverGrace
        guard wait.isFinite else {
            return bounds.upperBound
        }
        return min(bounds.upperBound, max(bounds.lowerBound, wait))
    }

    private static func launchState(
        initialState: SharedPlayerState?,
        stateStore: SharedPlayerStateStoring,
        engine: RadioPlaybackEngine
    ) -> SharedPlayerState {
        if let initialState {
            return initialState
        }

        let persistedState = stateStore.load()
        guard persistedState.isPlaying else {
            return persistedState
        }

        engine.pause()
        var pausedState = persistedState
        pausedState.isPlaying = false
        pausedState.statusText = "Paused"
        pausedState.lastError = nil
        pausedState.updatedAt = .now
        stateStore.save(pausedState)
        return pausedState
    }

    func play(station: Station) async throws -> SharedPlayerState {
        logger.log("play requested station=\(station.rawValue, privacy: .public)")
        // Same as Tuner: tapping the station that's already on stops it.
        if state.currentStation == station, state.isPlaying {
            return try await togglePlayback()
        }
        pendingStation = station
        bumpPlaybackGeneration()
        // Restarted once the new stream reaches `.playing`; a mixtape never
        // restarts the live loop.
        cancelMetadataRefresh()
        if !station.isLive {
            state.dialedMixtape = station
        }

        // Write the Connecting state up-front so the widget gets instant
        // feedback even before the engine callback arrives. Subsequent
        // engine `.connecting` callbacks will dedupe against this state.
        applyWithMetadata(
            currentStation: station,
            isPlaying: true,
            statusText: "Connecting \(station.displayName)",
            lastError: nil
        )

        do {
            try engine.load(url: station.streamURL)
            try engine.play()
        } catch {
            return transitionToError(error)
        }

        return state
    }

    func togglePlayback() async throws -> SharedPlayerState {
        let wasPlaying = state.isPlaying
        logger.log("togglePlayback requested wasPlaying=\(wasPlaying, privacy: .public)")

        if state.isPlaying {
            // Bump before pausing so callbacks the engine emits from here on
            // belong to the paused generation.
            bumpPlaybackGeneration()
            engine.pause()
            cancelMetadataRefresh()

            applyWithMetadata(
                currentStation: state.currentStation,
                isPlaying: false,
                statusText: "Paused",
                lastError: nil
            )
            return state
        }

        let station = state.currentStation ?? .nts1
        return try await play(station: station)
    }

    /// Steps the host player's volume from the widget thumbwheel.
    /// `clampedVolume` snaps to hundredths, so steps land on clean detents.
    func adjustVolume(delta: Double) async -> SharedPlayerState {
        let volume = SharedPlayerState.clampedVolume(state.volume + delta)
        logger.log("adjustVolume delta=\(delta, privacy: .public) volume=\(volume, privacy: .public)")
        engine.setVolume(Float(volume))

        var newState = state
        newState.volume = volume
        newState.updatedAt = .now
        apply(newState)
        return state
    }

    func currentState() -> SharedPlayerState {
        state
    }

    private func handleEngineState(_ engineState: RadioEngineState) {
        logger.log("engine state=\(String(describing: engineState), privacy: .public)")

        switch engineState {
        case .idle:
            return
        case .connecting:
            // A stalled or switching stream must not keep polling; `.playing`
            // restarts the loop once audio is actually flowing again.
            cancelMetadataRefresh()
            let station = pendingStation ?? state.currentStation
            applyWithMetadata(
                currentStation: station,
                isPlaying: true,
                statusText: station.map { "Connecting \($0.displayName)" } ?? "Connecting",
                lastError: nil
            )
        case .playing:
            let station = pendingStation ?? state.currentStation
            applyWithMetadata(
                currentStation: station,
                isPlaying: true,
                statusText: station.map { "Playing \($0.displayName)" } ?? "Playing",
                lastError: nil
            )
            refreshMetadata()
        case .paused:
            cancelMetadataRefresh()
            if !state.isPlaying, (state.lastError ?? "").isEmpty == false {
                return
            }

            applyWithMetadata(
                currentStation: state.currentStation,
                isPlaying: false,
                statusText: "Paused",
                lastError: nil
            )
        case .failed(let message):
            bumpPlaybackGeneration()
            cancelMetadataRefresh()
            applyWithMetadata(
                currentStation: state.currentStation,
                isPlaying: false,
                statusText: "Unavailable",
                lastError: message
            )
        }
    }

    private func transitionToError(_ error: Error) -> SharedPlayerState {
        logger.error("transitionToError message=\(error.localizedDescription, privacy: .public)")
        bumpPlaybackGeneration()
        cancelMetadataRefresh()

        applyWithMetadata(
            currentStation: state.currentStation,
            isPlaying: false,
            statusText: "Unavailable",
            lastError: error.localizedDescription
        )
        return state
    }

    /// Apply a new state: dedupe equivalent consecutive states, persist, and
    /// fire exactly one widget reload per meaningful transition. Chronod
    /// budgets widget reloads - firing many in quick succession causes later
    /// provider runs to be delayed.
    private func apply(_ newState: SharedPlayerState) {
        if isEquivalent(state, newState) {
            logger.log("apply skipped (state unchanged) isPlaying=\(newState.isPlaying, privacy: .public) status=\(newState.statusText, privacy: .public)")
            return
        }

        state = newState
        stateStore.save(newState)
        widgetReloader.reloadTimelines()
    }

    /// Ignore `updatedAt` so a pure timestamp churn doesn't trigger redundant
    /// keychain writes and widget reloads.
    private func isEquivalent(_ lhs: SharedPlayerState, _ rhs: SharedPlayerState) -> Bool {
        return lhs.currentStation == rhs.currentStation
            && lhs.isPlaying == rhs.isPlaying
            && lhs.statusText == rhs.statusText
            && (lhs.lastError ?? "") == (rhs.lastError ?? "")
            && lhs.nts1NowTitle == rhs.nts1NowTitle
            && lhs.nts2NowTitle == rhs.nts2NowTitle
            && lhs.nts1Location == rhs.nts1Location
            && lhs.nts2Location == rhs.nts2Location
            && lhs.nts1End == rhs.nts1End
            && lhs.nts2End == rhs.nts2End
            && lhs.nts1NextTitle == rhs.nts1NextTitle
            && lhs.nts2NextTitle == rhs.nts2NextTitle
            && lhs.nts1NextStart == rhs.nts1NextStart
            && lhs.nts2NextStart == rhs.nts2NextStart
            && lhs.dialedMixtape == rhs.dialedMixtape
            && lhs.metadataUpdatedAt == rhs.metadataUpdatedAt
            // Exact: volumes are snapped to hundredths, so any difference is a
            // real change. A tolerance here once swallowed 0.99995 -> 1.0.
            && lhs.volume == rhs.volume
    }

    private func applyWithMetadata(
        currentStation: Station?,
        isPlaying: Bool,
        statusText: String,
        lastError: String?
    ) {
        var newState = state
        newState.currentStation = currentStation
        newState.isPlaying = isPlaying
        newState.statusText = statusText
        newState.lastError = lastError
        newState.updatedAt = .now
        if let currentStation, !currentStation.isLive {
            newState.dialedMixtape = currentStation
        }
        apply(newState)
    }

    /// Fetches live metadata once playback is up. While a live channel keeps
    /// playing, it then sleeps until just after the active show's end and
    /// fetches again, so the widget rolls over to the next show on its own.
    /// Unchanged metadata is deduped by `mergeMetadata`/`apply`, so an idle
    /// refresh costs no write and no widget reload. Host-only: the widget
    /// extension never fetches.
    private func refreshMetadata() {
        cancelMetadataRefresh()
        let generation = playbackGeneration
        // The task inherits the main actor, so each check-then-write below
        // runs without a suspension point between them: a cancellation or a
        // generation bump observed after the fetch returns means no write and
        // no widget reload.
        metadataTask = Task { [weak self, metadataService, sleep] in
            while true {
                let result: Result<NTSNowPlaying, Error>
                do {
                    result = .success(try await metadataService.fetchNowPlaying())
                } catch {
                    result = .failure(error)
                }
                // `self` is only retained for this synchronous step, never
                // across the fetch or the sleep, so `deinit` can still run
                // and cancel the loop.
                guard let wait = self?.handleMetadataResult(result, generation: generation) else {
                    return
                }
                do {
                    try await sleep(wait)
                } catch {
                    return // cancelled
                }
            }
        }
    }

    /// Merges one fetch result and returns the wait before the next one, or
    /// nil when the loop must stop: cancelled, superseded by a newer playback
    /// generation, or nothing live is playing. A stale result is dropped
    /// before it can write state or reload the widget.
    private func handleMetadataResult(_ result: Result<NTSNowPlaying, Error>, generation: UInt64) -> TimeInterval? {
        guard isCurrent(generation) else {
            return nil
        }
        var fetchFailed = false
        switch result {
        case .success(let nowPlaying):
            mergeMetadata(nowPlaying)
        case .failure(let error):
            fetchFailed = true
            logger.debug("metadata fetch skipped error=\(error.localizedDescription, privacy: .public)")
        }
        guard let wait = nextLiveRefreshWait(fetchFailed: fetchFailed) else {
            return nil
        }
        logger.log("live metadata refresh in \(wait, privacy: .public)s")
        return wait
    }

    /// The wait before the next live re-fetch, or nil when the loop should
    /// stop because nothing live is playing.
    private func nextLiveRefreshWait(fetchFailed: Bool) -> TimeInterval? {
        guard state.isPlaying, let station = state.currentStation, station.isLive else {
            return nil
        }
        return Self.liveRefreshWait(until: state.end(for: station), now: now(), fetchFailed: fetchFailed)
    }

    /// True while the metadata loop started for `generation` is still the
    /// live one: not cancelled and no play/switch/pause/stop/error since.
    private func isCurrent(_ generation: UInt64) -> Bool {
        !Task.isCancelled && generation == playbackGeneration
    }

    private func bumpPlaybackGeneration() {
        generationLock.withLock { $0 &+= 1 }
    }

    private func cancelMetadataRefresh() {
        metadataTask?.cancel()
        metadataTask = nil
    }

    /// Trims every fetched string (whitespace-only becomes nil) before the
    /// merge compares it with stored state, which is already trimmed. Without
    /// this a padded but otherwise identical API response counts as a change
    /// and costs a write and a widget reload on every refresh.
    nonisolated static func normalized(_ nowPlaying: NTSNowPlaying) -> NTSNowPlaying {
        func clean(_ value: String?) -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }
        var result = nowPlaying
        result.nts1Title = clean(nowPlaying.nts1Title)
        result.nts2Title = clean(nowPlaying.nts2Title)
        result.nts1Location = clean(nowPlaying.nts1Location)
        result.nts2Location = clean(nowPlaying.nts2Location)
        result.nts1NextTitle = clean(nowPlaying.nts1NextTitle)
        result.nts2NextTitle = clean(nowPlaying.nts2NextTitle)
        return result
    }

    private func mergeMetadata(_ nowPlaying: NTSNowPlaying) {
        let updated = state.merged(with: Self.normalized(nowPlaying), refreshedAt: now())
        guard updated != state else {
            return
        }

        apply(updated)
    }
}

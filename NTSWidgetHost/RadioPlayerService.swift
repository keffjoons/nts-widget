import AVFoundation
import Foundation
import os
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
final class RadioPlayerService: ObservableObject, PlaybackControlling {
    static let shared = RadioPlayerService(soundEffects: HardwareSoundEffects.shared)

    @Published private(set) var state: SharedPlayerState

    var routingPlayer: AVPlayer? { engine.routingPlayer }

    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "RadioPlayerService")
    private let engine: RadioPlaybackEngine
    private let stateStore: SharedPlayerStateStoring
    private let widgetReloader: WidgetReloading
    private let soundEffects: SoundEffectPlaying
    private let marqueeSettleDelay: TimeInterval
    private let marqueeSettleSleep: @MainActor (TimeInterval) async throws -> Void
    nonisolated(unsafe) private var marqueeSettleTask: Task<Void, Never>?
    private var pendingStation: Station?
    private let now: @Sendable () -> Date
    /// The host's one metadata loop. `nonisolated(unsafe)` lets `deinit` cancel it.
    nonisolated(unsafe) private var metadataTask: Task<Void, Never>?
    /// Drops callbacks queued before a play, switch, pause or error.
    /// Lock-protected because the engine can emit off the main actor.
    private nonisolated let generationLock = OSAllocatedUnfairLock(initialState: UInt64(0))
    private nonisolated var playbackGeneration: UInt64 { generationLock.withLock { $0 } }

    /// Re-fetch this long after a show's scheduled end, giving the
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
        soundEffects: SoundEffectPlaying = NoopSoundEffects(),
        marqueeSettleDelay: TimeInterval = 1.2,
        marqueeSettleSleep: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.engine = engine
        self.stateStore = stateStore
        self.widgetReloader = widgetReloader
        self.soundEffects = soundEffects
        self.marqueeSettleDelay = marqueeSettleDelay
        self.marqueeSettleSleep = marqueeSettleSleep
        self.now = now
        self.state = RadioPlayerService.launchState(
            initialState: initialState,
            stateStore: stateStore,
            widgetReloader: widgetReloader,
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

        startMetadataRefresh(metadataService: metadataService, sleep: sleep)
    }

    deinit {
        metadataTask?.cancel()
        marqueeSettleTask?.cancel()
    }

    /// How long to wait before re-fetching live metadata: until
    /// `rolloverGrace` after `end`, clamped to `liveRefreshInterval`, or the
    /// upper bound when the show has no (parseable) end time.
    ///
    /// The 30 s floor is for a *successful* fetch whose show has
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
        widgetReloader: WidgetReloading,
        engine: RadioPlaybackEngine
    ) -> SharedPlayerState {
        if let initialState {
            return initialState
        }

        let persistedState = stateStore.load()
        guard persistedState.isPlaying || persistedState.deferMarquee else {
            return persistedState
        }

        var pausedState = persistedState
        if persistedState.isPlaying {
            engine.pause()
            pausedState.isPlaying = false
            pausedState.statusText = "Paused"
            pausedState.lastError = nil
        }
        pausedState.deferMarquee = false
        pausedState.updatedAt = .now
        stateStore.save(pausedState)
        if persistedState.deferMarquee {
            widgetReloader.reloadTimelines()
        }
        return pausedState
    }

    func play(station: Station) async throws -> SharedPlayerState {
        logger.log("play requested station=\(station.rawValue, privacy: .public)")
        // Same as Tuner: tapping the station that's already on stops it.
        if state.currentStation == station, state.isPlaying {
            return try await togglePlayback()
        }
        marqueeSettleTask?.cancel()
        marqueeSettleTask = nil
        pendingStation = station
        bumpPlaybackGeneration()

        // Write the Connecting state up-front so the widget gets instant
        // feedback even before the engine callback arrives. Subsequent
        // engine `.connecting` callbacks will dedupe against this state.
        applyWithMetadata(
            currentStation: station,
            isPlaying: true,
            statusText: "Connecting \(station.displayName)",
            lastError: nil
        )
        soundEffects.startTuningLoop()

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
            soundEffects.stopTuningLoop(playLock: false)
            engine.pause()

            applyWithMetadata(
                currentStation: state.currentStation,
                isPlaying: false,
                statusText: "Paused",
                lastError: nil,
                deferMarquee: true
            )
            scheduleMarqueeSettle()
            return state
        }

        let station = state.currentStation ?? .nts1
        return try await play(station: station)
    }

    private func scheduleMarqueeSettle() {
        marqueeSettleTask?.cancel()
        marqueeSettleTask = Task { [weak self, marqueeSettleDelay, marqueeSettleSleep] in
            do {
                try await marqueeSettleSleep(marqueeSettleDelay)
                try Task.checkCancellation()
            } catch {
                return
            }
            guard let self, !self.state.isPlaying, self.state.deferMarquee else { return }
            var settled = self.state
            settled.deferMarquee = false
            settled.updatedAt = .now
            self.apply(settled)
            self.marqueeSettleTask = nil
        }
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
            let station = pendingStation ?? state.currentStation
            soundEffects.startTuningLoop()
            applyWithMetadata(
                currentStation: station,
                isPlaying: true,
                statusText: station.map { "Connecting \($0.displayName)" } ?? "Connecting",
                lastError: nil
            )
        case .playing:
            let station = pendingStation ?? state.currentStation
            soundEffects.stopTuningLoop(playLock: true)
            applyWithMetadata(
                currentStation: station,
                isPlaying: true,
                statusText: station.map { "Playing \($0.displayName)" } ?? "Playing",
                lastError: nil
            )
        case .paused:
            soundEffects.stopTuningLoop(playLock: false)
            if !state.isPlaying, (state.lastError ?? "").isEmpty == false {
                return
            }

            applyWithMetadata(
                currentStation: state.currentStation,
                isPlaying: false,
                statusText: "Paused",
                lastError: nil,
                deferMarquee: state.deferMarquee
            )
        case .failed(let message):
            soundEffects.stopTuningLoop(playLock: false)
            bumpPlaybackGeneration()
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
        soundEffects.stopTuningLoop(playLock: false)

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
            && lhs.deferMarquee == rhs.deferMarquee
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
        lastError: String?,
        deferMarquee: Bool = false
    ) {
        var newState = state
        newState.currentStation = currentStation
        newState.isPlaying = isPlaying
        newState.deferMarquee = deferMarquee
        newState.statusText = statusText
        newState.lastError = lastError
        newState.updatedAt = .now
        if let currentStation, !currentStation.isLive {
            newState.dialedMixtape = currentStation
        }
        apply(newState)
    }

    private func startMetadataRefresh(
        metadataService: NTSLiveMetadataFetching,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void
    ) {
        metadataTask = Task { [weak self] in
            while !Task.isCancelled {
                let result: Result<NTSNowPlaying, Error>
                do {
                    result = .success(try await metadataService.fetchNowPlaying())
                } catch {
                    result = .failure(error)
                }
                // Retain the service only for the merge so deinit can cancel either await.
                guard !Task.isCancelled, let wait = self?.handleMetadataResult(result) else {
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

    private func handleMetadataResult(_ result: Result<NTSNowPlaying, Error>) -> TimeInterval {
        let fetchFailed: Bool
        switch result {
        case .success(let nowPlaying):
            // The response describes both channels. Merge into the latest playback state.
            mergeMetadata(nowPlaying)
            fetchFailed = false
        case .failure(let error):
            fetchFailed = true
            logger.debug("metadata fetch skipped error=\(error.localizedDescription, privacy: .public)")
        }
        let now = now()
        let wait = min(
            Self.liveRefreshWait(until: state.nts1End, now: now, fetchFailed: fetchFailed),
            Self.liveRefreshWait(until: state.nts2End, now: now, fetchFailed: fetchFailed)
        )
        logger.log("live metadata refresh in \(wait, privacy: .public)s")
        return wait
    }

    private func bumpPlaybackGeneration() {
        generationLock.withLock { $0 &+= 1 }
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

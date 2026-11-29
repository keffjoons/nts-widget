import Foundation
import os
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
final class RadioPlayerService: ObservableObject, PlaybackControlling {
    static let shared = RadioPlayerService()

    @Published private(set) var state: SharedPlayerState

    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "RadioPlayerService")
    private let engine: RadioPlaybackEngine
    private let stateStore: SharedPlayerStateStoring
    private let widgetReloader: WidgetReloading
    private let metadataService: NTSLiveMetadataFetching
    private var pendingStation: Station?

    init(
        engine: RadioPlaybackEngine = AVPlayerEngine(),
        stateStore: SharedPlayerStateStoring = SharedPlayerStateFileStore(),
        widgetReloader: WidgetReloading = WidgetReloader(),
        metadataService: NTSLiveMetadataFetching = NTSLiveMetadataService(),
        initialState: SharedPlayerState? = nil
    ) {
        self.engine = engine
        self.stateStore = stateStore
        self.widgetReloader = widgetReloader
        self.metadataService = metadataService
        self.state = RadioPlayerService.launchState(
            initialState: initialState,
            stateStore: stateStore,
            engine: engine
        )
        engine.setVolume(Float(SharedPlayerState.clampedVolume(state.volume)))

        self.engine.onStateChange = { [weak self] engineState in
            guard let self else {
                return
            }

            Task { @MainActor in
                self.handleEngineState(engineState)
            }
        }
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
            engine.pause()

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
            fetchAndPersistMetadata()
        case .paused:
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

    private func fetchAndPersistMetadata() {
        Task { [weak self] in
            guard let self else {
                return
            }

            do {
                let nowPlaying = try await metadataService.fetchNowPlaying()
                await MainActor.run {
                    self.mergeMetadata(nowPlaying)
                }
            } catch {
                logger.debug("metadata fetch skipped error=\(error.localizedDescription, privacy: .public)")
            }
        }
    }

    @MainActor
    private func mergeMetadata(_ nowPlaying: NTSNowPlaying) {
        let updated = state.merged(with: nowPlaying)
        guard updated != state else {
            return
        }

        apply(updated)
    }
}

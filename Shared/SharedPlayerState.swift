import Foundation

struct SharedPlayerState: Codable, Equatable, Sendable {
    var currentStation: Station?
    var isPlaying: Bool
    var statusText: String
    var lastError: String?
    var updatedAt: Date
    var nts1NowTitle: String? = nil
    var nts2NowTitle: String? = nil
    var nts1Location: String? = nil
    var nts2Location: String? = nil
    var nts1End: Date? = nil
    var nts2End: Date? = nil
    var nts1NextTitle: String? = nil
    var nts2NextTitle: String? = nil
    var nts1NextStart: Date? = nil
    var nts2NextStart: Date? = nil
    var nts1Tracks: [RebroadcastTrack] = []
    var nts2Tracks: [RebroadcastTrack] = []
    var metadataUpdatedAt: Date? = nil
    /// The mixtape the dial bead sits on. Stays put while a live channel is playing, like Tuner.
    var dialedMixtape: Station = .poolside
    /// Unwrapped position, so crossing twelve o'clock animates the short way.
    var dialStepOffset: Int = 0
    var lastDialTurnSteps: Int = 0
    /// Host player volume, 0...1. Owned by the host; the widget only displays it.
    var volume: Double = SharedPlayerState.defaultVolume
    /// Kept for compatibility with older shared state files.
    var deferMarquee: Bool = false

    var isConnecting: Bool { isPlaying && statusText.hasPrefix("Connecting") }
    var dialPosition: Int { dialedMixtape.dialPosition }

    static let defaultVolume = 1.0

    /// Clamps to 0...1 and snaps to hundredths, falling back to the default for
    /// non-finite input. Snapping keeps every stored volume on the detent grid, so
    /// off-grid values like 0.99995 (or 0.7000000001 from repeated ±0.1 steps)
    /// never reach shared state and exact comparison stays meaningful.
    static func clampedVolume(_ value: Double) -> Double {
        guard value.isFinite else { return defaultVolume }
        return (min(1, max(0, value)) * 100).rounded() / 100
    }

    static func idle(updatedAt: Date = .now) -> SharedPlayerState {
        SharedPlayerState(
            currentStation: nil,
            isPlaying: false,
            statusText: "Paused",
            lastError: nil,
            updatedAt: updatedAt
        )
    }

    func merged(with nowPlaying: NTSNowPlaying, refreshedAt: Date = .now) -> SharedPlayerState {
        var updated = self
        let nts1 = nowPlaying.nts1Title?.trimmedNonEmpty
        let nts2 = nowPlaying.nts2Title?.trimmedNonEmpty
        let nts1Tracks = RebroadcastTrack.normalized(nowPlaying.nts1Tracks)
        let nts2Tracks = RebroadcastTrack.normalized(nowPlaying.nts2Tracks)
        let changed = updated.nts1NowTitle != nts1
            || updated.nts2NowTitle != nts2
            || updated.nts1Location != nowPlaying.nts1Location
            || updated.nts2Location != nowPlaying.nts2Location
            || updated.nts1End != nowPlaying.nts1End
            || updated.nts2End != nowPlaying.nts2End
            || updated.nts1NextTitle != nowPlaying.nts1NextTitle
            || updated.nts2NextTitle != nowPlaying.nts2NextTitle
            || updated.nts1NextStart != nowPlaying.nts1NextStart
            || updated.nts2NextStart != nowPlaying.nts2NextStart
            || updated.nts1Tracks != nts1Tracks
            || updated.nts2Tracks != nts2Tracks

        updated.nts1NowTitle = nts1
        updated.nts2NowTitle = nts2
        updated.nts1Location = nowPlaying.nts1Location?.trimmedNonEmpty
        updated.nts2Location = nowPlaying.nts2Location?.trimmedNonEmpty
        updated.nts1End = nowPlaying.nts1End
        updated.nts2End = nowPlaying.nts2End
        updated.nts1NextTitle = nowPlaying.nts1NextTitle?.trimmedNonEmpty
        updated.nts2NextTitle = nowPlaying.nts2NextTitle?.trimmedNonEmpty
        updated.nts1NextStart = nowPlaying.nts1NextStart
        updated.nts2NextStart = nowPlaying.nts2NextStart
        updated.nts1Tracks = nts1Tracks
        updated.nts2Tracks = nts2Tracks

        if changed || updated.metadataUpdatedAt == nil {
            updated.metadataUpdatedAt = refreshedAt
        }

        return updated
    }

    func tracks(for station: Station) -> [RebroadcastTrack] {
        switch station {
        case .nts1: return nts1Tracks
        case .nts2: return nts2Tracks
        default: return []
        }
    }

    func activeTrack(for station: Station, at now: Date) -> RebroadcastTrack? {
        RebroadcastTrack.activeTrack(in: tracks(for: station), at: now)
    }

    func nowTitle(for station: Station) -> String? {
        switch station {
        case .nts1: return nts1NowTitle
        case .nts2: return nts2NowTitle
        default: return nil
        }
    }

    func location(for station: Station) -> String? {
        switch station {
        case .nts1: return nts1Location
        case .nts2: return nts2Location
        default: return nil
        }
    }

    func end(for station: Station) -> Date? {
        switch station {
        case .nts1: return nts1End
        case .nts2: return nts2End
        default: return nil
        }
    }

    func nextTitle(for station: Station) -> String? {
        switch station {
        case .nts1: return nts1NextTitle
        case .nts2: return nts2NextTitle
        default: return nil
        }
    }

    func nextStart(for station: Station) -> Date? {
        switch station {
        case .nts1: return nts1NextStart
        case .nts2: return nts2NextStart
        default: return nil
        }
    }
}

// Decoding lives in an extension so the memberwise initializer survives.
// Fields added after 1.0 are optional on disk so older state files still load.
extension SharedPlayerState {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currentStation = try c.decodeIfPresent(Station.self, forKey: .currentStation)
        isPlaying = try c.decode(Bool.self, forKey: .isPlaying)
        statusText = try c.decode(String.self, forKey: .statusText)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        nts1NowTitle = try c.decodeIfPresent(String.self, forKey: .nts1NowTitle)
        nts2NowTitle = try c.decodeIfPresent(String.self, forKey: .nts2NowTitle)
        nts1Location = try c.decodeIfPresent(String.self, forKey: .nts1Location)
        nts2Location = try c.decodeIfPresent(String.self, forKey: .nts2Location)
        nts1End = try c.decodeIfPresent(Date.self, forKey: .nts1End)
        nts2End = try c.decodeIfPresent(Date.self, forKey: .nts2End)
        nts1NextTitle = try c.decodeIfPresent(String.self, forKey: .nts1NextTitle)
        nts2NextTitle = try c.decodeIfPresent(String.self, forKey: .nts2NextTitle)
        nts1NextStart = try c.decodeIfPresent(Date.self, forKey: .nts1NextStart)
        nts2NextStart = try c.decodeIfPresent(Date.self, forKey: .nts2NextStart)
        nts1Tracks = try c.decodeIfPresent([RebroadcastTrack].self, forKey: .nts1Tracks) ?? []
        nts2Tracks = try c.decodeIfPresent([RebroadcastTrack].self, forKey: .nts2Tracks) ?? []
        metadataUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .metadataUpdatedAt)
        dialedMixtape = try c.decodeIfPresent(Station.self, forKey: .dialedMixtape) ?? .poolside
        dialStepOffset = try c.decodeIfPresent(Int.self, forKey: .dialStepOffset) ?? dialPosition
        lastDialTurnSteps = try c.decodeIfPresent(Int.self, forKey: .lastDialTurnSteps) ?? 0
        volume = SharedPlayerState.clampedVolume(
            try c.decodeIfPresent(Double.self, forKey: .volume) ?? SharedPlayerState.defaultVolume
        )
        deferMarquee = try c.decodeIfPresent(Bool.self, forKey: .deferMarquee) ?? false
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

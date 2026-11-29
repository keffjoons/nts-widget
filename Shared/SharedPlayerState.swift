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
    var metadataUpdatedAt: Date? = nil
    /// The mixtape the dial bead sits on. Stays put while a live channel is playing, like Tuner.
    var dialedMixtape: Station = .poolside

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

        if changed || updated.metadataUpdatedAt == nil {
            updated.metadataUpdatedAt = refreshedAt
        }

        return updated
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

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

import Foundation

/// Two live channels plus the sixteen Infinite Mixtapes, in dial order.
/// Mixtape list and stream endpoints come from https://www.nts.live/api/v2/mixtapes.
enum Station: String, CaseIterable, Codable, Identifiable, Sendable {
    case nts1, nts2
    case poolside, slowFocus, lowKey, memoryLane, fourToTheFloor, islandTime, theTube, sheetMusic
    case feelings, expansions, rapHouse, labyrinth, sweat, otaku, thePit, fieldRecordings

    var id: String { rawValue }

    var isLive: Bool { self == .nts1 || self == .nts2 }

    static let mixtapes: [Station] = allCases.filter { !$0.isLive }

    /// The sixteen mixtapes clockwise from 12 o'clock, 22.5° apart, as silkscreened
    /// on the Atonemo x NTS radio player (docs/reference/atonemo-nts-radio-player.png).
    /// Positions are matched by glyph against the NTS artwork in MixtapeIcons/:
    /// palm = Poolside (0°), mic = Low Key (45°), sun = Island Time (112.5°),
    /// flame = Rap House (315°). Display order only — `mixtapes` (and so
    /// `steppedMixtape`) keeps the NTS API order.
    static let atonemoDialOrder: [Station] = [
        .poolside, .slowFocus, .lowKey, .memoryLane, .fourToTheFloor, .islandTime, .theTube, .sheetMusic,
        .feelings, .expansions, .labyrinth, .sweat, .otaku, .thePit, .rapHouse, .fieldRecordings
    ]

    var dialPosition: Int { Self.atonemoDialOrder.firstIndex(of: self) ?? 0 }

    /// At exactly half a turn, keep the direction of the index difference.
    static func shortestDialDelta(from oldPosition: Int, to newPosition: Int) -> Int {
        let count = atonemoDialOrder.count
        let delta = (newPosition % count - oldPosition % count) % count
        if delta > count / 2 { return delta - count }
        if delta < -count / 2 { return delta + count }
        return delta
    }

    var displayName: String {
        switch self {
        case .nts1: return "NTS 1"
        case .nts2: return "NTS 2"
        case .poolside: return "Poolside"
        case .slowFocus: return "Slow Focus"
        case .lowKey: return "Low Key"
        case .memoryLane: return "Memory Lane"
        case .fourToTheFloor: return "4 To The Floor"
        case .islandTime: return "Island Time"
        case .theTube: return "The Tube"
        case .sheetMusic: return "Sheet Music"
        case .feelings: return "Feelings"
        case .expansions: return "Expansions"
        case .rapHouse: return "Rap House"
        case .labyrinth: return "Labyrinth"
        case .sweat: return "Sweat"
        case .otaku: return "Otaku"
        case .thePit: return "The Pit"
        case .fieldRecordings: return "Field Recordings"
        }
    }

    var badgeLabel: String {
        switch self {
        case .nts1: return "1"
        case .nts2: return "2"
        default: return displayName
        }
    }

    /// Asset catalog name, matching joeparkerrees/nts (kebab-case ids).
    var assetName: String {
        switch self {
        case .nts1, .nts2: return id
        case .poolside: return "poolside"
        case .slowFocus: return "slow-focus"
        case .lowKey: return "low-key"
        case .memoryLane: return "memory-lane"
        case .fourToTheFloor: return "4-to-the-floor"
        case .islandTime: return "island-time"
        case .theTube: return "the-tube"
        case .sheetMusic: return "sheet-music"
        case .feelings: return "feelings"
        case .expansions: return "expansions"
        case .rapHouse: return "rap-house"
        case .labyrinth: return "labyrinth"
        case .sweat: return "sweat"
        case .otaku: return "otaku"
        case .thePit: return "the-pit"
        case .fieldRecordings: return "field-recordings"
        }
    }

    /// Live channel number, "1" or "2", like Tuner's Station.channel.
    var channel: String? {
        switch self {
        case .nts1: return "1"
        case .nts2: return "2"
        default: return nil
        }
    }

    /// NTS's own one-liner for a mixtape (empty for the live channels, which show the current programme instead).
    var blurb: String {
        switch self {
        case .nts1, .nts2: return ""
        case .poolside: return "Balearic, boogie, and sophisti-pop for poolsides, beaches and car stereos."
        case .slowFocus: return "Meditative, relaxing and beatless: ambient, drone and ragas."
        case .lowKey: return "Keeping it simple with lo-fi hip-hop and smooth R’n’B."
        case .memoryLane: return "Turn on, tune in, drop out."
        case .fourToTheFloor: return "House and techno from past to present."
        case .islandTime: return "Easy skanking: reggae, dub, and plenty more."
        case .theTube: return "Oddball post-punk, industrial provocation, and minimal wave."
        case .sheetMusic: return "The best of classical and contemporary composition."
        case .feelings: return "Sweet soul, gospel, boogie, and beyond."
        case .expansions: return "Jazz and its many mind-expanding variations."
        case .rapHouse: return "808s and champagne"
        case .labyrinth: return "Enter the void"
        case .sweat: return "A new wave of international party music."
        case .otaku: return "Video game and anime soundtracks"
        case .thePit: return "Songs of the ancient metal bards"
        case .fieldRecordings: return "Natural ambience from NTS listeners around the world."
        }
    }

    var streamURL: URL {
        switch self {
        case .nts1: return URL(string: "https://stream-relay-geo.ntslive.net/stream?client=direct")!
        case .nts2: return URL(string: "https://stream-relay-geo.ntslive.net/stream2?client=direct")!
        default: return URL(string: "https://stream-mixtape-geo.ntslive.net/\(mixtapePath)")!
        }
    }

    private var mixtapePath: String {
        switch self {
        case .poolside: return "mixtape4"
        case .slowFocus: return "mixtape"
        case .lowKey: return "mixtape2"
        case .memoryLane: return "mixtape6"
        case .fourToTheFloor: return "mixtape5"
        case .islandTime: return "mixtape21"
        case .theTube: return "mixtape26"
        case .sheetMusic: return "mixtape35"
        case .feelings: return "mixtape27"
        case .expansions: return "mixtape3"
        case .rapHouse: return "mixtape22"
        case .labyrinth: return "mixtape31"
        case .sweat: return "mixtape24"
        case .otaku: return "mixtape36"
        case .thePit: return "mixtape34"
        case .fieldRecordings: return "mixtape23"
        case .nts1, .nts2: return ""
        }
    }

    /// Next / previous mixtape on the dial, wrapping. From a live channel, starts at the first / last mixtape.
    func steppedMixtape(_ direction: Int) -> Station {
        let list = Station.mixtapes
        guard let i = list.firstIndex(of: self) else { return direction >= 0 ? list[0] : list[list.count - 1] }
        return list[(i + direction + list.count) % list.count]
    }
}

import Foundation
import WidgetKit

struct NTSWidgetEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState

    static func timeline(state: SharedPlayerState, now: Date) -> Timeline<NTSWidgetEntry> {
        let refresh = now.addingTimeInterval(15 * 60)
        guard state.isPlaying || state.isConnecting, let station = state.currentStation,
              station.isLive else {
            return Timeline(entries: [NTSWidgetEntry(date: now, state: state)], policy: .after(refresh))
        }

        let transitions = RebroadcastTrack.transitionDates(in: state.tracks(for: station), from: now)
        let nextRefresh = transitions.last.map { min(refresh, $0.addingTimeInterval(1)) } ?? refresh
        return Timeline(
            entries: ([now] + transitions).map { NTSWidgetEntry(date: $0, state: state) },
            policy: .after(nextRefresh)
        )
    }
}

import Foundation
import WidgetKit

struct NTSWidgetEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState

    static func timeline(state: SharedPlayerState, now: Date) -> Timeline<NTSWidgetEntry> {
        Timeline(
            entries: [NTSWidgetEntry(date: now, state: state)],
            policy: .after(now.addingTimeInterval(15 * 60))
        )
    }
}

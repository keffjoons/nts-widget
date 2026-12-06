// Desktop widget for NTS Radio (Shared/TunerChrome.swift). Playback lives in
// the host app; controls are ntsradio:// links, see Shared/WidgetAction.swift.
// Both live channels always show in the readout.
import SwiftUI
import WidgetKit
import os

struct NTSWidgetProvider: TimelineProvider {
    private let stateStore = SharedPlayerStateFileStore()
    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "NTSWidgetProvider")

    func placeholder(in context: Context) -> NTSWidgetEntry {
        NTSWidgetEntry(date: .now, state: .idle())
    }

    func getSnapshot(in context: Context, completion: @escaping (NTSWidgetEntry) -> Void) {
        completion(NTSWidgetEntry(date: .now, state: .idle()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NTSWidgetEntry>) -> Void) {
        let loaded = stateStore.load()
        let now = Date.now
        let timeline = NTSWidgetEntry.timeline(state: loaded, now: now)
        logger.log("getTimeline isPlaying=\(loaded.isPlaying, privacy: .public) station=\(loaded.currentStation?.rawValue ?? "nil", privacy: .public) entries=\(timeline.entries.count, privacy: .public)")
        completion(timeline)
    }
}

struct NTSWidgetEntryView: View {
    let entry: NTSWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        TunerWidgetView(
            snapshot: .from(entry.state, at: entry.date),
            family: family,
            actions: .widget
        )
        .containerBackground(for: .widget) { Theme.ground }
    }
}

struct NTSWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AppConstants.widgetKind, provider: NTSWidgetProvider()) { entry in
            NTSWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("NTS Radio")
        .description("NTS 1, NTS 2 and the 16 Infinite Mixtapes on a hardware-style dial. Needs the NTS Radio app running (it has no Dock icon).")
        .containerBackgroundRemovable(false)
        .contentMarginsDisabled()
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

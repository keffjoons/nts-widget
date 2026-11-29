// Desktop widget for NTS Radio, drawn as the Atonemo x NTS radio player
// faceplate (Shared/TunerChrome.swift). Playback still lives in the host app;
// controls are ntsradio:// links, see Shared/WidgetAction.swift.
import SwiftUI
import WidgetKit
import os

struct NTSWidgetEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState
}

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
        logger.log("getTimeline isPlaying=\(loaded.isPlaying, privacy: .public) station=\(loaded.currentStation?.rawValue ?? "nil", privacy: .public)")
        let now = Date.now
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(15 * 60)
        completion(Timeline(entries: [NTSWidgetEntry(date: now, state: loaded)], policy: .after(nextRefresh)))
    }
}

struct NTSWidgetEntryView: View {
    let entry: NTSWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        TunerWidgetView(snapshot: .from(entry.state), family: family, actions: .widget)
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

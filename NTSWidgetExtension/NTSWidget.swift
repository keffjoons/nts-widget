// Desktop widget for NTS Radio (Shared/TunerChrome.swift). Playback lives in
// the host app; controls are ntsradio:// links, see Shared/WidgetAction.swift.
// Both live channels always show in the readout. When a title is wider than
// its lane, the timeline carries a short burst of marquee steps and a
// resting entry; otherwise it has one entry.
import SwiftUI
import WidgetKit
import os

struct NTSWidgetEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState
    var marquee = MarqueePosition()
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
        let now = Date.now
        let needsMotion = LiveMarqueeSchedule.needsMotion(
            state: loaded,
            widgetSize: context.displaySize,
            family: context.family
        )
        let schedule = LiveMarqueeSchedule(startingAt: now, needsMotion: needsMotion)
        let entries = schedule.steps.map { step in
            NTSWidgetEntry(date: step.date, state: loaded, marquee: step.position)
        }
        logger.log("getTimeline isPlaying=\(loaded.isPlaying, privacy: .public) station=\(loaded.currentStation?.rawValue ?? "nil", privacy: .public) entries=\(entries.count, privacy: .public)")
        completion(Timeline(entries: entries, policy: .after(schedule.nextRefresh)))
    }
}

struct NTSWidgetEntryView: View {
    let entry: NTSWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        TunerWidgetView(
            snapshot: .from(entry.state),
            family: family,
            actions: .widget,
            marquee: entry.marquee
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

// Desktop widget for NTS Radio (Shared/TunerChrome.swift). Playback lives in
// the host app; controls are ntsradio:// links, see Shared/WidgetAction.swift.
// Both live channels always show in the readout. When a title is wider than
// its lane, the timeline carries one entry per marquee step across the
// 15-minute refresh window (no timers or loops); otherwise it has one entry.
import SwiftUI
import WidgetKit
import os

struct NTSWidgetEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState
    var marqueeStep: Int = 0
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
        let entries = LiveMarqueeSchedule.steps(startingAt: now, needsMotion: needsMotion).map { step in
            NTSWidgetEntry(date: step.date, state: loaded, marqueeStep: step.step)
        }
        logger.log("getTimeline isPlaying=\(loaded.isPlaying, privacy: .public) station=\(loaded.currentStation?.rawValue ?? "nil", privacy: .public) entries=\(entries.count, privacy: .public)")
        let nextRefresh = now.addingTimeInterval(LiveMarqueeSchedule.refreshWindow)
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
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
            marquee: MarqueePosition(step: entry.marqueeStep)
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

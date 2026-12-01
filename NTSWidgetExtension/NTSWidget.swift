// Desktop widget for NTS Radio (Shared/TunerChrome.swift). Playback lives in
// the host app; controls are ntsradio:// links, see Shared/WidgetAction.swift.
// Shared now-playing text rotates between NTS 1 and NTS 2 using pre-computed
// timeline entries inside the 15-minute refresh window (no timers or loops).
import SwiftUI
import WidgetKit
import os

struct NTSWidgetEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState
    let tickerChannel: LiveTickerChannel

    init(date: Date, state: SharedPlayerState, tickerChannel: LiveTickerChannel = .nts1) {
        self.date = date
        self.state = state
        self.tickerChannel = tickerChannel
    }
}

struct NTSWidgetProvider: TimelineProvider {
    private let stateStore = SharedPlayerStateFileStore()
    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "NTSWidgetProvider")

    func placeholder(in context: Context) -> NTSWidgetEntry {
        NTSWidgetEntry(date: .now, state: .idle(), tickerChannel: .nts1)
    }

    func getSnapshot(in context: Context, completion: @escaping (NTSWidgetEntry) -> Void) {
        completion(NTSWidgetEntry(date: .now, state: .idle(), tickerChannel: .nts1))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NTSWidgetEntry>) -> Void) {
        let loaded = stateStore.load()
        logger.log("getTimeline isPlaying=\(loaded.isPlaying, privacy: .public) station=\(loaded.currentStation?.rawValue ?? "nil", privacy: .public)")
        let now = Date.now
        let nextRefresh = now.addingTimeInterval(NowPlayingTickerSchedule.refreshWindow)
        let entries = NowPlayingTickerSchedule.steps(startingAt: now, state: loaded).map { step in
            NTSWidgetEntry(date: step.date, state: loaded, tickerChannel: step.channel)
        }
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
            tickerChannel: entry.tickerChannel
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

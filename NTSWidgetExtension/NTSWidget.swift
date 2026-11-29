// Derived from jigjigjig/nts-macos-widget (MIT) and styled after joeparkerrees/nts (MIT).
import SwiftUI
import WidgetKit
import os
#if canImport(AppKit)
import AppKit
#endif

struct NTSWidgetEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState
}

struct NTSWidgetProvider: TimelineProvider {
    private let stateStore = SharedPlayerStateFileStore()
    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "NTSWidgetProvider")

    func placeholder(in context: Context) -> NTSWidgetEntry {
        logger.log("placeholder called")
        return makeIdleEntry()
    }

    func getSnapshot(in context: Context, completion: @escaping (NTSWidgetEntry) -> Void) {
        logger.log("getSnapshot called")
        completion(makeIdleEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NTSWidgetEntry>) -> Void) {
        logger.log("getTimeline called")
        let loaded = stateStore.load()
        logger.log("getTimeline loaded isPlaying=\(loaded.isPlaying, privacy: .public) status=\(loaded.statusText, privacy: .public) station=\(loaded.currentStation?.rawValue ?? "nil", privacy: .public)")

        let now = Date.now
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: now)
            ?? now.addingTimeInterval(30 * 60)
        completion(Timeline(entries: [NTSWidgetEntry(date: now, state: loaded)], policy: .after(nextRefresh)))
    }

    private func makeIdleEntry(date: Date = .now) -> NTSWidgetEntry {
        NTSWidgetEntry(date: date, state: .idle(updatedAt: date))
    }
}

// MARK: - Palette (flat, Braun-leaning, after joeparkerrees/nts "Tuner")

private enum Rams {
    static let ink = Color(red: 0x1D/255, green: 0x1D/255, blue: 0x1D/255)
    static let ground = Color(red: 0xEE/255, green: 0xEE/255, blue: 0xEE/255)
    static let paper = Color.white
    static let line = Color(red: 0xDD/255, green: 0xDD/255, blue: 0xDD/255)
    static let muted = Color(red: 0xA1/255, green: 0xA1/255, blue: 0xA1/255)
    static let faint = Color(red: 0xC8/255, green: 0xC8/255, blue: 0xC8/255)
    /// The one colour: Braun red from Rams's T 1000.
    static let red = Color(red: 0xE0/255, green: 0x33/255, blue: 0x0C/255)
}

struct NTSWidgetEntryView: View {
    let entry: NTSWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let status = WidgetStatus(state: entry.state)
        VStack(alignment: .leading, spacing: 0) {
            Header(status: status)
            NowPlaying(status: status)
                .padding(.top, 6)
            ControlRow(status: status)
                .padding(.top, 10)
            if family == .systemLarge {
                Text("INFINITE MIXTAPES")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Rams.muted)
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                MixtapeGrid(status: status)
            } else {
                MixtapeStepper(status: status)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.colorScheme, .light)
        .containerBackground(for: .widget) { Rams.ground }
    }
}

private struct Header: View {
    let status: WidgetStatus

    var body: some View {
        HStack(spacing: 6) {
            Text("NTS")
                .font(.system(size: 13, weight: .heavy))
                .tracking(1.0)
                .foregroundStyle(Rams.ink)
            Text("RADIO")
                .font(.system(size: 9, weight: .medium))
                .tracking(1.4)
                .foregroundStyle(Rams.muted)
            Spacer(minLength: 0)
            Circle()
                .fill(status.isLit ? Rams.red : Rams.faint)
                .frame(width: 6, height: 6)
            Text(status.label)
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.0)
                .foregroundStyle(status.isLit ? Rams.ink : Rams.muted)
        }
    }
}

private struct NowPlaying: View {
    let status: WidgetStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(status.headline)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Rams.ink)
                .lineLimit(1)
            Text(status.subline)
                .font(.system(size: 10.5))
                .foregroundStyle(Rams.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A single flat key: white, hairline border, soft lift when active.
private struct Key<Content: View>: View {
    let destination: URL
    let active: Bool
    let label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        Link(destination: destination) {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Rams.paper))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(active ? Rams.ink.opacity(0.35) : Rams.line, lineWidth: active ? 1 : 0.5))
                .shadow(color: .black.opacity(active ? 0.10 : 0.04), radius: active ? 2.5 : 1, y: active ? 2 : 1)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct ControlRow: View {
    let status: WidgetStatus

    var body: some View {
        HStack(spacing: 8) {
            Key(destination: WidgetAction.play(.nts1).url, active: status.isActive(.nts1), label: "NTS 1") {
                ChannelKey(number: "1", badge: Rams.red, lit: status.isActive(.nts1))
            }
            Key(destination: WidgetAction.play(.nts2).url, active: status.isActive(.nts2), label: "NTS 2") {
                ChannelKey(number: "2", badge: Rams.ink, lit: status.isActive(.nts2))
            }
            Key(destination: WidgetAction.toggle.url, active: false, label: status.isPlaying ? "Pause" : "Play") {
                Image(systemName: status.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Rams.ink)
            }
            .frame(width: 64)
        }
        .frame(height: 40)
    }
}

private struct ChannelKey: View {
    let number: String
    let badge: Color
    let lit: Bool

    var body: some View {
        HStack(spacing: 7) {
            Text(number)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(badge))
            Text("NTS \(number)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Rams.ink)
        }
    }
}

/// Medium widget: step through the mixtape dial with  ‹ name ›.
private struct MixtapeStepper: View {
    let status: WidgetStatus

    var body: some View {
        let current = status.station.isLive ? nil : status.station
        let prev = (current ?? .nts1).steppedMixtape(-1)
        let next = (current ?? .nts1).steppedMixtape(1)
        HStack(spacing: 8) {
            Key(destination: WidgetAction.play(prev).url, active: false, label: "Previous mixtape, \(prev.displayName)") {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).foregroundStyle(Rams.ink)
            }
            .frame(width: 40)
            Key(destination: WidgetAction.play(current ?? .poolside).url, active: current != nil && status.isActive(current!), label: "Mixtape") {
                HStack(spacing: 6) {
                    Circle().fill(current != nil && status.isLit ? Rams.red : Rams.faint).frame(width: 5, height: 5)
                    Text(current?.displayName.uppercased() ?? "MIXTAPES")
                        .font(.system(size: 10, weight: .semibold)).tracking(1.0)
                        .foregroundStyle(Rams.ink)
                        .lineLimit(1)
                }
            }
            Key(destination: WidgetAction.play(next).url, active: false, label: "Next mixtape, \(next.displayName)") {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Rams.ink)
            }
            .frame(width: 40)
        }
        .frame(height: 30)
    }
}

/// Large widget: all sixteen Infinite Mixtapes as a 4 x 4 bank of keys.
private struct MixtapeGrid: View {
    let status: WidgetStatus
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Station.mixtapes) { tape in
                let active = status.isActive(tape)
                Key(destination: WidgetAction.play(tape).url, active: active, label: tape.displayName) {
                    VStack(spacing: 4) {
                        Circle().fill(active && status.isLit ? Rams.red : Rams.faint).frame(width: 5, height: 5)
                        Text(tape.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Rams.ink)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 3)
                }
                .frame(height: 46)
            }
        }
    }
}

private struct WidgetStatus {
    enum VisualState { case idle, connecting, playing, paused, unavailable }

    let station: Station
    let hasStation: Bool
    let visualState: VisualState
    let nowTitle: String?

    init(state: SharedPlayerState) {
        station = state.currentStation ?? .nts1
        hasStation = state.currentStation != nil
        nowTitle = state.nowTitle(for: station)

        if let error = state.lastError, !error.isEmpty { visualState = .unavailable }
        else if state.statusText == "Unavailable" { visualState = .unavailable }
        else if state.isPlaying { visualState = state.statusText.hasPrefix("Connecting") ? .connecting : .playing }
        else if state.currentStation != nil { visualState = .paused }
        else { visualState = .idle }
    }

    var isPlaying: Bool { visualState == .playing || visualState == .connecting }
    var isLit: Bool { visualState == .playing || visualState == .connecting }

    func isActive(_ s: Station) -> Bool {
        hasStation && station == s && visualState != .idle && visualState != .unavailable
    }

    var label: String {
        switch visualState {
        case .idle: return "STANDBY"
        case .connecting: return "TUNING"
        case .playing: return station.isLive ? "LIVE" : "ON AIR"
        case .paused: return "PAUSED"
        case .unavailable: return "OFFLINE"
        }
    }

    var headline: String {
        switch visualState {
        case .idle: return "Choose a channel"
        case .unavailable: return "Can't reach NTS"
        default:
            if station.isLive { return nowTitle ?? station.displayName }
            return station.displayName
        }
    }

    var subline: String {
        switch visualState {
        case .idle: return "NTS 1, NTS 2 or a mixtape"
        case .unavailable: return "Tap a channel to retry"
        default:
            if station.isLive { return nowTitle == nil ? "Live radio" : "\(station.displayName) · live" }
            return station.blurb
        }
    }
}

struct NTSWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AppConstants.widgetKind, provider: NTSWidgetProvider()) { entry in
            NTSWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("NTS Radio")
        .description("NTS 1, NTS 2 and the 16 Infinite Mixtapes. Needs the NTS Radio app running (it has no Dock icon).")
        .containerBackgroundRemovable(false)
        .contentMarginsDisabled()
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

#Preview("Playing NTS 1", as: .systemMedium) {
    NTSWidget()
} timeline: {
    NTSWidgetEntry(date: .now, state: SharedPlayerState(currentStation: .nts1, isPlaying: true, statusText: "Playing NTS 1", lastError: nil, updatedAt: .now, nts1NowTitle: "Example Show", nts2NowTitle: nil))
}

#Preview("Mixtape large", as: .systemLarge) {
    NTSWidget()
} timeline: {
    NTSWidgetEntry(date: .now, state: SharedPlayerState(currentStation: .poolside, isPlaying: true, statusText: "Playing Poolside", lastError: nil, updatedAt: .now))
}

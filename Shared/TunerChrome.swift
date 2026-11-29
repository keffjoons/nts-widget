import SwiftUI
import WidgetKit
#if canImport(AppKit)
import AppKit
#endif

// Visual language taken from joeparkerrees/nts (MIT): the dial, transport,
// live-channel card and typography of the Tuner menu bar player, laid out
// as a desktop widget. Interaction is Link-based because widgets can't drag.

// MARK: - Snapshot

struct TunerSnapshot: Equatable {
    var current: Station?
    var isPlaying: Bool
    var isConnecting: Bool
    var failed: Bool
    var dialedMixtape: Station
    var volume: Double
    var nts1: ChannelInfo
    var nts2: ChannelInfo

    struct ChannelInfo: Equatable {
        var title: String?
        var location: String?
        var end: Date?
        var nextTitle: String?
        var nextStart: Date?
    }

    static func from(_ state: SharedPlayerState) -> TunerSnapshot {
        TunerSnapshot(
            current: state.currentStation,
            isPlaying: state.isPlaying && !state.statusText.hasPrefix("Connecting"),
            isConnecting: state.isPlaying && state.statusText.hasPrefix("Connecting"),
            failed: state.statusText == "Unavailable" || !(state.lastError ?? "").isEmpty,
            dialedMixtape: state.dialedMixtape.isLive ? .poolside : state.dialedMixtape,
            volume: 0.82,
            nts1: ChannelInfo(
                title: state.nts1NowTitle,
                location: state.nts1Location,
                end: state.nts1End,
                nextTitle: state.nts1NextTitle,
                nextStart: state.nts1NextStart
            ),
            nts2: ChannelInfo(
                title: state.nts2NowTitle,
                location: state.nts2Location,
                end: state.nts2End,
                nextTitle: state.nts2NextTitle,
                nextStart: state.nts2NextStart
            )
        )
    }

    var isOn: Bool { isPlaying || isConnecting }

    func info(for station: Station) -> ChannelInfo {
        switch station {
        case .nts1: return nts1
        case .nts2: return nts2
        default: return ChannelInfo()
        }
    }
}

/// Loads Tuner mixtape glyphs for the widget and the offscreen preview renderer.
/// Prefers a bundled PNG (MixtapeIcons/ in the extension) over the asset catalog,
/// because Image("name") can fail to resolve from Assets.car at widget runtime.
enum TunerArtwork {
    /// Set by the preview renderer, which has no compiled asset catalog.
    static var directory: URL?

    static func image(named name: String) -> NSImage? {
        if let directory {
            let url = directory.appendingPathComponent("\(name).png")
            if let image = NSImage(contentsOf: url) { return image }
        }
        let bundles: [Bundle] = [Bundle.main, Bundle(for: ArtworkToken.self)]
        var seen = Set<ObjectIdentifier>()
        for bundle in bundles where seen.insert(ObjectIdentifier(bundle)).inserted {
            if let url = bundle.url(forResource: name, withExtension: "png", subdirectory: "MixtapeIcons"),
               let image = NSImage(contentsOf: url) {
                return image
            }
            if let url = bundle.url(forResource: name, withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                return image
            }
            if let image = bundle.image(forResource: NSImage.Name(name)) {
                return image
            }
        }
        if let image = NSImage(named: name) { return image }
        return nil
    }
}

private final class ArtworkToken {}

// MARK: - Actions (URLs for the widget, unused when rendering previews)

struct TunerActions {
    var enabled: Bool
    var play: (Station) -> URL
    var toggle: URL

    static let none = TunerActions(
        enabled: false,
        play: { _ in URL(string: "ntsradio://play")! },
        toggle: URL(string: "ntsradio://toggle")!
    )

    static let widget = TunerActions(
        enabled: true,
        play: { WidgetAction.play($0).url },
        toggle: WidgetAction.toggle.url
    )
}

// MARK: - Widget layouts

struct TunerWidgetView: View {
    let snapshot: TunerSnapshot
    let family: WidgetFamily
    var actions: TunerActions = .widget
    /// When true, the ring shows mixtape icons (the hover state in Tuner).
    /// Large always shows them so the 16 tapes can be picked without a pointer.
    var showsIcons: Bool? = nil

    var body: some View {
        Group {
            if family == .systemLarge {
                large
            } else {
                medium
            }
        }
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
    }

    private var revealIcons: Bool { showsIcons ?? true }

    private var large: some View {
        GeometryReader { geo in
            // Four gutters: top pad, gap after dial, gap after transport, bottom pad.
            // Channel card is two rows (10pt padding + ~29pt content) and a 1pt rule ≈ 99pt;
            // budget 102 so font-metric variance can't clip the bottom.
            let pad = Theme.gutter
            let transport: CGFloat = 34
            let channels: CGFloat = 102
            let reserved = pad * 4 + transport + channels
            let dial = min(geo.size.width - pad * 2, geo.size.height - reserved)
            VStack(spacing: pad) {
                TunerDial(snapshot: snapshot, size: dial, showsIcons: revealIcons, actions: actions)
                TunerTransport(snapshot: snapshot, actions: actions)
                TunerChannels(snapshot: snapshot, actions: actions)
            }
            .padding(pad)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
    }

    private var medium: some View {
        GeometryReader { geo in
            let pad: CGFloat = 10
            let gap: CGFloat = 10
            let dial = min(geo.size.height - pad * 2, 132)
            HStack(alignment: .center, spacing: gap) {
                TunerDial(snapshot: snapshot, size: dial, showsIcons: revealIcons, actions: actions)
                VStack(spacing: 8) {
                    TunerTransport(snapshot: snapshot, actions: actions)
                    TunerChannels(snapshot: snapshot, compact: true, actions: actions)
                }
            }
            .padding(pad)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

// Preview helper when WidgetKit isn't imported? We need WidgetFamily.
// It's in WidgetKit / SwiftUI on macOS 14. NTSWidget imports WidgetKit.
// TunerChrome used by the command-line renderer also needs WidgetFamily.
// WidgetFamily is in WidgetKit. Import WidgetKit here? The renderer would then need WidgetKit, which is fine on macOS.

// MARK: - Dial (from Tuner/Dial.swift, without drag/hover)

struct TunerDial: View {
    let snapshot: TunerSnapshot
    var size: CGFloat
    var showsIcons: Bool
    var actions: TunerActions

    private var radius: CGFloat { size / 2 }
    private var ringRadius: CGFloat { radius - size * 17.5 / 256 }
    private var centerRadius: CGFloat { ringRadius - size * 26 / 256 }
    private var mixtapes: [Station] { Station.mixtapes }
    private var count: Int { mixtapes.count }
    private var step: Double { 360 / Double(count) }
    private var dialPosition: Int { mixtapes.firstIndex(of: snapshot.dialedMixtape) ?? 0 }
    private var dialIsIdle: Bool { snapshot.current?.isLive ?? true }
    private var beadScale: CGFloat { max(0.7, size / 256) }
    private var iconSize: CGFloat { max(14, 20 * beadScale) }
    private var beadSize: CGFloat { 30 * beadScale }
    private var idleBeadSize: CGFloat { 7 * beadScale }

    var body: some View {
        ZStack {
            Circle().fill(Theme.paper)

            ForEach(0..<count, id: \.self) { position in
                mark(position)
            }

            bead

            readout
                .frame(width: max(80, centerRadius * 2 - 2))

            if actions.enabled {
                Link(destination: actions.toggle) {
                    Color.clear
                        .frame(width: centerRadius * 2, height: centerRadius * 2)
                        .contentShape(Circle())
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mixtape dial")
        .accessibilityValue(snapshot.dialedMixtape.displayName)
    }

    private func mark(_ position: Int) -> some View {
        let station = mixtapes[position]
        let isDialed = position == dialPosition
        let angle = Double(position) * step * .pi / 180
        let dot = max(2.5, 3 * beadScale)

        let visual = ZStack {
            Circle()
                .fill(Theme.faint)
                .frame(width: dot, height: dot)
                .opacity(showsIcons ? 0 : 1)
            StationIcon(station: station)
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(Theme.muted)
                .opacity(showsIcons ? 1 : 0)
        }
        .opacity(isDialed ? 0 : 1)
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())

        return Group {
            if actions.enabled {
                Link(destination: actions.play(station)) { visual }
            } else {
                visual
            }
        }
        .position(x: radius + ringRadius * sin(angle), y: radius - ringRadius * cos(angle))
    }

    private var bead: some View {
        let icon = StationIcon(station: snapshot.dialedMixtape)
            .frame(width: 15 * beadScale, height: 15 * beadScale)
            .rotationEffect(.degrees(-Double(dialPosition) * step))

        let view = ZStack {
            if dialIsIdle {
                // Hollow bead: small ring at rest, ringed icon when icons are showing.
                Circle()
                    .fill(Theme.paper)
                    .overlay(Circle().strokeBorder(Theme.ink, lineWidth: 1.5))
                    .frame(width: idleBeadSize, height: idleBeadSize)
                    .opacity(showsIcons ? 0 : 1)
                Circle()
                    .fill(Theme.paper)
                    .overlay(Circle().strokeBorder(Theme.ink, lineWidth: 1.5))
                    .frame(width: beadSize, height: beadSize)
                    .overlay { icon.foregroundStyle(Theme.ink) }
                    .opacity(showsIcons ? 1 : 0)
            } else {
                Circle()
                    .fill(Theme.ink)
                    .frame(width: showsIcons ? beadSize : idleBeadSize, height: showsIcons ? beadSize : idleBeadSize)
                    .overlay {
                        icon
                            .foregroundStyle(Theme.paper)
                            .opacity(showsIcons ? 1 : 0)
                    }
            }
        }
        .offset(y: -ringRadius)
        .rotationEffect(.degrees(Double(dialPosition) * step))

        return view
    }

    private var readout: some View {
        let station = snapshot.current ?? .nts1
        let info = snapshot.info(for: station)
        let isLive = station.isLive
        let headline: String = {
            if snapshot.failed { return "Couldn’t connect" }
            if isLive { return info.title ?? station.displayName }
            return station.displayName
        }()
        let kicker: String = isLive ? station.displayName : "Mixtape"
        let detail: String = {
            if snapshot.failed { return "Tap to try again." }
            if !isLive { return station.blurb }
            var parts: [String] = []
            if let location = info.location { parts.append(location) }
            if let end = info.end {
                parts.append("Until \(end.formatted(date: .omitted, time: .shortened))")
            }
            return parts.isEmpty ? "Live" : parts.joined(separator: " · ")
        }()

        return VStack(spacing: 4) {
            HStack(spacing: 5) {
                if snapshot.isPlaying, snapshot.current != nil {
                    Circle().fill(Theme.red).frame(width: 5, height: 5)
                }
                Text(kicker)
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.muted)

            Text(headline)
                .font(.system(size: size < 150 ? 13 : 15))
                .foregroundStyle(Theme.ink)
                .lineLimit(3)
                .minimumScaleFactor(0.85)

            Text(detail)
                .font(.system(size: size < 150 ? 10 : 12))
                .foregroundStyle(Theme.muted)
                .lineLimit(isLive ? 1 : 4)
                .minimumScaleFactor(isLive ? 0.5 : 0.8)
                .allowsTightening(true)
                .monospacedDigit()
        }
        .multilineTextAlignment(.center)
        .allowsHitTesting(false)
    }
}

// MARK: - Station icon (from Tuner/Dial.swift)

struct StationIcon: View {
    let station: Station

    var body: some View {
        if let channel = station.channel {
            GeometryReader { geometry in
                RoundedRectangle(cornerRadius: geometry.size.width * 0.14)
                    .overlay {
                        Text(channel)
                            .font(.system(size: geometry.size.width * 0.72, weight: .semibold))
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
        } else if let image = TunerArtwork.image(named: station.assetName) {
            Image(nsImage: image)
                .resizable()
                .renderingMode(.template)
                .interpolation(.high)
                .scaledToFit()
        } else {
            Image(station.assetName, bundle: .main)
                .resizable()
                .renderingMode(.template)
                .interpolation(.high)
                .scaledToFit()
        }
    }
}

// MARK: - Transport (from Tuner/Panel.swift)

struct TunerTransport: View {
    let snapshot: TunerSnapshot
    var actions: TunerActions
    var showsVolume: Bool = true

    var body: some View {
        HStack(spacing: 14) {
            playButton
            if showsVolume {
                TunerVolumeSlider(value: snapshot.volume)
            }
        }
        .frame(height: 34)
    }

    @ViewBuilder
    private var playButton: some View {
        let button = ZStack {
            Circle().fill(Theme.ink)
            TransportGlyph(stop: snapshot.isOn ? 1 : 0)
                .fill(Theme.ground)
                .overlay {
                    TransportGlyph(stop: snapshot.isOn ? 1 : 0)
                        .stroke(Theme.ground, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
        }
        .frame(width: 34, height: 34)

        if actions.enabled {
            Link(destination: actions.toggle) { button }
                .accessibilityLabel(snapshot.isOn ? "Stop" : "Play")
        } else {
            button
        }
    }
}

/// Play and stop as one shape. Copied from joeparkerrees/nts TransportGlyph.
struct TransportGlyph: Shape {
    var stop: Double

    var animatableData: Double {
        get { stop }
        set { stop = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let play = CGRect(x: rect.midX - 3.4, y: rect.midY - 5, width: 8.6, height: 10)
        let square = CGRect(x: rect.midX - 4, y: rect.midY - 4, width: 8, height: 8)
        let playPoints = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 1)]
        let stopPoints = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]

        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * stop }
        let box = CGRect(
            x: mix(play.minX, square.minX), y: mix(play.minY, square.minY),
            width: mix(play.width, square.width), height: mix(play.height, square.height)
        )
        let points = zip(playPoints, stopPoints).map { from, to in
            CGPoint(x: box.minX + mix(from.x, to.x) * box.width, y: box.minY + mix(from.y, to.y) * box.height)
        }

        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}

struct TunerVolumeSlider: View {
    var value: Double
    private let knob: CGFloat = 14

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - knob
            let x = width * value
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line).frame(height: 2)
                Capsule().fill(Theme.ink).frame(width: x + knob / 2, height: 2)
                Circle()
                    .fill(Theme.knob)
                    .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
                    .frame(width: knob, height: knob)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 32)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}

// MARK: - Live channels (from Tuner/Panel.swift)

struct TunerChannels: View {
    let snapshot: TunerSnapshot
    var compact: Bool = false
    var actions: TunerActions

    var body: some View {
        VStack(spacing: 0) {
            channelRow(.nts1)
            Rectangle().fill(Theme.ground).frame(height: 1).padding(.leading, compact ? 44 : 48)
            channelRow(.nts2)
        }
        .background(Theme.paper)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
    }

    @ViewBuilder
    private func channelRow(_ station: Station) -> some View {
        let row = TunerChannelRow(station: station, snapshot: snapshot, compact: compact)
        if actions.enabled {
            Link(destination: actions.play(station)) { row }
                .buttonStyle(.plain)
        } else {
            row
        }
    }
}

struct TunerChannelRow: View {
    let station: Station
    let snapshot: TunerSnapshot
    var compact: Bool = false

    private static let capTop: CGFloat = {
        #if canImport(AppKit)
        let font = NSFont.systemFont(ofSize: 13)
        return font.ascender - font.capHeight
        #else
        return 2
        #endif
    }()

    private var isRed: Bool { station == .nts1 }
    private var isPlaying: Bool { snapshot.current == station && snapshot.isPlaying }
    private var info: TunerSnapshot.ChannelInfo { snapshot.info(for: station) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(station.channel ?? "")
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(isRed ? Theme.onRed : Theme.ink)
                .frame(width: 26, height: 26)
                .background {
                    Circle().fill(isRed ? Theme.red : Theme.paper)
                    if !isRed { Circle().strokeBorder(Theme.line, lineWidth: 1) }
                }
                .padding(.top, Self.capTop)

            VStack(alignment: .leading, spacing: 2) {
                Text(info.title ?? station.displayName)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink)
                if let nextStart = info.nextStart, let nextTitle = info.nextTitle {
                    HStack(spacing: 6) {
                        Text(nextStart.formatted(date: .omitted, time: .shortened))
                            .monospacedDigit()
                        Text(nextTitle)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 12)
        .padding(.trailing, compact ? 20 : 24)
        .padding(.vertical, compact ? 7 : 10)
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(Theme.red)
                .frame(width: 5, height: 5)
                .opacity(isPlaying ? 1 : 0)
                .padding(.top, 12)
                .padding(.trailing, 12)
        }
        .contentShape(Rectangle())
        .accessibilityLabel("\(station.displayName), \(info.title ?? "live")")
        .accessibilityValue(isPlaying ? "Playing" : "")
    }
}

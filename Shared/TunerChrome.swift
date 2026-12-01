import SwiftUI
import WidgetKit
#if canImport(AppKit)
import AppKit
#endif

// Hardware-style NTS Radio faceplate widget: channel 1 & 2 concave buttons,
// the 16-mixtape knurled jog-wheel, a bottom-right AirPlay output picker, and
// one shared sliding now-playing readout that rotates between NTS 1 and NTS 2
// via pre-scheduled WidgetKit timeline entries (no timers or infinite loops).
// Every control is a `Link` to an ntsradio:// URL handled by the host app —
// see Shared/WidgetAction.swift. Render-path I/O (see `TunerArtwork`) is
// local bundled artwork only (cached in memory; zero network I/O, timers,
// infinite animations, or host IPC).

// MARK: - Snapshot & live ticker model

enum LiveTickerChannel: Int, CaseIterable, Equatable, Sendable {
    case nts1 = 0
    case nts2 = 1

    var station: Station {
        switch self {
        case .nts1: return .nts1
        case .nts2: return .nts2
        }
    }

    var next: LiveTickerChannel {
        switch self {
        case .nts1: return .nts2
        case .nts2: return .nts1
        }
    }

    var cueColor: Color {
        switch self {
        case .nts1: return Theme.Hardware.redBowlBottom
        case .nts2: return Theme.Hardware.boneRim
        }
    }
}

/// One slide of the shared now-playing readout. Always bound to either NTS 1
/// or NTS 2, independent of which stream (live channel or mixtape) is playing.
struct NowPlayingTickerItem: Equatable, Sendable {
    let channel: LiveTickerChannel
    let title: String
    let endTimeText: String?
    let isActive: Bool
    let isFault: Bool
    let isFallbackTitle: Bool

    var station: Station { channel.station }
    var accessibleTitle: String { title }

    static let fallbackTitle = "Live radio"

    static func make(
        for channel: LiveTickerChannel,
        snapshot: TunerSnapshot
    ) -> NowPlayingTickerItem {
        let station = channel.station
        let info = snapshot.info(for: station)
        let trimmed = info.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (trimmed?.isEmpty == false) ? trimmed! : fallbackTitle
        let endText = info.end.map { "–\($0.formatted(date: .omitted, time: .shortened))" }

        return NowPlayingTickerItem(
            channel: channel,
            title: resolvedTitle,
            endTimeText: endText,
            isActive: snapshot.isActive(station),
            isFault: snapshot.failed && snapshot.current == station,
            isFallbackTitle: trimmed?.isEmpty != false
        )
    }
}

/// Deterministic WidgetKit timeline schedule for the shared now-playing ticker.
/// Pre-computes bounded entries within one 15-minute refresh window so chronod
/// advances the carousel with zero timers, zero extra reload budget, and zero
/// side effects on host audio playback.
enum NowPlayingTickerSchedule {
    static let dwellInterval: TimeInterval = 15
    static let refreshWindow: TimeInterval = 15 * 60

    struct Step: Equatable, Sendable {
        let date: Date
        let channel: LiveTickerChannel
    }

    /// Starts on NTS 2 when NTS 2 is currently selected so tapping channel 2
    /// shows its programme immediately, then still alternates through both
    /// channels on every subsequent dwell step.
    static func initialChannel(for state: SharedPlayerState) -> LiveTickerChannel {
        state.currentStation == .nts2 ? .nts2 : .nts1
    }

    static func steps(
        startingAt start: Date,
        state: SharedPlayerState,
        dwell: TimeInterval = dwellInterval,
        window: TimeInterval = refreshWindow
    ) -> [Step] {
        let safeDwell = max(1, dwell)
        let count = max(2, Int((window / safeDwell).rounded(.down)))
        var channel = initialChannel(for: state)
        var result: [Step] = []
        result.reserveCapacity(count)

        for index in 0..<count {
            let date = start.addingTimeInterval(Double(index) * safeDwell)
            result.append(Step(date: date, channel: channel))
            channel = channel.next
        }
        return result
    }
}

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
            volume: SharedPlayerState.clampedVolume(state.volume),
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

    /// Playing or connecting on exactly this station.
    func isActive(_ station: Station) -> Bool { isOn && current == station }

    /// Any Infinite Mixtape playing or connecting.
    var mixtapeIsOn: Bool { isOn && current.map { !$0.isLive } == true }

    /// The mixtape currently playing or connecting (nil when idle, paused,
    /// failed, or tuned to a live channel).
    var activeMixtape: Station? {
        guard mixtapeIsOn, !failed, let current, !current.isLive else { return nil }
        return current
    }

    /// The dialed mixtape's glyph glows only while it is playing or
    /// connecting, so it goes dark together with the mixtape LED on pause.
    func mixtapeGlows(_ station: Station) -> Bool {
        station == dialedMixtape && isActive(station) && !failed
    }

    /// Index on the dial ring; the pointer sits at `dialPosition * 22.5°`.
    var dialPosition: Int { Station.atonemoDialOrder.firstIndex(of: dialedMixtape) ?? 0 }

    func info(for station: Station) -> ChannelInfo {
        switch station {
        case .nts1: return nts1
        case .nts2: return nts2
        default: return ChannelInfo()
        }
    }

    func tickerItem(for channel: LiveTickerChannel) -> NowPlayingTickerItem {
        NowPlayingTickerItem.make(for: channel, snapshot: self)
    }
}

/// Loads mixtape glyphs for the widget and the offscreen preview renderer.
/// Prefers a bundled PNG (MixtapeIcons/ in the extension) over the asset catalog,
/// because Image("name") can fail to resolve from Assets.car at widget runtime.
/// Cached in memory so multi-entry WidgetKit timelines read each PNG once.
enum TunerArtwork {
    /// Set by the preview renderer, which has no compiled asset catalog.
    static var directory: URL?
    private static let cache = NSCache<NSString, NSImage>()

    static func image(named name: String) -> NSImage? {
        let key = "\(directory?.path ?? "")::\(name)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        if let image = loadImage(named: name) {
            cache.setObject(image, forKey: key)
            return image
        }
        return nil
    }

    private static func loadImage(named name: String) -> NSImage? {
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

// MARK: - Actions (URLs for the widget, inert when rendering previews)

struct TunerActions {
    var enabled: Bool
    var play: (Station) -> URL
    var toggle: URL
    var airplay: URL

    static let none = TunerActions(
        enabled: false,
        play: { WidgetAction.play($0).url },
        toggle: WidgetAction.toggle.url,
        airplay: WidgetAction.airplay.url
    )

    static let widget = TunerActions(
        enabled: true,
        play: { WidgetAction.play($0).url },
        toggle: WidgetAction.toggle.url,
        airplay: WidgetAction.airplay.url
    )
}

/// A `Link` in the widget; just the label when actions are disabled (previews).
private struct ActionLink<Label: View>: View {
    let actions: TunerActions
    let destination: URL
    @ViewBuilder let label: () -> Label

    var body: some View {
        if actions.enabled {
            Link(destination: destination) { label() }
                .buttonStyle(.plain)
        } else {
            label()
        }
    }
}

// MARK: - Widget layouts

/// Optional transition scrub state used only by offscreen motion-proof renders
/// to capture exact mid-transition frames without runtime timers.
struct TickerTransitionPreview: Equatable {
    let from: LiveTickerChannel
    let to: LiveTickerChannel
    /// Progress in 0...1 from `from` to `to`.
    let progress: CGFloat
    let reduceMotion: Bool
}

struct TunerWidgetView: View {
    let snapshot: TunerSnapshot
    let family: WidgetFamily
    var actions: TunerActions = .widget
    /// Active live channel displayed in the shared sliding now-playing slot.
    var tickerChannel: LiveTickerChannel = .nts1
    /// True inside WidgetKit so the outer metallic rim follows the system's
    /// `ContainerRelativeShape`. False in offscreen previews, which use the
    /// matching continuous `widgetCornerRadius`.
    var usesContainerShape: Bool = true
    /// Nil during normal rendering; set only by offscreen motion-proof frames.
    var transitionPreview: TickerTransitionPreview? = nil

    var body: some View {
        GeometryReader { geo in
            let layout = FaceplateLayout(widgetSize: geo.size, family: family)
            if family == .systemLarge {
                VStack(spacing: 0) {
                    HardwareFaceplate(
                        snapshot: snapshot,
                        actions: actions,
                        layout: layout,
                        tickerChannel: tickerChannel,
                        transitionPreview: transitionPreview
                    )
                    Seam(axis: .horizontal)
                    ReadoutDeck(
                        snapshot: snapshot,
                        actions: actions,
                        tickerChannel: tickerChannel,
                        transitionPreview: transitionPreview
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Plate())
                }
            } else {
                HardwareFaceplate(
                    snapshot: snapshot,
                    actions: actions,
                    layout: layout,
                    tickerChannel: tickerChannel,
                    transitionPreview: transitionPreview
                )
            }
        }
        .environment(\.colorScheme, .dark)
        .background(Theme.ground)
        .overlay {
            outerBevel
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var outerBevel: some View {
        let rim = LinearGradient(
            colors: [Color.white.opacity(0.11), Color.white.opacity(0.02), Color.black.opacity(0.35)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        if usesContainerShape {
            ContainerRelativeShape()
                .strokeBorder(rim, lineWidth: 0.75)
        } else {
            RoundedRectangle(cornerRadius: FaceplateLayout.widgetCornerRadius, style: .continuous)
                .strokeBorder(rim, lineWidth: 0.75)
        }
    }
}

// MARK: - Faceplate geometry

/// Every frame on the faceplate, computed once so the views and the hit-target
/// tests share the same numbers. Coordinates are in the faceplate's own space
/// (origin top-left of the hardware unit), except where noted as dial-local.
struct FaceplateLayout {
    /// The widget's continuous corner radius on macOS.
    static let widgetCornerRadius: CGFloat = 22
    /// A vertical or horizontal `Seam`: 1 pt groove + 0.5 pt lip.
    static let seamWidth: CGFloat = 1.5
    static let mixtapeStep = 360.0 / 16
    /// Minimum gap between neighbouring mixtape tap targets.
    static let mixtapeKeyGap: CGFloat = 0.5
    /// Inset from an outer rounded corner to keep LEDs and the AirPlay control
    /// optically centered inside the 22 pt continuous corner radius.
    static let cornerInset: CGFloat = 18
    /// Square tap target for the AirPlay route picker button.
    static let airplayButtonSide: CGFloat = 24
    /// Height of the side-by-side NTS 1 / NTS 2 strip in the medium faceplate.
    static let mediumButtonsHeight: CGFloat = 82

    let size: CGSize
    let family: WidgetFamily

    init(size: CGSize, family: WidgetFamily = .systemMedium) {
        self.size = size
        self.family = family
    }

    /// Large: the top ~70.6% (250 pt of 354 pt) is the hardware faceplate,
    /// leaving a roomier single-ticker readout deck underneath.
    init(widgetSize: CGSize, family: WidgetFamily) {
        if family == .systemLarge {
            self.init(
                size: CGSize(width: widgetSize.width, height: (widgetSize.height * 0.706).rounded()),
                family: family
            )
        } else {
            self.init(size: widgetSize, family: family)
        }
    }

    // Plates

    var leftWidth: CGFloat {
        family == .systemLarge ? 104 : (size.width * 0.445).rounded()
    }
    var plateWidth: CGFloat { size.width }
    var moduleHeight: CGFloat { (size.height - Self.seamWidth) / 2 }
    var mediumChannelWidth: CGFloat { (leftWidth - Self.seamWidth) / 2 }
    var mediumTickerHeight: CGFloat { max(0, size.height - Self.mediumButtonsHeight - Self.seamWidth) }

    var mediumTickerFrame: CGRect {
        CGRect(x: 0, y: Self.mediumButtonsHeight + Self.seamWidth, width: leftWidth, height: mediumTickerHeight)
    }

    var dialFrame: CGRect {
        CGRect(x: leftWidth + Self.seamWidth, y: 0, width: plateWidth - leftWidth - Self.seamWidth, height: size.height)
    }

    // Icon & control sizing

    var airplayWellSize: CGFloat { family == .systemLarge ? 23 : 21 }
    var airplayIconSize: CGFloat { family == .systemLarge ? 11.5 : 10.5 }

    // Dial unit (dial-local)

    var dialSide: CGFloat { min(dialFrame.width, dialFrame.height) }
    var dialScale: CGFloat { dialSide / 148 }
    var mixtapeIconSize: CGFloat { min(20, max(14.5, dialSide * 0.098)) }

    /// Square tap target of a glyph: the icon plus padding, trimmed where the
    /// ring is tight (medium) so neighbouring `Link`s never overlap. Adjacent
    /// keys are the closest pair, so their axis-aligned gap bounds the side.
    var mixtapeKeySide: CGFloat {
        let centers = Station.atonemoDialOrder.indices.map(mixtapeKeyCenter(at:))
        let tightest = zip(centers, centers.dropFirst() + centers.prefix(1))
            .map { max(abs($0.x - $1.x), abs($0.y - $1.y)) }
            .min() ?? .infinity
        return min(mixtapeIconSize + 8, tightest - Self.mixtapeKeyGap)
    }

    var ringRadius: CGFloat { dialSide / 2 - dialSide * 0.042 - mixtapeIconSize / 2 }
    var jogRadius: CGFloat { ringRadius - mixtapeIconSize / 2 - dialSide * 0.044 }

    var dialCenter: CGPoint {
        if family == .systemMedium {
            let preferredX = min(dialFrame.width / 2, dialSide / 2 + 6)
            return CGPoint(x: preferredX, y: dialFrame.height / 2)
        }
        return CGPoint(x: dialFrame.width / 2, y: dialFrame.height / 2)
    }

    /// Dial-local centre of the glyph at `position` (clockwise from 12:00).
    func mixtapeKeyCenter(at position: Int) -> CGPoint {
        let angle = Double(position) * Self.mixtapeStep * .pi / 180
        return CGPoint(x: dialCenter.x + ringRadius * sin(angle), y: dialCenter.y - ringRadius * cos(angle))
    }

    /// Faceplate-space tap targets of the 16 mixtape glyphs, in dial order.
    var mixtapeKeyFrames: [CGRect] {
        Station.atonemoDialOrder.indices.map { position in
            let center = mixtapeKeyCenter(at: position)
            let side = mixtapeKeySide
            return CGRect(
                x: dialFrame.minX + center.x - side / 2,
                y: dialFrame.minY + center.y - side / 2,
                width: side,
                height: side
            )
        }
    }

    /// Dial-local center of the top-right mixtape status LED.
    var mixtapeLEDCenter: CGPoint {
        CGPoint(x: dialFrame.width - Self.cornerInset, y: Self.cornerInset)
    }

    /// Dial-local center of the bottom-right AirPlay output picker button.
    var airplayButtonCenter: CGPoint {
        CGPoint(x: dialFrame.width - Self.cornerInset, y: dialFrame.height - Self.cornerInset)
    }

    /// Faceplate-space tap target of the AirPlay output picker button.
    var airplayButtonFrame: CGRect {
        let side = Self.airplayButtonSide
        return CGRect(
            x: dialFrame.minX + airplayButtonCenter.x - side / 2,
            y: dialFrame.minY + airplayButtonCenter.y - side / 2,
            width: side,
            height: side
        )
    }
}

// MARK: - Chassis materials

/// One anodised plate: micro-matte obsidian lit from the top-left. Outer bevel
/// framing lives on the full widget shell so it follows the rounded corners.
private struct Plate: View {
    var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [Theme.Hardware.obsidianLit, Theme.Hardware.obsidianLift, Theme.Hardware.obsidian],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
    }
}

/// Recessed hairline between plates: a dark groove with a lit lower lip.
private struct Seam: View {
    let axis: Axis

    var body: some View {
        let groove = Color.black.opacity(0.75)
        let lip = Color.white.opacity(0.07)
        if axis == .vertical {
            HStack(spacing: 0) {
                groove.frame(width: 1)
                lip.frame(width: 0.5)
            }
        } else {
            VStack(spacing: 0) {
                groove.frame(height: 1)
                lip.frame(height: 0.5)
            }
        }
    }
}

// MARK: - Hardware faceplate

private struct HardwareFaceplate: View {
    let snapshot: TunerSnapshot
    let actions: TunerActions
    let layout: FaceplateLayout
    let tickerChannel: LiveTickerChannel
    let transitionPreview: TickerTransitionPreview?

    var body: some View {
        let size = layout.size
        HStack(spacing: 0) {
            if layout.family == .systemLarge {
                VStack(spacing: 0) {
                    ChannelModule(
                        station: .nts1,
                        snapshot: snapshot,
                        actions: actions,
                        compact: false
                    )
                    .frame(height: layout.moduleHeight)
                    Seam(axis: .horizontal)
                    ChannelModule(
                        station: .nts2,
                        snapshot: snapshot,
                        actions: actions,
                        compact: false
                    )
                    .frame(height: layout.moduleHeight)
                }
                .frame(width: layout.leftWidth)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ChannelModule(
                            station: .nts1,
                            snapshot: snapshot,
                            actions: actions,
                            compact: true
                        )
                        .frame(width: layout.mediumChannelWidth)
                        Seam(axis: .vertical)
                        ChannelModule(
                            station: .nts2,
                            snapshot: snapshot,
                            actions: actions,
                            compact: true
                        )
                        .frame(width: layout.mediumChannelWidth)
                    }
                    .frame(height: FaceplateLayout.mediumButtonsHeight)

                    Seam(axis: .horizontal)

                    ZStack {
                        Plate()
                        NowPlayingTickerSlot(
                            snapshot: snapshot,
                            actions: actions,
                            channel: tickerChannel,
                            style: .mediumCompact,
                            transitionPreview: transitionPreview
                        )
                        .padding(.leading, 8)
                        .padding(.trailing, 7)
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                    }
                    .frame(height: layout.mediumTickerHeight)
                }
                .frame(width: layout.leftWidth)
            }

            Seam(axis: .vertical)

            DialUnit(snapshot: snapshot, actions: actions, layout: layout)
                .frame(width: layout.dialFrame.width, height: layout.dialFrame.height)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }
}

// MARK: - Channel modules (NTS 1 / NTS 2)

private struct ChannelModule: View {
    let station: Station
    let snapshot: TunerSnapshot
    let actions: TunerActions
    let compact: Bool

    private var isRed: Bool { station == .nts1 }

    var body: some View {
        GeometryReader { geo in
            let ledSize: CGFloat = compact ? 5 : 5.5
            let ledInsetRight: CGFloat = compact ? 11 : 13
            let ledInsetTop: CGFloat = compact ? 11 : (isRed ? 14 : 12)
            let verticalPadding: CGFloat = compact ? 26 : 32
            let diameter = min(
                geo.size.width * (compact ? 0.65 : 0.66),
                max(28, geo.size.height - verticalPadding)
            )
            let buttonCenterY = geo.size.height / 2 + (compact ? 4 : 3)

            ZStack(alignment: .topLeading) {
                Plate()

                StatusLED(
                    isOn: snapshot.isActive(station),
                    fault: snapshot.failed && snapshot.current == station,
                    size: ledSize
                )
                .position(x: geo.size.width - ledInsetRight, y: ledInsetTop)

                ActionLink(actions: actions, destination: actions.play(station)) {
                    ConcaveButton(
                        rim: isRed ? Theme.Hardware.redRim : Theme.Hardware.boneRim,
                        bowlTop: isRed ? Theme.Hardware.redBowlTop : Theme.Hardware.boneBowlTop,
                        bowlBottom: isRed ? Theme.Hardware.redBowlBottom : Theme.Hardware.boneBowlBottom,
                        diameter: diameter
                    )
                    .contentShape(Circle())
                }
                .accessibilityLabel("Play \(station.displayName)")
                .position(x: geo.size.width / 2, y: buttonCenterY)
            }
        }
    }
}

/// Matte dished push button: a rim with a concave bowl that's shaded at the
/// top (lit from above, so the far wall of the dish is in shadow) and catches
/// a bounce at the bottom, casting a soft shadow down-right onto the chassis.
private struct ConcaveButton: View {
    let rim: Color
    let bowlTop: Color
    let bowlBottom: Color
    let diameter: CGFloat

    var body: some View {
        let lip = diameter * 0.085
        ZStack {
            Circle()
                .fill(rim)
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.35), Color.clear, Color.black.opacity(0.30)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                )
            Circle()
                .fill(LinearGradient(colors: [bowlTop, bowlBottom], startPoint: .top, endPoint: .bottom))
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [Color.black.opacity(0.28), Color.white.opacity(0.18)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                )
                .padding(lip)
        }
        .frame(width: diameter, height: diameter)
        .compositingGroup()
        .shadow(color: .black.opacity(0.55), radius: diameter * 0.08, x: diameter * 0.03, y: diameter * 0.09)
    }
}

/// Recessed circular indicator: a warm-white glow when on, a dark socket with
/// a lit lower bezel when off, red when that source failed to connect.
private struct StatusLED: View {
    let isOn: Bool
    var fault: Bool = false
    let size: CGFloat

    var body: some View {
        let lit = fault ? Theme.Hardware.ledFault : Theme.Hardware.led
        ZStack {
            Circle()
                .fill(Theme.Hardware.socket)
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [Color.black.opacity(0.8), Color.white.opacity(0.12)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.6
                    )
                )
                .frame(width: size + 1.5, height: size + 1.5)

            if isOn || fault {
                Circle()
                    .fill(RadialGradient(colors: [Color.white, lit], center: .center, startRadius: 0, endRadius: size / 2))
                    .frame(width: size, height: size)
                    .shadow(color: lit.opacity(0.9), radius: size * 0.6)
                    .shadow(color: lit.opacity(0.45), radius: size * 1.4)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Dial unit

private struct DialUnit: View {
    let snapshot: TunerSnapshot
    let actions: TunerActions
    let layout: FaceplateLayout

    var body: some View {
        let scale = layout.dialScale

        ZStack(alignment: .topLeading) {
            Plate()

            StatusLED(
                isOn: snapshot.mixtapeIsOn,
                fault: snapshot.failed && snapshot.current?.isLive == false,
                size: min(6.5, 5.0 * scale)
            )
            .position(layout.mixtapeLEDCenter)

            AirPlayKey(
                actions: actions,
                wellSize: layout.airplayWellSize,
                iconSize: layout.airplayIconSize,
                side: FaceplateLayout.airplayButtonSide
            )
            .position(layout.airplayButtonCenter)

            JogWheel(snapshot: snapshot, actions: actions, radius: layout.jogRadius)
                .position(layout.dialCenter)

            ForEach(Array(Station.atonemoDialOrder.enumerated()), id: \.element) { position, station in
                MixtapeKey(
                    station: station,
                    snapshot: snapshot,
                    actions: actions,
                    iconSize: layout.mixtapeIconSize,
                    side: layout.mixtapeKeySide
                )
                .position(layout.mixtapeKeyCenter(at: position))
            }
        }
    }
}

/// Recessed circular AirPlay control milled into the bottom-right corner of
/// the dial plate, using the same monochrome silkscreen tone as the ring.
private struct AirPlayKey: View {
    let actions: TunerActions
    let wellSize: CGFloat
    let iconSize: CGFloat
    let side: CGFloat

    var body: some View {
        ActionLink(actions: actions, destination: actions.airplay) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Theme.Hardware.socket, Theme.Hardware.obsidian],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Circle().strokeBorder(
                            LinearGradient(
                                colors: [Color.black.opacity(0.85), Color.white.opacity(0.11)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                    )
                    .frame(width: wellSize, height: wellSize)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Theme.Hardware.dialFaceShade, Theme.Hardware.obsidianLit.opacity(0.88)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Circle().strokeBorder(
                            LinearGradient(
                                colors: [Color.black.opacity(0.42), Color.white.opacity(0.08)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )
                    )
                    .frame(width: wellSize - 2.5, height: wellSize - 2.5)

                Image(systemName: "airplayaudio")
                    .font(.system(size: iconSize, weight: .medium))
                    .foregroundStyle(Color.white.opacity(Theme.Hardware.silkscreenIdle))
                    .offset(y: -0.25)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
        }
        .accessibilityLabel("Choose AirPlay output")
    }
}

/// A silkscreened mixtape glyph on the faceplate ring; tapping it plays that
/// mixtape, which also snaps the dial pointer to it.
private struct MixtapeKey: View {
    let station: Station
    let snapshot: TunerSnapshot
    let actions: TunerActions
    let iconSize: CGFloat
    /// Square tap target, `FaceplateLayout.mixtapeKeySide`.
    let side: CGFloat

    var body: some View {
        let isDialed = station == snapshot.dialedMixtape
        let glows = snapshot.mixtapeGlows(station)
        ActionLink(actions: actions, destination: actions.play(station)) {
            StationIcon(station: station)
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(Color.white.opacity(isDialed ? 1 : Theme.Hardware.silkscreenIdle))
                .shadow(color: .white.opacity(glows ? 0.75 : 0), radius: glows ? 3 : 0)
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(station.displayName)
    }
}

/// The big knurled jog-wheel sitting in its recessed well, with the ▲ pointer
/// on the dialed mixtape and the brushed-silver play/pause cap in the middle.
private struct JogWheel: View {
    let snapshot: TunerSnapshot
    let actions: TunerActions
    let radius: CGFloat

    var body: some View {
        let diameter = radius * 2
        let knurl = max(2.5, diameter * 0.035)
        let pointer = diameter * 0.075
        let cap = diameter * 0.3

        ZStack {
            Circle()
                .fill(Theme.Hardware.dialWell)
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [Color.black.opacity(0.9), Color.white.opacity(0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                )
                .frame(width: diameter + 5, height: diameter + 5)

            ZStack {
                Circle().fill(Theme.Hardware.dialKnurl)
                KnurlTeeth(teeth: Int(diameter * 1.1), depth: knurl)
                    .fill(Color.white.opacity(0.11))
                Circle()
                    .fill(
                        AngularGradient(
                            colors: [
                                Theme.Hardware.dialFaceShade, Theme.Hardware.dialFaceLit,
                                Theme.Hardware.dialFaceShade, Theme.Hardware.dialFaceLit,
                                Theme.Hardware.dialFaceShade
                            ],
                            center: .center,
                            angle: .degrees(-35)
                        )
                    )
                    .overlay(
                        Circle().fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.05), Color.black.opacity(0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    )
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 0.5))
                    .padding(knurl)
            }
            .frame(width: diameter, height: diameter)
            .compositingGroup()
            .shadow(color: .black.opacity(0.6), radius: diameter * 0.04, x: diameter * 0.015, y: diameter * 0.03)

            PointerTriangle()
                .fill(Theme.Hardware.badge)
                .frame(width: pointer, height: pointer * 0.87)
                .offset(y: -(radius - knurl - pointer * 0.9))
                .rotationEffect(.degrees(Double(snapshot.dialPosition) * 22.5))
                .accessibilityHidden(true)

            ActionLink(actions: actions, destination: actions.toggle) {
                SilverCap(diameter: cap)
                    .contentShape(Circle())
            }
            .accessibilityLabel(snapshot.isOn ? "Pause" : "Play")
        }
        .frame(width: diameter + 5, height: diameter + 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mixtape dial")
        .accessibilityValue(snapshot.dialedMixtape.displayName)
    }
}

/// Fine radial teeth around a circle's perimeter, as one path.
private struct KnurlTeeth: Shape {
    let teeth: Int
    let depth: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer - depth
        let pitch = 2 * Double.pi / Double(max(teeth, 1))
        func point(_ r: CGFloat, _ a: Double) -> CGPoint {
            CGPoint(x: center.x + r * CGFloat(cos(a)), y: center.y + r * CGFloat(sin(a)))
        }
        var path = Path()
        for i in 0..<teeth {
            let a = Double(i) * pitch
            let b = a + pitch * 0.45
            path.move(to: point(inner, a))
            path.addLine(to: point(outer, a))
            path.addLine(to: point(outer, b))
            path.addLine(to: point(inner, b))
            path.closeSubpath()
        }
        return path
    }
}

private struct PointerTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Machined brushed-silver cap with a chamfered edge.
private struct SilverCap: View {
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Theme.Hardware.capTop, Theme.Hardware.capBottom], startPoint: .top, endPoint: .bottom))
            .overlay(
                Circle().strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.9), Color.black.opacity(0.25)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: max(0.75, diameter * 0.035)
                )
            )
            .overlay(
                Circle().fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.25), Color.clear, Color.white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .padding(diameter * 0.08)
            )
            .frame(width: diameter, height: diameter)
            .shadow(color: .black.opacity(0.55), radius: diameter * 0.08, x: diameter * 0.02, y: diameter * 0.07)
    }
}

// MARK: - Shared sliding now-playing ticker

private enum TickerSlotStyle {
    case mediumCompact
    case mediumWithMixtape
    case largeDeck

    var cornerRadius: CGFloat { self == .largeDeck ? 10 : 14 }
    var indicatorHeight: CGFloat {
        switch self {
        case .mediumCompact: return 18
        case .mediumWithMixtape: return 10.5
        case .largeDeck: return 13
        }
    }
    var titleFontSize: CGFloat {
        switch self {
        case .mediumCompact: return 9.5
        case .mediumWithMixtape: return 8.5
        case .largeDeck: return 10
        }
    }
    var titleColor: Color {
        self == .mediumWithMixtape ? Theme.ink.opacity(0.76) : Theme.ink
    }
    var fallbackColor: Color {
        self == .mediumWithMixtape ? Theme.muted.opacity(0.75) : Theme.muted
    }
    var ledSize: CGFloat { self == .largeDeck ? 4.5 : 4 }
    var lineLimit: Int { self == .mediumCompact ? 2 : 1 }
    var slotHeight: CGFloat {
        switch self {
        case .mediumCompact: return 36
        case .mediumWithMixtape: return 15
        case .largeDeck: return 26
        }
    }
    var showsEndTime: Bool { self == .largeDeck }
}

/// One shared recessed now-playing readout that rotates between NTS 1 and NTS 2
/// on the WidgetKit timeline. Slides vertically by default and switches to an
/// opacity cross-fade when Reduce Motion is enabled. On medium, displays a
/// compact active mixtape header inside the same recessed window while a
/// mixtape is playing or connecting.
private struct NowPlayingTickerSlot: View {
    @Environment(\.accessibilityReduceMotion) private var environmentReduceMotion

    let snapshot: TunerSnapshot
    let actions: TunerActions
    let channel: LiveTickerChannel
    let style: TickerSlotStyle
    let transitionPreview: TickerTransitionPreview?

    var body: some View {
        let activeChannel = transitionPreview?.to ?? channel
        let activeItem = snapshot.tickerItem(for: activeChannel)
        let reduceMotion = transitionPreview?.reduceMotion ?? environmentReduceMotion

        if style == .mediumCompact, let mixtape = snapshot.activeMixtape {
            VStack(spacing: 4) {
                ActionLink(actions: actions, destination: actions.play(mixtape)) {
                    HStack(spacing: 5.5) {
                        StationIcon(station: mixtape)
                            .frame(width: 11, height: 11)
                            .foregroundStyle(Color.white)
                            .shadow(color: .white.opacity(0.5), radius: 1.5)

                        Text(mixtape.displayName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        StatusLED(isOn: true, fault: false, size: 4)
                    }
                    .frame(height: 15)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(mixtape.displayName)
                .accessibilityValue(snapshot.isConnecting ? "Connecting" : "Playing")

                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 0.5)

                ActionLink(actions: actions, destination: actions.play(activeItem.station)) {
                    HStack(spacing: 5) {
                        tickerContent(
                            activeItem: activeItem,
                            reduceMotion: reduceMotion,
                            rowStyle: .mediumWithMixtape
                        )
                        TickerPageIndicator(activeChannel: activeItem.channel, compact: true)
                            .frame(width: 5.5)
                    }
                    .frame(height: TickerSlotStyle.mediumWithMixtape.slotHeight)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("\(activeItem.station.displayName), \(activeItem.accessibleTitle)")
                .accessibilityValue("")
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(recessedShell)
        } else {
            ActionLink(actions: actions, destination: actions.play(activeItem.station)) {
                HStack(spacing: 6) {
                    tickerContent(
                        activeItem: activeItem,
                        reduceMotion: reduceMotion,
                        rowStyle: style
                    )

                    StatusLED(isOn: activeItem.isActive, fault: activeItem.isFault, size: style.ledSize)

                    TickerPageIndicator(activeChannel: activeItem.channel, compact: false)
                }
                .padding(.horizontal, style == .largeDeck ? 10 : 9)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, maxHeight: style == .largeDeck ? 34 : .infinity, alignment: .leading)
                .background(recessedShell)
                .contentShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
            }
            .accessibilityLabel("\(activeItem.station.displayName), \(activeItem.accessibleTitle)")
            .accessibilityValue(activeItem.isActive ? "Playing" : "")
        }
    }

    @ViewBuilder
    private func tickerContent(
        activeItem: NowPlayingTickerItem,
        reduceMotion: Bool,
        rowStyle: TickerSlotStyle
    ) -> some View {
        ZStack(alignment: .leading) {
            if let preview = transitionPreview {
                let outgoing = snapshot.tickerItem(for: preview.from)
                let incoming = snapshot.tickerItem(for: preview.to)
                let p = min(1, max(0, preview.progress))

                if preview.reduceMotion {
                    TickerRowContent(item: outgoing, style: rowStyle)
                        .opacity(1 - p)
                    TickerRowContent(item: incoming, style: rowStyle)
                        .opacity(p)
                } else {
                    TickerRowContent(item: outgoing, style: rowStyle)
                        .offset(y: -p * rowStyle.slotHeight)
                        .opacity(1 - p * 0.85)
                    TickerRowContent(item: incoming, style: rowStyle)
                        .offset(y: (1 - p) * rowStyle.slotHeight)
                        .opacity(0.15 + p * 0.85)
                }
            } else {
                TickerRowContent(item: activeItem, style: rowStyle)
                    .id(activeItem.channel)
                    .transition(reduceMotion ? .opacity : .push(from: .bottom))
            }
        }
        .frame(maxWidth: .infinity, minHeight: rowStyle.slotHeight, maxHeight: rowStyle.slotHeight, alignment: .leading)
        .clipped()
        .animation(
            reduceMotion ? .easeInOut(duration: 0.25) : .easeInOut(duration: 0.38),
            value: activeItem.channel
        )
    }

    private var recessedShell: some View {
        RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
            .fill(Color.black.opacity(0.26))
            .overlay(
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.black.opacity(0.65), Color.white.opacity(0.07)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            )
    }
}

private struct TickerRowContent: View {
    let item: NowPlayingTickerItem
    let style: TickerSlotStyle

    var body: some View {
        HStack(alignment: .center, spacing: style == .mediumWithMixtape ? 5.5 : 7) {
            Capsule()
                .fill(item.channel.cueColor)
                .frame(width: 2.5, height: style.indicatorHeight)
                .accessibilityHidden(true)

            Text(item.title)
                .font(.system(size: style.titleFontSize, weight: .medium))
                .foregroundStyle(item.isFallbackTitle ? style.fallbackColor : style.titleColor)
                .lineLimit(style.lineLimit)
                .lineSpacing(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            if style.showsEndTime, let endTime = item.endTimeText {
                Text(endTime)
                    .font(.system(size: 8.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
                    .fixedSize()
            }
        }
    }
}

/// Two-step vertical indicator distinguishing NTS 1 (top, red) and NTS 2
/// (bottom, bone) by position and button color without numeric badges.
private struct TickerPageIndicator: View {
    let activeChannel: LiveTickerChannel
    var compact: Bool = false

    var body: some View {
        VStack(spacing: compact ? 2 : 3) {
            ForEach(LiveTickerChannel.allCases, id: \.rawValue) { channel in
                let selected = channel == activeChannel
                Capsule()
                    .fill(selected ? channel.cueColor : Theme.muted.opacity(0.28))
                    .frame(
                        width: 2.5,
                        height: selected ? (compact ? 6.5 : 7.5) : (compact ? 3 : 3.5)
                    )
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Readout deck (systemLarge)

private struct ReadoutDeck: View {
    let snapshot: TunerSnapshot
    let actions: TunerActions
    let tickerChannel: LiveTickerChannel
    let transitionPreview: TickerTransitionPreview?

    private var station: Station? { snapshot.current }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            nowPlayingHeader
            Spacer(minLength: 0)
            NowPlayingTickerSlot(
                snapshot: snapshot,
                actions: actions,
                channel: tickerChannel,
                style: .largeDeck,
                transitionPreview: transitionPreview
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var nowPlayingHeader: some View {
        let block = VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                StatusLED(isOn: snapshot.isOn && station != nil, fault: snapshot.failed, size: 5)
                if let station, !station.isLive {
                    let lit = snapshot.mixtapeIsOn && !snapshot.failed
                    StationIcon(station: station)
                        .frame(width: 11.5, height: 11.5)
                        .foregroundStyle(Color.white.opacity(lit ? 1 : Theme.Hardware.silkscreenIdle))
                        .shadow(color: .white.opacity(lit ? 0.45 : 0), radius: 1.5)
                }
                Text(station?.displayName ?? "NTS Radio")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(stateLabel)
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(snapshot.failed ? Theme.Hardware.ledFault : Theme.muted)
            }
            Text(detail)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .monospacedDigit()
        }

        // A failed source retries from the readout; otherwise it's display only.
        if snapshot.failed, let station {
            ActionLink(actions: actions, destination: actions.play(station)) { block }
        } else {
            block
        }
    }

    private var stateLabel: String {
        if snapshot.failed { return "NO SIGNAL" }
        if snapshot.isConnecting { return "CONNECTING" }
        if snapshot.isPlaying { return station?.isLive == true ? "LIVE" : "PLAYING" }
        return station == nil ? "STANDBY" : "PAUSED"
    }

    private var detail: String {
        if snapshot.failed { return "Couldn’t connect — tap to try again." }
        guard let station else { return "Pick a live channel or a mixtape on the dial." }
        guard station.isLive else { return station.blurb }
        let info = snapshot.info(for: station)
        var parts: [String] = []
        if let location = info.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
            parts.append(location)
        }
        if let end = info.end {
            parts.append("until \(end.formatted(date: .omitted, time: .shortened))")
        }
        if parts.isEmpty {
            return snapshot.isOn ? "On air" : "Paused"
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Station icon

/// Mixtapes render their bundled monochrome glyph template-tinted by the
/// caller's foreground style; live channels draw a minimal color-matched dot
/// rather than decorative numeric badges.
struct StationIcon: View {
    let station: Station

    var body: some View {
        if station.isLive {
            Circle()
                .fill(station == .nts1 ? Theme.Hardware.redBowlBottom : Theme.Hardware.boneRim)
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

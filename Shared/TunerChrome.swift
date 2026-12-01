import SwiftUI
import WidgetKit
import AppKit
import CoreText

// Hardware-style NTS Radio faceplate widget: channel 1 & 2 concave buttons,
// the 16-mixtape knurled jog-wheel, a bottom-right AirPlay output picker, and
// a recessed readout with two permanent live rows (NTS 1 red above, NTS 2
// bone below) whatever is playing. Text wider than its lane loops right
// to left, stepped by pre-computed WidgetKit timeline entries (no timers or
// infinite animations). Every control is a `Link` to an ntsradio:// URL
// handled by the host app — see Shared/WidgetAction.swift. Runtime glyphs
// come from the asset catalog; only offscreen previews load PNGs.

// MARK: - Snapshot & live lanes

/// One permanent row of the readout: NTS 1 on top, NTS 2 below, independent
/// of which stream (live channel or mixtape) is playing.
enum LiveLane: Int, CaseIterable, Sendable {
    case nts1 = 0
    case nts2 = 1

    var station: Station {
        switch self {
        case .nts1: return .nts1
        case .nts2: return .nts2
        }
    }

    /// Matches the channel's concave button: red for NTS 1, bone for NTS 2.
    var cueColor: Color {
        switch self {
        case .nts1: return Theme.Hardware.redBowlBottom
        case .nts2: return Theme.Hardware.boneRim
        }
    }
}

/// What one lane shows: the channel's current show, or a muted fallback when
/// its title is missing. Never a mixtape name.
struct LiveLaneItem: Equatable, Sendable {
    static let fallbackTitle = "Live radio"

    let lane: LiveLane
    let title: String
    /// Additional readout text, e.g. "London · until 13:00".
    let detail: String?
    let isActive: Bool
    let isFault: Bool
    let isFallbackTitle: Bool

    var station: Station { lane.station }
    var mediumDetailSuffix: String? { detail.map { " · \($0)" } }
    var mediumLine: String { mediumDetailSuffix.map { title + $0 } ?? title }

    static func make(for lane: LiveLane, snapshot: TunerSnapshot) -> LiveLaneItem {
        let station = lane.station
        let info = snapshot.info(for: station)
        let title = info.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isFault = snapshot.failed && snapshot.current == station

        var parts: [String] = []
        if let location = info.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
            parts.append(location)
        }
        if let end = info.end {
            parts.append("until \(end.formatted(date: .omitted, time: .shortened))")
        }
        let detail = isFault ? "No signal — tap to retry" : (parts.isEmpty ? nil : parts.joined(separator: " · "))

        return LiveLaneItem(
            lane: lane,
            title: title.isEmpty ? fallbackTitle : title,
            detail: detail,
            isActive: snapshot.isActive(station),
            isFault: isFault,
            isFallbackTitle: title.isEmpty
        )
    }
}

struct TunerSnapshot: Equatable {
    var current: Station?
    var isPlaying: Bool
    var isConnecting: Bool
    var failed: Bool
    var dialedMixtape: Station
    var dialStepOffset: Int
    var lastDialTurnSteps: Int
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
            isPlaying: state.isPlaying && !state.isConnecting,
            isConnecting: state.isConnecting,
            failed: state.statusText == "Unavailable" || !(state.lastError ?? "").isEmpty,
            dialedMixtape: state.dialedMixtape.isLive ? .poolside : state.dialedMixtape,
            dialStepOffset: state.dialStepOffset,
            lastDialTurnSteps: state.lastDialTurnSteps,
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

    /// The dialed mixtape's glyph glows only while it is playing or
    /// connecting, so it goes dark together with the mixtape LED on pause.
    func mixtapeGlows(_ station: Station) -> Bool {
        station == dialedMixtape && isActive(station) && !failed
    }

    /// Index on the dial ring; the pointer sits at `dialPosition * 22.5°`.
    var dialPosition: Int { dialedMixtape.dialPosition }

    func info(for station: Station) -> ChannelInfo {
        switch station {
        case .nts1: return nts1
        case .nts2: return nts2
        default: return ChannelInfo()
        }
    }

    func laneItem(for lane: LiveLane) -> LiveLaneItem {
        LiveLaneItem.make(for: lane, snapshot: self)
    }
}

/// Loads and caches mixtape glyphs for the offscreen preview renderer.
enum TunerArtwork {
    /// Set by the preview renderer, which has no compiled asset catalog.
    static var directory: URL?
    private static let cache = NSCache<NSString, NSImage>()

    static func image(named name: String) -> NSImage? {
        guard let directory else { return nil }
        let url = directory.appendingPathComponent("\(name).png")
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

enum TunerFont {
    static let postScriptName = "DepartureMono-Regular"
    /// Set by the preview renderer, which runs outside an app bundle.
    static var directory: URL?

    static var isLoaded: Bool { NSFont(name: postScriptName, size: 11) != nil }

    @discardableResult
    static func ensureRegistered() -> Bool {
        if isLoaded { return true }

        let candidates = [
            directory?.appendingPathComponent("\(postScriptName).otf"),
            Bundle.main.url(forResource: postScriptName, withExtension: "otf", subdirectory: "Fonts"),
            Bundle.main.url(forResource: postScriptName, withExtension: "otf"),
        ]
        for url in candidates.compactMap({ $0 }) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            if isLoaded { return true }
        }
        return false
    }

    static func font(size: CGFloat) -> Font {
        precondition(ensureRegistered(), "Missing bundled font: \(postScriptName)")
        return .custom(postScriptName, fixedSize: size)
    }

    static func nsFont(size: CGFloat) -> NSFont {
        guard ensureRegistered(), let font = NSFont(name: postScriptName, size: size) else {
            preconditionFailure("Missing bundled font: \(postScriptName)")
        }
        return font
    }
}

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

struct TunerWidgetView: View {
    let snapshot: TunerSnapshot
    let family: WidgetFamily
    var actions: TunerActions = .widget
    /// Marquee step from the timeline entry, or a pinned progress for
    /// offscreen renders.
    var marquee = MarqueePosition()
    /// True inside WidgetKit so the outer metallic rim follows the system's
    /// `ContainerRelativeShape`. False in offscreen previews, which use the
    /// matching continuous `widgetCornerRadius`.
    var usesContainerShape: Bool = true

    var body: some View {
        GeometryReader { geo in
            let layout = FaceplateLayout(widgetSize: geo.size, family: family)
            let readout = ReadoutLayout(widgetSize: geo.size, family: family)
            ZStack(alignment: .topLeading) {
                if family == .systemLarge {
                    VStack(spacing: 0) {
                        HardwareFaceplate(snapshot: snapshot, actions: actions, layout: layout)
                        Seam(axis: .horizontal)
                        Plate()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    HardwareFaceplate(snapshot: snapshot, actions: actions, layout: layout)
                }

                LiveReadout(snapshot: snapshot, actions: actions, layout: readout, marquee: marquee)
                    .position(x: readout.boxFrame.midX, y: readout.boxFrame.midY)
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
    static let widgetCornerRadius: CGFloat = 28
    /// A vertical or horizontal `Seam`: 1 pt groove + 0.5 pt lip.
    static let seamWidth: CGFloat = 1.5
    static let mixtapeStep = 360.0 / 16
    /// Minimum gap between neighbouring mixtape tap targets.
    static let mixtapeKeyGap: CGFloat = 0.5
    /// Inset from an outer rounded corner to keep LEDs and the AirPlay control
    /// optically centered inside the outer bevel.
    static let cornerInset: CGFloat = 21
    /// Square tap target for the AirPlay route picker button.
    static let airplayButtonSide: CGFloat = 24
    let size: CGSize
    let family: WidgetFamily

    init(size: CGSize, family: WidgetFamily = .systemMedium) {
        self.size = size
        self.family = family
    }

    /// Large: the top 70% is the hardware faceplate,
    /// leaving a roomy two-lane readout deck underneath.
    init(widgetSize: CGSize, family: WidgetFamily) {
        if family == .systemLarge {
            self.init(
                size: CGSize(width: widgetSize.width, height: (widgetSize.height * 0.70).rounded()),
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
    var mediumButtonsHeight: CGFloat { moduleHeight }
    var mediumReadoutHeight: CGFloat { moduleHeight }

    var channelModule: ChannelModuleLayout {
        let compact = family == .systemMedium
        let cell = CGSize(
            width: compact ? mediumChannelWidth : leftWidth,
            height: moduleHeight
        )
        return ChannelModuleLayout(size: cell, compact: compact)
    }

    /// Medium only: the left-column plate under the channel buttons that
    /// holds the readout box (`ReadoutLayout`).
    var mediumReadoutFrame: CGRect {
        CGRect(x: 0, y: mediumButtonsHeight + Self.seamWidth, width: leftWidth, height: mediumReadoutHeight)
    }

    var dialFrame: CGRect {
        CGRect(x: leftWidth + Self.seamWidth, y: 0, width: plateWidth - leftWidth - Self.seamWidth, height: size.height)
    }

    // Icon & control sizing

    var airplayWellSize: CGFloat { family == .systemLarge ? 23 : 21 }
    var airplayIconSize: CGFloat { family == .systemLarge ? 11.5 : 10.5 }

    // Dial unit (dial-local)

    var dialSide: CGFloat {
        // Leave room for the corner controls when the medium dial plate narrows.
        let cornerClearance: CGFloat = family == .systemMedium ? 25 : 0
        return min(dialFrame.width - cornerClearance, dialFrame.height)
    }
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
        CGPoint(x: dialFrame.width / 2, y: dialFrame.height / 2)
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

/// Cell-local coordinates shared by the two channel modules.
struct ChannelModuleLayout {
    let size: CGSize
    let compact: Bool

    var buttonCenter: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
    var buttonDiameter: CGFloat {
        let verticalPadding: CGFloat = compact ? 26 : 32
        return min(size.width * (compact ? 0.65 : 0.66), max(28, size.height - verticalPadding))
    }

    var ledSize: CGFloat { compact ? 5 : 5.5 }
    var ledCenter: CGPoint {
        let ledInset: CGFloat = compact ? 11 : 13
        return CGPoint(x: size.width - ledInset, y: ledInset)
    }
}

// MARK: - Readout geometry & marquee

/// The recessed readout box and its two lanes, shared by the views, the
/// timeline provider (to decide whether any text has to slide), and tests.
struct ReadoutLayout: Equatable {
    static let cueSpacing: CGFloat = 6.5
    static let dividerHeight: CGFloat = 0.5

    let family: WidgetFamily
    /// Widget-space frame of the recessed box.
    let boxFrame: CGRect
    let cornerRadius: CGFloat

    /// Medium: the box sits under the channel buttons in the left column.
    /// Large: it fills the deck under the faceplate, inset 12 pt.
    init(widgetSize: CGSize, family: WidgetFamily) {
        self.family = family
        let faceplate = FaceplateLayout(widgetSize: widgetSize, family: family)
        let inset: CGFloat = family == .systemLarge ? 12 : 8
        cornerRadius = FaceplateLayout.widgetCornerRadius - inset
        if family == .systemLarge {
            let top = faceplate.size.height + FaceplateLayout.seamWidth
            let deck = CGRect(x: 0, y: top, width: widgetSize.width, height: max(0, widgetSize.height - top))
            boxFrame = deck.insetBy(dx: inset, dy: inset)
        } else {
            boxFrame = faceplate.mediumReadoutFrame.insetBy(dx: inset, dy: inset)
        }
    }

    var rowInset: CGFloat { family == .systemLarge ? 12 : 10 }
    var cueDiameter: CGFloat { family == .systemLarge ? 6.5 : 5.5 }
    var rowHeight: CGFloat { max(0, (boxFrame.height - Self.dividerHeight) / 2) }
    var titleFontSize: CGFloat { family == .systemLarge ? 11 : 9.5 }
    var detailFontSize: CGFloat { family == .systemLarge ? 9 : 8 }
    var titleFont: Font { TunerFont.font(size: titleFontSize) }
    var detailFont: Font { TunerFont.font(size: detailFontSize) }

    /// Visible width a line gets before it has to slide.
    var laneWidth: CGFloat {
        max(0, boxFrame.width - 2 * rowInset - cueDiameter - Self.cueSpacing)
    }

    /// CoreText advance width of the line in the lane font, rounded up to a
    /// whole point so marquee loops land on identical pixel positions.
    func textWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        let font = TunerFont.nsFont(size: fontSize)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
    }

    func titleWidth(_ title: String) -> CGFloat { textWidth(title, fontSize: titleFontSize) }

    func overflows(_ text: String, fontSize: CGFloat) -> Bool { textWidth(text, fontSize: fontSize) > laneWidth }

    func overflows(_ title: String) -> Bool { overflows(title, fontSize: titleFontSize) }
}

/// Timeline entries advance `step` within a wall-clock epoch. Offscreen renders can
/// pin `progress` (0...1 of one loop).
struct MarqueePosition: Equatable, Sendable {
    var step: Int = 0
    var burstID: Int = 0
    var progress: Double? = nil
    var reduceMotion: Bool? = nil
}

/// Right-to-left marquee for text wider than its lane. The track repeats
/// the text and separator in equal-width slots for a seamless wrap.
enum LiveMarquee {
    static let separator = " \u{2022} "
    /// Seconds between timeline entries and the per-step linear animation
    /// (WidgetKit caps widget animations at 2 s).
    static let stepInterval: TimeInterval = 2
    /// Target points per step, adjusted to end the epoch on a whole cycle.
    static let stepDistance: CGFloat = 24

    enum Presentation: Equatable {
        /// Fits, or Reduce Motion is on: drawn once, still, tail-truncated.
        case stationary(text: String)
        case scrolling(text: String, offset: CGFloat, firstVisibleCopy: Int, cycleLength: CGFloat)
    }

    static func presentation(
        text: String,
        fontSize: CGFloat,
        layout: ReadoutLayout,
        position: MarqueePosition,
        reduceMotion: Bool
    ) -> Presentation {
        guard !reduceMotion, layout.overflows(text, fontSize: fontSize) else { return .stationary(text: text) }

        let track = text + separator
        let cycle = layout.textWidth(track, fontSize: fontSize)
        let maxStep = LiveMarqueeSchedule.maxScrollingSteps
        let loops = max(1, Int((CGFloat(maxStep) * stepDistance / cycle).rounded()))
        let startCopy: Int
        let travel: CGFloat
        if let progress = position.progress {
            startCopy = 0
            travel = CGFloat(min(1, max(0, progress))) * cycle
        } else {
            let step = min(maxStep, max(0, position.step))
            startCopy = position.burstID * loops
            travel = CGFloat(step) / CGFloat(maxStep) * CGFloat(loops) * cycle
        }
        let passedCopies = Int(travel / cycle)
        return .scrolling(
            text: track,
            offset: travel - CGFloat(passedCopies) * cycle,
            firstVisibleCopy: startCopy + passedCopies,
            cycleLength: cycle
        )
    }
}

/// Short slices of one global 2 s step grid, including across timeline reloads.
struct LiveMarqueeSchedule {
    static let refreshWindow: TimeInterval = 15 * 60
    static let maxScrollingSteps = 16
    /// Cover a minute of steady playback without changing the 32 s phase grid.
    static let steadyStepCount = 30

    struct Step: Equatable, Sendable {
        let date: Date
        let position: MarqueePosition
    }

    let steps: [Step]
    let nextRefresh: Date

    static func needsMotion(state: SharedPlayerState, widgetSize: CGSize, family: WidgetFamily) -> Bool {
        let snapshot = TunerSnapshot.from(state)
        let layout = ReadoutLayout(widgetSize: widgetSize, family: family)
        return LiveLane.allCases.contains { lane in
            let item = snapshot.laneItem(for: lane)
            guard family == .systemLarge else { return layout.overflows(item.mediumLine) }
            return layout.overflows(item.title)
                || (item.detail.map { layout.overflows($0, fontSize: layout.detailFontSize) } ?? false)
        }
    }

    init(startingAt start: Date, needsMotion: Bool, interactive: Bool = false) {
        guard needsMotion else {
            steps = [Step(date: start, position: MarqueePosition())]
            nextRefresh = start.addingTimeInterval(Self.refreshWindow)
            return
        }

        let interval = LiveMarquee.stepInterval
        let firstTick = Int(floor(start.timeIntervalSinceReferenceDate / interval))
        let lastTick = firstTick + (interactive ? 2 : Self.steadyStepCount)
        steps = (firstTick...lastTick).map { tick in
            let step = (tick % Self.maxScrollingSteps + Self.maxScrollingSteps) % Self.maxScrollingSteps
            return Step(
                date: Date(timeIntervalSinceReferenceDate: Double(tick) * interval),
                position: MarqueePosition(step: step, burstID: (tick - step) / Self.maxScrollingSteps)
            )
        }
        nextRefresh = Date(timeIntervalSinceReferenceDate: Double(lastTick) * interval)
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

    var body: some View {
        let size = layout.size
        let channel = layout.channelModule
        HStack(spacing: 0) {
            if layout.family == .systemLarge {
                VStack(spacing: 0) {
                    ChannelModule(
                        station: .nts1,
                        snapshot: snapshot,
                        actions: actions,
                        layout: channel
                    )
                    Seam(axis: .horizontal)
                    ChannelModule(
                        station: .nts2,
                        snapshot: snapshot,
                        actions: actions,
                        layout: channel
                    )
                }
                .frame(width: layout.leftWidth)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ChannelModule(
                            station: .nts1,
                            snapshot: snapshot,
                            actions: actions,
                            layout: channel
                        )
                        Seam(axis: .vertical)
                        ChannelModule(
                            station: .nts2,
                            snapshot: snapshot,
                            actions: actions,
                            layout: channel
                        )
                    }
                    .frame(height: layout.mediumButtonsHeight)

                    Seam(axis: .horizontal)

                    Plate()
                        .frame(height: layout.mediumReadoutHeight)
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
    let layout: ChannelModuleLayout

    private var isRed: Bool { station == .nts1 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Plate()

            StatusLED(
                isOn: snapshot.isActive(station),
                fault: snapshot.failed && snapshot.current == station,
                size: layout.ledSize
            )
            .position(layout.ledCenter)

            ActionLink(actions: actions, destination: actions.play(station)) {
                ConcaveButton(
                    rim: isRed ? Theme.Hardware.redRim : Theme.Hardware.boneRim,
                    bowlTop: isRed ? Theme.Hardware.redBowlTop : Theme.Hardware.boneBowlTop,
                    bowlBottom: isRed ? Theme.Hardware.redBowlBottom : Theme.Hardware.boneBowlBottom,
                    diameter: layout.buttonDiameter
                )
                .contentShape(Circle())
            }
            .accessibilityLabel("Play \(station.displayName)")
            .position(layout.buttonCenter)
        }
        .frame(width: layout.size.width, height: layout.size.height)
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
        .animation(.easeOut(duration: 0.16), value: isOn)
        .animation(.easeOut(duration: 0.16), value: fault)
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
                .animation(.easeOut(duration: 0.16), value: isDialed)
                .animation(.easeOut(duration: 0.16), value: glows)
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(station.displayName)
    }
}

enum DialMotion {
    static func duration(forSteps steps: Int) -> TimeInterval {
        0.29 + 0.075 * Double(min(7, max(1, steps) - 1))
    }

    static func clickOffsets(forSteps steps: Int) -> [TimeInterval] {
        guard steps > 0 else { return [] }
        guard steps > 1 else { return [0] }
        let duration = duration(forSteps: steps)
        return (0..<steps).map { step in
            let progress = Double(step) / Double(steps - 1)
            return duration * (1 - sqrt(1 - progress))
        }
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
        let angle = Angle.degrees(Double(snapshot.dialStepOffset) * 22.5)
        let turn = Animation.snappy(duration: DialMotion.duration(forSteps: snapshot.lastDialTurnSteps), extraBounce: 0.05)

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
                    .rotationEffect(angle)
                    .animation(turn, value: snapshot.dialStepOffset)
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
                .rotationEffect(angle)
                .animation(turn, value: snapshot.dialStepOffset)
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

// MARK: - Live readout (two permanent lanes)

/// The recessed readout box: NTS 1 on top, NTS 2 below, in every state.
private struct LiveReadout: View {
    let snapshot: TunerSnapshot
    let actions: TunerActions
    let layout: ReadoutLayout
    let marquee: MarqueePosition

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
        VStack(spacing: 0) {
            LiveLaneRow(item: snapshot.laneItem(for: .nts1), actions: actions, layout: layout, marquee: marquee)
                .frame(height: layout.rowHeight)
            Rectangle()
                .fill(Color.black.opacity(0.6))
                .frame(height: ReadoutLayout.dividerHeight)
            LiveLaneRow(item: snapshot.laneItem(for: .nts2), actions: actions, layout: layout, marquee: marquee)
                .frame(height: layout.rowHeight)
        }
        .frame(width: layout.boxFrame.width, height: layout.boxFrame.height)
        .background(Color.black.opacity(0.3))
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.black.opacity(0.7), Color.white.opacity(0.08)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
        )
    }
}

/// One lane with a circular channel cue beside its show title and detail.
/// Tapping the row plays that channel.
private struct LiveLaneRow: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    let item: LiveLaneItem
    let actions: TunerActions
    let layout: ReadoutLayout
    let marquee: MarqueePosition

    var body: some View {
        let cue = item.lane.cueColor
        let isLarge = layout.family == .systemLarge
        let reduceMotion = marquee.reduceMotion ?? systemReduceMotion

        ActionLink(actions: actions, destination: actions.play(item.station)) {
            HStack(spacing: ReadoutLayout.cueSpacing) {
                Circle()
                    .fill(cue)
                    .frame(width: layout.cueDiameter, height: layout.cueDiameter)
                    .shadow(color: cue.opacity(item.isActive ? 0.85 : 0), radius: item.isActive ? 2.5 : 0)

                Group {
                    if isLarge {
                        VStack(alignment: .leading, spacing: 2.5) {
                            MarqueeText(
                                text: item.title,
                                fontSize: layout.titleFontSize,
                                font: layout.titleFont,
                                color: titleColor,
                                layout: layout,
                                position: marquee,
                                reduceMotion: reduceMotion
                            )
                            if let detail = item.detail {
                                MarqueeText(
                                    text: detail,
                                    fontSize: layout.detailFontSize,
                                    font: layout.detailFont,
                                    color: detailColor,
                                    layout: layout,
                                    position: marquee,
                                    reduceMotion: reduceMotion
                                )
                            }
                        }
                    } else {
                        MarqueeText(
                            text: item.mediumLine,
                            fontSize: layout.titleFontSize,
                            font: layout.titleFont,
                            color: titleColor,
                            layout: layout,
                            position: marquee,
                            reduceMotion: reduceMotion,
                            mediumContent: mediumContent
                        )
                    }
                }
                .frame(width: layout.laneWidth, alignment: .leading)
            }
            .padding(.horizontal, layout.rowInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel([item.station.displayName, item.title, item.detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(item.isActive ? "Playing" : "")
    }

    private var titleColor: Color { item.isFallbackTitle ? Theme.muted : Theme.ink }
    private var detailColor: Color { item.isFault ? Theme.Hardware.ledFault : Theme.muted }

    private var mediumContent: Text {
        let title = Text(verbatim: item.title).foregroundColor(titleColor)
        guard let suffix = item.mediumDetailSuffix else { return title }
        return title + Text(verbatim: suffix).foregroundColor(detailColor)
    }
}

/// A readout line: still when it fits, otherwise a clipped track that
/// slides right to left one timeline step at a time.
private struct MarqueeText: View {
    let text: String
    let fontSize: CGFloat
    let font: Font
    let color: Color
    let layout: ReadoutLayout
    let position: MarqueePosition
    let reduceMotion: Bool
    var mediumContent: Text? = nil

    var body: some View {
        let presentation = LiveMarquee.presentation(
            text: text, fontSize: fontSize, layout: layout, position: position, reduceMotion: reduceMotion
        )
        switch presentation {
        case let .stationary(text):
            (mediumContent ?? Text(text))
                .font(font)
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.tail)
        case let .scrolling(text, offset, firstVisibleCopy, cycleLength):
            let copyText = mediumContent.map { $0 + Text(verbatim: LiveMarquee.separator).foregroundColor(Theme.muted) }
                ?? Text(text)
            // Visible copies keep their identity through a wrap. Buffer an extra
            // copy at each edge so only fully clipped copies enter or leave.
            ZStack(alignment: .leading) {
                ForEach((firstVisibleCopy - 1)...(firstVisibleCopy + 2), id: \.self) { copy in
                    let xOffset = CGFloat(copy - firstVisibleCopy) * cycleLength - offset
                    copyText
                        .font(font)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: cycleLength, alignment: .leading)
                        .offset(x: xOffset)
                        .animation(position.progress == nil ? .linear(duration: LiveMarquee.stepInterval) : nil, value: xOffset)
                        .transition(.identity)
                }
            }
            .fixedSize()
            .frame(width: layout.laneWidth, alignment: .leading)
            .clipped()
            .mask(edgeFade)
        }
    }

    private var edgeFade: some View {
        let fade = min(0.2, 5 / max(1, layout.laneWidth))
        return LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: fade),
                .init(color: .black, location: 1 - fade),
                .init(color: .clear, location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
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
        } else if TunerArtwork.directory != nil, let image = TunerArtwork.image(named: station.assetName) {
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

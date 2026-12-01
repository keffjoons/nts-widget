import SwiftUI
import WidgetKit
#if canImport(AppKit)
import AppKit
#endif

// The widget drawn as the Atonemo x NTS radio player faceplate
// (docs/reference/atonemo-nts-radio-player.png): two stacked channel modules
// with concave buttons on the left, the 16-mixtape knurled jog-wheel on the
// right, and an AirPlay output picker trigger in the bottom-right corner.
// Every control is a `Link` to an ntsradio:// URL handled by the host app —
// see Shared/WidgetAction.swift. Everything here is static drawing, because
// render paths that do work have previously frozen the widget host.
// Render-path I/O (see `TunerArtwork`) is local bundled artwork only (bundled
// PNG glyphs and named-image fallbacks; zero network I/O, timers, animations,
// or host IPC).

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

    /// Index on the Atonemo ring; the pointer sits at `dialPosition * 22.5°`.
    var dialPosition: Int { Station.atonemoDialOrder.firstIndex(of: dialedMixtape) ?? 0 }

    func info(for station: Station) -> ChannelInfo {
        switch station {
        case .nts1: return nts1
        case .nts2: return nts2
        default: return ChannelInfo()
        }
    }
}

/// Loads mixtape glyphs for the widget and the offscreen preview renderer.
/// Prefers a bundled PNG (MixtapeIcons/ in the extension) over the asset catalog,
/// because Image("name") can fail to resolve from Assets.car at widget runtime.
/// This is the only I/O on the render path: synchronous reads of the PNGs,
/// then `Bundle.image(forResource:)` / `NSImage(named:)` from local bundles —
/// local bundled artwork only (bundled PNG glyphs and named-image fallbacks; zero network I/O, timers, animations, or host IPC).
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
    /// True inside WidgetKit so the outer metallic rim follows the system's
    /// `ContainerRelativeShape`. False in offscreen previews, which use the
    /// matching continuous `widgetCornerRadius`.
    var usesContainerShape: Bool = true

    var body: some View {
        GeometryReader { geo in
            let layout = FaceplateLayout(widgetSize: geo.size, family: family)
            if family == .systemLarge {
                VStack(spacing: 0) {
                    HardwareFaceplate(snapshot: snapshot, actions: actions, layout: layout)
                    Seam(axis: .horizontal)
                    ReadoutDeck(snapshot: snapshot, actions: actions)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Plate())
                }
            } else {
                HardwareFaceplate(snapshot: snapshot, actions: actions, layout: layout)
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
    /// A vertical `Seam`: 1 pt groove + 0.5 pt lip.
    static let seamWidth: CGFloat = 1.5
    static let mixtapeStep = 360.0 / 16
    /// Minimum gap between neighbouring mixtape tap targets.
    static let mixtapeKeyGap: CGFloat = 0.5
    /// Inset from an outer rounded corner to keep badges, LEDs, and the AirPlay
    /// control optically centered inside the 22 pt continuous corner radius.
    static let cornerInset: CGFloat = 18
    /// Square tap target for the AirPlay route picker button.
    static let airplayButtonSide: CGFloat = 24

    let size: CGSize

    init(size: CGSize) {
        self.size = size
    }

    /// Large: the top ~62% is the hardware unit, the rest the readout deck.
    init(widgetSize: CGSize, family: WidgetFamily) {
        if family == .systemLarge {
            self.init(size: CGSize(width: widgetSize.width, height: (widgetSize.height * 0.616).rounded()))
        } else {
            self.init(size: widgetSize)
        }
    }

    // Plates

    var leftWidth: CGFloat { 100 }
    var plateWidth: CGFloat { size.width }
    var moduleHeight: CGFloat { (size.height - Self.seamWidth) / 2 }
    var dialFrame: CGRect {
        CGRect(x: leftWidth + Self.seamWidth, y: 0, width: plateWidth - leftWidth - Self.seamWidth, height: size.height)
    }

    // Dial unit (dial-local)

    var dialSide: CGFloat { min(dialFrame.width, dialFrame.height) }
    var dialScale: CGFloat { dialSide / 148 }
    var mixtapeIconSize: CGFloat { min(16, max(11, dialSide * 0.08)) }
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
    var ringRadius: CGFloat { dialSide / 2 - dialSide * 0.06 - mixtapeIconSize / 2 }
    var jogRadius: CGFloat { ringRadius - mixtapeIconSize / 2 - dialSide * 0.04 }
    var dialCenter: CGPoint { CGPoint(x: dialFrame.width / 2, y: dialFrame.height / 2) }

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
            return CGRect(x: dialFrame.minX + center.x - side / 2, y: dialFrame.minY + center.y - side / 2, width: side, height: side)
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

    var body: some View {
        let size = layout.size
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ChannelModule(station: .nts1, snapshot: snapshot, actions: actions)
                    .frame(height: layout.moduleHeight)
                Seam(axis: .horizontal)
                ChannelModule(station: .nts2, snapshot: snapshot, actions: actions)
                    .frame(height: layout.moduleHeight)
            }
            .frame(width: layout.leftWidth)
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

    private var isRed: Bool { station == .nts1 }

    var body: some View {
        GeometryReader { geo in
            let leftInset: CGFloat = 13
            let rightInset: CGFloat = 10
            let topInset: CGFloat = isRed ? 12 : 9
            let bottomInset: CGFloat = isRed ? 7 : 10
            let badge: CGFloat = geo.size.height > 90 ? 15 : 12
            let availableHeight = geo.size.height - topInset - badge - bottomInset
            let diameter = min(geo.size.width * 0.60, availableHeight - 2)
            ZStack(alignment: .topLeading) {
                Plate()

                StationIcon(station: station)
                    .foregroundStyle(Theme.Hardware.badge)
                    .frame(width: badge, height: badge)
                    .offset(x: leftInset, y: topInset)

                StatusLED(isOn: snapshot.isActive(station), fault: snapshot.failed && snapshot.current == station, size: badge * 0.38)
                    .position(x: geo.size.width - rightInset - badge * 0.25, y: topInset + badge / 2)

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
                .position(x: geo.size.width / 2, y: topInset + badge + availableHeight / 2)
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

            AtonemoBadge(height: min(13, 10.5 * scale))
                .offset(x: 10, y: 12)

            StatusLED(isOn: snapshot.mixtapeIsOn, fault: snapshot.failed && snapshot.current?.isLive == false, size: min(6, 4.6 * scale))
                .position(layout.mixtapeLEDCenter)

            AirPlayKey(actions: actions, side: FaceplateLayout.airplayButtonSide)
                .position(layout.airplayButtonCenter)

            JogWheel(snapshot: snapshot, actions: actions, radius: layout.jogRadius)
                .position(layout.dialCenter)

            ForEach(Array(Station.atonemoDialOrder.enumerated()), id: \.element) { position, station in
                MixtapeKey(station: station, snapshot: snapshot, actions: actions, iconSize: layout.mixtapeIconSize, side: layout.mixtapeKeySide)
                    .position(layout.mixtapeKeyCenter(at: position))
            }
        }
    }
}

/// Silkscreened AirPlay icon in the bottom-right corner of the dial plate;
/// tapping opens the host app's per-player AirPlay output picker.
private struct AirPlayKey: View {
    let actions: TunerActions
    let side: CGFloat

    var body: some View {
        ActionLink(actions: actions, destination: actions.airplay) {
            Image(systemName: "airplayaudio")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(Theme.Hardware.silkscreenIdle))
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Choose AirPlay output")
    }
}

/// "NTS | Atonemo™": an inverted NTS block with the letters cut out, then the
/// partner name, inside one hairline frame.
private struct AtonemoBadge: View {
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Theme.Hardware.badge)
                .overlay {
                    Text("NTS")
                        .font(.system(size: height * 0.66, weight: .heavy).width(.compressed))
                        .italic()
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .frame(width: height * 1.45)
            Text("Atonemo™")
                .font(.system(size: height * 0.56, weight: .medium))
                .tracking(-0.2)
                .foregroundStyle(Theme.Hardware.badge)
                .fixedSize()
                .padding(.horizontal, height * 0.26)
        }
        .frame(height: height)
        .overlay(Rectangle().strokeBorder(Theme.Hardware.badge, lineWidth: 0.75))
        .accessibilityLabel("NTS Atonemo")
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
            // Recessed well the wheel sits in.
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

            // Wheel body + fine-toothed knurl.
            ZStack {
                Circle().fill(Theme.Hardware.dialKnurl)
                KnurlTeeth(teeth: Int(diameter * 1.1), depth: knurl)
                    .fill(Color.white.opacity(0.11))
                // Machined face, turned on a lathe: a faint angular sheen.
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
                // Chamfer: lit on top, falling off underneath.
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
                // Brushed face: a soft diagonal sheen.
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

// MARK: - Readout deck (systemLarge)

private struct ReadoutDeck: View {
    let snapshot: TunerSnapshot
    let actions: TunerActions

    private var station: Station? { snapshot.current }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            nowPlaying
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                ShowRow(station: .nts1, snapshot: snapshot, actions: actions)
                Seam(axis: .horizontal).padding(.horizontal, 8)
                ShowRow(station: .nts2, snapshot: snapshot, actions: actions)
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(
                            LinearGradient(
                                colors: [Color.black.opacity(0.6), Color.white.opacity(0.06)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                    )
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var nowPlaying: some View {
        let block = VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                StatusLED(isOn: snapshot.isOn && station != nil, fault: snapshot.failed, size: 5)
                Text(station?.displayName ?? "NTS Radio")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(stateLabel)
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(snapshot.failed ? Theme.Hardware.ledFault : Theme.muted)
            }
            Text(detail)
                .font(.system(size: 11))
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
        guard let station else { return "Press 1 or 2, or pick a mixtape on the dial." }
        guard station.isLive else { return station.blurb }
        let info = snapshot.info(for: station)
        var parts = [info.title ?? "Live"]
        if let end = info.end {
            parts.append("until \(end.formatted(date: .omitted, time: .shortened))")
        }
        return parts.joined(separator: " · ")
    }
}

/// One live channel's current show; tapping plays that channel.
private struct ShowRow: View {
    let station: Station
    let snapshot: TunerSnapshot
    let actions: TunerActions

    var body: some View {
        let info = snapshot.info(for: station)
        ActionLink(actions: actions, destination: actions.play(station)) {
            HStack(spacing: 8) {
                StationIcon(station: station)
                    .foregroundStyle(Theme.Hardware.badge)
                    .frame(width: 12, height: 12)
                Text(info.title ?? station.displayName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if let end = info.end {
                    Text("–\(end.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 9))
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                        .fixedSize()
                }
                StatusLED(isOn: snapshot.isActive(station), fault: snapshot.failed && snapshot.current == station, size: 4)
            }
            .padding(.horizontal, 8)
            .frame(height: 23)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(station.displayName), \(info.title ?? "live")")
        .accessibilityValue(snapshot.isActive(station) ? "Playing" : "")
    }
}

// MARK: - Station icon

/// Live channels draw as a square badge with the number cut out; mixtapes use
/// the bundled glyph template-tinted by the caller's foreground style.
struct StationIcon: View {
    let station: Station

    var body: some View {
        if let channel = station.channel {
            GeometryReader { geometry in
                Rectangle()
                    .overlay {
                        Text(channel)
                            .font(.system(size: geometry.size.width * 0.78, weight: .bold))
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

import AppKit
import SwiftUI
import Foundation

// Preview renderer only. No audio, no WidgetKit, no opening of ntsradio:// URLs.
// Views are copied from NTSWidgetExtension/NTSWidget.swift, with Link replaced by
// a plain visual Key so ImageRenderer can run as a command-line tool.

enum Station: String, CaseIterable, Identifiable, Sendable {
    case nts1, nts2
    case poolside, slowFocus, lowKey, memoryLane, fourToTheFloor, islandTime, theTube, sheetMusic
    case feelings, expansions, rapHouse, labyrinth, sweat, otaku, thePit, fieldRecordings

    var id: String { rawValue }
    var isLive: Bool { self == .nts1 || self == .nts2 }
    static let mixtapes: [Station] = allCases.filter { !$0.isLive }

    var displayName: String {
        switch self {
        case .nts1: return "NTS 1"
        case .nts2: return "NTS 2"
        case .poolside: return "Poolside"
        case .slowFocus: return "Slow Focus"
        case .lowKey: return "Low Key"
        case .memoryLane: return "Memory Lane"
        case .fourToTheFloor: return "4 To The Floor"
        case .islandTime: return "Island Time"
        case .theTube: return "The Tube"
        case .sheetMusic: return "Sheet Music"
        case .feelings: return "Feelings"
        case .expansions: return "Expansions"
        case .rapHouse: return "Rap House"
        case .labyrinth: return "Labyrinth"
        case .sweat: return "Sweat"
        case .otaku: return "Otaku"
        case .thePit: return "The Pit"
        case .fieldRecordings: return "Field Recordings"
        }
    }

    var blurb: String {
        switch self {
        case .nts1, .nts2: return ""
        case .poolside: return "Balearic, boogie and sophisti-pop"
        case .slowFocus: return "Ambient, drone and ragas"
        case .lowKey: return "Lo-fi hip-hop and smooth R'n'B"
        case .memoryLane: return "Turn on, tune in, drop out"
        case .fourToTheFloor: return "House and techno, past to present"
        case .islandTime: return "Reggae, dub and plenty more"
        case .theTube: return "Post-punk, industrial, minimal wave"
        case .sheetMusic: return "Classical and contemporary composition"
        case .feelings: return "Sweet soul, gospel, boogie"
        case .expansions: return "Jazz and its many variations"
        case .rapHouse: return "808s and champagne"
        case .labyrinth: return "Enter the void"
        case .sweat: return "International party music"
        case .otaku: return "Video game and anime soundtracks"
        case .thePit: return "Songs of the ancient metal bards"
        case .fieldRecordings: return "Natural ambience from around the world"
        }
    }

    func steppedMixtape(_ direction: Int) -> Station {
        let list = Station.mixtapes
        guard let i = list.firstIndex(of: self) else { return direction >= 0 ? list[0] : list[list.count - 1] }
        return list[(i + direction + list.count) % list.count]
    }
}

struct SharedPlayerState {
    var currentStation: Station?
    var isPlaying: Bool
    var statusText: String
    var lastError: String?
    var nts1NowTitle: String? = nil
    var nts2NowTitle: String? = nil

    func nowTitle(for station: Station) -> String? {
        switch station {
        case .nts1: return nts1NowTitle
        case .nts2: return nts2NowTitle
        default: return nil
        }
    }
}

private enum Rams {
    static let ink = Color(red: 0x1D/255, green: 0x1D/255, blue: 0x1D/255)
    static let ground = Color(red: 0xEE/255, green: 0xEE/255, blue: 0xEE/255)
    static let paper = Color.white
    static let line = Color(red: 0xDD/255, green: 0xDD/255, blue: 0xDD/255)
    static let muted = Color(red: 0xA1/255, green: 0xA1/255, blue: 0xA1/255)
    static let faint = Color(red: 0xC8/255, green: 0xC8/255, blue: 0xC8/255)
    static let red = Color(red: 0xE0/255, green: 0x33/255, blue: 0x0C/255)
}

enum PreviewFamily { case medium, large }

struct NTSWidgetEntryView: View {
    let state: SharedPlayerState
    let family: PreviewFamily

    var body: some View {
        let status = WidgetStatus(state: state)
        VStack(alignment: .leading, spacing: 0) {
            Header(status: status)
            NowPlaying(status: status)
                .padding(.top, 6)
            ControlRow(status: status)
                .padding(.top, 10)
            if family == .large {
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
        .background(Rams.ground)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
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

private struct Key<Content: View>: View {
    let active: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Rams.paper))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(active ? Rams.ink.opacity(0.35) : Rams.line, lineWidth: active ? 1 : 0.5))
            .shadow(color: .black.opacity(active ? 0.10 : 0.04), radius: active ? 2.5 : 1, y: active ? 2 : 1)
    }
}

private struct ControlRow: View {
    let status: WidgetStatus

    var body: some View {
        HStack(spacing: 8) {
            Key(active: status.isActive(.nts1)) {
                ChannelKey(number: "1", badge: Rams.red)
            }
            Key(active: status.isActive(.nts2)) {
                ChannelKey(number: "2", badge: Rams.ink)
            }
            Key(active: false) {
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

private struct MixtapeStepper: View {
    let status: WidgetStatus

    var body: some View {
        let current = status.station.isLive ? nil : status.station
        HStack(spacing: 8) {
            Key(active: false) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).foregroundStyle(Rams.ink)
            }
            .frame(width: 40)
            Key(active: current != nil && status.isActive(current!)) {
                HStack(spacing: 6) {
                    Circle().fill(current != nil && status.isLit ? Rams.red : Rams.faint).frame(width: 5, height: 5)
                    Text(current?.displayName.uppercased() ?? "MIXTAPES")
                        .font(.system(size: 10, weight: .semibold)).tracking(1.0)
                        .foregroundStyle(Rams.ink)
                        .lineLimit(1)
                }
            }
            Key(active: false) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Rams.ink)
            }
            .frame(width: 40)
        }
        .frame(height: 30)
    }
}

private struct MixtapeGrid: View {
    let status: WidgetStatus
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Station.mixtapes) { tape in
                let active = status.isActive(tape)
                Key(active: active) {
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

struct PreviewCard: View {
    let family: PreviewFamily
    let state: SharedPlayerState
    let size: CGSize

    var body: some View {
        NTSWidgetEntryView(state: state, family: family)
            .frame(width: size.width, height: size.height)
            // macOS desktop widgets sit on a slightly darker desk than the widget itself.
            .background(Color(red: 0.82, green: 0.82, blue: 0.82))
    }
}

@MainActor
func writePNG(view: some View, path: String, scale: CGFloat) {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    renderer.proposedSize = ProposedViewSize.unspecified
    guard let image = renderer.nsImage else {
        fputs("ImageRenderer returned nil for \(path)\n", stderr)
        exit(1)
    }
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        fputs("PNG encode failed for \(path)\n", stderr)
        exit(1)
    }
    do {
        try png.write(to: URL(fileURLWithPath: path))
        print("wrote \(path) \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
    } catch {
        fputs("write failed \(path): \(error)\n", stderr)
        exit(1)
    }
}

@main
struct PreviewRenderer {
    static func main() {
        // Headless: no activation, no windows, no audio.
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outDir = CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath
        try! FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        // Official macOS widget sizes (points). Medium and large, at 2x.
        let mediumSize = CGSize(width: 338, height: 148)
        let largeSize = CGSize(width: 338, height: 354)

        let playingNTS1 = SharedPlayerState(
            currentStation: .nts1,
            isPlaying: true,
            statusText: "Playing NTS 1",
            lastError: nil,
            nts1NowTitle: "In Focus: Blonde Redhead",
            nts2NowTitle: "Ben Sims"
        )

        let playingPoolside = SharedPlayerState(
            currentStation: .poolside,
            isPlaying: true,
            statusText: "Playing Poolside",
            lastError: nil
        )

        writePNG(
            view: PreviewCard(family: .medium, state: playingNTS1, size: mediumSize),
            path: "\(outDir)/nts-widget-medium.png",
            scale: 2
        )
        writePNG(
            view: PreviewCard(family: .large, state: playingNTS1, size: largeSize),
            path: "\(outDir)/nts-widget-large.png",
            scale: 2
        )
        writePNG(
            view: PreviewCard(family: .medium, state: playingPoolside, size: mediumSize),
            path: "\(outDir)/nts-widget-medium-mixtape.png",
            scale: 2
        )
        writePNG(
            view: PreviewCard(family: .large, state: playingPoolside, size: largeSize),
            path: "\(outDir)/nts-widget-large-mixtape.png",
            scale: 2
        )
    }
}

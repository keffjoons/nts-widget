import AppKit
import Foundation
import SwiftUI
import WidgetKit

@main
struct PreviewRenderer {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let args = Array(CommandLine.arguments.dropFirst())
        let outDir = args.first ?? FileManager.default.currentDirectoryPath
        do {
            try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        } catch {
            fputs("failed to create output directory \(outDir): \(error)\n", stderr)
            exit(1)
        }

        TunerArtwork.directory = resolveIconsDirectory(explicitPath: args.dropFirst().first)
        guard TunerArtwork.image(named: Station.poolside.assetName) != nil else {
            fputs("mixtape icons not found; pass the MixtapeIcons directory as the second argument\n", stderr)
            exit(1)
        }

        let calendar = Calendar.current
        let until = calendar.date(from: DateComponents(calendar: calendar, hour: 13, minute: 0)) ?? Date()
        let baseDate = until

        let nts1Playing = SharedPlayerState(
            currentStation: .nts1,
            isPlaying: true,
            statusText: "Playing NTS 1",
            lastError: nil,
            updatedAt: baseDate,
            nts1NowTitle: "Soup To Nuts w/ babyschön",
            nts2NowTitle: "Bibio & Dorian Concept",
            nts1Location: "London",
            nts2Location: nil,
            nts1End: until,
            nts2End: until,
            nts1NextTitle: "Ayo Edebiri",
            nts2NextTitle: "A spiritual journey w/ OLA...",
            nts1NextStart: until,
            nts2NextStart: until,
            metadataUpdatedAt: baseDate,
            dialedMixtape: .poolside
        )

        var poolsidePlaying = nts1Playing
        poolsidePlaying.currentStation = .poolside
        poolsidePlaying.statusText = "Playing Poolside"
        poolsidePlaying.dialedMixtape = .poolside

        var nts1Paused = nts1Playing
        nts1Paused.isPlaying = false
        nts1Paused.statusText = "Paused"

        var nts1Unavailable = nts1Playing
        nts1Unavailable.isPlaying = false
        nts1Unavailable.statusText = "Unavailable"
        nts1Unavailable.lastError = "Stream unavailable"

        let medium = CGSize(width: 338, height: 148)
        let large = CGSize(width: 338, height: 354)

        func card(_ family: WidgetFamily, _ state: SharedPlayerState, icons: Bool, size: CGSize) -> some View {
            TunerWidgetView(snapshot: .from(state), family: family, actions: .none, showsIcons: icons)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }

        writePNG(card(.systemMedium, nts1Playing, icons: true, size: medium), to: "\(outDir)/nts-widget-medium.png")
        writePNG(card(.systemLarge, nts1Playing, icons: true, size: large), to: "\(outDir)/nts-widget-large.png")
        writePNG(card(.systemMedium, poolsidePlaying, icons: true, size: medium), to: "\(outDir)/nts-widget-medium-mixtape.png")
        writePNG(card(.systemLarge, poolsidePlaying, icons: true, size: large), to: "\(outDir)/nts-widget-large-mixtape.png")
        writePNG(card(.systemMedium, nts1Paused, icons: true, size: medium), to: "\(outDir)/nts-widget-medium-paused.png")
        writePNG(card(.systemMedium, nts1Unavailable, icons: true, size: medium), to: "\(outDir)/nts-widget-medium-unavailable.png")
        writePNG(card(.systemLarge, nts1Playing, icons: false, size: large), to: "\(outDir)/nts-widget-large-dots.png")
    }

    private static func resolveIconsDirectory(explicitPath: String?) -> URL? {
        let fm = FileManager.default
        if let explicitPath, !explicitPath.isEmpty {
            return URL(fileURLWithPath: explicitPath, isDirectory: true)
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        let candidates = [
            cwd.appendingPathComponent("NTSWidgetExtension/MixtapeIcons", isDirectory: true),
            cwd.appendingPathComponent("scripts/tuner-icons", isDirectory: true)
        ]
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("poolside.png").path) }
    }

    @MainActor
    private static func writePNG(_ view: some View, to path: String) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        renderer.proposedSize = .unspecified
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            fputs("render failed for \(path)\n", stderr)
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("wrote \(path) \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
        } catch {
            fputs("write failed for \(path): \(error)\n", stderr)
            exit(1)
        }
    }
}

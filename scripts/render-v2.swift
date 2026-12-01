// Offscreen preview renderer for the widget faceplate. Compile against the
// shared sources (outside the repo) and point it at an output directory:
//
//   swiftc -parse-as-library -o /tmp/nts-render-v2 scripts/render-v2.swift \
//     Shared/TunerChrome.swift Shared/Theme.swift Shared/Station.swift \
//     Shared/SharedPlayerState.swift Shared/WidgetAction.swift \
//     Shared/AppConstants.swift Shared/NTSLiveMetadataService.swift
//   /tmp/nts-render-v2 <output-dir> NTSWidgetExtension/MixtapeIcons
import AppKit
import Foundation
import SwiftUI
import WidgetKit

@main
struct PreviewRenderer {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let arguments = CommandLine.arguments.dropFirst()
        guard let outDir = arguments.first else {
            fputs("usage: render-v2 <output-dir> [mixtape-icons-dir]\n", stderr)
            exit(1)
        }
        do {
            try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        } catch {
            fputs("cannot create \(outDir): \(error.localizedDescription)\n", stderr)
            exit(1)
        }
        if arguments.count > 1 {
            TunerArtwork.directory = URL(fileURLWithPath: arguments[arguments.startIndex + 1], isDirectory: true)
        }

        let calendar = Calendar.current
        let until = calendar.date(from: DateComponents(calendar: calendar, hour: 13, minute: 0)) ?? Date()
        let nts1 = TunerSnapshot.ChannelInfo(
            title: "Soup To Nuts w/ babyschön",
            location: "London",
            end: until,
            nextTitle: "Ayo Edebiri",
            nextStart: until
        )
        let nts2 = TunerSnapshot.ChannelInfo(
            title: "Bibio & Dorian Concept",
            location: nil,
            end: until,
            nextTitle: "A spiritual journey w/ OLA...",
            nextStart: until
        )

        func snapshot(_ current: Station, dialed: Station, volume: Double, playing: Bool = true) -> TunerSnapshot {
            TunerSnapshot(
                current: current,
                isPlaying: playing,
                isConnecting: false,
                failed: false,
                dialedMixtape: dialed,
                volume: volume,
                nts1: nts1,
                nts2: nts2
            )
        }

        let nts1Playing = snapshot(.nts1, dialed: .poolside, volume: 0.8)
        let mixtapePlaying = snapshot(.islandTime, dialed: .islandTime, volume: 0.8)
        let volumeLow = snapshot(.sheetMusic, dialed: .sheetMusic, volume: 0.2)
        let mixtapePaused = snapshot(.islandTime, dialed: .islandTime, volume: 0.8, playing: false)

        let medium = CGSize(width: 338, height: 148)
        let large = CGSize(width: 338, height: 354)

        func card(_ family: WidgetFamily, _ snap: TunerSnapshot, size: CGSize) -> some View {
            TunerWidgetView(snapshot: snap, family: family, actions: .none, usesContainerShape: false)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }

        write(card(.systemMedium, nts1Playing, size: medium), "\(outDir)/01-medium-nts1.png")
        write(card(.systemMedium, mixtapePlaying, size: medium), "\(outDir)/02-medium-mixtape.png")
        write(card(.systemLarge, nts1Playing, size: large), "\(outDir)/03-large-nts1.png")
        write(card(.systemLarge, mixtapePlaying, size: large), "\(outDir)/04-large-mixtape.png")
        write(card(.systemLarge, volumeLow, size: large), "\(outDir)/05-large-volume-low.png")
        write(card(.systemMedium, mixtapePaused, size: medium), "\(outDir)/06-medium-mixtape-paused.png")
    }

    @MainActor
    static func write(_ view: some View, _ path: String) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            fputs("render failed \(path)\n", stderr)
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            fputs("write failed \(path): \(error.localizedDescription)\n", stderr)
            exit(1)
        }
        print("wrote \(path) \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
    }
}

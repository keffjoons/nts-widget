import AppKit
import SwiftUI
import WidgetKit
import Foundation

@main
struct PreviewRenderer {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outDir = CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath
        try! FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        if CommandLine.arguments.count > 2 {
            TunerArtwork.directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        }

        // Sample data matching the official Tuner README screenshot.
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

        let nts1Playing = TunerSnapshot(
            current: .nts1,
            isPlaying: true,
            isConnecting: false,
            failed: false,
            dialedMixtape: .poolside,
            volume: 0.82,
            nts1: nts1,
            nts2: nts2
        )
        let poolsidePlaying = TunerSnapshot(
            current: .poolside,
            isPlaying: true,
            isConnecting: false,
            failed: false,
            dialedMixtape: .poolside,
            volume: 0.82,
            nts1: nts1,
            nts2: nts2
        )

        let medium = CGSize(width: 338, height: 148)
        let large = CGSize(width: 338, height: 354)

        func card(_ family: WidgetFamily, _ snap: TunerSnapshot, icons: Bool?, size: CGSize) -> some View {
            TunerWidgetView(snapshot: snap, family: family, actions: .none, showsIcons: icons)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }

        write(card(.systemMedium, nts1Playing, icons: true, size: medium), "\(outDir)/v5-dark-medium.png")
        write(card(.systemLarge, nts1Playing, icons: true, size: large), "\(outDir)/v5-dark-large.png")
        write(card(.systemMedium, poolsidePlaying, icons: true, size: medium), "\(outDir)/v5-dark-medium-mixtape.png")
        write(card(.systemLarge, poolsidePlaying, icons: true, size: large), "\(outDir)/v5-dark-large-mixtape.png")
        // Dots-only large, for comparison with the left README panel
        write(card(.systemLarge, nts1Playing, icons: false, size: large), "\(outDir)/v5-dark-large-dots.png")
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
        try! png.write(to: URL(fileURLWithPath: path))
        print("wrote \(path) \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
    }
}

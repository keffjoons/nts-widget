// Offscreen preview renderer for the widget faceplate. Compile against the
// shared sources (outside the repo) and point it at an output directory:
//
//   swiftc -parse-as-library -o /tmp/nts-render-v2 scripts/render-v2.swift \
//     Shared/TunerChrome.swift Shared/Theme.swift Shared/Station.swift \
//     Shared/SharedPlayerState.swift Shared/WidgetAction.swift \
//     Shared/AppConstants.swift Shared/NTSLiveMetadataService.swift
//   /tmp/nts-render-v2 <output-dir> NTSWidgetExtension/MixtapeIcons [--motion-dir <dir>]
import AppKit
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

@main
struct PreviewRenderer {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let rawArgs = Array(CommandLine.arguments.dropFirst())
        var positional: [String] = []
        var motionDir: String?
        var idx = 0
        while idx < rawArgs.count {
            if rawArgs[idx] == "--motion-dir", idx + 1 < rawArgs.count {
                motionDir = rawArgs[idx + 1]
                idx += 2
            } else {
                positional.append(rawArgs[idx])
                idx += 1
            }
        }

        guard let outDir = positional.first else {
            fputs("usage: render-v2 <output-dir> [mixtape-icons-dir] [--motion-dir <dir>]\n", stderr)
            exit(1)
        }
        do {
            try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        } catch {
            fputs("cannot create \(outDir): \(error.localizedDescription)\n", stderr)
            exit(1)
        }
        if positional.count > 1 {
            TunerArtwork.directory = URL(fileURLWithPath: positional[1], isDirectory: true)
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
            location: "London",
            end: until,
            nextTitle: "A spiritual journey w/ OLA...",
            nextStart: until
        )
        let longTitleNTS1 = TunerSnapshot.ChannelInfo(
            title: "GOD'S WAITING ROOM W/ DAVID HOLMES & SPECIAL GUESTS EXTENDED ARCHIVE",
            location: "Belfast",
            end: until,
            nextTitle: nil,
            nextStart: nil
        )
        let emptyChannel = TunerSnapshot.ChannelInfo()

        func snapshot(
            _ current: Station?,
            dialed: Station,
            playing: Bool = true,
            connecting: Bool = false,
            ch1: TunerSnapshot.ChannelInfo = nts1,
            ch2: TunerSnapshot.ChannelInfo = nts2
        ) -> TunerSnapshot {
            TunerSnapshot(
                current: current,
                isPlaying: playing && !connecting,
                isConnecting: connecting,
                failed: false,
                dialedMixtape: dialed,
                volume: 1.0,
                nts1: ch1,
                nts2: ch2
            )
        }

        let nts1Playing = snapshot(.nts1, dialed: .poolside)
        let mixtapePlaying = snapshot(.islandTime, dialed: .islandTime)
        let mixtapePaused = snapshot(.islandTime, dialed: .islandTime, playing: false)
        let mixtapeLongName = snapshot(.fieldRecordings, dialed: .fieldRecordings)
        let mixtapeConnecting = snapshot(.fourToTheFloor, dialed: .fourToTheFloor, playing: false, connecting: true)
        let idleState = snapshot(nil, dialed: .poolside, playing: false)
        let longAndMissing = snapshot(.nts2, dialed: .sheetMusic, ch1: longTitleNTS1, ch2: emptyChannel)

        let medium = CGSize(width: 338, height: 148)
        let large = CGSize(width: 338, height: 354)

        func card(
            _ family: WidgetFamily,
            _ snap: TunerSnapshot,
            ticker: LiveTickerChannel,
            size: CGSize,
            transition: TickerTransitionPreview? = nil
        ) -> some View {
            TunerWidgetView(
                snapshot: snap,
                family: family,
                actions: .none,
                tickerChannel: ticker,
                usesContainerShape: false,
                transitionPreview: transition
            )
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }

        // Standard states showing both station entries (NTS 1 and NTS 2) independent of active stream.
        write(card(.systemMedium, nts1Playing, ticker: .nts1, size: medium), "\(outDir)/01-medium-nts1-ticker1.png")
        write(card(.systemMedium, nts1Playing, ticker: .nts2, size: medium), "\(outDir)/02-medium-nts1-ticker2.png")
        write(card(.systemMedium, mixtapePlaying, ticker: .nts1, size: medium), "\(outDir)/03-medium-mixtape-ticker1.png")
        write(card(.systemMedium, mixtapePlaying, ticker: .nts2, size: medium), "\(outDir)/04-medium-mixtape-ticker2.png")
        write(card(.systemLarge, nts1Playing, ticker: .nts1, size: large), "\(outDir)/05-large-nts1-ticker1.png")
        write(card(.systemLarge, nts1Playing, ticker: .nts2, size: large), "\(outDir)/06-large-nts1-ticker2.png")
        write(card(.systemLarge, mixtapePlaying, ticker: .nts1, size: large), "\(outDir)/07-large-mixtape-ticker1.png")
        write(card(.systemLarge, mixtapePlaying, ticker: .nts2, size: large), "\(outDir)/08-large-mixtape-ticker2.png")
        write(card(.systemMedium, mixtapePaused, ticker: .nts1, size: medium), "\(outDir)/09-medium-mixtape-paused.png")
        // Long title truncation + missing metadata fallback states.
        write(card(.systemMedium, longAndMissing, ticker: .nts1, size: medium), "\(outDir)/10-medium-long-title.png")
        write(card(.systemMedium, longAndMissing, ticker: .nts2, size: medium), "\(outDir)/11-medium-missing-metadata.png")
        write(card(.systemLarge, longAndMissing, ticker: .nts1, size: large), "\(outDir)/12-large-long-title.png")
        write(card(.systemLarge, longAndMissing, ticker: .nts2, size: large), "\(outDir)/13-large-missing-metadata.png")
        // Long active mixtape name, paused large mixtape, connecting mixtape, and idle standby.
        write(card(.systemMedium, mixtapeLongName, ticker: .nts1, size: medium), "\(outDir)/14-medium-mixtape-long-name.png")
        write(card(.systemLarge, mixtapeLongName, ticker: .nts1, size: large), "\(outDir)/15-large-mixtape-long-name.png")
        write(card(.systemLarge, mixtapePaused, ticker: .nts2, size: large), "\(outDir)/16-large-mixtape-paused.png")
        write(card(.systemMedium, mixtapeConnecting, ticker: .nts2, size: medium), "\(outDir)/17-medium-mixtape-connecting.png")
        write(card(.systemLarge, idleState, ticker: .nts1, size: large), "\(outDir)/18-large-idle.png")

        if let motionDir {
            do {
                try FileManager.default.createDirectory(atPath: motionDir, withIntermediateDirectories: true)
            } catch {
                fputs("cannot create \(motionDir): \(error.localizedDescription)\n", stderr)
                exit(1)
            }
            renderMotionProof(
                motionDir: motionDir,
                snapshot: mixtapePlaying,
                medium: medium,
                large: large,
                cardBuilder: card
            )
        }
    }

    @MainActor
    static func renderMotionProof<V: View>(
        motionDir: String,
        snapshot: TunerSnapshot,
        medium: CGSize,
        large: CGSize,
        cardBuilder: (WidgetFamily, TunerSnapshot, LiveTickerChannel, CGSize, TickerTransitionPreview?) -> V
    ) {
        let slideProgresses: [(String, CGFloat)] = [
            ("000", 0.0), ("025", 0.25), ("050", 0.5), ("075", 0.75), ("100", 1.0)
        ]
        var mediumSlideImages: [(CGImage, Double)] = []
        var largeSlideImages: [(CGImage, Double)] = []

        for (tag, progress) in slideProgresses {
            let preview = TickerTransitionPreview(from: .nts1, to: .nts2, progress: progress, reduceMotion: false)
            let medImg = renderCGImage(cardBuilder(.systemMedium, snapshot, .nts2, medium, preview))
            writeCGImage(medImg, "\(motionDir)/medium-slide-\(tag).png")
            mediumSlideImages.append((medImg, (progress == 0 || progress == 1) ? 1.1 : 0.12))

            let lgImg = renderCGImage(cardBuilder(.systemLarge, snapshot, .nts2, large, preview))
            writeCGImage(lgImg, "\(motionDir)/large-slide-\(tag).png")
            largeSlideImages.append((lgImg, (progress == 0 || progress == 1) ? 1.1 : 0.12))
        }

        // Return leg (NTS 2 -> NTS 1) for continuous GIF loop proof.
        for progress in [CGFloat(0.25), 0.5, 0.75] {
            let back = TickerTransitionPreview(from: .nts2, to: .nts1, progress: progress, reduceMotion: false)
            mediumSlideImages.append((renderCGImage(cardBuilder(.systemMedium, snapshot, .nts1, medium, back)), 0.12))
            largeSlideImages.append((renderCGImage(cardBuilder(.systemLarge, snapshot, .nts1, large, back)), 0.12))
        }

        writeGIF(frames: mediumSlideImages, path: "\(motionDir)/medium-ticker-slide.gif")
        writeGIF(frames: largeSlideImages, path: "\(motionDir)/large-ticker-slide.gif")

        // Reduce Motion cross-fade proof (zero vertical displacement).
        let reduceSteps: [(String, CGFloat)] = [("000", 0.0), ("050", 0.5), ("100", 1.0)]
        var reduceImages: [(CGImage, Double)] = []
        for (tag, progress) in reduceSteps {
            let preview = TickerTransitionPreview(from: .nts1, to: .nts2, progress: progress, reduceMotion: true)
            let img = renderCGImage(cardBuilder(.systemMedium, snapshot, .nts2, medium, preview))
            writeCGImage(img, "\(motionDir)/medium-reduce-motion-\(tag).png")
            reduceImages.append((img, (progress == 0 || progress == 1) ? 1.1 : 0.18))
        }
        let backMid = TickerTransitionPreview(from: .nts2, to: .nts1, progress: 0.5, reduceMotion: true)
        reduceImages.append((renderCGImage(cardBuilder(.systemMedium, snapshot, .nts1, medium, backMid)), 0.18))
        writeGIF(frames: reduceImages, path: "\(motionDir)/medium-ticker-reduce-motion.gif")
    }

    @MainActor
    static func renderCGImage(_ view: some View) -> CGImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let cgImage = renderer.cgImage else {
            fputs("render failed\n", stderr)
            exit(1)
        }
        return cgImage
    }

    static func writeCGImage(_ cgImage: CGImage, _ path: String) {
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            fputs("png encode failed \(path)\n", stderr)
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            fputs("write failed \(path): \(error.localizedDescription)\n", stderr)
            exit(1)
        }
        print("wrote \(path) \(cgImage.width)x\(cgImage.height)")
    }

    static func writeGIF(frames: [(CGImage, Double)], path: String) {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let dest = CGImageDestinationCreateWithURL(url, UTType.gif.identifier as CFString, frames.count, nil) else {
            fputs("gif destination failed \(path)\n", stderr)
            exit(1)
        }
        let fileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
        for (image, delay) in frames {
            let frameProps: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay
                ]
            ]
            CGImageDestinationAddImage(dest, image, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else {
            fputs("gif finalize failed \(path)\n", stderr)
            exit(1)
        }
        print("wrote \(path) (\(frames.count) frames)")
    }

    @MainActor
    static func write(_ view: some View, _ path: String) {
        let cgImage = renderCGImage(view)
        writeCGImage(cgImage, path)
    }
}

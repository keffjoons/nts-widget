// Offscreen preview renderer for the widget faceplate. Compile against the
// shared sources (outside the repo) and point it at an output directory:
//
//   swiftc -parse-as-library -o /tmp/nts-render-v2 scripts/render-v2.swift \
//     Shared/TunerChrome.swift Shared/Theme.swift Shared/Station.swift \
//     Shared/SharedPlayerState.swift Shared/WidgetAction.swift \
//     Shared/AppConstants.swift Shared/NTSLiveMetadataService.swift
//   /tmp/nts-render-v2 <output-dir> NTSWidgetExtension/MixtapeIcons --fonts-dir Fonts [--motion-dir <dir>]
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
        var fontsDir: String?
        var idx = 0
        while idx < rawArgs.count {
            let arg = rawArgs[idx]
            switch arg {
            case "--motion-dir", "--fonts-dir":
                guard idx + 1 < rawArgs.count, !rawArgs[idx + 1].hasPrefix("--") else {
                    fputs("missing directory for \(arg)\n", stderr)
                    exit(1)
                }
                if arg == "--fonts-dir" {
                    fontsDir = rawArgs[idx + 1]
                } else {
                    motionDir = rawArgs[idx + 1]
                }
                idx += 2
            default:
                positional.append(arg)
                idx += 1
            }
        }

        guard let outDir = positional.first else {
            fputs("usage: render-v2 <output-dir> [mixtape-icons-dir] --fonts-dir <dir> [--motion-dir <dir>]\n", stderr)
            exit(1)
        }
        TunerFont.directory = fontsDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
        guard TunerFont.ensureRegistered(), TunerFont.isLoaded else {
            fputs("cannot load \(TunerFont.postScriptName); pass --fonts-dir pointing to Fonts/\n", stderr)
            exit(1)
        }
        print("readout font: \(TunerFont.postScriptName)")

        makeDirectory(outDir)
        if positional.count > 1 {
            TunerArtwork.directory = URL(fileURLWithPath: positional[1], isDirectory: true)
        }

        let calendar = Calendar.current
        let until = calendar.date(from: DateComponents(calendar: calendar, hour: 13, minute: 0)) ?? Date()
        func channel(_ title: String?, _ location: String? = "London") -> TunerSnapshot.ChannelInfo {
            TunerSnapshot.ChannelInfo(title: title, location: location, end: title == nil ? nil : until)
        }
        let nts1 = channel("Soup To Nuts w/ babyschön")
        let nts2 = channel("Bibio & Dorian Concept")
        let shortNTS1 = TunerSnapshot.ChannelInfo(title: "Lower Leisure")
        let shortNTS2 = TunerSnapshot.ChannelInfo(title: "Zakia", location: "London")
        let longNTS1 = channel("GOD'S WAITING ROOM W/ DAVID HOLMES & SPECIAL GUESTS EXTENDED ARCHIVE", "Belfast")
        let missing = TunerSnapshot.ChannelInfo()

        func snapshot(
            _ current: Station?,
            dialed: Station = .poolside,
            playing: Bool = true,
            connecting: Bool = false,
            failed: Bool = false,
            ch1: TunerSnapshot.ChannelInfo = nts1,
            ch2: TunerSnapshot.ChannelInfo = nts2
        ) -> TunerSnapshot {
            TunerSnapshot(
                current: current,
                isPlaying: playing && !connecting && !failed,
                isConnecting: connecting,
                failed: failed,
                dialedMixtape: dialed,
                dialStepOffset: dialed.dialPosition,
                lastDialTurnSteps: 0,
                volume: 1.0,
                nts1: ch1,
                nts2: ch2
            )
        }

        let nts1Playing = snapshot(.nts1)
        let nts2Playing = snapshot(.nts2)
        let mixtapePlaying = snapshot(.islandTime, dialed: .islandTime)
        let mixtapePaused = snapshot(.islandTime, dialed: .islandTime, playing: false)
        let mixtapeConnecting = snapshot(.fourToTheFloor, dialed: .fourToTheFloor, connecting: true, ch1: longNTS1)
        let idle = snapshot(nil, playing: false)
        let shortTitles = snapshot(.fieldRecordings, dialed: .fieldRecordings, ch1: shortNTS1, ch2: shortNTS2)
        let longAndMissing = snapshot(.sheetMusic, dialed: .sheetMusic, ch1: longNTS1, ch2: missing)
        let nts1Failed = snapshot(.nts1, playing: false, failed: true)

        let medium = CGSize(width: 344, height: 164)
        let large = CGSize(width: 344, height: 344)

        func card(_ family: WidgetFamily, _ snap: TunerSnapshot, _ marquee: MarqueePosition = MarqueePosition(progress: 0)) -> some View {
            let size = family == .systemLarge ? large : medium
            return TunerWidgetView(
                snapshot: snap,
                family: family,
                actions: .none,
                marquee: marquee,
                usesContainerShape: false
            )
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: FaceplateLayout.widgetCornerRadius, style: .continuous))
        }

        // Both live lanes in every state; overflowing text pinned at the
        // start of their loop (progress 0).
        write(card(.systemMedium, nts1Playing), "\(outDir)/01-medium-nts1-playing.png")
        write(card(.systemMedium, nts2Playing), "\(outDir)/02-medium-nts2-playing.png")
        write(card(.systemMedium, mixtapePlaying), "\(outDir)/03-medium-mixtape-playing.png")
        write(card(.systemMedium, mixtapePaused), "\(outDir)/04-medium-mixtape-paused.png")
        write(card(.systemMedium, idle), "\(outDir)/05-medium-idle.png")
        write(card(.systemMedium, shortTitles), "\(outDir)/06-medium-short-titles.png")
        write(card(.systemMedium, longAndMissing), "\(outDir)/07-medium-long-and-missing.png")
        write(
            card(.systemMedium, longAndMissing, MarqueePosition(progress: 0.5, reduceMotion: true)),
            "\(outDir)/08-medium-reduce-motion.png"
        )
        let connectingSchedule = LiveMarqueeSchedule(
            startingAt: Date(timeIntervalSinceReferenceDate: 31), needsMotion: true, interactive: true
        )
        write(card(.systemMedium, mixtapeConnecting, connectingSchedule.steps[0].position), "\(outDir)/09-medium-mixtape-connecting.png")
        write(card(.systemLarge, nts1Playing), "\(outDir)/10-large-nts1-playing.png")
        write(card(.systemLarge, nts2Playing), "\(outDir)/11-large-nts2-playing.png")
        write(card(.systemLarge, mixtapePlaying), "\(outDir)/12-large-mixtape-playing.png")
        write(card(.systemLarge, mixtapePaused), "\(outDir)/13-large-mixtape-paused.png")
        write(card(.systemLarge, idle), "\(outDir)/14-large-idle.png")
        write(card(.systemLarge, longAndMissing), "\(outDir)/15-large-long-and-missing.png")
        write(card(.systemLarge, nts1Failed), "\(outDir)/16-large-nts1-failed.png")

        guard let motionDir else { return }
        makeDirectory(motionDir)
        // One full right-to-left loop per lane. Progress 1.0 must draw the
        // same pixels as 0.0, which is what makes the loop seamless.
        let connectingFrames = connectingSchedule.steps.map {
            renderCGImage(card(.systemMedium, mixtapeConnecting, $0.position)).dataProvider?.data
        }
        guard connectingFrames.allSatisfy({ $0 != nil }),
              zip(connectingFrames, connectingFrames.dropFirst()).allSatisfy({ $0 != $1 }) else {
            fputs("connecting marquee frames must move on each wall-clock step\n", stderr)
            exit(1)
        }
        print("connecting marquee: three advancing frames across an epoch boundary")

        for (name, family) in [("medium", WidgetFamily.systemMedium), ("large", .systemLarge)] {
            // Keep the scrolling text visible at midpoint in both layouts.
            let firstChannel = family == .systemMedium
                ? channel("GOD'S WAITING ROOM W/ DAVID", "Los Angeles") : longNTS1
            let marqueeState = snapshot(.islandTime, dialed: .islandTime, ch1: firstChannel, ch2: nts2)
            let first = renderCGImage(card(family, marqueeState, MarqueePosition(burstID: 1)))
            let last = renderCGImage(card(
                family,
                marqueeState,
                MarqueePosition(step: LiveMarqueeSchedule.maxScrollingSteps)
            ))
            guard let firstPixels = first.dataProvider?.data, let lastPixels = last.dataProvider?.data,
                  firstPixels == lastPixels else {
                fputs("\(name) marquee burst endpoints render different pixels\n", stderr)
                exit(1)
            }
            print("\(name) marquee burst endpoints: identical pixels")

            for (tag, progress) in [("000", 0.0), ("025", 0.25), ("050", 0.5), ("075", 0.75), ("100", 1.0)] {
                write(card(family, marqueeState, MarqueePosition(progress: progress)), "\(motionDir)/\(name)-marquee-rtl-\(tag).png")
            }
            let frameCount = 32
            let frames = (0..<frameCount).map { index in
                (renderCGImage(card(family, marqueeState, MarqueePosition(progress: Double(index) / Double(frameCount)))), 0.08)
            }
            writeGIF(frames: frames, path: "\(motionDir)/\(name)-marquee-rtl.gif")
        }
    }

    static func makeDirectory(_ path: String) {
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        } catch {
            fputs("cannot create \(path): \(error.localizedDescription)\n", stderr)
            exit(1)
        }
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

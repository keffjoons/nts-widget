import AppKit
import Foundation

/// Draws a full-bleed black-and-white NTS wordmark icon in the Tuner palette
/// (ink #1D1D1D, paper white, SF Pro Heavy). Squares are unmasked so macOS
/// can apply its own squircle; the 1024 preview can optionally be squircles.

enum Palette {
    static let ink = NSColor(srgbRed: 0x1D/255, green: 0x1D/255, blue: 0x1D/255, alpha: 1)
    static let paper = NSColor.white
}

@main
struct AppIconRenderer {
    static func main() {
        let args = CommandLine.arguments
        let outDir = URL(fileURLWithPath: args.dropFirst().first ?? FileManager.default.currentDirectoryPath, isDirectory: true)
        try! FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // Native macOS AppIcon set: 16, 16@2x, 32, 32@2x, 128, 128@2x, 256, 256@2x, 512, 512@2x.
        let catalog: [(name: String, points: CGFloat, scale: CGFloat)] = [
            ("icon_16", 16, 1), ("icon_16_2x", 16, 2),
            ("icon_32", 32, 1), ("icon_32_2x", 32, 2),
            ("icon_128", 128, 1), ("icon_128_2x", 128, 2),
            ("icon_256", 256, 1), ("icon_256_2x", 256, 2),
            ("icon_512", 512, 1), ("icon_512_2x", 512, 2),
        ]

        for item in catalog {
            let pixels = item.points * item.scale
            let image = draw(size: pixels, squircle: false)
            write(image, to: outDir.appendingPathComponent("\(item.name).png"))
        }

        // Preview for Caleb: 1024, already masked to a squircle so it looks like the Dock.
        if args.contains("--preview") {
            let previewPath = args.drop(while: { $0 != "--preview" }).dropFirst().first
                ?? outDir.appendingPathComponent("v4-icon.png").path
            write(draw(size: 1024, squircle: true), to: URL(fileURLWithPath: previewPath))
        }
    }

    static func draw(size: CGFloat, squircle: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            if squircle {
                Palette.ink.setFill()
                squirclePath(in: rect).fill()
            } else {
                Palette.ink.setFill()
                NSBezierPath(rect: rect).fill()
            }

            // Keep the letters large enough to read at 16px; a little more margin at bigger sizes.
            let inset: CGFloat
            switch size {
            case ...32:  inset = size * 0.10
            case ...64:  inset = size * 0.12
            default:     inset = size * 0.14
            }
            let box = rect.insetBy(dx: inset, dy: inset)
            // Font size is driven by the cap-height we want inside the box.
            let fontSize = box.height * 0.62
            let font = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
            let kern = size <= 32 ? fontSize * -0.06 : fontSize * -0.04
            let text = NSAttributedString(string: "NTS", attributes: [
                .font: font,
                .foregroundColor: Palette.paper,
                .kern: kern,
            ])
            var textRect = text.boundingRect(
                with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: box.height),
                options: [.usesLineFragmentOrigin]
            )
            // Optical centre: sit the caps slightly above geometric mid.
            textRect.origin.x = rect.midX - textRect.width / 2
            textRect.origin.y = rect.midY - textRect.height / 2 + fontSize * 0.06
            text.draw(with: textRect, options: [.usesLineFragmentOrigin])
            return true
        }
        return image
    }

    /// Continuous-ish squircle for the preview only (radius ≈ 22.4% of the side).
    static func squirclePath(in rect: CGRect) -> NSBezierPath {
        let r = rect.width * 0.223
        return NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
    }

    static func write(_ image: NSImage, to url: URL) {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else {
            fputs("encode failed \(url.path)\n", stderr)
            exit(1)
        }
        bitmap.size = image.size
        // Force a pixel-accurate PNG at the image's pixel size.
        let pixels = Int(image.size.width)
        guard let pixelRep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            fputs("bitmap failed \(url.path)\n", stderr)
            exit(1)
        }
        pixelRep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixelRep)
        image.draw(in: NSRect(x: 0, y: 0, width: CGFloat(pixels), height: CGFloat(pixels)),
                   from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = pixelRep.representation(using: .png, properties: [:]) else {
            fputs("png failed \(url.path)\n", stderr)
            exit(1)
        }
        try! png.write(to: url)
        print("wrote \(url.path) \(pixels)x\(pixels)")
    }
}

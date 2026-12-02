import AppKit
import SwiftUI

@main
struct AppIconRenderer {
    static let catalog: [(name: String, pixels: Int)] = [
        ("icon_16", 16), ("icon_16_2x", 32),
        ("icon_32", 32), ("icon_32_2x", 64),
        ("icon_128", 128), ("icon_128_2x", 256),
        ("icon_256", 256), ("icon_256_2x", 512),
        ("icon_512", 512), ("icon_512_2x", 1024),
    ]

    @MainActor
    static func main() throws {
        let args = CommandLine.arguments.dropFirst()
        let output = URL(fileURLWithPath: args.first ?? FileManager.default.currentDirectoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        for (name, pixels) in catalog {
            try writeIcon(pixels: pixels, to: output.appendingPathComponent("\(name).png"))
        }

        if let previewFlag = args.firstIndex(of: "--preview") {
            let path = args.dropFirst(previewFlag - args.startIndex + 1).first
            let preview = path.map { URL(fileURLWithPath: $0) } ?? output.appendingPathComponent("AppIcon-source.png")
            try writeIcon(pixels: 1024, to: preview)
        }
    }

    @MainActor
    private static func writeIcon(pixels: Int, to url: URL) throws {
        let renderer = ImageRenderer(content: HardwareIcon(pixels: pixels))
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url])
        }
        try png.write(to: url, options: .atomic)
        print("wrote \(url.path) \(pixels)x\(pixels)")
    }
}

private struct HardwareIcon: View {
    let pixels: Int

    var body: some View {
        Canvas { context, size in
            var drawing = context
            drawing.scaleBy(x: size.width / 1024, y: size.height / 1024)
            drawChassis(in: drawing)
            drawWheel(in: drawing)
            drawButton(in: drawing, at: CGPoint(x: 263, y: 257))
            drawLED(in: drawing, at: CGPoint(x: 761, y: 257))
        }
        .frame(width: CGFloat(pixels), height: CGFloat(pixels))
    }

    private func drawChassis(in context: GraphicsContext) {
        let frame = CGRect(x: 100, y: 100, width: 824, height: 824)
        let chassis = squircle(frame, radius: 185)

        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.46), radius: 21, x: 0, y: 17))
            layer.fill(chassis, with: vertical([0x4B4C50, 0x292A2E, 0x101113], in: frame))
        }

        let face = frame.insetBy(dx: 6, dy: 6)
        context.fill(squircle(face, radius: 179), with: vertical([0x26272B, 0x1E1F22, 0x18191B], in: face))
    }

    /// Two tangent curves at each corner ease the turn into both straight edges.
    private func squircle(_ rect: CGRect, radius r: CGFloat) -> Path {
        func cornerPoint(_ x: CGFloat, _ y: CGFloat, corner: Int) -> CGPoint {
            switch corner {
            case 0: return CGPoint(x: rect.maxX - x, y: rect.minY + y)
            case 1: return CGPoint(x: rect.maxX - y, y: rect.maxY - x)
            case 2: return CGPoint(x: rect.minX + x, y: rect.maxY - y)
            default: return CGPoint(x: rect.minX + y, y: rect.minY + x)
            }
        }

        return Path { path in
            path.move(to: cornerPoint(r, 0, corner: 0))
            for corner in 0..<4 {
                path.addLine(to: cornerPoint(r, 0, corner: corner))
                path.addCurve(
                    to: cornerPoint(r * 0.245, r * 0.245, corner: corner),
                    control1: cornerPoint(r * 0.63, 0, corner: corner),
                    control2: cornerPoint(r * 0.40, r * 0.09, corner: corner)
                )
                path.addCurve(
                    to: cornerPoint(0, r, corner: corner),
                    control1: cornerPoint(r * 0.09, r * 0.40, corner: corner),
                    control2: cornerPoint(0, r * 0.63, corner: corner)
                )
            }
            path.closeSubpath()
        }
    }

    private func drawWheel(in context: GraphicsContext) {
        let center = CGPoint(x: 512, y: 519)
        let well = circle(at: center, radius: 288)
        context.fill(Path(ellipseIn: well), with: vertical([0x0C0D0E, 0x0A0B0C, 0x35363A], in: well))
        context.fill(Path(ellipseIn: well.insetBy(dx: 5, dy: 5)), with: .color(paint(0x0A0B0C)))

        let ring = circle(at: center, radius: 271)
        context.fill(Path(ellipseIn: ring), with: vertical([0x424449, 0x212226, 0x111214], in: ring))
        drawKnurl(in: context, at: center)

        let bevel = circle(at: center, radius: 228)
        context.fill(Path(ellipseIn: bevel), with: vertical([0x494B50, 0x252629, 0x101113], in: bevel))
        let face = Path(ellipseIn: bevel.insetBy(dx: 6, dy: 6))
        context.fill(face, with: .conicGradient(
            Gradient(stops: [
                .init(color: paint(0x282A2E), location: 0),
                .init(color: paint(0x1B1C1F), location: 0.23),
                .init(color: paint(0x24262A), location: 0.46),
                .init(color: paint(0x1B1C1F), location: 0.71),
                .init(color: paint(0x282A2E), location: 1),
            ]),
            center: center,
            angle: .degrees(-122)
        ))

        var index = context
        index.translateBy(x: center.x, y: center.y)
        index.rotate(by: .degrees(35))
        let width: CGFloat = pixels < 64 ? 23 : 15
        let mark = CGRect(x: -width / 2, y: -208, width: width, height: 74)
        index.fill(Capsule().path(in: mark), with: .color(paint(0xEBEAE4)))

        drawCap(in: context, at: center)
    }

    private func drawKnurl(in context: GraphicsContext, at center: CGPoint) {
        let count: Int
        switch pixels {
        case ..<32: count = 12
        case ..<64: count = 20
        case ..<128: count = 32
        default: count = 56
        }

        var grooves = Path()
        for tooth in 0..<count {
            let angle = 2 * .pi * Double(tooth) / Double(count)
            grooves.move(to: CGPoint(x: center.x + 232 * cos(angle), y: center.y + 232 * sin(angle)))
            grooves.addLine(to: CGPoint(x: center.x + 267 * cos(angle), y: center.y + 267 * sin(angle)))
        }

        var edge = context
        edge.translateBy(x: 2, y: -2)
        edge.stroke(grooves, with: .color(paint(0x5C5F64).opacity(0.57)), lineWidth: 5)
        context.stroke(grooves, with: .color(paint(0x101113)), lineWidth: pixels < 64 ? 11 : 7)
    }

    private func drawCap(in context: GraphicsContext, at center: CGPoint) {
        let frame = circle(at: center, radius: 81)
        let cap = Path(ellipseIn: frame)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.7), radius: 7, x: 0, y: 7))
            layer.fill(cap, with: vertical([0xFFFEF7, 0xC8C9CB, 0x86888E], in: frame))
        }

        let surface = frame.insetBy(dx: 4, dy: 4)
        let surfacePath = Path(ellipseIn: surface)
        context.fill(surfacePath, with: vertical([0xE5E5E7, 0xB9BABF], in: surface))

        if pixels >= 128 {
            var brushed = context
            brushed.clip(to: surfacePath)
            for offset in stride(from: 3.0, to: Double(surface.height), by: 2.1) {
                let y = surface.minY + offset
                let opacity = 0.06 + 0.04 * sin(offset * 2.35)
                brushed.fill(Path(CGRect(x: surface.minX, y: y, width: surface.width, height: 0.7)),
                             with: .color(.white.opacity(opacity)))
            }
        }
    }

    private func drawButton(in context: GraphicsContext, at center: CGPoint) {
        let socket = circle(at: center, radius: 51)
        context.fill(Path(ellipseIn: socket), with: vertical([0x0F1011, 0x333438], in: socket))
        let rim = socket.insetBy(dx: 6, dy: 6)
        context.fill(Path(ellipseIn: rim), with: vertical([0xF56F5F, 0xC83226, 0x861D16], in: rim))
        let dish = rim.insetBy(dx: 9, dy: 9)
        context.fill(Path(ellipseIn: dish), with: vertical([0xB82D22, 0xD63C2F], in: dish))
    }

    private func drawLED(in context: GraphicsContext, at center: CGPoint) {
        let socket = circle(at: center, radius: 43)
        context.fill(Path(ellipseIn: socket), with: vertical([0x0A0B0C, 0x0A0B0C, 0x36373A], in: socket))

        let haloRadius: CGFloat = 55
        let halo = Gradient(stops: [
            .init(color: paint(0xFFF7E6), location: 0),
            .init(color: paint(0xFFF7E6).opacity(0.89), location: 0.25),
            .init(color: paint(0xFFE3B5).opacity(0.30), location: 0.43),
            .init(color: paint(0xEDAB65).opacity(0.09), location: 0.70),
            .init(color: .clear, location: 1),
        ])
        context.fill(Path(ellipseIn: circle(at: center, radius: haloRadius)), with: .radialGradient(
            halo, center: center, startRadius: 0, endRadius: haloRadius
        ))
        let coreRadius: CGFloat = pixels < 64 ? 19 : 14
        context.fill(Path(ellipseIn: circle(at: center, radius: coreRadius)), with: .color(paint(0xFFF7E6)))
    }

    private func circle(at center: CGPoint, radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }

    private func vertical(_ colors: [UInt32], in frame: CGRect) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(colors: colors.map(paint)),
            startPoint: CGPoint(x: frame.midX, y: frame.minY),
            endPoint: CGPoint(x: frame.midX, y: frame.maxY)
        )
    }

    // sRGB faceplate materials from the widget's hardware palette, tuned for the icon.
    private func paint(_ hex: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

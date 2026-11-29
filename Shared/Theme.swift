// From joeparkerrees/nts (MIT), inverted to a fixed dark palette
// so the widget is always dark, regardless of system appearance.

import SwiftUI

/// Dark Braun-leaning palette: light objects on a near-black ground,
/// Tuner ink as the background, greys for secondary, and the same Braun red.
enum Theme {
    /// Widget background — Tuner ink.
    static let ground = Color(hex: 0x1D1D1D)
    /// Dial, channel card and hollow bead — a step up from the ground.
    static let paper = Color(hex: 0x2A2A2A)
    /// Primary text, solid bead, play key and volume fill.
    static let ink = Color(hex: 0xF3F3F3)
    static let line = Color(hex: 0x4A4A4A)
    static let faint = Color(hex: 0x5A5A5A)
    static let muted = Color(hex: 0xA8A8A8)
    static let hover = Color(hex: 0x333333)
    /// The one colour, sampled from a button on Dieter Rams's T 1000.
    static let red = Color(hex: 0xE0330C)
    /// Number sitting in the red NTS 1 badge.
    static let onRed = Color.white
    /// Volume knob, so it stays visible on the light fill.
    static let knob = Color.white

    static let panelWidth: CGFloat = 280
    static let gutter: CGFloat = 12
    static let cardRadius: CGFloat = 12

    static let settle = Animation.timingCurve(0, 0.5, 0.2, 1, duration: 0.35)
    static let detent = Animation.snappy(duration: 0.26, extraBounce: 0)
    static let arrive = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.22)
    static let leave = Animation.easeOut(duration: 0.12)
    static let keyDown = Animation.easeOut(duration: 0.08)
    static let keyUp = Animation.spring(duration: 0.2, bounce: 0)
    static let sweep = Animation.timingCurve(0.77, 0, 0.18, 1, duration: 1.2)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

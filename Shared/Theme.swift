// Palette for the widget, modelled on the Atonemo x NTS radio player
// (docs/reference/atonemo-nts-radio-player.png). Fixed dark: the widget is a
// piece of matte black hardware regardless of system appearance.

import SwiftUI

enum Theme {
    /// Container background — the chassis' base anodised tone.
    static let ground = Color(hex: 0x1B1C1E)
    /// Primary readout text.
    static let ink = Color(hex: 0xF3F3F3)
    /// Secondary readout text.
    static let muted = Color(hex: 0xA8A8A8)

    /// Hardware faceplate materials.
    enum Hardware {
        /// Matte obsidian aluminium, darkest (bottom-right) to lit (top-left).
        static let obsidian = Color(hex: 0x1B1C1E)
        static let obsidianLift = Color(hex: 0x1E1F22)
        static let obsidianLit = Color(hex: 0x252629)
        /// The recess behind the chassis edge the volume thumbwheel pokes out of.
        static let gutter = Color(hex: 0x0D0E0F)
        /// Unlit LED socket.
        static let socket = Color(hex: 0x101113)
        /// Lit LED — warm white.
        static let led = Color(hex: 0xFFFDF8)
        /// Failure LED — the one red that isn't a button.
        static let ledFault = Color(hex: 0xE0330C)
        /// Silkscreened badges ("1", "2", "NTS | Atonemo™").
        static let badge = Color(hex: 0xF4F4F1)

        static let redRim = Color(hex: 0xB5332A)
        static let redBowlTop = Color(hex: 0x7E1B15)
        static let redBowlBottom = Color(hex: 0xC9453A)

        static let boneRim = Color(hex: 0xEFEFEB)
        static let boneBowlTop = Color(hex: 0xC7C7C1)
        static let boneBowlBottom = Color(hex: 0xF8F8F5)

        static let capTop = Color(hex: 0xE3E4E0)
        static let capBottom = Color(hex: 0xB6B8B3)

        static let dialWell = Color(hex: 0x111214)
        static let dialKnurl = Color(hex: 0x17181A)
        static let dialFaceLit = Color(hex: 0x2A2B2E)
        static let dialFaceShade = Color(hex: 0x1C1D1F)

        /// Satin silkscreen for idle mixtape icons; the dialed one goes to 1.0.
        static let silkscreenIdle = 0.62
    }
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

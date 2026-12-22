import Foundation

/// Single source of truth for Track Neon's hex palette shared by the main app (`Tokens.Color`) and `TrackNeonWidgets`.
enum PaletteHex {
    static let bg: UInt32         = 0x121418
    static let text: UInt32       = 0xF7F8F6
    static let muted: UInt32      = 0xA9B0B6
    static let placeholder: UInt32 = 0x7D858C
    static let faint: UInt32      = 0x5A6066
    static let green: UInt32      = 0x48E58D
    static let onGreen: UInt32    = 0x0B2A18
    static let gold: UInt32       = 0xF4C430
    static let goldWarm: UInt32   = 0xE5A93C
    static let goldBright: UInt32 = 0xFFE699
    static let red: UInt32        = 0xFF6B6B
    static let well: UInt32       = 0x0E1013
    static let handle: UInt32     = 0x6E757C
    static let previous: UInt32   = 0x30343B

    static let bodySkin: UInt32   = 0x2B3037
    static let bodyPlain: UInt32  = 0x3D444D
    static let bodyMuscle: UInt32 = 0x515A65

    /// Medal metals: light, mid, dark, then the face from dark to light, then the outline of an empty slot.
    static let metalSilver: [UInt32] = [0xF1F4F6, 0xA7AEB5, 0x5E666E, 0x272B30, 0x5A626A, 0x868E96]
    static let metalGreen: [UInt32]  = [0x8BF7BC, 0x3DB676, 0x1C6B43, 0x0E2B1B, 0x237A4D, 0x459A6D]
    static let metalGold: [UInt32]   = [0xFFE9A6, 0xDDA233, 0x8A5D12, 0x33240A, 0x94691A, 0xAD8637]
    static let metalPurple: [UInt32] = [0xE2CFFF, 0x9468E0, 0x52339A, 0x241840, 0x6241A8, 0x8568C6]
    static let medalSlot: UInt32       = 0x191C20
    static let medalSlotRim: UInt32    = 0x2C3138
    static let medalSlotNumber: UInt32 = 0x8D959C

    static let rankNovice: UInt32 = 0x5AA7EC
    static let rankSolid: UInt32  = 0x4CC38A
    static let rankStrong: UInt32 = 0xE8A93A
    static let rankElite: UInt32  = 0xB287F5

    static let cardTop: UInt32    = 0x22252B
    static let cardBot: UInt32    = 0x1C1F24
    static let sheetTop: UInt32   = 0x25292F
    static let sheetBot: UInt32   = 0x1E2126
    static let navTop: UInt32     = 0x24272D
    static let navBot: UInt32     = 0x1D2025
    static let floatTop: UInt32   = 0x292D33
    static let floatBot: UInt32   = 0x22252B
    static let controlTop: UInt32 = 0x30343B
    static let controlBot: UInt32 = 0x272B31
    static let greenTop: UInt32   = 0x5AEE9A
    static let greenBot: UInt32   = 0x44DC87
}

/// Shared spacing & typography constants for `TrackNeonWidgets` (SwiftUI target cannot import UIKit `Tokens`).
enum WidgetMetrics {
    static let padH: CGFloat = 16
    static let padV: CGFloat = 14
    static let stackGap: CGFloat = 14
    static let rowGap: CGFloat = 12
    static let tightGap: CGFloat = 6
    static let microGap: CGFloat = 2
    static let badgeFont: CGFloat = 11
    static let metaFont: CGFloat = 12
    static let bodyFont: CGFloat = 15
    static let titleFont: CGFloat = 16
    static let goFont: CGFloat = 28
    static let timerFont: CGFloat = 32
    static let wellLarge: CGFloat = 46
    static let ringLarge: CGFloat = 30
    static let checkLarge: CGFloat = 18
    static let wellCompact: CGFloat = 38
    static let ringCompact: CGFloat = 24
    static let checkCompact: CGFloat = 15
}

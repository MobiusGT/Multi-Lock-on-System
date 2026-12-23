import SwiftUI

/// Adaptive surface and semantic status color tokens.
/// Every custom color specifies four appearances: light, dark, high-contrast light, high-contrast dark.
/// Status colors must always pair with an SF Symbol and text label.
enum Surface {
    /// Subtle translucent card fill so cards pick up desktop tint like system surfaces.
    static let card = Color(
        light: 0x000000,
        dark: 0xFFFFFF,
        highContrastLight: 0x000000,
        highContrastDark: 0xFFFFFF,
        lightAlpha: 0.035,
        darkAlpha: 0.055,
        highContrastLightAlpha: 0.075,
        highContrastDarkAlpha: 0.11
    )

    static let cardHover = Color(
        light: 0x000000,
        dark: 0xFFFFFF,
        highContrastLight: 0x000000,
        highContrastDark: 0xFFFFFF,
        lightAlpha: 0.06,
        darkAlpha: 0.09,
        highContrastLightAlpha: 0.11,
        highContrastDarkAlpha: 0.16
    )

    static let hairline = Color(
        light: 0x000000,
        dark: 0xFFFFFF,
        highContrastLight: 0x000000,
        highContrastDark: 0xFFFFFF,
        lightAlpha: 0.10,
        darkAlpha: 0.14,
        highContrastLightAlpha: 0.30,
        highContrastDarkAlpha: 0.36
    )

    static let logBackground = Color(
        light: 0xF5F6F8,
        dark: 0x16181D,
        highContrastLight: 0xFFFFFF,
        highContrastDark: 0x0D0F12
    )

    /// Neutral dark stage behind video frames so subtitle contrast stays true in both light and dark modes.
    static let videoCanvas = Color(
        light: 0x0C0F14,
        dark: 0x090B0F,
        highContrastLight: 0x000000,
        highContrastDark: 0x000000
    )

    // Semantic status ink colors (light, dark, high contrast light, high contrast dark).
    static let success = Color(
        light: 0x15803D,
        dark: 0x4ADE80,
        highContrastLight: 0x14532D,
        highContrastDark: 0x86EFAC
    )

    static let warning = Color(
        light: 0xB45309,
        dark: 0xFBBF24,
        highContrastLight: 0x78350F,
        highContrastDark: 0xFDE68A
    )

    static let danger = Color(
        light: 0xB91C1C,
        dark: 0xF87171,
        highContrastLight: 0x7F1D1D,
        highContrastDark: 0xFCA5A5
    )

    static let info = Color(
        light: 0x0369A1,
        dark: 0x38BDF8,
        highContrastLight: 0x0C4A6E,
        highContrastDark: 0x7DD3FC
    )

    // Soft tinted fills behind status badges and inline banners.
    static let successFill = Color(
        light: 0x16A34A,
        dark: 0x22C55E,
        highContrastLight: 0x15803D,
        highContrastDark: 0x4ADE80,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.20,
        highContrastDarkAlpha: 0.28
    )

    static let warningFill = Color(
        light: 0xD97706,
        dark: 0xF59E0B,
        highContrastLight: 0xB45309,
        highContrastDark: 0xFBBF24,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.28
    )

    static let dangerFill = Color(
        light: 0xDC2626,
        dark: 0xEF4444,
        highContrastLight: 0xB91C1C,
        highContrastDark: 0xF87171,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.28
    )

    static let infoFill = Color(
        light: 0x0284C7,
        dark: 0x0EA5E9,
        highContrastLight: 0x0369A1,
        highContrastDark: 0x38BDF8,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.28
    )

    /// Lines tagged as signs. Never the blue of the Top badge, which says where a line sits.
    static let sign = track4Ink
    static let signFill = track4Fill

    /// 18d: lines of an opening, an ending or karaoke.
    static let song = Color(
        light: 0xBE185D,
        dark: 0xF472B6,
        highContrastLight: 0x831843,
        highContrastDark: 0xFBCFE8
    )

    static let songFill = Color(
        light: 0xDB2777,
        dark: 0xEC4899,
        highContrastLight: 0xBE185D,
        highContrastDark: 0xF472B6,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.28
    )

    // Sub Compare Track 1..4 identity inks & soft fills (four-appearance adaptive).
    static let track1Ink = info
    static let track2Ink = success
    static let track3Ink = warning
    static let track4Ink = Color(
        light: 0x6D28D9,
        dark: 0xC084FC,
        highContrastLight: 0x4C1D95,
        highContrastDark: 0xE9D5FF
    )

    static let track1Fill = infoFill
    static let track2Fill = successFill
    static let track3Fill = warningFill
    static let track4Fill = Color(
        light: 0x7C3AED,
        dark: 0xA855F7,
        highContrastLight: 0x6D28D9,
        highContrastDark: 0xC084FC,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.28
    )

    static func trackInk(for slotIndex: Int) -> Color {
        switch slotIndex {
        case 0: track1Ink
        case 1: track2Ink
        case 2: track3Ink
        default: track4Ink
        }
    }

    static func trackFill(for slotIndex: Int) -> Color {
        switch slotIndex {
        case 0: track1Fill
        case 1: track2Fill
        case 2: track3Fill
        default: track4Fill
        }
    }
}

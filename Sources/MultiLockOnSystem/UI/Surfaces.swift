import SwiftUI

/// Adaptive surface and semantic status color tokens.
/// Every custom color specifies four appearances: light, dark, high-contrast light, high-contrast dark.
/// Status colors must always pair with an SF Symbol and text label.
///
/// 18i: Dark Mode is a ladder. The canvas is almost black, and everything on it is lighter the higher it is:
/// `canvas` #0F0F0F < `logBackground` #111113 < `card` #17171A < `control` and `sheet` #1D1D21 < `cardHover` #212126.
/// Cards are translucent, so a card on a card or on a sheet is another step up. Light Mode has the colors it always had.
enum Surface {
    /// Behind pages and forms in Dark Mode, through `workspaceCanvas()`.
    static let canvas = Color(system: .windowBackgroundColor, dark: 0x0F0F0F, highContrastDark: 0x000000)

    /// Behind sheets in Dark Mode, through `sheetCanvas()`. A sheet as dark as the page below it would have no edge.
    static let sheet = Color(system: .windowBackgroundColor, dark: 0x1D1D21, highContrastDark: 0x1D1D21)

    /// Pills and tags that are off, on a card.
    static let control = Color(
        light: 0x000000,
        dark: 0x1D1D21,
        highContrastDark: 0x1D1D21,
        lightAlpha: 0
    )

    /// Text that matters least, such as a count or a hint. `.tertiary` is too dark to read on the canvas of Dark Mode.
    static let quietText = Color(
        system: .tertiaryLabelColor, dark: 0xFFFFFF, highContrastDark: 0xFFFFFF, darkAlpha: 0.5, highContrastDarkAlpha: 0.75
    )

    /// Subtle translucent card fill so cards pick up desktop tint like system surfaces. #17171A on the canvas.
    static let card = Color(
        light: 0x000000,
        dark: 0xBEBEFF,
        highContrastLight: 0x000000,
        highContrastDark: 0xFFFFFF,
        lightAlpha: 0.035,
        darkAlpha: 0.046,
        highContrastLightAlpha: 0.075,
        highContrastDarkAlpha: 0.11
    )

    static let cardHover = Color(
        light: 0x000000,
        dark: 0xCBCBFF,
        highContrastLight: 0x000000,
        highContrastDark: 0xFFFFFF,
        lightAlpha: 0.06,
        darkAlpha: 0.096,
        highContrastLightAlpha: 0.11,
        highContrastDarkAlpha: 0.16
    )

    static let hairline = Color(
        light: 0x000000,
        dark: 0xFFFFFF,
        highContrastLight: 0x000000,
        highContrastDark: 0xFFFFFF,
        lightAlpha: 0.10,
        darkAlpha: 0.10,
        highContrastLightAlpha: 0.30,
        highContrastDarkAlpha: 0.36
    )

    /// A recessed well for text, inside of a card.
    static let logBackground = Color(
        light: 0xF5F6F8,
        dark: 0x111113,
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
        dark: 0xF98282,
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

    /// Lines tagged as signs. Never the blue of the Top badge, which says where a line sits. 19c: a red violet, so it is as far from
    /// the indigo of an opening as from the pink of an ending. Track 4 of Sub Compare keeps the violet between them.
    static let sign = Color(
        light: 0x9318BD,
        dark: 0xE38CFF,
        highContrastLight: 0x641082,
        highContrastDark: 0xF3CCFF
    )

    static let signFill = Color(
        light: 0xA21CCF,
        dark: 0xC026D3,
        highContrastLight: 0x86198F,
        highContrastDark: 0xD946EF,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.28
    )

    /// 18q: the opening is indigo, the ending pink and karaoke teal, wherever a line, a song or a button names one of them. None of
    /// them comes near the blue of a selection and of **Top**, the green, amber and red of a status, or each other.
    static let opening = Color(
        light: 0x3B34CF,
        dark: 0x9C9BFF,
        highContrastLight: 0x25257F,
        highContrastDark: 0xCBCBFF
    )

    static let openingFill = Color(
        light: 0x4F5BEF,
        dark: 0x5B5CF6,
        highContrastLight: 0x4338CA,
        highContrastDark: 0x818CF8,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.28
    )

    static let ending = Color(
        light: 0xA3126F,
        dark: 0xFF7AC6,
        highContrastLight: 0x831843,
        highContrastDark: 0xFBCFE8
    )

    static let endingFill = Color(
        light: 0xDB2777,
        dark: 0xEC4899,
        highContrastLight: 0xBE185D,
        highContrastDark: 0xF472B6,
        lightAlpha: 0.12,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.28
    )

    static let karaoke = Color(
        light: 0x07625F,
        dark: 0x4FE3D6,
        highContrastLight: 0x134E4A,
        highContrastDark: 0xB2F5EA
    )

    static let karaokeFill = Color(
        light: 0x14B8A6,
        dark: 0x14B8A6,
        highContrastLight: 0x0F766E,
        highContrastDark: 0x2DD4BF,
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
        dark: 0xC690FC,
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

extension View {
    /// 18i: the canvas of Dark Mode behind a page or a form, up to the edges of its column or window. Light Mode keeps the
    /// background of the system, and so do the sidebar, the toolbar and every glass bar.
    func workspaceCanvas() -> some View {
        modifier(WorkspaceCanvas(color: Surface.canvas))
    }

    /// The same behind the content of a sheet, with modal `⌘Z` / `⇧⌘Z` undo routing.
    /// - Parameter parentUndoManager: The history of the window behind the sheet, only for a sheet that writes its own changes there.
    func sheetCanvas(parentUndoManager: UndoManager? = nil) -> some View {
        modifier(WorkspaceCanvas(color: Surface.sheet))
            .sheetUndoRouting(parentUndoManager: parentUndoManager)
    }
}

private struct WorkspaceCanvas: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let color: Color

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        content
            .scrollContentBackground(isDark ? .hidden : .automatic)
            .background {
                if isDark { color.ignoresSafeArea() }
            }
    }
}

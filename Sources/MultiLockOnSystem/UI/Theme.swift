import AppKit
import Observation
import SwiftUI

/// One accent color in three shades. Everything else stays native macOS 26.
/// People choose the accent in Settings > Appearance (AppearanceSettings.swift).
/// Light and dark mode follow macOS System Settings.
///   APP_ACCENT=mint MultiLockOnSystem     run with another accent to compare
struct Theme: Identifiable, Hashable {
    struct Shades: Hashable {
        let light: UInt32
        let base: UInt32
        let deep: UInt32
    }

    let id: String
    let name: String
    /// nil follows the accent color in macOS System Settings.
    let shades: Shades?
    /// Text on the accent fill: white, or dark ink for bright accents like yellow/mint.
    var darkText = false

    /// For `.tint`. nil keeps the system accent.
    var tint: Color? { shades.map { Color(hex: $0.base) } }
    /// The flat accent color.
    var accent: Color { tint ?? .accentColor }
    /// Accent-colored text and symbols: deep shade in light mode, light shade in dark mode.
    var accentText: Color { shades.map { Color(light: $0.deep, dark: $0.light) } ?? .accentColor }
    /// Text and symbols on an accent fill.
    var onAccent: Color { darkText ? Color(hex: 0x16161C) : .white }

    static let all: [Theme] = [
        Theme(id: "system", name: "System", shades: nil),
        Theme(id: "blue", name: "Blue", shades: .init(light: 0x7CC0FF, base: 0x0A84FF, deep: 0x0064D2)),
        Theme(id: "indigo", name: "Indigo", shades: .init(light: 0xA5ADFF, base: 0x5E6AD2, deep: 0x4650B8)),
        Theme(id: "violet", name: "Violet", shades: .init(light: 0xB9A6FF, base: 0x7B5CFF, deep: 0x6342E6)),
        Theme(id: "pink", name: "Pink", shades: .init(light: 0xFF9CCB, base: 0xE84A93, deep: 0xC0306F)),
        Theme(id: "red", name: "Red", shades: .init(light: 0xFF8A9A, base: 0xE11D48, deep: 0xBE123C)),
        Theme(id: "orange", name: "Orange", shades: .init(light: 0xFFB87A, base: 0xF97316, deep: 0xC2410C)),
        Theme(id: "yellow", name: "Yellow", shades: .init(light: 0xFFE17A, base: 0xF5B800, deep: 0x946800), darkText: true),
        Theme(id: "mint", name: "Mint", shades: .init(light: 0x8EEBC4, base: 0x2BC48A, deep: 0x0F7A55), darkText: true),
        Theme(id: "teal", name: "Teal", shades: .init(light: 0x8BE9F5, base: 0x06B6D4, deep: 0x0E7490), darkText: true),
        Theme(id: "graphite", name: "Graphite", shades: .init(light: 0xC7C7CC, base: 0x7C7C84, deep: 0x55555C)),
    ]
}

/// The chosen accent, persisted in UserDefaults. Views reading `Palette` redraw automatically.
@Observable
final class ThemeStore {
    static let shared = ThemeStore()

    /// Keep "system" so the app follows the accent the user chose for their Mac.
    static let defaultID = "system"

    /// Brand color stays nil so macOS Multicolor uses the system accent cleanly.
    static let brand: Theme? = nil

    var themeID: String {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(themeID, forKey: "appearance.accent")
            }
        }
    }

    private(set) var macIsMulticolor = ThemeStore.readMulticolor()

    var theme: Theme {
        let chosen = Theme.all.first { $0.id == themeID } ?? Theme.all[0]
        if chosen.id == "system", macIsMulticolor, let brand = Self.brand {
            return Theme(id: "system", name: "System", shades: brand.shades, darkText: brand.darkText)
        }
        return chosen
    }

    private init() {
        themeID = ProcessInfo.processInfo.environment["APP_ACCENT"]
            ?? UserDefaults.standard.string(forKey: "appearance.accent") ?? Self.defaultID
        NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.macIsMulticolor = ThemeStore.readMulticolor() }
        }
    }

    private static func readMulticolor() -> Bool {
        UserDefaults.standard.object(forKey: "AppleAccentColor") == nil
    }
}

/// Accent tokens for views. Never hard-code an accent hex in a view.
enum Palette {
    static var accent: Color { ThemeStore.shared.theme.accent }
    static var accentSoft: Color { ThemeStore.shared.theme.accent.opacity(0.14) }
    static var accentText: Color { ThemeStore.shared.theme.accentText }
    static var onAccent: Color { ThemeStore.shared.theme.onAccent }
}

extension View {
    /// Applies the chosen accent to everything below. Put on every scene's root.
    func themed() -> some View {
        modifier(Themed())
    }
}

private struct Themed: ViewModifier {
    private var store = ThemeStore.shared

    func body(content: Content) -> some View {
        content.tint(store.theme.tint)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(nsColor: NSColor(hex: hex, alpha: alpha))
    }

    /// Four-appearance adaptive color supporting Light, Dark, and Increase Contrast.
    init(
        light: UInt32,
        dark: UInt32,
        highContrastLight: UInt32? = nil,
        highContrastDark: UInt32? = nil,
        lightAlpha: Double = 1.0,
        darkAlpha: Double = 1.0,
        highContrastLightAlpha: Double? = nil,
        highContrastDarkAlpha: Double? = nil
    ) {
        // SwiftUI also resolves colors on its render thread, so this must not be tied to the main actor.
        self.init(nsColor: NSColor(name: nil) { @Sendable appearance in
            switch appearance.bestMatch(from: [
                .aqua,
                .darkAqua,
                .accessibilityHighContrastAqua,
                .accessibilityHighContrastDarkAqua,
            ]) {
            case .darkAqua:
                NSColor(hex: dark, alpha: darkAlpha)
            case .accessibilityHighContrastAqua:
                NSColor(hex: highContrastLight ?? light, alpha: highContrastLightAlpha ?? lightAlpha)
            case .accessibilityHighContrastDarkAqua:
                NSColor(hex: highContrastDark ?? dark, alpha: highContrastDarkAlpha ?? darkAlpha)
            default:
                NSColor(hex: light, alpha: lightAlpha)
            }
        })
    }
}

extension Color {
    /// 18i: a color of Dark Mode only. Light Mode keeps the color of the system, in both contrasts.
    init(system: NSColor, dark: UInt32, highContrastDark: UInt32, darkAlpha: Double = 1.0, highContrastDarkAlpha: Double = 1.0) {
        self.init(nsColor: NSColor(name: nil) { @Sendable appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: NSColor(hex: dark, alpha: darkAlpha)
            case .accessibilityHighContrastDarkAqua: NSColor(hex: highContrastDark, alpha: highContrastDarkAlpha)
            default: system
            }
        })
    }
}

extension NSColor {
    nonisolated convenience init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: CGFloat(alpha)
        )
    }
}

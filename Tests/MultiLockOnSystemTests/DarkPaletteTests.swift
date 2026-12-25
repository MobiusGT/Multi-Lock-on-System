import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// The colors of the workspace in one appearance, as they arrive on the screen.
@Suite("18i Dark palette")
@MainActor
struct DarkPaletteTests {
    private struct RGB: CustomStringConvertible {
        var red, green, blue: Double
        var alpha = 1.0

        func over(_ ground: RGB) -> RGB {
            func mix(_ top: Double, _ below: Double) -> Double { top * alpha + below * (1 - alpha) }
            return RGB(red: mix(red, ground.red), green: mix(green, ground.green), blue: mix(blue, ground.blue))
        }

        /// WCAG 2.1.
        var luminance: Double {
            func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        func contrast(on ground: RGB) -> Double {
            let pair = [over(ground).luminance, ground.luminance].sorted()
            return (pair[1] + 0.05) / (pair[0] + 0.05)
        }

        var hex: [Int] { [red, green, blue].map { Int(($0 * 255).rounded()) } }
        var description: String { "\(hex) α\((alpha * 1_000).rounded() / 1_000)" }

        func isClose(to other: RGB) -> Bool {
            zip(hex, other.hex).allSatisfy { abs($0 - $1) <= 1 } && abs(alpha - other.alpha) < 0.002
        }
    }

    private func resolve(_ color: NSColor, _ name: NSAppearance.Name) throws -> RGB {
        var found: NSColor?
        try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance { found = color.usingColorSpace(.sRGB) }
        let color = try #require(found)
        return RGB(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alphaComponent)
    }

    private func resolve(_ color: Color, _ name: NSAppearance.Name) throws -> RGB { try resolve(NSColor(color), name) }

    private func hex(_ value: UInt32, alpha: Double = 1) -> RGB {
        RGB(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255, alpha: alpha)
    }

    /// Everything that text can stand on, from the canvas up.
    private func grounds(_ name: NSAppearance.Name) throws -> [(name: String, color: RGB)] {
        let canvas = try resolve(Surface.canvas, name)
        func placed(_ color: Color, on ground: RGB) throws -> RGB { try resolve(color, name).over(ground) }
        let card = try placed(Surface.card, on: canvas), sheet = try resolve(Surface.sheet, name)
        return [
            ("canvas", canvas), ("well", try placed(Surface.logBackground, on: card)), ("card", card),
            ("control", try placed(Surface.control, on: card)), ("hover", try placed(Surface.cardHover, on: canvas)),
            ("card on a sheet", try placed(Surface.card, on: sheet)), ("hover on a sheet", try placed(Surface.cardHover, on: sheet)),
        ]
    }

    // `NSAppearance(named:)` answers with the normal contrast for the high-contrast names, so a test sees only these two.
    @Test("Light Mode has the colors it had")
    func light() throws {
        for (token, color) in [(Surface.canvas, NSColor.windowBackgroundColor), (Surface.sheet, .windowBackgroundColor), (Surface.quietText, .tertiaryLabelColor)] {
            #expect(try resolve(token, .aqua).isClose(to: resolve(color, .aqua)))
        }
        let known: [(Color, RGB)] = [
            (Surface.card, hex(0x000000, alpha: 0.035)), (Surface.cardHover, hex(0x000000, alpha: 0.06)),
            (Surface.hairline, hex(0x000000, alpha: 0.10)), (Surface.logBackground, hex(0xF5F6F8)),
        ]
        for (token, color) in known {
            let found = try resolve(token, .aqua)
            #expect(found.isClose(to: color), "\(found)")
        }
        #expect(try resolve(Surface.control, .aqua).alpha == 0, "Tags that are off stay clear")
        #expect(try resolve(Surface.canvas, .aqua).luminance > 0.8)
    }

    @Test("Dark Mode starts at #0F0F0F, and every step up is lighter")
    func ladder() throws {
        let steps = try grounds(.darkAqua)
        let wanted: [UInt32] = [0x0F0F0F, 0x111113, 0x17171A, 0x1D1D21, 0x212126]
        for (step, value) in zip(steps, wanted) { #expect(step.color.isClose(to: hex(value)), "\(step)") }
        #expect(try resolve(Surface.sheet, .darkAqua).isClose(to: steps[3].color))
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0.color.luminance < $1.color.luminance }, "\(steps)")
        // A card on a card is another step up, and its edge is a line of 8 to 10% white.
        let card = steps[2].color
        #expect(try resolve(Surface.card, .darkAqua).over(card).luminance > card.luminance)
        let line = try resolve(Surface.hairline, .darkAqua)
        #expect(line.hex == [255, 255, 255] && (0.08...0.10).contains((line.alpha * 1_000).rounded() / 1_000))
        // A selected row has the accent on it.
        #expect(try resolve(Palette.accentSoft, .darkAqua).over(steps[0].color).luminance > steps[0].color.luminance)
    }

    @Test("Text, times, badges and squiggles are readable on every step")
    func contrast() throws {
        let name = NSAppearance.Name.darkAqua
        let inks: [(String, NSColor)] = [
            ("primary", .labelColor), ("secondary", .secondaryLabelColor), ("quiet", NSColor(Surface.quietText)), ("text box", .controlTextColor),
        ]
        let tones: [StatusTone] = [.ready, .warning, .error, .info, .sign, .opening, .ending, .karaoke]
        for ground in try grounds(name) {
            for (ink, color) in inks {
                let ratio = try resolve(color, name).contrast(on: ground.color)
                #expect(ratio >= 4.5, "\(ink) on \(ground.name): \(ratio)")
            }
            for tone in tones {
                let ink = try resolve(tone.foreground, name), badge = try resolve(tone.fill, name).over(ground.color)
                #expect(ink.contrast(on: ground.color) >= 4.5 && ink.contrast(on: badge) >= 4.5, "\(tone) on \(ground.name)")
            }
            for theme in Theme.all where theme.shades != nil {
                let ratio = try resolve(theme.accentText, name).contrast(on: ground.color)
                #expect(ratio >= 4.5, "\(theme.name) on \(ground.name): \(ratio)")
            }
            // The dots under a word and the line under a comma are drawn, not read.
            for ink in [Surface.danger, Surface.warning] { #expect(try resolve(ink, name).contrast(on: ground.color) >= 3) }
        }
    }

    @Test("18q: OP is indigo, ED pink and karaoke teal, readable and unlike each other and every status", arguments: [NSAppearance.Name.aqua, .darkAqua])
    func songs(_ name: NSAppearance.Name) throws {
        /// The angle on the color wheel: 0 is red, 120 green and 240 blue.
        func hue(_ color: Color) throws -> Double {
            let color = try resolve(color, name)
            return Double(NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).hueComponent) * 360
        }
        func distance(_ one: Double, _ other: Double) -> Double { min(abs(one - other), 360 - abs(one - other)) }
        #expect([LineMark.op, .ed, .karaoke].map(\.tone) == [.opening, .ending, .karaoke])
        #expect([SongSection.op, .ed].map(\.tone) == [.opening, .ending])
        let songs = [Surface.opening, Surface.ending, Surface.karaoke], hues = try songs.map(hue)
        #expect((240...265).contains(hues[0]) && (310...335).contains(hues[1]) && (165...185).contains(hues[2]), "\(hues)")
        // Blue is a selection and Top, and the others are Verified, a lock or a warning, and the trash.
        for other in try [Surface.info, Surface.success, Surface.warning, Surface.danger, Color(hex: 0x0A84FF)].map(hue) {
            #expect(hues.allSatisfy { distance($0, other) >= 20 }, "\(other): \(hues)")
        }
        for tone in [StatusTone.opening, .ending, .karaoke] {
            for ground in try grounds(name) {
                let ink = try resolve(tone.foreground, name), badge = try resolve(tone.fill, name).over(ground.color)
                #expect(ink.contrast(on: ground.color) >= 4.5 && ink.contrast(on: badge) >= 4.5, "\(tone) on \(ground.name): \(ink.contrast(on: badge))")
            }
        }
    }

    @Test("19c: a sign is a violet as far from the indigo of OP as from the pink of ED", arguments: [NSAppearance.Name.aqua, .darkAqua])
    func signs(_ name: NSAppearance.Name) throws {
        /// Where a color is for the eye (CIELAB). From 25 on, two small marks are told apart at a glance.
        func lab(_ color: Color) throws -> [Double] {
            let color = try resolve(color, name)
            let (r, g, b) = (linear(color.red), linear(color.green), linear(color.blue))
            let white = [(0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505, 0.2126 * r + 0.7152 * g + 0.0722 * b, (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.0888]
            let part = white.map { $0 > 0.008856 ? cbrt($0) : 7.787 * $0 + 16.0 / 116 }
            return [116 * part[1] - 16, 500 * (part[0] - part[1]), 200 * (part[1] - part[2])]
        }
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        func distance(_ one: Color, _ other: Color) throws -> Double {
            sqrt(zip(try lab(one), try lab(other)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +))
        }
        #expect(LineMark.sign(comment: "").tone == .sign)
        for other in [Surface.opening, Surface.ending, Surface.karaoke, Surface.info, Surface.danger] {
            let apart = try distance(Surface.sign, other)
            #expect(apart >= 25, "\(apart)")
        }
        #expect(try distance(Surface.track4Ink, Surface.opening) < 25, "The violet that signs had was too close")
        for ground in try grounds(name) {
            let ink = try resolve(Surface.sign, name), badge = try resolve(Surface.signFill, name).over(ground.color)
            #expect(ink.contrast(on: ground.color) >= 4.5 && ink.contrast(on: badge) >= 4.5, "\(ground.name): \(ink.contrast(on: badge))")
        }
    }

    @Test("Pages and sheets get their canvas in Dark Mode only")
    func canvas() throws {
        func corner(_ scheme: ColorScheme, isSheet: Bool = false) throws -> NSColor {
            let content = Color.clear.frame(width: 40, height: 40)
            let view = NSHostingView(rootView: Group {
                if isSheet { content.sheetCanvas() } else { content.workspaceCanvas() }
            }.environment(\.colorScheme, scheme))
            view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            view.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
            view.layoutSubtreeIfNeeded()
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            return try #require(picture.colorAt(x: 5, y: 5)?.usingColorSpace(.sRGB))
        }
        let page = try corner(.dark), sheet = try corner(.dark, isSheet: true)
        #expect(page.alphaComponent > 0.99 && abs(page.redComponent * 255 - 15) < 3, "\(page)")
        #expect(sheet.alphaComponent > 0.99 && sheet.redComponent > page.redComponent + 0.03, "\(sheet)")
        for isSheet in [true, false] { #expect(try corner(.light, isSheet: isSheet).alphaComponent < 0.01, "The background of the system shows") }
    }
}

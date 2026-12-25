import CoreGraphics
import Foundation

// MARK: - Color

/// An ASS colour in `&HAABBGGRR` byte order. `alpha` follows ASS: `0x00` is fully opaque and
/// `0xFF` fully transparent. UI code converts through `cgColor` / `init(cgColor:)` (sRGB).
public struct ASSColor: Hashable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 0x00) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let solidWhite = ASSColor(red: 0xFF, green: 0xFF, blue: 0xFF)
    public static let solidBlack = ASSColor(red: 0x00, green: 0x00, blue: 0x00)
    /// The conventional `SecondaryColour` (`&H000000FF`) used for karaoke fills.
    public static let karaokeRed = ASSColor(red: 0xFF, green: 0x00, blue: 0x00)

    /// Deterministic `[V4+ Styles]` notation, e.g. `&H00FFFFFF`.
    public var assHex: String {
        String(format: "&H%02X%02X%02X%02X", alpha, blue, green, red)
    }

    /// Override-tag notation without alpha, e.g. `&HFFFFFF&` for `\c`.
    public var overrideTagHex: String {
        String(format: "&H%02X%02X%02X&", blue, green, red)
    }

    /// Strictly parses `&HAABBGGRR` or `&HBBGGRR` (opaque), with an optional trailing `&`.
    /// Rejects missing prefixes, non-ASCII or non-hex digits and any other length.
    public init?(assHex raw: String) {
        var text = Substring(raw.trimmingCharacters(in: .whitespaces))
        guard text.first == "&" else { return nil }
        text = text.dropFirst()
        guard let marker = text.first, marker == "H" || marker == "h" else { return nil }
        text = text.dropFirst()
        if text.last == "&" { text = text.dropLast() }
        guard text.count == 6 || text.count == 8,
              text.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt32(text, radix: 16)
        else { return nil }
        alpha = text.count == 8 ? UInt8(truncatingIfNeeded: value >> 24) : 0x00
        blue = UInt8(truncatingIfNeeded: value >> 16)
        green = UInt8(truncatingIfNeeded: value >> 8)
        red = UInt8(truncatingIfNeeded: value)
    }

    /// `1.0` when fully opaque (`alpha == 0x00`).
    public var opacity: Double { 1.0 - Double(alpha) / 255.0 }

    public var cgColor: CGColor {
        CGColor(
            srgbRed: CGFloat(red) / 255.0,
            green: CGFloat(green) / 255.0,
            blue: CGFloat(blue) / 255.0,
            alpha: CGFloat(opacity)
        )
    }

    /// Converts any colour space to sRGB. Extended-range components are clamped to one byte.
    public init(cgColor: CGColor) {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)
        let converted = sRGB.flatMap { cgColor.converted(to: $0, intent: .defaultIntent, options: nil) } ?? cgColor
        let components = converted.components ?? []
        let rgb: [CGFloat]
        if converted.colorSpace?.model == .monochrome, let gray = components.first {
            rgb = [gray, gray, gray]
        } else if components.count >= 3 {
            rgb = Array(components.prefix(3))
        } else {
            rgb = [0, 0, 0]
        }
        func byte(_ value: CGFloat) -> UInt8 { UInt8(clamping: Int((min(max(value, 0), 1) * 255).rounded())) }
        self.init(
            red: byte(rgb[0]),
            green: byte(rgb[1]),
            blue: byte(rgb[2]),
            alpha: byte(1 - min(max(converted.alpha, 0), 1))
        )
    }
}

/// Encoded as its `&HAABBGGRR` string so bundles stay readable and malformed values are rejected.
extension ASSColor: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let color = ASSColor(assHex: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ASS colour \(text)")
        }
        self = color
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(assHex)
    }
}

// MARK: - Style Definition

/// The four styles Multi Lock-on System writes to `[V4+ Styles]`.
public enum ASSStyleRole: String, CaseIterable, Codable, Identifiable, Sendable {
    case `default`
    case top
    case secondary
    case typeset

    public var id: String { rawValue }

    /// The `Name` written to `[V4+ Styles]` and `Dialogue:` events.
    public var styleName: String {
        switch self {
        case .default: "Default"
        case .top: "Top"
        case .secondary: "Secondary"
        case .typeset: "Typeset"
        }
    }

    public var title: String {
        switch self {
        case .default: "Default"
        case .top: "Top (\\an8)"
        case .secondary: "Secondary"
        case .typeset: "Typeset"
        }
    }
}

/// One editable `[V4+ Styles]` entry, authored at the 1080p reference `PlayRes` and scaled on export.
public struct ASSStyleDefinition: Hashable, Sendable {
    public static let fontSizeRange: ClosedRange<Double> = 8...200
    public static let outlineRange: ClosedRange<Double> = 0...12
    public static let shadowRange: ClosedRange<Double> = 0...12
    public static let blurRange: ClosedRange<Double> = 0...10
    public static let marginRange: ClosedRange<Int> = 0...600
    public static let alignmentRange: ClosedRange<Int> = 1...9
    public static let fallbackFontName = "Arial"

    public var fontName: String
    public var fontSize: Double
    public var bold: Bool
    public var italic: Bool
    public var primaryColor: ASSColor
    public var secondaryColor: ASSColor
    public var outlineColor: ASSColor
    /// Shadow colour (`BackColour`).
    public var backColor: ASSColor
    public var outlineWidth: Double
    public var shadowDepth: Double
    /// Default `\blur` written into this style's events; `0` omits the tag.
    public var blur: Double
    public var marginL: Int
    public var marginR: Int
    public var marginV: Int
    /// Numpad alignment (`\an1`–`\an9`).
    public var alignment: Int

    public init(
        fontName: String,
        fontSize: Double,
        bold: Bool = false,
        italic: Bool = false,
        primaryColor: ASSColor = .solidWhite,
        secondaryColor: ASSColor = .karaokeRed,
        outlineColor: ASSColor = .solidBlack,
        backColor: ASSColor = ASSColor(red: 0, green: 0, blue: 0, alpha: 0x80),
        outlineWidth: Double = 2,
        shadowDepth: Double = 1,
        blur: Double = 0,
        marginL: Int = 64,
        marginR: Int = 64,
        marginV: Int = 36,
        alignment: Int = 2
    ) {
        self.fontName = fontName
        self.fontSize = fontSize
        self.bold = bold
        self.italic = italic
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.outlineColor = outlineColor
        self.backColor = backColor
        self.outlineWidth = outlineWidth
        self.shadowDepth = shadowDepth
        self.blur = blur
        self.marginL = marginL
        self.marginR = marginR
        self.marginV = marginV
        self.alignment = alignment
        clamp()
    }

    /// Keeps every numeric field inside the ranges a renderer and the editor accept.
    public mutating func clamp() {
        fontSize = Self.rounded(fontSize.clamped(to: Self.fontSizeRange))
        outlineWidth = Self.rounded(outlineWidth.clamped(to: Self.outlineRange))
        shadowDepth = Self.rounded(shadowDepth.clamped(to: Self.shadowRange))
        blur = Self.rounded(blur.clamped(to: Self.blurRange))
        marginL = marginL.clamped(to: Self.marginRange)
        marginR = marginR.clamped(to: Self.marginRange)
        marginV = marginV.clamped(to: Self.marginRange)
        alignment = alignment.clamped(to: Self.alignmentRange)
    }

    /// The family written to `Fontname`: no commas or control characters; empty falls back to Arial.
    /// A leading `@` (vertical CJK font) is kept.
    public var sanitizedFontName: String {
        let cleaned = fontName
            .components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
            .joined(separator: " ")
            .replacingOccurrences(of: ",", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? Self.fallbackFontName : cleaned
    }

    /// `Style:` line for `name`, scaling sizes, borders and margins from 1080p by `scale`.
    public func styleLine(name: String, scale: Double = 1) -> String {
        let scale = scale.isFinite && scale > 0 ? scale : 1
        func margin(_ value: Int) -> Int { max(0, Int((Double(value) * scale).rounded())) }
        let fields: [String] = [
            name,
            sanitizedFontName,
            ASSNumber.format(fontSize * scale),
            primaryColor.assHex,
            secondaryColor.assHex,
            outlineColor.assHex,
            backColor.assHex,
            bold ? "-1" : "0",
            italic ? "-1" : "0",
            "0", "0", "100", "100", "0", "0", "1",
            ASSNumber.format(outlineWidth * scale),
            ASSNumber.format(shadowDepth * scale),
            "\(alignment)",
            "\(margin(marginL))",
            "\(margin(marginR))",
            "\(margin(marginV))",
            "1",
        ]
        return "Style: " + fields.joined(separator: ",")
    }

    /// `\blur` override for this style's events, or nil when `blur` is `0`.
    public func blurTag(scale: Double = 1) -> String? {
        let value = blur * (scale.isFinite && scale > 0 ? scale : 1)
        guard value >= 0.005 else { return nil }
        return "\\blur\(ASSNumber.format(value))"
    }

    private static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}

extension ASSStyleDefinition: Codable {
    private enum CodingKeys: String, CodingKey {
        case fontName, fontSize, bold, italic, primaryColor, secondaryColor, outlineColor, backColor
        case outlineWidth, shadowDepth, blur, marginL, marginR, marginV, alignment
    }

    /// Tolerant of missing optional fields; every value is clamped so imported bundles stay valid.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            fontName: try c.decode(String.self, forKey: .fontName),
            fontSize: try c.decode(Double.self, forKey: .fontSize),
            bold: try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false,
            italic: try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false,
            primaryColor: try c.decodeIfPresent(ASSColor.self, forKey: .primaryColor) ?? .solidWhite,
            secondaryColor: try c.decodeIfPresent(ASSColor.self, forKey: .secondaryColor) ?? .karaokeRed,
            outlineColor: try c.decodeIfPresent(ASSColor.self, forKey: .outlineColor) ?? .solidBlack,
            backColor: try c.decodeIfPresent(ASSColor.self, forKey: .backColor)
                ?? ASSColor(red: 0, green: 0, blue: 0, alpha: 0x80),
            outlineWidth: try c.decodeIfPresent(Double.self, forKey: .outlineWidth) ?? 2,
            shadowDepth: try c.decodeIfPresent(Double.self, forKey: .shadowDepth) ?? 1,
            blur: try c.decodeIfPresent(Double.self, forKey: .blur) ?? 0,
            marginL: try c.decodeIfPresent(Int.self, forKey: .marginL) ?? 64,
            marginR: try c.decodeIfPresent(Int.self, forKey: .marginR) ?? 64,
            marginV: try c.decodeIfPresent(Int.self, forKey: .marginV) ?? 36,
            alignment: try c.decodeIfPresent(Int.self, forKey: .alignment) ?? 2
        )
    }
}

// MARK: - Show Preset Profile

/// Per-show ASS typography for the `Default`, `Top`, `Secondary` and `Typeset` styles.
/// Export-only: it never feeds a Stage 1–3.5 cache fingerprint.
public struct ShowPresetASSStyleProfile: Codable, Hashable, Sendable {
    public static let referencePlayResX = 1920
    public static let referencePlayResY = 1080

    public var defaultStyle: ASSStyleDefinition
    public var topStyle: ASSStyleDefinition
    public var secondaryStyle: ASSStyleDefinition
    public var typesetStyle: ASSStyleDefinition
    /// The starter the profile was created from (`ASSStyleStarterPreset.rawValue`), kept after edits.
    public var starterPresetID: String?

    public init(
        defaultStyle: ASSStyleDefinition,
        topStyle: ASSStyleDefinition,
        secondaryStyle: ASSStyleDefinition,
        typesetStyle: ASSStyleDefinition,
        starterPresetID: String? = nil
    ) {
        self.defaultStyle = defaultStyle
        self.topStyle = topStyle
        self.secondaryStyle = secondaryStyle
        self.typesetStyle = typesetStyle
        self.starterPresetID = starterPresetID
    }

    public subscript(role: ASSStyleRole) -> ASSStyleDefinition {
        get {
            switch role {
            case .default: defaultStyle
            case .top: topStyle
            case .secondary: secondaryStyle
            case .typeset: typesetStyle
            }
        }
        set {
            switch role {
            case .default: defaultStyle = newValue
            case .top: topStyle = newValue
            case .secondary: secondaryStyle = newValue
            case .typeset: typesetStyle = newValue
            }
        }
    }

    public var starterPreset: ASSStyleStarterPreset? {
        starterPresetID.flatMap(ASSStyleStarterPreset.init(rawValue:))
    }

    /// True when the styles still match the starter they came from.
    public var matchesStarterPreset: Bool {
        guard let starter = starterPreset else { return false }
        return ASSStyleRole.allCases.allSatisfy { self[$0] == starter.profile[$0] }
    }

    /// Distinct `Fontname` families in style order.
    public var fontFamilies: [String] {
        var seen = Set<String>()
        return ASSStyleRole.allCases.map { self[$0].sanitizedFontName }.filter { seen.insert($0.lowercased()).inserted }
    }

    public static func scale(forPlayResY playResY: Int) -> Double {
        Double(max(1, playResY)) / Double(referencePlayResY)
    }

    /// `[V4+ Styles]` lines in the legacy export order: Default, Top, Typeset, Secondary.
    public func styleLines(playResY: Int) -> [String] {
        let scale = Self.scale(forPlayResY: playResY)
        return [ASSStyleRole.default, .top, .typeset, .secondary].map { self[$0].styleLine(name: $0.styleName, scale: scale) }
    }

    public func blurTag(for role: ASSStyleRole, playResY: Int) -> String? {
        self[role].blurTag(scale: Self.scale(forPlayResY: playResY))
    }

    /// Mirrors the built-in exporter styles at 1080p so the editor starts from what exports today.
    public static func mlsDefault(from options: ASSStyleOptions = .default) -> ShowPresetASSStyleProfile {
        let size = Double(options.assFontSize)
        let base = ASSStyleDefinition(
            fontName: options.assFontName,
            fontSize: size,
            outlineWidth: options.assOutlineWidth,
            shadowDepth: options.assShadowDepth,
            marginL: 64,
            marginR: 64,
            marginV: options.assMarginV
        )
        var top = base
        top.fontSize = (size * 0.90).rounded()
        top.alignment = 8
        var typeset = base
        typeset.fontSize = (size * 0.86).rounded()
        typeset.bold = true
        typeset.backColor = ASSColor(red: 0, green: 0, blue: 0, alpha: 0x64)
        typeset.shadowDepth = 0
        typeset.alignment = 5
        var secondary = base
        secondary.primaryColor = ASSColor(red: 0xFF, green: 0xF4, blue: 0xE8)
        secondary.marginV = options.assMarginV + options.assFontSize + 16
        return ShowPresetASSStyleProfile(defaultStyle: base, topStyle: top, secondaryStyle: secondary, typesetStyle: typeset)
    }

    // MARK: Sample Preview

    /// The preview lines shared by `renderSamplePreviewASS` and the app's Core Text fallback, in render order.
    /// Untagged lines share one layer so bottom-aligned lines stack the way libass resolves collisions.
    public static func sampleEvents(includeTypesetSample: Bool = false) -> [ASSSampleEvent] {
        var events = [
            ASSSampleEvent(role: .default, text: "Regular dialogue sits on the bottom line."),
            ASSSampleEvent(role: .default, text: "An italic thought, softly set apart.", italic: true),
            ASSSampleEvent(role: .secondary, name: "Speaker2", text: "A second speaker overlaps right here!"),
            ASSSampleEvent(role: .top, text: "Top line clears on-screen text.", alignmentOverride: 8),
        ]
        if includeTypesetSample {
            events.append(ASSSampleEvent(role: .typeset, name: "sign", text: "STATION EXIT", isCentered: true))
        }
        return events
    }

    /// A short sample script with Regular, Italic, Dual-Speaker `Secondary` and Top `\an8` cues that stay
    /// on screen for the whole timeline, so any paused frame shows them. `includeTypesetSample` adds a
    /// centred `Typeset` sign while that role is being edited.
    public func renderSamplePreviewASS(
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY,
        includeTypesetSample: Bool = false
    ) -> String {
        let width = max(320, playResX)
        let height = max(240, playResY)
        var lines = [
            "[Script Info]",
            "; ASS Typography preview generated by Multi Lock-on System",
            "Title: ASS Typography Preview",
            "ScriptType: v4.00+",
            "WrapStyle: 0",
            "ScaledBorderAndShadow: yes",
            "YCbCr Matrix: TV.709",
            "PlayResX: \(width)",
            "PlayResY: \(height)",
            "LayoutResX: \(width)",
            "LayoutResY: \(height)",
            "",
            "[V4+ Styles]",
            ASSExporter.styleFormatLine,
        ]
        lines += styleLines(playResY: height)
        lines += ["", "[Events]", ASSExporter.eventFormatLine]
        for event in Self.sampleEvents(includeTypesetSample: includeTypesetSample) {
            var tags = [blurTag(for: event.role, playResY: height)].compactMap { $0 }
            if event.isCentered {
                tags += ["\\an5", "\\pos(\(width / 2),\(height / 2))"]
            } else if let alignment = event.alignmentOverride {
                tags.append("\\an\(alignment)")
            }
            if event.italic { tags.append("\\i1") }
            let prefix = tags.isEmpty ? "" : "{\(tags.joined())}"
            let layer = event.isCentered ? 1 : 0
            lines.append(
                "Dialogue: \(layer),0:00:00.00,9:59:59.99,\(event.role.styleName),\(event.name),0,0,0,,\(prefix)\(event.text)"
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// One line of the typography preview.
public struct ASSSampleEvent: Hashable, Sendable {
    public var role: ASSStyleRole
    public var name: String
    public var text: String
    public var italic: Bool
    public var alignmentOverride: Int?
    /// Centred with `\an5\pos(...)` on its own layer, so it never collides with dialogue.
    public var isCentered: Bool

    public init(
        role: ASSStyleRole,
        name: String = "",
        text: String,
        italic: Bool = false,
        alignmentOverride: Int? = nil,
        isCentered: Bool = false
    ) {
        self.role = role
        self.name = name
        self.text = text
        self.italic = italic
        self.alignmentOverride = alignmentOverride
        self.isCentered = isCentered
    }
}

// MARK: - Starter Presets

/// One-click starting points. Fonts that are not installed fall back in the renderer; the editor warns.
public enum ASSStyleStarterPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case classicFansub
    case cleanStreaming
    case bluRaySerif

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classicFansub: "Classic Fansub"
        case .cleanStreaming: "Clean Streaming"
        case .bluRaySerif: "Blu-ray Serif"
        }
    }

    public var summary: String {
        switch self {
        case .classicFansub:
            "Bold white Gandhi Sans with a solid black outline, soft shadow and slight blur."
        case .cleanStreaming:
            "Neutral Helvetica Neue with a crisp thin outline, subtle shadow and no blur."
        case .bluRaySerif:
            "Warm off-white Georgia serif with a refined outline, soft shadow and slight blur."
        }
    }

    /// Shown when the starter's primary family is not installed.
    public var fontFallbackNote: String {
        switch self {
        case .classicFansub:
            "Gandhi Sans is a free download. Until it is installed, players substitute a default sans-serif."
        case .cleanStreaming:
            "Helvetica Neue ships with macOS. Swap in SF Pro if it is installed."
        case .bluRaySerif:
            "Georgia ships with macOS. Hiragino Mincho ProN covers Japanese glyphs."
        }
    }

    public var profile: ShowPresetASSStyleProfile {
        switch self {
        case .classicFansub:
            let base = ASSStyleDefinition(
                fontName: "Gandhi Sans", fontSize: 64, bold: true,
                backColor: ASSColor(red: 0, green: 0, blue: 0, alpha: 0x80),
                outlineWidth: 2.4, shadowDepth: 1.2, blur: 0.6, // grid: ok ASS outline thickness, not layout
                marginL: 72, marginR: 72, marginV: 40
            )
            return Self.profile(base: base, secondaryInk: ASSColor(red: 0xFF, green: 0xF0, blue: 0xC8),
                                typesetSize: 54, starter: self)
        case .cleanStreaming:
            let base = ASSStyleDefinition(
                fontName: "Helvetica Neue", fontSize: 60,
                backColor: ASSColor(red: 0, green: 0, blue: 0, alpha: 0xA0),
                outlineWidth: 1.6, shadowDepth: 0.8, blur: 0, // grid: ok ASS outline thickness, not layout
                marginL: 96, marginR: 96, marginV: 48
            )
            return Self.profile(base: base, secondaryInk: ASSColor(red: 0xE6, green: 0xF0, blue: 0xFF),
                                typesetSize: 50, starter: self)
        case .bluRaySerif:
            let base = ASSStyleDefinition(
                fontName: "Georgia", fontSize: 64,
                primaryColor: ASSColor(red: 0xF5, green: 0xEF, blue: 0xE0),
                outlineColor: ASSColor(red: 0x1A, green: 0x14, blue: 0x10),
                backColor: ASSColor(red: 0, green: 0, blue: 0, alpha: 0x90),
                outlineWidth: 2.0, shadowDepth: 1.0, blur: 0.5,
                marginL: 80, marginR: 80, marginV: 44
            )
            return Self.profile(base: base, secondaryInk: ASSColor(red: 0xF0, green: 0xE0, blue: 0xB8),
                                typesetSize: 54, starter: self)
        }
    }

    private static func profile(
        base: ASSStyleDefinition,
        secondaryInk: ASSColor,
        typesetSize: Double,
        starter: ASSStyleStarterPreset
    ) -> ShowPresetASSStyleProfile {
        var top = base
        top.alignment = 8
        var secondary = base
        secondary.primaryColor = secondaryInk
        secondary.marginV = base.marginV + Int(base.fontSize.rounded()) + 16
        var typeset = base
        typeset.fontSize = typesetSize
        typeset.bold = true
        typeset.shadowDepth = 0
        typeset.alignment = 5
        return ShowPresetASSStyleProfile(
            defaultStyle: base, topStyle: top, secondaryStyle: secondary, typesetStyle: typeset,
            starterPresetID: starter.rawValue
        )
    }
}

// MARK: - Speaker-Aware Dialogue Style Override (12-20b-1)

/// Optional per-character ASS dialogue style overrides layered over the show's base `Default` style.
/// Export-only: updates `MasteringFingerprint` when edited, never invalidates Stage 1–3.5 extraction caches.
public struct CharacterDialogueStyleOverride: Hashable, Equatable, Sendable {
    /// Optional primary text fill color (`#RRGGBB` or `&HAABBGGRR`). `nil` inherits the show's `Default` style.
    public var primaryColorHex: String?
    /// Optional outline/border color (`#RRGGBB` or `&HAABBGGRR`). `nil` inherits the show's `Default` style.
    public var outlineColorHex: String?
    /// Optional font family override. `nil` inherits the show's `Default` style.
    public var fontName: String?
    /// Optional italic override (`true`/`false`). `nil` inherits the show's `Default` style.
    public var isItalic: Bool?
    /// Optional bold override (`true`/`false`). `nil` inherits the show's `Default` style.
    public var isBold: Bool?

    public init(
        primaryColorHex: String? = nil,
        outlineColorHex: String? = nil,
        fontName: String? = nil,
        isItalic: Bool? = nil,
        isBold: Bool? = nil
    ) {
        self.primaryColorHex = Self.normalizedHex(primaryColorHex)
        self.outlineColorHex = Self.normalizedHex(outlineColorHex)
        self.fontName = Self.sanitizedFontName(fontName)
        self.isItalic = isItalic
        self.isBold = isBold
    }

    /// True when no override field is set.
    public var isEmpty: Bool {
        primaryColorHex == nil
            && outlineColorHex == nil
            && fontName == nil
            && isItalic == nil
            && isBold == nil
    }

    public var primaryColor: ASSColor? { Self.parseColor(primaryColorHex) }
    public var outlineColor: ASSColor? { Self.parseColor(outlineColorHex) }

    /// Produces a resolved `ASSStyleDefinition` by applying non-nil fields over `base`.
    public func resolvedStyleDefinition(over base: ASSStyleDefinition) -> ASSStyleDefinition {
        var resolved = base
        if let font = Self.sanitizedFontName(fontName) {
            resolved.fontName = font
        }
        if let primary = primaryColor {
            resolved.primaryColor = primary
        }
        if let outline = outlineColor {
            resolved.outlineColor = outline
        }
        if let isBold {
            resolved.bold = isBold
        }
        if let isItalic {
            resolved.italic = isItalic
        }
        resolved.clamp()
        return resolved
    }

    /// Deterministic sanitized ASS `[V4+ Styles]` name (e.g. `Speaker_Haru_Sato`), strictly stripping
    /// ASS delimiters (`,`, `{`, `}`, `;`), newlines, and control characters.
    public static func sanitizedASSStyleName(forCharacterName raw: String) -> String {
        let stripped = raw
            .components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
            .joined(separator: " ")
        var scalars = String.UnicodeScalarView()
        var lastWasUnderscore = false
        for scalar in stripped.unicodeScalars {
            if scalar == "," || scalar == "{" || scalar == "}" || scalar == ";" || scalar == "\\" {
                continue
            }
            if CharacterSet.alphanumerics.contains(scalar) {
                scalars.append(scalar)
                lastWasUnderscore = false
            } else if !lastWasUnderscore {
                scalars.append("_")
                lastWasUnderscore = true
            }
        }
        var token = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if token.count > 48 {
            token = String(token.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        }
        return token.isEmpty ? "Speaker_Custom" : "Speaker_\(token)"
    }

    /// Parses `#RRGGBB`, `RRGGBB`, or `&HAABBGGRR`/`&HBBGGRR` into an `ASSColor`.
    public static func parseColor(_ raw: String?) -> ASSColor? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("&") {
            return ASSColor(assHex: trimmed)
        }
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard hex.count == 6,
              hex.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt32(hex, radix: 16)
        else { return nil }
        return ASSColor(
            red: UInt8((value >> 16) & 0xFF),
            green: UInt8((value >> 8) & 0xFF),
            blue: UInt8(value & 0xFF),
            alpha: 0x00
        )
    }

    /// Normalizes a color string to `#RRGGBB` (when opaque) or `&HAABBGGRR` (when translucent), or `nil` if invalid.
    public static func normalizedHex(_ raw: String?) -> String? {
        guard let color = parseColor(raw) else { return nil }
        return hexString(from: color)
    }

    /// Formats an `ASSColor` as `#RRGGBB` when opaque, or `&HAABBGGRR` when translucent.
    public static func hexString(from color: ASSColor) -> String {
        if color.alpha == 0x00 {
            return String(format: "#%02X%02X%02X", color.red, color.green, color.blue)
        }
        return color.assHex
    }

    /// Strips control characters, newlines, and ASS commas from an optional font family override.
    public static func sanitizedFontName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
            .joined(separator: " ")
            .replacingOccurrences(of: ",", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : cleaned
    }
}

extension CharacterDialogueStyleOverride: Codable {
    private enum CodingKeys: String, CodingKey {
        case primaryColorHex, outlineColorHex, fontName, isItalic, isBold
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            primaryColorHex: try c.decodeIfPresent(String.self, forKey: .primaryColorHex),
            outlineColorHex: try c.decodeIfPresent(String.self, forKey: .outlineColorHex),
            fontName: try c.decodeIfPresent(String.self, forKey: .fontName),
            isItalic: try c.decodeIfPresent(Bool.self, forKey: .isItalic),
            isBold: try c.decodeIfPresent(Bool.self, forKey: .isBold)
        )
    }
}

// MARK: - Helpers

/// Locale-independent ASS number formatting: at most two decimals, no trailing zeros (`2.4`, `48`).
public enum ASSNumber {
    private static let powers: [Double] = [1, 10, 100, 1_000, 10_000, 100_000, 1_000_000]

    /// 19k: an animated line has thousands of these, so the digits are written straight into the text. It is what `String(format:locale:)`
    /// writes, to the last byte. With a locale that is not what `printf` does: it rounds the shortest decimal of the number, and a half of
    /// that goes to the even digit, so 0.015 is 0.02 and 0.005 is 0.
    public static func format(_ value: Double, maxFractionDigits: Int = 2) -> String {
        guard value.isFinite else { return "0" }
        let digits = max(0, maxFractionDigits)
        guard digits < powers.count else { return printed(value, digits) }
        let power = powers[digits], scaled = value.magnitude * power
        // Up to here a half has 15 digits, and no other decimal of that length is the same number.
        guard scaled < 1e14 else { return printed(value, digits) }
        var whole = scaled.rounded(.down)
        // The division gives the number that is closest to the half, so this is the half itself, or on the same side of it.
        let half = (whole * 10 + 5) / (power * 10)
        if value.magnitude > half || value.magnitude == half && !whole.truncatingRemainder(dividingBy: 2).isZero { whole += 1 }
        var number = UInt64(whole), places = digits
        guard number != 0 else { return "0" }
        while places > 0, number.isMultiple(of: 10) { (number, places) = (number / 10, places - 1) }
        return String(unsafeUninitializedCapacity: 24) { text in
            // From the last digit to the first one, and then to the start of the text.
            var start = 24, written = 0
            func add(_ byte: UInt8) {
                start -= 1
                text[start] = byte
            }
            while number > 0 || written <= places {
                if written == places, places > 0 { add(UInt8(ascii: ".")) }
                add(UInt8(ascii: "0") + UInt8(number % 10))
                (number, written) = (number / 10, written + 1)
            }
            if value < 0 { add(UInt8(ascii: "-")) }
            for place in start..<24 { text[place - start] = text[place] }
            return 24 - start
        }
    }

    /// The long way, as it was before 19k. Numbers that no script has still go here.
    static func printed(_ value: Double, _ digits: Int) -> String {
        let fixed = String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
        guard fixed.contains(".") else { return fixed == "-0" ? "0" : fixed }
        var trimmed = Substring(fixed)
        while trimmed.last == "0" { trimmed = trimmed.dropLast() }
        if trimmed.last == "." { trimmed = trimmed.dropLast() }
        return trimmed == "-0" || trimmed.isEmpty ? "0" : String(trimmed)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

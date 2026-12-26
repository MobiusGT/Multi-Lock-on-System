import CoreGraphics
import CoreText
import Foundation

// MARK: - 12-21b CoreText Rendered Pixel-Width Measurement Engine

/// Typography & canvas geometry parameters used by `RenderedWidthMeasureEngine`.
/// Pure value type; works headlessly off `@MainActor` with zero `NSWindow` dependencies.
public struct RenderedWidthMeasureConfig: Equatable, Hashable, Sendable {
    public var fontName: String
    public var fontSize: Double
    public var bold: Bool
    public var italic: Bool
    public var playResX: Int
    public var playResY: Int
    public var marginL: Int
    public var marginR: Int
    /// ASS `ScaleX` percentage (`100` = 100%).
    public var scaleX: Double
    /// ASS `Spacing` extra tracking in script pixels (`0` = default).
    public var spacing: Double
    /// 19d-3a: `LayoutResX` and `LayoutResY`, or the size of the video for a script without them. 0 is the same shape as `PlayRes`.
    public var layoutResX: Int
    public var layoutResY: Int

    public init(
        fontName: String,
        fontSize: Double,
        bold: Bool = false,
        italic: Bool = false,
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY,
        marginL: Int = 64,
        marginR: Int = 64,
        scaleX: Double = 100.0,
        spacing: Double = 0.0,
        layoutResX: Int = 0,
        layoutResY: Int = 0
    ) {
        self.fontName = fontName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ASSStyleDefinition.fallbackFontName
            : fontName
        self.fontSize = max(8.0, fontSize.isFinite ? fontSize : 48.0)
        self.bold = bold
        self.italic = italic
        self.playResX = max(320, playResX)
        self.playResY = max(240, playResY)
        self.marginL = max(0, marginL)
        self.marginR = max(0, marginR)
        self.scaleX = (scaleX.isFinite && scaleX > 1.0) ? scaleX : 100.0
        self.spacing = spacing.isFinite ? spacing : 0.0
        self.layoutResX = max(0, layoutResX)
        self.layoutResY = max(0, layoutResY)
    }

    public init(
        style: ASSStyleDefinition,
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY,
        scaleX: Double = 100.0,
        spacing: Double = 0.0
    ) {
        let scale = ShowPresetASSStyleProfile.scale(forPlayResY: playResY)
        self.init(
            fontName: style.sanitizedFontName,
            fontSize: style.fontSize * scale,
            bold: style.bold,
            italic: style.italic,
            playResX: playResX,
            playResY: playResY,
            marginL: max(0, Int((Double(style.marginL) * scale).rounded())),
            marginR: max(0, Int((Double(style.marginR) * scale).rounded())),
            scaleX: scaleX,
            spacing: spacing * scale
        )
    }

    public init(
        profile: ShowPresetASSStyleProfile,
        role: ASSStyleRole = .default,
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY,
        scaleX: Double = 100.0,
        spacing: Double = 0.0
    ) {
        self.init(
            style: profile[role],
            playResX: playResX,
            playResY: playResY,
            scaleX: scaleX,
            spacing: spacing
        )
    }

    /// 19d-3a: libass keeps letters in their shape on the layout, so in a script of another shape they are this much wider in its
    /// pixels. A 4:3 script over a 16:9 video has narrower letters: 0.75.
    public var layoutStretch: Double { Self.layoutStretch(playRes: (playResX, playResY), layoutRes: (layoutResX, layoutResY)) }

    static func layoutStretch(playRes: (x: Int, y: Int), layoutRes: (x: Int, y: Int)) -> Double {
        guard playRes.x > 0, playRes.y > 0, layoutRes.x > 0, layoutRes.y > 0 else { return 1 }
        return Double(playRes.x) * Double(layoutRes.y) / (Double(playRes.y) * Double(layoutRes.x))
    }

    /// Safe horizontal text box width in script pixels (`PlayResX - MarginL - MarginR`).
    public var availableSafeWidthPx: Double {
        max(1.0, Double(playResX - marginL - marginR))
    }
}

/// Measured rendered width for a single visible subtitle line.
public struct RenderedLineWidthMeasurement: Equatable, Sendable {
    public var lineIndex: Int
    public var visibleText: String
    public var renderedWidthPx: Double
    public var availableSafeWidthPx: Double
    public var widthUtilizationFraction: Double
    public var exceedsRenderedWidth: Bool

    /// 1-based line number for UI hints.
    public var displayLineNumber: Int { lineIndex + 1 }

    /// Concise overflow hint when the line exceeds `100%` of safe width (e.g., `"Line 1: 108% of safe width"`).
    public var overflowHint: String? {
        guard exceedsRenderedWidth else { return nil }
        let percent = max(101, Int((widthUtilizationFraction * 100.0).rounded()))
        return "Line \(displayLineNumber): \(percent)% of safe width"
    }

    public init(
        lineIndex: Int,
        visibleText: String,
        renderedWidthPx: Double,
        availableSafeWidthPx: Double
    ) {
        let safe = max(1.0, availableSafeWidthPx)
        let width = max(0.0, renderedWidthPx.isFinite ? renderedWidthPx : 0.0)
        self.lineIndex = lineIndex
        self.visibleText = visibleText
        self.renderedWidthPx = width
        self.availableSafeWidthPx = safe
        self.widthUtilizationFraction = width / safe
        self.exceedsRenderedWidth = width > safe
    }
}

/// Full rendered pixel-width report across every visual line of one subtitle cue.
public struct RenderedCueWidthReport: Equatable, Sendable {
    public var lines: [RenderedLineWidthMeasurement]
    public var availableSafeWidthPx: Double
    public var maxRenderedWidthPx: Double
    public var maxWidthUtilizationFraction: Double
    public var exceedsRenderedWidth: Bool
    public var overflowHints: [String]

    /// Worst overflowing line's concise hint, or `nil` when all lines fit inside safe width.
    public var primaryOverflowHint: String? {
        lines
            .filter(\.exceedsRenderedWidth)
            .max(by: { $0.widthUtilizationFraction < $1.widthUtilizationFraction })?
            .overflowHint
    }

    public init(lines: [RenderedLineWidthMeasurement], availableSafeWidthPx: Double) {
        let safe = max(1.0, availableSafeWidthPx)
        self.lines = lines
        self.availableSafeWidthPx = safe
        self.maxRenderedWidthPx = lines.map(\.renderedWidthPx).max() ?? 0.0
        self.maxWidthUtilizationFraction = lines.map(\.widthUtilizationFraction).max() ?? 0.0
        self.exceedsRenderedWidth = lines.contains(where: \.exceedsRenderedWidth)
        self.overflowHints = lines.compactMap(\.overflowHint)
    }
}

/// 19d-2: the widths of a syllable, and how far its font reaches above and below the baseline, in script pixels.
public struct RenderedSyllableMeasurement: Equatable, Sendable {
    /// Without the spaces around it. Empty for a syllable that is only space.
    public var text: String
    public var prespaceWidth: Double
    public var glyphWidth: Double
    public var postspaceWidth: Double
    public var ascent: Double
    public var descent: Double

    public var advance: Double { prespaceWidth + glyphWidth + postspaceWidth }
}

/// Pure-Swift CoreText (`CTLineGetTypographicBounds`) pixel-width measurer for subtitle lines.
/// Safe to call from any isolation domain (off `@MainActor`, headless tests, or SwiftUI inspectors).
public enum RenderedWidthMeasureEngine: Sendable {
    /// Measures the rendered pixel width of a single visible (ASS-stripped) line against `config`.
    public static func measureLineWidthPx(_ visibleLine: String, config: RenderedWidthMeasureConfig) -> Double {
        guard !visibleLine.isEmpty else { return 0.0 }
        let font = makeCTFont(for: config)
        var attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
        ]
        if abs(config.spacing) > 0.001 {
            attributes[kCTKernAttributeName] = NSNumber(value: config.spacing)
        }
        guard let attrString = CFAttributedStringCreate(
            kCFAllocatorDefault,
            visibleLine as CFString,
            attributes as CFDictionary
        ) else {
            return 0.0
        }
        let line = CTLineCreateWithAttributedString(attrString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        guard rawWidth.isFinite, rawWidth > 0 else { return 0.0 }
        return rawWidth * (config.scaleX / 100.0) * config.layoutStretch
    }

    /// Strips ASS override blocks via `ASSTextLexer`, splits on `\N` / `\n` / newlines, and measures
    /// every visible line's rendered pixel width against `config`.
    public static func measureCue(_ rawText: String, config: RenderedWidthMeasureConfig) -> RenderedCueWidthReport {
        let visibleLines = ASSTextLexer.visibleLines(rawText)
        let safeWidth = config.availableSafeWidthPx
        let measured = visibleLines.enumerated().map { index, line in
            let px = measureLineWidthPx(line, config: config)
            return RenderedLineWidthMeasurement(
                lineIndex: index,
                visibleText: line,
                renderedWidthPx: px,
                availableSafeWidthPx: safeWidth
            )
        }
        return RenderedCueWidthReport(lines: measured, availableSafeWidthPx: safeWidth)
    }

    /// Convenience overload reading typography & margins directly from a `ShowPresetASSStyleProfile`.
    public static func measureCue(
        _ rawText: String,
        profile: ShowPresetASSStyleProfile,
        role: ASSStyleRole = .default,
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY,
        scaleX: Double = 100.0,
        spacing: Double = 0.0
    ) -> RenderedCueWidthReport {
        let config = RenderedWidthMeasureConfig(
            profile: profile,
            role: role,
            playResX: playResX,
            playResY: playResY,
            scaleX: scaleX,
            spacing: spacing
        )
        return measureCue(rawText, config: config)
    }

    // MARK: 19d-2 Syllables

    /// Where the letters of every syllable go when the parts of a line are drawn one by one. Nothing is trimmed before it is
    /// measured, so the spaces before and after a syllable keep their widths.
    ///
    /// `config.fontSize` is the size of an `.ass` style here. libass scales a font until its ascent and descent fill that size, also
    /// each font that stands in for a missing letter, so the widths and heights follow the same rule.
    public static func measureSyllables(_ syllables: [String], config: RenderedWidthMeasureConfig) -> [RenderedSyllableMeasurement] {
        var fonts = LibassFontMatcher(fontName: config.fontName, bold: config.bold, italic: config.italic)
        return syllables.map { syllable in
            let start = syllable.prefix { $0.isWhitespace }, rest = syllable.dropFirst(start.count)
            let end = rest.reversed().prefix { $0.isWhitespace }.count, glyphs = String(rest.dropLast(end))
            // 20b: the height is the one of the letters. A space of another font would move the line of the letters.
            let ink = libassExtent(glyphs, fonts: &fonts, config: config), line = glyphs.isEmpty ? libassExtent(syllable, fonts: &fonts, config: config) : ink
            return RenderedSyllableMeasurement(
                text: glyphs, prespaceWidth: libassExtent(String(start), fonts: &fonts, config: config).width,
                glyphWidth: ink.width,
                postspaceWidth: libassExtent(String(rest.suffix(end)), fonts: &fonts, config: config).width, ascent: line.ascent, descent: line.descent
            )
        }
    }

    fileprivate static func libassExtent(_ text: String, fonts: inout LibassFontMatcher, config: RenderedWidthMeasureConfig) -> (width: Double, ascent: Double, descent: Double) {
        func part(_ font: CTFont) -> (em: Double, ascent: Double, descent: Double) {
            guard let cell = KaraokeEngine.libassCell(font), cell.ascent + cell.descent > 0 else { return (config.fontSize, config.fontSize, 0) }
            let em = config.fontSize / (cell.ascent + cell.descent)
            return (em, em * cell.ascent, em * cell.descent)
        }
        var runs: [(font: CTFont, text: String)] = []
        for letter in text {
            let font = fonts.font(for: letter)
            if let last = runs.last, CFEqual(last.font, font) { runs[runs.count - 1].text.append(letter) } else { runs.append((font, String(letter))) }
        }
        guard !runs.isEmpty else {
            let base = part(fonts.font())
            return (0, base.ascent, base.descent)
        }
        var extent = (width: 0.0, ascent: 0.0, descent: 0.0)
        for run in runs {
            // libass has no kerning unless a script asks for it.
            let attributes = [kCTFontAttributeName: run.font, kCTKernAttributeName: NSNumber(value: 0)] as CFDictionary
            guard let string = CFAttributedStringCreate(kCFAllocatorDefault, run.text as CFString, attributes) else { continue }
            let line = CTLineCreateWithAttributedString(string), metrics = part(run.font), width = CTLineGetTypographicBounds(line, nil, nil, nil)
            guard width.isFinite else { continue }
            extent.width += width / Double(CTFontGetSize(run.font)) * metrics.em + config.spacing * Double(CTLineGetGlyphCount(line))
            (extent.ascent, extent.descent) = (max(extent.ascent, metrics.ascent), max(extent.descent, metrics.descent))
        }
        return (extent.width * config.scaleX / 100 * config.layoutStretch, extent.ascent, extent.descent)
    }

    private static func makeCTFont(for config: RenderedWidthMeasureConfig) -> CTFont {
        let cleanFamily = String(config.fontName.drop(while: { $0 == "@" }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let family = cleanFamily.isEmpty ? ASSStyleDefinition.fallbackFontName : cleanFamily
        let size = CGFloat(config.fontSize)
        return SystemFonts.ask {
            let base = CTFontCreateWithName(family as CFString, size, nil)
            var traits: CTFontSymbolicTraits = []
            if config.bold { traits.insert(.traitBold) }
            if config.italic { traits.insert(.traitItalic) }
            guard !traits.isEmpty else { return base }
            return CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) ?? base
        }
    }
}

// MARK: - 19d-3a Text of a script

/// Measures text like `aegisub.text_extents`, as libass will draw it. A template asks for the same few texts again and again, so
/// each answer is kept. Use one value per script and thread.
struct ScriptTextMeasurer {
    /// What an `.ass` style says about its letters.
    struct Style: Hashable {
        var fontName: String
        /// Of the script, and not of 1080p.
        var fontSize: Double
        var bold = false
        var italic = false
        var scaleX: Double = 100
        var scaleY: Double = 100
        var spacing: Double = 0
    }

    struct Extents: Equatable {
        var width: Double
        var height: Double
        var descent: Double
    }

    private struct Face: Hashable {
        var name: String
        var bold: Bool
        var italic: Bool
    }

    private struct Question: Hashable {
        var style: Style
        var text: String
    }

    private let attached: AttachedFonts
    private let playRes: (x: Int, y: Int)
    private let layoutRes: (x: Int, y: Int)
    private var matchers: [Face: LibassFontMatcher] = [:]
    private var answers: [Question: Extents] = [:]
    /// Fonts that text was measured with although nothing goes by their names.
    private(set) var missingFonts: Set<String> = []

    init(attached: AttachedFonts, playRes: (x: Int, y: Int), layoutRes: (x: Int, y: Int)) { (self.attached, self.playRes, self.layoutRes) = (attached, playRes, layoutRes) }

    mutating func extents(of text: String, style: Style) -> Extents {
        let question = Question(style: style, text: text)
        if let answer = answers[question] { return answer }
        let face = Face(name: style.fontName, bold: style.bold, italic: style.italic)
        var fonts = matcher(face)
        // The size of a style can be anything, also smaller than a config takes. Everything grows with it.
        let size = 100.0, scale = max(0, style.fontSize) / size
        let config = RenderedWidthMeasureConfig(
            fontName: style.fontName, fontSize: size, bold: style.bold, italic: style.italic, playResX: playRes.x, playResY: playRes.y, scaleX: 100,
            spacing: scale > 0 ? style.spacing / scale : 0
        )
        let extent = RenderedWidthMeasureEngine.libassExtent(text, fonts: &fonts, config: config)
        matchers[face] = fonts
        let stretch = RenderedWidthMeasureConfig.layoutStretch(playRes: playRes, layoutRes: layoutRes)
        let answer = Extents(
            width: extent.width * scale * style.scaleX / 100 * stretch, height: max(0, style.fontSize) * style.scaleY / 100,
            descent: extent.descent * scale * style.scaleY / 100
        )
        answers[question] = answer
        return answer
    }

    /// Looks a font up without measuring anything.
    mutating func noteFont(of style: Style) { _ = matcher(Face(name: style.fontName, bold: style.bold, italic: style.italic)) }

    private mutating func matcher(_ face: Face) -> LibassFontMatcher {
        if let known = matchers[face] { return known }
        let new = LibassFontMatcher(fontName: face.name, bold: face.bold, italic: face.italic, attached: attached)
        if new.isMissing { missingFonts.insert(new.fontName) }
        matchers[face] = new
        return new
    }
}

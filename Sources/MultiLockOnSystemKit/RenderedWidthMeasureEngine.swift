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
        spacing: Double = 0.0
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
        return rawWidth * (config.scaleX / 100.0)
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
            let line = libassExtent(syllable, fonts: &fonts, config: config)
            return RenderedSyllableMeasurement(
                text: glyphs, prespaceWidth: libassExtent(String(start), fonts: &fonts, config: config).width,
                glyphWidth: libassExtent(glyphs, fonts: &fonts, config: config).width,
                postspaceWidth: libassExtent(String(rest.suffix(end)), fonts: &fonts, config: config).width, ascent: line.ascent, descent: line.descent
            )
        }
    }

    private static func libassExtent(_ text: String, fonts: inout LibassFontMatcher, config: RenderedWidthMeasureConfig) -> (width: Double, ascent: Double, descent: Double) {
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
        return (extent.width * config.scaleX / 100, extent.ascent, extent.descent)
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

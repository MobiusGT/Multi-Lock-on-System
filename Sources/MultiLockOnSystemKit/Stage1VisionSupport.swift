import Accelerate
import CoreGraphics
import Foundation

/// Explicit language/script hint for Stage 1 Apple Vision OCR on burned-in hardsubs and untagged bitmap tracks.
///
/// Decoupled from `ShowPreset.sourceLanguage` (the spoken audio language) so Japanese audio never biases
/// English fansubs toward `ja-JP`. Stored as an optional `nil`-defaulting field on `ShowPreset` where
/// `nil` behaves identically to `.auto` (`["en-US"]`).
public enum SubtitleOCRLanguage: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case auto = "auto"
    case englishLatin = "en"
    case japanese = "ja"
    case bilingualEnJa = "en_ja"
    case chineseSimplified = "zh_hans"
    case chineseTraditional = "zh_hant"
    case korean = "ko"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case italian = "it"
    case portuguese = "pt"
    case russian = "ru"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Auto (English / Latin)"
        case .englishLatin: "English / Latin"
        case .japanese: "Japanese"
        case .bilingualEnJa: "Bilingual (English + Japanese)"
        case .chineseSimplified: "Chinese (Simplified)"
        case .chineseTraditional: "Chinese (Traditional)"
        case .korean: "Korean"
        case .spanish: "Spanish"
        case .french: "French"
        case .german: "German"
        case .italian: "Italian"
        case .portuguese: "Portuguese"
        case .russian: "Russian"
        }
    }

    /// Apple Vision `VNRecognizeTextRequest.recognitionLanguages` corresponding to this script setting.
    public var visionLanguages: [String] {
        switch self {
        case .auto, .englishLatin: ["en-US"]
        case .japanese: ["ja-JP"]
        case .bilingualEnJa: ["en-US", "ja-JP"]
        case .chineseSimplified: ["zh-Hans"]
        case .chineseTraditional: ["zh-Hant"]
        case .korean: ["ko-KR"]
        case .spanish: ["es-ES"]
        case .french: ["fr-FR"]
        case .german: ["de-DE"]
        case .italian: ["it-IT"]
        case .portuguese: ["pt-BR"]
        case .russian: ["ru-RU"]
        }
    }

    public var isLatinScript: Bool {
        switch self {
        case .auto, .englishLatin, .spanish, .french, .german, .italian, .portuguese: true
        case .japanese, .bilingualEnJa, .chineseSimplified, .chineseTraditional, .korean, .russian: false
        }
    }

    public var isCJKScript: Bool {
        switch self {
        case .japanese, .chineseSimplified, .chineseTraditional, .korean: true
        default: false
        }
    }
}

/// One candidate text reading returned by `VNRecognizedTextObservation.topCandidates(3)`.
public struct VisionTextCandidate: Equatable, Sendable {
    public var text: String
    public var confidence: Double

    public init(text: String, confidence: Double) {
        self.text = text
        self.confidence = confidence
    }
}

/// Bidirectional coordinate mapping between an unpadded subtitle crop and the scaled, border-padded
/// image passed into Apple Vision so `EdgeClipDetector` and `SubtitleStrokeTemplate` stay exact.
public struct CropPaddingTransform: Equatable, Sendable {
    public let originalWidth: Int
    public let originalHeight: Int
    public let scale: Int
    public let padX: Int
    public let padY: Int

    public var innerWidth: Int { originalWidth * scale }
    public var innerHeight: Int { originalHeight * scale }
    public var paddedWidth: Int { innerWidth + 2 * padX }
    public var paddedHeight: Int { innerHeight + 2 * padY }

    public init(originalWidth: Int, originalHeight: Int, scale: Int, padX: Int, padY: Int) {
        self.originalWidth = max(1, originalWidth)
        self.originalHeight = max(1, originalHeight)
        self.scale = max(1, scale)
        self.padX = max(0, padX)
        self.padY = max(0, padY)
    }

    /// Maps an Apple Vision bottom-left normalized bounding box from the padded image back into
    /// top-left normalized coordinates (`0.0...1.0`) of the unpadded crop.
    public func unpad(visionBoundingBox rect: CGRect) -> NormalizedTextBox {
        unpad(paddedBox: NormalizedTextBox.fromVisionBoundingBox(rect))
    }

    /// Maps a top-left normalized box in padded coordinates back into top-left normalized coordinates
    /// (`0.0...1.0`) of the unpadded crop.
    public func unpad(paddedBox box: NormalizedTextBox) -> NormalizedTextBox {
        guard padX > 0 || padY > 0 else { return box }
        let totalW = Double(paddedWidth)
        let totalH = Double(paddedHeight)
        let innerFracW = Double(innerWidth) / totalW
        let innerFracH = Double(innerHeight) / totalH
        let offsetX = Double(padX) / totalW
        let offsetY = Double(padY) / totalH
        guard innerFracW > 0, innerFracH > 0 else { return box }

        let minX = min(max(0.0, (box.x - offsetX) / innerFracW), 1.0)
        let maxX = min(max(minX, (box.maxX - offsetX) / innerFracW), 1.0)
        let minY = min(max(0.0, (box.y - offsetY) / innerFracH), 1.0)
        let maxY = min(max(minY, (box.maxY - offsetY) / innerFracH), 1.0)
        return NormalizedTextBox(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// Pure Swift accuracy, vocabulary, language-routing, row-grouping, image-prep, and frame-diff helpers
/// shared across Stage 1 hardsub OCR, bitmap OCR, timing pass, and sign scanning.
public enum Stage1VisionSupport: Sendable {
    public static let defaultCustomWordLimit = 500
    public static let defaultCropPaddingPx = 24
    public static let candidateRerankConfidenceThreshold = 0.85
    public static let contrastSecondPassConfidenceThreshold = 0.70

    private static let sharedSRGBColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    // MARK: - 1. Confirmed Glossary & Character Sheet Custom Words

    /// Builds deduplicated, noise-free `VNRecognizeTextRequest.customWords` strictly from confirmed
    /// Show Glossary entries and confirmed Character Sheet entries (never unconfirmed S-163 guesses or
    /// unconfirmed OCR correction observations).
    public static func buildCustomWords(
        from preset: ShowPresetSnapshot,
        maxWords: Int = defaultCustomWordLimit
    ) -> [String] {
        buildCustomWords(
            glossaryEntries: preset.glossaryEntries,
            characters: preset.characterSheet?.characters ?? [],
            maxWords: maxWords
        )
    }

    public static func buildCustomWords(
        glossaryEntries: [ShowGlossaryEntry],
        characters: [CharacterSheetEntry],
        maxWords: Int = defaultCustomWordLimit
    ) -> [String] {
        guard maxWords > 0 else { return [] }

        var result: [String] = []
        result.reserveCapacity(min(maxWords, glossaryEntries.count + characters.count * 2))
        var seen: Set<String> = []
        var secondaryTokens: [String] = []

        func clean(_ raw: String) -> String? {
            let collapsed = raw
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            guard !collapsed.isEmpty, collapsed.count <= 64 else { return nil }
            guard !collapsed.contains("{\\"),
                  !collapsed.contains("{"),
                  !collapsed.contains("}"),
                  !collapsed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { return nil }
            guard !SubtitleNoiseFilter.isNoise(collapsed) else { return nil }
            let hasCJK = collapsed.unicodeScalars.contains(where: SubtitleNoiseFilter.isCJK)
            if !hasCJK && SubtitleNoiseFilter.letterCount(collapsed) < 2 {
                return nil
            }
            return collapsed
        }

        func appendTerm(_ raw: String, collectWordTokens: Bool = true) {
            guard result.count < maxWords, let cleaned = clean(raw) else { return }
            let key = cleaned.lowercased()
            if seen.insert(key).inserted {
                result.append(cleaned)
            }
            if collectWordTokens, cleaned.contains(" ") {
                for part in cleaned.split(whereSeparator: { $0.isWhitespace || $0 == "/" || $0 == "·" }) {
                    let token = String(part).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()[]\"'“”"))
                    if token.count >= 3 || token.unicodeScalars.contains(where: SubtitleNoiseFilter.isCJK) {
                        secondaryTokens.append(token)
                    }
                }
            }
        }

        // Priority 1: Confirmed Show Glossary canonical terms.
        for entry in glossaryEntries {
            appendTerm(entry.term)
        }

        // Priority 2: Confirmed Character Sheet canonical names, aliases, and Japanese names.
        for character in characters {
            appendTerm(character.canonicalName)
            for alias in character.aliases {
                appendTerm(alias)
            }
            if let jp = character.japaneseName {
                appendTerm(jp)
            }
        }

        // Priority 3: Short, clean glossary readings/aliases (skip verbose prose notes).
        for entry in glossaryEntries {
            let trimmed = entry.readingOrAlias.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            for segment in trimmed.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "/" }) {
                let piece = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                let wordCount = piece.split(whereSeparator: \.isWhitespace).count
                guard piece.count <= 36, wordCount <= 3 else { continue }
                appendTerm(piece, collectWordTokens: false)
            }
        }

        // Priority 4: Individual tokens from multi-word confirmed names (e.g. first/last names).
        for token in secondaryTokens {
            guard result.count < maxWords else { break }
            appendTerm(token, collectWordTokens: false)
        }

        return result
    }

    // MARK: - 2. Decoupled Vision Language Resolution

    /// Vision languages for burned-in hardsubs: governed strictly by `ShowPreset.subtitleOCRLanguage`
    /// (never by spoken audio `sourceLanguage`). `nil` and `.auto` resolve to `["en-US"]`.
    public static func hardsubVisionLanguages(presetOCRLanguage: SubtitleOCRLanguage?) -> [String] {
        (presetOCRLanguage ?? .auto).visionLanguages
    }

    /// Maps an ISO-639 / BCP-47 track language tag to Apple Vision `recognitionLanguages`,
    /// or `nil` when absent or undetermined (`und`, `unknown`, `zxx`, `mul`).
    public static func visionLanguages(forTrackLanguageTag rawTag: String?) -> [String]? {
        guard let raw = rawTag?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased().replacingOccurrences(of: "_", with: "-")
        if ["und", "undetermined", "unknown", "none", "zxx", "mul", "auto"].contains(lower) {
            return nil
        }
        if lower == "zh-hant" || lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" || lower.contains("hant") {
            return ["zh-Hant"]
        }
        if lower == "zh-hans" || lower == "zh-cn" || lower == "zh-sg" || lower.contains("hans") {
            return ["zh-Hans"]
        }
        switch ISO639Language.canonical(lower) {
        case "eng": return ["en-US"]
        case "jpn": return ["ja-JP"]
        case "zho": return ["zh-Hans", "zh-Hant"]
        case "kor": return ["ko-KR"]
        case "spa": return ["es-ES"]
        case "fra": return ["fr-FR"]
        case "deu": return ["de-DE"]
        case "ita": return ["it-IT"]
        case "por": return ["pt-BR"]
        case "rus": return ["ru-RU"]
        default:
            if let bcp = STTLanguageHintHelper.bcp47(lower) {
                return [bcp]
            }
            return nil
        }
    }

    /// Best-effort language tag extraction from human-readable DVD/PGS track labels
    /// (e.g., `"Sub 1 — Japanese (jpn), PGS"` or `"Track 0 — Korean (ko)"`).
    public static func inferLanguageTag(fromTrackLabel label: String?) -> String? {
        guard let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else {
            return nil
        }
        let lower = label.lowercased()
        // Check parenthesized ISO / BCP-47 tags first, e.g. "(jpn)", "(ja)", "(zh-Hant)".
        for match in label.matches(of: /\(([A-Za-z]{2,3}(?:[-_][A-Za-z0-9]{2,4})?)\)/) {
            let candidate = String(match.output.1)
            if visionLanguages(forTrackLanguageTag: candidate) != nil {
                return candidate
            }
        }
        let nameMap: [(keyword: String, code: String)] = [
            ("japanese", "jpn"),
            ("traditional chinese", "zh-Hant"),
            ("simplified chinese", "zh-Hans"),
            ("chinese", "zho"),
            ("korean", "kor"),
            ("english", "eng"),
            ("spanish", "spa"),
            ("french", "fra"),
            ("german", "deu"),
            ("italian", "ita"),
            ("portuguese", "por"),
            ("russian", "rus"),
        ]
        for entry in nameMap where lower.contains(entry.keyword) {
            return entry.code
        }
        return nil
    }

    /// Vision languages for bitmap subtitles (PGS / VobSub / DVD): uses the selected bitmap subtitle track's
    /// language first, falling back to the Show Preset's `SubtitleOCRLanguage`, and finally `["en-US"]`.
    public static func bitmapVisionLanguages(
        trackLanguage: String?,
        trackLabel: String? = nil,
        presetOCRLanguage: SubtitleOCRLanguage? = nil
    ) -> [String] {
        if let direct = visionLanguages(forTrackLanguageTag: trackLanguage) {
            return direct
        }
        if let inferred = inferLanguageTag(fromTrackLabel: trackLabel),
           let fromLabel = visionLanguages(forTrackLanguageTag: inferred)
        {
            return fromLabel
        }
        return hardsubVisionLanguages(presetOCRLanguage: presetOCRLanguage)
    }

    /// Vision languages for `Stage1SignScan` aligned cleanly with `stage1TypesetScriptFilter`.
    public static func signScanVisionLanguages(
        scriptFilter: TypesetScriptFilter,
        presetOCRLanguage: SubtitleOCRLanguage?,
        sourceLanguage: String
    ) -> [String] {
        switch scriptFilter {
        case .latinOnly:
            if let lang = presetOCRLanguage, lang != .auto, lang.isLatinScript {
                return lang.visionLanguages
            }
            return ["en-US"]
        case .cjkOnly:
            if let lang = presetOCRLanguage {
                if lang.isCJKScript { return lang.visionLanguages }
                if lang == .bilingualEnJa { return ["ja-JP"] }
            }
            if let src = visionLanguages(forTrackLanguageTag: sourceLanguage),
               src.contains(where: { $0.hasPrefix("ja") || $0.hasPrefix("zh") || $0.hasPrefix("ko") })
            {
                return src
            }
            return ["ja-JP", "zh-Hans", "zh-Hant", "ko-KR"]
        case .anyScript:
            var combined = hardsubVisionLanguages(presetOCRLanguage: presetOCRLanguage)
            if let src = visionLanguages(forTrackLanguageTag: sourceLanguage) {
                for code in src where !combined.contains(code) {
                    combined.append(code)
                }
            }
            return combined
        }
    }

    // MARK: - 3. Row-Overlap Line Grouping

    /// True when two top-left normalized boxes belong to the same visual text row:
    /// vertical overlap exceeds half the height of the shorter box (`overlapY > 0.5 * min(h1, h2)`).
    public static func sharesVerticalRow(_ a: NormalizedTextBox, _ b: NormalizedTextBox) -> Bool {
        let minH = min(a.height, b.height)
        guard minH > 0 else { return false }
        let overlapY = min(a.maxY, b.maxY) - max(a.y, b.y)
        return overlapY > 0.5 * minH
    }

    /// Groups Vision observations into visual rows using relative vertical overlap (`overlapY > 0.5 * min(h1, h2)`),
    /// ordering rows top-to-bottom and fragments within each row left-to-right.
    public static func groupIntoRows(_ lines: [RecognizedSubtitleLine]) -> [[RecognizedSubtitleLine]] {
        let nonEmpty = lines.compactMap { line -> RecognizedSubtitleLine? in
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return RecognizedSubtitleLine(text: trimmed, confidence: line.confidence, box: line.box)
        }
        guard !nonEmpty.isEmpty else { return [] }

        let ordered = nonEmpty.sorted { lhs, rhs in
            let ly = lhs.box.y + lhs.box.height * 0.5
            let ry = rhs.box.y + rhs.box.height * 0.5
            if abs(ly - ry) > 1e-6 { return ly < ry }
            if abs(lhs.box.x - rhs.box.x) > 1e-6 { return lhs.box.x < rhs.box.x }
            return lhs.box.y < rhs.box.y
        }

        struct RowAccumulator {
            var items: [RecognizedSubtitleLine]
            var weightedY: Double
            var weightedMaxY: Double
            var totalWeight: Double

            var band: NormalizedTextBox {
                let y = weightedY / max(1e-6, totalWeight)
                let maxY = weightedMaxY / max(1e-6, totalWeight)
                return NormalizedTextBox(x: 0, y: y, width: 1, height: max(1e-6, maxY - y))
            }

            var midY: Double {
                (weightedY + weightedMaxY) * 0.5 / max(1e-6, totalWeight)
            }

            mutating func append(_ line: RecognizedSubtitleLine) {
                let w = max(0.01, line.box.width)
                items.append(line)
                weightedY += line.box.y * w
                weightedMaxY += line.box.maxY * w
                totalWeight += w
            }
        }

        var rows: [RowAccumulator] = []
        for line in ordered {
            var bestRow: Int?
            var bestRatio = 0.0
            for idx in rows.indices {
                let band = rows[idx].band
                guard sharesVerticalRow(band, line.box) else { continue }
                let minH = min(band.height, line.box.height)
                let ratio = (min(band.maxY, line.box.maxY) - max(band.y, line.box.y)) / max(1e-6, minH)
                if ratio > bestRatio {
                    bestRatio = ratio
                    bestRow = idx
                }
            }
            if let idx = bestRow {
                rows[idx].append(line)
            } else {
                let w = max(0.01, line.box.width)
                rows.append(RowAccumulator(
                    items: [line],
                    weightedY: line.box.y * w,
                    weightedMaxY: line.box.maxY * w,
                    totalWeight: w
                ))
            }
        }

        rows.sort { $0.midY < $1.midY }
        return rows.map { row in
            row.items.sorted { lhs, rhs in
                if abs(lhs.box.x - rhs.box.x) > 1e-6 { return lhs.box.x < rhs.box.x }
                return lhs.box.y < rhs.box.y
            }
        }
    }

    /// Merges same-row fragments left-to-right with `" "` into one `RecognizedSubtitleLine` per visual row,
    /// ordered top-to-bottom.
    public static func mergeGroupedRows(_ lines: [RecognizedSubtitleLine]) -> [RecognizedSubtitleLine] {
        groupIntoRows(lines).compactMap { row in
            guard let first = row.first else { return nil }
            let joinedText = row.map(\.text).joined(separator: " ")
            var minX = first.box.x
            var minY = first.box.y
            var maxX = first.box.maxX
            var maxY = first.box.maxY
            var weightedConf = 0.0
            var totalChars = 0.0
            for item in row {
                minX = min(minX, item.box.x)
                minY = min(minY, item.box.y)
                maxX = max(maxX, item.box.maxX)
                maxY = max(maxY, item.box.maxY)
                let weight = Double(max(1, item.text.count))
                weightedConf += item.confidence * weight
                totalChars += weight
            }
            return RecognizedSubtitleLine(
                text: joinedText,
                confidence: totalChars > 0 ? (weightedConf / totalChars) : first.confidence,
                box: NormalizedTextBox(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
            )
        }
    }

    /// Joins same-row fragments left-to-right with `" "` and distinct rows top-to-bottom with `"\n"`.
    public static func joinGroupedRows(_ lines: [RecognizedSubtitleLine]) -> String {
        mergeGroupedRows(lines).map(\.text).joined(separator: "\n")
    }

    // MARK: - 4. Crop Padding, Bitmap Matte/Upscale & Adaptive minimumTextHeight

    /// Adaptive `VNRecognizeTextRequest.minimumTextHeight` targeting ~10–12 px glyph height in the original
    /// crop regardless of crop zone height (preventing small subtitles from being dropped in tall zones).
    public static func adaptiveMinimumTextHeight(
        originalCropHeight: Int,
        paddedVisionHeight: Int,
        scale: Int = 1,
        targetGlyphPx: Double = 10.0
    ) -> Float {
        guard originalCropHeight > 0, paddedVisionHeight > 0 else { return 0.04 }
        let glyphPxInVisionImage = targetGlyphPx * Double(max(1, scale))
        let fraction = glyphPxInVisionImage / Double(paddedVisionHeight)
        return Float(min(max(fraction, 0.008), 0.08))
    }

    /// Upscales small hardsub crops (`height < 180`) by 2× and adds an edge-replicated border (`padPx` on all
    /// four sides) so edge-touching punctuation, quotes, and descenders are not clipped by Vision.
    public static func prepareHardsubForVision(
        _ image: CGImage,
        padPx: Int = defaultCropPaddingPx
    ) -> (image: CGImage, transform: CropPaddingTransform) {
        let origW = image.width
        let origH = image.height
        let scale = (origH < 180 && origW <= 2_048) ? 2 : 1
        let safePad = max(0, padPx)
        let transform = CropPaddingTransform(
            originalWidth: origW, originalHeight: origH, scale: scale, padX: safePad, padY: safePad
        )
        let innerW = transform.innerWidth
        let innerH = transform.innerHeight
        let paddedW = transform.paddedWidth
        let paddedH = transform.paddedHeight
        let bytesPerRow = paddedW * 4

        guard let context = CGContext(
            data: nil,
            width: paddedW,
            height: paddedH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: sharedSRGBColorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ), let rawBase = context.data else {
            return (image, CropPaddingTransform(originalWidth: origW, originalHeight: origH, scale: 1, padX: 0, padY: 0))
        }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: safePad, y: safePad, width: innerW, height: innerH))

        if safePad > 0 {
            let pixels = rawBase.assumingMemoryBound(to: UInt32.self)
            // Replicate left and right edges for every inner row.
            for row in safePad..<(safePad + innerH) {
                let rowBase = row * paddedW
                let leftPixel = pixels[rowBase + safePad]
                let rightPixel = pixels[rowBase + safePad + innerW - 1]
                for col in 0..<safePad {
                    pixels[rowBase + col] = leftPixel
                }
                for col in (safePad + innerW)..<paddedW {
                    pixels[rowBase + col] = rightPixel
                }
            }
            // Replicate top and bottom rows (including corners).
            let topSrc = rawBase.advanced(by: safePad * bytesPerRow)
            for row in 0..<safePad {
                memcpy(rawBase.advanced(by: row * bytesPerRow), topSrc, bytesPerRow)
            }
            let bottomSrc = rawBase.advanced(by: (safePad + innerH - 1) * bytesPerRow)
            for row in (safePad + innerH)..<paddedH {
                memcpy(rawBase.advanced(by: row * bytesPerRow), bottomSrc, bytesPerRow)
            }
        }

        guard let out = context.makeImage() else {
            return (image, CropPaddingTransform(originalWidth: origW, originalHeight: origH, scale: 1, padX: 0, padY: 0))
        }
        return (out, transform)
    }

    /// Composites transparent PGS/VobSub bitmap PNGs onto a clean contrasting neutral matte, adds border padding,
    /// and 2× upscales small bitmap crops (`height < 200`).
    public static func prepareBitmapForVision(
        _ image: CGImage,
        padPx: Int = defaultCropPaddingPx
    ) -> (image: CGImage, transform: CropPaddingTransform, matteGray: UInt8) {
        let origW = image.width
        let origH = image.height
        let matteGray = chooseContrastingBitmapMatte(for: image)
        let scale = (origH < 200 && origW <= 2_048) ? 2 : 1
        let safePad = max(0, padPx)
        let transform = CropPaddingTransform(
            originalWidth: origW, originalHeight: origH, scale: scale, padX: safePad, padY: safePad
        )
        let paddedW = transform.paddedWidth
        let paddedH = transform.paddedHeight

        guard let context = CGContext(
            data: nil,
            width: paddedW,
            height: paddedH,
            bitsPerComponent: 8,
            bytesPerRow: paddedW * 4,
            space: sharedSRGBColorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return (
                image,
                CropPaddingTransform(originalWidth: origW, originalHeight: origH, scale: 1, padX: 0, padY: 0),
                matteGray
            )
        }

        let grayFloat = CGFloat(matteGray) / 255.0
        context.setFillColor(CGColor(srgbRed: grayFloat, green: grayFloat, blue: grayFloat, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: paddedW, height: paddedH))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: safePad, y: safePad, width: transform.innerWidth, height: transform.innerHeight))

        guard let out = context.makeImage() else {
            return (
                image,
                CropPaddingTransform(originalWidth: origW, originalHeight: origH, scale: 1, padX: 0, padY: 0),
                matteGray
            )
        }
        return (out, transform, matteGray)
    }

    /// Inspects opaque pixels in a bitmap subtitle image to pick a clean contrasting matte:
    /// light off-white (`235`) for dark glyphs without bright fill/outlines, or dark charcoal (`24`)
    /// for bright/white/yellow glyphs (with or without dark outlines).
    public static func chooseContrastingBitmapMatte(for image: CGImage) -> UInt8 {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return 24 }
        // Downsample large images to keep matte probing instant while inspecting every region.
        let sampleW = min(w, 256)
        let sampleH = min(h, 128)
        let bytesPerRow = sampleW * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * sampleH)
        let drew: Bool = rgba.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: sampleW,
                      height: sampleH,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: sharedSRGBColorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            ctx.clear(CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
            return true
        }
        guard drew else { return 24 }

        var histogram = [Int](repeating: 0, count: 256)
        var opaqueCount = 0
        var i = 0
        while i + 3 < rgba.count {
            let a = Int(rgba[i + 3])
            if a >= 64 {
                // Un-premultiply RGB by alpha so semi-transparent anti-aliased strokes report true luminance.
                let r = min(255, (Int(rgba[i]) * 255) / a)
                let g = min(255, (Int(rgba[i + 1]) * 255) / a)
                let b = min(255, (Int(rgba[i + 2]) * 255) / a)
                let luma = min(255, (77 * r + 150 * g + 29 * b) >> 8)
                histogram[luma] += 1
                opaqueCount += 1
            }
            i += 4
        }
        guard opaqueCount > 0 else { return 24 }

        // 85th percentile luminance of opaque pixels distinguishes white/yellow text + dark outline
        // (p85 >= 140) from pure dark text on transparent background (p85 < 115).
        let targetRank = max(1, (opaqueCount * 85) / 100)
        var cumulative = 0
        var p85 = 255
        for bucket in 0..<256 {
            cumulative += histogram[bucket]
            if cumulative >= targetRank {
                p85 = bucket
                break
            }
        }
        return p85 < 115 ? 235 : 24
    }

    // MARK: - 5A. topCandidates(3) Reranking

    /// Counts how many distinct confirmed glossary/character terms match in `text` (case-insensitive whole-word
    /// match for Latin terms; substring match for CJK terms).
    public static func confirmedGlossaryMatchCount(in text: String, confirmedTerms: [String]) -> Int {
        guard !confirmedTerms.isEmpty else { return 0 }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let lowered = trimmed.lowercased()
        let wordSet = Set(
            lowered.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }.map(String.init)
        )
        var matchedKeys: Set<String> = []
        for term in confirmedTerms {
            let key = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, !matchedKeys.contains(key) else { continue }
            if key.unicodeScalars.contains(where: SubtitleNoiseFilter.isCJK) {
                if lowered.contains(key) {
                    matchedKeys.insert(key)
                }
            } else if key.contains(" ") {
                if containsWholePhrase(key, in: lowered) {
                    matchedKeys.insert(key)
                }
            } else if wordSet.contains(key) || wordSet.contains(key + "'s") || wordSet.contains(key + "’s") {
                matchedKeys.insert(key)
            }
        }
        return matchedKeys.count
    }

    private static func containsWholePhrase(_ phrase: String, in loweredText: String) -> Bool {
        var searchRange = loweredText.startIndex..<loweredText.endIndex
        while let found = loweredText.range(of: phrase, range: searchRange) {
            let beforeOK = found.lowerBound == loweredText.startIndex
                || !loweredText[loweredText.index(before: found.lowerBound)].isLetter
            let afterOK = found.upperBound == loweredText.endIndex
                || !loweredText[found.upperBound].isLetter
            if beforeOK && afterOK { return true }
            searchRange = found.upperBound..<loweredText.endIndex
        }
        return false
    }

    /// True when `text` contains a capitalized Latin word closely resembling a confirmed glossary term
    /// (edit distance 1–2) without matching it exactly — indicating a likely OCR glyph misread of a show name.
    public static func hasGlossaryNearMiss(in text: String, confirmedTerms: [String]) -> Bool {
        guard !confirmedTerms.isEmpty else { return false }
        let latinTerms: [(lower: [Character], key: String)] = confirmedTerms.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 4,
                  !trimmed.contains(" "),
                  !trimmed.unicodeScalars.contains(where: SubtitleNoiseFilter.isCJK)
            else { return nil }
            let key = trimmed.lowercased()
            return (Array(key), key)
        }
        guard !latinTerms.isEmpty else { return false }
        let exactSet = Set(latinTerms.map(\.key))

        for part in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }) {
            let word = String(part)
            guard word.count >= 4, word.first?.isUppercase == true else { continue }
            let lower = word.lowercased()
            guard !exactSet.contains(lower) else { continue }
            let chars = Array(lower)
            for term in latinTerms {
                let allowed = max(chars.count, term.lower.count) >= 6 ? 2 : 1
                guard abs(chars.count - term.lower.count) <= allowed else { continue }
                let dist = GlossarySpellcheckSupport.editDistance(chars, term.lower)
                if dist > 0 && dist <= allowed {
                    return true
                }
            }
        }
        return false
    }

    /// Selects the best Vision text candidate from `topCandidates(3)`.
    ///
    /// - Fast path: when candidate 0 has `confidence >= 0.85` and flags no doubtful words, returns candidate 0 directly.
    /// - Uncertain / doubtful path: prefers candidates that are non-noise, match confirmed glossary entries,
    ///   or lower `SubtitleNoiseFilter.misreadWordCount`, breaking ties deterministically by confidence and original order.
    public static func selectBestCandidate(
        from rawCandidates: [VisionTextCandidate],
        confirmedTerms: [String]
    ) -> VisionTextCandidate? {
        let candidates = rawCandidates.compactMap { item -> VisionTextCandidate? in
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return VisionTextCandidate(text: trimmed, confidence: item.confidence)
        }
        guard let top1 = candidates.first else { return nil }
        guard candidates.count > 1 else { return top1 }

        let top1Misreads = SubtitleNoiseFilter.misreadWordCount(top1.text)
        let top1IsNoise = SubtitleNoiseFilter.isNoise(top1.text)
        let top1Doubtful = top1Misreads > 0
            || top1IsNoise
            || SubtitleNoiseFilter.isDoubtful(top1.text)
            || SubtitleNoiseFilter.sanitized(top1.text) != top1.text
            || hasGlossaryNearMiss(in: top1.text, confirmedTerms: confirmedTerms)

        guard top1.confidence < candidateRerankConfidenceThreshold || top1Doubtful else {
            return top1
        }

        let minAcceptableConfidence = top1IsNoise ? 0.0 : max(0.30, top1.confidence - 0.35)

        struct RankedCandidate {
            let index: Int
            let candidate: VisionTextCandidate
            let isNonNoise: Bool
            let glossaryHits: Int
            let misreads: Int
            let isClean: Bool
        }

        let ranked: [RankedCandidate] = candidates.enumerated().compactMap { idx, cand in
            if idx > 0 && cand.confidence < minAcceptableConfidence {
                return nil
            }
            let nonNoise = !SubtitleNoiseFilter.isNoise(cand.text)
            let hits = confirmedGlossaryMatchCount(in: cand.text, confirmedTerms: confirmedTerms)
            let misreads = SubtitleNoiseFilter.misreadWordCount(cand.text)
            let clean = SubtitleNoiseFilter.sanitized(cand.text) == cand.text
                && SubtitleNoiseFilter.withoutStrayLetter(cand.text) == cand.text
            return RankedCandidate(
                index: idx,
                candidate: cand,
                isNonNoise: nonNoise,
                glossaryHits: hits,
                misreads: misreads,
                isClean: clean
            )
        }

        let winner = ranked.max { lhs, rhs in
            if lhs.isNonNoise != rhs.isNonNoise { return !lhs.isNonNoise && rhs.isNonNoise }
            if lhs.glossaryHits != rhs.glossaryHits { return lhs.glossaryHits < rhs.glossaryHits }
            if lhs.misreads != rhs.misreads { return lhs.misreads > rhs.misreads }
            if lhs.isClean != rhs.isClean { return !lhs.isClean && rhs.isClean }
            if abs(lhs.candidate.confidence - rhs.candidate.confidence) > 1e-6 {
                return lhs.candidate.confidence < rhs.candidate.confidence
            }
            // Deterministic tie-break: earlier Vision candidate rank wins.
            return lhs.index > rhs.index
        }
        return winner?.candidate ?? top1
    }

    // MARK: - 5B. Conditional Stroke-Contrast 2nd Pass

    /// True ONLY when the clean temporal-median crop read is empty, low confidence (`< 0.70`), or flags doubtful words.
    public static func shouldRunContrastSecondPass(
        text: String,
        confidence: Double,
        isNoise: Bool = false,
        confirmedTerms: [String] = []
    ) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || isNoise { return true }
        if confidence < contrastSecondPassConfidenceThreshold { return true }
        if SubtitleNoiseFilter.misreadWordCount(trimmed) > 0 { return true }
        if SubtitleNoiseFilter.isDoubtful(trimmed) { return true }
        if SubtitleNoiseFilter.sanitized(trimmed) != trimmed { return true }
        if hasGlossaryNearMiss(in: trimmed, confirmedTerms: confirmedTerms) { return true }
        return false
    }

    /// Deterministically compares a primary temporal-median Vision reading against the conditional
    /// stroke-contrast-enhanced reading, returning `true` when the enhanced reading is cleaner.
    public static func shouldPreferEnhancedReading(
        primaryText: String,
        primaryConfidence: Double,
        primaryIsNoise: Bool,
        enhancedText: String,
        enhancedConfidence: Double,
        enhancedIsNoise: Bool,
        confirmedTerms: [String]
    ) -> Bool {
        let pTrim = primaryText.trimmingCharacters(in: .whitespacesAndNewlines)
        let eTrim = enhancedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !eTrim.isEmpty, !enhancedIsNoise else { return false }
        if pTrim.isEmpty || primaryIsNoise { return true }

        let pHits = confirmedGlossaryMatchCount(in: pTrim, confirmedTerms: confirmedTerms)
        let eHits = confirmedGlossaryMatchCount(in: eTrim, confirmedTerms: confirmedTerms)
        if eHits != pHits { return eHits > pHits }

        let pMisreads = SubtitleNoiseFilter.misreadWordCount(pTrim)
        let eMisreads = SubtitleNoiseFilter.misreadWordCount(eTrim)
        if eMisreads != pMisreads { return eMisreads < pMisreads }

        let pDoubtful = SubtitleNoiseFilter.isDoubtful(pTrim) || SubtitleNoiseFilter.sanitized(pTrim) != pTrim
        let eDoubtful = SubtitleNoiseFilter.isDoubtful(eTrim) || SubtitleNoiseFilter.sanitized(eTrim) != eTrim
        if eDoubtful != pDoubtful { return !eDoubtful && pDoubtful }

        // Only switch when the enhanced reading improves confidence meaningfully on otherwise tied quality.
        return enhancedConfidence > primaryConfidence + 0.02
    }

    /// Produces a non-destructive stroke-contrast-enhanced RGB image for the conditional second Vision pass:
    /// gentle unsharp mask + soft attenuation of non-stroke background toward neutral gray (`128`) guided by
    /// `SubtitleStrokeTemplate.strokeMask` (never destructive binary thresholding).
    public static func strokeContrastEnhancedImage(
        rgba: Data,
        width: Int,
        height: Int,
        textBoxes: [NormalizedTextBox] = [],
        sourceFramesRGBA: [Data] = []
    ) -> CGImage? {
        let expected = width * height * 4
        guard width > 8, height > 8, rgba.count >= expected else { return nil }

        let primaryRGBA = rgba.count == expected ? [UInt8](rgba) : [UInt8](rgba.prefix(expected))

        // Build luma frames for SubtitleStrokeTemplate.strokeMask (multi-frame if available, else single composited crop).
        let lumaFrames: [SubtitleLumaFrame] = {
            let candidates = sourceFramesRGBA.filter { $0.count >= expected }
            if !candidates.isEmpty {
                return candidates.enumerated().map { idx, frameData in
                    SubtitleLumaFrame(
                        timestampMs: idx * 40,
                        width: width,
                        height: height,
                        luma: extractLuma(fromRGBA: frameData, width: width, height: height)
                    )
                }
            }
            return [
                SubtitleLumaFrame(
                    timestampMs: 0,
                    width: width,
                    height: height,
                    luma: extractLuma(fromRGBA: primaryRGBA, width: width, height: height)
                )
            ]
        }()

        let strokeMask = SubtitleStrokeTemplate.strokeMask(in: lumaFrames, textBoxes: textBoxes)

        // Check global dynamic range of luma so genuinely faint low-contrast frames get a gentle linear
        // contrast stretch (capped at 1.8x) before unsharp masking without clipping or binarization.
        let primaryLuma = lumaFrames.first?.luma ?? []
        let (stretchGain, lumaMean): (Double, Double) = {
            guard !primaryLuma.isEmpty else { return (1.0, 128.0) }
            var hist = [Int](repeating: 0, count: 256)
            var sum = 0
            for v in primaryLuma {
                hist[Int(v)] += 1
                sum += Int(v)
            }
            let n = primaryLuma.count
            let lowTarget = max(1, n / 50)
            let highTarget = max(1, (n * 98) / 100)
            var acc = 0
            var p2 = 0
            var p98 = 255
            for b in 0..<256 {
                acc += hist[b]
                if acc >= lowTarget { p2 = b; break }
            }
            acc = 0
            for b in 0..<256 {
                acc += hist[b]
                if acc >= highTarget { p98 = b; break }
            }
            let spread = max(1, p98 - p2)
            let maxGain = spread < 40 ? 6.0 : 2.5
            let gain = spread < 120 ? min(maxGain, 150.0 / Double(spread)) : 1.0
            return (gain, Double(sum) / Double(n))
        }()

        // Step 1: Gentle tent blur via Accelerate vImageTentConvolve_ARGB8888 for unsharp masking.
        var srcCopy = primaryRGBA
        var blurred = [UInt8](repeating: 0, count: expected)
        let bytesPerRow = width * 4
        let blurStatus: vImage_Error = srcCopy.withUnsafeMutableBytes { sRaw in
            blurred.withUnsafeMutableBytes { dRaw in
                var src = vImage_Buffer(
                    data: sRaw.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: bytesPerRow
                )
                var dst = vImage_Buffer(
                    data: dRaw.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: bytesPerRow
                )
                return vImageTentConvolve_ARGB8888(
                    &src, &dst, nil, 0, 0, 3, 3, nil, vImage_Flags(kvImageEdgeExtend)
                )
            }
        }

        // Step 2: Apply gentle unsharp mask (+0.65) + soft contrast stretch + stroke-guided neutral-gray background attenuation.
        var enhanced = [UInt8](repeating: 255, count: expected)
        let pixelCount = width * height
        let unsharpAmount = blurStatus == kvImageNoError ? 0.65 : 0.0
        let minBackgroundKeep = 0.35

        for px in 0..<pixelCount {
            let o = px * 4
            let strokeWeight: Double
            if let mask = strokeMask {
                strokeWeight = minBackgroundKeep + (1.0 - minBackgroundKeep) * (Double(mask[px]) / 255.0)
            } else {
                strokeWeight = 1.0
            }

            for c in 0..<3 {
                let orig = Double(primaryRGBA[o + c])
                let blur = Double(blurred[o + c])
                let sharpened = orig + unsharpAmount * (orig - blur)
                let stretched = lumaMean + stretchGain * (sharpened - lumaMean)
                let attenuated = 128.0 + strokeWeight * (stretched - 128.0)
                enhanced[o + c] = UInt8(min(max(0, Int(attenuated.rounded())), 255))
            }
            enhanced[o + 3] = 255
        }

        return FFmpegStage1Pipeline.makeCGImage(fromRGBA: Data(enhanced), width: width, height: height)
    }

    private static func extractLuma(fromRGBA data: Data, width: Int, height: Int) -> [UInt8] {
        let count = width * height
        return data.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return [UInt8](repeating: 0, count: count) }
            var out = [UInt8](repeating: 0, count: count)
            for px in 0..<count {
                let o = px * 4
                out[px] = UInt8(min(255, (77 * Int(ptr[o]) + 150 * Int(ptr[o + 1]) + 29 * Int(ptr[o + 2])) >> 8))
            }
            return out
        }
    }

    private static func extractLuma(fromRGBA bytes: [UInt8], width: Int, height: Int) -> [UInt8] {
        let count = width * height
        var out = [UInt8](repeating: 0, count: count)
        for px in 0..<count {
            let o = px * 4
            out[px] = UInt8(min(255, (77 * Int(bytes[o]) + 150 * Int(bytes[o + 1]) + 29 * Int(bytes[o + 2])) >> 8))
        }
        return out
    }

    // MARK: - 5C. Vectorized Accelerate Full-Buffer Frame Diff

    /// Compares 100% of bytes in two equal-sized frame buffers (RGBA or grayscale) using vectorized
    /// Accelerate (`vDSP`) in L1-cache chunks with immediate early-exit on any channel delta exceeding
    /// `maxChannelDelta`. Never skips pixels via striding, so tiny punctuation cues (`"..."`, `"I"`) are
    /// always detected.
    public static func areFramesNearlyIdentical(
        _ lhs: Data,
        _ rhs: Data,
        maxChannelDelta: Float = 10.0,
        maxMeanDelta: Double = 0.9
    ) -> Bool {
        let count = lhs.count
        guard count == rhs.count, count >= 4 else { return false }

        return lhs.withUnsafeBytes { aRaw in
            rhs.withUnsafeBytes { bRaw in
                guard let pa = aRaw.bindMemory(to: UInt8.self).baseAddress,
                      let pb = bRaw.bindMemory(to: UInt8.self).baseAddress
                else { return false }

                // Exact byte-identical frames exit instantly via SIMD memcmp.
                if memcmp(pa, pb, count) == 0 {
                    return true
                }

                let chunkSize = 4_096
                var bufA = [Float](repeating: 0, count: chunkSize)
                var bufB = [Float](repeating: 0, count: chunkSize)
                var totalAbsDiff = 0.0
                var offset = 0

                while offset < count {
                    let n = min(chunkSize, count - offset)
                    let vn = vDSP_Length(n)
                    vDSP_vfltu8(pa + offset, 1, &bufA, 1, vn)
                    vDSP_vfltu8(pb + offset, 1, &bufB, 1, vn)
                    vDSP_vsub(bufB, 1, bufA, 1, &bufA, 1, vn)
                    vDSP_vabs(bufA, 1, &bufA, 1, vn)

                    var chunkMax: Float = 0
                    vDSP_maxv(bufA, 1, &chunkMax, vn)
                    if chunkMax > maxChannelDelta {
                        return false
                    }

                    var chunkSum: Float = 0
                    vDSP_sve(bufA, 1, &chunkSum, vn)
                    totalAbsDiff += Double(chunkSum)
                    offset += n
                }

                return (totalAbsDiff / Double(count)) < maxMeanDelta
            }
        }
    }
}

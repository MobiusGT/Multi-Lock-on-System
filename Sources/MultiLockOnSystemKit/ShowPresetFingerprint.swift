import CryptoKit
import Foundation

/// A canonical proper noun, title, or show-specific glossary entry injected into Stage 2 OCR
/// and Stage 2.5 STT translation.
public struct ShowGlossaryEntry: Identifiable, Equatable, Hashable, Codable, Sendable {
    public static let categories: [String] = ["Name", "Term", "Place", "Organization"]

    public var id: UUID
    public var term: String
    public var readingOrAlias: String
    public var category: String

    public init(
        id: UUID = UUID(),
        term: String,
        readingOrAlias: String = "",
        category: String = "Name"
    ) {
        self.id = id
        self.term = term
        self.readingOrAlias = readingOrAlias
        self.category = category
    }
}

/// What a per-show honorific rule does to a matching suffix (e.g. `-dono`, `-sama`).
public enum CustomHonorificAction: String, CaseIterable, Codable, Hashable, Sendable {
    case strip
    case keep
    case replaceWith
}

/// A per-show honorific override that refines the series-level `HonorificsPolicy`.
public struct CustomHonorificRule: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    /// Suffix without the leading hyphen, e.g. `dono`.
    public var suffix: String
    public var action: CustomHonorificAction
    /// Used only by `.replaceWith`, e.g. `Lord` or `Master`.
    public var replacement: String
    public var notes: String

    public init(
        id: UUID = UUID(),
        suffix: String,
        action: CustomHonorificAction,
        replacement: String = "",
        notes: String = ""
    ) {
        self.id = id
        self.suffix = Self.normalizedSuffix(suffix)
        self.action = action
        self.replacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            suffix: try c.decode(String.self, forKey: .suffix),
            action: try c.decode(CustomHonorificAction.self, forKey: .action),
            replacement: try c.decodeIfPresent(String.self, forKey: .replacement) ?? "",
            notes: try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        )
    }

    /// Trims whitespace and leading hyphens so `-dono`, ` dono` and `dono` collapse to one key.
    public static func normalizedSuffix(_ raw: String) -> String {
        String(raw.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "-" || $0 == "‐" }))
    }
}

/// Subtitle timing and OCR cleanup rules stored per Show Preset.
public struct TimingCleanupRules: Equatable, Hashable, Codable, Sendable {
    public var minDisplayDurationMs: Int
    public var mergeGapThresholdMs: Int
    public var fixDroppedSpaces: Bool
    public var fixILLSwaps: Bool
    public var resolveOverlaps: Bool

    public static let `default` = TimingCleanupRules(
        minDisplayDurationMs: 800,
        mergeGapThresholdMs: 150,
        fixDroppedSpaces: true,
        fixILLSwaps: true,
        resolveOverlaps: true
    )

    public init(
        minDisplayDurationMs: Int = 800,
        mergeGapThresholdMs: Int = 150,
        fixDroppedSpaces: Bool = true,
        fixILLSwaps: Bool = true,
        resolveOverlaps: Bool = true
    ) {
        self.minDisplayDurationMs = min(max(200, minDisplayDurationMs), 5000)
        self.mergeGapThresholdMs = min(max(0, mergeGapThresholdMs), 1000)
        self.fixDroppedSpaces = fixDroppedSpaces
        self.fixILLSwaps = fixILLSwaps
        self.resolveOverlaps = resolveOverlaps
    }
}

/// Pure, Codable snapshot of every semantic field on a `ShowPreset` that affects pipeline outputs.
public struct ShowPresetSnapshot: Equatable, Codable, Sendable {
    public var sourceLanguage: String
    public var bottomZone: NormalizedRect
    public var hasTopZone: Bool
    public var topZone: NormalizedRect
    public var exclusionMasks: [ExclusionMask]
    public var styleSampleFilenames: [String]
    public var timingRules: TimingCleanupRules
    public var glossaryEntries: [ShowGlossaryEntry]
    public var skipOPEDChaptersInOCR: Bool
    public var customHonorifics: [CustomHonorificRule]
    /// 12-13 Stage 2.5 honorific retention policy; part of the Stage 2.5 fingerprint.
    public var honorificsPolicy: HonorificsPolicy
    /// 12-14a export-only ASS typography. Deliberately excluded from `presetHash` and every stage
    /// fingerprint; encoded only when set so older readers and hashes are unaffected.
    public var assStyleProfile: ShowPresetASSStyleProfile?
    /// 12-14b unified Character Sheet, relationships, and confirmed WavLM Voice Bank. Deliberately
    /// excluded from `presetHash` and every Stage 1–3.5 cache fingerprint so editing characters or
    /// voiceprints never triggers redundant re-extraction.
    public var characterSheet: ShowCharacterSheet?
    /// 12-15b-1 export-only `[Script Info]` staff credits. Deliberately excluded from `presetHash`
    /// and every Stage 1–3.5 cache fingerprint.
    public var staffCredits: ShowStaffCredits?
    /// 12-15b-1 export-only filename template pattern. Deliberately excluded from `presetHash`
    /// and every Stage 1–3.5 cache fingerprint.
    public var exportFilenameTemplate: String?
    /// 12-20a-2 per-show local Season Translation Memory. Deliberately excluded from `presetHash`,
    /// every Stage 1–3.5 cache fingerprint, and `MasteringFingerprint`.
    public var translationMemory: SeasonTranslationMemory?
    /// 12-20a-2 per-show scoped OCR Correction Memory. Deliberately excluded from `presetHash`,
    /// every Stage 1–3.5 cache fingerprint, and `MasteringFingerprint`.
    public var ocrCorrectionMemory: OCRCorrectionMemory?
    /// 17d marked OP and ED ranges. Deliberately excluded from `presetHash` and every Stage 1–3.5 cache fingerprint.
    public var seasonSongMarks: SeasonSongMarks?
    /// 19e-2 texts that new episodes ignore. Deliberately excluded from `presetHash` and every Stage 1–3.5 cache fingerprint.
    public var showNoise: ShowNoiseRules?
    /// 18e openings, endings and saved song lines, without the files. Deliberately excluded from `presetHash` and every Stage 1–3.5
    /// cache fingerprint.
    public var series: ShowSeries?
    /// 21r (S-182): Explicit Stage 1 Subtitle OCR Language/Script setting, decoupled from spoken `sourceLanguage`.
    /// Optional with `nil` default (`nil` = `.auto` = `["en-US"]`) so existing snapshots and caches stay valid.
    public var subtitleOCRLanguage: SubtitleOCRLanguage?

    public init(
        sourceLanguage: String,
        bottomZone: NormalizedRect,
        hasTopZone: Bool,
        topZone: NormalizedRect,
        exclusionMasks: [ExclusionMask],
        styleSampleFilenames: [String],
        timingRules: TimingCleanupRules,
        glossaryEntries: [ShowGlossaryEntry],
        skipOPEDChaptersInOCR: Bool = false,
        customHonorifics: [CustomHonorificRule] = [],
        honorificsPolicy: HonorificsPolicy = .flagMismatches,
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        characterSheet: ShowCharacterSheet? = nil,
        staffCredits: ShowStaffCredits? = nil,
        exportFilenameTemplate: String? = nil,
        translationMemory: SeasonTranslationMemory? = nil,
        ocrCorrectionMemory: OCRCorrectionMemory? = nil,
        seasonSongMarks: SeasonSongMarks? = nil,
        showNoise: ShowNoiseRules? = nil,
        series: ShowSeries? = nil,
        subtitleOCRLanguage: SubtitleOCRLanguage? = nil
    ) {
        self.sourceLanguage = sourceLanguage
        self.bottomZone = bottomZone
        self.hasTopZone = hasTopZone
        self.topZone = topZone
        self.exclusionMasks = exclusionMasks
        self.styleSampleFilenames = styleSampleFilenames
        self.timingRules = timingRules
        self.glossaryEntries = glossaryEntries
        self.skipOPEDChaptersInOCR = skipOPEDChaptersInOCR
        self.customHonorifics = customHonorifics
        self.honorificsPolicy = honorificsPolicy
        self.assStyleProfile = assStyleProfile
        self.characterSheet = characterSheet
        self.staffCredits = staffCredits.flatMap { $0.isEmpty ? nil : $0 }
        let trimmedTemplate = exportFilenameTemplate?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.exportFilenameTemplate = (trimmedTemplate?.isEmpty == false) ? trimmedTemplate : nil
        self.translationMemory = (translationMemory?.isEmpty == true) ? nil : translationMemory
        self.ocrCorrectionMemory = (ocrCorrectionMemory?.isEmpty == true) ? nil : ocrCorrectionMemory
        self.seasonSongMarks = (seasonSongMarks?.isEmpty == true) ? nil : seasonSongMarks
        self.showNoise = (showNoise?.isEmpty == true) ? nil : showNoise
        self.series = series?.shared
        self.subtitleOCRLanguage = (subtitleOCRLanguage == .auto) ? nil : subtitleOCRLanguage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceLanguage = try c.decode(String.self, forKey: .sourceLanguage)
        bottomZone = try c.decode(NormalizedRect.self, forKey: .bottomZone)
        hasTopZone = try c.decode(Bool.self, forKey: .hasTopZone)
        topZone = try c.decode(NormalizedRect.self, forKey: .topZone)
        exclusionMasks = try c.decode([ExclusionMask].self, forKey: .exclusionMasks)
        styleSampleFilenames = try c.decode([String].self, forKey: .styleSampleFilenames)
        timingRules = try c.decode(TimingCleanupRules.self, forKey: .timingRules)
        glossaryEntries = try c.decode([ShowGlossaryEntry].self, forKey: .glossaryEntries)
        skipOPEDChaptersInOCR = try c.decodeIfPresent(Bool.self, forKey: .skipOPEDChaptersInOCR) ?? false
        customHonorifics = try c.decodeIfPresent([CustomHonorificRule].self, forKey: .customHonorifics) ?? []
        honorificsPolicy = try c.decodeIfPresent(HonorificsPolicy.self, forKey: .honorificsPolicy) ?? .flagMismatches
        assStyleProfile = try c.decodeIfPresent(ShowPresetASSStyleProfile.self, forKey: .assStyleProfile)
        characterSheet = try c.decodeIfPresent(ShowCharacterSheet.self, forKey: .characterSheet)
        let decodedCredits = try c.decodeIfPresent(ShowStaffCredits.self, forKey: .staffCredits)
        staffCredits = decodedCredits.flatMap { $0.isEmpty ? nil : $0 }
        let decodedTemplate = try c.decodeIfPresent(String.self, forKey: .exportFilenameTemplate)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        exportFilenameTemplate = (decodedTemplate?.isEmpty == false) ? decodedTemplate : nil
        let decodedTM = try c.decodeIfPresent(SeasonTranslationMemory.self, forKey: .translationMemory)
        translationMemory = (decodedTM?.isEmpty == true) ? nil : decodedTM
        let decodedOCR = try c.decodeIfPresent(OCRCorrectionMemory.self, forKey: .ocrCorrectionMemory)
        ocrCorrectionMemory = (decodedOCR?.isEmpty == true) ? nil : decodedOCR
        let decodedSongs = try c.decodeIfPresent(SeasonSongMarks.self, forKey: .seasonSongMarks)
        seasonSongMarks = (decodedSongs?.isEmpty == true) ? nil : decodedSongs
        let decodedNoise = try c.decodeIfPresent(ShowNoiseRules.self, forKey: .showNoise)
        showNoise = (decodedNoise?.isEmpty == true) ? nil : decodedNoise
        series = try c.decodeIfPresent(ShowSeries.self, forKey: .series)?.shared
        let decodedOCRLang = try c.decodeIfPresent(SubtitleOCRLanguage.self, forKey: .subtitleOCRLanguage)
        subtitleOCRLanguage = (decodedOCRLang == .auto) ? nil : decodedOCRLang
    }
}

/// Computes deterministic SHA-256 hashes over Show Presets and Show Glossaries for Stage Cache
/// invalidation, and declares which downstream stages become stale on each preset mutation.
public enum ShowPresetFingerprint: Sendable {
    /// Deterministic SHA-256 hex digest of Show Glossary entries (order-independent, whitespace-trimmed).
    public static func glossaryHash(entries: [ShowGlossaryEntry]) -> String {
        let canonicalLines = entries
            .map { entry -> String in
                let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
                let alias = entry.readingOrAlias.trimmingCharacters(in: .whitespacesAndNewlines)
                let cat = entry.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return "\(term)\u{1F}\(alias)\u{1F}\(cat)"
            }
            .filter { !$0.hasPrefix("\u{1F}") }
            .sorted()

        return sha256Hex(canonicalLines.joined(separator: "\n"))
    }

    /// Deterministic SHA-256 hex digest of Include Zones and Exclusion Masks.
    public static func zonesHash(
        bottomZone: NormalizedRect,
        hasTopZone: Bool,
        topZone: NormalizedRect,
        exclusionMasks: [ExclusionMask]
    ) -> String {
        var parts: [String] = [
            "bottom:\(quantize(bottomZone))",
            "hasTop:\(hasTopZone ? 1 : 0)",
        ]
        if hasTopZone {
            parts.append("top:\(quantize(topZone))")
        }
        let sortedMasks = exclusionMasks
            .map { quantize($0.rect) }
            .sorted()
        for mask in sortedMasks {
            parts.append("mask:\(mask)")
        }
        return sha256Hex(parts.joined(separator: "|"))
    }

    /// Deterministic SHA-256 hex digest of the full semantic Show Preset configuration.
    public static func presetHash(snapshot: ShowPresetSnapshot) -> String {
        let lang = ISO639Language.canonical(snapshot.sourceLanguage) ?? snapshot.sourceLanguage.lowercased()
        let zones = zonesHash(
            bottomZone: snapshot.bottomZone,
            hasTopZone: snapshot.hasTopZone,
            topZone: snapshot.topZone,
            exclusionMasks: snapshot.exclusionMasks
        )
        let samples = snapshot.styleSampleFilenames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted()
            .joined(separator: ",")
        let timing = [
            "\(snapshot.timingRules.minDisplayDurationMs)",
            "\(snapshot.timingRules.mergeGapThresholdMs)",
            snapshot.timingRules.fixDroppedSpaces ? "1" : "0",
            snapshot.timingRules.fixILLSwaps ? "1" : "0",
            snapshot.timingRules.resolveOverlaps ? "1" : "0",
        ].joined(separator: ":")
        let glossary = glossaryHash(entries: snapshot.glossaryEntries)

        var lines = [
            "lang=\(lang)",
            "zones=\(zones)",
            "samples=\(samples)",
            snapshot.skipOPEDChaptersInOCR ? "skipOPED=1" : "skipOPED=0",
            "timing=\(timing)",
            "glossary=\(glossary)",
        ]
        // Appended only when present so hashes of presets without custom honorifics stay stable.
        if !snapshot.customHonorifics.isEmpty {
            let rules = snapshot.customHonorifics
                .map { "\($0.suffix.lowercased())\u{1F}\($0.action.rawValue)\u{1F}\($0.replacement)" }
                .sorted()
                .joined(separator: "\n")
            lines.append("honorifics=\(sha256Hex(rules))")
        }
        if let ocrLang = snapshot.subtitleOCRLanguage, ocrLang != .auto {
            lines.append("ocrLang=\(ocrLang.rawValue)")
        }
        let payload = lines.joined(separator: "\n")

        return sha256Hex(payload)
    }

    /// Stages whose cached outputs become stale when Show Glossary entries change.
    /// Stage 1 (cue detection) and Stage 1.5 (raw audio STT) remain valid!
    public static func stagesInvalidatedByGlossaryChange() -> [PipelineStage] {
        [.stage2VisionOCR, .stage25Enrichment, .stage35TranslationQA]
    }

    /// Stages invalidated when Include Zones or Exclusion Masks change.
    public static func stagesInvalidatedByZoneChange() -> [PipelineStage] {
        [.stage1CueDetection, .stage2VisionOCR, .stage25Enrichment, .stage35TranslationQA]
    }

    /// 21r (S-182): Stages invalidated when the explicit Stage 1 Subtitle OCR Language changes.
    public static func stagesInvalidatedBySubtitleOCRLanguageChange() -> [PipelineStage] {
        [.stage1CueDetection, .stage2VisionOCR, .stage35TranslationQA]
    }

    /// Stages invalidated when Target Style Samples change.
    public static func stagesInvalidatedByStyleSampleChange() -> [PipelineStage] {
        [.stage2VisionOCR, .stage35TranslationQA]
    }

    /// 12-14a: ASS typography only affects `.ass` rendering and export, so no stage cache goes stale.
    public static func stagesInvalidatedByASSStyleProfileChange() -> [PipelineStage] {
        []
    }

    /// 12-14b: Character Sheet, relationships, and confirmed voice profiles never invalidate Stage 1–3.5 caches.
    public static func stagesInvalidatedByCharacterSheetChange() -> [PipelineStage] {
        []
    }

    /// 12-15b-1: Staff Credits and Export Filename Templates only affect export headers and paths,
    /// so no Stage 1–3.5 cache goes stale.
    public static func stagesInvalidatedByExportMetadataChange() -> [PipelineStage] {
        []
    }

    /// 12-20a-2: Season Translation Memory and OCR Correction Memory are opt-in review helpers and
    /// never invalidate Stage 1–3.5 extraction caches or `MasteringFingerprint`.
    public static func stagesInvalidatedByMemoryChange() -> [PipelineStage] {
        []
    }

    private static func quantize(_ rect: NormalizedRect) -> String {
        let c = rect.clamped()
        let locale = Locale(identifier: "en_US_POSIX")
        return String(format: "%.5f,%.5f,%.5f,%.5f", locale: locale, c.x, c.y, c.width, c.height)
    }

    private static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

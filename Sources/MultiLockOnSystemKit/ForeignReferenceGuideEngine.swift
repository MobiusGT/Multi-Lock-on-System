import CryptoKit
import Foundation

// MARK: - 21s (S-183) Cross-Language Foreign Reference Guide Engine

/// Guided Stage 1 extraction strategy when an optional foreign-language subtitle track is attached
/// to a Hardsub video job.
public enum ForeignReferenceGuideMode: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    /// Merge offset-adjusted foreign dialogue intervals expanded by ±1.0 s and pass `ranges:` into
    /// Stage 1 scan + `Stage1TimingPass`, preserving native hardsub appear/disappear timings.
    case windowedScan = "windowed_scan"
    /// Skip full-episode scanning and `Stage1TimingPass`; sample 3-frame temporal medians strictly
    /// inside offset-adjusted foreign dialogue cues via batched `compositeCrop` + Vision.
    case exactTimingOverlay = "exact_timing_overlay"
    /// Run normal Stage 1 scanning and apply only post-OCR structural metadata, signs, and karaoke transfer.
    case offMetadataOnly = "off_metadata_only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .windowedScan: "Windowed Scan (Hardsub Timing)"
        case .exactTimingOverlay: "Exact Timing Overlay (Fastest)"
        case .offMetadataOnly: "Off / Metadata Only"
        }
    }

    public var shortTitle: String {
        switch self {
        case .windowedScan: "Windowed Scan"
        case .exactTimingOverlay: "Exact Timing Overlay"
        case .offMetadataOnly: "Off / Metadata Only"
        }
    }

    public var shortDescription: String {
        switch self {
        case .windowedScan:
            "Scans only ±1.0 s around foreign dialogue cues to skip empty action stretches while preserving exact hardsub timing."
        case .exactTimingOverlay:
            "Skips full-episode scanning and reads 3-frame temporal medians strictly inside each foreign dialogue cue."
        case .offMetadataOnly:
            "Runs standard extraction and transfers speakers, italics, top alignment, signs, and Romaji karaoke."
        }
    }
}

/// Persisted job-level foreign reference configuration stored as optional JSON (`nil` default for SwiftData safety).
/// Never serialized into `ASSReviewMetadata` exports so zero local file paths ever leave this Mac.
public struct ForeignReferenceConfig: Codable, Equatable, Hashable, Sendable {
    public static let offsetBoundsMs: ClosedRange<Int> = -3_600_000...3_600_000

    public var filePath: String
    public var fileName: String
    public var format: SubtitleImportFormat
    public var offsetMs: Int
    public var mode: ForeignReferenceGuideMode
    public var importPositionedSigns: Bool
    public var harvestRomajiKaraoke: Bool
    public var hintProperNouns: Bool
    public var dialogueCount: Int
    public var signCount: Int
    public var romajiKaraokeCount: Int
    public var isLatinScript: Bool
    public var contentDigest: String

    public init(
        filePath: String,
        fileName: String,
        format: SubtitleImportFormat,
        offsetMs: Int = 0,
        mode: ForeignReferenceGuideMode = .windowedScan,
        importPositionedSigns: Bool = false,
        harvestRomajiKaraoke: Bool = false,
        hintProperNouns: Bool = false,
        dialogueCount: Int = 0,
        signCount: Int = 0,
        romajiKaraokeCount: Int = 0,
        isLatinScript: Bool = false,
        contentDigest: String = ""
    ) {
        self.filePath = filePath
        self.fileName = fileName
        self.format = format
        self.offsetMs = Self.clampOffset(offsetMs)
        self.mode = mode
        self.importPositionedSigns = importPositionedSigns
        self.harvestRomajiKaraoke = harvestRomajiKaraoke
        self.hintProperNouns = hintProperNouns
        self.dialogueCount = max(0, dialogueCount)
        self.signCount = max(0, signCount)
        self.romajiKaraokeCount = max(0, romajiKaraokeCount)
        self.isLatinScript = isLatinScript
        self.contentDigest = contentDigest
    }

    public static func clampOffset(_ ms: Int) -> Int {
        min(max(ms, offsetBoundsMs.lowerBound), offsetBoundsMs.upperBound)
    }

    /// Compact, path-free cache fingerprint fragment included in Stage 1 cache keys ONLY when a
    /// foreign reference track is actively guiding extraction.
    public var stage1FingerprintComponent: String {
        "ref=\(contentDigest)|mode=\(mode.rawValue)|off=\(offsetMs)|signs=\(importPositionedSigns ? 1 : 0)|kara=\(harvestRomajiKaraoke ? 1 : 0)|hint=\(hintProperNouns ? 1 : 0)"
    }
}

/// Classification bucket for parsed events from a foreign reference subtitle file.
public enum ForeignReferenceEventKind: String, Equatable, Sendable {
    case dialogue
    case sign
    case romajiKaraoke
    case otherKaraoke
}

/// One offset-adjusted foreign dialogue cue used for guided Stage 1 OCR and metadata transfer.
public struct ForeignReferenceDialogueCue: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let index: Int
    public let startMs: Int
    public let endMs: Int
    public let text: String
    public let actor: String
    public let isItalic: Bool
    public let isTopZone: Bool
    public let styleName: String

    public var zone: ZoneKind { isTopZone ? .top : .bottom }

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        actor: String = "",
        isItalic: Bool = false,
        isTopZone: Bool = false,
        styleName: String = "Default"
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.actor = actor
        self.isItalic = isItalic
        self.isTopZone = isTopZone
        self.styleName = styleName
    }
}

/// One offset-adjusted positioned sign/typeset event from a foreign `.ass`/`.ssa` reference track.
public struct ForeignReferenceSignEvent: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let index: Int
    public let startMs: Int
    public let endMs: Int
    public let text: String
    public let styleName: String
    public let actor: String
    public let signComment: String
    public let isItalic: Bool
    public let isTopZone: Bool
    public let textColorHex: String
    public let typesetBounds: NormalizedRect?
    public let importedASS: ImportedASSCueState?

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        styleName: String,
        actor: String = "",
        signComment: String = "",
        isItalic: Bool = false,
        isTopZone: Bool = false,
        textColorHex: String = "",
        typesetBounds: NormalizedRect? = nil,
        importedASS: ImportedASSCueState? = nil
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.styleName = styleName
        self.actor = actor
        self.signComment = signComment
        self.isItalic = isItalic
        self.isTopZone = isTopZone
        self.textColorHex = textColorHex
        self.typesetBounds = typesetBounds
        self.importedASS = importedASS
    }
}

/// One offset-adjusted language-independent Japanese Romaji `\k`/`\kf`/`\ko`/`\K` karaoke line.
public struct ForeignReferenceKaraokeEvent: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let index: Int
    public let startMs: Int
    public let endMs: Int
    public let romajiText: String
    public let styleName: String
    public let cueKaraoke: CueKaraoke
    public let rawSourceText: String
    public let leadCs: Int

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        romajiText: String,
        styleName: String,
        cueKaraoke: CueKaraoke,
        rawSourceText: String,
        leadCs: Int = 0
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.romajiText = romajiText
        self.styleName = styleName
        self.cueKaraoke = cueKaraoke
        self.rawSourceText = rawSourceText
        self.leadCs = max(0, leadCs)
    }
}

/// Complete classified representation of an attached foreign reference subtitle file.
public struct ForeignReferenceTrack: Equatable, Sendable {
    public let fileName: String
    public let format: SubtitleImportFormat
    public let offsetMs: Int
    public let videoWidth: Int
    public let videoHeight: Int
    public let dialogue: [ForeignReferenceDialogueCue]
    public let signs: [ForeignReferenceSignEvent]
    public let romajiKaraoke: [ForeignReferenceKaraokeEvent]
    public let excludedOtherKaraokeCount: Int
    public let assHeader: ImportedASSHeader?
    public let isLatinScript: Bool
    public let contentDigest: String

    public init(
        fileName: String,
        format: SubtitleImportFormat,
        offsetMs: Int,
        videoWidth: Int,
        videoHeight: Int,
        dialogue: [ForeignReferenceDialogueCue],
        signs: [ForeignReferenceSignEvent],
        romajiKaraoke: [ForeignReferenceKaraokeEvent],
        excludedOtherKaraokeCount: Int = 0,
        assHeader: ImportedASSHeader? = nil,
        isLatinScript: Bool,
        contentDigest: String
    ) {
        self.fileName = fileName
        self.format = format
        self.offsetMs = offsetMs
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.dialogue = dialogue
        self.signs = signs
        self.romajiKaraoke = romajiKaraoke
        self.excludedOtherKaraokeCount = excludedOtherKaraokeCount
        self.assHeader = assHeader
        self.isLatinScript = isLatinScript
        self.contentDigest = contentDigest
    }

    public func defaultConfig(
        filePath: String,
        mode: ForeignReferenceGuideMode = .windowedScan
    ) -> ForeignReferenceConfig {
        ForeignReferenceConfig(
            filePath: filePath,
            fileName: fileName,
            format: format,
            offsetMs: offsetMs,
            mode: mode,
            importPositionedSigns: format.isASSFamily && !signs.isEmpty,
            harvestRomajiKaraoke: format.isASSFamily && !romajiKaraoke.isEmpty,
            hintProperNouns: isLatinScript,
            dialogueCount: dialogue.count,
            signCount: signs.count,
            romajiKaraokeCount: romajiKaraoke.count,
            isLatinScript: isLatinScript,
            contentDigest: contentDigest
        )
    }
}

/// Pre-OCR Sync Probe evaluation for Exact Timing Overlay.
public struct ForeignSyncProbeResult: Equatable, Sendable {
    public let probedCount: Int
    public let visibleTextCount: Int
    public let blankCount: Int
    public let blankRatio: Double
    public let shouldWarn: Bool

    public var summaryText: String {
        "\(visibleTextCount) of \(probedCount) cues had visible text"
    }

    public init(
        probedCount: Int,
        visibleTextCount: Int,
        blankRatioThreshold: Double = ForeignReferenceGuideEngine.syncProbeBlankRatioThreshold
    ) {
        let clampedTotal = max(0, probedCount)
        let clampedVisible = min(max(0, visibleTextCount), clampedTotal)
        self.probedCount = clampedTotal
        self.visibleTextCount = clampedVisible
        self.blankCount = clampedTotal - clampedVisible
        self.blankRatio = clampedTotal > 0 ? Double(self.blankCount) / Double(clampedTotal) : 0.0
        self.shouldWarn = clampedTotal > 0 && self.blankRatio > blankRatioThreshold
    }
}

public struct ForeignSyncOffsetCandidate: Equatable, Sendable {
    public let offsetMs: Int
    public let probeResult: ForeignSyncProbeResult

    public init(offsetMs: Int, probeResult: ForeignSyncProbeResult) {
        self.offsetMs = ForeignReferenceConfig.clampOffset(offsetMs)
        self.probeResult = probeResult
    }
}

public struct ForeignSyncOffsetSweepPlan: Equatable, Sendable {
    public let currentOffsetMs: Int

    public init(currentOffsetMs: Int) {
        self.currentOffsetMs = ForeignReferenceConfig.clampOffset(currentOffsetMs)
    }

    public var coarseOffsetsMs: [Int] {
        let deltas: [Int] = [0] + stride(from: 1_000, through: 15_000, by: 1_000).flatMap { [-$0, $0] }
        return offsets(around: [currentOffsetMs], deltas: deltas)
    }

    public func fineOffsetsMs(around peaks: [Int]) -> [Int] {
        offsets(around: peaks, deltas: Array(stride(from: -750, through: 750, by: 250)))
    }

    private func offsets(around peaks: [Int], deltas: [Int]) -> [Int] {
        var seen = Set<Int>()
        return peaks.flatMap { peak in
            let center = ForeignReferenceConfig.clampOffset(peak)
            return deltas.map { ForeignReferenceConfig.clampOffset(center + $0) }
        }.filter { seen.insert($0).inserted }
    }

    public func ranked(_ candidates: [ForeignSyncOffsetCandidate]) -> [ForeignSyncOffsetCandidate] {
        candidates.sorted { lhs, rhs in
            let a = lhs.probeResult, b = rhs.probeResult
            if a.visibleTextCount != b.visibleTextCount { return a.visibleTextCount > b.visibleTextCount }
            if a.blankRatio != b.blankRatio { return a.blankRatio < b.blankRatio }
            let left = abs(lhs.offsetMs - currentOffsetMs), right = abs(rhs.offsetMs - currentOffsetMs)
            return left == right ? lhs.offsetMs < rhs.offsetMs : left < right
        }
    }
}

public struct ForeignSyncOffsetEstimate: Equatable, Sendable {
    public let recommendedOffsetMs: Int?
    public let probeResult: ForeignSyncProbeResult
    public let baselineResult: ForeignSyncProbeResult
    public let testedOffsetsCount: Int

    public var statusSummary: String {
        guard let offset = recommendedOffsetMs else { return "No clear offset found within ±15 s — try Windowed Scan" }
        let signed = offset.formatted(.number.sign(strategy: .always()))
        return "Estimated \(signed) ms (\(probeResult.visibleTextCount) of \(probeResult.probedCount) cues matched)"
    }
}

public struct ForeignGapRescuePlan: Equatable, Sendable {
    public let cuesToRescue: [ForeignReferenceDialogueCue]
    public let skippedReason: String?
}

extension CachedStage1Cue {
    public var isForeignDialogueCandidate: Bool {
        !isSign && !isTypeset && !isTypesetSweepProbe && !isNoise
    }
}

/// One cue produced by Exact Timing Overlay before/after adjacent duplicate deduplication.
public struct ExactOverlayCueCandidate: Equatable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var zone: ZoneKind
    public var ocrText: String
    public var confidence: Double
    public var cropFilename: String?
    public var effectiveCropRect: NormalizedRect?
    public var wasAutoExpanded: Bool
    public var clippedEdges: [String]
    public var foreignReferenceText: String
    public var actor: String
    public var isItalic: Bool
    public var isTopZone: Bool

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        zone: ZoneKind = .bottom,
        ocrText: String,
        confidence: Double = 1.0,
        cropFilename: String? = nil,
        effectiveCropRect: NormalizedRect? = nil,
        wasAutoExpanded: Bool = false,
        clippedEdges: [String] = [],
        foreignReferenceText: String,
        actor: String = "",
        isItalic: Bool = false,
        isTopZone: Bool = false
    ) {
        self.id = id
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.zone = zone
        self.ocrText = ocrText
        self.confidence = confidence
        self.cropFilename = cropFilename
        self.effectiveCropRect = effectiveCropRect
        self.wasAutoExpanded = wasAutoExpanded
        self.clippedEdges = clippedEdges
        self.foreignReferenceText = foreignReferenceText
        self.actor = actor
        self.isItalic = isItalic
        self.isTopZone = isTopZone
    }
}

/// Result of matching a hardsub/bitmap OCR cue against foreign dialogue cues by temporal overlap.
public struct ForeignDialogueOverlapMatch: Equatable, Sendable {
    public let primary: ForeignReferenceDialogueCue
    public let matchedCues: [ForeignReferenceDialogueCue]
    public let combinedForeignText: String
    public let overlapMs: Int

    public init(
        primary: ForeignReferenceDialogueCue,
        matchedCues: [ForeignReferenceDialogueCue],
        combinedForeignText: String,
        overlapMs: Int
    ) {
        self.primary = primary
        self.matchedCues = matchedCues
        self.combinedForeignText = combinedForeignText
        self.overlapMs = overlapMs
    }
}

/// Outcome of lock-respecting structural metadata transfer onto a cue.
public struct ForeignMetadataTransferResult: Equatable, Sendable {
    public let speakerLabel: String
    public let isItalic: Bool
    public let zone: ZoneKind
    public let foreignReferenceText: String?
    public let didMutateMetadata: Bool

    public init(
        speakerLabel: String,
        isItalic: Bool,
        zone: ZoneKind,
        foreignReferenceText: String?,
        didMutateMetadata: Bool
    ) {
        self.speakerLabel = speakerLabel
        self.isItalic = isItalic
        self.zone = zone
        self.foreignReferenceText = foreignReferenceText
        self.didMutateMetadata = didMutateMetadata
    }
}

/// Flagging result when OCR text is empty or severely truncated compared to its attached foreign line.
public enum ForeignOCRCoverageIssue: Equatable, Sendable {
    case emptyOCR
    case truncatedOCR(ratio: Double)

    public var flagReason: CueFlagReason {
        switch self {
        case .emptyOCR: .missingOCRFromForeign
        case .truncatedOCR: .truncatedOCRFromForeign
        }
    }
}

/// Harvested Romaji `\k` karaoke payload ready to install into the episode's Karaoke state.
public struct HarvestedRomajiKaraokeResult: Equatable, Sendable {
    public let document: KaraokeDocument
    public let rawLyrics: String
    public let songStartMs: Int
    public let songEndMs: Int
    public let harvestedLineCount: Int
    public let preservedProtectedLineCount: Int

    public init(
        document: KaraokeDocument,
        rawLyrics: String,
        songStartMs: Int,
        songEndMs: Int,
        harvestedLineCount: Int,
        preservedProtectedLineCount: Int
    ) {
        self.document = document
        self.rawLyrics = rawLyrics
        self.songStartMs = songStartMs
        self.songEndMs = songEndMs
        self.harvestedLineCount = harvestedLineCount
        self.preservedProtectedLineCount = preservedProtectedLineCount
    }
}

// MARK: - Engine Implementation

public enum ForeignReferenceGuideEngine: Sendable {
    /// Blank OCR ratio threshold above which Pre-OCR Sync Probe pauses and warns (`> 30%`).
    public static let syncProbeBlankRatioThreshold: Double = 0.30
    /// Default truncation threshold (`< 30%` expected length ratio on multi-word foreign lines).
    public static let truncationRatioThreshold: Double = 0.30
    /// Windowed scan expansion before and after each offset-adjusted foreign dialogue cue (`±1.0 s`).
    public static let defaultWindowExpandMs: Int = 1_000
    /// Default number of evenly spread cues sampled during Pre-OCR Sync Probe (8–10 cues).
    public static let defaultSyncProbeCueCount: Int = 10

    // MARK: 1. Parsing & Event Classification

    /// Parses and classifies a local foreign subtitle file using `SubtitleImportEngine` (32 MB /
    /// 100k events / binary-NUL bounds).
    public static func loadAndClassify(
        url: URL,
        offsetMs: Int = 0,
        limits: SubtitleImportLimits = .default
    ) throws -> ForeignReferenceTrack {
        let imported = try SubtitleImportEngine.parse(url: url, limits: limits)
        return classify(imported, offsetMs: offsetMs)
    }

    /// Parses and classifies in-memory subtitle text using `SubtitleImportEngine`.
    public static func parseAndClassify(
        content: String,
        fileName: String,
        formatHint: SubtitleImportFormat? = nil,
        offsetMs: Int = 0,
        limits: SubtitleImportLimits = .default
    ) throws -> ForeignReferenceTrack {
        let imported = try SubtitleImportEngine.parse(
            content: content,
            fileName: fileName,
            formatHint: formatHint,
            limits: limits
        )
        return classify(imported, offsetMs: offsetMs)
    }

    /// Classifies an already-parsed `SubtitleImportResult` into Dialogue, Signs, and Romaji `\k` Karaoke
    /// with constant `offsetMs` applied cleanly to every event.
    public static func classify(
        _ result: SubtitleImportResult,
        offsetMs: Int = 0
    ) -> ForeignReferenceTrack {
        let clampedOffset = ForeignReferenceConfig.clampOffset(offsetMs)
        var dialogue: [ForeignReferenceDialogueCue] = []
        var signs: [ForeignReferenceSignEvent] = []
        var romajiKaraoke: [ForeignReferenceKaraokeEvent] = []
        var excludedOtherKaraoke = 0
        var hasher = SHA256()
        hasher.update(data: Data("\(result.document.format.rawValue)|\(result.videoWidth)x\(result.videoHeight)|".utf8))

        let playResW = max(1, result.document.assHeader?.playResX ?? result.videoWidth)
        let playResH = max(1, result.document.assHeader?.playResY ?? result.videoHeight)

        for cue in result.cues {
            guard let shifted = shiftTiming(startMs: cue.startMs, endMs: cue.endMs, offsetMs: clampedOffset) else {
                continue
            }

            let rawEvent = cue.importedASS?.events.first
            let styleName = rawEvent?.style ?? (cue.isSign ? "Sign" : (cue.zone == .top ? "Top" : "Default"))
            let rawText = rawEvent?.text ?? cue.text
            let actor = !cue.speakerLabel.isEmpty ? cue.speakerLabel : (rawEvent?.actor ?? "")
            let cleanText = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)

            hasher.update(data: Data("\(cue.startMs)-\(cue.endMs)|\(styleName)|\(actor)|\(rawText)\n".utf8))

            let assTags = inspectASSTags(in: rawText)
            let hasKaraoke = cue.karaoke != nil || assTags.hasKaraokeTag
            let isItalic = cue.isItalic || assTags.isItalic
            let isTop = cue.zone == .top || assTags.isTopAlignment || isTopStyleName(styleName)

            let kind = classifyEvent(
                visibleText: cleanText,
                styleName: styleName,
                isCueMarkedSign: cue.isSign || cue.isTypeset,
                hasPositionTag: assTags.hasPositionTag,
                hasKaraokeTag: hasKaraoke
            )

            switch kind {
            case .romajiKaraoke:
                let parsedKaraoke = cue.karaoke ?? CueKaraoke(sourceText: rawText)
                let visibleRomaji = parsedKaraoke.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !visibleRomaji.isEmpty {
                    romajiKaraoke.append(ForeignReferenceKaraokeEvent(
                        index: romajiKaraoke.count + 1,
                        startMs: shifted.startMs,
                        endMs: shifted.endMs,
                        romajiText: visibleRomaji,
                        styleName: styleName,
                        cueKaraoke: parsedKaraoke,
                        rawSourceText: rawText,
                        leadCs: parsedKaraoke.leadCs
                    ))
                }

            case .otherKaraoke:
                excludedOtherKaraoke += 1

            case .sign:
                guard !cleanText.isEmpty || cue.importedASS != nil else { continue }
                let bounds = cue.typesetBounds ?? assTags.normalizedBounds(playResX: playResW, playResY: playResH)
                let shiftedASS = cue.importedASS.map { shiftImportedASSState($0, offsetMs: clampedOffset, startMs: shifted.startMs, endMs: shifted.endMs) }
                let comment = !cue.signComment.isEmpty ? cue.signComment : (styleName.isEmpty ? "Sign" : styleName)
                signs.append(ForeignReferenceSignEvent(
                    index: signs.count + 1,
                    startMs: shifted.startMs,
                    endMs: shifted.endMs,
                    text: cleanText,
                    styleName: styleName,
                    actor: actor,
                    signComment: comment,
                    isItalic: isItalic,
                    isTopZone: isTop,
                    textColorHex: cue.textColorHex,
                    typesetBounds: bounds,
                    importedASS: shiftedASS
                ))

            case .dialogue:
                guard !cleanText.isEmpty else { continue }
                dialogue.append(ForeignReferenceDialogueCue(
                    index: dialogue.count + 1,
                    startMs: shifted.startMs,
                    endMs: shifted.endMs,
                    text: cleanText,
                    actor: actor,
                    isItalic: isItalic,
                    isTopZone: isTop,
                    styleName: styleName
                ))
            }
        }

        // Also harvest Aegisub `Comment: ... karaoke` Romaji source lines when Dialogue events only carry `fx` rows.
        if romajiKaraoke.isEmpty, let preservedComments = result.document.assHeader?.preservedComments {
            for comment in preservedComments {
                guard let shifted = shiftTiming(startMs: comment.startMs, endMs: comment.endMs, offsetMs: clampedOffset) else {
                    continue
                }
                let tags = inspectASSTags(in: comment.text)
                let isKaraokeComment = comment.effect.lowercased().contains("karaoke") || tags.hasKaraokeTag
                guard isKaraokeComment, tags.hasKaraokeTag else { continue }
                let parsed = CueKaraoke(sourceText: comment.text)
                let visible = parsed.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !visible.isEmpty, isJapaneseRomaji(visible, styleName: comment.style) else { continue }
                hasher.update(data: Data("k:\(comment.startMs)-\(comment.endMs)|\(comment.style)|\(comment.text)\n".utf8))
                romajiKaraoke.append(ForeignReferenceKaraokeEvent(
                    index: romajiKaraoke.count + 1,
                    startMs: shifted.startMs,
                    endMs: shifted.endMs,
                    romajiText: visible,
                    styleName: comment.style,
                    cueKaraoke: parsed,
                    rawSourceText: comment.text,
                    leadCs: parsed.leadCs
                ))
            }
        }

        let digest = hasher.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
        let latin = isLatinScriptTrack(dialogue)

        return ForeignReferenceTrack(
            fileName: result.document.sourceFileName,
            format: result.document.format,
            offsetMs: clampedOffset,
            videoWidth: result.videoWidth,
            videoHeight: result.videoHeight,
            dialogue: dialogue,
            signs: signs,
            romajiKaraoke: romajiKaraoke,
            excludedOtherKaraokeCount: excludedOtherKaraoke,
            assHeader: result.document.assHeader,
            isLatinScript: latin,
            contentDigest: digest
        )
    }

    /// Classifies a single subtitle event into Dialogue, Sign, Romaji Karaoke, or non-Romaji Karaoke.
    public static func classifyEvent(
        visibleText: String,
        styleName: String,
        isCueMarkedSign: Bool,
        hasPositionTag: Bool,
        hasKaraokeTag: Bool
    ) -> ForeignReferenceEventKind {
        if hasKaraokeTag {
            return isJapaneseRomaji(visibleText, styleName: styleName) ? .romajiKaraoke : .otherKaraoke
        }
        if isCueMarkedSign || hasPositionTag || isSignStyleName(styleName) {
            return .sign
        }
        return .dialogue
    }

    // MARK: 2. Exact Timing Overlay Sampling & Adjacent Deduplication

    /// Computes `[start + 20%, mid, end - 20%]` temporal-median sample timestamps strictly inside
    /// an offset-adjusted foreign dialogue cue, clamped cleanly for short cues and video bounds.
    public static func exactOverlaySampleTimestampsMs(
        startMs: Int,
        endMs: Int,
        maxVideoMs: Int? = nil
    ) -> [Int] {
        let clampedLow = max(0, maxVideoMs.map { min(startMs, $0) } ?? startMs)
        let clampedHigh = max(clampedLow, maxVideoMs.map { min(endMs, $0) } ?? endMs)
        let duration = clampedHigh - clampedLow
        guard duration >= 60 else {
            return [clampedLow + duration / 2]
        }

        let inset = Int((Double(duration) * 0.20).rounded())
        let first = min(clampedHigh, max(clampedLow, clampedLow + inset))
        let mid = clampedLow + duration / 2
        let last = min(clampedHigh, max(clampedLow, clampedHigh - inset))

        var samples: [Int] = []
        for ts in [first, mid, last] {
            if samples.last != ts {
                samples.append(ts)
            }
        }
        return samples.isEmpty ? [mid] : samples
    }

    /// Deduplicates and merges consecutive Exact Timing Overlay cues whose normalized OCR text
    /// is identical (handling 1 English hardsub split across 2+ consecutive foreign cues).
    /// Empty-OCR cues are NEVER merged or dropped so every dropped line remains individually reviewable.
    public static func deduplicateAdjacentExactOverlayCues(
        _ items: [ExactOverlayCueCandidate],
        maxGapMs: Int = 100
    ) -> [ExactOverlayCueCandidate] {
        guard !items.isEmpty else { return [] }
        var output: [ExactOverlayCueCandidate] = []
        output.reserveCapacity(items.count)

        for item in items {
            let normCurrent = normalizedOCRTextForDedup(item.ocrText)
            if !normCurrent.isEmpty,
               let prev = output.last,
               prev.zone == item.zone,
               prev.actor.isEmpty || item.actor.isEmpty || prev.actor == item.actor,
               normalizedOCRTextForDedup(prev.ocrText) == normCurrent,
               item.startMs >= prev.startMs, item.startMs - prev.endMs <= min(maxGapMs, 100)
            {
                var merged = prev
                merged.startMs = min(prev.startMs, item.startMs)
                merged.endMs = max(prev.endMs, item.endMs)
                if item.confidence > prev.confidence {
                    merged.ocrText = item.ocrText
                    merged.confidence = item.confidence
                    if item.cropFilename != nil {
                        merged.cropFilename = item.cropFilename
                        merged.effectiveCropRect = item.effectiveCropRect
                    }
                }
                merged.wasAutoExpanded = prev.wasAutoExpanded || item.wasAutoExpanded
                if !item.clippedEdges.isEmpty {
                    let existing = Set(merged.clippedEdges)
                    merged.clippedEdges.append(contentsOf: item.clippedEdges.filter { !existing.contains($0) })
                }
                merged.foreignReferenceText = combineForeignTexts(prev.foreignReferenceText, item.foreignReferenceText)
                if merged.actor.isEmpty && !item.actor.isEmpty {
                    merged.actor = item.actor
                }
                merged.isItalic = prev.isItalic || item.isItalic
                merged.isTopZone = prev.isTopZone || item.isTopZone
                output[output.count - 1] = merged
            } else {
                output.append(item)
            }
        }
        return output
    }

    public static func normalizedOCRTextForDedup(_ text: String) -> String {
        text
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }

    // MARK: 3. Pre-OCR Sync Probe Selection & Evaluation

    /// Picks up to `targetCount` (default 10; all if fewer) evenly spread foreign dialogue cues
    /// for Pre-OCR Sync Probe before running Exact Timing Overlay.
    public static func selectSyncProbeCues(
        from dialogue: [ForeignReferenceDialogueCue],
        targetCount: Int = defaultSyncProbeCueCount
    ) -> [ForeignReferenceDialogueCue] {
        guard !dialogue.isEmpty, targetCount > 0 else { return [] }
        guard dialogue.count > targetCount else { return dialogue }
        var picked: [ForeignReferenceDialogueCue] = []
        picked.reserveCapacity(targetCount)
        var usedIndices = Set<Int>()
        for slot in 0..<targetCount {
            let fraction = (Double(slot) + 0.5) / Double(targetCount)
            let idx = min(dialogue.count - 1, max(0, Int((fraction * Double(dialogue.count)).rounded(.down))))
            if usedIndices.insert(idx).inserted {
                picked.append(dialogue[idx])
            }
        }
        return picked
    }

    /// Evaluates sync probe hit rate and flags a warning when strictly `> 30%` of probed cues return blank OCR.
    public static func evaluateSyncProbe(
        probedCount: Int,
        visibleTextCount: Int,
        blankRatioThreshold: Double = syncProbeBlankRatioThreshold
    ) -> ForeignSyncProbeResult {
        ForeignSyncProbeResult(
            probedCount: probedCount,
            visibleTextCount: visibleTextCount,
            blankRatioThreshold: blankRatioThreshold
        )
    }

    /// Compare like-for-like probes only. A refined pass can also report the coarse offsets it visited.
    public static func selectBestOffset(
        candidates: [ForeignSyncOffsetCandidate],
        currentOffsetMs: Int,
        baseline: ForeignSyncProbeResult,
        previouslyTestedOffsets: [Int] = []
    ) -> ForeignSyncOffsetEstimate {
        let plan = ForeignSyncOffsetSweepPlan(currentOffsetMs: currentOffsetMs)
        let winner = plan.ranked(candidates).first
        let result = winner?.probeResult ?? baseline
        let improvement = result.visibleTextCount - baseline.visibleTextCount
        let clear = improvement > 0 && (!result.shouldWarn || (improvement >= 2 && result.blankRatio <= 0.50))
        return ForeignSyncOffsetEstimate(
            recommendedOffsetMs: clear ? winner?.offsetMs : nil,
            probeResult: result,
            baselineResult: baseline,
            testedOffsetsCount: Set(previouslyTestedOffsets).union(candidates.map(\.offsetMs)).count
        )
    }

    public static func unmatchedForeignDialogueCues(
        from dialogue: [ForeignReferenceDialogueCue],
        discoveredCues: [CachedStage1Cue],
        minOverlapMs: Int = 80,
        minOverlapFraction: Double = 0.15,
        maxUnmatchedFraction: Double = 0.40
    ) -> ForeignGapRescuePlan {
        let discovered = discoveredCues.filter(\.isForeignDialogueCandidate).sorted { $0.startMs < $1.startMs }
        var first = 0
        var unmatched: [ForeignReferenceDialogueCue] = []
        for cue in dialogue.sorted(by: { $0.startMs < $1.startMs }) where cue.endMs - cue.startMs >= 80 {
            while first < discovered.count && discovered[first].endMs <= cue.startMs { first += 1 }
            var covered = false
            for other in discovered[first...] {
                if other.startMs >= cue.endMs { break }
                let overlap = min(other.endMs, cue.endMs) - max(other.startMs, cue.startMs)
                guard overlap > 0 else { continue }
                // Match the absolute OR fractional overlap used for metadata transfer.
                let shorter = min(cue.endMs - cue.startMs, other.endMs - other.startMs)
                if overlap >= minOverlapMs || Double(overlap) / Double(shorter) >= minOverlapFraction {
                    covered = true
                    break
                }
            }
            if !covered { unmatched.append(cue) }
        }
        guard !unmatched.isEmpty else {
            return ForeignGapRescuePlan(cuesToRescue: [], skippedReason: "No uncovered dialogue cues")
        }
        guard Double(unmatched.count) / Double(dialogue.count) <= maxUnmatchedFraction else {
            return ForeignGapRescuePlan(cuesToRescue: [], skippedReason: "Too many gaps. Check the foreign reference offset.")
        }
        return ForeignGapRescuePlan(cuesToRescue: unmatched, skippedReason: nil)
    }

    // MARK: 4. Windowed Scan ±1.0 s Range Merger

    /// Expands each offset-adjusted foreign dialogue cue by `±expandMs` (default `±1.0 s`), clamps
    /// cleanly to `0...maxDurationMs`, and merges into sorted non-overlapping brackets for Stage 1.
    public static func windowedScanRanges(
        for dialogue: [ForeignReferenceDialogueCue],
        expandMs: Int = defaultWindowExpandMs,
        maxDurationMs: Int? = nil,
        mergeGapMs: Int = 0
    ) -> [ClosedRange<Int>] {
        guard !dialogue.isEmpty else { return [] }
        let safeExpand = max(0, expandMs)
        let cap = maxDurationMs.map { max(1, $0) }
        var raw: [ClosedRange<Int>] = []
        raw.reserveCapacity(dialogue.count)

        for cue in dialogue {
            let low = max(0, cue.startMs - safeExpand)
            if let cap, low >= cap { continue }
            let rawHigh = max(low + 1, cue.endMs + safeExpand)
            let high = cap.map { min($0, rawHigh) } ?? rawHigh
            guard high > low else { continue }
            raw.append(low...high)
        }
        return FFmpegStage1Pipeline.mergeTimeRanges(raw, mergeGapMs: mergeGapMs)
    }

    // MARK: 5. Temporal Overlap Matcher & Lock-Safe Metadata Transfer

    /// Matches an OCR cue's time span against overlapping foreign dialogue cues, picking the strongest
    /// temporal overlap as primary metadata donor and combining multiple overlapping foreign lines for context.
    public static func matchOverlappingForeignCues(
        startMs: Int,
        endMs: Int,
        in dialogue: [ForeignReferenceDialogueCue],
        minOverlapMs: Int = 80,
        minOverlapFraction: Double = 0.15
    ) -> ForeignDialogueOverlapMatch? {
        guard !dialogue.isEmpty else { return nil }
        let cueStart = max(0, startMs)
        let cueEnd = max(cueStart + 1, endMs)
        let cueDur = Double(cueEnd - cueStart)

        var candidates: [(cue: ForeignReferenceDialogueCue, overlapMs: Int, score: Double)] = []
        for foreign in dialogue {
            if foreign.startMs >= cueEnd { break }
            if foreign.endMs <= cueStart { continue }
            let overlap = min(cueEnd, foreign.endMs) - max(cueStart, foreign.startMs)
            guard overlap > 0 else { continue }
            let foreignDur = Double(max(1, foreign.endMs - foreign.startMs))
            let minDur = min(cueDur, foreignDur)
            let overlapFrac = Double(overlap) / max(1.0, minDur)
            guard overlap >= minOverlapMs || overlapFrac >= minOverlapFraction else { continue }
            let union = Double(max(cueEnd, foreign.endMs) - min(cueStart, foreign.startMs))
            let iou = Double(overlap) / max(1.0, union)
            candidates.append((foreign, overlap, Double(overlap) + iou * 1_000.0))
        }

        guard let best = candidates.max(by: { lhs, rhs in
            if lhs.overlapMs != rhs.overlapMs { return lhs.overlapMs < rhs.overlapMs }
            return lhs.score < rhs.score
        }) else {
            return nil
        }

        let ordered = candidates.map(\.cue)
        var combined = ""
        for item in ordered {
            combined = combineForeignTexts(combined, item.text)
        }
        return ForeignDialogueOverlapMatch(
            primary: best.cue,
            matchedCues: ordered,
            combinedForeignText: combined,
            overlapMs: best.overlapMs
        )
    }

    /// Transfers `Actor`/speaker, `\i1` italic, and `\an8` top-line alignment from a matched foreign
    /// dialogue cue while strictly respecting `CueLockFlags.text`.
    public static func applyMetadataTransfer(
        existingSpeaker: String,
        existingIsItalic: Bool,
        existingZone: ZoneKind,
        locks: CueLockFlags,
        matchedForeign: ForeignReferenceDialogueCue,
        combinedForeignText: String? = nil
    ) -> ForeignMetadataTransferResult {
        let foreignText = (combinedForeignText ?? matchedForeign.text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedForeignText = foreignText.isEmpty ? nil : foreignText

        guard locks.canMutateText else {
            return ForeignMetadataTransferResult(
                speakerLabel: existingSpeaker,
                isItalic: existingIsItalic,
                zone: existingZone,
                foreignReferenceText: resolvedForeignText,
                didMutateMetadata: false
            )
        }

        let nextSpeaker: String = {
            let trimmedExisting = existingSpeaker.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedForeign = matchedForeign.actor.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedExisting.isEmpty && !trimmedForeign.isEmpty {
                return trimmedForeign
            }
            return existingSpeaker
        }()
        let nextItalic = existingIsItalic || matchedForeign.isItalic
        let nextZone: ZoneKind = matchedForeign.isTopZone ? .top : existingZone
        let changed = nextSpeaker != existingSpeaker || nextItalic != existingIsItalic || nextZone != existingZone

        return ForeignMetadataTransferResult(
            speakerLabel: nextSpeaker,
            isItalic: nextItalic,
            zone: nextZone,
            foreignReferenceText: resolvedForeignText,
            didMutateMetadata: changed
        )
    }

    // MARK: 6. Empty / Severely Truncated OCR Detection

    /// Flags cues that carry non-empty `foreignReferenceText` when OCR text is empty or severely
    /// truncated (`< 30%` expected length ratio on multi-word foreign lines), ignoring legitimate short replies.
    public static func detectOCRCoverageIssue(
        ocrText: String,
        foreignReferenceText: String?,
        truncationThreshold: Double = truncationRatioThreshold
    ) -> ForeignOCRCoverageIssue? {
        guard let rawForeign = foreignReferenceText else { return nil }
        let foreign = rawForeign.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !foreign.isEmpty else { return nil }

        let foreignAlnumCount = foreign.unicodeScalars.count { CharacterSet.alphanumerics.contains($0) }
        guard foreignAlnumCount > 0 else { return nil }

        let ocr = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        if ocr.isEmpty {
            return .emptyOCR
        }

        let ocrAlnumCount = ocr.unicodeScalars.count { CharacterSet.alphanumerics.contains($0) }
        let foreignCJKCount = foreign.unicodeScalars.count(where: SubtitleNoiseFilter.isCJK)
        let isMostlyCJK = foreignCJKCount * 2 >= foreignAlnumCount

        if isMostlyCJK {
            // Short CJK replies (<= 5 chars like "はい" / "そうですか") are excluded from truncation warnings.
            guard foreignCJKCount >= 6 else { return nil }
            let expectedLength = Double(foreignCJKCount) * 2.5
            let ratio = Double(ocrAlnumCount) / max(1.0, expectedLength)
            return ratio < truncationThreshold ? .truncatedOCR(ratio: ratio) : nil
        }

        let foreignWords = foreign
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { token in token.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) } }
        // Multi-word gate + minimum length excludes legitimate short replies ("Yes, sir.", "Thank you.", "I see.").
        guard foreignWords.count >= 2, foreignAlnumCount >= 12 else { return nil }

        let ratio = Double(ocrAlnumCount) / Double(foreignAlnumCount)
        return ratio < truncationThreshold ? .truncatedOCR(ratio: ratio) : nil
    }

    // MARK: 7. Latin Proper-Noun Extractor for Run-Only `customWords` Hinting

    /// Returns true when the foreign dialogue track is predominantly Latin-script.
    public static func isLatinScriptTrack(_ dialogue: [ForeignReferenceDialogueCue]) -> Bool {
        var latinLetters = 0
        var totalLetters = 0
        for cue in dialogue {
            for scalar in cue.text.unicodeScalars where CharacterSet.letters.contains(scalar) {
                totalLetters += 1
                if isLatinLetter(scalar) {
                    latinLetters += 1
                }
            }
        }
        guard totalLetters >= 6 else { return false }
        return Double(latinLetters) / Double(totalLetters) >= 0.70
    }

    /// Extracts repeated capitalized proper nouns from Latin-script foreign dialogue to supplement
    /// `Stage1VisionSupport.buildCustomWords` strictly for a single run, ignoring sentence-initial stopwords.
    public static func extractProperNouns(
        from dialogue: [ForeignReferenceDialogueCue],
        minOccurrences: Int = 2,
        maxWords: Int = 120
    ) -> [String] {
        guard maxWords > 0, minOccurrences >= 1, isLatinScriptTrack(dialogue) else { return [] }

        struct WordStats {
            var canonical: String
            var totalCapitalized: Int = 0
            var midSentenceCapitalized: Int = 0
            var lowercaseCount: Int = 0
        }

        var singleStats: [String: WordStats] = [:]
        var bigramCounts: [String: (display: String, count: Int)] = [:]

        for cue in dialogue {
            let lines = cue.text.components(separatedBy: .newlines)
            for line in lines {
                let rawTokens = line.split(whereSeparator: { $0.isWhitespace })
                var atSentenceStart = true
                var previousMidCap: (key: String, display: String)? = nil

                for rawToken in rawTokens {
                    let raw = String(rawToken)
                    let startsNewSentence = atSentenceStart
                    let endsSentence = raw.hasSuffix(".") || raw.hasSuffix("!") || raw.hasSuffix("?") || raw.hasSuffix("…") || raw.hasSuffix(":")
                    defer { atSentenceStart = endsSentence }

                    let leadingQuote = raw.first.map { "\"'“‘«¡¿(-—[".contains($0) } ?? false
                    let effectiveSentenceStart = startsNewSentence || (leadingQuote && atSentenceStart)

                    let cleaned = trimWordPunctuation(raw)
                    guard cleaned.count >= 3, cleaned.count <= 36 else {
                        previousMidCap = nil
                        continue
                    }
                    guard cleaned.unicodeScalars.allSatisfy({ isLatinLetter($0) || $0 == "'" || $0 == "-" || $0 == "’" }) else {
                        previousMidCap = nil
                        continue
                    }

                    let lowerKey = cleaned.lowercased()
                    if isTitleCaseProperNounCandidate(cleaned) {
                        var stat = singleStats[lowerKey] ?? WordStats(canonical: cleaned)
                        stat.totalCapitalized += 1
                        if !effectiveSentenceStart {
                            stat.midSentenceCapitalized += 1
                        }
                        singleStats[lowerKey] = stat

                        if let prev = previousMidCap,
                           !sentenceInitialStopwords.contains(prev.key),
                           !sentenceInitialStopwords.contains(lowerKey)
                        {
                            let pairKey = "\(prev.key) \(lowerKey)"
                            let pairDisplay = "\(prev.display) \(cleaned)"
                            var existing = bigramCounts[pairKey] ?? (display: pairDisplay, count: 0)
                            existing.count += 1
                            bigramCounts[pairKey] = existing
                        }
                        previousMidCap = (!effectiveSentenceStart || !sentenceInitialStopwords.contains(lowerKey))
                            ? (lowerKey, cleaned)
                            : nil
                    } else {
                        if cleaned.allSatisfy({ $0.isLowercase || !$0.isLetter }) {
                            var stat = singleStats[lowerKey] ?? WordStats(canonical: cleaned)
                            stat.lowercaseCount += 1
                            singleStats[lowerKey] = stat
                        }
                        previousMidCap = nil
                    }
                }
            }
        }

        var scored: [(word: String, count: Int, isBigram: Bool)] = []
        for (key, stat) in singleStats {
            guard !sentenceInitialStopwords.contains(key) else { continue }
            guard stat.totalCapitalized >= minOccurrences else { continue }
            // Accept if observed mid-sentence at least once, OR observed capitalized >= max(minOccurrences, 3) times
            // without ever appearing in lowercase in the track.
            let qualifies = stat.midSentenceCapitalized >= 1
                || (stat.totalCapitalized >= max(minOccurrences, 3) && stat.lowercaseCount == 0)
            guard qualifies, stat.lowercaseCount < stat.totalCapitalized else { continue }
            scored.append((stat.canonical, stat.totalCapitalized, false))
        }

        for (_, pair) in bigramCounts where pair.count >= minOccurrences {
            scored.append((pair.display, pair.count, true))
        }

        scored.sort { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            if lhs.isBigram != rhs.isBigram { return lhs.isBigram && !rhs.isBigram }
            return lhs.word.localizedCaseInsensitiveCompare(rhs.word) == .orderedAscending
        }

        var result: [String] = []
        var seen = Set<String>()
        for entry in scored {
            guard result.count < maxWords else { break }
            if seen.insert(entry.word.lowercased()).inserted {
                result.append(entry.word)
            }
        }
        return result
    }

    /// Combines base preset `customWords` with run-only foreign proper-noun hints without mutating
    /// any Show Glossary or exceeding `maxWords`.
    public static func supplementedCustomWords(
        base: [String],
        foreignHints: [String],
        maxWords: Int = Stage1VisionSupport.defaultCustomWordLimit
    ) -> [String] {
        guard !foreignHints.isEmpty else { return Array(base.prefix(max(0, maxWords))) }
        var merged: [String] = []
        merged.reserveCapacity(min(maxWords, base.count + foreignHints.count))
        var seen = Set<String>()

        for word in base {
            guard merged.count < maxWords else { break }
            if seen.insert(word.lowercased()).inserted {
                merged.append(word)
            }
        }
        for hint in foreignHints {
            guard merged.count < maxWords else { break }
            let trimmed = hint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            merged.append(trimmed)
        }
        return merged
    }

    // MARK: 8. Romaji `\k` Karaoke Harvester (`21p` Timing-Source Protection)

    /// Matches `21p`'s protection rule: aligned, manually tapped/edited, or non-uniform timed lines
    /// are never overwritten by automatic harvesting.
    public static func hasEarlierTiming(_ line: KaraokeLine) -> Bool {
        if line.effectiveLeadCs > 0 { return true }
        guard line.syllables.contains(where: { $0.durationCs > 0 }) else { return false }
        if line.timingSource != .estimated { return true }
        let total = line.syllables.reduce(0.0) { $0 + Double($1.durationCs) }
        let morae = max(1, line.syllables.reduce(0.0) { $0 + Double($1.moraCount) })
        return line.syllables.contains { abs(Double($0.durationCs) - (total * Double($0.moraCount) / morae).rounded(.down)) > 1 }
    }

    public static func hasProtectedTiming(_ line: KaraokeLine) -> Bool { hasEarlierTiming(line) }

    /// Populates a `KaraokeDocument` and song span from harvested Romaji `\k` events while preserving
    /// any existing protected (`21p`) aligned/tapped/hand-edited lines untouched.
    public static func buildHarvestedKaraokeDocument(
        from events: [ForeignReferenceKaraokeEvent],
        existingDocument: KaraokeDocument? = nil
    ) -> HarvestedRomajiKaraokeResult? {
        guard !events.isEmpty else { return nil }

        let existing = existingDocument?.lines ?? []
        // An automatic update needs an unambiguous, one-to-one match. Never rebuild a
        // selected cut or an edited bilingual document from just its Romaji track.
        guard existing.isEmpty || (existing.count == events.count
            && existingDocument?.sourceLineCount == existing.count) else { return nil }
        var finalLines: [KaraokeLine] = []
        finalLines.reserveCapacity(events.count)
        var harvestedCount = 0
        var preservedCount = 0

        for (offset, event) in events.enumerated() {
            if !existing.isEmpty {
                let line = existing[offset]
                guard line.romaji == event.romajiText, line.text == event.romajiText,
                      line.japanese.isEmpty || line.japanese == event.romajiText,
                      line.translation.isEmpty else { return nil }
                if hasEarlierTiming(line) || line.timingSource != .estimated {
                    finalLines.append(line)
                    preservedCount += 1
                    continue
                }
            }

            let syllables = convertCueKaraokeSyllables(event.cueKaraoke)
            guard !syllables.isEmpty else { continue }
            var line = KaraokeLine(
                index: offset,
                sourceIndex: offset,
                stanza: 0,
                startMs: event.startMs,
                endMs: event.endMs,
                text: event.romajiText,
                japanese: event.romajiText,
                romaji: event.romajiText,
                translation: "",
                syllables: syllables,
                rubySpans: [],
                timingSource: .provided,
                anchorScore: nil,
                leadCs: event.leadCs > 0 ? event.leadCs : nil
            )
            if !existing.isEmpty {
                // Retain stanza, row identity, ruby, and the original lyric fields.
                line = existing[offset]
                line.startMs = event.startMs
                line.endMs = event.endMs
                line.syllables = syllables
                line.timingSource = .provided
                line.leadCs = event.leadCs > 0 ? event.leadCs : nil
            }
            finalLines.append(line)
            harvestedCount += 1
        }

        guard finalLines.count == events.count else { return nil }
        if existing.isEmpty {
            finalLines.sort { $0.startMs < $1.startMs }
            for idx in finalLines.indices {
                finalLines[idx].index = idx
                finalLines[idx].sourceIndex = idx
            }
        }

        let songStartMs = finalLines.map(\.startMs).min() ?? 0
        let songEndMs = max(songStartMs + 1_000, finalLines.map(\.endMs).max() ?? (songStartMs + 1_000))
        let rawLyrics = finalLines.map(\.romaji).joined(separator: "\n")

        var document = KaraokeDocument(
            requestedCutMode: existingDocument?.requestedCutMode ?? .auto,
            detectedCutMode: existingDocument?.detectedCutMode ?? .tvSize,
            resolvedCutMode: existingDocument?.resolvedCutMode ?? .tvSize,
            lyricsCoverage: existingDocument?.lyricsCoverage ?? .tvSize,
            detectionConfidence: 1.0,
            detectionReason: "Harvested \(harvestedCount) Romaji \\k karaoke \(harvestedCount == 1 ? "line" : "lines") from foreign reference subtitle.",
            songStartMs: songStartMs,
            songEndMs: songEndMs,
            sourceLineCount: finalLines.count,
            selectedLineIndices: Array(finalLines.indices),
            asrAnchoredLineCount: existingDocument?.asrAnchoredLineCount ?? 0,
            romanizationBackend: "foreign_reference_k",
            warnings: existingDocument?.warnings ?? [],
            lines: finalLines
        )

        if var previous = existingDocument, !existing.isEmpty {
            previous.lines = finalLines
            previous.songStartMs = songStartMs
            previous.songEndMs = songEndMs
            document = previous
        }
        return HarvestedRomajiKaraokeResult(
            document: document,
            rawLyrics: rawLyrics,
            songStartMs: songStartMs,
            songEndMs: songEndMs,
            harvestedLineCount: harvestedCount,
            preservedProtectedLineCount: preservedCount
        )
    }

    // MARK: - Private Classification & Helpers

    private struct ASSTagInspection {
        var hasPositionTag = false
        var hasKaraokeTag = false
        var isItalic = false
        var isTopAlignment = false
        var posX: Double? = nil
        var posY: Double? = nil

        func normalizedBounds(playResX: Int, playResY: Int) -> NormalizedRect? {
            guard let x = posX, let y = posY, playResX > 0, playResY > 0 else { return nil }
            let nx = min(max(0.0, x / Double(playResX)), 1.0)
            let ny = min(max(0.0, y / Double(playResY)), 1.0)
            let w = 0.24
            let h = 0.08
            return NormalizedRect(
                x: min(max(0.0, nx - w / 2.0), 1.0 - w),
                y: min(max(0.0, ny - h / 2.0), 1.0 - h),
                width: w,
                height: h
            ).clamped()
        }
    }

    private static let posMoveRegex = try! NSRegularExpression(
        pattern: #"\\(?:pos|move)\(\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)"#,
        options: [.caseInsensitive]
    )
    private static let orgRegex = try! NSRegularExpression(
        pattern: #"\\org\(\s*-?\d+(?:\.\d+)?\s*,\s*-?\d+(?:\.\d+)?\s*\)"#,
        options: [.caseInsensitive]
    )
    private static let karaokeTagRegex = try! NSRegularExpression(
        pattern: #"\\(?:k[fo]?|K[fo]?)\s*\d+"#
    )

    private static func inspectASSTags(in rawText: String) -> ASSTagInspection {
        var result = ASSTagInspection()
        guard rawText.contains("{") else { return result }
        for segment in ASSTextLexer.segments(rawText) where segment.kind == .overrideBlock {
            let block = segment.text
            let nsRange = NSRange(block.startIndex..., in: block)

            if let match = posMoveRegex.firstMatch(in: block, range: nsRange) {
                result.hasPositionTag = true
                if result.posX == nil,
                   let rx = Range(match.range(at: 1), in: block),
                   let ry = Range(match.range(at: 2), in: block)
                {
                    result.posX = Double(block[rx])
                    result.posY = Double(block[ry])
                }
            }
            if orgRegex.firstMatch(in: block, range: nsRange) != nil {
                result.hasPositionTag = true
            }
            if karaokeTagRegex.firstMatch(in: block, range: nsRange) != nil {
                result.hasKaraokeTag = true
            }
            if block.contains("\\i1") {
                result.isItalic = true
            }
            if block.contains("\\an8") || block.contains("\\an7") || block.contains("\\an9") {
                result.isTopAlignment = true
            }
        }
        return result
    }

    private static func isSignStyleName(_ styleName: String) -> Bool {
        let lower = styleName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        let tokens = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let exactSignWords: Set<String> = [
            "sign", "signs", "title", "titles", "note", "notes", "tlnote", "tlnotes",
            "typeset", "typesetting", "caption", "captions", "eyecatch", "credit", "credits",
            "board", "screen", "label", "next", "preview", "episode", "chapter",
        ]
        if tokens.contains(where: { exactSignWords.contains($0) }) {
            return true
        }
        return lower.contains("sign") || lower.contains("typeset") || lower.contains("title") || lower.contains("note")
    }

    private static func isTopStyleName(_ styleName: String) -> Bool {
        let lower = styleName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return tokens.contains("top") || tokens.contains("an8")
    }

    /// Identifies language-independent Japanese Romaji lyrics (ASCII / macron Hepburn or Kunrei),
    /// rejecting CJK/Kana lyrics and Spanish/French/German/English translated karaoke tracks.
    public static func isJapaneseRomaji(_ text: String, styleName: String = "") -> Bool {
        let lowerStyle = styleName.lowercased()
        let styleTokens = Set(lowerStyle.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let translationStyleMarkers: Set<String> = [
            "tl", "trans", "translation", "eng", "english", "esp", "spa", "spanish",
            "fre", "fra", "french", "ger", "deu", "german", "ita", "italian",
            "por", "pt", "portuguese", "rus", "russian", "kanji", "jp", "jpn", "japanese",
        ]
        // Explicit `romaji` style overrides generic `jp` token if style is e.g. `OP_JP_Romaji`.
        let explicitRomajiStyle = styleTokens.contains("romaji") || styleTokens.contains("roma")
        if !explicitRomajiStyle && !styleTokens.isDisjoint(with: translationStyleMarkers) {
            return false
        }

        let scalars = Array(text.unicodeScalars)
        var latinCount = 0
        var nonLatinLetterCount = 0
        for s in scalars where CharacterSet.letters.contains(s) {
            if isLatinLetter(s) {
                latinCount += 1
            } else {
                nonLatinLetterCount += 1
            }
        }
        guard latinCount >= 3, nonLatinLetterCount == 0 else { return false }

        // Reject common non-Romaji European diacritics (Spanish ñ/á/é/í/ó/ú, French ç/è/ê, German ä/ö/ü/ß).
        let forbiddenDiacritics = CharacterSet(charactersIn: "áéíóúÁÉÍÓÚàèìòùÀÈÌÒÙâêîôûÂÊÎÔÛäëïöüÄËÏÖÜñÑçÇß¿¡")
        if text.unicodeScalars.contains(where: { forbiddenDiacritics.contains($0) }) {
            return false
        }

        // Normalize macrons to ASCII vowels for phonotactic scoring.
        let ascii = text.lowercased()
            .replacingOccurrences(of: "ā", with: "aa")
            .replacingOccurrences(of: "ī", with: "ii")
            .replacingOccurrences(of: "ū", with: "uu")
            .replacingOccurrences(of: "ē", with: "ee")
            .replacingOccurrences(of: "ō", with: "ou")

        let words = ascii
            .split { !$0.isLetter && $0 != "'" }
            .map { $0.replacingOccurrences(of: "'", with: "") }
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return false }

        var romajiWordCount = 0
        for word in words {
            if isRomajiWord(word) {
                romajiWordCount += 1
            }
        }
        let ratio = Double(romajiWordCount) / Double(words.count)
        return explicitRomajiStyle ? ratio >= 0.50 : ratio >= 0.75
    }

    private static func isRomajiWord(_ word: String) -> Bool {
        // Reject letters almost never found in Hepburn/Kunrei Romaji.
        if word.contains(where: { $0 == "q" || $0 == "x" || $0 == "l" || $0 == "v" }) {
            return false
        }
        let chars = Array(word)
        let vowels: Set<Character> = ["a", "i", "u", "e", "o"]
        var idx = 0
        while idx < chars.count {
            let c = chars[idx]
            if vowels.contains(c) {
                idx += 1
                continue
            }
            // Syllable-final 'n' (or 'm' before b/p/m)
            if c == "n" {
                if idx + 1 == chars.count { return true }
                if !vowels.contains(chars[idx + 1]) && chars[idx + 1] != "y" {
                    idx += 1
                    continue
                }
            }
            if c == "m", idx + 1 < chars.count, ["b", "p", "m"].contains(chars[idx + 1]) {
                idx += 1
                continue
            }
            // Geminate consonant (kk, tt, pp, ss, cc, dd, bb, gg, tch)
            if idx + 1 < chars.count, chars[idx + 1] == c, "kpsctdbgfjrz".contains(c) {
                idx += 1
                continue
            }
            if c == "t", idx + 2 < chars.count, chars[idx + 1] == "c", chars[idx + 2] == "h" {
                idx += 1
                continue
            }
            // Digraph / trigraph onsets: sh, ch, ts, dz, dj, or consonant + y
            if idx + 2 < chars.count {
                let tri = String(chars[idx...(idx + 2)])
                if ["sha", "shi", "shu", "she", "sho", "cha", "chi", "chu", "che", "cho",
                    "tsu", "tsa", "tsi", "tse", "tso",
                    "kya", "kyu", "kyo", "gya", "gyu", "gyo",
                    "nya", "nyu", "nyo", "hya", "hyu", "hyo",
                    "bya", "byu", "byo", "pya", "pyu", "pyo",
                    "mya", "myu", "myo", "rya", "ryu", "ryo",
                    "fya", "fyu", "fyo", "dya", "dyu", "dyo",
                    "jya", "jyu", "jyo", "sya", "syu", "syo",
                    "tya", "tyu", "tyo", "zya", "zyu", "zyo"].contains(tri)
                {
                    idx += 3
                    continue
                }
            }
            if idx + 1 < chars.count, vowels.contains(chars[idx + 1]) {
                if "kstnhmyrwgzdbpjfc".contains(c) {
                    idx += 2
                    continue
                }
            }
            return false
        }
        return true
    }

    private static func shiftTiming(startMs: Int, endMs: Int, offsetMs: Int) -> (startMs: Int, endMs: Int)? {
        let rawStart = startMs + offsetMs
        let rawEnd = endMs + offsetMs
        guard rawEnd > 0 else { return nil }
        let clampedStart = min(SubtitleTime.limit, max(0, rawStart))
        let minEnd = endMs > startMs ? clampedStart + 10 : clampedStart
        let clampedEnd = min(SubtitleTime.limit, max(minEnd, rawEnd))
        return (clampedStart, clampedEnd)
    }

    private static func shiftImportedASSState(
        _ state: ImportedASSCueState,
        offsetMs: Int,
        startMs: Int,
        endMs: Int
    ) -> ImportedASSCueState {
        var copy = state
        copy.baselineStartMs = startMs
        copy.baselineEndMs = endMs
        if offsetMs != 0 {
            copy.events = state.events.map { event in
                var shifted = event
                if let range = shiftTiming(startMs: event.startMs, endMs: event.endMs, offsetMs: offsetMs) {
                    shifted.startMs = range.startMs
                    shifted.endMs = range.endMs
                }
                return shifted
            }
        }
        return copy
    }

    private static func combineForeignTexts(_ first: String, _ second: String) -> String {
        let a = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = second.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if normalizedOCRTextForDedup(a) == normalizedOCRTextForDedup(b) { return a }
        return "\(a)\n\(b)"
    }

    private static func convertCueKaraokeSyllables(_ cueKaraoke: CueKaraoke) -> [KaraokeSyllable] {
        var output: [KaraokeSyllable] = []
        var pendingSpace = false

        for syl in cueKaraoke.syllables {
            if syl.text.isEmpty {
                // Skip leading empty pause (captured in `leadCs`); attach mid-line silence to previous syllable.
                if !output.isEmpty && syl.durationCs > 0 {
                    output[output.count - 1].durationCs += syl.durationCs
                }
                continue
            }
            let leadingSpace = syl.text.first?.isWhitespace == true
            let trailingSpace = syl.text.last?.isWhitespace == true
            let trimmed = syl.text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                pendingSpace = true
                if !output.isEmpty && syl.durationCs > 0 {
                    output[output.count - 1].durationCs += syl.durationCs
                }
                continue
            }
            let spaceBefore = (pendingSpace || leadingSpace) && !output.isEmpty
            pendingSpace = trailingSpace
            output.append(KaraokeSyllable(
                text: trimmed,
                romaji: trimmed,
                moraCount: max(1, trimmed.count <= 3 ? 1 : max(1, trimmed.count / 2)),
                durationCs: syl.durationCs,
                rubyIndex: nil,
                spaceBefore: spaceBefore
            ))
        }
        return output
    }

    private static func isLatinLetter(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (0x0041...0x005A).contains(v)
            || (0x0061...0x007A).contains(v)
            || (0x00C0...0x024F).contains(v)
            || (0x1E00...0x1EFF).contains(v)
    }

    private static func trimWordPunctuation(_ token: String) -> String {
        let edgePunct = CharacterSet.alphanumerics.inverted
        var start = token.startIndex
        var end = token.endIndex
        while start < end, token[start].unicodeScalars.allSatisfy({ edgePunct.contains($0) }) {
            start = token.index(after: start)
        }
        while end > start {
            let prev = token.index(before: end)
            if token[prev].unicodeScalars.allSatisfy({ edgePunct.contains($0) }) {
                end = prev
            } else {
                break
            }
        }
        return String(token[start..<end])
    }

    private static func isTitleCaseProperNounCandidate(_ word: String) -> Bool {
        guard let first = word.first, first.isUppercase else { return false }
        let rest = word.dropFirst()
        // Reject ALL-CAPS shouting words (e.g. "WAIT", "STOP") while allowing "O'Connor", "McCoy", "Jean-Luc".
        let hasLowercase = rest.contains(where: \.isLowercase)
        return hasLowercase
    }

    /// Common multilingual sentence-initial words that are NOT proper nouns.
    private static let sentenceInitialStopwords: Set<String> = [
        // English
        "the", "this", "that", "these", "those", "what", "where", "when", "why", "how", "who", "whom", "whose",
        "there", "here", "they", "their", "them", "we", "our", "you", "your", "she", "her", "his", "him", "its",
        "but", "and", "for", "nor", "not", "are", "was", "were", "have", "has", "had", "will", "would", "could",
        "should", "might", "must", "can", "did", "does", "don't", "didn't", "can't", "won't", "isn't", "aren't",
        "just", "well", "now", "then", "yes", "yeah", "yep", "nope", "please", "wait", "stop", "look", "listen",
        "hey", "come", "let", "let's", "all", "some", "any", "every", "each", "both", "more", "most", "much",
        "many", "very", "too", "also", "only", "still", "even", "back", "right", "okay", "sure", "sorry",
        "thanks", "thank", "hello", "good", "great", "fine", "really", "actually", "maybe", "perhaps", "never",
        "always", "sometimes", "because", "although", "though", "since", "while", "after", "before", "until",
        "about", "from", "with", "without", "into", "over", "under", "again", "once", "here's", "that's",
        "what's", "who's", "there's", "it's", "you're", "we're", "they're", "i'm", "i've", "i'll", "i'd",
        // Spanish
        "los", "las", "una", "unos", "unas", "que", "qué", "por", "para", "pero", "como", "cómo", "donde",
        "dónde", "cuando", "cuándo", "quien", "quién", "esta", "este", "esto", "ese", "esa", "eso", "esos",
        "esas", "estos", "estas", "todo", "todos", "toda", "todas", "nada", "algo", "aquí", "allí", "solo",
        "sólo", "muy", "más", "bien", "bueno", "buena", "buenos", "buenas", "hola", "gracias", "mira", "ven",
        "vamos", "estás", "está", "estoy", "somos", "son", "eres", "era", "fue", "tengo", "tienes", "tiene",
        "puedo", "puedes", "puede", "quiero", "quieres", "quiere", "creo", "sabes", "espera", "escucha",
        "claro", "perdón", "entonces", "ahora", "nunca", "siempre", "también", "tampoco", "porque", "aunque",
        // French
        "les", "des", "une", "pour", "dans", "mais", "avec", "sans", "nous", "vous", "ils", "elles", "elle",
        "qui", "quoi", "quand", "comment", "pourquoi", "c'est", "oui", "non", "merci", "bonjour", "salut",
        "attends", "regarde", "allez", "alors", "donc", "mais", "très", "plus", "tout", "tous", "toute",
        "toutes", "rien", "quelque", "ici", "voilà", "bien", "bon", "bonne", "excuse", "pardon", "vraiment",
        "peut", "suis", "êtes", "sont", "était", "avoir", "faire", "dire", "aller", "venir", "voir",
        // German
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "und", "aber",
        "oder", "nicht", "ich", "wir", "ihr", "sie", "was", "wer", "wie", "wo", "wann", "warum", "hier",
        "dort", "bitte", "danke", "hallo", "nein", "doch", "auch", "noch", "schon", "sehr", "mehr", "alles",
        "nichts", "etwas", "warte", "komm", "geht", "sind", "war", "kann", "muss", "will", "wird", "haben",
        // Italian & Portuguese
        "che", "chi", "come", "dove", "quando", "perché", "questo", "questa", "questi", "queste", "sono",
        "siamo", "per", "con", "ciao", "grazie", "prego", "aspetta", "guarda", "allora", "sempre", "ancora",
        "uma", "uns", "umas", "mas", "com", "sem", "nós", "você", "vocês", "eles", "elas", "sim", "não",
        "obrigado", "obrigada", "olá", "tudo", "muito", "agora", "então", "aqui", "espera", "olha", "vamos",
    ]
}

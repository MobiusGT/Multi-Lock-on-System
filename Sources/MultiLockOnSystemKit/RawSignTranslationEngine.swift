import Foundation

// MARK: - 12-20b-2 Pure-Swift Raw Japanese Sign Positioning & Translation Engine

/// Integer `PlayResX × PlayResY` anchor position for a clean `\an5\pos(x,y)` sign cue.
public struct RawSignCanvasPosition: Equatable, Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int
    public var playResX: Int
    public var playResY: Int

    public init(x: Int, y: Int, playResX: Int = 1920, playResY: Int = 1080) {
        let safeW = max(64, playResX)
        let safeH = max(64, playResY)
        self.playResX = safeW
        self.playResY = safeH
        self.x = min(max(0, x), safeW)
        self.y = min(max(0, y), safeH)
    }

    public var formattedTag: String {
        "\\an5\\pos(\(x),\(y))"
    }
}

/// Optional primary fill (`\c`) and outline (`\3c`) colors matched from the sign's video frame.
public struct RawSignColorStyling: Equatable, Hashable, Codable, Sendable {
    /// Optional primary color stored as `#RRGGBB` or `&HAABBGGRR`.
    public var primaryColorHex: String?
    /// Optional outline color stored as `#RRGGBB` or `&HAABBGGRR`.
    public var outlineColorHex: String?

    public init(primaryColorHex: String? = nil, outlineColorHex: String? = nil) {
        self.primaryColorHex = CharacterDialogueStyleOverride.normalizedHex(primaryColorHex)
        self.outlineColorHex = CharacterDialogueStyleOverride.normalizedHex(outlineColorHex)
    }

    public var primaryColor: ASSColor? { CharacterDialogueStyleOverride.parseColor(primaryColorHex) }
    public var outlineColor: ASSColor? { CharacterDialogueStyleOverride.parseColor(outlineColorHex) }

    public var isEmpty: Bool {
        primaryColor == nil && outlineColor == nil
    }

    /// Emits clean bounded ASS color tags (`\c&HBBGGRR&`, `\3c&HBBGGRR&`) — never vector/clip/move tags.
    public var overrideTags: String {
        var tags = ""
        if let primary = primaryColor {
            tags += "\\c\(primary.overrideTagHex)"
        }
        if let outline = outlineColor {
            tags += "\\3c\(outline.overrideTagHex)"
        }
        return tags
    }
}

/// Editable review draft for one opt-in translated Japanese sign before atomic `⌘Z` apply.
public struct RawSignDraft: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var signID: String
    public var sourceJapanese: String
    public var translatedText: String
    public var confidence: Double
    public var bboxNormalized: NormalizedRect
    public var position: RawSignCanvasPosition
    public var startMs: Int
    public var endMs: Int
    public var suggestedKind: RawSignKind
    public var cropPath: String?
    public var cropFilename: String?
    public var colorStyling: RawSignColorStyling
    public var isIncluded: Bool
    public var skippedReason: String?

    public init(
        id: UUID = UUID(),
        signID: String,
        sourceJapanese: String,
        translatedText: String,
        confidence: Double,
        bboxNormalized: NormalizedRect,
        position: RawSignCanvasPosition,
        startMs: Int,
        endMs: Int,
        suggestedKind: RawSignKind = .sign,
        cropPath: String? = nil,
        cropFilename: String? = nil,
        colorStyling: RawSignColorStyling = RawSignColorStyling(),
        isIncluded: Bool = true,
        skippedReason: String? = nil
    ) {
        self.id = id
        self.signID = signID
        self.sourceJapanese = sourceJapanese
        self.translatedText = translatedText
        self.confidence = min(1.0, max(0.0, confidence))
        self.bboxNormalized = bboxNormalized.clamped()
        self.position = position
        self.startMs = max(0, startMs)
        self.endMs = max(max(0, startMs) + 100, endMs)
        self.suggestedKind = suggestedKind
        self.cropPath = cropPath
        self.cropFilename = cropFilename
        self.colorStyling = colorStyling
        self.isIncluded = isIncluded
        self.skippedReason = skippedReason
    }

    /// Clean bounded `{\an5\pos(x,y)...}<sanitized text>` preview string for this sign.
    public var previewASSText: String {
        RawSignTranslationEngine.formatPositionedASSText(
            translatedText: translatedText,
            position: position,
            colorStyling: colorStyling
        )
    }

    public var hasApplicableText: Bool {
        !RawSignTranslationEngine.sanitizeSignText(translatedText).isEmpty
    }
}

/// One finalized `isTypeset = true` sign cue ready for atomic insertion and `SubtitleTrackBuilderEngine`.
public struct RawSignGeneratedCue: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var signID: String
    public var startMs: Int
    public var endMs: Int
    public var assText: String
    public var plainTranslatedText: String
    public var sourceJapanese: String
    public var confidence: Double
    public var isTypeset: Bool
    public var typesetCategory: String
    public var typesetBounds: NormalizedRect
    public var textColorHex: String
    public var cropFilename: String

    public init(
        id: UUID = UUID(),
        signID: String,
        startMs: Int,
        endMs: Int,
        assText: String,
        plainTranslatedText: String,
        sourceJapanese: String,
        confidence: Double,
        isTypeset: Bool = true,
        typesetCategory: String = "sign",
        typesetBounds: NormalizedRect,
        textColorHex: String = "",
        cropFilename: String = ""
    ) {
        self.id = id
        self.signID = signID
        self.startMs = max(0, startMs)
        self.endMs = max(max(0, startMs) + 100, endMs)
        self.assText = assText
        self.plainTranslatedText = plainTranslatedText
        self.sourceJapanese = sourceJapanese
        self.confidence = min(1.0, max(0.0, confidence))
        self.isTypeset = isTypeset
        self.typesetCategory = typesetCategory
        self.typesetBounds = typesetBounds.clamped()
        self.textColorHex = textColorHex
        self.cropFilename = cropFilename
    }

    /// Pure-Swift `ExportableSubtitleCue` projection feeding directly into `SubtitleTrackBuilderEngine`
    /// (`Signs & Songs` and `Signs Only` tracks) without mutating spoken dialogue cues.
    public func exportableCue(index: Int = 1) -> ExportableSubtitleCue {
        let inferredZone: ZoneKind = (typesetBounds.y + typesetBounds.height / 2.0) < 0.35 ? .top : .bottom
        return ExportableSubtitleCue(
            index: max(1, index),
            startMs: startMs,
            endMs: endMs,
            zone: inferredZone,
            text: assText,
            isTypeset: isTypeset,
            typesetCategory: typesetCategory,
            textColorHex: textColorHex,
            typesetBounds: typesetBounds,
            userModifiedText: true,
            userModifiedTiming: true
        )
    }

    /// Track Builder input ready for `SubtitleTrackBuilderEngine.buildTracks`.
    public func trackBuilderInput(index: Int = 1) -> TrackBuilderCueInput {
        TrackBuilderCueInput(
            id: id,
            cue: exportableCue(index: index),
            isForced: false,
            isSongOrKaraoke: false,
            isUntranslatedForeignDialogue: false,
            styleName: ASSStyleRole.typeset.styleName,
            sttJapanese: sourceJapanese.isEmpty ? nil : sourceJapanese
        )
    }
}

/// Atomic apply plan generated from user-approved `RawSignDraft` items.
public struct RawSignApplyPlan: Equatable, Codable, Sendable {
    public var cuesToInsert: [RawSignGeneratedCue]
    public var skippedCount: Int
    public var deduplicatedCount: Int
    public var playResX: Int
    public var playResY: Int

    public init(
        cuesToInsert: [RawSignGeneratedCue],
        skippedCount: Int = 0,
        deduplicatedCount: Int = 0,
        playResX: Int = 1920,
        playResY: Int = 1080
    ) {
        self.cuesToInsert = cuesToInsert
        self.skippedCount = max(0, skippedCount)
        self.deduplicatedCount = max(0, deduplicatedCount)
        self.playResX = max(64, playResX)
        self.playResY = max(64, playResY)
    }

    public var isEmpty: Bool { cuesToInsert.isEmpty }
}

/// Pure-Swift engine mapping normalized raw sign detections into safe, clean `\an5\pos(x,y)` ASS sign cues.
public enum RawSignTranslationEngine: Sendable {

    /// Maps a normalized bounding box `(x, y, width, height)` in video coordinates to an integer
    /// `PlayResX × PlayResY` center anchor `(cx, cy)` clamped safely inside canvas margins.
    public static func computePosition(
        for bbox: NormalizedRect,
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY,
        marginFraction: Double = 0.04
    ) -> RawSignCanvasPosition {
        let safeW = max(64, playResX)
        let safeH = max(64, playResY)
        let clampedBox = bbox.clamped(minimum: 0.005)
        let safeFraction = min(0.25, max(0.0, marginFraction.isFinite ? marginFraction : 0.04))

        let marginX = min(safeW / 3, max(16, Int((Double(safeW) * safeFraction).rounded())))
        let marginY = min(safeH / 3, max(12, Int((Double(safeH) * safeFraction).rounded())))

        let rawX = Int(((clampedBox.x + clampedBox.width / 2.0) * Double(safeW)).rounded())
        let rawY = Int(((clampedBox.y + clampedBox.height / 2.0) * Double(safeH)).rounded())

        let cx = min(max(marginX, rawX), safeW - marginX)
        let cy = min(max(marginY, rawY), safeH - marginY)
        return RawSignCanvasPosition(x: cx, y: cy, playResX: safeW, playResY: safeH)
    }

    /// Sanitizes raw translated sign text so stray `{`/`}` cannot inject malformed ASS tags
    /// and line breaks normalize cleanly to `\N`.
    public static func sanitizeSignText(_ raw: String) -> String {
        let normalizedNewlines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")

        let cleanedLines = normalizedNewlines
            .components(separatedBy: "\n")
            .map { line -> String in
                let strippedControl = line.unicodeScalars.filter { scalar in
                    scalar == "\t" || !CharacterSet.controlCharacters.contains(scalar)
                }
                return String(strippedControl)
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "\\{", with: "{")
                    .replacingOccurrences(of: "\\}", with: "}")
                    .replacingOccurrences(of: "{", with: "\\{")
                    .replacingOccurrences(of: "}", with: "\\}")
            }
            .filter { !$0.isEmpty }

        return cleanedLines.joined(separator: "\\N")
    }

    /// Formats a clean, bounded positioned ASS sign line: `{\an5\pos(cx,cy)}` plus optional
    /// sampled primary/outline color tags (`\c&HBBGGRR&`, `\3c&HBBGGRR&`), strictly never emitting
    /// `\p`, `\clip`, `\move`, or Lua expressions.
    public static func formatPositionedASSText(
        translatedText: String,
        position: RawSignCanvasPosition,
        colorStyling: RawSignColorStyling = RawSignColorStyling()
    ) -> String {
        let sanitized = sanitizeSignText(translatedText)
        guard !sanitized.isEmpty else { return "" }
        let clampedPos = RawSignCanvasPosition(
            x: position.x,
            y: position.y,
            playResX: position.playResX,
            playResY: position.playResY
        )
        let tags = clampedPos.formattedTag + colorStyling.overrideTags
        return "{\(tags)}\(sanitized)"
    }

    /// Converts worker `WorkerRawSignRecord` items into editable `RawSignDraft` items and deduplicates
    /// overlapping identical sign detections within the given time and spatial tolerances.
    public static func buildDrafts(
        from records: [WorkerRawSignRecord],
        cropPathsBySignID: [String: String] = [:],
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY,
        timeToleranceMs: Int = 350,
        iouThreshold: Double = 0.45
    ) -> (drafts: [RawSignDraft], deduplicatedCount: Int) {
        let rawDrafts: [RawSignDraft] = records.map { rec in
            let position = computePosition(for: rec.bboxNormalized, playResX: playResX, playResY: playResY)
            let cropPath = cropPathsBySignID[rec.signId]
            let cropFilename = cropPath.map { URL(fileURLWithPath: $0).lastPathComponent }
            let trimmedTranslation = rec.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let shouldInclude = rec.skippedReason == nil && !trimmedTranslation.isEmpty
            return RawSignDraft(
                signID: rec.signId,
                sourceJapanese: rec.sourceJapanese.trimmingCharacters(in: .whitespacesAndNewlines),
                translatedText: trimmedTranslation,
                confidence: rec.confidence,
                bboxNormalized: rec.bboxNormalized,
                position: position,
                startMs: rec.startMs,
                endMs: max(rec.startMs + 250, rec.endMs),
                suggestedKind: rec.suggestedKind,
                cropPath: cropPath,
                cropFilename: cropFilename,
                isIncluded: shouldInclude,
                skippedReason: rec.skippedReason
            )
        }
        let deduped = deduplicateDrafts(
            rawDrafts,
            timeToleranceMs: timeToleranceMs,
            iouThreshold: iouThreshold
        )
        return (deduped.kept, deduped.removedCount)
    }

    /// Deduplicates overlapping/identical sign detections within `timeToleranceMs` and `iouThreshold`,
    /// merging their time span onto the higher-confidence draft.
    public static func deduplicateDrafts(
        _ drafts: [RawSignDraft],
        timeToleranceMs: Int = 350,
        iouThreshold: Double = 0.45
    ) -> (kept: [RawSignDraft], removedCount: Int) {
        guard drafts.count > 1 else { return (drafts, 0) }
        let safeTol = max(0, timeToleranceMs)
        let safeIoU = min(1.0, max(0.05, iouThreshold))
        let sorted = drafts.sorted {
            if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
            return $0.signID < $1.signID
        }

        var kept: [RawSignDraft] = []
        var removed = 0

        for candidate in sorted {
            if let existingIdx = kept.lastIndex(where: { existing in
                isDuplicateSign(existing, candidate, timeToleranceMs: safeTol, iouThreshold: safeIoU)
            }) {
                var merged = kept[existingIdx]
                merged.startMs = min(merged.startMs, candidate.startMs)
                merged.endMs = max(merged.endMs, candidate.endMs)
                if candidate.confidence > merged.confidence, candidate.hasApplicableText {
                    merged.sourceJapanese = candidate.sourceJapanese
                    merged.translatedText = candidate.translatedText
                    merged.confidence = candidate.confidence
                    merged.suggestedKind = candidate.suggestedKind
                    merged.skippedReason = candidate.skippedReason
                }
                merged.isIncluded = merged.isIncluded || candidate.isIncluded
                kept[existingIdx] = merged
                removed += 1
            } else {
                kept.append(candidate)
            }
        }
        return (kept, removed)
    }

    /// Builds a deterministic `RawSignApplyPlan` generating `isTypeset = true` cues for all checked drafts.
    public static func buildApplyPlan(
        from drafts: [RawSignDraft],
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY,
        timeToleranceMs: Int = 350,
        iouThreshold: Double = 0.45
    ) -> RawSignApplyPlan {
        let selected = drafts.filter { $0.isIncluded && $0.hasApplicableText }
        let skippedCount = drafts.count - selected.count
        let deduped = deduplicateDrafts(selected, timeToleranceMs: timeToleranceMs, iouThreshold: iouThreshold)

        let cues: [RawSignGeneratedCue] = deduped.kept.compactMap { draft in
            let clampedPosition = RawSignCanvasPosition(
                x: draft.position.x,
                y: draft.position.y,
                playResX: playResX,
                playResY: playResY
            )
            let assText = formatPositionedASSText(
                translatedText: draft.translatedText,
                position: clampedPosition,
                colorStyling: draft.colorStyling
            )
            guard !assText.isEmpty else { return nil }
            let primaryHex = draft.colorStyling.primaryColor.map { CharacterDialogueStyleOverride.hexString(from: $0) } ?? ""
            return RawSignGeneratedCue(
                id: draft.id,
                signID: draft.signID,
                startMs: draft.startMs,
                endMs: draft.endMs,
                assText: assText,
                plainTranslatedText: draft.translatedText.trimmingCharacters(in: .whitespacesAndNewlines),
                sourceJapanese: draft.sourceJapanese,
                confidence: draft.confidence,
                isTypeset: true,
                typesetCategory: draft.suggestedKind.typesetCategory,
                typesetBounds: draft.bboxNormalized,
                textColorHex: primaryHex,
                cropFilename: draft.cropFilename ?? ""
            )
        }

        return RawSignApplyPlan(
            cuesToInsert: cues,
            skippedCount: skippedCount,
            deduplicatedCount: deduped.removedCount,
            playResX: playResX,
            playResY: playResY
        )
    }

    // MARK: - Private Deduplication Helper

    private static func isDuplicateSign(
        _ lhs: RawSignDraft,
        _ rhs: RawSignDraft,
        timeToleranceMs: Int,
        iouThreshold: Double
    ) -> Bool {
        // Never collapse skipped/empty entries with translated entries.
        guard lhs.hasApplicableText && rhs.hasApplicableText else { return false }

        let timeOverlaps = rhs.startMs <= lhs.endMs + timeToleranceMs
            && lhs.startMs <= rhs.endMs + timeToleranceMs
        guard timeOverlaps else { return false }

        let normL = normalizedComparisonText(lhs.translatedText)
        let normR = normalizedComparisonText(rhs.translatedText)
        let jpL = normalizedComparisonText(lhs.sourceJapanese)
        let jpR = normalizedComparisonText(rhs.sourceJapanese)
        let textMatches = (!normL.isEmpty && normL == normR) || (!jpL.isEmpty && jpL == jpR)
        guard textMatches else { return false }

        let iou = TypesetSweepClusterer.intersectionOverUnion(lhs.bboxNormalized, rhs.bboxNormalized)
        if iou >= iouThreshold { return true }

        // Allow slightly jittered boxes for the exact same sign when centers stay close.
        let dx = abs(
            (lhs.bboxNormalized.x + lhs.bboxNormalized.width / 2.0)
                - (rhs.bboxNormalized.x + rhs.bboxNormalized.width / 2.0)
        )
        let dy = abs(
            (lhs.bboxNormalized.y + lhs.bboxNormalized.height / 2.0)
                - (rhs.bboxNormalized.y + rhs.bboxNormalized.height / 2.0)
        )
        return dx <= 0.08 && dy <= 0.08
    }

    private static func normalizedComparisonText(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

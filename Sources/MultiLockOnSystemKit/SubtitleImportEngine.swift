import Foundation

// MARK: - S-176 Lossless Subtitle Import Engine (.ass, .ssa, .srt, .vtt)

public enum SubtitleImportFormat: String, Codable, Equatable, CaseIterable, Sendable {
    case ass
    case ssa
    case srt
    case vtt

    public init?(fileExtension ext: String) {
        switch ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ass": self = .ass
        case "ssa": self = .ssa
        case "srt": self = .srt
        case "vtt": self = .vtt
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .ass: "Advanced SubStation Alpha (.ass)"
        case .ssa: "SubStation Alpha (.ssa)"
        case .srt: "SubRip (.srt)"
        case .vtt: "WebVTT (.vtt)"
        }
    }

    public var isASSFamily: Bool {
        self == .ass || self == .ssa
    }
}

/// Strict bounds protecting against malformed or oversized untrusted subtitle files.
public struct SubtitleImportLimits: Equatable, Sendable {
    public var maxFileBytes: Int
    public var maxEventCount: Int
    public var maxStandardLineBytes: Int
    public var maxMetadataPayloadBytes: Int
    public var maxCueTextBytes: Int
    public var maxStyleCount: Int
    public var maxHeaderLineCount: Int
    public var maxTotalLineCount: Int

    public static let `default` = SubtitleImportLimits(
        maxFileBytes: 32 * 1024 * 1024,
        maxEventCount: 100_000,
        maxStandardLineBytes: 256 * 1024,
        maxMetadataPayloadBytes: 2 * 1024 * 1024,
        maxCueTextBytes: 64 * 1024,
        maxStyleCount: 2_000,
        maxHeaderLineCount: 2_000,
        maxTotalLineCount: 250_000
    )

    public init(
        maxFileBytes: Int = 32 * 1024 * 1024,
        maxEventCount: Int = 100_000,
        maxStandardLineBytes: Int = 256 * 1024,
        maxMetadataPayloadBytes: Int = 2 * 1024 * 1024,
        maxCueTextBytes: Int = 64 * 1024,
        maxStyleCount: Int = 2_000,
        maxHeaderLineCount: Int = 2_000,
        maxTotalLineCount: Int = 250_000
    ) {
        self.maxFileBytes = maxFileBytes
        self.maxEventCount = maxEventCount
        self.maxStandardLineBytes = maxStandardLineBytes
        self.maxMetadataPayloadBytes = maxMetadataPayloadBytes
        self.maxCueTextBytes = maxCueTextBytes
        self.maxStyleCount = maxStyleCount
        self.maxHeaderLineCount = maxHeaderLineCount
        self.maxTotalLineCount = maxTotalLineCount
    }
}

public enum SubtitleImportError: Error, Equatable, LocalizedError, Sendable {
    case unsupportedFormat(String)
    case unreadableFile(String)
    case fileTooLarge(bytes: Int, limit: Int)
    case tooManyLines(count: Int, limit: Int)
    case tooManyEvents(count: Int, limit: Int)
    case lineTooLong(lineNumber: Int, bytes: Int, limit: Int)
    case oversizedReviewMetadata
    case malformedReviewMetadata
    case malformedFile(String)
    case emptyFile

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            "“.\(ext)” is not a supported subtitle format. Choose an .ass, .ssa, .srt, or .vtt file."
        case .unreadableFile(let name):
            "Could not read “\(name)”. Make sure it is a regular local file that you have permission to open."
        case .fileTooLarge(_, let limit):
            "This subtitle file exceeds the \(limit / (1024 * 1024)) MB import limit."
        case .tooManyLines(_, let limit):
            "This subtitle file exceeds the \(limit.formatted()) line limit."
        case .tooManyEvents(_, let limit):
            "This subtitle file exceeds the \(limit.formatted()) event limit."
        case .lineTooLong(let line, _, _):
            "Line \(line) in this subtitle file is too long to import safely."
        case .oversizedReviewMetadata:
            "A saved review metadata comment in this file exceeds the safe size limit."
        case .malformedReviewMetadata:
            "This file contains corrupted or unsupported review metadata comments and could not be imported safely."
        case .malformedFile(let reason):
            "Could not parse this subtitle file. \(reason)"
        case .emptyFile:
            "This subtitle file contains no readable subtitle lines."
        }
    }
}

// MARK: - Lossless Round-Trip Retention Models

/// Preserved `[Script Info]`, `[V4+ Styles]`, and non-cue `Comment:` rows from an imported `.ass` / `.ssa` file.
public struct ImportedASSHeader: Codable, Equatable, Sendable {
    public var scriptInfoLines: [String]
    public var styleLines: [String]
    public var preservedComments: [KaraokeScriptEvent]
    public var playResX: Int?
    public var playResY: Int?
    public var layoutResX: Int?
    public var layoutResY: Int?
    public var title: String?

    public init(
        scriptInfoLines: [String] = [],
        styleLines: [String] = [],
        preservedComments: [KaraokeScriptEvent] = [],
        playResX: Int? = nil,
        playResY: Int? = nil,
        layoutResX: Int? = nil,
        layoutResY: Int? = nil,
        title: String? = nil
    ) {
        self.scriptInfoLines = scriptInfoLines
        self.styleLines = styleLines
        self.preservedComments = preservedComments
        self.playResX = playResX
        self.playResY = playResY
        self.layoutResX = layoutResX
        self.layoutResY = layoutResY
        self.title = title
    }
}

/// Persisted on `ExtractionJob.importedSubtitleDocumentJSON` (optional, default `nil` for SwiftData safety).
public struct ImportedSubtitleDocument: Codable, Equatable, Sendable {
    public var format: SubtitleImportFormat
    public var sourceFileName: String
    public var assHeader: ImportedASSHeader?
    /// Pure `\p1` vector drawings and generated `fx` rows kept off Sub Review rows and merged via `assStyleMerge`.
    public var nonDialoguePackage: ASSNonDialoguePackage?

    public init(
        format: SubtitleImportFormat,
        sourceFileName: String,
        assHeader: ImportedASSHeader? = nil,
        nonDialoguePackage: ASSNonDialoguePackage? = nil
    ) {
        self.format = format
        self.sourceFileName = sourceFileName
        self.assHeader = assHeader
        self.nonDialoguePackage = nonDialoguePackage
    }
}

/// Persisted on `SubtitleCue.importedASSStateJSON` (optional, default `nil` for SwiftData safety)
/// so unedited imported `.ass` / `.ssa` lines export back without loss of styles, tags, margins, or `\k` syntax.
public struct ImportedASSCueState: Codable, Equatable, Sendable {
    public var events: [KaraokeScriptEvent]
    public var baselineText: String
    public var baselineStartMs: Int
    public var baselineEndMs: Int
    public var baselineIsItalic: Bool
    public var baselineZone: ZoneKind
    public var baselineIsSign: Bool
    public var baselineSignComment: String
    public var baselineSpeakerLabel: String
    public var baselineSong: SongTag
    public var baselineIsDualSpeaker: Bool
    public var baselineSecondaryText: String
    public var baselineKaraokeRaw: String
    public var baselineFrameTiming: FrameTiming?
    public var leadingOverrideBlock: String?

    public init(
        events: [KaraokeScriptEvent],
        baselineText: String,
        baselineStartMs: Int,
        baselineEndMs: Int,
        baselineIsItalic: Bool = false,
        baselineZone: ZoneKind = .bottom,
        baselineIsSign: Bool = false,
        baselineSignComment: String = "",
        baselineSpeakerLabel: String = "",
        baselineSong: SongTag = SongTag(),
        baselineIsDualSpeaker: Bool = false,
        baselineSecondaryText: String = "",
        baselineKaraokeRaw: String = "",
        baselineFrameTiming: FrameTiming? = nil,
        leadingOverrideBlock: String? = nil
    ) {
        self.events = events
        self.baselineText = baselineText
        self.baselineStartMs = baselineStartMs
        self.baselineEndMs = baselineEndMs
        self.baselineIsItalic = baselineIsItalic
        self.baselineZone = baselineZone
        self.baselineIsSign = baselineIsSign
        self.baselineSignComment = baselineSignComment
        self.baselineSpeakerLabel = baselineSpeakerLabel
        self.baselineSong = baselineSong
        self.baselineIsDualSpeaker = baselineIsDualSpeaker
        self.baselineSecondaryText = baselineSecondaryText
        self.baselineKaraokeRaw = baselineKaraokeRaw
        self.baselineFrameTiming = baselineFrameTiming
        self.leadingOverrideBlock = leadingOverrideBlock
    }

    /// True when the cue has not diverged from the imported ASS event(s).
    public func isUnedited(for cue: ExportableSubtitleCue) -> Bool {
        !events.isEmpty
            && cue.text == baselineText
            && cue.startMs == baselineStartMs
            && cue.endMs == baselineEndMs
            && cue.isItalic == baselineIsItalic
            && cue.zone == baselineZone
            && cue.isSign == baselineIsSign
            && cue.speakerLabel == baselineSpeakerLabel
            && cue.song == baselineSong
            && cue.isDualSpeaker == baselineIsDualSpeaker
            && cue.secondaryText == baselineSecondaryText
            && (cue.karaoke?.rawValue ?? "") == baselineKaraokeRaw
            && cue.frameTiming == baselineFrameTiming
    }

    /// True when only timestamps (or frame timing) changed on a non-animated imported cue.
    public func isTimingOnlyEdited(for cue: ExportableSubtitleCue) -> Bool {
        !events.isEmpty
            && cue.text == baselineText
            && cue.isItalic == baselineIsItalic
            && cue.zone == baselineZone
            && cue.isSign == baselineIsSign
            && cue.speakerLabel == baselineSpeakerLabel
            && cue.song == baselineSong
            && cue.isDualSpeaker == baselineIsDualSpeaker
            && cue.secondaryText == baselineSecondaryText
            && (cue.karaoke?.rawValue ?? "") == baselineKaraokeRaw
            && (cue.startMs != baselineStartMs || cue.endMs != baselineEndMs || cue.frameTiming != baselineFrameTiming)
    }

    /// Renders lossless `Dialogue:` lines when the imported cue is unedited, timing-only edited, or
    /// a simple single-event text edit. Returns `nil` when structural changes require standard `ASSExporter` rendering.
    func renderedDialogueLines(
        for cue: ExportableSubtitleCue,
        shiftedStartMs: Int,
        shiftedEndMs: Int,
        timingOffsetMs: Int,
        escapeText: (String) -> String
    ) -> [String]? {
        if isUnedited(for: cue) {
            return events.map { event in
                if timingOffsetMs == 0 {
                    return event.line
                }
                return event.line(offsetMs: timingOffsetMs, style: event.style)
            }
        }

        if isTimingOnlyEdited(for: cue) {
            return events.map { event in
                var updated = event
                updated.startMs = shiftedStartMs
                updated.endMs = shiftedEndMs
                return updated.line
            }
        }

        // Single-event text/speaker edit on a non-karaoke, non-dual cue: keep original style, layer, margins, effect, and leading tags.
        guard events.count == 1,
              !cue.isDualSpeaker,
              cue.karaoke == nil,
              baselineKaraokeRaw.isEmpty,
              cue.isSign == baselineIsSign,
              cue.song == baselineSong
        else { return nil }

        var updated = events[0]
        updated.startMs = shiftedStartMs
        updated.endMs = shiftedEndMs
        if cue.speakerLabel != baselineSpeakerLabel {
            updated.actor = ASSExporter.sanitizeEventName(cue.speakerLabel)
        }
        var prefix = leadingOverrideBlock ?? ""
        if cue.isItalic != baselineIsItalic {
            if cue.isItalic {
                prefix = Self.insertingTag("\\i1", into: prefix)
            } else {
                prefix = Self.removingTag("\\i1", from: prefix)
            }
        }
        if cue.zone != baselineZone {
            if cue.zone == .top {
                prefix = Self.insertingTag("\\an8", into: prefix)
            } else {
                prefix = Self.removingTag("\\an8", from: prefix)
            }
        }
        updated.text = prefix + escapeText(cue.text)
        return [updated.line]
    }

    private static func insertingTag(_ tag: String, into block: String) -> String {
        if block.isEmpty { return "{\(tag)}" }
        if block.contains(tag) { return block }
        if block.hasPrefix("{"), block.hasSuffix("}") {
            return String(block.dropLast()) + tag + "}"
        }
        return "{\(tag)}" + block
    }

    private static func removingTag(_ tag: String, from block: String) -> String {
        let stripped = block.replacingOccurrences(of: tag, with: "")
        return stripped == "{}" ? "" : stripped
    }
}

// MARK: - Parsed Cue, Summary & Open-Episode Replace Warning

public struct ImportedSubtitleCue: Equatable, Sendable {
    public var cueID: UUID?
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: ZoneKind
    public var text: String
    public var isItalic: Bool
    public var isDualSpeaker: Bool
    public var secondaryText: String
    public var isTypeset: Bool
    public var typesetCategory: String
    public var textColorHex: String
    public var typesetBounds: NormalizedRect?
    public var isSign: Bool
    public var signComment: String
    public var song: SongTag
    public var speakerLabel: String
    public var locks: CueLockFlags
    public var userApprovedText: Bool
    public var userApprovedTiming: Bool
    public var userModifiedText: Bool
    public var userModifiedTiming: Bool
    public var isBookmarked: Bool
    public var frameTiming: FrameTiming?
    public var karaoke: CueKaraoke?
    public var sttOriginal: String
    public var sttRomanized: String
    public var sttEnglish: String
    public var importedASS: ImportedASSCueState?
    /// 21s (S-183): restored foreign reference dialogue text from `mls:data` review metadata (`nil` when absent).
    public var foreignReferenceText: String?

    public init(
        cueID: UUID? = nil,
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: ZoneKind = .bottom,
        text: String,
        isItalic: Bool = false,
        isDualSpeaker: Bool = false,
        secondaryText: String = "",
        isTypeset: Bool = false,
        typesetCategory: String = "",
        textColorHex: String = "",
        typesetBounds: NormalizedRect? = nil,
        isSign: Bool = false,
        signComment: String = "",
        song: SongTag = SongTag(),
        speakerLabel: String = "",
        locks: CueLockFlags = [],
        userApprovedText: Bool = false,
        userApprovedTiming: Bool = false,
        userModifiedText: Bool = false,
        userModifiedTiming: Bool = false,
        isBookmarked: Bool = false,
        frameTiming: FrameTiming? = nil,
        karaoke: CueKaraoke? = nil,
        sttOriginal: String = "",
        sttRomanized: String = "",
        sttEnglish: String = "",
        importedASS: ImportedASSCueState? = nil,
        foreignReferenceText: String? = nil
    ) {
        self.cueID = cueID
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.text = text
        self.isItalic = isItalic
        self.isDualSpeaker = isDualSpeaker
        self.secondaryText = secondaryText
        self.isTypeset = isTypeset
        self.typesetCategory = typesetCategory
        self.textColorHex = textColorHex
        self.typesetBounds = typesetBounds
        self.isSign = isSign
        self.signComment = signComment
        self.song = song
        self.speakerLabel = speakerLabel
        self.locks = locks
        self.userApprovedText = userApprovedText
        self.userApprovedTiming = userApprovedTiming
        self.userModifiedText = userModifiedText
        self.userModifiedTiming = userModifiedTiming
        self.isBookmarked = isBookmarked
        self.frameTiming = frameTiming
        self.karaoke = karaoke
        self.sttOriginal = sttOriginal
        self.sttRomanized = sttRomanized
        self.sttEnglish = sttEnglish
        self.importedASS = importedASS
        self.foreignReferenceText = foreignReferenceText
    }
}

public struct SubtitleImportSummary: Equatable, Sendable {
    public var sourceFileName: String
    public var format: SubtitleImportFormat
    public var importedCueCount: Int
    public var preservedStyleCount: Int = 0
    public var preservedNonDialogueEventCount: Int = 0
    public var preservedCommentCount: Int = 0
    public var hasReviewMetadata: Bool = false
    public var exactMetadataRestoredCount: Int = 0
    public var fuzzyMetadataRestoredCount: Int = 0
    public var restoredApprovalsCount: Int = 0
    public var droppedStaleTextApprovalsCount: Int = 0
    public var droppedStaleTimingApprovalsCount: Int = 0
    public var restoredLocksCount: Int = 0
    public var restoredBookmarksCount: Int = 0
    public var restoredTranscriptsCount: Int = 0
    public var restoredAnimatedKaraokeCount: Int = 0
    public var modifiedAnimatedKaraokeCount: Int = 0
    public var unmatchedMetadataCount: Int = 0
    public var companionVideoName: String? = nil
    /// 22b (S-194): what the reader should know about how the file was read, in whole sentences.
    public var warnings: [String] = []

    public var totalMetadataRestoredCount: Int {
        exactMetadataRestoredCount + fuzzyMetadataRestoredCount
    }

    public var title: String {
        let noun = importedCueCount == 1 ? "line" : "lines"
        return "Imported \(importedCueCount) \(noun) from \(sourceFileName)"
    }

    public var shortTitle: String {
        let noun = importedCueCount == 1 ? "line" : "lines"
        return "Imported \(importedCueCount) \(noun)"
    }

    public var detail: String {
        var sentences: [String] = []
        if hasReviewMetadata {
            var restoredParts: [String] = []
            if restoredApprovalsCount > 0 {
                restoredParts.append("\(restoredApprovalsCount) \(restoredApprovalsCount == 1 ? "approval" : "approvals")")
            }
            if restoredLocksCount > 0 {
                restoredParts.append("\(restoredLocksCount) \(restoredLocksCount == 1 ? "lock" : "locks")")
            }
            if restoredBookmarksCount > 0 {
                restoredParts.append("\(restoredBookmarksCount) \(restoredBookmarksCount == 1 ? "bookmark" : "bookmarks")")
            }
            if restoredTranscriptsCount > 0 {
                restoredParts.append("\(restoredTranscriptsCount) \(restoredTranscriptsCount == 1 ? "transcript" : "transcripts")")
            }
            if restoredAnimatedKaraokeCount > 0 {
                restoredParts.append("\(restoredAnimatedKaraokeCount) animated karaoke \(restoredAnimatedKaraokeCount == 1 ? "line" : "lines")")
            }
            if totalMetadataRestoredCount > 0 {
                let matchBreakdown = fuzzyMetadataRestoredCount > 0
                    ? " (\(exactMetadataRestoredCount) exact, \(fuzzyMetadataRestoredCount) matched after edits)"
                    : ""
                let suffix = restoredParts.isEmpty ? "" : ": " + restoredParts.joined(separator: ", ")
                sentences.append("Restored review data for \(totalMetadataRestoredCount) \(totalMetadataRestoredCount == 1 ? "line" : "lines")\(matchBreakdown)\(suffix).")
            } else {
                sentences.append("No saved review entries matched the imported lines.")
            }

            if droppedStaleTextApprovalsCount > 0 || droppedStaleTimingApprovalsCount > 0 {
                var dropped: [String] = []
                if droppedStaleTextApprovalsCount > 0 {
                    dropped.append("\(droppedStaleTextApprovalsCount) text \(droppedStaleTextApprovalsCount == 1 ? "approval" : "approvals")")
                }
                if droppedStaleTimingApprovalsCount > 0 {
                    dropped.append("\(droppedStaleTimingApprovalsCount) timing \(droppedStaleTimingApprovalsCount == 1 ? "approval" : "approvals")")
                }
                sentences.append("Dropped stale \(dropped.joined(separator: " and ")) where lines were edited externally.")
            }

            if modifiedAnimatedKaraokeCount > 0 {
                let verb = modifiedAnimatedKaraokeCount == 1 ? "line was" : "lines were"
                sentences.append("\(modifiedAnimatedKaraokeCount) animated karaoke \(verb) modified externally and kept as raw lines.")
            }

            if unmatchedMetadataCount > 0 {
                let noun = unmatchedMetadataCount == 1 ? "review entry" : "review entries"
                sentences.append("\(unmatchedMetadataCount) \(noun) could not be matched and were skipped.")
            }
        } else if format.isASSFamily {
            var kept: [String] = []
            if preservedStyleCount > 0 {
                kept.append("\(preservedStyleCount) \(preservedStyleCount == 1 ? "style" : "styles")")
            }
            if preservedNonDialogueEventCount > 0 {
                kept.append("\(preservedNonDialogueEventCount) fx/drawing \(preservedNonDialogueEventCount == 1 ? "line" : "lines")")
            }
            if preservedCommentCount > 0 {
                kept.append("\(preservedCommentCount) \(preservedCommentCount == 1 ? "comment" : "comments")")
            }
            if kept.isEmpty {
                sentences.append("No saved review metadata was present.")
            } else {
                sentences.append("No saved review metadata was present. Preserved \(kept.joined(separator: ", ")).")
            }
        } else {
            sentences.append("Imported from \(format.displayName).")
        }

        if let video = companionVideoName {
            sentences.append("Bound video “\(video)”.")
        }
        sentences += warnings
        return sentences.joined(separator: " ")
    }

    public init(
        sourceFileName: String,
        format: SubtitleImportFormat,
        importedCueCount: Int,
        preservedStyleCount: Int = 0,
        preservedNonDialogueEventCount: Int = 0,
        preservedCommentCount: Int = 0,
        hasReviewMetadata: Bool = false,
        exactMetadataRestoredCount: Int = 0,
        fuzzyMetadataRestoredCount: Int = 0,
        restoredApprovalsCount: Int = 0,
        droppedStaleTextApprovalsCount: Int = 0,
        droppedStaleTimingApprovalsCount: Int = 0,
        restoredLocksCount: Int = 0,
        restoredBookmarksCount: Int = 0,
        restoredTranscriptsCount: Int = 0,
        restoredAnimatedKaraokeCount: Int = 0,
        modifiedAnimatedKaraokeCount: Int = 0,
        unmatchedMetadataCount: Int = 0,
        companionVideoName: String? = nil,
        warnings: [String] = []
    ) {
        self.sourceFileName = sourceFileName
        self.format = format
        self.importedCueCount = importedCueCount
        self.preservedStyleCount = preservedStyleCount
        self.preservedNonDialogueEventCount = preservedNonDialogueEventCount
        self.preservedCommentCount = preservedCommentCount
        self.hasReviewMetadata = hasReviewMetadata
        self.exactMetadataRestoredCount = exactMetadataRestoredCount
        self.fuzzyMetadataRestoredCount = fuzzyMetadataRestoredCount
        self.restoredApprovalsCount = restoredApprovalsCount
        self.droppedStaleTextApprovalsCount = droppedStaleTextApprovalsCount
        self.droppedStaleTimingApprovalsCount = droppedStaleTimingApprovalsCount
        self.restoredLocksCount = restoredLocksCount
        self.restoredBookmarksCount = restoredBookmarksCount
        self.restoredTranscriptsCount = restoredTranscriptsCount
        self.restoredAnimatedKaraokeCount = restoredAnimatedKaraokeCount
        self.modifiedAnimatedKaraokeCount = modifiedAnimatedKaraokeCount
        self.unmatchedMetadataCount = unmatchedMetadataCount
        self.companionVideoName = companionVideoName
        self.warnings = warnings
    }
}

/// Exact counts surfaced before confirming **Replace Lines** on an already open episode.
public struct SubtitleImportReplaceWarning: Equatable, Sendable {
    public let existingCueCount: Int
    public let lockedCount: Int
    public let approvedCount: Int
    public let lockedOrApprovedCount: Int

    public init(existingCueCount: Int, lockedCount: Int, approvedCount: Int, lockedOrApprovedCount: Int) {
        self.existingCueCount = existingCueCount
        self.lockedCount = lockedCount
        self.approvedCount = approvedCount
        self.lockedOrApprovedCount = lockedOrApprovedCount
    }

    public func message(episodeTitle: String) -> String {
        guard existingCueCount > 0 else {
            return "“\(episodeTitle)” currently has no lines. Replace Lines will import into this episode."
        }
        let existingNoun = existingCueCount == 1 ? "line" : "lines"
        if lockedOrApprovedCount > 0 {
            let protectedNoun = lockedOrApprovedCount == 1 ? "line" : "lines"
            return "Replace Lines will replace \(existingCueCount) existing \(existingNoun) in “\(episodeTitle)”, including \(lockedOrApprovedCount) locked or approved \(protectedNoun) (\(lockedCount) locked, \(approvedCount) approved). Press ⌘Z to undo."
        }
        return "Replace Lines will replace \(existingCueCount) existing \(existingNoun) in “\(episodeTitle)” (0 locked or approved). Press ⌘Z to undo."
    }
}

public struct SubtitleImportResult: Equatable, Sendable {
    public var cues: [ImportedSubtitleCue]
    public var document: ImportedSubtitleDocument
    public var summary: SubtitleImportSummary
    public var videoWidth: Int
    public var videoHeight: Int
    public var sourceLanguage: String?
    public var reviewTrack: ASSReviewMetadata.Track?

    public var durationSeconds: Double {
        let maxEnd = cues.map(\.endMs).max() ?? 0
        return Double(maxEnd) / 1_000.0
    }
}

// MARK: - Parser & Review Metadata Matcher

public enum SubtitleImportEngine: Sendable {
    public static func parse(
        url: URL,
        limits: SubtitleImportLimits = .default
    ) throws -> SubtitleImportResult {
        try Task.checkCancellation()
        let fileName = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        guard let format = SubtitleImportFormat(fileExtension: ext) else {
            throw SubtitleImportError.unsupportedFormat(ext)
        }
        var info = stat()
        guard url.isFileURL, !url.path.contains("\0"), lstat(url.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG
        else {
            throw SubtitleImportError.unreadableFile(fileName)
        }
        if info.st_size > limits.maxFileBytes {
            throw SubtitleImportError.fileTooLarge(bytes: Int(min(info.st_size, Int64(Int.max))), limit: limits.maxFileBytes)
        }
        let data: Data
        do {
            data = try SafeFiles.read(url, limit: limits.maxFileBytes)
        } catch {
            throw SubtitleImportError.unreadableFile(fileName)
        }
        try Task.checkCancellation()
        guard !data.isEmpty else { throw SubtitleImportError.emptyFile }
        let (content, warning) = try decodeText(data, fileName: fileName, format: format)
        var result = try parse(content: content, fileName: fileName, formatHint: format, limits: limits)
        if let warning { result.summary.warnings.append(warning) }
        return result
    }

    public static func parse(
        content: String,
        fileName: String,
        formatHint: SubtitleImportFormat? = nil,
        limits: SubtitleImportLimits = .default
    ) throws -> SubtitleImportResult {
        try Task.checkCancellation()
        let byteCount = content.utf8.count
        guard byteCount <= limits.maxFileBytes else {
            throw SubtitleImportError.fileTooLarge(bytes: byteCount, limit: limits.maxFileBytes)
        }
        guard !content.unicodeScalars.contains("\0") else {
            throw SubtitleImportError.malformedFile("The file appears to contain binary data.")
        }
        let stripped = content.hasPrefix("\u{FEFF}") ? String(content.dropFirst()) : content
        let normalized = stripped
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SubtitleImportError.emptyFile }

        let format: SubtitleImportFormat
        if let formatHint {
            format = formatHint
        } else if trimmed.contains("[Events]") || trimmed.contains("[Script Info]") {
            format = .ass
        } else if trimmed.hasPrefix("WEBVTT") {
            format = .vtt
        } else {
            format = .srt
        }

        switch format {
        case .ass, .ssa:
            do {
                return try parseASS(normalized, fileName: fileName, format: format, limits: limits)
            } catch is ASSRestorationBudget.Exhausted {
                return try parseASS(normalized, fileName: fileName, format: format, limits: limits, restore: false)
            }
        case .srt:
            return try parseSRT(normalized, fileName: fileName, limits: limits)
        case .vtt:
            return try parseVTT(normalized, fileName: fileName, limits: limits)
        }
    }

    private static func decodeText(_ data: Data, fileName: String, format: SubtitleImportFormat) throws -> (text: String, warning: String?) {
        // WebVTT is always UTF-8. Any other reading would only guess at the letters.
        if format == .vtt {
            guard let utf8 = String(data: data, encoding: .utf8) else {
                throw SubtitleImportError.malformedFile("WebVTT files must be valid UTF-8, and “\(fileName)” is not.")
            }
            return (utf8, nil)
        }
        // Detect UTF-16 BOM explicitly before checking NUL bytes.
        if data.count >= 2, (data[0] == 0xFF && data[1] == 0xFE) || (data[0] == 0xFE && data[1] == 0xFF) {
            if let utf16 = String(data: data, encoding: .utf16) {
                return (utf16, nil)
            }
            throw SubtitleImportError.malformedFile("Unable to decode UTF-16 text in “\(fileName)”.")
        }
        if data.contains(0) {
            throw SubtitleImportError.malformedFile("“\(fileName)” contains binary NUL bytes and is not a text subtitle file.")
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return (utf8, nil)
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return (latin1, "Decoded as Latin-1 because the file was not valid UTF-8.")
        }
        throw SubtitleImportError.malformedFile("Unsupported text encoding in “\(fileName)”.")
    }

    // MARK: - Lossless .ass / .ssa Parser + mls: Two-Pass Restoration

    private struct RawEventRecord {
        let ordinal: Int
        let event: KaraokeScriptEvent
    }

    private static func parseASS(
        _ content: String,
        fileName: String,
        format: SubtitleImportFormat,
        limits: SubtitleImportLimits,
        restore: Bool = true
    ) throws -> SubtitleImportResult {
        // 1. Validate line counts and per-line byte bounds up front.
        let rawLines = content.split(separator: "\n", omittingEmptySubsequences: false)
        guard rawLines.count <= limits.maxTotalLineCount else {
            throw SubtitleImportError.tooManyLines(count: rawLines.count, limit: limits.maxTotalLineCount)
        }

        var section = ""
        var sawEventsSection = false
        var scriptInfoLines: [String] = []
        var styleColumns: [String] = []
        var isSSAV4Styles = false
        var styles: [KaraokeScriptStyle] = []
        var eventColumns = KaraokeScriptEvent.columns
        var allEvents: [RawEventRecord] = []
        var totalEvents = 0

        for (lineOffset, raw) in rawLines.enumerated() {
            if lineOffset & 511 == 0 { try Task.checkCancellation() }
            let trimmed = raw.drop { $0 == " " || $0 == "\t" || $0 == "\u{FEFF}" }
            let isMLSLine = trimmed.lowercased().hasPrefix("comment:") && trimmed.contains("mls:")
            let lineLimit = isMLSLine ? limits.maxMetadataPayloadBytes + 512 : limits.maxStandardLineBytes
            if raw.utf8.count > lineLimit {
                if isMLSLine { throw SubtitleImportError.oversizedReviewMetadata }
                throw SubtitleImportError.lineTooLong(lineNumber: lineOffset + 1, bytes: raw.utf8.count, limit: lineLimit)
            }

            if trimmed.hasPrefix("[") && trimmed.trimmingCharacters(in: .whitespaces).hasSuffix("]") {
                section = trimmed.trimmingCharacters(in: .whitespaces).lowercased()
                if section == "[events]" { sawEventsSection = true }
                if section == "[v4 styles]" {
                    isSSAV4Styles = true
                    styleColumns = []
                } else if section == "[v4+ styles]" {
                    isSSAV4Styles = false
                    styleColumns = []
                }
                continue
            }

            if section == "[script info]" {
                let cleaned = trimmed.trimmingCharacters(in: .whitespaces)
                guard !cleaned.isEmpty else { continue }
                guard scriptInfoLines.count < limits.maxHeaderLineCount else {
                    throw SubtitleImportError.tooManyLines(count: scriptInfoLines.count + 1, limit: limits.maxHeaderLineCount)
                }
                scriptInfoLines.append(cleaned)
            } else if section == "[v4+ styles]" || section == "[v4 styles]" {
                let lower = trimmed.lowercased()
                if lower.hasPrefix("format:") {
                    if let colon = trimmed.firstIndex(of: ":") {
                        styleColumns = trimmed[trimmed.index(after: colon)...]
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                    }
                } else if lower.hasPrefix("style:") {
                    guard styles.count < limits.maxStyleCount else {
                        throw SubtitleImportError.tooManyEvents(count: styles.count + 1, limit: limits.maxStyleCount)
                    }
                    let normalizedLine = isSSAV4Styles
                        ? normalizeSSAV4StyleLine(trimmed, columns: styleColumns)
                        : String(trimmed)
                    let effectiveColumns = isSSAV4Styles ? [] : styleColumns
                    if let style = KaraokeScriptStyle(line: normalizedLine, columns: effectiveColumns) {
                        if let existing = styles.firstIndex(where: { $0.name.caseInsensitiveCompare(style.name) == .orderedSame }) {
                            styles[existing] = style
                        } else {
                            styles.append(style)
                        }
                    }
                }
            } else if section == "[events]" {
                let lower = trimmed.lowercased()
                if lower.hasPrefix("format:") {
                    if let colon = trimmed.firstIndex(of: ":") {
                        let named = trimmed[trimmed.index(after: colon)...]
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                        if named.last == "text" { eventColumns = named }
                    }
                } else if lower.hasPrefix("dialogue:") || lower.hasPrefix("comment:") {
                    totalEvents += 1
                    guard totalEvents <= limits.maxEventCount else {
                        throw SubtitleImportError.tooManyEvents(count: totalEvents, limit: limits.maxEventCount)
                    }
                    guard let event = KaraokeScriptEvent(line: trimmed, columns: eventColumns) else {
                        if lower.hasPrefix("comment:") && trimmed.contains("mls:") {
                            throw SubtitleImportError.malformedReviewMetadata
                        }
                        continue
                    }
                    allEvents.append(RawEventRecord(ordinal: allEvents.count, event: event))
                }
            }
        }

        guard sawEventsSection else {
            throw SubtitleImportError.malformedFile("Missing an [Events] section.")
        }

        // 2. Parse and strictly validate `mls:` review comments (if present).
        let rawMetadata: ASSReviewMetadata.RawImport?
        do {
            rawMetadata = restore ? try ASSReviewMetadata.readForImport(
                content,
                maxScriptBytes: limits.maxFileBytes,
                maxPayloadBytes: limits.maxMetadataPayloadBytes,
                maxEventCount: limits.maxEventCount
            ) : nil
        } catch is CancellationError {
            throw CancellationError()
        } catch ASSReviewMetadata.ReadError.oversized {
            throw SubtitleImportError.oversizedReviewMetadata
        } catch {
            throw SubtitleImportError.malformedReviewMetadata
        }

        let resolution = KaraokeScriptResolution(info: scriptInfoLines)
        let explicitPlayResX = scriptInfoInt("playresx", in: scriptInfoLines)
        let explicitPlayResY = scriptInfoInt("playresy", in: scriptInfoLines)
        let explicitLayoutResX = scriptInfoInt("layoutresx", in: scriptInfoLines)
        let explicitLayoutResY = scriptInfoInt("layoutresy", in: scriptInfoLines)
        let scriptTitle = scriptInfoString("title", in: scriptInfoLines)
        let stylesByLower = Dictionary(styles.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { _, latest in latest })

        // Separate Dialogue events from non-mls Comment events.
        var dialogues: [(dialogueIndex: Int, ordinal: Int, event: KaraokeScriptEvent)] = []
        var nonMLSComments: [RawEventRecord] = []
        for record in allEvents {
            if record.event.isComment {
                if !record.event.effect.hasPrefix("mls:") {
                    nonMLSComments.append(record)
                }
            } else {
                dialogues.append((dialogues.count, record.ordinal, record.event))
            }
        }

        guard !dialogues.isEmpty || !nonMLSComments.isEmpty else {
            throw SubtitleImportError.emptyFile
        }

        // Collect adjacent [SIGN] and Romaji comments so plain ASS files without mls: keep them attached.
        var signCommentsByRange: [String: String] = [:]
        var romajiCommentsByRange: [String: String] = [:]
        var consumedCommentOrdinals: Set<Int> = []
        for record in nonMLSComments {
            let ev = record.event
            let key = "\(ev.startMs)-\(ev.endMs)-\(ev.style.lowercased())"
            if ev.effect == "[SIGN]" {
                signCommentsByRange[key] = unescapePlainASSText(ev.text)
                if rawMetadata != nil { consumedCommentOrdinals.insert(record.ordinal) }
            } else if ev.actor == "Romaji", ev.effect.isEmpty {
                romajiCommentsByRange[key] = unescapePlainASSText(ev.text)
                if rawMetadata != nil { consumedCommentOrdinals.insert(record.ordinal) }
            } else if rawMetadata != nil && (ev.effect == "[CHECK]" || ev.effect == "[TIMING]") {
                consumedCommentOrdinals.insert(record.ordinal)
            }
        }

        // 3. Two-pass `mls:` metadata matching.
        var summary = SubtitleImportSummary(
            sourceFileName: fileName,
            format: format,
            importedCueCount: 0,
            preservedStyleCount: styles.count,
            hasReviewMetadata: rawMetadata != nil
        )

        var claimedDialogues = Set<Int>()
        var importedCues: [(order: Int, cue: ImportedSubtitleCue)] = []

        if let rawMetadata {
            var budget = ASSRestorationBudget()
            var index = try ASSRestorationIndex(dialogues.map(\.event), budget: &budget)
            var unmatchedEntries: [(entryIndex: Int, entry: ASSReviewMetadata.RawEntry)] = []

            // Pass 1: Exact `(startMs, endMs, style, textHash)` across ALL events of each `mls:data` entry.
            for (entryIndex, entry) in rawMetadata.entries.enumerated() {
                if entryIndex & 255 == 0 { try Task.checkCancellation() }
                if let indices = try index.claim(entry.cue.events, budget: &budget) {
                    claimedDialogues.formUnion(indices)
                    let events = indices.map { dialogues[$0].event }
                    let firstOrder = indices.map { dialogues[$0].ordinal }.min() ?? entryIndex
                    let cue = makeExactMatchedCue(
                        entry: entry,
                        events: events,
                        stylesByLower: stylesByLower
                    )
                    importedCues.append((firstOrder, cue))
                    summary.exactMetadataRestoredCount += 1
                    accumulateRestoredStats(for: cue, isAnimatedKaraoke: isAnimatedKaraokeEntry(entry.cue), into: &summary)
                } else {
                    unmatchedEntries.append((entryIndex, entry))
                }
            }

            if !unmatchedEntries.isEmpty {
                try index.buildIntervals(excluding: claimedDialogues, budget: &budget)
            }

            // Pass 2a: Separate animated karaoke entries that failed exact match.
            // If related raw events exist in the file, treat as externally modified animated karaoke (keep raw lines);
            // otherwise count as unmatched metadata.
            var fuzzyCandidates: [(entryIndex: Int, entry: ASSReviewMetadata.RawEntry)] = []
            for item in unmatchedEntries {
                let entry = item.entry
                if isAnimatedKaraokeEntry(entry.cue) {
                    if try hasRelatedUnclaimedEvents(for: entry.cue, dialogues: dialogues, index: index, budget: &budget) {
                        summary.modifiedAnimatedKaraokeCount += 1
                    } else {
                        summary.unmatchedMetadataCount += 1
                    }
                } else {
                    fuzzyCandidates.append(item)
                }
            }

            // Pass 2b: Fallback timestamp overlap + text similarity for non-animated single/dual entries.
            if !fuzzyCandidates.isEmpty {
                struct ScoredPair {
                    let entryPos: Int
                    let dialogueIndex: Int
                    let score: Double
                    let textChanged: Bool
                    let timingChanged: Bool
                }

                var pairs: [ScoredPair] = []
                for (pos, item) in fuzzyCandidates.enumerated() {
                    if pos & 127 == 0 { try Task.checkCancellation() }
                    let entry = item.entry
                    guard let expected = entry.cue.events.first else { continue }
                    for id in try index.candidates(expected, budget: &budget) {
                        try budget.visit()
                        let cand = dialogues[id]
                        guard !isPreservedNonDialogueEvent(cand.event) else { continue }
                        try budget.score()
                        if let match = scoreFuzzyMatch(entry: entry, expected: expected, candidate: cand.event) {
                            pairs.append(ScoredPair(
                                entryPos: pos,
                                dialogueIndex: cand.dialogueIndex,
                                score: match.score,
                                textChanged: match.textChanged,
                                timingChanged: match.timingChanged
                            ))
                        }
                    }
                }

                try pairs.sort { lhs, rhs in
                    try budget.compare()
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    if lhs.entryPos != rhs.entryPos { return lhs.entryPos < rhs.entryPos }
                    return lhs.dialogueIndex < rhs.dialogueIndex
                }

                var matchedEntryPositions = Set<Int>()
                for pair in pairs {
                    try budget.visit()
                    guard !matchedEntryPositions.contains(pair.entryPos),
                          !claimedDialogues.contains(pair.dialogueIndex)
                    else { continue }
                    matchedEntryPositions.insert(pair.entryPos)
                    claimedDialogues.insert(pair.dialogueIndex)

                    let entry = fuzzyCandidates[pair.entryPos].entry
                    let dialogue = dialogues[pair.dialogueIndex]
                    var secondaryEvent: KaraokeScriptEvent? = nil
                    if entry.cue.karaoke == nil, entry.cue.eventCount == 2 {
                        // Look for matching companion Secondary event at the same timing.
                        if let id = try index.companion(for: dialogue.event, claimed: claimedDialogues, budget: &budget) {
                            claimedDialogues.insert(id)
                            secondaryEvent = dialogues[id].event
                        }
                    }

                    let built = makeFuzzyMatchedCue(
                        entry: entry,
                        event: dialogue.event,
                        secondaryEvent: secondaryEvent,
                        textChanged: pair.textChanged,
                        timingChanged: pair.timingChanged,
                        stylesByLower: stylesByLower
                    )
                    importedCues.append((dialogue.ordinal, built.cue))
                    summary.fuzzyMetadataRestoredCount += 1
                    if built.droppedTextApproval { summary.droppedStaleTextApprovalsCount += 1 }
                    if built.droppedTimingApproval { summary.droppedStaleTimingApprovalsCount += 1 }
                    accumulateRestoredStats(for: built.cue, isAnimatedKaraoke: false, into: &summary)
                }

                summary.unmatchedMetadataCount += fuzzyCandidates.count - matchedEntryPositions.count
            }
        }

        // 4. Process all remaining unclaimed Dialogue events (plain lines, signs, \k karaoke, modified karaoke raw lines, fx/\p1).
        var nonDialogueEvents: [ASSNonDialogueEvent] = []
        for item in dialogues where !claimedDialogues.contains(item.dialogueIndex) {
            if item.dialogueIndex & 255 == 0 { try Task.checkCancellation() }
            let event = item.event
            if isPreservedNonDialogueEvent(event) {
                nonDialogueEvents.append(ASSNonDialogueEvent(
                    layer: event.layer,
                    startMs: event.startMs,
                    endMs: event.endMs,
                    style: event.style,
                    name: event.actor,
                    marginL: event.marginL,
                    marginR: event.marginR,
                    marginV: event.marginV,
                    effect: event.effect,
                    rawText: event.text
                ))
                continue
            }

            let rangeKey = "\(event.startMs)-\(event.endMs)-\(event.style.lowercased())"
            let attachedSignComment = signCommentsByRange.removeValue(forKey: rangeKey)
            let attachedRomaji = romajiCommentsByRange.removeValue(forKey: rangeKey)
            if attachedSignComment != nil {
                if let match = nonMLSComments.first(where: { $0.event.effect == "[SIGN]" && $0.event.startMs == event.startMs && $0.event.endMs == event.endMs }) {
                    consumedCommentOrdinals.insert(match.ordinal)
                }
            }
            if attachedRomaji != nil {
                if let match = nonMLSComments.first(where: { $0.event.actor == "Romaji" && $0.event.effect.isEmpty && $0.event.startMs == event.startMs && $0.event.endMs == event.endMs }) {
                    consumedCommentOrdinals.insert(match.ordinal)
                }
            }

            let cue = makePlainASSCue(
                event: event,
                stylesByLower: stylesByLower,
                attachedSignComment: attachedSignComment,
                attachedRomaji: attachedRomaji,
                maxTextBytes: limits.maxCueTextBytes
            )
            importedCues.append((item.ordinal, cue))
        }

        // Sort editable cues stably by `(startMs, originalOrder)` and assign 1-based indices.
        var sortComparisons = 0
        try importedCues.sort { lhs, rhs in
            sortComparisons += 1
            if sortComparisons & 255 == 0 { try Task.checkCancellation() }
            if lhs.cue.startMs != rhs.cue.startMs { return lhs.cue.startMs < rhs.cue.startMs }
            return lhs.order < rhs.order
        }
        let finalCues: [ImportedSubtitleCue] = importedCues.enumerated().map { idx, item in
            var cue = item.cue
            cue.index = idx + 1
            return cue
        }

        let preservedComments = nonMLSComments
            .filter { !consumedCommentOrdinals.contains($0.ordinal) }
            .map(\.event)

        let header = ImportedASSHeader(
            scriptInfoLines: scriptInfoLines,
            styleLines: styles.map(\.line),
            preservedComments: preservedComments,
            playResX: explicitPlayResX,
            playResY: explicitPlayResY,
            layoutResX: explicitLayoutResX,
            layoutResY: explicitLayoutResY,
            title: scriptTitle
        )
        // Styles are already preserved verbatim in `header.styleLines`; keep `rawStyleLines: []`
        // so `ASSStyleMerger.merge` never appends `_1` suffixes to existing style names.
        let nonDialoguePackage: ASSNonDialoguePackage? = nonDialogueEvents.isEmpty
            ? nil
            : ASSNonDialoguePackage(
                playResX: explicitPlayResX ?? resolution.playRes.x,
                playResY: explicitPlayResY ?? resolution.playRes.y,
                rawStyleLines: [],
                events: nonDialogueEvents
            )

        summary.importedCueCount = finalCues.count
        summary.preservedNonDialogueEventCount = nonDialogueEvents.count
        summary.preservedCommentCount = preservedComments.count

        let document = ImportedSubtitleDocument(
            format: format,
            sourceFileName: fileName,
            assHeader: header,
            nonDialoguePackage: nonDialoguePackage
        )
        let width = max(320, explicitPlayResX ?? (resolution.playRes.x > 0 ? resolution.playRes.x : 1920))
        let height = max(240, explicitPlayResY ?? (resolution.playRes.y > 0 ? resolution.playRes.y : 1080))
        return SubtitleImportResult(
            cues: finalCues,
            document: document,
            summary: summary,
            videoWidth: width,
            videoHeight: height,
            sourceLanguage: rawMetadata?.file.sourceLanguage,
            reviewTrack: rawMetadata?.file.track
        )
    }

    // MARK: - Cue Construction Helpers (ASS)

    private static func isAnimatedKaraokeEntry(_ cue: ASSReviewMetadata.Cue) -> Bool {
        guard let karaoke = cue.karaoke else { return false }
        return !karaoke.animation.isEmpty || cue.eventCount > 1
    }

    private static func hasRelatedUnclaimedEvents(
        for cue: ASSReviewMetadata.Cue,
        dialogues: [(dialogueIndex: Int, ordinal: Int, event: KaraokeScriptEvent)],
        index: ASSRestorationIndex,
        budget: inout ASSRestorationBudget
    ) throws -> Bool {
        if try index.hasRemaining(cue.events, budget: &budget) { return true }
        let expectedStyles = Set(cue.events.map { $0.style.lowercased() })
        let expectedText = cue.karaoke?.text ?? ""
        let expandedStart = max(0, cue.startMs - 2_000)
        let expandedEnd = cue.endMs + 2_000

        for id in try index.overlaps(expandedStart, expandedEnd, budget: &budget) {
            try budget.visit()
            let ev = dialogues[id].event
            if expectedStyles.contains(ev.style.lowercased()) { return true }
            if !expectedText.isEmpty {
                try budget.score()
                let visible = extractASSVisibleInfo(ev.text, style: nil).visibleText
                if textSimilarity(visible, expectedText) >= 0.45 { return true }
            }
        }
        return false
    }

    private struct FuzzyScore {
        let score: Double
        let textChanged: Bool
        let timingChanged: Bool
    }

    private static func scoreFuzzyMatch(
        entry: ASSReviewMetadata.RawEntry,
        expected: ASSReviewMetadata.Event,
        candidate: KaraokeScriptEvent
    ) -> FuzzyScore? {
        let candKey = ASSReviewMetadata.Event(candidate)
        let textExact = candKey.textHash == expected.textHash
        let styleMatch = candKey.style.caseInsensitiveCompare(expected.style) == .orderedSame

        let expStart = expected.startMs
        let expEnd = max(expStart, expected.endMs)
        let candStart = candidate.startMs
        let candEnd = max(candStart, candidate.endMs)
        let startDelta = abs(candStart - expStart)
        let endDelta = abs(candEnd - expEnd)
        let timingExact = startDelta <= 10 && endDelta <= 10

        let overlap = max(0, min(expEnd, candEnd) - max(expStart, candStart))
        let union = max(1, max(expEnd, candEnd) - min(expStart, candStart))
        let iou = Double(overlap) / Double(union)

        let candInfo = extractASSVisibleInfo(candidate.text, style: nil)
        let references = [entry.cue.karaoke?.text, entry.ai, entry.stt, entry.romaji]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let bestRefSim: Double? = references.isEmpty
            ? nil
            : references.map { textSimilarity(candInfo.visibleText, $0) }.max()

        // Eligibility gates prevent guessing unmatched metadata onto unrelated cues.
        var score: Double? = nil
        if textExact {
            // Text unchanged, timing or style edited externally.
            if iou > 0 {
                score = 2.0 + iou + (styleMatch ? 0.25 : 0.0)
            } else if styleMatch && min(startDelta, endDelta) <= 5_000 {
                let proximity = max(0, 1.0 - Double(min(startDelta, endDelta)) / 5_000.0)
                score = 1.5 + proximity * 0.4
            }
        } else if timingExact && styleMatch {
            // Same exact timestamp & style: in-place external text edit.
            score = 1.4 + (bestRefSim ?? 0.2) * 0.5
        } else if iou >= 0.5 {
            if let sim = bestRefSim, sim >= 0.45 {
                score = 1.0 + iou * 0.5 + sim * 0.5 + (styleMatch ? 0.15 : 0.0)
            } else if iou >= 0.75 && styleMatch && bestRefSim == nil {
                score = 0.9 + iou * 0.4
            }
        }

        guard let finalScore = score else { return nil }
        return FuzzyScore(
            score: finalScore,
            textChanged: !textExact,
            timingChanged: startDelta != 0 || endDelta != 0
        )
    }

    private static func makeExactMatchedCue(
        entry: ASSReviewMetadata.RawEntry,
        events: [KaraokeScriptEvent],
        stylesByLower: [String: KaraokeScriptStyle]
    ) -> ImportedSubtitleCue {
        let meta = entry.cue
        let isAnimated = isAnimatedKaraokeEntry(meta)
        let primary = events[0]
        let primaryStyle = stylesByLower[primary.style.lowercased()]
        let primaryInfo = extractASSVisibleInfo(primary.text, style: primaryStyle)
        let isDual = meta.karaoke == nil && events.count == 2
        let secondaryText: String = isDual
            ? extractASSVisibleInfo(events[1].text, style: stylesByLower[events[1].style.lowercased()]).visibleText
            : ""
        let visibleText: String = if let karaoke = meta.karaoke {
            karaoke.text
        } else {
            primaryInfo.visibleText
        }
        let zone: ZoneKind = primaryInfo.isTop ? .top : .bottom
        let isTypeset = meta.isSign || primary.style.caseInsensitiveCompare("Typeset") == .orderedSame
        let typesetCategory = isTypeset ? (primary.actor.isEmpty ? "sign" : primary.actor) : ""

        // Keep live animated karaoke dynamic so stage/layer/handoff rules re-apply cleanly;
        // preserve exact raw event snapshot for non-animated single/dual cues for byte-lossless round-trip.
        let importedState: ImportedASSCueState? = isAnimated ? nil : ImportedASSCueState(
            events: events,
            baselineText: visibleText,
            baselineStartMs: meta.startMs,
            baselineEndMs: meta.endMs,
            baselineIsItalic: primaryInfo.isItalic,
            baselineZone: zone,
            baselineIsSign: meta.isSign,
            baselineSignComment: meta.signComment,
            baselineSpeakerLabel: meta.speakerLabel,
            baselineSong: meta.song,
            baselineIsDualSpeaker: isDual,
            baselineSecondaryText: secondaryText,
            baselineKaraokeRaw: meta.karaoke?.rawValue ?? "",
            baselineFrameTiming: meta.frameTiming,
            leadingOverrideBlock: primaryInfo.leadingOverrideBlock
        )

        return ImportedSubtitleCue(
            cueID: meta.cueID,
            index: 1,
            startMs: meta.startMs,
            endMs: meta.endMs,
            zone: zone,
            text: visibleText,
            isItalic: primaryInfo.isItalic,
            isDualSpeaker: isDual,
            secondaryText: secondaryText,
            isTypeset: isTypeset,
            typesetCategory: typesetCategory,
            textColorHex: primaryInfo.textColorHex,
            typesetBounds: nil,
            isSign: meta.isSign,
            signComment: meta.signComment,
            song: meta.song,
            speakerLabel: meta.speakerLabel,
            locks: meta.locks,
            userApprovedText: meta.userApprovedText,
            userApprovedTiming: meta.userApprovedTiming,
            userModifiedText: meta.userModifiedText,
            userModifiedTiming: meta.userModifiedTiming,
            isBookmarked: meta.isBookmarked,
            frameTiming: meta.frameTiming,
            karaoke: meta.karaoke,
            sttOriginal: entry.stt,
            sttRomanized: entry.romaji,
            sttEnglish: entry.ai,
            importedASS: importedState,
            foreignReferenceText: meta.foreignReferenceText
        )
    }

    private static func makeFuzzyMatchedCue(
        entry: ASSReviewMetadata.RawEntry,
        event: KaraokeScriptEvent,
        secondaryEvent: KaraokeScriptEvent?,
        textChanged: Bool,
        timingChanged: Bool,
        stylesByLower: [String: KaraokeScriptStyle]
    ) -> (cue: ImportedSubtitleCue, droppedTextApproval: Bool, droppedTimingApproval: Bool) {
        let meta = entry.cue
        let style = stylesByLower[event.style.lowercased()]
        let info = extractASSVisibleInfo(event.text, style: style)

        let primaryRetimed = timingChanged
        let expectedSecondary = meta.eventCount == 2 ? meta.events.last : nil
        let actualSecondary = secondaryEvent.map(ASSReviewMetadata.Event.init)
        let textChanged = textChanged || expectedSecondary?.textHash != actualSecondary?.textHash
        let timingChanged = timingChanged || expectedSecondary?.startMs != actualSecondary?.startMs
            || expectedSecondary?.endMs != actualSecondary?.endMs
        let resolvedStartMs = primaryRetimed ? clampMs(event.startMs) : meta.startMs
        let resolvedEndMs = primaryRetimed ? max(resolvedStartMs, clampMs(event.endMs)) : meta.endMs
        let resolvedFrameTiming = timingChanged ? nil : meta.frameTiming

        // External file edits win; drop stale approval flags for any externally modified dimension.
        let droppedTextApproval = textChanged && meta.userApprovedText
        let droppedTimingApproval = timingChanged && meta.userApprovedTiming
        let approvedText = textChanged ? false : meta.userApprovedText
        let approvedTiming = timingChanged ? false : meta.userApprovedTiming

        let resolvedKaraoke: CueKaraoke?
        let visibleText: String
        if info.hasKaraokeTags {
            let kStyle = meta.karaoke?.style ?? karaokeStyle(from: style)
            let parsed = CueKaraoke(sourceText: event.text, style: kStyle)
            resolvedKaraoke = parsed
            visibleText = parsed.text
        } else if !textChanged, let existing = meta.karaoke, existing.animation.isEmpty {
            resolvedKaraoke = existing
            visibleText = existing.text
        } else {
            resolvedKaraoke = nil
            visibleText = info.visibleText
        }

        let isDual = secondaryEvent != nil
        let secondaryText = secondaryEvent.map {
            extractASSVisibleInfo($0.text, style: stylesByLower[$0.style.lowercased()]).visibleText
        } ?? ""
        let zone: ZoneKind = info.isTop ? .top : .bottom
        let isTypeset = meta.isSign || event.style.caseInsensitiveCompare("Typeset") == .orderedSame
        let typesetCategory = isTypeset ? (event.actor.isEmpty ? "sign" : event.actor) : ""
        let speakerLabel = (!meta.isSign && !event.actor.isEmpty) ? event.actor : meta.speakerLabel
        let rawEvents = [event] + (secondaryEvent.map { [$0] } ?? [])

        let importedState = ImportedASSCueState(
            events: rawEvents,
            baselineText: visibleText,
            baselineStartMs: resolvedStartMs,
            baselineEndMs: resolvedEndMs,
            baselineIsItalic: info.isItalic,
            baselineZone: zone,
            baselineIsSign: meta.isSign,
            baselineSignComment: meta.signComment,
            baselineSpeakerLabel: speakerLabel,
            baselineSong: meta.song,
            baselineIsDualSpeaker: isDual,
            baselineSecondaryText: secondaryText,
            baselineKaraokeRaw: resolvedKaraoke?.rawValue ?? "",
            baselineFrameTiming: resolvedFrameTiming,
            leadingOverrideBlock: info.leadingOverrideBlock
        )

        let cue = ImportedSubtitleCue(
            cueID: meta.cueID,
            index: 1,
            startMs: resolvedStartMs,
            endMs: resolvedEndMs,
            zone: zone,
            text: visibleText,
            isItalic: info.isItalic,
            isDualSpeaker: isDual,
            secondaryText: secondaryText,
            isTypeset: isTypeset,
            typesetCategory: typesetCategory,
            textColorHex: info.textColorHex,
            typesetBounds: nil,
            isSign: meta.isSign,
            signComment: meta.signComment,
            song: meta.song,
            speakerLabel: speakerLabel,
            locks: meta.locks,
            userApprovedText: approvedText,
            userApprovedTiming: approvedTiming,
            userModifiedText: textChanged ? false : meta.userModifiedText,
            userModifiedTiming: timingChanged ? false : meta.userModifiedTiming,
            isBookmarked: meta.isBookmarked,
            frameTiming: resolvedFrameTiming,
            karaoke: resolvedKaraoke,
            sttOriginal: entry.stt,
            sttRomanized: entry.romaji,
            sttEnglish: entry.ai,
            importedASS: importedState,
            foreignReferenceText: meta.foreignReferenceText
        )
        return (cue, droppedTextApproval, droppedTimingApproval)
    }

    private static func makePlainASSCue(
        event: KaraokeScriptEvent,
        stylesByLower: [String: KaraokeScriptStyle],
        attachedSignComment: String?,
        attachedRomaji: String?,
        maxTextBytes: Int
    ) -> ImportedSubtitleCue {
        let style = stylesByLower[event.style.lowercased()]
        let info = extractASSVisibleInfo(event.text, style: style)
        let startMs = clampMs(event.startMs)
        let endMs = max(startMs, clampMs(event.endMs))

        let inferredSong = inferSongTag(styleName: event.style, hasKaraokeTags: info.hasKaraokeTags)
        let isSignStyle = isSignLike(styleName: event.style, info: info, song: inferredSong)
        let isTypeset = isSignStyle || event.style.caseInsensitiveCompare("Typeset") == .orderedSame

        let resolvedKaraoke: CueKaraoke?
        let rawVisibleText: String
        if info.hasKaraokeTags {
            let parsed = CueKaraoke(sourceText: event.text, style: karaokeStyle(from: style))
            resolvedKaraoke = parsed
            rawVisibleText = parsed.text
        } else {
            resolvedKaraoke = nil
            rawVisibleText = info.visibleText
        }
        let visibleText = boundUTF8(rawVisibleText, limit: maxTextBytes)
        let zone: ZoneKind = info.isTop ? .top : .bottom
        let speakerLabel = isTypeset ? "" : event.actor
        let typesetCategory = isTypeset ? (event.actor.isEmpty ? "sign" : event.actor) : ""
        let signComment = attachedSignComment ?? ""

        let importedState = ImportedASSCueState(
            events: [event],
            baselineText: visibleText,
            baselineStartMs: startMs,
            baselineEndMs: endMs,
            baselineIsItalic: info.isItalic,
            baselineZone: zone,
            baselineIsSign: isSignStyle,
            baselineSignComment: signComment,
            baselineSpeakerLabel: speakerLabel,
            baselineSong: inferredSong,
            baselineIsDualSpeaker: false,
            baselineSecondaryText: "",
            baselineKaraokeRaw: resolvedKaraoke?.rawValue ?? "",
            baselineFrameTiming: nil,
            leadingOverrideBlock: info.leadingOverrideBlock
        )

        return ImportedSubtitleCue(
            cueID: nil,
            index: 1,
            startMs: startMs,
            endMs: endMs,
            zone: zone,
            text: visibleText,
            isItalic: info.isItalic,
            isDualSpeaker: false,
            secondaryText: "",
            isTypeset: isTypeset,
            typesetCategory: typesetCategory,
            textColorHex: info.textColorHex,
            typesetBounds: nil,
            isSign: isSignStyle,
            signComment: signComment,
            song: inferredSong,
            speakerLabel: speakerLabel,
            locks: [],
            userApprovedText: false,
            userApprovedTiming: false,
            userModifiedText: false,
            userModifiedTiming: false,
            isBookmarked: false,
            frameTiming: nil,
            karaoke: resolvedKaraoke,
            sttOriginal: "",
            sttRomanized: attachedRomaji ?? "",
            sttEnglish: "",
            importedASS: importedState
        )
    }

    private static func accumulateRestoredStats(
        for cue: ImportedSubtitleCue,
        isAnimatedKaraoke: Bool,
        into summary: inout SubtitleImportSummary
    ) {
        if cue.userApprovedText || cue.userApprovedTiming { summary.restoredApprovalsCount += 1 }
        if !cue.locks.isEmpty { summary.restoredLocksCount += 1 }
        if cue.isBookmarked { summary.restoredBookmarksCount += 1 }
        if !cue.sttOriginal.isEmpty || !cue.sttRomanized.isEmpty || !cue.sttEnglish.isEmpty {
            summary.restoredTranscriptsCount += 1
        }
        if isAnimatedKaraoke { summary.restoredAnimatedKaraokeCount += 1 }
    }

    // MARK: - ASS Tag & Style Analysis

    private struct ASSVisibleInfo {
        var visibleText: String
        var isItalic: Bool
        var isTop: Bool
        var hasKaraokeTags: Bool
        var hasDrawingTags: Bool
        var hasPositionedTags: Bool
        var textColorHex: String
        var leadingOverrideBlock: String?
    }

    /// True for generated `fx` rows and pure `\p1` vector drawings with no readable text.
    private static func isPreservedNonDialogueEvent(_ event: KaraokeScriptEvent) -> Bool {
        if event.isGenerated { return true }
        let info = extractASSVisibleInfo(event.text, style: nil)
        if info.hasDrawingTags && info.visibleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    private static func extractASSVisibleInfo(_ rawText: String, style: KaraokeScriptStyle?) -> ASSVisibleInfo {
        let segments = ASSTextLexer.segments(rawText)
        var visible = ""
        var drawingLevel = 0
        var hasDrawing = false
        var hasKaraoke = false
        var hasPositioned = false
        var isItalic = style.map { $0.text.italic } ?? false
        var isTop = style.map { $0.alignment >= 7 } ?? false
        var textColorHex = ""
        var leadingOverride: String? = nil
        var sawText = false

        for segment in segments {
            switch segment.kind {
            case .overrideBlock:
                if !sawText && leadingOverride == nil {
                    leadingOverride = segment.text
                }
                let inner = segment.text.dropFirst().dropLast(segment.text.hasSuffix("}") ? 1 : 0)
                for tag in CueKaraoke.tags(in: String(inner)) {
                    let trimmed = tag.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("\\i1") {
                        isItalic = true
                    } else if trimmed.hasPrefix("\\i0") {
                        isItalic = false
                    } else if trimmed == "\\an7" || trimmed == "\\an8" || trimmed == "\\an9" {
                        isTop = true
                    } else if trimmed.hasPrefix("\\an") && trimmed.count == 4 {
                        isTop = false
                    } else if trimmed.hasPrefix("\\pos(") || trimmed.hasPrefix("\\move(") {
                        hasPositioned = true
                    } else if isKaraokeOverrideTag(trimmed) {
                        hasKaraoke = true
                    } else if let pLevel = drawingScale(of: trimmed) {
                        drawingLevel = pLevel
                        if pLevel > 0 { hasDrawing = true }
                    } else if textColorHex.isEmpty, let hex = primaryColorHex(of: trimmed) {
                        textColorHex = hex
                    }
                }
            case .escape:
                guard drawingLevel == 0 else { continue }
                sawText = true
                switch segment.text {
                case "\\N", "\\n": visible += "\n"
                case "\\h": visible += "\u{00A0}"
                case "\\{": visible += "{"
                case "\\}": visible += "}"
                default: visible += String(segment.text.dropFirst())
                }
            case .text:
                guard drawingLevel == 0 else { continue }
                if !segment.text.isEmpty { sawText = true }
                visible += segment.text
            }
        }

        return ASSVisibleInfo(
            visibleText: visible,
            isItalic: isItalic,
            isTop: isTop,
            hasKaraokeTags: hasKaraoke,
            hasDrawingTags: hasDrawing,
            hasPositionedTags: hasPositioned,
            textColorHex: textColorHex,
            leadingOverrideBlock: leadingOverride
        )
    }

    private static func isKaraokeOverrideTag(_ tag: String) -> Bool {
        tag.wholeMatch(of: /\\(k[fo]?|K[fo]?)\s*\d+[^\\]*/) != nil
    }

    private static func drawingScale(of tag: String) -> Int? {
        guard let match = tag.wholeMatch(of: /\\p(\d+)/) else { return nil }
        return Int(match.output.1)
    }

    private static func primaryColorHex(of tag: String) -> String? {
        guard let match = tag.wholeMatch(of: /\\(?:1)?c&[Hh]([0-9A-Fa-f]{6})&?/) else { return nil }
        let bgr = String(match.output.1).uppercased()
        let bb = bgr.prefix(2), gg = bgr.dropFirst(2).prefix(2), rr = bgr.suffix(2)
        return "#\(rr)\(gg)\(bb)"
    }

    private static func inferSongTag(styleName: String, hasKaraokeTags: Bool) -> SongTag {
        let lower = styleName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = Set(lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        let section: SongSection
        if lower.contains("opening") || tokens.contains("op") || tokens.contains("ops") || lower.hasPrefix("op_") || lower.hasPrefix("op ") {
            section = .op
        } else if lower.contains("ending") || tokens.contains("ed") || tokens.contains("eds") || lower.hasPrefix("ed_") || lower.hasPrefix("ed ") {
            section = .ed
        } else {
            section = .none
        }
        let isKaraoke = hasKaraokeTags || lower.contains("karaoke") || tokens.contains("kfx")
        return SongTag(section: section, isKaraoke: isKaraoke)
    }

    private static func isSignLike(styleName: String, info: ASSVisibleInfo, song: SongTag) -> Bool {
        if song.isKaraoke || song.section != .none { return false }
        let lower = styleName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == ASSExporter.signStyleName || lower == "typeset" { return true }
        let songWords = ["karaoke", "song", "lyric", "op", "ed", "ops", "eds", "kfx"]
        let isSongStyle = songWords.contains { lower == $0 || lower.contains($0) }
        if !isSongStyle && ASSStyleMerger.isNonDialogueStyleName(styleName) {
            return true
        }
        return info.hasPositionedTags
    }

    private static func karaokeStyle(from scriptStyle: KaraokeScriptStyle?) -> KaraokeStyle {
        guard let scriptStyle else { return KaraokeStyle() }
        return KaraokeStyle(
            name: scriptStyle.name,
            fontName: scriptStyle.text.fontName,
            fontSize: max(12.0, scriptStyle.text.fontSize),
            isBold: scriptStyle.text.bold,
            isItalic: scriptStyle.text.italic,
            primaryHex: scriptStyle.primaryHex,
            secondaryHex: scriptStyle.secondaryHex,
            outlineHex: scriptStyle.outlineHex,
            outlineWidth: scriptStyle.outline,
            shadowDepth: scriptStyle.shadow
        )
    }

    /// Converts legacy SSA v4 `[V4 Styles]` lines (18 columns, legacy alignments) into v4+ `Style:` lines.
    private static func normalizeSSAV4StyleLine(_ rawLine: Substring, columns: [String]) -> String {
        guard let colon = rawLine.firstIndex(of: ":") else { return String(rawLine) }
        let rawFields = rawLine[rawLine.index(after: colon)...]
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let defaultV4 = [
            "name", "fontname", "fontsize", "primarycolour", "secondarycolour",
            "tertiarycolour", "backcolour", "bold", "italic", "borderstyle",
            "outline", "shadow", "alignment", "marginl", "marginr", "marginv",
            "alphalevel", "encoding"
        ]
        let keys = columns.isEmpty ? defaultV4 : columns
        var map: [String: String] = [:]
        for (idx, key) in keys.enumerated() where idx < rawFields.count {
            map[key] = rawFields[idx]
        }
        // SSA v4 `TertiaryColour` maps to ASS v4+ `OutlineColour`.
        if map["outlinecolour"] == nil, let tertiary = map["tertiarycolour"] {
            map["outlinecolour"] = tertiary
        }
        // Convert SSA v4 alignment (5/6/7=top, 9/10/11=mid) to numpad ASS v4+ alignment (7/8/9=top, 4/5/6=mid).
        if let alignStr = map["alignment"], let align = Int(alignStr) {
            let converted: Int = switch align {
            case 5: 7
            case 6: 8
            case 7: 9
            case 9: 4
            case 10: 5
            case 11: 6
            default: align
            }
            map["alignment"] = String(converted)
        }
        // Convert plain decimal BGR colors to &H00BBGGRR format.
        for key in ["primarycolour", "secondarycolour", "outlinecolour", "backcolour"] {
            if let value = map[key], !value.uppercased().hasPrefix("&H"), let number = Int64(value) {
                let u = UInt32(truncatingIfNeeded: UInt64(bitPattern: number))
                map[key] = String(format: "&H%08X", u)
            }
        }
        let orderedKeys = Array(map.keys)
        let orderedVals = orderedKeys.map { map[$0] ?? "" }
        return ASSStyleMerger.normalizedStyle(orderedVals, format: orderedKeys)
    }

    private static func scriptInfoString(_ key: String, in lines: [String]) -> String? {
        for line in lines where !line.hasPrefix(";") && !line.hasPrefix("!") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == key {
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    private static func scriptInfoInt(_ key: String, in lines: [String]) -> Int? {
        scriptInfoString(key, in: lines).flatMap { Int($0) }.flatMap { $0 > 0 ? min($0, 100_000) : nil }
    }

    private static func unescapePlainASSText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\{", with: "{")
            .replacingOccurrences(of: "\\}", with: "}")
    }

    // MARK: - Bounded SRT Parser

    private static func parseSRT(
        _ content: String,
        fileName: String,
        limits: SubtitleImportLimits
    ) throws -> SubtitleImportResult {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count <= limits.maxTotalLineCount else {
            throw SubtitleImportError.tooManyLines(count: lines.count, limit: limits.maxTotalLineCount)
        }
        for (idx, line) in lines.enumerated() {
            if idx & 511 == 0 { try Task.checkCancellation() }
            if line.utf8.count > limits.maxStandardLineBytes {
                throw SubtitleImportError.lineTooLong(lineNumber: idx + 1, bytes: line.utf8.count, limit: limits.maxStandardLineBytes)
            }
        }

        var cues: [ImportedSubtitleCue] = []
        var i = 0
        while i < lines.count {
            if i & 511 == 0 { try Task.checkCancellation() }
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                i += 1
                continue
            }
            var timeIdx = i
            if !trimmed.contains("-->"), i + 1 < lines.count, lines[i + 1].contains("-->") {
                timeIdx = i + 1
            }
            guard timeIdx < lines.count, let (startMs, endMs) = parseArrowTimestampRange(String(lines[timeIdx])) else {
                i += 1
                continue
            }

            var bodyLines: [Substring] = []
            var j = timeIdx + 1
            while j < lines.count && !lines[j].trimmingCharacters(in: .whitespaces).isEmpty {
                bodyLines.append(lines[j])
                j += 1
            }

            let rawBody = bodyLines.joined(separator: "\n")
            let cleaned = cleanSRTOrVTTBody(rawBody, decodeEntities: false)
            if !cleaned.text.isEmpty {
                guard cues.count < limits.maxEventCount else {
                    throw SubtitleImportError.tooManyEvents(count: cues.count + 1, limit: limits.maxEventCount)
                }
                guard cleaned.text.utf8.count <= limits.maxCueTextBytes else {
                    throw SubtitleImportError.lineTooLong(lineNumber: timeIdx + 2, bytes: cleaned.text.utf8.count, limit: limits.maxCueTextBytes)
                }
                cues.append(ImportedSubtitleCue(
                    index: cues.count + 1,
                    startMs: startMs,
                    endMs: endMs,
                    zone: cleaned.isTop ? .top : .bottom,
                    text: cleaned.text,
                    isItalic: cleaned.isItalic,
                    speakerLabel: cleaned.speaker
                ))
            }
            i = j + 1
        }

        guard !cues.isEmpty else {
            throw SubtitleImportError.malformedFile("No valid SubRip (.srt) timestamp blocks were found.")
        }

        return SubtitleImportResult(
            cues: cues,
            document: ImportedSubtitleDocument(format: .srt, sourceFileName: fileName),
            summary: SubtitleImportSummary(sourceFileName: fileName, format: .srt, importedCueCount: cues.count),
            videoWidth: 1920,
            videoHeight: 1080,
            sourceLanguage: nil,
            reviewTrack: nil
        )
    }

    // MARK: - Bounded WebVTT Parser

    private static func parseVTT(
        _ content: String,
        fileName: String,
        limits: SubtitleImportLimits
    ) throws -> SubtitleImportResult {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count <= limits.maxTotalLineCount else {
            throw SubtitleImportError.tooManyLines(count: lines.count, limit: limits.maxTotalLineCount)
        }
        for (idx, line) in lines.enumerated() {
            if idx & 511 == 0 { try Task.checkCancellation() }
            if line.utf8.count > limits.maxStandardLineBytes {
                throw SubtitleImportError.lineTooLong(lineNumber: idx + 1, bytes: line.utf8.count, limit: limits.maxStandardLineBytes)
            }
        }

        let firstNonEmpty = lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?.trimmingCharacters(in: .whitespaces) ?? ""
        guard firstNonEmpty.hasPrefix("WEBVTT") else {
            throw SubtitleImportError.malformedFile("WebVTT files must begin with a WEBVTT header.")
        }

        var cues: [ImportedSubtitleCue] = []
        var i = 0
        while i < lines.count {
            if i & 511 == 0 { try Task.checkCancellation() }
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("WEBVTT") {
                i += 1
                continue
            }
            if trimmed.hasPrefix("NOTE") || trimmed.hasPrefix("STYLE") || trimmed.hasPrefix("REGION") {
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    i += 1
                }
                continue
            }
            var timeIdx = i
            if !trimmed.contains("-->"), i + 1 < lines.count, lines[i + 1].contains("-->") {
                timeIdx = i + 1
            }
            guard timeIdx < lines.count, let (startMs, endMs) = parseArrowTimestampRange(String(lines[timeIdx])) else {
                i += 1
                continue
            }

            let settingsLine = String(lines[timeIdx])
            let isTopSetting = settingsLine.contains("line:0") || settingsLine.contains("line:1")
                || settingsLine.contains("line:5%") || settingsLine.contains("line:10%")

            var bodyLines: [Substring] = []
            var j = timeIdx + 1
            while j < lines.count && !lines[j].trimmingCharacters(in: .whitespaces).isEmpty {
                bodyLines.append(lines[j])
                j += 1
            }

            let rawBody = bodyLines.joined(separator: "\n")
            let cleaned = cleanSRTOrVTTBody(rawBody, decodeEntities: true)
            if !cleaned.text.isEmpty {
                guard cues.count < limits.maxEventCount else {
                    throw SubtitleImportError.tooManyEvents(count: cues.count + 1, limit: limits.maxEventCount)
                }
                guard cleaned.text.utf8.count <= limits.maxCueTextBytes else {
                    throw SubtitleImportError.lineTooLong(lineNumber: timeIdx + 2, bytes: cleaned.text.utf8.count, limit: limits.maxCueTextBytes)
                }
                cues.append(ImportedSubtitleCue(
                    index: cues.count + 1,
                    startMs: startMs,
                    endMs: endMs,
                    zone: (isTopSetting || cleaned.isTop) ? .top : .bottom,
                    text: cleaned.text,
                    isItalic: cleaned.isItalic,
                    speakerLabel: cleaned.speaker
                ))
            }
            i = j + 1
        }

        guard !cues.isEmpty else {
            throw SubtitleImportError.malformedFile("No valid WebVTT (.vtt) cues were found.")
        }

        return SubtitleImportResult(
            cues: cues,
            document: ImportedSubtitleDocument(format: .vtt, sourceFileName: fileName),
            summary: SubtitleImportSummary(sourceFileName: fileName, format: .vtt, importedCueCount: cues.count),
            videoWidth: 1920,
            videoHeight: 1080,
            sourceLanguage: nil,
            reviewTrack: nil
        )
    }

    private static func parseArrowTimestampRange(_ line: String) -> (Int, Int)? {
        guard let arrow = line.range(of: "-->") else { return nil }
        let left = line[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
        let rightRaw = line[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
        let right = rightRaw.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        guard let start = SubtitleTime.parse(left, allowShort: true),
              let end = SubtitleTime.parse(right, allowShort: true) else { return nil }
        let clampedStart = clampMs(start)
        return (clampedStart, max(clampedStart, clampMs(end)))
    }

    private static func cleanSRTOrVTTBody(
        _ raw: String,
        decodeEntities: Bool
    ) -> (text: String, isItalic: Bool, isTop: Bool, speaker: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let isItalic = lower.contains("<i>") || lower.contains("{\\i1}")
        let isTop = lower.contains("{\\an8}") || lower.contains("{\\an7}") || lower.contains("{\\an9}")
        var speaker = ""

        if let voiceMatch = text.firstMatch(of: /<v(?:\.[^>\s]+)*\s+([^>]+)>/) {
            speaker = String(voiceMatch.output.1).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Strip basic HTML / VTT inline tags and ASS alignment/italic tags in SRT/VTT payloads.
        text = text.replacingOccurrences(of: #"\{\\[^}]+\}"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"</?(?:i|b|u|c(?:\.[^>]*)?|v(?:\s+[^>]*)?|font(?:\s+[^>]*)?|ruby|rt)>"#, with: "", options: [.regularExpression, .caseInsensitive])
        if decodeEntities {
            text = text
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&nbsp;", with: "\u{00A0}")
                .replacingOccurrences(of: "&lrm;", with: "\u{200E}")
                .replacingOccurrences(of: "&rlm;", with: "\u{200F}")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, isItalic, isTop, speaker)
    }

    // MARK: - Text Similarity & Bounds

    private static func textSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = normalizedComparisonTokens(lhs)
        let b = normalizedComparisonTokens(rhs)
        if a.isEmpty && b.isEmpty { return 0 }
        if a == b { return 1.0 }
        let setA = Set(a), setB = Set(b)
        let wordInter = setA.intersection(setB).count
        let wordUnion = setA.union(setB).count
        let jaccard = wordUnion > 0 ? Double(wordInter) / Double(wordUnion) : 0.0

        // Character bigram Dice handles CJK and single-word typo edits cleanly.
        let flatA = a.joined()
        let flatB = b.joined()
        let dice = bigramDice(flatA, flatB)
        return max(jaccard, dice)
    }

    private static func normalizedComparisonTokens(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func bigramDice(_ a: String, _ b: String) -> Double {
        let charsA = Array(a.prefix(512)), charsB = Array(b.prefix(512))
        guard !charsA.isEmpty && !charsB.isEmpty else { return 0 }
        if charsA.count == 1 || charsB.count == 1 {
            return charsA == charsB ? 1.0 : 0.0
        }
        var countsA: [String: Int] = [:]
        for i in 0..<(charsA.count - 1) {
            countsA[String([charsA[i], charsA[i + 1]]), default: 0] += 1
        }
        var shared = 0
        for i in 0..<(charsB.count - 1) {
            let key = String([charsB[i], charsB[i + 1]])
            if let remaining = countsA[key], remaining > 0 {
                countsA[key] = remaining - 1
                shared += 1
            }
        }
        return Double(2 * shared) / Double((charsA.count - 1) + (charsB.count - 1))
    }

    private static func clampMs(_ ms: Int) -> Int {
        max(0, min(SubtitleTime.limit, ms))
    }

    private static func boundUTF8(_ text: String, limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        var bytes = 0
        var end = text.startIndex
        for idx in text.indices {
            let len = text[idx].utf8.count
            if bytes + len > limit { break }
            bytes += len
            end = text.index(after: idx)
        }
        return String(text[..<end])
    }
}

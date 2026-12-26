import Foundation

// MARK: - 19s Unified Pre-Export & Karaoke QC Gate

public enum PreExportQCSeverity: String, CaseIterable, Codable, Comparable, Sendable {
    case error
    case warning
    case info

    private var sortRank: Int {
        switch self {
        case .error: 0
        case .warning: 1
        case .info: 2
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.sortRank < rhs.sortRank
    }

    public var title: String {
        switch self {
        case .error: "Error"
        case .warning: "Warning"
        case .info: "Info"
        }
    }

    public var symbol: String {
        switch self {
        case .error: "exclamationmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }
}

public enum PreExportQCCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case karaokeEventBudget = "karaoke_event_budget"
    case karaokeLibassParity = "karaoke_libass_parity"
    case fontAttachments = "font_attachments"
    case karaokeOverlap = "karaoke_overlap"
    case emptyOrZeroDuration = "empty_or_zero_duration"
    case unresolvedSpeakerTag = "unresolved_speaker_tag"
    case outOfOrderTimestamps = "out_of_order_timestamps"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .karaokeEventBudget: "Karaoke Event Budget (> 600 / line)"
        case .karaokeLibassParity: "Karaoke libass Parity"
        case .fontAttachments: "Font Attachments"
        case .karaokeOverlap: "Single-Row Karaoke Overlap"
        case .emptyOrZeroDuration: "Empty or Zero-Duration Cues"
        case .unresolvedSpeakerTag: "Unresolved [Sxx] Speaker Tags"
        case .outOfOrderTimestamps: "Out-of-Order Timestamps"
        }
    }

    public var symbol: String {
        switch self {
        case .karaokeEventBudget: "speedometer"
        case .karaokeLibassParity: "wand.and.stars"
        case .fontAttachments: "textformat.alt"
        case .karaokeOverlap: "square.on.square"
        case .emptyOrZeroDuration: "clock.badge.exclamationmark"
        case .unresolvedSpeakerTag: "person.wave.2"
        case .outOfOrderTimestamps: "arrow.up.arrow.down"
        }
    }
}

public enum PreExportQCFixAction: Equatable, Codable, Sendable {
    case jumpToCue(cueID: UUID?, cueIndex: Int)
    case openSpeakerMapping
    case openFontPortability
    case openKaraokeWorkspace
}

public struct PreExportQCIssue: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var severity: PreExportQCSeverity
    public var category: PreExportQCCategory
    public var title: String
    public var detail: String
    public var fixHint: String
    public var cueID: UUID?
    public var cueIndex: Int?
    public var timecodeLabel: String?
    public var measuredValue: String?
    public var action: PreExportQCFixAction?

    public init(
        id: String,
        severity: PreExportQCSeverity,
        category: PreExportQCCategory,
        title: String,
        detail: String,
        fixHint: String,
        cueID: UUID? = nil,
        cueIndex: Int? = nil,
        timecodeLabel: String? = nil,
        measuredValue: String? = nil,
        action: PreExportQCFixAction? = nil
    ) {
        self.id = id
        self.severity = severity
        self.category = category
        self.title = title
        self.detail = detail
        self.fixHint = fixHint
        self.cueID = cueID
        self.cueIndex = cueIndex
        self.timecodeLabel = timecodeLabel
        self.measuredValue = measuredValue
        self.action = action
    }
}

public struct PreExportQCReport: Equatable, Codable, Sendable {
    public var issues: [PreExportQCIssue]
    public var fontCheckRan: Bool
    /// Set when the task ended before every check ran. Such a report says nothing about the payload.
    public var wasCancelled = false

    public var errorCount: Int { issues.count { $0.severity == .error } }
    public var warningCount: Int { issues.count { $0.severity == .warning } }
    public var infoCount: Int { issues.count { $0.severity == .info } }
    public var hasErrors: Bool { errorCount > 0 }
    public var isClean: Bool { issues.isEmpty && !wasCancelled }

    public var presentCategories: [PreExportQCCategory] {
        PreExportQCCategory.allCases.filter { cat in issues.contains { $0.category == cat } }
    }

    public func issues(in category: PreExportQCCategory) -> [PreExportQCIssue] {
        issues.filter { $0.category == category }
    }

    public init(issues: [PreExportQCIssue] = [], fontCheckRan: Bool = false) {
        self.issues = issues
        self.fontCheckRan = fontCheckRan
    }
}

/// Pure cue snapshot for `PreExportQCEngine`.
public struct PreExportQCCueInput: Equatable, Sendable {
    public var id: UUID?
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var speakerLabel: String
    public var isNoise: Bool
    public var isSign: Bool
    public var isTypeset: Bool
    public var zone: ZoneKind
    public var karaoke: CueKaraoke?
    public var song: SongTag

    public init(
        id: UUID? = nil,
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        speakerLabel: String = "",
        isNoise: Bool = false,
        isSign: Bool = false,
        isTypeset: Bool = false,
        zone: ZoneKind = .bottom,
        karaoke: CueKaraoke? = nil,
        song: SongTag = SongTag()
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.speakerLabel = speakerLabel
        self.isNoise = isNoise
        self.isSign = isSign
        self.isTypeset = isTypeset
        self.zone = zone
        self.karaoke = karaoke
        self.song = song
    }

    public init(id: UUID? = nil, exportable: ExportableSubtitleCue) {
        self.init(
            id: id,
            index: exportable.index,
            startMs: exportable.startMs,
            endMs: exportable.endMs,
            text: exportable.text,
            speakerLabel: exportable.speakerLabel,
            isNoise: exportable.isNoise,
            isSign: exportable.isSign,
            isTypeset: exportable.isTypeset,
            zone: exportable.zone,
            karaoke: exportable.karaoke,
            song: exportable.song
        )
    }
}

/// Complete payload inspected by `PreExportQCEngine.analyze(_:)`.
public struct PreExportQCInput: Sendable {
    public var cues: [PreExportQCCueInput]
    /// Rendered `.ass` script payload (when ASS / MKV / PGS export is active).
    public var assScript: String?
    /// Active episode Song Blocks included in export.
    public var importedKaraokeBlocks: [ImportedKaraokeBlock]
    public var globalTimingOffsetMs: Int
    /// Observations from `PsychoFrameTools.inspectASS(..., allowSystemFontFallback: false)`.
    public var strictFontPassSamples: [RenderedInspectionSampleInput]?
    /// When `true` (e.g. MKV muxing or strict verification), unattached fonts that trigger fallback
    /// under `allowSystemFontFallback: false` are `.error`; when `false` (standalone sidecar without
    /// attachment packaging), fallback is `.warning` while glyphs that an attached font lacks stay `.error`.
    public var requireSelfContainedFonts: Bool

    public init(
        cues: [PreExportQCCueInput],
        assScript: String? = nil,
        importedKaraokeBlocks: [ImportedKaraokeBlock] = [],
        globalTimingOffsetMs: Int = 0,
        strictFontPassSamples: [RenderedInspectionSampleInput]? = nil,
        requireSelfContainedFonts: Bool = true
    ) {
        self.cues = cues
        self.assScript = assScript
        self.importedKaraokeBlocks = importedKaraokeBlocks
        self.globalTimingOffsetMs = globalTimingOffsetMs
        self.strictFontPassSamples = strictFontPassSamples
        self.requireSelfContainedFonts = requireSelfContainedFonts
    }
}

/// Pure-Swift unified Pre-Export & Karaoke QC Gate.
/// Audits Karaoke & `libass` parity (`<= 600` events/line, `\blur <= 10`, zero vector `\clip(m ...)`
/// inside `\t(...)`, missing font attachments via `allowSystemFontFallback: false`, and single-row
/// non-handoff karaoke overlaps) alongside Subtitle & Metadata hygiene (empty/zero-duration cues,
/// unresolved `[Sxx]` speaker tags, and out-of-order timestamps).
public enum PreExportQCEngine: Sendable {
    public static let maxEventsPerKaraokeLine = KaraokeAnimation.maxEventsPerLine
    public static let maxBlurPixels = KaraokeAnimation.maxBlur

    /// Stops between two checks, and inside the long ones, when its task is cancelled. The report then has `wasCancelled`.
    public static func analyze(_ input: PreExportQCInput) -> PreExportQCReport {
        var issues: [PreExportQCIssue] = []
        var cancelled: PreExportQCReport {
            var report = PreExportQCReport()
            report.wasCancelled = true
            return report
        }
        if Task.isCancelled { return cancelled }

        // 1. Subtitle & Metadata Hygiene
        checkEmptyAndZeroDurationCues(in: input, issues: &issues)
        checkOutOfOrderTimestamps(in: input, issues: &issues)
        checkUnresolvedSpeakerTags(in: input, issues: &issues)

        // 2. Karaoke & libass Parity
        checkKaraokeOverlaps(in: input, issues: &issues)
        if Task.isCancelled { return cancelled }
        checkSongBlockBudgetsAndParity(in: input, issues: &issues)
        if Task.isCancelled { return cancelled }
        if let assScript = input.assScript, !assScript.isEmpty {
            checkASSScriptParityAndBudget(assScript, input: input, issues: &issues)
        }
        if Task.isCancelled { return cancelled }

        // 3. Strict Font Attachments (`allowSystemFontFallback: false`)
        let fontCheckRan: Bool
        if let strictSamples = input.strictFontPassSamples {
            fontCheckRan = true
            checkStrictFontAttachments(
                strictSamples,
                requireSelfContainedFonts: input.requireSelfContainedFonts,
                issues: &issues
            )
        } else {
            fontCheckRan = false
        }

        issues.sort { lhs, rhs in
            if lhs.severity != rhs.severity { return lhs.severity < rhs.severity }
            if lhs.category.rawValue != rhs.category.rawValue { return lhs.category.rawValue < rhs.category.rawValue }
            if (lhs.cueIndex ?? Int.max) != (rhs.cueIndex ?? Int.max) {
                return (lhs.cueIndex ?? Int.max) < (rhs.cueIndex ?? Int.max)
            }
            return lhs.id < rhs.id
        }

        return PreExportQCReport(issues: issues, fontCheckRan: fontCheckRan)
    }

    // MARK: - Subtitle & Metadata Hygiene

    private static func checkEmptyAndZeroDurationCues(in input: PreExportQCInput, issues: inout [PreExportQCIssue]) {
        let offset = SubtitleTime.clamp(input.globalTimingOffsetMs)
        for cue in input.cues where !cue.isNoise {
            let shiftedStart = max(0, SubtitleTime.clamp(cue.startMs) + offset)
            let shiftedEnd = SubtitleTime.clamp(cue.endMs) + offset
            let durationMs = shiftedEnd - shiftedStart
            let timecode = "\(formatShortTimecode(shiftedStart)) → \(formatShortTimecode(max(0, shiftedEnd)))"

            let visibleText = SubtitleQCLinter.extractVisibleLines(from: cue.text).joined()
            if visibleText.isEmpty {
                issues.append(
                    PreExportQCIssue(
                        id: "gate-empty-\(cue.index)-\(cue.id?.uuidString ?? "\(cue.startMs)")",
                        severity: .error,
                        category: .emptyOrZeroDuration,
                        title: "Empty subtitle cue",
                        detail: "Cue #\(cue.index) has no visible text after stripping ASS tags and whitespace.",
                        fixHint: "Add dialogue text, mark as Noise, or delete the empty cue before exporting.",
                        cueID: cue.id,
                        cueIndex: cue.index,
                        timecodeLabel: timecode,
                        measuredValue: "0 chars",
                        action: .jumpToCue(cueID: cue.id, cueIndex: cue.index)
                    )
                )
            }

            if durationMs <= 0 {
                issues.append(
                    PreExportQCIssue(
                        id: "gate-zerodur-\(cue.index)-\(cue.id?.uuidString ?? "\(cue.startMs)")",
                        severity: .error,
                        category: .emptyOrZeroDuration,
                        title: "Zero or negative cue duration",
                        detail: "Cue #\(cue.index) ends at or before its start timestamp (\(durationMs) ms).",
                        fixHint: "Extend the cue end time so it lasts at least 500 ms.",
                        cueID: cue.id,
                        cueIndex: cue.index,
                        timecodeLabel: timecode,
                        measuredValue: "\(durationMs) ms",
                        action: .jumpToCue(cueID: cue.id, cueIndex: cue.index)
                    )
                )
            }
        }
    }

    private static func checkOutOfOrderTimestamps(in input: PreExportQCInput, issues: inout [PreExportQCIssue]) {
        let offset = SubtitleTime.clamp(input.globalTimingOffsetMs)
        let active = input.cues.filter { !$0.isNoise }
        var previous: (cue: PreExportQCCueInput, start: Int)? = nil

        for cue in active {
            let shiftedStart = max(0, SubtitleTime.clamp(cue.startMs) + offset)
            if let prev = previous, shiftedStart < prev.start {
                let deltaMs = prev.start - shiftedStart
                issues.append(
                    PreExportQCIssue(
                        id: "gate-order-\(cue.index)-\(cue.id?.uuidString ?? "\(shiftedStart)")",
                        severity: .warning,
                        category: .outOfOrderTimestamps,
                        title: "Out-of-order timestamp",
                        detail: "Cue #\(cue.index) starts \(deltaMs) ms earlier than preceding cue #\(prev.cue.index).",
                        fixHint: "Sort cues chronologically in Sub Review (Display > Sort by Time) or verify the cue start time.",
                        cueID: cue.id,
                        cueIndex: cue.index,
                        timecodeLabel: "\(formatShortTimecode(shiftedStart)) < \(formatShortTimecode(prev.start))",
                        measuredValue: "-\(deltaMs) ms",
                        action: .jumpToCue(cueID: cue.id, cueIndex: cue.index)
                    )
                )
            }
            if previous == nil || shiftedStart >= previous!.start {
                previous = (cue, shiftedStart)
            }
        }
    }

    private static func checkUnresolvedSpeakerTags(in input: PreExportQCInput, issues: inout [PreExportQCIssue]) {
        let offset = SubtitleTime.clamp(input.globalTimingOffsetMs)
        var unresolvedByTag: [String: (count: Int, firstCue: PreExportQCCueInput?, sourceNote: String)] = [:]

        for cue in input.cues where !cue.isNoise && !cue.isSign {
            var tags = MOSSSpeakerMappingEngine.embeddedTags(in: cue.speakerLabel)
            let textTags = MOSSSpeakerMappingEngine.embeddedTags(in: cue.text)
            for tag in textTags where !tags.contains(tag) {
                tags.append(tag)
            }
            for tag in tags {
                var entry = unresolvedByTag[tag] ?? (0, nil, "episode cues")
                entry.count += 1
                if entry.firstCue == nil { entry.firstCue = cue }
                unresolvedByTag[tag] = entry
            }
        }

        for block in input.importedKaraokeBlocks {
            var blockTags: Set<String> = []
            if let cast = block.cast {
                for profile in cast.profiles {
                    if let tag = MOSSSpeakerMappingEngine.canonicalTag(for: profile.name) {
                        blockTags.insert(tag)
                    }
                }
            }
            for line in block.lines {
                for tag in MOSSSpeakerMappingEngine.embeddedTags(in: line.event.actor) {
                    blockTags.insert(tag)
                }
            }
            for tag in blockTags {
                var entry = unresolvedByTag[tag] ?? (0, nil, "Song Block “\(block.name)”")
                entry.count += 1
                if entry.firstCue != nil && !entry.sourceNote.contains("Song Block") {
                    entry.sourceNote = "episode cues & Song Block “\(block.name)”"
                }
                unresolvedByTag[tag] = entry
            }
        }

        for tag in unresolvedByTag.keys.sorted(by: MOSSSpeakerMappingEngine.naturalSortOrder) {
            let entry = unresolvedByTag[tag]!
            let timecode = entry.firstCue.map { formatShortTimecode(max(0, SubtitleTime.clamp($0.startMs) + offset)) }
            issues.append(
                PreExportQCIssue(
                    id: "gate-speaker-\(tag)",
                    severity: .warning,
                    category: .unresolvedSpeakerTag,
                    title: "Unresolved MOSS speaker tag \(tag)",
                    detail: "\(tag) appears on \(entry.count) \(entry.count == 1 ? "line" : "lines") in \(entry.sourceNote) without a character name.",
                    fixHint: "Map \(tag) to a Character Sheet entry or custom speaker name in MOSS Speaker Mapping.",
                    cueID: entry.firstCue?.id,
                    cueIndex: entry.firstCue?.index,
                    timecodeLabel: timecode,
                    measuredValue: "\(entry.count) \(entry.count == 1 ? "line" : "lines")",
                    action: .openSpeakerMapping
                )
            )
        }
    }

    // MARK: - Karaoke Overlap (Non-Handoff Single-Row)

    private static func checkKaraokeOverlaps(in input: PreExportQCInput, issues: inout [PreExportQCIssue]) {
        let offset = SubtitleTime.clamp(input.globalTimingOffsetMs)

        // A. Direct karaoke cues in episode
        let karaokeCues = input.cues.filter { !$0.isNoise && ($0.karaoke != nil || $0.song.isKaraoke) }
        let byZone = Dictionary(grouping: karaokeCues, by: \.zone)
        for (_, zoneCues) in byZone {
            let sorted = zoneCues.sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                if lhs.endMs != rhs.endMs { return lhs.endMs < rhs.endMs }
                return lhs.index < rhs.index
            }
            guard sorted.count >= 2 else { continue }
            for idx in 1..<sorted.count {
                let prev = sorted[idx - 1]
                let curr = sorted[idx]
                let prevStart = max(0, SubtitleTime.clamp(prev.startMs) + offset)
                let prevEnd = SubtitleTime.clamp(prev.endMs) + offset
                let currStart = max(0, SubtitleTime.clamp(curr.startMs) + offset)
                let currEnd = SubtitleTime.clamp(curr.endMs) + offset
                guard currStart < prevEnd else { continue }

                // Two-row staging allows crossfading across rows.
                let prevHasLanes = prev.karaoke?.animation.choreography?.hasLanes == true
                let currHasLanes = curr.karaoke?.animation.choreography?.hasLanes == true
                if prevHasLanes && currHasLanes { continue }

                // Paired bilingual lines (e.g. Romaji + Japanese) intentionally share the same time span.
                let prevSpan = KaraokeLinePlace.Span(startMs: prevStart, endMs: prevEnd)
                let currSpan = KaraokeLinePlace.Span(startMs: currStart, endMs: currEnd)
                if KaraokeLinePlace.isPaired(prevSpan, currSpan) { continue }

                // Valid handoff pair (both request handoff and overlap is bounded within handoff length).
                let overlapMs = prevEnd - currStart
                let prevTransition = prev.karaoke?.animation.choreography?.transition ?? prev.karaoke?.animation.lineTransition
                let currTransition = curr.karaoke?.animation.choreography?.transition ?? curr.karaoke?.animation.lineTransition
                if let pTrans = prevTransition, let cTrans = currTransition,
                   pTrans.handoffMode != .none, cTrans.handoffMode != .none
                {
                    let handoff = KaraokeLineHandoff(config: pTrans, gapMs: 0)
                    if overlapMs <= handoff.lengthMs { continue }
                }

                issues.append(
                    PreExportQCIssue(
                        id: "gate-karaoke-overlap-cue-\(prev.index)-\(curr.index)",
                        severity: .warning,
                        category: .karaokeOverlap,
                        title: "Overlapping single-row karaoke lines",
                        detail: "Karaoke cue #\(curr.index) overlaps cue #\(prev.index) by \(overlapMs) ms on a single row without a handoff.",
                        fixHint: "Trim cue #\(prev.index) end time, enable dual-row staging (Lines Take Turns), or configure a line-to-line handoff.",
                        cueID: curr.id,
                        cueIndex: curr.index,
                        timecodeLabel: "\(formatShortTimecode(currStart)) → \(formatShortTimecode(max(0, currEnd)))",
                        measuredValue: "\(overlapMs) ms",
                        action: .jumpToCue(cueID: curr.id, cueIndex: curr.index)
                    )
                )
            }
        }

        // B. Imported / generated Song Blocks
        for block in input.importedKaraokeBlocks {
            let blockHasLanes = block.cast?.hasLanes == true || block.choreography?.hasLanes == true
            if blockHasLanes { continue }
            let sorted = block.lines.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
            guard sorted.count >= 2 else { continue }

            for idx in 1..<sorted.count {
                let prev = sorted[idx - 1]
                let curr = sorted[idx]
                guard curr.startMs < prev.endMs else { continue }
                guard prev.event.style.caseInsensitiveCompare(curr.event.style) == .orderedSame else { continue }

                let prevSpan = KaraokeLinePlace.Span(startMs: prev.startMs, endMs: prev.endMs)
                let currSpan = KaraokeLinePlace.Span(startMs: curr.startMs, endMs: curr.endMs)
                if KaraokeLinePlace.isPaired(prevSpan, currSpan) { continue }

                let prevChoreo = block.lineChoreographyOverrides[prev.id] ?? block.choreography
                let currChoreo = block.lineChoreographyOverrides[curr.id] ?? block.choreography
                if prevChoreo?.hasLanes == true && currChoreo?.hasLanes == true { continue }

                let overlapMs = prev.endMs - curr.startMs
                if let pTrans = prevChoreo?.transition, let cTrans = currChoreo?.transition,
                   pTrans.handoffMode != .none, cTrans.handoffMode != .none
                {
                    let handoff = KaraokeLineHandoff(config: pTrans, gapMs: 0)
                    if overlapMs <= handoff.lengthMs { continue }
                }

                issues.append(
                    PreExportQCIssue(
                        id: "gate-karaoke-overlap-block-\(block.id.uuidString)-\(idx)",
                        severity: .warning,
                        category: .karaokeOverlap,
                        title: "Overlapping single-row Song Block lyrics",
                        detail: "Song Block “\(block.name)” has two single-row lyrics overlapping by \(overlapMs) ms at \(formatShortTimecode(curr.startMs)).",
                        fixHint: "Turn on Rows for Duets or dual-row staging in the Song Block, or trim the earlier lyric's end time.",
                        timecodeLabel: "\(formatShortTimecode(curr.startMs)) → \(formatShortTimecode(curr.endMs))",
                        measuredValue: "\(overlapMs) ms",
                        action: .openKaraokeWorkspace
                    )
                )
            }
        }
    }

    // MARK: - Karaoke Event Budget & libass Parity

    private static func checkSongBlockBudgetsAndParity(in input: PreExportQCInput, issues: inout [PreExportQCIssue]) {
        for block in input.importedKaraokeBlocks {
            let activeEffects = block.effects.filter { event in
                let layer = ImportedKaraokeLayer(number: event.layer, isDrawing: event.text.contains(#/\\p[1-9]/#))
                return !block.mutedLayers.contains(layer)
            }

            if !block.lines.isEmpty && !activeEffects.isEmpty {
                let ledger = KaraokeBudgetLedger(
                    activeEffects,
                    lines: block.lines.map {
                        // A template may write its rows in any style, so the style only settles what it can.
                        KaraokeBudgetLedger.Line(
                            style: $0.event.style, takesOtherStyles: true, actor: $0.event.actor,
                            startMs: $0.startMs, endMs: $0.endMs
                        )
                    },
                    reachMs: nil
                )
                let totals = ledger.totals
                for (index, line) in block.lines.enumerated() {
                    let count = totals[index]
                    if count > maxEventsPerKaraokeLine {
                        issues.append(
                            PreExportQCIssue(
                                id: "gate-budget-block-\(block.id.uuidString)-\(line.id.uuidString)",
                                severity: .error,
                                category: .karaokeEventBudget,
                                title: "Song Block line exceeds \(maxEventsPerKaraokeLine)-event budget",
                                detail: "Song Block “\(block.name)” emits \(count) fx events for “\(line.text.prefix(40))” (limit is \(maxEventsPerKaraokeLine) events/line).",
                                fixHint: "Reduce particle density, gradient bands, or echo layers and re-apply the Song Block.",
                                timecodeLabel: "\(formatShortTimecode(line.startMs)) → \(formatShortTimecode(line.endMs))",
                                measuredValue: "\(count) / \(maxEventsPerKaraokeLine)",
                                action: .openKaraokeWorkspace
                            )
                        )
                    }
                }
            }

            // If no rendered ASS script is supplied, still audit block.effects directly for \blur and \t(\clip(m...)).
            if input.assScript == nil {
                auditEventsForLibassParity(
                    activeEffects,
                    sourceLabel: "Song Block “\(block.name)”",
                    issues: &issues
                )
            }
        }
    }

    /// A row of a script as two parts of the app both know it.
    private struct ScriptRow: Hashable {
        var layer: Int
        var startCs: Int
        var endCs: Int
        var text: String
    }

    private static func checkASSScriptParityAndBudget(
        _ assScript: String,
        input: PreExportQCInput,
        issues: inout [PreExportQCIssue]
    ) {
        let script = KaraokeScript(assScript)
        let allEvents: [KaraokeScriptEvent] = script.lines.compactMap { line in
            if case .event(let event, _) = line { return event }
            return nil
        }
        // The lines that a template was applied to say which styles are karaoke, and where one line ends.
        let sources = allEvents.filter(\.isKaraokeSource)
        let karaokeStyles = Set((sources.map(\.style) + input.importedKaraokeBlocks.flatMap(\.lines).map(\.event.style)).map { $0.lowercased() })
        let karaokeEvents = allEvents.filter { !$0.isComment && isKaraokeOrFXEvent($0, karaokeStyles: karaokeStyles) }
        guard !karaokeEvents.isEmpty, !Task.isCancelled else { return }

        // 1. \blur <= 10 and zero vector \clip(m ...) inside \t(...). Dialogue and imported signs may do as they like.
        auditEventsForLibassParity(karaokeEvents, sourceLabel: "ASS export", issues: &issues)

        // 2. <= 600 events/line for karaoke/fx events in the rendered ASS script
        guard karaokeEvents.count > maxEventsPerKaraokeLine, !Task.isCancelled else { return }

        // `checkSongBlockBudgetsAndParity` counted the rows of the Song Blocks already.
        let offset = SubtitleTime.clamp(input.globalTimingOffsetMs)
        let blockRows = Set(input.importedKaraokeBlocks.lazy.flatMap(\.shownEffects).map { event in
            ScriptRow(layer: event.layer, startCs: centiseconds(event.startMs + offset), endCs: centiseconds(event.endMs + offset), text: event.text)
        })
        let events = blockRows.isEmpty ? karaokeEvents : karaokeEvents.filter {
            !blockRows.contains(ScriptRow(layer: $0.layer, startCs: centiseconds($0.startMs), endCs: centiseconds($0.endMs), text: $0.text))
        }
        guard events.count > maxEventsPerKaraokeLine else { return }

        let cues = karaokeCues(of: input)
        let ledger = KaraokeBudgetLedger(
            events,
            lines: cues.map { cue, style in
                KaraokeBudgetLedger.Line(
                    style: style, takesOtherStyles: style == nil, actor: ASSExporter.sanitizeEventName(cue.speakerLabel),
                    startMs: max(0, SubtitleTime.clamp(cue.startMs) + offset), endMs: SubtitleTime.clamp(cue.endMs) + offset
                )
            } + sources.map {
                KaraokeBudgetLedger.Line(style: $0.style, takesOtherStyles: true, actor: $0.actor, startMs: $0.startMs, endMs: $0.endMs)
            },
            reachMs: 2_500
        )
        guard !Task.isCancelled else { return }

        for (entry, count) in ledger.counts.sorted(by: { ($0.key.line, $0.key.style) < ($1.key.line, $1.key.style) })
        where count > maxEventsPerKaraokeLine {
            if cues.indices.contains(entry.line) {
                let cue = cues[entry.line].cue
                issues.append(
                    PreExportQCIssue(
                        id: "gate-budget-ass-cue-\(cue.index)-\(entry.style)",
                        severity: .error,
                        category: .karaokeEventBudget,
                        title: "Karaoke line exceeds \(maxEventsPerKaraokeLine)-event budget",
                        detail: "Cue #\(cue.index) emits \(count) rendered ASS events (limit is \(maxEventsPerKaraokeLine) events/line for smooth libass playback).",
                        fixHint: "Simplify stacked karaoke slots, particle counts, or gradient bands on cue #\(cue.index).",
                        cueID: cue.id,
                        cueIndex: cue.index,
                        timecodeLabel: "\(formatShortTimecode(cue.startMs)) → \(formatShortTimecode(cue.endMs))",
                        measuredValue: "\(count) / \(maxEventsPerKaraokeLine)",
                        action: .jumpToCue(cueID: cue.id, cueIndex: cue.index)
                    )
                )
            } else {
                let line = sources[entry.line - cues.count]
                issues.append(
                    PreExportQCIssue(
                        id: "gate-budget-ass-line-\(entry.style)-\(line.startMs)-\(entry.line)",
                        severity: .error,
                        category: .karaokeEventBudget,
                        title: "Karaoke line exceeds \(maxEventsPerKaraokeLine)-event budget",
                        detail: "“\(CueKaraoke(sourceText: line.text).text.prefix(40))” emits \(count) rendered ASS events (limit is \(maxEventsPerKaraokeLine) events/line for smooth libass playback).",
                        fixHint: "Reduce particle counts, gradient bands, or template loop iterations in Karaoke.",
                        timecodeLabel: "\(formatShortTimecode(line.startMs)) → \(formatShortTimecode(line.endMs))",
                        measuredValue: "\(count) / \(maxEventsPerKaraokeLine)",
                        action: .openKaraokeWorkspace
                    )
                )
            }
        }

        // 3. Rows of imported `.ass` lines that nobody in the app knows: only how close they are says what one line is.
        let strays = Dictionary(grouping: ledger.strays) { KaraokeBudgetLedger.styleKey($0.style) }
        for (styleKey, events) in strays.sorted(by: { $0.key < $1.key }) where events.count > maxEventsPerKaraokeLine {
            let peak = peakClusterCount(in: events)
            guard peak.count > maxEventsPerKaraokeLine else { continue }
            issues.append(
                PreExportQCIssue(
                    id: "gate-budget-ass-cluster-\(styleKey)-\(peak.startMs)",
                    severity: .error,
                    category: .karaokeEventBudget,
                    title: "Karaoke line exceeds \(maxEventsPerKaraokeLine)-event budget",
                    detail: "Style “\(events.first?.style ?? styleKey)” peaks at \(peak.count) karaoke events in one line window around \(formatShortTimecode(peak.startMs)) (limit is \(maxEventsPerKaraokeLine)).",
                    fixHint: "Reduce particle counts, gradient bands, or template loop iterations in Karaoke.",
                    timecodeLabel: "\(formatShortTimecode(peak.startMs)) → \(formatShortTimecode(peak.endMs))",
                    measuredValue: "\(peak.count) / \(maxEventsPerKaraokeLine)",
                    action: .openKaraokeWorkspace
                )
            )
        }
    }

    /// The karaoke cues that the script draws, in its order, with the name of their style there. Nil for a cue that is only
    /// tagged as karaoke: what an imported effect draws for it can have any style.
    private static func karaokeCues(of input: PreExportQCInput) -> [(cue: PreExportQCCueInput, style: String?)] {
        let cues = input.cues.filter { !$0.isNoise && ($0.karaoke != nil || $0.song.isKaraoke) }
            .sorted { ($0.startMs, $0.endMs, $0.index) < ($1.startMs, $1.endMs, $1.index) }
        var exported = cues.enumerated().map { offset, cue in
            ExportableSubtitleCue(
                index: offset, startMs: cue.startMs, endMs: cue.endMs, zone: cue.zone, text: cue.text, isTypeset: cue.isTypeset,
                isSign: cue.isSign, song: cue.song, karaoke: cue.karaoke
            )
        }
        // A Song Block draws these lines instead.
        if !input.importedKaraokeBlocks.isEmpty { exported = ImportedKaraokeExport.uncovered(exported, by: input.importedKaraokeBlocks) }
        let names = CueKaraokeStyles(exported, playResX: 1920, playResY: 1080, marginLR: 0, marginV: 0)
        return exported.map { line in (cues[line.index], line.shownKaraoke.map { names.name(of: $0.style) }) }
    }

    private static func auditEventsForLibassParity(
        _ events: [KaraokeScriptEvent],
        sourceLabel: String,
        issues: inout [PreExportQCIssue]
    ) {
        var blurViolations = 0
        var maxBlurSeen: Double = 0
        var firstBlurEvent: (event: KaraokeScriptEvent, tag: String)? = nil

        var vectorClipViolations = 0
        var firstVectorClipEvent: (event: KaraokeScriptEvent, snippet: String)? = nil

        for event in events {
            if Task.isCancelled { return }
            for block in overrideBlocks(in: event.text) {
                // Check \blur and \be limits (0...10)
                for match in block.matches(of: /\\(?:blur|be)(-?[\d.]+)/) {
                    let parsed = Double(match.output.1)
                    let invalid = parsed.map { !$0.isFinite || $0 < 0 || $0 > maxBlurPixels } ?? true
                    if invalid {
                        blurViolations += 1
                        if let parsed, parsed.isFinite {
                            maxBlurSeen = max(maxBlurSeen, parsed)
                        }
                        if firstBlurEvent == nil {
                            firstBlurEvent = (event, String(match.output.0))
                        }
                    }
                }

                // Check animated vector \clip(m ...) / \iclip(m ...) inside \t(...)
                for transform in transformBodies(in: block) {
                    if transform.contains(#/(?i)\\i?clip\(\s*(?:\d+\s*,\s*)?m\b/#) {
                        vectorClipViolations += 1
                        if firstVectorClipEvent == nil {
                            firstVectorClipEvent = (event, String(transform.prefix(64)))
                        }
                    }
                }
            }
        }

        if let first = firstBlurEvent, blurViolations > 0 {
            let measured = maxBlurSeen > 0 ? String(format: "%.1f px", maxBlurSeen) : first.tag
            issues.append(
                PreExportQCIssue(
                    id: "gate-parity-blur-\(first.event.startMs)",
                    severity: .error,
                    category: .karaokeLibassParity,
                    title: "Karaoke \\blur exceeds mpv/IINA limit (> \(Int(maxBlurPixels)))",
                    detail: "\(blurViolations) \(blurViolations == 1 ? "event" : "events") in \(sourceLabel) use \(first.tag) (libass/mpv/IINA cap is \\blur <= \(Int(maxBlurPixels))).",
                    fixHint: "Lower glow/blur size to \(Int(maxBlurPixels)) or less so mpv and IINA stay within their glyph cache.",
                    timecodeLabel: "\(formatShortTimecode(first.event.startMs)) → \(formatShortTimecode(first.event.endMs))",
                    measuredValue: measured,
                    action: .openKaraokeWorkspace
                )
            )
        }

        if let first = firstVectorClipEvent, vectorClipViolations > 0 {
            issues.append(
                PreExportQCIssue(
                    id: "gate-parity-vector-clip-\(first.event.startMs)",
                    severity: .error,
                    category: .karaokeLibassParity,
                    title: "Animated vector \\clip(m …) inside \\t(…)",
                    detail: "\(vectorClipViolations) \(vectorClipViolations == 1 ? "event" : "events") in \(sourceLabel) animate a vector drawing \\clip inside \\t(…) (\(first.snippet)).",
                    fixHint: "Replace animated vector \\clip(m …) inside \\t(…) with rectangular \\clip(x1,y1,x2,y2) or separate static clip events.",
                    timecodeLabel: "\(formatShortTimecode(first.event.startMs)) → \(formatShortTimecode(first.event.endMs))",
                    measuredValue: "\(vectorClipViolations) \(vectorClipViolations == 1 ? "event" : "events")",
                    action: .openKaraokeWorkspace
                )
            )
        }
    }

    // MARK: - Strict Font Attachments (`allowSystemFontFallback: false`)

    private static func checkStrictFontAttachments(
        _ strictSamples: [RenderedInspectionSampleInput],
        requireSelfContainedFonts: Bool,
        issues: inout [PreExportQCIssue]
    ) {
        struct FontFailure {
            var requestedFont: String
            var resolvedFont: String?
            var isFallback: Bool
            var missingCharacters: Set<String>
            var firstTimestampMs: Int
        }

        // libass found these among the attachments, so a glyph that is missing there is missing for every viewer.
        let attached = Set(strictSamples.lazy.flatMap(\.fontDiagnostics).filter {
            $0.confidence == .authoritativeLibass && !$0.isFallback && $0.resolvedFont?.isEmpty == false
        }.map { $0.requestedFont.lowercased() })
        var failuresByKey: [String: FontFailure] = [:]

        for sample in strictSamples {
            for diag in sample.fontDiagnostics {
                let requested = diag.requestedFont.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !requested.isEmpty else { continue }
                let resolved = diag.resolvedFont?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedMissing = (resolved?.isEmpty ?? true)
                let hasMissingGlyphs = !diag.missingCharacters.isEmpty
                let failedStrictMatch = diag.isFallback || resolvedMissing || hasMissingGlyphs
                guard failedStrictMatch else { continue }

                let key = requested.lowercased()
                if var existing = failuresByKey[key] {
                    existing.isFallback = existing.isFallback || diag.isFallback
                    existing.missingCharacters.formUnion(diag.missingCharacters)
                    existing.firstTimestampMs = min(existing.firstTimestampMs, sample.timestampMs)
                    if existing.resolvedFont == nil { existing.resolvedFont = resolved }
                    failuresByKey[key] = existing
                } else {
                    failuresByKey[key] = FontFailure(
                        requestedFont: requested,
                        resolvedFont: resolved,
                        isFallback: diag.isFallback,
                        missingCharacters: Set(diag.missingCharacters),
                        firstTimestampMs: sample.timestampMs
                    )
                }
            }
        }

        for key in failuresByKey.keys.sorted() {
            let fail = failuresByKey[key]!
            let hasMissingGlyphs = !fail.missingCharacters.isEmpty
            let lacksGlyphs = hasMissingGlyphs && attached.contains(key)
            let severity: PreExportQCSeverity = requireSelfContainedFonts || lacksGlyphs ? .error : .warning

            var detailParts: [String] = []
            if !lacksGlyphs, fail.isFallback || (fail.resolvedFont?.isEmpty ?? true) {
                detailParts.append("not resolved from exported font attachments (allowSystemFontFallback: false)")
            }
            if hasMissingGlyphs {
                let sampleGlyphs = fail.missingCharacters.sorted().prefix(6).joined(separator: " ")
                detailParts.append("missing glyphs: \(sampleGlyphs)")
            }

            issues.append(
                PreExportQCIssue(
                    id: "gate-font-\(key)",
                    severity: severity,
                    category: .fontAttachments,
                    title: "\(lacksGlyphs ? "Missing letters in font" : "Missing font attachment"): \(fail.requestedFont)",
                    detail: "“\(fail.requestedFont)” \(detailParts.joined(separator: "; ")).",
                    fixHint: lacksGlyphs
                        ? "Use a font that has these letters for this text, or change the text."
                        : "Attach the .ttf/.otf font file in Export > Mastering / Muxing or inspect Font Portability.",
                    timecodeLabel: formatShortTimecode(fail.firstTimestampMs),
                    measuredValue: hasMissingGlyphs ? "\(fail.missingCharacters.count) missing glyphs" : "Unattached",
                    action: .openFontPortability
                )
            )
        }
    }

    // MARK: - Parsing Helpers

    /// A `\p1` drawing alone is no karaoke: the masks and shapes of imported signs are drawings as well.
    private static func isKaraokeOrFXEvent(_ event: KaraokeScriptEvent, karaokeStyles: Set<String>) -> Bool {
        if event.isGenerated { return true }
        let styleLower = event.style.lowercased()
        if styleLower.contains("karaoke") || styleLower == "op" || styleLower == "ed"
            || styleLower.hasPrefix("op ") || styleLower.hasPrefix("ed ")
            || styleLower.hasPrefix("op-") || styleLower.hasPrefix("ed-")
            || karaokeStyles.contains(styleLower)
        {
            return true
        }
        return event.text.contains(#/\\(?:k[fo]?|K)\d/#)
    }

    private static func centiseconds(_ ms: Int) -> Int { (max(0, SubtitleTime.clamp(ms)) + 5) / 10 }

    private static func peakClusterCount(in events: [KaraokeScriptEvent]) -> (count: Int, startMs: Int, endMs: Int) {
        let sorted = events.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
        guard !sorted.isEmpty else { return (0, 0, 0) }

        // First check sweep-line concurrent peak.
        var endpoints: [(time: Int, delta: Int)] = []
        endpoints.reserveCapacity(sorted.count * 2)
        for event in sorted {
            endpoints.append((event.startMs, 1))
            endpoints.append((max(event.startMs + 1, event.endMs), -1))
        }
        endpoints.sort { lhs, rhs in
            if lhs.time != rhs.time { return lhs.time < rhs.time }
            return lhs.delta < rhs.delta // end before start at same instant
        }
        var active = 0
        var bestCount = 0
        var bestStart = sorted[0].startMs
        var bestEnd = sorted[0].endMs
        for point in endpoints {
            active += point.delta
            if active > bestCount {
                bestCount = active
                bestStart = point.time
                bestEnd = point.time
            }
        }

        // Also check short contiguous line-clusters (<= 15s total span with no > 250ms gap) for sequential syllable bursts.
        var clusterCount = 1
        var clusterStart = sorted[0].startMs
        var clusterEnd = sorted[0].endMs
        for idx in 1..<sorted.count {
            let event = sorted[idx]
            let connects = event.startMs <= clusterEnd + 250
            let withinLineSpan = max(clusterEnd, event.endMs) - clusterStart <= 15_000
            if connects && withinLineSpan {
                clusterCount += 1
                clusterEnd = max(clusterEnd, event.endMs)
            } else {
                if clusterCount > bestCount {
                    bestCount = clusterCount
                    bestStart = clusterStart
                    bestEnd = clusterEnd
                }
                clusterCount = 1
                clusterStart = event.startMs
                clusterEnd = event.endMs
            }
        }
        if clusterCount > bestCount {
            bestCount = clusterCount
            bestStart = clusterStart
            bestEnd = clusterEnd
        }

        return (bestCount, bestStart, bestEnd)
    }

    /// Extracts `{...}` override blocks from an ASS dialogue text field.
    static func overrideBlocks(in text: String) -> [String] {
        var blocks: [String] = []
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "{" {
                let bodyStart = text.index(after: idx)
                var scan = bodyStart
                var parenDepth = 0
                while scan < text.endIndex {
                    let ch = text[scan]
                    if ch == "(" { parenDepth += 1 }
                    else if ch == ")" { parenDepth = max(0, parenDepth - 1) }
                    else if ch == "}" && parenDepth == 0 {
                        blocks.append(String(text[bodyStart..<scan]))
                        idx = text.index(after: scan)
                        break
                    }
                    scan = text.index(after: scan)
                }
                if scan == text.endIndex { break }
            } else {
                idx = text.index(after: idx)
            }
        }
        return blocks
    }

    /// Extracts every balanced `\t(...)` argument body from one ASS override block.
    static func transformBodies(in overrideBlock: String) -> [String] {
        var bodies: [String] = []
        var idx = overrideBlock.startIndex
        while idx < overrideBlock.endIndex {
            guard overrideBlock[idx] == "\\" else {
                idx = overrideBlock.index(after: idx)
                continue
            }
            let afterSlash = overrideBlock.index(after: idx)
            guard afterSlash < overrideBlock.endIndex, overrideBlock[afterSlash] == "t" else {
                idx = afterSlash
                continue
            }
            let openParen = overrideBlock.index(after: afterSlash)
            guard openParen < overrideBlock.endIndex, overrideBlock[openParen] == "(" else {
                idx = openParen
                continue
            }
            let bodyStart = overrideBlock.index(after: openParen)
            var scan = bodyStart
            var depth = 1
            while scan < overrideBlock.endIndex && depth > 0 {
                let ch = overrideBlock[scan]
                if ch == "(" { depth += 1 }
                else if ch == ")" { depth -= 1 }
                if depth == 0 { break }
                scan = overrideBlock.index(after: scan)
            }
            if depth == 0 {
                bodies.append(String(overrideBlock[bodyStart..<scan]))
                idx = overrideBlock.index(after: scan)
            } else {
                break
            }
        }
        return bodies
    }

    private static func formatShortTimecode(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let totalSec = clamped / 1000
        let minutes = totalSec / 60
        let seconds = totalSec % 60
        let tenths = (clamped % 1000) / 100
        return String(format: "%02ld:%02ld.%ld", minutes, seconds, tenths)
    }
}

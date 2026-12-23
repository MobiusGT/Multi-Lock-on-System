import Foundation

// MARK: - 12-18 Strictly Manual QC Fix-It Engine

/// A mechanical, wording-preserving fix for a `SubtitleQCLinter` finding.
public enum SubtitleQCFixKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case repairItalics = "repair_italics"
    case normalizeJapanesePunctuation = "normalize_japanese_punctuation"
    case removeRepeatedPunctuation = "remove_repeated_punctuation"
    case repairEllipses = "repair_ellipses"
    case repairQuotes = "repair_quotes"
    case removeSpacesBeforePunctuation = "remove_spaces_before_punctuation"
    case collapseSpaces = "collapse_spaces"
    case addMissingSpaces = "add_missing_spaces"
    case moveToTopZone = "move_to_top_zone"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .repairItalics: "Close Italics"
        case .normalizeJapanesePunctuation: "Normalize JP Punctuation"
        case .removeRepeatedPunctuation: "Remove Repeated Punctuation"
        case .repairEllipses: "Repair Ellipses"
        case .repairQuotes: "Repair Quotes"
        case .removeSpacesBeforePunctuation: "Remove Spaces Before Punctuation"
        case .collapseSpaces: "Collapse Double Spaces"
        case .addMissingSpaces: "Add Missing Spaces"
        case .moveToTopZone: "Flip to Top (\\an8)"
        }
    }

    public var symbol: String {
        switch self {
        case .repairItalics: "italic"
        case .normalizeJapanesePunctuation: "quote.opening"
        case .removeRepeatedPunctuation: "exclamationmark.questionmark"
        case .repairEllipses: "ellipsis"
        case .repairQuotes: "quote.closing"
        case .removeSpacesBeforePunctuation: "arrow.left.to.line"
        case .collapseSpaces: "arrow.left.and.right"
        case .addMissingSpaces: "space"
        case .moveToTopZone: "arrow.up.to.line"
        }
    }

    public var help: String {
        switch self {
        case .repairItalics:
            "Adds the missing </i> or {\\i0} at the end of the cue. Italics already run to the end, so nothing looks different."
        case .normalizeJapanesePunctuation:
            "Converts 「」 and 『』 to quotes, 。、！？ to . , ! ? and ideographic spaces to spaces on English lines, outside {…} tags."
        case .removeRepeatedPunctuation:
            "Turns ,, into , and marks like ??! or !!? into ?! or !?. Emphasis like !!, ?? and ?! is kept."
        case .repairEllipses:
            "Writes .., .... and . . . as three dots. Number ranges, file paths and Japanese lines are kept."
        case .repairQuotes:
            "Fixes doubled quotes, quotes that don’t match, spaces just inside quotes, and a backtick used as an apostrophe. A quote that closes in another cue is kept."
        case .removeSpacesBeforePunctuation:
            "Removes the space before , . ! ? ; and : at the end of a word. Numbers like .45, smileys and ellipses are kept."
        case .collapseSpaces:
            "Collapses repeated spaces in visible text to one and removes them at the start or end of a line. Tags and \\h hard spaces are kept."
        case .addMissingSpaces:
            "Adds the space after a comma between two words, and after a sentence that runs into the next one. Numbers, web addresses and abbreviations are kept."
        case .moveToTopZone:
            "Moves the shorter of two stacked Bottom cues to the Top zone (\\an8) while the Top zone is free."
        }
    }

    public var category: SubtitleQCCategory {
        switch self {
        case .normalizeJapanesePunctuation: .japanesePunctuation
        case .moveToTopZone: .zoneCollision
        default: .punctuationHygiene
        }
    }

    /// Text fixes apply in this order when several are selected for one cue.
    static let textOrder = allCases.filter { $0 != .moveToTopZone }
}

public struct SubtitleQCTextChange: Equatable, Sendable {
    public var before: String
    public var after: String

    public init(before: String, after: String) {
        self.before = before
        self.after = after
    }
}

/// What applying a proposal changes on the cue.
public struct SubtitleQCFixMutation: Equatable, Sendable {
    public var textChange: SubtitleQCTextChange?
    public var moveToTopZone: Bool

    public init(textChange: SubtitleQCTextChange? = nil, moveToTopZone: Bool = false) {
        self.textChange = textChange
        self.moveToTopZone = moveToTopZone
    }
}

/// One previewed fix. Nothing is written until the host applies it.
public struct SubtitleQCFixProposal: Identifiable, Equatable, Sendable {
    /// `<cue UUID>-<kind>`, stable across recomputes.
    public var id: String
    public var cueID: UUID
    public var cueIndex: Int
    public var startMs: Int
    public var kind: SubtitleQCFixKind
    /// Cue text when the proposal was made, for stale checks.
    public var cueText: String
    public var beforeSummary: String
    public var afterSummary: String
    public var mutation: SubtitleQCFixMutation

    public var category: SubtitleQCCategory { kind.category }

    public init(
        cueID: UUID, cueIndex: Int, startMs: Int, kind: SubtitleQCFixKind, cueText: String,
        beforeSummary: String, afterSummary: String, mutation: SubtitleQCFixMutation
    ) {
        self.id = "\(cueID.uuidString)-\(kind.rawValue)"
        self.cueID = cueID
        self.cueIndex = cueIndex
        self.startMs = startMs
        self.kind = kind
        self.cueText = cueText
        self.beforeSummary = beforeSummary
        self.afterSummary = afterSummary
        self.mutation = mutation
    }
}

/// The combined result of every selected proposal for one cue.
public struct SubtitleQCFixResolution: Equatable, Sendable {
    public var cueID: UUID
    public var originalText: String
    public var updatedText: String
    public var moveToTopZone: Bool
    public var kinds: [SubtitleQCFixKind]

    public var changesText: Bool { originalText != updatedText }
}

/// 12-21b batch QC fix proposal output including locked cues cleanly skipped.
public struct SubtitleQCFixProposalBatch: Equatable, Sendable {
    public var proposals: [SubtitleQCFixProposal]
    public var skippedLockedCount: Int

    public init(proposals: [SubtitleQCFixProposal] = [], skippedLockedCount: Int = 0) {
        self.proposals = proposals
        self.skippedLockedCount = skippedLockedCount
    }
}

/// Proposes fixes only for unambiguous mechanical findings: what `SubtitleHygieneEngine` finds, and a same-zone
/// collision a Top flip clears. Never rewrites wording, never touches `{…}` tags beyond closing italics, skips signs,
/// noise, dismissed warnings and text-locked cues, and never runs on extraction, import, edit or export: only the explicit
/// **Review Auto-Fixes…**, **Fix** and **Auto-Fix Hygiene** actions apply a fix.
public enum SubtitleQCFixEngine {
    public static func proposals(
        for cues: [SubtitleQCCueInput],
        globalTimingOffsetMs: Int = 0
    ) -> [SubtitleQCFixProposal] {
        proposalsWithLockReport(for: cues, globalTimingOffsetMs: globalTimingOffsetMs).proposals
    }

    public static func proposalsWithLockReport(
        for cues: [SubtitleQCCueInput],
        globalTimingOffsetMs: Int = 0
    ) -> SubtitleQCFixProposalBatch {
        let collisions = Dictionary(
            SubtitleQCLinter.zoneCollisions(cues: cues, globalTimingOffsetMs: globalTimingOffsetMs).map { ($0.promotedCueID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var proposals: [SubtitleQCFixProposal] = []
        var skippedLockedCount = 0
        for cue in cues where !cue.isNoise && !cue.isTypeset {
            if Task.isCancelled { break }
            let fixes = SubtitleHygieneEngine.findings(for: cue).filter(\.isAutoFixable)
            if !fixes.isEmpty, !cue.locks.canMutateText { skippedLockedCount += 1 }
            for finding in fixes where cue.locks.canMutateText {
                guard let kind = finding.rule.fixKind, let after = finding.suggestedFix else { continue }
                proposals.append(SubtitleQCFixProposal(
                    cueID: cue.id, cueIndex: cue.index, startMs: cue.startMs, kind: kind, cueText: cue.text,
                    beforeSummary: cue.text, afterSummary: after,
                    mutation: SubtitleQCFixMutation(textChange: SubtitleQCTextChange(before: cue.text, after: after))
                ))
            }
            if let collision = collisions[cue.id] {
                proposals.append(SubtitleQCFixProposal(
                    cueID: cue.id, cueIndex: cue.index, startMs: cue.startMs, kind: .moveToTopZone, cueText: cue.text,
                    beforeSummary: "Bottom · stacks on #\(collision.partnerCueIndex) for \(collision.overlapMs) ms",
                    afterSummary: ZoneKind.top.title,
                    mutation: SubtitleQCFixMutation(moveToTopZone: true)
                ))
            }
        }
        let rank = Dictionary(uniqueKeysWithValues: SubtitleQCFixKind.allCases.enumerated().map { ($1, $0) })
        let sorted = proposals.enumerated().sorted { lhs, rhs in
            if lhs.element.cueIndex != rhs.element.cueIndex { return lhs.element.cueIndex < rhs.element.cueIndex }
            if lhs.element.kind != rhs.element.kind { return rank[lhs.element.kind, default: 0] < rank[rhs.element.kind, default: 0] }
            return lhs.offset < rhs.offset
        }.map(\.element)
        return SubtitleQCFixProposalBatch(proposals: sorted, skippedLockedCount: skippedLockedCount)
    }

    /// Folds the selected proposals into one change per cue, in first-seen order. Text fixes re-run on the
    /// original text in a fixed order, so any combination composes cleanly.
    public static func resolve(_ proposals: [SubtitleQCFixProposal]) -> [SubtitleQCFixResolution] {
        var order: [UUID] = []
        var byCue: [UUID: SubtitleQCFixResolution] = [:]
        for proposal in proposals {
            if var existing = byCue[proposal.cueID] {
                guard existing.originalText == proposal.cueText else { continue }
                if !existing.kinds.contains(proposal.kind) { existing.kinds.append(proposal.kind) }
                existing.moveToTopZone = existing.moveToTopZone || proposal.mutation.moveToTopZone
                byCue[proposal.cueID] = existing
            } else {
                order.append(proposal.cueID)
                byCue[proposal.cueID] = SubtitleQCFixResolution(
                    cueID: proposal.cueID, originalText: proposal.cueText, updatedText: proposal.cueText,
                    moveToTopZone: proposal.mutation.moveToTopZone, kinds: [proposal.kind]
                )
            }
        }
        return order.compactMap { id in
            guard var resolution = byCue[id] else { return nil }
            resolution.updatedText = SubtitleQCFixKind.textOrder
                .filter(resolution.kinds.contains)
                .reduce(resolution.originalText) { applying($1, to: $0) }
            return resolution
        }
    }

    /// The text after one fix. `moveToTopZone` leaves text unchanged.
    public static func applying(_ kind: SubtitleQCFixKind, to text: String) -> String {
        guard let rule = SubtitleHygieneRule.allCases.first(where: { $0.fixKind == kind }) else { return text }
        return SubtitleHygieneEngine.applying(rule, to: text)
    }

    // MARK: Transforms

    private static let quoteClosers: Set<Character> = ["\"", "'", "」", "』", ")", "]", "”", "’"]

    /// Converts leaked full-width punctuation on English (Latin-dominant) lines, outside `{…}` tags.
    /// Pure Japanese lines are left as they are.
    public static func normalizingJapanesePunctuation(in text: String) -> String {
        let englishLines = ASSTextLexer.visibleLines(text).map(SubtitleQCLinter.isLatinDominant)
        return ASSTextLexer.mapVisibleCharacters(text) { visible in
            guard visible.line < englishLines.count, englishLines[visible.line] else { return nil }
            switch visible.character {
            case "「", "」": return "\""
            case "『", "』": return "'"
            case "。": return "."
            case "！": return "!"
            case "？": return "?"
            case "、":
                guard let next = visible.next, !next.isWhitespace, !quoteClosers.contains(next) else { return "," }
                return ", "
            case "\u{3000}":
                guard let previous = visible.previous, let next = visible.next,
                      previous != " ", previous != "\u{3000}", next != " " else { return "" }
                return " "
            default:
                return nil
            }
        }
    }

    /// Appends the missing `</i>` closers and a final `{\i0}` for an unclosed inline `{\i1}`, before any
    /// trailing whitespace. Italics already run to the end of the cue, so the render does not change.
    public static func closingItalics(in text: String) -> String {
        var closers = ""
        if SubtitleQCLinter.hasUnclosedInlineASSItalic(in: text) { closers += "{\\i0}" }
        let missing = SubtitleQCLinter.htmlItalicBalance(in: text)
        if missing > 0 { closers += String(repeating: "</i>", count: missing) }
        guard !closers.isEmpty else { return text }
        let body = text.reversed().drop { $0.isWhitespace }
        let trailing = text.suffix(text.count - body.count)
        return String(text.prefix(body.count)) + closers + trailing
    }
}

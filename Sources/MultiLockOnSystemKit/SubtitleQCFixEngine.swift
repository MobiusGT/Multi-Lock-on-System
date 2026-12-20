import Foundation

// MARK: - 12-18 Strictly Manual QC Fix-It Engine

/// A mechanical, wording-preserving fix for a `SubtitleQCLinter` finding.
public enum SubtitleQCFixKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case repairItalics = "repair_italics"
    case normalizeJapanesePunctuation = "normalize_japanese_punctuation"
    case collapseSpaces = "collapse_spaces"
    case moveToTopZone = "move_to_top_zone"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .repairItalics: "Close Italics"
        case .normalizeJapanesePunctuation: "Normalize JP Punctuation"
        case .collapseSpaces: "Collapse Double Spaces"
        case .moveToTopZone: "Flip to Top (\\an8)"
        }
    }

    public var symbol: String {
        switch self {
        case .repairItalics: "italic"
        case .normalizeJapanesePunctuation: "quote.opening"
        case .collapseSpaces: "arrow.left.and.right"
        case .moveToTopZone: "arrow.up.to.line"
        }
    }

    public var help: String {
        switch self {
        case .repairItalics:
            "Adds the missing </i> or {\\i0} at the end of the cue. Italics already run to the end, so nothing looks different."
        case .normalizeJapanesePunctuation:
            "Converts 「」 and 『』 to quotes, 。、！？ to . , ! ? and ideographic spaces to spaces on English lines, outside {…} tags."
        case .collapseSpaces:
            "Collapses repeated spaces in visible text to one. Tags and \\h hard spaces are kept."
        case .moveToTopZone:
            "Moves the shorter of two stacked Bottom cues to the Top zone (\\an8) while the Top zone is free."
        }
    }

    public var category: SubtitleQCCategory {
        switch self {
        case .repairItalics, .collapseSpaces: .punctuationHygiene
        case .normalizeJapanesePunctuation: .japanesePunctuation
        case .moveToTopZone: .zoneCollision
        }
    }

    /// Text fixes apply in this order when several are selected for one cue.
    static let textOrder: [SubtitleQCFixKind] = [.repairItalics, .normalizeJapanesePunctuation, .collapseSpaces]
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

/// Proposes fixes only for unambiguous mechanical findings: leaked Japanese punctuation, a same-zone
/// collision a Top flip clears, unclosed italics and repeated spaces. Never rewrites wording, never
/// touches `{…}` tags beyond closing italics, skips signs, noise and text-locked cues, and never runs on extraction,
/// import, edit or export: only the explicit **Review Auto-Fixes…** action calls it.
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
            var cueHadSkippedLockedFix = false
            for kind in SubtitleQCFixKind.textOrder where isNeeded(kind, in: cue.text) {
                let after = applying(kind, to: cue.text)
                guard after != cue.text else { continue }
                if !cue.locks.canMutateText {
                    cueHadSkippedLockedFix = true
                    continue
                }
                proposals.append(SubtitleQCFixProposal(
                    cueID: cue.id, cueIndex: cue.index, startMs: cue.startMs, kind: kind, cueText: cue.text,
                    beforeSummary: cue.text, afterSummary: after,
                    mutation: SubtitleQCFixMutation(textChange: SubtitleQCTextChange(before: cue.text, after: after))
                ))
            }
            if cueHadSkippedLockedFix {
                skippedLockedCount += 1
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
        switch kind {
        case .repairItalics: closingItalics(in: text)
        case .normalizeJapanesePunctuation: normalizingJapanesePunctuation(in: text)
        case .collapseSpaces: collapsingSpaces(in: text)
        case .moveToTopZone: text
        }
    }

    private static func isNeeded(_ kind: SubtitleQCFixKind, in text: String) -> Bool {
        switch kind {
        case .repairItalics: SubtitleQCLinter.italicRepairNeeded(in: text)
        case .normalizeJapanesePunctuation: !SubtitleQCLinter.leakedJapanesePunctuation(in: text).isEmpty
        case .collapseSpaces: true
        case .moveToTopZone: false
        }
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

    /// Collapses runs of spaces in visible text, including runs split by an override block.
    public static func collapsingSpaces(in text: String) -> String {
        ASSTextLexer.mapVisibleCharacters(text) { visible in
            visible.character == " " && visible.previous == " " ? "" : nil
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

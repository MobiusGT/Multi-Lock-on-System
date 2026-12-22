import Foundation

// MARK: - 12-20a-2 Scoped Per-Show OCR Correction Memory

/// Optional isolation dimensions preventing a fansub-font or OCR-engine glyph fix from bleeding
/// into unrelated releases, visual styles, OCR engines, or languages.
public struct OCRCorrectionScope: Codable, Equatable, Hashable, Sendable {
    public var sourceReleaseTag: String?
    public var visualStyleTag: String?
    public var ocrEngine: String?
    public var languageCode: String?

    public static let unscoped = OCRCorrectionScope()

    public init(
        sourceReleaseTag: String? = nil,
        visualStyleTag: String? = nil,
        ocrEngine: String? = nil,
        languageCode: String? = nil
    ) {
        self.sourceReleaseTag = Self.cleaned(sourceReleaseTag)
        self.visualStyleTag = Self.cleaned(visualStyleTag)
        self.ocrEngine = Self.cleaned(ocrEngine)
        self.languageCode = Self.cleaned(languageCode)
    }

    public var isEmpty: Bool {
        sourceReleaseTag == nil && visualStyleTag == nil && ocrEngine == nil && languageCode == nil
    }

    /// Strict isolation check: every non-nil scope dimension on `self` (the rule) must match
    /// `active` case-insensitively. A missing dimension on `active` never matches a scoped rule.
    public func matches(active: OCRCorrectionScope) -> Bool {
        if let expected = sourceReleaseTag {
            guard let actual = active.sourceReleaseTag,
                  expected.caseInsensitiveCompare(actual) == .orderedSame else { return false }
        }
        if let expected = visualStyleTag {
            guard let actual = active.visualStyleTag,
                  expected.caseInsensitiveCompare(actual) == .orderedSame else { return false }
        }
        if let expected = ocrEngine {
            guard let actual = active.ocrEngine,
                  expected.caseInsensitiveCompare(actual) == .orderedSame else { return false }
        }
        if let expected = languageCode {
            guard let actual = active.languageCode,
                  expected.caseInsensitiveCompare(actual) == .orderedSame else { return false }
        }
        return true
    }

    /// Human-readable summary badge, e.g. `BD-Fansub · vision · eng` or `All Scopes`.
    public var summaryLabel: String {
        let parts = [sourceReleaseTag, visualStyleTag, ocrEngine, languageCode].compactMap { $0 }
        return parts.isEmpty ? "All Scopes" : parts.joined(separator: " · ")
    }

    private static func cleaned(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Classification of an OCR correction pattern.
public enum OCRCorrectionKind: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case singleWord
    case glyphConfusion
    case repeatedPhrase

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .singleWord: "Single Word"
        case .glyphConfusion: "Glyph Confusion"
        case .repeatedPhrase: "Repeated Phrase"
        }
    }

    /// Whole-word matching applies to `.singleWord`; `.glyphConfusion` and `.repeatedPhrase`
    /// match exact visible runs via `ASSTagSafeReplaceEngine` while preserving all `{…}` tags.
    public var findReplaceOptions: FindReplaceOptions {
        switch self {
        case .singleWord:
            FindReplaceOptions(caseSensitive: true, wholeWord: true, useRegex: false, preserveASSTags: true)
        case .glyphConfusion, .repeatedPhrase:
            FindReplaceOptions(caseSensitive: true, wholeWord: false, useRegex: false, preserveASSTags: true)
        }
    }
}

/// One scoped OCR correction rule persisted per `ShowPreset`.
/// Learned and manual rules are never applied on their own: users preview Before → After and opt in per batch
/// (`⌘Z`). 17e: only a rule saved with **Also save to Season OCR Memory** also corrects newly read cues.
public struct OCRCorrectionRule: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var pattern: String
    public var replacement: String
    public var kind: OCRCorrectionKind
    public var scope: OCRCorrectionScope
    public var observationCount: Int
    public var isEnabled: Bool
    public var isUserConfirmed: Bool
    public var createdAtMs: Int64
    /// 17e: corrects cues as Stage 2 reads them. Set only by an explicit choice in Find & Replace.
    public var appliesAutomatically: Bool

    public init(
        id: UUID = UUID(),
        pattern: String,
        replacement: String,
        kind: OCRCorrectionKind = .singleWord,
        scope: OCRCorrectionScope = .unscoped,
        observationCount: Int = 1,
        isEnabled: Bool = true,
        isUserConfirmed: Bool = false,
        createdAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        appliesAutomatically: Bool = false
    ) {
        self.appliesAutomatically = appliesAutomatically
        self.id = id
        self.pattern = pattern
        self.replacement = replacement
        self.kind = kind
        self.scope = scope
        self.observationCount = max(1, observationCount)
        self.isEnabled = isEnabled
        self.isUserConfirmed = isUserConfirmed
        self.createdAtMs = createdAtMs
    }

    private enum CodingKeys: String, CodingKey {
        case id, pattern, replacement, kind, scope, observationCount, isEnabled, isUserConfirmed, createdAtMs
        case appliesAutomatically
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            pattern: try c.decodeIfPresent(String.self, forKey: .pattern) ?? "",
            replacement: try c.decodeIfPresent(String.self, forKey: .replacement) ?? "",
            kind: OCRCorrectionKind(rawValue: rawKind) ?? .singleWord,
            scope: try c.decodeIfPresent(OCRCorrectionScope.self, forKey: .scope) ?? .unscoped,
            observationCount: try c.decodeIfPresent(Int.self, forKey: .observationCount) ?? 1,
            isEnabled: try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true,
            isUserConfirmed: try c.decodeIfPresent(Bool.self, forKey: .isUserConfirmed) ?? false,
            createdAtMs: try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? 0,
            appliesAutomatically: try c.decodeIfPresent(Bool.self, forKey: .appliesAutomatically) ?? false
        )
    }
}

/// Internal learner counter tracking repeated manual OCR edits until they cross the proposal threshold.
public struct OCRCorrectionObservation: Codable, Equatable, Hashable, Sendable {
    public var pattern: String
    public var replacement: String
    public var kind: OCRCorrectionKind
    public var scope: OCRCorrectionScope
    public var count: Int
    public var lastSeenAtMs: Int64

    public init(
        pattern: String,
        replacement: String,
        kind: OCRCorrectionKind,
        scope: OCRCorrectionScope,
        count: Int = 1,
        lastSeenAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) {
        self.pattern = pattern
        self.replacement = replacement
        self.kind = kind
        self.scope = scope
        self.count = max(1, count)
        self.lastSeenAtMs = lastSeenAtMs
    }
}

/// Per-ShowPreset scoped OCR Correction Memory persisted in SwiftData, `.zgmfx`, and `ShowPresetBundle`.
/// Never invalidates Stage 1–3.5 extraction caches or `MasteringFingerprint`.
public struct OCRCorrectionMemory: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var rules: [OCRCorrectionRule]
    public var observations: [OCRCorrectionObservation]

    public static let empty = OCRCorrectionMemory()

    public var isEmpty: Bool { rules.isEmpty && observations.isEmpty }

    public init(
        schemaVersion: Int = OCRCorrectionMemory.currentSchemaVersion,
        rules: [OCRCorrectionRule] = [],
        observations: [OCRCorrectionObservation] = []
    ) {
        self.schemaVersion = schemaVersion
        self.rules = rules
        self.observations = observations
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, rules, observations
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        rules = try c.decodeIfPresent([OCRCorrectionRule].self, forKey: .rules) ?? []
        observations = try c.decodeIfPresent([OCRCorrectionObservation].self, forKey: .observations) ?? []
    }

    /// Merges incoming Season Carryover rules without losing local rules or observations.
    public func mergingCarryover(from incoming: OCRCorrectionMemory) -> OCRCorrectionMemory {
        var merged = self
        for rule in incoming.rules {
            let duplicate = merged.rules.contains { existing in
                existing.id == rule.id || (
                    existing.pattern == rule.pattern
                        && existing.replacement == rule.replacement
                        && existing.kind == rule.kind
                        && existing.scope == rule.scope
                )
            }
            if !duplicate {
                merged.rules.append(rule)
            }
        }
        return merged
    }
}

/// One opt-in Before → After OCR fix previewed via `ASSTagSafeReplaceEngine`.
public struct OCRCorrectionProposal: Equatable, Identifiable, Sendable {
    public var id: UUID { cueID }
    public var cueID: UUID
    public var cueIndex: Int
    public var startMs: Int
    public var beforeText: String
    public var afterText: String
    public var appliedRuleIDs: [UUID]
    public var replacementCount: Int
    public var skippedTagCount: Int

    public init(
        cueID: UUID,
        cueIndex: Int,
        startMs: Int,
        beforeText: String,
        afterText: String,
        appliedRuleIDs: [UUID],
        replacementCount: Int,
        skippedTagCount: Int
    ) {
        self.cueID = cueID
        self.cueIndex = cueIndex
        self.startMs = startMs
        self.beforeText = beforeText
        self.afterText = afterText
        self.appliedRuleIDs = appliedRuleIDs
        self.replacementCount = replacementCount
        self.skippedTagCount = skippedTagCount
    }
}

// MARK: - Learner & Tag-Safe Planner

public enum OCRCorrectionMemoryEngine: Sendable {
    /// Minimum repeated manual edits before proposing a candidate rule.
    public static let observationThreshold = 2
    public static let maxLearnedPatternLength = 120

    private static let glyphConfusionPairs: Set<String> = [
        "l->I", "I->l", "1->l", "1->I", "0->O", "O->0",
        "rn->m", "m->rn", "cl->d", "vv->w", "ii->u", "|->I", "|->l",
    ]

    /// Extracts the minimal visible changed span between two manual OCR edit states, ignoring `{…}` tags.
    public static func extractEditPair(
        before: String,
        after: String
    ) -> (pattern: String, replacement: String, kind: OCRCorrectionKind)? {
        let visibleBefore = ASSTextLexer.visibleLines(before).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleAfter = ASSTextLexer.visibleLines(after).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !visibleBefore.isEmpty, !visibleAfter.isEmpty, visibleBefore != visibleAfter else {
            return nil
        }

        // Tokenize on whitespace so edits stay anchored to whole words / phrases.
        let beforeTokens = visibleBefore.split(whereSeparator: \.isWhitespace).map(String.init)
        let afterTokens = visibleAfter.split(whereSeparator: \.isWhitespace).map(String.init)

        var prefix = 0
        while prefix < beforeTokens.count, prefix < afterTokens.count, beforeTokens[prefix] == afterTokens[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < (beforeTokens.count - prefix),
              suffix < (afterTokens.count - prefix),
              beforeTokens[beforeTokens.count - 1 - suffix] == afterTokens[afterTokens.count - 1 - suffix]
        {
            suffix += 1
        }

        let changedBefore = beforeTokens[prefix..<(beforeTokens.count - suffix)]
        let changedAfter = afterTokens[prefix..<(afterTokens.count - suffix)]
        guard !changedBefore.isEmpty, !changedAfter.isEmpty else { return nil }

        let pattern = changedBefore.joined(separator: " ")
        let replacement = changedAfter.joined(separator: " ")
        guard pattern != replacement,
              pattern.count <= maxLearnedPatternLength,
              replacement.count <= maxLearnedPatternLength
        else { return nil }

        if changedBefore.count == 1 && changedAfter.count == 1 {
            let kind: OCRCorrectionKind = isGlyphConfusion(pattern, replacement) ? .glyphConfusion : .singleWord
            return (pattern, replacement, kind)
        }
        return (pattern, replacement, .repeatedPhrase)
    }

    /// Observes a manual edit and proposes a candidate `OCRCorrectionRule` once the same scoped edit
    /// reaches `observationCount >= 2`. Never mutates cues automatically.
    @discardableResult
    public static func observeManualEdit(
        before: String,
        after: String,
        scope: OCRCorrectionScope = .unscoped,
        into memory: inout OCRCorrectionMemory,
        nowMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) -> OCRCorrectionRule? {
        guard let extracted = extractEditPair(before: before, after: after) else { return nil }

        // If a matching rule already exists, bump its observation count without duplicating it.
        if let ruleIdx = memory.rules.firstIndex(where: {
            $0.pattern == extracted.pattern
                && $0.replacement == extracted.replacement
                && $0.scope == scope
        }) {
            memory.rules[ruleIdx].observationCount += 1
            return memory.rules[ruleIdx]
        }

        if let obsIdx = memory.observations.firstIndex(where: {
            $0.pattern == extracted.pattern
                && $0.replacement == extracted.replacement
                && $0.scope == scope
        }) {
            memory.observations[obsIdx].count += 1
            memory.observations[obsIdx].lastSeenAtMs = nowMs
            let count = memory.observations[obsIdx].count
            if count >= observationThreshold {
                let candidate = OCRCorrectionRule(
                    pattern: extracted.pattern,
                    replacement: extracted.replacement,
                    kind: extracted.kind,
                    scope: scope,
                    observationCount: count,
                    isEnabled: true,
                    isUserConfirmed: false,
                    createdAtMs: nowMs
                )
                memory.rules.append(candidate)
                memory.observations.remove(at: obsIdx)
                return candidate
            }
            return nil
        }

        memory.observations.append(
            OCRCorrectionObservation(
                pattern: extracted.pattern,
                replacement: extracted.replacement,
                kind: extracted.kind,
                scope: scope,
                count: 1,
                lastSeenAtMs: nowMs
            )
        )
        return nil
    }

    /// Returns enabled rules whose scope matches `activeScope`, ordered deterministically
    /// (phrases first, then single words, then glyph confusions; longer patterns first).
    public static func matchingRules(
        in memory: OCRCorrectionMemory,
        activeScope: OCRCorrectionScope,
        includeUnconfirmed: Bool = true
    ) -> [OCRCorrectionRule] {
        memory.rules
            .filter { rule in
                guard rule.isEnabled, !rule.pattern.isEmpty, rule.pattern != rule.replacement else { return false }
                if !includeUnconfirmed && !rule.isUserConfirmed { return false }
                return rule.scope.matches(active: activeScope)
            }
            .sorted { lhs, rhs in
                let rankL = kindOrder(lhs.kind)
                let rankR = kindOrder(rhs.kind)
                if rankL != rankR { return rankL < rankR }
                if lhs.pattern.count != rhs.pattern.count { return lhs.pattern.count > rhs.pattern.count }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    /// Tag-safe preview applying all matching rules in `memory` for `activeScope`.
    /// Uses `ASSTagSafeReplaceEngine` so `{…}` override blocks and `\N`/`\h`/`\{`/`\}` escapes stay untouched.
    public static func preview(
        items: [FindReplaceItem],
        memory: OCRCorrectionMemory,
        activeScope: OCRCorrectionScope,
        includeUnconfirmed: Bool = true
    ) -> [OCRCorrectionProposal] {
        let rules = matchingRules(in: memory, activeScope: activeScope, includeUnconfirmed: includeUnconfirmed)
        return preview(items: items, rules: rules)
    }

    /// Tag-safe preview applying an explicit list of rules (assumed already scope-filtered).
    public static func preview(
        items: [FindReplaceItem],
        rules: [OCRCorrectionRule]
    ) -> [OCRCorrectionProposal] {
        let usable = rules.filter { $0.isEnabled && !$0.pattern.isEmpty && $0.pattern != $0.replacement }
        guard !usable.isEmpty else { return [] }

        var proposals: [OCRCorrectionProposal] = []
        for item in items {
            if Task.isCancelled { break }
            var current = item.text
            var appliedRuleIDs: [UUID] = []
            var totalReplacements = 0
            var totalSkippedTags = 0

            for rule in usable {
                guard let outcome = try? ASSTagSafeReplaceEngine.replace(
                    in: current,
                    query: rule.pattern,
                    replacement: rule.replacement,
                    options: rule.kind.findReplaceOptions
                ) else { continue }
                totalSkippedTags += outcome.skippedTagMatches
                if outcome.replacements > 0 && outcome.text != current {
                    current = outcome.text
                    totalReplacements += outcome.replacements
                    appliedRuleIDs.append(rule.id)
                }
            }

            if current != item.text, !appliedRuleIDs.isEmpty {
                proposals.append(
                    OCRCorrectionProposal(
                        cueID: item.id,
                        cueIndex: item.cueIndex,
                        startMs: item.startMs,
                        beforeText: item.text,
                        afterText: current,
                        appliedRuleIDs: appliedRuleIDs,
                        replacementCount: totalReplacements,
                        skippedTagCount: totalSkippedTags
                    )
                )
            }
        }
        return proposals
    }

    // MARK: 17e Rules saved from Find & Replace

    /// Whether a replacement can become a rule: one visible line of a sensible length, without tags.
    public static func canSaveRule(pattern: String, replacement: String) -> Bool {
        let pattern = pattern.trimmingCharacters(in: .whitespaces)
        return !pattern.isEmpty && pattern != replacement
            && [pattern, replacement].allSatisfy { text in
                text.count <= maxLearnedPatternLength && !text.contains { $0.isNewline || "{}\\".contains($0) }
            }
    }

    /// Saves what a Find & Replace changed as rules for the whole season. The spelling that was really found
    /// becomes the pattern. A pattern that already has a rule updates it, so saving twice adds nothing.
    /// Returns how many rules now cover the replacement. A rule that would also change text that is already right,
    /// such as `Yohk` → `Yohko` inside words, is left out.
    @discardableResult
    public static func saveReplacements(
        in proposals: [FindReplaceMatchProposal], wholeWord: Bool, to memory: inout OCRCorrectionMemory
    ) -> Int {
        var found: [String: (replacement: String, isWholeWord: Bool)] = [:]
        var order: [String] = []
        for piece in proposals.flatMap(\.pieces) where piece.isMatch && canSaveRule(pattern: piece.before, replacement: piece.after) {
            if let known = found[piece.before] {
                found[piece.before] = (known.replacement, known.isWholeWord && piece.isWholeWord)
            } else {
                order.append(piece.before)
                found[piece.before] = (piece.after, piece.isWholeWord)
            }
        }
        var saved = 0
        for pattern in order {
            guard let (replacement, isWholeWord) = found[pattern] else { continue }
            let kind: OCRCorrectionKind = wholeWord || isWholeWord
                ? .singleWord
                : pattern.contains(where: \.isWhitespace) ? .repeatedPhrase : .glyphConfusion
            guard corrected(replacement, rules: [OCRCorrectionRule(pattern: pattern, replacement: replacement, kind: kind)]) == replacement else {
                continue
            }
            saved += 1
            // An opposite rule would undo this one again.
            memory.rules.removeAll { $0.scope.isEmpty && $0.pattern == replacement && $0.replacement == pattern }
            memory.observations.removeAll { $0.pattern == pattern && $0.replacement == replacement }
            var rule = memory.rules.first { $0.scope.isEmpty && $0.pattern == pattern }
                ?? OCRCorrectionRule(pattern: pattern, replacement: replacement)
            rule.replacement = replacement
            rule.kind = kind
            rule.isEnabled = true
            rule.isUserConfirmed = true
            rule.appliesAutomatically = true
            if let index = memory.rules.firstIndex(where: { $0.id == rule.id }) {
                memory.rules[index] = rule
                memory.rules.removeAll { $0.id != rule.id && $0.scope.isEmpty && $0.pattern == pattern }
            } else {
                memory.rules.append(rule)
            }
        }
        return saved
    }

    /// The rules that correct new cues, in the order they run.
    public static func automaticRules(in memory: OCRCorrectionMemory, activeScope: OCRCorrectionScope) -> [OCRCorrectionRule] {
        matchingRules(in: memory, activeScope: activeScope, includeUnconfirmed: false).filter(\.appliesAutomatically)
    }

    /// `text` with every rule applied outside ASS tags.
    public static func corrected(_ text: String, rules: [OCRCorrectionRule]) -> String {
        rules.reduce(text) { current, rule in
            (try? ASSTagSafeReplaceEngine.replace(
                in: current, query: rule.pattern, replacement: rule.replacement, options: rule.kind.findReplaceOptions
            ))?.text ?? current
        }
    }

    private static func kindOrder(_ kind: OCRCorrectionKind) -> Int {
        switch kind {
        case .repeatedPhrase: 0
        case .singleWord: 1
        case .glyphConfusion: 2
        }
    }

    private static func isGlyphConfusion(_ before: String, _ after: String) -> Bool {
        let a = Array(before)
        let b = Array(after)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < (a.count - prefix), suffix < (b.count - prefix),
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix]
        {
            suffix += 1
        }
        let subA = String(a[prefix..<(a.count - suffix)])
        let subB = String(b[prefix..<(b.count - suffix)])
        return glyphConfusionPairs.contains("\(subA)->\(subB)")
    }
}

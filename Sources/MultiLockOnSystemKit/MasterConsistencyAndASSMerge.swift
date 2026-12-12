import Foundation

// MARK: - Honorifics Policy (S-039)

/// Series-level honorifics convention persisted on `ShowPreset` and enforced by `MasterConsistencyLinter`.
public enum HonorificsPolicy: String, CaseIterable, Identifiable, Codable, Sendable {
    case flagMismatches = "flag_mismatches"
    case keep = "keep"
    case drop = "drop"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .flagMismatches: "Flag Mismatches Only"
        case .keep: "Keep Honorifics (-san, -kun…)"
        case .drop: "Drop Honorifics (Localized)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .flagMismatches: "Flag Mismatches"
        case .keep: "Keep Honorifics"
        case .drop: "Drop Honorifics"
        }
    }
}

// MARK: - Mixed-Track Honorifics & Glossary Consistency Linter

public enum ConsistencyIssueKind: String, CaseIterable, Codable, Sendable {
    case mixedHonorific = "mixed_honorific"
    case honorificPolicyViolation = "honorific_policy"
    case localizedKinshipMismatch = "kinship_mismatch"
    case glossaryVariantDrift = "glossary_drift"

    public var title: String {
        switch self {
        case .mixedHonorific: "Mixed Honorific"
        case .honorificPolicyViolation: "Honorifics Policy"
        case .localizedKinshipMismatch: "Kinship Term"
        case .glossaryVariantDrift: "Glossary Drift"
        }
    }

    public var symbol: String {
        switch self {
        case .mixedHonorific: "person.2.wave.2"
        case .honorificPolicyViolation: "checklist.unchecked"
        case .localizedKinshipMismatch: "text.badge.exclamationmark"
        case .glossaryVariantDrift: "character.book.closed"
        }
    }
}

/// Lightweight input line scanned by `MasterConsistencyLinter` (usable from both `SubCompareRow` and `SubtitleCue`).
public struct MasterConsistencyLine: Equatable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var text: String
    /// Optional sibling track candidate lines for the same row (helps spot cross-track glossary drift).
    public var candidateTexts: [String]

    public init(
        id: UUID,
        index: Int,
        startMs: Int,
        text: String,
        candidateTexts: [String] = []
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.text = text
        self.candidateTexts = candidateTexts
    }
}

/// Actionable consistency warning produced by `MasterConsistencyLinter` with optional 1-click canonical fix.
public struct MasterConsistencyIssue: Identifiable, Equatable, Sendable {
    public var id: String
    public var rowID: UUID
    public var rowIndex: Int
    public var startMs: Int
    public var kind: ConsistencyIssueKind
    public var title: String
    public var detail: String
    public var offendingSnippet: String
    public var canonicalLabel: String
    public var suggestedLineText: String?

    public init(
        id: String,
        rowID: UUID,
        rowIndex: Int,
        startMs: Int,
        kind: ConsistencyIssueKind,
        title: String,
        detail: String,
        offendingSnippet: String,
        canonicalLabel: String,
        suggestedLineText: String? = nil
    ) {
        self.id = id
        self.rowID = rowID
        self.rowIndex = rowIndex
        self.startMs = startMs
        self.kind = kind
        self.title = title
        self.detail = detail
        self.offendingSnippet = offendingSnippet
        self.canonicalLabel = canonicalLabel
        self.suggestedLineText = suggestedLineText
    }
}

/// Fast, deterministic linter scanning Master Track or Extraction Job subtitles for:
/// 1. Mixed honorific usage across the same character stem (`Tanaka-san` vs `Tanaka` or `-san` vs `-kun`),
/// 2. Japanese vs. localized kinship drift (`Onii-chan`/`Onee-chan` vs `Big Brother`/`Big Sister`),
/// 3. Violations of the preset's `HonorificsPolicy` (`.keep` / `.drop` / `.flagMismatches`),
/// 4. Show Glossary canonical spelling drift against aliases or close cross-track variants.
public enum MasterConsistencyLinter: Sendable {
    private static let honorificPattern = #"\b([A-Z][a-z]{2,})[\-\s](san|kun|chan|sama|sensei|senpai|dono|tan|shi)\b"#
    private static let jpMaleKinshipTerms = ["Onii-chan", "Onii-san", "Oniichan", "Oniisan", "Nii-chan", "Nii-san", "Aniki"]
    private static let jpFemaleKinshipTerms = ["Onee-chan", "Onee-san", "Oneechan", "Oneesan", "Nee-chan", "Nee-san", "Aneki"]

    public static func lint(
        lines: [MasterConsistencyLine],
        glossary: [ShowGlossaryEntry],
        policy: HonorificsPolicy = .flagMismatches
    ) -> [MasterConsistencyIssue] {
        guard !lines.isEmpty else { return [] }
        var issues: [MasterConsistencyIssue] = []

        issues.append(contentsOf: checkStemHonorifics(lines: lines, policy: policy))
        issues.append(contentsOf: checkKinshipConsistency(lines: lines, policy: policy))
        issues.append(contentsOf: checkGlossaryDrift(lines: lines, glossary: glossary))

        // Deduplicate by (rowID, offendingSnippet, canonicalLabel) and sort chronologically
        var seen: Set<String> = []
        let deduped = issues.filter { issue in
            let key = "\(issue.rowID.uuidString)|\(issue.offendingSnippet.lowercased())|\(issue.canonicalLabel.lowercased())"
            return seen.insert(key).inserted
        }
        return deduped.sorted { lhs, rhs in
            if lhs.rowIndex != rhs.rowIndex { return lhs.rowIndex < rhs.rowIndex }
            return lhs.id < rhs.id
        }.enumerated().map { index, issue in
            var unique = issue
            unique.id += "-\(index)"
            return unique
        }
    }

    // MARK: - 1. Stem Honorifics

    private struct StemOccurrence {
        let line: MasterConsistencyLine
        let fullMatch: String
        let stem: String
        let suffix: String? // nil means bare stem occurrence
    }

    private static func checkStemHonorifics(
        lines: [MasterConsistencyLine],
        policy: HonorificsPolicy
    ) -> [MasterConsistencyIssue] {
        guard let regex = try? NSRegularExpression(pattern: honorificPattern, options: []) else {
            return []
        }

        // Pass 1: Find every honorific-attached stem across the episode
        var honorificByStem: [String: [StemOccurrence]] = [:]
        var canonicalStemCasing: [String: String] = [:]

        for line in lines {
            let ns = line.text as NSString
            let matches = regex.matches(in: line.text, options: [], range: NSRange(location: 0, length: ns.length))
            for m in matches where m.numberOfRanges >= 3 {
                let full = ns.substring(with: m.range(at: 0))
                let stem = ns.substring(with: m.range(at: 1))
                let suffix = ns.substring(with: m.range(at: 2)).lowercased()
                let key = stem.lowercased()
                // Ignore Japanese kinship stems handled separately below
                if ["onii", "onee", "nii", "nee"].contains(key) { continue }
                canonicalStemCasing[key] = canonicalStemCasing[key] ?? stem
                honorificByStem[key, default: []].append(
                    StemOccurrence(line: line, fullMatch: full, stem: stem, suffix: suffix)
                )
            }
        }

        guard !honorificByStem.isEmpty else { return [] }

        var results: [MasterConsistencyIssue] = []

        for (stemKey, honOccurrences) in honorificByStem.sorted(by: { $0.key < $1.key }) {
            let stemTitle = canonicalStemCasing[stemKey] ?? stemKey.capitalized

            // Find bare occurrences of this same character stem (not followed by hyphen/space + honorific)
            let barePattern = "\\b" + NSRegularExpression.escapedPattern(for: stemTitle) + "\\b(?![\\-\\s](?:san|kun|chan|sama|sensei|senpai|dono|tan|shi)\\b)"
            let bareRegex = try? NSRegularExpression(pattern: barePattern, options: [])
            var bareOccurrences: [StemOccurrence] = []
            if let bareRegex {
                for line in lines {
                    let ns = line.text as NSString
                    let matches = bareRegex.matches(in: line.text, options: [], range: NSRange(location: 0, length: ns.length))
                    for m in matches {
                        let matched = ns.substring(with: m.range)
                        bareOccurrences.append(
                            StemOccurrence(line: line, fullMatch: matched, stem: stemTitle, suffix: nil)
                        )
                    }
                }
            }

            // Dominant honorific form for this stem (e.g. "Tanaka-san")
            var suffixCounts: [String: Int] = [:]
            for occ in honOccurrences {
                if let s = occ.suffix { suffixCounts[s, default: 0] += 1 }
            }
            let dominantSuffix = suffixCounts.sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }.first?.key ?? "san"
            let dominantHonorificForm = "\(stemTitle)-\(dominantSuffix)"

            switch policy {
            case .drop:
                for occ in honOccurrences {
                    let fixed = replaceWholeMatch(in: occ.line.text, target: occ.fullMatch, with: occ.stem)
                    results.append(
                        MasterConsistencyIssue(
                            id: "hon-drop-\(occ.line.id.uuidString)-\(occ.fullMatch)",
                            rowID: occ.line.id,
                            rowIndex: occ.line.index,
                            startMs: occ.line.startMs,
                            kind: .honorificPolicyViolation,
                            title: "Drop honorific on \(occ.fullMatch)",
                            detail: "Preset policy is 'Drop Honorifics'. Replace '\(occ.fullMatch)' with '\(occ.stem)'.",
                            offendingSnippet: occ.fullMatch,
                            canonicalLabel: occ.stem,
                            suggestedLineText: fixed == occ.line.text ? nil : fixed
                        )
                    )
                }

            case .keep:
                for occ in bareOccurrences {
                    let fixed = replaceWholeWord(in: occ.line.text, word: occ.fullMatch, with: dominantHonorificForm)
                    results.append(
                        MasterConsistencyIssue(
                            id: "hon-keep-\(occ.line.id.uuidString)-\(occ.stem)",
                            rowID: occ.line.id,
                            rowIndex: occ.line.index,
                            startMs: occ.line.startMs,
                            kind: .honorificPolicyViolation,
                            title: "Missing honorific on \(occ.stem)",
                            detail: "Preset policy is 'Keep Honorifics', and '\(dominantHonorificForm)' is used elsewhere.",
                            offendingSnippet: occ.fullMatch,
                            canonicalLabel: dominantHonorificForm,
                            suggestedLineText: fixed == occ.line.text ? nil : fixed
                        )
                    )
                }

            case .flagMismatches:
                // Flag bare vs honorific mix on the same character stem (flag the minority form)
                if !bareOccurrences.isEmpty {
                    let honorificIsDominant = honOccurrences.count >= bareOccurrences.count
                    if honorificIsDominant {
                        for occ in bareOccurrences {
                            let fixed = replaceWholeWord(in: occ.line.text, word: occ.fullMatch, with: dominantHonorificForm)
                            results.append(
                                MasterConsistencyIssue(
                                    id: "hon-mix-bare-\(occ.line.id.uuidString)-\(occ.stem)",
                                    rowID: occ.line.id,
                                    rowIndex: occ.line.index,
                                    startMs: occ.line.startMs,
                                    kind: .mixedHonorific,
                                    title: "Mixed honorific: '\(occ.stem)' vs '\(dominantHonorificForm)'",
                                    detail: "'\(dominantHonorificForm)' appears \(honOccurrences.count)× while bare '\(occ.stem)' appears \(bareOccurrences.count)×.",
                                    offendingSnippet: occ.fullMatch,
                                    canonicalLabel: dominantHonorificForm,
                                    suggestedLineText: fixed == occ.line.text ? nil : fixed
                                )
                            )
                        }
                    } else {
                        for occ in honOccurrences {
                            let fixed = replaceWholeMatch(in: occ.line.text, target: occ.fullMatch, with: occ.stem)
                            results.append(
                                MasterConsistencyIssue(
                                    id: "hon-mix-hon-\(occ.line.id.uuidString)-\(occ.fullMatch)",
                                    rowID: occ.line.id,
                                    rowIndex: occ.line.index,
                                    startMs: occ.line.startMs,
                                    kind: .mixedHonorific,
                                    title: "Mixed honorific: '\(occ.fullMatch)' vs '\(occ.stem)'",
                                    detail: "Bare '\(occ.stem)' appears \(bareOccurrences.count)× while '\(occ.fullMatch)' appears \(honOccurrences.count)×.",
                                    offendingSnippet: occ.fullMatch,
                                    canonicalLabel: occ.stem,
                                    suggestedLineText: fixed == occ.line.text ? nil : fixed
                                )
                            )
                        }
                    }
                } else if suffixCounts.count > 1 {
                    // Mixed honorific suffixes for the same stem (e.g. Tanaka-san vs Tanaka-kun)
                    for occ in honOccurrences where occ.suffix != dominantSuffix {
                        let fixed = replaceWholeMatch(in: occ.line.text, target: occ.fullMatch, with: dominantHonorificForm)
                        results.append(
                            MasterConsistencyIssue(
                                id: "hon-mix-sfx-\(occ.line.id.uuidString)-\(occ.fullMatch)",
                                rowID: occ.line.id,
                                rowIndex: occ.line.index,
                                startMs: occ.line.startMs,
                                kind: .mixedHonorific,
                                title: "Mixed suffix: '\(occ.fullMatch)' vs '\(dominantHonorificForm)'",
                                detail: "'\(dominantHonorificForm)' is used \(suffixCounts[dominantSuffix] ?? 1)× elsewhere.",
                                offendingSnippet: occ.fullMatch,
                                canonicalLabel: dominantHonorificForm,
                                suggestedLineText: fixed == occ.line.text ? nil : fixed
                            )
                        )
                    }
                }
            }
        }

        return results
    }

    // MARK: - 2. Kinship Terms (Onii-chan / Big Brother, Onee-chan / Big Sister)

    private static func checkKinshipConsistency(
        lines: [MasterConsistencyLine],
        policy: HonorificsPolicy
    ) -> [MasterConsistencyIssue] {
        var issues: [MasterConsistencyIssue] = []
        issues.append(contentsOf: checkKinshipPair(
            lines: lines,
            jpForms: jpMaleKinshipTerms,
            enForm: "Big Brother",
            defaultJP: "Onii-chan",
            pairKey: "brother",
            policy: policy
        ))
        issues.append(contentsOf: checkKinshipPair(
            lines: lines,
            jpForms: jpFemaleKinshipTerms,
            enForm: "Big Sister",
            defaultJP: "Onee-chan",
            pairKey: "sister",
            policy: policy
        ))
        return issues
    }

    private static func checkKinshipPair(
        lines: [MasterConsistencyLine],
        jpForms: [String],
        enForm: String,
        defaultJP: String,
        pairKey: String,
        policy: HonorificsPolicy
    ) -> [MasterConsistencyIssue] {
        let jpPattern = "\\b(?:" + jpForms.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")\\b"
        let enPattern = "\\b" + NSRegularExpression.escapedPattern(for: enForm) + "\\b"
        guard let jpRegex = try? NSRegularExpression(pattern: jpPattern, options: [.caseInsensitive]),
              let enRegex = try? NSRegularExpression(pattern: enPattern, options: [.caseInsensitive])
        else { return [] }

        var jpHits: [(line: MasterConsistencyLine, matched: String)] = []
        var enHits: [(line: MasterConsistencyLine, matched: String)] = []
        var jpFormCounts: [String: Int] = [:]

        for line in lines {
            let ns = line.text as NSString
            let range = NSRange(location: 0, length: ns.length)
            for m in jpRegex.matches(in: line.text, options: [], range: range) {
                let s = ns.substring(with: m.range)
                jpHits.append((line, s))
                jpFormCounts[s, default: 0] += 1
            }
            for m in enRegex.matches(in: line.text, options: [], range: range) {
                enHits.append((line, ns.substring(with: m.range)))
            }
        }

        let dominantJP = jpFormCounts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.first?.key ?? defaultJP

        var out: [MasterConsistencyIssue] = []

        switch policy {
        case .drop:
            for hit in jpHits {
                let fixed = replaceWholeMatch(in: hit.line.text, target: hit.matched, with: enForm)
                out.append(
                    MasterConsistencyIssue(
                        id: "kin-drop-\(pairKey)-\(hit.line.id.uuidString)",
                        rowID: hit.line.id,
                        rowIndex: hit.line.index,
                        startMs: hit.line.startMs,
                        kind: .localizedKinshipMismatch,
                        title: "Localize '\(hit.matched)' → '\(enForm)'",
                        detail: "Preset policy is 'Drop Honorifics'.",
                        offendingSnippet: hit.matched,
                        canonicalLabel: enForm,
                        suggestedLineText: fixed == hit.line.text ? nil : fixed
                    )
                )
            }
        case .keep:
            if !jpHits.isEmpty {
                for hit in enHits {
                    let fixed = replaceWholeMatch(in: hit.line.text, target: hit.matched, with: dominantJP)
                    out.append(
                        MasterConsistencyIssue(
                            id: "kin-keep-\(pairKey)-\(hit.line.id.uuidString)",
                            rowID: hit.line.id,
                            rowIndex: hit.line.index,
                            startMs: hit.line.startMs,
                            kind: .localizedKinshipMismatch,
                            title: "Use '\(dominantJP)' instead of '\(hit.matched)'",
                            detail: "Preset policy is 'Keep Honorifics' and '\(dominantJP)' appears elsewhere.",
                            offendingSnippet: hit.matched,
                            canonicalLabel: dominantJP,
                            suggestedLineText: fixed == hit.line.text ? nil : fixed
                        )
                    )
                }
            }
        case .flagMismatches:
            guard !jpHits.isEmpty && !enHits.isEmpty else { return [] }
            if jpHits.count >= enHits.count {
                for hit in enHits {
                    let fixed = replaceWholeMatch(in: hit.line.text, target: hit.matched, with: dominantJP)
                    out.append(
                        MasterConsistencyIssue(
                            id: "kin-mix-en-\(pairKey)-\(hit.line.id.uuidString)",
                            rowID: hit.line.id,
                            rowIndex: hit.line.index,
                            startMs: hit.line.startMs,
                            kind: .localizedKinshipMismatch,
                            title: "Mixed kinship: '\(hit.matched)' vs '\(dominantJP)'",
                            detail: "'\(dominantJP)' is used \(jpHits.count)× while '\(hit.matched)' is used \(enHits.count)×.",
                            offendingSnippet: hit.matched,
                            canonicalLabel: dominantJP,
                            suggestedLineText: fixed == hit.line.text ? nil : fixed
                        )
                    )
                }
            } else {
                for hit in jpHits {
                    let fixed = replaceWholeMatch(in: hit.line.text, target: hit.matched, with: enForm)
                    out.append(
                        MasterConsistencyIssue(
                            id: "kin-mix-jp-\(pairKey)-\(hit.line.id.uuidString)",
                            rowID: hit.line.id,
                            rowIndex: hit.line.index,
                            startMs: hit.line.startMs,
                            kind: .localizedKinshipMismatch,
                            title: "Mixed kinship: '\(hit.matched)' vs '\(enForm)'",
                            detail: "'\(enForm)' is used \(enHits.count)× while '\(hit.matched)' is used \(jpHits.count)×.",
                            offendingSnippet: hit.matched,
                            canonicalLabel: enForm,
                            suggestedLineText: fixed == hit.line.text ? nil : fixed
                        )
                    )
                }
            }
        }

        return out
    }

    // MARK: - 3. Show Glossary Variant Drift

    private static func checkGlossaryDrift(
        lines: [MasterConsistencyLine],
        glossary: [ShowGlossaryEntry]
    ) -> [MasterConsistencyIssue] {
        guard !glossary.isEmpty else { return [] }
        var out: [MasterConsistencyIssue] = []
        let capWordRegex = try? NSRegularExpression(pattern: #"\b[A-Z][a-zA-Z'\-]{2,}\b"#, options: [])

        for entry in glossary {
            let canonical = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard canonical.count >= 3 else { continue }
            let canonicalLower = canonical.lowercased()

            // Collect explicit Latin aliases from readingOrAlias (split by /, comma, semicolon, pipe)
            let rawAliases = entry.readingOrAlias
                .components(separatedBy: CharacterSet(charactersIn: ",/;|"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { alias in
                    alias.count >= 3
                        && alias.lowercased() != canonicalLower
                        && !OriginalCCReferenceHelper.containsDisallowedNonLatinScript(alias)
                }

            let isSingleWordCanonical = !canonical.contains(" ") && !OriginalCCReferenceHelper.containsDisallowedNonLatinScript(canonical)

            func termRegex(_ term: String) -> NSRegularExpression? {
                try? NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: term) + "\\b",
                                         options: [.caseInsensitive])
            }
            let exactRe = termRegex(canonical)
            let aliases = rawAliases.compactMap(termRegex)
            for line in lines {
                // Skip if the line already uses the exact canonical spelling
                if line.text.range(of: canonical, options: []) != nil { continue }

                // 3a. Case-insensitive casing drift on the exact canonical term (e.g. "veda" instead of "Veda")
                if let exactRe {
                    let ns = line.text as NSString
                    if let m = exactRe.firstMatch(in: line.text, options: [], range: NSRange(location: 0, length: ns.length)) {
                        let matched = ns.substring(with: m.range)
                        if matched != canonical {
                            let fixed = replaceWholeMatch(in: line.text, target: matched, with: canonical)
                            out.append(
                                MasterConsistencyIssue(
                                    id: "gloss-case-\(line.id.uuidString)-\(canonicalLower)",
                                    rowID: line.id,
                                    rowIndex: line.index,
                                    startMs: line.startMs,
                                    kind: .glossaryVariantDrift,
                                    title: "Glossary casing: '\(matched)' → '\(canonical)'",
                                    detail: "Show Glossary defines canonical spelling '\(canonical)'.",
                                    offendingSnippet: matched,
                                    canonicalLabel: canonical,
                                    suggestedLineText: fixed == line.text ? nil : fixed
                                )
                            )
                            continue
                        }
                    }
                }

                // 3b. Explicit alias match (e.g. Track B used "Celestial Beings" / "Exia-00" instead of canonical)
                var matchedAlias = false
                for aliasRe in aliases {
                    let ns = line.text as NSString
                    if let m = aliasRe.firstMatch(in: line.text, options: [], range: NSRange(location: 0, length: ns.length)) {
                        let found = ns.substring(with: m.range)
                        let fixed = replaceWholeMatch(in: line.text, target: found, with: canonical)
                        out.append(
                            MasterConsistencyIssue(
                                id: "gloss-alias-\(line.id.uuidString)-\(canonicalLower)",
                                rowID: line.id,
                                rowIndex: line.index,
                                startMs: line.startMs,
                                kind: .glossaryVariantDrift,
                                title: "Glossary drift: '\(found)' → '\(canonical)'",
                                detail: "Line uses alias '\(found)' instead of Show Glossary term '\(canonical)'.",
                                offendingSnippet: found,
                                canonicalLabel: canonical,
                                suggestedLineText: fixed == line.text ? nil : fixed
                            )
                        )
                        matchedAlias = true
                        break
                    }
                }
                if matchedAlias { continue }

                // 3c. Near-spelling proper-noun drift (edit distance <= 2 for single-word glossary names >= 5 chars,
                // or edit distance == 1 for 4-char names when another track in this row contains the canonical term)
                guard isSingleWordCanonical, let capWordRegex else { continue }
                let siblingHasCanonical = line.candidateTexts.contains { $0.localizedCaseInsensitiveContains(canonical) }
                let maxDist = canonical.count >= 6 ? 2 : (canonical.count >= 5 || siblingHasCanonical ? 1 : 0)
                guard maxDist > 0 else { continue }

                let ns = line.text as NSString
                let matches = capWordRegex.matches(in: line.text, options: [], range: NSRange(location: 0, length: ns.length))
                for m in matches {
                    let token = ns.substring(with: m.range)
                    let tokenLower = token.lowercased()
                    guard tokenLower != canonicalLower,
                          abs(tokenLower.count - canonicalLower.count) <= maxDist,
                          tokenLower.first == canonicalLower.first
                    else { continue }

                    let dist = levenshteinDistance(tokenLower, canonicalLower)
                    if dist > 0 && dist <= maxDist {
                        let fixed = replaceWholeWord(in: line.text, word: token, with: canonical)
                        out.append(
                            MasterConsistencyIssue(
                                id: "gloss-near-\(line.id.uuidString)-\(canonicalLower)",
                                rowID: line.id,
                                rowIndex: line.index,
                                startMs: line.startMs,
                                kind: .glossaryVariantDrift,
                                title: "Possible glossary variant: '\(token)' → '\(canonical)'",
                                detail: siblingHasCanonical
                                    ? "Another loaded track uses Show Glossary spelling '\(canonical)' on this line."
                                    : "'\(token)' closely resembles Show Glossary term '\(canonical)'.",
                                offendingSnippet: token,
                                canonicalLabel: canonical,
                                suggestedLineText: fixed == line.text ? nil : fixed
                            )
                        )
                        break
                    }
                }
            }
        }

        return out
    }

    // MARK: - String Helpers

    private static func replaceWholeMatch(in text: String, target: String, with replacement: String) -> String {
        let pattern = NSRegularExpression.escapedPattern(for: target)
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else {
            return text.replacingOccurrences(of: target, with: replacement)
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return re.stringByReplacingMatches(
            in: text,
            options: [],
            range: range,
            withTemplate: NSRegularExpression.escapedTemplate(for: replacement)
        )
    }

    private static func replaceWholeWord(in text: String, word: String, with replacement: String) -> String {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: word)
            + #"\b(?![-\s](?:san|kun|chan|sama|sensei|senpai|dono|tan|shi)\b)"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else {
            return text
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return re.stringByReplacingMatches(
            in: text,
            options: [],
            range: range,
            withTemplate: NSRegularExpression.escapedTemplate(for: replacement)
        )
    }

    private static func levenshteinDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var curr = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            curr[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }
}

// MARK: - Non-Dialogue .ass Style Merger (Signs / Typeset / OP / ED)

/// Single raw non-dialogue ASS event preserved from a loaded `.ass` / `.ssa` source track.
public struct ASSNonDialogueEvent: Equatable, Codable, Sendable {
    public var layer: Int
    public var startMs: Int
    public var endMs: Int
    public var style: String
    public var name: String
    public var marginL: String
    public var marginR: String
    public var marginV: String
    public var effect: String
    public var rawText: String

    public init(
        layer: Int = 0,
        startMs: Int,
        endMs: Int,
        style: String,
        name: String = "",
        marginL: String = "0",
        marginR: String = "0",
        marginV: String = "0",
        effect: String = "",
        rawText: String
    ) {
        self.layer = layer
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.style = style
        self.name = name
        self.marginL = marginL
        self.marginR = marginR
        self.marginV = marginV
        self.effect = effect
        self.rawText = rawText
    }
}

/// Preserved `[V4+ Styles]` lines and non-dialogue `Dialogue:` events extracted from an `.ass` / `.ssa` track.
public struct ASSNonDialoguePackage: Equatable, Codable, Sendable {
    public var playResX: Int?
    public var playResY: Int?
    public var rawStyleLines: [String]
    public var events: [ASSNonDialogueEvent]

    public var isEmpty: Bool { events.isEmpty }

    public init(
        playResX: Int? = nil,
        playResY: Int? = nil,
        rawStyleLines: [String] = [],
        events: [ASSNonDialogueEvent] = []
    ) {
        self.playResX = playResX
        self.playResY = playResY
        self.rawStyleLines = rawStyleLines
        self.events = events
    }
}

/// Merge input carried on `SubtitleExportOptions` when merging Signs / Typeset / OP / ED from a source `.ass` track.
public struct ASSMergeInput: Equatable, Sendable {
    public var package: ASSNonDialoguePackage
    public var trackOffsetMs: Int
    public var fpsScaleFactor: Double

    public init(
        package: ASSNonDialoguePackage,
        trackOffsetMs: Int = 0,
        fpsScaleFactor: Double = 1.0
    ) {
        self.package = package
        self.trackOffsetMs = trackOffsetMs
        self.fpsScaleFactor = fpsScaleFactor > 0 ? fpsScaleFactor : 1.0
    }
}

/// Extracts non-dialogue `.ass` styles/events (`Sign`, `Typeset`, `OP`, `ED`, `\pos(`, `\move(`, `\an8`)
/// and merges them chronologically into rendered Master `.ass` scripts without overwriting Master dialogue.
public enum ASSStyleMerger: Sendable {
    static func normalizedStyle(_ fields: [String], format: [String]) -> String {
        let columns = "name,fontname,fontsize,primarycolour,secondarycolour,outlinecolour,backcolour,bold,italic,underline,strikeout,scalex,scaley,spacing,angle,borderstyle,outline,shadow,alignment,marginl,marginr,marginv,encoding".components(separatedBy: ",")
        let defaults = "Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,10,1".components(separatedBy: ",")
        let values = Dictionary(zip(format.isEmpty ? columns : format, fields), uniquingKeysWith: { first, _ in first })
        let ordered = zip(columns, defaults).map { values[$0.0] ?? $0.1 }
        return "Style: " + ordered.joined(separator: ",")
    }

    private static let substringKeywords: [String] = [
        "sign", "typeset", "karaoke", "title", "note", "screen", "phone", "flashback", "song", "lyric", "caption",
    ]
    private static let exactTokenKeywords: Set<String> = ["ts", "op", "ed", "ops", "eds", "kfx"]

    /// Classifies whether an `.ass` event represents non-dialogue (`Sign` / `Typeset` / `OP` / `ED` / positioned overlay).
    public static func isNonDialogue(styleName: String, rawText: String) -> Bool {
        if isNonDialogueStyleName(styleName) {
            return true
        }
        if rawText.contains("\\pos(")
            || rawText.contains("\\move(")
            || rawText.contains("\\an8")
            || rawText.range(of: #"\{\\[^}]*p[1-9]"#, options: .regularExpression) != nil
        {
            return true
        }
        return false
    }

    public static func isNonDialogueStyleName(_ styleName: String) -> Bool {
        let lower = styleName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        for kw in substringKeywords where lower.contains(kw) {
            return true
        }
        let tokens = lower
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        for tok in tokens where exactTokenKeywords.contains(tok) {
            return true
        }
        return false
    }

    /// Extracts raw `[V4+ Styles]` lines and raw non-dialogue `Dialogue:` events from `.ass` / `.ssa` text.
    public static func extractNonDialogue(fromASSContent content: String) -> ASSNonDialoguePackage {
        let normalized = content
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var section = ""
        var playResX: Int?
        var playResY: Int?
        var styleFormat: [String] = []
        var eventFormat: [String] = []
        var styleLineByNameLower: [String: String] = [:]
        var orderedStyleNames: [String] = []
        var events: [ASSNonDialogueEvent] = []
        var usedStyleNamesLower: Set<String> = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = line.lowercased()
                continue
            }

            if section == "[script info]" {
                let lower = line.lowercased()
                if lower.hasPrefix("playresx:") {
                    playResX = Int(line.dropFirst(9).trimmingCharacters(in: .whitespaces))
                } else if lower.hasPrefix("playresy:") {
                    playResY = Int(line.dropFirst(9).trimmingCharacters(in: .whitespaces))
                }
            } else if section == "[v4+ styles]" || section == "[v4 styles]" {
                let lower = line.lowercased()
                if lower.hasPrefix("format:") {
                    styleFormat = splitCommaFields(String(line.dropFirst(7))).map { $0.lowercased() }
                } else if lower.hasPrefix("style:") {
                    let fields = splitCommaFields(String(line.dropFirst(6)))
                    let nameIndex = styleFormat.firstIndex(of: "name") ?? 0
                    if nameIndex < fields.count {
                        let name = fields[nameIndex].trimmingCharacters(in: .whitespaces)
                        let key = name.lowercased()
                        if !key.isEmpty && styleLineByNameLower[key] == nil {
                            styleLineByNameLower[key] = ASSStyleMerger.normalizedStyle(fields, format: styleFormat)
                            orderedStyleNames.append(key)
                        }
                    }
                }
            } else if section == "[events]" {
                let lower = line.lowercased()
                if lower.hasPrefix("format:") {
                    eventFormat = splitCommaFields(String(line.dropFirst(7))).map { $0.lowercased() }
                } else if lower.hasPrefix("dialogue:") {
                    guard events.count < 20_000 else { break }
                    let payload = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                    let keys = eventFormat.isEmpty
                        ? ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
                        : eventFormat
                    let fields = splitCommaFields(payload, maxSplit: keys.count - 1)
                    var map: [String: String] = [:]
                    for (idx, k) in keys.enumerated() where idx < fields.count {
                        map[k] = fields[idx]
                    }
                    guard let startStr = map["start"],
                          let endStr = map["end"],
                          let startMs = SubtitleTime.parse(startStr),
                          let endMs = SubtitleTime.parse(endStr),
                          let text = map["text"]
                    else { continue }

                    let rawText = String(text.prefix(2000))
                    let styleName = map["style"] ?? "Default"
                    guard isNonDialogue(styleName: styleName, rawText: rawText) else { continue }

                    usedStyleNamesLower.insert(styleName.lowercased())
                    events.append(
                        ASSNonDialogueEvent(
                            layer: Int(map["layer"] ?? "0") ?? 0,
                            startMs: startMs,
                            endMs: endMs,
                            style: styleName,
                            name: map["name"] ?? "",
                            marginL: map["marginl"] ?? "0",
                            marginR: map["marginr"] ?? "0",
                            marginV: map["marginv"] ?? "0",
                            effect: map["effect"] ?? "",
                            rawText: rawText
                        )
                    )
                }
            }
        }

        let keptStyleLines: [String] = orderedStyleNames.compactMap { key in
            guard usedStyleNamesLower.contains(key) || isNonDialogueStyleName(key) else { return nil }
            return styleLineByNameLower[key]
        }

        return ASSNonDialoguePackage(
            playResX: playResX,
            playResY: playResY,
            rawStyleLines: keptStyleLines,
            events: events
        )
    }

    /// Appends deduplicated non-dialogue `[V4+ Styles]` and merges aligned non-dialogue `Dialogue:` events
    /// chronologically into `renderedMasterASS` without overwriting any Master dialogue line.
    public static func merge(
        renderedMasterASS: String,
        input: ASSMergeInput,
        globalTimingOffsetMs: Int = 0
    ) -> String {
        guard !input.package.isEmpty else { return renderedMasterASS }

        let lines = renderedMasterASS.components(separatedBy: "\n")

        // Collect existing style names in renderedMasterASS to avoid duplicate style definitions
        var existingStylesLower: Set<String> = []
        var stylesSectionEndIndex: Int?
        var eventsHeaderEndIndex: Int?
        var inStyles = false
        var inEvents = false

        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()
            if lower.hasPrefix("[") && lower.hasSuffix("]") {
                if inStyles && stylesSectionEndIndex == nil {
                    stylesSectionEndIndex = idx
                }
                inStyles = (lower == "[v4+ styles]" || lower == "[v4 styles]")
                inEvents = (lower == "[events]")
                continue
            }
            if inStyles && lower.hasPrefix("style:") {
                let fields = splitCommaFields(String(trimmed.dropFirst(6)))
                if let first = fields.first?.trimmingCharacters(in: .whitespaces), !first.isEmpty {
                    existingStylesLower.insert(first.lowercased())
                }
                stylesSectionEndIndex = idx + 1
            } else if inEvents && lower.hasPrefix("format:") {
                eventsHeaderEndIndex = idx + 1
            }
        }

        // Deduplicate new style lines to append
        var stylesToAppend: [String] = []
        var renamed: [String: String] = [:]
        for rawStyle in input.package.rawStyleLines {
            let trimmed = rawStyle.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("style:") else { continue }
            var fields = splitCommaFields(String(trimmed.dropFirst(6)))
            guard let name = fields.first, !name.isEmpty, renamed[name.lowercased()] == nil else { continue }
            var candidate = name
            var suffix = 1
            while !existingStylesLower.insert(candidate.lowercased()).inserted {
                candidate = "\(name)_\(suffix)"
                suffix += 1
            }
            renamed[name.lowercased()] = candidate
            fields[0] = candidate
            stylesToAppend.append(normalizedStyle(fields, format: []))
        }

        guard let eventsStart = eventsHeaderEndIndex else {
            return renderedMasterASS
        }

        // Parse Master Dialogue lines vs trailing non-Dialogue lines so we merge chronologically cleanly
        struct SortableEventLine {
            let startMs: Int
            let layer: Int
            let order: Int
            let line: String
        }

        var combinedEvents: [SortableEventLine] = []
        var orderCounter = 0

        for idx in eventsStart..<lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.lowercased().hasPrefix("dialogue:") {
                let fields = splitCommaFields(String(trimmed.dropFirst(9)), maxSplit: 9)
                let layer = fields.count > 0 ? (Int(fields[0]) ?? 0) : 0
                let startMs = fields.count > 1 ? (SubtitleTime.parse(fields[1]) ?? 0) : 0
                combinedEvents.append(SortableEventLine(startMs: startMs, layer: layer, order: orderCounter, line: line))
                orderCounter += 1
            } else {
                combinedEvents.append(SortableEventLine(startMs: Int.max, layer: Int.max, order: orderCounter, line: line))
                orderCounter += 1
            }
        }

        // Format aligned non-dialogue events with track offset + FPS scale + global export timing offset
        let scale = SubtitleTime.scale(input.fpsScaleFactor)
        let offset = SubtitleTime.clamp(input.trackOffsetMs) + SubtitleTime.clamp(globalTimingOffsetMs)
        func shift(_ value: Int) -> Int {
            SubtitleTime.clamp(Int((Double(SubtitleTime.clamp(value)) * scale).rounded()) + offset)
        }
        for ev in input.package.events {
            let shiftedStart = min(SubtitleTime.limit - 10, max(0, shift(ev.startMs)))
            let shiftedEnd = max(shiftedStart + 10, shift(ev.endMs))
            let style = renamed[ev.style.lowercased()] ?? ev.style
            let startStr = ASSExporter.formatTimestamp(shiftedStart)
            let endStr = ASSExporter.formatTimestamp(shiftedEnd)
            let formatted = "Dialogue: \(ev.layer),\(startStr),\(endStr),\(style),\(ev.name),\(ev.marginL),\(ev.marginR),\(ev.marginV),\(ev.effect),\(ev.rawText)"
            combinedEvents.append(SortableEventLine(startMs: shiftedStart, layer: ev.layer, order: orderCounter, line: formatted))
            orderCounter += 1
        }

        combinedEvents.sort { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            if lhs.layer != rhs.layer { return lhs.layer < rhs.layer }
            return lhs.order < rhs.order
        }

        // Rebuild full ASS output
        var outputLines: [String] = []
        for idx in 0..<eventsStart {
            if let insertAt = stylesSectionEndIndex, idx == insertAt, !stylesToAppend.isEmpty {
                outputLines.append(contentsOf: stylesToAppend)
            }
            outputLines.append(lines[idx])
        }
        if let insertAt = stylesSectionEndIndex, insertAt == eventsStart, !stylesToAppend.isEmpty {
            outputLines.append(contentsOf: stylesToAppend)
        }
        outputLines.append(contentsOf: combinedEvents.map(\.line))

        return outputLines.joined(separator: "\n") + "\n"
    }

    // MARK: - Parsing Helpers

    private static func splitCommaFields(_ input: String, maxSplit: Int? = nil) -> [String] {
        var result: [String] = []
        var current = ""
        var splits = 0
        for ch in input {
            if ch == "," && (maxSplit == nil || splits < maxSplit!) {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                splits += 1
            } else {
                current.append(ch)
            }
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }
}

import Foundation

// MARK: - Inputs

/// Where an audited episode lives, so the app can route Jump to Episode and Jump to Cue.
public enum SeasonEpisodeSource: String, Codable, Sendable {
    case extractionJob = "job"
    case comparisonSession = "sub_compare"
}

/// One cue snapshot handed to `SeasonConsistencyAggregator`.
public struct SeasonCueInput: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var cue: ExportableSubtitleCue
    /// Sibling track texts for the same row (Sub Compare), used for near-spelling glossary checks.
    public var candidateTexts: [String]

    public init(id: UUID, cue: ExportableSubtitleCue, candidateTexts: [String] = []) {
        self.id = id
        self.cue = cue
        self.candidateTexts = candidateTexts
    }
}

/// Immutable per-episode snapshot (Extraction Job or Sub Compare session) audited off the main actor.
public struct SeasonEpisodeInput: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var source: SeasonEpisodeSource
    public var title: String
    public var presetName: String
    public var honorificsPolicy: HonorificsPolicy
    public var glossary: [ShowGlossaryEntry]
    /// Show Preset `.ass` style and timing offset used to render the episode's script for font checks.
    public var exportOptions: SubtitleExportOptions
    public var cues: [SeasonCueInput]

    public init(
        id: UUID,
        source: SeasonEpisodeSource,
        title: String,
        presetName: String,
        honorificsPolicy: HonorificsPolicy,
        glossary: [ShowGlossaryEntry],
        exportOptions: SubtitleExportOptions,
        cues: [SeasonCueInput]
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.presetName = presetName
        self.honorificsPolicy = honorificsPolicy
        self.glossary = glossary
        self.exportOptions = exportOptions
        self.cues = cues
    }
}

// MARK: - Findings & Report

public enum SeasonFindingCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case glossary
    case honorifics
    case timingQC = "timing_qc"
    case fontStyle = "font_style"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .glossary: "Glossary Drift"
        case .honorifics: "Honorifics"
        case .timingQC: "Timing & QC"
        case .fontStyle: "Fonts & Styles"
        }
    }

    public var symbol: String {
        switch self {
        case .glossary: "character.book.closed"
        case .honorifics: "person.2.wave.2"
        case .timingQC: "gauge.with.needle"
        case .fontStyle: "textformat"
        }
    }
}

public enum SeasonFindingSeverity: Int, Comparable, Codable, Sendable {
    case warning = 1
    case error = 2

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One cross-episode finding with an optional cue jump target and canonical text fix.
public struct SeasonConsistencyFinding: Identifiable, Equatable, Sendable {
    public var id: String
    public var category: SeasonFindingCategory
    public var severity: SeasonFindingSeverity
    public var title: String
    public var detail: String
    public var episodeID: UUID
    public var episodeTitle: String
    public var source: SeasonEpisodeSource
    public var cueID: UUID?
    public var cueIndex: Int?
    public var startMs: Int?
    public var offendingSnippet: String
    public var canonicalLabel: String
    /// Cue text at audit time. A fix applies only while the cue still contains the offending snippet.
    public var originalText: String?
    public var suggestedText: String?

    public init(
        id: String,
        category: SeasonFindingCategory,
        severity: SeasonFindingSeverity,
        title: String,
        detail: String,
        episodeID: UUID,
        episodeTitle: String,
        source: SeasonEpisodeSource,
        cueID: UUID? = nil,
        cueIndex: Int? = nil,
        startMs: Int? = nil,
        offendingSnippet: String = "",
        canonicalLabel: String = "",
        originalText: String? = nil,
        suggestedText: String? = nil
    ) {
        self.id = id
        self.category = category
        self.severity = severity
        self.title = title
        self.detail = detail
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.source = source
        self.cueID = cueID
        self.cueIndex = cueIndex
        self.startMs = startMs
        self.offendingSnippet = offendingSnippet
        self.canonicalLabel = canonicalLabel
        self.originalText = originalText
        self.suggestedText = suggestedText
    }

    public var isFixable: Bool { cueID != nil && suggestedText != nil }
}

/// Every occurrence of one glossary variant across the season, fixed together in one undo step.
public struct SeasonGlossaryFixGroup: Identifiable, Equatable, Sendable {
    public var id: String
    public var variant: String
    public var canonical: String
    public var findingIDs: [String]
    public var episodeIDs: [UUID]
}

/// Per-episode totals for the season overview strip.
public struct SeasonEpisodeSummary: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var source: SeasonEpisodeSource
    public var presetName: String
    public var honorificsPolicy: HonorificsPolicy
    public var dialogueCueCount: Int
    public var medianCPS: Double?
    public var medianDurationMs: Int?
    public var dialogueFace: String?
    public var counts: [SeasonFindingCategory: Int]

    public func count(_ category: SeasonFindingCategory) -> Int { counts[category] ?? 0 }
    public var totalCount: Int { counts.values.reduce(0, +) }
}

public struct SeasonConsistencyReport: Equatable, Sendable {
    public var episodes: [SeasonEpisodeSummary]
    public var findings: [SeasonConsistencyFinding]
    public var glossaryFixGroups: [SeasonGlossaryFixGroup]
    public var seasonMedianCPS: Double?

    public static let empty = SeasonConsistencyReport(episodes: [], findings: [], glossaryFixGroups: [], seasonMedianCPS: nil)

    public init(
        episodes: [SeasonEpisodeSummary],
        findings: [SeasonConsistencyFinding],
        glossaryFixGroups: [SeasonGlossaryFixGroup],
        seasonMedianCPS: Double?
    ) {
        self.episodes = episodes
        self.findings = findings
        self.glossaryFixGroups = glossaryFixGroups
        self.seasonMedianCPS = seasonMedianCPS
    }

    public var isClean: Bool { findings.isEmpty }

    public func findings(in category: SeasonFindingCategory) -> [SeasonConsistencyFinding] {
        findings.filter { $0.category == category }
    }

    public func count(_ category: SeasonFindingCategory) -> Int {
        findings.reduce(0) { $0 + ($1.category == category ? 1 : 0) }
    }
}

/// One cue rewrite produced by a Batch Glossary Fix.
public struct SeasonGlossaryFixEdit: Equatable, Sendable {
    public var episodeID: UUID
    public var source: SeasonEpisodeSource
    public var cueID: UUID
    public var oldText: String
    public var newText: String
}

// MARK: - Aggregator

/// Cross-episode consistency audit composing the existing single-track engines:
/// `MasterConsistencyLinter` (glossary drift, honorifics), `SubtitleQCLinter` (CPS, duration, QC),
/// and `ASSExporter` + `ASSFontInspector` (font and style drift). Pure values in and out, so it runs off the main actor.
public enum SeasonConsistencyAggregator: Sendable {
    /// An episode is a QC outlier when its per-cue issue rate reaches this multiple of the season median.
    public static let outlierRatio: Double = 2.0
    public static let minimumOutlierIssueCount = 2
    /// Median CPS or cue duration drift (relative to the season median) that flags an episode.
    public static let readingDriftRatio: Double = 0.35
    public static let minimumEpisodesForDrift = 3

    private static let rowStride = 1_000_000

    @concurrent
    public static func audit(
        _ episodes: [SeasonEpisodeInput],
        inspectInstalledFonts: Bool = true
    ) async throws -> SeasonConsistencyReport {
        try Task.checkCancellation()
        let episodes = episodes.filter { !$0.cues.isEmpty }
        guard !episodes.isEmpty else { return .empty }

        var lineMap: [UUID: (episode: Int, cue: SeasonCueInput)] = [:]
        for (episodeIndex, episode) in episodes.enumerated() {
            for cue in episode.cues where lineMap[cue.id] == nil {
                lineMap[cue.id] = (episodeIndex, cue)
            }
        }

        var findings: [SeasonConsistencyFinding] = []
        findings += try textFindings(episodes, lineMap: lineMap)
        findings += policyMismatchFindings(episodes)
        let qc = try timingFindings(episodes)
        findings += qc.findings
        let fonts = try await fontFindings(episodes, inspectInstalledFonts: inspectInstalledFonts)
        findings += fonts.findings
        try Task.checkCancellation()

        let order = Dictionary(uniqueKeysWithValues: episodes.enumerated().map { ($1.id, $0) })
        let categoryOrder = Dictionary(uniqueKeysWithValues: SeasonFindingCategory.allCases.enumerated().map { ($1, $0) })
        findings.sort { lhs, rhs in
            let le = order[lhs.episodeID] ?? 0, re = order[rhs.episodeID] ?? 0
            if le != re { return le < re }
            let lc = categoryOrder[lhs.category] ?? 0, rc = categoryOrder[rhs.category] ?? 0
            if lc != rc { return lc < rc }
            if lhs.severity != rhs.severity { return lhs.severity > rhs.severity }
            let li = lhs.cueIndex ?? -1, ri = rhs.cueIndex ?? -1
            if li != ri { return li < ri }
            return lhs.id < rhs.id
        }

        let summaries = episodes.enumerated().map { index, episode in
            var counts: [SeasonFindingCategory: Int] = [:]
            for finding in findings where finding.episodeID == episode.id {
                counts[finding.category, default: 0] += 1
            }
            return SeasonEpisodeSummary(
                id: episode.id,
                title: episode.title,
                source: episode.source,
                presetName: episode.presetName,
                honorificsPolicy: episode.honorificsPolicy,
                dialogueCueCount: qc.stats[index].dialogueCount,
                medianCPS: qc.stats[index].medianCPS,
                medianDurationMs: qc.stats[index].medianDurationMs,
                dialogueFace: fonts.dialogueFaces[index],
                counts: counts
            )
        }

        return SeasonConsistencyReport(
            episodes: summaries,
            findings: findings,
            glossaryFixGroups: fixGroups(findings),
            seasonMedianCPS: qc.seasonMedianCPS
        )
    }

    // MARK: Show grouping

    /// Show Presets linked to `anchor` by at least one shared glossary term (case-insensitive), transitively.
    /// Linked presets are audited as one season so cross-preset policy and font drift surface.
    public static func linkedPresetIDs(anchor: UUID, glossaries: [UUID: [ShowGlossaryEntry]]) -> Set<UUID> {
        func terms(_ id: UUID) -> Set<String> {
            Set((glossaries[id] ?? []).map { $0.term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        }
        var linked: Set<UUID> = [anchor]
        var frontier = [anchor]
        while let current = frontier.popLast() {
            let currentTerms = terms(current)
            guard !currentTerms.isEmpty else { continue }
            for candidate in glossaries.keys.sorted(by: { $0.uuidString < $1.uuidString }) where !linked.contains(candidate) {
                if !terms(candidate).isDisjoint(with: currentTerms) {
                    linked.insert(candidate)
                    frontier.append(candidate)
                }
            }
        }
        return linked
    }

    // MARK: Batch Glossary Fix

    /// Applies each finding's canonical spelling in order so several fixes on one cue compose.
    public static func applyingGlossaryFixes(_ findings: [SeasonConsistencyFinding], to text: String) -> String {
        var result = text
        for finding in findings {
            let variant = finding.offendingSnippet
            let canonical = finding.canonicalLabel
            guard !variant.isEmpty, !canonical.isEmpty, variant != canonical else { continue }
            if canonical.contains(variant), result.contains(canonical) { continue }
            let pattern = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: variant) + #"(?![\p{L}\p{N}])"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: NSRegularExpression.escapedTemplate(for: canonical)
            )
        }
        return result
    }

    /// Plans one rewrite per affected cue against its current text. Stale or already fixed cues are skipped.
    public static func glossaryFixPlan(
        for findings: [SeasonConsistencyFinding],
        currentTexts: [UUID: String]
    ) -> [SeasonGlossaryFixEdit] {
        var grouped: [UUID: [SeasonConsistencyFinding]] = [:]
        var order: [UUID] = []
        for finding in findings where finding.category == .glossary {
            guard let cueID = finding.cueID else { continue }
            if grouped[cueID] == nil { order.append(cueID) }
            grouped[cueID, default: []].append(finding)
        }
        return order.compactMap { cueID in
            guard let group = grouped[cueID], let first = group.first, let current = currentTexts[cueID] else { return nil }
            let updated = applyingGlossaryFixes(group, to: current)
            guard updated != current else { return nil }
            return SeasonGlossaryFixEdit(
                episodeID: first.episodeID, source: first.source, cueID: cueID, oldText: current, newText: updated
            )
        }
    }

    // MARK: Glossary & honorifics (MasterConsistencyLinter)

    private static func isDialogue(_ cue: ExportableSubtitleCue) -> Bool {
        !cue.isNoise && !cue.isTypeset && !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func lines(_ episodes: [SeasonEpisodeInput], indices: [Int]) -> [MasterConsistencyLine] {
        var out: [MasterConsistencyLine] = []
        for episodeIndex in indices {
            for (offset, cue) in episodes[episodeIndex].cues.enumerated() where isDialogue(cue.cue) {
                out.append(MasterConsistencyLine(
                    id: cue.id,
                    index: episodeIndex * rowStride + offset + 1,
                    startMs: cue.cue.startMs,
                    text: cue.cue.text,
                    candidateTexts: cue.candidateTexts
                ))
            }
        }
        return out
    }

    private static func textFindings(
        _ episodes: [SeasonEpisodeInput],
        lineMap: [UUID: (episode: Int, cue: SeasonCueInput)]
    ) throws -> [SeasonConsistencyFinding] {
        func finding(_ issue: MasterConsistencyIssue, category: SeasonFindingCategory, detail: String) -> SeasonConsistencyFinding? {
            guard let ref = lineMap[issue.rowID] else { return nil }
            let episode = episodes[ref.episode]
            return SeasonConsistencyFinding(
                id: "\(category.rawValue)-\(issue.id)",
                category: category,
                severity: .warning,
                title: issue.title,
                detail: detail,
                episodeID: episode.id,
                episodeTitle: episode.title,
                source: episode.source,
                cueID: ref.cue.id,
                cueIndex: ref.cue.cue.index,
                startMs: ref.cue.cue.startMs,
                offendingSnippet: issue.offendingSnippet,
                canonicalLabel: issue.canonicalLabel,
                originalText: ref.cue.cue.text,
                suggestedText: issue.suggestedLineText
            )
        }

        var out: [SeasonConsistencyFinding] = []

        // Honorifics run per policy so a season-wide minority form is flagged against the dominant one.
        var byPolicy: [HonorificsPolicy: [Int]] = [:]
        for (index, episode) in episodes.enumerated() { byPolicy[episode.honorificsPolicy, default: []].append(index) }
        for policy in HonorificsPolicy.allCases {
            guard let indices = byPolicy[policy] else { continue }
            try Task.checkCancellation()
            let scope = indices.count > 1 ? " Checked across \(indices.count) episodes." : ""
            for issue in MasterConsistencyLinter.lint(lines: lines(episodes, indices: indices), glossary: [], policy: policy) {
                if let item = finding(issue, category: .honorifics, detail: issue.detail + scope) { out.append(item) }
            }
        }

        // Glossary drift uses the season glossary (union of linked Show Presets, first spelling wins).
        var seen: Set<String> = []
        let glossary = episodes.flatMap(\.glossary).filter {
            seen.insert($0.term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).inserted
        }
        guard !glossary.isEmpty else { return out }
        try Task.checkCancellation()
        let allLines = lines(episodes, indices: Array(episodes.indices))
        let drift = MasterConsistencyLinter.lint(lines: allLines, glossary: glossary, policy: .flagMismatches)
            .filter { $0.kind == .glossaryVariantDrift }
        var episodesByVariant: [String: Set<UUID>] = [:]
        for issue in drift {
            if let ref = lineMap[issue.rowID] {
                episodesByVariant[issue.offendingSnippet + "\u{1F}" + issue.canonicalLabel, default: []].insert(episodes[ref.episode].id)
            }
        }
        for issue in drift {
            let spread = episodesByVariant[issue.offendingSnippet + "\u{1F}" + issue.canonicalLabel]?.count ?? 1
            let scope = spread > 1 ? " The same variant appears in \(spread) episodes." : ""
            if let item = finding(issue, category: .glossary, detail: issue.detail + scope) { out.append(item) }
        }
        return out
    }

    private static func policyMismatchFindings(_ episodes: [SeasonEpisodeInput]) -> [SeasonConsistencyFinding] {
        var counts: [HonorificsPolicy: Int] = [:]
        for episode in episodes { counts[episode.honorificsPolicy, default: 0] += 1 }
        guard counts.count > 1 else { return [] }
        let dominant = HonorificsPolicy.allCases.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) } ?? .flagMismatches
        let dominantCount = counts[dominant] ?? 0
        return episodes.filter { $0.honorificsPolicy != dominant }.map { episode in
            SeasonConsistencyFinding(
                id: "policy-\(episode.id.uuidString)",
                category: .honorifics,
                severity: .warning,
                title: "Honorifics Policy differs: \(episode.honorificsPolicy.shortTitle)",
                detail: "\(episode.title) uses \(episode.presetName) with \(episode.honorificsPolicy.shortTitle), while \(dominantCount) \(dominantCount == 1 ? "episode uses" : "episodes use") \(dominant.shortTitle). Align the Show Presets so honorifics read the same all season.",
                episodeID: episode.id,
                episodeTitle: episode.title,
                source: episode.source,
                offendingSnippet: episode.honorificsPolicy.shortTitle,
                canonicalLabel: dominant.shortTitle
            )
        }
    }

    // MARK: Timing & QC (SubtitleQCLinter)

    private struct EpisodeTimingStats {
        var dialogueCount = 0
        var medianCPS: Double?
        var medianDurationMs: Int?
        var fastestCueID: UUID?
        var longestCueID: UUID?
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    private static func timingFindings(_ episodes: [SeasonEpisodeInput]) throws -> (
        findings: [SeasonConsistencyFinding], stats: [EpisodeTimingStats], seasonMedianCPS: Double?
    ) {
        var out: [SeasonConsistencyFinding] = []
        var stats: [EpisodeTimingStats] = []
        var reports: [SubtitleQCReport] = []

        for episode in episodes {
            try Task.checkCancellation()
            let report = SubtitleQCLinter.lint(
                cues: episode.cues.map { SubtitleQCCueInput(id: $0.id, exportable: $0.cue) },
                globalTimingOffsetMs: episode.exportOptions.assStyle.globalTimingOffsetMs
            )
            reports.append(report)

            var item = EpisodeTimingStats()
            var cpsValues: [Double] = []
            var durations: [Double] = []
            var fastest = (cps: -1.0, id: UUID?.none)
            var longest = (ms: -1, id: UUID?.none)
            for cue in episode.cues where isDialogue(cue.cue) {
                item.dialogueCount += 1
                let duration = cue.cue.endMs - cue.cue.startMs
                guard duration > 0 else { continue }
                durations.append(Double(duration))
                if duration > longest.ms { longest = (duration, cue.id) }
                let chars = SubtitleQCLinter.extractVisibleLines(from: cue.cue.text).reduce(0) { $0 + $1.count }
                guard chars > 0 else { continue }
                let cps = Double(chars) / (Double(duration) / 1000.0)
                cpsValues.append(cps)
                if cps > fastest.cps { fastest = (cps, cue.id) }
            }
            item.medianCPS = median(cpsValues)
            item.medianDurationMs = median(durations).map { Int($0.rounded()) }
            item.fastestCueID = fastest.id
            item.longestCueID = longest.id
            stats.append(item)

            for issue in report.issues where issue.severity == .error {
                let cue = episode.cues.first { $0.id == issue.cueID }
                out.append(SeasonConsistencyFinding(
                    id: "qc-\(episode.id.uuidString)-\(issue.id)",
                    category: .timingQC,
                    severity: .error,
                    title: "\(issue.category.title): \(issue.summary)",
                    detail: "\(issue.measuredValue) at \(issue.timecodeLabel).",
                    episodeID: episode.id,
                    episodeTitle: episode.title,
                    source: episode.source,
                    cueID: issue.cueID,
                    cueIndex: issue.cueIndex,
                    startMs: cue?.cue.startMs
                ))
            }
        }

        // Recurring QC categories: flag episodes whose share of affected cues stands out from the season median.
        if episodes.count > 1 {
            for category in SubtitleQCCategory.allCases {
                let counts = reports.map { Set($0.issues(in: category).map(\.cueID)).count }
                let rates = zip(counts, episodes).map { count, episode in
                    Double(count) / Double(max(1, episode.cues.count))
                }
                let seasonRate = median(rates) ?? 0
                for (index, episode) in episodes.enumerated() {
                    let count = counts[index]
                    guard count >= minimumOutlierIssueCount,
                          seasonRate == 0 || rates[index] >= seasonRate * outlierRatio else { continue }
                    let firstIssue = reports[index].issues(in: category).first
                    let seasonPercent = Int((seasonRate * 100).rounded())
                    let episodePercent = Int((rates[index] * 100).rounded())
                    out.append(SeasonConsistencyFinding(
                        id: "qc-outlier-\(episode.id.uuidString)-\(category.rawValue)",
                        category: .timingQC,
                        severity: .warning,
                        title: "\(category.title): \(count) cues",
                        detail: "\(episodePercent)% of cues in \(episode.title) trip this check, against a season median of \(seasonPercent)%.",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        source: episode.source,
                        cueID: firstIssue?.cueID,
                        cueIndex: firstIssue?.cueIndex,
                        startMs: firstIssue.flatMap { issue in episode.cues.first { $0.id == issue.cueID }?.cue.startMs }
                    ))
                }
            }
        }

        // Reading speed and duration drift need enough episodes for a stable season median.
        let seasonCPS = median(stats.compactMap(\.medianCPS))
        let seasonDuration = median(stats.compactMap { $0.medianDurationMs.map(Double.init) })
        if stats.compactMap(\.medianCPS).count >= minimumEpisodesForDrift {
            for (index, episode) in episodes.enumerated() {
                func cueRef(_ id: UUID?) -> SeasonCueInput? { id.flatMap { id in episode.cues.first { $0.id == id } } }
                if let cps = stats[index].medianCPS, let seasonCPS, seasonCPS > 0,
                   abs(cps - seasonCPS) / seasonCPS > readingDriftRatio {
                    let target = cueRef(stats[index].fastestCueID)
                    out.append(SeasonConsistencyFinding(
                        id: "cps-drift-\(episode.id.uuidString)",
                        category: .timingQC,
                        severity: .warning,
                        title: "Reading speed drift: \(String(format: "%.1f", cps)) CPS median",
                        detail: "The season median is \(String(format: "%.1f", seasonCPS)) CPS. Review line length or timing in \(episode.title).",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        source: episode.source,
                        cueID: target?.id,
                        cueIndex: target?.cue.index,
                        startMs: target?.cue.startMs
                    ))
                }
                if let duration = stats[index].medianDurationMs, let seasonDuration, seasonDuration > 0,
                   abs(Double(duration) - seasonDuration) / seasonDuration > readingDriftRatio {
                    let target = cueRef(stats[index].longestCueID)
                    out.append(SeasonConsistencyFinding(
                        id: "duration-drift-\(episode.id.uuidString)",
                        category: .timingQC,
                        severity: .warning,
                        title: "Cue duration drift: \(duration) ms median",
                        detail: "The season median is \(Int(seasonDuration.rounded())) ms. Check timing polish or splits in \(episode.title).",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        source: episode.source,
                        cueID: target?.id,
                        cueIndex: target?.cue.index,
                        startMs: target?.cue.startMs
                    ))
                }
            }
        }
        return (out, stats, seasonCPS)
    }

    // MARK: Fonts & styles (ASSExporter + ASSFontInspector)

    private static func fontFindings(
        _ episodes: [SeasonEpisodeInput],
        inspectInstalledFonts: Bool
    ) async throws -> (findings: [SeasonConsistencyFinding], dialogueFaces: [String?]) {
        var out: [SeasonConsistencyFinding] = []
        var scripts: [String] = []
        var styleSets: [[ASSFontInspector.StyleFace]] = []
        for episode in episodes {
            try Task.checkCancellation()
            let script = ASSExporter.render(episode.cues.map(\.cue), options: episode.exportOptions)
            scripts.append(script)
            styleSets.append(ASSFontInspector.styleFaces(in: script))
        }
        let dialogueFaces = styleSets.map { styles in
            styles.first { $0.name.caseInsensitiveCompare("Default") == .orderedSame }?.face.label
        }

        // Majority face per style name across episodes. Minority styles are grouped per episode and
        // font family, so one Show Preset font change reads as one finding rather than one per style.
        var styleNames: [String] = []
        var displayName: [String: String] = [:]
        for styles in styleSets {
            for style in styles where displayName[style.name.lowercased()] == nil {
                displayName[style.name.lowercased()] = style.name
                styleNames.append(style.name.lowercased())
            }
        }
        struct Drift { var styles: [String]; var dominantFamily: String; var dominantEpisodes: Int }
        var drift: [Int: [String: Drift]] = [:]
        var driftOrder: [Int: [String]] = [:]
        for key in styleNames {
            var faceByEpisode: [Int: ASSFontInspector.Face] = [:]
            for (index, styles) in styleSets.enumerated() {
                if let match = styles.first(where: { $0.name.lowercased() == key }) { faceByEpisode[index] = match.face }
            }
            guard faceByEpisode.count > 1 else { continue }
            var tally: [ASSFontInspector.Face: Int] = [:]
            for face in faceByEpisode.values { tally[face, default: 0] += 1 }
            guard tally.count > 1,
                  let dominant = tally.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key.label > $1.key.label })
            else { continue }
            for index in faceByEpisode.keys.sorted() {
                guard let face = faceByEpisode[index], face != dominant.key else { continue }
                // Group by family; fall back to the full face when only weight or slant differs.
                let sameFamily = face.family == dominant.key.family
                let family = sameFamily ? face.label : face.family
                if drift[index]?[family] == nil {
                    drift[index, default: [:]][family] = Drift(
                        styles: [], dominantFamily: sameFamily ? dominant.key.label : dominant.key.family,
                        dominantEpisodes: dominant.value)
                    driftOrder[index, default: []].append(family)
                }
                drift[index]?[family]?.styles.append(displayName[key] ?? key)
            }
        }
        for index in drift.keys.sorted() {
            let episode = episodes[index]
            for family in driftOrder[index] ?? [] {
                guard let item = drift[index]?[family] else { continue }
                let styles = item.styles.joined(separator: ", ")
                out.append(SeasonConsistencyFinding(
                    id: "style-\(episode.id.uuidString)-\(family.lowercased())",
                    category: .fontStyle,
                    severity: .warning,
                    title: "\(item.styles.count == 1 ? "Style" : "Styles") \(styles) \(item.styles.count == 1 ? "uses" : "use") \(family)",
                    detail: "\(item.dominantEpisodes) \(item.dominantEpisodes == 1 ? "episode uses" : "episodes use") \(item.dominantFamily) for the same styles. Check the font on \(episode.presetName).",
                    episodeID: episode.id,
                    episodeTitle: episode.title,
                    source: episode.source,
                    offendingSnippet: family,
                    canonicalLabel: item.dominantFamily
                ))
            }
        }

        guard inspectInstalledFonts else { return (out, dialogueFaces) }
        for (index, episode) in episodes.enumerated() {
            try Task.checkCancellation()
            for result in try await ASSFontInspector.inspect(ass: scripts[index]) {
                // Only glyphs the episode actually uses matter for season consistency.
                let usedMissing = result.missingGlyphs.filter { glyph in
                    episode.cues.contains { !$0.cue.isNoise && $0.cue.text.contains(glyph) }
                }
                let problem: (title: String, severity: SeasonFindingSeverity)? =
                    !result.installed ? ("Font not installed: \(result.face.family)", .error)
                    : !result.matchingFace ? ("Font face unavailable: \(result.face.label)", .warning)
                    : !usedMissing.isEmpty ? ("Missing \(usedMissing.joined(separator: " ")) in \(result.face.label)", .warning)
                    : nil
                guard let problem else { continue }
                out.append(SeasonConsistencyFinding(
                    id: "font-\(episode.id.uuidString)-\(result.face.label)",
                    category: .fontStyle,
                    severity: problem.severity,
                    title: problem.title,
                    detail: result.warning ?? "Check the font on \(episode.presetName).",
                    episodeID: episode.id,
                    episodeTitle: episode.title,
                    source: episode.source,
                    offendingSnippet: result.face.label
                ))
            }
        }
        return (out, dialogueFaces)
    }

    // MARK: Fix groups

    private static func fixGroups(_ findings: [SeasonConsistencyFinding]) -> [SeasonGlossaryFixGroup] {
        var groups: [String: SeasonGlossaryFixGroup] = [:]
        var order: [String] = []
        for finding in findings where finding.category == .glossary && finding.isFixable {
            let key = finding.offendingSnippet + " → " + finding.canonicalLabel
            if groups[key] == nil {
                order.append(key)
                groups[key] = SeasonGlossaryFixGroup(
                    id: key, variant: finding.offendingSnippet, canonical: finding.canonicalLabel, findingIDs: [], episodeIDs: []
                )
            }
            groups[key]?.findingIDs.append(finding.id)
            if groups[key]?.episodeIDs.contains(finding.episodeID) == false {
                groups[key]?.episodeIDs.append(finding.episodeID)
            }
        }
        return order.compactMap { groups[$0] }.sorted {
            $0.findingIDs.count != $1.findingIDs.count ? $0.findingIDs.count > $1.findingIDs.count : $0.id < $1.id
        }
    }
}

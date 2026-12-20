import Foundation

// MARK: - 12-15b-2 Multi-Episode Release Report (Markdown + Versioned Deterministic JSON)

/// Canonical per-episode status reported in both Markdown and JSON release documentation.
public enum SeasonReleaseEpisodeStatusKind: String, CaseIterable, Codable, Hashable, Sendable {
    case verified
    case exportedUnverified = "exported_unverified"
    case verificationFailed = "verification_failed"
    case outdated
    case missingOutput = "missing_output"
    case skipped
    case failed
    case ready
    case notReady = "not_ready"

    public var title: String {
        switch self {
        case .verified: "Verified"
        case .exportedUnverified: "Exported (Unverified)"
        case .verificationFailed: "Verification Failed"
        case .outdated: "Outdated"
        case .missingOutput: "Missing Output"
        case .skipped: "Skipped"
        case .failed: "Failed"
        case .ready: "Ready"
        case .notReady: "Not Ready"
        }
    }

    public init(_ readiness: EpisodeExportReadinessState) {
        switch readiness {
        case .notReady: self = .notReady
        case .ready: self = .ready
        case .exported: self = .exportedUnverified
        case .verified: self = .verified
        case .verificationFailed: self = .verificationFailed
        case .outdated: self = .outdated
        case .missingOutput: self = .missingOutput
        }
    }

    public init(_ outcome: SeasonAutoMasterEpisodeOutcome) {
        switch outcome {
        case .verified: self = .verified
        case .exportedUnverified: self = .exportedUnverified
        case .skipped: self = .skipped
        case .failed: self = .failed
        }
    }
}

/// One episode row inside a multi-episode `SeasonReleaseReport`.
public struct SeasonReleaseEpisodeEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID { jobID }
    public var jobID: UUID
    public var episodeTitle: String
    public var presetName: String
    public var statusKind: SeasonReleaseEpisodeStatusKind
    public var statusLabel: String
    public var filename: String?
    public var allOutputFilenames: [String]
    public var masteringFingerprint: String?
    public var masteringFingerprintPrefix: String?
    public var verificationChecksSummary: String?
    public var verificationReport: MasterVerificationReport?
    public var fontPortabilityState: FontPortabilityState?
    public var audioQCLUFS: Double?
    public var audioQCLRA: Double?
    public var audioQCTruePeakDBTP: Double?
    public var audioQCSummaryLabel: String?
    public var skippedOrFailedReasons: [String]
    public var notes: [String]
    public var exportedAtMs: Int64?

    public init(
        jobID: UUID = UUID(),
        episodeTitle: String,
        presetName: String = "Default",
        statusKind: SeasonReleaseEpisodeStatusKind,
        filename: String? = nil,
        allOutputFilenames: [String] = [],
        masteringFingerprint: String? = nil,
        verificationReport: MasterVerificationReport? = nil,
        fontPortabilityState: FontPortabilityState? = nil,
        skippedOrFailedReasons: [String] = [],
        notes: [String] = [],
        exportedAtMs: Int64? = nil
    ) {
        self.jobID = jobID
        self.episodeTitle = episodeTitle
        self.presetName = presetName
        self.statusKind = statusKind
        self.statusLabel = statusKind.title
        self.filename = filename ?? allOutputFilenames.first
        self.allOutputFilenames = allOutputFilenames
        let cleanedFP = masteringFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.masteringFingerprint = (cleanedFP?.isEmpty == false) ? cleanedFP : nil
        self.masteringFingerprintPrefix = self.masteringFingerprint.map { String($0.prefix(12)) }
        self.verificationReport = verificationReport
        if let report = verificationReport {
            let active = report.checks.count(where: { $0.outcome != .skipped })
            let passedOrWarn = report.passedCheckCount + report.warningCheckCount
            if report.failedCheckCount > 0 {
                self.verificationChecksSummary = "\(passedOrWarn)/\(active) passed (\(report.failedCheckCount) failed)"
            } else if report.warningCheckCount > 0 {
                self.verificationChecksSummary = "\(passedOrWarn)/\(active) passed (\(report.warningCheckCount) advisory)"
            } else {
                self.verificationChecksSummary = "\(passedOrWarn)/\(active) passed"
            }
        } else {
            self.verificationChecksSummary = nil
        }
        self.fontPortabilityState = fontPortabilityState
        if let audio = verificationReport?.audioQC {
            self.audioQCLUFS = audio.integratedLUFS
            self.audioQCLRA = audio.loudnessRangeLU
            self.audioQCTruePeakDBTP = audio.maxTruePeakDBTP
            self.audioQCSummaryLabel = audio.compactMetricsLabel
        } else {
            self.audioQCLUFS = nil
            self.audioQCLRA = nil
            self.audioQCTruePeakDBTP = nil
            self.audioQCSummaryLabel = nil
        }
        self.skippedOrFailedReasons = skippedOrFailedReasons
        self.notes = notes
        self.exportedAtMs = exportedAtMs
    }
}

/// Distinct status tallies for a `SeasonReleaseReport`.
public struct SeasonReleaseReportTotals: Codable, Equatable, Hashable, Sendable {
    public var totalEpisodes: Int
    public var verifiedCount: Int
    public var exportedUnverifiedCount: Int
    public var verificationFailedCount: Int
    public var outdatedCount: Int
    public var missingOutputCount: Int
    public var skippedCount: Int
    public var failedCount: Int
    public var readyCount: Int
    public var notReadyCount: Int

    public init(episodes: [SeasonReleaseEpisodeEntry]) {
        self.totalEpisodes = episodes.count
        self.verifiedCount = episodes.count(where: { $0.statusKind == .verified })
        self.exportedUnverifiedCount = episodes.count(where: { $0.statusKind == .exportedUnverified })
        self.verificationFailedCount = episodes.count(where: { $0.statusKind == .verificationFailed })
        self.outdatedCount = episodes.count(where: { $0.statusKind == .outdated })
        self.missingOutputCount = episodes.count(where: { $0.statusKind == .missingOutput })
        self.skippedCount = episodes.count(where: { $0.statusKind == .skipped })
        self.failedCount = episodes.count(where: { $0.statusKind == .failed })
        self.readyCount = episodes.count(where: { $0.statusKind == .ready })
        self.notReadyCount = episodes.count(where: { $0.statusKind == .notReady })
    }
}

/// Versioned (`schemaVersion: 1`), `Codable` multi-episode release report shared by both Markdown
/// and machine-readable JSON export (plus future `12-16` CLI automation).
public struct SeasonReleaseReport: Codable, Equatable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var generatedAtMs: Int64
    public var seasonTitle: String
    public var policy: MasteringPolicy?
    public var wasCancelled: Bool
    public var totals: SeasonReleaseReportTotals
    public var episodes: [SeasonReleaseEpisodeEntry]

    public init(
        schemaVersion: Int = SeasonReleaseReport.currentSchemaVersion,
        generatedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        seasonTitle: String,
        policy: MasteringPolicy? = nil,
        wasCancelled: Bool = false,
        episodes: [SeasonReleaseEpisodeEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAtMs = generatedAtMs
        let trimmed = seasonTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.seasonTitle = trimmed.isEmpty ? "Season Release" : trimmed
        self.policy = policy
        self.wasCancelled = wasCancelled
        let ordered = episodes.sorted { lhs, rhs in
            let titleOrder = lhs.episodeTitle.localizedStandardCompare(rhs.episodeTitle)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.jobID.uuidString < rhs.jobID.uuidString
        }
        self.episodes = ordered
        self.totals = SeasonReleaseReportTotals(episodes: ordered)
    }
}

/// Pure-Swift `Sendable` generator for Human-Readable Markdown (`.md`) and Deterministic Sorted-Key JSON (`.json`)
/// multi-episode release reports.
public enum SeasonReleaseReportGenerator: Sendable {
    /// Builds a `SeasonReleaseReport` from arbitrary per-episode entries.
    public static func buildReport(
        seasonTitle: String,
        policy: MasteringPolicy? = nil,
        wasCancelled: Bool = false,
        generatedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        episodes: [SeasonReleaseEpisodeEntry]
    ) -> SeasonReleaseReport {
        SeasonReleaseReport(
            generatedAtMs: generatedAtMs,
            seasonTitle: seasonTitle,
            policy: policy,
            wasCancelled: wasCancelled,
            episodes: episodes
        )
    }

    /// Builds a `SeasonReleaseReport` directly from a completed/partial `SeasonAutoMasterRunSummary`.
    public static func buildReport(
        seasonTitle: String,
        from runSummary: SeasonAutoMasterRunSummary,
        generatedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) -> SeasonReleaseReport {
        let entries: [SeasonReleaseEpisodeEntry] = runSummary.results.map { item in
            let reasons: [String] = switch item.outcome {
            case .skipped(let list): list
            case .failed(let reason): [reason]
            case .verified, .exportedUnverified: []
            }
            let primaryFile = item.outputFilenames.first(where: { $0.lowercased().hasSuffix(".mkv") })
                ?? item.outputFilenames.first
            return SeasonReleaseEpisodeEntry(
                jobID: item.jobID,
                episodeTitle: item.episodeTitle,
                presetName: item.presetName,
                statusKind: SeasonReleaseEpisodeStatusKind(item.outcome),
                filename: primaryFile,
                allOutputFilenames: item.outputFilenames,
                masteringFingerprint: item.masteringFingerprint,
                verificationReport: item.verificationReport,
                fontPortabilityState: item.fontPortabilityState,
                skippedOrFailedReasons: reasons,
                notes: [],
                exportedAtMs: item.completedAtMs
            )
        }
        return SeasonReleaseReport(
            generatedAtMs: generatedAtMs,
            seasonTitle: seasonTitle,
            policy: runSummary.policy,
            wasCancelled: runSummary.wasCancelled,
            episodes: entries
        )
    }

    /// Builds a `SeasonReleaseReport` from `SeasonProgressSummary` rows paired with each episode's
    /// effective persisted `EpisodeExportRecord`.
    public static func buildReport(
        seasonTitle: String,
        from progress: SeasonProgressSummary,
        effectiveRecordsByJob: [UUID: EpisodeExportRecord],
        fontPortabilityByJob: [UUID: FontPortabilityState] = [:],
        generatedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) -> SeasonReleaseReport {
        let entries: [SeasonReleaseEpisodeEntry] = progress.rows.map { row in
            let record = effectiveRecordsByJob[row.jobID]
            let allFilenames = record?.destinationPaths.map { URL(fileURLWithPath: $0).lastPathComponent } ?? []
            var reasons: [String] = []
            if let failure = record?.verificationStatus.failureReason, !failure.isEmpty {
                reasons.append(failure)
            } else if row.exportReadiness == .missingOutput {
                reasons.append("Recorded master file is missing on disk.")
            } else if row.exportReadiness == .outdated {
                reasons.append("Mastering inputs changed since last export.")
            } else if row.exportReadiness == .notReady {
                if row.flaggedCueCount > 0 {
                    reasons.append("\(row.flaggedCueCount) flagged cue\(row.flaggedCueCount == 1 ? "" : "s") remaining.")
                }
                if row.openTheaterQCNotes > 0 {
                    reasons.append("\(row.openTheaterQCNotes) open Theater QC note\(row.openTheaterQCNotes == 1 ? "" : "s").")
                }
                if row.preExportQCErrors > 0 {
                    reasons.append("\(row.preExportQCErrors) blocking Pre-Export QC error\(row.preExportQCErrors == 1 ? "" : "s").")
                }
                if reasons.isEmpty {
                    reasons.append(row.nextAction.detail)
                }
            }
            return SeasonReleaseEpisodeEntry(
                jobID: row.jobID,
                episodeTitle: row.episodeTitle,
                presetName: row.presetName,
                statusKind: SeasonReleaseEpisodeStatusKind(row.exportReadiness),
                filename: record?.primaryFilename,
                allOutputFilenames: allFilenames,
                masteringFingerprint: record?.masteringFingerprint,
                verificationReport: record?.verificationReport,
                fontPortabilityState: fontPortabilityByJob[row.jobID],
                skippedOrFailedReasons: reasons,
                notes: [],
                exportedAtMs: record?.exportedAtMs
            )
        }
        return SeasonReleaseReport(
            generatedAtMs: generatedAtMs,
            seasonTitle: seasonTitle,
            policy: nil,
            wasCancelled: false,
            episodes: entries
        )
    }

    /// Renders a human-readable Markdown release report with summary tallies, escaped table cells,
    /// and detailed per-episode verification/AudioQC/skip notes.
    public static func renderMarkdown(_ report: SeasonReleaseReport) -> String {
        var lines: [String] = []
        lines.append("# \(escapeMarkdownInline(report.seasonTitle)) — Season Release Report")
        lines.append("")

        let timestamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(report.generatedAtMs) / 1_000.0))
        var metaParts: [String] = ["Generated: `\(timestamp)`", "Schema: `v\(report.schemaVersion)`"]
        if let policy = report.policy {
            metaParts.append("Policy: **\(policy.title)**")
        }
        if report.wasCancelled {
            metaParts.append("Run Status: **Stopped (Partial)**")
        }
        lines.append(metaParts.joined(separator: " · "))
        lines.append("")

        let t = report.totals
        var tallyParts = [
            "Total: **\(t.totalEpisodes)**",
            "Verified: **\(t.verifiedCount)**",
            "Exported (Unverified): **\(t.exportedUnverifiedCount)**",
            "Skipped: **\(t.skippedCount)**",
            "Failed: **\(t.failedCount)**",
        ]
        if t.verificationFailedCount > 0 { tallyParts.append("Verification Failed: **\(t.verificationFailedCount)**") }
        if t.outdatedCount > 0 { tallyParts.append("Outdated: **\(t.outdatedCount)**") }
        if t.missingOutputCount > 0 { tallyParts.append("Missing Output: **\(t.missingOutputCount)**") }
        if t.readyCount > 0 { tallyParts.append("Ready: **\(t.readyCount)**") }
        if t.notReadyCount > 0 { tallyParts.append("Not Ready: **\(t.notReadyCount)**") }
        lines.append(tallyParts.joined(separator: " · "))
        lines.append("")

        lines.append("## Episode Summary")
        lines.append("")
        lines.append("| Episode | Status | Filename | Mastering FP | Verification Checks | Font Portability | Audio QC (LUFS / dBTP) | Skipped / Failed Reasons |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")

        if report.episodes.isEmpty {
            lines.append("| _No episodes_ | — | — | — | — | — | — | — |")
        } else {
            for ep in report.episodes {
                let episodeCell = escapeMarkdownCell(ep.episodeTitle)
                let statusCell = escapeMarkdownCell(ep.statusLabel)
                let filenameCell = ep.filename.map { "`\(escapeMarkdownCell($0))`" } ?? "—"
                let fpCell = ep.masteringFingerprintPrefix.map { "`\($0)`" } ?? "—"
                let checksCell = ep.verificationChecksSummary.map(escapeMarkdownCell) ?? "—"
                let fontCell = ep.fontPortabilityState.map { escapeMarkdownCell($0.title) } ?? "—"
                let audioCell: String = {
                    if let lufs = ep.audioQCLUFS, let tp = ep.audioQCTruePeakDBTP {
                        return String(format: "%.1f LUFS / %.1f dBTP", lufs, tp)
                    }
                    if let label = ep.audioQCSummaryLabel, !label.isEmpty {
                        return escapeMarkdownCell(label)
                    }
                    return "—"
                }()
                let reasonsCell = ep.skippedOrFailedReasons.isEmpty
                    ? "—"
                    : escapeMarkdownCell(ep.skippedOrFailedReasons.joined(separator: "; "))

                lines.append("| \(episodeCell) | \(statusCell) | \(filenameCell) | \(fpCell) | \(checksCell) | \(fontCell) | \(audioCell) | \(reasonsCell) |")
            }
        }

        // Detailed Notes Section
        let detailedEpisodes = report.episodes.filter { ep in
            ep.verificationReport != nil || !ep.skippedOrFailedReasons.isEmpty || !ep.notes.isEmpty || ep.masteringFingerprint != nil
        }
        if !detailedEpisodes.isEmpty {
            lines.append("")
            lines.append("## Detailed Notes")
            for ep in detailedEpisodes {
                lines.append("")
                lines.append("### \(escapeMarkdownInline(ep.episodeTitle)) — \(ep.statusLabel)")
                if let fp = ep.masteringFingerprint {
                    lines.append("- **Mastering Fingerprint:** `\(fp)`")
                }
                if !ep.allOutputFilenames.isEmpty {
                    let files = ep.allOutputFilenames.map { "`\(escapeMarkdownInline($0))`" }.joined(separator: ", ")
                    lines.append("- **Outputs:** \(files)")
                }
                if let fontState = ep.fontPortabilityState {
                    lines.append("- **Font Portability:** \(fontState.title)")
                }
                if let report = ep.verificationReport {
                    lines.append("- **Verification Summary:** \(escapeMarkdownInline(report.summary))")
                    for check in report.checks where check.outcome != .skipped {
                        lines.append("  - [\(check.outcome.title)] **\(check.kind.title):** \(escapeMarkdownInline(check.summary))")
                    }
                    if let audio = report.audioQC {
                        lines.append("- **Audio QC (Read-Only):** \(escapeMarkdownInline(audio.compactMetricsLabel))")
                        for diag in audio.layoutDiagnostics {
                            lines.append("  - Layout: \(escapeMarkdownInline(diag))")
                        }
                    }
                }
                for reason in ep.skippedOrFailedReasons {
                    lines.append("- **Reason:** \(escapeMarkdownInline(reason))")
                }
                for note in ep.notes {
                    lines.append("- \(escapeMarkdownInline(note))")
                }
            }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Encodes `SeasonReleaseReport` into deterministic, sorted-key, pretty-printed UTF-8 JSON (`schemaVersion: 1`).
    public static func renderJSONData(_ report: SeasonReleaseReport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(report)
    }

    public static func renderJSONString(_ report: SeasonReleaseReport) throws -> String {
        let data = try renderJSONData(report)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// Escapes Markdown table cell delimiters, backslashes, backticks, and line breaks cleanly.
    public static func escapeMarkdownCell(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escapeMarkdownInline(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Safe suggested filename for `NSSavePanel` (`<season>_release_report.md` or `.json`).
    public static func suggestedFilename(seasonTitle: String, fileExtension: String) -> String {
        let safeBase = ExportFilenameTemplate.sanitizeFilenameComponent(seasonTitle)
        let stem = safeBase.isEmpty ? "season" : safeBase
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        return "\(stem)_release_report.\(ext.isEmpty ? "md" : ext)"
    }
}

import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 19s Unified Pre-Export & Karaoke QC Runner + Card

/// 19z: what the gate knows about the payload on screen. Export waits until the report is about exactly that payload.
struct PreExportQCGate: Equatable {
    enum Phase: Equatable {
        case notChecked
        case running
        case checked
        /// The check itself ended with an error, so nothing is known about the payload.
        case failed(String)
    }

    /// Everything that a report depends on.
    struct Key: Equatable {
        var revision: UInt64?
        var offsetMs: Int
        var scriptHash: Int
        var usesASSRendering: Bool
        var requiresAttachedFonts: Bool
        var fontPaths: [String]
    }

    private(set) var phase = Phase.notChecked
    private(set) var report = PreExportQCReport()
    private(set) var checkedKey: Key?
    /// The user lets the export run in spite of the errors on screen, or of a check that failed.
    var isOverridden = false

    /// The payload is about to change. The last report stays on screen, but it opens nothing.
    mutating func invalidate() { phase = .notChecked }

    mutating func start() { phase = .running }

    mutating func finish(_ report: PreExportQCReport, for key: Key?) {
        // An override is for the issues that the user saw.
        if !report.hasErrors || Set(report.issues.map(\.id)) != Set(self.report.issues.map(\.id)) || isFailed { isOverridden = false }
        (self.report, checkedKey, phase) = (report, key, .checked)
    }

    /// - Parameter key: Nil when there was no payload to check, because it could not be made.
    mutating func fail(_ message: String, for key: Key?) {
        if phase != .failed(message) { isOverridden = false }
        (report, checkedKey, phase) = (PreExportQCReport(), key, .failed(message))
    }

    /// - Parameter key: Of the payload that an export would write now. Nil while it is being made.
    func allowsExport(of key: Key?) -> Bool {
        guard checkedKey == key else { return false }
        return switch phase {
        case .notChecked, .running: false
        case .checked: key != nil && (!report.hasErrors || isOverridden)
        case .failed: isOverridden
        }
    }

    private var isFailed: Bool { if case .failed = phase { true } else { false } }
}

/// Off-`@MainActor` runner feeding `PsychoFrameTools.inspectASS(..., allowSystemFontFallback: false)`
/// into `PreExportQCEngine.analyze(_:)`.
nonisolated enum PreExportQCRunner: Sendable {
    @concurrent
    static func evaluate(
        cues: [PreExportQCCueInput],
        assScript: String?,
        importedKaraokeBlocks: [ImportedKaraokeBlock],
        globalTimingOffsetMs: Int,
        canvasWidth: Int,
        canvasHeight: Int,
        fontPaths: [String],
        requireSelfContainedFonts: Bool,
        runStrictFontPass: Bool = true
    ) async throws -> PreExportQCReport {
        var strictSamples: [RenderedInspectionSampleInput]? = nil
        if runStrictFontPass, let assScript, !assScript.isEmpty {
            // One sample for each pair of a style and a font, however many events the script has.
            guard let probe = PreExportFontProbe(ass: assScript) else { throw CancellationError() }
            strictSamples = probe.samples.isEmpty ? [] : try await RenderedSubtitleQCEngine.collectSamplesWithPsychoFrame(
                script: probe.script,
                canvasWidth: canvasWidth,
                canvasHeight: canvasHeight,
                fontSources: RenderedSubtitleQCEngine.loadFontSources(from: fontPaths),
                times: .timestamps(probe.samples.map { RationalTime(rawPTS: Int64($0.probeMs), timebase: Rational(1, 1_000)) }),
                allowSystemFontFallback: false
            ).map { sample in
                var sample = sample
                sample.timestampMs = probe.shownMs(atProbeMs: sample.timestampMs)
                return sample
            }
        }
        let input = PreExportQCInput(
            cues: cues,
            assScript: assScript,
            importedKaraokeBlocks: importedKaraokeBlocks,
            globalTimingOffsetMs: globalTimingOffsetMs,
            strictFontPassSamples: strictSamples,
            requireSelfContainedFonts: requireSelfContainedFonts
        )
        let report = PreExportQCEngine.analyze(input)
        if report.wasCancelled { throw CancellationError() }
        return report
    }
}

/// Compact, collapsible Pre-Export & Karaoke QC Gate card mounted inside `ExportSheetView`.
/// Warnings allow proceeding immediately; errors clearly explain what to fix with one-click jump/fix
/// actions and an explicit safe override toggle.
struct PreExportQCGateCard: View {
    @Binding var gate: PreExportQCGate
    let isExporting: Bool
    @Binding var isExpanded: Bool
    let onAction: (PreExportQCFixAction) -> Void

    private var report: PreExportQCReport { gate.report }
    private var isScanning: Bool { gate.phase == .running || gate.phase == .notChecked }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let errCount = report.errorCount
        let warnCount = report.warningCount
        let infoCount = report.infoCount

        VStack(alignment: .leading, spacing: Space.sm) {
            OnboardingInlineTipView(
                tip: OnboardingTips.preExportQCGate,
                guideChapter: .preExportQCArchivesBackups
            )
            if case .failed(let message) = gate.phase {
                failedRow(message)
            } else if report.isClean && gate.phase == .checked {
                HStack(spacing: Space.sm) {
                    StatusBadge(
                        title: "Pre-Export & Karaoke QC Passed",
                        symbol: "checkmark.shield.fill",
                        tone: .ready
                    )
                    Text(report.fontCheckRan
                         ? "Karaoke budget, libass parity, strict font attachments, speakers, and timestamps are clean."
                         : "Karaoke parity, speakers, and timestamps look clean.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: Space.xs)
                    infoPopover
                }
            } else {
                FullRowDisclosure(
                    "Pre-Export & Karaoke QC Gate",
                    collapsedTitle: collapsedTitle(err: errCount, warn: warnCount, info: infoCount),
                    help: "Expand or collapse Karaoke libass parity, strict font attachment, speaker tag, and timestamp QC checks",
                    isExpanded: $isExpanded
                ) {
                    HStack(spacing: Space.sm) {
                        if isScanning {
                            ProgressView()
                                .controlSize(.small)
                            Text(gate.phase == .notChecked ? "Waiting for the export preview…" : "Checking the export…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if errCount > 0 {
                            StatusBadge(
                                title: "\(errCount) \(errCount == 1 ? "Error" : "Errors")",
                                symbol: "exclamationmark.octagon.fill",
                                tone: .error
                            )
                        }
                        if warnCount > 0 {
                            StatusBadge(
                                title: "\(warnCount) \(warnCount == 1 ? "Warning" : "Warnings")",
                                symbol: "exclamationmark.triangle.fill",
                                tone: .warning
                            )
                        }
                        if infoCount > 0 {
                            StatusBadge(
                                title: "\(infoCount) Info",
                                symbol: "info.circle.fill",
                                tone: .info
                            )
                        }
                        Spacer(minLength: Space.xs)
                        infoPopover
                    }

                    if !report.issues.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: Space.sm) {
                                ForEach(report.presentCategories) { category in
                                    let catIssues = report.issues(in: category)
                                    VStack(alignment: .leading, spacing: Space.xs) {
                                        Label("\(category.title) (\(catIssues.count))", systemImage: category.symbol)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)

                                        ForEach(catIssues) { issue in
                                            issueRow(issue)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 200)
                    }
                }

                if errCount > 0 {
                    HStack(spacing: Space.sm) {
                        Toggle(
                            "Override \(errCount) QC \(errCount == 1 ? "error" : "errors") and allow export anyway",
                            isOn: $gate.isOverridden
                        )
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .disabled(isExporting)
                        .help("Errors can cause broken rendering, missing fonts, or dropped lines in mpv/IINA. Fix them above or check this box to export anyway.")
                        Spacer(minLength: 0)
                    }
                    .padding(.top, Space.xs)
                }
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                errCount > 0 || isFailed ? Surface.danger.opacity(0.45)
                    : (warnCount > 0 ? Surface.warning.opacity(0.45) : Surface.hairline),
                lineWidth: 1
            )
        )
    }

    private var isFailed: Bool { if case .failed = gate.phase { true } else { false } }

    private func failedRow(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                StatusBadge(title: "Pre-Export & Karaoke QC Failed", symbol: "exclamationmark.octagon.fill", tone: .error)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(message)
                Spacer(minLength: Space.xs)
                infoPopover
            }
            Toggle("Export without this check", isOn: $gate.isOverridden)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(isExporting)
                .help("The check could not run, so nobody knows whether fonts or lines are missing. Change a setting above to run it again, or check this box to export anyway.")
        }
    }

    private func collapsedTitle(err: Int, warn: Int, info: Int) -> String {
        if isScanning && report.issues.isEmpty {
            return gate.phase == .notChecked ? "Pre-Export & Karaoke QC — Not Checked Yet" : "Pre-Export & Karaoke QC — Checking payload…"
        }
        var parts: [String] = []
        if err > 0 { parts.append("\(err) \(err == 1 ? "Error" : "Errors")") }
        if warn > 0 { parts.append("\(warn) \(warn == 1 ? "Warning" : "Warnings")") }
        if info > 0 { parts.append("\(info) Info") }
        return "Pre-Export & Karaoke QC — " + parts.joined(separator: " · ")
    }

    private var infoPopover: some View {
        InfoPopoverButton(
            title: "Pre-Export & Karaoke QC Gate",
            message: "Audits the active export payload before writing:\n\n• Karaoke & libass parity: a warning above 1,500 events for one line and an error above 5,000, \\blur <= 10, zero animated vector \\clip(m …) inside \\t(…), strict font attachment check (allowSystemFontFallback: false), and non-handoff single-row karaoke overlaps.\n• Subtitle & metadata hygiene: empty or zero-duration cues, unresolved [Sxx] MOSS speaker tags, and out-of-order timestamps.\n\nWarnings never block export. Errors explain what to fix and provide a safe override toggle."
        )
    }

    private func issueRow(_ issue: PreExportQCIssue) -> some View {
        let tone = statusTone(for: issue.severity)
        return HStack(alignment: .center, spacing: Space.sm) {
            Image(systemName: issue.severity.symbol)
                .font(.caption)
                .foregroundStyle(tone.foreground)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.xs) {
                    Text(issue.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let idx = issue.cueIndex {
                        Text("#\(idx)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    if let timecode = issue.timecodeLabel {
                        Text(timecode)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let measured = issue.measuredValue {
                        Text(measured)
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(tone.foreground)
                    }
                }
                Text(issue.detail)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(issue.fixHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: Space.xs)

            if let action = issue.action {
                Button(actionTitle(for: action)) {
                    onAction(action)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isExporting)
                .help(issue.fixHint)
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
    }

    private func statusTone(for severity: PreExportQCSeverity) -> StatusTone {
        switch severity {
        case .error: .error
        case .warning: .warning
        case .info: .info
        }
    }

    private func actionTitle(for action: PreExportQCFixAction) -> String {
        switch action {
        case .jumpToCue: "Jump to Line"
        case .openSpeakerMapping: "Map Speakers…"
        case .openFontPortability: "Font Portability…"
        case .openKaraokeWorkspace: "Open Karaoke"
        }
    }
}

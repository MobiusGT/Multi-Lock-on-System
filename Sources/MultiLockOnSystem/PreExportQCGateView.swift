import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 19s Unified Pre-Export & Karaoke QC Runner + Card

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
    ) async -> PreExportQCReport {
        var strictSamples: [RenderedInspectionSampleInput]? = nil
        if runStrictFontPass, let assScript, !assScript.isEmpty {
            let sources = RenderedSubtitleQCEngine.loadFontSources(from: fontPaths)
            strictSamples = try? await RenderedSubtitleQCEngine.collectSamplesWithPsychoFrame(
                script: assScript,
                canvasWidth: canvasWidth,
                canvasHeight: canvasHeight,
                fontSources: sources,
                times: .midpoints,
                allowSystemFontFallback: false
            )
            if Task.isCancelled { return PreExportQCReport() }
        }
        let input = PreExportQCInput(
            cues: cues,
            assScript: assScript,
            importedKaraokeBlocks: importedKaraokeBlocks,
            globalTimingOffsetMs: globalTimingOffsetMs,
            strictFontPassSamples: strictSamples,
            requireSelfContainedFonts: requireSelfContainedFonts
        )
        return PreExportQCEngine.analyze(input)
    }
}

/// Compact, collapsible Pre-Export & Karaoke QC Gate card mounted inside `ExportSheetView`.
/// Warnings allow proceeding immediately; errors clearly explain what to fix with one-click jump/fix
/// actions and an explicit safe override toggle.
struct PreExportQCGateCard: View {
    let report: PreExportQCReport
    let isScanning: Bool
    let isExporting: Bool
    @Binding var isExpanded: Bool
    @Binding var allowOverrideErrors: Bool
    let onAction: (PreExportQCFixAction) -> Void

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
            if report.isClean && !isScanning {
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
                            Text("Verifying strict font attachments…")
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
                            isOn: $allowOverrideErrors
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
                errCount > 0 ? Surface.danger.opacity(0.45)
                    : (warnCount > 0 ? Surface.warning.opacity(0.45) : Surface.hairline),
                lineWidth: 1
            )
        )
    }

    private func collapsedTitle(err: Int, warn: Int, info: Int) -> String {
        if isScanning && report.isClean {
            return "Pre-Export & Karaoke QC — Checking payload…"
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
            message: "Audits the active export payload before writing:\n\n• Karaoke & libass parity: <= 600 events/line, \\blur <= 10, zero animated vector \\clip(m …) inside \\t(…), strict font attachment check (allowSystemFontFallback: false), and non-handoff single-row karaoke overlaps.\n• Subtitle & metadata hygiene: empty or zero-duration cues, unresolved [Sxx] MOSS speaker tags, and out-of-order timestamps.\n\nWarnings never block export. Errors explain what to fix and provide a safe override toggle."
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

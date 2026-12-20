import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-15b-2 Season Auto-Master Sheet

/// Calm `4 pt`-grid Season Auto-Master sheet supporting:
/// - 3 Mastering Policies (`.draft`, `.standard`, `.strict`)
/// - Zero-side-effect Season Dry Run with estimated bytes vs. free space and season-wide collision detection
/// - Sequential off-main Auto-Master queue with Post-Dry-Run Revalidation, Stop/Resume, Retry Failed Episodes,
///   thermal/Low Power pacing, and distinct Verified / Exported (Unverified) / Skipped / Failed reporting.
struct SeasonAutoMasterSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @Bindable var session: SeasonAutoMasterSession

    @State private var showOptionsDisclosure = false
    @State private var showDryRunDetails = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Space.xl)
                .padding(.vertical, Space.lg)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    policyAndControlsCard

                    if let error = session.errorMessage {
                        InlineBanner(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Auto-Master Issue",
                            detail: error,
                            tone: .error,
                            actionTitle: "Re-run Dry Run",
                            actionHelp: "Recompute the zero-side-effect Season Dry Run"
                        ) {
                            model.refreshSeasonAutoMasterDryRun()
                        }
                    }

                    if let notice = session.reportExportNotice {
                        InlineBanner(
                            symbol: "checkmark.circle.fill",
                            title: "Release Report Exported",
                            detail: notice,
                            tone: .ready,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss release report confirmation"
                        ) {
                            session.reportExportNotice = nil
                        }
                    }

                    if let thermalBanner = session.thermalStatusBanner {
                        thermalStatusCard(thermalBanner)
                    }

                    if session.isRunning {
                        liveProgressCard
                    }

                    if let summary = session.runSummary {
                        runSummaryCard(summary)
                    }

                    dryRunCard
                }
                .padding(Space.xl)
            }

            Divider()
            footer
                .padding(.horizontal, Space.xl)
                .padding(.vertical, Space.md)
        }
        .frame(width: LayoutMetric.sheetWide, height: 616) // grid: ok modal sheet proportion
        .noInitialFocus()
        .interactiveDismissDisabled(session.isRunning)
        .onChange(of: session.config) { _, _ in
            if !session.isRunning {
                model.refreshSeasonAutoMasterDryRun()
            }
        }
        .onDisappear {
            if !session.isRunning {
                session.dryRunTask?.cancel()
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.xs) {
                    Text("Season Auto-Master")
                        .font(.title3.weight(.semibold))
                    InfoPopoverButton(
                        title: "Season Auto-Master Queue",
                        message: "Deterministic unattended batch mastering for your season queue.\n\n• Dry Run writes zero files and zero history records while checking policy readiness, estimated disk usage, and season-wide filename/source collisions.\n• Before mastering each episode, Auto-Master revalidates its Mastering Fingerprint and skips any episode that changed since Dry Run.\n• Never runs AI (OCR, STT, QA, or LLMs) implicitly.\n• Monitors macOS thermal state and Low Power Mode between episodes."
                    )
                }
                Text("Deterministic local mastering, staged MKV verification, and thermal-aware batching.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.sm)
        }
    }

    // MARK: Policy & Options

    private var policyAndControlsCard: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                AdaptiveOptionPicker(
                    "Mastering Policy",
                    options: MasteringPolicy.allCases,
                    selection: $session.config.policy,
                    help: "Choose how strictly Auto-Master gates each episode before mastering"
                ) { $0.title }
                .pickerStyle(.segmented)
                .disabled(session.isRunning)

                Spacer(minLength: Space.sm)

                Button("Dry Run", systemImage: "checklist") {
                    model.refreshSeasonAutoMasterDryRun()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.isRunning || session.isBuildingDryRun)
                .help("Re-evaluate readiness, collisions, and disk space without writing any files")
            }

            Text(session.config.policy.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            FullRowDisclosure(
                "Outputs, Verification & Power Options",
                collapsedTitle: optionsCollapsedTitle,
                help: "Configure output formats, staged verification, optional Audio QC, and Low Power Mode pacing",
                isExpanded: $showOptionsDisclosure
            ) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.md) {
                        Toggle("ASS", isOn: $session.config.includeASS)
                        Toggle("SRT", isOn: $session.config.includeSRT)
                        Toggle("WebVTT", isOn: $session.config.includeVTT)
                        Toggle("Release Notes", isOn: $session.config.includeReleaseNotes)
                    }
                    .toggleStyle(.checkbox)

                    Divider()

                    Toggle("Dual Honorifics Tracks (eng + enm) when variants exist", isOn: $session.config.includeDualHonorifics)
                        .toggleStyle(.checkbox)
                        .help("Preserve intentional enm metadata for honorifics tracks alongside eng")

                    Toggle("Mux non-destructive .mkv masters", isOn: $session.config.includeMKVMux)
                        .toggleStyle(.checkbox)

                    if session.config.includeMKVMux {
                        Toggle("Verify staged MKV before promotion", isOn: $session.config.verifyStagedMKV)
                            .toggleStyle(.checkbox)
                            .padding(.leading, Space.xl)
                            .help("Verify streams, duration, subtitle flags, attachments, chapters, cue bounds, and libass renders before replacing any prior master")

                        if session.config.verifyStagedMKV {
                            Toggle("Include Read-Only Audio QC (EBU R128 / True Peak)", isOn: $session.config.includeAudioQC)
                                .toggleStyle(.checkbox)
                                .padding(.leading, Space.xl * 2)
                                .help("Measure LUFS, LRA, True Peak, and channel diagnostics on each staged MKV without altering audio")
                        }
                    }

                    Divider()

                    Toggle("Skip episodes that already have a current Verified Master", isOn: $session.config.skipAlreadyVerified)
                        .toggleStyle(.checkbox)

                    Toggle("Pause queue automatically when macOS Low Power Mode is active", isOn: $session.config.pauseOnLowPowerMode)
                        .toggleStyle(.checkbox)
                        .help("Thermal Critical always pauses automatically; Thermal Serious inserts a 15-second cool-down pause")

                    if session.config.policy == .strict {
                        Divider()
                        Toggle("Strict: Require Text Approval on low-confidence cues", isOn: $session.config.requireAllTextApprovedInStrict)
                            .toggleStyle(.checkbox)
                        Toggle("Strict: Require Timing Approval on low-confidence cues", isOn: $session.config.requireAllTimingApprovedInStrict)
                            .toggleStyle(.checkbox)
                    }

                    Divider()

                    HStack(spacing: Space.sm) {
                        Text(session.config.customDestinationDirectory?.path ?? "Destination: Beside each episode’s source video")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: Space.xs)
                        if session.config.customDestinationDirectory != nil {
                            Button("Use Source Folder") {
                                session.config.customDestinationDirectory = nil
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                        Button("Choose Folder…") {
                            pickDestinationFolder()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Write all mastered files into one shared folder (checked for season-wide filename collisions)")
                    }
                }
                .font(.caption)
                .disabled(session.isRunning)
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }

    private var optionsCollapsedTitle: String {
        var parts: [String] = []
        if session.config.includeASS { parts.append("ASS") }
        if session.config.includeSRT { parts.append("SRT") }
        if session.config.includeVTT { parts.append("VTT") }
        if session.config.includeMKVMux {
            parts.append(session.config.verifyStagedMKV ? "Verified MKV" : "MKV")
        }
        if session.config.includeAudioQC && session.config.includeMKVMux && session.config.verifyStagedMKV {
            parts.append("Audio QC")
        }
        return "Outputs & Options (\(parts.isEmpty ? "None" : parts.joined(separator: " · ")))"
    }

    // MARK: Thermal & Live Progress

    private func thermalStatusCard(_ message: String) -> some View {
        HStack(alignment: .center, spacing: Space.sm) {
            Image(systemName: session.isPausedForThermalOrBattery ? "thermometer.high" : "thermometer.medium")
                .foregroundStyle(Surface.warning)
                .accessibilityHidden(true)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.sm)
            if session.isPausedForThermalOrBattery {
                Button("Resume Anyway") {
                    model.resumeSeasonAutoMasterFromThermalPause()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Resume Auto-Master queue immediately")
            }
        }
        .padding(Space.md)
        .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.warning.opacity(0.45), lineWidth: 1)
        )
    }

    private var liveProgressCard: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text(session.currentEpisodeTitle.map { "\($0) (\(session.currentEpisodeIndex) of \(session.totalQueuedCount))" } ?? session.progressDetail)
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 0)
            }
            Text(session.progressDetail)
                .font(.caption)
                .foregroundStyle(.secondary)
            if session.totalQueuedCount > 0 {
                ProgressView(value: Double(session.currentEpisodeIndex), total: Double(session.totalQueuedCount))
            }
        }
        .padding(Space.md)
        .background(Surface.infoFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.info.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: Run Summary (Distinct 4-State Counts)

    private func runSummaryCard(_ summary: SeasonAutoMasterRunSummary) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text(summary.wasCancelled ? "Auto-Master Stopped (Partial Results)" : "Auto-Master Run Summary")
                    .font(.headline)
                Spacer(minLength: Space.xs)
                if !summary.failedJobIDs.isEmpty && !session.isRunning {
                    Button("Retry Failed Episodes (\(summary.failedCount))", systemImage: "arrow.clockwise") {
                        model.startSeasonAutoMaster(retryOnlyJobIDs: Set(summary.failedJobIDs))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Retry only the episodes that failed during this Auto-Master run")
                }
            }

            HStack(spacing: Space.sm) {
                StatusBadge(title: "\(summary.verifiedCount) Verified", symbol: "checkmark.seal.fill", tone: summary.verifiedCount > 0 ? .ready : .neutral)
                StatusBadge(title: "\(summary.exportedUnverifiedCount) Exported (Unverified)", symbol: "checkmark.circle.fill", tone: summary.exportedUnverifiedCount > 0 ? .info : .neutral)
                StatusBadge(title: "\(summary.skippedCount) Skipped", symbol: "arrow.uturn.right.circle", tone: summary.skippedCount > 0 ? .warning : .neutral)
                StatusBadge(title: "\(summary.failedCount) Failed", symbol: "xmark.octagon.fill", tone: summary.failedCount > 0 ? .error : .neutral)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(summary.results) { item in
                    HStack(alignment: .top, spacing: Space.sm) {
                        Image(systemName: item.outcome.symbol)
                            .foregroundStyle(outcomeTone(item.outcome).foreground)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: Space.xs) {
                                Text(item.episodeTitle)
                                    .font(.callout.weight(.medium))
                                StatusBadge(title: item.outcome.title, symbol: item.outcome.symbol, tone: outcomeTone(item.outcome))
                            }
                            Text(item.outcome.detailText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if !item.outputFilenames.isEmpty {
                                Text(item.outputFilenames.joined(separator: " · "))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Space.sm)
                    .background(Surface.cardHover, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                }
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }

    private func outcomeTone(_ outcome: SeasonAutoMasterEpisodeOutcome) -> StatusTone {
        switch outcome {
        case .verified: .ready
        case .exportedUnverified: .info
        case .skipped: .warning
        case .failed: .error
        }
    }

    // MARK: Season Dry Run Card

    @ViewBuilder
    private var dryRunCard: some View {
        if session.isBuildingDryRun && session.dryRunPlan == nil {
            HStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text("Evaluating zero-side-effect Season Dry Run…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        } else if let plan = session.dryRunPlan {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Text("Season Dry Run (Zero Files Written)")
                        .font(.headline)
                    Spacer(minLength: Space.xs)
                    StatusBadge(
                        title: "\(plan.willMasterCount) Will Master",
                        symbol: "checkmark.circle.fill",
                        tone: plan.willMasterCount > 0 ? .ready : .neutral
                    )
                    StatusBadge(
                        title: "\(plan.willSkipCount) Will Skip",
                        symbol: "arrow.uturn.right.circle",
                        tone: plan.willSkipCount > 0 ? .warning : .neutral
                    )
                }

                // Disk estimate vs free volume space
                HStack(spacing: Space.sm) {
                    let estText = ByteCountFormatter.string(fromByteCount: plan.totalEstimatedBytes, countStyle: .file)
                    let freeText = plan.destinationFreeBytes.map {
                        ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                    } ?? "Unknown"
                    Label("Estimated output: \(estText) · Free space: \(freeText)", systemImage: "internaldrive")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(plan.hasInsufficientDiskSpace ? Surface.danger : .secondary)
                    if plan.hasInsufficientDiskSpace {
                        StatusBadge(title: "Insufficient Disk Space", symbol: "exclamationmark.octagon.fill", tone: .error)
                    }
                }

                if !plan.collisions.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Label("\(plan.collisions.count) Season-Wide Filename / Source Collision\(plan.collisions.count == 1 ? "" : "s")", systemImage: "exclamationmark.octagon.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Surface.danger)
                        ForEach(plan.collisions) { collision in
                            Text("• \(collision.filename) (\(collision.involvedEpisodeTitles.joined(separator: ", ")))")
                                .font(.caption)
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Surface.dangerFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }

                FullRowDisclosure(
                    "Episode Plan (\(plan.episodes.count))",
                    collapsedTitle: "Episode Plan (\(plan.willMasterCount) master · \(plan.willSkipCount) skip)",
                    help: "Inspect per-episode Dry Run actions, resolved filenames, and skip reasons",
                    isExpanded: $showDryRunDetails
                ) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(plan.episodes) { ep in
                            HStack(alignment: .top, spacing: Space.sm) {
                                Image(systemName: ep.action.isWillMaster ? "checkmark.circle.fill" : "arrow.uturn.right.circle")
                                    .foregroundStyle(ep.action.isWillMaster ? Surface.success : Surface.warning)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: Space.xs) {
                                        Text(ep.episodeTitle)
                                            .font(.callout.weight(.medium))
                                        Text(ep.presetName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Spacer(minLength: Space.xs)
                                        Text(ByteCountFormatter.string(fromByteCount: ep.estimatedOutputBytes, countStyle: .file))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    if ep.action.isWillMaster {
                                        Text(ep.resolvedFilenames.joined(separator: " · "))
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .truncationMode(.middle)
                                    } else {
                                        Text(ep.action.skipReasons.joined(separator: " "))
                                            .font(.caption)
                                            .foregroundStyle(Surface.warning)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(Space.sm)
                            .background(Surface.cardHover, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        }
                    }
                }
            }
            .padding(Space.md)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: Space.sm) {
            Button(session.isRunning ? "Running…" : "Close") {
                model.closeSeasonAutoMaster()
                dismiss()
            }
            .disabled(session.isRunning)
            .keyboardShortcut(.cancelAction)
            .help("Close Season Auto-Master (Escape)")

            Spacer()

            if !session.isRunning {
                Menu {
                    Button("Markdown (.md)…", systemImage: "doc.richtext") {
                        model.exportSeasonReleaseReport(format: .markdown, fromAutoMasterSession: session)
                    }
                    Button("JSON (.json)…", systemImage: "curlybraces") {
                        model.exportSeasonReleaseReport(format: .json, fromAutoMasterSession: session)
                    }
                } label: {
                    Label("Export Release Report…", systemImage: "square.and.arrow.up")
                }
                .menuStyle(.borderedButton)
                .disabled(session.runSummary == nil && session.dryRunPlan == nil)
                .help("Export multi-episode release documentation as human-readable Markdown or versioned JSON")
                .accessibilityLabel("Export Season Release Report")
            }

            if session.isRunning {
                Button("Stop Queue", role: .destructive) {
                    model.stopSeasonAutoMaster()
                }
                .buttonStyle(.bordered)
                .help("Stop cleanly after cancelling any in-flight staged MKV while keeping completed episodes")
            } else {
                let canRun = (session.dryRunPlan?.willMasterCount ?? 0) > 0
                    && session.dryRunPlan?.hasInsufficientDiskSpace != true
                    && !session.isBuildingDryRun
                Button("Start Auto-Master (\(session.dryRunPlan?.willMasterCount ?? 0))") {
                    model.startSeasonAutoMaster()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canRun)
                .help("Master and verify every eligible episode sequentially with Post-Dry-Run Revalidation")
            }
        }
    }

    private func pickDestinationFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Season Output Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            session.config.customDestinationDirectory = url
        }
    }
}

import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19p 30-Second Vocal Separation Shootout Sheet

struct VocalSeparationShootoutSheetView: View {
    let request: VocalShootoutRequest
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    @State private var controller = VocalShootoutController()
    @State private var appliedModelNotice: String? = nil

    private var maxStartSeconds: Double {
        guard let uid = request.jobUID, let job = model.fetchJob(uid: uid), job.durationSeconds > 35 else {
            return 600
        }
        return max(0, job.durationSeconds - controller.durationSeconds)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
                .padding(Space.lg)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    setupCard

                    if let error = controller.errorMessage {
                        InlineBanner(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Vocal Shootout Error",
                            detail: error,
                            tone: .error,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss this error message"
                        ) {
                            controller.cancelRun()
                        }
                    }

                    if let appliedModelNotice {
                        InlineBanner(
                            symbol: "checkmark.circle.fill",
                            title: "Karaoke Pipeline Updated",
                            detail: appliedModelNotice,
                            tone: .ready,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss this confirmation"
                        ) {
                            self.appliedModelNotice = nil
                        }
                    }

                    if controller.isRunning {
                        progressCard
                    }

                    if let report = controller.report {
                        auditionCard(report)
                        resultsCard(report)
                    }
                }
                .padding(Space.lg)
            }

            Divider()
            footerBar
                .padding(Space.lg)
        }
        .frame(minWidth: 820, idealWidth: 920, minHeight: 600, idealHeight: 720)
        .noInitialFocus()
        .onAppear {
            controller.audioOwnership = model.audioOwnership
            controller.startSeconds = Double(request.defaultStartMs) / 1000.0
        }
        .onDisappear {
            controller.cancelRun()
            controller.stopAudition()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("30-Second Vocal Separation Shootout")
                    .font(.title3.weight(.semibold))
                Text("Benchmark native Core ML SubRoformer alongside MLX separators on \(request.title), with single-model memory teardown and instant A/B audition.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            InfoPopoverButton(
                title: "Shootout Telemetry & A/B Audition",
                message: "• Elapsed Time: Wall-clock separation runtime on the clip window.\n• Peak RSS / Peak Metal: Process resident memory and MLX Metal peak allocation (models unload sequentially between entries).\n• Dry / Residual RMS & SNR: Loudness of the extracted vocals vs. removed accompaniment, plus Dry-to-Residual SNR and clipping count.\n• Instant A/B Audition: Switch between Raw Mix and any isolated model mid-playback at the exact same timestamp."
            )
        }
    }

    // MARK: - Setup Card

    private var setupCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Clip Window & Models")
                        .font(.headline)
                    Text("Each separator runs one at a time and releases unified memory before the next model loads.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                    GridRow {
                        Text("Start Offset")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        HStack(spacing: Space.sm) {
                            Slider(value: $controller.startSeconds, in: 0...max(30, maxStartSeconds), step: 1)
                                .frame(maxWidth: 280)
                                .disabled(controller.isRunning)
                            Text(SRTExporter.formatTimestamp(Int((controller.startSeconds * 1000).rounded())))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    GridRow {
                        Text("Clip Length")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        HStack(spacing: Space.sm) {
                            Stepper(value: $controller.durationSeconds, in: 5...60, step: 5) {
                                Text("\(Int(controller.durationSeconds)) seconds")
                                    .font(.callout.monospacedDigit())
                            }
                            .disabled(controller.isRunning)
                            Text("(default 30 s)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    GridRow {
                        Text("Stage 2 De-Reverb")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Toggle("Apply BS-RoFormer De-Reverb after each separator", isOn: $controller.applyDereverb)
                            .toggleStyle(.checkbox)
                            .disabled(controller.isRunning)
                            .help("Runs mobiusNT/dereverb-bs-roformer-mlx after unloading each vocal separator")
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Candidate Separators (select 1 or more)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(KaraokeVocalIsolationModel.allCases.filter { $0 != .rawMix }) { sepModel in
                        let repo = sepModel.repository ?? ""
                        let isInstalled = model.modelCache.isModelVerified(repoID: repo)
                        let isCoreML = sepModel == .fourStems
                        Toggle(isOn: Binding(
                            get: { controller.selectedModels.contains(sepModel) },
                            set: { _ in controller.toggleModel(sepModel) }
                        )) {
                            HStack(spacing: Space.sm) {
                                Text(sepModel.title)
                                    .font(.callout)
                                StatusBadge(
                                    title: isCoreML ? "Core ML" : "MLX",
                                    symbol: isCoreML ? "cpu.fill" : "sparkles",
                                    tone: isCoreML ? .ready : .info
                                )
                                StatusBadge(
                                    title: isInstalled ? "Downloaded" : "Not Downloaded",
                                    symbol: isInstalled ? "checkmark.circle.fill" : "arrow.down.circle",
                                    tone: isInstalled ? .ready : .warning
                                )
                                Text(repo)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(controller.isRunning)
                    }
                }
            }
        }
    }

    // MARK: - Progress Card

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                Text(controller.progressMessage.isEmpty ? "Running vocal shootout…" : controller.progressMessage)
                    .font(.callout)
                Spacer()
                Button("Stop", role: .cancel) {
                    controller.cancelRun()
                }
                .controlSize(.small)
                .help("Cancel the shootout immediately")
            }
            ProgressView(value: controller.progressFraction, total: 1.0)
        }
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }

    // MARK: - Instant A/B Audio Audition

    private func auditionCard(_ report: VocalShootoutReport) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Text("Instant A/B Audio Audition")
                        .font(.headline)
                    Spacer()
                    Text("\(formatClock(controller.playbackTime)) / \(formatClock(max(controller.playbackDuration, report.durationSeconds)))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                WrappingRow(spacing: Space.sm) {
                    auditionPill(title: "Raw Mix", source: .raw)
                    ForEach(report.completedEntries) { entry in
                        auditionPill(title: entry.label, source: .entry(entry.id))
                    }
                }

                HStack(spacing: Space.md) {
                    Button {
                        controller.togglePlayback()
                    } label: {
                        Label(controller.isPlaying ? "Pause" : "Play", systemImage: controller.isPlaying ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Play or pause the currently selected A/B audio source")

                    Slider(
                        value: Binding(
                            get: { controller.playbackTime },
                            set: { controller.seek(to: $0) }
                        ),
                        in: 0...max(1.0, controller.playbackDuration > 0 ? controller.playbackDuration : report.durationSeconds)
                    )
                }
            }
        }
    }

    private func auditionPill(title: String, source: VocalShootoutController.AuditionSource) -> some View {
        let isActive = controller.activeAudition == source
        return Button {
            controller.selectAudition(source, autoPlay: true)
        } label: {
            Label(title, systemImage: isActive && controller.isPlaying ? "waveform" : "speaker.wave.2")
        }
        .buttonStyle(.bordered)
        .tint(isActive ? Palette.accent : nil)
        .controlSize(.small)
        .help("Switch A/B audition instantaneously to \(title) at the current playback position")
    }

    // MARK: - Benchmark Results Card

    private func resultsCard(_ report: VocalShootoutReport) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Text("Benchmark Metrics")
                        .font(.headline)
                    Text(String(format: "%.1f s clip · %d Hz", report.durationSeconds, report.sampleRate))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                ForEach(report.entries) { entry in
                    VStack(alignment: .leading, spacing: Space.sm) {
                        HStack(alignment: .center, spacing: Space.sm) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                WrappingRow(spacing: Space.xs) {
                                    Text(entry.label)
                                        .font(.callout.weight(.semibold))
                                    StatusBadge(
                                        title: entry.runtimeBadge,
                                        symbol: entry.usedNativeCoreML ? "cpu.fill" : "sparkles",
                                        tone: entry.usedNativeCoreML ? .ready : .info
                                    )
                                    if entry.isOK && entry.id == report.fastestEntryID && report.completedEntries.count > 1 {
                                        StatusBadge(title: "Fastest", symbol: "bolt.fill", tone: .ready)
                                    }
                                    if entry.isOK && entry.id == report.highestSNREntryID && report.completedEntries.count > 1 {
                                        StatusBadge(title: "Highest SNR", symbol: "waveform.path.ecg", tone: .info)
                                    }
                                    if !entry.isOK {
                                        StatusBadge(title: "Error", symbol: "exclamationmark.triangle.fill", tone: .error)
                                    }
                                }
                                if let err = entry.error {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundStyle(Surface.danger)
                                }
                            }

                            Spacer()

                            if entry.isOK {
                                Button("Listen") {
                                    controller.selectAudition(.entry(entry.id), autoPlay: true)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Audition \(entry.label) isolated vocals")

                                if let vocalModel = entry.vocalModel {
                                    Button("Use in Karaoke Pipeline") {
                                        model.subReviewTools.pipeline.update("Use \(entry.label)", undoManager: undoManager) { cfg in
                                            cfg.vocalIsolation = vocalModel
                                            cfg.dereverb = entry.dereverbModel
                                        }
                                        appliedModelNotice = "Karaoke Pipeline now uses \(entry.label)."
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .help("Set \(entry.label) as your active Karaoke Pipeline vocal separator")
                                }
                            }
                        }

                        if entry.isOK {
                            HStack(spacing: Space.md) {
                                metricCell(label: "Elapsed", value: entry.formattedElapsed)
                                metricCell(label: "Peak RSS", value: entry.formattedPeakRSS)
                                metricCell(label: "Peak Metal", value: entry.formattedPeakMetal)
                                metricCell(label: "Dry RMS", value: entry.formattedDryRMS)
                                metricCell(label: "Residual RMS", value: entry.formattedResidualRMS)
                                metricCell(label: "Dry/Res SNR", value: entry.formattedSNR)
                                metricCell(label: "Retention", value: entry.formattedRetention)
                                if let clips = entry.metrics?.clippingSampleCount, clips > 0 {
                                    StatusBadge(title: "\(clips) clipped", symbol: "exclamationmark.triangle", tone: .warning)
                                }
                            }
                        }
                    }
                    .padding(Space.sm)
                    .background(
                        controller.activeAudition == .entry(entry.id) ? Surface.infoFill : Surface.card,
                        in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .strokeBorder(Surface.hairline, lineWidth: 1)
                    )
                }
            }
        }
    }

    private func metricCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { // grid: ok compact metric stack
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .frame(minWidth: 72, alignment: .leading)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: Space.sm) {
            Button("Close") {
                controller.cancelRun()
                controller.stopAudition()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button(controller.report == nil ? "Run 30s Shootout" : "Re-Run Shootout") {
                controller.startShootout(request: request, appModel: model)
            }
            .buttonStyle(.borderedProminent)
            .disabled(controller.isRunning || controller.selectedModels.isEmpty)
            .help("Benchmark selected vocal separators sequentially on the chosen clip window")
        }
    }

    private func formatClock(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }
}

import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19p Capture & Queue Unified 1 -> 3.5 Stage Stepper, EWMA ETA, Pause-After-Stage & Orphan Cleanup

struct CaptureQueueStepperCard: View {
    @Environment(AppModel.self) private var model
    let job: ExtractionJob
    let knownJobUIDs: Set<UUID>

    var body: some View {
        let _ = model.cacheRevision
        let states = model.stageCacheStates(for: job)
        let manifest = model.stageCacheManifest(for: job)
        let pipeline = model.capturePipeline
        let isRunningThisJob = model.isExtracting && model.extractionJobUID == job.uid
        let isJobBusy = model.isJobBusyForCacheCleanup(job.uid)
        let activeStage = isRunningThisJob ? model.activeRunningStage : nil
        let stepper = CapturePipelineStepperModel.build(
            stageStates: states,
            manifest: manifest,
            activeStage: activeStage,
            activeFraction: isRunningThisJob ? model.extractionProgressFraction : 0,
            pausedAfterStage: pipeline.pausedAfterStageByJob[job.uid],
            failedStage: pipeline.failedStageByJob[job.uid],
            stage3Completed: job.status == .completed && job.cueCount > 0
        )
        let orphanCount = pipeline.totalOrphanCount(for: job.uid)
        let orphanBytes = pipeline.totalOrphanBytes(for: job.uid)

        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                headerRow(stepper: stepper, isRunningThisJob: isRunningThisJob)
                stepperStrip(stepper: stepper)
                if !job.inputSourceKind.isBitmapSubtitle && !job.isOfflineSample {
                    FastVisionToggle(job: job)
                }
                if states.values.contains(.stale) || !job.staleStages.isEmpty {
                    PurgeStaleCacheButton(job: job)
                }
                OnboardingInlineTipView(
                    tip: OnboardingTips.capturePipelineStepper,
                    guideChapter: .captureAndQueue
                )

                if isRunningThisJob {
                    liveProgressRow(pipeline: pipeline)
                }

                if let notice = pipeline.lastCleanupNotice {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Surface.success)
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Dismiss") {
                            pipeline.dismissCleanupNotice()
                        }
                        .buttonStyle(.link)
                        .controlSize(.small)
                    }
                }

                actionFooterRow(
                    stepper: stepper,
                    states: states,
                    isRunningThisJob: isRunningThisJob,
                    isJobBusy: isJobBusy,
                    orphanCount: orphanCount,
                    orphanBytes: orphanBytes
                )
            }
        }
        .task(id: "\(job.uid.uuidString)-\(model.cacheRevision)-\(isJobBusy)") {
            guard !Task.isCancelled else { return }
            pipeline.scanOrphans(
                for: job.uid,
                stageStates: states,
                knownJobUIDs: knownJobUIDs,
                isJobBusy: isJobBusy,
                cache: model.stageCache
            )
        }
        .gridProbe("pipeline-stepper", area: "page")
    }

    // MARK: - Header

    @ViewBuilder
    private func headerRow(stepper: CapturePipelineStepperModel, isRunningThisJob: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text("Pipeline Progress (1 → 3.5)")
                .font(.headline)

            Text("\(stepper.completedCount) of \(stepper.enabledCount) stages done")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            InfoPopoverButton(
                title: "Unified 1 → 3.5 Pipeline Stepper",
                message: "Tracks Stage 1 (Cue Scan), Stage 1.5 (Audio STT), Stage 2 (Vision OCR), Stage 2.5 (Enrichment), Stage 3 (Cleanup), and Stage 3.5 (QA) with time remaining based on completed cues.\n\nPause saves completed work and releases the worker. Use Pause After Stage to let the active stage finish and checkpoint cleanly before pausing, then click Resume to continue from the next uncached stage without repeating completed work."
            )

            Spacer()

            if isRunningThisJob {
                StatusBadge(
                    title: model.capturePipeline.formattedETA,
                    symbol: "clock.arrow.circlepath",
                    tone: .info
                )
                .fixedSize()
            } else if let pausedStage = stepper.pausedAfterStage {
                StatusBadge(
                    title: "Paused after \(CapturePipelineStep(stage: pausedStage).badgeNumber)",
                    symbol: "pause.circle.fill",
                    tone: .warning
                )
                .fixedSize()
            }
        }
    }

    // MARK: - Horizontal 1 -> 3.5 Stepper Strip

    private func stepperStrip(stepper: CapturePipelineStepperModel) -> some View {
        HStack(spacing: Space.xs) {
            ForEach(Array(stepper.steps.enumerated()), id: \.element.id) { idx, item in
                stepChip(item)

                if idx < stepper.steps.count - 1 {
                    Rectangle()
                        .fill(item.state == .completed ? Surface.success : Surface.hairline)
                        .frame(height: 2)
                        .frame(minWidth: Space.sm, maxWidth: Space.md)
                }
            }
        }
    }

    private func stepChip(_ item: CapturePipelineStepItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let borderColor: Color = switch item.state {
        case .running: Palette.accent
        case .completed: Surface.success
        case .paused, .stale: Surface.warning
        case .failed: Surface.danger
        case .pending, .disabled: Surface.hairline
        }
        let iconColor: Color = switch item.state {
        case .running: Palette.accentText
        case .completed: Surface.success
        case .paused, .stale: Surface.warning
        case .failed: Surface.danger
        case .pending, .disabled: .secondary
        }

        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Image(systemName: item.state.symbol)
                    .font(.caption)
                    .foregroundStyle(iconColor)
                Text(item.step.badgeNumber)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(item.state == .disabled ? .secondary : .primary)
                Spacer(minLength: 0)
            }
            Text(item.step == .stage2 && item.state == .disabled ? "Skipped" : item.step.shortTitle)
                .font(.caption2)
                .foregroundStyle(item.state == .disabled ? .tertiary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.state == .running ? Surface.infoFill : Surface.card, in: shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: item.state == .running ? 2 : 1))
        .opacity(item.state == .disabled ? 0.6 : 1.0)
        .help("\(item.step.fullTitle) — \(item.detail)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.step.fullTitle), \(item.state.label)")
    }

    // MARK: - Live Progress + EWMA ETA

    private func liveProgressRow(pipeline: CaptureQueuePipelineController) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Text(model.extractionProgressText.isEmpty ? "Running…" : model.extractionProgressText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                Text(String(format: "%.0f%%", min(100, max(0, model.extractionProgressFraction * 100))))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: model.extractionProgressFraction, total: 1.0)
                .progressViewStyle(.linear)
        }
    }

    // MARK: - Actions: Pause After Stage, Resume, Orphan Cleanup

    private func actionFooterRow(
        stepper: CapturePipelineStepperModel,
        states: [PipelineStage: StageCacheState],
        isRunningThisJob: Bool,
        isJobBusy: Bool,
        orphanCount: Int,
        orphanBytes: Int64
    ) -> some View {
        let pipeline = model.capturePipeline
        let isOfflineSample = job.isOfflineSample
        return WrappingRow(spacing: Space.sm) {
            if isRunningThisJob {
                Button("Pause", systemImage: "pause.fill") { model.pauseExtraction() }
                    .help("Stop now and keep checkpointed cues for Resume")
            }
            if model.isBatchRunning {
                Button(
                    pipeline.pauseAfterCurrentStage ? "Pausing After Stage…" : "Pause After Stage",
                    systemImage: pipeline.pauseAfterCurrentStage ? "pause.circle.fill" : "pause.circle"
                ) {
                    if pipeline.pauseAfterCurrentStage {
                        pipeline.cancelPauseAfterCurrentStage()
                    } else {
                        pipeline.requestPauseAfterCurrentStage()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Finish and cache the active stage cleanly, then pause before starting the next stage")
            } else if isRunningThisJob {
                StatusBadge(
                    title: "Running stage…",
                    symbol: "arrow.trianglehead.2.clockwise",
                    tone: .info
                )
                .fixedSize()
            } else if pipeline.pausedDuringStage[job.uid] != nil {
                Button("Resume", systemImage: "play.fill") { model.resumeJobFromLastCompletedStage(for: job.uid) }
                    .buttonStyle(.borderedProminent)
                    .disabled(isOfflineSample || model.isExtracting)
            } else if stepper.canResume {
                Button(stepper.resumeActionTitle, systemImage: "play.circle.fill") {
                    model.resumeJobFromLastCompletedStage(for: job.uid)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isOfflineSample || model.isExtracting || model.isBatchRunning)
                .help(
                    isOfflineSample
                        ? "Offline sample episodes include seeded cues for review and cannot run extraction"
                        : "Reuse all completed cached stages and continue cleanly from the next pending or stale stage"
                )
            } else if stepper.nextResumeStage != nil {
                Button("Run Full Pipeline (1 → 3.5)", systemImage: "play.fill") {
                    model.startBatchQueue(jobUIDs: [job.uid], includeCompleted: true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isOfflineSample || model.isExtracting || model.isBatchRunning)
                .help(
                    isOfflineSample
                        ? "Offline sample episodes include seeded cues for review and cannot run extraction"
                        : "Run all enabled stages from Stage 1 through Stage 3.5 sequentially, reusing any valid cached outputs"
                )
            }

            if orphanCount > 0 {
                StatusBadge(
                    title: "\(orphanCount) orphan \(orphanCount == 1 ? "file" : "files") · \(ModelCacheScanner.formatByteCount(orphanBytes))",
                    symbol: "exclamationmark.triangle.fill",
                    tone: .warning
                )
                .fixedSize()

                Button(
                    pipeline.isCleaningOrphans ? "Cleaning…" : "Clean Orphan Cache",
                    systemImage: "sparkles"
                ) {
                    guard !model.isJobBusyForCacheCleanup(job.uid) else { return }
                    Task {
                        _ = await pipeline.cleanOrphans(
                            for: job.uid,
                            stageStates: states,
                            knownJobUIDs: knownJobUIDs,
                            isJobBusy: model.isJobBusyForCacheCleanup(job.uid),
                            cache: model.stageCache
                        )
                        model.cacheRevision &+= 1
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(pipeline.isCleaningOrphans || isJobBusy)
                .help("Remove stale partial files, leftover checkpoints of completed stages, and orphaned cache directories under Cache/ without touching Projects/ or exported subtitles")
            } else {
                Label("Cache clean", systemImage: "checkmark.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("No stale temporary files or orphaned stage checkpoints detected under Cache/")
            }
        }
    }
}

struct FastVisionToggle: View {
    @Environment(AppModel.self) private var model
    let job: ExtractionJob

    var body: some View {
        Toggle("Fast Mode (Skip Stage 2 OCR)", isOn: Binding(
            get: { job.fastVision }, set: { model.setFastVision($0, for: job) }
        ))
        .toggleStyle(.checkbox)
        .disabled(model.isJobBusyForCacheCleanup(job.uid))
        .help("Use Apple Vision text and flag uncertain lines. Turn off to run full OCR from the saved crops.")
    }
}

struct PurgeStaleCacheButton: View {
    @Environment(AppModel.self) private var model
    let job: ExtractionJob

    var body: some View {
        Button("Purge Stale Cache", systemImage: "trash") { model.purgeStaleCache(for: job) }
            .controlSize(.small)
            .disabled(model.isJobBusyForCacheCleanup(job.uid))
            .help("Remove this job’s cached artifacts and checkpoints. Keep project edits and source media.")
    }
}

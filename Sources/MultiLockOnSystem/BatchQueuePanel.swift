import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// S-027 Sequential Batch Queue header, live overall progress (`Job X of Y`),
/// rate-limit pause/resume controls, queue cleanup actions, and per-job reordering/retry cards.
struct BatchQueueSectionView: View {
    @Environment(AppModel.self) private var model
    let jobs: [ExtractionJob]
    let selectedJob: ExtractionJob?
    let onSelectJob: (ExtractionJob) -> Void

    private var pendingCount: Int {
        jobs.filter { !$0.isOfflineSample && ($0.status == .queued || $0.status == .pausedRateLimited || $0.status == .failed) }.count
    }

    private var completedCount: Int {
        jobs.filter { $0.status == .completed }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            batchHeaderBar

            if model.isBatchRunning {
                BatchLiveProgressCard()
            } else if model.isBatchPausedRateLimited {
                batchRateLimitedBanner
            }

            VStack(alignment: .leading, spacing: Space.sm) {
                ForEach(Array(jobs.enumerated()), id: \.element.uid) { idx, job in
                    BatchJobRowCard(
                        job: job,
                        position: idx + 1,
                        totalJobs: jobs.count,
                        isSelected: selectedJob?.uid == job.uid,
                        isBatchRunning: model.isBatchRunning,
                        onSelect: { onSelectJob(job) },
                        onMoveUp: { model.moveJobInQueue(uid: job.uid, offset: -1) },
                        onMoveDown: { model.moveJobInQueue(uid: job.uid, offset: 1) },
                        onRetry: { model.startBatchQueue(jobUIDs: [job.uid], includeCompleted: true) },
                        onToggleAutoExport: { model.toggleAutoExport(for: job.uid) },
                        onDelete: { model.deleteJob(uid: job.uid) }
                    )
                }
            }
        }
        .kitMotion(.gentle, value: model.isBatchRunning)
    }

    // MARK: - Batch Header Bar

    private var batchHeaderBar: some View {
        WrappingRow(spacing: Space.sm) {
            Text("Batch Queue")
                .font(.headline)

            Text("\(jobs.count) \(jobs.count == 1 ? "job" : "jobs") • \(completedCount) done • \(pendingCount) pending")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            InfoPopoverButton(
                title: "Sequential Batch Queue",
                message: "Processes queued episodes one at a time to protect Apple Silicon unified memory, releasing MLX/Metal buffers between stages and reusing valid per-stage caches.\n\nIf Gemini reaches a daily quota mid-batch, all finished episodes and completed contact sheets stay checkpointed on disk so Resume Batch picks up cleanly."
            )

            clearQueueButton
                .rowTrailing()

            if model.isBatchRunning {
                Button(
                    model.isBatchPausedAfterCurrent ? "Pausing After Current…" : "Pause After Current",
                    systemImage: "pause.circle"
                ) {
                    model.pauseBatchAfterCurrentJob()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isBatchPausedAfterCurrent)
                .help("Finish the active episode cleanly and pause before starting the next queued job")
                .rowTrailing()

                Button("Stop Batch", systemImage: "stop.fill") {
                    model.stopBatchQueue()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Stop the active job and batch queue immediately (Command-Period)")
                .rowTrailing()
            } else {
                if model.isBatchPausedRateLimited {
                    Button("Resume Batch", systemImage: "play.circle.fill") {
                        model.resumeBatchQueue()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Resume the remaining queued episodes from their last saved checkpoints")
                } else {
                    Button("Run Batch (\(pendingCount))", systemImage: "play.fill") {
                        model.startBatchQueue()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(pendingCount == 0 || model.isExtracting)
                    .help("Extract all pending jobs sequentially with resumable cache reuse")
                }

                Menu {
                    Button("Remove Completed Jobs (\(completedCount))") {
                        model.removeCompletedJobs()
                    }
                    .disabled(completedCount == 0)

                    Button("Remove Pending Jobs (\(pendingCount))", role: .destructive) {
                        model.removePendingJobs()
                    }
                    .disabled(pendingCount == 0)
                } label: {
                    Label("Clean Queue", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Remove completed or pending jobs from the Queue, with their subtitle lines. Videos and exported files stay.")
            }
        }
    }

    private var clearQueueButton: some View {
        let isBusy = model.isBatchRunning || model.isExtracting
        // The panel can list a search result. The button always empties the whole Queue.
        let count = model.fetchJobs().count
        return ClearContentsButton(
            "Clear Queue", isDisabled: isBusy || count == 0,
            help: isBusy ? "Stop the extraction before you clear the Queue" : "Remove every episode from the Queue",
            message: "This removes \(count == 1 ? "the episode" : "all \(count) episodes") with subtitles, edits, QC notes and caches. "
                + "Source videos and exported files stay. You can’t undo this."
        ) {
            model.clearQueue()
        }
    }

    private var batchRateLimitedBanner: some View {
        InlineBanner(
            symbol: "pause.circle.fill",
            title: "Batch Paused (Rate Limited)",
            detail: "Completed episodes and contact sheets are safely checkpointed on disk. Click Resume Batch when quota resets.",
            tone: .warning,
            actionTitle: "Resume Batch",
            actionHelp: "Resume sequential extraction from the remaining queued jobs"
        ) {
            model.resumeBatchQueue()
        }
    }
}

// MARK: - Batch Job Row Card

private struct BatchJobRowCard: View {
    @Environment(\.appearsActive) private var appearsActive

    let job: ExtractionJob
    let position: Int
    let totalJobs: Int
    let isSelected: Bool
    let isBatchRunning: Bool
    let onSelect: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onRetry: () -> Void
    let onToggleAutoExport: () -> Void
    let onDelete: () -> Void

    private var statusTone: StatusTone {
        switch job.status {
        case .completed: .ready
        case .extracting: .info
        case .pausedRateLimited: .warning
        case .failed: .error
        case .queued: .neutral
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let border: Color = isSelected
            ? (appearsActive ? Palette.accent : Surface.hairline)
            : Surface.hairline

        HStack(alignment: .center, spacing: Space.md) {
            Button(action: onSelect) {
                HStack(alignment: .center, spacing: Space.md) {
                    Text("\(position)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: Space.lg, alignment: .trailing)

                    Image(systemName: job.inputSourceKind.symbol)
                        .font(.title3)
                        .foregroundStyle(isSelected ? Palette.accentText : .secondary)
                        .frame(width: Space.xl)

                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                            Text(job.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if job.inputSourceKind.isBitmapSubtitle {
                                StatusBadge(
                                    title: job.inputSourceKind.badgeTitle,
                                    symbol: job.inputSourceKind.symbol,
                                    tone: .info
                                )
                            }

                            if job.autoExportOnCompletion {
                                StatusBadge(
                                    title: "Auto-Export",
                                    symbol: "square.and.arrow.up",
                                    tone: .neutral
                                )
                            }

                            Spacer(minLength: Space.sm)

                            StatusBadge(
                                title: job.status.title,
                                symbol: job.status.symbol,
                                tone: statusTone
                            )
                            .fixedSize()
                        }

                        HStack(spacing: Space.sm) {
                            Text(job.selectedAudioTrackLabel)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text("•")
                            Text(job.presetName)
                                .lineLimit(1)
                            if job.cueCount > 0 {
                                Text("•")
                                Text("\(job.cueCount) cues (\(job.flaggedCount) flagged)")
                                    .monospacedDigit()
                            } else if !job.activeStageSummary.isEmpty && job.activeStageSummary != "Ready" {
                                Text("•")
                                Text(job.activeStageSummary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            if let stale = job.staleStagesSummary {
                                Text("•")
                                Text(stale)
                                    .foregroundStyle(Surface.warning)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        if !job.lastErrorMessage.isEmpty {
                            HStack(spacing: Space.xs) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Surface.danger)
                                Text(job.lastErrorMessage)
                                    .foregroundStyle(Surface.danger)
                                    .lineLimit(2)
                            }
                            .font(.caption)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .help("Select \(job.title) to inspect streams and configure extraction")

            if job.staleStagesSummary != nil { PurgeStaleCacheButton(job: job) }

            // Compact inline queue controls (Retry on failure, Move Up/Down)
            HStack(spacing: Space.xs) {
                if !job.isOfflineSample && (job.status == .failed || job.status == .pausedRateLimited) {
                    Button {
                        onRetry()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(isBatchRunning)
                    .accessibilityLabel("Retry extraction for \(job.title)")
                    .help("Retry extraction for \(job.title)")
                }

                if totalJobs > 1 {
                    Button(action: onMoveUp) {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(position <= 1 || isBatchRunning)
                    .accessibilityLabel("Move \(job.title) earlier in queue")
                    .help("Move job earlier in the Batch Queue")

                    Button(action: onMoveDown) {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(position >= totalJobs || isBatchRunning)
                    .accessibilityLabel("Move \(job.title) later in queue")
                    .help("Move job later in the Batch Queue")
                }
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        .contextMenu {
            Button("Move Up") { onMoveUp() }
                .disabled(position <= 1 || isBatchRunning)
            Button("Move Down") { onMoveDown() }
                .disabled(position >= totalJobs || isBatchRunning)
            Divider()
            Button(job.autoExportOnCompletion ? "Disable Auto-Export" : "Enable Auto-Export (.srt & .ass)") {
                onToggleAutoExport()
            }
            if !job.isOfflineSample && (job.status == .failed || job.status == .pausedRateLimited) {
                Button("Retry Job") { onRetry() }
                    .disabled(isBatchRunning)
            }
            Divider()
            Button("Delete", role: .destructive) {
                onDelete()
            }
        }
    }
}

private struct BatchLiveProgressCard: View {
    @Environment(AppModel.self) private var model

    // MARK: - Live Batch Progress Strip

    var body: some View {
        let total = max(1, model.batchTotalCount)
        let current = min(total, max(1, model.batchCurrentIndex))
        let overallFraction = min(
            1.0,
            (Double(max(0, current - 1)) + model.extractionProgressFraction) / Double(total)
        )

        return SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Job \(current) of \(total)", systemImage: "rectangle.stack.fill")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()

                    if let stage = model.activeRunningStage {
                        StatusBadge(title: stage.title, symbol: "arrow.trianglehead.2.clockwise", tone: .info)
                    }

                    StatusBadge(title: model.capturePipeline.formattedETA, symbol: "clock.arrow.circlepath", tone: .neutral)

                    if model.capturePipeline.pauseAfterCurrentStage {
                        StatusBadge(title: "Pausing After Stage", symbol: "pause.circle.fill", tone: .warning)
                    } else if model.isBatchPausedAfterCurrent {
                        StatusBadge(title: "Pausing After Current", symbol: "pause.circle", tone: .warning)
                    }

                    Spacer()

                    Text(model.extractionProgressText.isEmpty ? "Running…" : model.extractionProgressText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                ProgressView(value: overallFraction, total: 1.0)
                    .progressViewStyle(.linear)
            }
        }
    }
}

import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// Leaf-isolated menu bar status item label (`S-052`).
/// Observes only active run state and percentage so progress ticks stay out of the main window tree.
struct MenuBarMonitorLabel: View {
    let model: AppModel

    var body: some View {
        let active = model.isExtracting || model.isBatchRunning
        let percent = Int((min(1.0, max(0.0, model.extractionProgressFraction)) * 100.0).rounded())

        HStack(spacing: Space.xs) {
            Image(systemName: statusSymbol(active: active))
                .accessibilityLabel(AppConstants.displayName)
            if active {
                Text(model.isRateLimitWaiting ? "Paused" : "\(percent)%")
                    .font(.caption.monospacedDigit())
            }
        }
        .accessibilityValue(active ? "\(percent) percent complete" : "Idle")
    }

    private func statusSymbol(active: Bool) -> String {
        if model.isRateLimitWaiting {
            return "pause.circle.fill"
        }
        if active {
            return "waveform.badge.magnifyingglass"
        }
        return "scope"
    }
}

/// Lightweight `MenuBarExtra` popover monitoring active extraction and batch queue progress (`S-052`).
/// Progress ticks are strictly isolated inside `MenuBarProgressLeaf` and never steal app focus.
struct MenuBarMonitorView: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            MenuBarHeaderLeaf(model: model)

            Divider()

            MenuBarProgressLeaf(model: model)

            Divider()

            MenuBarActionsLeaf(model: model) {
                openWindow(id: "main")
                NSApp.activate()
                for window in NSApp.windows where window.canBecomeMain {
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
        .padding(Space.lg)
        .frame(width: 320)
    }
}

// MARK: - Leaf Subviews (Strict Observation Isolation)

private struct MenuBarHeaderLeaf: View {
    let model: AppModel
    @Query(sort: \ExtractionJob.createdAt, order: .reverse) private var jobs: [ExtractionJob]

    var body: some View {
        let queuedCount = jobs.filter { $0.status == .queued || $0.status == .pausedRateLimited }.count
        let active = model.isExtracting || model.isBatchRunning

        HStack(alignment: .center, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AppConstants.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text(queueSubtitle(total: jobs.count, pending: queuedCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: Space.xs)

            StatusBadge(
                title: statusTitle(active: active),
                symbol: statusBadgeSymbol(active: active),
                tone: statusTone(active: active)
            )
        }
    }

    private func queueSubtitle(total: Int, pending: Int) -> String {
        if total == 0 {
            return "Queue empty"
        }
        if pending == 0 {
            return "\(total) \(total == 1 ? "job" : "jobs") in Queue"
        }
        return "\(pending) pending · \(total) total in Queue"
    }

    private func statusTitle(active: Bool) -> String {
        if model.isRateLimitWaiting { return "Paused" }
        if model.isBatchRunning { return "Batch" }
        if active { return "Extracting" }
        return "Ready"
    }

    private func statusBadgeSymbol(active: Bool) -> String {
        if model.isRateLimitWaiting { return "pause.circle.fill" }
        if active { return "arrow.trianglehead.2.clockwise" }
        return "checkmark.circle.fill"
    }

    private func statusTone(active: Bool) -> StatusTone {
        if model.isRateLimitWaiting { return .warning }
        if active { return .info }
        return .ready
    }
}

/// Only this tiny leaf subscribes to live progress fraction and stage status strings.
private struct MenuBarProgressLeaf: View {
    let model: AppModel

    var body: some View {
        let active = model.isExtracting || model.isBatchRunning
        let clamped = min(1.0, max(0.0, model.extractionProgressFraction))
        let percent = Int((clamped * 100.0).rounded())

        VStack(alignment: .leading, spacing: Space.sm) {
            if active {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(activeEpisodeTitle)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Space.xs)
                    Text("\(percent)%")
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Palette.accentText)
                }

                ProgressView(value: clamped, total: 1.0)
                    .progressViewStyle(.linear)
                    .tint(model.isRateLimitWaiting ? Surface.warning : Palette.accent)

                HStack(spacing: Space.sm) {
                    Text(stageSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: Space.xs)

                    if model.isBatchRunning && model.batchTotalCount > 0 {
                        let current = min(model.batchTotalCount, max(1, model.batchCurrentIndex + 1))
                        Text("Job \(current) of \(model.batchTotalCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if model.isRateLimitWaiting, let rateNote = model.rateLimitStatusMessage, !rateNote.isEmpty {
                    Text(rateNote)
                        .font(.caption2)
                        .foregroundStyle(Surface.warning)
                        .lineLimit(2)
                } else if !model.extractionProgressText.isEmpty {
                    Text(model.extractionProgressText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            } else {
                HStack(spacing: Space.sm) {
                    Image(systemName: "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No Active Extraction")
                            .font(.callout.weight(.medium))
                        Text("Queue a video or drop files onto the main window to start.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .kitMotion(.smooth, value: active)
    }

    private var activeEpisodeTitle: String {
        if let uid = model.extractionJobUID ?? model.selectedJobUID,
           let job = model.fetchJob(uid: uid),
           !job.title.isEmpty
        {
            return job.title
        }
        return "Active Job"
    }

    private var stageSummary: String {
        if let stage = model.activeRunningStage {
            return stage.title
        }
        return model.isBatchRunning ? "Running Batch Queue" : "Preparing Stage"
    }
}

private struct MenuBarActionsLeaf: View {
    let model: AppModel
    let onShowMainWindow: () -> Void

    var body: some View {
        let active = model.isExtracting || model.isBatchRunning

        HStack(spacing: Space.sm) {
            Button {
                onShowMainWindow()
            } label: {
                Label("Show Main Window", systemImage: "macwindow")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Bring the Multi Lock-on System window to the front")

            Button(role: .destructive) {
                if model.isBatchRunning {
                    model.stopBatchQueue()
                } else {
                    model.stopExtraction()
                }
            } label: {
                Label("Cancel Active Job", systemImage: "stop.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!active)
            .help(model.isBatchRunning ? "Stop the active job and cancel the running batch queue" : "Cancel the active extraction job cleanly")
        }
    }
}

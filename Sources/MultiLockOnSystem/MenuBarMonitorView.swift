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
        let percent = Int((min(1.0, max(0.0, (model.activityCenter.menuExtraction?.fraction ?? 0))) * 100.0).rounded())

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
/// `init(preview:)` renders the same content from fixed values for the DesignKit gallery, without reading `AppModel`.
struct MenuBarMonitorView: View {
    private let model: AppModel?
    private let preview: MenuBarMonitorPreview?
    @Environment(\.openWindow) private var openWindow

    init(model: AppModel) {
        self.model = model
        self.preview = nil
    }

    init(preview: MenuBarMonitorPreview) {
        self.model = nil
        self.preview = preview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let model {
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
            } else if let preview {
                MenuBarHeaderContent(totalJobs: preview.totalJobs, pendingJobs: preview.pendingJobs, run: preview.run)
                Divider()
                MenuBarProgressContent(
                    run: preview.run, fraction: preview.fraction, episodeTitle: preview.episodeTitle,
                    stageSummary: preview.stageSummary, batchLabel: preview.batchLabel, detail: preview.detail,
                    detailIsWarning: preview.run.isRateLimited && !preview.detail.isEmpty
                )
                Divider()
                MenuBarActionsContent(run: preview.run, onShowMainWindow: {}, onCancel: {})
            }
        }
        .padding(Space.lg)
        .frame(width: 320)
    }
}

/// Run state shared by the menu bar header, progress, and action rows.
struct MenuBarRunState: Equatable {
    var isActive: Bool
    var isBatchRunning: Bool
    var isRateLimited: Bool

    static let idle = MenuBarRunState(isActive: false, isBatchRunning: false, isRateLimited: false)

    var title: String {
        if isRateLimited { return "Paused" }
        if isBatchRunning { return "Batch" }
        if isActive { return "Extracting" }
        return "Idle"
    }

    var symbol: String {
        if isRateLimited { return "pause.circle.fill" }
        if isActive { return "arrow.trianglehead.2.clockwise" }
        return "pause.circle"
    }

    var tone: StatusTone {
        if isRateLimited { return .warning }
        if isActive { return .info }
        return .neutral
    }
}

/// Fixed values for a menu bar monitor preview (DesignKit gallery). No live model or media.
struct MenuBarMonitorPreview {
    var totalJobs: Int
    var pendingJobs: Int
    var run: MenuBarRunState
    var fraction: Double = 0
    var episodeTitle: String = ""
    var stageSummary: String = ""
    var batchLabel: String?
    var detail: String = ""
}

// MARK: - Leaf Subviews (Strict Observation Isolation)

private struct MenuBarHeaderLeaf: View {
    let model: AppModel
    @Query(sort: \ExtractionJob.createdAt, order: .reverse) private var jobs: [ExtractionJob]

    var body: some View {
        MenuBarHeaderContent(
            totalJobs: jobs.count,
            pendingJobs: jobs.filter { $0.status == .queued || $0.status == .pausedRateLimited }.count,
            run: MenuBarRunState(
                isActive: model.isExtracting || model.isBatchRunning,
                isBatchRunning: model.isBatchRunning,
                isRateLimited: model.isRateLimitWaiting
            )
        )
    }
}

private struct MenuBarHeaderContent: View {
    let totalJobs: Int
    let pendingJobs: Int
    let run: MenuBarRunState

    var body: some View {
        HStack(alignment: .center, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AppConstants.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text(queueSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: Space.xs)

            StatusBadge(title: run.title, symbol: run.symbol, tone: run.tone)
        }
    }

    private var queueSubtitle: String {
        if totalJobs == 0 {
            return "Queue empty"
        }
        if pendingJobs == 0 {
            return "\(totalJobs) \(totalJobs == 1 ? "job" : "jobs") in Queue"
        }
        return "\(pendingJobs) pending · \(totalJobs) total in Queue"
    }
}

/// Only this tiny leaf subscribes to live progress fraction and stage status strings.
private struct MenuBarProgressLeaf: View {
    let model: AppModel

    var body: some View {
        let batchLabel: String? = if model.isBatchRunning && model.batchTotalCount > 0 {
            "Job \(min(model.batchTotalCount, max(1, model.batchCurrentIndex))) of \(model.batchTotalCount)"
        } else {
            nil
        }
        let rateNote = model.isRateLimitWaiting ? (model.rateLimitStatusMessage ?? "") : ""

        MenuBarProgressContent(
            run: MenuBarRunState(
                isActive: model.isExtracting || model.isBatchRunning,
                isBatchRunning: model.isBatchRunning,
                isRateLimited: model.isRateLimitWaiting
            ),
            fraction: (model.activityCenter.menuExtraction?.fraction ?? 0),
            episodeTitle: activeEpisodeTitle,
            stageSummary: stageSummary,
            batchLabel: batchLabel,
            detail: rateNote.isEmpty ? model.activityCenter.menuExtraction?.summary ?? "" : rateNote,
            detailIsWarning: !rateNote.isEmpty
        )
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

private struct MenuBarProgressContent: View {
    let run: MenuBarRunState
    let fraction: Double
    let episodeTitle: String
    let stageSummary: String
    let batchLabel: String?
    let detail: String
    var detailIsWarning = false

    var body: some View {
        let clamped = min(1.0, max(0.0, fraction))
        let percent = Int((clamped * 100.0).rounded())

        VStack(alignment: .leading, spacing: Space.sm) {
            if run.isActive {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(episodeTitle)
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
                    .tint(run.isRateLimited ? Surface.warning : Palette.accent)

                HStack(spacing: Space.sm) {
                    Text(stageSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: Space.xs)

                    if let batchLabel {
                        Text(batchLabel)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if !detail.isEmpty {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(detailIsWarning ? Surface.warning : .secondary)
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
        .kitMotion(.smooth, value: run.isActive)
    }
}

private struct MenuBarActionsLeaf: View {
    let model: AppModel
    let onShowMainWindow: () -> Void

    var body: some View {
        MenuBarActionsContent(
            run: MenuBarRunState(
                isActive: model.isExtracting || model.isBatchRunning,
                isBatchRunning: model.isBatchRunning,
                isRateLimited: false
            ),
            onShowMainWindow: onShowMainWindow
        ) {
            if model.isBatchRunning {
                model.stopBatchQueue()
            } else {
                model.stopExtraction()
            }
        }
    }
}

private struct MenuBarActionsContent: View {
    let run: MenuBarRunState
    let onShowMainWindow: () -> Void
    let onCancel: () -> Void

    var body: some View {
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

            Button(role: .destructive, action: onCancel) {
                Label("Cancel Active Job", systemImage: "stop.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!run.isActive)
            .help(run.isBatchRunning ? "Stop the active job and cancel the running batch queue" : "Cancel the active extraction job cleanly")
        }
    }
}

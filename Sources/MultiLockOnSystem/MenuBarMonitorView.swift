import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// The icon in the menu bar with the progress of a capture (`S-052`), and the popover below it.
///
/// 20o: this is not a `MenuBarExtra`. macOS draws the icon again for every menu bar, and changes its appearance while it does. SwiftUI
/// answers each of these changes with a new image, which makes macOS draw the icon again. Once that began it never ended, and took a
/// quarter of the main thread for as long as the app was open. An `NSStatusItem` changes only when there is something new to show.
final class MenuBarMonitorItem: NSObject, NSPopoverDelegate {
    static let shared = MenuBarMonitorItem()

    /// What the menu bar shows.
    struct Label: Equatable {
        var symbol = "scope"
        /// Empty while nothing runs.
        var title = ""
        var value = "Idle"

        init(isActive: Bool, isPaused: Bool, fraction: Double) {
            guard isActive || isPaused else { return }
            let percent = Int((min(1, max(0, fraction)) * 100).rounded())
            symbol = isPaused ? "pause.circle.fill" : "waveform.badge.magnifyingglass"
            guard isActive else { return }
            title = isPaused ? "Paused" : "\(percent)%"
            value = "\(percent) percent complete"
        }

        /// The progress matters only while a capture runs, so nothing else that reports some wakes the menu bar.
        @MainActor
        init(_ model: AppModel) {
            let isActive = model.isExtracting || model.isBatchRunning
            self.init(isActive: isActive, isPaused: model.isRateLimitWaiting, fraction: isActive ? model.activityCenter.menuExtraction?.fraction ?? 0 : 0)
        }
    }

    private var model: AppModel?
    private var openMainWindow: (() -> Void)?
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var label: Label?

    /// `openMainWindow` is for a main window that is closed while the pop-out monitor is still open.
    func start(_ model: AppModel, openMainWindow: @escaping () -> Void) {
        self.openMainWindow = openMainWindow
        guard item == nil else { return }
        self.model = model
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown])
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
        item.button?.setAccessibilityLabel(AppConstants.displayName)
        follow()
    }

    private func follow() {
        guard let model, let button = item?.button else { return }
        let next = withObservationTracking { Label(model) } onChange: { [weak self] in
            // The change itself comes after this.
            Task { @MainActor in self?.follow() }
        }
        guard next != label else { return }
        if next.symbol != label?.symbol {
            let image = NSImage(systemSymbolName: next.symbol, accessibilityDescription: nil)
            image?.isTemplate = true
            button.image = image
        }
        if next.title != label?.title { button.title = next.title }
        button.setAccessibilityValue(next.value)
        label = next
    }

    @objc private func toggle() {
        if let popover { return popover.close() }
        guard let model, let button = item?.button else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        let mode = UserDefaults.standard.string(forKey: AppAppearanceMode.storageKey).flatMap(AppAppearanceMode.init) ?? .system
        popover.appearance = mode.colorScheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        let host = NSHostingController(rootView: MenuBarMonitorView(model: model) { [weak self] in self?.showMainWindow() }
            .modelContainer(model.container).themed())
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        self.popover = popover
        button.highlight(true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Nothing of the popover stays to follow the progress.
    func popoverDidClose(_ notification: Notification) {
        item?.button?.highlight(false)
        popover = nil
    }

    private func showMainWindow() {
        popover?.close()
        openMainWindow?()
        NSApp.activate()
        for window in NSApp.windows where window.canBecomeMain { window.makeKeyAndOrderFront(nil) }
    }
}

/// Lightweight menu bar popover monitoring active extraction and batch queue progress (`S-052`).
/// Progress ticks are strictly isolated inside `MenuBarProgressLeaf` and never steal app focus.
/// `init(preview:)` renders the same content from fixed values for the DesignKit gallery, without reading `AppModel`.
struct MenuBarMonitorView: View {
    private let model: AppModel?
    private let preview: MenuBarMonitorPreview?
    private let showMainWindow: () -> Void

    init(model: AppModel, showMainWindow: @escaping () -> Void) {
        self.model = model
        self.preview = nil
        self.showMainWindow = showMainWindow
    }

    init(preview: MenuBarMonitorPreview) {
        self.model = nil
        self.preview = preview
        self.showMainWindow = {}
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let model {
                MenuBarHeaderLeaf(model: model)
                Divider()
                MenuBarProgressLeaf(model: model)
                Divider()
                MenuBarActionsLeaf(model: model, onShowMainWindow: showMainWindow)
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

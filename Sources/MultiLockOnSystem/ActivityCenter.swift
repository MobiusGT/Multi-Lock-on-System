import Foundation
import MultiLockOnSystemKit
import Observation

/// Producers mutate private runs. Only a coalesced, value-only snapshot crosses into SwiftUI.
/// Run identity outlives a worker process (one song can start a process for every line).
@MainActor @Observable
final class ActivityCenter {
    struct Item: Identifiable, Equatable {
        let id = UUID()
        var name: String
        let page: SidebarItem?
        let jobUID: UUID?
        let episode: String?
        let settings: SettingsTab?
        var step: String
        var fraction: Double?
        var eta: Double?
        var waiting: String?
        var failure: String?

        var title: String { [name, episode].compactMap { $0 }.joined(separator: " · ") }
        var summary: String {
            if let failure { return failure.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Job failed" }
            return waiting ?? step
        }

        // Keep running work reachable even if an earlier episode failed.
        var priority: Int { failure != nil ? 2 : waiting != nil ? 1 : 0 }
    }

    @MainActor final class Run {
        private weak var center: ActivityCenter?
        fileprivate var stopAction: (() -> Void)?
        fileprivate(set) var item: Item
        private var estimator = EWMAETAEstimator()
        private(set) var stopped = false

        fileprivate init(_ item: Item, _ center: ActivityCenter, stop: @escaping () -> Void) {
            self.item = item
            self.center = center
            stopAction = stop
        }

        func beginStep(_ name: String, step: String) {
            guard stopAction != nil else { return }
            item.name = name
            item.fraction = nil
            item.eta = nil
            estimator.resetForNewStage()
            wait(nil)
            report(step)
        }

        func report(_ step: String? = nil, fraction: Double? = nil, eta: Double? = nil,
                    estimate: Bool = true, now: Double = ProcessInfo.processInfo.systemUptime) {
            guard stopAction != nil else { return }
            if let step, !step.isEmpty { item.step = step }
            if let fraction, fraction.isFinite {
                let value = max(item.fraction ?? 0, min(1, fraction))
                item.fraction = value
                if estimate, item.waiting == nil, value > 0 {
                    estimator.observe(progress: value, at: now)
                    item.eta = estimator.estimatedRemainingSeconds(currentProgress: value)
                }
            }
            if !estimate || eta != nil { item.eta = eta.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
            center?.changed()
        }

        func wait(_ reason: String?) {
            guard stopAction != nil, item.waiting != reason else { return }
            item.waiting = reason
            item.eta = nil
            estimator.resetForNewStage(initialProgress: item.fraction ?? 0)
            center?.changed()
        }

        func workerBox() -> WorkerProcessBox {
            WorkerProcessBox { [weak self] reason in
                DispatchQueue.main.async { [weak self] in self?.wait(reason) }
            }
        }

        func stop() {
            guard let action = stopAction else { return }
            stopped = true
            finish()
            action()
        }

        func finish(error: String? = nil) {
            guard stopAction != nil else { return }
            stopAction = nil
            if let error, !error.isEmpty {
                item.failure = DiagnosticRedactor.redact(error)
                item.waiting = nil
                item.eta = nil
                center?.changed()
            } else {
                center?.remove(item.id)
            }
        }

        func fail(_ error: any Error) {
            finish(error: Task.isCancelled || error is CancellationError ? nil : error.localizedDescription)
        }

        /// The task is owned by the existing controller. Stop also cancels that exact task.
        func task(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
            let task = Task { [self] in
                defer { finish() }
                await work()
            }
            let action = stopAction
            stopAction = {
                guard !task.isCancelled else { return }
                task.cancel()
                action?()
            }
            return task
        }
    }

    private(set) var items: [Item] = []
    // These existing secondary surfaces display just their own job, never the entire queue.
    private(set) var menuExtraction: Item?
    private(set) var sheetPreFlight: Item?
    private(set) var sheetSoundScan: Item?
    @ObservationIgnored private var runs: [Run] = []
    @ObservationIgnored private var nextUpdate = ContinuousClock.now
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored var extraction: Run?
    @ObservationIgnored var batch: [UUID: Run] = [:]
    @ObservationIgnored var preFlight: Run?
    @ObservationIgnored var soundScan: Run?
    @ObservationIgnored var translation: Run?
    @ObservationIgnored var translatedCount = 0
    @ObservationIgnored var scanMessage = ""

    func start(_ name: String, page: SidebarItem?, jobUID: UUID? = nil, episode: String? = nil,
               settings: SettingsTab? = nil, step: String = "Preparing…", waiting: String? = nil, stop: @escaping () -> Void) -> Run {
        let item = Item(name: name, page: page, jobUID: jobUID, episode: episode, settings: settings, step: step, waiting: waiting)
        let run = Run(item, self, stop: stop)
        runs.append(run)
        changed()
        return run
    }

    func closeBatch() {
        for run in batch.values { run.finish() }
        batch.removeAll()
    }

    func stop(_ id: UUID) { runs.first { $0.item.id == id }?.stop() }

    func dismiss(_ id: UUID) {
        if runs.contains(where: { $0.item.id == id && $0.item.failure != nil }) { remove(id) }
    }

    private func remove(_ id: UUID) {
        runs.removeAll { $0.item.id == id }
        changed()
    }

    private func changed() {
        guard pending == nil else { return }
        if ContinuousClock.now >= nextUpdate {
            publish()
        } else {
            pending = Task { [weak self, nextUpdate] in
                try? await Task.sleep(until: nextUpdate, clock: .continuous)
                self?.pending = nil
                self?.publish()
            }
        }
    }

    private func publish() {
        let snapshot = runs.map(\.item).sorted { $0.priority < $1.priority }
        guard items != snapshot else { return }
        nextUpdate = .now + .milliseconds(100)
        items = snapshot
        let capture = extraction.flatMap { run in snapshot.first { $0.id == run.item.id } }
        if menuExtraction != capture { menuExtraction = capture }
        let preflight = preFlight.flatMap { run in snapshot.first { $0.id == run.item.id } }
        if sheetPreFlight != preflight { sheetPreFlight = preflight }
        let sound = soundScan.flatMap { run in snapshot.first { $0.id == run.item.id } }
        if sheetSoundScan != sound { sheetSoundScan = sound }
    }
}

extension AppModel {
    func activity(_ name: String, page: SidebarItem, jobUID: UUID? = nil, step: String = "Preparing…",
                  stop: @escaping () -> Void = {}) -> ActivityCenter.Run {
        activityCenter.start(name, page: page, jobUID: jobUID, episode: jobUID.flatMap { fetchJob(uid: $0)?.title },
                             step: step, stop: stop)
    }

    func showActivity(_ item: ActivityCenter.Item) {
        if isTheaterQCEmbedded { closeTheaterQC() }
        if let uid = item.jobUID, fetchJob(uid: uid) != nil {
            selectedJobUID = uid
            if item.page == .karaoke, karaokeJobUID != uid { selectKaraokeJob(uid) }
        }
        if let page = item.page { sidebar = page }
    }
}

extension AppModel {
    func reportExtraction(_ message: String, fraction: Double?, completion: CueCompletion?) {
        let value = capturePipeline.observeProgress(fraction, completion: completion)
        activityCenter.scanMessage = message
        // Model load, waits and cache lookup are not cue work. Use only the runner's completed batches.
        activityCenter.extraction?.report(message, fraction: value, eta: capturePipeline.currentETASeconds, estimate: false)
    }

    func endExtractionActivity() {
        defer { activityCenter.extraction = nil }
        guard let run = activityCenter.extraction, let uid = run.item.jobUID,
              run !== activityCenter.batch[uid] else { return }
        run.finish(error: extractionErrorMessage)
    }

    // Read-only access for the watchdog and sheet controllers. The store belongs to ActivityCenter.
    var extractionProgressText: String { activityCenter.scanMessage }
    var relayCompletedCues: Int { activityCenter.translatedCount }
    var preFlightProgressText: String { activityCenter.preFlight?.item.step ?? "" }
    var soundEventScanProgress: Double { activityCenter.soundScan?.item.fraction ?? 0 }
}

extension AppModel {
    /// Snapshot inputs before leaving the page. Rendering and writing use the same cancellable task.
    func exportInBackground<Value: Sendable>(
        _ name: String, page: SidebarItem, jobUID: UUID? = nil,
        write: @escaping @Sendable () throws -> Value,
        completed: @escaping @MainActor (Result<Value, Error>) -> Void
    ) {
        let run = activity(name, page: page, jobUID: jobUID, step: "Writing subtitles…")
        _ = run.task {
            do {
                let result = try await BackgroundIO.run {
                    try Task.checkCancellation()
                    return try write()
                }
                if !Task.isCancelled { completed(.success(result)) }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                run.fail(error)
                completed(.failure(error))
            }
        }
    }
}

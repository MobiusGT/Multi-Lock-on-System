import Darwin
import Foundation

/// 18g: why a job with a model over the safe memory budget did not start.
public enum MetalWiredLimitError: LocalizedError, Equatable {
    case declined(limitMB: Int)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .declined(let limitMB):
            "The job did not start because the administrator request was canceled. Its model needs the GPU memory limit at "
                + "\(MetalWiredLimitPlanner.label(limitMB: limitMB)). Run the job again to approve it, choose a smaller model in "
                + "Settings → Engines & Pipelines, or turn off Experimental Mode in Settings → Dependencies."
        case .failed(let detail):
            "The job did not start because macOS did not raise the GPU memory limit: \(detail)"
        }
    }
}

/// What the manager needs to know about the Mac and the preferences at the start of a job.
public struct MetalWiredLimitPolicy: Equatable, Sendable {
    public var mode: MemoryBudgetMode
    public var safeBudgetGB: Double
    public var physicalMB: Int
    public var defaultLimitMB: Int
    /// Estimated peak RAM by repository ID and by the folder that the worker gets instead of it.
    public var modelRAMGB: [String: Double]

    public init(mode: MemoryBudgetMode, safeBudgetGB: Double, physicalMB: Int, defaultLimitMB: Int, modelRAMGB: [String: Double]) {
        self.mode = mode
        self.safeBudgetGB = safeBudgetGB
        self.physicalMB = physicalMB
        self.defaultLimitMB = defaultLimitMB
        self.modelRAMGB = modelRAMGB
    }

    func decision(for models: [String], currentLimitMB: Int) -> MetalWiredLimitPlanner.Decision {
        MetalWiredLimitPlanner.decision(
            mode: mode, modelRAMGB: models.compactMap { modelRAMGB[$0] }.max(), safeBudgetGB: safeBudgetGB,
            physicalMB: physicalMB, defaultLimitMB: defaultLimitMB, currentLimitMB: currentLimitMB
        )
    }

    /// 18j: Experimental Mode counts for every local model, and a tight budget for a model close to the safe budget or over it.
    func memoryPolicy(for models: [String]) -> WorkerMemoryPolicy? {
        let policy = WorkerMemoryPolicy(
            experimentalRAM: mode == .experimental,
            tightBudget: models.compactMap { modelRAMGB[$0] }.max().map { safeBudgetGB - $0 <= MemoryBudgetPolicy.tightMarginGB } ?? false
        )
        return policy == WorkerMemoryPolicy() ? nil : policy
    }
}

extension WorkerRequest {
    /// The MLX language and vision models that the worker process of this request loads itself. Whisper, servers and cloud
    /// models are none, and neither is the fallback for a used-up quota, which starts only after a cloud model.
    public var localMLXModels: [String] {
        func text(_ engine: String?, _ model: String?, _ base: String?) -> [String] {
            LocalLLMSupport.loadsPerRequest(engine: engine ?? "", baseURL: base) ? [model ?? ""] : []
        }
        func vision(_ engine: String, _ model: String) -> [String] { engine == Stage2VisionEngine.mlxVLM.rawValue ? [model] : [] }
        let found = [
            stage2OCR.map { vision($0.engine, $0.model) },
            rawSignOCR.map { vision($0.engine, $0.model) },
            selectiveReextract.map { $0.runOCR ? vision($0.engine, $0.model) + text($0.engine, $0.model, $0.baseURL) : [] },
            stage25Enrich.map { text($0.translatorEngine, $0.translatorModel, $0.baseURL) },
            stage35QA.map { text($0.engine, $0.model, $0.baseURL) },
            polishLine.map { text($0.engine, $0.model, $0.baseURL) },
            judgeConflicts.map { text($0.engine, $0.model, $0.baseURL) },
            generateAIDraft.map { text($0.engine, $0.model, $0.baseURL) },
            extractGlossary.map { text($0.engine, $0.model, $0.baseURL) },
            generateChapters.map { text($0.engine, $0.model, $0.baseURL) },
            translateSubtitles.map { text($0.engine, $0.model, $0.baseURL) },
            stage15STT.map {
                $0.enableMossSecondPass == true && $0.mossReconciliationMode == "auto_llm_tie_breaker"
                    ? text($0.tieBreakerEngine, $0.tieBreakerModel, $0.tieBreakerBaseURL) : []
            },
        ]
        return found.compactMap(\.self).flatMap(\.self).filter { !$0.isEmpty }
    }
}

/// 18g: raises the GPU memory limit of macOS only while jobs run that need it. MLX reads the limit once when its process
/// starts, so the limit goes up before the worker starts and down after the worker has ended.
///
/// Raising it takes one administrator prompt. A small watcher then sets the old value again as soon as the lease file or
/// the app is gone, so ending needs none. The worker itself always runs as the user.
public actor MetalWiredLimitLeaseManager {
    /// Everything that touches the Mac, so tests run without an administrator.
    public struct System: Sendable {
        public var currentLimitMB: @Sendable () -> Int?
        /// Throws `CancellationError` when its task is canceled and `MetalWiredLimitError.declined` when the user said no.
        public var runAsAdministrator: @Sendable (_ script: String, _ prompt: String) async throws -> Void
        public var leaseDirectory: URL
        public var appPID: Int32
        public var sysctlPath = "/usr/sbin/sysctl"
        /// How long the next job waits for the watcher of the last one.
        public var restoreTimeout = Duration.seconds(5)

        public init(
            currentLimitMB: @escaping @Sendable () -> Int?,
            runAsAdministrator: @escaping @Sendable (_ script: String, _ prompt: String) async throws -> Void,
            leaseDirectory: URL, appPID: Int32 = getpid()
        ) {
            self.currentLimitMB = currentLimitMB
            self.runAsAdministrator = runAsAdministrator
            self.leaseDirectory = leaseDirectory
            self.appPID = appPID
        }

        public static let live = System(
            currentLimitMB: { MetalWiredLimitPlanner.currentLimitMB() },
            runAsAdministrator: { try await AdministratorScript.run($0, prompt: $1) },
            leaseDirectory: URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
        )
    }

    /// One running worker, or one queue that keeps the limit between its workers.
    public struct Token: Hashable, Sendable { fileprivate let id = UUID() }

    /// A raised limit, as Settings shows it.
    public struct ActiveLease: Equatable, Sendable {
        public let limitMB: Int
        public let restoreMB: Int
        fileprivate let file: URL
    }

    public static let shared = MetalWiredLimitLeaseManager()

    private let system: System
    /// Without a policy nothing is ever raised. The app sets one, but not for tests, snapshots and the self-test.
    private var policy: (@Sendable () async -> MetalWiredLimitPolicy?)?
    private var workers: Set<Token> = []
    private var queues: Set<Token> = []
    private var raising: Task<Void, Never>?
    public private(set) var active: ActiveLease?
    /// Ended, but the watcher has not set the old value yet.
    private var ending: ActiveLease?
    /// A queue asks once. After a no, its other jobs with such a model fail right away.
    private var declined: MetalWiredLimitError?

    public init(system: System = .live) { self.system = system }

    public func setPolicy(_ policy: (@Sendable () async -> MetalWiredLimitPolicy?)?) { self.policy = policy }

    // MARK: Worker

    /// 18j: how carefully the worker of this request has to use memory. The batches of a cloud model with a local fallback
    /// are cut for the cloud, so such a request keeps the normal values.
    func memoryPolicy(for request: WorkerRequest) async -> WorkerMemoryPolicy? {
        let models = request.localMLXModels
        guard !models.isEmpty || request.loadsLocalSpeechModel else { return nil }
        return await policy?()?.memoryPolicy(for: models)
    }

    /// Call before the worker process starts. Returns nil when the job needs nothing. Give a token back with `release`
    /// once the process and its children have ended.
    /// - Parameter isCancelled: The Stop button of a runner, which does not cancel the task.
    public func acquire(for request: WorkerRequest, isCancelled: @Sendable () -> Bool = { false }) async throws -> Token? {
        let models = request.localMLXModels
        guard !models.isEmpty, let policy = await policy?(), policy.mode == .experimental else { return nil }
        try await waitForLastLease(isCancelled)

        let token = Token()
        if active == nil, raising == nil {
            // After a watcher that never came back the raised value is still ours, not a choice of the user.
            let current = system.currentLimitMB() ?? 0
            let leftover = ending.flatMap { $0.limitMB == current ? $0 : nil }
            guard case .raise(let limitMB, let restoreMB) = policy.decision(for: models, currentLimitMB: leftover?.restoreMB ?? current)
            else { return nil }
            if let declined { throw declined }
            workers.insert(token)
            raising = Task { await self.raise(to: limitMB, restoring: restoreMB) }
        } else {
            guard case .raise = policy.decision(for: models, currentLimitMB: 0) else { return nil }
            workers.insert(token)
        }
        do {
            // Waits in steps, so a canceled job never waits for an answer in the administrator prompt.
            while active == nil {
                try Task.checkCancellation()
                if isCancelled() { throw CancellationError() }
                guard raising != nil else { throw declined ?? MetalWiredLimitError.failed("The request ended without an answer.") }
                try await Task.sleep(for: .milliseconds(20))
            }
            try Task.checkCancellation()
            return token
        } catch {
            release(token)
            throw error
        }
    }

    public func release(_ token: Token?) {
        guard let token else { return }
        workers.remove(token)
        endIfUnused()
    }

    // MARK: Queue

    public func beginQueue() -> Token {
        let token = Token()
        queues.insert(token)
        return token
    }

    public func endQueue(_ token: Token) {
        queues.remove(token)
        endIfUnused()
    }

    /// Keeps a raised limit between the workers of `work`, so several episodes or requests ask for the password once.
    /// It raises nothing by itself.
    public static func keepingLimit<Value>(
        in manager: MetalWiredLimitLeaseManager = .shared, isolation: isolated (any Actor)? = #isolation,
        during work: () async throws -> Value
    ) async rethrows -> Value {
        let token = await manager.beginQueue()
        do {
            let value = try await work()
            await manager.endQueue(token)
            return value
        } catch {
            await manager.endQueue(token)
            throw error
        }
    }

    /// The **Reset to Default (0)** button, for a limit that was set by hand or left over.
    public func resetToDefault() async throws {
        guard active == nil, raising == nil else { throw MetalWiredLimitError.failed("A job is using the raised limit.") }
        try await system.runAsAdministrator(
            MetalWiredLimitPlanner.resetScript(sysctlPath: system.sysctlPath),
            "Multi Lock-on System wants to set the GPU memory limit back to the macOS default."
        )
        ending = nil
    }

    // MARK: Limit

    private func raise(to limitMB: Int, restoring restoreMB: Int) async {
        let file = system.leaseDirectory.appending(path: "mls-wired-limit-\(system.appPID)-\(UUID().uuidString).lease")
        let lease = ActiveLease(limitMB: limitMB, restoreMB: restoreMB, file: file)
        do {
            removeStaleLeases()
            try Data().write(to: file, options: .withoutOverwriting)
            try await system.runAsAdministrator(
                MetalWiredLimitPlanner.leaseScript(
                    limitMB: limitMB, restoreMB: restoreMB, leasePath: file.path, appPID: system.appPID, sysctlPath: system.sysctlPath
                ),
                "Multi Lock-on System wants to raise the GPU memory limit to \(MetalWiredLimitPlanner.label(limitMB: limitMB)) "
                    + "for a local model over the safe memory budget. The limit goes back by itself when the job ends."
            )
            try Task.checkCancellation()
            guard system.currentLimitMB() == limitMB else {
                throw MetalWiredLimitError.failed("The limit did not change to \(limitMB) MB.")
            }
            (active, raising, ending) = (lease, nil, nil)
            endIfUnused()
        } catch {
            // Without its file the script does nothing, and a watcher that already runs sets the old value again.
            try? FileManager.default.removeItem(at: file)
            if system.currentLimitMB() == limitMB { ending = lease }
            raising = nil
            declined = switch error {
            case is CancellationError: nil
            case MetalWiredLimitError.declined: .declined(limitMB: limitMB)
            case let error as MetalWiredLimitError: error
            default: .failed(error.localizedDescription)
            }
        }
    }

    private func endIfUnused() {
        guard workers.isEmpty else { return }
        raising?.cancel()
        guard queues.isEmpty else { return }
        if raising == nil { declined = nil }
        guard let lease = active else { return }
        try? FileManager.default.removeItem(at: lease.file)
        (active, ending) = (nil, lease)
    }

    /// The watcher of the last job needs up to a second. Its late write must not end the limit of the next job.
    private func waitForLastLease(_ isCancelled: @Sendable () -> Bool) async throws {
        let deadline = ContinuousClock.now + system.restoreTimeout
        while ContinuousClock.now < deadline {
            if raising?.isCancelled != true {
                guard active == nil, raising == nil, let lease = ending else { return }
                if system.currentLimitMB() != lease.limitMB { return ending = nil }
            }
            if isCancelled() { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Files of an app that crashed. Their watchers have ended with it.
    private func removeStaleLeases() {
        let files = (try? FileManager.default.contentsOfDirectory(at: system.leaseDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "lease" && file.lastPathComponent.hasPrefix("mls-wired-limit-") {
            let pid = file.lastPathComponent.split(separator: "-").dropFirst(3).first.flatMap { Int32($0) } ?? 0
            if !WorkerProcessClient.isProcessAlive(pid) { try? FileManager.default.removeItem(at: file) }
        }
    }
}

/// Runs a script behind the standard administrator prompt of macOS (Touch ID or password).
enum AdministratorScript {
    /// The script and the prompt are arguments, so nothing in them is read as AppleScript.
    static let arguments = [
        "-e", "on run argv",
        "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
        "-e", "end run",
    ]

    static func run(_ script: String, prompt: String) async throws {
        let process = Process(), errors = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = arguments + [script, prompt]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        let running = RunningScript(process)
        let status = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, any Error>) in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do { try running.start() } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            running.stop()
        }
        try Task.checkCancellation()
        guard status != 0 else { return }
        let detail = String(decoding: errors.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        throw error(forOutput: detail)
    }

    /// `-128` is the number of “User canceled” in every language.
    static func error(forOutput detail: String) -> MetalWiredLimitError {
        detail.contains("(-128)") ? .declined(limitMB: 0) : .failed(detail.isEmpty ? "osascript ended without a message." : detail)
    }

    /// A process that is stopped before it started never starts.
    private final class RunningScript: @unchecked Sendable {
        private let lock = NSLock()
        private let process: Process
        private var isStopped = false

        init(_ process: Process) { self.process = process }

        func start() throws {
            try lock.withLock {
                if isStopped { throw CancellationError() }
                try process.run()
            }
        }

        func stop() {
            lock.withLock {
                isStopped = true
                if process.isRunning { process.terminate() }
            }
        }
    }
}

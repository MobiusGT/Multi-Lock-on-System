import Darwin
import Foundation
import os

/// Shared with credentials.py. A credential identifies a provider and an exact
/// validated base URL (including port and path), independently for each role.
public enum WorkerEndpointRole: String, CaseIterable, Sendable {
    case primary = "PRIMARY"
    case escalation = "ESCALATION"
    case fallback = "FALLBACK"
    case moss = "MOSS"
    case tieBreaker = "TIE_BREAKER"

    var prefix: String { "MLOS_\(rawValue)_" }

    public enum Provider: String, Sendable {
        case gemini, openai, anthropic, deepl, remoteLAN

        var defaultBase: String? {
            switch self {
            case .gemini: "https://generativelanguage.googleapis.com"
            case .openai: "https://api.openai.com/v1"
            case .anthropic: "https://api.anthropic.com"
            case .deepl: "https://api.deepl.com"
            case .remoteLAN: nil
            }
        }
    }

    public func environment(provider: Provider, baseURL: String? = nil, key: String?) throws -> [String: String] {
        let secret = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let standard = provider == .deepl && secret.hasSuffix(":fx") ? "https://api-free.deepl.com" : provider.defaultBase
        guard let raw = baseURL ?? standard else { throw RemoteServerDiscoveryError.invalidURL("") }
        let base = try RemoteServerDiscovery.validatedBaseURL(raw, allowPlainHTTPForSecrets: provider == .remoteLAN)
        if let standard {
            guard let target = URL(string: base), target.host()?.lowercased() == URL(string: standard)?.host(),
                  (target.port ?? 443) == 443 else { throw RemoteServerDiscoveryError.invalidURL("") }
        }
        guard secret.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw WorkerProtocolError.processLaunchFailed("Invalid provider credential.")
        }
        var result = [prefix + "PROVIDER": provider.rawValue, prefix + "BASE_URL": base]
        if !secret.isEmpty { result[prefix + "API_KEY"] = secret }
        return result
    }

    public func remoteEnvironment(_ profile: RemoteServerProfile, token: String?) throws -> [String: String] {
        try environment(provider: .remoteLAN, baseURL: RemoteServerDiscovery.inferenceBaseURL(for: profile), key: token)
    }
}

/// Launch configuration for executing `multi_lock_on_system_worker` over NDJSON `stdin`/`stdout`.
public struct WorkerLaunchConfiguration: Equatable, Sendable {
    public var executablePath: String
    public var arguments: [String]
    public var workingDirectory: URL
    /// Scoped credentials and other overrides passed exclusively via process env,
    /// never persisted inside request JSON or log files.
    public var environmentOverrides: [String: String]

    public init(
        executablePath: String,
        arguments: [String],
        workingDirectory: URL,
        environmentOverrides: [String: String] = [:]
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environmentOverrides = environmentOverrides
    }

    /// Start with transport overrides only, even if a caller reuses a previous launch.
    package mutating func clearEndpointCredentials() {
        environmentOverrides = environmentOverrides.filter { name, _ in
            !name.hasPrefix("MLOS_") && !name.hasSuffix("_API_KEY")
                && !name.hasSuffix("_TOKEN") && !name.hasSuffix("_SECRET")
        }
    }

    /// Replace a whole binding, including removal of a previous key for an
    /// anonymous endpoint. The OpenAI and Claude settings share a legacy
    /// Keychain account, so reject reuse of its secret across providers.
    package mutating func setEndpointEnvironment(
        _ values: [String: String], for role: WorkerEndpointRole
    ) throws {
        let prefix = role.prefix
        if let key = values[prefix + "API_KEY"] {
            for other in WorkerEndpointRole.allCases where other != role {
                if key == environmentOverrides[other.prefix + "API_KEY"],
                   values[prefix + "PROVIDER"] != environmentOverrides[other.prefix + "PROVIDER"] {
                    throw WorkerProtocolError.processLaunchFailed("Choose separate credentials for different providers.")
                }
            }
        }
        environmentOverrides = environmentOverrides.filter { !$0.key.hasPrefix(prefix) }
        environmentOverrides.merge(values.filter { $0.key.hasPrefix(prefix) }) { _, value in value }
    }

    public func scoped(to role: WorkerEndpointRole, including additional: Set<WorkerEndpointRole> = []) -> Self {
        let allowed = additional.union([role])
        var copy = self
        copy.environmentOverrides = environmentOverrides.filter { name, _ in
            if name.hasPrefix("MLOS_") { return allowed.contains { name.hasPrefix($0.prefix) } }
            return !name.hasSuffix("_API_KEY") && !name.hasSuffix("_TOKEN") && !name.hasSuffix("_SECRET")
        }
        copy.environmentOverrides["MLOS_REQUEST_ROLE"] = role.rawValue
        return copy
    }

    /// Rebuild the bindings against the actual payload before crossing the
    /// process boundary. A reused launch can never retarget a stored secret.
    fileprivate func validated(for request: WorkerRequest) throws -> Self {
        let env = environmentOverrides
        var result = self
        result.clearEndpointCredentials()
        let role: WorkerEndpointRole = request.command == .stage2OCR
            && env["MLOS_REQUEST_ROLE"] == WorkerEndpointRole.escalation.rawValue ? .escalation : .primary
        result.environmentOverrides["MLOS_REQUEST_ROLE"] = role.rawValue

        func bind(_ role: WorkerEndpointRole, _ base: String?) throws {
            let target = try base.map { try RemoteServerDiscovery.validatedBaseURL($0) }
            let prefix = role.prefix
            guard let name = env[prefix + "PROVIDER"] else { return }
            guard let provider = WorkerEndpointRole.Provider(rawValue: name) else {
                throw WorkerProtocolError.processLaunchFailed("Unknown worker credential provider.")
            }
            let binding = try role.environment(provider: provider, baseURL: target, key: env[prefix + "API_KEY"])
            guard binding[prefix + "BASE_URL"] == env[prefix + "BASE_URL"] else {
                throw WorkerProtocolError.processLaunchFailed("Credential endpoint does not match this request.")
            }
            try result.setEndpointEnvironment(binding, for: role)
        }
        if request.command == .alignKaraoke {
            // S-057 karaoke is zero-AI: credentials stay cleared even if other payloads ride along.
            guard request.alignKaraoke != nil else {
                throw WorkerProtocolError.processLaunchFailed("Missing karaoke alignment request.")
            }
        } else if request.command == .judgeConflicts {
            guard let payload = request.judgeConflicts else {
                throw WorkerProtocolError.processLaunchFailed("Missing conflict judge request.")
            }
            let provider: WorkerEndpointRole.Provider? = switch payload.engine {
            case "geminiAPI": .gemini
            case "openAICustom": .openai
            case "anthropic": .anthropic
            case "remoteLAN": .remoteLAN
            default: nil
            }
            if let name = env[WorkerEndpointRole.primary.prefix + "PROVIDER"], name != provider?.rawValue {
                throw WorkerProtocolError.processLaunchFailed("Credential provider does not match the conflict judge.")
            }
            try bind(.primary, payload.baseURL)
        } else if let payload = request.stage15STT {
            guard ["verbatim", "smart"].contains(payload.geminiTranscribeMode.lowercased()) else {
                throw WorkerProtocolError.processLaunchFailed("Invalid Gemini transcription mode.")
            }
            try bind(role, payload.baseURL)
            if payload.fallbackEngine != nil { try bind(.fallback, payload.fallbackBaseURL) }
            if payload.mossBaseURL != nil { try bind(.moss, payload.mossBaseURL) }
            if payload.tieBreakerEngine != nil { try bind(.tieBreaker, payload.tieBreakerBaseURL) }
        } else if let payload = request.stage2OCR {
            try bind(role, payload.baseURL)
            if payload.fallbackEngine != nil { try bind(.fallback, payload.fallbackBaseURL) }
        } else if let payload = request.stage25Enrich {
            try bind(role, payload.baseURL)
            if payload.fallbackEngine != nil { try bind(.fallback, payload.fallbackBaseURL) }
        } else if let payload = request.stage35QA {
            try bind(role, payload.baseURL)
            if payload.fallbackEngine != nil { try bind(.fallback, payload.fallbackBaseURL) }
        } else if let payload = request.polishLine {
            try bind(.primary, payload.baseURL)
        } else if let payload = request.generateAIDraft {
            try bind(.primary, payload.baseURL)
        } else if let payload = request.extractGlossary {
            try bind(.primary, payload.baseURL)
        } else if let payload = request.generateChapters {
            try bind(.primary, payload.baseURL)
        } else if let payload = request.rawSignOCR {
            try bind(.primary, payload.baseURL)
        } else if let payload = request.translateSubtitles {
            try bind(.primary, payload.baseURL)
        } else if let payload = request.selectiveReextract {
            try bind(.primary, payload.baseURL)
        } else if let base = request.testEngine?.baseURL {
            _ = try RemoteServerDiscovery.validatedBaseURL(base)
        }
        return result
    }

    /// Launches the worker via `uv run --no-sync --directory <workerDir> python -m multi_lock_on_system_worker.main --stdio`.
    public static func uvRun(
        uvPath: String,
        workerDirectory: URL,
        environmentOverrides: [String: String] = [:]
    ) -> WorkerLaunchConfiguration {
        WorkerLaunchConfiguration(
            executablePath: uvPath,
            arguments: WorkerProtocol.uvRunArguments(workerDirectory: workerDirectory),
            workingDirectory: workerDirectory,
            environmentOverrides: environmentOverrides
        )
    }

    /// Launches directly via `<workerDir>/.venv/bin/python -m multi_lock_on_system_worker.main --stdio`
    /// when a pre-synced venv is present (lowest startup overhead, single child PID).
    public static func venvPython(
        workerDirectory: URL,
        environmentOverrides: [String: String] = [:]
    ) -> WorkerLaunchConfiguration {
        let pythonPath = workerDirectory
            .appending(path: ".venv/bin/python", directoryHint: .notDirectory)
            .path
        var env = environmentOverrides
        let srcPath = workerDirectory.appending(path: "src", directoryHint: .isDirectory).path
        env["PYTHONPATH"] = srcPath
        return WorkerLaunchConfiguration(
            executablePath: pythonPath,
            arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
            workingDirectory: workerDirectory,
            environmentOverrides: env
        )
    }
}

/// Thread-safe handle tracking the active worker subprocess PID so cancellation immediately kills
/// both the launched process (`uv` or `python`) and every descendant Python child process.
public final class WorkerProcessBox: Sendable {
    private struct State: Sendable {
        var id: UUID?
        var process: Process?
        var isCancelled = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private static let active = OSAllocatedUnfairLock<[UUID: WorkerProcessBox]>(initialState: [:])

    public init() {}

    public static var hasActiveWorkers: Bool { active.withLock { !$0.isEmpty } }

    public static func terminateAll() {
        for box in active.withLock({ Array($0.values) }) { box.terminateTreeAndClear() }
    }

    fileprivate func begin() throws -> UUID {
        let id = UUID()
        try state.withLock {
            guard $0.id == nil else { throw WorkerProtocolError.processLaunchFailed("Worker is already running.") }
            $0 = State(id: id)
            Self.active.withLock { $0[id] = self }
        }
        return id
    }

    fileprivate func launch(_ process: Process, id: UUID) throws {
        try state.withLock {
            guard !$0.isCancelled, $0.id == id else { throw CancellationError() }
            try process.run()
            $0.process = process
        }
    }

    fileprivate func finish(_ id: UUID) {
        state.withLock { if $0.id == id { $0 = State() } }
        Self.active.withLock { _ = $0.removeValue(forKey: id) }
    }

    fileprivate var isCancelled: Bool { state.withLock { $0.isCancelled } }

    public var activePID: pid_t? {
        state.withLock {
            guard let proc = $0.process, proc.isRunning else { return nil }
            return proc.processIdentifier
        }
    }

    public func terminateTreeAndClear() {
        let proc = state.withLock { current -> Process? in
            current.isCancelled = true
            defer { current.process = nil }
            return current.process
        }
        guard let proc, proc.isRunning, proc.processIdentifier > 0 else { return }
        WorkerProcessClient.terminateProcessTree(rootPID: proc.processIdentifier, rootProcess: proc)
    }
}

/// Completed response bundle returned from one NDJSON worker request.
public struct WorkerExecutionResponse: Equatable, Sendable {
    public var terminalEvent: WorkerEvent
    public var events: [WorkerEvent]
    public var rootPID: pid_t
    public var descendantPIDsObserved: [pid_t]

    public init(
        terminalEvent: WorkerEvent,
        events: [WorkerEvent],
        rootPID: pid_t,
        descendantPIDsObserved: [pid_t] = []
    ) {
        self.terminalEvent = terminalEvent
        self.events = events
        self.rootPID = rootPID
        self.descendantPIDsObserved = descendantPIDsObserved
    }
}

/// Runs `multi_lock_on_system_worker` off the main actor over typed NDJSON `stdin`/`stdout`,
/// streaming progress/log/memory events and guaranteeing zero orphaned Python processes on cancel.
public enum WorkerProcessClient: Sendable {
    private static let logger = Logger(subsystem: "com.mobiusgt.multi-lock-on-system", category: "worker")
    private static let ignoreBrokenPipe: Void = { _ = signal(SIGPIPE, SIG_IGN) }()

    private static let stage2CropByteLimit = 25 * 1024 * 1024
    private static let stage2SampleByteLimit = 20 * 1024 * 1024
    private static let stage2StagedInputsFolder = "staged_inputs"

    public static func execute(
        request: WorkerRequest,
        launch: WorkerLaunchConfiguration,
        processBox: WorkerProcessBox = WorkerProcessBox(),
        deadline: DispatchTime? = nil,
        onEvent: (@Sendable (WorkerEvent) -> Void)? = nil
    ) async throws -> WorkerExecutionResponse {
        _ = ignoreBrokenPipe
        try Task.checkCancellation()
        let launch = try launch.validated(for: request)
        let id = try processBox.begin()
        defer { processBox.finish(id) }
        return try await withTaskCancellationHandler {
            let response: WorkerExecutionResponse = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        guard !processBox.isCancelled else { throw CancellationError() }
                        let (preparedRequest, stagedInputs) = try prepareStagedInputs(for: request)
                        defer { cleanupStagedInputs(stagedInputs) }
                        let requestData = try WorkerProtocol.encodeNDJSONLine(preparedRequest)
                        return try runBlocking(requestData: requestData, request: preparedRequest, launch: launch, id: id,
                                               processBox: processBox, deadline: deadline, onEvent: onEvent)
                    })
                }
            }
            try Task.checkCancellation()
            return response
        } onCancel: {
            processBox.terminateTreeAndClear()
        }
    }

    private static func prepareStagedInputs(for request: WorkerRequest) throws -> (WorkerRequest, URL?) {
        if request.command == .stage2OCR {
            return try prepareStage2Inputs(for: request)
        }
        if request.command == .rawSignOCR {
            return try prepareRawSignInputs(for: request)
        }
        if request.command == .selectiveReextract {
            return try prepareSelectiveReextractInputs(for: request)
        }
        return (request, nil)
    }

    /// Stages validated Stage 1 crops inside `Cache/<jobID>/reextract/.../staged_inputs/crops/` (or `shootout/`)
    /// via `clonefile(CLONE_NOFOLLOW)` so `selective_reextract` stays strictly confined to `outputDir`.
    private static func prepareSelectiveReextractInputs(for request: WorkerRequest) throws -> (WorkerRequest, URL?) {
        guard request.command == .selectiveReextract,
              var payload = request.selectiveReextract,
              !payload.cues.isEmpty else {
            return (request, nil)
        }
        let rawOutputDir = payload.outputDir
        guard rawOutputDir.hasPrefix("/"),
              !rawOutputDir.contains("\0"),
              !rawOutputDir.split(separator: "/").contains("..") else {
            return (request, nil)
        }

        let outputURL = URL(fileURLWithPath: rawOutputDir, isDirectory: true).standardizedFileURL
        guard let jobUID = UUID(uuidString: payload.jobID),
              jobUID.uuidString == payload.jobID.uppercased() else {
            return (request, nil)
        }

        // Locate ancestor `Cache/<jobID>` cleanly (supports `Cache/<jobID>/reextract[/<run>]` and `Cache/<jobID>/shootout[/<run>]`).
        var cursor = outputURL
        var jobDir: URL?
        for _ in 0..<4 {
            let parent = cursor.deletingLastPathComponent()
            if cursor.lastPathComponent == payload.jobID && parent.lastPathComponent == "Cache" {
                jobDir = cursor
                break
            }
            if parent.path == cursor.path { break }
            cursor = parent
        }
        guard let jobDir else { return (request, nil) }

        try ProjectStorageLayout.checkDirectory(outputURL, create: true)
        let stage1CropsDir = jobDir.appending(path: "stage1/crops", directoryHint: .isDirectory)
        let hasStage1Crops = try ProjectStorageLayout.checkDirectory(stage1CropsDir, create: false)
        let resolvedOutputDir = outputURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedStage1Crops = hasStage1Crops ? stage1CropsDir.resolvingSymlinksInPath().standardizedFileURL.path : nil

        var cropPlans: [(index: Int, source: URL, stagedName: String)] = []
        if let resolvedStage1Crops {
            for index in payload.cues.indices {
                let rawPath = payload.cues[index].cropPath
                guard rawPath.hasPrefix("/"),
                      !rawPath.contains("\0"),
                      !rawPath.split(separator: "/").contains("..") else { continue }
                let rawURL = URL(fileURLWithPath: rawPath, isDirectory: false)
                let resolvedRawPath = rawURL.resolvingSymlinksInPath().standardizedFileURL.path
                if isChildPath(resolvedRawPath, of: resolvedOutputDir) { continue }
                guard rawURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == resolvedStage1Crops,
                      let validated = CropPathResolver.resolve(cropsDir: stage1CropsDir, filename: rawURL.lastPathComponent),
                      SafeFiles.regular(rawURL, limit: stage2CropByteLimit) else { continue }
                cropPlans.append((index, validated, validated.lastPathComponent))
            }
        }

        guard !cropPlans.isEmpty else {
            return (request, nil)
        }

        let stagingDir = outputURL.appending(component: stage2StagedInputsFolder, directoryHint: .isDirectory)
        try resetStagingDirectory(stagingDir)
        do {
            let stagedCropsDir = stagingDir.appending(component: "crops", directoryHint: .isDirectory)
            try ProjectStorageLayout.checkDirectory(stagedCropsDir, create: true)
            var stagedByName: [String: String] = [:]
            for plan in cropPlans {
                if let existing = stagedByName[plan.stagedName] {
                    payload.cues[plan.index].cropPath = existing
                    continue
                }
                let destination = stagedCropsDir.appending(component: plan.stagedName, directoryHint: .notDirectory)
                try stageRegularFile(from: plan.source, to: destination, limit: stage2CropByteLimit)
                stagedByName[plan.stagedName] = destination.path
                payload.cues[plan.index].cropPath = destination.path
            }
        } catch {
            cleanupStagedInputs(stagingDir)
            throw error
        }

        var updated = request
        updated.selectiveReextract = payload
        return (updated, stagingDir)
    }

    /// Stages validated raw sign crops inside `Cache/<jobID>/raw_sign_ocr/staged_inputs/crops/` via
    /// `clonefile(CLONE_NOFOLLOW)` so the worker stays strictly confined to `outputDir`.
    private static func prepareRawSignInputs(for request: WorkerRequest) throws -> (WorkerRequest, URL?) {
        guard request.command == .rawSignOCR,
              var payload = request.rawSignOCR else {
            return (request, nil)
        }
        let rawOutputDir = payload.outputDir
        guard rawOutputDir.hasPrefix("/"),
              !rawOutputDir.contains("\0"),
              !rawOutputDir.split(separator: "/").contains("..") else {
            return (request, nil)
        }

        let outputURL = URL(fileURLWithPath: rawOutputDir, isDirectory: true).standardizedFileURL
        let jobDir = outputURL.deletingLastPathComponent()
        let cacheRoot = jobDir.deletingLastPathComponent()
        guard outputURL.lastPathComponent == "raw_sign_ocr",
              cacheRoot.lastPathComponent == "Cache",
              let jobUID = UUID(uuidString: payload.jobID),
              jobUID.uuidString == payload.jobID.uppercased(),
              jobDir.lastPathComponent == payload.jobID else {
            return (request, nil)
        }

        try ProjectStorageLayout.checkDirectory(outputURL, create: true)
        let stage1CropsDir = jobDir.appending(path: "stage1/crops", directoryHint: .isDirectory)
        let hasStage1Crops = try ProjectStorageLayout.checkDirectory(stage1CropsDir, create: false)
        let resolvedOutputDir = outputURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedStage1Crops = hasStage1Crops ? stage1CropsDir.resolvingSymlinksInPath().standardizedFileURL.path : nil

        var cropPlans: [(index: Int, source: URL, stagedName: String)] = []
        if let resolvedStage1Crops {
            for index in payload.crops.indices {
                let rawPath = payload.crops[index].cropPath
                guard rawPath.hasPrefix("/"),
                      !rawPath.contains("\0"),
                      !rawPath.split(separator: "/").contains("..") else { continue }
                let rawURL = URL(fileURLWithPath: rawPath, isDirectory: false)
                let resolvedRawPath = rawURL.resolvingSymlinksInPath().standardizedFileURL.path
                if isChildPath(resolvedRawPath, of: resolvedOutputDir) { continue }
                guard rawURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == resolvedStage1Crops,
                      let validated = CropPathResolver.resolve(cropsDir: stage1CropsDir, filename: rawURL.lastPathComponent),
                      SafeFiles.regular(rawURL, limit: stage2CropByteLimit) else { continue }
                cropPlans.append((index, validated, validated.lastPathComponent))
            }
        }

        guard !cropPlans.isEmpty else {
            return (request, nil)
        }

        let stagingDir = outputURL.appending(component: stage2StagedInputsFolder, directoryHint: .isDirectory)
        try resetStagingDirectory(stagingDir)
        do {
            let stagedCropsDir = stagingDir.appending(component: "crops", directoryHint: .isDirectory)
            try ProjectStorageLayout.checkDirectory(stagedCropsDir, create: true)
            var stagedByName: [String: String] = [:]
            for plan in cropPlans {
                if let existing = stagedByName[plan.stagedName] {
                    payload.crops[plan.index].cropPath = existing
                    continue
                }
                let destination = stagedCropsDir.appending(component: plan.stagedName, directoryHint: .notDirectory)
                try stageRegularFile(from: plan.source, to: destination, limit: stage2CropByteLimit)
                stagedByName[plan.stagedName] = destination.path
                payload.crops[plan.index].cropPath = destination.path
            }
        } catch {
            cleanupStagedInputs(stagingDir)
            throw error
        }

        var updated = request
        updated.rawSignOCR = payload
        return (updated, stagingDir)
    }

    /// Stages validated Stage 1 crops and preset style samples inside the Stage 2 `outputDir`
    /// when executing under the `Cache/<jobID>/stage2` layout, satisfying the worker's
    /// `output_dir` path-confinement check without modifying `worker/` or relaxing isolation.
    private static func prepareStage2Inputs(for request: WorkerRequest) throws -> (WorkerRequest, URL?) {
        guard request.command == .stage2OCR,
              var payload = request.stage2OCR else {
            return (request, nil)
        }
        let rawOutputDir = payload.outputDir
        guard rawOutputDir.hasPrefix("/"),
              !rawOutputDir.contains("\0"),
              !rawOutputDir.split(separator: "/").contains("..") else {
            return (request, nil)
        }

        let outputURL = URL(fileURLWithPath: rawOutputDir, isDirectory: true).standardizedFileURL
        let stageDir = outputURL.lastPathComponent == "stage2"
            ? outputURL
            : outputURL.deletingLastPathComponent()
        let jobDir = stageDir.deletingLastPathComponent()
        let cacheRoot = jobDir.deletingLastPathComponent()
        guard stageDir.lastPathComponent == "stage2",
              cacheRoot.lastPathComponent == "Cache",
              let jobUID = UUID(uuidString: payload.jobID),
              jobUID.uuidString == payload.jobID.uppercased(),
              jobDir.lastPathComponent == payload.jobID else {
            return (request, nil)
        }

        try ProjectStorageLayout.checkDirectory(outputURL, create: true)
        let cropsDir = jobDir.appending(path: "stage1/crops", directoryHint: .isDirectory)
        let hasCropsDir = try ProjectStorageLayout.checkDirectory(cropsDir, create: false)
        let baseRoot = cacheRoot.deletingLastPathComponent()
        let presetsDir = baseRoot.appending(component: "presets", directoryHint: .isDirectory)
        let hasPresetsDir = payload.styleSamples.isEmpty
            ? false
            : try ProjectStorageLayout.checkDirectory(presetsDir, create: false)

        let resolvedOutputDir = outputURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedCropsDir = hasCropsDir ? cropsDir.resolvingSymlinksInPath().standardizedFileURL.path : nil
        let resolvedPresetsDir = hasPresetsDir ? presetsDir.resolvingSymlinksInPath().standardizedFileURL.path : nil

        var cropPlans: [(index: Int, source: URL, stagedName: String)] = []
        if let resolvedCropsDir {
            for index in payload.cues.indices {
                let rawPath = payload.cues[index].cropPath
                guard rawPath.hasPrefix("/"),
                      !rawPath.contains("\0"),
                      !rawPath.split(separator: "/").contains("..") else { continue }
                let rawURL = URL(fileURLWithPath: rawPath, isDirectory: false)
                let resolvedRawPath = rawURL.resolvingSymlinksInPath().standardizedFileURL.path
                if isChildPath(resolvedRawPath, of: resolvedOutputDir) { continue }
                guard rawURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == resolvedCropsDir,
                      let validated = CropPathResolver.resolve(cropsDir: cropsDir, filename: rawURL.lastPathComponent),
                      SafeFiles.regular(rawURL, limit: stage2CropByteLimit) else { continue }
                cropPlans.append((index, validated, validated.lastPathComponent))
            }
        }

        var samplePlans: [(index: Int, source: URL, stagedName: String)] = []
        if let resolvedPresetsDir {
            for index in payload.styleSamples.indices {
                let rawPath = payload.styleSamples[index].imagePath
                guard rawPath.hasPrefix("/"),
                      !rawPath.contains("\0"),
                      !rawPath.split(separator: "/").contains("..") else { continue }
                let rawURL = URL(fileURLWithPath: rawPath, isDirectory: false)
                let resolvedRawPath = rawURL.resolvingSymlinksInPath().standardizedFileURL.path
                if isChildPath(resolvedRawPath, of: resolvedOutputDir) { continue }
                let samplesDir = rawURL.deletingLastPathComponent()
                let presetDir = samplesDir.deletingLastPathComponent()
                let presetsParent = presetDir.deletingLastPathComponent()
                guard samplesDir.lastPathComponent == "samples",
                      presetsParent.lastPathComponent == "presets",
                      presetsParent.resolvingSymlinksInPath().standardizedFileURL.path == resolvedPresetsDir,
                      let presetUID = UUID(uuidString: presetDir.lastPathComponent),
                      presetUID.uuidString == presetDir.lastPathComponent.uppercased(),
                      (try? ProjectStorageLayout.checkDirectory(samplesDir, create: false)) == true,
                      let validated = StyleSampleStorage.sampleFileURL(
                          rootDirectory: baseRoot,
                          presetUID: presetUID,
                          filename: rawURL.lastPathComponent
                      ),
                      FileManager.default.fileExists(atPath: validated.path),
                      SafeFiles.regular(rawURL, limit: stage2SampleByteLimit) else { continue }
                samplePlans.append((index, validated, "\(presetUID.uuidString)_\(validated.lastPathComponent)"))
            }
        }

        guard !cropPlans.isEmpty || !samplePlans.isEmpty else {
            return (request, nil)
        }

        let stagingDir = outputURL.appending(component: stage2StagedInputsFolder, directoryHint: .isDirectory)
        try resetStagingDirectory(stagingDir)
        do {
            if !cropPlans.isEmpty {
                let stagedCropsDir = stagingDir.appending(component: "crops", directoryHint: .isDirectory)
                try ProjectStorageLayout.checkDirectory(stagedCropsDir, create: true)
                var stagedByName: [String: String] = [:]
                for plan in cropPlans {
                    if let existing = stagedByName[plan.stagedName] {
                        payload.cues[plan.index].cropPath = existing
                        continue
                    }
                    let destination = stagedCropsDir.appending(component: plan.stagedName, directoryHint: .notDirectory)
                    try stageRegularFile(from: plan.source, to: destination, limit: stage2CropByteLimit)
                    stagedByName[plan.stagedName] = destination.path
                    payload.cues[plan.index].cropPath = destination.path
                }
            }

            if !samplePlans.isEmpty {
                let stagedSamplesDir = stagingDir.appending(component: "samples", directoryHint: .isDirectory)
                try ProjectStorageLayout.checkDirectory(stagedSamplesDir, create: true)
                var stagedByName: [String: String] = [:]
                for plan in samplePlans {
                    if let existing = stagedByName[plan.stagedName] {
                        payload.styleSamples[plan.index].imagePath = existing
                        continue
                    }
                    let destination = stagedSamplesDir.appending(component: plan.stagedName, directoryHint: .notDirectory)
                    try stageRegularFile(from: plan.source, to: destination, limit: stage2SampleByteLimit)
                    stagedByName[plan.stagedName] = destination.path
                    payload.styleSamples[plan.index].imagePath = destination.path
                }
            }
        } catch {
            cleanupStagedInputs(stagingDir)
            throw error
        }

        var updated = request
        updated.stage2OCR = payload
        return (updated, stagingDir)
    }

    private static func isChildPath(_ path: String, of directory: String) -> Bool {
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        return path.hasPrefix(prefix)
    }

    private static func resetStagingDirectory(_ directory: URL) throws {
        var info = stat()
        if lstat(directory.path, &info) == 0 {
            guard (info.st_mode & S_IFMT) == S_IFDIR else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.removeItem(at: directory)
        } else if errno != ENOENT {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try ProjectStorageLayout.checkDirectory(directory, create: true)
    }

    private static func stageRegularFile(from source: URL, to destination: URL, limit: Int) throws {
        if Darwin.clonefile(source.path, destination.path, UInt32(CLONE_NOFOLLOW)) == 0 {
            guard SafeFiles.regular(destination, limit: limit) else {
                try? FileManager.default.removeItem(at: destination)
                throw CocoaError(.fileReadNoPermission)
            }
            return
        }
        let code = errno
        guard code == EXDEV || code == ENOTSUP || code == ENOSYS else {
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        let data = try SafeFiles.read(source, limit: limit)
        try data.write(to: destination, options: .withoutOverwriting)
    }

    private static func cleanupStagedInputs(_ directory: URL?) {
        guard let directory else { return }
        var info = stat()
        guard lstat(directory.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Runs the zero-AI S-057 `align_karaoke` command and returns its timed bilingual document.
    public static func alignKaraoke(
        _ payload: WorkerAlignKaraokePayload,
        launch: WorkerLaunchConfiguration,
        processBox: WorkerProcessBox = WorkerProcessBox(),
        deadline: DispatchTime? = nil,
        onEvent: (@Sendable (WorkerEvent) -> Void)? = nil
    ) async throws -> KaraokeDocument {
        let execution = try await execute(
            request: .alignKaraoke(payload), launch: launch, processBox: processBox, deadline: deadline, onEvent: onEvent
        )
        guard let document = execution.terminalEvent.karaokeResult else {
            throw WorkerProtocolError.missingTerminalEvent
        }
        return document
    }

    /// Recursively discovers all descendant PIDs of `rootPID` using macOS `libproc` (`proc_listchildpids`).
    public static func descendantPIDs(of rootPID: pid_t) -> [pid_t] {
        guard rootPID > 0 else { return [] }
        var visited = Set<pid_t>()
        var result: [pid_t] = []
        var queue: [pid_t] = [rootPID]

        while let parent = queue.first {
            queue.removeFirst()
            for child in directChildPIDs(of: parent) where !visited.contains(child) && child != rootPID {
                visited.insert(child)
                result.append(child)
                queue.append(child)
            }
        }
        return result
    }

    public static func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if Darwin.kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    // Verify process birth times on escalation so recycled PIDs are never targeted.
    private static func birthTime(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, Int32(PROC_PIDTBSDINFO), 0, &info, size) == size else { return nil }
        return info.pbi_start_tvsec &* 1_000_000 &+ info.pbi_start_tvusec
    }

    public static func terminateProcessTree(rootPID: pid_t, graceMilliseconds: Int = 250) {
        terminateProcessTree(rootPID: rootPID, graceMilliseconds: graceMilliseconds, rootProcess: nil)
    }

    fileprivate static func terminateProcessTree(rootPID: pid_t, graceMilliseconds: Int = 250, rootProcess: Process?) {
        guard rootPID > 0, isProcessAlive(rootPID) else { return }
        let targets = Array(descendantPIDs(of: rootPID).reversed()) + [rootPID]
        let identities = targets.map { ($0, birthTime($0)) }
        for pid in targets { _ = Darwin.kill(pid, SIGTERM) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(graceMilliseconds)) {
            for (pid, birth) in identities {
                if pid == rootPID, let rootProcess {
                    if rootProcess.isRunning, rootProcess.processIdentifier == pid { _ = Darwin.kill(pid, SIGKILL) }
                } else if let birth, birthTime(pid) == birth {
                    _ = Darwin.kill(pid, SIGKILL)
                }
            }
        }
    }

    private static func directChildPIDs(of parentPID: pid_t) -> [pid_t] {
        let estimate = proc_listchildpids(parentPID, nil, 0)
        guard estimate > 0 else { return [] }
        var buffer = [pid_t](repeating: 0, count: Int(estimate) + 16)
        let count = buffer.withUnsafeMutableBytes {
            proc_listchildpids(parentPID, $0.baseAddress, Int32($0.count))
        }
        return count > 0 ? buffer.filter { $0 > 0 } : []
    }

    private static func runBlocking(
        requestData: Data, request: WorkerRequest, launch: WorkerLaunchConfiguration, id: UUID,
        processBox: WorkerProcessBox, deadline: DispatchTime?, onEvent: (@Sendable (WorkerEvent) -> Void)?
    ) throws -> WorkerExecutionResponse {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch.executablePath)
        process.arguments = launch.arguments
        process.currentDirectoryURL = launch.workingDirectory

        let safe = ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "PATH", "HF_HOME", "XDG_CACHE_HOME"]
        var env = ProcessInfo.processInfo.environment.filter { safe.contains($0.key) }
        let defaultPaths = ["/opt/homebrew/bin", "\(NSHomeDirectory())/.local/bin", "/usr/bin", "/bin"]
        env["PATH"] = (defaultPaths + (env["PATH"] ?? "").split(separator: ":").map(String.init)).joined(separator: ":")
        env.merge(launch.environmentOverrides) { _, value in value }
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        env["HTTPX_LOG_LEVEL"] = "warning"
        env["MLOS_PARENT_PID"] = String(getpid())
        process.environment = env

        let secrets = env.compactMap { name, value in
            !value.isEmpty && ["_API_KEY", "_TOKEN", "_SECRET"].contains(where: { name.hasSuffix($0) }) ? value : nil
        }
        func redact(_ text: String) -> String {
            var clean = text
            for secret in secrets { clean = clean.replacingOccurrences(of: secret, with: "[redacted]") }
            clean = clean.replacingOccurrences(
                of: #"(?i)https?://[^\s"']+"#, with: "[redacted URL]", options: .regularExpression
            )
            return clean.replacingOccurrences(
                of: #"(?i)(bearer\s+|(?:api[_-]?key|token|secret|key)\s*[:=]\s*)[^\s&"']+"#,
                with: "$1[redacted]", options: .regularExpression
            )
        }

        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        if let deadline, DispatchTime.now() >= deadline { throw URLError(.timedOut) }
        do {
            try processBox.launch(process, id: id)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw WorkerProtocolError.processLaunchFailed(redact(error.localizedDescription))
        }
        let rootPID = process.processIdentifier
        let handles = [output.fileHandleForReading, errors.fileHandleForReading, input.fileHandleForWriting]
        defer {
            for handle in handles { try? handle.close() }
            if process.isRunning {
                processBox.terminateTreeAndClear()
                process.waitUntilExit()
            }
        }

        var events: [WorkerEvent] = []
        var terminal: WorkerEvent?
        var observed = Set<pid_t>()
        var nextSample = DispatchTime.now()
        var lineBuffer = Data()
        var stderr = Data()
        var stderrTruncated = false
        let maxLine = 8 * 1024 * 1024
        var skipped = 0
        func consume(_ line: Data) {
            guard !line.isEmpty, terminal == nil else { return }
            let text = String(decoding: line, as: UTF8.self)
            do {
                var event = try WorkerProtocol.decodeEventLine(text)
                guard event.requestID == request.requestID, event.protocolVersion == request.protocolVersion,
                      event.protocolVersion == WorkerRequest.currentProtocolVersion, event.command == request.command
                else { throw WorkerProtocolError.invalidNDJSONLine("Mismatched envelope") }
                if let message = event.message { event.message = String(redact(message).prefix(4096)) }
                if let code = event.errorCode { event.errorCode = String(redact(code).prefix(128)) }
                if event.kind == .result || event.kind == .error { terminal = event }
                if events.count >= 512 { events.removeFirst(128) }
                events.append(event)
                onEvent?(event)
            } catch {
                if skipped < 5 {
                    let snippet = String(redact(text).prefix(160))
                    logger.warning("Ignoring worker stdout: \(snippet, privacy: .private)")
                }
                skipped += 1
            }
        }

        // Poll stdin as well: a verbose import may fill stdout before a large
        // NDJSON request can be written. Never block the cancellation path.
        var fds = handles.map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        fds[2].events = Int16(POLLOUT)
        guard fcntl(fds[2].fd, F_SETFL, O_NONBLOCK) != -1 else { throw POSIXError(.EIO) }
        var written = 0
        var buffer = [UInt8](repeating: 0, count: 32_768)
        while process.isRunning || fds[0].fd >= 0 || fds[1].fd >= 0 {
            guard !processBox.isCancelled else { throw CancellationError() }
            let now = DispatchTime.now()
            if let deadline, now >= deadline { throw URLError(.timedOut) }
            if now >= nextSample, process.isRunning {
                observed.formUnion(descendantPIDs(of: rootPID))
                nextSample = now + .seconds(1)
            }
            let ready = Darwin.poll(&fds, 3, 100)
            if ready < 0 {
                if errno == EINTR { continue }
                throw POSIXError(.EIO)
            }
            if fds[2].revents != 0 {
                let count = requestData.withUnsafeBytes { bytes in
                    Darwin.write(fds[2].fd, bytes.baseAddress?.advanced(by: written), bytes.count - written)
                }
                if count > 0 { written += count }
                if written == requestData.count || (count < 0 && errno != EAGAIN && errno != EINTR) {
                    try? handles[2].close()
                    fds[2].fd = -1
                }
            }
            for i in 0...1 where fds[i].revents != 0 {
                // Allow one delimiter byte after an exactly 8 MiB record.
                let limit = i == 0 ? min(buffer.count, max(1, maxLine - lineBuffer.count)) : buffer.count
                let n = buffer.withUnsafeMutableBytes { Darwin.read(fds[i].fd, $0.baseAddress, limit) }
                if n == 0 { fds[i].fd = -1; continue }
                if n < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    throw POSIXError(.EIO)
                }
                if i == 1 {
                    stderr.append(contentsOf: buffer.prefix(n))
                    if stderr.count > 32_768 {
                        stderrTruncated = true
                        stderr.removeFirst(stderr.count - 32_768)
                    }
                    continue
                }

                // Scan new bytes only and compact once per chunk. Data indices
                // need not start at zero after discarding a prefix.
                if lineBuffer.count == maxLine {
                    guard buffer[0] == 10 else {
                        throw WorkerProtocolError.invalidNDJSONLine("Worker line exceeds 8 MiB")
                    }
                    consume(lineBuffer)
                    lineBuffer.removeAll(keepingCapacity: true)
                    continue
                }
                let oldEnd = lineBuffer.endIndex
                lineBuffer.append(contentsOf: buffer.prefix(n))
                var start = lineBuffer.startIndex
                for offset in 0..<n where buffer[offset] == 10 {
                    let end = oldEnd + offset
                    consume(lineBuffer[start..<end])
                    start = end + 1
                }
                if start > lineBuffer.startIndex { lineBuffer.removeSubrange(..<start) }
            }
        }
        consume(lineBuffer)
        guard !processBox.isCancelled else { throw CancellationError() }
        if let terminal {
            if terminal.kind == .error {
                throw WorkerProtocolError.workerFailed(code: terminal.errorCode ?? "worker_error",
                                                       message: terminal.message ?? "Unknown worker error")
            }
            return WorkerExecutionResponse(terminalEvent: terminal, events: events, rootPID: rootPID,
                                           descendantPIDsObserved: Array(observed))
        }
        // At the ring boundary only a suffix of a credential may remain.
        if stderrTruncated {
            for secret in secrets {
                let bytes = Array(secret.utf8)
                if stderr.starts(with: bytes) { break }
                if let offset = bytes.indices.dropFirst().first(where: { stderr.starts(with: bytes[$0...]) }) {
                    stderr.removeFirst(bytes.count - offset)
                }
            }
        }
        let detail = redact(String(decoding: stderr, as: UTF8.self))
        if process.terminationStatus != 0 {
            throw WorkerProtocolError.processExitedNonZero(process.terminationStatus, detail)
        }
        throw WorkerProtocolError.missingTerminalEvent
    }
}

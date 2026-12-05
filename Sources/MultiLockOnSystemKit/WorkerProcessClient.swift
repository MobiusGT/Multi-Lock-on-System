import Darwin
import Foundation
import os

/// Launch configuration for executing `multi_lock_on_system_worker` over NDJSON `stdin`/`stdout`.
public struct WorkerLaunchConfiguration: Equatable, Sendable {
    public var executablePath: String
    public var arguments: [String]
    public var workingDirectory: URL
    /// Secrets (e.g., `GEMINI_API_KEY`) and environment overrides passed exclusively via process env,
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
    private let state = OSAllocatedUnfairLock<Process?>(initialState: nil)

    public init() {}

    public func store(_ process: Process) {
        state.withLock { $0 = process }
    }

    public func clearIfMatching(_ process: Process) {
        state.withLock { current in
            if current === process { current = nil }
        }
    }

    public var activePID: pid_t? {
        state.withLock { proc in
            guard let proc, proc.isRunning else { return nil }
            return proc.processIdentifier
        }
    }

    /// Terminates the tracked process AND every descendant PID cleanly (SIGTERM -> brief grace -> SIGKILL),
    /// ensuring zero orphaned Python worker processes remain after cancellation.
    public func terminateTreeAndClear() {
        let proc = state.withLock { current -> Process? in
            let p = current
            current = nil
            return p
        }
        guard let proc else { return }
        let rootPID = proc.processIdentifier
        guard rootPID > 0 else { return }
        WorkerProcessClient.terminateProcessTree(rootPID: rootPID)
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
    public static func execute(
        request: WorkerRequest,
        launch: WorkerLaunchConfiguration,
        processBox: WorkerProcessBox = WorkerProcessBox(),
        onEvent: (@Sendable (WorkerEvent) -> Void)? = nil
    ) async throws -> WorkerExecutionResponse {
        let requestData = try WorkerProtocol.encodeNDJSONLine(request)

        let detached = Task.detached(priority: .userInitiated) {
            try runBlocking(
                requestData: requestData,
                launch: launch,
                processBox: processBox,
                onEvent: onEvent
            )
        }

        return try await withTaskCancellationHandler {
            try await detached.value
        } onCancel: {
            detached.cancel()
            processBox.terminateTreeAndClear()
        }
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

    /// Terminates all descendants bottom-up, then `rootPID`, escalating from SIGTERM to SIGKILL if needed.
    public static func terminateProcessTree(rootPID: pid_t, graceMilliseconds: Int = 250) {
        guard rootPID > 0 else { return }
        let descendants = descendantPIDs(of: rootPID)
        // Kill children bottom-up first, then the root launcher (`uv` or `python`).
        let targets = descendants.reversed() + [rootPID]

        for pid in targets {
            _ = Darwin.kill(pid, SIGTERM)
        }

        let stepUs: useconds_t = 20_000 // 20 ms
        let maxSteps = max(1, graceMilliseconds / 20)
        for _ in 0..<maxSteps {
            if !targets.contains(where: { isProcessAlive($0) }) {
                return
            }
            usleep(stepUs)
        }

        // Re-scan in case the parent spawned a fresh child during shutdown.
        let remaining = (descendantPIDs(of: rootPID).reversed() + [rootPID])
            .filter { isProcessAlive($0) }
        for pid in remaining {
            _ = Darwin.kill(pid, SIGKILL)
        }
    }

    private static func directChildPIDs(of parentPID: pid_t) -> [pid_t] {
        let initialBytes = proc_listchildpids(parentPID, nil, 0)
        guard initialBytes > 0 else { return [] }
        let capacity = Int(initialBytes) / MemoryLayout<pid_t>.stride + 16
        var buffer = [pid_t](repeating: 0, count: capacity)
        let filledBytes = proc_listchildpids(
            parentPID,
            &buffer,
            Int32(buffer.count * MemoryLayout<pid_t>.stride)
        )
        guard filledBytes > 0 else { return [] }
        let count = Int(filledBytes) / MemoryLayout<pid_t>.stride
        return buffer.prefix(count).filter { $0 > 0 }
    }

    private static func runBlocking(
        requestData: Data,
        launch: WorkerLaunchConfiguration,
        processBox: WorkerProcessBox,
        onEvent: (@Sendable (WorkerEvent) -> Void)?
    ) throws -> WorkerExecutionResponse {
        if Task.isCancelled {
            throw CancellationError()
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch.executablePath)
        process.arguments = launch.arguments
        process.currentDirectoryURL = launch.workingDirectory

        var env = ProcessInfo.processInfo.environment
        let defaultPaths = ["/opt/homebrew/bin", "\(NSHomeDirectory())/.local/bin", "/usr/bin", "/bin"]
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = (defaultPaths + existingPath.split(separator: ":").map(String.init))
            .reduce(into: [String]()) { acc, part in
                if !part.isEmpty && !acc.contains(part) { acc.append(part) }
            }
            .joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        for (key, value) in launch.environmentOverrides {
            env[key] = value
        }
        process.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe

        // Drain stderr asynchronously so verbose library logs never deadlock the pipe buffer.
        let stderrBuffer = OSAllocatedUnfairLock<Data>(initialState: Data())
        errPipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            stderrBuffer.withLock { data in
                if data.count < 32_768 {
                    data.append(chunk)
                }
            }
        }

        do {
            try process.run()
        } catch {
            errPipe.fileHandleForReading.readabilityHandler = nil
            throw WorkerProtocolError.processLaunchFailed(error.localizedDescription)
        }

        let rootPID = process.processIdentifier
        processBox.store(process)

        if Task.isCancelled {
            errPipe.fileHandleForReading.readabilityHandler = nil
            try? inPipe.fileHandleForWriting.close()
            terminateProcessTree(rootPID: rootPID)
            processBox.clearIfMatching(process)
            throw CancellationError()
        }

        defer {
            errPipe.fileHandleForReading.readabilityHandler = nil
            try? inPipe.fileHandleForWriting.close()
            if process.isRunning {
                terminateProcessTree(rootPID: rootPID)
            }
            processBox.clearIfMatching(process)
        }

        // Write single NDJSON request line and close stdin so the worker exits cleanly after finishing.
        do {
            try inPipe.fileHandleForWriting.write(contentsOf: requestData)
            try inPipe.fileHandleForWriting.close()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw WorkerProtocolError.processLaunchFailed("Failed writing NDJSON request to worker stdin: \(error.localizedDescription)")
        }

        let reader = outPipe.fileHandleForReading
        var lineBuffer = Data()
        var events: [WorkerEvent] = []
        var terminalEvent: WorkerEvent?
        var observedDescendants = Set<pid_t>()

        func consumeCompleteLines() throws {
            while let newlineIdx = lineBuffer.firstIndex(of: 0x0A) {
                let slice = lineBuffer.prefix(upTo: newlineIdx)
                lineBuffer.removeSubrange(...newlineIdx)
                guard let text = String(data: slice, encoding: .utf8) else { continue }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }

                let event = try WorkerProtocol.decodeEventLine(trimmed)
                events.append(event)
                onEvent?(event)
                if event.kind == .result || event.kind == .error {
                    terminalEvent = event
                }
            }
        }

        while true {
            if Task.isCancelled {
                terminateProcessTree(rootPID: rootPID)
                throw CancellationError()
            }

            let children = descendantPIDs(of: rootPID)
            if !children.isEmpty {
                observedDescendants.formUnion(children)
            }

            let chunk = reader.availableData
            if chunk.isEmpty {
                break
            }
            lineBuffer.append(chunk)
            try consumeCompleteLines()
        }

        if !lineBuffer.isEmpty, let tail = String(data: lineBuffer, encoding: .utf8) {
            let trimmed = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let event = try WorkerProtocol.decodeEventLine(trimmed)
                events.append(event)
                onEvent?(event)
                if event.kind == .result || event.kind == .error {
                    terminalEvent = event
                }
            }
        }

        if Task.isCancelled {
            terminateProcessTree(rootPID: rootPID)
            throw CancellationError()
        }

        process.waitUntilExit()

        if let terminal = terminalEvent {
            if terminal.kind == .error {
                throw WorkerProtocolError.workerFailed(
                    code: terminal.errorCode ?? "worker_error",
                    message: terminal.message ?? "Unknown worker error"
                )
            }
            return WorkerExecutionResponse(
                terminalEvent: terminal,
                events: events,
                rootPID: rootPID,
                descendantPIDsObserved: Array(observedDescendants)
            )
        }

        let stderrText = stderrBuffer.withLock { String(data: $0, encoding: .utf8) ?? "" }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus != 0 {
            throw WorkerProtocolError.processExitedNonZero(process.terminationStatus, stderrText)
        }
        throw WorkerProtocolError.missingTerminalEvent
    }
}

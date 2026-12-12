import Darwin
import Foundation
import os

/// One cancellation scope, shared by sequential local tool invocations only.
/// Cancellation before launch is sticky. A watchdog applies to just its own process.
package final class LocalProcessBox: Sendable {
    package struct Output: Sendable {
        package let status: Int32
        package let stdout: Data
        package let stderr: Data
        package let stderrTruncated: Bool
        package var detail: String {
            String(decoding: stderr.isEmpty ? stdout : stderr, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private struct State: Sendable {
        var process: Process?
        var isCancelled = false
        var timedOut = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    package init() {}

    private func launch(_ process: Process) throws {
        try state.withLock {
            guard !$0.isCancelled, $0.process == nil else { throw CancellationError() }
            try process.run()
            $0.process = process
        }
    }

    package func cancel() { stop(expired: nil) }

    private func stop(expired: Process?) {
        let process = state.withLock { state -> Process? in
            if let expired, state.process !== expired { return nil }
            guard !state.isCancelled else { return nil }
            state.isCancelled = true
            state.timedOut = expired != nil
            return state.process
        }
        if let process { Self.terminateSafely(process) }
    }

    package static func terminateSafely(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.15) {
            if pid > 0, process.isRunning, process.processIdentifier == pid {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }

    private func checkCancellation() throws {
        try state.withLock {
            if $0.timedOut { throw URLError(.timedOut) }
            if $0.isCancelled { throw CancellationError() }
        }
    }

    package func run(
        executable: String, arguments: [String], timeout: TimeInterval? = nil,
        stdoutLimit: Int? = nil, stderrLimit: Int = 32_768
    ) async throws -> Output {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let output: Output = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try self.runBlocking(executable: executable, arguments: arguments, timeout: timeout,
                                             stdoutLimit: stdoutLimit, stderrLimit: stderrLimit)
                    })
                }
            }
            try Task.checkCancellation()
            return output
        } onCancel: {
            self.cancel()
        }
    }

    package func runBlocking(
        executable: String, arguments: [String], environment: [String: String]? = nil,
        timeout: TimeInterval? = nil, stdoutLimit: Int? = nil, stderrLimit: Int = 32_768
    ) throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try launch(process)
        defer { state.withLock { $0.process = nil } }
        if let timeout {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self, weak process] in
                if let process { self?.stop(expired: process) }
            }
        }

        // Multiplex both pipes. Keep draining after reaching a retention cap,
        // and don't hang on a descriptor inherited by a child after timeout.
        let handles = [stdout.fileHandleForReading, stderr.fileHandleForReading]
        var fds = handles.map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        defer { for handle in handles { try? handle.close() } }
        var data = [Data(), Data()]
        var truncated = false
        var buffer = [UInt8](repeating: 0, count: 32_768)
        do {
            while fds.contains(where: { $0.fd >= 0 }) {
                try checkCancellation()
                let ready = Darwin.poll(&fds, 2, 100)
                if ready < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(.EIO)
                }
                for i in fds.indices where fds[i].revents != 0 {
                    let n = buffer.withUnsafeMutableBytes { Darwin.read(fds[i].fd, $0.baseAddress, $0.count) }
                    if n == 0 { fds[i].fd = -1; continue }
                    if n < 0 {
                        if errno == EINTR || errno == EAGAIN { continue }
                        throw POSIXError(.EIO)
                    }
                    if i == 0, let limit = stdoutLimit {
                        data[i].append(contentsOf: buffer.prefix(min(n, max(0, limit - data[i].count))))
                    } else {
                        data[i].append(contentsOf: buffer.prefix(n))
                        if i == 1, data[i].count > stderrLimit {
                            truncated = true
                            data[i].removeFirst(data[i].count - stderrLimit)
                        }
                    }
                }
            }
        } catch {
            cancel()
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
        try checkCancellation()
        return Output(status: process.terminationStatus, stdout: data[0], stderr: data[1], stderrTruncated: truncated)
    }
}

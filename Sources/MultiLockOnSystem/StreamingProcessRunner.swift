import Foundation
import os

/// Runs external commands off the main actor, streaming stdout/stderr lines safely
/// and terminating cleanly on cancellation.
final class StreamingProcessRunner: Sendable {
    private let activeProcess = OSAllocatedUnfairLock<Process?>(initialState: nil)

    struct Result: Sendable {
        let exitCode: Int32
        let cancelled: Bool
    }

    func cancelCurrent() {
        let proc = activeProcess.withLock { $0 }
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    nonisolated func run(
        executable: String,
        arguments: [String],
        workingDirectory: URL? = nil,
        environmentOverrides: [String: String] = [:],
        onLine: @escaping @Sendable (String) -> Void
    ) async -> Result {
        await Task.detached(priority: .userInitiated) { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            if let workingDirectory {
                process.currentDirectoryURL = workingDirectory
            }
            var env = ProcessInfo.processInfo.environment
            let defaultPaths = ["/opt/homebrew/bin", "/usr/local/bin", "\(NSHomeDirectory())/.local/bin", "/usr/bin", "/bin"]
            let existingPath = env["PATH"] ?? ""
            let combinedPath = (defaultPaths + existingPath.split(separator: ":").map(String.init))
                .reduce(into: [String]()) { acc, part in
                    if !part.isEmpty && !acc.contains(part) { acc.append(part) }
                }
                .joined(separator: ":")
            env["PATH"] = combinedPath
            for (k, v) in environmentOverrides {
                env[k] = v
            }
            process.environment = env

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            let buffer = OSAllocatedUnfairLock<String>(initialState: "")
            pipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
                let data = handle.availableData
                guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                let completeLines: [String] = buffer.withLock { state in
                    state += chunk
                    var lines: [String] = []
                    while let range = state.range(of: "\n") {
                        let line = String(state[..<range.lowerBound]).trimmingCharacters(in: .newlines)
                        state.removeSubrange(..<range.upperBound)
                        if !line.isEmpty { lines.append(line) }
                    }
                    return lines
                }
                for line in completeLines {
                    onLine(line)
                }
            }

            self?.activeProcess.withLock { $0 = process }
            defer {
                pipe.fileHandleForReading.readabilityHandler = nil
                self?.activeProcess.withLock { current in
                    if current === process { current = nil }
                }
            }

            do {
                try process.run()
                process.waitUntilExit()
                let tail = buffer.withLock { state -> String in
                    let rem = state.trimmingCharacters(in: .whitespacesAndNewlines)
                    state = ""
                    return rem
                }
                if !tail.isEmpty {
                    onLine(tail)
                }
                let wasCancelled = process.terminationReason == .uncaughtSignal
                return Result(exitCode: process.terminationStatus, cancelled: wasCancelled)
            } catch {
                onLine("Error launching \(executable): \(error.localizedDescription)")
                return Result(exitCode: 1, cancelled: false)
            }
        }.value
    }
}

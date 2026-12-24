import Darwin
import Foundation
import os

// MARK: - 19f-1 Diagnostic logging

/// Removes API keys and auth tokens from any text before it is written, shown or copied. Running it twice changes nothing.
public enum DiagnosticRedactor {
    public static let mark = "[redacted]"

    /// Quotes may be escaped, because `worker.log` holds JSON with tracebacks in it.
    private static let rules: [(NSRegularExpression, String)] = {
        let quote = #"(?:\\*["'])?"#
        // `name: value`, `"name": "value"`, `name=value`, and the `('name', 'value')` of a Python header list.
        let separator = #"(?:\s*[:=]\s*|\\*["']\s*[:=,]\s*b?)"# + quote
        let value = #"[^\s"'\\,;&)}]+"#
        let patterns: [(String, String)] = [
            // The scheme, such as Bearer or Basic, goes with the credential.
            (#"(?i)((?:proxy-)?authorization"# + separator + #")(?:[a-z][\w-]*\s+)?"# + value, "$1\(mark)"),
            (#"(?i)([\w-]*api[-_]?key"# + separator + ")" + value, "$1\(mark)"),
            (#"(?i)(\b(?:[\w-]*[-_])?(?:token|secret|password)"# + separator + ")" + value, "$1\(mark)"),
            (#"(?i)(\b(?:bearer|deepl-auth-key)(?:\s+|%20))"# + value, "$1\(mark)"),
            (#"(?i)([?&](?:key|sig|signature|auth)=)"# + value, "$1\(mark)"),
            (#"(://)[^/\s"'@]+@"#, "$1\(mark)@"),
            (#"(?<![A-Za-z])sk-[\w-]{4,}"#, mark),
            (#"AIza[\w-]+"#, mark),
            (#"(?<![\w-])(?:AQ\.[\w-]{10,}|hf_\w{10,})"#, mark),
        ]
        return patterns.map { pattern, template in
            // The patterns are constants, and the tests run every one of them.
            (try! NSRegularExpression(pattern: pattern), template)
        }
    }()

    public static func redact(_ text: String) -> String {
        rules.reduce(text) { text, rule in
            rule.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
        }
    }

    /// For text that leaves the Mac: also without the name of the user's home folder.
    public static func redactForSharing(_ text: String) -> String {
        redact(text).replacingOccurrences(of: #"/Users/(?!Shared\b)[^/\s"'\\]+"#, with: "~", options: .regularExpression)
    }
}

/// Where `app.log` and the worker's `worker.log` go.
public enum DiagnosticLogLocation {
    /// The Python worker reads the same variable.
    public static let overrideKey = "MLS_LOG_DIR"
    public static let appLog = "app.log"
    public static let workerLog = "worker.log"

    public static let current = directory()

    /// `MLS_LOG_DIR`, or `~/Library/Logs/Multi Lock-on System`. A test or an isolated run without the variable gets a
    /// temporary folder, so it never writes into the user's logs.
    public static func directory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        processName: String = ProcessInfo.processInfo.processName,
        library: URL = .libraryDirectory
    ) -> URL {
        if let path = environment[overrideKey], !path.isEmpty {
            return URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
        }
        let isTest = ["swiftpm-testing-helper", "xctest"].contains(processName) || environment["APP_STORE"]?.isEmpty == false
        if isTest {
            return FileManager.default.temporaryDirectory
                .appending(path: "\(AppConstants.displayName) Logs-\(getpid())", directoryHint: .isDirectory)
        }
        return library.appending(path: "Logs/\(AppConstants.displayName)", directoryHint: .isDirectory)
    }

    /// The log to open for an error: the one it names, else `worker.log`, else the folder.
    public static func logToOpen(named path: String?, in directory: URL = current) -> URL {
        if let path, path.hasPrefix("/"), path.hasSuffix(".log"), isFile(URL(filePath: path)) { return URL(filePath: path) }
        let worker = directory.appending(path: workerLog)
        return isFile(worker) ? worker : directory
    }

    private static func isFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }
}

/// Writes each event to the unified log and to a rotating `app.log`. Everything is redacted first.
public final class DiagnosticLogger: Sendable {
    public enum Level: String, Sendable { case info = "INFO", warning = "WARNING", error = "ERROR" }

    public static let shared = DiagnosticLogger(directory: DiagnosticLogLocation.current)
    /// One event is one line, and a long one loses its end.
    static let lineLimit = 16_384

    public let directory: URL
    private let maxBytes: Int
    private let backups: Int
    private let system = Logger(subsystem: AppConstants.bundleIdentifier, category: "diagnostics")
    /// The file is written in order and never on the caller's thread.
    private let queue = DispatchQueue(label: "\(AppConstants.bundleIdentifier).diagnostics", qos: .utility)

    public init(directory: URL, maxBytes: Int = 5 * 1024 * 1024, backups: Int = 5) {
        (self.directory, self.maxBytes, self.backups) = (directory, maxBytes, backups)
    }

    public func log(_ level: Level, _ event: String, _ message: String = "", fields: KeyValuePairs<String, String?> = [:]) {
        let parts = [message] + fields.compactMap { name, value in value.flatMap { $0.isEmpty ? nil : "\(name)=\($0)" } }
        let text = DiagnosticRedactor.redact(parts.filter { !$0.isEmpty }.joined(separator: " "))
            .replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "\\n")
        let time = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let line = String("\(time) [\(level.rawValue)] \(event)\(text.isEmpty ? "" : " " + text)".prefix(Self.lineLimit))
        switch level {
        case .info: system.info("\(event, privacy: .public) \(text, privacy: .private)")
        case .warning: system.warning("\(event, privacy: .public) \(text, privacy: .private)")
        case .error: system.error("\(event, privacy: .public) \(text, privacy: .private)")
        }
        queue.async { self.append(Data((line + "\n").utf8)) }
    }

    /// Returns when every event so far is in the file.
    public func flush() { queue.sync {} }

    // MARK: File

    /// A log that cannot be written must never disturb the app.
    private func append(_ data: Data) {
        let files = FileManager.default
        let file = directory.appending(path: DiagnosticLogLocation.appLog)
        try? files.createDirectory(at: directory, withIntermediateDirectories: true)
        let size = (try? files.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        if size > 0, size + data.count > maxBytes { rotate(file) }
        let descriptor = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try? handle.write(contentsOf: data)
        try? handle.close()
    }

    /// `app.log` becomes `app.log.1`, and so on. The oldest one goes.
    private func rotate(_ file: URL) {
        func backup(_ number: Int) -> String { "\(file.path).\(number)" }
        guard backups > 0 else {
            _ = unlink(file.path)
            return
        }
        // `rename` replaces the file that is there.
        for number in stride(from: backups - 1, to: 0, by: -1) { _ = rename(backup(number), backup(number + 1)) }
        _ = rename(file.path, backup(1))
    }
}

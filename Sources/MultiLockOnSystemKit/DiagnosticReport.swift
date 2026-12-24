import Foundation
import Synchronization

// MARK: - 19f-1 Worker errors for banners

/// What the worker knows about an error (`19a-1`). Every field is optional, so an older worker still works.
public struct WorkerErrorDetails: Equatable, Codable, Sendable {
    public var rootCause: String?
    public var httpStatus: Int?
    public var modelID: String?
    public var stage: String?
    public var logPath: String?

    private enum CodingKeys: String, CodingKey {
        case rootCause = "root_cause", httpStatus = "http_status", modelID = "model_id", stage, logPath = "log_path"
    }

    public init(rootCause: String? = nil, httpStatus: Int? = nil, modelID: String? = nil, stage: String? = nil, logPath: String? = nil) {
        (self.rootCause, self.httpStatus, self.modelID, self.stage, self.logPath) = (rootCause, httpStatus, modelID, stage, logPath)
    }

    /// A field with a surprising type is left out. It must not hide the error itself.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            guard let value = try? values.decode(String.self, forKey: key), !value.isEmpty else { return nil }
            return String(value.prefix(4096))
        }
        rootCause = text(.rootCause)
        httpStatus = (try? values.decode(Int.self, forKey: .httpStatus)) ?? text(.httpStatus).flatMap(Int.init)
        modelID = text(.modelID)
        stage = text(.stage)
        logPath = text(.logPath)
    }

    public var isEmpty: Bool { self == WorkerErrorDetails() }

    /// The path stays whole, so that it still opens.
    func redacted(by redact: (String) -> String) -> Self {
        Self(rootCause: rootCause.map(redact), httpStatus: httpStatus, modelID: modelID.map(redact), stage: stage.map(redact), logPath: logPath)
    }
}

/// One readable sentence for a banner, such as `Gemini API 404: models/x is not found`.
enum WorkerErrorSummary {
    static let limit = 300

    static func text(code: String, message: String, details: WorkerErrorDetails?) -> String {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary: String
        if let status = details?.httpStatus {
            let reason = reason(in: message) ?? details?.rootCause ?? HTTPURLResponse.localizedString(forStatusCode: status)
            summary = "\(provider(of: details?.modelID)) \(status): \(reason)"
        } else if let cause = details?.rootCause {
            // An unexpected error has only the text of the outermost exception.
            if message.isEmpty || code == "internal_error" || code == "worker_error" {
                summary = cause
            } else {
                let core = cause.split(separator: ": ", maxSplits: 1).last.map(String.init) ?? cause
                summary = message.contains(core) ? message : "\(message) (\(cause))"
            }
        } else {
            summary = "Python worker error (\(code))" + (message.isEmpty ? "" : ": \(message)")
        }
        let line = DiagnosticRedactor.redact(summary).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? line.prefix(limit - 1) + "…" : line
    }

    private static func provider(of model: String?) -> String {
        var name = model?.lowercased() ?? ""
        if name.hasPrefix("models/") { name.removeFirst("models/".count) }
        if name.hasPrefix("gemini") { return "Gemini API" }
        if name.hasPrefix("claude") { return "Claude API" }
        if name.hasPrefix("gpt-"), !name.hasPrefix("gpt-oss") { return "OpenAI API" }
        return "HTTP"
    }

    /// The provider's own sentence from `HTTP 404 · {"error": {"message": "…"}}`. The body may be cut off, or be a Python `dict`.
    private static func reason(in message: String) -> String? {
        let body = message.replacing(#/^HTTP \d{3} · /#, with: "")
        guard !body.isEmpty else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)), let found = sentence(in: json) { return found }
        if let match = body.firstMatch(of: /["']message["']\s*:\s*(?:"((?:\\.|[^"\\])+)|'((?:\\.|[^'\\])+))/),
           let found = (match.1 ?? match.2).map(String.init)
        {
            return found.replacing("\\n", with: " ").replacing("\\\"", with: "\"").replacing("\\'", with: "'")
        }
        // A web page or other markup says nothing in a banner.
        return ["<", "{", "["].contains(where: body.hasPrefix) && !body.hasPrefix(DiagnosticRedactor.mark) ? nil : body
    }

    private static func sentence(in json: Any) -> String? {
        if let text = json as? String { return text.isEmpty ? nil : text }
        if let list = json as? [Any] { return list.first.flatMap(sentence) }
        guard let object = json as? [String: Any] else { return nil }
        return ["error", "message", "detail"].lazy.compactMap { object[$0].flatMap(sentence) }.first
    }
}

/// A failed worker run. The pages keep an error as text, so a banner finds the rest of it by that text.
public struct WorkerFailure: Equatable, Sendable {
    public var date: Date
    public var command: String
    public var summary: String
    public var code: String?
    /// All that the worker said, redacted.
    public var message: String?
    public var details: WorkerErrorDetails

    public init(date: Date = .now, command: String, error: any Error) {
        self.date = date
        self.command = command
        summary = error.localizedDescription
        details = WorkerErrorDetails()
        guard let error = error as? WorkerProtocolError else { return }
        message = DiagnosticRedactor.redact(error.diagnosticText)
        if case .workerFailed(let code, _, let found) = error {
            self.code = code
            details = found?.redacted(by: DiagnosticRedactor.redact) ?? details
        }
    }

    // MARK: Recent failures

    private static let recent = Mutex<[WorkerFailure]>([])

    /// Remembers a failure for its banner and logs it.
    static func record(_ error: any Error, for request: WorkerRequest, logger: DiagnosticLogger = .shared) {
        let failure = WorkerFailure(command: request.command.rawValue, error: error)
        recent.withLock {
            $0.append(failure)
            if $0.count > 20 { $0.removeFirst() }
        }
        let event = switch error as? WorkerProtocolError {
        case .processLaunchFailed: "worker_spawn_failed"
        case .processExitedNonZero, .missingTerminalEvent: "worker_exited"
        default: "worker_error"
        }
        logger.log(.error, event, failure.summary, fields: [
            "command": failure.command, "code": failure.code, "http_status": failure.details.httpStatus.map(String.init),
            "model": failure.details.modelID, "stage": failure.details.stage, "root_cause": failure.details.rootCause,
        ])
    }

    /// The latest failure that this text is about.
    public static func matching(_ text: String) -> WorkerFailure? {
        recent.withLock { $0.last { !$0.summary.isEmpty && text.contains($0.summary) } }
    }
}

// MARK: - 19f-1 Text to paste into an issue

/// Builds the text of **Copy Details** and **Copy Diagnostic Report**. Everything in it is redacted.
public struct DiagnosticReport: Sendable {
    public var version: String
    public var build: String
    public var system: String
    public var architecture: String
    public var directory: URL

    public init(
        version: String, build: String, system: String = ProcessInfo.processInfo.operatingSystemVersionString,
        architecture: String = Self.currentArchitecture, directory: URL = DiagnosticLogLocation.current
    ) {
        (self.version, self.build, self.system, self.architecture, self.directory) = (version, build, system, architecture, directory)
    }

    public static var currentArchitecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }

    /// The app, the engines and the end of both logs.
    public func text(engines: EngineConfiguration, logLines: Int = 200) -> String {
        let choices = Self.engineLines(engines).map { "- \($0)" }.joined(separator: "\n")
        return DiagnosticRedactor.redactForSharing("""
        ## \(AppConstants.displayName) Diagnostic Report

        \(environment)

        ### Engines

        \(choices)

        """) + "\n" + logSections(lines: logLines)
    }

    /// One error, with what the worker knew about it and the last few log lines.
    public func text(title: String, detail: String, failure: WorkerFailure?, logLines: Int = 20) -> String {
        var facts: [String] = []
        func add(_ name: String, _ value: String?) {
            if let value, !value.isEmpty { facts.append("- \(name): \(value)") }
        }
        if let failure {
            add("Time", failure.date.formatted(.iso8601))
            add("Stage", failure.details.stage ?? failure.command)
            add("Model", failure.details.modelID)
            add("HTTP status", failure.details.httpStatus.map(String.init))
            add("Error code", failure.code)
            add("Root cause", failure.details.rootCause)
            if failure.message != detail { add("Worker message", failure.message) }
            add("Log", failure.details.logPath)
        }
        return DiagnosticRedactor.redactForSharing("""
        ## \(title)

        \(detail)

        \((facts + [environment]).joined(separator: "\n"))

        """) + "\n" + logSections(lines: logLines)
    }

    private var environment: String {
        "- App: \(version) (\(build))\n- macOS: \(system)\n- Architecture: \(architecture)"
    }

    /// Engine and model names only, never an address or a key.
    static func engineLines(_ engines: EngineConfiguration) -> [String] {
        func line(_ stage: String, _ engine: String, _ model: String, isLAN: Bool = false) -> String {
            "\(stage): " + [engine, model, isLAN ? "LAN server" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        var lines = [
            "Pipeline Preset: \(EngineRegistry.matchingPreset(for: engines).title)",
            line("Stage 1", engines.stage1Engine.rawValue, ""),
            line("Stage 1.5", engines.stage15Engine.rawValue, engines.stage15Model, isLAN: engines.stage15RemoteServerID != nil),
            line("Stage 2", engines.stage2Engine.rawValue, engines.stage2Model, isLAN: engines.stage2RemoteServerID != nil),
        ]
        if engines.enableStage2Escalation {
            lines.append(line("Stage 2 escalation", engines.stage2EscalationProvider.rawValue, engines.stage2EscalationModel,
                              isLAN: engines.stage2EscalationRemoteServerID != nil))
        }
        return lines + [
            line("Stage 2.5 romanizer", engines.romanizerEngine.rawValue, ""),
            line("Stage 2.5 translator", engines.translatorEngine.rawValue, engines.translatorModel, isLAN: engines.stage25RemoteServerID != nil),
            line("Stage 3.5", engines.stage35Engine.rawValue, engines.stage35Model, isLAN: engines.stage35RemoteServerID != nil),
        ]
    }

    // MARK: Logs

    private static let tailBytes: UInt64 = 1024 * 1024
    private static let shownLineLimit = 1200

    /// Both logs share the lines. What one of them does not use goes to the other.
    private func logSections(lines: Int) -> String {
        let app = tail(DiagnosticLogLocation.appLog, lines: lines), worker = tail(DiagnosticLogLocation.workerLog, lines: lines)
        let workerCount = min(worker.count, max(lines / 2, lines - app.count))
        let appCount = min(app.count, lines - workerCount)
        return section(DiagnosticLogLocation.appLog, app.suffix(appCount)) + "\n" + section(DiagnosticLogLocation.workerLog, worker.suffix(workerCount))
    }

    private func section(_ name: String, _ lines: ArraySlice<String>) -> String {
        guard !lines.isEmpty else { return "### \(name)\n\nNo entries.\n" }
        let text = lines.map { line in
            let clean = DiagnosticRedactor.redactForSharing(line).replacingOccurrences(of: "```", with: "'''")
            // The start names the event, and the end of a traceback names the cause.
            guard clean.count > Self.shownLineLimit else { return clean }
            return clean.prefix(Self.shownLineLimit / 2) + " … " + clean.suffix(Self.shownLineLimit / 2)
        }
        return "### \(name) (last \(lines.count) lines)\n\n```text\n\(text.joined(separator: "\n"))\n```\n"
    }

    /// The last lines of a log. Right after a rotation, the file before it has the rest.
    func tail(_ name: String, lines: Int) -> [String] {
        let current = read(name)
        guard current.count < lines else { return current.suffix(lines) }
        return (read(name + ".1") + current).suffix(lines)
    }

    private func read(_ name: String) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: directory.appending(path: name)) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let start = size > Self.tailBytes ? size - Self.tailBytes : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return [] }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        // The first line may be cut in the middle of a key, which nothing could recognize.
        return start > 0 ? Array(lines.dropFirst()) : lines
    }
}

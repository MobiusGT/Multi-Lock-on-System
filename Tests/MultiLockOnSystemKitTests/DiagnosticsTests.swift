import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// Made-up keys. None of them may come out of anything.
private let secrets = ["AIzaSyFAKE-key_0123456789", "sk-proj-FAKE0123456789", "FAKEbearer.0123", "FAKEauth0123", "FAKEgoog0123", "FAKEquery0123"]

private let leaks = [
    "key \(secrets[0]) rejected", "OpenAI \(secrets[1])", "Bearer \(secrets[2])", "Authorization: Bearer \(secrets[2]) failed",
    "authorization=\(secrets[3])", "Authorization: Basic \(secrets[3])", "x-goog-api-key: \(secrets[4])",
    "https://host.example/v1?alt=sse&api_key=\(secrets[5])&x=1", "https://host.example/v1?key=\(secrets[5])",
    #"{"Authorization": "Bearer \#(secrets[2])", "x-goog-api-key": "\#(secrets[4])"}"#,
    #"{"traceback": "headers={\"authorization\": \"Bearer \#(secrets[2])\", 'x-goog-api-key': '\#(secrets[4])'}\n"}"#,
    "[(b'Authorization', b'Bearer \(secrets[2])'), ('x-goog-api-key', '\(secrets[4])')]",
    "MLOS_PRIMARY_API_KEY=\(secrets[5]) apiKey: \(secrets[5])", "DeepL-Auth-Key \(secrets[3]):fx", "https://me:\(secrets[3])@host.example/",
]

private func isClean(_ text: String) -> Bool { !secrets.contains(where: text.contains) }

private func withFolder<R>(_ body: (URL) throws -> R) throws -> R {
    let folder = FileManager.default.temporaryDirectory.appending(path: "mls-logs-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    return try body(folder)
}

@Suite("19f-1 Diagnostic log")
struct DiagnosticLoggerTests {
    @Test("Every kind of key goes, and a second pass changes nothing", arguments: leaks)
    func redaction(leak: String) {
        let clean = DiagnosticRedactor.redact(leak)
        #expect(isClean(clean) && clean.contains("[redacted]"), "\(clean)")
        #expect(DiagnosticRedactor.redact(clean) == clean)
    }

    @Test("Ordinary text stays", arguments: [
        "Gemini API 404: models/gemini-9 is not found", "Subtitle language sk-SK, risk-free", "Used 1200 tokens in 3 s", "Authorization failed",
    ])
    func ordinaryText(text: String) {
        #expect(DiagnosticRedactor.redact(text) == text)
    }

    @Test("MLS_LOG_DIR decides the folder, and a test never gets the real one")
    func folder() throws {
        let library = URL(filePath: "/Library-of-user", directoryHint: .isDirectory)
        func path(_ environment: [String: String], _ process: String = "MultiLockOnSystem") -> String {
            DiagnosticLogLocation.directory(environment: environment, processName: process, library: library).path
        }
        #expect(path([:]) == "/Library-of-user/Logs/Multi Lock-on System")
        #expect(path(["MLS_LOG_DIR": "/x/logs"]) == "/x/logs" && path(["MLS_LOG_DIR": "/x/logs"], "xctest") == "/x/logs")
        #expect(!path(["APP_STORE": "/x/a.store"]).hasPrefix(library.path) && !path([:], "swiftpm-testing-helper").hasPrefix(library.path))
        #expect(!DiagnosticLogger.shared.directory.path.hasPrefix(URL.libraryDirectory.path))
    }

    @Test("The first event makes the folder, each event is one line, and no key gets into the file")
    func writes() throws {
        try withFolder { root in
            let folder = DiagnosticLogLocation.directory(environment: ["MLS_LOG_DIR": root.appending(path: "a/b").path])
            let logger = DiagnosticLogger(directory: folder)
            for leak in leaks { logger.log(.error, "event", leak + "\nsecond line 字", fields: ["header": leak, "none": nil]) }
            logger.flush()
            let text = try String(contentsOf: folder.appending(path: "app.log"), encoding: .utf8)
            #expect(isClean(text) && text.contains("字") && !text.contains("none="))
            #expect(text.split(separator: "\n").count == leaks.count)
            #expect(text.split(separator: "\n").allSatisfy { $0.contains(" [ERROR] event ") })
        }
    }

    @Test("A full file moves on, and only five old ones stay")
    func rotation() throws {
        try withFolder { folder in
            let logger = DiagnosticLogger(directory: folder, maxBytes: 200)
            for number in 0..<40 { logger.log(.info, "event", "number-\(number)-" + String(repeating: "x", count: 60)) }
            logger.flush()
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            #expect(names == ["app.log", "app.log.1", "app.log.2", "app.log.3", "app.log.4", "app.log.5"])
            let texts = try names.map { try String(contentsOf: folder.appending(path: $0), encoding: .utf8) }
            #expect(texts.allSatisfy { $0.utf8.count <= 200 && $0.hasSuffix("\n") })
            #expect(texts[0].contains("number-39-") && !texts[1].contains("number-39-"))
        }
    }
}

@Suite("19f-1 Worker errors")
struct WorkerErrorDetailsTests {
    private func event(_ fields: String) throws -> WorkerEvent {
        try WorkerProtocol.decodeEventLine(#"{"protocolVersion":1,"requestID":"r","command":"stage2_ocr","kind":"error"\#(fields)}"#)
    }

    private func error(_ event: WorkerEvent) -> WorkerProtocolError {
        .workerFailed(code: event.errorCode ?? "worker_error", message: event.message ?? "", details: event.errorDetails)
    }

    @Test("An error with every new field names the provider, the status and the reason")
    func enriched() throws {
        let event = try event(#"""
        ,"errorCode":"provider_error","message":"HTTP 404 · {\n \"error\": {\"code\": 404, \"message\": \"models/gemini-x is not found\"}}",
        "root_cause":"ClientError: 404","http_status":404,"model_id":"gemini-x","stage":"stage2_ocr","log_path":"/tmp/l/worker.log"
        """#)
        #expect(event.errorDetails == WorkerErrorDetails(
            rootCause: "ClientError: 404", httpStatus: 404, modelID: "gemini-x", stage: "stage2_ocr", logPath: "/tmp/l/worker.log"
        ))
        let failure = error(event)
        #expect(failure.localizedDescription == "Gemini API 404: models/gemini-x is not found")
        // Key checks still see the provider's whole answer.
        #expect(failure.diagnosticText.contains(#""code": 404"#))
        let round = try JSONDecoder().decode(WorkerEvent.self, from: JSONEncoder().encode(event))
        #expect(round == event)
    }

    @Test("The reason is found in bodies that are cut off, Python text, a web page or missing", arguments: [
        (#"HTTP 429 · {"error": {"message": "Quota \"free\" is used up", "det"#, #"HTTP 429: Quota "free" is used up"#),
        ("HTTP 429 · {'error': {'message': 'Too many requests'}}", "HTTP 429: Too many requests"),
        ("HTTP 429 · <html><body>Busy</body></html>", "HTTP 429: RateLimit: slow down"),
        ("HTTP 429 · slow\n  down", "HTTP 429: slow down"),
        ("", "HTTP 429: RateLimit: slow down"),
    ])
    func reasons(message: String, summary: String) {
        let details = WorkerErrorDetails(rootCause: "RateLimit: slow down", httpStatus: 429, modelID: "org/gemini-like")
        #expect(WorkerProtocolError.workerFailed(code: "provider_error", message: message, details: details).localizedDescription == summary)
    }

    @Test("The root cause replaces a generic error and completes a specific one")
    func rootCauses() {
        let details = WorkerErrorDetails(rootCause: "ConnectError: Connection refused")
        func text(_ code: String, _ message: String) -> String {
            WorkerProtocolError.workerFailed(code: code, message: message, details: details).localizedDescription
        }
        #expect(text("internal_error", "Something broke") == "ConnectError: Connection refused")
        #expect(text("stage2_provider_error", "Stage 2 failed") == "Stage 2 failed (ConnectError: Connection refused)")
        #expect(text("stage2_provider_error", "Connection refused") == "Connection refused")
    }

    @Test("An old worker's error still decodes and reads as before")
    func legacy() throws {
        let event = try event(#","errorCode":"internal_error","message":"boom""#)
        #expect(event.errorDetails == nil && error(event).localizedDescription == "Python worker error (internal_error): boom")
        #expect(try error(self.event("")).localizedDescription == "Python worker error (worker_error)")
    }

    @Test("A field with a wrong type or null is left out, and the rest stays")
    func surprisingTypes() throws {
        let event = try event(#","message":"x","root_cause":["a"],"http_status":"503","model_id":7,"stage":null,"log_path":"""#)
        #expect(event.errorDetails == WorkerErrorDetails(httpStatus: 503))
        #expect(try self.event(#","message":"x","root_cause":null"#).errorDetails == nil)
    }

    @Test("No key gets into a banner, whatever the worker sends", arguments: leaks)
    func bannerRedaction(leak: String) {
        for status in [nil, 401] {
            let error = WorkerProtocolError.workerFailed(
                code: "internal_error", message: leak, details: .init(rootCause: leak, httpStatus: status, modelID: "gemini-x")
            )
            let failure = WorkerFailure(command: "stage2_ocr", error: error)
            #expect(isClean(error.localizedDescription) && isClean(failure.message ?? "") && isClean(failure.details.rootCause ?? ""))
        }
    }

    @Test("A worker that ends early shows the last line of its traceback")
    func earlyExit() {
        let error = WorkerProtocolError.processExitedNonZero(1, "Traceback:\n  File x\nImportError: no module\n\n")
        #expect(error.localizedDescription == "Python worker exited with status 1: ImportError: no module")
        #expect(error.diagnosticText.contains("File x"))
    }

    @Test("A real worker process gets the log folder, and its error reaches the log and the banner")
    func process() async throws {
        let id = UUID().uuidString
        let script = #"read line; id=$(echo "$line" | sed 's/.*"requestID":"\([^"]*\)".*/\1/'); "#
            + #"echo "{\"protocolVersion\":1,\"requestID\":\"$id\",\"command\":\"test_engine\",\"kind\":\"error\",\"errorCode\":\"internal_error\","#
            + #"\"message\":\"m\",\"root_cause\":\"Cause \#(id) \#(secrets[0])\",\"log_path\":\"$MLS_LOG_DIR/worker.log\"}""#
        let launch = WorkerLaunchConfiguration(
            executablePath: "/bin/sh", arguments: ["-c", script], workingDirectory: FileManager.default.temporaryDirectory
        )
        let request = WorkerRequest.testEngine(.init(stage: "stage2", engine: "geminiAPI", model: "gemini"))
        let error = await #expect(throws: WorkerProtocolError.self) { try await WorkerProcessClient.execute(request: request, launch: launch) }
        let summary = try #require(error).localizedDescription
        #expect(summary == "Cause \(id) [redacted]")
        let failure = try #require(WorkerFailure.matching("Stage 2 stopped. \(summary)"))
        #expect(failure.details.logPath == DiagnosticLogLocation.current.path + "/worker.log" && failure.command == "test_engine")
        DiagnosticLogger.shared.flush()
        let log = try String(contentsOf: DiagnosticLogLocation.current.appending(path: "app.log"), encoding: .utf8)
        #expect(log.contains("worker_error Cause \(id) [redacted]") && isClean(log))
    }
}

@Suite("19f-1 Diagnostic report")
struct DiagnosticReportTests {
    private func report(_ folder: URL) -> DiagnosticReport {
        DiagnosticReport(version: "9.8.7", build: "654", system: "Version 27.2", architecture: "arm64", directory: folder)
    }

    private func write(_ lines: [String], to name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appending(path: name))
    }

    @Test("It names the app, macOS, the engines and both logs, and leaves out keys, addresses and the home folder")
    func contents() throws {
        try withFolder { folder in
            try write(leaks + ["app /Users/somebody/Movies/a.mkv ```"], to: "app.log", in: folder)
            try write(leaks + ["worker"], to: "worker.log", in: folder)
            var engines = EngineConfiguration()
            engines.stage2Model = "gemini-test-model"
            engines.stage2CustomBaseURL = "https://private.example"
            let text = report(folder).text(engines: engines)
            for part in ["9.8.7 (654)", "Version 27.2", "arm64", "Stage 2: geminiAPI · gemini-test-model", "### app.log", "### worker.log"] {
                #expect(text.contains(part), "\(part)")
            }
            #expect(isClean(text) && !text.contains("private.example") && !text.contains("somebody") && text.contains("~/Movies/a.mkv"))
            #expect(text.components(separatedBy: "```").count == 5, "Two code blocks, which no log line can end")
        }
    }

    @Test("The logs share 200 lines, and one gets what the other leaves")
    func sharing() throws {
        try withFolder { folder in
            func counts() -> [Int] {
                let text = report(folder).text(engines: .init())
                return ["app-", "worker-"].map { text.components(separatedBy: "\n" + $0).count - 1 }
            }
            #expect(counts() == [0, 0] && report(folder).text(engines: .init()).contains("No entries."))
            try write((0..<300).map { "app-\($0)" }, to: "app.log", in: folder)
            #expect(counts() == [200, 0])
            try write((0..<300).map { "worker-\($0)" }, to: "worker.log", in: folder)
            #expect(counts() == [100, 100] && report(folder).text(engines: .init()).contains("app-299"))
            try write((0..<30).map { "app-\($0)" }, to: "app.log", in: folder)
            #expect(counts() == [30, 170])
        }
    }

    @Test("After a rotation the rest comes from the file before, and a huge log is read from its end")
    func tails() throws {
        try withFolder { folder in
            try write((0..<50).map { "old-\($0)" }, to: "app.log.1", in: folder)
            try write(["new"], to: "app.log", in: folder)
            #expect(report(folder).tail("app.log", lines: 3) == ["old-48", "old-49", "new"])
            // The cut goes through this line, so the start of its key is missing.
            let long = "AIza" + String(repeating: "k", count: 1024 * 1024)
            try write([long, "end"], to: "worker.log", in: folder)
            #expect(report(folder).tail("worker.log", lines: 200) == ["end"])
        }
    }

    @Test("Copy Details has the stage, model and status, and the log to open falls back step by step")
    func copiedError() throws {
        try withFolder { folder in
            #expect(DiagnosticLogLocation.logToOpen(named: nil, in: folder) == folder)
            try write(["context"], to: "worker.log", in: folder)
            let worker = folder.appending(path: "worker.log")
            let details = WorkerErrorDetails(
                rootCause: "Cause \(secrets[1])", httpStatus: 404, modelID: "gemini-x", stage: "stage2_ocr", logPath: worker.path
            )
            let error = WorkerProtocolError.workerFailed(code: "provider_error", message: "HTTP 404 · \(secrets[0])", details: details)
            let failure = WorkerFailure(command: "stage2_ocr", error: error)
            let text = report(folder).text(title: "Extraction Issue", detail: failure.summary, failure: failure)
            for part in ["## Extraction Issue", "Gemini API 404", "Stage: stage2_ocr", "Model: gemini-x", "HTTP status: 404", "context"] {
                #expect(text.contains(part), "\(part)")
            }
            #expect(isClean(text))
            #expect(DiagnosticLogLocation.logToOpen(named: worker.path, in: folder).path == worker.path)
            for name in [nil, "/missing/worker.log", "/etc/hosts", "relative.log"] {
                #expect(DiagnosticLogLocation.logToOpen(named: name, in: folder).path == worker.path)
            }
        }
    }
}

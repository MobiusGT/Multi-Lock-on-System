import Foundation
@testable import MultiLockOnSystemKit
import os
import Testing

@Suite("18g GPU memory limit: values and commands")
struct MetalWiredLimitPlannerTests {
    @Test("Every RAM size has its own limit", arguments: [
        (16, 12_288), (24, 20_480), (32, 27_648), (36, 31_744), (48, 43_008), (64, 57_344), (96, 88_064), (128, 114_688),
        // 192 GB without the reserve of 16 GB would be 91.7% of the RAM. 90% is the hard limit.
        (192, 176_128),
    ])
    func tiers(ramGB: Int, limitMB: Int) {
        #expect(MetalWiredLimitPlanner.experimentalLimitMB(physicalMB: ramGB * 1_024, defaultLimitMB: ramGB * 1_024 / 3 * 2) == limitMB)
    }

    @Test("The limit is never over 90% of the RAM, never below the macOS default, and more RAM never lowers it")
    func bounds() {
        var last = 0
        for ramGB in 8...512 {
            let physical = ramGB * 1_024
            for share in [0.67, 0.75, 0.78] {
                let standard = Int(Double(physical) * share)
                let limit = MetalWiredLimitPlanner.experimentalLimitMB(physicalMB: physical, defaultLimitMB: standard)
                #expect(limit >= standard && Double(limit) <= Double(physical) * 0.9, "\(ramGB) GB")
            }
            let limit = MetalWiredLimitPlanner.experimentalLimitMB(physicalMB: physical, defaultLimitMB: 0)
            #expect(limit >= last && limit % 1_024 == 0, "\(ramGB) GB")
            last = limit
        }
    }

    @Test("A limit that is set does not count as the macOS default")
    func defaults() {
        #expect(MetalWiredLimitPlanner.defaultLimitMB(physicalMB: 32_768, metalWorkingSetMB: 25_559, currentLimitMB: 0) == 25_559)
        #expect(MetalWiredLimitPlanner.defaultLimitMB(physicalMB: 32_768, metalWorkingSetMB: 30_000, currentLimitMB: 30_000) == 24_576)
        #expect(MetalWiredLimitPlanner.defaultLimitMB(physicalMB: 32_768, metalWorkingSetMB: nil, currentLimitMB: 0) == 24_576)
    }

    private func decision(
        _ mode: MemoryBudgetMode = .experimental, model: Double?, current: Int = 0
    ) -> MetalWiredLimitPlanner.Decision {
        MetalWiredLimitPlanner.decision(
            mode: mode, modelRAMGB: model, safeBudgetGB: 24, physicalMB: 32_768, defaultLimitMB: 25_559, currentLimitMB: current
        )
    }

    @Test("Only Experimental Mode with a model over the safe budget raises the limit")
    func gating() {
        #expect(decision(model: 26) == .raise(toMB: 27_648, restoreMB: 0))
        #expect(decision(model: 24) == .keep && decision(model: 20.5) == .keep && decision(model: nil) == .keep)
        #expect(decision(.safeAuto, model: 26) == .keep && decision(.custom, model: 26) == .keep)
        // Set by hand: high enough stays as it is, a lower one comes back after the job.
        #expect(decision(model: 26, current: 27_648) == .keep && decision(model: 26, current: 30_000) == .keep)
        #expect(decision(model: 26, current: 20_000) == .raise(toMB: 27_648, restoreMB: 20_000))
    }

    @Test("Commands and labels name the exact value, and only the commands for Terminal contain sudo")
    func commands() {
        #expect(MetalWiredLimitPlanner.command(limitMB: 27_648) == "sudo sysctl iogpu.wired_limit_mb=27648")
        #expect(MetalWiredLimitPlanner.command(limitMB: 0) == "sudo sysctl iogpu.wired_limit_mb=0")
        #expect(MetalWiredLimitPlanner.label(limitMB: 27_648) == "27 GB (27,648 MB)")
        #expect(MetalWiredLimitPlanner.label(limitMB: 25_559) == "25.0 GB (25,559 MB)")

        let script = MetalWiredLimitPlanner.leaseScript(limitMB: 27_648, restoreMB: 0, leasePath: "/tmp/it's here.lease", appPID: 42)
        #expect(script.contains(#"LEASE='/tmp/it'\''s here.lease'; APP=42; SYSCTL='/usr/sbin/sysctl'"#))
        #expect(script.contains(#"-w "$NAME=27648""#) && script.contains(#"-w "$NAME=0""#) && script.contains(#"kill -0 "$APP""#))
        #expect(script.hasSuffix(">/dev/null 2>&1 </dev/null &"))
        #expect(!script.contains("sudo") && !MetalWiredLimitPlanner.resetScript().contains("sudo"))
        #expect(AdministratorScript.arguments.contains { $0.hasSuffix("with administrator privileges") })
    }

    @Test("A no in the prompt is told apart from an error, in every language")
    func answers() {
        #expect(AdministratorScript.error(forOutput: "0:97: execution error: Vom Benutzer abgebrochen. (-128)") == .declined(limitMB: 0))
        #expect(AdministratorScript.error(forOutput: "execution error: sysctl: unknown oid (1)") == .failed("execution error: sysctl: unknown oid (1)"))
        #expect(MetalWiredLimitError.declined(limitMB: 27_648).localizedDescription.contains("administrator request was canceled"))
    }

    @Test("Only MLX models that the worker loads itself count")
    func models() {
        func qa(_ engine: String, _ base: String? = nil) -> WorkerRequest {
            .stage35QA(.init(jobID: "j", sourceLanguage: "jpn", engine: engine, model: "org/m", baseURL: base, cues: [], outputDir: "/tmp"))
        }
        func ocr(_ engine: Stage2VisionEngine) -> WorkerRequest {
            .stage2OCR(.init(jobID: "j", engine: engine.rawValue, model: "org/v", cues: [], outputDir: "/tmp"))
        }
        #expect(qa("localLLM").localMLXModels == ["org/m"])
        #expect(qa("localLLM", "http://127.0.0.1:8080").localMLXModels.isEmpty && qa("geminiAPI").localMLXModels.isEmpty)
        #expect(ocr(.mlxVLM).localMLXModels == ["org/v"] && ocr(.geminiAPI).localMLXModels.isEmpty)
        let whisper = WorkerRequest.stage15STT(.init(jobID: "j", audioWavPath: "/tmp/a.wav", sourceLanguage: "jpn", engine: "mlxWhisper", model: "org/w", outputDir: "/tmp"))
        #expect(whisper.localMLXModels.isEmpty)
    }
}

/// A kernel setting in a file, and an administrator who runs the real script as the current user. No test uses `sudo`,
/// `osascript` or the real setting.
final class FakeMac: Sendable {
    enum Answer { case yes, no, never }

    let folder: URL
    private let prompts = OSAllocatedUnfairLock(initialState: 0)
    private let answer: OSAllocatedUnfairLock<Answer>

    init(limit: Int = 0, answer: Answer = .yes) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "mls-18g-\(UUID().uuidString)", directoryHint: .isDirectory)
        self.answer = OSAllocatedUnfairLock(initialState: answer)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "\(limit)".write(to: limitFile, atomically: true, encoding: .utf8)
        try """
        #!/bin/sh
        case "$1" in
          -w) echo "limit ${2#*=}" >> '\(logFile.path)'; printf '%s' "${2#*=}" > '\(limitFile.path).new' && mv '\(limitFile.path).new' '\(limitFile.path)';;
          -n) cat '\(limitFile.path)';;
        esac
        """.write(to: sysctl, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sysctl.path)
    }

    var limitFile: URL { folder.appending(path: "limit") }
    var logFile: URL { folder.appending(path: "log") }
    var requestFile: URL { folder.appending(path: "requests") }
    var sysctl: URL { folder.appending(path: "sysctl") }
    var limit: Int { (try? String(contentsOf: limitFile, encoding: .utf8)).flatMap { Int($0) } ?? -1 }
    var log: [String] { ((try? String(contentsOf: logFile, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    var promptCount: Int { prompts.withLock { $0 } }
    var leases: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".lease") } }

    func setAnswer(_ new: Answer) { answer.withLock { $0 = new } }
    func remove() { try? FileManager.default.removeItem(at: folder) }

    func system(appPID: Int32 = getpid()) -> MetalWiredLimitLeaseManager.System {
        var system = MetalWiredLimitLeaseManager.System(
            currentLimitMB: { self.limit },
            runAsAdministrator: { script, _ in
                self.prompts.withLock { $0 += 1 }
                switch self.answer.withLock({ $0 }) {
                case .yes: try await Self.shell(script)
                case .no: throw MetalWiredLimitError.declined(limitMB: 0)
                case .never: try await Task.sleep(for: .seconds(60))
                }
            },
            leaseDirectory: folder, appPID: appPID
        )
        system.sysctlPath = sysctl.path
        return system
    }

    /// Experimental Mode on a 32 GB Mac with one model over the safe budget and one within it.
    func manager(mode: MemoryBudgetMode = .experimental) async -> MetalWiredLimitLeaseManager {
        let manager = MetalWiredLimitLeaseManager(system: system())
        await manager.setPolicy {
            MetalWiredLimitPolicy(
                mode: mode, safeBudgetGB: 24, physicalMB: 32_768, defaultLimitMB: 25_559, modelRAMGB: ["org/large": 26, "org/small": 9.8]
            )
        }
        return manager
    }

    static func shell(_ script: String) async throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", script]
        try process.run()
        while process.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        guard process.terminationStatus == 0 else { throw MetalWiredLimitError.failed("exit \(process.terminationStatus)") }
    }

    func waitForLimit(_ value: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while limit != value, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(limit == value)
    }

    /// A worker that writes down the limit it finds at its start, its request, and when it ends.
    /// - Parameter child: Shell commands that go on after the worker itself has ended.
    func launch(
        _ command: WorkerCommand = .stage35QA, answers: Bool = true, seconds: Double = 0.2, child: String? = nil
    ) -> WorkerLaunchConfiguration {
        let event = #"{"protocolVersion":1,"requestID":"r","command":"\#(command.rawValue)","kind":"result"}"#
        return WorkerLaunchConfiguration(
            executablePath: "/bin/sh",
            arguments: ["-c", """
            echo "worker starts at $(cat '\(limitFile.path)')" >> '\(logFile.path)'
            read -r request
            printf '%s\\n' "$request" >> '\(requestFile.path)'
            \(child.map { "( \($0) ) >/dev/null 2>&1 </dev/null &" } ?? "")
            sleep \(seconds)
            \(answers ? "echo '\(event)'" : "exit 7")
            echo "worker ends at $(cat '\(limitFile.path)')" >> '\(logFile.path)'
            """],
            workingDirectory: folder, environmentOverrides: [:]
        )
    }
}

@Suite("18g GPU memory limit: one lease per job or queue")
struct MetalWiredLimitLeaseTests {
    private func request(_ model: String = "org/large") -> WorkerRequest {
        .stage35QA(.init(jobID: "j", sourceLanguage: "jpn", engine: "localLLM", model: model, cues: [], outputDir: "/tmp"), requestID: "r")
    }

    @Test("The limit goes up before the worker starts and down after it has ended, with one prompt")
    func order() async throws {
        let mac = try FakeMac(), manager = await mac.manager()
        defer { mac.remove() }
        _ = try await WorkerProcessClient.execute(request: request(), launch: mac.launch(), wiredLimit: manager, localModels: LocalModelGate())
        #expect(mac.leases.isEmpty)
        try await mac.waitForLimit(0)
        #expect(mac.log == ["limit 27648", "worker starts at 27648", "worker ends at 27648", "limit 0"])
        #expect(mac.promptCount == 1)
        #expect(await manager.active == nil)
    }

    @Test("A job within the safe budget, another mode or no policy never asks")
    func notNeeded() async throws {
        let mac = try FakeMac()
        defer { mac.remove() }
        _ = try await WorkerProcessClient.execute(request: request("org/small"), launch: mac.launch(), wiredLimit: mac.manager(), localModels: LocalModelGate())
        _ = try await WorkerProcessClient.execute(request: request(), launch: mac.launch(), wiredLimit: mac.manager(mode: .safeAuto), localModels: LocalModelGate())
        let plain = MetalWiredLimitLeaseManager(system: mac.system())
        _ = try await WorkerProcessClient.execute(request: request(), launch: mac.launch(), wiredLimit: plain, localModels: LocalModelGate())
        #expect(mac.promptCount == 0 && mac.limit == 0)
    }

    @Test("A queue asks once and keeps the limit between its workers")
    func queue() async throws {
        let mac = try FakeMac(), manager = await mac.manager()
        defer { mac.remove() }
        try await MetalWiredLimitLeaseManager.keepingLimit(in: manager) {
            for _ in 1...3 {
                _ = try await WorkerProcessClient.execute(request: request(), launch: mac.launch(seconds: 0), wiredLimit: manager, localModels: LocalModelGate())
                try await Task.sleep(for: .milliseconds(400))
                #expect(mac.limit == 27_648)
            }
            #expect(await manager.active?.limitMB == 27_648)
        }
        try await mac.waitForLimit(0)
        #expect(mac.promptCount == 1)
        #expect(mac.log.filter { $0.hasPrefix("limit") } == ["limit 27648", "limit 0"])
    }

    @Test("Two jobs at the same time share one prompt, and the last one ends the lease")
    func shared() async throws {
        let mac = try FakeMac(), manager = await mac.manager(), gate = LocalModelGate()
        defer { mac.remove() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 1...2 {
                group.addTask {
                    _ = try await WorkerProcessClient.execute(
                        request: request(), launch: mac.launch(seconds: 1), wiredLimit: manager, localModels: gate
                    )
                }
            }
            // 18j: one runs after the other, and the one that waits keeps the limit up.
            try await group.next()
            #expect(await manager.active != nil)
            try await group.waitForAll()
        }
        #expect(mac.log.filter { $0.hasPrefix("worker ends") } == ["worker ends at 27648", "worker ends at 27648"])
        try await mac.waitForLimit(0)
        #expect(mac.promptCount == 1)
    }

    @Test("The next job waits for the reset of the last one, so its own limit stays")
    func consecutive() async throws {
        let mac = try FakeMac(), manager = await mac.manager()
        defer { mac.remove() }
        for _ in 1...2 {
            _ = try await WorkerProcessClient.execute(request: request(), launch: mac.launch(seconds: 1.3), wiredLimit: manager, localModels: LocalModelGate())
        }
        try await mac.waitForLimit(0)
        #expect(mac.promptCount == 2)
        #expect(mac.log.filter { $0.hasPrefix("worker") }.allSatisfy { $0.hasSuffix("at 27648") })
        #expect(mac.log.filter { $0.hasPrefix("limit") } == ["limit 27648", "limit 0", "limit 27648", "limit 0"])
    }

    @Test("A limit that was set by hand is never lost")
    func manualLimit() async throws {
        let high = try FakeMac(limit: 28_672), low = try FakeMac(limit: 20_000)
        defer { high.remove(); low.remove() }
        _ = try await WorkerProcessClient.execute(request: request(), launch: high.launch(), wiredLimit: high.manager(), localModels: LocalModelGate())
        #expect(high.promptCount == 0 && high.limit == 28_672)
        _ = try await WorkerProcessClient.execute(request: request(), launch: low.launch(), wiredLimit: low.manager(), localModels: LocalModelGate())
        try await low.waitForLimit(20_000)
        #expect(low.log.first == "limit 27648" && low.log.last == "limit 20000")

        // Set while the job ran: the watcher leaves it alone.
        let changed = try FakeMac(), manager = await changed.manager()
        defer { changed.remove() }
        let job = Task { try await WorkerProcessClient.execute(request: request(), launch: changed.launch(seconds: 0.6), wiredLimit: manager, localModels: LocalModelGate()) }
        while await manager.active == nil { try await Task.sleep(for: .milliseconds(5)) }
        try "26000".write(to: changed.limitFile, atomically: true, encoding: .utf8)
        _ = try await job.value
        try await Task.sleep(for: .milliseconds(1_500))
        #expect(changed.limit == 26_000)
    }

    @Test("A no fails the job before its worker starts, and a queue does not ask again")
    func declined() async throws {
        let mac = try FakeMac(answer: .no), manager = await mac.manager()
        defer { mac.remove() }
        func run() async throws { _ = try await WorkerProcessClient.execute(request: request(), launch: mac.launch(), wiredLimit: manager, localModels: LocalModelGate()) }
        await #expect(throws: MetalWiredLimitError.declined(limitMB: 27_648)) { try await run() }
        #expect(mac.promptCount == 1)
        await MetalWiredLimitLeaseManager.keepingLimit(in: manager) {
            for _ in 1...3 { await #expect(throws: MetalWiredLimitError.declined(limitMB: 27_648)) { try await run() } }
        }
        #expect(mac.promptCount == 2 && mac.log.isEmpty && mac.leases.isEmpty && mac.limit == 0)
        // The next start asks again.
        mac.setAnswer(.yes)
        try await run()
        #expect(mac.promptCount == 3)
        try await mac.waitForLimit(0)
    }

    @Test("Stop ends the wait for the prompt, for a canceled task and for the Stop button of a runner")
    func canceledPrompt() async throws {
        let mac = try FakeMac(answer: .never), manager = await mac.manager()
        defer { mac.remove() }
        for stopsBox in [false, true] {
            let box = WorkerProcessBox()
            let job = Task { try await WorkerProcessClient.execute(request: request(), launch: mac.launch(), processBox: box, wiredLimit: manager, localModels: LocalModelGate()) }
            while mac.leases.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            let start = ContinuousClock.now
            if stopsBox { box.terminateTreeAndClear() } else { job.cancel() }
            await #expect(throws: CancellationError.self) { try await job.value }
            #expect(ContinuousClock.now - start < .seconds(1))
            while !mac.leases.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        }
        #expect(mac.log.isEmpty && mac.limit == 0)
        #expect(await manager.active == nil)
    }

    @Test("A worker that fails or is stopped gives the limit back after its last process has ended")
    func failures() async throws {
        let mac = try FakeMac(), manager = await mac.manager()
        defer { mac.remove() }
        await #expect(throws: (any Error).self) {
            try await WorkerProcessClient.execute(request: request(), launch: mac.launch(answers: false), wiredLimit: manager, localModels: LocalModelGate())
        }
        try await mac.waitForLimit(0)

        let box = WorkerProcessBox()
        let job = Task { try await WorkerProcessClient.execute(request: request(), launch: mac.launch(seconds: 30), processBox: box, wiredLimit: manager, localModels: LocalModelGate()) }
        while box.activePID == nil { try await Task.sleep(for: .milliseconds(5)) }
        let pid = try #require(box.activePID)
        // Stop it as soon as it has a child, before the client counts the children again.
        while mac.log.last?.hasPrefix("worker starts") != true { try await Task.sleep(for: .milliseconds(5)) }
        var children: [pid_t] = []
        while children.isEmpty { children = WorkerProcessClient.descendantPIDs(of: pid) }
        job.cancel()
        await #expect(throws: CancellationError.self) { try await job.value }
        // An ended process that macOS has not cleaned up yet has no birth time any more.
        #expect(!children.isEmpty && ([pid] + children).allSatisfy { WorkerProcessClient.birthTime($0) == nil })
        try await mac.waitForLimit(0)
    }

    @Test("When the app is gone, the watcher sets the old value without it")
    func crash() async throws {
        let mac = try FakeMac()
        defer { mac.remove() }
        let app = Process()
        app.executableURL = URL(filePath: "/bin/sleep")
        app.arguments = ["30"]
        try app.run()
        let lease = mac.folder.appending(path: "a.lease")
        try Data().write(to: lease)
        try await FakeMac.shell(MetalWiredLimitPlanner.leaseScript(
            limitMB: 27_648, restoreMB: 0, leasePath: lease.path, appPID: app.processIdentifier, sysctlPath: mac.sysctl.path
        ))
        #expect(mac.limit == 27_648)
        app.terminate()
        app.waitUntilExit()
        try await mac.waitForLimit(0)
        #expect(FileManager.default.fileExists(atPath: lease.path))

        // A script that starts after its job was canceled changes nothing.
        await #expect(throws: MetalWiredLimitError.failed("exit 3")) {
            try await FakeMac.shell(MetalWiredLimitPlanner.leaseScript(
                limitMB: 27_648, restoreMB: 0, leasePath: "/nonexistent.lease", appPID: getpid(), sysctlPath: mac.sysctl.path
            ))
        }
        #expect(mac.limit == 0)
    }
}

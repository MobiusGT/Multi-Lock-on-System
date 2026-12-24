import Foundation
@testable import MultiLockOnSystemKit
import os
import Testing

@Suite("18j One local model in memory at a time")
struct LocalModelGateTests {
    private func stt(_ engine: String = "mlxWhisper", moss: String? = nil, fallback: String? = nil, mock: [String]? = nil) -> WorkerRequest {
        var payload = WorkerStage15STTPayload(
            jobID: "j", audioWavPath: "/tmp/a.wav", sourceLanguage: "jpn", engine: engine, model: "org/w", outputDir: "/tmp"
        )
        payload.enableMossSecondPass = moss.map { _ in true }
        payload.mossExecutionMode = moss
        payload.fallbackEngine = fallback
        payload.mockChunkResponses = mock
        return .stage15STT(payload, requestID: "r")
    }

    private func ocr(_ engine: String = "mlxVLM") -> WorkerRequest {
        .stage2OCR(.init(jobID: "j", engine: engine, model: "org/small", cues: [], outputDir: "/tmp"), requestID: "r")
    }

    private func qa(_ engine: String = "localLLM", model: String = "org/large") -> WorkerRequest {
        .stage35QA(.init(jobID: "j", sourceLanguage: "jpn", engine: engine, model: model, cues: [], outputDir: "/tmp"), requestID: "r")
    }

    private func translation() -> WorkerRequest {
        .translateSubtitles(.init(engine: "localLLM", model: "org/small", cues: []), requestID: "r")
    }

    /// Every worker of the log ends before the next one starts.
    private func expectOneAtATime(_ mac: FakeMac, workers: Int) {
        let log = mac.log.filter { $0.hasPrefix("worker") }.map { $0.split(separator: " ")[1] }
        #expect(log == Array(repeating: ["starts", "ends"], count: workers).flatMap(\.self), "\(log)")
    }

    @Test("Stages that start together load their models one after the other, from speech to QA")
    func stages() async throws {
        let mac = try FakeMac(), gate = LocalModelGate(), manager = await mac.manager(mode: .safeAuto)
        defer { mac.remove() }
        let requests = [stt(), ocr(), translation(), qa(), qa(model: "org/small")]
        try await withThrowingTaskGroup(of: Void.self) { group in
            for request in requests {
                group.addTask {
                    _ = try await WorkerProcessClient.execute(
                        request: request, launch: mac.launch(request.command, seconds: 0.1), wiredLimit: manager, localModels: gate
                    )
                }
            }
            try await group.waitForAll()
        }
        expectOneAtATime(mac, workers: requests.count)
        #expect(await gate.jobs == 0)
    }

    @Test("The next stage waits for the last process of the one before, not only for its answer")
    func teardown() async throws {
        let mac = try FakeMac(), gate = LocalModelGate(), manager = await mac.manager(mode: .safeAuto)
        defer { mac.remove() }
        // Like `uv`, this worker ends before the process that holds the model.
        let model = "sleep 2.2; echo 'worker child gone' >> '\(mac.logFile.path)'"
        async let first = WorkerProcessClient.execute(
            request: stt(), launch: mac.launch(.stage15STT, seconds: 1.4, child: model), wiredLimit: manager, localModels: gate
        )
        while mac.log.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let second = try await WorkerProcessClient.execute(
            request: ocr(), launch: mac.launch(.stage2OCR, seconds: 0), wiredLimit: manager, localModels: gate
        )
        _ = try await first
        #expect(second.terminalEvent.command == .stage2OCR)
        #expect(mac.log.map { $0.split(separator: " ")[1] } == ["starts", "ends", "child", "starts", "ends"])
    }

    @Test("Cloud models, servers and test answers never wait")
    func others() async throws {
        let mac = try FakeMac(), gate = LocalModelGate(), manager = await mac.manager(mode: .safeAuto)
        defer { mac.remove() }
        let turn = try await gate.enter()
        for request in [qa("geminiAPI"), ocr("ollamaLlamaCpp"), stt(mock: ["{}"])] {
            _ = try await WorkerProcessClient.execute(
                request: request, launch: mac.launch(request.command, seconds: 0), wiredLimit: manager, localModels: gate
            )
        }
        await gate.leave(turn)

        #expect(stt().loadsLocalModel && stt("whisperCpp").loadsLocalModel && stt("fasterWhisper").loadsLocalModel)
        #expect(!stt("cloudSTT").loadsLocalModel && !stt("remoteLAN").loadsLocalModel)
        #expect(stt("cloudSTT", moss: "local_sequential").loadsLocalModel && !stt("cloudSTT", moss: "remote_lan").loadsLocalModel)
        #expect(stt("cloudSTT", fallback: "mlxWhisper").loadsLocalModel && !stt("cloudSTT", fallback: "remoteLAN").loadsLocalModel)
        #expect(ocr().loadsLocalModel && qa().loadsLocalModel && translation().loadsLocalModel)
        let slice = WorkerSelectiveReextractPayload(
            jobID: "j", operation: "re_transcribe_slice", engine: "mlxWhisper", model: "org/w", outputDir: "/tmp"
        )
        #expect(WorkerRequest.selectiveReextract(slice).loadsLocalModel)
    }

    @Test("A waiting job says so, and Stop takes it out of the line, for a canceled task and for the Stop button")
    func waiting() async throws {
        let mac = try FakeMac(), gate = LocalModelGate(), manager = await mac.manager()
        defer { mac.remove() }
        let turn = try await gate.enter()
        for stopsBox in [false, true] {
            let box = WorkerProcessBox(), messages = OSAllocatedUnfairLock<[String]>(initialState: [])
            let job = Task {
                try await WorkerProcessClient.execute(
                    request: qa(), launch: mac.launch(), processBox: box, wiredLimit: manager, localModels: gate
                ) { event in messages.withLock { $0.append(event.message ?? "") } }
            }
            while await gate.jobs < 2 { try await Task.sleep(for: .milliseconds(5)) }
            if stopsBox { box.terminateTreeAndClear() } else { job.cancel() }
            await #expect(throws: CancellationError.self) { try await job.value }
            #expect(messages.withLock { $0 } == ["Waiting until the local model of another job is unloaded…"])
            #expect(await gate.jobs == 1 && mac.log.allSatisfy { !$0.hasPrefix("worker") })
            #expect(await manager.active == nil, "a stopped job gives its GPU memory limit back too")
        }
        await gate.leave(turn)
        try await mac.waitForLimit(0)
    }

    @Test("A worker that fails gives the turn to the next job, and the wait does not use up a time limit")
    func failureAndTimeLimit() async throws {
        let mac = try FakeMac(), gate = LocalModelGate(), manager = await mac.manager(mode: .safeAuto)
        defer { mac.remove() }
        async let failing: Void = {
            await #expect(throws: (any Error).self) {
                try await WorkerProcessClient.execute(
                    request: qa(), launch: mac.launch(answers: false, seconds: 1.2), wiredLimit: manager, localModels: gate
                )
            }
        }()
        while mac.log.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        _ = try await WorkerProcessClient.execute(
            request: qa(), launch: mac.launch(seconds: 0), deadline: .now() + 1, wiredLimit: manager, localModels: gate
        )
        await failing
        #expect(await gate.jobs == 0)
    }

    // MARK: - Memory policy

    @Test("Experimental Mode and a tight budget reach the worker with every request that loads a local model")
    func policy() async throws {
        func sent(_ request: WorkerRequest, _ mode: MemoryBudgetMode, large: Double = 26) async throws -> WorkerMemoryPolicy? {
            let mac = try FakeMac(limit: 30_000)
            defer { mac.remove() }
            let manager = MetalWiredLimitLeaseManager(system: mac.system())
            await manager.setPolicy {
                MetalWiredLimitPolicy(
                    mode: mode, safeBudgetGB: 24, physicalMB: 32_768, defaultLimitMB: 25_559,
                    modelRAMGB: ["org/large": large, "org/small": 9.8]
                )
            }
            _ = try await WorkerProcessClient.execute(
                request: request, launch: mac.launch(request.command, seconds: 0), wiredLimit: manager, localModels: LocalModelGate()
            )
            let line = try Data(contentsOf: mac.requestFile)
            #expect(String(decoding: line, as: UTF8.self).contains("memoryPolicy") == (try JSONDecoder().decode(WorkerRequest.self, from: line).memoryPolicy != nil))
            return try JSONDecoder().decode(WorkerRequest.self, from: line).memoryPolicy
        }
        #expect(try await sent(qa(), .experimental) == .init(experimentalRAM: true, tightBudget: true))
        #expect(try await sent(translation(), .experimental) == .init(experimentalRAM: true))
        #expect(try await sent(stt(), .experimental) == .init(experimentalRAM: true))
        // 23.8 GB is what Qwen 3.8 27B with 5 bits needs, on a Mac with 32 GB.
        #expect(try await sent(qa(), .safeAuto, large: 23.8) == .init(tightBudget: true))
        #expect(try await sent(qa(), .custom, large: 22.5) == .init(tightBudget: true))
        #expect(try await sent(qa(), .safeAuto, large: 22.4) == nil)
        #expect(try await sent(qa("geminiAPI"), .experimental) == nil)
        #expect(try await sent(stt("cloudSTT", fallback: "mlxWhisper"), .experimental) == nil)
    }

    @Test("Line Polish and AI Draft use the same policy")
    func interactivePolicy() async throws {
        let mac = try FakeMac(), manager = await mac.manager()
        defer { mac.remove() }
        let polish = WorkerRequest.polishLine(.init(
            engine: "localLLM", model: "org/large", sourceLanguage: "jpn", currentMasterText: "Go!", candidateLines: []
        ))
        let draft = WorkerRequest.generateAIDraft(.init(engine: "localLLM", model: "org/large", cues: []))
        for request in [polish, draft] {
            #expect(await manager.memoryPolicy(for: request) == .init(experimentalRAM: true, tightBudget: true))
        }
        // Without a policy, as in tests and snapshots, a request says nothing about memory.
        #expect(await MetalWiredLimitLeaseManager(system: mac.system()).memoryPolicy(for: polish) == nil)
    }
}

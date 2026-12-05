import Foundation
import MultiLockOnSystemKit
import os
import Testing

@Suite("S-016 WorkerProtocol & Python Subprocess Bridge")
struct WorkerProtocolTests {
    private func repoWorkerDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MultiLockOnSystemKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appending(path: "worker", directoryHint: .isDirectory)
    }

    private func testLaunchConfiguration() -> WorkerLaunchConfiguration {
        let workerDir = repoWorkerDirectory()
        let venvPython = workerDir.appending(path: ".venv/bin/python", directoryHint: .notDirectory)
        if FileManager.default.isExecutableFile(atPath: venvPython.path) {
            return .venvPython(workerDirectory: workerDir)
        }
        if let uv = DependencyResolver.resolve(tool: .uv).executablePath {
            return .uvRun(uvPath: uv, workerDirectory: workerDir)
        }
        return WorkerLaunchConfiguration(
            executablePath: "/usr/bin/python3",
            arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
            workingDirectory: workerDir,
            environmentOverrides: [
                "PYTHONPATH": workerDir.appending(path: "src", directoryHint: .isDirectory).path,
            ]
        )
    }

    @Test("NDJSON codec encodes single-line requests and decodes all event kinds cleanly")
    func ndjsonCodecRoundTrip() throws {
        let requests: [WorkerRequest] = [
            .testEngine(WorkerTestEnginePayload(stage: "stage2VisionOCR", engine: "geminiAPI", model: "gemini-4-hydrogen", apiKeyPresent: true)),
            .stage1(WorkerStage1Payload(jobID: "job-1", videoPath: "/tmp/a.mkv", engine: "paddleOCR", outputDir: "/tmp/out")),
            .stage15STT(WorkerStage15STTPayload(jobID: "job-1", audioWavPath: "/tmp/a.wav", sourceLanguage: "jpn", engine: "mlxWhisper", model: "kotoba", outputDir: "/tmp/out")),
            .stage2OCR(WorkerStage2OCRPayload(jobID: "job-1", engine: "geminiAPI", model: "gemini-4-hydrogen", cues: [WorkerCueInput(id: "c1", index: 1, startMs: 500, endMs: 2000, cropPath: "/tmp/c1.png", stage1Text: "Hello")], outputDir: "/tmp/out")),
            .stage25Enrich(WorkerStage25EnrichPayload(jobID: "job-1", sourceLanguage: "jpn", romanizerEngine: "deterministic", translatorEngine: "cloudLLM", translatorModel: "gemini-4-hydrogen", segments: [WorkerSTTSegmentInput(id: "s1", startMs: 500, endMs: 2000, language: "jpn", text: "こんにちは")], outputDir: "/tmp/out")),
            .stage35QA(WorkerStage35QAPayload(jobID: "job-1", sourceLanguage: "jpn", engine: "geminiAPI", model: "gemini-4-neon", cues: [WorkerQACueInput(id: "c1", index: 1, startMs: 500, endMs: 2000, ocrText: "Hello")], outputDir: "/tmp/out")),
        ]

        for req in requests {
            let line = try WorkerProtocol.encodeNDJSONLine(req)
            #expect(line.last == 0x0A)
            let body = Data(line.dropLast())
            #expect(!body.contains(0x0A))
            let decoded = try JSONDecoder().decode(WorkerRequest.self, from: body)
            #expect(decoded == req)
        }

        let eventLine = #"{"protocolVersion":1,"requestID":"req-42","command":"stage2_ocr","kind":"progress","fraction":0.5,"current":1,"total":2,"message":"Transcribing sheet 1 / 2"}"#
        let event = try WorkerProtocol.decodeEventLine(eventLine)
        #expect(event.requestID == "req-42")
        #expect(event.command == .stage2OCR)
        #expect(event.kind == .progress)
        #expect(event.fraction == 0.5)
        #expect(event.current == 1)
        #expect(event.total == 2)
    }

    @Test("Live Swift <-> Python worker round-trip succeeds for all 6 commands with streaming progress")
    func liveRoundTripAllSixCommands() async throws {
        let launch = testLaunchConfiguration()
        let tmpOut = FileManager.default.temporaryDirectory
            .appending(path: "mlos-s016-rt-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpOut) }

        let requests: [WorkerRequest] = [
            .testEngine(WorkerTestEnginePayload(
                stage: PipelineStage.stage2VisionOCR.rawValue,
                engine: Stage2VisionEngine.geminiAPI.rawValue,
                model: GeminiModelCatalog.defaultVisionModelID,
                apiKeyPresent: true
            ), requestID: "rt-test-engine"),
            .stage1(WorkerStage1Payload(
                jobID: "job-rt",
                videoPath: "/tmp/sample.mkv",
                engine: Stage1Engine.paddleOCR.rawValue,
                outputDir: tmpOut.path
            ), requestID: "rt-stage1"),
            .stage15STT(WorkerStage15STTPayload(
                jobID: "job-rt",
                audioWavPath: "/tmp/audio.wav",
                sourceLanguage: "jpn",
                engine: Stage15STTEngine.mlxWhisper.rawValue,
                model: "kaiinui/kotoba-whisper-v2.0-mlx",
                outputDir: tmpOut.path,
                mockChunkResponses: [
                    #"{"segments":[{"start_ms":500,"end_ms":2100,"text":"全リレー稼働"}]}"#,
                ]
            ), requestID: "rt-stage15"),
            .stage2OCR(WorkerStage2OCRPayload(
                jobID: "job-rt",
                engine: Stage2VisionEngine.geminiAPI.rawValue,
                model: GeminiModelCatalog.defaultVisionModelID,
                cues: [
                    WorkerCueInput(
                        id: "cue-1",
                        index: 1,
                        startMs: 500,
                        endMs: 2000,
                        zone: "bottom",
                        cropPath: "/tmp/cue_0001.png",
                        stage1Text: "All relays online."
                    ),
                ],
                outputDir: tmpOut.path,
                mockBatchResponses: [
                    ##"{"cues":[{"id":"#001","text":"All relays online.","italic":false,"is_dual_speaker":false,"secondary_text":null,"is_source_hardsub_or_noise":false,"noise_reason":null,"is_text_clipped":false,"confidence":0.99}]}"##,
                ]
            ), requestID: "rt-stage2"),
            .stage25Enrich(WorkerStage25EnrichPayload(
                jobID: "job-rt",
                sourceLanguage: "jpn",
                romanizerEngine: RomanizerEngine.deterministic.rawValue,
                translatorEngine: TranslatorEngine.cloudLLM.rawValue,
                translatorModel: GeminiModelCatalog.defaultVisionModelID,
                segments: [
                    WorkerSTTSegmentInput(id: "seg-1", startMs: 500, endMs: 2000, language: "jpn", text: "全リレー稼働"),
                ],
                outputDir: tmpOut.path,
                mockBatchResponses: [
                    #"{"segments":[{"id":"seg-1","romanized":"","english_translation":"All relays operational."}]}"#,
                ]
            ), requestID: "rt-stage25"),
            .stage35QA(WorkerStage35QAPayload(
                jobID: "job-rt",
                sourceLanguage: "jpn",
                engine: Stage35QAEngine.geminiAPI.rawValue,
                model: GeminiModelCatalog.defaultQAModelID,
                cues: [
                    WorkerQACueInput(id: "cue-1", index: 1, startMs: 500, endMs: 2000, ocrText: "All relays online.", sttOriginal: "全リレー稼働"),
                ],
                outputDir: tmpOut.path,
                mockBatchResponses: [
                    #"{"suggestions":[]}"#,
                ]
            ), requestID: "rt-stage35"),
        ]

        for req in requests {
            let streamed = OSAllocatedUnfairLock<[WorkerEvent]>(initialState: [])
            let response = try await WorkerProcessClient.execute(request: req, launch: launch) { event in
                streamed.withLock { $0.append(event) }
            }

            let events = streamed.withLock { $0 }
            #expect(events.contains(where: { $0.kind == .progress && $0.requestID == req.requestID }))
            #expect(response.terminalEvent.kind == .result)
            #expect(response.terminalEvent.command == req.command)
            #expect(response.terminalEvent.requestID == req.requestID)

            switch req.command {
            case .testEngine:
                let te = try #require(response.terminalEvent.testEngineResult)
                #expect(te.ok)
                #expect(te.ready)
                #expect(!te.workerVersion.isEmpty)
            case .stage15STT:
                let s15 = try #require(response.terminalEvent.stage15Result)
                #expect(s15.segments.count == 1)
                #expect(s15.segments[0].text == "全リレー稼働")
                #expect(s15.memoryReleased)
            case .stage2OCR:
                let s2 = try #require(response.terminalEvent.stage2Result)
                #expect(s2.cues.count == 1)
                #expect(s2.cues[0].id == "cue-1")
            case .stage25Enrich:
                let s25 = try #require(response.terminalEvent.stage25Result)
                #expect(s25.segments.count == 1)
                #expect(!s25.segments[0].romanized.isEmpty)
                #expect(s25.segments[0].englishTranslation == "All relays operational.")
            case .stage35QA:
                let s35 = try #require(response.terminalEvent.stage35Result)
                #expect(s35.provider == "geminiAPI")
                #expect(s35.suggestions.isEmpty)
            default:
                let generic = try #require(response.terminalEvent.genericResult)
                #expect(generic.status == "ok")
            }
        }
    }

    @Test("Canceling an in-flight worker task terminates the subprocess tree cleanly with zero orphaned Python processes")
    func cancelTerminatesProcessTreeCleanly() async throws {
        let launch = testLaunchConfiguration()
        let processBox = WorkerProcessBox()

        let longRequest = WorkerRequest.testEngine(
            WorkerTestEnginePayload(
                stage: PipelineStage.stage2VisionOCR.rawValue,
                engine: Stage2VisionEngine.geminiAPI.rawValue,
                model: GeminiModelCatalog.defaultVisionModelID,
                apiKeyPresent: true,
                simulateDelaySeconds: 12.0
            ),
            requestID: "cancel-test"
        )

        let task = Task {
            try await WorkerProcessClient.execute(
                request: longRequest,
                launch: launch,
                processBox: processBox
            )
        }

        // Wait until the worker process is actively running.
        var capturedPID: pid_t?
        var capturedDescendants: [pid_t] = []
        let waitDeadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < waitDeadline {
            if let pid = processBox.activePID {
                capturedPID = pid
                capturedDescendants = WorkerProcessClient.descendantPIDs(of: pid)
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }

        let pid = try #require(capturedPID)
        #expect(WorkerProcessClient.isProcessAlive(pid))

        let clock = ContinuousClock()
        let cancelStart = clock.now
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected cancelled worker task to throw CancellationError")
        } catch is CancellationError {
            // Expected!
        } catch {
            // If SIGTERM arrived before Swift observed CancellationError, ensure it was cancellation-driven
            #expect(Task.isCancelled || !WorkerProcessClient.isProcessAlive(pid))
        }

        let elapsed = clock.now - cancelStart
        #expect(elapsed < .seconds(1))

        // Give the OS reaper a tiny beat, then confirm ZERO live root or descendant processes remain.
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!WorkerProcessClient.isProcessAlive(pid))
        for childPID in capturedDescendants {
            #expect(!WorkerProcessClient.isProcessAlive(childPID))
        }
        #expect(processBox.activePID == nil)
    }
}

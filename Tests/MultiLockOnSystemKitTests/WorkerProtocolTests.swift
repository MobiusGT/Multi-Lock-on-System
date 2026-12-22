import Foundation
import MultiLockOnSystemKit
import os
import Testing

@Suite("S-016 WorkerProtocol & Python Subprocess Bridge")
struct WorkerProtocolTests {
    private static let local: [WorkerRequest] = [
        .testEngine(.init(stage: "stage2", engine: "geminiAPI", model: "gemini")),
        .stage1(.init(jobID: "j", videoPath: "v", engine: "paddleOCR", outputDir: "out")),
        .inspectDVD(.init(sourceKind: "dvd", sourcePath: "v")),
        .decodeBitmapSubtitles(.init(jobID: "j", sourceKind: "dvd", sourcePath: "v", outputDir: "out")),
        .alignKaraoke(.init(lyrics: [])), .collectFonts(.init(assPaths: ["a.ass"])),
        .snapFrameTiming(.init(cues: [])), .hygieneASS(.init(scriptText: "x"))
    ]
    private static let primary: [WorkerRequest] = [
        .polishLine(.init(engine: "geminiAPI", model: "gemini", currentMasterText: "line")),
        .generateAIDraft(.init(engine: "geminiAPI", model: "gemini", cues: [])),
        .extractGlossary(.init(engine: "geminiAPI", model: "gemini")),
        .generateChapters(.init(engine: "geminiAPI", model: "gemini")),
        .rawSignOCR(.init(jobID: "j", engine: "geminiAPI", model: "gemini", outputDir: "out", crops: [])),
        .translateSubtitles(.init(engine: "geminiAPI", model: "gemini", cues: [])),
        .selectiveReextract(.init(jobID: "j", operation: "re_ocr", outputDir: "out"))
    ]
    private static let remote: [WorkerRequest] = primary + [
        .stage15STT(.init(jobID: "j", audioWavPath: "a", sourceLanguage: "jpn", engine: "cloudSTT", model: "gemini", outputDir: "out")),
        .stage2OCR(.init(jobID: "j", engine: "geminiAPI", model: "gemini", cues: [], outputDir: "out")),
        .stage25Enrich(.init(jobID: "j", sourceLanguage: "jpn", romanizerEngine: "llm", translatorEngine: "cloudLLM",
                             translatorModel: "gemini", segments: [], outputDir: "out")),
        .stage35QA(.init(jobID: "j", sourceLanguage: "jpn", engine: "geminiAPI", model: "gemini", cues: [], outputDir: "out")),
        .judgeConflicts(.init(engine: "geminiAPI", model: "gemini", baseURL: nil, rows: [], glossary: [], maxRateLimitWaitSeconds: 5))
    ]

    private func armed(_ token: String) throws -> WorkerLaunchConfiguration {
        var launch = testLaunchConfiguration()
        for role in WorkerEndpointRole.allCases {
            try launch.setEndpointEnvironment(role.environment(provider: .gemini, key: "\(token)-\(role.rawValue)"), for: role)
        }
        return launch.scoped(to: .primary, including: Set(WorkerEndpointRole.allCases))
    }

    @Test("A1-02 Local commands cannot inherit any endpoint payload", arguments: local.indices, remote.indices)
    func credentialMatrix(_ localIndex: Int, _ remoteIndex: Int) throws {
        let clean = Self.local[localIndex]
        let foreign = Self.remote[remoteIndex]
        let token = "canary-\(localIndex)-\(remoteIndex)"
        let launch = try armed(token)
        let env = try launch.validated(for: clean).environmentOverrides
        #expect(!env.contains { $0.key.hasPrefix("MLOS_") || $0.value.contains(token) })
        func fields(_ request: WorkerRequest) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        }
        let mixed = try fields(clean).merging(fields(foreign)) { original, _ in original }
        let request = try JSONDecoder().decode(WorkerRequest.self, from: JSONSerialization.data(withJSONObject: mixed))
        #expect(throws: (any Error).self) { try launch.validated(for: request) }
        var missing = foreign
        missing.command = clean.command
        #expect(throws: (any Error).self) { try launch.validated(for: missing) }
    }

    @Test("A1-02 Primary bindings require the matching provider and exact endpoint", arguments: remote.indices)
    func primaryEndpoints(_ index: Int) throws {
        let request = Self.remote[index]
        var launch = try armed("test")
        let env = try launch.validated(for: request).environmentOverrides
        #expect(env.filter { $0.key.hasPrefix("MLOS_") } == [
            "MLOS_REQUEST_ROLE": "PRIMARY", "MLOS_PRIMARY_PROVIDER": "gemini",
            "MLOS_PRIMARY_BASE_URL": "https://generativelanguage.googleapis.com", "MLOS_PRIMARY_API_KEY": "test-PRIMARY"
        ])
        launch.environmentOverrides["MLOS_PRIMARY_BASE_URL"] = "https://generativelanguage.googleapis.com/other"
        #expect(throws: (any Error).self) { try launch.validated(for: request) }
        try launch.setEndpointEnvironment(WorkerEndpointRole.primary.environment(provider: .openai, key: "wrong"), for: .primary)
        #expect(throws: (any Error).self) { try launch.validated(for: request) }
    }

    @Test("A1-02 and A2-04 Scoped auxiliary roles and credential-free local audio")
    func auxiliaryEndpoints() throws {
        var launch = try armed("aux")
        let off = WorkerRequest.selectiveReextract(.init(jobID: "j", operation: "rebuild_temporal_median", outputDir: "out", runOCR: false))
        #expect(try !launch.validated(for: off).environmentOverrides.keys.contains { $0.hasPrefix("MLOS_") })
        let escalation = launch.scoped(to: .escalation)
        let stage2 = WorkerRequest.stage2OCR(.init(jobID: "j", engine: "geminiAPI", model: "gemini", cues: [], outputDir: "out"))
        #expect(try escalation.validated(for: stage2).environmentOverrides["MLOS_ESCALATION_API_KEY"] == "aux-ESCALATION")
        let lan = "http://192.168.1.2:8080/v1", loopback = "http://127.0.0.1:9999"
        try launch.setEndpointEnvironment(WorkerEndpointRole.moss.environment(provider: .remoteLAN, baseURL: loopback, key: "m"), for: .moss)
        try launch.setEndpointEnvironment(WorkerEndpointRole.fallback.environment(provider: .remoteLAN, baseURL: lan, key: "f"), for: .fallback)
        var withFallback = stage2
        withFallback.stage2OCR?.dailyQuotaAction = "fallback_local_or_lan"
        withFallback.stage2OCR?.fallbackEngine = "remoteLAN"
        withFallback.stage2OCR?.fallbackBaseURL = lan
        #expect(try launch.validated(for: withFallback).environmentOverrides["MLOS_FALLBACK_API_KEY"] == "f")
        withFallback.stage2OCR?.fallbackBaseURL = loopback
        #expect(throws: (any Error).self) { try launch.validated(for: withFallback) }
        let speech = WorkerRequest.stage15STT(.init(jobID: "j", audioWavPath: "a", sourceLanguage: "jpn", engine: "cloudSTT",
            model: "gemini", outputDir: "out", dailyQuotaAction: "fallback", fallbackEngine: "remoteLAN", fallbackBaseURL: lan,
            enableMossSecondPass: true, mossExecutionMode: "remote_lan", mossBaseURL: loopback,
            mossReconciliationMode: "auto_llm_tie_breaker", tieBreakerEngine: "cloudLLM", tieBreakerModel: "gemini"))
        let env = try launch.validated(for: speech).environmentOverrides
        #expect(env["MLOS_MOSS_API_KEY"] == "m" && env["MLOS_FALLBACK_API_KEY"] == "f")
        #expect(env["MLOS_TIE_BREAKER_API_KEY"] == "aux-TIE_BREAKER" && env["MLOS_ESCALATION_API_KEY"] == nil)
        #expect(AudioTrackExtractor.localEnvironment(env.merging(["PATH": "/bin", "HF_TOKEN": "secret"]) { _, b in b }) == ["PATH": "/bin"])
    }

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

    @Test("Mastering requests use the Python command and payload keys verbatim")
    func masteringRequests() throws {
        let pairs: [(WorkerRequest, String)] = [
            (.collectFonts(.init(
                assPaths: ["/a.ass"], fontDirs: ["/fonts"], excludeSystemFonts: true, collectDrawFonts: false,
                convertVariableToCollection: true, outputDir: "/out"
            ), requestID: "m"), #"""
            {"command":"collect_fonts","collectFonts":{"assPaths":["/a.ass"],"fontDirs":["/fonts"],"excludeSystemFonts":true,
            "collectDrawFonts":false,"convertVariableToCollection":true,"outputDir":"/out"}}
            """#),
            (.snapFrameTiming(.init(
                timestampsMs: [0, 41.7], normalize: false, cues: [.init(id: "a", startMs: 0, endMs: 42)],
                mode: .shift, frameOffset: -2, outOfBoundsMode: .drop
            ), requestID: "m"), #"""
            {"command":"snap_frame_timing","snapFrameTiming":{"timestampsMs":[0,41.7],"normalize":false,
            "cues":[{"id":"a","startMs":0,"endMs":42}],"mode":"shift","frameOffset":-2,"outOfBoundsMode":"drop"}}
            """#),
            (.snapFrameTiming(.init(fps: .ratio("24000/1001"), cues: []), requestID: "m"),
             #"{"command":"snap_frame_timing","snapFrameTiming":{"fps":"24000/1001","cues":[],"mode":"snap"}}"#),
            (.snapFrameTiming(.init(fps: .number(25), cues: []), requestID: "m"),
             #"{"command":"snap_frame_timing","snapFrameTiming":{"fps":25,"cues":[],"mode":"snap"}}"#),
            (.snapFrameTiming(.init(videoPath: "/a.mkv", videoStreamIndex: 1, cues: []), requestID: "m"),
             #"{"command":"snap_frame_timing","snapFrameTiming":{"videoPath":"/a.mkv","videoStreamIndex":1,"cues":[],"mode":"snap"}}"#),
            (.snapFrameTiming(.init(timestampsPath: "/a.tc", cues: []), requestID: "m"),
             #"{"command":"snap_frame_timing","snapFrameTiming":{"timestampsPath":"/a.tc","cues":[],"mode":"snap"}}"#),
            (.hygieneASS(.init(
                scriptPath: "/a.ass", mergeScripts: [.init(text: "[Events]", prefix: "OP"), .init(path: "/b.ass")],
                normalizeStreamingStyles: true, stripRedundantLineBreaks: true, detectAllCapsSigns: false,
                shiftMs: -50, durationMs: 1200, outOfBoundsMode: .clamp, allowBlockingMerge: false,
                outputDir: "/out", outputFileName: "merged.ass"
            ), requestID: "m"), #"""
            {"command":"hygiene_ass","hygieneASS":{"scriptPath":"/a.ass","mergeScripts":[{"text":"[Events]","prefix":"OP"},{"path":"/b.ass"}],
            "normalizeStreamingStyles":true,"stripRedundantLineBreaks":true,"detectAllCapsSigns":false,"shiftMs":-50,"durationMs":1200,
            "outOfBoundsMode":"clamp","allowBlockingMerge":false,"outputDir":"/out","outputFileName":"merged.ass"}}
            """#),
        ]
        for (request, body) in pairs {
            let line = try WorkerProtocol.encodeNDJSONLine(request)
            var expected = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
            expected["protocolVersion"] = 1
            expected["requestID"] = "m"
            let encoded = try JSONSerialization.jsonObject(with: line) as? NSDictionary
            #expect(encoded == expected as NSDictionary)
            #expect(try JSONDecoder().decode(WorkerRequest.self, from: line) == request)
        }
    }

    @Test("Python mastering result keys survive Codable round trips, including nested diagnostics")
    func masteringResults() throws {
        let fixtures = [
            #"""
            {"protocolVersion":1,"requestID":"a","command":"collect_fonts","kind":"result","fontCollectionResult":{
            "fonts":[{"fileName":"VF.ttc","sourcePath":"/VF.ttc","sha256":"abc","sizeBytes":42,"kind":"collection",
            "mimeType":"font/collection","mkvMimeType":"application/x-truetype-font","styles":["VF"],"variableCollection":true,
            "duplicatePaths":["/other/VF.ttc"],"outputPath":"/out/VF.ttc"}],
            "styles":[{"script":"a.ass","fontName":"VF","weight":400,"italic":false,"lines":[1],"resolvedFamily":"VF",
            "fontPath":"/VF.ttc","fauxBold":false,"mismatchBold":false,"mismatchItalic":false,"missingGlyphs":["字"]}],
            "missingFonts":[{"script":"a.ass","fontName":"Missing","weight":700,"italic":true,"lines":[2]}],
            "missingGlyphCount":1,"scriptCount":1,"fontCollectorVersion":"4.0.4"}}
            """#,
            #"""
            {"protocolVersion":1,"requestID":"b","command":"snap_frame_timing","kind":"result","frameTimingResult":{
            "cues":[{"id":"a","startFrame":0,"endFrame":2,"startMs":0,"endMs":70,"changed":true}],
            "droppedCueIDs":["b"],"clampedCount":1,"source":"videoTimestamps.pts","isVFR":true,"fps":"24000/1001","frameCount":100}}
            """#,
            #"""
            {"protocolVersion":1,"requestID":"cfr","command":"snap_frame_timing","kind":"result","frameTimingResult":{
            "cues":[],"droppedCueIDs":[],"clampedCount":0,"source":"cfrFallback","isVFR":false,"fps":"25/1","frameCount":null}}
            """#,
            #"""
            {"protocolVersion":1,"requestID":"c","command":"hygiene_ass","kind":"result","assHygieneResult":{
            "warnings":[{"code":"playresx_mismatch","key":"PlayResX","values":{"base":"1280","OP":"1920"},
            "severity":"warning","message":"PlayResX differs across merged scripts."}],
            "renamedStyles":{"OP":{"Default":"OP_Default"}},"normalizedStyles":{"main":"Default"},
            "dropped":1,"clamped":2,"strippedLineBreaks":1,"signCandidates":[0],"eventCount":3,"styleCount":2,"outputPath":"/out/a.ass"}}
            """#,
        ]
        for fixture in fixtures {
            let event = try WorkerProtocol.decodeEventLine(fixture)
            let encoded = try JSONEncoder().encode(event)
            let original = try JSONSerialization.jsonObject(with: Data(fixture.utf8)) as? NSDictionary
            #expect(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary == original)
            #expect(try JSONDecoder().decode(WorkerEvent.self, from: encoded) == event)
        }
        let error = try WorkerProtocol.decodeEventLine(
            #"{"protocolVersion":1,"requestID":"m","command":"collect_fonts","kind":"error","errorCode":"mastering_extra_missing"}"#
        )
        #expect(error.isMasteringExtraMissing)
        let code = try #require(error.errorCode)
        #expect(WorkerProtocolError.workerFailed(code: code, message: "").isMasteringExtraMissing)
        #expect(!WorkerProtocolError.workerFailed(code: "unsafe_path", message: "").isMasteringExtraMissing)
    }

    @Test("Local worker handles ASS text, CFR snapping and font collection without credentials")
    func liveMastering() async throws {
        let launch = testLaunchConfiguration()
        let cue = ExportableSubtitleCue(index: 1, startMs: 100, endMs: 900, text: "WELCOME")
        let script = ASSExporter.render([cue])
        let hygiene = try await WorkerProcessClient.execute(
            request: .hygieneASS(.init(scriptText: script, detectAllCapsSigns: true)), launch: launch
        )
        let cleaned = try #require(hygiene.terminalEvent.assHygieneResult)
        #expect(cleaned.signCandidates == [0])
        #expect(cleaned.assText?.contains("WELCOME") == true)
        let timing = try await WorkerProcessClient.execute(
            request: .snapFrameTiming(.init(fps: .ratio("24000/1001"), cues: [.init(id: "a", startMs: 0, endMs: 84)])),
            launch: launch
        )
        let result = try #require(timing.terminalEvent.frameTimingResult)
        #expect(result.frameCount == nil)
        #expect(result.fps == "24000/1001")
        #expect(result.cues.first?.endMs == 70)

        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).ass")
        defer { try? FileManager.default.removeItem(at: url) }
        try script.write(to: url, atomically: true, encoding: .utf8)
        do {
            let fonts = try await WorkerProcessClient.execute(
                request: .collectFonts(.init(assPaths: [url.path], excludeSystemFonts: true)), launch: launch
            )
            let report = try #require(fonts.terminalEvent.fontCollectionResult)
            #expect(report.scriptCount == 1)
            #expect(report.missingFonts.map(\.fontName) == ["Arial"])
        } catch let error as WorkerProtocolError {
            #expect(error.isMasteringExtraMissing)
        }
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
                model: "kotoba-tech/kotoba-whisper-v2.2",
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

        // Wait until the worker process is actively running. A busy machine can take seconds to start it.
        var capturedPID: pid_t?
        var capturedDescendants: [pid_t] = []
        let waitDeadline = ContinuousClock.now + .seconds(10)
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

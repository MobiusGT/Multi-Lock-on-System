import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import os
import Testing

@Suite("S-018 Stage 2 Vision OCR Pipeline & StageCache Persistence")
struct Stage2PipelineTests {
    private func repoWorkerDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "worker", directoryHint: .isDirectory)
    }

    private func makeSolidPNG(at url: URL, width: Int, height: Int, rgb: (UInt8, UInt8, UInt8)) throws {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for o in stride(from: 0, to: bytes.count, by: 4) {
            bytes[o] = rgb.0
            bytes[o + 1] = rgb.1
            bytes[o + 2] = rgb.2
            bytes[o + 3] = 255
        }
        let img = try #require(FFmpegStage1Pipeline.makeCGImage(fromRGBA: Data(bytes), width: width, height: height))
        let png = try #require(TemporalMedianCompositor.encodeLosslessRGBPNG(from: img))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url, options: .atomic)
    }

    @Test("End-to-end Swift -> Python Stage 2 generates contact sheets, retries malformed JSON, emits memory handoff, and caches stage2/ocr.json")
    func endToEndStage2WorkerAndCache() async throws {
        let workerDir = repoWorkerDirectory()
        let venvPython = workerDir.appending(path: ".venv/bin/python")
        guard FileManager.default.isExecutableFile(atPath: venvPython.path) else {
            return
        }

        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-s018-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let cache = StageCacheManager(rootDirectory: tmpRoot)
        let jobUID = UUID()
        let cue1UID = UUID()
        let cue2UID = UUID()

        let cropsDir = cache.stage1CropsDirectory(for: jobUID)
        let crop1URL = cropsDir.appending(path: "cue_0001.png")
        let crop2URL = cropsDir.appending(path: "cue_0002.png")
        // Stage 2 reads style samples only from the store's Show Preset sample folders (10C path confinement).
        let sampleURL = StyleSampleStorage.samplesDirectory(rootDirectory: tmpRoot, presetUID: UUID())
            .appending(path: "sample_regular.png")
        try makeSolidPNG(at: crop1URL, width: 640, height: 80, rgb: (18, 28, 44))
        try makeSolidPNG(at: crop2URL, width: 420, height: 60, rgb: (28, 20, 42))
        try makeSolidPNG(at: sampleURL, width: 480, height: 64, rgb: (16, 22, 34))

        let stage2Dir = cache.stage2OCRURL(for: jobUID).deletingLastPathComponent()

        let malformedFirst = "{broken json"
        let validSecond = ##"""
        {"cues":[
          {"id":"#001","text":"- Hold position.","italic":false,"is_dual_speaker":true,"secondary_text":"- Moving in!","is_source_hardsub_or_noise":false,"noise_reason":null,"is_text_clipped":false,"confidence":0.98},
          {"id":"#002","text":"BROADCAST CLOCK","italic":false,"is_dual_speaker":false,"secondary_text":null,"is_source_hardsub_or_noise":true,"noise_reason":"Corner watermark","is_text_clipped":true,"confidence":0.91}
        ]}
        """##

        let payload = WorkerStage2OCRPayload(
            jobID: jobUID.uuidString,
            engine: Stage2VisionEngine.geminiAPI.rawValue,
            model: GeminiModelCatalog.defaultVisionModelID,
            mediaResolution: GeminiMediaResolution.ultraHigh.rawValue,
            thinkingLevel: GeminiThinkingLevel.low.rawValue,
            batchSize: 18,
            temperature: 0.0,
            sourceLanguage: "jpn",
            cues: [
                WorkerCueInput(id: cue1UID.uuidString, index: 1, startMs: 500, endMs: 2000, zone: "bottom", cropPath: crop1URL.path, stage1Text: "Hold position."),
                WorkerCueInput(id: cue2UID.uuidString, index: 2, startMs: 2500, endMs: 4000, zone: "top", cropPath: crop2URL.path, stage1Text: "BROADCAST CLOCK"),
            ],
            styleSamples: [WorkerStyleSample(label: "Regular", zone: "bottom", imagePath: sampleURL.path)],
            glossary: [WorkerGlossaryTerm(term: "Veda", reading: "ヴェーダ", category: "System")],
            outputDir: stage2Dir.path,
            mockBatchResponses: [malformedFirst, validSecond]
        )

        let streamedKinds = OSAllocatedUnfairLock<[WorkerEvent.Kind]>(initialState: [])
        let response = try await WorkerProcessClient.execute(
            request: .stage2OCR(payload),
            launch: .venvPython(workerDirectory: workerDir)
        ) { event in
            streamedKinds.withLock { $0.append(event.kind) }
        }

        let kinds = streamedKinds.withLock { $0 }
        #expect(kinds.contains(.progress))
        #expect(kinds.contains(.memory))
        #expect(kinds.last == .result)

        let s2 = try #require(response.terminalEvent.stage2Result)
        #expect(s2.retriesUsed == 1)
        #expect(s2.batchesProcessed == 1)
        #expect(s2.memoryReleased)
        #expect(s2.sheetPaths.count == 1)
        #expect(FileManager.default.fileExists(atPath: s2.sheetPaths[0]))
        #expect(FileManager.default.fileExists(atPath: stage2Dir.appending(path: "sheets/style_samples.png").path))

        #expect(s2.cues.count == 2)
        #expect(s2.cues[0].id == cue1UID.uuidString)
        #expect(s2.cues[0].isDualSpeaker)
        #expect(s2.cues[0].secondaryText == "- Moving in!")
        #expect(s2.cues[1].id == cue2UID.uuidString)
        #expect(s2.cues[1].isSourceHardsubOrNoise)
        #expect(s2.cues[1].isTextClipped)

        // Persist into StageCacheManager and confirm Stage 2 evaluates Cached and reloads cleanly
        let preset = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: true,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: []
        )
        let inputs = StageCacheInputs(
            sourcePath: "/tmp/ep01.mkv",
            videoWidth: 1920,
            videoHeight: 1080,
            durationSeconds: 1440,
            selectedAudioTrackIndex: 0,
            preset: preset,
            engines: EngineConfiguration()
        )
        let fps = StageCacheManager.computeFingerprints(inputs: inputs)
        try cache.saveStage2OCR(s2.cues, fingerprint: fps.stage2, jobUID: jobUID)

        let states = cache.evaluateStates(jobUID: jobUID, inputs: inputs)
        #expect(states[.stage2VisionOCR] == .cached)
        let reloaded = try #require(cache.loadStage2OCR(jobUID: jobUID))
        #expect(reloaded == s2.cues)
    }
}

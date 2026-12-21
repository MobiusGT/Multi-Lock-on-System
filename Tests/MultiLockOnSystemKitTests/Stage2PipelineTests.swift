import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import os
import Testing

@Suite("S-018 Stage 2 Vision OCR Pipeline & StageCache Persistence")
struct Stage2PipelineTests {
    @Test("A2-09 Cancellation and partial staging failure remove only the owning subtree")
    func overlappingStaging() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let job = root.appending(path: "Cache/\(id)")
        let crop = job.appending(path: "stage1/crops/cue.png")
        try makePatternedPNG(at: crop, width: 120, height: 32)
        let output = job.appending(path: "stage2")
        let staging = output.appending(path: "staged_inputs")
        let request = WorkerRequest.stage2OCR(.init(jobID: id.uuidString, engine: "geminiAPI", model: "gemini",
            cues: [.init(id: "cue", index: 1, startMs: 0, endMs: 1, zone: "top", cropPath: crop.path, stage1Text: "")],
            outputDir: output.path))
        let bytes = try Data(contentsOf: crop)
        try WorkerProcessClient.withStagedInputs(for: request) { first in
            let path = try #require(first.stage2OCR?.cues.first?.cropPath)
            #expect(path != crop.path)
            #expect(throws: CancellationError.self) {
                try WorkerProcessClient.withStagedInputs(for: request) { second in
                    let other = try #require(second.stage2OCR?.cues.first?.cropPath)
                    #expect(path != other)
                    #expect(try Data(contentsOf: URL(fileURLWithPath: other)) == bytes)
                    throw CancellationError()
                }
            }
            // Adding the preset UUID prefix exceeds NAME_MAX only after the first crop was cloned.
            let sample = StyleSampleStorage.samplesDirectory(rootDirectory: root, presetUID: UUID())
                .appending(path: String(repeating: "x", count: 235) + ".png")
            try makePatternedPNG(at: sample, width: 120, height: 32)
            var third = request
            third.stage2OCR?.styleSamples = [.init(label: "s", zone: "top", imagePath: sample.path)]
            #expect(throws: (any Error).self) {
                try WorkerProcessClient.withStagedInputs(for: third) { _ in Issue.record("Expected preparation failure") }
            }
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == bytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).count == 1)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)
    }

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
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage2Dir.appending(path: "staged_inputs").path).isEmpty)
    }

    private func makePatternedPNG(at url: URL, width: Int, height: Int) throws {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let bright = (x >= width / 4 && x < (width * 3) / 4 && y >= height / 4 && y < (height * 3) / 4)
                let v: UInt8 = bright ? 235 : 18
                bytes[offset] = v
                bytes[offset + 1] = v
                bytes[offset + 2] = v
                bytes[offset + 3] = 255
            }
        }
        let img = try #require(FFmpegStage1Pipeline.makeCGImage(fromRGBA: Data(bytes), width: width, height: height))
        let png = try #require(TemporalMedianCompositor.encodeLosslessRGBPNG(from: img))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url, options: .atomic)
    }

    @Test("12-10b Cache layout stages real crops and preset samples into Stage 2 subdirs while confining outside paths")
    func cacheLayoutStagingDedupAndConfinement() async throws {
        let workerDir = repoWorkerDirectory()
        let venvPython = workerDir.appending(path: ".venv/bin/python")
        guard FileManager.default.isExecutableFile(atPath: venvPython.path) else {
            return
        }

        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-1210b-s2-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let cache = StageCacheManager(rootDirectory: tmpRoot)
        let layout = ProjectStorageLayout(baseURL: tmpRoot)
        let jobUID = UUID()
        let presetUID = UUID()

        let cropsDir = cache.stage1CropsDirectory(for: jobUID)
        let cropA = cropsDir.appending(path: "cue_0001.png")
        let cropB = cropsDir.appending(path: "cue_0002.png")
        try makePatternedPNG(at: cropA, width: 320, height: 64)
        try makePatternedPNG(at: cropB, width: 320, height: 64)

        let validSample = StyleSampleStorage.samplesDirectory(rootDirectory: tmpRoot, presetUID: presetUID)
            .appending(path: "sample_regular.png")
        try makePatternedPNG(at: validSample, width: 320, height: 64)

        // 1. Nested Stage 2 directory (matching recrop / escalation passes) reads real crops (proven via dedup) and style sample.
        let recropDir = cache.stage2OCRURL(for: jobUID)
            .deletingLastPathComponent()
            .appending(path: "recrop_1", directoryHint: .isDirectory)
        let cue1 = UUID().uuidString
        let cue2 = UUID().uuidString
        let singleCueJSON = ##"{"cues":[{"id":"#001","text":"Target locked.","confidence":0.99}]}"##
        let recropPayload = WorkerStage2OCRPayload(
            jobID: jobUID.uuidString,
            engine: Stage2VisionEngine.geminiAPI.rawValue,
            model: GeminiModelCatalog.defaultVisionModelID,
            cues: [
                WorkerCueInput(id: cue1, index: 1, startMs: 0, endMs: 1000, zone: "bottom", cropPath: cropA.path, stage1Text: "Target locked."),
                WorkerCueInput(id: cue2, index: 2, startMs: 1200, endMs: 2200, zone: "bottom", cropPath: cropB.path, stage1Text: "Target locked."),
            ],
            styleSamples: [WorkerStyleSample(label: "Regular", zone: "bottom", imagePath: validSample.path)],
            outputDir: recropDir.path,
            mockBatchResponses: [singleCueJSON]
        )
        let recropResp = try await WorkerProcessClient.execute(
            request: .stage2OCR(recropPayload),
            launch: .venvPython(workerDirectory: workerDir)
        )
        let recropResult = try #require(recropResp.terminalEvent.stage2Result)
        #expect(recropResult.usage?.deduplicatedCues == 1)
        #expect(recropResult.cues.count == 2)
        #expect(FileManager.default.fileExists(atPath: recropDir.appending(path: "sheets/style_samples.png").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: recropDir.appending(path: "staged_inputs").path).isEmpty)

        // 2. Outside path under Projects/<id>/qc_frames is never staged or read by the Stage 2 worker.
        let projectFrame = try layout.project(jobUID).directory(for: .frames, create: true)
            .appending(path: "private_grab.png")
        try makePatternedPNG(at: projectFrame, width: 320, height: 64)
        let escalationDir = cache.stage2OCRURL(for: jobUID)
            .deletingLastPathComponent()
            .appending(path: "escalation", directoryHint: .isDirectory)
        let confinedPayload = WorkerStage2OCRPayload(
            jobID: jobUID.uuidString,
            engine: Stage2VisionEngine.geminiAPI.rawValue,
            model: GeminiModelCatalog.defaultVisionModelID,
            cues: [
                WorkerCueInput(id: cue1, index: 1, startMs: 0, endMs: 1000, zone: "bottom", cropPath: projectFrame.path, stage1Text: "Locked."),
                WorkerCueInput(id: cue2, index: 2, startMs: 1200, endMs: 2200, zone: "bottom", cropPath: projectFrame.path, stage1Text: "Locked."),
            ],
            styleSamples: [WorkerStyleSample(label: "Private", zone: "bottom", imagePath: projectFrame.path)],
            outputDir: escalationDir.path,
            mockBatchResponses: [
                ##"{"cues":[{"id":"#001","text":"Locked.","confidence":0.95},{"id":"#002","text":"Locked.","confidence":0.95}]}"##,
            ]
        )
        let confinedResp = try await WorkerProcessClient.execute(
            request: .stage2OCR(confinedPayload),
            launch: .venvPython(workerDirectory: workerDir)
        )
        let confinedResult = try #require(confinedResp.terminalEvent.stage2Result)
        #expect((confinedResult.usage?.deduplicatedCues ?? 0) == 0)
        #expect(!FileManager.default.fileExists(atPath: escalationDir.appending(path: "sheets/style_samples.png").path))
    }
}

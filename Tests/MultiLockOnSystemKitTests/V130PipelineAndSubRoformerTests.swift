import Foundation
@testable import MultiLockOnSystemKit
import Testing

// MARK: - 19p WorkerProtocol+V130, Native SubRoformer, Capture Stepper/ETA/Orphans, Dependencies Catalog & Shootout Verdicts

@Suite("19p WorkerProtocol+V130 NDJSON Parity & [Sxx] Speaker Metadata")
struct V130WorkerProtocolParityTests {
    @Test("align_karaoke_syllables round-trips 19o extended fields (selectedSource, rawConfidence, dryConfidence, dryStemPath)")
    func karaokeSyllablesExtendedContract() throws {
        var payload = WorkerAlignKaraokeSyllablesPayload(
            audioPath: "/tmp/ep01.wav",
            startMs: 12_000,
            endMs: 15_500,
            text: "kimi no koe",
            syllables: ["ki", "mi", "no", "ko", "e"],
            model: .mmsKaraokeJapanese,
            language: "ja"
        )
        var pipeline = KaraokePipelineConfiguration()
        pipeline.vocalIsolation = .kimVocal2
        pipeline.dereverb = .bsRoformer
        pipeline.comparesRawAndDry = true
        pipeline.splitsMorae = true
        pipeline.apply(to: &payload, vocalCacheDirectory: URL(filePath: "/tmp/Cache/ep01/stage15/vocal_isolated", directoryHint: .isDirectory))

        let encoded = try WorkerProtocol.encodeNDJSONLine(.alignKaraokeSyllables(payload, requestID: "req-k1"))
        let reqObj = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(reqObj["command"] as? String == "align_karaoke_syllables")
        let body = try #require(reqObj["alignKaraokeSyllables"] as? [String: Any])
        #expect(body["vocalIsolationModel"] as? String == "mlx-community/mel-roformer-kim-vocal-2-mlx")
        #expect(body["dereverbModel"] as? String == "mobiusNT/dereverb-bs-roformer-mlx")
        #expect(body["compareRawAndDry"] as? Bool == true)
        #expect(body["splitMorae"] as? Bool == true)
        #expect(body["vocalCacheDir"] as? String == "/tmp/Cache/ep01/stage15/vocal_isolated")

        let workerEventJSON = """
        {"protocolVersion":1,"requestID":"req-k1","command":"align_karaoke_syllables","kind":"result","karaokeSyllablesResult":{"model":"mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32","syllables":[{"index":0,"text":"ki","startSeconds":12.1,"endSeconds":12.5,"confidence":0.94}],"warnings":[],"selectedSource":"dry","rawConfidence":0.8123,"dryConfidence":0.9412,"dryStemPath":"/tmp/Cache/ep01/stage15/vocal_isolated/mel-roformer-kim-vocal-2-mlx+dereverb-bs-roformer-mlx.wav"}}
        """
        let event = try WorkerProtocol.decodeEventLine(workerEventJSON)
        let res = try #require(event.karaokeSyllablesResult)
        #expect(res.selectedSource == "dry")
        #expect(res.rawConfidence == 0.8123)
        #expect(res.dryConfidence == 0.9412)
        #expect(res.dryStemPath?.hasSuffix("mel-roformer-kim-vocal-2-mlx+dereverb-bs-roformer-mlx.wav") == true)
    }

    @Test("vocal_isolation_shootout matches 19o NDJSON schema verbatim and strips all credentials")
    func vocalShootoutProtocolAndZeroCredentials() throws {
        let payload = WorkerVocalIsolationShootoutPayload(
            audioPath: "/tmp/ep01.wav",
            startMs: 30_000,
            durationMs: 30_000,
            models: [
                WorkerVocalShootoutModelSpec(
                    id: "kim2+dereverb",
                    label: "Kim Vocal 2 + De-Reverb",
                    model: "mlx-community/mel-roformer-kim-vocal-2-mlx",
                    dereverbModel: "mobiusNT/dereverb-bs-roformer-mlx"
                ),
                WorkerVocalShootoutModelSpec(
                    id: "sub",
                    label: "SubRoformer",
                    model: "archimickey/SubRoformer",
                    cachedDryWavPath: "/tmp/Cache/ep01/stage15/vocal_isolated/SubRoformer.wav"
                ),
            ],
            outputDir: "/tmp/Cache/ep01/shootout/run1",
            vocalCacheDir: "/tmp/Cache/ep01/stage15/vocal_isolated"
        )
        let request = WorkerRequest.vocalIsolationShootout(payload, requestID: "req-vs1")
        #expect(request.loadsLocalModel)

        // Ensure zero credentials survive validation.
        var launch = WorkerLaunchConfiguration(
            executablePath: "/bin/sh",
            arguments: [],
            workingDirectory: FileManager.default.temporaryDirectory
        )
        try launch.setEndpointEnvironment(
            WorkerEndpointRole.primary.environment(provider: .gemini, key: "secret-canary"),
            for: .primary
        )
        let validated = try launch.validated(for: request)
        #expect(!validated.environmentOverrides.contains { $0.key.hasPrefix("MLOS_") || $0.value.contains("secret-canary") })

        let line = try WorkerProtocol.encodeNDJSONLine(request)
        let decodedReq = try JSONDecoder().decode(WorkerRequest.self, from: line)
        #expect(decodedReq.command == .vocalIsolationShootout)
        #expect(decodedReq.vocalIsolationShootout == payload)

        // Decode verbatim 19o result event with both an "ok" entry and an "error" entry.
        let responseJSON = """
        {"protocolVersion":1,"requestID":"req-vs1","command":"vocal_isolation_shootout","kind":"result","vocalIsolationShootoutResult":{"rawClipPath":"/tmp/raw_window.wav","windowStartMs":30000,"windowEndMs":60000,"durationSeconds":30.0,"sampleRate":44100,"entries":[{"id":"kim2+dereverb","label":"Kim Vocal 2 + De-Reverb","model":"mlx-community/mel-roformer-kim-vocal-2-mlx","dereverbModel":"mobiusNT/dereverb-bs-roformer-mlx","status":"ok","dryClipPath":"/tmp/01_kim2.wav","elapsedSeconds":6.42,"peakRssBytes":1450000000,"peakMetalBytes":980000000,"rawRms":0.182,"dryRms":0.114,"residualRms":0.141,"rawRmsDb":-14.799,"dryRmsDb":-18.862,"residualRmsDb":-17.016,"dryToResidualSnrDb":-1.846,"vocalRetentionRatio":0.6264,"clippingSampleCount":0,"usedSubRoformerCache":false,"memoryReleased":true,"warnings":[]},{"id":"sub","label":"SubRoformer","model":"archimickey/SubRoformer","dereverbModel":null,"status":"error","dryClipPath":null,"elapsedSeconds":0.02,"peakRssBytes":520000000,"peakMetalBytes":0,"usedSubRoformerCache":false,"memoryReleased":true,"warnings":[],"error":"Missing SubRoformer.wav"}]}}
        """
        let event = try WorkerProtocol.decodeEventLine(responseJSON)
        let result = try #require(event.vocalIsolationShootoutResult)
        #expect(result.sampleRate == 44_100 && result.durationSeconds == 30.0)
        #expect(result.entries.count == 2)
        #expect(result.entries[0].isOK && result.entries[0].dryToResidualSnrDb == -1.846)
        #expect(result.entries[0].peakMetalBytes == 980_000_000 && result.entries[0].memoryReleased)
        #expect(!result.entries[1].isOK && result.entries[1].error == "Missing SubRoformer.wav")
    }

    @Test("Canonical MOSS [Sxx] speaker metadata normalizes, formats, and round-trips across QA, Translate, and Conflict Judge")
    func mossSpeakerMetadataParity() throws {
        #expect(MOSSSpeakerTagFormatter.normalize("[[S01]]") == "S01")
        #expect(MOSSSpeakerTagFormatter.normalize("[S12]") == "S12")
        #expect(MOSSSpeakerTagFormatter.normalize("  S03  ") == "S03")
        #expect(MOSSSpeakerTagFormatter.normalize("Akira") == "Akira")

        #expect(MOSSSpeakerTagFormatter.formatTag("S01") == "[S01]")
        #expect(MOSSSpeakerTagFormatter.formatTag("[[S02]]") == "[S02]")
        #expect(MOSSSpeakerTagFormatter.formatTag("Akira (S01)") == "Akira ([S01])")

        // Stage 3.5 QA output preserves speakerLabel from 19o worker.
        let qaJSON = #"{"cueID":"c1","originalEnglish":"Hi","alignedSourceSTT":"やあ","suggestedRevision":"Hey","rationale":"Tone","speakerLabel":"S01"}"#
        let qa = try JSONDecoder().decode(WorkerStage35QASuggestionOutput.self, from: Data(qaJSON.utf8))
        #expect(qa.speakerLabel == "S01")

        // Translate output preserves speakerLabel from 19o worker.
        let trJSON = #"{"id":"c1","translatedText":"Hey","divergenceFlags":[],"speakerLabel":"S02"}"#
        let tr = try JSONDecoder().decode(WorkerTranslateSubtitleCueOutput.self, from: Data(trJSON.utf8))
        #expect(tr.speakerLabel == "S02")

        // Conflict row forwards normalized speakerLabel.
        let row = SubCompareRow(
            rowIndex: 1,
            cells: [:],
            status: .majorDiff,
            masterText: "Hello",
            masterStartMs: 0,
            masterEndMs: 1_000,
            speakerLabel: "[S04]"
        )
        let conflictRow = WorkerConflictRow(row: row, before: "", after: "")
        #expect(conflictRow.speakerLabel == "S04")
    }
}

// MARK: - SubRoformer Native Swift Core ML Engine Tests

@Suite("19p Native Swift Core ML SubRoformer Engine")
struct SubRoformerEngineTests {
    /// Deterministic mock implementing `SubRoformerMaskInferencing` without requiring the 195 MB `.mlmodelc`.
    private final class MockMaskModel: SubRoformerMaskInferencing, @unchecked Sendable {
        let stem0Gain: Float
        let otherStemsGain: Float
        private let lock = NSLock()
        private(set) var observedInputShapes: [[Int]] = []

        init(stem0Gain: Float, otherStemsGain: Float = 0.0) {
            self.stem0Gain = stem0Gain
            self.otherStemsGain = otherStemsGain
        }

        func predictMask(features: [Float], shape: [Int]) throws -> (mask: [Float], shape: [Int]) {
            lock.lock()
            observedInputShapes.append(shape)
            lock.unlock()

            let stemCount = 4
            let stemElements = features.count
            var mask = [Float](repeating: otherStemsGain, count: stemCount * stemElements)
            for i in 0..<stemElements {
                mask[i] = stem0Gain // Stem 0 = vocals
            }
            return (mask, [1, stemCount, shape[1], shape[2], shape[3]])
        }
    }

    /// Builds a valid unity-passband `SubRoformerDSPParameters` on band 0 (48 kHz, `w [128, 48000]`, `up [12000]`, `f_center [128]`)
    /// so a low-frequency 48 kHz stereo test tone passes cleanly through 4x OLA, 60x decimation/upsampling, and 32-pt STFT/iSTFT.
    private static func makeTestDSPParameters(config: SubRoformerConfig = .default) throws -> SubRoformerDSPParameters {
        let fCenter = [Float](repeating: 0, count: config.subbandCount)
        let dec = config.decimationFactor
        let cutoff = 1.0 / Double(2 * dec) // Nyquist of decimated baseband

        // Windowed sinc lowpass for analysis band 0 (length 48000) and upsampling filter `up` (length 12000).
        func windowedSinc(length: Int, halfSpan: Int, gain: Double) -> [Float] {
            var buf = [Float](repeating: 0, count: length)
            let center = length / 2
            for k in -halfSpan...halfSpan {
                let idx = center + k
                guard idx >= 0 && idx < length else { continue }
                let sincVal: Double
                if k == 0 {
                    sincVal = 2.0 * cutoff
                } else {
                    let x = Double(k)
                    sincVal = sin(2.0 * Double.pi * cutoff * x) / (Double.pi * x)
                }
                let hann = 0.5 + 0.5 * cos(Double.pi * Double(k) / Double(halfSpan + 1))
                buf[idx] = Float(gain * sincVal * hann)
            }
            return buf
        }

        let up = windowedSinc(length: config.upsampleFilterLength, halfSpan: 600, gain: Double(dec))
        var w = [Float](repeating: 0, count: config.subbandCount * config.analysisFilterLength)
        let band0 = windowedSinc(length: config.analysisFilterLength, halfSpan: 600, gain: 1.0)
        for i in 0..<config.analysisFilterLength {
            w[i] = band0[i]
        }
        return try SubRoformerDSPParameters(
            fCenter: fCenter,
            up: up,
            w: w,
            subbandCount: config.subbandCount,
            analysisFilterLength: config.analysisFilterLength
        )
    }

    @Test("Safetensors codec parses f_center [128], up [12000], w [128, 48000] and rejects corrupt inputs")
    func safetensorsHeaderAndValidation() throws {
        // Test compact valid safetensors round-trip with exact shape verification.
        let miniCfg = SubRoformerConfig(
            sampleRate: 48_000, chunkSize: 96_000, numOverlap: 4,
            subbandCount: 4, decimationFactor: 60, analysisFilterLength: 16, upsampleFilterLength: 8
        )
        let fCenter: [Float] = [0.0, 0.1, 0.2, 0.3]
        let up: [Float] = [1, 2, 3, 4, 5, 6, 7, 8]
        let w = (0..<(4 * 16)).map { Float($0) * 0.25 }

        let blob = try SubRoformerSafetensorsCodec.encodeFloat32Tensors([
            (name: "f_center", shape: [4], values: fCenter),
            (name: "up", shape: [8], values: up),
            (name: "w", shape: [4, 16], values: w),
        ])
        let parsed = try SubRoformerDSPParameters.parse(safetensorsData: blob, expectedConfig: miniCfg)
        #expect(parsed.fCenter == fCenter)
        #expect(parsed.up == up)
        #expect(parsed.w == w)

        // Verify production header metadata parsing for [128], [12000], [128, 48000] shapes.
        let prodHeaderDict: [String: Any] = [
            "__metadata__": ["format": "pt"],
            "f_center": ["dtype": "F32", "shape": [128], "data_offsets": [0, 128 * 4]],
            "up": ["dtype": "F32", "shape": [12_000], "data_offsets": [128 * 4, (128 + 12_000) * 4]],
            "w": ["dtype": "F32", "shape": [128, 48_000], "data_offsets": [(128 + 12_000) * 4, (128 + 12_000 + 128 * 48_000) * 4]],
        ]
        let headerJSON = try JSONSerialization.data(withJSONObject: prodHeaderDict, options: [.sortedKeys])
        var prodFile = Data()
        var lenLE = UInt64(headerJSON.count).littleEndian
        withUnsafeBytes(of: &lenLE) { prodFile.append(contentsOf: $0) }
        prodFile.append(headerJSON)
        prodFile.append(Data(count: (128 + 12_000 + 128 * 48_000) * 4))
        let prodHeader = try SubRoformerSafetensorsCodec.parseHeader(prodFile)
        #expect(prodHeader.tensors["f_center"]?.shape == [128])
        #expect(prodHeader.tensors["up"]?.shape == [12_000])
        #expect(prodHeader.tensors["w"]?.shape == [128, 48_000])

        // Reject truncated / wrong-shape / wrong-dtype blobs cleanly.
        #expect(throws: SubRoformerError.self) {
            _ = try SubRoformerSafetensorsCodec.parseHeader(Data([1, 2, 3]))
        }
        #expect(throws: SubRoformerError.self) {
            _ = try SubRoformerDSPParameters.parse(safetensorsData: blob, expectedConfig: .default)
        }
    }

    @Test("48 kHz 2-second 4x OLA framing, [1, 128, 201, 128] shape, stem-0 selection, and Cache/SubRoformer.wav output")
    func olaRoundTripAndEpisodeCacheWrite() throws {
        let dsp = try Self.makeTestDSPParameters()
        let engine = SubRoformerEngine(dsp: dsp, config: .default)

        // Generate 2.5 seconds (120,000 samples) at 48 kHz so 4x OLA runs multiple overlapping 96,000-sample chunks.
        let sampleCount = 120_000
        let sampleRate = 48_000.0
        var left = [Float](repeating: 0, count: sampleCount)
        var right = [Float](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            let t = Double(i) / sampleRate
            left[i] = Float(0.45 * sin(2.0 * Double.pi * 180.0 * t))
            right[i] = Float(0.35 * sin(2.0 * Double.pi * 240.0 * t))
        }

        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mls-19p-subroformer-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let inputURL = tmpRoot.appending(path: "source_mix.wav", directoryHint: .notDirectory)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: left, right: right, sampleRate: 48_000, to: inputURL)
        let originalInputData = try Data(contentsOf: inputURL)

        // 1. Identity mask on stem 0 (stems 1..3 = 0) writes Cache/<jobID>/stage15/vocal_isolated/SubRoformer.wav
        let identityMask = MockMaskModel(stem0Gain: 1.0, otherStemsGain: 0.0)
        let jobID = UUID()
        let res = try engine.separateToEpisodeCache(
            inputAudioURL: inputURL,
            jobUID: jobID,
            cacheRootDirectory: tmpRoot,
            maskModel: identityMask
        )

        #expect(identityMask.observedInputShapes.count == 2) // 0 and 24,000 for 120,000 samples
        #expect(identityMask.observedInputShapes.allSatisfy { $0 == [1, 128, 201, 128] })
        #expect(res.outputWavURL.path.contains("/Cache/\(jobID.uuidString)/stage15/vocal_isolated/SubRoformer.wav"))
        #expect(!res.outputWavURL.path.contains("/Projects/"))
        #expect(AudioTrackExtractor.isValidWaveFile(at: res.outputWavURL))
        #expect(try Data(contentsOf: inputURL) == originalInputData, "Source media must never be modified")

        let decodedOut = try SubRoformerWaveIO.readStereoFloat32(from: res.outputWavURL, targetSampleRate: 48_000)
        #expect(decodedOut.frameCount == sampleCount)
        #expect(res.metrics.dryRms > 0.15, "Identity mask on stem 0 preserves baseband vocal energy")
        #expect(res.metrics.vocalRetentionRatio > 0.6)

        // 2. Zero mask on stem 0 with stems 1..3 = 1.0 produces exact silence, proving stem-0-only synthesis.
        let silentVocalsMask = MockMaskModel(stem0Gain: 0.0, otherStemsGain: 1.0)
        let silentOutURL = tmpRoot.appending(path: "silent_stem0.wav", directoryHint: .notDirectory)
        let silentRes = try engine.separateToWAV(
            inputAudioURL: inputURL,
            outputWavURL: silentOutURL,
            maskModel: silentVocalsMask
        )
        #expect(silentRes.metrics.dryRms == 0.0)

        // 3. Refusing source overwrite guard
        #expect(throws: SubRoformerError.refusedSourceOverwrite) {
            _ = try engine.separateToWAV(inputAudioURL: inputURL, outputWavURL: inputURL, maskModel: identityMask)
        }
    }
}

// MARK: - Capture & Queue 1 -> 3.5 Stepper, EWMA ETA & Orphan Cleanup Tests

@Suite("19p Capture & Queue Stepper, EWMA ETA & Orphan Cache Cleanup")
struct CaptureQueuePipelineEngineTests {
    @Test("Unified 1 -> 3.5 stepper tracks completed, running, stale, paused, and Resume target accurately")
    func stepperModelStatesAndResume() {
        let states: [PipelineStage: StageCacheState] = [
            .stage1CueDetection: .cached,
            .stage15AudioSTT: .cached,
            .stage2VisionOCR: .pending,
            .stage25Enrichment: .pending,
            .stage35TranslationQA: .disabled,
        ]
        let model = CapturePipelineStepperModel.build(
            stageStates: states,
            pausedAfterStage: .stage15AudioSTT
        )

        #expect(model.steps.count == 6)
        #expect(model.steps.map(\.step.badgeNumber) == ["1", "1.5", "2", "2.5", "3", "3.5"])
        #expect(model.steps[0].state == .completed)
        #expect(model.steps[1].state == .completed)
        #expect(model.steps[2].state == .paused)
        #expect(model.steps[5].state == .disabled)
        #expect(model.lastCompletedStage == .stage15AudioSTT)
        #expect(model.nextResumeStage == .stage2VisionOCR)
        #expect(model.canResume == true)
        #expect(model.resumeActionTitle == "Resume from Stage 2")
        #expect(model.completedCount == 2 && model.enabledCount == 5)
    }

    @Test("EWMA ETA warms up cleanly, converges on steady progress, and damps single-interval spikes")
    func ewmaETASmoothingAndSpikeDamping() {
        var estimator = EWMAETAEstimator(alpha: 0.25, warmupSamples: 2)
        estimator.resetForNewStage(initialProgress: 0.0, at: 100.0)
        #expect(estimator.estimatedRemainingSeconds() == nil)
        #expect(EWMAETAEstimator.formatETA(nil) == "Estimating…")

        // Steady 0.05 progress per second (20 s total stage).
        estimator.observe(progress: 0.05, at: 101.0)
        #expect(estimator.estimatedRemainingSeconds() == nil) // 1 sample < warmupSamples (2)
        estimator.observe(progress: 0.10, at: 102.0)
        let etaAt10 = try! #require(estimator.estimatedRemainingSeconds(currentProgress: 0.10))
        #expect(abs(etaAt10 - 18.0) < 0.5)

        // Inject a huge momentary stall (10x slower for one tick): EWMA must damp it rather than jumping to 170 s.
        estimator.observe(progress: 0.15, at: 112.0)
        let etaAfterStall = try! #require(estimator.estimatedRemainingSeconds(currentProgress: 0.15))
        #expect(etaAfterStall < 30.0, "Spike damping must prevent wild ETA jitter")

        // Stage duration EWMA updates smoothly.
        estimator.observeCompletedStage(.stage1CueDetection, durationSeconds: 12.0)
        estimator.observeCompletedStage(.stage1CueDetection, durationSeconds: 20.0)
        #expect(abs((estimator.stageDurationEWMA[.stage1CueDetection] ?? 0) - 14.0) < 0.01)

        #expect(EWMAETAEstimator.formatETA(5.0) == "< 10s left")
        #expect(EWMAETAEstimator.formatETA(84.0) == "~1m 24s left")
    }

    @Test("StageCacheOrphanScanner detects and removes stale partials/checkpoints/orphan folders without touching Projects/")
    func orphanDetectionAndSafeCleanup() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-19p-orphans-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let cache = StageCacheManager(rootDirectory: root)
        let layout = ProjectStorageLayout(baseURL: root)
        let activeJob = UUID()
        let deletedJob = UUID()

        // Valid cached Stage 2 artifact + protected project file.
        try cache.saveStage2OCR([CachedStage2Cue(id: UUID().uuidString, text: "Kept line")], fingerprint: "fp2", jobUID: activeJob)
        let projDir = try layout.project(activeJob).directory(for: .checkpoints, create: true)
        let keptProjectFile = projDir.appending(path: "checkpoint.json")
        try Data("{}".utf8).write(to: keptProjectFile)

        // Orphan artifacts inside active job cache.
        let jobCacheDir = try layout.cacheDirectory(for: activeJob, create: true)
        let staleCheckpoint = jobCacheDir.appending(path: "stage2/checkpoints", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staleCheckpoint, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 2048).write(to: staleCheckpoint.appending(path: "batch_0.json"))

        let tempPartial = jobCacheDir.appending(path: "stage15/.mls-partial.tmp")
        try FileManager.default.createDirectory(at: tempPartial.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 2, count: 1024).write(to: tempPartial)

        let abandonedScratch = try layout.reextractCacheDirectory(for: activeJob, create: true).appending(path: "stale-run", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: abandonedScratch, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 512).write(to: abandonedScratch.appending(path: "tmp.png"))

        // Orphaned job cache directory for a deleted job.
        let orphanJobDir = try layout.cacheDirectory(for: deletedJob, create: true)
        try Data(repeating: 4, count: 4096).write(to: orphanJobDir.appending(path: "manifest.json"))

        let states: [PipelineStage: StageCacheState] = [.stage2VisionOCR: .cached]
        let jobReport = StageCacheOrphanScanner.scanJob(activeJob, in: cache, stageStates: states)
        let wsOrphans = StageCacheOrphanScanner.scanWorkspaceOrphanJobFolders(in: cache, knownJobUIDs: [activeJob])

        #expect(jobReport.artifacts.count == 3)
        #expect(Set(jobReport.artifacts.map(\.kind)) == [.staleCheckpointDir, .partialTempFile, .abandonedScratchDir])
        #expect(wsOrphans.count == 1 && wsOrphans[0].kind == .orphanedJobCacheDir)

        let outcome = StageCacheOrphanScanner.cleanup(jobReport.artifacts + wsOrphans, in: cache)
        #expect(outcome.removedCount == 4 && outcome.skippedCount == 0 && outcome.freedBytes >= 7680)
        #expect(cache.loadStage2OCR(jobUID: activeJob)?.count == 1, "Valid stage artifact must stay intact")
        #expect(FileManager.default.fileExists(atPath: keptProjectFile.path), "Projects/ must never be touched")
        #expect(!FileManager.default.fileExists(atPath: orphanJobDir.path))
    }
}

// MARK: - Dependencies 8-Model Catalog, Vocal Shootout Metrics & Engine Shootout 3-State Verdict Tests

@Suite("19p Dependencies v1.3.0 Catalog, Vocal Shootout & Engine Shootout 3-State Verdict")
struct V130CatalogAndShootoutTests {
    @Test("All 9 karaoke models are cataloged with licenses, SubRoformer MUSDB18-HQ notice, and scanner verification")
    func dependenciesKaraokeModelCatalogAndScanner() throws {
        let v130Models = LocalModelSpec.vocalAndAlignmentCatalog
        #expect(v130Models.count == 9)
        let repoIDs = Set(v130Models.map(\.repoID))
        #expect(repoIDs == [
            "mlx-community/mel-roformer-kim-vocal-2-mlx",
            "mobiusNT/karaoke-bs-roformer-mlx",
            "mobiusNT/bs-roformer-karaoke-mlx",
            "mobiusNT/dereverb-bs-roformer-mlx",
            "mobiusNT/bs-roformer-viperx-ep317-mlx-fp32",
            "mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32",
            "mlx-community/Qwen3-ForcedAligner-0.6B-bf16",
            "archimickey/SubRoformer",
            "boonyakorn-tan/kugiri",
        ])

        let sub = try #require(v130Models.first { $0.repoID == "archimickey/SubRoformer" })
        #expect(sub.isCoreMLPackage)
        #expect(sub.licenseTag == "MIT")
        #expect(sub.datasetNotice?.contains("MUSDB18-HQ") == true)
        #expect(sub.downloadAllowPatterns == SubRoformerModelBundle.downloadAllowPatterns)

        let dlArgs = ModelCacheScanner.downloadCommandArguments(spec: sub, destinationDirectory: URL(filePath: "/tmp/sub"))
        #expect(dlArgs.joined(separator: " ").contains("allow_patterns"))

        // Verify scanner recognizes BS-RoFormer (.yaml + .safetensors) and SubRoformer Core ML package.
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-19p-models-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let bsSpec = try #require(v130Models.first { $0.repoID == "mobiusNT/karaoke-bs-roformer-mlx" })
        let bsDir = root.appending(path: bsSpec.directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bsDir, withIntermediateDirectories: true)
        try Data("model:\n  dim: 256\n".utf8).write(to: bsDir.appending(path: "karaoke_bs_roformer_anvuew.yaml"))
        try Data(repeating: 7, count: 1024).write(to: bsDir.appending(path: "karaoke_bs_roformer_anvuew.safetensors"))
        #expect(ModelCacheScanner.scan(spec: bsSpec, rootDirectory: root).presence == .verified)

        let subPkg = root.appending(path: "\(sub.directoryName)/\(SubRoformerModelBundle.defaultCoreMLSubpath)", directoryHint: .isDirectory)
        let maskDir = subPkg.appending(path: "mask.mlmodelc", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: maskDir, withIntermediateDirectories: true)
        try Data("program".utf8).write(to: maskDir.appending(path: "model.mil"))
        try Data(repeating: 9, count: 1024).write(to: subPkg.appending(path: "dsp.safetensors"))
        #expect(ModelCacheScanner.scan(spec: sub, rootDirectory: root).presence == .verified)
        #expect(SubRoformerModelBundle.locate(in: root.appending(path: sub.directoryName)) != nil)

        // Ensure LocalModelChoices(role: .speechToText) does NOT accidentally include RoFormer separators.
        let allStatuses = ModelCacheScanner.scanAll(models: LocalModelSpec.catalog, rootDirectory: root)
        let sttChoices = LocalModelChoices(role: .speechToText, saved: "", statuses: allStatuses)
        #expect(!sttChoices.installedIDs.contains(bsSpec.repoID))
        #expect(!sttChoices.installedIDs.contains(sub.repoID))
    }

    @Test("VocalShootoutMetrics matches RMS/dBFS/SNR/retention/clipping contract and highlights fastest & highest SNR")
    func vocalShootoutMetricsAndReport() {
        let rawL: [Float] = [0.5, -0.5, 0.5, -0.5]
        let rawR: [Float] = [0.5, -0.5, 0.5, -0.5]
        let dryL: [Float] = [0.4, -0.4, 0.4, -0.4]
        let dryR: [Float] = [0.4, -0.4, 0.4, -0.4]
        let metrics = VocalShootoutMetrics.compute(rawLeft: rawL, rawRight: rawR, dryLeft: dryL, dryRight: dryR)
        #expect(abs(metrics.rawRms - 0.5) < 1e-4)
        #expect(abs(metrics.dryRms - 0.4) < 1e-4)
        #expect(abs(metrics.residualRms - 0.1) < 1e-4)
        #expect(abs(metrics.vocalRetentionRatio - 0.8) < 1e-3)
        #expect(metrics.dryToResidualSnrDb > 12.0 && metrics.dryToResidualSnrDb < 12.1)
        #expect(metrics.clippingSampleCount == 0)

        let report = VocalShootoutReport(
            rawClipPath: "/tmp/raw.wav",
            windowStartMs: 0,
            windowEndMs: 30_000,
            durationSeconds: 30.0,
            sampleRate: 48_000,
            entries: [
                VocalShootoutEntryResult(
                    id: "sub", label: "SubRoformer", vocalModel: .fourStems, modelRepoID: "archimickey/SubRoformer",
                    dereverbModel: nil, runtimeBadge: "Core ML", isOK: true, dryClipPath: "/tmp/sub.wav",
                    elapsedSeconds: 3.1, peakRssBytes: 400_000_000, peakMetalBytes: 0,
                    metrics: metrics, usedNativeCoreML: true, memoryReleased: true
                ),
                VocalShootoutEntryResult(
                    id: "kim", label: "Kim Vocal 2", vocalModel: .kimVocal2, modelRepoID: "mlx-community/mel-roformer-kim-vocal-2-mlx",
                    dereverbModel: nil, runtimeBadge: "MLX", isOK: true, dryClipPath: "/tmp/kim.wav",
                    elapsedSeconds: 5.4, peakRssBytes: 900_000_000, peakMetalBytes: 600_000_000,
                    metrics: VocalShootoutMetrics(
                        rawRms: 0.5, dryRms: 0.45, residualRms: 0.05, rawRmsDb: -6, dryRmsDb: -6.9,
                        residualRmsDb: -26, dryToResidualSnrDb: 19.1, vocalRetentionRatio: 0.9, clippingSampleCount: 0
                    ),
                    usedNativeCoreML: false, memoryReleased: true
                ),
            ]
        )
        #expect(report.fastestEntryID == "sub")
        #expect(report.highestSNREntryID == "kim")
    }

    @Test("EngineShootoutEngine produces accurate 3-state verdicts (clearWinner, tie, inconclusive/partial)")
    func engineShootoutThreeStateVerdict() {
        let c1 = UUID()
        let c2 = UUID()
        let gtCues = [
            EngineShootoutCueInput(id: c1, index: 1, startMs: 0, endMs: 1_000, currentText: "", referenceText: "Let's go now"),
            EngineShootoutCueInput(id: c2, index: 2, startMs: 1_000, endMs: 2_000, currentText: "", referenceText: "Watch out"),
        ]
        let noRefCues = gtCues.map {
            EngineShootoutCueInput(id: $0.id, index: $0.index, startMs: $0.startMs, endMs: $0.endMs, currentText: "", referenceText: nil)
        }
        let specA = EngineShootoutCandidateSpec(engineSlug: "geminiAPI", model: "mA", label: "Engine A")
        let specB = EngineShootoutCandidateSpec(engineSlug: "mlxVLM", model: "mB", label: "Engine B")

        // 1. Clear winner
        let clear = EngineShootoutEngine.evaluate(mode: .ocr, cues: gtCues, runs: [
            EngineShootoutEngineRun(spec: specA, outputsByCueID: [c1: "Let's go now", c2: "Watch out"], elapsedMs: 500),
            EngineShootoutEngineRun(spec: specB, outputsByCueID: [c1: "Lets run now", c2: "Look out"], elapsedMs: 200),
        ])
        #expect(clear.verdict.kind == .clearWinner)
        #expect(clear.winnerEngineID == specA.id)
        #expect(clear.scorecards[0].rank == 1 && clear.scorecards[1].rank == 2)

        // 2. Exact accuracy tie (latency differs, must NOT collapse into false binary winner!)
        let tied = EngineShootoutEngine.evaluate(mode: .ocr, cues: gtCues, runs: [
            EngineShootoutEngineRun(spec: specA, outputsByCueID: [c1: "Let's go now", c2: "Watch out"], elapsedMs: 500),
            EngineShootoutEngineRun(spec: specB, outputsByCueID: [c1: "Let's go now", c2: "Watch out"], elapsedMs: 250),
        ])
        #expect(tied.verdict.kind == .tie)
        #expect(tied.winnerEngineID == nil)
        #expect(tied.verdict.tiedEngineIDs == [specB.id, specA.id])
        #expect(tied.scorecards[0].rank == 1 && tied.scorecards[1].rank == 1)

        // 3. 2-engine agreement mode with divergence & no ground truth -> Inconclusive
        let noRefDiv = EngineShootoutEngine.evaluate(mode: .ocr, cues: noRefCues, runs: [
            EngineShootoutEngineRun(spec: specA, outputsByCueID: [c1: "Alpha", c2: "Beta"], elapsedMs: 300),
            EngineShootoutEngineRun(spec: specB, outputsByCueID: [c1: "Gamma", c2: "Beta"], elapsedMs: 100),
        ])
        #expect(noRefDiv.verdict.kind == .inconclusive)
        #expect(noRefDiv.verdict.isPartial == false)
        #expect(noRefDiv.winnerEngineID == nil)

        // 4. Partial run (Engine B failed 1 cue) -> Inconclusive (isPartial = true)
        let partial = EngineShootoutEngine.evaluate(mode: .ocr, cues: gtCues, runs: [
            EngineShootoutEngineRun(spec: specA, outputsByCueID: [c1: "Let's go now", c2: "Watch out"], elapsedMs: 300),
            EngineShootoutEngineRun(spec: specB, outputsByCueID: [c1: "Let's go now"], elapsedMs: 200, failedCueIDs: [c2]),
        ])
        #expect(partial.verdict.kind == .inconclusive)
        #expect(partial.verdict.isPartial == true)
        #expect(partial.winnerEngineID == nil)

        // 5. All candidates failed -> Inconclusive
        let allFailed = EngineShootoutEngine.evaluate(mode: .ocr, cues: gtCues, runs: [
            EngineShootoutEngineRun(spec: specA, outputsByCueID: [:], elapsedMs: 50, failedCueIDs: [c1, c2], errorMessage: "Timeout"),
            EngineShootoutEngineRun(spec: specB, outputsByCueID: [:], elapsedMs: 50, failedCueIDs: [c1, c2], errorMessage: "Offline"),
        ])
        #expect(allFailed.verdict.kind == .inconclusive)
        #expect(allFailed.winnerEngineID == nil)
    }

    @Test("ASSExporter output stays byte-identical for plain dialogue and timed karaoke")
    func assExporterByteParity() {
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_500, text: "Hello, world!"),
            ExportableSubtitleCue(
                index: 2,
                startMs: 4_000,
                endMs: 6_000,
                text: "kimi no koe",
                karaoke: CueKaraoke(
                    leadCs: 10,
                    syllables: [
                        .init(text: "ki", durationCs: 20),
                        .init(text: "mi ", durationCs: 30),
                        .init(text: "no ", durationCs: 40),
                        .init(text: "ko", durationCs: 50),
                        .init(text: "e", durationCs: 50),
                    ]
                )
            ),
        ]
        let first = ASSExporter.render(cues)
        let second = ASSExporter.render(cues)
        #expect(first == second)
        #expect(first.contains("Dialogue: 0,0:00:01.00,0:00:03.50,Default,,0,0,0,,Hello, world!"))
        #expect(first.contains(#",{\k10}{\kf20}ki{\kf30}mi {\kf40}no {\kf50}ko{\kf50}e"#))
    }
}

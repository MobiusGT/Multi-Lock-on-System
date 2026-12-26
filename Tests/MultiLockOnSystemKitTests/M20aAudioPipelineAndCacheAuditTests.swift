import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("20a Audio Pipeline, SubRoformer, Stem Cache & Heavy Purge Audit Fixes")
struct M20aAudioPipelineAndCacheAuditTests {
    // MARK: - Helpers

    private static func makeMinimalDSPParameters(config: SubRoformerConfig = .default) throws -> SubRoformerDSPParameters {
        var fCenter = [Float](repeating: 0, count: config.subbandCount)
        fCenter[0] = 0.0
        var w = [Float](repeating: 0, count: config.subbandCount * config.analysisFilterLength)
        w[config.analysisFilterLength / 2] = 1.0
        var up = [Float](repeating: 0, count: config.upsampleFilterLength)
        up[config.upsampleFilterLength / 2] = Float(config.decimationFactor)
        return try SubRoformerDSPParameters(
            fCenter: fCenter,
            up: up,
            w: w,
            subbandCount: config.subbandCount,
            analysisFilterLength: config.analysisFilterLength
        )
    }

    private struct ConstantGainMaskModel: SubRoformerMaskInferencing {
        let stem0Gain: Float
        let otherStemsGain: Float
        let config: SubRoformerConfig = .default

        func predictMask(features: [Float], shape: [Int]) throws -> (mask: [Float], shape: [Int]) {
            let stemSize = config.subbandCount * config.stftFrameCount * config.featureChannels
            var mask = [Float](repeating: otherStemsGain, count: config.stemCount * stemSize)
            for i in 0..<stemSize {
                mask[i] = stem0Gain
            }
            return (mask, config.maskShape)
        }
    }

    private struct NonFiniteMaskModel: SubRoformerMaskInferencing {
        let config: SubRoformerConfig = .default

        func predictMask(features: [Float], shape: [Int]) throws -> (mask: [Float], shape: [Int]) {
            let stemSize = config.subbandCount * config.stftFrameCount * config.featureChannels
            var mask = [Float](repeating: 0, count: config.stemCount * stemSize)
            for i in 0..<stemSize {
                switch i % 3 {
                case 0: mask[i] = .nan
                case 1: mask[i] = .infinity
                default: mask[i] = -.infinity
                }
            }
            return (mask, config.maskShape)
        }
    }

    // MARK: - B-12: Double Per-Block Resampling & vDSP_vlint count-2 Clamp

    @Test("B-12: Double per-block resampling stays exact past 2^24 samples with zero sample skips")
    func doubleBlockResamplingPast24BitFloatLimit() {
        // 20,000,000 samples at 16 kHz (~20.8 min) exceeds Float's 2^24 = 16,777,216 integer limit.
        let baseSrc = 20_000_000
        let srcWindowCount = 120
        let totalSourceCount = baseSrc + srcWindowCount
        let ramp = (0..<srcWindowCount).map { Float($0) }

        let outStart = baseSrc * 3 // 60,000,000 at 48 kHz
        let outCount = 300
        var output = [Float](repeating: -1, count: outCount)

        ramp.withUnsafeBufferPointer { buf in
            SubRoformerWaveIO.resampleLinearRange(
                sourceSamples: buf,
                sourceBaseIndex: baseSrc,
                totalSourceCount: totalSourceCount,
                outputStartIndex: outStart,
                outputCount: outCount,
                sourceRate: 16_000,
                targetRate: 48_000,
                into: &output,
                outputOffset: 0
            )
        }

        let ratio = 16_000.0 / 48_000.0
        for j in 0..<outCount {
            let expected = Float(Double(outStart + j) * ratio - Double(baseSrc))
            #expect(abs(output[j] - expected) < 1e-3, "Sample drift at offset \(j): got \(output[j]), expected \(expected)")
            if j > 0 {
                #expect(output[j] > output[j - 1], "Resampled ramp must advance strictly without Float index skips")
            }
        }
    }

    @Test("B-12: vDSP_vlint control index strictly clamps to <= sliceLength - 2 and preserves 2-sample tail")
    func vlintControlClampAndShortBufferBoundary() {
        for sliceLength in [2, 3, 10, 4_098, 65_538] {
            let control = SubRoformerWaveIO.maxSafeVlintControl(forSliceLength: sliceLength)
            #expect(control >= 0)
            #expect(Int(trunc(control)) <= sliceLength - 2)
        }

        let resampled = SubRoformerWaveIO.resampleLinear([0.0, 10.0], from: 16_000, to: 48_000)
        #expect(resampled.count == 6)
        #expect(abs(resampled[0] - 0.0) < 1e-4)
        #expect(abs(resampled[1] - (10.0 / 3.0)) < 1e-3)
        #expect(abs(resampled[2] - (20.0 / 3.0)) < 1e-3)
        #expect(abs(resampled[3] - 10.0) < 1e-4)
        #expect(abs(resampled[4] - 10.0) < 1e-4)
        #expect(abs(resampled[5] - 10.0) < 1e-4)
    }

    // MARK: - B-35: Non-Finite / NaN Sample Guard

    @Test("B-35: sanitizeAndClampSample maps NaN and +/-Inf to 0 and clamps finite values to [-1, 1]")
    func sanitizeAndClampSampleCases() {
        #expect(SubRoformerEngine.sanitizeAndClampSample(.nan) == 0)
        #expect(SubRoformerEngine.sanitizeAndClampSample(.signalingNaN) == 0)
        #expect(SubRoformerEngine.sanitizeAndClampSample(.infinity) == 0)
        #expect(SubRoformerEngine.sanitizeAndClampSample(-.infinity) == 0)
        #expect(SubRoformerEngine.sanitizeAndClampSample(2.25) == 1.0)
        #expect(SubRoformerEngine.sanitizeAndClampSample(-2.25) == -1.0)
        #expect(SubRoformerEngine.sanitizeAndClampSample(0.42) == 0.42)
    }

    @Test("B-35: Non-finite Core ML mask outputs become silent 0 instead of full-scale +1.0")
    func nonFiniteMaskBecomesZeroNotFullScale() throws {
        let engine = try SubRoformerEngine(dsp: Self.makeMinimalDSPParameters(), config: .default)
        let sampleCount = 4_800
        let left = (0..<sampleCount).map { Float(0.5 * sin(2.0 * Double.pi * 220.0 * Double($0) / 48_000.0)) }
        let right = left
        let audio = SubRoformerStereoAudio(left: left, right: right, sampleRate: 48_000)

        let (separated, _) = try engine.separateStereo(audio, maskModel: NonFiniteMaskModel())
        #expect(separated.left.allSatisfy { $0 == 0 && $0.isFinite })
        #expect(separated.right.allSatisfy { $0 == 0 && $0.isFinite })

        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-nan-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let inputURL = tmp.appending(path: "in.wav")
        let outputURL = tmp.appending(path: "out.wav")
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: left, right: right, sampleRate: 48_000, to: inputURL)

        let result = try engine.separateToWAV(inputAudioURL: inputURL, outputWavURL: outputURL, maskModel: NonFiniteMaskModel())
        #expect(result.metrics.clippingSampleCount == 0)
        #expect(result.metrics.dryRms == 0)

        let decoded = try SubRoformerWaveIO.readStereoFloat32(from: outputURL, targetSampleRate: 48_000)
        #expect(decoded.left.allSatisfy { $0 == 0 && $0.isFinite })
        #expect(decoded.right.allSatisfy { $0 == 0 && $0.isFinite })
    }

    // MARK: - B-14: Streaming WAV Output Equality & Cancel Cleanup

    @Test("B-14: Streaming separateToWAV matches in-memory separateStereo output and metrics exactly")
    func streamingSeparateToWAVMatchesInMemoryExactly() throws {
        let engine = try SubRoformerEngine(dsp: Self.makeMinimalDSPParameters(), config: .default)
        let mask = ConstantGainMaskModel(stem0Gain: 0.85, otherStemsGain: 0.0)

        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-stream-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 2.6 seconds at 16 kHz -> resampled to 48 kHz (124,800 frames -> 3 overlapping OLA chunks).
        let srcRate = 16_000
        let srcFrames = 41_600
        var inL = [Float](repeating: 0, count: srcFrames)
        var inR = [Float](repeating: 0, count: srcFrames)
        for i in 0..<srcFrames {
            let t = Double(i) / Double(srcRate)
            inL[i] = Float(0.45 * sin(2.0 * Double.pi * 160.0 * t))
            inR[i] = Float(0.35 * sin(2.0 * Double.pi * 210.0 * t))
        }

        let inputURL = tmp.appending(path: "input_16k.wav")
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: inL, right: inR, sampleRate: srcRate, to: inputURL)

        let streamedURL = tmp.appending(path: "streamed.wav")
        let streamResult = try engine.separateToWAV(inputAudioURL: inputURL, outputWavURL: streamedURL, maskModel: mask)

        let referenceRaw = try SubRoformerWaveIO.readStereoFloat32(from: inputURL, targetSampleRate: 48_000)
        let (referenceVocals, referenceChunks) = try engine.separateStereo(referenceRaw, maskModel: mask)
        let referenceURL = tmp.appending(path: "reference.wav")
        try SubRoformerWaveIO.writeStereoPCM16Atomically(
            left: referenceVocals.left,
            right: referenceVocals.right,
            sampleRate: 48_000,
            to: referenceURL
        )
        let referenceMetrics = VocalShootoutMetrics.compute(
            rawLeft: referenceRaw.left,
            rawRight: referenceRaw.right,
            dryLeft: referenceVocals.left,
            dryRight: referenceVocals.right
        )

        #expect(streamResult.chunkCount == referenceChunks)
        #expect(streamResult.metrics == referenceMetrics)
        #expect(try Data(contentsOf: streamedURL) == Data(contentsOf: referenceURL))
    }

    @Test("B-14: Cancelled separateToWAV leaves neither destination WAV nor partial temp files")
    func cancelledSeparateToWAVCleansUpTempFiles() async throws {
        let engine = try SubRoformerEngine(dsp: Self.makeMinimalDSPParameters(), config: .default)
        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-cancel-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let inputURL = tmp.appending(path: "in.wav")
        let outputURL = tmp.appending(path: "SubRoformer.wav")
        let samples = [Float](repeating: 0.1, count: 4_800)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: samples, right: samples, sampleRate: 48_000, to: inputURL)

        let task = Task<Void, Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try engine.separateToWAV(
                inputAudioURL: inputURL,
                outputWavURL: outputURL,
                maskModel: ConstantGainMaskModel(stem0Gain: 1.0, otherStemsGain: 0.0)
            )
        }

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(!FileManager.default.fileExists(atPath: outputURL.path))
        let leftoverTemps = (try? FileManager.default.contentsOfDirectory(atPath: tmp.path))?
            .filter { $0.contains(".tmp-") } ?? []
        #expect(leftoverTemps.isEmpty)
    }

    // MARK: - B-13: Vocal Stem Fingerprint Validation & Atomic Audio Extraction

    @Test("B-13: Vocal stem source markers invalidate stale stems on track/video/input changes")
    func vocalStemSourceFingerprintValidation() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-stem-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let inputWav = tmp.appending(path: "audio.wav")
        let vocalDir = tmp.appending(path: "vocal_isolated", directoryHint: .isDirectory)
        let stemWav = vocalDir.appending(path: "SubRoformer.wav")
        let samples = [Float](repeating: 0.2, count: 1_600)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: samples, right: samples, sampleRate: 16_000, to: inputWav)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: samples, right: samples, sampleRate: 48_000, to: stemWav)

        let fpTrack0 = AudioTrackExtractor.vocalStemSourceFingerprint(
            inputWavURL: inputWav,
            videoPath: "/media/ep01.mkv",
            track: 0
        )
        // Missing marker must reject reuse.
        #expect(!AudioTrackExtractor.matchesVocalStemSource(stemWav, expectedFingerprint: fpTrack0))

        try AudioTrackExtractor.writeVocalStemSourceMarker(for: stemWav, fingerprint: fpTrack0)
        try AudioTrackExtractor.writeVocalIsolatedDirectoryMarker(in: vocalDir, fingerprint: fpTrack0)
        #expect(AudioTrackExtractor.matchesVocalStemSource(stemWav, expectedFingerprint: fpTrack0))
        #expect(AudioTrackExtractor.matchesVocalIsolatedDirectory(vocalDir, expectedFingerprint: fpTrack0))

        // Different track or relinked video must reject reuse.
        let fpTrack1 = AudioTrackExtractor.vocalStemSourceFingerprint(
            inputWavURL: inputWav,
            videoPath: "/media/ep01.mkv",
            track: 1
        )
        let fpRelinked = AudioTrackExtractor.vocalStemSourceFingerprint(
            inputWavURL: inputWav,
            videoPath: "/media/ep01_remux.mkv",
            track: 0
        )
        #expect(!AudioTrackExtractor.matchesVocalStemSource(stemWav, expectedFingerprint: fpTrack1))
        #expect(!AudioTrackExtractor.matchesVocalStemSource(stemWav, expectedFingerprint: fpRelinked))

        // Replacing input audio.wav with different length invalidates fingerprint.
        let longer = [Float](repeating: 0.2, count: 3_200)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: longer, right: longer, sampleRate: 16_000, to: inputWav)
        let fpReplaced = AudioTrackExtractor.vocalStemSourceFingerprint(
            inputWavURL: inputWav,
            videoPath: "/media/ep01.mkv",
            track: 0
        )
        #expect(fpReplaced != fpTrack0)
        #expect(!AudioTrackExtractor.matchesVocalStemSource(stemWav, expectedFingerprint: fpReplaced))

        AudioTrackExtractor.invalidateVocalIsolatedDirectory(vocalDir)
        #expect(!FileManager.default.fileExists(atPath: vocalDir.path))
    }

    @Test("B-13: Failed FFmpeg extraction cleans up temp WAV and never leaves a truncated audio.wav")
    func failedAudioExtractionCleansUpPartialTempFile() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-extract-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fakeVideo = tmp.appending(path: "ep01.mkv")
        try Data([0x00, 0x01]).write(to: fakeVideo)

        // Fake ffmpeg that writes a truncated WAV header + payload to the output path and exits 1 (simulating mid-write abort).
        let fakeFFmpeg = tmp.appending(path: "fake-ffmpeg.sh")
        let script = """
        #!/bin/sh
        out=""
        for arg in "$@"; do out="$arg"; done
        printf 'RIFF\\044\\000\\000\\000WAVEfmt \\020\\000\\000\\000\\001\\000\\001\\000\\200\\076\\000\\000\\000\\175\\000\\000\\002\\000\\020\\000data\\004\\000\\000\\000\\000\\000\\000\\000' > "$out"
        exit 1
        """
        try script.write(to: fakeFFmpeg, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeFFmpeg.path)

        let destWav = tmp.appending(path: "stage15/audio.wav")
        #expect(throws: AudioTrackExtractionError.self) {
            _ = try AudioTrackExtractor.extractWav(
                ffmpegPath: fakeFFmpeg.path,
                videoPath: fakeVideo.path,
                audioTrackIndex: 0,
                outputWavURL: destWav
            )
        }
        #expect(!FileManager.default.fileExists(atPath: destWav.path))
        let stage15Contents = (try? FileManager.default.contentsOfDirectory(atPath: destWav.deletingLastPathComponent().path)) ?? []
        #expect(stage15Contents.isEmpty)
    }

    // MARK: - B-36: Duration-Scaled Vocal Separation / Auto-Time Timeout

    @Test("B-36: Auto-Time deadline scales proportionally to audio duration while keeping floor")
    func autoTimeTimeoutScalesWithDuration() throws {
        #expect(AudioTrackExtractor.autoTimeTimeoutSeconds(audioDurationSeconds: 30, isolatesVocals: true) == 600)
        #expect(AudioTrackExtractor.autoTimeTimeoutSeconds(audioDurationSeconds: 30, isolatesVocals: false) == 180)
        #expect(AudioTrackExtractor.autoTimeTimeoutSeconds(audioDurationSeconds: 1_440, isolatesVocals: true) == 1_260)
        #expect(AudioTrackExtractor.autoTimeTimeoutSeconds(audioDurationSeconds: 7_200, isolatesVocals: true) == 5_580)
        #expect(AudioTrackExtractor.autoTimeTimeoutSeconds(audioDurationSeconds: .nan, isolatesVocals: true) == 600)
        #expect(AudioTrackExtractor.autoTimeTimeoutSeconds(audioDurationSeconds: -50, isolatesVocals: false) == 180)

        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-dur-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let wav = tmp.appending(path: "clip.wav")
        let frames = 48_000 * 2 // 2.0 seconds
        let zeros = [Float](repeating: 0, count: frames)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: zeros, right: zeros, sampleRate: 48_000, to: wav)
        let measured = try #require(AudioTrackExtractor.waveDurationSeconds(at: wav))
        #expect(abs(measured - 2.0) < 0.01)
    }

    // MARK: - B-15 (Kit): Stage 3.5 Failure Offers Clean Resume

    @Test("B-15: CapturePipelineStepperModel sets nextResumeStage on Stage 3.5 failure")
    func stepperOffersResumeOnStage35Failure() {
        let states: [PipelineStage: StageCacheState] = [
            .stage1CueDetection: .cached,
            .stage15AudioSTT: .cached,
            .stage2VisionOCR: .cached,
            .stage25Enrichment: .cached,
            .stage35TranslationQA: .pending,
        ]
        let model = CapturePipelineStepperModel.build(
            stageStates: states,
            failedStage: .stage35TranslationQA,
            stage3Completed: true
        )

        #expect(model.steps[5].state == .failed)
        #expect(model.nextResumeStage == .stage35TranslationQA)
        #expect(model.canResume == true)
        #expect(model.resumeActionTitle == "Resume from Stage 3.5")
    }

    // MARK: - B-27: Heavy Cache Purge Reclaims vocal_isolated & shootout

    @Test("B-27: purgeHeavyCache reclaims stage15/vocal_isolated and shootout run folders while preserving JSON")
    func purgeHeavyCacheReclaimsVocalIsolatedAndShootout() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-purge-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let cache = StageCacheManager(rootDirectory: root)
        let jobUID = UUID()

        // Preserve lightweight structured cache.
        try cache.saveStage1Cues(
            [CachedStage1Cue(index: 1, startMs: 1_000, endMs: 2_500, rawText: "Line 1", cropFilename: "cue_0001.png")],
            fingerprint: "fp-stage1",
            jobUID: jobUID
        )

        // Populate heavy targets including vocal_isolated and shootout runs.
        let audioURL = cache.stage15AudioURL(for: jobUID, prepareForWrite: true)
        try FileManager.default.createDirectory(
            at: audioURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 1, count: 4_096).write(to: audioURL)

        let vocalDir = cache.stage15VocalIsolatedDirectory(for: jobUID, create: true)
        let vocalStem = vocalDir.appending(path: "SubRoformer.wav")
        try Data(repeating: 2, count: 16_384).write(to: vocalStem)
        try Data("marker".utf8).write(to: vocalDir.appending(path: "SubRoformer.wav.source"))

        let layout = ProjectStorageLayout(baseURL: root)
        let shootoutRun = try layout.shootoutCacheDirectory(for: jobUID, create: true)
            .appending(path: "vocal_\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: shootoutRun, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 32_768).write(to: shootoutRun.appending(path: "raw_window_48k.wav"))
        try Data(repeating: 4, count: 32_768).write(to: shootoutRun.appending(path: "SubRoformer.wav"))

        let freed = cache.purgeHeavyCache(for: jobUID)
        #expect(freed >= 4_096 + 16_384 + 32_768 + 32_768)
        #expect(!FileManager.default.fileExists(atPath: audioURL.path))
        #expect(!FileManager.default.fileExists(atPath: vocalDir.path))
        #expect(!FileManager.default.fileExists(atPath: shootoutRun.deletingLastPathComponent().path))
        #expect(cache.loadStage1Cues(jobUID: jobUID)?.count == 1)

        // Also verify purgeAllHeavyCaches reclaims shootout-only jobs without creating stage15 dirs.
        let shootoutOnlyJob = UUID()
        let secondShootout = try layout.shootoutCacheDirectory(for: shootoutOnlyJob, create: true)
            .appending(path: "vocal_\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: secondShootout, withIntermediateDirectories: true)
        try Data(repeating: 5, count: 8_192).write(to: secondShootout.appending(path: "SubRoformer.wav"))
        let allFreed = cache.purgeAllHeavyCaches()
        #expect(allFreed >= 8_192)
        #expect(!FileManager.default.fileExists(atPath: secondShootout.deletingLastPathComponent().path))
    }
}

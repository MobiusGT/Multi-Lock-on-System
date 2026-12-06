import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-019 AudioTrackExtractor & Stage 1.5 STT")
struct Stage15STTTests {
    private func repoWorkerDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "worker", directoryHint: .isDirectory)
    }

    @Test("AudioTrackExtractor builds exact -map 0:a:<idx> 16 kHz mono WAV arguments and Japanese-first model defaults")
    func argumentsAndModelDefaults() {
        let args = AudioTrackExtractor.extractWavArguments(
            videoPath: "/tmp/episode01.mkv",
            audioTrackIndex: 1,
            outputWavPath: "/tmp/jobs/123/stage15/audio.wav"
        )
        #expect(args.contains("-map"))
        #expect(args.contains("0:a:1"))
        #expect(args.contains("-ac"))
        #expect(args.contains("1"))
        #expect(args.contains("-ar"))
        #expect(args.contains("16000"))
        #expect(args.contains("pcm_s16le"))
        #expect(args.last == "/tmp/jobs/123/stage15/audio.wav")

        // Japanese defaults to kotoba-tech/kotoba-whisper-v2.2; non-Japanese falls back to whisper-large-v3-turbo
        #expect(AudioTrackExtractor.recommendedMLXWhisperModel(for: "jpn") == "kotoba-tech/kotoba-whisper-v2.2")
        #expect(AudioTrackExtractor.recommendedMLXWhisperModel(for: "ja") == "kotoba-tech/kotoba-whisper-v2.2")
        #expect(AudioTrackExtractor.recommendedMLXWhisperModel(for: "eng") == "mlx-community/whisper-large-v3-turbo")
        #expect(AudioTrackExtractor.recommendedMLXWhisperModel(for: "kor") == "mlx-community/whisper-large-v3-turbo")
        #expect(AudioTrackExtractor.whisperLanguageCode(for: "jpn") == "ja")
        #expect(AudioTrackExtractor.whisperLanguageCode(for: "zho") == "zh")
    }

    @Test("Live ffmpeg extracts selected audio track 1 into valid 16 kHz mono WAV and persists stage15/stt.json")
    func liveExtractAudioTrackAndStage15Cache() async throws {
        guard let ffmpegPath = DependencyResolver.resolve(tool: .ffmpeg).executablePath else {
            return
        }

        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-s019-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        // Build a real 2-track MKV (track 0: 440 Hz eng, track 1: 660 Hz jpn)
        let mkvURL = tmpRoot.appending(path: "multi_audio.mkv")
        let gen = Process()
        gen.executableURL = URL(fileURLWithPath: ffmpegPath)
        gen.arguments = [
            "-nostdin", "-y", "-v", "error",
            "-f", "lavfi", "-i", "color=c=black:s=320x180:r=24:d=2",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
            "-f", "lavfi", "-i", "sine=frequency=660:duration=2",
            "-map", "0:v:0", "-map", "1:a:0", "-map", "2:a:0",
            "-c:v", "mpeg4", "-c:a", "aac",
            "-metadata:s:a:0", "language=eng",
            "-metadata:s:a:1", "language=jpn",
            mkvURL.path,
        ]
        gen.standardInput = FileHandle.nullDevice
        gen.standardOutput = FileHandle.nullDevice
        gen.standardError = FileHandle.nullDevice
        try gen.run()
        gen.waitUntilExit()
        #expect(gen.terminationStatus == 0)

        let cache = StageCacheManager(rootDirectory: tmpRoot)
        let jobUID = UUID()
        let wavURL = cache.stage15AudioURL(for: jobUID)

        let extractedURL = try AudioTrackExtractor.extractWav(
            ffmpegPath: ffmpegPath,
            videoPath: mkvURL.path,
            audioTrackIndex: 1,
            outputWavURL: wavURL
        )
        #expect(extractedURL == wavURL)
        #expect(AudioTrackExtractor.isValidWaveFile(at: wavURL))

        // Verify exact WAV properties via ffprobe if present (1 channel, 16000 Hz, pcm_s16le)
        if let ffprobePath = DependencyResolver.resolve(tool: .ffprobe).executablePath {
            let probe = Process()
            probe.executableURL = URL(fileURLWithPath: ffprobePath)
            probe.arguments = [
                "-v", "error", "-select_streams", "a:0",
                "-show_entries", "stream=codec_name,sample_rate,channels",
                "-of", "csv=p=0",
                wavURL.path,
            ]
            let pipe = Pipe()
            probe.standardOutput = pipe
            probe.standardError = FileHandle.nullDevice
            try probe.run()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            probe.waitUntilExit()
            #expect(out.contains("pcm_s16le"))
            #expect(out.contains("16000"))
            #expect(out.contains(",1"))
        }

        // Round-trip through Python stage15_stt worker and persist via StageCacheManager
        let workerDir = repoWorkerDirectory()
        let venvPython = workerDir.appending(path: ".venv/bin/python")
        let launch: WorkerLaunchConfiguration = FileManager.default.isExecutableFile(atPath: venvPython.path)
            ? .venvPython(workerDirectory: workerDir)
            : WorkerLaunchConfiguration(
                executablePath: "/usr/bin/python3",
                arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
                workingDirectory: workerDir,
                environmentOverrides: ["PYTHONPATH": workerDir.appending(path: "src").path]
            )

        let payload = WorkerStage15STTPayload(
            jobID: jobUID.uuidString,
            audioWavPath: wavURL.path,
            sourceLanguage: "jpn",
            engine: Stage15STTEngine.mlxWhisper.rawValue,
            model: "",
            glossary: [WorkerGlossaryTerm(term: "Veda", reading: "ヴェーダ", category: "System")],
            outputDir: wavURL.deletingLastPathComponent().path,
            mockChunkResponses: [
                #"{"segments":[{"start":0.4,"end":1.8,"text":"ヴェーダとリンクした。","words":[{"word":"ヴェーダ","start":0.4,"end":1.0,"probability":0.97}]}]}"#,
            ]
        )

        let exec = try await WorkerProcessClient.execute(request: .stage15STT(payload), launch: launch)
        let s15 = try #require(exec.terminalEvent.stage15Result)
        #expect(s15.provider == "mlxWhisper")
        #expect(s15.model == "kotoba-tech/kotoba-whisper-v2.2")
        #expect(s15.language == "jpn")
        #expect(s15.memoryReleased)
        #expect(s15.segments.count == 1)
        #expect(s15.segments[0].startMs == 400)
        #expect(s15.segments[0].endMs == 1800)
        #expect(s15.segments[0].words?.first?.word == "ヴェーダ")

        let cached = s15.segments.map {
            CachedSTTSegment(id: UUID(uuidString: $0.id) ?? UUID(), startMs: $0.startMs, endMs: $0.endMs, language: $0.language, text: $0.text, words: $0.words)
        }
        try cache.saveStage15STT(cached, fingerprint: "fp-s15", jobUID: jobUID)
        let reloaded = try #require(cache.loadStage15STT(jobUID: jobUID))
        #expect(reloaded.count == 1)
        #expect(reloaded[0].text == "ヴェーダとリンクした。")
        #expect(reloaded[0].words?.first?.startMs == 400)
    }
}

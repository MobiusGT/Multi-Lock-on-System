import Foundation
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d Auto-Time Syllables

/// A line whose syllables the aligner looks for, in Sub Review or on the Karaoke page.
struct SyllableRequest: Sendable {
    enum Target: Hashable, Sendable {
        case cue(UUID)
        case line(Int)
    }

    let target: Target
    let text: String
    let syllables: [String]
    let startMs: Int
    let endMs: Int
}

/// When each syllable of a line is sung, from the start of the line.
struct SyllableTiming: Equatable, Sendable {
    let leadCs: Int
    let durations: [Int]
}

/// The sound that the aligner reads: the WAV of Stage 1.5, or a short WAV of the line that goes away again.
nonisolated struct SyllableSound: Sendable {
    let url: URL
    /// Where the file starts in the episode.
    let offsetMs: Int
    let isTemporary: Bool

    @concurrent
    static func make(for request: SyllableRequest, from source: AudioPCMSource) async throws -> SyllableSound {
        if source.prefersCachedWAV, let wav = source.cachedWavURL { return SyllableSound(url: wav, offsetMs: 0, isTemporary: false) }
        guard let video = source.videoURL, FileManager.default.fileExists(atPath: video.path) else {
            throw KaraokeSyllableAlignmentError.unusable("The video of this episode is not available. Relink it in Capture & Queue.")
        }
        guard let ffmpeg = source.ffmpegPath, !ffmpeg.isEmpty else {
            throw KaraokeSyllableAlignmentError.unusable("Install FFmpeg in Settings > Dependencies to read the sound of the video.")
        }
        let data = await BackgroundIO.run {
            AudioClipPlayerService.extractSnippetWithFFmpeg(
                ffmpegPath: ffmpeg, videoPath: video.path, audioTrackIndex: source.audioTrackIndex, startMs: request.startMs, endMs: request.endMs
            )
        }
        try Task.checkCancellation()
        guard let data else { throw KaraokeSyllableAlignmentError.unusable("The sound of this line could not be read.") }
        let url = FileManager.default.temporaryDirectory.appending(path: "mls-syllables-\(UUID().uuidString).wav")
        try data.write(to: url, options: .atomic)
        return SyllableSound(url: url, offsetMs: request.startMs, isTemporary: true)
    }

    func remove() { if isTemporary { try? FileManager.default.removeItem(at: url) } }
}

extension AppModel {
    /// The sound of an episode: the WAV of Stage 1.5 when it matches the current source video & track, or its video.
    func episodeSound(of jobUID: UUID) async -> AudioPCMSource {
        let job = fetchJob(uid: jobUID)
        let wav = stageCache.stage15AudioURL(for: jobUID, prepareForWrite: false)
        let sourcePath = job?.sourcePath ?? ""
        let trackIndex = job?.selectedAudioTrackIndex ?? 0
        let isValid = await BackgroundIO.run {
            if sourcePath.isEmpty {
                return AudioTrackExtractor.isValidWaveFile(at: wav)
            }
            return AudioTrackExtractor.matchesSource(wav, videoPath: sourcePath, track: trackIndex)
        }
        return AudioPCMSource(
            cachedWavURL: isValid ? wav : nil,
            videoURL: sourcePath.isEmpty ? nil : URL(fileURLWithPath: sourcePath),
            audioTrackIndex: trackIndex,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath
        )
    }

    /// Checks whether the selected Karaoke Pipeline models and worker audio runtime are installed on disk.
    func karaokePipelineReadiness(requiresFFmpeg: Bool = true) -> KaraokePipelineReadiness {
        karaokePipeline.readiness(
            statuses: modelCache.statuses,
            downloadingModelID: modelCache.downloadingModelID,
            hasWorkerVenv: workerSync.hasVirtualEnvironment,
            installedExtras: workerSync.installedExtras,
            hasFFmpeg: requiresFFmpeg ? (dependencies.probes[.ffmpeg]?.isInstalled == true) : true
        )
    }

    /// Finds when each syllable of the lines is sung and adds the karaoke tags, all in one `⌘Z` step. The model runs on this Mac.
    /// Lines with locked timing stay as they are.
    func autoTimeSyllables(of lines: Set<UUID>, launchOverride: WorkerLaunchConfiguration? = nil, undoManager: UndoManager? = nil) {
        guard subReviewTools.activity == nil, flushPendingCueEdits() else { return }
        let cues = lines.compactMap { fetchCue(uid: $0) }.sorted { $0.startMs < $1.startMs }, pipeline = karaokePipeline
        let open = cues.filter { !$0.cueLocks.isTimingLocked }, locked = cues.count - open.count
        let requests = open.filter { !$0.isNoise && !$0.isDualSpeaker }.compactMap { cue -> SyllableRequest? in
            let syllables = KaraokeSyllabifier.split(cue.editedText, splitsMorae: pipeline.splitsMorae)
            guard !syllables.isEmpty, cue.endMs > cue.startMs else { return nil }
            return SyllableRequest(target: .cue(cue.uid), text: cue.editedText, syllables: syllables, startMs: cue.startMs, endMs: cue.endMs)
        }
        let nothing = open.count - requests.count
        guard let jobUID = cues.first?.jobUID, !requests.isEmpty else {
            lastBatchSkippedLockedCount = locked
            return reportTool(CueToolResult(skippedLocked: locked, leftAlone: nothing).message("timed", nothing: "No line to time"), on: lines)
        }
        let language = fetchJob(uid: jobUID).flatMap { resolvedPreset(for: $0)?.sourceLanguage }
        timeSyllables(requests, language: language, episode: jobUID, launchOverride: launchOverride, reportToKaraokePage: false) { [weak self] in
            // 19k: a look that follows the sound is there with the times, in the same step.
            if let self, newKaraokeLook.style.animation.needsSound { await readKaraokeSound(for: lines) }
            return await self?.episodeSound(of: jobUID)
        } then: { [weak self, weak undoManager] found in
            guard let self else { return }
            let asked = Dictionary(uniqueKeysWithValues: requests.map { ($0.target, $0) })
            let (tag, style) = newKaraokeLook
            let uids = Set(found.keys.compactMap { if case .cue(let uid) = $0 { uid } else { nil } })
            let changed = changeCues(uids, name: "Auto-Time Syllables", respectsTextLock: false, undoManager: undoManager) { cue in
                // Someone may have edited or locked the line since then.
                guard let request = asked[.cue(cue.uid)], let timing = found[.cue(cue.uid)], !cue.cueLocks.isTimingLocked,
                      cue.editedText == request.text, cue.startMs == request.startMs, cue.endMs == request.endMs
                else { return }
                cue.karaoke = CueKaraoke(
                    leadCs: timing.leadCs, syllables: zip(request.syllables, timing.durations).map { .init(text: $0, durationCs: $1) },
                    tagStyle: cue.karaoke?.tagStyle ?? tag, style: cue.karaoke?.style ?? style
                ).following(cue.karaoke?.sound ?? knownKaraokeSound(of: cue))
            }.changed
            lastBatchSkippedLockedCount = locked
            let result = CueToolResult(changed: changed, skippedLocked: locked, leftAlone: open.count - changed)
            reportTool(result.message("timed", nothing: "Nothing timed"), on: lines)
        }
    }

    /// The same for every line of the Karaoke page. Each line then starts and ends with its sound.
    func autoTimeKaraokeLines(launchOverride: WorkerLaunchConfiguration? = nil, undoManager: UndoManager? = nil) {
        guard subReviewTools.activity == nil, let document = karaokeDocument else { return }
        karaokeErrorMessage = nil
        let lines = document.lines.filter { !$0.syllables.isEmpty && $0.endMs > $0.startMs }
        let requests = lines.map { line in
            let words = line.syllables.map { $0.romaji.isEmpty ? $0.text : $0.romaji }
            return SyllableRequest(
                target: .line(line.index), text: line.romaji.isEmpty ? line.japanese : line.romaji, syllables: words, startMs: line.startMs,
                endMs: line.endMs
            )
        }
        guard !requests.isEmpty else { return }
        let jobUID = karaokeJobUID, source = karaokePCMSource
        // 20n-QA2: the voice of this song is enough. Nobody waits for the rest of the episode.
        let song = lines.map(\.startMs).min().flatMap { start in lines.map(\.endMs).max().map { start...max(start, $0) } }
        timeSyllables(requests, language: "ja", episode: jobUID, song: song, launchOverride: launchOverride, reportToKaraokePage: true) { [weak self] in
            if let jobUID { await self?.episodeSound(of: jobUID) } else { source }
        } then: { [weak self, weak undoManager] found in
            guard let self else { return }
            let timed = lines.compactMap { line -> KaraokeLine? in
                guard let timing = found[.line(line.index)], karaokeLine(withIndex: line.index) == line else { return nil }
                var line = line
                line.startMs += timing.leadCs * 10
                line.endMs = max(line.startMs + 10, line.startMs + timing.durations.reduce(0, +) * 10)
                for (place, duration) in timing.durations.enumerated() { line.syllables[place].durationCs = duration }
                line.timingSource = .aligned
                return line
            }
            replaceKaraokeLines(timed, actionName: "Auto-Time Syllables", undoManager: undoManager)
            let left = lines.count - timed.count
            karaokeStatusMessage = CueToolResult(changed: timed.count, leftAlone: left).message("timed", nothing: "Nothing timed")
        }
    }

    /// Asks the worker about one line after the other. A line that it cannot match is left out, and any other failure ends the work
    /// before a line has changed. Never falls back silently to fake uniform timing.
    private func timeSyllables(
        _ requests: [SyllableRequest], language: String?, episode: UUID?, song window: ClosedRange<Int>? = nil,
        launchOverride: WorkerLaunchConfiguration?, reportToKaraokePage: Bool,
        sound: @escaping @MainActor () async -> AudioPCMSource?, then finish: @escaping @MainActor ([SyllableRequest.Target: SyllableTiming]) -> Void
    ) {
        let title = "Syllables Not Timed"
        func reportFailure(_ detail: String) {
            subReviewTools.failure = .init(title: title, detail: detail)
            if reportToKaraokePage { karaokeErrorMessage = detail }
        }
        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
            let readiness = karaokePipelineReadiness(requiresFFmpeg: false)
            if let blocking = readiness.blockingErrorDescription {
                reportFailure(blocking)
                return
            }
        }
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: dependencies.probes[.uv]?.executablePath) else {
            reportFailure(LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription)
            return
        }
        launch.clearEndpointCredentials()
        let worker = launch, box = WorkerProcessBox(), pipeline = karaokePipeline
        let subRoformerModelDir = pipeline.vocalIsolation == .fourStems
            ? modelCache.localModelDirectoryURL(forRepoID: SubRoformerModelBundle.repositoryID)
            : nil
        // The worker makes the folder only when it has a voice to keep.
        let vocals = pipeline.isolatesVocals ? episode.map { stageCache.stage15VocalIsolatedDirectory(for: $0, create: false) } : nil
        subReviewTools.run(.timingSyllables(line: 1, of: requests.count), process: { box.terminateTreeAndClear() }) { [weak self] in
            var found: [SyllableRequest.Target: SyllableTiming] = [:], lastIssue: String?
            do {
                guard let source = await sound() else {
                    throw KaraokeSyllableAlignmentError.unusable("No episode audio or video is attached for syllable alignment.")
                }
                let episodeVocalFingerprint: String? = if pipeline.isolatesVocals, let vocals, source.prefersCachedWAV, let episodeWav = source.cachedWavURL {
                    await BackgroundIO.run {
                        let fingerprint = AudioTrackExtractor.vocalStemSourceFingerprint(
                            inputWavURL: episodeWav,
                            videoPath: source.videoURL?.path,
                            track: source.audioTrackIndex
                        )
                        if FileManager.default.fileExists(atPath: vocals.path),
                           !AudioTrackExtractor.matchesVocalIsolatedDirectory(vocals, expectedFingerprint: fingerprint) {
                            AudioTrackExtractor.invalidateVocalIsolatedDirectory(vocals)
                        }
                        return fingerprint
                    }
                } else {
                    nil
                }
                // 20n-QA2: a song has its own cut of the sound, unless the voice of the episode is there from before.
                let hasEpisodeVoice = vocals.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                let song = if pipeline.isolatesVocals, let window, !hasEpisodeVoice { await KaraokeSongSound.make(of: window, from: source) } else { KaraokeSongSound?.none }
                defer { song?.remove() }
                try Task.checkCancellation()
                // Pre-separate full episode audio once via native Swift Core ML SubRoformer into
                // `Cache/<id>/stage15/vocal_isolated/SubRoformer.wav` so `19o`'s Python worker reuses it directly.
                if song == nil, pipeline.vocalIsolation == .fourStems, let vocals, let episodeVocalFingerprint, source.prefersCachedWAV, let episodeWav = source.cachedWavURL {
                    let cachedSubPath = vocals.appending(path: SubRoformerModelBundle.cachedStemFileName, directoryHint: .notDirectory)
                    let alreadyCached = await BackgroundIO.run {
                        AudioTrackExtractor.matchesVocalStemSource(cachedSubPath, expectedFingerprint: episodeVocalFingerprint)
                    }
                    if !alreadyCached {
                        guard let modelDir = subRoformerModelDir else {
                            throw SubRoformerError.modelNotInstalled(
                                "Download archimickey/SubRoformer in Settings > Dependencies before aligning with SubRoformer."
                            )
                        }
                        self?.subReviewTools.advance(to: .separatingVocals(model: "SubRoformer Core ML"))
                        let durationSeconds = await BackgroundIO.run { AudioTrackExtractor.waveDurationSeconds(at: episodeWav) } ?? 0
                        let timeoutSeconds = AudioTrackExtractor.autoTimeTimeoutSeconds(
                            audioDurationSeconds: durationSeconds,
                            isolatesVocals: true
                        )
                        try await Self.runNativeSubRoformer(
                            inputWAV: episodeWav,
                            outputWAV: cachedSubPath,
                            modelDirectory: modelDir,
                            timeoutSeconds: timeoutSeconds
                        )
                        try Task.checkCancellation()
                        try await BackgroundIO.run {
                            try AudioTrackExtractor.writeVocalStemSourceMarker(for: cachedSubPath, fingerprint: episodeVocalFingerprint)
                            try AudioTrackExtractor.writeVocalIsolatedDirectoryMarker(in: vocals, fingerprint: episodeVocalFingerprint)
                        }
                    }
                }
                var recordedEpisodeVocalMarker = pipeline.vocalIsolation == .fourStems || song != nil
                for (place, request) in requests.enumerated() {
                    try Task.checkCancellation()
                    self?.subReviewTools.advance(to: .timingSyllables(line: place + 1, of: requests.count))
                    do {
                        found[request.target] = try await Self.timing(
                            of: request,
                            language: language,
                            source: source,
                            pipeline: pipeline,
                            vocals: vocals,
                            song: song,
                            subRoformerModelDir: subRoformerModelDir,
                            launch: worker,
                            box: box
                        )
                        if !recordedEpisodeVocalMarker, let vocals, let episodeVocalFingerprint, !Task.isCancelled {
                            recordedEpisodeVocalMarker = true
                            await BackgroundIO.run {
                                if FileManager.default.fileExists(atPath: vocals.path) {
                                    try? AudioTrackExtractor.writeVocalIsolatedDirectoryMarker(
                                        in: vocals,
                                        fingerprint: episodeVocalFingerprint
                                    )
                                }
                            }
                        }
                    } catch KaraokeSyllableAlignmentError.unusable(let reason) {
                        lastIssue = reason
                    }
                }
                try Task.checkCancellation()
                if found.isEmpty, let lastIssue { throw KaraokeSyllableAlignmentError.unusable(lastIssue) }
                finish(found)
            } catch {
                guard !Task.isCancelled else { return }
                let detail = error.localizedDescription
                self?.subReviewTools.failure = .init(title: title, detail: detail)
                if reportToKaraokePage { self?.karaokeErrorMessage = detail }
            }
        }
    }

    /// Runs the forced aligner synchronously inside an existing async Karaoke synthesis task,
    /// returning per-line syllable timings plus any per-line failure warnings.
    func alignSyllablesForSynthesis(
        lines: [KaraokeLine],
        language: String?,
        episode: UUID?,
        source: AudioPCMSource,
        launch: WorkerLaunchConfiguration,
        box: WorkerProcessBox,
        onLineProgress: @escaping @MainActor (Int, Int) -> Void
    ) async throws -> (timings: [Int: SyllableTiming], warnings: [String]) {
        let requests = lines.compactMap { line -> SyllableRequest? in
            guard !line.syllables.isEmpty, line.endMs > line.startMs else { return nil }
            let words = line.syllables.map { $0.romaji.isEmpty ? $0.text : $0.romaji }
            return SyllableRequest(
                target: .line(line.index),
                text: line.romaji.isEmpty ? line.japanese : line.romaji,
                syllables: words,
                startMs: line.startMs,
                endMs: line.endMs
            )
        }
        guard !requests.isEmpty else { return ([:], []) }
        let pipeline = karaokePipeline
        let subRoformerModelDir = pipeline.vocalIsolation == .fourStems
            ? modelCache.localModelDirectoryURL(forRepoID: SubRoformerModelBundle.repositoryID)
            : nil
        let vocals = pipeline.isolatesVocals ? episode.map { stageCache.stage15VocalIsolatedDirectory(for: $0, create: false) } : nil
        let window = lines.map(\.startMs).min().flatMap { start in lines.map(\.endMs).max().map { start...max(start, $0) } }
        let hasEpisodeVoice = vocals.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let song = if pipeline.isolatesVocals, let window, !hasEpisodeVoice { await KaraokeSongSound.make(of: window, from: source) } else { KaraokeSongSound?.none }
        defer { song?.remove() }

        var found: [Int: SyllableTiming] = [:]
        var warnings: [String] = []
        for (place, request) in requests.enumerated() {
            try Task.checkCancellation()
            onLineProgress(place + 1, requests.count)
            do {
                let timing = try await Self.timing(
                    of: request,
                    language: language,
                    source: source,
                    pipeline: pipeline,
                    vocals: vocals,
                    song: song,
                    subRoformerModelDir: subRoformerModelDir,
                    launch: launch,
                    box: box
                )
                if case .line(let idx) = request.target {
                    found[idx] = timing
                }
            } catch KaraokeSyllableAlignmentError.unusable(let reason) {
                if case .line(let idx) = request.target {
                    warnings.append("Line \(idx + 1) could not be forced-aligned (\(reason)) and remains estimated.")
                }
            }
        }
        return (found, warnings)
    }

    @concurrent
    private nonisolated static func runNativeSubRoformer(
        inputWAV: URL,
        outputWAV: URL,
        modelDirectory: URL,
        timeoutSeconds: Int
    ) async throws {
        try Task.checkCancellation()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try Task.checkCancellation()
                let (engine, maskModel, _) = try SubRoformerEngine.load(fromModelDirectory: modelDirectory)
                _ = try engine.separateToWAV(inputAudioURL: inputWAV, outputWavURL: outputWAV, maskModel: maskModel)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeoutSeconds))
                throw KaraokeSyllableAlignmentError.unusable(
                    "Vocal separation timed out after \(timeoutSeconds) seconds."
                )
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private nonisolated static func timing(
        of request: SyllableRequest, language: String?, source: AudioPCMSource, pipeline: KaraokePipelineConfiguration, vocals: URL?,
        song: KaraokeSongSound?, subRoformerModelDir: URL?, launch: WorkerLaunchConfiguration, box: WorkerProcessBox
    ) async throws -> SyllableTiming {
        let sound = if let song { song.sound } else { try await SyllableSound.make(for: request, from: source) }
        defer { sound.remove() }

        var effectiveVocalCacheDir: URL? = song?.vocals ?? (sound.isTemporary ? nil : vocals)
        var tempSubRoformerDir: URL?
        defer {
            if let tempSubRoformerDir {
                try? FileManager.default.removeItem(at: tempSubRoformerDir)
            }
        }

        let soundDurationSeconds = AudioTrackExtractor.waveDurationSeconds(at: sound.url)
            ?? Double(max(0, request.endMs - request.startMs)) / 1000.0
        let timeoutSeconds = AudioTrackExtractor.autoTimeTimeoutSeconds(
            audioDurationSeconds: soundDurationSeconds,
            isolatesVocals: pipeline.isolatesVocals
        )

        if pipeline.vocalIsolation == .fourStems {
            let targetDir: URL
            if let dir = effectiveVocalCacheDir {
                targetDir = dir
            } else {
                let tmp = FileManager.default.temporaryDirectory
                    .appending(path: "mls-subroformer-\(UUID().uuidString)", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                tempSubRoformerDir = tmp
                targetDir = tmp
                effectiveVocalCacheDir = tmp
            }
            let stemURL = targetDir.appending(path: SubRoformerModelBundle.cachedStemFileName, directoryHint: .notDirectory)
            let stemFingerprint = AudioTrackExtractor.vocalStemSourceFingerprint(
                inputWavURL: sound.url,
                videoPath: sound.isTemporary ? nil : source.videoURL?.path,
                track: sound.isTemporary ? nil : source.audioTrackIndex
            )
            if !AudioTrackExtractor.matchesVocalStemSource(stemURL, expectedFingerprint: stemFingerprint) {
                try? FileManager.default.removeItem(at: stemURL)
                try? FileManager.default.removeItem(at: AudioTrackExtractor.vocalStemMarkerURL(for: stemURL))
                guard let modelDir = subRoformerModelDir else {
                    throw SubRoformerError.modelNotInstalled(
                        "Download archimickey/SubRoformer in Settings > Dependencies before aligning with SubRoformer."
                    )
                }
                try await runNativeSubRoformer(
                    inputWAV: sound.url,
                    outputWAV: stemURL,
                    modelDirectory: modelDir,
                    timeoutSeconds: timeoutSeconds
                )
                try Task.checkCancellation()
                try AudioTrackExtractor.writeVocalStemSourceMarker(for: stemURL, fingerprint: stemFingerprint)
                if !sound.isTemporary {
                    try AudioTrackExtractor.writeVocalIsolatedDirectoryMarker(in: targetDir, fingerprint: stemFingerprint)
                }
            }
        }

        var payload = WorkerAlignKaraokeSyllablesPayload(
            audioPath: sound.url.path, startMs: request.startMs - sound.offsetMs, endMs: request.endMs - sound.offsetMs, text: request.text,
            syllables: request.syllables, model: pipeline.aligner(for: request.text, language: language), language: language
        )
        // The voice of one line is not the voice of the episode, so it is not kept (except temp SubRoformer stem cleaned in defer).
        pipeline.apply(to: &payload, vocalCacheDirectory: effectiveVocalCacheDir)
        let result = try await WorkerProcessClient.alignKaraokeSyllables(
            payload,
            launch: launch,
            processBox: box,
            deadline: .now() + .seconds(timeoutSeconds)
        )
        let timing = try result.timing(of: request.syllables.count, startMs: payload.startMs, endMs: payload.endMs)
        return SyllableTiming(leadCs: timing.leadCs, durations: timing.durations)
    }
}

// MARK: - The karaoke of a line without the aligner

extension AppModel {
    /// 19d-3b: the look of a line that had no karaoke before: the last one that was chosen, with the combination of the Karaoke
    /// Pipeline if it has one. A line that was timed already keeps its own.
    var newKaraokeLook: (tag: KaraokeTagStyle, style: KaraokeStyle) {
        var (tag, style) = (subReviewTools.tagStyle, subReviewTools.style)
        let pipeline = karaokePipeline
        if pipeline.defaultEffect == .animation, let preset = subReviewTools.animations.preset(named: pipeline.animationName) {
            style = preset.palette?.color(style) ?? style
            style.animation = preset.animation
            tag = preset.fill ?? tag
        }
        return (tag, style)
    }

    /// Gives every syllable the same time, as a start for lines that nobody aligned.
    @discardableResult
    func spaceSyllablesEvenly(in lines: Set<UUID>, undoManager: UndoManager? = nil) -> CueToolResult {
        let (tag, style) = newKaraokeLook
        return changeKaraoke(of: lines, name: "Space Syllables Evenly", verb: "timed", undoManager: undoManager) { cue in
            guard !cue.isNoise, !cue.isDualSpeaker else { return }
            let even = CueKaraoke(
                evenly: cue.editedText, durationMs: cue.endMs - cue.startMs, tagStyle: cue.karaoke?.tagStyle ?? tag, style: cue.karaoke?.style ?? style
            )
            if let even { cue.karaoke = even.following(cue.karaoke?.sound ?? knownKaraokeSound(of: cue)) }
        }
    }

    @discardableResult
    func removeKaraokeTiming(from lines: Set<UUID>, undoManager: UndoManager? = nil) -> CueToolResult {
        changeKaraoke(of: lines, name: "Remove Karaoke Timing", verb: "cleared", undoManager: undoManager) { $0.karaoke = nil }
    }

    private func changeKaraoke(
        of lines: Set<UUID>, name: String, verb: String, undoManager: UndoManager?, _ change: (SubtitleCue) -> Void
    ) -> CueToolResult {
        guard flushPendingCueEdits() else { return CueToolResult() }
        let open = lines.filter { fetchCue(uid: $0)?.cueLocks.isTimingLocked == false }
        let changed = changeCues(open, name: name, respectsTextLock: false, undoManager: undoManager, change).changed
        let result = CueToolResult(changed: changed, skippedLocked: lines.count - open.count)
        lastBatchSkippedLockedCount = result.skippedLocked
        reportTool(result.message(verb, nothing: "Nothing to change"), on: lines)
        return result
    }

    /// Changes how the karaoke of the lines looks. The next timed lines look the same. Lines with locked text keep their look.
    /// 19d-2: how a line moves stays, unless the style brings an animation of its own.
    func setKaraokeStyle(_ style: KaraokeStyle, of lines: Set<UUID>, undoManager: UndoManager? = nil) {
        subReviewTools.style = style.replacing(subReviewTools.style)
        restyle(lines, name: "Karaoke Style", undoManager) { karaoke, _ in karaoke.style = style.replacing(karaoke.style) }
    }

    func setKaraokeTag(_ tag: KaraokeTagStyle, of lines: Set<UUID>, undoManager: UndoManager? = nil) {
        subReviewTools.tagStyle = tag
        restyle(lines, name: "Karaoke Tag", undoManager) { karaoke, _ in karaoke.tagStyle = tag }
    }

    func restyle(_ lines: Set<UUID>, name: String, _ undoManager: UndoManager?, _ change: (inout CueKaraoke, SubtitleCue) -> Void) {
        let timed = lines.filter { fetchCue(uid: $0)?.karaokeRaw.isEmpty == false }
        guard !timed.isEmpty else { return reportTool("Used for the next timed line", on: lines) }
        let result = changeCues(timed, name: name, undoManager: undoManager) { cue in
            guard var karaoke = cue.karaoke else { return }
            change(&karaoke, cue)
            cue.karaoke = karaoke
        }
        if let message = result.message { reportTool(message, on: lines) }
    }
}

extension CueKaraoke {
    /// 19k: with the sound of its line when its animation follows one.
    func following(_ sound: KaraokeSoundEnvelope?) -> Self {
        var copy = self
        copy.sound = animation.needsSound ? sound : nil
        return copy
    }
}

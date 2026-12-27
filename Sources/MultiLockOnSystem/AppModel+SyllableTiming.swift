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
    var warnings: [String] = []
}

/// Outcome of a per-line forced alignment batch across a karaoke document.
struct SyllableSynthesisOutcome: Sendable {
    var timings: [Int: SyllableTiming] = [:]
    var rejected: [Int: String] = [:]
    var warnings: [String] = []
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
        timeSyllables(requests, language: language, episode: jobUID, launchOverride: launchOverride, enforceReadiness: nil, reportToKaraokePage: false) { [weak self] in
            // 19k: a look that follows the sound is there with the times, in the same step.
            if let self, newKaraokeLook.style.animation.needsSound { await readKaraokeSound(for: lines) }
            return await self?.episodeSound(of: jobUID)
        } then: { [weak self, weak undoManager] found, _, fallbackWarnings in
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
            let suffix = fallbackWarnings.first.map { " (\($0))" } ?? ""
            reportTool(result.message("timed", nothing: "Nothing timed") + suffix, on: lines)
        }
    }

    /// Indices of sung (`moraCount > 0`) syllables sent to the forced aligner, skipping spaces and punctuation.
    nonisolated static func sungSyllableIndices(of line: KaraokeLine) -> [Int] {
        let sung = line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }
        return sung.isEmpty ? Array(line.syllables.indices) : sung
    }

    /// Applies aligned syllable durations to a `KaraokeLine`. Linked lines keep their exact `startMs`/`endMs`
    /// and store leading silence in `leadCs` (with tail silence left at the end); unlinked lines move to the
    /// aligned vocal span just as before.
    nonisolated static func applySyllableTiming(_ timing: SyllableTiming, to line: inout KaraokeLine, preserveBounds: Bool) {
        let sungIndices = sungSyllableIndices(of: line)
        guard timing.durations.count == sungIndices.count else { return }
        for k in line.syllables.indices { line.syllables[k].durationCs = 0 }
        for (offset, syllableIndex) in sungIndices.enumerated() {
            line.syllables[syllableIndex].durationCs = timing.durations[offset]
        }
        if preserveBounds {
            line.leadCs = timing.leadCs > 0 ? timing.leadCs : nil
        } else {
            line.startMs += timing.leadCs * 10
            line.endMs = max(line.startMs + 10, line.startMs + timing.durations.reduce(0, +) * 10)
            line.leadCs = nil
        }
        line.timingSource = .aligned
    }

    nonisolated static func weakAlignmentWarning(line: KaraokeLine, reason: String) -> String {
        let snippet = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = snippet.isEmpty ? "Line \(line.index + 1)" : "Line \(line.index + 1) (“\(snippet)”)"
        return "\(label) was rejected as a weak alignment (\(reason)); kept its line bounds and spaced syllables evenly as Estimated."
    }

    /// Aligns every line on the Karaoke page. Linked lines keep their cue's exact start and end (moving only
    /// syllables inside them via `leadCs` and trailing silence); unlinked lines keep today's placement.
    func autoTimeKaraokeLines(
        launchOverride: WorkerLaunchConfiguration? = nil,
        enforceReadiness: Bool? = nil,
        undoManager: UndoManager? = nil
    ) {
        guard subReviewTools.activity == nil, let document = karaokeDocument else { return }
        karaokeErrorMessage = nil
        let (inputs, cueRows) = linkedKaraokeLyrics()
        var linkedByLineIndex: [Int: KaraokeCueBlock.Row] = [:]
        for line in document.lines {
            if let row = cueRows[line.sourceIndex],
               inputs.indices.contains(line.sourceIndex),
               inputs[line.sourceIndex].text == line.text {
                linkedByLineIndex[line.index] = row
            }
        }
        let lines = document.lines.filter { !$0.syllables.isEmpty && ((linkedByLineIndex[$0.index]?.endMs ?? $0.endMs) > (linkedByLineIndex[$0.index]?.startMs ?? $0.startMs)) }
        let requests = lines.map { line -> SyllableRequest in
            let sungIndices = Self.sungSyllableIndices(of: line)
            let words = sungIndices.map { idx in
                let syl = line.syllables[idx]
                return syl.romaji.isEmpty ? syl.text : syl.romaji
            }
            let startMs = linkedByLineIndex[line.index]?.startMs ?? line.startMs
            let endMs = linkedByLineIndex[line.index]?.endMs ?? line.endMs
            return SyllableRequest(
                target: .line(line.index),
                text: line.romaji.isEmpty ? line.japanese : line.romaji,
                syllables: words,
                startMs: startMs,
                endMs: endMs
            )
        }
        guard !requests.isEmpty else { return }
        let jobUID = karaokeJobUID, source = karaokePCMSource
        // 20n-QA2: the voice of this song is enough. Nobody waits for the rest of the episode.
        let song = requests.map(\.startMs).min().flatMap { start in requests.map(\.endMs).max().map { start...max(start, $0) } }
        timeSyllables(
            requests,
            language: "ja",
            episode: jobUID,
            song: song,
            launchOverride: launchOverride,
            enforceReadiness: enforceReadiness,
            reportToKaraokePage: true
        ) { [weak self] in
            if let jobUID { await self?.episodeSound(of: jobUID) } else { source }
        } then: { [weak self, weak undoManager] found, rejected, runWarnings in
            guard let self else { return }
            var updatedLines: [KaraokeLine] = []
            var alignedCount = 0
            var rejectedCount = 0
            var newWarnings = runWarnings

            for line in lines {
                guard karaokeLine(withIndex: line.index) == line else { continue }
                let linkedRow = linkedByLineIndex[line.index]
                var updated = line
                if let row = linkedRow {
                    updated.startMs = row.startMs
                    updated.endMs = row.endMs
                }
                if let timing = found[.line(line.index)] {
                    Self.applySyllableTiming(timing, to: &updated, preserveBounds: linkedRow != nil)
                    updatedLines.append(updated)
                    alignedCount += 1
                } else if let reason = rejected[.line(line.index)] {
                    updated.leadCs = nil
                    updated.syllables = KaraokeEngine.evenlySpacedSyllables(for: updated)
                    updated.timingSource = .estimated
                    updatedLines.append(updated)
                    rejectedCount += 1
                    newWarnings.append(Self.weakAlignmentWarning(line: updated, reason: reason))
                }
            }
            if !updatedLines.isEmpty {
                replaceKaraokeLines(updatedLines, actionName: "Auto-Time Syllables", undoManager: undoManager)
            }
            if !newWarnings.isEmpty {
                var merged = karaokeWarnings.filter { existing in
                    !existing.contains("was rejected as a weak alignment")
                        && !existing.contains("syllables were aligned on the raw mix instead")
                }
                for w in newWarnings where !merged.contains(w) { merged.append(w) }
                karaokeWarnings = merged
            }
            let left = lines.count - alignedCount
            if rejectedCount > 0 && alignedCount == 0 {
                karaokeStatusMessage = "\(rejectedCount) \(rejectedCount == 1 ? "line" : "lines") kept as Estimated after weak alignment."
            } else if rejectedCount > 0 {
                karaokeStatusMessage = "\(alignedCount) \(alignedCount == 1 ? "line" : "lines") timed · \(rejectedCount) kept as Estimated."
            } else {
                karaokeStatusMessage = CueToolResult(changed: alignedCount, leftAlone: left).message("timed", nothing: "Nothing timed")
            }
        }
    }

    /// Asks the worker about one line after the other. Missing separator/de-reverb models fall back to the
    /// raw mix with a warning; only a missing aligner, worker runtime, or audio blocks alignment. Weak per-line
    /// alignments are reported via `rejected` so callers can keep cue bounds and mark them Estimated.
    private func timeSyllables(
        _ requests: [SyllableRequest], language: String?, episode: UUID?, song window: ClosedRange<Int>? = nil,
        launchOverride: WorkerLaunchConfiguration?, enforceReadiness: Bool?, reportToKaraokePage: Bool,
        sound: @escaping @MainActor () async -> AudioPCMSource?,
        then finish: @escaping @MainActor ([SyllableRequest.Target: SyllableTiming], [SyllableRequest.Target: String], [String]) -> Void
    ) {
        let title = "Syllables Not Timed"
        func reportFailure(_ detail: String) {
            subReviewTools.failure = .init(title: title, detail: detail)
            if reportToKaraokePage { karaokeErrorMessage = detail }
        }
        let shouldCheckReadiness = enforceReadiness ?? (launchOverride == nil)
        var effectivePipeline = karaokePipeline
        var preRunWarnings: [String] = []
        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        if shouldCheckReadiness {
            let readiness = karaokePipelineReadiness(requiresFFmpeg: false)
            if let blocking = readiness.blockingErrorDescription {
                reportFailure(blocking)
                return
            }
            if let warning = readiness.rawMixFallbackWarning {
                preRunWarnings.append(warning)
                effectivePipeline = readiness.effectivePipeline(from: effectivePipeline)
            }
        }
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: dependencies.probes[.uv]?.executablePath) else {
            reportFailure(LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription)
            return
        }
        launch.clearEndpointCredentials()
        let run = activity("Timing Syllables", page: reportToKaraokePage ? .karaoke : .sttCompare, jobUID: episode) { [weak self] in
            self?.subReviewTools.stop()
        }
        let worker = launch, box = run.workerBox(), pipeline = effectivePipeline
        let initialWarnings = preRunWarnings
        let subRoformerModelDir = pipeline.vocalIsolation == .fourStems
            ? modelCache.localModelDirectoryURL(forRepoID: SubRoformerModelBundle.repositoryID)
            : nil
        // The worker makes the folder only when it has a voice to keep.
        let vocals = pipeline.isolatesVocals ? episode.map { stageCache.stage15VocalIsolatedDirectory(for: $0, create: false) } : nil
        subReviewTools.run(.timingSyllables(line: 1, of: requests.count), process: { run.finish(); box.terminateTreeAndClear() }) { [weak self] in
            defer { run.finish() }
            var found: [SyllableRequest.Target: SyllableTiming] = [:]
            var rejected: [SyllableRequest.Target: String] = [:]
            var collectedWarnings = initialWarnings
            var lastFatalIssue: String?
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
                        run.report("Separating vocals with SubRoformer Core ML…")
                        let durationSeconds = await BackgroundIO.run { AudioTrackExtractor.waveDurationSeconds(at: episodeWav) } ?? 0
                        let timeoutSeconds = AudioTrackExtractor.autoTimeTimeoutSeconds(
                            audioDurationSeconds: durationSeconds,
                            isolatesVocals: true
                        )
                        try await Self.runNativeSubRoformer(
                            inputWAV: episodeWav,
                            outputWAV: cachedSubPath,
                            modelDirectory: modelDir,
                            timeoutSeconds: timeoutSeconds,
                            activity: run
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
                    run.report("Line \(place + 1) of \(requests.count)", fraction: Double(place) / Double(requests.count))
                    do {
                        let timing = try await Self.timing(
                            of: request,
                            language: language,
                            source: source,
                            pipeline: pipeline,
                            vocals: vocals,
                            song: song,
                            subRoformerModelDir: subRoformerModelDir,
                            launch: worker,
                            box: box,
                            activity: run
                        )
                        found[request.target] = timing
                        for warning in timing.warnings where !collectedWarnings.contains(warning) {
                            collectedWarnings.append(warning)
                        }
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
                    } catch KaraokeSyllableAlignmentError.weakAlignment(let reason) {
                        rejected[request.target] = reason
                    } catch KaraokeSyllableAlignmentError.unusable(let reason) {
                        if reportToKaraokePage,
                           !reason.contains("Relink it in Capture & Queue"),
                           !reason.contains("Install FFmpeg"),
                           !reason.contains("could not be read") {
                            rejected[request.target] = reason
                        } else {
                            lastFatalIssue = reason
                        }
                    }
                }
                try Task.checkCancellation()
                if found.isEmpty, rejected.isEmpty, let lastFatalIssue {
                    throw KaraokeSyllableAlignmentError.unusable(lastFatalIssue)
                }
                if !reportToKaraokePage, found.isEmpty, let firstRejected = rejected.values.first {
                    throw KaraokeSyllableAlignmentError.weakAlignment(firstRejected)
                }
                finish(found, rejected, collectedWarnings)
            } catch {
                guard !Task.isCancelled else { return }
                run.fail(error)
                let detail = error.localizedDescription
                self?.subReviewTools.failure = .init(title: title, detail: detail)
                if reportToKaraokePage { self?.karaokeErrorMessage = detail }
            }
        }
    }

    /// Runs the forced aligner synchronously inside an existing async Karaoke synthesis task,
    /// returning per-line syllable timings, weak-alignment rejections, and worker warnings.
    func alignSyllablesForSynthesis(
        lines: [KaraokeLine],
        language: String?,
        episode: UUID?,
        source: AudioPCMSource,
        pipeline: KaraokePipelineConfiguration,
        launch: WorkerLaunchConfiguration,
        box: WorkerProcessBox,
        activity: ActivityCenter.Run? = nil,
        onLineProgress: @escaping @MainActor (Int, Int) -> Void
    ) async throws -> SyllableSynthesisOutcome {
        let requests = lines.compactMap { line -> SyllableRequest? in
            guard !line.syllables.isEmpty, line.endMs > line.startMs else { return nil }
            let sungIndices = Self.sungSyllableIndices(of: line)
            let words = sungIndices.map { idx in
                let syl = line.syllables[idx]
                return syl.romaji.isEmpty ? syl.text : syl.romaji
            }
            return SyllableRequest(
                target: .line(line.index),
                text: line.romaji.isEmpty ? line.japanese : line.romaji,
                syllables: words,
                startMs: line.startMs,
                endMs: line.endMs
            )
        }
        guard !requests.isEmpty else { return SyllableSynthesisOutcome() }
        let subRoformerModelDir = pipeline.vocalIsolation == .fourStems
            ? modelCache.localModelDirectoryURL(forRepoID: SubRoformerModelBundle.repositoryID)
            : nil
        let vocals = pipeline.isolatesVocals ? episode.map { stageCache.stage15VocalIsolatedDirectory(for: $0, create: false) } : nil
        let window = lines.map(\.startMs).min().flatMap { start in lines.map(\.endMs).max().map { start...max(start, $0) } }
        let hasEpisodeVoice = vocals.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let song = if pipeline.isolatesVocals, let window, !hasEpisodeVoice { await KaraokeSongSound.make(of: window, from: source) } else { KaraokeSongSound?.none }
        defer { song?.remove() }

        var outcome = SyllableSynthesisOutcome()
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
                    box: box,
                    activity: activity
                )
                if case .line(let idx) = request.target {
                    outcome.timings[idx] = timing
                }
                for warning in timing.warnings where !outcome.warnings.contains(warning) {
                    outcome.warnings.append(warning)
                }
            } catch KaraokeSyllableAlignmentError.weakAlignment(let reason) {
                if case .line(let idx) = request.target {
                    outcome.rejected[idx] = reason
                }
            } catch KaraokeSyllableAlignmentError.unusable(let reason) {
                if case .line(let idx) = request.target {
                    outcome.rejected[idx] = reason
                }
            }
        }
        return outcome
    }

    @concurrent
    private nonisolated static func runNativeSubRoformer(
        inputWAV: URL,
        outputWAV: URL,
        modelDirectory: URL,
        timeoutSeconds: Int,
        activity: ActivityCenter.Run?
    ) async throws {
        try Task.checkCancellation()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try Task.checkCancellation()
                let (engine, maskModel, _) = try SubRoformerEngine.load(fromModelDirectory: modelDirectory)
                _ = try engine.separateToWAV(inputAudioURL: inputWAV, outputWavURL: outputWAV, maskModel: maskModel) { fraction, _, _ in
                    Task { @MainActor in
                        activity?.report("Separating vocals with SubRoformer Core ML (\(Int(fraction * 100))%)…")
                    }
                }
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
        song: KaraokeSongSound?, subRoformerModelDir: URL?, launch: WorkerLaunchConfiguration, box: WorkerProcessBox,
        activity: ActivityCenter.Run?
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
                    timeoutSeconds: timeoutSeconds,
                    activity: activity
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
        ) { event in
            guard event.kind == .progress, let message = event.message else { return }
            Task { @MainActor in activity?.report(message) }
        }
        let timing = try result.timing(of: request.syllables.count, startMs: payload.startMs, endMs: payload.endMs)
        if let weakReason = KaraokeAlignmentQualityPolicy.rejectionReason(for: result, durations: timing.durations) {
            throw KaraokeSyllableAlignmentError.weakAlignment(weakReason)
        }
        return SyllableTiming(leadCs: timing.leadCs, durations: timing.durations, warnings: result.warnings ?? [])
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

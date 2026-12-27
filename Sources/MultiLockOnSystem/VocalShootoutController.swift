import AVFoundation
import Foundation
import MultiLockOnSystemKit
import Observation

// MARK: - 19p 30-Second Vocal Separation Shootout Request & Observable Controller

struct VocalShootoutRequest: Identifiable, Sendable {
    let id = UUID()
    let jobUID: UUID?
    let audioURL: URL?
    let title: String
    let defaultStartMs: Int

    init(jobUID: UUID?, audioURL: URL? = nil, title: String, defaultStartMs: Int = 0) {
        self.jobUID = jobUID
        self.audioURL = audioURL
        self.title = title
        self.defaultStartMs = max(0, defaultStartMs)
    }
}

/// Focused `@Observable` controller managing the 30-second Vocal Separation Shootout run
/// (native Core ML `SubRoformer` + Python worker MLX models) and instant A/B audio audition.
@MainActor
@Observable
final class VocalShootoutController: NSObject, AVAudioPlayerDelegate, AudioTransport {
    enum AuditionSource: Hashable {
        case raw
        case entry(String)
    }

    var startSeconds: Double = 0
    var durationSeconds: Double = 30
    var applyDereverb: Bool = false
    var selectedModels: Set<KaraokeVocalIsolationModel> = [.kimVocal2, .fourStems]

    private(set) var isRunning: Bool = false
    private(set) var progressFraction: Double = 0
    private(set) var progressMessage: String = ""
    private(set) var errorMessage: String? = nil
    private(set) var report: VocalShootoutReport? = nil

    // Instant A/B audio audition state
    private(set) var activeAudition: AuditionSource = .raw
    private(set) var isPlaying: Bool = false
    private(set) var playbackTime: Double = 0
    private(set) var playbackDuration: Double = 0

    @ObservationIgnored weak var audioOwnership: PlaybackAudioOwnership?
    @ObservationIgnored var audioOutputEnabled: Bool = !Store.isOverridden
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var processBox = WorkerProcessBox()
    @ObservationIgnored private(set) var activeRunToken: UInt64 = 0
    @ObservationIgnored private(set) var activeRunDirectoryURL: URL?

    var orderedSelectedCandidates: [VocalShootoutCandidate] {
        let dereverb: KaraokeDereverbModel? = applyDereverb ? .bsRoformer : nil
        return KaraokeVocalIsolationModel.allCases
            .filter { $0 != .rawMix && selectedModels.contains($0) }
            .map { VocalShootoutCandidate(vocalModel: $0, dereverbModel: dereverb) }
    }

    func relinquishAudio() -> Task<Void, Never>? {
        stopAudition()
        return nil
    }

    func toggleModel(_ model: KaraokeVocalIsolationModel) {
        guard model != .rawMix else { return }
        if selectedModels.contains(model) {
            selectedModels.remove(model)
        } else {
            selectedModels.insert(model)
        }
    }

    func cancelRun() {
        activeRunToken &+= 1
        runTask?.cancel()
        runTask = nil
        processBox.terminateTreeAndClear()
        isRunning = false
    }

    /// Cancels any active shootout run, stops audio audition, and removes the active run's scratch folder.
    func cleanupRunArtifacts() {
        cancelRun()
        stopAudition()
        report = nil
        if let dir = activeRunDirectoryURL {
            activeRunDirectoryURL = nil
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Removes older `vocal_*` shootout run folders inside `shootoutRoot` (keeping `keepingURL` if provided).
    nonisolated static func pruneOldShootoutRunFolders(in shootoutRoot: URL, keeping keepingURL: URL? = nil) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: shootoutRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let keepPath = keepingURL?.standardizedFileURL.path
        for entry in entries {
            guard entry.lastPathComponent.hasPrefix("vocal_") else { continue }
            if let keepPath, entry.standardizedFileURL.path == keepPath { continue }
            guard (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { continue }
            try? fm.removeItem(at: entry)
        }
    }

    func startShootout(request: VocalShootoutRequest, appModel: AppModel) {
        cancelRun()
        stopAudition()
        if let previousRunDir = activeRunDirectoryURL {
            activeRunDirectoryURL = nil
            try? FileManager.default.removeItem(at: previousRunDir)
        }

        let candidates = orderedSelectedCandidates
        guard !candidates.isEmpty else {
            errorMessage = "Select at least one vocal separation model to benchmark."
            return
        }

        let startMs = max(0, Int((startSeconds * 1000.0).rounded()))
        let durationMs = max(1_000, min(60_000, Int((durationSeconds * 1000.0).rounded())))

        let jobUID = request.jobUID
        let job = jobUID.flatMap { appModel.fetchJob(uid: $0) }
        let ffmpegPath = appModel.dependencies.probes[.ffmpeg]?.executablePath
        let cachedStage15Wav = jobUID.map { appModel.stageCache.stage15AudioURL(for: $0, prepareForWrite: false) }
        let mediaPath = request.audioURL?.path
            ?? job.map { $0.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines) }
        let trackIndex = job?.selectedAudioTrackIndex ?? 0
        let storageRoot = appModel.presetAssetsRootDirectory
        let subRoformerDir = appModel.modelCache.localModelDirectoryURL(forRepoID: SubRoformerModelBundle.repositoryID)

        let needsWorker = candidates.contains { !$0.isNativeCoreML || $0.dereverbModel != nil }
        var workerLaunch: WorkerLaunchConfiguration?
        if needsWorker {
            appModel.workerSync.syncSourcesOnLaunch()
            workerLaunch = appModel.workerSync.makeLaunchConfiguration(
                uvPath: appModel.dependencies.probes[.uv]?.executablePath
            )
            workerLaunch?.clearEndpointCredentials()
            if workerLaunch == nil {
                errorMessage = "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
                isRunning = false
                return
            }
        }

        let run = appModel.activity("Vocal Separation", page: .karaoke, jobUID: jobUID) { [weak self] in self?.cancelRun() }
        let box = run.workerBox()
        processBox = box
        let resolvedWorkerLaunch = workerLaunch
        let initialMessage = "Preparing \(durationMs / 1000)-second stereo audio clip…"
        launchShootoutTask(initialProgressMessage: initialMessage, activity: run) { onProgress in
            try await Self.executeShootout(
                jobUID: jobUID,
                mediaPath: mediaPath,
                cachedStage15Wav: cachedStage15Wav,
                trackIndex: trackIndex,
                ffmpegPath: ffmpegPath,
                storageRoot: storageRoot,
                startMs: startMs,
                durationMs: durationMs,
                candidates: candidates,
                subRoformerModelDir: subRoformerDir,
                workerLaunch: resolvedWorkerLaunch,
                processBox: box,
                onProgress: onProgress
            )
        }
    }

    /// Launches a shootout task tagged with a fresh monotonic run token so an older cancelled
    /// task can never clobber `isRunning`, progress, report, or error state of a newer run.
    func launchShootoutTask(
        initialProgressMessage: String = "Preparing shootout…",
        activity: ActivityCenter.Run? = nil,
        operation: @escaping @Sendable (@escaping @Sendable (Double, String) -> Void) async throws -> (report: VocalShootoutReport, runRoot: URL?)
    ) {
        cancelRun()
        stopAudition()
        if let previousRunDir = activeRunDirectoryURL {
            activeRunDirectoryURL = nil
            try? FileManager.default.removeItem(at: previousRunDir)
        }

        activeRunToken &+= 1
        let token = activeRunToken

        errorMessage = nil
        report = nil
        isRunning = true
        progressFraction = 0.03
        progressMessage = initialProgressMessage

        runTask = Task { [weak self] in
            defer { activity?.finish() }
            do {
                let outcome = try await operation { [weak self] fraction, message in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeRunToken == token, self.isRunning else { return }
                        activity?.report(message, fraction: fraction)
                        self.progressFraction = fraction
                        self.progressMessage = message
                    }
                }
                guard let self, self.activeRunToken == token, !Task.isCancelled else {
                    if let staleRoot = outcome.runRoot {
                        try? FileManager.default.removeItem(at: staleRoot)
                    }
                    return
                }
                self.activeRunDirectoryURL = outcome.runRoot
                self.report = outcome.report
                self.activeAudition = .raw
                self.playbackTime = 0
                self.playbackDuration = outcome.report.durationSeconds
                self.isRunning = false
                self.runTask = nil
                self.progressFraction = 1.0
                self.progressMessage = "Shootout complete."
            } catch is CancellationError {
                guard let self, self.activeRunToken == token else { return }
                self.isRunning = false
                self.runTask = nil
            } catch {
                guard let self, self.activeRunToken == token, !Task.isCancelled else { return }
                activity?.fail(error)
                self.errorMessage = error.localizedDescription
                self.isRunning = false
                self.runTask = nil
            }
        }
    }

    // MARK: - Instant A/B Audio Audition

    func auditionURL(for source: AuditionSource) -> URL? {
        guard let report else { return nil }
        switch source {
        case .raw:
            return URL(fileURLWithPath: report.rawClipPath)
        case .entry(let id):
            guard let path = report.entries.first(where: { $0.id == id })?.dryClipPath else { return nil }
            return URL(fileURLWithPath: path)
        }
    }

    func selectAudition(_ source: AuditionSource, autoPlay: Bool = true) {
        guard let url = auditionURL(for: source), FileManager.default.fileExists(atPath: url.path) else { return }
        let wasPlaying = isPlaying
        let savedTime = player?.currentTime ?? playbackTime
        activeAudition = source
        loadPlayer(url: url, startTime: savedTime, shouldPlay: autoPlay || wasPlaying)
    }

    func togglePlayback() {
        if isPlaying {
            player?.pause()
            isPlaying = false
            stopPollTimer()
            return
        }
        if let player {
            if player.currentTime >= max(0, player.duration - 0.05) {
                player.currentTime = 0
                playbackTime = 0
            }
            playCurrentPlayer(player)
        } else if let url = auditionURL(for: activeAudition) {
            loadPlayer(url: url, startTime: playbackTime, shouldPlay: true)
        }
    }

    func seek(to seconds: Double) {
        let clamped = min(max(0, seconds), max(0, playbackDuration))
        playbackTime = clamped
        player?.currentTime = clamped
    }

    func stopAudition() {
        stopPollTimer()
        player?.stop()
        player = nil
        isPlaying = false
        playbackTime = 0
    }

    private func loadPlayer(url: URL, startTime: Double, shouldPlay: Bool) {
        stopPollTimer()
        player?.stop()
        player = nil
        do {
            let newPlayer = try AVAudioPlayer(contentsOf: url)
            newPlayer.delegate = self
            newPlayer.prepareToPlay()
            playbackDuration = newPlayer.duration
            let clamped = min(max(0, startTime), max(0, newPlayer.duration - 0.05))
            newPlayer.currentTime = clamped
            playbackTime = clamped
            player = newPlayer
            if shouldPlay {
                playCurrentPlayer(newPlayer)
            } else {
                isPlaying = false
            }
        } catch {
            errorMessage = "Could not play audition clip: \(error.localizedDescription)"
            isPlaying = false
        }
    }

    private func playCurrentPlayer(_ activePlayer: AVAudioPlayer) {
        isPlaying = true
        guard audioOutputEnabled else { return }
        let handoff = audioOwnership?.claim(self)
        Task { @MainActor [weak self] in
            await handoff?.value
            guard let self, self.player === activePlayer, self.isPlaying else { return }
            activePlayer.play()
            self.startPollTimer()
        }
    }

    private func startPollTimer() {
        stopPollTimer()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player else { return }
                self.playbackTime = player.currentTime
                if !player.isPlaying {
                    self.isPlaying = false
                    self.stopPollTimer()
                }
            }
        }
    }

    private func stopPollTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == finishedID else { return }
            self.isPlaying = false
            self.playbackTime = self.playbackDuration
            self.stopPollTimer()
        }
    }

    // MARK: - Off-Main Sequential Shootout Execution

    @concurrent
    private nonisolated static func executeShootout(
        jobUID: UUID?,
        mediaPath: String?,
        cachedStage15Wav: URL?,
        trackIndex: Int,
        ffmpegPath: String?,
        storageRoot: URL,
        startMs: Int,
        durationMs: Int,
        candidates: [VocalShootoutCandidate],
        subRoformerModelDir: URL?,
        workerLaunch: WorkerLaunchConfiguration?,
        processBox: WorkerProcessBox,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> (report: VocalShootoutReport, runRoot: URL?) {
        let layout = ProjectStorageLayout(baseURL: storageRoot)
        let runRoot: URL
        if let jobUID {
            let base = try layout.shootoutCacheDirectory(for: jobUID, create: true)
            runRoot = base.appending(path: "vocal_\(UUID().uuidString)", directoryHint: .isDirectory)
            Self.pruneOldShootoutRunFolders(in: base, keeping: runRoot)
        } else {
            runRoot = FileManager.default.temporaryDirectory
                .appending(path: "mls-vocal-shootout-\(UUID().uuidString)", directoryHint: .isDirectory)
        }
        try FileManager.default.createDirectory(at: runRoot, withIntermediateDirectories: true)
        var succeeded = false
        defer {
            if !succeeded {
                try? FileManager.default.removeItem(at: runRoot)
            }
        }

        // Prepare a stereo 48 kHz clip covering the requested window for fair high-resolution benchmarking.
        let windowRawWav = runRoot.appending(path: "raw_window_48k.wav", directoryHint: .notDirectory)
        let inputSourceWav: URL
        let effectiveStartMs: Int

        if let mediaPath, !mediaPath.isEmpty, FileManager.default.fileExists(atPath: mediaPath),
           let ffmpegPath, FileManager.default.isExecutableFile(atPath: ffmpegPath)
        {
            try extractStereoWindowWAV(
                ffmpegPath: ffmpegPath,
                mediaPath: mediaPath,
                trackIndex: trackIndex,
                startMs: startMs,
                durationMs: durationMs,
                destination: windowRawWav
            )
            inputSourceWav = windowRawWav
            effectiveStartMs = 0
        } else if let cachedStage15Wav, AudioTrackExtractor.isValidWaveFile(at: cachedStage15Wav) {
            let sliced = try SubRoformerWaveIO.readStereoFloat32(
                from: cachedStage15Wav,
                targetSampleRate: 48_000,
                startMs: startMs,
                endMs: startMs + durationMs
            )
            try SubRoformerWaveIO.writeStereoPCM16Atomically(
                left: sliced.left,
                right: sliced.right,
                sampleRate: 48_000,
                to: windowRawWav
            )
            inputSourceWav = windowRawWav
            effectiveStartMs = 0
        } else {
            throw SubRoformerError.invalidWaveFile(
                "No readable episode audio or FFmpeg installation was found for this shootout."
            )
        }

        let rawInfo = try SubRoformerWaveIO.readStereoFloat32(from: inputSourceWav, targetSampleRate: 48_000)
        guard rawInfo.frameCount > 0 else {
            throw SubRoformerError.invalidWaveFile("The selected shootout window is empty. Choose an earlier start timestamp.")
        }

        var entriesByID: [String: VocalShootoutEntryResult] = [:]
        var workerSpecs: [WorkerVocalShootoutModelSpec] = []
        var workerCandidateByID: [String: VocalShootoutCandidate] = [:]

        // 1. Run native Swift Core ML SubRoformer FIRST (isolated from MLX residency).
        if let subCandidate = candidates.first(where: \.isNativeCoreML) {
            try Task.checkCancellation()
            onProgress(0.10, "Running native Core ML SubRoformer on \(Int(rawInfo.durationSeconds.rounded())) s window…")
            let subOutWav = runRoot.appending(path: SubRoformerModelBundle.cachedStemFileName, directoryHint: .notDirectory)

            if let modelDir = subRoformerModelDir {
                do {
                    let (engine, maskModel, _) = try SubRoformerEngine.load(fromModelDirectory: modelDir)
                    let sepResult = try engine.separateToWAV(
                        inputAudioURL: inputSourceWav,
                        outputWavURL: subOutWav,
                        maskModel: maskModel
                    ) { frac, _, _ in
                        onProgress(0.10 + 0.30 * frac, "SubRoformer Core ML: \(Int((frac * 100).rounded()))%…")
                    }

                    if let dereverb = subCandidate.dereverbModel {
                        // Hand pre-separated SubRoformer.wav to the worker for Stage-2 de-reverb + metrics.
                        let spec = WorkerVocalShootoutModelSpec(
                            id: subCandidate.id,
                            label: subCandidate.label,
                            model: subCandidate.repositoryID,
                            dereverbModel: dereverb.rawValue,
                            cachedDryWavPath: sepResult.outputWavURL.path
                        )
                        workerSpecs.append(spec)
                        workerCandidateByID[subCandidate.id] = subCandidate
                    } else {
                        entriesByID[subCandidate.id] = .fromNativeSubRoformer(candidate: subCandidate, result: sepResult)
                    }
                } catch {
                    entriesByID[subCandidate.id] = VocalShootoutEntryResult(
                        id: subCandidate.id,
                        label: subCandidate.label,
                        vocalModel: .fourStems,
                        modelRepoID: subCandidate.repositoryID,
                        dereverbModel: subCandidate.dereverbModel,
                        runtimeBadge: subCandidate.runtimeBadge,
                        isOK: false,
                        dryClipPath: nil,
                        elapsedSeconds: 0,
                        peakRssBytes: SubRoformerEngine.currentPeakRSSBytes(),
                        peakMetalBytes: 0,
                        metrics: nil,
                        usedNativeCoreML: true,
                        memoryReleased: true,
                        error: error.localizedDescription
                    )
                }
            } else {
                entriesByID[subCandidate.id] = VocalShootoutEntryResult(
                    id: subCandidate.id,
                    label: subCandidate.label,
                    vocalModel: .fourStems,
                    modelRepoID: subCandidate.repositoryID,
                    dereverbModel: subCandidate.dereverbModel,
                    runtimeBadge: subCandidate.runtimeBadge,
                    isOK: false,
                    dryClipPath: nil,
                    elapsedSeconds: 0,
                    peakRssBytes: 0,
                    peakMetalBytes: 0,
                    metrics: nil,
                    usedNativeCoreML: true,
                    memoryReleased: true,
                    error: "archimickey/SubRoformer is not downloaded yet. Install it in Settings > Dependencies."
                )
            }
        }

        // 2. Collect MLX separator candidates for sequential Python worker shootout.
        for candidate in candidates where !candidate.isNativeCoreML {
            let spec = WorkerVocalShootoutModelSpec(
                id: candidate.id,
                label: candidate.label,
                model: candidate.repositoryID,
                dereverbModel: candidate.dereverbModel?.rawValue
            )
            workerSpecs.append(spec)
            workerCandidateByID[candidate.id] = candidate
        }

        var rawClipPathForAudition = inputSourceWav.path
        var reportSampleRate = 48_000
        var reportDurationSeconds = rawInfo.durationSeconds

        if !workerSpecs.isEmpty, let launch = workerLaunch {
            try Task.checkCancellation()
            onProgress(0.45, "Running \(workerSpecs.count) MLX separator\(workerSpecs.count == 1 ? "" : "s") sequentially…")
            let payload = WorkerVocalIsolationShootoutPayload(
                audioPath: inputSourceWav.path,
                startMs: effectiveStartMs,
                durationMs: durationMs,
                models: workerSpecs,
                outputDir: runRoot.path,
                vocalCacheDir: runRoot.path
            )
            let workerResult = try await WorkerProcessClient.vocalIsolationShootout(
                payload,
                launch: launch,
                processBox: processBox,
                deadline: .now() + .seconds(900)
            ) { event in
                if event.kind == .progress {
                    let frac = 0.45 + 0.52 * (event.fraction ?? 0.0)
                    onProgress(frac, event.message ?? "Running MLX vocal shootout…")
                }
            }
            rawClipPathForAudition = workerResult.rawClipPath
            reportSampleRate = workerResult.sampleRate
            reportDurationSeconds = workerResult.durationSeconds
            for entry in workerResult.entries {
                entriesByID[entry.id] = VocalShootoutEntryResult(
                    from: entry,
                    candidate: workerCandidateByID[entry.id]
                )
            }
        }

        let orderedEntries = candidates.compactMap { entriesByID[$0.id] }
        let report = VocalShootoutReport(
            rawClipPath: rawClipPathForAudition,
            windowStartMs: startMs,
            windowEndMs: startMs + Int((reportDurationSeconds * 1000.0).rounded()),
            durationSeconds: reportDurationSeconds,
            sampleRate: reportSampleRate,
            entries: orderedEntries
        )
        succeeded = true
        return (report, runRoot)
    }

    private nonisolated static func extractStereoWindowWAV(
        ffmpegPath: String,
        mediaPath: String,
        trackIndex: Int,
        startMs: Int,
        durationMs: Int,
        destination: URL
    ) throws {
        let startSec = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(startMs) / 1000.0)
        let durSec = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(durationMs) / 1000.0)
        let args = [
            "-hide_banner", "-loglevel", "error", "-y",
            "-ss", startSec,
            "-t", durSec,
            "-nostdin", "-protocol_whitelist", "file",
            "-i", mediaPath,
            "-map", "0:a:\(max(0, trackIndex))",
            "-vn", "-sn", "-dn",
            "-ac", "2", "-ar", "48000",
            "-c:a", "pcm_s16le",
            destination.path,
        ]
        let result = try LocalProcessBox().runBlocking(
            executable: ffmpegPath,
            arguments: args,
            timeout: 60
        )
        guard result.status == 0, AudioTrackExtractor.isValidWaveFile(at: destination) else {
            throw SubRoformerError.invalidWaveFile("FFmpeg could not extract the 30-second stereo audio clip.")
        }
    }
}

import AppKit
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import UniformTypeIdentifiers

// MARK: - Display Titles

extension KaraokeCutMode {
    var title: String {
        switch self {
        case .auto: "Auto Detect"
        case .tvSize: "TV Size"
        case .fullSize: "Full Size"
        }
    }
}

extension KaraokeTagStyle {
    var title: String {
        switch self {
        case .k: "\\k Instant"
        case .kf: "\\kf Sweep"
        case .ko: "\\ko Outline"
        }
    }
}

extension KaraokeLayoutMode {
    var title: String {
        switch self {
        case .classicFansub: "Classic Fansub"
        case .verticalLeft: "Vertical Left"
        case .verticalRight: "Vertical Right"
        }
    }
}

extension KaraokeRubyKind {
    var title: String {
        switch self {
        case .ruby: "Ruby"
        case .ateji: "Ateji"
        case .reading: "Reading"
        }
    }
}

extension KaraokeTimingSource {
    var title: String {
        switch self {
        case .provided: "Estimated (Unaligned)"
        case .asrWords: "ASR Words"
        case .asrSegment: "ASR Segment"
        case .estimated: "Estimated (Unaligned)"
        case .aligned: "Aligned"
        case .manual: "Manual"
        }
    }
}

// MARK: - Off-Main Rendering & Export Snapshot

/// Standalone script plus the config it was rendered with (Core Text measured advance ratios applied).
nonisolated struct KaraokeRenderOutput: Sendable {
    let script: String
    let config: KaraokeRenderConfig
}

nonisolated enum KaraokeRenderJob {
    @concurrent
    static func render(_ tracks: [KaraokeSongTrack], songs: [ImportedKaraokeBlock], config: KaraokeRenderConfig) async -> KaraokeRenderOutput? {
        guard !tracks.isEmpty || !songs.isEmpty else { return nil }
        var resolved = config
        resolved.applyMeasuredAdvanceRatios()
        let snapshot = KaraokeMergeSnapshot(tracks: tracks, config: resolved, mediaPath: nil, mediaTitle: config.title)
        if songs.isEmpty {
            let rendered = snapshot.render(videoWidth: config.videoWidth, videoHeight: config.videoHeight)
            return KaraokeRenderOutput(script: KaraokeEngine.script(rendered, title: config.title), config: resolved)
        }
        var options = SubtitleExportOptions(videoWidth: config.videoWidth, videoHeight: config.videoHeight, title: config.title)
        options.importedKaraoke = songs
        if !tracks.isEmpty { options.assStyleMerge = ASSMergeInput(package: await snapshot.package(for: options)) }
        return KaraokeRenderOutput(script: ASSExporter.render([], options: options), config: resolved)
    }
}

/// Karaoke inputs captured on the main actor for the export sheet's `extraASSBundles` merge.
nonisolated struct KaraokeMergeSnapshot: Equatable, Sendable {
    let tracks: [KaraokeSongTrack]
    let config: KaraokeRenderConfig
    let mediaPath: String?
    let mediaTitle: String

    var linkedCueIDs: Set<UUID> = []

    var lineCount: Int { tracks.reduce(0) { $0 + ($1.document?.lines.count ?? 0) } }

    func covers(_ cue: ExportableSubtitleCue) -> Bool {
        if let id = cue.cueID, linkedCueIDs.contains(id) { return true }
        return cue.song.isKaraoke && tracks.contains { track in
            track.document?.lines.contains { $0.startMs < cue.endMs && cue.startMs < $0.endMs } == true
        }
    }

    @concurrent
    func including(in options: SubtitleExportOptions, cues: [ExportableSubtitleCue]) async -> SubtitleExportOptions {
        var result = options
        let bundle = await package(for: options)
        guard !bundle.events.isEmpty else { return result }
        result.extraASSBundles.append(bundle)
        result.commentedKaraokeCueUIDs.formUnion(cues.compactMap { covers($0) ? $0.cueID : nil })
        return result
    }

    func matches(mediaPath other: String) -> Bool {
        guard let mediaPath, !other.isEmpty else { return false }
        return URL(fileURLWithPath: mediaPath).standardizedFileURL == URL(fileURLWithPath: other).standardizedFileURL
    }

    /// 19d-3b: a script with songs has the size of the first one of them.
    @concurrent
    func package(for options: SubtitleExportOptions) async -> ASSNonDialoguePackage {
        let song = options.importedKaraoke.first
        return await package(videoWidth: song?.playResX ?? options.videoWidth, videoHeight: song?.playResY ?? options.videoHeight)
    }

    /// Renders at the export's `PlayRes` so `\pos`, vertical columns and `LayoutResX/Y` match the master script.
    @concurrent
    func package(videoWidth: Int, videoHeight: Int) async -> ASSNonDialoguePackage {
        let rendered = render(videoWidth: videoWidth, videoHeight: videoHeight)
        return ASSNonDialoguePackage(playResX: rendered.playResX, playResY: rendered.playResY,
                                     rawStyleLines: rendered.styleLines, events: rendered.events)
    }

    fileprivate func render(videoWidth: Int, videoHeight: Int) -> KaraokeRender {
        var resolved = tracks
        for i in resolved.indices {
            resolved[i].renderConfig.videoWidth = videoWidth
            resolved[i].renderConfig.videoHeight = videoHeight
            resolved[i].renderConfig.applyMeasuredAdvanceRatios()
        }
        return KaraokeEngine.render(resolved)
    }
}

// MARK: - S-057 Karaoke Workspace (⌘9)

/// S-057 Bilingual Karaoke model operations: media and song span selection, zero-AI `align_karaoke`
/// worker runs, live `PsychoFrame` preview of the standalone script, undoable line and syllable
/// tweaks, and standalone `.ass` export.
extension AppModel {
    // MARK: Media & Song Span

    func karaokeMediaJobs() -> [ExtractionJob] {
        orderedQueueJobs().filter { job in
            job.hasAudioMedia || !karaokeSongs(of: job.uid).isEmpty || job.uid == karaokeJobUID
        }
    }

    /// Opening and Ending chapters offered as one-click song span presets.
    var karaokeSongChapterPresets: [MultiLockOnSystemKit.MediaChapter] {
        karaokeChapters.filter { $0.kind == .opening || $0.kind == .ending }
    }

    /// Lyric lines as the worker numbers them (`KaraokeLine.sourceIndex`), blank lines removed.
    var karaokeLyricSourceLines: [String] {
        Self.karaokeLyricInputs(lyrics: karaokeLyricsText, translations: "").map(\.text)
    }

    /// Reopens the last active karaoke job after relaunch (outside `APP_STORE` runs), then defaults to
    /// the selected job when the page opens with no media chosen.
    func prepareKaraokeWorkspace() {
        guard karaokeJobUID == nil, karaokeVideoURL == nil else {
            synchronizeKaraokeCues()
            ensureKaraokeVideoLoaded()
            return
        }
        guard !Store.isOverridden else {
            selectDefaultKaraokeJob()
            return
        }
        let store = zgmfxStore
        karaokeStateRestoreTask?.cancel()
        karaokeStateRestoreTask = Task { [weak self] in
            let lastUID = await BackgroundIO.run { store.lastActiveKaraokeJobUID() }
            guard let self, !Task.isCancelled, self.karaokeJobUID == nil, self.karaokeVideoURL == nil else { return }
            self.karaokeStateRestoreTask = nil
            if let lastUID, self.fetchJob(uid: lastUID)?.hasAudioMedia == true {
                self.selectKaraokeJob(lastUID)
            } else {
                self.selectDefaultKaraokeJob()
            }
        }
    }

    private func selectDefaultKaraokeJob() {
        if let job = selectedJobUID.flatMap({ fetchJob(uid: $0) }) ?? activeExportJob(), job.hasAudioMedia {
            selectKaraokeJob(job.uid)
        }
    }

    /// Switches media and reloads that job's persisted `ZGMFXKaraokeState` off the main actor. Saves are
    /// suspended until the load lands so the previous job's lyrics are never written under the new job.
    func selectKaraokeJob(_ uid: UUID?) {
        karaokeStateRestoreTask?.cancel()
        isKaraokePersistenceSuspended = true
        if uid != karaokeJobUID {
            karaokeCues.trackList = .init()
            karaokeLyricsText = ""
            karaokeTranslationText = ""
            karaokeCutMode = .auto
            karaokeRenderConfig = .init()
            karaokeBeatGrid = nil
            setKaraokeSongSpan(startMs: 0, endMs: 90_000)
            clearKaraokeDocument()
        }
        karaokeJobUID = uid
        karaokeTimingReview.resetKaraoke()
        resetKaraokeCues(for: uid)
        guard let uid, let job = fetchJob(uid: uid) else {
            configureKaraokeMedia(url: nil, title: "", width: 1920, height: 1080, chapters: [])
            isKaraokePersistenceSuspended = false
            return
        }
        // A subtitle-only episode can own saved lyrics or Song Blocks before it ever has media.
        configureKaraokeMedia(
            url: job.hasAudioMedia ? URL(fileURLWithPath: job.effectiveMediaPath) : nil,
            title: job.title,
            width: job.videoWidth,
            height: job.videoHeight,
            chapters: job.probedChapters
        )
        let store = zgmfxStore
        let title = job.title
        let queue = sessionFiles
        karaokeStateRestoreTask = Task { [weak self] in
            // A fast switch back must read after the previous episode's queued write.
            let state = await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: store.loadKaraokeState(jobUID: uid)) }
            }
            guard let self, !Task.isCancelled, self.karaokeJobUID == uid else { return }
            self.karaokeStateRestoreTask = nil
            self.isKaraokePersistenceSuspended = false
            // 19d-3b: a song that was changed in Sub Review can be newer than what this read.
            let songs = self.subReviewTools.songs.songs[uid]
            if var state {
                if let songs { state.importedBlocks = songs }
                self.applyKaraokeState(state)
                self.karaokeStatusMessage = "Restored the saved karaoke session for \(title)."
            } else {
                self.subReviewTools.songs.install(songs ?? [], for: uid)
                self.refreshKaraokeRender()
            }
        }
    }

    // MARK: Relaunch Persistence

    /// Everything the Karaoke page needs to restore: lyrics, translation, cut mode, song span, render
    /// config (layout, `\k`/`\kf`, fonts), cue links and the synthesized document.
    func currentKaraokeState() -> ZGMFXKaraokeState {
        let list = karaokeTrackSnapshot(), track = list.active
        let songs = karaokeSongs(of: karaokeSongEpisode)
        return ZGMFXKaraokeState(
            rawLyrics: track.rawLyrics, rawTranslation: track.rawTranslation, requestedCutMode: track.requestedCutMode,
            songStartMs: track.songStartMs, songEndMs: track.songEndMs, renderConfig: track.renderConfig,
            document: track.document, importedBlocks: songs.isEmpty ? nil : songs, beatGrid: track.beatGrid,
            cueLinks: track.cueLinks, tracks: list.isDefault ? nil : list.tracks, activeTrackID: list.isDefault ? nil : list.selection
        )
    }

    func applyKaraokeState(_ state: ZGMFXKaraokeState) {
        isKaraokePersistenceSuspended = true
        defer { isKaraokePersistenceSuspended = false }
        // 22e: a page with one song is saved without its ID. While nothing is on the page yet, the ID that it shows stays, or everything
        // that someone opened there since closes again.
        if state.tracks?.isEmpty == false || !karaokeCues.trackList.isDefault || !karaokeLyricsText.isEmpty || karaokeDocument != nil {
            karaokeCues.trackList = KaraokeTrackList(state)
        }
        subReviewTools.songs.install(state.importedBlocks ?? [], for: karaokeSongEpisode)
        var loaded = state
        // 22b: the songs decide, also when the copy at the top or the ID of the active one in a file does not fit them.
        if state.tracks?.isEmpty == false {
            let track = karaokeCues.trackList.active
            loaded = ZGMFXKaraokeState(
                rawLyrics: track.rawLyrics, rawTranslation: track.rawTranslation, requestedCutMode: track.requestedCutMode,
                songStartMs: track.songStartMs, songEndMs: track.songEndMs, renderConfig: track.renderConfig,
                document: track.document, importedBlocks: state.importedBlocks, beatGrid: track.beatGrid, cueLinks: track.cueLinks
            )
        }
        loadKaraokeTrack(loaded)
        synchronizeKaraokeCues()
        invalidateExportContext()
        refreshKaraokeRender()
    }

    func loadKaraokeTrack(_ state: ZGMFXKaraokeState) {
        karaokeLyricsText = state.rawLyrics
        karaokeTranslationText = state.rawTranslation
        karaokeCutMode = state.requestedCutMode
        // 19d-3b: songs that came from Sub Review have no span, so the one of the opening stays.
        if state.songEndMs > 0 || state.importedBlocks == nil { setKaraokeSongSpan(startMs: state.songStartMs, endMs: state.songEndMs) }
        karaokeRenderConfig = state.renderConfig
        karaokeBeatGrid = state.beatGrid
        restoreKaraokeCueLinks(from: state)
        if let document = state.document {
            applyKaraokeDocument(document, mediaPath: karaokeVideoURL?.path)
        } else {
            clearKaraokeDocument()
        }
    }

    /// Saves the active job's karaoke state on `sessionFiles`. `APP_STORE` runs write synchronously into
    /// their `/tmp`-isolated asset root, mirroring Sub Compare session saves.
    func persistKaraokeState(markEdited: Bool = true) {
        guard !isKaraokePersistenceSuspended, let jobUID = karaokeJobUID else { return }
        if markEdited { markProjectEdited() }
        let state = currentKaraokeState()
        let store = zgmfxStore
        if Store.isOverridden {
            do { try store.saveKaraokeState(state, jobUID: jobUID) } catch {
                karaokeErrorMessage = error.localizedDescription
            }
            return
        }
        karaokeStateWrites.enqueue(state, jobUID: jobUID, store: store, on: sessionFiles)
    }

    /// Attaches any video file, then probes its size and chapters off the main actor.
    func attachKaraokeVideo(url: URL) {
        karaokeStateRestoreTask?.cancel()
        isKaraokePersistenceSuspended = false
        // 19d-3b: the songs of another loose video don't belong to this one.
        if karaokeVideoURL?.standardizedFileURL != url.standardizedFileURL { subReviewTools.songs.install([], for: KaraokeSongShelf.looseEpisode) }
        karaokeJobUID = nil
        configureKaraokeMedia(url: url, title: url.lastPathComponent, width: 1920, height: 1080, chapters: [])

        karaokeProbeTask?.cancel()
        karaokeProbeProcessBox.cancel()
        guard let ffprobePath = dependencies.probes[.ffprobe]?.executablePath, !ffprobePath.isEmpty else { return }
        let box = LocalProcessBox()
        karaokeProbeProcessBox = box
        karaokeProbeTask = Task { [weak self] in
            let probed = try? await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath, processBox: box)
            guard let self, let probed, !Task.isCancelled,
                  self.karaokeProbeProcessBox === box, self.karaokeVideoURL == url
            else { return }
            self.karaokeProbeTask = nil
            self.karaokeVideoWidth = max(320, probed.width)
            self.karaokeVideoHeight = max(240, probed.height)
            self.karaokeChapters = probed.chapters
            self.applyDefaultKaraokeSongSpan()
            self.refreshKaraokeRender()
        }
    }

    private func configureKaraokeMedia(
        url: URL?,
        title: String,
        width: Int,
        height: Int,
        chapters: [MultiLockOnSystemKit.MediaChapter]
    ) {
        let changed = karaokeVideoURL?.standardizedFileURL != url?.standardizedFileURL
        karaokeVideoURL = url
        karaokeMediaTitle = title
        karaokeVideoWidth = width > 0 ? max(320, width) : 1920
        karaokeVideoHeight = height > 0 ? max(240, height) : 1080
        karaokeChapters = chapters
        guard changed else { return }

        karaokeBeatGrid = nil
        applyDefaultKaraokeSongSpan()
        if karaokeDocument != nil, karaokeDocumentMediaPath != url?.path {
            karaokeStatusMessage = "Media changed. Click Align & Synthesize to time the lyrics against this song."
        }
        refreshKaraokeRender()
        if url == nil {
            karaokePreviewPlayer.pause()
            let player = karaokePreviewPlayer
            Task { await player.teardown() }
        } else {
            ensureKaraokeVideoLoaded()
        }
    }

    /// Uses the first Opening chapter, then the first Ending chapter, when the media has them.
    func applyDefaultKaraokeSongSpan() {
        if let chapter = karaokeSongChapterPresets.first {
            setKaraokeSongSpan(startMs: chapter.startMs, endMs: chapter.endMs)
        }
    }

    func setKaraokeSongSpan(startMs: Int, endMs: Int) {
        let start = max(0, startMs)
        karaokeSongStartMs = start
        karaokeSongEndMs = max(start + 1_000, endMs)
    }

    /// Opens the karaoke media in `karaokePreviewPlayer` once it exists on disk and re-installs the
    /// current script, which teardown clears.
    func ensureKaraokeVideoLoaded() {
        guard let url = karaokeVideoURL, FileManager.default.fileExists(atPath: url.path) else { return }
        let player = karaokePreviewPlayer
        guard player.loadedVideoURL != url || (!player.isFileLoaded && !player.isLoadingMedia) else { return }
        // Pending scripts are applied once the media opens.
        if !karaokePreviewScript.isEmpty { drawKaraokeScript() }
        player.openVideo(
            url: url,
            initialSeekMs: karaokeSongStartMs,
            projectFontDirectories: [url.deletingLastPathComponent()]
        )
    }

    // MARK: Align & Synthesize (zero-AI worker)

    /// One worker input per non-empty lyric line. Blank lines start a new stanza; translation lines
    /// pair with lyric lines in order, ignoring blank lines.
    nonisolated static func karaokeLyricInputs(lyrics: String, translations: String) -> [WorkerKaraokeLyricInput] {
        KaraokeEngine.lyricInputs(lyrics: lyrics, translations: translations)
    }

    func cancelKaraokeAlignment() {
        karaokeTask?.cancel()
        karaokeTask = nil
        karaokeProcessBox.terminateTreeAndClear()
        karaokeIsAligning = false
    }

    /// Runs `align_karaoke` in the worker with Stage 1.5 transcript anchors from the selected job.
    /// No credentials are bound: `WorkerLaunchConfiguration.validated(for:)` keeps them cleared.
    func alignAndSynthesizeKaraoke(
        launchOverride: WorkerLaunchConfiguration? = nil,
        syllableLaunchOverride: WorkerLaunchConfiguration? = nil,
        enforceReadiness: Bool? = nil,
        undoManager: UndoManager? = nil
    ) {
        guard !karaokeIsAligning else { return }
        // 20n-QA2 / 20n-QA5: lyrics that came from the episode carry live cue bounds via resilient matching.
        let (lyrics, cueRows) = linkedKaraokeLyrics()
        guard !lyrics.isEmpty else {
            karaokeErrorMessage = "Paste the Japanese lyrics, one line per sung line, before aligning."
            return
        }
        guard karaokeSongEndMs > karaokeSongStartMs else {
            karaokeErrorMessage = "Set a song end after the song start."
            return
        }
        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            karaokeErrorMessage = LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }
        launch.clearEndpointCredentials()
        let workerLaunch = launch
        let syllableLaunch: WorkerLaunchConfiguration = {
            if var override = syllableLaunchOverride {
                override.clearEndpointCredentials()
                return override
            }
            return workerLaunch
        }()
        let shouldRunForcedAlignment = launchOverride == nil || syllableLaunchOverride != nil
        let shouldCheckReadiness = enforceReadiness ?? (launchOverride == nil && syllableLaunchOverride == nil)

        let jobUID = karaokeJobUID
        let previous = karaokeDocument
        let epoch = karaokeUndoEpoch
        let cache = stageCache
        let transcript = jobUID.flatMap { fetchJob(uid: $0) }.map {
            (inputs: stageCacheInputs(for: $0), cues: transcriptCueSpans(for: $0.uid), isMarkedStale: $0.staleStages.contains(.stage15AudioSTT))
        }
        let songStart = karaokeSongStartMs
        let songEnd = karaokeSongEndMs
        let requestedCutMode = karaokeCutMode
        // Lines from the episode represent the on-air cut, even if a row was added or removed.
        let isFromEpisode = !cueRows.isEmpty && cueRows.count * 2 >= lyrics.count
        let cutMode = isFromEpisode ? .fullSize : requestedCutMode
        let mediaPath = karaokeVideoURL?.path
        let run = activity("Karaoke Alignment", page: .karaoke, jobUID: jobUID, step: "Aligning \(lyrics.count) lyric lines…") { [weak self] in
            self?.cancelKaraokeAlignment()
        }
        let box = run.workerBox()
        karaokeProcessBox = box
        karaokeIsAligning = true
        karaokeErrorMessage = nil
        karaokeStatusMessage = nil

        karaokeTask?.cancel()
        karaokeTask = run.task { [weak self] in
            let (anchors, leftOutOutdated) = await BackgroundIO.run { () -> ([WorkerKaraokeASRSegment], Bool) in
                guard let jobUID, let transcript else { return ([], false) }
                let current = cache.currentStage15Segments(
                    jobUID: jobUID, fingerprint: StageCacheManager.computeFingerprints(inputs: transcript.inputs).stage15,
                    cueSpans: transcript.cues, isMarkedStale: transcript.isMarkedStale
                )
                let anchors = current.segments
                    .filter { $0.endMs > songStart && $0.startMs < songEnd }
                    .map { WorkerKaraokeASRSegment($0) }
                return (anchors, current.isIncomplete)
            }
            guard let self, !Task.isCancelled, self.karaokeProcessBox === box else { return }
            defer {
                if self.karaokeProcessBox === box {
                    self.karaokeTask = nil
                    self.karaokeIsAligning = false
                }
            }
            let payload = WorkerAlignKaraokePayload(
                lyrics: lyrics, asrSegments: anchors, songStartMs: songStart, songEndMs: songEnd, cutMode: cutMode
            )
            do {
                var document = try await WorkerProcessClient.alignKaraoke(
                    payload, launch: workerLaunch, processBox: box, deadline: .now() + .seconds(180)
                ) { [weak self] event in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.karaokeProcessBox === box, self.karaokeIsAligning,
                              let message = event.message, !message.isEmpty
                        else { return }
                        run.report(message, fraction: event.fraction.map { $0 * (shouldRunForcedAlignment ? 0.5 : 1) })
                    }
                }
                guard !Task.isCancelled, self.karaokeProcessBox === box else { return }
                // 20n-QA5 (S-161): Keep linked lines pinned to their cue's exact start and end.
                for idx in document.lines.indices {
                    guard let row = cueRows[document.lines[idx].sourceIndex] else { continue }
                    document.lines[idx].startMs = row.startMs
                    document.lines[idx].endMs = row.endMs
                    document.lines[idx].leadCs = nil
                    document.lines[idx].timingSource = .provided
                }
                // 20n-QA5 (S-161): Split syllables word by word (Romaji words into morae, English words whole).
                if self.karaokePipeline.splitsMorae {
                    document.lines = document.lines.map(\.splittingRomaji)
                }
                // Re-synthesis rebuilds syllables. Carry readings only across identical lyric units.
                if let previous {
                    for old in previous.lines where old.vocalLane != nil {
                        guard let i = document.lines.firstIndex(where: { $0.sourceIndex == old.sourceIndex && $0.text == old.text }) else { continue }
                        document.lines[i].vocalLane = old.vocalLane
                    }
                    for old in previous.lines where old.syllables.contains(where: { $0.sungReading != nil }) {
                        guard let i = document.lines.firstIndex(where: { $0.sourceIndex == old.sourceIndex && $0.text == old.text }),
                              document.lines[i].syllables.elementsEqual(old.syllables, by: { $0.text == $1.text }) else { continue }
                        for k in old.syllables.indices {
                            document.lines[i].syllables[k].sungReading = old.syllables[k].sungReading
                        }
                    }
                }
                if isFromEpisode { (document.requestedCutMode, document.resolvedCutMode) = (requestedCutMode, document.detectedCutMode) }
                var notes: [String] = []
                var interruption: String?
                var runDiagnostics: [Int: KaraokeLineAlignmentDiagnostic] = [:]
                var wholeSongAlignedAny = false
                if leftOutOutdated, !isFromEpisode {
                    notes.append("The Stage 1.5 transcript is outdated, so its old lines were left out. Re-run Speech to Text in Sub Review for better line timing.")
                }

                // 20n-QA4 / 20n-QA5 / 21q: Drive syllable timings off the forced aligner whenever audio, aligner,
                // and runtime are ready. Unlinked pasted songs using MMS run whole-song alignment across the song span;
                // linked cue songs keep `21p`'s per-line path and never alter cue bounds.
                let audioSource: AudioPCMSource? = if let jobUID {
                    await self.episodeSound(of: jobUID)
                } else {
                    self.karaokePCMSource
                }
                // 21v (S-187): every path below replaces the document, so it still has to be the one this run started from.
                guard self.ownsKaraokeRun(box, jobUID: jobUID, epoch: epoch, previous: previous) else { return }
                let hasAudio = audioSource.map { $0.cachedWavURL != nil || ($0.videoURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false) } ?? false
                if hasAudio, let audioSource, shouldRunForcedAlignment {
                    let language = self.songLanguage(jobUID)
                    var pipeline = self.karaokePipeline
                    pipeline.aligner = pipeline.aligner(forSong: document.lines.map(\.text), language: language)
                    let readiness = self.karaokePipelineReadiness(requiresFFmpeg: audioSource.cachedWavURL == nil, pipeline: pipeline)
                    if !shouldCheckReadiness || readiness.canAlign {
                        if shouldCheckReadiness {
                            pipeline = readiness.effectivePipeline(from: pipeline)
                            if let warning = readiness.rawMixFallbackWarning { notes.append(warning) }
                        }
                        let useWholeSong = cueRows.isEmpty && pipeline.aligner == .mmsKaraokeJapanese
                        let requests = document.lines.compactMap { line -> SyllableRequest? in
                            let row = cueRows[line.sourceIndex]
                            guard !line.syllables.isEmpty, useWholeSong || line.endMs > line.startMs, !self.timingLocked(row) else { return nil }
                            return .songLine(line, row: row)
                        }
                        let wholeSongSpan: ClosedRange<Int>? = useWholeSong && songEnd > songStart ? songStart...songEnd : nil
                        let outcome = try await Self.alignSyllables(
                            requests, language: language, source: audioSource, pipeline: pipeline,
                            vocals: pipeline.isolatesVocals ? jobUID.map { cache.stage15VocalIsolatedDirectory(for: $0, create: false) } : nil,
                            subRoformerModelDir: pipeline.vocalIsolation == .fourStems
                                ? self.modelCache.localModelDirectoryURL(forRepoID: SubRoformerModelBundle.repositoryID) : nil,
                            launch: syllableLaunch, box: box, activity: run, synthesis: true,
                            wholeSong: useWholeSong, wholeSongSpan: wholeSongSpan
                        )
                        guard self.ownsKaraokeRun(box, jobUID: jobUID, epoch: epoch, previous: previous) else { return }
                        if let failure = outcome.failure {
                            run.finish(error: failure)
                            self.karaokeErrorMessage = failure
                        }
                        if let message = outcome.interruption {
                            interruption = message
                            notes.append(message)
                            if outcome.found.isEmpty {
                                self.karaokeStatusMessage = message
                                return
                            }
                        }
                        let liveRows = self.linkedKaraokeLyrics().rows
                        for idx in document.lines.indices {
                            let line = document.lines[idx], row = cueRows[line.sourceIndex]
                            let old = previous?.lines.first { $0.sourceIndex == line.sourceIndex && $0.text == line.text }
                            if self.timingLocked(row) || liveRows[line.sourceIndex] != row {
                                if let old { document.lines[idx] = old }
                            } else if let timing = outcome.found[.line(line.index)] {
                                Self.applySyllableTiming(timing, to: &document.lines[idx], preserveBounds: row != nil)
                                if useWholeSong { wholeSongAlignedAny = true }
                                if let diag = outcome.diagnostics[.line(line.index)], diag.isSuspect {
                                    runDiagnostics[line.index] = diag
                                }
                            } else if let reason = outcome.rejected[.line(line.index)] {
                                let hadEarlier = old.map(Self.hasEarlierTiming) ?? false
                                notes.append(Self.rejectedTiming(&document.lines[idx], previous: old, reason: reason))
                                runDiagnostics[line.index] = KaraokeTimingReviewEngine.failedDiagnostic(
                                    reason: reason,
                                    keptEarlierTiming: hadEarlier && document.lines[idx].timingSource != .estimated,
                                    evidence: outcome.diagnostics[.line(line.index)]
                                )
                            } else if let old {
                                document.lines[idx] = old
                            }
                        }
                        notes.append(contentsOf: outcome.warnings)
                    } else {
                        if let blocking = readiness.blockingErrorDescription { notes.append(blocking) }
                        guard !Task.isCancelled else { throw CancellationError() }
                        if let kept = self.keepEarlierTiming(in: &document, previous: previous, rows: cueRows, song: songStart...songEnd) {
                            notes.append(kept)
                        }
                    }
                } else {
                    guard !Task.isCancelled else { throw CancellationError() }
                    if let kept = self.keepEarlierTiming(in: &document, previous: previous, rows: cueRows, song: songStart...songEnd) {
                        notes.append(kept)
                    }
                    if !hasAudio { notes.append("No audio file is attached, so syllable timings are estimated uniformly. Attach video/audio and click Auto-Time Syllables for true per-syllable timing.") }
                }
                if anchors.isEmpty && !isFromEpisode && !leftOutOutdated && !wholeSongAlignedAny {
                    notes.insert("No Stage 1.5 transcript overlaps this song span, so the TV cut and line timing come from lyric structure alone.", at: 0)
                }

                self.applyKaraokeDocument(document, mediaPath: mediaPath, notes: notes, undoManager: undoManager)
                self.karaokeTimingReview.setKaraokeRunDiagnostics(runDiagnostics)
                if let interruption { self.karaokeStatusMessage = interruption }
            } catch is CancellationError {
                guard self.karaokeProcessBox === box else { return }
                self.karaokeStatusMessage = "Karaoke alignment stopped."
            } catch {
                guard self.karaokeProcessBox === box else { return }
                run.fail(error)
                self.karaokeErrorMessage = error.localizedDescription
            }
        }
    }

    private func ownsKaraokeRun(_ box: WorkerProcessBox, jobUID: UUID?, epoch: UInt64, previous: KaraokeDocument?) -> Bool {
        karaokeProcessBox === box && karaokeUndoEpoch == epoch && karaokeJobUID == jobUID && karaokeDocument == previous
    }

    /// 21v (S-187): without sound or an aligner a run only has estimates, and those never replace timing that is locked,
    /// aligned or set by hand. A cue that changed since the run started keeps its line too.
    private func keepEarlierTiming(
        in document: inout KaraokeDocument, previous: KaraokeDocument?, rows: [Int: KaraokeCueBlock.Row], song: ClosedRange<Int>
    ) -> String? {
        guard let previous else { return nil }
        let liveRows = linkedKaraokeLyrics().rows
        var kept = 0
        for idx in document.lines.indices {
            let line = document.lines[idx], row = rows[line.sourceIndex]
            guard let old = previous.lines.first(where: { $0.sourceIndex == line.sourceIndex && $0.text == line.text }) else { continue }
            if timingLocked(row) || liveRows[line.sourceIndex] != row {
                document.lines[idx] = old
                document.lines[idx].index = line.index
            } else if Self.hasEarlierTiming(old) {
                var timed = line
                if row == nil, song.contains(old.startMs), song.contains(old.endMs) {
                    (timed.startMs, timed.endMs) = (old.startMs, old.endMs)
                }
                _ = Self.rejectedTiming(&timed, previous: old, reason: "")
                guard timed.syllables == old.syllables else { continue }
                document.lines[idx] = timed
            } else {
                continue
            }
            kept += 1
        }
        return kept == 0 ? nil : "Kept earlier timing for \(kept) \(kept == 1 ? "line" : "lines")."
    }

    /// Explicitly switches the Karaoke Pipeline's Syllable Aligner when the user accepts an offered installed alternative.
    func switchKaraokeAligner(to aligner: KaraokeAlignerModel, undoManager: UndoManager?) {
        subReviewTools.pipeline.update("Syllable Aligner", undoManager: undoManager) {
            $0.aligner = aligner
        }
        karaokeErrorMessage = nil
        karaokeStatusMessage = "Switched Syllable Aligner to \(aligner.title). Click Auto-Time Syllables to align."
    }

    /// Installs a synthesized document, merging app notes with worker warnings (no-ASR fallback,
    /// degraded kana tier). Setting `karaokeDocument` re-renders the live preview.
    func applyKaraokeDocument(_ document: KaraokeDocument, mediaPath: String?, notes: [String] = [], undoManager: UndoManager? = nil) {
        if undoManager == nil { karaokeUndoEpoch &+= 1 }
        var warnings = notes
        if document.romanizationBackend == "kana" {
            warnings.append("Readings came from the kana table only, so kanji without ruby may be missing from the Romaji. Install the romanize worker extra or add ruby like 漢字(かな).")
        }
        for warning in document.warnings where !warnings.contains(warning) {
            warnings.append(warning)
        }
        installKaraoke(
            KaraokeResult(document: document, mediaPath: mediaPath, warnings: warnings, selectedLine: document.lines.first?.index),
            undoManager: undoManager, action: "Align & Synthesize"
        )
        let alignedCount = document.lines.count { $0.timingSource == .aligned }
        let anchors = document.asrAnchoredLineCount
        if alignedCount > 0 {
            karaokeStatusMessage = "Synthesized \(document.lines.count) karaoke lines (\(document.resolvedCutMode.title), \(alignedCount) syllable-aligned)."
        } else {
            karaokeStatusMessage = "Synthesized \(document.lines.count) karaoke lines (\(document.resolvedCutMode.title), \(anchors) ASR-anchored — syllable timing estimated)."
        }
    }

    private struct KaraokeResult {
        var document: KaraokeDocument?
        var mediaPath: String?
        var warnings: [String] = []
        var selectedLine: Int?
    }

    /// Removes the episode's synthesized lines and syllable timing. The pasted lyrics and song span stay.
    func clearKaraoke(undoManager: UndoManager?) {
        guard karaokeDocument != nil, !karaokeIsAligning else { return }
        installKaraoke(KaraokeResult(), undoManager: undoManager)
    }

    /// Keeps the epoch, so undoing a clear also keeps the earlier line edits undoable.
    private func installKaraoke(_ result: KaraokeResult, undoManager: UndoManager?, action: String = "Clear Karaoke") {
        let previous = KaraokeResult(
            document: karaokeDocument, mediaPath: karaokeDocumentMediaPath, warnings: karaokeWarnings,
            selectedLine: karaokeSelectedLineIndex
        )
        karaokeTimingReview.resetKaraoke()
        karaokeDocument = result.document
        karaokeDocumentMediaPath = result.mediaPath
        karaokeWarnings = result.warnings
        karaokeSelectedLineIndex = result.selectedLine
        karaokeStatusMessage = nil

        let epoch = karaokeUndoEpoch
        let needsGroup = undoManager.map { !$0.groupsByEvent && $0.groupingLevel == 0 } ?? false
        if needsGroup { undoManager?.beginUndoGrouping() }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.karaokeUndoEpoch == epoch else { return }
            model.installKaraoke(previous, undoManager: undoManager, action: action)
        }
        undoManager?.setActionName(action)
        if needsGroup { undoManager?.endUndoGrouping() }
    }

    func clearKaraokeDocument() {
        karaokeUndoEpoch &+= 1
        karaokeTimingReview.resetKaraoke()
        karaokeDocument = nil
        karaokeDocumentMediaPath = nil
        karaokeWarnings = []
        karaokeSelectedLineIndex = nil
        karaokeStatusMessage = nil
    }

    // MARK: Live Render & PsychoFrame Preview

    /// Config for one render: the workspace settings at the karaoke media's video size.
    func karaokeRenderInputConfig() -> KaraokeRenderConfig {
        var config = karaokeRenderConfig
        config.videoWidth = karaokeVideoWidth
        config.videoHeight = karaokeVideoHeight
        let stem = (karaokeMediaTitle as NSString).deletingPathExtension
        config.title = stem.isEmpty ? "Karaoke" : "\(stem) Karaoke"
        return config
    }

    /// Debounced off-main re-render of the standalone script, pushed into the `.primary` live slot.
    func refreshKaraokeRender() {
        refreshKaraokeSound()
        karaokeRenderTask?.cancel()
        karaokeRenderGeneration &+= 1
        let tracks = karaokeRenderTracks(), songs = karaokeSongs(of: karaokeSongEpisode)
        guard !tracks.isEmpty || !songs.isEmpty else {
            karaokeRenderTask = nil
            karaokePreviewScript = ""
            karaokeResolvedConfig = nil
            karaokePreviewPlayer.clearLiveASSScript(slot: .primary)
            return
        }
        let config = karaokeRenderInputConfig()
        let generation = karaokeRenderGeneration
        karaokeRenderTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let output = await KaraokeRenderJob.render(tracks, songs: songs, config: config)
            guard let self, let output, !Task.isCancelled, self.karaokeRenderGeneration == generation else { return }
            self.karaokeRenderTask = nil
            self.karaokeResolvedConfig = output.config
            self.karaokePreviewScript = output.script
            self.drawKaraokeScript()
        }
    }

    func karaokeLine(withIndex index: Int?) -> KaraokeLine? {
        guard let index else { return nil }
        return karaokeDocument?.lines.first { $0.index == index }
    }

    /// Selects a line and seeks the preview to its start (click-to-seek).
    func selectKaraokeLine(_ index: Int) {
        karaokeSelectedLineIndex = index
        guard let line = karaokeLine(withIndex: index) else { return }
        ensureKaraokeVideoLoaded()
        karaokePreviewPlayer.seek(toMs: line.startMs)
    }

    func previewKaraokeLine(_ index: Int) {
        guard let line = karaokeLine(withIndex: index) else { return }
        karaokeSelectedLineIndex = index
        ensureKaraokeVideoLoaded()
        karaokePreviewPlayer.playRange(startMs: line.startMs, endMs: line.endMs, preRollMs: 1_500)
    }

    func playKaraokeSongSpan() {
        ensureKaraokeVideoLoaded()
        karaokePreviewPlayer.playRange(startMs: karaokeSongStartMs, endMs: karaokeSongEndMs, preRollMs: 0)
    }

    // MARK: Undoable Line & Syllable Tweaks

    func updateKaraokeLineTranslation(_ index: Int, text: String, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Edit Karaoke Translation", undoManager: undoManager) {
            $0.translation = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// 22e (S-197): who sings the line. Lines of two lanes may overlap, and get a row each. Nil puts it back in the single lane.
    func updateKaraokeLineVocalLane(_ index: Int, lane: String?, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Change Vocal Lane", undoManager: undoManager) { $0.vocalLane = lane }
    }

    /// Syllable durations act as weights, so `KaraokeEngine` refits them to the new span.
    func updateKaraokeLineTiming(_ index: Int, startMs: Int? = nil, endMs: Int? = nil, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Adjust Karaoke Timing", undoManager: undoManager) { line in
            let start = max(0, startMs ?? line.startMs)
            line.startMs = start
            line.endMs = max(start + 100, endMs ?? line.endMs)
        }
        karaokeTimingReview.clearSuspectFlag(forKaraokeLine: index)
    }

    func nudgeKaraokeLine(_ index: Int, byMs delta: Int, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Nudge Karaoke Line", undoManager: undoManager) { line in
            let shift = max(-line.startMs, delta)
            line.startMs += shift
            line.endMs += shift
        }
        karaokeTimingReview.clearSuspectFlag(forKaraokeLine: index)
    }

    func updateKaraokeSyllableSungReading(_ index: Int, syllable: Int, reading: String, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Edit Sung Reading", undoManager: undoManager) { line in
            guard line.syllables.indices.contains(syllable) else { return }
            let old = line.syllables[syllable].sungReading
            line.syllables[syllable].sungReading = reading
            if line.syllables[syllable].sungReading != old {
                karaokeTimingReview.clearSuspectFlag(forKaraokeLine: index)
            }
        }
    }

    func updateKaraokeSyllableRomaji(_ index: Int, syllable: Int, romaji: String, undoManager: UndoManager?) {
        let cleaned = romaji.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateKaraokeLine(index, actionName: "Edit Karaoke Romaji", undoManager: undoManager) { line in
            guard line.syllables.indices.contains(syllable) else { return }
            let isRomajiOnly = Self.isRomajiOnly(line)
            line.syllables[syllable].romaji = cleaned
            line.romaji = Self.joinedKaraokeRomaji(line.syllables)
            if isRomajiOnly { line.japanese = line.romaji }
        }
    }

    /// The Japanese of such a line is its Romaji once more, and `KaraokeEngine.japaneseBlocks` hides it by the same rule.
    private static func isRomajiOnly(_ line: KaraokeLine) -> Bool {
        func letters(_ text: String) -> String { text.filter { !$0.isWhitespace }.lowercased() }
        return !line.japanese.isEmpty && !line.japanese.contains(/[\p{Hiragana}\p{Katakana}\p{Han}]/) && letters(line.japanese) == letters(line.romaji)
    }

    /// Moves centiseconds between a syllable and its next timed neighbor (or previous, at the end)
    /// so the line total stays fixed.
    func updateKaraokeSyllableDuration(_ index: Int, syllable: Int, durationCs: Int, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Adjust Karaoke Syllable", undoManager: undoManager) { line in
            guard line.syllables.indices.contains(syllable), line.syllables[syllable].moraCount > 0 else { return }
            let resolved = KaraokeEngine.resolvedTiming(for: line)
            let fitted = resolved.durations
            for k in line.syllables.indices { line.syllables[k].durationCs = fitted[k] }
            let timed = line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }
            guard let position = timed.firstIndex(of: syllable) else { return }
            let neighborPosition = position + 1 < timed.count ? position + 1 : position - 1
            guard timed.indices.contains(neighborPosition) else { return }
            let neighbor = timed[neighborPosition]
            let pool = fitted[syllable] + fitted[neighbor]
            let updated = min(max(1, durationCs), max(1, pool - 1))
            if updated != fitted[syllable], line.timingSource != .aligned { line.timingSource = .manual }
            line.syllables[syllable].durationCs = updated
            line.syllables[neighbor].durationCs = pool - updated
        }
        karaokeTimingReview.clearSuspectFlag(forKaraokeLine: index)
    }

    /// 19d-3b / 20n-QA5: the timed syllables of a line for the dividers on its waveform, preserving lead and tail silence.
    static func syllableTrack(of line: KaraokeLine) -> SyllableTrack {
        let resolved = KaraokeEngine.resolvedTiming(for: line)
        let syllables = line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }.map {
            CueKaraoke.Syllable(text: line.syllables[$0].romaji.isEmpty ? line.syllables[$0].text : line.syllables[$0].romaji, durationCs: resolved.durations[$0])
        }
        return SyllableTrack(line: line.index, karaoke: CueKaraoke(leadCs: resolved.leadCs, syllables: syllables), startMs: line.startMs, endMs: line.endMs, canSplit: false)
    }

    /// 19d-3b / 20n-QA5: takes the times of the syllables (including lead and tail) from the dividers, in one step. The line keeps its bounds.
    /// - Parameter old: What was dragged. A line that has other times by now keeps those.
    func setKaraokeLineSyllables(_ karaoke: CueKaraoke, from old: CueKaraoke, line index: Int, undoManager: UndoManager?) {
        guard let line = karaokeLine(withIndex: index), Self.syllableTrack(of: line).karaoke == old, karaoke.syllables.count == old.syllables.count
        else { return }
        mutateKaraokeLine(index, actionName: "Adjust Karaoke Syllable", undoManager: undoManager) { line in
            if karaoke != old, line.timingSource != .aligned { line.timingSource = .manual }
            line.leadCs = karaoke.leadCs > 0 ? karaoke.leadCs : nil
            for k in line.syllables.indices { line.syllables[k].durationCs = 0 }
            for (k, syllable) in zip(line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }, karaoke.syllables) {
                line.syllables[k].durationCs = syllable.durationCs
            }
        }
        karaokeTimingReview.clearSuspectFlag(forKaraokeLine: index)
    }

    nonisolated static func joinedKaraokeRomaji(_ syllables: [KaraokeSyllable]) -> String {
        var text = ""
        for syllable in syllables {
            if syllable.spaceBefore, !text.isEmpty { text += " " }
            text += syllable.romaji
        }
        return text
    }

    private func mutateKaraokeLine(
        _ index: Int,
        actionName: String,
        undoManager: UndoManager?,
        _ mutate: (inout KaraokeLine) -> Void
    ) {
        guard let line = karaokeLine(withIndex: index) else { return }
        var updated = line
        mutate(&updated)
        guard updated != line else { return }
        replaceKaraokeLine(updated, actionName: actionName, undoManager: undoManager)
    }

    private func replaceKaraokeLine(_ line: KaraokeLine, actionName: String, undoManager: UndoManager?) {
        guard var document = karaokeDocument,
              let position = document.lines.firstIndex(where: { $0.index == line.index })
        else { return }
        let previous = document.lines[position]
        document.lines[position] = line
        karaokeDocument = document

        let epoch = karaokeUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.karaokeUndoEpoch == epoch else { return }
            model.replaceKaraokeLine(previous, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    // MARK: 12-12 Magnetic Timeline

    /// Stable lane identity for a lyric line (`KaraokeLine.id` is its integer index).
    nonisolated static func karaokeTimelineID(forLine index: Int) -> UUID {
        UUID(uuidString: String(format: "4B415241-4F4B-4500-0000-%012llX", UInt64(max(0, index)) & 0xFFFF_FFFF_FFFF)) ?? UUID()
    }

    var karaokeMagneticCues: [MagneticTimelineCue] {
        (karaokeDocument?.lines ?? []).map { line in
            MagneticTimelineCue(
                id: Self.karaokeTimelineID(forLine: line.index), startMs: line.startMs, endMs: line.endMs,
                label: line.japanese.isEmpty ? line.text : line.japanese
            )
        }
    }

    func karaokeLineIndex(forTimelineID id: UUID) -> Int? {
        karaokeDocument?.lines.first { Self.karaokeTimelineID(forLine: $0.index) == id }?.index
    }

    /// One drag (two lines for a `⇧`-chained boundary) → one `⌘Z` step. Syllable durations stay
    /// weights, so `KaraokeEngine` refits every `\k` / `\kf` to the new span and the live ASS refreshes.
    func applyKaraokeMagneticEdits(_ updates: [MagneticCueUpdate], mode: MagneticTimelineEditMode, undoManager: UndoManager?) {
        guard let document = karaokeDocument else { return }
        let byID = Dictionary(
            document.lines.map { (Self.karaokeTimelineID(forLine: $0.index), $0) }, uniquingKeysWith: { first, _ in first }
        )
        let edited: [KaraokeLine] = updates.compactMap { update in
            guard var line = byID[update.id] else { return nil }
            let start = max(0, update.startMs)
            line.startMs = start
            line.endMs = max(start + MagneticTimelineEngine.minimumCueDurationMs, update.endMs)
            return line == byID[update.id] ? nil : line
        }
        guard !edited.isEmpty else { return }
        replaceKaraokeLines(edited, actionName: mode.title, undoManager: undoManager)
        for line in edited { karaokeTimingReview.clearSuspectFlag(forKaraokeLine: line.index) }
    }

    func replaceKaraokeLines(_ lines: [KaraokeLine], actionName: String, undoManager: UndoManager?) {
        guard var document = karaokeDocument else { return }
        var previous: [KaraokeLine] = []
        for line in lines {
            guard let position = document.lines.firstIndex(where: { $0.index == line.index }) else { continue }
            previous.append(document.lines[position])
            document.lines[position] = line
        }
        guard !previous.isEmpty else { return }
        karaokeDocument = document

        let epoch = karaokeUndoEpoch
        let needsGroup = undoManager.map { !$0.groupsByEvent && $0.groupingLevel == 0 } ?? false
        if needsGroup { undoManager?.beginUndoGrouping() }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.karaokeUndoEpoch == epoch else { return }
            model.replaceKaraokeLines(previous, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
        if needsGroup { undoManager?.endUndoGrouping() }
    }

    var karaokePCMSource: AudioPCMSource {
        AudioPCMSource(
            cachedWavURL: nil, videoURL: karaokeVideoURL, audioTrackIndex: 0,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath
        )
    }

    /// Longer spans (a whole episode picked as the "song") skip speech edges instead of decoding minutes of PCM.
    static let karaokeSpeechEdgeMaxSpanMs = 360_000

    var karaokeSpeechEdgesAvailable: Bool {
        (karaokeVideoURL != nil || Store.isOverridden)
            && karaokeSongEndMs - karaokeSongStartMs <= Self.karaokeSpeechEdgeMaxSpanMs
    }

    /// The song span's Peak + RMS window (no padding: the lane always shows the whole span).
    func loadKaraokeDetailWindow(for viewport: WaveformViewport) async throws -> AudioWaveformDetailWindow {
        if Store.isOverridden {
            return AudioWaveformDetailWindow.syntheticPreview(startMs: viewport.startMs, endMs: viewport.endMs)
        }
        return try await karaokePCMCache.window(
            for: viewport, source: karaokePCMSource, mediaDurationMs: nil, padFactor: 1
        )
    }

    /// Reads cached major (`>= 0.30`) shot cuts for the karaoke media. A media file no workspace has
    /// scanned yet snaps without shot cuts until **Detect Shot Cuts** runs (12-13).
    func refreshKaraokeSceneCuts() async {
        let url = karaokeVideoURL
        let key = url?.standardizedFileURL.path
        guard karaokeSceneCutKey != key else { return }
        cancelKaraokeShotCutDetection()
        karaokeShotCutMessage = nil
        karaokeSceneCutKey = key
        guard let url else {
            karaokeSceneCutMs = []
            return
        }
        let cutDir = sceneCutDirectory
        let threshold = Self.timingFixerMajorSceneCutThreshold
        let cuts = await BackgroundIO.run {
            Self.majorKaraokeCuts(SceneCutDetector.loadCachedSceneBoundaries(in: cutDir, videoURL: url) ?? [], threshold: threshold)
        }
        guard karaokeSceneCutKey == key else { return }
        karaokeSceneCutMs = cuts
    }

    /// 19d: Sub Review reads and fills the same cache.
    var sceneCutDirectory: URL {
        presetAssetsRootDirectory.appending(path: "cache/scene_cuts", directoryHint: .isDirectory)
    }

    private nonisolated static func majorKaraokeCuts(_ boundaries: [SceneCutBoundary], threshold: Double) -> [Int] {
        boundaries.compactMap { boundary -> Int? in
            guard let score = boundary.visualChangeScore, score.isFinite else { return boundary.timestampMs }
            return score >= threshold ? boundary.timestampMs : nil
        }
    }

    /// 12-13 on-demand shot cuts for the song video: reuses the shared scene-cut cache when present,
    /// otherwise runs the local ffmpeg `SceneCutDetector` pass off the main actor and caches it for
    /// Sub Compare and Timing Fixer too. Cancellable; zero Cloud AI.
    func detectKaraokeShotCuts() {
        guard !isDetectingKaraokeShotCuts, let url = karaokeVideoURL else { return }
        let key = url.standardizedFileURL.path
        let cutDir = sceneCutDirectory
        let threshold = Self.timingFixerMajorSceneCutThreshold
        let ffmpeg = dependencies.probes[.ffmpeg]?.executablePath
        let box = LocalProcessBox()
        karaokeShotCutProcessBox = box
        isDetectingKaraokeShotCuts = true
        karaokeShotCutMessage = nil
        let run = activity("Scene Cuts", page: .karaoke, jobUID: karaokeJobUID, step: "Reading video…") { [weak self] in
            self?.cancelKaraokeShotCutDetection()
        }
        karaokeShotCutTask = run.task { [weak self] in
            var boundaries = await BackgroundIO.run { SceneCutDetector.loadCachedSceneBoundaries(in: cutDir, videoURL: url) }
            var failure: String?
            if boundaries == nil, !Task.isCancelled {
                if let ffmpeg, !ffmpeg.isEmpty, !Store.isOverridden {
                    do {
                        let detected = try await AppModel.detectTimingFixerSceneCuts(video: url, ffmpeg: ffmpeg, box: box)
                        if !Task.isCancelled {
                            await BackgroundIO.run { SceneCutDetector.saveCachedSceneBoundaries(detected, in: cutDir, videoURL: url) }
                        }
                        boundaries = detected
                    } catch {
                        failure = "Shot cut detection failed. Check that the video is readable."
                    }
                } else {
                    failure = Store.isOverridden ? nil : "Install FFmpeg in Settings to detect shot cuts."
                    if Store.isOverridden { boundaries = [] }
                }
            }
            guard let self, self.karaokeShotCutProcessBox === box else { return }
            self.karaokeShotCutTask = nil
            self.isDetectingKaraokeShotCuts = false
            guard !Task.isCancelled, self.karaokeVideoURL?.standardizedFileURL.path == key else { return }
            if let boundaries {
                let cuts = Self.majorKaraokeCuts(boundaries, threshold: threshold)
                self.karaokeSceneCutKey = key
                self.karaokeSceneCutMs = cuts
                self.karaokeShotCutMessage = cuts.isEmpty ? "No major shot cuts found" : "\(cuts.count) shot cuts"
            } else {
                run.finish(error: failure)
                self.karaokeShotCutMessage = failure
            }
        }
    }

    func cancelKaraokeShotCutDetection() {
        karaokeShotCutTask?.cancel()
        karaokeShotCutProcessBox.cancel()
        karaokeShotCutTask = nil
        isDetectingKaraokeShotCuts = false
    }

    // MARK: Export

    /// Only renderable state, so a style slider never fetches live cues or reads lyric drafts.
    func karaokeRenderTracks() -> [KaraokeSongTrack] {
        var list = karaokeCues.trackList
        list.active.document = karaokeDocument
        list.active.renderConfig = karaokeRenderConfig
        return list.tracks.filter { $0.document?.lines.isEmpty == false }
    }

    func karaokeMergeSnapshot() -> KaraokeMergeSnapshot? {
        let tracks = karaokeRenderTracks()
        guard !tracks.isEmpty else { return nil }
        var linked = Set(karaokeCueTargets.keys)
        for track in tracks where track.id != karaokeCues.trackList.selection {
            guard let links = track.cueLinks, let document = track.document else { continue }
            var inputs = Self.karaokeLyricInputs(lyrics: track.rawLyrics, translations: track.rawTranslation)
            let rows = KaraokeCueImport.link(&inputs, to: KaraokeCueBlock(links: links))
            let matched = linkedKaraokeRows(for: document.lines, inputs: inputs, rows: rows)
            for row in matched.values { linked.formUnion(row.cues) }
        }
        return KaraokeMergeSnapshot(
            tracks: tracks, config: karaokeRenderInputConfig(),
            mediaPath: karaokeDocumentMediaPath ?? karaokeVideoURL?.path,
            mediaTitle: karaokeMediaTitle, linkedCueIDs: linked
        )
    }

    /// Writes the standalone karaoke script (`KaraokeEngine.script`) to a chosen `.ass` file.
    func exportKaraokeASS() {
        let tracks = karaokeRenderTracks(), songs = karaokeSongs(of: karaokeSongEpisode)
        guard !tracks.isEmpty || !songs.isEmpty else {
            karaokeErrorMessage = "Click Align & Synthesize before exporting karaoke."
            return
        }
        let stem = SubtitleExporter.baseFilenameStem(
            forVideoPath: karaokeVideoURL?.path ?? "",
            fallbackTitle: karaokeMediaTitle.isEmpty ? "karaoke" : karaokeMediaTitle
        )
        let panel = NSSavePanel()
        panel.title = "Export Karaoke .ass"
        panel.allowedContentTypes = [UTType(filenameExtension: "ass")].compactMap { $0 }
        panel.nameFieldStringValue = "\(stem)_karaoke.ass"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        if let media = karaokeVideoURL, destination.standardizedFileURL == media.standardizedFileURL {
            karaokeErrorMessage = "Choose a different file name. Karaoke export never replaces the source video."
            return
        }

        let config = karaokeRenderInputConfig()
        let run = activity("Export Karaoke", page: .karaoke, jobUID: karaokeJobUID, step: "Rendering subtitles…")
        _ = run.task { [weak self] in
            guard let output = await KaraokeRenderJob.render(tracks, songs: songs, config: config), !Task.isCancelled else { return }
            let parts = [tracks.isEmpty ? nil : "\(tracks.reduce(0) { $0 + ($1.document?.lines.count ?? 0) }) karaoke lines", songs.isEmpty ? nil : songs.map(\.name).joined(separator: ", ")]
            do {
                try await BackgroundIO.run {
                    try output.script.write(to: destination, atomically: true, encoding: .utf8)
                }
                self?.karaokeStatusMessage = "Exported \(parts.compactMap(\.self).joined(separator: " and ")) to \(destination.lastPathComponent)."
            } catch {
                run.fail(error)
                self?.karaokeErrorMessage = error.localizedDescription
            }
        }
    }
}

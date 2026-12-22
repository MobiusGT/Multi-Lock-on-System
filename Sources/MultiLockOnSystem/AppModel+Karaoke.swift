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
        case .provided: "Pre-timed"
        case .asrWords: "ASR Words"
        case .asrSegment: "ASR Segment"
        case .estimated: "Estimated"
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
    /// Measures the chosen fonts with Core Text and renders the standalone `.ass` away from the main actor.
    @concurrent
    static func render(_ document: KaraokeDocument, config: KaraokeRenderConfig) async -> KaraokeRenderOutput {
        var resolved = config
        resolved.applyMeasuredAdvanceRatios()
        return KaraokeRenderOutput(script: KaraokeEngine.script(document, config: resolved), config: resolved)
    }
}

/// Karaoke inputs captured on the main actor for the export sheet's `extraASSBundles` merge.
nonisolated struct KaraokeMergeSnapshot: Equatable, Sendable {
    let document: KaraokeDocument
    let config: KaraokeRenderConfig
    let mediaPath: String?
    let mediaTitle: String

    var lineCount: Int { document.lines.count }

    func matches(mediaPath other: String) -> Bool {
        guard let mediaPath, !other.isEmpty else { return false }
        return URL(fileURLWithPath: mediaPath).standardizedFileURL == URL(fileURLWithPath: other).standardizedFileURL
    }

    /// Renders at the export's `PlayRes` so `\pos`, vertical columns and `LayoutResX/Y` match the master script.
    @concurrent
    func package(videoWidth: Int, videoHeight: Int) async -> ASSNonDialoguePackage {
        var resolved = config
        resolved.videoWidth = videoWidth
        resolved.videoHeight = videoHeight
        resolved.applyMeasuredAdvanceRatios()
        return KaraokeEngine.mergePackage(document, config: resolved)
    }
}

// MARK: - S-057 Karaoke Workspace (⌘9)

/// S-057 Bilingual Karaoke model operations: media and song span selection, zero-AI `align_karaoke`
/// worker runs, live `PsychoFrame` preview of the standalone script, undoable line and syllable
/// tweaks, and standalone `.ass` export.
extension AppModel {
    // MARK: Media & Song Span

    func karaokeMediaJobs() -> [ExtractionJob] {
        orderedQueueJobs().filter(\.hasAudioMedia)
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
        karaokeJobUID = uid
        guard let uid, let job = fetchJob(uid: uid), job.hasAudioMedia else {
            configureKaraokeMedia(url: nil, title: "", width: 1920, height: 1080, chapters: [])
            isKaraokePersistenceSuspended = false
            return
        }
        configureKaraokeMedia(
            url: URL(fileURLWithPath: job.effectiveMediaPath),
            title: job.title,
            width: job.videoWidth,
            height: job.videoHeight,
            chapters: job.probedChapters
        )
        let store = zgmfxStore
        let title = job.title
        karaokeStateRestoreTask = Task { [weak self] in
            let state = await BackgroundIO.run { store.loadKaraokeState(jobUID: uid) }
            guard let self, !Task.isCancelled, self.karaokeJobUID == uid else { return }
            self.karaokeStateRestoreTask = nil
            self.isKaraokePersistenceSuspended = false
            if let state {
                self.applyKaraokeState(state)
                self.karaokeStatusMessage = "Restored the saved karaoke session for \(title)."
            }
        }
    }

    // MARK: Relaunch Persistence

    /// Everything the Karaoke page needs to restore: lyrics, translation, cut mode, song span, render
    /// config (layout, `\k`/`\kf`, fonts) and the synthesized document.
    func currentKaraokeState() -> ZGMFXKaraokeState {
        ZGMFXKaraokeState(
            rawLyrics: karaokeLyricsText,
            rawTranslation: karaokeTranslationText,
            requestedCutMode: karaokeCutMode,
            songStartMs: karaokeSongStartMs,
            songEndMs: karaokeSongEndMs,
            renderConfig: karaokeRenderConfig,
            document: karaokeDocument
        )
    }

    func applyKaraokeState(_ state: ZGMFXKaraokeState) {
        isKaraokePersistenceSuspended = true
        defer { isKaraokePersistenceSuspended = false }
        karaokeLyricsText = state.rawLyrics
        karaokeTranslationText = state.rawTranslation
        karaokeCutMode = state.requestedCutMode
        setKaraokeSongSpan(startMs: state.songStartMs, endMs: state.songEndMs)
        karaokeRenderConfig = state.renderConfig
        if let document = state.document {
            applyKaraokeDocument(document, mediaPath: karaokeVideoURL?.path)
        } else {
            clearKaraokeDocument()
        }
    }

    /// Saves the active job's karaoke state on `sessionFiles`. `APP_STORE` runs write synchronously into
    /// their `/tmp`-isolated asset root, mirroring Sub Compare session saves.
    func persistKaraokeState() {
        guard !isKaraokePersistenceSuspended, let jobUID = karaokeJobUID else { return }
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
        if !karaokePreviewScript.isEmpty {
            // Pending scripts are applied once the media opens.
            player.setLiveASSScript(karaokePreviewScript, slot: .primary, projectFontDirectories: [url.deletingLastPathComponent()])
        }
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
        let translated = translations.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var inputs: [WorkerKaraokeLyricInput] = []
        var stanza = 0
        var stanzaHasLines = false
        for raw in lyrics.components(separatedBy: .newlines) {
            let text = raw.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else {
                if stanzaHasLines {
                    stanza += 1
                    stanzaHasLines = false
                }
                continue
            }
            stanzaHasLines = true
            let translation = translated.indices.contains(inputs.count) ? translated[inputs.count] : ""
            inputs.append(WorkerKaraokeLyricInput(text: text, translation: translation, stanza: stanza))
        }
        return inputs
    }

    func cancelKaraokeAlignment() {
        karaokeTask?.cancel()
        karaokeTask = nil
        karaokeProcessBox.terminateTreeAndClear()
        karaokeIsAligning = false
        karaokeProgressText = ""
    }

    /// Runs `align_karaoke` in the worker with Stage 1.5 transcript anchors from the selected job.
    /// No credentials are bound: `WorkerLaunchConfiguration.validated(for:)` keeps them cleared.
    func alignAndSynthesizeKaraoke(launchOverride: WorkerLaunchConfiguration? = nil) {
        guard !karaokeIsAligning else { return }
        let lyrics = Self.karaokeLyricInputs(lyrics: karaokeLyricsText, translations: karaokeTranslationText)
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

        let jobUID = karaokeJobUID
        let cache = stageCache
        let songStart = karaokeSongStartMs
        let songEnd = karaokeSongEndMs
        let cutMode = karaokeCutMode
        let mediaPath = karaokeVideoURL?.path
        let box = WorkerProcessBox()
        karaokeProcessBox = box
        karaokeIsAligning = true
        karaokeErrorMessage = nil
        karaokeStatusMessage = nil
        karaokeProgressText = "Aligning \(lyrics.count) lyric lines…"

        karaokeTask?.cancel()
        karaokeTask = Task { [weak self] in
            let anchors = await BackgroundIO.run { () -> [WorkerKaraokeASRSegment] in
                guard let jobUID, let segments = cache.loadStage15STT(jobUID: jobUID) else { return [] }
                return segments
                    .filter { $0.endMs > songStart && $0.startMs < songEnd }
                    .map { WorkerKaraokeASRSegment($0) }
            }
            guard let self, !Task.isCancelled, self.karaokeProcessBox === box else { return }
            defer {
                if self.karaokeProcessBox === box {
                    self.karaokeTask = nil
                    self.karaokeIsAligning = false
                    self.karaokeProgressText = ""
                }
            }
            let payload = WorkerAlignKaraokePayload(
                lyrics: lyrics, asrSegments: anchors, songStartMs: songStart, songEndMs: songEnd, cutMode: cutMode
            )
            do {
                let document = try await WorkerProcessClient.alignKaraoke(
                    payload, launch: workerLaunch, processBox: box, deadline: .now() + .seconds(180)
                ) { [weak self] event in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.karaokeProcessBox === box, self.karaokeIsAligning,
                              let message = event.message, !message.isEmpty
                        else { return }
                        self.karaokeProgressText = message
                    }
                }
                guard !Task.isCancelled, self.karaokeProcessBox === box else { return }
                let notes = anchors.isEmpty
                    ? ["No Stage 1.5 transcript overlaps this song span, so the TV cut and line timing come from lyric structure alone."]
                    : []
                self.applyKaraokeDocument(document, mediaPath: mediaPath, notes: notes)
            } catch is CancellationError {
                guard self.karaokeProcessBox === box else { return }
                self.karaokeStatusMessage = "Karaoke alignment stopped."
            } catch {
                guard self.karaokeProcessBox === box else { return }
                self.karaokeErrorMessage = error.localizedDescription
            }
        }
    }

    /// Installs a synthesized document, merging app notes with worker warnings (no-ASR fallback,
    /// degraded kana tier). Setting `karaokeDocument` re-renders the live preview.
    func applyKaraokeDocument(_ document: KaraokeDocument, mediaPath: String?, notes: [String] = []) {
        karaokeUndoEpoch &+= 1
        var warnings = notes
        if document.romanizationBackend == "kana" {
            warnings.append("Readings came from the kana table only, so kanji without ruby may be missing from the Romaji. Install the romanize worker extra or add ruby like 漢字(かな).")
        }
        for warning in document.warnings where !warnings.contains(warning) {
            warnings.append(warning)
        }
        karaokeWarnings = warnings
        karaokeDocumentMediaPath = mediaPath
        karaokeSelectedLineIndex = document.lines.first?.index
        karaokeDocument = document
        let anchors = document.asrAnchoredLineCount
        karaokeStatusMessage = "Synthesized \(document.lines.count) karaoke lines (\(document.resolvedCutMode.title), \(anchors) ASR-anchored)."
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
    private func installKaraoke(_ result: KaraokeResult, undoManager: UndoManager?) {
        let previous = KaraokeResult(
            document: karaokeDocument, mediaPath: karaokeDocumentMediaPath, warnings: karaokeWarnings,
            selectedLine: karaokeSelectedLineIndex
        )
        karaokeDocument = result.document
        karaokeDocumentMediaPath = result.mediaPath
        karaokeWarnings = result.warnings
        karaokeSelectedLineIndex = result.selectedLine
        karaokeStatusMessage = nil

        let epoch = karaokeUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.karaokeUndoEpoch == epoch else { return }
            model.installKaraoke(previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Clear Karaoke")
    }

    func clearKaraokeDocument() {
        karaokeUndoEpoch &+= 1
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
        karaokeRenderTask?.cancel()
        karaokeRenderGeneration &+= 1
        guard let document = karaokeDocument, !document.lines.isEmpty else {
            karaokeRenderTask = nil
            karaokePreviewScript = ""
            karaokeResolvedConfig = nil
            karaokePreviewPlayer.clearLiveASSScript(slot: .primary)
            return
        }
        let config = karaokeRenderInputConfig()
        let generation = karaokeRenderGeneration
        let fontDirectories = karaokeVideoURL.map { [$0.deletingLastPathComponent()] } ?? []
        karaokeRenderTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let output = await KaraokeRenderJob.render(document, config: config)
            guard let self, !Task.isCancelled, self.karaokeRenderGeneration == generation else { return }
            self.karaokeRenderTask = nil
            self.karaokeResolvedConfig = output.config
            self.karaokePreviewScript = output.script
            self.karaokePreviewPlayer.setLiveASSScript(
                output.script, slot: .primary, activate: true, projectFontDirectories: fontDirectories
            )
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

    /// Syllable durations act as weights, so `KaraokeEngine` refits them to the new span.
    func updateKaraokeLineTiming(_ index: Int, startMs: Int? = nil, endMs: Int? = nil, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Adjust Karaoke Timing", undoManager: undoManager) { line in
            let start = max(0, startMs ?? line.startMs)
            line.startMs = start
            line.endMs = max(start + 100, endMs ?? line.endMs)
        }
    }

    func nudgeKaraokeLine(_ index: Int, byMs delta: Int, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Nudge Karaoke Line", undoManager: undoManager) { line in
            let shift = max(-line.startMs, delta)
            line.startMs += shift
            line.endMs += shift
        }
    }

    func updateKaraokeSyllableRomaji(_ index: Int, syllable: Int, romaji: String, undoManager: UndoManager?) {
        let cleaned = romaji.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateKaraokeLine(index, actionName: "Edit Karaoke Romaji", undoManager: undoManager) { line in
            guard line.syllables.indices.contains(syllable) else { return }
            line.syllables[syllable].romaji = cleaned
            line.romaji = Self.joinedKaraokeRomaji(line.syllables)
        }
    }

    /// Moves centiseconds between a syllable and its next timed neighbor (or previous, at the end)
    /// so the line total stays fixed.
    func updateKaraokeSyllableDuration(_ index: Int, syllable: Int, durationCs: Int, undoManager: UndoManager?) {
        mutateKaraokeLine(index, actionName: "Adjust Karaoke Syllable", undoManager: undoManager) { line in
            guard line.syllables.indices.contains(syllable), line.syllables[syllable].moraCount > 0 else { return }
            let total = KaraokeEngine.centiseconds(line.endMs) - KaraokeEngine.centiseconds(line.startMs)
            let fitted = KaraokeEngine.fittedDurations(line.syllables, totalCs: total)
            for k in line.syllables.indices { line.syllables[k].durationCs = fitted[k] }
            let timed = line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }
            guard let position = timed.firstIndex(of: syllable) else { return }
            let neighborPosition = position + 1 < timed.count ? position + 1 : position - 1
            guard timed.indices.contains(neighborPosition) else { return }
            let neighbor = timed[neighborPosition]
            let pool = fitted[syllable] + fitted[neighbor]
            let updated = min(max(1, durationCs), max(1, pool - 1))
            line.syllables[syllable].durationCs = updated
            line.syllables[neighbor].durationCs = pool - updated
        }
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
    }

    private func replaceKaraokeLines(_ lines: [KaraokeLine], actionName: String, undoManager: UndoManager?) {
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
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.karaokeUndoEpoch == epoch else { return }
            model.replaceKaraokeLines(previous, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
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
        let cutDir = karaokeSceneCutDirectory
        let threshold = Self.timingFixerMajorSceneCutThreshold
        let cuts = await BackgroundIO.run {
            Self.majorKaraokeCuts(SceneCutDetector.loadCachedSceneBoundaries(in: cutDir, videoURL: url) ?? [], threshold: threshold)
        }
        guard karaokeSceneCutKey == key else { return }
        karaokeSceneCutMs = cuts
    }

    private var karaokeSceneCutDirectory: URL {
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
        let cutDir = karaokeSceneCutDirectory
        let threshold = Self.timingFixerMajorSceneCutThreshold
        let ffmpeg = dependencies.probes[.ffmpeg]?.executablePath
        let box = LocalProcessBox()
        karaokeShotCutProcessBox = box
        isDetectingKaraokeShotCuts = true
        karaokeShotCutMessage = nil
        karaokeShotCutTask = Task { [weak self] in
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

    /// Inputs for the export sheet's Include Karaoke merge, or nil before Align & Synthesize.
    func karaokeMergeSnapshot() -> KaraokeMergeSnapshot? {
        guard let document = karaokeDocument, !document.lines.isEmpty else { return nil }
        return KaraokeMergeSnapshot(
            document: document,
            config: karaokeRenderInputConfig(),
            mediaPath: karaokeDocumentMediaPath ?? karaokeVideoURL?.path,
            mediaTitle: karaokeMediaTitle
        )
    }

    /// Writes the standalone karaoke script (`KaraokeEngine.script`) to a chosen `.ass` file.
    func exportKaraokeASS() {
        guard let document = karaokeDocument, !document.lines.isEmpty else {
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
        Task { [weak self] in
            let output = await KaraokeRenderJob.render(document, config: config)
            do {
                try await BackgroundIO.run {
                    try output.script.write(to: destination, atomically: true, encoding: .utf8)
                }
                self?.karaokeStatusMessage = "Exported \(document.lines.count) karaoke lines to \(destination.lastPathComponent)."
            } catch {
                self?.karaokeErrorMessage = error.localizedDescription
            }
        }
    }
}

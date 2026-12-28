import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData

// MARK: - 21n (S-178) Audio-First Detection Banners & Undo Snapshots (Kept out of Models.swift)

struct ShowSongAppliedUndoSnapshot: Equatable {
    var beforeCues: [UUID: CueEditState]
    var afterCues: [UUID: CueEditState]
    var appliedKaraoke: Bool
    /// 21v (S-187): only what the songs changed, so Undo leaves other songs and later edits alone.
    var songBlocks: [UUID: SongBlockChange] = [:]
    /// Nil when the Karaoke page stayed as it was.
    var karaokePage: KaraokePageChange?

    struct SongBlockChange: Equatable {
        var before: ImportedKaraokeBlock?
        var after: ImportedKaraokeBlock?

        /// The rows that a template draws come from the song, so they are not an edit.
        func isUnchanged(_ live: ImportedKaraokeBlock?) -> Bool {
            guard var live, let after else { return live == nil && after == nil }
            (live.effects, live.needsReapply) = (after.effects, after.needsReapply)
            return live == after
        }
    }

    struct KaraokePageChange: Equatable {
        var before: ZGMFXKaraokeState?
        var after: ZGMFXKaraokeState

        /// Song Blocks and links to cues have their own rules.
        func isUnchanged(_ live: ZGMFXKaraokeState?) -> Bool {
            guard var live else { return false }
            (live.importedBlocks, live.cueLinks) = (after.importedBlocks, after.cueLinks)
            return live == after
        }
    }

    /// Adds what one step changed. What an earlier step brought keeps the state from before that step, unless someone edited it since.
    mutating func recordKaraoke(
        blocks old: [ImportedKaraokeBlock], _ new: [ImportedKaraokeBlock],
        page: (before: ZGMFXKaraokeState?, after: ZGMFXKaraokeState)?
    ) {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in Set(before.keys).union(after.keys) where before[id] != after[id] {
            var change = SongBlockChange(before: before[id], after: after[id])
            if let earlier = songBlocks[id], earlier.isUnchanged(before[id]) { change.before = earlier.before }
            songBlocks[id] = change
        }
        guard let page else { return }
        var change = KaraokePageChange(before: page.before, after: page.after)
        if let earlier = karaokePage, earlier.isUnchanged(page.before) { change.before = earlier.before }
        karaokePage = change
    }

    /// The Song Blocks without the ones that the songs brought and nobody edited since.
    func undoing(_ live: [ImportedKaraokeBlock]) -> [ImportedKaraokeBlock] {
        var blocks = live
        for (id, change) in songBlocks {
            guard change.isUnchanged(blocks.first { $0.id == id }) else { continue }
            blocks.removeAll { $0.id == id }
            if let before = change.before, !blocks.contains(where: { $0.name == before.name }) { blocks.append(before) }
        }
        return blocks == live ? live : blocks.sorted { ($0.startMs, $0.name) < ($1.startMs, $1.name) }
    }
}

struct ShowSongPendingKaraoke: Equatable, Identifiable {
    var id: ThemeSlot { slot }
    let slot: ThemeSlot
    let songLabel: String
    let songTitle: String
    let presetUID: UUID
    let audioMatch: ShowSongAudioMatch
}

/// Non-intrusive post-extraction detection banner displayed above `ActivityBar` alongside `SeasonSongNotice` and `NoiseNoticeBar`.
struct ShowSongAutoBanner: Identifiable, Equatable {
    struct AppliedSongItem: Equatable {
        let slot: ThemeSlot
        let label: String
        let title: String
        let startMs: Int
        let precision: ShowSongMatchPrecision
        let appliedKaraoke: Bool
        let omittedSectionCount: Int
    }

    struct ReviewSongItem: Equatable {
        let slot: ThemeSlot
        let label: String
        let title: String
        let startMs: Int
        let confidence: Double
        let precision: ShowSongMatchPrecision
        let matchedSections: Int
        let totalSections: Int
        let isPartial: Bool
        let isExtended: Bool
        let audioMatch: ShowSongAudioMatch
    }

    enum Kind: Equatable {
        case applied(
            songs: [AppliedSongItem],
            pendingKaraoke: [ShowSongPendingKaraoke],
            skippedLocked: Int,
            undoSnapshot: ShowSongAppliedUndoSnapshot
        )
        case review(
            songs: [ReviewSongItem]
        )
    }

    let id: UUID
    let jobUID: UUID
    let jobTitle: String
    let presetUID: UUID
    let kind: Kind

    var headline: String {
        switch kind {
        case .applied(let songs, _, _, _):
            let parts = songs.map { song in
                let suffix = song.appliedKaraoke ? " with karaoke" : ""
                return "\(song.label)\(suffix) at \(SeasonSongCopy.time(song.startMs))"
            }
            return "Applied \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))"
        case .review(let songs):
            let parts = songs.map { song in
                let pct = Int((song.confidence * 100).rounded())
                return "\(song.label) at \(SeasonSongCopy.time(song.startMs)) (\(pct)% · \(song.precision.label))"
            }
            let prefix = songs.allSatisfy { $0.precision == .exact } ? "Found" : "Possible"
            return "\(prefix) \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))"
        }
    }

    var detail: String? {
        switch kind {
        case .applied(let songs, _, let skippedLocked, _):
            var parts: [String] = []
            let omitted = songs.reduce(0) { $0 + $1.omittedSectionCount }
            if omitted > 0 {
                parts.append("\(omitted) omitted \(omitted == 1 ? "section" : "sections") skipped")
            }
            if skippedLocked > 0 {
                parts.append("\(skippedLocked) locked \(skippedLocked == 1 ? "line" : "lines") untouched")
            }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .review(let songs):
            var parts: [String] = []
            if let partial = songs.first(where: \.isPartial) {
                parts.append("\(partial.matchedSections) of \(partial.totalSections) sections matched")
            }
            if songs.contains(where: \.isExtended) {
                parts.append("Extended version")
            }
            if songs.contains(where: { $0.precision == .approximate }) {
                parts.append("Fine alignment approximate — review start offset before applying")
            }
            return parts.isEmpty ? "Review in Fix OP/ED before applying" : parts.joined(separator: " · ")
        }
    }
}

// MARK: - 21n Audio Decoding, Signature Capture & Add Audio

extension AppModel {
    /// Decodes `[startMs, endMs)` (or the full track when both are `nil`) of one episode as 16 kHz mono `Float` PCM.
    /// Prefers the valid cached Stage 1.5 WAV (zero ffmpeg spawn) and falls back to `ffmpeg`.
    /// Returns `nil` cleanly when no readable audio is available (e.g. video-optional or offline episode).
    func decodeEpisodePCM16k(
        for jobUID: UUID,
        startMs: Int? = nil,
        endMs: Int? = nil
    ) async throws -> [Float]? {
        try Task.checkCancellation()
        let source = await episodeSound(of: jobUID)
        try Task.checkCancellation()

        if source.prefersCachedWAV, let wavURL = source.cachedWavURL {
            return try await Self.readWavePCM16k(wavURL: wavURL, startMs: startMs, endMs: endMs)
        }
        guard let mediaURL = source.videoURL else { return nil }
        let pathExists = await BackgroundIO.run { FileManager.default.fileExists(atPath: mediaURL.path) }
        guard pathExists else { return nil }
        try Task.checkCancellation()

        if mediaURL.pathExtension.lowercased() == "wav" {
            let isWav = await BackgroundIO.run { AudioTrackExtractor.isValidWaveFile(at: mediaURL) }
            if isWav {
                return try await Self.readWavePCM16k(wavURL: mediaURL, startMs: startMs, endMs: endMs)
            }
        }
        guard let ffmpegPath = source.ffmpegPath, !ffmpegPath.isEmpty else { return nil }
        let canExec = await BackgroundIO.run { FileManager.default.isExecutableFile(atPath: ffmpegPath) }
        guard canExec else { return nil }

        return try await ZGMFXMediaWork.extractPCM(
            ffmpegPath: ffmpegPath,
            mediaURL: mediaURL,
            audioTrackIndex: source.audioTrackIndex,
            startMs: startMs,
            endMs: endMs
        )
    }

    @concurrent
    static func readWavePCM16k(wavURL: URL, startMs: Int?, endMs: Int?) async throws -> [Float] {
        try Task.checkCancellation()
        let totalSec = AudioTrackExtractor.waveDurationSeconds(at: wavURL) ?? 0
        let totalMs = max(1, Int((totalSec * 1_000.0).rounded()))
        let windowStart = max(0, startMs ?? 0)
        let windowEnd = max(windowStart + 1, min(totalMs, endMs ?? totalMs))
        let read = try AudioWaveformExtractor.readCachedWAVSamples(
            wavURL: wavURL,
            windowStartMs: windowStart,
            windowEndMs: windowEnd
        )
        try Task.checkCancellation()
        if read.sampleRate == AcousticThemeFingerprint.sampleRate {
            return read.samples
        }
        return AudioWaveformExtractor.resampleLinear(
            read.samples,
            from: read.sampleRate,
            to: AcousticThemeFingerprint.sampleRate
        )
    }

    /// True if `jobUID` currently has a readable local audio source (cached Stage 1.5 WAV, local WAV, or video + ffmpeg).
    func hasReadableAudio(for jobUID: UUID) async -> Bool {
        let source = await episodeSound(of: jobUID)
        if source.prefersCachedWAV, source.cachedWavURL != nil { return true }
        guard let mediaURL = source.videoURL else { return false }
        return await BackgroundIO.run {
            guard FileManager.default.fileExists(atPath: mediaURL.path) else { return false }
            if mediaURL.pathExtension.lowercased() == "wav", AudioTrackExtractor.isValidWaveFile(at: mediaURL) {
                return true
            }
            if let ffmpeg = source.ffmpegPath, !ffmpeg.isEmpty {
                return FileManager.default.isExecutableFile(atPath: ffmpeg)
            }
            return false
        }
    }

    /// Captures a full `ShowSongAudioSignature` (coarse fingerprint + compact 8 kHz fine-alignment reference)
    /// for one song span inside `jobUID`. Returns `nil` cleanly when episode audio is unavailable or silent.
    func captureSongAudioSignature(
        for jobUID: UUID,
        slot: ThemeSlot,
        linesStartMs: Int,
        linesEndMs: Int,
        preferredChapter: MediaChapter? = nil,
        pcmLoader: (@Sendable (_ startMs: Int, _ endMs: Int) async throws -> [Float]?)? = nil
    ) async -> ShowSongAudioSignature? {
        guard let job = fetchJob(uid: jobUID) else { return nil }
        let episodeDurationMs = durationMs(of: job)

        var captureStartMs = max(0, linesStartMs)
        var captureEndMs = max(captureStartMs, linesEndMs)

        // Include the enclosing OP/ED chapter (e.g. instrumental intro) when it wraps the song's lines cleanly.
        if let chapter = preferredChapter,
           chapter.endMs - chapter.startMs >= 5_000,
           chapter.endMs - chapter.startMs <= 300_000,
           linesStartMs >= chapter.startMs - 2_000,
           linesEndMs <= chapter.endMs + 2_000 {
            captureStartMs = max(0, min(chapter.startMs, linesStartMs))
            captureEndMs = max(chapter.endMs, linesEndMs)
        }

        // Ensure minimum 5 s capture span when audio allows, capped to 5 min.
        if captureEndMs - captureStartMs < 5_000 {
            captureEndMs = captureStartMs + 6_000
        }
        if episodeDurationMs > 0 {
            captureEndMs = min(episodeDurationMs, captureEndMs)
        }
        if captureEndMs - captureStartMs > 300_000 {
            captureEndMs = captureStartMs + 300_000
        }
        guard captureEndMs - captureStartMs >= 3_000 else { return nil }

        let lyricOriginOffsetMs = linesStartMs - captureStartMs

        do {
            let samples: [Float]?
            if let pcmLoader {
                samples = try await pcmLoader(captureStartMs, captureEndMs)
            } else {
                samples = try await decodeEpisodePCM16k(for: jobUID, startMs: captureStartMs, endMs: captureEndMs)
            }
            try Task.checkCancellation()
            guard let samples, samples.count >= AcousticThemeFingerprint.frameLength + 2 * AcousticThemeFingerprint.hopLength else {
                return nil
            }
            return try await ShowSongAudioMatcher.makeSignature(
                slot: slot,
                label: slot.title,
                samples: samples,
                lyricOriginOffsetMs: lyricOriginOffsetMs
            )
        } catch {
            return nil
        }
    }

    /// Resolves the best `(linesStartMs, linesEndMs, chapter)` span for `slot` inside `jobUID`.
    func resolveSongSpan(
        for slot: ThemeSlot,
        source: SaveToSongsSource? = nil,
        in jobUID: UUID,
        template: SeasonThemeTemplate? = nil
    ) -> (linesStartMs: Int, linesEndMs: Int, chapter: MediaChapter?)? {
        guard let job = fetchJob(uid: jobUID) else { return nil }
        let chapterKind: MediaChapterKind = slot.section == .ed ? .ending : .opening
        let chapter = job.probedChapters.first { $0.kind == chapterKind }

        if let source {
            switch source {
            case .karaokePage:
                let doc = karaokeJobUID == jobUID ? karaokeDocument : zgmfxStore.loadKaraokeState(jobUID: jobUID)?.document
                if let lines = doc?.lines, !lines.isEmpty,
                   let first = lines.map(\.startMs).min(), let last = lines.map(\.endMs).max(), last > first {
                    return (first, last, chapter)
                }
            case .songBlock(let blockID):
                if let block = karaokeSong(blockID, of: jobUID) {
                    let start = SeasonThemeTemplateEngine.start(of: block)
                    let end = max(start + 1_000, block.endMs)
                    return (start, end, chapter)
                }
            case .subReview:
                break
            }
        }

        // Tagged cues in this episode for the slot's section.
        let cues = fetchCues(for: jobUID).filter { !$0.isNoise && !$0.isSign }
        let tagged = cues.filter { $0.song.section == slot.section && $0.endMs > $0.startMs }
        if let first = tagged.map(\.startMs).min(), let last = tagged.map(\.endMs).max(), last > first {
            return (first, last, chapter)
        }

        // Lyric match against saved template when adding audio later from an episode.
        if let template, !template.lines.isEmpty {
            let nonSign = cues.map {
                SeasonThemeCue(
                    id: $0.uid, startMs: $0.startMs, endMs: $0.endMs, text: $0.editedText,
                    secondaryText: $0.secondaryText, isDualSpeaker: $0.isDualSpeaker,
                    honorificsJSON: $0.sttHonorificsJSON, song: $0.song,
                    zone: ZoneKind(rawValue: $0.zoneRaw) ?? .bottom, isItalic: $0.isItalic,
                    bounds: $0.typesetBounds, locks: $0.cueLocks
                )
            }
            if let anchor = SeasonThemeTemplateEngine.anchor(of: template, in: nonSign, durationMs: durationMs(of: job)) {
                return (anchor.startMs, anchor.startMs + max(5_000, template.durationMs), chapter)
            }
        }

        // Matching Song Block on this episode.
        if let block = karaokeSongs(of: jobUID).first(where: { ThemeSlot.parse(label: $0.name) == slot || $0.section == slot.section }) {
            let start = SeasonThemeTemplateEngine.start(of: block)
            let end = max(start + 1_000, block.endMs)
            return (start, end, chapter)
        }

        // Matching OP/ED chapter.
        if let chapter, chapter.endMs > chapter.startMs {
            return (chapter.startMs, chapter.endMs, chapter)
        }

        // Short standalone clip (5 s–5 min).
        let dur = durationMs(of: job)
        if dur >= 5_000 && dur <= 300_000 {
            return (0, dur, nil)
        }
        return nil
    }

    /// **Add Audio** from an active episode in **Presets & Glossary → Songs**, reporting via `ActivityCenter`
    /// and committing in one `⌘Z` step.
    @discardableResult
    func addAudioSignatureFromEpisode(
        jobUID: UUID,
        for slot: ThemeSlot,
        in presetUID: UUID,
        undoManager: UndoManager?,
        pcmLoader: (@Sendable (_ startMs: Int, _ endMs: Int) async throws -> [Float]?)? = nil
    ) async -> Bool {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }),
              let job = fetchJob(uid: jobUID)
        else { return false }

        let run = activity("Add Song Audio", page: .presetsGlossary, jobUID: jobUID, step: "Capturing \(slot.title) audio signature…")
        defer { run.finish() }

        let song = showSongCatalogSync(for: preset).songs.first { $0.slot == slot }
        guard let span = resolveSongSpan(for: slot, in: jobUID, template: song?.effectiveTemplate) else {
            run.finish(error: "Could not locate \(slot.title) in \(job.title). Tag the song lines in Sub Review or choose an audio file.")
            return false
        }

        guard let sigRecord = await captureSongAudioSignature(
            for: jobUID,
            slot: slot,
            linesStartMs: span.linesStartMs,
            linesEndMs: span.linesEndMs,
            preferredChapter: span.chapter,
            pcmLoader: pcmLoader
        ) else {
            if !Task.isCancelled {
                run.finish(error: "Could not read audio for \(slot.title) from \(job.title).")
            }
            return false
        }
        guard !Task.isCancelled else { return false }

        return storeShowSongAudioSignature(sigRecord, for: slot, in: presetUID, undoManager: undoManager)
    }

    /// **Add Audio** from a chosen media or audio file in **Presets & Glossary → Songs**, reporting via `ActivityCenter`
    /// and committing in one `⌘Z` step.
    @discardableResult
    func addAudioSignatureFromFile(
        _ fileURL: URL,
        for slot: ThemeSlot,
        in presetUID: UUID,
        undoManager: UndoManager?
    ) async -> Bool {
        guard fetchPresets().contains(where: { $0.uid == presetUID }) else { return false }
        let run = activity("Add Song Audio", page: .presetsGlossary, step: "Analyzing \(fileURL.lastPathComponent)…")
        defer { run.finish() }

        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath
        let section = slot.section

        do {
            let samples: [Float]
            let isDirectWAV = await BackgroundIO.run {
                fileURL.pathExtension.lowercased() == "wav" && AudioTrackExtractor.isValidWaveFile(at: fileURL)
            }

            if isDirectWAV {
                let durSec = await BackgroundIO.run { AudioTrackExtractor.waveDurationSeconds(at: fileURL) ?? 0 }
                guard durSec >= 3.0 && durSec <= 300.0 else {
                    run.finish(error: "Choose an audio clip between 3 seconds and 5 minutes long.")
                    return false
                }
                samples = try await Self.readWavePCM16k(wavURL: fileURL, startMs: nil, endMs: nil)
            } else {
                guard let ffmpegPath, !ffmpegPath.isEmpty else {
                    run.finish(error: ZGMFXError.missingFFmpeg.localizedDescription)
                    return false
                }
                // If the chosen file is a full video with an OP/ED chapter, capture that chapter automatically!
                var sliceStartMs: Int? = nil
                var sliceEndMs: Int? = nil
                if let ffprobePath, !ffprobePath.isEmpty,
                   let probe = try? await MediaProbeService.probe(videoURL: fileURL, ffprobePath: ffprobePath) {
                    let chapterKind: MediaChapterKind = section == .ed ? .ending : .opening
                    let matchingChapter = probe.chapters.first { chapter in
                        let dur = chapter.endMs - chapter.startMs
                        return chapter.kind == chapterKind && dur >= 5_000 && dur <= 300_000
                    }
                    if let ch = matchingChapter {
                        sliceStartMs = ch.startMs
                        sliceEndMs = ch.endMs
                    } else if probe.durationSeconds > 300.0 {
                        run.finish(error: "\(fileURL.lastPathComponent) is longer than 5 minutes and has no \(slot.section == .ed ? "Ending" : "Opening") chapter. Choose a trimmed song audio clip or capture from an episode.")
                        return false
                    }
                }
                samples = try await ZGMFXMediaWork.extractPCM(
                    ffmpegPath: ffmpegPath,
                    mediaURL: fileURL,
                    audioTrackIndex: 0,
                    startMs: sliceStartMs,
                    endMs: sliceEndMs
                )
            }

            try Task.checkCancellation()
            let durationMs = samples.count * 1_000 / AcousticThemeFingerprint.sampleRate
            guard durationMs >= 3_000, durationMs <= 300_000 else {
                run.finish(error: "Audio clip must be between 3 seconds and 5 minutes long.")
                return false
            }

            let sigRecord = try await ShowSongAudioMatcher.makeSignature(
                slot: slot,
                label: slot.title,
                samples: samples,
                lyricOriginOffsetMs: 0
            )
            try Task.checkCancellation()
            return storeShowSongAudioSignature(sigRecord, for: slot, in: presetUID, undoManager: undoManager)
        } catch {
            if !Task.isCancelled && !(error is CancellationError) {
                run.fail(error)
            }
            return false
        }
    }

    /// Commits a captured `ShowSongAudioSignature` into `preset.series` in one `⌘Z` step and mirrors to `zgmfxStore`.
    @discardableResult
    func storeShowSongAudioSignature(
        _ record: ShowSongAudioSignature,
        for slot: ThemeSlot,
        in presetUID: UUID,
        undoManager: UndoManager?
    ) -> Bool {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return false }
        var series = preset.series
        series.setAudioSignatureRecord(record, for: slot)
        inOneUndoStep(undoManager) {
            updatePresetSeries(series, for: presetUID, actionName: "Add \(slot.title) Audio Signature", undoManager: undoManager)
        }
        let store = zgmfxStore
        let coarse = record.signature
        Task {
            _ = await BackgroundIO.run { try? store.mergeSignatures([coarse], presetUID: presetUID) }
        }
        subReviewTools.showSongs.bumpRevision()
        subReviewTools.showSongs.notice = ShowSongStatusNotice(
            text: "Added audio signature for \(slot.title) (\(coarse.durationMs / 1_000) s).",
            isError: false
        )
        return true
    }

    // MARK: - Per-Song Apply Automatically & Master Auto-Apply Switches (Requirement 6)

    /// Toggles the per-song **Apply Automatically** karaoke switch on `slot` in one `⌘Z` step.
    func setShowSongApplyAutomatically(
        _ enabled: Bool,
        for slot: ThemeSlot,
        in presetUID: UUID,
        undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        var series = preset.series
        guard series.applyAutomatically(for: slot) != enabled else { return }
        series.setApplyAutomatically(enabled, for: slot)
        inOneUndoStep(undoManager) {
            updatePresetSeries(
                series,
                for: presetUID,
                actionName: enabled ? "Turn On Apply Automatically for \(slot.title)" : "Turn Off Apply Automatically for \(slot.title)",
                undoManager: undoManager
            )
        }
        subReviewTools.showSongs.bumpRevision()
    }

    /// Toggles the show-level master **Auto-Apply Season OP/ED** switch (`series.appliesThemes`) in one `⌘Z` step.
    func setShowAutoApplySeasonThemes(
        _ enabled: Bool,
        for presetUID: UUID,
        undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        var series = preset.series
        guard series.appliesThemes != enabled else { return }
        series.appliesThemes = enabled
        inOneUndoStep(undoManager) {
            updatePresetSeries(
                series,
                for: presetUID,
                actionName: enabled ? "Turn On Auto-Apply Season OP/ED" : "Turn Off Auto-Apply Season OP/ED",
                undoManager: undoManager
            )
        }
        subReviewTools.showSongs.bumpRevision()
    }

    // MARK: - Background Post-Extraction Detection (Requirements 5, 6 & 7)

    /// Unified post-extraction hook called when extraction finishes for `jobUID`.
    /// - If the show has any saved audio signatures (or saved karaoke songs with `applyAutomatically`), runs the
    ///   off-main audio-first background scan via `ActivityCenter` (never racing with synchronous lyrics-only apply).
    /// - Otherwise falls back to synchronous legacy `autoApplySeasonThemes(to:)` for zero-latency compatibility.
    func handlePostExtractionSongDetection(for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID), let preset = seriesPreset(for: job) else { return }
        let series = preset.series
        let hasAudioSigs = !series.audioSignatures.isEmpty
            || !zgmfxStore.loadSignatures(presetUID: preset.uid).isEmpty
        let hasAutoKaraoke = series.karaokeBundles.contains { series.applyAutomatically(for: $0.slot) }
        if hasAudioSigs || hasAutoKaraoke {
            schedulePostExtractionSongDetection(for: jobUID)
        } else {
            autoApplySeasonThemes(to: jobUID)
        }
    }

    /// Launches a cancellable background post-extraction scan registered in `ActivityCenter`, storing task handles
    /// strictly inside `subReviewTools.showSongs` (never on `AppModel` / `Models.swift`).
    func schedulePostExtractionSongDetection(
        for jobUID: UUID,
        pcmLoader: (@Sendable () async throws -> [Float]?)? = nil
    ) {
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            _ = await self.runPostExtractionSongScan(for: jobUID, scan: id, pcmLoader: pcmLoader, undoManager: self.mainUndoManager)
            self.subReviewTools.showSongs.clearScanTask(id, for: jobUID)
        }
        subReviewTools.showSongs.setScanTask(task, id: id, for: jobUID)
    }

    /// Scans `jobUID` for the active show's saved songs off `@MainActor`:
    /// - Decodes episode audio **AT MOST ONCE** into `AcousticEpisodeIndex`.
    /// - Cooperatively checks task cancellation across decode, indexing, and matching.
    /// - Reports scan progress strictly through `ActivityCenter` (`21j`), with zero progress properties on `AppModel`.
    /// - Enforces the master **Auto-Apply Season OP/ED** × per-song **Apply Automatically** × **Exact/Approximate** matrix.
    /// - Protects locked lines, signs, overlapping dialogue, and manually tagged/timed song spans.
    @discardableResult
    func runPostExtractionSongScan(
        for jobUID: UUID,
        scan id: UUID? = nil,
        pcmLoader: (@Sendable () async throws -> [Float]?)? = nil,
        undoManager: UndoManager? = nil
    ) async -> [ShowSongAutoBanner] {
        guard let job = fetchJob(uid: jobUID), let preset = seriesPreset(for: job) else { return [] }
        let presetUID = preset.uid
        let jobTitle = job.title
        let series = preset.series
        // 21v (S-187): a newer scan or another Show Preset makes everything that this one finds worthless.
        func isCurrent() -> Bool {
            guard !Task.isCancelled, id.map({ subReviewTools.showSongs.isCurrentScan($0, for: jobUID) }) ?? true,
                  let live = fetchJob(uid: jobUID) else { return false }
            return seriesPreset(for: live)?.uid == presetUID
        }

        let catalog = await loadShowSongCatalog(for: preset)
        guard isCurrent() else { return [] }

        // Select candidate songs eligible for this episode (respecting explicit slot choices and excluding source episode).
        let candidates: [ShowSong] = catalog.songs.filter { song in
            guard let tpl = song.effectiveTemplate, !tpl.lines.isEmpty else { return false }
            if tpl.episodeID == jobUID { return false }
            switch themeAssignment(song.slot.section, of: job, in: series) {
            case .none: return false
            case .unknown: return true
            case .slot(let assigned): return assigned == song.slot
            }
        }
        let audioCandidates = candidates.compactMap { song -> (song: ShowSong, sig: ShowSongAudioSignature)? in
            guard let sig = song.fullAudioSignature else { return nil }
            return (song, sig)
        }
        guard !audioCandidates.isEmpty else {
            // No audio signatures on eligible songs; honor existing lyrics-only auto-apply if master gate is ON.
            if series.appliesThemes {
                autoApplySeasonThemes(to: jobUID)
            }
            return []
        }

        let run = activity("Song Detection", page: .sttCompare, jobUID: jobUID, step: "Decoding episode audio…") { [weak self] in
            if let id { self?.subReviewTools.showSongs.cancelScan(id, for: jobUID) }
        }
        defer { run.finish() }

        // Decode episode audio AT MOST ONCE and match all candidate audio signatures off @MainActor!
        let audioMatches: [ThemeSlot: ShowSongAudioMatch]
        do {
            try Task.checkCancellation()
            let samples: [Float]?
            if let pcmLoader {
                samples = try await pcmLoader()
            } else {
                samples = try await decodeEpisodePCM16k(for: jobUID)
            }
            guard isCurrent() else { return [] }
            guard let samples, !samples.isEmpty else {
                // Episode audio unavailable (e.g. offline/video-optional); skip audio scan quietly.
                return []
            }

            run.report("Indexing episode audio…", fraction: 0.25)
            let index = try await AcousticEpisodeIndex.make(samples: samples)
            guard isCurrent() else { return [] }

            var matched: [ThemeSlot: ShowSongAudioMatch] = [:]
            for (offset, item) in audioCandidates.enumerated() {
                guard isCurrent() else { return [] }
                let fraction = 0.30 + 0.65 * (Double(offset) / Double(max(1, audioCandidates.count)))
                run.report("Matching \(item.song.label)…", fraction: fraction)
                if let hit = try await ShowSongAudioMatcher.match(songSignature: item.sig, in: index) {
                    matched[item.song.slot] = hit
                }
            }
            audioMatches = matched
        } catch is CancellationError {
            return []
        } catch {
            if isCurrent() {
                run.fail(error)
            }
            return []
        }

        guard isCurrent(), !run.stopped else { return [] }
        run.report("Checking matches…", fraction: 0.96)

        // Pick best matched song per section (.op, .ed).
        var bestBySection: [(song: ShowSong, match: ShowSongAudioMatch)] = []
        for section in [SongSection.op, .ed] {
            let sectionMatches = audioCandidates.compactMap { item -> (song: ShowSong, match: ShowSongAudioMatch)? in
                guard item.song.slot.section == section, let hit = audioMatches[item.song.slot] else { return nil }
                return (item.song, hit)
            }
            if let best = sectionMatches.max(by: { lhs, rhs in
                if lhs.match.isHighConfidenceExact != rhs.match.isHighConfidenceExact {
                    return !lhs.match.isHighConfidenceExact
                }
                return lhs.match.confidence < rhs.match.confidence
            }) {
                bestBySection.append(best)
            }
        }
        guard !bestBySection.isEmpty else {
            subReviewTools.showSongs.setBanners([], for: jobUID)
            return []
        }

        // Load episode Song Blocks + current Karaoke state before deciding / applying.
        await loadKaraokeSongs(of: jobUID)
        guard isCurrent(), !run.stopped, let liveJob = fetchJob(uid: jobUID), let livePreset = fetchPresets().first(where: { $0.uid == presetUID }) else {
            return []
        }
        let liveSeries = livePreset.series
        let masterAutoApply = liveSeries.appliesThemes
        let currentCues = fetchCues(for: jobUID)
        let knownWords = knownDialogueWords(for: currentCues, preset: livePreset)
        let currentBlocks = karaokeSongs(of: jobUID)
        let currentKaraoke = (karaokeJobUID == jobUID) ? currentKaraokeState() : zgmfxStore.loadKaraokeState(jobUID: jobUID)

        var toAutoApply: [(song: ShowSong, match: ShowSongAudioMatch, applyKaraoke: Bool)] = []
        var toReview: [ShowSongAutoBanner.ReviewSongItem] = []

        for (song, match) in bestBySection {
            // The choice for this episode may have changed during the scan.
            switch themeAssignment(song.slot.section, of: liveJob, in: liveSeries) {
            case .none: continue
            case .slot(let assigned) where assigned != song.slot: continue
            default: break
            }
            let spanStart = match.matchedSections.map(\.episodeStartMs).min() ?? match.audioStartMs
            let spanEnd = match.matchedSections.map(\.episodeEndMs).max() ?? (spanStart + (song.durationMs > 0 ? song.durationMs : 60_000))
            let span = max(0, spanStart)...max(spanStart, spanEnd)

            // Requirement 7: NEVER touch a song span that the user already tagged or timed by hand!
            if hasManualSongWork(
                for: song.slot.section,
                inSpan: span,
                cues: currentCues,
                songBlocks: currentBlocks,
                karaokeState: currentKaraoke,
                knownWords: knownWords
            ) {
                continue
            }

            if masterAutoApply && match.isHighConfidenceExact {
                // Requirement 6: Karaoke applies automatically ONLY when BOTH master Auto-Apply AND per-song switch are ON.
                let songApplyKaraoke = liveSeries.applyAutomatically(for: song.slot) && song.hasSavedKaraoke
                toAutoApply.append((song, match, songApplyKaraoke))
            } else {
                // Requirement 5: Weak, Approximate, or master Auto-Apply OFF -> non-intrusive Review / Dismiss banner!
                toReview.append(ShowSongAutoBanner.ReviewSongItem(
                    slot: song.slot,
                    label: song.label,
                    title: song.displayTitle,
                    startMs: match.lyricStartMs,
                    confidence: match.confidence,
                    precision: match.precision,
                    matchedSections: match.matchedSectionCount,
                    totalSections: match.totalSections,
                    isPartial: match.isPartialMatch,
                    isExtended: match.isExtendedVersion,
                    audioMatch: match
                ))
            }
        }

        var createdBanners: [ShowSongAutoBanner] = []

        if !toAutoApply.isEmpty {
            let effectiveUndo = undoManager ?? mainUndoManager
            if let appliedBanner = applyAutoDetectedSongs(
                toAutoApply,
                to: liveJob,
                preset: livePreset,
                knownWords: knownWords,
                undoManager: effectiveUndo
            ) {
                createdBanners.append(appliedBanner)
            }
        }

        if !toReview.isEmpty {
            createdBanners.append(ShowSongAutoBanner(
                id: UUID(),
                jobUID: jobUID,
                jobTitle: jobTitle,
                presetUID: presetUID,
                kind: .review(songs: toReview)
            ))
        }

        // Only review banners are set outside the undo step (applied banners are already registered inside inOneUndoStep).
        if !toReview.isEmpty {
            var current = subReviewTools.showSongs.banners[jobUID] ?? []
            current.removeAll { if case .review = $0.kind { true } else { false } }
            current.append(contentsOf: createdBanners.filter { if case .review = $0.kind { true } else { false } })
            subReviewTools.showSongs.setBanners(current, for: jobUID)
        }
        return subReviewTools.showSongs.banners[jobUID] ?? createdBanners
    }

    // MARK: - Manual-Edit Guard (Requirement 7)

    func hasManualSongWork(
        for section: SongSection,
        inSpan span: ClosedRange<Int>,
        cues: [SubtitleCue],
        songBlocks: [ImportedKaraokeBlock],
        karaokeState: ZGMFXKaraokeState?,
        knownWords: Set<String>
    ) -> Bool {
        guard section != .none else { return false }
        let padded = max(0, span.lowerBound - 1_500)...(span.upperBound + 1_500)
        // 1. Any cue already tagged with this OP/ED section.
        if cues.contains(where: { !$0.isNoise && !$0.isSign && $0.song.section == section }) {
            return true
        }
        // 2. Any cue overlapping this span already has syllable-timed karaoke.
        if cues.contains(where: {
            !$0.isNoise && !$0.isSign && $0.karaoke != nil
                && $0.endMs > padded.lowerBound && $0.startMs < padded.upperBound
        }) {
            return true
        }
        // 3. Episode already has a Song Block for this section or overlapping this span.
        if songBlocks.contains(where: { block in
            block.section == section || (block.endMs > padded.lowerBound && block.startMs < padded.upperBound)
        }) {
            return true
        }
        // 4. Karaoke page already has timed lines overlapping this span.
        if let doc = karaokeState?.document,
           doc.lines.contains(where: { $0.endMs > padded.lowerBound && $0.startMs < padded.upperBound }) {
            return true
        }
        // 5. User already manually timed or approved timing on a cue inside this song span
        // (fresh Stage 1/2 extracted cues always have userModifiedTiming == false and userApprovedTiming == false).
        let hasManuallyTimedCue = cues.contains { cue in
            !cue.isNoise && !cue.isSign
                && (cue.userModifiedTiming || cue.userApprovedTiming)
                && cue.endMs > padded.lowerBound && cue.startMs < padded.upperBound
        }
        return hasManuallyTimedCue
    }

    // MARK: - Atomic Auto-Apply, Banner Add Karaoke & Banner Undo

    private func applyAutoDetectedSongs(
        _ items: [(song: ShowSong, match: ShowSongAudioMatch, applyKaraoke: Bool)],
        to job: ExtractionJob,
        preset: ShowPreset,
        knownWords: Set<String>,
        undoManager: UndoManager?
    ) -> ShowSongAutoBanner? {
        guard !items.isEmpty, flushPendingCueEdits() else { return nil }
        let jobUID = job.uid
        let presetUID = preset.uid
        let duration = durationMs(of: job)
        let existingCues = fetchCues(for: jobUID)
        let beforeCueBatch = CueBatchState(job, cues: existingCues, selection: selectedCueUID, chapters: true)
        let beforeCueStates = Dictionary(existingCues.map { ($0.uid, CueEditState($0)) }, uniquingKeysWith: { first, _ in first })
        let beforeBlocks = karaokeSongs(of: jobUID)
        // Drain any queued background state writes before snapshotting pre-apply ZGMFXKaraokeState (matching 21m atomic undo invariant).
        sessionFiles.sync {}
        let beforeKaraokeState: ZGMFXKaraokeState? = (karaokeJobUID == jobUID)
            ? currentKaraokeState()
            : zgmfxStore.loadKaraokeState(jobUID: jobUID)

        let context = container.mainContext
        var appliedItems: [ShowSongAutoBanner.AppliedSongItem] = []
        var pendingKaraoke: [ShowSongPendingKaraoke] = []
        var totalSkippedLocked = 0
        var appliedCueMutation = false
        var firstChangedCue: UUID?
        var blocksToCarry: [ImportedKaraokeBlock] = []
        var latestDocPreview: ShowSongFixPreview?

        for (song, match, applyKaraoke) in items {
            let currentFixCues = fixCues(for: jobUID)
            let preview = ShowSongFixEngine.preview(
                song: song,
                cues: currentFixCues,
                chapters: job.probedChapters,
                durationMs: duration,
                startOffsetMs: 0,
                customStartMs: nil,
                includeKaraoke: applyKaraoke,
                audioMatch: match,
                existingSongBlockNames: Set(karaokeSongs(of: jobUID).map(\.name)),
                splitsMorae: karaokePipeline.splitsMorae,
                isKnownWord: { knownWords.contains($0.lowercased()) }
            )
            totalSkippedLocked += preview.skippedLockedCount
            guard preview.hasChanges else { continue }

            let live = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })

            for removal in preview.removals {
                guard let cue = live[removal.cueID], !cue.isSign, cue.cueLocks.permits(structural: true) else { continue }
                context.delete(cue)
                appliedCueMutation = true
            }
            for correction in preview.corrections {
                guard let cue = live[correction.cueID], !cue.isSign, cue.cueLocks.permits(structural: true) else { continue }
                let line = correction.line
                (cue.startMs, cue.endMs) = (correction.afterStartMs, correction.afterEndMs)
                (cue.editedText, cue.secondaryText, cue.isDualSpeaker) = (line.text, line.secondaryText, line.isDualSpeaker)
                (cue.song, cue.zoneRaw, cue.isItalic) = (line.song, line.zone.rawValue, line.isItalic)
                cue.sttHonorificsJSON = line.honorificsJSON
                cue.typesetBounds = line.bounds
                (cue.flagReasonsRaw, cue.isVerified, cue.isMissingLineProbe, cue.isTextClipped) = ("", true, false, false)
                (cue.hasLowTimingConfidence, cue.timingWarningReason) = (false, nil)
                (cue.userModifiedText, cue.userModifiedTiming) = (true, true)
                if applyKaraoke, let karaoke = correction.karaoke {
                    cue.karaoke = karaoke
                }
                if firstChangedCue == nil { firstChangedCue = cue.uid }
                appliedCueMutation = true
            }
            for addition in preview.additions {
                let line = addition.line
                let cue = SubtitleCue(
                    jobUID: jobUID, index: 0, startMs: addition.startMs, endMs: addition.endMs,
                    engineAText: "", engineBText: "", editedText: line.text
                )
                (cue.secondaryText, cue.isDualSpeaker) = (line.secondaryText, line.isDualSpeaker)
                (cue.song, cue.zoneRaw, cue.isItalic) = (line.song, line.zone.rawValue, line.isItalic)
                cue.sttHonorificsJSON = line.honorificsJSON
                cue.typesetBounds = line.bounds
                (cue.flagReasonsRaw, cue.isVerified, cue.isMissingLineProbe, cue.isTextClipped) = ("", true, false, false)
                (cue.hasLowTimingConfidence, cue.timingWarningReason) = (false, nil)
                (cue.userModifiedText, cue.userModifiedTiming) = (true, true)
                if applyKaraoke, let karaoke = addition.karaoke {
                    cue.karaoke = karaoke
                }
                context.insert(cue)
                if firstChangedCue == nil { firstChangedCue = cue.uid }
                appliedCueMutation = true
            }

            if applyKaraoke {
                if let block = preview.shiftedSongBlock {
                    blocksToCarry.append(block)
                }
                if preview.shiftedDocument != nil {
                    latestDocPreview = preview
                }
            } else if song.hasSavedKaraoke {
                pendingKaraoke.append(ShowSongPendingKaraoke(
                    slot: song.slot,
                    songLabel: song.label,
                    songTitle: song.displayTitle,
                    presetUID: presetUID,
                    audioMatch: match
                ))
            }

            appliedItems.append(ShowSongAutoBanner.AppliedSongItem(
                slot: song.slot,
                label: song.label,
                title: song.displayTitle,
                startMs: preview.effectiveStartMs,
                precision: match.precision,
                appliedKaraoke: applyKaraoke,
                omittedSectionCount: preview.omittedSections.count
            ))
        }

        guard !appliedItems.isEmpty else { return nil }
        if appliedCueMutation {
            reindexCues(for: jobUID)
        }
        lastBatchSkippedLockedCount = totalSkippedLocked

        let afterCueStates = Dictionary(fetchCues(for: jobUID).map { ($0.uid, CueEditState($0)) }, uniquingKeysWith: { first, _ in first })
        let anyAppliedKaraoke = appliedItems.contains(where: \.appliedKaraoke)
        let labels = appliedItems.map(\.label).joined(separator: " and ")
        let actionName = anyAppliedKaraoke ? "Auto-Apply \(labels) with Karaoke" : "Auto-Apply \(labels)"

        var snapshot = ShowSongAppliedUndoSnapshot(
            beforeCues: beforeCueStates.filter { afterCueStates[$0.key] != $0.value },
            afterCues: afterCueStates.filter { beforeCueStates[$0.key] != $0.value },
            appliedKaraoke: anyAppliedKaraoke
        )
        var banner: ShowSongAutoBanner?

        var saved = true
        inOneUndoStep(undoManager) {
            if appliedCueMutation {
                saved = finishCueBatch(beforeCueBatch, name: actionName, manager: undoManager)
            }
            guard saved else { return }

            if !blocksToCarry.isEmpty {
                var updated = beforeBlocks
                for carried in blocksToCarry {
                    updated.removeAll { $0.name == carried.name }
                    updated.append(carried)
                }
                updated.sort { ($0.startMs, $0.name) < ($1.startMs, $1.name) }
                setKaraokeSongs(updated, of: jobUID, name: actionName, undoManager: undoManager)
            }

            var page: (before: ZGMFXKaraokeState?, after: ZGMFXKaraokeState)?
            if let docPreview = latestDocPreview, let shiftedDoc = docPreview.shiftedDocument,
               Self.karaokePageHasRoom(for: shiftedDoc, in: beforeKaraokeState) {
                let currentBlocks = karaokeSongs(of: jobUID)
                let rawJP = shiftedDoc.lines.map(\.japanese).joined(separator: "\n")
                let rawEN = shiftedDoc.lines.map(\.translation).contains(where: { !$0.isEmpty })
                    ? shiftedDoc.lines.map { $0.translation.isEmpty ? KaraokeCueBlock.noTranslation : $0.translation }.joined(separator: "\n")
                    : ""
                let nextState = ZGMFXKaraokeState(
                    rawLyrics: rawJP,
                    rawTranslation: rawEN,
                    requestedCutMode: .tvSize,
                    songStartMs: shiftedDoc.songStartMs,
                    songEndMs: shiftedDoc.songEndMs,
                    renderConfig: docPreview.shiftedRenderConfig ?? beforeKaraokeState?.renderConfig ?? KaraokeRenderConfig(),
                    document: shiftedDoc,
                    importedBlocks: currentBlocks.isEmpty ? beforeKaraokeState?.importedBlocks : currentBlocks,
                    beatGrid: docPreview.shiftedBeatGrid ?? beforeKaraokeState?.beatGrid,
                    cueLinks: beforeKaraokeState?.cueLinks
                )
                if applyEpisodeKaraokeState(nextState, restoring: beforeKaraokeState, for: jobUID, actionName: actionName, undoManager: undoManager) {
                    page = (beforeKaraokeState, karaokeJobUID == jobUID ? currentKaraokeState() : nextState)
                }
            }

            snapshot.recordKaraoke(blocks: beforeBlocks, karaokeSongs(of: jobUID), page: page)
            let applied = ShowSongAutoBanner(
                id: UUID(),
                jobUID: jobUID,
                jobTitle: job.title,
                presetUID: presetUID,
                kind: .applied(
                    songs: appliedItems,
                    pendingKaraoke: pendingKaraoke,
                    skippedLocked: totalSkippedLocked,
                    undoSnapshot: snapshot
                )
            )
            banner = applied
            var updatedBanners = subReviewTools.showSongs.banners[jobUID] ?? []
            updatedBanners.removeAll { if case .applied = $0.kind { true } else { false } }
            updatedBanners.insert(applied, at: 0)
            setShowSongAutoBanners(updatedBanners, for: jobUID, undoManager: undoManager)
            undoManager?.setActionName(actionName)
        }

        if saved {
            subReviewTools.showSongs.bumpRevision()
            return banner
        }
        return nil
    }

    /// 21v (S-187): the Karaoke page has one song at a time. A song found by its sound only goes there when the page is empty or
    /// has the lyrics of the same place in the episode. It always gets its own Song Block, so nothing is lost.
    static func karaokePageHasRoom(for song: KaraokeDocument, in page: ZGMFXKaraokeState?) -> Bool {
        guard let page else { return true }
        guard let lines = page.document?.lines, !lines.isEmpty else {
            return page.rawLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return lines.contains { $0.endMs > song.songStartMs && $0.startMs < song.songEndMs }
    }

    /// One-click **Add Karaoke** action on the post-apply confirmation banner (when per-song `Apply Automatically` was OFF).
    /// Applies saved syllable timings (`leadCs`, `21g` guide/Pop-Off), Song Block, and Karaoke page lines in ONE `⌘Z` step.
    @discardableResult
    func applyBannerKaraoke(
        bannerID: UUID,
        for jobUID: UUID,
        undoManager: UndoManager?
    ) -> Bool {
        guard flushPendingCueEdits(),
              let job = fetchJob(uid: jobUID),
              let existingBanners = subReviewTools.showSongs.banners[jobUID],
              let idx = existingBanners.firstIndex(where: { $0.id == bannerID }),
              case .applied(let appliedSongs, let pendingKaraoke, let skippedLocked, let originalSnapshot) = existingBanners[idx].kind,
              !pendingKaraoke.isEmpty,
              let preset = fetchPresets().first(where: { $0.uid == existingBanners[idx].presetUID })
        else { return false }

        let catalog = showSongCatalogSync(for: preset)
        let existingCues = fetchCues(for: jobUID)
        let preKaraokeCueStates = Dictionary(existingCues.map { ($0.uid, CueEditState($0)) }, uniquingKeysWith: { first, _ in first })
        let knownWords = knownDialogueWords(for: existingCues, preset: preset)
        let beforeCueBatch = CueBatchState(job, cues: existingCues, selection: selectedCueUID, chapters: true)
        let beforeBlocks = karaokeSongs(of: jobUID)
        // Drain any queued background state writes before snapshotting pre-apply ZGMFXKaraokeState.
        sessionFiles.sync {}
        let beforeKaraokeState: ZGMFXKaraokeState? = (karaokeJobUID == jobUID)
            ? currentKaraokeState()
            : zgmfxStore.loadKaraokeState(jobUID: jobUID)

        let context = container.mainContext
        var appliedCueMutation = false
        var blocksToCarry: [ImportedKaraokeBlock] = []
        var latestDocPreview: ShowSongFixPreview?

        for pending in pendingKaraoke {
            guard let song = catalog.songs.first(where: { $0.slot == pending.slot }), song.hasSavedKaraoke else { continue }
            let preview = ShowSongFixEngine.preview(
                song: song,
                cues: fixCues(for: jobUID),
                chapters: job.probedChapters,
                durationMs: durationMs(of: job),
                startOffsetMs: 0,
                customStartMs: nil,
                includeKaraoke: true,
                audioMatch: pending.audioMatch,
                existingSongBlockNames: Set(karaokeSongs(of: jobUID).map(\.name)),
                splitsMorae: karaokePipeline.splitsMorae,
                isKnownWord: { knownWords.contains($0.lowercased()) }
            )
            guard preview.hasChanges else { continue }

            let live = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
            for correction in preview.corrections {
                guard let cue = live[correction.cueID], !cue.isSign, cue.cueLocks.permits(structural: true) else { continue }
                (cue.startMs, cue.endMs) = (correction.afterStartMs, correction.afterEndMs)
                if let karaoke = correction.karaoke { cue.karaoke = karaoke }
                appliedCueMutation = true
            }
            for addition in preview.additions {
                let line = addition.line
                let cue = SubtitleCue(
                    jobUID: jobUID, index: 0, startMs: addition.startMs, endMs: addition.endMs,
                    engineAText: "", engineBText: "", editedText: line.text
                )
                (cue.secondaryText, cue.isDualSpeaker) = (line.secondaryText, line.isDualSpeaker)
                (cue.song, cue.zoneRaw, cue.isItalic) = (line.song, line.zone.rawValue, line.isItalic)
                cue.sttHonorificsJSON = line.honorificsJSON
                cue.typesetBounds = line.bounds
                (cue.flagReasonsRaw, cue.isVerified, cue.isMissingLineProbe, cue.isTextClipped) = ("", true, false, false)
                (cue.hasLowTimingConfidence, cue.timingWarningReason) = (false, nil)
                (cue.userModifiedText, cue.userModifiedTiming) = (true, true)
                if let karaoke = addition.karaoke { cue.karaoke = karaoke }
                context.insert(cue)
                appliedCueMutation = true
            }
            if let block = preview.shiftedSongBlock { blocksToCarry.append(block) }
            if preview.shiftedDocument != nil { latestDocPreview = preview }
        }

        guard appliedCueMutation || !blocksToCarry.isEmpty || latestDocPreview != nil else { return false }
        if appliedCueMutation { reindexCues(for: jobUID) }

        let allNow = Dictionary(fetchCues(for: jobUID).map { ($0.uid, CueEditState($0)) }, uniquingKeysWith: { first, _ in first })
        let updatedSongs = appliedSongs.map { item in
            let addedHere = pendingKaraoke.contains { $0.slot == item.slot }
            return ShowSongAutoBanner.AppliedSongItem(
                slot: item.slot, label: item.label, title: item.title, startMs: item.startMs,
                precision: item.precision, appliedKaraoke: item.appliedKaraoke || addedHere,
                omittedSectionCount: item.omittedSectionCount
            )
        }
        var updatedSnapshot = originalSnapshot
        updatedSnapshot.appliedKaraoke = true
        // Update post-karaoke cue states ONLY for cues that were part of the original apply OR changed by Add Karaoke
        // (never marking untouched episode cues as newly added).
        var mergedBefore = originalSnapshot.beforeCues
        var mergedAfter = originalSnapshot.afterCues
        for (uid, state) in allNow {
            if originalSnapshot.afterCues[uid] != nil {
                mergedAfter[uid] = state
            } else if let preState = preKaraokeCueStates[uid], preState != state {
                if mergedBefore[uid] == nil { mergedBefore[uid] = preState }
                mergedAfter[uid] = state
            } else if preKaraokeCueStates[uid] == nil {
                mergedAfter[uid] = state
            }
        }
        updatedSnapshot.beforeCues = mergedBefore
        updatedSnapshot.afterCues = mergedAfter

        let actionName = "Add \(pendingKaraoke.map(\.songLabel).joined(separator: " and ")) Karaoke"

        var saved = true
        inOneUndoStep(undoManager) {
            if appliedCueMutation {
                saved = finishCueBatch(beforeCueBatch, name: actionName, manager: undoManager)
            }
            guard saved else { return }

            if !blocksToCarry.isEmpty {
                var updated = beforeBlocks
                for carried in blocksToCarry {
                    updated.removeAll { $0.name == carried.name }
                    updated.append(carried)
                }
                updated.sort { ($0.startMs, $0.name) < ($1.startMs, $1.name) }
                setKaraokeSongs(updated, of: jobUID, name: actionName, undoManager: undoManager)
            }

            var page: (before: ZGMFXKaraokeState?, after: ZGMFXKaraokeState)?
            if let docPreview = latestDocPreview, let shiftedDoc = docPreview.shiftedDocument,
               Self.karaokePageHasRoom(for: shiftedDoc, in: beforeKaraokeState) {
                let currentBlocks = karaokeSongs(of: jobUID)
                let rawJP = shiftedDoc.lines.map(\.japanese).joined(separator: "\n")
                let rawEN = shiftedDoc.lines.map(\.translation).contains(where: { !$0.isEmpty })
                    ? shiftedDoc.lines.map { $0.translation.isEmpty ? KaraokeCueBlock.noTranslation : $0.translation }.joined(separator: "\n")
                    : ""
                let nextState = ZGMFXKaraokeState(
                    rawLyrics: rawJP,
                    rawTranslation: rawEN,
                    requestedCutMode: .tvSize,
                    songStartMs: shiftedDoc.songStartMs,
                    songEndMs: shiftedDoc.songEndMs,
                    renderConfig: docPreview.shiftedRenderConfig ?? beforeKaraokeState?.renderConfig ?? KaraokeRenderConfig(),
                    document: shiftedDoc,
                    importedBlocks: currentBlocks.isEmpty ? beforeKaraokeState?.importedBlocks : currentBlocks,
                    beatGrid: docPreview.shiftedBeatGrid ?? beforeKaraokeState?.beatGrid,
                    cueLinks: beforeKaraokeState?.cueLinks
                )
                if applyEpisodeKaraokeState(nextState, restoring: beforeKaraokeState, for: jobUID, actionName: actionName, undoManager: undoManager) {
                    page = (beforeKaraokeState, karaokeJobUID == jobUID ? currentKaraokeState() : nextState)
                }
            }

            updatedSnapshot.recordKaraoke(blocks: beforeBlocks, karaokeSongs(of: jobUID), page: page)
            var nextBanners = existingBanners
            nextBanners[idx] = ShowSongAutoBanner(
                id: existingBanners[idx].id,
                jobUID: jobUID,
                jobTitle: job.title,
                presetUID: preset.uid,
                kind: .applied(
                    songs: updatedSongs,
                    pendingKaraoke: [],
                    skippedLocked: skippedLocked,
                    undoSnapshot: updatedSnapshot
                )
            )
            setShowSongAutoBanners(nextBanners, for: jobUID, undoManager: undoManager)
            undoManager?.setActionName(actionName)
        }

        if saved { subReviewTools.showSongs.bumpRevision() }
        return saved
    }

    /// Direct **Undo** button on the confirmation banner: restores cues, Song Blocks, AND `ZGMFXKaraokeState`
    /// in one atomic `⌘Z` step while keeping any lines the user manually edited since apply.
    @discardableResult
    func undoShowSongBanner(
        bannerID: UUID,
        for jobUID: UUID,
        undoManager: UndoManager?
    ) -> Bool {
        guard flushPendingCueEdits(),
              let job = fetchJob(uid: jobUID),
              let existingBanners = subReviewTools.showSongs.banners[jobUID],
              let idx = existingBanners.firstIndex(where: { $0.id == bannerID }),
              case .applied(let appliedSongs, _, _, let snapshot) = existingBanners[idx].kind
        else { return false }

        let cues = fetchCues(for: jobUID)
        let previousBatch = CueBatchState(job, cues: cues, selection: selectedCueUID, chapters: true)
        let live = Dictionary(cues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        // Drain queued writes and capture current ZGMFXKaraokeState BEFORE setKaraokeSongs so redo restores cleanly.
        sessionFiles.sync {}
        let liveKaraokeState: ZGMFXKaraokeState? = (karaokeJobUID == jobUID)
            ? currentKaraokeState()
            : zgmfxStore.loadKaraokeState(jobUID: jobUID)

        func isAsApplied(_ cue: SubtitleCue) -> Bool {
            guard let state = snapshot.afterCues[cue.uid] else { return false }
            return cue.cueLocks.permits(structural: true) && CueEditState(cue).isUnchanged(from: state)
        }

        for id in snapshot.afterCues.keys where snapshot.beforeCues[id] == nil {
            if let cue = live[id], isAsApplied(cue) { container.mainContext.delete(cue) }
        }
        for (id, state) in snapshot.beforeCues {
            if let cue = live[id] {
                if isAsApplied(cue) {
                    state.install(on: cue)
                } else if !cue.cueLocks.permits(structural: true) {
                    // Preserve pre-apply tie-break ordering on locked cues whose text and timing never changed.
                    cue.index = state.record.index
                }
            } else if snapshot.afterCues[id] == nil {
                container.mainContext.insert(state.makeCue())
            }
        }
        reindexCues(for: jobUID)
        if let selected = selectedCueUID, live[selected] != nil, fetchCue(uid: selected) == nil {
            selectedCueUID = fetchCues(for: jobUID).min { $0.index < $1.index }?.uid
        }

        let actionName = "Undo Applied \(appliedSongs.map(\.label).joined(separator: " and "))"
        var saved = true
        inOneUndoStep(undoManager) {
            saved = finishCueBatch(previousBatch, name: actionName, manager: undoManager)
            guard saved else { return }

            setKaraokeSongs(snapshot.undoing(karaokeSongs(of: jobUID)), of: jobUID, name: actionName, undoManager: undoManager)
            if let page = snapshot.karaokePage, page.isUnchanged(liveKaraokeState) {
                let songs = karaokeSongs(of: jobUID)
                var restored = page.before
                if restored != nil || !songs.isEmpty {
                    restored = restored ?? ZGMFXKaraokeState(rawLyrics: "", songStartMs: 0, songEndMs: 0)
                    restored?.importedBlocks = songs.isEmpty ? nil : songs
                }
                applyEpisodeKaraokeState(
                    restored,
                    restoring: liveKaraokeState,
                    for: jobUID,
                    actionName: actionName,
                    undoManager: undoManager
                )
            }

            var remaining = existingBanners
            remaining.remove(at: idx)
            setShowSongAutoBanners(remaining, for: jobUID, undoManager: undoManager)
            undoManager?.setActionName(actionName)
        }

        if saved { subReviewTools.showSongs.bumpRevision() }
        return saved
    }

    /// **Review** button on a weaker/Approximate/master-OFF banner: switches to the episode and opens **Fix OP/ED**
    /// pre-populated with the exact audio match.
    func reviewShowSongBanner(_ banner: ShowSongAutoBanner, slot: ThemeSlot? = nil) {
        guard case .review(let songs) = banner.kind,
              let target = songs.first(where: { slot == nil || $0.slot == slot }) ?? songs.first
        else { return }
        selectedJobUID = banner.jobUID
        subReviewTools.showSongs.fixSheet = FixOPEDSheetRequest(
            jobUID: banner.jobUID,
            presetUID: banner.presetUID,
            initialSlot: target.slot,
            sourcePage: sidebar ?? .sttCompare,
            initialAudioMatch: target.audioMatch
        )
    }

    func dismissShowSongBanner(bannerID: UUID, for jobUID: UUID) {
        var list = subReviewTools.showSongs.banners[jobUID] ?? []
        list.removeAll { $0.id == bannerID }
        subReviewTools.showSongs.setBanners(list, for: jobUID)
    }

    private func setShowSongAutoBanners(_ banners: [ShowSongAutoBanner], for jobUID: UUID, undoManager: UndoManager?) {
        let previous = subReviewTools.showSongs.banners[jobUID] ?? []
        subReviewTools.showSongs.setBanners(banners, for: jobUID)
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.setShowSongAutoBanners(previous, for: jobUID, undoManager: undoManager)
        }
    }
}

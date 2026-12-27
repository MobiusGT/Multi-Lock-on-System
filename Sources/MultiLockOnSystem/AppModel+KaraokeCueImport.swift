import Foundation
import MultiLockOnSystemKit
import Observation

// MARK: - 20n-QA2 The opening and ending of the episode as lyrics

/// The songs that the lines of the episode on the Karaoke page belong to. Finding them changes nothing.
@MainActor
@Observable
final class KaraokeCueShelf {
    fileprivate(set) var blocks: [KaraokeCueBlock] = []
    /// The song that the lyrics came from.
    fileprivate(set) var imported: KaraokeCueBlock?
    /// Of the song that the next import takes. Nil for the first one.
    var chosenID: String?
    @ObservationIgnored fileprivate var episode: UUID?

    var chosen: KaraokeCueBlock? { blocks.first { $0.id == chosenID } ?? blocks.first }
}

/// Everything that an import changes, for one `⌘Z` step.
private struct KaraokeLyricSheet: Equatable {
    var lyrics: String
    var translation: String
    var startMs: Int
    var endMs: Int
    var imported: KaraokeCueBlock?
}

/// The sound of one song, cut out of the episode, and a folder for its voice. The voice is separated from the music of these
/// 90 seconds and not of the whole episode. Both go away again.
nonisolated struct KaraokeSongSound: Sendable {
    let sound: SyllableSound
    let vocals: URL

    /// A separator needs a moment of music before the first word.
    static let marginMs = 1_000

    /// Nil when the sound can't be cut. Then every line is read on its own, as before.
    @concurrent
    static func make(of window: ClosedRange<Int>, from source: AudioPCMSource) async -> KaraokeSongSound? {
        let wav = source.prefersCachedWAV ? source.cachedWavURL : nil
        guard let file = wav ?? source.videoURL, FileManager.default.fileExists(atPath: file.path), let ffmpeg = source.ffmpegPath, !ffmpeg.isEmpty else { return nil }
        let start = max(0, window.lowerBound - marginMs), end = window.upperBound + marginMs
        let data = await BackgroundIO.run {
            AudioClipPlayerService.extractSnippetWithFFmpeg(ffmpegPath: ffmpeg, videoPath: file.path, audioTrackIndex: wav == nil ? source.audioTrackIndex : 0, startMs: start, endMs: end)
        }
        guard let data, !Task.isCancelled else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "mls-song-\(UUID().uuidString)", directoryHint: .isDirectory)
        let song = KaraokeSongSound(
            sound: SyllableSound(url: folder.appending(path: "song.wav"), offsetMs: start, isTemporary: false), vocals: folder.appending(path: "vocals", directoryHint: .isDirectory)
        )
        do {
            try FileManager.default.createDirectory(at: song.vocals, withIntermediateDirectories: true)
            try data.write(to: song.sound.url, options: .atomic)
            return song
        } catch {
            song.remove()
            return nil
        }
    }

    func remove() { try? FileManager.default.removeItem(at: vocals.deletingLastPathComponent()) }
}

extension KaraokeCueLine {
    @MainActor
    init(_ cue: SubtitleCue) {
        self.init(
            id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText, secondary: cue.secondaryText, heard: cue.sttOriginal, heardRomaji: cue.sttRomanized,
            heardEnglish: cue.sttEnglish, tag: cue.song, isTimed: !cue.karaokeRaw.isEmpty
        )
    }
}

extension AppModel {
    var karaokeCues: KaraokeCueShelf { subReviewTools.songs.cues }

    /// Finds the songs of the episode on the Karaoke page.
    func readKaraokeCues() async {
        let shelf = karaokeCues
        guard let episode = karaokeJobUID else { return (shelf.blocks, shelf.imported, shelf.chosenID, shelf.episode) = ([], nil, nil, nil) }
        if shelf.episode != episode { (shelf.blocks, shelf.imported, shelf.chosenID, shelf.episode) = ([], nil, nil, episode) }
        let lines = fetchCues(for: episode).filter { !$0.isNoise }.map(KaraokeCueLine.init)
        let spans = karaokeSongChapterPresets.filter { $0.endMs > $0.startMs }.map { (section: $0.kind == .opening ? SongSection.op : .ed, range: $0.startMs...$0.endMs) }
        let blocks = await Self.karaokeBlocks(in: lines, spans: spans)
        guard !Task.isCancelled, karaokeJobUID == episode else { return }
        if shelf.blocks != blocks { shelf.blocks = blocks }
        // Lyrics that were imported before a relaunch still belong to their lines.
        if shelf.imported == nil, !karaokeLyricsText.isEmpty { shelf.imported = blocks.first { $0.lyrics == karaokeLyricsText } }
    }

    @concurrent
    private nonisolated static func karaokeBlocks(in lines: [KaraokeCueLine], spans: [(section: SongSection, range: ClosedRange<Int>)]) async -> [KaraokeCueBlock] {
        KaraokeCueImport.blocks(in: lines, spans: spans)
    }

    /// Puts the lines of a song into the lyrics, its translation beside them and its time into the song span, all in one `⌘Z` step.
    func importKaraokeCues(_ block: KaraokeCueBlock, undoManager: UndoManager?) {
        guard !karaokeIsAligning else { return }
        let sheet = KaraokeLyricSheet(lyrics: block.lyrics, translation: block.translations, startMs: block.startMs, endMs: block.endMs, imported: block)
        install(sheet, undoManager: undoManager)
        karaokeErrorMessage = nil
        karaokeStatusMessage = "Imported \(block.rows.count) \(block.rows.count == 1 ? "line" : "lines") of \(block.title) from \(block.lane.title). Click Align & Synthesize to time them."
    }

    private func install(_ sheet: KaraokeLyricSheet, undoManager: UndoManager?) {
        let before = KaraokeLyricSheet(
            lyrics: karaokeLyricsText, translation: karaokeTranslationText, startMs: karaokeSongStartMs, endMs: karaokeSongEndMs, imported: karaokeCues.imported
        )
        guard sheet != before else { return }
        let wasSuspended = isKaraokePersistenceSuspended, episode = karaokeJobUID
        isKaraokePersistenceSuspended = true
        (karaokeLyricsText, karaokeTranslationText) = (sheet.lyrics, sheet.translation)
        setKaraokeSongSpan(startMs: sheet.startMs, endMs: sheet.endMs)
        isKaraokePersistenceSuspended = wasSuspended
        karaokeCues.imported = sheet.imported
        persistKaraokeState()
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            // The lyrics of another episode are on the page.
            guard model.karaokeJobUID == episode else { return }
            model.install(before, undoManager: undoManager)
        }
        undoManager?.setActionName("Import Karaoke Cues")
    }

    /// The lyrics for the worker. Those that came from a line of the episode have its time.
    func linkedKaraokeLyrics() -> (inputs: [WorkerKaraokeLyricInput], rows: [Int: KaraokeCueBlock.Row]) {
        var inputs = Self.karaokeLyricInputs(lyrics: karaokeLyricsText, translations: karaokeTranslationText)
        guard let block = karaokeCues.imported else { return (inputs, [:]) }
        let rows = KaraokeCueImport.link(&inputs, to: block)
        return (inputs, rows)
    }

    // MARK: Back to the episode

    /// The lines of the episode that the synthesized ones came from.
    private var karaokeCueTargets: [UUID: KaraokeLine] {
        guard let document = karaokeDocument, karaokeCues.imported != nil else { return [:] }
        let (inputs, rows) = linkedKaraokeLyrics()
        return document.lines.reduce(into: [:]) { targets, line in
            // Lyrics that changed after the synthesis belong to another line now.
            guard let row = rows[line.sourceIndex], inputs[line.sourceIndex].text == line.text else { return }
            for cue in row.cues { targets[cue] = line }
        }
    }

    /// Whether the lines of the Karaoke page came from the episode.
    var hasKaraokeCueTargets: Bool { karaokeDocument != nil && karaokeCues.imported != nil }

    /// Gives the opening or ending in Sub Review the `\k` times of the Karaoke page, in one `⌘Z` step. Locked lines keep theirs.
    @discardableResult
    func writeKaraokeTimingsToCues(undoManager: UndoManager?) -> CueToolResult {
        let targets = karaokeCueTargets, (tag, style) = newKaraokeLook, splitsMorae = karaokePipeline.splitsMorae
        let found = targets.keys.compactMap { fetchCue(uid: $0) }, open = found.filter { $0.cueLocks.canMutateText && !$0.cueLocks.isTimingLocked }
        let changed = changeCues(Set(open.map(\.uid)), name: "Write Karaoke Timings", undoManager: undoManager) { cue in
            guard !cue.isNoise, !cue.isDualSpeaker, let line = targets[cue.uid], let timed = KaraokeCueImport.karaoke(
                for: cue.editedText, startMs: cue.startMs, endMs: cue.endMs, from: line, tagStyle: cue.karaoke?.tagStyle ?? tag, style: cue.karaoke?.style ?? style, splitsMorae: splitsMorae
            ) else { return }
            cue.karaoke = timed.following(cue.karaoke?.sound ?? knownKaraokeSound(of: cue))
        }.changed
        let result = CueToolResult(changed: changed, skippedLocked: found.count - open.count, leftAlone: open.count - changed)
        lastBatchSkippedLockedCount = result.skippedLocked
        karaokeStatusMessage = result.message("timed in Sub Review", nothing: "No line of the episode to time")
        return result
    }
}

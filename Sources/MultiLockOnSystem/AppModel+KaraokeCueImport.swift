import Foundation
import MultiLockOnSystemKit
import Observation

// MARK: - 20n-QA2 The opening and ending of the episode as lyrics

/// The songs that the lines of the episode on the Karaoke page belong to. Finding them changes nothing.
@MainActor
@Observable
final class KaraokeCueShelf {
    var trackList = KaraokeTrackList()
    fileprivate(set) var blocks: [KaraokeCueBlock] = []
    /// The song that the lyrics came from.
    fileprivate(set) var imported: KaraokeCueBlock?
    /// Of the song that the next import takes. Nil for the first one.
    var chosenID: String?
    @ObservationIgnored fileprivate var episode: UUID?

    var chosen: KaraokeCueBlock? { blocks.first { $0.id == chosenID } ?? blocks.first }
}

/// The sound of one song, cut out of the episode, and a folder for its voice. The voice is separated from the music of these
/// 90 seconds and not of the whole episode. Both go away again.
nonisolated struct KaraokeSongSound: Sendable {
    let sound: SyllableSound
    let vocals: URL

    /// A separator needs a moment of music before the first word.
    static let marginMs = 1_000

    /// A failed cut must never fall back to separating the entire episode.
    @concurrent
    static func make(of window: ClosedRange<Int>, from source: AudioPCMSource) async -> KaraokeSongSound? {
        let wav = source.prefersCachedWAV ? source.cachedWavURL : nil
        guard let file = wav ?? source.videoURL, FileManager.default.fileExists(atPath: file.path) else { return nil }
        let start = max(0, window.lowerBound - marginMs), end = window.upperBound + marginMs
        let folder = FileManager.default.temporaryDirectory.appending(path: "mls-song-\(UUID().uuidString)", directoryHint: .isDirectory)
        let song = KaraokeSongSound(
            sound: SyllableSound(url: folder.appending(path: "song.wav"), offsetMs: start, isTemporary: false), vocals: folder.appending(path: "vocals", directoryHint: .isDirectory)
        )
        do {
            try FileManager.default.createDirectory(at: song.vocals, withIntermediateDirectories: true)
            if let wav, try AudioTrackExtractor.slicePCM16Wave(from: wav, startMs: start, endMs: end, to: song.sound.url) != nil {
                return song
            }
            guard let ffmpeg = source.ffmpegPath, !ffmpeg.isEmpty,
                  let data = await AudioClipPlayerService.snippet(
                      ffmpegPath: ffmpeg, videoPath: file.path, audioTrackIndex: wav == nil ? source.audioTrackIndex : 0,
                      startMs: start, endMs: end
                  ), !Task.isCancelled else {
                song.remove()
                return nil
            }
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

    /// Clears the cue shelf when switching to another episode so async restore and cue scanning never race.
    func resetKaraokeCues(for episode: UUID?) {
        let shelf = karaokeCues
        if shelf.episode != episode {
            (shelf.blocks, shelf.imported, shelf.chosenID, shelf.episode) = ([], nil, nil, episode)
        }
    }

    private func ownedKaraokeCue(_ id: UUID) -> SubtitleCue? {
        guard let episode = karaokeJobUID, karaokeCues.episode == episode,
              let cue = fetchCue(uid: id), cue.jobUID == episode, !cue.isNoise else { return nil }
        return cue
    }

    /// Restores the cue-row link from a saved `ZGMFXKaraokeState` (or rebuilds it from detected episode blocks
    /// when opening an older saved state that has no `cueLinks`).
    func restoreKaraokeCueLinks(from state: ZGMFXKaraokeState) {
        let shelf = karaokeCues
        resetKaraokeCues(for: karaokeJobUID)
        if let saved = state.cueLinks, !saved.isEmpty {
            let links = saved.compactMap { link -> KaraokeCueLink? in
                var filtered = link
                filtered.cues = link.cues.filter { ownedKaraokeCue($0) != nil }
                return filtered.cues.isEmpty ? nil : filtered
            }
            guard !links.isEmpty else { shelf.imported = nil; return }
            let matched = shelf.blocks.first { block in
                !Set(block.rows.flatMap(\.cues)).isDisjoint(with: Set(links.flatMap(\.cues)))
            }
            var restored = KaraokeCueBlock(
                links: links,
                section: matched?.section ?? .none,
                title: matched?.title ?? "Imported Cues"
            )
            // Older snapshots did not record a translation baseline. Adopt the live value
            // without erasing an existing manual translation on the first refresh.
            if !state.rawTranslation.isEmpty, links.contains(where: { $0.translation == nil }) {
                let live = refreshedKaraokeCueBlock(restored)
                for i in links.indices where links[i].translation == nil {
                    restored.rows[i].translation = live.rows[i].translation
                }
            }
            shelf.imported = restored
        } else if !state.rawLyrics.isEmpty, !shelf.blocks.isEmpty {
            shelf.imported = KaraokeCueImport.bestMatchingBlock(forLyrics: state.rawLyrics, in: shelf.blocks)
        } else {
            shelf.imported = nil
        }
    }

    /// Keep the last imported text until it has been applied to the sheet and document together.
    func currentKaraokeCueLinks() -> [KaraokeCueLink]? {
        guard let imported = karaokeCues.imported, !imported.rows.isEmpty else { return nil }
        return imported.cueLinks.map { link in
            var current = link
            let live = link.cues.compactMap { ownedKaraokeCue($0) }
            current.cues = live.map(\.uid)
            current.startMs = live.map(\.startMs).min() ?? link.startMs
            current.endMs = live.map(\.endMs).max() ?? link.endMs
            return current
        }
    }

    func refreshedKaraokeCueBlock(_ block: KaraokeCueBlock) -> KaraokeCueBlock {
        guard let episode = karaokeJobUID, karaokeCues.episode == episode else { return block }
        let ids = Set(block.rows.flatMap(\.cues))
        var live: [UUID: KaraokeCueLine] = [:], translations: [KaraokeCueLine] = []
        for cue in fetchCues(for: episode) where !cue.isNoise {
            if ids.contains(cue.uid) { live[cue.uid] = KaraokeCueLine(cue) }
            if cue.song.section != .none, !cue.song.isKaraoke { translations.append(KaraokeCueLine(cue)) }
        }
        var updated = block
        updated.rows = block.rows.map { row in
            KaraokeCueImport.refreshed(row, from: row.cues.compactMap { live[$0] }, translations: translations)
        }
        return updated
    }

    /// Match against the previous sheet before replacing a single word. A correction can be entirely
    /// different from its old spelling. Blank stanza separators and independent local edits survive.
    func synchronizeKaraokeCues() {
        let shelf = karaokeCues
        guard shelf.episode == karaokeJobUID, karaokeJobUID != nil else { return }
        var list = shelf.trackList
        var updated = false
        for i in list.tracks.indices where i != list.activeIndex {
            guard let links = list.tracks[i].cueLinks, !links.isEmpty else { continue }
            let old = KaraokeCueBlock(links: links)
            let live = refreshedKaraokeCueBlock(old)
            guard old != live else { continue }
            synchronizeLyrics(&list.tracks[i], old: old, live: live, active: false)
            list.tracks[i].cueLinks = live.cueLinks
            updated = true
        }
        if updated {
            shelf.trackList = list
            invalidateExportContext()
            refreshKaraokeRender()
        }
        defer { if updated { persistKaraokeState() } }
        guard let old = shelf.imported else { return }
        let live = refreshedKaraokeCueBlock(old)
        guard old != live else { return }
        shelf.imported = live
        var track = karaokeTrackSnapshot().active
        synchronizeLyrics(&track, old: old, live: live, active: true)
        updated = true
        let suspended = isKaraokePersistenceSuspended
        isKaraokePersistenceSuspended = true
        karaokeLyricsText = track.rawLyrics
        karaokeTranslationText = track.rawTranslation
        if track.document != karaokeDocument { karaokeDocument = track.document }
        isKaraokePersistenceSuspended = suspended
    }

    private func synchronizeLyrics(_ track: inout KaraokeSongTrack, old: KaraokeCueBlock, live: KaraokeCueBlock, active: Bool) {
        let changed = Set(old.rows.indices.filter {
            old.rows[$0].lyric != live.rows[$0].lyric || old.rows[$0].translation != live.rows[$0].translation
        })
        guard !changed.isEmpty else { return }
        let inputs = Self.karaokeLyricInputs(lyrics: track.rawLyrics, translations: track.rawTranslation)
        let matches = KaraokeCueImport.matchRowIndices(lyrics: inputs.map(\.text), rows: old.rows.map(\.lyric))
        var lyrics = track.rawLyrics.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let indices = lyrics.indices.filter { !lyrics[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        var translations = inputs.map { $0.translation.isEmpty ? KaraokeCueBlock.noTranslation : $0.translation }
        var document = track.document
        var lyricChanged = false, translationChanged = false
        for (source, index) in matches where changed.contains(index) {
            let before = old.rows[index], after = live.rows[index]
            let newLyric = before.lyric != after.lyric, newTranslation = before.translation != after.translation
            if newLyric {
                lyrics[indices[source]] = after.lyric
                lyricChanged = true
            }
            if newTranslation {
                translations[source] = after.translation.isEmpty ? KaraokeCueBlock.noTranslation : after.translation
                translationChanged = true
            }
            guard let place = document?.lines.firstIndex(where: {
                $0.sourceIndex == source && ($0.text == before.lyric || $0.text == inputs[source].text)
            }) else { continue }
            if newLyric {
                document?.lines[place].replaceLyric(after.lyric, splitsMorae: karaokePipeline.splitsMorae, timingLocked: timingLocked(after))
                if active, let line = document?.lines[place] {
                    karaokeTimingReview.clearSuspectFlag(forKaraokeLine: line.index)
                    karaokeWarnings.removeAll { $0.hasPrefix("Line \(line.index + 1) (“") }
                }
            }
            if newTranslation { document?.lines[place].translation = after.translation }
        }
        if active, karaokeIsAligning, lyricChanged || translationChanged { cancelKaraokeAlignment() }
        if lyricChanged { track.rawLyrics = lyrics.joined(separator: "\n") }
        if translationChanged {
            track.rawTranslation = translations.allSatisfy { $0 == KaraokeCueBlock.noTranslation } ? "" : translations.joined(separator: "\n")
        }
        if document != track.document { track.document = document }
    }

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
        synchronizeKaraokeCues()
        if let current = shelf.imported {
            // Enrich a link restored from `ZGMFXKaraokeState.cueLinks` with the song's section/title once blocks load.
            if current.section == .none,
               let matched = blocks.first(where: { !Set($0.rows.flatMap(\.cues)).isDisjoint(with: Set(current.rows.flatMap(\.cues))) }) {
                var enriched = current
                enriched.section = matched.section
                enriched.title = matched.title
                shelf.imported = enriched
            }
        } else if !karaokeLyricsText.isEmpty {
            // Older saved states without persisted `cueLinks` rebuild their link using the same resilient matcher.
            shelf.imported = KaraokeCueImport.bestMatchingBlock(forLyrics: karaokeLyricsText, in: blocks)
        }
    }

    @concurrent
    private nonisolated static func karaokeBlocks(in lines: [KaraokeCueLine], spans: [(section: SongSection, range: ClosedRange<Int>)]) async -> [KaraokeCueBlock] {
        KaraokeCueImport.blocks(in: lines, spans: spans)
    }

    /// Puts the lines of a song into the lyrics, its translation beside them and its time into the song span, all in one `⌘Z` step.
    func importKaraokeCues(_ block: KaraokeCueBlock, undoManager: UndoManager?) {
        guard !karaokeIsAligning, let episode = karaokeJobUID else { return }
        resetKaraokeCues(for: episode)
        let live = refreshedKaraokeCueBlock(block)
        guard live.rows.contains(where: { !$0.cues.isEmpty }) else { return }
        var list = karaokeTrackSnapshot()
        let kind: KaraokeSongTrackKind = live.section == .ed ? .ending : live.section == .op ? .opening : .insert
        let ids = Set(live.rows.flatMap(\.cues))
        let available = list.tracks.filter { $0.kind == kind && $0.rawLyrics.isEmpty && $0.document == nil }
        if let match = list.tracks.first(where: {
            $0.kind == kind && !ids.isDisjoint(with: $0.cueLinks?.flatMap(\.cues) ?? [])
        }) {
            list.selection = match.id
        } else if let empty = available.first(where: { $0.id == list.selection }) ?? available.first {
            list.selection = empty.id
        } else if list.isDefault && list.active.rawLyrics.isEmpty && list.active.document == nil {
            list.active.kind = kind
            list.active.label = "\(kind.abbreviation) 1"
        } else {
            list.add(kind)
        }
        var track = list.active
        if track.rawLyrics != live.lyrics {
            track.document = nil
            track.beatGrid = nil
        }
        track.rawLyrics = live.lyrics
        track.rawTranslation = live.translations
        track.songStartMs = live.startMs
        track.songEndMs = live.endMs
        track.cueLinks = live.cueLinks
        list.active = track
        installKaraokeTracks(list, action: "Import Karaoke Cues", undoManager: undoManager)
        karaokeCues.imported = live
        karaokeErrorMessage = nil
        karaokeStatusMessage = "Imported \(live.rows.count) \(live.rows.count == 1 ? "line" : "lines") of \(live.title) from \(live.lane.title). Click Align & Synthesize to time them."
    }

    /// The lyrics for the worker. Those that came from a line of the episode have its current live cue times.
    func linkedKaraokeLyrics(refresh: Bool = true) -> (inputs: [WorkerKaraokeLyricInput], rows: [Int: KaraokeCueBlock.Row]) {
        if refresh { synchronizeKaraokeCues() }
        var inputs = Self.karaokeLyricInputs(lyrics: karaokeLyricsText, translations: karaokeTranslationText)
        guard !inputs.isEmpty else { return (inputs, [:]) }
        let block: KaraokeCueBlock? = {
            if let imported = karaokeCues.imported { return imported }
            let candidateBlocks: [KaraokeCueBlock]
            if !karaokeCues.blocks.isEmpty {
                candidateBlocks = karaokeCues.blocks
            } else if let episode = karaokeJobUID {
                let lines = fetchCues(for: episode).filter { !$0.isNoise }.map(KaraokeCueLine.init)
                let spans = karaokeSongChapterPresets.filter { $0.endMs > $0.startMs }.map {
                    (section: $0.kind == .opening ? SongSection.op : .ed, range: $0.startMs...$0.endMs)
                }
                candidateBlocks = KaraokeCueImport.blocks(in: lines, spans: spans)
            } else {
                candidateBlocks = []
            }
            guard let rebuilt = KaraokeCueImport.bestMatchingBlock(forLyrics: karaokeLyricsText, in: candidateBlocks) else {
                return nil
            }
            karaokeCues.imported = rebuilt
            return rebuilt
        }()
        guard let block else { return (inputs, [:]) }
        let rows = KaraokeCueImport.link(&inputs, to: block).filter { !$0.value.cues.isEmpty }
        return (inputs, rows)
    }

    /// Use the live row at the original source index. A document can belong to a previous import,
    /// so a different sheet must agree on either the lyric or the cue interval.
    func linkedKaraokeRows(for lines: [KaraokeLine]) -> [Int: KaraokeCueBlock.Row] {
        let (inputs, rows) = linkedKaraokeLyrics(refresh: false)
        return linkedKaraokeRows(for: lines, inputs: inputs, rows: rows)
    }

    func linkedKaraokeRows(
        for lines: [KaraokeLine], inputs: [WorkerKaraokeLyricInput], rows: [Int: KaraokeCueBlock.Row]
    ) -> [Int: KaraokeCueBlock.Row] {
        var result: [Int: KaraokeCueBlock.Row] = [:]
        for line in lines {
            guard let row = rows[line.sourceIndex],
                  line.text == inputs[line.sourceIndex].text || line.text == row.lyric ||
                  (line.startMs == row.startMs && line.endMs == row.endMs) else { continue }
            result[line.index] = row
        }
        return result
    }

    func linkedKaraokeRow(for line: KaraokeLine) -> KaraokeCueBlock.Row? {
        linkedKaraokeRows(for: [line])[line.index]
    }

    /// Live non-noise episode cues linked to `line`.
    func linkedKaraokeCues(for line: KaraokeLine) -> [SubtitleCue] {
        guard let row = linkedKaraokeRow(for: line) else { return [] }
        return row.cues.compactMap { ownedKaraokeCue($0) }
    }

    /// Precomputes linked and timing-locked status for every line in `document` in a single pass
    /// so `KaraokeView`'s `ForEach` never repeats cue matching per row.
    func karaokeLineLinkStates(for document: KaraokeDocument) -> [Int: (isLinked: Bool, isTimingLocked: Bool)] {
        let rows = linkedKaraokeRows(for: document.lines)
        guard !rows.isEmpty else { return [:] }
        var states: [Int: (isLinked: Bool, isTimingLocked: Bool)] = [:]
        for line in document.lines {
            guard let row = rows[line.index] else { continue }
            let cues = row.cues.compactMap { ownedKaraokeCue($0) }
            let locked = cues.contains { $0.cueLocks.isTimingLocked }
            states[line.index] = (isLinked: true, isTimingLocked: locked)
        }
        return states
    }

    func isKaraokeLineLinked(_ index: Int) -> Bool {
        guard let line = karaokeLine(withIndex: index) else { return false }
        return linkedKaraokeRow(for: line) != nil
    }

    func isKaraokeLineTimingLocked(_ index: Int) -> Bool {
        guard let line = karaokeLine(withIndex: index) else { return false }
        return linkedKaraokeCues(for: line).contains { $0.cueLocks.isTimingLocked }
    }

    /// Returns the sung bounds `(startMs, endMs)` strictly inside `line` when lead or tail silence can be trimmed,
    /// or nil when the line has no timed syllables or already fits its sung part tightly.
    nonisolated static func karaokeVocalSpan(of line: KaraokeLine) -> (startMs: Int, endMs: Int)? {
        let resolved = KaraokeEngine.resolvedTiming(for: line)
        let sungCs = resolved.durations.reduce(0, +)
        guard sungCs > 0 else { return nil }
        let startMs = line.startMs + resolved.leadCs * 10
        let endMs = min(line.endMs, max(startMs + 10, startMs + sungCs * 10))
        guard endMs > startMs else { return nil }
        guard resolved.leadCs > 0 || abs(line.endMs - endMs) >= 10 || abs(line.startMs - startMs) >= 10 else {
            return nil
        }
        return (startMs, endMs)
    }

    /// 20n-QA5 (S-161): The only action that moves a linked line's start and end to its sung part.
    /// Updates the karaoke line and any linked episode cues together in one `⌘Z` step; never mutates a line
    /// whose linked cue has locked timing.
    @discardableResult
    func fitKaraokeLineToVocals(_ index: Int, undoManager: UndoManager?) -> Bool {
        guard !karaokeIsAligning, subReviewTools.activity == nil else { return false }
        guard let line = karaokeLine(withIndex: index),
              let span = Self.karaokeVocalSpan(of: line)
        else { return false }
        let cues = linkedKaraokeCues(for: line)
        let lockedCount = cues.count { $0.cueLocks.isTimingLocked }
        if lockedCount > 0 {
            lastBatchSkippedLockedCount = lockedCount
            karaokeStatusMessage = "Timing is locked for this line in Sub Review."
            return false
        }

        let resolved = KaraokeEngine.resolvedTiming(for: line)
        var updated = line
        updated.startMs = span.startMs
        updated.endMs = span.endMs
        updated.leadCs = nil
        for k in updated.syllables.indices {
            updated.syllables[k].durationCs = resolved.durations[k]
        }

        let actionName = "Fit Line to Vocals"
        let needsGroup = undoManager.map { !$0.groupsByEvent && $0.groupingLevel == 0 } ?? false
        if needsGroup { undoManager?.beginUndoGrouping() }

        if !cues.isEmpty {
            let cueIDs = Set(cues.map(\.uid))
            let timeline = cues.first.map { episodeFrames(of: $0.jobUID).timeline } ?? VideoFrameTimeline()
            _ = changeCues(cueIDs, name: actionName, respectsTextLock: false, undoManager: undoManager) { cue in
                guard self.ownedKaraokeCue(cue.uid) === cue, !cue.cueLocks.isTimingLocked else { return }
                cue.setTimes(span.startMs...span.endMs, in: timeline, movesSyllables: false)
            }
        }
        replaceKaraokeLines([updated], actionName: actionName, undoManager: undoManager)
        karaokeTimingReview.clearSuspectFlag(forKaraokeLine: index)
        karaokeTimingReview.clearSuspectFlags(forCues: Set(cues.map(\.uid)))
        undoManager?.setActionName(actionName)
        if needsGroup { undoManager?.endUndoGrouping() }
        karaokeStatusMessage = "Fitted line #\(line.index + 1) to its sung vocals."
        return true
    }

    // MARK: Back to the episode

    /// The lines of the episode that the synthesized ones came from.
    var karaokeCueTargets: [UUID: KaraokeLine] {
        guard let document = karaokeDocument else { return [:] }
        let rows = linkedKaraokeRows(for: document.lines)
        guard !rows.isEmpty else { return [:] }
        return document.lines.reduce(into: [:]) { targets, line in
            guard let row = rows[line.index] else { return }
            for cue in row.cues { targets[cue] = line }
        }
    }

    /// Whether the lines of the Karaoke page came from the episode.
    var hasKaraokeCueTargets: Bool { !karaokeCueTargets.isEmpty }

    /// Gives the opening or ending in Sub Review the `\k` times of the Karaoke page, in one `⌘Z` step. Locked lines keep theirs.
    @discardableResult
    func writeKaraokeTimingsToCues(undoManager: UndoManager?) -> CueToolResult {
        let targets = karaokeCueTargets, (tag, style) = newKaraokeLook, splitsMorae = karaokePipeline.splitsMorae
        let found = targets.keys.compactMap { ownedKaraokeCue($0) }, open = found.filter { $0.cueLocks.canMutateText && !$0.cueLocks.isTimingLocked }
        let changed = changeCues(Set(open.map(\.uid)), name: "Write Karaoke Timings", undoManager: undoManager) { cue in
            guard self.ownedKaraokeCue(cue.uid) === cue, cue.cueLocks.canMutateText, !cue.cueLocks.isTimingLocked,
                  !cue.isDualSpeaker, let line = targets[cue.uid], let timed = KaraokeCueImport.karaoke(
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

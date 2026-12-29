import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@MainActor
struct Milestone20tAppTests {
    @Test func playheadUsesAbsoluteFilmTimeAndDoesNotWrap() async throws {
        let frames = Array(repeating: KaraokeBackdropFilm.Frame(image: nil, place: .zero), count: 4)
        let film = KaraokeBackdropFilm(frames: frames, frameMs: 50, filmStartMs: 12_000)
        #expect(film.playbackPlace(atMs: 11_000) == 0)
        #expect(film.playbackPlace(atMs: 12_049) == 0)
        #expect(film.playbackPlace(atMs: 12_050) == 1)
        #expect(film.playbackPlace(atMs: 12_149) == 2)
        #expect(film.playbackPlace(atMs: 13_000) == 3)
        #expect(film.place(atMs: 200) == 0)
        let line = KaraokeLine(index: 0, startMs: 12_000, endMs: 13_000, text: "hi", romaji: "hi",
                               syllables: [.init(text: "hi", romaji: "hi", durationCs: 100)])
        let song = try #require(KaraokeSongLoop(document: KaraokeDocument(lines: [line]), selected: 0, config: .init()))
        let draft = try #require(try await KaraokeBackdropFilm.film(.song(song), quality: .draft))
        #expect(draft.filmStartMs == song.times.lowerBound)
        #expect(draft.playbackPlace(atMs: draft.filmStartMs + draft.frameMs) == 1)
        #expect(LayoutMetric.karaokeStageReserve == 240)
        #expect(LayoutMetric.karaokeCompactStageHeight > 560)
    }

    @Test func trackActionsAndEmptySelectionPersist() throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo
        defer { studio.close() }
        model.karaokeJobUID = studio.job.uid
        model.karaokeLyricsText = "morning"
        model.karaokeTranslationText = "daybreak"
        model.karaokeBeatGrid = .init(bpm: 125)
        model.karaokeCutMode = .fullSize
        model.setKaraokeSongSpan(startMs: 50, endMs: 4_500)
        model.karaokeRenderConfig.animation = KaraokeAnimationPreset.combos[2].animation
        let original = model.currentKaraokeState()
        let keys = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        #expect(keys["tracks"] == nil && keys["activeTrackID"] == nil)
        model.addKaraokeTrack(.ending, undoManager: undo)
        #expect(model.karaokeLyricsText.isEmpty && model.karaokeBeatGrid == nil)
        let saved = try #require(model.zgmfxStore.loadKaraokeState(jobUID: studio.job.uid))
        #expect(saved.tracks?.first?.rawLyrics == "morning" && saved.activeTrackID == saved.tracks?.last?.id)
        undo.undo()
        #expect(model.currentKaraokeState() == original)
        undo.redo()
        model.renameKaraokeTrack("Finale", undoManager: undo)
        undo.undo()
        #expect(model.karaokeCues.trackList.active.label == "ED 1")
        undo.redo()
        #expect(model.karaokeCues.trackList.active.label == "Finale")
        model.duplicateKaraokeTrack(undoManager: undo)
        #expect(Set(model.karaokeCues.trackList.tracks.map(\.id)).count == 3)
        undo.undo()
        #expect(model.karaokeCues.trackList.tracks.count == 2)
        undo.redo()
        model.deleteKaraokeTrack(undoManager: undo)
        undo.undo()
        #expect(model.karaokeCues.trackList.tracks.count == 3)
        model.selectKaraokeTrack(try #require(saved.tracks?.first?.id))
        #expect(model.karaokeLyricsText == "morning" && model.karaokeTranslationText == "daybreak")
        #expect(model.karaokeBeatGrid == original.beatGrid && model.karaokeCutMode == .fullSize)
        #expect(model.karaokeRenderConfig == original.renderConfig && model.karaokeSongEndMs == 4_500)
    }

    @Test func importedSongsStayIndependentInArchivesVideoAndMergedASS() async throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        model.karaokeJobUID = studio.job.uid
        for cue in studio.cues { cue.karaoke = nil }
        for cue in studio.cues.suffix(2) { cue.song = SongTag(section: .ed, isKaraoke: true) }
        try studio.container.mainContext.save()
        await model.readKaraokeCues()
        let op = try #require(model.karaokeCues.blocks.first { $0.section == .op })
        let ed = try #require(model.karaokeCues.blocks.first { $0.section == .ed })
        func synthesize(_ text: String, _ start: Int, _ font: String) {
            model.karaokeRenderConfig.romajiFontName = font
            let line = KaraokeLine(index: 0, startMs: start, endMs: start + 1_000, text: text, romaji: text,
                                   syllables: [.init(text: text, romaji: text, durationCs: 100)])
            model.applyKaraokeDocument(KaraokeDocument(lines: [line]), mediaPath: nil)
        }
        model.importKaraokeCues(op, undoManager: nil)
        synthesize(op.rows[0].lyric, op.startMs, "Arial")
        model.karaokeRenderConfig.highlightColorHex = "#FF1100"
        model.importKaraokeCues(ed, undoManager: studio.undo)
        #expect(model.karaokeDocument == nil && model.karaokeLyricsText == ed.lyrics)
        studio.undo.undo()
        #expect(model.karaokeLyricsText == op.lyrics && model.karaokeDocument != nil)
        studio.undo.redo()
        synthesize(ed.rows[0].lyric, ed.startMs, "Helvetica")
        model.karaokeRenderConfig.layout = .verticalLeft
        model.addKaraokeTrack(.insert, undoManager: nil)
        model.karaokeLyricsText = "interlude"
        synthesize("interlude", 30_000, "Menlo")
        model.karaokeRenderConfig.tagStyle = .kf
        model.updateCueText(uid: studio.cues[0].uid, newText: "aozora")
        model.flushPendingCueEdits()
        #expect(model.karaokeLyricsText == "interlude")
        let state = model.currentKaraokeState()
        let tracks = try #require(state.tracks)
        #expect(tracks.map(\.kind) == [.opening, .ending, .insert])
        #expect(tracks.first?.document?.lines.first?.text == "aozora")
        #expect(tracks[1].renderConfig.layout == .verticalLeft && tracks[2].renderConfig.tagStyle == .kf)
        let date = Date(timeIntervalSince1970: 1_000)
        let bundle = ZGMFXBundle(manifest: .init(episodeID: studio.job.uid, showID: nil, createdAt: date, updatedAt: date,
                                                sourceMediaFingerprint: nil, appVersion: "1.3.0"), karaoke: state)
        let url = studio.folder.appending(path: "Songs.zgmfx")
        try bundle.write(to: url)
        let decoded = try #require(try ZGMFXBundle.read(from: url).karaoke)
        #expect(decoded == state)
        model.applyKaraokeState(decoded)
        model.selectKaraokeTrack(tracks[0].id)
        #expect(model.karaokeLyricsText.hasPrefix("aozora") && model.karaokeRenderConfig.highlightColorHex == "#FF1100")
        model.addKaraokeTrack(.insert, undoManager: nil)
        await model.karaokeRenderTask?.value
        let snapshot = try #require(model.karaokeMergeSnapshot())
        #expect(snapshot.lineCount == 3)
        var sources = studio.cues.map(ExportableSubtitleCue.init(record:))
        for i in [0, 2] { sources[i].startMs += 60_000; sources[i].endMs += 60_000 }
        let options = await snapshot.including(in: .init(), cues: sources)
        #expect(options.commentedKaraokeCueUIDs == [studio.cues[0].uid, studio.cues[2].uid])
        let merged = ASSExporter.render(sources, options: options)
        #expect(merged.split(separator: "\n").filter { $0.hasPrefix("Comment: 0,") }.count == 2)
        let overlay = try #require(await LineSubtitle(cue: sources[0], options: options).script())
        for script in [model.karaokePreviewScript, merged, overlay] {
            for style in ["OP1-Romaji,Arial", "ED1-Romaji,Helvetica", "Insert1-Romaji,Menlo"] {
                #expect(script.contains("Style: Karaoke-" + style))
            }
        }
    }
}

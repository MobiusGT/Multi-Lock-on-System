import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@MainActor
struct Milestone20rAppTests {
    private func load(_ studio: Studio) async throws {
        let model = studio.model
        model.karaokeJobUID = studio.job.uid
        await model.readKaraokeCues()
        model.importKaraokeCues(try #require(model.karaokeCues.blocks.first), undoManager: nil)
        let lines = studio.cues.enumerated().map { index, cue in
            KaraokeLine(index: index, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText, romaji: cue.editedText,
                        syllables: [.init(text: cue.editedText, romaji: cue.editedText, durationCs: 173)],
                        timingSource: .aligned, leadCs: 7)
        }
        model.applyKaraokeDocument(KaraokeDocument(lines: lines), mediaPath: nil)
    }

    @Test func correctedMMSRequestKeepsCueWindow() async throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        try await load(studio)
        let cue = studio.cues[0]
        cue.editedText = #"{\an8}tsumetai kaze ga fuku"#
        let (inputs, rows) = model.linkedKaraokeLyrics()
        #expect(inputs[0].text == "tsumetai kaze ga fuku")
        let row = try #require(rows[0])
        #expect(row.cues == [cue.uid])
        let line = try #require(model.karaokeDocument?.lines.first)
        let request = SyllableRequest.songLine(line, row: row)
        #expect(request.hasCue && request.startMs == cue.startMs && request.endMs == cue.endMs)
        #expect(request.syllables == ["tsu", "me", "ta", "i", "ka", "ze", "ga", "fu", "ku"])
        #expect(line.timingSource == .estimated && line.leadCs == nil)
    }

    @Test func editAndRestorePreserveIndependentChanges() async throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        try await load(studio)
        let previous = try #require(model.karaokeDocument)
        model.karaokeLyricsText = model.karaokeLyricsText.replacing(Studio.lyrics[2], with: "my own words")
        let cue = studio.cues[0]
        model.updateCueText(uid: cue.uid, newText: "aozora")
        model.flushPendingCueEdits()
        #expect(model.karaokeLyricsText.hasPrefix("aozora\n"))
        #expect(model.karaokeDocument?.lines[0].romaji == "aozora")
        #expect(model.karaokeCues.imported?.rows.first?.lyric == "aozora")
        model.updateCueSecondaryText(uid: cue.uid, newText: "Blue skies")
        model.flushPendingCueEdits()
        #expect(model.karaokeTranslationText == "Blue skies\n–\n–\n–")
        #expect(model.karaokeDocument?.lines.first?.translation == "Blue skies")
        let state = model.currentKaraokeState()
        cue.editedText = "shiroi kumo"
        model.applyKaraokeState(state)
        await model.readKaraokeCues()
        let doc = try #require(model.karaokeDocument)
        #expect(doc.lines[0].text == "shiroi kumo")
        #expect(model.linkedKaraokeRow(for: doc.lines[0])?.cues == [cue.uid])
        #expect(model.karaokeLyricsText.contains("my own words"))
        #expect(doc.lines.dropFirst() == previous.lines.dropFirst())
    }

    @Test func pairedTranslationAndLockedTimingSurviveTabReturn() async throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        let cue = studio.cues[0]
        let translation = SubtitleCue(jobUID: studio.job.uid, index: 5, startMs: cue.startMs, endMs: cue.endMs,
                                      engineAText: "", engineBText: "", editedText: "The clouds are here")
        translation.song = SongTag(section: .op, isKaraoke: false)
        studio.container.mainContext.insert(translation)
        try await load(studio)
        cue.cueLocks = .timing
        cue.editedText = "haru no ame"
        model.prepareKaraokeWorkspace()
        let changed = try #require(model.karaokeDocument?.lines.first)
        #expect(changed.text == "haru no ame")
        #expect(changed.syllables.map(\.durationCs) == [173])
        #expect(changed.leadCs == 7 && changed.timingSource == .aligned)
        #expect(model.isKaraokeLineTimingLocked(0))
        studio.step { model.updateCueText(uid: translation.uid, newText: "Soft spring rain", undoManager: studio.undo) }
        model.flushPendingCueEdits()
        #expect(model.karaokeTranslationText.hasPrefix("Soft spring rain\n"))
        #expect(model.karaokeDocument?.lines.first?.translation == "Soft spring rain")
        #expect(model.karaokeDocument?.lines.first?.syllables == changed.syllables)
        studio.undo.undo()
        #expect(model.karaokeDocument?.lines.first?.translation == "The clouds are here")
        #expect(model.karaokeCues.imported?.rows.first?.cues == [cue.uid])
    }

    @Test func linkedSourcesAndHalfOpenOverlapInPreview() async throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        try await load(studio)
        model.karaokeDocument?.lines.removeLast(3)
        let snapshot = try #require(model.karaokeMergeSnapshot())
        var source = ExportableSubtitleCue(record: studio.cues[0])
        source.startMs = 12_000
        source.endMs = 13_000
        #expect(snapshot.covers(source))
        var adjacent = source
        adjacent.cueID = UUID()
        #expect(!snapshot.covers(adjacent))
        let options = await snapshot.including(in: .init(), cues: [source, adjacent])
        #expect(options.commentedKaraokeCueUIDs == [studio.cues[0].uid])
        let preview = await LineSubtitle(cue: source, options: options).script()
        let script = try #require(preview)
        #expect(script.contains("Karaoke-Romaji"))
        #expect(!script.split(separator: "\n").contains { $0.hasPrefix("Dialogue:") && $0.contains("0:00:13.00") })
    }

    @Test func mergedExportCommentsOnlyCoveredSources() async throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        let cue = studio.cues[0]
        cue.karaoke = nil
        cue.sttSpeakerLabel = "Singer"
        try await load(studio)
        model.karaokeDocument?.lines.removeLast(3)
        var context = model.jobExportContext(studio.job, preset: nil)
        context.karaoke = model.karaokeMergeSnapshot()
        context.options.includeReviewMetadata = true
        var cues = studio.cues.map(ExportableSubtitleCue.init(record:))
        cues[1].startMs = cue.startMs
        cues[1].karaoke = nil
        cues[2].startMs = cue.startMs
        cues[2].song = SongTag()
        cues[2].karaoke = nil
        context.table.cues = cues
        let plain = try await context.preflight(style: .default, cleanup: .init(), includeASS: true, injectTemplates: false)
        #expect(plain.renderedASS == ASSExporter.render(cues, options: context.options))
        let merged = try await context.preflight(style: .default, cleanup: .init(), includeASS: true, injectTemplates: false, includeKaraoke: true)
        let script = try #require(merged.renderedASS)
        let dialogue = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(script.contains("Comment: 0,0:00:10.00,0:00:12.00,Opening Karaoke,Singer,0,0,0,,kumo wo tatakeba"))
        #expect(!dialogue.contains { $0.contains(",Opening Karaoke,") })
        #expect(dialogue.contains { $0.contains("Karaoke-Romaji") })
        #expect(dialogue.contains { $0.contains(Studio.lyrics[2]) })
        #expect(dialogue.contains { $0.contains("0:00:19.00") })
        let metadata = try #require(try ASSReviewMetadata.read(script))
        #expect(metadata.records.contains { $0.cue.cueID == cue.uid && $0.dialogueIndices.isEmpty })
    }
}

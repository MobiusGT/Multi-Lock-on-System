import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// Two episodes of a show with sung lines, in a store of their own and without a window. All lyrics are written for these tests (CC0).
@MainActor
private final class Studio {
    let container: ModelContainer
    let model: AppModel
    let undo = UndoManager()
    let job = ExtractionJob(title: "Episode 1", sourcePath: "", status: .completed)
    let next = ExtractionJob(title: "Episode 2", sourcePath: "", status: .completed)
    private(set) var cues: [SubtitleCue] = []
    let folder = FileManager.default.temporaryDirectory.appending(path: "mls-19d3b-\(UUID().uuidString)", directoryHint: .isDirectory)

    static let lyrics = ["kumo wo tatakeba", "neko ga warau yo", "ame no naka de", "odoru bokura wa"]

    init() throws {
        container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: folder)
        let context = container.mainContext, preset = ShowPreset(name: "Clouds")
        context.insert(preset)
        for (job, offset) in [(job, 0), (next, 60_000)] {
            (job.presetUID, job.presetName, job.durationSeconds, job.videoWidth, job.videoHeight) = (preset.uid, preset.name, 1_400, 1_280, 720)
            context.insert(job)
            for (place, text) in Self.lyrics.enumerated() {
                let start = 10_000 + offset + place * 3_000
                let cue = SubtitleCue(jobUID: job.uid, index: place + 1, startMs: start, endMs: start + 2_000 + place * 200, engineAText: text, engineBText: "", editedText: text)
                cue.song = SongTag(section: .op, isKaraoke: true)
                context.insert(cue)
                if offset == 0 { cues.append(cue) }
            }
        }
        try context.save()
        undo.groupsByEvent = false
        model.selectedJobUID = job.uid
        model.selectedCueUID = cues[0].uid
        model.spaceSyllablesEvenly(in: Set(cues.map(\.uid)))
    }

    var shelf: KaraokeSongShelf { model.subReviewTools.songs }
    var songs: [ImportedKaraokeBlock] { model.karaokeSongs(of: job.uid) }

    /// One click.
    func step<Result>(_ work: () throws -> Result) rethrows -> Result {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        return try work()
    }

    /// One click whose work ends later.
    func work(_ start: () -> Void) async {
        undo.beginUndoGrouping()
        start()
        // The songs of the episode are read first.
        for _ in 0..<200 where shelf.working == nil { try? await Task.sleep(for: .milliseconds(5)) }
        await shelf.finish()
        undo.endUndoGrouping()
    }

    /// A song of the four lines with one of the templates.
    func makeSong(_ preset: KaraokeTemplatePreset = .sparkleTrail) async throws -> ImportedKaraokeBlock {
        await work { model.makeKaraokeSong(from: Set(cues.map(\.uid)), with: .init(preset: preset), undoManager: undo) }
        return try #require(songs.first, "\(shelf.message?.text ?? "") \(model.frameTimingNote?.text ?? "")")
    }

    func script(of job: ExtractionJob) async throws -> String {
        let context = try await model.makeExportContext(jobUID: job.uid).prepare(container: container)
        return ASSExporter.render(context.table.cues, options: context.options)
    }

    func close() { try? FileManager.default.removeItem(at: folder) }
}

@Suite("19d-3b Song blocks", .serialized)
@MainActor
struct KaraokeSongFlowTests {
    @Test("Timed lines become a song in one undo step, stay in Sub Review, and the export has the song in their place") func make() async throws {
        let studio = try Studio()
        defer { studio.close() }
        let plain = try await studio.script(of: studio.job), raw = studio.cues.map(\.karaokeRaw)
        #expect(!plain.contains("karaoke,") && !plain.contains(",fx,"))
        let song = try await studio.makeSong()
        #expect(song.name == "OP" && song.lines.map(\.text) == Studio.lyrics && song.canReapply && !song.needsReapply && song.effects.count > 100)
        #expect(studio.cues.map(\.karaokeRaw) == raw && studio.undo.undoActionName == "Make Song Block")
        let script = try await studio.script(of: studio.job)
        #expect(script.components(separatedBy: ",fx,").count - 1 == song.effects.count && script.contains(",karaoke,"))
        #expect(script.split(separator: "\n").allSatisfy { !$0.hasPrefix("Dialogue:") || $0.contains(",fx,") }, "No lyric is there twice, and the sources are comments")

        // The same lines once more change the template of the same song.
        let again = try await studio.makeSong(.starburstPop)
        #expect(studio.songs.count == 1 && again.id == song.id && again.effects != song.effects)
        studio.undo.undo()
        #expect(studio.songs == [song])
        studio.undo.undo()
        #expect(studio.songs.isEmpty)
        #expect(try await studio.script(of: studio.job) == plain, "Without a song the file is the same to the last byte")
    }

    @Test("A lyric, a color and Re-Apply are one undo step each, and only the rows of the song change") func reapply() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let song = try await studio.makeSong(), line = song.lines[1]
        // Another song that has to stay as it is.
        var other = SeasonThemeTemplateEngine.carried(song, toStartMs: 200_000)
        other.name = "ED"
        studio.shelf.install([song, other], for: episode)

        #expect(studio.step { model.setSongLyric("neko mo warau yo", line: line.id, in: song.id, of: episode, undoManager: studio.undo) })
        #expect(studio.songs[0].needsReapply && studio.songs[0].lines[1].text == "neko mo warau yo" && studio.songs[0].effects == song.effects)
        let swatch = try #require(studio.songs[0].swatches.first)
        studio.step { model.replaceSongColors([swatch.hex: "#123456"], in: song.id, of: episode, undoManager: studio.undo) }
        #expect(studio.songs[0].swatches.first?.hex == "#123456" && studio.undo.undoActionName == "Change Song Color")
        await studio.work {
            model.reapplyKaraokeSong(song.id, of: episode, undoManager: studio.undo)
            #expect(studio.shelf.working == song.id)
            #expect(!model.setSongLyric("no", line: line.id, in: song.id, of: episode, undoManager: studio.undo), "Not while the template runs")
        }
        let made = studio.songs[0]
        #expect(!made.needsReapply && made.effects != song.effects && made.lines.map(\.text) == ["kumo wo tatakeba", "neko mo warau yo"] + Studio.lyrics[2...])
        #expect(made.effects.contains { $0.text.contains("&H563412&") } && studio.songs[1] == other && studio.undo.undoActionName == "Re-Apply Template")
        studio.undo.undo()
        #expect(studio.songs[0].effects == song.effects && studio.songs[0].needsReapply)
        studio.undo.undo()
        studio.undo.undo()
        #expect(studio.songs == [song, other])
        for _ in 0..<3 { studio.undo.redo() }
        #expect(studio.songs == [made, other])
        // An empty lyric and the same one change nothing.
        #expect(!model.setSongLyric("  ", line: line.id, in: song.id, of: episode, undoManager: studio.undo))
        #expect(!model.setSongLyric(" neko mo warau yo ", line: line.id, in: song.id, of: episode, undoManager: studio.undo))
    }

    @Test("Locks of Sub Review also hold for the song") func locks() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let song = try await studio.makeSong(), undo = studio.undo, line = song.lines[0]
        studio.cues[0].cueLocks = .timing
        studio.cues[1].cueLocks = .text
        #expect(model.shiftKaraokeSong(song.id, of: episode, byMs: 500, undoManager: undo) == 0 && studio.shelf.message?.isError == true)
        let moved = line.karaoke.movingBoundary(1, toCs: line.karaoke.boundaries[1] + 5, totalCs: 200)
        #expect(!model.setSongSyllables(moved, line: line.id, in: song.id, of: episode, name: "", undoManager: undo))
        #expect(!model.setSongLineTimes(startMs: 0, endMs: 5_000, line: line.id, in: song.id, of: episode, undoManager: undo))
        #expect(!model.setSongLyric("no", line: song.lines[1].id, in: song.id, of: episode, undoManager: undo))
        #expect(studio.songs == [song])
        #expect(studio.step { model.setSongLyric("kumo mo tatakeba", line: line.id, in: song.id, of: episode, undoManager: undo) }, "Its text is open")
        await model.readKaraokeSongs(of: episode)
        #expect(studio.shelf.locks[song.lines[1].id] == .text)

        studio.cues[0].cueLocks = []
        undo.undo()
        #expect(studio.step { model.setSongSyllables(moved, line: line.id, in: song.id, of: episode, name: "Adjust Syllable", undoManager: undo) })
        #expect(studio.songs[0].lines[0].karaoke.boundaries == moved.boundaries && undo.undoActionName == "Adjust Syllable")
        undo.undo()
        #expect(studio.step { model.shiftKaraokeSong(song.id, of: episode, byMs: 500, undoManager: undo) } == 500)
        #expect(studio.songs[0].lines[0].startMs == line.startMs + 500 && studio.songs[0].effects[0].startMs == song.effects[0].startMs + 500)
        undo.undo()
        #expect(studio.songs == [song])
    }

    @Test("A script with finished rows only: shift, mute, delete, read back, then another template") func baked() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo
        defer { studio.close() }
        var baked = try await studio.makeSong()
        (baked.templates, baked.lines) = ([], [])
        let file = studio.folder.appending(path: "song.ass")
        let script = ImportedKaraokeBlockEngine.script(of: baked) + "Dialogue: 0,0:05:00.00,0:05:02.00,Default,,0,0,0,,The soup, again?\n"
        try script.write(to: file, atomically: true, encoding: .utf8)
        let kept = studio.songs
        undo.beginUndoGrouping()
        await model.importKaraokeScript(at: file, to: episode, undoManager: undo)
        undo.endUndoGrouping()
        #expect(studio.shelf.message?.text.contains("1 ") == true || studio.shelf.message?.text.contains("other line is") == true)
        let song = try #require(studio.songs.first { $0.lines.isEmpty })
        #expect(song.effects.count == baked.effects.count && !song.canReapply)
        let layer = try #require(song.layers.first { $0.layer.isDrawing }?.layer)
        studio.step { model.setSongLayer(layer, isMuted: true, in: song.id, of: episode, undoManager: undo) }
        #expect(model.karaokeSong(song.id, of: episode)?.shownEffects.contains { $0.text.contains("\\p1") } == false)
        undo.undo()
        studio.step { model.deleteSongLayer(layer, in: song.id, of: episode, undoManager: undo) }
        #expect(model.karaokeSong(song.id, of: episode).map { $0.effects.count < song.effects.count } == true)
        undo.undo()
        #expect(model.karaokeSong(song.id, of: episode) == song)

        await studio.work { model.reconstructSongLyrics(song.id, of: episode, undoManager: undo) }
        let read = try #require(model.karaokeSong(song.id, of: episode))
        #expect(read.lines.map { $0.text.trimmingCharacters(in: .whitespaces) } == Studio.lyrics && read.effects == song.effects)
        model.reapplyKaraokeSong(song.id, of: episode, undoManager: undo)
        await studio.shelf.finish()
        #expect(studio.shelf.message?.isError == true && model.karaokeSong(song.id, of: episode) == read, "It has no template")
        await studio.work { model.useTemplate(.init(preset: .heartsAndPetals), for: song.id, of: episode, undoManager: undo) }
        #expect(model.karaokeSong(song.id, of: episode)?.canReapply == true && undo.undoActionName == "Hearts and Petals")
        undo.undo()
        #expect(model.karaokeSong(song.id, of: episode) == read)
        undo.undo()
        #expect(model.karaokeSong(song.id, of: episode) == song)
        undo.undo()
        #expect(studio.songs == kept)

        // A script without karaoke, and one that is gone.
        try "[Events]\nDialogue: 0,0:05:00.00,0:05:02.00,Default,,0,0,0,,Soup\n".write(to: file, atomically: true, encoding: .utf8)
        for url in [file, studio.folder.appending(path: "none.ass")] {
            await model.importKaraokeScript(at: url, to: episode, undoManager: undo)
            #expect(studio.shelf.message?.isError == true && studio.songs == kept)
        }
    }

    @Test("Songs are saved with the episode, beside the lyrics of the Karaoke page, and come back") func saving() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, store = model.zgmfxStore
        defer { studio.close() }
        let song = try await studio.makeSong()
        #expect(store.loadKaraokeState(jobUID: episode)?.importedBlocks == [song])
        studio.shelf.forget(episode)
        #expect(studio.songs.isEmpty)
        #expect(try await studio.script(of: studio.job).contains(",fx,"), "An export reads them itself")
        await model.loadKaraokeSongs(of: episode)
        #expect(studio.songs == [song])

        // Lyrics that were saved before stay when a song changes, and an episode without anything has no file.
        var state = ZGMFXKaraokeState(rawLyrics: "kumo", songStartMs: 5, songEndMs: 9_000)
        state.importedBlocks = [song]
        try store.saveKaraokeState(state, jobUID: episode)
        studio.step { _ = model.shiftKaraokeSong(song.id, of: episode, byMs: 100, undoManager: studio.undo) }
        let saved = try #require(store.loadKaraokeState(jobUID: episode))
        #expect(saved.rawLyrics == "kumo" && saved.songEndMs == 9_000 && saved.importedBlocks?.first?.startMs == song.startMs + 100)
        studio.step { model.removeKaraokeSong(song.id, of: episode, undoManager: studio.undo) }
        #expect(store.loadKaraokeState(jobUID: episode)?.importedBlocks == nil && store.loadKaraokeState(jobUID: episode)?.rawLyrics == "kumo")
        studio.undo.undo()
        #expect(store.loadKaraokeState(jobUID: episode)?.importedBlocks?.count == 1)
    }

    @Test("A song is carried to another episode at its lyrics, in one undo step") func carry() async throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        let song = try await studio.makeSong(), target = studio.next.uid
        let found = await model.karaokeSongTargets(for: song, from: studio.job.uid)
        #expect(found.map(\.title) == ["Episode 2"] && found.first?.anchor?.startMs == 70_000 && found.first?.replaces == false)
        studio.step { model.carryKaraokeSong(song.id, from: studio.job.uid, to: [target: (70_000, 40)], undoManager: studio.undo) }
        let copy = try #require(model.karaokeSongs(of: target).first)
        #expect(copy.id != song.id && copy.lines[0].startMs == 70_040 && copy.effects.count == song.effects.count && studio.songs == [song])
        #expect(studio.undo.undoActionName == "Carry Song" && model.zgmfxStore.loadKaraokeState(jobUID: target)?.importedBlocks == [copy])
        #expect(await model.karaokeSongTargets(for: song, from: studio.job.uid).first?.replaces == true)
        #expect(try await studio.script(of: studio.next).contains(",fx,"))
        studio.undo.undo()
        #expect(model.karaokeSongs(of: target).isEmpty)
    }

    @Test("Stop keeps the rows, and a song that changed while its template ran keeps the change") func interrupted() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let song = try await studio.makeSong()
        _ = studio.step { model.setSongLyric("kumo mo tatakeba", line: song.lines[0].id, in: song.id, of: episode, undoManager: studio.undo) }
        let edited = studio.songs
        model.reapplyKaraokeSong(song.id, of: episode, undoManager: studio.undo)
        studio.shelf.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(studio.songs == edited && studio.shelf.working == nil)
        model.reapplyKaraokeSong(song.id, of: episode, undoManager: studio.undo)
        studio.undo.undo()
        await studio.shelf.finish()
        #expect(studio.songs == [song] && studio.shelf.message?.isError == true)
    }
}

@Suite("19d-3b Syllable dividers", .serialized)
@MainActor
struct SyllableDividerTests {
    @Test("A drag changes nothing until it ends, then it is one undo step") func drag() throws {
        let studio = try Studio(), model = studio.model, cue = studio.cues[0], raw = cue.karaokeRaw
        defer { studio.close() }
        let track = try #require(model.syllableTrack(of: cue)), drag = SyllableDrag(), old = track.karaoke
        #expect(track.totalCs == 200 && track.ms(ofBoundary: 0) == cue.startMs && drag.end() == nil)
        drag.begin(1, on: track)
        for step in 1...40 { drag.move(toMs: track.ms(ofBoundary: 1) + step) }
        drag.move(toMs: 0)
        #expect(drag.karaoke(of: track).boundaries[1] == old.boundaries[0] + 1, "Each syllable keeps a hundredth of a second")
        drag.move(toMs: track.ms(ofBoundary: 1) + 52)
        #expect(cue.karaokeRaw == raw && !studio.undo.canUndo)
        let change = try #require(drag.end())
        #expect(drag.index == nil && drag.karaoke(of: track) == old)
        #expect(studio.step { model.setSyllables(change.new, from: change.old, of: cue.uid, name: "Adjust Syllable", undoManager: studio.undo) })
        #expect(cue.karaoke?.boundaries[1] == old.boundaries[1] + 5 && cue.karaoke?.durationCs == old.durationCs && cue.editedText == Studio.lyrics[0])
        #expect(!model.setSyllables(change.new, from: change.old, of: cue.uid, name: "", undoManager: studio.undo), "The line has other syllables now")
        studio.undo.undo()
        #expect(cue.karaokeRaw == raw && !studio.undo.canUndo)
        studio.undo.redo()
        #expect(cue.karaoke == change.new)
    }

    @Test("Locked timing can be played but not changed, and another text has no dividers") func locks() throws {
        let studio = try Studio(), model = studio.model, cue = studio.cues[0]
        defer { studio.close() }
        cue.cueLocks = .timing
        let track = try #require(model.syllableTrack(of: cue)), drag = SyllableDrag(), split = try #require(track.karaoke.mergingSyllable(0))
        #expect(track.isLocked)
        drag.begin(1, on: track)
        #expect(drag.index == nil && drag.end() == nil)
        #expect(!model.setSyllables(split, from: track.karaoke, of: cue.uid, name: "Merge with Next", undoManager: studio.undo) && !studio.undo.canUndo)
        cue.cueLocks = .text
        #expect(studio.step { model.setSyllables(split, from: track.karaoke, of: cue.uid, name: "Merge with Next", undoManager: studio.undo) }, "The words stay the same")
        #expect(cue.karaoke?.syllables.count == track.karaoke.syllables.count - 1)
        cue.cueLocks = []
        cue.editedText = "Something else"
        #expect(model.syllableTrack(of: cue) == nil && model.syllableTrack(of: studio.cues[1]) != nil)
    }

    @Test("On the Karaoke page the line keeps its length, and its dividers follow") func karaokePage() throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        model.applyKaraokeDocument(KaraokeDocument(lines: [KaraokeLine(index: 0, startMs: 1_000, endMs: 3_000, text: "きみ。", romaji: "ki mi", syllables: [
            KaraokeSyllable(text: "き", romaji: "ki", durationCs: 10), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 30),
            KaraokeSyllable(text: "。", romaji: "", moraCount: 0),
        ])]), mediaPath: nil)
        let line = try #require(model.karaokeLine(withIndex: 0)), track = AppModel.syllableTrack(of: line)
        #expect(track.karaoke.boundaries == [0, 50, 200] && track.karaoke.syllables.map(\.text) == ["ki", "mi"] && !track.canSplit)
        let moved = track.karaoke.movingBoundary(1, toCs: 80, totalCs: track.totalCs)
        studio.step { model.setKaraokeLineSyllables(moved, from: track.karaoke, line: 0, undoManager: studio.undo) }
        #expect(model.karaokeLine(withIndex: 0)?.syllables.map(\.durationCs) == [80, 120, 0])
        studio.step { model.setKaraokeLineSyllables(track.karaoke.movingBoundary(1, toCs: 20, totalCs: 200), from: track.karaoke, line: 0, undoManager: studio.undo) }
        #expect(model.karaokeLine(withIndex: 0)?.syllables.map(\.durationCs) == [80, 120, 0], "The line has other times by now")
        studio.undo.undo()
        if model.karaokeLine(withIndex: 0) != line { studio.undo.undo() }
        #expect(model.karaokeLine(withIndex: 0) == line)
    }
}

@Suite("19d-3b Karaoke Pipeline settings", .serialized)
@MainActor
struct KaraokePipelineSettingsTests {
    @Test("Settings are one undo step each and there again after a restart") func settings() throws {
        let name = "mls-19d3b-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name)), undo = UndoManager()
        defer { defaults.removePersistentDomain(forName: name) }
        let pipeline = SubReviewTools(defaults: defaults).pipeline
        #expect(pipeline.configuration == KaraokePipelineConfiguration())
        pipeline.update("Vocal Isolation", undoManager: undo) { $0.vocalIsolation = .kimVocal2 }
        #expect(undo.undoActionName == "Vocal Isolation" && SubReviewTools(defaults: defaults).pipeline.configuration.vocalIsolation == .kimVocal2)
        undo.undo()
        #expect(pipeline.configuration == KaraokePipelineConfiguration() && SubReviewTools(defaults: defaults).pipeline.configuration == pipeline.configuration)
        #expect(SubReviewTools().pipeline.configuration == KaraokePipelineConfiguration(), "Tests never read the choices of the user")
    }

    @Test("The strips show the voice of the chosen models, else the one of Stage 1.5, and never a broken file") func stems() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let folder = model.stageCache.stage15VocalIsolatedDirectory(for: episode, create: true)
        let sound = try #require(AudioClipPlayerService.synthesizeQuietPreviewTone(durationMs: 500))
        #expect(await model.dryVocalStem(of: episode) == nil)
        model.subReviewTools.pipeline.update("") { ($0.showsDryStem, $0.vocalIsolation) = (true, .kimVocal2) }
        #expect(await model.dryVocalStem(of: episode) == nil)
        try sound.write(to: folder.appending(path: "audio_vocal_mlx_audio.wav"))
        #expect(await model.dryVocalStem(of: episode)?.lastPathComponent == "audio_vocal_mlx_audio.wav")
        let name = try #require(model.karaokePipeline.dryStemFileName)
        try Data("broken".utf8).write(to: folder.appending(path: name))
        #expect(await model.dryVocalStem(of: episode)?.lastPathComponent == "audio_vocal_mlx_audio.wav")
        try sound.write(to: folder.appending(path: name))
        #expect(await model.dryVocalStem(of: episode)?.lastPathComponent == name)
        #expect(await model.shownSound(of: episode).cachedWavURL?.lastPathComponent == name)
        model.subReviewTools.pipeline.update("") { $0.showsDryStem = false }
        #expect(await model.dryVocalStem(of: episode) == nil)
    }

    @Test("Karaoke Animation opens with the default template, and the sheet finds the whole song") func template() throws {
        let studio = try Studio(), model = studio.model, shelf = model.subReviewTools.animations
        defer { studio.close() }
        model.editKaraokeAnimation(of: [studio.cues[1].uid])
        #expect(shelf.draft?.template == nil)
        shelf.editing = nil
        model.subReviewTools.pipeline.update("") { ($0.defaultEffect, $0.template) = (.template, .characterSpinIn) }
        model.editKaraokeAnimation(of: [studio.cues[1].uid])
        #expect(shelf.draft?.template?.preset == .characterSpinIn && model.sungLines(around: studio.cues[1].uid) == Set(studio.cues.map(\.uid)))
        shelf.editing = nil
        studio.cues[3].song = SongTag(section: .ed, isKaraoke: true)
        #expect(model.sungLines(around: studio.cues[1].uid) == Set(studio.cues[..<3].map(\.uid)))
    }
}

/// What libass draws for the templates of the app, by the way that a line of Sub Review shows them.
@Suite("19d-3b Templates in libass")
struct KaraokeTemplateRenderTests {
    private static let size = VideoSize(width: 1_280, height: 720)

    @Test("Each template draws its text and shapes, and libass has nothing to complain about", arguments: KaraokeTemplatePreset.allCases)
    func render(_ preset: KaraokeTemplatePreset) async throws {
        let text = "kumo wo tatakeba"
        var karaoke = try #require(CueKaraoke(evenly: text, durationMs: 2_000, tagStyle: .kf, style: KaraokeStyle()))
        karaoke.leadCs = 50
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 4_000, text: text, karaoke: karaoke)
        let options = SubtitleExportOptions(videoWidth: 1_280, videoHeight: 720), template = KaraokeTemplateChoice(preset: preset, primaryHex: "#40C0FF", accentHex: "#FF4080")
        let subtitle = LineSubtitle(cue: cue, options: options, times: 1_000...4_000, template: template, video: KaraokeVideoShape(width: 1_280, height: 720, framesPerSecond: 24))
        let script = try #require(await subtitle.script())
        #expect(script.contains(",fx,") && script.contains("\\p1") && !script.contains("Dialogue: 0,0:00:01.00,0:00:04.00,Default"))
        // An event that libass could not read is missing among those that it finds at its time. Comments are no events for it.
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map { $0.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false) }
        #expect(events.count > 10 && events.allSatisfy { $0.count == 10 && $0[9].count { $0 == "{" } == $0[9].count { $0 == "}" } })
        let spans = try events.map { try #require(SubtitleFileParser.parseTimestampMs(String($0[1])))..<(try #require(SubtitleFileParser.parseTimestampMs(String($0[2])))) }
        let inspection = ASSBatchInspectionRequest(
            script: .string(script), canvasSize: Self.size, times: .seconds([1.255, 1.755, 2.255, 2.755, 3.255, 3.755]), fonts: [], mediaSource: nil,
            includeCompositedFrame: false, allowSystemFontFallback: true, configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var samples = 0
        for try await sample in PsychoFrameTools.inspectASS(inspection) {
            let ms = Int((PsychoFrameWaveformSlicer.seconds(from: sample.time) * 1_000).rounded())
            #expect(Set(sample.events.map(\.index)) == Set(spans.indices.filter { spans[$0].contains(ms) }), "At \(ms) ms")
            #expect(sample.events.contains { $0.isolatedBounds != nil && !$0.isClipped })
            samples += 1
        }
        #expect(samples == 6)

        // Without the shapes there is less on the picture.
        let request: (String) -> ASSBitmapRasterizationRequest = {
            ASSBitmapRasterizationRequest(
                script: .string($0), canvasSize: Self.size, times: .seconds(Array(stride(from: 0.25, to: 4, by: 0.25))),
                configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
            )
        }
        func ink(_ script: String) async throws -> [Int] {
            var ink: [Int] = []
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request(script)) {
                ink.append(frame.isEmpty ? 0 : frame.rgbaData.withUnsafeBytes { raw in stride(from: 3, to: raw.count, by: 4).reduce(0) { $0 + (raw[$1] > 40 ? 1 : 0) } })
            }
            return ink
        }
        let whole = try await ink(script)
        let letters = try await ink(script.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.contains("\\p1") }.joined(separator: "\n"))
        #expect(whole.count == 15 && whole[0] == 0 && whole[6...10].allSatisfy { $0 > 1_000 }, "\(whole)")
        #expect(zip(whole, letters).contains { $0 > $1 + 50 }, "The shapes are there: \(whole) and \(letters)")
        // The colors of someone's choice.
        #expect(script.contains("&HFFC040&") && script.contains("&H8040FF&"))
    }

    @Test("A line of a song shows the rows of the song and not itself, and a line beside it stays") func song() async throws {
        let text = "kumo wo tatakeba", karaoke = CueKaraoke(evenly: text, durationMs: 2_000, tagStyle: .kf, style: KaraokeStyle())
        let cue = ExportableSubtitleCue(index: 1, startMs: 10_000, endMs: 12_000, text: text, karaoke: karaoke)
        let block = try #require(ImportedKaraokeBlock(cues: [cue], preset: .sparkleTrail, primaryHex: "#40C0FF", accentHex: "#FF4080"))
        var options = SubtitleExportOptions()
        options.importedKaraoke = [try await ImportedKaraokeBlockEngine.reapply(block).block]
        // The player shows the line from the start of a frame on, which can be more than a frame away in `.ass`.
        var shown = cue
        shown.startMs = 9_950
        let own = try #require(await LineSubtitle(cue: shown, options: options, times: 10_000...12_000).script())
        #expect(own.contains(",fx,") && !own.contains("Dialogue: 0,0:00:09.95"))
        let other = ExportableSubtitleCue(index: 2, startMs: 90_000, endMs: 92_000, text: "Soup.")
        let far = try #require(await LineSubtitle(cue: other, options: options, times: 90_000...92_000).script())
        #expect(!far.contains(",fx,") && far.contains("Soup."))
        // The clock of the player starts later than the one of the lines.
        let early = try #require(await LineSubtitle(cue: shown, options: options, times: 10_000...12_000, playerOffsetMs: 500).script())
        #expect(early != own && early.contains(",fx,"))
    }
}

/// The pages in a window off the screen. The sound of the strips is a made-up one, and there is no video.
@Suite("19d-3b Karaoke Studio on screen", .serialized, .onScreen)
@MainActor
struct KaraokeStudioPageTests {
    private func shoot(_ view: NSView?, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"], let view, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }

    /// A page with sung lines and the song that is made of them.
    private func page(_ mode: STTCompareViewMode) async throws -> (page: Page, song: ImportedKaraokeBlock) {
        let page = try Page(lines: 3, mode: mode), model = page.model
        for (cue, text) in zip(page.cues, Studio.lyrics) { (cue.editedText, cue.song) = (text, SongTag(section: .op, isKaraoke: true)) }
        model.selectedCueUID = page.cues[0].uid
        model.spaceSyllablesEvenly(in: Set(page.cues.map(\.uid)))
        model.makeKaraokeSong(from: Set(page.cues.map(\.uid)), with: .init(), undoManager: nil)
        let episode = page.cues[0].jobUID
        try await page.wait("The song") { !model.karaokeSongs(of: episode).isEmpty && model.subReviewTools.songs.working == nil }
        return (page, model.karaokeSongs(of: episode)[0])
    }

    @Test("Sub Review shows a badge for the song and no fx rows, and its waveform has the syllables", .timeLimit(.minutes(1)), arguments: [STTCompareViewMode.classic, .compact])
    func subReview(_ mode: STTCompareViewMode) async throws {
        let (page, song) = try await page(mode), model = page.model, cue = page.cues[0]
        defer { page.close() }
        model.subReviewTools.showsSpectrogram = true
        page.window.setContentSize(CGSize(width: 1_160, height: 760))
        #expect(model.fetchCues(for: cue.jobUID).count == 3)
        let badge = "OP · 3 lines · \(song.effects.count) fx rows · \(song.layers.count) layers"
        try await page.wait("The badge \(badge)") { !page.buttons(badge).isEmpty }
        // In Classic the waveform is always there. The other views have it with the button of the page.
        try await page.wait("The syllables") { !page.buttons("Play ku").isEmpty }
        try await page.settle()
        shoot(page.window.contentView, "studio-\(mode.rawValue)")
        model.shiftKaraokeSong(song.id, of: cue.jobUID, byMs: 10, undoManager: nil)
        try await page.press(badge) { model.sidebar == .karaoke && model.karaokeJobUID == cue.jobUID && model.subReviewTools.songs.open == [song.id] }
    }

    @Test("The Karaoke page edits a song in place", .timeLimit(.minutes(1))) func karaokePage() async throws {
        let (page, song) = try await page(.compact), model = page.model, shelf = model.subReviewTools.songs, episode = page.cues[0].jobUID
        defer { page.close() }
        model.openKaraokeSong(song.id, of: episode)
        shelf.open = []
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_900))
        let title = "OP · 3 lines · \(song.effects.count) fx rows · \(song.layers.count) layers"
        try await page.wait("The song, closed") { !page.buttons(title).isEmpty }
        #expect(page.buttons("Re-Apply Template").isEmpty)
        try await page.press(title) { !page.buttons("Re-Apply Template").isEmpty && !page.buttons("Lyrics (3)").isEmpty }
        model.setSongLyric("kumo mo tatakeba", line: song.lines[0].id, in: song.id, of: episode, undoManager: page.window.undoManager)
        shelf.selected = .init(song: song.id, line: song.lines[0].id)
        try await page.wait("Its syllables and the hint") { !page.buttons("Play ku").isEmpty && page.describes("Re-Apply Needed") }
        for part in ["Layers (\(song.layers.count))", "Built-In Templates"] { try await page.press(part) { page.describes(part) } }
        try await page.settle()
        shoot(page.window.contentView, "studio-page")
        try await page.press("Re-Apply Template") { shelf.working == nil && model.karaokeSongs(of: episode).first?.needsReapply == false }
        #expect(model.karaokeSongs(of: episode)[0].effects != song.effects)
        #expect(page.window.undoManager?.undoActionName == "Re-Apply Template")
        shelf.carrying = .init(song: song.id, episode: episode)
        try await page.wait("The sheet") { page.window.shownSheet != nil }
        try await page.settle()
        shoot(page.window.shownSheet?.contentView, "studio-carry")
        try await page.press("Cancel") { page.window.shownSheet == nil }
        await model.teardownAllPlaybackControllers()
    }

    @Test("The animation sheet makes a song block with a template", .timeLimit(.minutes(1))) func sheet() async throws {
        let (page, song) = try await page(.gallery), model = page.model, shelf = model.subReviewTools.animations, episode = page.cues[0].jobUID
        defer { page.close() }
        model.removeKaraokeSong(song.id, of: episode, undoManager: nil)
        model.editKaraokeAnimation(of: [page.cues[0].uid])
        try await page.wait("The sheet") { page.window.shownSheet != nil && !page.buttons("Starburst Pop", role: .checkBox).isEmpty }
        _ = page.buttons("Starburst Pop", role: .checkBox)[0].perform(NSSelectorFromString("accessibilityPerformPress"))
        try await page.wait("The template") { shelf.draft?.template?.preset == .starburstPop && !page.buttons("Make Song Block").isEmpty }
        let size = try #require(page.window.shownSheet?.contentView?.fittingSize)
        #expect(size.width <= 832 && size.height <= 528, "It fits the smallest window: \(size)")
        try await page.settle()
        shoot(page.window.shownSheet?.contentView, "studio-sheet")
        try await page.press("Make Song Block") { page.window.shownSheet == nil && !model.karaokeSongs(of: episode).isEmpty }
        #expect(model.karaokeSongs(of: episode)[0].lines.count == 3 && page.window.undoManager?.undoActionName == "Make Song Block")
        page.window.undoManager?.undo()
        #expect(model.karaokeSongs(of: episode).isEmpty)
    }

    @Test("Settings has the Karaoke Pipeline", .timeLimit(.minutes(1))) func settings() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        model.subReviewTools.pipeline.update("") { ($0.vocalIsolation, $0.defaultEffect) = (.leadAndBacking, .template) }
        page.show(Form { KaraokePipelineCard() }.formStyle(.grouped).background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 520, height: 900))
        try await page.wait("The steps") { ["Vocal Isolation", "Vocal De-Reverb", "Split Romaji into Morae", "Syllable Aligner", "Compare Raw Mix and Dry Vocals"].allSatisfy(page.describes) }
        shoot(page.window.contentView, "studio-settings")
    }
}

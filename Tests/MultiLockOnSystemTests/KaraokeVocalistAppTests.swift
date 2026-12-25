import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("19j Vocalists of a Song Block", .serialized)
@MainActor
struct KaraokeVocalistFlowTests {
    private func cast(_ studio: Studio) -> KaraokeVocalistCast? { studio.songs.first?.cast }
    private func singers(_ studio: Studio) -> [[UUID]] { studio.songs.first?.lines.map { cast(studio)?.assignments[$0.id]?.singers ?? [] } ?? [] }

    /// A song with Aki and Ren, one undo step each.
    private func duet(_ studio: Studio) async throws -> (song: ImportedKaraokeBlock, aki: UUID, ren: UUID) {
        let song = try await studio.makeSong(), model = studio.model
        for name in ["Aki", "Ren"] {
            studio.step {
                model.addVocalist(.lead, as: CharacterSheetEntry(canonicalName: name), to: song.id, of: studio.job.uid, undoManager: studio.undo)
            }
        }
        let ids = try #require(cast(studio)).profiles.map(\.id)
        return (song, ids[0], ids[1])
    }

    @Test("Slots and characters become vocalists, one undo step each, and nothing is drawn before someone asks for it") func add() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let mika = CharacterSheetEntry(canonicalName: "Mika", dialogueStyleOverride: .init(primaryColorHex: "#40C0FF")), preset = try #require(model.seriesPreset(for: studio.job))
        preset.characterSheet = ShowCharacterSheet(characters: [mika, CharacterSheetEntry(canonicalName: "")])
        #expect(model.songCharacters(of: episode).map(\.canonicalName) == ["Mika"] && model.songCharacters(of: UUID()).isEmpty)
        let song = try await studio.makeSong()
        studio.step { model.addVocalist(.lead, to: song.id, of: episode, undoManager: studio.undo) }
        studio.step { model.addVocalist(.lead, as: mika, to: song.id, of: episode, undoManager: studio.undo) }
        studio.step { model.addVocalist(.chorus, to: song.id, of: episode, undoManager: studio.undo) }
        let profiles = try #require(cast(studio)).profiles
        #expect(profiles.map(\.name) == ["Vocalist A", "Mika", "Chorus"] && profiles[1].characterID == mika.id && profiles[1].style.primaryHex == "#40C0FF" && studio.undo.undoActionName == "Add Vocalist")
        #expect(profiles.allSatisfy { $0.style.fontName == song.look().fontName } && Set(profiles.map(\.style.primaryHex)).count == 3)
        #expect(studio.songs[0].effects == song.effects && !studio.songs[0].needsReapply, "Nobody sings yet")
        #expect(try await studio.script(of: studio.job).components(separatedBy: ",fx,").count - 1 == song.effects.count)
        for left in [2, 1] {
            studio.undo.undo()
            #expect(cast(studio)?.profiles.count == left)
        }
        studio.undo.undo()
        #expect(studio.songs == [song])
    }

    @Test("Whole lines, single syllables and two voices together: each choice is one undo step, and the export has the look of everyone") func assign() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo
        defer { studio.close() }
        let (song, aki, ren) = try await duet(studio), lines = song.lines.map(\.id)
        _ = studio.step { model.changeVocalists(song.id, of: episode, name: "Change Vocalist Font", undoManager: undo) { ($0.profiles[1].style.fontName, $0.profiles[1].style.primaryHex) = ("Georgia", "#E69F00") } }
        let start = studio.songs
        #expect(studio.step { model.assignVocalists([aki], to: Set(lines[0...1]), in: song.id, of: episode, undoManager: undo) } && studio.songs[0].needsReapply)
        #expect(studio.step { model.assignVocalists([ren], toSyllables: 2..<5, of: lines[1], in: song.id, of: episode, undoManager: undo) })
        #expect(studio.step { model.assignVocalists([aki, ren], to: [lines[2]], in: song.id, of: episode, undoManager: undo) } && undo.undoActionName == "Choose Singer")
        #expect(singers(studio) == [[aki], [aki], [aki, ren], []] && cast(studio)?.assignments[lines[1]]?.syllables == [2: [ren], 3: [ren], 4: [ren]])
        #expect(!model.assignVocalists([aki], to: [lines[0]], in: song.id, of: episode, undoManager: undo), "Aki sings it already")
        let chosen = studio.songs
        await studio.work { model.reapplyKaraokeSong(song.id, of: episode, undoManager: undo) }
        let drawn = try #require(studio.songs.first)
        #expect(!drawn.needsReapply && drawn.effects.contains { $0.style.contains("Aki") } && drawn.effects.contains { $0.style.contains("Ren") } && drawn.lines == song.lines)
        let script = try await studio.script(of: studio.job)
        #expect(script.contains(",Georgia,") && script.components(separatedBy: ",fx,").count - 1 == drawn.effects.count && script.contains("&H009FE6&") || script.contains("&H00009FE6"))
        // The last line has no singer, so the template of the song draws it.
        #expect(drawn.effects.contains { $0.startMs >= song.lines[3].startMs && $0.text.contains("\\p1") })

        undo.undo()
        #expect(studio.songs == chosen)
        for _ in 0..<3 { undo.undo() }
        #expect(studio.songs == start)
        for _ in 0..<4 { undo.redo() }
        #expect(studio.songs == [drawn])

        // Without vocalists the song has the rows of before.
        _ = studio.step { model.changeVocalists(song.id, of: episode, name: "Remove Vocalist", undoManager: undo) { $0.remove(ren) } }
        #expect(singers(studio) == [[aki], [aki], [aki], []] && cast(studio)?.assignments[lines[1]]?.syllables.isEmpty == true)
        _ = studio.step { model.changeVocalists(song.id, of: episode, name: "Remove Vocalist", undoManager: undo) { $0.remove(aki) } }
        #expect(studio.songs == [song])
    }

    @Test("Lines that nobody sings anymore look as before, and the vocalists stay for another try") func nobody() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo
        defer { studio.close() }
        let (song, aki, _) = try await duet(studio), waiting = studio.songs[0]
        studio.step { _ = model.assignVocalists([aki], to: Set(song.lines.map(\.id)), in: song.id, of: episode, undoManager: undo) }
        await studio.work { model.reapplyKaraokeSong(song.id, of: episode, undoManager: undo) }
        #expect(studio.songs[0].effects != song.effects)
        #expect(studio.step { model.assignVocalists([], to: Set(song.lines.map(\.id)), in: song.id, of: episode, undoManager: undo) } && undo.undoActionName == "Remove Singer")
        #expect(studio.songs[0].effects == song.effects && studio.songs[0].styles == song.styles && cast(studio)?.profiles.count == 2 && !studio.songs[0].needsReapply)
        #expect(cast(studio)?.profiles == waiting.cast?.profiles)
    }

    @Test("Names in the script give out the lines that nobody has, and locked lines stay as they are") func namesAndLocks() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo
        defer { studio.close() }
        let (song, aki, ren) = try await duet(studio), lines = song.lines.map(\.id)
        model.changeKaraokeSong(song.id, of: episode, name: "", undoManager: nil) { for (place, name) in ["Aki", "Ren", "Aki & Ren", "Cook"].enumerated() { $0.lines[place].event.actor = name } }
        studio.cues[0].cueLocks = .text
        studio.step { model.assignVocalistsByName(in: song.id, of: episode, undoManager: undo) }
        #expect(singers(studio) == [[], [ren], [aki, ren], []] && studio.shelf.message?.text.hasPrefix("2 lines have") == true)
        let named = studio.songs
        model.assignVocalistsByName(in: song.id, of: episode, undoManager: undo)
        #expect(studio.songs == named && studio.shelf.message?.text.hasPrefix("No other line") == true)

        #expect(!model.assignVocalists([aki], to: [lines[0]], in: song.id, of: episode, undoManager: undo) && studio.shelf.message?.isError == true)
        #expect(!model.assignVocalists([aki], toSyllables: 0..<1, of: lines[0], in: song.id, of: episode, undoManager: undo) && studio.shelf.message?.isError == true)
        #expect(studio.songs == named)
        #expect(studio.step { model.assignVocalists([aki], to: Set(lines), in: song.id, of: episode, undoManager: undo) } && singers(studio) == [[], [aki], [aki], [aki]])
        #expect(studio.shelf.message == .init(text: "1 line is locked in Sub Review and stays as it is.", isError: false))
        // Its times are not its text.
        studio.cues[0].cueLocks = .timing
        #expect(studio.step { model.assignVocalists([ren], to: [lines[0]], in: song.id, of: episode, undoManager: undo) })
    }

    @Test("A song that changes its singers or its place while it is drawn keeps the change") func interrupted() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let (song, aki, _) = try await duet(studio)
        _ = studio.step { model.assignVocalists([aki], to: [song.lines[0].id], in: song.id, of: episode, undoManager: studio.undo) }
        let before = studio.songs
        _ = studio.step { model.placeKaraokeSong(song.id, of: episode, at: .init(y: -30), undoManager: studio.undo) }
        for expected in [before, nil] {
            model.reapplyKaraokeSong(song.id, of: episode, undoManager: studio.undo)
            studio.undo.undo()
            if let expected { #expect(studio.songs == expected) }
            let changed = studio.songs
            await studio.shelf.finish()
            #expect(studio.songs == changed && studio.shelf.message?.isError == true)
        }
    }

    @Test("Another episode gets the vocalists with their lines, saved with it") func carry() async throws {
        let studio = try Studio(), model = studio.model, target = studio.next.uid
        defer { studio.close() }
        let (song, aki, ren) = try await duet(studio)
        _ = studio.step { model.assignVocalists([aki, ren], to: [song.lines[2].id], in: song.id, of: studio.job.uid, undoManager: studio.undo) }
        await studio.work { model.reapplyKaraokeSong(song.id, of: studio.job.uid, undoManager: studio.undo) }
        studio.step { model.carryKaraokeSong(song.id, from: studio.job.uid, to: [target: (70_000, 0)], undoManager: studio.undo) }
        let copy = try #require(model.karaokeSongs(of: target).first)
        #expect(copy.cast?.profiles == cast(studio)?.profiles && copy.lines.map { copy.cast?.assignments[$0.id]?.singers ?? [] } == [[], [], [aki, ren], []])
        #expect(copy.effects.count == studio.songs[0].effects.count && model.zgmfxStore.loadKaraokeState(jobUID: target)?.importedBlocks == [copy])
        #expect(try await studio.script(of: studio.next).contains("Aki"))
    }

    @Test("A song is saved as a preset without its lyrics, and dresses another one") func songPreset() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo, shelf = model.subReviewTools.animations
        defer { studio.close() }
        let (song, _, _) = try await duet(studio)
        _ = studio.step { model.changeVocalists(song.id, of: episode, name: "Color", undoManager: undo) { ($0.profiles[1].style.primaryHex, $0.profiles[1].characterID) = ("#E69F00", UUID()) } }
        let saved = studio.step { model.saveSongPreset(of: song.id, in: episode, undoManager: undo) }, preset = try #require(shelf.savedPreset(named: saved ?? ""))
        #expect(saved == "OP Style" && preset.isOnlyForSongs && preset.extras?.vocalists.map(\.name) == ["Aki", "Ren"] && preset.extras?.vocalists.allSatisfy { $0.characterID == nil } == true)
        #expect(preset.extras?.templates == song.templates && Studio.lyrics.allSatisfy { lyric in !String(decoding: (try? JSONEncoder().encode(preset)) ?? Data(), as: UTF8.self).contains(lyric) })
        #expect(studio.step { model.saveSongPreset(of: song.id, in: episode, undoManager: undo) } == "OP Style Copy")
        undo.undo()
        #expect(shelf.saved.map(\.name) == ["OP Style"])

        // Ren gets the look of the preset, Aki is new, and Mika stays.
        _ = studio.step { model.changeVocalists(song.id, of: episode, name: "", undoManager: undo) { cast in
            cast.remove(cast.profiles[0].id)
            cast.profiles[0].style.primaryHex = "#FFFFFF"
            cast.profiles.append(KaraokeVocalistStyleProfile(name: "Mika"))
        } }
        _ = studio.step { model.assignVocalists([studio.songs[0].cast!.profiles[0].id], to: [song.lines[1].id], in: song.id, of: episode, undoManager: undo) }
        let before = studio.songs, ren = before[0].cast!.profiles[0].id
        await studio.work { model.useSongPreset(preset, for: song.id, of: episode, undoManager: undo) }
        let dressed = try #require(cast(studio))
        #expect(dressed.profiles.map(\.name) == ["Ren", "Mika", "Aki"] && dressed.profiles[0].id == ren && dressed.profiles[0].style.primaryHex == "#E69F00" && singers(studio)[1] == [ren])
        #expect(!studio.songs[0].needsReapply && undo.undoActionName == "OP Style")
        undo.undo()
        #expect(studio.songs == before)
        #expect(model.saveSongPreset(of: UUID(), in: episode, undoManager: undo) == nil)
    }
}

@Suite("19j Kanji Timer and the place of a song", .serialized)
@MainActor
struct KaraokeKanjiAndPlaceTests {
    private func kanji(_ line: ImportedKaraokeLine, _ text: String) -> CueKaraoke {
        var timer = KaraokeKanjiTimer(source: line.karaoke, text: text)
        timer.linkSuggestions()
        #expect(timer.isComplete, "\(text): \(timer.links)")
        return timer.karaoke()
    }

    @Test("Kanji go into a line of their own or in place of the romaji, in one undo step, and the export has the readings") func timing() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo
        defer { studio.close() }
        let song = try await studio.makeSong(), line = song.lines[0], new = kanji(line, "雲を叩けば")
        #expect(new.sourceText.contains("#|") && new.durationCs == line.karaoke.durationCs)
        #expect(studio.step { model.setSongKanji(new, from: line.id, to: .newLine, in: song.id, of: episode, undoManager: undo) } && undo.undoActionName == "Time Kanji")
        let added = try #require(studio.songs[0].lines.first { $0.text == "雲を叩けば" })
        #expect(studio.songs[0].lines.count == 5 && added.startMs == line.startMs && studio.songs[0].needsReapply && studio.songs[0].pairedLines.first?.count == 2)
        await studio.work { model.reapplyKaraokeSong(song.id, of: episode, undoManager: undo) }
        let script = try await studio.script(of: studio.job)
        #expect(script.contains(" Kanji-furigana,") && script.contains("雲|") && studio.songs[0].effects.contains { $0.style == added.event.style })
        undo.undo()
        undo.undo()
        #expect(studio.songs == [song])

        #expect(studio.step { model.setSongKanji(new, from: line.id, to: .source, in: song.id, of: episode, undoManager: undo) })
        #expect(studio.songs[0].lines.map(\.text) == ["雲を叩けば"] + Studio.lyrics[1...])
        undo.undo()
        studio.cues[0].cueLocks = .text
        #expect(!model.setSongKanji(new, from: line.id, to: .source, in: song.id, of: episode, undoManager: undo) && studio.shelf.message?.isError == true)
        #expect(!model.setSongKanji(new, from: line.id, to: .line(line.id), in: song.id, of: episode, undoManager: undo) && studio.songs == [song])
        #expect(studio.step { model.setSongKanji(new, from: line.id, to: .newLine, in: song.id, of: episode, undoManager: undo) }, "The locked line stays as it is")
        #expect(studio.songs[0].lines.contains(line))
    }

    @Test("A song moves at once and in one undo step, with everything in it") func moving() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo
        defer { studio.close() }
        let song = try await studio.makeSong(), box = try #require(song.lyricBox(song.startMs...song.endMs))
        #expect(studio.step { model.placeKaraokeSong(song.id, of: episode, at: .init(x: 40, y: -90), undoManager: undo) } && undo.undoActionName == "Move Song" && studio.shelf.working == nil)
        let moved = studio.songs[0], now = try #require(moved.lyricBox(song.startMs...song.endMs))
        #expect(moved.placement == .init(x: 40, y: -90) && !moved.needsReapply && moved.effects.count == song.effects.count && moved.effects != song.effects && moved.lines == song.lines)
        #expect(abs(now.minX - box.minX - 40 / Double(song.playResX)) < 0.001 && abs(now.minY - box.minY + 90 / Double(song.playResY)) < 0.001)
        #expect(!model.placeKaraokeSong(song.id, of: episode, at: .init(x: 40, y: -90), undoManager: undo))
        // Drawn again, it stays in its new place.
        await studio.work { model.reapplyKaraokeSong(song.id, of: episode, undoManager: undo) }
        #expect(studio.songs[0].effects == moved.effects)
        undo.undo()
        undo.undo()
        #expect(studio.songs == [song] && undo.canRedo)
        undo.redo()
        #expect(studio.songs == [moved])
        // Back in its usual place, no row is off by more than the last digit.
        #expect(studio.step { model.placeKaraokeSong(song.id, of: episode, at: .none, undoManager: undo) } && studio.songs[0].placement == nil && studio.songs[0].effects.count == song.effects.count)
        let numbers: (ImportedKaraokeBlock) -> [Double] = { $0.effects.flatMap { $0.text.matches(of: /-?\d+(?:\.\d+)?/).compactMap { Double($0.output) } } }
        #expect(numbers(studio.songs[0]).count == numbers(song).count && zip(numbers(studio.songs[0]), numbers(song)).allSatisfy { abs($0 - $1) < 0.002 })
        #expect(!model.placeKaraokeSong(UUID(), of: episode, at: .init(x: 1), undoManager: undo))
    }

    @Test("Another space between the rows of a duet draws them again, and one locked line keeps the song in its place") func rows() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo
        defer { studio.close() }
        let song = try await studio.makeSong(), lines = song.lines.map(\.id)
        #expect(!song.hasRows)
        // The second line starts before the first one ends.
        model.setSongLineTimes(startMs: 11_000, endMs: song.lines[1].endMs, line: lines[1], in: song.id, of: episode, undoManager: nil)
        for role in [KaraokeVocalistRole.lead, .duet] { studio.step { model.addVocalist(role, to: song.id, of: episode, undoManager: undo) } }
        let ids = studio.songs[0].cast!.profiles.map(\.id)
        for (place, line) in lines.enumerated() { _ = studio.step { model.assignVocalists([ids[place % 2]], to: [line], in: song.id, of: episode, undoManager: undo) } }
        _ = studio.step { model.changeVocalists(song.id, of: episode, name: "Rows for Duets", undoManager: undo) { $0.hasLanes = true } }
        await studio.work { model.reapplyKaraokeSong(song.id, of: episode, undoManager: undo) }
        let drawn = studio.songs[0]
        #expect(drawn.hasRows && !drawn.needsReapply)
        await studio.work { #expect(model.placeKaraokeSong(song.id, of: episode, at: .init(laneSpacing: 24), undoManager: undo)) }
        #expect(studio.songs[0].placement == .init(laneSpacing: 24) && studio.songs[0].effects != drawn.effects && !studio.songs[0].needsReapply && undo.undoActionName == "Move Song")
        undo.undo()
        #expect(studio.songs == [drawn])

        studio.cues[3].cueLocks = .text
        #expect(model.placementLock(of: drawn, in: episode)?.hasPrefix("1 line is locked") == true)
        #expect(!model.placeKaraokeSong(song.id, of: episode, at: .init(x: 9), undoManager: undo) && studio.songs == [drawn] && studio.shelf.message?.isError == true)
        studio.cues[3].cueLocks = .timing
        #expect(model.placementLock(of: drawn, in: episode) == nil && studio.step { model.placeKaraokeSong(song.id, of: episode, at: .init(x: 9), undoManager: undo) })
    }

    @Test("The brightness is that of the picture behind the lyrics", arguments: [(0.0, 0.0), (1, 1)]) func luminance(_ shade: Double, _ expected: Double) throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        // Core Graphics counts from below: the lowest quarter has the shade, and the rest of the picture the opposite one.
        context.setFillColor(CGColor(srgbRed: 1 - shade, green: 1 - shade, blue: 1 - shade, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        context.setFillColor(CGColor(srgbRed: shade, green: shade, blue: shade, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 45))
        let image = try #require(context.makeImage())
        #expect(abs(try #require(KaraokePicture.luminance(of: image, behind: nil)) - expected) < 0.02)
        #expect(abs(try #require(KaraokePicture.luminance(of: image, behind: CGRect(x: 0.2, y: 0.8, width: 0.6, height: 0.15))) - expected) < 0.02)
        #expect(abs(try #require(KaraokePicture.luminance(of: image, behind: CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.15))) - (1 - expected)) < 0.02)
        #expect(KaraokePicture.luminance(of: image, behind: CGRect(x: 2, y: 2, width: 1, height: 1)) == nil)
    }
}

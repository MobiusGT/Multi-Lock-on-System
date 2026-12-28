import AppKit
import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftUI
import Testing

@Suite("19i Favorites and categories", .serialized)
@MainActor
struct KaraokeBrowserTests {
    private static let usual = KaraokeEffectAmount()

    @Test("Stars and the last presets are kept, listed on top once the cards are shown again, and gone with a deleted preset") func pins() throws {
        let name = "mls-19i-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let shelf = KaraokeAnimationShelf(defaults: defaults), gallery = shelf.gallery, pins = shelf.pins
        #expect(gallery.shelves(of: shelf).first?.title == KaraokePresetCategory.cleanBroadcast.title, "Nothing is pinned yet")
        pins.toggleFavorite("Falling Sakura")
        #expect(pins.isFavorite("Falling Sakura") && gallery.shelves(of: shelf).first?.title != "Favorites", "No card moves under the pointer")
        pins.list()
        #expect(gallery.shelves(of: shelf).first?.title == "Favorites" && gallery.shelves(of: shelf).first?.presets.map(\.name) == ["Falling Sakura"])

        let used = KaraokeAnimationPreset.curated.prefix(14)
        for preset in used { shelf.noteUse(of: .init(fill: preset.fill ?? .kf, animation: preset.animation), named: preset.name) }
        shelf.noteUse(of: .init(fill: used[3].fill ?? .kf, animation: used[3].animation), named: used[3].name)
        #expect(pins.recent.count == KaraokePins.recentLimit && pins.recent.first == used[3].name && Set(pins.recent).count == pins.recent.count)
        gallery.filter = .recent
        pins.list()
        #expect(gallery.shelves(of: shelf).map(\.title) == ["Recently Used"] && gallery.shelves(of: shelf)[0].presets.map(\.name) == pins.recent)
        // A search finds a pinned preset once.
        (gallery.filter, gallery.search) = (.all, "Falling Sakura")
        #expect(gallery.shelves(of: shelf).flatMap(\.presets).count { $0.name == "Falling Sakura" } == 1)

        shelf.save(.init(animation: KaraokeAnimation(beats: [.pop: .init(intensity: 1.35)])), named: "Mine")
        pins.toggleFavorite("Mine")
        let next = KaraokeAnimationShelf(defaults: defaults)
        #expect(next.pins.favorites == ["Falling Sakura", "Mine"] && next.pins.recent == pins.recent)
        next.gallery.filter = .favorites
        #expect(next.gallery.shelves(of: next)[0].presets.map(\.name) == ["Falling Sakura", "Mine"])
        next.delete(named: "Mine")
        next.pins.toggleFavorite("Falling Sakura")
        next.pins.list()
        #expect(next.gallery.shelves(of: next).isEmpty)
        // Without a place to keep them, as in tests, nothing is written.
        KaraokePins(defaults: nil).toggleFavorite("Mine")
        #expect(UserDefaults.standard.stringArray(forKey: KaraokePins.favoritesKey)?.contains("Mine") != true)
    }

    @Test("Every effect of every slot is in one category of its part, and a search opens what it finds") func browser() {
        let browser = KaraokeEffectBrowser(), plain = KaraokeAnimationChoice()
        func titles(_ part: KaraokeEffectBrowser.Part) -> [String] { part.groups.flatMap(\.options).map(\.title) }
        #expect(Set(titles(.entrance)) == Set(KaraokeLineEffect.allCases.map(\.title)) && titles(.entrance).count == KaraokeLineEffect.allCases.count)
        #expect(titles(.exit).count == KaraokeLineEffect.allCases.count && titles(.backdrop).count == BackdropPopVariant.allCases.count)
        #expect(Set(titles(.fill)).isSuperset(of: KaraokeFillMode.allCases.map(\.title)) && Set(titles(.beat)).isSuperset(of: KaraokeBeatEffect.allCases.map(\.title)))
        #expect(Set(titles(.beat)).isSuperset(of: PopReturnVariant.allCases.map(\.title) + GlowOutlineVariant.allCases.map(\.title) + PopOffStructure.allCases.map(\.title)))
        #expect(titles(.particles).count == KaraokeParticleShape.allCases.count + KaraokeParticlePath.allCases.count)
        // 19n
        #expect(titles(.signature).count == 45 && Set(titles(.signature)) == Set(KaraokeSignatureFXKind.allCases.map(\.title)))
        for part in KaraokeEffectBrowser.Part.allCases { #expect(Set(part.groups.map(\.title)).count == part.groups.count) }

        // Closed at first. A part opens with what is used in it.
        #expect(browser.parts == KaraokeEffectBrowser.Part.allCases && !browser.isOpen(.part(.beat)))
        var choice = plain
        choice.animation.beats[.waveRipple] = Self.usual
        browser.set(.part(.beat), isOpen: true, for: choice)
        #expect(browser.isOpen(.part(.beat)) && browser.isOpen(.group(.beat(.kinetic))) && !browser.isOpen(.group(.beat(.color))))
        #expect(KaraokeEffectBrowser.Group.beat(.kinetic).used(in: choice) == [KaraokeBeatEffect.waveRipple.title])

        browser.search = "katana"
        #expect(browser.parts == [.choreography, .entrance, .exit, .fill] && browser.groups(of: .entrance) == [.entrance(.masks)] && browser.groups(of: .fill) == [.fill(.guides)])
        #expect(browser.isOpen(.part(.exit)) && browser.isOpen(.group(.exit(.masks))))
        browser.set(.part(.exit), isOpen: false, for: choice)
        #expect(!browser.isOpen(.part(.exit)) && browser.isOpen(.part(.entrance)))
        browser.search = "hexagon"
        #expect(browser.parts == [.fill, .backdrop, .scene] && browser.isOpen(.part(.backdrop)), "And the trail of hex plates and the scene with a wall of hexagons")
        browser.search = "zzqxnonesuch"
        #expect(browser.parts.isEmpty && browser.results.isEmpty)
        browser.search = ""
        #expect(browser.parts == KaraokeEffectBrowser.Part.allCases && browser.isOpen(.part(.beat)) && !browser.isOpen(.part(.exit)), "As it was before the search")

        browser.open(for: plain)
        #expect(browser.isOpen(.part(.entrance)) && browser.isOpen(.group(.entrance(.fades))) && !browser.isOpen(.part(.beat)))
        choice.animation.choreography = KaraokeLineChoreography(staging: .dualRowStaging)
        browser.open(for: choice)
        #expect(browser.isOpen(.part(.choreography)) && browser.isOpen(.part(.beat)) && !browser.isOpen(.part(.entrance)))
        #expect(KaraokeAnimationEffects.Slot.choreography.used(in: choice.animation) == ["Soft Fade", "Two Rows"])
    }
}

@Suite("19i Choreography of lines and songs", .serialized)
@MainActor
struct KaraokeSongStagingTests {
    private static let slide = KaraokeLineChoreography(entrance: .init(.slide, direction: .left), exit: .init(.whipPanBlur, direction: .right), staging: .alternateSides)

    @Test("A choreography goes to lines in one undo step, skips locked text, and the export shows them before they are sung") func lines() async throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        studio.step { model.setKaraokeAnimation(KaraokeAnimation(choreography: Self.slide), fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation.choreography == Self.slide && studio.cues[1].karaokeRaw == before[1])
        let script = try await studio.script(of: studio.job)
        // The first line starts at 10 s, and nothing is in front of it. The next one is locked, so it stays plain.
        #expect(script.contains("Dialogue: 0,0:00:09.65,") && script.contains(",0:00:13.00,0:00:15.20,"), "\(script.suffix(900))")
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
        #expect(try await !studio.script(of: studio.job).contains("0:00:09.65"))
    }

    @Test("A song gets a choreography and chorus lines in one step each, its template waits, and the season carries both") func song() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let song = try await studio.makeSong()
        await studio.work { model.setSongChoreography(Self.slide, chorus: nil, for: song.id, of: episode, undoManager: studio.undo) }
        let staged = try #require(studio.songs.first)
        #expect(staged.choreography == Self.slide && !staged.needsReapply && staged.effects != song.effects && staged.templates == song.templates && staged.lines.map(\.text) == Studio.lyrics)
        #expect(studio.undo.undoActionName == "Song Choreography" && staged.startMs == song.lines[0].startMs - 350)

        let line = staged.lines[2].id
        await studio.work { model.setChorus(.usualChorus, line: line, in: song.id, of: episode, undoManager: studio.undo) }
        let chorus = try #require(studio.songs.first?.lineChoreographyOverrides[line])
        #expect(chorus.entrance?.effect == .zoomOutSlam && chorus.staging == .alternateSides && studio.songs[0].effects != staged.effects && studio.undo.undoActionName == "Mark Chorus Line")
        // Another chorus reaches the lines that have one.
        let louder = KaraokeLineChoreography(entrance: .init(.flip3D))
        await studio.work { model.setSongChoreography(Self.slide, chorus: louder, for: song.id, of: episode, undoManager: studio.undo) }
        #expect(studio.songs[0].lineChoreographyOverrides.mapValues { $0.entrance?.effect } == [line: .flip3D])
        studio.undo.undo()
        #expect(studio.songs[0].lineChoreographyOverrides[line] == chorus)

        // A line with locked text keeps the way that it has.
        studio.cues[1].cueLocks = .text
        #expect(!model.setChorus(.usualChorus, line: staged.lines[1].id, in: song.id, of: episode, undoManager: studio.undo) && studio.shelf.message?.isError == true)
        await studio.work { model.setChorus(nil, line: line, in: song.id, of: episode, undoManager: studio.undo) }
        #expect(studio.songs[0].lineChoreographyOverrides.isEmpty && studio.songs[0].effects == staged.effects)
        studio.undo.undo()

        // The next episode gets it with the song.
        studio.step { model.carryKaraokeSong(song.id, from: episode, to: [studio.next.uid: (70_000, 0)], undoManager: studio.undo) }
        let carried = try #require(model.karaokeSongs(of: studio.next.uid).first)
        #expect(carried.choreography == Self.slide && carried.lineChoreographyOverrides.count == 1 && carried.effects.count == studio.songs[0].effects.count)
        studio.undo.undo()

        studio.step { model.removeSongChoreography(song.id, of: episode, undoManager: studio.undo) }
        #expect(studio.songs[0].choreography == nil && studio.songs[0].effects == song.effects && studio.undo.undoActionName == "Remove Song Choreography")
        studio.undo.undo()
        #expect(studio.songs[0].choreography == Self.slide)
        // Another template takes its place too.
        await studio.work { model.useTemplate(.init(preset: .starburstPop), for: song.id, of: episode, undoManager: studio.undo) }
        #expect(studio.songs[0].choreography == nil && studio.songs[0].lineChoreographyOverrides.isEmpty && !studio.songs[0].needsReapply)
        for _ in 0..<3 { studio.undo.undo() }
        #expect(studio.songs == [song])
    }

    @Test("Lead-ins and another frame rate change a song in one step, and lines with locked times stay") func songTimes() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let song = try await studio.makeSong()
        studio.cues[2].cueLocks = .timing
        studio.step { model.addSongLeadIns(song.id, of: episode, undoManager: studio.undo) }
        #expect(studio.songs[0].lines.map(\.startMs) == [9_650, 12_650, 16_000, 18_650] && studio.songs[0].needsReapply && studio.undo.undoActionName == "Add Lead-Ins", "\(studio.songs[0].lines.map(\.startMs))")
        #expect(studio.shelf.message?.text.contains("1 locked line skipped") == true)
        studio.undo.undo()
        #expect(studio.songs == [song])

        #expect(!model.resyncKaraokeSong(song.id, of: episode, by: .palToFilm, undoManager: studio.undo) && studio.shelf.message?.isError == true && studio.songs == [song])
        studio.cues[2].cueLocks = []
        #expect(studio.step { model.resyncKaraokeSong(song.id, of: episode, by: .palToFilm, undoManager: studio.undo) })
        #expect(studio.songs[0].lines[0].startMs == 10_430 && !studio.songs[0].needsReapply && studio.songs[0].effects.count == song.effects.count && studio.songs[0].effects[0].startMs != song.effects[0].startMs)
        studio.undo.undo()
        #expect(studio.songs == [song])
    }

    @Test("A preview starts and ends with the choreography, and knows the lines around it") func preview() async throws {
        let studio = try Studio(), model = studio.model, cue = studio.cues[1]
        defer { studio.close() }
        model.setKaraokeAnimation(KaraokeAnimation(choreography: Self.slide), fill: .kf, of: Set(studio.cues.map(\.uid)))
        let neighbors = model.karaokeNeighbors(of: cue)
        #expect(neighbors.map(\.uid) == [0, 2, 3].map { studio.cues[$0].uid })
        var options = try #require(model.lineSubtitleOptions(of: studio.job.uid))
        options.karaokeContext = model.karaokeContext(neighbors)
        let line = LineSubtitle(cue: model.lineSubtitleCue(of: cue), options: options, times: cue.startMs...cue.endMs), script = try #require(await line.script())
        // The line starts with the frame that its video waits at.
        #expect((12_600...12_650).contains(line.shownTimes.lowerBound) && line.shownTimes.upperBound == 15_550, "\(line.shownTimes)")
        // It is the second line, so it comes from the right, as in the export. Alone it would be the first one.
        func comesFromRight(_ script: String) throws -> Bool {
            let row = try #require(script.split(separator: "\n").first { $0.hasPrefix("Dialogue:") && $0.contains("\\move(") })
            let places = try #require(row.firstMatch(of: /\\move\(([-\d.]+),[-\d.]+,([-\d.]+)/))
            return try #require(Double(places.1)) > #require(Double(places.2))
        }
        #expect(try comesFromRight(script))
        options.karaokeContext = []
        #expect(try !comesFromRight(#require(await LineSubtitle(cue: line.cue, options: options, times: line.times).script())))
        let film = try #require(await KaraokeBackdropFilm.film(.line(line)))
        #expect(film.frames.count * film.frameMs >= 2_800)

        // What someone tries out counts for the lines around it too.
        model.editKaraokeAnimation(of: Set(studio.cues.map(\.uid)))
        model.subReviewTools.animations.draft?.choice.animation.choreography?.staging = .dualRowStaging
        #expect(model.karaokeContext(neighbors).allSatisfy { $0.karaoke?.animation.choreography?.staging == .dualRowStaging })
    }
}

@Suite("19i Timing of karaoke lines", .serialized)
@MainActor
struct KaraokeTimingToolTests {
    @Test("A line is split at a syllable and merged again without losing a hundredth of a second, one undo step each") func splitAndMerge() throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo, cue = studio.cues[0], episode = studio.job.uid
        defer { studio.close() }
        let old = try #require(cue.karaoke), raw = studio.cues.map(\.karaokeRaw), place = try #require(old.syllables.firstIndex { $0.text.hasPrefix("ta") })
        let second = try #require(studio.step { model.splitKaraokeLine(cue.uid, beforeSyllable: place, undoManager: undo) }), other = try #require(model.fetchCue(uid: second))
        #expect(cue.editedText == "kumo wo" && other.editedText == "tatakeba" && other.song == cue.song && cue.endMs == other.startMs && other.endMs == 12_000)
        #expect(try #require(cue.karaoke).syllables.map(\.durationCs) + #require(other.karaoke).syllables.map(\.durationCs) == old.syllables.map(\.durationCs))
        #expect(other.startMs == 10_000 + old.boundaries[place] * 10 && model.fetchCues(for: episode).count == 5)

        #expect(model.nextKaraokeLine(after: cue)?.uid == second && studio.step { model.mergeKaraokeLine(cue.uid, undoManager: undo) })
        #expect(cue.editedText == "kumo wo tatakeba" && cue.endMs == 12_000 && model.fetchCues(for: episode).count == 4)
        #expect(cue.karaoke?.boundaries == old.boundaries && cue.karaoke?.fits(cue.editedText) == true)
        undo.undo()
        #expect(model.fetchCues(for: episode).count == 5 && cue.editedText == "kumo wo")
        undo.undo()
        #expect(model.fetchCues(for: episode).map(\.karaokeRaw) == raw && cue.editedText == "kumo wo tatakeba" && !undo.canUndo)

        // Two lines with a pause between them.
        #expect(studio.step { model.mergeKaraokeLine(cue.uid, undoManager: undo) })
        #expect(cue.editedText == "kumo wo tatakeba neko ga warau yo" && cue.startMs == 10_000 && cue.endMs == 15_200)
        undo.undo()
        #expect(model.fetchCues(for: episode).map(\.karaokeRaw) == raw)
    }

    @Test("A locked line is never split or merged, and a tool says why it did nothing") func locks() throws {
        let studio = try Studio(), model = studio.model, cue = studio.cues[0], raw = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        for locks in [CueLockFlags.text, .startTime, .endTime] {
            studio.cues[1].cueLocks = locks
            #expect(model.splitKaraokeLine(studio.cues[1].uid, beforeSyllable: 1, undoManager: studio.undo) == nil)
            #expect(!model.mergeKaraokeLine(cue.uid, undoManager: studio.undo) && !model.mergeKaraokeLine(studio.cues[1].uid, undoManager: studio.undo))
        }
        #expect(model.splitKaraokeLine(cue.uid, beforeSyllable: 0, undoManager: studio.undo) == nil && !model.mergeKaraokeLine(studio.cues[3].uid, undoManager: studio.undo))
        #expect(studio.cues.map(\.karaokeRaw) == raw && !studio.undo.canUndo && model.fetchCues(for: studio.job.uid).count == 4)
    }

    @Test("Lead-ins use the free time before a line, and the first syllable stays at its moment") func leadIns() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), old = studio.cues.map { ($0.startMs, $0.karaoke!.boundaries) }
        defer { studio.close() }
        studio.cues[2].cueLocks = .timing
        let result = studio.step { model.addKaraokeLeadIns(to: all, undoManager: studio.undo) }
        #expect(result == CueToolResult(changed: 3, skippedLocked: 1) && studio.cues.map(\.startMs) == [9_650, 12_650, 16_000, 18_650], "\(studio.cues.map(\.startMs))")
        for (cue, before) in zip(studio.cues, old) { #expect(cue.karaoke?.boundaries.map { cue.startMs + $0 * 10 } == before.1.map { before.0 + $0 * 10 }) }
        #expect(model.addKaraokeLeadIns(to: [studio.cues[0].uid], undoManager: studio.undo).changed == 0, "It has one already")
        studio.undo.undo()
        #expect(studio.cues.map(\.startMs) == old.map(\.0) && !studio.undo.canUndo)
    }

    @Test("Another frame rate stretches lines and syllables without drift, and back again") func resync() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), old = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[3].cueLocks = .startTime
        let result = studio.step { model.resyncKaraoke(of: all, by: .palToFilm, undoManager: studio.undo) }, ratio = KaraokeResync.palToFilm.ratio
        #expect(result == CueToolResult(changed: 3, skippedLocked: 1) && studio.cues[3].startMs == 19_000 && studio.undo.undoActionName == "Convert Frame Rate")
        for (place, cue) in studio.cues.prefix(3).enumerated() {
            let before = try #require(CueKaraoke(rawValue: old[place])), start = 10_000 + place * 3_000
            #expect(cue.startMs == Int((Double(start) * ratio).rounded()) && cue.karaoke?.fits(cue.editedText) == true)
            for (new, was) in zip(try #require(cue.karaoke).boundaries, before.boundaries) { #expect(abs(Double(cue.startMs + new * 10) - Double(start + was * 10) * ratio) <= 6) }
        }
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == old && studio.cues[0].startMs == 10_000)
    }

    @Test("A song goes out as Enhanced LRC and comes back into another episode with every syllable, in one undo step") func lyrics() async throws {
        let studio = try Studio(), model = studio.model, target = ExtractionJob(title: "Episode 3", sourcePath: "", status: .completed)
        defer { studio.close() }
        studio.container.mainContext.insert(target)
        try studio.container.mainContext.save()
        // One line stands for its whole song.
        let text = model.lyricsFile(of: [studio.cues[1].uid], format: .enhanced), url = studio.folder.appending(path: "song.lrc")
        #expect(text.hasPrefix("[ti:Episode 1]") && text.contains("[00:10.00]<00:10.00>ku") && model.lyricLines(for: [studio.cues[1].uid]).count == 4)
        try FileManager.default.createDirectory(at: studio.folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        studio.undo.beginUndoGrouping()
        await model.importLyrics(at: url, to: target.uid, undoManager: studio.undo)
        studio.undo.endUndoGrouping()
        let cues = model.fetchCues(for: target.uid)
        #expect(cues.map(\.editedText) == Studio.lyrics && cues.map(\.startMs) == studio.cues.map(\.startMs) && cues.allSatisfy { $0.song.isKaraoke })
        #expect(cues.map { $0.karaoke?.boundaries } == studio.cues.map { $0.karaoke?.boundaries } && cues.map(\.index) == [1, 2, 3, 4])
        // Once more adds nothing.
        #expect(model.addLyrics(KaraokeLRCInterchange.parse(text), to: target.uid, undoManager: studio.undo) == CueToolResult(leftAlone: 4))
        studio.undo.undo()
        #expect(model.fetchCues(for: target.uid).isEmpty && !studio.undo.canUndo)

        let plain = model.lyricsFile(of: Set(studio.cues.map(\.uid)), format: .standard)
        #expect(plain.contains("[00:13.00]neko ga warau yo") && !plain.contains("<"))
        try Data("no lyrics".utf8).write(to: url)
        await model.importLyrics(at: url, to: target.uid, undoManager: studio.undo)
        #expect(model.subReviewTools.failure?.title == "No Lyrics Found" && model.fetchCues(for: target.uid).isEmpty)
    }
}

@Suite("19i Whole lines on screen", .serialized, .onScreen)
@MainActor
struct KaraokeChoreographyUITests {
    private func check(_ page: Page, _ name: String) throws {
        _ = try #require(page.buttons(name, role: .checkBox).first, "\(name)").perform(NSSelectorFromString("accessibilityPerformPress"))
    }

    @Test("Customize has the whole line with both of its ways, and a search over every slot", .timeLimit(.minutes(1))) func customize() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, gallery = model.subReviewTools.animations.gallery
        defer { page.close() }
        func choreography() -> KaraokeLineChoreography? { model.karaokeRenderConfig.animation.choreography }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_900))
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        gallery.page = .customize
        func sidePicker() -> NSSegmentedControl? {
            page.views(NSSegmentedControl.self, in: page.window.contentView).first { control in
                (0..<control.segmentCount).map { control.label(forSegment: $0) } == ["Entrance", "Exit", "Whole Line"]
            }
        }
        try await page.press("Entrance & Exit") { sidePicker() != nil }
        let picker = try #require(sidePicker())
        picker.selectedSegment = 2
        try #require(picker.sendAction(picker.action, to: picker.target))
        try await page.wait("Whole Line choices") { !page.buttons("Off").isEmpty }
        #expect(!page.describes("Whole Line Lead-In"))
        try await page.press("Soft Fade") { choreography() == KaraokeLineChoreography(entrance: .usual(.fade, isExit: false)) }
        try await page.press("Current Settings") { !page.buttons("Move the Whole Line", role: .checkBox).isEmpty }
        try await page.wait("Its controls") { choreography() == KaraokeLineChoreography(entrance: .usual(.fade, isExit: false)) && page.describes("Whole Line Lead-In") && page.describes("Entrance Duration") && !page.describes("Exit Duration") }
        #expect(page.window.undoManager?.undoActionName == "Karaoke Animation")
        try check(page, "Leave the Same Way")
        try await page.wait("A way out of its own") { choreography()?.isLinked == false && choreography()?.exit?.effect == .fade && page.describes("Exit Duration") }
        try page.adjust("Whole Line Lead-In", up: true)
        try await page.wait("Earlier") { (choreography()?.leadInMs ?? 0) > 350 && (choreography()?.leadInMs ?? 1).isMultiple(of: 10) }
        model.karaokeAnimationChoice.animation.choreography?.entrance = .init(.slide, unit: .perWord)
        model.karaokeAnimationChoice.animation.choreography?.staging = .dualRowStaging
        try await page.wait("What it needs") { page.describes("Entrance Delay") && page.describes("Entrance Intensity") && !page.buttons("Leave Toward the Same Side", role: .checkBox).isEmpty }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "whole-line")
        #expect(KaraokeAnimationEffects.Slot.choreography.used(in: model.karaokeAnimationChoice.animation) == ["Slide → Soft Fade", "Two Rows"])
        try await page.press("Entrance & Exit") { sidePicker() != nil && !page.describes("Whole Line Lead-In") }

        gallery.effects.search = "sakura"
        try await page.wait("Only the petals") { page.describes("Particles, Backdrops & Scenes") && !page.buttons("Sakura Petal").isEmpty && page.buttons("Entrance & Exit").isEmpty }
        try await page.press("Sakura Petal") { model.karaokeRenderConfig.animation.particles?.shape == .sakuraPetal }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "effect-search")
        gallery.effects.search = "zzqxnonesuch"
        try await page.wait("Nothing") { page.describes("No matching effects") && !page.buttons("Clear Search").isEmpty }
    }

    @Test("A star on a card puts it on top the next time, and a used preset is there too", .timeLimit(.minutes(1))) func favorites() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, shelf = model.subReviewTools.animations
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_500))
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        try check(page, "Favorites")
        try await page.wait("Empty favorites") { page.describes("No favorites yet. Point at a preset and click its star.") }
        shelf.gallery.filter = .category(.magicalGirl)
        try await page.press("Starlight Trail") { model.karaokeRenderConfig.animation.particles != nil }
        #expect(shelf.pins.recent == ["Starlight Trail"])
        shelf.pins.toggleFavorite("Starlight Trail")
        try await page.wait("Its star") { page.buttons("Remove Starlight Trail from Favorites").count == 1 }
        try await page.press("All") { shelf.gallery.filter == .all && page.describes("Recently Used") && page.buttons("Remove Starlight Trail from Favorites").count >= 2 }
        for _ in 0..<4 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "favorites")
        try check(page, "Favorites")
        try await page.wait("Favorite list") { page.buttons("Remove Starlight Trail from Favorites").count == 1 }
        try await page.press("Remove Starlight Trail from Favorites") { shelf.pins.favorites.isEmpty }
        #expect(!page.buttons("Starlight Trail").isEmpty, "It stays until the list is shown again")
    }

    @Test("The card of a song applies a choreography, stars its chorus, and takes it away again", .timeLimit(.minutes(1))) func song() async throws {
        let studio = try Studio(), model = studio.model, page = try Page(lines: 1, mode: .compact)
        defer {
            page.close()
            studio.close()
        }
        let song = try await studio.makeSong()
        model.karaokeJobUID = studio.job.uid
        studio.shelf.open = [song.id]
        page.show(ScrollView { KaraokeSongsCard().padding(Space.margin) }.environment(model).background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_700))
        try await page.press("Choreography · None") { page.isEnabled("Apply to Song") == true && page.buttons("Chorus Line", role: .checkBox).isEmpty }
        try await page.press("Apply to Song") { studio.songs[0].choreography?.entrance?.effect == .slide }
        await studio.shelf.finish()
        try await page.wait("The chorus and the way back") { !page.buttons("Use Template Again").isEmpty && page.buttons("Chorus Line", role: .checkBox).count == 4 && page.isEnabled("Apply to Song") == false }
        try check(page, "Chorus Line")
        try await page.wait("A chorus line") { studio.songs[0].lineChoreographyOverrides.count == 1 }
        await studio.shelf.finish()
        for _ in 0..<4 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "song-choreography")
        try await page.press("Use Template Again") { studio.songs[0].choreography == nil }
        #expect(studio.songs[0].effects == song.effects && studio.songs[0].lineChoreographyOverrides.isEmpty)

        try await page.press("Convert Frame Rate…") { page.window.shownSheet != nil }
        try await page.wait("Its button") { page.isEnabled("Convert") == true }
        KaraokeLibraryUITests.shoot(page.window.shownSheet?.contentView, "frame-rate")
        try await page.press("Convert") { page.window.shownSheet == nil }
        #expect(studio.songs[0].lines[0].startMs == 10_430)
    }
}

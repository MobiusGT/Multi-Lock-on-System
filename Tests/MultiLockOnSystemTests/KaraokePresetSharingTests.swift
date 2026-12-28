import AppKit
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// A cloud of two colors, drawn for these tests (CC0).
private let cloudSVG = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><circle cx="20" cy="36" r="16" fill="#3366FF"/><rect x="20" y="28" width="32" height="24" rx="8" fill="#FFCC00"/></svg>
"""

@Suite("19j Presets of the user", .serialized)
@MainActor
struct KaraokePresetSharingTests {
    private func preset(_ name: String, pack: String = "", style: KaraokeStyle? = nil) -> KaraokeAnimationPreset {
        KaraokeAnimationPreset(name: name, fill: .ko, animation: KaraokeAnimation(beats: [.pop: .init(intensity: 1.35)]), extras: KaraokePresetExtras(pack: pack, style: style))
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "mls-19j-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Where they are

    @Test("Presets of before move from the settings into a file beside the projects, and nothing is lost when that fails") func migration() async throws {
        let name = "mls-19j-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name)), folder = try folder()
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let old = KaraokeAnimationShelf(defaults: defaults), store = KaraokePresetStore(layout: ProjectStorageLayout(baseURL: folder))
        old.save(.init(fill: .ko, animation: preset("").animation), named: "Mine")
        #expect(defaults.data(forKey: KaraokeAnimationShelf.key) != nil && !store.url.path.contains("Cache"))

        // A file in the place of the folder: they stay in the settings.
        let broken = KaraokePresetStore(layout: ProjectStorageLayout(baseURL: folder.appending(path: "file")))
        try Data().write(to: folder.appending(path: "file"))
        let failed = KaraokeAnimationShelf(defaults: defaults)
        failed.keep(in: broken)
        await failed.finishSaving()
        #expect(failed.saved.map(\.name) == ["Mine"] && defaults.data(forKey: KaraokeAnimationShelf.key) != nil)

        let shelf = KaraokeAnimationShelf(defaults: defaults)
        shelf.keep(in: store)
        #expect(shelf.isReading && shelf.saved.map(\.name) == ["Mine"], "20b: the file is read away from the main thread")
        await shelf.finishSaving()
        #expect(shelf.saved.map(\.name) == ["Mine"] && defaults.data(forKey: KaraokeAnimationShelf.key) == nil && shelf.message == nil)
        shelf.put(preset("Other"))
        await shelf.finishSaving()
        let next = KaraokeAnimationShelf(defaults: defaults)
        next.keep(in: store)
        await next.finishSaving()
        #expect(next.saved == shelf.saved && next.saved.count == 2)

        // A damaged file is put aside, and the next change does not write over it.
        try Data("{}".utf8).write(to: store.url)
        let damaged = KaraokeAnimationShelf(defaults: defaults)
        damaged.keep(in: store)
        await damaged.finishSaving()
        #expect(damaged.saved.isEmpty && damaged.message?.isError == true)
        damaged.put(preset("New"))
        await damaged.finishSaving()
        let files = try FileManager.default.contentsOfDirectory(atPath: store.url.deletingLastPathComponent().path), kept = try store.load()
        #expect(files.count == 2 && files.contains { $0.contains("damaged") } && kept?.map(\.name) == ["New"])
    }

    @Test("Make, change, copy and delete are one undo step each, and each one is on its way to the file at once") func workflow() async throws {
        let studio = try Studio(), shelf = studio.model.subReviewTools.animations, undo = studio.undo, store = KaraokePresetStore(layout: studio.model.projectStorage)
        defer { studio.close() }
        func names() async throws -> [String] {
            await shelf.finishSaving()
            return try store.load()?.map(\.name) ?? []
        }
        shelf.pins.toggleFavorite("Mine")
        studio.step { shelf.save(.init(fill: .ko, animation: preset("").animation), named: " Mine ", undoManager: undo) }
        #expect(try await names() == ["Mine"] && shelf.isSaved("Mine") && shelf.freeName("Mine") == "Mine Copy")
        studio.step { _ = shelf.duplicate(shelf.saved[0], undoManager: undo) }
        var changed = shelf.saved[1]
        (changed.name, changed.extras) = ("Neon", KaraokePresetExtras(pack: "City", author: "Mika", tags: ["luminouscity"]))
        studio.step { shelf.put(changed, for: "Mine Copy", undoManager: undo) }
        #expect(try await names() == ["Mine", "Neon"] && shelf.packs == ["City"] && undo.undoActionName == "Save Preset")
        // The effects change, and the pack and the notes stay.
        studio.step { shelf.save(.init(animation: KaraokeAnimation(beats: [.hop: .init()])), named: "Neon", undoManager: undo) }
        #expect(shelf.savedPreset(named: "Neon")?.extras?.pack == "City" && shelf.savedPreset(named: "Neon")?.animation.beats[.hop] != nil)
        shelf.gallery.filter = .custom
        #expect(shelf.gallery.shelves(of: shelf).map(\.title) == ["Custom", "Pack · City"])
        (shelf.gallery.filter, shelf.gallery.search) = (.all, "luminouscity")
        #expect(shelf.gallery.shelves(of: shelf).flatMap(\.presets).map(\.name) == ["Neon"], "Tags are found too")
        studio.step { shelf.delete(named: "Mine", undoManager: undo) }
        #expect(try await names() == ["Neon"] && undo.undoActionName == "Delete Preset")
        for expected in [["Mine", "Neon"], ["Mine", "Neon"], ["Mine", "Mine Copy"], ["Mine"], []] {
            undo.undo()
            #expect(try await names() == expected && shelf.saved.map(\.name) == expected)
        }
        undo.redo()
        #expect(try await names() == ["Mine"])
        // One of the app can be copied but never changed or deleted.
        shelf.delete(named: "Falling Sakura", undoManager: undo)
        let sakura = try #require(shelf.preset(named: "Falling Sakura"))
        #expect(shelf.duplicate(sakura) == "Falling Sakura Copy" && shelf.savedPreset(named: "Falling Sakura Copy")?.animation == sakura.animation)
    }

    @Test("A preset with a font gives it to the lines and to the Karaoke page, and one without leaves theirs alone") func look() throws {
        let studio = try Studio(), model = studio.model, shelf = model.subReviewTools.animations, all = Set(studio.cues.map(\.uid)), undo = studio.undo
        defer { studio.close() }
        let round = preset("Round", style: KaraokeStyle(name: "Round", fontName: "Avenir Next", fontSize: 72, isBold: true, outlineWidth: 5)), plain = preset("Plain")
        shelf.put(round)
        shelf.put(plain)
        let colors = try #require(studio.cues[0].karaoke?.style.primaryHex), raw = studio.cues.map(\.karaokeRaw)
        var choice = shelf.choice(fill: .kf, style: try #require(studio.cues[0].karaoke?.style))
        #expect(choice.look == nil)
        choice.use(round)
        #expect(choice.matches(round) && shelf.preset(for: choice)?.name == "Round")
        studio.cues[1].cueLocks = .text
        studio.step { model.setKaraokeAnimation(choice.animation, fill: choice.fill, palette: choice.palette, look: choice.look, of: all, undoManager: undo) }
        let style = try #require(studio.cues[0].karaoke?.style)
        #expect(style.fontName == "Avenir Next" && style.fontSize == 72 && style.outlineWidth == 5 && style.primaryHex == colors && style.animation == round.animation)
        #expect(studio.cues[1].karaokeRaw == raw[1] && shelf.choice(fill: .ko, style: style).look == round.extras?.style)
        choice.use(plain)
        studio.step { model.setKaraokeAnimation(choice.animation, fill: choice.fill, look: choice.look, of: all, undoManager: undo) }
        #expect(studio.cues[0].karaoke?.style.fontName == "Avenir Next", "Nobody asked for another font")
        undo.undo()
        undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == raw)

        let before = model.karaokeRenderConfig
        var page = model.karaokeAnimationChoice
        page.use(round)
        model.karaokeAnimationChoice = page
        #expect(model.karaokeRenderConfig.style(named: "").fontName == "Avenir Next" && model.karaokeAnimationChoice.look == round.extras?.style)
        page.use(plain)
        model.karaokeAnimationChoice = page
        #expect(model.karaokeRenderConfig.style(named: "").fontName == before.style(named: "").fontName && model.karaokeAnimationChoice.look == nil)
    }

    // MARK: Files

    @Test("A pack goes into a `.gatx` file and comes into another library, also from capital letters", arguments: ["gatx", "GATX"]) func files(_ kind: String) async throws {
        let folder = try folder(), shelf = KaraokeAnimationShelf(defaults: nil), other = KaraokeAnimationShelf(defaults: nil), undo = UndoManager()
        defer { try? FileManager.default.removeItem(at: folder) }
        undo.groupsByEvent = false
        var glow = preset("Glow", pack: "City")
        glow.extras?.author = "Mika"
        for one in [glow, preset("Pop", pack: "City"), preset("Alone")] { shelf.put(one) }
        let pack = shelf.document(ofPack: "City"), url = folder.appending(path: "city.\(kind)")
        #expect(pack.presets.map(\.name) == ["Glow", "Pop"] && pack.author == "Mika" && pack.fileName == "City.gatx" && shelf.document(ofPack: nil).presets.count == 3)
        await shelf.write(pack, to: url)
        #expect(shelf.message == .init(text: "Exported 2 presets to city.\(kind)."))
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(root["format"] as? String == "mls-gatx" && root["schemaVersion"] as? Int == 1)

        await other.open(files: [url])
        let found = try #require(other.importing)
        #expect(found.presets == pack.presets && found.changes.isEmpty && found.files == ["city.\(kind)"] && other.saved.isEmpty, "Nothing is kept before Import")
        undo.beginUndoGrouping()
        other.take(found, onConflict: .keepBoth, undoManager: undo)
        undo.endUndoGrouping()
        #expect(other.saved == pack.presets && other.message?.text == "Added 2 presets." && other.gallery.filter == .custom && undo.undoActionName == "Import Presets")
        // The same presets once more are not new ones, and others with their names wait for an answer.
        other.take(found, onConflict: .keepBoth, undoManager: nil)
        #expect(other.saved == pack.presets && other.message?.text == "Skipped 2 presets.")
        var changed = found
        for place in changed.presets.indices { changed.presets[place].extras?.notes = "Newer" }
        for (conflict, count, text) in [(KaraokePresetConflict.skip, 2, "Skipped 2 presets."), (.replace, 2, "Replaced 2 presets."), (.keepBoth, 4, "Added 2 presets.")] {
            other.take(changed, onConflict: conflict, undoManager: nil)
            #expect(other.saved.count == count && other.message?.text == text, "\(conflict): \(other.message?.text ?? "")")
            if conflict == .replace { for place in changed.presets.indices { changed.presets[place].extras?.notes = "Newest" } }
        }
        #expect(Set(other.saved.map(\.name)).count == 4)
    }

    @Test("Files that are something else are named, and the good ones beside them still open") func problems() async throws {
        let folder = try folder(), shelf = KaraokeAnimationShelf(defaults: nil)
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = folder.appending(path: "good.gatx"), bad = folder.appending(path: "bad.gatx"), text = folder.appending(path: "notes.txt")
        await shelf.write(.init(preset("Pop")), to: good)
        try Data("[]".utf8).write(to: bad)
        try Data("Soup".utf8).write(to: text)
        await shelf.open(files: [bad])
        #expect(shelf.importing == nil && shelf.message == .init(text: KaraokeGATXError.notGATX.localizedDescription, isError: true))
        await shelf.open(files: [bad, text, good, folder.appending(path: "gone.gatx")])
        #expect(shelf.importing?.presets.map(\.name) == ["Pop"] && ["bad.gatx:", "notes.txt:", "gone.gatx:"].allSatisfy { shelf.message?.text.contains($0) == true })
        await shelf.write(.init(preset("Pop")), to: folder.appending(path: "none/none.gatx"))
        #expect(shelf.message?.isError == true)
    }

    // MARK: Icons

    @Test("An SVG file is read under its name, and other files say what is wrong") func icons() throws {
        let folder = try folder(), url = folder.appending(path: "Cloud.svg"), other = folder.appending(path: "other.svg")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(cloudSVG.utf8).write(to: url)
        try Data("soup".utf8).write(to: other)
        let icon = try KaraokeIconFile.read(url).icon
        #expect(icon.name == "Cloud" && icon.colors == ["#3366FF", "#FFCC00"] && icon.layers.count == 2)
        #expect(throws: KaraokeSVGError.notSVG) { try KaraokeIconFile.read(other) }
        #expect(throws: (any Error).self) { try KaraokeIconFile.read(folder.appending(path: "gone.svg")) }
    }

    // MARK: The archive

    @Test("A `.stts` archive brings back a song with its vocalists, its place and its icons, and `verify-archive` finds nothing wrong") func archive() async throws {
        let studio = try Studio(), fresh = try Studio(), model = studio.model, undo = studio.undo, folder = try folder()
        defer { studio.close(); fresh.close(); try? FileManager.default.removeItem(at: folder) }
        let song = try await studio.makeSong(), icon = try KaraokeSVGImporter.icon(from: Data(cloudSVG.utf8), name: "Cloud").icon
        studio.step { model.addVocalist(.lead, to: song.id, of: studio.job.uid, undoManager: undo) }
        _ = studio.step { model.changeVocalists(song.id, of: studio.job.uid, name: "", undoManager: undo) { $0.profiles[0].style.animation = KaraokeAnimation(particles: KaraokeParticleLayer(icon: icon)) } }
        _ = studio.step { model.assignVocalists([studio.songs[0].cast!.profiles[0].id], to: [song.lines[0].id], in: song.id, of: studio.job.uid, undoManager: undo) }
        await studio.work { model.reapplyKaraokeSong(song.id, of: studio.job.uid, undoManager: undo) }
        _ = studio.step { model.placeKaraokeSong(song.id, of: studio.job.uid, at: .init(y: -40), undoManager: undo) }
        let url = folder.appending(path: "clouds.\(ProjectArchiveEngine.pathExtension)")
        try await model.exportProjectArchive(for: studio.job, to: url)
        #expect(url.pathExtension == "stts")
        let output = MLSCLICommandEngine.run(arguments: ["verify-archive", url.path])
        #expect(output.exitCode == .success, "\(output)")
        let copy = try #require(try await fresh.model.restoreProjectArchive(from: url)), songs = try #require(fresh.model.zgmfxStore.loadKaraokeState(jobUID: copy.uid)?.importedBlocks)
        // The copy has cues of its own, and its song belongs to those. Everything else is the same, down to the code of the template.
        var original = studio.songs
        let cues = Set(fresh.model.fetchCues(for: copy.uid).map(\.uid)), sources = songs[0].lines.compactMap(\.sourceCueID)
        #expect(sources.count == songs[0].lines.count && cues.isSuperset(of: sources))
        for place in original[0].lines.indices { original[0].lines[place].sourceCueID = songs[0].lines[place].sourceCueID }
        original[0].needsReapply = studio.songs[0].needsReapply
        #expect(!songs[0].templates.isEmpty && songs == original)
        #expect(songs[0].cast?.profiles[0].style.animation.particles?.icon == icon && songs[0].placement?.y == -40)
        // Under another extension it is no archive of the app.
        let renamed = folder.appending(path: "clouds.zip")
        try FileManager.default.copyItem(at: url, to: renamed)
        await #expect(throws: (any Error).self) { _ = try await fresh.model.restoreProjectArchive(from: renamed) }
    }

    @Test("No file of the app, its tests or its guides names the extension of before") func noLegacyExtension() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(), old = ["mls", "archive"].joined(separator: "o").replacing("mlso", with: "mlos")
        #expect(old.count == 11)
        var read = 0
        for part in ["Sources", "Tests", "docs", "design", "tools", "README.md", "AGENTS.md", "CLAUDE.md", "build.sh"] {
            let start = root.appending(path: part), files = [start] + (FileManager.default.enumerator(at: start, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            for file in files where ["swift", "md", "sh", "zsh", "in", "py"].contains(file.pathExtension) {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                read += 1
                #expect(!text.lowercased().contains(old), "\(file.lastPathComponent)")
            }
        }
        #expect(read > 500)
    }
}

/// What libass draws for icons, readings and vocalists.
@Suite("19j Icons, readings and vocalists in libass", .serialized)
@MainActor
struct KaraokeVocalistRenderTests {
    private struct Shot {
        var ink = 0
        /// How many pixels are near a color.
        var near: [String: Int] = [:]
        var bounds = CGRect.null
    }

    private func shots(_ script: String, at times: [Double], colors: [String] = []) async throws -> [Shot] {
        let request = ASSBitmapRasterizationRequest(
            script: .string(script), canvasSize: VideoSize(width: 1_280, height: 720), times: .seconds(times), configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        let wanted = try colors.map { hex in (hex, try [1, 3, 5].map { try #require(Int(hex.dropFirst($0).prefix(2), radix: 16)) }) }
        var found: [Shot] = []
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            var shot = Shot()
            if !frame.isEmpty {
                shot.bounds = frame.placementRect
                frame.rgbaData.withUnsafeBytes { raw in
                    for y in 0..<frame.height {
                        for x in 0..<frame.width {
                            let pixel = y * frame.bytesPerRow + x * 4
                            guard raw[pixel + 3] > 200 else { continue }
                            shot.ink += 1
                            for (name, color) in wanted where (0..<3).allSatisfy({ abs(Int(raw[pixel + $0]) - color[$0]) < 24 }) { shot.near[name, default: 0] += 1 }
                        }
                    }
                }
            }
            found.append(shot)
        }
        return found
    }

    private func script(_ animation: KaraokeAnimation) throws -> String {
        var karaoke = try #require(CueKaraoke(evenly: "kumo wo", durationMs: 2_000, tagStyle: .kf, style: KaraokeStyle(fontSize: 90, animation: animation)))
        karaoke.leadCs = 50
        return ASSExporter.render([ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 4_000, text: "kumo wo", karaoke: karaoke)], options: SubtitleExportOptions(videoWidth: 1_280, videoHeight: 720))
    }

    @Test("An icon has all of its colors as a ball, as particles and behind the syllables") func icons() async throws {
        let icon = try KaraokeSVGImporter.icon(from: Data(cloudSVG.utf8), name: "Cloud").icon, colors = ["#3366FF", "#FFCC00"]
        let uses = [
            KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon), KaraokeAnimation(particles: KaraokeParticleLayer(density: 1, scale: 2, icon: icon)),
            KaraokeAnimation(backdrop: BehindSyllableBackdrop(variant: .solidStampPop, opacity: 1, icon: icon)),
        ]
        for animation in uses {
            let shots = try await shots(script(animation), at: Array(stride(from: 1.55, to: 3.5, by: 0.15)), colors: colors)
            for color in colors { #expect(shots.contains { ($0.near[color] ?? 0) > 12 }, "\(color) of \(animation)") }
        }
        // Without an icon none of it is there.
        let plain = try await shots(script(.none), at: [2, 3], colors: colors)
        #expect(plain.allSatisfy { ($0.near["#3366FF"] ?? 0) == 0 && $0.ink > 500 })
    }

    @Test("Vocalists have their own colors, together they have both, and readings stand above their kanji") func vocalists() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, undo = studio.undo
        defer { studio.close() }
        let song = try await studio.makeSong(), lines = song.lines
        for _ in 0..<2 { studio.step { model.addVocalist(.lead, to: song.id, of: episode, undoManager: undo) } }
        let ids = studio.songs[0].cast!.profiles.map(\.id), colors = ["#22CC44", "#DD44CC"]
        _ = studio.step { model.changeVocalists(song.id, of: episode, name: "", undoManager: undo) { cast in
            for place in 0...1 { (cast.profiles[place].style.primaryHex, cast.profiles[place].style.secondaryHex, cast.profiles[place].style.fontSize) = (colors[place], colors[place], 100) }
        } }
        for (line, singers) in zip(lines, [[ids[0]], [ids[1]], ids]) { _ = studio.step { model.assignVocalists(singers, to: [line.id], in: song.id, of: episode, undoManager: undo) } }
        var timer = KaraokeKanjiTimer(source: lines[3].karaoke, text: "踊る僕らは")
        timer.linkSuggestions()
        _ = studio.step { model.setSongKanji(timer.karaoke(), from: lines[3].id, to: .source, in: song.id, of: episode, undoManager: undo) }
        await studio.work { model.reapplyKaraokeSong(song.id, of: episode, undoManager: undo) }
        #expect(!studio.songs[0].needsReapply, "\(studio.shelf.message?.text ?? "")")
        let script = try await studio.script(of: studio.job), shots = try await shots(script, at: [11, 14, 18.3], colors: colors)
        #expect(shots[0].near[colors[0]] ?? 0 > 300 && shots[0].near[colors[1]] ?? 0 == 0, "\(shots)")
        #expect(shots[1].near[colors[1]] ?? 0 > 300 && shots[1].near[colors[0]] ?? 0 == 0)
        #expect(shots[2].near[colors[0]] ?? 0 > 100 && shots[2].near[colors[1]] ?? 0 > 40, "\(shots[2])")
    }
}

/// The new views in a window off the screen. `SHOTS` is a folder for pictures of them.
@Suite("19j Karaoke views", .serialized, .onScreen)
@MainActor
struct KaraokeVocalistPageTests {
    /// A page with sung lines, their song, and two vocalists in it.
    private func page() async throws -> (page: Page, song: ImportedKaraokeBlock, episode: UUID) {
        let page = try Page(lines: 3, mode: .compact), model = page.model
        for (cue, text) in zip(page.cues, Studio.lyrics) { (cue.editedText, cue.song) = (text, SongTag(section: .op, isKaraoke: true)) }
        model.selectedCueUID = page.cues[0].uid
        model.spaceSyllablesEvenly(in: Set(page.cues.map(\.uid)))
        model.makeKaraokeSong(from: Set(page.cues.map(\.uid)), with: .init(), undoManager: nil)
        let episode = page.cues[0].jobUID
        try await page.wait("The song") { !model.karaokeSongs(of: episode).isEmpty && model.subReviewTools.songs.working == nil }
        let song = model.karaokeSongs(of: episode)[0]
        for role in [KaraokeVocalistRole.lead, .duet] { model.addVocalist(role, to: song.id, of: episode, undoManager: nil) }
        model.openKaraokeSong(song.id, of: episode)
        return (page, song, episode)
    }

    private func check(_ page: Page, _ name: String, _ isDone: () -> Bool) async throws {
        try await page.wait("A checkbox “\(name)”") { !page.buttons(name, role: .checkBox).isEmpty }
        _ = page.buttons(name, role: .checkBox)[0].perform(NSSelectorFromString("accessibilityPerformPress"))
        try await page.wait("“\(name)” does its work", isDone)
    }

    @Test("A Song Block has its vocalists, who sings what, and its place", .timeLimit(.minutes(1))) func vocalists() async throws {
        let (page, song, episode) = try await page(), model = page.model, shelf = model.subReviewTools.songs
        defer { page.close() }
        func cast() -> KaraokeVocalistCast? { model.karaokeSong(song.id, of: episode)?.cast }
        shelf.open = [song.id]
        model.assignVocalists([cast()!.profiles[1].id], to: [song.lines[1].id], in: song.id, of: episode, undoManager: nil)
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 2_400))
        try await page.press("Vocalists · Vocalist A, Vocalist B") { !page.buttons("♦ Vocalist A · Lead · 0 lines").isEmpty || page.describes("♦ Vocalist A · Lead · 0 lines") }
        try await page.wait("The hint") { page.describes("Re-Apply Needed") || page.describes("Draw Needed") }
        try await check(page, "Signs") { cast()?.showsSymbols == true }
        try await check(page, "Rows for Duets") { cast()?.hasLanes == true }
        #expect(page.window.undoManager?.undoActionName == "Rows for Duets")
        try await page.press("♦ Vocalist A · Lead · 0 lines") { !page.buttons("Effects…").isEmpty }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "vocalists")
        try await check(page, "Place on Video") { shelf.placing == song.id }
        try await page.press("Remove Vocalist B") { cast()?.profiles.count == 1 }
        #expect(page.window.undoManager?.undoActionName == "Remove Vocalist")
        page.window.undoManager?.undo()
        #expect(cast()?.profiles.count == 2)
        await model.teardownAllPlaybackControllers()
    }

    @Test("The frame on the video is around the lyrics, follows the song, and says why a locked one stays", .timeLimit(.minutes(1))) func placement() async throws {
        let (page, song, episode) = try await page(), model = page.model, shelf = model.subReviewTools.songs, picture = CGRect(x: 80, y: 20, width: 640, height: 360)
        defer { page.close() }
        page.show(ZStack { Color.black; KaraokePlacementHandles(picture: picture) }, size: CGSize(width: 800, height: 400))
        try await page.settle()
        #expect(page.frame(describedAs: "Place of OP") == nil, "Only while Place on Video is on")
        shelf.placing = song.id
        try await page.wait("The frame") { page.frame(describedAs: "Place of OP") != nil && page.describes("0 across, 0 down") }
        let box = try #require(song.lyricBox(song.startMs...song.endMs)), frame = try #require(page.frame(describedAs: "Place of OP"))
        #expect(abs(frame.minX - picture.minX - box.minX * 640) < 1.5 && abs(frame.maxY - picture.minY - box.maxY * 360) < 1.5 && picture.contains(frame), "\(frame) for \(box)")
        #expect(page.frame(describedAs: "Space between the rows of OP") == nil)
        KaraokeLibraryUITests.shoot(page.window.contentView, "placement")
        model.placeKaraokeSong(song.id, of: episode, at: .init(y: -Double(song.playResY) / 4), undoManager: nil)
        try await page.wait("A quarter of the picture higher") { page.frame(describedAs: "Place of OP").map { abs($0.minY - frame.minY + 90) < 1.5 } == true }
        model.changeVocalists(song.id, of: episode, name: "", undoManager: nil) { $0.hasLanes = true }
        model.assignVocalists([model.karaokeSongs(of: episode)[0].cast!.profiles[0].id], to: [song.lines[0].id], in: song.id, of: episode, undoManager: nil)
        try await page.wait("Its rows") { page.frame(describedAs: "Space between the rows of OP") != nil }
        page.cues[2].cueLocks = .text
        await model.readKaraokeSongs(of: episode)
        try await page.wait("The reason") { page.describes("1 line is locked in Sub Review, so OP stays in its place.") && page.frame(describedAs: "Space between the rows of OP") == nil }
    }

    @Test("Effects of one vocalist and the Kanji Timer are sheets that change nothing before Apply", .timeLimit(.minutes(1))) func sheets() async throws {
        let (page, song, episode) = try await page(), model = page.model, shelf = model.subReviewTools.songs
        defer { page.close() }
        shelf.open = [song.id]
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_600))
        try await page.wait("The song") { !page.buttons("Kanji Timer").isEmpty }
        let before = model.karaokeSongs(of: episode)
        shelf.dressing = .init(song: song.id, episode: episode, profile: before[0].cast!.profiles[0].id)
        try await page.wait("The effects") { page.window.shownSheet != nil }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.shownSheet?.contentView, "vocalist-effects")
        try await page.press("Cancel") { page.window.shownSheet == nil }
        #expect(model.karaokeSongs(of: episode) == before)

        try await page.press("Kanji Timer") { page.window.shownSheet != nil }
        try await page.wait("The field") { page.window.shownSheet.map { !page.views(NSTextField.self, in: $0.contentView).isEmpty } == true }
        #expect(page.isEnabled("Apply") == false)
        for _ in 0..<2 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.shownSheet?.contentView, "kanji-timer")
        try await page.press("Cancel") { page.window.shownSheet == nil }
        #expect(model.karaokeSongs(of: episode) == before)
        await model.teardownAllPlaybackControllers()
    }

    @Test("The Kanji Timer links with its buttons and gives the song a line of kanji in one undo step", .timeLimit(.minutes(1))) func kanji() async throws {
        let (page, song, episode) = try await page(), model = page.model, undo = UndoManager()
        defer { page.close() }
        undo.groupsByEvent = false
        // With a line of kanji beside the romaji, the sheet starts with its letters.
        var timer = KaraokeKanjiTimer(source: song.lines[0].karaoke, text: "雲を叩けば")
        timer.link()
        model.setSongKanji(timer.karaoke(), from: song.lines[0].id, to: .newLine, in: song.id, of: episode, undoManager: nil)
        let request = KaraokeSongShelf.KanjiRequest(song: song.id, episode: episode, line: song.lines[0].id), before = model.karaokeSongs(of: episode)
        page.show(KaraokeKanjiTimerSheet(request: request, undoManager: undo).background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: LayoutMetric.sheetWide, height: 520))
        try await page.press("Link") { page.isEnabled("Take Back") == true }
        try await page.settle()
        KaraokeLibraryUITests.shoot(page.window.contentView, "kanji-timer-links")
        try await page.press("Link Suggestions") { page.isEnabled("Link") == false }
        for _ in 0..<2 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "kanji-timer-done")
        undo.beginUndoGrouping()
        try await page.press("Apply") { model.karaokeSongs(of: episode) != before }
        undo.endUndoGrouping()
        let kanji = try #require(model.karaokeSongs(of: episode)[0].lines.first { $0.text == "雲を叩けば" })
        #expect(model.karaokeSongs(of: episode)[0].lines.count == before[0].lines.count && kanji.karaoke.sourceText.contains("#|") && undo.undoActionName == "Time Kanji")
        undo.undo()
        #expect(model.karaokeSongs(of: episode) == before)
    }

    @Test("The library imports files, and the details of a preset can be changed", .timeLimit(.minutes(1))) func library() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, shelf = model.subReviewTools.animations
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_400))
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        let preset = KaraokeAnimationPreset(name: "Neon", fill: .kf, animation: KaraokeAnimation(beats: [.pop: .init()]), extras: KaraokePresetExtras(pack: "City", notes: "For fast songs", vocalists: [KaraokeVocalistStyleProfile(name: "Aki")]))
        shelf.importing = .init(files: ["city.gatx"], presets: [preset, KaraokeAnimationPreset(name: "Glow", animation: preset.animation)], changes: ["Neon: 13 particles for a syllable became 12."])
        try await page.wait("The question") { page.window.shownSheet != nil }
        for _ in 0..<2 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.shownSheet?.contentView, "preset-import")
        try await page.press("Import") { page.window.shownSheet == nil && shelf.saved.count == 2 }
        #expect(page.window.undoManager?.undoActionName == "Import Presets")
        shelf.describing = .init(name: "Glow")
        try await page.wait("The details") { page.window.shownSheet != nil && !page.buttons("Set Font and Edges", role: .checkBox).isEmpty }
        try await check(page, "Set Font and Edges") { !page.buttons("Bold", role: .checkBox).isEmpty }
        for _ in 0..<2 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.shownSheet?.contentView, "preset-details")
        // The page behind it has a button with this name too.
        _ = try #require(page.buttons("Save").last).perform(NSSelectorFromString("accessibilityPerformPress"))
        try await page.wait("It closes") { page.window.shownSheet == nil }
        #expect(shelf.savedPreset(named: "Glow")?.extras?.style != nil)
        page.window.undoManager?.undo()
        #expect(shelf.savedPreset(named: "Glow")?.extras?.style == nil)
        page.window.undoManager?.undo()
        #expect(shelf.saved.isEmpty && shelf.message == nil)
        for _ in 0..<2 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "library")
        await model.teardownAllPlaybackControllers()
    }
}

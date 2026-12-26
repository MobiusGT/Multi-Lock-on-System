import AppKit
import CoreGraphics
import Foundation
import ImageIO
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers

/// What libass draws for the gallery.
@Suite("19g Karaoke gallery in libass")
struct KaraokeGalleryRenderTests {
    /// How much is drawn on a picture.
    static func ink(_ image: CGImage) -> Int {
        guard let data = image.dataProvider?.data as Data? else { return 0 }
        return (0..<image.height).reduce(0) { sum, row in sum + (0..<image.width).count { data[row * image.bytesPerRow + $0 * 4 + 3] > 40 } }
    }

    static func pixels(_ image: CGImage) -> Data { image.dataProvider?.data as Data? ?? Data() }

    @Test("Each preset has 12 pictures that move, with the line on the one at rest", arguments: KaraokePresetCategory.allCases)
    func gallery(_ category: KaraokePresetCategory) async throws {
        for preset in category.presets {
            let frames = try await KaraokePreviewThumbnailCache.rasterize(KaraokePreviewSample(preset))
            #expect(frames.count == 12 && frames.allSatisfy { $0.width == 320 && $0.height == 90 })
            // 19h: by then, some of the letters that fall away are gone. 19n: so are syllables that turn over and vanish.
            let isLeaving = preset.animation.popOff?.structure == .detachOnly || preset.animation[signature: .doubleFlipVanish720] != nil
            #expect(Self.ink(frames[6]) > (isLeaving ? 1_000 : 2_000), "\(preset.name): \(frames.map(Self.ink))")
            #expect(Set(frames.map(Self.pixels)).count >= 6, "\(preset.name) moves")
            if let folder = ProcessInfo.processInfo.environment["SHOTS"] { try Self.sheet(frames, to: "\(folder)/\(category.rawValue)-\(preset.name).png") }
        }
    }

    /// All pictures below each other on a dark ground, for a look at them.
    private static func sheet(_ frames: [CGImage], to path: String) throws {
        let context = try #require(CGContext(
            data: nil, width: 320 * 4, height: 90 * 3, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.12, green: 0.13, blue: 0.18, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_280, height: 270))
        for (place, frame) in frames.enumerated() { context.draw(frame, in: CGRect(x: place % 4 * 320, y: (2 - place / 4) * 90, width: 320, height: 90)) }
        let target = try #require(CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
        CGImageDestinationFinalize(target)
    }
}

/// A folder of its own, and a renderer that only counts.
private actor FakePreviews {
    nonisolated let base = FileManager.default.temporaryDirectory.appending(path: "mls-19g-\(UUID().uuidString)", directoryHint: .isDirectory)
    nonisolated var layout: ProjectStorageLayout { ProjectStorageLayout(baseURL: base) }
    private(set) var drawn: [String] = []
    private(set) var most = 0
    private var running = 0

    nonisolated func cache() -> KaraokePreviewThumbnailCache { KaraokePreviewThumbnailCache(layout: layout) { try await self.draw($0) } }

    private func draw(_ sample: KaraokePreviewSample) async throws -> [CGImage] {
        running += 1
        most = max(most, running)
        defer { running -= 1 }
        drawn.append(sample.name)
        try await Task.sleep(for: .milliseconds(20))
        return try (0..<KaraokePreviewSample.frameCount).map { number in
            let context = try #require(CGContext(
                data: nil, width: KaraokePreviewSample.tileWidth, height: KaraokePreviewSample.tileHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(CGColor(red: Double(number) / 12, green: 0.5, blue: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 90))
            return try #require(context.makeImage())
        }
    }

    nonisolated func files(in folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
    nonisolated func close() { try? FileManager.default.removeItem(at: base) }
}

@Suite("19g Karaoke preview cache")
struct KaraokePreviewCacheTests {
    @Test("Twelve pictures lie in a folder for the preset and its colors, out of every backup and out of Projects, and are read from there the next time")
    func folder() async throws {
        let fake = FakePreviews(), sample = KaraokePreviewSample(KaraokeAnimationPreset.curated[4])
        defer { fake.close() }
        let image = try await fake.cache().still(of: sample), root = fake.layout.karaokePreviewCacheRoot
        #expect(image.width == 320 && image.height == 90)
        #expect(root.path.hasSuffix("Cache/karaoke_previews") && fake.files(in: root) == [sample.folderName])
        #expect(Set(fake.files(in: root.appending(path: sample.folderName))) == Set((0..<12).map { "\($0).png" }))
        #expect(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(fake.files(in: fake.base.appending(path: "Projects")).isEmpty)

        // After a restart.
        let next = fake.cache(), frames = try await next.frames(of: sample)
        _ = try await next.still(of: sample)
        #expect(frames.count == 12 && Set(frames.map(KaraokeGalleryRenderTests.pixels)).count == 12)
        #expect(await fake.drawn == [sample.name])
        // Other colors are other pictures.
        _ = try await next.still(of: KaraokePreviewSample(KaraokeAnimationPreset.curated[4], palette: KaraokeColorPalette.builtIn[1]))
        #expect(await fake.drawn.count == 2 && fake.files(in: root).count == 2)
    }

    @Test("Two are drawn at once at most, one that several cards want is drawn once, and one that nobody waits for is not drawn")
    func turns() async throws {
        let fake = FakePreviews(), cache = fake.cache(), samples = KaraokeAnimationPreset.curated.prefix(10).map { KaraokePreviewSample($0) }
        defer { fake.close() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for sample in samples + samples { group.addTask { _ = try await cache.still(of: sample) } }
            try await group.waitForAll()
        }
        #expect(await fake.drawn.sorted() == samples.map(\.name).sorted())
        #expect(await fake.most == KaraokePreviewThumbnailCache.maxRenders)

        // Scrolled away before its turn came.
        let busy = (10..<12).map { place in Task { try await cache.still(of: KaraokePreviewSample(KaraokeAnimationPreset.curated[place])) } }
        while await fake.drawn.count < 12 { try await Task.sleep(for: .milliseconds(1)) }
        let gone = Task { try await cache.still(of: KaraokePreviewSample(KaraokeAnimationPreset.curated[20])) }
        try await Task.sleep(for: .milliseconds(2))
        gone.cancel()
        await #expect(throws: CancellationError.self) { try await gone.value }
        for task in busy { _ = try await task.value }
        try await Task.sleep(for: .milliseconds(60))
        #expect(await fake.drawn.count == 12)
    }

    @Test("A drawing that failed is tried again by the next one who looks, and holds nobody up") func failure() async throws {
        let tries = Mutex(0), cache = KaraokePreviewThumbnailCache(layout: nil) { sample in
            guard tries.withLock({ $0 += 1; return $0 }) > 2 else { throw CocoaError(.fileReadCorruptFile) }
            return try await KaraokePreviewThumbnailCache.rasterize(sample)
        }
        let sample = KaraokePreviewSample(KaraokeAnimationPreset.curated[0])
        for _ in 0..<2 { await #expect(throws: CocoaError.self) { try await cache.still(of: sample) } }
        #expect(try await cache.frames(of: sample).count == KaraokePreviewSample.frameCount && tries.withLock { $0 } == 3)
    }

    @Test("Clear All Job Cache takes the pictures away, and they are drawn again when someone looks") @MainActor
    func clear() async throws {
        let fake = FakePreviews(), sample = KaraokePreviewSample(KaraokeAnimationPreset.curated[0]), cache = fake.cache()
        defer { fake.close() }
        _ = try await cache.still(of: sample)
        StageCacheManager(rootDirectory: fake.base).clearAllJobCaches()
        #expect(!FileManager.default.fileExists(atPath: fake.layout.karaokePreviewCacheRoot.path))
        cache.forget()
        while await fake.drawn.count < 2 { _ = try await cache.still(of: sample) }
        #expect(fake.files(in: fake.layout.karaokePreviewCacheRoot) == [sample.folderName])

        // The button in the app.
        let studio = try Studio(), root = ProjectStorageLayout(baseURL: studio.folder).karaokePreviewCacheRoot
        defer { studio.close() }
        try FileManager.default.createDirectory(at: root.appending(path: "a-preset"), withIntermediateDirectories: true)
        studio.model.clearAllStageCache(for: studio.job.uid)
        for _ in 0..<400 where FileManager.default.fileExists(atPath: root.path) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// The songs of an episode in its checkpoints.
@Suite("19g Checkpoints with song blocks", .serialized)
@MainActor
struct KaraokeCheckpointTests {
    private func open(_ studio: Studio) async throws -> EpisodeCheckpointsSession {
        studio.model.openEpisodeCheckpoints(scope: .job(studio.job.uid))
        let session = try #require(studio.model.episodeCheckpoints)
        await session.listTask?.value
        return session
    }

    /// Until the comparison is there.
    private func diff(_ session: EpisodeCheckpointsSession, in studio: Studio) async throws -> CheckpointDiffResult {
        await session.baselineTask?.value
        studio.model.refreshCheckpointDiff(session)
        await session.diffTask?.value
        return try #require(session.diff)
    }

    @Test("A checkpoint keeps the songs, names what changed, and brings them back with the cues in one undo step") func restore() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let song = try await studio.makeSong(), session = try await open(studio)
        #expect(await model.createCheckpoint(name: "With a song", note: "", in: session))
        let saved = try session.store.load(id: #require(session.checkpoints.first?.id))
        #expect(saved.karaokeBlocks == [song])
        #expect(try await diff(session, in: studio).hasDifferences == false)

        studio.step { _ = model.setSongLyric("neko mo warau yo", line: song.lines[1].id, in: song.id, of: episode, undoManager: studio.undo) }
        var other = SeasonThemeTemplateEngine.carried(song, toStartMs: 200_000)
        other.name = "ED"
        studio.shelf.install(studio.songs + [other], for: episode)
        studio.cues[0].editedText = "another line"
        let changed = studio.songs, found = try await diff(session, in: studio)
        #expect(found.songChanges.map(\.title) == ["OP changed", "ED was added"] && found.summary.textTotal == 1)
        #expect(model.checkpointPatchNotesMarkdown(for: session)?.contains("- **Song Blocks Updated:** 2") == true)

        // Without the box, only the cue.
        let plan = CheckpointDiffEngine.resolve(found.entries, selections: Dictionary(uniqueKeysWithValues: found.changes.map { ($0.id, .both) }))
        #expect(studio.step { model.applyCheckpointRestore(plan, restoreTypography: false, in: session, undoManager: studio.undo) } == 1)
        #expect(studio.songs == changed && studio.cues[0].editedText == Studio.lyrics[0])
        studio.undo.undo()
        #expect(studio.cues[0].editedText == "another line")

        #expect(studio.step { model.applyCheckpointRestore(plan, restoreTypography: false, restoreSongs: true, in: session, undoManager: studio.undo) } == 2)
        #expect(studio.songs == [song] && studio.cues[0].editedText == Studio.lyrics[0] && studio.undo.undoActionName == "Restore Cue from Checkpoint")
        #expect(try await diff(session, in: studio).hasDifferences == false)
        // Another launch finds them too.
        studio.shelf.forget(episode)
        await model.loadKaraokeSongs(of: episode)
        #expect(studio.songs == [song])
        studio.undo.undo()
        #expect(studio.songs == changed && studio.cues[0].editedText == "another line")
        studio.undo.redo()
        #expect(studio.songs == [song] && studio.cues[0].editedText == Studio.lyrics[0])
    }

    @Test("A checkpoint without songs takes later ones away, one from before 19g leaves them alone, and a locked line keeps its song")
    func others() async throws {
        let studio = try Studio(), model = studio.model, session = try await open(studio)
        defer { studio.close() }
        #expect(await model.createCheckpoint(name: "Without", note: "", in: session))
        #expect(try session.store.load(id: session.checkpoints[0].id).karaokeBlocks == [])
        let song = try await studio.makeSong(), found = try await diff(session, in: studio)
        #expect(found.songChanges == [CheckpointSongChange(name: "OP", kind: .added)] && found.changes.isEmpty)

        studio.cues[2].cueLocks = .timing
        #expect(studio.step { model.applyCheckpointRestore(.init(), restoreTypography: false, restoreSongs: true, in: session, undoManager: nil) } == 0)
        #expect(studio.songs == [song], "A line of it is locked")
        studio.cues[2].cueLocks = []
        #expect(studio.step { model.applyCheckpointRestore(.init(), restoreTypography: false, restoreSongs: true, in: session, undoManager: studio.undo) } == 1)
        #expect(studio.songs.isEmpty && studio.undo.undoActionName == "Restore Song Blocks from Checkpoint")
        studio.undo.undo()
        #expect(studio.songs == [song])

        // Nobody knows what an older checkpoint had.
        var older = try session.store.load(id: session.checkpoints[0].id)
        older.id = UUID()
        older.karaokeBlocks = nil
        try session.store.save(older)
        model.selectCheckpointBaseline(id: older.id, in: session)
        #expect(try await diff(session, in: studio).songChanges.isEmpty)
        #expect(model.applyCheckpointRestore(.init(), restoreTypography: false, restoreSongs: true, in: session, undoManager: studio.undo) == 0)
        #expect(studio.songs == [song])
    }

    @Test("The sheet names the songs that differ and restores them with its box", .timeLimit(.minutes(1))) func sheet() async throws {
        let studio = try Studio(), model = studio.model, session = try await open(studio), page = try Page(lines: 1, mode: .compact)
        defer {
            page.close()
            studio.close()
        }
        #expect(await model.createCheckpoint(name: "Without", note: "", in: session))
        let song = try await studio.makeSong()
        _ = try await diff(session, in: studio)
        page.show(EpisodeCheckpointsSheetView(session: session, undoManager: studio.undo).environment(model).background(Surface.sheet), size: CGSize(width: 832, height: 640))
        try await page.wait("The song") { page.describes("Song Blocks Differ") && page.describes("Since the snapshot, OP was added.") }
        KaraokeLibraryUITests.shoot(page.window.contentView, "checkpoint-songs")
        #expect(page.isEnabled("Restore Selected (0)") == false && studio.songs == [song])
        _ = page.buttons("Also restore the Song Blocks from this snapshot", role: .checkBox)[0].perform(NSSelectorFromString("accessibilityPerformPress"))
        studio.undo.beginUndoGrouping()
        try await page.wait("One to restore") { page.isEnabled("Restore Selected (1)") == true }
        try await page.press("Restore Selected (1)") { studio.songs.isEmpty }
        studio.undo.endUndoGrouping()
        #expect(studio.undo.undoActionName == "Restore Song Blocks from Checkpoint")
    }
}

/// The library in a window off the screen.
@Suite("19g Karaoke library", .serialized, .onScreen)
@MainActor
struct KaraokeLibraryUITests {
    static func shoot(_ view: NSView?, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"], let view, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }

    @Test("The filter and the search find presets by name, category, effect and weight, and each preset of the app is there once") func gallery() throws {
        let studio = try Studio(), shelf = studio.model.subReviewTools.animations, gallery = shelf.gallery
        defer { studio.close() }
        func names() -> [String] { gallery.shelves(of: shelf).flatMap(\.presets).map(\.name) }
        #expect(names().count == 1 + 495 + KaraokeAnimationPreset.combos.count + KaraokeAnimationPreset.singles.count && Set(names()).count == names().count)
        #expect(KaraokeGallery.Filter.allCases.map(\.title) == ["All", "Favorites", "Recently Used"] + KaraokePresetCategory.allCases.map(\.title) + ["Custom"])
        for category in KaraokePresetCategory.allCases {
            gallery.filter = .category(category)
            #expect(names() == category.presets.map(\.name))
        }
        gallery.filter = .custom
        #expect(names().isEmpty)
        shelf.save(.init(fill: .k, animation: KaraokeAnimationPreset.curated[7].animation), named: "Falling Sakura")
        #expect(names() == ["Falling Sakura"])
        gallery.filter = .category(.romancePetals)
        #expect(!names().contains("Falling Sakura"), "The saved one has its place")
        shelf.delete(named: "Falling Sakura")
        gallery.filter = .all
        for (search, name) in [("sakura", "Falling Sakura"), ("magical twinkle", "Ribbon Twinkle"), ("heavy lightning", "Lightning Strike"), ("vertical gradient", "Synthwave Gradient")] {
            gallery.search = search
            #expect(names().contains(name) && names().count < 30, "\(search): \(names())")
        }
        gallery.search = "nothing like this"
        #expect(gallery.shelves(of: shelf).isEmpty)
    }

    @Test("Colors go to the lines, the shapes and the glow with Apply, in one undo step, and lines with locked text keep theirs") func colors() throws {
        let studio = try Studio(), model = studio.model, sakura = KaraokeColorPalette.builtIn[1], all = Set(studio.cues.map(\.uid)), shelf = model.subReviewTools.animations
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        let before = studio.cues.map(\.karaokeRaw), preset = try #require(shelf.preset(named: "Falling Sakura"))
        var choice = KaraokeAnimationChoice()
        choice.use(preset)
        #expect(choice.matches(preset) && choice.palette == nil && choice.animation.particles?.primaryHex == "#FFB7D5")
        choice.paint(KaraokeColorPalette.builtIn[2], preset: preset)
        #expect(choice.animation.particles?.primaryHex == "#3CF2FF" && shelf.preset(for: choice)?.name == "Falling Sakura", "Other colors, the same preset")
        choice.paint(nil, preset: preset)
        #expect(choice.animation == preset.animation)
        choice.paint(sakura)
        studio.step { model.setKaraokeAnimation(choice.animation, fill: choice.fill, palette: choice.palette, of: all, undoManager: studio.undo) }
        let karaoke = try #require(studio.cues[0].karaoke)
        #expect(karaoke.style.primaryHex == sakura.sungHex && karaoke.style.outlineHex == sakura.outlineHex && karaoke.animation == choice.animation)
        #expect(studio.cues[1].karaokeRaw == before[1] && studio.undo.undoActionName == "Karaoke Animation")
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before)

        // A saved one has its colors with it.
        shelf.save(choice, named: "Pink")
        #expect(shelf.saved[0].palette == sakura && !shelf.canSave(choice, named: "Pink"))
        var next = KaraokeAnimationChoice()
        next.use(shelf.saved[0])
        #expect(next == choice)
        shelf.delete(named: "Pink")
    }

    @Test("On the Karaoke page, colors and their undo change the page, and its own colors come back") func pageColors() throws {
        let studio = try Studio(), model = studio.model, neon = KaraokeColorPalette.builtIn[2], undo = studio.undo
        defer { studio.close() }
        model.karaokeRenderConfig.baseColorHex = "#ABCDEF"
        let before = model.karaokeAnimationChoice
        var choice = before
        choice.paint(neon)
        studio.step {
            model.karaokeAnimationChoice = choice
            model.keepKaraokeAnimation(from: before, undoManager: undo)
        }
        #expect(model.karaokeRenderConfig.highlightColorHex == neon.sungHex && model.karaokeRenderConfig.baseColorHex == neon.nextHex)
        #expect(model.karaokeAnimationChoice.palette == neon)
        undo.undo()
        #expect(model.karaokeRenderConfig.baseColorHex == "#ABCDEF" && model.karaokeRenderConfig.highlightColorHex == "#5EC8FF" && model.karaokeAnimationChoice.palette == nil)
        undo.redo()
        #expect(model.karaokeAnimationChoice.palette == neon)
        // A style that is chosen later has colors of its own.
        model.karaokeRenderConfig.apply(KaraokeStyle.presets[3])
        #expect(model.karaokeAnimationChoice.palette == nil)
    }

    @Test("Without a video, the sheet plays the line on a dark backdrop, follows every choice, and fits the smallest window", .timeLimit(.minutes(1)))
    func sheet() async throws {
        let page = try Page(lines: 2, mode: .classic), model = page.model, shelf = model.subReviewTools.animations, cue = page.cues[0]
        defer { page.close() }
        cue.editedText = "ki mi no ko e"
        model.selectedCueUID = cue.uid
        model.spaceSyllablesEvenly(in: [cue.uid])
        model.editKaraokeAnimation(of: [cue.uid])
        try await page.wait("The sheet") { page.window.shownSheet != nil && !page.buttons("Classic Smooth Sweep").isEmpty && !page.buttons("Pause Preview").isEmpty }
        try await page.press("Magical Girl") { shelf.gallery.filter == .category(.magicalGirl) && !page.buttons("Starlight Trail").isEmpty }
        try await page.press("Starlight Trail") { shelf.draft?.choice.animation.particles?.shape == .sparkle }
        try await page.press("Sakura") { shelf.draft?.choice.palette?.name == "Sakura" }
        let size = try #require(page.window.shownSheet?.contentView?.fittingSize)
        #expect(size.width <= 832 && size.height <= 528, "It fits the smallest window: \(size)")
        for _ in 0..<8 { try await page.settle() }
        Self.shoot(page.window.shownSheet?.contentView, "library-sheet")
        try await page.press("All") { shelf.gallery.filter == .all }
        for _ in 0..<4 { try await page.settle() }
        Self.shoot(page.window.shownSheet?.contentView, "library-filter")
        shelf.gallery.page = .customize
        try await page.settle()
        Self.shoot(page.window.shownSheet?.contentView, "library-customize")
        try await page.press("Apply") { page.window.shownSheet == nil }
        #expect(cue.karaoke?.animation.particles?.shape == .sparkle && cue.karaoke?.style.primaryHex == "#FF9EC7")
        page.window.undoManager?.undo()
        #expect(cue.karaoke?.animation.isEmpty == true && cue.karaoke?.style.primaryHex == "#5EC8FF")
    }

    @Test("The Karaoke page has the same library, with a backdrop while it has no video", .timeLimit(.minutes(1))) func karaokePage() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_500))
        try await page.press("Animations · None") { !page.buttons("Magical Girl").isEmpty && !page.buttons("Pause Preview").isEmpty }
        model.subReviewTools.animations.gallery.search = "Confetti Party"
        try await page.press("Confetti Party") { model.karaokeRenderConfig.animation.particles?.shape == .confetti }
        model.subReviewTools.animations.gallery.search = ""
        for _ in 0..<6 { try await page.settle() }
        Self.shoot(page.window.contentView, "library-page")
        #expect(page.window.undoManager?.undoActionName == "Karaoke Animation")
        page.window.undoManager?.undo()
        #expect(model.karaokeRenderConfig.animation.isEmpty)

        // The horizontal Customize tabs and Current Settings fine-tuning sliders.
        model.subReviewTools.animations.gallery.page = .customize
        try await page.wait("Customize tabs") { !page.buttons("Fill & Gradients").isEmpty && !page.buttons("Current Settings").isEmpty }
        try await page.press("Particles") { !page.buttons("Heart").isEmpty }
        #expect(!page.describes("Particles Density"))
        model.karaokeAnimationChoice.fillMode = .verticalGradient
        model.karaokeAnimationChoice.animation.particles = KaraokeParticleLayer(shape: .heart, path: .risingFloat)
        try await page.press("Current Settings") { page.describes("Particles Density") && page.describes("Particles Size") }
        try page.adjust("Particles Size", up: true)
        try await page.wait("Larger") { (model.karaokeRenderConfig.animation.particles?.scale ?? 0) > 1 }
        #expect(model.karaokeRenderConfig.tagStyle == .kf && page.window.undoManager?.canUndo == true)
        for _ in 0..<3 { try await page.settle() }
        Self.shoot(page.window.contentView, "library-slots")
    }

    @Test("The stage without a video has a picture for each twentieth of a second, and a long line has no more than 80") func film() async throws {
        let studio = try Studio(), model = studio.model, cue = studio.cues[0]
        defer { studio.close() }
        model.setKaraokeAnimation(try #require(model.subReviewTools.animations.preset(named: "Starlight Trail")).animation, fill: .kf, of: [cue.uid])
        let options = try #require(model.lineSubtitleOptions(of: studio.job.uid))
        func film() async throws -> KaraokeBackdropFilm {
            try #require(await KaraokeBackdropFilm.film(.line(LineSubtitle(cue: model.lineSubtitleCue(of: cue), options: options, times: cue.startMs...cue.endMs))))
        }
        let short = try await film()
        #expect(short.frames.count == 40 && short.frameMs == 50 && short.frames.filter { $0.image != nil }.count > 30)
        #expect(short.frames.allSatisfy { $0.place.minX >= 0 && $0.place.maxX <= 1 && $0.place.maxY <= 1 })
        cue.endMs = cue.startMs + 9_000
        let long = try await film()
        #expect(long.frames.count <= 81 && long.frames.count * long.frameMs >= 8_900)
        let sample = try #require(await KaraokeBackdropFilm.film(.sample(KaraokePreviewSample(KaraokeAnimationPreset.curated[0]))))
        #expect(sample.frames.count == 30)
    }
}

import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Synchronization
import Testing
@testable import MultiLockOnSystem

/// S-144: what libass draws of a letter that the font of the line does not have. Kanji in Arial and Helvetica Neue are not among them:
/// Core Text gives PingFang for those, which libass cannot open, so it draws the empty box of the first font.
@Suite("20b The guide touches letters of another font in libass", .serialized)
struct Milestone20bRenderTests {
    /// Empty rows between the guide and the letter below it, as the guide lands.
    private static func gap(_ text: String, _ style: KaraokeStyle) async throws -> Int {
        let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: KaraokeGuideMotion())
        let script = try KaraokeAnimeGenreRenderTests.script(text, .init(name: "", fill: .k, animation: animation), style: style)
        let frame = try #require(try await KaraokeAnimeGenreRenderTests.frames(script, at: [1.5]).first), row = frame.bytesPerRow
        let isDrawn = frame.rgbaData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Bool] in
            (0..<frame.height).map { y in (0..<frame.width).contains { raw[y * row + $0 * 4 + 3] > 40 } }
        }
        let top = try #require(isDrawn.firstIndex(of: true)), end = isDrawn[top...].firstIndex(of: false) ?? isDrawn.endIndex
        return (isDrawn[end...].firstIndex(of: true) ?? end) - end
    }

    @Test("A-11: The guide lands on kana and kanji of another font, regular and bold, with a space beside them or without", arguments: [
        ("Arial", ["の", "の ", "ぬ"]), ("Helvetica Neue", ["の", "の ", "ぬ"]), ("Georgia", ["私", "の", "夜 ", "漢字"]), ("Hiragino Sans", ["私", "夜 ", "漢字"]),
    ], [false, true])
    func contact(_ line: (font: String, texts: [String]), _ isBold: Bool) async throws {
        let font = line.font
        for text in line.texts {
            let gap = try await Self.gap(text, KaraokeStyle(fontName: font, fontSize: 90, isBold: isBold, shadowDepth: 0))
            #expect(gap <= 1, "\(text) in \(font): \(gap)")
        }
    }
}

@Suite("20b Karaoke files away from the main thread", .serialized)
@MainActor
struct Milestone20bQueueTests {
    private struct Broken: Error {}

    @Test("A-04: Jobs run one after the other and away from the main thread, and of several changes only the newest is written") func order() async throws {
        let written = Mutex<[Int]>([]), wasMain = Mutex(false)
        var reported = 0, isRead = false
        let queue = KaraokeFileQueue<Int> { value in
            if Thread.isMainThread { wasMain.withLock { $0 = true } }
            Thread.sleep(forTimeInterval: 0.02)
            written.withLock { $0.append(value) }
        } report: { if $0 == nil { reported += 1 } }
        queue.read({ written.withLock { $0.isEmpty } }) { found in isRead = (try? found.get()) == true }
        for value in 1...5 { queue.save(value) }
        #expect(queue.isWaiting && written.withLock { $0 } == [])
        await queue.finish()
        #expect(isRead && written.withLock { $0 } == [5] && reported == 1 && !queue.isWaiting && !wasMain.withLock { $0 })
        queue.save(6)
        queue.save(7)
        try await queue.flush()
        #expect(written.withLock { $0 } == [5, 7])
    }

    @Test("A-04: What could not be written is tried again before an archive, which stops when it still fails") func failure() async throws {
        let isBroken = Mutex(true), written = Mutex<[Int]>([])
        var problems = 0
        let queue = KaraokeFileQueue<Int> { value in
            if isBroken.withLock({ $0 }) { throw Broken() }
            written.withLock { $0.append(value) }
        } report: { if $0 != nil { problems += 1 } }
        queue.save(3)
        await queue.finish()
        #expect(problems == 1)
        await #expect(throws: Broken.self) { try await queue.flush() }
        isBroken.withLock { $0 = false }
        try await queue.flush()
        #expect(written.withLock { $0 } == [3])
    }

    @Test("A-04: A preset that someone saves while the file is still read joins the ones in the file, and an archive waits for it") func early() async throws {
        let name = "mls-20b-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        let folder = FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory), store = KaraokePresetStore(layout: ProjectStorageLayout(baseURL: folder))
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        func preset(_ name: String) -> KaraokeAnimationPreset { KaraokeAnimationPreset(name: name, fill: .kf, animation: KaraokeAnimation(beats: [.pop: .init()])) }
        try store.save([preset("Old")])
        let shelf = KaraokeAnimationShelf(defaults: defaults), undo = UndoManager()
        shelf.keep(in: store)
        shelf.put(preset("New"), undoManager: undo)
        #expect(shelf.isReading && shelf.saved.map(\.name) == ["New"])
        try await shelf.flushPendingSaves()
        #expect(!shelf.isReading && Set(shelf.saved.map(\.name)) == ["Old", "New"])
        #expect(try Set(store.load()?.map(\.name) ?? []) == ["Old", "New"])
        undo.undo()
        try await shelf.flushPendingSaves()
        #expect(try store.load()?.map(\.name) == ["Old"], "Undo takes out the new one and nothing that was read")
    }
}

@Suite("20b Song blocks and locks", .serialized)
@MainActor
struct Milestone20bSongTests {
    @Test("A-06: Lead-ins never part a song from its lines: no line twice in the export, and no second song") func leadIns() async throws {
        let studio = try Studio(), all = Set(studio.cues.map(\.uid))
        defer { studio.close() }
        let song = try await studio.makeSong(), old = studio.cues.map(\.startMs)
        #expect(song.lines.map(\.sourceCueID) == studio.cues.map(\.uid))
        #expect(studio.step { studio.model.addKaraokeLeadIns(to: all, undoManager: studio.undo) }.changed == 4 && studio.cues.map(\.startMs) != old)
        let script = try await studio.script(of: studio.job)
        #expect(script.split(separator: "\n").allSatisfy { !$0.hasPrefix("Dialogue:") || $0.contains(",fx,") }, "Only the song draws the lyrics")
        let again = try await studio.makeSong(.starburstPop)
        #expect(studio.songs.count == 1 && again.id == song.id && again.name == "OP")
    }

    @Test("A-08: A line with locked text is left out of a new song and stays as it is, and with nothing else there is no song") func locks() async throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid))
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        let raw = studio.cues.map(\.karaokeRaw), song = try await studio.makeSong()
        #expect(song.lines.map(\.text) == [Studio.lyrics[0], Studio.lyrics[2], Studio.lyrics[3]] && studio.cues.map(\.karaokeRaw) == raw)
        let script = try await studio.script(of: studio.job)
        #expect(script.split(separator: "\n").count { $0.hasPrefix("Dialogue:") && !$0.contains(",fx,") } == 1, "The export still has the locked line")
        studio.undo.undo()
        #expect(studio.songs.isEmpty)
        for cue in studio.cues { cue.cueLocks = .text }
        model.makeKaraokeSong(from: all, with: .init(), undoManager: studio.undo)
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(5)) }
        await studio.shelf.finish()
        #expect(studio.songs.isEmpty && model.subReviewTools.note?.text.isEmpty == false)
    }
}

@Suite("20b The Customizer", .serialized, .onScreen)
@MainActor
struct Milestone20bCustomizerTests {
    @MainActor @Observable fileprivate final class Chosen {
        var choice = KaraokeAnimationChoice()
        var isShown = true
        @ObservationIgnored var settled: [KaraokeAnimationChoice] = []
        var steps: KaraokeChoiceSteps { KaraokeChoiceSteps(choice: Bindable(self).choice) { self.settled.append($0) } }
    }

    private struct Effects: View {
        let chosen: Chosen
        let browser: KaraokeEffectBrowser

        var body: some View {
            @Bindable var chosen = chosen
            ScrollView { KaraokeAnimationEffects(choice: $chosen.choice, browser: browser) { chosen.settled.append($0) }.padding(Space.lg) }
                .background(Surface.sheet)
        }
    }

    private struct Row<Content: View>: View {
        let chosen: Chosen
        @ViewBuilder let row: (KaraokeChoiceSteps) -> Content

        var body: some View {
            let _ = chosen.choice
            VStack { if chosen.isShown { row(chosen.steps) } }.padding(Space.lg).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Surface.sheet)
        }
    }

    private static let strong = KaraokeEffectAmount(intensity: 2, speed: 0.5)
    private static let heavy = KaraokeAnimation(
        entrances: [.carouselArc3D: strong, .fade: strong], exits: [.freezeShatter: strong], beats: [.waveRipple: strong, .glitchSlice: strong, .motionEchoRibbon: strong],
        fillEffect: .calligraphyBrushReveal, particles: .init(path: .sineRibbon, density: 1), gradient: .init(.rainbow, target: .both, isUltra: true),
        popReturn: .init(.perCharacterWavePop, strong), glowOutline: .init(.neonPulseHollow, strong), popOff: .init(structure: .twoLayerLeaveBehind, physics: .gravityArcDrop, amount: strong), backdrop: .init(variant: .hollowExpandingRipple)
    )
    private static let title = "Heavy styling may stutter in video players"

    @Test("A-05: The warning comes with heavy styling, goes with less of it, stops nothing, and stays closed until the app quits", .timeLimit(.minutes(1)))
    func banner() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen(), gallery = page.model.subReviewTools.animations.gallery, browser = gallery.effects
        defer { page.close() }
        page.show(Effects(chosen: chosen, browser: browser).environment(page.model), size: CGSize(width: 880, height: 700))
        try await page.settle()
        #expect(!page.describes(Self.title) && !browser.warnsAboutPlayback)
        chosen.choice.animation = Self.heavy
        try await page.wait("The warning") { page.describes(Self.title) }
        #expect(browser.warnsAboutPlayback && browser.events > KaraokeEventBudget.playbackWarningThreshold)
        #expect(page.describes(KaraokeEffectBrowser.playbackWarning(events: browser.events)))
        KaraokeLibraryUITests.shoot(page.window.contentView, "playback-warning")
        chosen.choice.animation = KaraokeAnimation(beats: [.pop: .init()])
        try await page.wait("Less") { !page.describes(Self.title) }
        chosen.choice.animation = Self.heavy
        try await page.wait("Heavy again") { page.describes(Self.title) }
        try await page.press("Dismiss") { !page.describes(Self.title) }
        #expect(browser.hidesPlaybackWarning && chosen.choice.animation == Self.heavy && chosen.settled.isEmpty, "The styling stays as it is")

        // Another effect, and the same session: it stays closed. A new start of the app shows it again.
        chosen.choice.animation.beats[.pop] = Self.strong
        try await page.settle()
        await browser.count(.init(chosen.choice))
        #expect(!browser.warnsAboutPlayback && gallery.effects === browser)
        let next = KaraokeEffectBrowser()
        await next.count(.init(chosen.choice))
        #expect(next.warnsAboutPlayback)
    }

    @Test("A-05: The text of the warning has the number and the players") func words() {
        let text = KaraokeEffectBrowser.playbackWarning(events: 2_346)
        #expect(text.contains(2_300.formatted()) && ["mpv", "IINA", "VLC", "4K"].allSatisfy(text.contains))
    }

    @Test("A-15: A color that was picked just before its row goes is kept, and only once", .timeLimit(.minutes(1))) func shades() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen()
        defer { page.close() }
        var kept: [String] = []
        page.show(Row(chosen: chosen) { _ in KaraokeShadePicker(title: "Ink", hex: "#FFFFFF", help: "A color") { kept.append($0) } }.environment(page.model), size: CGSize(width: 400, height: 120))
        func wells(_ view: NSView) -> [NSColorWell] { (view as? NSColorWell).map { [$0] } ?? view.subviews.flatMap(wells) }
        try await page.wait("The color well") { page.window.contentView.map(wells)?.isEmpty == false }
        let well = try #require(page.window.contentView.map(wells)?.first)
        well.color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        well.sendAction(well.action, to: well.target)
        try await Task.sleep(for: .milliseconds(60))
        #expect(kept.isEmpty, "It waits for the color to rest")
        chosen.isShown = false
        try await page.wait("It is kept") { !kept.isEmpty }
        try await Task.sleep(for: .milliseconds(450))
        #expect(kept.count == 1 && kept[0].hasPrefix("#FF"), "\(kept)")
    }

    @Test("A-15: An icon that is kept and used at once is one undo step") func icons() async throws {
        let studio = try Studio(), shelf = studio.model.subReviewTools.animations.icons, undo = studio.undo
        defer { studio.close() }
        undo.groupsByEvent = true
        let url = studio.folder.appending(path: "Box.svg")
        try FileManager.default.createDirectory(at: studio.folder, withIntermediateDirectories: true)
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 8 8\"><rect width=\"8\" height=\"8\" fill=\"#336699\"/></svg>".utf8).write(to: url)
        let chosen = Chosen()
        chosen.choice.animation.particles = .init()
        try await shelf.open(url, for: "the particles", undoManager: undo) { icon, _ in
            chosen.choice.animation.particles?.icon = icon
            undo.registerUndo(withTarget: chosen) { chosen in MainActor.assumeIsolated { chosen.choice.animation.particles?.icon = nil } }
        }
        #expect(shelf.saved.map(\.name) == ["Box"] && chosen.choice.animation.particles?.icon?.name == "Box")
        undo.undo()
        #expect(shelf.saved.isEmpty && chosen.choice.animation.particles?.icon == nil && !undo.canUndo)
    }

    @Test("A-08: Make Song Block is off while the text of every line is locked", .timeLimit(.minutes(1))) func songButton() async throws {
        for isLocked in [true, false] {
            let page = try Page(lines: 2, mode: .compact), model = page.model
            for (cue, text) in zip(page.cues, Studio.lyrics) { (cue.editedText, cue.song) = (text, SongTag(section: .op, isKaraoke: true)) }
            model.selectedCueUID = page.cues[0].uid
            model.spaceSyllablesEvenly(in: Set(page.cues.map(\.uid)))
            for cue in page.cues { cue.cueLocks = isLocked ? .text : [] }
            model.subReviewTools.pipeline.update("") { ($0.defaultEffect, $0.template) = (.template, .characterSpinIn) }
            model.editKaraokeAnimation(of: [page.cues[0].uid])
            try await page.wait("The sheet") { page.window.shownSheet != nil && !page.buttons("Make Song Block").isEmpty }
            #expect(page.isEnabled("Make Song Block") == !isLocked)
            model.subReviewTools.animations.editing = nil
            await model.teardownAllPlaybackControllers()
            page.close()
        }
    }

    // MARK: B-34

    @Test("B-34: Menus and presets have the new titles, and a star stays on a preset that was renamed") func names() throws {
        let titles = KaraokeSignatureFXKind.allCases.map(\.title) + KaraokeSignatureOption.allCases.map(\.title)
        #expect(["Twin Radiant Plume Wings", "Orbital Prism Barrier Array", "Silver Surge"].allSatisfy(titles.contains))
        for word in ["Plasma Wings of Light", "Funnel", "Silver Instinct", "Mega-Particle", "Beam Rifle", "Positron"] { #expect(!titles.contains { $0.localizedCaseInsensitiveContains(word) }, "\(word)") }
        let name = "mls-20b-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["Silver Instinct", "Falling Sakura"], forKey: KaraokePins.favoritesKey)
        defaults.set(["Positron Cannon Sweep"], forKey: KaraokePins.recentKey)
        let shelf = KaraokeAnimationShelf(defaults: defaults)
        #expect(shelf.presets(named: shelf.pins.favorites).map(\.name) == ["Silver Surge", "Falling Sakura"] && shelf.presets(named: shelf.pins.recent).map(\.name) == ["Emerald Charge Cannon Sweep"])
    }
}

@Suite("20b Karaoke preview cache")
struct Milestone20bPreviewCacheTests {
    @Test("A-12: The pictures of every preset stay in memory, and a full cache loses only the ones that nobody looked at") func stills() async throws {
        let drawn = Mutex(0), limit = KaraokePreviewThumbnailCache.maxStills
        let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let cache = KaraokePreviewThumbnailCache(layout: nil) { _ in
            drawn.withLock { $0 += 1 }
            return Array(repeating: image, count: KaraokePreviewSample.frameCount)
        }
        #expect(limit >= 600 && limit > KaraokeAnimationPreset.builtIn.count)
        let samples = (0..<limit + 40).map { number in
            KaraokePreviewSample(KaraokeAnimationPreset(name: "Preset \(number)", fill: .kf, animation: KaraokeAnimation(beats: [.pop: .init(intensity: 0.5 + Double(number) / 1_000)])))
        }
        for sample in samples.prefix(limit) { _ = try await cache.still(of: sample) }
        #expect(drawn.withLock { $0 } == limit)
        for sample in samples.prefix(limit) { _ = try await cache.still(of: sample) }
        #expect(drawn.withLock { $0 } == limit, "All of them are still there")
        // The first one is looked at again and again, so 40 new ones push out others.
        _ = try await cache.still(of: samples[0])
        for sample in samples.suffix(40) {
            _ = try await cache.still(of: sample)
            _ = try await cache.still(of: samples[0])
        }
        #expect(drawn.withLock { $0 } == limit + 40)
        _ = try await cache.still(of: samples[limit - 1])
        #expect(drawn.withLock { $0 } == limit + 40)
        _ = try await cache.still(of: samples[1])
        #expect(drawn.withLock { $0 } == limit + 41, "The oldest one is drawn again")
    }
}

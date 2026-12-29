import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import SwiftUI
import Synchronization
import Testing

/// 22b (S-194): the tiles of the Karaoke page, drafts in an archive, Romaji, songs of a file and the wait before a sharp film.
@MainActor
@Suite("22b Audit P2 fixes and karaoke polish", .serialized, .onScreen)
struct Milestone22bAppTests {
    // MARK: Tiles

    private func window(_ view: NSView) -> NSWindow {
        _ = NSApplication.shared
        let window = Page.KeyWindow(contentRect: CGRect(x: -5_000, y: -5_000, width: 560, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        view.frame = CGRect(x: 0, y: 0, width: 560, height: 400)
        window.contentView = view
        return window
    }

    private func face(_ name: String, isOn: Bool = false, hasCheckmark: Bool = false) -> KaraokeTileFace {
        KaraokeTileFace(title: name, isOn: isOn, help: { "" }, hasCheckmark: hasCheckmark, look: name, still: { throw CancellationError() }, frames: { [] }) {}
    }

    private func gallery() throws -> (studio: Studio, gallery: KaraokeGallery) {
        let studio = try Studio()
        return (studio, studio.model.subReviewTools.animations.gallery)
    }

    /// The average color of what an image draws.
    private func color(of image: NSImage?) throws -> [Int] {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let shown = try #require(image), picture = try #require(shown.cgImage(forProposedRect: nil, context: nil, hints: nil))
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<4).map { Int(bytes[$0]) }
    }

    @Test("The checkmark of a chosen tile follows the accent, and stays the same view") func checkmark() throws {
        let (studio, gallery) = try gallery(), store = ThemeStore.shared, before = store.themeID
        defer {
            store.themeID = before
            studio.close()
        }
        let tile = KaraokeTile(), appearance = try #require(NSAppearance(named: .darkAqua))
        func show(_ accent: String, isOn: Bool = true) throws -> NSImageView? {
            store.themeID = accent
            tile.show(face("Iris", isOn: isOn, hasCheckmark: true), colors: .init(appearance), gallery: gallery, pins: nil)
            return tile.subviews.compactMap { $0 as? NSImageView }.first
        }
        let accents = Theme.all.map(\.id).filter { $0 != ThemeStore.defaultID }
        try #require(accents.count > 1)
        let first = try #require(try show(accents[0])), color = try color(of: first.image)
        let second = try #require(try show(accents[1]))
        #expect(second === first && tile.subviews.count { $0 is NSImageView } == 1)
        #expect(try self.color(of: second.image) != color)
        let back = try show(accents[0])
        #expect(try self.color(of: back?.image) == color)
        let off = try show(accents[0], isOn: false)
        #expect(off == nil)
    }

    private final class Grid {
        let view: KaraokeTileGridView, window: NSWindow
        init(_ view: KaraokeTileGridView, _ window: NSWindow) { (self.view, self.window) = (view, window) }
    }

    private func grid(_ gallery: KaraokeGallery) -> Grid {
        let view = KaraokeTileGridView(gallery: gallery, pins: nil)
        view.isAppActive = { true }
        return Grid(view, window(view))
    }

    private func show(_ names: [String], in grid: Grid, theme: String = "a") {
        grid.view.show(KaraokeTileLayout(style: .preset, shelves: names.isEmpty ? [] : [("", names.count)]), theme: theme) { _, index in self.face(names[index]) }
        grid.view.layoutSubtreeIfNeeded()
    }

    private func tiles(_ grid: Grid) -> [KaraokeTile] { grid.view.subviews.compactMap { $0 as? KaraokeTile } }
    private func hovered(_ grid: Grid) -> [String] { tiles(grid).filter(\.isHovered).map { $0.face?.title ?? "?" } }

    private func move(to name: String, in grid: Grid) throws {
        let tile = try #require(tiles(grid).first { $0.face?.title == name })
        let place = grid.view.convert(CGPoint(x: tile.frame.midX, y: tile.frame.midY), to: nil)
        grid.view.mouseMoved(with: try #require(NSEvent.mouseEvent(
            with: .mouseMoved, location: place, modifierFlags: [], timestamp: 0, windowNumber: grid.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        )))
    }

    @Test("Tiles that change below a pointer that rests hand the hover on, and never keep it") func hoverOnRefresh() throws {
        let (studio, gallery) = try gallery(), grid = grid(gallery)
        defer {
            grid.window.close()
            studio.close()
        }
        show(["A", "B", "C", "D"], in: grid)
        try move(to: "A", in: grid)
        #expect(hovered(grid) == ["A"])
        show(["A", "B", "C", "D"], in: grid, theme: "b")
        #expect(hovered(grid) == ["A"], "Another theme")
        show(["C", "D"], in: grid)
        #expect(hovered(grid) == ["C"], "The search left another item at this place")
        try move(to: "D", in: grid)
        #expect(hovered(grid) == ["D"])
        show(["C"], in: grid)
        #expect(hovered(grid).isEmpty, "The tile below the pointer is gone")
        show(["C", "D"], in: grid)
        #expect(hovered(grid) == ["D"], "And back")
        show([], in: grid)
        #expect(hovered(grid).isEmpty, "Nothing was found")
    }

    @Test("A window or an app that loses the focus leaves no tile hovered", arguments: [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification])
    func hoverWithoutFocus(_ name: Notification.Name) throws {
        let (studio, gallery) = try gallery(), grid = grid(gallery), other = window(NSView())
        defer {
            grid.window.close()
            other.close()
            studio.close()
        }
        show(["A", "B"], in: grid)
        try move(to: "B", in: grid)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: other)
        #expect(hovered(grid) == ["B"], "Another window")
        NotificationCenter.default.post(name: name, object: name == NSWindow.didResignKeyNotification ? grid.window : NSApp)
        #expect(hovered(grid).isEmpty)
        show(["B", "A"], in: grid)
        #expect(hovered(grid).isEmpty, "Also after the next change")
        try move(to: "A", in: grid)
        #expect(hovered(grid) == ["A"])
        grid.window.contentView = nil
        #expect(hovered(grid).isEmpty)
    }

    // MARK: Archives

    @Test("A Vision draft comes back from an archive as one") func visionDraft() throws {
        let studio = try Studio(), cue = studio.cues[0]
        defer { studio.close() }
        cue.visionDraft = true
        let archived = try JSONDecoder().decode(ArchivedSubtitleCue.self, from: JSONEncoder().encode(ArchivedSubtitleCue(record: cue)))
        #expect(SubtitleCue(archived: archived).visionDraft)
        let checked = ArchivedSubtitleCue(record: studio.cues[1])
        #expect(!SubtitleCue(archived: checked).visionDraft)
        // Restored over a cue that has the mark, an archive from before takes it away.
        cue.restoreFields(from: checked)
        #expect(!cue.visionDraft)
    }

    // MARK: Karaoke

    private func line(_ words: [(text: String, romaji: String)], japanese: String? = nil) -> KaraokeLine {
        let syllables = words.enumerated().map { KaraokeSyllable(text: $1.text, romaji: $1.romaji, durationCs: 50, spaceBefore: $0 > 0) }
        let romaji = AppModel.joinedKaraokeRomaji(syllables)
        return KaraokeLine(index: 0, startMs: 1_000, endMs: 3_000, text: japanese ?? romaji, japanese: japanese, romaji: romaji, syllables: syllables)
    }

    @Test("A new syllable in a song with Romaji only never brings the second lane back") func romajiOnly() throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        func styles() throws -> [String] { KaraokeEngine.render(try #require(model.karaokeDocument), config: KaraokeRenderConfig()).events.map(\.style) }
        func edit(_ line: KaraokeLine, to romaji: String) throws -> KaraokeLine {
            model.applyKaraokeDocument(KaraokeDocument(lines: [line]), mediaPath: nil)
            studio.step { model.updateKaraokeSyllableRomaji(0, syllable: 1, romaji: romaji, undoManager: studio.undo) }
            return try #require(model.karaokeDocument?.lines.first)
        }
        // Spaces and capitals do not count.
        for japanese in [nil, "KUMO  o"] as [String?] {
            let before = line([("kumo", "kumo"), ("o", "o")], japanese: japanese), after = try edit(before, to: " wo ")
            #expect(after.romaji == "kumo wo" && after.japanese == "kumo wo")
            #expect(try styles() == ["Karaoke-Romaji"])
            studio.undo.undo()
            #expect(model.karaokeDocument?.lines.first == before)
        }
        // Japanese and other words stay as they are.
        for japanese in ["雲を", "くもを", "クモヲ", "a cloud"] {
            let after = try edit(line([("雲", "kumo"), ("を", "o")], japanese: japanese), to: "wo")
            #expect(after.romaji == "kumo wo" && after.japanese == japanese)
        }
    }

    @Test("The songs of a file decide what is loaded, also when its copy at the top or its active song does not fit") func activeTrack() throws {
        let studio = try Studio(), model = studio.model
        defer { studio.close() }
        model.karaokeJobUID = studio.job.uid
        func song(_ kind: KaraokeSongTrackKind, _ word: String, _ start: Int) -> KaraokeSongTrack {
            var config = KaraokeRenderConfig(), line = line([(word, word)])
            config.romajiFontName = word
            (line.startMs, line.endMs) = (start, start + 1_000)
            return KaraokeSongTrack(kind: kind, rawLyrics: word, rawTranslation: "\(word) translated", requestedCutMode: .fullSize, songStartMs: start, songEndMs: start + 5_000,
                                    renderConfig: config, document: KaraokeDocument(lines: [line]), beatGrid: .init(bpm: Double(start) / 100))
        }
        let songs = [song(.opening, "asa", 10_000), song(.ending, "yoru", 20_000)]
        for (active, expected) in [(nil, 0), (UUID(), 0), (songs[0].id, 0), (songs[1].id, 1)] as [(UUID?, Int)] {
            let state = ZGMFXKaraokeState(rawLyrics: "stale", rawTranslation: "stale", songStartMs: 1, songEndMs: 2, tracks: songs, activeTrackID: active)
            model.applyKaraokeState(try JSONDecoder().decode(ZGMFXKaraokeState.self, from: JSONEncoder().encode(state)))
            let song = songs[expected]
            #expect(model.karaokeCues.trackList.selection == song.id)
            #expect(model.karaokeLyricsText == song.rawLyrics && model.karaokeTranslationText == song.rawTranslation && model.karaokeCutMode == .fullSize)
            #expect(model.karaokeSongStartMs == song.songStartMs && model.karaokeSongEndMs == song.songEndMs && model.karaokeBeatGrid == song.beatGrid)
            #expect(model.karaokeRenderConfig.romajiFontName == song.rawLyrics && model.karaokeDocument?.lines.first?.text == song.rawLyrics)
            // Nothing of the copy goes into the songs with the next save.
            #expect(model.karaokeTrackSnapshot().tracks.map(\.rawLyrics) == ["asa", "yoru"])
        }
        // A file from before has no songs, so its fields count.
        model.applyKaraokeState(ZGMFXKaraokeState(rawLyrics: "hiru", songStartMs: 3_000, songEndMs: 9_000))
        #expect(model.karaokeLyricsText == "hiru" && model.karaokeSongStartMs == 3_000 && model.karaokeCues.trackList.tracks.count == 1)
    }

    /// Draws at once, and knows when it was asked for each scene.
    private final class Renderer: Sendable {
        let asked = Mutex<[(scene: KaraokeBackdropScene, quality: KaraokeBackdropFilm.Quality, at: ContinuousClock.Instant)]>([])

        func draw(_ scene: KaraokeBackdropScene, _ quality: KaraokeBackdropFilm.Quality) -> KaraokeBackdropFilm {
            asked.withLock { $0.append((scene, quality, .now)) }
            return KaraokeBackdropFilm(frames: [.init(image: nil, place: CGRect(x: 0, y: 0, width: 1, height: 1))], frameMs: 100, width: quality.width)
        }

        func first(_ scene: KaraokeBackdropScene) -> ContinuousClock.Instant? { asked.withLock { $0.first { $0.scene == scene }?.at } }
    }

    @Test("Another design does not wait for the pause before the sharp film", .timeLimit(.minutes(1))) func quickChange() async throws {
        func scene(_ color: String) throws -> KaraokeBackdropScene {
            var config = KaraokeRenderConfig()
            config.highlightColorHex = color
            return .song(try #require(KaraokeSongLoop(document: KaraokeDocument(lines: [line([("asa", "asa")])]), selected: 0, config: config)))
        }
        let first = try scene("#FF1100"), second = try scene("#00FF11")
        func until(_ what: String, _ isDone: () -> Bool) async throws {
            for _ in 0..<1_500 where !isDone() { try await Task.sleep(for: .milliseconds(2)) }
            #expect(isDone(), "\(what)")
        }
        // The best of a few, because a busy Mac can only make it slower. With the whole pause it is never below 160 ms.
        var waits: [Duration] = []
        for _ in 0..<5 {
            let renderer = Renderer(), loop = KaraokeDesignLoop { scene, quality in renderer.draw(scene, quality) }
            loop.show(first)
            try await until("The quick film") { loop.shown == first }
            try await Task.sleep(for: .milliseconds(5))
            let change = ContinuousClock.now
            loop.show(second)
            try await until("The new design") { renderer.first(second) != nil }
            waits.append(try #require(renderer.first(second)) - change)
            try await until("The sharp film") { loop.shown == second && loop.isSharp }
            #expect(renderer.asked.withLock { $0.map(\.scene) } == [first, second, second], "No sharp film of the design before")
            loop.stop()
        }
        #expect(try #require(waits.min()) < .milliseconds(130), "\(waits)")
    }

    @Test("There and back during the pause waits once more, and ends sharp", .timeLimit(.minutes(1))) func thereAndBack() async throws {
        let renderer = Renderer(), loop = KaraokeDesignLoop { scene, quality in renderer.draw(scene, quality) }
        let scenes = try ["#FF1100", "#00FF11"].map { color -> KaraokeBackdropScene in
            var config = KaraokeRenderConfig()
            config.highlightColorHex = color
            return .song(try #require(KaraokeSongLoop(document: KaraokeDocument(lines: [line([("asa", "asa")])]), selected: 0, config: config)))
        }
        loop.show(scenes[0])
        for _ in 0..<1_500 where loop.shown != scenes[0] { try await Task.sleep(for: .milliseconds(2)) }
        try await Task.sleep(for: .milliseconds(5))
        let change = ContinuousClock.now
        loop.show(scenes[1])
        loop.show(scenes[0])
        for _ in 0..<1_500 where !loop.isSharp { try await Task.sleep(for: .milliseconds(2)) }
        #expect(loop.isSharp && loop.shown == scenes[0])
        let sharp = try #require(renderer.asked.withLock { $0.last })
        #expect(sharp.scene == scenes[0] && sharp.quality != .draft && sharp.at - change >= .milliseconds(155))
        loop.stop()
    }
}

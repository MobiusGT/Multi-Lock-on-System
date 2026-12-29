import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Synchronization
import Testing

@MainActor
@Suite("22a Karaoke design preview and hot-reload", .serialized, .onScreen)
struct Milestone22aAppTests {
    typealias Film = KaraokeBackdropFilm
    typealias Design = KaraokeBackdropScene

    private static func document(_ count: Int = 4, text: String = "ki mi no ko e") -> KaraokeDocument {
        let parts = text.split(separator: " ").map { "\($0) " }
        return KaraokeDocument(lines: (0..<count).map { place in
            let start = 1_000 + place * 3_000
            return KaraokeLine(
                index: place, startMs: start, endMs: start + 2_000, text: text, romaji: text,
                syllables: parts.map { KaraokeSyllable(text: $0, romaji: $0, durationCs: 200 / parts.count) }
            )
        })
    }

    private static func song(_ line: Int = 0, of document: KaraokeDocument? = nil, _ make: (inout KaraokeRenderConfig) -> Void = { _ in }) throws -> KaraokeSongLoop {
        var config = KaraokeRenderConfig()
        make(&config)
        return try #require(KaraokeSongLoop(document: document ?? Self.document(), selected: line, config: config))
    }

    /// Pictures without libass. Each has `bytes` in memory.
    private nonisolated static func film(width: Int = Film.Quality.draft.width, bytes: Int = 4_096, focus: CGFloat = 0.5) -> Film {
        let row = 4_096, rows = max(1, bytes / row)
        let provider = CGDataProvider(data: Data(count: row * rows) as CFData)!
        let image = CGImage(
            width: row / 4, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
        var film = Film(frames: [.init(image: image, place: CGRect(x: 0, y: 0, width: 1, height: 1))], frameMs: 100, width: width)
        film.focus = CGRect(x: 0, y: 0, width: focus, height: 0.2)
        return film
    }

    /// Draws at once and keeps a list of what was asked for. A scene in `held` waits until it is let go or canceled.
    private actor Studio22 {
        struct Request: Sendable {
            let scene: Design
            let quality: Film.Quality
            let focus: CGRect?
        }

        private(set) var asked: [Request] = []
        private(set) var canceled: [Design] = []
        private var held: [Design] = []

        func hold(_ scenes: [Design]) { held = scenes }

        func draw(_ scene: Design, _ quality: Film.Quality, _ focus: CGRect?) async throws -> Film? {
            asked.append(.init(scene: scene, quality: quality, focus: focus))
            do {
                while held.contains(scene) { try await Task.sleep(for: .milliseconds(5)) }
                try await Task.sleep(for: .milliseconds(10))
            } catch {
                canceled.append(scene)
                throw error
            }
            return Milestone22aAppTests.film(width: quality.width)
        }

        func count(_ scene: Design) -> Int { asked.count { $0.scene == scene } }
    }

    private func wait(_ what: String, _ isDone: @MainActor () async -> Bool) async throws {
        for _ in 0..<800 {
            if await isDone() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("\(what) never came")
    }

    private nonisolated static func pixels(_ film: [Film.Frame]) -> [Data?] { film.map { $0.image?.dataProvider?.data as Data? } }

    // MARK: 1 Several pictures at once

    @Test("A film in parts is the film in one, picture for picture") func chunks() async throws {
        #expect(Film.chunkCount(for: 11) == 1 && (1...4).contains(Film.chunkCount(for: 12)) && Film.chunkCount(for: 150) == Film.chunkCount(for: 12))
        let size = VideoSize(width: 480, height: 270), seconds = (0..<23).map { 1.02 + Double($0) * 0.085 }
        for preset in [KaraokeAnimationPreset.curated[0], KaraokeAnimationPreset.curated[40], try #require(KaraokeAnimationPreset.curated.first { $0.animation.isStaged })] {
            let script = try Self.song { $0.animation = preset.animation }.script()
            let whole = try await Film.frames(of: script, canvasSize: size, seconds: seconds, chunks: 1)
            try #require(whole.count == 23 && Set(Self.pixels(whole)).count > 3, "\(preset.name) moves")
            for chunks in [2, 4, 40] {
                let parts = try await Film.frames(of: script, canvasSize: size, seconds: seconds, chunks: chunks)
                #expect(parts.map(\.place) == whole.map(\.place) && Self.pixels(parts) == Self.pixels(whole), "\(preset.name) in \(chunks) parts")
            }
        }
    }

    @Test("A film keeps its start and its framing, and stops when nobody wants it") func framing() async throws {
        let song = try Self.song(1) { $0.animation = KaraokeAnimationPreset.curated[0].animation }
        let film = try #require(try await Film.film(.song(song), quality: .draft))
        #expect(film.frames.count >= 12 && film.filmStartMs == song.times.lowerBound && film.width == Film.Quality.draft.width)
        #expect(film.focus.width < 1 && film.focus.contains(CGPoint(x: film.frames[film.restPlace].place.midX, y: film.frames[film.restPlace].place.midY)))
        let task = Task { try await Film.film(.song(song), quality: .sharp) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    // MARK: 2 The lines beside it

    @Test("Only a choreography or a scene needs the lines beside it") func neighbors() throws {
        #expect(try Self.song(1).neighbors.isEmpty)
        #expect(try Self.song(1) { $0.animation.particles = KaraokeParticleLayer(shape: .heart) }.neighbors.isEmpty)
        #expect(try Self.song(1) { $0.animation.lineTransition = .init(handoff: .batonPass) }.neighbors.map(\.index) == [0, 2])
        #expect(try Self.song(0) { $0.animation.lineTransition = .init(entry: .hyperBeamSweep) }.neighbors.map(\.index) == [1])
        #expect(try Self.song(3) { $0.animation.setScene(KaraokeLineSceneKind.allCases[0]) }.neighbors.map(\.index) == [2])
        let wide = try #require(KaraokeSungFXKind.allCases.first { $0.isLineWide })
        #expect(try Self.song(1) { $0.animation[sung: wide] = KaraokeSungFX(wide) }.neighbors.map(\.index) == [0, 2])
    }

    @Test("Without the lines beside it a plain line looks the same") func samePicture() async throws {
        let song = try Self.song(1) { $0.animation.particles = KaraokeParticleLayer(shape: .heart) }
        var config = song.config
        config.applyMeasuredAdvanceRatios()
        let before = KaraokeEngine.script(KaraokeDocument(lines: Array(Self.document().lines.prefix(3))), config: config), now = song.script()
        #expect(now.count < before.count / 2)
        let size = VideoSize(width: 480, height: 270), seconds = (0..<20).map { 4.05 + Double($0) * 0.1 }
        let old = try await Film.frames(of: before, canvasSize: size, seconds: seconds), new = try await Film.frames(of: now, canvasSize: size, seconds: seconds)
        #expect(old.map(\.place) == new.map(\.place) && Self.pixels(old) == Self.pixels(new))
    }

    // MARK: 3 The place at rest

    @Test("The place of a line at rest is looked for once, in every color and with every preset") func resting() async throws {
        let places = KaraokeRestingPlaces.shared, document = Self.document(1, text: "ha ru no \(["ka", "yu", "so"].randomElement()!) ze \(Int.random(in: 1_000...9_999))")
        let first = try #require(try await Film.film(.song(Self.song(of: document)), quality: .draft))
        let known = places.count
        var colors = KaraokeRenderConfig()
        (colors.highlightColorHex, colors.baseColorHex, colors.outlineColorHex) = ("#FF1100", "#00FF11", "#1100FF")
        colors.animation = KaraokeAnimationPreset.curated[0].animation
        let loop = try #require(KaraokeSongLoop(document: document, selected: 0, config: colors))
        #expect(try places.place(of: .init(script: Self.song(of: document).restingScript(), aspectRatio: first.aspectRatio)) != nil)
        #expect(try loop.restingScript() == Self.song(of: document).restingScript())
        let second = try #require(try await Film.film(.song(loop), quality: .draft))
        #expect(second.focus == first.focus && places.count == known)
        // A focus that is known is taken as it is.
        let focus = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25)
        #expect(try await Film.film(.song(loop), quality: .draft, knownFocus: focus)?.focus == focus)
    }

    @Test("The known places have a limit, and the one that was asked for last stays") func restingLimit() async throws {
        let places = KaraokeRestingPlaces(), drawn = Mutex(0), limit = KaraokeRestingPlaces.limit
        func ask(_ name: Int, _ ratio: Double = 1) async throws -> CGRect? {
            try await places.place(of: .init(script: "\(name)", aspectRatio: ratio)) {
                drawn.withLock { $0 += 1 }
                return CGRect(x: 0, y: 0, width: Double(name + 1), height: 1)
            }
        }
        for name in 0..<limit { _ = try await ask(name) }
        #expect(try await ask(0)?.width == 1 && drawn.withLock { $0 } == limit)
        _ = try await ask(0, 2)
        #expect(places.count == limit && places.place(of: .init(script: "0", aspectRatio: 1)) != nil && places.place(of: .init(script: "1", aspectRatio: 1)) == nil)
        // Nothing to see is no place, and an error keeps nothing either.
        #expect(try await places.place(of: .init(script: "empty", aspectRatio: 1)) { nil } == nil)
        await #expect(throws: CancellationError.self) { try await places.place(of: .init(script: "error", aspectRatio: 1)) { throw CancellationError() } }
        #expect(places.place(of: .init(script: "empty", aspectRatio: 1)) == nil && places.count == limit)
    }

    // MARK: 4 As sharp as the view

    @Test("The sharp film is as wide as the view needs, and has all pixels for a closer look") func sharpness() {
        typealias Quality = Film.Quality
        let film = Self.film(focus: 0.5)
        #expect(Quality.sharp(after: film).width == 1_920 && Quality.sharp(after: film, viewportPixelWidth: 0).width == 1_920)
        #expect(Quality.sharp(after: film, viewportPixelWidth: 700).width == 1_408)
        #expect(Quality.sharp(after: film, viewportPixelWidth: 100).width == Quality.draft.width)
        #expect(Quality.sharp(after: film, viewportPixelWidth: 4_000).width == 1_920)
        #expect(Quality.sharp(after: Self.film(focus: 0.1), viewportPixelWidth: 350).width == 1_008, "A narrow focus counts as 0.35")
        #expect(Quality.sharp(after: film, viewportPixelWidth: 700).maxFrames == Quality.sharp.maxFrames && Quality.sharp(after: film) != .draft)
        // The limit for the memory is the same, whichever film it is counted from.
        var heavy = Self.film(bytes: 4 * 1_024 * 1_024)
        heavy = Film(frames: Array(repeating: heavy.frames[0], count: 40), frameMs: 100, width: heavy.width)
        let limited = Quality.sharp(after: heavy).width
        #expect(limited == 960 && Quality.sharp(after: heavy, viewportPixelWidth: 5_000).width == limited)
    }

    @Test("Zooming in on a film for the size of the view makes it sharper once", .timeLimit(.minutes(1))) func zooming() async throws {
        let studio = Studio22(), loop = KaraokeDesignLoop { try await studio.draw($0, $1, $2) }, scene = Design.song(try Self.song())
        loop.look(viewportPixelWidth: 600, isZoomed: false)
        loop.show(scene)
        try await wait("The film of the view") { loop.isSharp }
        #expect(loop.film?.width == 1_200)
        var asked = await studio.asked
        #expect(asked.map(\.quality.width) == [Film.Quality.draft.width, 1_200] && asked[0].focus == nil && asked[1].focus == loop.film?.focus)
        loop.look(viewportPixelWidth: 600, isZoomed: true)
        #expect(!loop.isSharp && loop.film?.width == 1_200, "The film stays until the sharper one is there")
        try await wait("The film for a closer look") { loop.isSharp }
        #expect(loop.film?.width == 1_920)
        // Out again, in again, and a smaller view need nothing new.
        for (width, isZoomed) in [(600, false), (600, true), (300, false)] { loop.look(viewportPixelWidth: width, isZoomed: isZoomed) }
        try await Task.sleep(for: .milliseconds(250))
        asked = await studio.asked
        #expect(asked.count == 3 && loop.isSharp)
        loop.stop()
        loop.look(viewportPixelWidth: 600, isZoomed: false)
        #expect(await studio.asked.count == 3)
    }

    // MARK: 5 Films at hand

    @Test("A sharp film that was shown before is there at once", .timeLimit(.minutes(1))) func shelfHit() async throws {
        let studio = Studio22(), loop = KaraokeDesignLoop { try await studio.draw($0, $1, $2) }
        let scenes = try (0..<3).map { Design.song(try Self.song($0)) }
        for scene in scenes.prefix(2) {
            loop.show(scene)
            try await wait("The sharp film") { loop.shown == scene && loop.isSharp }
        }
        let asked = await studio.asked.count
        #expect(asked == 4)
        loop.show(scenes[0])
        #expect(loop.shown == scenes[0] && loop.isSharp && loop.film?.width == 1_920)
        try await Task.sleep(for: .milliseconds(250))
        #expect(await studio.asked.count == asked, "Nothing is drawn again")
        // Away and back while the other film is on its way: the late one is kept and never shown.
        await studio.hold([scenes[2]])
        loop.show(scenes[2])
        try await wait("The third line") { await studio.count(scenes[2]) == 1 }
        loop.show(scenes[1])
        #expect(loop.shown == scenes[1] && loop.isSharp)
        await studio.hold([])
        try await wait("The late film") { loop.shelf.has(scenes[2]) }
        #expect(loop.shown == scenes[1] && loop.isSharp)
        // A quick film shows at once too, and only the sharp one is drawn.
        loop.show(scenes[2])
        #expect(loop.shown == scenes[2] && !loop.isSharp)
        try await wait("The sharp film of the third line") { loop.isSharp }
        #expect(await studio.count(scenes[2]) == 2)
        loop.stop()
    }

    @Test("There and back before the sharp film is done still ends with a sharp one", .timeLimit(.minutes(1))) func thereAndBack() async throws {
        let studio = Studio22(), loop = KaraokeDesignLoop { try await studio.draw($0, $1, $2) }
        let scenes = try (0..<2).map { Design.song(try Self.song($0)) }
        loop.show(scenes[0])
        try await wait("The quick film") { loop.shown == scenes[0] }
        await studio.hold([scenes[0]])
        try await wait("The sharp film on its way") { await studio.count(scenes[0]) == 2 }
        loop.show(scenes[1])
        loop.show(scenes[0])
        await studio.hold([])
        try await wait("The sharp film") { loop.isSharp }
        #expect(loop.shown == scenes[0] && loop.film?.width == 1_920)
        loop.stop()
    }

    @Test("The shelf has a limit for its films and one for the memory, and keeps the sharp one") func shelfLimits() throws {
        let scenes = try (0..<10).map { Design.song(try Self.song($0, of: Self.document(10))) }
        var shelf = KaraokeFilmShelf()
        for scene in scenes.prefix(8) { shelf.keep(Self.film(), of: scene, detail: 0) }
        #expect(shelf.take(scenes[0]) != nil)
        shelf.keep(Self.film(), of: scenes[8], detail: 0)
        #expect(shelf.entries.count == 8 && shelf.has(scenes[0]) && !shelf.has(scenes[1]), "The one that was not used the longest goes")
        shelf.keep(Self.film(width: 1_600), of: scenes[0], detail: 1_600)
        shelf.keep(Self.film(), of: scenes[0], detail: 0)
        #expect(shelf.take(scenes[0])?.film.width == 1_600)
        let large = KaraokeFilmShelf.maxBytes / 2 - 100_000
        for scene in scenes.prefix(3) { shelf.keep(Self.film(bytes: large), of: scene, detail: 1_920) }
        #expect(shelf.entries.map(\.scene) == [scenes[1], scenes[2]] && shelf.bytes <= KaraokeFilmShelf.maxBytes)
        shelf.keep(Self.film(bytes: KaraokeFilmShelf.maxBytes + 1_000_000), of: scenes[3], detail: 1_920)
        #expect(shelf.entries.map(\.scene) == [scenes[3]])
    }

    @Test("The next line is drawn ahead and is there when the video reaches it", .timeLimit(.minutes(1))) func warming() async throws {
        let studio = Studio22(), loop = KaraokeDesignLoop { try await studio.draw($0, $1, $2) }
        let scenes = try (0..<4).map { Design.song(try Self.song($0)) }
        await studio.hold([scenes[0]])
        loop.show(scenes[0])
        loop.prewarm(scenes[1])
        try await wait("The line in view") { await studio.count(scenes[0]) == 1 }
        #expect(await studio.count(scenes[1]) == 0, "The line in view comes first")
        await studio.hold([])
        try await wait("The next line") { loop.shelf.has(scenes[1]) }
        #expect(await studio.asked.filter { $0.scene == scenes[1] }.map(\.quality) == [.draft])
        loop.show(scenes[1])
        loop.prewarm(scenes[2])
        #expect(loop.shown == scenes[1], "No wait for the next line")
        // The video reaches a line that is still being drawn. Its film is not started twice.
        await studio.hold([scenes[2]])
        try await wait("The third line") { await studio.count(scenes[2]) == 1 }
        loop.show(scenes[2])
        loop.prewarm(scenes[3])
        try await Task.sleep(for: .milliseconds(80))
        await studio.hold([])
        try await wait("The third line in view") { loop.shown == scenes[2] && loop.isSharp }
        #expect(await studio.asked.filter { $0.scene == scenes[2] && $0.quality == .draft }.count == 1)
        #expect(await studio.canceled.contains(scenes[2]) == false)
        loop.stop()
    }

    @Test("A pause, another design and leaving the page end the film of the next line", .timeLimit(.minutes(1)), arguments: 0..<4) func warmingEnds(_ way: Int) async throws {
        let studio = Studio22(), loop = KaraokeDesignLoop { try await studio.draw($0, $1, $2) }
        let scenes = try (0..<2).map { Design.song(try Self.song($0)) }, other = try (0..<2).map { Design.song(try Self.song($0) { $0.highlightColorHex = "#FF1100" }) }
        await studio.hold([scenes[1]])
        loop.show(scenes[0])
        loop.prewarm(scenes[1])
        try await wait("The next line on its way") { await studio.count(scenes[1]) == 1 }
        switch way {
        case 0: loop.prewarm(nil)
        case 1: loop.show(other[0])
        case 2:
            loop.show(other[0])
            loop.prewarm(other[1])
        default: loop.stop()
        }
        try await wait("The end of it") { await studio.canceled == [scenes[1]] }
        if way == 2 { try await wait("The next line in the new design") { loop.shelf.has(other[1]) } }
        try await Task.sleep(for: .milliseconds(60))
        #expect(!loop.shelf.has(scenes[1]))
        #expect(await studio.count(scenes[1]) == 1)
        #expect(await studio.count(other[1]) == (way == 2 ? 1 : 0))
        loop.stop()
    }

    @Test("The next line is the next one with something to sing") func nextLine() {
        var document = Self.document(4)
        document.lines[1].syllables = []
        #expect(KaraokeSongLoop.next(after: 0, in: document) == 2 && KaraokeSongLoop.next(after: 2, in: document) == 3)
        #expect(KaraokeSongLoop.next(after: 3, in: document) == nil && KaraokeSongLoop.next(after: nil, in: document) == 2)
        #expect(KaraokeSongLoop.next(after: 0, in: nil) == nil && KaraokeSongLoop.next(after: nil, in: KaraokeDocument(lines: [])) == nil)
    }

    @Test("The view tells its size, and playing a video asks for the next line", .timeLimit(.minutes(1))) func hosted() async throws {
        let studio = try Studio(), model = studio.model, films = Studio22(), loop = KaraokeDesignLoop { try await films.draw($0, $1, $2) }
        model.applyKaraokeDocument(Self.document(), mediaPath: nil)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: KaraokeStageTools(loop: loop, compact: true, animationName: .constant(""), customize: {}).environment(model))
        window.orderFrontRegardless()
        defer {
            window.contentView = nil
            window.close()
            studio.close()
        }
        try await wait("The sharp film") { loop.isSharp }
        let scale = window.backingScaleFactor, width = try #require(loop.viewportPixelWidth)
        #expect(abs(Double(width) - 600 * scale) <= 2 && !loop.isZoomed)
        #expect(loop.shelf.entries.count == 1, "Nothing is drawn ahead while the video stands still")
        model.karaokePreviewPlayer.setPreviewState(videoTitle: "Episode.mkv", currentMs: 0, isPlaying: true)
        try await wait("The next line") { loop.shelf.entries.count == 2 }
        guard case .song(let shown) = loop.shown, case .song(let next)? = loop.shelf.entries.last?.scene else {
            Issue.record("No lines of the song")
            return
        }
        #expect(shown.line.index == 0 && next.line.index == 1)
        window.setContentSize(CGSize(width: 800, height: 400))
        try await wait("The new size") { loop.viewportPixelWidth.map { abs(Double($0) - 800 * scale) <= 2 } == true }
    }

    // MARK: 6 Fonts

    @Test("The fonts of a script are looked for again only when they are other ones") func fonts() async throws {
        let studio = try Studio(), model = studio.model, shelf = model.subReviewTools.animations
        defer { studio.close() }
        model.applyKaraokeDocument(Self.document(), mediaPath: nil)
        func draws(_ make: (inout KaraokeRenderConfig) -> Void) async -> Bool {
            make(&model.karaokeRenderConfig)
            model.refreshKaraokeRender()
            let before = shelf.scriptFonts
            await model.karaokeRenderTask?.value
            // The render drew the script itself, so a second time never looks.
            #expect(!model.drawKaraokeScript())
            return shelf.scriptFonts != before
        }
        #expect(await draws { _ in })
        #expect(await draws { $0.highlightColorHex = "#FF1100" } == false)
        #expect(await draws { $0.animation = KaraokeAnimationPreset.curated[0].animation } == false)
        #expect(await draws { $0.romajiFontSize = 70 } == false)
        #expect(await draws { $0.romajiFontName = "Georgia" })
        #expect(await draws { $0.japaneseFontName = "Hiragino Mincho ProN" })
        #expect(await draws { $0.layout = .verticalRight })
        #expect(await draws { $0.isBold = true })
        // A font that is chosen but not in the script yet is not taken for known.
        let before = shelf.scriptFonts
        model.karaokeRenderConfig.romajiFontName = "Menlo"
        #expect(!model.drawKaraokeScript() && shelf.scriptFonts == before)
        model.refreshKaraokeRender()
        await model.karaokeRenderTask?.value
        #expect(shelf.scriptFonts?.faces.contains { $0.family == "Menlo" } == true && shelf.scriptFonts != before)
        // Another video, and a script that was taken away.
        model.karaokePreviewPlayer.setPreviewState(videoTitle: "Episode.mkv")
        #expect(model.drawKaraokeScript() && !model.drawKaraokeScript())
        let script = model.karaokePreviewScript
        model.karaokePreviewScript = ""
        #expect(!model.drawKaraokeScript() && shelf.scriptFonts == nil)
        model.karaokePreviewScript = script
        #expect(model.drawKaraokeScript())
    }

    @Test("The fonts of imported songs and of tags count") func scriptFonts() {
        func fonts(_ style: String, _ text: String, video: String? = nil, isLoaded: Bool = false) -> KaraokeScriptFonts {
            KaraokeScriptFonts(script: """
            [Script Info]
            [V4+ Styles]
            Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic
            Style: Karaoke,Arial,52,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0
            Style: \(style)
            [Events]
            Dialogue: 0,0:00:01.00,0:00:02.00,Karaoke,,0,0,0,,\(text)
            """, video: video.map { URL(filePath: $0) }, isVideoLoaded: isLoaded)
        }
        let plain = fonts("OP,Georgia,40,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0", "{\\k20}ki{\\fad(1,2)}mi")
        #expect(plain.faces.map(\.family).sorted() == ["Arial", "Georgia"] && plain.tags.isEmpty)
        #expect(plain == fonts("ED,Georgia,60,&H000000FF,&H00FFFFFF,&H00000000,&H00000000,0,0", "{\\k40}{\\t(\\frz20)}another"))
        #expect(plain != fonts("OP,Menlo,40,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0", "kimi"))
        #expect(fonts("OP,Georgia,40,&H0,&H0,&H0,&H0,0,0", "{\\fnMenlo\\b1}ki{\\fnTimes New Roman}mi").tags == ["Menlo", "Times New Roman"])
        #expect(plain != fonts("OP,Georgia,40,&H0,&H0,&H0,&H0,0,0", "kimi", video: "/a.mkv") && fonts("OP,Georgia,40,&H0,&H0,&H0,&H0,0,0", "\\fn").tags == [""])
        #expect(fonts("OP,Georgia,40,&H0,&H0,&H0,&H0,0,0", "kimi", video: "/a.mkv") != fonts("OP,Georgia,40,&H0,&H0,&H0,&H0,0,0", "kimi", video: "/a.mkv", isLoaded: true))
    }
}

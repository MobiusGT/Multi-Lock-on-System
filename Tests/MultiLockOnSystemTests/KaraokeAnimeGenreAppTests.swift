import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import MultiLockOnSystem

/// 19l: every new preset and icon goes through the renderer that mpv and IINA have.
@Suite("19l Anime genres in libass", .serialized)
struct KaraokeAnimeGenreRenderTests {
    static let size = VideoSize(width: 1_280, height: 720)

    /// From 1 s to 4 s, and sung from 1.5 s to 3.5 s.
    static func script(_ text: String, _ preset: KaraokeAnimationPreset, style: KaraokeStyle = KaraokeStyle()) throws -> String {
        var karaoke = try #require(CueKaraoke(evenly: text, durationMs: 2_000, tagStyle: preset.fill ?? .kf, style: style.animated(preset.animation)))
        karaoke.leadCs = 50
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 4_000, text: text, karaoke: karaoke)
        return ASSExporter.render([cue], options: SubtitleExportOptions(videoWidth: size.width, videoHeight: size.height))
    }

    static func frames(_ script: String, at times: [Double]) async throws -> [ASSRasterizedBitmapFrame] {
        let request = ASSBitmapRasterizationRequest(
            script: .string(script), canvasSize: size, times: .seconds(times), configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var found: [ASSRasterizedBitmapFrame] = []
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) { found.append(frame) }
        return found
    }

    static func ink(_ frame: ASSRasterizedBitmapFrame) -> Int {
        guard !frame.isEmpty else { return 0 }
        let (width, height, row) = (frame.width, frame.height, frame.bytesPerRow)
        return frame.rgbaData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            var sum = 0
            for y in 0..<height { for x in 0..<width where raw[y * row + x * 4 + 3] > 40 { sum += 1 } }
            return sum
        }
    }

    /// The lowest row that someone sees something in.
    private static func bottom(_ frame: ASSRasterizedBitmapFrame) -> Int {
        let (width, height, row) = (frame.width, frame.height, frame.bytesPerRow)
        return Int(frame.placementRect.minY) + frame.rgbaData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            (0..<height).last { y in (0..<width).contains { raw[y * row + $0 * 4 + 3] > 40 } } ?? 0
        }
    }

    @Test("Every preset is drawn while its line is sung, and its shapes are drawn too", arguments: KaraokePresetCategory.genres)
    func genre(_ genre: KaraokePresetCategory) async throws {
        for preset in genre.presets {
            let script = try Self.script("kimi no koe ga", preset), times = [1.6, 1.9, 2.2, 2.5, 2.8, 3.1, 3.4]
            for frame in try await Self.frames(script, at: times) { #expect(Self.ink(frame) > 1_500, "\(preset.name): \(Self.ink(frame))") }

            // The same with a report of each event.
            var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: Self.size, times: .seconds(times))
            request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
            let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
            var shown: Set<Int> = [], samples = 0
            for try await sample in PsychoFrameTools.inspectASS(request) {
                samples += 1
                #expect(sample.events.contains { $0.visiblePixelCount > 0 }, "\(preset.name)")
                shown.formUnion(sample.events.filter { $0.isolatedBounds != nil }.map(\.index))
            }
            #expect(samples == times.count && shown.allSatisfy(events.indices.contains), "\(preset.name)")
            let shapes = events.indices.filter { events[$0].contains("\\p1}") }
            #expect(shapes.isEmpty || !shown.isDisjoint(with: shapes), "\(preset.name) has shapes that nobody sees")
        }
    }

    @Test("Each icon of the app is drawn in the middle, with every color that it has") func icons() async throws {
        for icon in CompositeVectorIcon.builtIn + CompositeVectorIcon.settings + CompositeVectorIcon.bounceGuides {
            let picture = try await KaraokeIconRenderer.picture(of: icon), data = try #require(picture.dataProvider?.data as Data?), side = CompositeVectorIcon.previewSide
            #expect(picture.width == side && picture.height == side)
            var (left, right, top, bottom) = (side, 0, side, 0), found: Set<String> = []
            for y in stride(from: 0, to: side, by: 1) {
                for x in stride(from: 0, to: side, by: 1) {
                    let place = y * picture.bytesPerRow + x * 4
                    guard data[place + 3] > 20 else { continue }
                    (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
                    if data[place + 3] > 250 { found.insert(String(format: "#%02X%02X%02X", data[place], data[place + 1], data[place + 2])) }
                }
            }
            #expect(abs(left + right - side) <= 4 && abs(top + bottom - side) <= 4 && max(right - left, bottom - top) >= 355, "\(icon.name): \(left)...\(right), \(top)...\(bottom)")
            // A layer that can be seen through mixes with the one below it.
            for layer in icon.layers where layer.opacity == 1 && !layer.colorHex.isEmpty { #expect(found.contains(layer.colorHex), "\(icon.name): \(layer.colorHex)") }
        }
    }

    @Test("A syllable goes down below the guide and comes back up, and without the option it stays", arguments: [KaraokeTagStyle.k, .kf, .ko])
    func pushDown(_ fill: KaraokeTagStyle) async throws {
        // One syllable, sung from 1.5 s to 3.5 s. The guide leaves it after 0.12 s.
        let times = [1.4, 1.56, 1.6, 2.2, 3.4]
        func bottoms(_ motion: KaraokeGuideMotion?) async throws -> [Int] {
            let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: .catPaw, guideMotion: motion)
            return try await Self.frames(Self.script("ko", .init(name: "", fill: fill, animation: animation)), at: times).map(Self.bottom)
        }
        let pushed = try await bottoms(.init(pushesDown: true)), still = try await bottoms(nil)
        let gaps = zip(pushed, still).map { $0 - $1 }
        #expect(gaps[1] >= 2 && gaps[2] >= 2 && gaps[3] == 0 && gaps[4] == 0, "\(pushed), \(still)")
        // Before it is sung, a line with \\ko that is in parts has a slightly smaller shadow than a whole one.
        #expect(fill == .ko ? abs(gaps[0]) <= 2 : gaps[0] == 0, "\(pushed), \(still)")
    }

    @Test("Pictures for a look at the presets", .enabled(if: ProcessInfo.processInfo.environment["SHOTS"] != nil), arguments: ["Capture Capsule Bounce", "Capture Catch-Wobble Finale", "Cat Paw Stamp Bounce", "Prism Star Wand Guide"])
    func look(_ name: String) async throws {
        let preset = try #require(KaraokeAnimationPreset.curated.first { $0.name == name }), start = stride(from: 1.45, to: 2.04, by: 0.025), end = stride(from: 3.05, to: 4, by: 0.04)
        let times: [Double] = Array(start) + Array(end)
        let frames = try await Self.frames(Self.script("ki mi no ko e", preset, style: KaraokeStyle(fontSize: 100)), at: times), columns = 6, (width, height) = (520, 150)
        let context = try #require(CGContext(
            data: nil, width: columns * width, height: 8 * height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.12, green: 0.13, blue: 0.18, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: columns * width, height: 8 * height))
        for (place, frame) in frames.enumerated() {
            guard let image = KaraokePreviewThumbnailCache.image(of: frame) else { continue }
            let cell = CGRect(x: place % columns * width, y: (7 - place / columns) * height, width: width - 4, height: height - 4)
            context.saveGState()
            context.clip(to: cell)
            context.draw(image, in: CGRect(x: cell.minX + frame.placementRect.minX - 380, y: cell.minY + 700 - frame.placementRect.maxY, width: CGFloat(frame.width), height: CGFloat(frame.height)))
            context.restoreGState()
        }
        let sheet = try #require(context.makeImage()), folder = try #require(ProcessInfo.processInfo.environment["SHOTS"])
        try NSBitmapImageRep(cgImage: sheet).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }
}

/// A picture file, the sheet that converts it, and **My Icons**.
@Suite("19l Import Custom Icon", .serialized, .onScreen)
@MainActor
struct KaraokeIconImportTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "mls-19l-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A red circle, on white for a JPEG.
    private func file(_ name: String, in folder: URL, side: Int = 200, dot: CGColor = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1), _ type: NSBitmapImageRep.FileType = .png) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )), url = folder.appending(path: name)
        if type == .jpeg {
            context.setFillColor(.white)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        context.setFillColor(dot)
        context.fillEllipse(in: CGRect(x: side / 10, y: side / 10, width: side * 8 / 10, height: side * 8 / 10))
        let image = try #require(context.makeImage()), data = try #require(NSBitmapImageRep(cgImage: image).representation(using: type, properties: [.compressionFactor: 0.95]))
        try data.write(to: url)
        return url
    }

    private func picture(_ url: URL) throws -> KaraokeIconFile.Picture {
        guard case .picture(let picture) = try KaraokeIconFile.open(url) else { throw CocoaError(.fileReadCorruptFile) }
        return picture
    }

    @Test("Each change converts the picture again, a newer one cancels the one before, and what is wrong is said") func converting() async throws {
        let folder = try folder(), drawn = Mutex(0)
        defer { try? FileManager.default.removeItem(at: folder) }
        var taken: [CompositeVectorIcon] = []
        let item = KaraokeIconImport(try picture(file("Dot.jpg", in: folder, .jpeg)), use: "the ball", renderer: { icon in
            drawn.withLock { $0 += 1 }
            return try await KaraokeIconRenderer.picture(of: icon)
        }) { icon, _ in taken.append(icon) }
        #expect(item.name == "Dot" && item.picture.source.isOpaque && item.picture.original?.width == 200 && !item.canFinish)
        item.finish()
        #expect(taken.isEmpty, "Not before there is an icon")
        await item.convert()
        let first = try #require(item.result?.icon)
        #expect(item.canFinish && item.preview?.width == CompositeVectorIcon.previewSide && first.layers.count >= 1 && drawn.withLock { $0 } == 1)

        item.options.colorCount = 2
        let older = Task { await item.convert() }
        await Task.yield()
        older.cancel()
        item.options.background = 0
        await item.convert()
        await older.value
        #expect(item.result?.icon.layers.count == 2 && item.canFinish && item.problem == nil && drawn.withLock { $0 } <= 3, "The white is a layer now")

        item.name = "  My Dot "
        item.finish()
        #expect(taken.map(\.name) == ["My Dot"] && taken.first?.layers == item.result?.icon.layers)

        let empty = KaraokeIconImport(try picture(file("Nothing.png", in: folder, dot: .clear)), use: nil) { _, _ in }
        await empty.convert()
        #expect(empty.problem == KaraokeImageError.empty.localizedDescription && !empty.canFinish && empty.preview == nil)
        let soup = folder.appending(path: "soup.webp")
        try Data("soup".utf8).write(to: soup)
        #expect(throws: KaraokeImageError.unsupported) { _ = try KaraokeIconFile.open(soup) }
    }

    @Test("Icons are kept beside the presets, once each, and undo takes them out and back") func shelf() async throws {
        let studio = try Studio(), folder = try folder(), shelf = studio.model.subReviewTools.animations.icons, undo = studio.undo
        defer { studio.close(); try? FileManager.default.removeItem(at: folder) }
        let store = KaraokeIconStore(layout: ProjectStorageLayout(baseURL: studio.folder))
        shelf.read()
        #expect(shelf.saved.isEmpty && shelf.message == nil)
        try await shelf.open(file("Dot.png", in: folder), for: "the ball", undoManager: undo) { _, _ in }
        let item = try #require(shelf.importing)
        #expect(item.use == "the ball" && shelf.saved.isEmpty)
        await item.convert()
        studio.step { item.finish() }
        await shelf.finishSaving()
        #expect(shelf.saved.map(\.name) == ["Dot"] && (try? store.load())?.map(\.name) == ["Dot"] && undo.undoActionName == "Add Icon")
        let dot = try #require(item.result?.icon)
        #expect(shelf.add(dot).name == "Dot" && shelf.saved.count == 1, "The same one is there already")
        var paw = CompositeVectorIcon.catPaw
        paw.setColor("#112233", ofLayer: 0)
        #expect(shelf.add(paw).name == "Cat Paw Stamp 2", "The names of the app stay with its own icons")
        undo.undo()
        await shelf.finishSaving()
        #expect(shelf.saved.isEmpty && (try? store.load())?.isEmpty == true)
        undo.redo()
        #expect(shelf.saved.map(\.name) == ["Cat Paw Stamp 2", "Dot"])
        studio.step { shelf.delete(named: "Dot", undoManager: undo) }
        #expect(shelf.saved.count == 1 && undo.undoActionName == "Delete Icon")
        undo.undo()

        // Another start of the app, and a damaged file.
        let next = KaraokeIconShelf()
        next.keep(in: store)
        #expect(next.saved.isEmpty, "Nothing is read before someone looks")
        await shelf.finishSaving()
        next.read()
        await next.finishSaving()
        #expect(next.saved == shelf.saved)
        try Data("{}".utf8).write(to: store.url)
        let damaged = KaraokeIconShelf()
        damaged.keep(in: store)
        damaged.read()
        await damaged.finishSaving()
        #expect(damaged.saved.isEmpty && damaged.message?.isError == true)

        // An SVG file is an icon at once.
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 8 8\"><rect width=\"8\" height=\"8\" fill=\"#336699\"/></svg>".utf8).write(to: folder.appending(path: "Box.svg"))
        shelf.importing = nil
        await shelf.open(folder.appending(path: "Box.svg"), undoManager: nil)
        #expect(shelf.saved.first?.name == "Box" && shelf.importing == nil && shelf.message?.isError == false)
        await shelf.open(folder.appending(path: "gone.png"), undoManager: nil)
        #expect(shelf.message?.isError == true)
    }

    @Test("A guide with an icon goes on the lines in one undo step, and lines with locked text keep theirs") func applying() throws {
        let studio = try Studio(), model = studio.model, preset = try #require(model.subReviewTools.animations.preset(named: "Capture Capsule Bounce"))
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        let before = studio.cues.map(\.karaokeRaw)
        studio.step { model.setKaraokeAnimation(preset.animation, fill: preset.fill, of: Set(studio.cues.map(\.uid)), undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == preset.animation && preset.animation.guideMotion?.pushesDown == true && studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }

    @Test("The switches of the guide are one undo step each, and all of them off are nothing", .timeLimit(.minutes(1))) func switches() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        var choice = KaraokeAnimationChoice(), settled = 0
        choice.fillMode = .bouncingBallGuide
        let steps = KaraokeChoiceSteps(choice: Binding(get: { choice }, set: { choice = $0 })) { _ in settled += 1 }
        page.show(
            VStack {
                KaraokeIconRow(use: "the ball", icon: .catPaw, steps: steps) { $0.animation.guideIcon = $1 }
                KaraokeGuideMotionRow(steps: steps)
            }
            .padding(Space.lg).background(Surface.sheet).environment(page.model), size: CGSize(width: 640, height: 240)
        )
        try await page.wait("The icon") { page.describes("Cat Paw Stamp") && !page.buttons("Choose Icon…").isEmpty && !page.buttons("Import…").isEmpty }
        KaraokeLibraryUITests.shoot(page.window.contentView, "icon-row")
        func press(_ title: String) { _ = page.buttons(title, role: .checkBox)[0].perform(NSSelectorFromString("accessibilityPerformPress")) }
        press("Push Syllables Down")
        #expect(choice.animation.guideMotion == .init(pushesDown: true, opticalHitboxEnabled: false) && settled == 1)
        choice.animation.guideMotion = nil
        try await page.press("Remove") { choice.animation.guideIcon == nil }
    }

    @Test("The sheet shows the picture beside the icon, fits the smallest window, and hands the icon over", .timeLimit(.minutes(1))) func sheet() async throws {
        let page = try Page(lines: 1, mode: .compact), folder = try folder()
        defer { page.close(); try? FileManager.default.removeItem(at: folder) }
        var taken: [CompositeVectorIcon] = []
        let item = KaraokeIconImport(try picture(file("Red Dot.jpg", in: folder, .jpeg)), use: "the ball") { icon, _ in taken.append(icon) }
        page.show(KaraokeIconImportSheet(item: item).background(Surface.sheet), size: CGSize(width: 640, height: 528))
        try await page.wait("The icon") { item.canFinish && page.isEnabled("Use Icon") == true }
        #expect(page.describes("Original") && page.describes("Preview") && page.describes("Remove Background") && page.describes("Red Dot · 200 × 200 pixels") && page.describes("Light"))
        try await page.settle()
        KaraokeLibraryUITests.shoot(page.window.contentView, "icon-import")
        let size = NSHostingView(rootView: KaraokeIconImportSheet(item: item)).fittingSize
        #expect(size.width == 640 && size.height <= 528, "\(size)")
        try page.adjust("Colors", up: false)
        try await page.wait("Fewer colors") { item.options.colorCount < 6 && item.canFinish }
        try await page.press("Use Icon") { taken.count == 1 }
    }

    @Test("The chooser has the icons of the app and one's own", .timeLimit(.minutes(1))) func chooser() async throws {
        let page = try Page(lines: 1, mode: .compact), shelf = KaraokeIconShelf()
        defer { page.close() }
        var mine = CompositeVectorIcon.crown, chosen: [String] = []
        mine.setColor("#123456", ofLayer: 0)
        mine.name = "Mine"
        shelf.add(mine)
        page.show(KaraokeIconChooser(shelf: shelf, current: .catPaw, undoManager: nil) { chosen.append($0.name) }.background(Surface.sheet), size: CGSize(width: 360, height: 320))
        try await page.wait("The icons") { !page.buttons("Mine").isEmpty && !page.buttons("Cat Paw Stamp").isEmpty }
        KaraokeLibraryUITests.shoot(page.window.contentView, "icon-chooser")
        try await page.press("Mine") { chosen == ["Mine"] }
    }

    @Test("With more than 200 presets, only the cards on screen are drawn, and the genres are behind one menu", .timeLimit(.minutes(1))) func lazyCards() async throws {
        let page = try Page(lines: 1, mode: .compact), shelf = page.model.subReviewTools.animations, drawn = Mutex<Set<String>>([])
        defer { page.close() }
        let blank = try #require(CGContext(
            data: nil, width: 320, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        shelf.previews = KaraokePreviewThumbnailCache(layout: nil) { sample in
            drawn.withLock { _ = $0.insert(sample.name) }
            return Array(repeating: blank, count: KaraokePreviewSample.frameCount)
        }
        var choice = KaraokeAnimationChoice(), name = ""
        let library = KaraokeAnimationLibraryView(choice: Binding(get: { choice }, set: { choice = $0 }), name: Binding(get: { name }, set: { name = $0 }), cardsHeight: 320) { _ in }
        page.show(library.background(Surface.sheet).environment(page.model), size: CGSize(width: 640, height: 560))
        try await page.wait("The first cards") { drawn.withLock { $0.count } >= 3 }
        try await page.settle()
        #expect(drawn.withLock { $0.count } <= 24, "\(drawn.withLock { $0.count }) of \(KaraokeAnimationPreset.builtIn.count)")
        #expect(page.buttons("Mecha & Sci-Fi").isEmpty)
        #expect(["Anime Genres"] == menus(of: page), "\(menus(of: page))")
        shelf.gallery.filter = .category(.monsterTamer)
        try await page.wait("Its cards") { drawn.withLock { $0.contains("Capture Capsule Bounce") } }
        try await page.settle()
        #expect(["Anime Genres, Monster Tamer & Adventure"] == menus(of: page), "\(menus(of: page))")
        #expect(drawn.withLock { $0.count } <= 40)
    }

    /// The names on the page that start with **Anime Genres**. A menu and its cell both give one.
    private func menus(of page: Page) -> Set<String> {
        _ = page.buttons("Anime Genres")
        func all(in node: NSObject) -> [String] {
            _ = node.ask("accessibilityRole")
            // The title of a menu comes with a font.
            let names = ["accessibilityLabel", "accessibilityTitle"].compactMap { node.ask($0) }.compactMap { $0 as? String ?? ($0 as? NSAttributedString)?.string }
            return names.filter { $0.hasPrefix("Anime Genres") }.prefix(1) + (node.ask("accessibilityChildren") as? [NSObject] ?? []).flatMap(all)
        }
        return Set(page.window.contentView.map(all) ?? [])
    }
}

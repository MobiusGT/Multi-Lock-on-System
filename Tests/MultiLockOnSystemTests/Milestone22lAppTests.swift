import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

struct Milestone22lAppTests {
    private var bundle: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    }

    private func scratch() throws -> URL {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func starterBundle(in root: URL) throws -> URL {
        let directory = root.appending(path: "bundle", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = "starter-pack.mlspack"
        try FileManager.default.copyItem(at: bundle.appending(path: file), to: directory.appending(path: file))
        return directory
    }

    @MainActor @Test func discovery() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try starterBundle(in: root)
        let shelf = KaraokePackShelf(layout: .init(baseURL: root), bundledDirectory: directory)
        #expect(shelf.manifests.isEmpty && !shelf.isLoading)
        await shelf.refresh()
        let manifest = try #require(shelf.manifests.first)
        #expect(manifest.isBundled && manifest.name == "Harbor Lights")
        // The manifest scan must not have cached the movement.
        let file = directory.appending(path: "starter-pack.mlspack")
        var copy = try KaraokePackCodec.read(file)
        copy.movements[0].title = "After Discovery"
        try KaraokePackCodec.encode(copy).write(to: file)
        #expect(await shelf.items(for: .movement).first?.title == "After Discovery")
        await shelf.deletePack(id: manifest.id)
        #expect(shelf.message != nil && FileManager.default.fileExists(atPath: file.path))
        await shelf.setEnabled(false, for: manifest.id)
        let reopened = KaraokePackShelf(layout: .init(baseURL: root), bundledDirectory: directory)
        await reopened.refresh()
        #expect(reopened.disabledPackIDs == [manifest.id])
        #expect(await reopened.items(for: .trail).isEmpty)
        await reopened.setEnabled(true, for: manifest.id)
        #expect(await reopened.items(for: .trail).count == 3)
    }

    @MainActor @Test func importAndExport() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = KaraokePackShelf(layout: .init(baseURL: root), bundledDirectory: nil)
        let url = root.appending(path: "mine.mlspack")
        let recipes = KaraokeCustomEffectRecipe.starterTemplates
        await shelf.exportRecipesAsPack(name: "My Pack", author: "Editor", notes: "Test", recipes: recipes, to: url)
        let pack = try KaraokePackCodec.read(url)
        #expect(pack.recipes.map(\.recipe) == recipes && pack.changes.isEmpty)
        #expect(pack.manifest.name == "My Pack" && pack.manifest.author == "Editor" && pack.manifest.notes == "Test")
        let source = try String(contentsOf: url, encoding: .utf8)
        try source.replacingOccurrences(of: #""count":5"#, with: #""count":500"#).write(to: url, atomically: true, encoding: .utf8)
        await shelf.openImport(url)
        let preview = try #require(shelf.importing)
        #expect(!preview.changes.isEmpty && preview.filename == "mine.mlspack")
        #expect(await shelf.items(for: .recipe).isEmpty)
        try Data().write(to: url)
        await shelf.confirmImport(preview)
        #expect(shelf.importing == nil && shelf.message == nil)
        let installed = try #require(shelf.manifests.first)
        #expect(!installed.isBundled && installed.id == pack.manifest.id)
        let loaded = await shelf.items(for: .recipe)
        #expect(loaded.map(\.value) == preview.document.recipes.map(KaraokePackSearchValue.recipe))
        await shelf.deletePack(id: installed.id)
        #expect(shelf.manifests.isEmpty && shelf.message == nil)
        #expect(await shelf.items(for: .recipe).isEmpty)
    }

    @MainActor @Test func searchAndUndo() async throws {
        let root = try scratch(), studio = try Studio()
        defer { studio.close(); try? FileManager.default.removeItem(at: root) }
        let shelf = KaraokePackShelf(layout: .init(baseURL: root), bundledDirectory: try starterBundle(in: root))
        let browser = KaraokeEffectBrowser()
        await browser.prepare()
        await shelf.refresh()
        let id = try #require(shelf.manifests.first?.id)
        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid))
        var choice = KaraokeAnimationChoice(), settled = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            settled += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }
        for query in ["skipping-stone", "Skipping Stone", "Harbor Flights", "pebble"] {
            browser.search = query
            await browser.searchPacks(shelf)
            #expect(browser.results.contains { $0.item.title == "Skipping Stone" })
        }
        for (alias, title) in [("shorebound", "Skipping Stone"), ("glasscord", "Reef Braid"), ("briny", "Salt Crystals")] {
            browser.search = alias
            await browser.searchPacks(shelf)
            let hit = try #require(browser.results.first { $0.item.title == title })
            let labels = [hit.item.title, hit.item.groupTitle, hit.item.subtitle, hit.matchedTag ?? ""]
            #expect(!labels.joined().localizedCaseInsensitiveContains(alias))
            await shelf.setEnabled(false, for: id)
            #expect(!browser.results.contains { $0.item.id == hit.item.id })
            await browser.searchPacks(shelf)
            #expect(!browser.results.contains { $0.item.id.hasPrefix("pack.") })
            await shelf.setEnabled(true, for: id)
            await browser.searchPacks(shelf)
            let restored = try #require(browser.results.first { $0.item.id == hit.item.id })
            let before = studio.cues.map(\.karaokeRaw)
            settled = 0
            studio.step { browser.select(restored.item, steps: steps) }
            #expect(settled == 1 && studio.cues[0].karaokeRaw != before[0] && studio.cues[1].karaokeRaw == before[1])
            #expect(studio.cues[0].karaoke?.animation == choice.animation)
            studio.undo.undo()
            #expect(studio.cues.map(\.karaokeRaw) == before)
            studio.undo.redo()
        }
        let names = KaraokeAnimationEffects.Slot.guide.used(in: choice.animation)
        #expect(names.contains("Skipping Stone") && names.contains("Reef Braid"))
        #expect(choice.animation.customRecipes.first?.name == "Salt Crystals")
        let movement = KaraokeGuideMovementRow(steps: steps), trail = KaraokeGuideTrackRow(steps: steps)
        studio.step { movement.selection.wrappedValue = .skateboard }
        studio.step { trail.selection.wrappedValue = .glowingCometRibbon }
        #expect(choice.animation.guideMotion?.packMovement == nil && choice.animation.guideMotion?.packTrail == nil)
        for slot in [KaraokePackSlot.movement, .trail, .recipe] {
            let item = try #require(await shelf.items(for: slot).first)
            studio.step { steps.change { $0.selectEffect(KaraokeSearchCatalog.effect(for: item), exit: false) } }
        }
        #expect(choice.animation.guideMotion?.packMovement != nil && movement.selection.wrappedValue == .classicHop)
        #expect(choice.animation.guideMotion?.packTrail != nil && trail.selection.wrappedValue == .none)
        let recipe = try #require(await shelf.items(for: .recipe).first)
        let start = settled
        for _ in 0..<4 {
            studio.step { steps.change { $0.selectEffect(KaraokeSearchCatalog.effect(for: recipe), exit: false) } }
        }
        #expect(settled == start + 2 && Set(choice.animation.customRecipes.map(\.id)).count == 4)
    }

    @MainActor @Test(.onScreen) func compactCustomizer() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let animations = page.model.subReviewTools.animations
        let shelf = animations.packShelf, browser = animations.gallery.effects
        await shelf.openImport(bundle.appending(path: "starter-pack.mlspack"))
        let preview = try #require(shelf.importing)
        await shelf.confirmImport(preview)
        let pack = try #require(shelf.manifests.first)
        animations.gallery.page = .customize
        var choice = KaraokeAnimationChoice()
        choice.animation.setGuidePackTrail(preview.document.trails[0])
        var settled = 0
        let view = KaraokeAnimationLibraryView(choice: .init(get: { choice }, set: { choice = $0 }), name: .constant(""), inPage: true) { _ in settled += 1 }
        let compact = CGSize(width: 880, height: 560)
        page.window.setContentSize(compact)
        page.show(ScrollView { view }, size: compact)
        try await page.wait("Mounted search") { !page.buttons("Find").isEmpty }
        browser.search = "shorebound"
        try await page.wait("Pack result") { !page.buttons("Skipping Stone").isEmpty }
        await shelf.setEnabled(false, for: pack.id)
        try await page.wait("Disabled pack removed") { page.buttons("Skipping Stone").isEmpty }
        await shelf.setEnabled(true, for: pack.id)
        try await page.wait("Re-enabled pack") { !page.buttons("Skipping Stone").isEmpty }
        try await page.press("Skipping Stone") { settled == 1 && browser.selectedTab == .currentSettings }
        try await page.wait("Guide controls") { !page.buttons("Pack Trails…").isEmpty }
        // Native menus expose their name as AXTitle. Measure the toolbar's enclosing scroll content.
        page.window.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(page.views(NSScrollView.self, in: page.window.contentView).first)
        #expect((scroll.documentView?.frame.width ?? 0) <= compact.width)
        for title in ["Pack Movements…", "Pack Trails…", "Browse Trails…"] {
            let frame = try #require(page.frames(title).first, "\(title)")
            #expect(frame.minX >= 0 && frame.maxX <= 880, "\(title) \(frame)")
        }
        #expect(page.describes("Skipping Stone") && page.describes("Reef Braid"))
        #expect(!page.describes("shorebound") && !page.describes("glasscord"))
        browser.selectedTab = .customStudio
        try await page.wait("Studio pack actions") { !page.buttons("Add from Pack…").isEmpty && !page.buttons("Export Pack…").isEmpty }
    }

    @MainActor @Test(.onScreen) func manager() async throws {
        let root = try scratch(), page = try Page(lines: 1, mode: .compact)
        defer { page.close(); try? FileManager.default.removeItem(at: root) }
        let shelf = KaraokePackShelf(layout: .init(baseURL: root), bundledDirectory: bundle)
        page.show(KaraokePackManagerSheet(shelf: shelf, recipes: []).sheetCanvas(), size: .init(width: 880, height: 560))
        try await page.wait("Bundled pack and manager controls") {
            page.frame(describedAs: "Harbor Lights") != nil && !page.buttons("Import .mlspack…").isEmpty
        }
        #expect(page.buttons("Delete Harbor Lights").isEmpty)
        let frames = try ["Import .mlspack…", "Export Custom Recipes as .mlspack…", "Done"].map { title in
            try #require(page.frames(title).first)
        }
        #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= 880 })
        #expect(frames[0].maxX <= frames[1].minX && frames[1].maxX <= frames[2].minX)
    }
}

extension Milestone22lAppTests {
    private static let size = VideoSize(width: 1_280, height: 720)

    private func script(_ animation: KaraokeAnimation, vertical: Bool) -> String {
        let words = vertical ? ["ら", "み", "そ", "ら"] : ["La", "mi", "so", "ra"]
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 4_000, text: words.joined(), romaji: "",
            syllables: words.map { KaraokeSyllable(text: $0, romaji: "", durationCs: 60) }, leadCs: 20)
        var config = KaraokeRenderConfig()
        config.layout = vertical ? .verticalRight : .classicFansub
        config.videoWidth = Self.size.width
        config.videoHeight = Self.size.height
        config.showTranslation = false
        config.showRomaji = false
        config.showRuby = false
        // With no system provider, use the attached face’s PostScript name, not its CoreText family alias.
        config.japaneseFontName = vertical ? "HiraginoSans-W3" : "Arial"
        config.glowColorHex = "#FF00FF"
        config.glowSize = 6
        config.animation = animation
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    private struct Event {
        let line: Substring
        var layer: Int { Int(line.dropFirst("Dialogue: ".count).prefix { $0 != "," }) ?? -1 }
        var drawing: Bool { line.contains(#"\p1}"#) }

        // The ball's actual, quantized ASS legs are the reference, independent of the trail generator.
        func guidePosition(_ time: Double, vertical: Bool) -> Double? {
            func seconds(_ value: Substring) -> Double {
                value.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            }
            let fields = line.split(separator: ",", maxSplits: 3)
            let start = seconds(fields[1]), end = seconds(fields[2])
            guard start <= time, time < end, let move = line.firstMatch(of: /\\move\(([^)]+)\)/) else { return nil }
            let values = move.output.1.split(separator: ",").compactMap { Double($0) }
            guard values.count == 4 else { return nil }
            let i = vertical ? 1 : 0
            return values[i] + (values[i + 2] - values[i]) * (time - start) / (end - start)
        }
    }

    @Test("All starter effects in libass with only the attached font", arguments: [false, true])
    func render(vertical: Bool) async throws {
        let pack = try KaraokePackCodec.read(bundle.appending(path: "starter-pack.mlspack"))
        let items = KaraokePackStore.searchItems(for: pack)
        try #require(items.count == 8)
        let aliases = pack.movements.flatMap(\.searchAliases) + pack.trails.flatMap(\.searchAliases) + pack.recipes.flatMap(\.searchAliases)
        let font = URL(filePath: vertical ? "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc" : "/System/Library/Fonts/Supplemental/Arial.ttf")
        let fonts: [ASSFontSource] = [.data(name: font.lastPathComponent, data: try Data(contentsOf: font))]
        let configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        // Three positions in the first hop, then the following landings and flights.
        let times = [1.34, 1.52, 1.74, 1.82, 2.12, 2.42, 2.72, 3.02]
        for item in items {
            var animation = KaraokeAnimation()
            switch item.value {
            case .movement(let spec): animation.setGuidePackMovement(spec)
            case .trail(let spec): animation.setGuidePackTrail(spec)
            case .recipe(let spec): animation.customRecipes = [spec.recipe]
            case .guide: Issue.record("Unexpected guide in the starter pack"); return
            case .transition: Issue.record("Unexpected transition in the starter pack"); return
            case .handoff: Issue.record("Unexpected handoff in the starter pack"); return
            case .sungFX: Issue.record("Unexpected Sung FX in the starter pack"); return
            }
            let ass = script(animation, vertical: vertical)
            let lines = ass.split(separator: "\n", omittingEmptySubsequences: false)
            let events = lines.filter { $0.hasPrefix("Dialogue:") }.map(Event.init)
            let label = "\(item.title), vertical \(vertical)"
            try #require(!events.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling, "\(label)")
            #expect(aliases.allSatisfy { !ass.localizedCaseInsensitiveContains($0) }, "\(label)")
            let shapes = events.filter(\.drawing), text = events.filter { !$0.drawing }
            let guideLayer = shapes.map(\.layer).max()
            let trail = animation.guideMotion?.packTrail
            let particles = KaraokeLayerOrder.particles
            if animation.drawsParticles() {
                #expect(shapes.contains { $0.layer == particles }, "\(label)")
                #expect(text.contains { $0.line.contains("Karaoke-Japanese-Glow,") }, "\(label) missing glow")
                #expect(text.allSatisfy { $0.layer > particles }, "\(label)")
                if trail?.loose == true || !animation.customRecipes.isEmpty {
                    let loose = shapes.filter { trail == nil || $0.layer != guideLayer }
                    #expect(!loose.isEmpty && loose.allSatisfy { $0.layer == particles }, "\(label)")
                }
            }

            let inspection = ASSBatchInspectionRequest(script: .string(ass), canvasSize: Self.size, times: .seconds(times),
                fonts: fonts, allowSystemFontFallback: false, configuration: configuration)
            var seen = Set<Int>(), samples = 0
            for try await sample in PsychoFrameTools.inspectASS(inspection) {
                // CoreText's supplementary probe does not resolve the ASS vertical @ prefix.
                let diagnostics = sample.fontDiagnostics.filter { $0.confidence == .authoritativeLibass }
                #expect(diagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty }, "\(label) \(diagnostics)")
                seen.formUnion(sample.events.filter { $0.visiblePixelCount > 0 }.map(\.index))
                samples += 1
            }
            #expect(samples == times.count && seen.contains { !events[$0].drawing }, "\(label)")
            if animation.drawsParticles() {
                #expect(seen.contains { events[$0].drawing && events[$0].layer == particles }, "\(label)")
            }

            // Isolate the actual effect. Text alone cannot satisfy a missing guide, trail or emitter.
            let effect = lines.filter { line in
                guard line.hasPrefix("Dialogue:") else { return true }
                let event = Event(line: line)
                if trail != nil { return event.drawing && event.layer != guideLayer }
                if animation.hasGuide { return event.drawing && event.layer == guideLayer }
                return shapes.isEmpty || event.drawing
            }.joined(separator: "\n")
            let full = ASSBitmapRasterizationRequest(script: .string(ass), canvasSize: Self.size, fonts: fonts,
                times: .seconds(times), allowSystemFontFallback: false, configuration: configuration)
            var frames = 0
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(full) {
                #expect(!frame.isEmpty, "\(label) missing frame at \(frame.timestamp)")
                frames += 1
            }
            #expect(frames == times.count)
            let request = ASSBitmapRasterizationRequest(script: .string(effect), canvasSize: Self.size, fonts: fonts,
                times: .seconds(times), cropToTightBounds: true, allowSystemFontFallback: false, configuration: configuration)
            var rendered = 0, checked = 0
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
                guard !frame.isEmpty else { continue }
                rendered += 1
                guard trail != nil, frame.timestamp < 1.8 else { continue }
                let guide = try #require(shapes.lazy.filter { $0.layer == guideLayer }
                    .compactMap { $0.guidePosition(frame.timestamp, vertical: vertical) }.first, "\(label)")
                // Tight bounds end just after the last nontransparent pixel.
                let edge = vertical ? frame.placementRect.maxY : frame.placementRect.maxX
                #expect(edge <= ceil(guide), "\(label) at \(frame.timestamp), edge \(edge) guide \(guide)")
                checked += 1
            }
            #expect(rendered >= 2, "\(label)")
            if trail != nil { #expect(checked == 3, "\(label)") }
        }
    }
}

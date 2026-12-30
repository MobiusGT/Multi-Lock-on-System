import Foundation
import PsychoFrame
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22sKitTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let directory = root.appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let counts = [
        "starter-pack": 8, "movement-mega-pack": 1_376, "trail-mega-pack": 1_361, "guide-mega-pack": 1_441,
        "handoff-mega-pack": 1_367, "sungfx-mega-pack": 1_687, "transition-mega-pack": 1_416,
    ]

    // Share only immutable documents across the pair and rendering cases.
    private static let documents = Result {
        try Dictionary(uniqueKeysWithValues: counts.keys.map { name in
            (name, try KaraokePackCodec.read(directory.appending(path: name + ".mlspack"), isBundled: true))
        })
    }

    @Test func globalIntegrity() async throws {
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = KaraokePackStore(layout: .init(baseURL: scratch), bundledDirectory: Self.directory)
        let manifests = try await store.discover()
        #expect(await store.loadedPackCount == 0)
        #expect(manifests.count == 7 && manifests.allSatisfy(\.isBundled))
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.directory.path)
        #expect(Set(files.filter { $0.hasSuffix(".mlspack") }) == Set(Self.counts.keys.map { $0 + ".mlspack" }))

        let documents = try Self.documents.get()
        #expect(Set(documents.values.map(\.manifest)) == Set(manifests))
        var ids = Set<String>(), fields = Set<String>(), total = 0
        for (name, pack) in documents {
            let file = Self.directory.appending(path: name + ".mlspack")
            let bytes = try #require(file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            #expect((1..<8_000_000).contains(bytes))
            #expect(pack.changes.isEmpty, "\(name): \(pack.changes)")
            let manifest = pack.manifest
            fields.formUnion([manifest.name, manifest.notes, manifest.author])
            let start = total
            func collect<T: PackItem>(_ items: [T], help: KeyPath<T, String>) {
                for item in items {
                    total += 1
                    if !ids.insert(item.id).inserted { Issue.record("Duplicate item ID \(item.id) in \(name)") }
                    fields.formUnion([item.title, item.groupTitle, item[keyPath: help], item.themeBucket.rawValue])
                    fields.formUnion(item.keywords)
                }
            }
            collect(pack.movements, help: \.help)
            collect(pack.trails, help: \.help)
            collect(pack.guides, help: \.help)
            collect(pack.handoffs, help: \.help)
            collect(pack.sungFX, help: \.help)
            collect(pack.transitions, help: \.help)
            collect(pack.recipes, help: \.recipe.name)
            for guide in pack.guides {
                fields.insert(guide.icon.name)
                fields.formUnion(guide.icon.layers.compactMap(\.partLabel))
            }
            #expect(total - start == Self.counts[name], "\(name)")
            #expect(total - start == manifest.slotCounts.values.reduce(0, +))
        }
        #expect(total == 8_656 && ids.count == 8_656)
        // Private searchAliases are intentionally excluded. Check each distinct public string once.
        let violations = fields.filter { !OwnedWords.found(in: $0).isEmpty }
        #expect(violations.isEmpty)
    }

    @Test("619 curated sorted JSON and ASS preview pairs match the pre-pack SHA-256 baseline")
    func parity() throws {
        try Milestone22kKitTests().parity()
    }

    private static let nearDuplicates = [
        ("G199", "G239"), ("G274", "G914"), ("R169", "R463"), ("T351", "T352"), ("G516", "G675"),
        ("M339", "M340"), ("H356", "H742"), ("R682", "R683"), ("M819", "M820"), ("R959", "R960"),
    ]
    private static let crossSlot = [
        ("T133", "G230"), ("E497", "G304"), ("E543", "R131"), ("E208", "G221"),
        ("E407", "G290"), ("E754", "G363"), ("E627", "G355"), ("T118", "G218"),
    ]

    private func pack(_ name: String) throws -> KaraokePackDocument {
        try #require(Self.documents.get()[name])
    }

    private func animation(for code: String) throws -> KaraokeAnimation {
        func find<T: PackItem>(_ items: [T], prefix: String = "") throws -> T {
            let id = prefix + code.lowercased()
            return try #require(items.first { $0.id == id }, "Missing \(code)")
        }
        var animation = KaraokeAnimation()
        switch code.first {
        case "G":
            animation.setGuideEnabled(true)
            animation.setGuideIcon(try find(pack("guide-mega-pack").guides).icon)
        case "M": animation.setGuidePackMovement(try find(pack("movement-mega-pack").movements))
        case "R": animation.setGuidePackTrail(try find(pack("trail-mega-pack").trails))
        case "E": animation.packSungFX = [try find(pack("sungfx-mega-pack").sungFX, prefix: "pack.sungfx.")]
        case "H":
            let handoff = try find(pack("handoff-mega-pack").handoffs, prefix: "pack.handoff.")
            animation.lineTransition = .init(packHandoff: handoff)
        case "T":
            let transition = try find(pack("transition-mega-pack").transitions, prefix: "pack.transition.")
            animation.lineTransition = .init(packEntryTransition: transition, packExitTransition: transition)
        default: throw KaraokePackError.invalid
        }
        return animation
    }

    @Test(arguments: nearDuplicates + crossSlot)
    func distinctASS(_ left: String, _ right: String) throws {
        // Compare only the events of the same song. Neither a title nor two missing effects can pass.
        func dialogue(_ animation: KaraokeAnimation) -> [Substring] {
            script(animation, .classicFansub).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        }
        let plain = dialogue(.none)
        let a = try dialogue(animation(for: left)), b = try dialogue(animation(for: right))
        #expect(!a.isEmpty && !b.isEmpty && a != plain && b != plain && a != b, "\(left) / \(right)")
    }

    private func script(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode) -> String {
        let lines = ["TAIL", "ALIT"].enumerated().map { index, text in
            let start = 1_000 + 2_000 * index
            return KaraokeLine(index: index, startMs: start, endMs: start + 1_800, text: text, japanese: text, romaji: "",
                               syllables: text.map { .init(text: String($0), romaji: "", durationCs: 45) })
        }
        var config = KaraokeRenderConfig()
        config.videoWidth = 1_280
        config.videoHeight = 720
        config.layout = layout
        config.showRomaji = false
        config.showTranslation = false
        config.showRuby = false
        config.japaneseFontName = "MLS Test"
        config.safeAreaFraction = 0.2
        config.glowColorHex = "#FFEFA7"
        config.glowSize = 4
        config.tagStyle = .kf
        config.animation = animation
        return KaraokeEngine.script(.init(lines: lines), config: config)
    }

    @Test(arguments: [KaraokeLayoutMode.classicFansub, .verticalRight])
    func simultaneousSlots(_ layout: KaraokeLayoutMode) async throws {
        let guide = try #require(pack("guide-mega-pack").guides.first).icon
        let movement = try #require(pack("movement-mega-pack").movements.first { $0.propAccent == .none && $0.companionMode == .single })
        let trail = try #require(pack("trail-mega-pack").trails.first { $0.renderStyle == .sparkleWake })
        let handoff = try #require(pack("handoff-mega-pack").handoffs.first { $0.drawsParticles && !$0.usesSharedLetters })
        let transitions = try pack("transition-mega-pack").transitions
        let entry = try #require(transitions.first { $0.accent == .sparkTrail })
        let exit = try #require(transitions.first { $0.accent == .petalGust })
        let effects = try pack("sungfx-mega-pack").sungFX
        let syllable = try #require(effects.first { !$0.isLineWide && $0.syllableStyle == .risingSparks })
        let scene = try #require(effects.first { $0.isLineWide && !$0.foregroundEnabled && $0.sceneStyle == .weaponArmory })
        var recipe = try #require(pack("starter-pack").recipes.first { !$0.recipe.emitters.isEmpty }).recipe
        recipe.emitters[0].count = 999
        recipe.emitters[0].motion = .orbit
        var animation = KaraokeAnimation(guideIcon: guide, packSungFX: [syllable, scene], customRecipes: [recipe])
        animation.setGuidePackMovement(movement)
        animation.setGuidePackTrail(trail)
        animation.lineTransition = .init(packEntryTransition: entry, packExitTransition: exit, packHandoff: handoff)
        #expect(animation.customRecipes.first?.emitters.first?.count == 24)

        let shared = KaraokeGATXCodec.Document(.init(name: "Seven slots", fill: .kf, animation: animation))
        let restored = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(shared))
        #expect(restored.changes.isEmpty && restored == shared)
        let ass = script(animation, layout)
        #expect(ass.utf8.elementsEqual(script(animation, layout).utf8))
        let copy = try #require(restored.presets.first)
        #expect(ass.utf8.elementsEqual(script(copy.animation, layout).utf8))

        // A successful encode alone cannot tell us if one effect silently displaced another.
        func contribution(_ name: String, removing edit: (inout KaraokeAnimation) -> Void) {
            var other = animation
            edit(&other)
            #expect(!ass.utf8.elementsEqual(script(other, layout).utf8), "No contribution from \(name)")
        }
        contribution("guide") { $0.setGuideIcon(nil) }
        contribution("motion") { $0.setGuidePackMovement(nil) }
        contribution("trail") { $0.setGuidePackTrail(nil) }
        contribution("entry") { $0.lineTransition?.packEntryTransition = nil }
        contribution("exit") { $0.lineTransition?.packExitTransition = nil }
        contribution("handoff") { $0.lineTransition?.packHandoff = nil }
        contribution("syllable") { $0.packSungFX = [scene] }
        contribution("scene") { $0.packSungFX = [syllable] }
        contribution("recipe") { $0.customRecipes = [] }

        let rows = ass.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        try #require((1...KaraokeEventBudget.hardEventCeiling).contains(rows.count))
        try #require(rows.allSatisfy { $0.contains(#/^Dialogue: \d+,\d+:\d\d:\d\d\.\d\d,\d+:\d\d:\d\d\.\d\d,/#) })
        #expect(PlayerRules.problems(ass, width: 1_280, height: 720).isEmpty)
        let events = rows.map(ScriptEvent.init)
        #expect(events.allSatisfy { $0.end > $0.start })
        let text = events.filter { !$0.isShape }
        #expect(text.contains { $0.style.contains("Glow") } && text.contains { !$0.style.contains("Glow") })
        #expect(text.allSatisfy { $0.layer > KaraokeLayerOrder.particles })

        // Identify the guide by its paths and the scene by its palette. All remaining shapes
        // in this composition are loose particles, regardless of the layer the renderer chose.
        let guidePaths = Set(guide.inks().map(\.drawing))
        let sceneInks = [scene.primaryHex, scene.secondaryHex, scene.accentHex].compactMap(ASSExporter.assColorCode)
        var guides = 0, backgrounds = 0, particles = 0
        for event in events where event.isShape {
            let positions = event.numbers("pos"), moves = event.numbers("move")
            // ASS uses a single placement tag. A moving drawing carries its start and end in \move.
            #expect(positions.count + moves.count == 1 && positions.allSatisfy { $0.count == 2 } &&
                    moves.allSatisfy { $0.count == 4 || $0.count == 6 })
            if guidePaths.contains(event.letters) {
                guides += 1
                #expect(event.layer > KaraokeLayerOrder.particles)
            } else if sceneInks.contains(where: { event.text.contains($0) }) {
                backgrounds += 1
                #expect(event.layer == KaraokeLayerOrder.stage && !positions.isEmpty)
            } else {
                particles += 1
                #expect(event.layer == KaraokeLayerOrder.particles)
            }
        }
        #expect(guides > 0 && backgrounds > 0 && particles > 0)
        try await checkInk(ass, events: events)
    }

    private func checkInk(_ ass: String, events: [ScriptEvent]) async throws {
        let font = Self.root.appending(path: "Tests/MultiLockOnSystemKitTests/Fixtures/KaraokeTest.ttf")
        let fonts: [ASSFontSource] = [.data(name: font.lastPathComponent, data: try Data(contentsOf: font))]
        let config = PsychoFrameConfiguration(enabledCapabilities: [.assBatchInspection], audioOutputEnabled: false,
                                              embeddedSubtitlePolicy: .off)
        let size = VideoSize(width: 1_280, height: 720)
        // Entrance, first line, handoff in the 200 ms gap, second line, exit.
        let times = [0.93, 1.25, 2.90, 3.35, 4.87]
        let inspect = ASSBatchInspectionRequest(script: .string(ass), canvasSize: size, times: .seconds(times),
            fonts: fonts, allowSystemFontFallback: false, configuration: config)
        var visible = Set<Int>(), samples = 0, sawFontSelection = false
        for try await sample in PsychoFrameTools.inspectASS(inspect) {
            let diagnostics = sample.fontDiagnostics.filter { $0.confidence == .authoritativeLibass }
            if diagnostics.contains(where: { $0.resolvedFont != nil }) { sawFontSelection = true }
            #expect(diagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty })
            let ink = sample.events.filter { $0.visiblePixelCount > 0 }
            #expect(!ink.isEmpty)
            visible.formUnion(ink.map(\.index))
            samples += 1
        }
        #expect(samples == times.count && sawFontSelection)
        let drawn = events.indices.filter { visible.contains($0) }.map { events[$0] }
        #expect(drawn.contains { !$0.isShape && !$0.style.contains("Glow") })
        #expect(drawn.contains { $0.isShape && $0.layer == KaraokeLayerOrder.stage })
        #expect(drawn.contains { $0.isShape && $0.layer == KaraokeLayerOrder.particles })
        #expect(drawn.contains { $0.isShape && $0.layer > KaraokeLayerOrder.particles })

        let raster = ASSBitmapRasterizationRequest(script: .string(ass), canvasSize: size, fonts: fonts,
            times: .seconds(times), cropToTightBounds: true, allowSystemFontFallback: false, configuration: config)
        var frames = 0
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(raster) {
            try #require(!frame.isEmpty)
            let ink = frame.rgbaData.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                (0..<frame.height).contains { y in
                    (0..<frame.width).contains { x in bytes[y * frame.bytesPerRow + 4 * x + 3] > 40 }
                }
            }
            #expect(ink)
            frames += 1
        }
        #expect(frames == times.count)
    }
}

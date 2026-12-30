import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22qKitTests {
    private typealias Codec = KaraokePackCodec
    private typealias Spec = KaraokePackSungFX
    private static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let file = directory.appending(path: "sungfx-mega-pack.mlspack")
    private static let pack = Result { try Codec.read(file, isBundled: true) }

    @Test("Sorted JSON and ASS preview fingerprints measured on a8fbb71")
    func parity() throws {
        func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let presets = KaraokeAnimationPreset.curated
        #expect(presets.count == 619)
        var hashes = ""
        for preset in presets {
            let json = try encoder.encode(preset)
            let script = Data(KaraokePreviewSample(preset).script.utf8)
            hashes += "\(sha(json)) \(sha(script))\n"
        }
        #expect(sha(Data(hashes.utf8)) == "5845725a821b0337612c958cbfee8a3dd53fd75a7a7fa0a074ded50a964b38df")
    }

    @Test func catalog() throws {
        let pack = try Self.pack.get(), items = pack.sungFX
        let manifest = try Codec.readManifest(Self.file, isBundled: true)
        #expect(try Data(contentsOf: Self.file).count < 8_000_000)
        #expect(manifest == pack.manifest && manifest.slotCounts[.sungFX] == 1_687)
        #expect(manifest.name == "Sung FX & Line Scenes Mega-Pack" && manifest.version == "1.0.0")
        #expect(manifest.id == "mls.bundled.sungfx-mega-pack" && manifest.author == "Multi Lock-on System")
        #expect(pack.changes.isEmpty)
        let lines = items.filter(\.isLineWide), syllables = items.filter { !$0.isLineWide }
        #expect(items.map(\.id) == (129...1816).filter { $0 != 1814 }.map { "pack.sungfx.e\($0)" })
        #expect(lines.count == 206 && syllables.count == 1_481)
        #expect(Set(items.map(\.groupTitle)).count == 11 && Set(items.map(\.themeBucket)).count == 9)
        #expect(Set(lines.map(\.sceneStyle)) == Set(Spec.SceneStyle.allCases))
        #expect(Set(syllables.map(\.syllableStyle)) == Set(Spec.SyllableStyle.allCases))
        #expect(Set(syllables.map(\.textMotion)) == Set(Spec.TextMotion.allCases))
        #expect(Set(syllables.map(\.shapeDeck)) == Set(Spec.ShapeDeck.allCases))
        let fields = Set(items.flatMap { [$0.title, $0.help, $0.groupTitle] + $0.keywords })
        #expect(fields.allSatisfy { $0.utf8.allSatisfy { $0 < 128 } && OwnedWords.found(in: $0).isEmpty })
        #expect(try Codec.decode(Codec.encode(pack)).sungFX == items)
    }

    @Test func earlierPacksAndBounds() throws {
        let previous = [
            "starter-pack": "fcd56fa8b72e19998778339c39cb24358ab26acc94367a6d4bd1fa63943ad33e",
            "movement-mega-pack": "8596bd15cb62cfe7508b0d22232a509536e940737218c0db66c841c08b343b65",
            "trail-mega-pack": "67fbe8307a8a9bd3e76cd6400b381949ee65ca4cc2ec3c21b720c7e30392bca2",
            "guide-mega-pack": "c6dbe7b1b04d4d3119b19e486732231320111dc1f96b7ada21db0348045549e8",
            "handoff-mega-pack": "5bcc3036cbac79eedbfe25e4c459dd9925f1ada1d61525ba6f19e4ab01e4a13b",
        ]
        for (name, expected) in previous {
            let bytes = try Data(contentsOf: Self.directory.appending(path: name + ".mlspack"))
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            #expect(digest == expected)
        }
        let starter = try Codec.read(Self.directory.appending(path: "starter-pack.mlspack"))
        let data = try Codec.encode(starter)
        #expect(!String(decoding: data, as: UTF8.self).contains("sungFX"))
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["sungFX"] = Array(repeating: 0, count: Codec.maxItemsPerPack + 1)
        let invalid = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: KaraokePackError.tooManyItems) { try Codec.decode(invalid) }
    }

    @Test func sharingAndLimits() throws {
        let items = try Self.pack.get().sungFX
        var animation = KaraokeAnimation(packSungFX: [items[0]] + Array(items.prefix(6)))
        #expect(animation.packSungFX == Array(items.prefix(4)) && animation.effectCount == 4)
        let preset = KaraokeAnimationPreset(name: "Shared", animation: animation)
        let data = try KaraokeGATXCodec.encode(.init(preset))
        let restored = try KaraokeGATXCodec.decode(data)
        #expect(restored.changes.isEmpty && restored.presets.first?.animation == animation)
        let dirty = String(decoding: data, as: UTF8.self).replacing(items[0].primaryHex, with: "bad")
        let result = try KaraokeGATXCodec.decode(Data(dirty.utf8))
        #expect(result.changes.contains { $0.contains("packSungFX") })
        #expect(result.presets.first?.animation.packSungFX.first?.primaryHex == "#5EC8FF")
        let raw = Spec(id: "x", title: "{A}", help: String(repeating: "a", count: 450), intensity: 4, density: -3,
                       blurPx: 20, shapeCount: 42, primaryHex: "bad", secondaryHex: "#badbad", accentHex: "bad")
        let mixed = Data(#"{"packSungFX":[{},null,"future","#.utf8) + (try JSONEncoder().encode(raw)) + Data("]}".utf8)
        let decoded = try JSONDecoder().decode(KaraokeAnimation.self, from: mixed)
        let safe = try #require(decoded.packSungFX.first)
        #expect(decoded.packSungFX == [raw.clamped()] && safe.title == "A" && safe.help.count == 320)
        #expect(safe.shapeCount == 10 && safe.density == 0.5 && safe.intensity == 2 && safe.blurPx == 6)
        #expect(safe.secondaryHex == "#BADBAD" && safe.accentHex == "#FFFFFF")
        animation.clearSungFX()
        #expect(animation.isEmpty)
        animation.togglePackSungFX(safe)
        #expect(animation.audioReactive == nil && animation.reactiveTargets.contains(.particles))
        #expect(animation.scaled(by: 0.5, [.glow]) == animation)
        #expect(animation.scaled(by: 0.5, [.particles]).packSungFX.first?.intensity == 1)
        var cue = Song.karaoke(animation)
        let plain = Song.script(cue)
        cue.sound = .init(startMs: 0, loudness: Array(repeating: 0.1, count: 200), accents: [])
        #expect(Song.script(cue) == plain)
        animation.audioReactive = .init(targets: [.particles])
        var reactive = Song.karaoke(animation)
        reactive.sound = cue.sound
        #expect(Song.script(reactive) != plain)
    }

    @Test func variationAndSweeps() throws {
        let engine = KaraokeEffectVariationEngine(lineID: 42, userSeed: 0)
        for deck in Spec.ShapeDeck.allCases {
            let art = deck.art
            #expect(Set(art.map(\.path)).count >= 3)
            let cards = (0..<48).map { engine.variantIndex(key: deck.rawValue, count: art.count, syllable: $0) }
            #expect(zip(cards, cards.dropFirst()).allSatisfy { $0 != $1 })
        }
        let items = try Self.pack.get().sungFX
        for motion in Spec.TextMotion.allCases {
            let item = try #require(items.first { !$0.isLineWide && $0.textMotion == motion })
            let animation = KaraokeAnimation(packSungFX: [item])
            #expect(animation.splitsSyllables == (motion != .none))
            for cs in [12, 40, 90] {
                let texts = Milestone20nKitTests.line(animation, syllables: 5, cs: cs).filter { !$0.isShape }
                let sweeps = texts.flatMap { text in text.text.matches(of: /\\kf(\d+)/).map { (Int($0.output.1), text) } }
                #expect(sweeps.count >= 5 && sweeps.allSatisfy { $0.0 == cs && $0.1.end - $0.1.start >= cs }, "\(motion)")
            }
        }
    }

    @Test func shapesAndBudgets() throws {
        let items = try Self.pack.get().sungFX
        for style in Spec.SyllableStyle.allCases {
            var item = try #require(items.first { !$0.isLineWide && $0.syllableStyle == style })
            (item.blurPx, item.shapeCount, item.density) = (6, 10, 2)
            let animation = KaraokeAnimation(packSungFX: [item]).varied
            let cue = Song.karaoke(animation)
            let script = Song.script(cue, width: 3840, height: 2160)
            #expect(PlayerRules.problems(script, width: 3840, height: 2160).isEmpty, "\(style)")
            for layout in [KaraokeLayoutMode.classicFansub, .verticalRight] {
                let events = Sung.page(animation, layout, isFull: false)
                let shapes = events.filter(\.isShape), texts = events.filter { !$0.isShape }
                #expect(!shapes.isEmpty && !texts.isEmpty && events.flatMap(PlayerRules.problems).isEmpty)
                #expect(shapes.contains { $0.layer == KaraokeLayerOrder.particles } == item.drawsParticles, "\(style)")
                if item.drawsParticles { #expect(texts.allSatisfy { $0.layer > KaraokeLayerOrder.particles }) }
            }
        }
        let effects = items.filter { !$0.isLineWide }.prefix(4)
        let mixed = KaraokeAnimation(sungFX: [.init(.fistBarrage)], packSungFX: Array(effects))
        #expect(Song.events(Song.karaoke(mixed)).count(where: \.isShape) <= 7 * 12)
        var crowded = mixed
        for kind in Sung.syllable.prefix(18) { crowded[sung: kind] = .init(kind) }
        #expect(Song.events(Song.karaoke(crowded)).count(where: \.isShape) <= 7 * 12)
        var heavy = Milestone20bBudgetTests.heavy
        heavy.packSungFX = Array(effects.prefix(3)) + [items[0]]
        #expect(Milestone20bBudgetTests.line(heavy, syllables: 110).count <= KaraokeEventBudget.hardEventCeiling)
    }

    @Test func stageBoundsAndPartners() throws {
        let items = try Self.pack.get().sungFX
        for style in Spec.SceneStyle.allCases {
            var item = try #require(items.first { $0.isLineWide && $0.sceneStyle == style })
            item.foregroundEnabled = true
            let animation = KaraokeAnimation(packSungFX: [item]), staged = try #require(animation.staged)
            let script = Song.script(Song.karaoke(animation))
            #expect(PlayerRules.problems(script, width: 1920, height: 1080).isEmpty)
            let box = CGRect(x: 440, y: 330, width: 400, height: 60)
            for vertical in [true, false] {
                let stage = KaraokeSceneStage(staged, pieces: [], box: box, texts: [box, box.offsetBy(dx: 0, dy: -250)],
                                             canvas: .by(1280, 720), fontSize: 40, durationMs: 4000, isVertical: vertical)
                var pass = KaraokeScenePass(stage, detail: .full)
                item.drawPackScene(pass.begin(item), &pass)
                let accents = pass.shapes.filter(\.isAccent)
                #expect(!accents.isEmpty && accents.allSatisfy { shape in !stage.texts.contains { $0.intersects(shape.reach) } })
                let full = stage.events(limit: staged.eventBudget, top: 4)
                #expect(!full.below.isEmpty && full.below.allSatisfy { $0.layer == 0 })
                #expect(full.below.count + full.above.count <= 300 && full.above.allSatisfy { $0.layer == 4 })
                let thin = stage.events(limit: 6, top: 4)
                #expect(thin.below.count + thin.above.count <= 6)
            }
            item.foregroundEnabled = false
            let solo = KaraokeAnimation(packSungFX: [item])
            let first = Scenes.cue(1, 1000..<4000, solo)
            let pair = Scenes.events([first, Scenes.cue(2, 1000..<4000, solo, zone: .top, style: "Japanese")])
            #expect(pair.count(where: \.isShape) == Scenes.events([first]).count(where: \.isShape))
            #expect(pair.allSatisfy { $0.isShape ? $0.layer == 0 : $0.layer > 0 })
        }
        let scenes = items.filter(\.isLineWide)
        for same in [false, true] {
            let first = KaraokeAnimation(packSungFX: [scenes[0]])
            let next = KaraokeAnimation(packSungFX: [scenes[same ? 0 : 1]])
            let plans = KaraokeScenePlan.plans([.init(sungMs: 1000..<4000, shownMs: 1000..<4280, staged: first.staged),
                                                .init(sungMs: 4200..<7200, shownMs: 3920..<7200, staged: next.staged)])
            let edge: KaraokeScenePlan.Edge = same ? .seam(ms: 180) : .crossfade(ms: 360)
            #expect(plans[0].after == edge && plans[1].before == edge)
        }
    }
}

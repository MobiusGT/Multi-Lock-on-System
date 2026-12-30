import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22rKitTests {
    private typealias Codec = KaraokePackCodec
    typealias Spec = KaraokePackTransition
    private static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let file = directory.appending(path: "transition-mega-pack.mlspack")
    private static let pack = Result { try Codec.read(file, isBundled: true) }

    @Test("Sorted JSON and ASS preview fingerprints measured on 6195048")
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

    @Test func earlierPacksAndBounds() throws {
        let previous = [
            "starter-pack": "fcd56fa8b72e19998778339c39cb24358ab26acc94367a6d4bd1fa63943ad33e",
            "movement-mega-pack": "8596bd15cb62cfe7508b0d22232a509536e940737218c0db66c841c08b343b65",
            "trail-mega-pack": "67fbe8307a8a9bd3e76cd6400b381949ee65ca4cc2ec3c21b720c7e30392bca2",
            "guide-mega-pack": "c6dbe7b1b04d4d3119b19e486732231320111dc1f96b7ada21db0348045549e8",
            "handoff-mega-pack": "5bcc3036cbac79eedbfe25e4c459dd9925f1ada1d61525ba6f19e4ab01e4a13b",
            "sungfx-mega-pack": "4865cee201379122a7fc3f18781bed52f0777e2d56d031ceb952e871d5ae329b",
        ]
        for (name, expected) in previous {
            let bytes = try Data(contentsOf: Self.directory.appending(path: name + ".mlspack"))
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            #expect(digest == expected)
        }
        let starter = try Codec.read(Self.directory.appending(path: "starter-pack.mlspack"))
        let data = try Codec.encode(starter)
        #expect(!String(decoding: data, as: UTF8.self).contains("transitions"))
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["transitions"] = Array(repeating: 0, count: Codec.maxItemsPerPack + 1)
        let invalid = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: KaraokePackError.tooManyItems) { try Codec.decode(invalid) }
    }

    @Test func catalog() throws {
        let pack = try Self.pack.get(), items = pack.transitions
        let manifest = try Codec.readManifest(Self.file, isBundled: true)
        #expect(try Data(contentsOf: Self.file).count < 8_000_000)
        #expect(manifest == pack.manifest && manifest.slotCounts[.transition] == 1_416)
        #expect(manifest.id == "mls.bundled.transition-mega-pack" && manifest.version == "1.0.0")
        #expect(manifest.name == "Whole-Line Transitions Mega-Pack" && manifest.author == "Multi Lock-on System")
        #expect(pack.changes.isEmpty)
        let codes = (102...1519).filter { $0 != 266 && $0 != 517 }
        #expect(items.map(\.id) == codes.map { "pack.transition.t\($0)" })
        #expect(Set(items.map(\.id)).count == 1_416)
        #expect(Set(items.map(\.groupTitle)).count == 11 && Set(items.map(\.themeBucket)).count == 9)
        #expect(Set(items.map(\.archetype)) == Set(Spec.Archetype.allCases))
        #expect(Set(items.map(\.accent)) == Set(Spec.Accent.allCases))
        #expect(Set(items.map(\.unitScope)) == Set(Spec.UnitScope.allCases))
        #expect(Set(items.map(\.direction)) == Set(KaraokeKnockOffDirection.allCases))
        #expect(items.allSatisfy { !$0.help.isEmpty && $0 == $0.clamped() })
        let fields = Set(items.flatMap { [$0.title, $0.help, $0.groupTitle] + $0.keywords })
        #expect(fields.flatMap { OwnedWords.found(in: $0) }.isEmpty)
        #expect(try Codec.decode(Codec.encode(pack)).transitions == items)
        func item(_ number: Int) throws -> Spec {
            try #require(items.first { $0.id == "pack.transition.t\(number)" })
        }
        #expect(try item(465).help == "A moonlit cat and a shadow silhouette sweep past.")
        #expect(try item(538).help == "A sweet cafe bursts into flame.")
        let a = try item(351), b = try item(352)
        #expect(a.help != b.help && a.archetype != b.archetype && a.accent != b.accent)
        #expect(a.primaryHex != b.primaryHex && a.secondaryHex != b.secondaryHex && a.accentHex != b.accentHex)
        #expect(preview(a) != preview(b))
    }

    private func preview(_ pack: Spec) -> String {
        let config = KaraokeLineTransitionConfig(packEntryTransition: pack, packExitTransition: pack)
        let preset = KaraokeAnimationPreset(name: "Sample", animation: .init(choreography: .init(entrance: nil, transition: config)))
        return KaraokePreviewSample(preset).script
    }

    @Test func independentSidesAndSharing() throws {
        let items = try Self.pack.get().transitions
        let entry = items[0], exit = items[1]
        var line = KaraokeLineTransitionConfig(entry: .conveyorRibbon, exit: .crossWipeCurtain)
        line.packEntryTransition = entry
        #expect(line.entryTransition == nil && line.exitTransition == .crossWipeCurtain)
        line.packExitTransition = exit
        #expect(line.exitTransition == nil && line.hasEntryTransition && line.hasExitTransition && !line.isEmpty)
        var animation = KaraokeAnimation()
        animation.lineTransition = line
        #expect(animation.canVary)
        let preset = KaraokeAnimationPreset(name: "Shared", animation: animation)
        let data = try KaraokeGATXCodec.encode(.init(preset))
        let result = try KaraokeGATXCodec.decode(data)
        let copy = try #require(result.presets.first)
        #expect(result.changes.isEmpty && copy.animation == animation)
        #expect(KaraokePreviewSample(copy).script == KaraokePreviewSample(preset).script)
        let dirty = String(decoding: data, as: UTF8.self).replacing(entry.primaryHex, with: "bad").replacing(exit.secondaryHex, with: "bad")
        let adjusted = try KaraokeGATXCodec.decode(Data(dirty.utf8))
        #expect(adjusted.changes.contains { $0.contains("packEntryTransition.primaryHex") && $0.contains("packExitTransition.secondaryHex") })
        let safe = try #require(adjusted.presets.first?.animation.lineTransition)
        #expect(safe.packEntryTransition?.primaryHex == "#5EC8FF" && safe.packExitTransition?.secondaryHex == "#FFE39A")
        line.entryTransition = .pageFlipRevolving
        #expect(line.packEntryTransition == nil && line.packExitTransition == exit)
        line.exitTransition = .magneticVacuum
        #expect(line.packExitTransition == nil && line.entryTransition == .pageFlipRevolving)
        let legacy = String(decoding: try JSONEncoder().encode(line), as: UTF8.self)
        #expect(!legacy.contains("packEntryTransition") && !legacy.contains("packExitTransition"))
        let unknown = Data(#"{"packEntryTransition":{"archetype":"future"},"packExitTransition":false}"#.utf8)
        #expect(try JSONDecoder().decode(KaraokeLineTransitionConfig.self, from: unknown).isEmpty)
        let raw = Spec(id: "bad", title: "{A}", help: String(repeating: "A", count: 401), travelPx: 900,
                       arcLiftPx: -999, tiltDegrees: 450, scaleFactor: 0, blurPx: 80, flashIntensity: -1,
                       accentCount: 33, primaryHex: "#abc123", secondaryHex: "bad", accentHex: "{\\pos}")
        let clamped = raw.clamped()
        #expect(clamped.title == "A" && clamped.help.count == 320 && clamped.travelPx == 320)
        #expect(clamped.arcLiftPx == -120 && clamped.tiltDegrees == 180 && clamped.scaleFactor == 0.25)
        #expect(clamped.blurPx == 6 && clamped.flashIntensity == 0 && clamped.accentCount == 8)
        #expect(clamped.primaryHex == "#ABC123" && clamped.secondaryHex == "#FFE39A" && clamped.accentHex == "#FFFFFF")
    }

    @Test(arguments: Spec.Archetype.allCases, [KaraokeLayoutMode.classicFansub, .verticalRight])
    func playerRules(_ kind: Spec.Archetype, layout: KaraokeLayoutMode) throws {
        let items = try Self.pack.get().transitions
        let item = try #require(items.first { $0.archetype == kind && $0.accent != .none })
        for exit in [false, true] {
            var animation = KaraokeAnimation()
            animation.lineTransition = .init(packEntryTransition: exit ? nil : item, packExitTransition: exit ? item : nil)
            let script = Milestone20nKitTests.page(animation.varied, layout)
            #expect(script == Milestone20nKitTests.page(animation.varied, layout))
            let events = Milestone20nKitTests.events(script)
            let shapes = events.filter(\.isShape), text = events.filter { !$0.isShape }
            try #require(!shapes.isEmpty && !text.isEmpty)
            #expect(events.count <= KaraokeEventBudget.hardEventCeiling && events.allSatisfy { $0.end > $0.start })
            #expect(events.flatMap(PlayerRules.problems).isEmpty)
            #expect(shapes.allSatisfy { !$0.numbers("pos").isEmpty && $0.text.contains(#"\an5"#) })
            #expect(animation.drawsParticles() == item.drawsParticles)
            if item.drawsParticles { #expect(shapes.allSatisfy { $0.layer == KaraokeLayerOrder.particles }) }
            if item.drawsBehind || item.drawsParticles {
                #expect(shapes.allSatisfy { shape in text.allSatisfy { $0.layer > shape.layer } })
            }
        }
    }

    @Test func handoffPrecedenceAndPacing() {
        let entry = Spec(id: "enter", title: "Enter", accent: .sparkTrail, unitScope: .perCharacter)
        let exit = Spec(id: "leave", title: "Leave", accent: .sealRing, unitScope: .perWord, drawsBehind: true)
        let config = KaraokeLineTransitionConfig(handoff: .knockOff, packEntryTransition: entry, packExitTransition: exit)
        var animation = KaraokeAnimation()
        animation.lineTransition = config
        var animator = KaraokeLineAnimator(animation: animation, fill: .kf, durationCs: 180, box: .zero,
                                          canvas: CGSize(width: 1280, height: 720), fontSize: 48)
        #expect(animator.stages.map(\.spec.unit) == [.perCharacter, .perWord])
        #expect(animator.stages.allSatisfy { $0.spec.staggerMs > 0 })
        #expect(animator.drawsOverParticles)
        let handoff = KaraokeLineHandoff(config: config, gapMs: 100)
        animator.place.handoffBefore = handoff
        #expect(animator.stages.map(\.isHandoff) == [true, false] && !animator.drawsOverParticles)
        animator.place.handoffBefore = nil
        animator.place.handoffAfter = handoff
        #expect(animator.stages.map(\.isHandoff) == [false, true] && animator.drawsOverParticles)
    }

    @Test func separateInksAndMasks() {
        let entry = Spec(id: "in", title: "In", archetype: .irisReveal, secondaryHex: "#FF0000")
        let exit = Spec(id: "out", title: "Out", archetype: .bladeSlash, primaryHex: "#0000FF")
        var animation = KaraokeAnimation()
        animation.lineTransition = .init(packEntryTransition: entry, packExitTransition: exit)
        let events = Milestone20nKitTests.events(Milestone20nKitTests.page(animation))
        let masks = events.filter { $0.text.contains(#"\clip(m"#) }
        #expect(masks.count > 4 && masks.allSatisfy { PlayerRules.problems($0).isEmpty })
        #expect(events.first?.text.contains("&H0000FF&") == true)
        #expect(events.last?.text.contains("&HFF0000&") == true)
    }

    @Test func accentsAndBudget() throws {
        let items = try Self.pack.get().transitions
        for accent in Spec.Accent.allCases {
            var spec = try #require(items.first { $0.accent == accent })
            spec.blurPx = 6
            var animation = KaraokeAnimation()
            animation.lineTransition = .init(packEntryTransition: spec, packExitTransition: spec)
            let script = Song.script(Song.karaoke(animation), width: 3840, height: 2160)
            #expect(PlayerRules.problems(script, width: 3840, height: 2160).isEmpty)
            let shapes = Milestone20nKitTests.events(script).filter(\.isShape)
            #expect(shapes.count == 2 * spec.accentCount, "\(accent)")
            #expect(shapes.contains { $0.layer == KaraokeLayerOrder.particles } == spec.drawsParticles)
        }
        let pieces = try #require(items.first { $0.unitScope == .perCharacter })
        var heavy = Milestone20bBudgetTests.heavy
        heavy.lineTransition = .init(packEntryTransition: pieces, packExitTransition: pieces)
        #expect(Milestone20bBudgetTests.line(heavy, syllables: 110).count <= KaraokeEventBudget.hardEventCeiling)
    }
}

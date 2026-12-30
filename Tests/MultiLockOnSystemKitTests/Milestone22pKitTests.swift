import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22pKitTests {
    private typealias Codec = KaraokePackCodec
    private typealias Spec = KaraokePackHandoff
    private static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let file = directory.appending(path: "handoff-mega-pack.mlspack")
    private static let pack = Result { try Codec.read(file, isBundled: true) }

    @Test("Sorted JSON and ASS preview fingerprints measured on 916626c")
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

    private func preset(_ spec: Spec) -> KaraokeAnimationPreset {
        .init(name: spec.title, animation: .init(choreography: .init(entrance: nil, transition: .init(packHandoff: spec))))
    }

    @Test func catalog() throws {
        let pack = try Self.pack.get(), items = pack.handoffs
        let manifest = try Codec.readManifest(Self.file, isBundled: true)
        #expect(try Data(contentsOf: Self.file).count < 8_000_000)
        #expect(manifest == pack.manifest && manifest.slotCounts[.handoff] == 1_367)
        #expect(manifest.id == "mls.bundled.handoff-mega-pack" && manifest.version == "1.0.0")
        #expect(manifest.name == "Two-Line Handoff Mega-Pack" && manifest.author == "Multi Lock-on System")
        #expect(pack.changes.isEmpty)
        let expected = (23...1_390).filter { $0 != 1_374 }.map { "pack.handoff.h\($0)" }
        #expect(items.map(\.id) == expected && Set(items.map(\.id)).count == 1_367)
        #expect(Set(items.map(\.archetype)) == Set(Spec.Archetype.allCases))
        #expect(Set(items.map(\.accent)) == Set(Spec.Accent.allCases))
        #expect(Set(items.map(\.unitScope)) == Set(Spec.UnitScope.allCases))
        #expect(Set(items.map(\.groupTitle)).count == 11 && Set(items.map(\.themeBucket)).count == 9)
        var fields = Set<String>()
        for spec in items {
            #expect(spec.clamped() == spec && !spec.help.isEmpty, "\(spec.id)")
            fields.formUnion([spec.title, spec.help, spec.groupTitle] + spec.keywords)
        }
        #expect(fields.flatMap { OwnedWords.found(in: $0) }.isEmpty)
        #expect(try Codec.decode(Codec.encode(pack)).handoffs == items)
        let a = try #require(items.first { $0.id == "pack.handoff.h356" })
        let b = try #require(items.first { $0.id == "pack.handoff.h742" })
        #expect(a.help != b.help && a.archetype != b.archetype && a.accent != b.accent && a.primaryColorHex != b.primaryColorHex)
        #expect(KaraokePreviewSample(preset(a)).script != KaraokePreviewSample(preset(b)).script)
    }

    @Test func boundsAndBackwardCompatibility() throws {
        let starter = try Codec.read(Self.directory.appending(path: "starter-pack.mlspack"))
        let data = try Codec.encode(starter)
        #expect(!String(decoding: data, as: UTF8.self).contains("handoff"))
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["handoffs"] = Array(repeating: 0, count: Codec.maxItemsPerPack + 1)
        let invalid = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: KaraokePackError.tooManyItems) { try Codec.decode(invalid) }
        let future = try JSONDecoder().decode(KaraokeLineTransitionConfig.self, from: Data(#"{"packHandoff":{"archetype":"future"}}"#.utf8))
        #expect(future.isEmpty)
        let raw = Spec(id: "bad", title: "{A}", help: String(repeating: "a", count: 400), motionDistancePx: .nan,
                       arcLiftPx: -900, spinDegrees: 450, scalePulse: 5, blurPx: 99, flashIntensity: -8, accentCount: 99,
                       primaryColorHex: "#ffCCaa", secondaryColorHex: "bad", accentColorHex: "{\\pos}")
        let safe = raw.clamped()
        #expect(safe == safe.clamped() && safe.help.count == 320 && safe.title == "A")
        #expect(safe.arcLiftPx == -120 && safe.spinDegrees == 180 && safe.scalePulse == 1.3)
        #expect(safe.blurPx == 6 && safe.flashIntensity == 0 && safe.accentCount == 8)
        #expect(safe.primaryColorHex == "#FFCCAA" && safe.accentColorHex == "#FFFFFF")
    }

    @Test func sharingAndPreview() throws {
        let item = try #require(Self.pack.get().handoffs.first { $0.usesSharedLetters && $0.drawsParticles })
        let original = preset(item), preview = KaraokePreviewSample(original).script
        #expect(preview.contains(#"\move("#))
        let shapes = preview.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init).filter(\.isShape)
        #expect(shapes.contains { $0.start < 19 } && shapes.contains { $0.end > 119 })
        let data = try KaraokeGATXCodec.encode(.init(original))
        let result = try KaraokeGATXCodec.decode(data)
        #expect(result.changes.isEmpty && result.presets.first?.animation.lineTransition?.packHandoff == item)
        let restored = try #require(result.presets.first)
        #expect(KaraokePreviewSample(restored).script == preview)
        let dirty = String(decoding: data, as: UTF8.self).replacing(item.primaryColorHex, with: "bogus")
        let adjusted = try KaraokeGATXCodec.decode(Data(dirty.utf8))
        #expect(adjusted.changes.contains { $0.contains("packHandoff.primaryColorHex") })
        #expect(adjusted.presets.first?.animation.lineTransition?.packHandoff?.primaryColorHex == "#5EC8FF")
    }

    @Test func sceneAndPartners() throws {
        let item = try #require(Self.pack.get().handoffs.first { $0.usesSharedLetters })
        let choreography = try #require(preset(item).animation.choreography)
        let a = KaraokeLinePlace.Span(startMs: 1_000, endMs: 2_800, text: "AB", choreography: choreography)
        var b = KaraokeLinePlace.Span(startMs: 3_000, endMs: 4_800, text: "BA", choreography: choreography)
        #expect(KaraokeLinePlace.places(of: [a, b])[0].handoffAfter?.partnerText == "BA")
        b.hasLanes = true
        #expect(KaraokeLinePlace.places(of: [a, b])[0].handoffAfter == nil)
        b.hasLanes = false
        b.startMs = 3_260
        #expect(KaraokeLinePlace.places(of: [a, b])[0].handoffAfter == nil)
        b.startMs = 3_000
        b.transition = nil
        #expect(KaraokeLinePlace.places(of: [a, b])[0].handoffAfter == nil)

        func cue(_ index: Int, _ kind: KaraokeLineSceneKind) -> ExportableSubtitleCue {
            let animation = KaraokeAnimation(choreography: choreography, scene: .init(kind))
            let karaoke = Song.karaoke(animation, lead: 0), start = index * 2_000 + 1_000
            return .init(index: index, startMs: start, endMs: start + 1_900, text: karaoke.text, karaoke: karaoke)
        }
        for same in [true, false] {
            let cues = [cue(0, .citySkylineDusk), cue(1, same ? .citySkylineDusk : .starlitNightSky)]
            let stage = try #require(KaraokeCueStaging(cues, length: { _ in 150 }, time: { ($0.startMs, $0.endMs) }))
            let first = try #require(stage.entries[0]?.place), next = try #require(stage.entries[1]?.place)
            #expect(first.handoffAfter?.partnerLength == 150 && next.handoffBefore?.partnerText == cues[0].text)
            let edge: KaraokeScenePlan.Edge = same ? .seam(ms: 180) : .crossfade(ms: 360)
            #expect(first.scene.after == edge && next.scene.before == edge)
        }
    }

    @Test func preExportQC() throws {
        let animation = preset(try #require(Self.pack.get().handoffs.first)).animation
        func issues(_ overlap: Int, both: Bool) -> Int {
            let starts = [1_000, 3_000 - overlap]
            let cues = starts.enumerated().map { i, start in
                PreExportQCCueInput(index: i, startMs: start, endMs: start + 2_000, text: "AB",
                                     karaoke: Song.karaoke(i == 0 || both ? animation : .none, lead: 0))
            }
            let lines = starts.map { start in
                ImportedKaraokeLine(event: .init(startMs: start, endMs: start + 2_000, style: "OP", actor: "", text: "{\\kf200}AB"))
            }
            var block = ImportedKaraokeBlock(name: "Test", section: .op, scriptInfo: [], styles: [], lines: lines)
            block.choreography = animation.choreography
            if !both { block.lineChoreographyOverrides[lines[1].id] = .init(entrance: nil) }
            return PreExportQCEngine.analyze(.init(cues: cues, importedKaraokeBlocks: [block])).issues(in: .karaokeOverlap).count
        }
        #expect(issues(200, both: true) == 0)
        #expect(issues(200, both: false) == 2)
        #expect(issues(500, both: true) == 2)
    }

    @Test(arguments: KaraokePackHandoff.Archetype.allCases, [false, true])
    func exportRules(_ kind: KaraokePackHandoff.Archetype, vertical: Bool) throws {
        let items = try Self.pack.get().handoffs
        let spec = try #require(items.first { $0.archetype == kind && $0.accent != .none && !$0.usesSharedLetters })
        var config = KaraokeRenderConfig()
        config.layout = vertical ? .verticalRight : .classicFansub
        config.showRomaji = false
        config.glowColorHex = "#FFEFA7"
        config.glowSize = 4
        config.animation = preset(spec).animation.varied
        func line(_ index: Int, _ text: String) -> KaraokeLine {
            let start = 1_000 + index * 2_000
            return .init(index: index, startMs: start, endMs: start + 1_800, text: text, romaji: "",
                         syllables: text.map { .init(text: String($0), romaji: "", durationCs: 45) })
        }
        let document = KaraokeDocument(lines: [line(0, "あおいう"), line(1, "うあいお")])
        let script = KaraokeEngine.script(document, config: config)
        #expect(script == KaraokeEngine.script(document, config: config))
        #expect(PlayerRules.problems(script, width: config.videoWidth, height: config.videoHeight).isEmpty)
        let rows = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(rows.allSatisfy { $0.contains(#/^Dialogue: \d+,\d+:\d\d:\d\d\.\d\d,\d+:\d\d:\d\d\.\d\d,/#) })
        let events = rows.map(ScriptEvent.init)
        let shapes = events.filter(\.isShape), text = events.filter { !$0.isShape }
        #expect(!shapes.isEmpty && events.allSatisfy { $0.end > $0.start })
        #expect(shapes.allSatisfy { !$0.numbers("pos").isEmpty })
        #expect(text.contains { $0.style.contains("Glow") })
        if spec.drawsParticles {
            #expect(shapes.allSatisfy { $0.layer == KaraokeLayerOrder.particles })
            #expect(text.allSatisfy { $0.layer > KaraokeLayerOrder.particles })
        }
    }

    @Test func playerRulesAndLayers() throws {
        let items = try Self.pack.get().handoffs
        for accent in Spec.Accent.allCases {
            let spec = try #require(items.first { $0.accent == accent })
            let animation = preset(spec).animation.varied
            let karaoke = Song.karaoke(animation, lead: 0)
            let cues = [1_000, 3_100].enumerated().map { index, start in
                ExportableSubtitleCue(index: index, startMs: start, endMs: start + 2_000, text: karaoke.text, karaoke: karaoke)
            }
            let options = SubtitleExportOptions(videoWidth: 3_840, videoHeight: 2_160)
            let script = ASSExporter.render(cues, options: options)
            #expect(script == ASSExporter.render(cues, options: options))
            #expect(PlayerRules.problems(script, width: 3_840, height: 2_160).isEmpty, "\(spec.id)")
            let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
            let shapes = events.filter(\.isShape), text = events.filter { !$0.isShape }
            #expect(!text.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
            #expect(shapes.isEmpty == (accent == .none))
            #expect(shapes.allSatisfy { $0.text.contains(#"\an5\pos("#) && $0.end > $0.start })
            let loose = [Spec.Accent.sparkBurst, .dropletSplash, .prismShard, .petalScatter, .smokePuff].contains(accent)
            #expect(spec.drawsParticles == loose)
            if loose {
                #expect(shapes.allSatisfy { $0.layer == KaraokeLayerOrder.particles })
                #expect(text.allSatisfy { $0.layer > KaraokeLayerOrder.particles })
            }
        }
    }
}

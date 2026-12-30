import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22oKitTests {
    private typealias Codec = KaraokePackCodec
    private static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let file = directory.appending(path: "guide-mega-pack.mlspack")
    private static let pack = Result { try Codec.read(file, isBundled: true) }
    private static let id = "mls.mega.guides"

    @Test func catalogAndGeometry() throws {
        let document = try Self.pack.get(), guides = document.guides
        #expect(try Data(contentsOf: Self.file).count < 8_000_000)
        #expect(document.changes.isEmpty)
        #expect(document.manifest == KaraokePackManifest(id: Self.id, name: "Bounce Guide Mega-Pack", version: "1.0",
            author: "Multi Lock-on System", notes: "1,441 original CC0 multi-layer vector bounce guides (G187–G1631).",
            slotCounts: [.movement: 0, .trail: 0, .recipe: 0, .guide: 1_441], isBundled: true))
        let expected = (187...1_631).filter { ![819, 1_134, 1_176, 1_404].contains($0) }.map { "g\($0)" }
        #expect(guides.count == 1_441 && guides.map(\.id) == expected)
        #expect(Set(guides.map { $0.icon.layers.map(\.drawing) }).count == 1_441)
        // Pin the public labels and order without depending on the private catalog in CI.
        let labels = guides.map { "\($0.id)|\($0.title)|\($0.groupTitle)\n" }.joined()
        let digest = SHA256.hash(data: Data(labels.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == "fa4a4d63e02e9fec59ca2837d79d7db5c4c1636a8c3953567443a873ed3b30ce")
        #expect(Set(guides.map(\.groupTitle)).count == 11 && Set(guides.map(\.themeBucket)).count == 9)
        var fields = Set<String>()
        for guide in guides {
            let icon = guide.icon, id = guide.id
            #expect(guide.title == icon.name && guide.searchAliases.contains(id), "\(id)")
            #expect(!guide.help.isEmpty && guide.help.count <= 320, "\(id)")
            #expect((3...12).contains(icon.layers.count) && icon.vertexCount <= 400, "\(id)")
            #expect(icon.parts.count == icon.layers.count, "\(id)")
            let bounds = icon.layers.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
            #expect((180...200).contains(max(bounds.width, bounds.height)), "\(id) \(bounds)")
            #expect(abs(bounds.midX) <= 1.5 && abs(bounds.midY) <= 1.5, "\(id) \(bounds)")
            let hitbox = try #require(KaraokeOpticalHitbox(icon))
            #expect(hitbox.bounds == bounds && hitbox.bottomInkExtentY() == bounds.maxY, "\(id)")
            let leftReach = hitbox.extent(toward: CGVector(dx: -1, dy: 0), at: 0, scale: CGSize(width: 1, height: 1))
            #expect(leftReach + bounds.minX == 0, "\(id) left contact")
            fields.formUnion([guide.title, guide.help, guide.groupTitle] + guide.keywords)
            for layer in icon.layers {
                let label = try #require(layer.partLabel)
                #expect(!label.isEmpty && label == Codec.clean(label, 40), "\(id) \(label)")
                #expect(layer.colorHex.wholeMatch(of: /#[0-9A-F]{6}/) != nil && (0.2...1).contains(layer.opacity), "\(id)")
                #expect(layer.drawing.split(separator: " ").allSatisfy {
                    ["m", "l", "b"].contains($0) || Int($0).map { (-100...100).contains($0) } == true
                }, "\(id)")
                fields.insert(label)
            }
        }
        for field in fields { #expect(OwnedWords.found(in: field).isEmpty, "\(field)") }
    }

    @Test func importRecoveryAndLegacyEncoding() throws {
        for name in ["starter-pack", "movement-mega-pack", "trail-mega-pack"] {
            let document = try Codec.read(Self.directory.appending(path: name + ".mlspack"))
            #expect(document.guides.isEmpty && document.changes.isEmpty)
            let text = String(decoding: try Codec.encode(document), as: UTF8.self)
            #expect(!text.contains(#""guides":"#) && !text.contains(#""guide":0"#))
        }
        let guide = try #require(Self.pack.get().guides.first)
        let source = KaraokePackDocument(manifest: .init(id: "demo", name: "Demo"), guides: [guide])
        let data = try Codec.encode(source)
        #expect(try Codec.decode(data) == source)
        var raw = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var item = try #require((raw["guides"] as? [[String: Any]])?.first)
        item["title"] = " {Gl\\ow} "
        item["help"] = String(repeating: "a", count: 350)
        let drawing = "m 0 0 l 100 0 0 100"
        let layer = ["drawing": drawing, "colorHex": "invalid", "partLabel": "{Test}\\part"]
        item["icon"] = ["name": "Other", "layers": Array(repeating: layer, count: 15)]
        var broken = item
        broken["icon"] = ["layers": [["drawing": "m 0 0"]]]
        raw["guides"] = [broken, item]
        let fixed = try Codec.decode(JSONSerialization.data(withJSONObject: raw))
        #expect(fixed.guides.count == 1 && fixed.changes.contains("Skipped unreadable guide 1."))
        let kept = try #require(fixed.guides.first)
        #expect(kept.title == "Glow" && kept.icon.name == kept.title && kept.help.count == 320)
        #expect(kept.icon.layers.count == 12 && kept.icon.layers.allSatisfy { $0.partLabel == "Testpart" && $0.colorHex == "#FFFFFF" })
        raw["guides"] = Array(repeating: 0, count: Codec.maxItemsPerPack)
        raw["recipes"] = [0]
        let oversized = try JSONSerialization.data(withJSONObject: raw)
        #expect(throws: KaraokePackError.tooManyItems) { try Codec.decode(oversized) }
        #expect(throws: KaraokePackError.tooLarge) { try Codec.decode(Data(count: Codec.maxBytes + 1)) }
    }

    @Test func lazyDiscoveryAndSearch() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = KaraokePackStore(layout: .init(baseURL: root), bundledDirectory: Self.directory)
        let clock = ContinuousClock(), start = clock.now
        let manifests = try await store.discover()
        let scan = start.duration(to: clock.now)
        #expect(Set(manifests.filter(\.isBundled).map(\.id)) == [Self.id, "mls.mega.movements", "mls.mega.trails", "mls.starter", "mls.bundled.handoff-mega-pack", "mls.bundled.sungfx-mega-pack", "mls.bundled.transition-mega-pack"])
        #expect(await store.loadedPackCount == 0)
        let decodeStart = clock.now
        let document = try await store.document(for: Self.id)
        let decode = decodeStart.duration(to: clock.now)
        #expect(document.guides.count == 1_441)
        let indexStart = clock.now
        let first = try await store.search("g187", in: .guide)
        let initial = indexStart.duration(to: clock.now)
        #expect(first.first?.item.title == "Wire-Held Halo")
        let aliasStart = clock.now
        let warmHits = try await store.search("haibane", in: .guide)
        let warm = aliasStart.duration(to: clock.now)
        print("22o discovery \(scan), guide decode \(decode), first indexed query after decode \(initial), warm alias \(warm)")
        let other = try await store.search("soul eater", in: .guide)
        for (hits, alias, id) in [(warmHits, "haibane", "g187"), (other, "soul eater", "g188")] {
            let hit = try #require(hits.first { $0.id.hasSuffix(":guide:" + id) })
            guard case .guide(let guide) = hit.item.value else { Issue.record("Wrong slot"); return }
            #expect(guide.searchAliases.contains(alias))
            let labels = [guide.title, guide.help, guide.groupTitle, hit.item.subtitle, hit.matchedTag ?? ""]
            #expect(!labels.joined().localizedCaseInsensitiveContains(alias))
            #expect(!script(guide.icon, vertical: false).localizedCaseInsensitiveContains(alias))
        }
        #expect(await store.loadedPackCount == 1)
        try await store.setEnabled(false, for: Self.id)
        #expect(await store.loadedPackCount == 0)
        #expect(try await store.search("g187", in: .guide).isEmpty)
    }

    private func script(_ icon: CompositeVectorIcon, vertical: Bool) -> String {
        var config = KaraokeRenderConfig()
        config.videoWidth = 1_280
        config.videoHeight = 720
        config.showRomaji = false
        config.layout = vertical ? .verticalRight : .classicFansub
        config.animation.setGuideEnabled(true)
        config.animation.setGuideIcon(icon)
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 3_000, text: "あい", romaji: "",
            syllables: ["あ", "い"].map { KaraokeSyllable(text: $0, romaji: "", durationCs: 90) }, leadCs: 20)
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    private static let pairs = [("g199", "g239"), ("g274", "g914"), ("g516", "g675")]

    @Test(arguments: Self.pairs, [false, true])
    func distinctPairs(pair: (String, String), vertical: Bool) throws {
        let guides = try Self.pack.get().guides
        let a = try #require(guides.first { $0.id == pair.0 }?.icon)
        let b = try #require(guides.first { $0.id == pair.1 }?.icon)
        #expect(a.layers.map(\.drawing) != b.layers.map(\.drawing) && a.colors != b.colors)
        #expect(script(a, vertical: vertical) != script(b, vertical: vertical))
    }

    @Test func recoloringSharingAndPlayers() throws {
        var seen = Set<String>()
        for guide in try Self.pack.get().guides {
            let family = try #require(guide.keywords.last)
            guard seen.insert(family).inserted else { continue }
            var animation = KaraokeAnimation()
            animation.setGuideEnabled(true)
            animation.setGuideIcon(guide.icon)
            let part = try #require(guide.icon.parts.first)
            animation.setGuideColor("#14A8F0", ofPart: part.label)
            #expect(animation.guideMotion?.guidePartColorOverrides.count == 1)
            let painted = try #require(animation.paintedGuide)
            #expect(painted.parts.first?.colorHex == "#14A8F0" && painted.layers.dropFirst() == guide.icon.layers.dropFirst())
            let preset = KaraokeAnimationPreset(name: guide.title, fill: .kf, animation: animation)
            let shared = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset)))
            #expect(shared.changes.isEmpty && shared.presets == [preset], "\(guide.id)")
            for vertical in [false, true] {
                let ass = script(painted, vertical: vertical)
                #expect(ass.contains(#"\1c&HF0A814&"#) && ass.contains(#"\p1}"#), "\(guide.id)")
                #expect(PlayerRules.problems(ass, width: 1_280, height: 720).isEmpty, "\(guide.id)")
                #expect(ass.count(of: "Dialogue:") <= KaraokeEventBudget.hardEventCeiling)
            }
        }
        #expect(seen.count >= 16)
    }

    @Test func parity() throws { try Milestone22kKitTests().parity() }
}

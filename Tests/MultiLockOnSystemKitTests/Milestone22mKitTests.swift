import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22mKitTests {
    typealias Movement = KaraokePackMovement
    private static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let file = directory.appending(path: "movement-mega-pack.mlspack")
    private static let pack = Result { try KaraokePackCodec.read(file, isBundled: true) }
    private static let id = "mls.mega.movements"

    @Test func catalog() throws {
        let document = try Self.pack.get()
        #expect(try Data(contentsOf: Self.file).count < 8_000_000)
        #expect(document.changes == [])
        #expect(document.manifest == KaraokePackManifest(
            id: Self.id, name: "Movement Mega-Pack", version: "1.0", author: "Multi Lock-on System",
            notes: "1,376 original CC0 guide movements (M33–M1412).",
            slotCounts: [.movement: 1_376, .trail: 0, .recipe: 0], isBundled: true))
        let moves = document.movements
        let expected = (33...1_412).filter { ![248, 866, 903, 1_137].contains($0) }.map { "m\($0)" }
        #expect(moves.count == 1_376)
        #expect(moves.map(\.id) == expected)
        // Independent snapshot of the local catalog, so CI needs no gitignored input.
        let labels = moves.map { "\($0.id)|\($0.title)|\($0.groupTitle)\n" }.joined()
        let digest = SHA256.hash(data: Data(labels.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == "ec2f8e97fc67ff1bb6f79960fe705a4a90147d3221e52bca05cb5ec53418df2f")
        #expect(Set(moves.map(\.groupTitle)).count == 11)
        #expect(Set(moves.map(\.themeBucket)) == [.action, .mecha, .magic, .festival, .nature, .food, .animals, .music, .gaming])
        #expect(Movement.CurveProfile.allCases.count == 20 && Movement.CompanionMode.allCases.count == 5)
        #expect(Movement.PropAccent.allCases.count == 9)
        #expect(Set(moves.map(\.curveProfile)) == Set(Movement.CurveProfile.allCases))
        #expect(Set(moves.map(\.companionMode)) == Set(Movement.CompanionMode.allCases))
        #expect(Set(moves.map(\.propAccent)) == Set(Movement.PropAccent.allCases))
        let themes = ["Comedy & Slice of Life": "Food & Cozy", "Horror & Supernatural": "Magical & Fantasy"]
        for move in moves {
            #expect(move.themeBucket.rawValue == themes[move.groupTitle, default: move.groupTitle], "\(move.id)")
            let genres = move.groupTitle.lowercased().components(separatedBy: " & ")
            #expect(Set(genres).isSubset(of: move.keywords), "\(move.id)")
            #expect(move.searchAliases.contains(move.id) && move.searchAliases.count > 1, "\(move.id)")
            #expect(!move.help.isEmpty && !move.help.contains("Differentiate from"), "\(move.id)")
            if ["m427", "m940"].contains(move.id) { #expect(move.help.contains("single strike")) }
        }
        let fields = Set(moves.flatMap { [$0.title, $0.help, $0.groupTitle] + $0.keywords })
        for field in fields {
            #expect(OwnedWords.found(in: field).isEmpty, "\(field)")
        }
    }

    @Test("Alias phrases keep title bonuses, plural matching and stable ties")
    func aliasRanking() {
        let entries = ["Figure Eight Weave", "Figure Eight Weaves", "Weave", "Figure Eight", "Figure New Eight Weave"]
            .map { title in
                KaraokeSearchEntry(id: title, title: title, groupTitle: "", themeBucket: .packs,
                    keywords: title == "Weave" ? ["figure eight", "weave", "figure eight weaves"] : [], value: title)
            }
        let hits = KaraokeSearchEngine.search(query: "m18", in: entries)
        #expect(hits.map(\.id) == ["Figure Eight Weave", "Figure Eight Weaves", "Weave"])
        #expect(hits.map(\.score) == [136, 128, 128])
    }

    @Test func lazyDiscoveryAndSearch() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = KaraokePackStore(layout: .init(baseURL: root), bundledDirectory: Self.directory)
        let clock = ContinuousClock()
        let start = clock.now
        let manifests = try await store.discover()
        let scan = start.duration(to: clock.now)
        #expect(Set(manifests.filter(\.isBundled).map(\.id)).isSuperset(of: [Self.id, "mls.starter"]))
        #expect(await store.loadedPackCount == 0)
        let decodeStart = clock.now
        let pack = try await store.document(for: Self.id)
        let decode = decodeStart.duration(to: clock.now)
        #expect(pack.movements.count == 1_376)
        #expect(await store.loadedPackCount == 1)
        let unfiltered = try await store.search("", in: .movement)
        #expect(unfiltered.allSatisfy { $0.matchedTag == nil && $0.score == 0 })
        let indexStart = clock.now
        let first = try await store.search("m33", in: .movement)
        let initial = indexStart.duration(to: clock.now)
        #expect(first.first?.item.title == "Head-Tilt Landing")
        let indexed = try await store.search("", in: .movement)
        #expect(indexed.map(\.id) == unfiltered.map(\.id))
        print("22m discovery \(scan), movement decode \(decode), first indexed query after decode \(initial)")
        for (query, code) in [("m1412", "m1412"), ("monogatari", "m33"), ("monogatri", "m33"), ("highbeast", "m192")] {
            let before = clock.now
            let results = try await store.search(query, in: .movement)
            print("22m search \(query) \(before.duration(to: clock.now))")
            let hit = try #require(results.first { $0.item.id.hasSuffix(":movement:\(code)") })
            guard case .movement(let move) = hit.item.value else { Issue.record("Wrong slot"); return }
            let visible = [move.title, move.help, move.groupTitle, hit.item.subtitle, hit.matchedTag ?? ""].joined(separator: " ")
            #expect(OwnedWords.found(in: visible).isEmpty)
            #expect(!visible.localizedCaseInsensitiveContains("monogatari"))
            #expect(!visible.localizedCaseInsensitiveContains("highbeast"))
        }
    }

    @Test("The 619 curated JSON/ASS pairs still match the pre-pack SHA-256 baseline")
    func parity() throws {
        try Milestone22kKitTests().parity()
    }

    private func script(_ move: Movement, vertical: Bool) -> String {
        var animation = KaraokeAnimation()
        animation.setGuidePackMovement(move)
        let words = ["あ", "い", "う", "え", "お"]
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 4_000, text: words.joined(), romaji: "",
            syllables: words.map { KaraokeSyllable(text: $0, romaji: "", durationCs: 50) }, leadCs: 20)
        var config = KaraokeRenderConfig()
        config.layout = vertical ? .verticalRight : .classicFansub
        config.videoWidth = 1_280
        config.videoHeight = 720
        config.showTranslation = false
        config.showRomaji = false
        config.showRuby = false
        config.glowColorHex = "#FF00FF"
        config.glowSize = 5
        config.animation = animation
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    @Test(arguments: [("m339", "m340"), ("m819", "m820")], [false, true])
    func distinctPaths(pair: (String, String), vertical: Bool) throws {
        let moves = try Self.pack.get().movements
        let a = try #require(moves.first { $0.id == pair.0 })
        let b = try #require(moves.first { $0.id == pair.1 })
        #expect(a.curveProfile != b.curveProfile)
        #expect(a.keyframes != nil && b.keyframes != nil && a.keyframes != b.keyframes)
        #expect(script(a, vertical: vertical) != script(b, vertical: vertical))
    }

    @Test(arguments: [false, true])
    func playerRules(vertical: Bool) throws {
        let moves = try Self.pack.get().movements
        var ids: Set<String> = ["m33", "m34", "m35", "m36", "m37", "m339", "m340", "m819", "m820", "m1412"]
        func cover<T: Hashable>(_ key: KeyPath<Movement, T>) {
            var seen = Set<T>()
            for move in moves where seen.insert(move[keyPath: key]).inserted { ids.insert(move.id) }
        }
        cover(\.curveProfile)
        cover(\.companionMode)
        cover(\.propAccent)
        cover(\.groupTitle)
        for move in moves where ids.contains(move.id) || move.keyframes != nil {
            let ass = script(move, vertical: vertical)
            #expect(ass == script(move, vertical: vertical), "\(move.id) unstable guide or particle dice")
            var publicOnly = move
            publicOnly.searchAliases = []
            #expect(ass == script(publicOnly, vertical: vertical), "\(move.id) leaked search metadata")
            #expect(PlayerRules.problems(ass, width: 1_280, height: 720) == [], "\(move.id)")
            let lines = ass.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
            try #require(lines.allSatisfy { $0.contains(#/^Dialogue: \d+,\d+:\d\d:\d\d\.\d\d,\d+:\d\d:\d\d\.\d\d,/#) }, "\(move.id)")
            let events = lines.map(ScriptEvent.init)
            #expect(events.count <= KaraokeEventBudget.hardEventCeiling)
            #expect(events.allSatisfy { Song.problems($0, end: 400).isEmpty }, "\(move.id)")
            #expect(events.contains { $0.isShape })
            if [.landingSparks, .dustPuff].contains(move.propAccent) {
                let particles = events.filter { $0.layer == KaraokeLayerOrder.particles }
                #expect(!particles.isEmpty && particles.allSatisfy(\.isShape), "\(move.id)")
                #expect(events.filter { !$0.isShape }.allSatisfy { $0.layer > KaraokeLayerOrder.particles })
            }
        }
    }
}

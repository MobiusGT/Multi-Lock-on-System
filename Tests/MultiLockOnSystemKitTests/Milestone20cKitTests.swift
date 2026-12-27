import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20c Karaoke search")
struct Milestone20cKitTests {
    @Test("All 459 scripts match the unmodified 493ae4d exporter and preset set")
    func presetBytes() {
        var digest = SHA256()
        for preset in KaraokeAnimationPreset.curated.prefix(459) {
            let script = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            digest.update(data: Data(script.utf8))
        }
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(Data(digest.finalize()).base64EncodedString() == "fk5aAZQ+Cdhzpc38cBQlXGyoVDWa04jhj6vJb9YDAv0=")
    }

    typealias Catalog = KaraokeSearchCatalog
    static let icons = KaraokeSearchIndex(Catalog.icons)
    static let effects = KaraokeSearchIndex(Catalog.effects)
    static let presets = KaraokeSearchIndex(Catalog.presets)

    @Test("Every public category, effect, guide and preset has search metadata")
    func coverage() {
        #expect(KaraokeSearchTheme.allCases.count == 11)
        #expect(Set(KaraokeSearchTheme.allCases.flatMap(\.categories)) == Set(KaraokePresetCategory.allCases))
        #expect(KaraokeSearchTheme.packs.categories == KaraokePresetCategory.themedPacks)
        for option in KaraokeSignatureOption.allCases { #expect(OwnedWords.found(in: option.title).isEmpty) }
        #expect(Catalog.presets.count == 619)
        #expect(Catalog.icons.count == 332)
        #expect(Set(Catalog.icons.map(\.title)) == KaraokeIconStore.namesOfTheApp)
        let ids = Catalog.effects.map(\.id)
        #expect(Set(ids).count == ids.count)
        for (prefix, count) in [("track", 95), ("impact", 25), ("element", 32), ("signature", 45), ("food", 13), ("pack", 16), ("scene", 12),
                                ("transition", KaraokeWholeLineTransition.allCases.count)] {
            #expect(ids.count { $0.hasPrefix(prefix + ".") } == count, "\(prefix)")
        }
        func verify<Item: KaraokeSearchableItem>(_ items: [Item]) {
            for item in items {
                #expect(!item.keywords.isEmpty && !item.title.isEmpty)
                for text in [item.title, item.groupTitle, item.subtitle] where !text.isEmpty {
                    #expect(OwnedWords.found(in: text).isEmpty, "\(text)")
                }
            }
        }
        verify(Catalog.icons)
        verify(Catalog.presets)
        verify(Catalog.effects)
    }

    @Test("Fireworks across the three libraries", arguments: ["celebrate", "party", "new year", "explosion", "fire", "firwork", "exploson", "hanabi"])
    func fireworks(_ query: String) {
        #expect(KaraokeSearchEngine.search(query: query, in: Self.effects).contains { $0.item.title.contains("Hanabi Firework Burst") })
        #expect(KaraokeSearchEngine.search(query: query, in: Self.icons).contains { $0.item.title.contains("Hanabi Firework Shell") })
        let found = KaraokeSearchEngine.search(query: query, in: Self.presets).map(\.item.title)
        #expect(found.contains("Chrysanthemum Hanabi Sky") && found.contains("Summer Festival Fireworks"))
    }

    @Test("Archetypes find the original names", arguments: ["gundam", "gundm", "mobile suit", "zeon", "newtype", "seed"])
    func machines(_ query: String) {
        let icons = KaraokeSearchEngine.search(query: query, in: Self.icons).map(\.item.title)
        #expect(icons.contains("V-Fin Crown Crest") && icons.contains("Solar Drive Cone"))
        let effects = KaraokeSearchEngine.search(query: query, in: Self.effects).map(\.item.title)
        for title in ["Twin Radiant Plume Wings", "Orbital Prism Barrier Array", "Magenta Hyper-Beam", "Emerald Charge Cannon", "Tactical Pulse Emitter"] {
            #expect(effects.contains(title), "\(title)")
        }
        #expect(KaraokeSearchEngine.search(query: query, in: Self.presets).contains { $0.item.title == "Emerald Charge Cannon Sweep" })
    }

    @Test("Search-only words never reach a result label")
    func hygiene() {
        let words = KaraokeSearchAliases.families.flatMap(\.triggers)
        for word in words {
            let results = KaraokeSearchEngine.search(query: word, in: Self.effects)
            let labels = Set(results.compactMap(\.matchedTag))
            #expect(labels.allSatisfy { tag in KaraokeSearchTheme(rawValue: tag) != nil && OwnedWords.found(in: tag).isEmpty })
        }
        for (query, expected) in [("dbz", "Ki Aura"), ("ryuki", "Mirror-World"), ("sailor", "Wing Ribbon"), ("eva", "Octagonal"),
                                  ("spooky", "Eclipse"), ("súmi-E", "Brush"), ("8-bit", "Coin"), ("360", "Rotate")] {
            #expect(KaraokeSearchEngine.search(query: query, in: Self.effects).contains { $0.item.title.contains(expected) }, "\(query)")
        }
        for (query, expected) in [("naruto", "Shuriken"), ("pokemon", "Pocket Crest"), ("buterfly", "Butterfly")] {
            #expect(KaraokeSearchEngine.search(query: query, in: Self.icons).contains { $0.item.title.contains(expected) }, "\(query)")
        }
    }

    @Test("Scores are stable, token coverage wins and misspellings stay bounded")
    func ranking() {
        let titles = ["Burning Ember", "Forest", "Fire", "Fire Wheel", "Blue Fire", "Fier", "Frost"]
        let entries = titles.map { title in
            Catalog.Preset(id: title, title: title, groupTitle: "", themeBucket: .packs, keywords: title == "Forest" ? ["fire"] : [], value: title)
        }
        let found = KaraokeSearchEngine.search(query: "FÍRE", in: entries)
        #expect(found.map(\.id) == ["Fire", "Fire Wheel", "Blue Fire", "Forest", "Burning Ember", "Fier"])
        #expect(KaraokeSearchEngine.search(query: "fire missing", in: entries).first?.id == "Fire")
        #expect(KaraokeSearchEngine.search(query: "firwrok", in: Self.icons).contains { $0.item.title.contains("Firework") })
        #expect(KaraokeSearchEngine.search(query: "matsuri", in: Self.icons).contains { $0.item.title.contains("Hanabi") })
        #expect(KaraokeSearchEngine.search(query: "fzxx", in: entries).isEmpty)
        #expect(KaraokeSearchEngine.search(query: "black cat", in: Self.icons).first?.item.title == "Black Cat")
        let beams = KaraokeSearchEngine.search(query: "mecha beam", in: Self.effects)
        #expect(beams.contains { $0.item.title == "Emerald Charge Cannon" })
        #expect(beams.map(\.id) == KaraokeSearchEngine.search(query: "MECHA—Beam", in: Self.effects).map(\.id))
        #expect(KaraokeSearchEngine.search(query: "celebrate fire", in: Self.presets).contains { $0.item.title.contains("Fireworks") })
    }
}

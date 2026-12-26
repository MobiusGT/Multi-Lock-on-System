import AppKit
@testable import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@MainActor @Suite("20c Karaoke search in the studio", .serialized, .onScreen)
struct Milestone20cAppTests {
    @Test("Theme, vibe, favorites and the last applied presets share the same shelf")
    func filters() async throws {
        let domain = "mls-20c-\(UUID())", defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let shelf = KaraokeAnimationShelf(defaults: defaults)
        let chosen = try #require(shelf.preset(named: "Chrysanthemum Hanabi Sky"))
        shelf.pins.toggleFavorite(chosen.name)
        shelf.noteUse(of: .init(fill: chosen.fill ?? .kf, animation: chosen.animation), named: chosen.name)
        let next = KaraokeAnimationShelf(defaults: defaults), gallery = next.gallery
        await gallery.prepare(next)
        func names() -> [String] { gallery.shelves(of: next).flatMap(\.presets).map(\.name) }
        gallery.theme = .packs
        #expect(names() == KaraokePresetCategory.themedPacks.flatMap(\.presets).map(\.name))
        gallery.theme = .festival
        gallery.vibe = .celebrate
        gallery.search = "exploson"
        for filter in [KaraokeGallery.Filter.favorites, .recent] {
            gallery.filter = filter
            #expect(names() == [chosen.name])
        }
        gallery.reset(to: .mecha)
        #expect(names().contains("Emerald Charge Cannon Sweep"))
        gallery.reset(to: .foodCute)
        #expect(KaraokePresetCategory.foodAndTreats.presets.allSatisfy { names().contains($0.name) })
        gallery.reset()
        gallery.search = "mecha beam"
        #expect(names().contains("Emerald Charge Cannon Sweep"))
        gallery.search = "qzxqzx"
        #expect(names().isEmpty)
        gallery.reset()
        #expect(!gallery.isFiltering)
    }

    @Test("Selecting a track also enables its guide in one undo step, leaving text locks intact")
    func undo() async throws {
        let studio = try Studio(), browser = KaraokeEffectBrowser()
        defer { studio.close() }
        await browser.prepare()
        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        var choice = KaraokeAnimationChoice(), settled = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            settled += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }
        browser.search = "fire"
        let track = try #require(browser.results.first { $0.item.title == "Fire & Smoke Jet Exhaust" })
        studio.step { browser.select(track.item, steps: steps) }
        #expect(settled == 1 && !browser.isSearching && browser.isOpen(.group(.fill(.guides))))
        #expect(studio.cues[0].karaoke?.animation.guideMotion?.trackKind == .fireSmokeExhaust)
        #expect(studio.cues[0].karaoke?.animation.fillEffect == .bouncingBallGuide)
        #expect(studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }

    @Test("Results reach all seven roles and apply a style, impact, guide, effect or exit without changing unrelated slots")
    func actions() async throws {
        let browser = KaraokeEffectBrowser(), entries = KaraokeEffectBrowser.entries
        await browser.prepare()
        #expect(Set(entries.map(\.id)).count == entries.count)
        #expect(Set(entries.map(\.value.role)) == Set(KaraokeEffectBrowser.Role.allCases))
        var choice = KaraokeAnimationChoice(), count = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in count += 1 }
        for (query, title) in [("fire", "Roaring Flame Tongues"), ("explosion", "Mini Fireball Explosion"),
                               ("gundm", "V-Fin Crown Crest"), ("celebrate", "Multi-Ring Hanabi Firework Burst"),
                               ("mirror", "Mirror-World Glass Shatter"), ("gundam", "Twin Radiant Plume Wings")] {
            browser.search = query
            let entry = try #require(browser.results.first { $0.item.title == title }, "\(query) → \(title)")
            browser.select(entry.item, steps: steps, exit: query == "mirror")
        }
        #expect(count == 6 && choice.animation[signature: .elementalForce]?.element == .flameTongues)
        #expect(choice.animation.guideIcon?.name == "V-Fin Crown Crest" && choice.animation.guideMotion?.impact.kind == .miniFireball)
        #expect(choice.animation[thematic: .multiRingHanabiFireworkBurst] != nil && choice.animation[signature: .plasmaWings] != nil)
        browser.search = "Silver Surge"
        let silver = try #require(browser.results.first { $0.item.title == "Silver Surge" })
        browser.select(silver.item, steps: steps)
        #expect(choice.animation[signature: .powerAura]?.option == .silverInstinct)
        #expect(choice.animation.lineTransition?.exitTransition == .mirrorShatter && choice.animation.lineTransition?.entryTransition == nil)
    }

    @Test("The customizer switches from live ranked results to the selected guide editor", .timeLimit(.minutes(1)))
    func customizer() async throws {
        let page = try Page(lines: 1, mode: .compact), gallery = page.model.subReviewTools.animations.gallery
        defer { page.close() }
        var choice = KaraokeAnimationChoice(), settled = 0
        gallery.page = .customize
        let view = KaraokeAnimationLibraryView(choice: .init(get: { choice }, set: { choice = $0 }), name: .constant(""), cardsHeight: 320) { _ in settled += 1 }
        page.show(ScrollView { view }.environment(page.model), size: CGSize(width: 720, height: 680))
        try await page.wait("Search is mounted") { !page.buttons("Find").isEmpty }
        try await page.settle()
        let field = try await page.field("")
        field.stringValue = "buterfly"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        try await page.wait("Filter the guide editor") { gallery.effects.search == "buterfly" }
        #expect(gallery.effects.results.contains { $0.item.value.role == .guide && $0.item.title == "Butterfly Flutter-Drop" })
        try await page.press("Butterfly Flutter-Drop") { settled == 1 && choice.animation.guideMotion?.flutterDrop != nil }
        #expect(gallery.effects.search.isEmpty && gallery.effects.isOpen(.flutterDrop))
    }

    @Test("A search crosses chooser groups and clears back to the original category", .timeLimit(.minutes(1)))
    func chooser() async throws {
        let page = try Page(lines: 1, mode: .compact), shelf = KaraokeIconShelf()
        defer { page.close() }
        var custom = CompositeVectorIcon.crown, chosen = ""
        custom.name = "Cloudberry"
        _ = shelf.add(custom)
        #expect(LayoutMetric.karaokeCardsHeight == 320)
        page.show(KaraokeIconChooser(shelf: shelf, current: nil, undoManager: nil, initialGroup: .food) { chosen = $0.name },
                  size: CGSize(width: 400, height: 440))
        let field = try await page.field("")
        for (query, title) in [("cat", "Black Cat"), ("gundam", "V-Fin Crown Crest"), ("ramen", "Steaming Ramen Bowl"),
                               ("firework", "Hanabi Firework Shell"), ("cloudbery", "Cloudberry")] {
            field.stringValue = query
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            try await page.press(title) { chosen == title }
        }
        try await page.press("Clear Search") { !page.buttons("Steaming Ramen Bowl").isEmpty }
        #expect(page.buttons("Black Cat").isEmpty)
    }
}

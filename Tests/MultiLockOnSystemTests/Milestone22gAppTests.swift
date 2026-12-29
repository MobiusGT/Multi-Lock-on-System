import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftUI
import Testing

@MainActor
struct Milestone22gAppTests {
    typealias Recipe = KaraokeCustomEffectRecipe
    typealias Browser = KaraokeEffectBrowser

    @Test func searchAndSharing() async throws {
        let browser = Browser()
        await browser.prepare()
        var choice = KaraokeAnimationChoice()
        var stepsTaken = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in stepsTaken += 1 }
        #expect(Browser.Tab.allCases.last == .customStudio)
        #expect(!Browser.hasActiveSelection(on: .customStudio, in: choice))
        for query in ["Custom Studio", "Floating Petals", "JSON"] {
            browser.search = query
            let entry = try #require(browser.results.first { $0.item.value.row == .customStudio })
            browser.select(entry.item, steps: steps)
            #expect(browser.selectedTab == .customStudio && !browser.isSearching && stepsTaken == 0)
        }
        for template in Recipe.starterTemplates {
            let imported = try Recipe.decodeJSON(template.encodeJSON())
            steps.addRecipe(imported.recipe)
            #expect(imported.changes.isEmpty)
        }
        steps.addRecipe(Recipe())
        #expect(choice.animation.customRecipes == Recipe.starterTemplates && stepsTaken == 4)
        #expect(Browser.hasActiveSelection(on: .customStudio, in: choice))
        #expect(Browser.activeComponents(in: choice).contains(.customRecipes))
        #expect(KaraokeAnimationPreset(name: "Saved", animation: choice.animation).contents.contains("4 custom recipes"))
        await browser.count(.init(choice))
        #expect(browser.events > 0 && browser.events <= KaraokeEventBudget.hardEventCeiling)
    }

    @Test("The hosted Customizer edits a recipe in place and undoes a new emitter", .timeLimit(.minutes(1)))
    func hosted() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let model = page.model
        model.subReviewTools.animations.gallery.page = .customize
        page.show(KaraokePage(), size: CGSize(width: 1_100, height: 1_800))
        try await page.selectKaraoke(.style) { !page.buttons("Custom Studio").isEmpty }
        try await page.press("Custom Studio") { !page.buttons("Add Recipe").isEmpty }
        let undo = try #require(page.window.undoManager)
        // One click is one undo step. The window of a test gets no real events, which would tell the undo manager.
        func click(_ name: String, _ isDone: () -> Bool) async throws {
            while undo.groupingLevel > 0 { undo.endUndoGrouping() }
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            defer { undo.endUndoGrouping() }
            try await page.press(name, isDone)
        }
        try await click("Add Recipe") { !page.buttons("Add Emitter").isEmpty }
        try await click("Add Emitter") {
            model.karaokeAnimationChoice.animation.customRecipes.first?.emitters.count == 1
        }
        undo.undo()
        try await page.wait("The recipe remains after undoing its emitter") {
            model.karaokeAnimationChoice.animation.customRecipes.first?.emitters.isEmpty == true
        }
    }

    @Test func undo() throws {
        let studio = try Studio()
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid))
        var choice = KaraokeAnimationChoice()
        var snapshots = [KaraokeAnimationChoice]()
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { before in
            snapshots.append(before)
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }
        let recipe = Recipe.starterTemplates[0]
        func check(_ change: () -> Void) {
            let previous = choice, before = studio.cues.map(\.karaokeRaw)
            snapshots = []
            studio.step(change)
            #expect(snapshots == [previous])
            #expect(studio.cues[0].karaoke?.animation.customRecipes == choice.animation.customRecipes)
            #expect(studio.cues[1].karaokeRaw == before[1])
            studio.undo.undo()
            #expect(studio.cues.map(\.karaokeRaw) == before)
            studio.undo.redo()
        }
        check { steps.addRecipe(recipe) }
        check { steps.recipeBinding(recipe).wrappedValue.name = "Night Sky" }
        check {
            let before = steps.now, live = steps.recipeBinding(recipe, continuous: true)
            for offset in 1...10 { live.wrappedValue.textTransform?.offsetY = Double(offset) }
            #expect(snapshots.isEmpty && steps.now.animation.customRecipes.first?.textTransform?.offsetY == 10)
            steps.settle(before)
        }
        check { steps.duplicateRecipe(steps.now.animation.customRecipes[0]) }
        #expect(Set(choice.animation.customRecipes.map(\.id)).count == 2)
        check { steps.removeRecipe(recipe.id) }
        #expect(choice.animation.customRecipes.count == 1)
    }

    @Test(arguments: Recipe.starterTemplates)
    func preview(_ recipe: Recipe) async throws {
        let sample = KaraokePreviewSample(.init(name: recipe.name, animation: .init(customRecipes: [recipe])))
        #expect(sample.script.contains(#"\p1}"#))
        let film = try #require(try await KaraokeBackdropFilm.film(.sample(sample), quality: .draft))
        #expect(film.frames.count >= 12 && film.bytes > 0)
        #expect((0..<film.frameMs).contains(KaraokePreviewSample.durationMs - film.durationMs))
    }
}

import Foundation
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("18c Models in Settings", .serialized, .onScreen)
@MainActor
struct DependencyModelsTests {
    @Test("Models over the budget wait in a closed list, and opening it shows every one of them",
          .enabled(if: ProcessInfo.processInfo.physicalMemory < 100_000_000_000, "This Mac runs every model"))
    func overBudgetList() async throws {
        let page = try Page(lines: 1, mode: .detailed)
        defer { page.close() }
        let cache = page.model.modelCache
        let models = FileManager.default.temporaryDirectory.appending(path: "mls-models-\(UUID().uuidString)", directoryHint: .isDirectory)
        cache.setCustomRootDirectory(models)
        defer {
            cache.setCustomRootDirectory(nil)
            try? FileManager.default.removeItem(at: models)
        }
        // One of the large ones is on disk, as after a change to a smaller budget.
        cache.refresh()
        let large = try #require(LocalModelSections(cache.statuses, budgetGB: cache.effectiveBudgetGB).overBudget.last?.spec)
        let folder = models.appending(path: large.directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appending(path: "config.json"))
        try Data(repeating: 1, count: 131_072).write(to: folder.appending(path: "weights.safetensors"))
        cache.refresh()

        page.show(Form { DependenciesSettings() }.formStyle(.grouped), size: CGSize(width: 680, height: 9_000))
        let sections = LocalModelSections(cache.statuses, budgetGB: cache.effectiveBudgetGB)
        let fitting = sections.groups.flatMap(\.models)
        try #require(!fitting.isEmpty && sections.overBudgetOnDisk != nil)

        // A model that is on disk has **Delete** instead of **Download**.
        func shows(_ status: LocalModelStatus) -> Bool {
            ["Download", "Delete"].contains { !page.buttons("\($0) \(status.spec.displayName)").isEmpty }
        }
        try await page.wait("Every model within the budget") { fitting.allSatisfy(shows) }
        #expect(!sections.overBudget.contains(where: shows), "The list starts closed")
        try await page.press(sections.overBudgetTitle) { sections.overBudget.allSatisfy(shows) }
        #expect(!page.buttons("Delete \(large.displayName)").isEmpty)
        try await page.press(sections.overBudgetTitle) { !sections.overBudget.contains(where: shows) }
        #expect(fitting.allSatisfy(shows))
    }
}

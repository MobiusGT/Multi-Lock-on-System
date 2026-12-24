import Foundation
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("18g Installed models in Engines & Pipelines", .serialized, .onScreen)
@MainActor
struct ModelPickerTests {
    private static let qwen = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit"
    private static let gemma = "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit"

    /// Settings → Engines with a models folder that has just these models, and all three local stages on.
    private func withEngines(
        installed: [String], _ body: (Page, URL) async throws -> Void
    ) async throws {
        let page = try Page(lines: 1, mode: .detailed), cache = page.model.modelCache, saved = page.model.engines.configuration
        let models = FileManager.default.temporaryDirectory.appending(path: "mls-pickers-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            page.model.engines.update(actionName: "Test", undoManager: nil) { $0 = saved }
            cache.setCustomRootDirectory(nil)
            page.close()
            try? FileManager.default.removeItem(at: models)
        }
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        for id in installed { try install(id, in: models) }
        cache.setCustomRootDirectory(models)
        cache.refresh()
        page.model.engines.update(actionName: "Test", undoManager: nil) {
            $0.stage2Engine = .mlxVLM
            $0.stage2Model = Self.gemma
            $0.translatorEngine = .localLLM
            $0.translatorModel = Self.qwen
            $0.stage35Engine = .localLLM
            $0.stage35Model = Self.qwen
        }
        page.show(Form { EnginesSettings() }.formStyle(.grouped), size: CGSize(width: 520, height: 6_000))
        try await body(page, models)
    }

    private func install(_ id: String, in root: URL) throws {
        let spec = try #require(LocalModelSpec.catalog.first { $0.repoID == id })
        let folder = root.appending(path: spec.directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appending(path: "config.json"))
        try Data(repeating: 1, count: 131_072).write(to: folder.appending(path: "weights.safetensors"))
    }

    @Test("Nothing installed: every stage warns, keeps its choice and leads to its models in Dependencies")
    func noneInstalled() async throws {
        try await withEngines(installed: []) { page, _ in
            let model = page.model
            try await page.wait("The warning for the Vision OCR models") { page.describes("No local Vision OCR models installed") }
            #expect(page.describes("No local text or translation models installed"))
            let button = "Install Models. No local Vision OCR models installed"
            #expect(page.buttons("Install Models. No local text or translation models installed").count == 2, "Translator and QA")
            model.settingsTab = .engines
            try await page.press(button) { model.settingsTab == .dependencies }
            #expect(model.settingsScrollTarget == LocalModelRole.visionOCR.sectionID)
            #expect(model.engines.configuration.stage2Model == Self.gemma && model.engines.configuration.translatorModel == Self.qwen)
            #expect(model.engines.modelsForStage2(modelCache: model.modelCache).isEmpty)
        }
    }

    @Test("Some installed: only they are offered, and a model for images and text in both places")
    func subset() async throws {
        try await withEngines(installed: [Self.qwen, Self.gemma]) { page, _ in
            let model = page.model, cache = model.modelCache
            #expect(model.engines.stage2Choices(modelCache: cache)?.state == .ready)
            #expect(Set(model.engines.modelsForStage2(modelCache: cache)) == [Self.qwen, Self.gemma])
            #expect(Set(model.engines.modelsForStage25Translator(modelCache: cache)) == [Self.qwen, Self.gemma])
            #expect(model.engines.qaChoices(modelCache: cache)?.state == .ready)
            try await page.wait("The caption for signs") { page.describes("Translate Raw JP Signs uses this model too.") }
            #expect(!page.describes("No local Vision OCR models installed"))
        }
    }

    @Test("The saved model was deleted: a warning, a way to install it again, and no other model takes its place")
    func savedIsMissing() async throws {
        try await withEngines(installed: [Self.qwen, Self.gemma]) { page, root in
            let model = page.model, cache = model.modelCache
            let spec = try #require(LocalModelSpec.catalog.first { $0.repoID == Self.gemma })
            try FileManager.default.removeItem(at: root.appending(path: spec.directoryName))
            cache.refresh()
            try await page.wait("The warning names the model") { page.describes("\(spec.pickerTitle) (Not Installed)") }
            #expect(model.engines.configuration.stage2Model == Self.gemma, "The choice stays")
            #expect(model.engines.stage2Choices(modelCache: cache)?.installedIDs == [Self.qwen])
            #expect(model.engines.translatorChoices(modelCache: cache)?.state == .ready, "Another stage is not affected")
            try await page.press("Open Dependencies…") { model.settingsTab == .dependencies }
            #expect(model.settingsScrollTarget == spec.id)
            try install(Self.gemma, in: root)
            cache.refresh()
            try await page.wait("Installed again") { !page.describes("\(spec.pickerTitle) (Not Installed)") }
        }
    }
}

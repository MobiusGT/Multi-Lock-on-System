import AppKit
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftUI
import Testing

@MainActor
@Suite("22i Kugiri timing and settings", .serialized, .onScreen)
struct Milestone22iAppTests {
    @Test(arguments: [true, false])
    func predictedRelease(_ refined: Bool) throws {
        let request = SyllableRequest(target: .line(0), text: "ka", syllables: ["ka"], startMs: 0, endMs: 1_000)
        let line = WorkerKaraokeAlignmentLine(id: "0", startMs: 0, endMs: 1_000, text: "ka", syllables: ["ka"])
        let result = WorkerAlignKaraokeSyllablesResult(
            model: "mms", syllables: [.init(text: "ka", startSeconds: 0, endSeconds: 0.75, confidence: 0.9)],
            refinedByKugiri: refined
        )
        var batch = SyllableBatch()
        batch.record(result, for: request, line: line)
        #expect(batch.found[.line(0)]?.durations == [refined ? 75 : 100])
    }

    @Test func settings() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let model = page.model
        page.show(Form { KaraokePipelineCard() }.formStyle(.grouped), size: CGSize(width: 560, height: 1_200))
        let help = "Refine MMS-300M syllable starts and held endings on the raw mix with a ~20 MB MLX model."
        try await page.wait("Kugiri switch") { page.describes("Refine Timing with Kugiri (Stage B)") && !page.buttons(help, role: .checkBox).isEmpty }
        #expect(!model.karaokePipeline.usesKugiri)
        _ = page.buttons(help, role: .checkBox)[0].perform(NSSelectorFromString("accessibilityPerformPress"))
        try await page.wait("Opt in") { model.karaokePipeline.usesKugiri }
        let undo = try #require(page.window.undoManager)
        #expect(undo.undoActionName == "Refine Timing with Kugiri")
        undo.undo()
        #expect(!model.karaokePipeline.refineWithKugiri)
        undo.redo()
        model.subReviewTools.pipeline.update("Aligner") { $0.aligner = .qwen3 }
        let disabled = "Choose MMS 300M Karaoke to use Kugiri. Qwen3 does not provide MMS features."
        try await page.wait("Disabled for Qwen3") {
            page.buttons(disabled, role: .checkBox).first.flatMap { ($0 as AnyObject).isAccessibilityEnabled?() } == false
        }
        #expect(model.karaokePipeline.refineWithKugiri && !model.karaokePipeline.usesKugiri)
    }
}

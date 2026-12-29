import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftUI
import Testing

@MainActor
@Suite("22d Karaoke alignment, wave 2", .serialized, .onScreen)
struct Milestone22dAppTests {
    /// Models with their files, in a folder of the test.
    private func install(_ models: [KaraokeVocalIsolationModel], for model: AppModel, in folder: URL) throws {
        let root = folder.appending(path: "models", directoryHint: .isDirectory)
        for separator in models {
            let spec = try #require(LocalModelSpec.catalog.first { $0.repoID == separator.rawValue })
            var place = root.appending(path: spec.directoryName, directoryHint: .isDirectory)
            var files = ["config.json", "model.safetensors"]
            if separator == .fourStems {
                place.append(path: SubRoformerModelBundle.defaultCoreMLSubpath, directoryHint: .isDirectory)
                files = ["mask.mlmodelc/model.mil", "dsp.safetensors", "config.json"]
            }
            for file in files {
                let url = place.appending(path: file)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("{}".utf8).write(to: url)
            }
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        model.modelCache.setCustomRootDirectory(root)
        model.modelCache.refresh()
        let found = KaraokePipelineConfiguration.installedVocalSeparators(in: model.modelCache.statuses)
        #expect(found == models)
    }

    private func turnOn(_ bench: Bench, _ change: (inout KaraokePipelineConfiguration) -> Void) {
        bench.tools.pipeline.update("Test", change)
    }

    @Test("Without the options, the request is the one of before")
    func offByDefault() async throws {
        let bench = try Bench()
        defer { bench.close() }
        try bench.writeSound()
        try install([.kimVocal2], for: bench.model, in: bench.folder)
        bench.model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let request = try #require(bench.requests().first)
        #expect(request.detectHeldNotes == nil && request.retryWeakLinesOnVocals == nil && request.retryVocalIsolationModel == nil)
    }

    @Test("Both options reach the worker, with a separator that it can run")
    func bothOptions() async throws {
        let bench = try Bench()
        defer { bench.close() }
        try bench.writeSound()
        try install([.idolAndDuet, .fourStems], for: bench.model, in: bench.folder)
        turnOn(bench) { ($0.detectHeldNotes, $0.retryWeakLinesOnVocals) = (true, true) }
        let saved = bench.model.karaokePipeline
        bench.model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let request = try #require(bench.requests().first)
        #expect(request.detectHeldNotes == true && request.retryWeakLinesOnVocals == true)
        #expect(request.retryVocalIsolationModel == KaraokeVocalIsolationModel.idolAndDuet.rawValue)
        #expect(request.vocalIsolationModel == nil && request.vocalCacheDir == nil && request.lines?.count == 3)
        #expect(bench.model.karaokePipeline == saved && saved.retrySeparator == nil)
        #expect(bench.cues.allSatisfy { $0.karaoke != nil })
    }

    @Test("SubRoformer alone is never sent, and the lines are timed with a warning", arguments: [[.fourStems], []] as [[KaraokeVocalIsolationModel]])
    func noSeparator(installed: [KaraokeVocalIsolationModel]) async throws {
        let bench = try Bench()
        defer { bench.close() }
        try bench.writeSound()
        try install(installed, for: bench.model, in: bench.folder)
        turnOn(bench) { $0.retryWeakLinesOnVocals = true }
        bench.model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let request = try #require(bench.requests().first)
        #expect(request.retryWeakLinesOnVocals == nil && request.retryVocalIsolationModel == nil)
        #expect(bench.cues.allSatisfy { $0.karaoke != nil } && bench.tools.failure == nil)
        #expect(bench.tools.note?.text.contains("Retry Weak Lines on Isolated Vocals needs a vocal separator") == true)
    }

    @Test("Retry on Raw Mix and Retry on Isolated Vocals do only what they say")
    func explicitRetries() async throws {
        let bench = try Bench()
        defer { bench.close() }
        try bench.writeSound()
        try install([.kimVocal2], for: bench.model, in: bench.folder)
        turnOn(bench) { $0.retryWeakLinesOnVocals = true }
        let worker = try bench.worker()
        for isolates in [false, true] {
            bench.model.retrySyllables(of: [bench.cues[0].uid], override: .init(isolatesVocals: isolates), launchOverride: worker)
            await bench.tools.finish()
        }
        let requests = bench.requests()
        try #require(requests.count == 2)
        #expect(requests.allSatisfy { $0.retryWeakLinesOnVocals == nil && $0.retryVocalIsolationModel == nil })
        #expect(requests.map(\.vocalIsolationModel) == [nil, KaraokeVocalIsolationModel.kimVocal2.rawValue])
        #expect(bench.tools.note?.text.contains("needs a vocal separator") != true)
    }

    @Test("A pasted song looks for held notes and is never retried", arguments: [true, false])
    func wholeSong(hasSeparator: Bool) async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        try install(hasSeparator ? [.kimVocal2] : [], for: model, in: bench.folder)
        turnOn(bench) { ($0.detectHeldNotes, $0.retryWeakLinesOnVocals) = (true, true) }
        model.karaokeJobUID = bench.job.uid
        model.karaokeLyricsText = bench.cues.map(\.editedText).joined(separator: "\n")
        model.setKaraokeSongSpan(startMs: 500, endMs: 8_000)
        model.applyKaraokeDocument(KaraokeDocument(lines: bench.cues.enumerated().map { index, cue in
            KaraokeLine(index: index, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText, romaji: cue.editedText,
                        syllables: cue.editedText.split(separator: " ").map {
                            KaraokeSyllable(text: String($0), romaji: String($0), durationCs: 40)
                        })
        }), mediaPath: nil)
        model.autoTimeKaraokeLines(launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let request = try #require(bench.requests().first)
        #expect(request.wholeSong == true && request.detectHeldNotes == true)
        #expect(request.retryWeakLinesOnVocals == nil && request.retryVocalIsolationModel == nil)
        #expect(!model.karaokeWarnings.contains { $0.contains("Retry Weak Lines") })
    }

    @Test("The switches in Settings", .timeLimit(.minutes(1)))
    func settings() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        let folder = FileManager.default.temporaryDirectory.appending(path: "mls-22d-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try install([.fourStems], for: model, in: folder)
        page.show(Form { KaraokePipelineCard() }.formStyle(.grouped), size: CGSize(width: 520, height: 1_100))
        let retry = "Retry Weak Lines on Isolated Vocals", held = "Detect Held Note Endings"
        try await page.wait("The switches") { page.describes(retry) && page.describes(held) }
        // In a form, a switch has only its help. Its name is a text beside it.
        func isEnabled(_ help: String) -> Bool? {
            page.buttons(help, role: .checkBox).first.flatMap { ($0 as AnyObject).isAccessibilityEnabled?() }
        }
        let missing = "Download a vocal separator in Settings → Dependencies → Karaoke Models first. SubRoformer can’t do this"
        let ready = "Try only the weak lines again on vocals from Mel-RoFormer Kim Vocal 2, and keep the better result. Not for pasted lyrics without cues"
        let isolated = "Vocal Isolation is on, so every line is already aligned on the isolated voice"
        #expect(isEnabled(missing) == false, "SubRoformer cannot do it")
        #expect(isEnabled("Listen for the end of the last note in each line, up to 1.2 seconds later. It never runs past the cue or into the next line") == true)

        try install([.kimVocal2, .fourStems], for: model, in: folder)
        try await page.wait("A separator came") { isEnabled(ready) == true }
        model.subReviewTools.pipeline.update("Test") { ($0.retryWeakLinesOnVocals, $0.vocalIsolation) = (true, .kimVocal2) }
        try await page.wait("Every line has the voice alone") { isEnabled(isolated) == false }

        // Someone who turned it on can turn it off after the separator is gone.
        try FileManager.default.removeItem(at: folder)
        try install([], for: model, in: folder)
        model.subReviewTools.pipeline.update("Test") { $0.vocalIsolation = .rawMix }
        try await page.wait("It can be turned off") { isEnabled(missing) == true }
    }
}

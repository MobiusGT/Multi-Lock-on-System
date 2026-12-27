import Foundation
import FoundationModels
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import Testing

/// All lines are written for these tests (CC0).
@MainActor
@Suite("21b (S-166) • Stage 2.5 finishes without a bad line and asks for it again", .serialized)
struct Milestone21bAppTests {
    private nonisolated static let worker = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "worker", directoryHint: .isDirectory)
    private nonisolated static var hasWorker: Bool {
        FileManager.default.isExecutableFile(atPath: worker.appending(path: ".venv/bin/python").path)
    }

    /// An opening lyric and its translation at the same time, a line without words, and a line of dialogue.
    private func segments(_ cues: [SubtitleCue]) -> [CachedSTTSegment] {
        (cues[1].startMs, cues[1].endMs) = (cues[0].startMs, cues[0].endMs)
        return zip(cues, ["夜を越えて", "夜を越えて", "……", "朝が来る"]).map {
            CachedSTTSegment(startMs: $0.startMs, endMs: $0.endMs, language: "jpn", text: $1, cueID: $0.uid.uuidString)
        }
    }

    @Test("The real worker names the line without an answer, every cue keeps its own text, and the next run asks for that line only",
          .enabled(if: hasWorker))
    func partialRun() async throws {
        let studio = try Studio(), model = studio.model, job = studio.job, cues = studio.cues, heard = segments(cues)
        defer { studio.close() }
        model.engines.configuration.translatorEngine = .localLLM
        model.engines.configuration.romanizerEngine = .disabled
        let inputs = model.stageCacheInputs(for: job), fingerprint = StageCacheManager.computeFingerprints(inputs: inputs).stage25

        func run(_ replies: [String]) async throws -> Stage25RunOutcome {
            try await Stage25Runner.run(
                request: Stage25RunRequest(
                    jobUID: job.uid, sttSegments: heard, preset: inputs.preset, honorificsPolicy: .keep, engines: model.engines.configuration,
                    resolvedBaseURL: nil, fallbackEngine: nil, fallbackModel: nil, fallbackBaseURL: nil,
                    launchConfiguration: .venvPython(workerDirectory: Self.worker), cacheRootDirectory: studio.folder,
                    stage25Fingerprint: fingerprint, mockBatchResponses: replies
                ),
                processBox: WorkerProcessBox(), onProgress: { _ in }
            )
        }

        // Three lines with words get the numbers 1 to 3. The second one is broken in every try.
        let broken = #"{"id":"2","en":"Past the "night""}"#
        let first = try await run([
            "```json\n{\"id\":\"1\",\"en\":\"Past the night (JP)\"}\n\(broken)\n{\"id\":\"3\",\"en\":\"Morning comes\"}\n```", broken, broken,
        ])
        #expect(first.segments.map(\.englishTranslation) == ["Past the night (JP)", "", "……", "Morning comes"])
        #expect(first.segments.map(\.cueID) == cues.map(\.uid.uuidString))
        #expect(first.missingLines == [.init(id: heard[1].id.uuidString, cueID: cues[1].uid.uuidString, startMs: cues[1].startMs, text: "夜を越えて")])

        model.finishStage25Extraction(jobUID: job.uid, outcome: first, error: nil)
        #expect(job.status == .completed && model.extractionErrorMessage == nil, "one line is no failure")
        #expect(job.activeStageSummary == "Stage 2.5 complete (3 enriched segments, 1 without an answer)")
        #expect(model.capturePipeline.missingLines[job.uid] == first.missingLines)
        #expect(cues.map(\.sttEnglish) == ["Past the night (JP)", "", "……", "Morning comes"])

        // Only one answer is ready, so a second request would fail.
        let second = try await run([#"{"id":"2","en":"Past the night (EN)"}"#])
        #expect(second.segments.map(\.englishTranslation) == ["Past the night (JP)", "Past the night (EN)", "……", "Morning comes"])
        #expect(second.segments.map(\.id) == heard.map(\.id) && second.missingLines.isEmpty)
        model.finishStage25Extraction(jobUID: job.uid, outcome: second, error: nil)
        #expect(cues[1].sttEnglish == "Past the night (EN)" && model.capturePipeline.missingLines[job.uid] == nil)
        #expect(job.activeStageSummary == "Stage 2.5 complete (4 enriched segments)")
    }

    @Test("Capture & Queue names the lines, Dismiss hides them, and a new run or Clear STT Results forgets them")
    func banner() async throws {
        let page = try Page(lines: 4, mode: .detailed), model = page.model
        defer { page.close() }
        let job = try #require(model.fetchJobs().first)
        model.selectedJobUID = job.uid
        page.show(CaptureQueuePage(), size: CGSize(width: 1_040, height: 900))
        try await page.settle()
        #expect(page.buttons("Ask Again").isEmpty)

        let missing = [WorkerStage25MissingLine(id: "a", startMs: 1_000, text: "夜を越えて")]
        model.capturePipeline.missingLines[job.uid] = missing
        try await page.wait("The banner comes") { !page.buttons("Ask Again").isEmpty }
        model.capturePipeline.beginStage(.stage2VisionOCR, jobUID: job.uid)
        #expect(model.capturePipeline.missingLines[job.uid] == missing, "Stage 2 brings no new transcript")
        model.capturePipeline.beginStage(.stage25Enrichment, jobUID: job.uid)
        try await page.wait("A new run takes it away") { page.buttons("Ask Again").isEmpty }
        model.capturePipeline.missingLines[job.uid] = missing
        model.clearCachedSTTResults(for: job.uid)
        #expect(model.capturePipeline.missingLines[job.uid] == nil)
    }

    private struct Fixture: AppleTextGenerating {
        func generate<Output: Generable & Sendable>(_ type: Output.Type, instructions: String, prompt: String) async throws -> Output {
            try Output(GeneratedContent(json: #"[{"number":1,"english":"To Zero","romaji":""}]"#))
        }
    }

    @Test("Apple Intelligence with Deterministic Local reads names from the Show Glossary, too") func appleNames() async throws {
        let studio = try Studio()
        defer { studio.close() }
        var engines = EngineConfiguration()
        (engines.translatorEngine, engines.romanizerEngine) = (.appleFoundationModels, .deterministic)
        let preset = ShowPresetSnapshot(sourceLanguage: "jpn", bottomZone: .defaultBottomZone, hasTopZone: false, topZone: .defaultTopZone,
            exclusionMasks: [], styleSampleFilenames: [], timingRules: .default, glossaryEntries: [.init(term: "零", readingOrAlias: "ゼロ")])
        let outcome = try await AppleFoundationModelsRunner(generator: Fixture()).enrich(Stage25RunRequest(
            jobUID: studio.job.uid, sttSegments: [CachedSTTSegment(startMs: 0, endMs: 900, language: "jpn", text: "零へ", cueID: "c")], preset: preset,
            honorificsPolicy: .keep, engines: engines, resolvedBaseURL: nil, fallbackEngine: nil, fallbackModel: nil, fallbackBaseURL: nil,
            launchConfiguration: nil, cacheRootDirectory: studio.folder, stage25Fingerprint: "names", mockBatchResponses: nil
        )) { _ in }
        #expect(outcome.segments.map(\.romanized) == ["Zero e"] && outcome.segments[0].cueID == "c" && outcome.missingLines.isEmpty)
    }
}

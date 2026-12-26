import CoreMedia
import Foundation
import FoundationModels
import MultiLockOnSystemKit
import Speech
import Testing
@testable import MultiLockOnSystem

@Suite("Apple on-device engines · offline")
struct AppleNativeEnginesTests {
    private var native: EngineConfiguration {
        var config = EngineConfiguration()
        config.stage15Engine = .appleSpeechAnalyzer
        config.translatorEngine = .appleFoundationModels
        config.romanizerEngine = .llm
        config.stage35Engine = .appleFoundationModels
        return config
    }

    @Test func registry() throws {
        let decoder = JSONDecoder()
        let legacy = try decoder.decode(EngineConfiguration.self, from: Data("{}".utf8))
        #expect(legacy.stage15Engine == .mlxWhisper)
        #expect(legacy.translatorEngine == .cloudLLM)
        let cloud = try decoder.decode(EngineConfiguration.self, from: Data(#"{"stage15Model":"gemini-transcribe-1"}"#.utf8))
        #expect(cloud.stage15Engine == .cloudSTT)
        #expect(try decoder.decode(EngineConfiguration.self, from: JSONEncoder().encode(native)) == native)
        #expect(!Stage2VisionEngine.allCases.contains { $0.rawValue == "appleFoundationModels" })
        #expect(throws: DecodingError.self) {
            try decoder.decode(EngineConfiguration.self, from: Data(#"{"stage2Engine":"appleFoundationModels"}"#.utf8))
        }
        var context = EngineReadinessContext()
        context.foundationAvailability = .available
        #expect(!EngineRegistry.readiness(for: .stage2VisionOCR, config: native, context: context).status.isReady)
        let stages: [PipelineStage] = [.stage1CueDetection, .stage15AudioSTT, .stage25Enrichment, .stage35TranslationQA]
        #expect(!EngineRegistry.requiresWorker(for: stages, config: native))
        #expect(!EngineRegistry.requiredTools(for: native, stages: stages).contains(.uv))
        #expect(EngineRegistry.requiresWorker(for: stages + [.stage2VisionOCR], config: native))
        #expect(try LinePolishRunner.resolveTarget(engines: native, remoteServers: []) == .apple)
        var fallback = native
        fallback.stage35Engine = .disabled
        #expect(try LinePolishRunner.resolveTarget(engines: fallback, remoteServers: []) == .apple)
        #expect(try LinePolishRunner.secretEnvironment(for: .apple, readSecret: { _ in
            Issue.record("Unexpected Keychain lookup")
            return nil
        }).isEmpty)
    }

    @Test func speechReadiness() throws {
        var context = EngineReadinessContext()
        let ja = Locale(identifier: "ja_JP")
        let gb = Locale(identifier: "en_GB")
        func status(_ config: EngineConfiguration) -> EngineReadinessStatus {
            EngineRegistry.readiness(for: .stage15AudioSTT, config: config, context: context).status
        }
        #expect(status(native) == .notVerified)
        context.speechInventory = SpeechInventory(supported: [ja, gb], installed: [ja, Locale(identifier: "en_US")])
        #expect(status(native).isReady)
        context.audioLanguageTag = "eng"
        #expect(status(native) == .unsupportedLocale)
        let override = native.forEpisode(languageOverride: "eng-GB")
        let missing = try #require(EngineRegistry.firstIssue(in: [.stage15AudioSTT], config: override, context: context))
        #expect(missing.status == .weightsNotDownloaded)
        #expect(missing.speechDownloadLocale == "en-GB")
        #expect(!missing.needsDependencies)
        #expect(status(native.forEpisode(languageOverride: "jpn")).isReady)
        #expect(status(native.forEpisode(languageOverride: "zz-ZZ")) == .unsupportedLocale)
        #expect(native.speechLocale(sourceLanguage: "jpn", audioLanguageTag: nil) == "ja-JP")
        #expect(native.speechLocale(sourceLanguage: "jpn", audioLanguageTag: "kor") == "ko-KR")
        #expect(native.speechLocale(sourceLanguage: "nld", audioLanguageTag: "und") == "nl-NL")
    }

    @Test func timedRuns() throws {
        let range = CMTimeRange(start: CMTime(value: 5, timescale: 4), duration: CMTime(value: 1, timescale: 2))
        var text = AttributedString("はい")
        text.audioTimeRange = range
        text += AttributedString("。")
        let cue = try #require(AppleSpeechAnalyzerRunner.segment(text: text, range: range, language: "ja-JP"))
        #expect(cue.text == "はい。")
        #expect(cue.words == [STTWordTimestamp(word: "はい", startMs: 1250, endMs: 1750)])
        #expect(AppleSpeechAnalyzerRunner.segment(text: AttributedString("はい"), range: range, language: "ja-JP")?.words == nil)
    }

    @Test func foundationReadiness() {
        let cases: [(SystemLanguageModel.Availability?, EngineReadinessStatus)] = [
            (nil, .notVerified), (.available, .ready(nil)),
            (.unavailable(.appleIntelligenceNotEnabled), .appleIntelligenceOff),
            (.unavailable(.deviceNotEligible), .deviceUnsupported),
            (.unavailable(.modelNotReady), .modelDownloading)
        ]
        var context = EngineReadinessContext()
        for (availability, expected) in cases {
            context.foundationAvailability = availability
            #expect(context.llmCheck(config: native).status == expected)
            for stage in [PipelineStage.stage25Enrichment, .stage35TranslationQA] {
                #expect(EngineRegistry.readiness(for: stage, config: native, context: context).status == expected)
                #expect(context.primaryAccount(for: stage, config: native) == nil)
            }
        }
    }

    @Test func compactBatchesAndErrors() throws {
        #expect(AppleSubtitleText.batches([]).isEmpty)
        #expect(AppleSubtitleText.batches(Array(repeating: "はい", count: 13)) == [0..<6, 6..<12, 12..<13])
        #expect(AppleSubtitleText.batches(["one", "two", "three"], limit: 2) == [0..<2, 2..<3])
        #expect(AppleSubtitleText.batches(["one", String(repeating: "字", count: 500), "end"]) == [0..<1, 1..<2, 2..<3])
        let guardrail = LanguageModelError.guardrailViolation(.init(debugDescription: "blocked"))
        let context = LanguageModelError.contextSizeExceeded(.init(contextSize: 100, tokenCount: 110, debugDescription: "large"))
        let assets = SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "missing"))
        #expect(AppleTextError.map(guardrail) as? AppleTextError == .guardrail)
        #expect(AppleTextError.map(context) as? AppleTextError == .context)
        #expect(AppleTextError.map(assets) as? AppleTextError == .assets)
        #expect(try AppleSubtitleText.validated(" Shin'ya ", ascii: true) == "Shin'ya")
        #expect(throws: AppleTextError.invalidOutput) { try AppleSubtitleText.validated("Tōkyō", ascii: true) }
        #expect(try AppleSubtitleText.dictionaryReading("東京へ", language: "jpn") == "toukyou e")
    }

    @Test(arguments: ["one 花", "はい", "ア", "한글", "ｶﾅ", "𠀀", "  "])
    func rejectsLeaks(_ text: String) {
        #expect(throws: AppleTextError.invalidOutput) { try AppleSubtitleText.validated(text) }
    }

    private struct Fixture: AppleTextGenerating {
        let json: String
        var checkTranslation = true
        func generate<Output: Generable & Sendable>(_ type: Output.Type, instructions: String, prompt: String) async throws -> Output {
            if checkTranslation {
                if prompt.contains("\n2. ") { throw AppleTextError.context }
                #expect(prompt.contains("花 = Hana"))
                #expect(instructions.contains("Modified Hepburn"))
            }
            return try Output(GeneratedContent(json: json))
        }
    }

    @Test func structuredDraft() async throws {
        let cues = (1...2).map { WorkerAIDraftCueInput(id: "cue\($0)", index: $0, startMs: $0 * 100, endMs: $0 * 100 + 90, text: "花") }
        let payload = WorkerGenerateAIDraftPayload(engine: "appleFoundationModels", model: "SystemLanguageModel",
                                                   glossary: [.init(term: "花", reading: "Hana")], cues: cues)
        let runner = AppleFoundationModelsRunner(generator: Fixture(json: #"[{"number":1,"english":"Hana","romaji":"Hana"}]"#))
        let result = try await runner.draft(payload)
        #expect(result.batchesProcessed == 2)
        #expect(result.cues.map(\.id) == cues.map(\.id))
        #expect(result.cues.map(\.startMs) == cues.map(\.startMs))
        let bad = AppleFoundationModelsRunner(generator: Fixture(json: #"[{"number":1,"english":"花","romaji":"Hana"}]"#))
        await #expect(throws: AppleTextError.invalidOutput) { try await bad.draft(payload) }
    }

    private func scripted(_ json: String) -> AppleFoundationModelsRunner {
        AppleFoundationModelsRunner(generator: Fixture(json: json, checkTranslation: false))
    }

    @Test @MainActor func onDemandText() async throws {
        let polish = LinePolishRunRequest(target: .apple, sourceLanguage: "jpn", currentMasterText: "Hi",
            candidates: [], originalCC: "はい", romaji: "hai", aiTranslation: "", prevContext: [], nextContext: [],
            glossary: [], toneHint: nil, maxRateLimitWaitSeconds: 0, launchConfiguration: nil)
        let result = try await scripted(#"["Yes","Sure","Okay"]"#).polish(polish)
        #expect(result.suggestions.map(\.text) == ["Yes", "Sure", "Okay"])
        await #expect(throws: AppleTextError.invalidOutput) {
            try await scripted(#"["Yes","はい"]"#).polish(polish)
        }
        let glossary = WorkerExtractGlossaryPayload(engine: "appleFoundationModels", model: "SystemLanguageModel",
            cues: [.init(id: "a", startMs: 120, endMs: 300, text: "Hi, Hana!")])
        let names = try await scripted(#"[{"name":"Hana","category":"Name","reading":"Hana"}]"#).glossary(glossary)
        #expect(names.candidates.first?.sampleTimestampsMs == [120])
        let chapters = ChapterGenerationRunRequest(target: .apple, mode: .generateNew, sourceLanguage: "jpn",
            honorificsPolicy: "keep", episodeTitle: "", durationMs: 90_000, sceneCutMs: [42_000], launchConfiguration: nil)
        let overview = scripted(#"[{"boundary":1,"title":"Part A","unsure":false,"reason":""},{"boundary":2,"title":"Part B","unsure":true,"reason":"Possible cut"}]"#)
        let output = try await overview.chapters(chapters)
        #expect(output.chapters.map(\.startMs) == [0, 42_000])
        #expect(output.chapters.last?.isUnsure == true)
    }

    @Test @MainActor func stageCaches() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = StageCacheManager(rootDirectory: root)
        let job = UUID()
        let preset = ShowPresetSnapshot(sourceLanguage: "jpn", bottomZone: .defaultBottomZone, hasTopZone: false,
            topZone: .defaultTopZone, exclusionMasks: [], styleSampleFilenames: [], timingRules: .default,
            glossaryEntries: [.init(term: "花", readingOrAlias: "Hana")])
        let segment = CachedSTTSegment(startMs: 100, endMs: 200, language: "ja-JP", text: "花")
        let enrichment = Stage25RunRequest(jobUID: job, sttSegments: [segment], preset: preset, honorificsPolicy: .keep,
            engines: native, resolvedBaseURL: nil, fallbackEngine: nil, fallbackModel: nil, fallbackBaseURL: nil,
            launchConfiguration: nil, cacheRootDirectory: root, stage25Fingerprint: "native", mockBatchResponses: nil)
        let checkpoint = AppleBatchCheckpoint("native")
        let runner = AppleFoundationModelsRunner(
            generator: Fixture(json: #"[{"number":1,"english":"Hana","romaji":"Hana"}]"#), checkpoint: checkpoint)
        let output = try await runner.enrich(enrichment) { update in
            #expect(update.completion?.completed == 1 && update.completion?.seconds == 0)
        }
        // The only batch has already been checkpointed. A second generation would fail.
        let resumed = AppleFoundationModelsRunner(generator: Fixture(json: "invalid"), checkpoint: checkpoint)
        let replay = try await resumed.enrich(enrichment) { _ in }
        #expect(replay.segments == output.segments)
        #expect(output.segments.first?.id == segment.id)
        #expect(cache.loadStage25Enrichment(jobUID: job) == output.segments)
        let qa = Stage35RunRequest(jobUID: job, cues: [.init(id: "one", index: 1, startMs: 100, endMs: 200,
            ocrText: "Anna", sttOriginal: "花")], preset: preset, engines: native, resolvedBaseURL: nil, fallbackEngine: nil,
            fallbackModel: nil, fallbackBaseURL: nil, launchConfiguration: nil, cacheRootDirectory: root,
            stage35Fingerprint: "qa", mockBatchResponses: nil)
        let audit = try await scripted(#"[{"number":1,"revision":"Hana","reason":"Name"}]"#).audit(qa) { _ in }
        #expect(audit.suggestions.first?.originalEnglish == "Anna")
        #expect(audit.suggestions.first?.suggestedRevision == "Hana")
        await #expect(throws: AppleTextError.invalidOutput) {
            try await scripted(#"[{"number":2,"revision":"Hana","reason":"Name"}]"#).audit(qa) { _ in }
        }
        #expect(cache.loadStage35QA(jobUID: job) == audit.suggestions)
    }

    @Test func fingerprints() {
        let preset = ShowPresetSnapshot(sourceLanguage: "jpn", bottomZone: .defaultBottomZone,
            hasTopZone: false, topZone: .defaultTopZone, exclusionMasks: [], styleSampleFilenames: [],
            timingRules: .default, glossaryEntries: [])
        var inputs = StageCacheInputs(sourcePath: "episode", videoWidth: 100, videoHeight: 100, durationSeconds: 10,
                                      selectedAudioTrackIndex: 0, preset: preset, engines: native)
        let apple = StageCacheManager.computeFingerprints(inputs: inputs)
        for provider in [Stage15STTEngine.mlxWhisper, .cloudSTT] {
            inputs.engines.stage15Engine = provider
            let other = StageCacheManager.computeFingerprints(inputs: inputs)
            #expect(other.stage1 == apple.stage1)
            #expect(other.stage15 != apple.stage15 && other.stage2 != apple.stage2)
            #expect(other.stage25 != apple.stage25 && other.stage35 != apple.stage35)
        }
        inputs.engines = native.forEpisode(languageOverride: "eng")
        #expect(StageCacheManager.computeFingerprints(inputs: inputs).stage15 != apple.stage15)
        inputs.engines = native
        inputs.engines.translatorEngine = .cloudLLM
        let cloud = StageCacheManager.computeFingerprints(inputs: inputs)
        #expect(cloud.stage2 == apple.stage2 && cloud.stage25 != apple.stage25 && cloud.stage35 != apple.stage35)
        inputs.engines = native
        inputs.engines.stage35Engine = .geminiAPI
        let qa = StageCacheManager.computeFingerprints(inputs: inputs)
        #expect(qa.stage25 == apple.stage25 && qa.stage35 != apple.stage35)
    }
}

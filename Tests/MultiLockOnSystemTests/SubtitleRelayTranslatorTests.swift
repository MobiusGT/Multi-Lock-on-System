import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Synchronization
import Testing

@Suite("12-20c Video-Optional Subtitle File & Relay Translator")
struct SubtitleRelayTranslatorTests {

    // MARK: - Deterministic Mock Providers

    private struct SegmentEchoProvider: SubtitleTranslationProviderProtocol {
        let backend: SubtitleTranslationBackend
        let prefix: String

        func translateBatch(_ request: SubtitleTranslationBatchRequest) async throws -> SubtitleTranslationBatchResponse {
            let items = request.items.map { item in
                SubtitleTranslationBatchItemResult(
                    cueID: item.cueID,
                    translatedSegments: item.segments.map { "\(prefix)\($0)" }
                )
            }
            return SubtitleTranslationBatchResponse(items: items, providerLabel: "Mock \(backend.title)")
        }
    }

    private struct StructuredLLMProvider: SubtitleTranslationProviderProtocol {
        let backend: SubtitleTranslationBackend = .mlsAIProvider
        let handler: @Sendable (SubtitleTranslationBatchRequest) -> [SubtitleTranslationBatchItemResult]

        func translateBatch(_ request: SubtitleTranslationBatchRequest) async throws -> SubtitleTranslationBatchResponse {
            SubtitleTranslationBatchResponse(items: handler(request), providerLabel: "Mock MLS AI")
        }
    }

    @MainActor
    private static func makeInMemoryModel() throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let root = FileManager.default.temporaryDirectory.appending(path: "MLS-Tests-\(UUID().uuidString)")
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
    }

    // MARK: - 1. Video-Optional Parsing & All 3 Modes

    @Test("Standalone .ass, .srt, and .vtt parse and translate across Modes 1, 2a, and 2b with zero video attached")
    func videoOptionalAllThreeModes() async throws {
        let srt = """
        1
        00:00:01,000 --> 00:00:03,000
        おはよう、田中先輩。

        2
        00:00:04,000 --> 00:00:06,000
        行こう！
        """
        let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:03.000
        Buenos días, Tanaka.

        00:00:04.000 --> 00:00:06.000
        ¡Vamos!
        """
        let ass = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,36,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Bonjour, Tanaka.
        """

        let ccCues = SubtitleRelayTranslationEngine.parseStandaloneSubtitleContent(srt, formatHint: "srt")
        let foreignVTTCues = SubtitleRelayTranslationEngine.parseStandaloneSubtitleContent(vtt, formatHint: "vtt")
        let foreignASSCues = SubtitleRelayTranslationEngine.parseStandaloneSubtitleContent(ass, formatHint: "ass")
        #expect(ccCues.count == 2)
        #expect(foreignVTTCues.count == 2)
        #expect(foreignASSCues.count == 1)

        // Mode 1: Original-Language CC (Apple On-Device eligible when no glossary/sheet/dual-honorifics)
        let mode1 = try await SubtitleRelayTranslationEngine.translate(
            request: RelayTranslationRequest(
                mode: .originalCC,
                backend: .appleOnDeviceTranslation,
                sourceLanguageCode: "jpn",
                targetLanguage: .english,
                primaryCues: ccCues
            ),
            provider: SegmentEchoProvider(backend: .appleOnDeviceTranslation, prefix: "[EN] ")
        )
        #expect(mode1.items.count == 2)
        #expect(mode1.items[0].translatedText == "[EN] おはよう、田中先輩。")

        // Mode 2a: Direct Relay (preserves foreign cue count and timing)
        let mode2a = try await SubtitleRelayTranslationEngine.translate(
            request: RelayTranslationRequest(
                mode: .directRelay,
                backend: .appleOnDeviceTranslation,
                sourceLanguageCode: "fra",
                targetLanguage: .english,
                primaryCues: foreignASSCues
            ),
            provider: SegmentEchoProvider(backend: .appleOnDeviceTranslation, prefix: "[RELAY] ")
        )
        #expect(mode2a.items.count == 1)
        #expect(mode2a.items[0].startMs == 1_000)
        #expect(mode2a.items[0].endMs == 3_000)
        #expect(mode2a.items[0].translatedText == "[RELAY] Bonjour, Tanaka.")

        // Mode 2b: Transcript-Grounded Relay (MLS AI Provider)
        let mode2b = try await SubtitleRelayTranslationEngine.translate(
            request: RelayTranslationRequest(
                mode: .transcriptGroundedRelay,
                backend: .mlsAIProvider,
                sourceLanguageCode: "spa",
                targetLanguage: .english,
                primaryCues: foreignVTTCues,
                transcriptCues: ccCues
            ),
            provider: StructuredLLMProvider { batch in
                batch.items.map { item in
                    SubtitleTranslationBatchItemResult(
                        cueID: item.cueID,
                        translatedTokenizedText: item.index == 1 ? "Good morning, Tanaka." : "Let's go!",
                        divergenceFlags: item.index == 1
                            ? [.honorificsOrRegisterShift("Foreign subtitle omitted -senpai from transcript.")]
                            : []
                    )
                }
            }
        )
        #expect(mode2b.items.count == 2)
        #expect(mode2b.items[0].overlappingTranscriptLines == ["おはよう、田中先輩。"])
        #expect(mode2b.divergenceCount == 1)
        #expect(mode2b.items[0].divergenceFlags.first?.kind == .honorificsOrRegisterShift)
    }

    // MARK: - 2. Timing Anchor & Overlap Grounding

    @Test("Mode 2b Keep Foreign Timing preserves exact foreign count/timestamps and detects omissions & additions")
    func mode2bKeepForeignTimingAndOmissionDetection() async throws {
        let foreignCues = [
            RelaySourceCue(index: 1, startMs: 1_000, endMs: 3_000, rawText: "Buenos días."),
            RelaySourceCue(index: 2, startMs: 10_000, endMs: 12_000, rawText: "Linea extra."),
        ]
        let transcriptCues = [
            RelaySourceCue(index: 1, startMs: 1_100, endMs: 2_900, rawText: "おはよう。"),
            // Unmatched speech interval omitted in the foreign subtitle file:
            RelaySourceCue(index: 2, startMs: 5_000, endMs: 7_000, rawText: "待ってくれ！"),
        ]

        let result = try await SubtitleRelayTranslationEngine.translate(
            request: RelayTranslationRequest(
                mode: .transcriptGroundedRelay,
                backend: .mlsAIProvider,
                sourceLanguageCode: "spa",
                targetLanguage: .english,
                timingAnchor: .keepForeignSubTiming,
                primaryCues: foreignCues,
                transcriptCues: transcriptCues
            ),
            provider: StructuredLLMProvider { batch in
                batch.items.map { item in
                    SubtitleTranslationBatchItemResult(
                        cueID: item.cueID,
                        translatedTokenizedText: "EN:\(item.tokenizedText)",
                        divergenceFlags: item.index == 1
                            ? [.meaningDivergence("Check phrasing nuance.")]
                            : []
                    )
                }
            }
        )

        // Exact foreign cue count and timestamps preserved.
        #expect(result.items.count == 2)
        #expect(result.items[0].startMs == 1_000)
        #expect(result.items[0].endMs == 3_000)
        #expect(result.items[1].startMs == 10_000)
        #expect(result.items[1].endMs == 12_000)

        // First cue grounded to overlapping transcript; omitted transcript surfaced clearly.
        #expect(result.items[0].overlappingTranscriptLines == ["おはよう。"])
        #expect(result.omittedTranscriptIntervals.count == 1)
        #expect(result.omittedTranscriptIntervals[0].transcriptText == "待ってくれ！")
        #expect(result.items.flatMap(\.divergenceFlags).contains { $0.kind == .omittedFromForeign })
        #expect(result.items[1].divergenceFlags.contains { $0.kind == .addedInForeign })
        #expect(result.items[0].divergenceFlags.contains { $0.kind == .meaningDivergence })
    }

    @Test("Mode 2b Anchor to Original Transcript switches output count & timestamps to original CC")
    func mode2bAnchorToOriginalTranscript() async throws {
        let foreignCues = [
            RelaySourceCue(index: 1, startMs: 1_000, endMs: 3_000, rawText: "Hola."),
        ]
        let transcriptCues = [
            RelaySourceCue(index: 1, startMs: 900, endMs: 2_800, rawText: "やあ。"),
            RelaySourceCue(index: 2, startMs: 4_500, endMs: 6_200, rawText: "大丈夫？"),
        ]

        let result = try await SubtitleRelayTranslationEngine.translate(
            request: RelayTranslationRequest(
                mode: .transcriptGroundedRelay,
                backend: .mlsAIProvider,
                sourceLanguageCode: "spa",
                targetLanguage: .english,
                timingAnchor: .anchorToOriginalTranscript,
                primaryCues: foreignCues,
                transcriptCues: transcriptCues
            ),
            provider: StructuredLLMProvider { batch in
                batch.items.map { item in
                    SubtitleTranslationBatchItemResult(
                        cueID: item.cueID,
                        translatedTokenizedText: item.index == 1 ? "Hey." : "Are you okay?"
                    )
                }
            }
        )

        #expect(result.timingAnchor == .anchorToOriginalTranscript)
        #expect(result.items.count == 2)
        #expect(result.items[0].startMs == 900)
        #expect(result.items[0].endMs == 2_800)
        #expect(result.items[0].referenceForeignLines == ["Hola."])
        #expect(result.items[1].startMs == 4_500)
        #expect(result.items[1].endMs == 6_200)
        #expect(result.items[1].divergenceFlags.contains { $0.kind == .omittedFromForeign })
    }

    // MARK: - 3. Backend Eligibility Rules & Context Prompts

    @Test("Apple On-Device Translation is allowed for Modes 1 & 2a only and gated out for Mode 2b, glossary, Character Sheet, and Dual eng/enm")
    func backendEligibilityGating() async throws {
        let mode1OK = SubtitleRelayTranslationEngine.evaluateBackendEligibility(
            backend: .appleOnDeviceTranslation,
            mode: .originalCC,
            hasGlossary: false,
            hasCharacterSheet: false,
            dualHonorificsEnabled: false,
            targetLanguage: .english
        )
        #expect(mode1OK.isEligible)

        let mode2aOK = SubtitleRelayTranslationEngine.evaluateBackendEligibility(
            backend: .appleOnDeviceTranslation,
            mode: .directRelay,
            hasGlossary: false,
            hasCharacterSheet: false,
            dualHonorificsEnabled: false,
            targetLanguage: .spanish
        )
        #expect(mode2aOK.isEligible)

        let mode2bBlocked = SubtitleRelayTranslationEngine.evaluateBackendEligibility(
            backend: .appleOnDeviceTranslation,
            mode: .transcriptGroundedRelay,
            hasGlossary: false,
            hasCharacterSheet: false,
            dualHonorificsEnabled: false,
            targetLanguage: .english
        )
        #expect(!mode2bBlocked.isEligible)
        #expect(mode2bBlocked.reason?.contains("Mode 2b") == true)

        let glossaryBlocked = SubtitleRelayTranslationEngine.evaluateBackendEligibility(
            backend: .appleOnDeviceTranslation,
            mode: .originalCC,
            hasGlossary: true,
            hasCharacterSheet: false,
            dualHonorificsEnabled: false,
            targetLanguage: .english
        )
        #expect(!glossaryBlocked.isEligible)

        let sheetBlocked = SubtitleRelayTranslationEngine.evaluateBackendEligibility(
            backend: .appleOnDeviceTranslation,
            mode: .originalCC,
            hasGlossary: false,
            hasCharacterSheet: true,
            dualHonorificsEnabled: false,
            targetLanguage: .english
        )
        #expect(!sheetBlocked.isEligible)

        let dualBlocked = SubtitleRelayTranslationEngine.evaluateBackendEligibility(
            backend: .appleOnDeviceTranslation,
            mode: .originalCC,
            hasGlossary: false,
            hasCharacterSheet: false,
            dualHonorificsEnabled: true,
            targetLanguage: .english
        )
        #expect(!dualBlocked.isEligible)

        // Calling translate with ineligible Apple backend throws cleanly.
        let cue = RelaySourceCue(index: 1, startMs: 0, endMs: 1_000, rawText: "Hola")
        await #expect(throws: SubtitleRelayError.self) {
            _ = try await SubtitleRelayTranslationEngine.translate(
                request: RelayTranslationRequest(
                    mode: .transcriptGroundedRelay,
                    backend: .appleOnDeviceTranslation,
                    primaryCues: [cue],
                    transcriptCues: [cue]
                ),
                provider: SegmentEchoProvider(backend: .appleOnDeviceTranslation, prefix: "")
            )
        }

        // MLS AI provider receives glossary, Character Sheet, and plain-text fallback parses cleanly.
        let yuki = CharacterSheetEntry(canonicalName: "Yuki", speechRegisterAndMannerisms: "Polite student")
        let tanaka = CharacterSheetEntry(canonicalName: "Tanaka")
        let sheet = ShowCharacterSheet(
            characters: [yuki, tanaka],
            relationships: [
                CharacterRelationshipRule(
                    speakerCharacterID: yuki.id,
                    addresseeCharacterID: tanaka.id,
                    preferredAddressForm: "Tanaka-senpai"
                ),
            ]
        )
        let batchReq = SubtitleTranslationBatchRequest(
            mode: .transcriptGroundedRelay,
            sourceLanguageCode: "spa",
            targetLanguage: .english,
            dualHonorificsEnabled: true,
            glossary: [ShowGlossaryEntry(term: "Tanaka", readingOrAlias: "Tanaka", category: "Name")],
            characterSheetContext: CharacterSheetPromptFormatter.translationQAContext(for: sheet),
            items: [
                SubtitleTranslationBatchItem(
                    cueID: cue.cueID,
                    index: 1,
                    startMs: 0,
                    endMs: 1_000,
                    tokenizedText: "Hola Tanaka",
                    segments: ["Hola Tanaka"],
                    overlappingTranscriptLines: ["おはよう田中先輩"]
                ),
            ]
        )
        let prompt = SubtitleRelayPromptBuilder.buildBatchPrompt(for: batchReq)
        #expect(prompt.contains("Tanaka-senpai"))
        #expect(prompt.contains("SHOW GLOSSARY"))
        #expect(prompt.contains("DUAL ENGLISH HONORIFICS"))

        // Graceful plain-text fallback parser test.
        let fallbackParsed = SubtitleRelayResponseParser.parse(
            rawResponse: "1. Hello Tanaka",
            expectedCueIDs: [cue.cueID]
        )
        #expect(fallbackParsed.count == 1)
        #expect(fallbackParsed[0].translatedTokenizedText == "Hello Tanaka")
    }

    // MARK: - 4. ASS-Tag Safety & Dialogue-Only Default

    @Test("ASS override blocks (\\i1, \\an8, \\pos, \\c) and \\N/\\h survive translation verbatim; signs skipped by default")
    func assTagSafetyAndDialogueOnlyDefault() async throws {
        let assScript = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,36,1
        Style: Signs,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,36,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\\an8}Hola {\\i1}mundo{\\i0}\\NBuenos\\hdías {\\c&H00FF00&}amigo{\\c}
        Dialogue: 0,0:00:04.00,0:00:06.00,Signs,,0,0,0,,{\\pos(100,200)}Estación Central
        """
        let cues = SubtitleRelayTranslationEngine.parseStandaloneSubtitleContent(assScript, formatHint: "ass")
        #expect(cues.count == 2)
        #expect(!cues[0].isSignOrTypeset)
        #expect(cues[1].isSignOrTypeset)

        // Default: dialogue-only (`includeSignsAndTypesets == false`), Apple segment translation preserves every tag/escape verbatim.
        let dialogueOnly = try await SubtitleRelayTranslationEngine.translate(
            request: RelayTranslationRequest(
                mode: .directRelay,
                backend: .appleOnDeviceTranslation,
                sourceLanguageCode: "spa",
                targetLanguage: .english,
                includeSignsAndTypesets: false,
                primaryCues: cues
            ),
            provider: SegmentEchoProvider(backend: .appleOnDeviceTranslation, prefix: "T:")
        )
        #expect(dialogueOnly.skippedSignCount == 1)
        #expect(dialogueOnly.items[0].translatedText == "{\\an8}T:Hola {\\i1}T:mundo{\\i0}\\NT:Buenos\\hT:días {\\c&H00FF00&}T:amigo{\\c}")
        #expect(dialogueOnly.items[1].wasSkippedAsSign)
        #expect(dialogueOnly.items[1].translatedText == "{\\pos(100,200)}Estación Central")

        // Opt-in: `includeSignsAndTypesets == true` translates sign text while keeping `\pos(100,200)` verbatim.
        let withSigns = try await SubtitleRelayTranslationEngine.translate(
            request: RelayTranslationRequest(
                mode: .directRelay,
                backend: .appleOnDeviceTranslation,
                sourceLanguageCode: "spa",
                targetLanguage: .english,
                includeSignsAndTypesets: true,
                primaryCues: cues
            ),
            provider: SegmentEchoProvider(backend: .appleOnDeviceTranslation, prefix: "EN:")
        )
        #expect(withSigns.skippedSignCount == 0)
        #expect(!withSigns.items[1].wasSkippedAsSign)
        #expect(withSigns.items[1].translatedText == "{\\pos(100,200)}EN:Estación Central")

        // Tokenized LLM path also preserves markers verbatim.
        let envelope = ASSTagSafeTranslationEnvelope.extract(
            from: "{\\an8\\pos(100,200)}First{\\i1}word{\\i0}\\NSecond\\h{\\c&H00FF00&}line"
        )
        let restored = envelope.reinject(translatedTokenizedText: envelope.tokenizedInnerText.replacingOccurrences(of: "First", with: "Uno"))
        #expect(restored.contains("{\\an8\\pos(100,200)}"))
        #expect(restored.contains("{\\i1}"))
        #expect(restored.contains("{\\i0}"))
        #expect(restored.contains("\\N"))
        #expect(restored.contains("\\h"))
        #expect(restored.contains("{\\c&H00FF00&}"))
    }

    // MARK: - 5. Dual eng/enm & Non-English Auto-Config

    @Test("Dual eng/enm export preserves intentional enm metadata; non-English target sets {lang} tag and resolves spellcheck")
    func dualHonorificsAndNonEnglishExport() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "mls-12-20c-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dualItems = [
            RelayCueDraftItem(
                index: 1,
                startMs: 1_000,
                endMs: 3_200,
                originalCueText: "おはよう、田中先輩。",
                translatedText: "Good morning, Tanaka.",
                honorificsTranslatedText: "Good morning, Tanaka-senpai."
            ),
        ]

        let dualResult = try SubtitleRelayTranslationEngine.exportStandalone(
            items: dualItems,
            mode: .transcriptGroundedRelay,
            targetLanguage: .english,
            dualHonorificsEnabled: true,
            format: .ass,
            stem: "Episode01",
            to: tempDir
        )
        #expect(dualResult.includesHonorificsTrack)
        let filenames = dualResult.exportedURLs.map(\.lastPathComponent).sorted()
        #expect(filenames == ["Episode01.eng.ass", "Episode01.enm.ass"])

        let engContent = try String(contentsOf: tempDir.appending(path: "Episode01.eng.ass"), encoding: .utf8)
        let enmContent = try String(contentsOf: tempDir.appending(path: "Episode01.enm.ass"), encoding: .utf8)
        #expect(engContent.contains("Good morning, Tanaka."))
        #expect(!engContent.contains("Tanaka-senpai"))
        #expect(enmContent.contains("Good morning, Tanaka-senpai."))

        // A protected transcript at the second destination must prevent even the first write.
        let protected = tempDir.appending(path: "Existing.enm.ass")
        try Data("source".utf8).write(to: protected)
        var options = SubtitleExportOptions()
        options.protectedInputURLs = [protected]
        #expect(throws: SubtitleExportError.self) {
            try SubtitleRelayTranslationEngine.exportStandalone(
                items: dualItems, mode: .transcriptGroundedRelay, targetLanguage: .english,
                dualHonorificsEnabled: true, format: .ass, stem: "Existing", to: tempDir, options: options
            )
        }
        #expect(try Data(contentsOf: protected) == Data("source".utf8))
        #expect(!FileManager.default.fileExists(atPath: tempDir.appending(path: "Existing.eng.ass").path))

        // Non-English targets: Spanish, French, Brazilian Portuguese
        let nonEnglishItems = [
            RelayCueDraftItem(
                index: 1,
                startMs: 1_000,
                endMs: 3_000,
                originalCueText: "Good morning.",
                translatedText: "Bom dia."
            ),
        ]
        let ptExport = try SubtitleRelayTranslationEngine.exportStandalone(
            items: nonEnglishItems,
            mode: .originalCC,
            targetLanguage: .portugueseBrazil,
            dualHonorificsEnabled: false,
            format: .srt,
            stem: "Episode01",
            to: tempDir,
            availableSpellcheckLanguages: ["en", "es", "fr", "pt_BR"]
        )
        #expect(!ptExport.includesHonorificsTrack)
        #expect(ptExport.languageTag == "pt-BR")
        #expect(ptExport.exportedURLs.map(\.lastPathComponent) == ["Episode01.pt-BR.srt"])
        #expect(ptExport.resolvedSpellcheckLanguage == "pt_BR")

        #expect(RelayTargetLanguage.spanish.resolvedSpellcheckLanguage(availableLanguages: ["en", "es", "fr"]) == "es")
        #expect(RelayTargetLanguage.french.resolvedSpellcheckLanguage(availableLanguages: ["en", "es", "fr"]) == "fr")
    }

    // MARK: - 6. Checkpoint Diff, Sub Compare Handoff & Atomic ⌘Z Apply

    @Test("Checkpoint Diff apply commits to Extraction Job and Sub Compare as one reversible ⌘Z / ⇧⌘Z step without touching Stage caches")
    @MainActor
    func checkpointDiffAndAtomicUndoApply() throws {
        let model = try Self.makeInMemoryModel()
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        // --- Extraction Job path ---
        let job = ExtractionJob(title: "Ep 01", sourcePath: "", status: .completed)
        model.container.mainContext.insert(job)
        let cue1 = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000, engineAText: "Hola mundo", engineBText: "", editedText: "Hola mundo")
        let cue2 = SubtitleCue(jobUID: job.uid, index: 2, startMs: 4_000, endMs: 6_000, engineAText: "Adiós", engineBText: "", editedText: "Adiós")
        model.container.mainContext.insert(cue1)
        model.container.mainContext.insert(cue2)
        try model.container.mainContext.save()
        model.selectedJobUID = job.uid

        // Seed a Stage 1.5 cache file in a temp cache dir to prove apply never touches Stage 1–3.5 caches.
        let cacheRoot = FileManager.default.temporaryDirectory
            .appending(path: "mls-12-20c-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: cacheRoot) }
        let stageCache = StageCacheManager(rootDirectory: cacheRoot)
        try stageCache.saveStage15STT(
            [CachedSTTSegment(startMs: 1_000, endMs: 3_000, language: "jpn", text: "こんにちは")],
            fingerprint: "fp-stage15-stable",
            jobUID: job.uid
        )

        let jobDrafts = [
            RelayCueDraftItem(cueID: cue1.uid, index: 1, startMs: 1_000, endMs: 3_000, originalCueText: "Hola mundo", translatedText: "Hello world"),
            RelayCueDraftItem(cueID: cue2.uid, index: 2, startMs: 4_000, endMs: 6_000, originalCueText: "Adiós", translatedText: "Goodbye"),
        ]

        // Preview through CheckpointDiffEngine first.
        let existingSnapshots = model.currentCheckpointCues(for: .job(job.uid))
        let diff = SubtitleRelayTranslationEngine.buildCheckpointDiff(
            existingCues: existingSnapshots,
            draftItems: jobDrafts,
            targetKind: .extractionJob
        )
        #expect(diff.summary.textChanged == 2)

        let revisionBefore = model.exportRevision
        undoManager.beginUndoGrouping()
        let appliedJobCount = model.applyRelayTranslationToJob(job.uid, items: jobDrafts, undoManager: undoManager)
        undoManager.endUndoGrouping()

        #expect(appliedJobCount == 2)
        #expect(model.exportRevision != revisionBefore)
        #expect(model.fetchCue(uid: cue1.uid)?.editedText == "Hello world")
        #expect(model.fetchCue(uid: cue2.uid)?.editedText == "Goodbye")

        // Stage 1.5 cache remains completely untouched.
        #expect(stageCache.loadStage15STT(jobUID: job.uid)?.first?.text == "こんにちは")

        // Single atomic ⌘Z undo restores BOTH cues at once.
        #expect(undoManager.canUndo)
        undoManager.undo()
        #expect(model.fetchCue(uid: cue1.uid)?.editedText == "Hola mundo")
        #expect(model.fetchCue(uid: cue2.uid)?.editedText == "Adiós")

        // Single ⇧⌘Z redo reapplies BOTH cues at once.
        #expect(undoManager.canRedo)
        undoManager.redo()
        #expect(model.fetchCue(uid: cue1.uid)?.editedText == "Hello world")
        #expect(model.fetchCue(uid: cue2.uid)?.editedText == "Goodbye")

        // --- Sub Compare handoff & atomic ⌘Z apply ---
        let row1 = SubCompareRow(rowIndex: 1, cells: [:], status: .identical, masterText: "Bonjour", masterStartMs: 1_000, masterEndMs: 2_500)
        let row2 = SubCompareRow(rowIndex: 2, cells: [:], status: .identical, masterText: "Merci", masterStartMs: 3_000, masterEndMs: 4_500)
        model.subCompareSessionTitle = "French Relay Ep 01"
        model.subCompareRows = [row1, row2]
        model.subCompareOriginalCCCues = [
            SubCompareCue(index: 1, startMs: 1_000, endMs: 2_500, text: "こんにちは"),
            SubCompareCue(index: 2, startMs: 3_000, endMs: 4_500, text: "ありがとう"),
        ]
        model.subCompareOriginalCCSourceLabel = "JP CC"
        model.subCompareVideoURL = nil

        model.handoffSubCompareToTranscriptGroundedRelay()
        #expect(model.sidebar == .aiDrafts)
        #expect(model.aiDraftsWorkspaceMode == .translateForeignSubs)
        #expect(model.effectiveRelayMode == .transcriptGroundedRelay)
        #expect(model.relayPrimaryCues.count == 2)
        #expect(model.relayTranscriptCues.count == 2)
        #expect(!model.relayIsTranslating)
        #expect(model.relayDraftItems.isEmpty)

        let subCompareDrafts = [
            RelayCueDraftItem(cueID: row1.id, index: 1, startMs: 1_000, endMs: 2_500, originalCueText: "Bonjour", translatedText: "Hello"),
            RelayCueDraftItem(cueID: row2.id, index: 2, startMs: 3_000, endMs: 4_500, originalCueText: "Merci", translatedText: "Thank you"),
        ]
        let subUndo = UndoManager()
        subUndo.groupsByEvent = false
        subUndo.beginUndoGrouping()
        let appliedSubCount = model.applyRelayTranslationToSubCompare(
            sessionID: model.subCompareSessionID,
            items: subCompareDrafts,
            undoManager: subUndo
        )
        subUndo.endUndoGrouping()

        #expect(appliedSubCount == 2)
        #expect(model.subCompareRows.map(\.masterText) == ["Hello", "Thank you"])

        subUndo.undo()
        #expect(model.subCompareRows.map(\.masterText) == ["Bonjour", "Merci"])

        subUndo.redo()
        #expect(model.subCompareRows.map(\.masterText) == ["Hello", "Thank you"])
    }

    @Test("Sidebar preserves 9 tabs and ⌘K opens the palette")
    func architectureInvariantsPreserved() {
        #expect(SidebarItem.allCases.count == 9)
        #expect(KeyboardShortcutsCatalog.allEntries.filter { $0.keyComboText == "⌘K" }.map(\.id) == ["view.command-palette"])
    }
    @Test("A2-40 superseded and cancelled Relay file imports cannot publish")
    @MainActor func suspendedImport() async throws {
        let model = try Self.makeInMemoryModel()
        let url = FileManager.default.temporaryDirectory.appending(path: "A.srt")
        let a = RelaySourceCue(index: 1, startMs: 1, endMs: 500, rawText: "A")
        let b = RelaySourceCue(index: 2, startMs: 1, endMs: 500, rawText: "B")
        for transcript in [false, true] {
            let gate = TestSuspension()
            model.startRelayImport(url, transcript: transcript) { _ in await gate.suspend(); return [a] }
            let first = try #require(model.relayImportTask)
            await gate.started()
            model.startRelayImport(url, transcript: transcript) { _ in [b] }
            await model.relayImportTask?.value
            await gate.resume()
            await first.value
            #expect((transcript ? model.relayTranscriptCues : model.relayPrimaryCues) == [b])
            #expect((transcript ? model.relayTranscriptInputURLs : model.relayPrimaryInputURLs) == [url])
        }
    }

    @Test("A2-29 malformed marker order, count and raw line breaks retain the complete source")
    func malformedMarkers() {
        let source = "{\\an8}a\\Nb\\Nc{\\i1}d{\\i0}"
        let envelope = ASSTagSafeTranslationEnvelope.extract(from: source)
        for response in ["x⟪ASS_0⟫⟪ASS_0⟫y⟪ASS_1⟫z⟪ASS_2⟫w", "x⟪ASS_2⟫z⟪ASS_1⟫w⟪ASS_0⟫y",
                         "x⟪ASS_0⟫y⟪ASS_2⟫w", "x\ny", "a⟪ASS_0⟫b⟪ASS_1⟫c⟪ASS_2⟫d⟪ASS_3⟫"] {
            #expect(envelope.reinject(translatedTokenizedText: response) == source)
        }
        #expect(envelope.reinject(translatedTokenizedText: "x⟪ASS_0⟫y⟪ASS_1⟫z⟪ASS_2⟫w") == "{\\an8}x\\Ny\\Nz{\\i1}w{\\i0}")
    }

    @Test("A2-27 prior source progress, result, failure and apply targets cannot leak",
          arguments: [SubtitleTranslationBackend.mlsAIProvider, .appleOnDeviceTranslation])
    @MainActor func staleRelay(_ backend: SubtitleTranslationBackend) async throws {
        let model = try Self.makeInMemoryModel()
        let jobA = ExtractionJob(title: "A", sourcePath: "")
        let jobB = ExtractionJob(title: "B", sourcePath: "")
        model.container.mainContext.insert(jobA)
        model.container.mainContext.insert(jobB)
        try model.container.mainContext.save()
        model.aiDraftsWorkspaceMode = .translateCC
        model.relayUseShowPresetContext = false
        model.relayBackend = backend
        let a = RelaySourceCue(index: 1, startMs: 0, endMs: 900, rawText: "A")
        let b = RelaySourceCue(index: 1, startMs: 0, endMs: 900, rawText: "B")
        model.relayPrimaryCues = [a]
        model.relayTargetApplyScope = .job(jobA.uid)
        let run = model.beginRelayRun()
        #expect(run.request.backend == backend)
        let gate = TestSuspension()
        let callback = Task {
            await gate.suspend()
            model.relayProgress(run, completed: 1, total: 1)
            let item = RelayCueDraftItem(cueID: a.cueID, index: 1, startMs: 0, endMs: 900,
                                         originalCueText: "A", translatedText: "Old translation")
            model.finishRelayTranslation(with: .init(mode: .originalCC, backend: backend, targetLanguage: .english,
                                                     timingAnchor: .keepForeignSubTiming, items: [item]), run: run)
            model.endRelayRun(run, error: CocoaError(.fileReadUnknown))
        }
        await gate.started()
        model.relayPrimaryCues = [b]
        #expect(model.relayRun == nil && !model.relayIsTranslating)
        model.relayTargetApplyScope = .job(jobB.uid)
        let new = model.beginRelayRun()
        await gate.resume()
        await callback.value
        #expect(model.relayPrimaryCues == [b] && model.relayDraftItems.isEmpty)
        #expect(model.relayErrorMessage == nil && model.relayCompletedCues == 0)
        #expect(model.relayRun?.id == new.id && model.resolvedRelayApplyScope == .job(jobB.uid))
        model.relayTranscriptCues = [a]
        #expect(model.relayRun == nil)
        _ = model.beginRelayRun()
        model.aiDraftsWorkspaceMode = .translateForeignSubs
        #expect(model.relayRun == nil)
        _ = model.beginRelayRun()
        model.relayTargetApplyScope = .job(jobA.uid)
        #expect(model.relayRun == nil)
    }

    @Test("A2-30 timing-only Relay edits and inserted evidence survive repeated undo")
    @MainActor func relayHistory() throws {
        let model = try Self.makeInMemoryModel()
        let job = ExtractionJob(title: "Relay", sourcePath: "")
        model.container.mainContext.insert(job)
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 0, endMs: 900,
                              engineAText: "evidence", engineBText: "B", editedText: "Same")
        cue.userApprovedText = true
        cue.hasLowTimingConfidence = true
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()
        let before = CueEditState(cue)
        let added = UUID()
        let items = [
            RelayCueDraftItem(cueID: cue.uid, index: 1, startMs: 20, endMs: 900, originalCueText: "Same", translatedText: "Same"),
            RelayCueDraftItem(cueID: added, index: 2, startMs: 1000, endMs: 2000, actorName: "Lead",
                              originalCueText: "Original", translatedText: "Translated"),
        ]
        let undo = UndoManager()
        model.beforeModelSave = { throw CocoaError(.fileWriteNoPermission) }
        #expect(model.applyRelayTranslationToJob(job.uid, items: items, undoManager: undo) == 0)
        #expect(model.fetchCues(for: job.uid).map(CueEditState.init) == [before])
        #expect(model.extractionErrorMessage != nil && !undo.canUndo)
        model.beforeModelSave = nil
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let count = model.applyRelayTranslationToJob(job.uid, items: items, undoManager: undo)
        undo.endUndoGrouping()
        let after = model.fetchCues(for: job.uid).map(CueEditState.init)
        #expect(count == 2 && cue.userModifiedTiming && !cue.userModifiedText)
        undo.undo()
        #expect(model.fetchCues(for: job.uid).map(CueEditState.init) == [before] && !undo.canUndo)
        undo.redo()
        #expect(model.fetchCues(for: job.uid).map(CueEditState.init) == after)
        #expect(model.fetchCue(uid: added)?.engineAText == "Original")
        undo.undo()
        #expect(model.fetchCues(for: job.uid).map(CueEditState.init) == [before])
    }


    // MARK: - 18e One request for a model that loads every time

    /// Counts requests as a stand-in for a worker process, which loads its model once for each one.
    private final class OneLoadProvider: SubtitleTranslationProviderProtocol {
        let backend: SubtitleTranslationBackend = .mlsAIProvider
        let keepsJobInOneRequest: Bool
        let requests = Mutex<[SubtitleTranslationBatchRequest]>([])

        init(keepsJobInOneRequest: Bool) { self.keepsJobInOneRequest = keepsJobInOneRequest }

        func translateBatch(_ request: SubtitleTranslationBatchRequest) async throws -> SubtitleTranslationBatchResponse {
            requests.withLock { $0.append(request) }
            return SubtitleTranslationBatchResponse(
                items: request.items.map { .init(cueID: $0.cueID, translatedSegments: $0.segments.map { "EN \($0)" }) }, providerLabel: "Mock"
            )
        }

        func translateBatch(
            _ request: SubtitleTranslationBatchRequest, completed: @escaping @Sendable (Int) -> Void
        ) async throws -> SubtitleTranslationBatchResponse {
            if let size = request.batchSize { for done in stride(from: 0, through: request.items.count, by: size) { completed(done) } }
            return try await translateBatch(request)
        }
    }

    @Test("75 cues are one request with three batches for a model on this Mac, and three requests for a server", arguments: [true, false])
    func keepsModelWarm(isLocal: Bool) async throws {
        let cues = (1...75).map { RelaySourceCue(index: $0, startMs: $0 * 1_000, endMs: $0 * 1_000 + 900, rawText: "Line \($0)") }
        let provider = OneLoadProvider(keepsJobInOneRequest: isLocal), progress = Mutex<[Int]>([])
        let result = try await SubtitleRelayTranslationEngine.translate(
            request: RelayTranslationRequest(
                mode: .directRelay, backend: .mlsAIProvider, sourceLanguageCode: "jpn", targetLanguage: .english, primaryCues: cues, batchSize: 25
            ),
            provider: provider
        ) { done, total in
            #expect(total == 75)
            progress.withLock { $0.append(done) }
        }
        #expect(result.items.map(\.translatedText) == cues.map { "EN \($0.rawText)" })
        let requests = provider.requests.withLock { $0 }
        #expect(requests.map(\.items.count) == (isLocal ? [75] : [25, 25, 25]) && requests.allSatisfy { $0.batchSize == 25 })
        #expect(progress.withLock { $0 } == [0, 25, 50, 75])
    }

    @Test("Only a model that the worker loads itself keeps its job in one request")
    func loadsPerRequest() throws {
        #expect(LocalLLMSupport.loadsPerRequest(engine: "localLLM", baseURL: nil) && LocalLLMSupport.loadsPerRequest(engine: "localLLM", baseURL: ""))
        #expect(!LocalLLMSupport.loadsPerRequest(engine: "localLLM", baseURL: "http://127.0.0.1:11434"))
        #expect(!LocalLLMSupport.loadsPerRequest(engine: "cloudLLM", baseURL: nil))
    }
}

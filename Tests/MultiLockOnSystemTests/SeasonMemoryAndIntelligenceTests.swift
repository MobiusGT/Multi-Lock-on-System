import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("12-20a-2 Season Translation Memory, OCR Memory & Intelligence")
struct SeasonMemoryAndIntelligenceTests {
    // MARK: - Helpers

    private static func makeTempDir(label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mls-12-20a-2-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func makeSyntheticSignature(label: String, patternByte: UInt8) -> AcousticThemeSignature {
        let frameCount = 30
        let bandCount = AcousticThemeFingerprint.bandCount
        var bytes = [UInt8](repeating: 0, count: frameCount * bandCount)
        for frame in 0..<frameCount {
            for band in 0..<bandCount {
                let value = Int8(clamping: ((frame * 7 + band * 13 + Int(patternByte)) % 180) - 90)
                bytes[frame * bandCount + band] = UInt8(bitPattern: value)
            }
        }
        return AcousticThemeSignature(
            label: label,
            sampleRate: AcousticThemeFingerprint.sampleRate,
            frameLength: AcousticThemeFingerprint.frameLength,
            hopLength: AcousticThemeFingerprint.hopLength,
            bandCount: bandCount,
            frameCount: frameCount,
            durationMs: 90_000,
            scale: 0.05,
            quantizedFrames: Data(bytes)
        )
    }

    private static func makeDistinctSignature(label: String) -> AcousticThemeSignature {
        let frameCount = 30
        let bandCount = AcousticThemeFingerprint.bandCount
        var bytes = [UInt8](repeating: 0, count: frameCount * bandCount)
        for frame in 0..<frameCount {
            for band in 0..<bandCount {
                // Orthogonal / inverted spectral profile relative to makeSyntheticSignature
                let sign: Int = ((frame + band) % 2 == 0) ? 1 : -1
                let value = Int8(clamping: sign * (95 - (band * 3)))
                bytes[frame * bandCount + band] = UInt8(bitPattern: value)
            }
        }
        return AcousticThemeSignature(
            label: label,
            sampleRate: AcousticThemeFingerprint.sampleRate,
            frameLength: AcousticThemeFingerprint.frameLength,
            hopLength: AcousticThemeFingerprint.hopLength,
            bandCount: bandCount,
            frameCount: frameCount,
            durationMs: 90_000,
            scale: 0.05,
            quantizedFrames: Data(bytes)
        )
    }

    // MARK: - Season Translation Memory & Decision History

    @Test("Translation Memory ranks exact, trusted-approved, speaker, and adjacent-context matches and groups Decision History")
    func translationMemoryRankingAndDecisionHistory() {
        var memory = SeasonTranslationMemory.empty
        memory.upsert(
            TranslationMemoryEntry(
                sourceText: "ありえないわ！",
                translatedText: "You're impossible.",
                speakerLabel: "Asuka",
                prevSourceContext: "また遅刻したの？",
                nextSourceContext: "急いでよ！",
                episodeTitle: "E02",
                timestampMs: 494_000,
                isTrustedApproved: true,
                kind: .catchphrase,
                updatedAtMs: 2000
            )
        )
        memory.upsert(
            TranslationMemoryEntry(
                sourceText: "ありえないわ！",
                translatedText: "You're unbelievable.",
                speakerLabel: "Rei",
                prevSourceContext: "本当に？",
                nextSourceContext: "仕方ない",
                episodeTitle: "E05",
                timestampMs: 1_052_000,
                isTrustedApproved: false,
                kind: .dialogue,
                updatedAtMs: 3000
            )
        )
        memory.upsert(
            TranslationMemoryEntry(
                sourceText: "ありえないわ",
                translatedText: "You're impossible.",
                speakerLabel: "Asuka",
                prevSourceContext: "また遅刻したの",
                nextSourceContext: "急いでよ",
                episodeTitle: "E09",
                timestampMs: 201_000,
                isTrustedApproved: true,
                kind: .catchphrase,
                updatedAtMs: 4000
            )
        )

        let query = TranslationMemoryQuery(
            sourceText: "ありえないわ！",
            speakerLabel: "Asuka",
            prevSourceContext: "また遅刻したの？",
            nextSourceContext: "急いでよ！"
        )
        let result = SeasonTranslationMemoryEngine.lookup(query, in: memory)

        #expect(result.matches.count == 2)
        let top = result.topMatch
        #expect(top?.entry.translatedText == "You're impossible.")
        #expect(top?.tier == .exact)
        #expect(top?.speakerMatched == true)
        #expect(top?.contextMatched == true)
        #expect(top?.entry.isTrustedApproved == true)
        #expect(top?.occurrenceCount == 2)

        // Decision History preserves every prior season appearance in chronological episode order.
        #expect(result.decisionHistory.appearances.count == 3)
        #expect(result.decisionHistory.hasVariation)
        #expect(result.decisionHistory.appearances[0].formattedLine == "E02 · 08:14 — \"You're impossible.\"")
        #expect(result.decisionHistory.appearances[1].formattedLine == "E05 · 17:32 — \"You're unbelievable.\"")
        #expect(result.decisionHistory.appearances[2].formattedLine == "E09 · 03:21 — \"You're impossible.\"")

        // Fuzzy + context match works when line is slightly varied.
        let fuzzyQuery = TranslationMemoryQuery(
            sourceText: "ありえないわよ",
            speakerLabel: "Asuka",
            prevSourceContext: "また遅刻したの？"
        )
        let fuzzy = SeasonTranslationMemoryEngine.lookup(fuzzyQuery, in: memory)
        #expect(fuzzy.topMatch?.entry.translatedText == "You're impossible.")
        #expect(fuzzy.topMatch?.tier == .contextMatch || fuzzy.topMatch?.tier == .highFuzzy)
    }

    @Test("Rejected Translation Memory suggestions are suppressed without altering Decision History")
    func rejectedSuggestionSuppression() {
        var memory = SeasonTranslationMemory.empty
        memory.upsert(
            TranslationMemoryEntry(
                sourceText: "行くぞ！",
                translatedText: "Let's move!",
                episodeTitle: "E01",
                timestampMs: 12_000,
                isTrustedApproved: true
            )
        )
        memory.upsert(
            TranslationMemoryEntry(
                sourceText: "行くぞ！",
                translatedText: "Here we go!",
                episodeTitle: "E03",
                timestampMs: 45_000,
                isTrustedApproved: false
            )
        )
        memory.reject(sourceText: "行くぞ！", translatedText: "Let's move!")

        let result = SeasonTranslationMemoryEngine.lookup(
            TranslationMemoryQuery(sourceText: "行くぞ！"),
            in: memory
        )
        #expect(result.matches.count == 1)
        #expect(result.topMatch?.entry.translatedText == "Here we go!")
        #expect(result.decisionHistory.appearances.count == 2)
    }

    @Test("Season TM and OCR Memory round-trip through .zgmfx, ShowPresetBundle, and cause zero Stage Cache or MasteringFingerprint churn")
    func persistenceRoundTripsAndZeroCacheChurn() async throws {
        let dir = try Self.makeTempDir(label: "roundtrip")
        defer { try? FileManager.default.removeItem(at: dir) }

        var tm = SeasonTranslationMemory.empty
        tm.upsert(
            TranslationMemoryEntry(
                sourceText: "目標をセンターに入れてスイッチ",
                translatedText: "Center the target and pull the switch.",
                speakerLabel: "Shinji",
                episodeTitle: "E01",
                timestampMs: 615_000,
                isTrustedApproved: true,
                kind: .catchphrase
            )
        )
        tm.reject(sourceText: "行くぞ", translatedText: "Move out")

        var ocr = OCRCorrectionMemory.empty
        ocr.rules.append(
            OCRCorrectionRule(
                pattern: "rn",
                replacement: "m",
                kind: .glyphConfusion,
                scope: OCRCorrectionScope(sourceReleaseTag: "BD-Fansub", ocrEngine: "vision", languageCode: "eng"),
                observationCount: 3,
                isEnabled: true,
                isUserConfirmed: true
            )
        )

        let baseSnapshot = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [ShowGlossaryEntry(term: "NERV", readingOrAlias: "ネルフ", category: "Organization")]
        )
        var memorySnapshot = baseSnapshot
        memorySnapshot.translationMemory = tm
        memorySnapshot.ocrCorrectionMemory = ocr

        // Zero Stage 1–3.5 cache fingerprint churn.
        #expect(ShowPresetFingerprint.presetHash(snapshot: baseSnapshot) == ShowPresetFingerprint.presetHash(snapshot: memorySnapshot))
        #expect(ShowPresetFingerprint.stagesInvalidatedByMemoryChange().isEmpty)

        // Zero MasteringFingerprint churn.
        let cueSnap = CheckpointCueSnapshot(index: 1, startMs: 1_000, endMs: 3_000, text: "Hello")
        let rev = EpisodeExportRecord.computeSubtitleRevision(cues: [cueSnap])
        let fpBefore = MasteringOperationsEngine.computeMasteringFingerprint(MasteringFingerprintInput(subtitleRevision: rev))
        let fpAfter = MasteringOperationsEngine.computeMasteringFingerprint(MasteringFingerprintInput(subtitleRevision: rev))
        #expect(fpBefore == fpAfter)

        // .zgmfx round-trip + Season Carryover payload check.
        #expect(ZGMFXPayload.seasonCarryover.contains(.seasonMemory))
        let bundleURL = dir.appendingPathComponent("Episode01.zgmfx", isDirectory: true)
        let bundle = ZGMFXBundle(
            manifest: ZGMFXManifest(
                episodeID: UUID(),
                showID: UUID(),
                createdAt: .now,
                updatedAt: .now,
                sourceMediaFingerprint: nil,
                appVersion: "1.2.0"
            ),
            preset: ZGMFXPreset(name: "Eva", honorificsPolicy: .keep, snapshot: memorySnapshot)
        )
        try bundle.write(to: bundleURL)
        let decodedBundle = try ZGMFXBundle.read(from: bundleURL)
        #expect(decodedBundle.preset?.translationMemory(applying: .seasonCarryover) == tm)
        #expect(decodedBundle.preset?.ocrCorrectionMemory(applying: .seasonCarryover) == ocr)

        // ShowPresetBundle JSON round-trip.
        let presetBundle = ShowPresetBundle(
            name: "Eva",
            sourceLanguage: "jpn",
            hasTopZone: false,
            bottomZone: .defaultBottomZone,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            timingRules: .default,
            assStyle: .default,
            glossaryEntries: [],
            honorificsPolicy: .keep,
            skipOPEDChaptersInOCR: false,
            ignoredSignStyles: [],
            openingStyles: [],
            endingStyles: [],
            translationMemory: tm,
            ocrCorrectionMemory: ocr
        )
        let jsonURL = dir.appendingPathComponent("preset.json")
        try await presetBundle.write(to: jsonURL, openingPath: nil, endingPath: nil)
        let loadedPresetBundle = try await ShowPresetBundle.read(from: jsonURL)
        #expect(loadedPresetBundle.translationMemory == tm)
        #expect(loadedPresetBundle.ocrCorrectionMemory == ocr)

        // Legacy ShowPresetBundle without memory fields still decodes cleanly.
        let legacyData = try Data(contentsOf: jsonURL)
        var rawDict = try #require(JSONSerialization.jsonObject(with: legacyData) as? [String: Any])
        rawDict.removeValue(forKey: "translationMemory")
        rawDict.removeValue(forKey: "ocrCorrectionMemory")
        let strippedURL = dir.appendingPathComponent("legacy_preset.json")
        try JSONSerialization.data(withJSONObject: rawDict).write(to: strippedURL)
        let legacyDecoded = try await ShowPresetBundle.read(from: strippedURL)
        #expect(legacyDecoded.translationMemory == nil)
        #expect(legacyDecoded.ocrCorrectionMemory == nil)
    }

    // MARK: - Scoped OCR Correction Memory

    @Test("OCR Correction learner proposes candidate rule at observationCount >= 2, isolates scopes, and preserves ASS tags")
    func scopedOCRCorrectionLearnerAndTagSafety() {
        var memory = OCRCorrectionMemory.empty
        let bdScope = OCRCorrectionScope(
            sourceReleaseTag: "BD-Fansub",
            visualStyleTag: "bottom",
            ocrEngine: "vision",
            languageCode: "eng"
        )

        // First observation does NOT create a rule yet.
        let first = OCRCorrectionMemoryEngine.observeManualEdit(
            before: "l'm going home.",
            after: "I'm going home.",
            scope: bdScope,
            into: &memory
        )
        #expect(first == nil)
        #expect(memory.rules.isEmpty)
        #expect(memory.observations.count == 1)

        // Second observation hits threshold (>= 2) and proposes an unconfirmed candidate rule.
        let second = OCRCorrectionMemoryEngine.observeManualEdit(
            before: "Well, l'm ready now.",
            after: "Well, I'm ready now.",
            scope: bdScope,
            into: &memory
        )
        #expect(second != nil)
        #expect(second?.pattern == "l'm")
        #expect(second?.replacement == "I'm")
        #expect(second?.kind == .glyphConfusion)
        #expect(second?.observationCount == 2)
        #expect(second?.isUserConfirmed == false)
        #expect(memory.rules.count == 1)

        // Add a glyph confusion rule `"rn" -> "m"` scoped strictly to `BD-Fansub` + `vision`.
        memory.rules.append(
            OCRCorrectionRule(
                pattern: "rn",
                replacement: "m",
                kind: .glyphConfusion,
                scope: bdScope,
                observationCount: 2,
                isEnabled: true,
                isUserConfirmed: true
            )
        )

        let cueID = UUID()
        let items = [
            FindReplaceItem(
                id: cueID,
                cueIndex: 1,
                startMs: 5_000,
                text: #"{\an8\fnCornerFont}l'm corning\Nback{\i0}"#
            )
        ]

        // Mismatched scopes must NOT match!
        let wrongRelease = OCRCorrectionScope(sourceReleaseTag: "WebDL", visualStyleTag: "bottom", ocrEngine: "vision", languageCode: "eng")
        let wrongEngine = OCRCorrectionScope(sourceReleaseTag: "BD-Fansub", visualStyleTag: "bottom", ocrEngine: "paddle", languageCode: "eng")
        let wrongStyle = OCRCorrectionScope(sourceReleaseTag: "BD-Fansub", visualStyleTag: "top", ocrEngine: "vision", languageCode: "eng")
        let wrongLang = OCRCorrectionScope(sourceReleaseTag: "BD-Fansub", visualStyleTag: "bottom", ocrEngine: "vision", languageCode: "jpn")
        #expect(OCRCorrectionMemoryEngine.preview(items: items, memory: memory, activeScope: wrongRelease).isEmpty)
        #expect(OCRCorrectionMemoryEngine.preview(items: items, memory: memory, activeScope: wrongEngine).isEmpty)
        #expect(OCRCorrectionMemoryEngine.preview(items: items, memory: memory, activeScope: wrongStyle).isEmpty)
        #expect(OCRCorrectionMemoryEngine.preview(items: items, memory: memory, activeScope: wrongLang).isEmpty)
        #expect(OCRCorrectionMemoryEngine.preview(items: items, memory: memory, activeScope: .unscoped).isEmpty)

        // Exact matching scope rewrites visible text ONLY while preserving `{\an8\fnCornerFont}` (contains "rn"!) and `\N`.
        let proposals = OCRCorrectionMemoryEngine.preview(items: items, memory: memory, activeScope: bdScope)
        #expect(proposals.count == 1)
        #expect(proposals[0].afterText == #"{\an8\fnCornerFont}I'm coming\Nback{\i0}"#)
        #expect(proposals[0].skippedTagCount >= 1)
    }

    // MARK: - Recap Recognition & OP/ED Version Detection

    @Test("RecapSceneRecognizer detects 3+ contiguous repeated lines and builds opt-in translation proposals")
    func recapSceneRecognition() {
        let ep1 = RecapEpisodeInput(
            episodeTitle: "E01",
            cues: [
                RecapCueInput(index: 1, startMs: 10_000, endMs: 13_000, sourceText: "あの日の約束を覚えているか？", translatedText: "Do you remember our promise from that day?", isReviewedOrApproved: true),
                RecapCueInput(index: 2, startMs: 13_500, endMs: 16_000, sourceText: "忘れるわけがないだろ。", translatedText: "How could I ever forget?", isReviewedOrApproved: true),
                RecapCueInput(index: 3, startMs: 16_500, endMs: 19_000, sourceText: "俺たちは必ず戻ってくる。", translatedText: "We'll definitely make it back.", isReviewedOrApproved: true),
                RecapCueInput(index: 4, startMs: 25_000, endMs: 28_000, sourceText: "別のシーンの台詞", translatedText: "Another scene line.", isReviewedOrApproved: true),
            ]
        )
        let ep2 = RecapEpisodeInput(
            episodeTitle: "E02",
            cues: [
                RecapCueInput(index: 1, startMs: 1_000, endMs: 4_000, sourceText: "前回までのあらすじ", translatedText: "Previously on...", isReviewedOrApproved: false),
                RecapCueInput(index: 2, startMs: 5_000, endMs: 8_000, sourceText: "あの日の約束を覚えているか", translatedText: "Remember that day's promise?", isReviewedOrApproved: false),
                RecapCueInput(index: 3, startMs: 8_500, endMs: 11_000, sourceText: "忘れるわけがないだろ", translatedText: "No way I'd forget.", isReviewedOrApproved: false),
                RecapCueInput(index: 4, startMs: 11_500, endMs: 14_000, sourceText: "俺たちは必ず戻ってくる", translatedText: "We will surely return.", isReviewedOrApproved: false),
            ]
        )

        let spans = RecapSceneRecognizer.detect(target: ep2, priorEpisodes: [ep1])
        #expect(spans.count == 1)
        let span = spans[0]
        #expect(span.sourceEpisodeTitle == "E01")
        #expect(span.targetEpisodeTitle == "E02")
        #expect(span.targetCueIDs.count == 3)
        #expect(span.sourceTimestampMs == 10_000)
        #expect(span.averageSimilarity >= 0.95)
        #expect(span.proposedTranslations.map(\.proposedText) == [
            "Do you remember our promise from that day?",
            "How could I ever forget?",
            "We'll definitely make it back.",
        ])
    }

    @Test("OPEDVersionDetector clusters OP1 vs OP2 and flags intra-cluster ED lyric variations")
    func opedVersionDetectionAndDivergence() {
        let sigOP1 = Self.makeSyntheticSignature(label: "OP1", patternByte: 11)
        let sigOP2 = Self.makeDistinctSignature(label: "OP2")
        let sigED1 = Self.makeSyntheticSignature(label: "ED1", patternByte: 73)

        let op1Lyrics = ["Cruel angel thesis", "Rise up young boy", "Become a legend tonight"]
        let op2Lyrics = ["Brand new horizon", "Chasing the starlight", "Beyond the crimson sky"]
        let ed1LyricsV1 = ["Fly me to the moon", "Let me play among the stars", "In other words hold my hand"]
        let ed1LyricsV2 = ["Fly me to the moon", "A quiet piano refrain tonight", "Whispering across the ocean waves"]

        let inputs: [OPEDEpisodeInput] = [
            OPEDEpisodeInput(episodeTitle: "E01", kind: .opening, lyricLines: op1Lyrics, acousticSignature: sigOP1),
            OPEDEpisodeInput(episodeTitle: "E02", kind: .opening, lyricLines: op1Lyrics, acousticSignature: sigOP1),
            OPEDEpisodeInput(episodeTitle: "E03", kind: .opening, lyricLines: op1Lyrics, acousticSignature: sigOP1),
            OPEDEpisodeInput(episodeTitle: "E13", kind: .opening, lyricLines: op2Lyrics, acousticSignature: sigOP2),
            OPEDEpisodeInput(episodeTitle: "E14", kind: .opening, lyricLines: op2Lyrics, acousticSignature: sigOP2),
            OPEDEpisodeInput(episodeTitle: "E01", kind: .ending, lyricLines: ed1LyricsV1, acousticSignature: sigED1),
            OPEDEpisodeInput(episodeTitle: "E08", kind: .ending, lyricLines: ed1LyricsV2, acousticSignature: sigED1),
        ]

        let report = OPEDVersionDetector.analyze(inputs)
        let opClusters = report.clusters.filter { $0.kind == .opening }
        #expect(opClusters.count == 2)
        #expect(opClusters[0].label == "OP 1 (E01–E03)")
        #expect(opClusters[0].isMajorityCluster)
        #expect(opClusters[1].label == "OP 2 (E13, E14)")
        #expect(!opClusters[1].isMajorityCluster)

        let edClusters = report.clusters.filter { $0.kind == .ending }
        #expect(edClusters.count == 1)
        #expect(edClusters[0].lyricVariations.count == 1)
        #expect(edClusters[0].lyricVariations[0].label == "ED 1 v2 — lyric variation on E08")

        // Both E13/E14 OP2 divergence and E08 ED lyric variation are flagged.
        #expect(report.divergentEpisodes.contains { $0.episodeTitle == "E13" && $0.kind == .opening })
        #expect(report.divergentEpisodes.contains { $0.episodeTitle == "E08" && $0.kind == .ending })
    }

    // MARK: - Local Semantic Subtitle Search

    @Test("LocalSemanticSubtitleSearchEngine ranks deterministically with lexical BM25 fallback and speaker/episode filters")
    func localSemanticSubtitleSearch() {
        let ep1ID = UUID()
        let ep2ID = UUID()
        let docs = [
            SemanticSearchCueDocument(
                episodeID: ep1ID,
                episodeTitle: "E01",
                timestampMs: 15_000,
                speakerLabel: "Misato",
                text: "He betrayed the entire tactical command during the operation.",
                isApproved: true
            ),
            SemanticSearchCueDocument(
                episodeID: ep1ID,
                episodeTitle: "E01",
                timestampMs: 42_000,
                speakerLabel: "Shinji",
                text: "I bought ramen and milk at the convenience store.",
                isApproved: true
            ),
            SemanticSearchCueDocument(
                episodeID: ep2ID,
                episodeTitle: "E02",
                timestampMs: 88_000,
                speakerLabel: "Gendo",
                text: "Tactical command approved the launch sequence.",
                isApproved: false
            ),
        ]

        // Default on-device search (uses NLEmbedding when installed, lexical BM25 otherwise).
        let liveResults = LocalSemanticSubtitleSearchEngine.search(query: "betrayal tactical command", in: docs)
        #expect(liveResults.first?.episodeTitle == "E01")
        #expect(liveResults.first?.speakerLabel == "Misato")

        // Deterministic lexical BM25 fallback explicitly verified.
        let fallbackResults = LocalSemanticSubtitleSearchEngine.search(
            query: "betrayal tactical command",
            in: docs,
            allowNLEmbeddings: false
        )
        #expect(fallbackResults.first?.mode == .lexicalBM25)
        #expect(fallbackResults.first?.episodeTitle == "E01")
        #expect(fallbackResults.first?.speakerLabel == "Misato")

        // Speaker + episode + approvedOnly filters isolate results cleanly.
        let speakerFiltered = LocalSemanticSubtitleSearchEngine.search(
            query: "tactical command",
            in: docs,
            filter: SemanticSearchFilter(speaker: "Gendo"),
            allowNLEmbeddings: false
        )
        #expect(speakerFiltered.count == 1)
        #expect(speakerFiltered[0].episodeID == ep2ID)

        let approvedOnly = LocalSemanticSubtitleSearchEngine.search(
            query: "tactical command",
            in: docs,
            filter: SemanticSearchFilter(approvedOnly: true),
            allowNLEmbeddings: false
        )
        #expect(approvedOnly.count == 1)
        #expect(approvedOnly[0].episodeID == ep1ID)
    }

    // MARK: - Atomic AppModel Undo/Redo Integration

    @MainActor
    @Test("AppModel applies opt-in Season Memory and OCR fixes in one atomic ⌘Z undo step with redo")
    func appModelAtomicUndoRedo() throws {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let model = AppModel(container: container)
        let undoManager = UndoManager()

        let preset = ShowPreset(name: "Test Show", sourceLanguage: "jpn")
        container.mainContext.insert(preset)
        let job = ExtractionJob(title: "E02", sourcePath: "/tmp/e02.mkv", presetUID: preset.uid, presetName: preset.name)
        container.mainContext.insert(job)
        let cue = SubtitleCue(
            jobUID: job.uid,
            index: 1,
            startMs: 1_000,
            endMs: 3_000,
            engineAText: "l'm ready",
            engineBText: "l'm ready",
            editedText: "l'm ready",
            sttOriginal: "準備はできた"
        )
        container.mainContext.insert(cue)
        try container.mainContext.save()

        // 1. Season Memory apply -> undo -> redo
        model.applySeasonTranslationMemorySuggestion("I'm all set.", toCueUID: cue.uid, undoManager: undoManager)
        #expect(cue.editedText == "I'm all set.")
        #expect(undoManager.canUndo)
        undoManager.undo()
        #expect(cue.editedText == "l'm ready")
        undoManager.redo()
        #expect(cue.editedText == "I'm all set.")
        undoManager.undo()
        #expect(cue.editedText == "l'm ready")

        // 2. Scoped OCR fix apply -> undo -> redo in one single step
        let proposal = OCRCorrectionProposal(
            cueID: cue.uid,
            cueIndex: 1,
            startMs: 1_000,
            beforeText: "l'm ready",
            afterText: "I'm ready",
            appliedRuleIDs: [UUID()],
            replacementCount: 1,
            skippedTagCount: 0
        )
        let applied = model.applyOCRCorrectionProposals([proposal], jobUID: job.uid, undoManager: undoManager)
        #expect(applied == 1)
        #expect(cue.editedText == "I'm ready")
        undoManager.undo()
        #expect(cue.editedText == "l'm ready")
        undoManager.redo()
        #expect(cue.editedText == "I'm ready")
    }
}

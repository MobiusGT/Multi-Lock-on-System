import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("StageCacheManager")
struct StageCacheManagerTests {
    private func makeInputs(
        stage2Model: String = "gemini-4-hydrogen",
        glossaryTerms: [String] = ["Lockon Stratos", "Ptolemaios"],
        includeGlossaryInSTTVocabulary: Bool = true
    ) -> StageCacheInputs {
        var config = EngineRegistry.configuration(for: .maxAccuracy)
        config.stage2Model = stage2Model
        config.sttIncludeGlossaryInVocabulary = includeGlossaryInSTTVocabulary
        let preset = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: true,
            topZone: .defaultTopZone,
            exclusionMasks: [ExclusionMask(label: "Mask 1", rect: .defaultExclusionMask)],
            styleSampleFilenames: ["sample_1.png"],
            timingRules: .default,
            glossaryEntries: glossaryTerms.map { ShowGlossaryEntry(term: $0, category: "Name") }
        )
        return StageCacheInputs(
            sourcePath: "/tmp/Episode_01.mkv",
            videoWidth: 1920,
            videoHeight: 1080,
            durationSeconds: 1440.0,
            selectedAudioTrackIndex: 1,
            preset: preset,
            engines: config
        )
    }

    @Test("Changing Stage 2 VLM or Show Glossary invalidates only dependent stages (Stage 1.5 only via STT vocabulary)")
    func dependencyFingerprintInvalidationGraph() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-cache-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let manager = StageCacheManager(rootDirectory: tmpRoot)
        let jobUID = UUID()

        let baseInputs = makeInputs()
        let baseFP = StageCacheManager.computeFingerprints(inputs: baseInputs)

        // Populate all 5 stage caches on disk
        try manager.saveStage1Cues(
            [CachedStage1Cue(index: 1, startMs: 1000, endMs: 3000, rawText: "All relays online.")],
            fingerprint: baseFP.stage1,
            jobUID: jobUID
        )
        try manager.saveStage15STT(
            [CachedSTTSegment(startMs: 950, endMs: 3100, language: "jpn", text: "全リレー、オンライン。")],
            fingerprint: baseFP.stage15,
            jobUID: jobUID
        )
        try manager.saveJSONArtifact(["ok"], for: .stage2VisionOCR, itemCount: 1, fingerprint: baseFP.stage2, jobUID: jobUID)
        try manager.saveJSONArtifact(["ok"], for: .stage25Enrichment, itemCount: 1, fingerprint: baseFP.stage25, jobUID: jobUID)
        try manager.saveJSONArtifact(["ok"], for: .stage35TranslationQA, itemCount: 1, fingerprint: baseFP.stage35, jobUID: jobUID)

        let initialStates = manager.evaluateStates(jobUID: jobUID, inputs: baseInputs)
        for stage in PipelineStage.allCases {
            #expect(initialStates[stage] == .cached)
        }

        // 1. Change Stage 2 VLM -> Stage 2 and 3.5 become Stale; Stage 1, 1.5, and 2.5 remain Cached!
        let vlmChangedInputs = makeInputs(stage2Model: "gemini-4-neon")
        let vlmStates = manager.evaluateStates(jobUID: jobUID, inputs: vlmChangedInputs)
        #expect(vlmStates[.stage1CueDetection] == .cached)
        #expect(vlmStates[.stage15AudioSTT] == .cached)
        #expect(vlmStates[.stage2VisionOCR] == .stale)
        #expect(vlmStates[.stage25Enrichment] == .cached)
        #expect(vlmStates[.stage35TranslationQA] == .stale)

        // 2. Edit Show Glossary -> Stage 2, 2.5, and 3.5 become Stale. Stage 1.5 is Stale too because Max Accuracy
        // (gemini-transcribe-1) feeds Show Glossary terms into its STT custom vocabulary by default (S-050).
        let glossaryTerms = ["Lockon Stratos", "Ptolemaios", "Celestial Being"]
        let glossaryChangedInputs = makeInputs(glossaryTerms: glossaryTerms)
        let glossaryStates = manager.evaluateStates(jobUID: jobUID, inputs: glossaryChangedInputs)
        #expect(glossaryStates[.stage1CueDetection] == .cached)
        #expect(glossaryStates[.stage15AudioSTT] == .stale)
        #expect(glossaryStates[.stage2VisionOCR] == .stale)
        #expect(glossaryStates[.stage25Enrichment] == .stale)
        #expect(glossaryStates[.stage35TranslationQA] == .stale)

        // 3. With Show Glossary kept out of STT vocabulary, a glossary edit leaves Stage 1 and 1.5 valid.
        let noVocabBase = StageCacheManager.computeFingerprints(inputs: makeInputs(includeGlossaryInSTTVocabulary: false))
        let noVocabEdited = StageCacheManager.computeFingerprints(
            inputs: makeInputs(glossaryTerms: glossaryTerms, includeGlossaryInSTTVocabulary: false)
        )
        #expect(noVocabEdited.stage1 == noVocabBase.stage1)
        #expect(noVocabEdited.stage15 == noVocabBase.stage15)
        #expect(noVocabEdited.stage2 != noVocabBase.stage2)
    }

    @Test("Reopening a job reloads cached stage1/cues.json and stage15/stt.json cleanly without ffmpeg")
    func reloadCachedArtifactsAcrossReopen() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-cache-reload-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let jobUID = UUID()
        let inputs = makeInputs()
        let fp = StageCacheManager.computeFingerprints(inputs: inputs)

        let writer = StageCacheManager(rootDirectory: tmpRoot)
        let savedCues = [
            CachedStage1Cue(
                index: 1,
                startMs: 12_400,
                endMs: 15_850,
                zone: .bottom,
                rawText: "All targeting relays are online.",
                cropFilename: "cue_0001.png",
                effectiveCropRect: .defaultBottomZone,
                wasAutoExpanded: false
            ),
            CachedStage1Cue(
                index: 2,
                startMs: 18_120,
                endMs: 21_400,
                zone: .top,
                rawText: "ORBITAL RELAY — SECTOR 07",
                cropFilename: "cue_0002.png",
                effectiveCropRect: .defaultTopZone,
                wasAutoExpanded: true,
                clippedEdges: ["top"]
            ),
        ]
        let savedSegments = [
            CachedSTTSegment(startMs: 12_300, endMs: 15_900, language: "jpn", text: "全照準リレー、オンライン。"),
        ]
        try writer.saveStage1Cues(savedCues, fingerprint: fp.stage1, jobUID: jobUID)
        try writer.saveStage15STT(savedSegments, fingerprint: fp.stage15, jobUID: jobUID)

        // Fresh manager instance simulates reopening the app/job
        let reader = StageCacheManager(rootDirectory: tmpRoot)
        let states = reader.evaluateStates(jobUID: jobUID, inputs: inputs)
        #expect(states[.stage1CueDetection] == .cached)
        #expect(states[.stage15AudioSTT] == .cached)
        #expect(states[.stage2VisionOCR] == .pending)

        let reloadedCues = try #require(reader.loadStage1Cues(jobUID: jobUID))
        let reloadedSTT = try #require(reader.loadStage15STT(jobUID: jobUID))
        #expect(reloadedCues == savedCues)
        #expect(reloadedSTT == savedSegments)

        // Re-run from Stage 2 invalidates Stage 2 and 3.5 while keeping Stage 1 and 1.5 cached
        let invalidated = try reader.invalidateFrom(.stage2VisionOCR, jobUID: jobUID)
        #expect(invalidated == [.stage2VisionOCR, .stage35TranslationQA])
        let postStates = reader.evaluateStates(jobUID: jobUID, inputs: inputs)
        #expect(postStates[.stage1CueDetection] == .cached)
        #expect(postStates[.stage15AudioSTT] == .cached)
    }
}

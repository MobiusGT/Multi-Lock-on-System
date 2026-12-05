import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("ShowPresetFingerprint")
struct ShowPresetFingerprintTests {
    @Test("Glossary hash is deterministic, order-independent, and sensitive to edits")
    func glossaryHashDeterminismAndSensitivity() {
        let a = ShowGlossaryEntry(term: "Lockon Stratos", readingOrAlias: "ロックオン", category: "Name")
        let b = ShowGlossaryEntry(term: "Ptolemaios", readingOrAlias: "プトレマイオス", category: "Place")

        let h1 = ShowPresetFingerprint.glossaryHash(entries: [a, b])
        let h2 = ShowPresetFingerprint.glossaryHash(entries: [b, a])
        #expect(h1.count == 64)
        #expect(h1 == h2)

        // Adding/editing a term changes hash deterministically.
        var editedB = b
        editedB.term = "Ptolemaios II"
        let h3 = ShowPresetFingerprint.glossaryHash(entries: [a, editedB])
        #expect(h3 != h1)

        // Blank entries are ignored cleanly.
        let blank = ShowGlossaryEntry(term: "   ", readingOrAlias: "", category: "Term")
        #expect(ShowPresetFingerprint.glossaryHash(entries: [a, b, blank]) == h1)
    }

    @Test("Preset hash reflects zones, masks, style samples, language, timing rules, and glossary")
    func presetHashReflectsEverySemanticField() {
        let base = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: true,
            topZone: .defaultTopZone,
            exclusionMasks: [ExclusionMask(label: "Mask 1", rect: .defaultExclusionMask)],
            styleSampleFilenames: ["sample_1.png", "sample_2.png"],
            timingRules: .default,
            glossaryEntries: [ShowGlossaryEntry(term: "Veda", category: "Term")]
        )

        let baseHash = ShowPresetFingerprint.presetHash(snapshot: base)
        #expect(baseHash.count == 64)

        // Order-independent on styleSampleFilenames and ISO language alias normalization ("ja" == "jpn").
        var equivalent = base
        equivalent.sourceLanguage = "ja"
        equivalent.styleSampleFilenames = ["sample_2.png", "sample_1.png"]
        #expect(ShowPresetFingerprint.presetHash(snapshot: equivalent) == baseHash)

        // Modifying timing rules changes preset hash.
        var timingChanged = base
        timingChanged.timingRules.minDisplayDurationMs = 1000
        #expect(ShowPresetFingerprint.presetHash(snapshot: timingChanged) != baseHash)

        // Toggling Top Zone changes preset hash.
        var topChanged = base
        topChanged.hasTopZone = false
        #expect(ShowPresetFingerprint.presetHash(snapshot: topChanged) != baseHash)

        // Changing glossary changes preset hash.
        var glossaryChanged = base
        glossaryChanged.glossaryEntries.append(ShowGlossaryEntry(term: "GN Drive", category: "Term"))
        #expect(ShowPresetFingerprint.presetHash(snapshot: glossaryChanged) != baseHash)
    }

    @Test("Glossary invalidation targets Stage 2, 2.5, and 3.5 while keeping Stage 1 and 1.5 valid")
    func glossaryInvalidationStages() {
        let invalidated = Set(ShowPresetFingerprint.stagesInvalidatedByGlossaryChange())
        #expect(invalidated == [.stage2VisionOCR, .stage25Enrichment, .stage35TranslationQA])
        #expect(!invalidated.contains(.stage1CueDetection))
        #expect(!invalidated.contains(.stage15AudioSTT))
    }
}

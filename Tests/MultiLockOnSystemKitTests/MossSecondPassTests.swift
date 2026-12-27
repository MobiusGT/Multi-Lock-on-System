import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("S-038 MOSS 2nd-Pass Diarization, Reconciliation Metadata & ASS Actor Export")
struct MossSecondPassTests {
    @Test("EngineConfiguration decodes legacy JSON safely and persists MOSS 2nd-pass settings")
    func engineConfigMossRoundTrip() throws {
        // Legacy JSON missing all S-038 keys must decode cleanly with safe defaults
        let legacyJSON = Data(#"{"stage15Engine":"mlxWhisper","stage15Model":"kotoba-tech/kotoba-whisper-v2.2"}"#.utf8)
        let legacy = try JSONDecoder().decode(EngineConfiguration.self, from: legacyJSON)
        #expect(!legacy.stage15EnableMossSecondPass)
        #expect(legacy.stage15MossExecutionMode == .localSequential)
        #expect(legacy.stage15MossRemoteServerID == nil)
        #expect(legacy.stage15MossReconciliationMode == .autoHeuristics)

        // Full round-trip with Remote LAN + LLM tie-breaker
        var config = EngineConfiguration()
        let lanID = UUID()
        config.stage15EnableMossSecondPass = true
        config.stage15MossExecutionMode = .remoteLAN
        config.stage15MossRemoteServerID = lanID
        config.stage15MossReconciliationMode = .autoPlusLLMTieBreaker

        let encoded = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(EngineConfiguration.self, from: encoded)
        #expect(decoded.stage15EnableMossSecondPass)
        #expect(decoded.stage15MossExecutionMode == .remoteLAN)
        #expect(decoded.stage15MossRemoteServerID == lanID)
        #expect(decoded.stage15MossReconciliationMode == .autoPlusLLMTieBreaker)
    }

    @Test("CachedSTTSegment, CachedEnrichedSTTSegment, and SubCompareRow preserve backward compatibility and MOSS speaker metadata")
    func sttAlignmentAndSubCompareSpeakerPropagation() throws {
        // Legacy stage15/stt.json segment without speaker/reconciliation keys
        let legacySTTJSON = Data(#"{"startMs":500,"endMs":2000,"language":"jpn","text":"発進する。"}"#.utf8)
        let legacySTT = try JSONDecoder().decode(CachedSTTSegment.self, from: legacySTTJSON)
        #expect(legacySTT.speakerLabel == nil)
        #expect(legacySTT.reconciliationSource == nil)

        // Enriched MOSS-reconciled segment propagates through Stage15SubtitleWindowAligner and OriginalCCReferenceHelper
        let enriched = CachedEnrichedSTTSegment(
            startMs: 950,
            endMs: 3100,
            language: "jpn",
            text: "ヴェーダに繋げ！",
            romanized: "Veeda ni tsunage!",
            englishTranslation: "Link to Veda!",
            speakerLabel: "S01",
            primaryDialogueText: "ベーダーに繋げ！",
            mossDialogueText: "ヴェーダに繋げ！",
            reconciliationSource: "moss",
            reconciliationNote: "MOSS preferred (glossary:ヴェーダ)"
        )

        let aligned = (Stage15SubtitleWindowAligner.align(cues: [.init(cueID: "cue", startMs: 1000, endMs: 3000)], enriched: [enriched])["cue"] ?? AlignedSTTContext())
        #expect(aligned.speakerLabel == "S01")
        #expect(aligned.reconciliationSource == "moss")
        #expect(aligned.primaryDialogueText == "ベーダーに繋げ！")
        #expect(aligned.mossDialogueText == "ヴェーダに繋げ！")

        let tooltip = AlignedSTTContext.formatReconciliationTooltip(
            speakerLabel: aligned.speakerLabel,
            reconciliationSource: aligned.reconciliationSource,
            primaryDialogueText: aligned.primaryDialogueText,
            mossDialogueText: aligned.mossDialogueText,
            reconciliationNote: aligned.reconciliationNote
        )
        #expect(tooltip.contains("Speaker S01"))
        #expect(tooltip.contains("Primary: ベーダーに繋げ！"))
        #expect(tooltip.contains("MOSS: ヴェーダに繋げ！"))

        let row = SubCompareRow(
            rowIndex: 1,
            cells: [:],
            status: .identical,
            masterText: "Link to Veda!",
            masterStartMs: 1000,
            masterEndMs: 3000
        )
        let alignedRows = OriginalCCReferenceHelper.alignReferenceLayers(rows: [row], enrichedSegments: [enriched])
        #expect(alignedRows[0].speakerLabel == "S01")
        #expect(alignedRows[0].reconciliationTooltip.contains("MOSS: ヴェーダに繋げ！"))

        // Backward-compatible SubCompareRow decoding
        let rowJSON = try JSONEncoder().encode(alignedRows[0])
        let decodedRow = try JSONDecoder().decode(SubCompareRow.self, from: rowJSON)
        #expect(decodedRow.speakerLabel == "S01")
    }

    @Test("ASSExporter populates Name (Actor) column from speakerLabel without altering Typeset categories or empty speakers")
    func assExporterActorColumn() {
        let cues: [ExportableSubtitleCue] = [
            ExportableSubtitleCue(
                index: 1,
                startMs: 1000,
                endMs: 3000,
                zone: .bottom,
                text: "Link to Veda!",
                speakerLabel: "S01"
            ),
            ExportableSubtitleCue(
                index: 2,
                startMs: 3500,
                endMs: 5500,
                zone: .bottom,
                text: "Copy that.",
                speakerLabel: ""
            ),
            ExportableSubtitleCue(
                index: 3,
                startMs: 6000,
                endMs: 8000,
                zone: .top,
                text: "ORBITAL ELEVATOR",
                isTypeset: true,
                typesetCategory: "sign",
                speakerLabel: "S01"
            ),
        ]

        let ass = ASSExporter.render(cues)
        #expect(ass.contains("Dialogue: 0,0:00:01.00,0:00:03.00,Default,S01,0,0,0,,Link to Veda!"))
        #expect(ass.contains("Dialogue: 0,0:00:03.50,0:00:05.50,Default,,0,0,0,,Copy that."))
        #expect(ass.contains("Dialogue: 1,0:00:06.00,0:00:08.00,Typeset,sign,0,0,0,,{\\an8}ORBITAL ELEVATOR"))
    }
}

import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("S-028 BitmapRoutingPolicy & DVD/VobSub Pipeline Routing")
struct BitmapSubtitleRoutingTests {
    @Test("Standalone VobSub skips video scan, Stage 1.5, 2.5, and 3.5 cleanly while keeping Stage 2 VLM enabled")
    func standaloneVobSubRouting() {
        let engines = EngineConfiguration()
        let plan = BitmapRoutingPolicy.plan(
            sourceKind: .vobSubPair,
            hasCompanionAudioMedia: false,
            enableStage2VLM: true,
            enableAudioCrossCheck: true,
            enableTranslationQA: true,
            engines: engines
        )

        #expect(plan.skipsVideoFrameScan == true)
        #expect(plan.isStandaloneBitmapMode == true)
        #expect(plan.runsStage2VLM == true)
        #expect(plan.runsAudioSTT == false)
        #expect(plan.runsStage25Enrichment == false)
        #expect(plan.runsStage35QA == false)
    }

    @Test("Audio-paired VobSub and VOB+IFO skip video scan while enabling optional Audio STT, Enrichment, and QA")
    func pairedBitmapRouting() {
        let engines = EngineConfiguration()
        let vobSubPaired = BitmapRoutingPolicy.plan(
            sourceKind: .vobSubPair,
            hasCompanionAudioMedia: true,
            enableStage2VLM: true,
            enableAudioCrossCheck: true,
            enableTranslationQA: true,
            engines: engines
        )
        #expect(vobSubPaired.skipsVideoFrameScan == true)
        #expect(vobSubPaired.isStandaloneBitmapMode == false)
        #expect(vobSubPaired.runsAudioSTT == true)
        #expect(vobSubPaired.runsStage25Enrichment == true)
        #expect(vobSubPaired.runsStage35QA == true)

        let vobIfo = BitmapRoutingPolicy.plan(
            sourceKind: .vobIfoSingle,
            hasCompanionAudioMedia: false, // embedded VOB audio is always available
            enableStage2VLM: false,
            enableAudioCrossCheck: true,
            enableTranslationQA: false,
            engines: engines
        )
        #expect(vobIfo.skipsVideoFrameScan == true)
        #expect(vobIfo.runsStage2VLM == false)
        #expect(vobIfo.runsAudioSTT == true)
        #expect(vobIfo.runsStage35QA == false)
    }

    @Test("DVD track selectors auto-pick English subtitle stream and Japanese Show Preset audio track")
    func dvdStreamAutoSelection() {
        let subs = [
            WorkerDVDSubtitleStream(streamID: 0x20, index: 0, language: "jpn", label: "Sub 1 — JPN"),
            WorkerDVDSubtitleStream(streamID: 0x21, index: 1, language: "eng", label: "Sub 2 — ENG"),
            WorkerDVDSubtitleStream(streamID: 0x22, index: 2, language: "fra", label: "Sub 3 — FRA"),
        ]
        let audios = [
            WorkerDVDAudioStream(audioIndex: 0, language: "eng", codec: "AC3", channels: 6, label: "Track 1 — ENG"),
            WorkerDVDAudioStream(audioIndex: 1, language: "jpn", codec: "AC3", channels: 2, label: "Track 2 — JPN"),
        ]

        let bestSub = BitmapRoutingPolicy.recommendedSubtitleStream(in: subs, preferredLanguage: "eng")
        #expect(bestSub?.streamID == 0x21)

        let bestAudio = BitmapRoutingPolicy.recommendedAudioTrackIndex(in: audios, preferredSourceLanguage: "jpn")
        #expect(bestAudio == 1)
    }
}

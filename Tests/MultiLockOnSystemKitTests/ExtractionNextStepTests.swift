import Testing
@testable import MultiLockOnSystemKit

@Suite("Next Step after extraction")
struct ExtractionNextStepTests {
    @Test("Unverified transcript lines lead to STT Compare, with Flagged Review beside it")
    func sttFirst() throws {
        let step = try #require(ExtractionNextStep.recommend(
            .init(cues: 312, sttLines: 300, sttUnverified: 290, sttMismatches: 14, flagged: 9), canOpenTheaterQC: true
        ))
        #expect(step.summary == "Extracted 312 cues • 14 STT mismatches • 9 flagged")
        #expect(step.primary.destination == .sttCompare)
        #expect(step.primary.title == "Review in STT Compare (14)")
        #expect(step.secondary?.destination == .flaggedReview)
        #expect(step.secondary?.title == "Review Flagged Cues (9)")
    }

    @Test("Without mismatches the button counts unverified lines")
    func unverifiedOnly() throws {
        let step = try #require(ExtractionNextStep.recommend(
            .init(cues: 20, sttLines: 20, sttUnverified: 20), canOpenTheaterQC: true
        ))
        #expect(step.summary == "Extracted 20 cues • 20 STT lines unverified • Nothing flagged")
        #expect(step.primary.title == "Review in STT Compare (20)")
        #expect(step.secondary == nil)
    }

    @Test("Without a transcript, or once it is verified, flagged cues lead to Flagged Review", arguments: [0, 12])
    func flaggedNext(sttLines: Int) throws {
        let step = try #require(ExtractionNextStep.recommend(
            .init(cues: 12, sttLines: sttLines, flagged: 3), canOpenTheaterQC: true
        ))
        #expect(step.primary.destination == .flaggedReview)
        #expect(step.secondary == nil)
    }

    @Test("A clean job goes to Theater QC and export, or straight to export while the video is offline")
    func cleanJob() throws {
        let online = try #require(ExtractionNextStep.recommend(.init(cues: 1), canOpenTheaterQC: true))
        #expect(online.summary == "Extracted 1 cue • Nothing flagged")
        #expect(online.primary.destination == .theaterQC)
        #expect(online.secondary?.destination == .export)
        let offline = try #require(ExtractionNextStep.recommend(.init(cues: 1), canOpenTheaterQC: false))
        #expect(offline.primary.destination == .export)
        #expect(offline.secondary == nil)
    }

    @Test("A job without cues has no next step")
    func noCues() {
        #expect(ExtractionNextStep.recommend(.init(), canOpenTheaterQC: true) == nil)
    }
}

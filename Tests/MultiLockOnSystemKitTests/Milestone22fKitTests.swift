import Testing
import MultiLockOnSystemKit

struct Milestone22fKitTests {
    @Test func sweepIsOutwardAndFinePeaksShareOffsets() {
        let plan = ForeignSyncOffsetSweepPlan(currentOffsetMs: 125)
        #expect(plan.coarseOffsetsMs.count == 31)
        #expect(plan.coarseOffsetsMs.prefix(5) == [125, -875, 1_125, -1_875, 2_125])
        #expect(plan.coarseOffsetsMs.suffix(2) == [-14_875, 15_125])
        #expect(plan.fineOffsetsMs(around: [125, 1_125, 125]) == Array(stride(from: -625, through: 1_875, by: 250)))
    }

    @Test(arguments: [Int.min, Int.max])
    func boundsAreClampedAndDeduplicated(input: Int) {
        let plan = ForeignSyncOffsetSweepPlan(currentOffsetMs: input)
        #expect(plan.currentOffsetMs == ForeignReferenceConfig.clampOffset(input))
        #expect(plan.coarseOffsetsMs.count == 16)
        let fine = plan.fineOffsetsMs(around: [input])
        #expect(fine.count == 4)
        for grid in [plan.coarseOffsetsMs, fine] {
            #expect(Set(grid).count == grid.count)
            #expect(grid.allSatisfy { ForeignReferenceConfig.offsetBoundsMs.contains($0) })
        }
    }

    private func candidate(_ offset: Int, _ hits: Int, of total: Int = 10) -> ForeignSyncOffsetCandidate {
        .init(offsetMs: offset, probeResult: .init(probedCount: total, visibleTextCount: hits))
    }

    @Test func rankingUsesHitsThenBlankRatioThenDistanceFromCurrentOffset() {
        let baseline = candidate(2_000, 3).probeResult
        let result = ForeignReferenceGuideEngine.selectBestOffset(
            candidates: [
                candidate(2_000, 3), candidate(2_100, 8, of: 8), candidate(2_250, 9, of: 11),
                candidate(-500, 9), candidate(2_500, 9),
            ],
            currentOffsetMs: 2_000, baseline: baseline
        )
        #expect(result.recommendedOffsetMs == 2_500)
        #expect(result.baselineResult == baseline)
        #expect(result.probeResult.visibleTextCount == 9)
        #expect(result.testedOffsetsCount == 5)
        #expect(result.statusSummary.contains("9 of 10"))
    }

    @Test func noClearMatchKeepsInputAndRequiresMeaningfulGain() {
        func estimate(_ from: Int, _ to: Int) -> ForeignSyncOffsetEstimate {
            ForeignReferenceGuideEngine.selectBestOffset(
                candidates: [candidate(250, to)], currentOffsetMs: 0, baseline: candidate(0, from).probeResult
            )
        }
        for rejected in [estimate(8, 8), estimate(9, 8), estimate(5, 6), estimate(0, 4)] {
            #expect(rejected.recommendedOffsetMs == nil)
            #expect(rejected.statusSummary == "No clear offset found within ±15 s — try Windowed Scan")
        }
        #expect(estimate(3, 5).recommendedOffsetMs == 250)
        #expect(estimate(6, 7).recommendedOffsetMs == 250)
    }

    private var dialogue: [ForeignReferenceDialogueCue] {
        (0..<5).map {
            ForeignReferenceDialogueCue(index: $0, startMs: $0 * 1_000, endMs: $0 * 1_000 + 500, text: "Reference")
        }
    }

    private var found: [CachedStage1Cue] {
        dialogue.map { CachedStage1Cue(index: $0.index, startMs: $0.startMs, endMs: $0.endMs, rawText: "Read") }
    }

    @Test func isolatedGapIgnoresAllNonDialogueDetections() {
        var cues = found
        let gap = cues.remove(at: 2)
        for flag in [\CachedStage1Cue.isSign, \.isNoise, \.isTypeset, \.isTypesetSweepProbe] {
            var other = gap
            other[keyPath: flag] = true
            cues.append(other)
        }
        let foreign = dialogue
        let plan = ForeignReferenceGuideEngine.unmatchedForeignDialogueCues(from: foreign, discoveredCues: cues)
        #expect(plan.cuesToRescue == [foreign[2]])
        #expect(plan.skippedReason == nil)
    }

    @Test func rescueSkipsCompleteOrMisalignedTracksButAllowsExactlyFortyPercent() {
        let foreign = dialogue
        for cues in [found, Array(found.prefix(2)), []] {
            let plan = ForeignReferenceGuideEngine.unmatchedForeignDialogueCues(from: foreign, discoveredCues: cues)
            #expect(plan.cuesToRescue.isEmpty)
            #expect(plan.skippedReason != nil)
        }
        let plan = ForeignReferenceGuideEngine.unmatchedForeignDialogueCues(from: foreign, discoveredCues: Array(found.prefix(3)))
        #expect(plan.cuesToRescue == Array(foreign.suffix(2)))
    }

    @Test func shortCuesAndFractionalOverlapFollowMetadataThresholds() {
        var cues = found
        cues[1].startMs += 425 // 75 of 500 ms is enough
        cues[1].endMs += 425
        cues[2].startMs += 426
        cues[2].endMs += 426
        let foreign = dialogue + [
            .init(index: 5, startMs: 5_000, endMs: 5_079, text: "Flash"),
            .init(index: 6, startMs: 6_000, endMs: 6_080, text: "Short"),
        ]
        let plan = ForeignReferenceGuideEngine.unmatchedForeignDialogueCues(from: foreign, discoveredCues: cues)
        #expect(plan.cuesToRescue == [foreign[2], foreign[6]])
    }
}

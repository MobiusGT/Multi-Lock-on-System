import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("TypesetSweepEngine")
struct TypesetSweepTests {
    @Test("Latin-only script filter keeps English signs and ignores pure CJK/Kana signs")
    func scriptFilterBehavior() {
        #expect(TypesetSweepFilter.passesScriptFilter("SECTOR SEVEN", filter: .latinOnly))
        #expect(TypesetSweepFilter.passesScriptFilter("Episode 01 — Launch", filter: .latinOnly))
        #expect(!TypesetSweepFilter.passesScriptFilter("渋谷駅", filter: .latinOnly))
        #expect(!TypesetSweepFilter.passesScriptFilter("警戒区域", filter: .latinOnly))
        #expect(!TypesetSweepFilter.passesScriptFilter("ひらがな", filter: .latinOnly))
        #expect(!TypesetSweepFilter.passesScriptFilter("...", filter: .latinOnly))

        #expect(TypesetSweepFilter.passesScriptFilter("渋谷駅", filter: .cjkOnly))
        #expect(!TypesetSweepFilter.passesScriptFilter("SECTOR SEVEN", filter: .cjkOnly))

        #expect(TypesetSweepFilter.passesScriptFilter("渋谷駅", filter: .anyScript))
        #expect(TypesetSweepFilter.passesScriptFilter("SECTOR SEVEN", filter: .anyScript))
    }

    @Test("Persistence clusterer drops single-frame flashes and keeps multi-frame signs with padded bounds")
    func clusterDropsSingleFrameFlash() throws {
        let signBox = NormalizedRect(x: 0.12, y: 0.15, width: 0.30, height: 0.08)
        let flashBox = NormalizedRect(x: 0.60, y: 0.40, width: 0.20, height: 0.06)

        let observations: [TypesetBoxObservation] = [
            // Persistent English title card across 3 sweep samples
            TypesetBoxObservation(timestampMs: 1_000, text: "ORBITAL ELEVATOR", confidence: 0.94, boundingBox: signBox),
            TypesetBoxObservation(timestampMs: 2_000, text: "ORBITAL ELEVATOR", confidence: 0.97, boundingBox: signBox),
            TypesetBoxObservation(timestampMs: 3_000, text: "ORBITAL ELEVATOR", confidence: 0.95, boundingBox: signBox),
            // Single-frame flash / false positive
            TypesetBoxObservation(timestampMs: 2_000, text: "NOISE FLASH", confidence: 0.60, boundingBox: flashBox),
        ]

        let candidates = TypesetSweepClusterer.cluster(
            observations: observations,
            stepIntervalMs: 1_000,
            minConsecutiveHits: 2
        )
        #expect(candidates.count == 1)
        let hit = try #require(candidates.first)
        #expect(hit.representativeText == "ORBITAL ELEVATOR")
        #expect(hit.hitCount == 3)
        #expect(hit.startMs == 1_000)
        #expect(hit.startBracketLowMs == 0)
        #expect(hit.endBracketHighMs == 4_000)
        // Padded around raw signBox so Stage 2 gets clean visual margins
        #expect(hit.typesetBounds.x < signBox.x)
        #expect(hit.typesetBounds.y < signBox.y)
        #expect(hit.typesetBounds.width > signBox.width)
        #expect(hit.typesetBounds.height > signBox.height)
    }

    @Test("Deduplicator drops candidates overlapping an already-detected auto-expanded bottom cue")
    func deduplicateOverlappingBottomCue() {
        let existingCue = CachedStage1Cue(
            index: 1,
            startMs: 2_500,
            endMs: 4_200,
            zone: .bottom,
            rawText: "ORBITAL COMMAND LINE ONE\nTARGET LOCK CONFIRMED",
            effectiveCropRect: NormalizedRect(x: 0.08, y: 0.68, width: 0.84, height: 0.24),
            wasAutoExpanded: true
        )
        let dupCandidate = TypesetCandidateCue(
            startMs: 3_000,
            endMs: 4_000,
            startBracketLowMs: 2_000,
            endBracketHighMs: 5_000,
            typesetBounds: NormalizedRect(x: 0.15, y: 0.69, width: 0.70, height: 0.08),
            representativeText: "ORBITAL COMMAND LINE ONE",
            confidence: 0.92,
            hitCount: 2
        )
        let distinctSign = TypesetCandidateCue(
            startMs: 3_000,
            endMs: 4_000,
            startBracketLowMs: 2_000,
            endBracketHighMs: 5_000,
            typesetBounds: NormalizedRect(x: 0.10, y: 0.12, width: 0.35, height: 0.10),
            representativeText: "SECTOR SEVEN",
            confidence: 0.95,
            hitCount: 2
        )

        let kept = TypesetSweepClusterer.deduplicate(
            candidates: [dupCandidate, distinctSign],
            against: [existingCue]
        )
        #expect(kept.count == 1)
        #expect(kept.first?.representativeText == "SECTOR SEVEN")
    }

    @Test("TypesetSweepFFmpeg blacks out Bottom, Top, and Exclusion Masks and scales down to <= 720p")
    func ffmpegFilterGraphConstruction() {
        let dims1080 = TypesetSweepFFmpeg.outputDimensions(codedWidth: 1920, codedHeight: 1080, maxHeight: 720)
        #expect(dims1080.width == 1280)
        #expect(dims1080.height == 720)

        let dims360 = TypesetSweepFFmpeg.outputDimensions(codedWidth: 640, codedHeight: 360, maxHeight: 720)
        #expect(dims360.width == 640)
        #expect(dims360.height == 360)

        let args = TypesetSweepFFmpeg.streamArguments(
            videoPath: "/tmp/ep01.mkv",
            bottomZone: .defaultBottomZone,
            topZone: .defaultTopZone,
            exclusionMasks: [NormalizedRect(x: 0.82, y: 0.02, width: 0.16, height: 0.10)],
            codedWidth: 1920,
            codedHeight: 1080,
            sweepFPS: 1.0
        )
        guard let vfIdx = args.firstIndex(of: "-vf"), vfIdx + 1 < args.count else {
            Issue.record("Missing -vf argument")
            return
        }
        let filterGraph = args[vfIdx + 1]
        #expect(filterGraph.contains("fps=1.000"))
        #expect(filterGraph.components(separatedBy: "drawbox=").count - 1 == 3)
        #expect(filterGraph.contains("color=black@1.0:t=fill"))
        #expect(filterGraph.contains("scale=1280:720"))
    }
}

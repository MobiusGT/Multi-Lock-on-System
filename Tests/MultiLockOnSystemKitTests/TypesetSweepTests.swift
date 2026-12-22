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
        func sign(_ text: String, _ bounds: NormalizedRect) -> DynamicSign {
            DynamicSign(id: UUID(), text: text, confidence: 0.92, bounds: bounds, cropRect: bounds, startMs: 3_000, endMs: 4_000, readings: [])
        }
        let dupCandidate = sign("ORBITAL COMMAND LINE ONE", NormalizedRect(x: 0.15, y: 0.69, width: 0.70, height: 0.08))
        let distinctSign = sign("SECTOR SEVEN", NormalizedRect(x: 0.10, y: 0.12, width: 0.35, height: 0.10))
        // A sign may show the words somebody says at the same moment.
        let spokenSign = sign("TARGET LOCK CONFIRMED", NormalizedRect(x: 0.10, y: 0.32, width: 0.35, height: 0.10))

        let kept = TypesetSweepClusterer.deduplicate(
            candidates: [dupCandidate, distinctSign, spokenSign],
            against: [existingCue]
        )
        #expect(kept.map(\.text) == ["SECTOR SEVEN", "TARGET LOCK CONFIRMED"])
    }

    @Test("TypesetSweepFFmpeg blacks out Exclusion Masks and scales down to <= 720p")
    func ffmpegFilterGraphConstruction() {
        let dims1080 = TypesetSweepFFmpeg.outputDimensions(codedWidth: 1920, codedHeight: 1080, maxHeight: 720)
        #expect(dims1080.width == 1280)
        #expect(dims1080.height == 720)

        let dims360 = TypesetSweepFFmpeg.outputDimensions(codedWidth: 640, codedHeight: 360, maxHeight: 720)
        #expect(dims360.width == 640)
        #expect(dims360.height == 360)

        let args = TypesetSweepFFmpeg.streamArguments(
            videoPath: "/tmp/ep01.mkv",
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
        #expect(filterGraph.components(separatedBy: "drawbox=").count - 1 == 1)
        #expect(filterGraph.contains("color=black@1.0:t=fill"))
        #expect(filterGraph.contains("scale=1280:720"))
    }
}

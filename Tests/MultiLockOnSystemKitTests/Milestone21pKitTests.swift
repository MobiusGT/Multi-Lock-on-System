import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("21p Song alignment")
struct Milestone21pKitTests {
    @Test func contract() throws {
        var payload = WorkerAlignKaraokeSyllablesPayload(
            audioPath: "/tmp/test.wav", startMs: 0, endMs: 1_000, text: "kumo", model: .mmsKaraokeJapanese
        )
        var result = WorkerAlignKaraokeSyllablesResult(model: payload.model, syllables: [])
        func check() throws {
            let data = try WorkerProtocol.encodeNDJSONLine(.alignKaraokeSyllables(payload))
            #expect(try JSONDecoder().decode(WorkerRequest.self, from: data).alignKaraokeSyllables == payload)
            let reply = try JSONEncoder().encode(result)
            #expect(try JSONDecoder().decode(WorkerAlignKaraokeSyllablesResult.self, from: reply) == result)
        }
        try check()
        payload.lines = [.init(id: "l1", startMs: 0, endMs: 1_000, text: "kumo", syllables: ["ku", "mo!"])]
        result.id = "l1"
        result.error = "No match"
        try check()
        #expect(payload.lines?.first?.syllables == ["ku", "mo"])
    }

    @Test(arguments: [399, 400, 401])
    func hold(gap: Int) {
        for linked in [false, true] {
            let held = KaraokeSyllableTiming.holdingLastNote(
                [20, 35], leadCs: 5, lastEndSeconds: Double(2_000 - gap) / 1_000, startMs: 1_000, endMs: 2_000, hasCue: linked
            )
            #expect(held == (linked && gap <= 400 ? [20, 75] : [20, 35]))
        }
    }

    @Test func songs() {
        var p = KaraokePipelineConfiguration()
        for japanese in ["雲", "くも", "クモ", "kumo no naka"] {
            #expect(p.aligner(forSong: [japanese], language: nil) == .mmsKaraokeJapanese)
            #expect(p.aligner(forSong: ["bright clouds", japanese], language: "auto") == .mmsKaraokeJapanese)
            #expect(p.aligner(forSong: [japanese], language: "eng") == .qwen3)
        }
        #expect(p.aligner(forSong: ["bright clouds"], language: "ja") == .qwen3)
        #expect(p.aligner(forSong: ["?!"], language: "und") == .qwen3)
        #expect(p.aligner(forSong: [], language: nil) == .qwen3)
        p.aligner = .qwen3
        #expect(p.aligner(forSong: ["くも"], language: "ja") == .qwen3)
    }

    @Test func openingAndEnding() {
        let cuts = KaraokeSyllableTiming.cuts(for: [24_001...25_000, 12_000...14_000, 0...2_000, 200...500, 1_200_000...1_201_000])
        #expect(cuts == [0...14_000, 24_001...25_000, 1_200_000...1_201_000])
    }
}

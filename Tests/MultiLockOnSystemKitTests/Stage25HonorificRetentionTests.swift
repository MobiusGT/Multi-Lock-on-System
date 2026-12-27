import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("12-9b Stage 2.5 honorific retention through cache and alignment")
struct Stage25HonorificRetentionTests {
    private func span(_ start: Int, _ name: String, _ suffix: String) -> WorkerHonorificSpan {
        WorkerHonorificSpan(
            start: start, end: start + name.unicodeScalars.count + 1 + suffix.count, name: name, suffix: suffix,
            canonicalSuffix: suffix, tier: "standard", action: "strip", source: "lexicon", glossaryName: true
        )
    }

    @Test("Older Stage 2.5 caches decode without honorific fields")
    func legacyCacheDecodes() throws {
        let legacy = #"[{"id":"7D4C2E5A-8E1F-4B5C-9C2A-1F0E6A2B3C4D","startMs":0,"endMs":900,"language":"jpn","text":"こんにちは","englishTranslation":"Hello."}]"#
        let decoded = try JSONDecoder().decode([CachedEnrichedSTTSegment].self, from: Data(legacy.utf8))
        #expect(decoded.first?.englishWithHonorifics == nil)
        #expect(decoded.first?.honorificSpans == nil)
        let aligned = (Stage15SubtitleWindowAligner.align(cues: [.init(cueID: "cue", startMs: 0, endMs: 900)], enriched: decoded)["cue"] ?? AlignedSTTContext())
        #expect(aligned.english == "Hello.")
        #expect(aligned.englishWithHonorifics.isEmpty)
        #expect(aligned.honorificSpans.isEmpty)
    }

    @Test("Honorific evidence round-trips through the cache encoder")
    func cacheRoundTrip() throws {
        let segment = CachedEnrichedSTTSegment(
            startMs: 0, endMs: 900, language: "jpn", text: "ミオさん", englishTranslation: "Mio, wait.",
            englishWithHonorifics: "Mio-san, wait.", honorificSpans: [span(0, "Mio", "san")]
        )
        let decoded = try JSONDecoder().decode(CachedEnrichedSTTSegment.self, from: JSONEncoder().encode(segment))
        #expect(decoded == segment)
    }

    @Test("Joined cue spans shift by the trimmed segments before them and feed the export engine")
    func alignmentShiftsSpans() throws {
        let first = CachedEnrichedSTTSegment(
            startMs: 0, endMs: 1_000, language: "jpn", text: "a", englishTranslation: "  👩🏽‍🚀 Hi, Mio.",
            englishWithHonorifics: "  👩🏽‍🚀 Hi, Mio-chan.", honorificSpans: [span(2 + "👩🏽‍🚀 Hi, ".unicodeScalars.count, "Mio", "chan")]
        )
        let plain = CachedEnrichedSTTSegment(
            startMs: 1_000, endMs: 1_800, language: "jpn", text: "b", englishTranslation: "Let's go."
        )
        let third = CachedEnrichedSTTSegment(
            startMs: 1_800, endMs: 2_600, language: "jpn", text: "c", englishTranslation: "Ren!",
            englishWithHonorifics: "Ren-kun!", honorificSpans: [span(0, "Ren", "kun")]
        )
        let aligned = (Stage15SubtitleWindowAligner.align(cues: [.init(cueID: "cue", startMs: 0, endMs: 2_600)], enriched: [third, plain, first])["cue"] ?? AlignedSTTContext())
        #expect(aligned.english == "👩🏽‍🚀 Hi, Mio. Let's go. Ren!")
        #expect(aligned.englishWithHonorifics == "👩🏽‍🚀 Hi, Mio-chan. Let's go. Ren-kun!")
        let scalars = Array(aligned.englishWithHonorifics.unicodeScalars)
        let covered = aligned.honorificSpans.map { String(String.UnicodeScalarView(scalars[$0.start..<$0.end])) }
        #expect(covered == ["Mio-chan", "Ren-kun"])

        let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 2_600, text: aligned.english)
        let analysis = try HonorificsExportEngine(glossary: [.init(term: "Mio"), .init(term: "Ren")]).analyze([
            HonorificsExportCue(cue, englishWithHonorifics: aligned.englishWithHonorifics,
                                honorificSpans: aligned.honorificSpans),
        ])
        #expect(analysis.hasHonorificVariants)
        #expect(analysis.tracks.map { $0.cues.first?.text } == [aligned.english, aligned.englishWithHonorifics])
    }
}

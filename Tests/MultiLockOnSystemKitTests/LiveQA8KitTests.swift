import Foundation
import MultiLockOnSystemKit
import Testing

/// All lines are written for these tests (CC0).
@Suite("20n-QA8 Speech text stays with its own cue")
struct LiveQA8KitTests {
    private typealias Span = WorkerSubtitleCueSpan
    private typealias Aligner = Stage15SubtitleWindowAligner

    private func withCache(_ work: (StageCacheManager, UUID) throws -> Void) rethrows {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-20nqa8-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try work(StageCacheManager(rootDirectory: root), UUID())
    }

    // MARK: - One cue for each segment

    @Test("A lyric and its translation at the same time keep their own text through Stage 1.5 and Stage 2.5")
    func overlappingCues() {
        let cues = [Span(cueID: "lyric", startMs: 90_000, endMs: 94_000, isMusic: true), Span(cueID: "translation", startMs: 90_050, endMs: 94_100)]
        let heard = [
            CachedSTTSegment(startMs: 90_000, endMs: 94_000, language: "jpn", text: "雲を叩けば", romanized: "kumo o tatakeba", cueID: "lyric"),
            CachedSTTSegment(startMs: 90_050, endMs: 94_100, language: "jpn", text: "空が鳴る", romanized: "sora ga naru", cueID: "translation"),
        ]
        let first = Aligner.align(cues: cues, segments: heard)
        #expect(first.mapValues(\.original) == ["lyric": "雲を叩けば", "translation": "空が鳴る"])

        let enriched = heard.map(CachedEnrichedSTTSegment.init).map { segment in
            var segment = segment
            segment.englishTranslation = segment.cueID == "lyric" ? "Knock on a cloud" : "and the sky rings"
            return segment
        }
        #expect(Aligner.align(cues: cues, enriched: enriched).mapValues(\.english) == ["lyric": "Knock on a cloud", "translation": "and the sky rings"])
        // The cue of a segment is gone: nobody else gets its text.
        #expect(Aligner.align(cues: [cues[0]], enriched: [enriched[1]]).isEmpty)
    }

    @Test("A 22 s segment without a cueID goes to one of the 5 cues it covers, in Stage 1.5 and Stage 2.5")
    func longSegment() {
        let cues = (0..<5).map { Span(cueID: "cue\($0)", startMs: 1_000 + $0 * 4_500, endMs: 1_000 + $0 * 4_500 + ($0 == 2 ? 4_000 : 3_000)) }
        let long = CachedSTTSegment(startMs: 1_000, endMs: 23_000, language: "jpn", text: "五つの台詞が一つになった")
        for tagged in [nil, 0] {
            var segment = long
            segment.windowIndex = tagged
            #expect(Aligner.align(cues: cues, segments: [segment]).mapValues(\.original) == ["cue2": long.text])
            #expect(Aligner.align(cues: cues, enriched: [.init(segment)]).mapValues(\.original) == ["cue2": long.text])
        }
        // An index that belongs to a window at another time is not trusted.
        var moved = long
        moved.windowIndex = 1
        let far = cues + [Span(cueID: "far", startMs: 300_000, endMs: 302_000)]
        #expect(Aligner.align(cues: far, segments: [moved]).keys.sorted() == ["cue2"])
    }

    @Test("Word timestamps split a long segment over its cues, and Stage 2.5 gets pieces with the same IDs each time")
    func wordPieces() {
        let cues = (0..<5).map { Span(cueID: "cue\($0)", startMs: 1_000 + $0 * 4_500, endMs: 4_500 + $0 * 4_500) }
        let words = ["一", "二", "三", "四", "五"].enumerated().map { STTWordTimestamp(word: $1, startMs: 1_200 + $0 * 4_500, endMs: 2_000 + $0 * 4_500) }
        let long = CachedSTTSegment(startMs: 1_000, endMs: 23_000, language: "jpn", text: "一二三四五", words: words)
        let pieces = Aligner.bind([long], to: cues)
        #expect(pieces.map(\.text) == ["一", "二", "三", "四", "五"] && pieces.map(\.cueID) == cues.map(\.cueID))
        #expect(Set(pieces.map(\.id)).count == 5 && Aligner.bind([long], to: cues) == pieces)
        #expect(Aligner.align(cues: cues, enriched: pieces.map(CachedEnrichedSTTSegment.init)).mapValues(\.original).count == 5)
        // Speech that is near no cue stays, without one.
        let alone = CachedSTTSegment(startMs: 60_000, endMs: 61_000, language: "jpn", text: "誰もいない")
        #expect(Aligner.bind([alone], to: cues) == [alone])
    }

    @Test("Old transcripts and enrichments decode, and an enrichment without cues gets them from Stage 1.5 by ID")
    func oldCaches() throws {
        let id = "7D4C2E5A-8E1F-4B5C-9C2A-1F0E6A2B3C4D"
        let old = #"[{"id":"\#(id)","startMs":0,"endMs":900,"language":"jpn","text":"こんにちは"}]"#
        let transcript = try JSONDecoder().decode([CachedSTTSegment].self, from: Data(old.utf8))
        let enriched = try JSONDecoder().decode([CachedEnrichedSTTSegment].self, from: Data(old.utf8))
        #expect(transcript[0].cueID == nil && enriched[0].cueID == nil && enriched[0].windowIndex == nil)
        var tagged = transcript
        (tagged[0].cueID, tagged[0].windowIndex) = ("cue", 4)
        #expect(enriched.joiningCues(of: tagged).map(\.cueID) == ["cue"] && enriched.joiningCues(of: tagged)[0].windowIndex == 4)
        #expect(enriched.joiningCues(of: []) == enriched)
        #expect(try JSONDecoder().decode([CachedEnrichedSTTSegment].self, from: JSONEncoder().encode(enriched.joiningCues(of: tagged)))[0].cueID == "cue")

        // A transcript that was saved without its cues, as every version before this one did.
        try withCache { cache, job in
            try cache.saveStage15STT(tagged, fingerprint: "fp", jobUID: job)
            #expect(cache.loadStage15STT(jobUID: job) == tagged && cache.loadStage15CueSpans(jobUID: job) == nil)
            let status = try #require(cache.stage15TranscriptStatus(jobUID: job, fingerprint: "fp", cueSpans: [Span(cueID: "cue", startMs: 9_000, endMs: 9_900)]))
            #expect(!status.isOutdated && status.changes == nil)
            #expect(cache.stage15TranscriptStatus(jobUID: job, fingerprint: "new", cueSpans: [])?.isOutdated == true)
        }
    }

    // MARK: - Retimed cues

    @Test("Moved, added, split and merged cues count as changed. 50 ms, a deleted cue and a new ID at the same time do not")
    func changes() {
        let stored = [Span(cueID: "a", startMs: 1_000, endMs: 2_000), Span(cueID: "b", startMs: 3_000, endMs: 4_000), Span(cueID: "c", startMs: 5_000, endMs: 6_000)]
        func changed(_ current: [Span]) -> Set<String> { Stage15CueChanges(stored: stored, current: current).changedCueIDs }
        #expect(changed(stored).isEmpty)
        #expect(changed([Span(cueID: "a", startMs: 1_050, endMs: 1_950), stored[1], stored[2]]).isEmpty)
        #expect(changed([Span(cueID: "a", startMs: 1_051, endMs: 2_000), stored[1], stored[2]]) == ["a"])
        #expect(changed([Span(cueID: "a", startMs: 1_000, endMs: 1_949), stored[1], stored[2]]) == ["a"])
        #expect(changed(stored + [Span(cueID: "d", startMs: 7_000, endMs: 8_000)]) == ["d"])
        // Split: the first half keeps the ID. Merged: the first cue reaches to the end of the second.
        #expect(changed([Span(cueID: "a", startMs: 1_000, endMs: 1_500), Span(cueID: "a2", startMs: 1_500, endMs: 2_000), stored[1], stored[2]]) == ["a", "a2"])
        #expect(changed([Span(cueID: "a", startMs: 1_000, endMs: 4_000), stored[2]]) == ["a"])
        #expect(changed([stored[0], stored[2]]).isEmpty)

        // A new Stage 1 run finds the same lines and gives them new IDs.
        let renamed = Stage15CueChanges(stored: stored, current: [Span(cueID: "x", startMs: 1_010, endMs: 2_000), stored[1], stored[2]])
        #expect(renamed.isEmpty && renamed.renamedCueIDs == ["a": "x"])
        #expect(renamed.renaming([CachedSTTSegment(startMs: 1_000, endMs: 2_000, language: "jpn", text: "待って", cueID: "a")]).map(\.cueID) == ["x"])
    }

    @Test("Small moves add up, because a kept cue keeps the span its speech was heard in")
    func smallMovesAddUp() {
        let stored = [Span(cueID: "a", startMs: 1_000, endMs: 2_000), Span(cueID: "b", startMs: 3_000, endMs: 4_000)]
        let first = Stage15CueChanges(stored: stored, current: [Span(cueID: "a", startMs: 1_040, endMs: 2_000), Span(cueID: "b", startMs: 3_500, endMs: 4_000)])
        #expect(first.changedCueIDs == ["b"] && first.updatedCues == [stored[0], Span(cueID: "b", startMs: 3_500, endMs: 4_000)])
        let second = Stage15CueChanges(stored: first.updatedCues, current: [Span(cueID: "a", startMs: 1_080, endMs: 2_000), first.updatedCues[1]])
        #expect(second.changedCueIDs == ["a"])
    }

    @Test("A transcript is outdated after other settings, a stale mark or a moved cue. Its spans belong to one run")
    func status() throws {
        try withCache { cache, job in
            let cues = [Span(cueID: "a", startMs: 1_000, endMs: 2_000)], moved = [Span(cueID: "a", startMs: 1_400, endMs: 2_400)]
            func isOutdated(_ spans: [Span], fingerprint: String = "fp", stale: Bool = false) -> Bool? {
                cache.stage15TranscriptStatus(jobUID: job, fingerprint: fingerprint, cueSpans: spans, isMarkedStale: stale)?.isOutdated
            }
            #expect(isOutdated(cues) == nil && isOutdated(cues, stale: true) == true)
            try cache.saveStage15STT([], fingerprint: "fp", jobUID: job, cueSpans: cues)
            #expect(cache.loadStage15CueSpans(jobUID: job) == cues)
            #expect(isOutdated(cues) == false && isOutdated(moved) == true && isOutdated(cues, fingerprint: "other") == true && isOutdated(cues, stale: true) == true)
            // The next transcript is one of the whole audio.
            try cache.saveStage15STT([], fingerprint: "fp", jobUID: job)
            #expect(cache.loadStage15CueSpans(jobUID: job) == nil && isOutdated(moved) == false)
            // A manifest of another run does not take spans that are not its own.
            try cache.saveStage15STT([], fingerprint: "fp", jobUID: job, cueSpans: cues)
            var manifest = cache.loadManifest(for: job), record = try #require(manifest.record(for: .stage15AudioSTT))
            record.runID = UUID()
            manifest.setRecord(record)
            try cache.saveManifest(manifest)
            #expect(cache.loadStage15CueSpans(jobUID: job) == nil)
        }
    }

    @Test("Karaoke gets nothing of an outdated transcript, and only the unmoved cues of a retimed one")
    func karaokeSegments() throws {
        try withCache { cache, job in
            let cues = [Span(cueID: "a", startMs: 1_000, endMs: 2_000), Span(cueID: "b", startMs: 3_000, endMs: 4_000)]
            let long = CachedSTTSegment(startMs: 1_000, endMs: 23_000, language: "jpn", text: "五つの歌詞が一つになった")
            try cache.saveStage15STT([long], fingerprint: "old", jobUID: job)
            var found = cache.currentStage15Segments(jobUID: job, fingerprint: "new", cueSpans: cues)
            #expect(found.segments.isEmpty && found.isIncomplete)

            let segments = cues.map { CachedSTTSegment(startMs: $0.startMs, endMs: $0.endMs, language: "jpn", text: "歌", cueID: $0.cueID) }
            try cache.saveStage15STT(segments, fingerprint: "new", jobUID: job, cueSpans: cues)
            found = cache.currentStage15Segments(jobUID: job, fingerprint: "new", cueSpans: cues)
            #expect(found.segments == segments && !found.isIncomplete)
            found = cache.currentStage15Segments(jobUID: job, fingerprint: "new", cueSpans: [cues[0], Span(cueID: "b", startMs: 3_300, endMs: 4_300)])
            #expect(found.segments == [segments[0]] && found.isIncomplete)
        }
    }

    @Test("An old payload decodes without the list of cues, and a new one keeps it")
    func payload() throws {
        var payload = WorkerStage15STTPayload(jobID: "job", audioWavPath: "/tmp/a.wav", sourceLanguage: "jpn", engine: "mlxWhisper", model: "m", outputDir: "/tmp")
        #expect(try !String(decoding: JSONEncoder().encode(payload), as: UTF8.self).contains("transcribeCueIDs"))
        payload.transcribeCueIDs = ["b"]
        #expect(try JSONDecoder().decode(WorkerStage15STTPayload.self, from: JSONEncoder().encode(payload)).transcribeCueIDs == ["b"])
    }
}

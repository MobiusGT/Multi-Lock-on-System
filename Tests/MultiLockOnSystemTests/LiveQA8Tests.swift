import AppKit
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing

/// All lines are written for these tests (CC0).
@MainActor
@Suite("20n-QA8 Speech text stays with its own cue, and old transcripts say so", .serialized, .onScreen)
struct LiveQA8Tests {
    private static let title = "This transcript is from an earlier version or other settings"

    /// Everything a re-run must not touch.
    private func subtitles(_ cues: [SubtitleCue]) -> [String] {
        cues.map { "\($0.startMs)|\($0.endMs)|\($0.editedText)|\($0.engineAText)|\($0.cueLocksRawValue)|\($0.isVerified)|\($0.userModifiedText)|\($0.userApprovedText)|\($0.userApprovedTiming)" }
    }

    private func segment(_ cue: SubtitleCue, _ text: String) -> CachedSTTSegment {
        CachedSTTSegment(startMs: cue.startMs, endMs: cue.endMs, language: "jpn", text: text, romanized: "romaji", cueID: cue.uid.uuidString)
    }

    // MARK: - Text and cues

    @Test("A lyric and its translation keep their own speech, and a re-run leaves edits, approvals, locks and times alone")
    func rerunChangesOnlySpeech() throws {
        let studio = try Studio(), model = studio.model, cues = studio.cues
        defer { studio.close() }
        (cues[1].startMs, cues[1].endMs) = (cues[0].startMs + 20, cues[0].endMs + 40)
        cues[0].cueLocks = [.text, .timing]
        (cues[0].isVerified, cues[0].userApprovedText, cues[0].userApprovedTiming) = (true, true, true)
        (cues[1].editedText, cues[1].userModifiedText, cues[1].isVerified) = ("We will never open that gate again tonight", true, true)
        let before = subtitles(cues)

        let heard = [segment(cues[0], "雲を叩けば"), segment(cues[1], "門を開けよう")]
        model.attachStage15(heard, to: studio.job)
        #expect(cues.map(\.sttOriginal) == ["雲を叩けば", "門を開けよう", "", ""])

        var enriched = heard.map(CachedEnrichedSTTSegment.init)
        enriched[0].englishTranslation = "Knock on a cloud"
        enriched[1].englishTranslation = "Quickly open the gate again tonight"
        model.applyStage25Enrichment(enriched, to: studio.job)
        #expect(cues.map(\.sttEnglish) == ["Knock on a cloud", "Quickly open the gate again tonight", "", ""])
        #expect(cues[1].flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue))
        #expect(subtitles(cues) == before)

        // The first cue hears the same again and keeps its translation. The second hears something else.
        model.attachStage15([heard[0], segment(cues[1], "待っていて")], to: studio.job)
        #expect(cues[0].sttEnglish == "Knock on a cloud" && cues[1].sttOriginal == "待っていて" && cues[1].sttEnglish.isEmpty)
        #expect(!cues[1].flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue))
        #expect(subtitles(cues) == before)
    }

    @Test("A 22 s segment of an old transcript lands on one of its 5 cues, with and without Stage 2.5")
    func longSegment() throws {
        let studio = try Studio(), model = studio.model, job = studio.job
        defer { studio.close() }
        let extra = SubtitleCue(jobUID: job.uid, index: 5, startMs: 0, endMs: 0, engineAText: "yoru", engineBText: "", editedText: "yoru")
        studio.container.mainContext.insert(extra)
        let cues = studio.cues + [extra]
        for (place, cue) in cues.enumerated() { (cue.startMs, cue.endMs) = (1_000 + place * 4_500, 4_000 + place * 4_500) }
        let long = CachedSTTSegment(startMs: 1_000, endMs: 23_000, language: "jpn", text: "五つの台詞が一つになった")
        model.attachStage15([long], to: job)
        #expect(cues.count { !$0.sttOriginal.isEmpty } == 1)
        model.applyStage25Enrichment([.init(long)], to: job)
        #expect(cues.count { !$0.sttOriginal.isEmpty } == 1)
    }

    // MARK: - A re-run after retiming

    /// A worker that hears one line for each cue it is asked for, and writes down what it was asked.
    private func worker(in folder: URL) throws -> (launch: WorkerLaunchConfiguration, asked: () throws -> [[String]]) {
        let log = folder.appending(path: "asked.txt"), script = folder.appending(path: "worker.py")
        try """
        import json, sys, uuid
        for raw in sys.stdin:
            request = json.loads(raw)
            stt = request["stage15STT"]
            cues = [c for c in stt["subtitleCues"] if stt.get("transcribeCueIDs") is None or c["cueID"] in stt["transcribeCueIDs"]]
            with open(\(String(reflecting: log.path)), "a") as file:
                file.write(json.dumps([c["cueID"] for c in cues]) + "\\n")
            segments = [{"id": str(uuid.uuid4()), "startMs": c["startMs"], "endMs": c["endMs"], "language": "jpn",
                         "text": "new " + str(c["startMs"]), "cueID": c["cueID"], "windowIndex": i} for i, c in enumerate(cues)]
            print(json.dumps({"protocolVersion": 1, "requestID": request["requestID"], "kind": "result", "command": request["command"],
                "stage15Result": {"segments": segments, "provider": "mlxWhisper", "model": "m", "language": "jpn",
                                  "chunksProcessed": len(segments), "memoryReleased": True}}), flush=True)
        """.write(to: script, atomically: true, encoding: .utf8)
        return (
            WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: [script.path], workingDirectory: folder),
            { try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) } }
        )
    }

    @Test("After retiming, a per-cue engine transcribes the moved cue only, a windowed one all of them, and Stage 2 stays cached")
    func partialRerun() async throws {
        let studio = try Studio(), model = studio.model, job = studio.job, cues = studio.cues, cache = model.stageCache
        defer { studio.close() }
        job.sourcePath = "/tmp/mls-qa8-missing.mkv"
        model.engines.configuration.stage15Engine = .mlxWhisper
        model.engines.configuration.stage15Model = ASRModelCapabilities.qwen3ASRMLXRepoID
        let (launch, asked) = try worker(in: studio.folder)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job))

        func run(keeping: Bool = true, engines: EngineConfiguration? = nil) async throws -> Stage15RunOutcome {
            try await Stage15Runner.run(
                request: Stage15RunRequest(
                    jobUID: job.uid, videoPath: job.sourcePath, selectedAudioTrackIndex: 0, ffmpegPath: nil,
                    preset: model.stageCacheInputs(for: job).preset, engines: engines ?? model.engines.configuration, resolvedBaseURL: nil,
                    fallbackEngine: nil, fallbackModel: nil, fallbackBaseURL: nil, launchConfiguration: launch, cacheRootDirectory: studio.folder,
                    stage15Fingerprint: fingerprints.stage15, subtitleCues: model.transcriptCueSpans(for: job.uid), keepsUnchangedCues: keeping,
                    mockChunkResponses: []
                ),
                processBox: WorkerProcessBox(), onProgress: { _ in }
            )
        }

        let first = try await run(), ids = cues.map(\.uid.uuidString)
        #expect(try asked() == [ids] && first.segments.count == 4)
        try cache.saveJSONArtifact([String](), for: .stage2VisionOCR, itemCount: 0, fingerprint: fingerprints.stage2, jobUID: job.uid)
        try cache.saveStage25Enrichment(first.segments.map(CachedEnrichedSTTSegment.init), fingerprint: fingerprints.stage25, jobUID: job.uid)
        model.attachStage15(first.segments, to: job, transcriptCues: first.transcriptCues)

        // One cue moves and another one only gets a new text.
        cues[2].startMs += 300
        cues[1].editedText = "neko wa warau yo"
        #expect(StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)) == fingerprints)
        let before = subtitles(cues), second = try await run()
        #expect(try asked().last == [ids[2]])
        #expect(second.segments.filter { $0.cueID != ids[2] } == first.segments.filter { $0.cueID != ids[2] })
        #expect(second.segments.count == 4 && cache.loadStage15STT(jobUID: job.uid) == second.segments)
        model.attachStage15(second.segments, to: job, transcriptCues: second.transcriptCues)
        #expect(cues.map(\.sttOriginal) == cues.map { "new \($0.startMs)" } && subtitles(cues) == before)
        let states = cache.evaluateStates(jobUID: job.uid, inputs: model.stageCacheInputs(for: job))
        #expect(states[.stage2VisionOCR] == .cached && states[.stage15AudioSTT] == .cached && states[.stage25Enrichment] == .pending)
        #expect(cache.stage15TranscriptStatus(jobUID: job.uid, fingerprint: fingerprints.stage15, cueSpans: model.transcriptCueSpans(for: job.uid))?.isOutdated == false)

        // A forced re-run, and an engine that hears several cues at once, take them all.
        cues[2].startMs += 300
        _ = try await run(keeping: false)
        #expect(try asked().last == ids)
        cues[2].startMs += 300
        var windowed = model.engines.configuration
        windowed.stage15Model = "mlx-community/whisper-large-v3-turbo"
        _ = try await run(engines: windowed)
        #expect(try asked().last == ids && asked().count == 4)
    }

    @Test("Stage 1.5 reuses the transcript for a text edit and not for a moved cue, and Stage 2.5 gets segments with their cue")
    func preparation() async throws {
        let studio = try Studio(), model = studio.model, job = studio.job, cues = studio.cues
        defer { studio.close() }
        let inputs = model.stageCacheInputs(for: job), fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let heard = cues.map { segment($0, "歌 \($0.index)") }
        try model.stageCache.saveStage15STT(heard, fingerprint: fingerprints.stage15, jobUID: job.uid, cueSpans: model.transcriptCueSpans(for: job.uid))
        // Enriched by a version that dropped the cues.
        let old = heard.map { CachedEnrichedSTTSegment(id: $0.id, startMs: $0.startMs, endMs: $0.endMs, language: "jpn", text: $0.text) }
        try model.stageCache.saveStage25Enrichment(old, fingerprint: fingerprints.stage25, jobUID: job.uid)

        func load(_ stage: PipelineStage) async -> StagePreparation {
            await StagePreparation(inputs: inputs, cueSpans: model.transcriptCueSpans(for: job.uid))
                .load(cache: model.stageCache, jobUID: job.uid, stage: stage, stale: [], forceRerun: false, dvdTitle: nil)
        }
        cues[0].editedText = "kumo o tatakeba"
        #expect(await load(.stage15AudioSTT).stt == heard)
        #expect(await load(.stage25Enrichment).enrichment?.map(\.cueID) == cues.map(\.uid.uuidString))
        cues[0].endMs += 400
        #expect(await load(.stage15AudioSTT).stt == nil)
    }

    // MARK: - The notice

    @Test("Sub Review and Flagged Review say that a transcript is outdated: after a moved cue and for old settings, not for a text edit", arguments: [false, true])
    func notice(inFlaggedReview: Bool) async throws {
        let page = try Page(lines: 4, mode: .detailed), model = page.model, cues = page.cues
        defer { page.close() }
        let job = try #require(model.fetchJobs().first)
        (job.sourcePath, job.enableAudioCrossCheck) = ("/tmp/mls-qa8-missing.mkv", true)
        model.engines.configuration.stage15Engine = .mlxWhisper
        for cue in cues { cue.sttOriginal = "台詞 \(cue.index)" }
        try page.container.mainContext.save()
        let fingerprint = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)).stage15
        func save(_ fingerprint: String) throws {
            try model.stageCache.saveStage15STT(cues.map { segment($0, $0.sttOriginal) }, fingerprint: fingerprint, jobUID: job.uid, cueSpans: model.transcriptCueSpans(for: job.uid))
            model.cacheRevision &+= 1
        }
        try save(fingerprint)
        if inFlaggedReview {
            model.sidebar = .flaggedReview
            model.reviewFilter = .allCues
            page.show(FlaggedReviewPage(), size: CGSize(width: 1_040, height: 900))
        } else {
            page.show(STTComparePage(), size: CGSize(width: 1_040, height: 700))
        }
        func isShown() -> Bool { !page.buttons("Re-Run Speech to Text").isEmpty }
        /// Longer than the pause after an edit.
        func settle() async throws { for _ in 0..<3 { try await page.settle() } }

        try await settle()
        #expect(!isShown())
        cues[1].editedText = "Another wording"
        cues[2].startMs += 50
        try await settle()
        #expect(!isShown() && model.outdatedTranscripts.isEmpty)

        cues[2].startMs += 100
        try await page.wait("A moved cue brings the notice") { isShown() }
        #expect(model.outdatedTranscripts == [job.uid: 1] && model.transcriptNotice(for: job.uid)?.title == Self.title)
        cues[2].startMs -= 150
        try await page.wait("The old time takes it away") { !isShown() }

        try save("the build before 20n-QA4")
        try await page.wait("Old settings bring the notice") { isShown() }
        #expect(model.outdatedTranscripts == [job.uid: 0] && !model.isExtracting && model.pipelineIssue == nil, "Nothing runs unasked")
    }
}

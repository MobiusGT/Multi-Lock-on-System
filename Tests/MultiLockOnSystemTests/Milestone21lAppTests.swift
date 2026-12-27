import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("21l · Sub Review subtitle import, drops, atomic undo, and pipeline safety", .serialized)
@MainActor
struct Milestone21lAppTests {
    @MainActor
    private struct Fixture {
        let root: URL
        let container: ModelContainer
        let model: AppModel

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appending(path: "mls-21l-app-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            container = try ModelContainer(
                for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        }

        func tearDown() async {
            await model.teardownAllPlaybackControllers()
            try? FileManager.default.removeItem(at: root)
        }

        func writeFile(_ name: String, content: String) throws -> URL {
            let url = root.appending(path: name)
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    private func withFixture(_ body: (Fixture) async throws -> Void) async throws {
        let fx = try Fixture()
        do {
            try await body(fx)
            await fx.tearDown()
        } catch {
            await fx.tearDown()
            throw error
        }
    }

    private func sampleASS(text: String = "Harbor gate is clear.") -> String {
        """
        [Script Info]
        Title: Harbor 01
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Main,Arial,52,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,0,2,20,20,20,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.50,Main,Aoi,0,0,0,,\(text)
        Dialogue: 0,0:00:04.00,0:00:06.00,Main,,0,0,0,,{\\i1}Wait for the signal.
        """
    }

    // MARK: - 1. Video-optional new episode + later video attach + Stage 1.5 coverage

    @Test("Imports video-optional new episode, attaches video later, and integrates with Stage 1.5 coverage tracking")
    func videoOptionalImportAndLaterAttach() async throws {
        try await withFixture { fx in
            let subURL = try fx.writeFile("harbor_ep01.ass", content: sampleASS())
            let task = fx.model.beginSubtitleImport(subtitleURL: subURL)
            await task.value

            #expect(fx.model.sidebar == .sttCompare)
            let jobUID = try #require(fx.model.selectedJobUID)
            let job = try #require(fx.model.fetchJob(uid: jobUID))
            #expect(job.sourcePath.isEmpty)
            #expect(!job.hasAudioMedia)
            #expect(!job.isOfflineSample)
            #expect(job.hasImportedSubtitleSource)
            #expect(job.selectedAudioTrackLabel == "No Video Attached")

            let cues = fx.model.fetchCues(for: jobUID)
            #expect(cues.count == 2)
            #expect(cues[0].editedText == "Harbor gate is clear." && cues[0].sttSpeakerLabel == "Aoi")
            #expect(cues[1].editedText == "Wait for the signal." && cues[1].isItalic)
            #expect(cues[0].importedASSStateJSON != nil)
            #expect(fx.model.subReviewTools.subtitleImport.summaries[jobUID]?.importedCueCount == 2)

            // Imported lines immediately provide active Stage 1.5 cue spans.
            let spans = fx.model.transcriptCueSpans(for: jobUID)
            #expect(spans.count == 2)
            #expect(spans[0].startMs == 1_000 && spans[0].endMs == 3_500)

            // Attach video later (with dummy media file on disk).
            let videoURL = try fx.writeFile("harbor_ep01.mkv", content: "dummy-mkv-bytes")
            let undo = UndoManager()
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            let bound = await fx.model.attachVideoToImportedEpisode(url: videoURL, jobUID: jobUID, undoManager: undo)
            undo.endUndoGrouping()
            #expect(bound)
            #expect(job.sourcePath == videoURL.standardizedFileURL.path)
            #expect(job.hasAudioMedia)
            #expect(job.enableAudioCrossCheck)
            #expect(fx.model.subReviewTools.subtitleImport.summaries[jobUID]?.companionVideoName == "harbor_ep01.mkv")

            // Stage 1.5 coverage tracks imported cue spans cleanly (20n-QA8).
            let inputs = fx.model.stageCacheInputs(for: job)
            let fp = StageCacheManager.computeFingerprints(inputs: inputs).stage15
            try fx.model.stageCache.saveStage15STT(
                [CachedSTTSegment(startMs: 1_000, endMs: 3_500, language: "jpn", text: "港の門", cueID: cues[0].uid.uuidString)],
                fingerprint: fp,
                jobUID: jobUID,
                cueSpans: spans
            )
            let freshStatus = fx.model.stageCache.stage15TranscriptStatus(
                jobUID: jobUID, fingerprint: fp, cueSpans: fx.model.transcriptCueSpans(for: jobUID)
            )
            #expect(freshStatus?.isOutdated == false)

            // Retiming an imported cue marks Stage 1.5 transcript coverage outdated for that 1 cue.
            cues[0].startMs = 1_500
            let staleStatus = fx.model.stageCache.stage15TranscriptStatus(
                jobUID: jobUID, fingerprint: fp, cueSpans: fx.model.transcriptCueSpans(for: jobUID)
            )
            #expect(staleStatus?.isOutdated == true)
            #expect(staleStatus?.retimedCueCount == 1)

            // Undo detaches the video cleanly.
            undo.undo()
            #expect(job.sourcePath.isEmpty && !job.hasAudioMedia)
        }
    }

    // MARK: - 2. Sub Review drop vs Timing Fixer drop preserved

    @Test("Dropping a subtitle onto Sub Review imports into Sub Review while drops elsewhere preserve Timing Fixer")
    func subReviewDropVsTimingFixerDrop() async throws {
        try await withFixture { fx in
            let subURL = try fx.writeFile("drop_test.srt", content: """
            1
            00:00:01,000 --> 00:00:03,000
            Dropped into Sub Review.
            """)

            // Drop onto Sub Review -> imports in Sub Review (no open episode -> creates new episode).
            fx.model.sidebar = .sttCompare
            #expect(fx.model.handleSmartDrop(urls: [subURL], from: .sttCompare))
            await fx.model.smartDropTask?.value
            await fx.model.subReviewTools.subtitleImport.activeTask?.value

            #expect(fx.model.sidebar == .sttCompare)
            let jobUID = try #require(fx.model.selectedJobUID)
            #expect(fx.model.fetchCues(for: jobUID).first?.editedText == "Dropped into Sub Review.")
            #expect(fx.model.timingFixerSubtitleURL == nil)

            // Dropping a single video onto Sub Review binds it to the video-optional open episode.
            let videoURL = try fx.writeFile("drop_video.mkv", content: "dummy-mkv")
            #expect(fx.model.handleSmartDrop(urls: [videoURL], from: .sttCompare))
            await fx.model.smartDropTask?.value
            #expect(fx.model.fetchJob(uid: jobUID)?.sourcePath == videoURL.standardizedFileURL.path)

            // Drop from Capture & Queue (outside Sub Review) -> preserves Timing Fixer routing!
            fx.model.sidebar = .captureQueue
            #expect(fx.model.handleSmartDrop(urls: [subURL], from: .captureQueue))
            await fx.model.smartDropTask?.value
            #expect(fx.model.sidebar == .timingFixer)
            #expect(fx.model.timingFixerSubtitleURL?.standardizedFileURL == subURL.standardizedFileURL)
        }
    }

    // MARK: - 3. Open-episode prompt: exact locked/approved warning + Replace Lines atomic ⌘Z + New Episode + Compare

    @Test("Open-episode prompt shows exact locked/approved counts and Replace Lines runs in one atomic ⌘Z step")
    func openEpisodePromptAndAtomicReplaceUndo() async throws {
        try await withFixture { fx in
            // Seed an open episode with 3 lines:
            // cue 0: locked only; cue 1: approved only; cue 2: BOTH locked and approved -> locked=2, approved=2, lockedOrApproved=3
            let job = ExtractionJob(title: "Open Episode", sourcePath: "")
            fx.container.mainContext.insert(job)
            let c0 = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1_000, endMs: 2_000, engineAText: "Old 1", engineBText: "", editedText: "Old 1")
            c0.cueLocks = .text
            let c1 = SubtitleCue(jobUID: job.uid, index: 2, startMs: 3_000, endMs: 4_000, engineAText: "Old 2", engineBText: "", editedText: "Old 2")
            c1.userApprovedText = true
            let c2 = SubtitleCue(jobUID: job.uid, index: 3, startMs: 5_000, endMs: 6_000, engineAText: "Old 3", engineBText: "", editedText: "Old 3")
            c2.cueLocks = .timing
            c2.userApprovedTiming = true
            for cue in [c0, c1, c2] { fx.container.mainContext.insert(cue) }
            job.cueCount = 3
            try fx.container.mainContext.save()
            fx.model.selectedJobUID = job.uid
            fx.model.selectedCueUID = c1.uid

            let incomingURL = try fx.writeFile("replacement.ass", content: sampleASS(text: "Fresh imported line."))
            let task = fx.model.beginSubtitleImport(subtitleURL: incomingURL)
            await task.value

            // Must prompt instead of silently replacing.
            let prompt = try #require(fx.model.subReviewTools.subtitleImport.pendingPrompt)
            #expect(prompt.targetJobUID == job.uid)
            #expect(prompt.warning.existingCueCount == 3)
            #expect(prompt.warning.lockedCount == 2)
            #expect(prompt.warning.approvedCount == 2)
            #expect(prompt.warning.lockedOrApprovedCount == 3)
            #expect(prompt.warning.message(episodeTitle: job.title).contains("3 locked or approved"))
            #expect(prompt.warning.message(episodeTitle: job.title).contains("2 locked, 2 approved"))

            // Replace Lines in one atomic ⌘Z step.
            let undo = UndoManager()
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            let replaced = await fx.model.confirmReplaceLinesInOpenEpisode(undoManager: undo)
            undo.endUndoGrouping()
            #expect(replaced)
            #expect(fx.model.subReviewTools.subtitleImport.pendingPrompt == nil)
            #expect(fx.model.fetchCues(for: job.uid).map(\.editedText) == ["Fresh imported line.", "Wait for the signal."])
            #expect(job.hasImportedSubtitleSource)

            // Single ⌘Z restores all 3 original cues with locks & approvals AND clears importedSubtitleDocumentJSON!
            #expect(undo.canUndo)
            undo.undo()
            let restored = fx.model.fetchCues(for: job.uid)
            #expect(restored.map(\.editedText) == ["Old 1", "Old 2", "Old 3"])
            #expect(restored[0].cueLocks == .text)
            #expect(restored[1].userApprovedText)
            #expect(restored[2].cueLocks == .timing && restored[2].userApprovedTiming)
            #expect(!job.hasImportedSubtitleSource)

            // Redo re-applies the replacement atomically.
            undo.redo()
            #expect(fx.model.fetchCues(for: job.uid).map(\.editedText) == ["Fresh imported line.", "Wait for the signal."])
            #expect(job.hasImportedSubtitleSource)

            // Test New Episode branch from open-episode prompt.
            let secondTask = fx.model.beginSubtitleImport(subtitleURL: incomingURL)
            await secondTask.value
            #expect(fx.model.subReviewTools.subtitleImport.pendingPrompt != nil)
            let newJob = try #require(await fx.model.confirmImportAsNewEpisode())
            #expect(newJob.uid != job.uid)
            #expect(fx.model.fetchJobs().count == 2)

            // Test Compare branch from open-episode prompt.
            let thirdTask = fx.model.beginSubtitleImport(subtitleURL: incomingURL)
            await thirdTask.value
            #expect(fx.model.confirmCompareWithOpenEpisode())
            for importTask in fx.model.subCompareImportTasks.values { await importTask.value }
            #expect(fx.model.sidebar == .subCompare)
            #expect(fx.model.subCompareTracks.count == 2)
        }
    }

    // MARK: - 4. App-level 21k export -> 21l re-import -> ExportContext lossless round-trip

    @Test("App-level 21k export -> 21l re-import restores SwiftData cues and exports back losslessly")
    func appLevelExportImportRoundTrip() async throws {
        try await withFixture { fx in
            let outDir = fx.root.appending(path: "export_out", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

            let srcJob = ExtractionJob(title: "Roundtrip Source", sourcePath: "")
            fx.container.mainContext.insert(srcJob)
            let popOff = PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate)
            let kStyle = KaraokeStyle(name: "Sky", fontSize: 50, animation: .init(fillEffect: .verticalGradient, popOff: popOff, hasGuide: true))
            let karaoke = CueKaraoke(leadCs: 14, syllables: [.init(text: "Moon", durationCs: 60), .init(text: "beam", durationCs: 70)], style: kStyle)

            let cue1 = SubtitleCue(
                jobUID: srcJob.uid, index: 1, startMs: 1_000, endMs: 3_000,
                engineAText: "", engineBText: "", editedText: "Signal online.",
                sttOriginal: "信号良好", sttRomanized: "shingou ryoukou", sttEnglish: "Signal good."
            )
            cue1.cueLocks = [.text]
            cue1.userApprovedText = true
            cue1.isBookmarked = true

            let cue2 = SubtitleCue(
                jobUID: srcJob.uid, index: 2, startMs: 4_000, endMs: 6_000,
                engineAText: "", engineBText: "", editedText: karaoke.text
            )
            cue2.song = SongTag(section: .op, isKaraoke: true)
            cue2.karaoke = karaoke
            cue2.userApprovedTiming = true

            fx.container.mainContext.insert(cue1)
            fx.container.mainContext.insert(cue2)
            srcJob.cueCount = 2
            try fx.container.mainContext.save()

            var exportCtx = fx.model.jobExportContext(srcJob, preset: nil)
            exportCtx.table = ExportCueTable(fx.model.fetchCues(for: srcJob.uid))
            exportCtx.options.configureReviewComments(exportsASS: true, cleanCopy: false, track: .init())
            let exportedURL = try #require(try exportCtx.write(to: outDir, format: .ass).assURL)

            // Delete source episode so fresh import tests clean restoration without UID collision.
            _ = fx.model.deleteJob(uid: srcJob.uid)
            #expect(fx.model.fetchJobs().isEmpty)

            let task = fx.model.beginSubtitleImport(subtitleURL: exportedURL)
            await task.value

            let importedUID = try #require(fx.model.selectedJobUID)
            let importedCues = fx.model.fetchCues(for: importedUID)
            #expect(importedCues.count == 2)
            #expect(importedCues[0].editedText == "Signal online." && importedCues[0].cueLocks == .text && importedCues[0].userApprovedText && importedCues[0].isBookmarked)
            #expect(importedCues[0].sttOriginal == "信号良好" && importedCues[0].sttRomanized == "shingou ryoukou" && importedCues[0].sttEnglish == "Signal good.")
            #expect(importedCues[1].karaoke == karaoke)
            #expect(importedCues[1].karaoke?.leadCs == 14 && importedCues[1].karaoke?.animation.hasGuide == true && importedCues[1].karaoke?.animation.popOff == popOff)
            #expect(importedCues[1].userApprovedTiming)
        }
    }

    // MARK: - 5. Stage 1 and Stage 2 overwrite safety

    @Test("Stage 1 and Stage 2 never overwrite imported lines without asking")
    func stage1AndStage2NeverOverwriteWithoutAsking() async throws {
        try await withFixture { fx in
            let subURL = try fx.writeFile("protected.ass", content: sampleASS())
            let videoURL = try fx.writeFile("protected.mkv", content: "dummy-mkv")
            let task = fx.model.beginSubtitleImport(subtitleURL: subURL, companionVideoURL: videoURL)
            await task.value

            let jobUID = try #require(fx.model.selectedJobUID)
            let job = try #require(fx.model.fetchJob(uid: jobUID))
            #expect(job.hasImportedSubtitleSource && job.hasAudioMedia)

            // Stage 1 blocked -> prompts user instead of running.
            fx.model.startStage1Extraction(for: jobUID)
            #expect(!fx.model.isExtracting)
            let s1Prompt = try #require(fx.model.subReviewTools.subtitleImport.pendingStageOverwrite)
            #expect(s1Prompt.stage == .stage1CueDetection && s1Prompt.jobUID == jobUID)
            fx.model.subReviewTools.subtitleImport.pendingStageOverwrite = nil

            // Stage 2 blocked -> prompts user instead of running.
            fx.model.startStage2Extraction(for: jobUID)
            #expect(!fx.model.isExtracting)
            let s2Prompt = try #require(fx.model.subReviewTools.subtitleImport.pendingStageOverwrite)
            #expect(s2Prompt.stage == .stage2VisionOCR && s2Prompt.jobUID == jobUID)
            #expect(fx.model.fetchCues(for: jobUID).count == 2)
        }
    }

    // MARK: - 6. Off-main-thread untrusted input rejection + ActivityCenter + SwiftData migration defaults

    @Test("Malformed or oversized untrusted files are rejected safely off-main-thread without corrupting state")
    func untrustedInputRejectedSafelyOffMain() async throws {
        try await withFixture { fx in
            let badURL = try fx.writeFile("broken.ass", content: "not an ass script at all")
            let task = fx.model.beginSubtitleImport(subtitleURL: badURL)
            await task.value

            #expect(fx.model.fetchJobs().isEmpty)
            #expect(fx.model.subReviewTools.subtitleImport.pendingPrompt == nil)
            #expect(fx.model.subReviewTools.subtitleImport.errorMessage != nil)
            // Failure surfaced through ActivityCenter as well (after its 100 ms snapshot throttle).
            try await Task.sleep(for: .milliseconds(150))
            #expect(fx.model.activityCenter.items.contains { $0.failure != nil })

            // Verify SwiftData migration defaults: newly constructed models default optional round-trip fields to nil.
            let plainJob = ExtractionJob(title: "Legacy", sourcePath: "/tmp/legacy.mkv")
            let plainCue = SubtitleCue(jobUID: plainJob.uid, index: 1, startMs: 0, endMs: 1_000, engineAText: "Hi", engineBText: "", editedText: "Hi")
            #expect(plainJob.importedSubtitleDocumentJSON == nil)
            #expect(plainCue.importedASSStateJSON == nil)
        }
    }
}

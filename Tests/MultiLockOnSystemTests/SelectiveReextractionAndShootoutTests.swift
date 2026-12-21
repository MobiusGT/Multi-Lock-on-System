import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@Suite("12-22 Selective Re-Extraction, Vocal Isolation Cache Keys & Engine Shootout WER/CER", .serialized)
struct SelectiveReextractionAndShootoutTests {

    private static func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "mls-12-22-\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private static func makeIsolatedModel(rootDirectory: URL) throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: rootDirectory)
    }

    private static func makeStageInputs(vocalMode: VocalIsolationMode) -> StageCacheInputs {
        var engines = EngineConfiguration()
        engines.stage15Engine = .mlxWhisper
        engines.stage15Model = ASRModelCapabilities.kotobaV22RepoID
        engines.stage15VocalIsolationMode = vocalMode
        let preset = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: []
        )
        return StageCacheInputs(
            sourcePath: "/tmp/synthetic/ep01.mkv",
            videoWidth: 1920,
            videoHeight: 1080,
            durationSeconds: 1420.0,
            selectedAudioTrackIndex: 0,
            audioLanguageTag: "jpn",
            preset: preset,
            engines: engines
        )
    }

    // MARK: - 1. Selective Re-Extraction Planner & Atomic ⌘Z Undo/Redo

    @Test("SelectiveReextractionPlanner touches only target cue IDs and respects CueLockFlags.text")
    func selectivePlannerTargetIsolationAndLocks() throws {
        let cue1 = MutableCueRecord(id: UUID(), startMs: 1_000, endMs: 3_000, text: "Original line one")
        let cue2Locked = MutableCueRecord(id: UUID(), startMs: 4_000, endMs: 6_000, text: "Locked line two", locks: [.text])
        let cue3Untouched = MutableCueRecord(id: UUID(), startMs: 7_000, endMs: 9_000, text: "Untouched line three")
        let cues = [cue1, cue2Locked, cue3Untouched]

        let candidates = [
            SelectiveReextractionCandidate(cueID: cue1.id, proposedText: "Updated line one", proposedConfidence: 0.96, engineLabel: "Gemini"),
            SelectiveReextractionCandidate(cueID: cue2Locked.id, proposedText: "Should not overwrite locked", proposedConfidence: 0.99, engineLabel: "Gemini"),
            // Extra candidate outside target must be ignored completely
            SelectiveReextractionCandidate(cueID: cue3Untouched.id, proposedText: "Must stay untouched", proposedConfidence: 0.99, engineLabel: "Gemini"),
        ]

        let plan = SelectiveReextractionPlanner.buildPlan(
            operation: .reOCR,
            target: .cueIDs([cue1.id, cue2Locked.id]),
            currentCues: cues,
            currentConfidences: [cue1.id: 0.72, cue2Locked.id: 0.88],
            candidates: candidates
        )

        #expect(plan.targetCueIDs == Set([cue1.id, cue2Locked.id]))
        #expect(plan.skippedLockedCount == 1)
        #expect(plan.untouchedCueCount == 1)
        #expect(plan.selectedApplyCount == 1)
        #expect(plan.diffItems.count == 2)
        #expect(plan.diffItems.first { $0.cueID == cue2Locked.id }?.isLocked == true)
        #expect(plan.diffItems.first { $0.cueID == cue2Locked.id }?.isIncluded == false)
        #expect(plan.checkpointDiff.summary.changed == 1)

        let outcome = try SelectiveReextractionPlanner.applySelected(items: plan.diffItems, to: cues)
        #expect(outcome.appliedCueIDs == Set([cue1.id]))
        #expect(outcome.skippedLockedCount == 1)
        #expect(outcome.transaction.afterSnapshot[0].text == "Updated line one")
        #expect(outcome.transaction.afterSnapshot[1] == cue2Locked)
        #expect(outcome.transaction.afterSnapshot[2] == cue3Untouched)
    }

    @Test("AppModel commits Selective Re-Extraction in one atomic ⌘Z / ⇧⌘Z step without wiping Stage 1–3.5 caches")
    @MainActor
    func appModelAtomicUndoRedoAndCachePreservation() async throws {
        let root = try Self.makeTempDir("atomic-undo")
        defer { try? FileManager.default.removeItem(at: root) }

        let model = try Self.makeIsolatedModel(rootDirectory: root)
        defer {
            Task { @MainActor in await model.teardownAllPlaybackControllers() }
        }

        let job = ExtractionJob(title: "Ep 01", sourcePath: "/tmp/ep01.mkv")
        model.container.mainContext.insert(job)

        let c1 = SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000,
            engineAText: "First raw OCR", engineBText: "First raw OCR", editedText: "First raw OCR"
        )
        let c2 = SubtitleCue(
            jobUID: job.uid, index: 2, startMs: 3_500, endMs: 5_500,
            engineAText: "Locked subtitle", engineBText: "Locked subtitle", editedText: "Locked subtitle"
        )
        c2.cueLocks = [.text]
        let c3 = SubtitleCue(
            jobUID: job.uid, index: 3, startMs: 6_000, endMs: 8_000,
            engineAText: "Unrelated line", engineBText: "Unrelated line", editedText: "Unrelated line"
        )
        for c in [c1, c2, c3] { model.container.mainContext.insert(c) }
        try model.container.mainContext.save()

        // Seed Stage 1 & Stage 2 full-episode caches to confirm Selective Re-Extraction NEVER wipes them.
        let cache = StageCacheManager(rootDirectory: root)
        let fp = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job))
        try cache.saveStage1Cues([CachedStage1Cue(index: 1, startMs: 1_000, endMs: 3_000, rawText: "First raw OCR")], fingerprint: fp.stage1, jobUID: job.uid)
        try cache.saveStage2OCR([CachedStage2Cue(id: c1.uid.uuidString, text: "First raw OCR")], fingerprint: fp.stage2, jobUID: job.uid)

        func makeMasteringFP() -> MasteringFingerprint {
            let snapshots = [c1, c2, c3].map {
                CheckpointCueSnapshot(id: $0.uid, index: $0.index, startMs: $0.startMs, endMs: $0.endMs, text: $0.editedText)
            }
            return MasteringOperationsEngine.computeMasteringFingerprint(
                MasteringFingerprintInput(
                    subtitleRevision: EpisodeExportRecord.computeSubtitleRevision(cues: snapshots),
                    sourceMediaFingerprint: job.sourcePath
                )
            )
        }
        let beforeMasteringFP = makeMasteringFP()

        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let items = [
            SelectiveReextractionDiffItem(
                cueID: c1.uid, cueIndex: 1, startMs: 1_000, endMs: 3_000,
                beforeText: "First raw OCR", afterText: "First clean OCR",
                beforeConfidence: 0.70, afterConfidence: 0.98,
                engineLabel: "Gemini", isLocked: false, isIncluded: true
            ),
            SelectiveReextractionDiffItem(
                cueID: c2.uid, cueIndex: 2, startMs: 3_500, endMs: 5_500,
                beforeText: "Locked subtitle", afterText: "Attempted override",
                beforeConfidence: 0.85, afterConfidence: 0.99,
                engineLabel: "Gemini", isLocked: false, isIncluded: true // Even if caller forced isIncluded, CueLockFlags blocks it!
            ),
        ]

        undoManager.beginUndoGrouping()
        let outcome = model.applySelectiveReextraction(items: items, jobUID: job.uid, undoManager: undoManager)
        undoManager.endUndoGrouping()

        #expect(outcome?.appliedCueIDs == Set([c1.uid]))
        #expect(outcome?.skippedLockedCount == 1)
        #expect(model.lastBatchSkippedLockedCount == 1)
        #expect(c1.editedText == "First clean OCR")
        #expect(c2.editedText == "Locked subtitle")
        #expect(c3.editedText == "Unrelated line")

        // Stage 1 & Stage 2 full caches must stay intact!
        #expect(cache.loadStage1Cues(jobUID: job.uid)?.count == 1)
        #expect(cache.loadStage2OCR(jobUID: job.uid)?.count == 1)

        // MasteringFingerprint updates cleanly because cue text changed
        let afterMasteringFP = makeMasteringFP()
        #expect(afterMasteringFP != beforeMasteringFP)

        // Single atomic ⌘Z undo restores c1 cleanly; ⇧⌘Z redo reapplies it cleanly
        #expect(undoManager.canUndo)
        undoManager.undo()
        #expect(c1.editedText == "First raw OCR")
        #expect(c2.editedText == "Locked subtitle")
        #expect(c3.editedText == "Unrelated line")

        #expect(undoManager.canRedo)
        undoManager.redo()
        #expect(c1.editedText == "First clean OCR")
        #expect(c2.editedText == "Locked subtitle")
        #expect(c3.editedText == "Unrelated line")

        await model.teardownAllPlaybackControllers()
    }

    // MARK: - 2. Vocal Isolation Cache Key & Backup-Excluded Storage Separation

    @Test("StageCacheManager isolates Stage 1.5 cache keys by VocalIsolationMode and keeps artifacts under Cache/")
    func vocalIsolationCacheKeyAndStorageIsolation() throws {
        let fpOff = StageCacheManager.computeFingerprints(inputs: Self.makeStageInputs(vocalMode: .off))
        let fpSpectral = StageCacheManager.computeFingerprints(inputs: Self.makeStageInputs(vocalMode: .spectralVocalFocus))
        let fpNeural = StageCacheManager.computeFingerprints(inputs: Self.makeStageInputs(vocalMode: .neuralIfInstalled))

        // Stage 1 fingerprint is unaffected by vocal isolation
        #expect(fpOff.stage1 == fpSpectral.stage1)
        #expect(fpOff.stage1 == fpNeural.stage1)

        // Stage 1.5 fingerprints never collide across modes
        #expect(fpOff.stage15 != fpSpectral.stage15)
        #expect(fpOff.stage15 != fpNeural.stage15)
        #expect(fpSpectral.stage15 != fpNeural.stage15)

        // Storage separation invariant: vocal_isolated/ lives strictly under backup-excluded Cache/<id>/stage15/, never Projects/
        let root = try Self.makeTempDir("vocal-storage")
        defer { try? FileManager.default.removeItem(at: root) }

        let layout = ProjectStorageLayout(baseURL: root)
        let jobID = UUID()
        let vocalDir = try layout.vocalIsolatedCacheDirectory(for: jobID, create: true)
        let reextractDir = try layout.reextractCacheDirectory(for: jobID, create: true)
        let shootoutDir = try layout.shootoutCacheDirectory(for: jobID, create: true)

        #expect(vocalDir.path.contains("/Cache/\(jobID.uuidString)/stage15/vocal_isolated"))
        #expect(!vocalDir.path.contains("/Projects/"))
        #expect(try vocalDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try reextractDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try shootoutDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    // MARK: - 3. Engine Shootout Exact WER / CER / Normalized CER & Ranking

    @Test("EngineShootoutEngine computes exact WER, CER, normalized CER, ranking, and agreement mode")
    func engineShootoutMetricsRankingAndAgreement() {
        // 1. Identical strings yield exact 0.0 WER/CER/normalized CER
        let eqW = EngineShootoutEngine.wordErrorRate(reference: "We have to move now!", hypothesis: "We have to move now!")
        let eqC = EngineShootoutEngine.characterErrorRate(reference: "今すぐ行こう！", hypothesis: "今すぐ行こう！", normalized: false)
        let eqN = EngineShootoutEngine.characterErrorRate(reference: "Hello, World!", hypothesis: "hello world", normalized: true)
        #expect(eqW.rate == 0.0)
        #expect(eqC.rate == 0.0)
        #expect(eqN.rate == 0.0)

        // 2. Known English WER (1 substitution out of 4 words = 0.25)
        let enW = EngineShootoutEngine.wordErrorRate(reference: "The quick brown fox", hypothesis: "The fast brown fox")
        #expect(enW.edits == 1)
        #expect(enW.referenceLength == 4)
        #expect(abs(enW.rate - 0.25) < 1e-9)

        // 3. Known Japanese CJK CER (1 char substitution out of 5 chars = 0.20)
        let jpC = EngineShootoutEngine.characterErrorRate(reference: "今日は晴れ", hypothesis: "今日は雨れ", normalized: false)
        #expect(jpC.edits == 1)
        #expect(jpC.referenceLength == 5)
        #expect(abs(jpC.rate - 0.20) < 1e-9)

        // 4. Multi-engine ranking with ground truth
        let id1 = UUID()
        let id2 = UUID()
        let cues = [
            EngineShootoutCueInput(id: id1, index: 1, startMs: 1_000, endMs: 2_500, currentText: "old", referenceText: "Hello, world!"),
            EngineShootoutCueInput(id: id2, index: 2, startMs: 3_000, endMs: 4_500, currentText: "old", referenceText: "今すぐ行こう！"),
        ]

        let specStrong = EngineShootoutCandidateSpec(engineSlug: "geminiAPI", model: "gemini-4-hydrogen", label: "Engine Strong")
        let specWeak = EngineShootoutCandidateSpec(engineSlug: "paddleOCR", model: "rapidocr", label: "Engine Weak")

        let runStrong = EngineShootoutEngineRun(
            spec: specStrong,
            outputsByCueID: [id1: "hello world", id2: "今すぐ行こう"], // Exact match under normalized CER!
            confidencesByCueID: [id1: 0.98, id2: 0.96],
            elapsedMs: 420
        )
        let runWeak = EngineShootoutEngineRun(
            spec: specWeak,
            outputsByCueID: [id1: "Hallo word", id2: "今すぐ戻ろう"],
            confidencesByCueID: [id1: 0.80, id2: 0.78],
            elapsedMs: 180
        )

        let report = EngineShootoutEngine.evaluate(mode: .ocr, cues: cues, runs: [runWeak, runStrong])
        #expect(report.hasGroundTruth == true)
        #expect(report.winnerEngineID == specStrong.id)
        #expect(report.scorecards.count == 2)
        #expect(report.scorecards[0].engineID == specStrong.id)
        #expect(report.scorecards[0].rank == 1)
        #expect(report.scorecards[0].normalizedCER == 0.0)
        #expect(report.scorecards[0].exactMatchRate == 1.0)
        #expect(report.scorecards[1].engineID == specWeak.id)
        #expect(report.scorecards[1].rank == 2)
        #expect(report.scorecards[1].normalizedCER > 0.1)
        #expect(report.divergentCueCount == 2)

        // 5. Agreement mode when no reference ground truth is supplied
        let noRefCues = cues.map {
            EngineShootoutCueInput(id: $0.id, index: $0.index, startMs: $0.startMs, endMs: $0.endMs, currentText: $0.currentText, referenceText: nil)
        }
        let specAgree = EngineShootoutCandidateSpec(engineSlug: "mlxVLM", model: "qwen", label: "Engine Consensus")
        let runAgree = EngineShootoutEngineRun(
            spec: specAgree,
            outputsByCueID: [id1: "hello world", id2: "今すぐ行こう"],
            elapsedMs: 600
        )
        let agreementReport = EngineShootoutEngine.evaluate(mode: .ocr, cues: noRefCues, runs: [runWeak, runStrong, runAgree])
        #expect(agreementReport.hasGroundTruth == false)
        #expect(agreementReport.agreementMatrix.count == 3)
        // Engine Strong and Engine Consensus agree 100% with each other, outranking the outlier Engine Weak;
        // Engine Strong is faster (420 ms vs 600 ms) so it ranks #1 cleanly.
        #expect(agreementReport.scorecards[0].engineID == specStrong.id)
        #expect(agreementReport.scorecards[2].engineID == specWeak.id)
    }
    @Test("A2-14 selective transcription honors the current track without modifying Stage 1.5")
    func privateSlice() async throws {
        let root = try Self.makeTempDir("audio")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "media")
        let wav = root.appending(path: "audio.wav")
        let marker = root.appending(path: "audio.source")
        let header = Data("RIFF0000WAVE".utf8) + Data(count: 32)
        let a = header + Data("A".utf8), b = header + Data("B".utf8)
        try a.write(to: wav)
        try b.write(to: source)
        let signature = AudioTrackExtractor.sourceID(videoPath: source.path, track: 0)
        try Data(signature.utf8).write(to: marker)
        #expect(AudioTrackExtractor.matchesSource(wav, videoPath: source.path, track: 0))
        #expect(!AudioTrackExtractor.matchesSource(wav, videoPath: "different", track: 0))
        let executable = root.appending(path: "ffmpeg")
        let script = """
        #!/bin/sh
        case " $* " in *" -map 0:a:1 "*) ;; *) exit 1 ;; esac
        for arg do last="$arg"; done
        /bin/cp "\(source.path)" "$last"
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let workerAudio = try await AppModel.withSelectiveRun(root: root, worker: WorkerProcessBox()) { dir, box in
            var request = WorkerSelectiveReextractPayload(jobID: UUID().uuidString, operation: "re_transcribe_slice",
                                                         outputDir: dir.path)
            try AppModel.prepareSelectiveSlice(&request, range: (0, 1000), cachedWAV: wav, media: source.path,
                                               track: 1, ffmpegPath: executable.path, directory: dir, processes: box)
            #expect(request.startMs == 0 && request.endMs == 1000)
            let path = try #require(request.audioWavPath)
            #expect(path != wav.path)
            return try Data(contentsOf: URL(fileURLWithPath: path))
        }
        #expect(workerAudio == b)
        #expect(try Data(contentsOf: wav) == a)
        #expect(try Data(contentsOf: marker) == Data(signature.utf8))
    }

    @Test("A2-14 and A2-33 cancel live extraction and worker processes before removing scratch", arguments: [true, false])
    func childCancellation(_ extracting: Bool) async throws {
        let root = try Self.makeTempDir("cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let scratch = root.appending(path: "runs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let wav = root.appending(path: "audio.wav")
        let marker = root.appending(path: "audio.source")
        let media = root.appending(path: "media")
        let original = Data("RIFF0000WAVE".utf8) + Data(count: 44)
        let source = Data(AudioTrackExtractor.sourceID(videoPath: media.path, track: 0).utf8)
        try original.write(to: wav)
        try source.write(to: marker)
        try Data([1]).write(to: media)
        let script = root.appending(path: "child")
        let pidFile = root.appending(path: "pid")
        try Data("#!/bin/sh\necho $$ > \"\(pidFile.path)\"\nexec /bin/sleep 20\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let worker = WorkerProcessBox()
        let task = Task {
            try await AppModel.withSelectiveRun(root: scratch, worker: worker) { dir, ffmpeg in
                try Data([1]).write(to: dir.appending(path: "partial"))
                if extracting {
                    _ = try AppModel.selectiveAudio(cachedWAV: wav, media: media.path, track: 1, ffmpegPath: script.path,
                                                    directory: dir, processes: ffmpeg)
                } else {
                    let payload = WorkerSelectiveReextractPayload(jobID: UUID().uuidString, operation: "re_ocr", outputDir: dir.path)
                    _ = try await WorkerProcessClient.execute(request: .selectiveReextract(payload),
                        launch: .init(executablePath: script.path, arguments: [], workingDirectory: dir), processBox: worker)
                }
            }
        }
        defer { task.cancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        var pid: pid_t?
        while pid == nil && ContinuousClock.now < deadline {
            if let value = try? String(contentsOf: pidFile, encoding: .utf8) {
                pid = pid_t(value.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        let child = try #require(pid)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(kill(child, 0) == -1 && errno == ESRCH)
        #expect(worker.activePID == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
        #expect(try Data(contentsOf: wav) == original)
        #expect(try Data(contentsOf: marker) == source)
    }

    @Test("A2-19 post-preview text and timing edits survive selective apply and undo")
    @MainActor func selectiveStale() throws {
        let root = try Self.makeTempDir("stale")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Self.makeIsolatedModel(rootDirectory: root)
        let job = ExtractionJob(title: "Selective", sourcePath: "")
        model.container.mainContext.insert(job)
        let cues = (1...3).map { i in
            SubtitleCue(jobUID: job.uid, index: i, startMs: i * 1000, endMs: i * 1000 + 900,
                        engineAText: "A", engineBText: "", editedText: "A")
        }
        for cue in cues { model.container.mainContext.insert(cue) }
        let items = cues.map { SelectiveReextractionDiffItem(cueID: $0.uid, cueIndex: $0.index, startMs: $0.startMs,
            endMs: $0.endMs, beforeText: "A", afterText: "B", engineLabel: "Test", isLocked: false, isIncluded: true) }
        cues[0].editedText = "Local"
        cues[1].endMs += 10
        try model.container.mainContext.save()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let outcome = model.applySelectiveReextraction(items: items, jobUID: job.uid, undoManager: undo)
        undo.endUndoGrouping()
        #expect(outcome?.skippedStaleCount == 2 && outcome?.appliedCueIDs == [cues[2].uid])
        #expect(cues.map(\.editedText) == ["Local", "A", "B"])
        undo.undo()
        #expect(cues.map(\.editedText) == ["Local", "A", "A"] && cues[1].endMs == 2910)
    }

}

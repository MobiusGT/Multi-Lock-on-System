import Foundation
import MultiLockOnSystemKit

/// The same baseline follows the operation through cache preparation, a probe warning
/// and pause/resume. Progress and status strings are deliberately not conflict signals.
struct Stage1Baseline {
    let batch: CueBatchState
    let replaceImported: Bool
    let karaoke: ZGMFXKaraokeState?
    let locks: [UUID: CueLockFlags]
    var fingerprint: String?

    init(model: AppModel, job: ExtractionJob, replaceImported: Bool) {
        let cues = model.fetchCues(for: job.uid)
        batch = CueBatchState(job, cues: cues, selection: model.selectedCueUID, importedDocument: true)
        self.replaceImported = replaceImported && job.hasImportedSubtitleSource
        karaoke = job.foreignReferenceConfig?.harvestRomajiKaraoke == true ? model.harvestState(for: job.uid) : nil
        locks = Dictionary(cues.map { ($0.uid, $0.cueLocks) }, uniquingKeysWith: { $0.union($1) })
    }

    func matches(_ current: CueBatchState) -> Bool {
        batch.jobID == current.jobID && batch.cues == current.cues
            && batch.importedDocument?.json == current.importedDocument?.json
            && batch.importedDocument?.media == current.importedDocument?.media
    }
}

/// Resolve just the artifacts needed for this run, independently of the inspector's cached display.
nonisolated struct StagePreparation: Sendable {
    let inputs: StageCacheInputs
    /// The cues that Stage 1.5 would transcribe now.
    var cueSpans: [WorkerSubtitleCueSpan] = []
    /// The cues that the loaded transcript was made for, or nil when it did not store them.
    var transcriptCues: [WorkerSubtitleCueSpan]?
    var audioPath: String?
    var stage1: [CachedStage1Cue]?
    var stt: [CachedSTTSegment]?
    var speakerCentroids: [EpisodeSpeakerCentroid]?
    var ocr: [CachedStage2Cue]?
    var enrichment: [CachedEnrichedSTTSegment]?
    var qa: [CachedStage35QASuggestion]?

    @concurrent
    func load(
        cache: StageCacheManager, jobUID: UUID, stage: PipelineStage, stale: Set<PipelineStage>,
        forceRerun: Bool, dvdTitle: Int?
    ) async -> Self {
        var result = self
        if let dvdTitle {
            result.audioPath = AppModel.resolveTitleVOBPath(
                inVideoTS: URL(fileURLWithPath: inputs.sourcePath), titleNumber: dvdTitle
            )
        }
        let reuse = !forceRerun && cache.evaluateStates(
            jobUID: jobUID, inputs: inputs, explicitlyStale: stale
        )[stage] == .cached
        guard !Task.isCancelled else { return result }
        switch stage {
        case .stage1CueDetection:
            if reuse { result.stage1 = cache.loadStage1Cues(jobUID: jobUID) }
        case .stage15AudioSTT:
            let changes = transcriptChanges(cache: cache, jobUID: jobUID)
            if reuse, changes?.isEmpty != false {
                result.transcriptCues = changes?.transcriptCues
                result.stt = cache.loadStage15STT(jobUID: jobUID).map { changes?.renaming($0) ?? $0 }
                if !Task.isCancelled {
                    result.speakerCentroids = cache.loadStage15SpeakerCentroids(
                        jobUID: jobUID, fingerprint: StageCacheManager.computeFingerprints(inputs: inputs).stage15
                    )
                }
            } else {
                result.stage1 = cache.loadStage1Cues(jobUID: jobUID)
            }
        case .stage2VisionOCR:
            if reuse { result.ocr = cache.loadStage2OCR(jobUID: jobUID) }
            result.stage1 = cache.loadStage1Cues(jobUID: jobUID)
            if result.ocr == nil, !Task.isCancelled { result.stt = cache.loadStage15STT(jobUID: jobUID) }
        case .stage25Enrichment:
            let changes = transcriptChanges(cache: cache, jobUID: jobUID)
            let transcript = cache.loadStage15STT(jobUID: jobUID)
            result.transcriptCues = changes?.transcriptCues
            if reuse {
                result.enrichment = cache.loadStage25Enrichment(jobUID: jobUID).map {
                    let joined = $0.joiningCues(of: transcript ?? [])
                    return changes?.renaming(joined) ?? joined
                }
            }
            if result.enrichment == nil {
                // Stage 2.5 returns no words, so speech over several cues is split by them now.
                result.stt = transcript.map {
                    Stage15SubtitleWindowAligner.bind(changes?.renaming($0) ?? $0, to: changes?.transcriptCues ?? cueSpans)
                }
            }
        case .stage35TranslationQA:
            if reuse { result.qa = cache.loadStage35QA(jobUID: jobUID) }
        }
        return result
    }

    private func transcriptChanges(cache: StageCacheManager, jobUID: UUID) -> Stage15CueChanges? {
        cache.loadStage15CueSpans(jobUID: jobUID).map { Stage15CueChanges(stored: $0, current: cueSpans) }
    }
}

extension AppModel {
    func prepareStage(
        _ stage: PipelineStage, jobUID: UUID, forceRerun: Bool,
        stage1Baseline: Stage1Baseline? = nil,
        launch: @escaping @MainActor (AppModel, StagePreparation) -> Void
    ) {
        guard !isExtracting, let job = fetchJob(uid: jobUID), !job.isOfflineSample, flushPendingCueEdits() else { return }
        engines.selectSoleLocalLLM(modelCache.choices(for: .textAndTranslation, saved: "").installedIDs)
        if forceRerun { capturePipeline.clearPausedState(for: jobUID) }
        if let stage1Baseline { capturePipeline.stage1Baselines[jobUID] = stage1Baseline }
        let needsAudio = stage == .stage15AudioSTT || stage == .stage25Enrichment || stage == .stage35TranslationQA
        let media = job.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
        pipelineIssue = nil
        let snapshot = StagePreparation(
            inputs: stageCacheInputs(for: job),
            cueSpans: stage == .stage15AudioSTT || stage == .stage25Enrichment ? transcriptCueSpans(for: jobUID) : [],
            audioPath: media.isEmpty ? nil : media
        )
        if needsAudio && (!job.enableAudioCrossCheck || media.isEmpty) {
            launch(self, snapshot)
            return
        }

        let dvdTitle = needsAudio && job.inputSourceKind == .dvdVideoTS ? job.dvdTitleNumber : nil
        let stages = stage == .stage1CueDetection ? pipelineStages(for: job) : [stage]
        let bitmap = stage == .stage1CueDetection && job.inputSourceKind.isBitmapSubtitle
        let stale = job.staleStages
        let prior = extractionTask
        extractionRunToken &+= 1
        let token = extractionRunToken
        extractionJobUID = jobUID
        extractionErrorMessage = nil
        activeRunningStage = stage
        capturePipeline.prepareProgress(stage, jobUID: jobUID)
        let run = activityCenter.batch[jobUID] ?? activity(stage.title, page: job.inputSourceKind.isBitmapSubtitle ? .bitmapSubs : .captureQueue, jobUID: jobUID) { [weak self] in
            self?.stopExtraction()
        }
        activityCenter.extraction = run
        run.beginStep(stage.title, step: "Checking cache and engines…")
        workerProcessBox = run.workerBox()
        isExtracting = true
        extractionTask = Task { [weak self, stageCache] in
            await prior?.value
            await self?.waitForCacheWrites()
            guard let self, !Task.isCancelled, self.extractionRunToken == token else { return }
            let fixture = SelfTest.fixtureReadiness
            async let readiness: Void = fixture == nil
                ? self.engines.refreshReadiness(for: stages, modelCache: self.modelCache) : ()
            let prepared = await snapshot.load(
                cache: stageCache, jobUID: jobUID, stage: stage, stale: stale,
                forceRerun: forceRerun, dvdTitle: dvdTitle
            )
            await readiness
            guard !Task.isCancelled, self.extractionRunToken == token else { return }
            self.extractionTask = nil
            defer {
                if self.extractionTask == nil {
                    if stage1Baseline != nil { self.capturePipeline.stage1Baselines[jobUID] = nil }
                    self.endExtractionActivity()
                    self.extractionJobUID = nil
                    self.activeRunningStage = nil
                    self.isExtracting = false
                }
            }
            guard let current = self.fetchJob(uid: jobUID), current.staleStages == stale,
                  self.stageCacheInputs(for: current) == snapshot.inputs,
                  stage != .stage1CueDetection || self.pipelineStages(for: current) == stages,
                  current.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines) == media,
                  dvdTitle == nil || dvdTitle == current.dvdTitleNumber else {
                let message = "The job changed while its cache was loading. Start extraction again."
                if stage1Baseline != nil, let job = self.fetchJob(uid: jobUID) {
                    self.rejectStage1Replacement(job, message: message)
                } else {
                    self.extractionErrorMessage = message
                }
                return
            }
            if let stage1Baseline {
                guard self.flushPendingCueEdits(),
                      stage1Baseline.matches(CueBatchState(current, cues: self.fetchCues(for: jobUID), importedDocument: true))
                else {
                    self.rejectStage1Replacement(current)
                    return
                }
            }
            if let issue = self.firstPipelineIssue(stages: stages, bitmap: bitmap, inputs: snapshot.inputs, fixture: fixture) {
                self.pipelineIssue = issue
                self.extractionErrorMessage = issue.detail
                return
            }
            if forceRerun { self.invalidateStageCache(from: stage, for: jobUID) }
            launch(self, prepared)
        }
    }
}

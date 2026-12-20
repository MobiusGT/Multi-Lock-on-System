import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Review counts plus the QC and honorifics inputs for one job, read off the main actor.
nonisolated struct SeasonProgressCueDigest: Sendable {
    var cueCount = 0
    var reviewableCount = 0
    var flaggedCount = 0
    var approvedTextCount = 0
    var approvedTimingCount = 0
    var subtitleRevision: Int?
    var qcInputs: [SubtitleQCCueInput] = []
    var honorifics: [HonorificsExportCue] = []
}

/// Reads each job's cues in a dedicated context, off the main actor. Only values leave the actor.
@ModelActor
private actor SeasonProgressCueReader {
    func read(jobUIDs: [UUID]) throws -> [UUID: SeasonProgressCueDigest] {
        var out: [UUID: SeasonProgressCueDigest] = [:]
        for jobUID in jobUIDs {
            try Task.checkCancellation()
            let descriptor = FetchDescriptor<SubtitleCue>(
                predicate: #Predicate { $0.jobUID == jobUID }, sortBy: [SortDescriptor(\.index)]
            )
            let records = try modelContext.fetch(descriptor)
            let table = ExportCueTable(records)
            try Task.checkCancellation()
            var digest = SeasonProgressCueDigest(
                cueCount: records.count,
                subtitleRevision: records.isEmpty ? nil : table.subtitleRevision,
                qcInputs: table.inputs,
                honorifics: table.honorifics
            )
            for cue in records {
                if cue.isFlagged { digest.flaggedCount += 1 }
                guard !cue.isNoise else { continue }
                digest.reviewableCount += 1
                if cue.userApprovedText { digest.approvedTextCount += 1 }
                if cue.userApprovedTiming { digest.approvedTimingCount += 1 }
            }
            out[jobUID] = digest
        }
        return out
    }
}

/// Everything about one job the matrix needs, copied on the main actor.
nonisolated struct SeasonProgressJobSnapshot: Sendable {
    var input: EpisodeProgressInput
    let cacheInputs: StageCacheInputs
    let explicitlyStale: Set<PipelineStage>
    let openingTemplatePath: String?
    let endingTemplatePath: String?
    let sourcePath: String
    let mediaPath: String
    let durationMs: Int
    let createdAt: Date
    let globalTimingOffsetMs: Int
    let assStyleOptions: ASSStyleOptions
    let assStyleProfile: ShowPresetASSStyleProfile?
    let speakerStyleOverrides: [String: CharacterDialogueStyleOverride]
    let staffCredits: ShowStaffCredits?
    let chapters: [MediaChapter]
    let honorificsPolicy: HonorificsPolicy
    let customHonorifics: [CustomHonorificRule]
    let honorificsEngine: HonorificsExportEngine
}

extension EpisodeJobPhase {
    init(_ status: JobStatus) {
        switch status {
        case .queued: self = .queued
        case .extracting: self = .extracting
        case .pausedRateLimited: self = .paused
        case .completed: self = .completed
        case .failed: self = .failed
        }
    }
}

extension AppModel {
    // MARK: Refresh

    func cancelSeasonProgress() {
        seasonProgressTask?.cancel()
        seasonProgressTask = nil
        seasonProgressGeneration &+= 1
        isComputingSeasonProgress = false
    }

    /// Snapshots every queued job on the main actor, then reads cues, Stage Cache states, Theater QC notes and
    /// export evidence and runs Pre-Export Subtitle QC off it. A newer request or hiding the matrix cancels this one.
    func refreshSeasonProgress(debounce: Bool = false) {
        guard flushPendingCueEdits() else { return }
        cancelSeasonProgress()
        let generation = seasonProgressGeneration
        seasonProgressErrorMessage = nil

        let snapshots = seasonProgressSnapshots()
        guard !snapshots.isEmpty else {
            seasonProgressSummary = .empty
            seasonProgressPresetFilter = nil
            return
        }

        isComputingSeasonProgress = true
        let container = container
        let root = presetAssetsRootDirectory
        seasonProgressTask = Task { [weak self] in
            do {
                if debounce { try await Task.sleep(for: .milliseconds(250)) }
                await self?.waitForCacheWrites()
                try Task.checkCancellation()
                let digests = try await SeasonProgressCueReader(modelContainer: container)
                    .read(jobUIDs: snapshots.map(\.input.jobID))
                let summary = try await Self.evaluateSeasonProgress(snapshots, digests: digests, rootDirectory: root)
                guard let self, self.seasonProgressGeneration == generation else { return }
                self.seasonProgressSummary = summary
                if let filter = self.seasonProgressPresetFilter, !summary.presets.contains(where: { $0.id == filter }) {
                    self.seasonProgressPresetFilter = nil
                }
                self.isComputingSeasonProgress = false
                self.seasonProgressTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.seasonProgressGeneration == generation else { return }
                self.seasonProgressErrorMessage = error.localizedDescription
                self.isComputingSeasonProgress = false
                self.seasonProgressTask = nil
            }
        }
    }

    private func seasonProgressSnapshots() -> [SeasonProgressJobSnapshot] {
        let presets = fetchPresets()
        return orderedQueueJobs().map { job in
            let preset = job.presetUID.flatMap { uid in presets.first { $0.uid == uid } }
                ?? presets.first { $0.name == job.presetName } ?? presets.first
            let plan = bitmapPipelinePlan(for: job)
            let chapters = job.probedChapters
            let isRunning = isExtracting && extractionJobUID == job.uid
            let input = EpisodeProgressInput(
                jobID: job.uid,
                episodeTitle: job.title,
                presetID: preset?.uid,
                presetName: preset?.name ?? job.presetName,
                phase: EpisodeJobPhase(job.status),
                runningStage: isRunning ? activeRunningStage : nil,
                isBitmapSource: job.inputSourceKind.isBitmapSubtitle,
                isStandaloneBitmap: plan.isStandaloneBitmapMode,
                runsAudioSTT: plan.runsAudioSTT,
                runsStage2: plan.runsStage2VLM,
                runsStage25: plan.runsStage25Enrichment,
                cueCount: job.cueCount,
                flaggedCueCount: job.flaggedCount,
                chapterCount: chapters.count,
                hasOpeningChapter: chapters.contains { $0.kind == .opening },
                hasEndingChapter: chapters.contains { $0.kind == .ending }
            )
            return SeasonProgressJobSnapshot(
                input: input,
                cacheInputs: stageCacheInputs(for: job),
                explicitlyStale: job.staleStages,
                openingTemplatePath: preset?.openingTemplateASSPath,
                endingTemplatePath: preset?.endingTemplateASSPath,
                sourcePath: job.sourcePath,
                mediaPath: job.effectiveMediaPath,
                durationMs: max(0, Int((job.durationSeconds * 1_000).rounded())),
                createdAt: job.createdAt,
                globalTimingOffsetMs: preset?.assStyleOptions.globalTimingOffsetMs ?? 0,
                assStyleOptions: preset?.assStyleOptions ?? .default,
                assStyleProfile: preset?.assStyleProfile,
                speakerStyleOverrides: preset?.characterSheet.speakerDialogueStyleOverrides ?? [:],
                staffCredits: preset.flatMap { $0.staffCredits.isEmpty ? nil : $0.staffCredits },
                chapters: chapters,
                honorificsPolicy: preset?.honorificsPolicy ?? .flagMismatches,
                customHonorifics: preset?.customHonorifics ?? [],
                honorificsEngine: HonorificsExportEngine(
                    policy: preset?.honorificsPolicy ?? .flagMismatches,
                    customHonorifics: preset?.customHonorifics ?? [],
                    glossary: preset?.glossaryEntries ?? []
                )
            )
        }
    }

    // MARK: Off-main evaluation

    @concurrent
    nonisolated private static func evaluateSeasonProgress(
        _ snapshots: [SeasonProgressJobSnapshot],
        digests: [UUID: SeasonProgressCueDigest],
        rootDirectory: URL
    ) async throws -> SeasonProgressSummary {
        let cache = StageCacheManager(rootDirectory: rootDirectory)
        let themes = ZGMFXLocalStore(rootDirectory: rootDirectory)
        var signatureCounts: [UUID: Int] = [:]
        var inputs: [EpisodeProgressInput] = []
        inputs.reserveCapacity(snapshots.count)

        for snapshot in snapshots {
            try Task.checkCancellation()
            var input = snapshot.input
            input.stageStates = cache.evaluateStates(
                jobUID: input.jobID, inputs: snapshot.cacheInputs, explicitlyStale: snapshot.explicitlyStale
            )

            if let digest = digests[input.jobID] {
                input.cueCount = digest.cueCount
                input.reviewableCueCount = digest.reviewableCount
                input.flaggedCueCount = digest.flaggedCount
                input.approvedTextCount = digest.approvedTextCount
                input.approvedTimingCount = digest.approvedTimingCount
                input.currentSubtitleRevision = digest.subtitleRevision
                // Same checks as Pre-Export Subtitle QC; the export sheet adds the [V4+ Styles] reference check.
                let report = SubtitleQCLinter.lint(cues: digest.qcInputs, globalTimingOffsetMs: snapshot.globalTimingOffsetMs)
                input.preExportQCErrors = report.errorCount
                input.preExportQCWarnings = report.warningCount
                if digest.cueCount > 0, let analysis = try? snapshot.honorificsEngine.analyze(digest.honorifics) {
                    input.honorificVariantCueCount = analysis.hasHonorificVariants ? analysis.affectedCueIDs.count : 0
                }
            }
            try Task.checkCancellation()

            do {
                let theaterStore = TheaterQCNoteStore.forJob(input.jobID, rootDirectory: rootDirectory)
                let notes = try theaterStore.load()
                input.openTheaterQCNotes = notes.count { !$0.isResolved }
                input.resolvedTheaterQCNotes = notes.count(where: \.isResolved)
                if let progress = try? theaterStore.loadViewingProgress() {
                    input.hasCompletedFullViewing = progress.hasCompletedFullViewing
                    input.watchedFraction = progress.watchedFraction
                }
            } catch {
                input.theaterQCNotesUnreadable = true
            }

            input.openingTemplate = templateStatus(snapshot.openingTemplatePath)
            input.endingTemplate = templateStatus(snapshot.endingTemplatePath)
            if let presetID = input.presetID {
                if signatureCounts[presetID] == nil {
                    signatureCounts[presetID] = themes.loadSignatures(presetUID: presetID).count
                }
                input.themeSignatureCount = signatureCounts[presetID] ?? 0
            }
            let records = (try? EpisodeExportRecordStore.forJob(input.jobID, rootDirectory: rootDirectory).list()) ?? []
            input.exportRecords = records
            input.latestExportRecord = records.first

            if let currentRevision = input.currentSubtitleRevision {
                let referenceRecord = EpisodeExportRecordStore.resolveEffectiveRecord(
                    from: records,
                    currentMasteringFingerprint: nil,
                    currentSubtitleRevision: currentRevision
                ) ?? records.first
                let summary = referenceRecord?.masteringInputsSummary
                let sourceFP: String? = {
                    let path = snapshot.mediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
                    return (try? ZGMFXMediaFingerprint.make(
                        fileURL: URL(fileURLWithPath: path), durationMs: snapshot.durationMs
                    ))?.partialHash
                }()
                let chapterInputs = summary?.exportedChapters ?? snapshot.chapters.map(MasteringChapterInput.init)
                let fontInputs = (summary?.fontAttachmentPaths ?? []).map(MasteringFontAttachmentInput.from(filePath:))
                let defaultLang = summary?.defaultTrackLanguage
                    ?? ((summary?.dualHonorificsEnabled == true && snapshot.honorificsPolicy == .keep) ? "enm" : "eng")
                let fpInput = MasteringFingerprintInput(
                    subtitleRevision: currentRevision,
                    assStyleOptions: snapshot.assStyleOptions,
                    assStyleProfile: snapshot.assStyleProfile,
                    staffCredits: snapshot.staffCredits,
                    chapters: chapterInputs,
                    fontAttachments: fontInputs,
                    honorifics: MasteringHonorificsInput(
                        dualTracksEnabled: summary?.dualHonorificsEnabled ?? false,
                        policy: snapshot.honorificsPolicy,
                        defaultTrackLanguage: defaultLang,
                        customHonorifics: snapshot.customHonorifics
                    ),
                    sourceMediaFingerprint: sourceFP,
                    speakerStyleOverrides: snapshot.speakerStyleOverrides
                )
                input.currentMasteringFingerprint = MasteringOperationsEngine.computeMasteringFingerprint(fpInput).hex
            }

            if let effective = EpisodeExportRecordStore.resolveEffectiveRecord(
                from: records,
                currentMasteringFingerprint: input.currentMasteringFingerprint,
                currentSubtitleRevision: input.currentSubtitleRevision
            ) {
                input.recordedOutputExistsOnDisk = effective.recordedOutputExistsOnDisk()
            } else {
                input.exportedFilename = exportedFilename(for: snapshot)
            }
            inputs.append(input)
        }
        try Task.checkCancellation()
        return SeasonProgressMatrixEngine.evaluate(inputs: inputs)
    }

    nonisolated private static func templateStatus(_ path: String?) -> EpisodeTemplateStatus {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return .none }
        return FileManager.default.fileExists(atPath: path) ? .ready : .missingFile
    }

    /// The first file the export sheet writes into its default folder (the source's parent) that is newer than
    /// the job. Exports saved to another folder are not detected.
    nonisolated private static func exportedFilename(for snapshot: SeasonProgressJobSnapshot) -> String? {
        let source = snapshot.sourcePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return nil }
        let directory = URL(fileURLWithPath: source).deletingLastPathComponent()
        let names = SeasonProgressMatrixEngine.exportCandidateFilenames(
            sourcePath: source, mediaPath: snapshot.mediaPath, title: snapshot.input.episodeTitle
        )
        for name in names {
            let url = directory.appending(path: name, directoryHint: .notDirectory)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified >= snapshot.createdAt else { continue }
            return name
        }
        return nil
    }

    // MARK: Next Action

    /// Selects the episode and opens the place that finishes its next step. Nothing runs automatically.
    func performSeasonNextAction(_ action: SeasonNextActionKind, jobID: UUID) {
        guard action != .ready, flushPendingCueEdits(), fetchJob(uid: jobID) != nil else { return }
        selectedJobUID = jobID
        switch action {
        case .extract:
            // The selected job's frame, zones and Extract controls replace the Season panel.
            sidebar = .captureQueue
            showSeasonConsistency = false
        case .reviewFlagged:
            selectedCueUID = nil
            reviewFilter = .flaggedOnly
            sidebar = .flaggedReview
        case .resolveTheaterQC:
            openTheaterQC(scope: .job(jobID))
            if theaterQC == nil {
                seasonProgressErrorMessage = "Theater QC Mode can’t play this episode’s media. Choose a playable video for the job, then try again."
            }
        case .fixPreExportQC, .exportMaster:
            exportTriggerCount += 1
        case .ready:
            break
        }
    }
}

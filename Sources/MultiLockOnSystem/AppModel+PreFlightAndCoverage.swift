import AppKit
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData

// MARK: - 12-21a Source Pre-Flight, Broadcast Captions, SoundAnalysis SDH & Coverage Inspector (AppModel)

/// Sheet request for Full Source Pre-Flight (`Capture & Queue` ⌘1).
struct SourcePreFlightRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let jobUID: UUID
}

/// Scope for Subtitle Coverage Inspector & SoundAnalysis SDH (`Flagged Review` ⌘3 / `Sub Compare` ⌘6).
enum CoverageInspectorScope: Equatable, Hashable, Sendable {
    case job(UUID)
    case subCompareSession(UUID)

    var storageKeyID: UUID {
        switch self {
        case .job(let uid): uid
        case .subCompareSession(let id): id
        }
    }
}

/// Sheet request for `SubtitleCoverageInspectorSheetView`.
struct CoverageInspectorRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let scope: CoverageInspectorScope
    let workspaceTitle: String
}

/// Snapshot of inserted opt-in SDH cues for exact single-step `⌘Z` undo/redo in SwiftData.
private struct InsertedSDHCueSnapshot: Sendable {
    let uid: UUID
    let event: SoundEventCue
}

extension AppModel {
    // MARK: - Full Source Pre-Flight

    func cancelSourcePreFlight() {
        preFlightID = UUID()
        activityCenter.preFlight?.finish()
        preFlightTask?.cancel()
        preFlightTask = nil
        isRunningPreFlight = false
    }

    /// Runs Full Source Pre-Flight off `@MainActor` (CropBlock letterbox/pillarbox detection,
    /// embedded-vs-hardsub guidance, commentary warnings, Episode 1 season-baseline drift,
    /// `MediaIntegrityScanner`, and `ContactSheetGenerator` under `Cache/<id>/preflight/`).
    func runSourcePreFlight(
        forJob jobUID: UUID,
        runIntegrityScan: Bool = true,
        integrityMode: MediaIntegrityScanMode = .demuxOnly,
        generateContactSheet: Bool = true
    ) {
        cancelSourcePreFlight()
        guard let job = fetchJob(uid: jobUID) else {
            preFlightErrorMessage = "Selected episode job is no longer in the queue."
            return
        }

        preFlightErrorMessage = nil
        isRunningPreFlight = true

        let preset = resolvedPreset(for: job)
        let preferredLang = preset?.sourceLanguage ?? "jpn"
        let mediaSource = job.resolvedMediaSourceDescriptor.flatMap { VoiceClipAuditionService.mediaSource(from: $0) }
        let probedInfo = job.probedMediaInfo
        let episodeTitle = job.title

        // Gather sibling jobs in the same Show Preset ordered naturally so Episode 1 acts as season baseline.
        let siblingJobs = fetchJobs()
            .filter { other in
                if let pUID = preset?.uid {
                    return other.presetUID == pUID || other.presetName == preset?.name
                }
                return other.presetName == job.presetName
            }
            .sorted { lhs, rhs in
                if lhs.queueOrder != rhs.queueOrder { return lhs.queueOrder < rhs.queueOrder }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }

        let seasonSnapshots: [SeasonBaselineEpisodeSnapshot] = siblingJobs.map { ep in
            SeasonBaselineEpisodeSnapshot(
                id: ep.uid,
                title: ep.title,
                episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: ep.title),
                probedInfo: ep.probedMediaInfo,
                cropDetection: preFlightReportByJobUID[ep.uid]?.cropDetection
            )
        }

        let layout = projectStorage
        let request = SourcePreFlightService.Request(
            episodeID: jobUID,
            episodeTitle: episodeTitle,
            mediaSource: mediaSource,
            probedInfo: probedInfo,
            preferredLanguage: preferredLang,
            seasonSnapshots: seasonSnapshots,
            explicitBaselineID: nil,
            storageLayout: layout,
            runIntegrityScan: runIntegrityScan,
            integrityMode: integrityMode,
            generateContactSheet: generateContactSheet
        )

        startPreFlightWork(jobUID: jobUID) { progress in
            try await SourcePreFlightService.run(request, onProgress: progress)
        }
    }

    func startPreFlightWork(jobUID: UUID, run: @escaping @Sendable (
        @escaping @Sendable (Double, String) -> Void
    ) async throws -> SourcePreFlightReport) {
        activityCenter.preFlight?.finish()
        preFlightTask?.cancel()
        let id = UUID()
        preFlightID = id
        isRunningPreFlight = true
        let runActivity = activity("Source Pre-Flight", page: .captureQueue, jobUID: jobUID) { [weak self] in self?.cancelSourcePreFlight() }
        activityCenter.preFlight = runActivity
        preFlightTask = runActivity.task { [weak self] in
            guard let model = self else { return }
            do {
                let report = try await run { [weak model] fraction, status in
                    Task { @MainActor in
                        guard let model, model.preFlightID == id, model.isRunningPreFlight else { return }
                        runActivity.report(status, fraction: fraction)
                    }
                }
                guard !Task.isCancelled, model.preFlightID == id else { return }
                model.preFlightReportByJobUID[jobUID] = report
                model.isRunningPreFlight = false
                model.preFlightTask = nil
            } catch is CancellationError {
                guard model.preFlightID == id else { return }
                model.isRunningPreFlight = false
                model.preFlightTask = nil
            } catch {
                guard model.preFlightID == id else { return }
                model.isRunningPreFlight = false
                runActivity.fail(error)
                model.preFlightErrorMessage = error.localizedDescription
                model.preFlightTask = nil
            }
        }
    }

    /// Strictly opt-in: applies CropBlock's suggested Bottom (and optional Top) crop zones to a
    /// Show Preset as one single atomic `⌘Z` undo step. Never called implicitly.
    @discardableResult
    func applySuggestedCropZones(
        _ detection: CropBlockDetectionResult,
        toPresetUID presetUID: UUID,
        includeTopZone: Bool = true,
        undoManager: UndoManager? = nil
    ) -> Bool {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return false }
        let previousBottom = preset.bottomZone
        let previousTop = preset.topZone
        let nextBottom = detection.suggestedBottomCropZone.clamped()
        let nextTop = (includeTopZone && preset.hasTopZone) ? detection.suggestedTopCropZone.clamped() : previousTop

        guard previousBottom != nextBottom || previousTop != nextTop else { return false }
        applyPresetCropZonesAtomically(
            bottomZone: nextBottom,
            topZone: nextTop,
            previousBottom: previousBottom,
            previousTop: previousTop,
            presetUID: presetUID,
            undoManager: undoManager
        )
        return true
    }

    private func applyPresetCropZonesAtomically(
        bottomZone: NormalizedRect,
        topZone: NormalizedRect,
        previousBottom: NormalizedRect,
        previousTop: NormalizedRect,
        presetUID: UUID,
        undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        preset.bottomZone = bottomZone
        preset.topZone = topZone
        try? container.mainContext.save()
        markDownstreamCachesStale(for: presetUID, stages: [.stage1CueDetection, .stage2VisionOCR])

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.applyPresetCropZonesAtomically(
                bottomZone: previousBottom,
                topZone: previousTop,
                previousBottom: bottomZone,
                previousTop: topZone,
                presetUID: presetUID,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName("Apply Suggested Crop Zone")
    }

    // MARK: - Broadcast Captions (.scc / ARIB STD-B24) Import & 12-20c Translate CC Handoff

    /// Imports an EIA-608 `.scc` or ARIB STD-B24 broadcast caption file into the Coverage Inspector CC lane.
    @discardableResult
    func importBroadcastCaptions(
        from url: URL,
        for scope: CoverageInspectorScope
    ) async -> BroadcastCaptionParseResult? {
        soundEventErrorMessage = nil
        do {
            let result = try await BackgroundIO.run { try BroadcastCaptionParser.parseFile(at: url) }
            guard !Task.isCancelled else { return nil }
            broadcastCCCuesByScopeID[scope.storageKeyID] = result.cues
            broadcastCCSourceLabelByScopeID[scope.storageKeyID] = url.lastPathComponent
            if result.cues.isEmpty {
                soundEventErrorMessage = result.warnings.first ?? "No captions decoded from \(url.lastPathComponent)."
            } else {
                soundEventStatusMessage = "Loaded \(result.cues.count) \(result.standard.title) captions from \(url.lastPathComponent)."
            }
            return result
        } catch {
            soundEventErrorMessage = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
            return nil
        }
    }

    /// Hands off imported Broadcast Captions directly into `AI Drafts` (`⌘8`) **Translate CC** mode (12-20c).
    func handoffBroadcastCaptionsToTranslateCC(for scope: CoverageInspectorScope) {
        let cues = broadcastCCCuesByScopeID[scope.storageKeyID] ?? []
        guard !cues.isEmpty else { return }
        let label = broadcastCCSourceLabelByScopeID[scope.storageKeyID] ?? "Broadcast CC"

        relayPrimaryCues = cues.map { $0.toRelaySourceCue() }
        relayPrimarySourceLabel = label
        relaySourceLanguageCode = cues.first?.languageCode ?? "jpn"
        relayDraftItems = []
        relayOmittedIntervals = []
        relaySelectedCueID = nil
        relayErrorMessage = nil
        relayStatusMessage = "Loaded \(cues.count) broadcast captions from \(label) into Translate CC."
        aiDraftsWorkspaceMode = .translateCC

        switch scope {
        case .job(let uid):
            relayTargetApplyScope = .job(uid)
        case .subCompareSession(let id):
            relayTargetApplyScope = .subCompareSession(id)
        }
        sidebar = .aiDrafts
    }

    // MARK: - Subtitle Coverage Inspector & Timing Heatmap

    func coverageScopeTitle(_ scope: CoverageInspectorScope) -> String {
        switch scope {
        case .job(let uid):
            fetchJob(uid: uid)?.title ?? "Active Extraction Job"
        case .subCompareSession:
            subCompareSessionTitle
        }
    }

    func coverageMediaSource(for scope: CoverageInspectorScope) -> (source: MediaSource?, audioTrackOrdinal: Int?) {
        switch scope {
        case .job(let uid):
            guard let job = fetchJob(uid: uid) else { return (nil, nil) }
            let src = job.resolvedMediaSourceDescriptor.flatMap { VoiceClipAuditionService.mediaSource(from: $0) }
            return (src, job.selectedAudioTrackIndex)
        case .subCompareSession:
            if let desc = subCompareMediaSourceDescriptor,
               let src = VoiceClipAuditionService.mediaSource(from: desc)
            {
                return (src, subComparePlayer.selectedAudioTrackOrdinal)
            }
            if let url = subCompareVideoURL, FileManager.default.fileExists(atPath: url.path) {
                return (.file(url), subComparePlayer.selectedAudioTrackOrdinal)
            }
            if let linkedUID = subCompareTracks.compactMap(\.sourceJobUID).first,
               let job = fetchJob(uid: linkedUID),
               let src = job.resolvedMediaSourceDescriptor.flatMap({ VoiceClipAuditionService.mediaSource(from: $0) })
            {
                return (src, job.selectedAudioTrackIndex)
            }
            return (nil, nil)
        }
    }

    /// Builds a synchronized 7-lane `SubtitleCoverageReport` for an Extraction Job or Sub Compare session.
    func buildCoverageReport(for scope: CoverageInspectorScope) -> SubtitleCoverageReport {
        let keyID = scope.storageKeyID
        let ccCues = broadcastCCCuesByScopeID[keyID] ?? []
        let soundEvents = soundEventsByScopeID[keyID] ?? []

        switch scope {
        case .job(let uid):
            let job = fetchJob(uid: uid)
            let cues = fetchCues(for: uid)
            let sttSegments = stageCache.loadStage15STT(jobUID: uid) ?? []
            let dialogueInputs = cues.map { cue in
                CoverageCueInput(
                    id: cue.uid,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: cue.editedText.isEmpty ? cue.engineBText : cue.editedText,
                    zone: cue.zoneRaw == ZoneKind.top.rawValue ? .top : .bottom,
                    isTypeset: cue.isSign,
                    isNoise: cue.isNoise
                )
            }
            let durationMs = max(0, Int(((job?.durationSeconds ?? 0) * 1000.0).rounded()))
            return SubtitleCoverageInspectorEngine.analyze(
                SubtitleCoverageInput(
                    durationMs: durationMs,
                    speechSegments: sttSegments,
                    dialogueCues: dialogueInputs,
                    embeddedCues: [],
                    broadcastCCCues: ccCues,
                    soundEvents: soundEvents
                )
            )

        case .subCompareSession:
            let linkedJobUID = subCompareTracks.compactMap(\.sourceJobUID).first
            let sttSegments = linkedJobUID.flatMap { stageCache.loadStage15STT(jobUID: $0) } ?? subCompareWordTimedSegments
            let dialogueInputs: [CoverageCueInput] = subCompareRows.map { row in
                let isSign = SubtitleRelayTranslationEngine.isSignOrTypeset(
                    rawText: row.masterText,
                    styleName: nil,
                    actorName: nil
                )
                return CoverageCueInput(
                    id: row.id,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    text: row.masterText,
                    zone: row.masterText.contains("\\an8") ? .top : .bottom,
                    isTypeset: isSign,
                    isNoise: false
                )
            }
            let embeddedInputs: [CoverageCueInput] = subCompareOriginalCCCues.map { cue in
                CoverageCueInput(
                    id: cue.id,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: cue.text,
                    zone: cue.isTopZone ? .top : .bottom,
                    isTypeset: false,
                    isNoise: false
                )
            }
            let durationMs = max(
                subComparePlayer.durationMs,
                subCompareRows.map(\.masterEndMs).max() ?? 0
            )
            return SubtitleCoverageInspectorEngine.analyze(
                SubtitleCoverageInput(
                    durationMs: durationMs,
                    speechSegments: sttSegments,
                    dialogueCues: dialogueInputs,
                    embeddedCues: embeddedInputs,
                    broadcastCCCues: ccCues,
                    soundEvents: soundEvents
                )
            )
        }
    }

    func buildTimingHeatmap(
        for scope: CoverageInspectorScope,
        metricMode: TimingHeatmapMetricMode = .combined,
        bucketCount: Int = SubtitleTimingHeatmapEngine.defaultBucketCount
    ) -> TimingHeatmapReport {
        switch scope {
        case .job(let uid):
            let job = fetchJob(uid: uid)
            let cpsCeiling = Double(timingFixerReadingPreset.targetCPS)
            let cues = fetchCues(for: uid).map { cue in
                CoverageCueInput(
                    id: cue.uid,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: cue.editedText.isEmpty ? cue.engineBText : cue.editedText,
                    zone: cue.zoneRaw == ZoneKind.top.rawValue ? .top : .bottom,
                    isTypeset: cue.isSign,
                    isNoise: cue.isNoise
                )
            }
            let durationMs = max(0, Int(((job?.durationSeconds ?? 0) * 1000.0).rounded()))
            return SubtitleTimingHeatmapEngine.compute(
                cues: cues,
                durationMs: durationMs,
                bucketCount: bucketCount,
                cpsCeiling: cpsCeiling,
                metricMode: metricMode
            )

        case .subCompareSession:
            let cpsCeiling = Double(timingFixerReadingPreset.targetCPS)
            let cues = subCompareRows.map { row in
                CoverageCueInput(
                    id: row.id,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    text: row.masterText,
                    zone: row.masterText.contains("\\an8") ? .top : .bottom,
                    isTypeset: SubtitleRelayTranslationEngine.isSignOrTypeset(
                        rawText: row.masterText,
                        styleName: nil,
                        actorName: nil
                    ),
                    isNoise: false
                )
            }
            let durationMs = max(subComparePlayer.durationMs, cues.map(\.endMs).max() ?? 0)
            return SubtitleTimingHeatmapEngine.compute(
                cues: cues,
                durationMs: durationMs,
                bucketCount: bucketCount,
                cpsCeiling: cpsCeiling,
                metricMode: metricMode
            )
        }
    }

    /// Click-to-seek navigation from Coverage Inspector lanes, Sound Events, or Timing Heatmap hotspots.
    func seekFromCoverageInspector(toMs ms: Int, scope: CoverageInspectorScope) {
        let clamped = max(0, ms)
        switch scope {
        case .job(let uid):
            scrubTimestampByJob[uid] = Double(clamped) / 1000.0
            let cues = fetchCues(for: uid).filter { !$0.isNoise }
            if let containing = cues.first(where: { clamped >= $0.startMs && clamped <= $0.endMs }) {
                goToCue(containing.uid)
            } else if let nearest = cues.min(by: { abs($0.startMs - clamped) < abs($1.startMs - clamped) }) {
                goToCue(nearest.uid)
            }

        case .subCompareSession:
            if subComparePlayer.isFileLoaded {
                subComparePlayer.seek(toMs: clamped, exact: true)
            }
            if let containing = subCompareRows.first(where: { clamped >= $0.masterStartMs && clamped <= $0.masterEndMs }) {
                subCompareSelectedRowID = containing.id
            } else if let nearest = subCompareRows.min(by: { abs($0.masterStartMs - clamped) < abs($1.masterStartMs - clamped) }) {
                subCompareSelectedRowID = nearest.id
            }
        }
    }

    // MARK: - On-Device Apple SoundAnalysis Scan & Strictly Opt-In SDH Cue Insertion (⌘Z)

    func cancelSoundEventScan() {
        soundEventID = UUID()
        activityCenter.soundScan?.finish()
        soundEventTask?.cancel()
        soundEventTask = nil
        isScanningSoundEvents = false
    }

    func runSoundEventScan(for scope: CoverageInspectorScope) {
        cancelSoundEventScan()
        soundEventErrorMessage = nil
        soundEventStatusMessage = nil

        let (mediaSource, audioOrdinal) = coverageMediaSource(for: scope)
        guard let mediaSource else {
            soundEventErrorMessage = "Attach an available video/audio file before scanning on-device SoundAnalysis events."
            return
        }

        let existingWindows = existingCueTextWindows(for: scope)
        let keyID = scope.storageKeyID
        isScanningSoundEvents = true

        startSoundScanWork(keyID: keyID) { progress in
            try await SoundAnalysisSDHService.scanSDHEvents(
                source: mediaSource, audioTrackIndex: audioOrdinal, existingCues: existingWindows, onProgress: progress
            )
        }
    }

    func startSoundScanWork(keyID: UUID, run: @escaping @Sendable (
        @escaping @Sendable (Double) -> Void
    ) async throws -> [SoundEventCue]) {
        activityCenter.soundScan?.finish()
        soundEventTask?.cancel()
        let id = UUID()
        soundEventID = id
        isScanningSoundEvents = true
        let runActivity = activity("Sound Events", page: .captureQueue, jobUID: keyID) { [weak self] in self?.cancelSoundEventScan() }
        activityCenter.soundScan = runActivity
        soundEventTask = runActivity.task { [weak self] in
            guard let model = self else { return }
            do {
                let events = try await run { [weak model] fraction in
                    Task { @MainActor in
                        guard let model, model.soundEventID == id, model.isScanningSoundEvents else { return }
                        runActivity.report("Listening for sound events…", fraction: fraction)
                    }
                }
                guard !Task.isCancelled, model.soundEventID == id else { return }
                model.soundEventsByScopeID[keyID] = events
                model.isScanningSoundEvents = false
                model.soundEventStatusMessage = events.isEmpty
                    ? "On-device SoundAnalysis found no non-speech SDH sound events clearing the confidence threshold."
                    : "Detected \(events.count) on-device sound \(events.count == 1 ? "event" : "events"). Review and click Apply Selected SDH Cues (⌘Z) to insert."
                model.soundEventTask = nil
            } catch is CancellationError {
                guard model.soundEventID == id else { return }
                model.isScanningSoundEvents = false
                model.soundEventTask = nil
            } catch {
                guard model.soundEventID == id else { return }
                model.isScanningSoundEvents = false
                runActivity.fail(error)
                model.soundEventErrorMessage = error.localizedDescription
                model.soundEventTask = nil
            }
        }
    }

    func toggleSoundEventInclusion(eventID: UUID, for scope: CoverageInspectorScope) {
        let keyID = scope.storageKeyID
        guard var list = soundEventsByScopeID[keyID],
              let idx = list.firstIndex(where: { $0.id == eventID })
        else { return }
        list[idx].isIncluded.toggle()
        soundEventsByScopeID[keyID] = list
    }

    func setAllSoundEventsIncluded(_ included: Bool, for scope: CoverageInspectorScope) {
        let keyID = scope.storageKeyID
        guard var list = soundEventsByScopeID[keyID] else { return }
        for idx in list.indices {
            list[idx].isIncluded = included
        }
        soundEventsByScopeID[keyID] = list
    }

    /// Strictly opt-in: inserts the user-checked `SoundEventCue`s into the active Extraction Job
    /// or `Sub Compare` session as ONE single atomic `⌘Z` undo step. Never called implicitly.
    @discardableResult
    func applySelectedSDHCues(
        for scope: CoverageInspectorScope,
        undoManager: UndoManager? = nil
    ) -> Int {
        let selected = (soundEventsByScopeID[scope.storageKeyID] ?? []).filter(\.isIncluded)
        guard !selected.isEmpty else { return 0 }

        switch scope {
        case .job(let uid):
            let snapshots = selected.map { InsertedSDHCueSnapshot(uid: UUID(), event: $0) }
            return insertSDHCues(snapshots, intoJob: uid, undoManager: undoManager)
        case .subCompareSession:
            return insertSDHRowsIntoSubCompare(selected, undoManager: undoManager)
        }
    }

    /// Exports a standalone or dialogue-merged SDH subtitle track (`.ass` or `.srt`).
    func exportSDHTrack(
        for scope: CoverageInspectorScope,
        to url: URL,
        includeDialogue: Bool = false
    ) throws {
        let events = soundEventsByScopeID[scope.storageKeyID] ?? []
        let cues: [ExportableSubtitleCue]
        if includeDialogue {
            let dialogue = exportableDialogueCues(for: scope)
            cues = SoundEventPostProcessor.buildMergedSDHCues(dialogueCues: dialogue, sdhEvents: events)
        } else {
            cues = SoundEventPostProcessor.buildStandaloneSDHCues(from: events, includeOnlySelected: true)
        }
        let ext = url.pathExtension.lowercased()
        let content: String
        if ext == "srt" {
            content = SRTExporter.render(cues)
        } else {
            let options = SubtitleExportOptions(
                videoWidth: 1920,
                videoHeight: 1080,
                title: "\(coverageScopeTitle(scope)) — SDH"
            )
            content = ASSExporter.render(cues, options: options)
        }
        try content.write(to: url, atomically: true, encoding: .utf8)
        soundEventStatusMessage = "Exported \(cues.count) SDH cues to \(url.lastPathComponent)."
    }

    // MARK: - Private Atomic Undo & Snapshot Helpers

    private func existingCueTextWindows(for scope: CoverageInspectorScope) -> [ExistingCueTextWindow] {
        switch scope {
        case .job(let uid):
            return fetchCues(for: uid)
                .filter { !$0.isNoise }
                .map { ExistingCueTextWindow(startMs: $0.startMs, endMs: $0.endMs, text: $0.editedText.isEmpty ? $0.engineBText : $0.editedText) }
        case .subCompareSession:
            return subCompareRows.map { ExistingCueTextWindow(startMs: $0.masterStartMs, endMs: $0.masterEndMs, text: $0.masterText) }
        }
    }

    private func exportableDialogueCues(for scope: CoverageInspectorScope) -> [ExportableSubtitleCue] {
        switch scope {
        case .job(let uid):
            return fetchCues(for: uid)
                .filter { !$0.isNoise }
                .map { ExportableSubtitleCue(record: $0) }
        case .subCompareSession:
            return subCompareRows.enumerated().map { idx, row in
                ExportableSubtitleCue(
                    index: idx + 1,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    zone: row.masterText.contains("\\an8") ? .top : .bottom,
                    text: row.masterText
                )
            }
        }
    }

    private func insertSDHCues(
        _ snapshots: [InsertedSDHCueSnapshot],
        intoJob jobUID: UUID,
        undoManager: UndoManager?
    ) -> Int {
        guard !snapshots.isEmpty, flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return 0 }
        var insertedUIDs: [UUID] = []
        for snap in snapshots {
            let cue = SubtitleCue(
                uid: snap.uid,
                jobUID: jobUID,
                index: 1,
                startMs: snap.event.startMs,
                endMs: snap.event.endMs,
                zoneRaw: ZoneKind.top.rawValue,
                engineAText: snap.event.sdhLabel,
                engineBText: snap.event.sdhLabel,
                editedText: snap.event.sdhLabel,
                isItalic: true,
                isVerified: true
            )
            cue.sttSpeakerLabel = "SDH"
            cue.stage2Confidence = snap.event.confidence
            cue.userModifiedText = true
            cue.userModifiedTiming = true
            cue.userApprovedText = true
            cue.userApprovedTiming = true
            container.mainContext.insert(cue)
            insertedUIDs.append(snap.uid)
        }

        reindexJobCuesForSDH(for: job)
        do {
            try container.mainContext.save()
        } catch {
            for uid in insertedUIDs {
                if let cue = fetchCue(uid: uid) {
                    container.mainContext.delete(cue)
                }
            }
            soundEventErrorMessage = error.localizedDescription
            return 0
        }

        invalidateExportContext()
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.removeSDHCues(snapshots, fromJob: jobUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Apply Selected SDH Cues")
        return insertedUIDs.count
    }

    private func removeSDHCues(
        _ snapshots: [InsertedSDHCueSnapshot],
        fromJob jobUID: UUID,
        undoManager: UndoManager?
    ) {
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return }
        for snap in snapshots {
            if let cue = fetchCue(uid: snap.uid) {
                container.mainContext.delete(cue)
            }
        }
        reindexJobCuesForSDH(for: job)
        try? container.mainContext.save()
        invalidateExportContext()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            _ = model.insertSDHCues(snapshots, intoJob: jobUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Apply Selected SDH Cues")
    }

    private func reindexJobCuesForSDH(for job: ExtractionJob) {
        let allCues = fetchCues(for: job.uid).sorted {
            if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
            if $0.endMs != $1.endMs { return $0.endMs < $1.endMs }
            return $0.uid.uuidString < $1.uid.uuidString
        }
        for (offset, cue) in allCues.enumerated() {
            cue.index = offset + 1
        }
        job.cueCount = allCues.count
        job.flaggedCount = allCues.filter(\.isFlagged).count
    }

    private func insertSDHRowsIntoSubCompare(
        _ events: [SoundEventCue],
        undoManager: UndoManager?
    ) -> Int {
        guard !events.isEmpty else { return 0 }
        let previousRows = subCompareRows
        let previousSelected = subCompareSelectedRowID

        var nextRows = subCompareRows
        for event in events {
            var row = SubCompareRow(
                id: UUID(),
                rowIndex: nextRows.count + 1,
                cells: [:],
                status: .identical,
                masterText: "{\\i1}\(event.sdhLabel){\\i0}",
                masterStartMs: event.startMs,
                masterEndMs: event.endMs,
                timingSource: .manual,
                isReviewed: true,
                userApprovedText: true,
                userApprovedTiming: true
            )
            row.userModifiedText = true
            row.userModifiedTiming = true
            nextRows.append(row)
        }
        nextRows.sort {
            if $0.masterStartMs != $1.masterStartMs { return $0.masterStartMs < $1.masterStartMs }
            return $0.id.uuidString < $1.id.uuidString
        }
        for idx in nextRows.indices {
            nextRows[idx].rowIndex = idx + 1
        }

        replaceSubCompareRowsForSDH(
            with: nextRows,
            previousRows: previousRows,
            selectedID: nextRows.first?.id ?? previousSelected,
            previousSelectedID: previousSelected,
            undoManager: undoManager
        )
        return events.count
    }

    private func replaceSubCompareRowsForSDH(
        with newRows: [SubCompareRow],
        previousRows: [SubCompareRow],
        selectedID: UUID?,
        previousSelectedID: UUID?,
        undoManager: UndoManager?
    ) {
        subCompareRows = newRows
        subCompareSelectedRowID = selectedID
        subCompareOnSessionMutated?()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.replaceSubCompareRowsForSDH(
                with: previousRows,
                previousRows: newRows,
                selectedID: previousSelectedID,
                previousSelectedID: selectedID,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName("Apply Selected SDH Cues")
    }
}

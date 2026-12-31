import AppKit
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import UniformTypeIdentifiers

/// Source cue track used to seed `S-053` AI Draft generation.
enum AIDraftSourceKind: String, CaseIterable, Identifiable, Sendable {
    case activeJobSTT = "active_job_stt"
    case activeJobCues = "active_job_cues"
    case subCompareReference = "sub_compare_reference"
    case importedFile = "imported_file"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .activeJobSTT: "Active Job Audio STT / Transcript"
        case .activeJobCues: "Active Job Source Cues"
        case .subCompareReference: "Sub Compare Japanese / Original CC"
        case .importedFile: "Imported Japanese Subtitle File"
        }
    }
}

/// Editable draft cue row in the `S-053` AI Drafts workspace.
struct AIDraftCueRow: Identifiable, Equatable, Sendable {
    var id: String
    var index: Int
    var startMs: Int
    var endMs: Int
    var sourceText: String
    var englishText: String
    var romajiText: String
    var speakerLabel: String
    var confidence: Stage2ConfidenceTier
    var userModifiedText: Bool = false
    var userApprovedText: Bool = false
    var userApprovedTiming: Bool = false
    var isBookmarked: Bool = false

    var durationMs: Int {
        max(1, endMs - startMs)
    }

    var cps: Double {
        DialogueContextClipper.charactersPerSecond(text: englishText, durationMs: durationMs)
    }

    var formattedTimeRange: String {
        "\(SubtitleCue.formatMs(startMs)) → \(SubtitleCue.formatMs(endMs))"
    }

    init(
        id: String,
        index: Int,
        startMs: Int,
        endMs: Int,
        sourceText: String,
        englishText: String,
        romajiText: String,
        speakerLabel: String = "",
        confidence: Stage2ConfidenceTier = .medium
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs + 100, endMs)
        self.sourceText = sourceText
        self.englishText = englishText
        self.romajiText = romajiText
        self.speakerLabel = speakerLabel
        self.confidence = confidence
    }

    init(output: WorkerAIDraftCueOutput) {
        self.init(
            id: output.id,
            index: output.index,
            startMs: output.startMs,
            endMs: output.endMs,
            sourceText: output.sourceText,
            englishText: output.englishText,
            romajiText: output.romajiText,
            speakerLabel: output.speakerLabel,
            confidence: output.confidence
        )
    }
}

/// S-053 AI Drafts (`⌘8`) model operations: strictly opt-in English + ASCII Modified Hepburn Romaji
/// generation, `PsychoFrame` `.secondary` live preview, undoable editing/commit, and `.ass`-only export.
extension AppModel {
    func cancelAIDraftsBackgroundWork() {
        aiDraftsTask?.cancel()
        aiDraftsTask = nil
        aiDraftsProcessBox.terminateTreeAndClear()
        aiDraftsIsGenerating = false
        cancelRelayImport()
        cancelRelayTranslation()
    }

    /// Drafts belong to the episodes of one project. The chosen languages, models and options stay.
    func resetAIDraftsSession() {
        cancelAIDraftsBackgroundWork()
        aiDraftsProcessBox = WorkerProcessBox() // A canceled draft that ends later finds another box and writes nothing.
        aiDraftsUndoEpoch &+= 1
        aiDraftsSourceKind = .activeJobSTT
        aiDraftsImportedCues = []
        aiDraftsImportedSourceURL = nil
        aiDraftsImportedSourceLabel = ""
        aiDraftsRows = []
        aiDraftsSelectedRowID = nil
        aiDraftsErrorMessage = nil
        aiDraftsStatusMessage = nil
        aiDraftsWarningDismissed = false
        aiDraftsVideoURL = nil
        aiDraftsLastModelLabel = ""
        let player = aiDraftsPlayer
        Task { await player.teardown() }
        relayPrimaryCues = []
        relayPrimarySourceLabel = ""
        relayTranscriptCues = []
        relayTranscriptSourceLabel = ""
        relayTargetApplyScope = nil
        invalidateRelaySource()
        relayLastProviderLabel = ""
        relayStatusMessage = nil
    }

    func activeAIDraftsPreset() -> ShowPreset? {
        if let job = activeExportJob(), let preset = resolvedPreset(for: job) {
            return preset
        }
        if let uid = selectedPresetUID, let match = fetchPresets().first(where: { $0.uid == uid }) {
            return match
        }
        return resolvedSubComparePreset() ?? fetchPresets().first
    }

    /// Collects available source cues for the currently chosen `aiDraftsSourceKind` without making any network call.
    func collectAIDraftSourceCues() -> (cues: [WorkerAIDraftCueInput], label: String) {
        switch aiDraftsSourceKind {
        case .activeJobSTT:
            guard let job = activeExportJob() else { return ([], "No active job") }
            let cues = fetchCues(for: job.uid)
            let sttCues = cues.compactMap { cue -> WorkerAIDraftCueInput? in
                let text = cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !cue.isNoise else { return nil }
                return WorkerAIDraftCueInput(
                    id: cue.uid.uuidString,
                    index: cue.index,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: text,
                    speakerLabel: cue.sttSpeakerLabel.isEmpty ? nil : cue.sttSpeakerLabel
                )
            }
            if !sttCues.isEmpty {
                return (sttCues, "\(job.title) (Audio STT)")
            }
            // Fall back to Stage 1.5 cached transcript segments if job cues haven't been aligned yet
            if let cached = stageCache.loadStage15STT(jobUID: job.uid), !cached.isEmpty {
                let mapped = cached.enumerated().compactMap { offset, seg -> WorkerAIDraftCueInput? in
                    let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return nil }
                    return WorkerAIDraftCueInput(
                        id: seg.id.uuidString,
                        index: offset + 1,
                        startMs: seg.startMs,
                        endMs: seg.endMs,
                        text: text,
                        speakerLabel: seg.speakerLabel
                    )
                }
                return (mapped, "\(job.title) (Stage 1.5 Transcript)")
            }
            return ([], "\(job.title) (no transcript cues)")

        case .activeJobCues:
            guard let job = activeExportJob() else { return ([], "No active job") }
            let mapped = fetchCues(for: job.uid).compactMap { cue -> WorkerAIDraftCueInput? in
                let preferred = cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    : cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !preferred.isEmpty, !cue.isNoise, !ASSTagPreserver.isVectorDrawing(preferred) else { return nil }
                return WorkerAIDraftCueInput(
                    id: cue.uid.uuidString,
                    index: cue.index,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: preferred,
                    speakerLabel: cue.sttSpeakerLabel.isEmpty ? nil : cue.sttSpeakerLabel
                )
            }
            return (mapped, "\(job.title) (\(mapped.count) cues)")

        case .subCompareReference:
            if !subCompareOriginalCCCues.isEmpty {
                let mapped = subCompareOriginalCCCues.enumerated().compactMap { offset, cue -> WorkerAIDraftCueInput? in
                    let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty, !ASSTagPreserver.isVectorDrawing(text) else { return nil }
                    return WorkerAIDraftCueInput(
                        id: cue.id.uuidString,
                        index: offset + 1,
                        startMs: cue.startMs,
                        endMs: cue.endMs,
                        text: text,
                        speakerLabel: cue.actorName
                    )
                }
                return (mapped, subCompareOriginalCCSourceLabel ?? "Sub Compare Original CC")
            }
            let rowCues = subCompareRows.compactMap { row -> WorkerAIDraftCueInput? in
                let text = row.originalCC.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return WorkerAIDraftCueInput(
                    id: row.id.uuidString,
                    index: row.rowIndex,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    text: text,
                    speakerLabel: row.speakerLabel.isEmpty ? nil : row.speakerLabel
                )
            }
            return (rowCues, subCompareSessionTitle)

        case .importedFile:
            let label = aiDraftsImportedSourceLabel.isEmpty ? "No file imported" : aiDraftsImportedSourceLabel
            return (aiDraftsImportedCues, label)
        }
    }

    func importAIDraftsSourceFile(url: URL) {
        aiDraftsErrorMessage = nil
        do {
            let parsed = try SubtitleFileParser.parse(url: url)
            let mapped = parsed.enumerated().compactMap { offset, cue -> WorkerAIDraftCueInput? in
                let text = ASSTagPreserver.stripTags(cue.text).plainText
                guard !text.isEmpty, !ASSTagPreserver.isVectorDrawing(cue.rawText) else { return nil }
                return WorkerAIDraftCueInput(
                    id: cue.id.uuidString,
                    index: offset + 1,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: text,
                    speakerLabel: cue.actorName
                )
            }
            guard !mapped.isEmpty else {
                aiDraftsErrorMessage = "No dialogue cues found in \(url.lastPathComponent)."
                return
            }
            aiDraftsImportedCues = mapped
            aiDraftsImportedSourceURL = url
            aiDraftsImportedSourceLabel = url.lastPathComponent
            aiDraftsSourceKind = .importedFile
            aiDraftsStatusMessage = "Loaded \(mapped.count) source cues from \(url.lastPathComponent). Click Generate AI Draft when ready."
        } catch {
            aiDraftsErrorMessage = error.localizedDescription
        }
    }

    /// Strictly opt-in: uses Apple Intelligence or invokes `generate_ai_draft` in the Python worker using per-role credential isolation.
    func generateAIDraft(
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockResponses: [String]? = nil
    ) {
        guard !aiDraftsIsGenerating else { return }
        let collected = collectAIDraftSourceCues()
        guard !collected.cues.isEmpty else {
            aiDraftsErrorMessage = "No source transcript or Japanese subtitle cues found for “\(aiDraftsSourceKind.title)”. Extract Stage 1.5 STT or import a Japanese subtitle file first."
            return
        }

        let target: LinePolishProviderTarget
        let launch: WorkerLaunchConfiguration?
        let workerModel: String
        do {
            (target, launch) = try textEngineLaunch(override: launchOverride, mocked: mockResponses != nil)
            workerModel = try target.workerModel
        } catch {
            aiDraftsErrorMessage = error.localizedDescription
            return
        }

        let effectiveEngine: String = {
            if (target.engine == "openAICustom" || target.engine == "cloudLLM"),
               target.model.lowercased().contains("claude")
            {
                return "anthropic"
            }
            return target.engine
        }()

        let preset = activeAIDraftsPreset()
        let glossary = (preset?.glossaryEntries ?? []).map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }
        let payload = WorkerGenerateAIDraftPayload(
            engine: effectiveEngine,
            model: workerModel,
            baseURL: target.baseURL,
            temperature: 0.25,
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            honorificsPolicy: (preset?.honorificsPolicy ?? .flagMismatches).rawValue,
            glossary: glossary,
            cues: collected.cues,
            maxRateLimitWaitSeconds: engines.configuration.geminiMaxRateLimitWaitSeconds,
            mockResponses: mockResponses
        )

        // 21v (S-187): what the user edits or approves while the model works is worth more than its answer.
        let source = (kind: aiDraftsSourceKind, label: collected.label, rows: aiDraftsRows)
        aiDraftsIsGenerating = true
        aiDraftsErrorMessage = nil
        aiDraftsStatusMessage = nil
        let run = activity("AI Draft", page: .aiDrafts, jobUID: selectedJobUID, step: "Generating \(collected.cues.count) cues with \(target.model)…")
        let procBox = run.workerBox()
        aiDraftsProcessBox = procBox

        aiDraftsTask?.cancel()
        aiDraftsTask = run.task { [weak self] in
            guard let self else { return }
            defer {
                if self.aiDraftsProcessBox === procBox {
                    if !Task.isCancelled { run.finish(error: self.aiDraftsErrorMessage) }
                    self.aiDraftsTask = nil
                    self.aiDraftsIsGenerating = false
                }
            }

            let timeoutSeconds = max(330, ((collected.cues.count + 24) / 25) * 90)
            do {
                let result: WorkerGenerateAIDraftResult
                if let launch {
                    let execution = try await WorkerProcessClient.execute(
                        request: .generateAIDraft(payload),
                        launch: launch,
                        processBox: procBox,
                        deadline: LocalLLMSupport.deadline(
                            engine: payload.engine, baseURL: payload.baseURL, seconds: timeoutSeconds
                        )
                    ) { [weak self] event in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.aiDraftsProcessBox === procBox, self.aiDraftsIsGenerating else { return }
                            run.report(event.message, fraction: event.fraction)
                        }
                    }
                    guard let response = execution.terminalEvent.aiDraftResult else {
                        self.aiDraftsErrorMessage = "Python worker completed without returning AI Draft cues."
                        return
                    }
                    result = response
                } else {
                    result = try await AppleFoundationModelsRunner().draft(payload)
                }
                guard !Task.isCancelled, self.aiDraftsProcessBox === procBox else { return }
                let current = self.collectAIDraftSourceCues()
                guard self.aiDraftsRows == source.rows, self.aiDraftsSourceKind == source.kind,
                      current.label == source.label, current.cues == collected.cues else {
                    self.aiDraftsErrorMessage = "The drafts or their source changed during the AI Draft, so your rows stayed as they are. Generate the AI Draft again to replace them."
                    return
                }
                let spoken = Set(collected.cues.map(\.id))
                guard result.cues.count == spoken.count, Set(result.cues.map(\.id)) == spoken else {
                    self.aiDraftsErrorMessage = "The AI Draft has \(result.cues.count) of \(spoken.count) lines, so your rows stayed as they are. Try again or choose another model."
                    return
                }
                self.aiDraftsUndoEpoch &+= 1
                self.aiDraftsRows = result.cues.map(AIDraftCueRow.init(output:))
                self.aiDraftsSelectedRowID = self.aiDraftsRows.first?.id
                self.aiDraftsLastModelLabel = "\(result.provider) · \(result.model)"
                self.aiDraftsStatusMessage = "Generated \(self.aiDraftsRows.count) English + ASCII Modified Hepburn Romaji draft cues using \(result.model)."
                self.ensureAIDraftsCompanionVideoLoadedIfAvailable()
                self.syncAIDraftsLiveASSPreview()
            } catch is CancellationError {
                guard self.aiDraftsProcessBox === procBox else { return }
                self.aiDraftsStatusMessage = "AI Draft generation cancelled."
            } catch {
                guard self.aiDraftsProcessBox === procBox else { return }
                self.aiDraftsErrorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Inline Editing & Approval Controls (Undoable)

    func updateAIDraftEnglishText(rowID: String, text: String, undoManager: UndoManager? = nil) {
        guard let idx = aiDraftsRows.firstIndex(where: { $0.id == rowID }),
              aiDraftsRows[idx].englishText != text
        else { return }
        let before = aiDraftsRows[idx]
        aiDraftsRows[idx].englishText = text
        aiDraftsRows[idx].userModifiedText = true
        syncAIDraftsLiveASSPreview()

        let epoch = aiDraftsUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.aiDraftsUndoEpoch == epoch,
                  let i = model.aiDraftsRows.firstIndex(where: { $0.id == rowID })
            else { return }
            let redo = model.aiDraftsRows[i]
            model.aiDraftsRows[i] = before
            model.syncAIDraftsLiveASSPreview()
            undoManager?.registerUndo(withTarget: model) { [weak undoManager] target in
                target.updateAIDraftEnglishText(rowID: rowID, text: redo.englishText, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Edit AI Draft English")
    }

    func updateAIDraftRomajiText(rowID: String, text: String, undoManager: UndoManager? = nil) {
        guard let idx = aiDraftsRows.firstIndex(where: { $0.id == rowID }),
              aiDraftsRows[idx].romajiText != text
        else { return }
        let before = aiDraftsRows[idx].romajiText
        aiDraftsRows[idx].romajiText = text

        let epoch = aiDraftsUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.aiDraftsUndoEpoch == epoch else { return }
            model.updateAIDraftRomajiText(rowID: rowID, text: before, undoManager: undoManager)
        }
        undoManager?.setActionName("Edit AI Draft Romaji")
    }

    func toggleAIDraftTextApproval(rowID: String, undoManager: UndoManager? = nil) {
        guard let idx = aiDraftsRows.firstIndex(where: { $0.id == rowID }) else { return }
        aiDraftsRows[idx].userApprovedText.toggle()
        let epoch = aiDraftsUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.aiDraftsUndoEpoch == epoch else { return }
            model.toggleAIDraftTextApproval(rowID: rowID, undoManager: undoManager)
        }
        undoManager?.setActionName("Approve Text")
    }

    func toggleAIDraftTimingApproval(rowID: String, undoManager: UndoManager? = nil) {
        guard let idx = aiDraftsRows.firstIndex(where: { $0.id == rowID }) else { return }
        aiDraftsRows[idx].userApprovedTiming.toggle()
        let epoch = aiDraftsUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.aiDraftsUndoEpoch == epoch else { return }
            model.toggleAIDraftTimingApproval(rowID: rowID, undoManager: undoManager)
        }
        undoManager?.setActionName("Approve Timing")
    }

    // MARK: - 1-Click Live Preview via PsychoFrame (.secondary slot)

    func resolveAIDraftsCompanionVideoURL() -> URL? {
        if let explicit = aiDraftsVideoURL, FileManager.default.fileExists(atPath: explicit.path) {
            return explicit
        }
        if let job = activeExportJob(), job.hasAudioMedia {
            let url = URL(fileURLWithPath: job.effectiveMediaPath)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        if let subURL = subCompareVideoURL, FileManager.default.fileExists(atPath: subURL.path) {
            return subURL
        }
        if let tfURL = timingFixerVideoURL, FileManager.default.fileExists(atPath: tfURL.path) {
            return tfURL
        }
        return nil
    }

    func attachAIDraftsVideo(url: URL) {
        aiDraftsVideoURL = url
        aiDraftsPlayer.openVideo(url: url)
        syncAIDraftsLiveASSPreview()
    }

    func ensureAIDraftsCompanionVideoLoadedIfAvailable() {
        guard aiDraftsPlayer.loadedVideoURL == nil, let url = resolveAIDraftsCompanionVideoURL() else {
            return
        }
        aiDraftsVideoURL = url
        aiDraftsPlayer.openVideo(url: url)
    }

    func syncAIDraftsLiveASSPreview() {
        let exportable = makeAIDraftExportableCues()
        guard !exportable.isEmpty else { return }
        let preset = activeAIDraftsPreset()
        let job = activeExportJob()
        let width = job?.videoWidth ?? subCompareVideoWidth
        let height = job?.videoHeight ?? subCompareVideoHeight

        // Push AI Draft into the `.secondary` slot (and activate it) so live preview swaps cleanly via libass
        aiDraftsPlayer.updateLiveMasterSubtitles(
            cues: exportable,
            videoWidth: width,
            videoHeight: height,
            style: preset?.assStyleOptions ?? .default,
            slot: .secondary,
            activate: true
        )
    }

    func previewAIDraftRow(_ rowID: String) {
        guard let row = aiDraftsRows.first(where: { $0.id == rowID }) else { return }
        aiDraftsSelectedRowID = row.id
        ensureAIDraftsCompanionVideoLoadedIfAvailable()
        syncAIDraftsLiveASSPreview()
        guard aiDraftsPlayer.loadedVideoURL != nil else {
            aiDraftsStatusMessage = "Attach a companion video to preview AI Draft cues in PsychoFrame."
            return
        }
        aiDraftsPlayer.switchLiveASSSlot(.secondary)
        aiDraftsPlayer.playRange(
            startMs: row.startMs,
            endMs: row.endMs,
            preRollMs: 1_500,
            loop: false
        )
    }

    // MARK: - Commit to Project Cues & .ass-Only Export via SubtitleExporter

    func makeAIDraftExportableCues() -> [ExportableSubtitleCue] {
        aiDraftsRows.enumerated().compactMap { offset, row in
            let text = row.englishText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let isLowConf = row.confidence == .low
            let romaji = aiDraftsIncludeRomajiComments
                ? row.romajiText.trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            return ExportableSubtitleCue(
                index: offset + 1,
                startMs: row.startMs,
                endMs: row.endMs,
                zone: .bottom,
                text: text,
                speakerLabel: row.speakerLabel,
                hasLowTextConfidence: isLowConf,
                lowTextConfidenceReason: isLowConf ? "AI Draft low confidence — verify against Japanese source." : nil,
                hasLowTimingConfidence: false,
                userModifiedText: row.userModifiedText,
                userModifiedTiming: false,
                userApprovedText: row.userApprovedText,
                userApprovedTiming: row.userApprovedTiming,
                romajiComment: romaji.isEmpty ? nil : romaji
            )
        }
    }

    @discardableResult
    func commitAIDraftToActiveJob(undoManager: UndoManager? = nil) -> Int {
        guard !aiDraftsRows.isEmpty, flushPendingCueEdits() else { return 0 }
        let targetJob: ExtractionJob
        let createdNewJob: Bool
        if let existing = activeExportJob() ?? fetchJobs().first {
            targetJob = existing
            createdNewJob = false
        } else {
            let preset = activeAIDraftsPreset()
            let title = aiDraftsImportedSourceLabel.isEmpty ? "AI Draft Episode" : aiDraftsImportedSourceLabel
            let created = ExtractionJob(
                title: title,
                sourcePath: aiDraftsVideoURL?.path ?? "",
                status: .completed,
                presetUID: preset?.uid,
                presetName: preset?.name ?? "Default"
            )
            created.isAIDraft = true
            container.mainContext.insert(created)
            targetJob = created
            createdNewJob = true
            selectedJobUID = created.uid
        }

        let jobUID = targetJob.uid
        let existingCues = fetchCues(for: jobUID)
        let byUID = Dictionary(existingCues.map { ($0.uid.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let previous = CueBatchState(targetJob, cues: existingCues, selection: selectedCueUID, draft: true)
        lastBatchSkippedLockedCount = 0
        var changed = 0
        var nextIndex = (existingCues.map(\.index).max() ?? 0) + 1

        for row in aiDraftsRows {
            let english = row.englishText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !english.isEmpty else { continue }
            if let existing = byUID[row.id] {
                guard existing.cueLocks.permits(text: true) else {
                    lastBatchSkippedLockedCount += 1
                    continue
                }
                let before = CueEditState(existing)
                existing.editedText = english
                if existing.sttOriginal.isEmpty { existing.sttOriginal = row.sourceText }
                existing.sttRomanized = row.romajiText
                existing.sttEnglish = english
                existing.userModifiedText = row.userModifiedText
                existing.userApprovedText = row.userApprovedText
                existing.userApprovedTiming = row.userApprovedTiming
                if CueEditState(existing) != before { changed += 1 }
            } else {
                let cue = SubtitleCue(
                    jobUID: jobUID,
                    index: nextIndex,
                    startMs: row.startMs,
                    endMs: row.endMs,
                    engineAText: "",
                    engineBText: english,
                    editedText: english,
                    sttOriginal: row.sourceText,
                    sttRomanized: row.romajiText,
                    sttEnglish: english
                )
                cue.sttSpeakerLabel = row.speakerLabel
                cue.stage2Confidence = row.confidence == .high ? 0.95 : (row.confidence == .medium ? 0.78 : 0.45)
                cue.userModifiedText = row.userModifiedText
                cue.userApprovedText = row.userApprovedText
                cue.userApprovedTiming = row.userApprovedTiming
                container.mainContext.insert(cue)
                changed += 1
                nextIndex += 1
            }
        }

        guard changed > 0 else {
            if createdNewJob { container.mainContext.delete(targetJob); selectedJobUID = nil }
            return 0
        }
        targetJob.isAIDraft = true
        guard finishCueBatch(previous, name: "Commit AI Draft Cues", manager: undoManager, created: createdNewJob) else {
            aiDraftsErrorMessage = extractionErrorMessage
            return 0
        }
        aiDraftsStatusMessage = "Committed \(changed) AI Draft cues to “\(targetJob.title)” (⌘Z to undo)."
        return changed
    }

    func exportAIDraftASS() {
        let cues = makeAIDraftExportableCues()
        guard !cues.isEmpty else {
            aiDraftsErrorMessage = "Generate or enter at least one AI Draft cue before exporting."
            return
        }
        let job = activeExportJob()
        let preset = activeAIDraftsPreset()
        let stem = SubtitleExporter.baseFilenameStem(
            forVideoPath: aiDraftsVideoURL?.path ?? job?.sourcePath ?? "",
            fallbackTitle: job?.title ?? "ai_draft"
        )

        let panel = NSSavePanel()
        panel.title = "Export AI Draft (.ass Only)"
        panel.allowedContentTypes = ["ass"].compactMap { UTType(filenameExtension: $0) }
        panel.nameFieldStringValue = "\(stem)_ai_draft.ass"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        var options = Self.makeAIDraftExportOptions(
            videoWidth: job?.videoWidth ?? subCompareVideoWidth,
            videoHeight: job?.videoHeight ?? subCompareVideoHeight,
            title: job?.title ?? "AI Draft",
            preset: preset
        )

        let sourcePaths = (job?.exportInputPaths ?? []) + subCompareTracks.compactMap(\.sourcePath)
        options.protectedInputURLs = sourcePaths.map { URL(fileURLWithPath: $0) } +
            [aiDraftsImportedSourceURL, aiDraftsVideoURL, subCompareVideoURL].compactMap { $0 }
        exportInBackground("Export AI Draft", page: .aiDrafts, jobUID: job?.uid) { [options] in
            let directory = destinationURL.deletingLastPathComponent()
            let chosenStem = destinationURL.deletingPathExtension().lastPathComponent
            return try SubtitleExporter.export(
                cues: cues,
                revisions: [],
                stem: chosenStem,
                to: directory,
                options: options,
                format: .ass
            )
        } completed: { [weak self] outcome in
            switch outcome {
            case .success(let result):
                if let exported = result.assURL {
                    self?.aiDraftsStatusMessage = "Exported .ass AI Draft (\(result.exportedCueCount) cues) to \(exported.lastPathComponent)."
                }
            case .failure(let error): self?.aiDraftsErrorMessage = error.localizedDescription
            }
        }
    }

    static func makeAIDraftExportOptions(
        videoWidth: Int,
        videoHeight: Int,
        title: String,
        preset: ShowPreset?
    ) -> SubtitleExportOptions {
        SubtitleExportOptions(
            exportSRT: false,
            exportASS: true,
            exportReleaseNotes: false,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            title: title,
            presetName: preset?.name ?? "Default",
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            assStyle: preset?.assStyleOptions ?? .default,
            assStyleProfile: preset?.assStyleProfile,
            staffCredits: preset.flatMap { $0.staffCredits.isEmpty ? nil : $0.staffCredits },
            isAIDraft: true
        )
    }
}

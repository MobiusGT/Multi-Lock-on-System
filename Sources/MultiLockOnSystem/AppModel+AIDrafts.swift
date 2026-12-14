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
            aiDraftsImportedSourceLabel = url.lastPathComponent
            aiDraftsSourceKind = .importedFile
            aiDraftsStatusMessage = "Loaded \(mapped.count) source cues from \(url.lastPathComponent). Click Generate AI Draft when ready."
        } catch {
            aiDraftsErrorMessage = error.localizedDescription
        }
    }

    /// Strictly opt-in: invokes `generate_ai_draft` in the Python worker using per-role credential isolation.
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

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            aiDraftsErrorMessage = LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }
        launch.clearEndpointCredentials()

        let target: LinePolishProviderTarget
        do {
            target = try LinePolishRunner.resolveTarget(
                engines: engines.configuration,
                remoteServers: engines.remoteServers
            )
        } catch {
            aiDraftsErrorMessage = error.localizedDescription
            return
        }

        if mockResponses == nil {
            do {
                let secrets = try LinePolishRunner.secretEnvironment(
                    for: target,
                    readSecret: { [weak self] account in
                        (try? self?.engines.secretStore.read(account: account)) ?? nil
                    },
                    readRemoteToken: { [weak self] server in
                        self?.engines.readRemoteServerToken(for: server)
                    }
                )
                try launch.setEndpointEnvironment(secrets, for: .primary)
            } catch {
                aiDraftsErrorMessage = error.localizedDescription
                return
            }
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
            model: target.model,
            baseURL: target.baseURL,
            temperature: 0.25,
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            honorificsPolicy: (preset?.honorificsPolicy ?? .flagMismatches).rawValue,
            glossary: glossary,
            cues: collected.cues,
            maxRateLimitWaitSeconds: engines.configuration.geminiMaxRateLimitWaitSeconds,
            mockResponses: mockResponses
        )

        aiDraftsIsGenerating = true
        aiDraftsErrorMessage = nil
        aiDraftsStatusMessage = nil
        aiDraftsProgressFraction = 0.05
        aiDraftsProgressText = "Starting AI Draft (\(collected.cues.count) cues) with \(target.model)…"

        let scopedLaunch = launch.scoped(to: .primary)
        let procBox = WorkerProcessBox()
        aiDraftsProcessBox = procBox

        aiDraftsTask?.cancel()
        aiDraftsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.aiDraftsProcessBox === procBox {
                    self.aiDraftsTask = nil
                    self.aiDraftsIsGenerating = false
                }
            }

            let timeoutSeconds = max(330, ((collected.cues.count + 24) / 25) * 90)
            do {
                let execution = try await WorkerProcessClient.execute(
                    request: .generateAIDraft(payload),
                    launch: scopedLaunch,
                    processBox: procBox,
                    deadline: .now() + .seconds(timeoutSeconds)
                ) { [weak self] event in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.aiDraftsProcessBox === procBox, self.aiDraftsIsGenerating else { return }
                        if let frac = event.fraction {
                            self.aiDraftsProgressFraction = frac
                        }
                        if let msg = event.message, !msg.isEmpty {
                            self.aiDraftsProgressText = msg
                        }
                    }
                }
                guard !Task.isCancelled, self.aiDraftsProcessBox === procBox else { return }
                guard let result = execution.terminalEvent.aiDraftResult else {
                    self.aiDraftsErrorMessage = "Python worker completed without returning AI Draft cues."
                    return
                }
                self.aiDraftsUndoEpoch &+= 1
                self.aiDraftsRows = result.cues.map(AIDraftCueRow.init(output:))
                self.aiDraftsSelectedRowID = self.aiDraftsRows.first?.id
                self.aiDraftsLastModelLabel = "\(result.provider) · \(result.model)"
                self.aiDraftsProgressFraction = 1.0
                self.aiDraftsProgressText = ""
                self.aiDraftsStatusMessage = "Generated \(self.aiDraftsRows.count) English + ASCII Modified Hepburn Romaji draft cues using \(result.model)."
                self.ensureAIDraftsCompanionVideoLoadedIfAvailable()
                self.syncAIDraftsLiveASSPreview()
            } catch is CancellationError {
                guard self.aiDraftsProcessBox === procBox else { return }
                self.aiDraftsProgressText = ""
                self.aiDraftsStatusMessage = "AI Draft generation cancelled."
            } catch {
                guard self.aiDraftsProcessBox === procBox else { return }
                self.aiDraftsProgressText = ""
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
        let previousIsAIDraft = targetJob.isAIDraft

        struct DraftCommitBackup {
            let uid: UUID
            let wasInserted: Bool
            let editedText: String
            let sttOriginal: String
            let sttRomanized: String
            let sttEnglish: String
            let userModifiedText: Bool
            let userApprovedText: Bool
            let userApprovedTiming: Bool
        }

        var backups: [DraftCommitBackup] = []
        var nextIndex = (existingCues.map(\.index).max() ?? 0) + 1

        for row in aiDraftsRows {
            let english = row.englishText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !english.isEmpty else { continue }
            if let existing = byUID[row.id] {
                backups.append(
                    DraftCommitBackup(
                        uid: existing.uid,
                        wasInserted: false,
                        editedText: existing.editedText,
                        sttOriginal: existing.sttOriginal,
                        sttRomanized: existing.sttRomanized,
                        sttEnglish: existing.sttEnglish,
                        userModifiedText: existing.userModifiedText,
                        userApprovedText: existing.userApprovedText,
                        userApprovedTiming: existing.userApprovedTiming
                    )
                )
                existing.editedText = english
                if existing.sttOriginal.isEmpty { existing.sttOriginal = row.sourceText }
                existing.sttRomanized = row.romajiText
                existing.sttEnglish = english
                existing.userModifiedText = row.userModifiedText
                existing.userApprovedText = row.userApprovedText
                existing.userApprovedTiming = row.userApprovedTiming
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
                backups.append(
                    DraftCommitBackup(
                        uid: cue.uid,
                        wasInserted: true,
                        editedText: "",
                        sttOriginal: "",
                        sttRomanized: "",
                        sttEnglish: "",
                        userModifiedText: false,
                        userApprovedText: false,
                        userApprovedTiming: false
                    )
                )
                nextIndex += 1
            }
        }

        targetJob.isAIDraft = true
        targetJob.cueCount = fetchCues(for: jobUID).count
        do {
            try container.mainContext.save()
        } catch {
            aiDraftsErrorMessage = error.localizedDescription
            return 0
        }
        invalidateExportContext()
        syncMenuState()
        aiDraftsStatusMessage = "Committed \(backups.count) AI Draft cues to “\(targetJob.title)” (⌘Z to undo)."

        undoManager?.registerUndo(withTarget: self) { model in
            for snap in backups {
                guard let cue = model.fetchCue(uid: snap.uid) else { continue }
                if snap.wasInserted {
                    model.container.mainContext.delete(cue)
                } else {
                    cue.editedText = snap.editedText
                    cue.sttOriginal = snap.sttOriginal
                    cue.sttRomanized = snap.sttRomanized
                    cue.sttEnglish = snap.sttEnglish
                    cue.userModifiedText = snap.userModifiedText
                    cue.userApprovedText = snap.userApprovedText
                    cue.userApprovedTiming = snap.userApprovedTiming
                }
            }
            if let owner = model.fetchJob(uid: jobUID) {
                if createdNewJob {
                    model.container.mainContext.delete(owner)
                } else {
                    owner.isAIDraft = previousIsAIDraft
                    owner.cueCount = model.fetchCues(for: jobUID).count
                }
            }
            try? model.container.mainContext.save()
            model.invalidateExportContext()
            model.syncMenuState()
        }
        undoManager?.setActionName("Commit AI Draft Cues")
        return backups.count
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

        let options = SubtitleExportOptions(
            exportSRT: false,
            exportASS: true,
            exportReleaseNotes: false,
            videoWidth: job?.videoWidth ?? subCompareVideoWidth,
            videoHeight: job?.videoHeight ?? subCompareVideoHeight,
            title: job?.title ?? "AI Draft",
            presetName: preset?.name ?? "Default",
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            assStyle: preset?.assStyleOptions ?? .default,
            isAIDraft: true
        )

        do {
            let directory = destinationURL.deletingLastPathComponent()
            let chosenStem = destinationURL.deletingPathExtension().lastPathComponent
            let result = try SubtitleExporter.export(
                cues: cues,
                revisions: [],
                stem: chosenStem,
                to: directory,
                options: options,
                format: .ass
            )
            if let exported = result.assURL {
                aiDraftsStatusMessage = "Exported .ass AI Draft (\(result.exportedCueCount) cues) to \(exported.lastPathComponent)."
            }
        } catch {
            aiDraftsErrorMessage = error.localizedDescription
        }
    }
}

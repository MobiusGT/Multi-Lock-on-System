import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import Translation
import UniformTypeIdentifiers

// MARK: - 12-20c Checkpoint Diff Preview Session

/// Modal diff preview presented before committing translated cues into an active Extraction Job
/// or `Sub Compare` session as one single atomic `⌘Z` undo step.
struct RelayPendingDiffApplySession: Identifiable, Sendable {
    let id = UUID()
    let scope: CheckpointScope
    let destinationTitle: String
    let diff: CheckpointDiffResult
    let draftItems: [RelayCueDraftItem]
    let divergenceFlagsByCueID: [UUID: [RelayDivergenceFlag]]
}

// MARK: - MLS AI Provider Adapter for `SubtitleRelayTranslationEngine`

/// Bridges MLS's existing worker `translate_subtitles` command (or Apple Foundation Models when selected)
/// into `SubtitleTranslationProviderProtocol` with strict `PRIMARY` credential boundaries.
private nonisolated struct MLSWorkerSubtitleTranslationProvider: SubtitleTranslationProviderProtocol {
    let backend: SubtitleTranslationBackend = .mlsAIProvider
    let target: LinePolishProviderTarget
    let launch: WorkerLaunchConfiguration?
    let processBox: WorkerProcessBox
    let maxRateLimitWaitSeconds: Int
    let mockResponses: [String]?

    func translateBatch(_ request: SubtitleTranslationBatchRequest) async throws -> SubtitleTranslationBatchResponse {
        let effectiveEngine: String = {
            if (target.engine == "openAICustom" || target.engine == "cloudLLM"),
               target.model.lowercased().contains("claude")
            {
                return "anthropic"
            }
            return target.engine
        }()

        let workerCues = request.items.map { item in
            WorkerTranslateSubtitleCueInput(
                id: item.cueID.uuidString,
                index: item.index,
                startMs: item.startMs,
                endMs: item.endMs,
                text: item.tokenizedText,
                speakerLabel: item.speakerLabel,
                overlappingTranscriptLines: item.overlappingTranscriptLines,
                referenceForeignLines: item.referenceForeignLines,
                memoryHints: item.memoryHints
            )
        }
        let workerGlossary = request.glossary.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }

        let payload = WorkerTranslateSubtitlesPayload(
            engine: effectiveEngine,
            model: target.model,
            baseURL: target.baseURL,
            temperature: 0.25,
            mode: request.mode.rawValue,
            timingAnchor: request.timingAnchor.rawValue,
            sourceLanguage: request.sourceLanguageCode,
            targetLanguageCode: request.targetLanguage.exportLangTag,
            targetLanguageName: request.targetLanguage.displayName,
            dualHonorifics: request.dualHonorificsEnabled,
            honorificsPolicy: request.honorificsPolicy.rawValue,
            glossary: workerGlossary,
            characterSheetContext: request.characterSheetContext,
            cues: workerCues,
            maxRateLimitWaitSeconds: maxRateLimitWaitSeconds,
            mockResponses: mockResponses
        )

        let workerResult: WorkerTranslateSubtitlesResult
        if let launch {
            let timeoutSeconds = max(240, ((workerCues.count + 19) / 20) * 90)
            let execution = try await WorkerProcessClient.execute(
                request: .translateSubtitles(payload),
                launch: launch,
                processBox: processBox,
                deadline: .now() + .seconds(timeoutSeconds)
            )
            guard let response = execution.terminalEvent.translateSubtitlesResult else {
                throw SubtitleRelayError.providerFailed("Python worker completed without returning translated cues.")
            }
            workerResult = response
        } else {
            workerResult = try await AppleFoundationModelsRunner().translateSubtitles(payload)
        }

        let mapped: [SubtitleTranslationBatchItemResult] = workerResult.cues.compactMap { output in
            guard let cueID = UUID(uuidString: output.id) else { return nil }
            let flags = output.divergenceFlags.compactMap { raw -> RelayDivergenceFlag? in
                guard let kind = RelayDivergenceKind(flexible: raw.kind) else { return nil }
                return RelayDivergenceFlag(kind: kind, explanation: raw.explanation)
            }
            return SubtitleTranslationBatchItemResult(
                cueID: cueID,
                translatedTokenizedText: output.translatedText,
                honorificsTranslatedText: output.honorificsTranslatedText,
                divergenceFlags: flags
            )
        }

        return SubtitleTranslationBatchResponse(
            items: mapped,
            providerLabel: "\(workerResult.provider) · \(workerResult.model)"
        )
    }
}

// MARK: - AppModel Video-Optional Subtitle & Relay Translator Operations (12-20c)

extension AppModel {
    /// Active relay mode derived from the `AI Drafts` (`⌘8`) mode picker and whether an original transcript is attached.
    var effectiveRelayMode: SubtitleRelayMode {
        switch aiDraftsWorkspaceMode {
        case .translateCC:
            return .originalCC
        case .translateForeignSubs:
            return relayTranscriptCues.isEmpty ? .directRelay : .transcriptGroundedRelay
        case .episodeDraft:
            return .originalCC
        }
    }

    var relayHasActivePresetGlossary: Bool {
        guard relayUseShowPresetContext else { return false }
        return !(activeAIDraftsPreset()?.glossaryEntries.isEmpty ?? true)
    }

    var relayHasActivePresetCharacterSheet: Bool {
        guard relayUseShowPresetContext else { return false }
        return !(activeAIDraftsPreset()?.characterSheet.isEmpty ?? true)
    }

    var relaySupportsDualHonorifics: Bool {
        relayTargetLanguage.supportsDualHonorifics(in: effectiveRelayMode)
    }

    var relayEffectiveDualHonorifics: Bool {
        relayDualHonorificsEnabled && relaySupportsDualHonorifics
    }

    var relayAppleEligibility: SubtitleTranslationBackendEligibility {
        SubtitleRelayTranslationEngine.evaluateBackendEligibility(
            backend: .appleOnDeviceTranslation,
            mode: effectiveRelayMode,
            hasGlossary: relayHasActivePresetGlossary,
            hasCharacterSheet: relayHasActivePresetCharacterSheet,
            dualHonorificsEnabled: relayEffectiveDualHonorifics,
            targetLanguage: relayTargetLanguage
        )
    }

    /// Always resolves to `.mlsAIProvider` whenever Mode 2b, glossary, Character Sheet, or Dual `eng`/`enm` is enabled.
    var effectiveRelayBackend: SubtitleTranslationBackend {
        SubtitleRelayTranslationEngine.resolvedBackend(
            requested: relayBackend,
            mode: effectiveRelayMode,
            hasGlossary: relayHasActivePresetGlossary,
            hasCharacterSheet: relayHasActivePresetCharacterSheet,
            dualHonorificsEnabled: relayEffectiveDualHonorifics,
            targetLanguage: relayTargetLanguage
        )
    }

    /// Live spellcheck language preview resolved via `SpellcheckLanguageResolver` for non-English targets.
    var relayResolvedSpellcheckLanguage: String {
        relayTargetLanguage.resolvedSpellcheckLanguage(
            availableLanguages: NSSpellChecker.shared.availableLanguages
        )
    }

    /// Resolves the live target scope (active Extraction Job or Sub Compare session) eligible for Checkpoint Diff + `⌘Z` apply.
    var resolvedRelayApplyScope: CheckpointScope? {
        if let explicit = relayTargetApplyScope {
            switch explicit {
            case .job(let uid) where fetchJob(uid: uid) != nil:
                return explicit
            case .subCompareSession(let id) where id == subCompareSessionID && !subCompareRows.isEmpty:
                return explicit
            default:
                break
            }
        }
        if let job = activeExportJob() {
            return .job(job.uid)
        }
        if !subCompareRows.isEmpty {
            return .subCompareSession(subCompareSessionID)
        }
        return nil
    }

    func relayApplyScopeTitle(_ scope: CheckpointScope) -> String {
        switch scope {
        case .job(let uid):
            fetchJob(uid: uid)?.title ?? "Active Extraction Job"
        case .subCompareSession:
            subCompareSessionTitle
        }
    }

    // MARK: - Cancellation & Availability Check

    func cancelRelayTranslation() {
        relayTask?.cancel()
        relayTask = nil
        relayAvailabilityTask?.cancel()
        relayAvailabilityTask = nil
        relayProcessBox.terminateTreeAndClear()
        relayAppleRunToken &+= 1
        relayAppleTranslationConfiguration = nil
        relayIsTranslating = false
    }

    func refreshRelayAppleAvailability() {
        relayAvailabilityTask?.cancel()
        guard relayAppleEligibility.isEligible else {
            relayAppleAvailability = .unknown
            return
        }
        relayAppleAvailability = .checking
        let sourceCode = relaySourceLanguageCode
        let targetLang = relayTargetLanguage
        relayAvailabilityTask = Task { @MainActor [weak self] in
            let state = await AppleSubtitleTranslationService.checkAvailability(
                sourceLanguageCode: sourceCode,
                targetLanguage: targetLang
            )
            guard let self, !Task.isCancelled else { return }
            self.relayAppleAvailability = state
        }
    }

    // MARK: - Video-Optional Source Loading (Never Auto-Translates)

    func importRelayPrimaryFile(url: URL) { startRelayImport(url, transcript: false) }
    func importRelayTranscriptFile(url: URL) { startRelayImport(url, transcript: true) }

    func startRelayImport(_ url: URL, transcript: Bool,
                          parse: @escaping @Sendable (URL) async throws -> [RelaySourceCue] = { url in
                              try await BackgroundIO.run {
                                  try SubtitleRelayTranslationEngine.parseStandaloneSubtitleFile(url: url)
                              }
                          }) {
        cancelRelayImport()
        let generation = relayImportID
        relayErrorMessage = nil
        relayImportTask = Task { [weak self] in
            defer { if self?.relayImportID == generation { self?.relayImportTask = nil } }
            do {
                let parsed = try await parse(url)
                guard let self, !Task.isCancelled, relayImportID == generation else { return }
                guard !parsed.isEmpty else {
                    relayErrorMessage = "No subtitle cues found in \(url.lastPathComponent)."
                    return
                }
                if transcript {
                    relayTranscriptCues = parsed
                    relayTranscriptSourceLabel = url.lastPathComponent
                    if aiDraftsWorkspaceMode == .translateForeignSubs { relayBackend = .mlsAIProvider }
                } else {
                    relayPrimaryCues = parsed
                    relayPrimarySourceLabel = url.lastPathComponent
                    relayTargetApplyScope = nil
                }
                relayDraftItems = []
                relayOmittedIntervals = []
                relayStatusMessage = "Loaded \(parsed.count) cues from \(url.lastPathComponent)."
                refreshRelayAppleAvailability()
            } catch {
                guard !Task.isCancelled, self?.relayImportID == generation else { return }
                self?.relayErrorMessage = error.localizedDescription
            }
        }
    }

    func cancelRelayImport() {
        relayImportID = UUID()
        relayImportTask?.cancel()
        relayImportTask = nil
    }

    func clearRelayTranscriptFile() {
        cancelRelayImport()
        relayTranscriptCues = []
        relayTranscriptSourceLabel = ""
        relayOmittedIntervals = []
        relayStatusMessage = "Removed original transcript reference (switched to Direct Relay Mode 2a)."
        refreshRelayAppleAvailability()
    }

    /// Loads the active job's STT transcript or cues into Mode 1 (`Translate CC`) without requiring video.
    func loadRelayCCFromActiveJob() {
        cancelRelayImport()
        relayErrorMessage = nil
        guard let job = activeExportJob() else {
            relayErrorMessage = "No active extraction job available. Import a standalone .ass, .srt, or .vtt file instead."
            return
        }
        let jobCues = fetchCues(for: job.uid)
        let mapped: [RelaySourceCue] = jobCues.compactMap { cue in
            let text = cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines)
                : cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !cue.isNoise else { return nil }
            return RelaySourceCue(
                cueID: cue.uid,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                rawText: text,
                styleName: cue.isTypeset ? "Typeset" : (cue.zoneRaw == ZoneKind.top.rawValue ? "Top" : "Default"),
                actorName: cue.sttSpeakerLabel.isEmpty ? nil : cue.sttSpeakerLabel,
                isItalic: cue.isItalic,
                isTopZone: cue.zoneRaw == ZoneKind.top.rawValue,
                isSignOrTypeset: cue.isTypeset || SubtitleRelayTranslationEngine.isSignOrTypeset(
                    rawText: text,
                    styleName: cue.isTypeset ? "Typeset" : nil
                )
            )
        }
        guard !mapped.isEmpty else {
            relayErrorMessage = "No transcript or subtitle cues found in “\(job.title)”."
            return
        }
        relayPrimaryCues = mapped
        relayPrimarySourceLabel = "\(job.title) (Active Job)"
        relayTargetApplyScope = .job(job.uid)
        relayDraftItems = []
        relayOmittedIntervals = []
        relaySourceLanguageCode = resolvedPreset(for: job)?.sourceLanguage ?? "jpn"
        relayStatusMessage = "Loaded \(mapped.count) cues from “\(job.title)”. Click Translate Subtitles when ready."
        refreshRelayAppleAvailability()
    }

    /// Quiet `Sub Compare` (`⌘6`) handoff ("Translate Using Transcript…"):
    /// Pre-populates `AI Drafts` (`⌘8`) in **Translate Foreign Subs (Mode 2b)** using the active
    /// Sub Compare session's foreign track (or Master rows) and original transcript/CC track without requiring video.
    /// Never runs translation automatically.
    func handoffSubCompareToTranscriptGroundedRelay() {
        relayErrorMessage = nil
        let foreignCues: [RelaySourceCue]
        let foreignLabel: String

        if !subCompareRows.isEmpty {
            foreignCues = subCompareRows.compactMap { row -> RelaySourceCue? in
                let raw = row.masterText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else { return nil }
                return RelaySourceCue(
                    cueID: row.id,
                    index: row.rowIndex,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    rawText: raw,
                    styleName: row.masterIsTopZone ? "Top" : "Default",
                    actorName: row.speakerLabel.isEmpty ? nil : row.speakerLabel,
                    isItalic: row.masterIsItalic,
                    isTopZone: row.masterIsTopZone,
                    isSignOrTypeset: SubtitleRelayTranslationEngine.isSignOrTypeset(rawText: raw, styleName: nil)
                )
            }
            foreignLabel = "\(subCompareSessionTitle) (Sub Compare Master)"
        } else if let anchorTrack = subCompareTracks.first(where: { $0.slotIndex == subCompareAnchorSlot }) ?? subCompareTracks.first {
            foreignCues = anchorTrack.cues.map { RelaySourceCue(subCompareCue: $0) }
            foreignLabel = anchorTrack.label
        } else {
            foreignCues = []
            foreignLabel = ""
        }

        let transcriptCues: [RelaySourceCue]
        let transcriptLabel: String
        if !subCompareOriginalCCCues.isEmpty {
            transcriptCues = subCompareOriginalCCCues.map { RelaySourceCue(subCompareCue: $0) }
            transcriptLabel = subCompareOriginalCCSourceLabel ?? "Sub Compare Original CC"
        } else {
            transcriptCues = subCompareRows.compactMap { row -> RelaySourceCue? in
                let cc = row.originalCC.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cc.isEmpty else { return nil }
                return RelaySourceCue(
                    cueID: UUID(),
                    index: row.rowIndex,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    rawText: cc,
                    actorName: row.speakerLabel.isEmpty ? nil : row.speakerLabel
                )
            }
            transcriptLabel = transcriptCues.isEmpty ? "" : "\(subCompareSessionTitle) (Original CC)"
        }

        relayPrimaryCues = foreignCues
        relayPrimarySourceLabel = foreignLabel
        relayTranscriptCues = transcriptCues
        relayTranscriptSourceLabel = transcriptLabel
        relayTargetApplyScope = !subCompareRows.isEmpty ? .subCompareSession(subCompareSessionID) : nil
        relayDraftItems = []
        relayOmittedIntervals = []
        relayTimingAnchor = .keepForeignSubTiming
        relayBackend = .mlsAIProvider
        aiDraftsWorkspaceMode = .translateForeignSubs
        sidebar = .aiDrafts

        if transcriptCues.isEmpty {
            relayStatusMessage = "Loaded \(foreignCues.count) foreign cues from Sub Compare. Attach an original transcript/CC file to enable Mode 2b grounding, then click Translate Subtitles."
        } else {
            relayStatusMessage = "Prepared Mode 2b Transcript-Grounded Relay with \(foreignCues.count) foreign cues and \(transcriptCues.count) transcript cues from Sub Compare. Click Translate Subtitles when ready."
        }
    }

    // MARK: - Opt-In Translation Execution

    func buildCurrentRelayRequest() -> RelayTranslationRequest {
        let preset = activeAIDraftsPreset()
        let glossary = relayUseShowPresetContext ? (preset?.glossaryEntries ?? []) : []
        let sheet: ShowCharacterSheet? = {
            guard relayUseShowPresetContext, let preset, !preset.characterSheet.isEmpty else { return nil }
            return preset.characterSheet
        }()
        let memory: SeasonTranslationMemory? = {
            guard relayUseShowPresetContext, let preset, !preset.translationMemory.isEmpty else { return nil }
            return preset.translationMemory
        }()

        return RelayTranslationRequest(
            mode: effectiveRelayMode,
            backend: effectiveRelayBackend,
            sourceLanguageCode: relaySourceLanguageCode,
            targetLanguage: relayTargetLanguage,
            timingAnchor: relayTimingAnchor,
            includeSignsAndTypesets: relayIncludeSignsAndTypesets,
            dualHonorificsEnabled: relayEffectiveDualHonorifics,
            honorificsPolicy: preset?.honorificsPolicy ?? .flagMismatches,
            customHonorifics: preset?.customHonorifics ?? [],
            glossary: glossary,
            characterSheet: sheet,
            translationMemory: memory,
            primaryCues: relayPrimaryCues,
            transcriptCues: effectiveRelayMode == .transcriptGroundedRelay ? relayTranscriptCues : []
        )
    }

    /// Strictly opt-in: runs either Apple On-Device `Translation` (Modes 1 & 2a) or MLS AI Provider
    /// (Modes 1, 2a, 2b) with cooperative cancellation and progress reporting.
    func startRelayTranslation(
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockResponses: [String]? = nil
    ) {
        guard !relayIsTranslating else { return }
        guard !relayPrimaryCues.isEmpty else {
            relayErrorMessage = SubtitleRelayError.emptySourceCues.localizedDescription
            return
        }
        let mode = effectiveRelayMode
        if mode == .transcriptGroundedRelay && relayTranscriptCues.isEmpty {
            relayErrorMessage = SubtitleRelayError.missingTranscriptForGroundedRelay.localizedDescription
            return
        }

        let backend = effectiveRelayBackend
        relayErrorMessage = nil
        relayStatusMessage = nil

        if backend == .appleOnDeviceTranslation {
            relayAppleRunToken &+= 1
            relayIsTranslating = true
            relayCompletedCues = 0
            relayTotalCues = relayPrimaryCues.count
            relayProgressFraction = 0.02
            relayProgressText = "Preparing Apple On-Device Translation…"
            if relayAppleTranslationConfiguration == nil {
                relayAppleTranslationConfiguration = AppleSubtitleTranslationService.makeConfiguration(
                    sourceLanguageCode: relaySourceLanguageCode,
                    targetLanguage: relayTargetLanguage
                )
            } else {
                var updated = AppleSubtitleTranslationService.makeConfiguration(
                    sourceLanguageCode: relaySourceLanguageCode,
                    targetLanguage: relayTargetLanguage
                )
                updated.invalidate()
                relayAppleTranslationConfiguration = updated
            }
            return
        }

        let target: LinePolishProviderTarget
        let launch: WorkerLaunchConfiguration?
        do {
            (target, launch) = try textEngineLaunch(override: launchOverride, mocked: mockResponses != nil)
        } catch {
            relayErrorMessage = error.localizedDescription
            return
        }

        let request = buildCurrentRelayRequest()
        let procBox = WorkerProcessBox()
        relayProcessBox = procBox
        relayIsTranslating = true
        relayCompletedCues = 0
        relayTotalCues = request.primaryCues.count
        relayProgressFraction = 0.04
        relayProgressText = "Translating \(request.primaryCues.count) cues with \(target.model)…"

        let provider = MLSWorkerSubtitleTranslationProvider(
            target: target,
            launch: launch,
            processBox: procBox,
            maxRateLimitWaitSeconds: engines.configuration.geminiMaxRateLimitWaitSeconds,
            mockResponses: mockResponses
        )

        relayTask?.cancel()
        relayTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.relayProcessBox === procBox {
                    self.relayTask = nil
                    self.relayIsTranslating = false
                }
            }

            do {
                let result = try await SubtitleRelayTranslationEngine.translate(
                    request: request,
                    provider: provider
                ) { [weak self] completed, total in
                    Task { @MainActor [weak self] in
                        guard let self, self.relayProcessBox === procBox, self.relayIsTranslating else { return }
                        self.relayCompletedCues = completed
                        self.relayTotalCues = total
                        self.relayProgressFraction = total > 0 ? Double(completed) / Double(total) : 1.0
                        self.relayProgressText = "Translated \(completed) / \(total) cues…"
                    }
                }
                guard !Task.isCancelled, self.relayProcessBox === procBox else { return }
                self.finishRelayTranslation(with: result)
            } catch is CancellationError {
                guard self.relayProcessBox === procBox else { return }
                self.relayProgressText = ""
                self.relayStatusMessage = "Subtitle translation cancelled."
            } catch {
                guard self.relayProcessBox === procBox else { return }
                self.relayProgressText = ""
                self.relayErrorMessage = error.localizedDescription
            }
        }
    }

    /// Invoked by SwiftUI's `.translationTask(model.relayAppleTranslationConfiguration)` modifier.
    func executeAppleRelayTranslation(session: sending TranslationSession) async {
        let token = relayAppleRunToken
        guard relayIsTranslating else { return }
        let request = buildCurrentRelayRequest()
        defer {
            if relayAppleRunToken == token {
                relayIsTranslating = false
            }
        }
        do {
            let result = try await AppleSubtitleTranslationService.translate(
                request: request,
                using: session
            ) { [weak self] completed, total in
                Task { @MainActor [weak self] in
                    guard let self, self.relayAppleRunToken == token, self.relayIsTranslating else { return }
                    self.relayCompletedCues = completed
                    self.relayTotalCues = total
                    self.relayProgressFraction = total > 0 ? Double(completed) / Double(total) : 1.0
                    self.relayProgressText = "Translated \(completed) / \(total) cues…"
                }
            }
            guard !Task.isCancelled, relayAppleRunToken == token else { return }
            finishRelayTranslation(with: result)
        } catch is CancellationError {
            guard relayAppleRunToken == token else { return }
            relayProgressText = ""
            relayStatusMessage = "Apple On-Device Translation cancelled."
        } catch {
            guard relayAppleRunToken == token else { return }
            relayProgressText = ""
            relayErrorMessage = error.localizedDescription
        }
    }

    private func finishRelayTranslation(with result: RelayTranslationRunResult) {
        relayUndoEpoch &+= 1
        relayDraftItems = result.items
        relayOmittedIntervals = result.omittedTranscriptIntervals
        relaySelectedCueID = result.items.first?.cueID
        relayLastProviderLabel = result.providerLabel
        relayProgressFraction = 1.0
        relayProgressText = ""
        let divNote = result.divergenceCount > 0 ? " • \(result.divergenceCount) flagged" : ""
        let signNote = result.skippedSignCount > 0 ? " • \(result.skippedSignCount) signs kept untouched" : ""
        relayStatusMessage = "Translated \(result.items.count) cues into \(result.targetLanguage.displayName) (\(result.mode.title))\(divNote)\(signNote)."
    }

    // MARK: - Inline Draft Editing (Undoable)

    func updateRelayDraftText(cueID: UUID, text: String, undoManager: UndoManager? = nil) {
        guard let idx = relayDraftItems.firstIndex(where: { $0.cueID == cueID }),
              relayDraftItems[idx].translatedText != text
        else { return }
        let before = relayDraftItems[idx].translatedText
        relayDraftItems[idx].translatedText = text
        let epoch = relayUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.relayUndoEpoch == epoch else { return }
            model.updateRelayDraftText(cueID: cueID, text: before, undoManager: undoManager)
        }
        undoManager?.setActionName("Edit Translated Cue")
    }

    func updateRelayHonorificsText(cueID: UUID, text: String, undoManager: UndoManager? = nil) {
        guard let idx = relayDraftItems.firstIndex(where: { $0.cueID == cueID }),
              (relayDraftItems[idx].honorificsTranslatedText ?? "") != text
        else { return }
        let before = relayDraftItems[idx].honorificsTranslatedText ?? ""
        relayDraftItems[idx].honorificsTranslatedText = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        let epoch = relayUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.relayUndoEpoch == epoch else { return }
            model.updateRelayHonorificsText(cueID: cueID, text: before, undoManager: undoManager)
        }
        undoManager?.setActionName("Edit Honorifics Cue")
    }

    func toggleRelayDraftInclusion(cueID: UUID) {
        guard let idx = relayDraftItems.firstIndex(where: { $0.cueID == cueID }) else { return }
        relayDraftItems[idx].isIncluded.toggle()
    }

    // MARK: - Checkpoint Diff Preview & Atomic ⌘Z Apply

    func openRelayCheckpointDiffPreview() {
        guard !relayDraftItems.isEmpty else { return }
        guard let scope = resolvedRelayApplyScope else {
            relayErrorMessage = "No active Extraction Job or Sub Compare session is open. Use Export… for standalone subtitle files."
            return
        }
        let existing = currentCheckpointCues(for: scope)
        let diff = SubtitleRelayTranslationEngine.buildCheckpointDiff(
            existingCues: existing,
            draftItems: relayDraftItems,
            targetKind: scope.sourceKind
        )
        let flagMap = Dictionary(
            relayDraftItems.map { ($0.cueID, $0.divergenceFlags) },
            uniquingKeysWith: { first, _ in first }
        )
        relayPendingDiffApply = RelayPendingDiffApplySession(
            scope: scope,
            destinationTitle: relayApplyScopeTitle(scope),
            diff: diff,
            draftItems: relayDraftItems,
            divergenceFlagsByCueID: flagMap
        )
    }

    @discardableResult
    func confirmRelayDiffApply(
        session: RelayPendingDiffApplySession,
        selectedDiffIDs: Set<String>,
        undoManager: UndoManager?
    ) -> Int {
        let selectedCueIDs: Set<UUID> = Set(
            session.diff.changes.compactMap { entry -> UUID? in
                guard selectedDiffIDs.contains(entry.id) else { return nil }
                return entry.current?.id ?? entry.baseline?.id
            }
        )
        let filteredItems = session.draftItems.filter { selectedCueIDs.contains($0.cueID) }
        guard !filteredItems.isEmpty else {
            relayPendingDiffApply = nil
            return 0
        }

        let applied: Int
        switch session.scope {
        case .job(let jobUID):
            applied = applyRelayTranslationToJob(jobUID, items: filteredItems, undoManager: undoManager)
        case .subCompareSession(let sessionID):
            applied = applyRelayTranslationToSubCompare(sessionID: sessionID, items: filteredItems, undoManager: undoManager)
        }

        relayPendingDiffApply = nil
        if applied > 0 {
            relayStatusMessage = "Applied \(applied) translated \(applied == 1 ? "cue" : "cues") to “\(session.destinationTitle)” (⌘Z to undo)."
        }
        return applied
    }

    /// Applies translated cues to an Extraction Job in ONE atomic `⌘Z` undo step (with `⇧⌘Z` redo),
    /// leaving Stage 1–3.5 extraction caches untouched and updating `MasteringFingerprint` cleanly.
    @discardableResult
    func applyRelayTranslationToJob(
        _ jobUID: UUID,
        items: [RelayCueDraftItem],
        undoManager: UndoManager?
    ) -> Int {
        flushPendingCueEdits()
        guard let job = fetchJob(uid: jobUID) else { return 0 }
        let existingCues = fetchCues(for: jobUID)
        let byUID = Dictionary(existingCues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })

        struct JobRelayUndoEntry: Sendable {
            let cueUID: UUID
            let wasInserted: Bool
            let beforeText: String
            let afterText: String
            let beforeStartMs: Int
            let afterStartMs: Int
            let beforeEndMs: Int
            let afterEndMs: Int
            let beforeModifiedText: Bool
            let beforeModifiedTiming: Bool
            let isItalic: Bool
            let zoneRaw: String
            let isTypeset: Bool
            let speakerLabel: String
        }

        var changes: [JobRelayUndoEntry] = []
        var skippedLocked = 0
        var nextIndex = (existingCues.map(\.index).max() ?? 0) + 1

        for item in items where item.isIncluded {
            let translated = item.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !translated.isEmpty else { continue }
            if let existing = byUID[item.cueID] {
                let locks = existing.cueLocks
                let wantsText = existing.editedText != translated
                let wantsStart = existing.startMs != item.startMs
                let wantsEnd = existing.endMs != max(item.startMs, item.endMs)
                if (wantsText && !locks.canMutateText)
                    || (wantsStart && !locks.canMutateStart)
                    || (wantsEnd && !locks.canMutateEnd) {
                    skippedLocked += 1
                }
                let nextText = locks.canMutateText ? translated : existing.editedText
                let nextStart = locks.canMutateStart ? item.startMs : existing.startMs
                let nextEnd = locks.canMutateEnd ? max(nextStart, item.endMs) : existing.endMs
                guard nextStart <= nextEnd else { continue }
                let textChanged = existing.editedText != nextText
                let timingChanged = existing.startMs != nextStart || existing.endMs != nextEnd
                guard textChanged || timingChanged else { continue }
                changes.append(JobRelayUndoEntry(
                    cueUID: existing.uid,
                    wasInserted: false,
                    beforeText: existing.editedText,
                    afterText: nextText,
                    beforeStartMs: existing.startMs,
                    afterStartMs: nextStart,
                    beforeEndMs: existing.endMs,
                    afterEndMs: nextEnd,
                    beforeModifiedText: existing.userModifiedText,
                    beforeModifiedTiming: existing.userModifiedTiming,
                    isItalic: existing.isItalic,
                    zoneRaw: existing.zoneRaw,
                    isTypeset: existing.isTypeset,
                    speakerLabel: existing.sttSpeakerLabel
                ))
                existing.editedText = nextText
                existing.startMs = nextStart
                existing.endMs = nextEnd
                if textChanged { existing.userModifiedText = true }
                if timingChanged { existing.userModifiedTiming = true }
            } else {
                let zoneRaw = item.isTopZone ? ZoneKind.top.rawValue : ZoneKind.bottom.rawValue
                let created = SubtitleCue(
                    uid: fetchCue(uid: item.cueID) == nil ? item.cueID : UUID(),
                    jobUID: jobUID,
                    index: nextIndex,
                    startMs: item.startMs,
                    endMs: max(item.startMs, item.endMs),
                    zoneRaw: zoneRaw,
                    engineAText: item.originalCueText,
                    engineBText: translated,
                    editedText: translated,
                    isItalic: item.isItalic
                )
                created.isTypeset = item.isSignOrTypeset
                created.sttSpeakerLabel = item.actorName ?? ""
                created.userModifiedText = true
                container.mainContext.insert(created)
                changes.append(JobRelayUndoEntry(
                    cueUID: created.uid,
                    wasInserted: true,
                    beforeText: "",
                    afterText: translated,
                    beforeStartMs: item.startMs,
                    afterStartMs: item.startMs,
                    beforeEndMs: max(item.startMs, item.endMs),
                    afterEndMs: max(item.startMs, item.endMs),
                    beforeModifiedText: false,
                    beforeModifiedTiming: false,
                    isItalic: item.isItalic,
                    zoneRaw: zoneRaw,
                    isTypeset: item.isSignOrTypeset,
                    speakerLabel: item.actorName ?? ""
                ))
                nextIndex += 1
            }
        }

        lastBatchSkippedLockedCount = skippedLocked
        guard !changes.isEmpty else { return 0 }
        reindexCues(for: jobUID)
        job.cueCount = fetchCues(for: jobUID).count
        do { try saveEditedModels() }
        catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return 0
        }
        invalidateExportContext()
        syncMenuState()

        let actionName = "Apply Translated Subtitles (\(changes.count) \(changes.count == 1 ? "Cue" : "Cues"))"

        func registerJobRelayUndo(isUndo: Bool, um: UndoManager?) {
            um?.registerUndo(withTarget: self) { [weak um] model in
                model.flushPendingCueEdits()
                let context = model.container.mainContext
                let liveCues = Dictionary(model.fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
                if isUndo {
                    for entry in changes {
                        if entry.wasInserted {
                            if let cue = liveCues[entry.cueUID] { context.delete(cue) }
                        } else if let cue = liveCues[entry.cueUID] {
                            cue.editedText = entry.beforeText
                            cue.startMs = entry.beforeStartMs
                            cue.endMs = entry.beforeEndMs
                            cue.userModifiedText = entry.beforeModifiedText
                            cue.userModifiedTiming = entry.beforeModifiedTiming
                        }
                    }
                } else {
                    for entry in changes {
                        if entry.wasInserted {
                            if liveCues[entry.cueUID] == nil {
                                let restored = SubtitleCue(
                                    uid: entry.cueUID,
                                    jobUID: jobUID,
                                    index: 0,
                                    startMs: entry.afterStartMs,
                                    endMs: entry.afterEndMs,
                                    zoneRaw: entry.zoneRaw,
                                    engineAText: "",
                                    engineBText: entry.afterText,
                                    editedText: entry.afterText,
                                    isItalic: entry.isItalic
                                )
                                restored.isTypeset = entry.isTypeset
                                restored.sttSpeakerLabel = entry.speakerLabel
                                restored.userModifiedText = true
                                context.insert(restored)
                            }
                        } else if let cue = liveCues[entry.cueUID] {
                            cue.editedText = entry.afterText
                            cue.startMs = entry.afterStartMs
                            cue.endMs = entry.afterEndMs
                            cue.userModifiedText = true
                            if entry.beforeStartMs != entry.afterStartMs || entry.beforeEndMs != entry.afterEndMs {
                                cue.userModifiedTiming = true
                            }
                        }
                    }
                }
                model.reindexCues(for: jobUID)
                if let owner = model.fetchJob(uid: jobUID) {
                    owner.cueCount = model.fetchCues(for: jobUID).count
                }
                do { try model.saveEditedModels() }
                catch {
                    context.rollback()
                    model.extractionErrorMessage = error.localizedDescription
                    return
                }
                model.invalidateExportContext()
                model.syncMenuState()
                registerJobRelayUndo(isUndo: !isUndo, um: um)
            }
            um?.setActionName(actionName)
        }

        registerJobRelayUndo(isUndo: true, um: undoManager)
        return changes.count
    }

    /// Applies translated cues to the open `Sub Compare` session in ONE atomic `⌘Z` undo step (with `⇧⌘Z` redo).
    @discardableResult
    func applyRelayTranslationToSubCompare(
        sessionID: UUID,
        items: [RelayCueDraftItem],
        undoManager: UndoManager?
    ) -> Int {
        guard sessionID == subCompareSessionID else { return 0 }
        let before = subCompareRows
        var rows = before
        let positions = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var appliedCount = 0
        var skippedLocked = 0

        for item in items where item.isIncluded {
            let translated = item.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !translated.isEmpty else { continue }
            if let pos = positions[item.cueID] {
                let locks = rows[pos].cueLocks
                let wantsText = rows[pos].masterText != translated
                let wantsStart = rows[pos].masterStartMs != item.startMs
                let wantsEnd = rows[pos].masterEndMs != max(item.startMs, item.endMs)
                if (wantsText && !locks.canMutateText)
                    || (wantsStart && !locks.canMutateStart)
                    || (wantsEnd && !locks.canMutateEnd) {
                    skippedLocked += 1
                }
                let nextText = locks.canMutateText ? translated : rows[pos].masterText
                let nextStart = locks.canMutateStart ? item.startMs : rows[pos].masterStartMs
                let nextEnd = locks.canMutateEnd ? max(nextStart, item.endMs) : rows[pos].masterEndMs
                guard nextStart <= nextEnd else { continue }
                let textChanged = rows[pos].masterText != nextText
                let timingChanged = rows[pos].masterStartMs != nextStart || rows[pos].masterEndMs != nextEnd
                guard textChanged || timingChanged else { continue }
                rows[pos].masterText = nextText
                if textChanged { rows[pos].userModifiedText = true }
                if timingChanged {
                    rows[pos].masterStartMs = nextStart
                    rows[pos].masterEndMs = nextEnd
                    rows[pos].timingSource = .manual
                    rows[pos].userModifiedTiming = true
                }
                appliedCount += 1
            } else {
                let inserted = SubCompareRow(
                    id: item.cueID,
                    rowIndex: rows.count + 1,
                    cells: [:],
                    status: .minorDiff,
                    masterText: translated,
                    masterStartMs: item.startMs,
                    masterEndMs: max(item.startMs, item.endMs),
                    masterIsItalic: item.isItalic,
                    masterIsTopZone: item.isTopZone,
                    timingSource: .manual,
                    isReviewed: false,
                    speakerLabel: item.actorName ?? ""
                )
                rows.append(inserted)
                appliedCount += 1
            }
        }

        lastBatchSkippedLockedCount = skippedLocked
        guard appliedCount > 0 else { return 0 }
        rows.sort { lhs, rhs in
            if lhs.masterStartMs != rhs.masterStartMs { return lhs.masterStartMs < rhs.masterStartMs }
            return lhs.rowIndex < rhs.rowIndex
        }
        for idx in rows.indices { rows[idx].rowIndex = idx + 1 }
        restoreSubCompareMasterRows(rows)
        let after = subCompareRows
        let epoch = subCompareUndoEpoch
        let actionName = "Apply Translated Subtitles (\(appliedCount) \(appliedCount == 1 ? "Cue" : "Cues"))"

        func registerSubCompareRelayUndo(restoring targetRows: [SubCompareRow], redoRows: [SubCompareRow], um: UndoManager?) {
            um?.registerUndo(withTarget: self) { [weak um] model in
                guard model.subCompareUndoEpoch == epoch, model.subCompareSessionID == sessionID else { return }
                model.restoreSubCompareMasterRows(targetRows)
                registerSubCompareRelayUndo(restoring: redoRows, redoRows: targetRows, um: um)
            }
            um?.setActionName(actionName)
        }

        registerSubCompareRelayUndo(restoring: before, redoRows: after, um: undoManager)
        return appliedCount
    }

    // MARK: - Standalone Video-Optional Export

    func exportRelayStandaloneSubtitles(format: SubtitleExportFormat) {
        guard format.isStandalone else { return }
        guard !relayDraftItems.isEmpty else {
            relayErrorMessage = "Translate subtitles before exporting."
            return
        }

        let preset = activeAIDraftsPreset()
        let rawBase = relayPrimarySourceLabel.isEmpty ? "translated_subtitles" : relayPrimarySourceLabel
        let stem = URL(fileURLWithPath: rawBase).deletingPathExtension().lastPathComponent
        let defaultName = "\(stem).\(relayTargetLanguage.exportLangTag).\(format.rawValue)"

        let panel = NSSavePanel()
        panel.title = "Export Translated Subtitles (.\(format.rawValue))"
        panel.allowedContentTypes = [format.rawValue].compactMap { UTType(filenameExtension: $0) }
        panel.nameFieldStringValue = defaultName
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        let directory = destinationURL.deletingLastPathComponent()
        var chosenStem = destinationURL.deletingPathExtension().lastPathComponent
        // Avoid duplicating `.<lang>` if user kept the suggested filename.
        let langSuffix = ".\(relayTargetLanguage.exportLangTag)"
        if chosenStem.hasSuffix(langSuffix) {
            chosenStem = String(chosenStem.dropLast(langSuffix.count))
        }

        let options = SubtitleExportOptions(
            exportSRT: format == .srt,
            exportASS: format == .ass,
            exportVTT: format == .vtt,
            exportReleaseNotes: false,
            title: stem,
            presetName: preset?.name ?? "Default",
            sourceLanguage: relaySourceLanguageCode,
            assStyle: preset?.assStyleOptions ?? .default,
            assStyleProfile: preset?.assStyleProfile,
            speakerStyleOverrides: preset?.characterSheet.speakerDialogueStyleOverrides,
            staffCredits: preset.flatMap { $0.staffCredits.isEmpty ? nil : $0.staffCredits },
            filenameTemplate: preset?.resolvedExportFilenameTemplate,
            isAIDraft: false
        )

        do {
            let result = try SubtitleRelayTranslationEngine.exportStandalone(
                items: relayDraftItems,
                mode: effectiveRelayMode,
                targetLanguage: relayTargetLanguage,
                dualHonorificsEnabled: relayEffectiveDualHonorifics,
                format: format,
                stem: chosenStem,
                to: directory,
                options: options,
                honorificsPolicy: preset?.honorificsPolicy ?? .flagMismatches,
                customHonorifics: preset?.customHonorifics ?? [],
                glossary: preset?.glossaryEntries ?? [],
                availableSpellcheckLanguages: NSSpellChecker.shared.availableLanguages
            )
            let names = result.exportedURLs.map(\.lastPathComponent).joined(separator: ", ")
            let spellNote = relayTargetLanguage.isEnglish ? "" : " • Spellcheck: \(result.resolvedSpellcheckLanguage)"
            relayStatusMessage = "Exported \(names)\(spellNote)."
        } catch {
            relayErrorMessage = error.localizedDescription
        }
    }
}

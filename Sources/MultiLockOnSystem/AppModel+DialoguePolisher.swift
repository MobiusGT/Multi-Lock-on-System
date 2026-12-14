import Foundation
import MultiLockOnSystemKit

/// Identifies which cue or Sub Compare row is currently being polished in `S-059`.
enum DialoguePolisherTarget: Equatable, Sendable {
    case subtitleCue(uid: UUID)
    case subCompareRow(rowID: UUID)
}

/// Self-contained state for the `S-059` Single-Line AI Dialogue Polisher sheet.
struct DialoguePolisherSession: Identifiable, Equatable, Sendable {
    let id: UUID = UUID()
    let target: DialoguePolisherTarget
    let cueIndex: Int
    let startMs: Int
    let endMs: Int
    let originalRawText: String
    let preservedTags: StrippedASSText
    let candidateLines: [WorkerPolishCandidate]

    var contextWindowSize: Int = 4
    var beforeContext: [DialogueContextItem] = []
    var afterContext: [DialogueContextItem] = []
    var contextClipReason: String? = nil

    var autoJapaneseText: String = ""
    var manualJapaneseText: String = ""
    var romajiText: String = ""
    var aiLiteralEnglish: String = ""

    var speakerLabel: String = ""
    var speakerDescription: String = ""
    var rememberCharacterVoice: Bool = false

    var presetUID: UUID? = nil
    var presetName: String = "Default"
    var sourceLanguage: String = "jpn"
    var honorificsPolicy: HonorificsPolicy = .flagMismatches
    var matchedGlossaryTerms: [ShowGlossaryEntry] = []
    var allGlossaryTerms: [WorkerGlossaryTerm] = []

    var userNudge: String = ""
    var suggestions: [LinePolishSuggestion] = []
    var isGenerating: Bool = false
    var progressText: String = ""
    var errorMessage: String? = nil
    var providerModelLabel: String = ""

    var durationMs: Int {
        max(100, endMs - startMs)
    }

    var plainText: String {
        preservedTags.plainText
    }

    var effectiveJapaneseText: String {
        let auto = autoJapaneseText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !auto.isEmpty { return auto }
        return manualJapaneseText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasAutoJapanese: Bool {
        !autoJapaneseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || beforeContext.contains(where: { !$0.japaneseText.isEmpty })
            || afterContext.contains(where: { !$0.japaneseText.isEmpty })
    }

    var currentCPS: Double {
        DialogueContextClipper.charactersPerSecond(text: plainText, durationMs: durationMs)
    }

    var formattedTimeRange: String {
        "\(SubtitleCue.formatMs(startMs)) → \(SubtitleCue.formatMs(endMs))"
    }
}

/// S-059 Single-Line AI Dialogue Polisher (`⌘⇧P`) across Flagged Review, STT Compare, and Sub Compare.
extension AppModel {
    func cancelDialoguePolisherBackgroundWork() {
        dialoguePolisherTask?.cancel()
        dialoguePolisherTask = nil
        dialoguePolisherProcessBox.terminateTreeAndClear()
        if dialoguePolisherSession != nil {
            dialoguePolisherSession?.isGenerating = false
            dialoguePolisherSession?.progressText = ""
        }
    }

    func closeDialoguePolisher() {
        cancelDialoguePolisherBackgroundWork()
        dialoguePolisherSession = nil
    }

    /// Invoked by `⌘⇧P` from the menu bar across Flagged Review, STT Compare, and Sub Compare.
    func openDialoguePolisherForActiveSelection() {
        switch sidebar {
        case .flaggedReview, .sttCompare:
            if let uid = selectedCueUID {
                openDialoguePolisher(forCueUID: uid)
            }
        case .subCompare:
            if let rowID = subCompareSelectedRowID ?? visibleSubCompareRows.first?.id {
                openDialoguePolisher(forSubCompareRowID: rowID)
            }
        default:
            break
        }
    }

    /// Returns `true` if a `SubtitleCue` is a `\p[1-9]` vector drawing and must disable Polish Line.
    func isCueVectorDrawing(_ cue: SubtitleCue) -> Bool {
        ASSTagPreserver.isVectorDrawing(cue.editedText)
            || ASSTagPreserver.isVectorDrawing(cue.engineBText)
            || ASSTagPreserver.isVectorDrawing(cue.engineAText)
    }

    /// Returns `true` if a `SubCompareRow` is a `\p[1-9]` vector drawing and must disable Polish Line.
    func isSubCompareRowVectorDrawing(_ row: SubCompareRow) -> Bool {
        if ASSTagPreserver.isVectorDrawing(row.masterText) { return true }
        let nonEmptyCells = (0..<4).compactMap { row.cells[$0] }
        guard !nonEmptyCells.isEmpty else { return false }
        return nonEmptyCells.allSatisfy { cell in
            if ASSTagPreserver.isVectorDrawing(cell.text) { return true }
            if let track = subCompareTracks.first(where: { $0.id == cell.trackID }) {
                let matching = track.cues.filter { cell.cueIndices.contains($0.index) }
                if !matching.isEmpty && matching.allSatisfy({ ASSTagPreserver.isVectorDrawing($0.rawText) || ASSTagPreserver.isVectorDrawing($0.text) }) {
                    return true
                }
            }
            return false
        }
    }

    /// Opens the Single-Line Dialogue Polisher for a SwiftData `SubtitleCue` (Flagged Review / STT Compare)
    /// and immediately fetches 3–4 context-aware polish options.
    func openDialoguePolisher(forCueUID uid: UUID, autoGenerate: Bool = true) {
        guard flushPendingCueEdits(),
              let cue = fetchCue(uid: uid),
              !isCueVectorDrawing(cue)
        else { return }

        selectedCueUID = uid
        let job = fetchJob(uid: cue.jobUID)
        let preset = job.flatMap { resolvedPreset(for: $0) } ?? fetchPresets().first
        let stripped = ASSTagPreserver.stripTags(cue.editedText)
        let speaker = cue.sttSpeakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let rememberedVoice = speaker.isEmpty ? nil : preset?.voiceNote(forCharacter: speaker)

        var session = DialoguePolisherSession(
            target: .subtitleCue(uid: uid),
            cueIndex: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            originalRawText: cue.editedText,
            preservedTags: stripped,
            candidateLines: [],
            autoJapaneseText: cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines),
            romajiText: cue.sttRomanized.trimmingCharacters(in: .whitespacesAndNewlines),
            aiLiteralEnglish: cue.sttEnglish.trimmingCharacters(in: .whitespacesAndNewlines),
            speakerLabel: speaker,
            speakerDescription: rememberedVoice ?? "",
            rememberCharacterVoice: rememberedVoice != nil,
            presetUID: preset?.uid,
            presetName: preset?.name ?? "Default",
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            honorificsPolicy: preset?.honorificsPolicy ?? .flagMismatches
        )

        populatePolisherContext(for: &session, preset: preset)
        dialoguePolisherSession = session
        if autoGenerate {
            generateDialoguePolishOptions()
        }
    }

    /// Opens the Single-Line Dialogue Polisher for a `SubCompareRow` (Sub Compare)
    /// and immediately fetches 3–4 context-aware polish options.
    func openDialoguePolisher(forSubCompareRowID rowID: UUID, autoGenerate: Bool = true) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let row = subCompareRows[idx]
        guard !isSubCompareRowVectorDrawing(row) else { return }

        subCompareSelectedRowID = rowID
        let preset = resolvedSubComparePreset() ?? fetchPresets().first
        let stripped = ASSTagPreserver.stripTags(row.masterText)

        // Resolve .ass Actor or diarized speaker label from row or loaded track source cues
        let resolvedSpeaker: String = {
            let direct = row.speakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !direct.isEmpty { return direct }
            for slot in 0..<4 {
                guard let cell = row.cells[slot],
                      let track = subCompareTracks.first(where: { $0.id == cell.trackID })
                else { continue }
                for cueIndex in cell.cueIndices {
                    if let cue = track.cues.first(where: { $0.index == cueIndex }),
                       let actor = cue.actorName?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !actor.isEmpty
                    {
                        return actor
                    }
                }
            }
            return ""
        }()
        let rememberedVoice = resolvedSpeaker.isEmpty ? nil : preset?.voiceNote(forCharacter: resolvedSpeaker)

        let candidates: [WorkerPolishCandidate] = subCompareTracks.compactMap { track in
            guard let cell = row.cells[track.slotIndex] else { return nil }
            let clean = ASSTagPreserver.stripTags(cell.text).plainText
            guard !clean.isEmpty else { return nil }
            return WorkerPolishCandidate(slotIndex: track.slotIndex, label: track.label, text: clean)
        }

        // Auto-attach overlapping Japanese cue from row.originalCC or subCompareOriginalCCCues
        var autoJP = row.originalCC.trimmingCharacters(in: .whitespacesAndNewlines)
        if autoJP.isEmpty && !subCompareOriginalCCCues.isEmpty {
            autoJP = overlappingJapaneseText(
                startMs: row.masterStartMs,
                endMs: row.masterEndMs,
                in: subCompareOriginalCCCues
            )
        }

        var session = DialoguePolisherSession(
            target: .subCompareRow(rowID: rowID),
            cueIndex: row.rowIndex,
            startMs: row.masterStartMs,
            endMs: row.masterEndMs,
            originalRawText: row.masterText,
            preservedTags: stripped,
            candidateLines: candidates,
            autoJapaneseText: autoJP,
            romajiText: row.romaji.trimmingCharacters(in: .whitespacesAndNewlines),
            aiLiteralEnglish: row.aiTranslation.trimmingCharacters(in: .whitespacesAndNewlines),
            speakerLabel: resolvedSpeaker,
            speakerDescription: rememberedVoice ?? "",
            rememberCharacterVoice: rememberedVoice != nil,
            presetUID: preset?.uid,
            presetName: preset?.name ?? "Default",
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            honorificsPolicy: preset?.honorificsPolicy ?? .flagMismatches
        )

        populatePolisherContext(for: &session, preset: preset)
        dialoguePolisherSession = session
        if autoGenerate {
            generateDialoguePolishOptions()
        }
    }

    /// Recomputes the clipped 3–5 before/after context packet when the user adjusts `contextWindowSize`.
    func updateDialoguePolisherContextWindow(_ newSize: Int) {
        guard var session = dialoguePolisherSession else { return }
        let clamped = min(max(3, newSize), 5)
        guard session.contextWindowSize != clamped else { return }
        session.contextWindowSize = clamped
        let preset = session.presetUID.flatMap { uid in fetchPresets().first(where: { $0.uid == uid }) }
        populatePolisherContext(for: &session, preset: preset)
        dialoguePolisherSession = session
    }

    private func populatePolisherContext(for session: inout DialoguePolisherSession, preset: ShowPreset?) {
        let boundaries: [SceneCutBoundary] = {
            if !subCompareBoundaries.isEmpty { return subCompareBoundaries }
            if !timingFixerSceneBoundaries.isEmpty { return timingFixerSceneBoundaries }
            return []
        }()

        switch session.target {
        case .subtitleCue(let uid):
            guard let cue = fetchCue(uid: uid) else { break }
            let allCues = fetchCues(for: cue.jobUID).filter { !$0.isNoise }
            if let activeIdx = allCues.firstIndex(where: { $0.uid == uid }) {
                let items = allCues.map { c in
                    DialogueContextItem(
                        startMs: c.startMs,
                        endMs: c.endMs,
                        englishText: ASSTagPreserver.stripTags(c.editedText).plainText,
                        japaneseText: c.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines),
                        romajiText: c.sttRomanized.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                let clipped = DialogueContextClipper.clip(
                    items: items,
                    activeIndex: activeIdx,
                    windowSize: session.contextWindowSize,
                    maxSilenceGapMs: DialogueContextClipper.defaultMaxSilenceGapMs,
                    sceneBoundaries: boundaries,
                    majorCutThreshold: DialogueContextClipper.defaultMajorCutThreshold
                )
                session.beforeContext = clipped.before
                session.afterContext = clipped.after
                session.contextClipReason = clipped.clipSummary
            }

        case .subCompareRow(let rowID):
            if let activeIdx = subCompareRows.firstIndex(where: { $0.id == rowID }) {
                let items = subCompareRows.map { r -> DialogueContextItem in
                    var jp = r.originalCC.trimmingCharacters(in: .whitespacesAndNewlines)
                    if jp.isEmpty && !subCompareOriginalCCCues.isEmpty {
                        jp = overlappingJapaneseText(startMs: r.masterStartMs, endMs: r.masterEndMs, in: subCompareOriginalCCCues)
                    }
                    return DialogueContextItem(
                        startMs: r.masterStartMs,
                        endMs: r.masterEndMs,
                        englishText: ASSTagPreserver.stripTags(r.masterText).plainText,
                        japaneseText: jp,
                        romajiText: r.romaji.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                let clipped = DialogueContextClipper.clip(
                    items: items,
                    activeIndex: activeIdx,
                    windowSize: session.contextWindowSize,
                    maxSilenceGapMs: DialogueContextClipper.defaultMaxSilenceGapMs,
                    sceneBoundaries: boundaries,
                    majorCutThreshold: DialogueContextClipper.defaultMajorCutThreshold
                )
                session.beforeContext = clipped.before
                session.afterContext = clipped.after
                session.contextClipReason = clipped.clipSummary
            }
        }

        // Match Show Preset glossary entries relevant to this line & its immediate neighborhood
        let glossaryEntries = preset?.glossaryEntries ?? []
        let haystack = (
            [session.plainText, session.effectiveJapaneseText, session.romajiText, session.speakerLabel]
            + session.beforeContext.flatMap { [$0.englishText, $0.japaneseText] }
            + session.afterContext.flatMap { [$0.englishText, $0.japaneseText] }
        ).joined(separator: " ").lowercased()

        session.matchedGlossaryTerms = glossaryEntries.filter { entry in
            let termLower = entry.term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let readingLower = entry.readingOrAlias.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return (!termLower.isEmpty && haystack.contains(termLower))
                || (!readingLower.isEmpty && haystack.contains(readingLower))
        }
        session.allGlossaryTerms = glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }
    }

    private func overlappingJapaneseText(startMs: Int, endMs: Int, in referenceCues: [SubCompareCue]) -> String {
        let matches = referenceCues.filter { ref in
            let overlap = min(endMs, ref.endMs) - max(startMs, ref.startMs)
            return overlap > 120
        }
        return matches
            .map { ASSTagPreserver.stripTags($0.text).plainText }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Invokes `polish_line` in the local Python worker for the active `DialoguePolisherSession`.
    func generateDialoguePolishOptions(
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockResponses: [String]? = nil
    ) {
        guard var session = dialoguePolisherSession else { return }

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            session.errorMessage = LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription
            dialoguePolisherSession = session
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
            session.errorMessage = error.localizedDescription
            dialoguePolisherSession = session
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
                session.errorMessage = error.localizedDescription
                dialoguePolisherSession = session
                return
            }
        }

        let prevLines = session.beforeContext.map {
            WorkerPolishContextLine(text: $0.englishText, romaji: $0.romajiText, originalText: $0.japaneseText)
        }
        let nextLines = session.afterContext.map {
            WorkerPolishContextLine(text: $0.englishText, romaji: $0.romajiText, originalText: $0.japaneseText)
        }

        // Prioritize matched glossary terms first, followed by full show glossary
        let prioritizedGlossary: [WorkerGlossaryTerm] = {
            let matched = session.matchedGlossaryTerms.map {
                WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
            }
            let matchedKeys = Set(matched.map { $0.term.lowercased() })
            let rest = session.allGlossaryTerms.filter { !matchedKeys.contains($0.term.lowercased()) }
            return Array((matched + rest).prefix(120))
        }()

        let request = LinePolishRunRequest(
            target: target,
            sourceLanguage: session.sourceLanguage,
            currentMasterText: session.plainText,
            candidates: session.candidateLines,
            originalCC: session.effectiveJapaneseText,
            romaji: session.romajiText,
            aiTranslation: session.aiLiteralEnglish,
            prevContext: prevLines,
            nextContext: nextLines,
            glossary: prioritizedGlossary,
            toneHint: nil,
            durationMs: session.durationMs,
            speakerLabel: session.speakerLabel.isEmpty ? nil : session.speakerLabel,
            speakerDescription: session.speakerDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : session.speakerDescription.trimmingCharacters(in: .whitespacesAndNewlines),
            honorificsPolicy: session.honorificsPolicy.rawValue,
            userNudge: session.userNudge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : session.userNudge.trimmingCharacters(in: .whitespacesAndNewlines),
            maxRateLimitWaitSeconds: engines.configuration.geminiMaxRateLimitWaitSeconds,
            launchConfiguration: launch,
            mockResponses: mockResponses
        )

        cancelDialoguePolisherBackgroundWork()
        session.isGenerating = true
        session.errorMessage = nil
        session.progressText = "Generating 3–4 dialogue polish options with \(target.model)…"
        session.providerModelLabel = "\(target.engine) · \(target.model)"
        dialoguePolisherSession = session

        let sessionID = session.id
        let procBox = WorkerProcessBox()
        dialoguePolisherProcessBox = procBox

        dialoguePolisherTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.dialoguePolisherProcessBox === procBox {
                    self.dialoguePolisherTask = nil
                }
            }

            let onProgress: @Sendable (String) -> Void = { [weak self] msg in
                DispatchQueue.main.async { [weak self] in
                    guard let self,
                          self.dialoguePolisherProcessBox === procBox,
                          self.dialoguePolisherSession?.id == sessionID
                    else { return }
                    self.dialoguePolisherSession?.progressText = msg
                }
            }

            do {
                let outcome = try await LinePolishRunner.run(
                    request: request,
                    processBox: procBox,
                    onProgress: onProgress
                )
                guard !Task.isCancelled,
                      self.dialoguePolisherProcessBox === procBox,
                      self.dialoguePolisherSession?.id == sessionID
                else { return }
                self.dialoguePolisherSession?.isGenerating = false
                self.dialoguePolisherSession?.progressText = ""
                self.dialoguePolisherSession?.suggestions = outcome.suggestions
                self.dialoguePolisherSession?.providerModelLabel = "\(outcome.provider) · \(outcome.model)"
            } catch is CancellationError {
                guard self.dialoguePolisherProcessBox === procBox,
                      self.dialoguePolisherSession?.id == sessionID
                else { return }
                self.dialoguePolisherSession?.isGenerating = false
                self.dialoguePolisherSession?.progressText = ""
            } catch {
                guard self.dialoguePolisherProcessBox === procBox,
                      self.dialoguePolisherSession?.id == sessionID
                else { return }
                self.dialoguePolisherSession?.isGenerating = false
                self.dialoguePolisherSession?.progressText = ""
                self.dialoguePolisherSession?.errorMessage = error.localizedDescription
            }
        }
    }

    /// Tag-safe, atomically `⌘Z`-undoable apply of a selected `LinePolishSuggestion`.
    func applyDialoguePolishOption(
        _ option: LinePolishSuggestion,
        undoManager: UndoManager? = nil
    ) {
        guard let session = dialoguePolisherSession else { return }

        // Save per-character voice note when opted in
        if session.rememberCharacterVoice,
           !session.speakerLabel.isEmpty,
           let presetUID = session.presetUID
        {
            updateCharacterVoiceNote(
                session.speakerDescription,
                forCharacter: session.speakerLabel,
                in: presetUID,
                undoManager: nil
            )
        }

        let tagSafeText = ASSTagPreserver.reattachTags(to: option.text, from: session.preservedTags)
        let appliedOption = LinePolishSuggestion(text: tagSafeText, tone: option.tone, note: option.note)

        switch session.target {
        case .subtitleCue(let uid):
            guard flushPendingCueEdits() else { return }
            updateCueText(
                uid: uid,
                newText: tagSafeText,
                logReleaseNoteIfTracked: true,
                rationale: "AI Dialogue Polish [\(option.tone)]: \(option.note)",
                undoManager: undoManager
            )
            _ = flushPendingCueEdits()

        case .subCompareRow(let rowID):
            applySubComparePolishSuggestion(
                rowID: rowID,
                suggestion: appliedOption,
                undoManager: undoManager
            )
        }

        closeDialoguePolisher()
    }
}

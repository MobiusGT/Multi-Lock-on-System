import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Reads each audited job's cues in a dedicated context, off the main actor. Only values leave the actor.
@ModelActor
private actor SeasonCueReader {
    func read(jobUIDs: [UUID]) throws -> [UUID: [SeasonCueInput]] {
        var out: [UUID: [SeasonCueInput]] = [:]
        for jobUID in jobUIDs {
            try Task.checkCancellation()
            let descriptor = FetchDescriptor<SubtitleCue>(
                predicate: #Predicate { $0.jobUID == jobUID }, sortBy: [SortDescriptor(\.index)]
            )
            out[jobUID] = try modelContext.fetch(descriptor).map {
                SeasonCueInput(id: $0.uid, cue: ExportableSubtitleCue(record: $0))
            }
        }
        return out
    }

    func readIntelligenceCues(jobUIDs: [UUID]) throws -> [UUID: [SeasonIntelligenceCueSnapshot]] {
        var out: [UUID: [SeasonIntelligenceCueSnapshot]] = [:]
        for jobUID in jobUIDs {
            try Task.checkCancellation()
            let descriptor = FetchDescriptor<SubtitleCue>(
                predicate: #Predicate { $0.jobUID == jobUID }, sortBy: [SortDescriptor(\.index)]
            )
            out[jobUID] = try modelContext.fetch(descriptor).compactMap { cue in
                guard !cue.isNoise else { return nil }
                return SeasonIntelligenceCueSnapshot(
                    id: cue.uid,
                    index: cue.index,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: cue.editedText,
                    sourceText: cue.sttOriginal,
                    speakerLabel: cue.sttSpeakerLabel,
                    isApproved: cue.isVerified || cue.userApprovedText
                )
            }
        }
        return out
    }
}

private nonisolated struct SeasonIntelligenceCueSnapshot: Sendable {
    let id: UUID
    let index: Int
    let startMs: Int
    let endMs: Int
    let text: String
    let sourceText: String
    let speakerLabel: String
    let isApproved: Bool
}

private nonisolated struct SeasonIntelligenceEpisodeSnapshot: Sendable {
    let id: UUID
    let source: SeasonEpisodeSource
    let title: String
    let presetUID: UUID?
    let chapters: [MediaChapter]
    let preloadedCues: [SeasonIntelligenceCueSnapshot]
}

/// One season scope: Show Presets linked by a shared glossary term, audited together.
struct SeasonScopeChoice: Hashable, Identifiable {
    let id: UUID
    let memberIDs: Set<UUID>
    let title: String
    let episodeCount: Int
}

/// One text rewrite with the flags needed to restore it exactly on undo.
private struct SeasonTextChange {
    let source: SeasonEpisodeSource
    let cueID: UUID
    let fromText: String
    let toText: String
    let fromModified: Bool
    let toModified: Bool

    var inverse: SeasonTextChange {
        SeasonTextChange(source: source, cueID: cueID, fromText: toText, toText: fromText,
                         fromModified: toModified, toModified: fromModified)
    }
}

extension AppModel {
    // MARK: Scope

    /// Jobs whose cues are settled enough to audit. Running extractions are skipped.
    private func isSeasonAuditable(_ job: ExtractionJob) -> Bool {
        job.status != .extracting && (job.status == .completed || job.cueCount > 0)
    }

    private func seasonPreset(for job: ExtractionJob, presets: [ShowPreset]) -> ShowPreset? {
        if let uid = job.presetUID, let match = presets.first(where: { $0.uid == uid }) { return match }
        return presets.first(where: { $0.name == job.presetName }) ?? presets.first
    }

    private var seasonIncludesSubCompareSession: Bool {
        subCompareRows.contains { !$0.masterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Show Preset groups present in the queue (and the open Sub Compare session), largest first.
    func seasonScopeChoices(jobs: [ExtractionJob], presets: [ShowPreset]) -> [SeasonScopeChoice] {
        var used: [UUID] = []
        var episodeCounts: [UUID: Int] = [:]
        for job in jobs where isSeasonAuditable(job) {
            guard let preset = seasonPreset(for: job, presets: presets) else { continue }
            if episodeCounts[preset.uid] == nil { used.append(preset.uid) }
            episodeCounts[preset.uid, default: 0] += 1
        }
        if seasonIncludesSubCompareSession, let preset = resolvedSubComparePreset() {
            if episodeCounts[preset.uid] == nil { used.append(preset.uid) }
            episodeCounts[preset.uid, default: 0] += 1
        }
        let byID = Dictionary(uniqueKeysWithValues: presets.map { ($0.uid, $0) })
        let glossaries = Dictionary(uniqueKeysWithValues: used.map { ($0, byID[$0]?.glossaryEntries ?? []) })

        var assigned: Set<UUID> = []
        var choices: [SeasonScopeChoice] = []
        for anchor in used where !assigned.contains(anchor) {
            let members = SeasonConsistencyAggregator.linkedPresetIDs(anchor: anchor, glossaries: glossaries)
            assigned.formUnion(members)
            let ordered = used.filter(members.contains)
            choices.append(SeasonScopeChoice(
                id: anchor,
                memberIDs: members,
                title: ordered.compactMap { byID[$0]?.name }.joined(separator: " + "),
                episodeCount: ordered.reduce(0) { $0 + (episodeCounts[$1] ?? 0) }
            ))
        }
        return choices.enumerated()
            .sorted { $0.element.episodeCount != $1.element.episodeCount ? $0.element.episodeCount > $1.element.episodeCount : $0.offset < $1.offset }
            .map(\.element)
    }

    /// The remembered scope, else the one holding the selected job, else the largest.
    func resolvedSeasonScope(in choices: [SeasonScopeChoice], jobs: [ExtractionJob], presets: [ShowPreset]) -> SeasonScopeChoice? {
        if let anchor = seasonConsistencyAnchorPresetUID, let match = choices.first(where: { $0.memberIDs.contains(anchor) }) {
            return match
        }
        if let selected = selectedJobUID, let job = jobs.first(where: { $0.uid == selected }),
           let preset = seasonPreset(for: job, presets: presets),
           let match = choices.first(where: { $0.memberIDs.contains(preset.uid) }) {
            return match
        }
        return choices.first
    }

    // MARK: Audit

    func cancelSeasonConsistencyAudit() {
        seasonConsistencyTask?.cancel()
        seasonConsistencyTask = nil
        seasonConsistencyGeneration &+= 1
        isAuditingSeason = false
        cancelSeasonIntelligence()
    }

    func cancelSeasonIntelligence() {
        seasonIntelligenceTask?.cancel()
        seasonIntelligenceTask = nil
        seasonIntelligenceGeneration &+= 1
        isComputingSeasonIntelligence = false
    }

    /// Snapshots the scope on the main actor, then reads cues and audits off it. A newer request supersedes this one.
    func refreshSeasonConsistency() {
        guard flushPendingCueEdits() else { return }
        cancelSeasonConsistencyAudit()
        let generation = seasonConsistencyGeneration
        seasonConsistencyErrorMessage = nil

        let jobs = orderedQueueJobs()
        let presets = fetchPresets()
        let choices = seasonScopeChoices(jobs: jobs, presets: presets)
        guard let scope = resolvedSeasonScope(in: choices, jobs: jobs, presets: presets) else {
            seasonConsistencyReport = .empty
            return
        }

        var episodes: [SeasonEpisodeInput] = []
        var jobUIDs: [UUID] = []
        for job in jobs where isSeasonAuditable(job) {
            guard let preset = seasonPreset(for: job, presets: presets), scope.memberIDs.contains(preset.uid) else { continue }
            jobUIDs.append(job.uid)
            episodes.append(SeasonEpisodeInput(
                id: job.uid, source: .extractionJob, title: job.title, presetName: preset.name,
                honorificsPolicy: preset.honorificsPolicy, glossary: preset.glossaryEntries,
                exportOptions: Self.makeSeasonConsistencyExportOptions(
                    videoWidth: job.videoWidth, videoHeight: job.videoHeight, title: job.title, preset: preset
                ),
                cues: []
            ))
        }
        if seasonIncludesSubCompareSession, let preset = resolvedSubComparePreset(), scope.memberIDs.contains(preset.uid) {
            let rows = subCompareRows.filter { !$0.masterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let cues = zip(rows, makeSubCompareExportableCues()).map { row, cue in
                SeasonCueInput(id: row.id, cue: cue, candidateTexts: row.cells.keys.sorted().compactMap { row.cells[$0]?.text })
            }
            let title = "\(subCompareSessionTitle) (Sub Compare)"
            episodes.append(SeasonEpisodeInput(
                id: subCompareSessionID, source: .comparisonSession, title: title, presetName: preset.name,
                honorificsPolicy: preset.honorificsPolicy, glossary: preset.glossaryEntries,
                exportOptions: Self.makeSeasonConsistencyExportOptions(
                    videoWidth: subCompareVideoWidth, videoHeight: subCompareVideoHeight, title: title, preset: preset
                ),
                cues: cues
            ))
        }

        isAuditingSeason = true
        let container = container
        let snapshot = episodes
        let run = activity("Season Consistency", page: .captureQueue, step: "Checking episodes…") { [weak self] in
            self?.seasonConsistencyGeneration &+= 1
            self?.isAuditingSeason = false
        }
        seasonConsistencyTask = run.task { [weak self] in
            do {
                let jobCues = try await SeasonCueReader(modelContainer: container).read(jobUIDs: jobUIDs)
                var episodes = snapshot
                for index in episodes.indices where episodes[index].source == .extractionJob {
                    episodes[index].cues = jobCues[episodes[index].id] ?? []
                }
                let report = try await SeasonConsistencyAggregator.audit(episodes)
                guard let self, self.seasonConsistencyGeneration == generation else { return }
                self.seasonConsistencyReport = report
                self.isAuditingSeason = false
                self.seasonConsistencyTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.seasonConsistencyGeneration == generation else { return }
                run.fail(error)
                self.seasonConsistencyErrorMessage = error.localizedDescription
                self.isAuditingSeason = false
                self.seasonConsistencyTask = nil
            }
        }
        refreshSeasonIntelligence(scope: scope, jobs: jobs, presets: presets)
    }

    // MARK: 12-20a-2 Season Intelligence (Semantic Search, Recaps & OP/ED Version Clusters)

    private func refreshSeasonIntelligence(
        scope: SeasonScopeChoice,
        jobs: [ExtractionJob],
        presets: [ShowPreset]
    ) {
        cancelSeasonIntelligence()
        let generation = seasonIntelligenceGeneration
        var episodeSnapshots: [SeasonIntelligenceEpisodeSnapshot] = []
        var jobUIDs: [UUID] = []

        for job in jobs where isSeasonAuditable(job) {
            guard let preset = seasonPreset(for: job, presets: presets), scope.memberIDs.contains(preset.uid) else { continue }
            jobUIDs.append(job.uid)
            episodeSnapshots.append(
                SeasonIntelligenceEpisodeSnapshot(
                    id: job.uid,
                    source: .extractionJob,
                    title: job.title,
                    presetUID: preset.uid,
                    chapters: job.probedChapters,
                    preloadedCues: []
                )
            )
        }
        if seasonIncludesSubCompareSession, let preset = resolvedSubComparePreset(), scope.memberIDs.contains(preset.uid) {
            let preloaded = subCompareRows.enumerated().map { idx, row in
                SeasonIntelligenceCueSnapshot(
                    id: row.id,
                    index: idx + 1,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    text: row.masterText,
                    sourceText: row.originalCC,
                    speakerLabel: "",
                    isApproved: row.isReviewed
                )
            }
            episodeSnapshots.append(
                SeasonIntelligenceEpisodeSnapshot(
                    id: subCompareSessionID,
                    source: .comparisonSession,
                    title: "\(subCompareSessionTitle) (Sub Compare)",
                    presetUID: preset.uid,
                    chapters: subCompareChapters,
                    preloadedCues: preloaded
                )
            )
        }

        guard !episodeSnapshots.isEmpty else {
            seasonSearchDocuments = []
            seasonSearchResults = []
            seasonIntelligenceRecaps = []
            seasonIntelligenceOPEDReport = .empty
            return
        }

        isComputingSeasonIntelligence = true
        let container = container
        let root = presetAssetsRootDirectory
        let snapshots = episodeSnapshots

        let run = activity("Season Intelligence", page: .captureQueue, step: "Checking recaps and songs…") { [weak self] in
            self?.cancelSeasonIntelligence()
        }
        seasonIntelligenceTask = run.task { [weak self] in
            do {
                let jobCues = try await SeasonCueReader(modelContainer: container).readIntelligenceCues(jobUIDs: jobUIDs)
                let computed = try await Self.computeSeasonIntelligence(
                    episodes: snapshots,
                    jobCues: jobCues,
                    rootDirectory: root
                )
                guard !Task.isCancelled, let self, self.seasonIntelligenceGeneration == generation else { return }
                self.seasonSearchDocuments = computed.documents
                self.seasonIntelligenceRecaps = computed.recaps
                self.seasonIntelligenceOPEDReport = computed.opedReport
                self.isComputingSeasonIntelligence = false
                self.seasonIntelligenceTask = nil
                if !self.seasonSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.runSeasonSemanticSearch()
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.seasonIntelligenceGeneration == generation else { return }
                run.fail(error)
                self.isComputingSeasonIntelligence = false
                self.seasonIntelligenceTask = nil
            }
        }
    }

    @concurrent
    nonisolated private static func computeSeasonIntelligence(
        episodes: [SeasonIntelligenceEpisodeSnapshot],
        jobCues: [UUID: [SeasonIntelligenceCueSnapshot]],
        rootDirectory: URL
    ) async throws -> (
        documents: [SemanticSearchCueDocument],
        recaps: [RecapMatchSpan],
        opedReport: OPEDVersionReport
    ) {
        let store = ZGMFXLocalStore(rootDirectory: rootDirectory)
        var signaturesByPreset: [UUID: [AcousticThemeSignature]] = [:]
        var documents: [SemanticSearchCueDocument] = []
        var recapInputs: [RecapEpisodeInput] = []
        var opedInputs: [OPEDEpisodeInput] = []

        for ep in episodes {
            try Task.checkCancellation()
            let cues = ep.source == .extractionJob ? (jobCues[ep.id] ?? []) : ep.preloadedCues
            let sigs: [AcousticThemeSignature] = {
                guard let pid = ep.presetUID else { return [] }
                if let cached = signaturesByPreset[pid] { return cached }
                let loaded = store.loadSignatures(presetUID: pid)
                signaturesByPreset[pid] = loaded
                return loaded
            }()

            for cue in cues {
                documents.append(
                    SemanticSearchCueDocument(
                        id: cue.id,
                        episodeID: ep.id,
                        episodeTitle: ep.title,
                        source: ep.source,
                        timestampMs: cue.startMs,
                        speakerLabel: cue.speakerLabel.isEmpty ? nil : cue.speakerLabel,
                        text: cue.text,
                        sourceText: cue.sourceText.isEmpty ? nil : cue.sourceText,
                        isApproved: cue.isApproved
                    )
                )
            }

            if ep.source == .extractionJob {
                recapInputs.append(
                    RecapEpisodeInput(
                        id: ep.id,
                        episodeTitle: ep.title,
                        cues: cues.map {
                            RecapCueInput(
                                id: $0.id,
                                index: $0.index,
                                startMs: $0.startMs,
                                endMs: $0.endMs,
                                sourceText: $0.sourceText,
                                translatedText: $0.text,
                                isReviewedOrApproved: $0.isApproved
                            )
                        },
                        acousticSignatures: sigs
                    )
                )
            }

            for chapter in ep.chapters where chapter.kind == .opening || chapter.kind == .ending {
                let kind: OPEDKind = chapter.kind == .opening ? .opening : .ending
                let lyrics = cues
                    .filter { $0.startMs >= chapter.startMs - 500 && $0.endMs <= chapter.endMs + 500 }
                    .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let matchingSig = sigs.first { sig in
                    let upper = sig.label.uppercased()
                    return kind == .opening ? upper.contains("OP") : upper.contains("ED")
                }
                opedInputs.append(
                    OPEDEpisodeInput(
                        episodeID: ep.id,
                        episodeTitle: ep.title,
                        kind: kind,
                        startMs: chapter.startMs,
                        endMs: chapter.endMs,
                        lyricLines: lyrics,
                        acousticSignature: matchingSig
                    )
                )
            }
        }

        try Task.checkCancellation()
        let recaps = RecapSceneRecognizer.detectAcrossSeason(episodes: recapInputs)
        let opedReport = OPEDVersionDetector.analyze(opedInputs)
        return (documents, recaps, opedReport)
    }

    /// Runs 100% local on-device semantic subtitle search over `seasonSearchDocuments`.
    func runSeasonSemanticSearch() {
        let query = seasonSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            seasonSearchResults = []
            return
        }
        let filter = SemanticSearchFilter(
            speaker: seasonSearchSpeakerFilter,
            episodeID: seasonSearchEpisodeFilter,
            approvedOnly: seasonSearchApprovedOnly
        )
        seasonSearchResults = LocalSemanticSubtitleSearchEngine.search(
            query: query,
            in: seasonSearchDocuments,
            filter: filter,
            limit: 40
        )
    }

    /// Applies opt-in reviewed prior-episode translations for a detected recap/flashback span
    /// in one single atomic `⌘Z` undo step.
    @discardableResult
    func applyRecapSpanTranslations(
        _ span: RecapMatchSpan,
        undoManager: UndoManager? = nil
    ) -> Int {
        let changes = span.proposedTranslations.filter { $0.currentText != $0.proposedText }
        guard !changes.isEmpty, flushPendingCueEdits() else { return 0 }
        let rewrites = changes.map { item in
            CueRewrite(
                source: .job(span.targetEpisodeID),
                cueID: item.targetCueID,
                expectedText: item.currentText,
                newText: item.proposedText
            )
        }
        let applied = applyCueRewrites(
            rewrites,
            actionName: "Apply Recap Translations (\(changes.count))",
            undoManager: undoManager
        )
        if applied > 0 {
            invalidateExportContext()
            refreshSeasonConsistency()
        }
        return applied
    }

    // MARK: Jump to Episode / Cue

    /// Selects the episode (and cue, when given), then opens the workspace that edits it:
    /// STT Compare for an Extraction Job, Sub Compare for the open comparison session.
    func jumpToSeasonEpisode(_ episodeID: UUID, source: SeasonEpisodeSource, cueID: UUID? = nil) {
        guard flushPendingCueEdits() else { return }
        switch source {
        case .extractionJob:
            guard fetchJob(uid: episodeID) != nil else { return }
            selectedJobUID = episodeID
            goToCue(cueID.flatMap { fetchCue(uid: $0)?.jobUID == episodeID ? $0 : nil })
            sidebar = .sttCompare
        case .comparisonSession:
            guard episodeID == subCompareSessionID else { return }
            sidebar = .subCompare
            if let cueID, subCompareRows.contains(where: { $0.id == cueID }) {
                if !visibleSubCompareRows.contains(where: { $0.id == cueID }) { subCompareFilter = .all }
                seekSubComparePlayer(toRowID: cueID)
            }
        }
    }

    func jumpToSeasonFinding(_ finding: SeasonConsistencyFinding) {
        jumpToSeasonEpisode(finding.episodeID, source: finding.source, cueID: finding.cueID)
    }

    /// Opens the Show Preset behind a font, style or Honorifics Policy finding.
    func openSeasonFindingPreset(_ finding: SeasonConsistencyFinding) {
        let presets = fetchPresets()
        let preset: ShowPreset? = switch finding.source {
        case .extractionJob: fetchJob(uid: finding.episodeID).flatMap { seasonPreset(for: $0, presets: presets) }
        case .comparisonSession: resolvedSubComparePreset()
        }
        guard let preset else { return }
        selectedPresetUID = preset.uid
        sidebar = .presetsGlossary
    }

    // MARK: Batch Glossary Fix

    /// Applies canonical spellings across every listed episode as one atomic, undoable step, then re-audits.
    func applySeasonFixes(_ findings: [SeasonConsistencyFinding], actionName: String, undoManager: UndoManager?) {
        let fixable = findings.filter(\.isFixable)
        guard !fixable.isEmpty, flushPendingCueEdits() else { return }

        func currentText(_ source: SeasonEpisodeSource, _ cueID: UUID) -> String? {
            switch source {
            case .extractionJob: fetchCue(uid: cueID)?.editedText
            case .comparisonSession: subCompareRows.first { $0.id == cueID }?.masterText
            }
        }
        func isModified(_ source: SeasonEpisodeSource, _ cueID: UUID) -> Bool {
            switch source {
            case .extractionJob: fetchCue(uid: cueID)?.userModifiedText ?? false
            case .comparisonSession: subCompareRows.first { $0.id == cueID }?.userModifiedText ?? false
            }
        }

        var targets: [UUID: String] = [:]
        var sources: [UUID: SeasonEpisodeSource] = [:]
        var order: [UUID] = []
        for finding in fixable {
            guard let cueID = finding.cueID, sources[cueID] == nil,
                  let text = currentText(finding.source, cueID) else { continue }
            sources[cueID] = finding.source
            targets[cueID] = text
            order.append(cueID)
        }
        let original = targets

        // Glossary fixes compose per cue; honorific fixes apply only to a cue still unchanged since the audit.
        for edit in SeasonConsistencyAggregator.glossaryFixPlan(for: fixable, currentTexts: targets) {
            targets[edit.cueID] = edit.newText
        }
        for finding in fixable where finding.category != .glossary {
            guard let cueID = finding.cueID, let suggested = finding.suggestedText,
                  let current = targets[cueID], current == original[cueID],
                  current == finding.originalText
                    || current.trimmingCharacters(in: .whitespacesAndNewlines) == finding.originalText else { continue }
            targets[cueID] = suggested
        }

        func isTextLocked(_ source: SeasonEpisodeSource, _ cueID: UUID) -> Bool {
            switch source {
            case .extractionJob: fetchCue(uid: cueID)?.cueLocks.isTextLocked ?? false
            case .comparisonSession: subCompareRows.first { $0.id == cueID }?.cueLocks.isTextLocked ?? false
            }
        }

        var skippedLocked = 0
        let changes: [SeasonTextChange] = order.compactMap { cueID in
            guard let source = sources[cueID], let from = original[cueID], let to = targets[cueID], from != to else { return nil }
            if isTextLocked(source, cueID) {
                skippedLocked += 1
                return nil
            }
            return SeasonTextChange(source: source, cueID: cueID, fromText: from, toText: to,
                                    fromModified: isModified(source, cueID), toModified: true)
        }
        lastBatchSkippedLockedCount = skippedLocked
        guard !changes.isEmpty else {
            refreshSeasonConsistency()
            return
        }
        commitSeasonTextChanges(changes, actionName: actionName, undoManager: undoManager)
    }

    private func commitSeasonTextChanges(_ changes: [SeasonTextChange], actionName: String, undoManager: UndoManager?) {
        let epoch = subCompareUndoEpoch
        // Job cues commit in one save first, so a failed save leaves both job cues and session rows untouched.
        for change in changes where change.source == .extractionJob {
            guard let cue = fetchCue(uid: change.cueID) else { continue }
            cue.editedText = change.toText
            cue.userModifiedText = change.toModified
        }
        do {
            try container.mainContext.save()
        } catch {
            container.mainContext.rollback()
            seasonConsistencyErrorMessage = error.localizedDescription
            return
        }
        var touchedSession = false
        for change in changes where change.source == .comparisonSession {
            guard let index = subCompareRows.firstIndex(where: { $0.id == change.cueID }) else { continue }
            subCompareRows[index].masterText = change.toText
            subCompareRows[index].userModifiedText = change.toModified
            touchedSession = true
        }
        if touchedSession {
            refreshSubCompareLiveSubtitles()
            subCompareOnSessionMutated?()
        }
        invalidateExportContext()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            // A replaced Sub Compare session invalidates its rows; job cues stay undoable.
            let inverse = changes.reversed()
                .filter { $0.source == .extractionJob || model.subCompareUndoEpoch == epoch }
                .map(\.inverse)
            guard !inverse.isEmpty, model.flushPendingCueEdits() else { return }
            model.commitSeasonTextChanges(inverse, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
        refreshSeasonConsistency()
    }

    static func makeSeasonConsistencyExportOptions(
        videoWidth: Int,
        videoHeight: Int,
        title: String,
        preset: ShowPreset?
    ) -> SubtitleExportOptions {
        SubtitleExportOptions(
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            title: title,
            presetName: preset?.name ?? "Default",
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            assStyle: preset?.assStyleOptions ?? .default,
            assStyleProfile: preset?.assStyleProfile,
            staffCredits: preset.flatMap { $0.staffCredits.isEmpty ? nil : $0.staffCredits }
        )
    }
}

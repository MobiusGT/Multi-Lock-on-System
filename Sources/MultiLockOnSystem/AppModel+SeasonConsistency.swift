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
        seasonConsistencyTask = Task { [weak self] in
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
                self.seasonConsistencyErrorMessage = error.localizedDescription
                self.isAuditingSeason = false
                self.seasonConsistencyTask = nil
            }
        }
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
            selectedCueUID = cueID.flatMap { fetchCue(uid: $0)?.jobUID == episodeID ? $0 : nil }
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

        let changes: [SeasonTextChange] = order.compactMap { cueID in
            guard let source = sources[cueID], let from = original[cueID], let to = targets[cueID], from != to else { return nil }
            return SeasonTextChange(source: source, cueID: cueID, fromText: from, toText: to,
                                    fromModified: isModified(source, cueID), toModified: true)
        }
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

import Foundation
import MultiLockOnSystemKit
import SwiftData

// MARK: - 17d OP / ED marking, saved with the season

/// Visible names shared by the Cue menu, the review pages, Theater QC and the Season panel.
enum SeasonSongCopy {
    static func markSelected(_ kind: OPEDKind) -> String { "Mark Selected as \(kind.shortTitle)" }

    static func range(_ mark: SeasonSongMark) -> String {
        "\(time(mark.startMs))–\(time(mark.endMs))"
    }

    static func saved(_ mark: SeasonSongMark) -> String {
        "\(mark.kind.shortTitle) \(range(mark)) Saved to Season"
    }

    static func time(_ ms: Int) -> String { SeasonTranslationMemoryEngine.formatCompactTimestamp(ms) }
}

extension AppModel {
    // MARK: Episode

    /// The episode a Theater QC session or a review page shows, as season data knows it.
    private struct SongEpisode {
        let scope: TheaterQCScope
        let id: UUID
        let title: String
        let preset: ShowPreset?
        let cues: [SeasonSongCue]
    }

    private func songEpisode(_ scope: TheaterQCScope) -> SongEpisode? {
        switch scope {
        case .job(let uid):
            guard flushPendingCueEdits(), let job = fetchJob(uid: uid) else { return nil }
            return SongEpisode(scope: scope, id: uid, title: job.title, preset: resolvedPreset(for: job),
                               cues: songCues(fetchCues(for: uid)))
        case .subCompareSession(let id):
            guard id == subCompareSessionID else { return nil }
            let rows = subCompareRows.map {
                SeasonSongCue(id: $0.id, startMs: $0.masterStartMs, endMs: $0.masterEndMs, text: $0.masterText, locks: $0.cueLocks)
            }
            return SongEpisode(scope: scope, id: id, title: subCompareSessionTitle, preset: resolvedSubComparePreset(), cues: rows)
        }
    }

    /// Signs and noise over a song are not its lyrics.
    private func songCues(_ cues: [SubtitleCue]) -> [SeasonSongCue] {
        cues.filter { !$0.isNoise && !$0.isTypeset }.map {
            SeasonSongCue(id: $0.uid, startMs: $0.startMs, endMs: $0.endMs, text: $0.editedText, locks: $0.cueLocks)
        }
    }

    /// The marks of the season an episode belongs to. Reading `seasonMemoryRevision` keeps views current after ⌘Z.
    func seasonSongMarks(for scope: TheaterQCScope) -> SeasonSongMarks {
        _ = seasonMemoryRevision
        let preset = switch scope {
        case .job(let uid): fetchJob(uid: uid).flatMap { resolvedPreset(for: $0) }
        case .subCompareSession: resolvedSubComparePreset()
        }
        return preset?.seasonSongMarks ?? .empty
    }

    // MARK: Save & clear

    /// Saves a marked range, with the lines sung in it, to the season, and keeps the episode's own OP or ED chapter
    /// in step. One `⌘Z` step. Cues are only read. Returns nil when the range is not valid or there is no Show Preset.
    @discardableResult
    func saveSeasonSong(_ kind: OPEDKind, _ range: Range<Int>, scope: TheaterQCScope, undoManager: UndoManager?) -> SeasonSongMark? {
        guard let episode = songEpisode(scope), let preset = episode.preset,
              let mark = SeasonSongMark(
                  kind: kind, episodeID: episode.id, episodeTitle: episode.title,
                  startMs: range.lowerBound, endMs: range.upperBound,
                  lines: SeasonSongEngine.lines(in: range, from: episode.cues)
              ) else { return nil }
        let name = "Mark \(kind.shortTitle)"
        var marks = preset.seasonSongMarks
        marks.upsert(mark)
        // Marking the same range again leaves no extra Undo step.
        if let saved = preset.seasonSongMarks.mark(kind, episodeID: episode.id),
           (saved.startMs, saved.endMs) == (mark.startMs, mark.endMs), saved.lines == mark.lines,
           editableSongChapters(scope).map({ SeasonSongEngine.chapters($0, marking: kind, range) == $0 }) ?? true {
            return saved
        }
        inOneUndoStep(undoManager) {
            updatePresetSongMarks(marks, for: preset.uid, actionName: name, undoManager: undoManager)
            updateSongChapters(scope, name: name, undoManager: undoManager) {
                SeasonSongEngine.chapters($0, marking: kind, range)
            }
        }
        return mark
    }

    func clearSeasonSong(_ kind: OPEDKind, scope: TheaterQCScope, undoManager: UndoManager?) {
        guard let episode = songEpisode(scope), let preset = episode.preset,
              let mark = preset.seasonSongMarks.mark(kind, episodeID: episode.id) else { return }
        let name = "Clear \(kind.shortTitle) Range"
        inOneUndoStep(undoManager) {
            var marks = preset.seasonSongMarks
            marks.remove(kind, episodeID: episode.id)
            updatePresetSongMarks(marks, for: preset.uid, actionName: name, undoManager: undoManager)
            updateSongChapters(scope, name: name, undoManager: undoManager) {
                SeasonSongEngine.chapters($0, clearing: mark)
            }
        }
    }

    /// Nil for ordered chapters: they belong to linked files and stay locked, as in the export sheet.
    private func editableSongChapters(_ scope: TheaterQCScope) -> [MediaChapter]? {
        switch scope {
        case .job(let uid): fetchJob(uid: uid).flatMap { $0.hasOrderedChapters ? nil : $0.probedChapters }
        case .subCompareSession: subCompareChapters
        }
    }

    private func updateSongChapters(
        _ scope: TheaterQCScope, name: String, undoManager: UndoManager?, change: ([MediaChapter]) -> [MediaChapter]
    ) {
        guard let current = editableSongChapters(scope) else { return }
        let chapters = change(current)
        guard chapters != current else { return }
        switch scope {
        case .job(let uid):
            guard let job = fetchJob(uid: uid) else { return }
            let previous = CueBatchState(job, cues: fetchCues(for: uid), selection: selectedCueUID, chapters: true)
            job.probedChapters = chapters
            finishCueBatch(previous, name: name, manager: undoManager)
        case .subCompareSession(let id):
            setSubCompareChapters(chapters, session: id, name: name, undoManager: undoManager)
        }
    }

    private func setSubCompareChapters(_ chapters: [MediaChapter], session: UUID, name: String, undoManager: UndoManager?) {
        let previous = subCompareChapters
        subCompareChapters = chapters
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.subCompareSessionID == session else { return }
            model.setSubCompareChapters(previous, session: session, name: name, undoManager: undoManager)
        }
        undoManager?.setActionName(name)
    }

    private func inOneUndoStep(_ undoManager: UndoManager?, _ change: () -> Void) {
        undoManager?.beginUndoGrouping()
        change()
        undoManager?.endUndoGrouping()
    }

    // MARK: Selected lines

    /// Marks the selection that `id` belongs to, from its first start to its last end.
    @discardableResult
    func markSelectionAsSong(_ kind: OPEDKind, at id: UUID, undoManager: UndoManager?) -> SeasonSongMark? {
        let targets = lineSelection.ids.contains(id) ? lineSelection.ids : [id]
        let scope: TheaterQCScope
        if sidebar == .subCompare {
            scope = .subCompareSession(subCompareSessionID)
        } else if let job = fetchCue(uid: id)?.jobUID {
            scope = .job(job)
        } else { return nil }
        guard let episode = songEpisode(scope),
              let range = SeasonSongEngine.range(of: episode.cues.filter { targets.contains($0.id) }) else { return nil }
        let mark = saveSeasonSong(kind, range, scope: scope, undoManager: undoManager)
        seasonSongNotice = mark.map(SeasonSongCopy.saved) ?? "Choose a Show Preset for this episode first"
        return mark
    }

    /// Runs **Mark Selected as OP** or **ED** from the Cue menu.
    func markActiveLinesAsSong(_ kind: OPEDKind, undoManager: UndoManager?) {
        guard let id = sidebar == .subCompare ? subCompareSelectedRow?.id : selectedCueUID else { return }
        markSelectionAsSong(kind, at: id, undoManager: undoManager)
    }

    // MARK: Theater QC

    /// Sets one end of the range at the playhead. Once both ends are set, the range is saved to the season by itself.
    func setTheaterQCSong(_ kind: OPEDKind, _ edge: SeasonSongRangeDraft.Edge, atMs ms: Int? = nil) {
        guard let session = theaterQC else { return }
        let saved = seasonSongMarks(for: session.scope).mark(kind, episodeID: session.scope.episodeID)
        var draft = session.songDrafts[kind] ?? SeasonSongRangeDraft(startMs: saved?.startMs, endMs: saved?.endMs)
        guard draft.set(edge, atMs: ms ?? theaterQCPlayer.currentPlayheadMs()) else {
            showTheaterQCPill("The \(kind.shortTitle) must end after it starts")
            return
        }
        guard let range = draft.range else {
            session.songDrafts[kind] = draft
            let next = edge == .start ? "Now set its end." : "Now set its start."
            showTheaterQCPill("\(kind.shortTitle) \(edge == .start ? "Start" : "End") Set. \(next)")
            return
        }
        if let mark = saveSeasonSong(kind, range, scope: session.scope, undoManager: session.undoManager) {
            session.songDrafts[kind] = nil
            showTheaterQCPill(SeasonSongCopy.saved(mark))
        } else {
            session.songDrafts[kind] = draft
            showTheaterQCPill("Choose a Show Preset for this episode first")
        }
    }

    func clearTheaterQCSong(_ kind: OPEDKind) {
        guard let session = theaterQC else { return }
        session.songDrafts[kind] = nil
        clearSeasonSong(kind, scope: session.scope, undoManager: session.undoManager)
        showTheaterQCPill("\(kind.shortTitle) Range Cleared")
    }

    func applyTheaterQCSeasonSong(_ mark: SeasonSongMark) {
        guard let session = theaterQC, let jobUID = session.scope.jobUID else { return }
        let result = applySeasonSong(mark, toJob: jobUID, undoManager: session.undoManager)
        showTheaterQCPill(result)
    }

    // MARK: Reuse in another episode

    /// Opens the marked episode at the first line of its OP or ED.
    func jumpToSeasonSong(_ mark: SeasonSongMark) {
        let isSubCompare = mark.episodeID == subCompareSessionID
        guard let episode = songEpisode(isSubCompare ? .subCompareSession(mark.episodeID) : .job(mark.episodeID)) else { return }
        let first = episode.cues.filter { $0.endMs > mark.startMs && $0.startMs < mark.endMs }.min { $0.startMs < $1.startMs }
        jumpToSeasonEpisode(mark.episodeID, source: isSubCompare ? .comparisonSession : .extractionJob, cueID: first?.id)
    }

    /// Puts a marked OP or ED into another episode: its chapter, the corrected lyrics, and the lines the episode
    /// lacks. Runs only when asked, as one `⌘Z` step, and never changes a locked cue. Returns what happened.
    @discardableResult
    func applySeasonSong(_ mark: SeasonSongMark, toJob jobUID: UUID, undoManager: UndoManager?) -> String {
        let title = mark.kind.shortTitle
        guard mark.episodeID != jobUID, flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return "Nothing to apply" }
        let cues = fetchCues(for: jobUID)
        // A template already adds its own lyrics on export.
        let preset = resolvedPreset(for: job)
        let template = mark.kind == .opening ? preset?.openingTemplateASSPath : preset?.endingTemplateASSPath
        guard let plan = SeasonSongEngine.plan(
            mark, cues: songCues(cues), chapters: job.probedChapters, durationMs: Int(job.durationSeconds * 1_000),
            addsMissingLines: template?.isEmpty ?? true
        ) else { return "This episode is too short for the season’s \(title)" }

        let at = "\(title) at \(SeasonSongCopy.time(plan.startMs))"
        lastBatchSkippedLockedCount = plan.skippedLocked
        let chapters = job.hasOrderedChapters
            ? job.probedChapters
            : SeasonSongEngine.chapters(job.probedChapters, marking: mark.kind, plan.startMs..<plan.endMs)
        guard !plan.textChanges.isEmpty || !plan.newCues.isEmpty || chapters != job.probedChapters else {
            return "\(at): already up to date"
        }

        let previous = CueBatchState(job, cues: cues, selection: selectedCueUID, chapters: true)
        for change in plan.textChanges {
            guard let cue = cues.first(where: { $0.uid == change.cueID }), cue.cueLocks.canMutateText else { continue }
            cue.editedText = change.text
            cue.userModifiedText = true
        }
        for line in plan.newCues {
            container.mainContext.insert(SubtitleCue(
                jobUID: jobUID, index: cues.count + 1, startMs: line.startMs, endMs: line.endMs,
                engineAText: "", engineBText: "", editedText: line.text
            ))
        }
        if !plan.newCues.isEmpty { reindexCues(for: jobUID) }
        if chapters != job.probedChapters { job.probedChapters = chapters }
        var saved = false
        inOneUndoStep(undoManager) {
            saved = finishCueBatch(previous, name: "Apply Season \(title)", manager: undoManager)
        }
        guard saved else { return "Couldn’t save the season’s \(title)" }
        let counts = [
            plan.textChanges.isEmpty ? nil : "\(plan.textChanges.count) corrected",
            plan.newCues.isEmpty ? nil : "\(plan.newCues.count) added",
            plan.skippedLocked == 0 ? nil : "\(plan.skippedLocked) locked and kept",
        ].compactMap(\.self)
        return counts.isEmpty ? at : "\(at): \(counts.joined(separator: ", "))"
    }
}

import Foundation
import MultiLockOnSystemKit
import SwiftData

/// `enm` is the line as it is stored, with honorifics. `eng` hides them.
typealias HonorificTrack = HonorificsExportTrack.Language

/// A line whose `eng` and `enm` text differ. Both are stored as one text.
struct HonorificLine {
    /// The text of the `eng` track.
    let eng: String
    let source: HonorificsExportCue
    let engine: HonorificsExportEngine
}

/// A line that the list of STT Compare scrolls to.
struct CueReveal: Equatable {
    let uid: UUID
    /// A jump puts the line in the middle. A moved line only has to stay in sight.
    var isCentered = true
}

/// What **Fix** or **Fix Formatting** did.
struct HygieneFixResult: Equatable {
    var fixed = 0
    var skippedLocked = 0

    var message: String {
        func lines(_ count: Int) -> String { count == 1 ? "1 line" : "\(count) lines" }
        return switch (fixed, skippedLocked) {
        case (0, 0): "Nothing to fix"
        case (0, _): "Nothing changed. \(lines(skippedLocked)) with locked text skipped"
        case (_, 0): "Fixed \(lines(fixed))"
        default: "Fixed \(lines(fixed)). \(lines(skippedLocked)) with locked text skipped"
        }
    }
}

/// 18d: what a tag on several lines did.
struct LineTagResult: Equatable {
    var changed = 0
    var skippedLocked = 0

    /// Nil when every line was changed, because the badges show that already.
    var message: String? {
        guard skippedLocked > 0 else { return nil }
        return "\(skippedLocked) locked \(skippedLocked == 1 ? "line" : "lines") skipped"
    }
}

/// 18d: a tag that the selection bar puts on every selected line, or takes away when they all have it.
enum LineTag: Hashable, CaseIterable {
    case op, ed, karaoke, sign

    var section: SongSection? {
        switch self {
        case .op: .op
        case .ed: .ed
        case .karaoke, .sign: nil
        }
    }

    func isOn(_ cue: SubtitleCue) -> Bool {
        self == .sign ? cue.isTaggedSign : isOn(cue.song)
    }

    func isOn(_ song: SongTag) -> Bool {
        switch self {
        case .op, .ed: song.section == section
        case .karaoke: song.isKaraoke
        case .sign: false
        }
    }

    var title: String {
        switch self {
        case .op, .ed: section?.shortTitle ?? ""
        case .karaoke: "Karaoke"
        case .sign: "Sign"
        }
    }

    /// The same in full, for help and VoiceOver.
    var name: String {
        switch self {
        case .op: "Opening"
        case .ed: "Ending"
        case .karaoke, .sign: title
        }
    }
}

/// 18k: what **Clear All** deletes, in numbers for its confirmation.
struct ClearAllScope: Equatable {
    /// Nil when only lines without an episode go.
    var jobUID: UUID?
    var title = ""
    var lines = 0
    /// Locked lines go too, so the confirmation says how many.
    var locked = 0
    /// Lines of episodes that are no longer in the Queue.
    var leftovers = 0

    var isEmpty: Bool { lines + leftovers == 0 }

    /// all 305 lines of “Episode 1” (2 locked) and 606 lines left over from episodes no longer in the Queue
    var summary: String {
        var parts: [String] = []
        if lines > 0 {
            parts.append("\(lines == 1 ? "the line" : "all \(lines) lines") of “\(title)”" + (locked > 0 ? " (\(locked) locked)" : ""))
        }
        if leftovers > 0 {
            parts.append("\(leftovers) \(leftovers == 1 ? "line" : "lines") left over from episodes no longer in the Queue")
        }
        return parts.joined(separator: " and ")
    }
}

/// 18b: starting over, jumps, sign tags, the order of the rows and hygiene warnings in STT Compare.
extension AppModel {
    // MARK: - New Project

    /// What **Clear All** would delete now. `listed` is the episode of the selected line.
    ///
    /// That episode can be gone. Then the only episode with lines counts, because the list shows its lines too. With several,
    /// none is picked for you, and only the lines without an episode go.
    func clearAllScope(for listed: UUID?) -> ClearAllScope {
        let leftovers = leftoverCues().count
        var job = listed.flatMap { fetchJob(uid: $0) }
        if job == nil {
            let others = fetchJobs().filter { hasCues(for: $0.uid) }
            job = others.count == 1 ? others.first : nil
        }
        guard let job else { return ClearAllScope(leftovers: leftovers) }
        let cues = fetchCues(for: job.uid)
        return ClearAllScope(
            jobUID: job.uid, title: job.title, lines: cues.count,
            locked: cues.count { !$0.cueLocks.permits(structural: true) }, leftovers: leftovers
        )
    }

    /// Deletes every line of the episode, locked ones too, with its transcripts and cached transcription, so STT Compare is
    /// blank for a new project. The lines without an episode go with them, because the list would show them again. One `⌘Z`
    /// brings all lines back with their locks. The video and the episode stay. Without an episode, only leftovers go.
    @discardableResult
    func clearSTTCompareWorkspace(for jobUID: UUID?, undoManager: UndoManager? = nil) -> Bool {
        guard jobUID == nil || extractionJobUID != jobUID, flushPendingCueEdits() else { return false }
        let job = jobUID.flatMap { fetchJob(uid: $0) }
        let leftovers = leftoverCues(), gone = Set(leftovers.map(\.jobUID))
        let cues = (job.map { fetchCues(for: $0.uid) } ?? []) + leftovers
        let previous: CueBatchState
        if let job {
            previous = CueBatchState(job, cues: cues, selection: selectedCueUID, leftovers: gone)
        } else if let first = gone.first {
            previous = CueBatchState(leftoversOf: first, and: gone, cues: cues, selection: selectedCueUID)
        } else {
            return false
        }
        selectedCueUID = nil
        for cue in cues { container.mainContext.delete(cue) }
        if let job { forgetTranscription(of: job) }
        guard finishCueBatch(previous, name: "Clear Sub Review", manager: undoManager) else {
            selectedCueUID = previous.selection
            return false
        }
        if let job { clearCachedSTTResults(for: job.uid) }

        // Nothing on screen may still show the old project.
        selectedJobUID = job?.uid ?? selectedJobUID.flatMap { fetchJob(uid: $0)?.uid }
        lineSelection = LineSelection()
        cueToReveal = nil
        searchText = ""
        sttCompareRows = []
        if jobUID != nil, pendingGlossaryApplyJobUID == jobUID { dismissPendingGlossaryApply() }
        audioClipPlayer.stop()
        voiceClipAudition.stop()
        syncPopOutVideoPlayer(toMs: 0, activeCueText: nil)
        cueStills.cancelAll()
        cueStills = CueStillLoader()
        sttCompareSession &+= 1
        return true
    }

    // MARK: - Jumps

    /// Selects a line because someone asked to go there: Next and Previous, a search result, a warning or a link from another
    /// place. Only this makes STT Compare scroll. Clicking or typing in a line never moves the list.
    func goToCue(_ uid: UUID?) {
        selectedCueUID = uid
        cueToReveal = uid.map { CueReveal(uid: $0) }
    }

    /// 18m: selects the line above or below. The list of **Classic** moves only as far as it has to, so the lines around the
    /// active one stay where they are.
    func stepToCue(_ uid: UUID?) {
        selectedCueUID = uid
        cueToReveal = uid.map { CueReveal(uid: $0, isCentered: false) }
    }

    /// Goes to the next (1) or previous (-1) line of STT Compare whose transcript means something else than its subtitle.
    @discardableResult
    func goToMismatch(by step: Int) -> Bool {
        let cues = selectedJobUID.map { fetchCues(for: $0) } ?? fetchCues()
        let mismatches = Set(cues.lazy.filter(\.hasSTTMismatch).map(\.uid))
        let current = selectedCueUID.flatMap(sttCompareRows.firstIndex)
        let next = step > 0
            ? sttCompareRows[(current.map { $0 + 1 } ?? 0)...].first(where: mismatches.contains)
            : sttCompareRows[..<(current ?? 0)].last(where: mismatches.contains)
        guard let next else { return false }
        goToCue(next)
        return true
    }

    // MARK: - The Line Beside Its Picture

    /// The `eng` and `enm` text of a line. Nil when they are the same.
    func honorificLine(for cue: SubtitleCue) -> HonorificLine? {
        let source = CueHonorificEvidence.exportCue(
            ExportableSubtitleCue(record: cue), id: cue.uid.uuidString, json: cue.sttHonorificsJSON
        )
        let engine = findReplaceEngine(for: .job(cue.jobUID))
        guard let tracks = try? engine.analyze([source]).tracks,
              let eng = tracks.first(where: { $0.language == .eng })?.cues.first?.text,
              let enm = tracks.first(where: { $0.language == .enm })?.cues.first?.text, eng != enm
        else { return nil }
        return HonorificLine(eng: eng, source: source, engine: engine)
    }

    /// 20s: a line as one of its two tracks has it. `enm` is the text of the line, like in its text box.
    func exportCue(of cue: SubtitleCue, in track: HonorificTrack) -> ExportableSubtitleCue {
        let line = ExportableSubtitleCue(record: cue)
        guard track == .eng else { return line }
        let source = CueHonorificEvidence.exportCue(line, id: cue.uid.uuidString, json: cue.sttHonorificsJSON)
        let tracks = try? findReplaceEngine(for: .job(cue.jobUID)).analyze([source]).tracks
        return tracks?.first { $0.language == .eng }?.cues.first ?? line
    }

    /// Types over a line in the gallery or below its full frame. What is typed over `eng` is stored with the honorifics that
    /// track hides, so `enm` keeps them. Refused while the text is locked.
    @discardableResult
    func editLine(
        _ text: String, uid: UUID, eng line: HonorificLine? = nil, isOneStep: Bool = false, undoManager: UndoManager? = nil
    ) -> Bool {
        fetchCue(uid: uid).map { editLine(text, of: $0, eng: line, isOneStep: isOneStep, undoManager: undoManager) } ?? false
    }

    @discardableResult
    func editLine(
        _ text: String, of cue: SubtitleCue, in episode: ExtractionJob? = nil, eng line: HonorificLine? = nil, isOneStep: Bool = false, undoManager: UndoManager? = nil
    ) -> Bool {
        guard cue.cueLocks.canMutateText else {
            lastBatchSkippedLockedCount = 1
            return false
        }
        updateText(
            of: cue, in: episode, newText: line.map { $0.engine.sourceText(forEditedPlain: text, of: $0.source) } ?? text,
            logReleaseNoteIfTracked: true, rationale: "Inline Sub Review edit", isOneStep: isOneStep, undoManager: undoManager
        )
        return true
    }

    // MARK: - Signs

    /// The note a new sign tag starts with. People usually go on with `Sign: store plaque`.
    static let defaultSignComment = "Sign"

    /// Tags a cue as a sign, with a note, or removes the tag and the note. Refused while the text is locked.
    @discardableResult
    func setCueSign(_ isSign: Bool, uid: UUID, undoManager: UndoManager? = nil) -> Bool {
        setTag(.sign, isSign, on: [uid], undoManager: undoManager).changed > 0
    }

    private static func setSign(_ isSign: Bool, on cue: SubtitleCue) {
        guard isSign != cue.isTaggedSign else { return }
        cue.isSignMarked = isSign
        cue.signComment = isSign ? defaultSignComment : ""
        if cue.isTypesetSweepProbe {
            // Dynamic Auto-Signs also made it typeset. Now it is dialogue.
            cue.isTypesetSweepProbe = false
            cue.isTypeset = false
            cue.flagReasonsRaw = cue.flagReasons.filter { $0 != CueFlagReason.typeset.rawValue }.joined(separator: "|")
        }
    }

    /// Changes the note of a tagged sign. An empty note adds nothing to `.ass`. Refused while the text is locked.
    @discardableResult
    func setSignComment(_ comment: String, uid: UUID, undoManager: UndoManager? = nil) -> Bool {
        changeCue(uid, name: "Edit Sign Comment", undoManager: undoManager) { cue in
            if cue.isTaggedSign { cue.signComment = comment.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    // MARK: - 18d Tags on One or Several Lines

    /// Puts a tag on lines that lack it, or takes it off when every line that can change has it. **OP** and **ED** replace each
    /// other. One `⌘Z` step. Lines with locked text stay as they are and are counted.
    @discardableResult
    func toggleTag(_ tag: LineTag, on uids: Set<UUID>, undoManager: UndoManager? = nil) -> LineTagResult {
        let open = uids.compactMap { fetchCue(uid: $0) }.filter(\.cueLocks.canMutateText)
        return setTag(tag, !open.allSatisfy(tag.isOn), on: uids, undoManager: undoManager)
    }

    @discardableResult
    func setTag(_ tag: LineTag, _ isOn: Bool, on uids: Set<UUID>, undoManager: UndoManager? = nil) -> LineTagResult {
        let name = switch tag {
        case .sign: isOn ? "Mark as Sign" : "Remove Sign Tag"
        case .op, .ed, .karaoke: isOn ? "Mark as \(tag.title)" : "Remove \(tag.title) Tag"
        }
        return changeCues(uids, name: name, undoManager: undoManager) { cue in
            guard tag.isOn(cue) != isOn else { return }
            switch tag {
            case .op, .ed: cue.song.section = isOn ? tag.section ?? .none : .none
            case .karaoke: cue.song.isKaraoke = isOn
            case .sign: Self.setSign(isOn, on: cue)
            }
        }
    }

    // MARK: - Row Order

    /// The rows of STT Compare that belong to the episode of a line. While no episode is selected, the list shows every one,
    /// and a line only moves and combines inside its own.
    func sttCompareRows(inEpisodeOf uid: UUID) -> [UUID] {
        guard let jobUID = fetchCue(uid: uid)?.jobUID else { return [] }
        let episode = Set(fetchCues(for: jobUID).map(\.uid))
        return sttCompareRows.filter(episode.contains)
    }

    /// The row under a line in STT Compare, as the list shows it now.
    func sttCompareRow(after uid: UUID) -> UUID? {
        let rows = sttCompareRows(inEpisodeOf: uid)
        return rows.firstIndex(of: uid).flatMap { rows.dropFirst($0 + 1).first }
    }

    /// Moves rows to another place in STT Compare's list. Only the list changes: numbers, times and locks stay, so a locked
    /// line can move too.
    @discardableResult
    func moveCues(_ uids: Set<UUID>, to destination: CueListDestination, undoManager: UndoManager? = nil) -> Bool {
        let target = switch destination { case .before(let uid), .after(let uid): uid }
        guard flushPendingCueEdits(), let jobUID = fetchCue(uid: target)?.jobUID,
              let places = CueListOrderEngine.moving(uids, to: destination, in: fetchCues(for: jobUID).map(\.listItem))
        else { return false }
        return setListOrder(places, for: jobUID, name: uids.count == 1 ? "Move Line" : "Move Lines", undoManager: undoManager)
    }

    /// Moves a line, or the selection it belongs to, one row up (-1) or down (1). It does what dragging does.
    @discardableResult
    func moveCue(_ uid: UUID, by step: Int, undoManager: UndoManager? = nil) -> Bool {
        let moving = lineTargets(uid), rows = sttCompareRows(inEpisodeOf: uid)
        let places = rows.indices.filter { moving.contains(rows[$0]) }
        guard let first = places.first, let last = places.last else { return false }
        let destination: CueListDestination? = if step < 0 {
            first > 0 ? .before(rows[first - 1]) : nil
        } else {
            last + 1 < rows.count ? .after(rows[last + 1]) : nil
        }
        guard let destination, moveCues(moving, to: destination, undoManager: undoManager) else { return false }
        cueToReveal = CueReveal(uid: uid, isCentered: false)
        return true
    }

    /// Puts every row back in the order of the times.
    @discardableResult
    func sortCuesByTime(for jobUID: UUID, undoManager: UndoManager? = nil) -> Bool {
        guard flushPendingCueEdits() else { return false }
        let places = Dictionary(fetchCues(for: jobUID).map { ($0.uid, 0) }, uniquingKeysWith: { first, _ in first })
        return setListOrder(places, for: jobUID, name: "Sort Lines by Time", undoManager: undoManager)
    }

    private func setListOrder(_ places: [UUID: Int], for jobUID: UUID, name: String, undoManager: UndoManager?) -> Bool {
        var previous: [UUID: Int] = [:]
        for cue in fetchCues(for: jobUID) {
            guard let place = places[cue.uid], place != cue.listOrder else { continue }
            previous[cue.uid] = cue.listOrder
            cue.listOrder = place
        }
        guard !previous.isEmpty, saveCueChanges() else { return false }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            _ = model.setListOrder(previous, for: jobUID, name: name, undoManager: undoManager)
        }
        undoManager?.setActionName(name)
        return true
    }

    // MARK: - Hygiene

    /// Fixes the punctuation and spacing of one line in one `⌘Z` step. Locked text stays as it is.
    @discardableResult
    func fixHygiene(uid: UUID, undoManager: UndoManager? = nil) -> HygieneFixResult {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid) else { return HygieneFixResult() }
        return applyHygieneFixes(
            to: [SubtitleQCCueInput(record: cue)], source: .job(cue.jobUID), name: "Fix Formatting", undoManager: undoManager
        )
    }

    /// **Fix Formatting**: every safe fix in one `⌘Z` step. Dismissed warnings and lines with locked text stay as they are.
    @discardableResult
    func autoFixHygiene(in source: CueRewriteSource, undoManager: UndoManager? = nil) -> HygieneFixResult {
        guard flushPendingCueEdits() else { return HygieneFixResult() }
        let inputs = switch source {
        case .job(let uid): qcInputs(forJob: uid)
        case .subCompare: ExportCueTable.qcInputs(rows: subCompareRows)
        }
        return applyHygieneFixes(to: inputs, source: source, name: "Fix Formatting", undoManager: undoManager)
    }

    private func applyHygieneFixes(
        to inputs: [SubtitleQCCueInput], source: CueRewriteSource, name: String, undoManager: UndoManager?
    ) -> HygieneFixResult {
        let batch = SubtitleHygieneEngine.batch(for: inputs)
        let rewrites = batch.fixes.map {
            CueRewrite(source: source, cueID: $0.cueID, expectedText: $0.originalText, newText: $0.updatedText)
        }
        let fixed = applyCueRewrites(rewrites, actionName: name, undoManager: undoManager)
        lastBatchSkippedLockedCount = batch.skippedLockedCount
        return HygieneFixResult(fixed: fixed, skippedLocked: batch.skippedLockedCount)
    }

    /// Hides the warnings a line shows now, or only those of one rule, here and in Pre-Export Subtitle QC. The text stays as it is, so this also works
    /// on a locked line.
    @discardableResult
    func dismissHygiene(uid: UUID, rule: SubtitleHygieneRule? = nil, undoManager: UndoManager? = nil) -> Bool {
        changeCue(uid, name: "Dismiss Warning", respectsTextLock: false, undoManager: undoManager) { cue in
            cue.dismissedHygieneRuleIDs.formUnion(
                rule.map { [$0.rawValue] } ?? SubtitleHygieneEngine.findings(for: SubtitleQCCueInput(record: cue)).map(\.ruleID)
            )
        }
    }

    /// Shows the dismissed warnings of an episode again, or only those of one line.
    @discardableResult
    func restoreDismissedHygiene(for jobUID: UUID, uid: UUID? = nil, undoManager: UndoManager? = nil) -> Bool {
        if let uid {
            return changeCue(uid, name: "Restore Warnings", respectsTextLock: false, undoManager: undoManager) { cue in
                cue.dismissedHygieneRaw = ""
            }
        }
        guard flushPendingCueEdits() else { return false }
        let dismissed = fetchCues(for: jobUID).filter { !$0.dismissedHygieneRaw.isEmpty }
        return setDismissedHygiene(
            Dictionary(dismissed.map { ($0.uid, "") }, uniquingKeysWith: { first, _ in first }), for: jobUID, undoManager: undoManager
        )
    }

    private func setDismissedHygiene(_ rules: [UUID: String], for jobUID: UUID, undoManager: UndoManager?) -> Bool {
        var previous: [UUID: String] = [:]
        for cue in fetchCues(for: jobUID) {
            guard let value = rules[cue.uid], value != cue.dismissedHygieneRaw else { continue }
            previous[cue.uid] = cue.dismissedHygieneRaw
            cue.dismissedHygieneRaw = value
        }
        guard !previous.isEmpty, saveCueChanges() else { return false }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            _ = model.setDismissedHygiene(previous, for: jobUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Restore Warnings")
        return true
    }

    // MARK: - One Undo Step

    /// Changes one cue as one `⌘Z` step, with redo. Nothing is saved or registered when `change` leaves the cue as it was.
    private func changeCue(
        _ uid: UUID, name: String, respectsTextLock: Bool = true, undoManager: UndoManager?, _ change: (SubtitleCue) -> Void
    ) -> Bool {
        changeCues([uid], name: name, respectsTextLock: respectsTextLock, undoManager: undoManager, change).changed > 0
    }

    /// The same for any number of cues. Those with locked text are left out and counted.
    func changeCues(
        _ uids: Set<UUID>, name: String, respectsTextLock: Bool = true, undoManager: UndoManager?, _ change: (SubtitleCue) -> Void
    ) -> LineTagResult {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits() else { return LineTagResult() }
        let cues = uids.compactMap { fetchCue(uid: $0) }
        let open = cues.filter { !respectsTextLock || $0.cueLocks.canMutateText }
        var before: [CueEditState] = [], jobs: Set<UUID> = []
        for cue in open {
            let state = CueEditState(cue)
            change(cue)
            guard CueEditState(cue) != state else { continue }
            before.append(state)
            jobs.insert(cue.jobUID)
        }
        var result = LineTagResult(skippedLocked: cues.count - open.count)
        if !before.isEmpty {
            guard saveCueChanges(flagsOf: jobs) else { return LineTagResult() }
            registerCueStates(before, name: name, undoManager: undoManager)
            syncSeasonThemes(after: before)
            result.changed = before.count
        }
        lastBatchSkippedLockedCount = result.skippedLocked
        return result
    }

    private func registerCueStates(_ states: [CueEditState], name: String, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.flushPendingCueEdits() else { return }
            var current: [CueEditState] = [], jobs: Set<UUID> = []
            for state in states {
                guard let cue = model.fetchCue(uid: state.uid) else { continue }
                current.append(CueEditState(cue))
                state.install(on: cue)
                jobs.insert(cue.jobUID)
            }
            guard !current.isEmpty, model.saveCueChanges(flagsOf: jobs) else { return }
            model.registerCueStates(current, name: name, undoManager: undoManager)
            model.syncSeasonThemes(after: current)
        }
        undoManager?.setActionName(name)
    }

    /// A changed song tag or lyric also changes the season's opening or ending, including on undo and redo.
    private func syncSeasonThemes(after states: [CueEditState]) {
        let jobs = states.compactMap { state -> UUID? in
            guard let cue = fetchCue(uid: state.uid) else { return nil }
            let changed = cue.song.section != .none && cue.editedText != state.record.editedText
            return changed || cue.song != (state.record.song ?? SongTag()) ? cue.jobUID : nil
        }
        for jobUID in Set(jobs) { syncSeasonThemes(with: jobUID) }
    }

    /// Saves, or takes the change back and shows why. Everything that reads the cues for an export starts over.
    func saveCueChanges(flagsOf jobs: Set<UUID> = []) -> Bool {
        for jobUID in jobs { updateFlaggedCount(for: jobUID) }
        do { try saveEditedModels() }
        catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return false
        }
        invalidateExportContext()
        syncMenuState()
        return true
    }
}

extension SubtitleCue {
    var listItem: CueListItem { CueListItem(id: uid, index: index, startMs: startMs, order: listOrder) }
    var hasSTTMismatch: Bool { flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue) }
    /// `#007`, as every row of STT Compare shows it.
    var numberLabel: String { "#\(String(format: "%03d", index))" }

    /// The second half of a split stays below the first one in the list, and has its song tag. The parts of a split sign are
    /// both signs in the same place on screen.
    func follow(_ cue: SubtitleCue) {
        listOrder = cue.listOrder
        song = cue.song
        guard cue.isTaggedSign else { return }
        isSignMarked = cue.isSignMarked
        signComment = cue.signComment
        isTypesetSweepProbe = cue.isTypesetSweepProbe
        isTypeset = cue.isTypeset
        typesetCategory = cue.typesetCategory
        textColorHex = cue.textColorHex
        typesetBoundsJSON = cue.typesetBoundsJSON
    }
}

import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData

extension LineSelection {
    /// A click with the keys that were held. ⇧ wins over ⌘, as in Finder.
    mutating func click(_ id: UUID, active: UUID?, order: [UUID], modifiers: NSEvent.ModifierFlags) -> UUID {
        click(id, active: active, order: order, modifier: modifiers.contains(.shift) ? .range : modifiers.contains(.command) ? .toggle : .none)
    }
}

/// Copy shared by every **Combine** button and menu item.
enum CombineLinesCopy {
    static func title(selected count: Int) -> String {
        count > 1 ? "Combine Selected Lines" : "Combine with Next"
    }

    /// `keepsFirst` is false where combining two lines joins their text, as in Sub Compare. `next` names the line below
    /// where the list decides which one that is, as in STT Compare.
    static func help(
        selected count: Int, issue: CueCoalescingEngine.CombineIssue? = nil, keepsFirst: Bool = true, next: String? = nil
    ) -> String {
        // 18d: in STT Compare the lines need not follow each other.
        if count > 1, next != nil {
            return switch issue {
            case .apart: "Select lines of one episode to combine them"
            case .locked: "Unlock the times of the first selected line, and the other lines, to combine them"
            case nil: "Keep the text of the first selected line, cover the time of all \(count) and remove the others (⌥⌘M, undo with ⌘Z). Lines between them stay as they are"
            }
        }
        return switch issue {
        case .apart: "Select lines that follow each other in the same zone to combine them"
        case .locked: "Unlock every selected line to combine them"
        case nil:
            if count > 1 {
                "Combine the \(count) selected lines into one. A repeated line is kept once (⌥⌘M, undo with ⌘Z)"
            } else if let next {
                "Keep this line's text, cover the time of \(next) below it and remove that one (⌥⌘M, undo with ⌘Z). Drag a line by its handle to put another one next"
            } else if keepsFirst {
                "Keep this line's text and extend its end time through the next line"
            } else {
                "Combine this line with the next one in its zone. A repeated line is kept once (⌥⌘M, undo with ⌘Z). ⇧-click or ⌘-click lines to combine several"
            }
        }
    }
}

extension SubtitleCue {
    func coalescing(canCombine: Bool) -> CoalescingCue {
        CoalescingCue(
            id: uid, startMs: startMs, endMs: endMs, zone: ZoneKind(rawValue: zoneRaw) ?? .bottom,
            text: editedText, confidence: stage2Confidence, canCombine: canCombine
        )
    }

    /// Speech belongs to a time range, so the parts of one line often repeat it.
    fileprivate static func speech(_ text: KeyPath<SubtitleCue, String>, in parts: [SubtitleCue]) -> String {
        parts.map { $0[keyPath: text] }
            .reduce(into: [String]()) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
            .joined(separator: " ")
    }

    /// Keeps the subtitle of this cue as it is and covers the time of both cues. In STT Compare `next` can start earlier.
    fileprivate func extend(through next: SubtitleCue) {
        let parts = [self, next].sorted { $0.startMs < $1.startMs }
        let original = Self.speech(\.sttOriginal, in: parts), romanized = Self.speech(\.sttRomanized, in: parts)
        let english = Self.speech(\.sttEnglish, in: parts)
        let delta = min(startMs, next.startMs) - startMs
        startMs += delta
        keepSyllablesInPlace(startMovedBy: delta)
        endMs = max(endMs, next.endMs)
        sttOriginal = original
        sttRomanized = romanized
        sttEnglish = english
        isBookmarked = isBookmarked || next.isBookmarked
        userModifiedTiming = true
    }

    /// Turns this cue, the first of `parts`, into their combination.
    fileprivate func combine(_ parts: [SubtitleCue], into combination: CueCombination, byHand: Bool) {
        let sources = combination.sourceIDs.compactMap { id in parts.first { $0.uid == id } }
        func lines(_ text: KeyPath<SubtitleCue, String>) -> String {
            sources.map { $0[keyPath: text] }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        let engineA = lines(\.engineAText), engineB = lines(\.engineBText)
        let original = Self.speech(\.sttOriginal, in: parts), romanized = Self.speech(\.sttRomanized, in: parts)
        let english = Self.speech(\.sttEnglish, in: parts)
        let reasons = sources.flatMap(\.flagReasons).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }

        if sources.count == 1, let source = sources.first, source !== self {
            isItalic = source.isItalic
            isDualSpeaker = source.isDualSpeaker
            secondaryText = source.secondaryText
            noiseReason = source.noiseReason
            textColorHex = source.textColorHex
            cropFilename = source.cropFilename
            effectiveCropRectJSON = source.effectiveCropRectJSON
            wasAutoExpanded = source.wasAutoExpanded
            clippedEdgesRaw = source.clippedEdgesRaw
            isTextClipped = source.isTextClipped
            wasEscalated = source.wasEscalated
            escalatedByModel = source.escalatedByModel
            qaNote = source.qaNote
            qaFlagReason = source.qaFlagReason
            qaSuggestion = source.qaSuggestion
            qaSuggestionIsAI = source.qaSuggestionIsAI
        }
        startMs = combination.startMs
        endMs = combination.endMs
        editedText = combination.text
        engineAText = engineA
        engineBText = engineB
        sttOriginal = original
        sttRomanized = romanized
        sttEnglish = english
        flagReasonsRaw = reasons.joined(separator: "|")
        stage2Confidence = sources.map(\.stage2Confidence).min() ?? stage2Confidence
        isNoise = parts.allSatisfy(\.isNoise)
        isMissingLineProbe = parts.allSatisfy(\.isMissingLineProbe)
        isVerified = parts.allSatisfy(\.isVerified)
        isBookmarked = parts.contains(where: \.isBookmarked)
        userApprovedText = parts.allSatisfy(\.userApprovedText)
        userApprovedTiming = parts.allSatisfy(\.userApprovedTiming)
        if byHand {
            userModifiedText = true
            userModifiedTiming = true
        }
    }
}

/// **Combine Lines**: one cue instead of several consecutive ones, by hand, for near-duplicates and after a stage.
extension AppModel {
    // MARK: - Selection

    /// Handles a click on a cue. ⌘-click adds or removes it, and ⇧-click selects every line up to it.
    func clickCue(_ uid: UUID, in order: [UUID], modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        var selection = lineSelection
        // Changing the active line clears the selection, so set it afterwards.
        selectedCueUID = selection.click(uid, active: selectedCueUID, order: order, modifiers: modifiers)
        lineSelection = selection
    }

    func clickSubCompareRow(_ id: UUID, in order: [UUID], modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        var selection = lineSelection
        seekSubComparePlayer(
            toRowID: selection.click(id, active: subCompareSelectedRowID, order: order, modifiers: modifiers)
        )
        lineSelection = selection
    }

    /// What an action on the line `id` acts on: the whole selection when the line is part of it.
    func lineTargets(_ id: UUID) -> Set<UUID> {
        lineSelection.ids.contains(id) ? lineSelection.ids : [id]
    }

    /// Runs **Combine with Next** or **Combine Selected Lines** from the Cue menu.
    func combineActiveLines(undoManager: UndoManager? = nil) {
        if sidebar == .subCompare {
            guard let id = subCompareSelectedRow?.id else { return }
            combineSubCompareLines(at: id, undoManager: undoManager)
        } else if let uid = selectedCueUID {
            combineLines(at: uid, undoManager: undoManager)
        }
    }

    /// Runs **Combine Near-Duplicates** from the Cue menu.
    func combineActiveNearDuplicates(undoManager: UndoManager? = nil) {
        if sidebar == .subCompare {
            combineNearDuplicateSubCompareRows(undoManager: undoManager)
        } else if let jobUID = selectedCueUID.flatMap({ fetchCue(uid: $0) })?.jobUID {
            combineNearDuplicateCues(for: jobUID, undoManager: undoManager)
        }
    }

    /// Combines the selection that `uid` belongs to, or the cue with the next one. In STT Compare that is the row below,
    /// whatever its zone and time, because rows can be put in an order of their own there.
    func combineLines(at uid: UUID, undoManager: UndoManager? = nil) {
        let targets = lineTargets(uid)
        if targets.count > 1, sidebar == .sttCompare {
            combineSelectedCues(targets, undoManager: undoManager)
        } else if targets.count > 1 {
            combineCues(targets, undoManager: undoManager)
        } else if sidebar == .sttCompare {
            guard let next = sttCompareRow(after: uid) else { return }
            combineCueWithNext(uid: uid, nextUID: next, undoManager: undoManager)
        } else {
            combineCueWithNext(uid: uid, undoManager: undoManager)
        }
    }

    func combineSubCompareLines(at id: UUID, undoManager: UndoManager? = nil) {
        let targets = lineTargets(id)
        if targets.count > 1 {
            combineSubCompareRows(targets, undoManager: undoManager)
        } else {
            combineSubCompareRowWithNext(rowID: id, undoManager: undoManager)
        }
    }

    /// Why the selected cues cannot be combined, or nil.
    func combineIssue(in cues: [SubtitleCue]) -> CueCoalescingEngine.CombineIssue? {
        guard lineSelection.ids.count > 1 else { return nil }
        if sidebar == .sttCompare { return keepingFirstIssue(lineSelection.ids, in: cues) }
        return CueCoalescingEngine.issue(combining: lineSelection.ids, in: Self.lines(cues, selected: lineSelection.ids))
    }

    // MARK: - Cues

    /// Extends the cue through the next one in its zone, or through `nextUID`, and removes that one, with one `⌘Z` step.
    /// The text of the cue stays as it is. Refused while its times are locked, or while the next cue has any lock.
    func combineCueWithNext(uid: UUID, nextUID: UUID? = nil, undoManager: UndoManager? = nil) {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid), let job = fetchJob(uid: cue.jobUID) else { return }
        let cues = fetchCues(for: job.uid)
        guard let nextUID = nextUID ?? CueCoalescingEngine.next(after: uid, in: Self.lines(cues, selected: [uid])),
              nextUID != uid, let next = cues.first(where: { $0.uid == nextUID }) else { return }
        guard cue.cueLocks.canMutateTiming, next.cueLocks.permits(structural: true) else {
            lastBatchSkippedLockedCount = 1
            return
        }
        let previous = CueBatchState(job, cues: cues, selection: selectedCueUID)
        cue.extend(through: next)
        container.mainContext.delete(next)
        if selectedCueUID == nextUID { selectedCueUID = uid }
        reindexCues(for: job.uid)
        lineSelection = LineSelection()
        finishCueBatch(previous, name: "Combine Lines", manager: undoManager)
    }

    /// 18d: **Combine Selected** in STT Compare. The first selected row keeps its text and covers the time of every selected one.
    /// The others are removed, and rows between them that are not selected stay as they are. One `⌘Z` step. Refused while the
    /// times of the first row are locked, or while another one has any lock.
    @discardableResult
    func combineSelectedCues(_ uids: Set<UUID>, undoManager: UndoManager? = nil) -> Bool {
        lastBatchSkippedLockedCount = 0
        guard uids.count > 1, flushPendingCueEdits(), let jobUID = uids.lazy.compactMap({ self.fetchCue(uid: $0) }).first?.jobUID,
              let job = fetchJob(uid: jobUID) else { return false }
        let cues = fetchCues(for: jobUID), parts = Self.listed(uids, in: cues)
        guard parts.count == uids.count, let kept = parts.first else { return false }
        guard keepingFirstIssue(uids, in: cues) == nil else {
            lastBatchSkippedLockedCount = parts.dropFirst().count { !$0.cueLocks.permits(structural: true) }
                + (kept.cueLocks.canMutateTiming ? 0 : 1)
            return false
        }
        let previous = CueBatchState(job, cues: cues, selection: selectedCueUID)
        for part in parts.dropFirst() {
            kept.extend(through: part)
            container.mainContext.delete(part)
        }
        selectedCueUID = kept.uid
        reindexCues(for: job.uid)
        lineSelection = LineSelection()
        return finishCueBatch(previous, name: "Combine Selected Lines", manager: undoManager)
    }

    /// Why **Combine Selected** cannot run, or nil. `cues` holds the whole episode.
    private func keepingFirstIssue(_ uids: Set<UUID>, in cues: [SubtitleCue]) -> CueCoalescingEngine.CombineIssue? {
        let parts = Self.listed(uids, in: cues)
        guard let kept = parts.first, parts.count == uids.count, parts.allSatisfy({ $0.jobUID == kept.jobUID }) else { return .apart }
        return kept.cueLocks.canMutateTiming && parts.dropFirst().allSatisfy { $0.cueLocks.permits(structural: true) } ? nil : .locked
    }

    /// The selected cues in the order of STT Compare's rows.
    private static func listed(_ uids: Set<UUID>, in cues: [SubtitleCue]) -> [SubtitleCue] {
        let byID = Dictionary(cues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        return CueListOrderEngine.ordered(cues.map(\.listItem)).filter(uids.contains).compactMap { byID[$0] }
    }

    /// Combines consecutive cues into the first one, with one `⌘Z` step. Locked cues are never changed.
    @discardableResult
    func combineCues(_ uids: Set<UUID>, undoManager: UndoManager? = nil) -> Bool {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits(), let jobUID = uids.lazy.compactMap({ self.fetchCue(uid: $0) }).first?.jobUID,
              let job = fetchJob(uid: jobUID) else { return false }
        let cues = fetchCues(for: jobUID)
        let lines = Self.lines(cues, selected: uids)
        lastBatchSkippedLockedCount = lines.count { uids.contains($0.id) && !$0.canCombine }
        guard CueCoalescingEngine.issue(combining: uids, in: lines) == nil,
              let combination = CueCoalescingEngine.combine(lines.filter { uids.contains($0.id) }) else { return false }
        let previous = CueBatchState(job, cues: cues, selection: selectedCueUID)
        apply([combination], to: cues, of: job, byHand: true)
        return finishCueBatch(previous, name: "Combine Lines", manager: undoManager)
    }

    /// Combines every group of near-duplicate cues in one `⌘Z` step and returns how many groups there were.
    @discardableResult
    func combineNearDuplicateCues(for jobUID: UUID, undoManager: UndoManager? = nil) -> Int {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return 0 }
        let cues = fetchCues(for: jobUID)
        let found = CueCoalescingEngine.suggestions(in: Self.nearDuplicateLines(cues))
        guard !found.isEmpty else { return 0 }
        let previous = CueBatchState(job, cues: cues, selection: selectedCueUID)
        apply(found, to: cues, of: job, byHand: true)
        return finishCueBatch(previous, name: "Combine Near-Duplicates", manager: undoManager) ? found.count : 0
    }

    /// Combines cues that repeat one line after Stage 2 has read them, and returns how many cues that removed.
    /// Leaves out cues that somebody worked on, and probes, whose times come from the audio.
    func combineRepeatedCues(for job: ExtractionJob) -> Int {
        let cues = fetchCues(for: job.uid)
        let lines = cues.filter { !$0.isNoise && !$0.isSign }
            .map { $0.coalescing(canCombine: $0.isUntouched && !$0.isMissingLineProbe) }
        let found = CueCoalescingEngine.automaticCombinations(in: lines)
        apply(found, to: cues, of: job, byHand: false)
        return found.reduce(0) { $0 + $1.ids.count - 1 }
    }

    private func apply(_ found: [CueCombination], to cues: [SubtitleCue], of job: ExtractionJob, byHand: Bool) {
        guard !found.isEmpty else { return }
        let byID = Dictionary(cues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        for combination in found {
            let parts = combination.ids.compactMap { byID[$0] }
            guard parts.count == combination.ids.count, let kept = parts.first else { continue }
            kept.combine(parts, into: combination, byHand: byHand)
            parts.dropFirst().forEach(container.mainContext.delete)
            if let selected = selectedCueUID, combination.ids.dropFirst().contains(selected) { selectedCueUID = kept.uid }
        }
        reindexCues(for: job.uid)
        lineSelection = LineSelection()
    }

    /// The cues that `selected` belongs with: signs or dialogue, without noise in between.
    private static func lines(_ cues: [SubtitleCue], selected: Set<UUID>) -> [CoalescingCue] {
        let isSign = cues.first { selected.contains($0.uid) }?.isSign == true
        return cues.filter { selected.contains($0.uid) || ($0.isSign == isSign && !$0.isNoise) }
            .map { $0.coalescing(canCombine: $0.cueLocks.permits(structural: true)) }
    }

    /// Dialogue that may be offered as near-duplicates. An approved text is right as it is.
    static func nearDuplicateLines(_ cues: [SubtitleCue]) -> [CoalescingCue] {
        cues.filter { !$0.isNoise && !$0.isSign }
            .map { $0.coalescing(canCombine: $0.cueLocks.permits(structural: true) && !$0.userApprovedText) }
    }

    func nearDuplicateSubCompareLines() -> [CoalescingCue] {
        subCompareRows.filter { !$0.masterText.isEmpty && reviewSourceInfo(for: $0).sign == nil }
            .map { $0.coalescing(canCombine: $0.cueLocks.permits(structural: true) && !$0.userApprovedText) }
    }
}

extension SubCompareRow {
    func coalescing(canCombine: Bool) -> CoalescingCue {
        CoalescingCue(
            id: id, startMs: masterStartMs, endMs: masterEndMs, zone: masterIsTopZone ? .top : .bottom,
            text: masterText, confidence: referenceConfidence ?? 1, canCombine: canCombine
        )
    }
}

/// Looks for near-duplicates off the main actor.
enum NearDuplicateFinder {
    @concurrent
    nonisolated static func find(in lines: [CoalescingCue]) async -> [CueCombination] {
        CueCoalescingEngine.suggestions(in: lines)
    }
}

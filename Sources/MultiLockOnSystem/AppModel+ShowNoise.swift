import Foundation
import MultiLockOnSystemKit
import SwiftData

/// 19e-2: what **Noise** just did, shown for a moment over the page.
struct NoiseNotice: Identifiable, Equatable {
    enum Reach: Equatable {
        /// The linked Show Preset has the text, so new episodes ignore it.
        case show
        /// The episode has no Show Preset of its own.
        case episode
        /// OCR read only symbols, which would match every other line of symbols.
        case unreadable
    }

    let id = UUID()
    let cueID: UUID
    let text: String
    let reach: Reach
    /// `noiseReason` from before.
    let previousReason: String
    let presetUID: UUID?
    /// The rule that this click made. Nil when the show had it already.
    let ruleID: UUID?

    var title: String {
        let line = text.isEmpty ? "the cue" : "“\(text.count > 40 ? text.prefix(39) + "…" : text)”"
        return switch reach {
        case .show: "Marked \(line) as show noise — auto-ignored in future episodes"
        case .episode: "Marked \(line) as noise in this episode — link a Show Preset to auto-ignore it"
        case .unreadable: "Marked \(line) as noise in this episode — no readable text to auto-ignore"
        }
    }
}

extension SubtitleCue {
    /// `noiseReason` of a cue that a rule of the Show Preset hid.
    static let showNoiseReason = "show_noise"
    /// `noiseReason` of a cue that a person brought back. The rules of the show leave it alone.
    static let keptNoiseReason = "kept_by_user"

    var isShowNoise: Bool { isNoise && noiseReason == Self.showNoiseReason }

    /// What OCR read, also after somebody edited the line. A second speaker counts, so a logo beside dialogue is no match.
    var noiseText: String {
        let read = [engineBText, engineAText, editedText].first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        return [read, secondaryText].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Where the text is in the picture. **Top** can be changed by hand, and the crop cannot.
    var noiseZone: ZoneKind {
        effectiveCropRect.map { $0.y + $0.height / 2 < 0.5 ? .top : .bottom } ?? ZoneKind(rawValue: zoneRaw) ?? .bottom
    }
}

extension AppModel {
    /// The tooltip of **Noise** for the cues of an episode.
    func noiseHelp(for cue: SubtitleCue) -> String {
        if !cue.cueLocks.permits(structural: true) { return "Unlock this cue to mark it as noise" }
        if cue.isNoise { return "Bring this cue back into the review and the export (⇧⌘N)" }
        return fetchJob(uid: cue.jobUID).flatMap(seriesPreset) != nil
            ? "Delete and auto-ignore matching OCR text in future episodes of this show (⇧⌘N)"
            : "Delete as noise in this episode — link a Show Preset to auto-ignore across future episodes (⇧⌘N)"
    }

    /// **Noise**: takes a cue out of the review and goes on to the next one. In an episode with a linked Show Preset, new episodes
    /// ignore the text too. On a cue that is noise already, it brings the cue back and leaves the rule of the show.
    /// One `⌘Z` step. A locked cue stays as it is.
    @discardableResult
    func toggleNoise(uid: UUID, undoManager: UndoManager? = nil) -> Bool {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid) else { return false }
        guard cue.cueLocks.permits(structural: true) else { lastBatchSkippedLockedCount = 1; return false }
        noiseNotice = nil
        let rows = reviewRows(around: cue), isActive = selectedCueUID == uid || selectedCueUID == nil
        let previousReason = cue.noiseReason
        if cue.isNoise {
            return changeCue(uid, name: "Restore from Noise", undoManager: undoManager) {
                $0.isNoise = false
                // No text in the picture still asks for a look at the line.
                if previousReason != SubtitleCue.noTextReason { $0.noiseReason = SubtitleCue.keptNoiseReason }
            } selecting: { isActive ? $0.nextReviewRow(after: $1, in: rows) : $0.selectedCueUID }
        }

        let preset = fetchJob(uid: cue.jobUID).flatMap(seriesPreset), text = cue.noiseText
        let rule = ShowNoiseRule(text: text, zone: cue.noiseZone)
        var ruleID: UUID?, isMarked = false
        inOneUndoStep(undoManager) {
            isMarked = changeCue(uid, name: "Mark as Noise", undoManager: undoManager) {
                $0.isNoise = true
                if previousReason == SubtitleCue.keptNoiseReason { $0.noiseReason = "" }
            } selecting: { isActive ? $0.nextReviewRow(after: $1, in: rows) : $0.selectedCueUID }
            guard isMarked, let preset else { return }
            var rules = preset.showNoise
            guard rules.add(rule) else { return }
            updatePresetShowNoise(rules, for: preset.uid, actionName: "Mark as Noise", undoManager: undoManager)
            ruleID = rule.id
        }
        guard isMarked else { return false }
        noiseNotice = NoiseNotice(
            cueID: uid, text: rule.text, reach: preset == nil ? .episode : rule.key.isEmpty ? .unreadable : .show,
            previousReason: previousReason, presetUID: preset?.uid, ruleID: ruleID
        )
        return true
    }

    /// **Undo** in the notice. It takes back only this click, so it also works after other edits. `⌘Z` then marks the cue again.
    func undoNoise(_ notice: NoiseNotice, undoManager: UndoManager?) {
        noiseNotice = nil
        guard flushPendingCueEdits() else { return }
        let isMarked = fetchCue(uid: notice.cueID).map { $0.isNoise && $0.cueLocks.permits(structural: true) } ?? false
        let preset = notice.presetUID.flatMap { uid in fetchPresets().first { $0.uid == uid } }
        var rules = preset?.showNoise ?? .empty
        if let ruleID = notice.ruleID { rules.remove(ruleID) }
        let hasRule = preset.map { $0.showNoise != rules } ?? false
        guard isMarked || hasRule else { return }
        inOneUndoStep(undoManager) {
            if isMarked {
                changeCue(notice.cueID, name: "Restore from Noise", undoManager: undoManager) {
                    $0.isNoise = false
                    $0.noiseReason = notice.previousReason
                } selecting: { $1.uid }
            }
            if hasRule, let preset {
                updatePresetShowNoise(rules, for: preset.uid, actionName: "Restore from Noise", undoManager: undoManager)
            }
        }
    }

    // MARK: - New Episodes

    /// Hides the cues that the linked show knows as noise. Returns how many it hid. Lines that somebody worked on, signs, songs and
    /// restored cues stay.
    @discardableResult
    func suppressShowNoise(in job: ExtractionJob) -> Int {
        let rules = seriesPreset(for: job)?.showNoise ?? .empty, cues = fetchCues(for: job.uid)
        var hidden = 0
        if !rules.isEmpty {
            for cue in cues where !cue.isNoise && cue.isUntouched && !cue.isSignMarked && cue.song.section == .none
                && cue.noiseReason != SubtitleCue.keptNoiseReason && rules.match(cue.noiseText, zone: cue.noiseZone) != nil {
                cue.isNoise = true
                cue.noiseReason = SubtitleCue.showNoiseReason
                hidden += 1
            }
        }
        let ignored = cues.count(where: \.isShowNoise)
        ignoredNoiseCounts[job.uid] = ignored > 0 ? ignored : nil
        return hidden
    }

    /// The note about ignored lines counts only those that are still hidden.
    func recountIgnoredNoise(in jobUID: UUID) {
        guard ignoredNoiseCounts[jobUID] != nil else { return }
        let ignored = fetchCues(for: jobUID).count(where: \.isShowNoise)
        ignoredNoiseCounts[jobUID] = ignored > 0 ? ignored : nil
    }

    // MARK: - Show Preset

    /// Saves the noise of a show as one undoable step. Never invalidates extraction caches.
    func updatePresetShowNoise(
        _ newRules: ShowNoiseRules, for presetUID: UUID, actionName: String, undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.showNoise
        guard previous != newRules else { return }
        preset.showNoise = newRules
        try? container.mainContext.save()
        seasonMemoryRevision &+= 1

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.updatePresetShowNoise(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }
}

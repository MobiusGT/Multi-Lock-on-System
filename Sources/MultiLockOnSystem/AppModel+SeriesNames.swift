import Foundation
import MultiLockOnSystemKit
import SwiftData

/// 18e: a garbled name that Stage 3 corrected.
struct NameFix {
    let cueID: UUID
    let isSecondary: Bool
    let old: String
    let new: String
}

/// 18e: what to do about a name that the subtitles and the cast spell differently.
enum NameSpellingDecision {
    case subtitles, listed, both
}

extension AppModel {
    /// The names of an episode's Show Preset with every spelling that somebody decided on.
    func nameResolver(for preset: ShowPreset) -> GlossaryRomanizationResolver {
        GlossaryRomanizationResolver(
            glossary: preset.glossaryEntries, characters: preset.characterSheet.characters, choices: preset.series.nameChoices
        )
    }

    // MARK: - Garbled Names

    /// Makes the corrections of Stage 3 one `⌘Z` step. Only a line that still has the corrected text changes back.
    func registerNameFixes(_ fixes: [NameFix], undoManager: UndoManager?) {
        guard !fixes.isEmpty else { return }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.flushPendingCueEdits() else { return }
            var back: [NameFix] = [], jobs: Set<UUID> = []
            for fix in fixes {
                guard let cue = model.fetchCue(uid: fix.cueID), cue.cueLocks.canMutateText else { continue }
                let path = fix.isSecondary ? \SubtitleCue.secondaryText : \SubtitleCue.editedText
                guard cue[keyPath: path] == fix.new else { continue }
                cue[keyPath: path] = fix.old
                back.append(NameFix(cueID: fix.cueID, isSecondary: fix.isSecondary, old: fix.new, new: fix.old))
                jobs.insert(cue.jobUID)
            }
            guard !back.isEmpty else { return }
            try? model.container.mainContext.save()
            model.invalidateExportContext()
            model.syncMenuState()
            model.registerNameFixes(back, undoManager: undoManager)
        }
        undoManager?.setActionName("Fix Names")
    }

    // MARK: - Two Spellings

    /// Names that an episode writes in another valid way than its Glossary and Character Sheet, the most frequent one first.
    func nameConflicts(in jobUID: UUID) -> [NameSpellingConflict] {
        guard let preset = fetchJob(uid: jobUID).flatMap({ seriesPreset(for: $0) }) else { return [] }
        let resolver = nameResolver(for: preset)
        guard !resolver.isEmpty else { return [] }
        // Karaoke is romaji on purpose, and a lyric is no name.
        let lines = fetchCues(for: jobUID).filter { !$0.isNoise && !$0.song.isKaraoke }.flatMap { [$0.editedText, $0.secondaryText] }
            .filter { !$0.isEmpty }
        return resolver.conflicts(in: lines, isKnownWord: dictionaryCheck(for: lines))
    }

    /// Settles a name for the whole series in one `⌘Z` step: the Glossary, the Character Sheet and every line that is not
    /// locked get the chosen spelling, and later episodes follow it. Returns how many lines changed.
    @discardableResult
    func settleName(
        _ conflict: NameSpellingConflict, as decision: NameSpellingDecision, for presetUID: UUID, undoManager: UndoManager?
    ) -> Int {
        guard flushPendingCueEdits(), let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return 0 }
        let (spelling, other) = decision == .subtitles
            ? (conflict.inSubtitles, conflict.listed) : (conflict.listed, conflict.inSubtitles)
        let name = decision == .both ? "Keep Both Spellings" : "Use “\(spelling)”"
        var series = preset.series
        series.settle(spelling, replacing: other, keepsBoth: decision == .both)

        var changed = 0
        inOneUndoStep(undoManager) {
            updatePresetSeries(series, for: presetUID, actionName: name, undoManager: undoManager)
            if decision == .subtitles {
                let renamed = Self.renaming(other, to: spelling, glossary: preset.glossaryEntries, sheet: preset.characterSheet)
                replaceGlossaryEntries(renamed.glossary, for: presetUID, actionName: name, undoManager: undoManager)
                updatePresetCharacterSheet(renamed.sheet, for: presetUID, actionName: name, undoManager: undoManager)
            }
            if decision != .both {
                let rewrites = seriesJobs(of: preset).flatMap { job in
                    fetchCues(for: job.uid).filter { !$0.isNoise && !$0.song.isKaraoke }.compactMap { cue in
                        rewrite(cue, other, to: spelling)
                    }
                }
                changed = applyCueRewrites(rewrites, actionName: name, undoManager: undoManager)
            }
            undoManager?.setActionName(name)
        }
        // 20n-QA7: no line is flagged any longer for a spelling that is settled.
        let doubt = "“\(conflict.inSubtitles)”"
        for job in seriesJobs(of: preset) where fetchCues(for: job.uid).contains(where: { $0.flagReasonsRaw.localizedCaseInsensitiveContains(doubt) }) {
            checkOCRText(for: job.uid, onlyFlagged: true)
            updateFlaggedCount(for: job.uid)
        }
        try? container.mainContext.save()
        return changed
    }

    private func rewrite(_ cue: SubtitleCue, _ old: String, to new: String) -> CueRewrite? {
        func renamed(_ text: String) -> String? {
            // `YOHKO` in a shout stays one.
            [(old, new), (old.uppercased(), new.uppercased())].reduce(nil as String?) { found, pair in
                GlossarySpellcheckSupport.replacingAll(pair.0, in: found ?? text, with: pair.1) ?? found
            }
        }
        let text = renamed(cue.editedText), secondary = renamed(cue.secondaryText)
        guard text != nil || secondary != nil else { return nil }
        return CueRewrite(
            source: .job(cue.jobUID), cueID: cue.uid, expectedText: cue.editedText, newText: text ?? cue.editedText,
            expectedSecondary: cue.secondaryText, newSecondary: secondary ?? cue.secondaryText
        )
    }

    /// `Youko Sample` becomes `Yohko Sample` wherever the lists have it.
    private static func renaming(
        _ old: String, to new: String, glossary: [ShowGlossaryEntry], sheet: ShowCharacterSheet
    ) -> (glossary: [ShowGlossaryEntry], sheet: ShowCharacterSheet) {
        func renamed(_ text: String) -> String { GlossarySpellcheckSupport.replacingAll(old, in: text, with: new) ?? text }
        var glossary = glossary, sheet = sheet
        for index in glossary.indices {
            glossary[index].term = renamed(glossary[index].term)
            glossary[index].readingOrAlias = renamed(glossary[index].readingOrAlias)
        }
        for index in sheet.characters.indices {
            sheet.characters[index].canonicalName = renamed(sheet.characters[index].canonicalName)
            sheet.characters[index].aliases = sheet.characters[index].aliases.map(renamed)
        }
        return (glossary, sheet)
    }
}

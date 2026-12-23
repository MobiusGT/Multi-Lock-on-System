import Foundation
import MultiLockOnSystemKit
import SwiftData

/// 18d: what the menu of an underlined word or mark does in STT Compare. Every action is one `⌘Z` step and leaves locked text
/// as it is.
extension AppModel {
    /// The names and terms that count as correct in an episode, from the Show Preset it uses.
    func spellingVocabulary(for jobUID: UUID) -> SpellingVocabulary {
        guard let preset = fetchJob(uid: jobUID).flatMap({ resolvedPreset(for: $0) }) else { return SpellingVocabulary() }
        return SpellingVocabulary(glossary: preset.glossaryEntries, characters: preset.characterSheet.characters)
    }

    /// Stores a corrected line. What was typed before it stays an undo step of its own. With `eng`, the text is that of the
    /// `eng` track, so the honorifics it hides are kept.
    @discardableResult
    func correctLine(_ text: String, uid: UUID, eng line: HonorificLine? = nil, name: String, undoManager: UndoManager? = nil) -> Bool {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid) else { return false }
        let rewrite = CueRewrite(
            source: .job(cue.jobUID), cueID: uid, expectedText: cue.editedText,
            newText: line.map { $0.engine.sourceText(forEditedPlain: text, of: $0.source) } ?? text
        )
        return applyCueRewrites([rewrite], actionName: name, undoManager: undoManager) > 0
    }

    /// Where a misspelled word is in the lines of an episode that **Replace All** may change.
    func misspellingCount(of word: String, in jobUID: UUID) -> MisspellingCount {
        fetchCues(for: jobUID).reduce(into: MisspellingCount()) { count, cue in
            if cue.cueLocks.canMutateText, !cue.isNoise { count.add(GlossarySpellcheckSupport.count(of: word, in: cue.editedText)) }
        }
    }

    /// Replaces a misspelled word in every line of an episode and returns how many lines that changed. Lines with locked text
    /// are counted in `lastBatchSkippedLockedCount`.
    @discardableResult
    func replaceMisspelling(_ word: String, with correction: String, in jobUID: UUID, undoManager: UndoManager? = nil) -> Int {
        guard flushPendingCueEdits() else { return 0 }
        let rewrites = fetchCues(for: jobUID).filter { !$0.isNoise }.compactMap { cue in
            GlossarySpellcheckSupport.replacingAll(word, in: cue.editedText, with: correction).map {
                CueRewrite(source: .job(jobUID), cueID: cue.uid, expectedText: cue.editedText, newText: $0)
            }
        }
        return applyCueRewrites(rewrites, actionName: "Replace All “\(word)”", undoManager: undoManager)
    }

    /// Adds a word to the glossary of the episode's Show Preset, so it is a correct word in every line at once. Without any
    /// Show Preset there is no glossary yet, so this opens the page where one is made.
    @discardableResult
    func addSpellingToGlossary(_ word: String, for jobUID: UUID, undoManager: UndoManager? = nil) -> Bool {
        guard let job = fetchJob(uid: jobUID), resolvedPreset(for: job) != nil else {
            sidebar = .presetsGlossary
            return false
        }
        addTermToActiveJobGlossary(word, for: jobUID, undoManager: undoManager)
        return true
    }
}

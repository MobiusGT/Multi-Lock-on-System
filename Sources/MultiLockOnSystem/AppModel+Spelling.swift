import Foundation
import MultiLockOnSystemKit
import SwiftData

/// 20n-QA7: the names of the episode in Flagged Review.
struct NameSuggesterCache {
    struct Key: Equatable {
        let jobUID: UUID
        let language: String
        /// The Glossary, the Character Sheet and the settled names as they are stored, which is much faster to compare.
        let lists: [String?]
    }

    let key: Key
    let suggester: GlossaryNameSuggester
}

/// 18d: what the menu of an underlined word or mark does in STT Compare. Every action is one `⌘Z` step and leaves locked text
/// as it is.
extension AppModel {
    /// The names and terms that count as correct in an episode, from the Show Preset it uses.
    func spellingVocabulary(for jobUID: UUID) -> SpellingVocabulary {
        guard let preset = fetchJob(uid: jobUID).flatMap({ resolvedPreset(for: $0) }) else { return SpellingVocabulary() }
        return SpellingVocabulary(glossary: preset.glossaryEntries, characters: preset.characterSheet.characters)
    }

    /// 20n-QA7: the same names with every spelling that somebody decided on, for the suggestions.
    func spellingNames(for jobUID: UUID) -> GlossaryRomanizationResolver {
        fetchJob(uid: jobUID).flatMap { resolvedPreset(for: $0) }.map(nameResolver)
            ?? GlossaryRomanizationResolver(vocabulary: SpellingVocabulary())
    }

    /// 20n-QA7: the words of a line that come close to a name, each one once, for **Replace with “…”** in Flagged Review. It asks
    /// on every redraw, so the names and what was found for each word are kept until the lines or the names change.
    func misreadNames(in cue: SubtitleCue) -> [MisreadName] {
        guard !cue.isNoise, !cue.song.isKaraoke, !cue.userApprovedText, let job = fetchJob(uid: cue.jobUID),
              let preset = resolvedPreset(for: job) else { return [] }
        let key = NameSuggesterCache.Key(
            jobUID: job.uid, language: writtenLanguage(ofEpisode: job.uid),
            lists: [preset.glossaryEntriesJSON, preset.glossaryTermsRaw, preset.characterSheetJSON, preset.seriesJSON]
        )
        if nameSuggesterCache?.key != key {
            nameSuggesterCache = NameSuggesterCache(
                key: key, suggester: GlossaryNameSuggester(resolver: nameResolver(for: preset), isKnownWord: dictionaryCheck(language: key.language))
            )
        }
        var seen: Set<String> = []
        return [cue.editedText, cue.isDualSpeaker ? cue.secondaryText : ""].flatMap { nameSuggesterCache?.suggester.misreadNames(in: $0) ?? [] }
            .filter { seen.insert($0.id).inserted }
    }

    /// 18f: what **Unknown Term** accepts in Flagged Review: the names of the Show Preset, and the words of the language that
    /// the lines are written in.
    func knownWordCheck(for jobUID: UUID, lines: [String]) -> (String) -> Bool {
        knownWordCheck(for: jobUID, language: writtenLanguage(of: lines))
    }

    private func knownWordCheck(for jobUID: UUID, language: String) -> (String) -> Bool {
        let names = spellingVocabulary(for: jobUID), isWord = dictionaryCheck(language: language)
        return { names.contains($0) || isWord($0) }
    }

    /// The unknown words of a line, which Flagged Review offers to add to the glossary. It asks on every redraw, so the
    /// language of the episode is found once for each change of its lines.
    func unknownTermsForCue(_ cue: SubtitleCue) -> [String] {
        let jobUID = cue.jobUID
        guard !cue.song.isKaraoke, fetchJob(uid: jobUID) != nil else { return [] }
        return SubtitleCleanupEngine.detectUnknownTerms(
            in: cue.editedText, glossary: [], isKnownWord: knownWordCheck(for: jobUID, language: writtenLanguage(ofEpisode: jobUID))
        )
    }

    private func writtenLanguage(ofEpisode jobUID: UUID) -> String {
        if writtenLanguageCache?.jobUID != jobUID || writtenLanguageCache?.revision != exportRevision {
            let lines = fetchCues(for: jobUID).filter { !$0.isNoise && !$0.song.isKaraoke }.map(\.editedText)
            writtenLanguageCache = (jobUID, exportRevision, writtenLanguage(of: lines))
        }
        return writtenLanguageCache?.language ?? SpellcheckLanguageResolver.defaultLanguage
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
            if cue.cueLocks.canMutateText { count.add(Self.occurrences(of: word, in: cue)) }
        }
    }

    /// Lyrics are never checked for spelling, so nothing is replaced in them either.
    private static func occurrences(of word: String, in cue: SubtitleCue) -> Int {
        guard !cue.isNoise, !cue.song.isKaraoke else { return 0 }
        return GlossarySpellcheckSupport.count(of: word, in: cue.editedText)
            + (cue.isDualSpeaker ? GlossarySpellcheckSupport.count(of: word, in: cue.secondaryText) : 0)
    }

    /// Replaces a misspelled word in every line of an episode, or in one of them, as one `⌘Z` step. Only this spelling of it
    /// changes. Lines with locked text stay and are counted.
    @discardableResult
    func replaceMisspelling(
        _ word: String, with correction: String, in jobUID: UUID, onlyIn cueUID: UUID? = nil, undoManager: UndoManager? = nil
    ) -> LineTagResult {
        guard flushPendingCueEdits() else { return LineTagResult() }
        let cues = fetchCues(for: jobUID).filter { (cueUID == nil || $0.uid == cueUID) && Self.occurrences(of: word, in: $0) > 0 }
        let isKnownWord = knownWordCheck(for: jobUID, language: writtenLanguage(ofEpisode: jobUID))
        let name = cueUID == nil ? "Replace All “\(word)”" : "Replace “\(word)”"
        return changeCues(Set(cues.map(\.uid)), name: name, undoManager: undoManager) { cue in
            func replaced(_ text: String) -> String { GlossarySpellcheckSupport.replacingAll(word, in: text, with: correction) ?? text }
            cue.editedText = replaced(cue.editedText)
            if cue.isDualSpeaker { cue.secondaryText = replaced(cue.secondaryText) }
            cue.userModifiedText = true
            // Stage 3 raised it for the word that is gone now.
            let unknown = CueFlagReason.unknownTerm.rawValue, reasons = cue.flagReasonsRaw.split(separator: "|").map(String.init)
            if reasons.contains(unknown), SubtitleCleanupEngine.detectUnknownTerms(in: cue.editedText, glossary: [], isKnownWord: isKnownWord).isEmpty {
                cue.flagReasonsRaw = reasons.filter { $0 != unknown }.joined(separator: "|")
            }
        }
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

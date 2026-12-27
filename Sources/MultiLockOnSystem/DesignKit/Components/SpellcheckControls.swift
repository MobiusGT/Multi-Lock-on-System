import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18d Spelling and punctuation in STT Compare

/// The dictionary of macOS. Tests bring their own.
struct SpellingDictionary {
    /// The words of a list that are not in the dictionary of a language.
    let unknown: @MainActor (_ words: [String], _ language: String) -> [String]
    let guesses: @MainActor (_ word: String, _ language: String) -> [String]
    let languages: @MainActor () -> [String]

    static let system = Self(
        unknown: { words, language in
            words.filter {
                NSSpellChecker.shared.checkSpelling(
                    of: $0, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
                ).length > 0
            }
        },
        guesses: { word, language in
            NSSpellChecker.shared.guesses(
                forWordRange: NSRange(location: 0, length: word.utf16.count), in: word, language: language, inSpellDocumentWithTag: 0
            ) ?? []
        },
        languages: { NSSpellChecker.shared.availableLanguages }
    )
}

/// What is misspelled in the lines of STT Compare.
///
/// Each word is looked up once, a few at a time between two frames, so a long episode never holds up scrolling. 18h: the
/// underlines of every line are found in the background too and kept, so a row that scrolls into sight only reads them.
@Observable
final class SpellcheckIndex {
    private nonisolated struct Episode: Equatable {
        var language: String
        /// The names of the Show Preset, with every spelling that somebody decided on.
        var names: GlossaryRomanizationResolver
        var vocabulary: SpellingVocabulary { names.vocabulary }
    }

    /// Everything that decides what is underlined in a line.
    private nonisolated struct Line: Equatable {
        let text: String
        let dismissed: String
        let isSign: Bool
        let isKaraoke: Bool
        let version: Int
    }

    private nonisolated struct Unmarked {
        let uid: UUID
        let line: Line
        let dismissedRuleIDs: Set<String>
    }

    /// Goes up with every new misspelled word and every change of a glossary, so the rows look again.
    private var version = 0
    @ObservationIgnored private var episodes: [UUID: Episode] = [:]
    /// By language, as a word can be right in one and wrong in another.
    @ObservationIgnored private var misspelled: [String: Set<String>] = [:]
    @ObservationIgnored private var checked: [String: Set<String>] = [:]
    @ObservationIgnored private var known: [UUID: (line: Line, squiggles: [SubtitleSquiggle])] = [:]
    @ObservationIgnored private let dictionary: SpellingDictionary
    /// How many lines were looked at while a row was drawn. Scrolling adds none once `refresh` is done.
    @ObservationIgnored private(set) var drawnLineCount = 0

    init(dictionary: SpellingDictionary = .system) { self.dictionary = dictionary }

    /// Reads the Show Presets of the episodes again. A term that is new in a glossary is no mistake from now on.
    func readPresets(of jobs: Set<UUID>, model: AppModel) {
        let next = Dictionary(uniqueKeysWithValues: jobs.map { uid in
            (uid, Episode(
                language: episodes[uid]?.language ?? SpellcheckLanguageResolver.defaultLanguage,
                names: model.spellingNames(for: uid)
            ))
        })
        guard next != episodes else { return }
        episodes = next
        version += 1
    }

    /// Looks up the words that are new since the last time. A cancelled run keeps what it found.
    func refresh(_ cues: [SubtitleCue], model: AppModel) async {
        let shown = Dictionary(grouping: cues.lazy.filter { !$0.isNoise }, by: \.jobUID), lines = shown.mapValues { $0.map(\.editedText) }
        if Set(lines.keys) != Set(episodes.keys) { readPresets(of: Set(lines.keys), model: model) }
        // Karaoke is often Romaji, which says nothing about the language of the dialogue. Its words are looked up all the same, so
        // the underlines are back at once when someone removes the tag.
        let dialogue = shown.compactMapValues { cues in
            let texts = cues.filter { !$0.isKaraoke }.map(\.editedText)
            return texts.isEmpty ? nil : texts
        }
        for (uid, language) in await Self.languages(of: dialogue, among: dictionary.languages()) {
            guard let episode = episodes[uid], episode.language != language else { continue }
            episodes[uid]?.language = language
            version += 1
        }
        for (language, texts) in Dictionary(grouping: lines, by: { episodes[$0.key]?.language ?? "" }) where !language.isEmpty {
            let words = await Self.words(in: texts.flatMap(\.value), except: checked[language] ?? [])
            var found: [String] = []
            for start in stride(from: 0, to: words.count, by: 40) {
                if Task.isCancelled { break }
                let some = Array(words[start..<min(start + 40, words.count)])
                found += dictionary.unknown(some, language)
                checked[language, default: []].formUnion(some)
                await Task.yield()
            }
            guard !found.isEmpty else { continue }
            misspelled[language, default: []].formUnion(found)
            version += 1
        }
        await mark(shown)
    }

    /// Finds the underlines of every line that has none yet, away from the main thread.
    private func mark(_ shown: [UUID: [SubtitleCue]]) async {
        let stamp = version
        for (uid, cues) in shown {
            guard let episode = episodes[uid] else { continue }
            let lines = cues.compactMap { cue -> Unmarked? in
                let line = line(of: cue)
                return known[cue.uid]?.line == line ? nil : Unmarked(uid: cue.uid, line: line, dismissedRuleIDs: cue.dismissedHygieneRuleIDs)
            }
            guard !lines.isEmpty else { continue }
            let found = await Self.squiggles(in: lines, misspelled: misspelled[episode.language] ?? [], vocabulary: episode.vocabulary)
            guard !Task.isCancelled, stamp == version else { return }
            for (line, squiggles) in zip(lines, found) { known[line.uid] = (line.line, squiggles) }
        }
    }

    @concurrent
    nonisolated private static func squiggles(
        in lines: [Unmarked], misspelled: Set<String>, vocabulary: SpellingVocabulary
    ) async -> [[SubtitleSquiggle]] {
        lines.map { squiggles(in: $0.line, dismissedRuleIDs: $0.dismissedRuleIDs, misspelled: misspelled, vocabulary: vocabulary) }
    }

    nonisolated private static func squiggles(
        in line: Line, dismissedRuleIDs: Set<String>, misspelled: Set<String>, vocabulary: SpellingVocabulary
    ) -> [SubtitleSquiggle] {
        GlossarySpellcheckSupport.squiggles(
            in: line.text, misspelled: misspelled, vocabulary: vocabulary, dismissedRuleIDs: dismissedRuleIDs, isSign: line.isSign,
            isKaraoke: line.isKaraoke
        )
    }

    private func line(of cue: SubtitleCue, text: String? = nil) -> Line {
        Line(
            text: text ?? cue.editedText, dismissed: cue.dismissedHygieneRaw, isSign: cue.isSign, isKaraoke: cue.isKaraoke, version: version
        )
    }

    @concurrent
    nonisolated private static func languages(of lines: [UUID: [String]], among available: [String]) async -> [UUID: String] {
        lines.mapValues { GlossarySpellcheckSupport.language(of: $0, among: available) }
    }

    @concurrent
    nonisolated private static func words(in texts: [String], except checked: Set<String>) async -> [String] {
        Set(texts.flatMap { GlossarySpellcheckSupport.words(in: $0).map(\.text) }).subtracting(checked).sorted()
    }

    /// What to underline in a line. `text` is what the box shows, which is not always the stored text.
    func squiggles(in text: String? = nil, of cue: SubtitleCue) -> [SubtitleSquiggle] {
        guard !cue.isNoise, let episode = episodes[cue.jobUID] else {
            // Registers the row, so it looks again once its episode is known.
            _ = version
            return []
        }
        let line = line(of: cue, text: text)
        if let known = known[cue.uid], known.line == line { return known.squiggles }
        let squiggles = Self.squiggles(
            in: line, dismissedRuleIDs: cue.dismissedHygieneRuleIDs, misspelled: misspelled[episode.language] ?? [],
            vocabulary: episode.vocabulary
        )
        known[cue.uid] = (line, squiggles)
        drawnLineCount += 1
        return squiggles
    }

    /// Names of the show first, then what macOS suggests.
    func suggestions(for word: String, in jobUID: UUID) -> [SpellingSuggestion] {
        guard let episode = episodes[jobUID] else { return [] }
        // The word is underlined, so no dictionary knows it.
        let names = episode.names.suggestions(for: word) { _ in false }, taken = Set(names.map(\.text))
        return names + dictionary.guesses(word, episode.language).filter { !taken.contains($0) }.prefix(5)
            .map { SpellingSuggestion(text: $0, source: .dictionary) }
    }

    /// 20n-QA7: the name with a stray space that an underlined word is a part of, such as `Y ohko` for `ohko`.
    func splitName(at range: NSRange, in text: String, of jobUID: UUID) -> MisreadName? {
        guard let episode = episodes[jobUID] else { return nil }
        let names = episode.names.misreadNames(in: text) { dictionary.unknown([$0], episode.language).isEmpty }
        return names.first { $0.isSplit && NSIntersectionRange($0.word.range, range).length > 0 }
    }
}

/// The text box of one line, with what is misspelled in it. Only this view looks again when a glossary changes, so a list of
/// rows stays as it is.
struct SpelledTextField: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let title: String
    @Binding var text: String
    let cue: SubtitleCue
    let spelling: SpellcheckIndex
    var style = NSFont.TextStyle.body
    var lines = 1...4
    /// For the pointer. Text that the box cuts off shows instead.
    var help = ""
    let focus: Binding<UUID?>
    /// The line that `text` is the `eng` track of.
    var eng: HonorificLine? = nil
    var onClick: (@MainActor (NSEvent.ModifierFlags) -> Void)? = nil

    var body: some View {
        // The text box takes or gives back the focus only when it is updated, and the page of a row does not update it.
        _ = focus.wrappedValue
        return SubtitleTextField(
            title: title, text: $text, style: style, isItalic: cue.isItalic, lines: lines,
            squiggles: spelling.squiggles(in: text, of: cue), help: help, focus: focus, id: cue.uid, onClick: onClick
        ) { [text] squiggle in
            SquiggleMenu(cue: cue, spelling: spelling, model: model, undoManager: undoManager, text: text) { corrected, name in
                model.correctLine(corrected, uid: cue.uid, eng: eng, name: name, undoManager: undoManager)
            }
            .menu(for: squiggle)
        }
    }
}

/// The menu of something underlined in one line.
struct SquiggleMenu {
    let cue: SubtitleCue
    let spelling: SpellcheckIndex
    let model: AppModel
    let undoManager: UndoManager?
    /// The text in the box, and how to store another one as one `⌘Z` step with a name.
    let text: String
    let store: @MainActor (_ text: String, _ name: String) -> Void

    func menu(for squiggle: SubtitleSquiggle) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        switch squiggle.kind {
        case .spelling(let word): addSpelling(SubtitleWord(text: word, range: squiggle.range), to: menu)
        case .punctuation(let span): addPunctuation(span, to: menu)
        }
        return menu
    }

    private var isLocked: Bool { !cue.cueLocks.canMutateText }

    private func addSpelling(_ underlined: SubtitleWord, to menu: NSMenu) {
        let jobUID = cue.jobUID, split = spelling.splitName(at: underlined.range, in: text, of: jobUID)
        let word = split?.word ?? underlined, suggestions = split?.names ?? spelling.suggestions(for: word.text, in: jobUID)
        if suggestions.isEmpty { menu.addItem(item("No Suggestions", isEnabled: false) {}) }
        for suggestion in suggestions {
            menu.addItem(item(suggestion.title, isEnabled: !isLocked) {
                if let text = GlossarySpellcheckSupport.replacing(word, in: text, with: suggestion.text) { store(text, "Correct Spelling") }
            })
        }
        menu.addItem(.separator())
        let count = model.misspellingCount(of: word.text, in: jobUID)
        if count.offersReplaceAll, !suggestions.isEmpty {
            let all = NSMenuItem(title: count.replaceAllTitle(for: word.text), action: nil, keyEquivalent: ""), choices = NSMenu()
            choices.autoenablesItems = false
            for suggestion in suggestions.prefix(3) {
                choices.addItem(item(suggestion.title) {
                    let result = model.replaceMisspelling(word.text, with: suggestion.text, in: jobUID, undoManager: undoManager)
                    if let message = result.message { model.reportTool(message, on: [cue.uid]) }
                })
            }
            all.submenu = choices
            menu.addItem(all)
        }
        // Half of a name is no word to add.
        guard split == nil else { return }
        let hasPreset = model.fetchJob(uid: jobUID).map { model.resolvedPreset(for: $0) != nil } == true
        // Without a Show Preset it opens the page where one is made.
        menu.addItem(item("Add “\(word.text)” to Glossary\(hasPreset ? "" : "…")") {
            model.addSpellingToGlossary(word.text, for: jobUID, undoManager: undoManager)
        })
    }

    private func addPunctuation(_ span: SubtitlePunctuationSpan, to menu: NSMenu) {
        menu.addItem(item("Fix Punctuation: “\(span.replacement)”", isEnabled: !isLocked) { store(span.fixedText, "Fix Punctuation") })
        menu.addItem(item("Dismiss Warning") { model.dismissHygiene(uid: cue.uid, rule: span.rule, undoManager: undoManager) })
    }

    /// Runs the closure of a menu item, which keeps it alive.
    private final class Action: NSObject {
        let run: @MainActor () -> Void

        init(run: @escaping @MainActor () -> Void) { self.run = run }

        @objc func choose() { run() }
    }

    private func item(_ title: String, isEnabled: Bool = true, run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let action = Action(run: run), item = NSMenuItem(title: title, action: #selector(Action.choose), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        item.isEnabled = isEnabled
        return item
    }
}

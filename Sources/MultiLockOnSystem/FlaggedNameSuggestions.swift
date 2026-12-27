import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20n-QA7 (S-163) Names for words that come close

/// Below the reasons of a cue in Flagged Review: the listed names that a word is probably meant to be, and then the button that
/// adds a word to the Show Glossary. A view of its own, because it follows the text while somebody types.
struct FlaggedNameSuggestions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let index: CueReviewIndex
    /// What **Replace All** did, while this cue is open.
    @State private var note: String?

    var body: some View {
        let misread = model.misreadNames(in: cue)
        let unknown = cue.flagReasons.isEmpty ? [] : model.unknownTermsForCue(cue)
        // `ohko` is half of `Y ohko`, and no name to add.
        let halves = Set(misread.filter(\.isSplit).flatMap { $0.word.text.split(whereSeparator: \.isWhitespace).map(String.init) })
        let others = unknown.filter { term in !halves.contains(term) && !misread.contains { $0.word.text == term } }
        if !misread.isEmpty || !others.isEmpty || note != nil {
            VStack(alignment: .leading, spacing: Space.sm) {
                ForEach(misread) { found in
                    WrappingRow(spacing: Space.sm) {
                        label("“\(found.word.text)”:")
                        ForEach(found.names, id: \.text) { replaceButton(found.word.text, with: $0) }
                        replaceAll(found)
                        if unknown.contains(found.word.text) { addButton(found.word.text).buttonStyle(.borderless) }
                    }
                }
                if !others.isEmpty {
                    WrappingRow(spacing: Space.sm) {
                        label("Unknown:")
                        ForEach(others.prefix(4), id: \.self) { addButton($0).buttonStyle(.bordered) }
                    }
                }
                if let note { label(note) }
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    private func replaceButton(_ word: String, with name: SpellingSuggestion) -> some View {
        Button { replace(word, with: name.text) } label: {
            Label("Replace with “\(name.text)”", systemImage: "arrow.left.arrow.right").font(.caption.weight(.medium))
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .disabled(!cue.cueLocks.canMutateText)
        .help(cue.cueLocks.canMutateText ? "Write “\(name.text)” instead of “\(word)” in this cue (⌘Z to undo)" : "The text of this cue is locked")
    }

    /// Only for a word that is in the episode more than once.
    @ViewBuilder
    private func replaceAll(_ found: MisreadName) -> some View {
        let word = found.word.text, count = model.misspellingCount(of: word, in: cue.jobUID)
        if count.offersReplaceAll, let best = found.names.first {
            Group {
                if found.names.count == 1 {
                    Button { replaceEverywhere(word, with: best.text) } label: { replaceAllLabel(count, word) }
                } else {
                    Menu {
                        ForEach(found.names, id: \.text) { name in
                            Button(name.title) { replaceEverywhere(word, with: name.text) }
                        }
                    } label: { replaceAllLabel(count, word) }
                    .fixedSize()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Correct “\(word)” in every line of this episode in one step (⌘Z to undo). Lines with locked text stay as they are")
        }
    }

    private func replaceAllLabel(_ count: MisspellingCount, _ word: String) -> some View {
        Label(count.replaceAllTitle(for: word), systemImage: "text.badge.checkmark").font(.caption.weight(.medium))
    }

    private func addButton(_ term: String) -> some View {
        Button {
            model.addTermToActiveJobGlossary(term, for: cue.jobUID, undoManager: undoManager)
        } label: {
            Label("Add “\(term)” to Show Glossary", systemImage: "plus.circle").font(.caption.weight(.medium))
        }
        .controlSize(.mini)
        .help("Save “\(term)” to the active Show Preset glossary so future episodes recognize it")
    }

    private func replace(_ word: String, with name: String) {
        note = nil
        if model.replaceMisspelling(word, with: name, in: cue.jobUID, onlyIn: cue.uid, undoManager: undoManager).changed > 0 { index.keep(cue.uid) }
    }

    private func replaceEverywhere(_ word: String, with name: String) {
        let result = model.replaceMisspelling(word, with: name, in: cue.jobUID, undoManager: undoManager)
        note = CueToolResult(changed: result.changed, skippedLocked: result.skippedLocked).message("corrected", nothing: "Nothing to replace")
        if result.changed > 0, cue.cueLocks.canMutateText { index.keep(cue.uid) }
    }
}

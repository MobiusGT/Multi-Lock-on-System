import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19c Typing in a row of Classic

/// The line of **Classic** that someone types in right in its row.
///
/// What is typed goes to the line at once, so the editor above shows it too. All of it is one `⌘Z` step, however long someone
/// pauses. Each row reads only `cueUID`, and only in the part with its text, so opening a box draws no row again.
@Observable
final class ClassicInlineEdit {
    private(set) var cueUID: UUID?
    @ObservationIgnored private var original = ""
    @ObservationIgnored private var episode: ExtractionJob?

    /// Opens the text box in the row of a line. Returns false while its text is locked.
    @discardableResult
    func begin(_ cue: SubtitleCue, _ model: AppModel, _ undoManager: UndoManager?) -> Bool {
        if cueUID == cue.uid { return true }
        end(model, undoManager)
        guard cue.cueLocks.canMutateText else { return false }
        model.flushPendingCueEdits()
        (original, episode) = (cue.editedText, model.fetchJob(uid: cue.jobUID))
        cueUID = cue.uid
        return true
    }

    func type(_ text: String, in cue: SubtitleCue, _ model: AppModel, _ undoManager: UndoManager?) {
        guard cue.uid == cueUID else { return }
        model.editLine(Self.stored(text), of: cue, in: episode, isOneStep: true, undoManager: undoManager)
    }

    /// Closes the box. **Esc** does not keep what was typed. Typing that changed nothing in the end leaves no step behind.
    func end(keeps: Bool = true, _ model: AppModel, _ undoManager: UndoManager?) {
        guard let uid = cueUID else { return }
        (cueUID, episode) = (nil, nil)
        defer { model.flushPendingCueEdits() }
        guard let cue = model.fetchCue(uid: uid), !keeps || cue.editedText == original else { return }
        if let edit = model.pendingCueEdit, edit.uid == uid, edit.isOneStep, let undoManager {
            undoManager.undo()
        } else if cue.editedText != original {
            model.editLine(original, of: cue, isOneStep: true, undoManager: undoManager)
        }
    }

    // MARK: Line breaks

    /// A row has one line, so a break in the text is a sign in the box. It is as long as the break, and every mark stays at its word.
    static let lineBreak = "↵"

    static func shown(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: lineBreak) }
    static func stored(_ text: String) -> String { text.replacingOccurrences(of: lineBreak, with: "\n") }
}

extension STTCompareList {
    /// **Return** and a double-click in **Classic**. A line that a filter hides has no row, so its text is edited above the list.
    /// Returns false when the text is locked.
    @discardableResult
    func editInRow(_ cue: SubtitleCue, _ model: AppModel, _ undoManager: UndoManager?) -> Bool {
        focusedCueUID = nil
        // The row comes into sight first if it is not.
        model.stepToCue(cue.uid)
        guard index.positions[cue.uid] != nil else {
            focusedCueUID = cue.uid
            return true
        }
        return inline.begin(cue, model, undoManager)
    }
}

/// The text of a row, or the box to type in it.
struct ClassicLine: View {
    let cue: SubtitleCue
    let list: STTCompareList

    var body: some View {
        if list.inline.cueUID == cue.uid, cue.cueLocks.canMutateText {
            ClassicInlineField(cue: cue, list: list)
        } else {
            // The grip behind the row gets the pointer.
            ClassicText(cue: cue, spelling: list.spelling).allowsHitTesting(false)
        }
    }
}

private struct ClassicInlineField: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let list: STTCompareList

    var body: some View {
        let inline = list.inline
        SubtitleTextField(
            title: "Text of line \(cue.index)",
            text: Binding(get: { ClassicInlineEdit.shown(cue.editedText) }, set: { inline.type($0, in: cue, model, undoManager) }),
            style: .callout, isItalic: cue.isItalic, lines: 1...1, squiggles: list.spelling.squiggles(of: cue),
            help: "Return keeps the text, Esc brings back the old one, and ⌥Return starts a new line, shown as \(ClassicInlineEdit.lineBreak)",
            focus: Binding(get: { inline.cueUID }, set: { [uid = cue.uid] in if $0 != uid, inline.cueUID == uid { inline.end(model, undoManager) } }),
            id: cue.uid, menu: menu, onCommand: perform
        )
    }

    private func menu(for squiggle: SubtitleSquiggle) -> NSMenu? {
        SquiggleMenu(cue: cue, spelling: list.spelling, model: model, undoManager: undoManager, text: cue.editedText) { corrected, name in
            model.correctLine(corrected, uid: cue.uid, eng: nil, name: name, undoManager: undoManager)
        }
        .menu(for: squiggle)
    }

    private func perform(_ command: Selector, in editor: NSTextView) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline): list.inline.end(model, undoManager)
        case #selector(NSResponder.cancelOperation): list.inline.end(keeps: false, model, undoManager)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor), #selector(NSResponder.insertLineBreak):
            editor.insertText(ClassicInlineEdit.lineBreak, replacementRange: editor.selectedRange())
        default: return false
        }
        return true
    }
}

import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19c Typing in a row of Classic

/// The line of **Classic** that someone types in right in its row.
///
/// All that is typed is one `⌘Z` step, however long someone pauses. Each row reads only `cueUID`, so opening a box draws no row again.
///
/// 20o: a letter changes only the box. The editor above, the video, the badges and the checks of the page all follow the line, which
/// takes longer than a frame at 120 Hz, so the line gets the text at the first short pause and at least every other second. Whatever else
/// works with a line calls `AppModel.flushPendingCueEdits()` first, and that stores the text at once.
@Observable
final class ClassicInlineEdit {
    private(set) var cueUID: UUID?
    /// What is typed and not in the line yet. The box shows it already, so nothing has to be drawn for it.
    @ObservationIgnored private var typed: String?
    /// Whether some of the text is not in the line yet.
    private(set) var isTyping = false
    @ObservationIgnored private var firstTyped: ContinuousClock.Instant?
    @ObservationIgnored private var storing: Task<Void, Never>?
    @ObservationIgnored private var original = ""
    @ObservationIgnored private var episode: ExtractionJob?
    /// 20s: the click that opened the box, in the window. The cursor goes there once.
    @ObservationIgnored private var click: NSPoint?

    /// Opens the text box in the row of a line. Returns false while its text is locked.
    @discardableResult
    func begin(_ cue: SubtitleCue, _ model: AppModel, _ undoManager: UndoManager?, at click: NSPoint? = nil) -> Bool {
        if cueUID == cue.uid { return true }
        end(model, undoManager)
        guard cue.cueLocks.canMutateText else { return false }
        model.flushPendingCueEdits()
        (original, episode) = (cue.editedText, model.fetchJob(uid: cue.jobUID))
        self.click = click
        cueUID = cue.uid
        return true
    }

    /// Where the cursor goes when the box gets the focus. Without a click, all of the text is selected.
    func takeClick() -> NSPoint? {
        defer { click = nil }
        return click
    }

    /// The text of the line with everything that is typed.
    func text(of cue: SubtitleCue) -> String { cue.uid == cueUID ? typed ?? cue.editedText : cue.editedText }

    func type(_ text: String, in cue: SubtitleCue, _ model: AppModel, _ undoManager: UndoManager?) {
        guard cue.uid == cueUID, cue.cueLocks.canMutateText else { return }
        typed = Self.stored(text)
        if !isTyping { isTyping = true }
        let now = ContinuousClock.now, first = firstTyped ?? now
        firstTyped = first
        model.storeTyping = { [weak self, weak model, weak undoManager] in if let model { self?.store(cue, model, undoManager) } }
        storing?.cancel()
        storing = Task { [weak model] in
            do { try await Task.sleep(until: min(now + .milliseconds(300), first + .seconds(2))) } catch { return }
            model?.storeTyping?()
        }
    }

    private func store(_ cue: SubtitleCue, _ model: AppModel, _ undoManager: UndoManager?) {
        let text = forgetTyping(model)
        guard let text, text != cue.editedText else { return }
        model.editLine(text, of: cue, in: episode, isOneStep: true, undoManager: undoManager)
    }

    @discardableResult
    private func forgetTyping(_ model: AppModel) -> String? {
        storing?.cancel()
        (storing, firstTyped, model.storeTyping) = (nil, nil, nil)
        defer {
            typed = nil
            if isTyping { isTyping = false }
        }
        return typed
    }

    /// Closes the box. **Esc** does not keep what was typed. Typing that changed nothing in the end leaves no step behind.
    func end(keeps: Bool = true, _ model: AppModel, _ undoManager: UndoManager?) {
        guard let uid = cueUID else { return }
        if keeps { model.storeTyping?() } else { forgetTyping(model) }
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
    /// **Return**, a click on the text and a double-click elsewhere in a row of **Classic**. A line that a filter hides has no row, so its text is edited above the list.
    /// Returns false when the text is locked.
    @discardableResult
    func editInRow(_ cue: SubtitleCue, _ model: AppModel, _ undoManager: UndoManager?, at click: NSPoint? = nil) -> Bool {
        focusedCueUID = nil
        // The row comes into sight first if it is not.
        model.stepToCue(cue.uid)
        guard index.positions[cue.uid] != nil else {
            focusedCueUID = cue.uid
            return true
        }
        return inline.begin(cue, model, undoManager, at: click)
    }
}

/// The box to type in a row.
struct ClassicInlineField: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let list: STTCompareList

    var body: some View {
        let inline = list.inline
        SubtitleTextField(
            title: "Text of line \(cue.index)",
            text: Binding(get: { ClassicInlineEdit.shown(inline.text(of: cue)) }, set: { inline.type($0, in: cue, model, undoManager) }),
            style: .callout, isItalic: cue.isItalic, lines: 1...1, squiggles: inline.isTyping ? nil : list.spelling.squiggles(in: cue.editedText, of: cue),
            help: "Return keeps the text, Esc brings back the old one, and ⌥Return starts a new line, shown as \(ClassicInlineEdit.lineBreak)",
            focus: Binding(get: { inline.cueUID }, set: { [uid = cue.uid] in if $0 != uid, inline.cueUID == uid { inline.end(model, undoManager) } }),
            id: cue.uid, cursor: inline.takeClick, menu: menu, onCommand: perform
        )
    }

    private func menu(for squiggle: SubtitleSquiggle) -> NSMenu? {
        SquiggleMenu(cue: cue, spelling: list.spelling, model: model, undoManager: undoManager, text: list.inline.text(of: cue)) { corrected, name in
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

import AppKit
import SwiftUI

// MARK: - 19s Modal Sheet `⌘Z` / `⇧⌘Z` Undo Routing

/// Keyboard undo/redo action recognized inside modal editing sheets.
enum SheetUndoAction: Equatable, Sendable {
    case undo
    case redo
}

/// Pure routing logic for `⌘Z` / `⇧⌘Z` inside macOS modal sheets.
/// Preserves native `NSTextView` field-editor undo while typing, and routes sheet-level undo/redo
/// cleanly to the active undo manager (preferred -> sheet window -> parent window -> fallback).
@MainActor
enum SheetUndoRouter {
    private static let commandShiftMask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    /// Classifies a key-down `NSEvent` as `.undo` (`⌘Z`), `.redo` (`⇧⌘Z`), or `nil`.
    static func action(for event: NSEvent) -> SheetUndoAction? {
        guard event.type == .keyDown,
              event.charactersIgnoringModifiers?.lowercased() == "z"
        else { return nil }
        let flags = event.modifierFlags.intersection(commandShiftMask)
        if flags == [.command] { return .undo }
        if flags == [.command, .shift] { return .redo }
        return nil
    }

    /// True when a focused text field/editor owns pending undo/redo steps of its own and MUST
    /// receive `⌘Z` / `⇧⌘Z` natively without interception.
    static func shouldDeferToTextField(firstResponder: NSResponder?, action: SheetUndoAction) -> Bool {
        guard let textView = firstResponder as? NSTextView, textView.allowsUndo else {
            return false
        }
        guard let textUndoManager = textView.undoManager else {
            return false
        }
        switch action {
        case .undo: return textUndoManager.canUndo
        case .redo: return textUndoManager.canRedo
        }
    }

    /// Selects the highest-priority undo manager capable of executing `action`.
    static func resolveUndoManager(
        for action: SheetUndoAction,
        preferred: UndoManager? = nil,
        sheetWindowUndoManager: UndoManager? = nil,
        parentWindowUndoManager: UndoManager? = nil,
        fallback: UndoManager? = nil
    ) -> UndoManager? {
        var seen: Set<ObjectIdentifier> = []
        let candidates = [preferred, sheetWindowUndoManager, parentWindowUndoManager, fallback]
        for candidate in candidates {
            guard let candidate else { continue }
            let id = ObjectIdentifier(candidate)
            guard seen.insert(id).inserted else { continue }
            switch action {
            case .undo where candidate.canUndo:
                return candidate
            case .redo where candidate.canRedo:
                return candidate
            default:
                continue
            }
        }
        return nil
    }

    /// True when `event` is a sheet-level `⌘Z`/`⇧⌘Z` that an active undo manager can execute
    /// (so `WindowHook` / `QuietKeys` must never swallow it as a disabled menu shortcut).
    static func canHandle(
        event: NSEvent,
        in window: NSWindow?,
        preferred: UndoManager? = nil,
        fallback: UndoManager? = nil
    ) -> Bool {
        guard let action = action(for: event) else { return false }
        if shouldDeferToTextField(firstResponder: window?.firstResponder, action: action) {
            return false
        }
        return resolveUndoManager(
            for: action,
            preferred: preferred,
            sheetWindowUndoManager: window?.undoManager,
            parentWindowUndoManager: window?.sheetParent?.undoManager,
            fallback: fallback
        ) != nil
    }

    /// Executes `⌘Z` / `⇧⌘Z` against the active undo manager when not deferred to a focused text editor.
    @discardableResult
    static func perform(
        _ action: SheetUndoAction,
        in window: NSWindow?,
        preferred: UndoManager? = nil,
        fallback: UndoManager? = nil
    ) -> Bool {
        if shouldDeferToTextField(firstResponder: window?.firstResponder, action: action) {
            return false
        }
        guard let manager = resolveUndoManager(
            for: action,
            preferred: preferred,
            sheetWindowUndoManager: window?.undoManager,
            parentWindowUndoManager: window?.sheetParent?.undoManager,
            fallback: fallback
        ) else {
            return false
        }
        switch action {
        case .undo: manager.undo()
        case .redo: manager.redo()
        }
        return true
    }
}

/// Invisible AppKit bridge mounted inside modal sheets (automatically via `.sheetCanvas()`) to route
/// `⌘Z` / `⇧⌘Z` reliably to the active undo manager while leaving focused text field undo intact.
struct SheetUndoKeyBridge: NSViewRepresentable {
    var preferredUndoManager: UndoManager?
    var fallbackUndoManager: UndoManager?

    func makeNSView(context: Context) -> Host {
        let view = Host()
        view.preferredUndoManager = preferredUndoManager
        view.fallbackUndoManager = fallbackUndoManager
        return view
    }

    func updateNSView(_ view: Host, context: Context) {
        view.preferredUndoManager = preferredUndoManager
        view.fallbackUndoManager = fallbackUndoManager
    }

    final class Host: NSView {
        weak var preferredUndoManager: UndoManager?
        weak var fallbackUndoManager: UndoManager?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if let action = SheetUndoRouter.action(for: event),
               SheetUndoRouter.perform(
                   action,
                   in: window,
                   preferred: preferredUndoManager,
                   fallback: fallbackUndoManager
               )
            {
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}

extension View {
    /// Routes `⌘Z` and `⇧⌘Z` inside a modal editing sheet to `undoManager` (falling back through the
    /// sheet and parent window undo managers) without breaking text field editing.
    func sheetUndoRouting(_ undoManager: UndoManager? = nil, fallback: UndoManager? = nil) -> some View {
        background(SheetUndoKeyBridge(preferredUndoManager: undoManager, fallbackUndoManager: fallback))
    }
}

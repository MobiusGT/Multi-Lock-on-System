import AppKit
import SwiftUI

// MARK: - 19s Modal Sheet `⌘Z` / `⇧⌘Z` Undo Routing

/// Keyboard undo/redo action recognized inside modal editing sheets.
enum SheetUndoAction: Equatable, Sendable {
    case undo
    case redo
}

/// Pure routing logic for `⌘Z` / `⇧⌘Z` inside macOS modal sheets.
/// Preserves native `NSTextView` field-editor undo while typing. Everything else goes to the history that the sheet was
/// given (`parentUndoManager`), then to the sheet's own.
///
/// 19z: a sheet never looks for the history of the window behind it by itself. The steps there are of cues that nobody sees
/// now, and `⌘Z` in an empty text field would change them.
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

    /// The first undo manager that can execute `action`.
    static func resolveUndoManager(
        for action: SheetUndoAction,
        parentUndoManager: UndoManager? = nil,
        sheetWindowUndoManager: UndoManager? = nil
    ) -> UndoManager? {
        [parentUndoManager, sheetWindowUndoManager].compactMap(\.self).first { manager in
            switch action {
            case .undo: manager.canUndo
            case .redo: manager.canRedo
            }
        }
    }

    /// The undo manager that executes `action` in `window` now. Nil while a focused text editor has steps of its own.
    private static func manager(for action: SheetUndoAction, in window: NSWindow?) -> UndoManager? {
        guard !shouldDeferToTextField(firstResponder: window?.firstResponder, action: action) else { return nil }
        return resolveUndoManager(
            for: action,
            parentUndoManager: SheetUndoKeyBridge.Host.parentUndoManager(of: window),
            sheetWindowUndoManager: window?.undoManager
        )
    }

    /// True when `event` is a sheet-level `⌘Z`/`⇧⌘Z` that an undo manager of the sheet can execute
    /// (so `WindowHook` / `QuietKeys` must never swallow it as a disabled menu shortcut).
    static func canHandle(event: NSEvent, in window: NSWindow?) -> Bool {
        guard let action = action(for: event) else { return false }
        return manager(for: action, in: window) != nil
    }

    /// Executes `⌘Z` / `⇧⌘Z` against the active undo manager when not deferred to a focused text editor.
    @discardableResult
    static func perform(_ action: SheetUndoAction, in window: NSWindow?) -> Bool {
        guard let manager = manager(for: action, in: window) else { return false }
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
    var parentUndoManager: UndoManager?

    func makeNSView(context: Context) -> Host {
        let view = Host()
        view.parentUndoManager = parentUndoManager
        return view
    }

    func updateNSView(_ view: Host, context: Context) {
        view.parentUndoManager = parentUndoManager
    }

    final class Host: NSView {
        /// Every bridge on screen. A sheet can have two: the one of its canvas, and one that its content brings along.
        private static let hosts = NSHashTable<Host>.weakObjects()

        weak var parentUndoManager: UndoManager?

        /// What the content of `window` passed on, or nil when it passed nothing.
        static func parentUndoManager(of window: NSWindow?) -> UndoManager? {
            guard let window else { return nil }
            return hosts.allObjects.lazy.filter { $0.window === window }.compactMap(\.parentUndoManager).first
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { Self.hosts.remove(self) } else { Self.hosts.add(self) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if let action = SheetUndoRouter.action(for: event), SheetUndoRouter.perform(action, in: window) { return true }
            return super.performKeyEquivalent(with: event)
        }
    }
}

extension View {
    /// Routes `⌘Z` and `⇧⌘Z` inside a modal editing sheet without breaking text field editing.
    /// - Parameter parentUndoManager: The history of the window behind the sheet, only for a sheet that writes its own changes there.
    func sheetUndoRouting(parentUndoManager: UndoManager? = nil) -> some View {
        background(SheetUndoKeyBridge(parentUndoManager: parentUndoManager))
    }
}

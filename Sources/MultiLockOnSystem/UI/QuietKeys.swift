import AppKit

/// Keeps macOS from playing its alert sound for a key that has nothing to do.
///
/// AppKit beeps in two places. A key that no view wants, such as Space, an arrow or Esc with nothing open, ends in the
/// window, which beeps because nothing comes after it. `QuietKeys` puts a last responder there. The shortcut of a
/// disabled menu item, such as ⌘Z with nothing to undo, beeps inside the menu, so the view of `noInitialFocus()` takes
/// that key first. Neither one sees a key before the views, text boxes and key monitors that can use it.
@MainActor
final class QuietKeys: NSObject {
    static let shared = QuietKeys()

    /// Responders do not keep the next one alive, so this one lives as long as the app.
    private let last = LastResponder()
    /// Keys and commands that would have made macOS beep. For tests.
    var caught: Int { last.caught }

    /// Covers every window and sheet from the moment it takes the keyboard.
    func start() {
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.addObserver(
            self, selector: #selector(didBecomeKey), name: NSWindow.didBecomeKeyNotification, object: nil
        )
    }

    @objc private func didBecomeKey(_ note: Notification) {
        if let window = note.object as? NSWindow { cover(window) }
    }

    /// SwiftUI puts its own controller behind a window and may do so again, so this looks for the end of the chain.
    func cover(_ window: NSWindow) {
        var end: NSResponder = window
        for _ in 0..<64 {
            if end === last { return }
            guard let next = end.nextResponder else {
                end.nextResponder = last
                return
            }
            end = next
        }
    }

    private final class LastResponder: NSResponder {
        private(set) var caught = 0

        override func keyDown(with event: NSEvent) { caught += 1 }
        override func doCommand(by selector: Selector) { caught += 1 }
        override func noResponder(for eventSelector: Selector) { caught += 1 }
    }
}

extension NSWindow {
    /// Whether the menu would only beep for this key. Text keeps every key that types, such as ⌥Space.
    func ignoresShortcut(_ event: NSEvent, in menu: NSMenu?) -> Bool {
        if firstResponder is NSText, event.modifierFlags.isDisjoint(with: [.command, .control]) { return false }
        return menu?.disabledItem(matching: event) != nil
    }
}

extension NSMenu {
    /// The item that AppKit would match with this key and then beep for, because it is disabled.
    func disabledItem(matching event: NSEvent) -> NSMenuItem? {
        guard event.type == .keyDown, let characters = event.charactersIgnoringModifiers?.lowercased(), !characters.isEmpty else {
            return nil
        }
        let flags = event.modifierFlags.intersection(Self.shortcutFlags)
        // A menu writes ⌫ as a backspace, and the key sends a delete character.
        let typed = characters == "\u{7F}" ? "\u{8}" : characters
        guard let item = item(matching: typed, flags: flags) else { return nil }
        // The state may date from before the last change.
        item.menu?.update()
        return item.isEnabled ? nil : item
    }

    private static let shortcutFlags: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    private func item(matching typed: String, flags: NSEvent.ModifierFlags) -> NSMenuItem? {
        for item in items {
            if let submenu = item.submenu {
                if let match = submenu.item(matching: typed, flags: flags) { return match }
                continue
            }
            let key = item.keyEquivalent, lowercased = key.lowercased()
            guard !key.isEmpty, (lowercased == "\u{7F}" ? "\u{8}" : lowercased) == typed else { continue }
            var wanted = item.keyEquivalentModifierMask.intersection(Self.shortcutFlags)
            // A capital letter stands for Shift.
            if key != lowercased { wanted.insert(.shift) }
            if wanted == flags { return item }
        }
        return nil
    }
}

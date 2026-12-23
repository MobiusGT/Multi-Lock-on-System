import AppKit

/// Keeps macOS from playing its alert sound for a key that has nothing to do.
///
/// AppKit beeps in three places:
/// - A key that no view wants, such as Space, an arrow or Esc with nothing open, ends in the window, which beeps because
///   nothing comes after it. `QuietKeys` puts a last responder there.
/// - The shortcut of a disabled menu item, such as ⌘Z with nothing to undo, beeps inside the menu, so the view of
///   `noInitialFocus()` takes that key first. In a sheet or alert without that view, the key ends here.
/// - A key that arrives while no window has the keyboard beeps in the app itself, unless a menu item takes it.
///
/// None of this changes what a key does in the views, text boxes and key monitors that can use it.
@MainActor
final class QuietKeys: NSObject {
    static let shared = QuietKeys()

    /// Responders do not keep the next one alive, so this one lives as long as the app.
    private let last = LastResponder()
    private var monitor: Any?
    /// Windows with the view of `noInitialFocus()`. It comes after the key monitors of the pages, and this does not.
    private let guarded = NSHashTable<NSWindow>.weakObjects()
    /// Keys and commands that would have made macOS beep. For tests.
    var caught: Int { last.caught }

    /// Covers every window, sheet and alert from the moment it takes the keyboard, and looks at each key before AppKit does.
    func start() {
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.addObserver(
            self, selector: #selector(didBecomeKey), name: NSWindow.didBecomeKeyNotification, object: nil
        )
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            nonisolated(unsafe) let key = event
            return MainActor.assumeIsolated { QuietKeys.shared.passes(key, to: NSApp.keyWindow, menu: NSApp.mainMenu) } ? event : nil
        }
    }

    /// For tests, which share their app with each other.
    func stop() {
        NotificationCenter.default.removeObserver(self)
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }

    /// Whether AppKit may have this key. It gets every key that does something.
    func passes(_ event: NSEvent, to window: NSWindow?, menu: NSMenu?) -> Bool {
        guard let window else {
            if menu?.shortcutItem(matching: event)?.isEnabled == true { return true }
            last.caught += 1
            return false
        }
        // SwiftUI may have put a controller behind the window since it took the keyboard.
        cover(window)
        // An open or save panel runs in a process of its own and knows its shortcuts itself.
        guard !guarded.contains(window), !(window is NSSavePanel), !event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
              window.ignoresShortcut(event, in: menu) else { return true }
        if !window.performKeyEquivalent(with: event) { last.caught += 1 }
        return false
    }

    @objc private func didBecomeKey(_ note: Notification) {
        if let window = note.object as? NSWindow { cover(window) }
    }

    func leaveShortcuts(to window: NSWindow) { guarded.add(window) }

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
        var caught = 0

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
        shortcutItem(matching: event).flatMap { $0.isEnabled ? nil : $0 }
    }

    /// The item with this shortcut, in its present state.
    func shortcutItem(matching event: NSEvent) -> NSMenuItem? {
        guard event.type == .keyDown, let characters = event.charactersIgnoringModifiers?.lowercased(), !characters.isEmpty else {
            return nil
        }
        let flags = event.modifierFlags.intersection(Self.shortcutFlags)
        // A menu writes ⌫ as a backspace, and the key sends a delete character.
        let typed = characters == "\u{7F}" ? "\u{8}" : characters
        guard let item = item(matching: typed, flags: flags) else { return nil }
        // The state may date from before the last change.
        item.menu?.update()
        return item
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

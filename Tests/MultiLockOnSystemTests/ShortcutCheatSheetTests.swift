import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("19f-1 Keyboard shortcut cheat sheet", .serialized, .onScreen)
@MainActor
struct ShortcutCheatSheetTests {
    private func question(_ window: NSWindow, flags: NSEvent.ModifierFlags = .shift, isRepeat: Bool = false) throws -> KeyDown {
        KeyDown(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "?", charactersIgnoringModifiers: "?", isARepeat: isRepeat, keyCode: 44
        )))
    }

    @Test("The list has the key that opens it, finds it by name or key, and groups every entry")
    func catalog() throws {
        let entry = try #require(KeyboardShortcutsCatalog.allEntries.first { $0.keyCaps == ["?"] })
        #expect(entry.isGlobal && entry.category == .navigation && entry.spokenKeyCombo == "Question Mark")
        func found(_ query: String) -> [String] {
            KeyboardShortcutsCatalog.filtered(query: query, activeScope: .karaoke, category: nil).map(\.id)
        }
        for query in ["?", "question", "shift /", "hide keyboard"] { #expect(found(query).contains(entry.id), "\(query)") }
        #expect(found("⌘/") == ["help.keyboard-shortcuts"])
        #expect(KeyboardShortcutsCatalog.duplicateGlobalShortcuts().isEmpty)
        let grouped = ShortcutCategory.allCases.flatMap {
            KeyboardShortcutsCatalog.filtered(query: "", activeScope: nil, category: $0)
        }
        #expect(Set(grouped.map(\.id)) == Set(KeyboardShortcutsCatalog.allEntries.map(\.id)))
    }

    @Test("? opens and closes the list, but never while text is edited or another sheet is open")
    func key() async throws {
        let page = try Page(lines: 2, mode: .detailed)
        defer { page.close() }
        page.model.sttCompareViewMode = .gallery
        let field = try await page.field("Line 1")
        try await page.settle()
        let monitor = ShortcutSheetKeyMonitor.Host()
        monitor.toggle = { [model = page.model] in
            let wasShown = model.showKeyboardShortcuts
            model.toggleKeyboardShortcuts()
            return model.showKeyboardShortcuts != wasShown
        }
        page.window.contentView?.addSubview(monitor)

        page.window.makeFirstResponder(field)
        try #require(page.editor != nil)
        #expect(try !monitor.receives(question(page.window)) && !page.model.showKeyboardShortcuts)

        page.window.makeFirstResponder(nil)
        #expect(try !monitor.receives(question(page.window, flags: [.shift, .command])))
        #expect(try monitor.receives(question(page.window)) && page.model.showKeyboardShortcuts)
        #expect(try monitor.receives(question(page.window, isRepeat: true)) && page.model.showKeyboardShortcuts, "A held key changes nothing")
        #expect(try monitor.receives(question(page.window)) && !page.model.showKeyboardShortcuts)

        page.model.isFindReplacePresented = true
        #expect(try !monitor.receives(question(page.window)) && !page.model.showKeyboardShortcuts)
    }

    @Test("An error banner with its buttons fits a narrow page")
    func banner() {
        let banner = InlineBanner(
            symbol: "exclamationmark.triangle.fill", title: "Extraction Issue", detail: "Gemini API 404: models/x is not found",
            tone: .error, actionTitle: "Open Engines…", actionHelp: ""
        ) {}
        #expect(NSHostingView(rootView: banner).fittingSize.width < 600)
    }
}

import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// macOS beeps when a key reaches the end of a window's responder chain, or the shortcut of a disabled menu item. In these
/// windows `QuietKeys` is that end, so its count says how many keys would have beeped.
@Suite("18c Keys never beep", .serialized, .onScreen)
@MainActor
struct QuietKeysTests {
    private var caught: Int { QuietKeys.shared.caught }

    // MARK: Review pages

    @Test("In STT Compare the pressed and the held review keys end at the page, and any other key ends without a beep")
    func reviewKeys() async throws {
        let page = try Page(lines: 3, mode: .detailed)
        defer { page.close() }
        _ = try await page.list()
        QuietKeys.shared.cover(page.window)
        page.model.selectedCueUID = page.cues[0].uid
        for mode in [STTCompareViewMode.detailed, .gallery] {
            page.model.sttCompareViewMode = mode
            _ = try await page.field("Line 1")
            page.window.makeFirstResponder(nil)
            let before = caught
            // The first line has none before it.
            for key in [Page.Key.k, .space, .t, .b] {
                page.press(key)
                page.press(key, isRepeat: true)
            }
            if mode == .gallery { for isRepeat in [false, true] { page.press(.left, isRepeat: isRepeat) } }
            #expect(caught == before, "\(mode): a review key went past the page")
            #expect(page.model.selectedCueUID == page.cues[0].uid)
            // One approval and one bookmark, however long the key was held.
            #expect(page.cues[0].userApprovedText && page.cues[0].isBookmarked == (mode == .detailed))

            for key in [Page.Key.escape, .up, .x] { page.press(key) }
            #expect(caught == before + 3, "\(mode): the keys without a use are caught at the end of the window")
        }
    }

    @Test("A text box gets every key, held or not")
    func typing() async throws {
        let page = try Page(lines: 3, mode: .detailed)
        defer { page.close() }
        page.model.sttCompareViewMode = .gallery
        let field = try await page.field("Line 1")
        try await page.settle()
        page.window.makeFirstResponder(field)
        try #require(page.editor != nil)
        let monitor = ReviewKeyMonitor.Host()
        monitor.isActive = { true }
        monitor.handle = { _ in true }
        page.window.contentView?.addSubview(monitor)
        for key in Page.Key.allCases {
            for isRepeat in [false, true] { #expect(!monitor.receives(KeyDown(page.event(key, isRepeat: isRepeat))), "\(key)") }
        }
        page.window.makeFirstResponder(nil)
        #expect(monitor.receives(KeyDown(page.event(.j))) && monitor.receives(KeyDown(page.event(.t, isRepeat: true))))
        #expect(monitor.receives(KeyDown(page.event(.up))) && !monitor.receives(KeyDown(page.event(.x))))
        monitor.handle = { if case .arrow = $0 { false } else { true } }
        #expect(!monitor.receives(KeyDown(page.event(.up))), "A list with its own arrow keys gets them")
        monitor.isActive = { false }
        #expect(!monitor.receives(KeyDown(page.event(.t, isRepeat: true))), "A page behind Theater QC leaves the keys alone")
    }

    // MARK: Theater QC

    @Test("Theater QC takes its keys also while its video is not there, and Esc closes it")
    func theaterKeys() async throws {
        let page = try Page(lines: 2, mode: .detailed, video: URL(filePath: "/nonexistent/episode.mkv"))
        defer { page.close() }
        page.model.openTheaterQC(scope: .job(page.cues[0].jobUID))
        try #require(page.model.theaterQC != nil)
        page.show(TheaterQCView(undoManager: page.window.undoManager))
        try await page.settle()
        QuietKeys.shared.cover(page.window)
        let before = caught
        for key in [Page.Key.space, .left, .right, .comma, .period] {
            page.press(key)
            page.press(key, isRepeat: true)
        }
        #expect(caught == before, "A Theater QC key went past the monitor")
        page.press(.x)
        #expect(caught == before + 1)
        page.press(.escape)
        #expect(caught == before + 1 && page.model.theaterQC == nil)
        await page.model.theaterQCTeardownTask?.value
    }

    @Test("Held keys move in Theater QC and never toggle, and text keeps every key but Esc")
    func theaterMonitor() throws {
        let page = try Page(lines: 1, mode: .detailed)
        defer { page.close() }
        let monitor = TheaterQCKeyMonitor.Host()
        var handled: [TheaterQCKey] = []
        monitor.handle = { handled.append($0); return true }
        page.window.contentView?.addSubview(monitor)
        for key in [Page.Key.left, .right, .comma, .period, .space, .escape] {
            #expect(monitor.receives(KeyDown(page.event(key))) && monitor.receives(KeyDown(page.event(key, isRepeat: true))))
        }
        #expect(handled == [.jump(-5_000), .jump(-5_000), .jump(5_000), .jump(5_000), .step(-1), .step(-1), .step(1), .step(1),
                            .playPause, .escape])
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        page.window.contentView?.addSubview(text)
        page.window.makeFirstResponder(text)
        handled = []
        for key in Page.Key.allCases where key != .escape { #expect(!monitor.receives(KeyDown(page.event(key))), "\(key)") }
        #expect(monitor.receives(KeyDown(page.event(.escape))) && handled == [.escape])
    }

    // MARK: Menus and windows

    private func shortcut(_ characters: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0
        )!
    }

    @Test("Only the shortcut of a disabled menu item is taken away from the menu")
    func disabledMenuItems() {
        let menu = NSMenu(), edit = NSMenu(title: "Edit")
        edit.autoenablesItems = false
        let holder = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        holder.submenu = edit
        menu.addItem(holder)
        func add(_ title: String, _ key: String, _ flags: NSEvent.ModifierFlags, isEnabled: Bool) {
            let item = NSMenuItem(title: title, action: #selector(NSText.copy(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = flags
            item.isEnabled = isEnabled
            edit.addItem(item)
        }
        add("Undo", "z", .command, isEnabled: false)
        add("Redo", "Z", .command, isEnabled: false)
        add("Delete", "\u{8}", .command, isEnabled: false)
        add("Play", " ", .option, isEnabled: false)
        add("Up", "\u{F700}", [.command, .option], isEnabled: false)
        add("Copy", "c", .command, isEnabled: true)

        #expect(menu.disabledItem(matching: shortcut("z", .command))?.title == "Undo")
        #expect(menu.disabledItem(matching: shortcut("Z", [.command, .shift]))?.title == "Redo")
        #expect(menu.disabledItem(matching: shortcut("\u{7F}", .command))?.title == "Delete")
        // Arrow keys also carry the function and number pad flags.
        #expect(menu.disabledItem(matching: shortcut("\u{F700}", [.command, .option, .function, .numericPad]))?.title == "Up")
        #expect(menu.disabledItem(matching: shortcut("c", .command)) == nil, "An enabled item runs")
        #expect(menu.disabledItem(matching: shortcut("z", [])) == nil && menu.disabledItem(matching: shortcut("k", .command)) == nil)

        let window = Page.KeyWindow(contentRect: CGRect(x: -5_000, y: -5_000, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        #expect(window.ignoresShortcut(shortcut(" ", .option), in: menu))
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(text)
        window.makeFirstResponder(text)
        #expect(!window.ignoresShortcut(shortcut(" ", .option), in: menu), "⌥Space types a space that does not break")
        #expect(window.ignoresShortcut(shortcut("z", .command), in: menu))
    }

    @Test("Without a window that has the keyboard, only the keys of enabled menu items go on")
    func noKeyWindow() {
        let menu = NSMenu(), undo = NSMenuItem(title: "Undo", action: #selector(NSText.copy(_:)), keyEquivalent: "z")
        menu.autoenablesItems = false
        menu.addItem(undo)
        let before = caught
        for key in ["x", "\u{1B}", "\u{F700}", " "] { #expect(!QuietKeys.shared.passes(shortcut(key, []), to: nil, menu: menu)) }
        #expect(caught == before + 4)
        #expect(QuietKeys.shared.passes(shortcut("z", .command), to: nil, menu: menu) && caught == before + 4)
        undo.isEnabled = false
        #expect(!QuietKeys.shared.passes(shortcut("z", .command), to: nil, menu: menu) && caught == before + 5)
    }

    /// The way of the keys that beeped in automated runs: the app is not in front, so `NSApplication` has no window for them.
    @Test("Keys that the app gets while another app is in front end without a beep")
    func appInBackground() throws {
        let app = NSApplication.shared
        try #require(app.keyWindow == nil)
        QuietKeys.shared.start()
        defer { QuietKeys.shared.stop() }
        let before = caught
        for key in ["\u{1B}", "\u{F702}", "\u{F703}", "j", " "] { app.sendEvent(shortcut(key, [])) }
        #expect(caught == before + 5)
    }

    @Test("A sheet gets its own shortcuts, and the disabled ones of the menu end without a beep")
    func sheetShortcuts() {
        final class Content: NSView {
            var used: [String] = []
            override func performKeyEquivalent(with event: NSEvent) -> Bool {
                guard event.charactersIgnoringModifiers == "s" else { return false }
                used.append("s")
                return true
            }
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for key in ["s", "z", "c"] {
            let item = NSMenuItem(title: key, action: #selector(NSText.copy(_:)), keyEquivalent: key)
            item.isEnabled = key == "c"
            menu.addItem(item)
        }
        let sheet = NSWindow(contentRect: CGRect(x: -5_000, y: -5_000, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        let content = Content()
        sheet.contentView = content
        let before = caught
        #expect(!QuietKeys.shared.passes(shortcut("s", .command), to: sheet, menu: menu) && content.used == ["s"] && caught == before)
        #expect(!QuietKeys.shared.passes(shortcut("z", .command), to: sheet, menu: menu) && caught == before + 1)
        #expect(QuietKeys.shared.passes(shortcut("c", .command), to: sheet, menu: menu), "An enabled item runs")
        #expect(QuietKeys.shared.passes(shortcut("x", []), to: sheet, menu: menu), "A key that types goes to the window")
        #expect(sheet.nextResponder != nil, "The sheet is covered")
        sheet.keyDown(with: shortcut("\u{1B}", []))
        #expect(caught == before + 2)
        // The key monitors of a page may want ⌘↓ or ⌥Space, and the view of `noInitialFocus()` waits for them.
        QuietKeys.shared.leaveShortcuts(to: sheet)
        #expect(QuietKeys.shared.passes(shortcut("z", .command), to: sheet, menu: menu) && caught == before + 2)
    }

    @Test("In the text box of a line, keys with nothing to do stay silent, and typing, selecting and undo work")
    func textBox() async throws {
        let page = try Page(lines: 3, mode: .detailed)
        defer { page.close() }
        _ = try await page.list()
        let field = try await page.field("Line 1")
        try await page.settle()
        QuietKeys.shared.cover(page.window)
        page.window.makeFirstResponder(field)
        let editor = try #require(page.editor), commands: [Selector] = [
            #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveWordLeft(_:)),
            #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteWordBackward(_:)), #selector(NSResponder.pageUp(_:)),
            #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveWordRight(_:)),
            #selector(NSResponder.deleteForward(_:)), #selector(NSResponder.deleteToEndOfLine(_:)), #selector(NSResponder.pageDown(_:)),
        ]
        for (place, command) in commands.enumerated() {
            editor.setSelectedRange(NSRange(location: place < 6 ? 0 : 6, length: 0))
            editor.doCommand(by: command)
            #expect(editor.string == "Line 1", "\(command)")
        }
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        editor.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.doCommand(by: #selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editor.string == "Line 1a" && editor.selectedRange() == NSRange(location: 6, length: 1))
        editor.undoManager?.undo()
        #expect(editor.string == "Line 1")
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(page.editor != nil && editor.string == "Line 1", "Esc has nothing to close")
    }

    @Test("A window is covered once, also after SwiftUI puts a controller behind it")
    func coversWindows() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func chain() -> [NSResponder] { Array(sequence(first: window as NSResponder, next: \.nextResponder).prefix(20)) }
        QuietKeys.shared.cover(window)
        QuietKeys.shared.cover(window)
        #expect(chain().count == 2)
        let before = caught
        window.keyDown(with: shortcut("x", []))
        #expect(caught == before + 1)
        window.doCommand(by: #selector(NSResponder.moveUp(_:)))
        #expect(caught == before + 2)
        let controller = NSWindowController(window: window)
        window.nextResponder = controller
        QuietKeys.shared.cover(window)
        #expect(chain().count == 3 && chain()[1] === controller)
        window.keyDown(with: shortcut("x", []))
        #expect(caught == before + 3)
    }
}

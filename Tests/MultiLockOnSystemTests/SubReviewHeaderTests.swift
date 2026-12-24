import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 18q: the tab that was STT Compare is **Sub Review**, with one row of controls above its lines.
@Suite("18q Sub Review: name, mode symbols and Display", .serialized, .onScreen)
@MainActor
struct SubReviewHeaderTests {
    @Test("The tab keeps its place, key and saved name, and every page calls it Sub Review")
    func name() {
        #expect(SidebarItem.allCases.map(\.title) == [
            "Capture & Queue", "Bitmap Subs", "Flagged Review", "Sub Review", "Presets & Glossary", "Sub Compare", "Timing Fixer",
            "AI Drafts", "Karaoke",
        ])
        #expect(SidebarItem.sttCompare.rawValue == "stt-compare" && STTCompareViewMode.defaultsKey == "sttCompare.viewMode")
        let tab = KeyboardShortcutsCatalog.allEntries.first { $0.title == "Go to Sub Review" }
        #expect(tab != nil && !KeyboardShortcutsCatalog.allEntries.contains { ($0.title + $0.detail).contains("STT Compare") })
    }

    @Test("Every new symbol exists on this macOS")
    func symbols() {
        for symbol in STTCompareViewMode.allCases.map(\.symbol) + [
            "slider.horizontal.3", "waveform", "character.phonetic", "sparkles", "arrow.up.arrow.down", "arrow.uturn.backward", "wand.and.sparkles",
            "plus", "music.mic", "music.note",
        ] {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol) would be blank")
        }
    }

    @Test("The picker has four symbols with a name each for the pointer and for VoiceOver, and changes the view")
    func modes() async throws {
        let page = try Page(lines: 3, mode: .detailed)
        defer { page.close() }
        _ = try await page.list()
        let picker = try #require(page.views(NSSegmentedControl.self, in: page.window.contentView).first { $0.segmentCount == 4 })
        let names = STTCompareViewMode.allCases.map(\.help)
        #expect((0..<4).map { picker.toolTip(forSegment: $0) } == names)
        #expect((0..<4).allSatisfy { picker.image(forSegment: $0) != nil && (picker.label(forSegment: $0) ?? "").isEmpty })
        #expect(picker.frame.width <= 160, "Symbols instead of words: \(picker.frame.width)")
        for name in names { #expect(page.describes(name), "\(name)") }
        for (place, mode) in STTCompareViewMode.allCases.enumerated().reversed() {
            page.model.sttCompareViewMode = mode
            try await page.wait("\(mode)") { picker.selectedSegment == place }
        }
    }

    @Test("Display switches every transcript, sorts moved lines and brings back dismissed warnings")
    func display() async throws {
        let page = try Page(lines: 4, mode: .detailed), model = page.model, job = page.cues[0].jobUID
        defer { page.close() }
        let undo = try #require(page.window.undoManager)
        _ = try await page.list()
        page.cues[1].editedText = "Wait  there"
        #expect(model.dismissHygiene(uid: page.cues[1].uid) && model.moveCue(page.cues[0].uid, by: 1))
        func show(isMoved: Bool, dismissed: Int) {
            page.show(VStack {
                STTDisplayMenuItems(
                    isMoved: isMoved, dismissed: dismissed, sort: { model.sortCuesByTime(for: job, undoManager: undo) },
                    restore: { model.restoreDismissedHygiene(for: job, undoManager: undo) }
                )
            })
        }
        show(isMoved: true, dismissed: 1)
        for (name, layer) in [("Original STT", \AppModel.showSTTOriginal), ("Romanized", \.showSTTRomanized), ("English STT", \.showSTTEnglish)] {
            #expect(model[keyPath: layer], "\(name) starts on")
            for isOn in [false, true] { try await page.toggle(name) { model[keyPath: layer] == isOn } }
            // One transcript never changes another.
            #expect(model.showSTTOriginal && model.showSTTRomanized && model.showSTTEnglish)
        }
        try await page.press("Sort by Time") { page.cues.allSatisfy { $0.listOrder == 0 } }
        try await page.press("Restore 1 Dismissed") { page.cues[1].dismissedHygieneRuleIDs.isEmpty }
        undo.undo()
        #expect(!page.cues[1].dismissedHygieneRuleIDs.isEmpty)
        // Without anything to do, the order cannot be reset, and the last section is gone.
        show(isMoved: false, dismissed: 0)
        try await page.wait("Nothing to sort") { page.isEnabled("Sort by Time") == false }
        #expect(page.buttons("Restore 1 Dismissed").isEmpty && !page.describes("Dismissed Warnings"))
    }

    @Test("Add Song is one button without an arrow beside it")
    func addSong() async throws {
        let page = try Page(lines: 1, mode: .detailed), preset = ShowPreset(name: "Sample")
        defer { page.close() }
        page.container.mainContext.insert(preset)
        page.show(PresetThemeLyrics(preset: preset), size: CGSize(width: 500, height: 200))
        try await page.wait("The button") { page.menuFrame("Add Song") != nil }
        let button = try #require(page.menuFrame("Add Song"))
        #expect(button.width <= 44, "\(button)")
    }
}

extension Page {
    /// Where the button of a menu is, measured like the other buttons. Its name comes with a font.
    func menuFrame(_ name: String) -> CGRect? {
        _ = buttons(name)
        func find(in node: NSObject) -> NSObject? {
            if node.ask("accessibilityRole") as? String == NSAccessibility.Role.menuButton.rawValue,
               (node.ask("accessibilityTitle") as? NSAttributedString)?.string == name { return node }
            return (node.ask("accessibilityChildren") as? [NSObject] ?? []).lazy.compactMap(find).first
        }
        let frame: NSRect? = window.contentView.flatMap(find).flatMap { ($0 as AnyObject).accessibilityFrame?() }
        return frame.map(window.convertFromScreen).map {
            CGRect(x: $0.minX, y: window.contentLayoutRect.height - $0.maxY, width: $0.width, height: $0.height)
        }
    }

    /// Presses a checkbox as VoiceOver does it.
    func toggle(_ name: String, _ isDone: () -> Bool) async throws {
        try await wait("A checkbox “\(name)”") { !buttons(name, role: .checkBox).isEmpty }
        _ = buttons(name, role: .checkBox)[0].perform(NSSelectorFromString("accessibilityPerformPress"))
        try await wait("“\(name)” does its work", isDone)
    }
}

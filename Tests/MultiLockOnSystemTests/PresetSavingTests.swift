import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("18g Saving and renaming Show Presets", .serialized, .onScreen)
@MainActor
struct PresetSavingTests {
    /// Presets & Glossary with two presets. The first one is selected and used by the episode of the page.
    private static func page() throws -> (page: Page, first: ShowPreset, second: ShowPreset, job: ExtractionJob) {
        let page = try Page(lines: 1, mode: .detailed), model = page.model
        model.addPreset(name: "Kagari Station")
        model.addPreset(name: "Second Show")
        let presets = model.fetchPresets()
        let first = try #require(presets.first { $0.name == "Kagari Station" }), second = try #require(presets.first { $0.name == "Second Show" })
        let job = try #require(model.fetchJobs().first)
        job.presetUID = first.uid
        job.presetName = first.name
        try page.container.mainContext.save()
        model.selectedPresetUID = first.uid
        model.sidebar = .presetsGlossary
        page.show(PresetsGlossaryPage(), size: CGSize(width: 1_000, height: 3_000))
        return (page, first, second, job)
    }

    private func type(_ text: String, over old: String, on page: Page) async throws {
        let field = try await page.field(old)
        page.window.makeFirstResponder(field)
        let editor = try #require(page.editor)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: (old as NSString).length))
    }

    /// Types into an empty text box, found by its placeholder.
    private func type(_ text: String, into placeholder: String, on page: Page) async throws {
        var box: NSTextField?
        try await page.wait("A text box “\(placeholder)”") {
            box = page.views(NSTextField.self, in: page.window.contentView).first { $0.placeholderString == placeholder }
                ?? page.views(NSTextField.self, in: page.window.contentView).first { $0.placeholderAttributedString?.string == placeholder }
            return box != nil
        }
        page.window.makeFirstResponder(box)
        try #require(page.editor).insertText(text, replacementRange: NSRange(location: 0, length: 0))
    }

    // MARK: Rename

    @Test("The name in the header is saved on Return, when the field loses focus, and by Save Preset", arguments: ["return", "focus", "save"])
    func renameInHeader(_ how: String) async throws {
        let (page, first, _, job) = try Self.page(), drafts = page.model.presetDrafts
        defer { page.close() }
        try await page.wait("Nothing to save") { page.describes("All changes saved") }
        try await type("  Kagari Harbor ", over: "Kagari Station", on: page)
        try await page.wait("The status says so") { drafts.status == .unsaved && page.describes("Unsaved changes") }
        #expect(first.name == "Kagari Station")
        switch how {
        case "return": try #require(page.editor).doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case "focus": page.window.makeFirstResponder(nil)
        default: try await page.press("Save Preset") { first.name == "Kagari Harbor" }
        }
        try await page.wait("The new name is stored") { first.name == "Kagari Harbor" && drafts.status == .saved }
        #expect(job.presetName == "Kagari Harbor", "Jobs show the new name")
        #expect(!page.container.mainContext.hasChanges)
        try await page.wait("The list and the status follow") {
            !page.buttons("Rename Kagari Harbor…").isEmpty && page.describes("All changes saved")
        }
        let undo = try #require(page.window.undoManager)
        undo.undo()
        try await page.wait("One undo brings the old name back everywhere") { first.name == "Kagari Station" && job.presetName == first.name }
        _ = try await page.field("Kagari Station")
    }

    @Test("A blank name is rejected, and the old one comes back")
    func blankName() async throws {
        let (page, first, _, _) = try Self.page()
        defer { page.close() }
        try await type("   ", over: "Kagari Station", on: page)
        try await page.wait("Typed") { page.model.presetDrafts.status == .unsaved }
        page.model.saveShowPreset()
        try await page.wait("The reason") { page.describes("A Show Preset needs a name. “Kagari Station” stays.") }
        #expect(first.name == "Kagari Station" && page.model.presetDrafts.status == .saved)
        _ = try await page.field("Kagari Station")
        #expect(!page.model.renamePreset(" \n", for: first.uid) && first.name == "Kagari Station")
        // A new name from Rename… answers the notice.
        #expect(page.model.renamePreset("Kagari Harbor", for: first.uid))
        _ = try await page.field("Kagari Harbor")
        try await page.wait("The notice is gone") {
            !["Kagari Station", "Kagari Harbor"].contains { page.describes("A Show Preset needs a name. “\($0)” stays.") }
        }
    }

    @Test("Rename… on a row of the list opens a sheet, which stores the name and rejects a blank one")
    func renameAction() async throws {
        let (page, first, second, job) = try Self.page(), model = page.model
        defer { page.close() }
        try await page.press("Rename Second Show…") { model.presetNameRequest?.presetUID == second.uid }
        #expect(model.selectedPresetUID == first.uid, "Rename… does not select the row")
        let request = try #require(model.presetNameRequest)
        model.presetNameRequest = nil
        #expect(request.name == "Second Show")

        page.show(PresetNameSheetView(request: request, undoManager: nil), size: CGSize(width: 400, height: 260))
        try await type(" ", over: "Second Show", on: page)
        try await page.wait("The reason") { page.describes("A Show Preset needs a name.") }
        #expect(second.name == "Second Show")
        try #require(page.editor).insertText("Third Show", replacementRange: NSRange(location: 0, length: 1))
        try await page.wait("The name is good") { !page.describes("A Show Preset needs a name.") }
        try await page.press("Rename") { second.name == "Third Show" }
        #expect(first.name == "Kagari Station" && job.presetName == "Kagari Station", "Only that preset")
    }

    @Test("New Preset… asks for the name and selects the new preset")
    func newPreset() async throws {
        let (page, _, _, _) = try Self.page(), model = page.model
        defer { page.close() }
        try await page.press("New Preset…") { model.presetNameRequest != nil }
        let request = try #require(model.presetNameRequest)
        model.presetNameRequest = nil
        #expect(request.presetUID == nil)
        page.show(PresetNameSheetView(request: request, undoManager: nil), size: CGSize(width: 400, height: 260))
        try await type("Winter Line", over: "New Show Preset", on: page)
        try await page.press("Create") { model.fetchPresets().contains { $0.name == "Winter Line" } }
        #expect(model.fetchPresets().first { $0.name == "Winter Line" }?.uid == model.selectedPresetUID)
    }

    @Test("Jobs that know their preset only by its name keep it, and other jobs stay as they are")
    func namesOfJobs() throws {
        let (page, first, second, job) = try Self.page(), model = page.model
        defer { page.close() }
        let old = ExtractionJob(title: "Old", sourcePath: "", status: .completed, presetName: first.name)
        let other = ExtractionJob(title: "Other", sourcePath: "", status: .completed, presetUID: second.uid, presetName: second.name)
        page.container.mainContext.insert(old)
        page.container.mainContext.insert(other)
        #expect(model.renamePreset("Kagari Harbor", for: first.uid))
        #expect([job, old, other].map(\.presetName) == ["Kagari Harbor", "Kagari Harbor", "Second Show"])
        for job in [job, old] {
            let export = model.jobExportContext(job, preset: model.resolvedPreset(for: job)).options.presetName
            #expect(model.resolvedPreset(for: job)?.uid == first.uid && export == "Kagari Harbor", "Export uses the new name")
        }
    }

    @Test("18i: Importing a cast names a default preset in the header, the list and the pickers, and a name typed before stays")
    func animeNamesPreset() async throws {
        let (page, first, second, job) = try Self.page(), model = page.model
        defer { page.close() }
        func importCast() async throws {
            model.openAnimeCastImport(presetUID: first.uid)
            #expect(model.presetDrafts.status == .saved, "What was typed is stored before the sheet opens")
            model.animeCastImport = nil
            let session = AnimeCastImportSession(presetUID: first.uid, engine: AnimeCastImportEngine { _ in
                Data(#"{"data":{"Media":{"id":7,"title":{"romaji":"Night Harbor"},"characters":{"pageInfo":{"hasNextPage":false},"edges":[{"role":"MAIN","node":{"id":1,"name":{"full":"Aki Sample"}}}]}}}}"#.utf8)
            })
            session.input = "https://anilist.co/anime/7/"
            session.search()
            await session.task?.value
            #expect(model.importAnimeCast(session, undoManager: page.window.undoManager) >= 0 && session.cast != nil)
        }
        #expect(model.renamePreset("New Show Preset 2", for: first.uid))
        _ = try await page.field("New Show Preset 2")
        try await importCast()
        #expect(first.name == "Night Harbor" && job.presetName == "Night Harbor" && second.name == "Second Show")
        _ = try await page.field("Night Harbor")
        try await page.wait("The list and the status follow") {
            !page.buttons("Rename Night Harbor…").isEmpty && page.buttons("Rename New Show Preset 2…").isEmpty && page.describes("All changes saved")
        }
        page.show(AnimeCastImportSheetView(session: AnimeCastImportSession(presetUID: first.uid), undoManager: nil), size: CGSize(width: 700, height: 600))
        try await page.wait("A picker shows the new name") { page.describes("Night Harbor") && !page.describes("New Show Preset 2") }

        // A name that is typed, but not stored yet, is a chosen one.
        page.show(PresetsGlossaryPage(), size: CGSize(width: 1_000, height: 3_000))
        #expect(model.renamePreset("New Show Preset", for: first.uid))
        try await type("Gundam 0079 BD", over: "New Show Preset", on: page)
        try await page.wait("Typed") { model.presetDrafts.status == .unsaved }
        try await importCast()
        #expect(first.name == "Gundam 0079 BD" && job.presetName == "Gundam 0079 BD")
        _ = try await page.field("Gundam 0079 BD")
    }

    // MARK: Nothing gets lost

    @Test("Another preset, another page and a closed window store what was typed", arguments: ["preset", "page", "window"])
    func leaving(_ how: String) async throws {
        let (page, first, second, _) = try Self.page(), model = page.model
        defer { page.close() }
        try await type("Kagari Harbor", over: "Kagari Station", on: page)
        try await type("Ychko", into: "Canonical term…", on: page)
        try await page.wait("Typed") { model.presetDrafts.status == .unsaved }
        switch how {
        case "preset": model.selectedPresetUID = second.uid
        case "page": page.show(Text("Another page"))
        default: page.window.contentView = nil
        }
        try await page.wait("Both are stored") { first.name == "Kagari Harbor" && first.glossaryEntries.map(\.term) == ["Ychko"] }
        #expect(second.name == "Second Show" && second.glossaryEntries.isEmpty && model.presetDrafts.status == .saved)
    }

    @Test("Save Preset stores every field at once, and one undo takes all of it back")
    func savesEverything() async throws {
        let (page, first, _, _) = try Self.page(), model = page.model
        defer { page.close() }
        model.addGlossaryEntry(term: "Yohko", readingOrAlias: "", category: "Name", to: first.uid)
        try await type("Kagari Harbor", over: "Kagari Station", on: page)
        try await type("Yōko", over: "Yohko", on: page)
        try await type("Akari", into: "New character canonical name…", on: page)
        try await page.wait("Typed") { model.presetDrafts.status == .unsaved }
        let before = model.presetDrafts.confirmations
        try await page.press("Save Preset") { model.presetDrafts.confirmations == before + 1 }
        #expect(first.name == "Kagari Harbor" && first.glossaryEntries.map(\.term) == ["Yōko"])
        #expect(first.characterSheet.characters.map(\.canonicalName) == ["Akari"])
        try await page.wait("The button answers") { !page.buttons("Saved").isEmpty }
        try await page.press("Saved") { model.presetDrafts.confirmations == before + 2 }
        #expect(first.characterSheet.characters.count == 1, "Nothing is added twice")
    }

    @Test("A deleted preset takes its edits along, so ⌘Z brings back what was on screen")
    func deleteKeepsEdits() async throws {
        let (page, first, _, _) = try Self.page(), model = page.model, uid = first.uid
        defer { page.close() }
        try await type("Kagari Harbor", over: "Kagari Station", on: page)
        try await page.wait("Typed") { model.presetDrafts.status == .unsaved }
        try await page.press("Delete Show Preset") { !model.fetchPresets().contains { $0.uid == uid } }
        #expect(model.presetDrafts.status == .saved)
        try #require(page.window.undoManager).undo()
        try await page.wait("Back with the new name") { model.fetchPresets().first { $0.uid == uid }?.name == "Kagari Harbor" }
    }

    // MARK: The store on disk

    @Test("Name, fields and Show Glossary are there after the store opens again")
    func reopen() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mls-presets-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func open() throws -> AppModel {
            let container = try ModelContainer(
                for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                configurations: ModelConfiguration(url: folder.appending(path: "test.store"))
            )
            return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: folder)
        }
        var uid = UUID()
        do {
            let model = try open()
            model.addPreset(name: "Kagari Station")
            uid = try #require(model.selectedPresetUID)
            let job = ExtractionJob(title: "Episode 1", sourcePath: "", status: .completed, presetUID: uid, presetName: "Kagari Station")
            model.container.mainContext.insert(job)
            model.addGlossaryEntry(term: "Yohko", readingOrAlias: "ヨーコ", category: "Name", to: uid)
            model.updatePresetSourceLanguage("eng", for: uid)
            model.updatePresetStaffCredits(ShowStaffCredits(translation: "Aki"), for: uid)
            #expect(model.renamePreset("  Kagari Harbor  ", for: uid) && !model.renamePreset("  ", for: uid))
            #expect(!model.container.mainContext.hasChanges)
        }
        let model = try open(), presets = model.fetchPresets(), preset = try #require(presets.first)
        #expect(presets.count == 1 && preset.uid == uid && preset.name == "Kagari Harbor")
        #expect(preset.glossaryEntries.map { [$0.term, $0.readingOrAlias] } == [["Yohko", "ヨーコ"]])
        #expect(preset.sourceLanguage == "eng" && preset.staffCredits.translation == "Aki")
        #expect(model.fetchJobs().map(\.presetName) == ["Kagari Harbor"])
    }
}

extension PresetSavingTests {
    @Test("18n A paste into Reference Lyrics survives Save Preset, switching shows and closing the window",
          arguments: ["save", "switch", "close"])
    func pasteLyrics(_ action: String) async throws {
        let (page, first, second, _) = try Self.page()
        defer { page.close() }
        let slot = ThemeSlot(.op, 1), model = page.model
        let old = "青い列車", pasted = "次の駅で\n\nまた会おう"
        first.series.themes.setLyrics(ThemeLyrics(japaneseLyrics: old), for: slot)
        model.expandedLyricsSlot = slot
        var editor: NSTextView?
        try await page.wait("The Japanese lyrics of OP1") {
            editor = page.views(NSTextView.self, in: page.window.contentView).first { $0.string == old }
            return editor != nil
        }
        let field = try #require(editor)
        page.window.makeFirstResponder(field)
        field.insertText(pasted, replacementRange: NSRange(location: 0, length: (old as NSString).length))
        try await page.wait("The paste is in the draft store") { model.presetDrafts.status == .unsaved }
        switch action {
        case "save": model.saveShowPreset()
        case "switch": model.selectedPresetUID = second.uid
        default: page.window.contentView = nil
        }
        try await page.wait("The paste is stored") {
            first.series.themes[slot]?.japaneseLyrics == pasted && model.presetDrafts.status == .saved
        }
        #expect(second.series.themes[slot] == nil)
    }
}

extension PresetSavingTests {
    @Test("19e Reference Lyrics are as tall as their text, without a scroll view of their own, and collapse again")
    func expandingLyrics() async throws {
        let (page, first, _, _) = try Self.page()
        defer { page.close() }
        let slot = ThemeSlot(.op, 1), model = page.model
        let short = "青い列車", full = (1...90).map { "次の駅でまた会おう \($0)" }.joined(separator: "\n")
        first.series.themes.setLyrics(ThemeLyrics(japaneseLyrics: short), for: slot)
        model.expandedLyricsSlot = slot
        func editor(_ text: String) -> NSTextView? {
            page.views(NSTextView.self, in: page.window.contentView).first { $0.string == text }
        }
        try await page.wait("The short lyrics") { (editor(short)?.frame.height ?? 0) > 0 }
        let box = try #require(editor(short)), low = box.frame.height
        page.window.makeFirstResponder(box)
        box.insertText(full, replacementRange: NSRange(location: 0, length: (short as NSString).length))
        func content() -> CGFloat { box.layoutManager.map { $0.usedRect(for: box.textContainer!).maxY } ?? .infinity }
        try await page.wait("All 90 lines fit") { content() > 90 * 13 && box.frame.height >= content() }
        #expect(box.frame.height > low && box.frame.height < content() + 8)
        // The scroll view around it, if any, belongs to the page.
        #expect(box.enclosingScrollView?.documentView !== box)
        box.insertText(short, replacementRange: NSRange(location: 0, length: (full as NSString).length))
        try await page.wait("The box shrinks") { box.frame.height == low }
        model.expandedLyricsSlot = nil
        try await page.wait("Collapsed") { editor(short) == nil }
        #expect(first.series.themes[slot]?.japaneseLyrics == short)
    }
}

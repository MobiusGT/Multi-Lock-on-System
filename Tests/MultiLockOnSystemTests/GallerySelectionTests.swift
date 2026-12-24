import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 18k: several lines at once in the filmstrip, and the notices of an episode beside the video instead of above it.
@Suite("18k Gallery: selected lines and notices", .serialized, .onScreen)
@MainActor
struct GallerySelectionTests {
    // MARK: - Notices

    struct Place: CustomTestStringConvertible, Sendable {
        let testDescription: String
        /// Without the sidebar and the toolbar.
        let size: CGSize
        let shape: String
    }

    private nonisolated static let small = CGSize(width: 660, height: 508), regular = CGSize(width: 940, height: 708)
    nonisolated static let places = [
        Place(testDescription: "880×560, 16:9", size: small, shape: "16:9"),
        Place(testDescription: "880×560, 4:3", size: small, shape: "4:3"),
        Place(testDescription: "1160×760, 16:9", size: regular, shape: "16:9"),
        Place(testDescription: "1160×760, 4:3", size: regular, shape: "4:3"),
    ]

    /// Line 1 has everything a line can have, line 2 is a karaoke line without transcripts, and lines 4 and 5 say the same.
    private func page(_ place: Place, isLocked: Bool = true) async throws -> Page {
        let page = try Page(lines: 5, mode: .detailed), full = page.cues[0]
        (full.editedText, full.cueLocks, full.isVerified) = ("Akari-san ,  wait for me!!", isLocked ? [.text] : [], isLocked)
        if isLocked { full.zoneRaw = "top" }
        full.flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue
        (full.sttOriginal, full.sttRomanized, full.sttEnglish) = (
            "灯さん、門が閉まる前に待って！", "Akari-san, mon ga shimaru mae ni matte!", "Akari, wait for me before the gate closes!"
        )
        page.cues[1].editedText = "Hoshi o tsukamu yume no naka e"
        page.cues[1].song = SongTag(section: .op, isKaraoke: true)
        page.cues[1].isSignMarked = false
        page.cues[2].editedText = "Two  spaces"
        for cue in page.cues[3...] {
            cue.editedText = "The key is under the lamp."
            cue.sttOriginal = "鍵は"
        }
        // Without an audio transcript, the list would leave the karaoke line out.
        page.cues[1].sttOriginal = "星"
        page.model.fetchJob(uid: full.jobUID)?.displayAspectRatio = place.shape
        try page.container.mainContext.save()
        page.model.selectedCueUID = full.uid
        page.model.sttCompareViewMode = .gallery
        page.window.setContentSize(place.size)
        page.show(STTComparePage(), size: place.size)
        try await page.wait("The notice") { !page.buttons("Combine Near-Duplicates").isEmpty }
        try await page.settle()
        return page
    }

    /// Nothing scrolls, and every button of the line and of the notice is whole and inside the window.
    private func check(_ page: Page, _ place: Place, _ names: [String], _ comment: Comment) throws {
        let over = page.overflows().map { "\($0.documentView?.frame.size ?? .zero) in \($0.contentView.bounds.size)" }
        #expect(over.isEmpty, "\(comment): \(over)")
        for name in names + ["Show Cues", "Combine Near-Duplicates", "Mark as Sign", "Opening", "Ending", "Karaoke", "Combine with Next"] {
            let frames = page.frames(name)
            #expect(!frames.isEmpty, "\(comment): \(name)")
            #expect(frames.allSatisfy { CGRect(origin: .zero, size: place.size).contains($0) && $0.height > 8 }, "\(comment): \(name) at \(frames)")
        }
    }

    @Test("The notice is below the text and transcripts of a line and above its buttons, and nothing is cut off", arguments: places, [true, false])
    func placesNotice(_ place: Place, isLocked: Bool) async throws {
        let page = try await page(place, isLocked: isLocked)
        defer { page.close() }
        try check(page, place, ["Fix", "Dismiss warning", "Copy to Editor", "Delete line 1"], "full line")
        let notice = try #require(page.frames("Combine Near-Duplicates").first), video = try #require(page.frame(describedAs: "This source has no video to play."))
        let fix = try #require(page.frames("Fix").first), tags = try #require(page.frames("Mark as Sign").first)
        let copy = try #require(page.frames("Copy to Editor").first)
        #expect(notice.minX > video.maxX, "Beside the video, not above it: \(notice)")
        #expect(notice.minY > fix.maxY && notice.maxY < tags.minY, "\(notice) between \(fix) and \(tags)")
        // At a large size the transcripts are under the video.
        if copy.maxX > fix.minX { #expect(notice.minY > copy.maxY, "\(notice) below \(copy)") }

        page.model.goToCue(page.cues[1].uid)
        _ = try await page.field("Hoshi o tsukamu yume no naka e")
        try await page.settle()
        try check(page, place, ["Delete line 2"], "karaoke line")
        #expect(page.frames("Combine Near-Duplicates").first == notice, "In the same place for every line")
    }

    @Test("Several notices take one row. The button beside the first one brings out the others and never pushes a button away")
    func collapsesNotices() async throws {
        let place = Self.places[0], page = try await page(place), job = page.cues[0].jobUID
        defer { page.close() }
        page.model.seasonThemeNotices[job] = SeasonThemeNotice(
            songs: [.init(label: "OP1", source: "Ep 1", startMs: 102_000)], skippedLocked: 0, before: [:], after: [:]
        )
        try await page.wait("One more notice") { !page.buttons("Show All Notices").isEmpty }
        try await page.settle()
        try check(page, place, ["Fix", "Copy to Editor", "Delete line 1", "Show All Notices"], "closed")
        #expect(page.buttons("Undo").isEmpty)

        let trash = page.frames("Delete line 1")
        try await page.press("Show All Notices") { !page.buttons("Undo").isEmpty }
        try await page.settle()
        #expect(page.frames("Delete line 1") == trash && page.frames("Combine Near-Duplicates").count == 1)
        let undo = try #require(page.frames("Undo").first), tags = try #require(page.frames("Mark as Sign").first)
        #expect(undo.maxY < tags.minY)
        try await page.press("Dismiss") { page.model.seasonThemeNotices[job] == nil }
        try await page.wait("One notice is left") { page.buttons("Show Fewer Notices").isEmpty && page.buttons("Show All Notices").isEmpty }
    }

    @Test("The buttons of the notice filter the filmstrip and combine the near-duplicates in one undo step")
    func usesNotice() async throws {
        let page = try await page(Self.places[2], isLocked: false)
        defer { page.close() }
        let uids = page.cues.map(\.uid), stored = { page.model.fetchCues().map(\.uid) }, listed = page.model.sttCompareRows
        try await page.press("Show Cues") { page.model.sttCompareRows == [uids[3], uids[4]] }
        try await page.press("Show All") { page.model.sttCompareRows == listed }
        try await page.press("Combine Near-Duplicates") { stored() == Array(uids.dropLast()) }
        try await page.wait("The notice is gone") { page.buttons("Combine Near-Duplicates").isEmpty }
        page.window.undoManager?.undo()
        #expect(stored() == uids)
    }

    // MARK: - Selection

    /// A click on a picture of the filmstrip with keys held.
    private func click(_ line: Int, _ keys: NSEvent.ModifierFlags = [], in page: Page) async throws {
        STTCompareGallery.heldKeys = { keys }
        defer { STTCompareGallery.heldKeys = { NSEvent.modifierFlags } }
        let cue = page.cues[line]
        try await page.press("Line \(cue.index): \(cue.editedText)") { true }
    }

    /// The gallery with ten lines.
    private func gallery() async throws -> Page {
        let page = try Page(lines: 10, mode: .detailed)
        page.model.sttCompareViewMode = .gallery
        page.model.selectedCueUID = page.cues[0].uid
        _ = try await page.field("Line 1")
        QuietKeys.shared.cover(page.window)
        page.window.makeFirstResponder(nil)
        return page
    }

    @Test("The filmstrip selects as Finder does: a click one line, ⇧ every line up to it, ⌘ one more or less, and Esc one again")
    func selectsLines() async throws {
        let page = try await gallery(), model = page.model, uids = page.cues.map(\.uid)
        defer { page.close() }
        try await click(1, in: page)
        #expect(model.selectedCueUID == uids[1] && model.lineSelection.ids.isEmpty)
        try await click(4, .shift, in: page)
        #expect(model.lineSelection.ids == Set(uids[1...4]) && model.selectedCueUID == uids[1], "⇧ leaves the line in view")
        try await page.wait("The bar counts them") { page.describes("4 lines selected") }
        try await click(2, .shift, in: page)
        #expect(model.lineSelection.ids == Set(uids[1...2]))
        try await click(6, .command, in: page)
        #expect(model.lineSelection.ids == [uids[1], uids[2], uids[6]] && model.selectedCueUID == uids[6])
        try await click(2, .command, in: page)
        #expect(model.lineSelection.ids.contains(uids[1]) && !model.lineSelection.ids.contains(uids[2]))

        let before = QuietKeys.shared.caught
        page.press(.escape)
        #expect(model.lineSelection.ids.isEmpty && QuietKeys.shared.caught == before, "Esc ends the selection without a beep")
        try await page.wait("The bar is gone") { page.buttons("Clear Selection").isEmpty }
        try await click(0, in: page)
        try await click(3, .shift, in: page)
        try await page.press("Clear Selection") { model.lineSelection.ids.isEmpty }
        try await click(3, .shift, in: page)
        try await click(5, in: page)
        #expect(model.lineSelection.ids.isEmpty && model.selectedCueUID == uids[5], "A plain click starts over")
    }

    @Test("The bar tags all selected lines in one undo step each, and leaves locked ones alone")
    func tagsSelection() async throws {
        let page = try await gallery(), undo = try #require(page.window.undoManager)
        defer { page.close() }
        page.cues[2].cueLocks = [.text]
        try await click(1, in: page)
        try await click(4, .shift, in: page)
        let open = [1, 3, 4].map { page.cues[$0] }, before = page.cues.map(CueEditState.init)
        // The bar comes before the buttons of the line in view, where Sign is called Mark as Sign.
        for (name, isOn) in [
            ("Opening", { $0.song.section == .op }), ("Ending", { $0.song.section == .ed }), ("Karaoke", { $0.song.isKaraoke }),
            ("Sign", { $0.isTaggedSign }),
        ] as [(String, (SubtitleCue) -> Bool)] {
            try await page.press(name) { open.allSatisfy(isOn) }
            #expect(page.cues.count(where: isOn) == 3, "\(name): the locked line and the others stay as they are")
            #expect(page.describes("1 locked line skipped"))
            undo.undo()
            #expect(page.cues.map(CueEditState.init) == before && !undo.canUndo, "\(name): one undo")
            try await page.wait("The tag is off again") { !page.buttons(name).isEmpty }
        }
        #expect(page.model.lineSelection.ids.count == 4, "They stay selected")
    }

    @Test("Trash and Combine Selected in the bar are one undo step each. Locked lines stay, and the next line comes into view")
    func removesSelection() async throws {
        let page = try await gallery(), model = page.model, undo = try #require(page.window.undoManager)
        defer { page.close() }
        let uids = page.cues.map(\.uid), stored = { model.fetchCues().map(\.uid) }, before = page.cues.map(CueEditState.init)
        page.cues[2].cueLocks = [.timing]
        try await click(1, in: page)
        try await click(4, .shift, in: page)
        try await page.press("Delete Selected Lines") { stored() == [uids[0], uids[2]] + Array(uids[5...]) }
        #expect(model.lastBatchSkippedLockedCount == 1 && model.lineSelection.ids.isEmpty && model.selectedCueUID == uids[5])
        #expect(undo.undoActionName == "Delete Lines")
        undo.undo()
        #expect(stored() == uids && !undo.canUndo && model.selectedCueUID == uids[1])

        page.cues[2].cueLocks = []
        try await page.wait("The filmstrip has them again") { !page.buttons("Line 2: Line 2").isEmpty }
        // The last lines of the list: the one before them comes into view.
        try await click(8, in: page)
        try await click(9, .shift, in: page)
        try await page.press("Delete Selected Lines") { stored() == Array(uids[..<8]) }
        #expect(model.selectedCueUID == uids[7])
        undo.undo()

        try await page.wait("The filmstrip has them again") { !page.buttons("Line 10: Line 10").isEmpty }
        try await click(3, in: page)
        try await click(5, .shift, in: page)
        try await page.press("Combine Selected") { stored() == Array(uids[...3]) + Array(uids[6...]) }
        #expect(model.fetchCue(uid: uids[3])?.endMs == before[5].record.endMs)
        undo.undo()
        #expect(model.fetchCues().map(CueEditState.init) == before && !undo.canUndo)

        // The undo put back new objects for the deleted lines.
        for uid in uids[..<2] { model.fetchCue(uid: uid)?.cueLocks = [.text] }
        try await click(0, in: page)
        try await click(1, .shift, in: page)
        try await page.wait("Nothing to delete in the bar") { page.isEnabled("Delete Selected Lines") == false }
        #expect(model.deleteCues([uids[0], uids[1]], undoManager: undo) == LineTagResult(skippedLocked: 2))
        #expect(stored() == uids && !undo.canUndo, "Nothing to delete is no undo step")
    }
}

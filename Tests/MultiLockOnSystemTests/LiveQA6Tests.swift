import AppKit
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@MainActor
@Suite("20n-QA6 Flagged Review", .serialized, .onScreen)
struct LiveQA6Tests {
    private let finding = "Possible Misspelling: “Lne”"
    private let engine = "mobiusNT/gemma-4-31B-it-uncensored-heretic-extra"

    private func review(_ count: Int = 4, selected: Int = 1, disagreement: Bool = false) async throws -> Page {
        let page = try Page(lines: count, mode: .detailed)
        for cue in page.cues { cue.flagReasonsRaw = finding }
        let cue = page.cues[selected]
        if disagreement {
            cue.flagReasonsRaw = CueFlagReason.ocrMismatch.rawValue
            cue.engineBText = "Second reading"
            cue.wasEscalated = true
            cue.escalatedByModel = engine
        }
        try page.container.mainContext.save()
        page.model.sidebar = .flaggedReview
        page.model.reviewFilter = .flaggedOnly
        page.model.selectedCueUID = cue.uid
        page.show(FlaggedReviewPage(), size: CGSize(width: 1_040, height: 1_280))
        try await page.wait("Flagged Review shows the episode") {
            page.model.flaggedReviewRows.count == count && !page.buttons("Approve Text").isEmpty
        }
        return page
    }

    @Test("An OCR-only cue keeps focus, caret and selection across its first keystroke and a pause")
    func typing() async throws {
        let page = try await review(), cue = page.cues[1]
        defer { page.close() }
        page.press(.enter)
        try await page.wait("The editor has focus") { page.editor?.string == cue.editedText }
        let editor = try #require(page.editor)
        editor.insertText("x", replacementRange: NSRange(location: 2, length: 0))
        try await page.wait("Only three cues are still open") { !page.buttons("Clear Resolved (1)").isEmpty }
        #expect(!cue.isFlagged && cue.editedText == "Lixne 2")
        #expect(page.editor === editor && editor.selectedRange().location == 3)
        #expect(page.model.selectedCueUID == cue.uid && page.model.flaggedReviewRows == page.cues.map(\.uid))
        editor.insertText("y", replacementRange: editor.selectedRange())
        try await page.wait("Typing continues at the same place") { cue.editedText == "Lixyne 2" }
    }

    @Test("Approve several, narrow the search, then clear resolved cues and advance past both")
    func clear() async throws {
        let page = try await review(), model = page.model, ids = page.cues.map(\.uid)
        defer { page.close() }
        #expect(page.buttons("Clear Resolved (1)").isEmpty)
        try await page.press("Approve Text") { !page.buttons("Clear Resolved (1)").isEmpty }
        model.selectedCueUID = ids[2]
        try await page.press("Approve Text") { !page.buttons("Clear Resolved (2)").isEmpty }
        #expect(model.flaggedReviewRows == ids)
        model.searchText = "Line 2"
        try await page.wait("Search also filters resolved cues") {
            model.flaggedReviewRows == [ids[1]] && !page.buttons("Clear Resolved (1)").isEmpty
        }
        model.searchText = ""
        try await page.wait("Both resolved cues return") { model.flaggedReviewRows == ids }
        try await page.press("Clear Resolved (2)") { model.flaggedReviewRows == [ids[0], ids[3]] }
        #expect(model.selectedCueUID == ids[3])
        #expect(page.cues[1].userApprovedText && page.cues[2].userApprovedText)
    }

    @Test("A different episode starts with no retained cues")
    func episodes() async throws {
        let page = try await review(), model = page.model, ids = page.cues.map(\.uid)
        defer { page.close() }
        try await page.press("Approve Text") { !page.buttons("Clear Resolved (1)").isEmpty }
        let original = model.selectedJobUID
        let job = ExtractionJob(title: "Another episode", sourcePath: "", status: .completed)
        let other = SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 0, endMs: 800,
            engineAText: "New cue", engineBText: "", editedText: "New cue", flagReasons: [finding]
        )
        page.container.mainContext.insert(job)
        page.container.mainContext.insert(other)
        try page.container.mainContext.save()
        model.selectedJobUID = job.uid
        try await page.wait("The new episode selects its own cue") {
            model.flaggedReviewRows == [other.uid] && model.selectedCueUID == other.uid
        }
        model.selectedJobUID = original
        try await page.wait("Only the three open cues return") {
            model.flaggedReviewRows == [ids[0], ids[2], ids[3]]
        }
    }

    @Test("Verify a resolved cue next to another resolved cue, undo and redo", arguments: [1, 3])
    func verify(place: Int) async throws {
        let page = try await review(selected: place), model = page.model, ids = page.cues.map(\.uid)
        defer { page.close() }
        for i in [place, 2] { model.toggleCueTextApproval(uid: ids[i]) }
        try await page.wait("Both are resolved") { !page.buttons("Clear Resolved (2)").isEmpty }
        let undo = try #require(page.window.undoManager)
        try await page.press("Verify & Next") { model.flaggedReviewRows == ids.filter { $0 != ids[place] } }
        #expect(model.selectedCueUID == ids[2])
        undo.undo()
        try await page.wait("Undo brings the resolved cue back selected") {
            model.flaggedReviewRows == ids && model.selectedCueUID == ids[place]
        }
        #expect(!page.cues[place].isFlagged && page.cues[place].userApprovedText)
        undo.redo()
        try await page.wait("Redo selects its neighbor") { model.flaggedReviewRows.count == 3 && model.selectedCueUID == ids[2] }
    }

    @Test("Noise and deletion remove a resolved cue immediately", arguments: ["Noise", "Delete"])
    func remove(action: String) async throws {
        let page = try await review(), ids = page.cues.map(\.uid)
        defer { page.close() }
        try await page.press("Approve Text") { !page.buttons("Clear Resolved (1)").isEmpty }
        try await page.press(action) { page.model.flaggedReviewRows == [ids[0], ids[2], ids[3]] }
        #expect(page.model.selectedCueUID == ids[2])
    }

    @Test("A change of filter or quick filter releases kept cues", arguments: [true, false])
    func filters(chip: Bool) async throws {
        let page = try await review(), model = page.model, ids = page.cues.map(\.uid)
        defer { page.close() }
        try await page.press("Approve Text") { !page.buttons("Clear Resolved (1)").isEmpty }
        if chip {
            try await page.press("Unapproved 3") { model.flaggedReviewRows.count == 3 }
        } else {
            model.reviewFilter = .allCues
            try await page.wait("All Cues") { page.buttons("Clear Resolved (1)").isEmpty }
            model.reviewFilter = .flaggedOnly
        }
        try await page.wait("Resolved cue is out of the list") { model.flaggedReviewRows == [ids[0], ids[2], ids[3]] }
        #expect(model.selectedCueUID == ids[2])
    }

    @Test("One click chooses either reading, including the current text, in one undo step", arguments: [true, false])
    func pick(second: Bool) async throws {
        let page = try await review(disagreement: true), cue = page.cues[1]
        defer { page.close() }
        let undo = try #require(page.window.undoManager)
        let first = page.model.engines.configuration.stage1Engine.title
        #expect(!page.buttons(engine).isEmpty)
        let before = CueEditState(cue)
        try await page.press(second ? "Use Gemma 4" : "Use \(first)") {
            !page.buttons("Clear Resolved (1)").isEmpty
        }
        #expect(cue.editedText == (second ? "Second reading" : "Line 2"))
        #expect(cue.userModifiedText && !cue.isFlagged && !cue.isVerified)
        #expect(page.model.flaggedReviewRows == page.cues.map(\.uid) && page.model.selectedCueUID == cue.uid)
        undo.undo()
        try await page.wait("One undo restores the mismatch and original text") { CueEditState(cue) == before }
        #expect(!undo.canUndo)
        undo.redo()
        #expect(!cue.isFlagged && cue.userModifiedText)
    }

    @Test("Picker enforces text locks and keeps unrelated flags")
    func locked() async throws {
        let page = try await review(disagreement: true), cue = page.cues[1]
        defer { page.close() }
        cue.cueLocks = .text
        try await page.wait("Picker is disabled") { page.isEnabled("Use Gemma 4") == false }
        let undo = try #require(page.window.undoManager)
        #expect(!page.model.adoptOCRText(cue.engineBText, for: cue.uid, undoManager: undo))
        #expect(!undo.canUndo && cue.editedText == cue.engineAText)
        cue.cueLocks = .startTime
        cue.flagReasonsRaw += "|Dual Speaker"
        try await page.wait("Timing lock permits text edits") { page.isEnabled("Use Gemma 4") == true }
        try await page.press("Use Gemma 4") { cue.userModifiedText }
        #expect(cue.flagReasons == ["Dual Speaker"] && cue.isFlagged)
    }

    @Test("A name replacement keeps only the cues that were in the search results")
    func replaceNames() async throws {
        let page = try await review(), model = page.model, cue = page.cues[1]
        defer { page.close() }
        model.searchText = "Line 2"
        try await page.wait("Only the second cue is visible") { model.flaggedReviewRows == [cue.uid] }
        let result = model.replaceAllInJob(jobUID: cue.jobUID, query: "Line", replacement: "Rin")
        #expect(result.cuesModified == 4)
        // The original OCR reading still matches the search.
        try await page.wait("Only the visible match is kept") { !page.buttons("Clear Resolved (1)").isEmpty }
        model.searchText = ""
        try await page.settle()
        #expect(model.flaggedReviewRows == [cue.uid])
        try await page.press("Clear Resolved (1)") { model.flaggedReviewRows.isEmpty }
        #expect(model.selectedCueUID == nil)
    }

    @Test("Accepting a QA suggestion removes the QA flag without moving the cue")
    func suggestion() async throws {
        let page = try await review(), cue = page.cues[1]
        defer { page.close() }
        cue.qaSuggestion = "Revised subtitle"
        cue.flagReasonsRaw = CueFlagReason.translationQA.rawValue
        try await page.press("Accept Revision") { !page.buttons("Clear Resolved (1)").isEmpty }
        #expect(cue.editedText == "Revised subtitle" && !cue.isFlagged)
        #expect(page.model.selectedCueUID == cue.uid && page.model.flaggedReviewRows == page.cues.map(\.uid))
    }

    @Test("Only Flagged Review opts into retention. Counts exclude resolved cues")
    func projections() throws {
        let page = try Page(lines: 4, mode: .compact)
        defer { page.close() }
        let flags = CueReviewIndex(keepsEdits: true), sub = CueReviewIndex(followsListOrder: true)
        let cues = page.cues
        for cue in cues { cue.flagReasonsRaw = finding }
        func rebuild() {
            flags.rebuild(cues)
            flags.refresh(filter: .flaggedOnly, search: "", chip: nil)
            sub.rebuild(cues)
            sub.refresh(filter: nil, search: "", chip: .unapproved)
        }
        rebuild()
        cues[1].userApprovedText = true
        cues[1].userApprovedTiming = true
        cues[2].isKaraoke = true
        cues[3].flagReasonsRaw = ""
        rebuild()
        #expect(flags.buckets[.flaggedOnly] == 1 && flags.counts[.unapproved] == 1)
        #expect(flags.resolved == [cues[1].uid, cues[2].uid])
        #expect(flags.visible == Array(cues.prefix(3)))
        #expect(sub.resolved.isEmpty && sub.visible == [cues[0], cues[2], cues[3]])
    }
}

import AppKit
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@MainActor
@Suite("20n-QA7 Names for misread words", .serialized, .onScreen)
struct LiveQA7Tests {
    private func page(_ texts: [String], names: [String] = ["Youko Hakuhouin"], prepare: ([SubtitleCue]) -> Void = { _ in }) throws -> (page: Page, preset: ShowPreset) {
        let page = try Page(lines: texts.count, mode: .detailed), model = page.model
        let job = try #require(model.fetchJobs().first), preset = ShowPreset(name: "Show", glossaryEntries: names.map { ShowGlossaryEntry(term: $0) })
        page.container.mainContext.insert(preset)
        (job.presetUID, job.presetName) = (preset.uid, preset.name)
        for (cue, text) in zip(page.cues, texts) { (cue.engineAText, cue.engineBText, cue.editedText, cue.stage2Confidence) = (text, "", text, 0.99) }
        prepare(page.cues)
        try page.container.mainContext.save()
        return (page, preset)
    }

    private func open(_ page: Page, _ place: Int) async throws {
        page.model.sidebar = .flaggedReview
        page.model.reviewFilter = .flaggedOnly
        page.model.selectedCueUID = page.cues[place].uid
        page.show(FlaggedReviewPage(), size: CGSize(width: 1_040, height: 1_280))
        try await page.wait("Flagged Review shows the cue") { page.model.selectedCueUID == page.cues[place].uid && !page.buttons("Verify & Next").isEmpty }
        try await page.settle()
    }

    private static let words = ["Wait for the train.", "She is waiting at the gate.", "We have to go home now."]

    @Test("A name suggestion flags a cue on its own, unless its text is settled, it is sung or it is noise. No text changes")
    func flags() throws {
        let texts = ["Where is YEHKO?", "Y ohko-san, wait for me!", "Hakuhoin is here.", "Yehko one", "Yehko two", "Yehko three", "Yehko four", "Yehko five", "Tensa ran."] + Self.words
        let (page, _) = try page(texts) {
            $0[3].userApprovedText = true
            $0[4].userModifiedText = true
            $0[5].cueLocks = .text
            $0[6].song = SongTag(section: .op, isKaraoke: true)
            $0[7].isNoise = true
        }
        defer { page.close() }
        let job = page.cues[0].jobUID
        page.model.checkOCRText(for: job)
        func reasons(_ place: Int) -> [String] { page.cues[place].flagReasons }
        #expect(reasons(0) == ["Possible Misspelling: “YEHKO”"] && reasons(1) == ["Possible Misspelling: “Y ohko”"] && reasons(2) == ["Possible Misspelling: “Hakuhoin”"])
        #expect((3...7).allSatisfy { reasons($0).isEmpty } && page.cues[0].isFlagged && page.cues[0].textConfidence < 0.88)
        #expect(page.cues.map(\.editedText) == texts)
        #expect(page.model.misreadNames(in: page.cues[1]).map(\.word.text) == ["Y ohko"])
        #expect([3, 6, 7, 8].allSatisfy { page.model.misreadNames(in: page.cues[$0]).isEmpty })
    }

    @Test("Stage 3 leaves these names as they are, and still corrects the ones it did before")
    func cleanup() throws {
        let texts = ["Yehko, wait!", "Yehke, wait!", "Yohke, wait!", "Y ohko, wait!", "Y chko, wait!", "Hakuhoin, wait!", "Ychko, wait!"] + Self.words
        let (page, _) = try page(texts)
        defer { page.close() }
        page.model.runStage3Cleanup(for: page.cues[0].jobUID)
        #expect(page.cues.map(\.editedText) == texts.map { $0.replacing("Ychko", with: "Youko") })
        #expect(page.cues.map(\.isFlagged) == Array(repeating: true, count: 6) + [false, false, false, false], "\(page.cues.map(\.flagReasonsRaw))")
    }

    @Test("Replace with “Youko” comes before Add to Show Glossary, settles the cue in one step and keeps it as Resolved")
    func replaceOne() async throws {
        let (page, preset) = try page(["Yehko-san, wait!", "Y ohko-san's lamp."] + Self.words), model = page.model
        defer { page.close() }
        model.runStage3Cleanup(for: page.cues[0].jobUID)
        try await open(page, 0)
        #expect(!page.buttons("Replace with “Youko”").isEmpty && !page.buttons("Add “Yehko” to Show Glossary").isEmpty)
        #expect(page.buttons("Replace All “Yehko” (1 line)").isEmpty)
        let undo = try #require(page.window.undoManager), before = CueEditState(page.cues[0]), rows = model.flaggedReviewRows
        undo.removeAllActions()
        try await page.press("Replace with “Youko”") { !page.buttons("Clear Resolved (1)").isEmpty }
        #expect(page.cues[0].editedText == "Youko-san, wait!" && !page.cues[0].isFlagged && page.cues[0].userModifiedText)
        #expect(model.flaggedReviewRows == rows && model.selectedCueUID == page.cues[0].uid)
        #expect(preset.glossaryEntries.map(\.term) == ["Youko Hakuhouin"])
        undo.undo()
        try await page.wait("One undo brings the cue back") { CueEditState(page.cues[0]) == before }
        #expect(!undo.canUndo)

        model.selectedCueUID = page.cues[1].uid
        try await page.wait("The split name has no half to add") {
            !page.buttons("Replace with “Youko”").isEmpty && page.buttons("Add “Yehko” to Show Glossary").isEmpty && page.buttons("Add “ohko” to Show Glossary").isEmpty
        }
        try await page.press("Replace with “Youko”") { page.cues[1].editedText == "Youko-san's lamp." }
    }

    @Test("Replace All changes every open line in one step, says how many are locked, and undo restores all")
    func replaceAll() async throws {
        let texts = [#"{\i1}Yehko{\i0}'s here."#, "Yehko and Yehko", "Yehko, stay!", "YEHKO!", "yehkora", "Yehke!", "Yehko in the song"] + Self.words
        let (page, _) = try page(texts) {
            $0[2].cueLocks = .text
            $0[6].song = SongTag(section: .op, isKaraoke: true)
        }
        defer { page.close() }
        let model = page.model, job = page.cues[0].jobUID
        model.checkOCRText(for: job)
        try page.container.mainContext.save()
        try await open(page, 0)
        let undo = try #require(page.window.undoManager), before = page.cues.map(CueEditState.init), rows = model.flaggedReviewRows
        undo.removeAllActions()
        #expect(model.misspellingCount(of: "Yehko", in: job).lines == 2)
        try await page.press("Replace All “Yehko” (2 lines)") { !page.buttons("Clear Resolved (2)").isEmpty }
        #expect(page.cues.map(\.editedText) == [#"{\i1}Youko{\i0}'s here."#, "Youko and Youko"] + texts.dropFirst(2))
        #expect(model.lastBatchSkippedLockedCount == 1 && model.flaggedReviewRows == rows)
        #expect(undo.undoActionName == "Replace All “Yehko”")
        undo.undo()
        #expect(page.cues.map(CueEditState.init) == before && !undo.canUndo)
        undo.redo()
        #expect(page.cues[1].editedText == "Youko and Youko")
    }

    @Test("A locked cue cannot be replaced, and an approved one gets no suggestion")
    func locked() async throws {
        let (page, _) = try page(["Yehko one", "Zorvath two"] + Self.words) {
            $0[0].cueLocks = .text
            $0[0].flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue
        }
        defer { page.close() }
        try await open(page, 0)
        #expect(page.isEnabled("Replace with “Youko”") == false)
        let undo = try #require(page.window.undoManager)
        undo.removeAllActions()
        let result = page.model.replaceMisspelling("Yehko", with: "Youko", in: page.cues[0].jobUID, undoManager: undo)
        #expect(result == LineTagResult(changed: 0, skippedLocked: 1) && !undo.canUndo && page.cues[0].editedText == "Yehko one")
        page.cues[0].userApprovedText = true
        try await page.wait("No suggestion") { page.buttons("Replace with “Youko”").isEmpty }
    }

    @Test("The second line of two speakers counts and changes too")
    func secondSpeaker() throws {
        let (page, _) = try page(["Wait for me.", "Yehko is here."] + Self.words) { ($0[0].isDualSpeaker, $0[0].secondaryText) = (true, "Y ohko! Yehko!") }
        defer { page.close() }
        let model = page.model, cue = page.cues[0]
        model.checkOCRText(for: cue.jobUID)
        #expect(cue.isFlagged && model.misreadNames(in: cue).map(\.word.text) == ["Y ohko", "Yehko"])
        #expect(model.misspellingCount(of: "Yehko", in: cue.jobUID).lines == 2)
        #expect(model.replaceMisspelling("Yehko", with: "Youko", in: cue.jobUID).changed == 2 && cue.secondaryText == "Y ohko! Youko!")
    }

    @Test("Keep Both ends the suggestion, and the flag that only the name raised")
    func keepBoth() throws {
        // macOS knows `Yoko`, so nothing but the name speaks against it.
        let (page, preset) = try page(["Yoko is here."] + Self.words), model = page.model, cue = page.cues[0]
        defer { page.close() }
        model.checkOCRText(for: cue.jobUID)
        let conflict = try #require(model.nameConflicts(in: cue.jobUID).first)
        #expect(cue.flagReasons == ["Possible Misspelling: “Yoko”"] && model.misreadNames(in: cue).count == 1)
        model.settleName(conflict, as: .both, for: preset.uid, undoManager: nil)
        #expect(model.misreadNames(in: cue).isEmpty && !cue.isFlagged && cue.editedText == "Yoko is here.")
        model.checkOCRText(for: cue.jobUID)
        #expect(!cue.isFlagged)
    }

    @Test("The menu of Sub Review offers the same names, also for half of a split one")
    func menu() async throws {
        let (page, _) = try page(["Y ohko-san's lamp.", "Y ohko, wait!", "Yehko is here.", "Youre here."] + Self.words), model = page.model
        defer { page.close() }
        let index = SpellcheckIndex(), undo = UndoManager()
        await index.refresh(page.cues, model: model)
        func menu(_ place: Int) throws -> NSMenu {
            let cue = page.cues[place], squiggle = try #require(index.squiggles(of: cue).first { $0.isSpelling })
            return try #require(SquiggleMenu(cue: cue, spelling: index, model: model, undoManager: undo, text: cue.editedText) {
                model.correctLine($0, uid: cue.uid, name: $1, undoManager: undo)
            }.menu(for: squiggle))
        }
        let split = try menu(0), titles = split.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(titles == ["Youko (Glossary)", "Replace All “Y ohko” (2 lines)"])
        split.performActionForItem(at: 0)
        #expect(page.cues[0].editedText == "Youko-san's lamp." && page.cues[1].editedText == "Y ohko, wait!")
        #expect(try menu(2).items.first?.title == "Youko (Glossary)")
        #expect(try menu(3).items.allSatisfy { !$0.title.contains("Glossary)") }, "Youre is no name")
        // The same names as in Flagged Review.
        for place in 1...3 {
            let names = model.misreadNames(in: page.cues[place]).first?.names.map(\.title) ?? []
            #expect(try menu(place).items.map(\.title).filter { $0.hasSuffix("(Glossary)") } == names)
        }
    }
}

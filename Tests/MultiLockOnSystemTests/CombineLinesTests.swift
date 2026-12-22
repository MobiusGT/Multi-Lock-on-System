import AppKit
import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

/// A folder that is deleted when its test ends.
private final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: "MLS-Tests-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: url) }
}

@Suite("Combine Lines and Stage 2 noise", .serialized)
@MainActor
struct CombineLinesTests {
    private let model: AppModel
    private let assets = TemporaryFolder()
    private let job = ExtractionJob(title: "Episode", sourcePath: "", status: .completed)

    init() throws {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: assets.url)
        model.container.mainContext.insert(job)
    }

    private var cues: [SubtitleCue] { model.fetchCues(for: job.uid) }
    private var states: [CueEditState] { cues.map(CueEditState.init) }
    private var texts: [String] { cues.map(\.editedText) }

    /// Adds consecutive cues of 400 ms that Stage 1 has read.
    @discardableResult
    private func insert(_ texts: [String], gap: Int = 0) throws -> [SubtitleCue] {
        for (index, text) in texts.enumerated() {
            let start = 1_000 + index * (400 + gap)
            model.container.mainContext.insert(SubtitleCue(
                jobUID: job.uid, index: index + 1, startMs: start, endMs: start + 400, engineAText: text, engineBText: "", editedText: text
            ))
        }
        try model.container.mainContext.save()
        return cues
    }

    private func read(_ cues: [SubtitleCue], as texts: [String]) -> [CachedStage2Cue] {
        zip(cues, texts).map { CachedStage2Cue(id: $0.uid.uuidString, text: $1) }
    }

    /// Runs one action the way a button does. One ⌘Z must take it back and ⇧⌘Z must repeat it.
    private func checkUndo<State: Equatable>(_ name: String, _ state: () -> State, action: (UndoManager) -> Void) {
        let undo = UndoManager(), before = state()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        action(undo)
        undo.endUndoGrouping()
        let after = state(), changed = after != before
        #expect(changed && undo.undoActionName == name)
        undo.undo()
        let restored = state() == before
        #expect(restored && !undo.canUndo)
        undo.redo()
        let repeated = state() == after
        #expect(repeated)
    }

    // MARK: - Stage 2

    @Test("An image without a subtitle turns a phantom cue into Noise and only flags words that Stage 1 read")
    func stage2FindsNoText() throws {
        let cues = try insert(["I", "oh", "Hold the line.", "x=WJ\n- *\nTake it easy.", "l", "はい"], gap: 5_000)
        cues[4].userModifiedText = true
        cues[4].editedText = "Look out!"
        let result = model.applyStage2Outputs(read(cues, as: ["", "- *", " ", "x=WJ\n- *\nTake it easy.", "", ""]), to: job)

        #expect(result.noise == 2 && result.combined == 0)
        #expect(cues.map(\.isNoise) == [true, true, false, false, false, false])
        #expect(cues.map(\.engineBText.isEmpty) == [true, true, true, false, true, true])
        #expect(cues[2].editedText == "Hold the line." && cues[2].isFlagged)
        #expect(cues[2].flagReasons.contains(CueFlagReason.ocrMismatch.rawValue))
        #expect(cues[3].editedText == "Take it easy.")
        #expect(cues[4].editedText == "Look out!", "An empty reading must not undo an edit")

        // Stage 2 may also say why there is no subtitle.
        var watermark = read(cues, as: ["", ""])
        watermark[1].isSourceHardsubOrNoise = true
        watermark[1].noiseReason = "Channel logo"
        model.applyStage2Outputs(watermark, to: job)
        #expect(cues.prefix(2).map(\.noiseReason) == [SubtitleCue.noTextReason, "Channel logo"] && cues[1].isNoise)

        // A better reading brings the cue back.
        model.applyStage2Outputs(read(cues, as: ["I see."]), to: job)
        #expect(!cues[0].isNoise && cues[0].noiseReason.isEmpty && cues[0].editedText == "I see.")
    }

    @Test("Repeats of one line become one cue, also when Stage 2 runs again")
    func combinesRepeatsAfterStage2() throws {
        let lyric = ["Tai", "Taiyou", "Taiyou no", "Taiyou no kizu", "Taiyou no kizu", "Ta1you no kizu", "Taiyou no kizu |", "Taiyou no kizu"]
        let lines = ["Hello there.", "Hello there. *", "Hello there.", "Who are you?"] + lyric
        let before = try insert(lines, gap: 42)
        let stage1 = before.map { CachedStage1Cue(id: $0.uid, index: $0.index, startMs: $0.startMs, endMs: $0.endMs, rawText: $0.engineAText) }
        let outputs = read(before, as: lines)

        #expect(model.applyStage2Outputs(outputs, to: job, stage1Cues: stage1).combined == 9)
        let expected = ["Hello there.", "Who are you?", "Taiyou no kizu"]
        #expect(texts == expected && job.cueCount == 3 && cues.map(\.index) == [1, 2, 3])
        #expect(cues.map(\.uid) == [stage1[0].id, stage1[3].id, stage1[4].id])
        #expect(cues.map(\.startMs) == [stage1[0].startMs, stage1[3].startMs, stage1[4].startMs])
        #expect(cues.map(\.endMs) == [stage1[2].endMs, stage1[3].endMs, stage1[11].endMs])

        // Combining two lines by hand must survive the next run as well.
        #expect(model.combineCues([stage1[0].id, stage1[3].id]))
        let combined = states.map(\.record.startMs) + states.map(\.record.endMs)
        model.syncUpdatedRecrops(stage1, for: job, safeNames: [])
        let again = model.applyStage2Outputs(outputs, to: job, stage1Cues: stage1)
        #expect(again.combined == 0 && again.noise == 0)
        #expect(texts == ["Hello there.\nWho are you?", "Taiyou no kizu"])
        #expect(states.map(\.record.startMs) + states.map(\.record.endMs) == combined && job.cueCount == 2)
    }

    @Test("Automatic combining leaves out cues that somebody worked on, probes and signs")
    func keepsReviewedCues() throws {
        let cues = try insert(["Hello there.", "Hello there.", "Hello there."])
        let marks: [(SubtitleCue, Bool) -> Void] = [
            { $0.userModifiedText = $1 }, { $0.userModifiedTiming = $1 }, { $0.userApprovedText = $1 }, { $0.userApprovedTiming = $1 },
            { $0.isBookmarked = $1 }, { $0.isMissingLineProbe = $1 },
        ] + (1...7).map { mask in { $0.cueLocks = CueLockFlags(intRawValue: $1 ? mask : 0) } }
        for (index, mark) in marks.enumerated() {
            mark(cues[1], true)
            #expect(model.combineRepeatedCues(for: job) == 0, "Mark \(index)")
            mark(cues[1], false)
        }
        cues.forEach { $0.isTypeset = true }
        #expect(model.combineRepeatedCues(for: job) == 0)
        cues.forEach { $0.isTypeset = false }
        #expect(model.combineRepeatedCues(for: job) == 2 && texts == ["Hello there."])
    }

    // MARK: - Combine Lines

    @Test("⌘-click picks single lines and ⇧-click picks a range")
    func lineSelection() throws {
        let order = (0..<5).map { _ in UUID() }
        var selection = LineSelection()
        #expect(selection.click(order[1], active: nil, order: order) == order[1] && selection.ids.isEmpty)
        #expect(selection.click(order[3], active: order[1], order: order, modifiers: .shift) == order[1])
        #expect(selection.ids == Set(order[1...3]))
        #expect(selection.click(order[0], active: order[1], order: order, modifiers: .shift) == order[1])
        #expect(selection.ids == Set(order[0...1]))
        #expect(selection.click(order[4], active: order[1], order: order, modifiers: .command) == order[4])
        #expect(selection.ids == [order[0], order[1], order[4]])
        #expect(selection.click(order[4], active: order[4], order: order, modifiers: .command) == order[0])
        #expect(selection.ids == Set(order[0...1]))
        #expect(selection.click(order[0], active: order[0], order: order, modifiers: .command) == order[1] && selection.ids.isEmpty)

        let uids = try insert(["One.", "Two.", "Three."], gap: 900).map(\.uid)
        model.clickCue(uids[0], in: uids, modifiers: [])
        model.clickCue(uids[2], in: uids, modifiers: .shift)
        #expect(model.selectedCueUID == uids[0] && model.lineSelection.ids == Set(uids))
        #expect(CombineLinesCopy.title(selected: model.lineSelection.ids.count) == "Combine Selected Lines")
        model.selectedCueUID = uids[1]
        #expect(model.lineSelection.ids.isEmpty)
        #expect(CombineLinesCopy.title(selected: model.lineSelection.ids.count) == "Combine with Next")
    }

    @Test("Combine with Next keeps the first line's text and extends it through the next line, with one undo step")
    func combineWithNext() throws {
        let context = model.container.mainContext
        for (index, text) in ["hello", "hello1", "Who are you?"].enumerated() {
            context.insert(SubtitleCue(
                jobUID: job.uid, index: index + 1, startMs: 1_000 * (index + 1), endMs: 1_000 * (index + 2),
                engineAText: text, engineBText: text, editedText: text
            ))
        }
        try context.save()
        let first = cues[0].uid, third = states[2]
        cues[1].sttEnglish = "Hello."
        model.selectedCueUID = cues[1].uid
        checkUndo("Combine Lines", { states }) { model.combineCueWithNext(uid: first, undoManager: $0) }

        #expect(cues.count == 2 && job.cueCount == 2 && cues.map(\.index) == [1, 2])
        #expect(cues[0].uid == first && cues[0].startMs == 1_000 && cues[0].endMs == 3_000)
        #expect(cues[0].editedText == "hello" && cues[0].engineAText == "hello" && cues[0].engineBText == "hello")
        #expect(cues[0].sttEnglish == "Hello." && cues[0].userModifiedTiming && !cues[0].userModifiedText)
        #expect(cues[1].uid == third.record.uid && texts[1] == "Who are you?" && model.selectedCueUID == first)

        // Different words are not joined either.
        checkUndo("Combine Lines", { states }) { model.combineLines(at: first, undoManager: $0) }
        #expect(texts == ["hello"] && cues[0].endMs == 4_000)
        model.combineCueWithNext(uid: first)
        #expect(cues.count == 1, "Nothing follows the last cue")
        #expect(CombineLinesCopy.help(selected: 0) == "Keep this line's text and extend its end time through the next line")
    }

    @Test("Combine with Next exports the first line's own wording in the eng and the enm track")
    func combineWithNextKeepsHonorifics() throws {
        let first = try insert(["Good morning, Tanaka-san.", "Good morning, Tanaka-san!!"])[0].uid
        func exported() throws -> [String: String] {
            let line = ExportableSubtitleCue(index: 1, startMs: cues[0].startMs, endMs: cues[0].endMs, text: cues[0].editedText)
            let tracks = try HonorificsExportEngine().analyze([HonorificsExportCue(line)]).tracks
            return Dictionary(uniqueKeysWithValues: tracks.map { ($0.languageCode, $0.cues[0].text) })
        }
        let before = try exported()
        model.combineCueWithNext(uid: first)
        #expect(cues.count == 1 && before == ["eng": "Good morning, Tanaka.", "enm": "Good morning, Tanaka-san."])
        #expect(try exported() == before)
    }

    @Test("Combine with Next never keeps a shorter end time or crosses into another zone")
    func combineWithNextTimesAndZones() throws {
        let cues = try insert(["Long line", "Sign text", "Short echo"])
        cues[0].endMs = 9_000
        cues[1].zoneRaw = ZoneKind.top.rawValue
        model.combineCueWithNext(uid: cues[0].uid)
        #expect(texts == ["Long line", "Sign text"] && self.cues[0].endMs == 9_000)
    }

    @Test("Combine with Next refuses a cue with locked times and a next cue with any lock", arguments: 1...7)
    func combineWithNextLocks(_ mask: Int) throws {
        let cues = try insert(["One.", "Two."]), locks = CueLockFlags(intRawValue: mask), undo = UndoManager()
        cues[1].cueLocks = locks
        var before = states
        model.combineCueWithNext(uid: cues[0].uid, undoManager: undo)
        #expect(states == before && !undo.canUndo && model.lastBatchSkippedLockedCount == 1)

        cues[1].cueLocks = []
        cues[0].cueLocks = locks
        before = states
        model.combineCueWithNext(uid: cues[0].uid, undoManager: undo)
        if locks == .text {
            #expect(texts == ["One."] && self.cues[0].cueLocks == .text, "The text of a text-locked cue stays as it is")
        } else {
            #expect(states == before && !undo.canUndo && model.lastBatchSkippedLockedCount == 1)
        }
    }

    @Test("Combining refuses locked and separated lines and changes nothing", arguments: 1...7)
    func refusesLockedLines(_ mask: Int) throws {
        let cues = try insert(["One.", "Two.", "Three."], gap: 900), uids = cues.map(\.uid)
        cues[1].cueLocks = CueLockFlags(intRawValue: mask)
        let before = states, undo = UndoManager()
        #expect(!model.combineCues(Set(uids), undoManager: undo) && model.lastBatchSkippedLockedCount == 1)
        #expect(!model.combineCues([uids[0], uids[2]], undoManager: undo) && model.lastBatchSkippedLockedCount == 0)
        model.combineCueWithNext(uid: uids[0], undoManager: undo)
        #expect(model.lastBatchSkippedLockedCount == 1)
        #expect(states == before && !undo.canUndo)

        model.clickCue(uids[2], in: uids, modifiers: [])
        model.clickCue(uids[0], in: uids, modifiers: .shift)
        #expect(model.combineIssue(in: cues) == .locked)
        cues[1].cueLocks = []
        #expect(model.combineIssue(in: cues) == nil)
        checkUndo("Combine Lines", { states }) { model.combineActiveLines(undoManager: $0) }
        #expect(texts == ["One.\nTwo.\nThree."] && model.lineSelection.ids.isEmpty && model.selectedCueUID == uids[0])
    }

    @Test("Combine Near-Duplicates handles every group in one undo step and leaves approved text alone")
    func combinesNearDuplicates() throws {
        let lines = ["The harbor is closed", "The harbour ls elosad", "Who are you?", "Take it easy.", "Take it easy.", "Take it easy."]
        let before = try insert(lines)
        before[5].userApprovedText = true
        let last = before[5].uid
        checkUndo("Combine Near-Duplicates", { states }) { undo in
            #expect(model.combineNearDuplicateCues(for: job.uid, undoManager: undo) == 2)
        }
        #expect(texts == ["The harbor is closed", "Who are you?", "Take it easy.", "Take it easy."])
        #expect(cues.last?.uid == last && cues[0].endMs == 1_800)
        #expect(model.combineNearDuplicateCues(for: job.uid) == 0)
    }

    @Test("Review lists near-duplicates under their own chip")
    func nearDuplicateChip() async throws {
        let cues = try insert(["The harbor is closed", "The harbour ls elosad", "Who are you?"])
        let index = CueReviewIndex()
        index.rebuild(cues)
        #expect(await index.findNearDuplicates(in: cues))
        #expect(await !index.findNearDuplicates(in: cues), "Nothing changed")
        index.refresh(filter: .allCues, search: "", chip: nil)
        #expect(index.visible.count == 3 && index.counts[.nearDuplicate] == 2)
        index.refresh(filter: .allCues, search: "", chip: .nearDuplicate)
        #expect(index.visible.map(\.uid) == cues.prefix(2).map(\.uid))
    }

    // MARK: - Sub Compare

    private func row(_ index: Int, _ text: String) -> SubCompareRow {
        let start = index * 500
        return SubCompareRow(
            rowIndex: index, cells: [:], status: .identical, masterText: text, masterStartMs: start, masterEndMs: start + 400,
            originalCC: "CC", isBookmarked: index == 2
        )
    }

    @Test("Sub Compare rows combine the same way, with one undo step each")
    func subCompareRows() {
        defer { model.pendingSessionSave?.work.wait() } // The save uses the temporary folder.
        let rows = ["Hello there.", "Hello there. *", "Who are you?", "The harbor is closed", "The harbour ls elosad"]
            .enumerated().map { row($0 + 1, $1) }
        model.subCompareRows = rows
        let masterTexts = { model.subCompareRows.map(\.masterText) }

        checkUndo("Combine Near-Duplicates", { model.subCompareRows }) { undo in
            #expect(model.combineNearDuplicateSubCompareRows(undoManager: undo) == 2)
        }
        #expect(masterTexts() == ["Hello there.", "Who are you?", "The harbor is closed"])
        #expect(model.subCompareRows.map(\.rowIndex) == [1, 2, 3])
        #expect(!model.subCompareRows[0].isReviewed, "A batch does not count as a review")

        model.subCompareRows = rows
        model.sidebar = .subCompare
        model.subCompareSelectedRowID = rows[1].id
        checkUndo("Combine Lines", { model.subCompareRows }) { model.combineSubCompareRowWithNext(rowID: rows[0].id, undoManager: $0) }
        let first = model.subCompareRows[0]
        #expect(first.id == rows[0].id && first.masterText == "Hello there." && first.masterStartMs == 500 && first.masterEndMs == 1_400)
        #expect(first.originalCC == "CC" && first.isBookmarked && first.isReviewed && first.timingSource == .manual)

        model.clickSubCompareRow(rows[0].id, in: model.subCompareRows.map(\.id), modifiers: [])
        model.clickSubCompareRow(rows[2].id, in: model.subCompareRows.map(\.id), modifiers: .shift)
        #expect(model.lineSelection.ids == [rows[0].id, rows[2].id] && model.subCompareCombineIssue == nil)
        checkUndo("Combine Lines", { model.subCompareRows }) { model.combineActiveLines(undoManager: $0) }
        #expect(masterTexts() == ["Hello there.\nWho are you?", "The harbor is closed", "The harbour ls elosad"])
    }

    @Test("Sub Compare refuses locked and separated rows", arguments: 1...7)
    func subCompareRefusals(_ mask: Int) {
        var rows = ["One.", "Two.", "Three."].enumerated().map { row($0 + 1, $1) }
        rows[1].cueLocks = CueLockFlags(intRawValue: mask)
        model.subCompareRows = rows
        let undo = UndoManager()
        #expect(!model.combineSubCompareRows(Set(rows.map(\.id)), undoManager: undo) && model.lastBatchSkippedLockedCount == 1)
        #expect(!model.combineSubCompareRows([rows[0].id, rows[2].id], undoManager: undo) && model.lastBatchSkippedLockedCount == 0)
        #expect(model.subCompareRows == rows && !undo.canUndo)
    }
}

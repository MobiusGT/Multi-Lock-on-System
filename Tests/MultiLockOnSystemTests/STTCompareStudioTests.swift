import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

/// Everything STT Compare does to an episode, with the real store on disk, so a reload is a real reload.
@Suite("18b STT Compare: new project, signs, row order, jumps and hygiene", .serialized)
@MainActor
final class STTCompareStudioTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-18b-stt-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let storeURL: URL
    private let model: AppModel
    private let job: ExtractionJob
    private let undo = UndoManager()

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        storeURL = root.appending(path: "test.store")
        let container = try Self.container(at: storeURL)
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
        job = ExtractionJob(title: "Episode", sourcePath: "/tmp/offline-episode.mkv", status: .completed)
        container.mainContext.insert(job)
        try container.mainContext.save()
        model.sidebar = .sttCompare
        model.selectedJobUID = job.uid
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private static func container(at url: URL) throws -> ModelContainer {
        try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(url: url))
    }

    private var cues: [SubtitleCue] { model.fetchCues(for: job.uid) }
    private var states: [CueEditState] { cues.map(CueEditState.init) }
    private var texts: [String] { cues.map(\.editedText) }

    @discardableResult
    private func add(
        _ text: String, _ startMs: Int, _ endMs: Int, top: Bool = false, locks: CueLockFlags = [], to episode: ExtractionJob? = nil
    ) throws -> SubtitleCue {
        let owner = (episode ?? job).uid
        let cue = SubtitleCue(
            jobUID: owner, index: model.fetchCues(for: owner).count + 1, startMs: startMs, endMs: endMs, zoneRaw: top ? "top" : "bottom",
            engineAText: text, engineBText: "", editedText: text
        )
        cue.cueLocks = locks
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()
        return cue
    }

    /// The list as the page shows it.
    @discardableResult
    private func rows(_ cues: [SubtitleCue]? = nil) -> [UUID] {
        let index = CueReviewIndex(followsListOrder: true)
        index.rebuild(cues ?? self.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        model.sttCompareRows = index.visible.map(\.uid)
        return model.sttCompareRows
    }

    /// The same episode, read again from the file.
    private func reloaded() throws -> [SubtitleCue] {
        try ModelContext(Self.container(at: storeURL)).fetch(FetchDescriptor(sortBy: [SortDescriptor(\SubtitleCue.index)]))
    }

    /// One event of the window: whatever it registers is one undo step.
    @discardableResult
    private func event<Value>(_ action: (UndoManager) throws -> Value) rethrows -> Value {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        return try action(undo)
    }

    /// Runs one action the way a button does. One ⌘Z must take it back and ⇧⌘Z must repeat it.
    private func checkUndo(_ name: String, _ action: () -> Void) {
        let before = states
        event { _ in action() }
        let after = states
        #expect(after != before && undo.undoActionName == name)
        undo.undo()
        #expect(states == before && !undo.canUndo, "One undo restores everything")
        undo.redo()
        #expect(states == after)
        undo.removeAllActions()
    }

    // MARK: - Clear All

    @Test("Clearing the workspace leaves nothing of the old project, and one undo brings every line back with its locks")
    func clearsWorkspace() async throws {
        let first = try add("One.", 1_000, 2_000), second = try add("Two  spaces", 2_000, 3_000, locks: [.text, .timing])
        first.sttEnglish = "One."
        second.sttEnglish = "Two spaces."
        first.isSignMarked = true
        first.signComment = "Sign: plaque"
        second.dismissedHygieneRuleIDs = ["extra-spaces"]
        second.listOrder = 1
        first.listOrder = 2
        job.speakerCentroids = [EpisodeSpeakerCentroid(speakerID: "SPEAKER_00", segmentCount: 1, totalDurationMs: 900)]
        let other = ExtractionJob(title: "Other", sourcePath: "")
        model.container.mainContext.insert(other)
        model.container.mainContext.insert(SubtitleCue(
            jobUID: other.uid, index: 1, startMs: 0, endMs: 900, engineAText: "Other", engineBText: "", editedText: "Other"
        ))
        try model.container.mainContext.save()
        let transcript = model.stageCache.stage15STTURL(for: job.uid)
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: transcript)

        rows()
        model.goToCue(first.uid)
        model.clickCue(first.uid, in: rows(), modifiers: [])
        model.clickCue(second.uid, in: rows(), modifiers: .shift)
        model.searchText = "spaces"
        let session = model.sttCompareSession, stills = model.cueStills, before = states

        #expect(event { model.clearSTTCompareWorkspace(for: job.uid, undoManager: $0) })
        await model.waitForCacheWrites()

        #expect(cues.isEmpty && job.cueCount == 0 && job.speakerCentroids.isEmpty)
        #expect(try reloaded().map(\.editedText) == ["Other"], "Only this episode is cleared, also in the store")
        #expect(!model.stageCache.hasSTTResults(for: job.uid))
        #expect(model.selectedJobUID == job.uid, "Without an episode the page would list the other ones")
        #expect(model.selectedCueUID == nil && model.lineSelection.ids.isEmpty && model.cueToReveal == nil)
        #expect(model.searchText.isEmpty && model.sttCompareRows.isEmpty)
        #expect(model.sttCompareSession == session + 1, "The page starts over, so no filter, picture or sheet is left")
        #expect(model.cueStills !== stills)
        #expect(model.activeExportJob()?.uid == other.uid, "Export no longer offers the cleared episode")

        undo.undo()
        #expect(states == before && !undo.canUndo)
        #expect(cues[1].cueLocks == [.text, .timing] && cues[0].signComment == "Sign: plaque")
        #expect(rows() == [second.uid, first.uid], "The order by hand is back too")
        undo.redo()
        #expect(cues.isEmpty)
    }

    /// Lines of episodes that an older version deleted from the Queue without them.
    private func addLeftovers() throws -> [UUID] {
        let gone = [UUID(), UUID()]
        for (episode, count) in zip(gone, [3, 2]) {
            for index in 1...count {
                let cue = SubtitleCue(
                    jobUID: episode, index: index, startMs: index * 1_000, endMs: index * 1_000 + 900, engineAText: "Old \(index)",
                    engineBText: "", editedText: "Old \(index)"
                )
                if index == 2 { cue.cueLocks = [.text] }
                model.container.mainContext.insert(cue)
            }
        }
        try model.container.mainContext.save()
        return gone
    }

    @Test("18k: Clear All works when the selected line belongs to an episode that is no longer in the Queue")
    func clearsLeftovers() throws {
        try add("One.", 1_000, 2_000, locks: [.text])
        try add("Two.", 2_000, 3_000)
        job.cueCount = 2
        let gone = try addLeftovers()
        model.selectedJobUID = nil
        rows(model.fetchCues())
        let line = try #require(model.fetchCues(for: gone[0]).first)
        model.selectedCueUID = line.uid

        let scope = model.clearAllScope(for: line.jobUID)
        #expect(scope == ClearAllScope(jobUID: job.uid, title: "Episode", lines: 2, locked: 1, leftovers: 5))
        #expect(scope.summary == "all 2 lines of “Episode” (1 locked) and 5 lines left over from episodes no longer in the Queue")
        #expect(!scope.isEmpty && ClearAllScope().isEmpty)

        let before = Set(model.fetchCues().map(\.uid)), session = model.sttCompareSession
        #expect(event { model.clearSTTCompareWorkspace(for: scope.jobUID, undoManager: $0) })
        #expect(model.fetchCues().isEmpty && model.selectedCueUID == nil && model.sttCompareRows.isEmpty && job.cueCount == 0)
        #expect(try reloaded().isEmpty, "Nothing comes back after a restart")
        #expect(model.sttCompareSession == session + 1 && model.selectedJobUID == job.uid)
        #expect(model.clearAllScope(for: job.uid).isEmpty)

        undo.undo()
        #expect(Set(model.fetchCues().map(\.uid)) == before && !undo.canUndo, "One undo brings all of them back")
        #expect(job.cueCount == 2 && model.fetchCues(for: gone[0])[1].cueLocks == [.text])
        #expect(try reloaded().count == 7)
        undo.redo()
        #expect(try model.fetchCues().isEmpty && reloaded().isEmpty)
    }

    @Test("18k: With several episodes in the Queue, only lines without an episode go, and one line can still be deleted")
    func clearsOnlyLeftovers() throws {
        try add("One.", 1_000, 2_000)
        let other = ExtractionJob(title: "Other", sourcePath: "")
        model.container.mainContext.insert(other)
        try add("Two.", 1_000, 2_000, to: other)
        let gone = try addLeftovers()
        model.selectedJobUID = nil
        rows(model.fetchCues())
        let line = try #require(model.fetchCues(for: gone[1]).first)

        event { model.deleteCue(uid: line.uid, undoManager: $0) }
        #expect(model.fetchCues(for: gone[1]).count == 1)
        undo.undo()
        #expect(model.fetchCues(for: gone[1]).count == 2)

        let scope = model.clearAllScope(for: line.jobUID)
        #expect(scope == ClearAllScope(leftovers: 5) && scope.summary == "5 lines left over from episodes no longer in the Queue")
        #expect(event { model.clearSTTCompareWorkspace(for: scope.jobUID, undoManager: $0) })
        #expect(try Set(reloaded().map(\.editedText)) == ["One.", "Two."] && model.selectedJobUID == nil)
        #expect(!model.clearSTTCompareWorkspace(for: nil, undoManager: undo), "Nothing is left to clear")
        undo.undo()
        #expect(model.leftoverCues().count == 5)
    }

    @Test("18k: Deleting an episode from the Queue takes its lines along")
    func deletesLinesWithEpisode() throws {
        try add("One.", 1_000, 2_000)
        let other = ExtractionJob(title: "Other", sourcePath: "")
        model.container.mainContext.insert(other)
        try add("Two.", 1_000, 2_000, to: other)
        #expect(model.deleteJob(uid: other.uid))
        #expect(try reloaded().map(\.editedText) == ["One."] && model.leftoverCues().isEmpty)
        job.status = .completed
        model.removeCompletedJobs()
        #expect(try reloaded().isEmpty)
    }

    @Test("Clearing only the audio results keeps every line, tag, order and dismissal")
    func clearsAudioResultsOnly() throws {
        let cue = try add("Two  spaces", 1_000, 2_000)
        cue.sttEnglish = "Two spaces."
        cue.flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue
        cue.isSignMarked = true
        cue.signComment = "Sign"
        cue.listOrder = 1
        cue.dismissedHygieneRuleIDs = ["extra-spaces"]
        let session = model.sttCompareSession
        checkUndo("Clear STT Results") { model.clearSTTResults(for: job.uid, undoManager: undo) }
        #expect(!cue.hasSTTResults && !cue.hasSTTMismatch && cue.editedText == "Two  spaces")
        #expect(cue.isTaggedSign && cue.signComment == "Sign" && cue.listOrder == 1 && cue.dismissedHygieneRuleIDs == ["extra-spaces"])
        #expect(model.sttCompareSession == session)
    }

    @Test("Neither clear runs while the episode is extracted")
    func refusesDuringExtraction() throws {
        try add("One.", 1_000, 2_000)
        model.extractionJobUID = job.uid
        #expect(!model.clearSTTCompareWorkspace(for: job.uid, undoManager: undo))
        #expect(!model.clearSTTResults(for: job.uid, undoManager: undo))
        #expect(cues.count == 1 && !undo.canUndo)
    }

    // MARK: - Signs

    @Test("A sign tag and its comment are saved, exported with the sign style and undone one step at a time")
    func tagsSigns() throws {
        let sign = try add("STORE", 1_000, 2_000, top: true), line = try add("Hello.", 2_000, 3_000)
        checkUndo("Mark as Sign") { model.setCueSign(true, uid: sign.uid, undoManager: undo) }
        #expect(sign.isTaggedSign && sign.signComment == "Sign" && sign.zoneRaw == "top", "A sign can sit in any zone")
        checkUndo("Edit Sign Comment") { model.setSignComment("  Sign: store plaque ", uid: sign.uid, undoManager: undo) }
        #expect(!model.setSignComment("Sign: store plaque", uid: sign.uid, undoManager: undo) && !undo.canUndo, "Nothing changed")

        let stored = try reloaded()
        #expect(stored.map(\.isTaggedSign) == [true, false] && stored[0].signComment == "Sign: store plaque")

        let script = ASSExporter.render(cues.map(ExportableSubtitleCue.init(record:)), options: SubtitleExportOptions(title: "Episode"))
        let events = script.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("Dialogue:") || $0.hasPrefix("Comment:") }
        #expect(script.contains("\nStyle: sign,"))
        #expect(events.contains { $0.hasPrefix("Comment:") && $0.contains(",sign,") && $0.hasSuffix("Sign: store plaque") })
        #expect(events.contains { $0.hasPrefix("Dialogue:") && $0.contains(",sign,") && $0.hasSuffix("STORE") })
        #expect(events.contains { $0.contains(",Default,") && $0.hasSuffix("Hello.") } && !line.isSign)

        checkUndo("Remove Sign Tag") { model.setCueSign(false, uid: sign.uid, undoManager: undo) }
        #expect(!sign.isTaggedSign && sign.signComment.isEmpty)
        let plain = ASSExporter.render(cues.map(ExportableSubtitleCue.init(record:)), options: SubtitleExportOptions(title: "Episode"))
        #expect(!plain.contains("sign"))
    }

    @Test("Removing the tag of an automatic sign turns it back into dialogue")
    func untagsAutomaticSign() throws {
        let cue = try add("OPEN", 1_000, 2_000)
        cue.isTypesetSweepProbe = true
        cue.isTypeset = true
        cue.flagReasonsRaw = "\(CueFlagReason.typeset.rawValue)|other-flag"
        #expect(cue.isTaggedSign && cue.isSign)
        checkUndo("Remove Sign Tag") { model.setCueSign(false, uid: cue.uid, undoManager: undo) }
        #expect(!cue.isSign && !cue.isTypeset && cue.flagReasons == ["other-flag"])
    }

    @Test("Locked text keeps its sign tag and comment", arguments: 0...7)
    func signLocks(_ mask: Int) throws {
        let locks = CueLockFlags(intRawValue: mask), cue = try add("STORE", 1_000, 2_000, locks: locks), before = states
        let marked = event { model.setCueSign(true, uid: cue.uid, undoManager: $0) }
        #expect(marked == locks.canMutateText && cue.isTaggedSign == marked && cue.cueLocks == locks)
        #expect(event { model.setSignComment("Sign: door", uid: cue.uid, undoManager: $0) } == marked)
        if !marked { #expect(states == before && model.lastBatchSkippedLockedCount == 1) }
        undo.undo()
        #expect(cue.signComment == (marked ? "Sign" : ""), "The comment is a step of its own")
    }

    @Test("Both halves of a split sign are signs, one below the other")
    func splitsSign() throws {
        let sign = try add("STORE\nOPEN", 1_000, 3_000), other = try add("Hello.", 1_500, 2_500)
        model.setCueSign(true, uid: sign.uid)
        rows()
        #expect(model.moveCue(sign.uid, by: 1), "The sign is the last row now")
        let half = try #require(model.splitCue(uid: sign.uid))
        #expect(rows() == [other.uid, sign.uid, half])
        #expect(model.fetchCue(uid: half)?.isTaggedSign == true && model.fetchCue(uid: half)?.signComment == "Sign")
    }

    // MARK: - Row order and Combine with Next

    /// Bottom 0:10–0:12, Top 0:10–0:13, Bottom 0:12–0:14.
    private func addInterleaved() throws -> [SubtitleCue] {
        [
            try add("Bottom, first half", 10_000, 12_000), try add("Top at the same time", 10_000, 13_000, top: true),
            try add("Bottom, second half", 12_000, 14_000),
        ]
    }

    private func times(_ cues: [SubtitleCue]) -> [UUID: [Int]] {
        Dictionary(uniqueKeysWithValues: cues.map { ($0.uid, [$0.startMs, $0.endMs]) })
    }

    @Test("Line 1 moves past Line 2 without new times, stays there after a reload, and combines with Line 3")
    func reordersAndCombines() throws {
        let lines = try addInterleaved(), uids = lines.map(\.uid), before = times(lines), numbers = lines.map(\.index)
        lines[1].cueLocks = [.text, .timing]
        try model.container.mainContext.save()
        let export = { SRTExporter.render(self.cues.map(ExportableSubtitleCue.init(record:))) }
        let exported = export()

        #expect(rows() == uids)
        checkUndo("Move Line") { model.moveCues([uids[0]], to: .before(uids[2]), undoManager: undo) }
        #expect(rows() == [uids[1], uids[0], uids[2]])
        #expect(times(cues) == before && cues.map(\.index) == numbers && export() == exported, "Only the list changed")
        #expect(cues[1].cueLocks == [.text, .timing])

        let stored = try reloaded()
        #expect(rows(stored) == [uids[1], uids[0], uids[2]] && times(stored) == before)

        rows()
        #expect(model.sttCompareRow(after: uids[0]) == uids[2])
        checkUndo("Combine Lines") { model.combineLines(at: uids[0], undoManager: undo) }
        #expect(rows() == [uids[1], uids[0]])
        let kept = try #require(model.fetchCue(uid: uids[0])), top = try #require(model.fetchCue(uid: uids[1]))
        #expect(kept.editedText == "Bottom, first half" && kept.startMs == 10_000 && kept.endMs == 14_000)
        #expect(top.editedText == "Top at the same time" && [top.startMs, top.endMs] == before[uids[1]])
    }

    @Test("Line 3 can also move up to Line 1, and combining a later line first covers both times")
    func combinesUpward() throws {
        let uids = try addInterleaved().map(\.uid)
        rows()
        model.moveCues([uids[2]], to: .before(uids[1]))
        #expect(rows() == [uids[0], uids[2], uids[1]])
        model.moveCues([uids[0]], to: .after(uids[2]))
        #expect(rows() == [uids[2], uids[0], uids[1]])
        for (uid, speech) in zip(uids, ["First.", "Top.", "Second."]) { model.fetchCue(uid: uid)?.sttEnglish = speech }
        checkUndo("Combine Lines") { model.combineLines(at: uids[2], undoManager: undo) }
        let kept = try #require(model.fetchCue(uid: uids[2]))
        #expect(kept.editedText == "Bottom, second half" && kept.startMs == 10_000 && kept.endMs == 14_000)
        #expect(kept.sttEnglish == "First. Second.", "Speech stays in the order it was heard")
        #expect(rows() == [uids[2], uids[1]])
    }

    @Test("Without any move, Combine with Next takes the row below and not the next line of the same zone")
    func combineFollowsTheList() throws {
        let uids = try addInterleaved().map(\.uid)
        rows()
        #expect(model.sttCompareRow(after: uids[0]) == uids[1])
        model.combineLines(at: uids[2], undoManager: undo)
        #expect(cues.count == 3 && !undo.canUndo, "Nothing is below the last row")
        event { model.combineLines(at: uids[0], undoManager: $0) }
        #expect(cues.map(\.uid) == [uids[0], uids[2]] && cues[0].endMs == 13_000)

        // Flagged Review lists by time and keeps to one zone.
        model.sidebar = .flaggedReview
        #expect(model.setCueZoneForTest(uids[2], top: true))
        model.combineLines(at: uids[0])
        #expect(cues.count == 2)
    }

    @Test("Moving works on locked lines and keeps their locks, and combining them is refused", arguments: 1...7)
    func reorderLocks(_ mask: Int) throws {
        let uids = try addInterleaved().map(\.uid), locks = CueLockFlags(intRawValue: mask)
        model.fetchCue(uid: uids[2])?.cueLocks = locks
        rows()
        checkUndo("Move Line") { model.moveCues([uids[2]], to: .before(uids[1]), undoManager: undo) }
        #expect(rows() == [uids[0], uids[2], uids[1]] && model.fetchCue(uid: uids[2])?.cueLocks == locks)
        let before = states
        model.combineLines(at: uids[0], undoManager: undo)
        #expect(states == before && model.lastBatchSkippedLockedCount == 1 && !undo.canUndo)
        if !locks.canMutateTiming {
            model.combineLines(at: uids[2], undoManager: undo)
            #expect(states == before && model.lastBatchSkippedLockedCount == 1 && !undo.canUndo)
        }
    }

    @Test("Move Up and Move Down do what dragging does, also for several lines")
    func movesByStep() throws {
        let uids = try (1...4).map { try add("Line \($0)", $0 * 1_000, $0 * 1_000 + 900).uid }
        rows()
        #expect(!model.moveCue(uids[0], by: -1) && !model.moveCue(uids[3], by: 1), "Nothing to move past")
        #expect(model.moveCue(uids[1], by: -1) && rows() == [uids[1], uids[0], uids[2], uids[3]])
        #expect(model.moveCue(uids[1], by: 1) && rows() == uids)

        model.clickCue(uids[1], in: uids, modifiers: [])
        model.clickCue(uids[2], in: uids, modifiers: .shift)
        checkUndo("Move Lines") { model.moveCue(uids[1], by: 1, undoManager: undo) }
        #expect(rows() == [uids[0], uids[3], uids[1], uids[2]])

        // A new line appears where its number puts it, and one action goes back to the order of the times.
        checkUndo("Sort Lines by Time") { model.sortCuesByTime(for: job.uid, undoManager: undo) }
        #expect(rows() == uids && !model.sortCuesByTime(for: job.uid))
    }

    @Test("Deleting a moved line selects the row that takes its place")
    func deletesInListOrder() throws {
        let uids = try addInterleaved().map(\.uid)
        rows()
        model.moveCues([uids[0]], to: .before(uids[2]))
        rows()
        model.selectedCueUID = uids[1]
        model.deleteCue(uid: uids[1])
        #expect(model.selectedCueUID == uids[0])
    }

    // MARK: - No episode selected

    /// A second episode with lines at the same times, and none selected, as after the app starts. The list shows both.
    private func addSecondEpisode(_ texts: [String] = ["Next, one", "Next, two", "Next, three"]) throws -> [UUID] {
        let other = ExtractionJob(title: "Next Episode", sourcePath: "", status: .completed)
        model.container.mainContext.insert(other)
        let uids = try texts.enumerated().map { try add($1, 10_000 + $0 * 1_000, 10_900 + $0 * 1_000, to: other).uid }
        model.selectedJobUID = nil
        return uids
    }

    /// The list when it shows every episode.
    @discardableResult
    private func allRows() -> [UUID] { rows(model.fetchCues()) }

    @Test("Without a selected episode, each one keeps its lines together, and moving or combining stays inside it")
    func keepsEpisodesApart() throws {
        let first = try addInterleaved().map(\.uid), second = try addSecondEpisode()
        #expect(allRows() == first + second && first.count == second.count, "Both episodes have a line 1, 2 and 3")

        event { model.moveCues([first[0]], to: .before(first[2]), undoManager: $0) }
        #expect(allRows() == [first[1], first[0], first[2]] + second, "The list shows the move")
        event { model.combineLines(at: first[0], undoManager: $0) }
        #expect(allRows() == [first[1], first[0]] + second && model.fetchCue(uid: first[0])?.endMs == 14_000)
        undo.undo()
        #expect(allRows() == [first[1], first[0], first[2]] + second)

        // The row below the last line belongs to the next episode.
        let before = model.fetchCues().map(CueEditState.init)
        #expect(model.sttCompareRow(after: first[2]) == nil && model.sttCompareRow(after: second[0]) == second[1])
        event { model.combineLines(at: first[2], undoManager: $0) }
        #expect(!model.moveCue(first[2], by: 1) && !model.moveCue(second[0], by: -1) && !model.moveCue(second[2], by: 1))
        #expect(!model.moveCues([first[0]], to: .before(second[1])))
        #expect(model.fetchCues().map(CueEditState.init) == before && allRows() == [first[1], first[0], first[2]] + second)

        // A selection over both moves only what belongs to the episode of the row it goes to.
        model.clickCue(first[2], in: model.sttCompareRows, modifiers: [])
        model.clickCue(second[1], in: model.sttCompareRows, modifiers: .shift)
        #expect(model.lineSelection.ids == [first[2], second[0], second[1]] && model.moveCue(second[0], by: 1))
        #expect(allRows() == [first[1], first[0], first[2], second[2], second[0], second[1]])
        #expect(!model.combineCues(model.lineSelection.ids) && model.fetchCues().count == 6)

        #expect(event { model.sortCuesByTime(for: job.uid, undoManager: $0) })
        #expect(allRows() == first + [second[2], second[0], second[1]], "The other episode keeps its order")
    }

    @Test("Without a selected episode, the header works on the episode of the selected line and leaves the others alone")
    func headerFollowsSelection() async throws {
        let messy = try add("Two  spaces", 1_000, 2_000), kept = try add("Kept  this way", 3_000, 4_000)
        let second = try addSecondEpisode(["So  what ??", "Fine.", "Really.."]), next = try #require(model.fetchCue(uid: second[0])).jobUID
        model.dismissHygiene(uid: kept.uid)
        let index = CueReviewIndex(followsListOrder: true), hygiene = CueHygieneIndex()
        index.rebuild(model.fetchCues())
        index.refresh(filter: nil, search: "", chip: nil)
        #expect(index.selectedEpisode(nil) == job.uid && index.selectedEpisode(kept.uid) == job.uid)
        #expect(index.selectedEpisode(second[1]) == next)
        #expect(index.cuesByEpisode.mapValues { $0.map(\.uid) } == [job.uid: [messy.uid, kept.uid], next: second])

        await hygiene.refresh(model.fetchCues())
        #expect(hygiene.report(for: job.uid).fixableCount == 1 && hygiene.report(for: job.uid).dismissedCount == 1)
        #expect(hygiene.report(for: next).fixableCount == 2 && hygiene.report(for: next).dismissedCount == 0)
        #expect(hygiene.findings(for: messy).count == 1 && hygiene.report(for: nil) == SubtitleHygieneReport())
        #expect(event { model.autoFixHygiene(in: .job(next), undoManager: $0) } == HygieneFixResult(fixed: 2))
        #expect(model.fetchCues(for: next).map(\.editedText) == ["So what??", "Fine.", "Really..."])
        #expect(texts == ["Two  spaces", "Kept  this way"])

        // Lines without a transcript are hidden while others have one, and then the first line in sight counts.
        model.fetchCue(uid: second[2])?.sttEnglish = "Really?"
        index.rebuild(model.fetchCues())
        index.refresh(filter: nil, search: "", chip: nil)
        #expect(index.visible.map(\.uid) == [second[2]] && index.episodes.first == job.uid && index.selectedEpisode(nil) == next)
    }

    @Test("An episode keeps its place in the list, whatever order its lines arrive in")
    func keepsEpisodePlaces() throws {
        let first = try addInterleaved(), second = try addSecondEpisode().compactMap { model.fetchCue(uid: $0) }
        let index = CueReviewIndex(followsListOrder: true)
        index.rebuild(first + second)
        #expect(index.episodes == [job.uid, second[0].jobUID])
        // Undoing a deletion saves line 1 as a new record, which can sort behind line 1 of the other episode.
        index.rebuild(second + first)
        index.refresh(filter: nil, search: "", chip: nil)
        #expect(index.episodes.first == job.uid && index.visible.map(\.uid) == (first + second).map(\.uid))
        index.rebuild(second)
        #expect(index.episodes == [second[0].jobUID])
    }

    @Test("A page that draws while the list gets shorter never sees a line that is gone")
    func shrinksInOneStep() throws {
        let cues = try addInterleaved(), last = cues.last?.uid, index = CueReviewIndex(followsListOrder: true)
        index.rebuild(cues)
        index.refresh(filter: nil, search: "", chip: nil)
        // SwiftUI can draw right when one of the values is about to change.
        withObservationTracking { _ = index.positions } onChange: {
            MainActor.assumeIsolated {
                #expect(index.positions.count == index.visible.count && index.selected(last) != nil)
            }
        }
        index.rebuild([cues[0]])
        index.refresh(filter: nil, search: "", chip: nil)
        #expect(index.visible.map(\.uid) == [cues[0].uid] && index.selected(last)?.uid == cues[0].uid)
    }

    // MARK: - Jumps

    @Test("Clicking and focusing a line never asks the list to scroll, and every jump does")
    func onlyJumpsReveal() throws {
        let uids = try (1...4).map { try add("Line \($0)", $0 * 1_000, $0 * 1_000 + 900).uid }
        for uid in [uids[1], uids[3]] { model.fetchCue(uid: uid)?.flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue }
        rows()
        model.selectedCueUID = uids[2]
        model.clickCue(uids[0], in: uids, modifiers: [])
        model.updateCueText(uid: uids[0], newText: "Typed")
        #expect(model.cueToReveal == nil)

        #expect(model.goToMismatch(by: 1) && model.cueToReveal == CueReveal(uid: uids[1]) && model.selectedCueUID == uids[1])
        #expect(model.goToMismatch(by: 1) && model.cueToReveal?.uid == uids[3])
        #expect(!model.goToMismatch(by: 1) && model.selectedCueUID == uids[3], "There is none after the last one")
        #expect(model.goToMismatch(by: -1) && model.cueToReveal?.uid == uids[1])
        model.goToCue(uids[2])
        #expect(model.cueToReveal?.uid == uids[2])
        // A click after a jump that the list has not followed yet takes its place.
        model.clickCue(uids[0], in: uids, modifiers: [])
        #expect(model.cueToReveal == nil)
        model.jumpToSeasonEpisode(job.uid, source: .extractionJob, cueID: uids[3])
        #expect(model.cueToReveal?.uid == uids[3] && model.sidebar == .sttCompare)
        model.seekFromCoverageInspector(toMs: 1_200, scope: .job(job.uid))
        #expect(model.cueToReveal?.uid == uids[0])
    }

    @Test("A sign without speech is listed beside the lines that have a transcript")
    func listsSigns() throws {
        let line = try add("Hello.", 1_000, 2_000), sign = try add("STORE", 2_000, 3_000)
        try add("Nothing heard", 3_000, 4_000)
        line.sttEnglish = "Hello."
        #expect(rows() == [line.uid])
        model.setCueSign(true, uid: sign.uid)
        #expect(rows() == [line.uid, sign.uid])
    }

    // MARK: - Editing beside the picture

    @Test("Typing in the gallery or the full frame changes the line in one undo step, and never a locked one", arguments: 0...7)
    func editsLine(_ mask: Int) throws {
        let locks = CueLockFlags(intRawValue: mask), cue = try add("Hello.", 1_000, 2_000, locks: locks), before = states
        event { undo in
            for text in ["Hello!", "Hello! ", "Hello! You."] {
                #expect(model.editLine(text, uid: cue.uid, undoManager: undo) == locks.canMutateText)
            }
        }
        model.flushPendingCueEdits()
        guard locks.canMutateText else {
            #expect(states == before && model.lastBatchSkippedLockedCount == 1)
            return
        }
        #expect(cue.editedText == "Hello! You." && cue.cueLocks == locks && cue.startMs == 1_000)
        #expect(try reloaded().first?.editedText == "Hello! You.")
        undo.undo()
        #expect(states == before && !undo.canUndo)
    }

    @Test("Typing over eng keeps the honorific that enm shows")
    func editsWithoutHonorifics() throws {
        let cue = try add("Good morning, Tanaka-san.", 1_000, 2_000)
        let line = try #require(model.honorificLine(for: cue))
        #expect(line.eng == "Good morning, Tanaka.")
        #expect(model.editLine("Good evening, Tanaka!", uid: cue.uid, eng: line))
        #expect(cue.editedText == "Good evening, Tanaka-san!")
        #expect(model.honorificLine(for: cue)?.eng == "Good evening, Tanaka!")
        cue.editedText = "Hello."
        #expect(model.honorificLine(for: cue) == nil, "Both tracks read the same")
    }

    // MARK: - Hygiene

    /// What Pre-Export QC says about punctuation and spacing.
    private func exportFindings(_ cues: [SubtitleCue]) -> (issues: [UUID], dismissed: Int) {
        let report = SubtitleQCLinter.lint(cues: cues.map(SubtitleQCCueInput.init(record:)))
        return (report.issues(in: .punctuationHygiene).map(\.cueID), report.dismissedCount)
    }

    @Test("Fix repairs one line in one undo step and leaves locked text alone")
    func fixesOneLine() throws {
        let messy = try add("What ??  Really..", 1_000, 2_000), other = try add("Two  spaces", 2_000, 3_000)
        checkUndo("Fix Hygiene") {
            #expect(model.fixHygiene(uid: messy.uid, undoManager: undo) == HygieneFixResult(fixed: 1))
        }
        #expect(texts == ["What?? Really...", "Two  spaces"])
        #expect(try reloaded().first?.editedText == "What?? Really...")
        #expect(model.fixHygiene(uid: messy.uid, undoManager: undo) == HygieneFixResult() && !undo.canUndo)

        other.cueLocks = [.text]
        let before = states
        #expect(model.fixHygiene(uid: other.uid, undoManager: undo) == HygieneFixResult(skippedLocked: 1))
        #expect(states == before && !undo.canUndo && model.lastBatchSkippedLockedCount == 1)
    }

    @Test("Auto-Fix Hygiene repairs every open warning in one undo step and says what it skipped")
    func fixesEveryLine() throws {
        try add("Two  spaces", 1_000, 2_000)
        try add("Fine as it is, Dr. Mori... right?!", 2_000, 3_000)
        try add("Locked  text", 3_000, 4_000, locks: [.text])
        try add("Locked  times", 4_000, 5_000, locks: [.timing])
        let dismissed = try add("Kept  this way", 5_000, 6_000)
        model.dismissHygiene(uid: dismissed.uid)
        checkUndo("Auto-Fix Hygiene") {
            let result = model.autoFixHygiene(in: .job(job.uid), undoManager: undo)
            #expect(result == HygieneFixResult(fixed: 2, skippedLocked: 1))
            #expect(result.message == "Fixed 2 lines. 1 line with locked text skipped" && model.lastBatchSkippedLockedCount == 1)
        }
        #expect(texts == ["Two spaces", "Fine as it is, Dr. Mori... right?!", "Locked  text", "Locked times", "Kept  this way"])
        #expect(cues.map(\.cueLocks) == [[], [], [.text], [.timing], []])
        #expect(model.autoFixHygiene(in: .job(job.uid)).message == "Nothing changed. 1 line with locked text skipped")
    }

    @Test("A dismissed warning stays away in STT Compare and in Pre-Export QC, also after a reload, until it is restored")
    func dismissesAcrossReloads() async throws {
        let cue = try add("Two  spaces", 1_000, 2_000, locks: [.text]), other = try add("So  what", 2_000, 3_000)
        let hygiene = CueHygieneIndex()
        await hygiene.refresh(cues)
        #expect(hygiene.findings(for: cue).map(\.rule) == [.extraSpaces] && hygiene.report(for: job.uid).fixableCount == 1)
        #expect(exportFindings(cues).issues == [cue.uid, other.uid])

        checkUndo("Dismiss Warning") { model.dismissHygiene(uid: cue.uid, undoManager: undo) }
        #expect(hygiene.findings(for: cue).isEmpty, "The warning is gone before the next check")
        #expect(cue.editedText == "Two  spaces")
        for lines in [cues, try reloaded()] {
            let again = CueHygieneIndex()
            await again.refresh(lines)
            #expect(again.findings(for: lines[0]).isEmpty && again.report(for: job.uid).dismissedCount == 1)
            #expect(again.findings(for: lines[1]).map(\.rule) == [.extraSpaces])
            let export = exportFindings(lines)
            #expect(export.issues == [other.uid] && export.dismissed == 1)
        }

        // Only what was dismissed stays away. A new problem in the same line shows.
        cue.editedText = "Two  spaces .."
        await hygiene.refresh(cues)
        #expect(!hygiene.findings(for: cue).contains { $0.rule == .extraSpaces } && !hygiene.findings(for: cue).isEmpty)

        cue.editedText = "Two  spaces"
        checkUndo("Restore Warnings") { model.restoreDismissedHygiene(for: job.uid, undoManager: undo) }
        #expect(exportFindings(cues).issues == [cue.uid, other.uid] && exportFindings(cues).dismissed == 0)
        model.dismissHygiene(uid: cue.uid)
        checkUndo("Restore Warnings") { model.restoreDismissedHygiene(for: job.uid, uid: cue.uid, undoManager: undo) }
        #expect(!model.restoreDismissedHygiene(for: job.uid), "Nothing is left to restore")
    }

    @Test("Auto-Fix Hygiene also works on the Master track of Sub Compare")
    func fixesSubCompare() {
        defer { model.pendingSessionSave?.work.wait() }
        func row(_ index: Int, _ text: String) -> SubCompareRow {
            SubCompareRow(
                rowIndex: index, cells: [:], status: .identical, masterText: text, masterStartMs: index * 1_000,
                masterEndMs: index * 1_000 + 900, originalCC: "CC"
            )
        }
        model.subCompareRows = [row(1, "Two  spaces"), row(2, "Fine.")]
        let result = event { model.autoFixHygiene(in: .subCompare(sessionID: model.subCompareSessionID), undoManager: $0) }
        #expect(result == HygieneFixResult(fixed: 1) && model.subCompareRows.map(\.masterText) == ["Two spaces", "Fine."])
        undo.undo()
        #expect(model.subCompareRows.map(\.masterText) == ["Two  spaces", "Fine."])
    }
}

private extension AppModel {
    func setCueZoneForTest(_ uid: UUID, top: Bool) -> Bool {
        guard let cue = fetchCue(uid: uid) else { return false }
        cue.zoneRaw = top ? ZoneKind.top.rawValue : ZoneKind.bottom.rawValue
        return (try? container.mainContext.save()) != nil
    }
}

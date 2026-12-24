import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// Flagged Review as a person uses it: its buttons, its list and `⌘Z`.
@Suite("19e-2 Flagged Review: auto-advance, Sign and Noise", .serialized, .onScreen)
@MainActor
struct FlaggedReviewFlowTests {
    enum Action: String, CaseIterable { case verify = "Verify & Next", delete = "Delete", noise = "Noise" }

    private static func page(lines: Int = 3, linked: Bool = false) throws -> Page {
        let page = try Page(lines: lines, mode: .detailed), model = page.model
        for cue in page.cues { cue.flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue }
        let job = try #require(model.fetchJobs().first)
        if linked {
            model.addPreset(name: "Kagari Station")
            let preset = try #require(model.fetchPresets().first)
            (job.presetUID, job.presetName) = (preset.uid, preset.name)
        }
        try page.container.mainContext.save()
        model.updateFlaggedCount(for: job.uid)
        model.sidebar = .flaggedReview
        model.reviewFilter = .flaggedOnly
        page.show(
            ZStack(alignment: .bottom) {
                FlaggedReviewPage()
                NoiseNoticeBar()
            },
            size: CGSize(width: 1_000, height: 1_400)
        )
        return page
    }

    private func select(_ cue: UUID, on page: Page) async throws {
        page.model.selectedCueUID = cue
        try await page.wait("The page lists its lines") { page.model.flaggedReviewRows.contains(cue) }
        try await page.settle()
    }

    /// One click or key is one undo step. The window of a test gets no real events, which would tell the undo manager.
    private func event(_ page: Page, _ action: () async throws -> Void) async throws {
        let undo = try #require(page.window.undoManager)
        while undo.groupingLevel > 0 { undo.endUndoGrouping() }
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        try await action()
    }

    private func undo(_ page: Page) throws { try #require(page.window.undoManager).undo() }

    private func isDone(_ action: Action, _ uid: UUID, _ page: Page) -> Bool {
        let cue = page.model.fetchCue(uid: uid)
        return switch action {
        case .verify: cue?.isVerified == true
        case .delete: cue == nil
        case .noise: cue?.isNoise == true
        }
    }

    // MARK: Auto-advance

    @Test("Acting on a line goes on to the next one, or at the end to the new last one, and ⌘Z selects the line again",
          arguments: Action.allCases, [1, 2])
    func advances(_ action: Action, place: Int) async throws {
        let page = try Self.page(), ids = page.cues.map(\.uid), uid = ids[place], next = place == 1 ? ids[2] : ids[1]
        defer { page.close() }
        try await select(uid, on: page)
        try await page.press(action.rawValue) { isDone(action, uid, page) && page.model.selectedCueUID == next }
        try await page.wait("The line leaves the list") { page.model.flaggedReviewRows == ids.filter { $0 != uid } }
        try await page.settle()
        #expect(page.model.selectedCueUID == next)
        #expect(page.model.fetchJobs().first?.flaggedCount == 2)

        try undo(page)
        try await page.wait("The line is back and selected") {
            !isDone(action, uid, page) && page.model.flaggedReviewRows == ids && page.model.selectedCueUID == uid
        }
        try await page.settle()
        #expect(page.model.selectedCueUID == uid)
        #expect(page.window.undoManager?.canUndo == false, "One step")
        try #require(page.window.undoManager).redo()
        try await page.wait("Redo goes on again") { isDone(action, uid, page) && page.model.selectedCueUID == next }
    }

    @Test("The last remaining line leaves a clean page, and ⌘Z brings it back selected", arguments: Action.allCases)
    func clearsLast(_ action: Action) async throws {
        let page = try Self.page(lines: 1), uid = page.cues[0].uid
        defer { page.close() }
        try await select(uid, on: page)
        try await page.press(action.rawValue) { isDone(action, uid, page) }
        try await page.wait("No details of a line that is gone") {
            page.buttons("Verify & Next").isEmpty
                && page.describes(action == .delete ? "No Cues to Review" : "All Flagged Cues Verified")
        }
        #expect(page.model.selectedCueUID == nil && page.model.flaggedReviewRows.isEmpty)
        try undo(page)
        try await page.wait("The line is back") { page.model.selectedCueUID == uid && !page.buttons("Verify & Next").isEmpty }
        try await page.settle()
        #expect(page.model.selectedCueUID == uid && page.model.flaggedReviewRows == [uid])
    }

    @Test("Going on stays in the filtered list, also from the Cue menu and before the list has redrawn")
    func followsFilter() async throws {
        let page = try Self.page(lines: 6), model = page.model, ids = page.cues.map(\.uid)
        defer { page.close() }
        page.cues[2].flagReasonsRaw = ""
        try page.container.mainContext.save()
        try await page.wait("Line 3 is not flagged") { model.flaggedReviewRows == ids.filter { $0 != ids[2] } }
        try await select(ids[1], on: page)
        let undo = page.window.undoManager
        model.deleteCue(uid: ids[1], undoManager: undo)
        #expect(model.selectedCueUID == ids[3])
        model.markSelectedCueAsNoise(undoManager: undo)
        #expect(model.selectedCueUID == ids[4])
        model.verifySelectedCue(undoManager: undo)
        #expect(model.selectedCueUID == ids[5])
        model.verifySelectedCue(undoManager: undo)
        #expect(model.selectedCueUID == ids[0], "The others are done already")
        try await page.wait("The list follows") { model.flaggedReviewRows == [ids[0]] }
    }

    @Test("In All Cues a verified last line stays selected")
    func keepsVerifiedLast() async throws {
        let page = try Self.page(), ids = page.cues.map(\.uid)
        defer { page.close() }
        page.model.reviewFilter = .allCues
        try await select(ids[2], on: page)
        try await page.press("Verify & Next") { page.cues[2].isVerified }
        #expect(page.model.selectedCueUID == ids[2])
    }

    @Test("A locked line is neither deleted nor marked", arguments: [CueLockFlags.text, .startTime, .all])
    func respectsLocks(_ locks: CueLockFlags) async throws {
        let page = try Self.page(linked: true), cue = page.cues[1], model = page.model
        defer { page.close() }
        cue.cueLocks = locks
        try page.container.mainContext.save()
        try await select(cue.uid, on: page)
        #expect(page.isEnabled("Noise") == false)
        #expect(!page.buttons("Unlock this cue to mark it as noise").isEmpty)
        model.markSelectedCueAsNoise(undoManager: page.window.undoManager)
        model.deleteCue(uid: cue.uid, undoManager: page.window.undoManager)
        #expect(!cue.isNoise && model.selectedCueUID == cue.uid && model.fetchCues().count == 3)
        #expect(model.fetchPresets().allSatisfy(\.showNoise.isEmpty) && model.noiseNotice == nil)
    }

    // MARK: Sign

    @Test("Sign tags the line in place, and ⌘Z takes it back in one step", arguments: [ReviewFilter.flaggedOnly, .typeset])
    func togglesSign(_ filter: ReviewFilter) async throws {
        let page = try Self.page(), cue = page.cues[1], ids = page.cues.map(\.uid)
        defer { page.close() }
        for other in page.cues where filter == .typeset { other.isSignMarked = true }
        try page.container.mainContext.save()
        page.model.reviewFilter = filter
        try await select(cue.uid, on: page)
        let before = cue.isSignMarked
        try await page.press("Sign") { cue.isSignMarked != before }
        try await page.settle()
        #expect(page.model.selectedCueUID == cue.uid && page.model.flaggedReviewRows == ids, "Also when the filter no longer matches")
        #expect(cue.isTaggedSign == !before)
        try undo(page)
        #expect(cue.isSignMarked == before && page.model.selectedCueUID == cue.uid)
        #expect(page.window.undoManager?.canUndo == false)
        try await page.wait("The button says so") {
            !page.buttons(before ? "Remove Sign Tag" : "Mark as Sign — onscreen text / typesetting").isEmpty
        }
    }

    @Test("Locked text keeps its sign tag, locked timing does not matter")
    func signRespectsLocks() async throws {
        let page = try Self.page(), cue = page.cues[1]
        defer { page.close() }
        cue.cueLocks = .text
        try await select(cue.uid, on: page)
        try await page.wait("The button is off") { page.isEnabled("Sign") == false }
        #expect(!page.model.setCueSign(true, uid: cue.uid, undoManager: page.window.undoManager) && !cue.isSignMarked)
        cue.cueLocks = [.startTime, .endTime]
        try await page.wait("The button is on") { page.isEnabled("Sign") == true }
        try await page.press("Sign") { cue.isSignMarked }
    }

    // MARK: Noise

    @Test("Noise in a linked episode says so, and its Undo restores the cue and removes the rule")
    func noticeUndo() async throws {
        let page = try Self.page(linked: true), cue = page.cues[1], preset = try #require(page.model.fetchPresets().first)
        defer { page.close() }
        try await select(cue.uid, on: page)
        #expect(!page.buttons("Delete and auto-ignore matching OCR text in future episodes of this show (⇧⌘N)").isEmpty)
        try await event(page) {
            try await page.press("Noise") { cue.isNoise && preset.showNoise.rules.map(\.text) == ["Line 2"] }
        }
        try await page.wait("The notice") { page.describes("Marked “Line 2” as show noise — auto-ignored in future episodes") }
        // Another edit in between stays.
        try await event(page) { _ = page.model.setCueSign(true, uid: page.cues[0].uid, undoManager: page.window.undoManager) }
        try await event(page) { try await page.press("Undo") { !cue.isNoise && preset.showNoise.isEmpty } }
        #expect(page.model.selectedCueUID == cue.uid && page.cues[0].isSignMarked && page.model.noiseNotice == nil)
        try undo(page)
        #expect(cue.isNoise && preset.showNoise.rules.count == 1 && page.cues[0].isSignMarked, "Undo in the notice is a step of its own")
        try undo(page)
        try undo(page)
        #expect(!cue.isNoise && preset.showNoise.isEmpty && !page.cues[0].isSignMarked)
    }

    @Test("Noise in an episode without a Show Preset stays there")
    func unlinkedNotice() async throws {
        let page = try Self.page(), cue = page.cues[0]
        defer { page.close() }
        page.model.addPreset(name: "Another Show")
        try await select(cue.uid, on: page)
        let help = "Delete as noise in this episode — link a Show Preset to auto-ignore across future episodes (⇧⌘N)"
        #expect(!page.buttons(help).isEmpty)
        try await page.press("Noise") { cue.isNoise }
        try await page.wait("The notice") {
            page.describes("Marked “Line 1” as noise in this episode — link a Show Preset to auto-ignore it")
        }
        #expect(page.model.fetchPresets().allSatisfy { $0.showNoiseJSON == nil })
        page.model.reviewFilter = .noise
        try await page.press("Restore") { !cue.isNoise }
    }

    @Test("The note about ignored lines shows them in the Noise filter")
    func ignoredNote() async throws {
        let page = try Self.page(linked: true), model = page.model, job = try #require(model.fetchJobs().first)
        defer { page.close() }
        let preset = try #require(model.fetchPresets().first)
        preset.showNoise = ShowNoiseRules([ShowNoiseRule(text: "LINE 2", zone: .bottom), ShowNoiseRule(text: "line 3", zone: .bottom)])
        #expect(model.suppressShowNoise(in: job) == 2)
        try page.container.mainContext.save()
        try await page.wait("The note") { page.describes("Auto-ignored 2 show noise lines") }
        try await page.press("Show") { model.reviewFilter == .noise && model.flaggedReviewRows == page.cues.dropFirst().map(\.uid) }
        try await page.press("Restore") { model.ignoredNoiseCounts[job.uid] == 1 }
        #expect(model.suppressShowNoise(in: job) == 0, "A restored line stays")
        try await page.press("Dismiss") { model.ignoredNoiseCounts.isEmpty }
    }

    @Test("Show Presets list every rule, to edit or delete it")
    func presetCard() async throws {
        let page = try Self.page(linked: true), model = page.model, preset = try #require(model.fetchPresets().first)
        defer { page.close() }
        preset.showNoise = ShowNoiseRules([ShowNoiseRule(text: "TOKYO MX", zone: .top), ShowNoiseRule(text: "BS11", zone: .top)])
        model.selectedPresetUID = preset.uid
        model.sidebar = .presetsGlossary
        page.show(PresetsGlossaryPage(), size: CGSize(width: 1_000, height: 3_000))
        try await page.press("Show Noise (2) · TOKYO MX, BS11") { !page.buttons("Delete show noise BS11").isEmpty }
        let field = try await page.field("TOKYO MX")
        page.window.makeFirstResponder(field)
        try #require(page.editor).insertText("AT-X", replacementRange: NSRange(location: 0, length: 8))
        try await page.wait("There is something to save") { model.presetDrafts.status == .unsaved }
        try await event(page) {
            try #require(page.editor).doCommand(by: #selector(NSResponder.insertNewline(_:)))
            try await page.wait("The new text is stored") { preset.showNoise.rules.map(\.text) == ["AT-X", "BS11"] }
        }
        try await event(page) {
            try await page.press("Delete show noise BS11") { preset.showNoise.rules.map(\.text) == ["AT-X"] }
        }
        try undo(page)
        #expect(preset.showNoise.rules.map(\.text) == ["AT-X", "BS11"])
    }
}

/// The rules from one episode to the next, without a page.
@Suite("19e-2 Show noise across episodes", .serialized)
@MainActor
struct ShowNoiseEpisodeTests {
    private let model: AppModel
    private let undo = UndoManager()
    private let preset: ShowPreset

    init() throws {
        _ = NSApplication.shared
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(
            container: container, audioOutputEnabled: false,
            assetsRootOverride: FileManager.default.temporaryDirectory.appending(path: "mls-19e2-\(UUID().uuidString)")
        )
        model.addPreset(name: "Kagari Station")
        preset = try #require(model.fetchPresets().first)
        model.sidebar = .flaggedReview
        undo.groupsByEvent = false
    }

    private func episode(_ number: Int, linked: Bool = true) -> ExtractionJob {
        let job = ExtractionJob(title: "Episode \(number)", sourcePath: "/tmp/offline-\(number).mkv", status: .completed)
        if linked { (job.presetUID, job.presetName) = (preset.uid, preset.name) }
        model.container.mainContext.insert(job)
        return job
    }

    private static let top = NormalizedRect(x: 0.7, y: 0.05, width: 0.2, height: 0.06)

    private func ingest(_ lines: [(String, NormalizedRect?)], into job: ExtractionJob) -> [CachedStage1Cue] {
        let cached = lines.enumerated().map { place, line in
            CachedStage1Cue(
                index: place + 1, startMs: place * 2_000, endMs: place * 2_000 + 900, zone: line.1 == nil ? .bottom : .top, rawText: line.0,
                effectiveCropRect: line.1
            )
        }
        model.syncSubtitleCues(from: cached, for: job)
        return cached
    }

    private func noise(of job: ExtractionJob) -> [String] { model.fetchCues(for: job.uid).filter(\.isNoise).map(\.engineAText) }

    @Test("Noise in one episode hides the text in the next, and ⌘Z takes back the cue and the rule")
    func acrossEpisodes() throws {
        let first = episode(1)
        _ = ingest([("TOKYO MX", Self.top), ("Wait for me!", nil)], into: first)
        let cue = try #require(model.fetchCues(for: first.uid).first)
        cue.editedText = "Edited since"
        model.selectedCueUID = cue.uid
        #expect(model.toggleNoise(uid: cue.uid, undoManager: undo))
        #expect(cue.isNoise && preset.showNoise.rules.map(\.text) == ["TOKYO MX"] && preset.showNoise.rules.first?.zone == .top)
        #expect(undo.undoActionName == "Mark as Noise")

        undo.undo()
        #expect(!cue.isNoise && preset.showNoise.isEmpty && model.selectedCueUID == cue.uid && !undo.canUndo && model.noiseNotice == nil)
        undo.redo()
        #expect(cue.isNoise && preset.showNoise.rules.count == 1)

        let second = episode(2)
        _ = ingest([("Tokyo MX.", Self.top), ("TOKYO MX", nil), ("I watch Tokyo MX", Self.top), ("Yes.", nil), ("tokyomx", Self.top)], into: second)
        #expect(noise(of: second) == ["Tokyo MX.", "tokyomx"])
        #expect(model.ignoredNoiseCounts == [second.uid: 2])

        // A deleted rule counts from the next run on.
        model.updatePresetShowNoise(.empty, for: preset.uid, actionName: "Delete Show Noise", undoManager: nil)
        #expect(noise(of: second).count == 2)
        _ = ingest([("TOKYO MX", Self.top)], into: second)
        #expect(noise(of: second).isEmpty && model.ignoredNoiseCounts.isEmpty)
    }

    @Test("A rule that was there before stays after ⌘Z")
    func keepsOldRule() throws {
        let old = ShowNoiseRule(text: "tokyo mx", zone: .top)
        let job = episode(1)
        _ = ingest([("TOKYO MX", Self.top)], into: job)
        preset.showNoise = ShowNoiseRules([old])
        let cue = try #require(model.fetchCues(for: job.uid).first)
        model.toggleNoise(uid: cue.uid, undoManager: undo)
        #expect(preset.showNoise.rules.map(\.id) == [old.id] && model.noiseNotice?.ruleID == nil && model.noiseNotice?.reach == .show)
        undo.undo()
        #expect(!cue.isNoise && preset.showNoise.rules.map(\.id) == [old.id])
    }

    @Test("Without a linked Show Preset, noise changes no preset")
    func unlinked() throws {
        let job = episode(1, linked: false)
        _ = ingest([("TOKYO MX", Self.top)], into: job)
        let cue = try #require(model.fetchCues(for: job.uid).first)
        #expect(model.toggleNoise(uid: cue.uid, undoManager: undo))
        #expect(cue.isNoise && preset.showNoiseJSON == nil && model.noiseNotice?.reach == .episode)
        undo.undo()
        #expect(!cue.isNoise && preset.showNoiseJSON == nil)

        preset.showNoise = ShowNoiseRules([ShowNoiseRule(text: "TOKYO MX", zone: .top)])
        let other = episode(2, linked: false)
        _ = ingest([("TOKYO MX", Self.top)], into: other)
        #expect(noise(of: other).isEmpty)
    }

    @Test("Symbols alone are noise only here")
    func symbols() throws {
        let job = episode(1)
        _ = ingest([("♪", nil)], into: job)
        let cue = try #require(model.fetchCues(for: job.uid).first)
        model.toggleNoise(uid: cue.uid, undoManager: undo)
        #expect(cue.isNoise && preset.showNoise.isEmpty && model.noiseNotice?.reach == .unreadable)
    }

    @Test("The better reading of Stage 2 decides, and a restored line stays")
    func stage2() throws {
        preset.showNoise = ShowNoiseRules([ShowNoiseRule(text: "TOKYO MX", zone: .top)])
        let job = episode(2)
        let cached = ingest([("T0KY0 NX", Self.top), ("TOKYO MX", Self.top), ("Wait for me!", nil)], into: job)
        #expect(noise(of: job) == ["TOKYO MX"])
        let outputs = zip(cached, ["TOKYO MX", "TOKYO TOWER", "Wait for me!"]).map { CachedStage2Cue(id: $0.id.uuidString, text: $1) }
        #expect(model.applyStage2Outputs(outputs, to: job, stage1Cues: cached).noise == 1)
        #expect(noise(of: job) == ["T0KY0 NX"] && model.ignoredNoiseCounts[job.uid] == 1)

        let cue = try #require(model.fetchCues(for: job.uid).first)
        undo.beginUndoGrouping()
        #expect(model.toggleNoise(uid: cue.uid, undoManager: undo) && !cue.isNoise)
        undo.endUndoGrouping()
        #expect(preset.showNoise.rules.count == 1, "The show keeps its rule")
        model.applyStage2Outputs(outputs, to: job, stage1Cues: cached)
        #expect(noise(of: job).isEmpty)
    }

    @Test("Presets from before have no noise, and rules travel with copies, deletions, bundles and project archives")
    func presets() throws {
        #expect(preset.showNoiseJSON == nil && preset.showNoise.isEmpty && preset.snapshot.showNoise == nil)
        let old = try JSONEncoder().encode(preset.shareableBundle), archived = try JSONEncoder().encode(ArchivedShowPreset(record: preset))
        #expect(!String(decoding: old, as: UTF8.self).contains("showNoise") && !String(decoding: archived, as: UTF8.self).contains("showNoise"))
        #expect(try JSONDecoder().decode(ShowPresetBundle.self, from: old).showNoise == nil)
        #expect(try JSONDecoder().decode(ArchivedShowPreset.self, from: archived).showNoise == nil)
        preset.showNoiseJSON = "not JSON"
        #expect(preset.showNoise.isEmpty)

        let rules = ShowNoiseRules([ShowNoiseRule(text: "TOKYO MX", zone: .top, savedAt: Date(timeIntervalSinceReferenceDate: 1))])
        preset.showNoise = rules
        #expect(try JSONDecoder().decode(ShowPresetBundle.self, from: JSONEncoder().encode(preset.shareableBundle)).showNoise == rules)
        #expect(ShowPreset(archived: ArchivedShowPreset(record: preset)).showNoise == rules)
        let copy = model.duplicatePreset(uid: preset.uid)
        #expect(model.fetchPresets().first { $0.uid == copy }?.showNoise == rules)
        let uid = preset.uid
        undo.beginUndoGrouping()
        model.deletePreset(uid: uid, undoManager: undo)
        undo.endUndoGrouping()
        undo.undo()
        #expect(model.fetchPresets().first { $0.uid == uid }?.showNoise == rules)
    }
}

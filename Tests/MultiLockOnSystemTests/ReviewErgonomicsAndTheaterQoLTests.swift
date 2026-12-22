import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import Testing

@Suite("12-21b Review Ergonomics, Locks, Rendered-Width Rewrap, Pop-Out Monitor & Theater QC QoL", .serialized)
struct ReviewErgonomicsAndTheaterQoLTests {

    @MainActor
    private static func makeInMemoryModel() throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let root = FileManager.default.temporaryDirectory.appending(path: "MLS-Tests-\(UUID().uuidString)")
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
    }

    // MARK: - 1. Intelligent Cue Splitting (Latin, Japanese, ASS Tag Preservation, Scene-Cut Snapping, Lock Blocking)

    @Test("IntelligentCueSplitEngine splits Latin and Japanese clauses safely while preserving ASS override blocks and \\N")
    func intelligentSplitLanguageAndASSTags() throws {
        // Latin multi-sentence with leading alignment/italic override tags
        let latinCue = IntelligentCueSplitInput(
            startMs: 10_000,
            endMs: 14_000,
            text: "{\\an8\\i1}Wait for me by the station! I will bring the umbrella right away."
        )
        let latinPreview = IntelligentCueSplitEngine.preview(cue: latinCue)
        #expect(latinPreview.canApply)
        #expect(!latinPreview.blockedByLock)
        #expect(latinPreview.snappedToSceneCutMs == nil)

        let firstLatin = try #require(latinPreview.firstHalf)
        let secondLatin = try #require(latinPreview.secondHalf)
        #expect(firstLatin.text.hasPrefix("{\\an8\\i1}"))
        #expect(secondLatin.text.hasPrefix("{\\an8\\i1}"))
        #expect(firstLatin.text.contains("station!"))
        #expect(secondLatin.text.contains("umbrella"))
        #expect(firstLatin.startMs == 10_000)
        #expect(firstLatin.endMs == secondLatin.startMs)
        #expect(secondLatin.endMs == 14_000)
        #expect(firstLatin.durationMs >= 500 && secondLatin.durationMs >= 500)

        // Japanese sentence boundary (`。`) + explicit `\N` preservation without splitting mid-tag
        let jpCue = IntelligentCueSplitInput(
            startMs: 20_000,
            endMs: 24_000,
            text: "{\\fnHiragino Sans}駅で待っていてください。今すぐ傘を持って行きます。"
        )
        let jpPreview = IntelligentCueSplitEngine.preview(cue: jpCue)
        #expect(jpPreview.canApply)
        let jpFirst = try #require(jpPreview.firstHalf)
        let jpSecond = try #require(jpPreview.secondHalf)
        #expect(jpFirst.text == "{\\fnHiragino Sans}駅で待っていてください。")
        #expect(jpSecond.text == "{\\fnHiragino Sans}今すぐ傘を持って行きます。")

        // Inline tag safety: never split inside `{...}`
        let inlineTagCue = IntelligentCueSplitInput(
            startMs: 30_000,
            endMs: 34_000,
            text: "First clause here, {\\c&H00FFFF&}second clause here."
        )
        let inlinePreview = IntelligentCueSplitEngine.preview(cue: inlineTagCue)
        let inlineFirst = try #require(inlinePreview.firstHalf)
        let inlineSecond = try #require(inlinePreview.secondHalf)
        #expect(!inlineFirst.text.contains("{") || inlineFirst.text.contains("}"))
        #expect(inlineSecond.text.contains("{\\c&H00FFFF&}"))
    }

    @Test("IntelligentCueSplitEngine snaps to nearby VisualScanner scene cuts, avoids < 500 ms slivers, and blocks locked cues")
    func intelligentSplitSceneCutsAndLocks() throws {
        let cue = IntelligentCueSplitInput(
            startMs: 10_000,
            endMs: 14_000,
            text: "We have to move now. The door is closing behind us."
        )

        // Scene cut near proportional midpoint (12,000 ms) at 11,800 ms snaps cleanly with no overlap
        let snapped = IntelligentCueSplitEngine.preview(
            cue: cue,
            sceneCutsMs: [9_500, 11_800, 15_000],
            options: IntelligentCueSplitOptions(minPartDurationMs: 500, sceneCutSnapToleranceMs: 600, sceneCutLeadInMs: 40)
        )
        #expect(snapped.canApply)
        #expect(snapped.snappedToSceneCutMs == 11_800)
        #expect(snapped.firstHalf?.endMs == 11_760)
        #expect(snapped.secondHalf?.startMs == 11_800)
        #expect((snapped.firstHalf?.durationMs ?? 0) >= 500)
        #expect((snapped.secondHalf?.durationMs ?? 0) >= 500)

        // Scene cut creating a < 500 ms sliver (10,200 ms) is ignored in favor of proportional timing
        let sliverGuard = IntelligentCueSplitEngine.preview(
            cue: cue,
            sceneCutsMs: [10_200, 13_800],
            options: IntelligentCueSplitOptions(minPartDurationMs: 500, sceneCutSnapToleranceMs: 2_500)
        )
        #expect(sliverGuard.canApply)
        #expect(sliverGuard.snappedToSceneCutMs == nil)
        #expect((sliverGuard.firstHalf?.durationMs ?? 0) >= 500)
        #expect((sliverGuard.secondHalf?.durationMs ?? 0) >= 500)

        // Locked text, startTime, or endTime blocks split cleanly
        for lock in [CueLockFlags.text, CueLockFlags.startTime, CueLockFlags.endTime, CueLockFlags.all] {
            var lockedCue = cue
            lockedCue.locks = lock
            let blocked = IntelligentCueSplitEngine.preview(cue: lockedCue)
            #expect(blocked.blockedByLock)
            #expect(!blocked.canApply)
            #expect(blocked.firstHalf == nil)
            #expect(blocked.secondHalf == nil)
        }
    }

    // MARK: - 2. Rendered Pixel-Width Measurement & Width-Aware Smart Rewrap

    @Test("RenderedWidthMeasureEngine measures CoreText widths headlessly and SubtitleRewrapper splits wide lines while keeping nil profile backward-compatible")
    func renderedPixelWidthAndRewrapHints() throws {
        var profile = ASSStyleStarterPreset.cleanStreaming.profile
        profile.defaultStyle.fontName = "Helvetica Neue"
        profile.defaultStyle.fontSize = 72
        profile.defaultStyle.marginL = 120
        profile.defaultStyle.marginR = 120

        let shortReport = RenderedWidthMeasureEngine.measureCue("Hello there.", profile: profile, playResX: 1920, playResY: 1080)
        let wideText = "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW"
        let wideReport = RenderedWidthMeasureEngine.measureCue(wideText, profile: profile, playResX: 1920, playResY: 1080)

        #expect(shortReport.availableSafeWidthPx == 1680)
        #expect(!shortReport.exceedsRenderedWidth)
        #expect(shortReport.primaryOverflowHint == nil)

        #expect(wideReport.maxRenderedWidthPx > shortReport.maxRenderedWidthPx)
        #expect(wideReport.exceedsRenderedWidth)
        #expect(wideReport.maxWidthUtilizationFraction > 1.0)
        #expect(wideReport.primaryOverflowHint?.contains("Line 1:") == true)
        #expect(wideReport.primaryOverflowHint?.contains("% of safe width") == true)

        // 27-char wide line: fits 42-char character limit when `assStyleProfile == nil`,
        // but overflows safe pixel width at large 84pt font with wide margins when `assStyleProfile != nil`.
        var largeProfile = profile
        largeProfile.defaultStyle.fontSize = 84
        largeProfile.defaultStyle.marginL = 220
        largeProfile.defaultStyle.marginR = 220

        let wideDialogue = SubtitleRewrapInput(
            id: UUID(),
            startMs: 1_000,
            endMs: 5_000,
            text: "MMMMMM MMMMMM MMMMMM MMMMMM" // 27 chars (< 42)
        )

        // Backward-compatible nil profile: no proposal because 34 <= 42 chars
        let charOnlyProposals = SubtitleRewrapper.propose(
            [wideDialogue],
            options: SubtitleRewrapOptions(maxLineLength: 42, assStyleProfile: nil)
        )
        #expect(charOnlyProposals.isEmpty)

        // Width-aware profile: detects rendered pixel overflow and splits cleanly into 2 balanced lines
        let widthProposals = SubtitleRewrapper.propose(
            [wideDialogue],
            options: SubtitleRewrapOptions(maxLineLength: 42, assStyleProfile: largeProfile, playResX: 1920, playResY: 1080)
        )
        let proposal = try #require(widthProposals.first)
        #expect(proposal.reasons.contains(.exceedsRenderedWidth))
        #expect(proposal.after.lineCount == 2)
        #expect((proposal.before.maxWidthUtilizationFraction ?? 0) > 1.0)
        #expect((proposal.after.maxWidthUtilizationFraction ?? 2.0) <= 1.0)
        #expect(proposal.before.renderedWidthOverflowHint != nil)
    }

    // MARK: - 3. Independent CueLockFlags Persistence, Batch Enforcement & Fingerprint Isolation

    @Test("Independent CueLockFlags protect text vs timing across Smart Rewrap, Find & Replace, QC Fix-It, and Bulk Shift without fingerprint churn")
    @MainActor
    func cueLockFlagsBatchEnforcementAndFingerprintIsolation() throws {
        let model = try Self.makeInMemoryModel()
        let undoManager = UndoManager()

        let preset = ShowPreset(name: "Lock Test Show")
        model.container.mainContext.insert(preset)
        let job = ExtractionJob(title: "Ep 01", sourcePath: "/tmp/ep01.mkv", presetUID: preset.uid, presetName: preset.name)
        model.container.mainContext.insert(job)

        let textLockedCue = SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 1_000, endMs: 4_000,
            engineAText: "A", engineBText: "B",
            editedText: "This is an extraordinarily long locked subtitle line with  double spaces and。「quotes」"
        )
        textLockedCue.cueLocks = .text

        let timingLockedCue = SubtitleCue(
            jobUID: job.uid, index: 2, startMs: 5_000, endMs: 8_000,
            engineAText: "A", engineBText: "B",
            editedText: "This unlocked text line has  double spaces and should be fixed by batch tools."
        )
        timingLockedCue.cueLocks = [.startTime, .endTime]

        model.container.mainContext.insert(textLockedCue)
        model.container.mainContext.insert(timingLockedCue)
        try model.container.mainContext.save()

        // Capture fingerprints BEFORE toggling locks
        let presetSnapshotBefore = ShowPresetSnapshot(
            sourceLanguage: preset.sourceLanguage,
            bottomZone: preset.bottomZone,
            hasTopZone: preset.hasTopZone,
            topZone: preset.topZone,
            exclusionMasks: preset.exclusionMasks,
            styleSampleFilenames: [],
            timingRules: preset.timingRules,
            glossaryEntries: preset.glossaryEntries,
            assStyleProfile: preset.assStyleProfile
        )
        let presetFPBefore = ShowPresetFingerprint.presetHash(snapshot: presetSnapshotBefore)
        let snapshotsBefore = [CheckpointCueSnapshot(record: textLockedCue), CheckpointCueSnapshot(record: timingLockedCue)]
        let masteringFPBefore = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(
                subtitleRevision: EpisodeExportRecord.computeSubtitleRevision(cues: snapshotsBefore),
                assStyleOptions: preset.assStyleOptions,
                assStyleProfile: preset.assStyleProfile,
                staffCredits: preset.staffCredits
            )
        )

        // Toggle lock via AppModel undoable action and verify fingerprints remain 100% identical
        model.toggleCueTimingLock(uid: textLockedCue.uid, undoManager: undoManager)
        #expect(textLockedCue.cueLocks.contains(.text))
        #expect(textLockedCue.cueLocks.isTimingLocked)
        undoManager.undo()
        #expect(textLockedCue.cueLocks == .text)

        let presetSnapshotAfter = ShowPresetSnapshot(
            sourceLanguage: preset.sourceLanguage,
            bottomZone: preset.bottomZone,
            hasTopZone: preset.hasTopZone,
            topZone: preset.topZone,
            exclusionMasks: preset.exclusionMasks,
            styleSampleFilenames: [],
            timingRules: preset.timingRules,
            glossaryEntries: preset.glossaryEntries,
            assStyleProfile: preset.assStyleProfile
        )
        let presetFPAfter = ShowPresetFingerprint.presetHash(snapshot: presetSnapshotAfter)
        let snapshotsAfter = [CheckpointCueSnapshot(record: textLockedCue), CheckpointCueSnapshot(record: timingLockedCue)]
        let masteringFPAfter = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(
                subtitleRevision: EpisodeExportRecord.computeSubtitleRevision(cues: snapshotsAfter),
                assStyleOptions: preset.assStyleOptions,
                assStyleProfile: preset.assStyleProfile,
                staffCredits: preset.staffCredits
            )
        )
        #expect(presetFPBefore == presetFPAfter)
        #expect(masteringFPBefore == masteringFPAfter)

        // A. Smart Rewrap: skips text-locked cue, proposes timing-locked cue (text unlocked!), reports skippedLockedCount == 1
        let rewrapResult = SubtitleRewrapper.proposeWithLockReport(model.smartRewrapInputs(forJob: job.uid))
        #expect(rewrapResult.skippedLockedCount == 1)
        #expect(!rewrapResult.proposals.contains(where: { $0.id == textLockedCue.uid }))
        #expect(rewrapResult.proposals.contains(where: { $0.id == timingLockedCue.uid }))

        // B. Find & Replace: skips text-locked cue, matches timing-locked cue, reports skippedLockedCount == 1
        let frItems = [
            FindReplaceItem(id: textLockedCue.uid, cueIndex: 1, startMs: 1_000, text: textLockedCue.editedText, episodeID: job.uid, locks: textLockedCue.cueLocks),
            FindReplaceItem(id: timingLockedCue.uid, cueIndex: 2, startMs: 5_000, text: timingLockedCue.editedText, episodeID: job.uid, locks: timingLockedCue.cueLocks),
        ]
        let frPreview = ASSTagSafeReplaceEngine.preview(frItems, query: "  ", replacement: " ", options: FindReplaceOptions())
        #expect(frPreview.skippedLockedCount == 1)
        #expect(frPreview.proposals.count == 1)
        #expect(frPreview.proposals[0].cueID == timingLockedCue.uid)

        // C. QC Fix-It: skips text-locked cue's text fixes, proposes timing-locked cue, reports skippedLockedCount == 1
        let qcBatch = SubtitleQCFixEngine.proposalsWithLockReport(for: model.qcInputs(forJob: job.uid))
        #expect(qcBatch.skippedLockedCount == 1)
        #expect(!qcBatch.proposals.contains(where: { $0.cueID == textLockedCue.uid }))
        #expect(qcBatch.proposals.contains(where: { $0.cueID == timingLockedCue.uid }))

        // D. Bulk timing shift: text-locked cue CAN be shifted; timing-locked cue CANNOT be shifted!
        let originalTextLocked = textLockedCue.editedText
        let appliedTimings = model.applyBatchCueTimings(
            [
                (uid: textLockedCue.uid, startMs: 1_500, endMs: 4_500),
                (uid: timingLockedCue.uid, startMs: 5_500, endMs: 8_500),
            ],
            actionName: "Bulk Timing Shift",
            undoManager: undoManager
        )
        #expect(appliedTimings == 1)
        #expect(model.lastBatchSkippedLockedCount == 1)
        #expect(textLockedCue.startMs == 1_500 && textLockedCue.endMs == 4_500)
        #expect(textLockedCue.editedText == originalTextLocked)
        #expect(timingLockedCue.startMs == 5_000 && timingLockedCue.endMs == 8_000)

        // E. SubCompareRow Codable backward-compatibility for `cueLocksRawValue`
        let row = SubCompareRow(
            rowIndex: 1, cells: [:], status: .identical,
            masterText: "Locked row", masterStartMs: 1_000, masterEndMs: 2_000
        )
        var lockedRow = row
        lockedRow.cueLocks = [.text, .startTime]
        let encoded = try JSONEncoder().encode(lockedRow)
        let decoded = try JSONDecoder().decode(SubCompareRow.self, from: encoded)
        #expect(decoded.cueLocks == [.text, .startTime])
        #expect(decoded.cueLocksRawValue == lockedRow.cueLocksRawValue)
    }

    // MARK: - 4. Theater QC QoL & Pure-Swift GameController Mapping

    @Test("Theater QC QoL handles Replay -5 s clamping, Loop Current Cue bounds, Quick-Mark Note Without Pausing, and GameController mapping")
    @MainActor
    func theaterQCQoLAndGamepadMapping() async throws {
        // Replay -5 s clamping at 0 ms and upper duration bound
        #expect(TheaterQCEngine.replayTargetMs(from: 2_200, deltaMs: -5_000, durationMs: 60_000) == 0)
        #expect(TheaterQCEngine.replayTargetMs(from: 12_500, deltaMs: -5_000, durationMs: 60_000) == 7_500)
        #expect(TheaterQCEngine.replayTargetMs(from: 58_000, deltaMs: 5_000, durationMs: 60_000) == 60_000)

        // Loop Current Cue bounds with ±300 ms padding clamped at 0 ms
        let earlyCue = TheaterQCCueSpan(id: UUID(), startMs: 150, endMs: 2_100, text: "Opening line")
        let earlyBounds = TheaterQCEngine.loopCueBounds(for: earlyCue, paddingMs: 300, durationMs: 60_000)
        #expect(earlyBounds == 0...2_400)

        let midCue = TheaterQCCueSpan(id: UUID(), startMs: 10_000, endMs: 12_500, text: "Mid line")
        let midBounds = TheaterQCEngine.loopCueBounds(for: midCue, paddingMs: 300, durationMs: 60_000)
        #expect(midBounds == 9_700...12_800)

        // Pure-Swift GameController mapping covers all 8 controls deterministically
        #expect(TheaterQCEngine.action(for: .buttonA) == .playPause)
        #expect(TheaterQCEngine.action(for: .buttonB) == .quickMarkNote)
        #expect(TheaterQCEngine.action(for: .buttonX) == .flipTrack)
        #expect(TheaterQCEngine.action(for: .buttonY) == .toggleLoopCue)
        #expect(TheaterQCEngine.action(for: .leftShoulder) == .replayBack5s)
        #expect(TheaterQCEngine.action(for: .rightShoulder) == .skipForward5s)
        #expect(TheaterQCEngine.action(for: .dpadLeft) == .previousCueOrRange)
        #expect(TheaterQCEngine.action(for: .dpadRight) == .nextCueOrRange)

        // Quick-Mark Note Without Pausing: preserves active playing state & persists under Projects/<id>/theater_qc/
        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "mls-21b-theater-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let model = try Self.makeInMemoryModel()
        let job = ExtractionJob(title: "Theater Ep", sourcePath: "/tmp/theater_ep.mkv")
        model.container.mainContext.insert(job)
        let cue = SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 40_000, endMs: 43_000,
            engineAText: "Line", engineBText: "Line", editedText: "Quick-mark test line"
        )
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()

        let store = TheaterQCNoteStore.forJob(job.uid, rootDirectory: tempRoot)
        let session = TheaterQCSession(
            scope: .job(job.uid),
            title: job.title,
            mediaURL: URL(fileURLWithPath: "/tmp/theater_ep.mkv"),
            store: store
        )
        let span = TheaterQCCueSpan(id: cue.uid, startMs: 40_000, endMs: 43_000, text: cue.editedText)
        session.slots = TheaterTrackSlotPair(
            source: .single,
            a: TheaterTrackSlot(label: "English", badge: "eng", script: "", cues: [span])
        )
        session.notesLoaded = true
        session.playerOpened = true
        model.theaterQC = session
        model.theaterQCPlayer.setPreviewState(
            videoTitle: "theater_ep.mkv",
            currentMs: 41_240,
            durationMs: 120_000,
            isPlaying: true
        )

        let undoManager = UndoManager()
        let marked = try #require(model.quickMarkTheaterQCNote(undoManager: undoManager))

        // Must NOT pause playback!
        #expect(model.theaterQCPlayer.isPlaying == true)
        #expect(marked.timestampMs == 41_240)
        #expect(marked.cueID == cue.uid)
        // The note count on the QC Notes button is the feedback, so nothing pops up.
        #expect(session.transientPill == nil && session.notes.map(\.id) == [marked.id])
        #expect(cue.isBookmarked == true)

        // Persisted under Projects/<id>/theater_qc/theater_qc_notes.json
        await model.waitForCacheWrites()
        let persisted = try store.load()
        try #require(persisted.count == 1)
        #expect(persisted[0].id == marked.id)
        #expect(store.notesURL.path.contains("/Projects/\(job.uid.uuidString)/theater_qc/"))

        model.closeTheaterQC()
    }

    // MARK: - 5. Multi-Monitor Pop-Out Registry, Context Rail Neighborhood & App Invariants

    @Test("Multi-Monitor Pop-Out player registers in AppModel.playbackControllers, pauses inline players, and tears down cleanly")
    @MainActor
    func popOutMonitorRegistryAndInvariants() async throws {
        let model = try Self.makeInMemoryModel()

        // Pop-out controller MUST be registered in AppModel.playbackControllers
        #expect(model.playbackControllers.contains(where: { $0 === model.popOutPlayer }))

        // Start inline preview player, then pop out: inline player MUST pause so two audio streams never play
        model.subComparePlayer.setPreviewState(videoTitle: "ep01.mkv", currentMs: 10_000, durationMs: 60_000, isPlaying: true)
        #expect(model.subComparePlayer.isPlaying == true)

        model.pauseOtherPlaybackControllers(except: model.popOutPlayer)
        #expect(model.subComparePlayer.isPlaying == false)

        // Pop-out close tears down cleanly with no stale state
        model.popOutMonitorMode = .videoPlayer(title: "Ep 01", activeCueText: "Hello")
        model.isPopOutMonitorOpen = true
        model.handlePopOutMonitorWindowClosed()
        await model.popOutTeardownTask?.value

        #expect(model.popOutMonitorMode == nil)
        #expect(model.isPopOutMonitorOpen == false)
        #expect(model.popOutPlayer.isFileLoaded == false)
        #expect(model.popOutPlayer.loadedVideoURL == nil)

        await model.teardownAllPlaybackControllers()

        // Context Rail neighborhood returns 2 previous + active + 2 next
        let allRailCues = (1...7).map { i in
            ReviewContextRailCue(
                id: UUID(), index: i, startMs: i * 2_000, endMs: i * 2_000 + 1_500,
                text: "Line \(i)", speakerLabel: "", locks: [], isSelected: false
            )
        }
        let neighborhood = ReviewContextRailCue.neighborhood(around: allRailCues[3].id, in: allRailCues, radius: 2)
        #expect(neighborhood.map(\.index) == [2, 3, 4, 5, 6])
        #expect(neighborhood.first(where: \.isSelected)?.index == 4)

        // Preserve 9 sidebar tabs & ⌘K palette
        #expect(SidebarItem.allCases.count == 9)
        let cmdK = KeyboardShortcutsCatalog.allEntries.filter { $0.keyCaps == ["⌘", "K"] }
        #expect(cmdK.map(\.id) == ["view.command-palette"])
    }
    @Test("A2-19 and A2-30 split compares live state and replays stable cue identities")
    @MainActor func splitHistory() throws {
        let model = try Self.makeInMemoryModel()
        let job = ExtractionJob(title: "Split", sourcePath: "")
        let text = "Wait for me by the station! I will bring the umbrella right away."
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1000, endMs: 5000, engineAText: "A",
                              engineBText: "B", editedText: text, sttOriginal: "original")
        cue.userApprovedTiming = true
        cue.userApprovedText = true
        cue.stage2Confidence = 0.32
        model.container.mainContext.insert(job)
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()
        let preview = IntelligentCueSplitEngine.preview(cue: .init(id: cue.uid, startMs: 1000, endMs: 5000, text: text))
        let undo = UndoManager()
        undo.groupsByEvent = false
        cue.editedText = "local"
        #expect(model.applyIntelligentCueSplit(preview, forJob: job.uid, undoManager: undo) == nil)
        #expect(cue.editedText == "local" && !undo.canUndo && model.lastBatchSkippedStaleCount == 1)
        cue.editedText = text
        cue.endMs = 5100
        #expect(model.applyIntelligentCueSplit(preview, forJob: job.uid) == nil)
        cue.endMs = 5000
        try model.container.mainContext.save()
        let original = CueEditState(cue)
        undo.beginUndoGrouping()
        let inserted = try #require(model.applyIntelligentCueSplit(preview, forJob: job.uid, undoManager: undo))
        undo.endUndoGrouping()
        let after = model.fetchCues(for: job.uid).map(CueEditState.init)
        #expect(after.count == 2 && after.last?.record.uid == inserted)
        undo.undo()
        #expect(model.fetchCues(for: job.uid).map(CueEditState.init) == [original] && !undo.canUndo)
        undo.redo()
        #expect(model.fetchCues(for: job.uid).map(CueEditState.init) == after)
        undo.undo()
        #expect(model.fetchCues(for: job.uid).map(CueEditState.init) == [original])
    }

    @Test("A2-21 and A2-30 Sub Compare final locks and exact reciprocal batches", arguments: Array(0...7))
    @MainActor func subCompareLockMatrix(_ mask: Int) throws {
        let model = try Self.makeInMemoryModel()
        let locks = CueLockFlags(intRawValue: mask)
        let first = SubCompareTrackCell(trackID: UUID(), slotIndex: 0, cueIndices: [1], startMs: 250, endMs: 1800, text: "Pick")
        let second = SubCompareTrackCell(trackID: UUID(), slotIndex: 1, cueIndices: [1], startMs: 250, endMs: 1800, text: "Pick!")
        var row = SubCompareRow(rowIndex: 1, cells: [0: first, 1: second], status: .majorDiff,
                                masterText: "Original line", masterStartMs: 100, masterEndMs: 1400, originalCC: "source")
        row.cueLocks = locks
        var next = SubCompareRow(rowIndex: 2, cells: [:], status: .identical, masterText: "Next",
                                 masterStartMs: 2400, masterEndMs: 3400)
        next.timingSource = .autoTimed
        let original = [row, next]
        model.subCompareVerdicts[row.id] = .init(rowID: row.id, recommendedTrack: 1, confidence: .high,
                                                   mistranslationTracks: [], rationale: "test")
        func verify(_ blocked: Bool, configurationChange: Bool = false, operation: (UndoManager) -> Void) {
            model.subCompareRows = original
            model.subCompareTimingMode = .recommendedTrack
            model.subComparePinnedTimingSlot = nil
            let undo = UndoManager()
            // Leave blocked operations ungrouped so an empty test group cannot create an undo step.
            let expectsUndo = !blocked || configurationChange
            if expectsUndo {
                undo.groupsByEvent = false
                undo.beginUndoGrouping()
            }
            operation(undo)
            if expectsUndo { undo.endUndoGrouping() }
            let after = model.subCompareRows
            #expect(model.lastBatchSkippedLockedCount == (blocked ? 1 : 0))
            if blocked {
                #expect(after == original)
                if !configurationChange { #expect(!undo.canUndo); return }
            } else { #expect(after != original) }
            #expect(undo.canUndo)
            undo.undo()
            #expect(model.subCompareRows == original && !undo.canUndo)
            undo.redo()
            #expect(model.subCompareRows == after)
            undo.undo()
            #expect(model.subCompareRows == original)
        }
        verify(false) { model.toggleSubCompareMasterItalic(rowID: row.id, undoManager: $0) }
        verify(false) { model.toggleSubCompareMasterTopZone(rowID: row.id, undoManager: $0) }
        verify(locks.isTextLocked) {
            model.applySubComparePolishSuggestion(rowID: row.id, suggestion: .init(text: "Polished"), undoManager: $0)
        }
        model.subCompareTracks = [.init(slotIndex: 0, label: "A", cues: []), .init(slotIndex: 1, label: "B", cues: [])]
        verify(locks.isTextLocked) { _ = model.autoFillSubCompareConsensusRows(undoManager: $0) }
        model.subCompareTracks = []
        verify(locks.isTextLocked) { model.applyHighConfidenceSubComparePicks(undoManager: $0) }
        verify(locks.isTextLocked) { model.selectTrackForSubCompareRow(rowID: row.id, slot: 1, undoManager: $0) }
        for mode in SubCompareMasterTimingMode.allCases {
            verify(locks.isTimingLocked, configurationChange: true) {
                model.setSubCompareTimingMode(mode, pinnedSlot: 0, undoManager: $0)
            }
        }
        verify(locks.isTimingLocked) {
            model.applySubCompareRowTimingOverride(rowID: row.id, source: .manual, customStartMs: 1350, undoManager: $0)
        }
        verify(locks.isTimingLocked) {
            model.applySubCompareMagneticTimingEdits([.init(id: row.id, startMs: 1350, endMs: 1400)], mode: .trimStart, undoManager: $0)
        }
        verify(locks.isTimingLocked) {
            model.nudgeSubCompareRowTiming(rowID: row.id, deltaStartMs: 1250, deltaEndMs: 0, undoManager: $0)
        }
        verify(!locks.isEmpty) { model.splitSubCompareRow(rowID: row.id, undoManager: $0) }
        verify(!locks.isEmpty) { model.combineSubCompareRowWithNext(rowID: row.id, undoManager: $0) }
        verify(!locks.isEmpty) { model.deleteSubCompareRow(rowID: row.id, undoManager: $0) }
        let split = IntelligentCueSplitEngine.preview(cue: .init(id: row.id, startMs: 100, endMs: 1400, text: row.masterText))
        try #require(split.canApply)
        verify(!locks.isEmpty) { _ = model.applyIntelligentSubCompareRowSplit(split, undoManager: $0) }
        let expected = CheckpointCueSnapshot(row: row)
        var revised = expected
        revised.text = "Restored"
        revised.startMs += 50
        revised.endMs += 50
        let update = CheckpointCueUpdate(expected: expected, restored: revised, restoresText: true, restoresTiming: true)
        for plan in [CheckpointRestorePlan(updates: [update]), CheckpointRestorePlan(removals: [expected])] {
            verify(!locks.isEmpty) {
                _ = model.applySubCompareCheckpointRestore(plan, sessionID: model.subCompareSessionID, typography: nil,
                                                          actionName: "Restore", undoManager: $0)
            }
        }

        // The first auto-timed cue would be shortened to resolve an overlap.
        var overlap = row
        overlap.cells = [:]
        var neighbor = next
        neighbor.masterStartMs = 1000
        var skipped = Set<UUID>()
        let result = TimingRecommendationEngine.applyTimingMode(.autoTiming, rows: [overlap, neighbor], tracks: [],
            recommendedSlot: 0, minDisplayMs: 500, onLocked: { skipped.insert($0) })
        #expect(result[0].masterEndMs == (locks.canMutateEnd ? 1000 : 1400))
        #expect(skipped.count == (locks.canMutateEnd ? 0 : 1))
    }

    @Test("A2-21 job edits respect every cue lock combination", arguments: Array(0...7))
    @MainActor func jobLockMatrix(_ mask: Int) throws {
        let model = try Self.makeInMemoryModel()
        let job = ExtractionJob(title: "Lock", sourcePath: "", status: .completed)
        model.container.mainContext.insert(job)
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 0, endMs: 2000,
                              engineAText: "A", engineBText: "B", editedText: "Two words")
        let second = SubtitleCue(jobUID: job.uid, index: 2, startMs: 2500, endMs: 3500,
                                 engineAText: "Other", engineBText: "", editedText: "Other")
        let locks = CueLockFlags(intRawValue: mask)
        cue.cueLocks = locks
        model.container.mainContext.insert(cue)
        model.container.mainContext.insert(second)
        try model.container.mainContext.save()
        model.selectedJobUID = job.uid
        let id = cue.uid
        func snapshot() -> [CueEditState] { model.fetchCues(for: job.uid).map(CueEditState.init) }
        let original = snapshot()
        func verify(_ blocked: Bool, operation: (UndoManager) -> Void) {
            let undo = UndoManager()
            // Leave blocked operations ungrouped so an empty test group cannot create an undo step.
            let expectsUndo = !blocked
            if expectsUndo {
                undo.groupsByEvent = false
                undo.beginUndoGrouping()
            }
            operation(undo)
            if expectsUndo { undo.endUndoGrouping() }
            let after = snapshot()
            #expect(model.lastBatchSkippedLockedCount == (blocked ? 1 : 0))
            if blocked { #expect(after == original && !undo.canUndo); return }
            #expect(after != original && undo.canUndo)
            undo.undo()
            #expect(snapshot() == original && !undo.canUndo)
            undo.redo()
            #expect(snapshot() == after)
            undo.undo()
            #expect(snapshot() == original)
        }
        model.aiDraftsRows = [.init(id: id.uuidString, index: 1, startMs: 0, endMs: 2000, sourceText: "A",
                                    englishText: "Draft", romajiText: "test")]
        verify(locks.isTextLocked) { _ = model.commitAIDraftToActiveJob(undoManager: $0) }
        let split = IntelligentCueSplitEngine.preview(cue: .init(id: id, startMs: 0, endMs: 2000, text: cue.editedText))
        try #require(split.canApply)
        verify(!locks.isEmpty) { _ = model.applyIntelligentCueSplit(split, forJob: job.uid, undoManager: $0) }
        let expected = CheckpointCueSnapshot(record: cue)
        var revised = expected
        revised.text = "Checkpoint"
        revised.startMs = 200
        revised.endMs = 1800
        let update = CheckpointCueUpdate(expected: expected, restored: revised, restoresText: true, restoresTiming: true)
        for plan in [CheckpointRestorePlan(updates: [update]), CheckpointRestorePlan(removals: [expected])] {
            verify(!locks.isEmpty) {
                _ = model.applyJobCheckpointRestore(plan, jobUID: job.uid, typography: nil, actionName: "Restore", undoManager: $0)
            }
        }
        verify(!locks.isEmpty) { _ = model.splitCue(uid: id, undoManager: $0) }
        verify(!locks.canMutateTiming) { model.combineCueWithNext(uid: id, undoManager: $0) }
        verify(!locks.isEmpty) { model.deleteCue(uid: id, undoManager: $0) }
    }

    @Test("S15-01 Run Cleanup and Stage 2 reapply respect every cue lock combination", arguments: Array(0...7))
    @MainActor func cleanupLockMatrix(_ mask: Int) throws {
        let model = try Self.makeInMemoryModel()
        let job = ExtractionJob(title: "Cleanup", sourcePath: "", status: .completed)
        model.container.mainContext.insert(job)
        // Overlap resolution moves both boundaries of the second cue from [50, 300] to [100, 850].
        let previous = SubtitleCue(jobUID: job.uid, index: 1, startMs: 0, endMs: 1_500,
                                   engineAText: "Before", engineBText: "Before", editedText: "Before")
        let cue = SubtitleCue(jobUID: job.uid, index: 2, startMs: 50, endMs: 300,
                              engineAText: "Engine text", engineBText: "Engine text", editedText: "Reviewed line")
        let locks = CueLockFlags(intRawValue: mask)
        cue.cueLocks = locks
        model.container.mainContext.insert(previous)
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()

        // The cleanup after a stage keeps the times that Stage 1 found. Only Run Cleanup moves them.
        model.runStage3Cleanup(for: job.uid, checkUnknownTerms: false)
        #expect(cue.startMs == 50 && cue.endMs == 300)

        cue.editedText = "Reviewed line"
        model.runStage3Cleanup(for: job.uid, checkUnknownTerms: false, polishesTiming: true)
        #expect(cue.editedText == (locks.isTextLocked ? "Reviewed line" : "Engine text"))
        #expect(cue.startMs == (locks.canMutateStart ? 100 : 50))
        #expect(cue.endMs == (locks.canMutateEnd ? 850 : 300))
        #expect(model.lastBatchSkippedLockedCount == (locks.isEmpty ? 0 : 1))
        #expect(cue.cueLocks == locks)

        // Fresh OCR always refreshes the engine evidence, never a locked reviewed line.
        model.applyStage2Outputs([CachedStage2Cue(id: cue.uid.uuidString, text: "Fresh scan")], to: job)
        #expect(cue.engineBText == "Fresh scan")
        #expect(cue.editedText == (locks.isTextLocked ? "Reviewed line" : "Fresh scan"))
        #expect(cue.startMs < cue.endMs)
    }

}

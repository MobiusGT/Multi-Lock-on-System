import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// Regression tests of `19z` (`S-142`) for what the `19y` audit found in the app.
@MainActor
@Suite("Milestone 19z (S-142) — QC Gate State, Onboarding Safety, Speaker Tags, Sheet & Review Undo", .serialized)
final class Milestone19zAppTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "mls-19z-app-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let model: AppModel
    private let undo = UndoManager()
    private let job = ExtractionJob(title: "Episode 1", sourcePath: "", status: .completed)

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        undo.groupsByEvent = false
        container.mainContext.insert(job)
        try container.mainContext.save()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    // MARK: Helpers

    @discardableResult
    private func add(_ text: String, _ startMs: Int, _ endMs: Int, speaker: String = "", tag: String = "") throws -> SubtitleCue {
        let cue = SubtitleCue(
            jobUID: job.uid, index: model.fetchCues(for: job.uid).count + 1, startMs: startMs, endMs: endMs, engineAText: text, engineBText: "", editedText: text
        )
        (cue.sttSpeakerLabel, cue.sttRawSpeakerTag) = (speaker, tag)
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()
        return cue
    }

    /// Runs one action the way a button does.
    @discardableResult
    private func step<T>(_ action: () throws -> T) rethrows -> T {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        return try action()
    }

    private func speaker(_ cue: SubtitleCue) -> [String] { [cue.sttSpeakerLabel, cue.sttRawSpeakerTag] }

    private static func mapping(_ tag: String, _ name: String) -> MOSSSpeakerMappingEntry {
        MOSSSpeakerMappingEntry(canonicalTag: tag, target: .custom(name: name))
    }

    // MARK: - B-04, B-21 The gate

    private static func key(revision: UInt64 = 1, script: Int = 7, fonts: [String] = []) -> PreExportQCGate.Key {
        .init(revision: revision, offsetMs: 0, scriptHash: script, usesASSRendering: true, requiresAttachedFonts: false, fontPaths: fonts)
    }

    private static func report(_ ids: String..., severity: PreExportQCSeverity = .error) -> PreExportQCReport {
        PreExportQCReport(issues: ids.map {
            PreExportQCIssue(id: $0, severity: severity, category: .karaokeEventBudget, title: $0, detail: "", fixHint: "")
        }, fontCheckRan: true)
    }

    @Test("B-04, B-21: Export waits for a report about exactly the payload that it would write")
    func gateOpensOnlyForTheCheckedPayload() {
        var gate = PreExportQCGate()
        let key = Self.key(fonts: ["/a.ttf"])
        #expect(gate.phase == .notChecked && !gate.allowsExport(of: key) && !gate.allowsExport(of: nil))
        gate.start()
        #expect(gate.phase == .running && !gate.allowsExport(of: key))
        gate.finish(PreExportQCReport(), for: key)
        #expect(gate.allowsExport(of: key))

        // Another script with the same number of cues, or another font in place of the first one.
        #expect(!gate.allowsExport(of: Self.key(script: 8, fonts: ["/a.ttf"])))
        #expect(!gate.allowsExport(of: Self.key(fonts: ["/b.ttf"])))
        #expect(!gate.allowsExport(of: Self.key(revision: 2, fonts: ["/a.ttf"])))
        #expect(!gate.allowsExport(of: nil))
        gate.invalidate()
        #expect(!gate.allowsExport(of: key))
        // Warnings alone stop nothing.
        gate.finish(Self.report("font", severity: .warning), for: key)
        #expect(gate.allowsExport(of: key))
    }

    @Test("B-04: An override holds for the errors that were on screen, and ends when there are others")
    func overrideEndsWithOtherIssues() {
        var gate = PreExportQCGate()
        gate.finish(Self.report("a", "b"), for: Self.key())
        #expect(!gate.allowsExport(of: Self.key()))
        gate.isOverridden = true
        #expect(gate.allowsExport(of: Self.key()))

        gate.invalidate()
        gate.start()
        gate.finish(Self.report("b", "a"), for: Self.key(script: 8))
        #expect(gate.isOverridden && gate.allowsExport(of: Self.key(script: 8)))
        gate.finish(Self.report("a", "c"), for: Self.key(script: 9))
        #expect(!gate.isOverridden && !gate.allowsExport(of: Self.key(script: 9)))
        gate.isOverridden = true
        gate.finish(PreExportQCReport(), for: Self.key(script: 10))
        #expect(!gate.isOverridden && gate.allowsExport(of: Self.key(script: 10)))
    }

    @Test("B-04: A check that failed is no clean report, and needs its own override")
    func failedCheckBlocks() {
        var gate = PreExportQCGate()
        gate.finish(Self.report("a"), for: Self.key())
        gate.isOverridden = true
        gate.fail("The fonts could not be read.", for: Self.key())
        #expect(gate.phase == .failed("The fonts could not be read.") && !gate.isOverridden && !gate.allowsExport(of: Self.key()))
        gate.isOverridden = true
        #expect(gate.allowsExport(of: Self.key()) && !gate.allowsExport(of: Self.key(script: 8)))
        gate.finish(Self.report("a"), for: Self.key())
        #expect(!gate.isOverridden && !gate.allowsExport(of: Self.key()))
        // Without a payload there is nothing to check either.
        gate.fail("The script could not be made.", for: nil)
        #expect(!gate.allowsExport(of: nil))
    }

    // MARK: - B-06, B-22 Attached fonts

    /// A copy of Georgia with a name that no Mac has, so only the attachment can be what draws it.
    private func privateFont() throws -> URL {
        var data = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/Georgia.ttf"))
        for encoding in [String.Encoding.ascii, .utf16BigEndian] {
            let (old, new) = (try #require("Georgia".data(using: encoding)), try #require("Qeorgix".data(using: encoding)))
            while let range = data.range(of: old) { data.replaceSubrange(range, with: new) }
        }
        let url = root.appending(path: "Qeorgix.ttf")
        try data.write(to: url)
        return url
    }

    private static func check(_ rows: [String], fonts: [URL], carries: Bool) async throws -> [PreExportQCIssue] {
        let script = """
        [Script Info]
        PlayResX: 1280
        PlayResY: 720
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Qeorgix,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1
        Style: Unused In Text,NobodyHasThisFont,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text

        """ + rows.joined(separator: "\n")
        return try await PreExportQCRunner.evaluate(
            cues: [], assScript: script, importedKaraokeBlocks: [], globalTimingOffsetMs: 0, canvasWidth: 1280, canvasHeight: 720,
            fontPaths: fonts.map(\.path), requireSelfContainedFonts: carries
        ).issues(in: .fontAttachments)
    }

    @Test("B-06: An attached font that is not installed on this Mac is found, and only what the attachments lack is an error")
    func attachedFontsAreFound() async throws {
        let font = try privateFont(), plain = "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Hello there"
        #expect(try await Self.check([plain], fonts: [font], carries: true).isEmpty)
        // The font of the style is never seen here.
        let override = "Dialogue: 0,0:00:04.00,0:00:05.00,Unused In Text,,0,0,0,,{\\fnQeorgix}Hello"
        #expect(try await Self.check([plain, override], fonts: [font], carries: true).isEmpty)

        let without = try await Self.check([plain], fonts: [], carries: true)
        #expect(without.map(\.severity) == [.error] && without.first?.title.contains("Qeorgix") == true)
        #expect(try await Self.check([plain], fonts: [], carries: false).map(\.severity) == [.warning])
        // Georgia has no kanji.
        let kanji = try await Self.check([plain, "Dialogue: 0,0:00:07.00,0:00:09.00,Default,,0,0,0,,声"], fonts: [font], carries: false)
        #expect(kanji.map(\.severity) == [.error])
        #expect(kanji.first?.title == "Missing letters in font: Qeorgix" && kanji.first?.detail == "“Qeorgix” missing glyphs: 声.")
    }

    // MARK: - B-07, B-08, B-23, B-24 Onboarding

    @Test("B-07: Rooftop Signal keeps the songs that the user changed or deleted when it is opened again")
    func reopenedSampleKeepsSongs() throws {
        let sample = model.openOnboardingSampleEpisode(navigateToWorkspace: false)
        var songs = model.karaokeSongs(of: sample.uid)
        songs[0].name = "My Version"
        model.putKaraokeSongs(songs, of: sample.uid)
        model.openOnboardingSampleEpisode(navigateToWorkspace: false)
        #expect(model.karaokeSongs(of: sample.uid).map(\.name) == ["My Version"])

        model.putKaraokeSongs([], of: sample.uid)
        model.openOnboardingSampleEpisode(navigateToWorkspace: false)
        #expect(model.karaokeSongs(of: sample.uid).isEmpty)
    }

    @Test("B-08: The sample leaves a video or lyrics on the Karaoke page alone", arguments: [true, false])
    func sampleLeavesTheWorkspaceAlone(hasVideo: Bool) {
        let video = URL(filePath: "/tmp/my-song.mp4")
        if hasVideo { model.karaokeVideoURL = video } else { model.karaokeLyricsText = "my own words" }
        model.openOnboardingSampleEpisode(navigateToWorkspace: false)
        #expect(model.karaokeJobUID == nil)
        #expect(model.karaokeVideoURL == (hasVideo ? video : nil))
        #expect(model.karaokeLyricsText == (hasVideo ? "" : "my own words"))
    }

    @Test("B-23: Welcome stays away from anyone who has presets or comparisons, or whose library was just recovered")
    func welcomeOnlyForAnEmptyLibrary() throws {
        func shows(presets: Int = 0, comparisons: Bool = false, recovered: Bool = false) -> Bool {
            let onboarding = OnboardingController(defaults: nil)
            onboarding.evaluateFirstLaunchIfNeeded(
                existingProjectCount: 0, existingPresetCount: presets, hasSavedComparisons: comparisons, didRecoverLibrary: recovered,
                isAutomatedOrHeadlessRun: false
            )
            return onboarding.isWelcomeSheetPresented
        }
        #expect(shows())
        #expect(!shows(presets: 1) && !shows(comparisons: true) && !shows(recovered: true))

        // The model passes on what it has: no episode, but a preset.
        model.container.mainContext.delete(job)
        model.container.mainContext.insert(ShowPreset(name: "My Show"))
        try model.container.mainContext.save()
        model.evaluateOnboardingOnLaunch(isAutomatedOrHeadlessRun: false)
        #expect(!model.onboarding.isWelcomeSheetPresented)
    }

    @Test("B-24: Going from Welcome to the Field Guide counts as seen, and opening the guide from Help does not")
    func fieldGuideDismissesWelcome() {
        let onboarding = OnboardingController(defaults: nil)
        onboarding.openFieldGuide(chapter: nil)
        #expect(!onboarding.hasDismissedWelcome)
        onboarding.isFieldGuidePresented = false
        onboarding.presentWelcome()
        onboarding.openFieldGuide(chapter: nil)
        #expect(onboarding.hasDismissedWelcome && onboarding.isFieldGuidePresented && !onboarding.isWelcomeSheetPresented)
    }

    // MARK: - B-09, B-28 Speaker tags

    @Test("B-09: A new Stage 2.5 run replaces old speaker tags, and gives the speakers the names they had")
    func stage25ReplacesTags() throws {
        let first = try add("One", 1_000, 2_000, speaker: "Rin", tag: "[S01]"), second = try add("Two", 3_000, 4_000, speaker: "Len", tag: "[S02]")
        let third = try add("Three", 5_000, 6_000), locked = try add("Four", 7_000, 8_000, speaker: "Rin", tag: "[S01]")
        locked.cueLocks = .text
        job.mossSpeakerMappings = [Self.mapping("[S01]", "Rin"), Self.mapping("[S02]", "Len")]

        func segment(_ start: Int, _ speaker: String?) -> CachedEnrichedSTTSegment {
            CachedEnrichedSTTSegment(startMs: start, endMs: start + 1_000, language: "ja", text: "はい", speakerLabel: speaker)
        }
        // The first two changed places, and nobody was recognized in the third.
        model.applyStage25Enrichment([segment(1_000, "S02"), segment(3_000, nil), segment(5_000, "[S01]"), segment(7_000, "[S01]")], to: job, preserveVerified: false)
        #expect(speaker(first) == ["Len", "[S02]"])
        #expect(speaker(second) == ["", ""])
        #expect(speaker(third) == ["Rin", "[S01]"])
        #expect(speaker(locked) == ["Rin", "[S01]"])
        // The names can still be mapped anew.
        #expect(Set(model.discoverMOSSSpeakers(for: job.uid).map(\.canonicalTag)) == ["[S01]", "[S02]"])
    }

    @Test("B-28: Voice Bank finds a named speaker by the tag, and one ⌘Z brings name and tag back")
    func voiceBankComparesTags() throws {
        let character = CharacterSheetEntry(canonicalName: "Mikasa"), preset = ShowPreset(name: "My Show")
        preset.characterSheet = ShowCharacterSheet(characters: [character])
        model.container.mainContext.insert(preset)
        (job.presetUID, job.presetName) = (preset.uid, preset.name)
        let named = try add("One", 1_000, 2_000, speaker: "Rin", tag: "[S01]"), plain = try add("Two", 3_000, 4_000, speaker: "s01")
        let other = try add("Three", 5_000, 6_000, speaker: "[S02]")

        let result = step {
            model.applyEpisodeSpeakerBindings(
                [EpisodeSpeakerBindingDecision(speakerID: "S01", targetCharacterID: character.id, targetProfileID: nil, enrollVoiceProfile: false, isUserConfirmed: true)],
                forJobUID: job.uid, presetUID: preset.uid, undoManager: undo
            )
        }
        #expect(result.updatedCueCount == 2)
        #expect(speaker(named) == ["Mikasa", "[S01]"] && speaker(plain) == ["Mikasa", "[S01]"] && speaker(other) == ["[S02]", ""])
        undo.undo()
        #expect(speaker(named) == ["Rin", "[S01]"] && speaker(plain) == ["s01", ""])
        undo.redo()
        #expect(speaker(plain) == ["Mikasa", "[S01]"])
    }

    @Test("B-28: Both halves of a split line keep the speaker and the tag")
    func splitKeepsTag() throws {
        let cue = try add("Hold the line. Then we run.", 1_000, 5_000, speaker: "Rin", tag: "[S01]")
        let half = try #require(step { model.splitCue(uid: cue.uid, undoManager: undo) })
        #expect(speaker(try #require(model.fetchCue(uid: half))) == ["Rin", "[S01]"])
        #expect(speaker(cue) == ["Rin", "[S01]"])
    }

    @Test("B-28: A checkpoint brings back the tag with the name, for a changed line and for a deleted one")
    func checkpointRestoresTag() throws {
        let cue = try add("One", 1_000, 2_000, speaker: "Rin", tag: "[S01]"), gone = try add("Two", 3_000, 4_000, speaker: "Len", tag: "[S02]")
        let saved = CheckpointCueSnapshot(record: cue), deleted = CheckpointCueSnapshot(record: gone)
        (cue.sttSpeakerLabel, cue.sttRawSpeakerTag) = ("Narrator", "")
        model.container.mainContext.delete(gone)
        try model.container.mainContext.save()

        let update = CheckpointCueUpdate(expected: CheckpointCueSnapshot(record: cue), restored: saved, restoresText: true, restoresTiming: false)
        let count = step {
            model.applyJobCheckpointRestore(
                CheckpointRestorePlan(updates: [update], recreations: [deleted]), jobUID: job.uid, typography: nil, actionName: "Restore", undoManager: undo
            )
        }
        #expect(count == 2)
        #expect(speaker(cue) == ["Rin", "[S01]"])
        #expect(speaker(try #require(model.fetchCue(uid: deleted.id))) == ["Len", "[S02]"])
        undo.undo()
        #expect(speaker(cue) == ["Narrator", ""])
        #expect(model.fetchCue(uid: deleted.id) == nil)
    }

    @Test("B-28: Clear STT Results takes compound tags with it, and keeps names")
    func clearRemovesCompoundTags() throws {
        let compound = try add("One", 1_000, 2_000, speaker: "[S01] / [S02]", tag: "[S01] / [S02]"), named = try add("Two", 3_000, 4_000, speaker: "Rin", tag: "[S01]")
        #expect(step { model.clearSTTResults(for: job.uid, undoManager: undo) })
        #expect(speaker(compound) == ["", ""] && speaker(named) == ["Rin", ""])
    }

    // MARK: - B-20 Undo in sheets

    @Test("B-20: ⌘Z in a sheet reaches the window behind it only when the sheet was given its history")
    func sheetUndoNeedsAnExplicitParent() throws {
        final class Box { var value = 2 }
        func key(_ flags: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6
            )
        }
        let box = Box(), parent = WindowWithHistory(), sheet = NSWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        parent.history.beginUndoGrouping()
        parent.history.registerUndo(withTarget: box) { $0.value = 1 }
        parent.history.endUndoGrouping()
        parent.beginSheet(sheet)
        defer { parent.endSheet(sheet) }
        try #require(sheet.sheetParent === parent)

        // The canvas of every sheet has a bridge, and this one was given nothing. Its text field is empty.
        let canvas = SheetUndoKeyBridge.Host(), field = NSTextField(frame: .init(x: 0, y: 0, width: 100, height: 22))
        sheet.contentView?.addSubview(canvas)
        sheet.contentView?.addSubview(field)
        sheet.makeFirstResponder(field)
        let undoKey = try #require(key(.command)), redoKey = try #require(key([.command, .shift]))
        #expect(!SheetUndoRouter.canHandle(event: undoKey, in: sheet) && !SheetUndoRouter.canHandle(event: redoKey, in: sheet))
        #expect(!canvas.performKeyEquivalent(with: undoKey))
        #expect(box.value == 2 && parent.history.canUndo)

        // The content of the sheet brings the history along.
        let content = SheetUndoKeyBridge.Host()
        content.parentUndoManager = parent.history
        sheet.contentView?.addSubview(content)
        #expect(SheetUndoRouter.canHandle(event: undoKey, in: sheet))
        #expect(canvas.performKeyEquivalent(with: undoKey))
        #expect(box.value == 1)

        // Another window knows nothing of it.
        #expect(SheetUndoKeyBridge.Host.parentUndoManager(of: NSWindow()) == nil)
    }

    // MARK: - A-07 Season banner

    @Test("A-07: Undo in the season banner leaves lines alone whose speaker, place or locks changed since", arguments: ["speaker", "zone", "approval", "lock", "none"])
    func bannerUndoKeepsLaterEdits(change: String) throws {
        let line = try add("Kaze no naka de", 1_000, 2_000), added = try add("In the wind", 1_000, 2_000)
        let after = [line.uid: CueEditState(line), added.uid: CueEditState(added)]
        line.editedText = "Kaze n0 naka dc"
        let before = [line.uid: CueEditState(line)]
        line.editedText = "Kaze no naka de"
        model.seasonThemeNotices[job.uid] = SeasonThemeNotice(songs: [.init(label: "OP", source: "Ep 1", startMs: 1_000)], skippedLocked: 0, before: before, after: after)
        for cue in [line, added] {
            switch change {
            case "speaker": cue.sttSpeakerLabel = "Rin"
            case "zone": cue.zoneRaw = "top"
            case "approval": cue.userApprovedText = true
            case "lock": cue.cueLocks = .timing
            // Only the number of a line may change, when others come or go.
            default: cue.index += 5
            }
        }
        try model.container.mainContext.save()

        _ = step { model.removeAppliedSeasonThemes(from: job.uid, undoManager: undo) }
        let left = model.fetchCues(for: job.uid)
        #expect(left.count == (change == "none" ? 1 : 2))
        #expect(model.fetchCue(uid: line.uid)?.editedText == (change == "none" ? "Kaze n0 naka dc" : "Kaze no naka de"))
    }

    // MARK: - A-09 Nudge

    @Test("A-09: A nudge is one ⌘Z step with redo, takes typed text along, and refreshes the export")
    func nudgeCanBeUndoneAndRedone() throws {
        let cue = try add("One", 1_000, 2_000), revision = model.exportRevision
        // Text is locked, timing is not.
        cue.cueLocks = .text
        step { model.nudgeCueTiming(uid: cue.uid, deltaStartMs: 100, deltaEndMs: 0, undoManager: undo) }
        #expect(cue.startMs == 1_100 && cue.endMs == 2_000 && cue.userModifiedTiming)
        #expect(undo.undoActionName == "Adjust Cue Timing" && model.exportRevision != revision)
        undo.undo()
        #expect(cue.startMs == 1_000 && !cue.userModifiedTiming && undo.canRedo)
        undo.redo()
        #expect(cue.startMs == 1_100 && cue.userModifiedTiming)
        undo.undo()
        #expect(cue.startMs == 1_000)
    }

    @Test("A-09: A locked edge stays, a line never gets shorter than 150 ms, and a nudge that changes nothing is no step")
    func nudgeRespectsLocks() throws {
        let cue = try add("One", 1_000, 2_000)
        cue.cueLocks = .timing
        step { model.nudgeCueTiming(uid: cue.uid, deltaStartMs: 100, deltaEndMs: 100, undoManager: undo) }
        #expect(cue.startMs == 1_000 && cue.endMs == 2_000 && model.lastBatchSkippedLockedCount == 1)
        #expect(undo.undoActionName.isEmpty)
        cue.cueLocks = []
        step { model.nudgeCueTiming(uid: cue.uid, deltaStartMs: 0, deltaEndMs: -5_000, undoManager: undo) }
        #expect(cue.startMs == 1_000 && cue.endMs == 1_150 && model.lastBatchSkippedLockedCount == 0)
    }

    @Test("A-09: Syllables stay with the sound when one edge moves, and go along with the whole line")
    func nudgeKeepsSyllables() throws {
        let cue = try add("ka ze", 1_000, 2_000)
        cue.karaoke = CueKaraoke(evenly: "ka ze", durationMs: 1_000, tagStyle: .kf, style: KaraokeStyle())
        let original = try #require(cue.karaoke), sung = Self.sung(cue)
        step { model.nudgeCueTiming(uid: cue.uid, deltaStartMs: 100, deltaEndMs: 100, undoManager: undo) }
        #expect(cue.karaoke == original)
        undo.undo()
        step { model.nudgeCueTiming(uid: cue.uid, deltaStartMs: -200, deltaEndMs: 0, undoManager: undo) }
        #expect(cue.startMs == 800 && Self.sung(cue) == sung)
    }

    // MARK: - A-10 Combine

    @Test("A-10: Combining with a line that begins earlier keeps each syllable at its sound")
    func combineKeepsSyllables() throws {
        // The numbers say first and second, the times say the opposite.
        let first = try add("ka ze", 2_000, 3_000), second = try add("no", 1_000, 1_900)
        first.karaoke = CueKaraoke(evenly: "ka ze", durationMs: 1_000, tagStyle: .kf, style: KaraokeStyle())
        let sung = Self.sung(first)
        step { model.combineCueWithNext(uid: first.uid, nextUID: second.uid, undoManager: undo) }
        #expect(first.startMs == 1_000 && first.endMs == 3_000)
        #expect(Self.sung(first) == sung)

        // In the right order nothing moves.
        let third = try add("mi", 5_000, 6_000), fourth = try add("chi", 6_000, 7_000)
        third.karaoke = CueKaraoke(evenly: "mi", durationMs: 1_000, tagStyle: .kf, style: KaraokeStyle())
        let before = third.karaoke
        model.combineCueWithNext(uid: third.uid, nextUID: fourth.uid)
        #expect(third.startMs == 5_000 && third.endMs == 7_000 && third.karaoke == before)
    }

    /// When each syllable begins in the episode, in ms.
    private static func sung(_ cue: SubtitleCue) -> [Int] {
        var at = cue.startMs + (cue.karaoke?.leadCs ?? 0) * 10
        return (cue.karaoke?.syllables ?? []).map { syllable in
            defer { at += syllable.durationCs * 10 }
            return at
        }
    }
}

/// A window with steps to undo, like the one behind a sheet.
private final class WindowWithHistory: NSWindow {
    let history = UndoManager()

    init() {
        super.init(contentRect: .init(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        history.groupsByEvent = false
    }

    override var undoManager: UndoManager? { history }
}

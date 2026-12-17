import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Episode Checkpoint Engine")
struct EpisodeCheckpointEngineTests {
    // MARK: - Fixtures

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "EpisodeCheckpointEngineTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private static func id(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "C0DE0000-0000-4000-8000-%012d", suffix))!
    }

    private static func cue(
        _ suffix: Int,
        index: Int? = nil,
        start: Int,
        end: Int,
        text: String,
        italic: Bool = false,
        approvedText: Bool = false,
        approvedTiming: Bool = false
    ) -> CheckpointCueSnapshot {
        CheckpointCueSnapshot(
            id: id(suffix), index: index ?? suffix, startMs: start, endMs: end, text: text,
            isItalic: italic, textApproved: approvedText, timingApproved: approvedTiming
        )
    }

    private static func checkpoint(
        id: UUID = UUID(),
        name: String,
        createdAtMs: Int64,
        cues: [CheckpointCueSnapshot],
        profile: ShowPresetASSStyleProfile? = nil
    ) -> EpisodeCheckpoint {
        EpisodeCheckpoint(
            id: id, name: name, note: "Before QC pass", createdAtMs: createdAtMs, sourceKind: .extractionJob,
            episodeTitle: "Episode 01", cues: cues, assStyleProfile: profile
        )
    }

    private static let baselineCues: [CheckpointCueSnapshot] = [
        cue(1, start: 1_000, end: 2_000, text: "I am Gundam."),
        cue(2, start: 3_000, end: 4_000, text: "Lock on."),
        cue(3, start: 5_000, end: 6_000, text: "Trans-Am."),
        cue(4, start: 7_000, end: 8_000, text: "Exia, engaging."),
        cue(5, start: 9_000, end: 10_000, text: "Retreat."),
    ]

    /// One cue per classification: unchanged, text, timing, text and timing, removed (#5) and added (#6).
    private static let currentCues: [CheckpointCueSnapshot] = [
        cue(1, start: 1_000, end: 2_000, text: "I am Gundam."),
        cue(2, start: 3_000, end: 4_000, text: "Locking on."),
        cue(3, start: 5_040, end: 6_120, text: "Trans-Am."),
        cue(4, start: 6_900, end: 8_200, text: "Exia, moving out."),
        cue(6, index: 5, start: 12_000, end: 13_000, text: "New line."),
    ]

    private static func styledProfile() -> ShowPresetASSStyleProfile {
        var profile = ASSStyleStarterPreset.bluRaySerif.profile
        profile.secondaryStyle.fontName = "@Hiragino Mincho ProN"
        return profile
    }

    private static func zgmfxBundle(cues: [ZGMFXCue], profile: ShowPresetASSStyleProfile?) -> ZGMFXBundle {
        ZGMFXBundle(
            manifest: ZGMFXManifest(
                episodeID: id(900), showID: id(901),
                createdAt: Date(timeIntervalSince1970: 1_765_000_000), updatedAt: Date(timeIntervalSince1970: 1_765_000_100),
                sourceMediaFingerprint: nil, appVersion: "1.2.0"
            ),
            preset: ZGMFXPreset(
                name: "Celestial Being",
                honorificsPolicy: .keep,
                snapshot: ShowPresetSnapshot(
                    sourceLanguage: "jpn",
                    bottomZone: .defaultBottomZone,
                    hasTopZone: false,
                    topZone: .defaultTopZone,
                    exclusionMasks: [],
                    styleSampleFilenames: [],
                    timingRules: .default,
                    glossaryEntries: [],
                    customHonorifics: [],
                    assStyleProfile: profile
                )
            ),
            cueSheet: ZGMFXCueSheet(cues: cues)
        )
    }

    // MARK: - Store

    @Test("Store round-trips checkpoints with exact millisecond timestamps, newest first")
    func storeRoundTrip() throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EpisodeCheckpointStore.forJob(Self.id(77), rootDirectory: root)
        #expect(store.directory.lastPathComponent == EpisodeCheckpointStore.folderName)
        #expect(store.directory.deletingLastPathComponent().lastPathComponent == Self.id(77).uuidString)
        #expect(try store.list().isEmpty)

        let older = Self.checkpoint(name: "  Before\nQC  ", createdAtMs: 1_765_432_109_876, cues: Self.baselineCues)
        let newer = Self.checkpoint(
            name: "After Timing", createdAtMs: 1_765_432_109_877, cues: Self.currentCues, profile: Self.styledProfile()
        )
        try store.save(older)
        try store.save(newer)

        let loaded = try store.load(id: newer.id)
        #expect(loaded == newer)
        #expect(loaded.createdAtMs == 1_765_432_109_877)
        #expect(try store.load(id: older.id).name == "Before QC")

        let attributes = try FileManager.default.attributesOfItem(
            atPath: store.directory.appending(path: EpisodeCheckpointStore.filename(for: newer.id)).path
        )
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let summaries = try store.list()
        #expect(summaries.map(\.id) == [newer.id, older.id])
        #expect(summaries.map(\.createdAtMs) == [1_765_432_109_877, 1_765_432_109_876])
        #expect(summaries.map(\.cueCount) == [5, 5])
        #expect(summaries.map(\.hasStyleProfile) == [true, false])
        #expect(summaries.first?.episodeTitle == "Episode 01")

        let renamed = try store.rename(id: older.id, to: "Pre-release")
        #expect(renamed.name == "Pre-release")
        #expect(renamed.note == "Before QC pass")
        #expect(renamed.createdAtMs == older.createdAtMs)
        #expect(try store.rename(id: older.id, to: "Pre-release", note: "Final").note == "Final")
        #expect(throws: EpisodeCheckpointStoreError.emptyName) { try store.rename(id: older.id, to: " \n ") }

        try store.delete(id: newer.id)
        try store.delete(id: newer.id)
        #expect(try store.list().map(\.id) == [older.id])
        #expect(throws: EpisodeCheckpointStoreError.notFound(newer.id)) { try store.load(id: newer.id) }
    }

    @Test("Sub Compare sessions keep checkpoints beside, not inside, session files")
    func subCompareSessionLocation() {
        let root = URL(filePath: "/tmp/mls-root", directoryHint: .isDirectory)
        let store = EpisodeCheckpointStore.forSubCompareSession(Self.id(5), rootDirectory: root)
        #expect(store.directory.lastPathComponent == "\(Self.id(5).uuidString)_checkpoints")
    }

    @Test("Store rejects empty names", arguments: ["", "   ", "\n\t"])
    func rejectsEmptyName(name: String) throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EpisodeCheckpointStore(directory: root.appending(path: "checkpoints", directoryHint: .isDirectory))
        #expect(throws: EpisodeCheckpointStoreError.emptyName) {
            try store.save(Self.checkpoint(name: name, createdAtMs: 1, cues: []))
        }
    }

    @Test(
        "Store refuses traversal and non-canonical filenames",
        arguments: [
            "../escape.json", "a/b.json", "a\\b.json", "..json", "notes.json",
            "c0de0000-0000-4000-8000-000000000001.json", "C0DE0000-0000-4000-8000-000000000001.json.bak",
            "C0DE0000-0000-4000-8000-000000000001/../x.json",
        ]
    )
    func rejectsUnsafeFilenames(name: String) throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EpisodeCheckpointStore(directory: root.appending(path: "checkpoints", directoryHint: .isDirectory))
        #expect(EpisodeCheckpointStore.checkpointID(fromFilename: name) == nil)
        #expect(throws: EpisodeCheckpointStoreError.unsafeFilename(name)) { try store.load(filename: name) }
        #expect(throws: EpisodeCheckpointStoreError.unsafeFilename(name)) { try store.delete(filename: name) }
    }

    @Test("Canonical filenames map back to their checkpoint ID")
    func canonicalFilename() {
        let id = Self.id(42)
        #expect(EpisodeCheckpointStore.checkpointID(fromFilename: EpisodeCheckpointStore.filename(for: id)) == id)
    }

    @Test("Symlinked checkpoint files are never read, listed, overwritten or deleted")
    func rejectsSymlinkedFiles() throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let store = EpisodeCheckpointStore(directory: root.appending(path: "checkpoints", directoryHint: .isDirectory))
        let real = Self.checkpoint(name: "Real", createdAtMs: 10, cues: Self.baselineCues)
        try store.save(real)

        // A link that escapes the folder.
        let outside = Self.checkpoint(id: Self.id(66), name: "Outside", createdAtMs: 20, cues: [])
        let target = root.appending(path: "outside.json")
        try EpisodeCheckpointStore.encode(outside).write(to: target)
        try fm.createSymbolicLink(
            at: store.directory.appending(path: EpisodeCheckpointStore.filename(for: outside.id)), withDestinationURL: target
        )
        #expect(throws: EpisodeCheckpointStoreError.self) { try store.load(id: outside.id) }
        #expect(throws: EpisodeCheckpointStoreError.self) { try store.save(outside) }
        #expect(throws: EpisodeCheckpointStoreError.self) { try store.delete(id: outside.id) }
        #expect(try Data(contentsOf: target) == EpisodeCheckpointStore.encode(outside))

        // A link that stays inside the folder is still not a regular file.
        let alias = Self.id(67)
        let aliasName = EpisodeCheckpointStore.filename(for: alias)
        try fm.createSymbolicLink(
            at: store.directory.appending(path: aliasName),
            withDestinationURL: store.directory.appending(path: EpisodeCheckpointStore.filename(for: real.id))
        )
        #expect(throws: EpisodeCheckpointStoreError.unsafeFile(aliasName)) { try store.load(id: alias) }
        #expect(throws: EpisodeCheckpointStoreError.unsafeFile(aliasName)) { try store.delete(id: alias) }

        #expect(try store.list().map(\.id) == [real.id])
        #expect(try store.load(id: real.id) == real)
    }

    @Test("A symlinked checkpoints folder is refused")
    func rejectsSymlinkedDirectory() throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let elsewhere = root.appending(path: "elsewhere", directoryHint: .isDirectory)
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let linked = root.appending(path: "checkpoints", directoryHint: .isDirectory)
        try fm.createSymbolicLink(at: linked, withDestinationURL: elsewhere)
        let store = EpisodeCheckpointStore(directory: linked)

        #expect(throws: EpisodeCheckpointStoreError.unsafeDirectory) { try store.list() }
        #expect(throws: EpisodeCheckpointStoreError.unsafeDirectory) {
            try store.save(Self.checkpoint(name: "Redirected", createdAtMs: 1, cues: []))
        }
        #expect(try fm.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    @Test("A file whose content ID differs from its filename is skipped")
    func rejectsMismatchedContentID() throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EpisodeCheckpointStore(directory: root.appending(path: "checkpoints", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let impostor = Self.checkpoint(id: Self.id(1), name: "Impostor", createdAtMs: 1, cues: [])
        let filename = EpisodeCheckpointStore.filename(for: Self.id(2))
        try EpisodeCheckpointStore.encode(impostor).write(to: store.directory.appending(path: filename))

        #expect(throws: EpisodeCheckpointStoreError.unsafeFile(filename)) { try store.load(id: Self.id(2)) }
        #expect(try store.list().isEmpty)
    }

    // MARK: - Names

    @Test("Default names use 24-hour HH:mm:ss")
    func defaultName() {
        let utc = TimeZone(identifier: "UTC")!
        #expect(EpisodeCheckpoint.defaultName(at: Date(timeIntervalSince1970: 0), timeZone: utc) == "Checkpoint · 00:00:00")
        #expect(EpisodeCheckpoint.defaultName(at: Date(timeIntervalSince1970: 50_400 + 3_661), timeZone: utc) == "Checkpoint · 15:01:01")
    }

    @Test("Names collapse to one capped line and notes drop control characters")
    func sanitizers() {
        #expect(EpisodeCheckpoint.sanitizedName("  Pre\r\nrelease\t ") == "Pre  release")
        #expect(EpisodeCheckpoint.sanitizedName(String(repeating: "x", count: 500)).count == EpisodeCheckpoint.maxNameLength)
        #expect(EpisodeCheckpoint.sanitizedNote("\n Line one\nLine\u{0007} two \n") == "Line one\nLine two")
        #expect(EpisodeCheckpoint.milliseconds(since1970: Date(timeIntervalSince1970: 1_765_432_109.876)) == 1_765_432_109_876)
    }

    // MARK: - Diff

    @Test("Classifies all six change kinds and summarizes them")
    func classifiesEveryKind() {
        let result = CheckpointDiffEngine.diff(baseline: Self.baselineCues, current: Self.currentCues)
        let kinds = Dictionary(uniqueKeysWithValues: result.entries.map { (($0.current ?? $0.baseline)!.id, $0.kind) })

        #expect(kinds[Self.id(1)] == .unchanged)
        #expect(kinds[Self.id(2)] == .textChanged)
        #expect(kinds[Self.id(3)] == .timingChanged)
        #expect(kinds[Self.id(4)] == .textAndTimingChanged)
        #expect(kinds[Self.id(5)] == .removedFromCurrent)
        #expect(kinds[Self.id(6)] == .addedInCurrent)

        #expect(result.summary.unchanged == 1)
        #expect(result.summary.changed == 5)
        #expect(result.summary.textTotal == 2)
        #expect(result.summary.timingTotal == 2)
        #expect(result.summary.added == 1)
        #expect(result.summary.removed == 1)
        #expect(result.changes.count == 5)
        #expect(result.entries.map(\.startMs) == result.entries.map(\.startMs).sorted())
        #expect(!result.styleProfileChanged)

        let timing = result.entries.first { $0.current?.id == Self.id(3) }
        #expect(timing?.startDeltaMs == 40)
        #expect(timing?.endDeltaMs == 120)
        #expect(timing?.matchMethod == .identifier)
        #expect(timing?.textSpans.isEmpty == true)

        // Spans rebuild both sides: snapshot = equal + removed, current = equal + added.
        let spans = result.entries.first { $0.current?.id == Self.id(4) }?.textSpans ?? []
        #expect(spans.contains { $0.kind == .added })
        #expect(spans.filter { $0.kind != .added }.map(\.text).joined() == "Exia, engaging.")
        #expect(spans.filter { $0.kind != .removed }.map(\.text).joined() == "Exia, moving out.")
        #expect(Set(result.entries.map(\.id)).count == result.entries.count)
    }

    @Test("Formatting changes count as text changes and timing tolerance is honored")
    func attributesAndTolerance() {
        let old = Self.cue(1, start: 1_000, end: 2_000, text: "Haro!")
        let italic = Self.cue(1, start: 1_010, end: 2_000, text: "Haro!", italic: true)
        #expect(CheckpointDiffEngine.classify(baseline: old, current: italic) == .textAndTimingChanged)
        #expect(CheckpointDiffEngine.classify(baseline: old, current: italic, timingToleranceMs: 10) == .textChanged)
        #expect(italic.attributeChanges(from: old) == [.italic])

        let approvedOnly = Self.cue(1, start: 1_000, end: 2_000, text: "Haro!", approvedText: true)
        #expect(CheckpointDiffEngine.classify(baseline: old, current: approvedOnly) == .unchanged)
    }

    @Test("Exact UUID matching wins over time proximity")
    func uuidMatchingFirst() {
        let baseline = [Self.cue(1, start: 1_000, end: 2_000, text: "A"), Self.cue(2, start: 30_000, end: 31_000, text: "B")]
        // Cue 2 moved onto cue 1's old span; cue 1 moved far away. UUIDs still pair them.
        let current = [Self.cue(2, start: 1_000, end: 2_000, text: "B"), Self.cue(1, start: 60_000, end: 61_000, text: "A")]
        let result = CheckpointDiffEngine.diff(baseline: baseline, current: current)

        #expect(result.entries.count == 2)
        #expect(result.entries.allSatisfy { $0.matchMethod == .identifier && $0.kind == .timingChanged })
        #expect(result.entries.allSatisfy { $0.baseline?.id == $0.current?.id })
    }

    @Test("Foreign cue IDs fall back to overlap, then nearest start")
    func timestampFallback() {
        let baseline = [
            Self.cue(1, start: 1_000, end: 3_000, text: "Overlap"),
            Self.cue(2, start: 10_000, end: 10_400, text: "Nearby"),
            Self.cue(3, start: 20_000, end: 21_000, text: "Gone"),
        ]
        let current = [
            Self.cue(101, index: 1, start: 1_200, end: 3_100, text: "Overlap"),
            Self.cue(102, index: 2, start: 10_600, end: 11_000, text: "Nearby!"),
            Self.cue(103, index: 3, start: 40_000, end: 41_000, text: "Brand new"),
        ]
        let result = CheckpointDiffEngine.diff(baseline: baseline, current: current)
        let byCurrent = Dictionary(uniqueKeysWithValues: result.entries.compactMap { entry in entry.current.map { ($0.id, entry) } })

        #expect(byCurrent[Self.id(101)]?.matchMethod == .overlap)
        #expect(byCurrent[Self.id(101)]?.baseline?.id == Self.id(1))
        #expect(byCurrent[Self.id(101)]?.kind == .timingChanged)
        #expect(byCurrent[Self.id(102)]?.matchMethod == .nearest)
        #expect(byCurrent[Self.id(102)]?.kind == .textAndTimingChanged)
        #expect(byCurrent[Self.id(103)]?.kind == .addedInCurrent)
        #expect(result.entries.contains { $0.kind == .removedFromCurrent && $0.baseline?.id == Self.id(3) })

        var strict = CheckpointDiffOptions()
        strict.matchByTime = false
        let unmatched = CheckpointDiffEngine.diff(baseline: baseline, current: current, options: strict)
        #expect(unmatched.summary.added == 3)
        #expect(unmatched.summary.removed == 3)
    }

    @Test("Overlap prefers the cue sharing the most time")
    func overlapPrefersLargestShare() {
        let baseline = [Self.cue(1, start: 1_000, end: 3_000, text: "Line")]
        let current = [
            Self.cue(101, index: 1, start: 2_200, end: 3_200, text: "Line"),
            Self.cue(102, index: 2, start: 1_050, end: 2_950, text: "Line"),
        ]
        let result = CheckpointDiffEngine.diff(baseline: baseline, current: current)
        #expect(result.entries.first { $0.baseline != nil }?.current?.id == Self.id(102))
        #expect(result.summary.added == 1)
    }

    @Test("ASS typography changes are detected only when compared")
    func styleProfileDetection() {
        let profile = ASSStyleStarterPreset.bluRaySerif.profile
        let edited = Self.styledProfile()
        let same = CheckpointDiffEngine.diff(
            baseline: Self.baselineCues, current: Self.baselineCues, baselineStyleProfile: profile, currentStyleProfile: profile
        )
        #expect(!same.styleProfileChanged)
        #expect(!same.hasDifferences)

        let changed = CheckpointDiffEngine.diff(
            baseline: Self.baselineCues, current: Self.baselineCues, baselineStyleProfile: profile, currentStyleProfile: edited
        )
        #expect(changed.styleProfileChanged)
        #expect(changed.hasDifferences)
        #expect(changed.summary.changed == 0)

        let fromBuiltIn = CheckpointDiffEngine.diff(
            baseline: Self.baselineCues, current: Self.baselineCues, baselineStyleProfile: nil, currentStyleProfile: profile
        )
        #expect(fromBuiltIn.styleProfileChanged)

        var ignore = CheckpointDiffOptions()
        ignore.compareStyleProfiles = false
        let ignored = CheckpointDiffEngine.diff(
            baseline: Self.baselineCues, current: Self.baselineCues,
            baselineStyleProfile: profile, currentStyleProfile: edited, options: ignore
        )
        #expect(!ignored.styleProfileChanged)
    }

    // MARK: - Restore

    private static func entry(_ result: CheckpointDiffResult, _ suffix: Int) -> CheckpointCueDiff {
        result.entries.first { ($0.current ?? $0.baseline)?.id == id(suffix) }!
    }

    @Test("Text Only keeps current timing, Timing Only keeps current text, both restores both")
    func restoreModes() throws {
        let result = CheckpointDiffEngine.diff(baseline: Self.baselineCues, current: Self.currentCues)
        let row = Self.entry(result, 4)
        #expect(row.availableRestoreModes == [.both, .textOnly, .timingOnly])

        let textOnly = CheckpointDiffEngine.resolve(result.entries, selections: [row.id: .textOnly])
        let text = try #require(textOnly.updates.first)
        #expect(textOnly.updates.count == 1)
        #expect(text.restored.text == "Exia, engaging.")
        #expect(text.restored.startMs == 6_900)
        #expect(text.restored.endMs == 8_200)
        #expect(text.restoresText && !text.restoresTiming)
        #expect(text.expected == row.current)

        let timingOnly = CheckpointDiffEngine.resolve(result.entries, selections: [row.id: .timingOnly])
        let timing = try #require(timingOnly.updates.first)
        #expect(timing.restored.text == "Exia, moving out.")
        #expect(timing.restored.startMs == 7_000)
        #expect(timing.restored.endMs == 8_000)
        #expect(!timing.restoresText && timing.restoresTiming)

        let both = CheckpointDiffEngine.resolve(result.entries, selections: [row.id: .both])
        let full = try #require(both.updates.first)
        #expect(full.restored.text == "Exia, engaging.")
        #expect(full.restored.startMs == 7_000)
        #expect(full.restored.endMs == 8_000)
        #expect(full.restored.hasSameState(as: try #require(row.baseline)))
    }

    @Test("Modes are validated against what a row can restore")
    func validatedModes() {
        #expect(CheckpointDiffEngine.validatedMode(.both, for: .textChanged) == .textOnly)
        #expect(CheckpointDiffEngine.validatedMode(.timingOnly, for: .textChanged) == nil)
        #expect(CheckpointDiffEngine.validatedMode(.both, for: .timingChanged) == .timingOnly)
        #expect(CheckpointDiffEngine.validatedMode(.textOnly, for: .timingChanged) == nil)
        #expect(CheckpointDiffEngine.validatedMode(.timingOnly, for: .textAndTimingChanged) == .timingOnly)
        #expect(CheckpointDiffEngine.validatedMode(.both, for: .unchanged) == nil)

        let result = CheckpointDiffEngine.diff(baseline: Self.baselineCues, current: Self.currentCues)
        let invalid = CheckpointDiffEngine.resolve(result.entries, selections: [Self.entry(result, 2).id: .timingOnly])
        #expect(invalid.isEmpty)
    }

    @Test("Removed cues are recreated and added cues are removed only when checked")
    func restoreAddedAndRemoved() {
        let result = CheckpointDiffEngine.diff(baseline: Self.baselineCues, current: Self.currentCues)
        let removed = Self.entry(result, 5)
        let added = Self.entry(result, 6)
        let unchanged = Self.entry(result, 1)

        let recreateOnly = CheckpointDiffEngine.resolve(result.entries, selections: [removed.id: .both, unchanged.id: .both])
        #expect(recreateOnly.recreations.map(\.id) == [Self.id(5)])
        #expect(recreateOnly.removals.isEmpty)
        #expect(recreateOnly.updates.isEmpty)
        #expect(recreateOnly.cueCount == 1)

        let applied = CheckpointDiffEngine.applying(recreateOnly, to: Self.currentCues)
        #expect(applied.map(\.id) == [Self.id(1), Self.id(2), Self.id(3), Self.id(4), Self.id(5), Self.id(6)])
        #expect(applied.map(\.index) == [1, 2, 3, 4, 5, 6])

        let removeAdded = CheckpointDiffEngine.resolve(result.entries, selections: [added.id: .both])
        #expect(removeAdded.removals.map(\.id) == [Self.id(6)])
        #expect(CheckpointDiffEngine.applying(removeAdded, to: Self.currentCues).map(\.id).contains(Self.id(6)) == false)

        let everything = CheckpointDiffEngine.resolve(
            result.entries, selections: Dictionary(uniqueKeysWithValues: result.changes.map { ($0.id, .both) })
        )
        #expect(everything.cueCount == 5)
        let restored = CheckpointDiffEngine.applying(everything, to: Self.currentCues)
        #expect(CheckpointDiffEngine.diff(baseline: Self.baselineCues, current: restored).summary.changed == 0)
    }

    @Test("Stale updates and removals leave cues edited after the preview untouched")
    func staleCuesAreSkipped() {
        let result = CheckpointDiffEngine.diff(baseline: Self.baselineCues, current: Self.currentCues)
        let plan = CheckpointDiffEngine.resolve(
            result.entries, selections: [Self.entry(result, 2).id: .textOnly, Self.entry(result, 6).id: .both]
        )
        var live = Self.currentCues
        live[1].text = "Edited again."
        live[4].text = "Also edited."
        let applied = CheckpointDiffEngine.applying(plan, to: live)
        #expect(applied.first { $0.id == Self.id(2) }?.text == "Edited again.")
        #expect(applied.contains { $0.id == Self.id(6) })
    }

    // MARK: - `.zgmfx` Adapter

    @Test(".zgmfx bundles round-trip into checkpoint snapshots without being modified")
    func zgmfxAdapterRoundTrip() throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "Episode 01.zgmfx", directoryHint: .isDirectory)

        let snapshots = [
            CheckpointCueSnapshot(
                id: Self.id(2), index: 2, startMs: 3_000, endMs: 4_000, text: "Lock on.", secondaryText: "ロックオン",
                isItalic: true, zone: .top, isVerified: true, textApproved: true, speakerLabel: "Lockon"
            ),
            CheckpointCueSnapshot(
                id: Self.id(1), index: 1, startMs: 1_000, endMs: 2_000, text: "Sign", isTypeset: true, isNoise: false,
                timingApproved: true
            ),
        ]
        let profile = Self.styledProfile()
        let bundle = Self.zgmfxBundle(cues: snapshots.map(ZGMFXCue.init(checkpoint:)), profile: profile)
        try bundle.write(to: url)
        let manifestBefore = try Data(contentsOf: url.appending(path: "manifest.json"))

        let decoded = try ZGMFXBundle.read(from: url)
        #expect(decoded.checkpointCues == snapshots.sorted { $0.index < $1.index })
        #expect(decoded.carriesTypography)
        #expect(decoded.checkpointStyleProfile == profile)
        #expect(try Data(contentsOf: url.appending(path: "manifest.json")) == manifestBefore)

        for snapshot in snapshots {
            #expect(CheckpointCueSnapshot(zgmfx: ZGMFXCue(checkpoint: snapshot)) == snapshot)
        }

        let bare = ZGMFXBundle(manifest: bundle.manifest, cueSheet: bundle.cueSheet)
        #expect(!bare.carriesTypography)
        #expect(bare.checkpointStyleProfile == nil)
    }

    @Test("Bundle cues with fresh IDs still diff against the episode by time")
    func zgmfxDiffByTime() {
        let foreign = Self.baselineCues.enumerated().map { offset, cue in
            ZGMFXCue(
                id: Self.id(500 + offset), index: cue.index, startMs: cue.startMs, endMs: cue.endMs,
                zone: "sideways", text: cue.text
            )
        }
        let bundle = Self.zgmfxBundle(cues: foreign, profile: nil)
        #expect(bundle.checkpointCues.allSatisfy { $0.zone == .bottom })

        let result = CheckpointDiffEngine.diff(baseline: bundle.checkpointCues, current: Self.currentCues)
        #expect(result.summary.unchanged == 1)
        #expect(result.summary.textChanged == 1)
        #expect(result.summary.timingChanged == 1)
        #expect(result.summary.textAndTimingChanged == 1)
        #expect(result.summary.removed == 1)
        #expect(result.summary.added == 1)
        #expect(result.entries.filter { $0.matchMethod != nil }.allSatisfy { $0.matchMethod == .overlap })
    }

    @Test("Sub Compare snapshots drop fields the session cannot hold")
    func representableInSubCompare() {
        let cue = CheckpointCueSnapshot(
            id: Self.id(1), index: 1, startMs: 0, endMs: 1_000, text: "Line", secondaryText: "行",
            isTypeset: true, isNoise: true
        )
        let session = cue.representable(in: .subCompareSession)
        #expect(session.secondaryText == nil)
        #expect(!session.isTypeset)
        #expect(!session.isNoise)
        #expect(cue.representable(in: .extractionJob) == cue)
    }

    @Test("Older or foreign checkpoint JSON decodes with safe defaults")
    func tolerantDecoding() throws {
        let json = """
        {"id":"\(Self.id(1).uuidString)","index":3,"startMs":-20,"endMs":500,"text":"Hi","zone":"sideways"}
        """
        let cue = try JSONDecoder().decode(CheckpointCueSnapshot.self, from: Data(json.utf8))
        #expect(cue.zone == .bottom)
        #expect(cue.startMs == 0)
        #expect(!cue.isVerified && !cue.textApproved && !cue.timingModified)
    }
}

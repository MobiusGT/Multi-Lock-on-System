import Foundation
import SQLite3
import Testing
@testable import MultiLockOnSystemKit

/// Regression tests of `19z` (`S-142`) for what the `19y` audit found.
@Suite("Milestone 19z (S-142) — Store Recovery, QC Gate Budgets & Fonts, MOSS Labels, SRT/VTT Repeats")
struct Milestone19zKitTests {
    // MARK: - B-01, B-18 Backups

    /// A folder with a store and its backups. The store is a small SQLite file with one word in it.
    private struct Library {
        let root: URL
        var store: URL { root.appending(component: "default.store") }
        var backups: URL { SwiftDataBackupManager.defaultBackupsDirectory(for: store) }
        let day = Date(timeIntervalSince1970: 1_760_000_000)

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "mls-19z-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func write(_ word: String) throws {
            var db: OpaquePointer?
            try #require(sqlite3_open(store.path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            let sql = "CREATE TABLE IF NOT EXISTS kv (k TEXT PRIMARY KEY, v TEXT); INSERT OR REPLACE INTO kv VALUES ('word', '\(word)');"
            try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }

        static func word(at url: URL) throws -> String {
            var db: OpaquePointer?, row: OpaquePointer?
            // Like SwiftData, which makes an empty store where there is none.
            try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            guard sqlite3_prepare_v2(db, "SELECT v FROM kv WHERE k = 'word';", -1, &row, nil) == SQLITE_OK else {
                if sqlite3_errcode(db) == SQLITE_ERROR { return "empty" }
                throw Broken()
            }
            defer { sqlite3_finalize(row) }
            guard sqlite3_step(row) == SQLITE_ROW, let text = sqlite3_column_text(row, 0) else { throw Broken() }
            return String(cString: text)
        }

        func backUp(_ steps: ClosedRange<Int>) throws {
            for step in steps {
                try write("rev-\(step)")
                _ = try SwiftDataBackupManager.createPreOpenBackup(of: store, now: day.addingTimeInterval(Double(step) * 60))
            }
        }

        func keptWords() throws -> [String] {
            try SwiftDataBackupManager.listValidBackups(in: backups, storeFilename: "default.store").map { try Self.word(at: $0.storeFileURL) }
        }

        func launch(minute: Int, open: (URL) throws -> String = Library.word) throws -> (word: String, recovery: SwiftDataRecoveryOutcome?) {
            let result = try SwiftDataBackupManager.openOrRecover(storeURL: store, now: day.addingTimeInterval(Double(minute) * 60), open: open)
            return (result.container, result.recovery)
        }

        var marker: SwiftDataBackupManager.RecoveryMarker { SwiftDataBackupManager.readMarker(in: backups, for: store) }
    }

    private struct Broken: Error {}

    @Test("B-01: When nothing opens, the original files are back at their place and the first error is thrown")
    func totalFailureReturnsTheStore() throws {
        let library = try Library()
        defer { library.remove() }
        try library.backUp(1...2)
        let original = Data("damaged, but all that there is".utf8)
        try original.write(to: library.store)
        try Data("log".utf8).write(to: SwiftDataBackupManager.companionSidecarURLs(for: library.store).wal)

        struct First: Error {}
        var calls = 0
        #expect(throws: First.self) {
            try library.launch(minute: 10) { _ in
                calls += 1
                if calls == 1 { throw First() }
                throw Broken()
            }
        }
        // The store, both backups and an empty store.
        #expect(calls == 4)
        #expect(try Data(contentsOf: library.store) == original)
        #expect(try Data(contentsOf: SwiftDataBackupManager.companionSidecarURLs(for: library.store).wal) == Data("log".utf8))
        #expect(library.marker.phase == .settled)
        #expect(try library.keptWords() == ["rev-2", "rev-1"])

        // The next launch can recover as if nothing had happened.
        #expect(try library.launch(minute: 11).word == "rev-2")
    }

    @Test("B-01: A launch that ended in the middle of a recovery is wound back before the store is opened", arguments: [true, false])
    func unfinishedRecoveryIsWoundBack(hasCopyInPlace: Bool) throws {
        let library = try Library()
        defer { library.remove() }
        try library.backUp(1...1)
        try library.write("mine")
        let quarantine = try SwiftDataBackupManager.quarantineStore(at: library.store, reason: "Test", now: library.day)
        // Half a copy of a backup, or nothing yet.
        if hasCopyInPlace { try Data("half".utf8).write(to: library.store) }
        SwiftDataBackupManager.writeMarker(
            .init(phase: .restoring, quarantineFolder: quarantine.quarantinedDirectoryURL.lastPathComponent), in: library.backups, for: library.store
        )

        let launch = try library.launch(minute: 5)
        #expect(launch.word == "mine")
        #expect(launch.recovery == nil)
        #expect(library.marker.phase == .settled)
    }

    @Test("B-01: Files that were not moved yet when the launch ended stay the originals")
    func unfinishedQuarantineIsWoundBack() throws {
        let library = try Library()
        defer { library.remove() }
        try library.write("mine")
        try FileManager.default.createDirectory(at: library.backups.appending(path: "quarantined/started"), withIntermediateDirectories: true)
        SwiftDataBackupManager.writeMarker(.init(phase: .quarantining, quarantineFolder: "started"), in: library.backups, for: library.store)

        #expect(try library.launch(minute: 5).word == "mine")
        #expect(library.marker.phase == .settled)
    }

    @Test("B-01: A store that is gone comes back from the latest valid backup, and a first launch has nothing to restore")
    func missingStoreIsRestored() throws {
        let library = try Library()
        defer { library.remove() }
        let first = try library.launch(minute: 0)
        #expect(first.word == "empty")
        #expect(first.recovery == nil)

        try library.backUp(1...3)
        for url in [library.store, SwiftDataBackupManager.companionSidecarURLs(for: library.store).wal, SwiftDataBackupManager.companionSidecarURLs(for: library.store).shm] {
            try? FileManager.default.removeItem(at: url)
        }
        // The newest one is damaged.
        let newest = try #require(SwiftDataBackupManager.listValidBackups(in: library.backups, storeFilename: "default.store").first)
        try Data("no database".utf8).write(to: newest.storeFileURL)

        let launch = try library.launch(minute: 10)
        #expect(launch.word == "rev-2")
        guard case .restoredMissingStore = launch.recovery else {
            Issue.record("Expected restoredMissingStore, got \(String(describing: launch.recovery))")
            return
        }
        #expect(launch.recovery?.quarantine == nil)
    }

    @Test("B-01: A launch that recovers drops no backup, and later ones keep what is from before it")
    func recoveryKeepsBackups() throws {
        let library = try Library()
        defer { library.remove() }
        try library.backUp(1...5)
        try Data("damaged".utf8).write(to: library.store)
        // No backup opens either, so the app starts with an empty library.
        var calls = 0
        let launch = try library.launch(minute: 10) { url in
            calls += 1
            if calls <= 6 { throw Broken() }
            return try Library.word(at: url)
        }
        #expect(launch.word == "empty")
        guard case .quarantinedFreshStart(_, attemptedBackups: 5) = launch.recovery else {
            Issue.record("Expected quarantinedFreshStart, got \(String(describing: launch.recovery))")
            return
        }
        #expect(try library.keptWords() == ["rev-5", "rev-4", "rev-3", "rev-2", "rev-1"])

        // Eight good launches with the new library later, the old ones are still there beside the newest five.
        for step in 11...18 {
            try library.write("new-\(step)")
            #expect(try library.launch(minute: step).word == "new-\(step)")
        }
        #expect(try library.keptWords() == (14...18).reversed().map { "new-\($0)" } + (1...5).reversed().map { "rev-\($0)" })
    }

    @Test("B-18: Folders that an interrupted backup left go after ten minutes, and a backup is only made of a valid store")
    func staleStagingIsSwept() throws {
        let library = try Library()
        defer { library.remove() }
        try library.backUp(1...1)
        let old = library.backups.appending(component: ".staging-old"), new = library.backups.appending(component: ".staging-new")
        for folder in [old, new] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-3_600)], ofItemAtPath: old.path)

        #expect(try library.launch(minute: 5).word == "rev-1")
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: new.path))

        let count = try library.keptWords().count
        try Data("damaged".utf8).write(to: library.store)
        #expect(try SwiftDataBackupManager.createPreOpenBackup(of: library.store, now: library.day.addingTimeInterval(600)) == nil)
        #expect(try library.keptWords().count == count)
        let left = try FileManager.default.contentsOfDirectory(atPath: library.backups.path).filter { $0.hasPrefix(".staging-") }
        #expect(left == [".staging-new"])
    }

    // MARK: - B-02, B-03, B-05 Karaoke budgets

    private static let header = """
    [Script Info]
    PlayResX: 1920
    PlayResY: 1080
    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Arial,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1
    Style: Signs,Impact,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1
    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text

    """

    private static func row(_ startMs: Int, _ endMs: Int, style: String, actor: String = "", effect: String = "fx", _ text: String) -> String {
        "Dialogue: 0,\(ASSExporter.formatTimestamp(startMs)),\(ASSExporter.formatTimestamp(endMs)),\(style),\(actor),0,0,0,\(effect),\(text)"
    }

    /// `count` events that follow each other from the start of a line to its end.
    private static func rows(_ count: Int, from startMs: Int, to endMs: Int, style: String, actor: String = "", y: Int? = nil) -> [String] {
        (0..<count).map { place in
            let start = startMs + (endMs - startMs - 100) * place / max(1, count - 1)
            return row(start, start + 100, style: style, actor: actor, y.map { "{\\an5\\pos(960,\($0))}ka" } ?? "ka")
        }
    }

    private static func budgetIssues(_ rows: [String], _ cues: [PreExportQCCueInput]) -> [PreExportQCIssue] {
        PreExportQCEngine.analyze(PreExportQCInput(cues: cues, assScript: header + rows.joined(separator: "\n")))
            .issues(in: .karaokeEventBudget)
    }

    private static func line(_ index: Int, _ startMs: Int, _ endMs: Int, actor: String = "", karaoke: CueKaraoke? = nil) -> PreExportQCCueInput {
        PreExportQCCueInput(
            id: UUID(), index: index, startMs: startMs, endMs: endMs, text: "ka", speakerLabel: actor, karaoke: karaoke,
            song: SongTag(section: .op, isKaraoke: true)
        )
    }

    @Test("B-02: Lines of 700 events one after the other are within the limit, and events of no line are still counted together")
    func consecutiveLinesAreNotOneCluster() {
        let cues = (0..<4).map { Self.line($0 + 1, 1_000 + $0 * 2_000, 3_000 + $0 * 2_000) }
        let script = cues.flatMap { Self.rows(700, from: $0.startMs, to: $0.endMs, style: "OP") }
        #expect(Self.budgetIssues(script, cues).isEmpty)

        // The same rows without a line in the app: nothing but their times says what one line is.
        let imported = Self.rows(1_650, from: 60_000, to: 62_000, style: "Imported")
        let issues = Self.budgetIssues(script + imported, cues)
        #expect(issues.count == 1)
        #expect(issues.first?.id.hasPrefix("gate-budget-ass-cluster-imported") == true)
    }

    @Test("B-02: One line with 5,050 events is an error of its own cue")
    func oneLineOverTheLimit() {
        let cues = [Self.line(1, 1_000, 3_000), Self.line(2, 4_000, 6_000)]
        let issues = Self.budgetIssues(Self.rows(200, from: 1_000, to: 3_000, style: "OP") + Self.rows(5_050, from: 4_000, to: 6_000, style: "OP"), cues)
        #expect(issues.map(\.cueID) == [cues[1].id])
        #expect(issues.first?.severity == .error)
        #expect(issues.first?.measuredValue == "5050 / 5000")
    }

    @Test("B-02: Rows of a Song Block are counted there and not again as a cluster of the script")
    func songBlockRowsAreNotCountedTwice() {
        let lines = (0..<3).map { ImportedKaraokeLine(event: KaraokeScriptEvent(startMs: 1_000 + $0 * 2_000, endMs: 3_000 + $0 * 2_000, style: "OP", text: "{\\k200}ka")) }
        let effects = lines.flatMap { line in
            (0..<600).map { KaraokeScriptEvent(startMs: line.event.startMs + $0 * 5, endMs: line.event.startMs + $0 * 5 + 200, style: "OP", effect: "fx", text: "{\\an5\\pos(\($0),100)}ka") }
        }
        let block = ImportedKaraokeBlock(name: "OP", section: .op, scriptInfo: [], styles: [], lines: lines, effects: effects)
        let script = Self.header + effects.map { Self.row($0.startMs, $0.endMs, style: "OP", $0.text) }.joined(separator: "\n")
        let report = PreExportQCEngine.analyze(PreExportQCInput(cues: [], assScript: script, importedKaraokeBlocks: [block]))
        #expect(report.issues(in: .karaokeEventBudget).isEmpty)
    }

    @Test("B-03: Two lines on screen together with 900 events each stay apart by actor, by row, and when nothing tells them apart")
    func pairedLinesAreNotAddedUp() {
        let actors = [Self.line(1, 1_000, 4_000, actor: "Rin"), Self.line(2, 1_000, 4_000, actor: "Len")]
        #expect(Self.budgetIssues(
            Self.rows(900, from: 1_000, to: 4_000, style: "OP", actor: "Rin") + Self.rows(900, from: 1_000, to: 4_000, style: "OP", actor: "Len"), actors
        ).isEmpty)

        let plain = [Self.line(1, 1_000, 4_000), Self.line(2, 1_100, 4_000)]
        #expect(Self.budgetIssues(
            Self.rows(900, from: 1_000, to: 4_000, style: "OP", y: 100) + Self.rows(900, from: 1_000, to: 4_000, style: "OP", y: 900), plain
        ).isEmpty)
        #expect(Self.budgetIssues(Self.rows(1_800, from: 1_100, to: 4_000, style: "OP"), plain).isEmpty)

        // One of them surely has too many.
        let heavy = Self.budgetIssues(
            Self.rows(1_650, from: 1_000, to: 4_000, style: "OP", actor: "Rin") + Self.rows(50, from: 1_000, to: 4_000, style: "OP", actor: "Len"), actors
        )
        #expect(heavy.map(\.cueID) == [actors[0].id])
        #expect(!Self.budgetIssues(Self.rows(3_900, from: 1_100, to: 4_000, style: "OP"), plain).isEmpty)
    }

    @Test("B-03: A song and its translation in different styles keep their own events")
    func ledgerGoesByStyleFirst() {
        typealias Line = KaraokeBudgetLedger.Line
        let lines = [
            Line(style: "Karaoke Romaji", takesOtherStyles: false, actor: "", startMs: 1_000, endMs: 4_000),
            Line(style: "Karaoke Kanji", takesOtherStyles: false, actor: "", startMs: 1_000, endMs: 4_000),
        ]
        func events(_ count: Int, _ style: String, at ms: Int) -> [KaraokeScriptEvent] {
            (0..<count).map { _ in KaraokeScriptEvent(startMs: ms, endMs: ms + 100, style: style, text: "ka") }
        }
        let ledger = KaraokeBudgetLedger(
            events(350, "Karaoke Romaji", at: 2_000) + events(340, "Karaoke Kanji", at: 2_000) + events(10, "Karaoke Kanji Glow", at: 2_000)
                + events(5, "Karaoke Romaji 2", at: 900) + events(7, "Karaoke Romaji", at: 60_000),
            lines: lines, reachMs: 2_500
        )
        #expect(ledger.totals == [355, 350])
        #expect(ledger.strays.count == 7)
    }

    @Test("B-05: Only karaoke and fx rows have to keep blur at 10 or less")
    func blurOfSignsIsLeftAlone() {
        func parity(_ row: String) -> [PreExportQCIssue] {
            PreExportQCEngine.analyze(PreExportQCInput(cues: [], assScript: Self.header + row)).issues(in: .karaokeLibassParity)
        }
        #expect(parity(Self.row(1_000, 2_000, style: "Signs", effect: "", "{\\blur24\\t(0,200,\\clip(m 0 0 l 9 0 9 9))}SHOP")).isEmpty)
        #expect(parity(Self.row(1_000, 2_000, style: "Signs", effect: "", "{\\p1\\blur24}m 0 0 l 9 0 9 9")).isEmpty)
        #expect(parity(Self.row(1_000, 2_000, style: "Default", effect: "", "{\\blur12}Hello")).isEmpty)
        #expect(!parity(Self.row(1_000, 2_000, style: "OP", "{\\blur12}ka")).isEmpty)
        #expect(!parity(Self.row(1_000, 2_000, style: "OP", effect: "", "{\\blur12\\kf20}ka")).isEmpty)
        #expect(parity(Self.row(1_000, 2_000, style: "OP", "{\\blur10}ka")).isEmpty)
    }

    // MARK: - B-06, B-22 Fonts

    private static func font(_ name: String, found: Bool, missing: [String] = []) -> RenderedInspectionSampleInput {
        RenderedInspectionSampleInput(timestampMs: 1_000, fontDiagnostics: [
            RenderedFontDiagnosticObservation(
                requestedFont: name, resolvedFont: found ? name : nil, isFallback: !found, missingCharacters: missing, confidence: .authoritativeLibass
            ),
        ])
    }

    @Test("B-06: A font that nothing attaches stops only an export that has to carry its fonts")
    func unattachedFontsAreAWarningForSidecars() {
        func severity(_ sample: RenderedInspectionSampleInput, carries: Bool) -> [PreExportQCSeverity] {
            PreExportQCEngine.analyze(PreExportQCInput(cues: [], strictFontPassSamples: [sample], requireSelfContainedFonts: carries))
                .issues(in: .fontAttachments).map(\.severity)
        }
        #expect(severity(Self.font("Song", found: false), carries: true) == [.error])
        #expect(severity(Self.font("Song", found: false), carries: false) == [.warning])
        // Without the font in hand nobody knows whether a letter is missing in it.
        #expect(severity(Self.font("Song", found: false, missing: ["♪"]), carries: false) == [.warning])
        #expect(severity(Self.font("Song", found: true, missing: ["♪"]), carries: false) == [.error])
        #expect(severity(Self.font("Song", found: true), carries: true).isEmpty)
    }

    @Test("B-22: The font check asks once for each pair of style and font, with all of its letters")
    func fontProbeHasOneSampleForAPair() throws {
        let dialogue = (0..<400).map { Self.row(1_000 + $0 * 1_000, 2_000 + $0 * 1_000, style: "Default", effect: "", $0 == 399 ? "Zebra ♪" : "Hello\\Nthere") }
        let signs = [
            Self.row(5_000, 7_000, style: "Signs", effect: "", "{\\fnGeorgia}Shop{\\r} Open{\\rDefault}q"),
            Self.row(8_000, 9_000, style: "Signs", effect: "", "{\\p1}m 0 0 l 5 5{\\p0}"),
        ]
        let probe = try #require(PreExportFontProbe(ass: Self.header + (dialogue + signs).joined(separator: "\n")))
        #expect(probe.samples.map { "\($0.style)/\($0.font)" } == ["Default/Arial", "Signs/Georgia", "Signs/Impact"])
        #expect(probe.shownMs(atProbeMs: probe.samples[1].probeMs) == 6_000)

        let rows = KaraokeScript(probe.script).lines.compactMap { if case .event(let event, _) = $0 { event } else { nil } }
        #expect(rows.count == 3)
        #expect(Set("HelotherZba♪q").isSubset(of: Set(rows[0].text)))
        #expect(rows.dropFirst().map(\.text) == ["Shop", "Open"])
        // The style of a pair asks for its font and no other.
        #expect(KaraokeScript(probe.script).styles.map { [$0.name, $0.fields[1]] } == [["Probe 0", "Arial"], ["Probe 1", "Georgia"], ["Probe 2", "Impact"]])
    }

    @Test("B-22: The check stops when its task is cancelled, and the report is not a clean one")
    func analysisStopsWhenCancelled() async {
        let script = Self.header + Self.rows(700, from: 1_000, to: 4_000, style: "OP").joined(separator: "\n")
        let (report, probe) = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return (PreExportQCEngine.analyze(PreExportQCInput(cues: [Self.line(1, 1_000, 4_000)], assScript: script)), PreExportFontProbe(ass: script))
        }.value
        #expect(report.wasCancelled)
        #expect(!report.isClean)
        #expect(probe == nil)
        #expect(!PreExportQCEngine.analyze(PreExportQCInput(cues: [])).wasCancelled)
    }

    // MARK: - B-10, B-11, B-28 MOSS speakers

    private static func mapping(_ tag: String, _ name: String) -> MOSSSpeakerMappingEntry {
        MOSSSpeakerMappingEntry(canonicalTag: tag, target: .custom(name: name))
    }

    @Test("B-10: Both tags of a compound label get their names, and a label can go back", arguments: ["S01 / S02", "[S01] / [S02]", "[s01] / S02"])
    func compoundLabels(label: String) throws {
        let cue = MOSSSpeakerCueSnapshot(id: UUID(), index: 1, startMs: 0, endMs: 1_000, text: "Go!", speakerLabel: label)
        #expect(MOSSSpeakerMappingEngine.discoverSpeakers(cues: [cue]).map(\.canonicalTag) == ["[S01]", "[S02]"])

        let both = MOSSSpeakerMappingEngine.planBulkApply(mappings: [Self.mapping("[S01]", "Rin"), Self.mapping("S02", "Len")], cues: [cue])
        #expect(both.cueUpdates == [.init(cueID: cue.id, newSpeakerLabel: "Rin / Len", preservedRawTag: "[S01] / [S02]")])
        let one = MOSSSpeakerMappingEngine.planBulkApply(mappings: [Self.mapping("[S02]", "Len")], cues: [cue])
        #expect(one.cueUpdates.map(\.newSpeakerLabel) == ["[S01] / Len"])

        // The second name comes from the tag that the cue kept.
        let named = MOSSSpeakerCueSnapshot(id: cue.id, index: 1, startMs: 0, endMs: 1_000, text: "Go!", speakerLabel: "[S01] / Len", rawSpeakerTag: "[S01] / [S02]")
        let again = MOSSSpeakerMappingEngine.planBulkApply(mappings: [Self.mapping("[S01]", "Rin"), Self.mapping("[S02]", "Len")], cues: [named])
        #expect(again.cueUpdates.map(\.newSpeakerLabel) == ["Rin / Len"])
        #expect(MOSSSpeakerMappingEngine.mappedLabel(for: label, mappings: [Self.mapping("[S01]", "Rin"), Self.mapping("[S02]", "Rin")]) == "Rin")
        #expect(MOSSSpeakerMappingEngine.mappedLabel(for: "Narrator", mappings: [Self.mapping("[S01]", "Rin")]) == "Narrator")
    }

    @Test("B-28: Taking a mapping back compares canonical tags, so a cue that shows its tag already is left alone")
    func revertComparesCanonicalTags() {
        func cue(_ label: String, _ raw: String) -> MOSSSpeakerCueSnapshot {
            MOSSSpeakerCueSnapshot(id: UUID(), index: 1, startMs: 0, endMs: 1_000, text: "Go!", speakerLabel: label, rawSpeakerTag: raw)
        }
        let named = cue("Rin / Len", "[S01] / [S02]"), untouched = cue("S01", "[S01]"), lower = cue("Rin", "s01")
        let plan = MOSSSpeakerMappingEngine.planBulkApply(mappings: [], cues: [named, untouched, lower], revertUnmappedTags: ["S01", "[S02]"])
        #expect(plan.cueUpdates.map(\.cueID) == [named.id, lower.id])
        #expect(plan.cueUpdates.map(\.newSpeakerLabel) == ["[S01] / [S02]", "[S01]"])
    }

    @Test("B-11: A mapped vocalist joins the singers of a line, and the syllables of others stay")
    func vocalistsAreMerged() throws {
        let line = ImportedKaraokeLine(event: KaraokeScriptEvent(startMs: 0, endMs: 2_000, style: "OP", actor: "[S01]", text: "{\\k100}ka{\\k100}ze"))
        let other = KaraokeVocalistStyleProfile(name: "Len", role: .lead), third = KaraokeVocalistStyleProfile(name: "Miku", role: .lead)
        var cast = KaraokeVocalistCast(profiles: [other, third])
        cast.assignments[line.id] = KaraokeVocalistAssignment(singers: [other.id], syllables: [1: [third.id]])
        let block = ImportedKaraokeBlock(name: "OP", section: .op, scriptInfo: [], styles: [], lines: [line], cast: cast)

        let plan = MOSSSpeakerMappingEngine.planBulkApply(mappings: [Self.mapping("[S01]", "Rin")], cues: [], songBlocks: [block])
        let updated = try #require(plan.vocalistUpdates.first?.updatedBlock.cast)
        let rin = try #require(updated.profiles.first { $0.name == "Rin" })
        #expect(updated.assignments[line.id] == KaraokeVocalistAssignment(singers: [other.id, rin.id], syllables: [1: [third.id]]))
    }

    @Test("B-28: A checkpoint keeps the raw tag of a line, and an old one without it can be read")
    func checkpointKeepsRawTag() throws {
        let cue = CheckpointCueSnapshot(id: UUID(), index: 1, startMs: 0, endMs: 1_000, text: "Go!", speakerLabel: "Rin", rawSpeakerTag: "[S01]")
        let data = try JSONEncoder().encode(cue)
        #expect(try JSONDecoder().decode(CheckpointCueSnapshot.self, from: data).rawSpeakerTag == "[S01]")

        var fields = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["rawSpeakerTag"] = nil
        let old = try JSONDecoder().decode(CheckpointCueSnapshot.self, from: try JSONSerialization.data(withJSONObject: fields))
        #expect(old.rawSpeakerTag == nil)
        #expect(old.speakerLabel == "Rin")

        var edited = cue
        (edited.speakerLabel, edited.rawSpeakerTag) = ("Len", "[S02]")
        #expect(edited.restoringText(from: cue).rawSpeakerTag == "[S01]")
    }

    // MARK: - B-19 Repeats in .srt and .vtt

    @Test("B-19: A repeat that touches stays a second cue, one that overlaps does not, and an earlier long one still takes it in")
    func repeatsInPlainFiles() {
        func cue(_ index: Int, _ start: Int, _ end: Int, _ text: String, _ zone: ZoneKind = .bottom) -> ExportableSubtitleCue {
            ExportableSubtitleCue(index: index, startMs: start, endMs: end, zone: zone, text: text)
        }
        let cues = [
            cue(1, 0, 1_000, "Fire!"), cue(2, 1_000, 2_000, "Fire!"), cue(3, 1_999, 2_500, "Fire!"),
            cue(4, 3_000, 9_000, "Long"), cue(5, 4_000, 5_000, "Other"), cue(6, 6_000, 7_000, "Long"),
            cue(7, 10_000, 12_000, "Echo"), cue(8, 11_000, 13_000, "Echo", .top),
        ]
        let vtt = VTTExporter.entries(of: cues, timingOffsetMs: 0)
        #expect(vtt.map { [$0.startMs, $0.endMs] } == [[0, 1_000], [1_000, 2_500], [3_000, 9_000], [4_000, 5_000], [10_000, 12_000], [11_000, 13_000]])
        #expect(vtt.last?.isTop == true)
        // `.srt` has no places, so both echoes are one cue there.
        #expect(SRTExporter.entries(of: cues, timingOffsetMs: 500).map { [$0.startMs, $0.endMs] }
            == [[500, 1_500], [1_500, 3_000], [3_500, 9_500], [4_500, 5_500], [10_500, 13_500]])

        #expect(SubtitleExporter.writtenCueCount(cues, drawsASS: false, srt: true, vtt: false) == 5)
        #expect(SubtitleExporter.writtenCueCount(cues, drawsASS: false, srt: true, vtt: true) == 6)
        #expect(SubtitleExporter.writtenCueCount(cues, drawsASS: true, srt: true, vtt: false) == 8)
    }

    @Test("B-19: Twenty thousand cues are written in one pass, and the count of an export is what the file has")
    func manyCuesAndTheirCount() throws {
        // With the old scan every one of them compared itself with all before it: 200 million comparisons of text.
        let many = (0..<20_000).map { ExportableSubtitleCue(index: $0, startMs: $0 * 100, endMs: $0 * 100 + 90, text: "Line \($0)") }
        let clock = ContinuousClock()
        let time = clock.measure { #expect(SRTExporter.entries(of: many, timingOffsetMs: 0).count == 20_000) }
        #expect(time < .seconds(10))

        let folder = FileManager.default.temporaryDirectory.appending(path: "mls-19z-srt-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cues = [(0, 2_000), (1_000, 3_000), (3_000, 4_000)].enumerated().map {
            ExportableSubtitleCue(index: $0.offset + 1, startMs: $0.element.0, endMs: $0.element.1, text: "Fire!")
        }
        var options = SubtitleExportOptions()
        (options.exportASS, options.exportSRT, options.exportVTT, options.exportReleaseNotes) = (false, true, false, false)
        let result = try SubtitleExporter.export(cues: cues, stem: "EP01", to: folder, options: options)
        #expect(result.exportedCueCount == 2)
        let url = try #require(result.srtURL)
        #expect(try String(contentsOf: url, encoding: .utf8).components(separatedBy: " --> ").count - 1 == 2)
    }
}

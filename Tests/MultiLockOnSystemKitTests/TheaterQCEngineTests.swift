import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("12-15a Theater QC engine, slot pairs, note store and release notes section")
struct TheaterQCEngineTests {
    // MARK: - Fixtures

    private static func span(_ start: Int, _ end: Int, _ text: String) -> TheaterQCCueSpan {
        TheaterQCCueSpan(id: UUID(), startMs: start, endMs: end, text: text)
    }

    private static func input(_ id: UUID, _ index: Int, _ start: Int, _ end: Int, _ text: String,
                              isNoise: Bool = false) -> HonorificsExportCue {
        HonorificsExportCue(
            ExportableSubtitleCue(index: index, startMs: start, endMs: end, text: text, isNoise: isNoise),
            id: id.uuidString
        )
    }

    private static func styleLines(_ script: String) -> [String] {
        script.components(separatedBy: "\n").filter { $0.hasPrefix("Style: ") }
    }

    private static func dialogue(_ script: String) -> [String] {
        script.components(separatedBy: "\n").filter { $0.hasPrefix("Dialogue: ") }
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "TheaterQCEngineTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private static let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])

    // MARK: - matchActiveCue

    @Test("An exact hit returns the cue on screen, and a shared boundary belongs to the next cue")
    func matchExactHit() throws {
        let first = Self.span(1_000, 2_000, "First")
        let second = Self.span(2_000, 3_500, "Second")
        let cues = [first, second]

        #expect(TheaterQCEngine.matchActiveCue(atMs: 1_500, in: cues) == first)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 1_000, in: cues) == first)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 2_000, in: cues) == second)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 3_499, in: cues) == second)
    }

    @Test("Overlapping cues resolve to the most recently started one")
    func matchOverlap() {
        let sign = Self.span(0, 10_000, "{\\an8}Sign")
        let line = Self.span(4_000, 6_000, "Dialogue")
        #expect(TheaterQCEngine.matchActiveCue(atMs: 5_000, in: [sign, line]) == line)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 7_000, in: [sign, line]) == sign)
    }

    @Test("Within ±250 ms the nearest cue matches; beyond it nothing does")
    func matchTolerance() {
        let early = Self.span(1_000, 2_000, "Early")
        let late = Self.span(2_600, 3_000, "Late")
        let cues = [early, late]

        // 2_200 ms is 201 ms after Early's exclusive end and 400 ms before Late.
        #expect(TheaterQCEngine.matchActiveCue(atMs: 2_200, in: cues) == early)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 2_400, in: cues) == late)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 750, in: cues) == early)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 3_249, in: cues) == late)

        #expect(TheaterQCEngine.matchActiveCue(atMs: 3_400, in: cues) == nil)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 600, in: cues) == nil)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 1_500, in: []) == nil)
        #expect(TheaterQCEngine.matchActiveCue(atMs: 2_200, in: cues, toleranceMs: 0) == nil)
    }

    // MARK: - TheaterTrackSlotPair

    @Test("Honorific variants give a dual eng/enm pair that inherits the Show Preset style profile")
    func dualHonorificsPair() throws {
        let ids = [UUID(), UUID(), UUID()]
        let cues = [
            Self.input(ids[0], 1, 1_000, 2_500, "Thanks, Mai-san."),
            Self.input(ids[1], 2, 3_000, 4_000, "Let's go."),
            Self.input(UUID(), 3, 4_500, 5_000, "Static", isNoise: true),
            Self.input(ids[2], 4, 6_000, 7_000, "Ken-kun, wait!"),
        ]
        let profile = ASSStyleStarterPreset.classicFansub.profile
        var options = SubtitleExportOptions(videoWidth: 1920, videoHeight: 1080, title: "Episode 01")
        options.assStyleProfile = profile

        let pair = try #require(try TheaterTrackSlotPair.make(master: cues, masterLabel: "English", masterBadge: "eng",
                                                               options: options))
        #expect(pair.source == .honorifics)
        #expect(pair.preferred == .a)
        #expect(pair.positions == [.a, .b])
        let eng = pair.a
        let enm = try #require(pair.b)
        #expect(eng.pillTitle == "English (No Honorifics) [eng]")
        #expect(enm.pillTitle == "English (Honorifics) [enm]")

        for script in [eng.script, enm.script] {
            #expect(Self.styleLines(script) == profile.styleLines(playResY: 1080))
            #expect(script.contains("PlayResY: 1080"))
            #expect(Self.dialogue(script).count == 3)
        }
        #expect(eng.script.contains("Thanks, Mai.") && !eng.script.contains("Mai-san"))
        #expect(enm.script.contains("Thanks, Mai-san.") && enm.script.contains("Ken-kun, wait!"))

        // Spans keep the source cue ids, skip noise, and carry each slot's own text.
        #expect(eng.cues.map(\.id) == ids)
        #expect(enm.cues.map(\.text) == ["Thanks, Mai-san.", "Let's go.", "Ken-kun, wait!"])
        let hit = try #require(TheaterQCEngine.matchActiveCue(atMs: 6_100, in: enm.cues))
        #expect(hit.id == ids[2])

        let keep = try #require(try TheaterTrackSlotPair.make(
            master: cues, engine: HonorificsExportEngine(policy: .keep), options: options
        ))
        #expect(keep.preferred == .b)
        #expect(keep.slot(.b).badge == "enm")
    }

    @Test("Without honorific variants a job gets one slot, and Sub Compare can pair Master with a reference")
    func singleAndReferenceFallback() throws {
        let ids = [UUID(), UUID()]
        let cues = [
            Self.input(ids[0], 1, 1_000, 2_000, "Good morning."),
            Self.input(ids[1], 2, 2_500, 4_000, "See you later."),
        ]
        var options = SubtitleExportOptions(videoWidth: 1280, videoHeight: 720)
        options.assStyle = ASSStyleOptions(globalTimingOffsetMs: 100)

        let single = try #require(try TheaterTrackSlotPair.make(master: cues, masterLabel: "English", masterBadge: "eng",
                                                                 options: options))
        #expect(single.source == .single)
        #expect(single.b == nil && !single.hasSlotB)
        #expect(single.positions == [.a])
        #expect(single.slot(.b) == single.a)
        #expect(single.a.pillTitle == "English [eng]")
        #expect(single.a.cues.map(\.startMs) == [1_100, 2_600])
        #expect(single.a.script.contains("PlayResY: 720"))
        #expect(Self.styleLines(single.a.script) == Self.styleLines(ASSExporter.render(cues.map(\.cue), options: options)))

        let referenceRow = UUID()
        let reference = TheaterReferenceTrack(
            label: "Crunchyroll", cues: [Self.input(referenceRow, 1, 1_000, 2_000, "Morning!")]
        )
        let paired = try #require(try TheaterTrackSlotPair.make(master: cues, reference: reference, options: options))
        #expect(paired.source == .masterReference)
        #expect(paired.a.pillTitle == "Master [A]")
        #expect(paired.b?.pillTitle == "Crunchyroll [B]")
        #expect(paired.b?.cues.first?.id == referenceRow)
        #expect(paired.b?.script.contains("Morning!") == true)

        let emptyReference = TheaterReferenceTrack(label: "Empty", cues: [])
        #expect(try TheaterTrackSlotPair.make(master: cues, reference: emptyReference)?.source == .single)
        #expect(try TheaterTrackSlotPair.make(master: []) == nil)
        #expect(try TheaterTrackSlotPair.make(master: [Self.input(UUID(), 1, 0, 500, "  ")]) == nil)
    }

    // MARK: - TheaterQCNoteStore

    @Test("Notes save atomically, reload in timestamp order, resolve and delete")
    func storeRoundTrip() throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let jobUID = UUID()
        let store = TheaterQCNoteStore.forJob(jobUID, rootDirectory: root)
        #expect(store.directory.path.hasSuffix("Projects/\(jobUID.uuidString)/theater_qc"))
        #expect(try store.load().isEmpty)

        let cueID = UUID()
        let late = TheaterQCNote(timestampMs: 90_000, cueID: cueID, cueTextSnapshot: "Mai-san!",
                                 category: .honorifics, note: "Keep the suffix", activeTrackLabel: "English (Honorifics)")
        let early = TheaterQCNote(timestampMs: 12_000, category: .typo, note: "teh → the")
        try store.append(late)
        let saved = try store.append(early)
        #expect(saved.map(\.id) == [early.id, late.id])

        let attributes = try FileManager.default.attributesOfItem(atPath: store.notesURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        var reloaded = try store.load()
        #expect(reloaded == saved)
        #expect(reloaded.last?.cueID == cueID && reloaded.last?.category == .honorifics)

        try store.setResolved(true, id: late.id)
        reloaded = try store.load()
        #expect(reloaded.first { $0.id == late.id }?.isResolved == true)
        #expect(reloaded.first { $0.id == early.id }?.isResolved == false)

        var edited = early
        edited.note = "Fixed spelling"
        try store.append(edited)
        #expect(try store.load().count == 2)
        #expect(try store.load().first?.note == "Fixed spelling")

        try store.delete(id: early.id)
        #expect(try store.load().map(\.id) == [late.id])

        let session = TheaterQCNoteStore.forSubCompareSession(jobUID, rootDirectory: root)
        #expect(session.directory.lastPathComponent == "theater_qc")
        #expect(session.directory == store.directory)
    }

    @Test("Created dates reload exactly at millisecond precision", arguments: [
        1_765_000_000.123, 1_765_000_000.999_6, 1_765_000_000.000_4, 1_765_000_000.5, 978_307_200.077,
        Date.distantPast.timeIntervalSince1970,
    ])
    func createdDateRoundTrip(_ seconds: TimeInterval) throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TheaterQCNoteStore(directory: root)
        let note = TheaterQCNote(timestampMs: 1, note: "Date", createdAt: Date(timeIntervalSince1970: seconds))
        try store.save([note])
        #expect(try store.load() == [note])
    }

    @Test("Unknown categories from newer builds read as Other")
    func tolerantDecoding() throws {
        let json = #"[{"id":"\#(UUID().uuidString)","timestampMs":5,"category":"karaoke","note":"Check"}]"#
        let notes = try JSONDecoder().decode([TheaterQCNote].self, from: Data(json.utf8))
        #expect(notes.first?.category == .other)
        #expect(notes.first?.isResolved == false)
        #expect(notes.first?.cueID == nil)
    }

    @Test("Frame grabs stay inside qc_frames and traversal names are rejected")
    func frameGrabPathSafety() throws {
        let root = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TheaterQCNoteStore(directory: root.appending(path: "theater_qc", directoryHint: .isDirectory))
        let noteID = UUID()
        let filename = TheaterQCNoteStore.frameFilename(noteID: noteID, timestampMs: 83_500)
        #expect(filename == "qc_83500_\(noteID.uuidString).png")

        let relative = try store.writeFrame(pngData: Self.pngBytes, filename: filename)
        #expect(relative == "qc_frames/\(filename)")
        let url = try #require(store.frameURL(relativePath: relative))
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(url.deletingLastPathComponent().lastPathComponent == TheaterQCNoteStore.framesFolderName)
        #expect(store.frameFilename(relativePath: relative) == filename)

        for unsafe in ["../escape.png", "..", "a/b.png", "/etc/passwd.png", ".hidden.png", "frame.jpg", "x\0.png",
                       "qc_frames.png/../../x.png", "名前.png"] {
            #expect(!TheaterQCNoteStore.isSafeFrameFilename(unsafe), "\(unsafe)")
            #expect(throws: TheaterQCNoteStoreError.unsafeFrameFilename(unsafe)) {
                try store.writeFrame(pngData: Self.pngBytes, filename: unsafe)
            }
        }
        for relativePath in ["qc_frames/../theater_qc_notes.json", "../qc_frames/\(filename)", "qc_frames/a/\(filename)",
                             "/qc_frames/\(filename)", filename, "other/\(filename)", "qc_frames/../../x.png"] {
            #expect(store.frameURL(relativePath: relativePath) == nil, "\(relativePath)")
        }
        #expect(throws: TheaterQCNoteStoreError.invalidPNG) {
            try store.writeFrame(pngData: Data("not a png".utf8), filename: "qc_1_bad.png")
        }

        store.removeFrame(relativePath: "qc_frames/../theater_qc_notes.json")
        store.removeFrame(relativePath: relative)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - Markdown

    @Test("The release notes section is a sorted, pipe-safe Markdown table")
    func markdownSection() throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let notes = [
            TheaterQCNote(timestampMs: 125_250, cueTextSnapshot: "A | B\nline two", category: .typo,
                          note: "Pipe | here", activeTrackLabel: "English (Honorifics)", createdAt: base),
            TheaterQCNote(timestampMs: 3_000, category: .timing, note: "Flashes early\r\nby a frame",
                          activeTrackLabel: "Master", createdAt: base),
            TheaterQCNote(timestampMs: 60_000, cueTextSnapshot: "Done", category: .sign, note: "Fixed",
                          activeTrackLabel: "Master", createdAt: base, isResolved: true),
        ]

        let all = TheaterQCEngine.formatMarkdownSection(notes: notes)
        let lines = all.components(separatedBy: "\n")
        #expect(lines.first == TheaterQCEngine.markdownHeading)
        #expect(lines.contains("- **QC Notes:** 3 (1 resolved)"))
        #expect(lines.contains("| Timestamp | Category | Track | Cue | Note |"))
        #expect(lines.contains("| --- | --- | --- | --- | --- |"))
        let rows = lines.filter { $0.hasPrefix("| `") }
        #expect(rows == [
            "| `00:00:03.000` | Timing | Master | — | Flashes early<br>by a frame |",
            "| `00:01:00.000` | Sign (Resolved) | Master | Done | Fixed |",
            #"| `00:02:05.250` | Typo | English (Honorifics) | A \| B<br>line two | Pipe \| here |"#,
        ])
        #expect(all.hasSuffix("|\n"))

        let open = TheaterQCEngine.formatMarkdownSection(notes: notes, includeResolved: false)
        #expect(open.contains("- **Open QC Notes:** 2"))
        #expect(!open.contains("Resolved"))

        #expect(TheaterQCEngine.formatMarkdownSection(notes: []) == "")
        #expect(TheaterQCEngine.formatMarkdownSection(notes: [notes[2]], includeResolved: false) == "")
    }

    @Test("Appending an empty section leaves release notes byte-for-byte unchanged")
    func appendSection() throws {
        let markdown = ReleaseNotesBuilder.renderMarkdown(jobTitle: "Episode 01", revisions: [])
        #expect(TheaterQCEngine.appendSection("", to: markdown) == markdown)
        #expect(TheaterQCEngine.appendSection("\n  \n", to: markdown) == markdown)

        let section = TheaterQCEngine.formatMarkdownSection(notes: [TheaterQCNote(timestampMs: 1, note: "Check")])
        let combined = TheaterQCEngine.appendSection(section, to: markdown)
        #expect(combined.hasPrefix(markdown))
        #expect(combined.contains("\n\n\(TheaterQCEngine.markdownHeading)\n"))
        #expect(TheaterQCEngine.appendSection(section, to: "# Title") == "# Title\n\n" + section)
        #expect(TheaterQCEngine.appendSection(section, to: "") == section)
    }

    @Test("SubtitleExporter appends Theater QC notes to release notes only when the appendix is set")
    func exporterAppendix() throws {
        let directory = Self.temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cues = [ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1_000, text: "Hello")]
        var options = SubtitleExportOptions(exportSRT: false, exportASS: false, exportReleaseNotes: true, title: "Ep")

        let plain = try SubtitleExporter.export(cues: cues, stem: "plain", to: directory, options: options)
        let plainText = try String(contentsOf: try #require(plain.releaseNotesURL), encoding: .utf8)
        #expect(plainText == ReleaseNotesBuilder.renderMarkdown(jobTitle: "Ep", revisions: []))

        options.releaseNotesAppendix = TheaterQCEngine.formatMarkdownSection(
            notes: [TheaterQCNote(timestampMs: 2_000, category: .translation, note: "Reword", activeTrackLabel: "English")]
        )
        let withNotes = try SubtitleExporter.export(cues: cues, stem: "qc", to: directory, options: options)
        let text = try String(contentsOf: try #require(withNotes.releaseNotesURL), encoding: .utf8)
        #expect(text.hasPrefix(plainText))
        #expect(text.contains("| `00:00:02.000` | Translation | English | — | Reword |"))
    }

    // MARK: - 17b Bands, click areas and inline eng/enm edits

    @Test("Spans carry the exported placement, second speaker and italics")
    func spanPlacement() throws {
        let ids = (0..<4).map { _ in UUID() }
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1_000, text: "Bottom", isDualSpeaker: true, secondaryText: "Reply"),
            ExportableSubtitleCue(index: 2, startMs: 0, endMs: 1_000, zone: .top, text: "Top", isItalic: true),
            ExportableSubtitleCue(index: 3, startMs: 0, endMs: 1_000, text: "Store room 03", isTypeset: true,
                                  typesetBounds: NormalizedRect(x: 0.2, y: 0.3, width: 0.2, height: 0.1)),
            ExportableSubtitleCue(index: 4, startMs: 1_000, endMs: 2_000, text: "Later"),
        ]
        let pair = try #require(try TheaterTrackSlotPair.make(
            master: zip(ids, cues).map { HonorificsExportCue($1, id: $0.uuidString) }
        ))
        let visible = TheaterQCEngine.visibleCues(atMs: 999, in: pair.a.cues)
        #expect(Set(visible.compactMap(\.id)) == Set(ids.prefix(3)))
        #expect(TheaterQCEngine.visibleCues(atMs: 1_000, in: pair.a.cues).map(\.id) == [ids[3]])

        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id!, $0) })
        #expect(byID[ids[0]]?.lines.map(\.text) == ["Bottom", "Reply"])
        #expect(byID[ids[1]]?.placement == .top && byID[ids[1]]?.isItalic == true)
        guard case .sign(let x, let y) = byID[ids[2]]?.placement else { Issue.record("Not a sign"); return }
        #expect(abs(x - 0.3) < 0.001 && abs(y - 0.35) < 0.001)
    }

    @Test("Click areas follow the regions libass drew, and fall back to each cue's own place")
    func clickAreas() {
        let first = TheaterQCCueSpan(id: UUID(), startMs: 0, endMs: 9, text: "First line")
        let second = TheaterQCCueSpan(id: UUID(), startMs: 1, endMs: 9, text: "Second line")
        let sign = TheaterQCCueSpan(id: UUID(), startMs: 0, endMs: 9, text: "Sign", placement: .sign(x: 0.3, y: 0.3))
        let lines = [first, second, sign].flatMap(\.lines)
        let low = CGRect(x: 0.3, y: 0.88, width: 0.4, height: 0.06)
        let high = CGRect(x: 0.35, y: 0.8, width: 0.3, height: 0.06)
        let drawnSign = CGRect(x: 0.22, y: 0.27, width: 0.16, height: 0.05)
        #expect(TheaterQCEngine.clickAreas(for: lines, rendered: [high, drawnSign, low]) == [low, high, drawnSign])

        let estimated = TheaterQCEngine.clickAreas(for: lines, rendered: [])
        #expect(estimated.count == 3)
        #expect(estimated[0].midY > 0.8 && abs(estimated[2].midX - 0.3) < 0.001)
        #expect(TheaterQCEngine.clickAreas(for: [], rendered: [low]).isEmpty)
    }

    @Test("An eng edit keeps the honorifics the enm track shows", arguments: [
        ("Akari-san, wait!", "Akari, hold on!", "Akari-san, hold on!"),
        ("Akari-san and Ren-kun left.", "Ren and Akari left.", nil),
        ("Akarri-san, wait!", "Akari, wait!", "Akari-san, wait!"),
        ("Akari-san saw Akari.", "Akari saw nobody.", "Akari-san saw nobody."),
        ("Akari-san, wait!", "She can wait!", "She can wait!"),
        ("Nothing here.", "Nothing at all.", "Nothing at all."),
    ] as [(String, String, String?)])
    func editedPlainText(source: String, edited: String, expected: String?) throws {
        let engine = HonorificsExportEngine()
        let cue = HonorificsExportCue(ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1, text: source))
        let stored = engine.sourceText(forEditedPlain: edited, of: cue)
        if let expected { #expect(stored == expected) }
        // Whatever is stored, the edited track shows exactly what was typed.
        let result = try engine.analyze([HonorificsExportCue(ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1, text: stored))])
        #expect(result.tracks[0].cues[0].text == edited)
    }
}

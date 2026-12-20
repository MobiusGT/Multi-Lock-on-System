import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("12-15b-1 Mastering Export Suite, Chapters & Export History")
struct MasteringExportSuiteTests {
    private static func makeTempDir(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "MLS-12-15b-1-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. ExportFilenameTemplate

    @Test("ExportFilenameTemplate expands tokens, pads episodes, and preserves Dual eng/enm parity")
    func filenameTemplateTokensAndDualParity() {
        let template = ExportFilenameTemplate(pattern: "[{group}] {show} - {ep:02} ({track}).{lang}.{ext}")
        let context = ExportFilenameContext(
            show: "Gundam 00",
            episodeNumber: 3,
            group: "Celestial",
            lang: "eng",
            track: "No Honorifics",
            stem: "Gundam00_03",
            ext: "ass"
        )
        #expect(template.resolve(context: context, requiresLanguageDisambiguation: true)
            == "[Celestial] Gundam 00 - 03 (No Honorifics).eng.ass")

        let template3 = ExportFilenameTemplate(pattern: "{show}_E{ep:03}_{ep}.{ext}")
        var ctx3 = context
        ctx3.ext = "vtt"
        #expect(template3.resolve(context: ctx3) == "Gundam 00_E003_3.vtt")

        // When template omits {lang}, Dual Honorifics still appends .eng / .enm so sidecars never collide.
        let noLangTemplate = ExportFilenameTemplate(pattern: "[{group}] {show} - {ep:02}")
        let engTrack = HonorificsExportTrack(language: .eng, title: "English (No Honorifics)", isDefault: true, cues: [])
        let enmTrack = HonorificsExportTrack(language: .enm, title: "English (Honorifics)", isDefault: false, cues: [])
        #expect(engTrack.sidecarFilename(stem: "Ep03", fileExtension: "ass", template: noLangTemplate, context: context)
            == "[Celestial] Gundam 00 - 03.eng.ass")
        #expect(enmTrack.sidecarFilename(stem: "Ep03", fileExtension: "ass", template: noLangTemplate, context: context)
            == "[Celestial] Gundam 00 - 03.enm.ass")
        #expect(engTrack.sidecarFilename(stem: "Ep03", fileExtension: "vtt", template: noLangTemplate, context: context)
            == "[Celestial] Gundam 00 - 03.eng.vtt")
        #expect(enmTrack.sidecarFilename(stem: "Ep03", fileExtension: "vtt", template: noLangTemplate, context: context)
            == "[Celestial] Gundam 00 - 03.enm.vtt")
    }

    @Test("ExportFilenameTemplate falls back to exact legacy MLS naming when blank")
    func filenameTemplateDefaultFallback() {
        let blank = ExportFilenameTemplate(pattern: "   ")
        #expect(!blank.isConfigured)
        #expect(blank.resolve(context: ExportFilenameContext(stem: "Show Ep 01", ext: "ass", isStandalone: true))
            == "Show Ep 01.en.ass")
        #expect(blank.resolve(context: ExportFilenameContext(stem: "Show Ep 01", ext: "vtt", isStandalone: true))
            == "Show Ep 01.en.vtt")
        #expect(blank.resolve(context: ExportFilenameContext(stem: "Show Ep 01", ext: "ass", isStandalone: false))
            == "Show Ep 01.ass")
        #expect(blank.resolve(context: ExportFilenameContext(lang: "enm", stem: "Show Ep 01", ext: "ass"), requiresLanguageDisambiguation: true)
            == "Show Ep 01.enm.ass")
        #expect(blank.resolve(context: ExportFilenameContext(stem: "Show Ep 01", ext: "mkv", isMuxedMKV: true))
            == "Show Ep 01.muxed.mkv")
        #expect(blank.resolve(context: ExportFilenameContext(stem: "Show Ep 01", ext: "md", isReleaseNotes: true))
            == "Show Ep 01_release_notes.md")
    }

    @Test("ExportFilenameTemplate sanitizes path traversal, separators, colons, and control characters")
    func filenameTemplatePathTraversalSanitization() {
        let malicious = ExportFilenameTemplate(pattern: "../../etc/passwd:{show}\\..\\{ep:02}\n\0.{ext}")
        let ctx = ExportFilenameContext(show: "../Show:Name/Sub", episodeNumber: 7, stem: "Ep07", ext: "ass")
        let resolved = malicious.resolve(context: ctx)

        #expect(!resolved.contains("/"))
        #expect(!resolved.contains("\\"))
        #expect(!resolved.contains(":"))
        #expect(!resolved.contains(".."))
        #expect(!resolved.contains("\n"))
        #expect(!resolved.contains("\0"))
        #expect(!resolved.hasPrefix("."))
        #expect(resolved.hasSuffix(".ass"))

        // Pure traversal pattern falls back cleanly inside the chosen directory.
        let dir = URL(fileURLWithPath: "/tmp/mls-export-test", isDirectory: true)
        let pureTraversal = ExportFilenameTemplate(pattern: "../../..")
        let url = pureTraversal.resolveURL(in: dir, context: ExportFilenameContext(stem: "Ep07", ext: "vtt"))
        #expect(url.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL)
        #expect(url.lastPathComponent == "Ep07.vtt")
    }

    // MARK: - 2. ShowStaffCredits & Golden Zero-Regression

    @Test("ShowStaffCredits emits sanitized ASS [Script Info] lines and preserves golden zero-regression")
    func staffCreditsAndGoldenZeroRegression() {
        let cues: [ExportableSubtitleCue] = [
            ExportableSubtitleCue(
                index: 1, startMs: 1_000, endMs: 3_200, text: "Lockon, do you read me?", speakerLabel: "Tieria",
                hasLowTextConfidence: true, lowTextConfidenceReason: "OCR, disagreed", romajiComment: "Rokkuon, kikoeru ka?"
            ),
            ExportableSubtitleCue(index: 2, startMs: 3_400, endMs: 5_000, zone: .top, text: "Meanwhile {at} the station", isItalic: true),
            ExportableSubtitleCue(
                index: 3, startMs: 5_100, endMs: 7_000, text: "Wait for me!", isDualSpeaker: true, secondaryText: "I'm coming too!",
                hasLowTimingConfidence: true
            ),
            ExportableSubtitleCue(
                index: 4, startMs: 7_000, endMs: 9_000, text: "EXIT", isItalic: true, isTypeset: true, typesetCategory: "Sign, Board",
                textColorHex: "#FF8800", typesetBounds: NormalizedRect(x: 0.4, y: 0.1, width: 0.2, height: 0.1)
            ),
            ExportableSubtitleCue(index: 5, startMs: 9_100, endMs: 10_000, zone: .top, text: "Noise", isNoise: true),
            ExportableSubtitleCue(index: 6, startMs: 10_000, endMs: 12_000, zone: .top, text: "SIGN", isTypeset: true),
        ]

        let golden1080 = #"""
        [Script Info]
        ; Script generated by Multi Lock-on System
        Title: Episode 01
        ScriptType: v4.00+
        WrapStyle: 0
        ScaledBorderAndShadow: yes
        YCbCr Matrix: TV.709
        PlayResX: 1920
        PlayResY: 1080
        LayoutResX: 1920
        LayoutResY: 1080

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2.0,1.0,2,64,64,36,1
        Style: Top,Arial,43,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2.0,1.0,8,64,64,36,1
        Style: Typeset,Arial,41,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,-1,0,0,0,100,100,0,0,1,2.0,0,5,64,64,36,1
        Style: Secondary,Arial,48,&H00E8F4FF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2.0,1.0,2,64,64,100,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:00:01.00,0:00:03.20,Default,Tieria,0,0,0,[CHECK],OCR, disagreed
        Comment: 0,0:00:01.00,0:00:03.20,Default,Romaji,0,0,0,,Rokkuon, kikoeru ka?
        Dialogue: 0,0:00:01.00,0:00:03.20,Default,Tieria,0,0,0,,Lockon, do you read me?
        Dialogue: 0,0:00:03.40,0:00:05.00,Top,,0,0,0,,{\an8\i1}Meanwhile \{at\} the station
        Comment: 0,0:00:05.10,0:00:07.00,Default,,0,0,0,[TIMING],Low timing confidence.
        Dialogue: 0,0:00:05.10,0:00:07.00,Default,,0,0,0,,Wait for me!
        Dialogue: 1,0:00:05.10,0:00:07.00,Secondary,Speaker2,0,0,0,,I'm coming too!
        Dialogue: 1,0:00:07.00,0:00:09.00,Typeset,Sign_ Board,0,0,0,,{\an5\pos(960,162)\c&H0088FF&\i1}EXIT
        Dialogue: 1,0:00:10.00,0:00:12.00,Typeset,sign,0,0,0,,{\an8}SIGN

        """#

        // Nil credits and blank/group-only credits emit zero extra [Script Info] lines (byte-identical golden).
        let nilOpts = SubtitleExportOptions(videoWidth: 1920, videoHeight: 1080, title: "Episode 01", staffCredits: nil)
        let emptyOpts = SubtitleExportOptions(
            videoWidth: 1920, videoHeight: 1080, title: "Episode 01",
            staffCredits: ShowStaffCredits(translation: "   ", editing: "\n", timing: "", qc: nil, groupName: "Celestial")
        )
        #expect(ASSExporter.render(cues, options: nilOpts) == golden1080)
        #expect(ASSExporter.render(cues, options: emptyOpts) == golden1080)

        // Populated credits emit standard ASS lines with newlines stripped.
        let credits = ShowStaffCredits(
            translation: "Setsuna\nF. Seiei",
            editing: "Lockon\r\nStratos",
            timing: "Allelujah",
            qc: "Tieria\tErde",
            groupName: "Celestial"
        )
        let creditedOpts = SubtitleExportOptions(videoWidth: 1920, videoHeight: 1080, title: "Episode 01", staffCredits: credits)
        let rendered = ASSExporter.render(cues, options: creditedOpts)
        #expect(rendered.contains("Original Translation: Setsuna F. Seiei\n"))
        #expect(rendered.contains("Original Editing: Lockon Stratos\n"))
        #expect(rendered.contains("Original Timing: Allelujah\n"))
        #expect(rendered.contains("Script Updated By: Tieria Erde\n"))
    }

    // MARK: - 3. WebVTT (.vtt) Exporter & Dual eng/enm

    @Test("VTTExporter emits WEBVTT header, millisecond ranges, stripped ASS tags, italics, newlines, line:10% and Dual eng/enm")
    func vttExporterAndDualHonorifics() throws {
        let cues: [ExportableSubtitleCue] = [
            ExportableSubtitleCue(
                index: 1, startMs: 1_250, endMs: 3_500,
                text: "{\\pos(960,900)\\c&H00FF00&}Hello {\\i1}Setsuna-san{\\i0}\\NSecond line"
            ),
            ExportableSubtitleCue(
                index: 2, startMs: 4_000, endMs: 6_200, zone: .top,
                text: "Top sign line", isItalic: true
            ),
            ExportableSubtitleCue(
                index: 3, startMs: 7_000, endMs: 9_000,
                text: "{\\an8\\t(0,500,\\fscx120)}Override top cue"
            ),
            ExportableSubtitleCue(index: 4, startMs: 9_500, endMs: 10_000, text: "Ignored noise", isNoise: true),
        ]

        let rendered = VTTExporter.render(cues)
        #expect(rendered.hasPrefix("WEBVTT\n\n"))
        #expect(rendered.contains("00:00:01.250 --> 00:00:03.500\nHello <i>Setsuna-san</i>\nSecond line"))
        #expect(rendered.contains("00:00:04.000 --> 00:00:06.200 line:10%\n<i>Top sign line</i>"))
        #expect(rendered.contains("00:00:07.000 --> 00:00:09.000 line:10%\nOverride top cue"))
        #expect(!rendered.contains("\\pos"))
        #expect(!rendered.contains("\\fscx"))
        #expect(!rendered.contains("Ignored noise"))

        // Parser round-trip parity with SubtitleFileParser
        let parsed = SubtitleFileParser.parse(content: rendered, formatHint: "vtt")
        #expect(parsed.count == 3)
        #expect(parsed[0].startMs == 1_250)
        #expect(parsed[0].endMs == 3_500)
        #expect(parsed[0].isItalic)
        #expect(parsed[1].isTopZone)
        #expect(parsed[2].isTopZone)

        // Dual .eng.vtt / .enm.vtt via HonorificsExportEngine
        let engine = HonorificsExportEngine(policy: .keep)
        let analysis = try engine.analyze(cues.map { HonorificsExportCue($0) })
        #expect(analysis.hasHonorificVariants)
        let renderedVTT = try analysis.renderVTT()
        #expect(renderedVTT.count == 2)
        #expect(renderedVTT[0].track.sidecarFilename(stem: "Ep01", fileExtension: "vtt") == "Ep01.eng.vtt")
        #expect(renderedVTT[1].track.sidecarFilename(stem: "Ep01", fileExtension: "vtt") == "Ep01.enm.vtt")
        #expect(renderedVTT[0].script.contains("<i>Setsuna</i>"))
        #expect(renderedVTT[1].script.contains("<i>Setsuna-san</i>"))

        // Standalone .vtt file write
        let tmp = try Self.makeTempDir("vtt-export")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let result = try SubtitleExporter.exportStandalone(cues: cues, stem: "Ep01", to: tmp, format: .vtt)
        let vttURL = try #require(result.vttURL)
        #expect(vttURL.lastPathComponent == "Ep01.en.vtt")
        #expect(try String(contentsOf: vttURL, encoding: .utf8) == rendered)
    }

    // MARK: - 4. MasteringOperationsEngine

    @Test("MasteringOperationsEngine plans targets, collisions, fonts, and policy readiness cleanly")
    func masteringOperationsPlanAndPolicy() throws {
        let dir = try Self.makeTempDir("plan")
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceVideo = dir.appending(path: "[Celestial] Show - 01.mkv", directoryHint: .notDirectory)
        try Data("stub".utf8).write(to: sourceVideo)

        let engTrack = HonorificsExportTrack(language: .eng, title: "English (No Honorifics)", isDefault: true, cues: [])
        let enmTrack = HonorificsExportTrack(language: .enm, title: "English (Honorifics)", isDefault: false, cues: [])
        let request = MasteringExportPlanRequest(
            directory: dir,
            sourceVideoURL: sourceVideo,
            format: .combined,
            includeASS: true,
            includeSRT: true,
            includeVTT: true,
            includeReleaseNotes: true,
            includeMKVMux: true,
            dualHonorificTracks: [engTrack, enmTrack],
            stem: "Show - 01",
            showName: "Show",
            episodeTitle: "Show - 01",
            episodeNumber: 1,
            staffCredits: ShowStaffCredits(groupName: "Celestial"),
            filenameTemplate: ExportFilenameTemplate(pattern: "[{group}] {show} - {ep:02}"),
            assStyleProfile: ASSStyleStarterPreset.classicFansub.profile
        )

        let plan = MasteringOperationsEngine.buildExportPlan(request)
        #expect(plan.hasDualHonorifics)
        #expect(plan.includesReleaseNotes)
        #expect(!plan.hasBlockingCollisions)
        #expect(plan.assTargets.map(\.filename) == ["[Celestial] Show - 01.eng.ass", "[Celestial] Show - 01.enm.ass"])
        #expect(plan.vttTargets.map(\.filename) == ["[Celestial] Show - 01.eng.vtt", "[Celestial] Show - 01.enm.vtt"])
        #expect(plan.srtTarget?.filename == "[Celestial] Show - 01.srt")
        #expect(plan.releaseNotesTarget?.filename == "[Celestial] Show - 01_release_notes.md")
        // MKV output must NEVER collide with source video!
        #expect(plan.mkvTarget?.filename == "[Celestial] Show - 01.muxed.mkv")
        #expect(plan.mkvTarget?.collidesWithSourceMedia == false)
        #expect(plan.fontDependencies.contains("Gandhi Sans"))

        // Policy readiness evaluation
        let warnSnap = MasteringReadinessSnapshot(exportableCueCount: 100, preExportQCWarnings: 2)
        #expect(MasteringOperationsEngine.evaluateReadiness(warnSnap, policy: .draft).isReady)
        #expect(MasteringOperationsEngine.evaluateReadiness(warnSnap, policy: .standard).isReady)
        #expect(!MasteringOperationsEngine.evaluateReadiness(warnSnap, policy: .strict).isReady)

        let errSnap = MasteringReadinessSnapshot(exportableCueCount: 100, flaggedCueCount: 1, preExportQCErrors: 1)
        #expect(MasteringOperationsEngine.evaluateReadiness(errSnap, policy: .draft).isReady)
        #expect(!MasteringOperationsEngine.evaluateReadiness(errSnap, policy: .standard).isReady)
        #expect(!MasteringOperationsEngine.evaluateReadiness(errSnap, policy: .strict).isReady)
    }

    // MARK: - 5. Zero-AI vDSP Chapter Bridge + OGM .txt / Matroska .xml Round-Trips

    @Test("ChapterMetadataEngine builds deterministic vDSP OP/ED chapters for cold-open and immediate-OP episodes")
    func vdspChapterBuilder() {
        let durationMs = 24 * 60_000

        // Cold open (> 10 s before OP), mid-break eyecatch hint, ED, and 30 s preview
        let coldOpenMatches = [
            AcousticThemeMatch(label: "OP1", startMs: 95_000, endMs: 185_000, confidence: 0.91),
            AcousticThemeMatch(label: "ED1", startMs: 1_320_000, endMs: 1_410_000, confidence: 0.88),
        ]
        let coldOpen = ChapterMetadataEngine.buildChaptersFromAcousticThemes(
            matches: coldOpenMatches,
            durationMs: durationMs,
            midBreakHintMs: 750_000
        )
        #expect(coldOpen.map(\.title) == ["Prologue", "Opening", "Part A", "Part B", "Ending", "Preview"])
        #expect(coldOpen[0].startMs == 0 && coldOpen[0].endMs == 95_000)
        #expect(coldOpen[1].kind == .opening && coldOpen[1].startMs == 95_000 && coldOpen[1].endMs == 185_000)
        #expect(coldOpen[2].startMs == 185_000 && coldOpen[2].endMs == 750_000)
        #expect(coldOpen[3].startMs == 750_000 && coldOpen[3].endMs == 1_320_000)
        #expect(coldOpen[4].kind == .ending && coldOpen[4].startMs == 1_320_000 && coldOpen[4].endMs == 1_410_000)
        #expect(coldOpen[5].kind == .preview && coldOpen[5].startMs == 1_410_000 && coldOpen[5].endMs == durationMs)

        // Immediate OP (<= 10 s), no mid-break, and long post-ED Epilogue (> 45 s)
        let immediateMatches = [
            AcousticThemeMatch(label: "Opening", startMs: 2_000, endMs: 92_000, confidence: 0.95),
            AcousticThemeMatch(label: "Ending", startMs: 1_260_000, endMs: 1_350_000, confidence: 0.92),
        ]
        let immediate = ChapterMetadataEngine.buildChaptersFromAcousticThemes(
            matches: immediateMatches,
            durationMs: durationMs
        )
        #expect(immediate.map(\.title) == ["Opening", "Part A", "Ending", "Epilogue"])
        #expect(immediate[0].startMs == 0)
        #expect(immediate[3].startMs == 1_350_000 && immediate[3].endMs == durationMs)
    }

    @Test("ChapterMetadataEngine round-trips OGM .txt (with BOM/CRLF) and Matroska .xml (with XML entity escaping)")
    func ogmAndMatroskaXMLRoundTrip() throws {
        let original: [ChapterDraft] = [
            ChapterDraft(title: "Prologue & Cold Open", startMs: 0, endMs: 90_500),
            ChapterDraft(title: "Opening <OP1>", startMs: 90_500, endMs: 180_250),
            ChapterDraft(title: "Part A: \"Zero\" & 'One'", startMs: 180_250, endMs: 1_320_000),
            ChapterDraft(title: "Ending", startMs: 1_320_000, endMs: 1_410_000),
        ]

        // OGM .txt round-trip (with UTF-8 BOM + CRLF injected)
        let ogm = ChapterMetadataEngine.serializeOGMChapters(original, durationMs: 1_410_000)
        #expect(ogm.contains("CHAPTER01=00:00:00.000"))
        #expect(ogm.contains("CHAPTER01NAME=Prologue & Cold Open"))
        #expect(ogm.contains("CHAPTER02=00:01:30.500"))
        let bomCRLF = "\u{FEFF}" + ogm.replacingOccurrences(of: "\n", with: "\r\n")
        let parsedOGM = try ChapterMetadataEngine.parseOGMChapters(bomCRLF, durationMs: 1_410_000)
        #expect(parsedOGM.count == original.count)
        for (lhs, rhs) in zip(parsedOGM, original) {
            #expect(lhs.title == rhs.title)
            #expect(lhs.startMs == rhs.startMs)
            #expect(lhs.endMs == rhs.endMs)
        }

        // Matroska .xml round-trip (nanosecond timestamps + XML entity escaping)
        let xml = ChapterMetadataEngine.serializeMatroskaXMLChapters(original, durationMs: 1_410_000)
        #expect(xml.contains("<ChapterTimeStart>00:01:30.500000000</ChapterTimeStart>"))
        #expect(xml.contains("<ChapterString>Prologue &amp; Cold Open</ChapterString>"))
        #expect(xml.contains("<ChapterString>Opening &lt;OP1&gt;</ChapterString>"))
        #expect(xml.contains("<ChapterString>Part A: &quot;Zero&quot; &amp; &apos;One&apos;</ChapterString>"))
        let parsedXML = try ChapterMetadataEngine.parseMatroskaXMLChapters(xml, durationMs: 1_410_000)
        #expect(parsedXML.count == original.count)
        for (lhs, rhs) in zip(parsedXML, original) {
            #expect(lhs.title == rhs.title)
            #expect(lhs.startMs == rhs.startMs)
            #expect(lhs.endMs == rhs.endMs)
        }
    }

    // MARK: - 6. EpisodeExportRecordStore, Clear-Cache Survival & Progress Matrix Lifecycle

    @Test("EpisodeExportRecordStore saves atomically under Projects/<id>/export_history, rejects symlinks/traversal, and survives clearJobCache")
    func exportRecordStoreConfinementAndCacheSurvival() throws {
        let root = try Self.makeTempDir("export-history")
        defer { try? FileManager.default.removeItem(at: root) }

        let jobID = UUID()
        let store = EpisodeExportRecordStore.forJob(jobID, rootDirectory: root)
        #expect(store.directory.path.contains("/Projects/\(jobID.uuidString)/export_history"))

        let cue = CheckpointCueSnapshot(index: 1, startMs: 1_000, endMs: 3_000, text: "Target locked.")
        let rev = EpisodeExportRecord.computeSubtitleRevision(cues: [cue])
        let older = EpisodeExportRecord(
            exportedAtMs: 1_700_000_000_000,
            format: .ass,
            destinationPaths: ["/Exports/Ep01.ass"],
            subtitleRevision: rev,
            cuesSnapshot: [cue],
            fontDependencies: ["Arial"],
            masteringPolicy: .standard,
            verificationStatus: .unverifiedExported
        )
        let newer = EpisodeExportRecord(
            exportedAtMs: 1_700_000_005_000,
            format: .mkv,
            destinationPaths: ["/Exports/Ep01.muxed.mkv", "/Exports/Ep01.ass"],
            subtitleRevision: rev,
            cuesSnapshot: [cue],
            assStyleProfile: ASSStyleStarterPreset.cleanStreaming.profile,
            fontDependencies: ["Helvetica Neue"],
            masteringPolicy: .strict,
            verificationStatus: .verified
        )

        try store.save(older)
        try store.save(newer)

        // Newest-first listing & load round-trip
        let listed = try store.list()
        #expect(listed.map(\.id) == [newer.id, older.id])
        #expect(try store.latest() == newer)
        #expect(try store.load(id: older.id) == older)

        // Owner-only 0o600 permissions
        let savedPath = store.directory.appending(path: EpisodeExportRecordStore.filename(for: newer.id)).path
        let perms = (try FileManager.default.attributesOfItem(atPath: savedPath)[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        // Traversal & foreign filenames rejected
        #expect(throws: EpisodeExportRecordStoreError.self) {
            _ = try store.load(filename: "../secret.json")
        }
        #expect(throws: EpisodeExportRecordStoreError.self) {
            _ = try store.load(filename: "not-a-uuid.json")
        }

        // Symlinked file rejected
        let decoy = root.appending(path: "decoy.json")
        try Data("{}".utf8).write(to: decoy)
        let symlinkID = UUID()
        let symlinkURL = store.directory.appending(path: EpisodeExportRecordStore.filename(for: symlinkID))
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: decoy)
        #expect(throws: EpisodeExportRecordStoreError.self) {
            _ = try store.load(id: symlinkID)
        }
        try? FileManager.default.removeItem(at: symlinkURL)

        // Survives StageCacheManager.clearJobCache and clearAllJobCaches
        let cache = StageCacheManager(rootDirectory: root)
        let cacheDir = try ProjectStorageLayout(baseURL: root).cacheDirectory(for: jobID)
        try Data("cache".utf8).write(to: cacheDir.appending(path: "manifest.json"))
        cache.clearJobCache(jobUID: jobID)
        #expect(try store.latest() == newer)
        cache.clearAllJobCaches()
        #expect(try store.latest() == newer)
    }

    @Test("SeasonProgressMatrixEngine distinguishes Ready → Exported → Verified → Outdated cleanly")
    func seasonProgressExportLifecycleTransitions() {
        let allCached: [PipelineStage: StageCacheState] = [
            .stage1CueDetection: .cached, .stage15AudioSTT: .cached,
            .stage2VisionOCR: .cached, .stage25Enrichment: .cached,
        ]
        func baseInput(
            record: EpisodeExportRecord? = nil,
            currentRevision: Int? = 42,
            fallbackFile: String? = nil
        ) -> EpisodeProgressInput {
            EpisodeProgressInput(
                episodeTitle: "Ep 01",
                phase: .completed,
                stageStates: allCached,
                cueCount: 100,
                flaggedCueCount: 0,
                preExportQCErrors: 0,
                exportedFilename: fallbackFile,
                latestExportRecord: record,
                currentSubtitleRevision: currentRevision
            )
        }

        // 1. Ready (zero blockers, no export yet)
        let readyRow = SeasonProgressMatrixEngine.evaluate(baseInput())
        #expect(readyRow.isReadyToMaster)
        #expect(readyRow.exportReadiness == .ready)
        #expect(readyRow.nextAction == .exportMaster)
        #expect(readyRow.export.state == .notRun)

        // 2. Exported (matching revision, unverified)
        let exportedRecord = EpisodeExportRecord(
            format: .ass,
            destinationPaths: ["/CustomOutput/Ep01.ass"],
            subtitleRevision: 42,
            verificationStatus: .unverifiedExported
        )
        let exportedRow = SeasonProgressMatrixEngine.evaluate(baseInput(record: exportedRecord, currentRevision: 42))
        #expect(exportedRow.exportReadiness == .exported)
        #expect(exportedRow.nextAction == .ready)
        #expect(exportedRow.export.state == .done)
        #expect(exportedRow.completionPercent == 100)

        // 3. Verified (matching revision, verified)
        var verifiedRecord = exportedRecord
        verifiedRecord.verificationStatus = .verified
        let verifiedRow = SeasonProgressMatrixEngine.evaluate(baseInput(record: verifiedRecord, currentRevision: 42))
        #expect(verifiedRow.exportReadiness == .verified)
        #expect(verifiedRow.nextAction == .ready)
        #expect(verifiedRow.export.state == .done)
        #expect(verifiedRow.export.detail.contains("Verified master"))

        // 4. Outdated (subtitle revision changed after export)
        let outdatedRow = SeasonProgressMatrixEngine.evaluate(baseInput(record: verifiedRecord, currentRevision: 99))
        #expect(outdatedRow.exportReadiness == .outdated)
        #expect(outdatedRow.nextAction == .exportMaster)
        #expect(outdatedRow.export.state == .warning("Outdated"))
        #expect(!outdatedRow.export.isSatisfied)
        #expect(outdatedRow.completionPercent < 100)
    }

    // MARK: - 7. .zgmfx Round-Trip & Zero Stage 1–3.5 Fingerprint Churn

    @Test("Staff Credits and Filename Template round-trip in .zgmfx and cause zero Stage 1–3.5 fingerprint churn")
    func zgmfxRoundTripAndZeroFingerprintChurn() throws {
        let baseSnapshot = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [ShowGlossaryEntry(term: "Lockon", category: "Name")]
        )
        var editedSnapshot = baseSnapshot
        editedSnapshot.staffCredits = ShowStaffCredits(
            translation: "Setsuna", editing: "Lockon", timing: "Allelujah", qc: "Tieria", groupName: "Celestial"
        )
        editedSnapshot.exportFilenameTemplate = "[{group}] {show} - {ep:02}.{lang}.{ext}"

        // Zero Stage 1–3.5 cache fingerprint churn!
        #expect(ShowPresetFingerprint.presetHash(snapshot: baseSnapshot) == ShowPresetFingerprint.presetHash(snapshot: editedSnapshot))
        #expect(ShowPresetFingerprint.stagesInvalidatedByExportMetadataChange().isEmpty)

        // .zgmfx write/read round-trip + Same Episode & Season Carryover payload adoption
        let root = try Self.makeTempDir("zgmfx")
        defer { try? FileManager.default.removeItem(at: root) }
        let bundleURL = root.appending(path: "Ep01.zgmfx", directoryHint: .isDirectory)

        let bundle = ZGMFXBundle(
            manifest: ZGMFXManifest(
                episodeID: UUID(), showID: UUID(), createdAt: .now, updatedAt: .now,
                sourceMediaFingerprint: nil, appVersion: "1.2.0"
            ),
            preset: ZGMFXPreset(name: "Gundam 00", honorificsPolicy: .keep, snapshot: editedSnapshot)
        )
        try bundle.write(to: bundleURL)
        let decoded = try ZGMFXBundle.read(from: bundleURL)
        let decodedPreset = try #require(decoded.preset)
        #expect(decodedPreset.staffCredits == editedSnapshot.staffCredits)
        #expect(decodedPreset.exportFilenameTemplate == editedSnapshot.exportFilenameTemplate)
        #expect(decodedPreset.staffCredits(applying: .seasonCarryover) == editedSnapshot.staffCredits)
        #expect(decodedPreset.exportFilenameTemplate(applying: .seasonCarryover) == editedSnapshot.exportFilenameTemplate)
        #expect(decodedPreset.staffCredits(applying: .all) == editedSnapshot.staffCredits)
        #expect(decodedPreset.exportFilenameTemplate(applying: .all) == editedSnapshot.exportFilenameTemplate)

        // Backward compatibility: pre-12-15b-1 preset.json without staffCredits / exportFilenameTemplate decodes with nil.
        let legacyBundleURL = root.appending(path: "Legacy.zgmfx", directoryHint: .isDirectory)
        let legacyBundle = ZGMFXBundle(
            manifest: bundle.manifest,
            preset: ZGMFXPreset(name: "Legacy", honorificsPolicy: .flagMismatches, snapshot: baseSnapshot)
        )
        try legacyBundle.write(to: legacyBundleURL)
        let decodedLegacy = try ZGMFXBundle.read(from: legacyBundleURL)
        #expect(decodedLegacy.preset?.staffCredits == nil)
        #expect(decodedLegacy.preset?.exportFilenameTemplate == nil)
    }
}

import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("S-026 SubtitleExporter (.srt, styled .ass, Release Notes)")
struct SubtitleExporterTests {
    @Test("SRTExporter formats timestamps, sequential indices, italics, dual speaker, and excludes noise")
    func srtRendering() {
        let cues = [
            ExportableSubtitleCue(
                index: 1,
                startMs: 12_400,
                endMs: 15_850,
                text: "All targeting relays are online."
            ),
            ExportableSubtitleCue(
                index: 2,
                startMs: 20_000,
                endMs: 22_000,
                zone: .top,
                text: "CH-04 LIVE",
                isNoise: true
            ),
            ExportableSubtitleCue(
                index: 3,
                startMs: 31_050,
                endMs: 34_600,
                text: "- Clear the launch bay!",
                isDualSpeaker: true,
                secondaryText: "- Copy that."
            ),
            ExportableSubtitleCue(
                index: 4,
                startMs: 3_661_005,
                endMs: 3_665_250,
                text: "We're not retreating this time.",
                isItalic: true
            ),
        ]

        let srt = SRTExporter.render(cues)
        #expect(!srt.contains("CH-04 LIVE"))
        #expect(srt.contains("1\n00:00:12,400 --> 00:00:15,850\nAll targeting relays are online."))
        #expect(srt.contains("2\n00:00:31,050 --> 00:00:34,600\n- Clear the launch bay!\n- Copy that."))
        #expect(srt.contains("3\n01:01:01,005 --> 01:01:05,250\n<i>We're not retreating this time.</i>"))
    }

    @Test("ASSExporter emits valid Script Info, 4 V4+ Styles, Top \\an8, italics, Secondary speaker, and positioned colored Typeset")
    func assRendering() {
        let cues = [
            ExportableSubtitleCue(
                index: 1,
                startMs: 12_400,
                endMs: 15_850,
                text: "Line one\nLine two",
                isItalic: true
            ),
            ExportableSubtitleCue(
                index: 2,
                startMs: 18_000,
                endMs: 21_500,
                zone: .top,
                text: "Upper caption"
            ),
            ExportableSubtitleCue(
                index: 3,
                startMs: 24_000,
                endMs: 26_000,
                text: "IGNORE ME",
                isNoise: true
            ),
            ExportableSubtitleCue(
                index: 4,
                startMs: 31_050,
                endMs: 34_600,
                text: "- Clear the launch bay!\n- Copy that.",
                isDualSpeaker: true,
                secondaryText: "Copy that."
            ),
            ExportableSubtitleCue(
                index: 5,
                startMs: 48_200,
                endMs: 52_000,
                zone: .top,
                text: "ORBITAL RELAY — SECTOR 07",
                isTypeset: true,
                typesetCategory: "sign",
                textColorHex: "#38BDF8",
                typesetBounds: NormalizedRect(x: 0.20, y: 0.06, width: 0.60, height: 0.08)
            ),
        ]

        let options = SubtitleExportOptions(
            videoWidth: 1920,
            videoHeight: 1080,
            title: "Episode 01"
        )
        let ass = ASSExporter.render(cues, options: options)

        #expect(ass.contains("[Script Info]"))
        #expect(ass.contains("ScriptType: v4.00+"))
        #expect(ass.contains("PlayResX: 1920"))
        #expect(ass.contains("PlayResY: 1080"))
        #expect(ass.contains("[V4+ Styles]"))
        #expect(ass.contains("Style: Default,"))
        #expect(ass.contains("Style: Top,"))
        #expect(ass.contains("Style: Typeset,"))
        #expect(ass.contains("Style: Secondary,"))
        #expect(ass.contains("[Events]"))
        #expect(!ass.contains("IGNORE ME"))

        // Italic default cue with \N line break
        #expect(ass.contains("Dialogue: 0,0:00:12.40,0:00:15.85,Default,,0,0,0,,{\\i1}Line one\\NLine two"))

        // Top zone cue with Top style and \an8
        #expect(ass.contains("Dialogue: 0,0:00:18.00,0:00:21.50,Top,,0,0,0,,{\\an8}Upper caption"))

        // Dual speaker emits Default + Secondary simultaneous events
        #expect(ass.contains("Dialogue: 0,0:00:31.05,0:00:34.60,Default,,0,0,0,,- Clear the launch bay!"))
        #expect(ass.contains("Dialogue: 1,0:00:31.05,0:00:34.60,Secondary,Speaker2,0,0,0,,- Copy that."))

        // Typeset cue maps category to Name, #38BDF8 -> &HF8BD38& (BGR), and center of (0.20..0.80, 0.06..0.14) -> (960, 108)
        #expect(ASSExporter.assColorCode(fromHex: "#38BDF8") == "&HF8BD38&")
        #expect(ass.contains("Dialogue: 1,0:00:48.20,0:00:52.00,Typeset,sign,0,0,0,,{\\an5\\pos(960,108)\\c&HF8BD38&}ORBITAL RELAY — SECTOR 07"))
    }

    @Test("ASSExporter centisecond rounding rolls .996 cleanly to next second")
    func assTimestampRollover() {
        #expect(ASSExporter.formatTimestamp(59_996) == "0:01:00.00")
        #expect(ASSExporter.formatTimestamp(3_599_998) == "1:00:00.00")
    }

    @Test("SubtitleExporter writes .srt, .ass, and _release_notes.md and rejects read-only folder cleanly")
    func diskExportAndReadOnlyError() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "MultiLockOnSystem-ExportTest-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_500, text: "Hello world."),
            ExportableSubtitleCue(index: 2, startMs: 4_000, endMs: 5_000, text: "BUG", isNoise: true),
        ]
        let revisions = [
            TranslationRevisionEntry(
                cueID: UUID(),
                timestampMs: 1_000,
                originalText: "Hello world.",
                revisedText: "Greetings, world.",
                audioContext: "世界よ、こんにちは。",
                rationale: "Match formal tone"
            ),
        ]
        let options = SubtitleExportOptions(
            exportSRT: true,
            exportASS: true,
            exportReleaseNotes: true,
            videoWidth: 1280,
            videoHeight: 720,
            title: "Episode_01.mkv",
            presetName: "Sample Anime",
            sourceLanguage: "jpn"
        )

        let stem = SubtitleExporter.baseFilenameStem(
            forVideoPath: "/Volumes/Media/Episode_01.mkv",
            fallbackTitle: "Episode_01"
        )
        #expect(stem == "Episode_01")

        let result = try SubtitleExporter.export(
            cues: cues,
            revisions: revisions,
            stem: stem,
            to: tempDir,
            options: options
        )
        #expect(result.exportedCueCount == 1)
        #expect(result.skippedNoiseCount == 1)
        #expect(result.exportedFiles.count == 3)

        let srtURL = try #require(result.srtURL)
        let assURL = try #require(result.assURL)
        let notesURL = try #require(result.releaseNotesURL)
        #expect(srtURL.lastPathComponent == "Episode_01.srt")
        #expect(assURL.lastPathComponent == "Episode_01.ass")
        #expect(notesURL.lastPathComponent == "Episode_01_release_notes.md")

        let assContent = try String(contentsOf: assURL, encoding: .utf8)
        #expect(assContent.contains("PlayResX: 1280"))
        #expect(assContent.contains("PlayResY: 720"))
        let notesContent = try String(contentsOf: notesURL, encoding: .utf8)
        #expect(notesContent.contains("| `00:00:01.000` | Hello world. | Greetings, world. |"))

        // Read-only directory throws actionable SubtitleExportError.destinationNotWritable
        let readOnlyDir = tempDir.appending(path: "ReadOnly", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: readOnlyDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyDir.path)
        }

        #expect(throws: SubtitleExportError.destinationNotWritable(readOnlyDir.path)) {
            _ = try SubtitleExporter.export(
                cues: cues,
                revisions: revisions,
                stem: stem,
                to: readOnlyDir,
                options: options
            )
        }
    }
}

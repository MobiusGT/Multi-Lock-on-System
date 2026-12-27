import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("21k · ASS review comments")
struct Milestone21kKitTests {
    private let enabled = SubtitleExportOptions(includeReviewMetadata: true)

    private func comments(_ script: String) -> [KaraokeScriptEvent] {
        script.split(whereSeparator: \.isNewline).compactMap { KaraokeScriptEvent(line: $0) }
            .filter { $0.isComment && $0.effect.hasPrefix("mls:") }
    }

    @Test func roundTripAndFraming() throws {
        let text = "  朝, {first}\r\nDialogue: 0,\rComment: 0,\n\\N \\{x\\}\n\nlast\u{2028}  "
        let cue = ExportableSubtitleCue(
            index: 1, startMs: 1001, endMs: 2577, text: "A sign", speakerLabel: "Mei, A",
            userModifiedTiming: true, userApprovedText: true, romajiComment: "Existing Romaji",
            isSign: true, signComment: "Sign: {gate}\r\nwest", song: .init(section: .ed),
            frameTiming: .init(start: .init(ms: 1001, centiseconds: 99), end: .init(ms: 2577, centiseconds: 257)),
            cueID: UUID(), sttOriginal: text, sttRomanized: "A\rB\nC", sttEnglish: "{one}\r\n{two}",
            cueLocks: [.text, .endTime], isBookmarked: true
        )
        var options = enabled
        options.sourceLanguage = "kor"
        options.reviewTrack = .init(title: "Track, B", language: "eng", isDefault: false, isForced: true)
        let script = ASSExporter.render([cue], options: options)
        let rows = comments(script)
        try #require(rows.count == 5)
        #expect(rows.map(\.effect) == ["mls:file", "mls:data", "mls:stt", "mls:romaji", "mls:ai"])
        #expect(rows[2].text.contains(#"\{first\}\r\NDialogue:"#))
        #expect(!script.contains("\r"))
        let clean = ASSExporter.render([cue])
        #expect(script.components(separatedBy: "\n").filter { !$0.contains(",mls:") }.joined(separator: "\n").utf8.elementsEqual(clean.utf8))
        #expect(clean.contains(",[SIGN],") && clean.contains(",Romaji,"))
        for row in rows.prefix(2) {
            let bytes = try #require(Data(base64Encoded: row.text))
            #expect(bytes.base64EncodedString() == row.text)
            #expect(!bytes.contains(10) && !bytes.contains(13))
            #expect(try JSONSerialization.jsonObject(with: bytes) is [String: Any])
        }
        let result = try #require(try ASSReviewMetadata.read(script))
        #expect(result.file.version == 1 && result.file.appVersion == MLSCLICommandEngine.versionString)
        #expect(result.file.track == options.reviewTrack && result.file.sourceLanguage == "kor")
        let row = try #require(result.records.first)
        #expect(row.stt.utf8.elementsEqual(text.utf8))
        #expect(row.romaji == cue.sttRomanized && row.ai == cue.sttEnglish)
        let data = row.cue
        #expect(data.version == 1 && data.cueID == cue.cueID)
        #expect(data.isSign && data.signComment == cue.signComment && data.song == cue.song)
        #expect(data.locks == cue.cueLocks && data.isBookmarked && data.speakerLabel == cue.speakerLabel)
        #expect(data.userApprovedText && !data.userApprovedTiming && !data.userModifiedText && data.userModifiedTiming)
        #expect(data.frameTiming == cue.frameTiming && data.startMs == cue.startMs && data.endMs == cue.endMs)
        #expect(data.eventCount == 1 && data.events.first?.style == "sign")
        #expect(data.events.first?.startMs == 990 && data.events.first?.endMs == 2570)
    }

    @Test(arguments: [true, false])
    func reorderedKaraoke(guide: Bool) throws {
        let look = KaraokeStyle(name: "Indigo", fontSize: 48, isBold: true, animation: .init(
            fillEffect: .verticalGradient, popOff: .init(structure: .twoLayerLeaveBehind), hasGuide: guide
        ))
        var karaoke = CueKaraoke(leadCs: 17, syllables: [
            .init(text: "Sun", durationCs: 60), .init(text: "rise", durationCs: 123, tagStyle: .k)
        ], style: look)
        karaoke.leadTags = #"\an5\i1"#
        let song = ExportableSubtitleCue(index: 1, startMs: 1000, endMs: 3000, text: karaoke.text,
            userApprovedTiming: true, song: .init(section: .op, isKaraoke: true), karaoke: karaoke, cueID: UUID(),
            sttOriginal: "朝", cueLocks: .startTime)
        let other = ExportableSubtitleCue(index: 2, startMs: 1000, endMs: 3000, text: "Same start",
            isDualSpeaker: true, secondaryText: "And end", cueID: UUID(), sttOriginal: "Second")
        var duplicate = other
        duplicate.index = 3
        duplicate.cueID = UUID()
        duplicate.sttOriginal = "Third"
        let script = ASSExporter.render([song, other, duplicate], options: enabled)
        let lines = script.components(separatedBy: "\n")
        let dialogue = lines.filter { $0.hasPrefix("Dialogue:") }
        // FFmpeg can interleave tracks and permute ties. Move all hidden records, too.
        let shuffled = lines.filter { !$0.hasPrefix("Dialogue:") && !$0.hasPrefix("Comment:") }
            + lines.filter { $0.hasPrefix("Comment:") }.reversed() + dialogue.reversed()
        let result = try #require(try ASSReviewMetadata.read(shuffled.joined(separator: "\r\n")))
        let row = try #require(result.records.first { $0.cue.cueID == song.cueID })
        #expect(row.cue.eventCount > 2 && row.cue.eventCount == dialogue.count - 4)
        #expect(row.cue.karaoke == karaoke && row.cue.song == song.song && row.cue.userApprovedTiming)
        #expect(row.cue.karaoke?.animation.hasGuide == guide && row.cue.karaoke?.animation.popOff != nil)
        #expect(row.cue.karaoke?.leadCs == 17 && row.stt == "朝")
        #expect(result.records.first { $0.cue.cueID == other.cueID }?.stt == "Second")
        #expect(result.records.first { $0.cue.cueID == duplicate.cueID }?.stt == "Third")
        #expect(Set(result.records.flatMap(\.dialogueIndices)) == Set(dialogue.indices))
        #expect(throws: ASSReviewMetadata.ReadError.unmatchedEvents) {
            try ASSReviewMetadata.read(shuffled.dropLast().joined(separator: "\n"))
        }
    }

    @Test func malformed() throws {
        let cue = ExportableSubtitleCue(index: 1, startMs: 10, endMs: 2000, text: "Original")
        let script = ASSExporter.render([cue], options: enabled)
        let rows = comments(script)
        #expect(rows.count == 2)
        for row in rows {
            for bad in ["!", String(row.text.dropLast()), String(row.text.dropLast(4)), "e30=", String(repeating: "A", count: 2_100_000)] {
                #expect(throws: ASSReviewMetadata.ReadError.self) {
                    try ASSReviewMetadata.read(script.replacingOccurrences(of: row.text, with: bad))
                }
            }
            #expect(throws: ASSReviewMetadata.ReadError.malformed) { try ASSReviewMetadata.read(script + row.line) }
        }
        let payload = try #require(rows.last?.text)
        let json = String(decoding: try #require(Data(base64Encoded: payload)), as: UTF8.self)
        for (field, replacement) in [("\"version\":1", "\"version\":2"), ("\"eventCount\":1", "\"eventCount\":9999"), ("\"startMs\":10", "\"startMs\":-1")] {
            let bad = Data(json.replacingOccurrences(of: field, with: replacement).utf8).base64EncodedString()
            #expect(throws: ASSReviewMetadata.ReadError.malformed) {
                try ASSReviewMetadata.read(script.replacingOccurrences(of: payload, with: bad))
            }
        }
        #expect(throws: ASSReviewMetadata.ReadError.unmatchedEvents) {
            try ASSReviewMetadata.read(script.replacingOccurrences(of: "Original", with: "Changed"))
        }
    }

    @Test func privateFields() throws {
        var options = enabled
        options.protectedInputURLs = [URL(filePath: "/Volumes/private/secret.mkv")]
        options.title = "/Users/private/source.mkv"
        options.presetName = "sk-secretKey"
        options.sourceLanguage = "http://localhost:9000/v1"
        options.reviewTrack = .init(title: "api_key=PRIVATE", language: "192.168.1.2:9876")
        let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1000, text: "Hi",
            speakerLabel: "/Users/private/models", signComment: "Bearer PRIVATE",
            karaoke: .init(syllables: [.init(text: "Hi", durationCs: 100)], style: .init(name: "/tmp/private")),
            sttOriginal: "https://private.example/v1", sttRomanized: "~/private/models", sttEnglish: "sk-secretKey")
        let script = ASSExporter.render([cue], options: options)
        let result = try #require(try ASSReviewMetadata.read(script))
        #expect(result.records.count == 1)
        for row in comments(script) {
            let decoded = Data(base64Encoded: row.text).map { String(decoding: $0, as: UTF8.self) } ?? ""
            for token in ["private", "secretKey", "localhost", "192.168", "/Users", "/Volumes", "/tmp"] {
                #expect(!(row.line + decoded).localizedCaseInsensitiveContains(token))
            }
        }
    }

    @Test func offAndPlainFormats() throws {
        let cue = ExportableSubtitleCue(index: 1, startMs: 1, endMs: 2000, text: "Visible",
            hasLowTextConfidence: true, hasLowTimingConfidence: true, sttOriginal: "Hidden", sttRomanized: "   ")
        let clean = ASSExporter.render([cue])
        #expect(!SubtitleExportOptions().includeReviewMetadata)
        #expect(try ASSReviewMetadata.read(clean) == nil)
        #expect(clean.utf8.elementsEqual(ASSExporter.render([cue], options: .init(includeReviewMetadata: false)).utf8))
        let script = ASSExporter.render([cue], options: enabled)
        #expect(script.contains(",[CHECK],") && script.contains(",[TIMING],"))
        #expect(comments(script).map(\.effect) == ["mls:file", "mls:data", "mls:stt"])
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var options = enabled
        options.exportVTT = true
        let result = try SubtitleExporter.export(cues: [cue], stem: "Track", to: root, options: options)
        #expect(try Data(contentsOf: #require(result.srtURL)) == Data(SRTExporter.render([cue]).utf8))
        #expect(try Data(contentsOf: #require(result.vttURL)) == Data(VTTExporter.render([cue]).utf8))
        let track = BuiltSubtitleTrack(kind: .japaneseOriginal, isForced: true, cues: [cue])
        let header = try #require(try ASSReviewMetadata.read(track.renderASS(options: enabled))).file
        #expect(header.track.title == track.title && header.track.language == "jpn" && header.track.isForced)
    }
}

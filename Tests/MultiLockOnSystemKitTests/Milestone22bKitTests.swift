import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// 22b (S-194): how a subtitle file is read, and drafts of Stage 1 in an archive.
@Suite("22b Subtitle encodings, long cues and archived drafts")
struct Milestone22bKitTests {
    private static let warning = "Decoded as Latin-1 because the file was not valid UTF-8."

    private func parse(_ data: Data, _ ext: String, limits: SubtitleImportLimits = .default) throws -> SubtitleImportResult {
        let url = FileManager.default.temporaryDirectory.appending(path: "mls-22b-\(UUID().uuidString).\(ext)")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try SubtitleImportEngine.parse(url: url, limits: limits)
    }

    private static func text(_ format: String, _ line: String) -> String {
        switch format {
        case "vtt": "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n\(line)\n"
        case "srt": "1\n00:00:01,000 --> 00:00:02,000\n\(line)\n"
        default: "[Script Info]\nScriptType: v4.00+\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
            + "Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,\(line)\n"
        }
    }

    // MARK: Encodings

    @Test("WebVTT that is not UTF-8 is refused", arguments: [String.Encoding.isoLatin1, .utf16]) func strictVTT(_ encoding: String.Encoding) throws {
        let data = try #require(Self.text("vtt", "Café").data(using: encoding))
        let error = #expect(throws: SubtitleImportError.self) { try parse(data, "vtt") }
        guard case .malformedFile(let reason) = error else { return #expect(Bool(false), "\(String(describing: error))") }
        #expect(reason.contains("UTF-8"))
    }

    @Test("Valid UTF-8 comes in without a warning", arguments: ["vtt", "srt", "ass", "ssa"]) func utf8(_ format: String) throws {
        for mark in [Data(), Data([0xEF, 0xBB, 0xBF])] {
            let result = try parse(mark + Data(Self.text(format, "Café 夜").utf8), format)
            #expect(result.cues.map(\.text) == ["Café 夜"] && result.summary.warnings.isEmpty && !result.summary.detail.contains("Latin-1"))
        }
    }

    @Test("SubRip and ASS in Latin-1 come in with a warning that the summary shows", arguments: ["srt", "ass", "ssa"]) func latin1(_ format: String) throws {
        let result = try parse(#require(Self.text(format, "Café").data(using: .isoLatin1)), format)
        #expect(result.cues.map(\.text) == ["Café"])
        #expect(result.summary.warnings == [Self.warning] && result.summary.detail.hasSuffix(Self.warning))
    }

    @Test("UTF-16 with a byte order mark still works for SubRip") func utf16() throws {
        let result = try parse(#require(Self.text("srt", "夜").data(using: .utf16)), "srt")
        #expect(result.cues.map(\.text) == ["夜"] && result.summary.warnings.isEmpty)
    }

    // MARK: Long cues

    @Test("A cue with too much text is refused and never cut", arguments: ["srt", "vtt"]) func longCue(_ format: String) throws {
        let limits = SubtitleImportLimits(maxCueTextBytes: 12)
        // 12 bytes in two lines fit, with tags that do not count.
        let fits = try parse(Data(Self.text(format, "<i>夜を\n12345</i>").utf8), format, limits: limits)
        #expect(fits.cues.map(\.text) == ["夜を\n12345"])
        let error = #expect(throws: SubtitleImportError.self) { try parse(Data(Self.text(format, "夜を\n123456").utf8), format, limits: limits) }
        let line = format == "srt" ? 3 : 4
        #expect(error == .lineTooLong(lineNumber: line, bytes: 13, limit: 12))
        // Every line of it is short enough, only all of them together are not.
        let many = Array(repeating: String(repeating: "a", count: 1_000), count: 66).joined(separator: "\n")
        #expect(throws: SubtitleImportError.self) { try parse(Data(Self.text(format, many).utf8), format) }
    }

    // MARK: Archives

    @Test("A draft of Stage 1 stays one in an archive, and archives from before have none") func visionDraft() throws {
        func cue(_ draft: Bool) -> ArchivedSubtitleCue { ArchivedSubtitleCue(jobUID: UUID(), index: 1, startMs: 0, endMs: 1_000, editedText: "La", visionDraft: draft) }
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let draft = cue(true), data = try encoder.encode(draft)
        #expect(try decoder.decode(ArchivedSubtitleCue.self, from: data) == draft && draft.visionDraft == true)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["visionDraft"] as? Bool == true)
        object["visionDraft"] = nil
        let old = try decoder.decode(ArchivedSubtitleCue.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.visionDraft == nil && old.editedText == "La")
        // Without a draft the file looks as it did before.
        #expect(!String(decoding: try encoder.encode(cue(false)), as: UTF8.self).contains("visionDraft"))
    }
}

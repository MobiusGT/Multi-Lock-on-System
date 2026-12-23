import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("18d Opening, ending and karaoke tags")
struct SongTagTests {
    private static let labels: [(SongTag, String?)] = [
        (SongTag(section: .op, isKaraoke: true), "Opening Karaoke"), (SongTag(section: .op), "Opening Translation"),
        (SongTag(section: .ed, isKaraoke: true), "Ending Karaoke"), (SongTag(section: .ed), "Ending Translation"),
        (SongTag(isKaraoke: true), "Karaoke"), (SongTag(), nil),
    ]
    private static let options = SubtitleExportOptions(videoWidth: 1920, videoHeight: 1080, title: "Episode 01")

    private static func cue(_ index: Int, _ text: String, song: SongTag = SongTag(), isSign: Bool = false, speaker: String = "") -> ExportableSubtitleCue {
        ExportableSubtitleCue(
            index: index, startMs: index * 1_000, endMs: index * 1_000 + 900, text: text, speakerLabel: speaker, isSign: isSign, song: song
        )
    }

    private static func lines(_ ass: String) -> [String] { ass.components(separatedBy: "\n") }

    @Test("Every combination has its own name")
    func names() {
        for (tag, label) in Self.labels { #expect(tag.label == label && tag.isEmpty == (label == nil)) }
        #expect(Set(Self.labels.compactMap(\.1)).count == 5)
        #expect(SongSection.allCases.map(\.shortTitle) == ["", "OP", "ED"])
    }

    @Test("OP and ED replace each other, the active one turns off, and Karaoke goes with all of them")
    func toggles() {
        var tag = SongTag(isKaraoke: true)
        tag.toggle(.op)
        #expect(tag == SongTag(section: .op, isKaraoke: true))
        tag.toggle(.ed)
        #expect(tag == SongTag(section: .ed, isKaraoke: true))
        tag.toggle(.ed)
        #expect(tag == SongTag(isKaraoke: true) && tag.label == "Karaoke")
        tag.isKaraoke.toggle()
        #expect(tag.isEmpty)
    }

    @Test("A missing tag and one of a later version read as none")
    func readsStoredValues() {
        #expect(SongTag(sectionRaw: nil, isKaraoke: nil).isEmpty && SongTag(sectionRaw: "", isKaraoke: false).isEmpty)
        #expect(SongTag(sectionRaw: "insert", isKaraoke: true) == SongTag(isKaraoke: true))
        for (tag, _) in Self.labels { #expect(SongTag(sectionRaw: tag.section.rawValue, isKaraoke: tag.isKaraoke) == tag) }
    }

    @Test("Tagged lines get a style with their name that looks like Default, and every other line stays as it was")
    func exports() throws {
        let texts = ["Hello.", "Over the hills", "Beyond the hills", "Under the star", "Beneath the star", "La la la"]
        let songs = [SongTag()] + Self.labels.prefix(5).map(\.0)
        let plain = ASSExporter.render(zip(texts, 1...).map { Self.cue($1, $0) }, options: Self.options)
        let tagged = ASSExporter.render(zip(zip(texts, songs), 1...).map { Self.cue($1, $0.0, song: $0.1) }, options: Self.options)
        let names = Self.labels.compactMap(\.1)
        #expect(names.allSatisfy { !plain.contains($0) })
        let base = try #require(Self.lines(plain).first { $0.hasPrefix("Style: Default,") })
        let styles = Self.lines(tagged).filter { !Self.lines(plain).contains($0) && $0.hasPrefix("Style:") }
        #expect(Set(styles) == Set(names.map { base.replacing("Style: Default,", with: "Style: \($0),") }) && styles.count == 5)
        for (name, text) in zip(names, texts.dropFirst()) {
            #expect(Self.lines(tagged).contains { $0.hasPrefix("Dialogue:") && $0.contains(",\(name),") && $0.hasSuffix(text) })
        }
        #expect(SubtitleQCLinter.styleNames(inASS: tagged).isSuperset(of: names))
        // Take the tags away again, and the file is the old one byte for byte.
        let untagged = Self.lines(tagged).filter { !styles.contains($0) }.map { line in names.reduce(line) { $0.replacing(",\($1),", with: ",Default,") } }
        #expect(untagged == Self.lines(plain))
        #expect(SRTExporter.render([Self.cue(1, "La", song: songs[1])]) == SRTExporter.render([Self.cue(1, "La")]))
    }

    @Test("A sign stays a sign, and a song line takes no style of a character")
    func mixesWithOtherStyles() {
        var options = Self.options
        options.speakerStyleOverrides = ["Haru": CharacterDialogueStyleOverride(primaryColorHex: "#FFE066")]
        let op = SongTag(section: .op)
        let ass = ASSExporter.render([Self.cue(1, "STAGE", song: op, isSign: true), Self.cue(2, "La", song: op, speaker: "Haru")], options: options)
        let events = Self.lines(ass).filter { $0.hasPrefix("Dialogue:") }
        #expect(events[0].contains(",sign,") && events[1].contains(",Opening Translation,Haru,"))
        #expect(!SubtitleQCLinter.styleNames(inASS: ass).contains("Haru"))
        let input = SubtitleQCCueInput(exportable: Self.cue(2, "La", song: op))
        #expect(input.effectiveStyleName == "Opening Translation")
    }

    @Test("Song lines go to the Signs & Songs track", arguments: labels.prefix(5).map(\.0))
    func tracks(_ song: SongTag) {
        let dialogue = TrackBuilderCueInput(cue: Self.cue(1, "Hello.")), line = TrackBuilderCueInput(cue: Self.cue(2, "La la", song: song))
        #expect(SubtitleTrackBuilderEngine.isSongOrKaraoke(line) && !SubtitleTrackBuilderEngine.isSongOrKaraoke(dialogue))
        #expect(SubtitleTrackBuilderEngine.defaultIncludes(line, in: .englishSignsAndSongs) && !SubtitleTrackBuilderEngine.defaultIncludes(dialogue, in: .englishSignsAndSongs))
        #expect(!SubtitleTrackBuilderEngine.isSignOrTypeset(line))
    }

    @Test("Checkpoints, archives, bundles and export records keep the tag, and look as before without one")
    func persistence() throws {
        let song = SongTag(section: .ed, isKaraoke: true), plain = CheckpointCueSnapshot(index: 1, startMs: 0, endMs: 1_000, text: "La")
        var tagged = plain
        tagged.song = song
        #expect(try JSONDecoder().decode(CheckpointCueSnapshot.self, from: JSONEncoder().encode(tagged)) == tagged)
        #expect(tagged.attributeChanges(from: plain) == [.song] && plain.restoringText(from: tagged).song == song)
        let old = try JSONDecoder().decode(
            CheckpointCueSnapshot.self, from: Data(#"{"id":"\#(plain.id)","index":1,"startMs":0,"endMs":1000,"text":"La"}"#.utf8)
        )
        #expect(old == plain)
        let revision = EpisodeExportRecord.computeSubtitleRevision
        #expect(revision([tagged]) != revision([plain]) && revision([old]) == revision([plain]))

        let encoder = JSONEncoder()
        func text(_ value: some Encodable) throws -> String { String(decoding: try encoder.encode(value), as: UTF8.self) }
        var archived = ArchivedSubtitleCue(jobUID: UUID(), index: 1, startMs: 0, endMs: 1_000, editedText: "La")
        #expect(try !text(archived).contains("song") && !text(plain).contains("song"))
        #expect(try !text(ZGMFXCue(index: 1, startMs: 0, endMs: 1_000, text: "La")).contains("song"))
        archived.song = song
        #expect(try JSONDecoder().decode(ArchivedSubtitleCue.self, from: encoder.encode(archived)) == archived)
        let bundled = ZGMFXCue(index: 1, startMs: 0, endMs: 1_000, text: "La", song: song)
        #expect(try JSONDecoder().decode(ZGMFXCue.self, from: encoder.encode(bundled)).song == song)
    }
}

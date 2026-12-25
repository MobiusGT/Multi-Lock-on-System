import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// 19k: syllables from a key that is held.
@Suite("Tap timing") struct KaraokeTapRecorderTests {
    /// `so ra ni sa` in two seconds, from 10 s on.
    private static func line(lead: Int = 20, durations: [Int] = [40, 40, 40, 40]) -> KaraokeLineTake {
        KaraokeLineTake(startMs: 10_000, endMs: 12_000, karaoke: CueKaraoke(leadCs: lead, syllables: zip(["so", "ra ", "ni ", "sa"], durations).map { .init(text: $0, durationCs: $1) }))
    }

    private static func tap(_ recorder: inout KaraokeTapRecorder, _ taps: [(Int, Int)]) {
        for (down, up) in taps {
            recorder.press(atMs: down)
            recorder.release(atMs: up)
        }
    }

    @Test("Holding the key says when a syllable starts and ends, in hundredths of a second, and what is between two of them is a pause") func hold() throws {
        var recorder = try #require(KaraokeTapRecorder(Self.line()))
        #expect(recorder.count == 4 && recorder.next == 0 && recorder.current == nil && recorder.take() == nil && !recorder.isComplete)
        let isStarted = recorder.press(atMs: 10_204)
        #expect(isStarted)
        #expect(recorder.isHolding && recorder.current == 0 && recorder.next == 1)
        recorder.release(atMs: 10_496)
        #expect(!recorder.isHolding && recorder.current == nil && recorder.taps == [.init(downMs: 10_204, upMs: 10_496)])
        Self.tap(&recorder, [(10_500, 10_700), (10_900, 11_200), (11_210, 11_620)])
        let isFifth = recorder.press(atMs: 11_900)
        #expect(recorder.isComplete && !isFifth && recorder.taps.count == 4)
        let take = try #require(recorder.take())
        // 40 ms come from the finger. 200 ms are a pause of the song.
        #expect(take.karaoke.syllables.map(\.text) == ["so", "ra ", "", "ni ", "sa"] && take.karaoke.syllables[2].isPause)
        #expect(take.karaoke.leadCs == 20 && take.karaoke.syllables.map(\.durationCs) == [30, 20, 20, 31, 41])
        #expect(take.startMs == 10_000 && take.endMs == 12_000 && take.karaoke.boundaries.allSatisfy { $0 <= take.totalCs })
        // The line itself changes only when somebody keeps the take.
        #expect(recorder.line == Self.line())
    }

    @Test("A short tap lasts until the next one, and the last one until the end of the line") func short() throws {
        var recorder = try #require(KaraokeTapRecorder(Self.line()))
        Self.tap(&recorder, [(10_100, 10_150), (10_600, 10_640), (11_000, 11_100), (11_500, 11_510)])
        let karaoke = try #require(recorder.take()).karaoke
        #expect(karaoke.leadCs == 10 && karaoke.syllables.map(\.durationCs) == [50, 40, 50, 50] && !karaoke.syllables.contains(where: \.isPause))
    }

    @Test("The next press ends the syllable before, a repeated or late event does nothing, and Delete takes one back") func state() throws {
        var recorder = try #require(KaraokeTapRecorder(Self.line()))
        recorder.release(atMs: 10_000)
        #expect(recorder.taps.isEmpty)
        recorder.press(atMs: 10_200)
        recorder.press(atMs: 10_200)
        recorder.press(atMs: 9_000)
        #expect(recorder.taps.count == 1)
        // A second key can go down before the first one is up.
        recorder.press(atMs: 10_600)
        #expect(recorder.taps.count == 2 && recorder.taps[0].upMs == 10_600 && recorder.isHolding)
        recorder.undoLast()
        #expect(recorder.taps.count == 1 && recorder.next == 1 && !recorder.isHolding)
        recorder.press(atMs: 10_700)
        #expect(recorder.taps[1].downMs == 10_700)
        recorder.release(atMs: 10_650)
        #expect(recorder.taps[1].upMs == 10_700, "A syllable never ends before it starts")
        for _ in 0..<5 { recorder.undoLast() }
        #expect(recorder.taps.isEmpty && recorder.take() == nil && recorder.next == 0)
    }

    @Test("Syllables that nobody reached stay in place, or share what is left when the song is slower") func partial() throws {
        var early = try #require(KaraokeTapRecorder(Self.line()))
        Self.tap(&early, [(10_100, 10_300), (10_350, 10_550)])
        // `ni` and `sa` still start at 11.0 and 11.4 s.
        let kept = try #require(early.take()).karaoke
        #expect(kept.syllables.filter { !$0.isPause }.map(\.text) == ["so", "ra ", "ni ", "sa"])
        #expect(kept.boundaries.contains(100) && kept.boundaries.contains(140))
        var late = try #require(KaraokeTapRecorder(Self.line()))
        Self.tap(&late, [(10_100, 10_300), (11_300, 11_600)])
        let shared = try #require(late.take()).karaoke
        #expect(shared.syllables.suffix(2).map(\.durationCs) == [20, 20] && shared.boundaries.last == 200)
    }

    @Test("A line of the Karaoke page starts and ends with its taps, without pauses and never over its neighbors") func tight() throws {
        let line = Self.line(lead: 0, durations: [50, 50, 50, 50])
        var recorder = try #require(KaraokeTapRecorder(line, isTight: true, room: 9_500...12_300))
        Self.tap(&recorder, [(9_100, 9_700), (10_000, 10_200), (10_600, 11_000), (11_200, 12_900)])
        let take = try #require(recorder.take())
        #expect(take.startMs == 9_500 && take.endMs == 12_300 && take.karaoke.leadCs == 0 && take.karaoke.syllables.count == 4)
        #expect(take.karaoke.syllables.map(\.durationCs) == [50, 60, 60, 110] && take.karaoke.durationCs == take.totalCs)
    }

    @Test("Any taps give a line with whole syllables that fit into it", arguments: 0..<40) func anything(_ seed: Int) throws {
        var random = SeededNumbers(seed: UInt64(seed))
        let isTight = seed.isMultiple(of: 2), line = isTight ? Self.line(lead: 0, durations: [50, 50, 50, 50]) : Self.line(lead: Int.random(in: 0...40, using: &random))
        var recorder = try #require(KaraokeTapRecorder(line, isTight: isTight, room: 9_600...12_500)), time = Int.random(in: 9_000...11_000, using: &random)
        for _ in 0..<Int.random(in: 1...6, using: &random) {
            recorder.press(atMs: time)
            time += Int.random(in: 0...900, using: &random)
            recorder.release(atMs: time)
            time += Int.random(in: 0...300, using: &random)
        }
        let grid = seed.isMultiple(of: 3) ? KaraokeBeatGrid(bpm: 128, offsetMs: 37, subdivision: 4) : nil
        guard let take = recorder.take(snappingTo: grid) else { return #expect(recorder.taps.isEmpty) }
        #expect(take.startMs >= 9_600 && take.endMs <= 12_500 && take.startMs.isMultiple(of: 10) && take.endMs > take.startMs)
        #expect(take.karaoke.syllables.filter { !$0.isPause }.map(\.text) == line.karaoke.syllables.map(\.text))
        #expect(take.karaoke.syllables.allSatisfy { $0.durationCs > 0 } && take.karaoke.durationCs <= take.totalCs)
        if isTight { #expect(take.karaoke.leadCs == 0 && take.karaoke.durationCs == take.totalCs) }
    }

    @Test("A tap goes to a line of the beat close to it, and stays where it is without one") func snap() throws {
        var recorder = try #require(KaraokeTapRecorder(Self.line()))
        // Beats at 10.0, 10.5, 11.0, 11.5 s.
        Self.tap(&recorder, [(10_030, 10_060), (10_470, 10_500), (10_800, 10_820), (11_520, 11_530)])
        let grid = KaraokeBeatGrid(bpm: 120, offsetMs: 0)
        #expect(try #require(recorder.take(snappingTo: grid)).karaoke.boundaries.prefix(4) == [0, 50, 80, 150])
        #expect(try #require(recorder.take()).karaoke.boundaries.prefix(4) == [3, 47, 80, 152])
    }

    @Test("Locked times cannot be recorded, and a locked text can") func locks() {
        #expect(KaraokeTapRecorder(Self.line(), locks: .timing) == nil && KaraokeTapRecorder(Self.line(), locks: .all) == nil)
        #expect(KaraokeTapRecorder(Self.line(), locks: .text) != nil && KaraokeTapRecorder(Self.line(), locks: []) != nil)
        let none = KaraokeLineTake(startMs: 0, endMs: 1_000, karaoke: CueKaraoke(syllables: [.init(text: "", durationCs: 100), .init(text: " ", durationCs: 0)]))
        #expect(KaraokeTapRecorder(none) == nil, "Nothing in it is sung")
    }

    @Test("Pauses that the line had go, and tags, furigana and its look stay") func keeps() throws {
        var karaoke = Self.line().karaoke
        karaoke.syllables.insert(.init(text: "", durationCs: 10), at: 1)
        karaoke.syllables[0].furigana = "そ"
        (karaoke.leadTags, karaoke.style, karaoke.tagStyle) = (#"{\an8}"#, KaraokeStyle.presets[1], .ko)
        var recorder = try #require(KaraokeTapRecorder(KaraokeLineTake(startMs: 10_000, endMs: 12_000, karaoke: karaoke)))
        #expect(recorder.count == 4)
        Self.tap(&recorder, [(10_100, 10_110), (10_500, 10_510), (11_000, 11_010), (11_500, 11_510)])
        let take = try #require(recorder.take()).karaoke
        #expect(take.syllables.count == 4 && take.syllables[0].furigana == karaoke.syllables[0].furigana && take.leadTags == karaoke.leadTags)
        #expect(take.style == karaoke.style && take.tagStyle == .ko && take.text == karaoke.text)
    }

    @Test("A divider moves by 10 or 50 ms, and at the ends of a line of the page the line moves with it") func nudge() throws {
        let line = Self.line(), room = 9_800...12_100
        #expect(line.nudging(boundary: 1, byCs: 1, isTight: false, room: room)?.karaoke.boundaries == [20, 61, 100, 140, 180])
        #expect(line.nudging(boundary: 2, byCs: -5, isTight: false, room: room)?.karaoke.boundaries == [20, 60, 95, 140, 180])
        #expect(line.nudging(boundary: 9, byCs: 1, isTight: false, room: room) == nil)
        let tight = Self.line(lead: 0, durations: [50, 50, 50, 50])
        let first = try #require(tight.nudging(boundary: 0, byCs: -5, isTight: true, room: room)), last = try #require(tight.nudging(boundary: 4, byCs: 5, isTight: true, room: room))
        #expect(first.startMs == 9_950 && first.karaoke.syllables.map(\.durationCs) == [55, 50, 50, 50] && first.karaoke.durationCs == first.totalCs)
        #expect(last.endMs == 12_050 && last.karaoke.syllables.map(\.durationCs) == [50, 50, 50, 55])
        // It stops at its neighbors, and a syllable never goes.
        #expect(tight.nudging(boundary: 4, byCs: 90, isTight: true, room: room)?.endMs == 12_100)
        #expect(tight.nudging(boundary: 0, byCs: 90, isTight: true, room: room)?.karaoke.syllables[0].durationCs == 1)
        #expect(tight.nudging(boundary: 0, byCs: -1, isTight: true, room: 10_000...12_000) == nil)
    }
}

@Suite("Keys for timing") struct KaraokeTimingKeyTests {
    private static func key(_ code: UInt16, _ key: String = "", shift: Bool = false, _ isRecording: Bool = false) -> KaraokeTimingKey? {
        KaraokeTimingKey(code: code, key: key, shift: shift, isRecording: isRecording)
    }

    @Test("The keys of Aegisub play, scroll, nudge and go on, and Space only taps while a take is recorded") func keys() {
        #expect(Self.key(1, "s") == .playSyllable && Self.key(15, "r") == .playLine && Self.key(12, "q") == .playBefore && Self.key(13, "w") == .playAfter)
        #expect(Self.key(0, "a") == .scrollLeft && Self.key(3, "f") == .scrollRight && Self.key(6, "z") == .previousSyllable && Self.key(7, "x") == .nextSyllable)
        #expect(Self.key(123) == .nudge(-1) && Self.key(124) == .nudge(1) && Self.key(123, shift: true) == .nudge(-5) && Self.key(124, shift: true) == .nudge(5))
        #expect(Self.key(5, "g") == .commitAndAdvance && Self.key(36) == .commitAndAdvance && Self.key(5, "g", shift: true) == .previousLine)
        #expect(Self.key(17, "t") == .record && Self.key(49, " ") == nil && Self.key(53) == nil && Self.key(4, "h") == nil)
        #expect(Self.key(49, " ", true) == .tap && Self.key(51, "", true) == .takeBack && Self.key(36, "", true) == .finish && Self.key(53, "", true) == .cancel)
        #expect(Self.key(1, "s", true) == nil && Self.key(123, "", true) == nil, "Nothing else plays or moves while someone taps")
        #expect(KaraokeTimingKey.nudge(1).repeats && !KaraokeTimingKey.tap.repeats && !KaraokeTimingKey.playSyllable.repeats && KaraokeTimingKey.aroundMs == 300)
    }

    @Test("Every key is in the list of shortcuts of the Karaoke page once") func catalog() {
        let entries = KeyboardShortcutsCatalog.allEntries.filter { $0.id.hasPrefix("karaoke.") && $0.scopes == [.karaoke] }
        #expect(entries.count >= 17 && Set(entries.map(\.id)).count == entries.count && Set(entries.map(\.keyComboText)).count == entries.count)
        #expect(KeyboardShortcutsCatalog.duplicateGlobalShortcuts().isEmpty)
        for word in ["Space", "S", "R", "Q", "W", "Z", "X", "A", "F", "G", "T"] { #expect(entries.contains { $0.keyCaps.contains(word) }, "\(word)") }
    }
}

import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// Sounds that were made for these tests.
private enum Tone {
    static let rate = Double(KaraokeAudioAnalysis.sampleRate)

    /// A short knock on each time.
    static func clicks(atMs times: [Double], seconds: Double, loud: (Int) -> Double = { _ in 1 }) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(seconds * rate))
        for (number, time) in times.enumerated() {
            let start = Int(time / 1_000 * rate)
            for step in 0..<800 where start + step < samples.count {
                let t = Double(step) / rate
                samples[start + step] += Float(0.7 * loud(number) * exp(-t * 90) * sin(2 * .pi * 1_000 * t))
            }
        }
        return samples
    }

    static func beats(_ bpm: Double, offsetMs: Double, seconds: Double = 24) -> [Float] {
        clicks(atMs: Array(stride(from: offsetMs, to: seconds * 1_000 - 60, by: 60_000 / bpm)), seconds: seconds)
    }

    /// A voice with a few overtones, whose pitch is a function of the time.
    static func voice(seconds: Double, _ hertz: (Double) -> Double) -> [Float] {
        var phase = 0.0
        return (0..<Int(seconds * rate)).map { step in
            let now = hertz(Double(step) / rate)
            phase += 2 * .pi * now / rate
            return now == 0 ? 0 : Float(0.3 * (sin(phase) + 0.5 * sin(2 * phase) + 0.25 * sin(3 * phase)))
        }
    }

    static func cents(_ a: Double, _ b: Double) -> Double { abs(1_200 * log2(a / b)) }
}

@Suite("Beats of a song") struct KaraokeBeatGridTests {
    @Test("The tempo of a click track and its first beat are found", arguments: [(90, 120), (100, 0), (120, 310), (128, 77), (140, 200), (174, 45)] as [(Double, Double)])
    func detect(_ bpm: Double, _ offset: Double) throws {
        let grid = try #require(try KaraokeAudioAnalysis.beatGrid(Tone.beats(bpm, offsetMs: offset), startMs: 0))
        #expect(abs(grid.bpm - bpm) < 0.2, "\(grid.bpm)")
        // The beats stay with the clicks until the end.
        for time in [offset, offset + 20 * 60_000 / bpm] { #expect(abs(grid.snapped(time, withinMs: 1_000) - time) < 15, "\(grid)") }
    }

    @Test("A stretch in the middle of the video has its beats in times of the video, and noise and silence have none") func others() throws {
        let grid = try #require(try KaraokeAudioAnalysis.beatGrid(Tone.beats(120, offsetMs: 100), startMs: 90_000))
        #expect(abs(grid.bpm - 120) < 0.2 && abs(grid.snapped(90_100, withinMs: 1_000) - 90_100) < 15)
        var random = SeededNumbers(seed: 5)
        #expect(try KaraokeAudioAnalysis.beatGrid((0..<320_000).map { _ in Float.random(in: -0.4...0.4, using: &random) }, startMs: 0) == nil)
        #expect(try KaraokeAudioAnalysis.beatGrid([Float](repeating: 0, count: 320_000), startMs: 0) == nil && KaraokeAudioAnalysis.beatGrid([], startMs: 0) == nil)
    }

    @Test("Taps make a grid from the third one on, one that is late changes little, and a missed beat counts") func taps() throws {
        var tempo = KaraokeTapTempo()
        for time in [10_000.0, 10_500] { tempo.tap(atMs: time) }
        #expect(tempo.grid == nil && tempo.count == 2)
        for time in [11_010.0, 11_495, 12_500, 13_005] { tempo.tap(atMs: time) }
        let grid = try #require(tempo.grid)
        #expect(abs(grid.bpm - 120) < 1 && abs(grid.snapped(12_000, withinMs: 500) - 12_000) < 12, "\(grid)")
        // After a long pause, or on another clock, it starts anew.
        tempo.tap(atMs: 16_000)
        #expect(tempo.count == 1 && tempo.grid == nil)
        tempo.tap(atMs: 500)
        #expect(tempo.count == 1)
    }

    @Test("A grid has lines between its beats, moves, keeps a beat with another tempo, and stays in its limits") func grid() throws {
        let grid = KaraokeBeatGrid(bpm: 120, offsetMs: 1_250, subdivision: 2)
        #expect(grid.offsetMs == 250 && grid.beatMs == 500)
        #expect(grid.lines(fromMs: 0, toMs: 1_000) == [.init(ms: 0, isBeat: false), .init(ms: 250, isBeat: true), .init(ms: 500, isBeat: false), .init(ms: 750, isBeat: true), .init(ms: 1_000, isBeat: false)])
        #expect(grid.lines(fromMs: 0, toMs: 10_000_000).isEmpty, "So many lines would be one area")
        #expect(grid.moved(byMs: -300).offsetMs == 450 && grid.with(bpm: 60, keepingMs: 10_260).snapped(10_250, withinMs: 1) == 10_250)
        #expect(grid.snapped(770, withinMs: 60) == 750 && grid.snapped(870, withinMs: 60) == 870)
        #expect(KaraokeBeatGrid(bpm: 9_000).bpm == 240 && KaraokeBeatGrid(bpm: 1).bpm == 40 && KaraokeBeatGrid(bpm: .nan).bpm == 120 && KaraokeBeatGrid(bpm: 100, subdivision: 9).subdivision == 1)
        #expect(try JSONDecoder().decode(KaraokeBeatGrid.self, from: JSONEncoder().encode(grid)) == grid)
        #expect(try JSONDecoder().decode(KaraokeBeatGrid.self, from: Data(#"{"bpm":900,"offsetMs":-50}"#.utf8)) == KaraokeBeatGrid(bpm: 240, offsetMs: 200))
    }

    @Test("The beats belong to a song and to the page, move with them, and older files stay as they were") func storage() throws {
        var block = try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.complex).blocks.first)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try !String(decoding: encoder.encode(block), as: UTF8.self).contains("beatGrid"))
        block.beatGrid = KaraokeBeatGrid(bpm: 120, offsetMs: 100)
        let moved = block.shift(byMs: 150)
        #expect(!block.needsReapply && moved == 150 && block.beatGrid?.offsetMs == 250)
        #expect(try JSONDecoder().decode(ImportedKaraokeBlock.self, from: encoder.encode(block)) == block)
        block.resync(try #require(KaraokeResync(ratio: 1.25)))
        #expect(block.beatGrid?.bpm == 96)
        let old = ZGMFXKaraokeState(rawLyrics: "そら", songStartMs: 0, songEndMs: 90_000), text = try String(decoding: encoder.encode(old), as: UTF8.self)
        #expect(!text.contains("beatGrid") && !text.contains("audioReactive") && !text.contains("sound"))
        #expect(try JSONDecoder().decode(ZGMFXKaraokeState.self, from: Data(text.utf8)) == old)
        var new = old
        new.beatGrid = block.beatGrid
        #expect(try JSONDecoder().decode(ZGMFXKaraokeState.self, from: encoder.encode(new)) == new)
    }
}

@Suite("Notes of a voice") struct KaraokePitchTests {
    @Test("A steady note is found within a quarter of a semitone, from a low to a high voice", arguments: [82.41, 110, 220, 440, 659.26, 880]) func steady(_ hertz: Double) throws {
        let contour = try KaraokeAudioAnalysis.pitch(Tone.voice(seconds: 1) { _ in hertz }, startMs: 5_000)
        #expect(contour.startMs == 5_000 && contour.endMs == 6_000 && contour.runs.count == 1)
        for ms in stride(from: 5_050, to: 5_950, by: 50) { #expect(Tone.cents(try #require(contour.hertz(atMs: ms)), hertz) < 25, "\(ms)") }
        #expect(contour.hertz(atMs: 4_000) == nil && contour.hertz(atMs: 9_000) == nil)
    }

    @Test("A melisma is followed from note to note, and between two notes there is nothing") func melisma() throws {
        let notes = [220.0, 246.94, 261.63, 0, 329.63, 293.66]
        let contour = try KaraokeAudioAnalysis.pitch(Tone.voice(seconds: 1.8) { notes[min(5, Int($0 / 0.3))] }, startMs: 0)
        for (place, note) in notes.enumerated() {
            let found = contour.hertz(atMs: place * 300 + 150)
            if note == 0 { #expect(found == nil) } else { #expect(Tone.cents(try #require(found), note) < 25, "\(place)") }
        }
        #expect(contour.runs.count == 2)
        let range = try #require(contour.range)
        #expect(abs(range.lowerBound - KaraokePitchContour.note(220)) < 0.5 && abs(range.upperBound - KaraokePitchContour.note(329.63)) < 0.5)
        #expect(KaraokePitchContour.name(440) == "A4" && KaraokePitchContour.name(261.63) == "C4" && KaraokePitchContour.name(220) == "A3")
    }

    @Test("Vibrato and a glide keep their shape") func glide() throws {
        let sung: @Sendable (Double) -> Double = { 330 * pow(2, (0.4 * sin(2 * .pi * 5 * $0) + 3 * $0) / 12) }
        let contour = try KaraokeAudioAnalysis.pitch(Tone.voice(seconds: 1, sung), startMs: 0)
        for ms in stride(from: 100, to: 900, by: 40) { #expect(Tone.cents(try #require(contour.hertz(atMs: ms)), sung(Double(ms + 5) / 1_000)) < 35, "\(ms)") }
    }

    @Test("Noise and silence have no notes") func none() throws {
        var random = SeededNumbers(seed: 3)
        let noise = try KaraokeAudioAnalysis.pitch((0..<16_000).map { _ in Float.random(in: -0.3...0.3, using: &random) }, startMs: 0)
        let silence = try KaraokeAudioAnalysis.pitch([Float](repeating: 0, count: 16_000), startMs: 0), nothing = try KaraokeAudioAnalysis.pitch([], startMs: 0)
        #expect(noise.values.count { $0 > 0 } < 10 && silence.runs.isEmpty && nothing.values.isEmpty)
    }

    @Test("What was found stays, another file or time is read anew, and a canceled one stops") func cache() async throws {
        let analyzer = KaraokeAudioAnalyzer(), reads = Counter()
        let read: KaraokeAudioAnalyzer.Reader = { start, end in
            await reads.add()
            return Tone.voice(seconds: Double(end - start) / 1_000) { _ in 220 }
        }
        let first = try await analyzer.pitch(of: "a", fromMs: 0, toMs: 500, read: read)
        #expect(try await analyzer.pitch(of: "a", fromMs: 0, toMs: 500, read: read) == first)
        #expect(await reads.count == 1)
        _ = try await analyzer.pitch(of: "a", revision: 1, fromMs: 0, toMs: 500, read: read)
        _ = try await analyzer.pitch(of: "a", fromMs: 500, toMs: 1_000, read: read)
        #expect(await reads.count == 3)
        let canceled = Task { try await analyzer.pitch(of: "b", fromMs: 0, toMs: 60_000, read: read) }
        canceled.cancel()
        await #expect(throws: (any Error).self) { try await canceled.value }
    }

    private actor Counter {
        private(set) var count = 0
        func add() { count += 1 }
    }
}

@Suite("How loud a song is") struct KaraokeSoundEnvelopeTests {
    @Test("A loud note counts more than a quiet one, and a hit counts where it is") func levels() throws {
        // 200 ms notes: quiet, loud, quiet, silence. The music has a hit on the third one.
        let voice = Tone.voice(seconds: 0.8) { $0 < 0.6 ? 220 : 0 }.enumerated().map { $1 * ((3_200..<6_400).contains($0) ? 1 : 0.15) }
        let envelope = try KaraokeAudioAnalysis.envelope(voice: voice, music: Tone.clicks(atMs: [400], seconds: 0.8), startMs: 1_000)
        let levels = try (0..<4).map { try #require(envelope.level(fromMs: 1_000 + $0 * 200, toMs: 1_200 + $0 * 200)) }
        #expect(levels[1].loudness > levels[0].loudness + 0.3 && levels[1].loudness > levels[2].loudness + 0.2 && levels[3].loudness < 0.4, "\(levels)")
        #expect(levels[2].accent > 0.8 && levels[0].accent < 0.3, "\(levels)")
        #expect(envelope.startMs == 1_000 && envelope.endMs == 1_800 && envelope.level(fromMs: 5_000, toMs: 5_200) == nil)
    }

    @Test("A line takes its part along, and it moves, splits and joins with the line") func parts() throws {
        let song = KaraokeSoundEnvelope(startMs: 0, loudness: (0..<1_000).map { Double($0 / 100) / 10 }, accents: (0..<1_000).map { $0.isMultiple(of: 50) ? 1 : 0 })
        let line = try #require(song.line(fromMs: 10_000, toMs: 14_000))
        #expect(line.level(fromMs: 0, toMs: 400) == song.level(fromMs: 10_000, toMs: 10_400) && line.level(fromMs: 3_600, toMs: 4_000) == song.level(fromMs: 13_600, toMs: 14_000))
        #expect(line.startMs == -1_000 && song.line(fromMs: 90_000, toMs: 91_000) == nil)
        #expect(try JSONDecoder().decode(KaraokeSoundEnvelope.self, from: JSONEncoder().encode(line)) == line)

        var karaoke = CueKaraoke(syllables: ["a", "b", "c", "d"].map { .init(text: $0, durationCs: 100) })
        karaoke.sound = line
        #expect(CueKaraoke(rawValue: karaoke.rawValue) == karaoke)
        // The third syllable is at the same moment of the song in all of them.
        let there = song.level(fromMs: 12_000, toMs: 13_000)
        #expect(karaoke.moved(startByMs: -500).sound?.level(fromMs: 2_500, toMs: 3_500) == there)
        let (first, second, _) = try #require(karaoke.split(beforeSyllable: 2))
        #expect(second.sound?.level(fromMs: 0, toMs: 1_000) == there && first.sound?.level(fromMs: 0, toMs: 1_000) == song.level(fromMs: 10_000, toMs: 11_000))
    }
}

import Accelerate
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Milestone 21n (S-178) Audio-First Song Recognition, Fine Alignment & Section Matching (Kit)")
struct Milestone21nKitTests {
    // MARK: - Procedural CC0 Audio Synthesis Helpers

    private static let sampleRate = AcousticThemeFingerprint.sampleRate

    private struct SeededRNG {
        var state: UInt64
        mutating func nextFloat() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Int64(bitPattern: state >> 11) % 2_000_001 - 1_000_000) / 1_000_000
        }
    }

    /// Generates an original procedural multi-section theme with distinct per-section melodies, percussive onsets,
    /// and frequency sweeps so each section is uniquely identifiable and non-periodic.
    private static func synthSong(
        seconds: Double = 16.0,
        sectionNotes: [[Double]] = [
            [261.6, 329.6, 392.0, 523.3, 440.0, 349.2, 293.7, 392.0],
            [293.7, 370.0, 440.0, 587.3, 493.9, 392.0, 329.6, 440.0],
            [329.6, 415.3, 493.9, 659.3, 554.4, 440.0, 370.0, 493.9],
            [349.2, 440.0, 523.3, 698.5, 587.3, 466.2, 392.0, 523.3],
        ],
        chirpBase: Double = 320,
        chirpSpan: Double = 2_200,
        seed: UInt64 = 101
    ) -> [Float] {
        let count = Int(seconds * Double(sampleRate))
        var rng = SeededRNG(state: seed)
        let secCount = max(1, sectionNotes.count)
        let secDur = seconds / Double(secCount)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / Double(sampleRate)
            let secIdx = min(secCount - 1, Int(t / secDur))
            let notes = sectionNotes[secIdx]
            let localT = t - Double(secIdx) * secDur
            let noteDur = secDur / Double(notes.count)
            let noteIdx = min(notes.count - 1, Int(localT / noteDur))
            let noteLocal = localT - Double(noteIdx) * noteDur
            let env = exp(-noteLocal * 3.8) * (0.35 + 0.65 * min(1.0, noteLocal * 80.0))
            let f0 = notes[noteIdx]
            var v = 0.0
            v += 0.30 * env * sin(2 * .pi * f0 * t)
            v += 0.18 * env * sin(2 * .pi * (f0 * 1.5) * t + 0.4)
            v += 0.12 * env * sin(2 * .pi * (f0 * 2.0) * t + 1.1)
            // Distinct section-specific chirp & percussive transient
            let fChirp = chirpBase + Double(secIdx) * 260.0 + (chirpSpan / secDur) * localT
            v += 0.14 * sin(2 * .pi * (fChirp * localT * 0.5))
            let click = noteLocal < 0.025 ? Double(rng.nextFloat()) * 0.18 * (1.0 - noteLocal / 0.025) : 0.0
            let sample = Float(v + click)
            out[i] = Float(Int16(max(-1, min(1, sample)) * 32_767)) / 32_767
        }
        return out
    }

    /// Generates unrelated background episode audio (different harmonic progression & rhythm).
    private static func synthBackground(seconds: Double = 45.0, seed: UInt64 = 777) -> [Float] {
        let count = Int(seconds * Double(sampleRate))
        var rng = SeededRNG(state: seed)
        let freqs: [Double] = [165, 515, 225, 745, 310, 610, 195, 840]
        return (0..<count).map { i in
            let t = Double(i) / Double(sampleRate)
            let f = freqs[Int(t / 0.31) % freqs.count]
            let v = 0.22 * sin(2 * .pi * f * t) + 0.11 * sin(2 * .pi * f * 1.73 * t)
            return Float(v) + 0.02 * rng.nextFloat()
        }
    }

    /// Generates modulated speech-like dialogue (vocal formants + consonant bursts with natural phrase pauses).
    private static func synthSpeech(count: Int, seed: UInt64 = 999) -> [Float] {
        var rng = SeededRNG(state: seed)
        return (0..<count).map { i in
            let t = Double(i) / Double(sampleRate)
            // Natural spoken phrase gate (~60% active speech, ~40% pauses between words/clauses)
            let phraseGate = sin(2 * .pi * 0.45 * t) > -0.25 ? 1.0 : 0.0
            let syllabic = 0.5 + 0.5 * sin(2 * .pi * 4.3 * t)
            let f0 = 140.0 + 35.0 * sin(2 * .pi * 1.9 * t)
            let formant1 = sin(2 * .pi * (f0 * 3.0) * t)
            let formant2 = sin(2 * .pi * (f0 * 6.0) * t)
            let fricative = Double(rng.nextFloat()) * 0.08
            return Float(phraseGate * syllabic * (0.28 * formant1 + 0.18 * formant2 + fricative))
        }
    }

    /// Phase-scrambles 128 ms STFT frames while keeping identical magnitude spectrum so coarse band-energy
    /// deltas remain high while sample-level waveform cross-correlation collapses.
    private static func phaseScramble(_ samples: [Float], seed: UInt64 = 4242) -> [Float] {
        let n = 1024
        let hop = 512
        guard let fwd = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .FORWARD),
              let inv = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .INVERSE)
        else { return samples }
        defer {
            vDSP_DFT_DestroySetup(fwd)
            vDSP_DFT_DestroySetup(inv)
        }
        let win = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        var rng = SeededRNG(state: seed)
        var out = [Float](repeating: 0, count: samples.count)
        var norm = [Float](repeating: 0, count: samples.count)
        var inR = [Float](repeating: 0, count: n)
        let zeros = [Float](repeating: 0, count: n)
        var freqR = [Float](repeating: 0, count: n)
        var freqI = [Float](repeating: 0, count: n)
        var timeR = [Float](repeating: 0, count: n)
        var timeI = [Float](repeating: 0, count: n)

        var pos = 0
        while pos + n <= samples.count {
            vDSP.multiply(samples[pos..<(pos + n)], win, result: &inR)
            vDSP_DFT_Execute(fwd, inR, zeros, &freqR, &freqI)
            // Randomize phase symmetrically for real inverse DFT.
            for k in 1..<(n / 2) {
                let mag = hypot(freqR[k], freqI[k])
                let angle = Double(rng.nextFloat()) * .pi
                let r = mag * Float(cos(angle))
                let im = mag * Float(sin(angle))
                freqR[k] = r
                freqI[k] = im
                freqR[n - k] = r
                freqI[n - k] = -im
            }
            vDSP_DFT_Execute(inv, freqR, freqI, &timeR, &timeI)
            let scale = 1.0 / Float(n)
            for j in 0..<n {
                out[pos + j] += timeR[j] * scale * win[j]
                norm[pos + j] += win[j] * win[j]
            }
            pos += hop
        }
        for i in 0..<samples.count where norm[i] > 1e-4 {
            out[i] /= norm[i]
        }
        return out
    }

    private static func mix(_ song: [Float], into background: [Float], atMs startMs: Int, songGain: Float = 1.0, bgGain: Float = 0.05) -> [Float] {
        var result = background
        let startIdx = Int((Double(startMs) * Double(sampleRate) / 1_000.0).rounded())
        for i in 0..<song.count {
            let dst = startIdx + i
            guard dst >= 0 && dst < result.count else { continue }
            result[dst] = songGain * song[i] + bgGain * result[dst]
        }
        return result
    }

    private static let verses: [(romaji: String, japanese: String, english: String, start: Int, end: Int, leadCs: Int)] = [
        ("Kaze no naka de kikoeru", "風の中で聞こえる", "I can hear it in the wind", 400, 3_600, 18),
        ("Tooi umi no koe ga", "遠い海の声が", "The voice of a distant sea", 4_400, 7_600, 12),
        ("Mada minu asa e to", "まだ見ぬ朝へと", "Toward a morning still unseen", 8_400, 11_600, 15),
        ("Itsuka todoku hazu sa", "いつか届くはずさ", "Someday we are sure to reach it", 12_400, 15_600, 10),
    ]

    private static func make21gAnimation() -> KaraokeAnimation {
        KaraokeAnimation(
            entrances: [.fade: KaraokeEffectAmount()],
            exits: [.fade: KaraokeEffectAmount()],
            fillEffect: .verticalGradient,
            popOff: PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate),
            hasGuide: true
        )
    }

    private static func makeTemplate(slot: ThemeSlot = ThemeSlot(.op, 1)) -> SeasonThemeTemplate {
        let lines: [SeasonThemeLine] = verses.flatMap { v in
            [
                SeasonThemeLine(relativeStart: v.start, relativeEnd: v.end, text: v.romaji, song: SongTag(section: slot.section, isKaraoke: true), zone: .top),
                SeasonThemeLine(relativeStart: v.start, relativeEnd: v.end, text: v.english, song: SongTag(section: slot.section, isKaraoke: false), zone: .bottom),
            ]
        }
        return SeasonThemeTemplate(
            slot: slot,
            episodeID: UUID(),
            episodeTitle: "Episode 1",
            episodeNumber: 1,
            lines: lines,
            isExplicitlySaved: true
        )
    }

    private static func makeKaraokeBundle(slot: ThemeSlot = ThemeSlot(.op, 1)) throws -> ShowSongKaraokeBundle {
        let origin = 12_000
        let lines: [KaraokeLine] = verses.enumerated().map { idx, v in
            let start = origin + v.start
            let end = origin + v.end
            let words = v.romaji.split(separator: " ").map(String.init)
            let totalCs = max(words.count * 10, (end - start) / 10 - v.leadCs - 10)
            let perWord = totalCs / max(1, words.count)
            let syllables = words.enumerated().map { k, word in
                KaraokeSyllable(
                    text: word,
                    romaji: word,
                    moraCount: 1,
                    durationCs: k == words.count - 1 ? totalCs - perWord * (words.count - 1) : perWord,
                    spaceBefore: k > 0
                )
            }
            return KaraokeLine(
                index: idx,
                sourceIndex: idx,
                stanza: 0,
                startMs: start,
                endMs: end,
                text: v.japanese,
                japanese: v.japanese,
                romaji: v.romaji,
                translation: v.english,
                syllables: syllables,
                timingSource: .aligned,
                anchorScore: 0.96,
                leadCs: v.leadCs > 0 ? v.leadCs : nil
            )
        }
        let doc = KaraokeDocument(songStartMs: origin, songEndMs: origin + 15_600, lines: lines)
        var config = KaraokeRenderConfig()
        config.tagStyle = .kf
        config.animation = make21gAnimation()
        let blockLines = verses.map { v in
            ImportedKaraokeLine(event: KaraokeScriptEvent(
                isComment: true, layer: 0, startMs: origin + v.start, endMs: origin + v.end,
                style: "OP Romaji", effect: "karaoke", text: "{\\k80}\(v.romaji)"
            ))
        }
        let blockFX = verses.map { v in
            KaraokeScriptEvent(
                isComment: false, layer: 1, startMs: origin + v.start, endMs: origin + v.end,
                style: "OP Romaji", effect: "fx", text: "{\\fad(100,100)}\(v.romaji)"
            )
        }
        let block = ImportedKaraokeBlock(
            name: "OP 1",
            section: slot.section,
            scriptInfo: ["PlayResX: 1920", "PlayResY: 1080"],
            styles: ["Style: OP Romaji,Arial,52,&H005EC8FF,&H00FFFFFF,&H00141414,&H80000000,0,0,0,0,100,100,0,0,1,2,1,8,30,30,30,1"],
            templates: [],
            lines: blockLines,
            effects: blockFX
        )
        return try #require(ShowSongKaraokeBundle.fromKaraokePage(
            slot: slot,
            document: doc,
            renderConfig: config,
            songBlock: block,
            sourceEpisodeID: UUID(),
            sourceEpisodeTitle: "Episode 1"
        ))
    }

    // MARK: - 1. Shifted Song Starts Aligned Within <= 10 ms

    @Test("Fine sub-frame alignment aligns shifted song starts within <= 10 ms across non-hop-aligned offsets")
    func shiftedSongStartsAlignedWithin10ms() async throws {
        let slot = ThemeSlot(.op, 1)
        let song = Self.synthSong(seconds: 16.0)
        let sig = try await ShowSongAudioMatcher.makeSignature(slot: slot, label: "OP1", samples: song)
        #expect(sig.hasFineAlignment)
        #expect((sig.fineReference?.anchors.count ?? 0) == 4)

        // Verify non-multiple-of-64ms arbitrary shifts including sub-millisecond sample positions.
        for targetStartMs in [4_829, 11_373, 18_917] {
            let episode = Self.mix(song, into: Self.synthBackground(seconds: 40.0), atMs: targetStartMs)
            let index = try await AcousticEpisodeIndex.make(samples: episode)
            let match = try #require(try await ShowSongAudioMatcher.match(songSignature: sig, in: index))
            #expect(match.precision == .exact, "Expected Exact fine alignment at \(targetStartMs) ms")
            #expect(match.isHighConfidenceExact)
            #expect(abs(match.audioStartMs - targetStartMs) <= 10, "Error \(abs(match.audioStartMs - targetStartMs)) ms exceeded 10 ms target at \(targetStartMs)")
            #expect(!match.isPartialMatch)
            #expect(match.omittedSections.isEmpty)
        }
    }

    // MARK: - 2. Volume / Gain Differences

    @Test("Volume and gain differences stay Exact within <= 10 ms")
    func volumeAndGainDifferences() async throws {
        let slot = ThemeSlot(.op, 1)
        let song = Self.synthSong(seconds: 16.0)
        let sig = try await ShowSongAudioMatcher.makeSignature(slot: slot, label: "OP1", samples: song)

        let targetMs = 9_437
        for gain in [Float(0.18), Float(2.4)] {
            let scaled = song.map { max(-1, min(1, $0 * gain)) }
            let episode = Self.mix(scaled, into: Self.synthBackground(seconds: 34.0), atMs: targetMs, songGain: 1.0, bgGain: 0.02)
            let index = try await AcousticEpisodeIndex.make(samples: episode)
            let match = try #require(try await ShowSongAudioMatcher.match(songSignature: sig, in: index))
            #expect(match.precision == .exact)
            #expect(abs(match.audioStartMs - targetMs) <= 10)
        }
    }

    // MARK: - 3. Speech Mixed Over the Song

    @Test("Speech mixed over the song still aligns Exact within <= 10 ms")
    func speechMixedOverSong() async throws {
        let slot = ThemeSlot(.op, 1)
        let song = Self.synthSong(seconds: 16.0)
        let sig = try await ShowSongAudioMatcher.makeSignature(slot: slot, label: "OP1", samples: song)

        let targetMs = 12_619
        let speech = Self.synthSpeech(count: song.count)
        var mixedSong = [Float](repeating: 0, count: song.count)
        for i in 0..<song.count {
            // Loud dialogue burst over the first section (0..4 s) + audible speech overlay throughout the rest!
            let speechGain: Float = i < 4 * Self.sampleRate ? 1.0 : 0.55
            mixedSong[i] = max(-1, min(1, 0.80 * song[i] + speechGain * speech[i]))
        }

        let episode = Self.mix(mixedSong, into: Self.synthBackground(seconds: 36.0), atMs: targetMs, songGain: 1.0, bgGain: 0.03)
        let index = try await AcousticEpisodeIndex.make(samples: episode)
        let match = try #require(try await ShowSongAudioMatcher.match(songSignature: sig, in: index))
        #expect(match.precision == .exact)
        #expect(abs(match.audioStartMs - targetMs) <= 10)
    }

    // MARK: - 4. Shortened / Cut Opening & Extended Opening (Section Matching)

    @Test("Shortened/cut opening matches present sections within <= 10 ms, places only matched lines, and lists omitted sections")
    func shortenedOpeningPlacesOnlyMatchedSectionsAndListsOmitted() async throws {
        let slot = ThemeSlot(.op, 1)
        let song = Self.synthSong(seconds: 16.0) // 4 sections: 0-4s, 4-8s, 8-12s, 12-16s
        let sig = try await ShowSongAudioMatcher.makeSignature(slot: slot, label: "OP1", samples: song)

        // Shortened episode plays ONLY sections 0 and 1 (first 8 seconds of the 16 s song) at 10_234 ms!
        let targetMs = 10_234
        let halfSong = Array(song.prefix(8 * Self.sampleRate))
        let episode = Self.mix(halfSong, into: Self.synthBackground(seconds: 30.0), atMs: targetMs)
        let index = try await AcousticEpisodeIndex.make(samples: episode)
        let match = try #require(try await ShowSongAudioMatcher.match(songSignature: sig, in: index))

        #expect(match.precision == .exact)
        #expect(abs(match.audioStartMs - targetMs) <= 10)
        #expect(match.isPartialMatch)
        #expect(match.matchedSections.map(\.sectionIndex) == [0, 1])
        #expect(match.omittedSections.map(\.sectionIndex) == [2, 3])

        // Fix OP/ED preview places ONLY lines from sections 0 & 1 and lists sections 2 & 3 as omitted!
        let bundle = try Self.makeKaraokeBundle(slot: slot)
        let showSong = ShowSong(
            slot: slot,
            label: "OP1",
            title: "Dawn Horizon",
            template: Self.makeTemplate(slot: slot),
            karaokeBundle: bundle,
            fullAudioSignature: sig
        )
        let preview = ShowSongFixEngine.preview(
            song: showSong,
            cues: [],
            chapters: [MediaChapter(id: 0, title: "Opening", startMs: 1_000, endMs: 17_000, kind: .opening)],
            durationMs: 30_000,
            includeKaraoke: true,
            audioMatch: match,
            isKnownWord: { _ in false }
        )

        // Audio wins over chapter!
        if case .audio(_, _, let precision, let matchedCount, let totalCount, let isExtended) = preview.matchBasis {
            #expect(precision == .exact)
            #expect(matchedCount == 2 && totalCount == 4)
            #expect(!isExtended)
        } else {
            Issue.record("Expected audio match basis, got \(preview.matchBasis)")
        }

        // Only verses 0 and 1 (4 cues: 2 romaji + 2 english) placed; verses 2 and 3 NOT placed!
        let placedTexts = Set(preview.additions.map(\.line.text))
        #expect(placedTexts.contains(Self.verses[0].romaji))
        #expect(placedTexts.contains(Self.verses[1].romaji))
        #expect(!placedTexts.contains(Self.verses[2].romaji))
        #expect(!placedTexts.contains(Self.verses[3].romaji))
        #expect(preview.omittedSections.count == 2)
        #expect(preview.omittedSections.map(\.sectionIndex) == [2, 3])
        #expect(preview.omittedSections[0].omittedLineTexts.contains(Self.verses[2].romaji))
        #expect(preview.omittedSections[1].omittedLineTexts.contains(Self.verses[3].romaji))

        // Whole-centisecond snapping & preserved leadCs on placed karaoke lines and Song Block!
        for add in preview.additions {
            #expect(add.startMs % 10 == 0 && add.endMs % 10 == 0)
        }
        #expect(preview.shiftedPageLines.count == 2)
        #expect(preview.shiftedPageLines[0].effectiveLeadCs == 18)
        #expect(preview.shiftedPageLines[1].effectiveLeadCs == 12)
        #expect(preview.shiftedPageLines.allSatisfy { $0.startMs % 10 == 0 && $0.endMs % 10 == 0 })
        #expect(preview.shiftedSongBlock?.lines.count == 2)
    }

    @Test("Extended opening with an inserted bridge aligns sections independently on both sides of the bridge")
    func extendedOpeningAlignsSectionsAroundBridge() async throws {
        let slot = ThemeSlot(.op, 1)
        let song = Self.synthSong(seconds: 16.0)
        let sig = try await ShowSongAudioMatcher.makeSignature(slot: slot, label: "OP1", samples: song)

        // Build an extended version: sections 0+1 at 6_120 ms, then a 4_000 ms instrumental bridge, then sections 2+3 at 18_120 ms!
        let firstHalf = Array(song[0..<(8 * Self.sampleRate)])
        let secondHalf = Array(song[(8 * Self.sampleRate)..<(16 * Self.sampleRate)])
        var episode = Self.synthBackground(seconds: 36.0)
        episode = Self.mix(firstHalf, into: episode, atMs: 6_120)
        episode = Self.mix(secondHalf, into: episode, atMs: 18_120)

        let index = try await AcousticEpisodeIndex.make(samples: episode)
        let match = try #require(try await ShowSongAudioMatcher.match(songSignature: sig, in: index))
        #expect(match.isExtendedVersion)
        #expect(match.precision == .exact)
        #expect(match.matchedSections.count == 4)
        #expect(match.omittedSections.isEmpty)
        #expect(abs(match.matchedSections[0].originMs - 6_120) <= 10)
        #expect(abs(match.matchedSections[2].originMs - 10_120) <= 10) // 18_120 - 8_000 = 10_120 ms!
    }

    // MARK: - 5. Similar-But-Different Song Rejected & Silence / No-Match Episode

    @Test("Similar-but-different song and silence/unrelated episodes are rejected")
    func similarDifferentSongAndSilenceRejected() async throws {
        let slot = ThemeSlot(.op, 1)
        let songA = Self.synthSong(seconds: 16.0, seed: 101)
        let sigA = try await ShowSongAudioMatcher.makeSignature(slot: slot, label: "OP1", samples: songA)

        // Song B uses the same synthesizer & key family (similar genre/timbre) but a different melody and phrase rhythm.
        let songB = Self.synthSong(
            seconds: 16.0,
            sectionNotes: [
                [523.3, 466.2, 392.0, 311.1, 277.2, 370.0],
                [622.3, 554.4, 466.2, 370.0, 311.1, 415.3],
                [466.2, 392.0, 329.6, 261.6, 233.1, 311.1],
                [587.3, 493.9, 415.3, 329.6, 277.2, 370.0],
            ],
            chirpBase: 900,
            chirpSpan: -600,
            seed: 555
        )
        let episodeWithB = Self.mix(songB, into: Self.synthBackground(seconds: 34.0), atMs: 8_000)
        let indexB = try await AcousticEpisodeIndex.make(samples: episodeWithB)
        #expect(try await ShowSongAudioMatcher.match(songSignature: sigA, in: indexB) == nil)

        // Silence episode.
        let silence = [Float](repeating: 0, count: 25 * Self.sampleRate)
        let silenceIndex = try await AcousticEpisodeIndex.make(samples: silence)
        #expect(try await ShowSongAudioMatcher.match(songSignature: sigA, in: silenceIndex) == nil)

        // Unrelated background audio with no song.
        let unrelated = Self.synthBackground(seconds: 30.0)
        let unrelatedIndex = try await AcousticEpisodeIndex.make(samples: unrelated)
        #expect(try await ShowSongAudioMatcher.match(songSignature: sigA, in: unrelatedIndex) == nil)
    }

    // MARK: - 6. Low-Confidence & Ambiguous Fine Pass Fallback to Approximate

    @Test("Low-confidence fine pass, ambiguous periodic peak, and legacy coarse-only signature fall back to Approximate")
    func lowConfidenceAndAmbiguousFineFallbackToApproximate() async throws {
        let slot = ThemeSlot(.op, 1)
        let song = Self.synthSong(seconds: 16.0)
        let sig = try await ShowSongAudioMatcher.makeSignature(slot: slot, label: "OP1", samples: song)

        // Case A: Phase-scrambled copy keeps coarse band energy deltas high while destroying sample-level correlation!
        let scrambled = Self.phaseScramble(song)
        let targetMs = 8_512
        let episode = Self.mix(scrambled, into: Self.synthBackground(seconds: 32.0), atMs: targetMs)
        let index = try await AcousticEpisodeIndex.make(samples: episode)
        let approxMatch = try #require(try await ShowSongAudioMatcher.match(songSignature: sig, in: index))
        #expect(approxMatch.precision == .approximate, "Low-confidence fine correlation must explicitly label Approximate")
        #expect(!approxMatch.isHighConfidenceExact)
        #expect(abs(approxMatch.audioStartMs - targetMs) <= 130, "Coarse offset should still be preserved")

        // Case B: Legacy coarse-only ShowSongAudioSignature without fineReference -> explicitly Approximate!
        let legacyCoarseOnly = ShowSongAudioSignature(slot: slot, signature: sig.signature, fineReference: nil)
        let cleanEpisode = Self.mix(song, into: Self.synthBackground(seconds: 32.0), atMs: targetMs)
        let cleanIndex = try await AcousticEpisodeIndex.make(samples: cleanEpisode)
        let legacyMatch = try #require(try await ShowSongAudioMatcher.match(songSignature: legacyCoarseOnly, in: cleanIndex))
        #expect(legacyMatch.precision == .approximate)
        #expect(!legacyMatch.isHighConfidenceExact)

        // Case C: Strictly periodic repeating signal produces equally high sidelobes (> ±10 ms away) -> ambiguous -> Approximate!
        let periodicSong: [Float] = (0..<(8 * Self.sampleRate)).map { i in
            let t = Double(i) / Double(Self.sampleRate)
            // Envelope repeats every 50 ms so fine NCC has identical peaks at ±50 ms, ±100 ms, ±150 ms!
            let env = 0.5 + 0.5 * sin(2 * .pi * 20.0 * t)
            let carrier = sin(2 * .pi * 300.0 * t) + 0.5 * sin(2 * .pi * 600.0 * t)
            // Slow 2 s step modulation only in coarse upper band (> 4.5 kHz, filtered out of 8 kHz fine ref)
            let highBand = (Int(t / 1.5) % 2 == 0 ? 0.35 : 0.05) * sin(2 * .pi * 5_600.0 * t)
            return Float(0.5 * env * carrier + highBand)
        }
        let periodicSig = try await ShowSongAudioMatcher.makeSignature(slot: slot, label: "OP1", samples: periodicSong)
        let periodicEpisode = Self.mix(periodicSong, into: [Float](repeating: 0, count: 20 * Self.sampleRate), atMs: 5_000, songGain: 1.0, bgGain: 0)
        let periodicIndex = try await AcousticEpisodeIndex.make(samples: periodicEpisode)
        if let periodicMatch = try await ShowSongAudioMatcher.match(songSignature: periodicSig, in: periodicIndex) {
            #expect(periodicMatch.precision == .approximate, "Periodic ambiguous fine peak must fall back to Approximate")
        }
    }

    // MARK: - 7. Audio-First Fix OP/ED Precedence & Legacy Codable Compatibility

    @Test("Fix OP/ED prioritizes audio first, then lyrics, then chapter, then manual")
    func audioFirstPrecedence() {
        let slot = ThemeSlot(.op, 1)
        let song = ShowSong(slot: slot, label: "OP1", title: "Dawn Horizon", template: Self.makeTemplate(slot: slot))
        let chapter = MediaChapter(id: 0, title: "Opening", startMs: 5_000, endMs: 95_000, kind: .opening)
        let lyricCues: [ShowSongFixCue] = Self.verses.flatMap { v in
            [
                ShowSongFixCue(startMs: 95_000 + v.start, endMs: 95_000 + v.end, text: v.romaji, zone: .top),
                ShowSongFixCue(startMs: 95_000 + v.start, endMs: 95_000 + v.end, text: v.english, zone: .bottom),
            ]
        }

        let audioHit = ShowSongAudioMatch(
            slot: slot,
            audioStartMs: 42_110,
            lyricOriginOffsetMs: 0,
            confidence: 0.94,
            fineConfidence: 0.88,
            finePeakMargin: 0.65,
            precision: .exact,
            matchedSections: [
                ShowSongMatchedSection(sectionIndex: 0, sectionStartMs: 0, sectionEndMs: 16_000, episodeStartMs: 42_110, episodeEndMs: 58_110, originMs: 42_110, coarseConfidence: 0.94, fineConfidence: 0.88, precision: .exact)
            ],
            totalSections: 1
        )

        // Audio beats lyrics (95_000) and chapter (5_000)!
        let byAudio = ShowSongFixEngine.detectMatch(for: song, cues: lyricCues, chapters: [chapter], durationMs: 200_000, audioMatch: audioHit)
        #expect(byAudio.startMs == 42_110)
        #expect(byAudio.basis.methodName == "Audio")
        #expect(byAudio.basis.precision == .exact)

        // Without audio match -> lyrics beat chapter!
        let byLyrics = ShowSongFixEngine.detectMatch(for: song, cues: lyricCues, chapters: [chapter], durationMs: 200_000, audioMatch: nil)
        #expect(byLyrics.basis.methodName == "Lyrics")
        #expect(byLyrics.basis.precision == .approximate)

        // Without audio or matching lyrics -> chapter!
        let byChapter = ShowSongFixEngine.detectMatch(for: song, cues: [], chapters: [chapter], durationMs: 200_000, audioMatch: nil)
        #expect(byChapter.basis.methodName == "Chapter")
        #expect(byChapter.basis.precision == .approximate)
        #expect(byChapter.startMs == 5_000)
    }

    @Test("Legacy ShowSeries, AnimeTheme, and ShowSongAudioSignature JSON decode cleanly and omit false/nil 21n defaults")
    func legacyCodableCompatibilityAndOmittedDefaults() throws {
        // Legacy AnimeTheme without applyAutomatically -> decodes with nil/false and omits key on encode.
        let legacyThemeJSON = #"{"title":"Dawn Horizon","episodes":[{"first":1,"last":12}],"japaneseLyrics":"","romajiLyrics":"","englishLyrics":""}"#
        let decodedTheme = try JSONDecoder().decode(AnimeTheme.self, from: Data(legacyThemeJSON.utf8))
        #expect(decodedTheme.applyAutomatically == nil)
        let reencoded = String(decoding: try JSONEncoder().encode(decodedTheme), as: UTF8.self)
        #expect(!reencoded.contains("applyAutomatically"))

        // Turning Apply Automatically ON encodes it; turning it OFF omits it again!
        var series = ShowSeries(title: "Test Show")
        let slot = ThemeSlot(.op, 1)
        #expect(!series.applyAutomatically(for: slot))
        series.setApplyAutomatically(true, for: slot)
        #expect(series.applyAutomatically(for: slot))
        let onJSON = String(decoding: try JSONEncoder().encode(series), as: UTF8.self)
        #expect(onJSON.contains("applyAutomatically"))
        let decodedOn = try JSONDecoder().decode(ShowSeries.self, from: Data(onJSON.utf8))
        #expect(decodedOn.applyAutomatically(for: slot))

        series.setApplyAutomatically(false, for: slot)
        #expect(!series.applyAutomatically(for: slot))
        let offJSON = String(decoding: try JSONEncoder().encode(series), as: UTF8.self)
        #expect(!offJSON.contains("applyAutomatically"))

        // Legacy 21m ShowSongAudioSignature without fineReference/lyricOriginOffsetMs decodes cleanly.
        let coarse = AcousticThemeSignature(
            label: "OP1", sampleRate: 16_000, frameLength: 2048, hopLength: 1024, bandCount: 24,
            frameCount: 2, durationMs: 90_000, scale: 0.25, quantizedFrames: Data(repeating: 12, count: 48)
        )
        let legacySig = ShowSongAudioSignature(slot: slot, signature: coarse)
        let sigJSON = String(decoding: try JSONEncoder().encode(legacySig), as: UTF8.self)
        #expect(!sigJSON.contains("fineReference"))
        #expect(!sigJSON.contains("lyricOriginOffsetMs"))
        let decodedSig = try JSONDecoder().decode(ShowSongAudioSignature.self, from: Data(sigJSON.utf8))
        #expect(decodedSig == legacySig)
        #expect(!decodedSig.hasFineAlignment)
    }

    @Test("Cooperative cancellation aborts audio indexing cleanly")
    func cooperativeCancellation() async {
        let samples = Self.synthBackground(seconds: 60.0)
        let task = Task {
            try await AcousticEpisodeIndex.make(samples: samples)
        }
        task.cancel()
        do {
            _ = try await task.value
        } catch is CancellationError {
            // Expected cooperative cancellation.
        } catch {
            Issue.record("Unexpected error on cancellation: \(error)")
        }
    }
}

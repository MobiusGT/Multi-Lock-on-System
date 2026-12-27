import AppKit
import Accelerate
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("Milestone 21n (S-178) Audio Recognition, Auto-Apply Matrix, Banners & Atomic Undo (App)", .serialized)
@MainActor
final class Milestone21nAppTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "mls-21n-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let model: AppModel
    private let preset: ShowPreset
    private let undo = UndoManager()

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        model = try Self.makeModel(in: root)
        preset = ShowPreset(name: "Audio Show")
        model.container.mainContext.insert(preset)
        try model.container.mainContext.save()
        model.selectedPresetUID = preset.uid
        model.mainUndoManager = undo
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private static func makeModel(in root: URL) throws -> AppModel {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(url: root.appending(path: "test.store"))
        )
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
    }

    // MARK: - Procedural CC0 Audio & Song Fixtures

    private nonisolated static let sampleRate = AcousticThemeFingerprint.sampleRate

    private struct SeededRNG {
        var state: UInt64
        mutating func nextFloat() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Int64(bitPattern: state >> 11) % 2_000_001 - 1_000_000) / 1_000_000
        }
    }

    private static func synthSong(seconds: Double = 16.0, seed: UInt64 = 101, noteShift: Double = 1.0) -> [Float] {
        let sectionNotes: [[Double]] = [
            [261.6, 329.6, 392.0, 523.3, 440.0, 349.2, 293.7, 392.0],
            [293.7, 370.0, 440.0, 587.3, 493.9, 392.0, 329.6, 440.0],
            [329.6, 415.3, 493.9, 659.3, 554.4, 440.0, 370.0, 493.9],
            [349.2, 440.0, 523.3, 698.5, 587.3, 466.2, 392.0, 523.3],
        ]
        let count = Int(seconds * Double(sampleRate))
        var rng = SeededRNG(state: seed)
        let secDur = seconds / Double(sectionNotes.count)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / Double(sampleRate)
            let secIdx = min(sectionNotes.count - 1, Int(t / secDur))
            let notes = sectionNotes[secIdx]
            let localT = t - Double(secIdx) * secDur
            let noteDur = secDur / Double(notes.count)
            let noteIdx = min(notes.count - 1, Int(localT / noteDur))
            let noteLocal = localT - Double(noteIdx) * noteDur
            let env = exp(-noteLocal * 3.8) * (0.35 + 0.65 * min(1.0, noteLocal * 80.0))
            let f0 = notes[noteIdx] * noteShift
            var v = 0.30 * env * sin(2 * .pi * f0 * t)
            v += 0.18 * env * sin(2 * .pi * (f0 * 1.5) * t + 0.4)
            v += 0.12 * env * sin(2 * .pi * (f0 * 2.0) * t + 1.1)
            let fChirp = 320.0 * noteShift + Double(secIdx) * 260.0 + (2_200.0 / secDur) * localT
            v += 0.14 * sin(2 * .pi * (fChirp * localT * 0.5))
            let click = noteLocal < 0.025 ? Double(rng.nextFloat()) * 0.18 * (1.0 - noteLocal / 0.025) : 0.0
            let sample = Float(v + click)
            out[i] = Float(Int16(max(-1, min(1, sample)) * 32_767)) / 32_767
        }
        return out
    }

    private static func synthBackground(seconds: Double = 36.0, seed: UInt64 = 777) -> [Float] {
        let count = Int(seconds * Double(sampleRate))
        var rng = SeededRNG(state: seed)
        let freqs: [Double] = [165, 515, 225, 745, 310, 610, 195, 840]
        return (0..<count).map { i in
            let t = Double(i) / Double(sampleRate)
            let f = freqs[Int(t / 0.31) % freqs.count]
            return Float(0.20 * sin(2 * .pi * f * t) + 0.10 * sin(2 * .pi * f * 1.73 * t)) + 0.02 * rng.nextFloat()
        }
    }

    private static func mix(_ song: [Float], into bg: [Float], atMs startMs: Int) -> [Float] {
        var out = bg
        let idx = Int((Double(startMs) * Double(sampleRate) / 1_000.0).rounded())
        for i in 0..<song.count where idx + i < out.count {
            out[idx + i] = song[i] + 0.04 * out[idx + i]
        }
        return out
    }

    private static func writePCM16Wave(samples: [Float], sampleRate: Int = 16_000, to url: URL) throws {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            let v = Int16(max(-1, min(1, s)) * 32_767)
            let le = v.littleEndian
            pcm.append(UInt8(truncatingIfNeeded: le))
            pcm.append(UInt8(truncatingIfNeeded: le >> 8))
        }
        var wav = Data()
        func appendLE16(_ v: UInt16) { wav.append(UInt8(v & 0xFF)); wav.append(UInt8((v >> 8) & 0xFF)) }
        func appendLE32(_ v: UInt32) {
            wav.append(UInt8(v & 0xFF)); wav.append(UInt8((v >> 8) & 0xFF))
            wav.append(UInt8((v >> 16) & 0xFF)); wav.append(UInt8((v >> 24) & 0xFF))
        }
        let pcmBytes = UInt32(pcm.count)
        wav.append(contentsOf: "RIFF".utf8)
        appendLE32(36 + pcmBytes)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        appendLE32(16)
        appendLE16(1)
        appendLE16(1)
        appendLE32(UInt32(sampleRate))
        appendLE32(UInt32(sampleRate * 2))
        appendLE16(2)
        appendLE16(16)
        wav.append(contentsOf: "data".utf8)
        appendLE32(pcmBytes)
        wav.append(pcm)
        try wav.write(to: url, options: .atomic)
    }

    private static let verses: [(romaji: String, japanese: String, english: String, start: Int, end: Int, leadCs: Int)] = [
        ("Kaze no naka de kikoeru", "風の中で聞こえる", "I can hear it in the wind", 400, 3_600, 18),
        ("Tooi umi no koe ga", "遠い海の声が", "The voice of a distant sea", 4_400, 7_600, 12),
        ("Mada minu asa e to", "まだ見ぬ朝へと", "Toward a morning still unseen", 8_400, 11_600, 15),
        ("Itsuka todoku hazu sa", "いつか届くはずさ", "Someday we are sure to reach it", 12_400, 15_600, 10),
    ]

    private func make21gAnimation() -> KaraokeAnimation {
        KaraokeAnimation(
            entrances: [.fade: KaraokeEffectAmount()],
            exits: [.fade: KaraokeEffectAmount()],
            fillEffect: .verticalGradient,
            popOff: PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate),
            hasGuide: true
        )
    }

    private func makeEpisode(_ number: Int, durationSec: Double = 36.0) -> ExtractionJob {
        let job = ExtractionJob(
            title: "Audio Show \(number)",
            sourcePath: "/tmp/mls-21n/Audio Show - \(String(format: "%02d", number)).mkv",
            status: .completed,
            presetUID: preset.uid,
            presetName: preset.name
        )
        job.durationSeconds = durationSec
        model.container.mainContext.insert(job)
        return job
    }

    @discardableResult
    private func addCue(
        _ text: String,
        _ start: Int,
        _ end: Int,
        to job: ExtractionJob,
        zone: ZoneKind = .bottom,
        song: SongTag = SongTag(),
        locks: CueLockFlags = [],
        isSign: Bool = false
    ) -> SubtitleCue {
        let cue = SubtitleCue(
            jobUID: job.uid,
            index: model.fetchCues(for: job.uid).count + 1,
            startMs: start,
            endMs: end,
            engineAText: text,
            engineBText: "",
            editedText: text
        )
        cue.zoneRaw = zone.rawValue
        cue.song = song
        cue.cueLocks = locks
        cue.isSignMarked = isSign
        model.container.mainContext.insert(cue)
        return cue
    }

    private func makeKaraokeDocument(originMs: Int) -> KaraokeDocument {
        let lines: [KaraokeLine] = Self.verses.enumerated().map { idx, v in
            let start = originMs + v.start
            let end = originMs + v.end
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
                index: idx, sourceIndex: idx, stanza: 0, startMs: start, endMs: end,
                text: v.japanese, japanese: v.japanese, romaji: v.romaji, translation: v.english,
                syllables: syllables, timingSource: .aligned, anchorScore: 0.96,
                leadCs: v.leadCs > 0 ? v.leadCs : nil
            )
        }
        return KaraokeDocument(songStartMs: originMs, songEndMs: originMs + 15_600, lines: lines)
    }

    private func makeSongBlock(name: String = "OP 1", section: SongSection = .op, originMs: Int) -> ImportedKaraokeBlock {
        let lines = Self.verses.map { v in
            ImportedKaraokeLine(event: KaraokeScriptEvent(
                isComment: true, layer: 0, startMs: originMs + v.start, endMs: originMs + v.end,
                style: "OP Romaji", effect: "karaoke", text: "{\\k80}\(v.romaji)"
            ))
        }
        let fx = Self.verses.map { v in
            KaraokeScriptEvent(
                isComment: false, layer: 1, startMs: originMs + v.start, endMs: originMs + v.end,
                style: "OP Romaji", effect: "fx", text: "{\\fad(100,100)}\(v.romaji)"
            )
        }
        return ImportedKaraokeBlock(
            name: name, section: section,
            scriptInfo: ["PlayResX: 1920", "PlayResY: 1080"],
            styles: ["Style: OP Romaji,Arial,52,&H005EC8FF,&H00FFFFFF,&H00141414,&H80000000,0,0,0,0,100,100,0,0,1,2,1,8,30,30,30,1"],
            templates: [], lines: lines, effects: fx
        )
    }

    private func sortedCueStates(of job: ExtractionJob) -> [CueEditState] {
        model.fetchCues(for: job.uid).map(CueEditState.init).sorted { $0.uid.uuidString < $1.uid.uuidString }
    }

    /// Saves OP1 from Episode 1 (with 21g karaoke + Song Block + captured ShowSongAudioSignature).
    @discardableResult
    private func seedSavedOP1WithAudio(songPCM: [Float], applyAutomatically: Bool, masterAutoApply: Bool) async throws -> ExtractionJob {
        let ep1 = makeEpisode(1)
        let origin = 4_000
        for v in Self.verses {
            addCue(v.romaji, origin + v.start, origin + v.end, to: ep1, zone: .top, song: SongTag(section: .op, isKaraoke: true))
            addCue(v.english, origin + v.start, origin + v.end, to: ep1, zone: .bottom, song: SongTag(section: .op, isKaraoke: false))
        }
        var config = KaraokeRenderConfig()
        config.tagStyle = .kf
        config.animation = make21gAnimation()
        let doc = makeKaraokeDocument(originMs: origin)
        let block = makeSongBlock(name: "OP 1", section: .op, originMs: origin)
        model.karaokeJobUID = ep1.uid
        model.applyKaraokeState(ZGMFXKaraokeState(
            rawLyrics: Self.verses.map(\.japanese).joined(separator: "\n"),
            rawTranslation: Self.verses.map(\.english).joined(separator: "\n"),
            songStartMs: origin, songEndMs: origin + 15_600,
            renderConfig: config, document: doc, importedBlocks: [block]
        ))
        try model.container.mainContext.save()

        let slot = ThemeSlot(.op, 1)
        let candidate = try #require(model.buildSaveToSongsCandidate(
            source: .karaokePage, jobUID: ep1.uid, slot: slot, title: "Dawn Horizon", includeKaraoke: true
        ))
        // Save to Songs automatically captures ShowSongAudioSignature when episode audio is available!
        let ep1Audio = Self.mix(songPCM, into: Self.synthBackground(seconds: 36.0), atMs: origin)
        let saved = await model.saveSongCandidateCapturingAudio(
            candidate,
            source: .karaokePage,
            from: ep1.uid,
            to: preset.uid,
            undoManager: nil
        ) { startMs, endMs in
            let s = max(0, startMs * Self.sampleRate / 1_000)
            let e = min(ep1Audio.count, endMs * Self.sampleRate / 1_000)
            return Array(ep1Audio[s..<e])
        }
        #expect(saved)
        let sigRecord = try #require(preset.series.audioSignatureRecord(slot))
        #expect(sigRecord.hasFineAlignment)

        var series = preset.series
        series.appliesThemes = masterAutoApply
        series.setApplyAutomatically(applyAutomatically, for: slot)
        preset.series = series
        try model.container.mainContext.save()
        return ep1
    }

    private func makeEpisode2WithGarbledOP(at startMs: Int) -> (job: ExtractionJob, lockedText: SubtitleCue, lockedTiming: SubtitleCue, sign: SubtitleCue, dialogue: SubtitleCue) {
        let ep2 = makeEpisode(2)
        addCue("We have to leave now.", 1_000, 3_000, to: ep2)
        addCue("Kaze n0 naka dc kikocru", startMs + 420, startMs + 3_560, to: ep2, zone: .top)
        addCue("I can hcar it in thc wind", startMs + 420, startMs + 3_580, to: ep2, zone: .bottom)
        let lockedText = addCue("Tooi umi no koe ga (locked)", startMs + 4_400, startMs + 7_600, to: ep2, zone: .top, locks: .text)
        addCue("Thc voicc of a distant sca", startMs + 4_400, startMs + 7_600, to: ep2, zone: .bottom)
        let sign = addCue("Episode Title Card", startMs + 5_000, startMs + 7_500, to: ep2, zone: .top, isSign: true)
        let lockedTiming = addCue("Mada rninu asa c to", startMs + 8_400, startMs + 11_600, to: ep2, zone: .top, locks: .timing)
        let dialogue = addCue("Wait for me right here!", startMs + 8_500, startMs + 10_500, to: ep2, zone: .bottom)
        addCue("ltsuka todoku hazu sa", startMs + 12_400, startMs + 15_600, to: ep2, zone: .top)
        model.reindexCues(for: ep2.uid)
        try? model.container.mainContext.save()
        return (ep2, lockedText, lockedTiming, sign, dialogue)
    }

    // MARK: - 1. Save to Songs Auto-Capture + Add Audio (Episode & WAV File)

    @Test("Add Audio captures audio signature from a WAV file and from active episode in one ⌘Z step")
    func addAudioFromFileAndEpisode() async throws {
        let songPCM = Self.synthSong(seconds: 12.0)
        let wavURL = root.appending(path: "op1.wav")
        try Self.writePCM16Wave(samples: songPCM, to: wavURL)

        let slot = ThemeSlot(.op, 1)
        #expect(preset.series.audioSignatureRecord(slot) == nil)

        undo.removeAllActions()
        let fromFile = await model.addAudioSignatureFromFile(wavURL, for: slot, in: preset.uid, undoManager: undo)
        #expect(fromFile)
        let sig = try #require(preset.series.audioSignatureRecord(slot))
        #expect(sig.hasFineAlignment)
        #expect(sig.signature.durationMs == 12_000)
        #expect(undo.undoCount == 1)

        undo.undo()
        #expect(preset.series.audioSignatureRecord(slot) == nil)

        // Add Audio from active episode with tagged OP cues!
        let ep1 = makeEpisode(1)
        addCue(Self.verses[0].romaji, 5_000, 17_000, to: ep1, zone: .top, song: SongTag(section: .op, isKaraoke: true))
        try model.container.mainContext.save()
        let ep1PCM = Self.mix(songPCM, into: Self.synthBackground(seconds: 30.0), atMs: 5_000)

        let fromEpisode = await model.addAudioSignatureFromEpisode(
            jobUID: ep1.uid, for: slot, in: preset.uid, undoManager: undo
        ) { startMs, endMs in
            let s = max(0, startMs * Self.sampleRate / 1_000)
            let e = min(ep1PCM.count, endMs * Self.sampleRate / 1_000)
            return Array(ep1PCM[s..<e])
        }
        #expect(fromEpisode)
        #expect(preset.series.audioSignatureRecord(slot)?.hasFineAlignment == true)
    }

    // MARK: - 2. 2×2 Matrix: Auto-Apply Season OP/ED (ON/OFF) × Per-Song Apply Automatically (ON/OFF)

    @Test("Master ON × Song ON auto-applies lyrics + 21g karaoke + Song Block; single ⌘Z and banner Undo restore all state")
    func matrixMasterOnSongOnAndAtomicUndo() async throws {
        let songPCM = Self.synthSong(seconds: 16.0)
        _ = try await seedSavedOP1WithAudio(songPCM: songPCM, applyAutomatically: true, masterAutoApply: true)

        let targetStartMs = 11_373
        let (ep2, lockedText, lockedTiming, sign, dialogue) = makeEpisode2WithGarbledOP(at: targetStartMs)
        let ep2PCM = Self.mix(songPCM, into: Self.synthBackground(seconds: 36.0), atMs: targetStartMs)
        let beforeStates = sortedCueStates(of: ep2)

        undo.removeAllActions()
        let banners = await model.runPostExtractionSongScan(
            for: ep2.uid,
            pcmLoader: { ep2PCM },
            undoManager: undo
        )

        #expect(banners.count == 1)
        guard case .applied(let songs, let pendingKaraoke, let skippedLocked, _) = banners[0].kind else {
            Issue.record("Expected .applied banner, got \(banners)")
            return
        }
        #expect(songs.count == 1 && songs[0].appliedKaraoke && songs[0].precision == .exact)
        #expect(abs(songs[0].startMs - (targetStartMs + 400)) <= 20, "Aligned start within <= 10 ms (+ cs snap)")
        #expect(pendingKaraoke.isEmpty, "No pending Add Karaoke button when per-song Apply Automatically is ON")
        #expect(skippedLocked == 2)
        #expect(undo.undoCount == 1, "Auto-apply with karaoke must be ONE atomic ⌘Z step")

        // Verify 21g karaoke + Song Block + ZGMFXKaraokeState applied AND locked/sign/dialogue strictly untouched!
        let cues = model.fetchCues(for: ep2.uid)
        let karaokeCues = cues.filter { $0.karaoke != nil }
        #expect(!karaokeCues.isEmpty)
        for c in karaokeCues {
            #expect(c.startMs % 10 == 0 && c.endMs % 10 == 0)
            #expect(c.karaoke?.animation.hasGuide == true)
            #expect(c.karaoke?.animation.fillEffect == .verticalGradient)
            #expect(c.karaoke?.animation.popOff == PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate))
        }
        #expect(cues.first { $0.uid == lockedText.uid }?.editedText == "Tooi umi no koe ga (locked)")
        #expect(cues.first { $0.uid == lockedText.uid }?.karaoke == nil)
        #expect(cues.first { $0.uid == lockedTiming.uid }?.editedText == "Mada rninu asa c to")
        #expect(cues.first { $0.uid == lockedTiming.uid }?.karaoke == nil)
        #expect(cues.first { $0.uid == sign.uid }?.editedText == "Episode Title Card")
        #expect(cues.first { $0.uid == dialogue.uid }?.editedText == "Wait for me right here!")

        #expect(model.karaokeSongs(of: ep2.uid).count == 1)
        model.sessionFiles.sync {}
        let savedState = try #require(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid))
        #expect(savedState.document?.lines.count == 4)
        #expect(savedState.document?.lines[0].effectiveLeadCs == 18)
        #expect(savedState.renderConfig.animation.hasGuide == true)

        // Test A: Single ⌘Z restores cues + Song Blocks + ZGMFXKaraokeState + clears banner!
        undo.undo()
        model.sessionFiles.sync {}
        #expect(sortedCueStates(of: ep2) == beforeStates)
        #expect(model.karaokeSongs(of: ep2.uid).isEmpty)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document == nil)
        #expect(model.subReviewTools.showSongs.banners[ep2.uid] == nil)

        // Single ⇧⌘Z restores everything, then test B: direct banner Undo button!
        undo.redo()
        model.sessionFiles.sync {}
        #expect(model.karaokeSongs(of: ep2.uid).count == 1)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document?.lines.count == 4)
        let liveBanner = try #require(model.subReviewTools.showSongs.banners[ep2.uid]?.first)
        #expect(model.undoShowSongBanner(bannerID: liveBanner.id, for: ep2.uid, undoManager: undo))
        model.sessionFiles.sync {}
        #expect(sortedCueStates(of: ep2) == beforeStates)
        #expect(model.karaokeSongs(of: ep2.uid).isEmpty)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document == nil)
        #expect(model.subReviewTools.showSongs.banners[ep2.uid] == nil)
    }

    @Test("Master ON × Song OFF auto-applies lyrics only and banner Add Karaoke button applies karaoke + banner Undo reverts all")
    func matrixMasterOnSongOffAndBannerAddKaraoke() async throws {
        let songPCM = Self.synthSong(seconds: 16.0)
        _ = try await seedSavedOP1WithAudio(songPCM: songPCM, applyAutomatically: false, masterAutoApply: true)

        let targetStartMs = 9_724
        let (ep2, lockedText, lockedTiming, sign, dialogue) = makeEpisode2WithGarbledOP(at: targetStartMs)
        let ep2PCM = Self.mix(songPCM, into: Self.synthBackground(seconds: 36.0), atMs: targetStartMs)
        let beforeStates = sortedCueStates(of: ep2)

        undo.removeAllActions()
        let banners = await model.runPostExtractionSongScan(
            for: ep2.uid,
            pcmLoader: { ep2PCM },
            undoManager: undo
        )

        #expect(banners.count == 1)
        guard case .applied(let songs, let pendingKaraoke, _, _) = banners[0].kind else {
            Issue.record("Expected .applied banner with Add Karaoke, got \(banners)")
            return
        }
        #expect(songs.count == 1 && !songs[0].appliedKaraoke)
        #expect(pendingKaraoke.count == 1 && pendingKaraoke[0].slot == ThemeSlot(.op, 1))
        #expect(model.fetchCues(for: ep2.uid).allSatisfy { $0.karaoke == nil }, "Per-song Apply Automatically OFF must not apply karaoke automatically")
        #expect(model.karaokeSongs(of: ep2.uid).isEmpty)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document == nil)
        #expect(undo.undoCount == 1)

        // Click one-click **Add Karaoke** on the banner!
        #expect(model.applyBannerKaraoke(bannerID: banners[0].id, for: ep2.uid, undoManager: undo))
        model.sessionFiles.sync {}
        #expect(undo.undoCount == 2, "Add Karaoke is one atomic ⌘Z step")
        #expect(model.fetchCues(for: ep2.uid).contains { $0.karaoke?.animation.hasGuide == true })
        #expect(model.karaokeSongs(of: ep2.uid).count == 1)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document?.lines.first?.effectiveLeadCs == 18)

        // Protected cues still untouched after Add Karaoke!
        let afterKaraokeCues = model.fetchCues(for: ep2.uid)
        #expect(afterKaraokeCues.first { $0.uid == lockedText.uid }?.karaoke == nil)
        #expect(afterKaraokeCues.first { $0.uid == lockedTiming.uid }?.karaoke == nil)
        #expect(afterKaraokeCues.first { $0.uid == sign.uid }?.editedText == "Episode Title Card")
        #expect(afterKaraokeCues.first { $0.uid == dialogue.uid }?.editedText == "Wait for me right here!")

        // Banner updated to clear pending Add Karaoke.
        let updatedBanner = try #require(model.subReviewTools.showSongs.banners[ep2.uid]?.first)
        if case .applied(let updatedSongs, let remainingPending, _, _) = updatedBanner.kind {
            #expect(updatedSongs[0].appliedKaraoke)
            #expect(remainingPending.isEmpty)
        } else {
            Issue.record("Expected updated .applied banner")
        }

        // Clicking banner Undo reverts BOTH lyrics & karaoke back to original pre-apply state!
        #expect(model.undoShowSongBanner(bannerID: updatedBanner.id, for: ep2.uid, undoManager: undo))
        model.sessionFiles.sync {}
        #expect(sortedCueStates(of: ep2) == beforeStates)
        #expect(model.karaokeSongs(of: ep2.uid).isEmpty)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document == nil)
    }

    @Test("Master OFF disables auto-apply even when per-song Apply Automatically is ON, surfacing Review / Dismiss banner")
    func matrixMasterOffPerSongSwitchDoesNothing() async throws {
        let songPCM = Self.synthSong(seconds: 16.0)
        for songAuto in [true, false] {
            _ = try await seedSavedOP1WithAudio(songPCM: songPCM, applyAutomatically: songAuto, masterAutoApply: false)
            let targetStartMs = 8_215
            let (ep2, _, _, _, _) = makeEpisode2WithGarbledOP(at: targetStartMs)
            let ep2PCM = Self.mix(songPCM, into: Self.synthBackground(seconds: 36.0), atMs: targetStartMs)
            let beforeStates = sortedCueStates(of: ep2)

            let banners = await model.runPostExtractionSongScan(
                for: ep2.uid,
                pcmLoader: { ep2PCM },
                undoManager: undo
            )
            // Cues, Song Blocks, and Karaoke state MUST remain untouched!
            #expect(sortedCueStates(of: ep2) == beforeStates)
            #expect(model.karaokeSongs(of: ep2.uid).isEmpty)
            #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document == nil)

            #expect(banners.count == 1)
            if case .review(let items) = banners[0].kind {
                #expect(items.count == 1 && items[0].precision == .exact)
            } else {
                Issue.record("Expected .review banner when master Auto-Apply is OFF (songAuto=\(songAuto))")
            }

            // Review button opens Fix OP/ED with the precomputed audio match; Dismiss clears banner.
            model.reviewShowSongBanner(banners[0])
            #expect(model.subReviewTools.showSongs.fixSheet?.initialAudioMatch?.slot == ThemeSlot(.op, 1))
            model.subReviewTools.showSongs.fixSheet = nil
            model.dismissShowSongBanner(bannerID: banners[0].id, for: ep2.uid)
            #expect(model.subReviewTools.showSongs.banners[ep2.uid] == nil)
        }
    }

    @Test("Approximate match never auto-applies even with Master ON × Song ON, surfacing Review / Dismiss banner")
    func approximateMatchNeverAutoApplies() async throws {
        let songPCM = Self.synthSong(seconds: 16.0)
        _ = try await seedSavedOP1WithAudio(songPCM: songPCM, applyAutomatically: true, masterAutoApply: true)
        // Strip fineReference to simulate a coarse-only / Approximate match.
        let slot = ThemeSlot(.op, 1)
        let coarse = try #require(preset.series.audioSignature(slot))
        var series = preset.series
        series.setAudioSignatureRecord(ShowSongAudioSignature(slot: slot, signature: coarse, fineReference: nil), for: slot)
        preset.series = series
        try model.container.mainContext.save()

        let (ep2, _, _, _, _) = makeEpisode2WithGarbledOP(at: 9_100)
        let ep2PCM = Self.mix(songPCM, into: Self.synthBackground(seconds: 36.0), atMs: 9_100)
        let beforeStates = sortedCueStates(of: ep2)

        let banners = await model.runPostExtractionSongScan(for: ep2.uid, pcmLoader: { ep2PCM }, undoManager: undo)
        #expect(sortedCueStates(of: ep2) == beforeStates, "Approximate match must NEVER auto-apply")
        #expect(model.karaokeSongs(of: ep2.uid).isEmpty)
        #expect(banners.count == 1)
        if case .review(let items) = banners[0].kind {
            #expect(items[0].precision == .approximate)
        } else {
            Issue.record("Expected .review banner for Approximate match")
        }
    }

    // MARK: - 3. Manually Tagged / Timed Songs Protected

    @Test("Manually tagged OP cues, hand-timed karaoke cues, and existing Song Blocks are never modified by auto-apply")
    func manuallyTaggedAndTimedSongsUntouched() async throws {
        let songPCM = Self.synthSong(seconds: 16.0)
        _ = try await seedSavedOP1WithAudio(songPCM: songPCM, applyAutomatically: true, masterAutoApply: true)
        let targetStartMs = 9_000
        let ep2PCM = Self.mix(songPCM, into: Self.synthBackground(seconds: 36.0), atMs: targetStartMs)

        // Case A: User already tagged an OP line by hand.
        let epTagged = makeEpisode(2)
        addCue("Hand-tagged OP line", targetStartMs + 500, targetStartMs + 3_500, to: epTagged, zone: .top, song: SongTag(section: .op, isKaraoke: true))
        try model.container.mainContext.save()
        let beforeTagged = sortedCueStates(of: epTagged)
        let bannersA = await model.runPostExtractionSongScan(for: epTagged.uid, pcmLoader: { ep2PCM }, undoManager: undo)
        #expect(bannersA.isEmpty)
        #expect(sortedCueStates(of: epTagged) == beforeTagged)

        // Case B: User already timed a cue by hand inside the song span (userModifiedTiming == true).
        let epTimed = makeEpisode(3)
        let manualCue = addCue("Kaze no naka de custom", targetStartMs + 600, targetStartMs + 3_600, to: epTimed, zone: .top)
        manualCue.userModifiedTiming = true
        try model.container.mainContext.save()
        let beforeTimed = sortedCueStates(of: epTimed)
        let bannersB = await model.runPostExtractionSongScan(for: epTimed.uid, pcmLoader: { ep2PCM }, undoManager: undo)
        #expect(bannersB.isEmpty)
        #expect(sortedCueStates(of: epTimed) == beforeTimed)

        // Case C: User already has a Song Block covering the span.
        let epBlocked = makeEpisode(4)
        addCue("Kaze n0 naka dc", targetStartMs + 500, targetStartMs + 3_500, to: epBlocked, zone: .top)
        model.putKaraokeSongs([makeSongBlock(name: "Custom OP", section: .op, originMs: targetStartMs)], of: epBlocked.uid)
        try model.container.mainContext.save()
        let beforeBlocked = sortedCueStates(of: epBlocked)
        let bannersC = await model.runPostExtractionSongScan(for: epBlocked.uid, pcmLoader: { ep2PCM }, undoManager: undo)
        #expect(bannersC.isEmpty)
        #expect(sortedCueStates(of: epBlocked) == beforeBlocked)
    }

    // MARK: - 4. Single Decode Across Multiple Saved Songs + Cooperative Cancellation

    @Test("Scanning multiple saved songs decodes episode audio AT MOST ONCE and supports cooperative task cancellation")
    func singleDecodeAndCooperativeCancellation() async throws {
        let opPCM = Self.synthSong(seconds: 12.0, seed: 101, noteShift: 1.0)
        let edPCM = Self.synthSong(seconds: 12.0, seed: 202, noteShift: 1.35)
        _ = try await seedSavedOP1WithAudio(songPCM: opPCM, applyAutomatically: false, masterAutoApply: true)

        // Also store ED1 with its own template & audio signature.
        let edSlot = ThemeSlot(.ed, 1)
        let edSig = try await ShowSongAudioMatcher.makeSignature(slot: edSlot, label: "ED1", samples: edPCM)
        var series = preset.series
        series.setTemplate(SeasonThemeTemplate(
            slot: edSlot, episodeID: UUID(), episodeTitle: "Episode 1", episodeNumber: 1,
            lines: [SeasonThemeLine(relativeStart: 500, relativeEnd: 3_500, text: "Sayonara no ato de", song: SongTag(section: .ed, isKaraoke: true), zone: .top)],
            isExplicitlySaved: true
        ), for: edSlot)
        series.setAudioSignatureRecord(edSig, for: edSlot)
        preset.series = series
        try model.container.mainContext.save()

        let ep2 = makeEpisode(2, durationSec: 44.0)
        var mixedPCM = Self.synthBackground(seconds: 44.0)
        mixedPCM = Self.mix(opPCM, into: mixedPCM, atMs: 4_123)
        mixedPCM = Self.mix(edPCM, into: mixedPCM, atMs: 26_456)
        let ep2PCM = mixedPCM
        try model.container.mainContext.save()

        actor Counter {
            var count = 0
            func increment() { count += 1 }
        }
        let counter = Counter()

        let banners = await model.runPostExtractionSongScan(
            for: ep2.uid,
            pcmLoader: {
                await counter.increment()
                return ep2PCM
            },
            undoManager: undo
        )
        #expect(await counter.count == 1, "Episode audio must be decoded AT MOST ONCE across OP1 and ED1")
        #expect(!banners.isEmpty)
        try await Task.sleep(for: .milliseconds(150)) // Allow ActivityCenter 10 Hz coalescing publisher to flush
        #expect(model.activityCenter.items.isEmpty, "ActivityCenter run cleaned up after scan finishes")

        // Cooperative cancellation during scan leaves episode untouched and ActivityCenter clean.
        let ep3 = makeEpisode(3, durationSec: 44.0)
        try model.container.mainContext.save()
        let cancelTask = Task {
            await model.runPostExtractionSongScan(
                for: ep3.uid,
                pcmLoader: {
                    try await Task.sleep(for: .milliseconds(250))
                    try Task.checkCancellation()
                    return ep2PCM
                },
                undoManager: undo
            )
        }
        try await Task.sleep(for: .milliseconds(20))
        cancelTask.cancel()
        let cancelledBanners = await cancelTask.value
        #expect(cancelledBanners.isEmpty)
        #expect(model.fetchCues(for: ep3.uid).isEmpty)
        #expect(model.subReviewTools.showSongs.banners[ep3.uid] == nil)
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.activityCenter.items.isEmpty)

        // Silence / no-match episode produces zero banners and zero cue mutations.
        let epSilent = makeEpisode(4, durationSec: 30.0)
        addCue("Quiet dialogue line", 4_000, 7_000, to: epSilent)
        try model.container.mainContext.save()
        let beforeSilent = sortedCueStates(of: epSilent)
        let silentPCM = [Float](repeating: 0, count: 30 * Self.sampleRate)
        let silentBanners = await model.runPostExtractionSongScan(
            for: epSilent.uid,
            pcmLoader: { silentPCM },
            undoManager: undo
        )
        #expect(silentBanners.isEmpty)
        #expect(sortedCueStates(of: epSilent) == beforeSilent)
    }

    // MARK: - 5. Legacy Archive / .zgmfx / SwiftData Round-Trip & Hosted UI Smoke Check

    @Test(".stts archive and .zgmfx carryover preserve 21n fine audio signature and per-song Apply Automatically")
    func archiveAndZGMFXRoundTrip21nFields() async throws {
        let songPCM = Self.synthSong(seconds: 12.0)
        let ep1 = try await seedSavedOP1WithAudio(songPCM: songPCM, applyAutomatically: true, masterAutoApply: true)
        let slot = ThemeSlot(.op, 1)

        // .stts round-trip
        let sttsURL = root.appending(path: "show21n.stts")
        try await model.exportProjectArchive(for: ep1, to: sttsURL)
        let sttsDir = root.appending(path: "stts-restore", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sttsDir, withIntermediateDirectories: true)
        let restoredApp = try Self.makeModel(in: sttsDir)
        let restoredJob = try #require(try await restoredApp.restoreProjectArchive(from: sttsURL))
        let restoredPreset = try #require(restoredApp.fetchPresets().first { $0.uid == restoredJob.presetUID })
        #expect(restoredPreset.series.applyAutomatically(for: slot))
        #expect(restoredPreset.series.audioSignatureRecord(slot)?.hasFineAlignment == true)

        // .zgmfx Season Carryover round-trip
        let zgmfxURL = root.appending(path: "ep1.zgmfx", directoryHint: .isDirectory)
        try await model.exportZGMFXBundle(for: ep1, to: zgmfxURL)
        let carryDir = root.appending(path: "zgmfx-carry", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: carryDir, withIntermediateDirectories: true)
        let carryApp = try Self.makeModel(in: carryDir)
        let ep2 = ExtractionJob(title: "Audio Show 2", sourcePath: "/tmp/mls-21n/Audio Show - 02.mkv", status: .completed)
        carryApp.container.mainContext.insert(ep2)
        try carryApp.container.mainContext.save()
        let (bundle, mode) = try await carryApp.inspectZGMFXBundle(at: zgmfxURL, for: ep2)
        #expect(mode == .seasonCarryover)
        try await carryApp.applyZGMFXBundle(bundle, mode: mode, to: ep2)
        let carriedPreset = try #require(carryApp.fetchPresets().first { $0.uid == ep2.presetUID })
        #expect(carriedPreset.series.applyAutomatically(for: slot))
        #expect(carriedPreset.series.audioSignatureRecord(slot)?.hasFineAlignment == true)

        // Hosted UI smoke check for ShowSongDetectionNoticeBar + PresetSongsSection + guardrails.
        let noticeHost = NSHostingView(rootView: ShowSongDetectionNoticeBar().environment(model))
        noticeHost.frame = NSRect(x: 0, y: 0, width: 640, height: 120)
        noticeHost.layoutSubtreeIfNeeded()
        #expect(SidebarItem.allCases.count == 9)
        #expect(KaraokeAnimationPreset.curated.count == 619)
    }
}

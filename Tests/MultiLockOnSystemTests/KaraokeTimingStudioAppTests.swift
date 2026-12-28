import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// Sound that is made for these tests: 16 kHz, one channel.
private enum MadeSound {
    static let rate = 16_000

    /// - Parameter value: The sample at a time in seconds.
    static func write(seconds: Double, to url: URL, _ value: (Double) -> Double) throws {
        var pcm = Data(capacity: Int(seconds * 32_000))
        for place in 0..<Int(seconds * Double(rate)) {
            withUnsafeBytes(of: Int16(max(-1, min(1, value(Double(place) / Double(rate)))) * 32_000).littleEndian) { pcm.append(contentsOf: $0) }
        }
        func bytes<Number: FixedWidthInteger>(_ number: Number) -> Data { withUnsafeBytes(of: number.littleEndian) { Data($0) } }
        let format = bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(rate)) + bytes(UInt32(rate * 2)) + bytes(UInt16(2)) + bytes(UInt16(16))
        let file = Data("RIFF".utf8) + bytes(UInt32(36 + pcm.count)) + Data("WAVEfmt ".utf8) + format + Data("data".utf8) + bytes(UInt32(pcm.count)) + pcm
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try file.write(to: url)
    }

    /// A voice that is loud for the first second of every three, from 1 s on.
    static func voice(_ time: Double) -> Double { ((time + 2).truncatingRemainder(dividingBy: 3) < 1 ? 0.45 : 0.03) * sin(2 * .pi * 220 * time) }

    /// The voice with 120 beats a minute, from 100 ms on.
    static func song(_ time: Double) -> Double {
        let beat = (time - 0.1).truncatingRemainder(dividingBy: 0.5), hit = beat >= 0 && beat < 0.03 ? 0.5 * sin(2 * .pi * 1_800 * beat) * (1 - beat / 0.03) : 0
        return hit + voice(time)
    }

    /// The sound of an episode, and its voice alone as Stage 1.5 leaves it.
    @MainActor static func add(to episode: UUID, _ model: AppModel) throws {
        try write(seconds: 26, to: model.stageCache.stage15AudioURL(for: episode), song)
        try write(seconds: 26, to: model.stageCache.stage15VocalIsolatedDirectory(for: episode, create: true).appending(path: "audio_vocal_mlx_audio.wav"), voice)
    }
}

@Suite("19k Timing a karaoke line", .serialized)
@MainActor
struct KaraokeTimingSessionTests {
    /// Two lines on the Karaoke page, with a video that only says where it is.
    private func page() throws -> Studio {
        let studio = try Studio()
        func line(_ index: Int, _ start: Int) -> KaraokeLine {
            KaraokeLine(index: index, startMs: start, endMs: start + 2_000, text: "きみが", romaji: "ki mi ga", syllables: [
                KaraokeSyllable(text: "き", romaji: "ki", durationCs: 50), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 50), KaraokeSyllable(text: "が", romaji: "ga", durationCs: 100),
            ])
        }
        studio.model.applyKaraokeDocument(KaraokeDocument(lines: [line(0, 10_000), line(1, 13_000)]), mediaPath: nil)
        studio.model.karaokePreviewPlayer.setPreviewState(videoTitle: "song.mkv", currentMs: 0, durationMs: 60_000)
        return studio
    }

    private func line(_ studio: Studio, _ index: Int = 0) throws -> KaraokeStudioLine {
        studio.model.studioLine(try #require(studio.model.karaokeLine(withIndex: index)), undoManager: studio.undo)
    }

    /// Holds the space bar for each of the times. The last one can end the take.
    private func tap(_ times: [(Int, Int)], _ session: KaraokeTimingSession, _ line: KaraokeStudioLine, _ studio: Studio) {
        for (down, up) in times {
            session.handle(.tap, atMs: down, on: line, model: studio.model)
            session.handle(.tap, isUp: true, atMs: up, on: line, model: studio.model)
        }
    }

    @Test("A take on the Karaoke page changes nothing until its last syllable, and is one undo step") func page_take() throws {
        let studio = try page(), model = studio.model, session = KaraokeTimingSession(), before = try #require(model.karaokeDocument), line = try line(studio)
        defer { studio.close() }
        #expect(session.handle(.record, atMs: 0, on: line, model: model) && session.isRecording)
        #expect(model.karaokePreviewPlayer.isPlaying && model.karaokePreviewPlayer.currentPlayheadMs() == 10_000 - KaraokeTimingSession.preRollMs)
        #expect(session.track(of: line, snaps: false).isLocked, "The mouse only plays while someone taps")
        tap([(9_800, 10_300), (10_400, 10_900)], session, line, studio)
        #expect(session.dividerMs(in: session.track(of: line, snaps: false)) == 11_000, "The next syllable is the one in color")
        #expect(session.isRecording && session.track(of: line, snaps: false).startMs == 9_800 && model.karaokeDocument == before && !studio.undo.canUndo)
        studio.step { tap([(11_204, 12_306)], session, line, studio) }
        let made = try #require(model.karaokeLine(withIndex: 0))
        #expect(!session.isRecording && !model.karaokePreviewPlayer.isPlaying, "The last syllable ends it")
        #expect(made.startMs == 9_800 && made.endMs == 12_310 || made.endMs == 12_300, "\(made.startMs)–\(made.endMs)")
        #expect(made.syllables.map(\.durationCs).reduce(0, +) * 10 == made.endMs - made.startMs && made.syllables[0].durationCs == 60 && made.syllables[1].durationCs == 80)
        #expect(studio.undo.undoActionName == "Tap Timing" && model.karaokeLine(withIndex: 1) == before.lines[1])
        studio.undo.undo()
        #expect(model.karaokeDocument?.lines == before.lines && !studio.undo.canUndo, "One step is all of it")
        studio.undo.redo()
        #expect(model.karaokeLine(withIndex: 0) == made)
    }

    @Test("Esc and a take without a tap leave the line alone, Delete takes one back, and Return keeps what is there") func ends() throws {
        let studio = try page(), model = studio.model, session = KaraokeTimingSession(), before = model.karaokeDocument?.lines, line = try line(studio)
        defer { studio.close() }
        session.record(line, model: model)
        tap([(10_100, 10_300)], session, line, studio)
        session.handle(.cancel, atMs: 10_400, on: line, model: model)
        #expect(!session.isRecording && model.karaokeDocument?.lines == before && session.note != nil)
        session.record(line, model: model)
        session.handle(.finish, atMs: 11_000, on: line, model: model)
        #expect(!session.isRecording && model.karaokeDocument?.lines == before && !studio.undo.canUndo)
        // The video stands behind the line when the key comes. It stops for a moment before it goes to the start.
        session.record(line, model: model)
        model.karaokePreviewPlayer.setPreviewState(videoTitle: "song.mkv", currentMs: 40_000, durationMs: 60_000)
        session.videoStopped(model: model)
        #expect(session.isRecording)
        tap([(10_100, 10_300), (10_350, 10_380)], session, line, studio)
        session.handle(.takeBack, atMs: 10_400, on: line, model: model)
        #expect(session.recorder?.taps.count == 1)
        studio.step { _ = session.handle(.finish, atMs: 10_500, on: line, model: model) }
        // The others are where they were.
        #expect(model.karaokeLine(withIndex: 0)?.startMs == 10_100 && model.karaokeLine(withIndex: 0)?.syllables.map(\.durationCs) == [40, 50, 100])
        studio.undo.undo()
        #expect(model.karaokeDocument?.lines == before)
    }

    @Test("A line that changed since the take started keeps its change") func stale() throws {
        let studio = try page(), model = studio.model, session = KaraokeTimingSession(), line = try line(studio)
        defer { studio.close() }
        session.record(line, model: model)
        tap([(10_100, 10_300)], session, line, studio)
        studio.step { model.updateKaraokeLineTiming(0, startMs: 9_900, endMs: 12_000, undoManager: studio.undo) }
        let changed = model.karaokeDocument?.lines
        session.finish(atMs: 10_500, model: model)
        #expect(!session.isRecording && model.karaokeDocument?.lines == changed)
    }

    @Test("In a song a hold leaves a pause, the take is one undo step, and locked timing in Sub Review refuses it") func song() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid, session = KaraokeTimingSession()
        defer { studio.close() }
        model.karaokePreviewPlayer.setPreviewState(videoTitle: "song.mkv", currentMs: 0, durationMs: 60_000)
        let song = try await studio.makeSong(), old = song.lines[1]
        func line() throws -> KaraokeStudioLine {
            let now = try #require(model.karaokeSong(song.id, of: episode)?.lines[1])
            return try #require(model.studioLine(now, in: song.id, of: episode, undoManager: studio.undo))
        }
        let sung = old.karaoke.syllables.count { !$0.text.allSatisfy(\.isWhitespace) }
        // 100 ms of every 280 are silent.
        let times = (0..<sung).map { (old.startMs + 100 + $0 * 280, old.startMs + 280 + $0 * 280) }

        studio.cues[1].cueLocks = .timing
        await model.readKaraokeSongs(of: episode)
        session.handle(.record, atMs: 0, on: try line(), model: model)
        #expect(!session.isRecording && session.note == "The timing of this line is locked.")
        session.handle(.nudge(1), atMs: 0, on: try line(), model: model)
        #expect(session.draft == nil)
        var forced = old.take
        forced.endMs += 100
        #expect(!model.setSongTake(forced, from: old.take, line: old.id, in: song.id, of: episode, name: "Tap Timing", undoManager: studio.undo))
        #expect(studio.songs == [song])

        studio.cues[1].cueLocks = .text
        await model.readKaraokeSongs(of: episode)
        let open = try line()
        session.record(open, model: model)
        tap(Array(times.dropLast()), session, open, studio)
        #expect(session.isRecording && studio.songs == [song])
        studio.step { tap([times.last!], session, open, studio) }
        let made = try #require(studio.songs.first?.lines[1])
// What is before the first syllable is an empty one in a song.
        #expect(made.text == old.text && made.karaoke.syllables.filter(\.isPause).map(\.durationCs) == Array(repeating: 10, count: sung), "\(made.karaoke.syllables)")
        #expect(made.karaoke.syllables.filter { !$0.isPause && $0.durationCs > 0 }.map(\.durationCs) == Array(repeating: 18, count: sung), "\(made.karaoke.syllables)")
        #expect(studio.songs[0].needsReapply && studio.songs[0].lines[0] == song.lines[0] && studio.undo.undoActionName == "Tap Timing")
        studio.undo.undo()
        #expect(studio.songs == [song])
    }

    @Test("Nudges move the chosen divider by 10 and 50 ms and are one undo step together") func nudges() throws {
        let studio = try page(), model = studio.model, session = KaraokeTimingSession(), before = model.karaokeDocument?.lines, line = try line(studio)
        defer { studio.close() }
        func press(_ keys: KaraokeTimingKey...) { for key in keys { session.handle(key, atMs: 0, on: line, model: model) } }
        press(.nextSyllable, .nudge(1), .nudge(1), .nudge(5), .nudge(-1))
        #expect(session.divider == 1 && session.track(of: line, snaps: false).karaoke.boundaries == [0, 56, 100, 200])
        #expect(model.karaokeDocument?.lines == before && !studio.undo.canUndo)
        // It plays what is on the strip, 300 ms around the divider.
        press(.playBefore)
        #expect(model.karaokePreviewPlayer.currentPlayheadMs() == 10_260 && model.karaokePreviewPlayer.isPlaying)
        press(.playAfter)
        #expect(model.karaokePreviewPlayer.currentPlayheadMs() == 10_560)
        press(.playSyllable)
        #expect(model.karaokePreviewPlayer.currentPlayheadMs() == 10_560)
        press(.playLine)
        #expect(model.karaokePreviewPlayer.currentPlayheadMs() == 10_000)
        press(.scrollRight, .scrollRight, .scrollLeft)
        #expect(session.scrollMs == KaraokeTimingSession.scrollStepMs)
        studio.step { session.settle() }
        #expect(model.karaokeLine(withIndex: 0)?.syllables.map(\.durationCs) == [56, 44, 100] && studio.undo.undoActionName == "Nudge Syllable")
        studio.undo.undo()
        #expect(model.karaokeDocument?.lines == before && !studio.undo.canUndo)
        // At the start of a line of the page, the line itself moves.
        let same = try self.line(studio)
        session.handle(.previousSyllable, atMs: 0, on: same, model: model)
        session.handle(.nudge(-5), atMs: 0, on: same, model: model)
        // The next line comes after what was done here is kept.
        studio.step { _ = session.handle(.commitAndAdvance, atMs: 0, on: same, model: model) }
        #expect(model.karaokeLine(withIndex: 0)?.startMs == 9_950 && session.draft == nil)
        #expect(model.karaokeSound.jump == .line(1) && model.karaokeSelectedLineIndex == 1)
        session.handle(.previousLine, atMs: 0, on: try self.line(studio, 1), model: model)
        #expect(model.karaokeSound.jump == .line(0) && model.karaokeSelectedLineIndex == 0)
    }

    @Test("Taps on the beat make a grid at the times of the video, in one undo step, and it is saved with the song") func beats() async throws {
        let studio = try page(), model = studio.model, session = KaraokeTimingSession(), player = model.karaokePreviewPlayer
        defer { studio.close() }
        for ms in [10_100, 10_600, 11_100, 11_600] {
            player.setPreviewState(videoTitle: "song.mkv", currentMs: ms, durationMs: 60_000, isPlaying: true)
            session.tapTempo(model: model)
        }
        let grid = try #require(session.tappedBeats(for: try line(studio)))
        #expect(abs(grid.bpm - 120) < 0.01 && abs(grid.snapped(12_110, withinMs: 30) - 12_100) < 1 && model.karaokeBeatGrid == nil)
        studio.step { session.settleTempo(for: try! line(studio)) }
        #expect(model.karaokeBeatGrid == grid && studio.undo.undoActionName == "Tap Tempo" && session.tempo.count == 0)
        studio.undo.undo()
        #expect(model.karaokeBeatGrid == nil)

        let song = try await studio.makeSong(), episode = studio.job.uid
        studio.step { _ = model.setSongBeats(grid, for: song.id, of: episode, name: "Tap Tempo", undoManager: studio.undo) }
        // It is written behind the page.
        model.sessionFiles.sync {}
        let saved = model.zgmfxStore.loadKaraokeState(jobUID: episode)?.importedBlocks?.first
        #expect(saved?.beatGrid == grid && saved?.needsReapply == false && saved?.effects == song.effects, "Beats draw nothing")
        studio.undo.undo()
        #expect(studio.songs == [song])
    }
}

@Suite("19k The sound of a song in the app", .serialized)
@MainActor
struct KaraokeSoundAppTests {
    private static let animation = KaraokeAnimation(beats: [.pop: KaraokeEffectAmount()], audioReactive: .init())

    private func studio(withAudio: Bool = true) throws -> Studio {
        let studio = try Studio()
        studio.model.karaokeSound.usesSampleAudio = false
        if withAudio { try MadeSound.add(to: studio.job.uid, studio.model) }
        return studio
    }

    @Test("The beats of an episode are found, and the notes of its voice") func analysis() async throws {
        let studio = try studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let beats = try #require(try await model.findKaraokeBeats(of: episode, fromMs: 2_000, toMs: 24_000))
        #expect(abs(beats.bpm - 120) < 0.5 && abs(beats.snapped(20_100, withinMs: 60) - 20_100) < 25, "\(beats)")
        let notes = try await model.karaokePitch(of: episode, fromMs: 10_000, toMs: 10_900), voiced = notes.values.filter { $0 > 0 }
        #expect(voiced.count > notes.values.count / 2 && voiced.sorted()[voiced.count / 2].distance(to: 220).magnitude < 2)
        await #expect(throws: (any Error).self) { try await model.findKaraokeBeats(of: studio.next.uid, fromMs: 0, toMs: 9_000) }
    }

    @Test("Effects that follow the sound come with it in one undo step, and lines with locked text stay as they are") func lines() async throws {
        let studio = try studio(), model = studio.model, undo = studio.undo, before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[2].cueLocks = .text
        undo.beginUndoGrouping()
        model.setKaraokeAnimation(Self.animation, fill: nil, of: Set(studio.cues.map(\.uid)), undoManager: undo)
        #expect(studio.cues.map(\.karaokeRaw) == before, "It listens first")
        await model.karaokeSound.finish()
        undo.endUndoGrouping()
        #expect(studio.cues[2].karaokeRaw == before[2] && undo.undoActionName == "Karaoke Animation")
        for place in [0, 1, 3] {
            let cue = studio.cues[place], karaoke = try #require(cue.karaoke), sound = try #require(karaoke.sound)
            #expect(karaoke.animation == Self.animation && sound.startMs <= 0 && sound.endMs >= cue.endMs - cue.startMs)
            // Each line starts with its loud second.
            let loud = try #require(sound.level(fromMs: 100, toMs: 700)).loudness, quiet = try #require(sound.level(fromMs: 1_300, toMs: 1_900)).loudness
            #expect(loud > 0.8 && quiet < 0.4, "\(loud) \(quiet)")
        }
        // The export needs no audio any more.
        let script = try await studio.script(of: studio.job)
        try FileManager.default.removeItem(at: model.stageCache.stage15AudioURL(for: studio.job.uid))
        #expect(try await studio.script(of: studio.job) == script)
        undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !undo.canUndo)
        undo.redo()
        #expect(studio.cues[0].karaoke?.sound != nil)
        // Without it, the sound goes again.
        studio.step { model.setKaraokeAnimation(.none, fill: nil, of: [studio.cues[0].uid], undoManager: undo) }
        #expect(studio.cues[0].karaoke?.sound == nil)
    }

    @Test("Without any sound the lines still get the animation, and follow the example curve") func silent() async throws {
        let studio = try studio(withAudio: false), model = studio.model
        defer { studio.close() }
        studio.undo.beginUndoGrouping()
        model.setKaraokeAnimation(Self.animation, fill: nil, of: [studio.cues[0].uid], undoManager: studio.undo)
        await model.karaokeSound.finish()
        studio.undo.endUndoGrouping()
        #expect(studio.cues[0].karaoke?.animation == Self.animation && studio.cues[0].karaoke?.sound == nil)
        let one = try await studio.script(of: studio.job), two = try await studio.script(of: studio.job)
        #expect(one == two && one.contains("\\t("))
    }

    @Test("The song of the page is listened to when its animation follows the sound, and not before") func page() async throws {
        let studio = try studio(), model = studio.model
        defer { studio.close() }
        (model.karaokeJobUID, model.karaokeVideoURL) = (studio.job.uid, studio.folder.appending(path: "none.mkv"))
        model.applyKaraokeDocument(KaraokeDocument(lines: [KaraokeLine(index: 0, startMs: 10_000, endMs: 12_000, text: "きみ", romaji: "ki mi", syllables: [
            KaraokeSyllable(text: "き", romaji: "ki", durationCs: 100), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 100),
        ])]), mediaPath: nil)
        await model.karaokeSound.finish()
        #expect(model.karaokeDocument?.sound == nil)
        model.karaokeRenderConfig.animation = Self.animation
        await model.karaokeSound.finish()
        let sound = try #require(model.karaokeDocument?.sound)
        #expect(try #require(sound.level(fromMs: 10_100, toMs: 10_900)).loudness > (try #require(sound.level(fromMs: 11_200, toMs: 11_900)).loudness + 0.4))
    }
}

@Suite("19k The timing strip on screen", .serialized, .onScreen)
@MainActor
struct KaraokeTimingStripTests {
    private func event(_ page: Page, _ type: NSEvent.EventType, _ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false) throws -> KeyDown {
        KeyDown(try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: page.window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat, keyCode: code
        )))
    }

    @Test("Space is seen going down and up while someone taps, a held one once, and a text box keeps its keys otherwise") func keys() throws {
        let page = try Page(lines: 1, mode: .detailed), monitor = KaraokeTimingKeyMonitor.Host()
        defer { page.close() }
        var isRecording = false, handled: [String] = [], settled = 0
        (monitor.isActive, monitor.isRecording, monitor.willUndo) = ({ true }, { isRecording }, { settled += 1 })
        monitor.handle = { key, press in
            handled.append("\(key)\(press.isUp ? " up" : "")")
            return !press.isUp || key == .tap && isRecording
        }
        page.window.contentView?.addSubview(monitor)
        page.window.makeFirstResponder(nil)
        #expect(try !monitor.receives(event(page, .keyDown, 49, " ")), "Space belongs to the page until someone records")
        #expect(try monitor.receives(event(page, .keyDown, 17, "t")) && !monitor.receives(event(page, .keyDown, 17, "t", .command)))
        #expect(try monitor.receives(event(page, .keyDown, 124, "\u{F703}", .shift)) && monitor.receives(event(page, .keyDown, 124, "\u{F703}", isRepeat: true)))
        #expect(handled == ["record", "nudge(5)", "nudge(1)"])
        #expect(try !monitor.receives(event(page, .keyDown, 6, "z", .command)) && settled == 1, "⌘Z goes on to the menu")
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        page.window.contentView?.addSubview(text)
        page.window.makeFirstResponder(text)
        #expect(try !monitor.receives(event(page, .keyDown, 17, "t")) && !monitor.receives(event(page, .keyDown, 36, "\r")))
        (isRecording, handled) = (true, [])
        #expect(try monitor.receives(event(page, .keyDown, 49, " ")) && monitor.receives(event(page, .keyDown, 49, " ", isRepeat: true)) && monitor.receives(event(page, .keyUp, 49, " ")))
        #expect(handled == ["tap", "tap up"])
        monitor.isActive = { false }
        #expect(try !monitor.receives(event(page, .keyDown, 49, " ")))
    }

    @Test("A line of the page is tapped with the keys, and beats and notes are drawn over its sound", .timeLimit(.minutes(1))) func strip() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, player = model.karaokePreviewPlayer
        defer { page.close() }
        try MadeSound.add(to: page.cues[0].jobUID, model)
        // There is no video at that place, so only its sound is read.
        (model.sidebar, model.karaokeJobUID, model.karaokeVideoURL) = (.karaoke, page.cues[0].jobUID, FileManager.default.temporaryDirectory.appending(path: "mls-19k-none.mkv"))
        model.applyKaraokeDocument(KaraokeDocument(lines: [KaraokeLine(index: 0, startMs: 10_000, endMs: 12_000, text: "きみが", romaji: "ki mi ga", syllables: [
            KaraokeSyllable(text: "き", romaji: "ki", durationCs: 50), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 50), KaraokeSyllable(text: "が", romaji: "ga", durationCs: 100),
        ])]), mediaPath: nil)
        player.setPreviewState(videoTitle: "song.mkv", currentMs: 0, durationMs: 60_000)
        model.karaokeSound.choices = .init(showsBeats: true, showsPitch: true)
        model.karaokeBeatGrid = KaraokeBeatGrid(bpm: 120, offsetMs: 100, subdivision: 2)
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_900))
        try await page.selectKaraoke(.lines)
        try await page.wait("The strip with its syllables") { !page.buttons("Tap Timing").isEmpty && !page.buttons("Play ki").isEmpty && !page.buttons("Detect Tempo").isEmpty }
        try await page.wait("The notes") { page.describes("0 to 8 kilohertz, notes from A3 to A3") || Store.isOverridden }
        try await page.settle()
        KaraokeLibraryUITests.shoot(page.window.contentView, "timing-strip")

        func press(_ type: NSEvent.EventType, _ code: UInt16, _ characters: String) throws -> Bool {
            let press = try event(page, type, code, characters)
            return page.views(KaraokeTimingKeyMonitor.Host.self, in: page.window.contentView).contains { $0.receives(press) }
        }
        page.window.makeFirstResponder(nil)
        #expect(try press(.keyDown, 17, "t"))
        try await page.wait("It records") { page.describes("Recording, 0 of 3, Hold Space for ki") || !page.buttons("Finish Take").isEmpty }
        for (down, up) in [(10_000, 10_550), (10_600, 11_100)] {
            player.setPreviewState(videoTitle: "song.mkv", currentMs: down, durationMs: 60_000, isPlaying: true)
            #expect(try press(.keyDown, 49, " "))
            player.setPreviewState(videoTitle: "song.mkv", currentMs: up, durationMs: 60_000, isPlaying: true)
            #expect(try press(.keyUp, 49, " "))
        }
        try await page.settle()
        KaraokeLibraryUITests.shoot(page.window.contentView, "timing-take")
        #expect(model.karaokeLine(withIndex: 0)?.syllables.map(\.durationCs) == [50, 50, 100])
        #expect(try press(.keyDown, 36, "\r"))
        #expect(model.karaokeLine(withIndex: 0)?.syllables.prefix(1).map(\.durationCs) == [60] && page.window.undoManager?.undoActionName == "Tap Timing")
        try await page.wait("The strip is back") { !page.buttons("Tap Timing").isEmpty }
        await model.teardownAllPlaybackControllers()
    }

    @Test("Follow the Sound opens from Sound & Variation, and each of its choices is one undo step", .timeLimit(.minutes(1))) func editor() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, gallery = model.subReviewTools.animations.gallery
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 2_000))
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        gallery.page = .customize
        model.karaokeAnimationChoice.animation = KaraokeAnimation(beats: [.pop: KaraokeEffectAmount()])
        try await page.press("Sound & Variation") { !page.buttons("Voice Loudness").isEmpty }
        #expect(model.karaokeRenderConfig.animation.audioReactive == nil)
        try await page.press("Voice Loudness") { model.karaokeRenderConfig.animation.audioReactive == .init() }
        try await page.press("Current Settings") { !page.buttons("Effects Follow the Voice or the Beat", role: .checkBox).isEmpty }
        try await page.wait("It is on, with its sliders") {
            model.karaokeRenderConfig.animation.audioReactive == .init() && ["Follow the Sound Sensitivity", "Follow the Sound Floor", "Follow the Sound Ceiling"].allSatisfy(page.describes)
        }
        #expect(page.window.undoManager?.undoActionName == "Karaoke Animation")
        try page.adjust("Follow the Sound Sensitivity", up: false)
        try await page.wait("Weaker") { (model.karaokeRenderConfig.animation.audioReactive?.sensitivity ?? 1) < 1 }
        try await page.settle()
        KaraokeLibraryUITests.shoot(page.window.contentView, "follow-the-sound")
    }
}

import CoreMedia
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19k Timing a line with the keyboard

/// A line of the Karaoke page, or of one of its songs, and what can be done with it.
struct KaraokeStudioLine {
    let track: SyllableTrack
    /// Whether the syllables fill all of the line.
    let isTight: Bool
    /// Where the line may be.
    let room: ClosedRange<Int>
    let episode: UUID
    /// From the first line to the last one, for its beats.
    let song: ClosedRange<Int>
    let beats: KaraokeBeatGrid?
    /// Keeps new times and syllables. Each call is one `⌘Z` step.
    let keep: @MainActor (_ new: KaraokeLineTake, _ old: KaraokeLineTake, _ name: String) -> Void
    /// Keeps what was done to a divider with the mouse.
    let commit: @MainActor (_ new: CueKaraoke, _ old: CueKaraoke, _ name: String) -> Void
    let setTimes: @MainActor (Int, Int) -> Void
    let setBeats: @MainActor (KaraokeBeatGrid?, _ name: String) -> Void
    /// Shows and plays the next line, or with -1 the one before.
    let go: @MainActor (Int) -> Void

    var id: AnyHashable { track.line }
    var take: KaraokeLineTake { KaraokeLineTake(startMs: track.startMs, endMs: track.endMs, karaoke: track.karaoke) }
}

/// What the keys and buttons of one strip do. Nothing of the line changes before a take is finished or a nudge has rested, so both are one
/// `⌘Z` step each.
@MainActor
@Observable
final class KaraokeTimingSession {
    /// Slower ones keep their pitch.
    static let speeds = [0.5, 0.75, 1]
    static let preRollMs = 1_500
    static let scrollStepMs = 2_000

    private(set) var recorder: KaraokeTapRecorder?
    /// Dividers that were moved with the keyboard and are not kept yet.
    private(set) var draft: KaraokeLineTake?
    /// The chosen divider, which is also the start of the chosen syllable. The last one is the end of the line.
    private(set) var divider = 0
    /// How far the strip is from the usual place around its line.
    private(set) var scrollMs = 0
    private(set) var tempo = KaraokeTapTempo()
    var note: String?

    /// The line that `recorder` or `draft` was made from.
    @ObservationIgnored private var line: KaraokeStudioLine?
    /// Whether the taps of `tempo` are times of the video.
    @ObservationIgnored private var tapsFollowVideo = false
    @ObservationIgnored private var endMs = 0
    /// When the take started, in seconds since the Mac did.
    @ObservationIgnored private var startedAt: TimeInterval = 0

    var isRecording: Bool { recorder != nil }

    // MARK: What the strip shows

    /// The line with what is being done to it.
    func track(of line: KaraokeStudioLine, snaps: Bool) -> SyllableTrack {
        guard self.line?.id == line.id, isRecording || draft != nil else { return line.track }
        let take = recorder?.take(snappingTo: snaps ? line.beats : nil) ?? draft ?? line.take
        // While someone taps, the mouse only plays.
        return SyllableTrack(
            line: line.id, karaoke: take.karaoke, startMs: take.startMs, endMs: take.endMs, isLocked: line.track.isLocked || isRecording, canSplit: line.track.canSplit
        )
    }

    /// The syllable that is sung or chosen.
    func activeSpan(in track: SyllableTrack) -> ClosedRange<Int>? {
        let syllables = track.karaoke.syllables
        guard !syllables.isEmpty else { return nil }
        return track.span(of: min(place(in: syllables), syllables.count - 1), in: track.karaoke)
    }

    func dividerMs(in track: SyllableTrack) -> Int { track.ms(ofBoundary: min(place(in: track.karaoke.syllables), track.karaoke.syllables.count)) }

    /// While someone taps, that is the syllable that they hold or the one that comes next. A take has pauses that the line did not have.
    private func place(in syllables: [CueKaraoke.Syllable]) -> Int {
        guard let recorder else { return divider }
        let sung = syllables.indices.filter { !syllables[$0].isPause && syllables[$0].isSung }, number = recorder.taps.count - (recorder.isHolding ? 1 : 0)
        return sung.isEmpty ? 0 : sung[min(number, sung.count - 1)]
    }

    // MARK: Keys

    /// - Parameters:
    ///   - isUp: Whether the key was let go.
    ///   - ms: Where the video was when that happened.
    /// - Returns: Whether the key did something here.
    @discardableResult
    func handle(_ key: KaraokeTimingKey, isUp: Bool = false, atMs ms: Int, on line: KaraokeStudioLine, model: AppModel) -> Bool {
        guard !isUp else {
            guard key == .tap, isRecording else { return false }
            release(atMs: ms, model: model)
            return true
        }
        let player = model.karaokePreviewPlayer
        func play(_ span: ClosedRange<Int>?) {
            guard let span else { return }
            model.ensureKaraokeVideoLoaded()
            player.playRange(startMs: span.lowerBound, endMs: span.upperBound, preRollMs: 0)
        }
        let track = track(of: line, snaps: false), place = dividerMs(in: track)
        switch key {
        case .playSyllable: play(activeSpan(in: track))
        case .playLine: play(track.startMs...max(track.startMs, track.endMs))
        case .playBefore: play(max(0, place - KaraokeTimingKey.aroundMs)...place)
        case .playAfter: play(place...place + KaraokeTimingKey.aroundMs)
        case .previousSyllable: step(-1, in: track)
        case .nextSyllable: step(1, in: track)
        case .scrollLeft: scroll(-1, line)
        case .scrollRight: scroll(1, line)
        case .nudge(let cs): nudge(byCs: cs, line)
        case .commitAndAdvance, .previousLine:
            settle()
            line.go(key == .previousLine ? -1 : 1)
        case .record: record(line, model: model)
        case .tap: recorder?.press(atMs: ms)
        case .takeBack: recorder?.undoLast()
        case .finish: finish(atMs: ms, model: model)
        case .cancel: cancel(model: model)
        }
        return true
    }

    // MARK: Tap timing

    func record(_ line: KaraokeStudioLine, model: AppModel) {
        settle()
        let player = model.karaokePreviewPlayer
        guard !line.track.isLocked else { return note = "The timing of this line is locked." }
        guard let new = KaraokeTapRecorder(line.take, isTight: line.isTight, room: line.room) else { return note = "This line has no syllables to tap." }
        model.ensureKaraokeVideoLoaded()
        guard player.isFileLoaded else {
            return note = player.isLoadingMedia ? "The video is still opening. Try it again in a moment." : "Attach a video to hear what you tap to."
        }
        (recorder, self.line, note, scrollMs, divider, tempo) = (new, line, nil, 0, 0, KaraokeTapTempo())
        (endMs, startedAt) = (line.room.upperBound + 500, ProcessInfo.processInfo.systemUptime)
        player.playRange(startMs: line.track.startMs, endMs: endMs, preRollMs: Self.preRollMs)
    }

    private func release(atMs ms: Int, model: AppModel) {
        recorder?.release(atMs: ms)
        if recorder?.isComplete == true { finish(atMs: ms, model: model) }
    }

    /// Keeps what was tapped. The syllables that nobody reached stay as they were.
    func finish(atMs ms: Int, model: AppModel) {
        guard var recorder, let line else { return }
        recorder.release(atMs: ms)
        let take = recorder.take(snappingTo: model.karaokeSound.choices.snapsToBeats ? line.beats : nil)
        stop(model)
        if let take { line.keep(take, line.take, "Tap Timing") } else { note = "Nothing was tapped, so the line stays as it was." }
    }

    func cancel(model: AppModel) {
        guard isRecording else { return }
        stop(model)
        note = "The line stays as it was."
    }

    private func stop(_ model: AppModel) {
        (recorder, line) = (nil, nil)
        model.karaokePreviewPlayer.pause()
    }

    /// The video stopped. At the end of the line, that ends the take too.
    func videoStopped(model: AppModel) {
        let ms = model.karaokePreviewPlayer.currentPlayheadMs()
        guard let recorder, ms >= endMs - 300 else { return }
        // It also stops for a moment before it goes to the line, and it can come from a later place.
        if !recorder.taps.isEmpty || ProcessInfo.processInfo.systemUptime - startedAt > 1 { finish(atMs: ms, model: model) }
    }

    // MARK: Dividers

    func choose(atMs ms: Int, in track: SyllableTrack) {
        let places = track.karaoke.boundaries.map { track.startMs + $0 * 10 }
        guard !isRecording, let place = places.indices.last(where: { places[$0] <= ms }) else { return }
        divider = min(place, max(0, places.count - 2))
    }

    private func step(_ direction: Int, in track: SyllableTrack) {
        settle()
        scrollMs = 0
        let syllables = track.karaoke.syllables
        var place = min(divider, syllables.count) + direction
        // Spaces and tags of an imported line take no time.
        while syllables.indices.contains(place), syllables[place].durationCs == 0 { place += direction }
        if (0...syllables.count).contains(place) { divider = place }
    }

    private func nudge(byCs cs: Int, _ line: KaraokeStudioLine) {
        guard !line.track.isLocked else { return note = "The timing of this line is locked." }
        if let own = self.line, own.id != line.id { settle() }
        let now = draft ?? line.take
        guard let new = now.nudging(boundary: min(divider, now.karaoke.syllables.count), byCs: cs, isTight: line.isTight, room: line.room) else { return }
        if draft == nil { self.line = line }
        (draft, note) = (new, nil)
    }

    /// Keeps the moved dividers.
    func settle() {
        guard let take = draft, let line else { return }
        (draft, self.line) = (nil, nil)
        line.keep(take, line.take, "Nudge Syllable")
    }

    private func scroll(_ direction: Int, _ line: KaraokeStudioLine) { scrollMs = max(-line.track.startMs, scrollMs + direction * Self.scrollStepMs) }

    /// Another line is in the strip.
    func leave() {
        settle()
        (recorder, line, divider, scrollMs, note, tempo) = (nil, nil, 0, 0, nil, KaraokeTapTempo())
    }

    // MARK: Tap tempo

    func tapTempo(model: AppModel) {
        let player = model.karaokePreviewPlayer, follows = player.isPlaying
        if follows != tapsFollowVideo { (tapsFollowVideo, tempo) = (follows, KaraokeTapTempo()) }
        tempo.tap(atMs: follows ? Double(player.currentPlayheadMs()) : ProcessInfo.processInfo.systemUptime * 1_000)
    }

    /// The beats of the taps. Without a video that plays, only their speed counts.
    func tappedBeats(for line: KaraokeStudioLine) -> KaraokeBeatGrid? {
        guard let grid = tempo.grid else { return nil }
        guard !tapsFollowVideo else { return KaraokeBeatGrid(bpm: grid.bpm, offsetMs: grid.offsetMs, subdivision: line.beats?.subdivision ?? 1) }
        return line.beats?.with(bpm: grid.bpm, keepingMs: Double(line.track.startMs)) ?? KaraokeBeatGrid(bpm: grid.bpm, offsetMs: Double(line.track.startMs))
    }

    func settleTempo(for line: KaraokeStudioLine) {
        let grid = tappedBeats(for: line)
        tempo = KaraokeTapTempo()
        if let grid { line.setBeats(grid, "Tap Tempo") }
    }
}

extension PsychoFramePlayerController {
    /// Where the video was when a key went down, and not when the app heard of it.
    func playheadMs(atUptime seconds: TimeInterval) -> Int {
        let now = currentPlayheadMs()
        guard !isPreviewMode, isPlaying else { return now }
        let time = clock.time(atHostTime: CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)).seconds * 1_000
        return time.isFinite && abs(time - Double(now)) < 500 ? max(0, Int(time.rounded())) : now
    }
}

// MARK: - 19k New times for a line

extension AppModel {
    /// Where a line of the page may be, between the lines before and after it.
    static func karaokeRoom(of line: KaraokeLine, in document: KaraokeDocument?) -> ClosedRange<Int> {
        room(line.startMs...max(line.startMs, line.endMs), among: (document?.lines ?? []).filter { $0.index != line.index }.map { $0.startMs...max($0.startMs, $0.endMs) })
    }

    /// The same for a line of a song. Lines in another style have a place of their own.
    static func karaokeRoom(of line: ImportedKaraokeLine, in lines: [ImportedKaraokeLine]) -> ClosedRange<Int> {
        room(
            line.startMs...max(line.startMs, line.endMs),
            among: lines.filter { $0.id != line.id && $0.event.style == line.event.style }.map { $0.startMs...max($0.startMs, $0.endMs) }
        )
    }

    private static func room(_ line: ClosedRange<Int>, among others: [ClosedRange<Int>]) -> ClosedRange<Int> {
        // Nobody sings much longer than the line was thought to be.
        let reach = 2_000
        let before = others.filter { $0.lowerBound < line.lowerBound }.map(\.upperBound).max() ?? 0, after = others.filter { $0.lowerBound > line.lowerBound }.map(\.lowerBound).min() ?? .max
        let start = min(line.lowerBound, max(before, line.lowerBound - reach, 0))
        return start...max(line.upperBound, min(after, line.upperBound + reach))
    }

    /// Takes all times of a line of the page in one `⌘Z` step.
    /// - Parameter old: What the take was made from. A line that has other times by now keeps those.
    @discardableResult
    func setKaraokeTake(_ take: KaraokeLineTake, from old: KaraokeLineTake, line index: Int, name: String, undoManager: UndoManager?) -> Bool {
        guard var line = karaokeLine(withIndex: index), take != old, Self.karaokeTake(of: line) == old, take.karaoke.syllables.count == old.karaoke.syllables.count else { return false }
        (line.startMs, line.endMs) = (take.startMs, take.endMs)
        line.timingSource = .manual
        line.leadCs = take.karaoke.leadCs > 0 ? take.karaoke.leadCs : nil
        for place in line.syllables.indices { line.syllables[place].durationCs = 0 }
        for (place, syllable) in zip(line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }, take.karaoke.syllables) {
            line.syllables[place].durationCs = syllable.durationCs
        }
        replaceKaraokeLines([line], actionName: name, undoManager: undoManager)
        karaokeTimingReview.clearSuspectFlag(forKaraokeLine: index)
        return true
    }

    /// Plays the next line of the page, or with -1 the one before.
    func showKaraokeLine(_ step: Int, after index: Int) {
        let lines = (karaokeDocument?.lines ?? []).sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
        guard let place = lines.firstIndex(where: { $0.index == index }), lines.indices.contains(place + step) else { return }
        previewKaraokeLine(lines[place + step].index)
        karaokeSound.jump = .line(lines[place + step].index)
    }

    static func karaokeTake(of line: KaraokeLine) -> KaraokeLineTake { KaraokeLineTake(startMs: line.startMs, endMs: line.endMs, karaoke: syllableTrack(of: line).karaoke) }

    // MARK: The line of a strip

    /// A line of the page. Linked lines or lines with leading silence keep their bounds fixed; unlinked lines stay tight.
    func studioLine(_ line: KaraokeLine, undoManager: UndoManager?) -> KaraokeStudioLine {
        let lines = karaokeDocument?.lines ?? [], start = lines.map(\.startMs).min() ?? line.startMs, end = lines.map(\.endMs).max() ?? line.endMs, index = line.index
        let isTight = !isKaraokeLineLinked(index) && line.effectiveLeadCs == 0
        return KaraokeStudioLine(
            track: Self.syllableTrack(of: line), isTight: isTight, room: Self.karaokeRoom(of: line, in: karaokeDocument), episode: karaokeSongEpisode,
            song: start...max(start, end), beats: karaokeBeatGrid,
            keep: { [weak undoManager] in self.setKaraokeTake($0, from: $1, line: index, name: $2, undoManager: undoManager) },
            commit: { [weak undoManager] new, old, _ in self.setKaraokeLineSyllables(new, from: old, line: index, undoManager: undoManager) },
            setTimes: { [weak undoManager] in self.updateKaraokeLineTiming(index, startMs: $0, endMs: $1, undoManager: undoManager) },
            setBeats: { [weak undoManager] in self.setKaraokeBeats($0, name: $1, undoManager: undoManager) },
            go: { self.showKaraokeLine($0, after: index) }
        )
    }

    /// A lyric line of a song, with the locks that it has in Sub Review.
    func studioLine(_ line: ImportedKaraokeLine, in song: UUID, of episode: UUID, undoManager: UndoManager?) -> KaraokeStudioLine? {
        guard let block = karaokeSong(song, of: episode) else { return nil }
        let id = line.id, isLocked = songLocks(block, of: episode)[id]?.isTimingLocked == true
        return KaraokeStudioLine(
            track: SyllableTrack(line: id, karaoke: line.karaoke, startMs: line.startMs, endMs: line.endMs, isLocked: isLocked), isTight: false,
            room: Self.karaokeRoom(of: line, in: block.lines), episode: episode, song: block.startMs...max(block.startMs, block.endMs), beats: block.beatGrid,
            keep: { [weak undoManager] in self.setSongTake($0, from: $1, line: id, in: song, of: episode, name: $2, undoManager: undoManager) },
            commit: { [weak undoManager] new, old, name in
                // The line can have changed since the strip was drawn.
                guard self.karaokeSong(song, of: episode)?.lines.first(where: { $0.id == id })?.karaoke == old else { return }
                self.setSongSyllables(new, line: id, in: song, of: episode, name: name, undoManager: undoManager)
            },
            setTimes: { [weak undoManager] in self.setSongLineTimes(startMs: $0, endMs: $1, line: id, in: song, of: episode, undoManager: undoManager) },
            setBeats: { [weak undoManager] in self.setSongBeats($0, for: song, of: episode, name: $1, undoManager: undoManager) },
            go: { self.showSongLine($0, after: id, in: song, of: episode) }
        )
    }
}

// MARK: - The keys

/// The keys of `KaraokeTimingKey`, for the strip that was used last. Space has to be seen again when it is let go.
struct KaraokeTimingKeyMonitor: NSViewRepresentable {
    @Environment(AppModel.self) private var model
    let session: KaraokeTimingSession
    let line: KaraokeStudioLine

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) {
        view.isActive = { [model, id = line.id] in
            model.sidebar == .karaoke && !model.showKitGallery && !model.isTheaterQCEmbedded && [nil, id].contains(model.karaokeSound.keyLine)
        }
        view.isRecording = { [session] in session.isRecording }
        view.willUndo = { [session] in session.settle() }
        view.handle = { [model, session, line] key, press in
            session.handle(key, isUp: press.isUp, atMs: model.karaokePreviewPlayer.playheadMs(atUptime: press.uptime), on: line, model: model)
        }
    }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: KeyMonitorView {
        var isActive: @MainActor () -> Bool = { false }
        var isRecording: @MainActor () -> Bool = { false }
        var willUndo: @MainActor () -> Void = {}
        var handle: @MainActor (KaraokeTimingKey, KeyDown) -> Bool = { _, _ in false }

        override var events: NSEvent.EventTypeMask { [.keyDown, .keyUp] }

        override func consumes(_ press: KeyDown, isEditingText: Bool) -> Bool {
            guard isActive() else { return false }
            // ⌘Z takes back what is on the strip, so that is kept first.
            if press.flags == .command, press.key == "z", !press.isUp { willUndo() }
            let isRecording = isRecording()
            // Nobody types while they tap.
            guard isRecording || !isEditingText, press.flags.subtracting(.shift).isEmpty,
                  let key = KaraokeTimingKey(code: press.code, key: press.key, shift: press.flags.contains(.shift), isRecording: isRecording)
            else { return false }
            // A slider or a button in focus has these keys for itself.
            if !isRecording, [36, 76, 123, 124].contains(press.code), window?.firstResponder is NSControl { return false }
            guard press.isRepeat, !key.repeats else { return handle(key, press) }
            return true
        }
    }
}

import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19k The timing studio

/// A line of the Karaoke page on its sound, with its syllables to drag, play and tap. The keys of `KaraokeTimingKey` work while it shows.
struct KaraokeTimingStrip: View {
    @Environment(AppModel.self) private var model
    let line: KaraokeStudioLine
    @State private var session = KaraokeTimingSession()
    @State private var window: AudioWaveformWindow?
    @State private var failure: String?
    @State private var drag = SyllableDrag()
    @State private var tileDrag = SyllableDrag()

    private struct Request: Equatable {
        let startMs: Int
        let endMs: Int
        let video: URL?
        let revision: Int
        let isDry: Bool
    }

    private static let height: CGFloat = 80

    var body: some View {
        let shelf = model.karaokeSound, choices = shelf.choices, track = session.track(of: line, snaps: choices.snapsToBeats)
        let beats = choices.showsBeats ? session.tappedBeats(for: line) ?? line.beats : nil
        let actions = SyllableActions(play: play, commit: commit)
        VStack(alignment: .leading, spacing: Space.sm) {
            KaraokeTimingBar(session: session, line: line)
            KaraokeTapStatus(session: session, track: track)
            OnboardingInlineTipView(
                tip: OnboardingTips.karaokeTapTiming,
                guideChapter: .karaokeStudio
            )
            AudioWaveformStripView(
                window: window, activeStartMs: track.startMs, activeEndMs: track.endMs, playheadMs: -1, sceneCutMs: model.karaokeSceneCutMs, neighborSpans: [],
                isLoading: window == nil && failure == nil, errorMessage: failure, onSeek: seek,
                onCommitTiming: { start, end in
                    guard !track.isLocked else { return }
                    session.settle()
                    line.setTimes(start, end)
                },
                playbackController: model.karaokePreviewPlayer, stripHeight: Self.height
            )
            .overlay(alignment: .top) {
                if let window {
                    let viewport = WaveformViewport(startMs: window.windowStartMs, spanMs: window.durationMs)
                    ZStack {
                        KaraokeTimingMarks(
                            viewport: viewport, beats: beats, syllable: session.activeSpan(in: track), dividerMs: session.dividerMs(in: track), pitch: nil, ink: .primary
                        )
                        .equatable()
                        .allowsHitTesting(false)
                        SyllableOverlay(track: track, viewport: viewport, drag: drag, actions: actions, keepsLineHandles: true)
                    }
                    .frame(height: Self.height)
                }
            }
            if choices.showsSpectrogram, let window {
                KaraokeSpectrogram(
                    viewport: WaveformViewport(startMs: window.windowStartMs, spanMs: window.durationMs), track: track, episode: line.episode, beats: beats,
                    syllable: session.activeSpan(in: track), dividerMs: session.dividerMs(in: track), drag: tileDrag, actions: actions, seek: seek
                )
            }
            if choices.showsBeats { KaraokeBeatRow(session: session, line: line) }
        }
        .background { KaraokeTimingKeyMonitor(session: session, line: line) }
        .simultaneousGesture(TapGesture().onEnded { shelf.keyLine = line.id })
        .task(id: Request(
            startMs: line.track.startMs + session.scrollMs, endMs: line.track.endMs + session.scrollMs, video: model.karaokeVideoURL, revision: model.cacheRevision,
            isDry: model.karaokePipeline.showsDryStem
        )) { await load() }
        // Dividers that rest for a moment are kept, all in one step.
        .task(id: session.draft) {
            guard session.draft != nil else { return }
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            session.settle()
        }
        .task(id: session.tempo) {
            guard session.tempo.count > 0 else { return }
            do { try await Task.sleep(for: .milliseconds(1_500)) } catch { return }
            session.settleTempo(for: line)
        }
        .onChange(of: model.karaokePreviewPlayer.isPlaying) { _, isPlaying in if !isPlaying { session.videoStopped(model: model) } }
        .onChange(of: line.id, initial: true) { old, new in
            if old != new { leave() }
            shelf.keyLine = new
        }
        .onDisappear {
            leave()
            if shelf.keyLine == line.id { shelf.keyLine = nil }
        }
    }

    private func leave() {
        if session.isRecording { session.cancel(model: model) }
        session.leave()
    }

    private func play(_ span: ClosedRange<Int>) {
        session.choose(atMs: span.lowerBound, in: session.track(of: line, snaps: false))
        model.ensureKaraokeVideoLoaded()
        model.karaokePreviewPlayer.playRange(startMs: span.lowerBound, endMs: span.upperBound, preRollMs: 0)
    }

    private func seek(_ ms: Int) {
        guard !session.isRecording else { return }
        model.ensureKaraokeVideoLoaded()
        model.karaokePreviewPlayer.seek(toMs: ms)
    }

    private func commit(_ new: CueKaraoke, _ old: CueKaraoke, _ name: String) {
        session.settle()
        line.commit(new, old, name)
    }

    private func load() async {
        failure = nil
        let start = max(0, line.track.startMs + session.scrollMs), end = max(start + 1, line.track.endMs + session.scrollMs)
        guard !Store.isOverridden else {
            let range = AudioWaveformExtractor.computeWindowRange(cueStartMs: start, cueEndMs: end, mediaDurationMs: nil)
            window = AudioWaveformWindow.syntheticPreview(windowStartMs: range.startMs, windowEndMs: range.endMs)
            return
        }
        guard model.karaokeVideoURL != nil else {
            (window, failure) = (nil, "Attach a video to see the sound of this line")
            return
        }
        let sound = if let job = model.karaokeJobUID { await model.shownSound(of: job) } else { model.karaokePCMSource }
        do {
            let loaded = try await model.karaokeSound.windows.loadWindow(
                cachedWavURL: sound.cachedWavURL, videoURL: sound.videoURL, audioTrackIndex: sound.audioTrackIndex, ffmpegPath: sound.ffmpegPath,
                cueStartMs: start, cueEndMs: end
            )
            if !Task.isCancelled { window = loaded }
        } catch {
            if !Task.isCancelled { (window, failure) = (nil, error.localizedDescription) }
        }
    }
}

// MARK: - The controls

private struct KaraokeTimingBar: View {
    @Environment(AppModel.self) private var model
    let session: KaraokeTimingSession
    let line: KaraokeStudioLine

    var body: some View {
        let shelf = model.karaokeSound, player = model.karaokePreviewPlayer, isRecording = session.isRecording
        WrappingRow(spacing: Space.sm) {
            Button(isRecording ? "Finish Take" : "Tap Timing", systemImage: isRecording ? "stop.fill" : "record.circle") {
                // A text box in focus would take the space bar.
                NSApp.keyWindow?.makeFirstResponder(nil)
                shelf.keyLine = line.id
                if isRecording { session.finish(atMs: player.currentPlayheadMs(), model: model) } else { session.record(line, model: model) }
            }
            .disabled(line.track.isLocked || model.karaokeVideoURL == nil && !player.isFileLoaded)
            .help(
                line.track.isLocked ? "The timing of this line is locked" : isRecording ? "Keep what was tapped (Return)"
                    : "Play the line and hold Space while each syllable is sung (T). The whole take is one ⌘Z step"
            )
            if isRecording {
                Button("Cancel") { session.cancel(model: model) }
                    .help("Leave the line as it was (Esc)")
            }
            AdaptiveOptionPicker(
                "Speed", options: KaraokeTimingSession.speeds,
                selection: Binding(get: { KaraokeTimingSession.speeds.contains(player.playbackSpeed) ? player.playbackSpeed : 1 }, set: { player.setSpeed($0) }),
                help: "Slow the song down. Voices keep their pitch, and the times stay right"
            ) { PsychoFramePlayerController.speedTitle($0) }
            .fixedSize()
            view("Spectrogram", "waveform.path.ecg.rectangle", help: "Show the frequencies of the sound", \.showsSpectrogram)
            view("Beats", "metronome", help: "Show the beats of the song, find its tempo or tap it", \.showsBeats)
            Toggle("Pitch", systemImage: "music.note", isOn: Binding(
                get: { shelf.choices.showsPitch && shelf.choices.showsSpectrogram },
                set: { isOn in
                    shelf.choices.showsPitch = isOn
                    if isOn { shelf.choices.showsSpectrogram = true }
                }
            ))
            .toggleStyle(.button)
            .help("Draw the notes of the voice over the spectrogram. Dry vocals give the best curve")
            InfoPopoverButton(title: "Keys for Timing", message: Self.keys)
        }
        .controlSize(.small)
    }

    private func view(_ title: String, _ symbol: String, help: String, _ path: WritableKeyPath<KaraokeSoundShelf.Choices, Bool>) -> some View {
        let shelf = model.karaokeSound
        return Toggle(title, systemImage: symbol, isOn: Binding(get: { shelf.choices[keyPath: path] }, set: { shelf.choices[keyPath: path] = $0 }))
            .toggleStyle(.button)
            .help(help)
    }

    private static let keys = """
    T starts a take. Hold Space while a syllable is sung, or tap it to let it last until the next one. Delete takes the last syllable back, Return keeps the take and Esc drops it.

    S plays the syllable, R the line, Q and W the 300 ms before and after the divider. Z and X choose a syllable. ← and → move its divider by 10 ms, with Shift by 50 ms.

    G or Return goes on with the next line, ⇧G with the one before. A and F scroll the sound.
    """
}

/// What to do next, always in one line, so the strips below stay in place.
private struct KaraokeTapStatus: View {
    let session: KaraokeTimingSession
    let track: SyllableTrack

    var body: some View {
        HStack(spacing: Space.sm) {
            if let recorder = session.recorder {
                Image(systemName: "record.circle.fill")
                    .foregroundStyle(Surface.danger)
                    .accessibilityLabel("Recording")
                Text(verbatim: "\(recorder.taps.count) of \(recorder.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let current = recorder.current {
                    Text(words(recorder.line.karaoke.syllables[current].text))
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.accentText)
                }
                if let next = recorder.next {
                    Text(verbatim: "\(recorder.isHolding ? "then" : "Hold Space for") \(words(recorder.line.karaoke.syllables[next].text))")
                }
            } else {
                Text(session.note ?? (track.isLocked ? "The timing of this line is locked. Its syllables can still be played." : "Press T, then hold Space while each syllable is sung."))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func words(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces) }
}

/// The tempo of the song, and what the grid does.
private struct KaraokeBeatRow: View {
    @Environment(AppModel.self) private var model
    let session: KaraokeTimingSession
    let line: KaraokeStudioLine
    @State private var isListening = false
    @State private var note: String?

    var body: some View {
        let shelf = model.karaokeSound, beats = line.beats, shown = session.tappedBeats(for: line) ?? beats
        WrappingRow(spacing: Space.sm) {
            Button("Detect Tempo", systemImage: "waveform.badge.magnifyingglass") { isListening = true }
                .disabled(isListening)
                .help("Listen to the song on this Mac and find its beats (undo with ⌘Z)")
            Button("Tap Tempo", systemImage: "hand.tap") { session.tapTempo(model: model) }
                .help("Click on every beat, three times or more. While the video plays, the grid lands on your clicks")
            HStack(spacing: Space.xs) {
                KaraokeDraftField(
                    title: "BPM", text: shown.map { $0.bpm.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US"))) } ?? "",
                    help: "Beats per minute, from 40 to 240"
                ) { text in
                    guard let bpm = Double(text.replacingOccurrences(of: ",", with: ".")), KaraokeBeatGrid.bpmRange.contains(bpm) else { return }
                    line.setBeats(beats?.with(bpm: bpm, keepingMs: start) ?? KaraokeBeatGrid(bpm: bpm, offsetMs: start), "Song Tempo")
                }
                .frame(width: Space.section * 2)
                Text("BPM")
                    .foregroundStyle(.secondary)
            }
            if let beats {
                change("½×", "Half the tempo, for a grid with twice too many beats", beats.bpm / 2 >= KaraokeBeatGrid.bpmRange.lowerBound ? beats.with(bpm: beats.bpm / 2, keepingMs: start) : nil)
                change("2×", "Twice the tempo, for a grid with every other beat missing", beats.bpm * 2 <= KaraokeBeatGrid.bpmRange.upperBound ? beats.with(bpm: beats.bpm * 2, keepingMs: start) : nil)
                change("−10 ms", "Move all beats 10 ms earlier", beats.moved(byMs: -10), "Move Beats")
                change("+10 ms", "Move all beats 10 ms later", beats.moved(byMs: 10), "Move Beats")
                Button("Beat Here") { line.setBeats(KaraokeBeatGrid(bpm: beats.bpm, offsetMs: Double(model.karaokePreviewPlayer.currentPlayheadMs()), subdivision: beats.subdivision), "Move Beats") }
                    .help("Put a beat where the video is now")
                AdaptiveOptionPicker(
                    "Lines", options: KaraokeBeatGrid.subdivisions,
                    selection: Binding(get: { beats.subdivision }, set: { value in
                        var beats = beats
                        beats.subdivision = value
                        line.setBeats(beats, "Beat Lines")
                    }), help: "What the thin lines between the beats are"
                ) { ["Beats", "Eighths", "Triplets", "Sixteenths"][min(max($0, 1), 4) - 1] }
                .fixedSize()
                Toggle("Snap Taps to Beats", isOn: Binding(get: { shelf.choices.snapsToBeats }, set: { shelf.choices.snapsToBeats = $0 }))
                    .toggleStyle(.checkbox)
                    .help("A syllable that you tap within \(Int(KaraokeTapRecorder.snapMs)) ms of a line starts on that line")
                Button("Remove Beats") { line.setBeats(nil, "Remove Beats") }
                    .help("Take the beats of this song away (undo with ⌘Z)")
            }
            if isListening {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Finding the tempo")
            } else if session.tempo.count > 0 {
                Text(session.tempo.count < 3 ? "Keep tapping…" : "\(session.tempo.count) taps")
                    .foregroundStyle(.secondary)
            } else if let note {
                Text(note)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .controlSize(.small)
        .task(id: isListening) {
            guard isListening else { return }
            await detect()
            if !Task.isCancelled { isListening = false }
        }
    }

    private var start: Double { Double(line.track.startMs) }

    private func change(_ title: String, _ help: String, _ grid: KaraokeBeatGrid?, _ name: String = "Song Tempo") -> some View {
        Button(title) { if let grid { line.setBeats(grid, name) } }
            .disabled(grid == nil)
            .help(help)
    }

    private func detect() async {
        note = nil
        do {
            var found = try await model.findKaraokeBeats(of: line.episode, fromMs: line.song.lowerBound, toMs: line.song.upperBound)
            guard !Task.isCancelled else { return }
            found?.subdivision = line.beats?.subdivision ?? 1
            if let found { line.setBeats(found, "Detect Tempo") } else { note = "No steady beat found. Use Tap Tempo." }
        } catch {
            if !Task.isCancelled { note = error.localizedDescription }
        }
    }
}

// MARK: - The spectrogram

/// The frequencies of the line with its syllables, and the notes of the voice on top.
private struct KaraokeSpectrogram: View {
    @Environment(AppModel.self) private var model
    let viewport: WaveformViewport
    let track: SyllableTrack
    let episode: UUID
    let beats: KaraokeBeatGrid?
    let syllable: ClosedRange<Int>?
    let dividerMs: Int
    let drag: SyllableDrag
    let actions: SyllableActions
    let seek: @MainActor (Int) -> Void
    @State private var shown: (viewport: WaveformViewport, tiles: [SpectrogramTimeTile])?
    @State private var failure: String?
    @State private var pitch: KaraokePitchContour?

    private struct Request: Equatable {
        let viewport: WaveformViewport
        let video: URL?
        let revision: Int
        /// The voice alone, or whether the notes are wanted.
        let isOn: Bool
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous), showsPitch = model.karaokeSound.choices.showsPitch
        ZStack {
            Surface.videoCanvas
            if let shown {
                picture(shown.viewport, shown.tiles, notes: showsPitch ? pitch : nil)
            } else if let failure {
                Label(failure, systemImage: "waveform.slash")
                    .font(.caption)
                    .foregroundStyle(KitInk.scrimText)
                    .lineLimit(1)
                    .padding(.horizontal, Space.sm)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .environment(\.colorScheme, .dark)
                    .accessibilityLabel("Computing the spectrogram")
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: LayoutMetric.spectrogramHeight)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Surface.hairline, lineWidth: 1).allowsHitTesting(false) }
        .task(id: Request(viewport: viewport, video: model.karaokeVideoURL, revision: model.cacheRevision, isOn: model.karaokePipeline.showsDryStem)) { await loadTiles() }
        .task(id: Request(viewport: viewport, video: model.karaokeVideoURL, revision: model.cacheRevision, isOn: showsPitch)) {
            guard showsPitch else { return }
            let found = try? await model.karaokePitch(of: episode, fromMs: viewport.startMs, toMs: viewport.endMs)
            if !Task.isCancelled { pitch = found }
        }
    }

    private func picture(_ view: WaveformViewport, _ tiles: [SpectrogramTimeTile], notes: KaraokePitchContour?) -> some View {
        let player = model.karaokePreviewPlayer, range = notes?.range
        return SpectrogramPicture(
            viewport: view, tiles: tiles, line: track.startMs...max(track.startMs, track.endMs), neighbors: [],
            sceneCutMs: model.karaokeSceneCutMs.filter { $0 > view.startMs && $0 < view.endMs }
        )
        .equatable()
        .overlay {
            KaraokeTimingMarks(viewport: view, beats: beats, syllable: syllable, dividerMs: dividerMs, pitch: notes, ink: KitInk.scrimText)
                .equatable()
                .allowsHitTesting(false)
        }
        .overlay {
            WaveformPlayhead(clock: player.clock, isPreviewMode: player.isPreviewMode || !player.isFileLoaded, fallback: -1, start: view.startMs, end: view.endMs)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) { SpectrogramScale().allowsHitTesting(false) }
        .overlay(alignment: .bottomTrailing) {
            if let range {
                Text(verbatim: "\(Self.name(range.lowerBound)) – \(Self.name(range.upperBound))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(KitInk.scrimText)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(KitInk.scrim, in: Capsule())
                    .padding(Space.xs)
                    .allowsHitTesting(false)
            }
        }
        .overlay { SpectrogramPointer(viewport: view, seek: seek) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Spectrogram")
        .accessibilityValue("0 to 8 kilohertz" + (range.map { ", notes from \(Self.name($0.lowerBound)) to \(Self.name($0.upperBound))" } ?? ""))
        .overlay {
            SyllableOverlay(track: track, viewport: view, drag: drag, actions: actions, showsLane: false)
                // The picture is dark in every appearance.
                .environment(\.colorScheme, .dark)
        }
    }

    /// - Parameter note: In semitones, with 69 for A4.
    private static func name(_ note: Double) -> String { KaraokePitchContour.name(440 * pow(2, (note - 69) / 12)) }

    private func loadTiles() async {
        failure = nil
        let store = model.subReviewTools.tiles, view = viewport
        do {
            let tiles: [SpectrogramTimeTile]
            if Store.isOverridden {
                tiles = try await store.tiles(for: view, identity: "synthetic") { AudioWaveformDetailWindow.syntheticPreview(startMs: $0, endMs: $1).samples }
            } else {
                let source = if let job = model.karaokeJobUID { await model.shownSound(of: job) } else { model.karaokePCMSource }
                try Task.checkCancellation()
                tiles = try await store.tiles(for: view, source: source, revision: model.cacheRevision)
            }
            try Task.checkCancellation()
            shown = (view, tiles)
        } catch {
            guard !Task.isCancelled else { return }
            (shown, failure) = (nil, error.localizedDescription)
        }
    }
}

/// The beats, the chosen syllable and the notes. Nothing of it follows the video, so it is drawn only when one of them changes.
private struct KaraokeTimingMarks: View, Equatable {
    let viewport: WaveformViewport
    let beats: KaraokeBeatGrid?
    let syllable: ClosedRange<Int>?
    let dividerMs: Int
    let pitch: KaraokePitchContour?
    let ink: Color

    var body: some View {
        Canvas { context, size in
            func x(_ ms: Double) -> CGFloat { viewport.x(forMs: Int(ms.rounded()), width: size.width) }
            func bar(_ ms: Double, _ width: CGFloat) -> Path { Path(CGRect(x: (x(ms) - width / 2).rounded(), y: 0, width: width, height: size.height)) }
            if let syllable {
                let start = x(Double(syllable.lowerBound))
                context.fill(Path(CGRect(x: start, y: 0, width: max(1, x(Double(syllable.upperBound)) - start), height: size.height)), with: .color(Palette.accent.opacity(0.2)))
            }
            for line in beats?.lines(fromMs: Double(viewport.startMs), toMs: Double(viewport.endMs)) ?? [] {
                context.fill(bar(line.ms, 1), with: .color(ink.opacity(line.isBeat ? 0.5 : 0.2)))
            }
            if viewport.contains(dividerMs) { context.fill(bar(Double(dividerMs), 2), with: .color(Palette.accent)) }
            if let pitch, let range = pitch.range { draw(pitch, range, context, size) }
        }
        .accessibilityHidden(true)
    }

    /// One octave at least, so a steady note stays a steady line.
    private func draw(_ pitch: KaraokePitchContour, _ range: ClosedRange<Double>, _ context: GraphicsContext, _ size: CGSize) {
        let middle = (range.lowerBound + range.upperBound) / 2, half = max(6, (range.upperBound - range.lowerBound) / 2 + 1), height = size.height - 2 * Space.sm
        var curve = Path()
        for run in pitch.runs {
            for (place, step) in run.enumerated() {
                let note = KaraokePitchContour.note(Double(pitch.values[step]))
                let point = CGPoint(
                    x: viewport.x(forMs: pitch.startMs + step * KaraokePitchContour.stepMs, width: size.width),
                    y: Space.sm + height * (1 - (note - middle + half) / (2 * half))
                )
                if place == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
            }
        }
        context.stroke(curve, with: .color(KitInk.scrim), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        context.stroke(curve, with: .color(ink.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)) // grid: ok Canvas stroke weight, not spacing
    }
}

import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 19g The stage without a video

/// What moves on the dark backdrop.
nonisolated enum KaraokeBackdropScene: Equatable, Sendable {
    /// A line of an episode whose video is missing.
    case line(LineSubtitle)
    /// `Ka-ra-o-ke`, for a page without a song.
    case sample(KaraokePreviewSample)
    /// 20n-QA2: a line of the Karaoke page, with the ones beside it so a handoff has its partner.
    case song(KaraokeSongLoop)
}

/// 20n-QA2: one line of the song on the Karaoke page, in the design of the page.
nonisolated struct KaraokeSongLoop: Equatable, Sendable {
    let line: KaraokeLine
    let neighbors: [KaraokeLine]
    let sound: KaraokeSoundEnvelope?
    var config: KaraokeRenderConfig

    /// Nil without a line that has something to sing.
    init?(document: KaraokeDocument?, selected: Int?, config: KaraokeRenderConfig) {
        guard let document, let place = document.lines.firstIndex(where: { $0.index == selected }) ?? document.lines.indices.first else { return nil }
        let line = document.lines[place], around = [place - 1, place + 1].filter(document.lines.indices.contains)
        guard !line.syllables.isEmpty else { return nil }
        (self.line, neighbors, sound) = (line, around.map { document.lines[$0] }, document.sound)
        var config = config
        // Romaji and Japanese are far apart in the picture, and the loop looks at the design from close up. The video shows both.
        if config.showRomaji, !line.romaji.trimmingCharacters(in: .whitespaces).isEmpty { config.showJapanese = false }
        config.showTranslation = false
        self.config = config
    }

    /// When the line can be seen, with its lead-in and lead-out.
    var times: ClosedRange<Int> {
        let leads = config.animation.shownLeads(startMs: line.startMs)
        return line.startMs - leads.inMs...max(line.startMs + 100, line.endMs + leads.outMs)
    }

    func script() -> String {
        var config = config
        config.applyMeasuredAdvanceRatios()
        var document = KaraokeDocument(lines: (neighbors + [line]).sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) })
        document.sound = sound
        return KaraokeEngine.script(document, config: config)
    }

    /// 21f: static resting script for `line` alone (no animation or scene graphics), used to frame the full line cleanly.
    func restingScript() -> String {
        var config = config
        config.applyMeasuredAdvanceRatios()
        return KaraokeEngine.restingScript(for: line, neighbors: neighbors, config: config)
    }
}

/// The pictures of a scene, drawn by libass as the video would show them. A picture holds only the part that has something on it.
nonisolated struct KaraokeBackdropFilm: Sendable {
    struct Frame: Sendable {
        let image: CGImage?
        /// Of the whole picture, from 0 to 1.
        let place: CGRect
    }

    /// 20n-QA2: how many pictures there are, and how large they are.
    struct Quality: Equatable, Sendable {
        var maxFrames: Int
        var shortestFrameMs: Int
        /// Pixels of the whole picture.
        var width: Int

        /// Twenty pictures a second for four seconds, in twice the size of the stage. A longer line has as many, further apart.
        static let stage = Self(maxFrames: 80, shortestFrameMs: 50, width: 768)
        /// The first look at a change, which is there in a moment.
        static let draft = Self(maxFrames: 40, shortestFrameMs: 66, width: 960)
        /// Thirty pictures a second for five seconds, from close up.
        static let sharp = Self(maxFrames: 150, shortestFrameMs: 33, width: 1_920)

        /// The sharpest one whose pictures together stay small in memory. A scene as wide as the video needs many times what a word does.
        static func sharp(after draft: KaraokeBackdropFilm) -> Self {
            var quality = sharp
            let count = Double(min(quality.maxFrames, max(1, draft.durationMs / quality.shortestFrameMs)))
            let drawn = draft.frames.reduce(0.0) { $0 + Double(($1.image?.bytesPerRow ?? 0) * ($1.image?.height ?? 0)) } / Double(max(1, draft.frames.count))
            let scale = (maxBytes / max(1, drawn * count)).squareRoot()
            quality.width = min(quality.width, max(Self.draft.width, Int(Double(Self.draft.width) * scale) / 16 * 16))
            return quality
        }

        private static let maxBytes = 96.0 * 1_024 * 1_024
    }

    let frames: [Frame]
    let frameMs: Int
    var filmStartMs = 0

    /// Samples are centered in each interval. Hold the edge frames outside the song, never wrap.
    func playbackPlace(atMs ms: Int) -> Int {
        min(max(0, frames.count - 1), max(0, ms - filmStartMs) / max(1, frameMs))
    }
    /// 20n-QA2: the part of the picture that the loop of the Karaoke page looks at, from 0 to 1.
    var focus = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Width divided by height of the whole picture.
    var aspectRatio = 16.0 / 9

    var durationMs: Int { frames.count * frameMs }

    /// The picture at a moment, which only depends on the clock. A film that takes the place of another one goes on where that one was.
    func place(atMs ms: Int) -> Int { max(0, ms) % max(1, durationMs) / max(1, frameMs) }

    /// In the middle, where the line is fully there.
    var restPlace: Int { frames.count / 2 }

    /// Nil when there is nothing to show.
    @concurrent
    static func film(_ scene: KaraokeBackdropScene, quality: Quality = .stage) async throws -> Self? {
        let script: String, startMs: Int, durationMs: Int, shape: CGSize
        switch scene {
        case .line(let line):
            guard let text = await line.script() else { return nil }
            let times = line.shownTimes
            (script, startMs, durationMs) = (text, times.lowerBound, max(100, times.upperBound - times.lowerBound))
            shape = CGSize(width: max(1, line.options.videoWidth), height: max(1, line.options.videoHeight))
        case .sample(let sample):
            (script, startMs, durationMs) = (sample.script, 0, KaraokePreviewSample.durationMs)
            shape = CGSize(width: KaraokePreviewSample.videoWidth, height: KaraokePreviewSample.videoHeight)
        case .song(let loop):
            let times = loop.times
            (script, startMs, durationMs) = (loop.script(), times.lowerBound, times.upperBound - times.lowerBound)
            shape = CGSize(width: max(1, loop.config.videoWidth), height: max(1, loop.config.videoHeight))
        }
        try Task.checkCancellation()
        let frameMs = max(quality.shortestFrameMs, durationMs / quality.maxFrames), count = max(1, durationMs / frameMs), width = quality.width
        let size = VideoSize(width: width, height: min(width, Int((Double(width) * shape.height / shape.width).rounded())))
        let request = ASSBitmapRasterizationRequest(
            script: .string(script), canvasSize: size, times: .seconds((0..<count).map { (Double(startMs) + (Double($0) + 0.5) * Double(frameMs)) / 1_000 }),
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var frames: [Frame] = []
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            try Task.checkCancellation()
            let place = frame.placementRect
            frames.append(Frame(image: KaraokePreviewThumbnailCache.image(of: frame), place: CGRect(
                x: place.minX / CGFloat(size.width), y: place.minY / CGFloat(size.height), width: place.width / CGFloat(size.width),
                height: place.height / CGFloat(size.height)
            )))
        }
        guard !frames.isEmpty else { return nil }
        var restingPlace: CGRect?
        if case .song(let loop) = scene {
            restingPlace = try await Self.restingPlace(of: loop, canvasSize: size)
        }
        var film = Self(frames: frames, frameMs: frameMs, filmStartMs: startMs, aspectRatio: shape.width / shape.height)
        film.focus = film.focus(of: scene, resting: restingPlace)
        return film
    }

    /// 21f: rasterizes one static frame of the line at rest so framing covers the full line regardless of departing/arriving effects or wide scenes.
    @concurrent
    private static func restingPlace(of loop: KaraokeSongLoop, canvasSize size: VideoSize) async throws -> CGRect? {
        try Task.checkCancellation()
        let midSeconds = Double(loop.line.startMs + max(loop.line.endMs, loop.line.startMs + 10)) / 2_000
        let request = ASSBitmapRasterizationRequest(
            script: .string(loop.restingScript()),
            canvasSize: size,
            times: .seconds([midSeconds]),
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            try Task.checkCancellation()
            let place = frame.placementRect
            guard !place.isEmpty else { return nil }
            return CGRect(
                x: place.minX / CGFloat(size.width),
                y: place.minY / CGFloat(size.height),
                width: place.width / CGFloat(size.width),
                height: place.height / CGFloat(size.height)
            )
        }
        return nil
    }

    /// A word of the app is always in the same place, so the loop never jumps when an effect is wider than another one. A line of the
    /// song is framed around its full resting box so departing/arriving effects never clip it and wide scenes never shrink the letters.
    private func focus(of scene: KaraokeBackdropScene, resting: CGRect?) -> CGRect {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        switch scene {
        case .line: return whole
        case .sample:
            // 21f: keep sample framing steady (never widen for Rising Gauge or Line Scenes); wide scene graphics extend cleanly past preview edges.
            let width = 0.375
            return CGRect(x: 0.5 - width / 2, y: 0.5 - width / 2, width: width, height: width)
        case .song(let loop):
            let text: CGRect
            if let resting, !resting.isEmpty {
                text = resting
            } else if !loop.config.animation.isStaged {
                let union = frames.reduce(CGRect.null) { box, frame in
                    frame.place.isEmpty ? box : box.union(frame.place)
                }
                guard !union.isNull, !union.isEmpty else { return whole }
                text = union
            } else {
                return whole
            }
            // The size goes in steps, so a glow that is a little wider moves nothing. The middle has finer ones, or the text sits beside it.
            let width = min(1, max(0.35, (text.width * 1.2 * 20).rounded(.up) / 20)), height = min(1, max(0.2, (text.height * 1.6 * 20).rounded(.up) / 20))
            let x = (text.midX * 100).rounded() / 100, y = (text.midY * 100).rounded() / 100
            return CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height).union(text)
        }
    }

    /// Where a picture goes in a view of this size: all of `focus` is in sight, and as much around it as there is room for.
    func rect(of place: CGRect, in size: CGSize) -> CGRect {
        let whole = CGSize(width: aspectRatio, height: 1)
        let scale = min(size.width / max(0.01, focus.width * whole.width), size.height / max(0.01, focus.height * whole.height))
        let width = whole.width * scale, height = whole.height * scale
        // The middle of the focus is in the middle of the view. The backdrop is one color, so nothing shows where the picture ends.
        let x = size.width / 2 - focus.midX * width, y = size.height / 2 - focus.midY * height
        return CGRect(x: x + place.minX * width, y: y + place.minY * height, width: place.width * width, height: place.height * height)
    }
}

/// Plays a scene over and over on a dark backdrop. There is no sound, and no player to close.
struct KaraokeBackdropStage: View {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    let scene: KaraokeBackdropScene
    var size: CGSize?
    /// Beside the button.
    var note = "No video, so the line plays on a dark backdrop."
    @State private var film: KaraokeBackdropFilm?
    @State private var place = 0
    @State private var isStopped: Bool?
    @State private var problem: String?

    private var isPlaying: Bool { !(isStopped ?? reducesMotion) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ZStack {
                Surface.videoCanvas
                if let film, film.frames.indices.contains(place) {
                    let frame = film.frames[place]
                    Canvas { context, size in
                        guard let image = frame.image else { return }
                        context.draw(Image(decorative: image, scale: 1), in: CGRect(
                            x: frame.place.minX * size.width, y: frame.place.minY * size.height, width: frame.place.width * size.width,
                            height: frame.place.height * size.height
                        ))
                    }
                } else if let problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(KitInk.scrimText)
                        .padding(Space.lg)
                }
            }
            .aspectRatio(CGSize(width: 16, height: 9), contentMode: .fit) // grid: ok 16:9 aspect ratio, not layout spacing
            .frame(width: size?.width, height: size?.height)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Karaoke preview on a dark backdrop")
            HStack(spacing: Space.sm) {
                Button(isPlaying ? "Pause Preview" : "Play Preview", systemImage: isPlaying ? "pause.fill" : "play.fill") { isStopped = isPlaying }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(film == nil)
                    .help(isPlaying ? "Stop the preview" : "Play the preview over and over")
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(height: Space.xxl)
        }
        .task(id: scene) { await draw() }
        .task(id: [isPlaying, film != nil]) { await play() }
    }

    private func draw() async {
        // A slider or a color that someone drags is drawn once it rests for a moment.
        if film != nil { do { try await Task.sleep(for: .milliseconds(120)) } catch { return } }
        do {
            let film = try await KaraokeBackdropFilm.film(scene)
            guard !Task.isCancelled else { return }
            (self.film, place, problem) = (film, 0, film == nil ? "This line has no text to show." : nil)
        } catch {
            guard !Task.isCancelled else { return }
            (film, problem) = (nil, error.localizedDescription)
        }
    }

    private func play() async {
        while isPlaying, let film, !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(film.frameMs)) } catch { return }
            place = (place + 1) % film.frames.count
        }
    }
}

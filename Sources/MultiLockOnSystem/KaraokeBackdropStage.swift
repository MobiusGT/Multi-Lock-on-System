import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Synchronization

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
    /// 22a: empty when nothing in the design reaches over to another line, so libass draws up to three times fewer events.
    let neighbors: [KaraokeLine]
    let sound: KaraokeSoundEnvelope?
    var config: KaraokeRenderConfig

    /// Nil without a line that has something to sing.
    init?(document: KaraokeDocument?, selected: Int?, config: KaraokeRenderConfig) {
        guard let document, let place = document.lines.firstIndex(where: { $0.index == selected }) ?? document.lines.indices.first else { return nil }
        let reachesOver = config.animation.choreography != nil || config.animation.isStaged
        let line = document.lines[place], around = reachesOver ? [place - 1, place + 1].filter(document.lines.indices.contains) : []
        guard !line.syllables.isEmpty else { return nil }
        (self.line, neighbors, sound) = (line, around.map { document.lines[$0] }, document.sound)
        var config = config
        // Romaji and Japanese are far apart in the picture, and the loop looks at the design from close up. The video shows both.
        if config.showRomaji, !line.romaji.trimmingCharacters(in: .whitespaces).isEmpty { config.showJapanese = false }
        config.showTranslation = false
        self.config = config
    }

    /// 22a: the next line with something to sing, which the video reaches after this one.
    static func next(after line: Int?, in document: KaraokeDocument?) -> Int? {
        guard let document, let place = document.lines.firstIndex(where: { $0.index == line }) ?? document.lines.indices.first else { return nil }
        return document.lines[(place + 1)...].first { !$0.syllables.isEmpty }?.index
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
    /// 22a: always in the same colors, which move nothing, so other colors find the place that is known.
    func restingScript() -> String {
        var config = config
        let plain = KaraokeRenderConfig()
        (config.highlightColorHex, config.baseColorHex, config.outlineColorHex, config.title) = (plain.highlightColorHex, plain.baseColorHex, plain.outlineColorHex, plain.title)
        if !config.glowColorHex.isEmpty { config.glowColorHex = plain.baseColorHex }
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
        /// The first look at a change, which is there in a moment. 22a: fewer and smaller pictures, which take half as long.
        static let draft = Self(maxFrames: 32, shortestFrameMs: 66, width: 768)
        /// Thirty pictures a second for five seconds, from close up.
        static let sharp = Self(maxFrames: 150, shortestFrameMs: 33, width: 1_920)

        /// The sharpest one whose pictures together stay small in memory. A scene as wide as the video needs many times what a word does.
        /// 22a: and no sharper than the view can show. Without a width of the view, or while someone zooms in, it is as sharp as it gets.
        static func sharp(after film: KaraokeBackdropFilm, viewportPixelWidth: Int? = nil) -> Self {
            var quality = sharp
            let count = Double(min(quality.maxFrames, max(1, film.durationMs / quality.shortestFrameMs)))
            let drawn = Double(film.bytes) / Double(max(1, film.frames.count))
            let scale = (maxBytes / max(1, drawn * count)).squareRoot()
            quality.width = min(ceiling(for: film, viewportPixelWidth: viewportPixelWidth), max(smallestSharpWidth, Int(Double(film.width) * scale) / 16 * 16))
            return quality
        }

        /// 22a: the width at which a pixel of the film is one of the screen, in steps of 16.
        static func ceiling(for film: KaraokeBackdropFilm, viewportPixelWidth: Int?) -> Int {
            guard let viewportPixelWidth, viewportPixelWidth > 0 else { return sharp.width }
            let width = Double(viewportPixelWidth) / max(0.35, Double(film.focus.width))
            return min(sharp.width, max(draft.width, Int((width / 16).rounded(.up)) * 16))
        }

        private static let maxBytes = 96.0 * 1_024 * 1_024
        /// Also of a scene that takes more memory.
        private static let smallestSharpWidth = 960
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
    /// 22a: pixels of the whole picture.
    var width = Quality.draft.width

    /// 22a: what the pictures take in memory.
    var bytes: Int { frames.reduce(0) { $0 + ($1.image.map { $0.bytesPerRow * $0.height } ?? 0) } }

    var durationMs: Int { frames.count * frameMs }

    /// The picture at a moment, which only depends on the clock. A film that takes the place of another one goes on where that one was.
    func place(atMs ms: Int) -> Int { max(0, ms) % max(1, durationMs) / max(1, frameMs) }

    /// In the middle, where the line is fully there.
    var restPlace: Int { frames.count / 2 }

    /// Nil when there is nothing to show.
    /// - Parameter knownFocus: 22a: the one of a film of the same scene, which then is not looked for again.
    @concurrent
    static func film(_ scene: KaraokeBackdropScene, quality: Quality = .stage, knownFocus: CGRect? = nil) async throws -> Self? {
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
        // 22a: first, because it also asks for the fonts of the line.
        var resting: CGRect?
        if case .song(let loop) = scene, knownFocus == nil { resting = try await restingPlace(of: loop, canvasSize: size, aspectRatio: shape.width / shape.height) }
        let frames = try await frames(of: script, canvasSize: size, seconds: (0..<count).map { (Double(startMs) + (Double($0) + 0.5) * Double(frameMs)) / 1_000 })
        guard !frames.isEmpty else { return nil }
        var film = Self(frames: frames, frameMs: frameMs, filmStartMs: startMs, aspectRatio: shape.width / shape.height, width: width)
        film.focus = knownFocus ?? film.focus(of: scene, resting: resting)
        return film
    }

    // MARK: 22a Several pictures at once

    /// How many parts of a film are drawn side by side. A short one is not worth a second renderer.
    static func chunkCount(for frames: Int) -> Int {
        frames < 12 ? 1 : min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
    }

    /// The pictures of a script in the order of `seconds`. Each part of them has a libass of its own.
    @concurrent
    static func frames(of script: String, canvasSize size: VideoSize, seconds: [Double], chunks: Int? = nil) async throws -> [Frame] {
        let chunks = min(chunks ?? chunkCount(for: seconds.count), seconds.count)
        guard chunks > 1 else { return try await drawn(script, canvasSize: size, seconds: seconds) }
        // Core Text can stall when several threads ask for the same new fonts, so one picture alone asks for them first.
        if !KaraokeFilmFonts.isKnown(script) { _ = try await drawn(script, canvasSize: size, seconds: [seconds[0]]) }
        return try await withThrowingTaskGroup(of: (Int, [Frame]).self) { group in
            for chunk in 0..<chunks {
                let part = Array(seconds[seconds.count * chunk / chunks..<seconds.count * (chunk + 1) / chunks])
                group.addTask { (chunk, try await drawn(script, canvasSize: size, seconds: part)) }
            }
            var parts = [[Frame]](repeating: [], count: chunks)
            for try await (chunk, frames) in group { parts[chunk] = frames }
            try Task.checkCancellation()
            return parts.flatMap(\.self)
        }
    }

    @concurrent
    private static func drawn(_ script: String, canvasSize size: VideoSize, seconds: [Double]) async throws -> [Frame] {
        let request = ASSBitmapRasterizationRequest(
            script: .string(script), canvasSize: size, times: .seconds(seconds), configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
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
        KaraokeFilmFonts.note(script)
        return frames
    }

    /// 21f: rasterizes one static frame of the line at rest so framing covers the full line regardless of departing/arriving effects or wide scenes.
    @concurrent
    private static func restingPlace(of loop: KaraokeSongLoop, canvasSize size: VideoSize, aspectRatio: Double) async throws -> CGRect? {
        try Task.checkCancellation()
        let script = loop.restingScript()
        return try await KaraokeRestingPlaces.shared.place(of: .init(script: script, aspectRatio: aspectRatio)) {
            let midSeconds = Double(loop.line.startMs + max(loop.line.endMs, loop.line.startMs + 10)) / 2_000
            return try await drawn(script, canvasSize: size, seconds: [midSeconds]).first.flatMap { $0.place.isEmpty ? nil : $0.place }
        }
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

/// 22a: where lines are at rest, from 0 to 1. Another preset or other colors for a line leave it in its place.
nonisolated final class KaraokeRestingPlaces: Sendable {
    struct Key: Hashable, Sendable {
        let script: String
        let aspectRatio: Double
    }

    static let shared = KaraokeRestingPlaces()
    static let limit = 64
    /// The last one was asked for last.
    private let known = Mutex<[(key: Key, place: CGRect)]>([])

    var count: Int { known.withLock { $0.count } }

    func place(of key: Key) -> CGRect? {
        known.withLock { known in
            guard let index = known.lastIndex(where: { $0.key == key }) else { return nil }
            let found = known.remove(at: index)
            known.append(found)
            return found.place
        }
    }

    /// The known place, or the one that `draw` finds. Nil is asked for again.
    func place(of key: Key, draw: @Sendable () async throws -> CGRect?) async throws -> CGRect? {
        if let place = place(of: key) { return place }
        guard let place = try await draw() else { return nil }
        known.withLock { known in
            known.removeAll { $0.key == key }
            known.append((key, place))
            if known.count > Self.limit { known.removeFirst() }
        }
        return place
    }
}

/// 22a: the fonts that libass drew with since the app started. Only the first script with a font has to wait for it.
nonisolated enum KaraokeFilmFonts {
    private static let known = Mutex<Set<Set<ASSFontInspector.Face>>>([])

    static func isKnown(_ script: String) -> Bool {
        let faces = KaraokeScriptFonts.styleFaces(of: script)
        return known.withLock { $0.contains(faces) }
    }

    static func note(_ script: String) {
        let faces = KaraokeScriptFonts.styleFaces(of: script)
        known.withLock { _ = $0.insert(faces) }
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

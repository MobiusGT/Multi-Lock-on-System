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
}

/// The pictures of a scene, drawn by libass as the video would show them. A picture holds only the part that has something on it.
nonisolated struct KaraokeBackdropFilm: Sendable {
    struct Frame: Sendable {
        let image: CGImage?
        /// Of the whole picture, from 0 to 1.
        let place: CGRect
    }

    /// Twenty pictures a second for four seconds. A longer line has as many, further apart.
    static let maxFrames = 80
    static let shortestFrameMs = 50
    /// Pixels: twice the size of the stage.
    static let width = 768

    let frames: [Frame]
    let frameMs: Int

    /// Nil when there is nothing to show.
    @concurrent
    static func film(_ scene: KaraokeBackdropScene) async throws -> Self? {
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
        }
        try Task.checkCancellation()
        let frameMs = max(shortestFrameMs, durationMs / maxFrames), count = max(1, durationMs / frameMs)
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
        return frames.isEmpty ? nil : Self(frames: frames, frameMs: frameMs)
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

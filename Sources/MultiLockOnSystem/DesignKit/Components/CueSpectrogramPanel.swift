import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 19d The spectrogram of a line

/// The sound of the line in view as frequencies from 0 to 8 kHz, below its waveform and with the same time. The tiles are
/// computed away from the main thread and stay in a cache. While the video plays, only the playhead is drawn again.
struct CueSpectrogramPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let neighbors: [WaveformNeighborSpan]
    var height = LayoutMetric.spectrogramHeight
    /// What the waveform above it shows. Without one, the usual time around the line.
    var window: WaveformViewport? = nil
    var navigate: ((WaveformScrollEvent) -> Void)? = nil
    /// 19d-3b: of the waveform above it. Without one, the syllables to play are here.
    var drag: SyllableDrag? = nil
    @State private var ownDrag = SyllableDrag()
    @State private var shown: Shown?
    @State private var failure: String?

    /// The tiles with the part of the timeline that they belong to, so both always change together.
    private struct Shown {
        let line: UUID
        let viewport: WaveformViewport
        let tiles: [SpectrogramTimeTile]
    }

    private struct Request: Equatable {
        let line: UUID
        let viewport: WaveformViewport
        let revision: Int
        /// 19d-3b: the voice alone.
        let isDry: Bool
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let request = Request(line: cue.uid, viewport: viewport, revision: model.cacheRevision, isDry: model.karaokePipeline.showsDryStem)
        ZStack {
            Surface.videoCanvas
            if let shown, shown.line == cue.uid {
                picture(shown)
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
        .frame(height: height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Surface.hairline, lineWidth: 1).allowsHitTesting(false) }
        .task(id: TileRequest(request)) { await load(request) }
    }

    /// Move the old tiles immediately and fetch only when a tile boundary changes.
    private struct TileRequest: Equatable {
        let line: UUID
        let tiles: Range<Int>
        let revision: Int
        let dry: Bool
        init(_ request: Request) {
            line = request.line
            tiles = SpectrogramTileGrid.indices(for: request.viewport)
            revision = request.revision
            dry = request.isDry
        }
    }

    private var viewport: WaveformViewport {
        if let window { return window }
        let range = AudioWaveformExtractor.computeWindowRange(cueStartMs: cue.startMs, cueEndMs: max(cue.startMs + 1, cue.endMs), mediaDurationMs: nil)
        return WaveformViewport(startMs: range.startMs, spanMs: range.endMs - range.startMs)
    }

    private func picture(_ shown: Shown) -> some View {
        let view = viewport, timeline = model.episodeFrames(of: cue.jobUID).timeline
        // The live video of Gallery and Classic. The other views have none.
        let player = model.isGalleryVideoReady && model.galleryVideo?.jobUID == cue.jobUID ? model.galleryPlayer : nil
        let cuts = model.sceneCuts(of: cue.jobUID).filter { $0 > view.startMs && $0 < view.endMs }
        let seek: @MainActor (Int) -> Void = { [model] in model.scrubGalleryVideo(toMs: $0, isFinal: true) }
        return SpectrogramPicture(
            viewport: view, tiles: shown.tiles, line: cue.startMs...max(cue.startMs, cue.endMs), neighbors: neighbors, sceneCutMs: cuts
        )
        .equatable()
        .overlay {
            WaveformPlayhead(
                clock: player?.clock, isPreviewMode: player?.isPreviewMode ?? true, fallback: -1,
                start: timeline.playerMs(forMs: view.startMs), end: timeline.playerMs(forMs: view.endMs)
            )
            .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) { SpectrogramScale().allowsHitTesting(false) }
        .overlay { SpectrogramPointer(viewport: view, seek: player == nil ? nil : seek, navigate: navigate) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Spectrogram")
        .accessibilityValue("80 hertz to 8 kilohertz, \(cuts.count) scene \(cuts.count == 1 ? "cut" : "cuts")")
        .overlay {
            if let track = model.syllableTrack(of: cue) {
                SyllableOverlay(
                    track: track, viewport: view, drag: drag ?? ownDrag, actions: model.syllableActions(of: cue, undoManager: undoManager),
                    showsLane: drag == nil
                )
                // The picture is dark in every appearance.
                .environment(\.colorScheme, .dark)
            }
        }
    }

    private func load(_ request: Request) async {
        failure = nil
        let store = model.subReviewTools.tiles
        do {
            let tiles: [SpectrogramTimeTile]
            if Store.isOverridden {
                tiles = try await store.tiles(for: request.viewport, identity: "synthetic") { start, end in
                    AudioWaveformDetailWindow.syntheticPreview(startMs: start, endMs: end).samples
                }
            } else {
                let source = await model.shownSound(of: cue.jobUID), duration = model.fetchJob(uid: cue.jobUID)?.durationSeconds ?? 0
                try Task.checkCancellation()
                // Another extraction may have written the same WAV again.
                tiles = try await store.tiles(
                    for: request.viewport, source: source, revision: request.revision,
                    mediaDurationMs: duration > 0 ? Int(duration * 1_000) : nil
                )
            }
            try Task.checkCancellation()
            shown = Shown(line: request.line, viewport: request.viewport, tiles: tiles)
        } catch {
            guard !Task.isCancelled else { return }
            (shown, failure) = (nil, error.localizedDescription)
        }
    }
}

/// The tiles, the line, its neighbors and the scene cuts. It is drawn again only when one of them changes.
struct SpectrogramPicture: View, Equatable {
    let viewport: WaveformViewport
    let tiles: [SpectrogramTimeTile]
    let line: ClosedRange<Int>
    let neighbors: [WaveformNeighborSpan]
    let sceneCutMs: [Int]

    nonisolated static func == (old: Self, new: Self) -> Bool {
        old.viewport == new.viewport && old.line == new.line && old.neighbors == new.neighbors && old.sceneCutMs == new.sceneCutMs
            && old.tiles.map { ObjectIdentifier($0.image) } == new.tiles.map { ObjectIdentifier($0.image) }
    }

    var body: some View {
        Canvas { context, size in
            func x(_ ms: Int) -> CGFloat { size.width * CGFloat(ms - viewport.startMs) / CGFloat(max(1, viewport.spanMs)) }
            func span(_ start: Int, _ end: Int) -> CGRect { CGRect(x: x(start), y: 0, width: max(0, x(end) - x(start)), height: size.height) }
            for tile in tiles {
                context.draw(Image(decorative: tile.image, scale: 1).interpolation(.medium), in: span(tile.startMs, tile.endMs))
            }
            // The line stays bright. Everything that belongs to another line or to none is dimmed.
            var outside = Path(CGRect(origin: .zero, size: size))
            outside.addRect(span(line.lowerBound, line.upperBound))
            context.fill(outside, with: .color(Surface.videoCanvas.opacity(0.4)), style: FillStyle(eoFill: true))
            for neighbor in neighbors where neighbor.endMs > viewport.startMs && neighbor.startMs < viewport.endMs {
                var bar = span(neighbor.startMs, neighbor.endMs)
                (bar.origin.y, bar.size.height) = (size.height - Space.xs, Space.xs)
                context.fill(Path(bar), with: .color(KitInk.scrimText.opacity(0.3)))
            }
            SceneCutTicks.draw(sceneCutMs.map(x), in: context, height: size.height)
            for edge in [line.lowerBound, line.upperBound] {
                context.fill(Path(CGRect(x: x(edge).rounded() - 1, y: 0, width: 2, height: size.height)), with: .color(Palette.accent))
            }
        }
    }
}

/// The frequencies at the left edge.
struct SpectrogramScale: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("8 kHz")
            Spacer(minLength: 0)
            Text("3")
            Spacer(minLength: 0)
            Text("80 Hz")
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(KitInk.scrimText.opacity(0.8))
        .padding(.horizontal, Space.xs)
        .accessibilityHidden(true)
    }
}

/// The time and frequency under the pointer. A click moves the video there. Only this view follows the pointer.
struct SpectrogramPointer: View {
    let viewport: WaveformViewport
    /// Nil without a video.
    let seek: (@MainActor (Int) -> Void)?
    var navigate: ((WaveformScrollEvent) -> Void)? = nil
    @State private var lastDrag: CGFloat = 0
    @State private var pointer: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            Color.clear
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase { pointer = point } else { pointer = nil }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let distance = value.translation.width
                        guard lastDrag != 0 || abs(distance) >= Space.xs else { return }
                        navigate?(.pan(points: lastDrag - distance, width: size.width))
                        lastDrag = distance
                    }
                    .onEnded { value in
                        if lastDrag == 0 { seek?(ms(at: value.location, in: size)) }
                        lastDrag = 0
                    }
                )
                .overlay(alignment: .topTrailing) {
                    if let pointer {
                        Text(verbatim: "\(ClassicTimeField.text(ms(at: pointer, in: size))) · \(frequency(at: pointer, in: size))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(KitInk.scrimText)
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, 2)
                            .background(KitInk.scrim, in: Capsule())
                            .padding(Space.xs)
                            .allowsHitTesting(false)
                    }
                }
        }
        .help("The frequencies of the sound. Brighter is louder" + (seek == nil ? "" : ". Click to move the video there"))
    }

    private func ms(at point: CGPoint, in size: CGSize) -> Int {
        viewport.startMs + Int((min(1, max(0, point.x / max(1, size.width))) * CGFloat(viewport.spanMs)).rounded())
    }

    private func frequency(at point: CGPoint, in size: CGSize) -> String {
        String(format: "%.1f kHz", AudioSpectrogram.frequency(at: 1 - point.y / max(1, size.height)) / 1_000)
    }
}

/// Scene cuts as sharp lines, the same in the waveform and the spectrogram.
enum SceneCutTicks {
    static func draw(_ places: [CGFloat], in context: GraphicsContext, height: CGFloat) {
        var ticks = Path()
        for place in places { ticks.addRect(CGRect(x: place.rounded(.down), y: 0, width: 1, height: height)) }
        // Whole points without smoothing stay one sharp column on every display.
        context.fill(ticks, with: .color(KitInk.exclusionMask), style: FillStyle(antialiased: false))
    }
}

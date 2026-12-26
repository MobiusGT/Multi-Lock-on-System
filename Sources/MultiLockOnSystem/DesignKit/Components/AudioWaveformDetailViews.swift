import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-6b Detailed / Super Detailed Waveform Parts

/// Sub Compare and Timing Fixer (12-13) hooks that unlock the mode header, the zoomable Peak + RMS / spectrogram canvas
/// and the Super Detailed interval lane. Callers that pass none keep the S-041 compact strip.
struct WaveformDetailContext {
    var mode: Binding<AudioWaveformDisplayMode>
    var rendererStyle: Binding<AudioWaveformRendererStyle>
    var boost: Binding<Double>
    var script: Binding<WaveformIntervalScript>
    var zoomSpanMs: Binding<Int>
    var mediaDurationMs: Int?
    /// Changes with the media or audio track, so the padded PCM window is refetched.
    var mediaIdentity: String
    /// Synchronous hit for the last loaded window, so a strip re-keyed by row never flashes "Loading".
    var cachedWindow: @MainActor (WaveformViewport) -> AudioWaveformDetailWindow?
    var loadWindow: @MainActor (WaveformViewport) async throws -> AudioWaveformDetailWindow
    var loadSpectrogram: @MainActor (AudioWaveformDetailWindow) async throws -> SpectrogramFrame
    var intervalLane: @MainActor (WaveformViewport, WaveformIntervalScript) -> WaveformTranscriptLane
    var onAuditionInterval: @MainActor (WaveformTranscriptInterval) -> Void
    /// Shared across rows so Waveform ↔ Spectrum switches and row steps reuse rendered tiles.
    var tileCache: SpectrogramTileCache
}

enum WaveformDetailMetric {
    /// Ruler band plus canvas, on the 4 pt grid.
    static let canvasHeight: CGFloat = 108
    static let rulerHeight: CGFloat = 16
    static let laneHeight: CGFloat = 32
    /// Pointer travel before a press near a boundary becomes a timing drag.
    static let dragStartThreshold: CGFloat = 4
    static let zoomSliderWidth: CGFloat = 112
    static let boostSliderWidth: CGFloat = 88
    static let columnWidth: CGFloat = 2
    static let labelFontSize: CGFloat = 11
}

// MARK: Header Control Strip

struct WaveformHeaderBar: View {
    let context: WaveformDetailContext
    let spanMs: Int
    let lane: WaveformTranscriptLane?
    let canRecenter: Bool
    let onZoomStep: (_ zoomIn: Bool) -> Void
    let onZoomSpan: (Int) -> Void
    let onRecenter: () -> Void

    private var mode: AudioWaveformDisplayMode { context.mode.wrappedValue }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker(
                    "Waveform Mode", options: AudioWaveformDisplayMode.allCases, selection: context.mode,
                    help: "Compact keeps the 8–10 s strip. Detailed adds zoom, boost and a time ruler. Super Detailed adds the Japanese / Romaji interval lane."
                ) { $0.title }
                .fixedSize()

                if mode.isExpanded {
                    AdaptiveOptionPicker(
                        "Visual Style", options: AudioWaveformRendererStyle.allCases, selection: context.rendererStyle,
                        help: "Waveform draws Peak (outer) and RMS (inner) bars. Spectrum draws a vDSP spectrogram from 0 to 8 kHz."
                    ) { $0.title }
                    .fixedSize()
                }

                Spacer(minLength: Space.sm)

                if mode.showsIntervalLane {
                    AdaptiveOptionPicker(
                        "Interval Script", options: WaveformIntervalScript.allCases, selection: context.script,
                        help: "Show Japanese words or ASCII Modified Hepburn Romaji in the interval lane"
                    ) { $0.title }
                    .fixedSize()
                    if let lane { provenancePill(lane) }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if mode.isExpanded {
                HStack(spacing: Space.sm) {
                    zoomControls
                    Spacer(minLength: Space.sm)
                    boostControls
                }
            }
        }
        .controlSize(.small)
    }

    private var zoomControls: some View {
        HStack(spacing: Space.xs) {
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { onZoomStep(false) }
                .labelStyle(.iconOnly)
                .disabled(spanMs >= WaveformZoom.maxSpanMs)
                .help("Show more time (up to 12 s)")
            Slider(
                value: Binding(
                    get: { WaveformZoom.sliderValue(forSpanMs: spanMs) },
                    set: { onZoomSpan(WaveformZoom.spanMs(forSliderValue: $0)) }
                ),
                in: 0...1
            )
            .frame(width: WaveformDetailMetric.zoomSliderWidth)
            .accessibilityLabel("Horizontal Zoom")
            .accessibilityValue(Self.seconds(spanMs) + " visible")
            .help("Horizontal zoom from 12 s down to 1.5 s. ⌘-scroll or pinch over the waveform zooms at the pointer.")
            Button("Zoom In", systemImage: "plus.magnifyingglass") { onZoomStep(true) }
                .labelStyle(.iconOnly)
                .disabled(spanMs <= WaveformZoom.minSpanMs)
                .help("Show less time (down to 1.5 s)")
            Text(Self.seconds(spanMs))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if canRecenter {
                Button("Recenter", systemImage: "scope", action: onRecenter)
                    .help("Center the active cue again")
            }
        }
    }

    private var boostControls: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "waveform.badge.plus")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { WaveformVisualBoost.clamp(context.boost.wrappedValue) },
                    set: { context.boost.wrappedValue = WaveformVisualBoost.clamp(($0 * 4).rounded() / 4) }
                ),
                in: WaveformVisualBoost.range
            )
            .frame(width: WaveformDetailMetric.boostSliderWidth)
            .accessibilityLabel("Visual Signal Boost")
            .accessibilityValue(Self.boost(context.boost.wrappedValue))
            Text(Self.boost(context.boost.wrappedValue))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button("1×") { context.boost.wrappedValue = WaveformVisualBoost.defaultValue }
                .disabled(context.boost.wrappedValue == WaveformVisualBoost.defaultValue)
                .help("Reset the visual boost")
        }
        .help("Visual Signal Boost (1×–4×) scales the drawing only. It never changes playback volume.")
    }

    private func provenancePill(_ lane: WaveformTranscriptLane) -> some View {
        let provenance = lane.hasReference ? lane.provenance : .unavailable
        let (symbol, tone): (String, StatusTone) = switch provenance {
        case .wordTimed: ("checkmark.seal", .ready)
        case .estimated, .mixed: ("ruler", .info)
        case .unavailable: ("text.badge.xmark", .neutral)
        }
        let title = lane.hasReference && provenance == .unavailable ? "Nothing in view" : provenance.title
        return StatusBadge(title: title, symbol: symbol, tone: tone)
            .help(provenance == .wordTimed
                  ? "Exact word timings from the cached Stage 1.5 transcript"
                  : "Estimated intervals split each line by character length. Exact bounds need Stage 1.5 word timings.")
    }

    static func seconds(_ ms: Int) -> String {
        String(format: "%.1f s", Double(ms) / 1000)
    }

    static func boost(_ value: Double) -> String {
        String(format: "%.2f×", WaveformVisualBoost.clamp(value))
    }
}

// MARK: Super Detailed Interval Lane

struct WaveformIntervalLaneView: View {
    let lane: WaveformTranscriptLane
    let viewport: WaveformViewport
    let script: WaveformIntervalScript
    let activeStartMs: Int
    let activeEndMs: Int
    let onSelect: (WaveformTranscriptInterval) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            Canvas { context, size in
                draw(in: &context, size: size)
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                let ms = viewport.ms(forX: location.x, width: width)
                if let interval = lane.interval(at: ms) { onSelect(interval) }
            }
        }
        .frame(height: WaveformDetailMetric.laneHeight)
        .overlay {
            if lane.intervals.isEmpty {
                Text(emptyHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(script.title) interval lane")
        .accessibilityValue(lane.intervals.isEmpty ? emptyHint : lane.intervals.map(\.label).joined(separator: " "))
        .accessibilityHint("Click an interval to audition it")
        .help("Click an interval to audition it from its start (audio only)")
    }

    private var emptyHint: String {
        guard lane.hasReference else { return "No JP / Romaji reference loaded" }
        return script == .romaji ? "No Romaji in view" : "No Japanese in view"
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let width = Double(size.width)
        let height = size.height
        guard width > 1 else { return }
        let activeX0 = CGFloat(viewport.x(forMs: activeStartMs, width: width))
        let activeX1 = CGFloat(viewport.x(forMs: activeEndMs, width: width))
        if activeX1 > activeX0 {
            context.fill(Path(CGRect(x: activeX0, y: 0, width: activeX1 - activeX0, height: height)),
                         with: .color(Palette.accentSoft))
        }

        var solid = Path()
        var dashed = Path()
        let font = Font.system(size: WaveformDetailMetric.labelFontSize)
        for interval in lane.intervals {
            let x0 = CGFloat(viewport.x(forMs: interval.startMs, width: width)).rounded()
            let x1 = CGFloat(viewport.x(forMs: interval.endMs, width: width)).rounded()
            guard x1 > 0, x0 < size.width else { continue }
            for x in [x0, x1] {
                if interval.provenance == .wordTimed {
                    solid.move(to: CGPoint(x: x, y: 0))
                    solid.addLine(to: CGPoint(x: x, y: height))
                } else {
                    dashed.move(to: CGPoint(x: x, y: 0))
                    dashed.addLine(to: CGPoint(x: x, y: height))
                }
            }
            // Labels stay inside their own cell, so neighbours can never overlap.
            let left = max(0, x0)
            let right = min(size.width, x1)
            let available = Double(right - left) - Double(Space.xs)
            guard let fitted = WaveformLabelFitter.fit(
                interval.label, availableWidth: available, fontSize: Double(WaveformDetailMetric.labelFontSize)
            ) else { continue }
            let resolved = context.resolve(Text(fitted).font(font).foregroundStyle(.primary))
            let measured = resolved.measure(in: CGSize(width: .greatestFiniteMagnitude, height: height))
            guard Double(measured.width) <= available else { continue }
            context.draw(resolved, at: CGPoint(x: (left + right) / 2, y: height / 2), anchor: .center)
        }
        context.stroke(solid, with: .color(Palette.accent.opacity(0.7)), lineWidth: 1)
        context.stroke(dashed, with: .color(Surface.hairline), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
    }
}

// MARK: Hover Crosshair (leaf-isolated)

/// Only ``WaveformHoverReadout`` reads `location`, so pointer motion never redraws the canvas.
@Observable
final class WaveformHoverState {
    var location: CGPoint?
}

struct WaveformHoverReadout: View {
    let hover: WaveformHoverState
    let viewport: WaveformViewport

    var body: some View {
        let location = hover.location
        Canvas { context, size in
            guard let location, size.width > 1 else { return }
            let x = min(max(0, location.x), size.width).rounded() + 0.5
            var line = Path()
            line.move(to: CGPoint(x: x, y: WaveformDetailMetric.rulerHeight))
            line.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(line, with: .style(.secondary), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

            let ms = viewport.ms(forX: Double(location.x), width: Double(size.width))
            let text = context.resolve(
                Text(WaveformTimeFormat.clock(ms)).font(.caption2.monospacedDigit()).foregroundStyle(KitInk.scrimText)
            )
            let measured = text.measure(in: size)
            let pill = CGSize(width: measured.width + Space.sm, height: measured.height + Space.xs)
            let flip = x + Space.xs + pill.width > size.width
            let origin = CGPoint(
                x: flip ? x - Space.xs - pill.width : x + Space.xs,
                y: WaveformDetailMetric.rulerHeight + 2
            )
            let rect = CGRect(origin: origin, size: pill)
            context.fill(Path(roundedRect: rect, cornerRadius: Radius.xs), with: .color(KitInk.scrim))
            context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Trackpad / Scroll / Pinch Monitor

enum WaveformScrollEvent {
    /// Horizontal scroll: positive points move later in time.
    case pan(points: CGFloat, width: CGFloat)
    /// Pinch or ⌘/⌥-scroll: `scale < 1` zooms in around `anchorX`.
    case zoom(scale: Double, anchorX: CGFloat, width: CGFloat)

    func applying(to current: WaveformViewport, duration: Int?) -> WaveformViewport {
        switch self {
        case .pan(let points, let width):
            let delta = Int((points / max(1, width) * CGFloat(current.spanMs)).rounded())
            return WaveformZoom.pan(current, byMs: delta, mediaDurationMs: duration)
        case .zoom(let scale, let x, let width):
            let anchor = current.ms(forX: Double(x), width: Double(width))
            let span = Double(current.spanMs) * min(10, max(0.1, scale))
            return WaveformZoom.zoom(current, toSpanMs: Int(span.rounded()), anchorMs: anchor, mediaDurationMs: duration)
        }
    }
}

/// Observes scroll and magnify events over its own frame only. Plain vertical scrolling passes
/// through so the page still scrolls; clicks are never intercepted (`hitTest` returns nil).
struct WaveformScrollMonitor: NSViewRepresentable {
    let onEvent: (WaveformScrollEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.handler = onEvent
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.handler = onEvent
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.stop()
    }

    final class MonitorView: NSView {
        var handler: ((WaveformScrollEvent) -> Bool)?
        private var token: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                let input = Input(
                    windowNumber: event.windowNumber,
                    location: event.locationInWindow,
                    isMagnify: event.type == .magnify,
                    magnification: event.type == .magnify ? event.magnification : 0,
                    deltaX: event.type == .scrollWheel ? event.scrollingDeltaX : 0,
                    deltaY: event.type == .scrollWheel ? event.scrollingDeltaY : 0,
                    precise: event.type == .scrollWheel && event.hasPreciseScrollingDeltas,
                    zoomModifier: !event.modifierFlags.intersection([.command, .option]).isEmpty
                )
                let consumed = MainActor.assumeIsolated { self?.handle(input) ?? false }
                return consumed ? nil : event
            }
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token) }
            token = nil
        }

        private struct Input {
            let windowNumber: Int
            let location: NSPoint
            let isMagnify: Bool
            let magnification: CGFloat
            let deltaX: CGFloat
            let deltaY: CGFloat
            let precise: Bool
            let zoomModifier: Bool
        }

        private func handle(_ input: Input) -> Bool {
            guard let window, input.windowNumber == window.windowNumber, !isHiddenOrHasHiddenAncestor,
                  let handler else { return false }
            let point = convert(input.location, from: nil)
            let width = bounds.width
            guard bounds.contains(point), width > 1 else { return false }
            if input.isMagnify {
                return handler(.zoom(scale: 1 / max(0.2, 1 + Double(input.magnification)), anchorX: point.x, width: width))
            }
            if input.zoomModifier, input.deltaY != 0 {
                let step = input.precise ? 0.01 : 0.12
                return handler(.zoom(scale: exp(-Double(input.deltaY) * step), anchorX: point.x, width: width))
            }
            if abs(input.deltaX) > abs(input.deltaY), input.deltaX != 0 {
                return handler(.pan(points: -input.deltaX * (input.precise ? 1 : 8), width: width))
            }
            return false
        }
    }
}

// MARK: Spectrogram Palette & Tile Cache

/// Resolves DesignKit tokens into heatmap stops, so the Kit renderer never names a color.
enum WaveformSpectrumPalette {
    static func stops(for colorScheme: ColorScheme) -> [SpectrogramColorStop] {
        var environment = EnvironmentValues()
        environment.colorScheme = colorScheme
        return [
            stop(Palette.accent, at: 0, alpha: 0, in: environment),
            stop(Palette.accent, at: 0.35, alpha: 0.45, in: environment),
            stop(Palette.accent, at: 0.65, alpha: 0.9, in: environment),
            stop(Surface.warning, at: 0.85, alpha: 1, in: environment),
            stop(KitInk.handleFill, at: 1, alpha: 1, in: environment),
        ]
    }

    private static func stop(_ color: Color, at position: Float, alpha: Float, in environment: EnvironmentValues) -> SpectrogramColorStop {
        let resolved = color.resolve(in: environment).cgColor
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)
            .flatMap { resolved.converted(to: $0, intent: .defaultIntent, options: nil) }
        let components = (srgb ?? resolved).components ?? []
        let channel = { (index: Int) -> Float in index < components.count ? Float(components[index]) : 0 }
        return SpectrogramColorStop(position: position, red: channel(0), green: channel(1), blue: channel(2), alpha: alpha)
    }
}

/// A rendered spectrogram and the time span it covers on the shared viewport transform.
struct SpectrogramTile: Equatable {
    let id = UUID()
    let image: CGImage
    let startMs: Int
    let endMs: Int

    static func == (lhs: SpectrogramTile, rhs: SpectrogramTile) -> Bool { lhs.id == rhs.id }
}

/// Small LRU so Waveform ↔ Spectrum switches and repeated boosts reuse rendered tiles.
@MainActor
final class SpectrogramTileCache {
    struct Key: Hashable {
        let frameID: UUID
        let boostStep: Int
        let colorScheme: ColorScheme
    }

    private var entries: [(key: Key, tile: SpectrogramTile)] = []
    /// Each tile is a whole padded window (~5 MB at 24 s), so keep only a few.
    private let capacity = 6

    func tile(for key: Key) -> SpectrogramTile? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let hit = entries.remove(at: index)
        entries.append(hit)
        return hit.tile
    }

    func insert(_ tile: SpectrogramTile, for key: Key) {
        entries.removeAll { $0.key == key }
        entries.append((key, tile))
        while entries.count > capacity { entries.removeFirst() }
    }
}

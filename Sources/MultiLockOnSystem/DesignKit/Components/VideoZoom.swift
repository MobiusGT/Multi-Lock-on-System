import AppKit
import PsychoFrame
import SwiftUI

// MARK: - 19c Zoom and pan

/// How far the video of a line is zoomed in, and which part of it shows. The engine places the picture and the subtitles that are
/// drawn on it with the same transform, so a line stays at its place in the picture at every zoom.
@Observable
final class VideoZoom {
    static let limits = 1.0...8.0
    /// One step of VoiceOver, which has no pointer.
    static let step = 1.5

    private(set) var transform = ViewportTransform.identity
    @ObservationIgnored private weak var engine: PsychoFrameController?
    @ObservationIgnored private var pane = CGSize.zero

    var scale: Double { transform.zoom }
    /// Whether there is anything to reset.
    var isChanged: Bool { transform != .identity }

    /// Takes over the picture of a player, which keeps the zoom of the last view otherwise.
    func attach(to engine: PsychoFrameController) {
        self.engine = engine
        transform = .identity
        engine.viewportTransform = .identity
    }

    /// The room for the picture. In a smaller one, less of the picture can be out of sight.
    func resize(to size: CGSize) {
        guard size != pane else { return }
        pane = size
        show(transform)
    }

    /// Zooms in or out by a factor. What is at `point`, from the top left of the pane, stays there. Without a point, it is the middle.
    func magnify(by factor: Double, at point: CGPoint? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        var scale = min(max(transform.zoom * factor, Self.limits.lowerBound), Self.limits.upperBound)
        // Zooming in and out again ends at the whole picture, and not a hair away from it.
        if scale < Self.limits.lowerBound + 0.000_5 { scale = Self.limits.lowerBound }
        let growth = scale / transform.zoom, pan = transform.pan
        let held = point.map { CGPoint(x: $0.x - pane.width / 2, y: $0.y - pane.height / 2) } ?? .zero
        show(ViewportTransform(zoom: scale, pan: CGPoint(x: held.x - (held.x - pan.x) * growth, y: held.y - (held.y - pan.y) * growth)))
    }

    /// Moves the picture with the pointer. It stops where its edge reaches the edge of the pane.
    func drag(by distance: CGSize) {
        show(ViewportTransform(zoom: transform.zoom, pan: CGPoint(x: transform.pan.x + distance.width, y: transform.pan.y + distance.height)))
    }

    func reset() { show(.identity) }

    private func show(_ wanted: ViewportTransform) {
        let picture = engine?.viewportGeometry?.baseContentRect(in: pane) ?? CGRect(origin: .zero, size: pane)
        let next = wanted.clamped(baseContentRect: picture, containerSize: pane)
        guard next != transform else { return }
        transform = next
        engine?.viewportTransform = next
    }
}

/// Lies over a video: a pinch and the scroll wheel zoom at the pointer, and a drag moves the zoomed picture.
struct VideoZoomSurface: View {
    let zoom: VideoZoom

    var body: some View {
        Area(zoom: zoom)
            .pointerStyle(zoom.isChanged ? .grabIdle : nil)
            .accessibilityHidden(true)
    }

    private struct Area: NSViewRepresentable {
        let zoom: VideoZoom

        func makeNSView(context: Context) -> Surface { Surface() }
        func updateNSView(_ view: Surface, context: Context) { view.zoom = zoom }
    }

    final class Surface: NSView {
        var zoom: VideoZoom? {
            didSet { zoom?.resize(to: bounds.size) }
        }
        private var grabbed: CGPoint?

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            zoom?.resize(to: size)
        }

        private func place(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func magnify(with event: NSEvent) { zoom?.magnify(by: 1 + event.magnification, at: place(event)) }

        override func scrollWheel(with event: NSEvent) {
            // The picture stops with the fingers, not some time after them.
            guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return }
            zoom?.magnify(by: exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)), at: place(event))
        }

        override func mouseDown(with event: NSEvent) { grabbed = place(event) }

        override func mouseDragged(with event: NSEvent) {
            guard let from = grabbed else { return }
            let to = place(event)
            grabbed = to
            zoom?.drag(by: CGSize(width: to.x - from.x, height: to.y - from.y))
        }

        override func mouseUp(with event: NSEvent) { grabbed = nil }
    }
}

/// **Reset** in a corner of the video while it is zoomed or moved, and at no other time. The pointer does everything else.
struct VideoZoomReset: View {
    let zoom: VideoZoom

    var body: some View {
        ZStack {
            if zoom.isChanged {
                Button("Reset") { zoom.reset() }
                    .theaterQCBarButtons()
                    .controlSize(.small)
                    .kitGlassPill(overMedia: true)
                    .fixedSize()
                    .padding(Space.sm)
                    .accessibilityLabel("Reset Zoom")
                    .help("Show the whole picture again")
                    .transition(.opacity)
            }
        }
        .kitMotion(.snappy, value: zoom.isChanged)
    }
}

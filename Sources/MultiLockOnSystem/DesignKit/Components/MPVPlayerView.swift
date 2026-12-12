import AppKit
import Darwin
import MultiLockOnSystemKit
import OpenGL.GL3
import QuartzCore
import SwiftUI

/// Reusable embedded-only `libmpv` player (`DesignKit` Control #4) powered by `CAOpenGLLayer` +
/// `libmpv` Render API (`vo=libmpv`, `hwdec=videotoolbox`). Never opens an external player window.
/// Displays a friendly inline setup card when neither IINA nor Homebrew `mpv` is installed.
struct MPVPlayerView: View {
    let controller: MPVPlayerController
    var ffprobePath: String? = nil
    var fallbackAspect: Double = 16.0 / 9.0
    @State private var showSafeAreaOverlay: Bool = false
    var activeCueStartMs: Int? = nil
    var activeCueEndMs: Int? = nil
    var canInstallHomebrewMPV: Bool = true
    var isInstallingMPV: Bool = false
    var onInstallHomebrewMPV: (() -> Void)? = nil
    var onOpenDependenciesSettings: (() -> Void)? = nil
    var onSetStartFromPlayhead: ((Int) -> Void)? = nil
    var onSetEndFromPlayhead: ((Int) -> Void)? = nil
    var onAttachVideo: (() -> Void)? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        VStack(alignment: .leading, spacing: Space.sm) {
            ZStack {
                Surface.videoCanvas

                if controller.probe.isAvailable {
                    if controller.loadedVideoURL != nil {
                        MPVOpenGLCanvasRepresentable(controller: controller, generation: controller.renderGeneration)
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .overlay {
                                if showSafeAreaOverlay {
                                    SafeAreaGuides(displayAspect: controller.videoInfo?.visibleAspectRatio ?? fallbackAspect)
                                }
                            }
                            .task(id: showSafeAreaOverlay ? controller.loadedVideoURL : nil) {
                                // Restored sessions have no persisted crop metadata.
                                guard showSafeAreaOverlay, controller.videoInfo == nil,
                                      let url = controller.loadedVideoURL, let ffprobePath, !ffprobePath.isEmpty,
                                      let info = try? await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath),
                                      !Task.isCancelled, controller.loadedVideoURL == url else { return }
                                controller.videoInfo = info
                            }
                    } else {
                        noVideoOverlay
                    }
                } else {
                    missingLibrarySetupOverlay
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 216)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )

            transportBar
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.xs)
                .kitGlassPill()
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    // MARK: - Inline Missing Engine Setup Card (Never Crashes / Never Shows Raw dlopen Errors)

    private var missingLibrarySetupOverlay: some View {
        VStack(spacing: Space.md) {
            Image(systemName: "play.rectangle.on.rectangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(spacing: Space.xs) {
                Text("Embedded Video Engine Not Found")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Install Homebrew mpv or IINA to watch lines directly inside Sub Compare with live subtitle preview.")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: Space.sm) {
                if let onInstallHomebrewMPV, canInstallHomebrewMPV {
                    Button {
                        onInstallHomebrewMPV()
                    } label: {
                        Label(
                            isInstallingMPV ? "Installing mpv…" : "Install mpv via Homebrew",
                            systemImage: "arrow.down.circle.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isInstallingMPV)
                    .help("Install mpv via Homebrew (/opt/homebrew/lib/libmpv.2.dylib) for embedded playback")
                }

                Button("Download IINA…") {
                    if let url = URL(string: "https://iina.io") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Open iina.io — Multi Lock-on System automatically reuses IINA's bundled libmpv.2.dylib")

                if let onOpenDependenciesSettings {
                    Button("Dependencies…") {
                        onOpenDependenciesSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open Settings > Dependencies to configure the libmpv library source")
                }
            }
        }
        .padding(Space.lg)
    }

    private var noVideoOverlay: some View {
        VStack(spacing: Space.sm) {
            Image(systemName: "film")
                .font(.title)
                .foregroundStyle(.white.opacity(0.65))
                .accessibilityHidden(true)
            Text("Attach a Video to Preview Lines In-App")
                .font(.callout.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
            Text("Embedded \(controller.probe.displayTitle) is ready — click any row to seek or loop.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.68))

            if let onAttachVideo {
                Button("Attach Video…", systemImage: "plus.circle") {
                    onAttachVideo()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, Space.xs)
                .help("Attach an MKV, MP4, VOB, or M2TS video to the embedded libmpv player")
            }
        }
        .padding(Space.lg)
    }

    // MARK: - Transport & Engine Status Bar

    private var transportBar: some View {
        HStack(spacing: Space.sm) {
            Button {
                controller.togglePlayPause()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: Space.lg)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!controller.probe.isAvailable || controller.loadedVideoURL == nil)
            .accessibilityLabel(controller.isPlaying ? "Pause video" : "Play video")
            .help("Play or pause embedded video (Space / ⌥Space)")

            Button {
                if controller.abLoopEnabled {
                    controller.clearABLoop()
                } else if let start = activeCueStartMs, let end = activeCueEndMs {
                    controller.setABLoop(startMs: start, endMs: end)
                    controller.seek(toMs: max(0, start - 250))
                    controller.play()
                }
            } label: {
                Label("A-B Loop", systemImage: "repeat")
                    .font(.caption.weight(controller.abLoopEnabled ? .semibold : .regular))
            }
            .buttonStyle(.bordered)
            .tint(controller.abLoopEnabled ? Palette.accent : nil)
            .controlSize(.small)
            .disabled(!controller.probe.isAvailable || controller.loadedVideoURL == nil || activeCueStartMs == nil)
            .help("Loop the active row with ±250 ms padding around its start and end timestamps")

            AdaptiveOptionPicker(
                "Speed",
                options: MPVPlayerController.speedOptions,
                selection: Binding(
                    get: {
                        MPVPlayerController.speedOptions.min(by: { abs($0 - controller.playbackSpeed) < abs($1 - controller.playbackSpeed) }) ?? 1.0
                    },
                    set: { controller.setSpeed($0) }
                ),
                help: "Change embedded playback speed (0.75×, 1.0×, or 1.25×)"
            ) { speed in
                String(format: "%.2g×", speed)
            }
            .labelsHidden()
            .frame(width: 72)
            .disabled(!controller.probe.isAvailable || controller.loadedVideoURL == nil)

            if !controller.audioTracks.isEmpty {
                AdaptiveOptionPicker(
                    "Audio Track",
                    options: controller.audioTracks.map(\.id),
                    selection: Binding(
                        get: { controller.selectedAudioTrackID },
                        set: { controller.selectAudioTrack(id: $0) }
                    ),
                    help: "Switch audio stream inside the embedded video player"
                ) { id in
                    controller.audioTracks.first(where: { $0.id == id })?.displayLabel ?? "Track \(id)"
                }
                .labelsHidden()
                .frame(maxWidth: 184)
            }

            Toggle(isOn: $showSafeAreaOverlay) {
                Label("Safe-Area & Collision Overlay", systemImage: "rectangle.inset.filled")
                    .labelStyle(.iconOnly)
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .disabled(!controller.probe.isAvailable || controller.loadedVideoURL == nil)
            .help("Check subtitle placement against action-safe (solid, 93%) and title-safe (dashed, 90%) guides")

            PlaybackClock(controller: controller)

            if let onSetStartFromPlayhead {
                Button("Set Start") {
                    onSetStartFromPlayhead(controller.currentTimeMs)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!controller.probe.isAvailable || controller.loadedVideoURL == nil)
                .help("Set the selected row's start timestamp to the current video playhead")
            }

            if let onSetEndFromPlayhead {
                Button("Set End") {
                    onSetEndFromPlayhead(controller.currentTimeMs)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!controller.probe.isAvailable || controller.loadedVideoURL == nil)
                .help("Set the selected row's end timestamp to the current video playhead")
            }

            Spacer(minLength: Space.xs)

            StatusBadge(
                title: controller.probe.compactBadgeTitle,
                symbol: controller.probe.isAvailable ? "play.tv" : "exclamationmark.triangle.fill",
                tone: controller.probe.isAvailable ? .info : .warning
            )
            .help(
                controller.probe.isAvailable
                    ? "Embedded playback powered by \(controller.probe.displayTitle)\(controller.probe.runtimeVersion.map { " (\($0))" } ?? "")"
                    : "Install Homebrew mpv or IINA in Settings > Dependencies"
            )
        }
    }
}

private struct SafeAreaGuides: View {
    /// The cropped, square-pixel display aspect. Fit it inside the actual mpv canvas.
    let displayAspect: Double
    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { [scale] context, size in
            guard displayAspect.isFinite, displayAspect > 0, size.width > 0, size.height > 0 else { return }
            let width = min(size.width, size.height * displayAspect)
            let height = min(size.height, size.width / displayAspect)
            let rect = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                              width: width, height: height)
            func aligned(_ edge: CGFloat) -> CGFloat { (edge * scale).rounded() / scale }
            func guide(_ margin: CGFloat) -> Path {
                let r = rect.insetBy(dx: width * margin, dy: height * margin)
                let x = aligned(r.minX), y = aligned(r.minY)
                return Path(CGRect(x: x, y: y, width: aligned(r.maxX) - x, height: aligned(r.maxY) - y))
            }
            context.stroke(guide(0.035), with: .color(KitInk.bottomZone), lineWidth: 2 / scale)
            context.stroke(guide(0.05), with: .color(KitInk.topZone),
                           style: StrokeStyle(lineWidth: 2 / scale, dash: [Space.sm, Space.xs]))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PlaybackClock: View {
    let controller: MPVPlayerController

    var body: some View {
        Text("\(SubtitleCue.formatMs(controller.currentTimeMs)) / \(SubtitleCue.formatMs(controller.durationMs))")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

// MARK: - Embedded CAOpenGLLayer Surface (macOS OpenGL Render API for libmpv)

private struct MPVOpenGLCanvasRepresentable: NSViewRepresentable {
    let controller: MPVPlayerController

    let generation: UInt64

    func makeNSView(context: Context) -> MPVOpenGLHostView {
        MPVOpenGLHostView(controller: controller)
    }

    func updateNSView(_ nsView: MPVOpenGLHostView, context: Context) {
        nsView.syncController(controller, generation: generation)
    }

    static func dismantleNSView(_ nsView: MPVOpenGLHostView, coordinator: ()) {
        nsView.detachRenderSurface()
    }
}

private final class MPVOpenGLHostView: NSView {
    private weak var controller: MPVPlayerController?
    private let glLayer = MPVCAOpenGLLayer()

    init(controller: MPVPlayerController) {
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        layer = glLayer
        glLayer.bind(controller.stateBox, generation: controller.renderGeneration)
        glLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let scale = window?.backingScaleFactor {
            glLayer.contentsScale = scale
        }
        if window == nil {
            detachRenderSurface()
        } else if let controller {
            glLayer.bind(controller.stateBox, generation: controller.renderGeneration)
            glLayer.setNeedsDisplay()
        }
    }

    func syncController(_ next: MPVPlayerController, generation: UInt64) {
        controller = next
        if window != nil { glLayer.bind(next.stateBox, generation: generation) }
    }

    func detachRenderSurface() {
        glLayer.detachFromMPV()
    }
}

private nonisolated enum OpenGLSymbolLookup {
    nonisolated(unsafe) static let frameworkHandle: UnsafeMutableRawPointer? =
        dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY | RTLD_LOCAL)

    static let procAddress: MPVGetProcAddressFn = { _, name in
        guard let name else { return nil }
        if let handle = OpenGLSymbolLookup.frameworkHandle, let sym = dlsym(handle, name) {
            return sym
        }
        return dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }
}

private nonisolated final class WeakCALayerBox: @unchecked Sendable {
    weak var layer: CALayer?
    init(_ layer: CALayer) { self.layer = layer }
}

private nonisolated final class MPVCAOpenGLLayer: CAOpenGLLayer, @unchecked Sendable {
    // Core Animation may draw a presentation copy. Both copies must use the
    // same attachment and invalidate the model layer.
    private nonisolated final class Surface {
        let lock = NSLock()
        weak var layer: MPVCAOpenGLLayer?
        var box: MPVNativeStateBox?
        var generation: UInt64 = 0
        var context: MPVGLContext?

        deinit {
            if let context { box?.detachRenderContext(gl: context) }
        }
    }

    private var surface = Surface()

    override init() {
        super.init()
        surface.layer = self
        isAsynchronous = false
        isOpaque = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
        if let other = layer as? MPVCAOpenGLLayer {
            surface = other.surface
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func copyCGLPixelFormat(forDisplayMask mask: UInt32) -> CGLPixelFormatObj {
        let attrs: [CGLPixelFormatAttribute] = [
            kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(kCGLOGLPVersion_3_2_Core.rawValue),
            kCGLPFAAccelerated,
            kCGLPFADoubleBuffer,
            kCGLPFAColorSize, CGLPixelFormatAttribute(24),
            kCGLPFAAlphaSize, CGLPixelFormatAttribute(8),
            kCGLPFAAllowOfflineRenderers,
            CGLPixelFormatAttribute(0),
        ]
        var pix: CGLPixelFormatObj? = nil
        var npix: GLint = 0
        CGLChoosePixelFormat(attrs, &pix, &npix)
        if let pix { return pix }
        return super.copyCGLPixelFormat(forDisplayMask: mask)
    }

    override func copyCGLContext(forPixelFormat pf: CGLPixelFormatObj) -> CGLContextObj {
        let ctx = super.copyCGLContext(forPixelFormat: pf)
        var swapInt: GLint = 1
        CGLSetParameter(ctx, kCGLCPSwapInterval, &swapInt)
        return ctx
    }

    override func draw(
        inCGLContext ctx: CGLContextObj,
        pixelFormat pf: CGLPixelFormatObj,
        forLayerTime t: CFTimeInterval,
        displayTime ts: UnsafePointer<CVTimeStamp>?
    ) {
        // CA may already hold ctx. Never block on a concurrent detach waiting for it.
        if surface.lock.try() {
            drawFrame(in: ctx)
            surface.lock.unlock()
        }
        super.draw(inCGLContext: ctx, pixelFormat: pf, forLayerTime: t, displayTime: ts)
    }

    private func drawFrame(in ctx: CGLContextObj) {
        guard let box = surface.box else { return }
        if let old = surface.context, old.raw != ctx {
            box.detachRenderContext(gl: old)
            surface.context = nil
        }
        if surface.context == nil {
            let layer = WeakCALayerBox(surface.layer ?? self)
            surface.context = MPVGLContext(ctx) {
                DispatchQueue.main.async { layer.layer?.setNeedsDisplay() }
            }
        }
        guard let gl = surface.context else { return }
        gl.withCurrent {
            guard box.attachRenderContext(gl: gl, generation: surface.generation,
                                          getProcAddress: OpenGLSymbolLookup.procAddress) else {
                glClearColor(0.06, 0.08, 0.11, 1.0)
                glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
                return
            }
            var fbo: GLint = 0
            glGetIntegerv(GLenum(GL_DRAW_FRAMEBUFFER_BINDING), &fbo)
            let w = Int32(max(1, (bounds.width * contentsScale).rounded()))
            let h = Int32(max(1, (bounds.height * contentsScale).rounded()))
            box.renderFrame(gl: gl, fbo: fbo, width: w, height: h)
        }
    }

    func bind(_ box: MPVNativeStateBox, generation: UInt64) {
        let changed = surface.lock.withLock {
            guard surface.box !== box || surface.generation != generation else { return false }
            if let gl = surface.context { surface.box?.detachRenderContext(gl: gl) }
            surface.box = box
            surface.generation = generation
            return true
        }
        if changed { setNeedsDisplay() }
    }

    func detachFromMPV() {
        surface.lock.withLock {
            if let gl = surface.context { surface.box?.detachRenderContext(gl: gl) }
            surface.box = nil
            surface.context = nil
        }
    }
}

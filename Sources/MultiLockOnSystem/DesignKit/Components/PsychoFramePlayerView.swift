import AppKit
import CoreMedia
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

/// Reusable embedded `PsychoFrame` player (`DesignKit` Control #4) hosting the chromeless
/// `PsychoFrameViewport` with MLS-owned Liquid Glass floating chrome, pixel-aligned Safe-Area
/// and subtitle Collision Box overlays, and Deinterlace / YCbCr Matrix QC controls.
struct PsychoFramePlayerView: View {
    let controller: PsychoFramePlayerController
    var activeCueStartMs: Int? = nil
    var activeCueEndMs: Int? = nil
    var onSetStartFromPlayhead: ((Int) -> Void)? = nil
    var onSetEndFromPlayhead: ((Int) -> Void)? = nil
    var onAttachVideo: (() -> Void)? = nil
    var onColorSampled: ((SampledSubtitleColor) -> Void)? = nil
    /// Optional fixed viewport height (default `224` inline; pass `nil` for flexible pop-out monitors).
    var viewportHeight: CGFloat? = 224
    /// Puts a 16:9 video `viewportHeight` tall beside the controls instead of above them.
    var isCompact = false
    /// Optional external reference frame for Onion-Skin Verify (e.g., Theater QC grab or checkpoint frame).
    var externalOnionSkinImage: CGImage? = nil
    /// 19j: handles of a page on top of the video. It gets the rectangle that the picture has in the view.
    var stageOverlay: ((CGRect) -> AnyView)? = nil
    /// 20n-QA3: Classic-style aspect-coupled drag resize handlers for a `stage` player.
    struct StageResize {
        let drag: @MainActor (KaraokeStageSolver.Divider, CGFloat, CGFloat) -> Void
        let settle: @MainActor () -> Void
        let reset: @MainActor () -> Void
    }

    /// 20n-QA2: gives the video exactly the shape of its picture, and `companion` the rest of the row. The controls are below both.
    var stage: KaraokeStageSolver? = nil
    var stageResize: StageResize? = nil
    var companion: AnyView? = nil
    /// 20n-QA3: enables 1x–8x pinch/scroll zoom, drag pan, and conditional Reset button on the video viewport.
    var allowsZoom: Bool = false
    /// Changing this resets the video zoom cleanly (e.g., on song or cue switch).
    var zoomResetID: AnyHashable? = nil

    @State private var videoContentRect: CGRect = .zero
    @State private var videoZoom = VideoZoom()
    @State private var stageWidth: CGFloat = 0
    @State private var showCollisionBoxOverlay: Bool = false
    @State private var isColorPickingActive: Bool = false
    @State private var eyedropperRadius: SubtitleColorSampleRadius = .average3x3
    @State private var lastSampledColor: SampledSubtitleColor? = nil
    @State private var eyedropperError: String? = nil
    @State private var onionSkinEnabled: Bool = false
    @State private var onionSkinMode: OnionSkinOverlayMode = .subtitleBand
    @State private var onionSkinOpacity: Double = 0.45
    @State private var pinnedOnionSkinImage: CGImage? = nil
    @State private var isCapturingOnionSkinFrame: Bool = false
    @State private var onionSkinCaptureTask: Task<Void, Never>? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        // One `AnyLayout` keeps the Metal viewport's identity when the window crosses the compact size.
        let arrangement = stage.map { AnyLayout(PlayerStageLayout(solver: $0, spacing: Space.sm)) } ?? (isCompact
            ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.md))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.sm)))

        arrangement {
            ZStack {
                Surface.videoCanvas

                if controller.loadedVideoURL != nil {
                    if controller.isPreviewMode {
                        previewStage
                    } else {
                        // The viewport applies the live EDR policy to video and isolates subtitle white.
                        PsychoFrameViewport(controller: controller.engine) { rect in
                            videoContentRect = rect
                        }
                        .accessibilityZoomAction { action in
                            guard allowsZoom else { return }
                            videoZoom.magnify(by: action.direction == .zoomIn ? VideoZoom.step : 1 / VideoZoom.step)
                        }
                        .onAppear {
                            if allowsZoom { videoZoom.attach(to: controller.engine) }
                        }
                        .onChange(of: controller.loadedVideoURL) {
                            if allowsZoom { videoZoom.attach(to: controller.engine) }
                        }
                        .onChange(of: zoomResetID) {
                            if allowsZoom { videoZoom.reset() }
                        }
                        .onDisappear {
                            if allowsZoom { videoZoom.reset() }
                        }
                        .overlay {
                            TitleSafeGuideOverlay(videoContentRect: videoContentRect)
                        }
                        .overlay {
                            if showCollisionBoxOverlay {
                                SubtitleCollisionOverlay(
                                    engine: controller.engine,
                                    videoContentRect: videoContentRect
                                )
                            }
                        }
                        .overlay {
                            if onionSkinEnabled {
                                OnionSkinVerifyOverlay(
                                    mode: onionSkinMode,
                                    opacity: onionSkinOpacity,
                                    referenceImage: pinnedOnionSkinImage ?? externalOnionSkinImage,
                                    videoContentRect: videoContentRect
                                )
                            }
                        }
                        .overlay {
                            if allowsZoom, !isColorPickingActive {
                                VideoZoomSurface(zoom: videoZoom)
                            }
                        }
                        .overlay {
                            if isColorPickingActive {
                                VideoFrameEyedropperOverlay(
                                    controller: controller,
                                    videoContentRect: videoContentRect,
                                    sampleRadius: eyedropperRadius,
                                    samplingSpace: .renderedOutput,
                                    averagingMode: .linearLight,
                                    lastSample: lastSampledColor,
                                    onSampled: { sampled in
                                        eyedropperError = nil
                                        lastSampledColor = sampled
                                        onColorSampled?(sampled)
                                    },
                                    onError: { message in
                                        eyedropperError = message
                                    }
                                )
                            }
                        }
                        .overlay { if !isColorPickingActive, let stageOverlay { stageOverlay(videoContentRect) } }
                    }

                    if controller.isLoadingMedia {
                        ProgressView("Loading media…")
                            .controlSize(.small)
                            .padding(.horizontal, Space.md)
                            .padding(.vertical, Space.sm)
                            .kitGlassPill(overMedia: true)
                            .allowsHitTesting(false)
                    }
                } else {
                    noVideoOverlay
                }
            }
            .overlay(alignment: .topTrailing) {
                if allowsZoom, controller.loadedVideoURL != nil, !controller.isPreviewMode, !isColorPickingActive {
                    VideoZoomReset(zoom: videoZoom)
                }
            }
            .frame(minWidth: compactVideoWidth, maxWidth: compactVideoWidth ?? .infinity)
            .frame(minHeight: stage == nil ? viewportHeight ?? 240 : 0, maxHeight: stage == nil ? viewportHeight ?? .infinity : .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            }
            .layoutValue(key: PlayerStageLayout.Key.self, value: .video)

            if let stage, let stageResize {
                let effectiveWidth = max(1, stageWidth)
                let sideBySide = stage.layout(width: effectiveWidth).isSideBySide
                SplitDivider(
                    movement: .leftRight,
                    label: "Width of the karaoke video",
                    drag: { distance in stageResize.drag(.side, distance, effectiveWidth) },
                    settle: stageResize.settle,
                    reset: stageResize.reset
                )
                .opacity(sideBySide ? 1 : 0)
                .allowsHitTesting(sideBySide)
                .accessibilityHidden(!sideBySide)
                .layoutValue(key: PlayerStageLayout.Key.self, value: .sideDivider)
            }

            if let companion { companion.layoutValue(key: PlayerStageLayout.Key.self, value: .tools) }

            if stage != nil, let stageResize {
                let effectiveWidth = max(1, stageWidth)
                SplitDivider(
                    movement: .upDown,
                    label: "Height of the karaoke video",
                    drag: { distance in stageResize.drag(.height, distance, effectiveWidth) },
                    settle: stageResize.settle,
                    reset: stageResize.reset
                )
                .layoutValue(key: PlayerStageLayout.Key.self, value: .bottomDivider)
            }

            VStack(alignment: .leading, spacing: Space.sm) {
                // Floating Onion-Skin and eyedropper glass pills share one sampling region. The
                // clock-driven scrubber below stays outside every glass container.
                if onionSkinEnabled || isColorPickingActive {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        if onionSkinEnabled {
                            OnionSkinVerifyControlsBar(
                                mode: $onionSkinMode,
                                opacity: $onionSkinOpacity,
                                hasReferenceFrame: (pinnedOnionSkinImage ?? externalOnionSkinImage) != nil,
                                isCapturingFrame: isCapturingOnionSkinFrame,
                                onPinCurrentFrame: { pinCurrentFrameForOnionSkin() },
                                onClearReferenceFrame: { pinnedOnionSkinImage = nil },
                                onDismiss: {
                                    onionSkinCaptureTask?.cancel()
                                    onionSkinEnabled = false
                                }
                            )
                        }

                        if isColorPickingActive {
                            HDRColorSwatchReadout(
                                sample: lastSampledColor,
                                sampleRadius: $eyedropperRadius,
                                errorMessage: eyedropperError,
                                promptText: "Click any pixel in the video frame to sample BT.2390 SDR-reference ASS color.",
                                onCopyASSHex: { assHex in
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(assHex, forType: .string)
                                },
                                onDismiss: {
                                    isColorPickingActive = false
                                    eyedropperError = nil
                                },
                                floatsAsGlass: true
                            )
                        }
                    }
                    .kitGlassContainer(spacing: Space.sm)
                }

                if let note = controller.statusNote, !note.isEmpty {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Surface.warning)
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(note)
                    }
                }

                // Leaf-isolated scrubber + timecode readout (60 Hz ticks stay strictly inside this leaf).
                PsychoFrameTimelineScrubber(
                    clock: controller.clock,
                    durationSeconds: controller.durationSeconds,
                    packetIndex: controller.isPreviewMode ? nil : controller.effectivePacketIndex,
                    isPreviewMode: controller.isPreviewMode,
                    previewCurrentMs: controller.isPreviewMode ? controller.currentPlayheadMs() : 0,
                    isEnabled: controller.loadedVideoURL != nil && !controller.isLoadingMedia,
                    onScrub: { seconds in
                        controller.seekCoalesced(toSeconds: seconds, exact: false)
                    },
                    onCommit: { seconds in
                        controller.seekCoalesced(toSeconds: seconds, exact: true)
                    }
                )

                // Floating MLS-owned Liquid Glass transport & QC chrome.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.sm) {
                        transportPill
                        qcAndAudioPill
                        hdrPill
                    }
                    VStack(alignment: .leading, spacing: Space.sm) {
                        HStack(spacing: Space.sm) {
                            transportPill
                            hdrPill
                        }
                        qcAndAudioPill
                    }
                    VStack(alignment: .leading, spacing: Space.sm) {
                        transportPill
                        hdrPill
                        qcAndAudioPill
                    }
                    if isCompact && !controller.audioTracks.isEmpty {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            transportPill
                            HStack(spacing: Space.sm) {
                                hdrPill
                                pill { audioTrackPicker }
                            }
                            pill { qcControls }
                        }
                    }
                }
                .kitGlassContainer(spacing: Space.sm)
            }
        }
        .padding(isCompact ? Space.sm : Space.md)
        .onGeometryChange(for: CGFloat.self) { proxy in
            max(0, proxy.size.width - 2 * (isCompact ? Space.sm : Space.md))
        } action: { newWidth in
            if stageResize != nil, newWidth != stageWidth { stageWidth = newWidth }
        }
        .background(Surface.card, in: shape)
        .overlay {
            shape.strokeBorder(Surface.hairline, lineWidth: 1)
        }
        .preference(key: OnionSkinControl.self, value: isTransportDisabled ? nil : $onionSkinEnabled)
        .onDisappear {
            onionSkinCaptureTask?.cancel()
            onionSkinCaptureTask = nil
        }
    }

    /// The 16:9 width for a compact `viewportHeight`, rounded down to the 4 pt grid.
    private var compactVideoWidth: CGFloat? {
        guard isCompact, let viewportHeight else { return nil }
        return (viewportHeight * 16 / 9 / Space.xs).rounded(.down) * Space.xs
    }

    private func pinCurrentFrameForOnionSkin() {
        guard controller.isFileLoaded, !controller.isPreviewMode else { return }
        onionSkinCaptureTask?.cancel()
        isCapturingOnionSkinFrame = true
        let playheadMs = Double(controller.currentPlayheadMs())
        let engine = controller.engine
        onionSkinCaptureTask = Task {
            defer { isCapturingOnionSkinFrame = false }
            if let captured = try? await engine.captureFrame(atMs: playheadMs, includeSubtitles: true),
               !Task.isCancelled {
                pinnedOnionSkinImage = captured
            }
        }
    }

    // MARK: - Preview / Empty Stage

    private var previewStage: some View {
        GeometryReader { proxy in
            let fitted = Self.fittedAspectRect(in: proxy.size, aspect: 16.0 / 9.0)
            ZStack {
                Surface.videoCanvas
                VStack(spacing: Space.xs) {
                    Image(systemName: "play.tv")
                        .font(.title2)
                        .foregroundStyle(KitInk.scrimText.opacity(0.75))
                        .accessibilityHidden(true)
                    Text(controller.loadedSourceLabel ?? controller.loadedVideoURL?.lastPathComponent ?? "PsychoFrame Preview")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(KitInk.scrimText.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                TitleSafeGuideOverlay(videoContentRect: fitted)
                if onionSkinEnabled {
                    OnionSkinVerifyOverlay(
                        mode: onionSkinMode,
                        opacity: onionSkinOpacity,
                        referenceImage: pinnedOnionSkinImage ?? externalOnionSkinImage,
                        videoContentRect: fitted
                    )
                }
                if isColorPickingActive {
                    VideoFrameEyedropperOverlay(
                        controller: controller,
                        videoContentRect: fitted,
                        sampleRadius: eyedropperRadius,
                        samplingSpace: .renderedOutput,
                        averagingMode: .linearLight,
                        lastSample: lastSampledColor,
                        onSampled: { sampled in
                            eyedropperError = nil
                            lastSampledColor = sampled
                            onColorSampled?(sampled)
                        },
                        onError: { message in
                            eyedropperError = message
                        }
                    )
                } else if let stageOverlay {
                    stageOverlay(fitted)
                }
            }
        }
    }

    private var noVideoOverlay: some View {
        VStack(spacing: Space.sm) {
            Image(systemName: "film")
                .font(.title)
                .foregroundStyle(KitInk.scrimText.opacity(0.65))
                .accessibilityHidden(true)
            if !isCompact {
                Text("Attach a Video to Preview Lines In-App")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(KitInk.scrimText.opacity(0.92))
                Text("PsychoFrame Metal viewport ready — click any row to seek, step frames, or preview live ASS.")
                    .font(.caption)
                    .foregroundStyle(KitInk.scrimText.opacity(0.68))
            }

            if let onAttachVideo {
                Button("Attach Video…", systemImage: "plus.circle") {
                    onAttachVideo()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, Space.xs)
                .help("Attach an MKV, MP4, TS, VOB, or M2TS video to the embedded PsychoFrame player")
            }
        }
        .padding(isCompact ? Space.xs : Space.lg)
    }

    // MARK: - Floating Liquid Glass Chrome

    private var isTransportDisabled: Bool {
        controller.loadedVideoURL == nil || controller.isLoadingMedia
    }

    private var transportPill: some View {
        HStack(spacing: Space.xs) {
            Button {
                controller.seekToKeyframe(direction: .backward)
            } label: {
                Image(systemName: "backward.end.fill")
                    .frame(width: Space.lg)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .accessibilityLabel("Previous keyframe")
            .help("Jump to previous keyframe")

            Button {
                controller.stepFrame(by: -1)
            } label: {
                Image(systemName: "backward.frame.fill")
                    .frame(width: Space.lg)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .accessibilityLabel("Step back one frame")
            .help("Step backward 1 frame (with 60 ms audio burst)")

            Button {
                controller.togglePlayPause()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: Space.lg)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .accessibilityLabel(controller.isPlaying ? "Pause video" : "Play video")
            .help("Play or pause embedded video (Space)")

            Button {
                controller.stepFrame(by: 1)
            } label: {
                Image(systemName: "forward.frame.fill")
                    .frame(width: Space.lg)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .accessibilityLabel("Step forward one frame")
            .help("Step forward 1 frame (with 60 ms audio burst)")

            Button {
                controller.seekToKeyframe(direction: .forward)
            } label: {
                Image(systemName: "forward.end.fill")
                    .frame(width: Space.lg)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .accessibilityLabel("Next keyframe")
            .help("Jump to next keyframe")

            Divider()
                .frame(height: 16)

            Button {
                if controller.abLoopEnabled {
                    controller.clearABLoop()
                } else if let start = activeCueStartMs, let end = activeCueEndMs {
                    controller.setABLoop(startMs: start, endMs: end)
                }
            } label: {
                Label("A-B", systemImage: "repeat")
                    .font(.caption.weight(controller.abLoopEnabled ? .semibold : .regular))
            }
            .buttonStyle(.bordered)
            .tint(controller.abLoopEnabled ? Palette.accent : nil)
            .controlSize(.small)
            .disabled(isTransportDisabled || activeCueStartMs == nil)
            .help("Loop the active row with ±250 ms pre-roll and tail padding")

            PsychoFrameSpeedPicker(controller: controller, isDisabled: isTransportDisabled)

            PsychoFrameVolumeControl(controller: controller, isDisabled: isTransportDisabled)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .kitGlassPill()
    }

    private var hdrPill: some View {
        PlayerHDROutputControl(controller: controller)
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)
            .kitGlassPill()
    }

    private func pill(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: Space.xs, content: content)
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)
            .kitGlassPill()
    }

    private var qcAndAudioPill: some View {
        pill {
            audioTrackPicker
            qcControls
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var audioTrackPicker: some View {
        if !controller.audioTracks.isEmpty {
            // SwiftUI can read this after quitting has torn the player down and emptied the tracks.
            let selected = controller.audioTracks.first { $0.id == controller.selectedAudioTrackID }
                ?? controller.audioTracks.first
            // The menu lists full track names. The closed control shows one that always fits.
            Menu(selected?.shortLabel ?? "Audio Track") {
                Picker(
                    "Audio Track",
                    selection: Binding(
                        get: { controller.selectedAudioTrackID ?? controller.audioTracks.first?.id ?? -1 },
                        set: { controller.selectAudioTrack(streamIndex: $0) }
                    )
                ) {
                    ForEach(controller.audioTracks) { track in
                        Text(track.displayLabel).tag(track.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .fixedSize()
            .accessibilityLabel("Audio track")
            .help("Audio track: \(selected?.displayLabel ?? "None"). Switching refreshes the waveform strip.")
        }
    }

    @ViewBuilder
    private var qcControls: some View {
        TitleSafeGuideToggle()
            .toggleStyle(.button)
            .controlSize(.small)
            .disabled(isTransportDisabled)

        Toggle(isOn: $showCollisionBoxOverlay) {
            Label("Collision Boxes", systemImage: "square.on.square.intersection.dashed")
                .labelStyle(.iconOnly)
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .disabled(isTransportDisabled)
        .accessibilityLabel("Collision Boxes")
        .help("Draw rendered libass subtitle bounding boxes and highlight overlapping collisions")

        Toggle(isOn: $onionSkinEnabled) {
            Label("Onion-Skin Verify", systemImage: "square.2.layers.3d")
                .labelStyle(.iconOnly)
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .disabled(isTransportDisabled)
        .accessibilityLabel("Onion-Skin Verify Overlay")
        .help("Overlay a translucent reference frame or subtitle band (15%–85% opacity) to verify hardsub alignment and sign placement")

        Toggle(isOn: $isColorPickingActive) {
            Label("Video Eyedropper", systemImage: isColorPickingActive ? "eyedropper.full" : "eyedropper")
                .labelStyle(.iconOnly)
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .disabled(isTransportDisabled)
        .accessibilityLabel("BT.2390 Video Frame Eyedropper")
        .help("Sample any pixel from the video frame as BT.2390 SDR-reference #RRGGBB and ASS &H00BBGGRR without interrupting playback")

        // Compact Deinterlace QC pill (reads MediaProbeResult.fieldOrder, keeps decoderPolicy .automatic).
        if controller.isSourceInterlaced || controller.deinterlaceMode == .automatic {
            let deintOn = controller.deinterlaceMode == .automatic
            Button {
                controller.setDeinterlaceEnabled(!deintOn)
            } label: {
                Label(
                    deintOn ? "Deint On" : "Deint",
                    systemImage: deintOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal"
                )
                .font(.caption2.weight(deintOn ? .semibold : .regular))
            }
            .buttonStyle(.bordered)
            .tint(deintOn ? Palette.accent : Surface.warning)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .help(
                "Source field order: \(controller.sourceFieldOrderLabel ?? "Interlaced"). Toggle automatic GPU deinterlacing (.automatic / .off) while keeping hardware-automatic decode."
            )
        }

        // Compact YCbCr Matrix mismatch flag + optional live BT.601 ColorOverride preview toggle.
        if let mismatch = controller.colorMatrixMismatch {
            Button {
                controller.toggleBT601MatrixPreview()
            } label: {
                Label(
                    controller.isBT601PreviewEnabled ? "BT.601 On" : "601",
                    systemImage: "paintpalette.fill"
                )
                .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(controller.isBT601PreviewEnabled ? Palette.accent : Surface.warning)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .help("\(mismatch.detailMessage)")
        } else if controller.isBT601PreviewEnabled {
            Button {
                controller.toggleBT601MatrixPreview()
            } label: {
                Label("BT.601 On", systemImage: "paintpalette.fill")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(Palette.accent)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .help("Disable live BT.601 YCbCr matrix preview override")
        }

        if let onSetStartFromPlayhead {
            Button("Set Start") {
                onSetStartFromPlayhead(controller.currentPlayheadMs())
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .help("Set the selected row's start timestamp to the current video playhead")
        }

        if let onSetEndFromPlayhead {
            Button("Set End") {
                onSetEndFromPlayhead(controller.currentPlayheadMs())
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isTransportDisabled)
            .help("Set the selected row's end timestamp to the current video playhead")
        }
    }

    private static func fittedAspectRect(in size: CGSize, aspect: Double) -> CGRect {
        guard aspect.isFinite, aspect > 0, size.width > 0, size.height > 0 else { return .zero }
        let width = min(size.width, size.height * aspect)
        let height = min(size.height, size.width / aspect)
        return CGRect(
            x: (size.width - width) / 2,
            y: (size.height - height) / 2,
            width: width,
            height: height
        )
    }
}

/// Only this leaf observes the effective output mode. The preference applies to all viewers.
struct PlayerHDROutputControl: View {
    @Environment(AppModel.self) private var model
    let controller: PsychoFramePlayerController

    var body: some View {
        @Bindable var model = model
        HStack(spacing: Space.xs) {
            Toggle("HDR Output", isOn: $model.hdrOutputEnabled)
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Show HDR video in all previews on supported displays. Turn off to tone-map HDR to SDR.")

            if controller.isFileLoaded {
                switch controller.engine.hdrOutputMode {
                case .standardDynamicRange:
                    StatusBadge(title: "SDR", symbol: "display", tone: .neutral)
                        .help("This video uses standard dynamic range.")
                case .extendedDynamicRange:
                    StatusBadge(title: "EDR", symbol: "sun.max", tone: .info)
                        .help("HDR video uses extended dynamic range on supported displays.")
                case .toneMappedToSDR:
                    StatusBadge(title: "HDR → SDR", symbol: "sun.min", tone: .neutral)
                        .help("HDR video is tone-mapped to standard dynamic range.")
                }
            }
        }
        .fixedSize()
    }
}

// MARK: - Volume Control

struct PsychoFrameSpeedPicker: View {
    let controller: PsychoFramePlayerController
    let isDisabled: Bool

    var body: some View {
        AdaptiveOptionPicker(
            "Speed",
            options: PsychoFramePlayerController.speedOptions,
            selection: Bindable(controller).selectedSpeed,
            help: "Playback speed (0.5× to 2×)"
        ) { PsychoFramePlayerController.speedTitle($0) }
        .labelsHidden()
        .fixedSize()
        .disabled(isDisabled)
        .accessibilityLabel("Playback speed")
    }
}

struct PsychoFrameVolumeControl: View {
    let controller: PsychoFramePlayerController
    let isDisabled: Bool
    /// Without the slider only the mute button stays, for a narrow bar.
    var showsSlider = true

    var body: some View {
        let muted = controller.isSilent
        let iconName: String = if muted {
            "speaker.slash.fill"
        } else if controller.volume < 0.34 {
            "speaker.wave.1.fill"
        } else if controller.volume < 0.67 {
            "speaker.wave.2.fill"
        } else {
            "speaker.wave.3.fill"
        }

        HStack(spacing: Space.xs) {
            Button {
                controller.toggleMute()
            } label: {
                Image(systemName: iconName)
                    .frame(width: Space.lg)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(isDisabled)
            .accessibilityLabel(muted ? "Unmute audio" : "Mute audio")
            .help(muted ? "Unmute embedded player audio" : "Mute embedded player audio")

            if showsSlider {
                Slider(
                    value: Binding(
                        get: { Double(controller.volume) },
                        set: { controller.setVolume(Float($0)) }
                    ),
                    in: 0...1
                )
                .controlSize(.small)
                .frame(width: 64)
                .disabled(isDisabled)
                .accessibilityLabel("Player volume")
                .accessibilityValue(Double(controller.volume).formatted(.percent.precision(.fractionLength(0))))
                .help("Volume: \(Double(controller.volume).formatted(.percent.precision(.fractionLength(0))))")
            }
        }
    }
}

// MARK: - Leaf-Isolated Scrubber & Timecode Readout (Only Place Reading PlaybackClock in Player)

private struct PsychoFrameTimelineScrubber: View {
    let clock: PlaybackClock
    let durationSeconds: Double
    let packetIndex: VideoPacketIndex?
    let isPreviewMode: Bool
    let previewCurrentMs: Int
    let isEnabled: Bool
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void

    @State private var currentSeconds: Double = 0
    @State private var isDragging: Bool = false
    @State private var dragSeconds: Double = 0
    @State private var isHovering: Bool = false

    var body: some View {
        let total = max(0, durationSeconds)
        let displayed = isPreviewMode
            ? Double(previewCurrentMs) / 1000.0
            : (isDragging ? dragSeconds : currentSeconds)
        let progress = total > 0 ? min(1, max(0, displayed / total)) : 0
        let displayedMs = max(0, Int((displayed * 1000.0).rounded()))
        let totalMs = max(0, Int((total * 1000.0).rounded()))
        let frameLabel: String? = if isPreviewMode {
            nil
        } else if let idx = packetIndex?.snapToNearestFrame(ms: displayed * 1_000.0)?.frameIndex {
            "F \(idx)"
        } else {
            nil
        }

        HStack(spacing: Space.sm) {
            Text(SubtitleCue.formatMs(displayedMs))
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if let frameLabel {
                Text(frameLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let thumbDiameter: CGFloat = (isDragging || isHovering) ? 12 : 10
                let fillWidth = max(0, min(width, width * progress))
                let thumbX = min(max(thumbDiameter / 2, fillWidth), width - thumbDiameter / 2)

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Surface.hairline)
                        .frame(height: Space.xs)
                    Capsule(style: .continuous)
                        .fill(Palette.accent)
                        .frame(width: fillWidth, height: Space.xs)
                    Circle()
                        .fill(KitInk.handleFill)
                        .overlay {
                            Circle().strokeBorder(Palette.accent, lineWidth: 1)
                        }
                        .frame(width: thumbDiameter, height: thumbDiameter)
                        .position(x: thumbX, y: geo.size.height / 2) // grid: ok scrubber thumb tracks the playhead fraction
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard isEnabled, total > 0 else { return }
                            let fraction = min(1, max(0, value.location.x / width))
                            let target = fraction * total
                            isDragging = true
                            dragSeconds = target
                            onScrub(target)
                        }
                        .onEnded { value in
                            guard isEnabled, total > 0 else {
                                isDragging = false
                                return
                            }
                            let fraction = min(1, max(0, value.location.x / width))
                            let target = fraction * total
                            currentSeconds = target
                            dragSeconds = target
                            isDragging = false
                            onCommit(target)
                        }
                )
            }
            .frame(height: Space.lg)
            .accessibilityLabel("Video timeline scrubber")
            .help("Drag to scrub video; release for frame-exact seek")

            Text(SubtitleCue.formatMs(totalMs))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .task(id: ObjectIdentifier(clock)) {
            guard !isPreviewMode else { return }
            for await time in clock.ticks(every: .milliseconds(33)) {
                if !isDragging, time.seconds.isFinite {
                    currentSeconds = max(0, time.seconds)
                }
            }
        }
    }
}

// MARK: - 12-18 Persisted Title-Safe Guide (16:9)

/// One persisted toggle shared by every PsychoFrame pane (Sub Compare, Timing Fixer, Theater QC and the
/// other previews), so the guide stays on across tabs and launches.
struct TitleSafeGuideToggle: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Toggle(isOn: $model.titleSafeGuideEnabled) {
            Label("Title-Safe Guide (16:9)", systemImage: "rectangle.inset.filled")
                .labelStyle(.iconOnly)
        }
        .accessibilityLabel("Title-Safe Guide (16:9)")
        .help("Show the Title-Safe Guide (16:9): pixel-aligned action-safe (solid, 93%) and title-safe (dashed, 90%) frames on every video preview")
    }
}

/// Draws the existing `SafeAreaGuides` only while the persisted Title-Safe Guide toggle is on.
struct TitleSafeGuideOverlay: View {
    @Environment(AppModel.self) private var model
    let videoContentRect: CGRect

    var body: some View {
        if model.titleSafeGuideEnabled {
            SafeAreaGuides(videoContentRect: videoContentRect)
        }
    }
}

// MARK: - Pixel-Aligned Safe-Area Overlay (Driven Directly by PsychoFrameViewport.videoContentRect)

private struct SafeAreaGuides: View {
    let videoContentRect: CGRect
    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { [scale] context, _ in
            guard !videoContentRect.isEmpty, videoContentRect.width > 0, videoContentRect.height > 0 else { return }
            func aligned(_ edge: CGFloat) -> CGFloat { (edge * scale).rounded() / scale }
            func guide(_ margin: CGFloat) -> Path {
                let inset = videoContentRect.insetBy(
                    dx: videoContentRect.width * margin,
                    dy: videoContentRect.height * margin
                )
                let x = aligned(inset.minX)
                let y = aligned(inset.minY)
                return Path(CGRect(x: x, y: y, width: aligned(inset.maxX) - x, height: aligned(inset.maxY) - y))
            }
            context.stroke(guide(0.035), with: .color(KitInk.bottomZone), lineWidth: 2 / scale)
            context.stroke(
                guide(0.05),
                with: .color(KitInk.topZone),
                style: StrokeStyle(lineWidth: 2 / scale, dash: [Space.sm, Space.xs])
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Subtitle Collision Box Overlay (Reads renderedSubtitleRects Aligned to videoContentRect)

struct SubtitleCollisionOverlay: View {
    private let engine: PsychoFrameController?
    private let previewBoxes: [CGRect]
    let videoContentRect: CGRect
    @Environment(\.displayScale) private var scale

    /// Live: reads libass `renderedSubtitleRects` from the engine, aligned to the fitted video rect.
    init(engine: PsychoFrameController, videoContentRect: CGRect) {
        self.engine = engine
        self.previewBoxes = []
        self.videoContentRect = videoContentRect
    }

    /// Preview (DesignKit gallery): fixed boxes normalized to the video frame (0...1). No engine or media.
    init(previewBoxes: [CGRect], videoContentRect: CGRect) {
        self.engine = nil
        self.previewBoxes = previewBoxes
        self.videoContentRect = videoContentRect
    }

    var body: some View {
        let geometry = engine?.viewportGeometry
        let rawRects = engine?.renderedSubtitleRects ?? []
        let isPreview = engine == nil
        let previewBoxes = previewBoxes

        Canvas { [scale] context, size in
            let toView = CGAffineTransform(scaleX: videoContentRect.width, y: videoContentRect.height)
            let boxes: [CGRect] = isPreview
                ? previewBoxes.map { $0.applying(toView).offsetBy(dx: videoContentRect.minX, dy: videoContentRect.minY) }
                : rawRects.map { rect in
                    if let geometry {
                        return geometry.viewRect(for: rect, in: size)
                    }
                    return rect.normalizedRect
                        .applying(toView)
                        .offsetBy(dx: videoContentRect.minX, dy: videoContentRect.minY)
                }
            guard !videoContentRect.isEmpty, !boxes.isEmpty else { return }
            let safeTitle = videoContentRect.insetBy(
                dx: videoContentRect.width * 0.05,
                dy: videoContentRect.height * 0.05
            )
            func align(_ area: CGRect) -> CGRect {
                let pixel = area.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
                return pixel.insetBy(dx: 0.5, dy: 0.5).applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            }

            for (idx, box) in boxes.enumerated() {
                let intersectsPeer = boxes.indices.contains { j in
                    j != idx && boxes[j].intersects(box)
                }
                let outsideSafe = !safeTitle.contains(box)
                let aligned = align(box)
                let path = Path(aligned)
                if intersectsPeer {
                    context.fill(path, with: .color(KitInk.exclusionMaskFill))
                    context.stroke(path, with: .color(KitInk.exclusionMask), lineWidth: 2 / scale)
                } else if outsideSafe {
                    context.stroke(path, with: .color(Surface.warning), lineWidth: 1.5 / scale) // grid: ok Canvas stroke weight, not spacing
                } else {
                    context.stroke(path, with: .color(KitInk.topZone), lineWidth: 1.5 / scale) // grid: ok Canvas stroke weight, not spacing
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

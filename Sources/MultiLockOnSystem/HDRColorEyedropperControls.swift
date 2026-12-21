import AppKit
import CoreGraphics
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 12-20b-2 BT.2390 HDR-Aware Video Frame Eyedropper Controls

/// Target video source and initial timestamp for the standalone BT.2390 HDR-Aware Color Picker sheet.
struct VideoFrameColorPickerRequest: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let roleLabel: String
    let videoURL: URL
    let initialTimestampMs: Int
    let durationMs: Int

    init(
        title: String,
        roleLabel: String,
        videoURL: URL,
        initialTimestampMs: Int = 0,
        durationMs: Int = 0
    ) {
        self.title = title
        self.roleLabel = roleLabel
        self.videoURL = videoURL
        self.initialTimestampMs = max(0, initialTimestampMs)
        self.durationMs = max(0, durationMs)
    }
}

/// Compact, reusable "Pick From Video Frame…" button wired into ASS Style Editor,
/// Speaker Dialogue Style, and Raw Sign Translation rows.
struct PickFromVideoFrameButton: View {
    let roleLabel: String
    let isDisabled: Bool
    let disabledReason: String
    let isActive: Bool
    let action: () -> Void

    init(
        roleLabel: String,
        isDisabled: Bool,
        disabledReason: String = "Load an episode video to sample colors with the BT.2390 HDR-Aware Eyedropper",
        isActive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.roleLabel = roleLabel
        self.isDisabled = isDisabled
        self.disabledReason = disabledReason
        self.isActive = isActive
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label("Pick From Video Frame…", systemImage: isActive ? "eyedropper.full" : "eyedropper")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .tint(isActive ? Palette.accent : nil)
        .controlSize(.small)
        .disabled(isDisabled)
        .accessibilityLabel("Pick \(roleLabel) color from video frame")
        .help(
            isDisabled
                ? disabledReason
                : "Sample \(roleLabel) color from a video frame using BT.2390 HDR-aware eyedropper"
        )
    }
}

/// Interactive crosshair eyedropper overlay hosted directly above a `PsychoFrameViewport`.
/// Clicks sample the currently shown frame via `PsychoFrameController.sampleCurrentFrameColor`
/// on an independent decode cursor without disrupting playback state.
struct VideoFrameEyedropperOverlay: View {
    let controller: PsychoFramePlayerController
    let videoContentRect: CGRect
    let sampleRadius: SubtitleColorSampleRadius
    let samplingSpace: SubtitleColorSamplingSpace
    let averagingMode: SubtitleColorAveragingMode
    let lastSample: SampledSubtitleColor?
    let onSampled: (SampledSubtitleColor) -> Void
    let onError: (String) -> Void

    @State private var isHoveringVideo: Bool = false
    @State private var cursorPushed: Bool = false
    @State private var sampleTask: Task<Void, Never>? = nil

    var body: some View {
        GeometryReader { _ in
            ZStack {
                Canvas { context, _ in
                    guard !videoContentRect.isEmpty else { return }
                    if let sample = lastSample {
                        let px = videoContentRect.minX + CGFloat(sample.normalizedX) * videoContentRect.width
                        let py = videoContentRect.minY + CGFloat(sample.normalizedY) * videoContentRect.height
                        let ring = CGRect(x: px - 6, y: py - 6, width: 12, height: 12)
                        context.stroke(Path(ellipseIn: ring), with: .color(KitInk.scrimText), lineWidth: 2)
                        context.stroke(Path(ellipseIn: ring.insetBy(dx: 1, dy: 1)), with: .color(Palette.accent), lineWidth: 1)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering in
                isHoveringVideo = hovering
                updateCursor(active: hovering)
            }
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        triggerSample(atViewPoint: value.location)
                    }
            )
        }
        .onDisappear {
            sampleTask?.cancel()
            sampleTask = nil
            updateCursor(active: false)
        }
        .accessibilityLabel("Video frame eyedropper surface")
        .accessibilityHint("Click anywhere on the video frame to sample a BT.2390 SDR-reference color")
    }

    private func updateCursor(active: Bool) {
        if active && !cursorPushed {
            NSCursor.crosshair.push()
            cursorPushed = true
        } else if !active && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    private func triggerSample(atViewPoint point: CGPoint) {
        guard let normalized = HDRColorSamplingSupport.normalizedVideoPoint(
            fromViewPoint: point,
            videoContentRect: videoContentRect
        ) else {
            return
        }
        sampleTask?.cancel()
        sampleTask = Task {
            do {
                let sampled = try await controller.sampleCurrentFrameColor(
                    at: normalized,
                    radius: sampleRadius,
                    samplingSpace: samplingSpace,
                    averagingMode: averagingMode
                )
                guard !Task.isCancelled else { return }
                onSampled(sampled)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                onError(error.localizedDescription)
            }
        }
    }
}

/// Compact floating swatch readout showing `#RRGGBB`, ASS `&H00BBGGRR`, radius selector,
/// HDR luminance in nits, and semantic `Clipped` / `Out of Gamut` warning badges.
struct HDRColorSwatchReadout: View {
    let sample: SampledSubtitleColor?
    @Binding var sampleRadius: SubtitleColorSampleRadius
    var errorMessage: String? = nil
    var promptText: String = "Click any pixel on the video frame to sample BT.2390 SDR-reference color."
    var primaryActionTitle: String? = nil
    var onPrimaryAction: ((SampledSubtitleColor) -> Void)? = nil
    var onCopyASSHex: ((String) -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    /// True only where the readout floats over the embedded player's chrome; forms and sheets keep the card.
    var floatsAsGlass: Bool = false

    /// `floatsAsGlass` is fixed per instance, so this branch never swaps identity at runtime.
    var body: some View {
        if floatsAsGlass {
            readout.kitGlassPill()
        } else {
            let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            readout
                .background(Surface.card, in: shape)
                .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        }
    }

    private var readout: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.sm) {
                if let sample {
                    swatchTile(for: sample)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: Space.sm) {
                            Text(sample.srgbHex)
                                .font(.caption.monospaced().weight(.semibold))
                                .textSelection(.enabled)
                                .help("BT.2390 sRGB reference hex (\(sample.srgbHex))")

                            Text(sample.assHex)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .help("ASS color in &H00BBGGRR order")

                            if sample.isHDRSource, let nits = sample.formattedLuminanceNits {
                                StatusBadge(title: nits, symbol: "sun.max", tone: .info)
                                    .help(sample.colorProvenanceSummary)
                            }
                        }

                        HStack(spacing: Space.xs) {
                            Text(sample.colorProvenanceSummary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .help(sample.colorProvenanceSummary)

                            ForEach(sample.warningBadges) { badge in
                                StatusBadge(
                                    title: badge.title,
                                    symbol: "exclamationmark.triangle.fill",
                                    tone: .warning
                                )
                                .help(badge.helpText)
                            }
                        }
                    }
                } else {
                    Image(systemName: "eyedropper")
                        .font(.callout)
                        .foregroundStyle(Palette.accent)
                        .accessibilityHidden(true)

                    Text(promptText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: Space.sm)

                AdaptiveOptionPicker(
                    "Sample Radius",
                    options: SubtitleColorSampleRadius.allCases,
                    selection: $sampleRadius,
                    help: "Pixel averaging window around the clicked frame coordinate (1×1, 3×3, or 5×5)"
                ) { $0.title }
                .labelsHidden()
                .frame(width: 68)

                if let sample {
                    if let onCopyASSHex {
                        Button("Copy ASS", systemImage: "doc.on.doc") {
                            onCopyASSHex(sample.assHex)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Copy \(sample.assHex) to the clipboard")
                    }

                    if let primaryActionTitle, let onPrimaryAction {
                        Button(primaryActionTitle) {
                            onPrimaryAction(sample)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("Apply \(sample.srgbHex) (\(sample.assHex))")
                    }
                }

                if let onDismiss {
                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .accessibilityLabel("Exit video eyedropper")
                    .help("Exit video frame eyedropper mode")
                }
            }

            if let errorMessage, !errorMessage.isEmpty {
                HStack(spacing: Space.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(StatusTone.warning.foreground)
                        .accessibilityHidden(true)
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(errorMessage)
                }
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
    }

    private func swatchTile(for sample: SampledSubtitleColor) -> some View {
        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
            .fill(Color(cgColor: sample.assColor.cgColor))
            .frame(width: Space.xxl, height: Space.xxl)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
            .accessibilityLabel("Sampled color swatch \(sample.srgbHex)")
    }
}

/// Standalone `640 pt` video-frame eyedropper sheet used from Character Sheet Speaker Styles
/// and Raw Sign Translation rows where no inline player is mounted.
struct VideoFrameColorPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let request: VideoFrameColorPickerRequest
    let onApply: (SampledSubtitleColor) -> Void

    @State private var videoContentRect: CGRect = .zero
    @State private var sampleRadius: SubtitleColorSampleRadius = .average3x3
    @State private var lastSample: SampledSubtitleColor? = nil
    @State private var sampleError: String? = nil

    private var player: PsychoFramePlayerController {
        model.eyedropperPlayer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Pick \(request.roleLabel) From Video Frame")
                        .font(.headline)
                    Text("\(request.title) · Click any pixel on the video frame to sample its BT.2390 SDR-reference ASS color.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Space.sm)
                PlayerHDROutputControl(controller: player)
            }

            let canvasShape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            ZStack {
                Surface.videoCanvas

                if player.isPreviewMode {
                    GeometryReader { proxy in
                        let fitted = HDRColorSamplingSupport.aspectFitVideoRect(
                            containerSize: proxy.size,
                            videoSize: CGSize(width: 16, height: 9) // grid: ok 16:9 aspect ratio, not layout spacing
                        )
                        ZStack {
                            Surface.videoCanvas
                            Text("Preview Frame")
                                .font(.caption)
                                .foregroundStyle(KitInk.scrimText.opacity(0.75))
                        }
                        .onAppear { videoContentRect = fitted }
                        .onChange(of: proxy.size) { _, newSize in
                            videoContentRect = HDRColorSamplingSupport.aspectFitVideoRect(
                                containerSize: newSize,
                                videoSize: CGSize(width: 16, height: 9) // grid: ok 16:9 aspect ratio, not layout spacing
                            )
                        }
                    }
                } else {
                    PsychoFrameViewport(controller: player.engine) { rect in
                        videoContentRect = rect
                    }
                }

                VideoFrameEyedropperOverlay(
                    controller: player,
                    videoContentRect: videoContentRect,
                    sampleRadius: sampleRadius,
                    samplingSpace: .renderedOutput,
                    averagingMode: .linearLight,
                    lastSample: lastSample,
                    onSampled: { sampled in
                        sampleError = nil
                        lastSample = sampled
                    },
                    onError: { message in
                        sampleError = message
                    }
                )

                if player.isLoadingMedia {
                    ProgressView("Loading frame…")
                        .controlSize(.small)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.sm)
                        .kitGlassPill(overMedia: true)
                        .allowsHitTesting(false)
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 320)
            .clipShape(canvasShape)
            .overlay(canvasShape.strokeBorder(Surface.hairline, lineWidth: 1))

            HStack(spacing: Space.sm) {
                Button {
                    player.stepFrame(by: -1)
                } label: {
                    Label("Previous Frame", systemImage: "backward.frame.fill")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!player.isFileLoaded || player.isLoadingMedia)
                .help("Step backward 1 frame")

                Button {
                    player.stepFrame(by: 1)
                } label: {
                    Label("Next Frame", systemImage: "forward.frame.fill")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!player.isFileLoaded || player.isLoadingMedia)
                .help("Step forward 1 frame")

                Button {
                    player.seek(toMs: max(0, player.currentPlayheadMs() - 5_000))
                } label: {
                    Text("-5s")
                        .font(.caption.monospacedDigit())
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!player.isFileLoaded || player.isLoadingMedia)
                .help("Jump backward 5 seconds")

                Button {
                    player.seek(toMs: player.currentPlayheadMs() + 5_000)
                } label: {
                    Text("+5s")
                        .font(.caption.monospacedDigit())
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!player.isFileLoaded || player.isLoadingMedia)
                .help("Jump forward 5 seconds")

                Spacer(minLength: Space.sm)

                if let note = player.statusNote, !note.isEmpty {
                    StatusBadge(title: "Frame Issue", symbol: "exclamationmark.triangle.fill", tone: .warning)
                        .help(note)
                }
            }

            HDRColorSwatchReadout(
                sample: lastSample,
                sampleRadius: $sampleRadius,
                errorMessage: sampleError,
                promptText: "Click on the video frame above to sample \(request.roleLabel) color."
            )

            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Use Color") {
                    if let lastSample {
                        onApply(lastSample)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(lastSample == nil)
                .keyboardShortcut(.defaultAction)
                .help("Apply sampled color to \(request.roleLabel) (⌘Z to undo)")
            }
        }
        .padding(Space.margin)
        .frame(width: 640)
        .noInitialFocus()
        .task(id: request.id) {
            if Store.isOverridden {
                player.setPreviewState(
                    videoTitle: request.videoURL.lastPathComponent,
                    currentMs: request.initialTimestampMs,
                    durationMs: max(60_000, request.durationMs),
                    isPlaying: false
                )
            } else {
                player.openVideo(url: request.videoURL, initialSeekMs: request.initialTimestampMs)
            }
        }
        .onDisappear {
            Task { @MainActor in
                await player.teardown()
            }
        }
    }
}

import CoreGraphics
import SwiftUI

// MARK: - 12-21b Onion-Skin Verify Overlay (Zero Overhead When Off)

enum OnionSkinOverlayMode: String, CaseIterable, Identifiable, Sendable {
    case referenceFrame = "reference_frame"
    case subtitleBand = "subtitle_band"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .referenceFrame: "Reference Frame"
        case .subtitleBand: "Subtitle Band"
        }
    }
}

/// Opt-in translucent overlay drawn over `PsychoFrameViewport` (strictly aligned to `videoContentRect`
/// with `.allowsHitTesting(false)` so playback clock and BT.2390 eyedropper coordinates stay untouched).
struct OnionSkinVerifyOverlay: View {
    let mode: OnionSkinOverlayMode
    let opacity: Double
    let referenceImage: CGImage?
    let videoContentRect: CGRect

    var body: some View {
        let clampedOpacity = min(0.85, max(0.15, opacity))
        GeometryReader { _ in
            if !videoContentRect.isEmpty, videoContentRect.width > 0, videoContentRect.height > 0 {
                switch mode {
                case .referenceFrame:
                    if let referenceImage {
                        Image(decorative: referenceImage, scale: 1.0)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: videoContentRect.width, height: videoContentRect.height)
                            .clipped()
                            .opacity(clampedOpacity)
                            .position(x: videoContentRect.midX, y: videoContentRect.midY) // grid: ok aligns onion-skin frame directly onto fitted videoContentRect
                    }
                case .subtitleBand:
                    Canvas { context, _ in
                        let bottomBand = CGRect(
                            x: videoContentRect.minX + videoContentRect.width * 0.05,
                            y: videoContentRect.minY + videoContentRect.height * 0.78,
                            width: videoContentRect.width * 0.90,
                            height: videoContentRect.height * 0.16
                        )
                        let topBand = CGRect(
                            x: videoContentRect.minX + videoContentRect.width * 0.05,
                            y: videoContentRect.minY + videoContentRect.height * 0.06,
                            width: videoContentRect.width * 0.90,
                            height: videoContentRect.height * 0.14
                        )
                        let bottomPath = Path(roundedRect: bottomBand, cornerRadius: Radius.xs)
                        let topPath = Path(roundedRect: topBand, cornerRadius: Radius.xs)

                        context.fill(bottomPath, with: .color(KitInk.bottomZone.opacity(clampedOpacity * 0.45)))
                        context.stroke(bottomPath, with: .color(KitInk.bottomZone.opacity(clampedOpacity)), lineWidth: 2)

                        context.fill(topPath, with: .color(KitInk.topZone.opacity(clampedOpacity * 0.30)))
                        context.stroke(
                            topPath,
                            with: .color(KitInk.topZone.opacity(clampedOpacity)),
                            style: StrokeStyle(lineWidth: 1, dash: [Space.sm, Space.xs])
                        )

                        var centerAxis = Path()
                        centerAxis.move(to: CGPoint(x: videoContentRect.midX, y: topBand.minY))
                        centerAxis.addLine(to: CGPoint(x: videoContentRect.midX, y: bottomBand.maxY))
                        context.stroke(
                            centerAxis,
                            with: .color(KitInk.scrimText.opacity(clampedOpacity * 0.5)),
                            style: StrokeStyle(lineWidth: 1, dash: [Space.xs, Space.xs])
                        )
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Compact inline control strip shown below the video viewport only while Onion-Skin Verify is active.
struct OnionSkinVerifyControlsBar: View {
    @Binding var mode: OnionSkinOverlayMode
    @Binding var opacity: Double
    let hasReferenceFrame: Bool
    let isCapturingFrame: Bool
    let onPinCurrentFrame: () -> Void
    let onClearReferenceFrame: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        HStack(spacing: Space.sm) {
            Label("Onion-Skin", systemImage: "square.2.layers.3d")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.accentText)

            AdaptiveOptionPicker(
                "Mode",
                options: OnionSkinOverlayMode.allCases,
                selection: $mode,
                help: "Overlay a pinned reference frame or a translucent subtitle alignment band"
            ) { $0.title }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            HStack(spacing: Space.xs) {
                Text("Opacity")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $opacity, in: 0.15...0.85)
                    .controlSize(.small)
                    .frame(width: 96)
                    .accessibilityLabel("Onion-skin overlay opacity")
                Text("\(Int((opacity * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }

            if mode == .referenceFrame {
                Button {
                    onPinCurrentFrame()
                } label: {
                    Label(
                        isCapturingFrame ? "Pinning…" : (hasReferenceFrame ? "Re-Pin Frame" : "Pin Frame"),
                        systemImage: "pin"
                    )
                    .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isCapturingFrame)
                .help("Capture the current playback frame as the onion-skin reference image")

                if hasReferenceFrame {
                    Button("Clear") {
                        onClearReferenceFrame()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Clear the pinned onion-skin reference frame")
                }
            }

            Spacer(minLength: 0)

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Disable Onion-Skin Verify")
            .help("Turn off Onion-Skin Verify")
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .background(Surface.card, in: shape)
        .overlay {
            shape.strokeBorder(Surface.hairline, lineWidth: 1)
        }
    }
}

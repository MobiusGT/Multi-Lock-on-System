import MultiLockOnSystemKit
import SwiftUI

/// Visual verification gallery for the 3 custom DesignKit controls defined in `design/KIT.md`.
/// Launched via `APP_KIT_GALLERY=1` or captured automatically in `Snapshot.swift` (`kit-gallery`).
struct KitGalleryView: View {
    @State private var sampleSelection: OverlayRegionSelection = .bottomZone
    private let sampleFrame: CGImage? = SyntheticFrameRenderer.render(
        displayAspectRatio: 16.0 / 9.0,
        timestamp: 18.120,
        jobTitle: "Episode_01_1080p_HEVC.mkv"
    )
    private let sampleMasks: [ExclusionMask] = [
        ExclusionMask(label: "Mask 1", rect: .defaultExclusionMask),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("DesignKit Gallery")
                        .font(.title2.weight(.semibold))
                    Text("All custom controls across rest, hover, selected, dragging, focused, and disabled states.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .gridProbe("gallery-header", area: "gallery")

                SectionCard {
                    VStack(alignment: .leading, spacing: Space.md) {
                        HStack(alignment: .firstTextBaseline) {
                            Label("1. VideoCropOverlay", systemImage: "crop")
                                .font(.headline)
                            Spacer()
                            Text("Bottom Zone • Top (\\an8) • Red Hatched Exclusion Mask")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: Space.md),
                                GridItem(.flexible(), spacing: Space.md),
                                GridItem(.flexible(), spacing: Space.md),
                            ],
                            spacing: Space.md
                        ) {
                            ForEach(KitPartState.allCases) { state in
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    Text(state.title)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)

                                    ZStack {
                                        Surface.videoCanvas
                                        if let sampleFrame {
                                            Image(decorative: sampleFrame, scale: 1.0)
                                                .resizable()
                                                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                                                .overlay {
                                                    VideoCropOverlay(
                                                        bottomZone: .defaultBottomZone,
                                                        hasTopZone: true,
                                                        topZone: .defaultTopZone,
                                                        exclusionMasks: sampleMasks,
                                                        codedWidth: 1920,
                                                        codedHeight: 1080,
                                                        selection: $sampleSelection,
                                                        onCommitBottomZone: { _ in },
                                                        onCommitTopZone: { _ in },
                                                        onCommitExclusionMask: { _, _ in },
                                                        onToggleTopZone: {},
                                                        onAddExclusionMask: {},
                                                        onRemoveExclusionMask: { _ in }
                                                    )
                                                    .environment(\.kitForcedState, state)
                                                }
                                        }
                                    }
                                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                            .strokeBorder(Surface.hairline, lineWidth: 1)
                                    )
                                }
                            }
                        }
                    }
                }
                .gridProbe("gallery-overlay", area: "gallery")

                SectionCard {
                    VStack(alignment: .leading, spacing: Space.md) {
                        HStack(alignment: .firstTextBaseline) {
                            Label("2. OCRDiffStrip", systemImage: "arrow.left.arrow.right")
                                .font(.headline)
                            Spacer()
                            Text("Word & Character Diff • Engine A vs. Engine B")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        VStack(alignment: .leading, spacing: Space.sm) {
                            ForEach([KitPartState.rest, .hover, .selected, .focused, .disabled], id: \.self) { state in
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    Text(state.title)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    OCRDiffStrip(
                                        engineAText: "l'll lock on to CeIestial Being now.",
                                        engineBText: "I'll lock on to Celestial Being now."
                                    )
                                    .environment(\.kitForcedState, state)
                                }
                            }
                        }
                    }
                }
                .gridProbe("gallery-diff-strip", area: "gallery")
            }
            .padding(Space.margin)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .gridArea("gallery")
        }
        .noInitialFocus()
    }
}

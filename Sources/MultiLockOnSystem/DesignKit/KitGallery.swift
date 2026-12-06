import MultiLockOnSystemKit
import SwiftUI

/// Visual verification gallery for the 3 custom DesignKit controls defined in `design/KIT.md`.
/// Launched via `APP_KIT_GALLERY=1` or captured automatically in `Snapshot.swift` (`kit-gallery`).
struct KitGalleryView: View {
    @State private var sampleSelection: OverlayRegionSelection = .bottomZone
    @State private var sampleCompareText: String = "We're not retreating this time."
    @State private var sampleReadyPlayer: MPVPlayerController = {
        let c = MPVPlayerController(autoInitialize: false)
        c.setPreviewState(
            probe: MPVLibraryProbeResult(
                sourceKind: .iina,
                dylibPath: MPVLibraryResolver.iinaDylibPath,
                hostAppVersion: "1.5.1",
                runtimeVersion: "mpv v0.40.0"
            ),
            videoTitle: nil
        )
        return c
    }()
    @State private var sampleMissingPlayer: MPVPlayerController = {
        let c = MPVPlayerController(autoInitialize: false)
        c.setPreviewState(probe: MPVLibraryProbeResult(sourceKind: .missing))
        return c
    }()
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

                SectionCard {
                    VStack(alignment: .leading, spacing: Space.md) {
                        HStack(alignment: .firstTextBaseline) {
                            Label("3. STTCompareCard", systemImage: "captions.bubble")
                                .font(.headline)
                            Spacer()
                            Text("4-Layer Aligned Editor • Original / Romanized / English STT")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        STTCompareCard(
                            index: 7,
                            startMs: 56_800,
                            endMs: 60_950,
                            cropImage: sampleFrame,
                            editedText: $sampleCompareText,
                            isItalic: true,
                            isTopZone: false,
                            isDualSpeaker: false,
                            isTypeset: false,
                            isVerified: false,
                            flagReasons: ["STT Meaning Divergence", "Translation QA"],
                            sttOriginal: "今回は絶対に退かない。",
                            sttRomanized: "Konkai wa zettai ni hikanai.",
                            sttEnglish: "This time we will never back down.",
                            qaSuggestion: "This time, we will never back down.",
                            layers: STTLayerVisibility(),
                            isSelected: true,
                            isPlayingAudio: false,
                            isEditorFocused: nil,
                            focusID: nil,
                            onSelect: {},
                            onInspectFrame: {},
                            onToggleAudio: {},
                            onNudgeStart: { _ in },
                            onNudgeEnd: { _ in },
                            onVerify: {},
                            onToggleItalic: {},
                            onToggleTopZone: {},
                            onToggleDualSpeaker: {},
                            onToggleTypeset: {},
                            onSplit: {},
                            onMergeNext: {},
                            onDelete: {},
                            onCopySTTToEditor: { _ in },
                            onInsertSTTBelow: { _ in }
                        )
                    }
                }
                .gridProbe("gallery-stt-card", area: "gallery")

                SectionCard {
                    VStack(alignment: .leading, spacing: Space.md) {
                        HStack(alignment: .firstTextBaseline) {
                            Label("4. MPVPlayerView", systemImage: "play.tv")
                                .font(.headline)
                            Spacer()
                            Text("Embedded-Only libmpv • IINA Auto-Reuse + Homebrew mpv Fallback")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack(alignment: .top, spacing: Space.md) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Engine Ready (IINA libmpv)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                MPVPlayerView(
                                    controller: sampleReadyPlayer,
                                    activeCueStartMs: 72_400,
                                    activeCueEndMs: 75_100,
                                    onSetStartFromPlayhead: { _ in },
                                    onSetEndFromPlayhead: { _ in },
                                    onAttachVideo: {}
                                )
                            }

                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Missing Engine Setup Fallback")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                MPVPlayerView(
                                    controller: sampleMissingPlayer,
                                    canInstallHomebrewMPV: true,
                                    onInstallHomebrewMPV: {},
                                    onOpenDependenciesSettings: {}
                                )
                            }
                        }
                    }
                }
                .gridProbe("gallery-mpv-player", area: "gallery")

                SectionCard {
                    VStack(alignment: .leading, spacing: Space.md) {
                        HStack(alignment: .firstTextBaseline) {
                            Label("5. AudioWaveformStripView", systemImage: "waveform")
                                .font(.headline)
                            Spacer()
                            Text("8–10 s Envelope • Shot-Cut Snapping (±120 ms) • Draggable Handles")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        AudioWaveformStripView(
                            window: AudioWaveformWindow.syntheticPreview(windowStartMs: 69_400, windowEndMs: 78_100),
                            activeStartMs: 72_400,
                            activeEndMs: 75_100,
                            playheadMs: 73_650,
                            sceneCutMs: [71_200, 72_400, 75_900],
                            neighborSpans: [
                                WaveformNeighborSpan(id: UUID(), startMs: 69_600, endMs: 71_800, label: "#11"),
                                WaveformNeighborSpan(id: UUID(), startMs: 76_100, endMs: 77_900, label: "#13"),
                            ],
                            isLoading: false,
                            errorMessage: nil,
                            onSeek: { _ in },
                            onCommitTiming: { _, _ in }
                        )
                    }
                }
                .gridProbe("gallery-waveform-strip", area: "gallery")
            }
            .padding(Space.margin)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .gridArea("gallery")
        }
        .noInitialFocus()
    }
}

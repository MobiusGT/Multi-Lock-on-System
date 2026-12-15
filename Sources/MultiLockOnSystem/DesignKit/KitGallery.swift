import MultiLockOnSystemKit
import SwiftUI

/// Visual verification gallery for the custom DesignKit controls defined in `design/KIT.md` plus the
/// specialized player, collision, menu bar, Dialogue Polisher, and chapter preview parts.
/// Every player here runs in silent preview state (no media I/O) and is torn down when the gallery closes.
/// Launched via `APP_KIT_GALLERY=1` or captured automatically in `Snapshot.swift` (`kit-gallery`).
struct KitGalleryView: View {
    @State private var sampleSelection: OverlayRegionSelection = .bottomZone
    @State private var sampleCompareText: String = "We're not retreating this time."
    @State private var sampleLoadedPlayer: PsychoFramePlayerController = {
        let c = PsychoFramePlayerController(audioOutputEnabled: false)
        c.setPreviewState(
            videoTitle: "Episode_01_1080p_HEVC.mkv",
            currentMs: 72_400,
            durationMs: 1_440_000,
            isPlaying: false,
            isInterlaced: true,
            colorMismatch: ASSMatrixMismatch(scriptMatrix: "BT.709", videoMatrix: "BT.601")
        )
        return c
    }()
    @State private var sampleEmptyPlayer: PsychoFramePlayerController = {
        let c = PsychoFramePlayerController(audioOutputEnabled: false)
        c.setPreviewState(videoTitle: nil)
        return c
    }()
    @State private var sampleChapterPlayer: PsychoFramePlayerController = {
        let c = PsychoFramePlayerController(audioOutputEnabled: false)
        c.setPreviewState(videoTitle: "Episode_01_1080p_HEVC.mkv", currentMs: 90_000, durationMs: 1_440_000)
        return c
    }()
    /// Normalized (0...1) libass boxes: two overlapping dialogue lines, a sign outside 5% title safe, and a clear sign.
    private let sampleCollisionBoxes: [CGRect] = [
        CGRect(x: 0.22, y: 0.78, width: 0.56, height: 0.08), // grid: ok normalized 0...1 video fraction
        CGRect(x: 0.30, y: 0.83, width: 0.40, height: 0.07), // grid: ok normalized 0...1 video fraction
        CGRect(x: 0.30, y: 0.02, width: 0.40, height: 0.06), // grid: ok normalized 0...1 video fraction
        CGRect(x: 0.62, y: 0.14, width: 0.28, height: 0.06), // grid: ok normalized 0...1 video fraction
    ]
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
                            Label("4. PsychoFramePlayerView", systemImage: "play.tv")
                                .font(.headline)
                            Spacer()
                            Text("Embedded PsychoFrame Metal Viewport • Floating Liquid Glass Chrome")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack(alignment: .top, spacing: Space.md) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Loaded Preview (Deinterlace + Matrix QC)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                PsychoFramePlayerView(
                                    controller: sampleLoadedPlayer,
                                    activeCueStartMs: 72_400,
                                    activeCueEndMs: 75_100,
                                    onSetStartFromPlayhead: { _ in },
                                    onSetEndFromPlayhead: { _ in },
                                    onAttachVideo: {}
                                )
                            }

                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("No Video Attached")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                PsychoFramePlayerView(
                                    controller: sampleEmptyPlayer,
                                    onAttachVideo: {}
                                )
                            }
                        }
                    }
                }
                .gridProbe("gallery-psychoframe-player", area: "gallery")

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

                collisionOverlaySection
                menuBarMonitorSection
                dialoguePolishSection
                chapterPreviewSection
            }
            .padding(Space.margin)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .gridArea("gallery")
        }
        .noInitialFocus()
        .onDisappear {
            let players = [sampleLoadedPlayer, sampleEmptyPlayer, sampleChapterPlayer]
            Task { for player in players { await player.teardown() } }
        }
    }

    private func sectionHeader(_ title: String, symbol: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(title, systemImage: symbol)
                .font(.headline)
            Spacer()
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func legendItem(_ title: String, color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: "square.fill")
                .foregroundStyle(color)
                .accessibilityHidden(true)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var collisionOverlaySection: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                sectionHeader(
                    "6. SubtitleCollisionOverlay",
                    symbol: "square.on.square.dashed",
                    detail: "libass Box Collisions • 5% Title Safe • Preview Boxes"
                )

                ZStack {
                    Surface.videoCanvas
                    if let sampleFrame {
                        Image(decorative: sampleFrame, scale: 1.0)
                            .resizable()
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    }
                    GeometryReader { proxy in
                        SubtitleCollisionOverlay(
                            previewBoxes: sampleCollisionBoxes,
                            videoContentRect: CGRect(origin: .zero, size: proxy.size)
                        )
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: 560)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(Surface.hairline, lineWidth: 1)
                )

                HStack(spacing: Space.lg) {
                    legendItem("Overlapping boxes", color: KitInk.exclusionMask)
                    legendItem("Outside 5% title safe", color: Surface.warning)
                    legendItem("Clear", color: KitInk.topZone)
                }
            }
        }
        .gridProbe("gallery-collision-overlay", area: "gallery")
    }

    private var menuBarMonitorSection: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                sectionHeader(
                    "7. MenuBarMonitorView",
                    symbol: "menubar.rectangle",
                    detail: "Leaf-Isolated Progress • Idle & Batch States"
                )

                HStack(alignment: .top, spacing: Space.md) {
                    ForEach(Array(menuBarSamples.enumerated()), id: \.offset) { _, sample in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(sample.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            MenuBarMonitorView(preview: sample.preview)
                                .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                        .strokeBorder(Surface.hairline, lineWidth: 1)
                                )
                        }
                    }
                }
            }
        }
        .gridProbe("gallery-menu-bar-monitor", area: "gallery")
    }

    private var menuBarSamples: [(title: String, preview: MenuBarMonitorPreview)] {
        [
            ("Idle", MenuBarMonitorPreview(totalJobs: 6, pendingJobs: 0, run: .idle)),
            ("Batch Running", MenuBarMonitorPreview(
                totalJobs: 6,
                pendingJobs: 3,
                run: MenuBarRunState(isActive: true, isBatchRunning: true, isRateLimited: false),
                fraction: 0.62,
                episodeTitle: "Episode_02_1080p_HEVC.mkv",
                stageSummary: "Stage 2 Vision OCR",
                batchLabel: "Job 2 of 4",
                detail: "Stage 2 Vision OCR · Sheet 2 / 3"
            )),
        ]
    }

    private var dialoguePolishSection: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                sectionHeader(
                    "8. DialoguePolishOptionCard",
                    symbol: "text.badge.star",
                    detail: "Tone Badge • Live CPS • Preserved .ass Tags"
                )

                HStack(alignment: .top, spacing: Space.md) {
                    DialoguePolishOptionCard(
                        option: LinePolishSuggestion(
                            text: "This time, we never back down.",
                            tone: "Tight (CPS)",
                            note: "Trims the line to stay under 20 CPS."
                        ),
                        durationMs: 4_150,
                        hasPreservedTags: false,
                        onApply: {}
                    )
                    DialoguePolishOptionCard(
                        option: LinePolishSuggestion(
                            text: "Not this time. This time, we stand our ground and we never, ever back down!",
                            tone: "Character Voice",
                            note: "Keeps the speaker's resolve; reattaches the italic override tag."
                        ),
                        durationMs: 2_400,
                        hasPreservedTags: true,
                        onApply: {}
                    )
                }
            }
        }
        .gridProbe("gallery-dialogue-polish", area: "gallery")
    }

    private var chapterPreviewSection: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                sectionHeader(
                    "9. ChapterPreviewStrip",
                    symbol: "list.bullet.rectangle",
                    detail: "Export MKV Chapters • First 30s Range Preview"
                )

                ChapterPreviewStrip(
                    player: sampleChapterPlayer,
                    preview: ActiveChapterPreview(
                        chapterID: UUID(),
                        chapterTitle: "Part A",
                        segment: .first30s,
                        startMs: 90_000,
                        endMs: 120_000
                    ),
                    previewFrame: sampleFrame,
                    onStop: {}
                )
                .frame(maxWidth: 560)
            }
        }
        .gridProbe("gallery-chapter-preview", area: "gallery")
    }
}

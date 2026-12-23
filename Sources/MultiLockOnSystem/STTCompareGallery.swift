import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 18b Gallery

/// STT Compare one line at a time, like Finder's gallery: the video at that line, its text, and a strip with every line
/// below. The video is as large as it can be in its own shape, and the parts around it take up the rest of the page.
struct STTCompareGallery: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let layers: STTLayerVisibility
    let warning: CueHygieneIndex.Warning?
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    let select: @MainActor (UUID) -> Void
    let step: @MainActor (Int) -> Void
    let lineActions: CueLineActions
    /// Tells this gallery's video from the one of a page that is about to go away.
    @State private var owner = UUID()
    @State private var stillAspect: Double?

    /// Another line, or another video for the same line.
    private struct Shown: Equatable {
        let line: UUID
        let source: MediaSource?
    }

    /// The shape of the open video. Until it is open, or without one, the still frame decides.
    private var aspectRatio: Double {
        if model.isGalleryVideoReady, let size = model.galleryPlayer.probeResult?.displaySize, size.height > 0 {
            return Double(size.width) / Double(size.height)
        }
        return stillAspect ?? model.fetchJob(uid: cue.jobUID)?.probedMediaInfo.displayAspectRatioValue ?? 16 / 9
    }

    static func layout(in size: CGSize, aspectRatio: Double) -> GalleryLayoutSolver.Layout {
        GalleryLayoutSolver(
            containerSize: size, mediaAspectRatio: aspectRatio, minEditorWidth: LayoutMetric.stageEditorMinWidth,
            minEditorHeight: LayoutMetric.stageEditorHeight, transportHeight: LayoutMetric.galleryTransportHeight,
            captionHeight: LayoutMetric.galleryCaptionHeight, filmstripHeight: Filmstrip.minHeight,
            maxFilmstripGrowth: LayoutMetric.filmstripMaxGrowth, spacing: Space.md
        ).layout
    }

    var body: some View {
        GeometryReader { proxy in
            let aspectRatio = aspectRatio, layout = Self.layout(in: proxy.size, aspectRatio: aspectRatio)
            VStack(alignment: .leading, spacing: Space.md) {
                CueStageView(
                    cue: cue, rows: rows, layers: layers, warning: warning, track: $track, focus: $focus, spelling: spelling, step: step,
                    lineActions: lineActions,
                    size: CueStageSize(
                        placement: layout.placement, pictureWidth: layout.media.width, editor: layout.editor,
                        hasCaption: layout.hasCaption, panelHeight: layout.panelHeight, spacing: Space.md
                    )
                ) {
                    GalleryVideoView(cue: cue, next: rows.element(after: cue), size: layout.media) { stillAspect = $0 }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .gridProbe("stt-stage", area: "page")
                Filmstrip(rows: rows, selected: cue.uid, growth: layout.filmstripGrowth, aspectRatio: aspectRatio, select: select)
                    .gridProbe("stt-filmstrip", area: "page")
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: Shown(line: cue.uid, source: model.theaterQCMediaSource(for: .job(cue.jobUID))), initial: true) {
            model.showGalleryVideo(for: cue, owner: owner)
        }
        // The arrow keys can go on to another line while the video opens.
        .onChange(of: model.isGalleryVideoReady) { model.holdGalleryVideo() }
        .onDisappear { model.closeGalleryVideo(owner: owner) }
    }
}

/// The video at the start of its line, with its controls below, so they never cover subtitles that are part of the picture.
/// They fade while the video plays and the pointer rests, as in Theater QC.
private struct GalleryVideoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    let cue: SubtitleCue
    let next: SubtitleCue?
    let size: CGSize
    let onStillAspect: @MainActor (Double) -> Void
    @State private var controls = TheaterQCControls()

    var body: some View {
        let player = model.galleryPlayer, isReady = model.isGalleryVideoReady
        let canHide = player.isPlaying && !voiceOverEnabled && (!GridProbes.enabled || TheaterQCControls.hidesInSnapshots)
        VStack(spacing: Space.sm) {
            ZStack {
                if model.galleryVideo?.state == .opened {
                    PsychoFrameViewport(controller: player.engine)
                        .accessibilityLabel("Video at line \(cue.index)")
                }
                // Stands in until the first frame is there, and for a video that cannot be opened.
                if !isReady { CueStillFrame(cue: cue, next: next, onAspectRatio: onStillAspect) }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .gridProbe("stt-picture", area: "page", edge: "=stt-picture")
            Group {
                if let problem {
                    Label(problem, systemImage: "video.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    GalleryTransport(player: player, cue: cue, isEnabled: isReady, isCompact: size.width < LayoutMetric.sheetRegular)
                        .modifier(TheaterQCAutoHide(controls: controls, bar: .bottom))
                }
            }
            .frame(height: Space.xxl)
        }
        .contentShape(.rect)
        .kitMotion(.smooth, value: controls.isVisible)
        .onContinuousHover { if case .active(let point) = $0 { controls.pointerMoved(to: point) } }
        .task(id: [canHide, controls.isVisible]) { await controls.run(canHide: canHide) }
    }

    private var problem: String? {
        guard let video = model.galleryVideo else { return nil }
        if video.state == .missing {
            return video.source == nil ? "This source has no video to play." : "Video not found."
        }
        let player = model.galleryPlayer
        return video.state == .opened && !player.isFileLoaded && !player.isLoadingMedia ? player.statusNote : nil
    }
}

private struct GalleryTransport: View {
    @Environment(AppModel.self) private var model
    let player: PsychoFramePlayerController
    let cue: SubtitleCue
    let isEnabled: Bool
    let isCompact: Bool

    var body: some View {
        HStack(spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                TheaterPlayPauseButton(player: player) { model.toggleGalleryPlayback() }
                Button("Replay Line", systemImage: "arrow.counterclockwise") { model.replayGalleryLine(cue) }
                    .help("Play this line once from its start")
                Button("Back 5 Seconds", systemImage: "gobackward.5") { player.seek(byMs: -AppModel.theaterQCJumpMs) }
                    .help("Go back 5 seconds")
            }
            .labelStyle(.iconOnly)
            .theaterQCBarButtons()
            .controlSize(.small)
            .disabled(!isEnabled)
            TheaterQCScrubber(
                clock: player.clock, durationMs: player.durationMs, tickMs: [],
                highlightedRanges: [TheaterPlaybackRange(startMs: cue.startMs, endMs: cue.endMs)],
                isPlaying: false, isEnabled: isEnabled, showsTotal: !isCompact, help: "Drag to scrub. The bar marks this line",
                onScrub: { player.seekCoalesced(toSeconds: Double($0) / 1_000, exact: false) },
                onCommit: { player.seek(toMs: $0) }
            )
            PsychoFrameVolumeControl(controller: player, isDisabled: !isEnabled, showsSlider: !isCompact)
        }
    }
}

/// A picture of every line. Only the pictures in sight are loaded, and the loader keeps a limited number.
private struct Filmstrip: View {
    let rows: [SubtitleCue]
    let selected: UUID
    /// How much taller than their smallest size the pictures are.
    let growth: CGFloat
    let aspectRatio: Double
    let select: @MainActor (UUID) -> Void
    @State private var clicked: UUID?

    /// A scroll bar that always shows takes room of its own.
    static var minHeight: CGFloat {
        let bar = NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return LayoutMetric.filmstripHeight + (bar / 4).rounded(.up) * 4
    }

    var body: some View {
        let height = LayoutMetric.filmstripPictureHeight + growth
        let picture = CGSize(width: (height * min(max(aspectRatio, 1), 2.4)).rounded(), height: height)
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Space.sm) {
                    ForEach(rows, id: \.uid) { cue in
                        FilmstripPicture(cue: cue, size: picture, isSelected: cue.uid == selected) {
                            clicked = cue.uid
                            select(cue.uid)
                        }
                        .id(cue.uid)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.automatic)
            .frame(height: Self.minHeight + growth, alignment: .top)
            .onChange(of: selected, initial: true) {
                // A clicked picture is in sight already, so the strip stays where it is.
                if clicked != selected { proxy.scrollTo(selected, anchor: .center) }
                clicked = nil
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Every line")
    }
}

private struct FilmstripPicture: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    let size: CGSize
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        Button(action: select) {
            VStack(spacing: Space.xs) {
                ZStack {
                    Surface.videoCanvas
                    CueStillImage(descriptor: model.stillDescriptor(for: cue), part: .frame) {
                        Image(systemName: "photo").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .overlay(shape.strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: isSelected ? 2 : 1))
                HStack(spacing: 2) {
                    Text(cue.numberLabel).monospacedDigit()
                    if cue.zoneRaw == ZoneKind.top.rawValue {
                        Image(systemName: "arrow.up.to.line").foregroundStyle(Surface.info)
                    }
                    if cue.isTaggedSign {
                        Image(systemName: "signpost.right.fill").foregroundStyle(Surface.sign)
                    }
                    if !cue.song.isEmpty {
                        Image(systemName: cue.song.isKaraoke ? "music.mic" : "music.note").foregroundStyle(Surface.song)
                    }
                }
                .font(.caption2.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Palette.accentText : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Line \(cue.index)\(cue.isTaggedSign ? ", sign" : "")\(cue.song.label.map { ", \($0)" } ?? ""): \(cue.editedText)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(cue.editedText.isEmpty ? "Show line \(cue.index)" : cue.editedText)
    }
}

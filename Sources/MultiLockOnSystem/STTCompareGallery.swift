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
    let hygiene: CueHygieneIndex
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    /// The lines that are selected together. Empty while only the one in view is.
    let picked: Set<UUID>
    /// What there is to know about the episode.
    let notices: [EpisodeNotice]
    /// A click on a picture of the filmstrip, with the keys that are held.
    let click: @MainActor (UUID) -> Void
    let step: @MainActor (Int) -> Void
    let lineActions: CueLineActions
    /// The keys that are held during a click. A test holds them this way, because it has no keyboard.
    static var heldKeys: @MainActor () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }

    static func layout(in size: CGSize, aspectRatio: Double, hasNotice: Bool = false) -> GalleryLayoutSolver.Layout {
        GalleryLayoutSolver(
            containerSize: size, mediaAspectRatio: aspectRatio, minEditorWidth: LayoutMetric.stageEditorMinWidth,
            minEditorHeight: LayoutMetric.stageEditorHeight, noticeHeight: hasNotice ? LayoutMetric.stageNoticeHeight : 0,
            noticeEditorWidth: LayoutMetric.stageNoticeEditorWidth, transportHeight: LayoutMetric.galleryTransportHeight,
            captionHeight: LayoutMetric.galleryCaptionHeight, filmstripHeight: Filmstrip.minHeight,
            maxFilmstripGrowth: LayoutMetric.filmstripMaxGrowth, spacing: Space.md
        ).layout
    }

    var body: some View {
        GeometryReader { proxy in
            let aspectRatio = model.lineVideoAspectRatio(of: cue), layout = Self.layout(in: proxy.size, aspectRatio: aspectRatio, hasNotice: !notices.isEmpty)
            VStack(alignment: .leading, spacing: Space.md) {
                CueStageView(
                    cue: cue, rows: rows, layers: layers, hygiene: hygiene, track: $track, focus: $focus, spelling: spelling, step: step,
                    lineActions: lineActions, notices: notices,
                    size: CueStageSize(
                        placement: layout.placement, pictureWidth: layout.media.width, editor: layout.editor,
                        hasCaption: layout.hasCaption, panelHeight: layout.panelHeight, spacing: Space.md
                    )
                ) {
                    LineVideoView(cue: cue, size: layout.media, probe: "stt-picture", area: "page")
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .gridProbe("stt-stage", area: "page")
                Filmstrip(
                    rows: rows, selected: cue.uid, picked: picked, growth: layout.filmstripGrowth, aspectRatio: aspectRatio, click: click
                )
                    .gridProbe("stt-filmstrip", area: "page")
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(LineVideoOwner(cue: cue))
    }
}

// MARK: - The video of a line

extension EnvironmentValues {
    /// 19d-2: the view that a video of a line belongs to, as `GalleryVideo` knows it.
    @Entry var lineVideoOwner: UUID?
}

/// Opens the video of the line in view, follows it to other lines, and closes the video when the view goes away. The gallery, the
/// frame sheet and 19d-2 the sheet of the karaoke animations take turns with one player.
struct LineVideoOwner: ViewModifier {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue?
    /// The sheet that opens over all the others.
    var isAnimationSheet = false
    /// Tells this view's video from the one of a view that is about to go away.
    @State private var owner = UUID()

    /// Another line, or another video for the same line.
    private struct Shown: Equatable {
        let line: UUID
        let source: MediaSource?
    }

    func body(content: Content) -> some View {
        let isAway = !isAnimationSheet && model.subReviewTools.animations.editing != nil, cue = isAway ? nil : cue
        content
            .environment(\.lineVideoOwner, owner)
            .onChange(of: cue.map { Shown(line: $0.uid, source: model.theaterQCMediaSource(for: .job($0.jobUID))) }, initial: true) {
                if let cue { model.showGalleryVideo(for: cue, owner: owner) }
            }
            // The arrow keys can go on to another line while the video opens.
            .onChange(of: model.isGalleryVideoReady) { model.holdGalleryVideo() }
            .onDisappear { model.closeGalleryVideo(owner: owner) }
    }
}

/// The video at the start of its line, with its controls below, so they never cover subtitles that are part of the picture.
/// They fade while the video plays and the pointer rests, as in Theater QC. `LineVideoOwner` opens it.
///
/// 19c: only the live video ever shows here. On the way to a line it is dark instead of showing the line before, and a video that
/// cannot be opened says **Media Offline**. A pinch or the scroll wheel zooms it, a drag moves it, and the line is drawn on it.
struct LineVideoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.lineVideoOwner) private var owner
    let cue: SubtitleCue
    /// The size of the picture. Without one, it takes all the room above the controls.
    var size: CGSize?
    let probe: String
    let area: String
    /// 20s: shows the line in this track above or below the picture, and nothing on it. Nil draws the line on the picture.
    var bandTrack: HonorificTrack?
    @State private var controls = TheaterQCControls()
    @State private var zoom = VideoZoom()
    @State private var width: CGFloat = 0

    var body: some View {
        // 19d-2: a player has one picture. While a sheet shows it, the page below stays dark, or both would take it from each other.
        let isAway = model.isGalleryVideoAway(from: owner)
        let player = model.galleryPlayer, isReady = model.isGalleryVideoReady && !isAway, problem = problem
        let canHide = player.isPlaying && !voiceOverEnabled && (!GridProbes.enabled || TheaterQCControls.hidesInSnapshots)
        // The picture keeps its identity with and without bands, so switching never opens the video again.
        let bandTrack = problem == nil ? bandTrack : nil
        VStack(spacing: Space.sm) {
            LineBandLayout {
                if let bandTrack { LineBand(cue: cue, track: bandTrack, edge: .top) }
                ZStack {
                    Surface.videoCanvas
                    if problem != nil {
                        MissingLineVideo(cue: cue)
                    } else if model.galleryVideo?.state == .opened, !isAway {
                        PsychoFrameViewport(controller: player.engine)
                            .accessibilityElement()
                            .accessibilityLabel("Video at line \(cue.index)")
                            .accessibilityZoomAction { zoom.magnify(by: $0.direction == .zoomIn ? VideoZoom.step : 1 / VideoZoom.step) }
                            .onAppear { zoom.attach(to: player.engine) }
                            .onDisappear { zoom.reset() }
                        if bandTrack == nil { LineSubtitles(cue: cue) }
                        // Until the player is at the line, its picture is the one of another line.
                        Surface.videoCanvas
                            .opacity(isReady && model.galleryVideo?.isAtLine == true ? 0 : 1)
                            .allowsHitTesting(false)
                    }
                    if problem == nil, !isAway {
                        if isReady {
                            VideoZoomSurface(zoom: zoom)
                        } else {
                            ProgressView("Opening video…")
                                .controlSize(.small)
                                .environment(\.colorScheme, .dark)
                        }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isReady, problem == nil { VideoZoomReset(zoom: zoom) }
                }
                if let bandTrack { LineBand(cue: cue, track: bandTrack, edge: .bottom) }
            }
            .frame(width: size?.width, height: size?.height)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .gridProbe(probe, area: area, edge: "=\(probe)")
            Group {
                if let problem {
                    Label(problem, systemImage: "video.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    LineVideoTransport(player: player, cue: cue, isEnabled: isReady, width: width)
                        .modifier(TheaterQCAutoHide(controls: controls, bar: .bottom))
                }
            }
            .frame(height: Space.xxl)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(.rect)
        .kitMotion(.smooth, value: controls.isVisible)
        .onContinuousHover { if case .active(let point) = $0 { controls.pointerMoved(to: point) } }
        .task(id: [canHide, controls.isVisible]) { await controls.run(canHide: canHide) }
        // Every line opens with its whole picture.
        .onChange(of: cue.uid) { zoom.reset() }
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

// MARK: - 20s Bands

/// The picture, or the picture between two bands of the same height. All of it stays as large as before.
nonisolated struct LineBandLayout: Layout {
    static func bandHeight(in height: CGFloat) -> CGFloat {
        min(LayoutMetric.theaterBandMaxHeight, max(LayoutMetric.theaterBandMinHeight, (height * 0.15 / Space.xs).rounded() * Space.xs))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let band = subviews.count == 3 ? min(Self.bandHeight(in: bounds.height), bounds.height / 3) : 0
        var y = bounds.minY
        for (place, view) in subviews.enumerated() {
            let height = subviews.count == 3 && place != 1 ? band : bounds.height - 2 * band
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }
}

/// One band of **Bands**. A line at the top and a sign are in the upper one, like in Theater QC. A view of its own, because it
/// follows every letter and the video does not have to.
private struct LineBand: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    let track: HonorificTrack
    let edge: VerticalEdge

    var body: some View {
        VStack(spacing: 0) {
            // Two speakers have a row each.
            ForEach(lines) { line in
                Text(line.visibleText)
                    .font(.title2.weight(.medium))
                    .italic(line.isItalic)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.videoCanvas)
        .environment(\.colorScheme, .dark)
    }

    private var lines: [TheaterQCCueLine] {
        guard !cue.isNoise else { return [] }
        let span = TheaterQCCueSpan(model.exportCue(of: cue, in: track), id: cue.uid)
        let isTop = span.placement != .bottom || span.text.contains(/\\an[789]\b/)
        return isTop == (edge == .top) ? span.lines : []
    }
}

/// **Media Offline** in the place of a video that cannot be opened.
private struct MissingLineVideo: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    @State private var frame: MissingFrame?

    var body: some View {
        ZStack { if let frame { MissingFramePanel(frame: frame) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: frame?.summary ?? ""))
            .task(id: cue.uid) {
                let found = await model.missingFrame(for: cue)
                if !Task.isCancelled { frame = found }
            }
    }
}

private struct LineVideoTransport: View {
    @Environment(AppModel.self) private var model
    let player: PsychoFramePlayerController
    let cue: SubtitleCue
    let isEnabled: Bool
    let width: CGFloat
    /// Below this, the frame steps are left to the comma and period keys.
    private var showsFrameSteps: Bool { width >= LayoutMetric.sheetRegular }
    /// Below this, the length of the video would cut the times short. The count of its frames is much shorter.
    private var showsTotal: Bool { width >= (frames == nil ? LayoutMetric.sheetWide : LayoutMetric.frameCountWidth) }
    /// 18o: the frames of the video, while STT Compare shows frames.
    private var frames: VideoFrameTimeline? {
        model.sttCompareTimingDisplay == .frames ? model.episodeFrames(of: cue.jobUID).timeline : nil
    }

    var body: some View {
        // With frames on screen, **Set Start** and **Set End** always have a place. In a narrow pane it is that of the jumps.
        let frames = frames, showsJumps = frames == nil || showsFrameSteps
        HStack(spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                TheaterPlayPauseButton(player: player) { model.toggleGalleryPlayback() }
                Button("Replay Line", systemImage: "arrow.counterclockwise") { model.replayGalleryLine(cue) }
                    .help("Play this line once from its start")
                if showsJumps {
                    Button("Back 5 Seconds", systemImage: "gobackward.5") { model.jumpGalleryVideo(byMs: -AppModel.theaterQCJumpMs) }
                        .help("Go back 5 seconds")
                }
                if showsFrameSteps {
                    Button("Previous Frame", systemImage: "backward.frame") { model.stepGalleryFrame(by: -1) }
                        .help("Go back one frame (,)")
                    Button("Next Frame", systemImage: "forward.frame") { model.stepGalleryFrame(by: 1) }
                        .help("Go forward one frame (.)")
                }
                if showsJumps {
                    Button("Forward 5 Seconds", systemImage: "goforward.5") { model.jumpGalleryVideo(byMs: AppModel.theaterQCJumpMs) }
                        .help("Go forward 5 seconds")
                }
                if frames != nil || showsFrameSteps { SetFrameEdgeButtons(cue: cue, isEnabled: isEnabled) }
            }
            .labelStyle(.iconOnly)
            .theaterQCBarButtons()
            .controlSize(.small)
            .disabled(!isEnabled)
            TheaterQCScrubber(
                clock: player.clock, durationMs: player.durationMs, tickMs: [],
                highlightedRanges: [TheaterPlaybackRange(startMs: cue.startMs, endMs: cue.endMs)],
                isPlaying: false, isEnabled: isEnabled, showsTotal: showsTotal, help: "Drag to scrub. The bar marks this line",
                frames: frames,
                onScrub: { model.scrubGalleryVideo(toMs: $0, isFinal: false) },
                onCommit: { model.scrubGalleryVideo(toMs: $0, isFinal: true) }
            )
            PsychoFrameVolumeControl(controller: player, isDisabled: !isEnabled, showsSlider: width >= LayoutMetric.sheetWide)
        }
    }
}

// MARK: - The filmstrip

/// A picture of every line. Only the pictures in sight are loaded, and the loader keeps a limited number.
///
/// 18k: it selects several lines as the list does. ⇧-click selects every line up to one, and ⌘-click adds or removes one.
private struct Filmstrip: View {
    let rows: [SubtitleCue]
    /// The line in view.
    let selected: UUID
    let picked: Set<UUID>
    /// How much taller than their smallest size the pictures are.
    let growth: CGFloat
    let aspectRatio: Double
    let click: @MainActor (UUID) -> Void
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
                        FilmstripPicture(cue: cue, size: picture, isActive: cue.uid == selected, isPicked: picked.contains(cue.uid)) {
                            clicked = cue.uid
                            click(cue.uid)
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
    /// The line in view.
    let isActive: Bool
    /// One of several selected lines.
    let isPicked: Bool
    let click: () -> Void

    var body: some View {
        let isSelected = isActive || isPicked, isTop = cue.zoneRaw == ZoneKind.top.rawValue
        let marks = (isTop ? [LineMark.top] : []) + (cue.isTaggedSign ? [.sign(comment: cue.signComment)] : []) + cue.song.marks
            + (cue.showsVisionDraft ? [.visionDraft] : [])
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        Button(action: click) {
            VStack(spacing: Space.xs) {
                ZStack {
                    Surface.videoCanvas
                    CueStillImage(descriptor: model.stillDescriptor(for: cue), part: .frame) {
                        Image(systemName: "photo").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .overlay(alignment: .topTrailing) {
                    if isPicked {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.callout)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Palette.onAccent, Palette.accent)
                            .padding(Space.xs)
                    }
                }
                // The line in view has the heaviest outline, also among others that are selected with it.
                .overlay(shape.strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: isActive ? (isPicked ? 4 : 2) : isPicked ? 2 : 1))
                HStack(spacing: 2) {
                    Text(cue.numberLabel).monospacedDigit()
                    ForEach(marks, id: \.self) { mark in
                        LineMarkGlyph(mark: mark)
                            .foregroundStyle(mark.tone.foreground)
                            .help(Text(verbatim: mark.help))
                    }
                }
                .font(.caption2.weight(isActive ? .bold : isPicked ? .semibold : .regular))
                .foregroundStyle(isSelected ? Palette.accentText : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Line \(cue.index)\(isTop ? ", top" : "")\(cue.isTaggedSign ? ", sign" : "")\(cue.song.label.map { ", \($0)" } ?? ""): \(cue.editedText)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(cue.editedText.isEmpty ? "Show line \(cue.index)" : cue.editedText)
    }
}

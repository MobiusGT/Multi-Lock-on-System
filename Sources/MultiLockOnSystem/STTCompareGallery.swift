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
    @State private var stillAspect: Double?

    /// The shape of the open video. Until it is open, or without one, the still frame decides.
    private var aspectRatio: Double {
        model.galleryAspectRatio ?? stillAspect ?? model.fetchJob(uid: cue.jobUID)?.probedMediaInfo.displayAspectRatioValue ?? 16 / 9
    }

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
            let aspectRatio = aspectRatio, layout = Self.layout(in: proxy.size, aspectRatio: aspectRatio, hasNotice: !notices.isEmpty)
            VStack(alignment: .leading, spacing: Space.md) {
                CueStageView(
                    cue: cue, rows: rows, layers: layers, warning: warning, track: $track, focus: $focus, spelling: spelling, step: step,
                    lineActions: lineActions, notices: notices,
                    size: CueStageSize(
                        placement: layout.placement, pictureWidth: layout.media.width, editor: layout.editor,
                        hasCaption: layout.hasCaption, panelHeight: layout.panelHeight, spacing: Space.md
                    )
                ) {
                    LineVideoView(cue: cue, next: rows.element(after: cue), size: layout.media, probe: "stt-picture", area: "page") {
                        stillAspect = $0
                    }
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

/// Opens the video of the line in view, follows it to other lines, and closes the video when the view goes away. The gallery and
/// the frame sheet take turns with one player.
struct LineVideoOwner: ViewModifier {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue?
    /// Tells this view's video from the one of a view that is about to go away.
    @State private var owner = UUID()

    /// Another line, or another video for the same line.
    private struct Shown: Equatable {
        let line: UUID
        let source: MediaSource?
    }

    func body(content: Content) -> some View {
        content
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
struct LineVideoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    let cue: SubtitleCue
    let next: SubtitleCue?
    /// The size of the picture. Without one, it takes all the room above the controls.
    var size: CGSize?
    let probe: String
    let area: String
    let onStillAspect: @MainActor (Double) -> Void
    @State private var controls = TheaterQCControls()
    @State private var width: CGFloat = 0

    var body: some View {
        let player = model.galleryPlayer, isReady = model.isGalleryVideoReady
        let canHide = player.isPlaying && !voiceOverEnabled && (!GridProbes.enabled || TheaterQCControls.hidesInSnapshots)
        let coversVideo = !isReady || model.galleryVideo?.isAtLine != true && !player.isPlaying
        VStack(spacing: Space.sm) {
            ZStack {
                if model.galleryVideo?.state == .opened {
                    PsychoFrameViewport(controller: player.engine)
                        .accessibilityLabel("Video at line \(cue.index)")
                }
                // Stands in until the player shows this line, and for a video that cannot be opened. It stays below the video's
                // controls all the time, because it also reads the frame of the next line ahead.
                CueStillFrame(cue: cue, next: next, isCover: isReady, onAspectRatio: onStillAspect)
                    .opacity(coversVideo ? 1 : 0)
                    .allowsHitTesting(coversVideo)
                    .accessibilityHidden(!coversVideo)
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
        let isSelected = isActive || isPicked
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
                .font(.caption2.weight(isActive ? .bold : isPicked ? .semibold : .regular))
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

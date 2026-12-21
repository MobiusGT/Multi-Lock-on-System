import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 12-15a Distraction-Free Theater QC Mode

/// Full-window Theater QC sheet: full-bleed video with floating Liquid Glass HUDs, dual live `.ass`
/// slot flipping, `N` timestamped QC notes with frame grabs and a trailing QC Notes drawer.
struct TheaterQCView: View {
    @Environment(AppModel.self) private var model
    /// The main window's undo manager, so Theater edits share one `⌘Z` history with the workspaces.
    let undoManager: UndoManager?
    var isPoppedOut: Bool = false

    var body: some View {
        Group {
            if let session = model.theaterQC {
                TheaterQCStage(
                    session: session,
                    player: model.theaterQCPlayer,
                    undoManager: undoManager,
                    isPoppedOut: isPoppedOut
                )
            } else {
                Surface.videoCanvas
            }
        }
        .environment(\.colorScheme, .dark)
        .noInitialFocus()
        .onAppear {
            model.startTheaterQCGameController(undoManager: undoManager)
        }
        .onDisappear {
            model.theaterGameController.stop()
            // When moving from sheet → Pop-Out Monitor window, keep Theater QC alive.
            if isPoppedOut || model.popOutMonitorMode != .theaterQC {
                model.closeTheaterQC()
            }
        }
    }
}

/// Toolbar and job-card entry point for ⌃⌘T.
struct TheaterQCLaunchButton: View {
    @Environment(AppModel.self) private var model
    let scope: TheaterQCScope?
    var isDisabled = false

    var body: some View {
        Button {
            model.openTheaterQC(scope: scope)
        } label: {
            Label("Theater QC", systemImage: "theatermasks")
        }
        .disabled(isDisabled || !model.canOpenTheaterQC(scope))
        .help("Open distraction-free Theater QC Mode (⌃⌘T)")
        .accessibilityLabel("Open Theater QC Mode")
    }
}

// MARK: - Stage

private struct TheaterQCStage: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let player: PsychoFramePlayerController
    let undoManager: UndoManager?
    let isPoppedOut: Bool

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                TheaterQCCanvas(session: session, player: player)

                VStack(spacing: Space.md) {
                    TheaterQCTopHUD(session: session, player: player, isPoppedOut: isPoppedOut)

                    if let message = session.statusMessage ?? player.statusNote {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(Surface.warning)
                            .padding(.horizontal, Space.md)
                            .padding(.vertical, Space.sm)
                            .kitGlassPill(overMedia: true)
                            .kitGlassTransition()
                    }

                    Spacer(minLength: 0)

                    if let pill = session.transientPill {
                        Text(pill)
                            .font(.title3.weight(.semibold))
                            .padding(.horizontal, Space.lg)
                            .padding(.vertical, Space.sm)
                            .kitGlassPill(overMedia: true)
                            .kitGlassTransition()
                            .transition(.opacity)
                            .accessibilityAddTraits(.updatesFrequently)
                    }

                    if session.draft != nil {
                        TheaterQCComposer(session: session, undoManager: undoManager)
                            .kitGlassTransition()
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    TheaterQCTransportHUD(session: session, player: player, undoManager: undoManager)
                }
                .padding(Space.lg)
                // One sampling region for every floating HUD, pill and toast over the video.
                .kitGlassContainer(spacing: Space.sm)
                .kitMotion(.snappy, value: session.transientPill)
                .kitMotion(.smooth, value: session.draft != nil)
            }

            if session.showsDrawer {
                TheaterQCNotesDrawer(session: session, undoManager: undoManager)
                    .frame(width: LayoutMetric.inspectorMax)
                    .padding([.vertical, .trailing], Space.lg)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .background(Surface.videoCanvas)
        .kitMotion(.smooth, value: session.showsDrawer)
        .background { TheaterQCKeyMonitor(handle: handle) }
        .onChange(of: player.isLoadingMedia, initial: true) { model.installTheaterQCSlotsIfReady() }
        .onChange(of: player.isFileLoaded) { model.installTheaterQCSlotsIfReady() }
    }

    /// Esc closes the composer first, then Theater. Other keys only act with no text field focused.
    private func handle(_ key: TheaterQCKey) -> Bool {
        let composing = session.draft != nil
        switch key {
        case .escape:
            if composing { model.cancelTheaterQCNote() } else { model.closeTheaterQC() }
            return true
        case .undo:
            guard let undoManager, undoManager.canUndo else { return false }
            undoManager.undo()
            return true
        case .redo:
            guard let undoManager, undoManager.canRedo else { return false }
            undoManager.redo()
            return true
        case .playPause:
            guard !composing, player.isFileLoaded else { return false }
            model.toggleTheaterQCPlayback()
            return true
        case .step(let frames):
            guard !composing, player.isFileLoaded else { return false }
            model.stepTheaterQC(frames: frames)
            return true
        case .jump(let deltaMs):
            guard !composing, player.isFileLoaded else { return false }
            model.jumpTheaterQC(byMs: deltaMs)
            return true
        case .flip:
            guard !composing, session.canFlip else { return false }
            model.flipTheaterQCTrack()
            return true
        case .subtitles:
            guard !composing, session.slotsInstalled else { return false }
            model.toggleTheaterQCSubtitles()
            return true
        case .logNote:
            guard !composing, session.notesLoaded, player.isFileLoaded else { return false }
            model.beginTheaterQCNote()
            return true
        case .quickMarkNote:
            guard !composing, session.notesLoaded, player.isFileLoaded else { return false }
            model.quickMarkTheaterQCNote(undoManager: undoManager)
            return true
        case .loopCurrentCue:
            guard !composing, player.isFileLoaded else { return false }
            model.toggleTheaterQCLoopCurrentCue()
            return true
        }
    }
}

private struct TheaterQCCanvas: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let player: PsychoFramePlayerController

    @State private var videoContentRect: CGRect = .zero

    var body: some View {
        ZStack {
            Surface.videoCanvas

            if player.loadedVideoURL != nil, !session.mediaMissing {
                if session.isSideBySideCompareEnabled {
                    HStack(spacing: Space.sm) {
                        ZStack(alignment: .topLeading) {
                            PsychoFrameViewport(controller: player.engine) { rect in
                                videoContentRect = rect
                            }
                            .accessibilityLabel("Live Video")
                            .overlay {
                                TitleSafeGuideOverlay(videoContentRect: videoContentRect)
                            }
                            StatusBadge(
                                title: session.activeSlot?.pillTitle ?? "Live",
                                symbol: "play.tv",
                                tone: .info
                            )
                            .padding(Space.sm)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        ZStack(alignment: .topLeading) {
                            Surface.videoCanvas
                            if let refImage = session.sideBySideReferenceImage {
                                Image(decorative: refImage, scale: 1.0)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if session.isCapturingSideBySideFrame {
                                ProgressView("Capturing reference frame…")
                                    .controlSize(.small)
                                    .padding(Space.md)
                                    .kitGlassPill(overMedia: true)
                            } else {
                                ContentUnavailableView(
                                    "No Reference Frame",
                                    systemImage: "photo.on.rectangle.angled",
                                    description: Text("Pin the current frame or compare against a saved QC note grab.")
                                )
                            }
                            HStack(spacing: Space.xs) {
                                StatusBadge(
                                    title: session.sideBySideReferenceLabel,
                                    symbol: "photo.on.rectangle",
                                    tone: .neutral
                                )
                                Button("Pin") {
                                    model.captureTheaterQCSideBySideReferenceFrame(compareAlternateTrack: false)
                                }
                                .controlSize(.mini)
                                .kitGlassButton()
                                .help("Pin the current live playback frame as the comparison reference")
                                if session.canFlip {
                                    Button("Alt Track") {
                                        model.captureTheaterQCSideBySideReferenceFrame(compareAlternateTrack: true)
                                    }
                                    .controlSize(.mini)
                                    .kitGlassButton()
                                    .help("Capture the alternate subtitle track (eng / enm) at the current playhead for side-by-side comparison")
                                }
                            }
                            .kitGlassContainer(spacing: Space.xs)
                            .padding(Space.sm)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .strokeBorder(Surface.hairline, lineWidth: 1)
                        }
                    }
                    .padding(.horizontal, Space.sm)
                } else {
                    PsychoFrameViewport(controller: player.engine) { rect in
                        videoContentRect = rect
                    }
                    .accessibilityLabel("Video")
                    .overlay {
                        // 12-18 reuses the player's persisted safe-area guide; no second overlay.
                        TitleSafeGuideOverlay(videoContentRect: videoContentRect)
                    }
                }
            }

            if player.isLoadingMedia {
                ProgressView("Loading media…")
                    .controlSize(.small)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.sm)
                    .kitGlassPill(overMedia: true)
                    .allowsHitTesting(false)
            } else if session.isPreparingSlots, !session.mediaMissing {
                ProgressView("Preparing subtitles…")
                    .controlSize(.small)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.sm)
                    .kitGlassPill(overMedia: true)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Top HUD

private struct TheaterQCTopHUD: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let session: TheaterQCSession
    let player: PsychoFramePlayerController
    let isPoppedOut: Bool

    private var noteCountTitle: String {
        switch session.notes.count {
        case 0: "QC Notes"
        case 1: "1 QC Note"
        case let count: "\(count) QC Notes"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                Label(session.title, systemImage: "theatermasks")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(session.mediaURL.lastPathComponent)

                trackSwitcher

                TheaterHDRBadge(player: player)

                if let controllerName = model.theaterGameController.connectedControllerName {
                    StatusBadge(title: controllerName, symbol: "gamecontroller.fill", tone: .info)
                        .help("Connected Game Controller:\n\(TheaterQCGameControllerService.mappingTooltip)")
                        .accessibilityLabel("Game controller connected: \(controllerName)")
                }

                Spacer(minLength: Space.sm)

                if session.viewingProgress.lastPositionMs > 0 {
                    let resumeLabel = SeasonTranslationMemoryEngine.formatCompactTimestamp(session.viewingProgress.lastPositionMs)
                    Button {
                        model.resumeTheaterQCFromSavedPosition()
                    } label: {
                        Label("Resume at \(resumeLabel)", systemImage: "arrow.counterclockwise.circle")
                    }
                    .controlSize(.small)
                    .disabled(!player.isFileLoaded || session.draft != nil)
                    .help("Seek to your saved Theater QC position (\(resumeLabel))")
                    .accessibilityLabel("Resume playback at \(resumeLabel)")
                }

                Button {
                    model.toggleTheaterQCFullViewingCompleted()
                } label: {
                    let completed = session.viewingProgress.hasCompletedFullViewing
                    let pct = Int((session.viewingProgress.watchedFraction * 100).rounded())
                    StatusBadge(
                        title: completed ? "Full Viewing Completed" : (pct > 0 ? "\(pct)% Watched" : "Not Fully Watched"),
                        symbol: completed ? "checkmark.seal.fill" : "eye",
                        tone: completed ? .ready : .neutral
                    )
                }
                .buttonStyle(.plain)
                .help(
                    session.viewingProgress.hasCompletedFullViewing
                        ? "Full viewing completed (saved in Projects/). Click to toggle manual completion."
                        : "Watching 95% of the episode marks full viewing completed automatically. Click to confirm manually."
                )
                .accessibilityLabel(
                    session.viewingProgress.hasCompletedFullViewing
                        ? "Full viewing completed"
                        : "Mark full viewing completed"
                )

                TitleSafeGuideToggle()

                Button {
                    model.toggleTheaterQCSideBySideCompare()
                } label: {
                    Label(
                        session.isSideBySideCompareEnabled ? "Single View" : "Compare",
                        systemImage: "rectangle.split.2x1"
                    )
                }
                .tint(session.isSideBySideCompareEnabled ? Palette.accent : nil)
                .disabled(!player.isFileLoaded || session.draft != nil)
                .help("Toggle Side-by-Side Frame Compare against a pinned frame, QC note grab, or eng/enm track")

                if !isPoppedOut {
                    Button {
                        model.preparePopOutTheaterQC()
                        openWindow(id: AppWindowID.popOutMonitor)
                    } label: {
                        Label("Pop Out", systemImage: "display")
                    }
                    .help("Move Theater QC into a dedicated Multi-Monitor Pop-Out window")
                }

                Button {
                    session.showsDrawer.toggle()
                } label: {
                    Label(noteCountTitle, systemImage: "note.text")
                }
                .help(session.showsDrawer ? "Hide the QC Notes drawer" : "Show the QC Notes drawer")
                .accessibilityLabel(session.showsDrawer ? "Hide QC Notes" : "Show QC Notes")

                Button("Done") {
                    model.closeTheaterQC()
                }
                .help("Close Theater QC Mode (Esc)")
            }

            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker(
                    "Review Mode",
                    options: TheaterQCReviewMode.allCases,
                    selection: Binding(
                        get: { session.reviewMode },
                        set: { model.setTheaterQCReviewMode($0) }
                    ),
                    help: session.reviewMode.helpText
                ) { $0.title }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .disabled(session.draft != nil)
                .accessibilityLabel("Theater QC Review Mode")

                if session.reviewMode != .entireEpisode {
                    StatusBadge(
                        title: session.reviewPlaylist.summaryText,
                        symbol: session.reviewMode.symbolName,
                        tone: session.reviewPlaylist.isEmpty ? .neutral : .info
                    )
                    .help(
                        session.baselineLabel.map { "Comparing against \($0)" }
                            ?? session.reviewMode.helpText
                    )

                    if let baseline = session.baselineLabel, session.reviewMode.requiresBaseline {
                        Text("vs. \(baseline)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Button {
                        model.stepTheaterQCRange(delta: -1)
                    } label: {
                        Label("Previous Range", systemImage: "backward.end.fill")
                    }
                    .controlSize(.small)
                    .disabled(session.reviewPlaylist.isEmpty || !player.isFileLoaded || session.draft != nil)
                    .help("Jump to the previous review range")
                    .accessibilityLabel("Previous review range")

                    Button {
                        model.stepTheaterQCRange(delta: 1)
                    } label: {
                        Label("Next Range", systemImage: "forward.end.fill")
                    }
                    .controlSize(.small)
                    .disabled(session.reviewPlaylist.isEmpty || !player.isFileLoaded || session.draft != nil)
                    .help("Jump to the next review range")
                    .accessibilityLabel("Next review range")
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        .kitGlassPanel(overMedia: true)
    }

    @ViewBuilder private var trackSwitcher: some View {
        if let slots = session.slots {
            AdaptiveOptionPicker(
                "Track",
                options: slots.positions,
                selection: Binding(
                    get: { session.activePosition },
                    set: { model.flipTheaterQCTrack(to: $0) }
                ),
                help: slots.hasSlotB ? "Switch the live subtitle track (A or Tab)" : "The live subtitle track"
            ) { slots.slot($0).pillTitle }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(!session.slotsInstalled)
        }
    }
}

/// Only this leaf reads the effective HDR output mode. SDR shows nothing.
private struct TheaterHDRBadge: View {
    let player: PsychoFramePlayerController

    var body: some View {
        if player.isFileLoaded {
            switch player.engine.hdrOutputMode {
            case .standardDynamicRange:
                EmptyView()
            case .extendedDynamicRange:
                StatusBadge(title: "HDR", symbol: "sun.max", tone: .info)
                    .help("HDR video uses extended dynamic range on this display.")
            case .toneMappedToSDR:
                StatusBadge(title: "HDR → SDR", symbol: "sun.min", tone: .neutral)
                    .help("HDR video is tone-mapped to standard dynamic range. Turn on HDR Output in any player to change this.")
            }
        }
    }
}

// MARK: - Bottom Transport HUD

private struct TheaterQCTransportHUD: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let player: PsychoFramePlayerController
    let undoManager: UndoManager?

    var body: some View {
        let composing = session.draft != nil
        let loaded = player.isFileLoaded
        VStack(spacing: Space.sm) {
            TheaterQCScrubber(
                clock: player.clock,
                durationMs: player.durationMs,
                tickMs: session.notes.map(\.timestampMs),
                highlightedRanges: session.reviewMode == .entireEpisode ? [] : session.reviewPlaylist.ranges,
                isPlaying: player.isPlaying,
                isEnabled: loaded && !composing,
                onTick: { ms, playing in model.handleTheaterQCPlaybackTick(currentMs: ms, isPlaying: playing) },
                onScrub: { player.seekCoalesced(toSeconds: Double($0) / 1_000, exact: false) },
                onCommit: { model.seekTheaterQC(toMs: $0) }
            )

            HStack(spacing: Space.sm) {
                Group {
                    Button {
                        model.replayTheaterQCBack5s()
                    } label: {
                        Label("Replay -5 s", systemImage: "gobackward.5")
                    }
                    .help("Replay -5 seconds without pausing (⇧← or Gamepad L1)")

                    Button {
                        model.stepTheaterQC(frames: -1)
                    } label: {
                        Label("Previous Frame", systemImage: "backward.frame")
                    }
                    .help("Previous frame (←)")

                    TheaterPlayPauseButton(player: player) { model.toggleTheaterQCPlayback() }

                    Button {
                        model.stepTheaterQC(frames: 1)
                    } label: {
                        Label("Next Frame", systemImage: "forward.frame")
                    }
                    .help("Next frame (→)")

                    Button {
                        model.jumpTheaterQC(byMs: AppModel.theaterQCJumpMs)
                    } label: {
                        Label("Forward 5 Seconds", systemImage: "goforward.5")
                    }
                    .help("Forward 5 seconds (⇧→)")
                }
                .labelStyle(.iconOnly)
                .disabled(!loaded || composing)

                Divider()
                    .frame(height: Space.lg)

                Button {
                    model.flipTheaterQCTrack()
                } label: {
                    Label("Flip Track", systemImage: "arrow.left.arrow.right")
                }
                .disabled(!session.canFlip || composing)
                .help(session.canFlip ? "Flip between Slot A and Slot B (A or Tab)" : "Only one subtitle track is available")

                Button {
                    model.toggleTheaterQCSubtitles()
                } label: {
                    Label(
                        session.subtitlesVisible ? "Hide Subtitles" : "Show Subtitles",
                        systemImage: session.subtitlesVisible ? "captions.bubble.fill" : "captions.bubble"
                    )
                }
                .disabled(!session.slotsInstalled || composing)
                .help(session.subtitlesVisible ? "Hide subtitles (S)" : "Show subtitles (S)")

                Button {
                    model.toggleTheaterQCLoopCurrentCue()
                } label: {
                    Label(
                        session.loopedCueRange != nil ? "Looping Cue" : "Loop Cue",
                        systemImage: "repeat"
                    )
                }
                .buttonStyle(.bordered)
                .tint(session.loopedCueRange != nil ? Palette.accent : nil)
                .disabled(!loaded || composing)
                .help("Loop playback across the active cue with ±300 ms padding (L or Gamepad Y)")

                Spacer(minLength: Space.sm)

                Button {
                    model.quickMarkTheaterQCNote(undoManager: undoManager)
                } label: {
                    Label("Quick Mark", systemImage: "bookmark.circle")
                }
                .buttonStyle(.bordered)
                .disabled(!loaded || composing || !session.notesLoaded)
                .help("Drop a timestamped QC note at the live playhead without pausing playback (⇧N or Gamepad B)")

                Button {
                    model.beginTheaterQCNote()
                } label: {
                    Label("Log QC Note", systemImage: "square.and.pencil")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!loaded || composing || !session.notesLoaded)
                .help("Pause and log a timestamped QC note with a frame grab (N)")
            }
        }
        .padding(Space.md)
        .kitGlassPanel(overMedia: true)
    }
}

/// Reads `isPlaying` in a leaf so play state changes redraw only this button.
private struct TheaterPlayPauseButton: View {
    let player: PsychoFramePlayerController
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill")
        }
        .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")
    }
}

/// The only view in Theater QC that observes `PlaybackClock`. Marks show logged QC notes and active review ranges.
private struct TheaterQCScrubber: View {
    let clock: PlaybackClock
    let durationMs: Int
    let tickMs: [Int]
    let highlightedRanges: [TheaterPlaybackRange]
    let isPlaying: Bool
    let isEnabled: Bool
    let onTick: (Int, Bool) -> Void
    let onScrub: (Int) -> Void
    let onCommit: (Int) -> Void

    @State private var currentMs = 0
    @State private var dragMs: Int?

    var body: some View {
        let total = max(0, durationMs)
        let shown = dragMs ?? currentMs
        let progress = total > 0 ? min(1, max(0, Double(shown) / Double(total))) : 0

        HStack(spacing: Space.sm) {
            Text(SubtitleCue.formatMs(shown))
                .font(.caption.monospacedDigit().weight(.medium))
                .lineLimit(1)

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fill = width * progress
                let thumb = Space.md
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Surface.hairline)
                        .frame(height: Space.xs)
                    Capsule(style: .continuous)
                        .fill(Palette.accent)
                        .frame(width: fill, height: Space.xs)
                    Canvas { context, size in
                        guard total > 0 else { return }
                        for range in highlightedRanges {
                            let startX = size.width * min(1, max(0, CGFloat(range.startMs) / CGFloat(total)))
                            let endX = size.width * min(1, max(0, CGFloat(range.endMs) / CGFloat(total)))
                            let band = CGRect(x: startX, y: (size.height - Space.xs) / 2, width: max(2, endX - startX), height: Space.xs)
                            context.fill(Path(roundedRect: band, cornerRadius: 2), with: .color(Palette.accent.opacity(0.65)))
                        }
                        for ms in tickMs {
                            let x = size.width * min(1, max(0, CGFloat(ms) / CGFloat(total)))
                            let mark = CGRect(x: x - 1, y: 0, width: 2, height: size.height)
                            context.fill(Path(roundedRect: mark, cornerRadius: 1), with: .color(Surface.warning))
                        }
                    }
                    .frame(height: Space.md)
                    .allowsHitTesting(false)
                    Circle()
                        .fill(KitInk.handleFill)
                        .overlay { Circle().strokeBorder(Palette.accent, lineWidth: 1) }
                        .frame(width: thumb, height: thumb)
                        .position(x: min(max(thumb / 2, fill), width - thumb / 2), y: geo.size.height / 2) // grid: ok thumb tracks the playhead fraction
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard isEnabled, total > 0 else { return }
                            let target = Int((min(1, max(0, value.location.x / width)) * Double(total)).rounded())
                            dragMs = target
                            onScrub(target)
                        }
                        .onEnded { value in
                            defer { dragMs = nil }
                            guard isEnabled, total > 0 else { return }
                            let target = Int((min(1, max(0, value.location.x / width)) * Double(total)).rounded())
                            currentMs = target
                            onCommit(target)
                        }
                )
            }
            .frame(height: Space.lg)
            .accessibilityElement()
            .accessibilityLabel("Playback position")
            .accessibilityValue(SubtitleCue.formatMs(shown))
            .help("Drag to scrub. Marks show logged QC notes.")

            Text(SubtitleCue.formatMs(total))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .task(id: ObjectIdentifier(clock)) {
            for await time in clock.times(every: .milliseconds(33)) {
                if dragMs == nil, time.seconds.isFinite {
                    let ms = max(0, Int((time.seconds * 1_000).rounded()))
                    currentMs = ms
                    onTick(ms, isPlaying)
                }
            }
        }
    }
}

// MARK: - Log QC Note Composer

private struct TheaterQCComposer: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let undoManager: UndoManager?
    @FocusState private var noteFocused: Bool

    var body: some View {
        if let draft = session.draft {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.sm) {
                    Label("Log QC Note", systemImage: "square.and.pencil")
                        .font(.headline)
                    TheaterTimestampPill(ms: draft.timestampMs)
                    if !draft.trackLabel.isEmpty {
                        StatusBadge(title: draft.trackLabel, symbol: "captions.bubble", tone: .neutral)
                    }
                    Spacer(minLength: 0)
                }

                HStack(alignment: .top, spacing: Space.md) {
                    TheaterFrameThumbnail(
                        store: session.store, noteID: draft.noteID, timestampMs: draft.timestampMs,
                        relativePath: draft.frameRelativePath, isCapturing: draft.frameState == .capturing
                    )
                    .frame(width: LayoutMetric.styleSampleThumbWidth)

                    VStack(alignment: .leading, spacing: Space.sm) {
                        Text(draft.cueText.isEmpty ? "No cue on screen" : draft.cueText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .textSelection(.enabled)

                        AdaptiveOptionPicker(
                            "Category",
                            options: TheaterQCCategory.allCases,
                            selection: binding(\.category, fallback: .other),
                            help: "What this note is about"
                        ) { $0.title }

                        TextField("Note", text: binding(\.note, fallback: ""), prompt: Text("Describe the issue"), axis: .vertical)
                            .lineLimit(2...4)
                            .focused($noteFocused)
                            .onSubmit(save)

                        if session.scope.isJob, draft.cueID != nil {
                            Toggle("Flag for Flagged Review", isOn: binding(\.flagForReview, fallback: false))
                                .help("Also flag this cue so it appears in Flagged Review. The cue is always bookmarked.")
                        }
                    }
                }

                HStack(spacing: Space.sm) {
                    Spacer(minLength: 0)
                    Button("Cancel") {
                        model.cancelTheaterQCNote()
                    }
                    .help("Discard this note (Esc)")

                    Button("Save Note", action: save)
                        .keyboardShortcut(.defaultAction)
                        .help("Save the note and bookmark its cue (Return)")
                }
            }
            .padding(Space.lg)
            .frame(maxWidth: LayoutMetric.sheetWide)
            .kitGlassPanel(overMedia: true)
            .task { noteFocused = true }
        }
    }

    private func save() {
        model.saveTheaterQCNote(undoManager: undoManager)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<TheaterQCDraft, Value>, fallback: Value) -> Binding<Value> {
        Binding(
            get: { session.draft?[keyPath: keyPath] ?? fallback },
            set: { session.draft?[keyPath: keyPath] = $0 }
        )
    }
}

// MARK: - QC Notes Drawer

private struct TheaterQCNotesDrawer: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let undoManager: UndoManager?

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Label("QC Notes", systemImage: "note.text")
                    .font(.headline)
                Spacer(minLength: 0)
                Button {
                    model.copyTheaterQCMarkdown(session.notes)
                } label: {
                    Label("Copy QC Notes Markdown", systemImage: "doc.on.doc")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(session.notes.isEmpty)
                .help("Copy every QC note as a Markdown table")

                Button {
                    session.showsDrawer = false
                } label: {
                    Label("Hide QC Notes", systemImage: "sidebar.trailing")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Hide the QC Notes drawer")
            }

            Toggle("Include in Release Notes", isOn: $model.theaterQCIncludeInReleaseNotes)
                .help("Add these notes to <filename>_release_notes.md when you export release notes")

            if session.notes.isEmpty {
                ContentUnavailableView(
                    "No QC Notes",
                    systemImage: "note.text",
                    description: Text("Press N while watching to log a timestamped note with a frame grab.")
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.sm) {
                        ForEach(session.notes) { note in
                            TheaterQCNoteRow(note: note, scope: session.scope, store: session.store, undoManager: undoManager)
                        }
                    }
                }
                .scrollIndicators(.automatic)
            }
        }
        .padding(Space.md)
        .frame(maxHeight: .infinity, alignment: .top)
        .theaterDrawerSurface()
    }
}

private struct TheaterQCNoteRow: View {
    @Environment(AppModel.self) private var model
    let note: TheaterQCNote
    let scope: TheaterQCScope
    let store: TheaterQCNoteStore
    let undoManager: UndoManager?

    private var jumpHelp: String {
        scope.isJob
            ? "Close Theater and edit this cue in Flagged Review (⌘3)"
            : "Close Theater and edit this row in Sub Compare (⌘6)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if note.frameSnapshotRelativePath != nil {
                TheaterFrameThumbnail(
                    store: store, noteID: note.id, timestampMs: note.timestampMs,
                    relativePath: note.frameSnapshotRelativePath, isCapturing: false
                )
            }

            HStack(spacing: Space.sm) {
                Button {
                    model.seekTheaterQC(toMs: note.timestampMs)
                } label: {
                    TheaterTimestampPill(ms: note.timestampMs)
                }
                .buttonStyle(.plain)
                .help("Seek to this note")
                .accessibilityLabel("Seek to \(TheaterQCEngine.formatTimestamp(note.timestampMs))")

                StatusBadge(
                    title: note.category.title, symbol: note.category.symbolName,
                    tone: note.isResolved ? .ready : .warning
                )

                Spacer(minLength: 0)

                Toggle(
                    "Resolved",
                    isOn: Binding(
                        get: { note.isResolved },
                        set: { model.setTheaterQCNoteResolved($0, noteID: note.id, undoManager: undoManager) }
                    )
                )
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help(note.isResolved ? "Reopen this note" : "Mark this note resolved")
            }

            if !note.note.isEmpty {
                Text(note.note)
                    .font(.callout)
                    .textSelection(.enabled)
            }
            if !note.cueTextSnapshot.isEmpty {
                Text(note.cueTextSnapshot)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !note.activeTrackLabel.isEmpty {
                Label(note.activeTrackLabel, systemImage: "captions.bubble")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: Space.sm) {
                Button("Jump to Edit", systemImage: "arrow.up.forward.square") {
                    model.jumpToTheaterQCNote(note)
                }
                .help(jumpHelp)

                if note.frameSnapshotRelativePath != nil {
                    Button {
                        model.pinTheaterQCNoteFrameForCompare(note)
                    } label: {
                        Label("Compare Frame", systemImage: "rectangle.split.2x1")
                    }
                    .labelStyle(.iconOnly)
                    .help("Compare this saved QC note frame side-by-side against live playback")
                }

                Spacer(minLength: 0)

                Button {
                    model.copyTheaterQCMarkdown([note])
                } label: {
                    Label("Copy Markdown", systemImage: "doc.on.doc")
                }
                .labelStyle(.iconOnly)
                .help("Copy this note as Markdown")

                Button(role: .destructive) {
                    model.deleteTheaterQCNote(note, undoManager: undoManager)
                } label: {
                    Label("Delete QC Note", systemImage: "trash")
                }
                .labelStyle(.iconOnly)
                .help("Delete this note (⌘Z to undo)")
            }
            .controlSize(.small)
            .buttonStyle(.borderless)
        }
        .padding(Space.sm)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

// MARK: - Shared Pieces

private struct TheaterTimestampPill: View {
    let ms: Int

    var body: some View {
        Text(TheaterQCEngine.formatTimestamp(ms))
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(Palette.accentText)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2)
            .background(Palette.accentSoft, in: Capsule())
    }
}

/// Frame grab thumbnail, decoded off the main actor by `CachedCropImage`.
private struct TheaterFrameThumbnail: View {
    let store: TheaterQCNoteStore
    let noteID: UUID
    let timestampMs: Int
    let relativePath: String?
    let isCapturing: Bool

    /// Pure string check; `CropPathResolver` validates the file again off the main actor.
    private var filename: String? {
        let prefix = TheaterQCNoteStore.framesFolderName + "/"
        guard let relativePath, relativePath.hasPrefix(prefix) else { return nil }
        let name = String(relativePath.dropFirst(prefix.count))
        return TheaterQCNoteStore.isSafeFrameFilename(name) ? name : nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        ZStack {
            shape.fill(Surface.videoCanvas)
            if let filename {
                CachedCropImage(
                    request: ReviewCropRequest(
                        directory: store.framesDirectory, filename: filename, revision: 0,
                        cueID: noteID, timestamp: timestampMs, zone: "", rect: ""
                    )
                ) {
                    ProgressView().controlSize(.small)
                }
            } else if isCapturing {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Surface.hairline, lineWidth: 1) }
        .accessibilityElement()
        .accessibilityLabel(isCapturing ? "Capturing frame grab" : (filename == nil ? "No frame grab" : "Frame grab"))
    }
}

private extension View {
    /// The QC Notes drawer is a scrolling content list beside the video, so it stays on a crisp
    /// opaque surface instead of glass.
    func theaterDrawerSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
        return background(KitInk.opaqueChrome, in: shape)
            .overlay { shape.strokeBorder(Surface.hairline, lineWidth: 1) }
    }
}

// MARK: - Keyboard

enum TheaterQCKey: Equatable {
    case playPause
    case step(Int)
    case jump(Int)
    case flip
    case subtitles
    case logNote
    case quickMarkNote
    case loopCurrentCue
    case escape
    case undo
    case redo

    /// Esc always maps; every other key only maps when no text field is being edited.
    init?(code: UInt16, key: String, flags: NSEvent.ModifierFlags, isEditingText: Bool) {
        if code == 53 {
            self = .escape
            return
        }
        guard !isEditingText else { return nil }
        switch (code, flags) {
        case (49, []): self = .playPause
        case (123, []): self = .step(-1)
        case (124, []): self = .step(1)
        case (123, [.shift]): self = .jump(-AppModel.theaterQCJumpMs)
        case (124, [.shift]): self = .jump(AppModel.theaterQCJumpMs)
        case (48, []): self = .flip
        default:
            switch (key, flags) {
            case ("a", []): self = .flip
            case ("s", []): self = .subtitles
            case ("l", []): self = .loopCurrentCue
            case ("n", []): self = .logNote
            case ("n", [.shift]): self = .quickMarkNote
            case ("z", [.command]): self = .undo
            case ("z", [.command, .shift]): self = .redo
            default: return nil
            }
        }
    }
}

/// Theater-scoped key monitor. Same guards as `ReviewKeyMonitor`, but it lives in the sheet window.
private struct TheaterQCKeyMonitor: NSViewRepresentable {
    let handle: @MainActor (TheaterQCKey) -> Bool

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) {
        view.handle = handle
    }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: NSView {
        var handle: (@MainActor (TheaterQCKey) -> Bool)?
        private var token: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let number = event.windowNumber
                let code = event.keyCode
                let keyText = event.charactersIgnoringModifiers?.lowercased() ?? ""
                let flags = event.modifierFlags.intersection([.shift, .control, .command, .option])
                let repeated = event.isARepeat
                let consumed = MainActor.assumeIsolated {
                    guard let self, let window = self.window, number == window.windowNumber, window.isKeyWindow,
                          !self.isHiddenOrHasHiddenAncestor, window.attachedSheet == nil else { return false }
                    let editing = window.firstResponder is NSTextView || window.firstResponder is NSTextField
                    guard let key = TheaterQCKey(code: code, key: keyText, flags: flags, isEditingText: editing) else {
                        return false
                    }
                    if repeated {
                        switch key {
                        case .step, .jump: break
                        default: return false
                        }
                    }
                    return self.handle?(key) == true
                }
                return consumed ? nil : event
            }
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token) }
            token = nil
        }
    }
}

import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 12-15a Distraction-Free Theater QC Mode

/// Theater QC over the whole main window or in the pop-out monitor: full-bleed video with floating Liquid Glass HUDs, dual live `.ass`
/// slot flipping, `N` timestamped QC notes with frame grabs and a trailing QC Notes drawer.
struct TheaterQCView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    /// The main window's undo manager, so Theater edits share one `⌘Z` history with the workspaces.
    let undoManager: UndoManager?
    var isPoppedOut: Bool = false
    /// The session this view shows, so a late `onDisappear` never closes one that was opened since.
    @State private var shown: TheaterQCSession?

    var body: some View {
        Group {
            if let session = model.theaterQC {
                TheaterQCStage(
                    session: session,
                    player: model.theaterQCPlayer,
                    undoManager: undoManager,
                    isPoppedOut: isPoppedOut,
                    close: close
                )
            } else {
                Surface.videoCanvas
            }
        }
        // The top bar shares its row with the window's buttons, so the title bar leaves no empty strip.
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.colorScheme, .dark)
        // After the dark canvas, so the sheet follows the app's own appearance.
        .sheet(isPresented: Binding(
            get: { model.theaterQC?.showsFindReplace ?? false },
            set: { model.theaterQC?.showsFindReplace = $0 }
        )) {
            FindReplaceSheetView(source: findReplaceSource, undoManager: undoManager) { model.revealTheaterQCCue($0) }
                .environment(model)
                .sheetCanvas()
        }
        .noInitialFocus()
        .onAppear {
            shown = model.theaterQC
            model.theaterQC?.undoManager = undoManager
            model.startTheaterQCGameController(undoManager: undoManager)
        }
        .onDisappear {
            // Moving from the main window to the pop-out monitor keeps the session.
            guard let shown, shown === model.theaterQC, isPoppedOut || model.popOutMonitorMode != .theaterQC else { return }
            model.closeTheaterQC()
        }
    }

    private var findReplaceSource: CueRewriteSource? {
        switch model.theaterQC?.scope {
        case .job(let uid): .job(uid)
        case .subCompareSession(let id): .subCompare(sessionID: id)
        case nil: nil
        }
    }

    /// **Done** and Esc. The pop-out monitor has nothing left to show, so its window closes as well.
    private func close() {
        guard isPoppedOut else { return model.closeTheaterQC() }
        model.handlePopOutMonitorWindowClosed()
        dismissWindow(id: AppWindowID.popOutMonitor)
    }
}

/// 20s: the toolbar button of every workspace. Like the menu, it opens what `defaultTheaterQCScope` finds.
struct TheaterQCToolbarButton: View {
    @Environment(AppModel.self) private var model
    @ObservedObject private var menu = TheaterQCMenuState.shared

    var body: some View {
        Button("Theater QC", systemImage: "theatermasks") { model.openTheaterQC() }
            .disabled(!menu.canOpen)
            .help(menu.canOpen ? "Watch the episode in Theater QC, with or without subtitles (⌃⌘T)" : "Add a video to open Theater QC (⌃⌘T)")
            .accessibilityLabel("Open Theater QC Mode")
    }
}

/// The entry point of an episode's card in Capture & Queue.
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
    let close: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @State private var insets = TheaterQCBandInsets()
    @State private var stageHeight: CGFloat = 0
    @State private var controls = TheaterQCControls()
    @State private var windowControls = WindowControlsArea()

    /// The video, with or without bands, takes the space of the bars while those are hidden.
    private var chromeInsets: TheaterQCBandInsets {
        controls.isVisible ? insets : TheaterQCBandInsets(windowControls: windowControls.width)
    }

    /// Pills and toasts float over the picture, so they never cover a band.
    private var bandClearance: CGFloat {
        session.showsBands ? TheaterQCBandedStage<EmptyView>.bandHeight(stageHeight: stageHeight) : 0
    }

    @ViewBuilder private var pill: some View {
        if let text = session.transientPill
            ?? (session.inlineEdit == nil ? nil : "Return saves  ·  ⇧Return adds a line  ·  Esc cancels") {
            Text(text)
                .font(.title3.weight(.semibold))
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.sm)
                .kitGlassPill(overMedia: true)
                .kitGlassTransition()
                .transition(.opacity)
                .accessibilityAddTraits(.updatesFrequently)
                .padding(.bottom, session.draft == nil ? bandClearance : 0)
        }
    }

    private var canHideControls: Bool {
        player.isPlaying && !session.isComposing && !session.showsDrawer && !voiceOverEnabled
            && (!GridProbes.enabled || TheaterQCControls.hidesInSnapshots)
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                TheaterQCCanvas(
                    session: session, player: player, insets: chromeInsets, isPoppedOut: isPoppedOut,
                    onHoverBand: { controls.hover(.band($0), inside: $1) }
                )

                VStack(spacing: Space.md) {
                    TheaterQCTopHUD(
                        session: session, player: player, isPoppedOut: isPoppedOut,
                        windowControls: windowControls, close: close
                    )
                    .modifier(TheaterQCAutoHide(controls: controls, bar: .top))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { insets.top = $0 }

                    VStack(spacing: Space.md) {
                        VStack(spacing: Space.md) {
                            if let message = session.statusMessage ?? player.statusNote {
                                // 20s: an episode without lines plays like any other, so its note comes and goes with the bars.
                                let isNote = message == AppModel.theaterQCNoCuesMessage
                                Label(message, systemImage: isNote ? "captions.bubble" : "exclamationmark.triangle")
                                    .font(.callout)
                                    .foregroundStyle(isNote ? AnyShapeStyle(.secondary) : AnyShapeStyle(Surface.warning))
                                    .padding(.horizontal, Space.md)
                                    .padding(.vertical, Space.sm)
                                    .kitGlassPill(overMedia: true)
                                    .kitGlassTransition()
                                    .opacity(isNote && !controls.isVisible ? 0 : 1)
                                    .padding(.top, bandClearance)
                            }

                            if session.showsPillOnTop { pill }

                            Spacer(minLength: 0)

                            if !session.showsPillOnTop { pill }

                            if session.draft != nil {
                                TheaterQCComposer(session: session, undoManager: undoManager)
                                    .kitGlassTransition()
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .kitGlassContainer(spacing: Space.sm)

                        TheaterQCTransportHUD(session: session, player: player, undoManager: undoManager)
                            .modifier(TheaterQCAutoHide(controls: controls, bar: .bottom))
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { insets.bottom = $0 + Space.lg }
                    }
                    .padding([.horizontal, .bottom], Space.lg)
                }
                .kitMotion(.snappy, value: session.transientPill)
                .kitMotion(.smooth, value: session.draft != nil)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stageHeight = $0 }

            if session.showsDrawer {
                TheaterQCNotesDrawer(session: session, undoManager: undoManager)
                    .frame(width: LayoutMetric.inspectorMax)
                    .padding([.vertical, .trailing], Space.lg)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .background(Surface.videoCanvas)
        .kitMotion(.smooth, value: session.showsDrawer)
        .kitMotion(.smooth, value: controls.isVisible)
        .onContinuousHover { if case .active(let point) = $0 { controls.pointerMoved(to: point) } }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in controls.menu(isOpen: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in controls.menu(isOpen: false) }
        .task(id: [canHideControls, controls.isVisible]) { await controls.run(canHide: canHideControls) }
        .background { TheaterQCKeyMonitor(handle: handle) }
        .background { WindowControlsReader { windowControls = $0 } }
        .tracksHonorificsSource(of: session.scope.jobUID)
        .onChange(of: player.isLoadingMedia, initial: true) { model.installTheaterQCSlotsIfReady() }
        .onChange(of: player.isFileLoaded) { model.installTheaterQCSlotsIfReady() }
    }

    /// Esc closes the composer first, then Theater. Other keys only act with no text field focused. A key that has nothing
    /// to do yet, such as Space while the video loads, is still taken. While someone writes a note the keys pass on to
    /// its buttons.
    private func handle(_ key: TheaterQCKey) -> Bool {
        let composing = session.isComposing
        switch key {
        case .escape:
            if session.inlineEdit != nil { model.cancelTheaterQCInlineEdit() } else if composing { model.cancelTheaterQCNote() } else { close() }
            return true
        case .undo:
            guard session.inlineEdit == nil, let undoManager else { return false }
            if undoManager.canUndo { undoManager.undo() }
            return true
        case .redo:
            guard session.inlineEdit == nil, let undoManager else { return false }
            if undoManager.canRedo { undoManager.redo() }
            return true
        default:
            break
        }
        guard !composing else { return false }
        switch key {
        case .flip:
            // With one track, Tab moves the focus as it does everywhere else.
            guard session.canFlip else { return false }
            model.flipTheaterQCTrack()
        case .subtitles:
            if session.slotsInstalled { model.toggleTheaterQCSubtitles() }
        case .logNote:
            if session.notesLoaded, player.isFileLoaded { model.beginTheaterQCNote() }
        case .quickMarkNote:
            if session.notesLoaded, player.isFileLoaded { model.quickMarkTheaterQCNote(undoManager: undoManager) }
        case .playPause:
            if player.isFileLoaded { model.toggleTheaterQCPlayback() }
        case .step(let frames):
            if player.isFileLoaded { model.stepTheaterQC(frames: frames) }
        case .jump(let deltaMs):
            if player.isFileLoaded { model.jumpTheaterQC(byMs: deltaMs) }
        case .loopCurrentCue:
            if player.isFileLoaded { model.toggleTheaterQCLoopCurrentCue() }
        case .escape, .undo, .redo:
            break
        }
        return true
    }
}

/// Whether the two bars show. They fade once the pointer has rested for a moment during playback, and the
/// video then grows into their space.
@MainActor
@Observable
final class TheaterQCControls {
    /// Places that keep the bars while the pointer rests on them.
    enum Region: Hashable {
        case bar(VerticalEdge)
        case band(VerticalEdge)
    }

    static let idleDelay: Duration = .seconds(2.5)
    /// Snapshots keep the bars, except while they measure how much the video grows without them. The real pointer
    /// then never counts, wherever it rests.
    static var hidesInSnapshots = false

    private(set) var isVisible = true
    @ObservationIgnored private var lastActivity = ContinuousClock.now
    @ObservationIgnored private var lastPoint: CGPoint?
    @ObservationIgnored private var hovered: Set<Region> = []
    @ObservationIgnored private var openMenus = 0

    /// The pointer moves far more often than the bars change, so only a change redraws them. The layout moving
    /// under a still pointer reports the same point again, and that is no movement.
    func pointerMoved(to point: CGPoint? = nil, at now: ContinuousClock.Instant = .now) {
        if let point {
            guard point != lastPoint, !Self.hidesInSnapshots else { return }
            lastPoint = point
        }
        lastActivity = now
        if !isVisible { isVisible = true }
    }

    /// Never brings the bars back: a band can slide under a resting pointer as they hide.
    func hover(_ region: Region, inside: Bool, at now: ContinuousClock.Instant = .now) {
        if inside { hovered.insert(region) } else { hovered.remove(region) }
        if !Self.hidesInSnapshots { lastActivity = now }
    }

    /// An open menu covers the video, and hiding its button would close it.
    func menu(isOpen: Bool, at now: ContinuousClock.Instant = .now) {
        openMenus = max(0, openMenus + (isOpen ? 1 : -1))
        lastActivity = now
    }

    /// Hides the bars after a rest and returns nil, or returns the time left until then.
    func hideWhenIdle(at now: ContinuousClock.Instant = .now) -> Duration? {
        guard hovered.isEmpty || Self.hidesInSnapshots, openMenus == 0 else { return Self.idleDelay }
        let left = lastActivity + Self.idleDelay - now
        if left > .zero { return left }
        isVisible = false
        return nil
    }

    /// Waits for the next rest while the bars may hide, and brings them back when they may not.
    func run(canHide: Bool) async {
        guard canHide else { return pointerMoved() }
        guard isVisible else { return }
        lastActivity = .now
        while !Task.isCancelled, let left = hideWhenIdle() {
            try? await Task.sleep(for: left)
        }
    }
}

/// Also fades the controls of the gallery in STT Compare.
struct TheaterQCAutoHide: ViewModifier {
    let controls: TheaterQCControls
    let bar: VerticalEdge

    func body(content: Content) -> some View {
        content
            .onHover { controls.hover(.bar(bar), inside: $0) }
            // Glass inside a container ignores opacity, so the container itself fades.
            .kitGlassContainer(spacing: Space.sm)
            .opacity(controls.isVisible ? 1 : 0)
            .allowsHitTesting(controls.isVisible)
    }
}

/// The one look for every button on the Theater QC bars: accent text on a soft accent fill, and a solid accent fill
/// while its mode is on or when it is the main action. The tokens keep the accent in every window state, where
/// `.tint(nil)` on a native button turns gray.
struct TheaterQCBarButtonStyle: ButtonStyle {
    var isProminent = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let isSmall = controlSize == .small || controlSize == .mini
        configuration.label
            .font((isSmall ? Font.callout : .body).weight(isProminent ? .semibold : .medium))
            .foregroundStyle(isProminent ? Palette.onAccent : Palette.accentText)
            .lineLimit(1)
            .padding(.horizontal, isSmall ? Space.sm : Space.md)
            .frame(height: isSmall ? Space.xxl : LayoutMetric.theaterBarButtonHeight)
            .background(isProminent ? Palette.accent : Palette.accentSoft, in: shape)
            .overlay { shape.fill(configuration.isPressed ? Surface.cardHover : .clear) }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .kitMotion(.snappy, value: isProminent)
    }
}

/// Toggles on the bars look like the buttons beside them.
private struct TheaterQCBarToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .theaterQCBarToggle(isOn: configuration.isOn)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

extension View {
    /// Put on a whole bar. Controls with a style of their own keep it.
    func theaterQCBarButtons() -> some View {
        buttonStyle(TheaterQCBarButtonStyle()).toggleStyle(TheaterQCBarToggleStyle())
    }

    fileprivate func theaterQCBarToggle(isOn: Bool) -> some View {
        buttonStyle(TheaterQCBarButtonStyle(isProminent: isOn))
            .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}

private struct TheaterQCCanvas: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let player: PsychoFramePlayerController
    let insets: TheaterQCBandInsets
    let isPoppedOut: Bool
    let onHoverBand: (VerticalEdge, Bool) -> Void

    @State private var videoContentRect: CGRect = .zero

    /// One engine draws in one viewport. Two mounted at once take it from each other without end, so only
    /// the window that holds the session shows the video.
    private var hostsVideo: Bool {
        isPoppedOut == (model.popOutMonitorMode == .theaterQC)
    }

    var body: some View {
        ZStack {
            Surface.videoCanvas

            if hostsVideo, player.loadedVideoURL != nil, !session.mediaMissing {
                if session.isSideBySideCompareEnabled {
                    HStack(spacing: Space.sm) {
                        ZStack(alignment: .topLeading) {
                            PsychoFrameViewport(controller: player.engine) { rect in
                                videoContentRect = rect
                                session.renderedVideoSize = rect.size
                            }
                            .accessibilityLabel("Live Video")
                            .overlay {
                                TitleSafeGuideOverlay(videoContentRect: videoContentRect)
                                TheaterQCCueTargets(session: session, player: player, videoRect: videoContentRect)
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
                    // Both pictures and their labels stay clear of the bars.
                    .padding(.top, insets.top)
                    .padding(.bottom, insets.bottom)
                    // An outgoing viewport that lingers in an animation would fight the new one for the engine.
                    .transition(.identity)
                } else {
                    TheaterQCBandedStage(session: session, insets: insets, onHoverBand: onHoverBand) {
                        PsychoFrameViewport(controller: player.engine) { rect in
                            videoContentRect = rect
                            session.renderedVideoSize = rect.size
                        }
                        .accessibilityLabel("Video")
                        .overlay {
                            // 12-18 reuses the player's persisted safe-area guide; no second overlay.
                            TitleSafeGuideOverlay(videoContentRect: videoContentRect)
                            TheaterQCCueTargets(session: session, player: player, videoRect: videoContentRect)
                        }
                    }
                    .transition(.identity)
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
    let windowControls: WindowControlsArea
    let close: () -> Void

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
                    .help("\(session.title)\n\(session.mediaURL.lastPathComponent)")
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { session.titleLeading = $0 }

                Spacer(minLength: Space.sm)

                // Titles give way to icons as a group, so no button is ever cut short.
                ViewThatFits(in: .horizontal) {
                    actions.labelStyle(.titleAndIcon)
                    actions.labelStyle(.iconOnly)
                }
                .controlSize(.small)
                .layoutPriority(1)
            }
            // The first row is centered on the window's buttons and starts after them.
            .padding(.leading, windowControls.width > 0 ? windowControls.width - Space.xs : 0) // grid: ok measured
            .frame(height: windowControls.rowHeight > 0 ? windowControls.rowHeight : LayoutMetric.theaterTitleRowHeight)

            WrappingRow(spacing: Space.sm) {
                trackSwitcher
                HonorificsSourceBadge(jobUID: session.scope.jobUID)
                layoutSwitcher
                FindReplaceButton { model.openTheaterQCFindReplace() }
                    .controlSize(.small)
                    .disabled(session.slots == nil || session.isComposing)
                reviewControls
                TheaterQCSongControls(session: session, player: player)
                resumeButton
                TheaterHDRBadge(player: player)

                if let controllerName = model.theaterGameController.connectedControllerName {
                    StatusBadge(title: "Controller", symbol: "gamecontroller.fill", tone: .info)
                        .fixedSize()
                        .help("Connected Game Controller: \(controllerName)\n\(TheaterQCGameControllerService.mappingTooltip)")
                        .accessibilityLabel("Game controller connected: \(controllerName)")
                }
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .theaterQCBarButtons()
        .kitGlassPanel(cornerRadius: 0, overMedia: true)
        // The bar replaces the title bar, so its empty space moves the window.
        .gesture(WindowDragGesture())
    }

    private var actions: some View {
        HStack(spacing: Space.sm) {
            TitleSafeGuideToggle()

            Button {
                model.toggleTheaterQCSideBySideCompare()
            } label: {
                Label(
                    session.isSideBySideCompareEnabled ? "Single View" : "Compare",
                    systemImage: session.isSideBySideCompareEnabled ? "rectangle" : "rectangle.split.2x1"
                )
            }
            .theaterQCBarToggle(isOn: session.isSideBySideCompareEnabled)
            .disabled(!player.isFileLoaded || session.isComposing)
            .help(
                session.isSideBySideCompareEnabled
                    ? "Return to the single view"
                    : "Compare side by side with a pinned frame, a QC note grab or the other subtitle track"
            )

            if !isPoppedOut {
                Button {
                    model.preparePopOutTheaterQC()
                    openWindow(id: AppWindowID.popOutMonitor)
                } label: {
                    Label("Pop Out", systemImage: "display")
                }
                .help("Move Theater QC into its own window for a second display")
            }

            Button {
                session.showsDrawer.toggle()
            } label: {
                Label(noteCountTitle, systemImage: "note.text")
            }
            .theaterQCBarToggle(isOn: session.showsDrawer)
            .help(session.showsDrawer ? "Hide QC Notes" : "Show \(noteCountTitle)")
            .accessibilityLabel(session.showsDrawer ? "Hide QC Notes" : "Show QC Notes")

            Button("Done", action: close)
                .help("Close Theater QC Mode (Esc)")
        }
        .fixedSize()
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
                help: trackHelp(slots)
            ) { slots.shortTitle($0) }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(!session.slotsInstalled || session.inlineEdit != nil)
                .accessibilityLabel("Subtitle track")
        }
    }

    private func trackHelp(_ slots: TheaterTrackSlotPair) -> String {
        let names = slots.positions.map { "\(slots.shortTitle($0)): \(slots.slot($0).label)" }
        return (["Subtitle track on screen"] + names + (slots.hasSlotB ? ["Press A or Tab to switch"] : []))
            .joined(separator: "\n")
    }

    private var layoutSwitcher: some View {
        AdaptiveOptionPicker(
            "Subtitle Layout",
            options: TheaterQCSubtitleLayout.allCases,
            selection: Binding(get: { session.layout }, set: { model.setTheaterQCLayout($0) }),
            help: "Bands: subtitles above and below the picture, clear of burned-in text\n"
                + "Overlay: subtitles on the picture as exported, with OP/ED templates and karaoke"
        ) { $0.title }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(session.isSideBySideCompareEnabled || session.inlineEdit != nil)
            .accessibilityLabel("Subtitle layout")
    }

    @ViewBuilder private var reviewControls: some View {
        TheaterQCBarMenu(
            title: "Theater QC Review Mode",
            options: TheaterQCReviewMode.allCases,
            selection: Binding(
                get: { session.reviewMode },
                set: { model.setTheaterQCReviewMode($0) }
            ),
            help: session.reviewMode.helpText
        ) { $0.title }
            .controlSize(.small)
            .disabled(session.isComposing)

        if session.reviewMode != .entireEpisode {
            StatusBadge(
                title: session.reviewPlaylist.summaryText,
                symbol: session.reviewMode.symbolName,
                tone: session.reviewPlaylist.isEmpty ? .neutral : .info
            )
            .fixedSize()
            .help(
                session.baselineLabel.map { "Comparing against \($0)" }
                    ?? session.reviewMode.helpText
            )

            HStack(spacing: Space.xs) {
                Button {
                    model.stepTheaterQCRange(delta: -1)
                } label: {
                    Label("Previous Range", systemImage: "backward.end.fill")
                }
                .help("Jump to the previous review range")
                .accessibilityLabel("Previous review range")

                Button {
                    model.stepTheaterQCRange(delta: 1)
                } label: {
                    Label("Next Range", systemImage: "forward.end.fill")
                }
                .help("Jump to the next review range")
                .accessibilityLabel("Next review range")
            }
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .fixedSize()
            .disabled(session.reviewPlaylist.isEmpty || !player.isFileLoaded || session.isComposing)
        }
    }

    @ViewBuilder private var resumeButton: some View {
        if session.viewingProgress.lastPositionMs > 0 {
            let resumeLabel = SeasonTranslationMemoryEngine.formatCompactTimestamp(session.viewingProgress.lastPositionMs)
            Button {
                model.resumeTheaterQCFromSavedPosition()
            } label: {
                Label("Resume \(resumeLabel)", systemImage: "arrow.counterclockwise.circle")
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(!player.isFileLoaded || session.isComposing)
            .help("Seek to your saved Theater QC position (\(resumeLabel))")
            .accessibilityLabel("Resume playback at \(resumeLabel)")
        }
    }
}

/// 17d: marks the OP and ED at the playhead. A complete range saves itself to the season.
private struct TheaterQCSongControls: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let player: PsychoFramePlayerController

    var body: some View {
        let marks = model.seasonSongMarks(for: session.scope)
        let episode = session.scope.episodeID
        Menu {
            ForEach(OPEDKind.allCases) { kind in
                let title = kind.shortTitle, saved = marks.mark(kind, episodeID: episode)
                Section(kind.title) {
                    Button("Set \(title) Start Here") { model.setTheaterQCSong(kind, .start) }
                    Button("Set \(title) End Here") { model.setTheaterQCSong(kind, .end) }
                    if let saved {
                        Button("Jump to \(title)") { model.seekTheaterQC(toMs: saved.startMs) }
                    }
                    if session.scope.isJob, let other = marks.latest(kind, excluding: episode) {
                        Button("Apply Season \(title) from \(other.episodeTitle)") { model.applyTheaterQCSeasonSong(other) }
                    }
                    Button("Clear \(title) Range") { model.clearTheaterQCSong(kind) }
                        .disabled(saved == nil && session.songDrafts[kind] == nil)
                }
            }
        } label: {
            Label("OP / ED", systemImage: "music.note")
        }
        .menuStyle(.button)
        .controlSize(.small)
        .fixedSize()
        .disabled(!player.isFileLoaded || session.isComposing)
        .help("Mark where the OP and ED start and end at the playhead. A complete range is saved for the whole season, with its lyrics")

        ForEach(OPEDKind.allCases) { kind in
            if let draft = session.songDrafts[kind] {
                StatusBadge(title: progress(kind, draft), symbol: "music.note", tone: .warning)
                    .fixedSize()
            } else if let saved = marks.mark(kind, episodeID: episode) {
                StatusBadge(title: SeasonSongCopy.saved(saved), symbol: "checkmark.circle.fill", tone: .ready)
                    .fixedSize()
                    .help(saved.lines.isEmpty ? "No lyrics were found in this range" : "Saved with \(saved.lines.count) lyric lines")
            }
        }
    }

    private func progress(_ kind: OPEDKind, _ draft: SeasonSongRangeDraft) -> String {
        if let start = draft.startMs { return "\(kind.shortTitle) from \(SeasonSongCopy.time(start)) · Set End" }
        return "\(kind.shortTitle) to \(SeasonSongCopy.time(draft.endMs ?? 0)) · Set Start"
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
        let composing = session.isComposing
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

            // Full titles when there is room, then icons for the secondary controls, then two rows.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.sm) {
                    transport(loaded: loaded, composing: composing)
                    Divider().frame(height: Space.lg)
                    trackControls(loaded: loaded, composing: composing).labelStyle(.titleAndIcon)
                    playbackControls(loaded: loaded)
                    Spacer(minLength: Space.sm)
                    noteControls(loaded: loaded, composing: composing).labelStyle(.titleAndIcon)
                }
                HStack(spacing: Space.sm) {
                    transport(loaded: loaded, composing: composing)
                    Divider().frame(height: Space.lg)
                    trackControls(loaded: loaded, composing: composing).labelStyle(.iconOnly)
                    playbackControls(loaded: loaded)
                    Spacer(minLength: Space.sm)
                    noteControls(loaded: loaded, composing: composing).labelStyle(.titleAndIcon)
                }
                VStack(spacing: Space.sm) {
                    HStack(spacing: Space.sm) {
                        transport(loaded: loaded, composing: composing)
                        Spacer(minLength: Space.sm)
                        playbackControls(loaded: loaded)
                    }
                    HStack(spacing: Space.sm) {
                        trackControls(loaded: loaded, composing: composing).labelStyle(.iconOnly)
                        Spacer(minLength: Space.sm)
                        noteControls(loaded: loaded, composing: composing).labelStyle(.titleAndIcon)
                    }
                }
            }
        }
        .padding(Space.md)
        .theaterQCBarButtons()
        .kitGlassPanel(overMedia: true)
    }

    private func transport(loaded: Bool, composing: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Button {
                model.replayTheaterQCBack5s()
            } label: {
                Label("Replay -5 s", systemImage: "gobackward.5")
            }
            .help("Replay -5 seconds without pausing (← or Gamepad L1)")

            Button {
                model.stepTheaterQC(frames: -1)
            } label: {
                Label("Previous Frame", systemImage: "backward.frame")
            }
            .help("Previous frame (comma or ⌥←)")

            TheaterPlayPauseButton(player: player) { model.toggleTheaterQCPlayback() }

            Button {
                model.stepTheaterQC(frames: 1)
            } label: {
                Label("Next Frame", systemImage: "forward.frame")
            }
            .help("Next frame (period or ⌥→)")

            Button {
                model.jumpTheaterQC(byMs: AppModel.theaterQCJumpMs)
            } label: {
                Label("Forward 5 Seconds", systemImage: "goforward.5")
            }
            .help("Forward 5 seconds (→)")
        }
        .labelStyle(.iconOnly)
        .fixedSize()
        .disabled(!loaded || composing)
    }

    private func trackControls(loaded: Bool, composing: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Button {
                model.flipTheaterQCTrack()
            } label: {
                Label("Flip Track", systemImage: "arrow.left.arrow.right")
            }
            .disabled(!session.canFlip || composing)
            .help(session.canFlip ? "Flip between the two subtitle tracks (A or Tab)" : "Only one subtitle track is available")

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
            .theaterQCBarToggle(isOn: session.loopedCueRange != nil)
            .disabled(!loaded || composing)
            .help("Loop playback across the active cue with ±300 ms padding (L or Gamepad Y)")
        }
        .fixedSize()
    }

    private func playbackControls(loaded: Bool) -> some View {
        HStack(spacing: Space.sm) {
            PsychoFrameVolumeControl(controller: player, isDisabled: !loaded)
            TheaterQCSpeedMenu(player: player)
        }
        .fixedSize()
    }

    private func noteControls(loaded: Bool, composing: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Button {
                model.quickMarkTheaterQCNote(undoManager: undoManager)
            } label: {
                Label("Quick Mark", systemImage: "bookmark.circle")
            }
            .help("Drop a timestamped QC note at the live playhead without pausing playback (⇧N or Gamepad B)")

            Button {
                model.beginTheaterQCNote()
            } label: {
                Label("Log QC Note", systemImage: "square.and.pencil")
            }
            .buttonStyle(TheaterQCBarButtonStyle(isProminent: true))
            .help("Pause and log a timestamped QC note with a frame grab (N)")
        }
        .fixedSize()
        .disabled(!loaded || composing || !session.notesLoaded)
    }
}

/// A choice that looks like the buttons beside it. A native picker leaves the color of its label to AppKit, which turns
/// it white whenever another window has the keyboard.
private struct TheaterQCBarMenu<Option: Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let help: String
    var isProminent = false
    /// As wide as the widest option, so nothing beside the menu moves.
    var keepsWidth = false
    let label: (Option) -> String

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: Space.xs) {
                ZStack {
                    if keepsWidth {
                        ForEach(options, id: \.self) { Text(label($0)).fontWeight(.semibold).hidden() }
                    }
                    Text(label(selection))
                }
                .monospacedDigit()
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
                    .fontWeight(.medium)
            }
        }
        .menuStyle(.button)
        .buttonStyle(TheaterQCBarButtonStyle(isProminent: isProminent))
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
    }
}

/// The playback speed, solid while it is not 1×.
struct TheaterQCSpeedMenu: View {
    let player: PsychoFramePlayerController

    var body: some View {
        TheaterQCBarMenu(
            title: "Playback speed", options: PsychoFramePlayerController.speedOptions,
            selection: Bindable(player).selectedSpeed, help: "Playback speed (0.5× to 2×)",
            isProminent: player.selectedSpeed != 1, keepsWidth: true
        ) { PsychoFramePlayerController.speedTitle($0) }
            .disabled(!player.isFileLoaded)
    }
}

/// Reads `isPlaying` in a leaf so play state changes redraw only this button.
struct TheaterPlayPauseButton: View {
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
struct TheaterQCScrubber: View {
    let clock: PlaybackClock
    let durationMs: Int
    let tickMs: [Int]
    let highlightedRanges: [TheaterPlaybackRange]
    let isPlaying: Bool
    let isEnabled: Bool
    var showsTotal = true
    var help = "Drag to scrub. Marks show logged QC notes."
    /// 18o: shows the frame of the video instead of the time.
    var frames: VideoFrameTimeline? = nil
    var onTick: (Int, Bool) -> Void = { _, _ in }
    let onScrub: (Int) -> Void
    let onCommit: (Int) -> Void

    @State private var currentMs = 0
    @State private var dragMs: Int?

    var body: some View {
        let total = max(0, durationMs)
        let shown = dragMs ?? currentMs
        let progress = total > 0 ? min(1, max(0, Double(shown) / Double(total))) : 0

        HStack(spacing: Space.sm) {
            Group {
                if let frames {
                    FrameReadout(frame: frames.frameIndex(atPlayerMs: shown), count: frames.frameCount, showsCount: showsTotal)
                } else {
                    Text(SubtitleCue.formatMs(shown))
                }
            }
                .font(.caption.monospacedDigit().weight(.medium))
                .lineLimit(1)
                // The track gives way first, so the time is never cut short.
                .fixedSize()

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
            .accessibilityValue(frames.map { "Frame \($0.frameIndex(atPlayerMs: shown))" } ?? SubtitleCue.formatMs(shown))
            .help(help)

            if showsTotal, frames == nil {
                Text(SubtitleCue.formatMs(total))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .task(id: ObjectIdentifier(clock)) {
            for await time in clock.ticks(every: .milliseconds(33)) {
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
                TheaterCopyMarkdownButton(title: "Copy QC Notes Markdown", notes: session.notes)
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

            ClearContentsButton(
                "Clear QC Notes", isDisabled: session.notes.isEmpty,
                help: "Delete every QC note for this episode",
                message: "This deletes \(session.notes.count == 1 ? "the QC note" : "all \(session.notes.count) QC notes") for this episode, with frame grabs. Subtitles stay. ⌘Z brings the notes back."
            ) {
                model.clearTheaterQCNotes(undoManager: undoManager)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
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
                    .foregroundStyle(Surface.quietText)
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

                TheaterCopyMarkdownButton(title: "Copy Markdown", notes: [note])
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

/// Nothing else shows that the clipboard changed, so the button itself turns into a checkmark for a moment.
private struct TheaterCopyMarkdownButton: View {
    @Environment(AppModel.self) private var model
    let title: String
    let notes: [TheaterQCNote]
    @State private var copies = 0
    @State private var isCopied = false

    var body: some View {
        Button {
            model.copyTheaterQCMarkdown(notes)
            copies += 1
        } label: {
            Label(isCopied ? "Copied" : title, systemImage: isCopied ? "checkmark" : "doc.on.doc")
        }
        .labelStyle(.iconOnly)
        .contentTransition(.symbolEffect(.replace))
        .task(id: copies) {
            guard copies > 0 else { return }
            isCopied = true
            try? await Task.sleep(for: AppModel.theaterQCPillDwell)
            if !Task.isCancelled { isCopied = false }
        }
    }
}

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
        case (123, []), (123, [.shift]): self = .jump(-AppModel.theaterQCJumpMs)
        case (124, []), (124, [.shift]): self = .jump(AppModel.theaterQCJumpMs)
        case (123, [.option]): self = .step(-1)
        case (124, [.option]): self = .step(1)
        case (48, []): self = .flip
        default:
            switch (key, flags) {
            case (",", []): self = .step(-1)
            case (".", []): self = .step(1)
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

/// Theater-scoped key monitor with the same guards as `ReviewKeyMonitor`, which waits while Theater QC is open.
struct TheaterQCKeyMonitor: NSViewRepresentable {
    let handle: @MainActor (TheaterQCKey) -> Bool

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) { view.handle = handle }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: KeyMonitorView {
        var handle: @MainActor (TheaterQCKey) -> Bool = { _ in false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // An editor in the workspace behind Theater QC must not keep the keyboard.
            window?.makeFirstResponder(nil)
        }

        override func consumes(_ press: KeyDown, isEditingText: Bool) -> Bool {
            guard let key = TheaterQCKey(code: press.code, key: press.key, flags: press.flags, isEditingText: isEditingText) else {
                return false
            }
            guard press.isRepeat else { return handle(key) }
            switch key {
            case .step, .jump: return handle(key)
            // Holding a key plays, flips or closes once.
            default: return true
            }
        }
    }
}

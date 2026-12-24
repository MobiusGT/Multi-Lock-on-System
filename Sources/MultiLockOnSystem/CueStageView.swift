import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b One picture with its line

/// A large picture of a cue with everything needed to correct its line. The gallery of STT Compare puts its video there, and
/// the sheet behind a row's thumbnail the full frame. The solvers in the Kit decide every size.
struct CueStageView<Picture: View>: View {
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let layers: STTLayerVisibility
    let warning: CueHygieneIndex.Warning?
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    let step: @MainActor (Int) -> Void
    /// The gallery also combines and deletes lines.
    var lineActions: CueLineActions? = nil
    var notices: [EpisodeNotice] = []
    let size: CueStageSize
    @ViewBuilder let picture: Picture

    var body: some View {
        let layout = size.placement == .trailing
            ? AnyLayout(HStackLayout(alignment: .top, spacing: size.spacing))
            : AnyLayout(VStackLayout(spacing: size.spacing))
        layout {
            VStack(spacing: size.spacing) {
                VStack(spacing: Space.sm) {
                    picture
                    if size.hasCaption {
                        CueLineHeading(cue: cue, rows: rows, step: step)
                            .frame(height: Space.xxl)
                    }
                }
                if size.panelHeight > 0 {
                    CueSpeechPanel(cue: cue, layers: layers)
                        .frame(height: size.panelHeight)
                }
            }
            .frame(width: size.pictureWidth)
            CueStageEditor(
                cue: cue, rows: rows, layers: size.panelHeight > 0 ? .none : layers, warning: warning, track: $track,
                focus: $focus, spelling: spelling, step: step, hasHeading: !size.hasCaption,
                isTight: size.editor.height < LayoutMetric.stageEditorRoomyHeight, lineActions: lineActions, notices: notices
            )
            // A new line starts with its own text. Nothing typed over the last one can reach it.
            .id(cue.uid)
            .frame(width: size.editor.width, height: size.editor.height)
        }
    }
}

struct CueStageSize {
    let placement: FrameLightboxLayoutSolver.Placement
    let pictureWidth: CGFloat
    let editor: CGSize
    /// The number and times of the line are under the picture instead of in the editor.
    var hasCaption = false
    /// Transcripts under the picture. Zero keeps them in the editor.
    var panelHeight: CGFloat = 0
    let spacing: CGFloat
}

struct CueLineActions {
    let next: String?
    let combineCount: Int
    let combineIssue: CueCoalescingEngine.CombineIssue?
    let combine: @MainActor () -> Void
    let delete: @MainActor () -> Void
}

/// 18f: a source video that gives no frame, because its file is away or because it cannot be read.
struct MissingFrame: Equatable {
    let path: String
    let isOffline: Bool

    var title: String { isOffline ? "Media Offline" : "No Frame" }
    var detail: String { isOffline ? "Source video unavailable" : "No picture could be read from this source" }
    var filename: String { path.isEmpty ? "No source file is set for this episode" : URL(filePath: path).lastPathComponent }
    var summary: String { "\(title). \(detail). \(filename)" }
    var folder: String? { path.isEmpty ? nil : (path as NSString).deletingLastPathComponent }
}

/// Stands in for the picture of a line. The text, its tags and the steps to the other lines work as usual.
struct MissingFramePanel: View {
    let frame: MissingFrame

    var body: some View {
        VStack(spacing: Space.xs) {
            Image(systemName: frame.isOffline ? "externaldrive.badge.xmark" : "photo.badge.exclamationmark")
                .font(.title2)
                .foregroundStyle(.secondary)
                .padding(.bottom, Space.xs)
            Text(frame.title)
                .font(.headline)
            Text(frame.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(frame.filename)
                .font(.callout)
                .padding(.top, Space.xs)
            if let folder = frame.folder {
                Text("Expected in \(folder)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(2)
        .truncationMode(.middle)
        .multilineTextAlignment(.center)
        .padding(Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.videoCanvas)
        .environment(\.colorScheme, .dark)
        .help(frame.path)
    }
}

/// The still frame at the middle of a cue. It comes from the loader that also cuts the pictures of the rows, so they always
/// show the same moment. The caller gives it the shape of the video.
struct CueStillFrame: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    let next: SubtitleCue?
    /// 18k: a video is behind it. Then a frame that is still being read leaves the video in sight instead of a black box.
    var isCover = false
    /// Width divided by height of the loaded frame. A file that was never probed has no other source for it.
    let onAspectRatio: @MainActor (Double) -> Void
    @State private var loaded: (request: ReviewFrameRequest, image: CGImage)?
    @State private var missing: (request: ReviewFrameRequest, frame: MissingFrame)?

    var body: some View {
        let request = ReviewFrameRequest(cue)
        ZStack {
            // Another cue's frame never stands in for this one.
            if let image = image(for: request) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            } else if isCover {
                Color.clear
            } else if let missing, missing.request == request {
                MissingFramePanel(frame: missing.frame)
            } else {
                Surface.videoCanvas
                ProgressView("Loading full frame…")
                    .controlSize(.small)
                    .environment(\.colorScheme, .dark)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(missing?.request == request ? missing?.frame.summary ?? "" : "Video frame of line \(cue.index)")
        .task(id: request) {
            // Lines that only pass by while an arrow key is held never start a decode.
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard let image = await model.loadFullFrame(for: cue) else {
                let frame = await model.missingFrame(for: cue)
                if !Task.isCancelled { missing = (request, frame) }
                return
            }
            guard !Task.isCancelled else { return }
            if image.height > 0 { onAspectRatio(Double(image.width) / Double(image.height)) }
            loaded = (request, image)
            // Reads the next frame ahead, so stepping forward shows it at once.
            if let next { _ = await model.loadFullFrame(for: next) }
        }
    }

    /// A frame that was read before is there with the first draw.
    private func image(for request: ReviewFrameRequest) -> CGImage? {
        if let loaded, loaded.request == request { return loaded.image }
        return missing?.request == request ? nil : model.cueStills.cachedStill(for: model.stillDescriptor(for: cue))
    }
}

extension [SubtitleCue] {
    func element(after cue: SubtitleCue) -> SubtitleCue? {
        guard let index = firstIndex(where: { $0.uid == cue.uid }), index + 1 < count else { return nil }
        return self[index + 1]
    }

    func element(before cue: SubtitleCue) -> SubtitleCue? {
        guard let index = firstIndex(where: { $0.uid == cue.uid }), index > 0 else { return nil }
        return self[index - 1]
    }
}

/// What was said, one row for each layer that is on.
struct CueSpeech: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let layers: STTLayerVisibility
    var isTight = false

    /// Whether there is nothing to show with the layers that are on.
    static func isEmpty(_ cue: SubtitleCue, _ layers: STTLayerVisibility) -> Bool {
        (!layers.showOriginal || cue.sttOriginal.isEmpty) && (!layers.showRomanized || cue.sttRomanized.isEmpty)
            && (!layers.showEnglish || cue.sttEnglish.isEmpty)
    }

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.sm, verticalSpacing: isTight ? Space.xs / 2 : Space.xs) {
            if layers.showOriginal { row("Original STT", cue.sttOriginal) }
            if layers.showRomanized { row("Romanized", cue.sttRomanized) }
            if layers.showEnglish {
                row("English STT", cue.sttEnglish) {
                    // Beside the text, as in the table. In a small window there is no room for a row below it.
                    Button("Copy") { model.editLine(cue.sttEnglish, uid: cue.uid, undoManager: undoManager) }
                        .controlSize(.mini)
                        .fixedSize()
                        .disabled(!cue.cueLocks.canMutateText || cue.sttEnglish == cue.editedText)
                        .accessibilityLabel("Copy to Editor")
                        .help("Replace the subtitle with the English transcript (undo with ⌘Z)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, isTight ? Space.xs / 2 : Space.sm)
    }

    @ViewBuilder
    private func row(_ title: String, _ text: String, @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        if !text.isEmpty {
            GridRow {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(text)
                        .font(isTight ? .subheadline : .callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    action()
                }
            }
        }
    }
}

/// The transcripts in a place of their own. It keeps its place for a line without any, so the page does not jump.
///
/// 18h: rows that do not fit move closer together before anything has to scroll, so **Copy** in the last one is never cut off.
struct CueSpeechPanel: View {
    let cue: SubtitleCue
    let layers: STTLayerVisibility

    var body: some View {
        ViewThatFits(in: .vertical) {
            if CueSpeech.isEmpty(cue, layers) {
                Text("No audio transcript for this line.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(Space.sm)
            } else {
                CueSpeech(cue: cue, layers: layers)
                CueSpeech(cue: cue, layers: layers, isTight: true)
                ScrollView { CueSpeech(cue: cue, layers: layers, isTight: true) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .id(cue.uid)
    }
}

/// Which line this is, with the buttons to the lines around it. One row at every width: a narrow one has smaller times and leaves
/// the count to the tooltip of the buttons.
private struct CueLineHeading: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let step: @MainActor (Int) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(.regular)
            row(.compact)
            if model.sttCompareTimingDisplay == .frames { row(.tight) }
        }
    }

    private func row(_ size: FrameRangeEditor.Size) -> some View {
        HStack(spacing: size == .tight ? Space.xs : Space.sm) {
            CueLineTimes(cue: cue, size: size)
            Spacer(minLength: 0)
            CueLineSteps(cue: cue, rows: rows, isCompact: size != .regular, step: step)
        }
    }
}

/// The number of a line with its times. As frames, they can be changed here.
struct CueLineTimes: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    var size = FrameRangeEditor.Size.regular

    var body: some View {
        let showsFrames = model.sttCompareTimingDisplay == .frames
        HStack(alignment: showsFrames ? .center : .firstTextBaseline, spacing: size == .regular ? Space.sm : Space.xs) {
            Text(cue.numberLabel)
                .font(size == .regular || !showsFrames ? .headline : .callout.weight(.semibold))
                .monospacedDigit()
                .fixedSize()
            if showsFrames {
                FrameRangeEditor(cue: cue, size: size)
            } else {
                Text("\(SubtitleCue.formatMs(cue.startMs)) → \(SubtitleCue.formatMs(cue.endMs))")
                    .font((size == .regular ? Font.callout : .caption).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .lineLimit(1)
        .modifier(FrameTimingNoteOverlay(cueUID: cue.uid))
    }
}

struct CueLineSteps: View {
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    var isCompact = false
    let step: @MainActor (Int) -> Void

    var body: some View {
        let place = rows.firstIndex { $0.uid == cue.uid } ?? 0, count = "\(place + 1) of \(rows.count)"
        HStack(spacing: Space.xs) {
            if !isCompact {
                Text(count)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ControlGroup {
                Button("Previous Line", systemImage: "chevron.left") { step(-1) }
                    .disabled(place == 0)
                    .help("Show the line before (←). This is \(count)")
                Button("Next Line", systemImage: "chevron.right") { step(1) }
                    .disabled(place + 1 >= rows.count)
                    .help("Show the next line (→). This is \(count)")
            }
            .labelStyle(.iconOnly)
        }
        .controlSize(.small)
        .fixedSize()
    }
}

/// The line itself: its place, its text in both tracks, its warnings, what was said, and its tags.
private struct CueStageEditor: View {
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let layers: STTLayerVisibility
    let warning: CueHygieneIndex.Warning?
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    let step: @MainActor (Int) -> Void
    let hasHeading: Bool
    /// A small window: the parts move closer together, so a line with a warning and transcripts still shows whole.
    let isTight: Bool
    let lineActions: CueLineActions?
    let notices: [EpisodeNotice]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ScrollView {
                VStack(alignment: .leading, spacing: isTight ? Space.xs : Space.sm) {
                    if hasHeading { CueLineHeading(cue: cue, rows: rows, step: step) }
                    CueStageText(cue: cue, warning: warning, track: $track, focus: $focus, spelling: spelling, isTight: isTight)
                    if !CueSpeech.isEmpty(cue, layers) {
                        CueSpeech(cue: cue, layers: layers, isTight: isTight)
                            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(2)
            }
            .scrollBounceBehavior(.basedOnSize)
            if !notices.isEmpty {
                EpisodeNoticeCard(notices: notices)
                    .padding(.horizontal, 2)
            }
            // Always in sight, with the buttons in the same place for every line.
            CueStageTags(cue: cue, lineActions: lineActions)
                .padding(2)
        }
    }
}

/// What the line is: a sign, or part of a song. The buttons that change the list of lines are here too: the gallery combines and
/// deletes lines, and the frame sheet only deletes them.
struct CueStageTags: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    var lineActions: CueLineActions? = nil
    var delete: (@MainActor () -> Void)? = nil

    var body: some View {
        let sign = SignTag(cue, model: model, undoManager: undoManager)
        VStack(alignment: .leading, spacing: Space.sm) {
            if sign.isSign { SignCommentField(tag: sign) }
            WrappingRow(spacing: Space.xs) {
                SignTagButton(tag: sign)
                SongTagPicker(tags: LineTagButtons(cue, model: model, undoManager: undoManager))
                if let lineActions {
                    Button("OP/ED Lyrics…") {
                        model.openThemeLyrics(for: cue.jobUID, section: cue.song.section)
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.tint)
                    .fixedSize()
                    .help("Edit lyrics and fix the opening or ending in this episode")
                    HStack(spacing: Space.xs) {
                        CombineLinesButton(
                            selectedCount: lineActions.combineCount, issue: lineActions.combineIssue, next: lineActions.next,
                            action: lineActions.combine
                        )
                        DeleteLineButton(cue: cue, delete: lineActions.delete)
                    }
                    .fixedSize()
                    .rowTrailing()
                } else if let delete {
                    DeleteLineButton(cue: cue, delete: delete).rowTrailing()
                }
            }
        }
    }
}

/// Deletes the line in view. A locked one has to be unlocked first.
struct DeleteLineButton: View {
    let cue: SubtitleCue
    let delete: @MainActor () -> Void

    var body: some View {
        let isLocked = !cue.cueLocks.permits(structural: true)
        Button(role: .destructive, action: delete) {
            Image(systemName: "trash")
                .foregroundStyle(isLocked ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Surface.danger))
                .frame(width: Space.xxl, height: Space.xl)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .disabled(isLocked)
        .accessibilityLabel("Delete line \(cue.index)")
        .help(isLocked ? "Unlock this line to delete it" : "Delete this line (⌘⌫, undo with ⌘Z)")
    }
}

/// Where the line is and what was found out about it.
private struct CueStageBadges: View {
    let cue: SubtitleCue

    var body: some View {
        if cue.zoneRaw == ZoneKind.top.rawValue {
            StatusBadge(title: "Top (\\an8)", symbol: "arrow.up.to.line", tone: .info)
        }
        if cue.isTaggedSign { SignBadge(comment: cue.signComment) }
        SongBadge(song: cue.song)
        if cue.isVerified { StatusBadge(title: "Verified", symbol: "checkmark.circle.fill", tone: .ready) }
        if cue.hasSTTMismatch {
            StatusBadge(title: CueFlagReason.sttMeaningDivergence.rawValue, symbol: CueFlagReason.sttMeaningDivergence.symbol, tone: .warning)
        }
        if !cue.sttSpeakerLabel.isEmpty {
            StatusBadge(title: cue.sttSpeakerLabel, symbol: "person.wave.2", tone: .info)
        }
    }
}

/// The text of one line with everything that is about it. Every change goes straight to the cue, and one stretch of typing is
/// one undo step.
///
/// These are up to three views, not one, so the stack or `FrameStageLayout` around them decides where each of them goes: the row
/// with the tracks, locks and badges, the text box, and the warning.
struct CueStageText: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let warning: CueHygieneIndex.Warning?
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    let isTight: Bool
    /// 18m: the editor of **Classic** in a low pane. The badges are symbols and the text is smaller.
    var isCompact = false
    /// **Classic** shows the warning below the text with everything else that is about the line.
    var showsWarning = true
    @State private var draft = ""
    /// The draft that was saved last, and the text it became. Any other stored text came from outside, such as ⌘Z or **Fix**.
    @State private var saved = ""
    @State private var stored: String?
    /// The line before the typing started. What is typed over `eng` is stored by comparing with it.
    @State private var line: HonorificLine?

    var body: some View {
        let isLocked = !cue.cueLocks.canMutateText
        // 18h: one row that wraps. The tracks and locks fill the first line of the narrowest editor, and the badges flow on.
        WrappingRow(spacing: Space.xs) {
            if line != nil {
                Picker("Track", selection: $track) {
                    ForEach([HonorificTrack.enm, .eng], id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Edit the enm track with honorifics or the eng track without them. Both stay in step")
            }
            // The lit lock button says the same.
            if isLocked, !isCompact {
                StatusBadge(title: "Text locked", symbol: "lock.fill", tone: .warning)
                    .fixedSize()
                    .help("Unlock the text to edit this line")
            }
            CueLockControls(
                locks: cue.cueLocks,
                onToggleTextLock: { model.toggleCueTextLock(uid: cue.uid, undoManager: undoManager) },
                onToggleTimingLock: { model.toggleCueTimingLock(uid: cue.uid, undoManager: undoManager) }
            )
            if isCompact { CueStageBadges(cue: cue).labelStyle(.iconOnly) } else { CueStageBadges(cue: cue) }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stagePart(.status)

        SpelledTextField(
            title: "Subtitle text", text: $draft, cue: cue, spelling: spelling, style: isCompact ? .body : .title3, lines: isTight && isLocked ? 1...5 : 2...5,
            focus: $focus, eng: track == .eng ? line : nil
        )
        .disabled(isLocked)
        .help(isLocked ? "Text is locked. Unlock it to edit this line" : "Edit the subtitle while looking at its frame (undo with ⌘Z)")
        .onChange(of: cue.editedText, initial: true) { if cue.editedText != stored { load() } }
        .onChange(of: track) { load() }
        .onChange(of: focus) { if focus != cue.uid { load() } }
        .onChange(of: draft) { save() }
        .stagePart(.text)

        if showsWarning, let callout = HygieneCallout(warning, of: cue, model: model, undoManager: undoManager, isTight: isTight) {
            callout.stagePart(.warning)
        }
    }

    private func load() {
        line = model.honorificLine(for: cue)
        stored = cue.editedText
        saved = track == .eng ? line?.eng ?? cue.editedText : cue.editedText
        draft = saved
    }

    private func save() {
        guard draft != saved else { return }
        guard model.editLine(draft, uid: cue.uid, eng: track == .eng ? line : nil, undoManager: undoManager) else {
            draft = saved
            return
        }
        saved = draft
        stored = cue.editedText
    }
}

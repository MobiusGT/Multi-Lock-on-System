import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b One picture with its line

/// A large picture of a cue with everything needed to correct its line. The gallery of STT Compare puts its video there, and
/// the sheet behind a row's thumbnail the full frame. The solvers in the Kit decide every size.
struct CueStageView<Picture: View>: View {
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let layers: STTLayerVisibility
    let findings: [SubtitleHygieneFinding]
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    let step: @MainActor (Int) -> Void
    /// The gallery also combines and deletes lines.
    var lineActions: CueLineActions? = nil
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
                cue: cue, rows: rows, layers: size.panelHeight > 0 ? .none : layers, findings: findings, track: $track,
                focus: $focus, spelling: spelling, step: step, hasHeading: !size.hasCaption,
                isTight: size.editor.height < LayoutMetric.stageEditorHeight + Space.md, lineActions: lineActions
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
    /// Width divided by height of the loaded frame. A file that was never probed has no other source for it.
    let onAspectRatio: @MainActor (Double) -> Void
    @State private var loaded: (request: ReviewFrameRequest, image: CGImage)?
    @State private var missing: (request: ReviewFrameRequest, frame: MissingFrame)?

    var body: some View {
        let request = ReviewFrameRequest(cue)
        ZStack {
            // Another cue's frame never stands in for this one.
            if let loaded, loaded.request == request {
                Image(decorative: loaded.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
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
}

extension [SubtitleCue] {
    func element(after cue: SubtitleCue) -> SubtitleCue? {
        guard let index = firstIndex(where: { $0.uid == cue.uid }), index + 1 < count else { return nil }
        return self[index + 1]
    }
}

/// What was said, one row for each layer that is on.
private struct CueSpeech: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let layers: STTLayerVisibility
    var isTight = false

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

/// The transcripts in the room under the video. It keeps its place for a line without any, so the page does not jump.
private struct CueSpeechPanel: View {
    let cue: SubtitleCue
    let layers: STTLayerVisibility

    var body: some View {
        ScrollView {
            if CueSpeech.isEmpty(cue, layers) {
                Text("No audio transcript for this line.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.sm)
            } else {
                CueSpeech(cue: cue, layers: layers)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .id(cue.uid)
    }
}

/// Which line this is, with the buttons to the lines around it.
private struct CueLineHeading: View {
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let step: @MainActor (Int) -> Void

    var body: some View {
        HStack(spacing: Space.sm) {
            CueLineTimes(cue: cue)
            Spacer(minLength: 0)
            CueLineSteps(cue: cue, rows: rows, step: step)
        }
        .controlSize(.small)
    }
}

private struct CueLineTimes: View {
    let cue: SubtitleCue

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(cue.numberLabel)
                .font(.headline)
                .monospacedDigit()
            Text("\(SubtitleCue.formatMs(cue.startMs)) → \(SubtitleCue.formatMs(cue.endMs))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .lineLimit(1)
    }
}

private struct CueLineSteps: View {
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let step: @MainActor (Int) -> Void

    var body: some View {
        let place = rows.firstIndex { $0.uid == cue.uid } ?? 0
        HStack(spacing: Space.xs) {
            Text("\(place + 1) of \(rows.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            ControlGroup {
                Button("Previous Line", systemImage: "chevron.left") { step(-1) }
                    .disabled(place == 0)
                    .help("Show the line before (←)")
                Button("Next Line", systemImage: "chevron.right") { step(1) }
                    .disabled(place + 1 >= rows.count)
                    .help("Show the next line (→)")
            }
            .labelStyle(.iconOnly)
        }
        .fixedSize()
    }
}

/// The line itself: its place, its text in both tracks, its warnings, what was said, and the sign tag.
private struct CueStageEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let layers: STTLayerVisibility
    let findings: [SubtitleHygieneFinding]
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    let step: @MainActor (Int) -> Void
    let hasHeading: Bool
    /// The smallest window: the parts move closer together, so a line with a warning and transcripts still shows whole.
    let isTight: Bool
    let lineActions: CueLineActions?

    var body: some View {
        let sign = SignTag(cue, model: model, undoManager: undoManager)
        VStack(alignment: .leading, spacing: Space.xs) {
            ScrollView {
                VStack(alignment: .leading, spacing: isTight ? Space.xs : Space.sm) {
                    if hasHeading { header(sign) } else { badges(sign) }
                    CueStageText(cue: cue, track: $track, focus: $focus, spelling: spelling, isTight: isTight)
                    HygieneCallout(findings, of: cue, model: model, undoManager: undoManager, isTight: isTight)
                    if !CueSpeech.isEmpty(cue, layers) {
                        CueSpeech(cue: cue, layers: layers, isTight: isTight)
                            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(2)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Always in sight, with the buttons in the same place for every line.
            VStack(alignment: .leading, spacing: Space.sm) {
                if sign.isSign { SignCommentField(tag: sign) }
                WrappingRow(spacing: Space.xs) {
                    SignTagButton(tag: sign)
                    SongTagPicker(tags: LineTagButtons(cue, model: model, undoManager: undoManager))
                    if let lineActions { buttons(lineActions).rowTrailing() }
                }
            }
            .padding(2)
        }
    }

    /// The steps end the first row. In a narrow column they go down beside the badges.
    private func header(_ sign: SignTag) -> some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: Space.sm) {
                CueLineHeading(cue: cue, rows: rows, step: step)
                // Badges wrap, so they never decide which of the two fits.
                badges(sign).frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: Space.sm) {
                CueLineTimes(cue: cue)
                HStack(alignment: .top, spacing: Space.sm) {
                    badges(sign)
                    Spacer(minLength: 0)
                    CueLineSteps(cue: cue, rows: rows, step: step)
                }
            }
        }
        .controlSize(.small)
    }

    @ViewBuilder
    private func badges(_ sign: SignTag) -> some View {
        let isTop = cue.zoneRaw == ZoneKind.top.rawValue
        if isTop || sign.isSign || !cue.song.isEmpty || cue.isVerified || cue.hasSTTMismatch || !cue.sttSpeakerLabel.isEmpty {
            WrappingRow(spacing: Space.xs) {
                if isTop { StatusBadge(title: "Top (\\an8)", symbol: "arrow.up.to.line", tone: .info) }
                if sign.isSign { SignBadge(comment: sign.comment) }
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
    }

    private func buttons(_ actions: CueLineActions) -> some View {
        HStack(spacing: Space.xs) {
            CombineLinesButton(
                selectedCount: actions.combineCount, issue: actions.combineIssue, next: actions.next, action: actions.combine
            )
            Button(role: .destructive, action: actions.delete) {
                Image(systemName: "trash")
                    .frame(width: Space.xxl, height: Space.xl)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(!cue.cueLocks.permits(structural: true))
            .accessibilityLabel("Delete line \(cue.index)")
            .help(cue.cueLocks.permits(structural: true) ? "Delete this line (⌘⌫, undo with ⌘Z)" : "Unlock this line to delete it")
        }
        .fixedSize()
    }
}

/// The text of one line. Every change goes straight to the cue, and one stretch of typing is one undo step.
private struct CueStageText: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    let isTight: Bool
    @State private var draft = ""
    /// The draft that was saved last, and the text it became. Any other stored text came from outside, such as ⌘Z or **Fix**.
    @State private var saved = ""
    @State private var stored: String?
    /// The line before the typing started. What is typed over `eng` is stored by comparing with it.
    @State private var line: HonorificLine?

    var body: some View {
        let isLocked = !cue.cueLocks.canMutateText
        VStack(alignment: .leading, spacing: isTight ? Space.xs : Space.sm) {
            // The tracks, the lock badge and the lock buttons share one row in the narrowest editor.
            WrappingRow(spacing: isTight ? Space.xs : Space.sm) {
                if line != nil {
                    Picker("Track", selection: $track) {
                        ForEach([HonorificTrack.enm, .eng], id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Edit the enm track with honorifics or the eng track without them. Both stay in step")
                }
                if isLocked {
                    StatusBadge(title: "Text locked", symbol: "lock.fill", tone: .warning)
                        .fixedSize()
                        .help("Unlock the text to edit this line")
                }
                CueLockControls(
                    locks: cue.cueLocks,
                    onToggleTextLock: { model.toggleCueTextLock(uid: cue.uid, undoManager: undoManager) },
                    onToggleTimingLock: { model.toggleCueTimingLock(uid: cue.uid, undoManager: undoManager) }
                )
                .rowTrailing()
            }
            .controlSize(.small)

            SpelledTextField(
                title: "Subtitle text", text: $draft, cue: cue, spelling: spelling, style: .title3, lines: isTight && isLocked ? 1...5 : 2...5, focus: $focus,
                eng: track == .eng ? line : nil
            )
                .disabled(isLocked)
                .help(isLocked ? "Text is locked. Unlock it to edit this line" : "Edit the subtitle while looking at its frame (undo with ⌘Z)")
        }
        .onChange(of: cue.editedText, initial: true) { if cue.editedText != stored { load() } }
        .onChange(of: track) { load() }
        .onChange(of: focus) { if focus != cue.uid { load() } }
        .onChange(of: draft) { save() }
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

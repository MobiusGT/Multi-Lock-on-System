import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b One frame with its line

/// Where the frame and its editor go. The frame gets the arrangement that makes it larger.
enum CueStageArrangement: Equatable {
    /// The editor is below the frame.
    case stacked
    /// The editor is to the right of the frame.
    case beside

    static func fitting(_ size: CGSize) -> CueStageArrangement {
        frameSize(.beside, in: size).height > frameSize(.stacked, in: size).height ? .beside : .stacked
    }

    /// The room for a 16:9 frame.
    static func frameSize(_ arrangement: CueStageArrangement, in size: CGSize) -> CGSize {
        let room = switch arrangement {
        case .stacked: CGSize(width: size.width, height: size.height - LayoutMetric.stageEditorHeight - Space.lg)
        case .beside: CGSize(width: size.width - editorWidth(in: size) - Space.lg, height: size.height)
        }
        let width = max(0, min(room.width, room.height * 16 / 9))
        return CGSize(width: width, height: width * 9 / 16)
    }

    /// Whole steps of the grid, so the edges of both columns stay sharp.
    static func editorWidth(in size: CGSize) -> CGFloat {
        (min(max(size.width * 0.36, LayoutMetric.stageEditorMinWidth), LayoutMetric.stageEditorMaxWidth) / 4).rounded() * 4
    }
}

/// The full frame at the middle of a cue, with everything needed to correct its line. The gallery of STT Compare and the
/// sheet behind a row's thumbnail are both this view.
struct CueStageView: View {
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let layers: STTLayerVisibility
    let findings: [SubtitleHygieneFinding]
    @Binding var track: HonorificTrack
    let focus: FocusState<UUID?>.Binding
    let step: @MainActor (Int) -> Void
    /// The gallery also combines and deletes lines.
    var lineActions: LineActions? = nil

    struct LineActions {
        let next: String?
        let combineCount: Int
        let combineIssue: CueCoalescingEngine.CombineIssue?
        let combine: @MainActor () -> Void
        let delete: @MainActor () -> Void
    }

    var body: some View {
        GeometryReader { proxy in
            let arrangement = CueStageArrangement.fitting(proxy.size)
            let layout = arrangement == .beside
                ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.lg))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.lg))
            layout {
                CueStageFrame(cue: cue, next: rows.element(after: cue))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                CueStageEditor(
                    cue: cue, rows: rows, layers: layers, findings: findings, track: $track, focus: focus, step: step,
                    lineActions: lineActions
                )
                // A new line starts with its own text. Nothing typed over the last one can reach it.
                .id(cue.uid)
                .frame(
                    width: arrangement == .beside ? CueStageArrangement.editorWidth(in: proxy.size) : nil,
                    height: arrangement == .stacked ? LayoutMetric.stageEditorHeight : nil
                )
            }
        }
    }
}

private extension [SubtitleCue] {
    func element(after cue: SubtitleCue) -> SubtitleCue? {
        guard let index = firstIndex(where: { $0.uid == cue.uid }), index + 1 < count else { return nil }
        return self[index + 1]
    }
}

/// The frame. It comes from the loader that also cuts the pictures of the rows, so they always show the same moment.
private struct CueStageFrame: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    let next: SubtitleCue?
    @State private var loaded: (request: ReviewFrameRequest, image: CGImage)?

    var body: some View {
        let request = ReviewFrameRequest(cue)
        ZStack {
            Surface.videoCanvas
            // Another cue's frame never stands in for this one.
            if let loaded, loaded.request == request {
                Image(decorative: loaded.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ProgressView("Loading full frame…")
                    .controlSize(.small)
                    .environment(\.colorScheme, .dark)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video frame of line \(cue.index)")
        .task(id: request) {
            // Lines that only pass by while an arrow key is held never start a decode.
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard let image = await model.loadFullFrame(for: cue), !Task.isCancelled else { return }
            loaded = (request, image)
            // Reads the next frame ahead, so stepping forward shows it at once.
            if let next { _ = await model.loadFullFrame(for: next) }
        }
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
    let focus: FocusState<UUID?>.Binding
    let step: @MainActor (Int) -> Void
    let lineActions: CueStageView.LineActions?

    var body: some View {
        let sign = SignTag(cue, model: model, undoManager: undoManager)
        VStack(alignment: .leading, spacing: Space.xs) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.sm) {
                    header(sign)
                    CueStageText(cue: cue, track: $track, focus: focus)
                    HygieneCallout(findings, of: cue, model: model, undoManager: undoManager)
                    speech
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
                HStack(spacing: Space.sm) {
                    times
                    Spacer(minLength: 0)
                    steps
                }
                // Badges wrap, so they never decide which of the two fits.
                badges(sign).frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: Space.sm) {
                times
                HStack(alignment: .top, spacing: Space.sm) {
                    badges(sign)
                    Spacer(minLength: 0)
                    steps
                }
            }
        }
        .controlSize(.small)
    }

    private var times: some View {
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

    private var steps: some View {
        let place = rows.firstIndex { $0.uid == cue.uid } ?? 0
        return HStack(spacing: Space.xs) {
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

    @ViewBuilder
    private func badges(_ sign: SignTag) -> some View {
        let isTop = cue.zoneRaw == ZoneKind.top.rawValue
        if isTop || sign.isSign || cue.isVerified || cue.hasSTTMismatch || !cue.sttSpeakerLabel.isEmpty {
            WrappingRow(spacing: Space.xs) {
                if isTop { StatusBadge(title: "Top (\\an8)", symbol: "arrow.up.to.line", tone: .info) }
                if sign.isSign { SignBadge(comment: sign.comment) }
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

    @ViewBuilder private var speech: some View {
        let original = layers.showOriginal ? cue.sttOriginal : "", romanized = layers.showRomanized ? cue.sttRomanized : ""
        let english = layers.showEnglish ? cue.sttEnglish : ""
        if ![original, romanized, english].allSatisfy(\.isEmpty) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                speechRow("Original STT", original)
                speechRow("Romanized", romanized)
                speechRow("English STT", english) {
                    // Beside the text, as in the table. In a small window there is no room for a row below it.
                    Button("Copy") { model.editLine(english, uid: cue.uid, undoManager: undoManager) }
                        .controlSize(.mini)
                        .fixedSize()
                        .disabled(!cue.cueLocks.canMutateText || english == cue.editedText)
                        .accessibilityLabel("Copy to Editor")
                        .help("Replace the subtitle with the English transcript (undo with ⌘Z)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.sm)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        }
    }

    @ViewBuilder
    private func speechRow(_ title: String, _ text: String, @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        if !text.isEmpty {
            GridRow {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(text)
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    action()
                }
            }
        }
    }

    private func buttons(_ actions: CueStageView.LineActions) -> some View {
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
    let focus: FocusState<UUID?>.Binding
    @State private var draft = ""
    /// The draft that was saved last, and the text it became. Any other stored text came from outside, such as ⌘Z or **Fix**.
    @State private var saved = ""
    @State private var stored: String?
    /// The line before the typing started. What is typed over `eng` is stored by comparing with it.
    @State private var line: HonorificLine?

    var body: some View {
        let isLocked = !cue.cueLocks.canMutateText
        VStack(alignment: .leading, spacing: Space.sm) {
            WrappingRow(spacing: Space.sm) {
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

            TextField("Subtitle text", text: $draft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(cue.isItalic ? .title3.italic() : .title3)
                .lineLimit(2...5)
                .focused(focus, equals: cue.uid)
                .disabled(isLocked)
                .help(isLocked ? "Text is locked. Unlock it to edit this line" : "Edit the subtitle while looking at its frame (undo with ⌘Z)")
        }
        .onChange(of: cue.editedText, initial: true) { if cue.editedText != stored { load() } }
        .onChange(of: track) { load() }
        .onChange(of: focus.wrappedValue) { if focus.wrappedValue != cue.uid { load() } }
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

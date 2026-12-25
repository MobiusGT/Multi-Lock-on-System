import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18o Time | Frames

/// Whether STT Compare shows times or frame numbers. The tooltip says how the frames of the episode are counted.
struct TimingDisplayPicker: View {
    @Environment(AppModel.self) private var model
    let jobUID: UUID?
    /// `23.976 VFR` beside the picker, where there is room for it.
    let showsRate: Bool

    var body: some View {
        let frames = model.sttCompareTimingDisplay == .frames ? jobUID.map(model.episodeFrames) : nil
        HStack(spacing: Space.sm) {
            Picker("Timing", selection: Bindable(model).sttCompareTimingDisplay) {
                ForEach(STTCompareTimingDisplay.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            if showsRate, let frames {
                Text(verbatim: frames.timeline.label)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .opacity(frames.state == .reading ? 0.6 : 1)
                    .fixedSize()
            }
        }
        .help("Show and edit the times of lines as time codes or as frame numbers" + (frames.map { ".\n\($0.help)" } ?? ""))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timing")
    }
}

// MARK: - Fields

/// A time or a frame that can be typed. Return, Tab and a click somewhere else take what was typed, and anything that makes no
/// sense goes back.
struct TimingTextField: View {
    let title: String
    let text: String
    let width: CGFloat
    let help: String
    let commit: @MainActor (String) -> Void
    @State private var draft: String?
    @FocusState private var isEditing: Bool

    var body: some View {
        // A text box also reports the text that it was given.
        TextField(title, text: Binding { draft ?? text } set: { if $0 != draft ?? text { draft = $0 } })
            .textFieldStyle(.roundedBorder)
            .font(.caption)
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .focused($isEditing)
            .frame(width: width)
            .accessibilityLabel(title)
            .help(help)
            .onSubmit {
                take()
                isEditing = false
            }
            .onChange(of: isEditing) { if !isEditing { take() } }
            // Another line can become active while someone types.
            .onDisappear(perform: take)
            .onChange(of: text) { draft = nil }
    }

    private func take() {
        guard let draft else { return }
        self.draft = nil
        commit(draft.trimmingCharacters(in: .whitespaces))
    }
}

/// The first and last frame of a line, which can be typed or moved by one, with their count and **Snap to Frames**. A narrow place
/// has arrows instead of `−1f` and `+1f`, and the narrowest has no count.
struct FrameRangeEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue

    enum Size { case regular, compact, tight }
    var size = Size.regular

    var body: some View {
        let range = model.frameRange(of: cue), uid = cue.uid
        HStack(spacing: Space.xs) {
            field(.start, range.start)
            if size != .tight {
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            field(.end, range.end)
            if size != .tight {
                Text(verbatim: range.countLabel)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text(verbatim: range.spokenLabel))
                    .help("How many frames the line shows, the first and the last one included")
            }
            Button("Snap to Frames", systemImage: "rectangle.split.3x1") { model.snapLineToFrames(uid, undoManager: undoManager) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(CueEdge.allCases.allSatisfy { $0.isLocked(cue.cueLocks) })
                .help("Snap to Frames: put the start and the end on whole frames, so the line never shows on the scene before or after (undo with ⌘Z)")
        }
        .controlSize(.small)
        .fixedSize()
    }

    private func field(_ edge: CueEdge, _ frame: Int) -> some View {
        let isLocked = edge.isLocked(cue.cueLocks), uid = cue.uid
        let help = isLocked ? "Unlock the timing to change it" : "\(edge == .start ? "First" : "Last") frame of the line (undo with ⌘Z)"
        return HStack(spacing: 2) {
            if size == .regular { step(-1, edge) }
            TimingTextField(title: "\(edge.title) Frame", text: String(frame), width: LayoutMetric.frameFieldWidth, help: help) {
                // F 2001 works too, because the lists write it that way.
                let digits = $0.drop { $0 == "F" || $0 == "f" || $0 == " " }.filter { $0 != "," }
                if let typed = Int(digits), typed != frame { model.setFrame(typed, as: edge, of: uid, undoManager: undoManager) }
            }
            if size == .regular {
                step(1, edge)
            } else {
                Stepper("\(edge.title) Frame") { model.nudgeFrame(by: 1, edge, of: uid, undoManager: undoManager) } onDecrement: {
                    model.nudgeFrame(by: -1, edge, of: uid, undoManager: undoManager)
                }
                .labelsHidden()
                .help(isLocked ? "Unlock the timing to change it" : "Move the \(edge.title.lowercased()) by one frame (undo with ⌘Z)")
            }
        }
        .disabled(isLocked)
    }

    private func step(_ delta: Int, _ edge: CueEdge) -> some View {
        Button(FrameStep.title(delta)) { model.nudgeFrame(by: delta, edge, of: cue.uid, undoManager: undoManager) }
            .buttonStyle(.borderless)
            .font(.caption2)
            .monospacedDigit()
            .accessibilityLabel(FrameStep.help(delta, edge))
            .help("\(FrameStep.help(delta, edge)) (undo with ⌘Z)")
    }
}

/// The words of `−1f` and `+1f`.
enum FrameStep {
    static func title(_ delta: Int) -> String { delta < 0 ? "−\(-delta)f" : "+\(delta)f" }
    static func help(_ delta: Int, _ edge: CueEdge) -> String { "Move the \(edge.title.lowercased()) one frame \(delta < 0 ? "earlier" : "later")" }
}

/// Says over the times of a line why a key or button changed nothing. It goes by itself and moves nothing.
struct FrameTimingNoteOverlay: ViewModifier {
    @Environment(AppModel.self) private var model
    let cueUID: UUID?

    func body(content: Content) -> some View {
        let note = model.frameTimingNote.flatMap { $0.cueUID == cueUID ? $0 : nil }
        content.overlay {
            if let note {
                Label(note.text, systemImage: note.text.hasSuffix("locked") ? "lock.fill" : "checkmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KitInk.scrimText)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(KitInk.scrim, in: Capsule())
                    .fixedSize()
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .kitMotion(.snappy, value: note)
    }
}

// MARK: - The video

/// `F 2001 / 34512`. It keeps the width of the last frame, so the scrubber beside it does not move while the video plays.
struct FrameReadout: View {
    let frame: Int
    let count: Int?
    let showsCount: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            if let count { Text(verbatim: text(count)).hidden() }
            Text(verbatim: text(frame))
        }
        .help(count.map { "Frame \(frame) of \($0). The first one is frame 0" } ?? "Frame \(frame)")
    }

    private func text(_ frame: Int) -> String {
        FrameRange.label(frame) + (showsCount ? count.map { " / \($0)" } ?? "" : "")
    }
}

/// Starts or ends the line at the frame that the video shows.
struct SetFrameEdgeButtons: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let isEnabled: Bool

    var body: some View {
        ForEach(CueEdge.allCases, id: \.self) { edge in
            let isLocked = edge.isLocked(cue.cueLocks)
            Button("Set \(edge.title)", systemImage: edge == .start ? "arrow.left.to.line" : "arrow.right.to.line") {
                model.setEdgeToVideoFrame(edge, of: cue.uid, undoManager: undoManager)
            }
            .disabled(!isEnabled || isLocked)
            .help(isLocked ? "Unlock the timing to change it"
                : "Set \(edge.title): \(edge == .start ? "start" : "end") the line at the frame of the video (\(edge == .start ? "[" : "]"))")
        }
    }
}

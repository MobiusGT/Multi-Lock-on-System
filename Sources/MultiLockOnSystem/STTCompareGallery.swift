import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b Gallery

/// STT Compare one line at a time, like Finder's gallery: a large frame, its line, and a strip with every line below.
struct STTCompareGallery: View {
    let cue: SubtitleCue
    let rows: [SubtitleCue]
    let layers: STTLayerVisibility
    let findings: [SubtitleHygieneFinding]
    @Binding var track: HonorificTrack
    let focus: FocusState<UUID?>.Binding
    let select: @MainActor (UUID) -> Void
    let step: @MainActor (Int) -> Void
    let lineActions: CueStageView.LineActions

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            CueStageView(
                cue: cue, rows: rows, layers: layers, findings: findings, track: $track, focus: focus, step: step,
                lineActions: lineActions
            )
            .gridProbe("stt-stage", area: "page")
            Filmstrip(rows: rows, selected: cue.uid, select: select)
                .gridProbe("stt-filmstrip", area: "page")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A picture of every line. Only the pictures in sight are loaded, and the loader keeps a limited number.
private struct Filmstrip: View {
    let rows: [SubtitleCue]
    let selected: UUID
    let select: @MainActor (UUID) -> Void
    @State private var clicked: UUID?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Space.sm) {
                    ForEach(rows, id: \.uid) { cue in
                        FilmstripPicture(cue: cue, isSelected: cue.uid == selected) {
                            clicked = cue.uid
                            select(cue.uid)
                        }
                        .id(cue.uid)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.automatic)
            .fixedSize(horizontal: false, vertical: true)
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
                .frame(width: LayoutMetric.filmstripPicture.width, height: LayoutMetric.filmstripPicture.height)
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
                }
                .font(.caption2.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Palette.accentText : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Line \(cue.index)\(cue.isTaggedSign ? ", sign" : ""): \(cue.editedText)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(cue.editedText.isEmpty ? "Show line \(cue.index)" : cue.editedText)
    }
}

// MARK: - 18b Full frame

/// The sheet behind a row's thumbnail: the full frame, its line to edit, and the lines before and after it.
struct CueFrameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let index: CueReviewIndex
    let hygiene: CueHygieneIndex
    let layers: STTLayerVisibility
    /// The window behind the sheet, which stays visible around it.
    let window: CGSize
    @Binding var track: HonorificTrack
    @FocusState private var focus: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Text("Frame & Subtitle")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
                    .help("Close the full frame (Esc)")
            }
            .gridProbe("frame-header", area: "frame-sheet")
            if let cue = index.selected(model.selectedCueUID) {
                CueStageView(
                    cue: cue, rows: index.visible, layers: layers, findings: hygiene.findings(for: cue), track: $track,
                    focus: $focus, step: step
                )
                .gridProbe("frame-stage", area: "frame-sheet")
            } else {
                ContentUnavailableView("No Line", systemImage: "photo", description: Text("Every line was removed."))
            }
        }
        .padding(Space.xl)
        .frame(width: Self.fitting(window).width, height: Self.fitting(window).height)
        .gridArea("frame-sheet")
        .noInitialFocus()
        .background { ReviewKeyMonitor(tab: .sttCompare, handle: handle) }
        .onChange(of: focus) { if focus == nil { model.flushPendingCueEdits() } }
    }

    /// As large as the window allows with some of it left to see.
    static func fitting(_ window: CGSize) -> CGSize {
        func side(_ length: CGFloat, _ range: ClosedRange<CGFloat>) -> CGFloat {
            (min(max(length - 2 * Space.section, range.lowerBound), range.upperBound) / 4).rounded(.down) * 4
        }
        return CGSize(width: side(window.width, 720...1280), height: side(window.height, 440...860))
    }

    private func step(_ delta: Int) {
        focus = nil
        model.goToCue(index.step(from: index.selected(model.selectedCueUID)?.uid, by: delta))
    }

    private func handle(_ key: ReviewKey) -> Bool {
        switch key {
        case .step(let delta), .side(let delta): step(delta)
        case .edit: focus = index.selected(model.selectedCueUID)?.uid
        default: return false
        }
        return true
    }
}

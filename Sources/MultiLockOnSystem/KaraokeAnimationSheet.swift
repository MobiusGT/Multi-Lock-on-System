import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-2 The sheet of Sub Review

/// Tries out animations on the video of a line. The lines change only with **Apply**, in one step.
struct KaraokeAnimationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var draftUndoManager
    @AppStorage(LineSubtitles.storageKey) private var showsSubtitleOnVideo = true
    let request: SubReviewTools.LinesRequest
    let undoManager: UndoManager?
    @State private var name = ""
    /// 19d-3b: a template is for a whole song, and the sheet is often opened for the line in view.
    @State private var takesWholeSong = true
    /// 19i: the lines around the one on the stage. Reading them takes a moment, and a slider moves many times.
    @State private var neighbors: [KaraokeNeighbor] = []

    var body: some View {
        let template = model.subReviewTools.animations.draft?.template
        let cues = cues, editable = cues.filter { !$0.cueLocks.isTextLocked }
        let shown = editable.first { $0.uid == model.selectedCueUID } ?? editable.first ?? cues.first
        let locked = cues.count - editable.count
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Text("Karaoke Animation")
                    .font(.headline)
                Text(cues.count == 1 ? "1 line" : "\(cues.count) lines")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if locked > 0 {
                    Label(CueToolResult(skippedLocked: locked).message("", nothing: ""), systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                        .help("Lines with locked text stay as they are")
                }
            }
            HStack(alignment: .top, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.md) {
                    if let shown {
                        stage(of: shown)
                        notes(of: shown)
                    }
                    ScrollView {
                        Group {
                            if let template { options(of: template) } else if let shown {
                                KaraokeThemeColors(
                                    choice: choice, base: colors(of: shown), video: video(of: shown), settle: settle
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .disabled(editable.isEmpty)
                }
                .frame(width: Self.videoSize.width)
                KaraokeAnimationLibraryView(
                    choice: choice, name: $name, template: Binding(get: { template?.preset }, set: use), settle: settle
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .disabled(editable.isEmpty)
            }
            .frame(height: Self.contentHeight)
            HStack(spacing: Space.sm) {
                if template == nil { KaraokeAnimationNameRow(choice: choice.wrappedValue, name: $name) }
                Spacer(minLength: Space.md)
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without a change (Esc)")
                if let template {
                    Button("Make Song Block") {
                        let lines = songLines
                        close()
                        model.makeKaraokeSong(from: lines, with: template, undoManager: undoManager)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(editable.isEmpty || model.subReviewTools.songs.working != nil)
                    .help("Make a song of these lines with this template. The lines stay in Sub Review (undo with ⌘Z)")
                } else {
                    Button("Apply") {
                        let picked = choice.wrappedValue
                        close()
                        model.setKaraokeAnimation(picked.animation, fill: picked.fill, palette: picked.palette, look: picked.look, of: request.lines, undoManager: undoManager)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(editable.isEmpty)
                    .help("Use it for these lines, and for the next ones that are timed (undo with ⌘Z)")
                }
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetSeries)
        .gridArea("animation-sheet")
        .noInitialFocus()
        .modifier(LineVideoOwner(cue: shown, isAnimationSheet: true))
        // 19k: the stage follows the sound as soon as it was read.
        .task(id: model.subReviewTools.animations.draft?.choice.animation.needsSound == true) {
            if model.subReviewTools.animations.draft?.choice.animation.needsSound == true { await model.readKaraokeSound(for: request.lines) }
        }
        .task(id: shown?.uid) { neighbors = shown.map(model.karaokeNeighbors) ?? [] }
    }

    /// The smallest window has room for the sheet.
    private static let videoSize = LayoutMetric.karaokeStage
    private static let contentHeight: CGFloat = 400

    private var cues: [SubtitleCue] {
        request.lines.compactMap { model.fetchCue(uid: $0) }.sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
    }

    private var choice: Binding<KaraokeAnimationChoice> {
        let shelf = model.subReviewTools.animations
        return Binding(get: { shelf.draft?.choice ?? KaraokeAnimationChoice() }, set: { shelf.draft?.choice = $0 })
    }

    /// The video redraws with the choice and never starts by itself.
    private func settle(_ before: KaraokeAnimationChoice) {
        let shelf = model.subReviewTools.animations
        guard var previous = shelf.draft else { return }
        previous.choice = before
        shelf.draft?.template = nil
        record(previous)
    }

    private func record(_ previous: KaraokeAnimationShelf.Draft) {
        let shelf = model.subReviewTools.animations, id = request.id
        guard let draft = shelf.draft else { return }
        shelf.recordDraftChange(from: previous, to: draft, undoManager: draftUndoManager) { shelf, value in
            guard shelf.editing?.id == id else { return }
            shelf.draft = value
        }
    }

    // MARK: 19g The stage

    /// The one place where the line moves with everything that was chosen: on its video, or on a dark backdrop without one.
    @ViewBuilder
    private func stage(of cue: SubtitleCue) -> some View {
        if model.galleryVideo?.state == .missing, let usual = model.lineSubtitleOptions(of: cue.jobUID) {
            let line = model.lineSubtitleCue(of: cue), options = options(usual, for: line)
            KaraokeBackdropStage(
                scene: .line(LineSubtitle(
                    cue: line, options: options, times: cue.startMs...max(cue.startMs, cue.endMs), template: model.subReviewTools.animations.draft?.template,
                    video: KaraokeVideoShape(width: options.videoWidth, height: options.videoHeight)
                )), size: Self.videoSize
            )
        } else {
            LineVideoView(cue: cue, size: Self.videoSize, probe: "animation-picture", area: "animation-sheet")
        }
    }

    private func options(_ usual: SubtitleExportOptions, for line: ExportableSubtitleCue) -> SubtitleExportOptions {
        guard line.karaoke?.animation.choreography != nil else { return usual }
        var options = usual
        options.karaokeContext = model.karaokeContext(neighbors)
        return options
    }

    private func colors(of cue: SubtitleCue) -> KaraokeColorPalette {
        let animation = choice.wrappedValue.animation
        return KaraokeColorPalette(of: cue.karaoke?.style ?? model.subReviewTools.style, particles: animation.particles, backdrop: animation.backdrop)
    }

    private func video(of cue: SubtitleCue) -> KaraokeThemeColors.Video? {
        guard model.galleryVideo?.state != .missing, case .file(let url)? = model.theaterQCMediaSource(for: .job(cue.jobUID)) else { return nil }
        return .init(title: "Line \(cue.index)", url: url, ms: cue.startMs)
    }

    // MARK: 19d-3b Templates

    private func use(_ preset: KaraokeTemplatePreset?) {
        let tools = model.subReviewTools
        guard let previous = tools.animations.draft else { return }
        if let preset { tools.songs.template.preset = preset }
        tools.animations.draft?.template = preset == nil ? nil : tools.songs.template
        record(previous)
    }

    /// All lines of the song when the sheet was opened for one of them.
    private var songLines: Set<UUID> {
        guard request.lines.count == 1, takesWholeSong, let line = request.lines.first else { return request.lines }
        return model.sungLines(around: line)
    }

    private func options(of template: KaraokeTemplateChoice) -> some View {
        let tools = model.subReviewTools, all = request.lines.count == 1 ? request.lines.first.map { model.sungLines(around: $0).count } ?? 1 : 1
        return VStack(alignment: .leading, spacing: Space.sm) {
            Text(template.preset.title)
                .font(.callout.weight(.semibold))
            Text(template.preset.help + ".")
                .foregroundStyle(.secondary)
            HStack(spacing: Space.lg) {
                KaraokeTemplateColors(choice: Binding(get: { template }, set: {
                    // The video follows each shade.
                    tools.songs.template = $0
                    tools.animations.draft?.template = $0
                }))
            }
            if all > 1 {
                Toggle("Whole song (\(all) lines)", isOn: $takesWholeSong)
                    .toggleStyle(.checkbox)
                    .help("Off makes a block of the chosen line only")
            }
            KaraokeSongNote("Make Song Block draws the effect as fx rows, as Aegisub does. The video and every .ass export show them in place of the lines, which stay in Sub Review. Change lyrics and colors later under Song Blocks on the Karaoke page.")
        }
    }

    /// The sheet takes a moment to slide away, and its video must not be heard while it does.
    private func close() {
        model.galleryPlayer.pause()
        dismiss()
    }

    /// Why the video does not show what **Apply** does.
    @ViewBuilder
    private func notes(of cue: SubtitleCue) -> some View {
        if !showsSubtitleOnVideo, model.galleryVideo?.state != .missing {
            HStack(spacing: Space.sm) {
                Label("Subtitle on Video is off.", systemImage: "captions.bubble")
                Button("Turn On") { showsSubtitleOnVideo = true }
                    .buttonStyle(.link)
                    .help("Show the line on its video, here and in Sub Review")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if !(cue.karaoke?.fits(cue.editedText) ?? false) {
            Label("No syllable times yet, so the video shows even ones.", systemImage: "metronome")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Close the sheet and use Auto-Time Syllables or Space Syllables Evenly. Apply keeps the effects for the next timed line")
        }
    }
}

/// Opens the sheet over Sub Review, or over **Frame & Subtitle** while that one is open.
struct KaraokeAnimationSheetHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    var isActive = true

    func body(content: Content) -> some View {
        let shelf = model.subReviewTools.animations
        // The step belongs to the page, so ⌘Z works after the sheet is closed.
        content.sheet(item: Binding(get: { isActive ? shelf.editing : nil }, set: { if isActive { shelf.editing = $0 } })) {
            KaraokeAnimationSheet(request: $0, undoManager: undoManager).sheetCanvas()
        }
    }
}

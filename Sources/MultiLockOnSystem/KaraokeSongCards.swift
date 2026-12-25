import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-3b The songs of the Karaoke page

/// The songs of the episode that have an effect of their own. Each one is closed until someone opens it, and its thousands of rows are
/// only counted.
struct KaraokeSongsCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    private struct Request: Equatable {
        let episode: UUID
        let revision: Int
    }

    var body: some View {
        @Bindable var shelf = model.subReviewTools.songs
        let episode = model.karaokeSongEpisode, songs = model.karaokeSongs(of: episode), others = ImportedKaraokeBlockEngine.otherSizes(songs)
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                WrappingRow(spacing: Space.sm) {
                    Label("Song Blocks", systemImage: "music.quarternote.3")
                        .font(.headline)
                    InfoPopoverButton(
                        title: "Song Blocks",
                        message: "A song block is one opening, ending or insert song with its lyrics, its template and the fx rows that the template made. Import one from an .ass file, or make one with Make Song Block in Karaoke Animation.\n\nEdit the lyrics or colors, then click Re-Apply Template. Only the fx rows of that song are made again. Templates run in a sandbox on this Mac and can't open files or the network. Every .ass export of the episode has its songs."
                    )
                    Button("Import Karaoke .ass…", systemImage: "square.and.arrow.down") { model.pickKaraokeScript(undoManager: undoManager) }
                        .controlSize(.small)
                        .help("Take the songs with their templates and fx rows out of an .ass file (undo with ⌘Z)")
                        .rowTrailing()
                }
                if let message = shelf.message {
                    InlineBanner(
                        symbol: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", title: message.text, detail: nil,
                        tone: message.isError ? .error : .ready, actionTitle: "Dismiss", actionHelp: "Hide this message"
                    ) { shelf.message = nil }
                }
                if let first = songs.first, !others.isEmpty {
                    KaraokeSongNote(
                        "\(first.name) is made for \(first.playResX) × \(first.playResY), but \(others.map(\.name).formatted(.list(type: .and))) for another size. An export has the size of the first song, so the others can be at the wrong place.",
                        isWarning: true
                    )
                }
                if songs.isEmpty {
                    Text("No songs with an effect yet. Import an .ass file with Aegisub karaoke, or make a block of timed lines with Karaoke Animation in Sub Review.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if episode == KaraokeSongShelf.looseEpisode {
                    KaraokeSongNote("This video is not in the Queue, so its songs are gone when the app quits.", isWarning: true)
                }
                ForEach(songs) { song in
                    if song.id != songs.first?.id { Divider() }
                    KaraokeSongRow(song: song, episode: episode)
                }
            }
        }
        .gridProbe("karaoke-songs", area: "page")
        .task(id: Request(episode: episode, revision: shelf.revision)) {
            await model.loadKaraokeSongs(of: episode)
            await model.readKaraokeSongs(of: episode)
        }
        // The step belongs to the page, so ⌘Z works after the sheet is closed.
        .sheet(item: $shelf.carrying) { KaraokeSongCarrySheet(request: $0, undoManager: undoManager).sheetCanvas() }
        // 19j
        .sheet(item: $shelf.dressing) { KaraokeVocalistEffectsSheet(request: $0, undoManager: undoManager).sheetCanvas() }
        .sheet(item: $shelf.kanji) { KaraokeKanjiTimerSheet(request: $0, undoManager: undoManager).sheetCanvas() }
        .sheet(item: $shelf.resyncing) { request in
            let song = model.karaokeSong(request.song, of: request.episode)
            KaraokeResyncSheet(what: song?.name ?? "Song", firstMs: song?.lines.map(\.startMs).min() ?? song?.startMs ?? 0, lastMs: song?.endMs ?? 0) {
                model.resyncKaraokeSong(request.song, of: request.episode, by: $0, undoManager: undoManager)
            }
            .sheetCanvas()
        }
    }
}

/// One song: its name and what it consists of, then everything that can be done with it.
private struct KaraokeSongRow: View {
    @Environment(AppModel.self) private var model
    let song: ImportedKaraokeBlock
    let episode: UUID

    var body: some View {
        let shelf = model.subReviewTools.songs, summary = shelf.summaries[song.id]
        let title = "\(song.name) · \(summary?.label ?? "Counting…")"
        FullRowDisclosure(
            title, help: "Show the lyrics, colors and layers of \(song.name)",
            isExpanded: Binding(get: { shelf.open.contains(song.id) }, set: { if $0 { shelf.open.insert(song.id) } else { shelf.open.remove(song.id) } })
        ) {
            KaraokeSongDetails(song: song, episode: episode, summary: summary)
        }
        let needsReapply = song.needsReapply && song.canReapply
        if !shelf.open.contains(song.id), needsReapply || summary?.missingFonts.isEmpty == false {
            HStack(spacing: Space.sm) {
                if needsReapply { KaraokeSongBadge.reapply }
                if summary?.missingFonts.isEmpty == false { StatusBadge(title: "Missing Fonts", symbol: "textformat", tone: .warning) }
            }
            .padding(.leading, Space.xl)
        }
    }
}

private enum KaraokeSongBadge {
    static var reapply: some View {
        StatusBadge(title: "Re-Apply Needed", symbol: "arrow.triangle.2.circlepath", tone: .warning)
            .help("The lyrics or colors changed since the fx rows were made")
    }
}

struct KaraokeSongNote: View {
    let text: String
    let isWarning: Bool

    init(_ text: String, isWarning: Bool = false) { (self.text, self.isWarning) = (text, isWarning) }

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(isWarning ? Surface.warning : Surface.quietText)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private struct KaraokeSongDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: ImportedKaraokeBlock
    let episode: UUID
    let summary: ImportedKaraokeSummary?
    @State private var showsLyrics = true
    @State private var showsLayers = false
    @State private var showsTemplates = false
    @State private var shiftMs = 0

    var body: some View {
        let shelf = model.subReviewTools.songs, isWorking = shelf.working == song.id
        VStack(alignment: .leading, spacing: Space.md) {
            WrappingRow(spacing: Space.sm) {
                // 19j
                if song.hasVocalists {
                    StatusBadge(title: "Vocalists", symbol: "music.mic", tone: .info)
                        .help("The app draws each line in the look of the vocalist who sings it")
                } else if song.choreography != nil {
                    StatusBadge(title: "Choreography", symbol: "arrow.left.and.right.text.vertical", tone: .info)
                        .help("The app draws the lines of this song, and they come in and go out as a whole")
                } else if song.canReapply {
                    StatusBadge(title: "Template", symbol: "curlybraces", tone: .info)
                        .help("The effect can be made again from the lyrics")
                } else {
                    StatusBadge(title: song.lines.isEmpty ? "fx Rows Only" : "No Template", symbol: "lock.doc", tone: .neutral)
                        .help("The script has the finished rows of the effect, but not the template that made them")
                }
                if song.needsReapply, song.canReapply { KaraokeSongBadge.reapply }
                Text(verbatim: "\(ClassicTimeField.text(song.startMs)) → \(ClassicTimeField.text(song.endMs))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let fonts = summary?.missingFonts, !fonts.isEmpty {
                InlineBanner(
                    symbol: "textformat", title: fonts.count == 1 ? "A font of this song is missing" : "\(fonts.count) fonts of this song are missing",
                    detail: "\(fonts.joined(separator: ", ")). Letters are measured and drawn with another font, so shapes can be at the wrong place. Install \(fonts.count == 1 ? "it" : "them"), or put the files in a fonts folder beside the video.",
                    tone: .warning, actionTitle: "Check Again", actionHelp: "Look for the fonts again"
                ) { Task { await model.readKaraokeSongs(of: episode) } }
            }
            ForEach(shelf.notes[song.id] ?? [], id: \.self) { KaraokeSongNote($0) }
            if !song.lines.isEmpty, song.templates.isEmpty, song.choreography == nil, !song.hasVocalists {
                KaraokeSongNote("The fx rows don't follow the lyrics, because this song has no template. Choose one of the built-in templates to make new rows.")
            }
            actions(isWorking: isWorking)
            Group {
                lyrics
                if let summary {
                    // 19i: the colors of a template do nothing while the app draws the song.
                    if song.canReapply, song.choreography == nil, !song.templates.isEmpty, !summary.swatches.isEmpty { colors(summary.swatches) }
                    layers(summary.layers)
                }
                if !song.lines.isEmpty {
                    KaraokeSongVocalists(song: song, episode: episode)
                    KaraokeSongStaging(song: song, episode: episode)
                    KaraokeSongPlace(song: song, episode: episode)
                    templates(isWorking: isWorking)
                }
            }
            .disabled(isWorking)
        }
        .padding(.leading, Space.xl)
    }

    // MARK: Actions

    private func actions(isWorking: Bool) -> some View {
        let shelf = model.subReviewTools.songs
        // 19j: a song of vocalists has lines that the app draws, also when others have a template.
        let isDrawn = song.choreography != nil || song.hasVocalists
        return WrappingRow(spacing: Space.sm) {
            if isWorking {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Working on \(song.name)")
                Button("Stop", systemImage: "stop.fill") { shelf.stop() }
                    .help("Stop now. The song keeps the rows that it has")
            } else if song.canReapply {
                Button(isDrawn ? "Draw Again" : "Re-Apply Template", systemImage: "arrow.triangle.2.circlepath") {
                    model.reapplyKaraokeSong(song.id, of: episode, undoManager: undoManager)
                }
                .disabled(shelf.working != nil)
                .help("Make the fx rows of \(song.name) again from its lyrics and \(song.hasVocalists ? "vocalists" : isDrawn ? "choreography" : "template"). Nothing else changes (undo with ⌘Z)")
            } else if song.lines.isEmpty {
                Button("Reconstruct Editable Lyrics", systemImage: "text.magnifyingglass") {
                    model.reconstructSongLyrics(song.id, of: episode, undoManager: undoManager)
                }
                .disabled(shelf.working != nil)
                .help("Read the lyrics and syllable times back from the fx rows. The rows stay as they are (undo with ⌘Z)")
            }
            HStack(spacing: Space.xs) {
                TextField("Shift in milliseconds", value: $shiftMs, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(width: LayoutMetric.classicTimeFieldWidth)
                    .onSubmit(shift)
                    .help("How far to move the song. A negative number is earlier")
                Text("ms")
                    .foregroundStyle(.secondary)
                Button("Shift Song", action: shift)
                    .disabled(shiftMs == 0 || isWorking)
                    .help("Move the lyrics and all fx rows of \(song.name) together (undo with ⌘Z)")
            }
            if song.lines.contains(where: \.isTimed) {
                Button("Add Lead-Ins", systemImage: "arrow.left.to.line") { model.addSongLeadIns(song.id, of: episode, undoManager: undoManager) }
                    .disabled(isWorking)
                    .help("Start each line up to \(KaraokeLeadInNormalizer.usualLeadMs) ms earlier where there is room, so its entrance is over before the first syllable (undo with ⌘Z)")
            }
            Button("Convert Frame Rate…", systemImage: "speedometer") { shelf.resyncing = .init(song: song.id, episode: episode) }
                .disabled(isWorking)
                .help("Stretch the lyrics, syllables and fx rows to a release with another speed, such as 25 and 23.976 fps")
            Button("Carry to Other Episodes…", systemImage: "square.on.square") { shelf.carrying = .init(song: song.id, episode: episode) }
                .disabled(isWorking || episode == KaraokeSongShelf.looseEpisode)
                .help("Put a copy of this song into other episodes of the season")
            Button("Remove", systemImage: "trash", role: .destructive) { model.removeKaraokeSong(song.id, of: episode, undoManager: undoManager) }
                .disabled(isWorking)
                .help("Take \(song.name) out of the episode. Lines in Sub Review stay (undo with ⌘Z)")
        }
        .controlSize(.small)
    }

    private func shift() {
        // The field takes its number before this runs.
        guard shiftMs != 0 else { return }
        model.shiftKaraokeSong(song.id, of: episode, byMs: shiftMs, undoManager: undoManager)
        shiftMs = 0
    }

    // MARK: Lyrics

    @ViewBuilder
    private var lyrics: some View {
        if song.lines.isEmpty {
            KaraokeSongNote("Only the finished fx rows are in this script. Shift the song, mute or delete its layers, or read its lyrics back to edit them here.")
        } else {
            let groups = song.pairedLines, hasStyles = Set(song.lines.map(\.event.style)).count > 1
            FullRowDisclosure("Lyrics (\(groups.count))", help: "Edit the words and syllables of the song", isExpanded: $showsLyrics) {
                LazyVStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(groups, id: \.first?.id) { group in
                        KaraokeSongLyrics(song: song.id, episode: episode, lines: group, showsStyle: hasStyles)
                    }
                }
            }
        }
    }

    // MARK: Colors

    private func colors(_ swatches: [ImportedKaraokeSwatch]) -> some View {
        WrappingRow(spacing: Space.sm) {
            Text("Colors")
                .font(.callout.weight(.medium))
            // By their place, because a color is another one after a change.
            ForEach(Array(swatches.enumerated()), id: \.offset) { _, swatch in
                KaraokeSongSwatch(swatch: swatch) {
                    model.replaceSongColors([swatch.hex: $0], in: song.id, of: episode, undoManager: undoManager)
                }
            }
        }
    }

    // MARK: Layers

    private func layers(_ layers: [ImportedKaraokeLayerSummary]) -> some View {
        let muted = layers.count(where: \.isMuted)
        return FullRowDisclosure(
            "Layers (\(layers.count))" + (muted > 0 ? " · \(muted) muted" : ""), help: "Mute or delete a part of the effect", isExpanded: $showsLayers
        ) {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(layers) { layer in
                    let title = "Layer \(layer.layer.number) · \(layer.layer.isDrawing ? "Shapes" : "Text")"
                    HStack(spacing: Space.sm) {
                        Toggle(title, isOn: Binding(
                            get: { !layer.isMuted }, set: { model.setSongLayer(layer.layer, isMuted: !$0, in: song.id, of: episode, undoManager: undoManager) }
                        ))
                        .toggleStyle(.checkbox)
                        .help("Off mutes the layer: it stays in the song, but not on the video or in an export")
                        Text("\(layer.rowCount.formatted()) \(layer.rowCount == 1 ? "row" : "rows")")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer(minLength: Space.sm)
                        Button("Delete \(title)", systemImage: "trash", role: .destructive) {
                            model.deleteSongLayer(layer.layer, in: song.id, of: episode, undoManager: undoManager)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help(song.canReapply
                            ? "Delete these rows. Re-Apply Template makes them again, so mute the layer to keep them away (undo with ⌘Z)"
                            : "Delete these rows (undo with ⌘Z)")
                    }
                }
            }
        }
    }

    // MARK: Templates

    private func templates(isWorking: Bool) -> some View {
        @Bindable var shelf = model.subReviewTools.songs
        return FullRowDisclosure("Built-In Templates", help: "Give this song one of the effects of the app", isExpanded: $showsTemplates) {
            VStack(alignment: .leading, spacing: Space.sm) {
                KaraokeTemplatePresets(preset: Binding(get: { shelf.template.preset }, set: { if let preset = $0 { shelf.template.preset = preset } }))
                WrappingRow(spacing: Space.md) {
                    KaraokeTemplateColors(choice: $shelf.template)
                    Button("Use \(shelf.template.preset.title)") { model.useTemplate(shelf.template, for: song.id, of: episode, undoManager: undoManager) }
                        .disabled(shelf.working != nil)
                        .help("Replace the template and the fx rows of \(song.name). Its lyrics stay (undo with ⌘Z)")
                }
                .controlSize(.small)
            }
        }
    }
}

// MARK: - Lyrics

/// The lines that are sung at the same time, such as the romaji and its translation.
private struct KaraokeSongLyrics: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: UUID
    let episode: UUID
    let lines: [ImportedKaraokeLine]
    let showsStyle: Bool

    var body: some View {
        let shelf = model.subReviewTools.songs, start = lines.first?.startMs ?? 0
        let shown = lines.first { shelf.selected == .init(song: song, line: $0.id) }
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Button { play() } label: {
                    Text(ClassicTimeField.text(start))
                        .font(.caption.monospacedDigit())
                }
                .buttonStyle(.link)
                .frame(width: LayoutMetric.classicTimeWidth, alignment: .leading)
                .help("Play this line in the preview with 1.5 s before it")
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(lines) { line in row(line, isShown: line.id == shown?.id) }
                }
            }
            if let shown {
                strip(shown)
                KaraokeSyllableSingers(song: song, episode: episode, line: shown)
            }
        }
    }

    private func row(_ line: ImportedKaraokeLine, isShown: Bool) -> some View {
        let shelf = model.subReviewTools.songs, locks = shelf.locks[line.id] ?? []
        return HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            KaraokeDraftField(
                title: "Lyric", text: line.text, isLocked: locks.isTextLocked,
                help: locks.isTextLocked ? "The text of this line is locked in Sub Review" : "Other words get the time of the old ones. Then draw the song again (undo with ⌘Z)"
            ) { model.setSongLyric($0, line: line.id, in: song, of: episode, undoManager: undoManager) }
            if !locks.isEmpty {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Locked in Sub Review")
                    .accessibilityLabel("Locked in Sub Review")
            }
            if showsStyle {
                Text(line.event.style)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: LayoutMetric.glossaryCategoryWidth, alignment: .leading)
                    .help(line.event.style)
            }
            KaraokeSingerMenu(song: song, episode: episode, line: line, isLocked: locks.isTextLocked)
            KaraokeChorusToggle(song: song, episode: episode, line: line, isLocked: locks.isTextLocked)
            KaraokeKanjiButton(song: song, episode: episode, line: line, lines: lines)
            Toggle("Syllables", systemImage: "waveform", isOn: Binding(
                get: { isShown }, set: { shelf.selected = $0 ? .init(song: song, line: line.id) : nil }
            ))
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .help("Show the sound of this line with its syllables to drag, play, split and merge")
        }
    }

    private func strip(_ line: ImportedKaraokeLine) -> some View {
        let locks = model.subReviewTools.songs.locks[line.id] ?? []
        return KaraokeLineStrip(
            track: SyllableTrack(line: line.id, karaoke: line.karaoke, startMs: line.startMs, endMs: line.endMs, isLocked: locks.isTimingLocked)
        ) { new, old, name in
            // The line can have changed since the strip was drawn.
            guard model.karaokeSong(song, of: episode)?.lines.first(where: { $0.id == line.id })?.karaoke == old else { return }
            model.setSongSyllables(new, line: line.id, in: song, of: episode, name: name, undoManager: undoManager)
        } setTimes: { start, end in
            model.setSongLineTimes(startMs: start, endMs: end, line: line.id, in: song, of: episode, undoManager: undoManager)
        }
    }

    private func play() {
        guard let start = lines.map(\.startMs).min(), let end = lines.map(\.endMs).max(), end > start else { return }
        model.ensureKaraokeVideoLoaded()
        model.karaokePreviewPlayer.playRange(startMs: start, endMs: end, preRollMs: 1_500)
    }
}

/// Takes its text with Return, or when the field is left. That is one undo step.
struct KaraokeDraftField: View {
    let title: String
    let text: String
    var isLocked = false
    let help: String
    let commit: @MainActor (String) -> Void
    @State private var draft: String?
    @FocusState private var isEditing: Bool

    var body: some View {
        // A text box also reports the text that it was given.
        TextField(title, text: Binding { draft ?? text } set: { if $0 != draft ?? text { draft = $0 } })
            .textFieldStyle(.roundedBorder)
            .focused($isEditing)
            .disabled(isLocked)
            .help(help)
            .onSubmit(take)
            .onChange(of: isEditing) { if !isEditing { take() } }
            .onDisappear(perform: take)
            .onChange(of: text) { draft = nil }
    }

    private func take() {
        guard let draft else { return }
        self.draft = nil
        commit(draft)
    }
}

/// A color of the effect. The panel for colors reports every shade on the way, so one that stays for a moment is one undo step.
private struct KaraokeSongSwatch: View {
    let swatch: ImportedKaraokeSwatch
    let replace: @MainActor (String) -> Void
    @State private var draft: String?

    var body: some View {
        let hex = draft ?? swatch.hex
        ColorPicker("Color \(swatch.hex)", selection: Binding(
            get: { (CharacterDialogueStyleOverride.parseColor(hex) ?? .init(red: 255, green: 255, blue: 255)).cgColor },
            set: { draft = CharacterDialogueStyleOverride.hexString(from: ASSColor(cgColor: $0)) }
        ), supportsOpacity: false)
        .labelsHidden()
        .fixedSize()
        .help("\(swatch.hex) · used \(swatch.count) \(swatch.count == 1 ? "time" : "times") in the template. Choose another color, then click Re-Apply Template")
        .accessibilityValue(swatch.hex)
        .task(id: draft) {
            guard let draft, draft != swatch.hex else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { replace(draft) }
        }
        .onChange(of: swatch.hex) { draft = nil }
    }
}

// MARK: - The sound of a line

/// A line of the Karaoke page on its waveform, with its syllables to drag and play.
struct KaraokeLineStrip: View {
    @Environment(AppModel.self) private var model
    let track: SyllableTrack
    let commit: @MainActor (_ new: CueKaraoke, _ old: CueKaraoke, _ name: String) -> Void
    let setTimes: @MainActor (Int, Int) -> Void
    @State private var window: AudioWaveformWindow?
    @State private var failure: String?
    @State private var drag = SyllableDrag()
    @State private var cache = AudioWaveformWindowCache(capacity: 4)

    private struct Request: Equatable {
        let startMs: Int
        let endMs: Int
        let video: URL?
        let revision: Int
        let isDry: Bool
    }

    private static let height: CGFloat = 80

    var body: some View {
        let actions = SyllableActions(play: play, commit: commit)
        AudioWaveformStripView(
            window: window, activeStartMs: track.startMs, activeEndMs: track.endMs, playheadMs: -1, sceneCutMs: model.karaokeSceneCutMs, neighborSpans: [],
            isLoading: window == nil && failure == nil, errorMessage: failure,
            onSeek: { ms in
                model.ensureKaraokeVideoLoaded()
                model.karaokePreviewPlayer.seek(toMs: ms)
            },
            onCommitTiming: { if !track.isLocked { setTimes($0, $1) } },
            playbackController: model.karaokePreviewPlayer, stripHeight: Self.height
        )
        .overlay(alignment: .top) {
            if let window {
                SyllableOverlay(
                    track: track, viewport: WaveformViewport(startMs: window.windowStartMs, spanMs: window.durationMs), drag: drag, actions: actions,
                    keepsLineHandles: true
                )
                .frame(height: Self.height)
            }
        }
        .task(id: Request(
            startMs: track.startMs, endMs: track.endMs, video: model.karaokeVideoURL, revision: model.cacheRevision, isDry: model.karaokePipeline.showsDryStem
        )) { await load() }
    }

    private func play(_ span: ClosedRange<Int>) {
        model.ensureKaraokeVideoLoaded()
        model.karaokePreviewPlayer.playRange(startMs: span.lowerBound, endMs: span.upperBound, preRollMs: 0)
    }

    private func load() async {
        failure = nil
        let start = track.startMs, end = max(track.startMs + 1, track.endMs)
        guard !Store.isOverridden else {
            let range = AudioWaveformExtractor.computeWindowRange(cueStartMs: start, cueEndMs: end, mediaDurationMs: nil)
            window = AudioWaveformWindow.syntheticPreview(windowStartMs: range.startMs, windowEndMs: range.endMs)
            return
        }
        guard model.karaokeVideoURL != nil else {
            (window, failure) = (nil, "Attach a video to see the sound of this line")
            return
        }
        let sound = if let job = model.karaokeJobUID { await model.shownSound(of: job) } else { model.karaokePCMSource }
        do {
            let loaded = try await cache.loadWindow(
                cachedWavURL: sound.cachedWavURL, videoURL: sound.videoURL, audioTrackIndex: sound.audioTrackIndex, ffmpegPath: sound.ffmpegPath,
                cueStartMs: start, cueEndMs: end
            )
            if !Task.isCancelled { window = loaded }
        } catch {
            if !Task.isCancelled { (window, failure) = (nil, error.localizedDescription) }
        }
    }
}

// MARK: - The templates of the app

/// The four effects with shapes, one click each.
struct KaraokeTemplatePresets: View {
    /// Nil while the lines have a usual animation.
    @Binding var preset: KaraokeTemplatePreset?

    var body: some View {
        WrappingRow(spacing: Space.xs) {
            ForEach(KaraokeTemplatePreset.allCases) { choice in
                Toggle(choice.title, isOn: Binding(get: { preset == choice }, set: { _ in preset = choice }))
                    .toggleStyle(.button)
                    .help(choice.help)
            }
        }
        .controlSize(.small)
    }
}

/// The two colors of a template.
struct KaraokeTemplateColors: View {
    @Binding var choice: KaraokeTemplateChoice

    var body: some View {
        color("Text", $choice.primaryHex, help: "Fills each syllable while it is sung")
        color("Shapes", $choice.accentHex, help: "The color of the shapes")
    }

    private func color(_ title: String, _ hex: Binding<String>, help: String) -> some View {
        ColorPicker(title, selection: Binding(
            get: { (CharacterDialogueStyleOverride.parseColor(hex.wrappedValue) ?? .init(red: 255, green: 255, blue: 255)).cgColor },
            set: { hex.wrappedValue = CharacterDialogueStyleOverride.hexString(from: ASSColor(cgColor: $0)) }
        ), supportsOpacity: false)
        .fixedSize()
        .help(help)
    }
}

extension KaraokeTemplatePreset {
    var help: String {
        switch self {
        case .sparkleTrail: "Small stars fall off each syllable while it is sung"
        case .heartsAndPetals: "Hearts and petals float up from each syllable"
        case .starburstPop: "Each syllable jumps up, and stars burst out from behind it"
        case .characterSpinIn: "The letters spin into place one after another, each with a flash"
        }
    }
}

// MARK: - Sub Review

/// The songs of the episode in Sub Review. Their rows are never in the list; a click opens the song on the Karaoke page.
struct KaraokeSongBadges: View {
    @Environment(AppModel.self) private var model
    let episode: UUID

    var body: some View {
        let shelf = model.subReviewTools.songs, songs = model.karaokeSongs(of: episode)
        Group {
            if !songs.isEmpty {
                WrappingRow(spacing: Space.sm) {
                    ForEach(songs) { song in
                        let summary = shelf.summaries[song.id], needsReapply = song.needsReapply && song.canReapply
                        Button { model.openKaraokeSong(song.id, of: episode) } label: {
                            StatusBadge(
                                title: "\(song.name) · \(summary?.label ?? "Counting…")", symbol: needsReapply ? "arrow.triangle.2.circlepath" : "music.quarternote.3",
                                tone: needsReapply || summary?.missingFonts.isEmpty == false ? .warning : .karaoke
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Open \(song.name) on the Karaoke page" + (needsReapply ? ". Its lyrics or colors changed since the fx rows were made" : ""))
                    }
                }
                .gridProbe("song-badges", area: "page")
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.xs)
            }
        }
        .task(id: "\(episode) \(shelf.revision)") {
            await model.loadKaraokeSongs(of: episode)
            await model.readKaraokeSongs(of: episode)
        }
    }
}

extension AppModel {
    func openKaraokeSong(_ song: UUID, of episode: UUID) {
        guard flushPendingCueEdits() else { return }
        if karaokeJobUID != episode { selectKaraokeJob(episode) }
        subReviewTools.songs.open.insert(song)
        sidebar = .karaoke
    }
}

// MARK: - The rest of the season

/// Puts copies of a song into other episodes. Where the lyrics were found there, the song starts with them.
private struct KaraokeSongCarrySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: KaraokeSongShelf.CarryRequest
    let undoManager: UndoManager?
    @State private var targets: [KaraokeSongTarget]?
    @State private var picked: Set<UUID> = []
    @State private var offsets: [UUID: Int] = [:]

    var body: some View {
        let song = model.karaokeSong(request.song, of: request.episode)
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Carry \(song?.name ?? "Song") to Other Episodes")
                    .font(.headline)
                Text("Each episode gets a copy with the lyrics, template, colors and fx rows. It starts where the same lyrics were found. Add an offset if you hear one.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let song {
                if let targets { list(targets, song) } else {
                    HStack(spacing: Space.sm) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Looking for the song in the other episodes…")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without a change (Esc)")
                Button(picked.count == 1 ? "Carry to 1 Episode" : "Carry to \(picked.count) Episodes") {
                    if let song { carry(song) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(picked.isEmpty)
                .help("Add the copies in one step (undo with ⌘Z)")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("carry-sheet")
        .noInitialFocus()
        .task {
            guard let song else { return }
            let found = await model.karaokeSongTargets(for: song, from: request.episode)
            guard !Task.isCancelled else { return }
            targets = found
            picked = Set(found.filter { $0.anchor?.isCertain == true && !$0.replaces }.map(\.id))
        }
    }

    @ViewBuilder
    private func list(_ targets: [KaraokeSongTarget], _ song: ImportedKaraokeBlock) -> some View {
        if targets.isEmpty {
            KaraokeSongNote("No other episode of this Show Preset is in the Queue.")
        } else {
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                    ForEach(targets) { target in
                        GridRow {
                            Toggle(target.title, isOn: Binding(
                                get: { picked.contains(target.id) }, set: { if $0 { picked.insert(target.id) } else { picked.remove(target.id) } }
                            ))
                            .toggleStyle(.checkbox)
                            .lineLimit(1)
                            .help(target.replaces ? "\(target.title) has a song named \(song.name). The copy replaces it" : target.title)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(verbatim: ClassicTimeField.text(start(of: target, song) + (offsets[target.id] ?? 0)))
                                    .monospacedDigit()
                                Text(note(target))
                                    .foregroundStyle(target.replaces || target.anchor == nil ? Surface.warning : Surface.quietText)
                            }
                            .font(.caption)
                            HStack(spacing: Space.xs) {
                                let offset = Binding(get: { offsets[target.id] ?? 0 }, set: { offsets[target.id] = $0 })
                                TextField("Offset of \(target.title) in milliseconds", value: offset, format: .number.grouping(.never))
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .monospacedDigit()
                                    .labelsHidden()
                                    .frame(width: LayoutMetric.classicTimeFieldWidth)
                                Text("ms")
                                    .foregroundStyle(.secondary)
                                Stepper("Offset of \(target.title)", value: offset, step: 10)
                                    .labelsHidden()
                            }
                            .gridColumnAlignment(.trailing)
                            .help("Start the song later, or earlier with a negative number")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: LayoutMetric.sheetSeriesContentHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func start(of target: KaraokeSongTarget, _ song: ImportedKaraokeBlock) -> Int { target.anchor?.startMs ?? SeasonThemeTemplateEngine.start(of: song) }

    private func note(_ target: KaraokeSongTarget) -> String {
        let place = target.anchor.map { $0.isCertain ? "Lyrics found" : "Probably here, check it" } ?? "Lyrics not found, same time as here"
        return target.replaces ? "\(place) · replaces its song" : place
    }

    private func carry(_ song: ImportedKaraokeBlock) {
        var places: [UUID: (startMs: Int, offsetMs: Int)] = [:]
        for target in targets ?? [] where picked.contains(target.id) { places[target.id] = (start(of: target, song), offsets[target.id] ?? 0) }
        model.carryKaraokeSong(request.song, from: request.episode, to: places, undoManager: undoManager)
    }
}

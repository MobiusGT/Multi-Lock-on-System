import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

/// Text fields on the Karaoke page. Return commits the focused field; leaving a field commits it too.
private enum KaraokeField: Hashable {
    case songStart
    case songEnd
    case lineStart(Int)
    case lineEnd(Int)
    case translation(Int)
    case syllableRomaji(Int, Int)
    case syllableDuration(Int, Int)
}

enum KaraokeSection: String, CaseIterable {
    case lyrics = "Lyrics", style = "Style", lines = "Lines"
}

/// S-057 Dedicated `Karaoke` (`⌘9`) workspace: local lyric alignment, `\k` / `\kf` synthesis in
/// Classic Fansub or Vertical layouts, and live `PsychoFrame` preview of the standalone `.ass` script.
struct KaraokePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedField: KaraokeField?
    @State private var showRenderSettings = false
    @State private var showExcludedLines = false
    @State private var showThemeSignatures = false
    @SceneStorage("karaoke.section") private var savedSection = KaraokeSection.lyrics
    @State private var section = KaraokeSection.lyrics
    @State private var narrowToolbar = false
    @State private var signatureLabel = "OP1"
    @State private var showAnimations = true
    @State private var animationName = ""
    @State private var loop = KaraokeDesignLoop()
    @State private var destination: KaraokeSoundShelf.Jump?
    /// 20n-QA3: Classic-style aspect-coupled resize state (persisted in AppStorage, never Models.swift).
    @AppStorage(KaraokeStageSolver.videoHeightStorageKey) private var stageVideoHeight = Double(KaraokeStageSolver.defaultVideoHeight)
    @State private var stageDragStart: KaraokeStageSolver?
    @AppStorage(LineSubtitles.storageKey) private var showsSubtitleOnVideo = true

    private struct StageZoomResetKey: Hashable {
        let jobUID: UUID?
        let videoURL: URL?
        let lineIndex: Int?
        let songID: String?
    }

    private struct PreviewZoomResetKey: Hashable {
        let base: StageZoomResetKey
        let width: Int
        let height: Int
    }

    private struct KaraokeDryStemKey: Hashable {
        let jobUID: UUID?
        let revision: Int
    }

    private var stageZoomResetKey: StageZoomResetKey {
        StageZoomResetKey(
            jobUID: model.karaokeJobUID,
            videoURL: model.karaokeVideoURL,
            lineIndex: selectedLine?.index,
            songID: model.karaokeCues.trackList.selection.uuidString
        )
    }

    private func previewZoomResetKey(for size: CGSize) -> PreviewZoomResetKey {
        PreviewZoomResetKey(
            base: stageZoomResetKey,
            width: Int(size.width.rounded()),
            height: Int(size.height.rounded())
        )
    }

    private static let animationsID = "karaoke-animations-section"

    private var selectedLine: KaraokeLine? {
        model.karaokeLine(withIndex: model.karaokeSelectedLineIndex)
    }

    /// 19d-3b: with an effect of their own.
    private var hasSongs: Bool { !model.karaokeSongs(of: model.karaokeSongEpisode).isEmpty }

    private var hasPreviewVideo: Bool {
        model.karaokePreviewPlayer.loadedVideoURL != nil
    }

    private var subtitleText: String {
        guard let document = model.karaokeDocument else {
            return narrowToolbar ? "Bilingual karaoke" : "Bilingual \\k and \\kf karaoke"
        }
        if narrowToolbar { return document.lines.count == 1 ? "1 line" : "\(document.lines.count) lines" }
        let config = model.karaokeRenderConfig
        return "\(document.lines.count) karaoke lines • \(config.layout.title) • \(config.tagStyle.title)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            KaraokeControlsBar { focusedField = nil }
                .overlay(alignment: .bottom) { Divider() }

            if let error = model.karaokeErrorMessage {
                statusStrip(message: error, isError: true) { model.karaokeErrorMessage = nil }
                    .overlay(alignment: .bottom) { Divider() }
            } else if let status = model.karaokeStatusMessage {
                statusStrip(message: status, isError: false) { model.karaokeStatusMessage = nil }
                    .overlay(alignment: .bottom) { Divider() }
            }

            SubReviewToolBanner()

            GeometryReader { area in
                let available = area.size.height - LayoutMetric.karaokeStageReserve
                let compact = area.size.height < LayoutMetric.karaokeCompactStageHeight
                // Keep the full preview strip and first tile row above the window bar even with a wrapped toolbar.
                VStack(alignment: .leading, spacing: compact ? Space.xs : Space.sm) {
                    liveStage(compact: compact, limit: available, windowSize: area.size)
                        .padding(.horizontal, Space.margin)
                    sectionPicker
                        .padding(.horizontal, Space.margin)
                    sectionScroll(compact: compact)
                }
                .padding(.top, compact ? 0 : Space.sm)
            }
        }
        .onAppear {
            if destination == nil,
               model.karaokeSound.jump == nil,
               model.subReviewTools.animations.gallery.effects.jump == nil {
                section = savedSection
            }
        }
        .onChange(of: section) {
            savedSection = section
            if section != .style { model.subReviewTools.animations.gallery.isScrolling = false }
        }
        .modifier(KaraokeCueReader())
        .modifier(KaraokeSongReader())
        .onChange(of: model.karaokeSound.jump, initial: true) { _, jump in
            guard let jump else { return }
            model.karaokeSound.jump = nil
            go(to: jump)
        }
        .onChange(of: model.subReviewTools.animations.gallery.effects.jump, initial: true) { _, jump in
            guard jump != nil else { return }
            let gallery = model.subReviewTools.animations.gallery
            gallery.effects.jump = nil
            gallery.page = .customize
            go(to: .animations)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .gridArea("page")
        .noInitialFocus()
        .task { model.prepareKaraokeWorkspace() }
        .task(id: KaraokeDryStemKey(jobUID: model.karaokeJobUID, revision: model.cacheRevision)) {
            await model.refreshEpisodeDryStemAvailability(for: model.karaokeJobUID)
        }
        .onDisappear {
            // Leaving the page pauses playback; `teardownAllPlaybackControllers()` releases media on close and quit.
            model.karaokePreviewPlayer.pause()
        }
        .navigationTitle(SidebarItem.karaoke.title)
        .navigationSubtitle(subtitleText)
        .onGeometryChange(for: Bool.self) { $0.size.width < LayoutMetric.compactPageWidth } action: { narrowToolbar = $0 }
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                Button("Vocal Shootout…", systemImage: "waveform.badge.magnifyingglass") {
                    model.openVocalShootout(
                        jobUID: model.karaokeJobUID,
                        audioURL: model.karaokeVideoURL,
                        title: model.karaokeMediaTitle
                    )
                }
                .disabled(model.karaokeJobUID == nil && model.karaokeVideoURL == nil)
                .help("Benchmark SubRoformer and MLX vocal separators on a 30-second clip with instant A/B audition")

                Button("Attach Video…", systemImage: "film") {
                    pickVideoFile()
                }
                .help("Attach a video file for karaoke alignment and live PsychoFrame preview")

                Button("Save to Songs…", systemImage: "music.note.list") {
                    model.openSaveToSongs(source: .karaokePage, jobUID: model.karaokeJobUID)
                }
                .disabled(
                    model.karaokeJobUID == nil
                        || model.karaokeIsAligning
                        || (model.karaokeDocument == nil && !hasSongs && model.karaokeLyricsText.allSatisfy(\.isWhitespace))
                )
                .help("Save this episode's opening or ending (lyrics, timings, style, animations, and Song Block) into the show's Songs library")

                Button("Export Karaoke .ass…", systemImage: "square.and.arrow.up") {
                    model.exportKaraokeASS()
                }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled((model.karaokeRenderTracks().isEmpty && !hasSongs) || model.karaokeIsAligning)
                .help("Export the standalone karaoke .ass script (⌥⌘E)")
            }
        }
    }

    private var sectionPicker: some View {
        HStack(spacing: Space.sm) {
            Picker("Karaoke Section", selection: $section) {
                ForEach(KaraokeSection.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Edit lyrics, style the song or time its lines")
            KaraokeSongTrackBar()
            Spacer(minLength: 0)
            Toggle(isOn: $showsSubtitleOnVideo) {
                Label("Subtitle on Video", systemImage: "captions.bubble")
                    .font(.caption.weight(.medium))
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Show the karaoke on the video as its export looks, here and in Sub Review")
            if let line = selectedLine {
                Button {
                    model.previewKaraokeLine(line.index)
                } label: {
                    Label("Preview Line", systemImage: "play.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!hasPreviewVideo)
                .help(hasPreviewVideo ? "Play the selected line with 1.5 s pre-roll" : "Attach a video to preview karaoke on video")
            }
        }
        .gridProbe("karaoke-sections", area: "page")
    }

    /// Only the scroll view changes identity. Its reader sees the new rows before consuming a jump.
    private func sectionScroll(compact: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    switch section {
                    case .lyrics:
                        lyricsCard
                    case .style:
                        styleCard(compact: compact)
                        KaraokeSongsCard()
                    case .lines:
                        if model.karaokeDocument != nil {
                            HStack(spacing: Space.sm) {
                                if model.magneticTimelinePreferences.showInKaraoke { shotCutControl }
                                Spacer(minLength: 0)
                                Toggle(isOn: Bindable(model).magneticTimelinePreferences.showInKaraoke) {
                                    Label("Timeline", systemImage: "rectangle.split.3x1")
                                        .font(.caption.weight(.medium))
                                }
                                .toggleStyle(.button)
                                .controlSize(.small)
                                .help("Show or hide the Magnetic Timeline lane for the song span")
                            }
                            if model.magneticTimelinePreferences.showInKaraoke { SectionCard { magneticLane } }
                        }
                        linesSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, Space.margin)
                // A jump can put the top of a card above the clip view. Check the
                // scrolling cards together and the viewport against the fixed stage.
                .gridArea("karaoke-content", scrolls: true)
            }
            .background {
                if GridProbes.enabled {
                    Color.clear.gridProbe("karaoke-viewport", area: "page").padding(.horizontal, Space.margin)
                }
            }
            .onScrollPhaseChange { _, phase in
                if section == .style { model.subReviewTools.animations.gallery.isScrolling = phase.isScrolling }
            }
            .onChange(of: destination, initial: true) { _, target in
                guard let target else { return }
                let scrollAnimation = KitMotion.smooth.animation(reduceMotion: reduceMotion)
                switch target {
                case .animations: reader.scrollTo(Self.animationsID, anchor: .top)
                case .song(let id): reader.scrollTo(id, anchor: .top)
                case .group(let id): reader.scrollTo(Optional(id), anchor: .center)
                case .line(let index):
                    withAnimation(scrollAnimation) {
                        reader.scrollTo(index, anchor: .center)
                    }
                }
                destination = nil
            }
        }
        .id(section)
        .id(model.karaokeCues.trackList.selection)
    }

    private func go(to target: KaraokeSoundShelf.Jump) {
        section = target.section
        savedSection = target.section
        switch target {
        case .animations: showAnimations = true
        case .song: showAnimations = false
        case .group(let id):
            if let song = model.karaokeSongs(of: model.karaokeSongEpisode).first(where: { $0.lines.contains { $0.id == id } }) {
                model.subReviewTools.songs.open.insert(song.id)
            }
        case .line: break
        }
        destination = target
    }

    // MARK: - Lyrics & Timing

    private var lyricsCard: some View {
        @Bindable var model = model
        return SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                Label("Lyrics & Timing", systemImage: "music.note.list")
                    .font(.headline)

                KaraokeLyricsSummary()
                KaraokeCueImportRow()

                songSpanRow

                HStack(alignment: .top, spacing: Space.md) {
                    KaraokeLyricEditor(
                        title: "Japanese Lyrics",
                        text: $model.karaokeLyricsText,
                        placeholder: "夜明け(よあけ)の空に\n君の声が響く",
                        help: "Paste Japanese lyrics, one sung line per row. Blank rows separate verses."
                    )
                    KaraokeLyricEditor(
                        title: "English Translation (Optional)",
                        text: $model.karaokeTranslationText,
                        placeholder: "Into the sky at dawn\nYour voice rings out",
                        help: "One translation row per lyric row, in the same order. Blank rows are ignored."
                    )
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.lg) { modePickers }
                    VStack(alignment: .leading, spacing: Space.sm) { modePickers }
                }

                FullRowDisclosure(
                    "Theme Signatures (vDSP)",
                    help: "Save OP/ED acoustic signatures for this show and auto-detect their spans in this episode",
                    isExpanded: $showThemeSignatures
                ) {
                    KaraokeThemeSignaturesPanel(label: $signatureLabel)
                }
            }
        }
        .gridProbe("karaoke-lyrics", area: "karaoke-content")
    }

    private var songSpanRow: some View {
        let spanMs = max(0, model.karaokeSongEndMs - model.karaokeSongStartMs)

        return WrappingRow(spacing: Space.sm) {
            Text("Song Span")
                .font(.callout.weight(.medium))

            ForEach(model.karaokeSongChapterPresets) { chapter in
                let short = chapter.kind == .opening ? "OP" : "ED"
                Button("\(short) \(chapter.formattedRange)") {
                    focusedField = nil
                    model.setKaraokeSongSpan(startMs: chapter.startMs, endMs: chapter.endMs)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Use the \(chapter.kind.displayTitle) chapter (\(chapter.formattedRange)) as the song span")
            }

            let trackID = model.karaokeCues.trackList.selection
            KaraokeTimestampField(
                label: "Song Start",
                milliseconds: model.karaokeSongStartMs,
                focus: $focusedField,
                field: .songStart
            ) { parsed in
                guard model.karaokeCues.trackList.selection == trackID else { return }
                model.setKaraokeSongSpan(startMs: parsed, endMs: max(model.karaokeSongEndMs, parsed + 1_000))
            }
            Text("→")
                .font(.caption)
                .foregroundStyle(.secondary)
            KaraokeTimestampField(
                label: "Song End",
                milliseconds: model.karaokeSongEndMs,
                focus: $focusedField,
                field: .songEnd
            ) { parsed in
                guard model.karaokeCues.trackList.selection == trackID else { return }
                model.setKaraokeSongSpan(startMs: model.karaokeSongStartMs, endMs: parsed)
            }
            Text(String(format: "%.1f s", Double(spanMs) / 1_000))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Button("Play Song", systemImage: "play.fill") {
                model.playKaraokeSongSpan()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!hasPreviewVideo)
            .help(hasPreviewVideo ? "Play the whole song span in the preview" : "Attach a video to play the song span")
            .rowTrailing()

            InfoPopoverButton(
                title: "Song Span",
                message: "The song span limits alignment to the selected song. Detected OP and ED chapters appear as one-click presets. Edit Start and End as MM:SS.mmm or HH:MM:SS.mmm and press Return."
            )
        }
    }

    @ViewBuilder
    private var modePickers: some View {
        @Bindable var model = model
        AdaptiveOptionPicker(
            "Cut Mode",
            options: KaraokeCutMode.allCases,
            selection: $model.karaokeCutMode,
            help: "Auto Detect classifies TV or Full lyrics. TV Size extracts the TV cut from Full lyrics with transcript anchors."
        ) { $0.title }
        .fixedSize()

        AdaptiveOptionPicker(
            "Tag Style",
            options: KaraokeTagStyle.allCases,
            selection: $model.karaokeRenderConfig.tagStyle,
            help: "\\k highlights each syllable at once. \\kf sweeps the highlight across each syllable. \\ko shows its outline only once it is sung."
        ) { $0.title }
        .fixedSize()

        AdaptiveOptionPicker(
            "Layout",
            options: KaraokeLayoutMode.allCases,
            selection: $model.karaokeRenderConfig.layout,
            help: "Classic Fansub puts Romaji on top and Japanese at the bottom. Vertical Left or Right sets Japanese columns with an @ vertical font and \\frz-90."
        ) { $0.title }
        .fixedSize()
    }

    private var renderSettings: some View {
        @Bindable var model = model
        let config = model.karaokeRenderConfig
        let resolved = model.karaokeResolvedConfig

        return VStack(alignment: .leading, spacing: Space.sm) {
            KaraokeStylePresetPicker(config: $model.karaokeRenderConfig)
            HStack(spacing: Space.md) {
                AdaptiveOptionPicker(
                    "Japanese Font",
                    options: KaraokeFontCatalog.options(KaraokeFontCatalog.japanese, current: config.japaneseFontName),
                    selection: $model.karaokeRenderConfig.japaneseFontName,
                    help: "Font for Japanese and ruby. Vertical layouts use its @ vertical form."
                ) { $0 }
                .frame(maxWidth: 300)
                Stepper(value: $model.karaokeRenderConfig.japaneseFontSize, in: 24...120, step: 2) {
                    Text("Size \(Int(config.japaneseFontSize))").monospacedDigit()
                }
                .help("Japanese font size at 1080p. Other video sizes scale it.")
            }

            HStack(spacing: Space.md) {
                AdaptiveOptionPicker(
                    "Romaji Font",
                    options: KaraokeFontCatalog.options(KaraokeFontCatalog.latin, current: config.romajiFontName),
                    selection: $model.karaokeRenderConfig.romajiFontName,
                    help: "Font for Romaji and the English translation"
                ) { $0 }
                .frame(maxWidth: 300)
                Stepper(value: $model.karaokeRenderConfig.romajiFontSize, in: 20...120, step: 2) {
                    Text("Size \(Int(config.romajiFontSize))").monospacedDigit()
                }
                .help("Romaji font size at 1080p. Other video sizes scale it.")
                Stepper(value: $model.karaokeRenderConfig.translationFontSize, in: 20...96, step: 2) {
                    Text("Translation \(Int(config.translationFontSize))").monospacedDigit()
                }
                .help("English translation font size at 1080p. Long lines shrink to stay within two rows.")
            }

            HStack(spacing: Space.lg) {
                Toggle("Romaji", isOn: $model.karaokeRenderConfig.showRomaji)
                    .help("Show the ASCII Modified Hepburn Romaji line")
                Toggle("Japanese", isOn: $model.karaokeRenderConfig.showJapanese)
                    .help("Show the Japanese line")
                Toggle("Translation", isOn: $model.karaokeRenderConfig.showTranslation)
                    .help("Show the English translation when lines have one")
                Toggle("Ruby", isOn: $model.karaokeRenderConfig.showRuby)
                    .help("Show ruby and ateji readings marked in the lyrics")
                Toggle("Furigana on All Kanji", isOn: $model.karaokeRenderConfig.showReadingRuby)
                    .disabled(!config.showRuby)
                    .help("Also show dictionary readings over every kanji, not only marked ruby")
            }
            .toggleStyle(.checkbox)

            HStack(spacing: Space.sm) {
                Label(
                    resolved.map {
                        String(format: "Measured advance: Japanese %.2f× · Latin %.2f×", $0.japaneseAdvanceRatio, $0.latinAdvanceRatio)
                    } ?? "Advance ratios are measured on the next render",
                    systemImage: "textformat.size"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                InfoPopoverButton(
                    title: "Core Text Font Metrics",
                    message: "Each render measures the chosen fonts with Core Text, the same cell libass and VSFilter size fonts by, so ruby, column breaks and vertical positions follow real glyph widths. Fonts that are not installed fall back to 0.81× for Japanese and 0.90× for Latin."
                )
            }
        }
    }

    // MARK: - 19d-2 Animations

    private func styleCard(compact: Bool) -> some View {
        let config = model.karaokeRenderConfig
        return SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                FullRowDisclosure(
                    "Animations", collapsedTitle: "Animations · \(animationTitle)",
                    help: "Choose how the lines come in and go out, and what each syllable does while it is sung", isExpanded: $showAnimations
                ) {
                    animations(compact: compact)
                }
                .id(Self.animationsID)

                FullRowDisclosure(
                    "Fonts & Rendering",
                    collapsedTitle: "Fonts & Rendering · \(config.japaneseFontName) / \(config.romajiFontName)",
                    help: "Choose karaoke fonts, sizes and which layers to show",
                    isExpanded: $showRenderSettings
                ) {
                    renderSettings
                }
            }
        }
        .gridProbe("karaoke-style", area: "karaoke-content")
    }

    private var animationTitle: String {
        let choice = model.karaokeAnimationChoice
        return choice.animation.isEmpty ? "None" : model.subReviewTools.animations.preset(for: choice, named: animationName)?.name ?? "Custom"
    }

    /// 20n-QA2: everything of the chosen preset, one by one.
    private func customizeAnimation() {
        let gallery = model.subReviewTools.animations.gallery, choice = model.karaokeAnimationChoice
        gallery.page = .customize
        gallery.effects.open(for: choice)
        go(to: .animations)
    }

    /// The video at the top redraws with every change. It never starts by itself: the design preview plays over and over, and **Preview
    /// Line** plays the line. A click or a drag of a slider is one undo step.
    private func animations(compact: Bool) -> some View {
        @Bindable var model = model
        let choice = model.karaokeAnimationChoice, start = (selectedLine ?? model.karaokeDocument?.lines.first)?.startMs ?? model.karaokeSongStartMs
        let keep: @MainActor (KaraokeAnimationChoice) -> Void = {
            model.keepKaraokeAnimation(from: $0, undoManager: undoManager)
            model.subReviewTools.animations.noteUse(of: model.karaokeAnimationChoice, named: animationName)
        }
        return VStack(alignment: .leading, spacing: Space.md) {
            KaraokeAnimationLibraryView(choice: $model.karaokeAnimationChoice, name: $animationName, inPage: true, compact: compact, settle: keep)
            KaraokeThemeColors(
                choice: $model.karaokeAnimationChoice, base: model.karaokePageColors,
                video: model.karaokeVideoURL.map { .init(title: $0.lastPathComponent, url: $0, ms: start) },
                settle: keep
            )
            KaraokeAnimationNameRow(choice: choice, name: $animationName)
        }
        .gridProbe("karaoke-animations", area: "", edge: "=karaoke-animations")
    }

    // MARK: - Live PsychoFrame Preview

    /// 20n-QA2: the video has exactly the shape of its picture, and the tools for the design take the rest of the row.
    private func liveStage(compact: Bool, limit: CGFloat, windowSize: CGSize) -> some View {
        let config = model.karaokeRenderConfig

        return VStack(alignment: .leading, spacing: Space.sm) {
            if !compact {
                WrappingRow(spacing: Space.sm) {
                    Label("Live Karaoke Preview", systemImage: "play.rectangle.on.rectangle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    StatusBadge(
                        title: config.layout.title,
                        symbol: config.layout.isVertical ? "text.alignright" : "text.aligncenter",
                        tone: .info
                    )
                    .help(config.layout.isVertical
                        ? "Japanese columns use \(KaraokeEngine.verticalFontName(config.japaneseFontName)) with \\frz-90 inside the title-safe area"
                        : "Romaji on top, Japanese at the bottom")
                    StatusBadge(title: config.tagStyle.title, symbol: "timer", tone: .neutral)
                        .help("Karaoke timing tag used for every syllable")
                }
            }

            let clampedHeight = compact ? LayoutMetric.karaokeStripHeight : KaraokeStageSolver.clampedVideoHeight(CGFloat(stageVideoHeight), maxHeight: limit)
            let isDefaultHeight = abs(clampedHeight - KaraokeStageSolver.defaultVideoHeight) < 1
            let stageSolver = KaraokeStageSolver(
                aspectRatio: stageAspectRatio,
                maxVideoHeight: clampedHeight,
                emptyHeight: isDefaultHeight ? min(LayoutMetric.karaokeEmptyStageHeight, clampedHeight) : clampedHeight,
                minToolsWidth: LayoutMetric.karaokeStageToolsWidth,
                spacing: Space.md
            )

            PsychoFramePlayerView(
                controller: model.karaokePreviewPlayer,
                activeCueStartMs: selectedLine?.startMs,
                activeCueEndMs: selectedLine?.endMs,
                onAttachVideo: { pickVideoFile() },
                viewportHeight: nil,
                isCompact: compact,
                // 19j
                stageOverlay: { AnyView(KaraokePlacementHandles(picture: $0)) },
                stage: stageSolver,
                stageResize: compact ? nil : .init(
                    drag: { divider, distance, containerWidth in
                        let start = stageDragStart ?? stageSolver
                        stageDragStart = start
                        let updated = start.resizedHeight(moving: divider, by: distance, in: containerWidth, maxHeight: limit)
                        stageVideoHeight = Double(updated)
                    },
                    settle: {
                        stageDragStart = nil
                    },
                    reset: {
                        stageDragStart = nil
                        stageVideoHeight = Double(KaraokeStageSolver.defaultVideoHeight)
                    }
                ),
                companion: AnyView(KaraokeStageTools(
                    loop: loop,
                    compact: compact,
                    animationName: $animationName,
                    zoomResetID: previewZoomResetKey(for: windowSize),
                    customize: customizeAnimation
                )),
                allowsZoom: true,
                zoomResetID: stageZoomResetKey
            )

            if !compact, model.karaokeRenderTracks().isEmpty, !hasSongs {
                Text("Click Align & Synthesize to show the karaoke script on the video.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .gridProbe("karaoke-preview", area: "page")
        .task(id: model.karaokeVideoURL) { await model.refreshKaraokeSceneCuts() }
        .onChange(of: showsSubtitleOnVideo) { model.drawKaraokeScript() }
    }

    /// As the video is shown. Until it is open, the size that is known of its file decides. Nil without a video.
    private var stageAspectRatio: Double? {
        guard model.karaokePreviewPlayer.loadedVideoURL != nil else { return nil }
        if let size = model.karaokePreviewPlayer.probeResult?.displaySize, size.width > 0, size.height > 0 { return Double(size.width) / Double(size.height) }
        return Double(max(1, model.karaokeVideoWidth)) / Double(max(1, model.karaokeVideoHeight))
    }

    /// 12-13 compact, cancellable **Detect Shot Cuts** so lyric blocks snap to video cuts without
    /// visiting Sub Compare or Timing Fixer first.
    @ViewBuilder
    private var shotCutControl: some View {
        if model.isDetectingKaraokeShotCuts {
            HStack(spacing: Space.xs) {
                ProgressView()
                    .controlSize(.mini)
                Button("Cancel", systemImage: "stop.fill") {
                    model.cancelKaraokeShotCutDetection()
                }
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Stop detecting shot cuts")
            }
        } else {
            if let message = model.karaokeShotCutMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Button {
                model.detectKaraokeShotCuts()
            } label: {
                Label("Detect Shot Cuts", systemImage: "scissors")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.karaokeVideoURL == nil)
            .help(model.karaokeVideoURL == nil
                ? "Attach a video to detect shot cuts"
                : "Find major shot cuts in the song video (local, reuses the cache) so lyric blocks snap to them")
        }
    }

    /// 12-12 lane over `[songStartMs, songEndMs]`: every lyric line as a block, trimmed or shifted
    /// magnetically against RMS vocal edges, cached shot cuts, chapters and neighboring lines.
    private var magneticLane: some View {
        let start = model.karaokeSongStartMs
        let axis = WaveformViewport(startMs: start, spanMs: max(1_000, model.karaokeSongEndMs - start))
        return MagneticTimelineView(
            cues: model.karaokeMagneticCues,
            viewport: axis,
            selectedCueID: model.karaokeSelectedLineIndex.map(AppModel.karaokeTimelineID(forLine:)),
            snapContext: MagneticSnapContext(
                shotCutMs: model.karaokeSceneCutMs,
                chapterBoundaryMs: MagneticSnapContext.chapterBoundaries(model.karaokeChapters)
            ),
            settings: Bindable(model).magneticTimelinePreferences.snap,
            speechSource: !model.karaokeSpeechEdgesAvailable ? nil : MagneticSpeechSource(
                identity: model.karaokePCMSource.identity,
                load: { [model] in try await model.loadKaraokeDetailWindow(for: $0) }
            ),
            playbackController: model.karaokePreviewPlayer,
            title: "Lyric Timeline",
            onSelect: { [model] id in
                if let index = model.karaokeLineIndex(forTimelineID: id) { model.selectKaraokeLine(index) }
            },
            onSeek: { [model] ms in
                model.ensureKaraokeVideoLoaded()
                model.karaokePreviewPlayer.seek(toMs: ms)
            },
            onCommit: { [model, undoManager] updates, mode in
                model.applyKaraokeMagneticEdits(updates, mode: mode, undoManager: undoManager)
            }
        )
    }

    // MARK: - Line & Syllable Inspector

    @ViewBuilder
    private var linesSection: some View {
        if let document = model.karaokeDocument {
            let reviewFlags = model.karaokeTimingReview.karaokeFlags(for: document.lines)
            let flagByLine = Dictionary(uniqueKeysWithValues: reviewFlags.map { ($0.id, $0) })
            let retryableFailed = model.karaokeTimingReview.retryableKaraokeIndices(in: document)
            let firstTimingWarningIndex = model.karaokeWarnings.firstIndex(where: Self.isTimingWarning)

            VStack(alignment: .leading, spacing: Space.sm) {
                linesHeader(document)

                if !reviewFlags.isEmpty {
                    KaraokeSuspectJumpBar(
                        flags: reviewFlags,
                        selectedID: model.karaokeSelectedLineIndex,
                        onPrevious: { model.jumpToSuspectKaraokeLine(by: -1) },
                        onNext: { model.jumpToSuspectKaraokeLine(by: 1) },
                        onMarkReviewed: { model.markKaraokeLineReviewed($0) }
                    )
                }

                ForEach(Array(model.karaokeWarnings.enumerated()), id: \.element) { offset, warning in
                    warningRow(
                        warning,
                        retryFailedCount: (offset == firstTimingWarningIndex) ? retryableFailed.count : 0
                    )
                }

                if firstTimingWarningIndex == nil, !retryableFailed.isEmpty {
                    let count = retryableFailed.count
                    warningRow(
                        "\(count) \(count == 1 ? "line was" : "lines were") flagged for timing review in the last run.",
                        retryFailedCount: count
                    )
                }

                excludedLines(document)

                let trackID = model.karaokeCues.trackList.selection
                let linkStates = model.karaokeLineLinkStates(for: document)
                LazyVStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(document.lines) { line in
                        let linkState = linkStates[line.index]
                        let isLinked = linkState?.isLinked == true
                        let canFit = AppModel.karaokeVocalSpan(of: line) != nil
                        KaraokeLineRow(
                            line: line,
                            isSelected: model.karaokeSelectedLineIndex == line.index,
                            hasVideo: hasPreviewVideo,
                            showsFitToVocals: isLinked || canFit,
                            canFitToVocals: canFit,
                            isTimingLocked: linkState?.isTimingLocked == true,
                            isBusy: model.karaokeIsAligning || model.subReviewTools.activity != nil,
                            reviewFlag: flagByLine[line.index],
                            retryAvailability: model.karaokeRetryAvailability(for: [line.text], episode: model.karaokeJobUID),
                            focus: $focusedField,
                            onSelect: { model.selectKaraokeLine(line.index) },
                            onPreview: { model.previewKaraokeLine(line.index) },
                            onRetry: { override in
                                model.retryKaraokeLines([line.index], override: override, undoManager: undoManager)
                            },
                            onExpandBounds: { model.expandBoundsAndRetryKaraokeLine(line.index, undoManager: undoManager) },
                            onAlignFromHere: { model.autoTimeKaraokeLines(fromLineIndex: line.index, undoManager: undoManager) },
                            onFitToVocals: { model.fitKaraokeLineToVocals(line.index, undoManager: undoManager) },
                            onCommitLane: { model.updateKaraokeLineVocalLane(line.index, lane: $0, undoManager: undoManager) },
                            onCommitTranslation: { value in
                                guard model.karaokeCues.trackList.selection == trackID else { return }
                                model.updateKaraokeLineTranslation(line.index, text: value, undoManager: undoManager)
                            },
                            onCommitStart: { value in
                                guard model.karaokeCues.trackList.selection == trackID else { return }
                                model.updateKaraokeLineTiming(line.index, startMs: value, undoManager: undoManager)
                            },
                            onCommitEnd: { value in
                                guard model.karaokeCues.trackList.selection == trackID else { return }
                                model.updateKaraokeLineTiming(line.index, endMs: value, undoManager: undoManager)
                            },
                            onNudge: { model.nudgeKaraokeLine(line.index, byMs: $0, undoManager: undoManager) },
                            onCommitRomaji: { syllable, text in
                                guard model.karaokeCues.trackList.selection == trackID else { return }
                                model.updateKaraokeSyllableRomaji(line.index, syllable: syllable, romaji: text, undoManager: undoManager)
                            },
                            onCommitReading: { syllable, reading in
                                guard model.karaokeCues.trackList.selection == trackID else { return }
                                model.updateKaraokeSyllableSungReading(
                                    line.index, syllable: syllable, reading: reading, undoManager: undoManager
                                )
                            },
                            onCommitDuration: { syllable, cs in
                                guard model.karaokeCues.trackList.selection == trackID else { return }
                                model.updateKaraokeSyllableDuration(line.index, syllable: syllable, durationCs: cs, undoManager: undoManager)
                            }
                        )
                    }
                }
            }
            .gridProbe("karaoke-lines", area: "karaoke-content")
        } else if !model.karaokeIsAligning {
            SectionCard {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Label("No Karaoke Synthesized Yet", systemImage: SidebarItem.karaoke.symbol)
                        .font(.headline)
                    Text("Paste the lyrics, choose the song span, then click Align & Synthesize. Lines and syllables appear here for review and fine timing.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .gridProbe("karaoke-lines", area: "karaoke-content")
        }
    }

    private func linesHeader(_ document: KaraokeDocument) -> some View {
        AdaptiveRow(wraps: narrowToolbar) {
            Text("Lines & Syllables")
                .font(.headline)
            StatusBadge(title: document.resolvedCutMode.title, symbol: "scissors", tone: .info)
                .help(document.detectionReason.isEmpty
                    ? "Resolved song cut"
                    : "\(document.detectionReason) (\(Int((document.detectionConfidence * 100).rounded()))% confidence)")
            StatusBadge(
                title: "\(document.lines.count) of \(document.sourceLineCount) lyric lines",
                symbol: "text.line.first.and.arrowtriangle.forward",
                tone: .neutral
            )
            .help("Lyric lines included in the \(document.resolvedCutMode.title) cut. Pasted lyrics look \(document.lyricsCoverage.title).")
            StatusBadge(
                title: "\(document.asrAnchoredLineCount) ASR-anchored",
                symbol: "waveform",
                tone: document.asrAnchoredLineCount == 0 ? .warning : .ready
            )
            .help("Lines timed from Stage 1.5 transcript anchors")
            if !document.romanizationBackend.isEmpty {
                StatusBadge(
                    title: "Readings: \(document.romanizationBackend)",
                    symbol: "character.textbox",
                    tone: document.romanizationBackend == "kana" ? .warning : .neutral
                )
                .help("Reading source for ASCII Modified Hepburn Romaji")
            }
            if !narrowToolbar { Spacer(minLength: Space.sm) }
            if model.hasKaraokeCueTargets {
                Button("Write Timings to Cues", systemImage: "square.and.arrow.up.on.square") { model.writeKaraokeTimingsToCues(undoManager: undoManager) }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(model.karaokeIsAligning || model.subReviewTools.activity != nil)
                    .help("Give the lines in Sub Review that these lyrics came from their \\k times. Locked lines stay as they are (undo with ⌘Z)")
            }
            Menu {
                Button("Align from Playhead", systemImage: "play.fill") {
                    let ms = model.karaokePreviewPlayer.clock.currentTime.seconds * 1_000
                    guard ms.isFinite, ms >= 0, ms < Double(Int.max) else { return }
                    model.autoTimeKaraokeLines(fromPlayheadMs: Int(ms), undoManager: undoManager)
                }
                .disabled(!hasPreviewVideo)
            } label: {
                Label("Auto-Time Syllables", systemImage: "metronome")
            } primaryAction: {
                model.autoTimeKaraokeLines(undoManager: undoManager)
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(model.karaokeIsAligning || model.subReviewTools.activity != nil)
            .help("Time all unlocked lines, or use the menu to start at the playhead (undo with ⌘Z)")
        }
    }

    private var offeredAlternativeAligners: [KaraokeAlignerModel] {
        let readiness = model.karaokePipelineReadiness(requiresFFmpeg: false)
        return readiness.aligner.isReady ? [] : readiness.availableAlternativeAligners
    }

    private static func isTimingWarning(_ warning: String) -> Bool {
        warning.contains("kept its earlier timing.")
            || warning.contains("uses estimated timing.")
            || warning.contains("was rejected as a weak alignment")
            || warning.contains("line was not timed")
            || warning.contains("lines were not timed")
            || warning.contains("flagged for timing review")
    }

    private func warningRow(_ warning: String, retryFailedCount: Int = 0) -> some View {
        let alternatives = warning.contains("Missing Karaoke Pipeline requirement") ? offeredAlternativeAligners : []
        let hasActions = !alternatives.isEmpty || retryFailedCount > 0
        return HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Surface.warning)
                .accessibilityHidden(true)
            Text(warning)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if retryFailedCount > 0 {
                Button("Retry Failed Lines", systemImage: "arrow.clockwise") {
                    model.retryFailedKaraokeLines(undoManager: undoManager)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.karaokeIsAligning || model.subReviewTools.activity != nil)
                .help("Re-run syllable alignment for the \(retryFailedCount) failed or suspect \(retryFailedCount == 1 ? "line" : "lines") from the last run (undo with ⌘Z)")
            }
            ForEach(alternatives) { alt in
                Button("Switch to \(alt.title)") {
                    model.switchKaraokeAligner(to: alt, undoManager: undoManager)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Use the installed \(alt.title) aligner instead (undo with ⌘Z)")
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: hasActions ? .contain : .combine)
        .accessibilityLabel("Warning: \(warning)")
    }

    @ViewBuilder
    private func excludedLines(_ document: KaraokeDocument) -> some View {
        let included = Set(document.selectedLineIndices)
        let sourceLines = model.karaokeLyricSourceLines
        let excluded = sourceLines.indices.filter { !included.contains($0) }
        if !excluded.isEmpty {
            FullRowDisclosure(
                "Left Out of the \(document.resolvedCutMode.title) Cut (\(excluded.count))",
                help: "Lyric lines the song cut does not include",
                isExpanded: $showExcludedLines
            ) {
                ForEach(excluded, id: \.self) { index in
                    HStack(spacing: Space.sm) {
                        Text("Lyric \(index + 1)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Surface.quietText)
                        Text(sourceLines[index])
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func statusStrip(message: String, isError: Bool, onDismiss: @escaping () -> Void) -> some View {
        let alternatives = (isError && message.contains("Missing Karaoke Pipeline requirement")) ? offeredAlternativeAligners : []
        return HStack(spacing: Space.sm) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? Surface.danger : Surface.success)
                .accessibilityHidden(true)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
            ForEach(alternatives) { alt in
                Button("Switch to \(alt.title)") {
                    model.switchKaraokeAligner(to: alt, undoManager: undoManager)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Use the installed \(alt.title) aligner instead (undo with ⌘Z)")
            }
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Dismiss this message")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .background(isError ? Surface.dangerFill : Surface.successFill)
    }

    private func pickVideoFile() {
        let panel = NSOpenPanel()
        panel.title = "Attach Video for Karaoke"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, UTType(filenameExtension: "mkv")].compactMap { $0 }
        if panel.runModal() == .OK, let url = panel.url {
            model.attachKaraokeVideo(url: url)
        }
    }
}

/// The stage and picker don't read the lyrics as they change.
private struct KaraokeControlsBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let finishEditing: () -> Void

    var body: some View {
        let jobs = model.karaokeMediaJobs()
        let titles = Dictionary(jobs.map { ($0.uid, $0.title) }, uniquingKeysWith: { first, _ in first })
        var options: [UUID?] = [nil]
        options += jobs.map { Optional($0.uid) }
        let attachedTitle = model.karaokeVideoURL == nil ? "None" : "Attached: \(model.karaokeMediaTitle)"

        return WrappingRow(spacing: Space.md) {
            AdaptiveOptionPicker(
                "Media",
                options: options,
                selection: Binding(
                    get: { model.karaokeJobUID },
                    set: { model.selectKaraokeJob($0) }
                ),
                help: "Choose the queued job whose video and Stage 1.5 transcript drive karaoke alignment"
            ) { uid in
                uid.flatMap { titles[$0] } ?? attachedTitle
            }
            .frame(maxWidth: 320)
            ClearContentsButton(
                "Clear Karaoke", isDisabled: model.karaokeDocument == nil || model.karaokeIsAligning,
                help: "Remove the synthesized lines and syllable timing",
                message: "This removes the synthesized lines with their syllable timing and your edits to them. Your lyrics, translation and song span stay. ⌘Z brings the karaoke back."
            ) {
                finishEditing()
                model.clearKaraoke(undoManager: undoManager)
            }
            .rowTrailing()
            if model.karaokeIsAligning {
                Button("Stop", systemImage: "stop.fill", role: .destructive) {
                    model.cancelKaraokeAlignment()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Stop the karaoke alignment")
                .rowTrailing()
            } else {
                Button {
                    finishEditing()
                    model.alignAndSynthesizeKaraoke(undoManager: undoManager)
                } label: {
                    Label("Align & Synthesize", systemImage: "music.note.list")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(model.karaokeLyricsText.allSatisfy(\.isWhitespace))
                .help("Detect TV or Full lyrics, anchor lines to the transcript and synthesize \\k or \\kf karaoke (⌘Return)")
                .rowTrailing()
            }
        }
        .padding(.vertical, Space.sm)
        .gridProbe("karaoke-controls", area: "page")
        .padding(.horizontal, Space.margin)
    }
}

private struct KaraokeLyricsSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lyricCount = AppModel.karaokeLyricInputs(lyrics: model.karaokeLyricsText, translations: "").count
        HStack(spacing: Space.sm) {
            Label(
                "\(ChapterMetadataEngine.formatTimestampMs(model.karaokeSongStartMs)) → \(ChapterMetadataEngine.formatTimestampMs(model.karaokeSongEndMs))",
                systemImage: "music.note"
            )
            Text("•").foregroundStyle(.tertiary)
            Label("\(model.karaokeVideoWidth)×\(model.karaokeVideoHeight)", systemImage: "rectangle.on.rectangle")
            Text("•").foregroundStyle(.tertiary)
            Label("\(lyricCount) lyric \(lyricCount == 1 ? "line" : "lines")", systemImage: "text.alignleft")
            InfoPopoverButton(
                title: "Bilingual Karaoke",
                message: "Paste the Japanese lyrics, one sung line per row. Mark ruby as 漢字(かな) or ｜base《reading》. Align & Synthesize detects TV or Full lyrics, uses the job's Stage 1.5 transcript as timing anchors to extract the TV cut, and times each syllable with \\k or \\kf.\n\nRomaji follows ASCII Modified Hepburn without macrons (shi, chi, tsu, fu, j, particles wa/e/o, ou/uu/ei, n' before vowels or y, tch). Nothing is sent to a cloud service."
            )
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

private struct KaraokeLyricEditor: View {
    let title: String
    @Binding var text: String
    let placeholder: String
    let help: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let rows = text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.count

        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(rows) \(rows == 1 ? "row" : "rows")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Surface.quietText)
            }
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(Space.xs)
                .frame(height: 132)
                .background(Surface.logBackground, in: shape)
                .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder)
                            .font(.body)
                            .foregroundStyle(Surface.quietText)
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, Space.xs)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(title)
                .help(help)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - OP/ED Theme Signatures

/// Saves `vDSP` acoustic OP/ED signatures from the song span onto the job's show preset and matches
/// them against the whole episode off the main actor, offering each hit as a one-click song span.
private struct KaraokeThemeSignaturesPanel: View {
    @Environment(AppModel.self) private var model

    @Binding var label: String
    @State private var signatures: [AcousticThemeSignature] = []
    @State private var matches: [AcousticThemeMatch] = []
    @State private var hasDetected = false
    @State private var isSaving = false
    @State private var isDetecting = false
    @State private var notice: ZGMFXNotice?
    @State private var work: Task<Void, Never>?

    private static let labelPresets = ["OP1", "OP2", "ED1", "ED2"]
    private static let spanRange = 5_000...300_000

    private struct LoadKey: Equatable {
        var jobUID: UUID?
        var presetUID: UUID?
    }

    var body: some View {
        let job = model.karaokeJobUID.flatMap { model.fetchJob(uid: $0) }
        let spanMs = model.karaokeSongEndMs - model.karaokeSongStartMs
        let isBusy = isSaving || isDetecting

        VStack(alignment: .leading, spacing: Space.sm) {
            if let job {
                saveRow(job: job, spanMs: spanMs, isBusy: isBusy)
                signatureChips(job: job)
                detectRow(job: job, isBusy: isBusy)
                matchList
            } else {
                Text("Choose a queued job as Media to fingerprint its OP and ED.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let notice {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(notice.isError ? Surface.danger : Surface.success)
                        .accessibilityHidden(true)
                    Text(notice.message)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .task(id: LoadKey(jobUID: job?.uid, presetUID: job?.presetUID)) {
            work?.cancel()
            matches = []
            hasDetected = false
            notice = nil
            signatures = if let job { await model.storedThemeSignatures(for: job) } else { [] }
        }
        .onDisappear {
            work?.cancel()
            work = nil
        }
    }

    private func saveRow(job: ExtractionJob, spanMs: Int, isBusy: Bool) -> some View {
        let validSpan = Self.spanRange.contains(spanMs)
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: Space.sm) {
            TextField("Signature Label", text: $label, prompt: Text("OP1"))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(width: 96)
                .onSubmit { if validSpan, !isBusy { save(job: job) } }
                .accessibilityLabel("Theme signature label")
                .help("Name this theme, for example OP1 or ED1. Saving the same label again replaces it.")

            Menu("Label Presets", systemImage: "tag") {
                ForEach(Self.labelPresets, id: \.self) { preset in
                    Button(preset) { label = preset }
                        .help("Use \(preset) as the signature label")
                }
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Label presets")
            .help("Pick OP1, OP2, ED1 or ED2 as the label")

            Button {
                save(job: job)
            } label: {
                Label("Save Theme Signature", systemImage: "waveform.badge.plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!validSpan || trimmed.isEmpty || isBusy)
            .help(validSpan
                ? "Fingerprint the song span (\(ChapterMetadataEngine.formatTimestampMs(model.karaokeSongStartMs)) → \(ChapterMetadataEngine.formatTimestampMs(model.karaokeSongEndMs))) as \(trimmed.isEmpty ? "a theme" : trimmed)"
                : "Set a song span between 5 seconds and 5 minutes to save a theme signature")

            if isSaving {
                ProgressView()
                    .controlSize(.small)
                Text("Fingerprinting…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Theme Signatures",
                message: "A theme signature is a compact vDSP band-energy fingerprint of one OP or ED, taken from the song span. Signatures are saved on the job's show preset, so Auto-Detect finds the same theme in every episode of the season. Everything runs locally with no AI."
            )
        }
    }

    @ViewBuilder
    private func signatureChips(job: ExtractionJob) -> some View {
        HStack(spacing: Space.xs) {
            Text(signatures.isEmpty
                ? "No saved signatures"
                : "\(signatures.count) saved\(job.presetName.isEmpty ? "" : " for \(job.presetName)")")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(signatures, id: \.self) { signature in
                Text("\(signature.label) · \(String(format: "%.0f s", Double(signature.durationMs) / 1_000))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(Surface.logBackground, in: Capsule())
                    .help("\(signature.label): \(signature.frameCount) frames, \(signature.durationMs / 1_000) s")
            }
        }
        if job.presetUID == nil {
            Text("Assign a show preset to this job to keep signatures for the whole season.")
                .font(.caption)
                .foregroundStyle(Surface.quietText)
        }
    }

    private func detectRow(job: ExtractionJob, isBusy: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Button {
                detect(job: job)
            } label: {
                Label("Auto-Detect OP/ED", systemImage: "waveform.badge.magnifyingglass")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(signatures.isEmpty || isBusy)
            .help(signatures.isEmpty
                ? "Save a theme signature first"
                : "Match \(signatures.count) saved \(signatures.count == 1 ? "signature" : "signatures") against this episode's audio")

            if isDetecting {
                ProgressView()
                    .controlSize(.small)
                Text("Matching themes…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Stop", systemImage: "stop.fill") {
                    work?.cancel()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Stop theme detection")
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var matchList: some View {
        if hasDetected, matches.isEmpty {
            Text("No theme matched above \(Int(AcousticThemeFingerprint.defaultThreshold * 100))% confidence.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        ForEach(matches, id: \.self) { match in
            let percent = Int((min(max(match.confidence, 0), 1) * 100).rounded())
            let range = "\(ChapterMetadataEngine.formatTimestampMs(match.startMs)) → \(ChapterMetadataEngine.formatTimestampMs(match.endMs))"
            HStack(spacing: Space.sm) {
                StatusBadge(title: match.label, symbol: "music.note", tone: .info)
                Text(range)
                    .font(.caption.monospacedDigit())
                    .textSelection(.enabled)
                StatusBadge(
                    title: "\(percent)%",
                    symbol: percent >= 75 ? "checkmark.seal" : "questionmark.circle",
                    tone: percent >= 75 ? .ready : (percent >= 60 ? .warning : .error)
                )
                .help("Match confidence for \(match.label)")
                Spacer(minLength: Space.sm)
                Button("Apply Span") {
                    model.setKaraokeSongSpan(startMs: match.startMs, endMs: match.endMs)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Use \(range) as the song span")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(match.label) at \(range), \(percent)% confidence")
        }
    }

    private func save(job: ExtractionJob) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSaving, !isDetecting else { return }
        let start = model.karaokeSongStartMs
        let end = model.karaokeSongEndMs
        isSaving = true
        notice = nil
        work = Task {
            defer { isSaving = false }
            do {
                let signature = try await model.createThemeSignature(for: job, label: trimmed, startMs: start, endMs: end)
                signatures.removeAll { $0.label.caseInsensitiveCompare(signature.label) == .orderedSame }
                signatures.append(signature)
                notice = ZGMFXNotice(message: "Saved \(signature.label) theme signature.", isError: false)
            } catch is CancellationError {
                return
            } catch {
                notice = ZGMFXNotice(message: Self.describe(error), isError: true)
            }
        }
    }

    private func detect(job: ExtractionJob) {
        guard !signatures.isEmpty, !isSaving, !isDetecting else { return }
        let current = signatures
        isDetecting = true
        notice = nil
        matches = []
        hasDetected = false
        work = Task {
            defer { isDetecting = false }
            do {
                matches = try await model.detectThemeSpans(for: job, signatures: current)
                hasDetected = true
            } catch is CancellationError {
                return
            } catch {
                notice = ZGMFXNotice(message: Self.describe(error), isError: true)
            }
        }
    }

    private static func describe(_ error: any Error) -> String {
        guard let fingerprintError = error as? AcousticThemeFingerprint.FingerprintError else {
            return error.localizedDescription
        }
        return switch fingerprintError {
        case .tooShort: "The span is too short to fingerprint."
        case .silent: "The span is silent. Choose the OP or ED span."
        case .incompatibleSignature: "A saved signature was made by an incompatible version. Save it again."
        case .unsupportedSampleRate, .transformUnavailable: "The audio couldn't be analyzed."
        }
    }
}

// MARK: - Font Catalog

/// Installed fonts offered for karaoke. A custom font already in the config stays selectable.
enum KaraokeFontCatalog {
    static let japanese = [
        "Hiragino Sans", "Hiragino Kaku Gothic ProN", "Hiragino Maru Gothic ProN", "Hiragino Mincho ProN",
        "YuGothic", "YuMincho", "Klee", "Tsukushi A Round Gothic", "Toppan Bunkyu Gothic", "BIZ UDPGothic", "Osaka",
    ]
    static let latin = [
        "Arial", "Helvetica Neue", "Avenir Next", "Futura", "Gill Sans", "Trebuchet MS", "Verdana", "Georgia",
    ]
    static let installed = Set(NSFontManager.shared.availableFontFamilies)

    static func options(_ candidates: [String], current: String) -> [String] {
        var list = candidates.filter(installed.contains)
        if !current.isEmpty, !list.contains(current) { list.insert(current, at: 0) }
        return list
    }
}

// MARK: - Line Row

private struct KaraokeLineRow: View {
    @Environment(\.appearsActive) private var appearsActive

    let line: KaraokeLine
    let isSelected: Bool
    let hasVideo: Bool
    let showsFitToVocals: Bool
    let canFitToVocals: Bool
    let isTimingLocked: Bool
    let isBusy: Bool
    let reviewFlag: KaraokeTimingReviewFlag<Int>?
    let retryAvailability: KaraokeTimingRetryAvailability
    let focus: FocusState<KaraokeField?>.Binding
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onRetry: (KaraokeTimingRetryOverride) -> Void
    let onExpandBounds: () -> Void
    let onAlignFromHere: () -> Void
    let onFitToVocals: () -> Void
    let onCommitLane: (String?) -> Void
    let onCommitTranslation: (String) -> Void
    let onCommitStart: (Int) -> Void
    let onCommitEnd: (Int) -> Void
    let onNudge: (Int) -> Void
    let onCommitRomaji: (Int, String) -> Void
    let onCommitReading: (Int, String) -> Void
    let onCommitDuration: (Int, Int) -> Void

    @State private var showSyllables = false

    private var timedSyllables: [Int] {
        line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let highlighted = isSelected && appearsActive

        VStack(alignment: .leading, spacing: Space.sm) {
            header

            VStack(alignment: .leading, spacing: Space.xs) {
                Text(line.japanese)
                    .font(.title3)
                    .textSelection(.enabled)
                if !line.rubySpans.isEmpty {
                    rubyChips
                }
                Text(line.romaji)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            timingRow

            if isSelected, !timedSyllables.isEmpty { KaraokeDocumentLineStrip(line: line) }

            KaraokeCommitField(
                label: "Translation",
                value: line.translation,
                prompt: "English translation (optional)",
                help: "Edit this line's English translation and press Return (⌘Z to undo)",
                focus: focus,
                field: .translation(line.index),
                onCommit: onCommitTranslation
            )

            if isSelected, !timedSyllables.isEmpty {
                FullRowDisclosure(
                    "Syllables (\(timedSyllables.count))",
                    help: "Edit each syllable's Romaji and karaoke duration",
                    isExpanded: $showSyllables
                ) {
                    syllableGrid
                }
            }
        }
        .padding(Space.md)
        .background(highlighted ? Palette.accentSoft : Surface.card, in: shape)
        .overlay(shape.strokeBorder(highlighted ? Palette.accent : Surface.hairline, lineWidth: 1))
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Karaoke line \(line.index + 1): \(line.japanese)")
    }

    private var header: some View {
        HStack(spacing: Space.sm) {
            Text("#\(String(format: "%02d", line.index + 1))")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            StatusBadge(title: "Lyric \(line.sourceIndex + 1)", symbol: "scissors", tone: .info)
                .help("Lyric line \(line.sourceIndex + 1) of your pasted lyrics, included in the song cut")
            StatusBadge(
                title: line.timingSource.title,
                symbol: line.timingSource == .aligned
                    ? "checkmark.circle.fill"
                    : ((line.timingSource == .estimated || line.timingSource == .provided) ? "exclamationmark.triangle" : "waveform"),
                tone: line.timingSource == .aligned
                    ? .ready
                    : ((line.timingSource == .estimated || line.timingSource == .provided) ? .warning : .neutral)
            )
            .help(line.timingSource == .aligned
                ? "Syllables were aligned to the singing voice by the forced aligner."
                : (line.timingSource == .estimated || line.timingSource == .provided)
                    ? "Syllable durations are estimated uniformly. Click Auto-Time Syllables with a forced aligner installed for true per-syllable timing."
                    : "Line timing source")
            if let score = line.anchorScore {
                Text("Anchor \(Int((score * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("How closely the transcript anchor matched this lyric line")
            }
            if let flag = reviewFlag {
                if flag.isOverlapping {
                    StatusBadge(title: "Overlap", symbol: "rectangle.on.rectangle.angled", tone: .warning)
                        .help("Overlaps another line in this song. When two singers sing at once, give each line its own Lane")
                }
                if let diag = flag.diagnostic, diag.isSuspect {
                    StatusBadge(title: "Suspect", symbol: "exclamationmark.circle.fill", tone: .warning)
                        .help(diag.detail)
                }
            }
            if let lane = line.vocalLane {
                StatusBadge(title: lane, symbol: "music.mic", tone: .neutral)
                    .help("The Lane of this line. It may overlap a line of another singer")
            }
            Spacer(minLength: Space.sm)
            laneMenu
            Menu {
                KaraokeRetryTimingMenuItems(
                    availability: retryAvailability,
                    retryLabel: "Retry Line",
                    isDisabled: isTimingLocked || isBusy,
                    onRetry: onRetry
                )
                Divider()
                if reviewFlag?.diagnostic?.hasBoundaryShift == true {
                    Button("Expand Bounds & Retry", systemImage: "arrow.left.and.right", action: onExpandBounds)
                        .help("Use up to 350 ms of free space on each side and retry this line")
                }
                Button("Align from Here", systemImage: "forward.end", action: onAlignFromHere)
                    .help("Time this line and the unlocked lines that follow")
            } label: {
                Label("Retry Timing", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.medium))
            }
            .menuStyle(.borderlessButton)
            .controlSize(.small)
            .fixedSize()
            .disabled(isTimingLocked || isBusy)
            .help(isTimingLocked
                ? "Timing is locked for this line in Sub Review"
                : "Retry Timing: re-align this line with the active aligner, alternate aligner, isolated vocals, or raw mix")
            Button(action: onPreview) {
                Label("Preview", systemImage: "play.fill")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!hasVideo)
            .help(hasVideo ? "Play this line with 1.5 s pre-roll" : "Attach a video to preview karaoke on video")
        }
    }

    /// 22e (S-197): the lanes of the menu. One from a file that is not among them is added.
    private static let lanes = ["Vocalist A", "Vocalist B", "Harmony"]

    private var laneMenu: some View {
        Menu("Lane", systemImage: "person.2") {
            Picker("Lane", selection: Binding(get: { line.vocalLane }, set: { onCommitLane($0) })) {
                Text("Single Lane").tag(String?.none)
                ForEach(Self.lanes + [line.vocalLane].compactMap(\.self).filter { !Self.lanes.contains($0) }, id: \.self) { lane in
                    Text(lane).tag(Optional(lane))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .labelStyle(.iconOnly)
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .disabled(isBusy)
        .help("Lane: who sings this line. Lines of two singers may overlap, are aligned on their own and get a row each on the video (undo with ⌘Z)")
        .accessibilityValue(line.vocalLane ?? "Single Lane")
    }

    private var rubyChips: some View {
        HStack(spacing: Space.xs) {
            ForEach(Array(line.rubySpans.enumerated()), id: \.offset) { _, span in
                Text("\(span.base) → \(span.reading) · \(span.kind.title)")
                    .font(.caption)
                    .foregroundStyle(span.kind == .ateji ? Palette.accentText : .secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(Surface.logBackground, in: Capsule())
                    .help(span.kind == .ateji
                        ? "Ateji: the lyric reads \(span.base) as \(span.reading)"
                        : "\(span.kind.title) reading for \(span.base)")
            }
        }
    }

    private var timingRow: some View {
        HStack(spacing: Space.sm) {
            KaraokeTimestampField(label: "Line Start", milliseconds: line.startMs, focus: focus, field: .lineStart(line.index), onCommit: onCommitStart)
            Text("→")
                .font(.caption)
                .foregroundStyle(.secondary)
            KaraokeTimestampField(label: "Line End", milliseconds: line.endMs, focus: focus, field: .lineEnd(line.index), onCommit: onCommitEnd)
            Text("\(max(0, line.endMs - line.startMs)) ms")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if line.effectiveLeadCs > 0 {
                Text("lead \(line.effectiveLeadCs * 10) ms")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Silence before the first syllable inside this cue")
            }
            Spacer(minLength: Space.sm)
            if showsFitToVocals {
                Button("Fit Line to Vocals", systemImage: "arrow.right.and.line.vertical.and.arrow.left") {
                    onFitToVocals()
                }
                .controlSize(.small)
                .fixedSize()
                .disabled(!canFitToVocals || isTimingLocked || isBusy)
                .help(
                    isTimingLocked
                        ? "Timing is locked for this line in Sub Review"
                        : canFitToVocals
                            ? "Move this line's start and end to its sung part (undo with ⌘Z)"
                            : "This line already matches its sung part"
                )
            }
            Button("−50 ms") { onNudge(-50) }
                .controlSize(.small)
                .help("Move this line 50 ms earlier")
            Button("+50 ms") { onNudge(50) }
                .controlSize(.small)
                .help("Move this line 50 ms later")
        }
    }

    private var syllableGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Space.sm)], alignment: .leading, spacing: Space.sm) {
            ForEach(timedSyllables, id: \.self) { k in
                let syllable = line.syllables[k]
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.xs) {
                        Text(syllable.text)
                            .font(.body)
                            .lineLimit(1)
                            .help(syllable.text)
                        if syllable.rubyIndex != nil {
                            Image(systemName: "textformat.superscript")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help("Reading of a ruby base")
                                .accessibilityLabel("Ruby reading")
                        }
                        Spacer(minLength: 0)
                        KaraokeSungReadingButton(syllable: syllable) { onCommitReading(k, $0) }
                    }
                    KaraokeCommitField(
                        label: "Romaji",
                        value: syllable.romaji,
                        prompt: "romaji",
                        help: "Edit this syllable's ASCII Modified Hepburn Romaji and press Return",
                        focus: focus,
                        field: .syllableRomaji(line.index, k),
                        onCommit: { onCommitRomaji(k, $0) }
                    )
                    .font(.callout.monospaced())
                    KaraokeCommitField(
                        label: "Duration",
                        value: String(syllable.durationCs),
                        prompt: "cs",
                        help: "Karaoke duration in centiseconds. The next syllable gives or takes the difference.",
                        focus: focus,
                        field: .syllableDuration(line.index, k),
                        onCommit: { text in
                            if let cs = Int(text.trimmingCharacters(in: .whitespaces)) { onCommitDuration(k, cs) }
                        }
                    )
                    .font(.caption.monospacedDigit())
                }
                .padding(Space.sm)
                .background(Surface.logBackground, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
        }
    }
}

/// Reads the page on its own, so the other rows are left alone.
private struct KaraokeDocumentLineStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let line: KaraokeLine

    var body: some View { KaraokeTimingStrip(line: model.studioLine(line, undoManager: undoManager)) }
}

// MARK: - Commit Fields

/// Text field that commits on Return or when focus leaves, so each edit is one undo step.
private struct KaraokeCommitField: View {
    let label: String
    let value: String
    let prompt: String
    let help: String
    let focus: FocusState<KaraokeField?>.Binding
    let field: KaraokeField
    let onCommit: (String) -> Void

    @State private var draft: String?

    var body: some View {
        TextField(label, text: Binding { draft ?? value } set: { draft = $0 }, prompt: Text(prompt))
            .textFieldStyle(.roundedBorder)
            .focused(focus, equals: field)
            .accessibilityLabel(label)
            .help(help)
            .onDisappear(perform: commit)
            .onChange(of: value) {
                if focus.wrappedValue != field { draft = nil }
            }
            .onChange(of: focus.wrappedValue) { previous, current in
                if previous == field, current != field { commit() }
            }
            .onSubmit(commit)
    }

    private func commit() {
        guard let draft else { return }
        self.draft = nil
        if draft != value { onCommit(draft) }
    }
}

/// `MM:SS.mmm` or `HH:MM:SS.mmm` field that commits a parsed millisecond value on Return.
private struct KaraokeTimestampField: View {
    let label: String
    let milliseconds: Int
    let focus: FocusState<KaraokeField?>.Binding
    let field: KaraokeField
    let onCommit: (Int) -> Void

    @State private var draft: String?

    var body: some View {
        TextField(label, text: Binding { draft ?? ChapterMetadataEngine.formatTimestampMs(milliseconds) } set: { draft = $0 })
            .textFieldStyle(.roundedBorder)
            .focused(focus, equals: field)
            .controlSize(.small)
            .font(.caption.monospacedDigit())
            .frame(width: 96)
            .accessibilityLabel(label)
            .help("Edit \(label.lowercased()) (MM:SS.mmm or HH:MM:SS.mmm) and press Return")
            .onDisappear(perform: commit)
            .onChange(of: milliseconds) { draft = nil }
            .onChange(of: focus.wrappedValue) { previous, current in
                if previous == field, current != field { commit() }
            }
            .onSubmit(commit)
    }

    private func commit() {
        guard let draft else { return }
        self.draft = nil
        guard let parsed = ChapterMetadataEngine.parseTimestampMs(draft) else { return }
        let clamped = max(0, parsed)
        if clamped != milliseconds { onCommit(clamped) }
    }
}

import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 21m (S-177) Unified Songs Section in Presets & Glossary

/// Consolidates `SeasonThemeTemplate`, `SeasonSongMarks`, `ThemeLyrics`, `AcousticThemeSignature`,
/// OP/ED `.ass` chapter automation templates, saved karaoke bundles, and episode Song Blocks
/// directly under `ShowSeries` + `ThemeSlot` inside Presets & Glossary.
struct PresetSongsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(sort: \ExtractionJob.createdAt, order: .reverse) private var allJobs: [ExtractionJob]

    let preset: ShowPreset

    @State private var catalog = ShowSongCatalog.Result()
    @State private var hasLoadedAsync = false
    @State private var showLegacyPrompt = false

    private struct ReloadKey: Equatable {
        let presetUID: UUID
        let seriesJSON: String?
        let marksJSON: String?
        let openingPath: String?
        let endingPath: String?
        let perSlotJSON: String?
        let revision: UInt64
        let songShelfRevision: Int
        let seasonRevision: UInt64
        let jobCount: Int
    }

    private var presetJobs: [ExtractionJob] {
        allJobs.filter { $0.presetUID == preset.uid || ($0.presetUID == nil && $0.presetName == preset.name) }
    }

    private var effectiveCatalog: ShowSongCatalog.Result {
        hasLoadedAsync ? catalog : model.showSongCatalogSync(for: preset, legacySignatures: [], episodeSongBlocks: [])
    }

    private var hasUnconsolidatedLegacy: Bool {
        effectiveCatalog.songs.contains { song in
            (song.template == nil && !song.legacyMarks.isEmpty)
                || song.audioSignatureIsLegacy
                || (song.karaokeBundle == nil && !song.episodeSongBlocks.isEmpty)
        }
    }

    var body: some View {
        let current = effectiveCatalog
        let series = preset.series
        let reloadKey = ReloadKey(
            presetUID: preset.uid,
            seriesJSON: preset.seriesJSON,
            marksJSON: preset.seasonSongMarksJSON,
            openingPath: preset.openingTemplateASSPath,
            endingPath: preset.endingTemplateASSPath,
            perSlotJSON: preset.songTemplateASSPathsJSON,
            revision: model.subReviewTools.showSongs.revision,
            songShelfRevision: model.subReviewTools.songs.revision,
            seasonRevision: model.seasonMemoryRevision,
            jobCount: presetJobs.count
        )

        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Songs", systemImage: "music.note.list")
                        .font(.headline)
                    InfoPopoverButton(
                        title: "Songs",
                        message: "One place for every opening and ending of this show: title, episode range, Japanese/Romaji/English lyrics, timed song lines, saved karaoke timing and effects, Song Blocks, audio signatures, and 0:00-anchored .ass chapter templates.\n\nUse Save to Songs from Karaoke or Sub Review to store an episode's OP or ED, and Fix OP/ED to repair another episode in one ⌘Z step."
                    )
                    Spacer(minLength: Space.sm)
                    if hasUnconsolidatedLegacy {
                        Button("Consolidate Legacy", systemImage: "arrow.triangle.merge") {
                            Task {
                                _ = await model.consolidateLegacySongs(for: preset.uid, undoManager: undoManager)
                            }
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .help("Copy surfaced legacy marks, audio signatures, and Song Blocks into this show's Songs library (undo with ⌘Z)")
                    }
                    Menu("Add Song", systemImage: "plus") {
                        ForEach([SongSection.op, .ed], id: \.self) { section in
                            let nextNum = (series.slotNumbers(section).last ?? 0) + 1
                            let slot = ThemeSlot(section, nextNum)
                            Button("Add \(slot.title)") {
                                model.savePresetDrafts()
                                var updated = preset.series
                                updated.themes.setLyrics(ThemeLyrics(), for: slot)
                                model.updatePresetSeries(updated, for: preset.uid, actionName: "Add \(slot.title)", undoManager: undoManager)
                                model.expandedLyricsSlot = slot
                            }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Add OP or ED song slot")
                }

                ForEach(current.songs) { song in
                    Divider()
                    PresetSongRow(
                        preset: preset,
                        song: song,
                        jobs: presetJobs
                    )
                }

                if !current.unmatchedSignatures.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Other Audio Signatures")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        WrappingRow(spacing: Space.xs) {
                            ForEach(current.unmatchedSignatures, id: \.self) { sig in
                                StatusBadge(
                                    title: "\(sig.label) · \(sig.durationMs / 1_000) s",
                                    symbol: "waveform",
                                    tone: .neutral
                                )
                                .help("\(sig.label): \(sig.frameCount) frames, \(sig.durationMs / 1_000) s")
                            }
                        }
                    }
                }

                Divider()
                WrappingRow(spacing: Space.md) {
                    Toggle(
                        "Auto-Apply Season OP/ED",
                        isOn: Binding(
                            get: { preset.series.appliesThemes },
                            set: { enabled in
                                model.setShowAutoApplySeasonThemes(enabled, for: preset.uid, undoManager: undoManager)
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .help("Master switch: automatically apply high-confidence Exact song matches after extraction. Turning this off disables automatic apply for all songs in this show, including per-song karaoke.")

                    Toggle(
                        "Skip OP / ED chapters during OCR",
                        isOn: Binding(
                            get: { preset.skipOPEDChaptersInOCR },
                            set: { enabled in
                                model.updatePresetOPEDAutomation(
                                    skipOPEDChaptersInOCR: enabled,
                                    openingTemplateASSPath: preset.openingTemplateASSPath,
                                    endingTemplateASSPath: preset.endingTemplateASSPath,
                                    for: preset.uid,
                                    undoManager: undoManager
                                )
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .help("Skip Stage 1 & Stage 2 OCR across detected MKV Opening and Ending chapters (45–150 s)")
                }
            }
        }
        .task(id: reloadKey) {
            let loaded = await model.loadShowSongCatalog(for: preset)
            guard !Task.isCancelled else { return }
            catalog = loaded
            hasLoadedAsync = true
        }
    }
}

private struct PresetSongRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset
    let song: ShowSong
    let jobs: [ExtractionJob]

    @State private var lyricsDraft: ThemeLyrics?
    @State private var titleDraft: String?
    @State private var episodesDraft: String?
    @State private var showLines = false

    private var metadataKey: PresetDrafts.Key {
        PresetDrafts.Key(presetUID: preset.uid, field: "song-meta-\(song.slot.title)")
    }

    var body: some View {
        let storedLyrics = song.lyrics
        let lyricsKey = PresetDrafts.Key.lyrics(song.slot, in: preset)
        let storedTitle = song.title == song.slot.title ? "" : song.title
        let storedEpisodes = EpisodeSpan.summary(song.episodes)

        DisclosureGroup(isExpanded: Binding(
            get: { model.expandedLyricsSlot == song.slot },
            set: { model.expandedLyricsSlot = $0 ? song.slot : nil }
        )) {
            VStack(alignment: .leading, spacing: Space.md) {
                actionRow
                metadataGrid(storedTitle: storedTitle, storedEpisodes: storedEpisodes)
                ReferenceLyricsEditor(lyrics: Binding(get: { lyricsDraft ?? storedLyrics }, set: { pasted in
                    lyricsDraft = pasted
                    model.holdThemeLyrics(pasted, for: song.slot, preset: preset, undoManager: undoManager)
                })) {
                    model.savePresetDraft(lyricsKey)
                    lyricsDraft = nil
                }
                if let template = song.effectiveTemplate {
                    savedLinesSection(template)
                }
                if let bundle = song.karaokeBundle, !bundle.isEmpty {
                    savedKaraokeSection(bundle)
                }
                applyAutomaticallyRow
                audioSignatureSection
                if !song.legacyMarks.isEmpty {
                    legacyMarksSection
                }
                if !song.episodeSongBlocks.isEmpty {
                    episodeSongBlocksSection
                }
                assTemplateRow
            }
            .padding(.top, Space.sm)
        } label: {
            headerLabel
        }
        .onChange(of: storedLyrics) { lyricsDraft = nil }
        .onChange(of: storedTitle) { titleDraft = nil }
        .onChange(of: storedEpisodes) { episodesDraft = nil }
    }

    // MARK: Header

    private var headerLabel: some View {
        HStack(spacing: Space.sm) {
            Text(song.slot.title)
                .font(.callout.bold())
                .foregroundStyle(song.slot.section.tone.foreground)
            if song.title != song.slot.title {
                Text(song.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help([song.title, song.artist, EpisodeSpan.summary(song.episodes)].compactMap { $0 }.joined(separator: " · "))
            } else {
                Text(song.slot.section == .op ? "Opening" : "Ending")
                    .foregroundStyle(.secondary)
            }
            let epText = EpisodeSpan.summary(song.episodes)
            if !epText.isEmpty {
                Text(epText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.xs)
            if song.hasTimedLines {
                StatusBadge(title: "\(song.lineCount) \(song.lineCount == 1 ? "line" : "lines")", symbol: "text.alignleft", tone: .neutral)
                    .fixedSize()
            }
            if song.hasSavedKaraoke {
                StatusBadge(title: "Karaoke", symbol: "music.mic", tone: .karaoke)
                    .fixedSize()
                    .help(song.karaokeBundle.map(ShowSongSaveDiff.karaokeSummary) ?? "Saved karaoke timing and effects")
            }
            if song.applyAutomatically && preset.series.appliesThemes {
                StatusBadge(title: "Auto", symbol: "bolt.fill", tone: .ready)
                    .fixedSize()
                    .help("Applies saved karaoke automatically on high-confidence Exact matches")
            }
            if song.hasAudioSignature {
                StatusBadge(
                    title: song.hasFineAudioAlignment ? "Audio · Exact" : "Audio Sig",
                    symbol: "waveform",
                    tone: .info
                )
                .fixedSize()
                .help(song.hasFineAudioAlignment
                    ? "Audio fingerprint with fine sub-frame alignment reference"
                    : "Coarse audio fingerprint (re-capture audio to add <= 10 ms fine alignment)")
            }
            if song.hasASSTemplate {
                StatusBadge(title: ".ass", symbol: "doc.text", tone: .ready)
                    .fixedSize()
                    .help("Chapter automation .ass template attached")
            }
        }
    }

    // MARK: Actions

    private var actionRow: some View {
        WrappingRow(spacing: Space.sm) {
            if jobs.count == 1, let onlyJob = jobs.first {
                Button("Fix OP/ED…", systemImage: "wand.and.stars") {
                    model.openFixOPED(for: onlyJob.uid, slot: song.slot, sourcePage: .presetsGlossary)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!song.hasTimedLines)
                .help(song.hasTimedLines
                    ? "Preview and fix \(song.slot.title) in \(onlyJob.title) in one ⌘Z step"
                    : "Save timed OP/ED lines from an episode first")
            } else {
                Menu {
                    ForEach(jobs, id: \.uid) { job in
                        Button(job.title) {
                            model.openFixOPED(for: job.uid, slot: song.slot, sourcePage: .presetsGlossary)
                        }
                    }
                } label: {
                    Label("Fix OP/ED…", systemImage: "wand.and.stars")
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
                .disabled(jobs.isEmpty || !song.hasTimedLines)
                .help(jobs.isEmpty
                    ? "Assign an episode to this Show Preset to run Fix OP/ED"
                    : song.hasTimedLines
                        ? "Choose an episode to preview and fix \(song.slot.title) in one ⌘Z step"
                        : "Save timed OP/ED lines from an episode first")
            }

            if !song.hasAudioSignature {
                addAudioControl(label: "Add Audio")
            }

            if song.hasSavedKaraoke {
                Button("Clear Saved Karaoke", systemImage: "trash", role: .destructive) {
                    model.clearShowSongKaraoke(for: song.slot, in: preset.uid, undoManager: undoManager)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("Remove saved karaoke timing and effects for \(song.slot.title). Lyrics and lines stay (undo with ⌘Z)")
            }
        }
    }

    // MARK: Metadata

    private func metadataGrid(storedTitle: String, storedEpisodes: String) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
            GridRow {
                Text("Title")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("Song title", text: Binding(
                    get: { titleDraft ?? storedTitle },
                    set: { titleDraft = $0 }
                ), prompt: Text(song.slot.title))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit { commitMetadata(storedTitle: storedTitle, storedEpisodes: storedEpisodes) }
                .help("Name of this opening or ending (Return to save)")
            }
            GridRow {
                Text("Episodes")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: Space.sm) {
                    TextField("Episode range", text: Binding(
                        get: { episodesDraft ?? storedEpisodes },
                        set: { episodesDraft = $0 }
                    ), prompt: Text("e.g. eps 1-13"))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(maxWidth: 200)
                    .onSubmit { commitMetadata(storedTitle: storedTitle, storedEpisodes: storedEpisodes) }
                    .help("Episodes using this song, such as 1-12 or 13-")

                    if titleDraft != nil || episodesDraft != nil {
                        Button("Save Details") {
                            commitMetadata(storedTitle: storedTitle, storedEpisodes: storedEpisodes)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private func commitMetadata(storedTitle: String, storedEpisodes: String) {
        guard titleDraft != nil || episodesDraft != nil else { return }
        let title = titleDraft ?? storedTitle
        let episodes = episodesDraft ?? storedEpisodes
        titleDraft = nil
        episodesDraft = nil
        model.updateShowSongMetadata(
            title: title,
            artist: song.artist,
            episodesText: episodes,
            for: song.slot,
            in: preset.uid,
            undoManager: undoManager
        )
    }

    // MARK: Saved Lines, Karaoke, Signatures, Legacy Marks, Song Blocks, ASS Templates

    private func savedLinesSection(_ template: SeasonThemeTemplate) -> some View {
        let karaokeCount = template.lines.count { $0.song.isKaraoke }
        let translationCount = template.lines.count - karaokeCount
        let duration = SeasonTranslationMemoryEngine.formatCompactTimestamp(template.durationMs)
        let title = "Saved Lines (\(template.lines.count) · \(duration) · from \(template.episodeLabel))"
        return FullRowDisclosure(title, help: "Relative offsets and cue tags stored for this song", isExpanded: $showLines) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(karaokeCount) sung · \(translationCount) translation")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(template.lines.prefix(24).enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                        Text("+\(ChapterMetadataEngine.formatTimestampMs(line.relativeStart))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 76, alignment: .leading)
                        Text(line.text)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(line.text)
                        Spacer(minLength: Space.xs)
                        if !line.song.isEmpty {
                            StatusBadge(
                                title: line.song.isKaraoke ? "Karaoke" : "Translation",
                                symbol: line.song.isKaraoke ? "music.mic" : "text.quote",
                                tone: line.song.isKaraoke ? .karaoke : .neutral
                            )
                            .fixedSize()
                        }
                    }
                }
                if template.lines.count > 24 {
                    Text("…and \(template.lines.count - 24) more lines")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, Space.xs)
        }
    }

    private func savedKaraokeSection(_ bundle: ShowSongKaraokeBundle) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Label("Saved Karaoke Bundle", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                if let source = bundle.sourceEpisodeTitle, !source.isEmpty {
                    Text("from \(source)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Text(ShowSongSaveDiff.karaokeSummary(bundle))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let leadCount = bundle.pageLines.count { ($0.line.leadCs ?? 0) > 0 }
                + bundle.cueTimings.count { $0.karaoke.leadCs > 0 }
            if leadCount > 0 || bundle.hasGuide || bundle.popOff != nil {
                WrappingRow(spacing: Space.xs) {
                    if leadCount > 0 {
                        StatusBadge(title: "\(leadCount) lead-in \(leadCount == 1 ? "offset" : "offsets")", symbol: "clock", tone: .neutral)
                    }
                    if bundle.hasGuide {
                        StatusBadge(title: "Bouncing Guide", symbol: "circle.fill", tone: .karaoke)
                    }
                    if let popOff = bundle.popOff {
                        let modeLabel = popOff.structure == .detachOnly ? "Letters Leave" : "Copy Leaves"
                        StatusBadge(title: "Pop-Off · \(modeLabel)", symbol: "wind", tone: .info)
                    }
                }
            }
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.logBackground, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private var activeEpisodeForAudio: ExtractionJob? {
        if let selected = model.selectedJobUID, let job = model.fetchJob(uid: selected) {
            return job
        }
        return jobs.first
    }

    private var applyAutomaticallyRow: some View {
        let masterOn = preset.series.appliesThemes
        return VStack(alignment: .leading, spacing: 2) { // grid: ok tight toggle/caption stack
            HStack(spacing: Space.sm) {
                Toggle(
                    "Apply Automatically",
                    isOn: Binding(
                        get: { song.applyAutomatically },
                        set: { enabled in
                            model.setShowSongApplyAutomatically(enabled, for: song.slot, in: preset.uid, undoManager: undoManager)
                        }
                    )
                )
                .toggleStyle(.checkbox)
                .help("When on (and Auto-Apply Season OP/ED is on), high-confidence Exact audio matches automatically apply this song's saved karaoke timing, effects, and Song Block. When off, the post-apply banner offers a one-click Add Karaoke button instead.")
                Spacer(minLength: 0)
            }
            Text(applyAutomaticallyCaption(masterOn: masterOn))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func applyAutomaticallyCaption(masterOn: Bool) -> String {
        if !masterOn {
            return "Master Auto-Apply Season OP/ED is off — this per-song karaoke switch does nothing until you turn it on."
        }
        if !song.hasSavedKaraoke {
            return "Saves this song's preference; once karaoke is saved, high-confidence Exact matches will apply it automatically."
        }
        if song.applyAutomatically {
            return "Applies saved syllable timings, animations, and Song Block automatically on high-confidence Exact matches."
        }
        return "Off by default — after auto-applying lyrics, the banner offers a one-click Add Karaoke button."
    }

    @ViewBuilder
    private var audioSignatureSection: some View {
        if let signature = song.audioSignature {
            HStack(spacing: Space.sm) {
                Label("Audio Signature", systemImage: "waveform")
                    .font(.caption.weight(.semibold))
                Text("\(signature.label) · \(signature.durationMs / 1_000) s · \(signature.frameCount) frames")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                StatusBadge(
                    title: song.hasFineAudioAlignment ? "Exact Ref" : "Coarse Only",
                    symbol: song.hasFineAudioAlignment ? "checkmark.seal" : "exclamationmark.circle",
                    tone: song.hasFineAudioAlignment ? .ready : .warning
                )
                .fixedSize()
                if song.audioSignatureIsLegacy {
                    StatusBadge(title: "Legacy", symbol: "tray.full", tone: .neutral)
                        .help("Surfaced from saved theme signatures")
                }
                Spacer(minLength: Space.xs)
                if !song.hasFineAudioAlignment {
                    addAudioControl(label: "Capture Fine Audio")
                }
            }
        } else {
            HStack(spacing: Space.sm) {
                Label("Audio Signature", systemImage: "waveform.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("None — add audio to recognize \(song.slot.title) automatically across episodes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: Space.xs)
                addAudioControl(label: "Add Audio")
            }
        }
    }

    @ViewBuilder
    private func addAudioControl(label: String) -> some View {
        let activeJob = activeEpisodeForAudio
        let otherJobs = jobs.filter { $0.uid != activeJob?.uid }
        Menu {
            if let activeJob {
                Button("From Active Episode (\(activeJob.title))") {
                    Task {
                        _ = await model.addAudioSignatureFromEpisode(
                            jobUID: activeJob.uid,
                            for: song.slot,
                            in: preset.uid,
                            undoManager: undoManager
                        )
                    }
                }
            }
            if !otherJobs.isEmpty {
                Menu("From Show Episode") {
                    ForEach(otherJobs, id: \.uid) { ep in
                        Button(ep.title) {
                            Task {
                                _ = await model.addAudioSignatureFromEpisode(
                                    jobUID: ep.uid,
                                    for: song.slot,
                                    in: preset.uid,
                                    undoManager: undoManager
                                )
                            }
                        }
                    }
                }
            }
            Divider()
            Button("From Media or Audio File…") {
                if let url = pickAudioOrMediaFile() {
                    Task {
                        _ = await model.addAudioSignatureFromFile(
                            url,
                            for: song.slot,
                            in: preset.uid,
                            undoManager: undoManager
                        )
                    }
                }
            }
        } label: {
            Label(label, systemImage: "waveform.badge.plus")
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .fixedSize()
        .help("Capture \(song.slot.title)'s audio signature (coarse + fine <= 10 ms reference) from an episode or audio/media file")
    }

    private func pickAudioOrMediaFile() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose Audio or Media File for \(song.slot.title)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.audio, .movie, .mpeg4Movie, .quickTimeMovie, .wav, .mp3, .mpeg4Audio]
        for ext in ["mkv", "flac", "ogg", "opus", "m4a", "aac", "webm", "ts"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        panel.allowedContentTypes = types
        return panel.runModal() == .OK ? panel.url : nil
    }

    private var legacyMarksSection: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Season OP/ED Marks")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(song.legacyMarks) { mark in
                HStack(spacing: Space.sm) {
                    StatusBadge(
                        title: "\(mark.kind.shortTitle) \(SeasonSongCopy.range(mark))",
                        symbol: "bookmark",
                        tone: mark.kind == .opening ? .opening : .ending
                    )
                    Text("\(mark.episodeTitle) · \(mark.lines.count) \(mark.lines.count == 1 ? "line" : "lines")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var episodeSongBlocksSection: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Episode Song Blocks")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(song.episodeSongBlocks) { ref in
                HStack(spacing: Space.sm) {
                    StatusBadge(title: ref.blockName, symbol: "music.quarternote.3", tone: .karaoke)
                    Text("\(ref.episodeTitle) · \(ref.lineCount) lines · \(ref.fxRowCount) fx")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: Space.xs)
                    Button("Save to Songs…") {
                        model.openSaveToSongs(source: .songBlock(ref.blockID), jobUID: ref.episodeID, preferredSection: song.slot.section)
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Save \(ref.blockName) from \(ref.episodeTitle) into \(song.slot.title)")
                }
            }
        }
    }

    private var assTemplateRow: some View {
        let trimmed = song.assTemplatePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(spacing: Space.sm) {
            VStack(alignment: .leading, spacing: 2) { // grid: ok tight label/path stack
                Text("Chapter Automation .ass Template (0:00-anchored)")
                    .font(.caption.weight(.medium))
                SongTemplateFileStatus(trimmed: trimmed, label: "\(song.slot.title) .ass template")
            }
            Spacer(minLength: Space.sm)
            Button("Choose…") {
                if let path = pickASSTemplateFile() {
                    model.updateShowSongTemplateASSPath(path, for: song.slot, in: preset.uid, undoManager: undoManager)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Choose a 0:00-anchored .ass template injected at this song's chapter on export")
            if !trimmed.isEmpty {
                Button("Clear") {
                    model.updateShowSongTemplateASSPath(nil, for: song.slot, in: preset.uid, undoManager: undoManager)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Remove this .ass template attachment")
            }
        }
    }

    private func pickASSTemplateFile() -> String? {
        let panel = NSOpenPanel()
        panel.title = "Choose \(song.slot.title) .ass Template"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "ass") ?? .plainText,
            UTType(filenameExtension: "ssa") ?? .plainText,
        ]
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

private struct SongTemplateFileStatus: View {
    let trimmed: String
    let label: String
    @State private var exists = true

    var body: some View {
        let filename = trimmed.isEmpty ? "None selected" : URL(fileURLWithPath: trimmed).lastPathComponent
        HStack(spacing: Space.xs) {
            Text(filename)
                .font(.caption.monospaced())
                .foregroundStyle(trimmed.isEmpty ? .secondary : (exists ? .primary : Surface.warning))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(trimmed.isEmpty ? label : trimmed)
            if !trimmed.isEmpty && !exists {
                Text("(missing)")
                    .font(.caption2)
                    .foregroundStyle(Surface.warning)
            }
        }
        .task(id: trimmed) {
            exists = true
            guard !trimmed.isEmpty else { return }
            let path = trimmed
            let found = await BackgroundIO.run { FileManager.default.fileExists(atPath: path) }
            if !Task.isCancelled { exists = found }
        }
    }
}

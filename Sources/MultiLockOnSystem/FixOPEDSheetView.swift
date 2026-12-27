import MultiLockOnSystemKit
import SwiftUI

// MARK: - 21m (S-177) Fix OP/ED Preview & Apply Sheet

/// Previews and applies a saved show song to an episode:
/// - Matches by lyrics first, then by chapter (audio matching arrives in `21n`).
/// - Lists lines to correct, add, remove, and leave untouched (locked lines, signs, dialogue, already matching).
/// - Lets you adjust the song start offset live inside the preview before applying.
/// - Separate **With Karaoke** checkbox, OFF by default.
/// - Applies everything in one atomic `⌘Z` step; async preview work routes through `ActivityCenter`.
struct FixOPEDSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let request: FixOPEDSheetRequest
    let undoManager: UndoManager?

    @State private var songs: [ShowSong] = []
    @State private var selectedSlot: ThemeSlot?
    @State private var startOffsetMs: Int = 0
    @State private var customStartMs: Int? = nil
    /// Strictly OFF by default (Requirement 4).
    @State private var includeKaraoke: Bool = false
    @State private var preview: ShowSongFixPreview?
    @State private var isLoading: Bool = true
    @State private var offsetText: String = "0"
    @State private var cachedEpisodeIndex: AcousticEpisodeIndex?
    @State private var cachedAudioMatches: [ThemeSlot: ShowSongAudioMatch] = [:]
    @State private var resolvedAudioSlots: Set<ThemeSlot> = []

    private struct PreviewKey: Equatable {
        let slot: ThemeSlot?
        let startOffsetMs: Int
        let customStartMs: Int?
        let includeKaraoke: Bool
        let songsCount: Int
    }

    private var targetJob: ExtractionJob? {
        model.fetchJob(uid: request.jobUID)
    }

    private var selectedSong: ShowSong? {
        songs.first { $0.slot == selectedSlot } ?? songs.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            header
            if songs.isEmpty && !isLoading {
                ContentUnavailableView(
                    "No Saved Songs",
                    systemImage: "music.note.list",
                    description: Text("Save an episode's OP or ED to Songs first, then run Fix OP/ED on another episode.")
                )
            } else {
                controlsCard
                previewBody
            }
            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("fix-oped-sheet")
        .task(id: request.id) {
            await loadSongs()
        }
        .task(id: PreviewKey(
            slot: selectedSlot,
            startOffsetMs: startOffsetMs,
            customStartMs: customStartMs,
            includeKaraoke: includeKaraoke,
            songsCount: songs.count
        )) {
            await recomputePreview()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Space.sm) {
            Label("Fix OP/ED", systemImage: "wand.and.stars")
                .font(.headline)
            Spacer(minLength: Space.sm)
            if let job = targetJob {
                Text(job.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            InfoPopoverButton(
                title: "Fix OP/ED",
                message: "Matches the song by audio first (targeting <= 10 ms fine alignment), then by lyrics, then by the episode's OP/ED chapter. Shortened or extended versions match in sections and list any omitted sections clearly.\n\nLocked lines (text or timing), signs, and dialogue overlapping the song are never modified. Turn on With Karaoke to also carry saved syllable timings, animations, and Song Blocks snapped cleanly to centiseconds. Everything applies in one ⌘Z step."
            )
        }
        .gridProbe("fix-oped-header", area: "fix-oped-sheet")
    }

    // MARK: Controls

    private var controlsCard: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let song = selectedSong
        let canUseKaraoke = song?.hasSavedKaraoke == true

        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                AdaptiveOptionPicker(
                    "Song",
                    options: songs.map(\.slot),
                    selection: Binding(
                        get: { selectedSlot ?? songs.first?.slot ?? ThemeSlot(.op, 1) },
                        set: { next in
                            selectedSlot = next
                            startOffsetMs = 0
                            offsetText = "0"
                            customStartMs = nil
                            if songs.first(where: { $0.slot == next })?.hasSavedKaraoke != true {
                                includeKaraoke = false
                            }
                        }
                    ),
                    help: "Choose which show song to match and apply"
                ) { slot in
                    if let match = songs.first(where: { $0.slot == slot }) {
                        let suffix = match.title != slot.title ? " — \(match.title)" : ""
                        return "\(slot.title)\(suffix)"
                    }
                    return slot.title
                }
                .labelsHidden()
                .fixedSize()

                if let preview {
                    matchBadge(preview.matchBasis)
                }
                Spacer(minLength: 0)
            }

            // Song start & live offset controls right inside the preview.
            WrappingRow(spacing: Space.sm) {
                Text("Song Start")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(ChapterMetadataEngine.formatTimestampMs(preview?.effectiveStartMs ?? 0))
                    .font(.callout.monospacedDigit().weight(.medium))
                    .accessibilityLabel("Effective song start")

                HStack(spacing: Space.xs) {
                    Text("Offset")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Start offset in milliseconds", text: $offsetText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 72)
                        .onSubmit {
                            if let parsed = Int(offsetText.trimmingCharacters(in: .whitespaces)) {
                                startOffsetMs = parsed
                            } else {
                                offsetText = "\(startOffsetMs)"
                            }
                        }
                    Text("ms")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Stepper("Adjust start offset", value: Binding(
                        get: { startOffsetMs },
                        set: { setOffset($0) }
                    ), step: 10)
                    .labelsHidden()
                }
                .help("Shift the song start earlier (negative) or later (positive) in milliseconds")

                Button("−100") { setOffset(startOffsetMs - 100) }
                    .controlSize(.small)
                    .help("Move song start 100 ms earlier")
                Button("+100") { setOffset(startOffsetMs + 100) }
                    .controlSize(.small)
                    .help("Move song start 100 ms later")

                if startOffsetMs != 0 || customStartMs != nil {
                    Button("Reset") {
                        customStartMs = nil
                        setOffset(0)
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderless)
                    .help("Return to the automatically matched song start")
                }

                if let selectedCue = model.selectedCueUID.flatMap({ model.fetchCue(uid: $0) }),
                   selectedCue.jobUID == request.jobUID {
                    Button("Selected Line") {
                        customStartMs = selectedCue.startMs
                        setOffset(0)
                    }
                    .controlSize(.small)
                    .help("Start the song at the selected Sub Review line")
                }
            }

            Divider()

            HStack(spacing: Space.sm) {
                Toggle("With Karaoke", isOn: $includeKaraoke)
                    .toggleStyle(.checkbox)
                    .disabled(!canUseKaraoke)
                    .help(canUseKaraoke
                        ? "Also apply saved syllable timings, lead-in offsets, style, animations, and Song Block snapped to centiseconds"
                        : "Save karaoke timing or a Song Block to this song first to enable With Karaoke")
                if canUseKaraoke, let bundle = song?.karaokeBundle {
                    Text(ShowSongSaveDiff.karaokeSummary(bundle))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text("No saved karaoke bundle on this song")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .gridProbe("fix-oped-controls", area: "fix-oped-sheet")
    }

    @ViewBuilder
    private func matchBadge(_ basis: ShowSongFixPreview.MatchBasis) -> some View {
        WrappingRow(spacing: Space.xs) {
            switch basis {
            case .audio(let confidence, let fineConfidence, let precision, let matchedSections, let totalSections, let isExtended):
                let pct = Int((confidence * 100).rounded())
                let fineNote = fineConfidence.map { " · fine \(Int(($0 * 100).rounded()))%" } ?? ""
                StatusBadge(
                    title: "Matched by Audio · \(pct)% · \(precision.label)",
                    symbol: precision == .exact ? "waveform.circle.fill" : "waveform.circle",
                    tone: precision == .exact ? .ready : .warning
                )
                .help(precision == .exact
                    ? "Matched by audio (\(pct)%\(fineNote)) with sample-level Exact fine alignment (<= 10 ms)."
                    : "Matched by audio (\(pct)%\(fineNote)), but fine alignment was low-confidence, ambiguous, or unavailable — using coarse Approximate timing. Check the start offset before applying.")

                if matchedSections < totalSections {
                    StatusBadge(
                        title: "\(matchedSections) of \(totalSections) sections",
                        symbol: "scissors",
                        tone: .warning
                    )
                    .help("Shortened or cut version detected — only lines in the matched sections will be placed.")
                }
                if isExtended {
                    StatusBadge(
                        title: "Extended",
                        symbol: "arrow.left.and.right",
                        tone: .info
                    )
                    .help("Extended version detected — sections are aligned independently around the inserted bridge.")
                }

            case .lyrics(let confidence, let matched, let isCertain):
                let pct = Int((confidence * 100).rounded())
                StatusBadge(
                    title: isCertain ? "Matched by Lyrics · \(pct)% · Approximate" : "Check Start · Lyrics (\(matched)) · Approximate",
                    symbol: isCertain ? "checkmark.circle" : "questionmark.circle",
                    tone: isCertain ? .info : .warning
                )
                .help(isCertain
                    ? "Matched by lyrics and line rhythm (\(matched) lines, \(pct)%). Timing precision is Approximate; add an audio signature in Songs for <= 10 ms Exact alignment."
                    : "Partial lyric match (\(matched) lines, \(pct)%) — check the song start offset before applying.")

            case .chapter(let title):
                StatusBadge(
                    title: title.isEmpty ? "Matched by Chapter · Approximate" : "Matched by Chapter · \(title) · Approximate",
                    symbol: "bookmark.circle",
                    tone: .info
                )
                .help("Audio and lyrics did not match, so Fix OP/ED fell back to the episode's OP/ED chapter (Approximate timing).")

            case .manual:
                StatusBadge(
                    title: "Manual Start · Approximate",
                    symbol: "exclamationmark.triangle",
                    tone: .warning
                )
                .help("Neither audio, lyrics, nor a chapter matched. Set the start offset or click Selected Line before applying.")
            }
        }
    }

    // MARK: Change Preview

    @ViewBuilder
    private var previewBody: some View {
        if isLoading && preview == nil {
            HStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text("Matching song and computing changes…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let preview {
            VStack(alignment: .leading, spacing: Space.sm) {
                summaryStrip(preview)

                if !preview.hasTimedTemplate {
                    Text("This song only has reference lyrics (no saved timed lines yet). Save a timed episode's OP/ED to Songs first, or use OP/ED Lyrics… for text-only lyric fixes.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.md) {
                            if !preview.omittedSections.isEmpty {
                                changeGroup("Omitted Sections (\(preview.omittedSections.count))", symbol: "scissors", tone: .warning) {
                                    ForEach(preview.omittedSections) { sec in
                                        omittedSectionRow(sec)
                                    }
                                }
                            }
                            if !preview.corrections.isEmpty {
                                changeGroup("Correct (\(preview.corrections.count))", symbol: "pencil.circle", tone: .warning) {
                                    ForEach(preview.corrections) { item in
                                        correctionRow(item)
                                    }
                                }
                            }
                            if !preview.additions.isEmpty {
                                changeGroup("Add (\(preview.additions.count))", symbol: "plus.circle", tone: .ready) {
                                    ForEach(preview.additions) { item in
                                        additionRow(item)
                                    }
                                }
                            }
                            if !preview.removals.isEmpty {
                                changeGroup("Remove Split Fragments (\(preview.removals.count))", symbol: "minus.circle", tone: .error) {
                                    ForEach(preview.removals) { item in
                                        removalRow(item)
                                    }
                                }
                            }
                            if preview.includeKaraoke, preview.shiftedSongBlock != nil || !preview.shiftedPageLines.isEmpty {
                                karaokeAssetsSection(preview)
                            }
                            if !preview.untouched.isEmpty {
                                changeGroup("Leave Untouched (\(preview.untouched.count))", symbol: "shield.checkmark", tone: .neutral) {
                                    ForEach(preview.untouched) { item in
                                        untouchedRow(item)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: LayoutMetric.sheetSeriesContentHeight)
                }
            }
            .gridProbe("fix-oped-preview", area: "fix-oped-sheet")
        }
    }

    private func summaryStrip(_ preview: ShowSongFixPreview) -> some View {
        WrappingRow(spacing: Space.xs) {
            StatusBadge(title: "\(preview.corrections.count) correct", symbol: "pencil", tone: preview.corrections.isEmpty ? .neutral : .warning)
            StatusBadge(title: "\(preview.additions.count) add", symbol: "plus", tone: preview.additions.isEmpty ? .neutral : .ready)
            StatusBadge(title: "\(preview.removals.count) remove", symbol: "minus", tone: preview.removals.isEmpty ? .neutral : .error)
            StatusBadge(title: "\(preview.untouched.count) untouched", symbol: "shield", tone: .neutral)
            if !preview.omittedSections.isEmpty {
                StatusBadge(
                    title: "\(preview.omittedSections.count) omitted \(preview.omittedSections.count == 1 ? "section" : "sections")",
                    symbol: "scissors",
                    tone: .warning
                )
            }
            if preview.includeKaraoke {
                StatusBadge(title: "With Karaoke (cs-snapped)", symbol: "music.mic", tone: .karaoke)
            }
        }
    }

    private func changeGroup<Content: View>(
        _ title: String,
        symbol: String,
        tone: StatusTone,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.xs) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tone.foreground)
            content()
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.logBackground, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func omittedSectionRow(_ sec: ShowSongFixPreview.OmittedSection) -> some View {
        VStack(alignment: .leading, spacing: 2) { // grid: ok tight section summary row
            HStack(spacing: Space.sm) {
                Text("Section \(sec.sectionIndex + 1) of \(sec.totalSections)")
                    .font(.caption.weight(.semibold))
                Text("\(ChapterMetadataEngine.formatTimestampMs(sec.startMs))–\(ChapterMetadataEngine.formatTimestampMs(sec.endMs))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: Space.xs)
                Text("\(sec.omittedLineCount) \(sec.omittedLineCount == 1 ? "line" : "lines") not placed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let first = sec.omittedLineTexts.first {
                let extra = sec.omittedLineTexts.count > 1 ? " (+\(sec.omittedLineTexts.count - 1) more)" : ""
                Text("\(first)\(extra)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private func correctionRow(_ item: ShowSongFixPreview.Correction) -> some View {
        VStack(alignment: .leading, spacing: 2) { // grid: ok tight before/after row
            HStack(spacing: Space.sm) {
                Text(ChapterMetadataEngine.formatTimestampMs(item.afterStartMs))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .leading)
                if item.beforeText != item.afterText {
                    Text(item.beforeText)
                        .font(.caption)
                        .strikethrough()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(item.afterText)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .help(item.afterText)
                Spacer(minLength: Space.xs)
                if item.appliesKaraoke {
                    StatusBadge(title: "Karaoke", symbol: "music.mic", tone: .karaoke)
                        .fixedSize()
                }
            }
        }
    }

    private func additionRow(_ item: ShowSongFixPreview.Addition) -> some View {
        HStack(spacing: Space.sm) {
            Text(ChapterMetadataEngine.formatTimestampMs(item.startMs))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(item.line.text)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .help(item.line.text)
            Spacer(minLength: Space.xs)
            if item.appliesKaraoke {
                StatusBadge(title: "Karaoke", symbol: "music.mic", tone: .karaoke)
                    .fixedSize()
            }
        }
    }

    private func removalRow(_ item: ShowSongFixPreview.Removal) -> some View {
        HStack(spacing: Space.sm) {
            Text(ChapterMetadataEngine.formatTimestampMs(item.startMs))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(item.text)
                .font(.caption)
                .strikethrough()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(item.text)
            Spacer(minLength: 0)
        }
    }

    private func untouchedRow(_ item: ShowSongFixPreview.Untouched) -> some View {
        HStack(spacing: Space.sm) {
            Text(ChapterMetadataEngine.formatTimestampMs(item.startMs))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(item.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(item.text)
            Spacer(minLength: Space.xs)
            untouchedBadge(item.reason)
                .fixedSize()
        }
    }

    @ViewBuilder
    private func untouchedBadge(_ reason: ShowSongFixPreview.UntouchedReason) -> some View {
        switch reason {
        case .locked(let flags):
            let label = flags.isTextLocked && flags.isTimingLocked ? "Locked"
                : flags.isTextLocked ? "Locked Text" : "Locked Timing"
            StatusBadge(title: label, symbol: "lock.fill", tone: .warning)
        case .sign:
            StatusBadge(title: "Sign", symbol: "signpost.right", tone: .sign)
        case .dialogue:
            StatusBadge(title: "Dialogue", symbol: "bubble.left", tone: .info)
        case .alreadyMatches:
            StatusBadge(title: "Already Matches", symbol: "checkmark", tone: .neutral)
        }
    }

    private func karaokeAssetsSection(_ preview: ShowSongFixPreview) -> some View {
        changeGroup("Karaoke to Carry", symbol: "sparkles", tone: .karaoke) {
            if let block = preview.shiftedSongBlock {
                Text("Song Block “\(block.name)” at \(ChapterMetadataEngine.formatTimestampMs(block.startMs)) (\(block.lines.count) lines, \(block.effects.count) fx rows)\(preview.songBlockReplacesExisting ? " · replaces existing" : "")")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !preview.shiftedPageLines.isEmpty {
                let leadCount = preview.shiftedPageLines.count { ($0.leadCs ?? 0) > 0 }
                Text("Karaoke Page: \(preview.shiftedPageLines.count) syllable-timed lines\(leadCount > 0 ? " (\(leadCount) with lead-in)" : "")")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: Space.sm) {
            if let preview, !preview.hasChanges, preview.hasTimedTemplate {
                Text("Everything is already up to date.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close and change nothing")
            Button(includeKaraoke ? "Apply Fix with Karaoke" : "Apply Fix") {
                apply()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(preview?.hasChanges != true)
            .help("Apply all previewed changes to this episode in one atomic ⌘Z step")
        }
        .gridProbe("fix-oped-footer", area: "fix-oped-sheet")
    }

    // MARK: Logic

    private func setOffset(_ newOffset: Int) {
        startOffsetMs = newOffset
        offsetText = "\(newOffset)"
    }

    private func loadSongs() async {
        isLoading = true
        defer { isLoading = false }
        guard let preset = model.fetchPresets().first(where: { $0.uid == request.presetUID }) else { return }
        let catalog = await model.loadShowSongCatalog(for: preset)
        guard !Task.isCancelled else { return }
        if let initialMatch = request.initialAudioMatch {
            cachedAudioMatches[initialMatch.slot] = initialMatch
            resolvedAudioSlots.insert(initialMatch.slot)
        }
        let usable = catalog.songs.filter { $0.hasTimedLines || $0.hasLyrics || $0.hasSavedKaraoke }
        songs = usable
        if let requested = request.initialSlot, usable.contains(where: { $0.slot == requested }) {
            selectedSlot = requested
        } else if let job = targetJob {
            let series = preset.series
            let opSlot = model.themeAssignment(.op, of: job, in: series).slot
            let edSlot = model.themeAssignment(.ed, of: job, in: series).slot
            selectedSlot = [opSlot, edSlot].compactMap { $0 }.first { slot in
                usable.contains { $0.slot == slot && $0.hasTimedLines }
            } ?? usable.first(where: \.hasTimedLines)?.slot ?? usable.first?.slot
        } else {
            selectedSlot = usable.first(where: \.hasTimedLines)?.slot ?? usable.first?.slot
        }
    }

    private func recomputePreview() async {
        guard let song = selectedSong else {
            preview = nil
            return
        }
        isLoading = true
        defer { isLoading = false }
        let alreadyResolved = resolvedAudioSlots.contains(song.slot)
        let result = await model.computeFixOPEDPreview(
            song: song,
            for: request.jobUID,
            startOffsetMs: startOffsetMs,
            customStartMs: customStartMs,
            includeKaraoke: includeKaraoke,
            precomputedAudioMatch: cachedAudioMatches[song.slot],
            episodeIndex: cachedEpisodeIndex,
            resolveAudio: !alreadyResolved,
            sourcePage: request.sourcePage
        )
        guard !Task.isCancelled else { return }
        if let result {
            if let index = result.episodeIndex {
                cachedEpisodeIndex = index
            }
            if !alreadyResolved {
                resolvedAudioSlots.insert(song.slot)
                if let audioMatch = result.preview.audioMatch {
                    cachedAudioMatches[song.slot] = audioMatch
                }
            }
            preview = result.preview
        } else {
            preview = nil
        }
    }

    private func apply() {
        guard let preview else { return }
        if model.applyFixOPED(preview, to: request.jobUID, presetUID: request.presetUID, undoManager: undoManager) {
            dismiss()
        }
    }
}

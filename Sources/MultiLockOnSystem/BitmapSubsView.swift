import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Dedicated `Bitmap Subs` (`⌘2`) workspace for Blu-ray PGS (`.sup`), VobSub (`.idx`/`.sub`),
/// DVD VOB+IFO / `VIDEO_TS`, and MKV/M2TS embedded bitmap subtitle ingestion.
struct BitmapSubsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(sort: [SortDescriptor(\ExtractionJob.queueOrder, order: .forward), SortDescriptor(\ExtractionJob.createdAt, order: .forward)]) private var allJobs: [ExtractionJob]
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]
    @Query(sort: \SubtitleCue.index, order: .forward) private var allCues: [SubtitleCue]

    @State private var isDropTargeted = false
    @State private var selectedPreviewCueUID: UUID? = nil

    private var bitmapJobs: [ExtractionJob] {
        allJobs.filter { $0.inputSourceKind.isBitmapSubtitle }
    }

    private var selectedJob: ExtractionJob? {
        if let uid = model.selectedJobUID, let match = bitmapJobs.first(where: { $0.uid == uid }) {
            return match
        }
        return bitmapJobs.first
    }

    private var activeCues: [SubtitleCue] {
        guard let job = selectedJob else { return [] }
        let jobCues = allCues.filter { $0.jobUID == job.uid }
        if job.forcedSubtitlesOnly {
            let forced = jobCues.filter(\.isForced)
            if !forced.isEmpty { return forced }
        }
        return jobCues
    }

    private var previewCue: SubtitleCue? {
        if let uid = selectedPreviewCueUID, let match = activeCues.first(where: { $0.uid == uid }) {
            return match
        }
        return activeCues.first
    }

    private var subtitleSummary: String {
        if bitmapJobs.isEmpty {
            return "No bitmap subtitle jobs"
        }
        let jobWord = bitmapJobs.count == 1 ? "job" : "jobs"
        return "\(bitmapJobs.count) bitmap \(jobWord) ready"
    }

    var body: some View {
        Group {
            if let job = selectedJob {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        sourceAndTrackHeaderCard(job: job)
                            .gridProbe("bitmap-header", area: "page")

                        bitmapCuePreviewCard(job: job)
                            .gridProbe("bitmap-preview", area: "page")

                        companionAudioAndPipelineCard(job: job)
                            .gridProbe("bitmap-pipeline", area: "page")
                    }
                    .padding(Space.margin)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .gridArea("page", scrolls: true)
                }
                .task(id: "\(job.uid.uuidString)-\(job.selectedSubtitleTrackIndex)") {
                    guard !Store.isOverridden,
                          (job.inputSourceKind == .pgsSup || job.inputSourceKind == .mkvEmbeddedBitmap),
                          model.nativeBitmapProbeByJobUID[job.uid] == nil
                    else { return }
                    model.probeNativeBitmapTrack(for: job.uid)
                }
            } else {
                VStack(alignment: .leading, spacing: Space.lg) {
                    ContentUnavailableView {
                        Label("No Bitmap Subtitle Sources", systemImage: SidebarItem.bitmapSubs.symbol)
                    } description: {
                        Text("Drop Blu-ray PGS (.sup), VobSub (.idx/.sub), DVD VOB+IFO, VIDEO_TS folders, or MKV/M2TS files with embedded PGS/VobSub tracks to decode exact bitmap cues directly without scanning video frames.")
                    } actions: {
                        Button("Add Bitmap Subs / Disc / MKV…") {
                            presentAddBitmapPanel()
                        }
                        .buttonStyle(.borderedProminent)
                        .help("Import .sup, .idx/.sub, .vob/.ifo, VIDEO_TS folders, or MKV/M2TS files with embedded bitmap subtitles")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("empty", area: "page")
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(Space.sm)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { items, _ in
            model.handleSmartDrop(urls: items, from: .bitmapSubs, undoManager: undoManager)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .sheet(
            isPresented: Binding(
                get: { model.dvdPickerJobUID != nil },
                set: { shown in
                    if !shown { model.dvdPickerJobUID = nil }
                }
            )
        ) {
            if let uid = model.dvdPickerJobUID,
               let targetJob = allJobs.first(where: { $0.uid == uid })
            {
                DVDTitlePickerSheet(job: targetJob)
                    .environment(model)
                    .sheetCanvas()
            }
        }
        .navigationTitle(SidebarItem.bitmapSubs.title)
        .navigationSubtitle(subtitleSummary)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                Button("Add Bitmap Subs…", systemImage: "plus") {
                    presentAddBitmapPanel()
                }
                .help("Import Blu-ray PGS (.sup), VobSub (.idx/.sub), DVD VOB+IFO, VIDEO_TS, or MKV/M2TS with embedded bitmap tracks")

                Button(
                    model.isExtracting ? "Stop" : "Decode & OCR",
                    systemImage: model.isExtracting ? "stop.fill" : "play.fill"
                ) {
                    if model.isExtracting {
                        model.stopExtraction()
                    } else if let job = selectedJob {
                        model.selectedJobUID = job.uid
                        model.startStage1Extraction(for: job.uid, forceRerun: false)
                    }
                }
                .disabled(selectedJob == nil && !model.isExtracting)
                .help(
                    model.isExtracting
                        ? "Stop active bitmap extraction (Command-Period)"
                        : "Decode bitmap PNGs directly and run Apple Vision OCR (Command-R)"
                )
            }
        }
    }

    private func clearSessionButton(for job: ExtractionJob) -> some View {
        let cues = allCues.filter { $0.jobUID == job.uid }
        let locked = cues.count { !$0.cueLocks.permits(structural: true) }
        let isBusy = model.isExtracting && model.extractionJobUID == job.uid
        let kept = locked == 0 ? "" : " \(locked) locked \(locked == 1 ? "cue stays" : "cues stay")."
        return ClearContentsButton(
            title: "Clear Bitmap Session", isDisabled: isBusy,
            help: isBusy ? "Stop the decode before you clear this session" : "Clear this source’s decoded cues, or remove the source too",
            message: "Clear Decoded Cues deletes \(cues.count - locked) decoded \(cues.count - locked == 1 ? "cue" : "cues") and keeps the source ready to decode again.\(kept) ⌘Z brings them back.\n\nRemove Source also takes “\(job.title)” out of the Queue, including locked cues. You can’t undo that. The subtitle file stays on disk."
        ) {
            if cues.count > locked {
                Button("Clear Decoded Cues", role: .destructive) {
                    selectedPreviewCueUID = nil
                    model.clearCues(for: job.uid, name: "Clear Bitmap Session", undoManager: undoManager)
                }
            }
            Button("Remove Source", role: .destructive) {
                selectedPreviewCueUID = nil
                model.deleteJob(uid: job.uid)
            }
        }
    }

    // MARK: - 1. Source & Track Header

    @ViewBuilder
    private func sourceAndTrackHeaderCard(job: ExtractionJob) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                WrappingRow(spacing: Space.sm) {
                    if bitmapJobs.count > 1 {
                        AdaptiveOptionPicker(
                            "Bitmap Job",
                            options: bitmapJobs.map(\.uid),
                            selection: Binding(
                                get: { job.uid },
                                set: { uid in
                                    model.selectedJobUID = uid
                                    selectedPreviewCueUID = nil
                                }
                            ),
                            help: "Switch between queued bitmap subtitle jobs"
                        ) { uid in
                            bitmapJobs.first(where: { $0.uid == uid })?.title ?? "Bitmap Job"
                        }
                        .labelsHidden()
                    } else {
                        Text(job.title)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(job.sourcePath)
                    }

                    StatusBadge(
                        title: formatBadgeLabel(for: job),
                        symbol: job.inputSourceKind.symbol,
                        tone: .info
                    )
                    .fixedSize()

                    StatusBadge(
                        title: job.videoResolution,
                        symbol: "aspectratio",
                        tone: .neutral
                    )
                    .fixedSize()

                    Button("Add Bitmap Subs / Disc / MKV…") {
                        presentAddBitmapPanel()
                    }
                    .rowTrailing()
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Import Blu-ray PGS (.sup), VobSub (.idx/.sub), DVD VOB+IFO, VIDEO_TS, or MKV/M2TS files")

                    clearSessionButton(for: job)
                }

                Text(job.sourcePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(job.sourcePath)

                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                    GridRow {
                        Text("Subtitle Track")
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        HStack(spacing: Space.sm) {
                            if job.inputSourceKind == .mkvEmbeddedBitmap && !job.bitmapSubtitleTracks.isEmpty {
                                let trackIndices = job.bitmapSubtitleTracks.map(\.subtitleIndex)
                                AdaptiveOptionPicker(
                                    "Subtitle Track",
                                    options: trackIndices,
                                    selection: Binding(
                                        get: {
                                            trackIndices.contains(job.selectedSubtitleTrackIndex)
                                                ? job.selectedSubtitleTrackIndex
                                                : (trackIndices.first ?? 0)
                                        },
                                        set: { idx in
                                            model.selectEmbeddedSubtitleTrack(idx, for: job.uid, undoManager: undoManager)
                                        }
                                    ),
                                    help: "Choose which embedded bitmap subtitle track to demux and decode",
                                    closedLabel: { idx in
                                        job.bitmapSubtitleTracks.first(where: { $0.subtitleIndex == idx })?.shortLabel ?? "Sub \(idx + 1)"
                                    }
                                ) { idx in
                                    job.bitmapSubtitleTracks.first(where: { $0.subtitleIndex == idx })?.displayLabel
                                        ?? "Sub \(idx + 1)"
                                }
                                .labelsHidden()
                            } else {
                                Text(
                                    job.dvdSubtitleTrackLabel.isEmpty
                                        ? (job.inputSourceKind == .pgsSup
                                            ? "Primary Blu-ray PGS Stream"
                                            : String(format: "Stream 0x%02X", job.dvdSubtitleStreamID))
                                        : job.dvdSubtitleTrackLabel
                                )
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.tail)

                                if job.inputSourceKind == .dvdVideoTS || job.inputSourceKind == .vobIfoSingle || job.inputSourceKind == .vobSubPair {
                                    Button(job.inputSourceKind == .vobSubPair ? "Choose Track…" : "Choose Title / Track…") {
                                        model.dvdPickerJobUID = job.uid
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Inspect IFO/VobSub tables to pick DVD PGC title(s), subtitle stream, and audio stream")
                                }
                            }
                            if job.inputSourceKind == .pgsSup || job.inputSourceKind == .mkvEmbeddedBitmap {
                                Button(model.isProbingNativeBitmap ? "Inspecting…" : "Inspect Native Track") {
                                    model.probeNativeBitmapTrack(for: job.uid)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(model.isProbingNativeBitmap)
                                .help("Inspect PGS/.sup cues, forced flags, canvas size, and DVD palette provenance directly via PsychoFrame")
                            }
                        }
                    }

                    if let nativeProbe = model.nativeBitmapProbeByJobUID[job.uid] {
                        GridRow {
                            Text("Native Probe")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) { // grid: ok compact probe summary
                                if let warning = nativeProbe.warningMessage {
                                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Surface.warning)
                                } else {
                                    StatusBadge(
                                        title: nativeProbe.summaryText,
                                        symbol: "sparkles.tv",
                                        tone: .ready
                                    )
                                }
                            }
                        }
                    }

                    GridRow {
                        Text("Show Preset")
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        HStack(spacing: Space.md) {
                            if presets.isEmpty {
                                Text("Default")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            } else {
                                let currentPreset = presets.first(where: { $0.uid == job.presetUID || $0.name == job.presetName }) ?? presets[0]
                                AdaptiveOptionPicker(
                                    "Show Preset",
                                    options: presets.map(\.uid),
                                    selection: Binding(
                                        get: { currentPreset.uid },
                                        set: { uid in
                                            if let match = presets.first(where: { $0.uid == uid }) {
                                                model.assignPreset(match, to: job.uid, undoManager: undoManager)
                                            }
                                        }
                                    ),
                                    help: "Apply this Show Preset's source language, timing rules, ASS styling, and glossary"
                                ) { uid in
                                    if let match = presets.first(where: { $0.uid == uid }) {
                                        return "\(match.name) (\(match.sourceLanguage.uppercased()))"
                                    }
                                    return "Default"
                                }
                                .labelsHidden()
                            }

                            Spacer(minLength: Space.sm)

                            HStack(spacing: Space.xs) {
                                Toggle(
                                    "Forced Subtitles Only",
                                    isOn: Binding(
                                        get: { job.forcedSubtitlesOnly },
                                        set: { value in
                                            job.forcedSubtitlesOnly = value
                                            _ = try? model.stageCache.invalidateFrom(.stage1CueDetection, jobUID: job.uid)
                                            try? model.container.mainContext.save()
                                            model.cacheRevision &+= 1
                                        }
                                    )
                                )
                                .toggleStyle(.checkbox)
                                .help("Extract only forced signs and foreign-dialogue cues (PGS 0x40 / DVD FSTA_DSP)")

                                InfoPopoverButton(
                                    title: "Forced Subtitles Only",
                                    message: "Filters Blu-ray PGS (0x40 flag) and DVD SPU (FSTA_DSP command) packets to decode only forced signs, captions, and foreign-language lines—ideal for English-dub tracks with burned-in sign translations."
                                )
                            }
                        }
                    }

                    GridRow {
                        HStack(spacing: Space.xs) {
                            Text("Foreign Reference Sub")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            InfoPopoverButton(
                                title: "Foreign Reference Sub",
                                message: "Attach an optional foreign-language .ass, .ssa, .srt, or .vtt subtitle to transfer speakers, italics, and \\an8 top alignment onto decoded bitmap cues, import positioned signs, harvest Romaji \\k karaoke, and rescue unreadable lines via Fill from Foreign Sub."
                            )
                        }
                        ForeignReferenceControlSection(job: job)
                    }
                }
            }
        }
    }

    // MARK: - 2. Bitmap Cue Preview Strip & Spatial Placement Minimap

    @ViewBuilder
    private func bitmapCuePreviewCard(job: ExtractionJob) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.sm) {
                    Text("Decoded Bitmap Cue Preview")
                        .font(.headline)
                    InfoPopoverButton(
                        title: "Direct Bitmap Preview & Spatial Placement",
                        message: "Bitmaps are decoded straight from PGS/SPU RLE packets with zero video frame scanning. The Spatial Placement Minimap shows each cue's exact on-screen (x, y, w, h) coordinates preserved for Top (\\an8) and Typeset \\pos(x,y) ASS export."
                    )
                    Spacer()
                    Text("\(activeCues.count) \(activeCues.count == 1 ? "cue" : "cues") decoded")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if let cue = previewCue {
                    HStack(alignment: .top, spacing: Space.lg) {
                        // Left: Checkerboard / dark bitmap canvas + timestamp & OCR readout
                        VStack(alignment: .leading, spacing: Space.sm) {
                            BitmapImageCanvas(
                                request: model.cropRequest(for: cue),
                                fallbackText: cue.editedText.isEmpty ? cue.engineAText : cue.editedText
                            )

                            HStack(spacing: Space.sm) {
                                Text("\(SRTExporter.formatTimestamp(cue.startMs)) → \(SRTExporter.formatTimestamp(cue.endMs))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)

                                if cue.isForced {
                                    StatusBadge(title: "Forced", symbol: "exclamationmark.circle.fill", tone: .warning)
                                }
                                if cue.zoneRaw == "top" {
                                    StatusBadge(title: "Top", symbol: "arrow.up.to.line", tone: .info)
                                        .accessibilityLabel(LineMark.top.help)
                                        .help(LineMark.top.help)
                                }
                                if cue.isTypeset {
                                    StatusBadge(title: "Typeset", symbol: "textformat.abc.dottedunderline", tone: .ready)
                                }
                                Spacer()
                            }

                            let displayText = cue.editedText.isEmpty ? cue.engineAText : cue.editedText
                            if !displayText.isEmpty {
                                Text(displayText)
                                    .font(.callout)
                                    .padding(Space.sm)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                            .strokeBorder(Surface.hairline, lineWidth: 1)
                                    )
                            }
                        }
                        .frame(maxWidth: .infinity)

                        // Right: Compact 16:9 / 4:3 Spatial Placement Minimap
                        SpatialPlacementMinimap(
                            frameWidth: max(320, job.videoWidth),
                            frameHeight: max(240, job.videoHeight),
                            bounds: resolvedBounds(for: cue),
                            zoneRaw: cue.zoneRaw,
                            isTypeset: cue.isTypeset
                        )
                        .frame(width: 224)
                    }

                    // Selectable horizontal cue strip
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: Space.sm) {
                            ForEach(activeCues, id: \.uid) { cueItem in
                                let isSelected = cueItem.uid == cue.uid
                                Button {
                                    selectedPreviewCueUID = cueItem.uid
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) { // grid: ok tight cue chip stack
                                        HStack(spacing: Space.xs) {
                                            Text("#\(cueItem.index)")
                                                .font(.caption.weight(.semibold).monospacedDigit())
                                            Text(shortTimestamp(cueItem.startMs))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                            if cueItem.isForced {
                                                Image(systemName: "exclamationmark.circle.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(Surface.warning)
                                            }
                                            if cueItem.zoneRaw == "top" {
                                                Image(systemName: "arrow.up.to.line")
                                                    .font(.caption2)
                                                    .foregroundStyle(Palette.accent)
                                            }
                                        }
                                        let previewLine = cueItem.editedText.isEmpty ? cueItem.engineAText : cueItem.editedText
                                        Text(previewLine.isEmpty ? "Bitmap cue" : previewLine)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .frame(maxWidth: 152, alignment: .leading)
                                    }
                                    .padding(.horizontal, Space.sm)
                                    .padding(.vertical, Space.xs)
                                    .background(
                                        isSelected ? Palette.accent.opacity(0.14) : Surface.card,
                                        in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                            .strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: isSelected ? 1.5 : 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .help("Inspect decoded bitmap cue #\(cueItem.index) (\(shortTimestamp(cueItem.startMs)))")
                            }
                        }
                    }
                } else {
                    HStack(spacing: Space.md) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Surface.success)
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Ready to Decode Bitmaps Directly — Video Frame Scan Bypassed")
                                .font(.callout.weight(.semibold))
                            Text("Click Decode & OCR to unpack lossless bitmap PNGs, preserve exact timestamps and (x, y) placement, and run Apple Vision (Engine A).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Decode & OCR") {
                            model.selectedJobUID = job.uid
                            model.startStage1Extraction(for: job.uid, forceRerun: false)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(model.isExtracting)
                        .help("Decode all bitmap cues and run Apple Vision OCR (Command-R)")
                    }
                    .padding(Space.md)
                    .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .strokeBorder(Surface.hairline, lineWidth: 1)
                    )
                }
            }
        }
    }

    // MARK: - 3. Companion Audio & Pipeline Verification Panel

    @ViewBuilder
    private func companionAudioAndPipelineCard(job: ExtractionJob) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                Text("Companion Audio & Pipeline Verification")
                    .font(.headline)

                // Companion media pairing & Audio Track selector
                VStack(alignment: .leading, spacing: Space.sm) {
                    if job.inputSourceKind == .pgsSup || job.inputSourceKind == .vobSubPair {
                        HStack(spacing: Space.sm) {
                            Image(systemName: job.hasAudioMedia ? "waveform.circle.fill" : "waveform.slash")
                                .foregroundStyle(job.hasAudioMedia ? Palette.accent : .secondary)
                            VStack(alignment: .leading, spacing: 2) { // grid: ok tight companion caption
                                Text(
                                    job.hasAudioMedia
                                        ? "Paired Companion Media: \(URL(fileURLWithPath: job.companionVideoPath).lastPathComponent)"
                                        : "Standalone Bitmap Mode (No Companion Video/Audio)"
                                )
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                Text(
                                    job.hasAudioMedia
                                        ? "Audio STT cross-checking is available using the paired media track."
                                        : "Attach a sibling video or audio file to enable Stage 1.5 Audio STT & Stage 2.5 cross-checking."
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(job.hasAudioMedia ? "Change Media…" : "Attach Companion Video/Audio…") {
                                presentAttachCompanionPanel(for: job.uid)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Pair a companion video or audio file with this bitmap subtitle job")

                            if job.hasAudioMedia {
                                Button("Detach", role: .destructive) {
                                    model.detachCompanionMedia(from: job.uid, undoManager: undoManager)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Detach companion media and return to Standalone Bitmap Mode")
                            }
                        }
                    }

                    if job.hasAudioMedia {
                        HStack(spacing: Space.sm) {
                            Text("Audio Track")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            if job.probedAudioTracks.isEmpty {
                                Text(job.selectedAudioTrackLabel)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            } else {
                                let indices = job.probedAudioTracks.map(\.audioIndex)
                                AdaptiveOptionPicker(
                                    "Audio Track",
                                    options: indices,
                                    selection: Binding(
                                        get: {
                                            indices.contains(job.selectedAudioTrackIndex)
                                                ? job.selectedAudioTrackIndex
                                                : (indices.first ?? 0)
                                        },
                                        set: { idx in
                                            model.selectAudioTrack(idx, for: job.uid, manualPin: true, undoManager: undoManager)
                                        }
                                    ),
                                    help: "Select the audio track Stage 1.5 transcribes for STT cross-checking",
                                    closedLabel: { idx in
                                        job.probedAudioTracks.first(where: { $0.audioIndex == idx })?.shortLabel ?? "Track \(idx + 1)"
                                    }
                                ) { idx in
                                    job.probedAudioTracks.first(where: { $0.audioIndex == idx })?.displayLabel
                                        ?? "Track \(idx + 1)"
                                }
                                .labelsHidden()
                            }
                            Spacer()
                        }
                    }
                }

                // Pipeline Verification checkboxes
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Surface.success)
                        Text("Apple Vision OCR (Engine A) — Base OCR on decoded lossless bitmap PNGs")
                            .font(.callout)
                    }

                    Toggle(
                        "Verify with Vision LLM (Stage 2)",
                        isOn: Binding(
                            get: { job.enableStage2VLM },
                            set: { value in
                                job.enableStage2VLM = value
                                try? model.container.mainContext.save()
                                model.cacheRevision &+= 1
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .help("Send decoded bitmap contact sheets to Stage 2 Vision LLM for italic, dual-speaker, and glyph verification")

                    if job.enableStage2VLM {
                        HStack(spacing: Space.xs) {
                            Toggle(
                                "Skip VLM on high-confidence clean lines",
                                isOn: Binding(
                                    get: { model.engines.configuration.stage2SkipVLMOnHighConfidenceBitmap },
                                    set: { value in
                                        model.engines.configuration.stage2SkipVLMOnHighConfidenceBitmap = value
                                    }
                                )
                            )
                            .toggleStyle(.checkbox)
                            .help("Opt-in speed & credit optimization: accept clean single-line bitmap cues when Apple Vision confidence is >= 0.96")

                            InfoPopoverButton(
                                title: "Fast-Path High-Confidence Bitmap Lines",
                                message: "When enabled, crystal-clear Blu-ray PGS or DVD bitmap lines with >= 0.96 Apple Vision confidence and clean spelling bypass Stage 2 Vision LLM requests, saving API credits while still sending tricky or low-confidence lines to the VLM."
                            )
                        }
                        .padding(.leading, Space.xl)
                    }

                    Toggle(
                        "Cross-check with Audio STT (Stage 1.5 + 2.5)",
                        isOn: Binding(
                            get: { job.hasAudioMedia && job.enableAudioCrossCheck },
                            set: { value in
                                job.enableAudioCrossCheck = value
                                try? model.container.mainContext.save()
                                model.cacheRevision &+= 1
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .disabled(!job.hasAudioMedia)
                    .help("Transcribe paired audio into Original, Romaji, and English reference lines beside OCR cues")

                    if !job.hasAudioMedia {
                        Text("Standalone mode — attach a companion video or audio file above to enable Audio STT cross-checking.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, Space.xl)
                    }

                    Toggle(
                        "Run Translation / Idiom QA (Stage 3.5)",
                        isOn: Binding(
                            get: { job.hasAudioMedia && job.enableAudioCrossCheck && job.enableTranslationQA },
                            set: { value in
                                job.enableTranslationQA = value
                                try? model.container.mainContext.save()
                                model.cacheRevision &+= 1
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .disabled(!job.hasAudioMedia || !job.enableAudioCrossCheck)
                    .help("Opt-in advisory QA comparing OCR English against Audio STT (never overwrites subtitle text automatically)")
                }
            }
        }
    }

    // MARK: - Helpers & Panels

    private func formatBadgeLabel(for job: ExtractionJob) -> String {
        switch job.inputSourceKind {
        case .mkvEmbeddedBitmap:
            let kind = SubtitleTrackKind.classify(codecName: job.selectedSubtitleCodec)
            return kind == .bitmapVobSub ? "MKV Embedded VobSub" : "MKV Embedded PGS"
        default:
            return job.inputSourceKind.badgeTitle
        }
    }

    private func resolvedBounds(for cue: SubtitleCue) -> NormalizedRect {
        if let bounds = cue.typesetBounds {
            return bounds.clamped()
        }
        if let rect = cue.effectiveCropRect {
            return rect.clamped()
        }
        if cue.zoneRaw == "top" {
            return NormalizedRect(x: 0.22, y: 0.06, width: 0.56, height: 0.09) // grid: ok normalized 0...1 video fraction
        }
        return NormalizedRect(x: 0.16, y: 0.80, width: 0.68, height: 0.10) // grid: ok normalized 0...1 video fraction
    }

    private func shortTimestamp(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let mins = (clamped / 60_000) % 60
        let secs = (clamped / 1_000) % 60
        let tenths = (clamped % 1_000) / 100
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }

    private func presentAddBitmapPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Bitmap Subtitles, Disc, or MKV"
        panel.message = "Choose Blu-ray PGS (.sup), VobSub (.idx/.sub), DVD (.vob/.ifo), VIDEO_TS folders, or .mkv/.m2ts files with embedded bitmap subtitles."
        panel.prompt = "Add to Bitmap Subs"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            UTType(filenameExtension: "sup") ?? .data,
            UTType(filenameExtension: "idx") ?? .data,
            UTType(filenameExtension: "sub") ?? .data,
            UTType(filenameExtension: "vob") ?? .data,
            UTType(filenameExtension: "ifo") ?? .data,
            UTType(filenameExtension: "mkv") ?? .data,
            UTType(filenameExtension: "m2ts") ?? .data,
            .folder,
        ]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let urls = panel.urls
            Task {
                _ = await model.importBitmapSources(urls: urls, undoManager: undoManager)
            }
        }
    }

    private func presentAttachCompanionPanel(for jobUID: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Attach Companion Video or Audio"
        panel.message = "Choose a matching episode video (.mkv, .mp4, .mov, .vob) or audio (.wav, .m4a, .flac, .ac3, .mp3) file for Audio STT cross-checking."
        panel.prompt = "Attach Media"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .movie,
            .audio,
            .mpeg4Movie,
            .quickTimeMovie,
            UTType(filenameExtension: "mkv") ?? .data,
            UTType(filenameExtension: "vob") ?? .data,
            UTType(filenameExtension: "ac3") ?? .data,
            UTType(filenameExtension: "flac") ?? .data,
            UTType(filenameExtension: "m4a") ?? .data,
            UTType(filenameExtension: "wav") ?? .data,
        ]
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await model.attachCompanionMedia(url: url, to: jobUID, undoManager: undoManager)
            }
        }
    }
}

/// High-contrast dark checkerboard backdrop showing a decoded Blu-ray PGS / DVD VobSub bitmap PNG.
private struct BitmapImageCanvas: View {
    let request: ReviewCropRequest
    let fallbackText: String

    var body: some View {
        ZStack {
            Canvas { context, size in
                let tile: CGFloat = 12
                let darkA = Surface.videoCanvas
                let darkB = KitInk.scrim
                var y: CGFloat = 0
                var row = 0
                while y < size.height {
                    var x: CGFloat = 0
                    var col = 0
                    while x < size.width {
                        let rect = CGRect(x: x, y: y, width: tile, height: tile)
                        context.fill(Path(rect), with: .color((row + col).isMultiple(of: 2) ? darkA : darkB))
                        x += tile
                        col += 1
                    }
                    y += tile
                    row += 1
                }
            }

            CachedCropImage(request: request) {
                Text(fallbackText.isEmpty ? "Bitmap Preview" : fallbackText)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(KitInk.scrimText)
                    .shadow(color: KitInk.scrim, radius: 2, x: 0, y: 1)
                    .multilineTextAlignment(.center)
                    .padding(Space.md)
            }
        }
        .frame(height: 124)
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }
}

/// Compact 16:9 / 4:3 spatial placement minimap displaying the exact `(x, y, w, h)` bounding box
/// decoded from Blu-ray PGS or DVD SPU coordinates.
private struct SpatialPlacementMinimap: View {
    let frameWidth: Int
    let frameHeight: Int
    let bounds: NormalizedRect
    let zoneRaw: String
    let isTypeset: Bool

    private var aspectRatio: CGFloat {
        let ratio = CGFloat(frameWidth) / CGFloat(max(1, frameHeight))
        return (ratio > 0.5 && ratio < 3.0) ? ratio : (16.0 / 9.0)
    }

    private var highlightColor: Color {
        if isTypeset { return Surface.warning }
        if zoneRaw == "top" { return Palette.accent }
        return Surface.success
    }

    private var pixelSummary: String {
        let px = Int((bounds.x * Double(frameWidth)).rounded())
        let py = Int((bounds.y * Double(frameHeight)).rounded())
        let pw = Int((bounds.width * Double(frameWidth)).rounded())
        let ph = Int((bounds.height * Double(frameHeight)).rounded())
        return "\(pw)×\(ph) @ (\(px), \(py))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Spatial Placement")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let clamped = bounds.clamped()
                let boxW = max(12, CGFloat(clamped.width) * w)
                let boxH = max(8, CGFloat(clamped.height) * h)
                let boxX = CGFloat(clamped.x) * w + boxW / 2
                let boxY = CGFloat(clamped.y) * h + boxH / 2

                ZStack {
                    Surface.videoCanvas
                    // Subtle center crosshair guides
                    Path { p in
                        p.move(to: CGPoint(x: w / 2, y: 0))
                        p.addLine(to: CGPoint(x: w / 2, y: h))
                        p.move(to: CGPoint(x: 0, y: h / 2))
                        p.addLine(to: CGPoint(x: w, y: h / 2))
                    }
                    .stroke(Surface.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                    RoundedRectangle(cornerRadius: 2, style: .continuous) // grid: ok minimap cue box
                        .fill(highlightColor.opacity(0.28))
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous) // grid: ok minimap cue box
                                .strokeBorder(highlightColor, lineWidth: 2)
                        )
                        .frame(width: boxW, height: boxH)
                        .position(x: boxX, y: boxY) // grid: ok normalized minimap coordinate placement
                }
            }
            .aspectRatio(aspectRatio, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )

            Text(pixelSummary)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

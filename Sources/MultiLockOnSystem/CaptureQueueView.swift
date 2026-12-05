import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Capture & Queue workspace: video import (drag-and-drop or Add Video…),
/// probed video/audio metadata bar, language-matched Audio Track selector,
/// and Job Queue cards.
struct CaptureQueuePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \ExtractionJob.createdAt, order: .reverse) private var jobs: [ExtractionJob]
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]
    @State private var isDropTargeted = false

    private var filteredJobs: [ExtractionJob] {
        guard !model.searchText.isEmpty else { return jobs }
        return jobs.filter {
            $0.title.localizedStandardContains(model.searchText)
                || $0.presetName.localizedStandardContains(model.searchText)
        }
    }

    private var selectedJob: ExtractionJob? {
        if let uid = model.selectedJobUID, let match = jobs.first(where: { $0.uid == uid }) {
            return match
        }
        return jobs.first
    }

    private var readiness: ReadinessSummary {
        model.activeReadinessSummary()
    }

    private var subtitleText: String {
        if model.isProbingVideo { return "Probing streams…" }
        return jobs.isEmpty ? "No jobs queued" : "\(jobs.count) \(jobs.count == 1 ? "job" : "jobs") in queue"
    }

    @ViewBuilder
    private var readinessBanner: some View {
        if !readiness.isReady {
            InlineBanner(
                symbol: "exclamationmark.triangle.fill",
                title: readiness.bannerTitle,
                detail: "Install or locate these tools in Settings to run extraction jobs.",
                tone: .warning,
                actionTitle: "Open Dependencies…",
                actionHelp: "Open Settings to install missing tools (⌘,)"
            ) {
                model.settingsTab = .dependencies
                openSettings()
            }
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            .gridProbe("banner", area: "page")
        }
    }

    @ViewBuilder
    private var probeErrorBanner: some View {
        if let errorText = model.probeErrorMessage {
            InlineBanner(
                symbol: "exclamationmark.circle.fill",
                title: "Stream Probe Issue",
                detail: errorText,
                tone: .error,
                actionTitle: "Open Dependencies…",
                actionHelp: "Verify ffprobe in Settings > Dependencies"
            ) {
                model.settingsTab = .dependencies
                openSettings()
            }
            .gridProbe("probe-error", area: "page")
        }
    }

    var body: some View {
        Group {
            if jobs.isEmpty {
                VStack(alignment: .leading, spacing: Space.lg) {
                    readinessBanner
                    probeErrorBanner
                    ContentUnavailableView {
                        Label("No Videos Queued", systemImage: SidebarItem.captureQueue.symbol)
                    } description: {
                        Text("Drop .mkv, .mp4, or .mov files here to inspect frames, configure zones, and extract subtitles.")
                    } actions: {
                        Button("Add Video…") {
                            presentAddVideoPanel()
                        }
                        .buttonStyle(.borderedProminent)
                        .help("Choose one or more video files to add to the Queue (Command-O)")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("empty", area: "page")
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
                .animation(Motion.appear(reduceMotion: reduceMotion), value: readiness.isReady)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        readinessBanner
                        probeErrorBanner

                        if let job = selectedJob {
                            SelectedJobMetadataCard(
                                job: job,
                                presets: presets,
                                onSelectPreset: { preset in
                                    model.assignPreset(preset, to: job.uid, undoManager: undoManager)
                                },
                                onSelectAudioTrack: { index in
                                    model.selectAudioTrack(index, for: job.uid, manualPin: true, undoManager: undoManager)
                                },
                                onResetAudioTrackAuto: {
                                    let preset = presets.first(where: { $0.uid == job.presetUID || $0.name == job.presetName })
                                    let best = FFprobeParser.recommendedAudioTrackIndex(
                                        in: job.probedAudioTracks,
                                        preferredLanguage: preset?.sourceLanguage
                                    )
                                    model.selectAudioTrack(best, for: job.uid, manualPin: false, undoManager: undoManager)
                                }
                            )
                            .gridProbe("metadata", area: "page")
                        }

                        VStack(alignment: .leading, spacing: Space.sm) {
                            ForEach(filteredJobs, id: \.uid) { job in
                                JobSummaryCard(
                                    job: job,
                                    isSelected: selectedJob?.uid == job.uid
                                ) {
                                    model.selectedJobUID = job.uid
                                }
                                .contextMenu {
                                    Button("Delete", role: .destructive) {
                                        model.deleteJob(uid: job.uid)
                                    }
                                }
                            }
                        }
                        .gridProbe("jobs", area: "page")
                    }
                    .padding(Space.margin)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .gridArea("page")
                }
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
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .onChange(of: model.addVideoTriggerCount) { _, _ in
            presentAddVideoPanel()
        }
        .navigationTitle(SidebarItem.captureQueue.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                Button("Add Video…", systemImage: "plus") {
                    presentAddVideoPanel()
                }
                .help("Add one or more video files to the Queue (Command-O)")

                Button(
                    model.isExtracting ? "Stop" : "Extract",
                    systemImage: model.isExtracting ? "stop.fill" : "play.fill"
                ) {
                    model.isExtracting.toggle()
                }
                .disabled(jobs.isEmpty && !model.isExtracting)
                .help(
                    model.isExtracting
                        ? "Stop the active extraction stage (Command-Period)"
                        : "Run the extraction pipeline for the selected job (Command-R)"
                )
            }
        }
    }

    private func presentAddVideoPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Video"
        panel.message = "Choose one or more video files (.mkv, .mp4, .mov) to add to the Queue."
        panel.prompt = "Add Video"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            .movie,
            .mpeg4Movie,
            .quickTimeMovie,
            UTType(filenameExtension: "mkv") ?? .movie,
        ]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let urls = panel.urls
            Task {
                await model.importVideos(urls: urls, undoManager: undoManager)
            }
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task {
            var urls: [URL] = []
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                await model.importVideos(urls: urls, undoManager: undoManager)
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

private struct SelectedJobMetadataCard: View {
    let job: ExtractionJob
    let presets: [ShowPreset]
    let onSelectPreset: (ShowPreset) -> Void
    let onSelectAudioTrack: (Int) -> Void
    let onResetAudioTrackAuto: () -> Void

    private var tracks: [AudioTrackInfo] {
        job.probedAudioTracks
    }

    private var trackIndices: [Int] {
        tracks.map(\.audioIndex)
    }

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(job.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(job.sourcePath)
                    Spacer()
                    StatusBadge(
                        title: job.status.title,
                        symbol: job.status.symbol,
                        tone: job.status == .completed ? .ready : (job.status == .failed ? .error : .info)
                    )
                }

                HStack(spacing: Space.md) {
                    Label(job.videoCodec.uppercased(), systemImage: "film")
                    Text("•")
                    Text(job.videoResolution).monospacedDigit()
                    Text("•")
                    Text("\(String(format: "%.3f", job.frameRate)) fps").monospacedDigit()
                    Text("•")
                    Text("DAR \(job.displayAspectRatio)").monospacedDigit()
                    if job.durationSeconds > 0 {
                        Text("•")
                        Text(job.probedMediaInfo.formattedDuration).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Divider()

                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                    GridRow {
                        Text("Show Preset")
                            .font(.callout)
                            .foregroundStyle(.secondary)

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
                                            onSelectPreset(match)
                                        }
                                    }
                                ),
                                help: "Assign a Show Preset to apply its source language, zones, masks, and glossary"
                            ) { uid in
                                if let match = presets.first(where: { $0.uid == uid }) {
                                    return "\(match.name) (\(match.sourceLanguage.uppercased()))"
                                }
                                return "Default"
                            }
                            .labelsHidden()
                        }
                    }

                    GridRow {
                        HStack(spacing: Space.xs) {
                            Text("Audio Track")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            InfoPopoverButton(
                                title: "Audio Track Selection",
                                message: "Multi Lock-on System probes every audio stream via ffprobe and auto-selects the primary track matching your Show Preset's source language (skipping commentary tracks). Choosing another track pins your override for this job."
                            )
                        }

                        HStack(spacing: Space.sm) {
                            if tracks.isEmpty {
                                Text(job.selectedAudioTrackLabel)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            } else {
                                AdaptiveOptionPicker(
                                    "Audio Track",
                                    options: trackIndices,
                                    selection: Binding(
                                        get: {
                                            trackIndices.contains(job.selectedAudioTrackIndex)
                                                ? job.selectedAudioTrackIndex
                                                : (trackIndices.first ?? 0)
                                        },
                                        set: { onSelectAudioTrack($0) }
                                    ),
                                    help: "Choose which audio track Stage 1.5 transcribes"
                                ) { idx in
                                    tracks.first(where: { $0.audioIndex == idx })?.displayLabel ?? "Track \(idx + 1)"
                                }
                                .labelsHidden()
                            }

                            StatusBadge(
                                title: job.isAudioTrackManuallyPinned ? "Pinned" : "Auto-matched",
                                symbol: job.isAudioTrackManuallyPinned ? "pin.fill" : "wand.and.stars",
                                tone: job.isAudioTrackManuallyPinned ? .info : .ready
                            )
                            .fixedSize()

                            if job.isAudioTrackManuallyPinned && tracks.count > 1 {
                                Button("Auto") {
                                    onResetAudioTrackAuto()
                                }
                                .buttonStyle(.link)
                                .controlSize(.small)
                                .help("Unpin manual audio track selection and auto-match the Show Preset language")
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct JobSummaryCard: View {
    @Environment(\.appearsActive) private var appearsActive
    let job: ExtractionJob
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let border: Color = isSelected
            ? (appearsActive ? Palette.accent : Surface.hairline)
            : Surface.hairline

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: Space.md) {
                Image(systemName: "film")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Palette.accentText : .secondary)
                    .frame(width: Space.xxl)

                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                        Text(job.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        StatusBadge(
                            title: job.status.title,
                            symbol: job.status.symbol,
                            tone: job.status == .completed ? .ready : (job.status == .failed ? .error : .neutral)
                        )
                    }
                    HStack(spacing: Space.md) {
                        Text(job.selectedAudioTrackLabel)
                        Text("•")
                        Text(job.presetName)
                        if job.cueCount > 0 {
                            Text("•")
                            Text("\(job.cueCount) cues (\(job.flaggedCount) flagged)")
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.card, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .help("Select \(job.title) to inspect streams and configure extraction")
    }
}

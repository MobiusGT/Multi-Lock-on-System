import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import SwiftUI

/// Modal sheet for inspecting a decrypted Blu-ray `BDMV/` folder or `.mpls` playlist,
/// running cancellable off-main pre-flight sizing & stream checks (`inspectBDMVPlaylistRemux`),
/// previewing in the embedded `PsychoFramePlayerView`, and remuxing playlists or contiguous
/// chapter ranges into lossless `.mkv` files (or opening directly for preview).
struct BDMVPlaylistPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]

    let request: BDMVPickerRequest
    let undoManager: UndoManager?

    @State private var isLoadingCatalog = true
    @State private var catalogError: String? = nil
    @State private var catalog: BDMVCatalog? = nil
    @State private var grouped = BDMVGroupedPlaylists()
    @State private var showShortStubs = false
    @State private var showExtrasSection = true

    @State private var selectedPlaylistIDs: Set<Int> = []
    @State private var focusedPlaylistID: Int? = nil
    @State private var angleByPlaylistID: [Int: Int] = [:]
    @State private var chapterRangeEnabledByPlaylistID: [Int: Bool] = [:]
    @State private var chapterStartByPlaylistID: [Int: Int] = [:]
    @State private var chapterEndByPlaylistID: [Int: Int] = [:]

    @State private var outputDirectoryURL: URL
    @State private var selectedPresetUID: UUID? = nil

    // Cancellable off-main pre-flight inspection state (never synchronous on clicks/hover).
    @State private var isInspectingPreflight = false
    @State private var preflightPlan: BDMVRemuxPlan? = nil
    @State private var preflightError: String? = nil
    @State private var preflightGeneration: UInt64 = 0
    @State private var preflightCancelledByUser = false
    @State private var preflightTask: Task<Void, Never>? = nil

    // Live preview activation state.
    @State private var isPreviewActive = false

    // Sequential multi-playlist remux state (preserves completed episodes on Stop/Retry).
    @State private var isRemuxing = false
    @State private var remuxCurrentIndex = 0
    @State private var remuxTotalCount = 0
    @State private var remuxActiveTitle = ""
    @State private var remuxProgressFraction: Double = 0
    @State private var remuxSummaries: [BDMVRemuxEpisodeSummary] = []
    @State private var remuxFailedTargets: [BDMVRemuxEpisodeTarget] = []
    @State private var remuxErrorMessage: String? = nil
    @State private var remuxWasCancelled = false
    @State private var didFinishRemux = false

    init(request: BDMVPickerRequest, undoManager: UndoManager?) {
        self.request = request
        self.undoManager = undoManager
        self._outputDirectoryURL = State(initialValue: request.sourceURL.deletingLastPathComponent())
    }

    private var discRootURL: URL {
        catalog?.rootURL ?? request.sourceURL
    }

    private var discLabel: String {
        let name = discRootURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return (name.isEmpty || name == "/") ? "Blu-ray Disc" : name
    }

    private var allSummaries: [BDMVPlaylistSummary] {
        var combined = grouped.episodes
        if let main = grouped.mainFeature { combined.append(main) }
        combined.append(contentsOf: grouped.extras)
        if showShortStubs { combined.append(contentsOf: grouped.shortStubs) }
        return combined
    }

    private var focusedPlaylistInfo: BDMVPlaylistInfo? {
        guard let catalog else { return nil }
        if let id = focusedPlaylistID, let match = catalog.playlist(id) {
            return match
        }
        if let firstSelected = selectedPlaylistIDs.sorted().first, let match = catalog.playlist(firstSelected) {
            return match
        }
        return catalog.mainPlaylist ?? catalog.playlists.first
    }

    private var focusedAngle: Int {
        guard let pl = focusedPlaylistInfo else { return 1 }
        return min(max(1, angleByPlaylistID[pl.playlistID] ?? 1), max(1, pl.angleCount))
    }

    private var focusedChapterRange: ClosedRange<Int>? {
        guard let pl = focusedPlaylistInfo else { return nil }
        return chapterRange(for: pl)
    }

    private func chapterRange(for playlist: BDMVPlaylistInfo) -> ClosedRange<Int>? {
        guard playlist.chapters.count > 1,
              chapterRangeEnabledByPlaylistID[playlist.playlistID] == true
        else {
            return nil
        }
        let maxCh = playlist.chapters.count
        let start = min(max(1, chapterStartByPlaylistID[playlist.playlistID] ?? 1), maxCh)
        let end = min(max(start, chapterEndByPlaylistID[playlist.playlistID] ?? maxCh), maxCh)
        return start...end
    }

    private var plannedTargets: [BDMVRemuxEpisodeTarget] {
        guard let catalog else { return [] }
        return selectedPlaylistIDs.sorted().compactMap { id in
            guard let pl = catalog.playlist(id) else { return nil }
            let angle = min(max(1, angleByPlaylistID[id] ?? 1), max(1, pl.angleCount))
            let range = chapterRange(for: pl)
            let filename = BDMVOutputSafetyGuard.outputFilename(
                discLabel: discLabel,
                playlistID: id,
                angle: angle,
                chapterRange: range
            )
            return BDMVRemuxEpisodeTarget(
                id: id,
                playlistID: id,
                fileName: pl.fileName,
                angle: angle,
                chapterRange: range,
                destinationURL: outputDirectoryURL.appending(component: filename, directoryHint: .notDirectory),
                discLabel: discLabel,
                bdmvRootURL: catalog.rootURL
            )
        }
    }

    private var destinationFreeBytes: UInt64? {
        safety.freeBytes
    }

    private var estimatedBatchBytes: UInt64? {
        guard let plan = preflightPlan, let focused = focusedPlaylistInfo else { return nil }
        if plannedTargets.count <= 1 {
            return plan.estimatedOutputBytes
        }
        // Scale by duration ratio across selected playlists when estimating multi-episode free space.
        let focusedDur = max(1.0, PsychoFrameWaveformSlicer.seconds(from: focused.duration))
        let bytesPerSec = Double(plan.estimatedOutputBytes) / focusedDur
        let totalDuration: Double = plannedTargets.reduce(0.0) { acc, target in
            guard let pl = catalog?.playlist(target.playlistID) else { return acc }
            if let range = target.chapterRange, pl.chapters.count >= range.upperBound {
                let slice = pl.chapters[(range.lowerBound - 1)...(range.upperBound - 1)]
                return acc + slice.reduce(0.0) { $0 + max(0, PsychoFrameWaveformSlicer.seconds(from: $1.duration)) }
            }
            return acc + max(0, PsychoFrameWaveformSlicer.seconds(from: pl.duration))
        }
        return UInt64(max(Double(plan.estimatedOutputBytes), bytesPerSec * totalDuration))
    }

    @State private var safety = BDMVSafetyCheck()
    private var safetySelection: BDMVSafetyCheck.Selection {
        .init(targets: plannedTargets, root: discRootURL, directory: outputDirectoryURL, bytes: estimatedBatchBytes)
    }

    private var safetyReport: BDMVOutputSafetyReport { safety.report }

    private var resolvedPreset: ShowPreset? {
        if let uid = selectedPresetUID, let match = presets.first(where: { $0.uid == uid }) {
            return match
        }
        return presets.first
    }

    private struct PreflightKey: Equatable {
        let rootPath: String
        let playlistID: Int
        let angle: Int
        let chapterStart: Int?
        let chapterEnd: Int?
    }

    private var currentPreflightKey: PreflightKey? {
        guard let catalog, let pl = focusedPlaylistInfo else { return nil }
        let range = chapterRange(for: pl)
        return PreflightKey(
            rootPath: catalog.rootURL.path,
            playlistID: pl.playlistID,
            angle: focusedAngle,
            chapterStart: range?.lowerBound,
            chapterEnd: range?.upperBound
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .overlay(alignment: .bottom) { Divider() }

            if isLoadingCatalog {
                VStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Cataloging Blu-ray playlists, chapters, angles, audio, and PGS tracks…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = catalogError {
                VStack(alignment: .leading, spacing: Space.md) {
                    InlineBanner(
                        symbol: "exclamationmark.triangle.fill",
                        title: "Could Not Open Blu-ray Folder",
                        detail: error,
                        tone: .error,
                        actionTitle: "Retry",
                        actionHelp: "Re-scan the BDMV folder for playable playlists"
                    ) {
                        Task { await loadCatalog() }
                    }
                    Spacer()
                }
                .padding(Space.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    playlistSelectionColumn
                        .frame(width: 344)
                        .overlay(alignment: .trailing) { Divider() }

                    previewAndPreflightColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()
            footerBar
        }
        .frame(width: 880, height: 680)
        .noInitialFocus()
        .task(id: safetySelection) { [safetySelection] in
            await safety.refresh(safetySelection)
        }
        .task(id: request.id) {
            selectedPresetUID = model.selectedPresetUID ?? presets.first?.uid
            await loadCatalog()
        }
        .onChange(of: currentPreflightKey) { _, newKey in
            schedulePreflightInspection(for: newKey)
        }
        .onDisappear {
            cancelPreflight()
            model.cancelBDMVBackgroundWork()
            let player = model.bdmvPreviewPlayer
            Task { await player.teardown() }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("Open Blu-ray Folder (BDMV)")
                        .font(.title3.weight(.semibold))
                    InfoPopoverButton(
                        title: "Decrypted Blu-ray Playlist Ingestion",
                        message: "Multi Lock-on System reads decrypted BDMV folders using PsychoFrame without re-encoding video, audio, or PGS subtitles. Remux selected episodes or a contiguous chapter range to lossless .mkv to queue them for full extraction, or open any playlist directly in Sub Compare for preview even on low disk space."
                    )
                }

                Text(discRootURL.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(discRootURL.path)
            }

            Spacer(minLength: Space.sm)

            if let catalog {
                HStack(spacing: Space.xs) {
                    StatusBadge(
                        title: "\(catalog.playlists.count) \(catalog.playlists.count == 1 ? "playlist" : "playlists")",
                        symbol: "opticaldisc.fill",
                        tone: .info
                    )
                    if let videoSummary = allSummaries.first?.videoSummary, !videoSummary.isEmpty {
                        StatusBadge(title: videoSummary, symbol: "film", tone: .neutral)
                    }
                }
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.lg)
    }

    // MARK: - Left Column: Playlist Picker, Angle & Chapter Range

    private var playlistSelectionColumn: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Text("Playlists")
                    .font(.headline)
                Spacer()
                if !grouped.episodes.isEmpty {
                    Button("Episodes") {
                        selectedPlaylistIDs = Set(grouped.episodes.map(\.playlistID))
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                    .disabled(isRemuxing)
                    .help("Select all detected episode-length playlists")
                }
                if allSummaries.count > 1 {
                    Button("All") {
                        selectedPlaylistIDs = Set(allSummaries.map(\.playlistID))
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                    .disabled(isRemuxing)
                    .help("Select every visible playlist")
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.lg)

            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    if !grouped.episodes.isEmpty {
                        playlistGroupSection(
                            title: "Episodes (\(grouped.episodes.count))",
                            items: grouped.episodes
                        )
                    }

                    if let main = grouped.mainFeature {
                        playlistGroupSection(
                            title: grouped.episodes.isEmpty ? "Main Feature" : "Play-All / Feature",
                            items: [main]
                        )
                    }

                    if !grouped.extras.isEmpty {
                        FullRowDisclosure(
                            "Extras (\(grouped.extras.count))",
                            help: "Show or hide bonus/extra playlists (>= 60 s)",
                            isExpanded: $showExtrasSection
                        ) {
                            VStack(spacing: Space.xs) {
                                ForEach(grouped.extras) { item in
                                    playlistRow(item)
                                }
                            }
                        }
                    }

                    if !grouped.shortStubs.isEmpty {
                        Toggle("Show Short Stubs (< 60 s) (\(grouped.shortStubs.count))", isOn: $showShortStubs)
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .disabled(isRemuxing)
                            .help("Include short menu, logo, or bumper playlists under 60 seconds")

                        if showShortStubs {
                            playlistGroupSection(
                                title: "Short Stubs (\(grouped.shortStubs.count))",
                                items: grouped.shortStubs
                            )
                        }
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.md)
            }

            if let focused = focusedPlaylistInfo {
                Divider()
                focusedPlaylistOptions(for: focused)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.md)
            }
        }
    }

    @ViewBuilder
    private func playlistGroupSection(title: String, items: [BDMVPlaylistSummary]) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(spacing: Space.xs) {
                ForEach(items) { item in
                    playlistRow(item)
                }
            }
        }
    }

    private func playlistRow(_ item: BDMVPlaylistSummary) -> some View {
        let isChecked = selectedPlaylistIDs.contains(item.playlistID)
        let isFocused = focusedPlaylistInfo?.playlistID == item.playlistID
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let audioSummary = item.audioTracks.isEmpty
            ? "No audio"
            : "\(item.audioTracks.count) audio (\(item.audioTracks.prefix(2).compactMap(\.languageCode).joined(separator: "/")))"
        let subSummary = item.subtitleTracks.isEmpty
            ? "0 PGS"
            : "\(item.subtitleTracks.count) PGS"

        return HStack(alignment: .top, spacing: Space.sm) {
            Toggle(
                isOn: Binding(
                    get: { isChecked },
                    set: { checked in
                        if checked {
                            selectedPlaylistIDs.insert(item.playlistID)
                            focusedPlaylistID = item.playlistID
                        } else if selectedPlaylistIDs.count > 1 {
                            selectedPlaylistIDs.remove(item.playlistID)
                        }
                    }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(isRemuxing)
            .accessibilityLabel("Select playlist \(item.fileName)")
            .help("Include \(item.fileName) in the lossless .mkv remux batch")

            Button {
                focusedPlaylistID = item.playlistID
                if isPreviewActive, let catalog {
                    model.previewBDMVPlaylist(
                        folderURL: catalog.rootURL,
                        playlistID: item.playlistID,
                        angle: angleByPlaylistID[item.playlistID] ?? 1,
                        catalog: catalog
                    )
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) { // grid: ok tight title/meta stack
                    HStack(spacing: Space.xs) {
                        Text(item.fileName)
                            .font(.callout.weight(isFocused ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(.primary)
                        Spacer(minLength: Space.xs)
                        Text(item.formattedDuration)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: Space.xs) {
                        Text("\(item.chapterCount) ch")
                        if item.angleCount > 1 {
                            Text("·")
                            Text("\(item.angleCount) angles")
                        }
                        Text("·")
                        Text(audioSummary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text("·")
                        Text(subSummary)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isRemuxing)
            .accessibilityLabel("\(item.fileName), duration \(item.formattedDuration), \(item.chapterCount) chapters, \(subSummary)")
            .help("Inspect streams, chapters, and pre-flight remux size for \(item.fileName)")
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(isFocused ? Palette.accentSoft : Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                isFocused ? Palette.accent : Surface.hairline,
                lineWidth: isFocused ? 1.5 : 1
            )
        )
    }

    @ViewBuilder
    private func focusedPlaylistOptions(for playlist: BDMVPlaylistInfo) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text("Options for \(playlist.fileName)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if playlist.angleCount > 1 {
                let angles = Array(1...playlist.angleCount)
                HStack(spacing: Space.sm) {
                    Text("Angle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    AdaptiveOptionPicker(
                        "Angle",
                        options: angles,
                        selection: Binding(
                            get: { min(max(1, angleByPlaylistID[playlist.playlistID] ?? 1), playlist.angleCount) },
                            set: { newAngle in
                                angleByPlaylistID[playlist.playlistID] = newAngle
                                if isPreviewActive, let catalog {
                                    model.previewBDMVPlaylist(
                                        folderURL: catalog.rootURL,
                                        playlistID: playlist.playlistID,
                                        angle: newAngle,
                                        catalog: catalog
                                    )
                                }
                            }
                        ),
                        help: "Choose which multi-angle video track to preview and remux"
                    ) { angle in
                        "Angle \(angle)"
                    }
                    .labelsHidden()
                    .disabled(isRemuxing)
                }
            }

            if playlist.chapters.count > 1 {
                let isRangeEnabled = Binding<Bool>(
                    get: { chapterRangeEnabledByPlaylistID[playlist.playlistID] == true },
                    set: { enabled in
                        chapterRangeEnabledByPlaylistID[playlist.playlistID] = enabled
                        if enabled {
                            if chapterStartByPlaylistID[playlist.playlistID] == nil {
                                chapterStartByPlaylistID[playlist.playlistID] = 1
                            }
                            if chapterEndByPlaylistID[playlist.playlistID] == nil {
                                chapterEndByPlaylistID[playlist.playlistID] = playlist.chapters.count
                            }
                        }
                    }
                )

                Toggle("Extract Contiguous Chapter Range", isOn: isRangeEnabled)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .disabled(isRemuxing)
                    .help("Slice one episode out of a multi-episode playlist by selecting inclusive start and end chapters")

                if isRangeEnabled.wrappedValue {
                    let allChapters = Array(1...playlist.chapters.count)
                    let startVal = min(max(1, chapterStartByPlaylistID[playlist.playlistID] ?? 1), playlist.chapters.count)
                    let endOptions = Array(startVal...playlist.chapters.count)
                    let endVal = min(max(startVal, chapterEndByPlaylistID[playlist.playlistID] ?? playlist.chapters.count), playlist.chapters.count)

                    Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                        GridRow {
                            Text("From")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            AdaptiveOptionPicker(
                                "From Chapter",
                                options: allChapters,
                                selection: Binding(
                                    get: { startVal },
                                    set: { next in
                                        chapterStartByPlaylistID[playlist.playlistID] = next
                                        if (chapterEndByPlaylistID[playlist.playlistID] ?? playlist.chapters.count) < next {
                                            chapterEndByPlaylistID[playlist.playlistID] = next
                                        }
                                    }
                                ),
                                help: "First 1-based chapter to include in the remux"
                            ) { ch in
                                chapterPickerLabel(playlist: playlist, chapterIndex: ch)
                            }
                            .labelsHidden()
                            .disabled(isRemuxing)
                        }

                        GridRow {
                            Text("To")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            AdaptiveOptionPicker(
                                "To Chapter",
                                options: endOptions,
                                selection: Binding(
                                    get: { endVal },
                                    set: { chapterEndByPlaylistID[playlist.playlistID] = $0 }
                                ),
                                help: "Last 1-based chapter to include in the remux (inclusive)"
                            ) { ch in
                                chapterPickerLabel(playlist: playlist, chapterIndex: ch)
                            }
                            .labelsHidden()
                            .disabled(isRemuxing)
                        }
                    }
                }
            }
        }
    }

    private func chapterPickerLabel(playlist: BDMVPlaylistInfo, chapterIndex: Int) -> String {
        guard chapterIndex >= 1, chapterIndex <= playlist.chapters.count else {
            return "Chapter \(chapterIndex)"
        }
        let ch = playlist.chapters[chapterIndex - 1]
        let startMs = max(0, Int((PsychoFrameWaveformSlicer.seconds(from: ch.startTime) * 1000.0).rounded()))
        return "Ch \(chapterIndex) (\(SubtitleCue.formatMs(startMs).prefix(8)))"
    }

    // MARK: - Right Column: Live Preview, Pre-Flight Plan, Output Folder & Remux Report

    private var previewAndPreflightColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                livePreviewCard
                destinationAndPresetCard
                preflightPlanCard
                if isRemuxing || !remuxSummaries.isEmpty || remuxErrorMessage != nil {
                    remuxProgressAndReportCard
                }
            }
            .padding(Space.lg)
        }
    }

    private var livePreviewCard: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text("Live Playlist Preview")
                    .font(.headline)
                Spacer()
                if let focused = focusedPlaylistInfo, let catalog {
                    Button(isPreviewActive ? "Reload Preview" : "Load Preview", systemImage: "play.tv") {
                        isPreviewActive = true
                        model.previewBDMVPlaylist(
                            folderURL: catalog.rootURL,
                            playlistID: focused.playlistID,
                            angle: focusedAngle,
                            catalog: catalog
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isRemuxing)
                    .help("Open \(focused.fileName) (Angle \(focusedAngle)) in the embedded PsychoFrame player")
                }
            }

            PsychoFramePlayerView(
                controller: model.bdmvPreviewPlayer,
                onAttachVideo: {
                    guard let focused = focusedPlaylistInfo, let catalog else { return }
                    isPreviewActive = true
                    model.previewBDMVPlaylist(
                        folderURL: catalog.rootURL,
                        playlistID: focused.playlistID,
                        angle: focusedAngle,
                        catalog: catalog
                    )
                }
            )
        }
    }

    private var destinationAndPresetCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Text("Lossless .mkv Destination")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if let free = destinationFreeBytes {
                        StatusBadge(
                            title: "\(ByteCountFormatter.string(fromByteCount: Int64(min(free, UInt64(Int64.max))), countStyle: .file)) free",
                            symbol: "internaldrive",
                            tone: safetyReport.blockingIssues.contains(where: {
                                if case .insufficientDiskSpace = $0 { return true }
                                return false
                            }) ? .error : .neutral
                        )
                    }
                }

                HStack(spacing: Space.sm) {
                    Text(outputDirectoryURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(outputDirectoryURL.path)
                    Spacer(minLength: Space.sm)
                    Button("Choose Folder…") {
                        presentOutputFolderPanel()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isRemuxing)
                    .help("Choose an output directory outside the source BDMV folder")
                }

                if !presets.isEmpty {
                    let presetUIDs = presets.map(\.uid)
                    HStack(spacing: Space.sm) {
                        Text("Show Preset")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        AdaptiveOptionPicker(
                            "Show Preset",
                            options: presetUIDs,
                            selection: Binding(
                                get: {
                                    if let sel = selectedPresetUID, presetUIDs.contains(sel) { return sel }
                                    return presetUIDs[0]
                                },
                                set: { selectedPresetUID = $0 }
                            ),
                            help: "Show Preset assigned automatically to each remuxed episode added to Capture & Queue"
                        ) { uid in
                            presets.first(where: { $0.uid == uid })?.name ?? "Default"
                        }
                        .labelsHidden()
                        .disabled(isRemuxing)
                    }
                }

                ForEach(Array(safetyReport.issues.enumerated()), id: \.offset) { _, issue in
                    HStack(alignment: .top, spacing: Space.xs) {
                        Image(systemName: issue.isBlocking ? "exclamationmark.octagon.fill" : "info.circle.fill")
                            .font(.caption)
                            .foregroundStyle(issue.isBlocking ? Surface.danger : Surface.warning)
                        Text(issue.userMessage)
                            .font(.caption)
                            .foregroundStyle(issue.isBlocking ? Surface.danger : .secondary)
                    }
                }
            }
        }
    }

    private var preflightPlanCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Text("Pre-Flight Remux Plan")
                        .font(.callout.weight(.semibold))
                    InfoPopoverButton(
                        title: "Cancellable Pre-Flight Inspection",
                        message: "Reads the selected playlist's packet range off the main thread to calculate exact repacked output bytes, keyframe lead-in, included/omitted streams, and TrueHD/Dolby Vision notes. Cancel anytime on slow network shares."
                    )
                    Spacer()
                    if isInspectingPreflight {
                        ProgressView()
                            .controlSize(.small)
                        Button("Stop") {
                            preflightCancelledByUser = true
                            cancelPreflight()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Stop pre-flight packet inspection (useful on slow SMB shares)")
                    } else if preflightCancelledByUser || preflightError != nil {
                        Button("Re-run Check") {
                            preflightCancelledByUser = false
                            schedulePreflightInspection(for: currentPreflightKey)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Re-run cancellable pre-flight stream and size inspection")
                    }
                }

                if isInspectingPreflight {
                    Text("Inspecting transport packets for exact byte estimate, streams, and keyframe lead-in…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let error = preflightError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Surface.warning)
                } else if preflightCancelledByUser {
                    Text("Pre-flight size check stopped. You can still remux directly or open the playlist for preview.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let plan = preflightPlan {
                    let estText = ByteCountFormatter.string(
                        fromByteCount: Int64(min(plan.estimatedOutputBytes, UInt64(Int64.max))),
                        countStyle: .file
                    )
                    HStack(spacing: Space.sm) {
                        StatusBadge(title: "Est. \(estText)", symbol: "doc.zipper", tone: .info)
                        StatusBadge(
                            title: "\(plan.includedStreams.count) streams",
                            symbol: "waveform.and.magnifyingglass",
                            tone: .ready
                        )
                        StatusBadge(
                            title: "\(plan.chapters.count) \(plan.chapters.count == 1 ? "chapter" : "chapters")",
                            symbol: "list.bullet",
                            tone: .neutral
                        )
                        let leadInSeconds = PsychoFrameWaveformSlicer.seconds(from: plan.estimatedKeyframeLeadIn)
                        if leadInSeconds > 0.01 {
                            StatusBadge(
                                title: String(format: "+%.2fs lead-in", leadInSeconds),
                                symbol: "arrow.left.to.line",
                                tone: .neutral
                            )
                        }
                    }

                    // Included streams summary
                    let includedSummary = plan.includedStreams.map { stream in
                        let codec = stream.outputCodec ?? stream.codec
                        return codec == stream.codec ? codec : "\(stream.codec)→\(codec)"
                    }.joined(separator: ", ")
                    if !includedSummary.isEmpty {
                        Text("Included: \(includedSummary)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    // Omitted streams warning
                    if !plan.omittedStreams.isEmpty {
                        VStack(alignment: .leading, spacing: 2) { // grid: ok tight omitted list
                            Label(
                                "Omitted Streams (\(plan.omittedStreams.count))",
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Surface.warning)
                            ForEach(Array(plan.omittedStreams.enumerated()), id: \.offset) { _, omitted in
                                Text("• \(AppModel.omittedStreamDescription(omitted))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    // Explicit TrueHD + AC-3 shared-PID audio warning
                    if let sharedMsg = AppModel.sharedPIDWarningText(for: plan.sharedPIDAudioStatus) {
                        let isWarn = plan.sharedPIDAudioStatus == .coreNotExposed || plan.sharedPIDAudioStatus == .partiallyOmitted
                        Label(sharedMsg, systemImage: isWarn ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(isWarn ? Surface.warning : Surface.info)
                    }

                    // Explicit Dolby Vision EL status warning
                    if let doviMsg = AppModel.dolbyVisionWarningText(for: plan.dolbyVisionELStatus) {
                        let isWarn = plan.dolbyVisionELStatus == .separateLayerOmitted
                        Label(doviMsg, systemImage: isWarn ? "exclamationmark.triangle.fill" : "sparkles")
                            .font(.caption)
                            .foregroundStyle(isWarn ? Surface.warning : Surface.info)
                    }
                } else {
                    Text("Select a playlist to inspect its remux plan.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var remuxProgressAndReportCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Text(isRemuxing ? "Remuxing Lossless .mkv (\(remuxCurrentIndex) of \(remuxTotalCount))" : "Remux Summary")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if isRemuxing {
                        Button("Stop", systemImage: "stop.fill") {
                            stopRemux()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Cancel remuxing cleanly, delete the partial file, and preserve completed episodes")
                    } else if !remuxFailedTargets.isEmpty {
                        Button("Retry Remaining (\(remuxFailedTargets.count))") {
                            startRemux(targets: remuxFailedTargets)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("Retry only the remaining uncompleted playlists")
                    }
                }

                if isRemuxing {
                    Text(remuxActiveTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProgressView(value: remuxProgressFraction, total: 1.0)
                        .progressViewStyle(.linear)
                }

                if let err = remuxErrorMessage {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Surface.danger)
                } else if remuxWasCancelled {
                    Label(
                        "Stopped cleanly. Partial file removed; \(remuxSummaries.count) completed \(remuxSummaries.count == 1 ? "episode" : "episodes") preserved in Queue.",
                        systemImage: "info.circle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(Surface.warning)
                }

                if !remuxSummaries.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(remuxSummaries) { summary in
                            Label(summary.conciseLine, systemImage: "checkmark.circle.fill")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Surface.success)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Footer Actions

    private var footerBar: some View {
        HStack(spacing: Space.sm) {
            if let focused = focusedPlaylistInfo, let catalog {
                Button("Open Playlist Directly for Preview") {
                    model.openBDMVPlaylistDirectlyInSubCompare(
                        folderURL: catalog.rootURL,
                        playlistID: focused.playlistID,
                        angle: focusedAngle,
                        chapterRange: focusedChapterRange,
                        catalog: catalog,
                        discLabel: discLabel
                    )
                    dismiss()
                }
                .buttonStyle(.bordered)
                .disabled(isLoadingCatalog || catalogError != nil || isRemuxing)
                .help("Load \(focused.fileName) directly into Sub Compare without remuxing (works even when disk space is low)")
            }

            Spacer()

            Button(didFinishRemux ? "Done" : "Cancel") {
                model.dismissBDMVPlaylistPicker()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .help(didFinishRemux ? "Close and return to Capture & Queue" : "Close without remuxing")

            let count = plannedTargets.count
            Button(
                count > 1
                    ? "Remux & Queue \(count) Episodes (Lossless .mkv)"
                    : "Remux & Queue Episode (Lossless .mkv)"
            ) {
                startRemux(targets: plannedTargets)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(
                isLoadingCatalog
                    || catalogError != nil
                    || isRemuxing
                    || plannedTargets.isEmpty
                    || safety.selection != safetySelection
                    || !safetyReport.isSafeToWrite
            )
            .help("Stream-copy selected playlist(s) to lossless .mkv with chapters and PGS tracks, then probe and add to Capture & Queue")
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
    }

    // MARK: - Actions & Background Tasks

    private func loadCatalog() async {
        isLoadingCatalog = true
        catalogError = nil
        let targetURL = request.sourceURL
        do {
            let loaded = try await PsychoFrameTools.catalogBDMV(at: targetURL)
            guard !Task.isCancelled else { return }
            catalog = loaded
            let summaries = AppModel.makePlaylistSummaries(from: loaded)
            grouped = BDMVPlaylistGrouping.group(summaries)

            if let requestedID = request.initialPlaylistID, loaded.playlist(requestedID) != nil {
                selectedPlaylistIDs = [requestedID]
                focusedPlaylistID = requestedID
                if grouped.shortStubs.contains(where: { $0.playlistID == requestedID }) {
                    showShortStubs = true
                }
            } else {
                selectedPlaylistIDs = grouped.defaultSelectedPlaylistIDs
                focusedPlaylistID = selectedPlaylistIDs.sorted().first ?? loaded.mainPlaylist?.playlistID
            }
            let root = loaded.rootURL
            let output = await BackgroundIO.run { BDMVOutputSafetyGuard.defaultOutputDirectory(forSourceDiscRoot: root) }
            guard !Task.isCancelled else { return }
            outputDirectoryURL = output
            isLoadingCatalog = false
        } catch is CancellationError {
            return
        } catch {
            catalogError = PsychoFramePlayerController.playbackMessage(for: error)
            isLoadingCatalog = false
        }
    }

    private func cancelPreflight() {
        preflightGeneration &+= 1
        preflightTask?.cancel()
        preflightTask = nil
        isInspectingPreflight = false
    }

    private func schedulePreflightInspection(for key: PreflightKey?) {
        cancelPreflight()
        preflightPlan = nil
        preflightError = nil
        guard let key, !preflightCancelledByUser else { return }

        preflightGeneration &+= 1
        let gen = preflightGeneration
        isInspectingPreflight = true
        let rootURL = URL(fileURLWithPath: key.rootPath)
        let range: ClosedRange<Int>? = if let start = key.chapterStart, let end = key.chapterEnd {
            start...end
        } else {
            nil
        }

        preflightTask = Task {
            do {
                let plan = try await PsychoFrameTools.inspectBDMVPlaylistRemux(
                    from: rootURL,
                    playlistID: key.playlistID,
                    angle: key.angle,
                    chapterRange: range
                )
                guard !Task.isCancelled, preflightGeneration == gen else { return }
                preflightPlan = plan
                isInspectingPreflight = false
                preflightTask = nil
            } catch is CancellationError {
                if preflightGeneration == gen {
                    isInspectingPreflight = false
                    preflightTask = nil
                }
            } catch {
                guard preflightGeneration == gen else { return }
                preflightError = PsychoFramePlayerController.playbackMessage(for: error)
                isInspectingPreflight = false
                preflightTask = nil
            }
        }
    }

    private func startRemux(targets: [BDMVRemuxEpisodeTarget]) {
        guard !targets.isEmpty, !isRemuxing else { return }
        cancelPreflight()
        model.bdmvRemuxTask?.cancel()

        isRemuxing = true
        remuxWasCancelled = false
        remuxErrorMessage = nil
        remuxFailedTargets = []
        didFinishRemux = false
        remuxTotalCount = targets.count
        remuxCurrentIndex = 0
        remuxProgressFraction = 0

        let chosenPreset = resolvedPreset
        let undo = undoManager

        let selection = safetySelection
        let run = model.activity("Blu-ray Remux", page: .captureQueue)
        model.bdmvRemuxTask = run.task {
            var remaining = targets
            defer {
                isRemuxing = false
                if !Task.isCancelled { run.finish(error: remuxErrorMessage) }
                model.bdmvRemuxTask = nil
            }

            let (fresh, _) = await selection.inspect()
            guard !Task.isCancelled, fresh.isSafeToWrite, selection == safetySelection else {
                remuxErrorMessage = fresh.blockingIssues.first?.userMessage
                return
            }
            for (idx, target) in targets.enumerated() {
                if Task.isCancelled {
                    remuxWasCancelled = true
                    remuxFailedTargets = remaining
                    return
                }
                remuxCurrentIndex = idx + 1
                run.report(target.displayTitle, fraction: Double(idx) / Double(targets.count))
                remuxActiveTitle = target.displayTitle
                remuxProgressFraction = 0

                let existingSize = await BackgroundIO.run { target.verifiedSize() }
                if Task.isCancelled {
                    remuxWasCancelled = true
                    remuxFailedTargets = remaining
                    return
                }

                if let existingSize {
                    let queuedUID = await model.enqueueRemuxedBDMVTarget(
                        target,
                        preset: chosenPreset,
                        undoManager: undo
                    )
                    remuxSummaries.append(
                        BDMVRemuxEpisodeSummary(
                            id: target.playlistID,
                            playlistID: target.playlistID,
                            destinationURL: target.destinationURL,
                            actualOutputBytes: UInt64(existingSize),
                            appliedKeyframeLeadInSeconds: 0,
                            includedStreamCount: 0,
                            omittedStreamSummaries: [],
                            sharedPIDAudioStatus: .notDetected,
                            dolbyVisionELStatus: .notDetected,
                            chapterCount: 0,
                            skippedExisting: true,
                            queuedJobUID: queuedUID
                        )
                    )
                    remaining.removeFirst()
                    continue
                }

                do {
                    let report = try await AppModel.runBDMVLosslessRemux(target: target) { fraction in
                        Task { @MainActor in
                            run.report(target.displayTitle, fraction: (Double(idx) + fraction) / Double(targets.count))
                            remuxProgressFraction = fraction
                        }
                    }
                    if Task.isCancelled {
                        remuxWasCancelled = true
                        remuxFailedTargets = remaining
                        return
                    }
                    let queuedUID = await model.enqueueRemuxedBDMVTarget(
                        target,
                        preset: chosenPreset,
                        undoManager: undo
                    )
                    let summary = BDMVRemuxEpisodeSummary(
                        id: target.playlistID,
                        playlistID: target.playlistID,
                        destinationURL: target.destinationURL,
                        actualOutputBytes: report.actualOutputBytes,
                        appliedKeyframeLeadInSeconds: PsychoFrameWaveformSlicer.seconds(from: report.appliedKeyframeLeadIn),
                        includedStreamCount: report.streamStats.count,
                        omittedStreamSummaries: report.omittedStreams.map(AppModel.omittedStreamDescription),
                        sharedPIDAudioStatus: report.sharedPIDAudioStatus,
                        dolbyVisionELStatus: report.dolbyVisionELStatus,
                        chapterCount: report.chapters.count,
                        skippedExisting: false,
                        queuedJobUID: queuedUID
                    )
                    remuxSummaries.append(summary)
                    remaining.removeFirst()
                } catch is CancellationError {
                    remuxWasCancelled = true
                    remuxFailedTargets = remaining
                    return
                } catch {
                    remuxErrorMessage = "\(target.displayTitle): \(PsychoFramePlayerController.playbackMessage(for: error))"
                    remuxFailedTargets = remaining
                    return
                }
            }

            didFinishRemux = true
            let totalBytes = remuxSummaries.reduce(UInt64.zero) { $0 + $1.actualOutputBytes }
            let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(min(totalBytes, UInt64(Int64.max))), countStyle: .file)
            model.bdmvRemuxSummaryBanner = "Remuxed & queued \(remuxSummaries.count) Blu-ray \(remuxSummaries.count == 1 ? "episode" : "episodes") (\(sizeStr)) from \(discLabel)."
        }
    }

    private func stopRemux() {
        remuxWasCancelled = true
        model.bdmvRemuxTask?.cancel()
        model.bdmvRemuxTask = nil
    }

    private func presentOutputFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose Lossless .mkv Output Folder"
        panel.message = "Choose a writable folder outside the source Blu-ray BDMV directory."
        panel.prompt = "Choose Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = outputDirectoryURL
        if panel.runModal() == .OK, let url = panel.url {
            outputDirectoryURL = url
        }
    }
}

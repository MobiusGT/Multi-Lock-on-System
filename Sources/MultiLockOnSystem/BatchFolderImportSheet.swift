import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// S-027 Compact Batch Folder Import sheet summarizing discovered videos, auto-paired VobSub sets,
/// VOB+IFO pairs, and DVD `VIDEO_TS` folders with `Include Subfolders`, Show Preset picker,
/// `Auto-Export .srt / .ass on completion` toggle, and per-item checkboxes.
struct BatchFolderImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]

    let folderURL: URL
    let initialScan: BatchFolderScanResult?

    @State private var includeSubfolders: Bool = true
    @State private var scanResult: BatchFolderScanResult? = nil
    @State private var isScanning: Bool = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var selectedPresetUID: UUID? = nil
    @State private var autoExportOnCompletion: Bool = false
    @State private var isEnqueuing: Bool = false

    init(folderURL: URL, initialScan: BatchFolderScanResult? = nil) {
        self.folderURL = folderURL
        self.initialScan = initialScan
    }

    private var activeItems: [DiscoveredBatchItem] {
        scanResult?.items ?? []
    }

    private var chosenItems: [DiscoveredBatchItem] {
        activeItems.filter { selectedIDs.contains($0.id) }
    }

    private var resolvedPreset: ShowPreset? {
        if let uid = selectedPresetUID, let match = presets.first(where: { $0.uid == uid }) {
            return match
        }
        return presets.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .overlay(alignment: .bottom) { Divider() }

            controlsBar
                .overlay(alignment: .bottom) { Divider() }

            itemChecklistSection

            Divider()
            footerBar
        }
        .frame(width: 660, height: 540) // grid: ok modal sheet proportion
        .onAppear {
            selectedPresetUID = model.selectedPresetUID ?? presets.first?.uid
            if let initialScan {
                scanResult = initialScan
                selectedIDs = Set(initialScan.items.filter { !$0.isAlreadyQueued }.map(\.id))
            } else {
                rescanFolder()
            }
        }
        .onChange(of: includeSubfolders) { _, _ in
            rescanFolder()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("Batch Import Folder")
                        .font(.title3.weight(.semibold))
                    InfoPopoverButton(
                        title: "Smart Folder Batching",
                        message: "Recursively discovers supported videos, auto-pairs matching .sup Blu-ray PGS and .idx/.sub VobSub files with sibling videos so they enqueue as one job, pairs .vob + .ifo DVD files, detects VIDEO_TS folders, sorts naturally (Ep 2 before Ep 10), and automatically skips files already in the Queue."
                    )
                }

                Text(folderURL.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let scanResult {
                    HStack(spacing: Space.sm) {
                        summaryPill("\(scanResult.videoCount) videos", symbol: "film")
                        if scanResult.pgsSupCount > 0 {
                            summaryPill("\(scanResult.pgsSupCount) PGS", symbol: "sparkles.tv")
                        }
                        if scanResult.vobSubPairCount > 0 {
                            summaryPill("\(scanResult.vobSubPairCount) VobSub", symbol: "captions.bubble")
                        }
                        if scanResult.vobIfoCount > 0 {
                            summaryPill("\(scanResult.vobIfoCount) VOB+IFO", symbol: "opticaldisc")
                        }
                        if scanResult.dvdVideoTSCount > 0 {
                            summaryPill("\(scanResult.dvdVideoTSCount) VIDEO_TS", symbol: "opticaldisc.fill")
                        }
                        if scanResult.bdmvDiscCount > 0 {
                            summaryPill("\(scanResult.bdmvDiscCount) BDMV", symbol: "opticaldisc.fill")
                        }
                        if scanResult.alreadyQueuedCount > 0 {
                            summaryPill("\(scanResult.alreadyQueuedCount) already queued", symbol: "checkmark.circle")
                        }
                    }
                    .padding(.top, Space.xs)
                }
            }
            Spacer()
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.lg)
    }

    private func summaryPill(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2) // grid: ok compact capsule pill
            .background(Surface.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Surface.hairline, lineWidth: 1))
    }

    // MARK: - Controls

    private var controlsBar: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.lg) {
                Toggle("Include Subfolders", isOn: $includeSubfolders)
                    .toggleStyle(.checkbox)
                    .help("Recursively scan nested season/disc subfolders")

                if !presets.isEmpty {
                    let presetUIDs = presets.map(\.uid)
                    HStack(spacing: Space.xs) {
                        Text("Show Preset:")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        AdaptiveOptionPicker(
                            "Show Preset",
                            options: presetUIDs,
                            selection: Binding(
                                get: {
                                    if let sel = selectedPresetUID, presetUIDs.contains(sel) {
                                        return sel
                                    }
                                    return presetUIDs[0]
                                },
                                set: { selectedPresetUID = $0 }
                            ),
                            help: "Show Preset and preferred audio language applied to every imported job"
                        ) { uid in
                            presets.first(where: { $0.uid == uid })?.name ?? "Show Preset"
                        }
                        .labelsHidden()
                        .frame(maxWidth: 220)
                    }
                }

                Spacer()
            }

            HStack(spacing: Space.md) {
                HStack(spacing: Space.xs) {
                    Toggle("Auto-Export .srt & .ass on completion", isOn: $autoExportOnCompletion)
                        .toggleStyle(.checkbox)
                        .help("Automatically write .srt and styled .ass beside each source file as each batch job completes")
                    InfoPopoverButton(
                        title: "Auto-Export on Batch Completion",
                        message: "When enabled, each finished job in the batch automatically writes clean UTF-8 .srt and Aegisub-compatible .ass files beside its source video (or Downloads if the source folder is read-only)."
                    )
                }

                Spacer()

                Button("Select All") {
                    selectedIDs = Set(activeItems.filter { !$0.isAlreadyQueued }.map(\.id))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Select all discovered items not already in the Queue")

                Button("Skip Extras") {
                    selectedIDs = Set(activeItems.filter { !$0.isAlreadyQueued && !$0.isLikelyExtra }.map(\.id))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Uncheck likely OP/ED, trailer, menu, and bonus extra files")

                Button("None") {
                    selectedIDs.removeAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Deselect all items")
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
    }

    // MARK: - Discovered Checklist

    private var itemChecklistSection: some View {
        Group {
            if isScanning {
                VStack(spacing: Space.sm) {
                    ProgressView()
                    Text("Scanning folder for videos, VobSub pairs, and DVD titles…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if activeItems.isEmpty {
                ContentUnavailableView(
                    "No Supported Media Found",
                    systemImage: "folder.badge.questionmark",
                    description: Text("No .mkv, .mp4, .mov, .idx/.sub, .vob/.ifo, or VIDEO_TS folders were found in this directory.")
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(activeItems) { item in
                            discoveredItemRow(item)
                        }
                    }
                    .padding(.horizontal, Space.xl)
                    .padding(.vertical, Space.md)
                }
            }
        }
    }

    private func discoveredItemRow(_ item: DiscoveredBatchItem) -> some View {
        let isChecked = selectedIDs.contains(item.id)
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        return HStack(spacing: Space.sm) {
            Toggle(
                isOn: Binding(
                    get: { isChecked },
                    set: { checked in
                        if checked {
                            selectedIDs.insert(item.id)
                        } else {
                            selectedIDs.remove(item.id)
                        }
                    }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(item.isAlreadyQueued)
            .help(item.isAlreadyQueued ? "Already present in the Queue" : "Include \(item.displayName) in batch import")

            Image(systemName: item.sourceKind.symbol)
                .foregroundStyle(isChecked ? Palette.accent : .secondary)
                .frame(width: Space.lg)

            VStack(alignment: .leading, spacing: 2) { // grid: ok compact filename/metadata stack
                HStack(spacing: Space.xs) {
                    Text(item.displayName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(item.isAlreadyQueued ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if item.isAlreadyQueued {
                        StatusBadge(title: "Queued", symbol: "checkmark.circle", tone: .neutral)
                    } else if item.isLikelyExtra {
                        StatusBadge(title: "Extra", symbol: "sparkles", tone: .warning)
                    }
                }

                HStack(spacing: Space.xs) {
                    Text(item.pairingSubtitle)
                    if !item.relativeFolderPath.isEmpty {
                        Text("•")
                        Text(item.relativeFolderPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: Space.sm)

            StatusBadge(
                title: item.sourceKind.badgeTitle,
                symbol: item.sourceKind.symbol,
                tone: item.sourceKind.isBitmapSubtitle ? .info : .neutral
            )
            .fixedSize()
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(isChecked ? Palette.accentSoft : Surface.card, in: shape)
        .overlay(shape.strokeBorder(isChecked ? Palette.accent.opacity(0.45) : Surface.hairline, lineWidth: 1))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: Space.sm) {
            Button("Cancel") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .help("Cancel folder import")

            Spacer()

            if isEnqueuing {
                ProgressView()
                    .controlSize(.small)
                Text("Probing streams…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Add \(chosenItems.count) \(chosenItems.count == 1 ? "Job" : "Jobs") to Queue") {
                enqueueSelected()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(chosenItems.isEmpty || isEnqueuing)
            .help("Probe streams and enqueue the selected items in natural episode order")
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
    }

    // MARK: - Actions

    private func rescanFolder() {
        let root = folderURL
        let recursive = includeSubfolders
        let existing = model.existingQueuedPaths()
        isScanning = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                BatchFolderScanner.scan(
                    folderURL: root,
                    includeSubfolders: recursive,
                    existingQueuedPaths: existing
                )
            }.value
            scanResult = result
            selectedIDs = Set(result.items.filter { !$0.isAlreadyQueued }.map(\.id))
            isScanning = false
        }
    }

    private func enqueueSelected() {
        let itemsToAdd = chosenItems
        guard !itemsToAdd.isEmpty else { return }
        let bdmvItems = itemsToAdd.filter { $0.sourceKind == .bdmvDisc }
        let standardItems = itemsToAdd.filter { $0.sourceKind != .bdmvDisc }
        isEnqueuing = true
        Task {
            if !standardItems.isEmpty {
                let added = await model.enqueueBatchItems(
                    standardItems,
                    preset: resolvedPreset,
                    autoExport: autoExportOnCompletion,
                    undoManager: undoManager
                )
                if let uid = added.first { model.selectEpisode(uid: uid) }
            }
            isEnqueuing = false
            dismiss()
            if let firstBDMV = bdmvItems.first {
                model.openBDMVPlaylistPicker(url: URL(fileURLWithPath: firstBDMV.primaryPath))
            }
        }
    }
}

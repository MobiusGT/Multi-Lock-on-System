import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Target of a single-episode media relink action.
enum MediaRelinkTarget: Equatable, Hashable, Sendable {
    case job(UUID)
    case subCompare
}

/// Pending confirmation surfaced when a replacement file's duration or fingerprint differs meaningfully.
struct PendingSingleRelinkConfirmation: Identifiable, Equatable, Sendable {
    let id = UUID()
    let target: MediaRelinkTarget
    let title: String
    let verification: SingleRelinkVerification
}

/// Live state for the Season Folder Relink confirmation sheet.
@MainActor
@Observable
final class SeasonRelinkSession: Identifiable {
    let id = UUID()
    let folderURL: URL
    var isScanning: Bool = true
    var preview: SeasonRelinkPreview? = nil
    var errorMessage: String? = nil

    init(folderURL: URL) {
        self.folderURL = folderURL
    }
}

// MARK: - AppModel Media Relinking & Availability Coordination

extension AppModel {
    func cancelMediaRelinkBackgroundWork() {
        mediaStatusCheckTask?.cancel()
        mediaStatusCheckTask = nil
        seasonRelinkScanTask?.cancel()
        seasonRelinkScanTask = nil
    }

    func makeMediaRelinkRecord(for job: ExtractionJob) -> MediaRelinkJobRecord {
        let desc = job.mediaSourceDescriptor
        let expectedPath = job.effectiveMediaPath.isEmpty ? desc?.primaryPath ?? "" : job.effectiveMediaPath
        let durationMs = job.durationSeconds > 0 ? Int((job.durationSeconds * 1000.0).rounded()) : nil
        return MediaRelinkJobRecord(
            id: job.uid,
            title: job.title,
            expectedPath: expectedPath,
            expectedDurationMs: durationMs,
            expectedFingerprint: desc?.provenance?.mediaFingerprint,
            descriptor: desc
        )
    }

    func makeSubCompareRelinkRecord() -> MediaRelinkJobRecord? {
        let path = subCompareMediaSourceDescriptor?.primaryPath ?? subCompareVideoURL?.path ?? ""
        guard !path.isEmpty else { return nil }
        let durMs = subComparePlayer.durationMs > 0 ? subComparePlayer.durationMs : nil
        return MediaRelinkJobRecord(
            id: subCompareSessionID,
            title: subCompareSessionTitle,
            expectedPath: path,
            expectedDurationMs: durMs,
            expectedFingerprint: subCompareMediaSourceDescriptor?.provenance?.mediaFingerprint,
            descriptor: subCompareMediaSourceDescriptor
        )
    }

    /// Refreshes media availability for all queued jobs off `@MainActor` (safe for SMB/NAS paths).
    func refreshAllJobMediaStatuses() {
        let records = fetchJobs().map(makeMediaRelinkRecord(for:))
        guard !records.isEmpty else {
            mediaStatusByJobUID = [:]
            return
        }
        mediaStatusCheckTask?.cancel()
        mediaStatusCheckTask = Task { [weak self] in
            let statuses = await BackgroundIO.run { () -> [UUID: MediaAvailabilityStatus] in
                var map: [UUID: MediaAvailabilityStatus] = [:]
                for record in records {
                    if Task.isCancelled { return map }
                    map[record.id] = MediaRelinkEngine.checkAvailability(for: record)
                }
                return map
            }
            guard let self, !Task.isCancelled else { return }
            self.mediaStatusByJobUID = statuses
            self.mediaStatusCheckTask = nil
        }
    }

    func refreshMediaStatus(for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let record = makeMediaRelinkRecord(for: job)
        Task { [weak self] in
            let status = await BackgroundIO.run {
                MediaRelinkEngine.checkAvailability(for: record)
            }
            guard let self, !Task.isCancelled else { return }
            self.mediaStatusByJobUID[jobUID] = status
        }
    }

    func refreshSubCompareMediaStatus() {
        guard let record = makeSubCompareRelinkRecord() else {
            subCompareMediaStatus = .available
            return
        }
        let sessionID = subCompareSessionID
        Task { [weak self] in
            let status = await BackgroundIO.run {
                MediaRelinkEngine.checkAvailability(for: record)
            }
            guard let self, !Task.isCancelled, self.subCompareSessionID == sessionID else { return }
            self.subCompareMediaStatus = status
        }
    }

    /// Presents an `NSOpenPanel` to locate a missing or changed media file for one episode or Sub Compare session.
    func presentLocateMediaPanel(for target: MediaRelinkTarget, undoManager: UndoManager?) {
        let panel = NSOpenPanel()
        panel.title = "Locate Media File"
        panel.message = "Choose the moved or renamed media file to relink without losing cues, checkpoints, or QC notes."
        panel.prompt = "Relink Media"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .movie,
            .mpeg4Movie,
            .quickTimeMovie,
            UTType(filenameExtension: "mkv") ?? .data,
            UTType(filenameExtension: "m2ts") ?? .data,
            UTType(filenameExtension: "ts") ?? .data,
            UTType(filenameExtension: "avi") ?? .data,
            UTType(filenameExtension: "vob") ?? .data,
            UTType(filenameExtension: "sup") ?? .data,
            UTType(filenameExtension: "idx") ?? .data,
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        verifyAndRelinkSingle(target: target, replacementURL: url, undoManager: undoManager)
    }

    /// Verifies `replacementURL` off `@MainActor`; commits immediately when matching or prompts if duration/fingerprint differs.
    func verifyAndRelinkSingle(
        target: MediaRelinkTarget,
        replacementURL: URL,
        undoManager: UndoManager?
    ) {
        let record: MediaRelinkJobRecord?
        switch target {
        case .job(let uid):
            record = fetchJob(uid: uid).map(makeMediaRelinkRecord(for:))
        case .subCompare:
            record = makeSubCompareRelinkRecord()
        }
        guard let record else { return }
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath

        Task { [weak self] in
            guard let self else { return }
            var probedDurationMs: Int? = nil
            if let ffprobePath, !ffprobePath.isEmpty {
                if let info = try? await MediaProbeService.probe(videoURL: replacementURL, ffprobePath: ffprobePath),
                   info.durationSeconds > 0
                {
                    probedDurationMs = Int((info.durationSeconds * 1000.0).rounded())
                }
            }
            let capturedDurationMs = probedDurationMs
            let verification = await BackgroundIO.run {
                MediaRelinkEngine.verifySingleRelink(
                    record: record,
                    replacementURL: replacementURL,
                    replacementDurationMs: capturedDurationMs
                )
            }
            guard !Task.isCancelled else { return }
            if verification.hasMeaningfulDifference {
                self.pendingSingleRelinkConfirmation = PendingSingleRelinkConfirmation(
                    target: target,
                    title: record.title,
                    verification: verification
                )
            } else {
                self.commitSingleRelink(
                    target: target,
                    to: verification.candidateURL,
                    newFingerprint: verification.newFingerprint,
                    undoManager: undoManager
                )
            }
        }
    }

    /// Commits a verified (or user-confirmed) single-episode relink while preserving all cues, checkpoints, and QC notes.
    func commitSingleRelink(
        target: MediaRelinkTarget,
        to url: URL,
        newFingerprint: ZGMFXMediaFingerprint? = nil,
        undoManager: UndoManager? = nil
    ) {
        let stdPath = url.standardizedFileURL.path
        switch target {
        case .job(let uid):
            guard let job = fetchJob(uid: uid) else { return }
            let prevSourcePath = job.sourcePath
            let prevCompanionPath = job.companionVideoPath
            let prevDescriptorJSON = job.mediaSourceDescriptorJSON

            if job.inputSourceKind == .pgsSup || job.inputSourceKind == .vobSubPair {
                job.companionVideoPath = stdPath
            } else {
                job.sourcePath = stdPath
            }
            if prevSourcePath != job.sourcePath || prevCompanionPath != job.companionVideoPath {
                stageCache.invalidateVocalIsolatedCache(for: uid)
            }
            let baseDesc = job.mediaSourceDescriptor ?? .file(path: stdPath)
            job.mediaSourceDescriptor = baseDesc.updatingFilePath(stdPath, fingerprint: newFingerprint)
            try? container.mainContext.save()
            mediaStatusByJobUID[uid] = .available
            relinkNoticeMessage = "Relinked “\(job.title)” to \(url.lastPathComponent)."
            cacheRevision &+= 1
            syncMenuState()

            undoManager?.registerUndo(withTarget: self) { model in
                guard let restored = model.fetchJob(uid: uid) else { return }
                let hadDifferentPath = restored.sourcePath != prevSourcePath || restored.companionVideoPath != prevCompanionPath
                restored.sourcePath = prevSourcePath
                restored.companionVideoPath = prevCompanionPath
                restored.mediaSourceDescriptorJSON = prevDescriptorJSON
                if hadDifferentPath {
                    model.stageCache.invalidateVocalIsolatedCache(for: uid)
                }
                try? model.container.mainContext.save()
                model.refreshMediaStatus(for: uid)
                model.cacheRevision &+= 1
            }
            undoManager?.setActionName("Relink Media")

        case .subCompare:
            attachVideoToSubCompare(url: url)
            subCompareMediaStatus = .available
            relinkNoticeMessage = "Relinked Sub Compare video to \(url.lastPathComponent)."
        }
    }

    /// Opens an `NSOpenPanel` to choose a moved season folder and builds a deterministic preview
    /// (`matched`, `ambiguous`, `unmatched`) off `@MainActor`.
    func presentSeasonRelinkFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = "Relink Season From Folder"
        panel.message = "Choose a folder containing your moved or renamed season media files. MLS matches exact filenames, fingerprints, and episode stems before changing any paths."
        panel.prompt = "Scan Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let folderURL = panel.url else { return }
        startSeasonRelinkScan(in: folderURL)
    }

    func startSeasonRelinkScan(in folderURL: URL) {
        seasonRelinkScanTask?.cancel()
        let session = SeasonRelinkSession(folderURL: folderURL)
        seasonRelinkSession = session

        let allJobs = orderedQueueJobs()
        let missingOrChangedJobs = allJobs.filter { job in
            let status = mediaStatusByJobUID[job.uid]
            if let status, !status.isHealthy { return true }
            let path = job.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
            return !path.isEmpty && !FileManager.default.fileExists(atPath: path)
        }
        let targetJobs = missingOrChangedJobs.isEmpty ? allJobs : missingOrChangedJobs
        let records = targetJobs.map(makeMediaRelinkRecord(for:))

        seasonRelinkScanTask = Task { [weak self, weak session] in
            let preview = await BackgroundIO.run {
                MediaRelinkEngine.previewSeasonRelink(
                    missingRecords: records,
                    in: folderURL,
                    includeSubfolders: true
                )
            }
            guard let self, let session, !Task.isCancelled, self.seasonRelinkSession === session else { return }
            session.preview = preview
            session.isScanning = false
            self.seasonRelinkScanTask = nil
        }
    }

    /// Applies user-confirmed season relink mappings in one atomic step with `⌘Z` undo.
    @discardableResult
    func applySeasonRelink(
        mappings: [(jobUID: UUID, newURL: URL)],
        undoManager: UndoManager? = nil
    ) -> Int {
        guard !mappings.isEmpty else { return 0 }
        var snapshots: [(uid: UUID, sourcePath: String, companionPath: String, descJSON: String?)] = []
        var updatedCount = 0

        for mapping in mappings {
            guard let job = fetchJob(uid: mapping.jobUID) else { continue }
            snapshots.append((job.uid, job.sourcePath, job.companionVideoPath, job.mediaSourceDescriptorJSON))
            let stdPath = mapping.newURL.standardizedFileURL.path
            if job.inputSourceKind == .pgsSup || job.inputSourceKind == .vobSubPair {
                job.companionVideoPath = stdPath
            } else {
                job.sourcePath = stdPath
            }
            if snapshots.last?.sourcePath != job.sourcePath || snapshots.last?.companionPath != job.companionVideoPath {
                stageCache.invalidateVocalIsolatedCache(for: job.uid)
            }
            let baseDesc = job.mediaSourceDescriptor ?? .file(path: stdPath)
            job.mediaSourceDescriptor = baseDesc.updatingFilePath(stdPath)
            mediaStatusByJobUID[job.uid] = .available
            updatedCount += 1
        }

        if updatedCount > 0 {
            try? container.mainContext.save()
            cacheRevision &+= 1
            syncMenuState()
            relinkNoticeMessage = "Relinked \(updatedCount) \(updatedCount == 1 ? "episode" : "episodes") cleanly."

            undoManager?.registerUndo(withTarget: self) { model in
                for snap in snapshots {
                    guard let job = model.fetchJob(uid: snap.uid) else { continue }
                    let changed = job.sourcePath != snap.sourcePath || job.companionVideoPath != snap.companionPath
                    job.sourcePath = snap.sourcePath
                    job.companionVideoPath = snap.companionPath
                    job.mediaSourceDescriptorJSON = snap.descJSON
                    if changed {
                        model.stageCache.invalidateVocalIsolatedCache(for: snap.uid)
                    }
                }
                try? model.container.mainContext.save()
                model.refreshAllJobMediaStatuses()
                model.cacheRevision &+= 1
            }
            undoManager?.setActionName("Relink Season Media")
        }
        return updatedCount
    }
}

// MARK: - Calm Non-Destructive Missing / Changed Media Banner

/// Inline recovery banner surfaced in Capture & Queue (`⌘1`), Flagged Review (`⌘3`), and Sub Compare (`⌘6`)
/// without blocking offline review of text cues, checkpoints, or Theater QC notes.
struct MediaRelinkBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let status: MediaAvailabilityStatus
    let target: MediaRelinkTarget
    let showSeasonRelinkAction: Bool

    var body: some View {
        switch status {
        case .available:
            EmptyView()
        case .missing(let expectedPath):
            let filename = URL(fileURLWithPath: expectedPath).lastPathComponent
            InlineBanner(
                symbol: "questionmark.folder.fill",
                title: "Missing Media — \(filename)",
                detail: "Cues, checkpoints, and Theater QC notes remain fully editable offline. Reconnect the drive or locate the moved file.",
                tone: .warning,
                actionTitle: "Locate Media…",
                actionHelp: "Choose the moved or renamed media file for this episode without affecting cues or review state",
                secondaryActionTitle: showSeasonRelinkAction ? "Relink Season From Folder…" : nil,
                secondaryActionHelp: "Scan a folder to relink all missing episodes in this season at once",
                secondaryAction: showSeasonRelinkAction ? { model.presentSeasonRelinkFolderPanel() } : nil
            ) {
                model.presentLocateMediaPanel(for: target, undoManager: undoManager)
            }
        case .changed(let path, let details):
            let filename = URL(fileURLWithPath: path).lastPathComponent
            InlineBanner(
                symbol: "exclamationmark.triangle.fill",
                title: "Media Changed on Disk — \(filename)",
                detail: "Detected \(details.summary). Offline review stays intact; relink if you replaced this episode with another encode.",
                tone: .warning,
                actionTitle: "Locate Media…",
                actionHelp: "Relink this episode to the matching media file",
                secondaryActionTitle: showSeasonRelinkAction ? "Relink Season From Folder…" : nil,
                secondaryActionHelp: "Scan a folder to match and relink episodes across this season",
                secondaryAction: showSeasonRelinkAction ? { model.presentSeasonRelinkFolderPanel() } : nil
            ) {
                model.presentLocateMediaPanel(for: target, undoManager: undoManager)
            }
        }
    }
}

// MARK: - Season Folder Relink Confirmation Sheet

struct SeasonRelinkPreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let session: SeasonRelinkSession
    let undoManager: UndoManager?

    @State private var selectedMatchedIDs: Set<UUID> = []
    @State private var resolvedAmbiguousChoices: [UUID: URL] = [:]

    private var totalSelectedCount: Int {
        selectedMatchedIDs.count + resolvedAmbiguousChoices.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Relink Season From Folder")
                        .font(.title3.weight(.semibold))
                    Text(session.folderURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(session.folderURL.path)
                }
                Spacer()
                if let preview = session.preview {
                    StatusBadge(
                        title: "\(preview.scannedMediaCount) files scanned",
                        symbol: "folder.badge.gearshape",
                        tone: .info
                    )
                }
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.lg)
            .overlay(alignment: .bottom) { Divider() }

            if session.isScanning {
                VStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Matching missing episodes by filename, fingerprint, and episode stem…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let preview = session.preview {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        HStack(spacing: Space.sm) {
                            StatusBadge(title: "\(preview.matched.count) matched", symbol: "checkmark.circle.fill", tone: .ready)
                            if !preview.ambiguous.isEmpty {
                                StatusBadge(title: "\(preview.ambiguous.count) ambiguous", symbol: "questionmark.circle.fill", tone: .warning)
                            }
                            if !preview.unmatched.isEmpty {
                                StatusBadge(title: "\(preview.unmatched.count) unmatched", symbol: "minus.circle", tone: .neutral)
                            }
                        }

                        if !preview.matched.isEmpty {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Matched Episodes (\(preview.matched.count))")
                                    .font(.callout.weight(.semibold))
                                ForEach(preview.matched) { item in
                                    matchedRow(item)
                                }
                            }
                        }

                        if !preview.ambiguous.isEmpty {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Ambiguous Matches — Confirm File (\(preview.ambiguous.count))")
                                    .font(.callout.weight(.semibold))
                                ForEach(preview.ambiguous) { item in
                                    ambiguousRow(item)
                                }
                            }
                        }

                        if !preview.unmatched.isEmpty {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Unmatched Episodes (\(preview.unmatched.count))")
                                    .font(.callout.weight(.semibold))
                                ForEach(preview.unmatched) { item in
                                    HStack(spacing: Space.sm) {
                                        Image(systemName: "questionmark.folder")
                                            .foregroundStyle(.secondary)
                                        VStack(alignment: .leading, spacing: 2) { // grid: ok compact row
                                            Text(item.jobTitle)
                                                .font(.callout)
                                            Text(item.oldPath)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        Spacer()
                                    }
                                    .padding(Space.sm)
                                    .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                                }
                            }
                        }
                    }
                    .padding(Space.xl)
                }
            }

            Divider()
            HStack {
                Button("Cancel") {
                    model.seasonRelinkSession = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .help("Close without changing any job media paths")

                Spacer()

                Button("Relink \(totalSelectedCount) \(totalSelectedCount == 1 ? "Episode" : "Episodes")") {
                    commitSelections()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(session.isScanning || totalSelectedCount == 0)
                .help("Update all confirmed episode paths in one step (⌘Z to undo)")
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.md)
        }
        .frame(width: 680, height: 520)
        .noInitialFocus()
        .onChange(of: session.preview) { _, newPreview in
            if let newPreview {
                selectedMatchedIDs = Set(newPreview.matched.map(\.id))
            }
        }
        .onAppear {
            if let preview = session.preview {
                selectedMatchedIDs = Set(preview.matched.map(\.id))
            }
        }
    }

    private func matchedRow(_ item: SeasonRelinkMatchedItem) -> some View {
        let checked = selectedMatchedIDs.contains(item.id)
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return HStack(alignment: .top, spacing: Space.sm) {
            Toggle(
                isOn: Binding(
                    get: { checked },
                    set: { isOn in
                        if isOn { selectedMatchedIDs.insert(item.id) }
                        else { selectedMatchedIDs.remove(item.id) }
                    }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel("Relink \(item.jobTitle)")

            VStack(alignment: .leading, spacing: 2) { // grid: ok compact row
                HStack(spacing: Space.xs) {
                    Text(item.jobTitle)
                        .font(.callout.weight(.medium))
                    StatusBadge(title: item.matchKind.badgeTitle, symbol: "link", tone: .ready)
                }
                Text("→ \(item.newURL.lastPathComponent)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.newURL.path)
                ForEach(item.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(Surface.warning)
                }
            }
            Spacer()
        }
        .padding(Space.sm)
        .background(checked ? Palette.accentSoft : Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func ambiguousRow(_ item: SeasonRelinkAmbiguousItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let options: [String] = [""] + item.candidateURLs.map(\.path)
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text(item.jobTitle)
                .font(.callout.weight(.medium))
            AdaptiveOptionPicker(
                "Replacement File",
                options: options,
                selection: Binding(
                    get: { resolvedAmbiguousChoices[item.id]?.path ?? "" },
                    set: { chosen in
                        if chosen.isEmpty {
                            resolvedAmbiguousChoices.removeValue(forKey: item.id)
                        } else {
                            resolvedAmbiguousChoices[item.id] = URL(fileURLWithPath: chosen)
                        }
                    }
                ),
                help: "Choose which matching file belongs to \(item.jobTitle)"
            ) { path in
                path.isEmpty ? "Skip (Leave Unchanged)" : URL(fileURLWithPath: path).lastPathComponent
            }
            .labelsHidden()
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func commitSelections() {
        guard let preview = session.preview else { return }
        var updates: [(jobUID: UUID, newURL: URL)] = []
        for item in preview.matched where selectedMatchedIDs.contains(item.id) {
            updates.append((item.id, item.newURL))
        }
        for (jobUID, chosenURL) in resolvedAmbiguousChoices {
            updates.append((jobUID, chosenURL))
        }
        _ = model.applySeasonRelink(mappings: updates, undoManager: undoManager)
        model.seasonRelinkSession = nil
        dismiss()
    }
}

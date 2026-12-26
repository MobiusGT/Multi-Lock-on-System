import AppKit
import Foundation
import MultiLockOnSystemKit
import Observation
import SwiftData
import UniformTypeIdentifiers

// MARK: - 12-19a Named Episode Checkpoints, Visual Diff and Strictly Manual Selective Rollback

/// Whose cues a checkpoint captures: one Extraction Job (⌘1, ⌘3, ⌘4) or the open Sub Compare session (⌘6).
enum CheckpointScope: Hashable, Sendable {
    case job(UUID)
    case subCompareSession(UUID)

    var sourceKind: CheckpointSourceKind {
        switch self {
        case .job: .extractionJob
        case .subCompareSession: .subCompareSession
        }
    }
}

/// What the Visual Diff column compares the live episode against: a saved checkpoint, the latest
/// persisted export record ("Last Exported Master"), or an external `.zgmfx` bundle read into memory.
struct CheckpointBaseline: Sendable {
    enum Origin: Hashable, Sendable {
        case checkpoint(UUID)
        case exportedMaster(UUID)
        case zgmfxBundle(URL)
    }

    let origin: Origin
    var title: String
    let createdAtMs: Int64
    let cues: [CheckpointCueSnapshot]
    let styleProfile: ShowPresetASSStyleProfile?
    /// False for a `.zgmfx` bundle without `preset.json`: its typography is unknown, not built-in.
    let carriesTypography: Bool
    /// 19g: the Song Blocks of the snapshot. Nil when it does not say whether there were any.
    var songs: [ImportedKaraokeBlock]?

    var isExternal: Bool {
        if case .zgmfxBundle = origin { return true }
        return false
    }

    var isExportedMaster: Bool {
        if case .exportedMaster = origin { return true }
        return false
    }

    var createdAt: Date { Date(timeIntervalSince1970: Double(createdAtMs) / 1_000) }
}

/// The Show Preset typography a restore changes, and what undo puts back.
struct CheckpointTypographyRestore: Sendable {
    let presetUID: UUID
    let previous: ShowPresetASSStyleProfile?
    let restored: ShowPresetASSStyleProfile?
}

/// 19g: the Song Blocks that a restore changes, and what undo puts back.
struct CheckpointSongRestore: Sendable {
    let previous: [ImportedKaraokeBlock]
    let restored: [ImportedKaraokeBlock]
}

/// Live state of one **Checkpoints & Diff** sheet. Files load and save off the main actor; nothing
/// here changes a cue until **Restore Selected** calls `applyCheckpointRestore`.
@Observable
final class EpisodeCheckpointsSession: Identifiable {
    let id = UUID()
    let scope: CheckpointScope
    let episodeTitle: String
    let store: EpisodeCheckpointStore
    let exportRecordStore: EpisodeExportRecordStore
    /// The Show Preset whose typography a restore can change, if any.
    let presetName: String?

    var checkpoints: [EpisodeCheckpointSummary] = []
    var latestExportRecord: EpisodeExportRecord?
    var isLoadingList = true
    var baseline: CheckpointBaseline?
    var isLoadingBaseline = false
    var diff: CheckpointDiffResult?
    var isDiffing = false
    var isSaving = false
    var errorMessage: String?

    @ObservationIgnored var listTask: Task<Void, Never>?
    @ObservationIgnored var baselineTask: Task<Void, Never>?
    @ObservationIgnored var diffTask: Task<Void, Never>?
    @ObservationIgnored var diffGeneration: UInt64 = 0

    init(
        scope: CheckpointScope,
        episodeTitle: String,
        store: EpisodeCheckpointStore,
        exportRecordStore: EpisodeExportRecordStore,
        presetName: String?
    ) {
        self.scope = scope
        self.episodeTitle = episodeTitle
        self.store = store
        self.exportRecordStore = exportRecordStore
        self.presetName = presetName
    }

    func cancelTasks() {
        listTask?.cancel()
        baselineTask?.cancel()
        diffTask?.cancel()
    }
}

extension AppModel {
    // MARK: Scope

    /// ⌥⌘K target: the Sub Compare session on that page, otherwise the reviewed or exportable job.
    var defaultCheckpointScope: CheckpointScope? {
        if sidebar == .subCompare, !subCompareRows.isEmpty {
            return .subCompareSession(subCompareSessionID)
        }
        if let jobUID = selectedCueUID.flatMap({ fetchCue(uid: $0) })?.jobUID {
            return .job(jobUID)
        }
        if let jobUID = selectedJobUID, fetchJob(uid: jobUID) != nil {
            return .job(jobUID)
        }
        guard hasExportableJob, let job = activeExportJob() else { return nil }
        return .job(job.uid)
    }

    /// One modal sheet at a time; a session scope must be the open session with rows.
    func canOpenEpisodeCheckpoints(_ scope: CheckpointScope?) -> Bool {
        guard let scope, episodeCheckpoints == nil, theaterQC == nil, zgmfxImportSession == nil,
              dialoguePolisherSession == nil else { return false }
        switch scope {
        case .job(let uid): return fetchJob(uid: uid) != nil
        case .subCompareSession(let id): return id == subCompareSessionID && !subCompareRows.isEmpty
        }
    }

    func checkpointStore(for scope: CheckpointScope) -> EpisodeCheckpointStore {
        switch scope {
        case .job(let id), .subCompareSession(let id): projectStorage.project(id).checkpoints
        }
    }

    func exportRecordStore(for scope: CheckpointScope) -> EpisodeExportRecordStore {
        switch scope {
        case .job(let id), .subCompareSession(let id): projectStorage.project(id).exportHistory
        }
    }

    /// The Show Preset export uses for this scope; its `assStyleProfile` is what checkpoints capture.
    func checkpointPreset(for scope: CheckpointScope) -> ShowPreset? {
        switch scope {
        case .job(let uid): fetchJob(uid: uid).flatMap(resolvedPreset(for:))
        case .subCompareSession: resolvedSubComparePreset()
        }
    }

    /// The live cues for `scope`, after committing any pending text edit. Empty when a session scope is
    /// no longer the open session.
    func currentCheckpointCues(for scope: CheckpointScope) -> [CheckpointCueSnapshot] {
        flushPendingCueEdits()
        switch scope {
        case .job(let uid):
            return fetchCues(for: uid).map(CheckpointCueSnapshot.init(record:))
        case .subCompareSession(let id):
            guard id == subCompareSessionID else { return [] }
            return subCompareRows.map(CheckpointCueSnapshot.init(row:))
        }
    }

    /// The Song Blocks of an episode. Nil for Sub Compare, which has none.
    func checkpointSongs(for scope: CheckpointScope) async -> [ImportedKaraokeBlock]? {
        guard case .job(let uid) = scope else { return nil }
        await loadKaraokeSongs(of: uid)
        return subReviewTools.songs.isLoaded(uid) ? karaokeSongs(of: uid) : nil
    }

    private func isCheckpointScopeLive(_ scope: CheckpointScope) -> Bool {
        switch scope {
        case .job(let uid): fetchJob(uid: uid) != nil
        case .subCompareSession(let id): id == subCompareSessionID && !deletingSessionIDs.contains(id)
        }
    }

    // MARK: Open & Close

    func openEpisodeCheckpoints(scope requested: CheckpointScope? = nil) {
        guard let scope = requested ?? defaultCheckpointScope, canOpenEpisodeCheckpoints(scope) else { return }
        flushPendingCueEdits()
        let title: String
        switch scope {
        case .job(let uid): title = fetchJob(uid: uid)?.title ?? "Episode"
        case .subCompareSession: title = subCompareSessionTitle
        }
        let session = EpisodeCheckpointsSession(
            scope: scope,
            episodeTitle: title,
            store: checkpointStore(for: scope),
            exportRecordStore: exportRecordStore(for: scope),
            presetName: checkpointPreset(for: scope)?.name
        )
        episodeCheckpoints = session
        reloadCheckpointList(session, selectNewest: true)
    }

    /// Dismisses the sheet. Safe to call more than once.
    func closeEpisodeCheckpoints() {
        episodeCheckpoints?.cancelTasks()
        episodeCheckpoints = nil
    }

    // MARK: Checkpoint Files

    /// Lists the scope's checkpoints off the main actor. On first open the newest becomes the baseline,
    /// so the diff shows without a click (diffing never changes a cue).
    func reloadCheckpointList(_ session: EpisodeCheckpointsSession, selectNewest: Bool = false) {
        session.listTask?.cancel()
        let store = session.store
        let exportStore = session.exportRecordStore
        session.listTask = Task { [weak self, weak session] in
            let result: Result<([EpisodeCheckpointSummary], EpisodeExportRecord?), any Error>
            do {
                result = .success(try await BackgroundIO.run {
                    let summaries = try store.list()
                    let latestExport = try? exportStore.latest()
                    return (summaries, latestExport)
                })
            } catch {
                result = .failure(error)
            }
            guard let self, let session, !Task.isCancelled, self.episodeCheckpoints === session else { return }
            session.isLoadingList = false
            switch result {
            case .success(let (list, latestExport)):
                session.checkpoints = list
                session.latestExportRecord = latestExport
                if selectNewest, session.baseline == nil {
                    if let newest = list.first {
                        self.selectCheckpointBaseline(id: newest.id, in: session)
                    } else if let latestExport {
                        self.selectExportedMasterBaseline(latestExport, in: session)
                    }
                }
            case .failure(let error):
                session.errorMessage = "Couldn’t read this episode’s checkpoints. \(error.localizedDescription)"
            }
        }
    }

    /// Captures the live cues and Show Preset typography, then writes `<uuid>.json` off the main actor.
    /// An empty name becomes `Checkpoint · HH:mm:ss`.
    @discardableResult
    func createCheckpoint(name: String, note: String, in session: EpisodeCheckpointsSession) async -> Bool {
        guard !session.isSaving, isCheckpointScopeLive(session.scope) else { return false }
        session.isSaving = true
        defer { session.isSaving = false }
        let songs = await checkpointSongs(for: session.scope)
        guard isCheckpointScopeLive(session.scope) else { return false }
        let now = Date.now
        let cleaned = EpisodeCheckpoint.sanitizedName(name)
        let checkpoint = EpisodeCheckpoint(
            name: cleaned.isEmpty ? EpisodeCheckpoint.defaultName(at: now) : cleaned,
            note: EpisodeCheckpoint.sanitizedNote(note),
            createdAtMs: EpisodeCheckpoint.milliseconds(since1970: now),
            sourceKind: session.scope.sourceKind,
            episodeTitle: session.episodeTitle,
            cues: currentCheckpointCues(for: session.scope),
            assStyleProfile: checkpointPreset(for: session.scope)?.assStyleProfile,
            karaokeBlocks: songs
        )
        let store = session.store
        do {
            try await writeProjectFile { try store.save(checkpoint) }
        } catch {
            session.errorMessage = "Couldn’t save the checkpoint. \(error.localizedDescription)"
            return false
        }
        session.errorMessage = nil
        session.checkpoints = EpisodeCheckpointStore.newestFirst(
            [checkpoint.summary] + session.checkpoints.filter { $0.id != checkpoint.id }
        )
        if session.baseline == nil { selectCheckpointBaseline(id: checkpoint.id, in: session) }
        return true
    }

    @discardableResult
    func renameCheckpoint(id: UUID, to name: String, in session: EpisodeCheckpointsSession) async -> Bool {
        let store = session.store
        do {
            let renamed = try await writeProjectFile { try store.rename(id: id, to: name) }
            session.errorMessage = nil
            if let position = session.checkpoints.firstIndex(where: { $0.id == id }) {
                session.checkpoints[position] = renamed.summary
            }
            if session.baseline?.origin == .checkpoint(id) { session.baseline?.title = renamed.name }
            return true
        } catch {
            session.errorMessage = "Couldn’t rename the checkpoint. \(error.localizedDescription)"
            return false
        }
    }

    /// Permanently removes the checkpoint file. Cues are never touched.
    func deleteCheckpoint(id: UUID, in session: EpisodeCheckpointsSession) async {
        let store = session.store
        do {
            try await writeProjectFile { try store.delete(id: id) }
        } catch {
            session.errorMessage = "Couldn’t delete the checkpoint. \(error.localizedDescription)"
            return
        }
        session.errorMessage = nil
        session.checkpoints.removeAll { $0.id == id }
        if session.baseline?.origin == .checkpoint(id) {
            session.baselineTask?.cancel()
            session.diffTask?.cancel()
            session.baseline = nil
            session.diff = nil
            session.isDiffing = false
        }
    }

    // MARK: Baselines

    func selectCheckpointBaseline(id: UUID, in session: EpisodeCheckpointsSession) {
        let store = session.store
        let kind = session.scope.sourceKind
        startCheckpointBaselineLoad(in: session) {
            let checkpoint = try await BackgroundIO.run { try store.load(id: id) }
            return CheckpointBaseline(
                origin: .checkpoint(id), title: checkpoint.name, createdAtMs: checkpoint.createdAtMs,
                cues: checkpoint.cues.map { $0.representable(in: kind) },
                styleProfile: checkpoint.assStyleProfile, carriesTypography: true, songs: checkpoint.karaokeBlocks
            )
        } failure: { error in
            "Couldn’t open the checkpoint. \(error.localizedDescription)"
        }
    }

    /// Selects the latest persisted `EpisodeExportRecord` as a read-only comparison baseline so users
    /// can diff current cues straight against what they released and generate `v2` patch notes.
    func selectExportedMasterBaseline(_ record: EpisodeExportRecord, in session: EpisodeCheckpointsSession) {
        session.baselineTask?.cancel()
        session.isLoadingBaseline = false
        session.errorMessage = nil
        let kind = session.scope.sourceKind
        session.baseline = CheckpointBaseline(
            origin: .exportedMaster(record.id),
            title: "Last Exported Master",
            createdAtMs: record.exportedAtMs,
            cues: record.cuesSnapshot.map { $0.representable(in: kind) },
            styleProfile: record.assStyleProfile,
            carriesTypography: true
        )
        session.diff = nil
        refreshCheckpointDiff(session)
    }

    // MARK: v2 Patch Notes

    func checkpointPatchNotesMarkdown(for session: EpisodeCheckpointsSession) -> String? {
        guard let baseline = session.baseline, let diff = session.diff else { return nil }
        return CheckpointPatchNotesFormatter.format(
            diff: diff,
            baselineLabel: baseline.title,
            episodeTitle: session.episodeTitle
        )
    }

    /// 12-15b-2 builds an off-clock rendered visual diff request comparing the selected baseline
    /// (Checkpoint, Last Exported Master, or `.zgmfx` bundle) against the current episode's rendered ASS.
    func makeCheckpointVisualDiffRequest(for session: EpisodeCheckpointsSession) -> RenderedSubtitleQCSheetRequest? {
        guard let baseline = session.baseline else { return nil }
        let currentCues = currentCheckpointCues(for: session.scope)
        let preset = checkpointPreset(for: session.scope)
        let width: Int
        let height: Int
        let mediaURL: URL?
        switch session.scope {
        case .job(let uid):
            let job = fetchJob(uid: uid)
            width = max(1, job?.videoWidth ?? 1920)
            height = max(1, job?.videoHeight ?? 1080)
            let path = job?.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            mediaURL = (!path.isEmpty && FileManager.default.fileExists(atPath: path)) ? URL(fileURLWithPath: path) : nil
        case .subCompareSession:
            width = max(1, subCompareVideoWidth)
            height = max(1, subCompareVideoHeight)
            mediaURL = subCompareVideoURL
        }

        func toExportable(_ snapshots: [CheckpointCueSnapshot]) -> [ExportableSubtitleCue] {
            snapshots.map { snap in
                ExportableSubtitleCue(
                    index: snap.index,
                    startMs: snap.startMs,
                    endMs: snap.endMs,
                    zone: snap.zone,
                    text: snap.text,
                    isItalic: snap.isItalic,
                    isDualSpeaker: !(snap.secondaryText ?? "").isEmpty,
                    secondaryText: snap.secondaryText ?? "",
                    isNoise: snap.isNoise,
                    isTypeset: snap.isTypeset,
                    speakerLabel: snap.speakerLabel ?? "",
                    isSign: snap.isSign,
                    signComment: snap.signComment ?? "",
                    song: snap.song ?? SongTag(),
                    frameTiming: snap.frameTiming,
                    karaoke: snap.karaoke
                )
            }
        }

        let baseStyle = preset?.assStyleOptions ?? .default
        let baselineOpts = SubtitleExportOptions(
            videoWidth: width,
            videoHeight: height,
            title: baseline.title,
            assStyle: baseStyle,
            assStyleProfile: baseline.carriesTypography ? baseline.styleProfile : preset?.assStyleProfile
        )
        let currentOpts = SubtitleExportOptions(
            videoWidth: width,
            videoHeight: height,
            title: session.episodeTitle,
            assStyle: baseStyle,
            assStyleProfile: preset?.assStyleProfile
        )
        let baselineScript = ASSExporter.render(toExportable(baseline.cues), options: baselineOpts)
        let currentScript = ASSExporter.render(toExportable(currentCues), options: currentOpts)

        return RenderedSubtitleQCSheetRequest(
            episodeTitle: session.episodeTitle,
            primaryLabel: "Current Episode",
            primaryScript: currentScript,
            baselineLabel: baseline.title,
            baselineScript: baselineScript,
            canvasWidth: width,
            canvasHeight: height,
            fontAttachmentPaths: [],
            mediaURL: mediaURL,
            initialTab: .visualDiff
        )
    }

    @discardableResult
    func copyCheckpointPatchNotes(in session: EpisodeCheckpointsSession) -> Bool {
        guard let markdown = checkpointPatchNotesMarkdown(for: session) else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(markdown, forType: .string)
    }

    func exportCheckpointPatchNotes(in session: EpisodeCheckpointsSession) {
        guard let baseline = session.baseline, let markdown = checkpointPatchNotesMarkdown(for: session) else { return }
        let panel = NSSavePanel()
        panel.title = "Export v2 Patch Notes"
        panel.message = "Save Markdown v2 patch notes comparing \(session.episodeTitle) against \(baseline.title)."
        panel.nameFieldStringValue = CheckpointPatchNotesFormatter.suggestedFilename(episodeTitle: session.episodeTitle)
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { [weak session] in
            do {
                try await BackgroundIO.run {
                    try markdown.write(to: url, atomically: true, encoding: .utf8)
                }
                session?.errorMessage = nil
            } catch {
                session?.errorMessage = "Couldn’t save v2 patch notes. \(error.localizedDescription)"
            }
        }
    }

    /// **Compare with .zgmfx Bundle…**: the same panel as the import flow, read-only.
    func presentCheckpointZGMFXComparison(in session: EpisodeCheckpointsSession) {
        let panel = NSOpenPanel()
        panel.title = "Compare with .zgmfx Bundle"
        panel.message = "Choose a .zgmfx bundle to compare with \(session.episodeTitle). The bundle isn’t changed."
        panel.prompt = "Compare"
        panel.allowedContentTypes = [.zgmfxBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        compareCheckpointBaseline(zgmfxAt: url, in: session)
    }

    /// Reads the bundle off the main actor through `ZGMFXBundle.read` (symlink and path guards included)
    /// and turns its cues and typography into an in-memory baseline.
    func compareCheckpointBaseline(zgmfxAt url: URL, in session: EpisodeCheckpointsSession) {
        let kind = session.scope.sourceKind
        startCheckpointBaselineLoad(in: session) {
            let bundle = try await BackgroundIO.run { try ZGMFXBundle.read(from: url) }
            return CheckpointBaseline(
                origin: .zgmfxBundle(url), title: url.lastPathComponent,
                createdAtMs: EpisodeCheckpoint.milliseconds(since1970: bundle.manifest.updatedAt),
                cues: bundle.checkpointCues.map { $0.representable(in: kind) },
                styleProfile: bundle.checkpointStyleProfile, carriesTypography: bundle.carriesTypography, songs: bundle.checkpointSongs
            )
        } failure: { error in
            "Couldn’t read the .zgmfx bundle. \(ZGMFXBundlePanels.describe(error))"
        }
    }

    private func startCheckpointBaselineLoad(
        in session: EpisodeCheckpointsSession,
        load: @escaping @MainActor () async throws -> CheckpointBaseline,
        failure: @escaping @MainActor (any Error) -> String
    ) {
        session.baselineTask?.cancel()
        session.isLoadingBaseline = true
        session.errorMessage = nil
        session.baselineTask = Task { [weak self, weak session] in
            do {
                let baseline = try await load()
                guard let self, let session, !Task.isCancelled, self.episodeCheckpoints === session else { return }
                session.isLoadingBaseline = false
                session.baseline = baseline
                session.diff = nil
                self.refreshCheckpointDiff(session)
            } catch {
                guard let session, !Task.isCancelled else { return }
                session.isLoadingBaseline = false
                session.errorMessage = failure(error)
            }
        }
    }

    // MARK: Diff

    /// Recomputes the Visual Diff off the main actor against the live cues and typography.
    func refreshCheckpointDiff(_ session: EpisodeCheckpointsSession) {
        guard let baseline = session.baseline, episodeCheckpoints === session else { return }
        guard isCheckpointScopeLive(session.scope) else {
            session.errorMessage = "This episode is no longer open, so it can’t be compared."
            return
        }
        let current = currentCheckpointCues(for: session.scope)
        let preset = checkpointPreset(for: session.scope)
        let currentProfile = preset?.assStyleProfile
        let options = CheckpointDiffOptions(compareStyleProfiles: baseline.carriesTypography && preset != nil)
        session.diffGeneration &+= 1
        let generation = session.diffGeneration
        session.isDiffing = true
        session.diffTask?.cancel()
        let scope = session.scope
        session.diffTask = Task { [weak self, weak session] in
            let songs = await self?.checkpointSongs(for: scope)
            let result = await Self.computeCheckpointDiff(
                baseline: baseline.cues, current: current,
                baselineProfile: baseline.styleProfile, currentProfile: currentProfile,
                baselineSongs: songs == nil ? nil : baseline.songs, currentSongs: songs ?? [], options: options
            )
            guard let session, !Task.isCancelled, session.diffGeneration == generation else { return }
            session.diff = result
            session.isDiffing = false
        }
    }

    @concurrent
    nonisolated static func computeCheckpointDiff(
        baseline: [CheckpointCueSnapshot],
        current: [CheckpointCueSnapshot],
        baselineProfile: ShowPresetASSStyleProfile?,
        currentProfile: ShowPresetASSStyleProfile?,
        baselineSongs: [ImportedKaraokeBlock]?,
        currentSongs: [ImportedKaraokeBlock],
        options: CheckpointDiffOptions
    ) async -> CheckpointDiffResult {
        CheckpointDiffEngine.diff(
            baseline: baseline, current: current,
            baselineStyleProfile: baselineProfile, currentStyleProfile: currentProfile,
            baselineSongs: baselineSongs, currentSongs: currentSongs, options: options
        )
    }

    // MARK: Restore (strictly manual, one ⌘Z step)

    /// **Restore Selected**: applies every checked row, the snapshot's typography when `restoreTypography`
    /// is on and its Song Blocks when `restoreSongs` is, as one undo step with redo. Rows whose cue changed since
    /// the preview are skipped. Returns the number of cues (plus typography and songs) changed.
    @discardableResult
    func applyCheckpointRestore(
        _ plan: CheckpointRestorePlan,
        restoreTypography: Bool,
        restoreSongs: Bool = false,
        in session: EpisodeCheckpointsSession,
        undoManager: UndoManager?
    ) -> Int {
        guard let baseline = session.baseline else { return 0 }
        var typography: CheckpointTypographyRestore?
        if restoreTypography, baseline.carriesTypography, let preset = checkpointPreset(for: session.scope),
           preset.assStyleProfile != baseline.styleProfile {
            typography = CheckpointTypographyRestore(
                presetUID: preset.uid, previous: preset.assStyleProfile, restored: baseline.styleProfile
            )
        }
        let source: String = switch baseline.origin {
        case .checkpoint: "Checkpoint"
        case .exportedMaster: "Last Exported Master"
        case .zgmfxBundle: ".zgmfx Bundle"
        }
        let what = plan.cueCount == 1 ? "Cue" : plan.cueCount > 1 ? "\(plan.cueCount) Cues" : typography == nil && restoreSongs ? "Song Blocks" : "ASS Typography"
        let actionName = "Restore \(what) from \(source)"

        let applied: Int
        switch session.scope {
        case .job(let jobUID):
            // A bundle cue recreated in this job must not reuse a UUID another job already holds.
            var resolved = plan
            resolved.recreations = plan.recreations.map { cue in
                var copy = cue
                if fetchCue(uid: cue.id) != nil { copy.id = UUID() }
                return copy
            }
            let songs = restoreSongs ? baseline.songs.flatMap { checkpointSongRestore($0, of: jobUID) } : nil
            applied = applyJobCheckpointRestore(
                resolved, jobUID: jobUID, typography: typography, songs: songs, actionName: actionName, undoManager: undoManager
            )
        case .subCompareSession(let sessionID):
            applied = applySubCompareCheckpointRestore(
                plan, sessionID: sessionID, typography: typography, actionName: actionName, undoManager: undoManager
            )
        }
        if applied > 0 { refreshCheckpointDiff(session) }
        return applied
    }

    /// Sets the Show Preset typography without its own undo entry (the restore registers one).
    @discardableResult
    private func applyCheckpointTypography(_ profile: ShowPresetASSStyleProfile?, presetUID: UUID) -> Bool {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }), preset.assStyleProfile != profile else {
            return false
        }
        updatePresetASSStyleProfile(profile, for: presetUID, registersUndo: false)
        invalidateExportContext()
        return true
    }

    // MARK: Extraction Job

    @discardableResult
    func applyJobCheckpointRestore(
        _ plan: CheckpointRestorePlan,
        jobUID: UUID,
        typography: CheckpointTypographyRestore?,
        songs: CheckpointSongRestore? = nil,
        actionName: String,
        undoManager: UndoManager?
    ) -> Int {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits() else { return 0 }
        guard fetchJob(uid: jobUID) != nil else { return 0 }
        let context = container.mainContext
        let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        var applied = CheckpointRestorePlan()
        var removedRecords: [CueEditState] = []
        for update in plan.updates {
            guard let cue = cues[update.id], CheckpointCueSnapshot(record: cue).hasSameState(as: update.expected) else { continue }
            guard cue.cueLocks.permits(
                text: update.restoresText,
                start: update.restoresTiming && update.expected.startMs != update.restored.startMs,
                end: update.restoresTiming && update.expected.endMs != update.restored.endMs
            ) else {
                lastBatchSkippedLockedCount += 1
                continue
            }
            cue.applyCheckpoint(update.restored, text: update.restoresText, timing: update.restoresTiming)
            applied.updates.append(update)
        }
        for expected in plan.removals {
            guard let cue = cues[expected.id], CheckpointCueSnapshot(record: cue).hasSameState(as: expected) else { continue }
            guard cue.cueLocks.permits(structural: true) else {
                lastBatchSkippedLockedCount += 1
                continue
            }
            removedRecords.append(CueEditState(cue))
            applied.removals.append(expected)
            context.delete(cue)
        }
        for snapshot in plan.recreations where cues[snapshot.id] == nil {
            context.insert(SubtitleCue(checkpoint: snapshot, jobUID: jobUID))
            applied.recreations.append(snapshot)
        }
        let typographyApplied = typography.map { applyCheckpointTypography($0.restored, presetUID: $0.presetUID) } ?? false
        guard !applied.isEmpty || typographyApplied || songs != nil else { return 0 }
        guard finishJobCheckpointChange(jobUID) else { return 0 }
        if let songs { putKaraokeSongs(songs.restored, of: jobUID) }

        let appliedTypography = typographyApplied ? typography : nil
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.revertJobCheckpointRestore(
                applied, removedRecords: removedRecords, jobUID: jobUID, typography: appliedTypography, songs: songs,
                actionName: actionName, undoManager: undoManager
            )
        }
        undoManager?.setActionName(actionName)
        return applied.cueCount + (typographyApplied ? 1 : 0) + (songs == nil ? 0 : 1)
    }

    private func revertJobCheckpointRestore(
        _ applied: CheckpointRestorePlan,
        removedRecords: [CueEditState],
        jobUID: UUID,
        typography: CheckpointTypographyRestore?,
        songs: CheckpointSongRestore?,
        actionName: String,
        undoManager: UndoManager?
    ) {
        guard flushPendingCueEdits() else { return }
        let context = container.mainContext
        let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        for update in applied.updates {
            cues[update.id]?.applyCheckpoint(update.expected, text: true, timing: true)
        }
        for snapshot in applied.recreations {
            if let cue = cues[snapshot.id] { context.delete(cue) }
        }
        for record in removedRecords where cues[record.uid] == nil {
            context.insert(record.makeCue())
        }
        if let typography { applyCheckpointTypography(typography.previous, presetUID: typography.presetUID) }
        guard finishJobCheckpointChange(jobUID) else { return }
        if let songs { putKaraokeSongs(songs.previous, of: jobUID) }

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.applyJobCheckpointRestore(
                applied, jobUID: jobUID, typography: typography, songs: songs, actionName: actionName, undoManager: undoManager
            )
        }
        undoManager?.setActionName(actionName)
    }

    private func finishJobCheckpointChange(_ jobUID: UUID) -> Bool {
        reindexCues(for: jobUID)
        do { try saveEditedModels() }
        catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return false
        }
        if let selected = selectedCueUID, fetchCue(uid: selected) == nil { selectedCueUID = nil }
        invalidateExportContext()
        syncMenuState()
        return true
    }

    // MARK: Sub Compare Session

    @discardableResult
    func applySubCompareCheckpointRestore(
        _ plan: CheckpointRestorePlan,
        sessionID: UUID,
        typography: CheckpointTypographyRestore?,
        actionName: String,
        undoManager: UndoManager?
    ) -> Int {
        lastBatchSkippedLockedCount = 0
        guard sessionID == subCompareSessionID else { return 0 }
        let before = subCompareRows
        var rows = before
        let positions = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var applied = CheckpointRestorePlan()
        for update in plan.updates {
            guard let position = positions[update.id],
                  CheckpointCueSnapshot(row: rows[position]).hasSameState(as: update.expected) else { continue }
            guard rows[position].cueLocks.permits(
                text: update.restoresText,
                start: update.restoresTiming && update.expected.startMs != update.restored.startMs,
                end: update.restoresTiming && update.expected.endMs != update.restored.endMs
            ) else {
                lastBatchSkippedLockedCount += 1
                continue
            }
            rows[position].applyCheckpoint(update.restored, text: update.restoresText, timing: update.restoresTiming)
            applied.updates.append(update)
        }
        var removedIDs = Set<UUID>()
        for expected in plan.removals {
            guard let position = positions[expected.id],
                  CheckpointCueSnapshot(row: rows[position]).hasSameState(as: expected) else { continue }
            guard rows[position].cueLocks.permits(structural: true) else {
                lastBatchSkippedLockedCount += 1
                continue
            }
            removedIDs.insert(expected.id)
            applied.removals.append(expected)
        }
        rows.removeAll { removedIDs.contains($0.id) }
        for snapshot in plan.recreations where positions[snapshot.id] == nil {
            let at = rows.firstIndex { $0.masterStartMs > snapshot.startMs } ?? rows.endIndex
            rows.insert(SubCompareRow(checkpoint: snapshot), at: at)
            applied.recreations.append(snapshot)
        }
        let typographyApplied = typography.map { applyCheckpointTypography($0.restored, presetUID: $0.presetUID) } ?? false
        guard !applied.isEmpty || typographyApplied else { return 0 }

        let rowsChanged = !applied.isEmpty
        if rowsChanged {
            for position in rows.indices { rows[position].rowIndex = position + 1 }
            if let selected = subCompareSelectedRowID, removedIDs.contains(selected),
               let index = before.firstIndex(where: { $0.id == selected }) {
                subCompareSelectedRowID = before[index...].first { !removedIDs.contains($0.id) }?.id ?? rows.last?.id
            }
            restoreSubCompareMasterRows(rows)
        }
        let after = subCompareRows
        let epoch = subCompareUndoEpoch
        let appliedTypography = typographyApplied ? typography : nil
        registerSubCompareCheckpointUndo(
            restoring: before, redoRows: after, rowsChanged: rowsChanged, sessionID: sessionID, epoch: epoch,
            typography: appliedTypography, isUndo: true, actionName: actionName, undoManager: undoManager
        )
        return applied.cueCount + (typographyApplied ? 1 : 0)
    }

    /// Whole-row snapshots like the other Sub Compare edits, guarded by the session undo epoch.
    /// Keep typography and cue changes together, including when a session is replaced.
    private func registerSubCompareCheckpointUndo(
        restoring rows: [SubCompareRow],
        redoRows: [SubCompareRow],
        rowsChanged: Bool,
        sessionID: UUID,
        epoch: UInt64,
        typography: CheckpointTypographyRestore?,
        isUndo: Bool,
        actionName: String,
        undoManager: UndoManager?
    ) {
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.subCompareUndoEpoch == epoch, model.subCompareSessionID == sessionID else { return }
            if rowsChanged {
                model.restoreSubCompareMasterRows(rows)
            }
            if let typography {
                model.applyCheckpointTypography(isUndo ? typography.previous : typography.restored, presetUID: typography.presetUID)
            }
            model.registerSubCompareCheckpointUndo(
                restoring: redoRows, redoRows: rows, rowsChanged: rowsChanged, sessionID: sessionID, epoch: epoch,
                typography: typography, isUndo: !isUndo, actionName: actionName, undoManager: undoManager
            )
        }
        undoManager?.setActionName(actionName)
    }
}

// MARK: - Record Mapping

extension CheckpointCueSnapshot {
    init(record cue: SubtitleCue) {
        self.init(
            id: cue.uid, index: cue.index, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText,
            secondaryText: cue.secondaryText, isItalic: cue.isItalic, zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom,
            isTypeset: cue.isTypeset, isNoise: cue.isNoise, isVerified: cue.isVerified,
            textApproved: cue.userApprovedText, timingApproved: cue.userApprovedTiming, speakerLabel: cue.sttSpeakerLabel,
            rawSpeakerTag: cue.sttRawSpeakerTag, textModified: cue.userModifiedText, timingModified: cue.userModifiedTiming, isSign: cue.isTaggedSign,
            signComment: cue.signComment, song: cue.song, frameTiming: cue.frameTiming,
            karaoke: cue.karaoke
        )
    }

    /// The Master track of a Sub Compare row (`isReviewed` is its verification state).
    init(row: SubCompareRow) {
        self.init(
            id: row.id, index: row.rowIndex, startMs: row.masterStartMs, endMs: row.masterEndMs, text: row.masterText,
            isItalic: row.masterIsItalic, zone: row.masterIsTopZone ? .top : .bottom, isVerified: row.isReviewed,
            textApproved: row.userApprovedText, timingApproved: row.userApprovedTiming, speakerLabel: row.speakerLabel,
            textModified: row.userModifiedText, timingModified: row.userModifiedTiming
        )
    }
}

extension SubtitleCue {
    /// A cue recreated from a checkpoint. OCR engine text starts as the restored text.
    convenience init(checkpoint cue: CheckpointCueSnapshot, jobUID: UUID) {
        self.init(
            uid: cue.id, jobUID: jobUID, index: cue.index, startMs: cue.startMs, endMs: cue.endMs,
            zoneRaw: cue.zone.rawValue, engineAText: cue.text, engineBText: "", editedText: cue.text,
            isItalic: cue.isItalic, secondaryText: cue.secondaryText ?? "", isNoise: cue.isNoise, isVerified: cue.isVerified
        )
        isTypeset = cue.isTypeset
        isSignMarked = cue.isSign
        signComment = cue.signComment ?? ""
        song = cue.song ?? SongTag()
        karaoke = cue.karaoke
        frameTiming = cue.frameTiming
        sttSpeakerLabel = cue.speakerLabel ?? ""
        sttRawSpeakerTag = cue.rawSpeakerTag ?? MOSSSpeakerMappingEngine.canonicalSource(for: sttSpeakerLabel) ?? ""
        userApprovedText = cue.textApproved
        userApprovedTiming = cue.timingApproved
        userModifiedText = cue.textModified
        userModifiedTiming = cue.timingModified
    }

    /// Writes one or both facets of `snapshot` (see `CheckpointCueSnapshot.restoringText/restoringTiming`).
    func applyCheckpoint(_ snapshot: CheckpointCueSnapshot, text: Bool, timing: Bool) {
        if text {
            editedText = snapshot.text
            secondaryText = snapshot.secondaryText ?? ""
            isItalic = snapshot.isItalic
            zoneRaw = snapshot.zone.rawValue
            isTypeset = snapshot.isTypeset
            isSignMarked = snapshot.isSign
            // Checkpoints from before sign tags say only `isTypeset` for an auto sign, which stays tagged.
            if !snapshot.isSign, !snapshot.isTypeset { isTypesetSweepProbe = false }
            signComment = snapshot.signComment ?? ""
            song = snapshot.song ?? SongTag()
            karaoke = snapshot.karaoke
            isNoise = snapshot.isNoise
            isVerified = snapshot.isVerified
            userApprovedText = snapshot.textApproved
            userModifiedText = snapshot.textModified
            // A checkpoint from before 19z says nothing about the tag, so the one of the line stays.
            if let tag = snapshot.rawSpeakerTag { sttRawSpeakerTag = tag }
            sttSpeakerLabel = snapshot.speakerLabel ?? ""
        }
        if timing {
            startMs = snapshot.startMs
            endMs = snapshot.endMs
            frameTiming = snapshot.frameTiming
            userApprovedTiming = snapshot.timingApproved
            userModifiedTiming = snapshot.timingModified
        }
    }
}

extension SubCompareRow {
    /// A Master row recreated from a checkpoint, with manual timing and no track cells (like a split row).
    init(checkpoint cue: CheckpointCueSnapshot) {
        self.init(
            id: cue.id, rowIndex: cue.index, cells: [:], status: .minorDiff, masterText: cue.text,
            masterStartMs: cue.startMs, masterEndMs: cue.endMs, masterIsItalic: cue.isItalic,
            masterIsTopZone: cue.zone == .top, timingSource: .manual, isReviewed: cue.isVerified,
            speakerLabel: cue.speakerLabel ?? "", userApprovedText: cue.textApproved, userApprovedTiming: cue.timingApproved
        )
        userModifiedText = cue.textModified
        userModifiedTiming = cue.timingModified
    }

    /// Writes one or both facets of `snapshot` to the Master track. Restored timing becomes a manual override.
    mutating func applyCheckpoint(_ snapshot: CheckpointCueSnapshot, text: Bool, timing: Bool) {
        if text {
            masterText = snapshot.text
            masterIsItalic = snapshot.isItalic
            masterIsTopZone = snapshot.zone == .top
            isReviewed = snapshot.isVerified
            userApprovedText = snapshot.textApproved
            userModifiedText = snapshot.textModified
            speakerLabel = snapshot.speakerLabel ?? ""
        }
        if timing {
            if masterStartMs != snapshot.startMs || masterEndMs != snapshot.endMs { timingSource = .manual }
            masterStartMs = snapshot.startMs
            masterEndMs = max(snapshot.startMs, snapshot.endMs)
            userApprovedTiming = snapshot.timingApproved
            userModifiedTiming = snapshot.timingModified
        }
    }
}

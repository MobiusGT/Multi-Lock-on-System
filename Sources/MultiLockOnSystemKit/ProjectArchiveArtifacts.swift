import Darwin
import Foundation

extension ProjectArchiveEngine {
    /// Reserve manifest.json up front. The snapshot is the first charged payload.
    struct ArchiveBudget {
        let limits: SafeZipLimits
        var count = 1
        var bytes = 0

        mutating func reserve(_ path: String, bytes size: Int, fileLimit: Int = .max) throws {
            let maximum = min(limits.maxEntryCount, Int(UInt16.max) - 1)
            guard count < maximum else { throw SafeZipError.tooManyEntries(count: count + 1, limit: maximum) }
            let single = min(limits.maxSingleEntryBytes, fileLimit)
            guard size <= single else { throw SafeZipError.entryTooLarge(path: path, limit: single) }
            guard size <= limits.maxTotalUncompressedBytes - bytes else {
                throw SafeZipError.archiveTooLarge(limit: limits.maxTotalUncompressedBytes)
            }
            count += 1
            bytes += size
        }
    }

    struct SourceIdentity {
        let device: dev_t
        let inode: ino_t

        init?(_ path: String) {
            var info = stat()
            guard !path.isEmpty, stat(path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }

        func matches(_ url: URL) -> Bool {
            var info = stat()
            return stat(url.path, &info) == 0 && info.st_dev == device && info.st_ino == inode
        }
    }

    static func sourceIdentities(_ snapshot: ProjectArchiveStateSnapshot) -> [SourceIdentity] {
        let job = snapshot.job, session = snapshot.subCompareSession
        var paths = [job?.sourcePath, job?.companionVideoPath, job?.companionIFOPath, job?.companionSubPath,
                     job?.mediaSourceDescriptor?.primaryPath, session?.attachedVideoPath, session?.mediaSourceDescriptor?.primaryPath]
        paths += [job?.foreignReferenceConfig?.filePath, job?.mediaSourceDescriptor?.provenance?.originalBDMVRootPath,
                  session?.mediaSourceDescriptor?.provenance?.originalBDMVRootPath]
        for episode in snapshot.showPreset?.series?.episodes ?? [] {
            let item = episode.item
            paths += [item.primaryPath, item.companionVideoPath, item.companionIFOPath, item.companionSubPath]
        }
        paths += session?.tracks.map(\.sourcePath) ?? []
        return paths.compactMap { $0.flatMap(SourceIdentity.init) }
    }

    /// The current Show Preset as a project file would hold it, so local paths and images that never leave this Mac make no difference.
    static func isCurrent(_ archived: ArchivedShowPreset, signatures: [AcousticThemeSignature], files: [SafeZipEntry],
                          current: CurrentShowPreset, assets: URL) throws -> Bool {
        let source = ProjectArchiveStateSnapshot(showPreset: current.preset, themeSignatures: current.themeSignatures)
        let portable = try JSONDecoder().decode(ProjectArchiveStateSnapshot.self,
                                                from: portableJSON(encodeJSON(portableSnapshot(source))))
        guard var preset = portable.showPreset else { return false }
        preset.createdAtMs = archived.createdAtMs
        if archived.cleanCopy == nil { preset.cleanCopy = nil } // An older file knows nothing about it.
        func sorted(_ values: [AcousticThemeSignature]) -> [AcousticThemeSignature] { values.sorted { $0.label < $1.label } }
        guard preset == archived, sorted(portable.themeSignatures) == sorted(signatures) else { return false }
        let images = Dictionary(files.map { ($0.path, $0.data) }, uniquingKeysWith: { first, _ in first })
        let directory = StyleSampleStorage.presetDirectory(rootDirectory: assets, presetUID: archived.uid)
        return try presetPaths(archived).allSatisfy { path in
            let file = directory.appending(path: String(path.dropFirst("preset_assets/".count)))
            return (try? SafeFiles.read(file, limit: maxPresetAssetBytes)) == images[path]
        }
    }

    static func requireUnique(_ ids: [UUID]) throws {
        guard Set(ids).count == ids.count else { throw ProjectArchiveError.corruptSnapshot("Duplicate cue or record ID.") }
    }

    static func validateOwnership(_ snapshot: ProjectArchiveStateSnapshot, projectID: UUID) throws {
        if let job = snapshot.job {
            guard job.uid == projectID, job.presetUID == snapshot.showPreset?.uid,
                  snapshot.cues.allSatisfy({ $0.jobUID == job.uid }) else {
                throw ProjectArchiveError.corruptSnapshot("Inconsistent job, cue or Show Preset ownership.")
            }
        } else {
            guard snapshot.subCompareSession?.id == projectID, snapshot.cues.isEmpty,
                  snapshot.showPreset == nil, snapshot.karaokeState == nil else {
                throw ProjectArchiveError.corruptSnapshot("Invalid Sub Compare project owner.")
            }
        }
        guard snapshot.showPreset != nil || snapshot.themeSignatures.isEmpty else {
            throw ProjectArchiveError.corruptSnapshot("Theme signatures require a Show Preset.")
        }
        try requireUnique(snapshot.cues.map(\.uid))
        if let session = snapshot.subCompareSession {
            try requireUnique(session.rows.map(\.id))
            try requireUnique(session.tracks.map(\.id))
            try requireUnique(session.originalCCCues.map(\.id))
            for track in session.tracks { try requireUnique(track.cues.map(\.id)) }
        }
    }

    static func presetPaths(_ preset: ArchivedShowPreset) throws -> Set<String> {
        var paths = Set<String>()
        for character in preset.characterSheet?.characters ?? [] {
            guard let name = character.faceThumbnailFilename else { continue }
            guard CharacterSheetEntry.validatedThumbnailFilename(name) == name else {
                throw ProjectArchiveError.unsafeArchivePath(name)
            }
            paths.insert(presetCharactersPrefix + name)
        }
        for sample in preset.styleSamples {
            let name = sample.filename
            guard !name.hasPrefix("."), !name.contains(".."), !name.contains("/"),
                  !name.contains("\\"), !name.contains("\0"), name.lowercased().hasSuffix(".png") else {
                throw ProjectArchiveError.unsafeArchivePath(name)
            }
            paths.insert(presetSamplesPrefix + name)
        }
        guard Set(paths.map { $0.lowercased() }).count == paths.count else {
            throw ProjectArchiveError.corruptSnapshot("Colliding preset asset filenames.")
        }
        return paths
    }

    static func validateAsset(_ path: String, data: Data) throws {
        let valid = path.hasPrefix(presetCharactersPrefix)
            ? CharacterThumbnailStorage.validPNG(data) : StyleSampleStorage.validPNG(data)
        guard data.count <= maxPresetAssetBytes, valid else { throw ProjectArchiveError.corruptSnapshot(path) }
    }

    /// A single lazy mapping includes IDs found only in an older checkpoint or deleted cue's notes.
    struct CueMap {
        let remapping: Bool
        private var mapped: [UUID: UUID] = [:]

        init(remapping: Bool) { self.remapping = remapping }

        mutating func id(_ old: UUID) -> UUID {
            guard remapping else { return old }
            if let known = mapped[old] { return known }
            let fresh = UUID()
            mapped[old] = fresh
            return fresh
        }

        mutating func bind(_ old: UUID, to new: UUID) { mapped[old] = new }

        mutating func updatePreset(_ preset: inout ArchivedShowPreset, projects: [UUID: UUID]) {
            if var series = preset.series {
                for i in series.karaokeBundles.indices {
                    if let old = series.karaokeBundles[i].sourceEpisodeID, let target = projects[old] {
                        series.karaokeBundles[i].sourceEpisodeID = target
                    }
                    if var block = series.karaokeBundles[i].songBlock {
                        updateBlock(&block)
                        series.karaokeBundles[i].songBlock = block
                    }
                }
                for i in series.templates.indices {
                    let old = series.templates[i].episodeID
                    series.templates[i].episodeID = projects[old] ?? old
                }
                preset.series = series
            }
            if let marks = preset.seasonSongMarks {
                preset.seasonSongMarks = SeasonSongMarks(marks.marks.map { mark in
                    var result = mark
                    result.episodeID = projects[mark.episodeID] ?? mark.episodeID
                    return result
                })
            }
        }

        mutating func updateBlock(_ block: inout ImportedKaraokeBlock) {
            guard remapping else { return }
            let pending = block.needsReapply
            var lines = block.lines
            for i in lines.indices {
                if let old = lines[i].sourceCueID { lines[i].sourceCueID = id(old) }
            }
            block.lines = lines
            block.needsReapply = pending
        }

        mutating func update(_ snapshot: inout ProjectArchiveStateSnapshot, project: UUID, preset: UUID?, session: UUID?) {
            let original = snapshot.job?.uid
            if var state = snapshot.karaokeState {
                func remap(_ link: KaraokeCueLink) -> KaraokeCueLink {
                    var updated = link
                    updated.cues = link.cues.map { id($0) }
                    return updated
                }
                state.cueLinks = state.cueLinks?.map(remap)
                if var tracks = state.tracks {
                    for i in tracks.indices { tracks[i].cueLinks = tracks[i].cueLinks?.map(remap) }
                    state.tracks = tracks
                }
                if var blocks = state.importedBlocks {
                    for i in blocks.indices { updateBlock(&blocks[i]) }
                    state.importedBlocks = blocks
                }
                snapshot.karaokeState = state
            }
            if var value = snapshot.showPreset, let original {
                updatePreset(&value, projects: [original: project])
                snapshot.showPreset = value
            }
            if var job = snapshot.job {
                if job.uid != project && !job.title.hasSuffix(" (Restored)") { job.title += " (Restored)" }
                job.uid = project
                job.presetUID = preset
                job.trackCueInclusionOverrides = job.trackCueInclusionOverrides.map { item in
                    .init(cueID: id(item.cueID), trackKind: item.trackKind, included: item.included)
                }
                for i in job.translationRevisions.indices {
                    job.translationRevisions[i].cueID = id(job.translationRevisions[i].cueID)
                }
                snapshot.job = job
            }
            for i in snapshot.cues.indices {
                snapshot.cues[i].jobUID = project
                snapshot.cues[i].uid = id(snapshot.cues[i].uid)
            }
            if let preset, let originalPreset = snapshot.showPreset, originalPreset.uid != preset {
                snapshot.showPreset?.uid = preset
                snapshot.showPreset?.name += " (Restored)"
                snapshot.job?.presetName = snapshot.showPreset?.name ?? ""
            }
            if let session { snapshot.subCompareSession?.id = session }
        }

        mutating func updateSession(_ session: inout SubCompareSession, originalJob: UUID?, project: UUID) {
            for i in session.tracks.indices {
                if let originalJob, session.tracks[i].sourceJobUID == originalJob {
                    session.tracks[i].sourceJobUID = project
                }
                for j in session.tracks[i].cues.indices {
                    session.tracks[i].cues[j].id = id(session.tracks[i].cues[j].id)
                }
            }
            for i in session.originalCCCues.indices { session.originalCCCues[i].id = id(session.originalCCCues[i].id) }
            if let selected = session.selectedRowID { session.selectedRowID = id(selected) }
            var verdicts: [UUID: WorkerConflictVerdict] = [:]
            for (old, verdict) in session.conflictVerdicts {
                let row = id(old)
                verdicts[row] = .init(rowID: row, recommendedTrack: verdict.recommendedTrack, confidence: verdict.confidence,
                                      mistranslationTracks: verdict.mistranslationTracks, rationale: verdict.rationale)
            }
            for i in session.rows.indices {
                session.rows[i].id = id(session.rows[i].id)
                session.rows[i].sourceCueIdentities = session.rows[i].sourceCueIdentities.map {
                    .init(trackID: $0.trackID, cueID: id($0.cueID))
                }
            }
            session.conflictVerdicts = verdicts
        }

        mutating func history(_ cues: inout [CheckpointCueSnapshot]) throws {
            try requireUnique(cues.map(\.id))
            for i in cues.indices { cues[i].id = id(cues[i].id) }
        }
    }

    /// Only these exact store layouts are portable. Migration conflicts keep their original leaf name.
    enum Artifact {
        case checkpoint(UUID), history(UUID), conflict(UUID), theater, progress, notes, frame

        init?(_ path: String) {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard let name = parts.last else { return nil }
            if parts.count == 3, parts[0] == "migration_conflicts", UUID(uuidString: parts[1]) != nil {
                if let id = EpisodeCheckpointStore.checkpointID(fromFilename: name) { self = .conflict(id) }
                else if [TheaterQCNoteStore.notesFilename, "theater_qc.json"].contains(name) { self = .theater }
                else if name == TheaterQCNoteStore.viewingProgressFilename { self = .progress }
                else if name == TranslatorNotesStore.filename { self = .notes }
                else if TheaterQCNoteStore.isSafeFrameFilename(name) { self = .frame }
                else { return nil }
                return
            }
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "checkpoints":
                guard let id = EpisodeCheckpointStore.checkpointID(fromFilename: name) else { return nil }
                self = .checkpoint(id)
            case "export_history":
                guard let id = EpisodeExportRecordStore.recordID(fromFilename: name) else { return nil }
                self = .history(id)
            case "qc_frames" where TheaterQCNoteStore.isSafeFrameFilename(name): self = .frame
            case "theater_qc" where name == TheaterQCNoteStore.notesFilename: self = .theater
            case "theater_qc" where name == TheaterQCNoteStore.viewingProgressFilename: self = .progress
            case "translator_notes" where name == TranslatorNotesStore.filename: self = .notes
            default: return nil
            }
        }

        var limit: Int {
            switch self {
            case .checkpoint, .conflict: EpisodeCheckpointStore.fileLimit
            case .history: EpisodeExportRecordStore.fileLimit
            case .theater: TheaterQCNoteStore.notesFileLimit
            case .frame: TheaterQCNoteStore.frameFileLimit
            case .notes: TranslatorNotesStore.fileLimit
            case .progress: TheaterQCNoteStore.viewingProgressFileLimit
            }
        }

        func process(_ data: Data, ids: inout CueMap) throws -> Data {
            let invalid = ProjectArchiveError.corruptSnapshot("Invalid project artifact or record ID.")
            guard data.count <= limit else { throw invalid }
            let decoder = JSONDecoder()
            switch self {
            case .conflict(let uid):
                let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let kind: Artifact = fields?["cues"] != nil ? .checkpoint(uid) : .history(uid)
                return try kind.process(data, ids: &ids)
            case .checkpoint(let uid):
                var value = try decoder.decode(EpisodeCheckpoint.self, from: data)
                guard value.id == uid else { throw invalid }
                try ids.history(&value.cues)
                if ids.remapping {
                    if var blocks = value.karaokeBlocks {
                        for i in blocks.indices { ids.updateBlock(&blocks[i]) }
                        value.karaokeBlocks = blocks
                    }
                    return try EpisodeCheckpointStore.encode(value)
                }
            case .history(let uid):
                var value = try decoder.decode(EpisodeExportRecord.self, from: data)
                guard value.id == uid else { throw invalid }
                try ids.history(&value.cuesSnapshot)
                if ids.remapping {
                    value.masteringFingerprint = nil
                    value.sourceFingerprint = nil
                    value.verificationReport = nil
                    value.verificationStatus = .unverifiedExported
                    return try EpisodeExportRecordStore.encode(value)
                }
            case .theater:
                decoder.dateDecodingStrategy = .custom(TheaterQCNoteStore.decodeDate)
                var notes = try decoder.decode([TheaterQCNote].self, from: data)
                try requireUnique(notes.map(\.id))
                if ids.remapping {
                    for i in notes.indices {
                        if let old = notes[i].cueID { notes[i].cueID = ids.id(old) }
                    }
                    let encoder = JSONEncoder()
                    encoder.dateEncodingStrategy = .custom(TheaterQCNoteStore.encodeDate)
                    return try encoder.encode(notes)
                }
            case .notes:
                var notes = try decoder.decode([TranslatorNoteRecord].self, from: data)
                try requireUnique(notes.map(\.id))
                if ids.remapping {
                    for i in notes.indices {
                        notes[i].id = UUID()
                        notes[i].cueID = ids.id(notes[i].cueID)
                    }
                    return try encodeJSON(notes)
                }
            case .progress:
                _ = try decoder.decode(TheaterQCViewingProgress.self, from: data)
            case .frame:
                guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw invalid }
            }
            return data
        }
    }

    static func collectPresetFiles(
        _ preset: ArchivedShowPreset, assetsRoot: URL, sources: [SourceIdentity], prefix: String = "preset_assets/",
        budget: inout ArchiveBudget, entries: inout [SafeZipEntry]
    ) throws {
        let directory = StyleSampleStorage.presetDirectory(rootDirectory: assetsRoot, presetUID: preset.uid)
        for path in try presetPaths(preset).sorted() {
            let relative = String(path.dropFirst("preset_assets/".count))
            let file = directory.appending(path: relative)
            try ProjectStorageLayout.checkDirectory(file.deletingLastPathComponent())
            var info = stat()
            guard lstat(file.path, &info) == 0 else {
                if errno == ENOENT { continue }
                throw CocoaError(.fileReadNoPermission)
            }
            if sources.contains(where: { $0.matches(file) }) { continue }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
                throw ProjectArchiveError.unsafeArchivePath(path)
            }
            try budget.reserve(prefix + relative, bytes: Int(info.st_size), fileLimit: maxPresetAssetBytes)
            let data = try SafeFiles.read(file, limit: Int(info.st_size))
            try validateAsset(path, data: data)
            entries.append(SafeZipEntry(path: prefix + relative, data: data, compressionMethod: .stored))
        }
    }

    static func collectProjectFiles(
        _ directory: URL, sources: [SourceIdentity], prefix: String = projectsDirPrefix,
        budget: inout ArchiveBudget, entries: inout [SafeZipEntry]
    ) throws {
        guard try ProjectStorageLayout.checkDirectory(directory) else { return }
        var ids = CueMap(remapping: false)
        let fm = FileManager.default
        var folders = ProjectStorageLayout.Folder.allCases.map(\.rawValue)
        let conflicts = directory.appending(component: "migration_conflicts")
        if try ProjectStorageLayout.checkDirectory(conflicts) {
            for name in try fm.contentsOfDirectory(atPath: conflicts.path) where UUID(uuidString: name) != nil {
                folders.append("migration_conflicts/" + name)
            }
        }
        for folder in folders {
            let root = directory.appending(path: folder)
            guard try ProjectStorageLayout.checkDirectory(root) else { continue }
            for name in try fm.contentsOfDirectory(atPath: root.path).sorted() {
                try Task.checkCancellation()
                let relative = folder + "/" + name
                guard let artifact = Artifact(relative) else { continue }
                let file = root.appending(component: name)
                if sources.contains(where: { $0.matches(file) }) { continue }
                var info = stat()
                guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
                    throw ProjectArchiveError.unsafeArchivePath(relative)
                }
                let path = prefix + relative
                var preflight = budget
                try preflight.reserve(path, bytes: Int(info.st_size), fileLimit: artifact.limit)
                let raw = try SafeFiles.read(file, limit: Int(info.st_size))
                let data = name.hasSuffix(".png") ? raw : try portableJSON(raw)
                try budget.reserve(path, bytes: data.count, fileLimit: artifact.limit)
                _ = try artifact.process(data, ids: &ids)
                let method: SafeZipCompressionMethod = name.hasSuffix(".png") ? .stored : .deflated
                entries.append(SafeZipEntry(path: path, data: data, compressionMethod: method))
            }
        }
    }
}

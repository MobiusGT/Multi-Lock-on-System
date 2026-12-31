import Foundation
import MultiLockOnSystemKit
import os
import UniformTypeIdentifiers

// MARK: - Uniform Type

extension UTType {
    /// v1.2.0 one-episode `.zgmfx` project package (declared in `Info.plist.in` `UTExportedTypeDeclarations`).
    static let zgmfxBundle = UTType(exportedAs: "com.mobiusgt.multi-lock-on-system.zgmfx", conformingTo: .package)
}

// MARK: - Local Persistence

/// JSON files under the asset root (`/tmp`-isolated whenever `APP_STORE` is set): per-job karaoke state,
/// per-preset OP/ED theme signatures, and OP/ED templates restored from `.zgmfx` bundles.
nonisolated struct ZGMFXLocalStore: Sendable {
    static let byteLimit = 64 * 1024 * 1024
    let rootDirectory: URL

    private var karaokeDirectory: URL { rootDirectory.appending(path: "karaoke_states", directoryHint: .isDirectory) }
    private var lastActiveKaraokeURL: URL { karaokeDirectory.appending(path: "last_active_job.json") }

    func karaokeStateURL(jobUID: UUID) -> URL {
        ProjectStorageLayout(baseURL: rootDirectory).karaokeStateURL(jobUID)
    }
    func signaturesURL(presetUID: UUID) -> URL {
        ProjectStorageLayout(baseURL: rootDirectory).signaturesURL(presetUID)
    }
    func templatesDirectory(presetUID: UUID) -> URL {
        rootDirectory.appending(path: "zgmfx_templates/\(presetUID.uuidString)", directoryHint: .isDirectory)
    }

    func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Self.readRegularFile(url, limit: Self.byteLimit)
        else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Reads a regular file no larger than `limit` bytes.
    static func readRegularFile(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? 0) <= limit else {
            throw CocoaError(.fileReadTooLarge, userInfo: [NSFilePathErrorKey: url.path])
        }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// Atomic, owner-only write. A nil value removes the file.
    func write<T: Encodable>(_ value: T?, to url: URL) throws {
        guard let value else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private struct LastActivePointer: Codable { var jobUID: UUID }

    /// Saves (or, when empty, removes) one job's karaoke state and marks the job as last active.
    /// - Parameter isActive: 19d-3b: false for songs that were changed in Sub Review, so the Karaoke page still opens at its own job.
    func saveKaraokeState(_ state: ZGMFXKaraokeState?, jobUID: UUID, isActive: Bool = true) throws {
        let isEmpty = state.map {
            $0.tracks?.isEmpty != false && $0.rawLyrics.isEmpty && $0.rawTranslation.isEmpty && $0.document == nil && $0.importedBlocks?.isEmpty != false
        } ?? true
        try write(isEmpty ? nil : state, to: karaokeStateURL(jobUID: jobUID))
        if !isEmpty, isActive { try write(LastActivePointer(jobUID: jobUID), to: lastActiveKaraokeURL) }
    }

    func loadKaraokeState(jobUID: UUID) -> ZGMFXKaraokeState? {
        read(ZGMFXKaraokeState.self, from: karaokeStateURL(jobUID: jobUID))
    }

    func lastActiveKaraokeJobUID() -> UUID? {
        read(LastActivePointer.self, from: lastActiveKaraokeURL)?.jobUID
    }

    func loadSignatures(presetUID: UUID) -> [AcousticThemeSignature] {
        read([AcousticThemeSignature].self, from: signaturesURL(presetUID: presetUID)) ?? []
    }

    /// All signatures of a Show Preset, with the ones its series has in place of older ones with the same label.
    func signatures(of preset: ArchivedShowPreset) -> [AcousticThemeSignature] {
        var signatures = loadSignatures(presetUID: preset.uid)
        for entry in preset.series?.audioSignatures ?? [] {
            signatures.removeAll { $0.label.caseInsensitiveCompare(entry.signature.label) == .orderedSame }
            signatures.append(entry.signature)
        }
        return signatures
    }

    /// Replaces signatures with the same label (case-insensitive) and appends the rest.
    @discardableResult
    func mergeSignatures(_ incoming: [AcousticThemeSignature], presetUID: UUID) throws -> [AcousticThemeSignature] {
        var merged = loadSignatures(presetUID: presetUID)
        for signature in incoming {
            merged.removeAll { $0.label.caseInsensitiveCompare(signature.label) == .orderedSame }
            merged.append(signature)
        }
        try write(merged.isEmpty ? nil : merged, to: signaturesURL(presetUID: presetUID))
        return merged
    }
}

/// Coalesces karaoke state writes on `AppModel.sessionFiles` so typing never blocks the main actor and
/// at most one drain is queued; the termination path's `sessionFiles.sync {}` flushes it.
nonisolated final class KaraokeStateWriteQueue: Sendable {
    private let pending = OSAllocatedUnfairLock<[UUID: ZGMFXKaraokeState?]>(initialState: [:])

    func enqueue(_ state: ZGMFXKaraokeState?, jobUID: UUID, store: ZGMFXLocalStore, on queue: DispatchQueue) {
        let needsDrain = pending.withLock { pending in
            defer { pending[jobUID] = .some(state) }
            return pending.isEmpty
        }
        guard needsDrain else { return }
        queue.async { [self] in
            let batch = pending.withLock { pending in
                defer { pending.removeAll() }
                return pending
            }
            for (jobUID, state) in batch {
                try? store.saveKaraokeState(state, jobUID: jobUID)
            }
        }
    }
}

// MARK: - Off-Main Media Work

nonisolated enum ZGMFXMediaWork {
    /// Decodes `[startMs, endMs)` (or the whole file) of one audio track as 16 kHz mono `Float` PCM.
    @concurrent
    static func extractPCM(
        ffmpegPath: String,
        mediaURL: URL,
        audioTrackIndex: Int,
        startMs: Int? = nil,
        endMs: Int? = nil
    ) async throws -> [Float] {
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath) else { throw ZGMFXError.missingFFmpeg }
        guard FileManager.default.fileExists(atPath: mediaURL.path) else { throw ZGMFXError.missingMedia }
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-protocol_whitelist", "file,pipe"]
        if let startMs { args += ["-ss", String(format: "%.3f", Double(max(0, startMs)) / 1000)] }
        if let startMs, let endMs { args += ["-t", String(format: "%.3f", Double(max(1, endMs - startMs)) / 1000)] }
        args += [
            "-i", mediaURL.path,
            "-map", "0:a:\(max(0, audioTrackIndex))?",
            "-vn", "-sn", "-dn",
            "-ac", "1", "-ar", String(AcousticThemeFingerprint.sampleRate),
            "-f", "f32le", "pipe:1",
        ]
        // 4 hours of 16 kHz mono Float32.
        let limit = 4 * 3_600 * AcousticThemeFingerprint.sampleRate * MemoryLayout<Float>.size
        let output = try await LocalProcessBox().run(executable: ffmpegPath, arguments: args, stdoutLimit: limit)
        guard output.status == 0, !output.stdout.isEmpty else { throw ZGMFXError.ffmpegFailed(output.detail) }
        try Task.checkCancellation()
        let data = output.stdout
        let count = data.count / MemoryLayout<Float>.size
        return [Float](unsafeUninitializedCapacity: count) { buffer, initialized in
            initialized = data.copyBytes(to: buffer) / MemoryLayout<Float>.size
        }
    }

    @concurrent
    static func mediaFingerprint(path: String, durationMs: Int) async -> ZGMFXMediaFingerprint? {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
        return try? ZGMFXMediaFingerprint.make(fileURL: URL(fileURLWithPath: path), durationMs: durationMs)
    }
}

nonisolated enum ZGMFXError: LocalizedError, Equatable {
    case incompatible
    case missingFFmpeg
    case missingMedia
    case ffmpegFailed(String)
    case invalidSpan
    case noSignatures

    var errorDescription: String? {
        switch self {
        case .incompatible: "This .zgmfx bundle belongs to a different show and can't be applied to this episode."
        case .missingFFmpeg: "FFmpeg is required to fingerprint OP/ED themes. Install it in Settings → Dependencies."
        case .missingMedia: "The episode's media file is missing."
        case .ffmpegFailed(let detail): "FFmpeg couldn't decode the audio. \(detail)"
        case .invalidSpan: "Choose a theme span between 5 seconds and 5 minutes long."
        case .noSignatures: "Create an OP or ED theme signature before detecting themes."
        }
    }
}

// MARK: - .zgmfx Import / Export / Sync / Theme Match

extension AppModel {
    var zgmfxStore: ZGMFXLocalStore { ZGMFXLocalStore(rootDirectory: presetAssetsRootDirectory) }

    private func preset(uid: UUID?) -> ShowPreset? {
        guard let uid else { return nil }
        return fetchPresets().first { $0.uid == uid }
    }

    private var appVersionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0"
    }

    // MARK: Export

    /// Snapshots the job's preset, cues, chapters, flags, karaoke state, OP/ED templates and theme
    /// signatures on the main actor, then reads templates and writes the bundle off the main actor.
    func exportZGMFXBundle(for job: ExtractionJob, to url: URL) async throws {
        let preset = preset(uid: job.presetUID)
        let cueSheet = ZGMFXCueSheet(cues: fetchCues(for: job.uid).map(ZGMFXCue.init(record:)), chapters: job.probedChapters)
        let zgmfxPreset = preset.map {
            ZGMFXPreset(
                name: $0.name, honorificsPolicy: $0.honorificsPolicy,
                snapshot: $0.snapshot, characterVoiceNotes: $0.characterVoiceNotes
            )
        }
        let liveKaraoke = karaokeJobUID == job.uid ? currentKaraokeState() : nil
        // 19d-3b: a song that was changed a moment ago may still be on its way to the disk.
        await BackgroundIO.run { [sessionFiles] in sessionFiles.sync {} }
        let templatePaths = [("opening", preset?.openingTemplateASSPath), ("ending", preset?.endingTemplateASSPath)]
        let seriesSignatures = preset?.series.audioSignatures.map(\.signature) ?? []
        let store = zgmfxStore
        let jobUID = job.uid
        let presetUID = preset?.uid
        let mediaPath = job.effectiveMediaPath
        let durationMs = Int((job.durationSeconds * 1000).rounded())
        let createdAt = job.createdAt
        let appVersion = appVersionString

        let fingerprint = await ZGMFXMediaWork.mediaFingerprint(path: mediaPath, durationMs: durationMs)
        try await BackgroundIO.run {
            let templates = templatePaths.compactMap { role, path -> ZGMFXTemplateFile? in
                guard let path, !path.isEmpty else { return nil }
                let ext = (path as NSString).pathExtension.lowercased()
                guard ["ass", "ssa"].contains(ext),
                      let data = try? ZGMFXLocalStore.readRegularFile(URL(fileURLWithPath: path), limit: ZGMFXBundle.maxFileBytes)
                else { return nil }
                return ZGMFXTemplateFile(filename: "\(role).\(ext)", contents: data)
            }
            var mergedSignatures = presetUID.map(store.loadSignatures(presetUID:)) ?? []
            for sig in seriesSignatures {
                mergedSignatures.removeAll { $0.label.caseInsensitiveCompare(sig.label) == .orderedSame }
                mergedSignatures.append(sig)
            }
            let bundle = ZGMFXBundle(
                manifest: ZGMFXManifest(
                    episodeID: jobUID, showID: presetUID, createdAt: createdAt, updatedAt: .now,
                    sourceMediaFingerprint: fingerprint, appVersion: appVersion
                ),
                preset: zgmfxPreset,
                cueSheet: cueSheet,
                karaoke: liveKaraoke ?? store.loadKaraokeState(jobUID: jobUID),
                templates: templates,
                signatures: mergedSignatures
            )
            try bundle.write(to: url)
        }
    }

    // MARK: Inspect

    /// Reads and validates a bundle off the main actor and detects how it applies to `targetJob`.
    /// A target with no show assigned yet defaults to `.seasonCarryover`.
    func inspectZGMFXBundle(at url: URL, for targetJob: ExtractionJob) async throws -> (ZGMFXBundle, ZGMFXSyncMode) {
        let mediaPath = targetJob.effectiveMediaPath
        let durationMs = Int((targetJob.durationSeconds * 1000).rounded())
        let episodeID = targetJob.uid
        let showID = targetJob.presetUID
        let bundle = try await BackgroundIO.run { try ZGMFXBundle.read(from: url) }
        let fingerprint = await ZGMFXMediaWork.mediaFingerprint(path: mediaPath, durationMs: durationMs)
        let target = ZGMFXSyncTarget(episodeID: episodeID, showID: showID, sourceMediaFingerprint: fingerprint)
        var mode = ZGMFXSyncDetector.detect(manifest: bundle.manifest, target: target)
        if mode == .incompatible, showID == nil,
           (1...ZGMFXManifest.currentSchemaVersion).contains(bundle.manifest.schemaVersion)
        {
            mode = .seasonCarryover
        }
        return (bundle, mode)
    }

    // MARK: Apply

    /// `.sameEpisodeFullImport` restores cues, chapters, karaoke, preset, glossary and templates (cue
    /// replacement is undoable). `.seasonCarryover` merges glossary, custom honorifics, templates and
    /// signatures into the show preset without touching episode cues, assigning it when the job had none.
    /// Both modes adopt the bundle's ASS typography as one undoable step; bundles without it keep local styles.
    func applyZGMFXBundle(
        _ bundle: ZGMFXBundle,
        mode: ZGMFXSyncMode,
        to job: ExtractionJob,
        undoManager: UndoManager? = nil
    ) async throws {
        guard mode != .incompatible else { throw ZGMFXError.incompatible }
        guard flushPendingCueEdits() else { throw CocoaError(.fileWriteUnknown) }
        let payload = mode.payload
        let presetRecord = resolveZGMFXPreset(bundle: bundle, job: job, fullRestore: payload.contains(.preset))
        let store = zgmfxStore

        if let presetRecord {
            let presetUID = presetRecord.uid
            let templates = payload.contains(.templates) ? bundle.templates : []
            let signatures = payload.contains(.signatures) ? bundle.signatures : []
            let written: [String: String] = try await BackgroundIO.run {
                if !signatures.isEmpty { try store.mergeSignatures(signatures, presetUID: presetUID) }
                guard !templates.isEmpty else { return [:] }
                let directory = store.templatesDirectory(presetUID: presetUID)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var roles: [String: String] = [:]
                for template in templates {
                    let destination = directory.appending(path: template.filename)
                    try template.contents.write(to: destination, options: .atomic)
                    let stem = (template.filename as NSString).deletingPathExtension.lowercased()
                    if ["opening", "ending"].contains(stem), ["ass", "ssa"].contains(destination.pathExtension.lowercased()) {
                        roles[stem] = destination.path
                    }
                }
                return roles
            }
            try Task.checkCancellation()
            if let opening = written["opening"] { presetRecord.openingTemplateASSPath = opening }
            if let ending = written["ending"] { presetRecord.endingTemplateASSPath = ending }
            if !signatures.isEmpty {
                var series = presetRecord.series
                var changedSeries = false
                for sig in signatures {
                    if let slot = ThemeSlot.parse(label: sig.label),
                       series.audioSignatureRecord(slot) == nil {
                        series.setAudioSignature(sig, for: slot)
                        changedSeries = true
                    }
                }
                if changedSeries { presetRecord.series = series }
            }
            if job.presetUID == nil || payload.contains(.preset) {
                job.presetUID = presetRecord.uid
                job.presetName = presetRecord.name
            }
            if let typography = bundle.preset?.assStyleProfile(applying: payload),
               presetRecord.assStyleProfile != typography
            {
                updatePresetASSStyleProfile(
                    typography, for: presetRecord.uid, actionName: "Adopt .zgmfx Typography", undoManager: undoManager
                )
            }
            if let credits = bundle.preset?.staffCredits(applying: payload),
               presetRecord.staffCredits != credits
            {
                updatePresetStaffCredits(credits, for: presetRecord.uid, undoManager: undoManager)
            }
            if let template = bundle.preset?.exportFilenameTemplate(applying: payload),
               presetRecord.exportFilenameTemplate != template
            {
                updatePresetExportFilenameTemplate(template, for: presetRecord.uid, undoManager: undoManager)
            }
        }

        if payload.contains(.cues) {
            try replaceZGMFXCues(bundle.cueSheet, for: job.uid, undoManager: undoManager)
        } else {
            try container.mainContext.save()
        }

        if payload.contains(.karaoke), let karaoke = bundle.karaoke {
            let jobUID = job.uid
            try await BackgroundIO.run { try store.saveKaraokeState(karaoke, jobUID: jobUID) }
            subReviewTools.songs.forget(jobUID)
            if karaokeJobUID == jobUID { applyKaraokeState(karaoke) }
        }
    }

    /// Finds the bundle's show preset locally, else the job's preset, else creates one from the bundle.
    /// Full restore overwrites preset fields; carryover only merges glossary and custom honorifics.
    private func resolveZGMFXPreset(bundle: ZGMFXBundle, job: ExtractionJob, fullRestore: Bool) -> ShowPreset? {
        guard let incoming = bundle.preset else { return preset(uid: bundle.manifest.showID) ?? preset(uid: job.presetUID) }
        let snapshot = incoming.snapshot
        let incomingSheet = incoming.effectiveCharacterSheet.strippingLocalThumbnailFilenames()
        if let existing = preset(uid: bundle.manifest.showID) ?? preset(uid: job.presetUID) {
            if fullRestore {
                existing.sourceLanguage = snapshot.sourceLanguage
                existing.subtitleOCRLanguage = snapshot.subtitleOCRLanguage
                existing.bottomZone = snapshot.bottomZone
                existing.hasTopZone = snapshot.hasTopZone
                existing.topZone = snapshot.topZone
                existing.exclusionMasks = snapshot.exclusionMasks
                existing.timingRules = snapshot.timingRules
                existing.skipOPEDChaptersInOCR = snapshot.skipOPEDChaptersInOCR
                existing.glossaryEntries = snapshot.glossaryEntries
                existing.customHonorifics = snapshot.customHonorifics
                existing.honorificsPolicy = incoming.honorificsPolicy
                if !incomingSheet.isEmpty {
                    // Preserve any locally captured face thumbnail filenames when restoring matching characters.
                    let localByID = Dictionary(uniqueKeysWithValues: existing.characterSheet.characters.map { ($0.id, $0.faceThumbnailFilename) })
                    let localByName = Dictionary(
                        existing.characterSheet.characters.map { ($0.canonicalName.lowercased(), $0.faceThumbnailFilename) },
                        uniquingKeysWith: { first, _ in first }
                    )
                    var restored = incomingSheet
                    for idx in restored.characters.indices {
                        let entry = restored.characters[idx]
                        restored.characters[idx].faceThumbnailFilename =
                            localByID[entry.id] ?? localByName[entry.canonicalName.lowercased()] ?? nil
                    }
                    existing.characterSheet = restored
                }
                if let incomingTM = incoming.translationMemory, !incomingTM.isEmpty {
                    existing.translationMemory = incomingTM
                }
                if let incomingOCR = incoming.ocrCorrectionMemory, !incomingOCR.isEmpty {
                    existing.ocrCorrectionMemory = incomingOCR
                }
                if let songs = incoming.seasonSongMarks, !songs.isEmpty { existing.seasonSongMarks = songs }
                if let noise = incoming.showNoise { existing.showNoise = noise }
                if var series = incoming.series {
                    series.addEpisodes(existing.series.episodes)
                    existing.series = series
                }
            } else {
                existing.glossaryEntries = Self.mergedByKey(existing.glossaryEntries, snapshot.glossaryEntries) {
                    $0.term.lowercased()
                }
                existing.customHonorifics = Self.mergedByKey(existing.customHonorifics, snapshot.customHonorifics) {
                    $0.suffix.lowercased()
                }
                if !incomingSheet.isEmpty {
                    existing.characterSheet = existing.characterSheet.mergingCarryover(from: incomingSheet)
                }
                if let incomingTM = incoming.translationMemory, !incomingTM.isEmpty {
                    existing.translationMemory = existing.translationMemory.mergingCarryover(from: incomingTM)
                }
                if let incomingOCR = incoming.ocrCorrectionMemory, !incomingOCR.isEmpty {
                    existing.ocrCorrectionMemory = existing.ocrCorrectionMemory.mergingCarryover(from: incomingOCR)
                }
                if let songs = incoming.seasonSongMarks, !songs.isEmpty {
                    existing.seasonSongMarks = existing.seasonSongMarks.mergingCarryover(from: songs)
                }
                if let noise = incoming.showNoise { existing.showNoise = existing.showNoise.mergingCarryover(from: noise) }
                if let series = incoming.series { existing.series = existing.series.mergingCarryover(from: series) }
            }
            return existing
        }
        let created = ShowPreset(
            uid: bundle.manifest.showID ?? UUID(), name: freePresetName(incoming.name), sourceLanguage: snapshot.sourceLanguage,
            subtitleOCRLanguage: snapshot.subtitleOCRLanguage,
            hasTopZone: snapshot.hasTopZone, bottomZone: snapshot.bottomZone, topZone: snapshot.topZone,
            exclusionMasks: snapshot.exclusionMasks, timingRules: snapshot.timingRules,
            glossaryEntries: snapshot.glossaryEntries
        )
        created.skipOPEDChaptersInOCR = snapshot.skipOPEDChaptersInOCR
        created.customHonorifics = snapshot.customHonorifics
        created.assStyleProfile = snapshot.assStyleProfile
        if let credits = snapshot.staffCredits, !credits.isEmpty {
            created.staffCredits = credits
        }
        created.exportFilenameTemplate = snapshot.exportFilenameTemplate
        if let incomingTM = snapshot.translationMemory, !incomingTM.isEmpty {
            created.translationMemory = incomingTM
        }
        if let incomingOCR = snapshot.ocrCorrectionMemory, !incomingOCR.isEmpty {
            created.ocrCorrectionMemory = incomingOCR
        }
        if let songs = snapshot.seasonSongMarks, !songs.isEmpty { created.seasonSongMarks = songs }
        if let noise = snapshot.showNoise { created.showNoise = noise }
        if let series = snapshot.series { created.series = series }
        created.honorificsPolicy = incoming.honorificsPolicy
        container.mainContext.insert(created)
        if !incomingSheet.isEmpty {
            created.characterSheet = incomingSheet
        }
        return created
    }

    /// Keeps local entries and appends incoming ones whose key is new.
    private nonisolated static func mergedByKey<T>(_ local: [T], _ incoming: [T], key: (T) -> String) -> [T] {
        var seen = Set(local.map(key))
        return local + incoming.filter { seen.insert(key($0)).inserted }
    }

    func replaceZGMFXCues(_ sheet: ZGMFXCueSheet, for jobUID: UUID, undoManager: UndoManager?) throws {
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { throw CocoaError(.fileWriteUnknown) }
        let existing = fetchCues(for: jobUID)
        let previous = CueBatchState(job, cues: existing, selection: selectedCueUID, chapters: true)
        let protected = Set(existing.filter { !$0.cueLocks.permits(structural: true) }.map(\.uid))
        lastBatchSkippedLockedCount = protected.count
        let context = container.mainContext
        for cue in existing where !protected.contains(cue.uid) { context.delete(cue) }
        for incoming in sheet.cues where !protected.contains(incoming.id) {
            context.insert(SubtitleCue(zgmfx: incoming, jobUID: jobUID))
        }
        job.probedChapters = sheet.chapters
        guard finishCueBatch(previous, name: "Import .zgmfx Episode", manager: undoManager) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    // MARK: Acoustic Theme Fingerprints

    func storedThemeSignatures(for job: ExtractionJob) async -> [AcousticThemeSignature] {
        guard let presetUID = job.presetUID else { return [] }
        let store = zgmfxStore
        return await BackgroundIO.run { store.loadSignatures(presetUID: presetUID) }
    }

    /// Fingerprints `[startMs, endMs)` of the job's selected audio track and stores the signature on
    /// the job's show preset (replacing one with the same label).
    func createThemeSignature(
        for job: ExtractionJob,
        label: String,
        startMs: Int,
        endMs: Int
    ) async throws -> AcousticThemeSignature {
        guard endMs - startMs >= 5_000, endMs - startMs <= 300_000 else { throw ZGMFXError.invalidSpan }
        let samples = try await ZGMFXMediaWork.extractPCM(
            ffmpegPath: try resolvedFFmpegPath(),
            mediaURL: URL(fileURLWithPath: job.effectiveMediaPath),
            audioTrackIndex: job.selectedAudioTrackIndex,
            startMs: startMs,
            endMs: endMs
        )
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = trimmed.isEmpty ? "Theme" : trimmed
        let parsedSlot = ThemeSlot.parse(label: resolvedLabel)
        let fullRecord: ShowSongAudioSignature? = if let parsedSlot {
            try await ShowSongAudioMatcher.makeSignature(
                slot: parsedSlot,
                label: resolvedLabel,
                samples: samples,
                lyricOriginOffsetMs: 0
            )
        } else {
            nil
        }
        let signature: AcousticThemeSignature
        if let fullRecord {
            signature = fullRecord.signature
        } else {
            signature = try await AcousticThemeFingerprint.makeSignature(label: resolvedLabel, samples: samples)
        }
        if let presetUID = job.presetUID {
            let store = zgmfxStore
            _ = try await BackgroundIO.run { try store.mergeSignatures([signature], presetUID: presetUID) }
            if let slot = parsedSlot, let preset = preset(uid: presetUID) {
                var series = preset.series
                if let fullRecord {
                    series.setAudioSignatureRecord(fullRecord, for: slot)
                } else {
                    series.setAudioSignature(signature, for: slot)
                }
                preset.series = series
                try? container.mainContext.save()
                seasonMemoryRevision &+= 1
            }
        }
        return signature
    }

    /// Decodes the episode audio once and matches each signature (defaults to the preset's stored ones),
    /// returning hits at or above `threshold`, ordered by start time.
    func detectThemeSpans(
        for job: ExtractionJob,
        signatures: [AcousticThemeSignature]? = nil,
        threshold: Double = AcousticThemeFingerprint.defaultThreshold
    ) async throws -> [AcousticThemeMatch] {
        let resolved: [AcousticThemeSignature]
        if let signatures { resolved = signatures } else { resolved = await storedThemeSignatures(for: job) }
        guard !resolved.isEmpty else { throw ZGMFXError.noSignatures }
        let samples = try await ZGMFXMediaWork.extractPCM(
            ffmpegPath: try resolvedFFmpegPath(),
            mediaURL: URL(fileURLWithPath: job.effectiveMediaPath),
            audioTrackIndex: job.selectedAudioTrackIndex
        )
        var matches: [AcousticThemeMatch] = []
        for signature in resolved {
            try Task.checkCancellation()
            if let match = try await AcousticThemeFingerprint.match(signature: signature, in: samples, threshold: threshold) {
                matches.append(match)
            }
        }
        return matches.sorted { $0.startMs < $1.startMs }
    }

    private func resolvedFFmpegPath() throws -> String {
        guard let path = dependencies.probes[.ffmpeg]?.executablePath, !path.isEmpty else { throw ZGMFXError.missingFFmpeg }
        return path
    }
}

// MARK: - Cue Mapping

extension ZGMFXCue {
    init(record cue: SubtitleCue) {
        self.init(
            id: cue.uid, index: cue.index, startMs: cue.startMs, endMs: cue.endMs, zone: cue.zoneRaw,
            text: cue.editedText, secondaryText: cue.secondaryText, speakerLabel: cue.sttSpeakerLabel,
            isItalic: cue.isItalic, isDualSpeaker: cue.isDualSpeaker, isNoise: cue.isNoise,
            isTypeset: cue.isTypeset, typesetCategory: cue.typesetCategory, flagReasons: cue.flagReasons,
            isVerified: cue.isVerified, isBookmarked: cue.isBookmarked,
            userApprovedText: cue.userApprovedText, userApprovedTiming: cue.userApprovedTiming,
            isSign: cue.isTaggedSign, signComment: cue.signComment, song: cue.song, frameTiming: cue.frameTiming,
            karaoke: cue.karaoke
        )
    }
}

extension SubtitleCue {
    convenience init(zgmfx cue: ZGMFXCue, jobUID: UUID) {
        self.init(
            uid: cue.id, jobUID: jobUID, index: cue.index, startMs: cue.startMs, endMs: cue.endMs,
            zoneRaw: cue.zone, engineAText: cue.text, engineBText: "", editedText: cue.text,
            isItalic: cue.isItalic, isDualSpeaker: cue.isDualSpeaker, secondaryText: cue.secondaryText,
            isNoise: cue.isNoise, isVerified: cue.isVerified, flagReasons: cue.flagReasons
        )
        sttSpeakerLabel = cue.speakerLabel
        isTypeset = cue.isTypeset
        isSignMarked = cue.isSign ?? false
        signComment = cue.signComment ?? ""
        song = cue.song ?? SongTag()
        frameTiming = cue.frameTiming
        karaoke = cue.karaoke
        typesetCategory = cue.typesetCategory
        isBookmarked = cue.isBookmarked
        userApprovedText = cue.userApprovedText
        userApprovedTiming = cue.userApprovedTiming
    }
}

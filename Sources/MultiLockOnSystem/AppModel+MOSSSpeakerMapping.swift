import Foundation
import MultiLockOnSystemKit
import SwiftData

// MARK: - 19s MOSS `[Sxx]` Speaker Mapping (AppModel Wiring + Atomic ⌘Z Undo)

/// Outcome returned by `AppModel.applyMOSSSpeakerMappings(...)`.
struct MOSSSpeakerApplyResult: Equatable, Sendable {
    var updatedCueCount: Int = 0
    var skippedLockedCueCount: Int = 0
    var updatedSongBlockCount: Int = 0
    var updatedVocalistCount: Int = 0
    var updatedSongLineActorCount: Int = 0
    var skippedLockedSongLineCount: Int = 0

    var totalSkippedLockedCount: Int {
        skippedLockedCueCount + skippedLockedSongLineCount
    }

    var hasAnyUpdate: Bool {
        updatedCueCount > 0 || updatedSongBlockCount > 0
    }
}

extension AppModel {
    /// Discovers every canonical MOSS `[Sxx]` speaker across an episode's cues, Song Blocks,
    /// and previously saved episode mappings (including already-mapped cues whose raw `[Sxx]`
    /// metadata was preserved for re-mapping).
    func discoverMOSSSpeakers(for jobUID: UUID) -> [MOSSSpeakerSummary] {
        guard let job = fetchJob(uid: jobUID) else { return [] }
        let snapshots = mossSpeakerCueSnapshots(for: jobUID)
        let songs = karaokeSongs(of: jobUID)
        return MOSSSpeakerMappingEngine.discoverSpeakers(
            cues: snapshots,
            songBlocks: songs,
            existingMappings: job.mossSpeakerMappings
        )
    }

    /// True when the episode has any canonical MOSS `[Sxx]` speaker tags in cues, Song Blocks,
    /// or persisted mappings.
    func hasMOSSSpeakers(for jobUID: UUID) -> Bool {
        !discoverMOSSSpeakers(for: jobUID).isEmpty
    }

    /// Bulk-applies MOSS `[Sxx]` speaker mappings across matching episode cues and Song Block
    /// vocalists in **one atomic `⌘Z` undo step**, preserving raw `[Sxx]` source metadata for
    /// future re-mapping and strictly respecting `CueLockFlags`.
    @discardableResult
    func applyMOSSSpeakerMappings(
        _ mappings: [MOSSSpeakerMappingEntry],
        revertUnmappedTags: Set<String> = [],
        forJobUID jobUID: UUID,
        presetUID: UUID? = nil,
        includeSongBlocks: Bool = true,
        undoManager: UndoManager? = nil
    ) -> MOSSSpeakerApplyResult {
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else {
            return MOSSSpeakerApplyResult()
        }

        let allCues = fetchCues(for: jobUID)
        let snapshots = allCues.map(Self.mossCueSnapshot(from:))
        let currentSongs = includeSongBlocks ? karaokeSongs(of: jobUID) : []
        let songLocksByBlock = Dictionary(
            uniqueKeysWithValues: currentSongs.map { ($0.id, songLocks($0, of: jobUID)) }
        )

        let effectivePresetUID = presetUID ?? job.presetUID
        let characterSheet = effectivePresetUID.flatMap { uid in
            fetchPresets().first(where: { $0.uid == uid })?.characterSheet
        }

        let plan = MOSSSpeakerMappingEngine.planBulkApply(
            mappings: mappings,
            cues: snapshots,
            songBlocks: currentSongs,
            songLineLocks: songLocksByBlock,
            characterSheet: characterSheet,
            revertUnmappedTags: revertUnmappedTags
        )

        lastBatchSkippedLockedCount = plan.skippedLockedCueCount + plan.skippedLockedSongLineCount

        let previousMappings = job.mossSpeakerMappings
        let nextMappings = plan.persistedMappings
        let mappingsChanged = previousMappings != nextMappings
        guard plan.hasChanges || mappingsChanged else {
            return MOSSSpeakerApplyResult(
                skippedLockedCueCount: plan.skippedLockedCueCount,
                skippedLockedSongLineCount: plan.skippedLockedSongLineCount
            )
        }

        let cuesByUID = Dictionary(uniqueKeysWithValues: allCues.map { ($0.uid, $0) })
        var previousCueStates: [UUID: (label: String, rawTag: String)] = [:]
        var nextCueStates: [UUID: (label: String, rawTag: String)] = [:]

        for update in plan.cueUpdates {
            guard let cue = cuesByUID[update.cueID] else { continue }
            previousCueStates[cue.uid] = (cue.sttSpeakerLabel, cue.sttRawSpeakerTag)
            cue.sttSpeakerLabel = update.newSpeakerLabel
            cue.sttRawSpeakerTag = update.preservedRawTag
            nextCueStates[cue.uid] = (update.newSpeakerLabel, update.preservedRawTag)
        }

        job.mossSpeakerMappings = nextMappings

        do {
            try container.mainContext.save()
        } catch {
            // Roll back all SwiftData edits atomically if save fails.
            for (uid, prior) in previousCueStates {
                if let cue = cuesByUID[uid] {
                    cue.sttSpeakerLabel = prior.label
                    cue.sttRawSpeakerTag = prior.rawTag
                }
            }
            job.mossSpeakerMappings = previousMappings
            extractionErrorMessage = error.localizedDescription
            return MOSSSpeakerApplyResult(
                skippedLockedCueCount: plan.skippedLockedCueCount,
                skippedLockedSongLineCount: plan.skippedLockedSongLineCount
            )
        }

        let previousSongsSnapshot: [ImportedKaraokeBlock]?
        let nextSongsSnapshot: [ImportedKaraokeBlock]?
        if !plan.vocalistUpdates.isEmpty {
            let updatesByID = Dictionary(
                uniqueKeysWithValues: plan.vocalistUpdates.map { ($0.blockID, $0.updatedBlock) }
            )
            previousSongsSnapshot = currentSongs
            let updatedSongs = currentSongs.map { updatesByID[$0.id] ?? $0 }
            nextSongsSnapshot = updatedSongs
            putKaraokeSongs(updatedSongs, of: jobUID)
        } else {
            previousSongsSnapshot = nil
            nextSongsSnapshot = nil
            invalidateExportContext()
        }

        if let undoManager {
            registerMOSSSpeakerMappingUndo(
                jobUID: jobUID,
                restoreCues: previousCueStates,
                redoCues: nextCueStates,
                restoreMappings: previousMappings,
                redoMappings: nextMappings,
                restoreSongs: previousSongsSnapshot,
                redoSongs: nextSongsSnapshot,
                undoManager: undoManager
            )
        }

        return MOSSSpeakerApplyResult(
            updatedCueCount: nextCueStates.count,
            skippedLockedCueCount: plan.skippedLockedCueCount,
            updatedSongBlockCount: plan.vocalistUpdates.count,
            updatedVocalistCount: plan.totalUpdatedVocalists,
            updatedSongLineActorCount: plan.vocalistUpdates.reduce(0) { $0 + $1.updatedLineActorCount },
            skippedLockedSongLineCount: plan.skippedLockedSongLineCount
        )
    }

    private func registerMOSSSpeakerMappingUndo(
        jobUID: UUID,
        restoreCues: [UUID: (label: String, rawTag: String)],
        redoCues: [UUID: (label: String, rawTag: String)],
        restoreMappings: [MOSSSpeakerMappingEntry],
        redoMappings: [MOSSSpeakerMappingEntry],
        restoreSongs: [ImportedKaraokeBlock]?,
        redoSongs: [ImportedKaraokeBlock]?,
        undoManager: UndoManager
    ) {
        undoManager.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.flushPendingCueEdits() else { return }
            let cues = model.fetchCues(for: jobUID)
            for cue in cues {
                if let prior = restoreCues[cue.uid] {
                    cue.sttSpeakerLabel = prior.label
                    cue.sttRawSpeakerTag = prior.rawTag
                }
            }
            if let job = model.fetchJob(uid: jobUID) {
                job.mossSpeakerMappings = restoreMappings
            }
            try? model.container.mainContext.save()
            if let restoreSongs {
                model.putKaraokeSongs(restoreSongs, of: jobUID)
            } else {
                model.invalidateExportContext()
            }

            if let undoManager {
                model.registerMOSSSpeakerMappingUndo(
                    jobUID: jobUID,
                    restoreCues: redoCues,
                    redoCues: restoreCues,
                    restoreMappings: redoMappings,
                    redoMappings: restoreMappings,
                    restoreSongs: redoSongs,
                    redoSongs: restoreSongs,
                    undoManager: undoManager
                )
            }
        }
        undoManager.setActionName("Map MOSS Speakers")
    }

    private func mossSpeakerCueSnapshots(for jobUID: UUID) -> [MOSSSpeakerCueSnapshot] {
        fetchCues(for: jobUID).map(Self.mossCueSnapshot(from:))
    }

    private static func mossCueSnapshot(from cue: SubtitleCue) -> MOSSSpeakerCueSnapshot {
        MOSSSpeakerCueSnapshot(
            id: cue.uid,
            index: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            text: cue.editedText,
            speakerLabel: cue.sttSpeakerLabel,
            rawSpeakerTag: cue.sttRawSpeakerTag,
            isSign: cue.isSign,
            isNoise: cue.isNoise,
            locks: cue.cueLocks
        )
    }
}

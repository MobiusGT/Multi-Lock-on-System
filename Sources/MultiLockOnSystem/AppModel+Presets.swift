import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Show Preset CRUD, Crop Zones & Exclusion Masks, Target Style Samples, and Show Glossary mutations.
extension AppModel {
    /// Re-evaluates auto-matched audio tracks on every unpinned job using a Show Preset
    /// whenever that preset's `sourceLanguage` changes.
    func updatePresetSourceLanguage(
        _ newLanguage: String,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.sourceLanguage
        guard previous != newLanguage else { return }
        preset.sourceLanguage = newLanguage

        for job in fetchJobs() where (job.presetUID == presetUID || job.presetName == preset.name) && !job.isAudioTrackManuallyPinned {
            guard !job.probedAudioTracks.isEmpty else { continue }
            let best = FFprobeParser.recommendedAudioTrackIndex(
                in: job.probedAudioTracks,
                preferredLanguage: newLanguage
            )
            let previousTrack = job.selectedAudioTrackIndex
            job.selectedAudioTrackIndex = best
            if let track = job.probedAudioTracks.first(where: { $0.audioIndex == best }) {
                job.selectedAudioTrackLabel = track.displayLabel
            }
            if previousTrack != best {
                stageCache.invalidateVocalIsolatedCache(for: job.uid)
            }
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetSourceLanguage(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Change Source Language")
    }

    /// 21r (S-182): Updates the explicit Stage 1 Subtitle OCR Language/Script setting on a Show Preset
    /// independently of spoken `sourceLanguage`. Invalidates Stage 1 caches via fingerprint change only.
    func updatePresetSubtitleOCRLanguage(
        _ newLanguage: SubtitleOCRLanguage?,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let normalized: SubtitleOCRLanguage? = (newLanguage == .auto) ? nil : newLanguage
        let previous = preset.subtitleOCRLanguage
        guard previous != normalized else { return }
        preset.subtitleOCRLanguage = normalized
        try? container.mainContext.save()
        cacheRevision &+= 1

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetSubtitleOCRLanguage(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Change Subtitle OCR Language")
    }

    func addPreset(name: String = ShowPreset.defaultName, undoManager: UndoManager? = nil) {
        let preset = ShowPreset(name: name, sourceLanguage: "jpn")
        container.mainContext.insert(preset)
        try? container.mainContext.save()
        selectedPresetUID = preset.uid

        let uid = preset.uid
        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.deletePreset(uid: uid, undoManager: undoManager)
        }
        undoManager?.setActionName("New Show Preset")
    }

    func deletePreset(uid: UUID, undoManager: UndoManager? = nil) {
        savePresetDrafts(beforeDeleting: uid, undoManager: undoManager)
        guard let preset = fetchPresets().first(where: { $0.uid == uid }) else { return }
        let portableStyles = preset.portableStyles
        let snapshotCharacterSheet = preset.characterSheet
        let snapshotCustomHonorifics = preset.customHonorifics
        let snapshotASSStyleProfileJSON = preset.assStyleProfileJSON
        let snapshotStaffCreditsJSON = preset.staffCreditsJSON
        let snapshotExportFilenameTemplate = preset.exportFilenameTemplate
        let snapshotCleanCopy = preset.cleanCopy
        let snapshotTranslationMemoryJSON = preset.translationMemoryJSON
        let snapshotOCRCorrectionMemoryJSON = preset.ocrCorrectionMemoryJSON
        let snapshotSeasonSongMarksJSON = preset.seasonSongMarksJSON
        let snapshotShowNoiseJSON = preset.showNoiseJSON
        let snapshotSeriesJSON = preset.seriesJSON
        preset.portableStyles = [:]
        preset.characterSheet = .empty
        let snapshotName = preset.name
        let snapshotLang = preset.sourceLanguage
        let snapshotOCRLang = preset.subtitleOCRLanguage
        let snapshotTop = preset.hasTopZone
        let snapshotBottomZone = preset.bottomZone
        let snapshotTopZone = preset.topZone
        let snapshotMasks = preset.exclusionMasks
        let snapshotSamples = preset.styleSamples
        let snapshotTiming = preset.timingRules
        let snapshotASSStyle = preset.assStyleOptions
        let snapshotGlossaryEntries = preset.glossaryEntries
        let honorificsPolicy = preset.honorificsPolicy
        let skipOPEDChaptersInOCR = preset.skipOPEDChaptersInOCR
        let openingTemplateASSPath = preset.openingTemplateASSPath
        let endingTemplateASSPath = preset.endingTemplateASSPath
        let songTemplateASSPathsJSON = preset.songTemplateASSPathsJSON

        // A link to a missing Show Preset would never go away on its own.
        let linkedJobs = fetchJobs().filter { $0.presetUID == uid }
        let linkedJobUIDs = Set(linkedJobs.map(\.uid))
        for job in linkedJobs {
            job.presetUID = nil
            job.presetName = "Default"
        }
        container.mainContext.delete(preset)
        try? container.mainContext.save()
        if selectedPresetUID == uid { selectedPresetUID = nil }

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            let restored = ShowPreset(
                uid: uid,
                name: snapshotName,
                sourceLanguage: snapshotLang,
                subtitleOCRLanguage: snapshotOCRLang,
                hasTopZone: snapshotTop,
                bottomZone: snapshotBottomZone,
                topZone: snapshotTopZone,
                exclusionMasks: snapshotMasks,
                styleSamples: snapshotSamples,
                timingRules: snapshotTiming,
                assStyleOptions: snapshotASSStyle,
                glossaryEntries: snapshotGlossaryEntries
            )
            restored.portableStyles = portableStyles
            restored.characterSheet = snapshotCharacterSheet
            restored.customHonorifics = snapshotCustomHonorifics
            restored.assStyleProfileJSON = snapshotASSStyleProfileJSON
            restored.staffCreditsJSON = snapshotStaffCreditsJSON
            restored.exportFilenameTemplate = snapshotExportFilenameTemplate
            restored.cleanCopy = snapshotCleanCopy
            restored.translationMemoryJSON = snapshotTranslationMemoryJSON
            restored.ocrCorrectionMemoryJSON = snapshotOCRCorrectionMemoryJSON
            restored.seasonSongMarksJSON = snapshotSeasonSongMarksJSON
            restored.showNoiseJSON = snapshotShowNoiseJSON
            restored.seriesJSON = snapshotSeriesJSON
            restored.honorificsPolicy = honorificsPolicy
            restored.skipOPEDChaptersInOCR = skipOPEDChaptersInOCR
            restored.openingTemplateASSPath = openingTemplateASSPath
            restored.endingTemplateASSPath = endingTemplateASSPath
            restored.songTemplateASSPathsJSON = songTemplateASSPathsJSON
            model.container.mainContext.insert(restored)
            for job in model.fetchJobs() where job.presetUID == nil && linkedJobUIDs.contains(job.uid) {
                job.presetUID = uid
                job.presetName = snapshotName
            }
            try? model.container.mainContext.save()
            model.selectedPresetUID = uid
            undoManager?.registerUndo(withTarget: model) { [weak model, weak undoManager] _ in
                guard let target = model else { return }
                target.deletePreset(uid: uid, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Delete Show Preset")
    }

    @discardableResult
    func duplicatePreset(uid: UUID, undoManager: UndoManager? = nil) -> UUID? {
        guard let source = fetchPresets().first(where: { $0.uid == uid }) else { return nil }
        let copyUID = UUID()

        var copiedSamples: [StyleSampleReference] = []
        for sample in source.styleSamples {
            let newSample = StyleSampleReference(
                id: UUID(),
                filename: sample.filename,
                label: sample.label,
                zone: sample.zone,
                timestampSeconds: sample.timestampSeconds,
                pixelWidth: sample.pixelWidth,
                pixelHeight: sample.pixelHeight
            )
            guard let data = styleSampleData(filename: sample.filename, presetUID: source.uid),
                  (try? StyleSampleStorage.writePNGData(
                      data, filename: newSample.filename, rootDirectory: presetAssetsRootDirectory, presetUID: copyUID
                  )) != nil else { continue }
            copiedSamples.append(newSample)
        }

        let duplicate = ShowPreset(
            uid: copyUID,
            name: "\(source.name) Copy",
            sourceLanguage: source.sourceLanguage,
            subtitleOCRLanguage: source.subtitleOCRLanguage,
            hasTopZone: source.hasTopZone,
            bottomZone: source.bottomZone,
            topZone: source.topZone,
            exclusionMasks: source.exclusionMasks.map {
                ExclusionMask(id: UUID(), label: $0.label, rect: $0.rect)
            },
            styleSamples: copiedSamples,
            timingRules: source.timingRules,
            assStyleOptions: source.assStyleOptions,
            glossaryEntries: source.glossaryEntries.map {
                ShowGlossaryEntry(id: UUID(), term: $0.term, readingOrAlias: $0.readingOrAlias, category: $0.category)
            }
        )
        duplicate.portableStyles = source.portableStyles
        var copiedSheet = source.characterSheet
        for idx in copiedSheet.characters.indices {
            guard let filename = copiedSheet.characters[idx].faceThumbnailFilename else { continue }
            if let data = characterThumbnailData(filename: filename, presetUID: source.uid),
               (try? CharacterThumbnailStorage.writePNGData(
                   data, filename: filename, rootDirectory: presetAssetsRootDirectory, presetUID: copyUID
               )) != nil
            {
                copiedSheet.characters[idx].faceThumbnailFilename = filename
            } else {
                copiedSheet.characters[idx].faceThumbnailFilename = nil
            }
        }
        duplicate.characterSheet = copiedSheet
        duplicate.honorificsPolicy = source.honorificsPolicy
        duplicate.customHonorifics = source.customHonorifics
        duplicate.skipOPEDChaptersInOCR = source.skipOPEDChaptersInOCR
        duplicate.openingTemplateASSPath = source.openingTemplateASSPath
        duplicate.endingTemplateASSPath = source.endingTemplateASSPath
        duplicate.songTemplateASSPathsJSON = source.songTemplateASSPathsJSON
        duplicate.assStyleProfileJSON = source.assStyleProfileJSON
        duplicate.staffCreditsJSON = source.staffCreditsJSON
        duplicate.exportFilenameTemplate = source.exportFilenameTemplate
        duplicate.cleanCopy = source.cleanCopy
        duplicate.translationMemoryJSON = source.translationMemoryJSON
        duplicate.ocrCorrectionMemoryJSON = source.ocrCorrectionMemoryJSON
        duplicate.seasonSongMarksJSON = source.seasonSongMarksJSON
        duplicate.showNoiseJSON = source.showNoiseJSON
        duplicate.seriesJSON = source.seriesJSON
        container.mainContext.insert(duplicate)
        try? container.mainContext.save()
        selectedPresetUID = copyUID

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.deletePreset(uid: copyUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Duplicate Show Preset")
        return copyUID
    }

    /// `false` for a blank name, which keeps the old one. Jobs that know the preset only by its name follow it.
    @discardableResult
    func renamePreset(_ newName: String, for presetUID: UUID, undoManager: UndoManager? = nil) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }), preset.name != trimmed else { return true }
        let previous = preset.name
        preset.name = trimmed
        for job in fetchJobs() where job.presetUID == presetUID || (job.presetUID == nil && job.presetName == previous) {
            job.presetName = trimmed
        }
        try? container.mainContext.save()
        invalidateExportContext()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.renamePreset(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Rename Show Preset")
        return true
    }

    /// 18i: the name that a Show Preset gets from its anime. Nil for a name that somebody chose, which always stays.
    func animeName(_ title: String, forPreset presetUID: UUID?) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let preset = fetchPresets().first(where: { $0.uid == presetUID }),
              ShowPreset.isDefaultPlaceholderName(preset.name) else { return nil }
        return freePresetName(title, except: preset.uid)
    }

    /// `name`, or `name (2)` and so on when another Show Preset has it already.
    func freePresetName(_ name: String, except presetUID: UUID? = nil) -> String {
        let taken = Set(fetchPresets().filter { $0.uid != presetUID }.map { $0.name.lowercased() })
        var free = name, suffix = 2
        while taken.contains(free.lowercased()) {
            free = "\(name) (\(suffix))"
            suffix += 1
        }
        return free
    }

    func updatePresetTimingRules(
        _ newRules: TimingCleanupRules,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.timingRules
        guard previous != newRules else { return }
        preset.timingRules = newRules
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetTimingRules(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Update Timing & Cleanup Defaults")
    }

    func updatePresetASSStyle(
        _ newStyle: ASSStyleOptions,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.assStyleOptions
        guard previous != newStyle else { return }
        preset.assStyleOptions = newStyle
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetASSStyle(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Update ASS Styling & Timing")
    }

    /// 12-14a per-show ASS typography. `nil` restores the built-in styles. Typography is export-only,
    /// so no stage cache is marked stale (`ShowPresetFingerprint.stagesInvalidatedByASSStyleProfileChange()`).
    /// Pass `registersUndo: false` for follow-up writes inside one coalesced edit: the step registered
    /// by the first write restores the value from before the whole edit, and redo restores the latest.
    func updatePresetASSStyleProfile(
        _ newProfile: ShowPresetASSStyleProfile?,
        for presetUID: UUID,
        actionName: String = "Edit ASS Typography",
        registersUndo: Bool = true,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.assStyleProfile
        guard previous != newProfile else { return }
        preset.assStyleProfile = newProfile
        try? container.mainContext.save()

        guard registersUndo, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { [weak undoManager] model in
            model.updatePresetASSStyleProfile(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager.setActionName(actionName)
    }

    /// 12-15b-1 per-show `[Script Info]` staff credits. Export-only: never marks Stage 1–3.5 caches stale.
    func updatePresetStaffCredits(
        _ newCredits: ShowStaffCredits,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.staffCredits
        guard previous != newCredits else { return }
        preset.staffCredits = newCredits
        try? container.mainContext.save()
        invalidateExportContext()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetStaffCredits(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Update Staff Credits")
    }

    /// 12-15b-1 per-show export filename template. Export-only: never marks Stage 1–3.5 caches stale.
    func updatePresetExportFilenameTemplate(
        _ newPattern: String?,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let trimmed = newPattern?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = (trimmed?.isEmpty == false) ? trimmed : nil
        let previous = preset.exportFilenameTemplate
        guard previous != cleaned else { return }
        preset.exportFilenameTemplate = cleaned
        try? container.mainContext.save()
        invalidateExportContext()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetExportFilenameTemplate(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Update Filename Template")
    }

    // MARK: - 12-20a-2 Season Translation Memory & Scoped OCR Correction Memory

    /// Updates per-show Season Translation Memory as one undoable step.
    /// Never invalidates Stage 1–3.5 extraction caches or `MasteringFingerprint`.
    func updatePresetTranslationMemory(
        _ newMemory: SeasonTranslationMemory,
        for presetUID: UUID,
        actionName: String = "Update Season Translation Memory",
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.translationMemory
        guard previous != newMemory else { return }
        preset.translationMemory = newMemory
        try? container.mainContext.save()
        seasonMemoryRevision &+= 1

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.updatePresetTranslationMemory(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    /// Saves the season's marked OP and ED ranges as one undoable step. Never invalidates extraction caches.
    func updatePresetSongMarks(
        _ newMarks: SeasonSongMarks, for presetUID: UUID, actionName: String, undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.seasonSongMarks
        guard previous != newMarks else { return }
        preset.seasonSongMarks = newMarks
        try? container.mainContext.save()
        seasonMemoryRevision &+= 1

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.updatePresetSongMarks(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    /// Saves the season of a Show Preset as one undoable step. Never invalidates extraction caches.
    func updatePresetSeries(
        _ newSeries: ShowSeries, for presetUID: UUID, actionName: String, undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.series
        guard previous != newSeries else { return }
        preset.series = newSeries
        try? container.mainContext.save()
        seasonMemoryRevision &+= 1

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.updatePresetSeries(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    /// Passively records a reviewed/verified translation into the show's local Translation Memory.
    /// Never mutates cues, never invalidates extraction caches or `MasteringFingerprint`.
    func recordApprovedTranslationMemory(for cue: SubtitleCue, in jobCues: [SubtitleCue]? = nil) {
        guard !cue.isNoise, let job = fetchJob(uid: cue.jobUID), let preset = resolvedPreset(for: job) else { return }
        let source = cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
        let translated = cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !translated.isEmpty else { return }

        let ordered = (jobCues ?? fetchCues(for: cue.jobUID)).sorted { $0.index < $1.index }
        let idx = ordered.firstIndex(where: { $0.uid == cue.uid })
        let prevSource = idx.flatMap { $0 > 0 ? ordered[$0 - 1].sttOriginal : nil }
        let nextSource = idx.flatMap { $0 + 1 < ordered.count ? ordered[$0 + 1].sttOriginal : nil }

        var memory = preset.translationMemory
        memory.upsert(
            TranslationMemoryEntry(
                sourceText: source,
                translatedText: translated,
                speakerLabel: cue.sttSpeakerLabel,
                prevSourceContext: prevSource,
                nextSourceContext: nextSource,
                episodeTitle: job.title,
                timestampMs: cue.startMs,
                isTrustedApproved: cue.isVerified || cue.userApprovedText,
                kind: .dialogue
            )
        )
        preset.translationMemory = memory
        try? container.mainContext.save()
        seasonMemoryRevision &+= 1
    }

    /// Persists manual dismissal of a `(source, translation)` TM suggestion without cache churn.
    func dismissTranslationMemorySuggestion(
        sourceText: String,
        translatedText: String,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        var updated = preset.translationMemory
        updated.reject(sourceText: sourceText, translatedText: translatedText)
        updatePresetTranslationMemory(
            updated,
            for: presetUID,
            actionName: "Dismiss Translation Memory Suggestion",
            undoManager: undoManager
        )
    }

    /// Builds a context-aware TM lookup for a job cue (reading its Show Preset's local memory).
    func seasonMemoryLookup(
        for cue: SubtitleCue,
        in orderedCues: [SubtitleCue]
    ) -> (presetUID: UUID, query: TranslationMemoryQuery, result: TranslationMemoryLookupResult)? {
        _ = seasonMemoryRevision
        guard !cue.isNoise, let job = fetchJob(uid: cue.jobUID), let preset = resolvedPreset(for: job) else { return nil }
        let memory = preset.translationMemory
        guard !memory.entries.isEmpty else { return nil }
        let source = cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return nil }

        let idx = orderedCues.firstIndex(where: { $0.uid == cue.uid })
        let prevSource = idx.flatMap { $0 > 0 ? orderedCues[$0 - 1].sttOriginal : nil }
        let nextSource = idx.flatMap { $0 + 1 < orderedCues.count ? orderedCues[$0 + 1].sttOriginal : nil }

        let query = TranslationMemoryQuery(
            sourceText: source,
            speakerLabel: cue.sttSpeakerLabel,
            prevSourceContext: prevSource,
            nextSourceContext: nextSource,
            excludeEpisodeTitle: job.title,
            excludeTimestampMs: cue.startMs
        )
        let result = SeasonTranslationMemoryEngine.lookup(query, in: memory)
        guard !result.matches.isEmpty else { return nil }
        return (preset.uid, query, result)
    }

    /// Builds a context-aware TM lookup for a Sub Compare row.
    func seasonMemoryLookup(
        for row: SubCompareRow,
        in rows: [SubCompareRow]
    ) -> (presetUID: UUID, query: TranslationMemoryQuery, result: TranslationMemoryLookupResult)? {
        _ = seasonMemoryRevision
        guard let preset = resolvedSubComparePreset() else { return nil }
        let memory = preset.translationMemory
        guard !memory.entries.isEmpty else { return nil }
        let source = row.originalCC.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return nil }

        let idx = rows.firstIndex(where: { $0.id == row.id })
        let prevSource = idx.flatMap { $0 > 0 ? rows[$0 - 1].originalCC : nil }
        let nextSource = idx.flatMap { $0 + 1 < rows.count ? rows[$0 + 1].originalCC : nil }

        let query = TranslationMemoryQuery(
            sourceText: source,
            speakerLabel: nil,
            prevSourceContext: prevSource,
            nextSourceContext: nextSource,
            excludeEpisodeTitle: subCompareSessionTitle,
            excludeTimestampMs: row.masterStartMs
        )
        let result = SeasonTranslationMemoryEngine.lookup(query, in: memory)
        guard !result.matches.isEmpty else { return nil }
        return (preset.uid, query, result)
    }

    /// Applies an opt-in Translation Memory suggestion to a job cue in one atomic `⌘Z` step.
    func applySeasonTranslationMemorySuggestion(
        _ translatedText: String,
        toCueUID uid: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid), cue.editedText != translatedText else { return }
        updateCueText(
            uid: uid,
            newText: translatedText,
            logReleaseNoteIfTracked: true,
            rationale: "Applied Season Translation Memory suggestion",
            undoManager: undoManager
        )
        flushPendingCueEdits()
        invalidateExportContext()
        undoManager?.setActionName("Apply Season Memory Suggestion")
    }

    /// Applies an opt-in Translation Memory suggestion to a Sub Compare Master row in one atomic `⌘Z` step.
    func applySeasonTranslationMemorySuggestion(
        _ translatedText: String,
        toSubCompareRowID rowID: UUID,
        undoManager: UndoManager? = nil
    ) {
        updateSubCompareMasterText(rowID: rowID, text: translatedText, undoManager: undoManager)
        undoManager?.setActionName("Apply Season Memory Suggestion")
    }

    /// Updates per-show Scoped OCR Correction Memory as one undoable step.
    /// Never invalidates Stage 1–3.5 extraction caches or `MasteringFingerprint`.
    func updatePresetOCRCorrectionMemory(
        _ newMemory: OCRCorrectionMemory,
        for presetUID: UUID,
        actionName: String = "Update OCR Correction Memory",
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.ocrCorrectionMemory
        guard previous != newMemory else { return }
        preset.ocrCorrectionMemory = newMemory
        try? container.mainContext.save()
        seasonMemoryRevision &+= 1

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.updatePresetOCRCorrectionMemory(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    /// Passively observes a manual OCR edit for the per-show learner (proposes candidate rules at `count >= 2`).
    /// Never mutates cues, never invalidates Stage 1–3.5 extraction caches or `MasteringFingerprint`.
    func observeManualOCREdit(before: String, after: String, for cue: SubtitleCue) {
        guard before != after,
              let job = fetchJob(uid: cue.jobUID),
              let preset = resolvedPreset(for: job) else { return }
        let scope = OCRCorrectionScope(
            sourceReleaseTag: nil,
            visualStyleTag: cue.zoneRaw,
            ocrEngine: engines.configuration.stage2Engine.rawValue,
            languageCode: preset.sourceLanguage
        )
        var memory = preset.ocrCorrectionMemory
        _ = OCRCorrectionMemoryEngine.observeManualEdit(
            before: before,
            after: after,
            scope: scope,
            into: &memory
        )
        if memory != preset.ocrCorrectionMemory {
            preset.ocrCorrectionMemory = memory
            try? container.mainContext.save()
            seasonMemoryRevision &+= 1
        }
    }

    /// Builds active `OCRCorrectionScope` for a job & Show Preset when previewing learned OCR fixes.
    func activeOCRCorrectionScope(for job: ExtractionJob?, preset: ShowPreset) -> OCRCorrectionScope {
        OCRCorrectionScope(
            sourceReleaseTag: nil,
            visualStyleTag: nil,
            ocrEngine: engines.configuration.stage2Engine.rawValue,
            languageCode: preset.sourceLanguage
        )
    }

    /// Applies user-selected opt-in OCR correction proposals to `jobUID` in one single atomic `⌘Z` undo step.
    @discardableResult
    func applyOCRCorrectionProposals(
        _ proposals: [OCRCorrectionProposal],
        jobUID: UUID,
        undoManager: UndoManager? = nil
    ) -> Int {
        guard !proposals.isEmpty, flushPendingCueEdits() else { return 0 }
        let rewrites = proposals.map { proposal in
            CueRewrite(
                source: .job(jobUID),
                cueID: proposal.cueID,
                expectedText: proposal.beforeText,
                newText: proposal.afterText
            )
        }
        let applied = applyCueRewrites(
            rewrites,
            actionName: "Apply Learned OCR Fixes (\(proposals.count))",
            undoManager: undoManager
        )
        if applied > 0 {
            invalidateExportContext()
        }
        return applied
    }

    /// Episode video for the ASS Typography live preview: the newest job on this preset whose video file
    /// exists, else the selected job. Nil switches the editor to the Core Text fallback preview.
    func assStylePreviewSource(for presetUID: UUID) -> ASSStylePreviewSource? {
        let jobs = fetchJobs()
        let linked = jobs.filter { $0.presetUID == presetUID }
        let selected = selectedJobUID.flatMap { uid in jobs.first { $0.uid == uid } }
        let videoExtensions = BatchFolderScanner.videoExtensions.union(["vob"])
        for job in linked + [selected].compactMap({ $0 }) {
            let path = job.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { continue }
            let url = URL(fileURLWithPath: path)
            var isDirectory: ObjCBool = false
            guard videoExtensions.contains(url.pathExtension.lowercased()),
                  FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
            else { continue }
            return ASSStylePreviewSource(
                url: url,
                jobTitle: job.title,
                videoWidth: job.videoWidth,
                videoHeight: job.videoHeight,
                durationMs: max(0, Int((job.durationSeconds * 1_000).rounded()))
            )
        }
        return nil
    }

    /// Replaces all four styles with a curated starter as one `⌘Z` step.
    func applyASSStyleStarterPreset(
        _ starter: ASSStyleStarterPreset,
        to presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        updatePresetASSStyleProfile(
            starter.profile, for: presetUID, actionName: "Apply \(starter.title) Styles", undoManager: undoManager
        )
    }

    func updatePresetHonorificsPolicy(
        _ newPolicy: HonorificsPolicy,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.honorificsPolicy
        guard previous != newPolicy else { return }
        preset.honorificsPolicy = newPolicy
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetHonorificsPolicy(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Change Honorifics Policy")
    }

    /// Replaces the preset's per-show custom honorific rules as one undo step.
    func replaceCustomHonorifics(
        _ newRules: [CustomHonorificRule],
        for presetUID: UUID,
        actionName: String = "Edit Custom Honorifics",
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.customHonorifics
        guard previous != newRules else { return }
        preset.customHonorifics = newRules
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.replaceCustomHonorifics(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    func updatePresetOPEDAutomation(
        skipOPEDChaptersInOCR: Bool,
        openingTemplateASSPath: String?,
        endingTemplateASSPath: String?,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let prevSkip = preset.skipOPEDChaptersInOCR
        let prevOP = preset.openingTemplateASSPath
        let prevED = preset.endingTemplateASSPath
        let nextOP = openingTemplateASSPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextED = endingTemplateASSPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedOP = (nextOP?.isEmpty == false) ? nextOP : nil
        let cleanedED = (nextED?.isEmpty == false) ? nextED : nil

        guard prevSkip != skipOPEDChaptersInOCR || prevOP != cleanedOP || prevED != cleanedED else { return }

        preset.skipOPEDChaptersInOCR = skipOPEDChaptersInOCR
        preset.openingTemplateASSPath = cleanedOP
        preset.endingTemplateASSPath = cleanedED
        try? container.mainContext.save()

        if prevSkip != skipOPEDChaptersInOCR {
            markDownstreamCachesStale(for: presetUID, stages: [.stage1CueDetection, .stage2VisionOCR])
        }

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetOPEDAutomation(
                skipOPEDChaptersInOCR: prevSkip,
                openingTemplateASSPath: prevOP,
                endingTemplateASSPath: prevED,
                for: presetUID,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName("Update OP/ED Chapter Automation")
    }

    // MARK: - Show Glossary

    func replaceGlossaryEntries(
        _ newEntries: [ShowGlossaryEntry],
        for presetUID: UUID,
        actionName: String = "Edit Show Glossary",
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.glossaryEntries
        guard previous != newEntries else { return }
        preset.glossaryEntries = newEntries
        try? container.mainContext.save()

        markDownstreamCachesStale(
            for: presetUID,
            stages: ShowPresetFingerprint.stagesInvalidatedByGlossaryChange()
        )

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.replaceGlossaryEntries(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    @discardableResult
    func addGlossaryEntry(
        term: String,
        readingOrAlias: String = "",
        category: String = "Name",
        to presetUID: UUID,
        undoManager: UndoManager? = nil
    ) -> UUID? {
        let trimmedTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTerm.isEmpty,
              let preset = fetchPresets().first(where: { $0.uid == presetUID })
        else { return nil }

        let entry = ShowGlossaryEntry(
            term: trimmedTerm,
            readingOrAlias: readingOrAlias.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category
        )
        var updated = preset.glossaryEntries
        updated.append(entry)
        replaceGlossaryEntries(updated, for: presetUID, actionName: "Add Glossary Term", undoManager: undoManager)
        return entry.id
    }

    func updateGlossaryEntry(
        _ edited: ShowGlossaryEntry,
        in presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        var updated = preset.glossaryEntries
        guard let index = updated.firstIndex(where: { $0.id == edited.id }) else { return }
        updated[index] = edited
        replaceGlossaryEntries(updated, for: presetUID, actionName: "Edit Glossary Term", undoManager: undoManager)
    }

    func removeGlossaryEntry(
        id: UUID,
        from presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let updated = preset.glossaryEntries.filter { $0.id != id }
        replaceGlossaryEntries(updated, for: presetUID, actionName: "Delete Glossary Term", undoManager: undoManager)
    }

    func applyPresetToSelectedJob(_ preset: ShowPreset, undoManager: UndoManager? = nil) {
        guard let jobUID = selectedJobUID ?? firstJob()?.uid else { return }
        assignPreset(preset, to: jobUID, undoManager: undoManager)
    }

    // MARK: - Crop Zones & Exclusion Masks

    func updateBottomZone(_ rect: NormalizedRect, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.bottomZone
        let clamped = rect.clamped()
        guard previous != clamped else { return }
        preset.bottomZone = clamped
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updateBottomZone(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Adjust Bottom Zone")
    }

    func updateTopZone(_ rect: NormalizedRect, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.topZone
        let clamped = rect.clamped()
        guard previous != clamped else { return }
        preset.topZone = clamped
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updateTopZone(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Adjust Top Zone")
    }

    func setTopZoneEnabled(_ enabled: Bool, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.hasTopZone
        guard previous != enabled else { return }
        preset.hasTopZone = enabled
        if enabled {
            selectedOverlayRegion = .topZone
        } else if selectedOverlayRegion == .topZone {
            selectedOverlayRegion = .bottomZone
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.setTopZoneEnabled(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName(enabled ? "Enable Top Zone" : "Disable Top Zone")
    }

    func toggleTopZone(for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        setTopZoneEnabled(!preset.hasTopZone, for: presetUID, undoManager: undoManager)
    }

    @discardableResult
    func addExclusionMask(for presetUID: UUID, rect: NormalizedRect? = nil, undoManager: UndoManager? = nil) -> UUID? {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return nil }
        let previousMasks = preset.exclusionMasks
        let nextNumber = previousMasks.count + 1
        let offset = Double((previousMasks.count % 4)) * 0.05
        let baseRect = rect ?? NormalizedRect(
            x: max(0.02, NormalizedRect.defaultExclusionMask.x - offset),
            y: min(0.85, NormalizedRect.defaultExclusionMask.y + offset),
            width: NormalizedRect.defaultExclusionMask.width,
            height: NormalizedRect.defaultExclusionMask.height
        )
        let created = ExclusionMask(label: "Mask \(nextNumber)", rect: baseRect)
        var updated = previousMasks
        updated.append(created)
        preset.exclusionMasks = updated
        selectedOverlayRegion = .exclusionMask(created.id)
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.restoreExclusionMasks(previousMasks, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Add Exclusion Mask")
        return created.id
    }

    func updateExclusionMask(
        _ maskID: UUID,
        rect: NormalizedRect,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previousMasks = preset.exclusionMasks
        guard let index = previousMasks.firstIndex(where: { $0.id == maskID }) else { return }
        let clamped = rect.clamped()
        guard previousMasks[index].rect != clamped else { return }
        var updated = previousMasks
        updated[index].rect = clamped
        preset.exclusionMasks = updated
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.restoreExclusionMasks(previousMasks, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Adjust Exclusion Mask")
    }

    func removeExclusionMask(_ maskID: UUID, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previousMasks = preset.exclusionMasks
        let updated = previousMasks.filter { $0.id != maskID }
        guard updated.count != previousMasks.count else { return }
        preset.exclusionMasks = updated
        if selectedOverlayRegion == .exclusionMask(maskID) {
            selectedOverlayRegion = .bottomZone
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.restoreExclusionMasks(previousMasks, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Remove Exclusion Mask")
    }

    func restoreExclusionMasks(_ masks: [ExclusionMask], for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previousMasks = preset.exclusionMasks
        preset.exclusionMasks = masks
        if case .exclusionMask(let id) = selectedOverlayRegion, !masks.contains(where: { $0.id == id }) {
            selectedOverlayRegion = .bottomZone
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.restoreExclusionMasks(previousMasks, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Update Exclusion Masks")
    }

    func resetZones(for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let prevBottom = preset.bottomZone
        let prevTop = preset.topZone
        let prevHasTop = preset.hasTopZone
        preset.bottomZone = .defaultBottomZone
        preset.topZone = .defaultTopZone
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self] _ in
            guard let model = self else { return }
            guard let target = model.fetchPresets().first(where: { $0.uid == presetUID }) else { return }
            target.bottomZone = prevBottom
            target.topZone = prevTop
            target.hasTopZone = prevHasTop
            try? model.container.mainContext.save()
        }
        undoManager?.setActionName("Reset Crop Zones")
    }

    /// Keyboard / accessibility helper to nudge any overlay region by coded pixels (undoable).
    func nudgeOverlayRegion(
        _ region: OverlayRegionSelection,
        dxPixels: Int,
        dyPixels: Int,
        codedWidth: Int,
        codedHeight: Int,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let dx = Double(dxPixels) / Double(max(1, codedWidth))
        let dy = Double(dyPixels) / Double(max(1, codedHeight))
        switch region {
        case .bottomZone:
            updateBottomZone(preset.bottomZone.moved(dx: dx, dy: dy), for: presetUID, undoManager: undoManager)
        case .topZone:
            updateTopZone(preset.topZone.moved(dx: dx, dy: dy), for: presetUID, undoManager: undoManager)
        case .exclusionMask(let id):
            if let mask = preset.exclusionMasks.first(where: { $0.id == id }) {
                updateExclusionMask(id, rect: mask.rect.moved(dx: dx, dy: dy), for: presetUID, undoManager: undoManager)
            }
        }
    }

    /// Keyboard / accessibility helper to resize any overlay region by coded pixels (undoable).
    func resizeOverlayRegion(
        _ region: OverlayRegionSelection,
        dwPixels: Int,
        dhPixels: Int,
        codedWidth: Int,
        codedHeight: Int,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let dw = Double(dwPixels) / Double(max(1, codedWidth))
        let dh = Double(dhPixels) / Double(max(1, codedHeight))
        switch region {
        case .bottomZone:
            updateBottomZone(preset.bottomZone.resized(dw: dw, dh: dh), for: presetUID, undoManager: undoManager)
        case .topZone:
            updateTopZone(preset.topZone.resized(dw: dw, dh: dh), for: presetUID, undoManager: undoManager)
        case .exclusionMask(let id):
            if let mask = preset.exclusionMasks.first(where: { $0.id == id }) {
                updateExclusionMask(id, rect: mask.rect.resized(dw: dw, dh: dh), for: presetUID, undoManager: undoManager)
            }
        }
    }

    // MARK: - Target Style Samples (Lossless PNG + Undoable Delete)

    /// Root folder for persisted preset and job assets, isolated to `/tmp` whenever
    /// `APP_STORE` is overridden for tests or snapshots.
    var presetAssetsRootDirectory: URL {
        if let assetsRootOverride {
            return assetsRootOverride
        }
        if Store.isOverridden {
            return FileManager.default.temporaryDirectory
                .appending(path: "MultiLockOnSystem-test-assets", directoryHint: .isDirectory)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return appSupport.appending(path: "Multi Lock-on System", directoryHint: .isDirectory)
    }

    func styleSampleData(filename: String, presetUID: UUID) -> Data? {
        StyleSampleStorage.readPNGData(
            filename: filename,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        )
    }

    @discardableResult
    func captureStyleSample(
        from frame: CGImage,
        zoneKind: ZoneKind,
        timestampSeconds: Double,
        label: String? = nil,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) -> StyleSampleReference? {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return nil }
        let zoneRect = (zoneKind == .top && preset.hasTopZone) ? preset.topZone : preset.bottomZone
        let masks = preset.exclusionMasks.map(\.rect)

        guard let ref = try? StyleSampleStorage.saveSample(
            from: frame,
            normalizedZone: zoneRect,
            exclusionMasks: masks,
            zoneKind: zoneKind,
            timestampSeconds: timestampSeconds,
            label: label,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        ) else {
            return nil
        }

        var updated = preset.styleSamples
        updated.append(ref)
        preset.styleSamples = updated
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.removeStyleSample(id: ref.id, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Capture Style Sample")
        return ref
    }

    func removeStyleSample(
        id: UUID,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let current = preset.styleSamples
        guard let index = current.firstIndex(where: { $0.id == id }) else { return }
        let removed = current[index]
        let backupPNG = StyleSampleStorage.readPNGData(
            filename: removed.filename,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        )

        var updated = current
        updated.remove(at: index)
        preset.styleSamples = updated
        try? container.mainContext.save()
        StyleSampleStorage.deleteSample(
            filename: removed.filename,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        )

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.restoreStyleSample(
                removed,
                pngData: backupPNG,
                at: index,
                for: presetUID,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName("Remove Style Sample")
    }

    func restoreStyleSample(
        _ reference: StyleSampleReference,
        pngData: Data?,
        at index: Int,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        guard let pngData,
              (try? StyleSampleStorage.writePNGData(
                  pngData, filename: reference.filename, rootDirectory: presetAssetsRootDirectory, presetUID: presetUID
              )) != nil else { return }
        var updated = preset.styleSamples
        if !updated.contains(where: { $0.id == reference.id }) {
            let clampedIdx = min(max(0, index), updated.count)
            updated.insert(reference, at: clampedIdx)
            preset.styleSamples = updated
            try? container.mainContext.save()
        }

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.removeStyleSample(id: reference.id, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Restore Style Sample")
    }
}

/// Portable allowlist. No model references, engine settings, asset filenames or template paths.
nonisolated struct ShowPresetBundle: Codable, Sendable {
    static let byteLimit = 2 * 1024 * 1024
    var version = 1
    var name: String
    var sourceLanguage: String
    var hasTopZone: Bool
    var bottomZone: NormalizedRect
    var topZone: NormalizedRect
    var exclusionMasks: [ExclusionMask]
    var timingRules: TimingCleanupRules
    var assStyle: ASSStyleOptions
    var glossaryEntries: [ShowGlossaryEntry]
    var honorificsPolicy: HonorificsPolicy
    var skipOPEDChaptersInOCR: Bool
    var ignoredSignStyles: [String]
    var openingStyles: [String]
    var endingStyles: [String]
    var characterVoiceNotes: [String: String] = [:]
    var customHonorifics: [CustomHonorificRule] = []
    /// 12-14a per-show typography. Omitted from the JSON when nil, so bundles without it stay unchanged.
    var assStyleProfile: ShowPresetASSStyleProfile? = nil
    /// 12-14b unified Character Sheet, relationships, and confirmed WavLM voice bank (thumbnails stripped).
    var characterSheet: ShowCharacterSheet? = nil
    /// 12-15b-1 export-only `[Script Info]` staff credits. Omitted from JSON when nil/empty.
    var staffCredits: ShowStaffCredits? = nil
    /// 12-15b-1 export-only filename template pattern. Omitted from JSON when nil/empty.
    var exportFilenameTemplate: String? = nil
    /// 12-20a-2 local Season Translation Memory. Omitted from JSON when nil/empty.
    var translationMemory: SeasonTranslationMemory? = nil
    /// 12-20a-2 scoped OCR Correction Memory. Omitted from JSON when nil/empty.
    var ocrCorrectionMemory: OCRCorrectionMemory? = nil
    /// 17d marked OP and ED ranges. Omitted from JSON when nil/empty.
    var seasonSongMarks: SeasonSongMarks? = nil
    /// 19e-2 texts that new episodes ignore. Omitted from JSON when nil/empty.
    var showNoise: ShowNoiseRules? = nil
    /// 18e openings, endings and saved song lines, without the files. Omitted from JSON when nil/empty.
    var series: ShowSeries? = nil
    /// 21r (S-182): Explicit Stage 1 Subtitle OCR Language. Omitted from JSON when nil/auto.
    var subtitleOCRLanguage: SubtitleOCRLanguage? = nil

    enum CodingKeys: String, CodingKey {
        case version, name, sourceLanguage, hasTopZone, bottomZone, topZone, exclusionMasks
        case timingRules, assStyle, glossaryEntries, honorificsPolicy, skipOPEDChaptersInOCR
        case ignoredSignStyles, openingStyles, endingStyles, characterVoiceNotes, customHonorifics
        case assStyleProfile, characterSheet, staffCredits, exportFilenameTemplate
        case translationMemory, ocrCorrectionMemory, seasonSongMarks, showNoise, series
        case subtitleOCRLanguage
    }

    init(
        version: Int = 1,
        name: String,
        sourceLanguage: String,
        hasTopZone: Bool,
        bottomZone: NormalizedRect,
        topZone: NormalizedRect,
        exclusionMasks: [ExclusionMask],
        timingRules: TimingCleanupRules,
        assStyle: ASSStyleOptions,
        glossaryEntries: [ShowGlossaryEntry],
        honorificsPolicy: HonorificsPolicy,
        skipOPEDChaptersInOCR: Bool,
        ignoredSignStyles: [String],
        openingStyles: [String],
        endingStyles: [String],
        characterVoiceNotes: [String: String] = [:],
        customHonorifics: [CustomHonorificRule] = [],
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        characterSheet: ShowCharacterSheet? = nil,
        staffCredits: ShowStaffCredits? = nil,
        exportFilenameTemplate: String? = nil,
        translationMemory: SeasonTranslationMemory? = nil,
        ocrCorrectionMemory: OCRCorrectionMemory? = nil,
        seasonSongMarks: SeasonSongMarks? = nil,
        showNoise: ShowNoiseRules? = nil,
        series: ShowSeries? = nil,
        subtitleOCRLanguage: SubtitleOCRLanguage? = nil
    ) {
        self.version = version
        self.name = name
        self.sourceLanguage = sourceLanguage
        self.hasTopZone = hasTopZone
        self.bottomZone = bottomZone
        self.topZone = topZone
        self.exclusionMasks = exclusionMasks
        self.timingRules = timingRules
        self.assStyle = assStyle
        self.glossaryEntries = glossaryEntries
        self.honorificsPolicy = honorificsPolicy
        self.skipOPEDChaptersInOCR = skipOPEDChaptersInOCR
        self.ignoredSignStyles = ignoredSignStyles
        self.openingStyles = openingStyles
        self.endingStyles = endingStyles
        self.characterVoiceNotes = characterVoiceNotes
        self.customHonorifics = customHonorifics
        self.assStyleProfile = assStyleProfile
        self.characterSheet = characterSheet?.strippingLocalThumbnailFilenames()
        self.staffCredits = staffCredits.flatMap { $0.isEmpty ? nil : $0 }
        let trimmedTemplate = exportFilenameTemplate?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.exportFilenameTemplate = (trimmedTemplate?.isEmpty == false) ? trimmedTemplate : nil
        self.translationMemory = (translationMemory?.isEmpty == true) ? nil : translationMemory
        self.ocrCorrectionMemory = (ocrCorrectionMemory?.isEmpty == true) ? nil : ocrCorrectionMemory
        self.seasonSongMarks = (seasonSongMarks?.isEmpty == true) ? nil : seasonSongMarks
        self.showNoise = (showNoise?.isEmpty == true) ? nil : showNoise
        self.series = series?.shared
        self.subtitleOCRLanguage = (subtitleOCRLanguage == .auto) ? nil : subtitleOCRLanguage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        name = try c.decode(String.self, forKey: .name)
        sourceLanguage = try c.decode(String.self, forKey: .sourceLanguage)
        hasTopZone = try c.decode(Bool.self, forKey: .hasTopZone)
        bottomZone = try c.decode(NormalizedRect.self, forKey: .bottomZone)
        topZone = try c.decode(NormalizedRect.self, forKey: .topZone)
        exclusionMasks = try c.decode([ExclusionMask].self, forKey: .exclusionMasks)
        timingRules = try c.decode(TimingCleanupRules.self, forKey: .timingRules)
        assStyle = try c.decode(ASSStyleOptions.self, forKey: .assStyle)
        glossaryEntries = try c.decode([ShowGlossaryEntry].self, forKey: .glossaryEntries)
        honorificsPolicy = try c.decode(HonorificsPolicy.self, forKey: .honorificsPolicy)
        skipOPEDChaptersInOCR = try c.decode(Bool.self, forKey: .skipOPEDChaptersInOCR)
        ignoredSignStyles = try c.decode([String].self, forKey: .ignoredSignStyles)
        openingStyles = try c.decode([String].self, forKey: .openingStyles)
        endingStyles = try c.decode([String].self, forKey: .endingStyles)
        characterVoiceNotes = try c.decodeIfPresent([String: String].self, forKey: .characterVoiceNotes) ?? [:]
        customHonorifics = try c.decodeIfPresent([CustomHonorificRule].self, forKey: .customHonorifics) ?? []
        assStyleProfile = try c.decodeIfPresent(ShowPresetASSStyleProfile.self, forKey: .assStyleProfile)
        characterSheet = try c.decodeIfPresent(ShowCharacterSheet.self, forKey: .characterSheet)?.strippingLocalThumbnailFilenames()
        let decodedCredits = try c.decodeIfPresent(ShowStaffCredits.self, forKey: .staffCredits)
        staffCredits = decodedCredits.flatMap { $0.isEmpty ? nil : $0 }
        let decodedTemplate = try c.decodeIfPresent(String.self, forKey: .exportFilenameTemplate)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        exportFilenameTemplate = (decodedTemplate?.isEmpty == false) ? decodedTemplate : nil
        let decodedTM = try c.decodeIfPresent(SeasonTranslationMemory.self, forKey: .translationMemory)
        translationMemory = (decodedTM?.isEmpty == true) ? nil : decodedTM
        let decodedOCR = try c.decodeIfPresent(OCRCorrectionMemory.self, forKey: .ocrCorrectionMemory)
        ocrCorrectionMemory = (decodedOCR?.isEmpty == true) ? nil : decodedOCR
        let decodedSongs = try c.decodeIfPresent(SeasonSongMarks.self, forKey: .seasonSongMarks)
        seasonSongMarks = (decodedSongs?.isEmpty == true) ? nil : decodedSongs
        let decodedNoise = try c.decodeIfPresent(ShowNoiseRules.self, forKey: .showNoise)
        showNoise = (decodedNoise?.isEmpty == true) ? nil : decodedNoise
        series = try c.decodeIfPresent(ShowSeries.self, forKey: .series)?.shared
        let decodedOCRLang = try c.decodeIfPresent(SubtitleOCRLanguage.self, forKey: .subtitleOCRLanguage)
        subtitleOCRLanguage = (decodedOCRLang == .auto) ? nil : decodedOCRLang
    }

    nonisolated enum BundleError: LocalizedError {
        case invalid, oversized, privateData

        var errorDescription: String? {
            switch self {
            case .invalid: "Choose a valid version 1 Show Preset JSON file."
            case .oversized: "Show Preset bundles must be 2 MB or smaller."
            case .privateData: "Remove local paths and credentials from the Show Preset before sharing."
            }
        }
    }

    private func validate() throws {
        guard version == 1, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !sourceLanguage.isEmpty, !assStyle.assFontName.isEmpty,
              (12...144).contains(assStyle.assFontSize), (0...300).contains(assStyle.assMarginV),
              (0...12).contains(assStyle.assOutlineWidth), (0...12).contains(assStyle.assShadowDepth),
              (-10_000...10_000).contains(assStyle.globalTimingOffsetMs),
              (200...5000).contains(timingRules.minDisplayDurationMs),
              (0...1000).contains(timingRules.mergeGapThresholdMs),
              Set(exclusionMasks.map(\.id)).count == exclusionMasks.count,
              Set(glossaryEntries.map(\.id)).count == glossaryEntries.count,
              glossaryEntries.allSatisfy({ !$0.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              ([bottomZone, topZone] + exclusionMasks.map(\.rect)).allSatisfy({ $0 == $0.clamped() })
        else { throw BundleError.invalid }

        var strings = [name, sourceLanguage, assStyle.assFontName] + exclusionMasks.map(\.label)
        strings += ignoredSignStyles + openingStyles + endingStyles
        for (character, note) in characterVoiceNotes { strings += [character, note] }
        for entry in glossaryEntries { strings += [entry.term, entry.readingOrAlias, entry.category] }
        for rule in customHonorifics { strings += [rule.suffix, rule.replacement, rule.notes] }
        if let assStyleProfile {
            strings += ASSStyleRole.allCases.map { assStyleProfile[$0].fontName }
            strings += [assStyleProfile.starterPresetID].compactMap { $0 }
        }
        if let characterSheet {
            guard Set(characterSheet.characters.map(\.id)).count == characterSheet.characters.count,
                  Set(characterSheet.relationships.map(\.id)).count == characterSheet.relationships.count
            else { throw BundleError.invalid }
            for entry in characterSheet.characters {
                guard !entry.canonicalName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw BundleError.invalid
                }
                strings += [entry.canonicalName, entry.speechRegisterAndMannerisms]
                strings += entry.aliases
                strings += [
                    entry.japaneseName, entry.japaneseReading, entry.honorificPreference,
                    entry.firstPersonPronoun, entry.firstAppearanceEpisode,
                    entry.dialogueStyleOverride?.fontName,
                    entry.dialogueStyleOverride?.primaryColorHex,
                    entry.dialogueStyleOverride?.outlineColorHex,
                ].compactMap { $0 }
                for profile in entry.voiceProfiles {
                    strings += [profile.label]
                    if let ep = profile.sampleEpisodeTitle { strings.append(ep) }
                }
            }
            for rule in characterSheet.relationships {
                strings += [rule.preferredAddressForm]
                if let note = rule.honorificNote { strings.append(note) }
            }
        }
        if let staffCredits {
            strings += [
                staffCredits.translation, staffCredits.editing, staffCredits.timing,
                staffCredits.qc, staffCredits.groupName,
            ].compactMap { $0 }
        }
        if let exportFilenameTemplate {
            strings.append(exportFilenameTemplate)
        }
        if let translationMemory {
            guard Set(translationMemory.entries.map(\.id)).count == translationMemory.entries.count else {
                throw BundleError.invalid
            }
            for entry in translationMemory.entries {
                strings += [entry.sourceText, entry.translatedText, entry.episodeTitle]
                strings += [entry.speakerLabel, entry.prevSourceContext, entry.nextSourceContext].compactMap { $0 }
            }
        }
        if let seasonSongMarks {
            guard Set(seasonSongMarks.marks.map(\.id)).count == seasonSongMarks.marks.count else { throw BundleError.invalid }
            for mark in seasonSongMarks.marks { strings += [mark.episodeTitle] + mark.lines.map(\.text) }
        }
        strings += showNoise?.rules.map(\.text) ?? []
        if let series {
            guard Set(series.templates.map(\.slot)).count == series.templates.count,
                  Set(series.karaokeBundles.map(\.slot)).count == series.karaokeBundles.count,
                  Set(series.audioSignatures.map(\.slot)).count == series.audioSignatures.count else { throw BundleError.invalid }
            // Titles and artists come from a public list, and they may have a slash in them.
            strings += [series.title] + series.slotChoices.keys + series.nameChoices.flatMap { [$0.spelling] + $0.replaced }
            for template in series.templates {
                strings.append(template.episodeTitle)
                // A subtitle can have two lines.
                strings += template.lines.flatMap { [$0.text, $0.secondaryText] }.flatMap { $0.components(separatedBy: "\n") }
            }
            for bundle in series.karaokeBundles {
                if let ep = bundle.sourceEpisodeTitle { strings.append(ep) }
                if let style = bundle.style { strings += [style.name, style.fontName] }
                strings += bundle.cueTimings.flatMap { $0.text.components(separatedBy: "\n") }
                strings += bundle.pageLines.flatMap { [$0.line.japanese, $0.line.romaji, $0.line.translation] }.flatMap { $0.components(separatedBy: "\n") }
            }
            for entry in series.audioSignatures {
                strings.append(entry.signature.label)
            }
        }
        if let ocrCorrectionMemory {
            guard Set(ocrCorrectionMemory.rules.map(\.id)).count == ocrCorrectionMemory.rules.count else {
                throw BundleError.invalid
            }
            for rule in ocrCorrectionMemory.rules {
                strings += [rule.pattern, rule.replacement]
                strings += [
                    rule.scope.sourceReleaseTag, rule.scope.visualStyleTag,
                    rule.scope.ocrEngine, rule.scope.languageCode,
                ].compactMap { $0 }
            }
        }
        for value in strings {
            try Task.checkCancellation()
            guard !value.contains("\0"), !value.contains("\n"), !value.contains("\r") else { throw BundleError.invalid }
            if value.contains(#/(?i)(?:^|\s)(?:/[^/\s]|~/|[a-z]:[\\/]|\\\\)|file://|(?:api[_ -]?key|token|password)\s*[:=]|bearer\s+\S+|sk-[\w-]{12,}|AIza[\w-]{25,}/#) {
                throw BundleError.privateData
            }
        }
    }

    @concurrent
    static func read(from url: URL) async throws -> Self {
        try Task.checkCancellation()
        guard url.isFileURL else { throw BundleError.invalid }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true else { throw BundleError.invalid }
        guard let size = info.fileSize, size <= byteLimit else { throw BundleError.oversized }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: byteLimit + 1) ?? Data()
        guard data.count <= byteLimit else { throw BundleError.oversized }
        try Task.checkCancellation()
        guard let bundle = try? JSONDecoder().decode(Self.self, from: data) else { throw BundleError.invalid }
        try bundle.validate()
        return bundle
    }

    @concurrent
    func write(to url: URL, openingPath: String?, endingPath: String?) async throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "json" else { throw BundleError.invalid }
        func styles(_ path: String?, fallback: [String]) -> [String] {
            guard let path, let template = ChapterHelper.loadTemplateBundle(fromPath: path, offsetMs: 0)
            else { return fallback }
            return Set(template.events.map(\.style)).sorted()
        }
        var bundle = self
        bundle.openingStyles = styles(openingPath, fallback: openingStyles)
        bundle.endingStyles = styles(endingPath, fallback: endingStyles)
        try bundle.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(bundle)
        guard data.count <= Self.byteLimit else { throw BundleError.oversized }
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
    }
}

extension ShowPreset {
    nonisolated static let defaultName = "New Show Preset"

    /// 18i: whether nobody chose this name: it is empty, one that the app gives, or a copy or numbered one of those.
    nonisolated static func isDefaultPlaceholderName(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name.isEmpty || name.wholeMatch(
            of: /(new (show )?preset|untitled (show|preset|show preset))( copy)*(\s*\d+|\s*\(\d+\))?/
        ) != nil
    }

    // These portable style names have no local file association. Keep them separate
    // from the two SwiftData fields that authorize reading local template files.
    var portableStyles: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: "preset.styles.\(uid)") as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: "preset.styles.\(uid)") }
    }

    /// Per-character voice & personality notes for `S-059` Single-Line Dialogue Polisher,
    /// backed by the unified `12-14b` `ShowCharacterSheet` (with legacy `UserDefaults` migration & mirror).
    var characterVoiceNotes: [String: String] {
        get { characterSheet.legacyVoiceNotesDictionary }
        set {
            var sheet = characterSheet
            let normalizedKeys = Set(newValue.keys.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            for idx in sheet.characters.indices {
                let key = sheet.characters[idx].canonicalName.lowercased()
                if !normalizedKeys.contains(key) {
                    sheet.characters[idx].speechRegisterAndMannerisms = ""
                }
            }
            for (rawName, rawNote) in newValue {
                sheet.upsertVoiceNote(rawNote, forCharacterName: rawName)
            }
            characterSheet = sheet
        }
    }

    func voiceNote(forCharacter name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let entry = characterSheet.character(matchingName: trimmed),
           !entry.speechRegisterAndMannerisms.isEmpty
        {
            return entry.speechRegisterAndMannerisms
        }
        let notes = characterVoiceNotes
        if let exact = notes[trimmed], !exact.isEmpty { return exact }
        return notes.first(where: { $0.key.caseInsensitiveCompare(trimmed) == .orderedSame })?.value
    }

    var shareableBundle: ShowPresetBundle {
        let styles = portableStyles
        let portableSheet = characterSheet.strippingLocalThumbnailFilenames()
        let credits = staffCredits
        return ShowPresetBundle(
            name: name, sourceLanguage: sourceLanguage, hasTopZone: hasTopZone, bottomZone: bottomZone,
            topZone: topZone, exclusionMasks: exclusionMasks, timingRules: timingRules, assStyle: assStyleOptions,
            glossaryEntries: glossaryEntries, honorificsPolicy: honorificsPolicy, skipOPEDChaptersInOCR: skipOPEDChaptersInOCR,
            ignoredSignStyles: styles["ignored"] ?? [], openingStyles: styles["opening"] ?? [], endingStyles: styles["ending"] ?? [],
            characterVoiceNotes: characterVoiceNotes, customHonorifics: customHonorifics,
            assStyleProfile: assStyleProfile,
            characterSheet: portableSheet.isEmpty ? nil : portableSheet,
            staffCredits: credits.isEmpty ? nil : credits,
            exportFilenameTemplate: exportFilenameTemplate,
            translationMemory: translationMemory.isEmpty ? nil : translationMemory,
            ocrCorrectionMemory: ocrCorrectionMemory.isEmpty ? nil : ocrCorrectionMemory,
            seasonSongMarks: seasonSongMarks.isEmpty ? nil : seasonSongMarks,
            showNoise: showNoise,
            series: series,
            subtitleOCRLanguage: subtitleOCRLanguage
        )
    }
}

extension AppModel {
    func importPresetBundle(from url: URL, undoManager: UndoManager?) async throws {
        let bundle = try await ShowPresetBundle.read(from: url)
        try Task.checkCancellation()
        let name = freePresetName(bundle.name.trimmingCharacters(in: .whitespacesAndNewlines))
        let preset = ShowPreset(
            name: name, sourceLanguage: bundle.sourceLanguage, subtitleOCRLanguage: bundle.subtitleOCRLanguage,
            hasTopZone: bundle.hasTopZone,
            bottomZone: bundle.bottomZone, topZone: bundle.topZone, exclusionMasks: bundle.exclusionMasks,
            timingRules: bundle.timingRules, assStyleOptions: bundle.assStyle, glossaryEntries: bundle.glossaryEntries
        )
        preset.honorificsPolicy = bundle.honorificsPolicy
        preset.skipOPEDChaptersInOCR = bundle.skipOPEDChaptersInOCR
        preset.customHonorifics = bundle.customHonorifics
        preset.assStyleProfile = bundle.assStyleProfile
        if let credits = bundle.staffCredits, !credits.isEmpty {
            preset.staffCredits = credits
        }
        preset.exportFilenameTemplate = bundle.exportFilenameTemplate
        if let tm = bundle.translationMemory, !tm.isEmpty {
            preset.translationMemory = tm
        }
        if let ocr = bundle.ocrCorrectionMemory, !ocr.isEmpty {
            preset.ocrCorrectionMemory = ocr
        }
        if let songs = bundle.seasonSongMarks, !songs.isEmpty { preset.seasonSongMarks = songs }
        if let noise = bundle.showNoise { preset.showNoise = noise }
        if let series = bundle.series { preset.series = series }
        let context = container.mainContext
        context.insert(preset)
        do { try context.save() } catch {
            context.delete(preset)
            throw error
        }
        preset.portableStyles = ["ignored": bundle.ignoredSignStyles, "opening": bundle.openingStyles, "ending": bundle.endingStyles]
        let importedSheet = ShowCharacterSheet.migratingLegacyVoiceNotes(
            bundle.characterVoiceNotes,
            into: bundle.characterSheet
        ).strippingLocalThumbnailFilenames()
        if !importedSheet.isEmpty {
            preset.characterSheet = importedSheet
            try? context.save()
        }
        let uid = preset.uid
        selectedPresetUID = uid
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.deletePreset(uid: uid, undoManager: undoManager)
        }
        undoManager?.setActionName("Import Show Preset")
    }

    // MARK: - Per-Character Voice Notes (S-059 Show Preset Memory -> Unified 12-14b Character Sheet)

    func updateCharacterVoiceNote(
        _ note: String,
        forCharacter character: String,
        in presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        let trimmedChar = character.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedChar.isEmpty,
              let preset = fetchPresets().first(where: { $0.uid == presetUID })
        else { return }
        let cleanedNote = note
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var updatedSheet = preset.characterSheet
        updatedSheet.upsertVoiceNote(cleanedNote, forCharacterName: trimmedChar)
        updatePresetCharacterSheet(
            updatedSheet,
            for: presetUID,
            actionName: cleanedNote.isEmpty ? "Remove Character Voice Note" : "Remember Character Voice Note",
            undoManager: undoManager
        )
    }

    // MARK: - S-051 Glossary Auto-Extractor & Snippet Playback

    func cancelGlossaryExtractBackgroundWork() {
        glossaryExtractTask?.cancel()
        glossaryExtractTask = nil
        glossaryExtractProcessBox.terminateTreeAndClear()
        isExtractingGlossary = false
    }

    /// Collects cues from the active job and optional Sub Compare tracks for glossary scanning.
    func collectGlossaryExtractionSources() -> (
        cues: [WorkerGlossaryCueInput],
        subCompareCandidateStrings: [String],
        summaryLabel: String
    ) {
        var cues: [WorkerGlossaryCueInput] = []
        if let job = activeExportJob() {
            let jobCues = fetchCues(for: job.uid)
            cues = jobCues.compactMap { cue in
                guard !cue.isNoise else { return nil }
                let text = cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines)
                let orig = cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty || !orig.isEmpty else { return nil }
                return WorkerGlossaryCueInput(
                    id: cue.uid.uuidString,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: text,
                    sttOriginal: orig
                )
            }
        }

        if cues.isEmpty && !subCompareRows.isEmpty {
            cues = subCompareRows.compactMap { row in
                let text = row.masterText.trimmingCharacters(in: .whitespacesAndNewlines)
                let orig = row.originalCC.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty || !orig.isEmpty else { return nil }
                return WorkerGlossaryCueInput(
                    id: row.id.uuidString,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    text: text,
                    sttOriginal: orig
                )
            }
        }

        var compareStrings: [String] = []
        if subCompareTracks.count >= 2 {
            for row in subCompareRows where row.status == .minorDiff || row.status == .majorDiff {
                let texts = (0..<4).compactMap { slot -> String? in
                    guard let cell = row.cells[slot] else { return nil }
                    let cleaned = ASSTagPreserver.stripTags(cell.text).plainText
                    return cleaned.isEmpty ? nil : cleaned
                }
                if Set(texts).count >= 2 {
                    compareStrings.append(texts.joined(separator: " || "))
                }
                if compareStrings.count >= 150 { break }
            }
        }

        var parts: [String] = []
        if !cues.isEmpty { parts.append("\(cues.count) cues") }
        if subCompareTracks.count >= 2 { parts.append("\(subCompareTracks.count) Sub Compare tracks") }
        let label = parts.isEmpty ? "No episode cues loaded" : parts.joined(separator: " + ")
        return (cues, compareStrings, label)
    }

    /// Fast zero-AI cross-track consensus pre-pass over `Sub Compare` tracks and active job cues.
    @discardableResult
    func runGlossaryConsensusPrePass(for presetUID: UUID) -> [ExtractedGlossaryCandidate] {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return [] }
        let sources = collectGlossaryExtractionSources()
        guard !sources.cues.isEmpty || !subCompareTracks.isEmpty else {
            glossaryExtractErrorMessage = "Load an episode job or Sub Compare tracks before scanning for glossary terms."
            return []
        }

        let existingLower = Set(preset.glossaryEntries.map { $0.term.lowercased() })
        let prepass = GlossaryConsensusPrePass.extract(
            subCompareTracks: subCompareTracks,
            cues: sources.cues.map { ($0.startMs, $0.text, $0.sttOriginal) },
            existingGlossary: preset.glossaryEntries
        )

        let mapped = prepass.map { item in
            let already = existingLower.contains(item.term.lowercased())
            return ExtractedGlossaryCandidate(
                term: item.term,
                readingOrAlias: item.reading,
                category: item.category,
                occurrenceCount: item.occurrenceCount,
                variants: item.variants,
                honorificUsage: item.honorificUsage,
                sampleTimestampsMs: item.sampleTimestampsMs,
                note: item.note,
                isSelected: !already,
                sourceKind: .consensus,
                alreadyInGlossary: already
            )
        }

        glossaryExtractTargetPresetUID = presetUID
        glossaryExtractCandidates = mapped
        glossaryExtractErrorMessage = nil
        glossaryExtractStatusMessage = mapped.isEmpty
            ? "Quick Scan found no new recurring proper nouns in \(sources.summaryLabel)."
            : "Quick Scan (zero-AI) found \(mapped.count) glossary \(mapped.count == 1 ? "candidate" : "candidates") from \(sources.summaryLabel)."
        return mapped
    }

    /// Opt-in `S-051` AI Glossary Auto-Extract combining the zero-AI consensus pre-pass with `extract_glossary`.
    func runAIGlossaryExtraction(
        for presetUID: UUID,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockResponses: [String]? = nil
    ) {
        guard !isExtractingGlossary,
              let preset = fetchPresets().first(where: { $0.uid == presetUID })
        else { return }

        let sources = collectGlossaryExtractionSources()
        guard !sources.cues.isEmpty || !sources.subCompareCandidateStrings.isEmpty else {
            glossaryExtractErrorMessage = "Load episode cues or Sub Compare tracks before running AI Glossary Auto-Extract."
            return
        }

        // Run fast zero-AI consensus pre-pass first so cross-track conflicts are immediately captured
        let consensusCandidates = GlossaryConsensusPrePass.extract(
            subCompareTracks: subCompareTracks,
            cues: sources.cues.map { ($0.startMs, $0.text, $0.sttOriginal) },
            existingGlossary: preset.glossaryEntries
        )

        let target: LinePolishProviderTarget
        let launch: WorkerLaunchConfiguration?
        let workerModel: String
        do {
            (target, launch) = try textEngineLaunch(override: launchOverride, mocked: mockResponses != nil)
            workerModel = try target.workerModel
        } catch {
            glossaryExtractErrorMessage = error.localizedDescription
            return
        }

        let effectiveEngine: String = {
            if (target.engine == "openAICustom" || target.engine == "cloudLLM"),
               target.model.lowercased().contains("claude")
            {
                return "anthropic"
            }
            return target.engine
        }()

        let existingGlossary = preset.glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }
        let existingLower = Set(preset.glossaryEntries.map { $0.term.lowercased() })

        let payload = WorkerExtractGlossaryPayload(
            engine: effectiveEngine,
            model: workerModel,
            baseURL: target.baseURL,
            temperature: 0.15,
            sourceLanguage: preset.sourceLanguage,
            honorificsPolicy: preset.honorificsPolicy.rawValue,
            existingGlossary: existingGlossary,
            cues: sources.cues,
            subCompareCandidates: sources.subCompareCandidateStrings,
            maxRateLimitWaitSeconds: engines.configuration.geminiMaxRateLimitWaitSeconds,
            mockResponses: mockResponses
        )

        glossaryExtractTargetPresetUID = presetUID
        isExtractingGlossary = true
        glossaryExtractErrorMessage = nil
        glossaryExtractStatusMessage = nil
        let run = activity("Extract Glossary", page: .presetsGlossary, step: "Extracting terms with \(target.model)…")
        let procBox = run.workerBox()
        glossaryExtractProcessBox = procBox

        glossaryExtractTask?.cancel()
        glossaryExtractTask = run.task { [weak self] in
            guard let self else { return }
            defer {
                if self.glossaryExtractProcessBox === procBox {
                    self.glossaryExtractTask = nil
                    self.isExtractingGlossary = false
                    if !Task.isCancelled { run.finish(error: self.glossaryExtractErrorMessage) }
                }
            }

            do {
                let result: WorkerExtractGlossaryResult
                if let launch {
                    let execution = try await WorkerProcessClient.execute(
                        request: .extractGlossary(payload),
                        launch: launch,
                        processBox: procBox,
                        deadline: LocalLLMSupport.deadline(engine: payload.engine, baseURL: payload.baseURL, seconds: 330)
                    ) { [weak self] event in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.glossaryExtractProcessBox === procBox, self.isExtractingGlossary else { return }
                            run.report(event.message, fraction: event.fraction)
                        }
                    }
                    guard let response = execution.terminalEvent.glossaryExtractResult else {
                        self.glossaryExtractErrorMessage = "Python worker finished without returning glossary candidates."
                        return
                    }
                    result = response
                } else {
                    result = try await AppleFoundationModelsRunner().glossary(payload)
                }
                guard !Task.isCancelled, self.glossaryExtractProcessBox === procBox else { return }

                // Merge AI candidates with zero-AI consensus pre-pass so cross-track variants and timestamps stay intact
                let consensusByKey = Dictionary(
                    consensusCandidates.map { ($0.term.lowercased(), $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                var merged: [ExtractedGlossaryCandidate] = []
                var seenKeys: Set<String> = []

                for ai in result.candidates {
                    let key = ai.term.lowercased()
                    guard seenKeys.insert(key).inserted else { continue }
                    let already = existingLower.contains(key)
                    if let pre = consensusByKey[key] {
                        let combinedVariants = Array(NSOrderedSet(array: ai.variants + pre.variants).compactMap { $0 as? String })
                        let combinedTimestamps = ai.sampleTimestampsMs.isEmpty ? pre.sampleTimestampsMs : ai.sampleTimestampsMs
                        merged.append(
                            ExtractedGlossaryCandidate(
                                term: ai.term,
                                readingOrAlias: ai.reading.isEmpty ? pre.reading : ai.reading,
                                category: ai.category,
                                occurrenceCount: max(ai.occurrenceCount, pre.occurrenceCount),
                                variants: combinedVariants,
                                honorificUsage: ai.honorificUsage.isEmpty ? pre.honorificUsage : ai.honorificUsage,
                                sampleTimestampsMs: combinedTimestamps,
                                note: ai.note.isEmpty ? pre.note : ai.note,
                                isSelected: !already,
                                sourceKind: .merged,
                                alreadyInGlossary: already
                            )
                        )
                    } else {
                        merged.append(
                            ExtractedGlossaryCandidate(
                                term: ai.term,
                                readingOrAlias: ai.reading,
                                category: ai.category,
                                occurrenceCount: ai.occurrenceCount,
                                variants: ai.variants,
                                honorificUsage: ai.honorificUsage,
                                sampleTimestampsMs: ai.sampleTimestampsMs,
                                note: ai.note,
                                isSelected: !already,
                                sourceKind: .ai,
                                alreadyInGlossary: already
                            )
                        )
                    }
                }

                // Retain high-signal cross-track conflicts from consensus pre-pass even if omitted by AI
                for pre in consensusCandidates where pre.variants.count > 1 && !seenKeys.contains(pre.term.lowercased()) {
                    let key = pre.term.lowercased()
                    seenKeys.insert(key)
                    let already = existingLower.contains(key)
                    merged.append(
                        ExtractedGlossaryCandidate(
                            term: pre.term,
                            readingOrAlias: pre.reading,
                            category: pre.category,
                            occurrenceCount: pre.occurrenceCount,
                            variants: pre.variants,
                            honorificUsage: pre.honorificUsage,
                            sampleTimestampsMs: pre.sampleTimestampsMs,
                            note: pre.note,
                            isSelected: !already,
                            sourceKind: .consensus,
                            alreadyInGlossary: already
                        )
                    )
                }

                self.glossaryExtractCandidates = merged
                self.glossaryExtractStatusMessage = "Extracted \(merged.count) glossary \(merged.count == 1 ? "candidate" : "candidates") with \(result.model)."
            } catch is CancellationError {
                guard self.glossaryExtractProcessBox === procBox else { return }
                self.glossaryExtractStatusMessage = "Glossary extraction cancelled."
            } catch {
                guard self.glossaryExtractProcessBox === procBox else { return }
                self.glossaryExtractErrorMessage = error.localizedDescription
            }
        }
    }

    /// Merges checked `glossaryExtractCandidates` into the active Show Preset glossary (undoable via `⌘Z`).
    @discardableResult
    func mergeSelectedGlossaryCandidates(
        into presetUID: UUID,
        undoManager: UndoManager? = nil
    ) -> Int {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return 0 }
        let selected = glossaryExtractCandidates.filter {
            $0.isSelected && !$0.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !selected.isEmpty else { return 0 }

        var updated = preset.glossaryEntries
        var mergedCount = 0
        for candidate in selected {
            let term = candidate.term.trimmingCharacters(in: .whitespacesAndNewlines)
            let reading = candidate.readingOrAlias.trimmingCharacters(in: .whitespacesAndNewlines)
            let category = ShowGlossaryEntry.categories.contains(candidate.category) ? candidate.category : "Term"
            if let existingIdx = updated.firstIndex(where: { $0.term.caseInsensitiveCompare(term) == .orderedSame }) {
                if updated[existingIdx].readingOrAlias.isEmpty && !reading.isEmpty {
                    updated[existingIdx].readingOrAlias = reading
                    mergedCount += 1
                }
            } else {
                updated.append(ShowGlossaryEntry(term: term, readingOrAlias: reading, category: category))
                mergedCount += 1
            }
        }

        if mergedCount > 0 {
            replaceGlossaryEntries(
                updated,
                for: presetUID,
                actionName: "Merge Extracted Glossary Terms",
                undoManager: undoManager
            )
        }

        let mergedLower = Set(updated.map { $0.term.lowercased() })
        glossaryExtractCandidates = glossaryExtractCandidates.map { item in
            var copy = item
            if mergedLower.contains(item.term.lowercased()) {
                copy.alreadyInGlossary = true
                copy.isSelected = false
            }
            return copy
        }
        glossaryExtractStatusMessage = mergedCount > 0
            ? "Merged \(mergedCount) \(mergedCount == 1 ? "term" : "terms") into “\(preset.name)” (⌘Z to undo)."
            : "Selected terms are already present in “\(preset.name)”."
        return mergedCount
    }

    /// Resolves the best available companion video URL for 1-click glossary snippet playback.
    func glossaryCompanionVideoURL() -> URL? {
        if let url = subComparePlayer.loadedVideoURL, FileManager.default.fileExists(atPath: url.path) { return url }
        if let url = timingFixerPlayer.loadedVideoURL, FileManager.default.fileExists(atPath: url.path) { return url }
        if let url = aiDraftsPlayer.loadedVideoURL, FileManager.default.fileExists(atPath: url.path) { return url }
        if let job = activeExportJob(), job.hasAudioMedia {
            let url = URL(fileURLWithPath: job.effectiveMediaPath)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let url = subCompareVideoURL, FileManager.default.fileExists(atPath: url.path) { return url }
        if let url = timingFixerVideoURL, FileManager.default.fileExists(atPath: url.path) { return url }
        return nil
    }

    /// Plays a short snippet around `timestampMs` via `PsychoFramePlayerController.playRange(...)` so users
    /// can immediately verify character pronunciation and spelling against the companion video.
    func playGlossarySnippet(timestampMs: Int) {
        if activeGlossarySnippetTimestampMs == timestampMs {
            stopGlossarySnippetPlayback()
            return
        }

        let start = max(0, timestampMs - 300)
        let end = timestampMs + 3_200

        let activeController: PsychoFramePlayerController? = {
            if subComparePlayer.isFileLoaded { return subComparePlayer }
            if timingFixerPlayer.isFileLoaded { return timingFixerPlayer }
            if aiDraftsPlayer.isFileLoaded { return aiDraftsPlayer }
            if glossarySnippetPlayer.isFileLoaded { return glossarySnippetPlayer }
            return nil
        }()

        if let controller = activeController {
            activeGlossarySnippetTimestampMs = timestampMs
            controller.playRange(startMs: start, endMs: end, preRollMs: 800, loop: false)
            return
        }

        guard let videoURL = glossaryCompanionVideoURL() else {
            glossaryExtractStatusMessage = "Load a video in Capture & Queue, Sub Compare, or Timing Fixer to play pronunciation snippets."
            return
        }

        activeGlossarySnippetTimestampMs = timestampMs
        if glossarySnippetPlayer.loadedVideoURL != videoURL {
            glossarySnippetPlayer.openVideo(url: videoURL, initialSeekMs: max(0, start - 800))
            Task { @MainActor [weak self] in
                guard let self else { return }
                for _ in 0..<25 {
                    if self.glossarySnippetPlayer.isFileLoaded {
                        if self.activeGlossarySnippetTimestampMs == timestampMs {
                            self.glossarySnippetPlayer.playRange(startMs: start, endMs: end, preRollMs: 800, loop: false)
                        }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
        } else {
            glossarySnippetPlayer.playRange(startMs: start, endMs: end, preRollMs: 800, loop: false)
        }
    }

    func stopGlossarySnippetPlayback() {
        activeGlossarySnippetTimestampMs = nil
        if glossarySnippetPlayer.isPlaying { glossarySnippetPlayer.pause() }
        if subComparePlayer.isPlaying { subComparePlayer.pause() }
        if timingFixerPlayer.isPlaying { timingFixerPlayer.pause() }
        if aiDraftsPlayer.isPlaying { aiDraftsPlayer.pause() }
    }
}

/// Candidate entry surfaced inside `PresetsGlossaryView`'s Auto-Extract Glossary workflow (`S-051`).
struct ExtractedGlossaryCandidate: Identifiable, Equatable, Sendable {
    enum SourceKind: String, Sendable {
        case consensus
        case ai
        case merged

        var label: String {
            switch self {
            case .consensus: "Cross-Track"
            case .ai: "AI"
            case .merged: "AI + Consensus"
            }
        }
    }

    var id: UUID = UUID()
    var term: String
    var readingOrAlias: String
    var category: String
    var occurrenceCount: Int
    var variants: [String]
    var honorificUsage: String
    var sampleTimestampsMs: [Int]
    var note: String
    var isSelected: Bool
    var sourceKind: SourceKind
    var alreadyInGlossary: Bool

    var hasVariantConflict: Bool {
        variants.count > 1
    }
}

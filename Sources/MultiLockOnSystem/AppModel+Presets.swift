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
            job.selectedAudioTrackIndex = best
            if let track = job.probedAudioTracks.first(where: { $0.audioIndex == best }) {
                job.selectedAudioTrackLabel = track.displayLabel
            }
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.updatePresetSourceLanguage(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Change Source Language")
    }

    func addPreset(name: String = "New Show Preset", undoManager: UndoManager? = nil) {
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
        guard let preset = fetchPresets().first(where: { $0.uid == uid }) else { return }
        let snapshotName = preset.name
        let snapshotLang = preset.sourceLanguage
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

        container.mainContext.delete(preset)
        try? container.mainContext.save()
        if selectedPresetUID == uid { selectedPresetUID = nil }

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            let restored = ShowPreset(
                uid: uid,
                name: snapshotName,
                sourceLanguage: snapshotLang,
                hasTopZone: snapshotTop,
                bottomZone: snapshotBottomZone,
                topZone: snapshotTopZone,
                exclusionMasks: snapshotMasks,
                styleSamples: snapshotSamples,
                timingRules: snapshotTiming,
                assStyleOptions: snapshotASSStyle,
                glossaryEntries: snapshotGlossaryEntries
            )
            restored.honorificsPolicy = honorificsPolicy
            restored.skipOPEDChaptersInOCR = skipOPEDChaptersInOCR
            restored.openingTemplateASSPath = openingTemplateASSPath
            restored.endingTemplateASSPath = endingTemplateASSPath
            model.container.mainContext.insert(restored)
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
        duplicate.honorificsPolicy = source.honorificsPolicy
        duplicate.skipOPEDChaptersInOCR = source.skipOPEDChaptersInOCR
        duplicate.openingTemplateASSPath = source.openingTemplateASSPath
        duplicate.endingTemplateASSPath = source.endingTemplateASSPath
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

    func renamePreset(_ newName: String, for presetUID: UUID, undoManager: UndoManager? = nil) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let preset = fetchPresets().first(where: { $0.uid == presetUID }),
              preset.name != trimmed
        else { return }
        let previous = preset.name
        preset.name = trimmed
        for job in fetchJobs() where job.presetUID == presetUID {
            job.presetName = trimmed
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self else { return }
            model.renamePreset(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Rename Show Preset")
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

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import SwiftData

/// Cue-level triage, inline editing, timing nudges, split/merge/delete with Undo,
/// cropped frame loading, and Show Glossary additions shared by `Flagged Review` and `STT Compare`.
extension AppModel {
    // MARK: - Cue Crop Image & Full-Frame Loader

    func cropRequest(for cue: SubtitleCue) -> ReviewCropRequest {
        ReviewCropRequest(
            directory: stageCache.stage1CropsDirectory(for: cue.jobUID), filename: cue.cropFilename,
            revision: cacheRevision, cueID: cue.uid, timestamp: cue.startMs, zone: cue.zoneRaw,
            rect: cue.effectiveCropRectJSON
        )
    }

    func fallbackCrop(for cue: SubtitleCue) async -> CGImage? {
        // Seed / fallback preview: render crisp synthetic subtitle frame cropped to the cue's active zone
        let job = fetchJob(uid: cue.jobUID)
        let zoneRect = cue.effectiveCropRect
            ?? (cue.zoneRaw == "top" ? NormalizedRect.defaultTopZone : NormalizedRect.defaultBottomZone)
        return await Self.renderCrop(
            aspect: job?.probedMediaInfo.displayAspectRatioValue ?? (16.0 / 9.0),
            timestamp: Double(cue.startMs) / 1000.0, title: job?.title ?? "Subtitle Preview", zoneRect: zoneRect
        )
    }

    @concurrent
    private nonisolated static func renderCrop(
        aspect: Double, timestamp: Double, title: String, zoneRect: NormalizedRect
    ) async -> CGImage? {
        guard !Task.isCancelled, let full = SyntheticFrameRenderer.render(
            displayAspectRatio: aspect, timestamp: timestamp, jobTitle: title
        ) else { return nil }
        let pxRect = CGRect(
            x: zoneRect.x * Double(full.width),
            y: zoneRect.y * Double(full.height),
            width: max(32, zoneRect.width * Double(full.width)),
            height: max(24, zoneRect.height * Double(full.height))
        ).integral
        return full.cropping(to: pxRect) ?? full
    }

    /// Returns a full video frame at `cue.startMs` (using live ffmpeg if the source video exists,
    /// otherwise rendering a crisp synthetic frame).
    func loadFullFrame(for cue: SubtitleCue) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        fullFrameGeneration &+= 1
        let generation = fullFrameGeneration
        fullFrameProcess?.cancel()
        let box = LocalProcessBox()
        fullFrameProcess = box
        defer { if fullFrameGeneration == generation { fullFrameProcess = nil } }

        let job = fetchJob(uid: cue.jobUID)
        let timestamp = Double(cue.startMs + max(0, (cue.endMs - cue.startMs) / 2)) / 1000.0
        let result = await Self.decodeFullFrame(
            source: job?.sourcePath, ffmpeg: dependencies.probes[.ffmpeg]?.executablePath, timestamp: timestamp,
            dar: job?.probedMediaInfo.displayAspectRatioValue ?? (16.0 / 9.0), title: job?.title ?? "Preview Frame",
            box: box
        )
        guard !Task.isCancelled, generation == fullFrameGeneration else { return nil }
        return result
    }

    @concurrent
    private nonisolated static func decodeFullFrame(
        source: String?, ffmpeg: String?, timestamp: Double, dar: Double, title: String, box: LocalProcessBox
    ) async -> CGImage? {
        if let source, let ffmpeg, FileManager.default.fileExists(atPath: source) {
            let args = FFmpegFrameCommand.arguments(
                forVideoPath: source, atSeconds: timestamp, decodeMode: .software, maxDimension: 1280
            )
            if let result = try? await box.run(executable: ffmpeg, arguments: args, timeout: 30),
               !Task.isCancelled, result.status == 0,
               let image = CGImageSourceCreateWithData(result.stdout as CFData, nil),
               let frame = CGImageSourceCreateImageAtIndex(image, 0, nil) { return frame }
        }
        guard !Task.isCancelled else { return nil }
        return SyntheticFrameRenderer.render(displayAspectRatio: dar, timestamp: timestamp, jobTitle: title)
    }

    // MARK: - Triage & Undoable Cue Mutations

    /// Marks `uid` verified, advances selection to the next cue in `visibleCueUIDs` (if any),
    /// and registers full `⌘Z` undo restoring both verification state and selection.
    func verifyCueAndAdvance(
        uid: UUID,
        visibleCueUIDs: [UUID],
        undoManager: UndoManager? = nil
    ) {
        guard let cue = fetchCue(uid: uid) else { return }
        let prevVerified = cue.isVerified
        let prevSelection = selectedCueUID

        let nextSelection: UUID?
        if let idx = visibleCueUIDs.firstIndex(of: uid) {
            if idx + 1 < visibleCueUIDs.count {
                nextSelection = visibleCueUIDs[idx + 1]
            } else if idx > 0 {
                nextSelection = visibleCueUIDs[idx - 1]
            } else {
                nextSelection = nil
            }
        } else {
            nextSelection = visibleCueUIDs.first(where: { $0 != uid })
        }

        cue.isVerified = true
        updateFlaggedCount(for: cue.jobUID)
        selectedCueUID = nextSelection
        try? container.mainContext.save()
        recordApprovedTranslationMemory(for: cue)
        if !cue.engineAText.isEmpty && cue.engineAText != cue.editedText {
            observeManualOCREdit(before: cue.engineAText, after: cue.editedText, for: cue)
        }
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            if let restored = model.fetchCue(uid: uid) {
                restored.isVerified = prevVerified
                model.updateFlaggedCount(for: restored.jobUID)
            }
            model.selectedCueUID = prevSelection
            try? model.container.mainContext.save()
            model.syncMenuState()
        }
        undoManager?.setActionName("Verify Cue")
    }

    func toggleCueTypeset(uid: UUID, undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid) else { return }
        let previous = cue.isTypeset
        cue.isTypeset.toggle()
        var reasons = cue.flagReasons.filter { $0 != CueFlagReason.typeset.rawValue }
        if cue.isTypeset {
            reasons.append(CueFlagReason.typeset.rawValue)
        }
        cue.flagReasonsRaw = reasons.joined(separator: "|")
        updateFlaggedCount(for: cue.jobUID)
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCue(uid: uid) {
                target.isTypeset = previous
                var restoredReasons = target.flagReasons.filter { $0 != CueFlagReason.typeset.rawValue }
                if previous { restoredReasons.append(CueFlagReason.typeset.rawValue) }
                target.flagReasonsRaw = restoredReasons.joined(separator: "|")
                model.updateFlaggedCount(for: target.jobUID)
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Toggle Typeset")
    }

    func nudgeCueTiming(
        uid: UUID,
        deltaStartMs: Int,
        deltaEndMs: Int,
        undoManager: UndoManager? = nil
    ) {
        guard let cue = fetchCue(uid: uid) else { return }
        let locks = cue.cueLocks
        let effectiveDeltaStart = locks.canMutateStart ? deltaStartMs : 0
        let effectiveDeltaEnd = locks.canMutateEnd ? deltaEndMs : 0
        if (deltaStartMs != 0 && !locks.canMutateStart) || (deltaEndMs != 0 && !locks.canMutateEnd) {
            lastBatchSkippedLockedCount = 1
        }
        let wasModified = cue.userModifiedTiming
        let prevStart = cue.startMs
        let prevEnd = cue.endMs

        let nextStart = max(0, prevStart + effectiveDeltaStart)
        let nextEnd = locks.canMutateEnd ? max(nextStart + 150, prevEnd + effectiveDeltaEnd) : prevEnd
        guard nextStart < nextEnd, nextStart != prevStart || nextEnd != prevEnd else { return }

        cue.userModifiedTiming = true
        cue.startMs = nextStart
        cue.endMs = nextEnd
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCue(uid: uid) {
                target.userModifiedTiming = wasModified
                target.startMs = prevStart
                target.endMs = prevEnd
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Adjust Cue Timing")
    }

    /// 12-21b Measures rendered pixel width for one cue against the active job's Show Preset ASS style profile.
    func renderedWidthReport(for cue: SubtitleCue) -> RenderedCueWidthReport? {
        guard !cue.isNoise, !cue.isTypeset,
              !cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let job = fetchJob(uid: cue.jobUID),
              let preset = resolvedPreset(for: job)
        else { return nil }
        let profile = preset.effectiveASSStyleProfile
        let role: ASSStyleRole = cue.zoneRaw == "top" ? .top : .default
        return RenderedWidthMeasureEngine.measureCue(
            cue.editedText,
            profile: profile,
            role: role,
            playResX: max(320, job.videoWidth),
            playResY: max(240, job.videoHeight)
        )
    }

    /// 12-21b Applies an approved `CueSplitPreview` from `IntelligentCueSplitEngine` in one atomic `⌘Z` step.
    @discardableResult
    func applyIntelligentCueSplit(
        _ preview: CueSplitPreview,
        forJob jobUID: UUID,
        undoManager: UndoManager? = nil
    ) -> UUID? {
        flushPendingCueEdits()
        guard preview.canApply, let first = preview.firstHalf, let second = preview.secondHalf else {
            if preview.blockedByLock { lastBatchSkippedLockedCount = 1 }
            return nil
        }
        guard let cue = fetchCue(uid: preview.originalCue.id), cue.jobUID == jobUID else { return nil }
        guard cue.cueLocks.isDisjoint(with: .all) else {
            lastBatchSkippedLockedCount = 1
            return nil
        }

        let origStart = cue.startMs
        let origEnd = cue.endMs
        let origText = cue.editedText
        let modifiedText = cue.userModifiedText
        let modifiedTiming = cue.userModifiedTiming

        cue.userModifiedText = true
        cue.userModifiedTiming = true
        cue.startMs = first.startMs
        cue.endMs = first.endMs
        cue.editedText = first.text

        let newCue = SubtitleCue(
            jobUID: cue.jobUID,
            index: cue.index + 1,
            startMs: second.startMs,
            endMs: second.endMs,
            zoneRaw: cue.zoneRaw,
            engineAText: cue.engineAText,
            engineBText: second.text,
            editedText: second.text,
            isItalic: cue.isItalic,
            isDualSpeaker: false,
            isVerified: false,
            flagReasons: cue.flagReasons,
            sttOriginal: cue.sttOriginal,
            sttRomanized: cue.sttRomanized,
            sttEnglish: cue.sttEnglish,
            cropFilename: cue.cropFilename,
            effectiveCropRect: cue.effectiveCropRect
        )
        newCue.sttSpeakerLabel = cue.sttSpeakerLabel
        newCue.userModifiedText = true
        newCue.userModifiedTiming = true
        newCue.hasLowTimingConfidence = cue.hasLowTimingConfidence
        newCue.timingWarningReason = cue.timingWarningReason
        newCue.stage2Confidence = cue.stage2Confidence
        let newUID = newCue.uid
        container.mainContext.insert(newCue)
        reindexCues(for: cue.jobUID)
        try? container.mainContext.save()
        syncMenuState()

        let origUID = cue.uid
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            if let added = model.fetchCue(uid: newUID) {
                model.container.mainContext.delete(added)
            }
            if let restored = model.fetchCue(uid: origUID) {
                restored.userModifiedText = modifiedText
                restored.userModifiedTiming = modifiedTiming
                restored.startMs = origStart
                restored.endMs = origEnd
                restored.editedText = origText
                model.reindexCues(for: restored.jobUID)
            }
            try? model.container.mainContext.save()
            model.syncMenuState()
            undoManager?.registerUndo(withTarget: model) { [weak undoManager] m in
                _ = m.applyIntelligentCueSplit(preview, forJob: jobUID, undoManager: undoManager)
            }
            undoManager?.setActionName("Split Cue")
        }
        undoManager?.setActionName("Split Cue")
        return newUID
    }

    /// Splits a cue cleanly into two sequential halves at its temporal midpoint, with full `⌘Z` undo.
    @discardableResult
    func splitCue(uid: UUID, undoManager: UndoManager? = nil) -> UUID? {
        flushPendingCueEdits()
        guard let cue = fetchCue(uid: uid) else { return nil }
        guard cue.cueLocks.isDisjoint(with: .all) else {
            lastBatchSkippedLockedCount = 1
            return nil
        }
        let origStart = cue.startMs
        let origEnd = cue.endMs
        let origText = cue.editedText
        let midMs = origStart + max(200, (origEnd - origStart) / 2)
        guard origEnd - origStart >= 400 else { return nil }

        let lines = origText.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let firstText: String
        let secondText: String
        if lines.count >= 2 {
            let cut = lines.count / 2
            firstText = lines[..<cut].joined(separator: "\n")
            secondText = lines[cut...].joined(separator: "\n")
        } else {
            let words = origText.split(separator: " ").map(String.init)
            if words.count >= 2 {
                let cut = words.count / 2
                firstText = words[..<cut].joined(separator: " ")
                secondText = words[cut...].joined(separator: " ")
            } else {
                firstText = origText
                secondText = origText
            }
        }

        let modifiedText = cue.userModifiedText
        let modifiedTiming = cue.userModifiedTiming
        cue.userModifiedText = true
        cue.userModifiedTiming = true
        cue.endMs = midMs
        cue.editedText = firstText

        let newCue = SubtitleCue(
            jobUID: cue.jobUID,
            index: cue.index + 1,
            startMs: midMs,
            endMs: origEnd,
            zoneRaw: cue.zoneRaw,
            engineAText: cue.engineAText,
            engineBText: secondText,
            editedText: secondText,
            isItalic: cue.isItalic,
            isDualSpeaker: false,
            isVerified: false,
            flagReasons: cue.flagReasons,
            sttOriginal: cue.sttOriginal,
            sttRomanized: cue.sttRomanized,
            sttEnglish: cue.sttEnglish,
            cropFilename: cue.cropFilename,
            effectiveCropRect: cue.effectiveCropRect
        )
        newCue.userModifiedText = true
        newCue.userModifiedTiming = true
        newCue.hasLowTimingConfidence = cue.hasLowTimingConfidence
        newCue.timingWarningReason = cue.timingWarningReason
        newCue.stage2Confidence = cue.stage2Confidence
        let newUID = newCue.uid
        container.mainContext.insert(newCue)
        reindexCues(for: cue.jobUID)
        try? container.mainContext.save()
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            if let added = model.fetchCue(uid: newUID) {
                model.container.mainContext.delete(added)
            }
            if let restored = model.fetchCue(uid: uid) {
                restored.userModifiedText = modifiedText
                restored.userModifiedTiming = modifiedTiming
                restored.startMs = origStart
                restored.endMs = origEnd
                restored.editedText = origText
                model.reindexCues(for: restored.jobUID)
            }
            try? model.container.mainContext.save()
            model.syncMenuState()
        }
        undoManager?.setActionName("Split Cue")
        return newUID
    }

    /// Merges `uid` with the immediately following cue in the same job, with full `⌘Z` undo.
    func mergeCueWithNext(uid: UUID, undoManager: UndoManager? = nil) {
        flushPendingCueEdits()
        guard let cue = fetchCue(uid: uid) else { return }
        let jobCues = fetchCues(for: cue.jobUID)
            .sorted { $0.index < $1.index }
        guard let pos = jobCues.firstIndex(where: { $0.uid == uid }),
              pos + 1 < jobCues.count
        else { return }

        let next = jobCues[pos + 1]
        guard cue.cueLocks.isDisjoint(with: [.text, .endTime]) && next.cueLocks.isEmpty else {
            lastBatchSkippedLockedCount = 1
            return
        }
        let prevEnd = cue.endMs
        let prevText = cue.editedText
        let prevEngineB = cue.engineBText
        let prevSTTOrig = cue.sttOriginal
        let prevSTTRom = cue.sttRomanized
        let prevSTTEn = cue.sttEnglish
        let nextSnapshot = CueUndoSnapshot(from: next)

        let modifiedText = cue.userModifiedText
        let modifiedTiming = cue.userModifiedTiming
        cue.userModifiedText = true
        cue.userModifiedTiming = true
        cue.endMs = max(cue.endMs, next.endMs)
        cue.editedText = [cue.editedText, next.editedText].filter { !$0.isEmpty }.joined(separator: "\n")
        cue.engineBText = [cue.engineBText, next.engineBText].filter { !$0.isEmpty }.joined(separator: "\n")
        if !next.sttOriginal.isEmpty && next.sttOriginal != cue.sttOriginal {
            cue.sttOriginal = [cue.sttOriginal, next.sttOriginal].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if !next.sttRomanized.isEmpty && next.sttRomanized != cue.sttRomanized {
            cue.sttRomanized = [cue.sttRomanized, next.sttRomanized].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if !next.sttEnglish.isEmpty && next.sttEnglish != cue.sttEnglish {
            cue.sttEnglish = [cue.sttEnglish, next.sttEnglish].filter { !$0.isEmpty }.joined(separator: " ")
        }

        container.mainContext.delete(next)
        reindexCues(for: cue.jobUID)
        try? container.mainContext.save()
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            if let restored = model.fetchCue(uid: uid) {
                restored.userModifiedText = modifiedText
                restored.userModifiedTiming = modifiedTiming
                restored.endMs = prevEnd
                restored.editedText = prevText
                restored.engineBText = prevEngineB
                restored.sttOriginal = prevSTTOrig
                restored.sttRomanized = prevSTTRom
                restored.sttEnglish = prevSTTEn
            }
            let recreated = nextSnapshot.makeCue()
            model.container.mainContext.insert(recreated)
            model.reindexCues(for: nextSnapshot.jobUID)
            try? model.container.mainContext.save()
            model.syncMenuState()
        }
        undoManager?.setActionName("Merge Cues")
    }

    /// Deletes a cue cleanly and registers full `⌘Z` undo restoring both the cue record and selection.
    func deleteCue(uid: UUID, undoManager: UndoManager? = nil) {
        flushPendingCueEdits()
        guard let cue = fetchCue(uid: uid) else { return }
        let snapshot = CueUndoSnapshot(from: cue)
        let prevSelection = selectedCueUID

        let siblings = fetchCues(for: cue.jobUID)
            .sorted { $0.index < $1.index }
        let nextSel: UUID?
        if let idx = siblings.firstIndex(where: { $0.uid == uid }) {
            if idx + 1 < siblings.count {
                nextSel = siblings[idx + 1].uid
            } else if idx > 0 {
                nextSel = siblings[idx - 1].uid
            } else {
                nextSel = nil
            }
        } else {
            nextSel = nil
        }

        container.mainContext.delete(cue)
        reindexCues(for: snapshot.jobUID)
        if selectedCueUID == uid {
            selectedCueUID = nextSel
        }
        try? container.mainContext.save()
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            let recreated = snapshot.makeCue()
            model.container.mainContext.insert(recreated)
            model.reindexCues(for: snapshot.jobUID)
            model.selectedCueUID = prevSelection
            try? model.container.mainContext.save()
            model.syncMenuState()
        }
        undoManager?.setActionName("Delete Cue")
    }

    /// Adds a flagged unknown term to the active job's Show Preset glossary, clears `Unknown Term`
    /// flags where exact spelling already matches, and queues an optional non-modal banner when
    /// other cues in the episode have confusable/case/variant occurrences ready to update in one click.
    func addTermToActiveJobGlossary(
        _ term: String,
        sourceVariant: String? = nil,
        for jobUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let job = fetchJob(uid: jobUID),
              let preset = resolvedPreset(for: job)
        else { return }

        _ = addGlossaryEntry(term: cleaned, readingOrAlias: "", category: "Name", to: preset.uid, undoManager: undoManager)

        // Clear Unknown Term flag on cues whose text already contains the exact canonical term
        let jobCues = fetchCues(for: jobUID)
        let updatedGlossary = preset.glossaryEntries
        let checker = NSSpellChecker.shared
        let spellcheckLanguage = SpellcheckLanguageResolver.resolve(
            preset.sourceLanguage,
            availableLanguages: checker.availableLanguages
        )
        for cue in jobCues where cue.flagReasons.contains(CueFlagReason.unknownTerm.rawValue) {
            let remaining = SubtitleCleanupEngine.detectUnknownTerms(
                in: cue.editedText,
                glossary: updatedGlossary
            ) { word in
                checker.checkSpelling(of: word, startingAt: 0, language: spellcheckLanguage, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
            }
            if remaining.isEmpty {
                cue.flagReasonsRaw = cue.flagReasons
                    .filter { $0 != CueFlagReason.unknownTerm.rawValue }
                    .joined(separator: "|")
            }
        }
        updateFlaggedCount(for: jobUID)
        try? container.mainContext.save()

        let matchingCount = glossaryMatchingCueUpdates(
            term: cleaned,
            sourceVariant: sourceVariant,
            in: jobUID
        ).count

        if matchingCount > 0 {
            pendingGlossaryApplyTerm = cleaned
            pendingGlossaryApplySourceTerm = sourceVariant
            pendingGlossaryApplyJobUID = jobUID
            pendingGlossaryApplyCount = matchingCount
        } else {
            dismissPendingGlossaryApply()
        }
    }

    // MARK: - M7 Part B.5 Find & Replace + Glossary Apply-All (Atomic ⌘Z Undo)

    @discardableResult
    func replaceInCue(
        uid: UUID,
        query: String,
        replacement: String,
        options: FindReplaceOptions = FindReplaceOptions(),
        undoManager: UndoManager? = nil
    ) -> Int {
        flushPendingCueEdits()
        guard !query.isEmpty,
              let cue = fetchCue(uid: uid)
        else { return 0 }
        let previous = cue.editedText
        let outcome = FindReplaceEngine.replaceAll(
            in: previous,
            query: query,
            replacement: replacement,
            options: options
        )
        guard outcome.replacements > 0, outcome.text != previous else { return 0 }

        updateCueText(uid: uid, newText: outcome.text, undoManager: undoManager)
        flushPendingCueEdits()
        undoManager?.setActionName("Replace in Cue")
        return outcome.replacements
    }

    /// Replaces all occurrences of `query` with `replacement` across all cues of `jobUID`
    /// in a single atomic `UndoManager` action.
    @discardableResult
    func replaceAllInJob(
        jobUID: UUID,
        query: String,
        replacement: String,
        options: FindReplaceOptions = FindReplaceOptions(),
        undoManager: UndoManager? = nil
    ) -> (cuesModified: Int, totalReplacements: Int) {
        flushPendingCueEdits()
        guard !query.isEmpty else { return (0, 0) }
        let descriptor = FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == jobUID })
        guard let jobCues = try? container.mainContext.fetch(descriptor) else { return (0, 0) }
        var originalTexts: [BatchTextSnapshot] = []
        var totalReplacements = 0
        var skippedLocked = 0

        for cue in jobCues {
            let outcome = FindReplaceEngine.replaceAll(
                in: cue.editedText,
                query: query,
                replacement: replacement,
                options: options
            )
            if outcome.replacements > 0 && outcome.text != cue.editedText {
                guard cue.cueLocks.canMutateText else {
                    skippedLocked += 1
                    continue
                }
                originalTexts.append(BatchTextSnapshot(cue))
                cue.userModifiedText = true
                cue.editedText = outcome.text
                totalReplacements += outcome.replacements
            }
        }
        lastBatchSkippedLockedCount = skippedLocked

        guard !originalTexts.isEmpty else { return (0, 0) }
        do { try container.mainContext.save() } catch {
            let originals = Dictionary(originalTexts.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
            for cue in jobCues {
                originals[cue.uid]?.restore(cue)
            }
            return (0, 0)
        }

        let snapshots = originalTexts
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.restoreBatchCueTexts(snapshots, jobUID: jobUID, actionName: "Replace All", undoManager: undoManager)
        }
        undoManager?.setActionName("Replace All (\(totalReplacements))")
        return (originalTexts.count, totalReplacements)
    }

    private func restoreBatchCueTexts(
        _ snapshots: [BatchTextSnapshot],
        jobUID: UUID,
        actionName: String,
        undoManager: UndoManager?
    ) {
        let descriptor = FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == jobUID })
        guard let cues = try? container.mainContext.fetch(descriptor) else { return }
        let byID = Dictionary(cues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        guard snapshots.allSatisfy({ byID[$0.uid] != nil }) else { return }
        var redoSnapshots: [BatchTextSnapshot] = []
        for snapshot in snapshots {
            guard let cue = byID[snapshot.uid] else { continue }
            redoSnapshots.append(BatchTextSnapshot(cue))
            snapshot.restore(cue)
        }
        updateFlaggedCount(for: jobUID)
        do { try container.mainContext.save() } catch {
            for snapshot in redoSnapshots {
                if let cue = byID[snapshot.uid] { snapshot.restore(cue) }
            }
            updateFlaggedCount(for: jobUID)
            return
        }
        let capturedRedo = redoSnapshots
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.restoreBatchCueTexts(capturedRedo, jobUID: jobUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    /// Computes cues in `jobUID` whose text has a case-variant, I/l/1-confusable, or explicit
    /// `sourceVariant` mismatch that normalizes to canonical `term`.
    func glossaryMatchingCueUpdates(
        term: String,
        sourceVariant: String? = nil,
        in jobUID: UUID
    ) -> [(uid: UUID, originalText: String, updatedText: String)] {
        let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        let singleEntry = [ShowGlossaryEntry(term: cleaned, readingOrAlias: "", category: "Name")]
        let jobCues = fetchCues(for: jobUID).filter { !$0.isNoise }
        var updates: [(UUID, String, String)] = []

        for cue in jobCues {
            var candidate = cue.editedText

            // 1. Explicit source variant replacement (when user edited an alias/misspelling)
            if let variant = sourceVariant?.trimmingCharacters(in: .whitespacesAndNewlines),
               !variant.isEmpty,
               variant != cleaned
            {
                let res = FindReplaceEngine.replaceAll(
                    in: candidate,
                    query: variant,
                    replacement: cleaned,
                    options: FindReplaceOptions(caseSensitive: false, wholeWord: true)
                )
                candidate = res.text
            }

            // 2. Confusable / I-l-1 glossary normalization via SubtitleCleanupEngine
            let cleanedLines = candidate.components(separatedBy: "\n").map { line in
                SubtitleCleanupEngine.cleanText(
                    line,
                    rules: TimingCleanupRules(
                        minDisplayDurationMs: 600,
                        mergeGapThresholdMs: 0,
                        fixDroppedSpaces: false,
                        fixILLSwaps: true,
                        resolveOverlaps: false
                    ),
                    glossary: singleEntry
                )
            }
            candidate = cleanedLines.joined(separator: "\n")

            // 3. Case-insensitive whole-word match normalized to canonical casing
            let caseFix = FindReplaceEngine.replaceAll(
                in: candidate,
                query: cleaned,
                replacement: cleaned,
                options: FindReplaceOptions(caseSensitive: false, wholeWord: true)
            )
            candidate = caseFix.text

            if candidate != cue.editedText {
                updates.append((cue.uid, cue.editedText, candidate))
            }
        }
        return updates
    }

    /// Applies canonical glossary `term` across every matching cue in `jobUID` in a single atomic `⌘Z` undo group.
    @discardableResult
    func applyGlossaryTermToMatchingCues(
        term: String,
        sourceVariant: String? = nil,
        in jobUID: UUID,
        undoManager: UndoManager? = nil
    ) -> Int {
        flushPendingCueEdits()
        let updates = glossaryMatchingCueUpdates(term: term, sourceVariant: sourceVariant, in: jobUID)
        guard !updates.isEmpty else {
            dismissPendingGlossaryApply()
            return 0
        }

        let cues = fetchCues(for: jobUID)
        var originals: [BatchTextSnapshot] = []
        var skippedLocked = 0
        for item in updates {
            if let cue = cues.first(where: { $0.uid == item.uid }) {
                guard cue.cueLocks.canMutateText else {
                    skippedLocked += 1
                    continue
                }
                originals.append(BatchTextSnapshot(cue))
                cue.userModifiedText = true
                cue.editedText = item.updatedText
                cue.flagReasonsRaw = cue.flagReasons
                    .filter { $0 != CueFlagReason.unknownTerm.rawValue }
                    .joined(separator: "|")
            }
        }
        lastBatchSkippedLockedCount = skippedLocked
        guard !originals.isEmpty else {
            dismissPendingGlossaryApply()
            return 0
        }
        updateFlaggedCount(for: jobUID)
        try? container.mainContext.save()
        dismissPendingGlossaryApply()

        let snapshots = originals
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.restoreBatchCueTexts(snapshots, jobUID: jobUID, actionName: "Apply Glossary Term “\(term)”", undoManager: undoManager)
        }
        undoManager?.setActionName("Apply Glossary Term “\(term)”")
        return originals.count
    }

    @discardableResult
    func applyPendingGlossaryTermToEpisode(undoManager: UndoManager? = nil) -> Int {
        guard let term = pendingGlossaryApplyTerm,
              let jobUID = pendingGlossaryApplyJobUID
        else { return 0 }
        return applyGlossaryTermToMatchingCues(
            term: term,
            sourceVariant: pendingGlossaryApplySourceTerm,
            in: jobUID,
            undoManager: undoManager
        )
    }

    func dismissPendingGlossaryApply() {
        pendingGlossaryApplyTerm = nil
        pendingGlossaryApplySourceTerm = nil
        pendingGlossaryApplyJobUID = nil
        pendingGlossaryApplyCount = 0
    }

    func unknownTermsForCue(_ cue: SubtitleCue) -> [String] {
        guard let job = fetchJob(uid: cue.jobUID) else { return [] }
        let preset = resolvedPreset(for: job)
        let glossary = preset?.glossaryEntries ?? []
        let checker = NSSpellChecker.shared
        let spellcheckLanguage = SpellcheckLanguageResolver.resolve(
            preset?.sourceLanguage,
            availableLanguages: checker.availableLanguages
        )
        return SubtitleCleanupEngine.detectUnknownTerms(
            in: cue.editedText,
            glossary: glossary
        ) { word in
            checker.checkSpelling(of: word, startingAt: 0, language: spellcheckLanguage, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
    }

    func updateFlaggedCount(for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let all = FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == jobUID })
        // Match SubtitleCue.isFlagged using only persisted fields for the count query.
        let flagged = FetchDescriptor<SubtitleCue>(predicate: #Predicate {
            $0.jobUID == jobUID && !$0.isVerified && !$0.isNoise
                && ($0.flagReasonsRaw != "" || $0.isMissingLineProbe || $0.qaNote != "")
        })
        if let count = try? container.mainContext.fetchCount(all) { job.cueCount = count }
        if let count = try? container.mainContext.fetchCount(flagged) { job.flaggedCount = count }
    }

    func toggleAudioClip(for cue: SubtitleCue, window: ClosedRange<Int>? = nil) {
        let job = fetchJob(uid: cue.jobUID)
        let wavURL = stageCache.stage15AudioURL(for: cue.jobUID)
        audioClipPlayer.togglePlay(
            cueUID: cue.uid,
            startMs: window?.lowerBound ?? cue.startMs,
            endMs: window?.upperBound ?? cue.endMs,
            stage15AudioWavURL: wavURL,
            videoPath: job?.sourcePath,
            audioTrackIndex: job?.selectedAudioTrackIndex ?? 0,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath
        )
    }

    func reindexCues(for jobUID: UUID) {
        let ordered = fetchCues(for: jobUID)
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.index < rhs.index
            }
        for (i, cue) in ordered.enumerated() {
            cue.index = i + 1
        }
        updateFlaggedCount(for: jobUID)
    }
}

// MARK: - 12-13 Smart Rewrap (strictly manual, one ⌘Z step)

/// Work to redo after a job rewrap, undo or redo changes cues another workspace mirrors.
enum SmartRewrapFollowUp: Sendable {
    case none
    case timingFixer
}

extension AppModel {
    /// Rewrap candidates for one job. Never called on extraction, import, edit, cleanup or export:
    /// only the explicit **Smart Rewrap…** action builds these.
    func smartRewrapInputs(forJob jobUID: UUID) -> [SubtitleRewrapInput] {
        fetchCues(for: jobUID).sorted { $0.index < $1.index }.map { cue in
            SubtitleRewrapInput(
                id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText,
                isTopZone: cue.zoneRaw == "top", speaker: cue.sttSpeakerLabel,
                isTypeset: cue.isTypeset || cue.isTypesetSweepProbe,
                isNoise: cue.isNoise || cue.isMissingLineProbe,
                isLocked: cue.isDualSpeaker,
                locks: cue.cueLocks
            )
        }
    }

    /// Commits checked proposals as one undo step. Verified and approval states are kept; text
    /// counts as user-modified per review convention, and a merge also marks its timing modified.
    /// Proposals whose cue changed since the preview or whose text/timing is locked are skipped.
    func applySmartRewrap(
        _ proposals: [SubtitleRewrapProposal],
        jobUID: UUID,
        undoManager: UndoManager?,
        followUp: SmartRewrapFollowUp = .none
    ) {
        flushPendingCueEdits()
        guard !proposals.isEmpty else { return }
        let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        var touched: [SmartRewrapCueSnapshot] = []
        var removed: [SmartRewrapRemovedCue] = []
        var deleted = Set<UUID>()
        var skippedLocked = 0
        for proposal in proposals {
            guard let first = cues[proposal.cueIDs[0]], !deleted.contains(first.uid),
                  first.editedText == proposal.originalTexts[0] else { continue }
            guard first.cueLocks.canMutateText else {
                skippedLocked += 1
                continue
            }
            if proposal.isMerge {
                guard let second = cues[proposal.cueIDs[1]], !deleted.contains(second.uid),
                      second.editedText == proposal.originalTexts[1], second.startMs >= first.startMs else { continue }
                guard first.cueLocks.canMutateEnd && second.cueLocks.isEmpty else {
                    skippedLocked += 1
                    continue
                }
                touched.append(SmartRewrapCueSnapshot(first))
                removed.append(SmartRewrapRemovedCue(second))
                first.editedText = proposal.proposedText
                first.endMs = max(first.endMs, second.endMs)
                first.engineBText = [first.engineBText, second.engineBText].filter { !$0.isEmpty }.joined(separator: "\n")
                for keyPath in [\SubtitleCue.sttOriginal, \SubtitleCue.sttRomanized, \SubtitleCue.sttEnglish]
                where !second[keyPath: keyPath].isEmpty && second[keyPath: keyPath] != first[keyPath: keyPath] {
                    first[keyPath: keyPath] = [first[keyPath: keyPath], second[keyPath: keyPath]]
                        .filter { !$0.isEmpty }.joined(separator: " ")
                }
                first.userModifiedText = true
                first.userModifiedTiming = true
                deleted.insert(second.uid)
                container.mainContext.delete(second)
            } else {
                touched.append(SmartRewrapCueSnapshot(first))
                first.editedText = proposal.proposedText
                first.userModifiedText = true
            }
        }
        lastBatchSkippedLockedCount = skippedLocked
        guard !touched.isEmpty else { return }
        if removed.isEmpty { updateFlaggedCount(for: jobUID) } else { reindexCues(for: jobUID) }
        try? container.mainContext.save()
        syncMenuState()
        runSmartRewrapFollowUp(followUp)

        let count = touched.count
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.restoreSmartRewrap(touched, removed: removed, proposals: proposals, jobUID: jobUID,
                                     followUp: followUp, undoManager: undoManager)
        }
        undoManager?.setActionName(count == 1 ? "Smart Rewrap" : "Smart Rewrap (\(count) Lines)")
    }

    private func restoreSmartRewrap(
        _ touched: [SmartRewrapCueSnapshot],
        removed: [SmartRewrapRemovedCue],
        proposals: [SubtitleRewrapProposal],
        jobUID: UUID,
        followUp: SmartRewrapFollowUp,
        undoManager: UndoManager?
    ) {
        flushPendingCueEdits()
        let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        for snapshot in touched {
            if let cue = cues[snapshot.uid] { snapshot.restore(cue) }
        }
        for cue in removed where cues[cue.uid] == nil {
            container.mainContext.insert(cue.makeCue())
        }
        if removed.isEmpty { updateFlaggedCount(for: jobUID) } else { reindexCues(for: jobUID) }
        try? container.mainContext.save()
        syncMenuState()
        runSmartRewrapFollowUp(followUp)
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.applySmartRewrap(proposals, jobUID: jobUID, undoManager: undoManager, followUp: followUp)
        }
        undoManager?.setActionName(touched.count == 1 ? "Smart Rewrap" : "Smart Rewrap (\(touched.count) Lines)")
    }

    private func runSmartRewrapFollowUp(_ followUp: SmartRewrapFollowUp) {
        switch followUp {
        case .none: break
        case .timingFixer: reloadTimingFixerFromLinkedJob()
        }
    }
}

// MARK: - 12-18 ASS-Tag-Safe Find & Replace and QC Fix-It (preview first, one ⌘Z step)

/// Find & Replace reach. Season adds every completed Extraction Job sharing the active Show Preset.
nonisolated enum FindReplaceScope: String, CaseIterable, Identifiable, Sendable {
    case currentEpisode = "current_episode"
    case season = "season"

    var id: String { rawValue }

    func title(isSubCompare: Bool) -> String {
        switch self {
        case .currentEpisode: isSubCompare ? "Current Session" : "Current Episode"
        case .season: "All Completed Episodes in Season"
        }
    }
}

/// Where a Find & Replace or QC Fix-It preview came from, and where its rewrites land.
nonisolated enum CueRewriteSource: Hashable, Sendable {
    case job(UUID)
    case subCompare(sessionID: UUID)
}

/// One previewed change, applied only while the cue still reads `expectedText`.
nonisolated struct CueRewrite: Sendable {
    let source: CueRewriteSource
    let cueID: UUID
    let expectedText: String
    let newText: String
    var moveToTopZone = false
}

/// Reads season cues in a dedicated context, off the main actor. Only values leave the actor.
@ModelActor
private actor FindReplaceCueReader {
    func read(_ episodes: [FindReplaceEpisode]) throws -> [FindReplaceItem] {
        var items: [FindReplaceItem] = []
        for episode in episodes {
            try Task.checkCancellation()
            let jobUID = episode.id
            let descriptor = FetchDescriptor<SubtitleCue>(
                predicate: #Predicate { $0.jobUID == jobUID }, sortBy: [SortDescriptor(\.index)]
            )
            items += try modelContext.fetch(descriptor).map {
                FindReplaceItem(id: $0.uid, cueIndex: $0.index, startMs: $0.startMs, text: $0.editedText,
                                episodeID: episode.id, episodeTitle: episode.title, locks: $0.cueLocks)
            }
        }
        return items
    }
}

private nonisolated struct FindReplaceEpisode: Sendable {
    let id: UUID
    let title: String
}

extension AppModel {
    /// Cue snapshot for the Find & Replace preview. Never called on extraction, import, edit or
    /// export: only the Find & Replace bar builds it, after the user types a query.
    func findReplaceItems(for source: CueRewriteSource, scope: FindReplaceScope) async throws -> [FindReplaceItem] {
        flushPendingCueEdits()
        var items: [FindReplaceItem] = []
        var episodes: [FindReplaceEpisode] = []
        let preset: ShowPreset?
        var currentJob: UUID?
        switch source {
        case let .subCompare(sessionID):
            items = subCompareFindReplaceItems(sessionID: sessionID)
            preset = resolvedSubComparePreset()
        case let .job(jobUID):
            guard let job = fetchJob(uid: jobUID) else { return [] }
            episodes.append(FindReplaceEpisode(id: job.uid, title: job.title))
            preset = resolvedPreset(for: job)
            currentJob = jobUID
        }
        if scope == .season, let preset {
            let presets = fetchPresets()
            for job in orderedQueueJobs() where job.uid != currentJob && job.status == .completed {
                let jobPreset = job.presetUID.flatMap { uid in presets.first { $0.uid == uid } }
                    ?? presets.first { $0.name == job.presetName }
                guard jobPreset?.uid == preset.uid else { continue }
                episodes.append(FindReplaceEpisode(id: job.uid, title: job.title))
            }
        }
        guard !episodes.isEmpty else { return items }
        return try await items + FindReplaceCueReader(modelContainer: container).read(episodes)
    }

    /// Commits checked Find & Replace proposals across every scoped episode as one `⌘Z` step.
    @discardableResult
    func applyFindReplace(_ proposals: [FindReplaceMatchProposal], source: CueRewriteSource, undoManager: UndoManager?) -> Int {
        let rewrites = proposals.compactMap { proposal -> CueRewrite? in
            guard let episode = proposal.episodeID else { return nil }
            let target: CueRewriteSource = source == .subCompare(sessionID: episode) ? source : .job(episode)
            return CueRewrite(source: target, cueID: proposal.cueID, expectedText: proposal.beforeText, newText: proposal.afterText)
        }
        let total = proposals.reduce(0) { $0 + $1.matchCount }
        return applyCueRewrites(rewrites, actionName: total == 1 ? "Replace" : "Replace (\(total))", undoManager: undoManager)
    }

    /// QC Fix-It candidates for one job, matching the export sheet's QC inputs. Callers flush pending
    /// edits first when the result feeds a Fix-It sheet.
    func qcInputs(forJob jobUID: UUID) -> [SubtitleQCCueInput] {
        fetchCues(for: jobUID).map {
            var input = SubtitleQCCueInput(id: $0.uid, exportable: ExportableSubtitleCue(record: $0))
            input.locks = $0.cueLocks
            return input
        }
    }

    /// Commits checked QC Fix-It proposals as one `⌘Z` step (with redo).
    @discardableResult
    func applyQCFixes(_ proposals: [SubtitleQCFixProposal], source: CueRewriteSource, undoManager: UndoManager?) -> Int {
        let rewrites = SubtitleQCFixEngine.resolve(proposals).map {
            CueRewrite(source: source, cueID: $0.cueID, expectedText: $0.originalText, newText: $0.updatedText,
                       moveToTopZone: $0.moveToTopZone)
        }
        return applyCueRewrites(
            rewrites, actionName: rewrites.count == 1 ? "Apply QC Fix" : "Apply QC Fixes (\(rewrites.count) Cues)",
            undoManager: undoManager
        )
    }

    /// Applies rewrites whose cue still matches the preview, across jobs and the open Sub Compare
    /// session, and registers a single undo (with redo). Verified and approval states are kept; changed
    /// text counts as user-modified.
    @discardableResult
    func applyCueRewrites(_ rewrites: [CueRewrite], actionName: String, undoManager: UndoManager?) -> Int {
        flushPendingCueEdits()
        guard !rewrites.isEmpty else { return 0 }
        var applied = 0
        var skippedLocked = 0
        var snapshots: [CueRewriteSnapshot] = []
        var touchedJobs: [UUID] = []
        var jobRewrites: [UUID: [CueRewrite]] = [:]
        var jobOrder: [UUID] = []
        for rewrite in rewrites {
            guard case let .job(jobUID) = rewrite.source else { continue }
            if jobRewrites[jobUID] == nil { jobOrder.append(jobUID) }
            jobRewrites[jobUID, default: []].append(rewrite)
        }
        for jobUID in jobOrder {
            let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
            let before = snapshots.count
            for rewrite in jobRewrites[jobUID] ?? [] {
                guard let cue = cues[rewrite.cueID], cue.editedText == rewrite.expectedText else { continue }
                let wantsTextChange = cue.editedText != rewrite.newText
                let changesText = wantsTextChange && cue.cueLocks.canMutateText
                if wantsTextChange && !cue.cueLocks.canMutateText {
                    skippedLocked += 1
                }
                let moves = rewrite.moveToTopZone && cue.zoneRaw != "top"
                guard changesText || moves else { continue }
                snapshots.append(CueRewriteSnapshot(cue))
                if changesText {
                    cue.editedText = rewrite.newText
                    cue.userModifiedText = true
                }
                if moves { cue.zoneRaw = "top" }
            }
            if snapshots.count > before { touchedJobs.append(jobUID) }
        }
        applied += snapshots.count

        let sessionID = subCompareSessionID
        let epoch = subCompareUndoEpoch
        let rowRewrites = rewrites.filter { $0.source == .subCompare(sessionID: sessionID) }
        var rowsBefore: [SubCompareRow]?
        if !rowRewrites.isEmpty, let result = rewriteSubCompareMasterRows(rowRewrites) {
            rowsBefore = result.before
            applied += result.applied
            skippedLocked += result.skippedLocked
        }
        lastBatchSkippedLockedCount = skippedLocked
        guard applied > 0 else { return 0 }
        if !touchedJobs.isEmpty {
            for jobUID in touchedJobs { updateFlaggedCount(for: jobUID) }
            do { try saveEditedModels() }
            catch {
                container.mainContext.rollback()
                if let rowsBefore { restoreSubCompareMasterRows(rowsBefore) }
                extractionErrorMessage = error.localizedDescription
                return 0
            }
            syncMenuState()
        }

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.restoreCueRewrites(snapshots, rowsBefore: rowsBefore, sessionID: sessionID, epoch: epoch,
                                     rewrites: rewrites, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
        return applied
    }

    private func restoreCueRewrites(
        _ snapshots: [CueRewriteSnapshot],
        rowsBefore: [SubCompareRow]?,
        sessionID: UUID,
        epoch: UInt64,
        rewrites: [CueRewrite],
        actionName: String,
        undoManager: UndoManager?
    ) {
        flushPendingCueEdits()
        let jobs = Set(snapshots.map(\.jobUID))
        for jobUID in jobs {
            let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
            for snapshot in snapshots where snapshot.jobUID == jobUID {
                if let cue = cues[snapshot.uid] { snapshot.restore(cue) }
            }
            updateFlaggedCount(for: jobUID)
        }
        if !jobs.isEmpty {
            do { try saveEditedModels() }
            catch {
                container.mainContext.rollback()
                extractionErrorMessage = error.localizedDescription
                return
            }
            syncMenuState()
        }
        if let rowsBefore, subCompareUndoEpoch == epoch, subCompareSessionID == sessionID {
            restoreSubCompareMasterRows(rowsBefore)
        }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.applyCueRewrites(rewrites, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }
}

/// Every field a Find & Replace or QC Fix-It rewrite changes on a job cue.
private struct CueRewriteSnapshot {
    let uid: UUID
    let jobUID: UUID
    let editedText: String
    let userModifiedText: Bool
    let zoneRaw: String

    init(_ cue: SubtitleCue) {
        uid = cue.uid
        jobUID = cue.jobUID
        editedText = cue.editedText
        userModifiedText = cue.userModifiedText
        zoneRaw = cue.zoneRaw
    }

    func restore(_ cue: SubtitleCue) {
        cue.editedText = editedText
        cue.userModifiedText = userModifiedText
        cue.zoneRaw = zoneRaw
    }
}

/// Every field a rewrap or merge changes on the cue that survives.
private struct SmartRewrapCueSnapshot {
    let uid: UUID
    let editedText: String
    let endMs: Int
    let engineBText: String
    let sttOriginal: String
    let sttRomanized: String
    let sttEnglish: String
    let userModifiedText: Bool
    let userModifiedTiming: Bool

    init(_ cue: SubtitleCue) {
        uid = cue.uid
        editedText = cue.editedText
        endMs = cue.endMs
        engineBText = cue.engineBText
        sttOriginal = cue.sttOriginal
        sttRomanized = cue.sttRomanized
        sttEnglish = cue.sttEnglish
        userModifiedText = cue.userModifiedText
        userModifiedTiming = cue.userModifiedTiming
    }

    func restore(_ cue: SubtitleCue) {
        cue.editedText = editedText
        cue.endMs = endMs
        cue.engineBText = engineBText
        cue.sttOriginal = sttOriginal
        cue.sttRomanized = sttRomanized
        cue.sttEnglish = sttEnglish
        cue.userModifiedText = userModifiedText
        cue.userModifiedTiming = userModifiedTiming
    }
}

/// A merged-away cue, including the STT, honorific and clipping fields `CueUndoSnapshot` omits.
/// 12-19a checkpoint rollback reuses it to undo removing a cue added since the snapshot.
struct SmartRewrapRemovedCue {
    fileprivate let base: CueUndoSnapshot
    let sttSpeakerLabel: String
    let sttPrimaryDialogueText: String
    let sttMossDialogueText: String
    let sttReconciliationSource: String
    let sttReconciliationNote: String
    let sttHonorificsJSON: String
    let clippedEdgesRaw: String
    let isTextClipped: Bool
    let isForced: Bool
    let wasEscalated: Bool
    let escalatedByModel: String?

    var uid: UUID { base.uid }

    init(_ cue: SubtitleCue) {
        base = CueUndoSnapshot(from: cue)
        sttSpeakerLabel = cue.sttSpeakerLabel
        sttPrimaryDialogueText = cue.sttPrimaryDialogueText
        sttMossDialogueText = cue.sttMossDialogueText
        sttReconciliationSource = cue.sttReconciliationSource
        sttReconciliationNote = cue.sttReconciliationNote
        sttHonorificsJSON = cue.sttHonorificsJSON
        clippedEdgesRaw = cue.clippedEdgesRaw
        isTextClipped = cue.isTextClipped
        isForced = cue.isForced
        wasEscalated = cue.wasEscalated
        escalatedByModel = cue.escalatedByModel
    }

    func makeCue() -> SubtitleCue {
        let cue = base.makeCue()
        cue.sttSpeakerLabel = sttSpeakerLabel
        cue.sttPrimaryDialogueText = sttPrimaryDialogueText
        cue.sttMossDialogueText = sttMossDialogueText
        cue.sttReconciliationSource = sttReconciliationSource
        cue.sttReconciliationNote = sttReconciliationNote
        cue.sttHonorificsJSON = sttHonorificsJSON
        cue.clippedEdgesRaw = clippedEdgesRaw
        cue.isTextClipped = isTextClipped
        cue.isForced = isForced
        cue.wasEscalated = wasEscalated
        cue.escalatedByModel = escalatedByModel
        return cue
    }
}

private struct BatchTextSnapshot {
    let uid: UUID
    let text: String
    let modified: Bool
    let reasons: String

    init(_ cue: SubtitleCue) {
        uid = cue.uid
        text = cue.editedText
        modified = cue.userModifiedText
        reasons = cue.flagReasonsRaw
    }

    func restore(_ cue: SubtitleCue) {
        cue.editedText = text
        cue.userModifiedText = modified
        cue.flagReasonsRaw = reasons
    }
}

private struct CueUndoSnapshot: Sendable {
    let uid: UUID
    let jobUID: UUID
    let index: Int
    let startMs: Int
    let endMs: Int
    let zoneRaw: String
    let engineAText: String
    let engineBText: String
    let editedText: String
    let isItalic: Bool
    let isDualSpeaker: Bool
    let secondaryText: String
    let isNoise: Bool
    let noiseReason: String
    let isMissingLineProbe: Bool
    let isVerified: Bool
    let flagReasonsRaw: String
    let sttOriginal: String
    let sttRomanized: String
    let sttEnglish: String
    let qaNote: String
    let qaFlagReason: String
    let qaSuggestion: String
    let qaSuggestionIsAI: Bool
    let cropFilename: String
    let effectiveCropRectJSON: String
    let wasAutoExpanded: Bool
    let isTypeset: Bool
    let typesetCategory: String
    let textColorHex: String
    let isTypesetSweepProbe: Bool
    let typesetBoundsJSON: String
    let stage2Confidence: Double
    let hasLowTimingConfidence: Bool
    let timingWarningReason: String?
    let userModifiedText: Bool
    let userModifiedTiming: Bool
    let userApprovedText: Bool
    let userApprovedTiming: Bool
    let isBookmarked: Bool
    let cueLocksRawValue: Int

    @MainActor
    init(from cue: SubtitleCue) {
        uid = cue.uid
        jobUID = cue.jobUID
        index = cue.index
        startMs = cue.startMs
        endMs = cue.endMs
        zoneRaw = cue.zoneRaw
        engineAText = cue.engineAText
        engineBText = cue.engineBText
        editedText = cue.editedText
        isItalic = cue.isItalic
        isDualSpeaker = cue.isDualSpeaker
        secondaryText = cue.secondaryText
        isNoise = cue.isNoise
        noiseReason = cue.noiseReason
        isMissingLineProbe = cue.isMissingLineProbe
        isVerified = cue.isVerified
        flagReasonsRaw = cue.flagReasonsRaw
        sttOriginal = cue.sttOriginal
        sttRomanized = cue.sttRomanized
        sttEnglish = cue.sttEnglish
        qaNote = cue.qaNote
        qaFlagReason = cue.qaFlagReason
        qaSuggestion = cue.qaSuggestion
        qaSuggestionIsAI = cue.qaSuggestionIsAI
        cropFilename = cue.cropFilename
        effectiveCropRectJSON = cue.effectiveCropRectJSON
        wasAutoExpanded = cue.wasAutoExpanded
        isTypeset = cue.isTypeset
        typesetCategory = cue.typesetCategory
        textColorHex = cue.textColorHex
        isTypesetSweepProbe = cue.isTypesetSweepProbe
        typesetBoundsJSON = cue.typesetBoundsJSON
        stage2Confidence = cue.stage2Confidence
        hasLowTimingConfidence = cue.hasLowTimingConfidence
        timingWarningReason = cue.timingWarningReason
        userModifiedText = cue.userModifiedText
        userModifiedTiming = cue.userModifiedTiming
        userApprovedText = cue.userApprovedText
        userApprovedTiming = cue.userApprovedTiming
        isBookmarked = cue.isBookmarked
        cueLocksRawValue = cue.cueLocksRawValue
    }

    @MainActor
    func makeCue() -> SubtitleCue {
        let cue = SubtitleCue(
            uid: uid,
            jobUID: jobUID,
            index: index,
            startMs: startMs,
            endMs: endMs,
            zoneRaw: zoneRaw,
            engineAText: engineAText,
            engineBText: engineBText,
            editedText: editedText,
            isItalic: isItalic,
            isDualSpeaker: isDualSpeaker,
            secondaryText: secondaryText,
            isNoise: isNoise,
            isMissingLineProbe: isMissingLineProbe,
            isVerified: isVerified,
            sttOriginal: sttOriginal,
            sttRomanized: sttRomanized,
            sttEnglish: sttEnglish,
            qaNote: qaNote,
            cropFilename: cropFilename,
            wasAutoExpanded: wasAutoExpanded
        )
        cue.noiseReason = noiseReason
        cue.flagReasonsRaw = flagReasonsRaw
        cue.qaFlagReason = qaFlagReason
        cue.qaSuggestion = qaSuggestion
        cue.qaSuggestionIsAI = qaSuggestionIsAI
        cue.effectiveCropRectJSON = effectiveCropRectJSON
        cue.isTypeset = isTypeset
        cue.typesetCategory = typesetCategory
        cue.textColorHex = textColorHex
        cue.isTypesetSweepProbe = isTypesetSweepProbe
        cue.typesetBoundsJSON = typesetBoundsJSON
        cue.stage2Confidence = stage2Confidence
        cue.hasLowTimingConfidence = hasLowTimingConfidence
        cue.timingWarningReason = timingWarningReason
        cue.userModifiedText = userModifiedText
        cue.userModifiedTiming = userModifiedTiming
        cue.userApprovedText = userApprovedText
        cue.userApprovedTiming = userApprovedTiming
        cue.isBookmarked = isBookmarked
        cue.cueLocksRawValue = cueLocksRawValue
        return cue
    }
}

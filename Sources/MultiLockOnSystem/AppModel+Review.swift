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

    /// The still for one cue. The STT Compare row and the sheet it opens both start here.
    func stillDescriptor(for cue: SubtitleCue) -> CueStillDescriptor {
        // Every row of a list asks, and they are nearly always about the same episode.
        if stillJob?.modelContext == nil || stillJob?.isDeleted == true || stillJob?.uid != cue.jobUID { stillJob = fetchJob(uid: cue.jobUID) }
        let job = stillJob
        return CueStillDescriptor(
            jobID: cue.jobUID, cueID: cue.uid, sourcePath: job?.sourcePath ?? "",
            startMs: cue.startMs, endMs: cue.endMs, cropFilename: cue.cropFilename,
            zone: cue.effectiveCropRect ?? (cue.zoneRaw == "top" ? .defaultTopZone : .defaultBottomZone),
            revision: cacheRevision, prefersSavedCrop: job?.inputSourceKind.isBitmapSubtitle ?? false
        )
    }

    /// The cue's zone, or the whole frame in small, cut from its still. Falls back to the saved crop only when the
    /// source video cannot be read.
    func loadStillCrop(_ part: CueStillLoader.Part = .zone, for descriptor: CueStillDescriptor) async -> CGImage? {
        if !descriptor.prefersSavedCrop,
           let crop = await cueStills.crop(part, for: descriptor, ffmpeg: dependencies.probes[.ffmpeg]?.executablePath) {
            return Task.isCancelled ? nil : crop
        }
        guard !Task.isCancelled else { return nil }
        let saved = ReviewCropRequest(
            directory: stageCache.stage1CropsDirectory(for: descriptor.jobID), filename: descriptor.cropFilename,
            revision: descriptor.revision, cueID: descriptor.cueID, timestamp: descriptor.timestampMs, zone: "", rect: ""
        )
        if let image = await CropImageCache.shared.image(for: saved) {
            guard case .row = part else { return Task.isCancelled ? nil : image }
            let row = await cueStills.keep(image, as: part, for: descriptor)
            return Task.isCancelled ? nil : row
        }
        // The synthetic frame shows sample dialogue, so it stands in for a real cue only in test stores.
        guard !Task.isCancelled, Self.drawsSampleFrames,
              let preview = await syntheticStill(for: descriptor), !Task.isCancelled else { return nil }
        return part.cut(from: preview, for: descriptor) ?? preview
    }

    /// Test stores have no real videos, so a synthetic frame stands in for them. A capture of **Media Offline** turns it off.
    static var drawsSampleFrames = Store.isOverridden

    /// Full video frame at the middle of the cue, or nil when the source video cannot be read.
    func loadFullFrame(for cue: SubtitleCue) async -> CGImage? {
        let descriptor = stillDescriptor(for: cue)
        let frame = await cueStills.still(for: descriptor, ffmpeg: dependencies.probes[.ffmpeg]?.executablePath)
        guard !Task.isCancelled else { return nil }
        if frame != nil || !Self.drawsSampleFrames { return frame }
        let preview = await syntheticStill(for: descriptor)
        return Task.isCancelled ? nil : preview
    }

    /// 18f: why there is no frame to show for a cue.
    func missingFrame(for cue: SubtitleCue) async -> MissingFrame {
        let path = fetchJob(uid: cue.jobUID)?.sourcePath ?? ""
        return MissingFrame(path: path, isOffline: await Self.isOffline(path))
    }

    /// Off the main actor, because a network drive that is gone can take seconds to answer.
    @concurrent
    private nonisolated static func isOffline(_ path: String) async -> Bool { !FileManager.default.fileExists(atPath: path) }

    private func syntheticStill(for descriptor: CueStillDescriptor) async -> CGImage? {
        let job = fetchJob(uid: descriptor.jobID)
        return await Self.renderSyntheticStill(
            aspect: job?.probedMediaInfo.displayAspectRatioValue ?? (16.0 / 9.0),
            timestamp: descriptor.timestampSeconds, title: job?.title ?? "Preview Frame"
        )
    }

    @concurrent
    private nonisolated static func renderSyntheticStill(aspect: Double, timestamp: Double, title: String) async -> CGImage? {
        Task.isCancelled ? nil : SyntheticFrameRenderer.render(displayAspectRatio: aspect, timestamp: timestamp, jobTitle: title)
    }

    // MARK: - Triage & Undoable Cue Mutations

    /// The lines on screen that a review action goes on in. A page with its own order or filter tells them.
    func reviewRows(around cue: SubtitleCue) -> [UUID] {
        let rows = switch sidebar {
        case .sttCompare: sttCompareRows
        case .flaggedReview: flaggedReviewRows
        default: [UUID]()
        }
        return rows.contains(cue.uid) ? rows : fetchCues(for: cue.jobUID).map(\.uid)
    }

    /// The line to review after `cue`: the one below, or at the end of the list the new last one. Nil when none is left.
    func nextReviewRow(after cue: SubtitleCue, in rows: [UUID], isDeleted: Bool = false) -> UUID? {
        // Fast keys come before Flagged Review has taken the last line out of its list.
        func isOpen(_ uid: UUID) -> Bool {
            guard sidebar == .flaggedReview else { return true }
            guard let row = fetchCue(uid: uid) else { return false }
            // The visible list includes resolved neighbors. Only skip rows already taken out by a fast key.
            if reviewFilter == .noise { return row.isNoise }
            return !row.isNoise && (!row.isVerified || reviewFilter.matches(row))
        }
        guard let place = rows.firstIndex(of: cue.uid) else { return rows.first(where: isOpen) }
        if let next = rows.dropFirst(place + 1).first(where: isOpen) { return next }
        // A verified line stays in **All Cues**, so it still is the last one.
        if !isDeleted, sidebar == .flaggedReview, reviewFilter.matches(cue) { return cue.uid }
        return rows.prefix(place).last(where: isOpen)
    }

    /// Changes one cue and selects another line, as one `⌘Z` step with redo. Undo brings back both.
    @discardableResult
    func changeCue(
        _ uid: UUID, name: String, undoManager: UndoManager?, _ change: (SubtitleCue) -> Void,
        selecting: (AppModel, SubtitleCue) -> UUID?
    ) -> Bool {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid) else { return false }
        let before = CueEditState(cue), selection = selectedCueUID
        change(cue)
        let isChanged = CueEditState(cue) != before
        guard !isChanged || saveCueChanges(flagsOf: [cue.jobUID]) else { return false }
        selectedCueUID = selecting(self, cue)
        if isChanged {
            recountIgnoredNoise(in: cue.jobUID)
            registerCueStep(before, selection: selection, inverse: selectedCueUID, name: name, undoManager: undoManager)
        }
        return true
    }

    private func registerCueStep(
        _ state: CueEditState, selection: UUID?, inverse: UUID?, name: String, undoManager: UndoManager?
    ) {
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.flushPendingCueEdits(), let cue = model.fetchCue(uid: state.uid) else { return }
            let current = CueEditState(cue)
            state.install(on: cue)
            guard model.saveCueChanges(flagsOf: [cue.jobUID]) else { return }
            model.selectedCueUID = selection
            if model.noiseNotice?.cueID == state.uid { model.noiseNotice = nil }
            model.recountIgnoredNoise(in: cue.jobUID)
            model.registerCueStep(current, selection: inverse, inverse: selection, name: name, undoManager: undoManager)
        }
        undoManager?.setActionName(name)
    }

    /// Marks `uid` verified, advances selection to the next cue in `visibleCueUIDs` (if any),
    /// and registers full `⌘Z` undo restoring both verification state and selection.
    func verifyCueAndAdvance(
        uid: UUID,
        visibleCueUIDs: [UUID],
        undoManager: UndoManager? = nil
    ) {
        let isVerified = changeCue(uid, name: "Verify Cue", undoManager: undoManager) { $0.isVerified = true } selecting: {
            $0.nextReviewRow(after: $1, in: visibleCueUIDs)
        }
        guard isVerified, let cue = fetchCue(uid: uid) else { return }
        recordApprovedTranslationMemory(for: cue)
        if !cue.engineAText.isEmpty && cue.engineAText != cue.editedText {
            observeManualOCREdit(before: cue.engineAText, after: cue.editedText, for: cue)
        }
    }

    /// Choosing even the current reading settles an OCR mismatch. Preserve the engine evidence
    /// and all other review reasons. changeCues checks the text lock and snapshots the entire step.
    @discardableResult
    func adoptOCRText(_ text: String, for uid: UUID, undoManager: UndoManager?) -> Bool {
        changeCues([uid], name: "Choose OCR Text", undoManager: undoManager) { cue in
            guard !text.isEmpty, text == cue.engineAText || text == cue.engineBText else { return }
            cue.editedText = text
            cue.userModifiedText = true
            cue.flagReasonsRaw = cue.flagReasonsRaw.split(separator: "|")
                .filter { $0 != CueFlagReason.ocrMismatch.rawValue }.joined(separator: "|")
        }.changed > 0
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
        var isHeldByLock = false
        _ = changeCues([uid], name: "Adjust Cue Timing", respectsTextLock: false, undoManager: undoManager) { cue in
            let locks = cue.cueLocks, start = cue.startMs, end = cue.endMs
            isHeldByLock = (deltaStartMs != 0 && !locks.canMutateStart) || (deltaEndMs != 0 && !locks.canMutateEnd)
            let nextStart = max(0, start + (locks.canMutateStart ? deltaStartMs : 0))
            let nextEnd = locks.canMutateEnd ? max(nextStart + 150, end + deltaEndMs) : end
            guard nextStart < nextEnd, nextStart != start || nextEnd != end else { return }

            (cue.startMs, cue.endMs, cue.userModifiedTiming) = (nextStart, nextEnd, true)
            // 19d: a line that moves as a whole takes its syllables along.
            if nextStart - start != nextEnd - end { cue.keepSyllablesInPlace(startMovedBy: nextStart - start) }
        }
        if isHeldByLock { lastBatchSkippedLockedCount = 1 }
    }

    /// 12-21b Measures rendered pixel width for one cue against the active job's Show Preset ASS style profile.
    func renderedWidthReport(for cue: SubtitleCue) -> RenderedCueWidthReport? {
        guard !cue.isNoise, !cue.isSign,
              !cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let style = renderedWidthStyle(for: cue.jobUID)
        else { return nil }
        let role: ASSStyleRole = cue.zoneRaw == "top" ? .top : .default
        return RenderedWidthMeasureEngine.measureCue(
            cue.editedText,
            profile: style.profile,
            role: role,
            playResX: style.width,
            playResY: style.height
        )
    }

    /// The style and the size of the picture that the lines of an episode are measured with. Nil without a Show Preset.
    func renderedWidthStyle(for jobUID: UUID) -> RenderedWidthIndex.Style? {
        guard let job = fetchJob(uid: jobUID), let preset = resolvedPreset(for: job) else { return nil }
        return .init(profile: preset.effectiveASSStyleProfile, width: max(320, job.videoWidth), height: max(240, job.videoHeight))
    }

    /// 12-21b Applies an approved `CueSplitPreview` from `IntelligentCueSplitEngine` in one atomic `⌘Z` step.
    @discardableResult
    func applyIntelligentCueSplit(
        _ preview: CueSplitPreview,
        forJob jobUID: UUID,
        undoManager: UndoManager? = nil,
        adjust: ((_ first: SubtitleCue, _ second: SubtitleCue) -> Void)? = nil
    ) -> UUID? {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits() else { return nil }
        lastBatchSkippedStaleCount = 0
        guard preview.canApply, let first = preview.firstHalf, let second = preview.secondHalf else {
            if preview.blockedByLock { lastBatchSkippedLockedCount = 1 }
            return nil
        }
        guard let cue = fetchCue(uid: preview.originalCue.id), cue.jobUID == jobUID else { return nil }
        guard cue.cueLocks.permits(structural: true) else {
            lastBatchSkippedLockedCount = 1
            return nil
        }

        let expected = preview.originalCue
        guard cue.editedText == expected.text, cue.startMs == expected.startMs, cue.endMs == expected.endMs else {
            lastBatchSkippedStaleCount = 1
            extractionErrorMessage = "Skipped 1 cue edited after preview. Preview the split again."
            return nil
        }
        guard let job = fetchJob(uid: jobUID) else { return nil }
        let previous = CueBatchState(job, cues: fetchCues(for: jobUID), selection: selectedCueUID)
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
        newCue.sttRawSpeakerTag = cue.sttRawSpeakerTag
        newCue.userModifiedText = true
        newCue.userModifiedTiming = true
        newCue.hasLowTimingConfidence = cue.hasLowTimingConfidence
        newCue.timingWarningReason = cue.timingWarningReason
        newCue.stage2Confidence = cue.stage2Confidence
        newCue.follow(cue)
        let newUID = newCue.uid
        container.mainContext.insert(newCue)
        adjust?(cue, newCue)
        reindexCues(for: cue.jobUID)
        guard finishCueBatch(previous, name: "Split Cue", manager: undoManager) else { return nil }
        return newUID
    }

    /// Splits a cue cleanly into two sequential halves at its temporal midpoint, with full `⌘Z` undo.
    @discardableResult
    func splitCue(uid: UUID, undoManager: UndoManager? = nil) -> UUID? {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits() else { return nil }
        guard let cue = fetchCue(uid: uid) else { return nil }
        guard cue.cueLocks.permits(structural: true) else {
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

        guard let job = fetchJob(uid: cue.jobUID) else { return nil }
        let previous = CueBatchState(job, cues: fetchCues(for: cue.jobUID), selection: selectedCueUID)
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
        newCue.sttSpeakerLabel = cue.sttSpeakerLabel
        newCue.sttRawSpeakerTag = cue.sttRawSpeakerTag
        newCue.userModifiedText = true
        newCue.userModifiedTiming = true
        newCue.hasLowTimingConfidence = cue.hasLowTimingConfidence
        newCue.timingWarningReason = cue.timingWarningReason
        newCue.stage2Confidence = cue.stage2Confidence
        newCue.follow(cue)
        let newUID = newCue.uid
        container.mainContext.insert(newCue)
        reindexCues(for: cue.jobUID)
        guard finishCueBatch(previous, name: "Split Cue", manager: undoManager) else { return nil }
        return newUID
    }

    /// Deletes a cue cleanly and registers full `⌘Z` undo restoring both the cue record and selection.
    func deleteCue(uid: UUID, undoManager: UndoManager? = nil) {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits() else { return }
        guard let cue = fetchCue(uid: uid) else { return }
        guard cue.cueLocks.permits(structural: true) else { lastBatchSkippedLockedCount = 1; return }
        let siblings = fetchCues(for: cue.jobUID)
        let previous = cueBatch(for: cue.jobUID, cues: siblings)
        // Sub Review has an order of its own, and Flagged Review shows only some lines.
        let rows = reviewRows(around: cue)
        let nextSel = nextReviewRow(after: cue, in: rows, isDeleted: true)

        container.mainContext.delete(cue)
        reindexCues(for: previous.jobID)
        if selectedCueUID == uid {
            selectedCueUID = nextSel
        }
        finishCueBatch(previous, name: "Delete Cue", manager: undoManager)
    }

    /// 18k: deletes the selected lines as one `⌘Z` step, also when they belong to several episodes. Locked lines stay and are
    /// counted. The line after the last deleted one is active next.
    @discardableResult
    func deleteCues(_ uids: Set<UUID>, undoManager: UndoManager? = nil) -> LineTagResult {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits() else { return LineTagResult() }
        let picked = uids.compactMap { fetchCue(uid: $0) }, open = picked.filter { $0.cueLocks.permits(structural: true) }
        let result = LineTagResult(changed: open.count, skippedLocked: picked.count - open.count)
        lastBatchSkippedLockedCount = result.skippedLocked
        guard !open.isEmpty else { return result }
        let gone = Set(open.map(\.uid)), episodes = Dictionary(grouping: open, by: \.jobUID)
        let rows = sttCompareRows.contains(where: gone.contains) ? sttCompareRows : open.flatMap { fetchCues(for: $0.jobUID) }.map(\.uid)
        let last = rows.lastIndex(where: gone.contains) ?? 0
        let next = rows.dropFirst(last + 1).first ?? rows.prefix(last).last { !gone.contains($0) }

        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        for (jobUID, cues) in episodes {
            let previous = cueBatch(for: jobUID, cues: fetchCues(for: jobUID))
            for cue in cues { container.mainContext.delete(cue) }
            reindexCues(for: jobUID)
            if let selected = selectedCueUID, gone.contains(selected) { selectedCueUID = next }
            guard finishCueBatch(previous, name: open.count == 1 ? "Delete Cue" : "Delete Lines", manager: undoManager) else {
                return LineTagResult(skippedLocked: result.skippedLocked)
            }
        }
        lineSelection = LineSelection()
        return result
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
        let isKnownWord = knownWordCheck(for: jobUID, lines: jobCues.filter { !$0.isNoise && !$0.song.isKaraoke }.map(\.editedText))
        for cue in jobCues where cue.flagReasonsRaw.contains(CueFlagReason.unknownTerm.rawValue) {
            if SubtitleCleanupEngine.detectUnknownTerms(in: cue.editedText, glossary: [], isKnownWord: isKnownWord).isEmpty {
                cue.flagReasonsRaw = cue.flagReasons
                    .filter { $0 != CueFlagReason.unknownTerm.rawValue }
                    .joined(separator: "|")
            }
        }
        // 20n-QA2: the word is a correct one now, so no line doubts it any more.
        checkOCRText(for: jobUID, onlyFlagged: true)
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

    func updateFlaggedCount(for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let all = FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == jobUID })
        // Match SubtitleCue.isFlagged using only persisted fields for the count query.
        let unknownTerm = CueFlagReason.unknownTerm.rawValue
        let flagged = FetchDescriptor<SubtitleCue>(predicate: #Predicate {
            $0.jobUID == jobUID && !$0.isVerified && !$0.isNoise
                && (($0.flagReasonsRaw != "" && !($0.isKaraoke && $0.flagReasonsRaw == unknownTerm))
                    || $0.isMissingLineProbe || $0.qaNote != "")
        })
        if let count = try? container.mainContext.fetchCount(all) { job.cueCount = count }
        if let count = try? container.mainContext.fetchCount(flagged) { job.flaggedCount = count - settledFindingCount(for: jobUID) }
    }

    func isPlayingAudioClip(of uid: UUID) -> Bool { audioClipPlayer.playingCueUID == uid && audioClipPlayer.isPlaying }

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
                isTypeset: cue.isSign,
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
        guard flushPendingCueEdits(), !proposals.isEmpty else { return }
        let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        var touched: [SmartRewrapCueSnapshot] = []
        var removed: [CueEditState] = []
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
                guard first.cueLocks.permits(structural: true), second.cueLocks.permits(structural: true) else {
                    skippedLocked += 1
                    continue
                }
                touched.append(SmartRewrapCueSnapshot(first))
                removed.append(CueEditState(second))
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
        do { try saveEditedModels() }
        catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return
        }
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
        removed: [CueEditState],
        proposals: [SubtitleRewrapProposal],
        jobUID: UUID,
        followUp: SmartRewrapFollowUp,
        undoManager: UndoManager?
    ) {
        guard flushPendingCueEdits() else { return }
        let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        for snapshot in touched {
            if let cue = cues[snapshot.uid] { snapshot.restore(cue) }
        }
        for cue in removed where cues[cue.uid] == nil {
            container.mainContext.insert(cue.makeCue())
        }
        if removed.isEmpty { updateFlaggedCount(for: jobUID) } else { reindexCues(for: jobUID) }
        do { try saveEditedModels() }
        catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return
        }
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
    /// Second speaker of a dual-speaker cue. Nil leaves it alone.
    var expectedSecondary: String? = nil
    var newSecondary: String? = nil
    var moveToTopZone = false
}

/// Reads season cues in a dedicated context, off the main actor. Only values leave the actor.
@ModelActor
private actor FindReplaceCueReader {
    func read(_ episodes: [FindReplaceEpisode], engine: HonorificsExportEngine) throws -> [FindReplaceItem] {
        var items: [FindReplaceItem] = []
        for episode in episodes {
            try Task.checkCancellation()
            let jobUID = episode.id
            let descriptor = FetchDescriptor<SubtitleCue>(
                predicate: #Predicate { $0.jobUID == jobUID }, sortBy: [SortDescriptor(\.index)]
            )
            items += try modelContext.fetch(descriptor).map { cue in
                let exported = CueHonorificEvidence.exportCue(
                    ExportableSubtitleCue(record: cue), id: cue.uid.uuidString, json: cue.sttHonorificsJSON
                )
                return FindReplaceItem(
                    id: cue.uid, cueIndex: cue.index, startMs: cue.startMs, text: cue.editedText,
                    episodeID: episode.id, episodeTitle: episode.title, locks: cue.cueLocks,
                    secondaryText: cue.isDualSpeaker ? cue.secondaryText : "", trackTexts: FindReplaceTrackTexts(exported, engine: engine)
                )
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
    /// export: only the Find & Replace sheet builds it, after the user types a query.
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
        return try await items + FindReplaceCueReader(modelContainer: container)
            .read(episodes, engine: findReplaceEngine(for: source))
    }

    /// The Show Preset a Find & Replace in `source` belongs to.
    func findReplacePreset(for source: CueRewriteSource) -> ShowPreset? {
        switch source {
        case .job(let uid): fetchJob(uid: uid).flatMap { resolvedPreset(for: $0) }
        case .subCompare: resolvedSubComparePreset()
        }
    }

    /// The export's own rules for what `eng` leaves out.
    func findReplaceEngine(for source: CueRewriteSource) -> HonorificsExportEngine {
        let preset = findReplacePreset(for: source)
        return HonorificsExportEngine(
            policy: preset?.honorificsPolicy ?? .flagMismatches,
            customHonorifics: preset?.customHonorifics ?? [], glossary: preset?.glossaryEntries ?? []
        )
    }

    /// Replaces every proposal and, when asked, saves the fix to the season's OCR Correction Memory. Both are one
    /// `⌘Z` step. Returns the changed cues and the saved rules.
    @discardableResult
    func replaceAll(
        _ proposals: [FindReplaceMatchProposal], source: CueRewriteSource, savesToSeasonMemory: Bool,
        wholeWord: Bool = false, undoManager: UndoManager?
    ) -> (changed: Int, savedRules: Int) {
        guard savesToSeasonMemory else {
            return (applyFindReplace(proposals, source: source, undoManager: undoManager), 0)
        }
        var result = (changed: 0, savedRules: 0)
        inOneUndoStep(undoManager) {
            result.changed = applyFindReplace(proposals, source: source, undoManager: undoManager)
            guard result.changed > 0, let preset = findReplacePreset(for: source) else { return }
            var memory = preset.ocrCorrectionMemory
            result.savedRules = OCRCorrectionMemoryEngine.saveReplacements(in: proposals, wholeWord: wholeWord, to: &memory)
            updatePresetOCRCorrectionMemory(
                memory, for: preset.uid, actionName: Self.replaceActionName(proposals), undoManager: undoManager
            )
        }
        return result
    }

    /// Commits checked Find & Replace proposals across every scoped episode as one `⌘Z` step.
    @discardableResult
    func applyFindReplace(_ proposals: [FindReplaceMatchProposal], source: CueRewriteSource, undoManager: UndoManager?) -> Int {
        let rewrites = proposals.compactMap { proposal -> CueRewrite? in
            guard let episode = proposal.episodeID else { return nil }
            let target: CueRewriteSource = source == .subCompare(sessionID: episode) ? source : .job(episode)
            return CueRewrite(source: target, cueID: proposal.cueID, expectedText: proposal.beforeText, newText: proposal.afterText,
                              expectedSecondary: proposal.secondaryBefore, newSecondary: proposal.secondaryAfter)
        }
        return applyCueRewrites(rewrites, actionName: Self.replaceActionName(proposals), undoManager: undoManager)
    }

    private static func replaceActionName(_ proposals: [FindReplaceMatchProposal]) -> String {
        let total = proposals.reduce(0) { $0 + $1.matchCount }
        return total == 1 ? "Replace" : "Replace (\(total))"
    }

    /// QC Fix-It candidates for one job, matching the export sheet's QC inputs. Callers flush pending
    /// edits first when the result feeds a Fix-It sheet.
    func qcInputs(forJob jobUID: UUID) -> [SubtitleQCCueInput] {
        fetchCues(for: jobUID).map(SubtitleQCCueInput.init(record:))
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
        guard flushPendingCueEdits(), !rewrites.isEmpty else { return 0 }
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
                guard let cue = cues[rewrite.cueID], cue.editedText == rewrite.expectedText,
                      rewrite.expectedSecondary.map({ $0 == cue.secondaryText }) ?? true else { continue }
                let secondary = rewrite.newSecondary ?? cue.secondaryText
                let wantsTextChange = cue.editedText != rewrite.newText || cue.secondaryText != secondary
                let changesText = wantsTextChange && cue.cueLocks.canMutateText
                if wantsTextChange && !cue.cueLocks.canMutateText {
                    skippedLocked += 1
                }
                let moves = rewrite.moveToTopZone && cue.zoneRaw != "top"
                guard changesText || moves else { continue }
                snapshots.append(CueRewriteSnapshot(cue))
                if changesText {
                    cue.editedText = rewrite.newText
                    cue.secondaryText = secondary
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
            invalidateExportContext()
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
        guard flushPendingCueEdits() else { return }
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
            invalidateExportContext()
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
    let secondaryText: String
    let userModifiedText: Bool
    let zoneRaw: String

    init(_ cue: SubtitleCue) {
        uid = cue.uid
        jobUID = cue.jobUID
        editedText = cue.editedText
        secondaryText = cue.secondaryText
        userModifiedText = cue.userModifiedText
        zoneRaw = cue.zoneRaw
    }

    func restore(_ cue: SubtitleCue) {
        cue.editedText = editedText
        cue.secondaryText = secondaryText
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

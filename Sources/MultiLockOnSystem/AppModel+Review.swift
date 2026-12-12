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

    /// Loads the saved lossless Stage 1 crop PNG for `cue`, falling back cleanly to a synthetic
    /// preview crop when inspecting seeded jobs without source media on disk.
    func cueCropImage(for cue: SubtitleCue) -> CGImage? {
        if !cue.cropFilename.isEmpty {
            let cropsDir = stageCache.stage1CropsDirectory(for: cue.jobUID)
            if let url = CropPathResolver.resolve(cropsDir: cropsDir, filename: cue.cropFilename),
               let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let img = CGImageSourceCreateImageAtIndex(source, 0, nil)
            {
                return img
            }
        }

        // Seed / fallback preview: render crisp synthetic subtitle frame cropped to the cue's active zone
        let job = fetchJobs().first(where: { $0.uid == cue.jobUID })
        let full = SyntheticFrameRenderer.render(
            displayAspectRatio: job?.probedMediaInfo.displayAspectRatioValue ?? (16.0 / 9.0),
            timestamp: Double(cue.startMs) / 1000.0,
            jobTitle: job?.title ?? "Subtitle Preview"
        )
        guard let full else { return nil }
        let zoneRect = cue.effectiveCropRect
            ?? (cue.zoneRaw == "top" ? NormalizedRect.defaultTopZone : NormalizedRect.defaultBottomZone)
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

        let jobUID = cue.jobUID
        var descriptor = FetchDescriptor<ExtractionJob>(predicate: #Predicate { $0.uid == jobUID })
        descriptor.fetchLimit = 1
        let job = try? container.mainContext.fetch(descriptor).first
        let timestamp = Double(cue.startMs + max(0, (cue.endMs - cue.startMs) / 2)) / 1000.0
        let dar = job?.probedMediaInfo.displayAspectRatioValue ?? (16.0 / 9.0)

        if let job,
           let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath,
           FileManager.default.fileExists(atPath: job.sourcePath)
        {
            let sourcePath = job.sourcePath
            let args = FFmpegFrameCommand.arguments(
                forVideoPath: sourcePath, atSeconds: timestamp, decodeMode: .software, maxDimension: 1280
            )
            // LocalProcessBox.run installs the cancellation handler before launch.
            let image = await Self.decodeFullFrame(ffmpeg: ffmpegPath, arguments: args, box: box)
            guard !Task.isCancelled, generation == fullFrameGeneration else { return nil }
            if let image { return image }
        }

        return SyntheticFrameRenderer.render(
            displayAspectRatio: dar,
            timestamp: timestamp,
            jobTitle: job?.title ?? "Preview Frame"
        )
    }

    @concurrent
    private nonisolated static func decodeFullFrame(ffmpeg: String, arguments: [String], box: LocalProcessBox) async -> CGImage? {
        guard let result = try? await box.run(executable: ffmpeg, arguments: arguments, timeout: 30),
              !Task.isCancelled, result.status == 0,
              let source = CGImageSourceCreateWithData(result.stdout as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    // MARK: - Triage & Undoable Cue Mutations

    /// Marks `uid` verified, advances selection to the next cue in `visibleCueUIDs` (if any),
    /// and registers full `⌘Z` undo restoring both verification state and selection.
    func verifyCueAndAdvance(
        uid: UUID,
        visibleCueUIDs: [UUID],
        undoManager: UndoManager? = nil
    ) {
        guard let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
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
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            if let restored = model.fetchCues().first(where: { $0.uid == uid }) {
                restored.isVerified = prevVerified
                model.updateFlaggedCount(for: restored.jobUID)
            }
            model.selectedCueUID = prevSelection
            try? model.container.mainContext.save()
            model.syncMenuState()
        }
        undoManager?.setActionName("Verify Cue")
    }

    func updateCueText(
        uid: UUID,
        newText: String,
        logReleaseNoteIfTracked: Bool = false,
        rationale: String = "Manual translation edit",
        undoManager: UndoManager? = nil
    ) {
        guard let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        let previous = cue.editedText
        guard previous != newText else { return }

        if logReleaseNoteIfTracked,
           let job = fetchJobs().first(where: { $0.uid == cue.jobUID }),
           (job.enableTranslationQA || !cue.qaSuggestion.isEmpty || !job.translationRevisions.isEmpty)
        {
            _ = acceptQASuggestion(
                for: uid,
                in: cue.jobUID,
                revisedTextOverride: newText,
                rationaleOverride: rationale
            )
        } else {
            cue.editedText = newText
            try? container.mainContext.save()
        }

        undoManager?.registerUndo(withTarget: self) { model in
            model.updateCueText(uid: uid, newText: previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Edit Subtitle Text")
    }

    func toggleCueTypeset(uid: UUID, undoManager: UndoManager? = nil) {
        guard let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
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
            if let target = model.fetchCues().first(where: { $0.uid == uid }) {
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
        guard let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        let prevStart = cue.startMs
        let prevEnd = cue.endMs

        let nextStart = max(0, prevStart + deltaStartMs)
        let nextEnd = max(nextStart + 150, prevEnd + deltaEndMs)
        guard nextStart != prevStart || nextEnd != prevEnd else { return }

        cue.startMs = nextStart
        cue.endMs = nextEnd
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCues().first(where: { $0.uid == uid }) {
                target.startMs = prevStart
                target.endMs = prevEnd
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Adjust Cue Timing")
    }

    /// Splits a cue cleanly into two sequential halves at its temporal midpoint, with full `⌘Z` undo.
    @discardableResult
    func splitCue(uid: UUID, undoManager: UndoManager? = nil) -> UUID? {
        guard let cue = fetchCues().first(where: { $0.uid == uid }) else { return nil }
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
        let newUID = newCue.uid
        container.mainContext.insert(newCue)
        reindexCues(for: cue.jobUID)
        try? container.mainContext.save()
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            if let added = model.fetchCues().first(where: { $0.uid == newUID }) {
                model.container.mainContext.delete(added)
            }
            if let restored = model.fetchCues().first(where: { $0.uid == uid }) {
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
        guard let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        let jobCues = fetchCues()
            .filter { $0.jobUID == cue.jobUID }
            .sorted { $0.index < $1.index }
        guard let pos = jobCues.firstIndex(where: { $0.uid == uid }),
              pos + 1 < jobCues.count
        else { return }

        let next = jobCues[pos + 1]
        let prevEnd = cue.endMs
        let prevText = cue.editedText
        let prevEngineB = cue.engineBText
        let prevSTTOrig = cue.sttOriginal
        let prevSTTRom = cue.sttRomanized
        let prevSTTEn = cue.sttEnglish
        let nextSnapshot = CueUndoSnapshot(from: next)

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
            if let restored = model.fetchCues().first(where: { $0.uid == uid }) {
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
        guard let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        let snapshot = CueUndoSnapshot(from: cue)
        let prevSelection = selectedCueUID

        let siblings = fetchCues()
            .filter { $0.jobUID == cue.jobUID }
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
              let job = fetchJobs().first(where: { $0.uid == jobUID }),
              let preset = resolvedPreset(for: job)
        else { return }

        _ = addGlossaryEntry(term: cleaned, readingOrAlias: "", category: "Name", to: preset.uid, undoManager: undoManager)

        // Clear Unknown Term flag on cues whose text already contains the exact canonical term
        let jobCues = fetchCues().filter { $0.jobUID == jobUID }
        let updatedGlossary = preset.glossaryEntries
        let checker = NSSpellChecker.shared
        for cue in jobCues where cue.flagReasons.contains(CueFlagReason.unknownTerm.rawValue) {
            let remaining = SubtitleCleanupEngine.detectUnknownTerms(
                in: cue.editedText,
                glossary: updatedGlossary
            ) { word in
                checker.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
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
        guard !query.isEmpty,
              let cue = fetchCues().first(where: { $0.uid == uid })
        else { return 0 }
        let previous = cue.editedText
        let outcome = FindReplaceEngine.replaceAll(
            in: previous,
            query: query,
            replacement: replacement,
            options: options
        )
        guard outcome.replacements > 0, outcome.text != previous else { return 0 }

        cue.editedText = outcome.text
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.updateCueText(uid: uid, newText: previous, undoManager: undoManager)
        }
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
        guard !query.isEmpty else { return (0, 0) }
        let descriptor = FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == jobUID })
        guard let jobCues = try? container.mainContext.fetch(descriptor) else { return (0, 0) }
        var originalTexts: [(UUID, String)] = []
        var totalReplacements = 0

        for cue in jobCues {
            let outcome = FindReplaceEngine.replaceAll(
                in: cue.editedText,
                query: query,
                replacement: replacement,
                options: options
            )
            if outcome.replacements > 0 && outcome.text != cue.editedText {
                originalTexts.append((cue.uid, cue.editedText))
                cue.editedText = outcome.text
                totalReplacements += outcome.replacements
            }
        }

        guard !originalTexts.isEmpty else { return (0, 0) }
        do { try container.mainContext.save() } catch {
            let originals = Dictionary(originalTexts, uniquingKeysWith: { first, _ in first })
            for cue in jobCues {
                if let value = originals[cue.uid] { cue.editedText = value }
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
        _ snapshots: [(UUID, String)],
        jobUID: UUID,
        actionName: String,
        undoManager: UndoManager?
    ) {
        let descriptor = FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == jobUID })
        guard let cues = try? container.mainContext.fetch(descriptor) else { return }
        let byID = Dictionary(cues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        guard snapshots.allSatisfy({ byID[$0.0] != nil }) else { return }
        var redoSnapshots: [(UUID, String)] = []
        for (uid, priorText) in snapshots {
            guard let cue = byID[uid] else { continue }
            redoSnapshots.append((uid, cue.editedText))
            cue.editedText = priorText
        }
        do { try container.mainContext.save() } catch {
            for (uid, value) in redoSnapshots { byID[uid]?.editedText = value }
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
        let jobCues = fetchCues().filter { $0.jobUID == jobUID && !$0.isNoise }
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
        let updates = glossaryMatchingCueUpdates(term: term, sourceVariant: sourceVariant, in: jobUID)
        guard !updates.isEmpty else {
            dismissPendingGlossaryApply()
            return 0
        }

        let cues = fetchCues()
        var originals: [(UUID, String)] = []
        for item in updates {
            if let cue = cues.first(where: { $0.uid == item.uid }) {
                originals.append((cue.uid, cue.editedText))
                cue.editedText = item.updatedText
                cue.flagReasonsRaw = cue.flagReasons
                    .filter { $0 != CueFlagReason.unknownTerm.rawValue }
                    .joined(separator: "|")
            }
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
        guard let job = fetchJobs().first(where: { $0.uid == cue.jobUID }) else { return [] }
        let glossary = resolvedPreset(for: job)?.glossaryEntries ?? []
        let checker = NSSpellChecker.shared
        return SubtitleCleanupEngine.detectUnknownTerms(
            in: cue.editedText,
            glossary: glossary
        ) { word in
            checker.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
    }

    func updateFlaggedCount(for jobUID: UUID) {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }
        let cues = fetchCues().filter { $0.jobUID == jobUID }
        job.cueCount = cues.count
        job.flaggedCount = cues.filter(\.isFlagged).count
    }

    func toggleAudioClip(for cue: SubtitleCue) {
        let job = fetchJobs().first(where: { $0.uid == cue.jobUID })
        let wavURL = stageCache.stage15AudioURL(for: cue.jobUID)
        audioClipPlayer.togglePlay(
            cueUID: cue.uid,
            startMs: cue.startMs,
            endMs: cue.endMs,
            stage15AudioWavURL: wavURL,
            videoPath: job?.sourcePath,
            audioTrackIndex: job?.selectedAudioTrackIndex ?? 0,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath
        )
    }

    func reindexCues(for jobUID: UUID) {
        let ordered = fetchCues()
            .filter { $0.jobUID == jobUID }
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
        return cue
    }
}

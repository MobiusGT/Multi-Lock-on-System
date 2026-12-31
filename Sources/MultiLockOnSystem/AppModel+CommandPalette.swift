import AppKit
import MultiLockOnSystemKit

extension AppModel {
    func toggleCommandPalette() {
        if isCommandPalettePresented {
            isCommandPalettePresented = false
            return
        }
        guard !hasPresentedCommandSheet else { return }
        isCommandPalettePresented = true
    }

    var hasPresentedCommandSheet: Bool {
        workspaceSheet != nil || showKeyboardShortcuts || onboarding.isWelcomeSheetPresented || onboarding.isFieldGuidePresented || episodeCheckpoints != nil
            || isTheaterQCEmbedded || isFindReplacePresented || animeCastImport != nil || seriesSetup != nil || seasonThemeSheet != nil || seasonAutoMasterSession != nil
            || spreadsheetImportSession != nil || projectArchiveExportSession != nil || projectArchiveRestoreSession != nil
            || dialoguePolisherSession != nil || zgmfxImportSession != nil || bdmvPickerRequest != nil
            || seasonRelinkSession != nil || NSApp?.modalWindow != nil
            || NSApp?.windows.contains(where: { $0.attachedSheet != nil }) == true
    }

    /// `⌥⌘F`. Opens over Theater QC when that is what the key window shows.
    func toggleFindReplace() {
        if theaterQC != nil, isTheaterQCEmbedded || NSApp?.keyWindow?.identifier?.rawValue.hasPrefix(AppWindowID.popOutMonitor) == true {
            openTheaterQCFindReplace()
            return
        }
        if sidebar != .flaggedReview && sidebar != .sttCompare && sidebar != .subCompare {
            sidebar = .flaggedReview
        }
        isFindReplacePresented.toggle()
    }

    /// Resolve one target for both availability and dispatch. Never fall through from an
    /// empty comparison to a different episode, or use a stale cue from the previous job.
    private struct Target {
        let job: ExtractionJob?
        let cue: SubtitleCue?
        let row: SubCompareRow?
        let scope: CheckpointScope?
        let media: TheaterQCScope?
        let context: CommandPaletteContext
    }

    private func paletteTarget(undoManager: UndoManager?, hasInlinePlayer: Bool) -> Target {
        let compare = sidebar == .subCompare
        let selected = selectedCueUID.flatMap { fetchCue(uid: $0) }
        let job = (selectedJobUID ?? selected?.jobUID).flatMap { fetchJob(uid: $0) }
            ?? (sidebar == .captureQueue ? firstJob() : activeExportJob())
        let cue = !compare && selected?.jobUID == job?.uid ? selected : nil
        let row = compare ? subCompareSelectedRowID.flatMap { id in subCompareRows.first { $0.id == id } } : nil
        let scope: CheckpointScope? = compare ? .subCompareSession(subCompareSessionID) : job.map { .job($0.uid) }
        let media: TheaterQCScope? = compare ? .subCompareSession(subCompareSessionID) : job.map { .job($0.uid) }
        let status = compare ? subCompareMediaStatus : job.flatMap { mediaStatusByJobUID[$0.uid] } ?? .available
        let missing: Bool
        if case .missing = status { missing = true } else { missing = false }
        let standalone = !compare && (job?.inputSourceKind == .pgsSup || job?.inputSourceKind == .vobSubPair)
        var context = CommandPaletteContext(
            activeWorkspace: (sidebar ?? .captureQueue).shortcutScope,
            hasActiveJob: job != nil,
            hasVideoSource: !standalone && media.flatMap { theaterQCMediaSource(for: $0) } != nil,
            hasCues: compare ? !subCompareRows.isEmpty : job.map { hasCues(for: $0.uid) } ?? false,
            hasSelectedCue: cue != nil || row != nil,
            hasActiveSubCompare: compare && (!subCompareRows.isEmpty || !subCompareTracks.isEmpty),
            hasSeasonJobs: job != nil || firstJob() != nil,
            hasMissingMedia: missing,
            isTheaterQCActive: theaterQC != nil,
            isPopOutMonitorOpen: isPopOutMonitorOpen,
            canUndo: undoManager?.canUndo == true, canRedo: undoManager?.canRedo == true,
            isBusyExporting: workspaceSheet?.id == .export || isExportingZGMFX || seasonAutoMasterSession?.isRunning == true
        )
        context.episodeCount = fetchJobs().count
        context.hasTimingFixerCues = !timingFixerCues.isEmpty
        context.hasInlinePlayer = hasInlinePlayer
        context.hasSignSource = compare ? subCompareTracks.contains { $0.sourceJobUID != nil } : context.hasCues
        context.isTranslating = relayIsTranslating
        context.hasTheaterQCVideo = defaultTheaterQCScope != nil
        return Target(job: job, cue: cue, row: row, scope: scope, media: media, context: context)
    }

    func buildCommandPaletteContext(undoManager: UndoManager? = nil, hasInlinePlayer: Bool = false) -> CommandPaletteContext {
        paletteTarget(undoManager: undoManager, hasInlinePlayer: hasInlinePlayer).context
    }

    /// Called by the sheet's onDismiss, with the main window's undo manager. Recheck
    /// prerequisites because background work can finish while the palette is open.
    @discardableResult
    func executePaletteCommand(
        _ id: CommandPaletteCommandID, undoManager: UndoManager? = nil,
        openMonitor: (() -> Void)? = nil, toggleOnionSkin: (() -> Void)? = nil
    ) -> Bool {
        guard !hasPresentedCommandSheet else { return false }
        let target = paletteTarget(undoManager: undoManager, hasInlinePlayer: toggleOnionSkin != nil)
        guard CommandPaletteEngine.availability(for: id, context: target.context) == .available else { return false }
        isCommandPalettePresented = false
        let cue = target.cue
        let row = target.row
        switch id {
        case .captureQueue, .bitmapSubs, .flaggedReview, .sttCompare, .presetsGlossary,
             .subCompare, .timingFixer, .aiDrafts, .karaoke:
            guard let page = SidebarItem.allCases.first(where: { "view." + $0.rawValue == id.rawValue }) else { return false }
            sidebar = page
        case .popOutMonitor:
            guard let openMonitor else { return false }
            if !isPopOutMonitorOpen {
                guard let scope = target.media, let source = theaterQCMediaSource(for: scope) else { return false }
                preparePopOutVideoPlayer(
                    title: sidebar == .subCompare ? subCompareSessionTitle : target.job?.title ?? "",
                    source: source, initialSeekMs: row?.masterStartMs ?? cue?.startMs,
                    activeCueText: row?.masterText ?? cue?.editedText
                )
            }
            openMonitor()
        case .theaterQC:
            openTheaterQC()
            guard theaterQC != nil else { return false }
        case .keyboardShortcuts:
            toggleKeyboardShortcuts()
            guard showKeyboardShortcuts else { return false }
        case .findReplace: toggleFindReplace()
        case .checkpoints:
            openEpisodeCheckpoints(scope: target.scope)
            guard episodeCheckpoints != nil else { return false }
        case .smartRewrap where sidebar == .timingFixer && !timingFixerCues.isEmpty:
            openTimingRewrap()
        case .smartRewrap, .qcFixIt, .coverage, .rawSigns:
            guard let scope = target.scope else { return false }
            switch id {
            case .smartRewrap: openRewrap(for: scope)
            case .qcFixIt: openQCFixes(for: scope)
            case .coverage: openCoverage(for: scope)
            default: openRawSigns(for: scope, playhead: cue?.startMs)
            }
            guard workspaceSheet != nil else { return false }
        case .splitCue:
            if let row { openSplit(row) }
            else if let cue { openSplit(cue) }
            else { return false }
        case .contextRail: showReviewContextRail.toggle()
        case .onionSkin:
            guard let toggleOnionSkin else { return false }
            toggleOnionSkin()
        case .textLock, .timingLock:
            if let row {
                if id == .textLock { toggleSubCompareRowTextLock(rowID: row.id, undoManager: undoManager) }
                else { toggleSubCompareRowTimingLock(rowID: row.id, undoManager: undoManager) }
            } else if let cue {
                if id == .textLock { toggleCueTextLock(uid: cue.uid, undoManager: undoManager) }
                else { toggleCueTimingLock(uid: cue.uid, undoManager: undoManager) }
            } else { return false }
        case .translatorNote:
            if let row {
                workspaceSheet = .note(subCompareSessionID, row.id, row.masterStartMs, row.masterEndMs, row.rowIndex)
            } else if let cue {
                workspaceSheet = .note(cue.jobUID, cue.uid, cue.startMs, cue.endMs, cue.index)
            } else { return false }
        case .undo: undoManager?.undo()
        case .redo: undoManager?.redo()
        case .sourcePreFlight:
            guard let job = target.job else { return false }
            workspaceSheet = .preFlight(SourcePreFlightRequest(jobUID: job.uid))
        case .reextractSelection, .engineShootout, .vocalShootout:
            guard let job = target.job else { return false }
            if id == .engineShootout { openShootout(jobUID: job.uid, cue: cue) }
            else if id == .vocalShootout { openVocalShootout(jobUID: job.uid, defaultStartMs: cue?.startMs ?? 0) }
            else { openReextraction(jobUID: job.uid, cue: cue) }
            guard workspaceSheet != nil else { return false }
        case .translateCC, .translateForeignSubs:
            aiDraftsWorkspaceMode = id == .translateCC ? .translateCC : .translateForeignSubs
            sidebar = .aiDrafts
        case .translateUsingTranscript: handoffSubCompareToTranscriptGroundedRelay()
        case .export, .renderedQC: workspaceSheet = .export(renderedQC: id == .renderedQC)
        case .seasonAutoMaster:
            sidebar = .captureQueue
            showSeasonConsistency = true
            openSeasonAutoMaster(presetFilterID: seasonConsistencyAnchorPresetUID)
            guard seasonAutoMasterSession != nil else { return false }
        case .exportCSV, .exportXLSX:
            presentExportSpreadsheetPanel(scope: target.scope, format: id == .exportCSV ? .csv : .xlsx)
        case .importSpreadsheet: presentImportSpreadsheetPanel(scope: target.scope)
        case .newProject: requestNewProject(undoManager: undoManager)
        case .openProject: requestOpenProject(undoManager: undoManager)
        case .saveProject: saveActiveProject()
        case .saveProjectAs: saveActiveProjectAs()
        case .importProject: requestImportProject(undoManager: undoManager)
        case .previousEpisode: switchToPreviousEpisode()
        case .nextEpisode: switchToNextEpisode()
        case .exportArchive:
            sidebar = .captureQueue
            openProjectArchiveExportSheet(for: target.job)
        case .restoreArchive:
            sidebar = .captureQueue
            presentRestoreProjectArchivePanel()
        case .sampleProject: _ = openBundledCC0SampleProject()
        case .onboardingWelcome: openOnboardingWelcome()
        case .mlsFieldGuide: openMLSFieldGuide()
        case .resetOnboardingTips: Task { await resetOnboardingAndTips() }
        case .relinkMedia:
            if sidebar == .subCompare { presentLocateMediaPanel(for: .subCompare, undoManager: undoManager) }
            else if let job = target.job { presentLocateMediaPanel(for: .job(job.uid), undoManager: undoManager) }
            else { return false }
        }
        recentCommandPaletteIDs.removeAll { $0 == id }
        recentCommandPaletteIDs.insert(id, at: 0)
        recentCommandPaletteIDs = Array(recentCommandPaletteIDs.prefix(8))
        return true
    }
}

// MARK: Shared toolbar and palette preview actions

extension AppModel {
    private var workspaceTitle: String { (sidebar ?? .captureQueue).title }

    func openRewrap(for scope: CheckpointScope) {
        switch scope {
        case .job(let uid):
            guard flushPendingCueEdits(), let job = fetchJob(uid: uid) else { return }
            workspaceSheet = .rewrap(SmartRewrapRequest(
                workspace: workspaceTitle, inputs: smartRewrapInputs(forJob: uid), jobUID: uid,
                assStyleProfile: resolvedPreset(for: job)?.effectiveASSStyleProfile,
                playResX: max(320, job.videoWidth), playResY: max(240, job.videoHeight)
            ), .job(uid))
        case .subCompareSession:
            workspaceSheet = .rewrap(SmartRewrapRequest(
                workspace: workspaceTitle, inputs: subCompareSmartRewrapInputs(),
                mergeUnavailableReason: "Sub Compare rows mirror aligned tracks, so fragments can't be merged here",
                assStyleProfile: resolvedSubComparePreset()?.effectiveASSStyleProfile,
                playResX: max(320, subCompareVideoWidth), playResY: max(240, subCompareVideoHeight)
            ), scope)
        }
    }

    func openTimingRewrap() {
        workspaceSheet = .rewrap(SmartRewrapRequest(workspace: workspaceTitle, inputs: timingFixerSmartRewrapInputs()), nil)
    }

    func openQCFixes(for scope: CheckpointScope) {
        guard flushPendingCueEdits() else { return }
        switch scope {
        case .job(let uid):
            workspaceSheet = .fix(QCFixItRequest(workspace: workspaceTitle, source: .job(uid), inputs: qcInputs(forJob: uid)))
        case .subCompareSession(let id):
            workspaceSheet = .fix(QCFixItRequest(workspace: workspaceTitle, source: .subCompare(sessionID: id), inputs: subCompareQCInputs()))
        }
    }

    func openCoverage(for scope: CheckpointScope) {
        guard flushPendingCueEdits() else { return }
        let source: CoverageInspectorScope = switch scope {
        case .job(let uid): .job(uid)
        case .subCompareSession(let id): .subCompareSession(id)
        }
        workspaceSheet = .coverage(CoverageInspectorRequest(scope: source, workspaceTitle: workspaceTitle))
    }

    func openRawSigns(for scope: CheckpointScope, playhead: Int? = nil) {
        guard flushPendingCueEdits() else { return }
        let request = switch scope {
        case .job(let uid): makeRawSignTranslationRequest(forJob: uid, workspaceTitle: workspaceTitle, initialPlayheadMs: playhead)
        case .subCompareSession: makeSubCompareRawSignTranslationRequest()
        }
        if let request { workspaceSheet = .signs(request) }
    }

    func openReextraction(jobUID: UUID, cue: SubtitleCue?) {
        guard flushPendingCueEdits() else { return }
        workspaceSheet = .reextract(SelectiveReextractionRequest(
            jobUID: jobUID, initialCueIDs: cue.map { [$0.uid] } ?? [],
            initialStartMs: cue?.startMs ?? 0, initialEndMs: cue?.endMs ?? 5_000, workspaceTitle: workspaceTitle
        ))
    }

    func openShootout(jobUID: UUID, cue: SubtitleCue?) {
        guard flushPendingCueEdits() else { return }
        workspaceSheet = .shootout(EngineShootoutRequest(
            jobUID: jobUID, initialCueIDs: cue.map { [$0.uid] } ?? [], workspaceTitle: workspaceTitle
        ))
    }

    func openVocalShootout(jobUID: UUID?, audioURL: URL? = nil, title: String? = nil, defaultStartMs: Int = 0) {
        guard flushPendingCueEdits() else { return }
        let job = jobUID.flatMap { fetchJob(uid: $0) }
        let resolvedTitle = title ?? job?.title ?? audioURL?.lastPathComponent ?? "Audio Clip"
        workspaceSheet = .vocalShootout(VocalShootoutRequest(
            jobUID: job?.uid,
            audioURL: audioURL,
            title: resolvedTitle,
            defaultStartMs: defaultStartMs
        ))
    }

    func openSplit(_ cue: SubtitleCue) {
        guard flushPendingCueEdits() else { return }
        workspaceSheet = .split(IntelligentCueSplitRequest(
            workspace: workspaceTitle,
            cue: IntelligentCueSplitInput(
                id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText,
                locks: cue.cueLocks, isTopZone: cue.zoneRaw == "top", speakerLabel: cue.sttSpeakerLabel
            ),
            jobUID: cue.jobUID, subCompareRowID: nil,
            mediaSource: theaterQCMediaSource(for: .job(cue.jobUID)), initialSceneCutsMs: []
        ))
    }

    func openSplit(_ row: SubCompareRow) {
        workspaceSheet = .split(IntelligentCueSplitRequest(
            workspace: workspaceTitle,
            cue: IntelligentCueSplitInput(
                id: row.id, startMs: row.masterStartMs, endMs: row.masterEndMs, text: row.masterText,
                locks: row.cueLocks, isTopZone: row.masterIsTopZone, speakerLabel: row.speakerLabel
            ),
            jobUID: nil, subCompareRowID: row.id,
            mediaSource: theaterQCMediaSource(for: .subCompareSession(subCompareSessionID)), initialSceneCutsMs: subCompareSceneCutMs
        ))
    }
}

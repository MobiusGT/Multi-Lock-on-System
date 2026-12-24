import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import UniformTypeIdentifiers

// MARK: - 12-20b-2 Opt-In Raw Japanese Sign OCR & Translation (AppModel)

/// Scope for an opt-in Raw Japanese Sign OCR & Translation session.
enum RawSignTranslationScope: Equatable, Hashable, Sendable {
    case job(UUID)
    case subCompare(sessionID: UUID, linkedJobUID: UUID?)
}

/// Sheet request passed to `RawSignTranslationSheetView`.
struct RawSignTranslationRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let workspaceTitle: String
    let scope: RawSignTranslationScope
    let episodeTitle: String
    let videoURL: URL?
    let videoDurationMs: Int
    let playResX: Int
    let playResY: Int
    let initialPlayheadMs: Int
}

/// Outcome returned by an opt-in `raw_sign_ocr` worker execution.
struct RawSignTranslationRunOutcome: Equatable, Sendable {
    let drafts: [RawSignDraft]
    let deduplicatedCount: Int
    let provider: String
    let model: String
}

/// Snapshot of inserted cues used for exact single-step `⌘Z` undo/redo in SwiftData.
private struct InsertedRawSignCueSnapshot: Sendable {
    let uid: UUID
    let generated: RawSignGeneratedCue
}

extension AppModel {
    /// Builds a sheet request for `Flagged Review` (`⌘3`) or `Sub Compare` (`⌘6`) when sign crops
    /// or a video source are available. Strictly opt-in; never invoked automatically.
    func makeRawSignTranslationRequest(
        forJob jobUID: UUID,
        workspaceTitle: String = SidebarItem.flaggedReview.title,
        initialPlayheadMs: Int? = nil
    ) -> RawSignTranslationRequest? {
        guard let job = fetchJob(uid: jobUID) else { return nil }
        let videoPath = job.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let videoURL: URL? = if !videoPath.isEmpty, FileManager.default.fileExists(atPath: videoPath) {
            URL(fileURLWithPath: videoPath)
        } else {
            nil
        }
        return RawSignTranslationRequest(
            workspaceTitle: workspaceTitle,
            scope: .job(jobUID),
            episodeTitle: job.title,
            videoURL: videoURL,
            videoDurationMs: max(0, Int((job.durationSeconds * 1000.0).rounded())),
            playResX: max(320, job.videoWidth),
            playResY: max(240, job.videoHeight),
            initialPlayheadMs: initialPlayheadMs ?? 0
        )
    }

    /// Builds a sheet request for `Sub Compare` (`⌘6`).
    func makeSubCompareRawSignTranslationRequest() -> RawSignTranslationRequest? {
        let linkedJobUID = subCompareTracks.compactMap(\.sourceJobUID).first ?? selectedJobUID
        let linkedJob = linkedJobUID.flatMap { fetchJob(uid: $0) }
        let videoURL: URL? = {
            if let direct = subCompareVideoURL, FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
            if let path = linkedJob?.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines),
               !path.isEmpty,
               FileManager.default.fileExists(atPath: path)
            {
                return URL(fileURLWithPath: path)
            }
            return nil
        }()
        let hasSignCandidates = linkedJobUID.map { !collectExistingRawSignCrops(for: .job($0)).isEmpty } ?? false
        guard videoURL != nil || hasSignCandidates else { return nil }

        let playResX = max(320, subComparePlayer.videoInfo?.width ?? linkedJob?.videoWidth ?? 1920)
        let playResY = max(240, subComparePlayer.videoInfo?.height ?? linkedJob?.videoHeight ?? 1080)
        let durationMs = max(
            subComparePlayer.durationMs,
            Int(((linkedJob?.durationSeconds ?? 0) * 1000.0).rounded())
        )
        let playheadMs = subComparePlayer.isFileLoaded
            ? subComparePlayer.currentPlayheadMs()
            : (subCompareRows.first(where: { $0.id == subCompareSelectedRowID })?.masterStartMs ?? 0)

        return RawSignTranslationRequest(
            workspaceTitle: SidebarItem.subCompare.title,
            scope: .subCompare(sessionID: subCompareSessionID, linkedJobUID: linkedJobUID),
            episodeTitle: linkedJob?.title ?? subCompareSessionTitle,
            videoURL: videoURL,
            videoDurationMs: durationMs,
            playResX: playResX,
            playResY: playResY,
            initialPlayheadMs: playheadMs
        )
    }

    /// Collects validated existing sign/typeset crops from `Cache/<jobID>/stage1/crops/`
    /// for a job or Sub Compare session linked to a job.
    func collectExistingRawSignCrops(for scope: RawSignTranslationScope) -> [WorkerRawSignCropInput] {
        let jobUID: UUID? = switch scope {
        case .job(let uid): uid
        case .subCompare(_, let linkedJobUID): linkedJobUID
        }
        guard let jobUID else { return [] }
        let cues = fetchCues(for: jobUID)
        let cropsDir = stageCache.stage1CropsDirectory(for: jobUID)

        var inputs: [WorkerRawSignCropInput] = []
        for cue in cues where !cue.isNoise {
            let isSignCandidate = cue.isSign || cue.typesetBounds != nil
            guard isSignCandidate, !cue.cropFilename.isEmpty else { continue }
            guard let resolved = CropPathResolver.resolve(cropsDir: cropsDir, filename: cue.cropFilename),
                  Self.isReadableRegularImage(at: resolved, limit: 25 * 1024 * 1024)
            else { continue }
            let bbox = cue.typesetBounds ?? cue.effectiveCropRect ?? NormalizedRect(x: 0.25, y: 0.15, width: 0.5, height: 0.18) // grid: ok normalized video bbox (0...1), not layout points
            inputs.append(
                WorkerRawSignCropInput(
                    signId: "cue-\(cue.uid.uuidString)",
                    cropPath: resolved.path,
                    bboxNormalized: bbox,
                    startMs: cue.startMs,
                    endMs: max(cue.startMs + 250, cue.endMs),
                    hintText: cue.engineAText.isEmpty ? nil : cue.engineAText
                )
            )
        }
        return inputs
    }

    /// Captures a confined PNG frame crop under `Cache/<scopeID>/raw_sign_ocr/crops/` for a user-chosen
    /// timestamp and normalized sign bounding box via `PsychoFrameTools.captureFrame`.
    func captureRawSignFrameCrop(
        scope: RawSignTranslationScope,
        videoURL: URL,
        startMs: Int,
        endMs: Int,
        bbox: NormalizedRect = NormalizedRect(x: 0.12, y: 0.12, width: 0.76, height: 0.76) // grid: ok normalized video bbox (0...1), not layout points
    ) async throws -> WorkerRawSignCropInput {
        let scopeID = rawSignScopeUUID(for: scope)
        let outputDir = try rawSignOutputDirectory(for: scopeID)
        let cropsDir = outputDir.appending(path: "crops", directoryHint: .isDirectory)
        try ProjectStorageLayout.checkDirectory(cropsDir, create: true)

        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 500, endMs)
        let midpointMs = safeStart + (safeEnd - safeStart) / 2
        let clampedBox = bbox.clamped(minimum: 0.05)
        let signID = "manual-\(UUID().uuidString.prefix(8))"
        let destinationURL = cropsDir.appending(path: "\(signID).png", directoryHint: .notDirectory)

        try await performRawCapture(destination: destinationURL) {
            let source = MediaSource.file(videoURL)
            let time = RationalTime(rawPTS: Int64(midpointMs), timebase: Rational(1, 1_000))
            let frame = try await PsychoFrameTools.captureFrame(from: source, at: time)
            try Task.checkCancellation()
            let cropRect = CGRect(
                x: (CGFloat(clampedBox.x) * CGFloat(frame.width)).rounded(.down),
                y: (CGFloat(clampedBox.y) * CGFloat(frame.height)).rounded(.down),
                width: max(8, (CGFloat(clampedBox.width) * CGFloat(frame.width)).rounded()),
                height: max(8, (CGFloat(clampedBox.height) * CGFloat(frame.height)).rounded())
            ).intersection(CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
            let cropped = frame.cropping(to: cropRect) ?? frame
            guard let dest = CGImageDestinationCreateWithURL(
                destinationURL as CFURL,
                UTType.png.identifier as CFString,
                1,
                nil
            ) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(dest, cropped, nil)
            guard CGImageDestinationFinalize(dest) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }

        return WorkerRawSignCropInput(
            signId: signID,
            cropPath: destinationURL.path,
            bboxNormalized: clampedBox,
            startMs: safeStart,
            endMs: safeEnd,
            hintText: nil
        )
    }

    /// Runs the strictly opt-in `raw_sign_ocr` worker command off `@MainActor` with progress streaming
    /// and explicit cancellation via `rawSignProcessBox`.
    func runRawSignTranslation(
        request: RawSignTranslationRequest,
        crops: [WorkerRawSignCropInput],
        targetLanguage: String = "English",
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockResponses: [String]? = nil,
        onProgress: @escaping @MainActor (Double, String) -> Void
    ) async throws -> RawSignTranslationRunOutcome {
        guard !crops.isEmpty else {
            return RawSignTranslationRunOutcome(
                drafts: [],
                deduplicatedCount: 0,
                provider: engines.configuration.stage2Engine.rawValue,
                model: engines.configuration.stage2Model
            )
        }

        workerSync.syncSourcesOnLaunch()
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            throw Stage2RunnerError.workerEnvironmentUnavailable
        }
        launch.clearEndpointCredentials()

        let cfg = engines.configuration
        let remoteServer = cfg.stage2Engine == .remoteLAN
            ? engines.remoteServer(id: cfg.stage2RemoteServerID)
            : nil
        let resolvedBaseURL: String? = switch cfg.stage2Engine {
        case .remoteLAN:
            remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }
        case .openAICustomVision, .ollamaLlamaCpp:
            cfg.stage2CustomBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : cfg.stage2CustomBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            nil
        }

        if mockResponses == nil {
            let secrets = try Stage2Runner.secretEnvironment(
                for: cfg.stage2Engine,
                model: cfg.stage2Model,
                baseURL: resolvedBaseURL,
                remoteServer: remoteServer,
                readSecret: { [weak self] account in
                    (try? self?.engines.secretStore.read(account: account)) ?? nil
                },
                readRemoteToken: { [weak self] server in
                    self?.engines.readRemoteServerToken(for: server)
                }
            )
            try launch.setEndpointEnvironment(secrets, for: .primary)
        }

        let scopeID = rawSignScopeUUID(for: request.scope)
        let outputDir = try rawSignOutputDirectory(for: scopeID)
        let preset: ShowPreset? = switch request.scope {
        case .job(let uid):
            fetchJob(uid: uid).flatMap { resolvedPreset(for: $0) }
        case .subCompare(_, let linkedJobUID):
            linkedJobUID.flatMap { fetchJob(uid: $0) }.flatMap { resolvedPreset(for: $0) }
                ?? resolvedSubComparePreset()
        }
        let glossary = (preset?.glossaryEntries ?? []).map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }
        let characterSheetContext = preset.flatMap {
            CharacterSheetPromptFormatter.translationQAContext(for: $0.characterSheet)
        }

        let payload = WorkerRawSignOCRPayload(
            jobID: scopeID.uuidString,
            engine: cfg.stage2Engine.rawValue,
            // The worker does not find an installed MLX model by its ID and would download it again.
            model: cfg.stage2Engine == .mlxVLM && mockResponses == nil
                ? try modelCache.installedModelFolder(cfg.stage2Model) : cfg.stage2Model,
            targetLanguage: targetLanguage,
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            mediaResolution: cfg.stage2MediaResolution.rawValue,
            thinkingLevel: "low",
            temperature: 0.0,
            baseURL: resolvedBaseURL,
            frameWidth: request.playResX,
            frameHeight: request.playResY,
            outputDir: outputDir.path,
            glossary: glossary,
            characterSheetContext: characterSheetContext,
            crops: crops,
            mockResponses: mockResponses
        )

        let cropPathsByID = Dictionary(uniqueKeysWithValues: crops.map { ($0.signId, $0.cropPath) })
        let processBox = rawSignProcessBox

        let response = try await WorkerProcessClient.execute(
            request: .rawSignOCR(payload),
            launch: launch,
            processBox: processBox
        ) { event in
            if event.kind == .progress {
                let fraction = event.fraction ?? 0.5
                let msg = event.message ?? "Reading raw Japanese signs…"
                Task { @MainActor in
                    onProgress(fraction, msg)
                }
            }
        }

        guard let result = response.terminalEvent.rawSignOCRResult else {
            throw WorkerProtocolError.missingTerminalEvent
        }

        let built = RawSignTranslationEngine.buildDrafts(
            from: result.signs,
            cropPathsBySignID: cropPathsByID,
            playResX: request.playResX,
            playResY: request.playResY
        )

        return RawSignTranslationRunOutcome(
            drafts: built.drafts,
            deduplicatedCount: built.deduplicatedCount,
            provider: result.provider,
            model: result.model
        )
    }

    func performRawCapture(destination: URL, capture: @escaping @Sendable () async throws -> Void) async throws {
        rawCaptureTask?.cancel()
        let id = UUID()
        rawCaptureID = id
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            try await capture()
            try Task.checkCancellation()
        }
        rawCaptureTask = task
        defer { if rawCaptureID == id { rawCaptureTask = nil } }
        do {
            try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard rawCaptureID == id, !Task.isCancelled else { throw CancellationError() }
        } catch {
            await BackgroundIO.run { try? FileManager.default.removeItem(at: destination) }
            if task.isCancelled || Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    func cancelRawSignTranslation() {
        rawCaptureID = UUID()
        rawCaptureTask?.cancel()
        rawCaptureTask = nil
        rawSignProcessBox.terminateTreeAndClear()
    }

    // MARK: - Single-Step Atomic ⌘Z Apply (Zero Spoken Dialogue Overwrite, Zero Stage-Cache Churn)

    /// Applies an approved `RawSignApplyPlan` to an `ExtractionJob` or `Sub Compare` session in
    /// **one single atomic `⌘Z` undo step** with full redo support, marking every inserted cue
    /// `isTypeset = true` so `SubtitleTrackBuilderEngine` (`Signs & Songs` / `Signs Only`) includes them automatically.
    @discardableResult
    func applyRawSignPlan(
        _ plan: RawSignApplyPlan,
        scope: RawSignTranslationScope,
        undoManager: UndoManager? = nil
    ) -> Int {
        guard !plan.isEmpty else { return 0 }
        switch scope {
        case .job(let jobUID):
            let snapshots = plan.cuesToInsert.map { InsertedRawSignCueSnapshot(uid: $0.id, generated: $0) }
            return insertRawSignCues(snapshots, intoJob: jobUID, undoManager: undoManager)
        case .subCompare:
            return insertRawSignRowsIntoSubCompare(plan.cuesToInsert, undoManager: undoManager)
        }
    }

    private func insertRawSignCues(
        _ snapshots: [InsertedRawSignCueSnapshot],
        intoJob jobUID: UUID,
        undoManager: UndoManager?
    ) -> Int {
        guard !snapshots.isEmpty, flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return 0 }

        var insertedUIDs: [UUID] = []
        insertedUIDs.reserveCapacity(snapshots.count)

        for snap in snapshots {
            let gen = snap.generated
            let zoneRaw = (gen.typesetBounds.y + gen.typesetBounds.height / 2.0) < 0.35 ? "top" : "bottom"
            let cue = SubtitleCue(
                uid: snap.uid,
                jobUID: jobUID,
                index: 0,
                startMs: gen.startMs,
                endMs: gen.endMs,
                zoneRaw: zoneRaw,
                engineAText: gen.sourceJapanese,
                engineBText: gen.assText,
                editedText: gen.assText,
                isItalic: false,
                isDualSpeaker: false,
                secondaryText: "",
                isNoise: false,
                isMissingLineProbe: false,
                isVerified: true,
                flagReasons: [],
                sttOriginal: gen.sourceJapanese,
                cropFilename: gen.cropFilename
            )
            cue.isTypeset = true
            cue.typesetCategory = gen.typesetCategory
            cue.typesetBounds = gen.typesetBounds
            cue.textColorHex = gen.textColorHex
            cue.stage2Confidence = gen.confidence
            cue.userModifiedText = true
            cue.userModifiedTiming = true
            cue.userApprovedText = true
            cue.userApprovedTiming = true
            container.mainContext.insert(cue)
            insertedUIDs.append(snap.uid)
        }

        reindexJobCuesChronologically(for: job)
        do {
            try container.mainContext.save()
        } catch {
            for uid in insertedUIDs {
                if let cue = fetchCue(uid: uid) {
                    container.mainContext.delete(cue)
                }
            }
            extractionErrorMessage = error.localizedDescription
            return 0
        }

        invalidateExportContext()
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.removeRawSignCues(snapshots, fromJob: jobUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Apply Translated Raw Signs")
        return insertedUIDs.count
    }

    private func removeRawSignCues(
        _ snapshots: [InsertedRawSignCueSnapshot],
        fromJob jobUID: UUID,
        undoManager: UndoManager?
    ) {
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return }
        for snap in snapshots {
            if let cue = fetchCue(uid: snap.uid) {
                container.mainContext.delete(cue)
            }
        }
        reindexJobCuesChronologically(for: job)
        try? container.mainContext.save()
        invalidateExportContext()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            _ = model.insertRawSignCues(snapshots, intoJob: jobUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Apply Translated Raw Signs")
    }

    private func reindexJobCuesChronologically(for job: ExtractionJob) {
        let allCues = fetchCues(for: job.uid).sorted {
            if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
            if $0.endMs != $1.endMs { return $0.endMs < $1.endMs }
            return $0.uid.uuidString < $1.uid.uuidString
        }
        for (offset, cue) in allCues.enumerated() {
            cue.index = offset + 1
        }
        job.cueCount = allCues.count
        job.flaggedCount = allCues.filter(\.isFlagged).count
    }

    private func insertRawSignRowsIntoSubCompare(
        _ cues: [RawSignGeneratedCue],
        undoManager: UndoManager?
    ) -> Int {
        guard !cues.isEmpty else { return 0 }
        let previousRows = subCompareRows
        let previousSelectedID = subCompareSelectedRowID

        var nextRows = subCompareRows
        for gen in cues {
            var row = SubCompareRow(
                id: gen.id,
                rowIndex: nextRows.count + 1,
                cells: [:],
                status: .identical,
                masterText: gen.assText,
                masterStartMs: gen.startMs,
                masterEndMs: gen.endMs,
                timingSource: .manual,
                isReviewed: true,
                originalCC: gen.sourceJapanese,
                userApprovedText: true,
                userApprovedTiming: true
            )
            row.userModifiedText = true
            row.userModifiedTiming = true
            nextRows.append(row)
        }
        nextRows.sort {
            if $0.masterStartMs != $1.masterStartMs { return $0.masterStartMs < $1.masterStartMs }
            return $0.id.uuidString < $1.id.uuidString
        }
        for idx in nextRows.indices {
            nextRows[idx].rowIndex = idx + 1
        }

        replaceSubCompareRowsAtomically(
            with: nextRows,
            previousRows: previousRows,
            selectedID: cues.first?.id ?? previousSelectedID,
            previousSelectedID: previousSelectedID,
            actionName: "Apply Translated Raw Signs",
            undoManager: undoManager
        )
        return cues.count
    }

    private func replaceSubCompareRowsAtomically(
        with newRows: [SubCompareRow],
        previousRows: [SubCompareRow],
        selectedID: UUID?,
        previousSelectedID: UUID?,
        actionName: String,
        undoManager: UndoManager?
    ) {
        subCompareRows = newRows
        subCompareSelectedRowID = selectedID
        subCompareOnSessionMutated?()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.replaceSubCompareRowsAtomically(
                with: previousRows,
                previousRows: newRows,
                selectedID: previousSelectedID,
                previousSelectedID: selectedID,
                actionName: actionName,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName(actionName)
    }

    // MARK: - Confined Cache Paths

    private func rawSignScopeUUID(for scope: RawSignTranslationScope) -> UUID {
        switch scope {
        case .job(let uid): uid
        case .subCompare(let sessionID, let linkedJobUID): linkedJobUID ?? sessionID
        }
    }

    private func rawSignOutputDirectory(for scopeID: UUID) throws -> URL {
        let dir = try projectStorage
            .cacheDirectory(for: scopeID, create: true)
            .appending(path: "raw_sign_ocr", directoryHint: .isDirectory)
        try ProjectStorageLayout.checkDirectory(dir, create: true)
        return dir
    }

    private nonisolated static func isReadableRegularImage(at url: URL, limit: Int) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isSymbolicLink != true,
              values.isRegularFile == true,
              let size = values.fileSize,
              size > 0,
              size <= limit
        else { return false }
        return true
    }
}

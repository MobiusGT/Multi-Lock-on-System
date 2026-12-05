import Foundation
import MultiLockOnSystemKit

/// Snapshot of live Stage 2 progress streamed from the Python worker back to the main actor.
struct Stage2ProgressUpdate: Equatable, Sendable {
    let fraction: Double
    let message: String

    nonisolated init(fraction: Double, message: String) {
        self.fraction = min(max(0.0, fraction), 1.0)
        self.message = message
    }
}

/// Pure Sendable input bundle passed into off-main Stage 2 Vision OCR execution.
struct Stage2RunRequest: Sendable {
    let jobUID: UUID
    let presetUID: UUID?
    let stage1Cues: [CachedStage1Cue]
    let sttSegments: [CachedSTTSegment]
    let preset: ShowPresetSnapshot
    let engines: EngineConfiguration
    let launchConfiguration: WorkerLaunchConfiguration
    let cacheRootDirectory: URL
    let stage2Fingerprint: String
    /// Optional scripted provider responses used strictly in offline automated verification.
    let mockBatchResponses: [String]?
}

/// Completed Stage 2 output returned back to the main actor.
struct Stage2RunOutcome: Sendable {
    let cues: [CachedStage2Cue]
    let sheetPaths: [String]
    let batchesProcessed: Int
    let retriesUsed: Int
    let memoryReleased: Bool
    let usedCache: Bool
    let wasCancelled: Bool
}

enum Stage2RunnerError: Error, LocalizedError, Sendable {
    case missingStage1Cues
    case workerEnvironmentUnavailable
    case missingAPIKey(String)
    case missingStage2Result

    var errorDescription: String? {
        switch self {
        case .missingStage1Cues:
            "Stage 1 cues must exist before running Stage 2 Vision OCR."
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingAPIKey(let label):
            "Save your \(label) in Settings > Engines & Pipeline before running Stage 2."
        case .missingStage2Result:
            "Python worker finished without returning a Stage 2 OCR result."
        }
    }
}

/// Executes Stage 2 Vision OCR completely off the main actor via `WorkerProcessClient`,
/// passing secrets strictly through subprocess environment variables and persisting
/// `jobs/<jobID>/stage2/ocr.json` on completion.
enum Stage2Runner {
    nonisolated static func secretEnvironment(
        for engine: Stage2VisionEngine,
        readSecret: (APIKeyAccount) -> String?
    ) throws -> [String: String] {
        guard let account = engine.apiKeyAccount else {
            return [:]
        }
        guard let key = readSecret(account)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty
        else {
            throw Stage2RunnerError.missingAPIKey(account.label)
        }
        switch engine {
        case .geminiAPI:
            return ["GEMINI_API_KEY": key]
        case .openAICustomVision:
            return [
                "OPENAI_API_KEY": key,
                "ANTHROPIC_API_KEY": key,
                "CUSTOM_VISION_API_KEY": key,
            ]
        case .mlxVLM, .ollamaLlamaCpp, .paddleOCR:
            return [:]
        }
    }

    nonisolated static func run(
        request: Stage2RunRequest,
        processBox: WorkerProcessBox,
        onProgress: @escaping @Sendable (Stage2ProgressUpdate) -> Void
    ) async throws -> Stage2RunOutcome {
        guard !request.stage1Cues.isEmpty else {
            throw Stage2RunnerError.missingStage1Cues
        }

        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let cropsDir = cacheManager.stage1CropsDirectory(for: request.jobUID)
        let stage2Dir = cacheManager.stage2OCRURL(for: request.jobUID).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: stage2Dir, withIntermediateDirectories: true)

        let cueInputs = request.stage1Cues.map { cue -> WorkerCueInput in
            let cropPath = cue.cropFilename.map { cropsDir.appending(path: $0).path } ?? ""
            return WorkerCueInput(
                id: cue.id.uuidString,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zone: cue.zone.rawValue,
                cropPath: cropPath,
                stage1Text: cue.rawText,
                wasAutoExpanded: cue.wasAutoExpanded,
                clippedEdges: cue.clippedEdges,
                isMissingLineProbe: false
            )
        }

        var styleSampleInputs: [WorkerStyleSample] = []
        if let presetUID = request.presetUID {
            for filename in request.preset.styleSampleFilenames {
                if let sampleURL = StyleSampleStorage.sampleFileURL(
                    rootDirectory: request.cacheRootDirectory,
                    presetUID: presetUID,
                    filename: filename
                ),
                   FileManager.default.fileExists(atPath: sampleURL.path)
                {
                    styleSampleInputs.append(
                        WorkerStyleSample(
                            label: sampleURL.deletingPathExtension().lastPathComponent,
                            zone: "bottom",
                            imagePath: sampleURL.path
                        )
                    )
                }
            }
        }

        let glossaryInputs = request.preset.glossaryEntries.map { entry in
            WorkerGlossaryTerm(term: entry.term, reading: entry.readingOrAlias, category: entry.category)
        }

        let sttInputs = request.sttSegments.map { seg in
            WorkerSTTSegmentInput(
                id: seg.id.uuidString,
                startMs: seg.startMs,
                endMs: seg.endMs,
                language: seg.language,
                text: seg.text
            )
        }

        let clampedThinking = GeminiModelCatalog.clampedThinkingLevel(
            request.engines.stage2GeminiThinkingLevel,
            for: request.engines.stage2Model
        )

        let payload = WorkerStage2OCRPayload(
            jobID: request.jobUID.uuidString,
            engine: request.engines.stage2Engine.rawValue,
            model: request.engines.stage2Model,
            mediaResolution: request.engines.stage2MediaResolution.rawValue,
            thinkingLevel: clampedThinking.rawValue,
            batchSize: request.engines.stage2BatchSize,
            temperature: request.engines.stage2Temperature,
            baseURL: request.engines.stage2CustomBaseURL.isEmpty ? nil : request.engines.stage2CustomBaseURL,
            sourceLanguage: request.preset.sourceLanguage,
            cues: cueInputs,
            styleSamples: styleSampleInputs,
            glossary: glossaryInputs,
            sttSegments: sttInputs,
            outputDir: stage2Dir.path,
            mockBatchResponses: request.mockBatchResponses
        )

        let workerReq = WorkerRequest.stage2OCR(payload)

        do {
            let response = try await WorkerProcessClient.execute(
                request: workerReq,
                launch: request.launchConfiguration,
                processBox: processBox
            ) { event in
                switch event.kind {
                case .progress:
                    onProgress(
                        Stage2ProgressUpdate(
                            fraction: event.fraction ?? 0,
                            message: event.message ?? "Running Stage 2 Vision OCR…"
                        )
                    )
                case .memory:
                    onProgress(
                        Stage2ProgressUpdate(
                            fraction: 0.98,
                            message: "Releasing unified memory…"
                        )
                    )
                case .log, .result, .error:
                    break
                }
            }

            if Task.isCancelled {
                return Stage2RunOutcome(
                    cues: [],
                    sheetPaths: [],
                    batchesProcessed: 0,
                    retriesUsed: 0,
                    memoryReleased: true,
                    usedCache: false,
                    wasCancelled: true
                )
            }

            guard let result = response.terminalEvent.stage2Result else {
                throw Stage2RunnerError.missingStage2Result
            }

            try cacheManager.saveStage2OCR(
                result.cues,
                fingerprint: request.stage2Fingerprint,
                jobUID: request.jobUID
            )

            return Stage2RunOutcome(
                cues: result.cues,
                sheetPaths: result.sheetPaths,
                batchesProcessed: result.batchesProcessed,
                retriesUsed: result.retriesUsed,
                memoryReleased: result.memoryReleased,
                usedCache: false,
                wasCancelled: false
            )
        } catch is CancellationError {
            return Stage2RunOutcome(
                cues: [],
                sheetPaths: [],
                batchesProcessed: 0,
                retriesUsed: 0,
                memoryReleased: true,
                usedCache: false,
                wasCancelled: true
            )
        }
    }
}

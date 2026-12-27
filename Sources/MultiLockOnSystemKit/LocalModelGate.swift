import Foundation

/// 18j: one local model in memory at a time. A job that loads one waits until the worker of the job before it has ended
/// together with its child processes, so the weights of two models never add up.
public actor LocalModelGate {
    public static let shared = LocalModelGate()

    /// The job that may load its model comes first, then the ones that wait, in the order they came.
    private var line: [(id: UUID, kind: String)] = []

    public init() {}

    var jobs: Int { line.count }

    /// Give the turn back with `leave` once the process and its children have ended.
    /// - Parameters:
    ///   - isCancelled: The Stop button of a runner, which does not cancel the task.
    ///   - onWait: Reports the current holder, including changes while queued.
    func enter(kind: String = "another job", isCancelled: @Sendable () -> Bool = { false }, onWait: @Sendable (String) -> Void = { _ in }) async throws -> UUID {
        let turn = UUID()
        line.append((turn, kind))
        var previous: UUID?
        do {
            while let holder = line.first, holder.id != turn {
                if previous != holder.id {
                    previous = holder.id
                    onWait("Waiting until the local model of \(holder.kind) is unloaded…")
                }
                if isCancelled() { throw CancellationError() }
                try await Task.sleep(for: .milliseconds(50))
            }
            try Task.checkCancellation()
            if isCancelled() { throw CancellationError() }
            return turn
        } catch {
            leave(turn)
            throw error
        }
    }

    func leave(_ turn: UUID) { line.removeAll { $0.id == turn } }
}

extension WorkerRequest {
    /// The worker process of this request puts the weights of a local language, vision or speech model in memory, or may do
    /// so when the quota of a cloud model runs out. Test answers load nothing.
    var loadsLocalModel: Bool {
        !hasMockAnswers && (!localMLXModels.isEmpty || loadsLocalSpeechModel || hasLocalFallback || alignKaraokeSyllables != nil || vocalIsolationShootout != nil)
    }

    var loadsLocalSpeechModel: Bool {
        if let stage15STT {
            return Self.isLocalSpeech(stage15STT.engine)
                || (stage15STT.enableMossSecondPass == true && stage15STT.mossExecutionMode != MossSecondPassExecutionMode.remoteLAN.rawValue)
        }
        return selectiveReextract.map { Self.isLocalSpeech($0.engine) } ?? false
    }

    private var hasLocalFallback: Bool {
        [
            (stage15STT?.fallbackEngine, stage15STT?.fallbackBaseURL), (stage2OCR?.fallbackEngine, stage2OCR?.fallbackBaseURL),
            (stage25Enrich?.fallbackEngine, stage25Enrich?.fallbackBaseURL), (stage35QA?.fallbackEngine, stage35QA?.fallbackBaseURL),
        ].contains { engine, base in
            guard let engine else { return false }
            return Self.isLocalSpeech(engine) || engine == Stage2VisionEngine.mlxVLM.rawValue
                || LocalLLMSupport.loadsPerRequest(engine: engine, baseURL: base)
        }
    }

    private var hasMockAnswers: Bool {
        let answers: [[String]?] = [
            stage15STT?.mockChunkResponses, stage2OCR?.mockBatchResponses, stage25Enrich?.mockBatchResponses,
            stage35QA?.mockBatchResponses, polishLine?.mockResponses, generateAIDraft?.mockResponses,
            extractGlossary?.mockResponses, generateChapters?.mockResponses, rawSignOCR?.mockResponses,
            translateSubtitles?.mockResponses, selectiveReextract?.mockBatchResponses, selectiveReextract?.mockChunkResponses,
        ]
        return answers.contains { $0 != nil }
    }

    private static func isLocalSpeech(_ engine: String) -> Bool {
        [Stage15STTEngine.mlxWhisper, .whisperCpp, .fasterWhisper].contains { $0.rawValue == engine }
    }
}

extension WorkerCommand {
    var activityName: String {
        switch self {
        case .stage15STT: "Audio STT"
        case .stage2OCR: "Vision OCR"
        case .stage25Enrich: "STT Enrichment"
        case .stage35QA: "Translation QA"
        case .alignKaraokeSyllables: "Syllable Timing"
        case .vocalIsolationShootout: "Vocal Separation"
        case .generateAIDraft: "AI Draft"
        case .translateSubtitles: "Subtitle Translation"
        case .judgeConflicts: "Conflict Judge"
        case .extractGlossary: "Glossary Extraction"
        case .generateChapters: "Chapter Generation"
        case .rawSignOCR: "Sign OCR"
        case .polishLine: "Dialogue Polish"
        case .selectiveReextract: "Selective Re-extraction"
        default: rawValue.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

import Foundation
import MultiLockOnSystemKit

/// Resolved provider target for on-demand AI line polishing in `Sub Compare`.
struct LinePolishProviderTarget: Equatable, Sendable {
    let engine: String
    let model: String
    let baseURL: String?
    let remoteServer: RemoteServerProfile?
    let apiKeyAccount: APIKeyAccount?
}

struct LinePolishRunRequest: Sendable {
    let target: LinePolishProviderTarget
    let sourceLanguage: String
    let currentMasterText: String
    let candidates: [WorkerPolishCandidate]
    let originalCC: String
    let romaji: String
    let aiTranslation: String
    let prevContext: [WorkerPolishContextLine]
    let nextContext: [WorkerPolishContextLine]
    let glossary: [WorkerGlossaryTerm]
    let toneHint: String?
    let maxRateLimitWaitSeconds: Int
    let launchConfiguration: WorkerLaunchConfiguration
    let mockResponses: [String]?
}

struct LinePolishRunOutcome: Equatable, Sendable {
    let suggestions: [LinePolishSuggestion]
    let provider: String
    let model: String
    let retriedForScript: Bool
    let memoryReleased: Bool
}

enum LinePolishRunnerError: Error, LocalizedError, Sendable {
    case workerEnvironmentUnavailable
    case missingAPIKey(String)
    case missingRemoteServer
    case missingPolishResult
    case emptyLine

    var errorDescription: String? {
        switch self {
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingAPIKey(let label):
            "Save your \(label) in Settings > Engines & Pipeline to use AI Line Polish."
        case .missingRemoteServer:
            "Select a configured Remote / LAN Server in Settings > Engines & Pipeline."
        case .missingPolishResult:
            "Python worker finished without returning polish suggestions."
        case .emptyLine:
            "Select a row with subtitle text or reference dialogue before asking AI to polish."
        }
    }
}

/// Off-main runner invoking `polish_line` in the local Python worker with strict English + Romanization-only guard.
enum LinePolishRunner {
    /// Picks the best configured text LLM from `EngineConfiguration` (preferring Stage 3.5 QA when enabled,
    /// else Stage 2.5 Translator when LLM-backed, else Gemini default).
    nonisolated static func resolveTarget(
        engines: EngineConfiguration,
        remoteServers: [RemoteServerProfile]
    ) -> LinePolishProviderTarget {
        switch engines.stage35Engine {
        case .geminiAPI:
            return LinePolishProviderTarget(
                engine: "geminiAPI",
                model: engines.stage35Model.isEmpty ? GeminiModelCatalog.defaultQAModelID : engines.stage35Model,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: .gemini
            )
        case .openAICustom:
            return LinePolishProviderTarget(
                engine: "openAICustom",
                model: engines.stage35Model.isEmpty ? "gpt-4.1" : engines.stage35Model,
                baseURL: engines.stage2CustomBaseURL.isEmpty ? nil : engines.stage2CustomBaseURL,
                remoteServer: nil,
                apiKeyAccount: .translationQA
            )
        case .localLLM:
            return LinePolishProviderTarget(
                engine: "localLLM",
                model: engines.stage35Model,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: nil
            )
        case .remoteLAN:
            let server = remoteServers.first { $0.id == engines.stage35RemoteServerID }
                ?? remoteServers.first(where: { $0.kind.supportsVisionAndLLM })
            return LinePolishProviderTarget(
                engine: "remoteLAN",
                model: engines.stage35Model.isEmpty ? (server?.discoveredModels.first ?? "qwen3.8:27b") : engines.stage35Model,
                baseURL: server?.normalizedBaseURL,
                remoteServer: server,
                apiKeyAccount: nil
            )
        case .disabled:
            break
        }

        // Fall back cleanly to Stage 2.5 Translator LLM if configured
        switch engines.translatorEngine {
        case .cloudLLM:
            let model = engines.translatorModel.isEmpty ? GeminiModelCatalog.defaultVisionModelID : engines.translatorModel
            let isGemini = model.lowercased().hasPrefix("gemini")
            return LinePolishProviderTarget(
                engine: isGemini ? "geminiAPI" : "cloudLLM",
                model: model,
                baseURL: isGemini ? nil : (engines.stage2CustomBaseURL.isEmpty ? nil : engines.stage2CustomBaseURL),
                remoteServer: nil,
                apiKeyAccount: isGemini ? .gemini : .openAICustom
            )
        case .localLLM:
            return LinePolishProviderTarget(
                engine: "localLLM",
                model: engines.translatorModel,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: nil
            )
        case .remoteLAN:
            let server = remoteServers.first { $0.id == engines.stage25RemoteServerID }
                ?? remoteServers.first(where: { $0.kind.supportsVisionAndLLM })
            return LinePolishProviderTarget(
                engine: "remoteLAN",
                model: engines.translatorModel.isEmpty ? (server?.discoveredModels.first ?? "qwen3.8:27b") : engines.translatorModel,
                baseURL: server?.normalizedBaseURL,
                remoteServer: server,
                apiKeyAccount: nil
            )
        case .deepl, .disabled:
            return LinePolishProviderTarget(
                engine: "geminiAPI",
                model: GeminiModelCatalog.defaultVisionModelID,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: .gemini
            )
        }
    }

    nonisolated static func secretEnvironment(
        for target: LinePolishProviderTarget,
        readSecret: (APIKeyAccount) -> String?,
        readRemoteToken: ((RemoteServerProfile) -> String?)? = nil
    ) throws -> [String: String] {
        if target.engine == "remoteLAN" {
            guard let server = target.remoteServer else {
                throw LinePolishRunnerError.missingRemoteServer
            }
            if let token = readRemoteToken?(server)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !token.isEmpty
            {
                return ["REMOTE_LAN_API_KEY": token]
            }
            return [:]
        }

        if target.engine == "geminiAPI" {
            guard let key = readSecret(.gemini)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
                throw LinePolishRunnerError.missingAPIKey(APIKeyAccount.gemini.label)
            }
            return ["GEMINI_API_KEY": key]
        }

        if target.engine == "openAICustom" || target.engine == "cloudLLM" {
            let key = readSecret(.translationQA)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? readSecret(.openAICustom)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let key, !key.isEmpty else {
                throw LinePolishRunnerError.missingAPIKey(APIKeyAccount.openAICustom.label)
            }
            return [
                "TRANSLATION_QA_API_KEY": key,
                "OPENAI_API_KEY": key,
            ]
        }

        return [:]
    }

    nonisolated static func run(
        request: LinePolishRunRequest,
        processBox: WorkerProcessBox,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> LinePolishRunOutcome {
        let hasText = !request.currentMasterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !request.candidates.isEmpty
            || !request.originalCC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasText else {
            throw LinePolishRunnerError.emptyLine
        }

        let payload = WorkerPolishLinePayload(
            engine: request.target.engine,
            model: request.target.model,
            baseURL: request.target.baseURL,
            temperature: 0.35,
            sourceLanguage: request.sourceLanguage,
            currentMasterText: request.currentMasterText,
            candidateLines: request.candidates,
            originalCC: request.originalCC,
            romaji: request.romaji,
            aiTranslation: request.aiTranslation,
            prevContext: request.prevContext,
            nextContext: request.nextContext,
            glossary: request.glossary,
            toneHint: request.toneHint,
            maxRateLimitWaitSeconds: request.maxRateLimitWaitSeconds,
            mockResponses: request.mockResponses
        )

        let execution = try await WorkerProcessClient.execute(
            request: .polishLine(payload),
            launch: request.launchConfiguration,
            processBox: processBox
        ) { event in
            if let message = event.message, !message.isEmpty {
                onProgress(message)
            }
        }

        guard let result = execution.terminalEvent.polishLineResult else {
            throw LinePolishRunnerError.missingPolishResult
        }

        return LinePolishRunOutcome(
            suggestions: result.suggestions,
            provider: result.provider,
            model: result.model,
            retriedForScript: result.retriedForScript,
            memoryReleased: result.memoryReleased
        )
    }
}

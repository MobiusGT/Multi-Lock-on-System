import Foundation
import MultiLockOnSystemKit

/// Keep credential selection, request construction and decoding outside the view hierarchy.
enum ConflictJudgeRunner {
    static func target(
        engines: EngineConfiguration, servers: [RemoteServerProfile], installedModel: (String) throws -> String? = { _ in nil }
    ) throws -> LinePolishProviderTarget {
        do {
            return try LinePolishRunner.resolveTarget(engines: engines, remoteServers: servers, installedModel: installedModel)
        } catch LinePolishRunnerError.unsupportedProvider {
            return LinePolishProviderTarget(engine: "geminiAPI", model: GeminiModelCatalog.defaultQAModelID,
                                            baseURL: nil, remoteServer: nil, apiKeyAccount: .gemini)
        }
    }

    @concurrent
    nonisolated static func run(
        rows: [SubCompareRow], glossary: [WorkerGlossaryTerm], target: LinePolishProviderTarget,
        secretStore: any SecretStoring, remoteToken: String?, maxWait: Int,
        launch: WorkerLaunchConfiguration, processBox: WorkerProcessBox,
        onEvent: @escaping @Sendable (WorkerEvent) -> Void
    ) async throws -> [WorkerConflictVerdict] {
        var conflicts: [WorkerConflictRow] = []
        for (i, row) in rows.enumerated() where row.canJudge {
            try Task.checkCancellation()
            let input = WorkerConflictRow(row: row, before: i > 0 ? rows[i - 1].masterText : "",
                                          after: i + 1 < rows.count ? rows[i + 1].masterText : "")
            if Set(input.candidates.map(\.text)).count > 1 { conflicts.append(input) }
        }
        guard !conflicts.isEmpty else { return [] }
        let model = try target.workerModel

        var scoped = launch
        scoped.clearEndpointCredentials()
        var engine = target.engine
        if let server = target.remoteServer {
            let binding = try WorkerEndpointRole.primary.remoteEnvironment(server, token: remoteToken)
            try scoped.setEndpointEnvironment(binding, for: .primary)
        } else if let account = target.apiKeyAccount {
            let provider: WorkerEndpointRole.Provider
            if account == .gemini {
                provider = .gemini
            } else if target.model.lowercased().contains("claude") {
                provider = .anthropic
                engine = "anthropic"
            } else {
                provider = .openai
                engine = "openAICustom"
            }
            var key = try secretStore.read(account: account)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if key.isEmpty, account == .translationQA {
                key = try secretStore.read(account: .openAICustom)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            guard !key.isEmpty else {
                throw WorkerProtocolError.processLaunchFailed("Save your \(account.label) in Settings to judge conflicts.")
            }
            let binding = try WorkerEndpointRole.primary.environment(provider: provider, baseURL: target.baseURL, key: key)
            try scoped.setEndpointEnvironment(binding, for: .primary)
        }

        // Keep an MLX model warm across batches. Split the transport only on 80-row
        // boundaries so both NDJSON directions fit the worker's 8 MiB record limit.
        var verdicts: [WorkerConflictVerdict] = []
        var start = 0
        while start < conflicts.count {
            try Task.checkCancellation()
            var count = min(4_000, conflicts.count - start)
            var request: WorkerRequest
            while true {
                let payload = WorkerJudgeConflictsPayload(
                    engine: engine, model: model, baseURL: target.baseURL,
                    rows: Array(conflicts[start..<(start + count)]), glossary: glossary, maxRateLimitWaitSeconds: maxWait
                )
                request = .judgeConflicts(payload)
                if try WorkerProtocol.encodeNDJSONLine(request).count <= 8 * 1024 * 1024 { break }
                guard count > 80 else {
                    throw WorkerProtocolError.processLaunchFailed("Conflict batch exceeds 8 MiB. Shorten the glossary or long cues.")
                }
                count = max(1, count / 160) * 80
            }
            let batches = (count + 79) / 80
            let timeout = batches * 2 * (330 + min(3600, max(0, maxWait)))
            let response = try await WorkerProcessClient.execute(
                request: request, launch: scoped.scoped(to: .primary), processBox: processBox,
                deadline: LocalLLMSupport.deadline(engine: engine, baseURL: target.baseURL, seconds: timeout), onEvent: onEvent
            )
            try Task.checkCancellation()
            guard let result = response.terminalEvent.judgeConflictsResult else {
                throw WorkerProtocolError.missingTerminalEvent
            }
            let chunk = conflicts[start..<(start + count)]
            let allowed = Dictionary(chunk.map { ($0.rowID, Set($0.candidates.map(\.track))) },
                                     uniquingKeysWith: { first, _ in first })
            verdicts += result.verdicts.filter { verdict in
                guard let tracks = allowed[verdict.rowID] else { return false }
                return tracks.contains(verdict.recommendedTrack)
                    && verdict.mistranslationTracks.allSatisfy { tracks.contains($0) && $0 != verdict.recommendedTrack }
                    && !OriginalCCReferenceHelper.containsDisallowedNonLatinScript(verdict.rationale)
            }
            start += count
        }
        return verdicts
    }
}

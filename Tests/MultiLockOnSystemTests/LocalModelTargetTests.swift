import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import os
import SwiftData
import Testing

@Suite("18j Interactive jobs with a local model", .serialized)
@MainActor
struct LocalModelTargetTests {
    private static let qwen = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit"
    private static let gemma = "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-4bit"

    /// A model folder, and a worker that writes down each request and answers a polish request.
    @MainActor
    private final class Bench {
        let model: AppModel
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-18j-\(UUID().uuidString)", directoryHint: .isDirectory)
        var cache: ModelCacheManager { model.modelCache }
        var models: URL { root.appending(path: "models", directoryHint: .isDirectory) }
        private var requestFile: URL { root.appending(path: "requests") }
        private let saved: EngineConfiguration

        init(installed: [String]) throws {
            let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
            model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
            saved = model.engines.configuration
            try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
            for id in installed {
                let folder = folder(id)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("{}".utf8).write(to: folder.appending(path: "config.json"))
                try Data(repeating: 1, count: 131_072).write(to: folder.appending(path: "weights.safetensors"))
            }
            cache.setCustomRootDirectory(models)
            cache.refresh()
        }

        func folder(_ id: String) -> URL { models.appending(path: id.replacingOccurrences(of: "/", with: "--"), directoryHint: .isDirectory) }

        /// The test process keeps its own preferences, so nothing may stay in them for the next run.
        func close() {
            for custom in cache.customModels { cache.removeCustomModel(id: custom.id) }
            model.engines.update(actionName: "Test", undoManager: nil) { $0 = saved }
            cache.setCustomRootDirectory(nil)
            try? FileManager.default.removeItem(at: root)
        }

        var launch: WorkerLaunchConfiguration {
            let result = #""polishLineResult":{"suggestions":[{"text":"Go!","tone":"Natural","note":""}],"provider":"localLLM","model":"m","retriedForScript":false,"memoryReleased":true}"#
            return WorkerLaunchConfiguration(
                executablePath: "/bin/sh",
                arguments: ["-c", """
                read -r request
                printf '%s\\n' "$request" >> '\(requestFile.path)'
                id=$(printf '%s' "$request" | sed -E 's/.*"requestID":"([^"]+)".*/\\1/')
                command=$(printf '%s' "$request" | sed -E 's/^\\{"command":"([^"]+)".*/\\1/')
                printf '{"protocolVersion":1,"requestID":"%s","command":"%s","kind":"progress","message":"Working"}\\n' "$id" "$command"
                printf '{"protocolVersion":1,"requestID":"%s","command":"%s","kind":"result",%s}\\n' "$id" "$command" '\(result)'
                """],
                workingDirectory: root, environmentOverrides: [:]
            )
        }

        /// What the workers got, or nothing if none started.
        func requests() throws -> [WorkerRequest] {
            guard let text = try? String(contentsOf: requestFile, encoding: .utf8) else { return [] }
            return try text.split(separator: "\n").map { try JSONDecoder().decode(WorkerRequest.self, from: Data($0.utf8)) }
        }

        func wait(_ what: Comment, until done: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while !done(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(done(), what)
        }
    }

    private func configuration(qa: Stage35QAEngine = .localLLM, translator: TranslatorEngine = .localLLM) -> EngineConfiguration {
        var config = EngineConfiguration()
        (config.stage35Engine, config.stage35Model) = (qa, Self.qwen)
        (config.translatorEngine, config.translatorModel) = (translator, Self.gemma)
        return config
    }

    private func polish(_ target: LinePolishProviderTarget, launch: WorkerLaunchConfiguration) -> LinePolishRunRequest {
        LinePolishRunRequest(
            target: target, sourceLanguage: "jpn", currentMasterText: "Let us go.", candidates: [], originalCC: "行くぞ", romaji: "",
            aiTranslation: "", prevContext: [], nextContext: [], glossary: [], toneHint: nil, maxRateLimitWaitSeconds: 1,
            launchConfiguration: launch
        )
    }

    private func judgeRow() -> SubCompareRow {
        let cells = ["Let's go!", "I will wait here."].enumerated().map { slot, text in
            SubCompareTrackCell(trackID: UUID(), slotIndex: slot, cueIndices: [0], startMs: 0, endMs: 900, text: text)
        }
        return SubCompareRow(
            rowIndex: 1, cells: [0: cells[0], 1: cells[1]], status: .majorDiff, masterText: cells[0].text, masterEndMs: 900,
            originalCC: "行くぞ"
        )
    }

    // MARK: - An installed model

    @Test("An installed model runs from its folder, for QA and for the translator")
    func installed() throws {
        let bench = try Bench(installed: [Self.qwen, Self.gemma])
        defer { bench.close() }
        for (config, id) in [(configuration(), Self.qwen), (configuration(qa: .disabled), Self.gemma)] {
            let target = try LinePolishRunner.resolveTarget(
                engines: config, remoteServers: [], installedModel: bench.cache.installedModelFolder
            )
            #expect(target.engine == "localLLM" && target.model == id, "the interface keeps the name")
            #expect(try target.workerModel == bench.folder(id).path)
            #expect(try target.workerModel.hasPrefix("/") && FileManager.default.fileExists(atPath: target.workerModel))
            // The conflict judge picks the same model.
            #expect(try ConflictJudgeRunner.target(engines: config, servers: [], installedModel: bench.cache.installedModelFolder) == target)
        }
    }

    @Test("A linked folder and a custom model from Hugging Face run from where they are")
    func custom() throws {
        let bench = try Bench(installed: ["someone/tiny-llm"])
        defer { bench.close() }
        let linked = bench.root.appending(path: "My Model", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: bench.folder("someone/tiny-llm"), to: linked)
        let folder = bench.cache.addCustomLocalFolder(url: linked, kind: .visionLLM)
        let hub = try #require(bench.cache.addCustomHuggingFaceModel(repoID: "someone/tiny-llm", kind: .visionLLM))
        #expect(try bench.cache.installedModelFolder(folder.repoID) == linked.path)
        #expect(try bench.cache.installedModelFolder(hub.repoID) == bench.folder("someone/tiny-llm").path)
    }

    @Test("Every worker request of the interactive jobs carries the folder and never the repository ID")
    func requests() async throws {
        let bench = try Bench(installed: [Self.qwen])
        defer { bench.close() }
        let model = bench.model, launch = bench.launch, folder = bench.folder(Self.qwen).path
        model.engines.update(actionName: "Test", undoManager: nil) { $0 = configuration() }

        let (target, resolved) = try model.textEngineLaunch(override: launch, mocked: false)
        let outcome = try await LinePolishRunner.run(
            request: polish(target, launch: try #require(resolved)), processBox: WorkerProcessBox(), onProgress: { _ in }
        )
        #expect(outcome.suggestions.map(\.text) == ["Go!"])

        // The fake worker only knows how to polish, so the other jobs end with an error after their request.
        _ = try? await ConflictJudgeRunner.run(
            rows: [judgeRow()], glossary: [], target: target, secretStore: InMemorySecretStore(), remoteToken: nil, maxWait: 1,
            launch: launch, processBox: WorkerProcessBox(), onEvent: { _ in }
        )
        _ = try? await LinePolishRunner.runGenerateChapters(
            request: ChapterGenerationRunRequest(
                target: target, mode: .generateNew, sourceLanguage: "jpn", honorificsPolicy: "keep", episodeTitle: "1", durationMs: 1_000,
                launchConfiguration: launch
            ),
            processBox: WorkerProcessBox(), onProgress: { _ in }
        )
        model.aiDraftsSourceKind = .importedFile
        model.aiDraftsImportedCues = [WorkerAIDraftCueInput(id: "1", index: 1, startMs: 0, endMs: 900, text: "行くぞ")]
        model.generateAIDraft(launchOverride: launch)
        try await bench.wait("AI Draft") { !model.aiDraftsIsGenerating }
        model.relayPrimaryCues = [RelaySourceCue(index: 1, startMs: 0, endMs: 900, rawText: "行くぞ")]
        model.relayBackend = .mlsAIProvider
        model.startRelayTranslation(launchOverride: launch)
        try await bench.wait("Subtitle Translator") { !model.relayIsTranslating }

        let sent = try bench.requests()
        #expect(Set(sent.map(\.command)) == [.polishLine, .judgeConflicts, .generateChapters, .generateAIDraft, .translateSubtitles])
        #expect(sent.flatMap(\.localMLXModels) == Array(repeating: folder, count: sent.count))
    }

    // MARK: - A missing model

    @Test("A model that is not installed or was deleted stops every job before its worker starts")
    func missing() async throws {
        let bench = try Bench(installed: [Self.qwen])
        defer { bench.close() }
        let model = bench.model, launch = bench.launch
        model.engines.update(actionName: "Test", undoManager: nil) { $0 = configuration() }
        #expect(try model.textEngineLaunch(override: launch, mocked: false).0.modelFolder != nil)

        // Deleted in Finder: the last scan still calls the model installed.
        try FileManager.default.removeItem(at: bench.folder(Self.qwen))
        let name = try #require(bench.cache.spec(forRepoID: Self.qwen)?.displayName)
        let message = "\(name) is not installed — install it in Settings → Dependencies"
        func expectMessage(_ job: () async throws -> Void) async {
            let error = await #expect(throws: LinePolishRunnerError.self) { try await job() }
            #expect(error?.localizedDescription == message)
        }
        await expectMessage { _ = try model.textEngineLaunch(override: launch, mocked: false) }
        await expectMessage {
            _ = try ConflictJudgeRunner.target(engines: configuration(), servers: [], installedModel: bench.cache.installedModelFolder)
        }
        model.aiDraftsSourceKind = .importedFile
        model.aiDraftsImportedCues = [WorkerAIDraftCueInput(id: "1", index: 1, startMs: 0, endMs: 900, text: "行くぞ")]
        model.generateAIDraft(launchOverride: launch)
        #expect(model.aiDraftsErrorMessage == message && !model.aiDraftsIsGenerating)
        model.relayPrimaryCues = [RelaySourceCue(index: 1, startMs: 0, endMs: 900, rawText: "行くぞ")]
        model.relayBackend = .mlsAIProvider
        model.startRelayTranslation(launchOverride: launch)
        #expect(model.relayErrorMessage == message && !model.relayIsTranslating)

        // Without its weights a download is not finished.
        try FileManager.default.createDirectory(at: bench.folder(Self.qwen), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: bench.folder(Self.qwen).appending(path: "config.json"))
        await expectMessage { _ = try bench.cache.installedModelFolder(Self.qwen) }
        #expect(throws: LinePolishRunnerError.self) { try bench.cache.installedModelFolder("") }
        #expect(throws: LinePolishRunnerError.self) { try bench.cache.installedModelFolder("someone/unknown") }

        // A target that was made only for a label cannot start a worker either.
        let label = try LinePolishRunner.resolveTarget(engines: configuration(), remoteServers: [])
        await #expect(throws: LinePolishRunnerError.self) {
            try await LinePolishRunner.run(request: polish(label, launch: launch), processBox: WorkerProcessBox(), onProgress: { _ in })
        }
        await #expect(throws: LinePolishRunnerError.self) {
            try await ConflictJudgeRunner.run(
                rows: [judgeRow()], glossary: [], target: label, secretStore: InMemorySecretStore(), remoteToken: nil, maxWait: 1,
                launch: launch, processBox: WorkerProcessBox(), onEvent: { _ in }
            )
        }
        #expect(try bench.requests().isEmpty, "no worker started")
    }

    // MARK: - Cloud

    @Test("Cloud models, APIs and servers stay as they were and never look for a folder")
    func cloud() throws {
        let server = RemoteServerProfile(name: "LAN", baseURL: "http://192.168.1.20:8080/v1", kind: .llamaCpp)
        var configs: [EngineConfiguration] = []
        for engine in [Stage35QAEngine.geminiAPI, .openAICustom, .remoteLAN] {
            for model in ["", "gemini-4-hydrogen", "claude-opus-5-6"] {
                var config = configuration(qa: engine)
                (config.stage35Model, config.stage35RemoteServerID) = (model, server.id)
                configs.append(config)
            }
        }
        for engine in [TranslatorEngine.cloudLLM, .remoteLAN] {
            for model in ["", "gemini-4-hydrogen", "gpt-6-luna", "claude-opus-5-6"] {
                var config = configuration(qa: .disabled, translator: engine)
                (config.translatorModel, config.stage25RemoteServerID) = (model, server.id)
                configs.append(config)
            }
        }
        for config in configs {
            let plain = try LinePolishRunner.resolveTarget(engines: config, remoteServers: [server])
            let target = try LinePolishRunner.resolveTarget(engines: config, remoteServers: [server]) { id in
                Issue.record("Looked for the folder of \(id)")
                return nil
            }
            #expect(target == plain && target.modelFolder == nil && !target.model.isEmpty)
            #expect(try target.workerModel == target.model)
            #expect((target.remoteServer != nil) == (target.engine == "remoteLAN") && (target.apiKeyAccount != nil) == (target.engine != "remoteLAN"))
        }
    }

    // MARK: - GPU memory limit

    @Test("Polishing with a model over the budget raises the GPU memory limit for the worker and gives it back")
    func lease() async throws {
        let bench = try Bench(installed: [Self.qwen])
        defer { bench.close() }
        let limit = OSAllocatedUnfairLock(initialState: 0), prompts = OSAllocatedUnfairLock(initialState: 0), leases = bench.root
        // The administrator script of a fake Mac: it raises the limit and lowers it once the lease file is gone.
        let manager = MetalWiredLimitLeaseManager(system: .init(
            currentLimitMB: { limit.withLock { $0 } },
            runAsAdministrator: { _, _ in
                prompts.withLock { $0 += 1 }
                limit.withLock { $0 = 27_648 }
                _ = Task.detached {
                    while try FileManager.default.contentsOfDirectory(atPath: leases.path).contains(where: { $0.hasSuffix(".lease") }) {
                        try await Task.sleep(for: .milliseconds(5))
                    }
                    limit.withLock { $0 = 0 }
                }
            },
            leaseDirectory: leases
        ))
        let folder = bench.folder(Self.qwen).path
        await manager.setPolicy {
            MetalWiredLimitPolicy(mode: .experimental, safeBudgetGB: 24, physicalMB: 32_768, defaultLimitMB: 25_559, modelRAMGB: [folder: 26])
        }
        #expect(bench.cache.wiredLimitPolicy.modelRAMGB[folder] != nil, "the app knows the size of a model by its folder")

        let target = try LinePolishRunner.resolveTarget(
            engines: configuration(), remoteServers: [], installedModel: bench.cache.installedModelFolder
        )
        let atWork = OSAllocatedUnfairLock<[Int]>(initialState: [])
        _ = try await LinePolishRunner.run(
            request: polish(target, launch: bench.launch), processBox: WorkerProcessBox(), wiredLimit: manager,
            onProgress: { _ in atWork.withLock { $0.append(limit.withLock { $0 }) } }
        )
        #expect(atWork.withLock { $0 } == [27_648], "the limit is up while the worker runs")
        #expect(prompts.withLock { $0 } == 1)
        #expect(await manager.active == nil)
        try await bench.wait("The old limit") { limit.withLock { $0 } == 0 }
        #expect(try bench.requests().map(\.memoryPolicy) == [WorkerMemoryPolicy(experimentalRAM: true, tightBudget: true)])
    }
}

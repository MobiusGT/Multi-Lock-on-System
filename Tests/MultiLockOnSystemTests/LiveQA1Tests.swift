import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@MainActor
@Suite("20n-QA1 • Capture, Settings and Sub Review", .serialized)
struct LiveQA1Tests {
    private func model(in root: URL) throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try AppModel(container: ModelContainer(for: schema, configurations: [config]),
                            audioOutputEnabled: false, assetsRootOverride: root)
    }

    @Test func privateFileRoundTrip() throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(component: "secrets.json")
        let store = FileSecretStore(directory: root)
        #expect(try store.read(account: .gemini) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let defaultsID = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: defaultsID))
        defer { defaults.removePersistentDomain(forName: defaultsID) }
        let manager = EngineManager(secretStore: store, defaults: defaults)
        let secret = "private-test-sentinel"
        #expect(manager.saveAPIKey(secret, for: .cloudSTT))
        let first = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
        try store.saveSecret("server", forKey: "server-1")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let second = try file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(second.isExcludedFromBackup == true)
        #expect(first != nil && first != attributes[.systemFileNumber] as? NSNumber)
        #expect(try FileSecretStore(directory: root).read(account: .cloudSTT) == secret)
        #expect(!String(describing: defaults.dictionaryRepresentation()).contains(secret))
        #expect(!DiagnosticRedactor.redact("api_key=\(secret) Authorization: Bearer \(secret)").contains(secret))
        manager.deleteAPIKey(for: .cloudSTT)
        #expect(try store.read(account: .cloudSTT) == nil)
        #expect(try store.readSecret(forKey: "server-1") == "server")
        try FileManager.default.removeItem(at: file)
        let target = root.appending(component: "unrelated")
        try Data("{}".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        #expect(throws: (any Error).self) { try store.save("never", account: .gemini) }
        #expect(try String(contentsOf: target, encoding: .utf8) == "{}")
    }

    @Test func progressWireFormat() throws {
        let event = try WorkerProtocol.decodeEventLine(
            #"{"protocolVersion":1,"requestID":"r","command":"stage2_ocr","kind":"progress","cueCompletion":{"modelID":"local","completed":2,"total":402,"seconds":30,"cues":[{"id":"1","text":"Blue"}]}}"#
        )
        let controller = CaptureQueuePipelineController()
        controller.beginStage(.stage2VisionOCR, jobUID: UUID())
        controller.observeProgress(0.25)
        #expect(event.fraction == nil)
        #expect(controller.observeProgress(event.fraction, completion: event.cueCompletion) == 0.25)
        #expect(controller.currentETASeconds == 12_000)
        #expect(Stage1ProgressUpdate(scannedFrames: 0, totalFrames: 0, message: "Loading").fraction == nil)
    }

    @Test(arguments: [0.1, 2.0, 30.0])
    func remainingCues(seconds: Double) throws {
        let controller = CaptureQueuePipelineController()
        let job = UUID()
        let stage: PipelineStage = seconds < 1 ? .stage1CueDetection : .stage2VisionOCR
        let model = seconds < 1 ? "Vision" : seconds < 3 ? "Gemini" : "Gemma"
        controller.beginStage(stage, jobUID: job)
        controller.observeProgress(0.4, completion: .init(modelID: model, completed: 1, total: 403, seconds: 0))
        #expect(controller.formattedETA == "Estimating…")
        for value: Double? in [nil, 0, nil, 0.1, .nan] {
            let progress = controller.observeProgress(value)
            #expect(progress == 0.4)
        }
        controller.observeProgress(0.5, completion: .init(modelID: model, completed: 3, total: 403, seconds: 2 * seconds, count: 2))
        #expect(controller.currentETASeconds == seconds * 400)
        controller.observeProgress(nil, completion: .init(modelID: model, completed: 3, total: 403, seconds: 600))
        #expect(controller.currentETASeconds == seconds * 400)
        controller.observeProgress(nil, completion: .init(modelID: "fallback", completed: 4, total: 403, seconds: 1))
        #expect(controller.currentETASeconds == 399)
        controller.beginStage(.stage25Enrichment, jobUID: job)
        #expect(controller.currentETASeconds == nil && controller.stageFraction == 0)
    }

    @Test func probeIdentitySurvivesResume() throws {
        let speech = CachedSTTSegment(startMs: 0, endMs: 8_000, language: "jpn", text: "青い")
        let middle = CachedStage1Cue(index: 1, startMs: 3_000, endMs: 5_000, rawText: "Line")
        func gaps() -> [UUID] {
            MissingLineDetector.detectGaps(sttSegments: [speech], ocrCues: [middle], thresholdMs: 1_000).map(\.id)
        }
        #expect(Set(gaps()).count == 2 && gaps() == gaps())
    }

    @Test func pauseInFlight() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try model(in: root)
        let job = ExtractionJob(title: "One", sourcePath: "/tmp/one", status: .extracting)
        app.container.mainContext.insert(job)
        app.isExtracting = true
        app.extractionJobUID = job.uid
        app.activeRunningStage = .stage2VisionOCR
        app.capturePipeline.beginStage(.stage2VisionOCR, jobUID: job.uid)
        app.capturePipeline.observeProgress(0.6)
        let task = Task<Void, Never> { try? await Task.sleep(for: .seconds(30)) }
        app.extractionTask = task
        app.pauseExtraction()
        await task.value
        #expect(task.isCancelled && !app.isExtracting && job.status == .queued)
        #expect(app.extractionErrorMessage == nil)
        #expect(app.capturePipeline.pausedDuringStage[job.uid] == .stage2VisionOCR)
        app.capturePipeline.beginStage(.stage2VisionOCR, jobUID: job.uid)
        #expect(app.capturePipeline.stageFraction == 0.6)
        #expect(app.capturePipeline.pausedDuringStage[job.uid] == nil)
        #expect(app.capturePipeline.currentETASeconds == nil)
        await app.teardownAllPlaybackControllers()
    }

    @Test func hardsubHandoff() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try model(in: root)
        let job = ExtractionJob(title: "Video", sourcePath: "/tmp/video", status: .queued)
        app.container.mainContext.insert(job)
        let first = CachedStage1Cue(index: 1, startMs: 100, endMs: 900, rawText: "Apple text", confidence: 0.4)
        let second = CachedStage1Cue(index: 2, startMs: 1_000, endMs: 2_000, rawText: "Other text")
        #expect(!job.fastVision)
        app.syncSubtitleCues(from: [first, second], for: job)
        let cue = try #require(app.fetchCue(uid: first.id))
        let other = try #require(app.fetchCue(uid: second.id))
        #expect(cue.showsVisionDraft && other.showsVisionDraft)
        app.attachStage15([.init(startMs: 150, endMs: 800, language: "jpn", text: "青い", romanized: "aoi")], to: job)
        #expect(cue.sttOriginal == "青い" && cue.sttRomanized == "aoi")
        #expect(other.sttOriginal.isEmpty)
        app.applyOCRCheckpoint([.init(id: first.id.uuidString, text: "Blue")], jobUID: job.uid)
        #expect(cue.editedText == "Blue" && !cue.showsVisionDraft && other.showsVisionDraft)
        #expect(cue.sttRomanized == "aoi")
        other.userApprovedText = true
        #expect(!other.showsVisionDraft)
        other.userApprovedText = false
        other.userModifiedText = true
        #expect(!other.showsVisionDraft)
        // A line that someone changed keeps Stage 1 from replacing any line of the episode.
        #expect(!app.syncSubtitleCues(from: [.init(index: 1, startMs: 300, endMs: 1_100, rawText: "New text")], for: job))
        #expect(job.status == .failed && other.editedText == "Other text")
        #expect(Set(app.fetchCues(for: job.uid).map(\.uid)) == [first.id, second.id])
        await app.teardownAllPlaybackControllers()
    }

    @Test func fastVisionHandoff() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try model(in: root)
        let job = ExtractionJob(title: "Video", sourcePath: "/tmp/video", status: .queued)
        app.container.mainContext.insert(job)
        app.syncSubtitleCues(from: [CachedStage1Cue(index: 1, startMs: 100, endMs: 900, rawText: "Apple text", confidence: 0.4)], for: job)
        app.setFastVision(true, for: job)
        let fast = CachedStage1Cue(index: 1, startMs: 300, endMs: 1_100, rawText: "Fast text", confidence: 0.42)
        #expect(app.syncSubtitleCues(from: [fast], for: job), "Lines that nobody touched are replaced")
        let promoted = try #require(app.fetchCue(uid: fast.id))
        #expect(promoted.editedText == "Fast text" && promoted.stage2Confidence == 0.42)
        #expect(!promoted.showsVisionDraft && promoted.isFlagged)
        #expect(!app.pipelineStages(for: job).contains(.stage2VisionOCR))
        let stepper = CapturePipelineStepperModel.build(stageStates: app.stageCacheStates(for: job))
        #expect(stepper.steps.first(where: { $0.step == .stage2 })?.state.label == "Skipped")
        let cache = try app.projectStorage.cacheDirectory(for: job.uid, create: true)
        let crop = cache.appending(component: "crop.png")
        try Data([1]).write(to: crop)
        app.setFastVision(false, for: job)
        #expect(FileManager.default.fileExists(atPath: crop.path) && promoted.showsVisionDraft)
        let project = app.projectStorage.project(job.uid).directory
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let edits = project.appending(component: "edits")
        try Data([2]).write(to: edits)
        job.staleStages = [.stage2VisionOCR]
        app.purgeStaleCache(for: job)
        await app.waitForCacheWrites()
        #expect(job.staleStages.isEmpty && !FileManager.default.fileExists(atPath: crop.path))
        #expect(try Data(contentsOf: edits) == Data([2]))
        await app.teardownAllPlaybackControllers()
    }

    @Test func localModelsAndGuide() throws {
        let engines = EngineManager(secretStore: InMemorySecretStore())
        engines.configuration.translatorEngine = .localLLM
        engines.configuration.stage35Engine = .localLLM
        engines.configuration.translatorModel = ""
        engines.selectSoleLocalLLM(["one"])
        #expect(engines.configuration.translatorModel == "one" && engines.configuration.stage35Model == "one")
        engines.selectSoleLocalLLM(["one", "two"])
        #expect(engines.configuration.translatorModel == "one")
        for id in ["capture.bitmap", "capture.hardsub"] {
            let chapter = OnboardingFieldGuideCatalog.chapter(for: .captureAndQueue)
            let topic = try #require(chapter.sections.first { $0.id == id })
            #expect(topic.bullets.filter { $0.hasPrefix("Stage ") }.map { String($0.prefix(while: { $0 != "·" })).trimmingCharacters(in: .whitespaces) }
                    == ["Stage 1", "Stage 1.5", "Stage 2", "Stage 2.5", "Stage 3", "Stage 3.5"])
        }
    }

    @Test func audioViews() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = SubReviewTools(defaults: defaults)
        tools.showsSpectrogram = true
        for mode in [STTCompareViewMode.compact, .classic, .gallery] {
            tools.activate(mode)
            #expect(!tools.showsSpectrogram)
            tools.showsSpectrogram = mode == .gallery
        }
        let restored = SubReviewTools(defaults: defaults)
        #expect(restored.showsSpectrogram)
        restored.activate(.compact)
        #expect(!restored.showsSpectrogram)
        restored.activate(.gallery)
        #expect(restored.showsSpectrogram)
        let start = WaveformViewport(startMs: 2_000, spanMs: 8_000)
        let zoom = WaveformScrollEvent.zoom(scale: 0.01, anchorX: 25, width: 100).applying(to: start, duration: 15_000)
        #expect(zoom.spanMs == WaveformZoom.minSpanMs && zoom.ms(forX: 25, width: 100) == 4_000)
        let pan = WaveformScrollEvent.pan(points: 10_000, width: 100).applying(to: zoom, duration: 15_000)
        #expect(pan.endMs == 15_000)
        let visible = AudioWaveformWindow.syntheticPreview(windowStartMs: 0, windowEndMs: 15_000).displaying(pan)
        #expect(visible.windowStartMs == pan.startMs && visible.windowEndMs == pan.endMs)
        #expect(AudioSpectrogram.frequency(at: 0) == 80 && AudioSpectrogram.frequency(at: 1) == 8_000)
        #expect(AudioSpectrogram.frequency(at: 0.5) < 3_200)
    }

    @Test func settingsAndToolbarWiring() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources")
        func source(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }
        let store = try source("MultiLockOnSystemKit/SecretStore.swift")
        let engines = try source("MultiLockOnSystem/EngineManager.swift")
        #expect(!store.contains("SecItem") && !store.contains("import Security") && engines.contains("FileSecretStore()"))
        let dependencies = try source("MultiLockOnSystem/UI/DependenciesSettings.swift")
        let body = try #require(dependencies.components(separatedBy: "private func modelRow").first)
        let sections = body.components(separatedBy: "\n        Section {").dropFirst()
        let cache = try #require(sections.first)
        #expect(cache.contains("Local Model Cache") && !cache.contains("DisclosureGroup"))
        #expect(sections.dropFirst().allSatisfy { $0.contains("DisclosureGroup") })
        #expect(LocalModelRole.karaokeAndVocalAudio.rawValue == "Karaoke Models")
        let toolbar = try source("MultiLockOnSystem/ContentView.swift")
        let items = try #require(toolbar.components(separatedBy: "ToolbarItemGroup {").last)
        let group = try #require(items.components(separatedBy: ".kitMotion").first)
        #expect(group.components(separatedBy: "Button {").last?.contains("model.showInspector.toggle()") == true)
        let karaoke = try source("MultiLockOnSystem/UI/KaraokePipelineCard.swift")
        #expect(karaoke.contains("Forced alignment") && karaoke.contains("Karaoke Studio"))
    }
}

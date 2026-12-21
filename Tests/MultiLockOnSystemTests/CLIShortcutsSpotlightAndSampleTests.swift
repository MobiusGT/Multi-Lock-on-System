import AppIntents
@preconcurrency import CoreSpotlight
import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Synchronization
import Testing

@Suite("12-16 CLI, Shortcuts, CoreSpotlight & CC0 Sample Project")
struct CLIShortcutsSpotlightAndSampleTests {
    // MARK: - Helpers

    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func makeTestModel(
        assetsRoot: URL,
        spotlightClient: any SpotlightIndexClient
    ) throws -> AppModel {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: ExtractionJob.self,
            SubtitleCue.self,
            ShowPreset.self,
            configurations: config
        )
        return AppModel(
            container: container,
            audioOutputEnabled: false,
            assetsRootOverride: assetsRoot,
            spotlightClient: spotlightClient
        )
    }

    private final class MockSpotlightIndexClient: SpotlightIndexClient, Sendable {
        struct State: Sendable {
            var indexedBatches: [[SpotlightIndexDocument]] = []
            var deletedDomains: [String] = []
        }

        private let state = Mutex(State())

        func index(documents: [SpotlightIndexDocument]) async throws {
            state.withLock { $0.indexedBatches.append(documents) }
        }

        func delete(domainIdentifiers: [String]) async throws {
            state.withLock { $0.deletedDomains.append(contentsOf: domainIdentifiers) }
        }

        var snapshot: State {
            state.withLock { $0 }
        }
    }

    @Test("A2-36 Stable locks survive directory replacement and block deletion and migration")
    func stableLockAndCacheAliases() throws {
        let root = try makeTempDirectory(prefix: "stable-lock")
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = ProjectStorageLayout(baseURL: root)
        let id = UUID()
        let project = layout.project(id)
        try FileManager.default.createDirectory(at: project.directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layout.cacheRoot, withIntermediateDirectories: true)
        let alias = root.appending(path: "cache")
        if FileManager.default.fileExists(atPath: alias.path) {
            #expect(throws: ProjectLockError.self) {
                try ProjectLockGuard.acquire(projectDirectory: alias.appending(component: id.uuidString))
            }
        }
        let lock = try project.acquireLock(owner: .cli)
        try FileManager.default.moveItem(at: project.directory, to: root.appending(component: "old"))
        try FileManager.default.createDirectory(at: project.directory, withIntermediateDirectories: false)
        let old = root.appending(path: "jobs/\(id)/checkpoints")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        #expect(throws: ProjectLockError.self) { try layout.migrateLegacyData(for: id) }
        #expect(throws: ProjectLockError.self) { try layout.deleteProject(id) }
        #expect(throws: ProjectLockError.self) { try ProjectLockGuard.acquire(projectDirectory: project.directory) }
        #expect(FileManager.default.fileExists(atPath: old.path))
        lock.release()
        lock.release()
        #expect(!lock.isLocked)
        func openLockDescriptors() -> Int {
            var expected = stat()
            guard stat(lock.lockFileURL.path, &expected) == 0 else { return -1 }
            return (0..<getdtablesize()).count { fd in
                var info = stat()
                return fstat(fd, &info) == 0 && info.st_dev == expected.st_dev && info.st_ino == expected.st_ino
            }
        }
        for _ in 0..<30 {
            let again = try project.acquireLock()
            again.release()
            again.release()
        }
        #expect(openLockDescriptors() == 0)
        try layout.deleteProject(id)
    }

    // MARK: - 1. ProjectLockGuard

    @Test("ProjectLockGuard enforces non-blocking GUI/CLI exclusivity and rejects Cache/")
    func projectLockGuardExclusivityAndCacheRejection() throws {
        let root = try makeTempDirectory(prefix: "mls-lock-test")
        defer { try? FileManager.default.removeItem(at: root) }

        let layout = ProjectStorageLayout(baseURL: root)
        let projectID = UUID()

        // 1. Acquire succeeds on unlocked Projects/<id>/
        let guiLock = try ProjectLockGuard.acquire(projectID: projectID, layout: layout, owner: .gui)
        #expect(guiLock.isLocked)
        #expect(guiLock.lockFileURL.path.contains("/Projects/.locks/\(projectID.uuidString).lock"))
        let metadata = ProjectLockGuard.inspectMetadata(at: guiLock.lockFileURL)
        #expect(metadata?.owner == .gui)
        #expect(metadata?.pid == getpid())

        // 2. Concurrent CLI acquire fails immediately with .lockedByAnotherProcess
        do {
            _ = try ProjectLockGuard.acquire(projectID: projectID, layout: layout, owner: .cli)
            Issue.record("Expected second concurrent lock acquisition to fail")
        } catch let error as ProjectLockError {
            if case .lockedByAnotherProcess(let desc) = error {
                #expect(desc.contains("GUI"))
            } else {
                Issue.record("Unexpected ProjectLockError: \(error)")
            }
        }

        // 3. Releasing allows immediate re-acquisition
        guiLock.release()
        #expect(!guiLock.isLocked)

        let cliLock = try ProjectLockGuard.acquire(projectID: projectID, layout: layout, owner: .cli)
        #expect(cliLock.isLocked)
        #expect(ProjectLockGuard.inspectMetadata(at: cliLock.lockFileURL)?.owner == .cli)
        cliLock.release()

        // 4. Rejects Cache/ directories
        let cacheDir = try layout.cacheDirectory(for: projectID, create: true)
        do {
            _ = try ProjectLockGuard.acquire(projectDirectory: cacheDir, owner: .cli)
            Issue.record("Expected Cache/ lock acquisition to be rejected")
        } catch let error as ProjectLockError {
            if case .cacheDirectoryNotAllowed = error {
                // Expected
            } else {
                Issue.record("Expected cacheDirectoryNotAllowed, got \(error)")
            }
        }
    }

    // MARK: - 2. Headless mls-cli Engine

    @Test("mls-cli executes --version, sample, qc, export (with enm), verify-archive, and lock conflict")
    func headlessCLIEndToEndSubcommands() throws {
        let root = try makeTempDirectory(prefix: "mls-cli-test")
        defer { try? FileManager.default.removeItem(at: root) }

        // --version
        let versionRes = MLSCLICommandEngine.run(arguments: ["--version"])
        #expect(versionRes.exitCode == .success)
        #expect(versionRes.stdout.contains("mls-cli 1.2.0"))

        // sample --output-dir
        let sampleDir = root.appending(path: "sample_out", directoryHint: .isDirectory)
        let sampleRes = MLSCLICommandEngine.run(arguments: ["sample", "--output-dir", sampleDir.path, "--json"])
        #expect(sampleRes.exitCode == .success)
        let sampleJSON = try JSONDecoder().decode(BundledSampleExportResult.self, from: Data(sampleRes.stdout.utf8))
        #expect(sampleJSON.cueCount == 12)
        #expect(sampleJSON.translatorNoteCount == 1)
        #expect(FileManager.default.fileExists(atPath: sampleJSON.assPath))
        #expect(FileManager.default.fileExists(atPath: sampleJSON.srtPath))
        #expect(FileManager.default.fileExists(atPath: sampleJSON.presetJSONPath))
        #expect(FileManager.default.fileExists(atPath: sampleJSON.licensePath))

        // qc --max-cps 20 --json
        let qcRes = MLSCLICommandEngine.run(arguments: ["qc", sampleJSON.assPath, "--max-cps", "20", "--json"])
        #expect(qcRes.exitCode == .success)
        let qcReport = try JSONDecoder().decode(MLSCLIQCJSONReport.self, from: Data(qcRes.stdout.utf8))
        #expect(qcReport.cueCount == 12)
        #expect(!qcReport.isClean)
        #expect(qcReport.findings.contains(where: { $0.category == SubtitleQCCategory.readingSpeed.rawValue }))

        // export .ass -> .vtt with --honorifics-enm (preserves .enm.vtt sidecar)
        let exportDir = root.appending(path: "exports", directoryHint: .isDirectory)
        let vttOut = exportDir.appending(path: "episode01.vtt", directoryHint: .notDirectory)
        let vttRes = MLSCLICommandEngine.run(arguments: [
            "export", sampleJSON.assPath, "--format", "vtt", "--output", vttOut.path, "--honorifics-enm", "--json",
        ])
        #expect(vttRes.exitCode == .success)
        let vttReport = try JSONDecoder().decode(MLSCLIExportJSONReport.self, from: Data(vttRes.stdout.utf8))
        #expect(vttReport.exportedFiles.count == 2)
        let enmVTT = exportDir.appending(path: "episode01.enm.vtt", directoryHint: .notDirectory)
        #expect(FileManager.default.fileExists(atPath: vttOut.path))
        #expect(FileManager.default.fileExists(atPath: enmVTT.path))
        let enmVTTContent = try String(contentsOf: enmVTT, encoding: .utf8)
        #expect(enmVTTContent.hasPrefix("WEBVTT"))
        #expect(enmVTTContent.contains("Ren-senpai"))
        #expect(enmVTTContent.contains("Hana-san"))

        // export .ass -> .srt
        let srtOut = exportDir.appending(path: "episode01.srt", directoryHint: .notDirectory)
        let srtRes = MLSCLICommandEngine.run(arguments: [
            "export", sampleJSON.assPath, "--format", "srt", "--output", srtOut.path,
        ])
        #expect(srtRes.exitCode == .success)
        #expect(FileManager.default.fileExists(atPath: srtOut.path))

        // Lock conflict exit code 2 when GUI holds ProjectLockGuard on --project-dir
        let layout = ProjectStorageLayout(baseURL: root.appending(path: "app_support", directoryHint: .isDirectory))
        let lockedProjectID = UUID()
        let guiGuard = try ProjectLockGuard.acquire(projectID: lockedProjectID, layout: layout, owner: .gui)
        defer { guiGuard.release() }

        let conflictOut = exportDir.appending(path: "blocked.srt", directoryHint: .notDirectory)
        let conflictRes = MLSCLICommandEngine.run(arguments: [
            "export", sampleJSON.assPath,
            "--format", "srt",
            "--output", conflictOut.path,
            "--project-dir", layout.project(lockedProjectID).directory.path,
        ])
        #expect(conflictRes.exitCode == .usageOrLockConflict)
        #expect(conflictRes.stderr.contains("locked"))
        #expect(!FileManager.default.fileExists(atPath: conflictOut.path))

        // verify-archive: valid vs tampered
        let archiveURL = root.appending(path: "backup.mlosarchive", directoryHint: .notDirectory)
        let archiveProjectID = UUID()
        let snapshot = ProjectArchiveStateSnapshot(
            job: ArchivedExtractionJob(uid: archiveProjectID, title: "Archive Episode", sourcePath: "/tmp/ep01.mkv", cueCount: 1),
            cues: [ArchivedSubtitleCue(jobUID: archiveProjectID, index: 1, startMs: 1_000, endMs: 3_000, editedText: "Hello!")]
        )
        _ = try ProjectArchiveEngine.createArchive(
            projectID: archiveProjectID,
            projectTitle: "Archive Episode",
            episodeTitle: "Archive Episode",
            appVersion: "1.2.0",
            stateSnapshot: snapshot,
            storageLayout: layout,
            to: archiveURL
        )

        let verifyOK = MLSCLICommandEngine.run(arguments: ["verify-archive", archiveURL.path, "--json"])
        #expect(verifyOK.exitCode == .success)
        let okReport = try JSONDecoder().decode(MLSCLIVerifyArchiveJSONReport.self, from: Data(verifyOK.stdout.utf8))
        #expect(okReport.verified)
        #expect(okReport.cueCount == 1)

        // Tamper one entry inside the ZIP to break SHA-256 manifest digest
        let tamperedURL = root.appending(path: "tampered.mlosarchive", directoryHint: .notDirectory)
        var entries = try SafeZipArchive.read(from: archiveURL)
        if let idx = entries.firstIndex(where: { $0.path == "snapshot/project_state.json" }) {
            var modified = entries[idx].data
            modified.append(0x20)
            entries[idx] = SafeZipEntry(path: entries[idx].path, data: modified, compressionMethod: .deflated)
        }
        try SafeZipArchive.write(entries: entries, to: tamperedURL)

        let verifyBad = MLSCLICommandEngine.run(arguments: ["verify-archive", tamperedURL.path, "--json"])
        #expect(verifyBad.exitCode == .error)
        let badReport = try JSONDecoder().decode(MLSCLIVerifyArchiveJSONReport.self, from: Data(verifyBad.stdout.utf8))
        #expect(!badReport.verified)
    }

    private actor SuspendedClient: SpotlightIndexClient {
        private var writes: [CheckedContinuation<Void, Never>] = []
        private var deletes: [CheckedContinuation<Void, Never>] = []
        private var failures = 0
        private(set) var documents: [SpotlightIndexDocument] = []
        var indexing: Bool { !writes.isEmpty }
        var deleting: Bool { !deletes.isEmpty }

        func index(documents: [SpotlightIndexDocument]) async throws {
            await withCheckedContinuation { writes.append($0) }
            self.documents = documents
        }

        func delete(domainIdentifiers: [String]) async throws {
            guard !documents.isEmpty else { return }
            if failures > 0 {
                failures -= 1
                throw CocoaError(.fileWriteNoPermission)
            }
            await withCheckedContinuation { deletes.append($0) }
            documents.removeAll()
        }

        func releaseIndex(failures: Int) {
            self.failures = failures
            writes.removeLast().resume()
        }

        func releaseDelete() { deletes.removeLast().resume() }
    }

    @Test @MainActor
    func spotlightSaveFailureLeavesOptInDisabled() async throws {
        let root = try makeTempDirectory(prefix: "spotlight-save")
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = MockSpotlightIndexClient()
        let model = try makeTestModel(assetsRoot: root, spotlightClient: fake)
        let job = model.openBundledCC0SampleProject()
        model.beforeModelSave = { throw CocoaError(.fileWriteNoPermission) }
        model.setSpotlightIndexingEnabled(true, for: job.uid)
        await model.waitForSpotlightTasks()
        #expect(!job.isSpotlightIndexingEnabled && fake.snapshot.indexedBatches.isEmpty)
        #expect(model.extractionErrorMessage?.contains("Spotlight preference") == true)
    }

    @Test(arguments: [false, true])
    @MainActor
    func disableDuringIndexThenRetryDeletion(deleteJob: Bool) async throws {
        let root = try makeTempDirectory(prefix: "spotlight-race")
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = SuspendedClient()
        let model = try makeTestModel(assetsRoot: root, spotlightClient: fake)
        let id = model.openBundledCC0SampleProject().uid
        model.setSpotlightIndexingEnabled(true, for: id)
        let deadline = ContinuousClock.now + .seconds(10)
        while !(await fake.indexing), ContinuousClock.now < deadline { await Task.yield() }
        try #require(await fake.indexing)
        model.setSpotlightIndexingEnabled(false, for: id)
        if deleteJob { model.deleteJob(uid: id) }
        let last = model.spotlightGenerations[id]
        #expect(await !fake.deleting)
        await fake.releaseIndex(failures: deleteJob ? 2 : 1)
        if deleteJob {
            await model.waitForSpotlightTasks()
            #expect(model.pendingSpotlightDeletions.contains(id))
            #expect(model.extractionErrorMessage?.contains("Spotlight") == true)
            model.retryPendingSpotlightDeletions()
        }
        while !(await fake.deleting), ContinuousClock.now < deadline { await Task.yield() }
        try #require(await fake.deleting)
        if !deleteJob { #expect(model.spotlightGenerations[id] == last) }
        #expect(model.spotlightTasks[id] != nil)
        #expect(model.pendingSpotlightDeletions.contains(id))
        await fake.releaseDelete()
        await model.waitForSpotlightTasks()
        await model.waitForCacheWrites()
        #expect(await fake.documents.isEmpty)
        #expect(model.spotlightTasks[id] == nil)
        #expect(model.pendingSpotlightDeletions.isEmpty)
    }

    // MARK: - 3. CoreSpotlight Opt-In, Deep Links & Deletion Cleanup

    @Test("SpotlightIndexEngine enforces opt-in, strips ASS tags, and parses deep links")
    func spotlightEngineOptInAndDeepLinkRoundTrip() {
        let projectID = UUID()
        let cueID = UUID()
        let cue = SpotlightCueInput(
            id: cueID,
            index: 1,
            startMs: 1_250,
            endMs: 3_500,
            text: "{\\an8\\i1}Rooftop\\NSignal{\\i0}",
            originalText: "屋上の合図",
            speakerLabel: "Hana"
        )

        // Opt-out returns zero items
        let disabledInput = SpotlightProjectInput(
            projectID: projectID,
            title: "Episode 01",
            presetName: "Rooftop Signal",
            isSpotlightIndexingEnabled: false,
            cues: [cue]
        )
        #expect(SpotlightIndexEngine.buildDocuments(for: disabledInput).isEmpty)

        // Opt-in returns project + cue with clean ASS-stripped text and stable IDs
        let enabledInput = SpotlightProjectInput(
            projectID: projectID,
            title: "Episode 01",
            presetName: "Rooftop Signal",
            isSpotlightIndexingEnabled: true,
            cues: [cue]
        )
        let docs = SpotlightIndexEngine.buildDocuments(for: enabledInput)
        #expect(docs.count == 2)
        let expectedDomain = "mls.project.\(projectID.uuidString.lowercased())"
        #expect(docs.allSatisfy { $0.domainIdentifier == expectedDomain })

        let cueDoc = docs.first(where: { $0.kind == .cue })
        #expect(cueDoc?.uniqueIdentifier == "mls.cue.\(projectID.uuidString.lowercased()).\(cueID.uuidString.lowercased())")
        #expect(cueDoc?.subtitleText.contains("Rooftop Signal") == true)
        #expect(cueDoc?.subtitleText.contains("\\an8") == false)
        #expect(cueDoc?.subtitleText.contains("{") == false)

        // Deep-link round trip (uniqueIdentifier and mls:// URL)
        let parsedID = cueDoc.flatMap { SpotlightDeepLink.parse(uniqueIdentifier: $0.uniqueIdentifier) }
        #expect(parsedID == SpotlightDeepLink(projectID: projectID, cueID: cueID))

        let parsedURL = cueDoc.flatMap { SpotlightDeepLink.parse(url: $0.deepLinkURL) }
        #expect(parsedURL == SpotlightDeepLink(projectID: projectID, cueID: cueID))
    }

    @Test("AppModel Spotlight toggle off and project deletion guarantee domain removal")
    @MainActor
    func appModelSpotlightToggleAndDeleteCleanup() async throws {
        let root = try makeTempDirectory(prefix: "mls-spotlight-app")
        defer { try? FileManager.default.removeItem(at: root) }

        let mockClient = MockSpotlightIndexClient()
        let model = try makeTestModel(assetsRoot: root, spotlightClient: mockClient)

        let job = model.openBundledCC0SampleProject()
        let cues = model.fetchCues(for: job.uid)
        let expectedDomain = SpotlightIndexEngine.domainIdentifier(for: job.uid)

        // Default is strictly opt-in (false)
        #expect(!job.isSpotlightIndexingEnabled)
        #expect(mockClient.snapshot.indexedBatches.isEmpty)

        // Enable Spotlight -> indexes project + 12 cues
        model.setSpotlightIndexingEnabled(true, for: job.uid)
        await model.waitForSpotlightTasks()
        #expect(job.isSpotlightIndexingEnabled)
        #expect(mockClient.snapshot.indexedBatches.count == 1)
        #expect(mockClient.snapshot.indexedBatches[0].count == cues.count + 1)

        // Deep-link activation routes directly to matching job + cue
        let targetCue = try #require(cues.first(where: { $0.index == 7 }))
        let activity = NSUserActivity(activityType: CSSearchableItemActionType)
        activity.userInfo = [
            CSSearchableItemActivityIdentifier: SpotlightDeepLink.cueUniqueIdentifier(projectID: job.uid, cueID: targetCue.uid),
        ]
        #expect(model.handleSpotlightActivity(activity))
        #expect(model.selectedJobUID == job.uid)
        #expect(model.selectedCueUID == targetCue.uid)
        #expect(model.sidebar == .flaggedReview)

        // Toggle Spotlight OFF -> deletes domain and emits zero new index batches
        let deletedBeforeOff = mockClient.snapshot.deletedDomains.count
        model.setSpotlightIndexingEnabled(false, for: job.uid)
        await model.waitForSpotlightTasks()
        #expect(!job.isSpotlightIndexingEnabled)
        #expect(mockClient.snapshot.indexedBatches.count == 1)
        #expect(mockClient.snapshot.deletedDomains.count == deletedBeforeOff + 1)
        #expect(mockClient.snapshot.deletedDomains.last == expectedDomain)

        // Re-enable then delete job -> guarantees domain removal on project deletion
        model.setSpotlightIndexingEnabled(true, for: job.uid)
        await model.waitForSpotlightTasks()
        let deletedBeforeRemove = mockClient.snapshot.deletedDomains.count

        let held = try model.projectStorage.project(job.uid).acquireLock(owner: .cli)
        model.deleteJob(uid: job.uid)
        #expect(model.fetchJob(uid: job.uid) != nil)
        #expect(model.extractionErrorMessage?.contains("locked") == true)
        held.release()
        model.deleteJob(uid: job.uid)
        await model.waitForSpotlightTasks()
        #expect(mockClient.snapshot.deletedDomains.count == deletedBeforeRemove + 1)
        #expect(mockClient.snapshot.deletedDomains.last == expectedDomain)
    }

    // MARK: - 4. Bundled CC0 Sample Project & Non-AI AppIntents

    @Test("Bundled CC0 Sample Project materializes cleanly offline without touching existing projects")
    @MainActor
    func bundledCC0SampleMaterializationOffline() throws {
        let root = try makeTempDirectory(prefix: "mls-sample-app")
        defer { try? FileManager.default.removeItem(at: root) }

        let sample = BundledSampleProjectEngine.makeSampleProject()
        #expect(sample.title == "MLS Sample — Rooftop Signal (CC0)")
        #expect(sample.cues.count == 12)
        #expect(sample.cues.count(where: { $0.isTypeset && $0.zone == .top }) == 2)
        #expect(sample.cues.contains(where: { $0.text.contains("Ren-senpai") }))
        #expect(sample.cues.contains(where: { $0.text.contains("Hana-san") }))
        #expect(sample.cues.contains(where: { $0.isItalic && $0.text.contains("♪") }))
        #expect(sample.translatorNotes.count == 1)
        #expect(sample.preset.characterSheet.characters.count == 2)
        #expect(sample.preset.characterSheet.relationships.count == 2)
        #expect(sample.preset.glossaryEntries.count >= 4)
        #expect(sample.preset.assStyleOptions.assFontName == "Helvetica Neue")
        #expect(BundledSampleProjectEngine.cc0NoticeText.contains("CC0 1.0 Universal"))

        // Verify intentional QC cue triggers SubtitleQCLinter immediately
        let qcReport = SubtitleQCLinter.lint(
            cues: sample.cues.map {
                SubtitleQCCueInput(
                    id: $0.id,
                    index: $0.index,
                    startMs: $0.startMs,
                    endMs: $0.endMs,
                    zone: $0.zone,
                    text: $0.text,
                    isTypeset: $0.isTypeset
                )
            }
        )
        #expect(!qcReport.isClean)
        #expect(qcReport.fixableIssueCount >= 1)

        // Materialize in AppModel while an existing user project is present
        let model = try makeTestModel(assetsRoot: root, spotlightClient: NoOpSpotlightIndexClient())
        let existingJob = ExtractionJob(title: "Existing User Episode", sourcePath: "/tmp/user_ep.mkv")
        model.container.mainContext.insert(existingJob)
        try model.container.mainContext.save()

        let created = model.openBundledCC0SampleProject()
        #expect(created.title == BundledSampleProjectEngine.sampleTitle)
        #expect(model.fetchJob(uid: existingJob.uid)?.title == "Existing User Episode")
        #expect(model.fetchCues(for: created.uid).count == 12)
        #expect(model.translatorNotesByProject[created.uid]?.count == 1)
    }

    @Test("Non-AI AppIntents execute deterministically offline")
    @MainActor
    func nonAIAppIntentsExecuteOffline() async throws {
        let root = try makeTempDirectory(prefix: "mls-intents-test")
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. CreateCC0SampleBundleIntent
        let sampleDir = root.appending(path: "intent_sample", directoryHint: .isDirectory)
        let createIntent = CreateCC0SampleBundleIntent(outputFolderPath: sampleDir.path)
        let createResult = try await createIntent.perform()
        #expect(createResult.value?.contains("12 cues") == true)

        let assURL = sampleDir.appending(path: "\(BundledSampleProjectEngine.sampleStem).ass", directoryHint: .notDirectory)
        #expect(FileManager.default.fileExists(atPath: assURL.path))

        // 2. RunSubtitleQCLintIntent
        let qcIntent = RunSubtitleQCLintIntent(subtitleFile: IntentFile(fileURL: assURL), maxCPS: 20.0)
        let qcResult = try await qcIntent.perform()
        #expect(qcResult.value?.contains("12 cues") == true)

        // 3. ConvertSubtitleFormatIntent (preserving .enm.vtt sidecar)
        let vttURL = root.appending(path: "converted.vtt", directoryHint: .notDirectory)
        let convertIntent = ConvertSubtitleFormatIntent(
            subtitleFile: IntentFile(fileURL: assURL),
            format: .vtt,
            outputPath: vttURL.path,
            includeHonorificsENM: true
        )
        let convertResult = try await convertIntent.perform()
        #expect(convertResult.value?.contains(".enm.vtt") == true)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "converted.enm.vtt").path))

        // 4. VerifyProjectArchiveIntent
        let layout = ProjectStorageLayout(baseURL: root.appending(path: "store", directoryHint: .isDirectory))
        let archiveURL = root.appending(path: "intent_check.mlosarchive", directoryHint: .notDirectory)
        let projectID = UUID()
        _ = try ProjectArchiveEngine.createArchive(
            projectID: projectID,
            projectTitle: "Intent Archive",
            episodeTitle: "Intent Archive",
            appVersion: "1.2.0",
            stateSnapshot: ProjectArchiveStateSnapshot(
                job: ArchivedExtractionJob(uid: projectID, title: "Intent Archive", sourcePath: "/tmp/a.mkv", cueCount: 1),
                cues: [ArchivedSubtitleCue(jobUID: projectID, index: 1, startMs: 0, endMs: 1_500, editedText: "Line one")]
            ),
            storageLayout: layout,
            to: archiveURL
        )

        let verifyIntent = VerifyProjectArchiveIntent(archiveFile: IntentFile(fileURL: archiveURL))
        let verifyResult = try await verifyIntent.perform()
        #expect(verifyResult.value?.contains("Verified intent_check.mlosarchive") == true)
        #expect(verifyResult.value?.contains("1 cues") == true)
    }
    @Test("A2-02 CLI and Shortcuts protect the entire output set before creating the first file")
    func exportAliases() throws {
        let root = try makeTempDirectory(prefix: "aliases")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let source = root.appending(path: "a.enm.srt")
        let bytes = Data("1\n00:00:01,000 --> 00:00:03,000\nHello, Haru-kun!\n\n".utf8)
        try bytes.write(to: source)
        let link = root.appending(path: "hard.srt"), sym = root.appending(path: "sym.srt")
        try fm.linkItem(at: source, to: link)
        try fm.createSymbolicLink(at: sym, withDestinationURL: source)
        for url in [source, link, sym] {
            let result = MLSCLICommandEngine.run(arguments: ["export", source.path, "--format", "srt", "--output", url.path])
            #expect(result.exitCode == .error)
            #expect(try Data(contentsOf: source) == bytes)
        }
        try fm.removeItem(at: link)
        let primary = root.appending(path: "a.srt")
        #expect(throws: SubtitleExportError.self) {
            _ = try MLSCLICommandEngine.exportSubtitleFile(from: source, format: .srt, to: primary, honorificsENM: true)
        }
        #expect(!fm.fileExists(atPath: primary.path))
        #expect(try Data(contentsOf: source) == bytes)
    }

    @Test("A2-38 sample creation is exclusive, including a late filename collision")
    func sampleCollisions() throws {
        let root = try makeTempDirectory(prefix: "samples")
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try BundledSampleProjectEngine.writeSampleBundle(to: root)
        let edited = URL(fileURLWithPath: bundle.assPath)
        try Data("custom".utf8).write(to: edited)
        func snapshot() throws -> [String: Data] {
            try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: root.path).map {
                ($0, try Data(contentsOf: root.appending(path: $0)))
            })
        }
        for round in 0...1 {
            if round == 1 {
                for path in [bundle.assPath, bundle.srtPath, bundle.presetJSONPath] { try FileManager.default.removeItem(atPath: path) }
            }
            let before = try snapshot()
            #expect(throws: SubtitleExportError.self) { _ = try BundledSampleProjectEngine.writeSampleBundle(to: root) }
            #expect(try snapshot() == before)
        }
    }

    @Test("A2-41 in-memory and URL QC share custom CPS and byte limits")
    func intentQC() throws {
        let root = try makeTempDirectory(prefix: "qc")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "qc.srt")
        let data = Data("1\n00:00:01,000 --> 00:00:02,000\n123456789012345\n\n".utf8)
        try data.write(to: url)
        for limit in [10.0, 22.0] {
            let file = try RunSubtitleQCLintIntent.runLint(fileURL: url, data: Data(), filename: "qc.srt", maxCPS: limit)
            let memory = try RunSubtitleQCLintIntent.runLint(fileURL: nil, data: data, filename: "qc.srt", maxCPS: limit)
            #expect(file == memory)
            #expect(memory.contains("Fast reading speed") == (limit == 10))
        }
        let huge = Data(count: 16 * 1024 * 1024 + 1)
        try huge.write(to: url)
        for input in [nil, url] {
            #expect(throws: CocoaError.self) {
                _ = try RunSubtitleQCLintIntent.runLint(fileURL: input, data: huge, filename: "qc.srt")
            }
        }
    }

}

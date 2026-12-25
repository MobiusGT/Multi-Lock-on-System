import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@Suite("19v 3-Layer Onboarding App & TipKit Integration")
struct Milestone19vAppTests {
    @MainActor
    private func makeTestModel(root: URL) throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return AppModel(
            container: container,
            audioOutputEnabled: false,
            assetsRootOverride: root,
            spotlightClient: NoOpSpotlightIndexClient()
        )
    }

    private func makeTempDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Layer 1: Welcome Visibility, Skip & Replay Persistence

    @Test("OnboardingController shows Welcome only when empty, respects Skip across launches, and supports Replay + Reset")
    @MainActor
    func welcomeFirstLaunchSkipReplayAndReset() async throws {
        let suiteName = "mls.test.onboarding.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 1. Fresh install with 0 projects -> shows Welcome on interactive launch.
        let fresh = OnboardingController(defaults: defaults)
        #expect(!fresh.isWelcomeSheetPresented)
        fresh.evaluateFirstLaunchIfNeeded(existingProjectCount: 0, isAutomatedOrHeadlessRun: false)
        #expect(fresh.isWelcomeSheetPresented)

        // 2. Skip dismisses immediately and persists so relaunch never nags.
        fresh.dismissWelcome()
        #expect(!fresh.isWelcomeSheetPresented)
        #expect(fresh.hasDismissedWelcome)

        let relaunched = OnboardingController(defaults: defaults)
        #expect(relaunched.hasDismissedWelcome)
        relaunched.evaluateFirstLaunchIfNeeded(existingProjectCount: 0, isAutomatedOrHeadlessRun: false)
        #expect(!relaunched.isWelcomeSheetPresented)

        // 3. Replay Welcome works anytime regardless of prior dismissal.
        relaunched.presentWelcome()
        #expect(relaunched.isWelcomeSheetPresented)
        relaunched.dismissWelcome()

        // 4. Reset clears dismissal state safely without touching TipKit datastore in tests.
        let didTouchLiveTipKit = await relaunched.resetOnboardingAndTips()
        #expect(!didTouchLiveTipKit)
        #expect(!relaunched.hasDismissedWelcome)
        #expect(!relaunched.didLoadSampleEpisode)
        #expect(relaunched.statusNotice != nil)

        // 5. Existing users (>= 1 project) are never blocked on launch even when undismissed.
        let existingUser = OnboardingController(defaults: defaults)
        existingUser.evaluateFirstLaunchIfNeeded(existingProjectCount: 2, isAutomatedOrHeadlessRun: false)
        #expect(!existingUser.isWelcomeSheetPresented)
    }

    // MARK: - Layer 1: Idempotent Rooftop Signal Sample Creation

    @Test("openOnboardingSampleEpisode is idempotent, preserves existing projects, and loads Song Block + MOSS tags")
    @MainActor
    func idempotentSampleEpisodeCreation() async throws {
        let root = try makeTempDir(prefix: "mls-19v-sample")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try makeTestModel(root: root)
        defer { Task { @MainActor in await model.teardownAllPlaybackControllers() } }

        // Seed an unrelated user project first to prove onboarding never overwrites or duplicates it.
        let userJob = ExtractionJob(title: "My Existing Episode", sourcePath: "/tmp/existing.mkv")
        model.container.mainContext.insert(userJob)
        try model.container.mainContext.save()

        // Existing project -> interactive first-launch check stays silent.
        model.evaluateOnboardingOnLaunch(isAutomatedOrHeadlessRun: false)
        #expect(!model.onboarding.isWelcomeSheetPresented)

        // First call creates Rooftop Signal with cues, preset, translator notes, and Song Block.
        let first = model.openOnboardingSampleEpisode(navigateToWorkspace: true)
        #expect(first.uid == OnboardingSampleProjectFactory.sampleProjectID)
        #expect(first.title == "Rooftop Signal")
        #expect(model.sidebar == .sttCompare)
        #expect(model.fetchJobs().count == 2)
        #expect(model.fetchJob(uid: userJob.uid)?.title == "My Existing Episode")
        #expect(model.fetchCues(for: first.uid).count == 12)
        #expect(model.hasMOSSSpeakers(for: first.uid))
        #expect(model.discoverMOSSSpeakers(for: first.uid).map(\.canonicalTag) == ["[S01]", "[S02]"])
        #expect(model.karaokeSongs(of: first.uid).count == 1)
        #expect(model.karaokeJobUID == first.uid)
        #expect(model.karaokeMediaJobs().contains { $0.uid == first.uid })
        #expect(model.onboarding.didLoadSampleEpisode)
        #expect(model.onboarding.hasDismissedWelcome)

        // Second call reuses the exact same job without duplicating job, cues, preset, or Song Block.
        let presetCountBefore = model.fetchPresets().count
        let second = model.openOnboardingSampleEpisode(navigateToWorkspace: false)
        #expect(second.uid == first.uid)
        #expect(model.fetchJobs().count == 2)
        #expect(model.fetchCues(for: second.uid).count == 12)
        #expect(model.fetchPresets().count == presetCountBefore)
        #expect(model.karaokeSongs(of: second.uid).count == 1)

        await model.teardownAllPlaybackControllers()
    }

    // MARK: - Layer 2: Field Guide Quick Jumps & Command Palette Dispatch

    @Test("MLS Field Guide quick jumps and Command Palette onboarding actions route cleanly")
    @MainActor
    func fieldGuideQuickJumpsAndPaletteDispatch() async throws {
        let root = try makeTempDir(prefix: "mls-19v-guide")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try makeTestModel(root: root)

        // Command Palette opens Welcome and Field Guide cleanly.
        #expect(model.executePaletteCommand(.onboardingWelcome))
        #expect(model.onboarding.isWelcomeSheetPresented)
        #expect(model.hasPresentedCommandSheet)
        model.onboarding.dismissWelcome()

        #expect(model.executePaletteCommand(.mlsFieldGuide))
        #expect(model.onboarding.isFieldGuidePresented)
        #expect(model.hasPresentedCommandSheet)

        // Settings quick jump switches tab and triggers openSettings callback.
        var openedSettings = false
        #expect(model.performFieldGuideAction(.openSettings(.dependencies)) { openedSettings = true })
        #expect(!model.onboarding.isFieldGuidePresented)
        #expect(model.settingsTab == .dependencies)
        #expect(openedSettings)

        // Workspace quick jump switches sidebar cleanly.
        model.openMLSFieldGuide(chapter: .karaokeStudio)
        #expect(model.onboarding.fieldGuideChapter == .karaokeStudio)
        #expect(model.performFieldGuideAction(.openWorkspace(.karaoke)))
        #expect(model.sidebar == .karaoke)

        // Export quick jump refuses cleanly when no episode is loaded yet.
        #expect(!model.performFieldGuideAction(.openExportSheet))
        #expect(model.workspaceSheet == nil)

        // Try Sample Episode quick jump loads Rooftop Signal, enabling Export quick jump afterward.
        #expect(model.performFieldGuideAction(.trySampleEpisode))
        #expect(model.fetchJob(uid: OnboardingSampleProjectFactory.sampleProjectID) != nil)
        #expect(model.performFieldGuideAction(.openExportSheet))
        #expect(model.workspaceSheet?.id == .export)
        model.workspaceSheet = nil

        // Keyboard Shortcuts HUD quick jump opens the shortcuts sheet.
        #expect(model.performFieldGuideAction(.openKeyboardShortcutsHUD))
        #expect(model.showKeyboardShortcuts)
        model.showKeyboardShortcuts = false

        await model.teardownAllPlaybackControllers()
    }

    // MARK: - Layer 3: TipKit Safe Test Guard & Registry

    @Test("TipKit runtime safely guards headless test processes and registers 6 unique contextual tips")
    @MainActor
    func tipKitSafetyGuardAndRegistry() async {
        // Inside swift test, TipKit must stay disabled and never pollute the real datastore.
        #expect(!OnboardingTipRuntime.isSafeEnvironmentForTipKit())
        OnboardingTipRuntime.configureAtLaunch()
        #expect(!OnboardingTipRuntime.isConfigured)

        let resetExecutedLive = await OnboardingTipRuntime.resetDatastoreSafely()
        #expect(!resetExecutedLive)

        // Clean interactive launch environment is recognized as safe for TipKit.
        #expect(OnboardingTipRuntime.isSafeEnvironmentForTipKit(
            environment: [:],
            arguments: ["/Applications/Multi Lock-on System.app/Contents/MacOS/MultiLockOnSystem"],
            processName: "MultiLockOnSystem",
            isTestBundleLoaded: false
        ))
        #expect(!OnboardingTipRuntime.isSafeEnvironmentForTipKit(
            environment: ["MLS_DISABLE_TIPKIT": "1"],
            arguments: ["MultiLockOnSystem"],
            processName: "MultiLockOnSystem",
            isTestBundleLoaded: false
        ))

        // Exactly 6 distinct contextual tips registered.
        #expect(OnboardingTips.allTips.count == 6)
        let tipIDs = OnboardingTips.allTips.map(\.id)
        #expect(Set(tipIDs).count == 6)
        #expect(tipIDs.allSatisfy { !$0.isEmpty })
    }
}

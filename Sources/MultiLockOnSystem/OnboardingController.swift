import Foundation
import MultiLockOnSystemKit
import Observation

/// Focused `@Observable` controller for MLS's 3-layer skippable & replayable onboarding (`19v` / `S-138`):
/// - Layer 1: Welcome Sheet first-launch visibility & replay state
/// - Layer 2: Interactive MLS Field Guide sheet state & chapter routing
/// - Layer 3: Safe Apple `TipKit` reset coordination
@MainActor
@Observable
final class OnboardingController {
    static let welcomeDismissedKey = "onboarding.v1.welcomeDismissed"
    static let didLoadSampleKey = "onboarding.v1.didLoadSample"

    @ObservationIgnored private let defaults: UserDefaults?

    private(set) var hasDismissedWelcome: Bool {
        didSet {
            defaults?.set(hasDismissedWelcome, forKey: Self.welcomeDismissedKey)
        }
    }

    private(set) var didLoadSampleEpisode: Bool {
        didSet {
            defaults?.set(didLoadSampleEpisode, forKey: Self.didLoadSampleKey)
        }
    }

    private(set) var didEvaluateFirstLaunch: Bool = false

    var isWelcomeSheetPresented: Bool = false
    var isFieldGuidePresented: Bool = false
    var fieldGuideChapter: OnboardingFieldGuideChapterID = .quickStartAndModels
    var statusNotice: String? = nil

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        self.hasDismissedWelcome = defaults?.bool(forKey: Self.welcomeDismissedKey) ?? false
        self.didLoadSampleEpisode = defaults?.bool(forKey: Self.didLoadSampleKey) ?? false
    }

    /// Evaluates first-launch welcome visibility once per session. Existing users (any existing
    /// project, Show Preset or saved comparison, or a library that was just recovered), users who previously skipped/completed welcome, and headless/automated runs are
    /// never interrupted.
    func evaluateFirstLaunchIfNeeded(
        existingProjectCount: Int,
        existingPresetCount: Int = 0,
        hasSavedComparisons: @autoclosure () -> Bool = false,
        didRecoverLibrary: Bool = false,
        isAutomatedOrHeadlessRun: Bool = OnboardingLaunchPolicy.isAutomatedOrHeadlessProcess()
    ) {
        guard !didEvaluateFirstLaunch else { return }
        didEvaluateFirstLaunch = true
        if OnboardingLaunchPolicy.shouldPresentWelcomeOnLaunch(
            existingProjectCount: existingProjectCount,
            existingPresetCount: existingPresetCount,
            hasSavedComparisons: hasSavedComparisons(),
            didRecoverLibrary: didRecoverLibrary,
            hasDismissedWelcome: hasDismissedWelcome,
            isAutomatedOrHeadlessRun: isAutomatedOrHeadlessRun
        ) {
            isWelcomeSheetPresented = true
        }
    }

    /// Immediately dismisses the Welcome Sheet and persists dismissal so MLS never nags on relaunch.
    func dismissWelcome() {
        hasDismissedWelcome = true
        isWelcomeSheetPresented = false
    }

    /// Records that the user opened the *Rooftop Signal* sample episode and closes Welcome.
    func markSampleLoaded() {
        didLoadSampleEpisode = true
        hasDismissedWelcome = true
        isWelcomeSheetPresented = false
    }

    /// Replays the Welcome Sheet on demand from **Help** or the **Command Palette**.
    func presentWelcome() {
        isFieldGuidePresented = false
        isWelcomeSheetPresented = true
    }

    /// Opens **Help ▸ MLS Field Guide**, optionally selecting a specific chapter.
    func openFieldGuide(chapter: OnboardingFieldGuideChapterID? = nil) {
        // Going on to the Field Guide is an answer to Welcome, so the next launch does not ask again.
        if isWelcomeSheetPresented { hasDismissedWelcome = true }
        isWelcomeSheetPresented = false
        if let chapter {
            fieldGuideChapter = chapter
        }
        isFieldGuidePresented = true
    }

    func closeFieldGuide() {
        isFieldGuidePresented = false
    }

    func dismissStatusNotice() {
        statusNotice = nil
    }

    /// Resets onboarding dismissal flags and resets contextual `TipKit` hints safely.
    /// Returns `true` when the live TipKit datastore/eligibility was reset, or `false` when
    /// running in a headless/test environment where TipKit is safely bypassed.
    @discardableResult
    func resetOnboardingAndTips(isSafeForTipKit: Bool? = nil) async -> Bool {
        hasDismissedWelcome = false
        didLoadSampleEpisode = false
        didEvaluateFirstLaunch = false
        let tipKitReset = await OnboardingTipRuntime.resetDatastoreSafely(
            defaults: defaults,
            isSafe: isSafeForTipKit
        )
        statusNotice = "Onboarding tips and Welcome state have been reset."
        return tipKitReset
    }
}

import Foundation
import MultiLockOnSystemKit
import SwiftUI
import TipKit

// MARK: - 19v Layer 3 Contextual Apple TipKit Hints

/// Safe TipKit lifecycle guard ensuring headless `swift test`, `--selftest`, `APP_SNAPSHOT`,
/// and `APP_STORE` runs never crash or pollute the user's real TipKit datastore.
@MainActor
enum OnboardingTipRuntime {
    static let pendingDatastoreResetKey = "onboarding.v1.pendingTipDatastoreReset"

    private(set) static var isConfigured = false

    /// Returns `true` only during normal interactive app launches.
    static func isSafeEnvironmentForTipKit(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = CommandLine.arguments,
        processName: String = ProcessInfo.processInfo.processName,
        isTestBundleLoaded: Bool = NSClassFromString("XCTestCase") != nil
    ) -> Bool {
        if environment["MLS_DISABLE_TIPKIT"] == "1" {
            return false
        }
        return !OnboardingLaunchPolicy.isAutomatedOrHeadlessProcess(
            environment: environment,
            arguments: arguments,
            processName: processName,
            isTestBundleLoaded: isTestBundleLoaded
        )
    }

    /// Configures `Tips` once at app startup when running interactively.
    static func configureAtLaunch(
        defaults: UserDefaults? = Store.isOverridden ? nil : .standard,
        isSafe: Bool? = nil
    ) {
        guard isSafe ?? isSafeEnvironmentForTipKit() else { return }
        guard !isConfigured else { return }
        if defaults?.bool(forKey: pendingDatastoreResetKey) == true {
            defaults?.set(false, forKey: pendingDatastoreResetKey)
            try? Tips.resetDatastore()
        }
        try? Tips.configure([
            .displayFrequency(.immediate),
            .datastoreLocation(.applicationDefault),
        ])
        isConfigured = true
    }

    /// Resets every registered tip's eligibility immediately and resets the TipKit datastore safely.
    /// Returns `false` without touching TipKit when invoked in a headless/test environment.
    @discardableResult
    static func resetDatastoreSafely(
        defaults: UserDefaults? = Store.isOverridden ? nil : .standard,
        isSafe: Bool? = nil
    ) async -> Bool {
        guard isSafe ?? isSafeEnvironmentForTipKit() else { return false }

        for tip in OnboardingTips.allTips {
            await tip.resetEligibility()
        }

        do {
            try Tips.resetDatastore()
            try Tips.configure([
                .displayFrequency(.immediate),
                .datastoreLocation(.applicationDefault),
            ])
            isConfigured = true
        } catch {
            // TipKit only allows `resetDatastore()` before `configure(...)` in some sessions;
            // individual `resetEligibility()` above already re-arms every tip live, and setting
            // this flag also runs a clean full datastore wipe before `configure(...)` on next launch.
            defaults?.set(true, forKey: pendingDatastoreResetKey)
        }
        return true
    }
}

/// Registry of all 6 contextual onboarding tips so Help reset and tests enumerate one source of truth.
nonisolated enum OnboardingTips {
    static let openGuideActionID = "mls.onboarding.open-field-guide"

    static let capturePipelineStepper = CapturePipelineStepperTip()
    static let mossSpeakerMapping = MOSSSpeakerMappingTip()
    static let karaokeTapTiming = KaraokeTapTimingTip()
    static let karaokeKanjiTimer = KaraokeKanjiTimerTip()
    static let karaokeCustomIcon = KaraokeCustomIconTip()
    static let preExportQCGate = PreExportQCGateTip()

    static let allTips: [any Tip] = [
        capturePipelineStepper,
        mossSpeakerMapping,
        karaokeTapTiming,
        karaokeKanjiTimer,
        karaokeCustomIcon,
        preExportQCGate,
    ]
}

// MARK: - Tip Definitions (6 High-Value Discovery Points)

nonisolated struct CapturePipelineStepperTip: Tip {
    var id: String { "mls.tip.capture.pipeline-stepper" }

    var title: Text {
        Text("Track Stages 1 → 3.5 & Pause Cleanly")
    }

    var message: Text? {
        Text("Watch live EWMA ETA across every stage. Click Pause After Stage to checkpoint the active stage and Resume later without repeating finished work.")
    }

    var image: Image? {
        Image(systemName: "pause.circle")
    }

    var actions: [Action] {
        Action(id: OnboardingTips.openGuideActionID, title: "Open Field Guide")
    }

    var options: [any TipOption] {
        MaxDisplayCount(3)
    }
}

nonisolated struct MOSSSpeakerMappingTip: Tip {
    var id: String { "mls.tip.review.moss-speaker-mapping" }

    var title: Text {
        Text("Map [S01] / [S02] Speakers in One Step")
    }

    var message: Text? {
        Text("Link diarized [Sxx] tags to Character Sheet profiles across unlocked cues and Song Block vocalists in one atomic ⌘Z step. Raw tags stay preserved for re-mapping.")
    }

    var image: Image? {
        Image(systemName: "person.wave.2")
    }

    var actions: [Action] {
        Action(id: OnboardingTips.openGuideActionID, title: "Open Field Guide")
    }

    var options: [any TipOption] {
        MaxDisplayCount(3)
    }
}

nonisolated struct KaraokeTapTimingTip: Tip {
    var id: String { "mls.tip.karaoke.tap-timing" }

    var title: Text {
        Text("Tap Timing, Beats & Pitch Curves")
    }

    var message: Text? {
        Text("Press T and hold Space while each syllable is sung (half speed keeps vocal pitch). Toggle Beats for BPM snapping and Pitch over the Spectrogram.")
    }

    var image: Image? {
        Image(systemName: "metronome")
    }

    var actions: [Action] {
        Action(id: OnboardingTips.openGuideActionID, title: "Open Field Guide")
    }

    var options: [any TipOption] {
        MaxDisplayCount(3)
    }
}

nonisolated struct KaraokeKanjiTimerTip: Tip {
    var id: String { "mls.tip.karaoke.kanji-timer" }

    var title: Text {
        Text("Sync Kanji & Furigana with Kanji Timer")
    }

    var message: Text? {
        Text("Click the Kanji Timer button beside any timed Romaji line to link syllables to kanji with ←/→ and Return, emitting Aegisub #, !, and < furigana markup.")
    }

    var image: Image? {
        Image(systemName: "textformat.superscript")
    }

    var actions: [Action] {
        Action(id: OnboardingTips.openGuideActionID, title: "Open Field Guide")
    }

    var options: [any TipOption] {
        MaxDisplayCount(3)
    }
}

nonisolated struct KaraokeCustomIconTip: Tip {
    var id: String { "mls.tip.karaoke.custom-icon-importer" }

    var title: Text {
        Text("Turn Artwork into ASS Vector Icons")
    }

    var message: Text? {
        Text("Click Import… or drop a PNG, WebP, JPEG, or SVG file to trace Smooth Shapes or Pixel Sprites (up to 12 colors) saved locally under My Icons.")
    }

    var image: Image? {
        Image(systemName: "sparkles.square.filled.on.square")
    }

    var actions: [Action] {
        Action(id: OnboardingTips.openGuideActionID, title: "Open Field Guide")
    }

    var options: [any TipOption] {
        MaxDisplayCount(3)
    }
}

nonisolated struct PreExportQCGateTip: Tip {
    var id: String { "mls.tip.export.pre-export-qc-gate" }

    var title: Text {
        Text("Pre-Export & Karaoke QC Gate")
    }

    var message: Text? {
        Text("Checks how many events each karaoke line has, \\blur ≤ 10, strict font attachments, and unresolved [Sxx] speaker tags before writing files. Warnings never block export.")
    }

    var image: Image? {
        Image(systemName: "checkmark.shield")
    }

    var actions: [Action] {
        Action(id: OnboardingTips.openGuideActionID, title: "Open Field Guide")
    }

    var options: [any TipOption] {
        MaxDisplayCount(3)
    }
}

// MARK: - Safe Inline Tip Renderer

/// Renders an inline Apple `TipView` only when TipKit has been configured for an interactive
/// launch, collapsing cleanly to zero layout cost during headless tests and snapshot runs.
struct OnboardingInlineTipView: View {
    @Environment(AppModel.self) private var model: AppModel?
    let tip: any Tip
    let guideChapter: OnboardingFieldGuideChapterID

    var body: some View {
        if OnboardingTipRuntime.isConfigured {
            TipView(tip) { action in
                if action.id == OnboardingTips.openGuideActionID {
                    model?.openMLSFieldGuide(chapter: guideChapter)
                }
            }
        }
    }
}

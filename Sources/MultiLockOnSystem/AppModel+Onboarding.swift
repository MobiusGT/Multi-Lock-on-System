import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

// MARK: - 19v 3-Layer Skippable & Replayable Onboarding Wiring

extension AppModel {
    /// Evaluates Layer 1 Welcome visibility once at startup. Never interrupts users who already
    /// have projects, Show Presets or comparisons, whose library was just recovered, users who dismissed welcome, or automated/test launches.
    func evaluateOnboardingOnLaunch(
        isAutomatedOrHeadlessRun: Bool = OnboardingLaunchPolicy.isAutomatedOrHeadlessProcess()
    ) {
        onboarding.evaluateFirstLaunchIfNeeded(
            existingProjectCount: fetchJobs().count,
            existingPresetCount: fetchPresets().count,
            hasSavedComparisons: subCompareSessionStore.hasSessions,
            didRecoverLibrary: swiftDataRecoveryOutcome != nil,
            isAutomatedOrHeadlessRun: isAutomatedOrHeadlessRun
        )
    }

    /// Replays the Layer 1 Welcome Sheet on demand from **Help** or the **Command Palette**.
    func openOnboardingWelcome() {
        isCommandPalettePresented = false
        onboarding.presentWelcome()
    }

    /// Opens Layer 2 **Help ▸ MLS Field Guide**, optionally jumping straight to `chapter`.
    func openMLSFieldGuide(chapter: OnboardingFieldGuideChapterID? = nil) {
        isCommandPalettePresented = false
        onboarding.openFieldGuide(chapter: chapter)
    }

    /// Resets onboarding dismissal flags and contextual TipKit hints safely.
    @discardableResult
    func resetOnboardingAndTips(isSafeForTipKit: Bool? = nil) async -> Bool {
        await onboarding.resetOnboardingAndTips(isSafeForTipKit: isSafeForTipKit)
    }

    /// Materializes or re-selects the 100% original CC0 *Rooftop Signal* onboarding sample episode
    /// idempotently without duplicating an existing sample or touching any existing user projects.
    @discardableResult
    func openOnboardingSampleEpisode(navigateToWorkspace: Bool = true) -> ExtractionJob {
        let sample = OnboardingSampleProjectFactory.makeSampleEpisode()

        if let existing = fetchJob(uid: sample.projectID) {
            installOnboardingSampleKaraoke(sample, for: existing)
            let existingCues = fetchCues(for: existing.uid)
            selectedJobUID = existing.uid
            selectedCueUID = existingCues.first(where: { !$0.isVerified })?.uid ?? existingCues.first?.uid
            onboarding.markSampleLoaded()
            if navigateToWorkspace {
                sidebar = .sttCompare
            }
            syncMenuState()
            return existing
        }

        let preset: ShowPreset
        if let existingPreset = fetchPresets().first(where: { $0.uid == sample.presetID || $0.name == sample.preset.name }) {
            preset = existingPreset
        } else {
            let created = ShowPreset(
                uid: sample.presetID,
                name: sample.preset.name,
                sourceLanguage: sample.preset.sourceLanguage,
                hasTopZone: sample.preset.hasTopZone,
                assStyleOptions: sample.preset.assStyleOptions,
                glossaryEntries: sample.preset.glossaryEntries
            )
            created.honorificsPolicy = sample.preset.honorificsPolicy
            created.characterSheet = sample.preset.characterSheet
            created.assStyleProfile = sample.preset.assStyleProfile
            created.staffCredits = sample.preset.staffCredits
            container.mainContext.insert(created)
            preset = created
        }

        let nextOrder = (fetchJobs().map(\.queueOrder).max() ?? -1) + 1
        let job = ExtractionJob(
            uid: sample.projectID,
            title: sample.title,
            sourcePath: "",
            status: .completed,
            selectedAudioTrackIndex: 0,
            selectedAudioTrackLabel: "Offline CC0 Sample (No Video Required)",
            presetUID: preset.uid,
            presetName: preset.name,
            cueCount: sample.cues.count,
            flaggedCount: sample.flaggedCueCount,
            durationSeconds: sample.durationSeconds,
            videoCodec: "offline",
            videoWidth: sample.videoWidth,
            videoHeight: sample.videoHeight,
            frameRate: sample.frameRate
        )
        job.queueOrder = nextOrder
        job.activeStageSummary = "Rooftop Signal Sample Ready (Offline)"
        job.isSpotlightIndexingEnabled = false
        container.mainContext.insert(job)

        for spec in sample.cues {
            let cue = SubtitleCue(
                uid: spec.id,
                jobUID: sample.projectID,
                index: spec.index,
                startMs: spec.startMs,
                endMs: spec.endMs,
                zoneRaw: spec.zone.rawValue,
                engineAText: spec.engineAText,
                engineBText: spec.engineBText,
                editedText: spec.text,
                isItalic: spec.isItalic,
                isVerified: spec.isVerified,
                flagReasons: spec.flagReasons,
                sttOriginal: spec.sttOriginal,
                sttRomanized: spec.sttRomanized,
                sttEnglish: spec.sttEnglish,
                qaNote: spec.qaNote
            )
            cue.sttSpeakerLabel = spec.speakerLabel
            cue.sttRawSpeakerTag = spec.rawSpeakerTag
            cue.isTypeset = spec.isTypeset
            cue.typesetCategory = spec.typesetCategory
            container.mainContext.insert(cue)
        }

        try? container.mainContext.save()

        let notes = sample.translatorNotes
        let notesStore = TranslatorNotesStore.forJob(sample.projectID, rootDirectory: presetAssetsRootDirectory)
        translatorNotesByProject[sample.projectID] = notes
        translatorNotesRevision &+= 1
        enqueueCacheWrite { _ in
            try? notesStore.save(notes)
        }

        installOnboardingSampleKaraoke(sample, for: job)

        selectedJobUID = job.uid
        selectedCueUID = sample.cues.first(where: { !$0.isVerified })?.id ?? sample.cues.first?.id
        onboarding.markSampleLoaded()
        if navigateToWorkspace {
            sidebar = .sttCompare
        }
        invalidateExportContext()
        syncMenuState()
        return job
    }

    /// Installs the sample song once. A sample that was opened before keeps what the user made of it.
    private func installOnboardingSampleKaraoke(_ sample: OnboardingSampleEpisode, for job: ExtractionJob) {
        // A change of a moment ago can still be on its way to the disk.
        sessionFiles.sync {}
        guard zgmfxStore.loadKaraokeState(jobUID: job.uid) == nil else { return }
        let alreadyHasSongs = !karaokeSongs(of: job.uid).isEmpty
        if !alreadyHasSongs {
            subReviewTools.songs.install([sample.songBlock], for: job.uid)
        }
        // Make Rooftop Signal immediately previewable in Karaoke Studio without overwriting an
        // unrelated active video karaoke session unless none is loaded or this job is selected.
        // A video or lyrics without an episode are work of the user as well.
        let isWorkspaceEmpty = karaokeJobUID == nil && karaokeVideoURL == nil && karaokeLyricsText.isEmpty && karaokeDocument == nil
            && karaokeSongs(of: KaraokeSongShelf.looseEpisode).isEmpty
        if isWorkspaceEmpty || karaokeJobUID == job.uid {
            karaokeJobUID = job.uid
            karaokeVideoURL = nil
            karaokeMediaTitle = job.title
            karaokeVideoWidth = job.videoWidth
            karaokeVideoHeight = job.videoHeight
            karaokeChapters = [
                MediaChapter(id: 0, title: sample.songBlock.name, startMs: sample.songBlock.startMs, endMs: sample.songBlock.endMs, kind: .opening),
            ]
            applyKaraokeState(sample.karaokeState)
        }
        let store = zgmfxStore
        let state = sample.karaokeState
        let jobUID = job.uid
        if Store.isOverridden {
            try? store.saveKaraokeState(state, jobUID: jobUID, isActive: false)
        } else {
            sessionFiles.async {
                try? store.saveKaraokeState(state, jobUID: jobUID, isActive: false)
            }
        }
    }

    /// Executes a quick-jump action from Layer 2 **MLS Field Guide**.
    @discardableResult
    func performFieldGuideAction(
        _ action: OnboardingFieldGuideAction,
        openSettings: (() -> Void)? = nil
    ) -> Bool {
        onboarding.closeFieldGuide()
        switch action {
        case .openWorkspace(let scope):
            guard let destination = SidebarItem.from(shortcutScope: scope) else { return false }
            sidebar = destination
            return true
        case .openSettings(let destination):
            switch destination {
            case .dependencies: settingsTab = .dependencies
            case .engines: settingsTab = .engines
            case .appearance: settingsTab = .appearance
            }
            openSettings?()
            return true
        case .openExportSheet:
            guard (sidebar == .subCompare && !subCompareRows.isEmpty) || activeExportJob() != nil else {
                return false
            }
            workspaceSheet = .export(renderedQC: false)
            return true
        case .openKeyboardShortcutsHUD:
            showKeyboardShortcuts = true
            return true
        case .trySampleEpisode:
            _ = openOnboardingSampleEpisode(navigateToWorkspace: true)
            return true
        }
    }
}

private extension SidebarItem {
    static func from(shortcutScope: ShortcutScope) -> SidebarItem? {
        switch shortcutScope {
        case .captureQueue: .captureQueue
        case .bitmapSubs: .bitmapSubs
        case .flaggedReview: .flaggedReview
        case .sttCompare: .sttCompare
        case .presetsGlossary: .presetsGlossary
        case .subCompare: .subCompare
        case .timingFixer: .timingFixer
        case .aiDrafts: .aiDrafts
        case .karaoke: .karaoke
        case .global, .theaterQC: nil
        }
    }
}

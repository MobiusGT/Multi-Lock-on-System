import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("12-20a-1 v2 Patch Notes, Preset Spellcheck & Export Parity")
struct PatchNotesAndSpellcheckTests {
    // MARK: - CheckpointPatchNotesFormatter

    @Test("Zero-change diff produces clean no-changes note")
    func zeroChangePatchNotes() {
        let cue = CheckpointCueSnapshot(index: 1, startMs: 1_000, endMs: 3_000, text: "Hello there.")
        let diff = CheckpointDiffEngine.diff(baseline: [cue], current: [cue])

        let markdown = CheckpointPatchNotesFormatter.format(
            diff: diff,
            baselineLabel: "Last Exported Master",
            episodeTitle: "Episode 01"
        )

        #expect(markdown.contains("# v2 Patch Notes — Episode 01"))
        #expect(markdown.contains("Baseline: Last Exported Master"))
        #expect(markdown.contains("No changes since Last Exported Master."))
        #expect(!markdown.contains("## Summary"))
    }

    @Test("Full diff formats text revisions, timing deltas, added/removed cues, typography, and escapes Markdown")
    func fullDiffPatchNotesAndEscaping() {
        let textID = UUID()
        let timingID = UUID()
        let bothID = UUID()
        let removedID = UUID()
        let addedID = UUID()

        let baseline: [CheckpointCueSnapshot] = [
            CheckpointCueSnapshot(id: textID, index: 1, startMs: 62_345, endMs: 65_000, text: "Old | pipe\nline two"),
            CheckpointCueSnapshot(id: timingID, index: 2, startMs: 120_000, endMs: 122_500, text: "Stay on beat."),
            CheckpointCueSnapshot(id: bothID, index: 3, startMs: 185_100, endMs: 187_000, text: "Before combo", isItalic: false),
            CheckpointCueSnapshot(id: removedID, index: 4, startMs: 240_000, endMs: 242_000, text: "Deleted line"),
        ]
        let current: [CheckpointCueSnapshot] = [
            CheckpointCueSnapshot(id: textID, index: 1, startMs: 62_345, endMs: 65_000, text: "New | pipe\r\nline two"),
            CheckpointCueSnapshot(id: timingID, index: 2, startMs: 120_120, endMs: 122_460, text: "Stay on beat."),
            CheckpointCueSnapshot(id: bothID, index: 3, startMs: 185_250, endMs: 187_300, text: "After combo", isItalic: true),
            CheckpointCueSnapshot(id: addedID, index: 4, startMs: 300_500, endMs: 302_750, text: "Freshly added | cue"),
        ]

        let profileA = ShowPresetASSStyleProfile.mlsDefault()
        var profileB = profileA
        profileB[.default].fontName = "Helvetica Neue"

        let diff = CheckpointDiffEngine.diff(
            baseline: baseline,
            current: current,
            baselineStyleProfile: profileA,
            currentStyleProfile: profileB
        )

        let markdown = CheckpointPatchNotesFormatter.format(
            diff: diff,
            baselineLabel: "Pre-QC Pass",
            episodeTitle: "Show S01E04"
        )

        // Summary counts
        #expect(markdown.contains("- **Text Revisions:** 2"))
        #expect(markdown.contains("- **Timing Adjustments:** 2"))
        #expect(markdown.contains("- **Added Cues:** 1"))
        #expect(markdown.contains("- **Removed Cues:** 1"))
        #expect(markdown.contains("- **ASS Typography Updated:** Yes"))

        // Categorized sections & HH:MM:SS.mmm timestamps
        #expect(markdown.contains("## Text Revisions"))
        #expect(markdown.contains("`00:01:02.345`"))
        #expect(markdown.contains("Old \\| pipe<br>line two"))
        #expect(markdown.contains("New \\| pipe<br>line two"))

        #expect(markdown.contains("## Timing Adjustments"))
        #expect(markdown.contains("`00:02:00.120`"))
        #expect(markdown.contains("Δstart +120 ms / Δend -40 ms"))
        #expect(markdown.contains("Δstart +150 ms / Δend +300 ms"))
        #expect(markdown.contains("Italic"))

        #expect(markdown.contains("## Added Cues"))
        #expect(markdown.contains("`00:05:00.500`"))
        #expect(markdown.contains("Freshly added \\| cue"))

        #expect(markdown.contains("## Removed Cues"))
        #expect(markdown.contains("`00:04:00.000`"))
        #expect(markdown.contains("Deleted line"))

        #expect(markdown.contains("## ASS Typography"))
    }

    @Test("Suggested patch notes filename sanitizes path separators")
    func suggestedFilenameSanitization() {
        let name = CheckpointPatchNotesFormatter.suggestedFilename(episodeTitle: "Show/Ep:01")
        #expect(name == "Show_Ep_01_v2_patch_notes.md")
        #expect(CheckpointPatchNotesFormatter.suggestedFilename(episodeTitle: "   ") == "episode_v2_patch_notes.md")
    }

    // MARK: - SpellcheckLanguageResolver

    @Test("Maps ISO-639-1, ISO-639-2, and BCP-47 tags against available spellcheck languages")
    func spellcheckLanguageMapping() {
        let available = ["en", "en_GB", "es", "fr", "de", "it", "pt_BR", "pt_PT"]

        #expect(SpellcheckLanguageResolver.resolve("en", availableLanguages: available) == "en")
        #expect(SpellcheckLanguageResolver.resolve("eng", availableLanguages: available) == "en")
        #expect(SpellcheckLanguageResolver.resolve("es", availableLanguages: available) == "es")
        #expect(SpellcheckLanguageResolver.resolve("spa", availableLanguages: available) == "es")
        #expect(SpellcheckLanguageResolver.resolve("fr", availableLanguages: available) == "fr")
        #expect(SpellcheckLanguageResolver.resolve("fra", availableLanguages: available) == "fr")
        #expect(SpellcheckLanguageResolver.resolve("fre", availableLanguages: available) == "fr")
        #expect(SpellcheckLanguageResolver.resolve("deu", availableLanguages: available) == "de")
        #expect(SpellcheckLanguageResolver.resolve("ita", availableLanguages: available) == "it")
        #expect(SpellcheckLanguageResolver.resolve("pt-BR", availableLanguages: available) == "pt_BR")
        #expect(SpellcheckLanguageResolver.resolve("en-GB", availableLanguages: available) == "en_GB")
        // Regional variant not installed → exact base match
        #expect(SpellcheckLanguageResolver.resolve("en-AU", availableLanguages: available) == "en")
        // Bare language code with only regional dictionaries installed → prefix match
        #expect(SpellcheckLanguageResolver.resolve("por", availableLanguages: available) == "pt_BR")
        #expect(SpellcheckLanguageResolver.resolve("pt", availableLanguages: available) == "pt_BR")
        // Japanese maps to "ja" when available
        #expect(SpellcheckLanguageResolver.resolve("jpn", availableLanguages: ["en", "ja"]) == "ja")
    }

    @Test("Falls back to en when language is unavailable, nil, or blank")
    func spellcheckLanguageFallback() {
        let available = ["en", "es", "fr"]

        #expect(SpellcheckLanguageResolver.resolve("jpn", availableLanguages: available) == "en")
        #expect(SpellcheckLanguageResolver.resolve("ja", availableLanguages: available) == "en")
        #expect(SpellcheckLanguageResolver.resolve("zz", availableLanguages: available) == "en")
        #expect(SpellcheckLanguageResolver.resolve(nil, availableLanguages: available) == "en")
        #expect(SpellcheckLanguageResolver.resolve("", availableLanguages: available) == "en")
        #expect(SpellcheckLanguageResolver.resolve("   \n ", availableLanguages: available) == "en")
        #expect(SpellcheckLanguageResolver.resolve("spa", availableLanguages: []) == "en")
    }

    // MARK: - Workspace Export Parity (ASS Style Profile & Staff Credits)

    @MainActor
    @Test("AI Drafts, Timing Fixer, and Season Consistency export options inherit ShowPreset typography and credits")
    func exportOptionsInheritPresetTypographyAndCredits() throws {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let preset = ShowPreset(name: "Test Show", sourceLanguage: "jpn")
        var profile = ShowPresetASSStyleProfile.mlsDefault()
        profile[.default].fontName = "Avenir Next"
        let credits = ShowStaffCredits(
            translation: "Alice",
            editing: "Bob",
            timing: "Carol",
            qc: "Dave",
            groupName: "TestGroup"
        )
        preset.assStyleProfile = profile
        preset.staffCredits = credits
        container.mainContext.insert(preset)

        let aiOptions = AppModel.makeAIDraftExportOptions(
            videoWidth: 1920, videoHeight: 1080, title: "Ep 01", preset: preset
        )
        let tfOptions = AppModel.makeTimingFixerExportOptions(
            asASS: true, videoWidth: 1920, videoHeight: 1080, title: "Ep 01", preset: preset
        )
        let seasonOptions = AppModel.makeSeasonConsistencyExportOptions(
            videoWidth: 1920, videoHeight: 1080, title: "Ep 01", preset: preset
        )

        for options in [aiOptions, tfOptions, seasonOptions] {
            #expect(options.assStyleProfile == profile)
            #expect(options.staffCredits == credits)

            let rendered = ASSExporter.render(
                [ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Test line")],
                options: options
            )
            #expect(rendered.contains("Avenir Next"))
            #expect(rendered.contains("Original Translation: Alice"))
            #expect(rendered.contains("Original Editing: Bob"))
            #expect(rendered.contains("Original Timing: Carol"))
            #expect(rendered.contains("Script Updated By: Dave"))
        }
        #expect(aiOptions.isAIDraft)
    }

    @MainActor
    @Test("Export option helpers remain nil-safe when preset, profile, or credits are absent")
    func exportOptionsNilSafeWhenUnset() throws {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let barePreset = ShowPreset(name: "Bare Show", sourceLanguage: "jpn")
        container.mainContext.insert(barePreset)

        let presets: [ShowPreset?] = [nil, barePreset]
        for preset in presets {
            let aiOptions = AppModel.makeAIDraftExportOptions(
                videoWidth: 1920, videoHeight: 1080, title: "Ep 01", preset: preset
            )
            let tfOptions = AppModel.makeTimingFixerExportOptions(
                asASS: true, videoWidth: 1920, videoHeight: 1080, title: "Ep 01", preset: preset
            )
            let seasonOptions = AppModel.makeSeasonConsistencyExportOptions(
                videoWidth: 1920, videoHeight: 1080, title: "Ep 01", preset: preset
            )

            for options in [aiOptions, tfOptions, seasonOptions] {
                #expect(options.assStyleProfile == nil)
                #expect(options.staffCredits == nil)
            }
        }
    }
}

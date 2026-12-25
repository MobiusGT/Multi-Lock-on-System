import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("19v Onboarding Sample Factory & Field Guide Catalog (Kit)")
struct Milestone19vKitTests {
    // MARK: - Layer 1: Rooftop Signal Deterministic Sample Factory

    @Test("Rooftop Signal sample generation is 100% deterministic with zero external media")
    func sampleDeterminismAndContents() {
        let first = OnboardingSampleProjectFactory.makeSampleEpisode()
        let second = OnboardingSampleProjectFactory.makeSampleEpisode()
        #expect(first == second)
        #expect(first.projectID == OnboardingSampleProjectFactory.sampleProjectID)
        #expect(first.title == "Rooftop Signal")
        #expect(first.cues.count >= 10 && first.cues.count <= 14)
        #expect(first.preset.characterSheet.characters.count == 2)
        #expect(first.preset.characterSheet.relationships.count == 2)
        #expect(first.preset.glossaryEntries.count >= 4)
        #expect(first.preset.assStyleOptions.assFontName == "Helvetica Neue")
        #expect(first.flaggedCueCount >= 3)
        #expect(first.cc0Notice.contains("CC0 1.0 Universal"))

        // Verify ASCII Modified Hepburn Romaji has zero macrons across cues and lyrics.
        let macrons = CharacterSet(charactersIn: "āīūēōĀĪŪĒŌ")
        for cue in first.cues {
            #expect(cue.sttRomanized.rangeOfCharacter(from: macrons) == nil)
        }
        for line in first.karaokeState.document?.lines ?? [] {
            #expect(line.romaji.rangeOfCharacter(from: macrons) == nil)
        }

        // Verify intentional QC cue triggers SubtitleQCLinter immediately.
        let qcReport = SubtitleQCLinter.lint(
            cues: first.cues.map {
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
    }

    @Test("Rooftop Signal uses valid MOSS [S01]/[S02] tags and maps cleanly across cues and Song Block")
    func sampleMOSSSpeakerMappingAndSongBlock() throws {
        let sample = OnboardingSampleProjectFactory.makeSampleEpisode()
        #expect(sample.mossSpeakerTags == ["[S01]", "[S02]"])

        let snapshots = sample.cues.map(\.mossCueSnapshot)
        let discovered = MOSSSpeakerMappingEngine.discoverSpeakers(
            cues: snapshots,
            songBlocks: [sample.songBlock]
        )
        #expect(discovered.map(\.canonicalTag) == ["[S01]", "[S02]"])
        #expect(discovered.allSatisfy { $0.cueCount >= 4 })
        #expect(discovered.allSatisfy { $0.songBlockLineCount >= 2 })

        let hana = try #require(sample.preset.characterSheet.characters.first { $0.canonicalName == "Hana" })
        let ren = try #require(sample.preset.characterSheet.characters.first { $0.canonicalName == "Ren" })
        let plan = MOSSSpeakerMappingEngine.planBulkApply(
            mappings: [
                MOSSSpeakerMappingEntry(canonicalTag: "[S01]", target: .character(id: hana.id, name: hana.canonicalName)),
                MOSSSpeakerMappingEntry(canonicalTag: "[S02]", target: .character(id: ren.id, name: ren.canonicalName)),
            ],
            cues: snapshots,
            songBlocks: [sample.songBlock],
            characterSheet: sample.preset.characterSheet
        )
        #expect(plan.cueUpdates.count == 10)
        #expect(plan.vocalistUpdates.count == 1)
        let updatedBlock = try #require(plan.vocalistUpdates.first?.updatedBlock)
        #expect(updatedBlock.cast?.profiles.map(\.name).sorted() == ["Hana", "Ren"])
    }

    @Test("Rooftop Signal Song Block has timed Romaji + Japanese lyrics and passes Pre-Export Karaoke QC")
    func sampleSongBlockKaraokeAndQC() {
        let sample = OnboardingSampleProjectFactory.makeSampleEpisode()
        let block = sample.songBlock

        #expect(block.name == OnboardingSampleProjectFactory.songBlockName)
        #expect(block.section == .op)
        #expect(block.lines.count == 6)
        #expect(block.pairedLines.count == 3)
        #expect(block.effects.count == 6)
        #expect(block.canReapply)
        #expect(!block.needsReapply)
        #expect(block.beatGrid?.bpm == 120)

        let styles = Set(block.lines.map(\.event.style))
        #expect(styles == ["OP Romaji", "OP Kanji"])
        for line in block.lines {
            #expect(line.event.text.contains(#"\kf"#))
            #expect(line.startMs % 10 == 0 && line.endMs % 10 == 0)
            #expect(line.endMs > line.startMs)
        }

        // Export ASS with the Song Block included and verify zero Pre-Export QC errors.
        var options = SubtitleExportOptions(
            videoWidth: sample.videoWidth,
            videoHeight: sample.videoHeight,
            title: sample.title,
            presetName: sample.preset.name,
            assStyle: sample.preset.assStyleOptions,
            assStyleProfile: sample.preset.assStyleProfile
        )
        options.importedKaraoke = [block]
        let assScript = ASSExporter.render(sample.cues.map(\.exportableCue), options: options)
        #expect(assScript.contains("OP Romaji"))
        #expect(assScript.contains("OP Kanji"))

        let qcInput = PreExportQCInput(
            cues: sample.cues.map {
                PreExportQCCueInput(
                    id: $0.id,
                    index: $0.index,
                    startMs: $0.startMs,
                    endMs: $0.endMs,
                    text: $0.text,
                    speakerLabel: $0.speakerLabel,
                    isSign: $0.isTypeset
                )
            },
            assScript: assScript,
            importedKaraokeBlocks: [block],
            requireSelfContainedFonts: false
        )
        let report = PreExportQCEngine.analyze(qcInput)
        #expect(report.errorCount == 0)
        // Unresolved [S01]/[S02] tags surface as helpful non-blocking warnings before mapping.
        #expect(report.warningCount >= 1)
    }

    // MARK: - Layer 1 Launch Policy

    @Test("OnboardingLaunchPolicy shows Welcome only when empty, undismissed, and interactive")
    func launchPolicyMatrix() {
        #expect(OnboardingLaunchPolicy.shouldPresentWelcomeOnLaunch(
            existingProjectCount: 0, hasDismissedWelcome: false, isAutomatedOrHeadlessRun: false
        ))
        #expect(!OnboardingLaunchPolicy.shouldPresentWelcomeOnLaunch(
            existingProjectCount: 1, hasDismissedWelcome: false, isAutomatedOrHeadlessRun: false
        ))
        #expect(!OnboardingLaunchPolicy.shouldPresentWelcomeOnLaunch(
            existingProjectCount: 0, hasDismissedWelcome: true, isAutomatedOrHeadlessRun: false
        ))
        #expect(!OnboardingLaunchPolicy.shouldPresentWelcomeOnLaunch(
            existingProjectCount: 0, hasDismissedWelcome: false, isAutomatedOrHeadlessRun: true
        ))

        // Process detector treats clean interactive launches as interactive and test/snapshot envs as automated.
        #expect(!OnboardingLaunchPolicy.isAutomatedOrHeadlessProcess(
            environment: [:],
            arguments: ["/Applications/Multi Lock-on System.app/Contents/MacOS/MultiLockOnSystem"],
            processName: "MultiLockOnSystem",
            isTestBundleLoaded: false
        ))
        #expect(OnboardingLaunchPolicy.isAutomatedOrHeadlessProcess(
            environment: ["APP_SNAPSHOT": "/tmp/shots"],
            arguments: ["MultiLockOnSystem"],
            processName: "MultiLockOnSystem",
            isTestBundleLoaded: false
        ))
        #expect(OnboardingLaunchPolicy.isAutomatedOrHeadlessProcess(
            environment: ["APP_STORE": "/tmp/test.store"],
            arguments: ["MultiLockOnSystem"],
            processName: "MultiLockOnSystem",
            isTestBundleLoaded: false
        ))
        #expect(OnboardingLaunchPolicy.isAutomatedOrHeadlessProcess(
            environment: [:],
            arguments: ["MultiLockOnSystem", "--selftest"],
            processName: "MultiLockOnSystem",
            isTestBundleLoaded: false
        ))
        #expect(OnboardingLaunchPolicy.isAutomatedOrHeadlessProcess(
            environment: [:],
            arguments: ["swiftpm-testing-helper"],
            processName: "swiftpm-testing-helper",
            isTestBundleLoaded: false
        ))
    }

    // MARK: - Layer 2: Interactive MLS Field Guide Catalog

    @Test("MLS Field Guide covers all 6 chapters, filters accurately, and stays synced with KeyboardShortcutsCatalog")
    func fieldGuideSearchAndShortcutSync() throws {
        #expect(OnboardingFieldGuideCatalog.chapters.count == 6)
        #expect(OnboardingFieldGuideCatalog.chapters.map(\.id) == OnboardingFieldGuideChapterID.allCases)

        // Empty query returns all 6 chapters and full live shortcut list for Chapter 6.
        let all = OnboardingFieldGuideCatalog.search(query: "")
        #expect(all.count == 6)
        let shortcutsResult = try #require(all.first { $0.chapter.id == .keyboardShortcuts })
        #expect(shortcutsResult.matchedShortcuts.map(\.id) == KeyboardShortcutsCatalog.allEntries.map(\.id))

        // Live shortcut grouping preserves every entry from KeyboardShortcutsCatalog without drift.
        let groupedIDs = OnboardingFieldGuideCatalog.shortcutGroups().flatMap(\.entries).map(\.id)
        #expect(Set(groupedIDs) == Set(KeyboardShortcutsCatalog.allEntries.map(\.id)))
        #expect(groupedIDs.count == KeyboardShortcutsCatalog.allEntries.count)

        // Feature keyword searches surface the expected chapter.
        let queries: [(String, OnboardingFieldGuideChapterID)] = [
            ("Helium", .quickStartAndModels),
            ("EWMA", .captureAndQueue),
            ("Pause After Stage", .captureAndQueue),
            ("MOSS", .reviewTimingAndMOSS),
            ("Kanji Timer", .karaokeStudio),
            (".gatx", .karaokeStudio),
            (".stts", .preExportQCArchivesBackups),
            ("⌘E", .keyboardShortcuts),
        ]
        for (query, expectedChapter) in queries {
            let matches = OnboardingFieldGuideCatalog.search(query: query)
            #expect(matches.contains { $0.chapter.id == expectedChapter }, "Expected '\(query)' to match \(expectedChapter)")
        }

        #expect(OnboardingFieldGuideCatalog.search(query: "nonexistent-mls-token-xyz").isEmpty)
    }

    // MARK: - Command Palette Onboarding Commands

    @Test("Command Palette exposes onboarding commands as always available without stealing existing shortcuts")
    func commandPaletteOnboardingEntries() {
        let ctx = CommandPaletteContext()
        for id in [CommandPaletteCommandID.onboardingWelcome, .mlsFieldGuide, .resetOnboardingTips] {
            #expect(CommandPaletteEngine.availability(for: id, context: ctx) == .available)
        }
        #expect(CommandPaletteEngine.search(query: "field guide", context: ctx).first?.id == .mlsFieldGuide)
        #expect(CommandPaletteEngine.search(query: "welcome", context: ctx).first?.id == .onboardingWelcome)
        #expect(CommandPaletteEngine.search(query: "reset onboarding", context: ctx).first?.id == .resetOnboardingTips)
    }
}

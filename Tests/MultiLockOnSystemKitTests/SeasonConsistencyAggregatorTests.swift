import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-055 SeasonConsistencyAggregator")
struct SeasonConsistencyAggregatorTests {
    // MARK: Fixtures

    private static let glossary = [
        ShowGlossaryEntry(term: "Ptolemaios", readingOrAlias: "Ptolemy", category: "Place"),
        ShowGlossaryEntry(term: "Veda", readingOrAlias: "ヴェーダ", category: "Term"),
    ]

    private static func cue(_ index: Int, _ startMs: Int, _ endMs: Int, _ text: String) -> SeasonCueInput {
        SeasonCueInput(id: UUID(), cue: ExportableSubtitleCue(index: index, startMs: startMs, endMs: endMs, text: text))
    }

    /// Cues spaced 4 s apart, each `durationMs` long, so nothing overlaps.
    private static func cues(_ texts: [String], durationMs: Int = 3_000) -> [SeasonCueInput] {
        texts.enumerated().map { offset, text in
            cue(offset + 1, 10_000 + offset * 4_000, 10_000 + offset * 4_000 + durationMs, text)
        }
    }

    private static func episode(
        _ title: String,
        policy: HonorificsPolicy = .flagMismatches,
        preset: String = "Sample Anime",
        glossary: [ShowGlossaryEntry] = [],
        font: String = "Arial",
        cues: [SeasonCueInput]
    ) -> SeasonEpisodeInput {
        SeasonEpisodeInput(
            id: UUID(),
            source: .extractionJob,
            title: title,
            presetName: preset,
            honorificsPolicy: policy,
            glossary: glossary,
            exportOptions: SubtitleExportOptions(assStyle: ASSStyleOptions(assFontName: font)),
            cues: cues
        )
    }

    // MARK: Glossary

    @Test("Glossary spelling drift is flagged per cue and grouped by canonical replacement")
    func glossaryDriftAndFixGroups() async throws {
        let ep1 = Self.episode("Episode 01", glossary: Self.glossary, cues: Self.cues([
            "The Ptolemaeos is changing course.",
            "veda is listening to the relay.",
        ]))
        let ep2 = Self.episode("Episode 02", glossary: Self.glossary, cues: Self.cues([
            "The Ptolemaeos crew is ready.",
            "Ptolemy holds the line for now.",
        ]))
        let ep3 = Self.episode("Episode 03", cues: Self.cues(["Ptolemaios holds steady tonight."]))

        let report = try await SeasonConsistencyAggregator.audit([ep1, ep2, ep3], inspectInstalledFonts: false)
        let glossary = report.findings(in: .glossary)

        #expect(glossary.count == 4)
        #expect(glossary.allSatisfy { $0.isFixable && $0.severity == .warning })
        #expect(!glossary.contains { $0.episodeID == ep3.id })
        let pairs = Set(glossary.map { "\($0.offendingSnippet)→\($0.canonicalLabel)" })
        #expect(pairs == ["Ptolemaeos→Ptolemaios", "veda→Veda", "Ptolemy→Ptolemaios"])

        let drift = glossary.filter { $0.offendingSnippet == "Ptolemaeos" }
        #expect(drift.count == 2)
        #expect(drift.allSatisfy { $0.detail.hasSuffix("The same variant appears in 2 episodes.") })
        #expect(drift.first { $0.episodeID == ep1.id }?.suggestedText == "The Ptolemaios is changing course.")
        #expect(glossary.first { $0.offendingSnippet == "veda" }?.suggestedText == "Veda is listening to the relay.")

        // Largest group first, ties ordered by id.
        #expect(report.glossaryFixGroups.map(\.id) == ["Ptolemaeos → Ptolemaios", "Ptolemy → Ptolemaios", "veda → Veda"])
        let top = try #require(report.glossaryFixGroups.first)
        #expect(top.findingIDs.count == 2)
        #expect(top.episodeIDs == [ep1.id, ep2.id])

        // A batch fix rewrites each affected cue once against its current text.
        let current = Dictionary(uniqueKeysWithValues: (ep1.cues + ep2.cues).map { ($0.id, $0.cue.text) })
        let plan = SeasonConsistencyAggregator.glossaryFixPlan(for: report.findings, currentTexts: current)
        #expect(plan.count == 4)
        #expect(Set(plan.map(\.newText)) == [
            "The Ptolemaios is changing course.", "Veda is listening to the relay.",
            "The Ptolemaios crew is ready.", "Ptolemaios holds the line for now.",
        ])
        #expect(report.findings(in: .honorifics).isEmpty)  // one shared policy, no honorific text
        #expect(report.episodes.map(\.title) == ["Episode 01", "Episode 02", "Episode 03"])
        #expect(report.episodes[0].count(.glossary) == 2)
    }

    // MARK: Honorifics

    @Test("Mixed honorifics flag the season minority form and cross-preset policy mismatches")
    func mixedHonorificsAndPolicyMismatch() async throws {
        let ep1 = Self.episode("Episode 01", cues: Self.cues(["Setsuna-san, hold position."]))
        let ep2 = Self.episode("Episode 02", cues: Self.cues(["Setsuna-san, move out now."]))
        let ep3 = Self.episode("Episode 03", cues: Self.cues(["Setsuna, fall back to the hangar."]))
        let ep4 = Self.episode("Episode 04", policy: .drop, preset: "Fansub B",
                               cues: Self.cues(["Setsuna-san, Veda confirms the window."]))

        let report = try await SeasonConsistencyAggregator.audit([ep1, ep2, ep3, ep4], inspectInstalledFonts: false)
        let honorifics = report.findings(in: .honorifics)

        // Bare "Setsuna" is the minority within the three Flag Mismatches episodes.
        let mixed = honorifics.filter { $0.episodeID == ep3.id }
        #expect(mixed.count == 1)
        #expect(mixed.first?.offendingSnippet == "Setsuna")
        #expect(mixed.first?.canonicalLabel == "Setsuna-san")
        #expect(mixed.first?.suggestedText == "Setsuna-san, fall back to the hangar.")
        #expect(mixed.first?.detail.hasSuffix("Checked across 3 episodes.") == true)
        #expect(!honorifics.contains { $0.episodeID == ep1.id || $0.episodeID == ep2.id })

        // Episode 04's Drop Honorifics preset differs from the season and flags its own honorific.
        let ep4Findings = honorifics.filter { $0.episodeID == ep4.id }
        let policy = try #require(ep4Findings.first { $0.id == "policy-\(ep4.id.uuidString)" })
        #expect(policy.title == "Honorifics Policy differs: \(HonorificsPolicy.drop.shortTitle)")
        #expect(policy.offendingSnippet == HonorificsPolicy.drop.shortTitle)
        #expect(policy.canonicalLabel == HonorificsPolicy.flagMismatches.shortTitle)
        #expect(policy.detail.contains("uses Fansub B"))
        #expect(policy.detail.contains("while 3 episodes use"))
        #expect(!policy.isFixable)
        let dropped = try #require(ep4Findings.first { $0.cueID != nil })
        #expect(dropped.offendingSnippet == "Setsuna-san")
        #expect(dropped.canonicalLabel == "Setsuna")
        #expect(!dropped.detail.contains("Checked across"))
        #expect(ep4Findings.count == 2)
        #expect(report.episodes.first { $0.id == ep4.id }?.honorificsPolicy == .drop)
    }

    // MARK: Timing & QC

    @Test("QC errors and recurring flash cues surface as per-episode outliers")
    func qcErrorsAndFlashOutliers() async throws {
        let ep1 = Self.episode("Episode 01", cues: Self.cues(["Hold position near the relay.", "Copy that, moving out."]))
        let ep2 = Self.episode("Episode 02", cues: Self.cues(["Hold position near the relay.", "Copy that, moving out."]))
        let fast = Self.cue(2, 15_000, 16_000, "Reroute all output through the backup now")  // 41 chars in 1 s
        let zero = Self.cue(5, 40_000, 40_000, "Wait.")
        let ep3 = Self.episode("Episode 03", cues: [
            Self.cue(1, 10_000, 13_000, "Hold position near the relay."),
            fast,
            Self.cue(3, 24_000, 24_300, "Go!"),
            Self.cue(4, 25_000, 25_350, "Now!"),
            zero,
        ])

        let report = try await SeasonConsistencyAggregator.audit([ep1, ep2, ep3], inspectInstalledFonts: false)
        let qc = report.findings(in: .timingQC)
        #expect(!qc.contains { $0.episodeID != ep3.id })

        let errors = qc.filter { $0.severity == .error }
        #expect(Set(errors.compactMap(\.cueID)) == [fast.id, zero.id])
        #expect(errors.first { $0.cueID == fast.id }?.title.hasPrefix("Reading Speed (CPS):") == true)
        #expect(errors.first { $0.cueID == fast.id }?.detail.hasPrefix("41.0 CPS") == true)
        #expect(errors.first { $0.cueID == zero.id }?.title.contains("Zero or negative duration") == true)
        #expect(errors.allSatisfy { $0.startMs != nil && $0.cueIndex != nil })

        // Three flash/duration cues against a season median of 0% → one outlier warning.
        let outlier = try #require(qc.first { $0.id == "qc-outlier-\(ep3.id.uuidString)-flash_duration" })
        #expect(outlier.severity == .warning)
        #expect(outlier.title == "Flash / Duration: 3 cues")
        #expect(outlier.detail == "60% of cues in Episode 03 trip this check, against a season median of 0%.")
        #expect(outlier.cueID != nil)
        // One fast cue is below `minimumOutlierIssueCount`.
        #expect(!qc.contains { $0.id.hasPrefix("qc-outlier-") && $0.id.hasSuffix("reading_speed") })
        // Median CPS stays within 35% of the season; the flash cues pull the median duration to 675 ms.
        #expect(!qc.contains { $0.id.hasPrefix("cps-drift-") })
        let duration = try #require(qc.first { $0.id == "duration-drift-\(ep3.id.uuidString)" })
        #expect(duration.title == "Cue duration drift: 675 ms median")
        #expect(duration.cueID == ep3.cues[0].id)  // longest cue

        let summary = try #require(report.episodes.last)
        #expect(summary.dialogueCueCount == 5)
        #expect(summary.count(.timingQC) == qc.count)
    }

    @Test("Median CPS and cue duration drift point at the fastest and longest cue")
    func readingSpeedAndDurationDrift() async throws {
        let text = ["Hold position near the relay.", "Hold position near the relay.", "Hold position near the relay."]
        let ep1 = Self.episode("Episode 01", cues: Self.cues(text))
        let ep2 = Self.episode("Episode 02", cues: Self.cues(text))
        let ep3 = Self.episode("Episode 03", cues: Self.cues(text, durationMs: 1_200))

        let report = try await SeasonConsistencyAggregator.audit([ep1, ep2, ep3], inspectInstalledFonts: false)
        let qc = report.findings(in: .timingQC)

        let cps = try #require(qc.first { $0.id == "cps-drift-\(ep3.id.uuidString)" })
        #expect(cps.title == "Reading speed drift: 24.2 CPS median")
        #expect(cps.detail.hasPrefix("The season median is 9.7 CPS."))
        #expect(cps.cueID == ep3.cues[0].id)
        let duration = try #require(qc.first { $0.id == "duration-drift-\(ep3.id.uuidString)" })
        #expect(duration.title == "Cue duration drift: 1200 ms median")
        #expect(duration.detail.hasPrefix("The season median is 3000 ms."))
        #expect(duration.cueID == ep3.cues[0].id)
        // Every Episode 03 cue is above 22 CPS while the others are clean.
        #expect(qc.contains { $0.id == "qc-outlier-\(ep3.id.uuidString)-reading_speed" })
        #expect(!qc.contains { $0.episodeID != ep3.id })

        let medianCPS = try #require(report.seasonMedianCPS)
        #expect(abs(medianCPS - 29.0 / 3.0) < 0.001)
        #expect(report.episodes[2].medianDurationMs == 1_200)

        // Two episodes are too few for a stable drift median.
        let pair = try await SeasonConsistencyAggregator.audit([ep1, ep3], inspectInstalledFonts: false)
        #expect(!pair.findings.contains { $0.id.hasPrefix("cps-drift-") || $0.id.hasPrefix("duration-drift-") })
    }

    // MARK: Fonts & styles

    @Test("Per-episode font drift collapses every drifting style into one finding")
    func fontStyleDriftDeduplication() async throws {
        let lines = ["Hold position near the relay."]
        let episodes = [
            Self.episode("Episode 01", cues: Self.cues(lines)),
            Self.episode("Episode 02", cues: Self.cues(lines)),
            Self.episode("Episode 03", cues: Self.cues(lines)),
            Self.episode("Episode 04", preset: "Fansub B", font: "Trebuchet MS", cues: Self.cues(lines)),
        ]

        let script = ASSExporter.render(episodes[3].cues.map(\.cue), options: episodes[3].exportOptions)
        let faces = ASSFontInspector.styleFaces(in: script)
        #expect(faces.map(\.name) == ["Default", "Top", "Typeset", "Secondary"])
        #expect(faces.allSatisfy { $0.face.family == "Trebuchet MS" })
        #expect(faces.first { $0.name == "Typeset" }?.face.label == "Trebuchet MS Bold")

        let report = try await SeasonConsistencyAggregator.audit(episodes, inspectInstalledFonts: false)
        let fonts = report.findings(in: .fontStyle)
        #expect(fonts.count == 1)
        let drift = try #require(fonts.first)
        #expect(drift.episodeID == episodes[3].id)
        #expect(drift.id == "style-\(episodes[3].id.uuidString)-trebuchet ms")
        #expect(drift.title == "Styles Default, Top, Typeset, Secondary use Trebuchet MS")
        #expect(drift.detail == "3 episodes use Arial for the same styles. Check the font on Fansub B.")
        #expect(drift.offendingSnippet == "Trebuchet MS")
        #expect(drift.canonicalLabel == "Arial")
        #expect(report.episodes.map(\.dialogueFace) == ["Arial", "Arial", "Arial", "Trebuchet MS"])
        #expect(report.episodes.map { $0.count(.fontStyle) } == [0, 0, 0, 1])
    }

    @Test("inspectInstalledFonts gates Core Text checks for missing font families")
    func installedFontInspectionIsOptIn() async throws {
        let lines = ["Hold position near the relay."]
        let episodes = [
            Self.episode("Episode 01", font: "Missing Season Face 3C9D", cues: Self.cues(lines)),
            Self.episode("Episode 02", font: "Missing Season Face 3C9D", cues: Self.cues(lines)),
        ]

        let skipped = try await SeasonConsistencyAggregator.audit(episodes, inspectInstalledFonts: false)
        #expect(skipped.findings(in: .fontStyle).isEmpty)

        let inspected = try await SeasonConsistencyAggregator.audit(episodes, inspectInstalledFonts: true)
        let missing = inspected.findings(in: .fontStyle)
        #expect(!missing.isEmpty)
        #expect(missing.allSatisfy { $0.severity == .error && $0.title == "Font not installed: Missing Season Face 3C9D" })
        #expect(Set(missing.map(\.episodeID)) == Set(episodes.map(\.id)))
    }

    @Test("Episodes without cues are ignored and an empty season is clean")
    func emptySeason() async throws {
        let empty = try await SeasonConsistencyAggregator.audit([], inspectInstalledFonts: false)
        #expect(empty == .empty)
        #expect(empty.isClean)
        let noCues = try await SeasonConsistencyAggregator.audit([Self.episode("Episode 01", cues: [])], inspectInstalledFonts: false)
        #expect(noCues == .empty)
    }
}

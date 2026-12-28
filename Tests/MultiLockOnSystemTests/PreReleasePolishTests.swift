import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("18f Pre-release polish", .serialized, .onScreen)
@MainActor
struct PreReleasePolishTests {
    // MARK: - Unknown Term

    private struct Show {
        let page: Page
        let job: ExtractionJob
        let preset: ShowPreset
    }

    /// An episode with these lines, of a show with this spoken language.
    private func show(spoken language: String, _ lines: [String]) throws -> Show {
        let page = try Page(lines: lines.count, mode: .detailed), context = page.container.mainContext
        for (cue, line) in zip(page.cues, lines) { (cue.engineAText, cue.engineBText, cue.editedText) = (line, line, line) }
        let preset = ShowPreset(name: "Sample Show")
        preset.sourceLanguage = language
        preset.glossaryEntries = [ShowGlossaryEntry(term: "Ptolemaios", category: "Ship")]
        preset.characterSheet = ShowCharacterSheet(characters: [CharacterSheetEntry(canonicalName: "Yohko Hisakata")])
        context.insert(preset)
        let job = try #require(page.model.fetchJob(uid: page.cues[0].jobUID))
        (job.presetUID, job.presetName) = (preset.uid, preset.name)
        try context.save()
        return Show(page: page, job: job, preset: preset)
    }

    private static let english = [
        "I thought you already knew about the harbor.", "Couldn't they find another way through the station?",
        "Yohko's sister waits near the Ptolemaios's gate.", "Hisakata said the weather would change tomorrow.",
        "We should leave before everybody wakes up.", "The Zxyvortex is waiting behind the bridge.",
    ]

    @Test("English subtitles are checked as English, whatever language the show is spoken in", arguments: ["spa", "kor", "fre", "jpn"])
    func unknownTermLanguage(spoken: String) throws {
        let show = try show(spoken: spoken, Self.english)
        defer { show.page.close() }
        let model = show.page.model
        for (cue, expected) in zip(show.page.cues, [[], [], [], [], [], ["Zxyvortex"]]) {
            #expect(model.unknownTermsForCue(cue) == expected, "\(cue.editedText)")
        }
        model.runStage3Cleanup(for: show.job.uid)
        func flagged() -> [Bool] { show.page.cues.map { $0.flagReasons.contains(CueFlagReason.unknownTerm.rawValue) } }
        #expect(flagged() == [false, false, false, false, false, true])

        model.addTermToActiveJobGlossary("Zxyvortex", for: show.job.uid)
        #expect(!flagged().contains(true) && model.unknownTermsForCue(show.page.cues[5]).isEmpty)
    }

    @Test("Spanish subtitles are checked as Spanish, and too few words count as English")
    func unknownTermFollowsLines() throws {
        let spanish = try show(spoken: "jpn", [
            "No sabía que tenías miedo de la oscuridad.", "Mañana saldremos hacia el puerto con todos los demás.",
            "Nadie quiere quedarse aquí durante la tormenta.",
        ])
        defer { spanish.page.close() }
        #expect(spanish.page.cues.flatMap(spanish.page.model.unknownTermsForCue) == [])
        let short = try show(spoken: "spa", ["Wait there!", "Tomorrow?"])
        defer { short.page.close() }
        #expect(short.page.cues.flatMap(short.page.model.unknownTermsForCue) == [])
    }

    // MARK: - Settings

    /// Settings of their own, which a second manager reads like an app that was started again.
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "mls-18f-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    private func manager(_ defaults: UserDefaults) -> EngineManager {
        EngineManager(secretStore: InMemorySecretStore(), defaults: defaults)
    }

    @Test("The hint shows for a slow sign scan, and goes with 2 fps or for good with Dismiss")
    func signScanRateHint() throws {
        try withDefaults { defaults in
            #expect(!manager(defaults).showsSignScanRateHint, "A new install scans at 2 fps")
            manager(defaults).configuration.stage1TypesetSweepFPS = 1

            let old = manager(defaults)
            #expect(old.configuration.stage1TypesetSweepFPS == 1, "The saved rate is never changed by itself")
            #expect(old.showsSignScanRateHint)
            old.configuration.stage1TypesetSweepFPS = 2
            #expect(!old.showsSignScanRateHint)
            old.configuration.stage1TypesetSweepFPS = 1
            old.configuration.stage1TypesetSweepEnabled = false
            #expect(!old.showsSignScanRateHint, "Nothing to say while signs are not looked for")
            old.configuration.stage1TypesetSweepEnabled = true

            old.dismissSignScanRateHint()
            #expect(!old.showsSignScanRateHint && old.configuration.stage1TypesetSweepFPS == 1)
            let later = manager(defaults)
            #expect(!later.showsSignScanRateHint && later.configuration.stage1TypesetSweepFPS == 1)
        }
    }

    @Test("Use 2 fps sets the rate, and Undo brings the old one and the hint back")
    func signScanRateButton() async throws {
        let page = try Page(lines: 1, mode: .detailed)
        let engines = page.model.engines, saved = engines.configuration
        Stage1Card.opensInSnapshots = true
        defer {
            Stage1Card.opensInSnapshots = false
            engines.configuration = saved
            page.close()
        }
        engines.configuration.stage1TypesetSweepFPS = 1
        page.show(Form { Stage1Card() }.formStyle(.grouped), size: CGSize(width: 660, height: 900))
        try await page.wait("Both buttons") { !page.buttons("Use 2 fps").isEmpty && !page.buttons("Dismiss sign scan rate hint").isEmpty }
        try await page.press("Use 2 fps") { engines.configuration.stage1TypesetSweepFPS == 2 }
        try await page.wait("The hint is gone") { page.buttons("Use 2 fps").isEmpty }
        page.window.undoManager?.undo()
        #expect(engines.configuration.stage1TypesetSweepFPS == 1 && engines.showsSignScanRateHint)
    }

    @Test("Only PaddleOCR-VL has a note about stacked lines")
    func stackedLinesNote() {
        let noted = LocalModelSpec.visionCatalog.filter { $0.limitation != nil }
        #expect(!noted.isEmpty && noted.allSatisfy { $0.displayName.hasPrefix("PaddleOCR-VL") })
        #expect(noted.allSatisfy { $0.limitation?.contains("one line") == true })
    }

    // MARK: - Flagged Review

    @Test("Flagged Review names the file that is missing")
    func offlineFlaggedReview() async throws {
        let page = try Page(lines: 1, mode: .detailed, video: URL(filePath: "/Volumes/Away/Sample Show - 02.mkv"))
        defer { page.close() }
        let drawsSamples = AppModel.drawsSampleFrames
        defer { AppModel.drawsSampleFrames = drawsSamples }
        AppModel.drawsSampleFrames = false
        #expect(await page.model.loadFullFrame(for: page.cues[0]) == nil)
        let frame = await page.model.missingFrame(for: page.cues[0])
        #expect(frame.summary == "Media Offline. Source video unavailable. Sample Show - 02.mkv" && frame.folder == "/Volumes/Away")
    }
}

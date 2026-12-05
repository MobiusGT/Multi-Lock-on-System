import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-022 Stage 3.5 Translation QA & Release Notes")
struct Stage35QATests {
    @Test("CachedStage35QASuggestion persists to stage35/qa.json and defaults isAIGenerated = true")
    func stage35CachePersistence() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-s022-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let cache = StageCacheManager(rootDirectory: tmpRoot)
        let jobUID = UUID()
        let suggestion = CachedStage35QASuggestion(
            cueID: "cue-42",
            originalEnglish: "Don't worry about my leg.",
            alignedSourceSTT: "足を引っ張るな。",
            suggestedRevision: "Don't hold me back.",
            rationale: "Japanese idiom '足を引っ張る' means 'hold someone back / drag down', not literal 'leg'."
        )

        try cache.saveStage35QA([suggestion], fingerprint: "fp-s35", jobUID: jobUID)
        #expect(FileManager.default.fileExists(atPath: cache.stage35QAURL(for: jobUID).path))
        let reloaded = try #require(cache.loadStage35QA(jobUID: jobUID))
        #expect(reloaded.count == 1)
        #expect(reloaded[0].cueID == "cue-42")
        #expect(reloaded[0].isAIGenerated == true)
        #expect(reloaded[0].suggestedRevision == "Don't hold me back.")
    }

    @Test("ReleaseNotesBuilder formats <filename>_release_notes.md Markdown table with escaped pipes and newlines")
    func releaseNotesMarkdownRendering() throws {
        #expect(
            ReleaseNotesBuilder.releaseNotesFilename(forVideoPath: "/Volumes/Media/Anime/Episode_01.mkv")
                == "Episode_01_release_notes.md"
        )
        #expect(ReleaseNotesBuilder.formatTimestamp(3_723_456) == "01:02:03.456")

        let rev2 = TranslationRevisionEntry(
            cueID: UUID(),
            timestampMs: 95_200,
            originalText: "Ptolemayos | Launch!",
            revisedText: "Ptolemaios — Launch!",
            audioContext: "プトレマイオス発進！ / Ptolemaios launching!",
            rationale: "Aligned ship name with Show Glossary."
        )
        let rev1 = TranslationRevisionEntry(
            cueID: UUID(),
            timestampMs: 12_500,
            originalText: "Don't pull\nmy leg.",
            revisedText: "Don't hold me back.",
            audioContext: "足を引っ張るな。",
            rationale: "Idiom fix: 足を引っ張る means hold back."
        )

        let md = ReleaseNotesBuilder.renderMarkdown(
            jobTitle: "Episode_01.mkv",
            presetName: "Sample Anime — JPN",
            sourceLanguage: "jpn",
            revisions: [rev2, rev1]
        )

        #expect(md.contains("# Translation Release Notes — Episode_01.mkv"))
        #expect(md.contains("**Show Preset:** Sample Anime — JPN"))
        #expect(md.contains("**Approved Translation Revisions:** 2"))
        #expect(md.contains("| Timestamp | Original | Revised | Source Audio Context | Rationale |"))
        // Sorted chronologically (rev1 at 00:00:12.500 precedes rev2 at 00:01:35.200)
        let idx1 = try #require(md.range(of: "`00:00:12.500`")?.lowerBound)
        let idx2 = try #require(md.range(of: "`00:01:35.200`")?.lowerBound)
        #expect(idx1 < idx2)
        // Newlines and pipe characters inside table cells are safely escaped
        #expect(md.contains("Don't pull<br>my leg."))
        #expect(md.contains("Ptolemayos \\| Launch!"))

        // Revisions persist cleanly through StageCacheManager
        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-s022-rev-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        let cache = StageCacheManager(rootDirectory: tmpRoot)
        let jobUID = UUID()
        try cache.saveTranslationRevisions([rev1, rev2], jobUID: jobUID)
        let loadedRevs = cache.loadTranslationRevisions(jobUID: jobUID)
        #expect(loadedRevs.count == 2)
    }
}

import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("S-034 Original-Language CC Reference & AI Polish Protocol")
struct OriginalCCAndPolishProtocolTests {
    @Test("Detects embedded Japanese text softsub over bitmap/forced tracks and skips Whisper via direct Stage 2.5 segments")
    func detectsEmbeddedOriginalCCAndAlignsLayers() throws {
        let probe = ProbedMediaInfo(
            videoCodec: "hevc",
            width: 1_920,
            height: 1_080,
            sampleAspectRatio: "1:1",
            displayAspectRatio: "16:9",
            frameRate: 23.976,
            durationSeconds: 1_440,
            audioTracks: [AudioTrackInfo(streamIndex: 1, audioIndex: 0, codecName: "aac", languageCode: "jpn", title: "Japanese", channels: 2, isDefault: true)],
            subtitleTracks: [
                SubtitleTrackInfo(streamIndex: 2, subtitleIndex: 0, codecName: "hdmv_pgs_subtitle", languageCode: "eng", title: "English PGS", isDefault: false, isForced: false),
                SubtitleTrackInfo(streamIndex: 3, subtitleIndex: 1, codecName: "ass", languageCode: "jpn", title: "Japanese Signs", isDefault: false, isForced: true),
                SubtitleTrackInfo(streamIndex: 4, subtitleIndex: 2, codecName: "ass", languageCode: "ja", title: "Japanese CC", isDefault: true, isForced: false),
            ]
        )

        let best = try #require(OriginalCCReferenceHelper.findBestEmbeddedOriginalSubtitleTrack(in: probe, sourceLanguage: "jpn"))
        #expect(best.subtitleIndex == 2)
        #expect(best.title == "Japanese CC")

        // Convert JP CC cues directly to Stage 1.5-compatible CachedSTTSegment without Whisper
        let jpCues = [
            SubCompareCue(index: 1, startMs: 1_000, endMs: 3_000, text: "早く行こう！"),
            SubCompareCue(index: 2, startMs: 4_000, endMs: 6_000, text: "了解だ！"),
        ]
        let sttSegments = OriginalCCReferenceHelper.cachedSTTSegments(from: jpCues, language: "jpn")
        #expect(sttSegments.count == 2)
        #expect(sttSegments[0].language == "jpn")
        #expect(sttSegments[0].text == "早く行こう！")

        // Align Stage 2.5 enriched layers onto SubCompareRows
        let enTrack = SubCompareTrack(
            slotIndex: 0,
            label: "Blu-ray",
            cues: [
                SubCompareCue(index: 1, startMs: 1_050, endMs: 2_950, text: "Let us go quickly!"),
                SubCompareCue(index: 2, startMs: 4_050, endMs: 5_950, text: "Roger that!"),
            ]
        )
        let (_, rows) = SubCompareAligner.align(tracks: [enTrack], anchorSlotIndex: 0, mode: .autoHybrid, autoEstimateOffsets: false)
        let enriched = [
            CachedEnrichedSTTSegment(
                id: sttSegments[0].id,
                startMs: 1_000,
                endMs: 3_000,
                language: "jpn",
                text: "早く行こう！",
                romanized: "Hayaku ikou!",
                englishTranslation: "Let's hurry up and go!"
            ),
            CachedEnrichedSTTSegment(
                id: sttSegments[1].id,
                startMs: 4_000,
                endMs: 6_000,
                language: "jpn",
                text: "了解だ！",
                romanized: "Ryoukai da!",
                englishTranslation: "Understood!"
            ),
        ]

        let aligned = OriginalCCReferenceHelper.alignReferenceLayers(rows: rows, enrichedSegments: enriched)
        #expect(aligned[0].originalCC == "早く行こう！")
        #expect(aligned[0].romaji == "Hayaku ikou!")
        #expect(aligned[0].aiTranslation == "Let's hurry up and go!")
        #expect(aligned[1].romaji == "Ryoukai da!")
    }

    @Test("Live Swift -> Python polish_line rejects CJK leak, retries automatically, and returns English + Romaji-only suggestions")
    func liveWorkerPolishLineEnforcesEnglishRomajiOnly() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let workerDir = repoRoot.appendingPathComponent("worker")
        let pythonPath = workerDir.appendingPathComponent(".venv/bin/python").path
        guard FileManager.default.isExecutableFile(atPath: pythonPath) else {
            return
        }

        let launch = WorkerLaunchConfiguration(
            executablePath: pythonPath,
            arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
            workingDirectory: workerDir
        )

        let leakMock = #"{"suggestions":[{"text":"Hurry up!","tone":"Natural","note":"Matches 早く行こう!"}]}"#
        let cleanMock = #"{"suggestions":[{"text":"Hurry up, let's go!","tone":"Natural","note":"Matches 'Hayaku ikou!' ('Let's hurry!') naturally."},{"text":"Move it!","tone":"Concise","note":"Punchy wording for tight pacing."}]}"#

        let payload = WorkerPolishLinePayload(
            engine: "geminiAPI",
            model: "gemini-4-hydrogen",
            sourceLanguage: "jpn",
            currentMasterText: "Let us go quickly!",
            candidateLines: [
                WorkerPolishCandidate(slotIndex: 0, label: "Blu-ray", text: "Let us go quickly!"),
                WorkerPolishCandidate(slotIndex: 1, label: "Fansub A", text: "Come on, hurry up!"),
            ],
            originalCC: "早く行こう！",
            romaji: "Hayaku ikou!",
            aiTranslation: "Let's hurry up and go!",
            toneHint: "Natural Spoken",
            mockResponses: [leakMock, cleanMock]
        )

        let execution = try await WorkerProcessClient.execute(
            request: .polishLine(payload),
            launch: launch,
            processBox: WorkerProcessBox()
        ) { _ in }

        let result = try #require(execution.terminalEvent.polishLineResult)
        #expect(result.retriedForScript == true)
        #expect(result.suggestions.count == 2)
        for suggestion in result.suggestions {
            #expect(!OriginalCCReferenceHelper.containsDisallowedNonLatinScript(suggestion.text))
            #expect(!OriginalCCReferenceHelper.containsDisallowedNonLatinScript(suggestion.tone))
            #expect(!OriginalCCReferenceHelper.containsDisallowedNonLatinScript(suggestion.note))
        }
    }
}

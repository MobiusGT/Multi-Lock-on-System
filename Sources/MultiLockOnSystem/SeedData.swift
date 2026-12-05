import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Deterministic sample dataset for `APP_SEED=1` (snapshots and self-tests).
/// Never runs against the user's real store.
enum SeedData {
    static func insertIfRequested(into model: AppModel) {
        guard ProcessInfo.processInfo.environment["APP_SEED"] == "1" else { return }
        guard Store.isOverridden else { return }
        let context = model.container.mainContext
        let existingJobs = (try? context.fetchCount(FetchDescriptor<ExtractionJob>())) ?? 0
        guard existingJobs == 0 else { return }

        let animePreset = ShowPreset(
            name: "Sample Anime — JPN",
            sourceLanguage: "jpn",
            hasTopZone: true,
            exclusionMaskCount: 1,
            styleSampleCount: 2,
            glossaryTerms: ["Lockon Stratos", "Ptolemaios", "Celestial Being", "GN Drive", "Veda", "Haros"]
        )
        let docPreset = ShowPreset(
            name: "Broadcast Doc — ENG",
            sourceLanguage: "eng",
            hasTopZone: false,
            exclusionMaskCount: 1,
            styleSampleCount: 1,
            glossaryTerms: ["Orbital Elevator", "Solar Array"]
        )
        context.insert(animePreset)
        context.insert(docPreset)

        let completedJob = ExtractionJob(
            title: "Episode_01_1080p_HEVC.mkv",
            sourcePath: "/Volumes/Media/SampleAnime/Episode_01_1080p_HEVC.mkv",
            status: .completed,
            selectedAudioTrackIndex: 0,
            selectedAudioTrackLabel: "Track 1 — Japanese (jpn, AAC 2.0)",
            presetName: animePreset.name,
            cueCount: 8,
            flaggedCount: 5,
            durationSeconds: 1440
        )
        let queuedJob = ExtractionJob(
            title: "Episode_02_1080p_HEVC.mkv",
            sourcePath: "/Volumes/Media/SampleAnime/Episode_02_1080p_HEVC.mkv",
            status: .queued,
            selectedAudioTrackIndex: 0,
            selectedAudioTrackLabel: "Track 1 — Japanese (jpn, AAC 2.0)",
            presetName: animePreset.name,
            cueCount: 0,
            flaggedCount: 0,
            durationSeconds: 1438
        )
        context.insert(completedJob)
        context.insert(queuedJob)

        let cues: [SubtitleCue] = [
            SubtitleCue(
                jobUID: completedJob.uid,
                index: 1,
                startMs: 12_400,
                endMs: 15_850,
                engineAText: "All targeting relays are online.",
                engineBText: "All targeting relays are online.",
                editedText: "All targeting relays are online.",
                isVerified: true,
                sttOriginal: "全照準リレー、オンライン。",
                sttRomanized: "Zen shoujun riree, onrain.",
                sttEnglish: "All targeting relays are online."
            ),
            SubtitleCue(
                jobUID: completedJob.uid,
                index: 2,
                startMs: 18_120,
                endMs: 21_400,
                engineAText: "l'll lock on to the upper array.",
                engineBText: "I'll lock on to the upper array.",
                editedText: "I'll lock on to the upper array.",
                flagReasons: ["OCR Mismatch"],
                sttOriginal: "上部アレイにロックオンする。",
                sttRomanized: "Joubu arei ni rokku on suru.",
                sttEnglish: "I'll lock on to the upper array."
            ),
            SubtitleCue(
                jobUID: completedJob.uid,
                index: 3,
                startMs: 24_900,
                endMs: 27_300,
                engineAText: "",
                engineBText: "Hold fire until Veda confirms.",
                editedText: "Hold fire until Veda confirms.",
                isMissingLineProbe: true,
                flagReasons: ["Missed-Line Probe"],
                sttOriginal: "ヴェーダが確認するまで撃つな。",
                sttRomanized: "Veeda ga kakunin suru made utsu na.",
                sttEnglish: "Hold fire until Veda confirms."
            ),
            SubtitleCue(
                jobUID: completedJob.uid,
                index: 4,
                startMs: 31_050,
                endMs: 34_600,
                engineAText: "- Clear the launch bay! - Copy that.",
                engineBText: "- Clear the launch bay!\n- Copy that.",
                editedText: "- Clear the launch bay!\n- Copy that.",
                isDualSpeaker: true,
                secondaryText: "Copy that.",
                flagReasons: ["Dual Speaker"],
                sttOriginal: "発進ベイを空けろ！了解。",
                sttRomanized: "Hasshin bei wo akero! Ryoukai.",
                sttEnglish: "Clear the launch bay! Copy that."
            ),
            SubtitleCue(
                jobUID: completedJob.uid,
                index: 5,
                startMs: 40_000,
                endMs: 42_500,
                zoneRaw: "top",
                engineAText: "CH-04 LIVE",
                engineBText: "CH-04 LIVE",
                editedText: "CH-04 LIVE",
                isNoise: true,
                flagReasons: ["Source Hardsub / Noise"]
            ),
            SubtitleCue(
                jobUID: completedJob.uid,
                index: 6,
                startMs: 48_200,
                endMs: 52_000,
                engineAText: "Ptolemaios entering low orbit.",
                engineBText: "Ptolemaios entering low orbit.",
                editedText: "Ptolemaios entering low orbit.",
                flagReasons: ["Unknown Term"],
                sttOriginal: "プトレマイオス、低軌道へ突入。",
                sttRomanized: "Putoremaiosu, teikidou e totsunyuu.",
                sttEnglish: "Ptolemaios entering low orbit."
            ),
            SubtitleCue(
                jobUID: completedJob.uid,
                index: 7,
                startMs: 56_800,
                endMs: 60_950,
                engineAText: "We're not retreating this time.",
                engineBText: "We're not retreating this time.",
                editedText: "We're not retreating this time.",
                isItalic: true,
                flagReasons: ["STT Meaning Divergence"],
                sttOriginal: "今回は絶対に退かない。",
                sttRomanized: "Konkai wa zettai ni hikanai.",
                sttEnglish: "This time we will never back down.",
                qaNote: "Spoken line emphasizes resolve ('never back down')."
            ),
            SubtitleCue(
                jobUID: completedJob.uid,
                index: 8,
                startMs: 64_100,
                endMs: 67_500,
                engineAText: "Targeting lock confirmed.",
                engineBText: "Targeting lock confirmed.",
                editedText: "Targeting lock confirmed.",
                isVerified: true,
                sttOriginal: "ターゲットロック確認。",
                sttRomanized: "Taagetto rokku kakunin.",
                sttEnglish: "Target lock confirmed."
            ),
        ]
        for cue in cues {
            context.insert(cue)
        }

        try? context.save()
        model.selectedJobUID = completedJob.uid
        model.selectedCueUID = cues[1].uid
        model.selectedPresetUID = animePreset.uid
        model.syncMenuState()

        // Seed one verified local model in /tmp test cache so Settings > Dependencies snapshots show both states.
        if let kotoba = LocalModelSpec.catalog.first {
            let dir = model.modelCache.rootDirectory.appending(path: kotoba.directoryName, directoryHint: .isDirectory)
            try? FileManager.default.removeItem(at: model.modelCache.rootDirectory)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? Data("{\"model_type\":\"whisper\"}".utf8).write(to: dir.appending(path: "config.json"))
            try? Data(repeating: 0x2A, count: 65_536).write(to: dir.appending(path: "weights.safetensors"))
            model.modelCache.refresh()
        }

        // Seed a ready /tmp test worker environment with audio + romanize installed so Max Accuracy shows ready
        // while switching to 100% Local Offline immediately flags missing mlx-vlm extra.
        if let bundledDir = model.workerSync.bundledDirectory,
           let bundledData = try? Data(contentsOf: bundledDir.appending(path: "worker-manifest.json")),
           var manifest = try? JSONDecoder().decode(WorkerManifest.self, from: bundledData)
        {
            let workerDir = model.workerSync.runtimeDirectory
            try? FileManager.default.removeItem(at: workerDir)
            try? FileManager.default.createDirectory(
                at: workerDir.appending(path: ".venv", directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )
            manifest.installedExtras = [WorkerExtra.audio.rawValue, WorkerExtra.romanize.rawValue]
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(manifest) {
                try? data.write(to: workerDir.appending(path: "worker-manifest.json"), options: .atomic)
            }
            model.workerSync.refreshStatus()
        }
    }
}

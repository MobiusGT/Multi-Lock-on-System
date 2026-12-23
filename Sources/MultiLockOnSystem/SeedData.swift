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
            bottomZone: .defaultBottomZone,
            topZone: .defaultTopZone,
            exclusionMasks: [
                ExclusionMask(
                    label: "Mask 1",
                    rect: NormalizedRect(x: 0.85, y: 0.03, width: 0.13, height: 0.08) // grid: ok normalized 0...1 video fraction
                ),
            ],
            styleSampleCount: 2,
            glossaryEntries: [
                ShowGlossaryEntry(term: "Lockon Stratos", readingOrAlias: "ロックオン・ストラトス", category: "Name"),
                ShowGlossaryEntry(term: "Ptolemaios", readingOrAlias: "プトレマイオス", category: "Place"),
                ShowGlossaryEntry(term: "Celestial Being", readingOrAlias: "ソレスタルビーイング", category: "Organization"),
                ShowGlossaryEntry(term: "GN Drive", readingOrAlias: "GNドライヴ", category: "Term"),
                ShowGlossaryEntry(term: "Veda", readingOrAlias: "ヴェーダ", category: "Term"),
                ShowGlossaryEntry(term: "Haro", readingOrAlias: "ハロ", category: "Name"),
            ]
        )
        let docPreset = ShowPreset(
            name: "Broadcast Doc — ENG",
            sourceLanguage: "eng",
            hasTopZone: false,
            bottomZone: .defaultBottomZone,
            topZone: .defaultTopZone,
            exclusionMasks: [
                ExclusionMask(
                    label: "Channel Bug",
                    rect: NormalizedRect(x: 0.03, y: 0.03, width: 0.14, height: 0.08) // grid: ok normalized 0...1 video fraction
                ),
            ],
            styleSampleCount: 1,
            glossaryEntries: [
                ShowGlossaryEntry(term: "Orbital Elevator", readingOrAlias: "軌道エレベーター", category: "Place"),
                ShowGlossaryEntry(term: "Solar Array", readingOrAlias: "太陽光発電システム", category: "Term"),
            ]
        )
        context.insert(animePreset)
        context.insert(docPreset)

        let ep1Tracks = [
            AudioTrackInfo(
                streamIndex: 1,
                audioIndex: 0,
                codecName: "aac",
                languageCode: "eng",
                title: "English Dub",
                channels: 2,
                isDefault: true
            ),
            AudioTrackInfo(
                streamIndex: 2,
                audioIndex: 1,
                codecName: "flac",
                languageCode: "jpn",
                title: "Japanese Original",
                channels: 2,
                isDefault: false
            ),
            AudioTrackInfo(
                streamIndex: 3,
                audioIndex: 2,
                codecName: "aac",
                languageCode: "jpn",
                title: "Cast Commentary",
                channels: 2,
                isDefault: false,
                isCommentary: true
            ),
        ]
        let ep2Tracks = [
            AudioTrackInfo(
                streamIndex: 1,
                audioIndex: 0,
                codecName: "aac",
                languageCode: "jpn",
                title: "Japanese Original",
                channels: 2,
                isDefault: true
            ),
        ]

        let completedJob = ExtractionJob(
            title: "Episode_01_1080p_HEVC.mkv",
            sourcePath: "/Volumes/Media/SampleAnime/Episode_01_1080p_HEVC.mkv",
            status: .completed,
            selectedAudioTrackIndex: 1,
            selectedAudioTrackLabel: ep1Tracks[1].displayLabel,
            probedAudioTracks: ep1Tracks,
            presetUID: animePreset.uid,
            presetName: animePreset.name,
            cueCount: 8,
            flaggedCount: 5,
            durationSeconds: 1440,
            videoCodec: "hevc",
            videoWidth: 1920,
            videoHeight: 1080,
            sampleAspectRatio: "1:1",
            displayAspectRatio: "16:9",
            frameRate: 23.976
        )
        let queuedJob = ExtractionJob(
            title: "Episode_02_1080p_HEVC.mkv",
            sourcePath: "/Volumes/Media/SampleAnime/Episode_02_1080p_HEVC.mkv",
            status: .queued,
            selectedAudioTrackIndex: 0,
            selectedAudioTrackLabel: ep2Tracks[0].displayLabel,
            probedAudioTracks: ep2Tracks,
            presetUID: animePreset.uid,
            presetName: animePreset.name,
            cueCount: 0,
            flaggedCount: 0,
            durationSeconds: 1438,
            videoCodec: "hevc",
            videoWidth: 1920,
            videoHeight: 1080,
            sampleAspectRatio: "1:1",
            displayAspectRatio: "16:9",
            frameRate: 23.976
        )
        let vobSubJob = ExtractionJob(
            title: "OVA_Special_01_VobSub.idx",
            sourcePath: "/Volumes/Media/SampleAnime/OVA_Special_01_VobSub.idx",
            status: .queued,
            selectedAudioTrackIndex: 0,
            selectedAudioTrackLabel: ep2Tracks[0].displayLabel,
            probedAudioTracks: ep2Tracks,
            presetUID: animePreset.uid,
            presetName: animePreset.name,
            cueCount: 0,
            flaggedCount: 0,
            durationSeconds: 1620,
            videoCodec: "mpeg2video",
            videoWidth: 720,
            videoHeight: 480,
            sampleAspectRatio: "32:27",
            displayAspectRatio: "16:9",
            frameRate: 29.97
        )
        vobSubJob.inputSourceKind = .vobSubPair
        vobSubJob.companionSubPath = "/Volumes/Media/SampleAnime/OVA_Special_01_VobSub.sub"
        vobSubJob.companionVideoPath = "/Volumes/Media/SampleAnime/OVA_Special_01_DVD.mkv"
        vobSubJob.dvdSubtitleStreamID = 0x20
        vobSubJob.dvdSubtitleTrackLabel = "Track 0 — English (0x20)"
        vobSubJob.autoExportOnCompletion = true
        vobSubJob.enableStage2VLM = true
        vobSubJob.enableAudioCrossCheck = true
        vobSubJob.cueCount = 2

        let pgsBlurayJob = ExtractionJob(
            title: "Movie_BD_Remux_1080p.mkv",
            sourcePath: "/Volumes/Media/SampleAnime/Movie_BD_Remux_1080p.mkv",
            status: .completed,
            selectedAudioTrackIndex: 1,
            selectedAudioTrackLabel: ep1Tracks[1].displayLabel,
            probedAudioTracks: ep1Tracks,
            presetUID: animePreset.uid,
            presetName: animePreset.name,
            cueCount: 2,
            flaggedCount: 0,
            durationSeconds: 5400,
            videoCodec: "hevc",
            videoWidth: 1920,
            videoHeight: 1080,
            sampleAspectRatio: "1:1",
            displayAspectRatio: "16:9",
            frameRate: 23.976
        )
        pgsBlurayJob.inputSourceKind = .mkvEmbeddedBitmap
        pgsBlurayJob.probedSubtitleTracks = [
            SubtitleTrackInfo(streamIndex: 3, subtitleIndex: 0, codecName: "hdmv_pgs_subtitle", languageCode: "eng", title: "Full Blu-ray PGS", isDefault: true, isForced: false),
            SubtitleTrackInfo(streamIndex: 4, subtitleIndex: 1, codecName: "hdmv_pgs_subtitle", languageCode: "eng", title: "Signs & Songs", isDefault: false, isForced: true),
            SubtitleTrackInfo(streamIndex: 5, subtitleIndex: 2, codecName: "hdmv_pgs_subtitle", languageCode: "jpn", title: "Japanese SDH", isDefault: false, isForced: false),
        ]
        pgsBlurayJob.selectedSubtitleTrackIndex = 0
        pgsBlurayJob.selectedSubtitleCodec = "hdmv_pgs_subtitle"
        pgsBlurayJob.dvdSubtitleTrackLabel = pgsBlurayJob.probedSubtitleTracks[0].displayLabel
        pgsBlurayJob.enableStage2VLM = true
        pgsBlurayJob.enableAudioCrossCheck = true

        completedJob.queueOrder = 1
        queuedJob.queueOrder = 2
        pgsBlurayJob.queueOrder = 3
        vobSubJob.queueOrder = 4
        context.insert(completedJob)
        context.insert(queuedJob)
        context.insert(vobSubJob)
        context.insert(pgsBlurayJob)

        let pgsCue1 = SubtitleCue(
            jobUID: pgsBlurayJob.uid,
            index: 1,
            startMs: 72_400,
            endMs: 75_100,
            zoneRaw: "bottom",
            engineAText: "All GN condensers are at full output.",
            engineBText: "All GN condensers are at full output.",
            editedText: "All GN condensers are at full output.",
            isVerified: true
        )
        pgsCue1.typesetBounds = NormalizedRect(x: 0.21, y: 0.83, width: 0.58, height: 0.08) // grid: ok normalized 0...1 fraction
        let pgsCue2 = SubtitleCue(
            jobUID: pgsBlurayJob.uid,
            index: 2,
            startMs: 76_200,
            endMs: 79_850,
            zoneRaw: "top",
            engineAText: "ORBITAL ELEVATOR — AFRICA TOWER",
            engineBText: "ORBITAL ELEVATOR — AFRICA TOWER",
            editedText: "ORBITAL ELEVATOR — AFRICA TOWER",
            isVerified: true
        )
        pgsCue2.isForced = true
        pgsCue2.isTypeset = true
        pgsCue2.typesetCategory = "sign"
        pgsCue2.typesetBounds = NormalizedRect(x: 0.24, y: 0.07, width: 0.52, height: 0.07) // grid: ok normalized 0...1 fraction
        context.insert(pgsCue1)
        context.insert(pgsCue2)

        let cue7 = SubtitleCue(
            jobUID: completedJob.uid,
            index: 7,
            startMs: 56_800,
            endMs: 60_950,
            engineAText: "We're not retreating this time.",
            engineBText: "We're not retreating this time.",
            editedText: "We're not retreating this time.",
            isItalic: true,
            flagReasons: ["STT Meaning Divergence", "Translation QA"],
            sttOriginal: "今回は絶対に退かない。",
            sttRomanized: "Konkai wa zettai ni hikanai.",
            sttEnglish: "This time we will never back down.",
            qaNote: "Spoken line emphasizes resolve ('never back down')."
        )
        cue7.qaFlagReason = "Japanese '絶対に退かない' carries stronger resolve than 'not retreating'."
        cue7.qaSuggestion = "This time, we will never back down."
        cue7.qaSuggestionIsAI = true

        let cue6 = SubtitleCue(
            jobUID: completedJob.uid,
            index: 6,
            startMs: 48_200,
            endMs: 52_000,
            zoneRaw: "top",
            engineAText: "ORBITAL RELAY — SECTOR 07",
            engineBText: "ORBITAL RELAY — SECTOR 07",
            editedText: "ORBITAL RELAY — SECTOR 07",
            flagReasons: ["Typeset", "Unknown Term"],
            sttOriginal: "プトレマイオス、低軌道へ突入。",
            sttRomanized: "Putoremaiosu, teikidou e totsunyuu.",
            sttEnglish: "Ptolemaios entering low orbit."
        )
        cue6.isTypeset = true
        cue6.typesetCategory = "sign"
        cue6.textColorHex = "#38BDF8"
        cue6.typesetBounds = NormalizedRect(x: 0.20, y: 0.06, width: 0.60, height: 0.08) // grid: ok normalized 0...1 video fraction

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
            cue6,
            cue7,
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
        insertSeasonConsistencySamples(into: context, animePreset: animePreset)

        try? context.save()
        model.selectedJobUID = completedJob.uid
        model.scrubTimestampByJob[completedJob.uid] = 18.120
        model.scrubTimestampByJob[queuedJob.uid] = 12.0
        model.selectedCueUID = cues[1].uid
        model.selectedPresetUID = animePreset.uid
        model.syncMenuState()

        // Seed real lossless PNG Target Style Samples in /tmp test assets so snapshots render crisp thumbnails.
        try? FileManager.default.removeItem(at: model.presetAssetsRootDirectory)
        if let regularFrame = SyntheticFrameRenderer.render(
            displayAspectRatio: 16.0 / 9.0,
            timestamp: 18.120,
            jobTitle: completedJob.title
        ), let secondFrame = SyntheticFrameRenderer.render(
            displayAspectRatio: 16.0 / 9.0,
            timestamp: 48.200,
            jobTitle: completedJob.title
        ) {
            model.captureStyleSample(
                from: regularFrame,
                zoneKind: .bottom,
                timestampSeconds: 18.120,
                label: "Regular • 00:18",
                for: animePreset.uid
            )
            model.captureStyleSample(
                from: secondFrame,
                zoneKind: .top,
                timestampSeconds: 48.200,
                label: "Top (\\an8) • 00:48",
                for: animePreset.uid
            )
            model.captureStyleSample(
                from: regularFrame,
                zoneKind: .bottom,
                timestampSeconds: 12.400,
                label: "Dialogue • 00:12",
                for: docPreset.uid
            )
        }

        // Seed resumable per-stage cache artifacts for Episode 1 so the Job Inspector displays
        // live Cached, Stale, and Pending badges without touching the user's real Application Support.
        let ep1Inputs = model.stageCacheInputs(for: completedJob)
        let ep1FP = StageCacheManager.computeFingerprints(inputs: ep1Inputs)
        let cachedStage1Cues = cues.map { cue in
            CachedStage1Cue(
                id: cue.uid,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zone: cue.zoneRaw == "top" ? .top : .bottom,
                rawText: cue.engineAText,
                cropFilename: String(format: "cue_%04d.png", cue.index),
                effectiveCropRect: cue.zoneRaw == "top" ? animePreset.topZone : animePreset.bottomZone
            )
        }
        let cachedSTT = cues.filter { !$0.sttOriginal.isEmpty }.map { cue in
            CachedSTTSegment(
                startMs: cue.startMs,
                endMs: cue.endMs,
                language: "jpn",
                text: cue.sttOriginal
            )
        }
        try? model.stageCache.saveStage1Cues(cachedStage1Cues, fingerprint: ep1FP.stage1, jobUID: completedJob.uid)
        try? model.stageCache.saveStage15STT(cachedSTT, fingerprint: ep1FP.stage15, jobUID: completedJob.uid)
        // Seed Stage 2 with a superseded fingerprint and realistic API usage telemetry so the Job Inspector
        // visibly demonstrates both Stale cache badges and compact per-episode token/request telemetry.
        try? model.stageCache.saveJSONArtifact(
            ["model": "previous-vlm"],
            for: .stage2VisionOCR,
            itemCount: cues.count,
            fingerprint: "superseded-vlm-fingerprint",
            jobUID: completedJob.uid,
            tokenUsage: StageTokenUsage(
                inputTokens: 18_400,
                cachedTokens: 11_200,
                outputTokens: 1_450,
                requestCount: 2,
                deduplicatedCues: 3
            )
        )
        try? model.stageCache.saveJSONArtifact(
            ["segments": cachedSTT.count],
            for: .stage25Enrichment,
            itemCount: cachedSTT.count,
            fingerprint: ep1FP.stage25,
            jobUID: completedJob.uid,
            tokenUsage: StageTokenUsage(
                inputTokens: 4_200,
                cachedTokens: 0,
                outputTokens: 1_120,
                requestCount: 1
            )
        )
        model.cacheRevision &+= 1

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

        // Seed a realistic 3-track Sub Compare session (Blu-ray, Fansub A, Streaming) for S-035 snapshots.
        let track1 = SubCompareTrack(
            slotIndex: 0,
            label: "Blu-ray",
            sourcePath: "/Volumes/Media/SampleAnime/Episode_01_BD.ass",
            cues: [
                SubCompareCue(index: 1, startMs: 72_400, endMs: 75_300, text: "Lockon Stratos, sniping the targets!"),
                SubCompareCue(index: 2, startMs: 76_100, endMs: 79_200, text: "Ptolemaios is entering the combat zone."),
                SubCompareCue(index: 3, startMs: 80_000, endMs: 83_100, text: "All GN Drives are operating at full output."),
                SubCompareCue(index: 4, startMs: 84_000, endMs: 86_900, text: "Haro, switch to evasive pattern Delta."),
            ]
        )
        let track2 = SubCompareTrack(
            slotIndex: 1,
            label: "Fansub A",
            sourcePath: "/Volumes/Media/SampleAnime/Episode_01_FansubA.ass",
            cues: [
                SubCompareCue(index: 1, startMs: 72_420, endMs: 75_320, text: "Lockon Stratos, sniping the targets!"),
                SubCompareCue(index: 2, startMs: 76_180, endMs: 79_150, text: "The Ptolemaios is moving into the battle zone."),
                SubCompareCue(index: 3, startMs: 80_050, endMs: 83_050, text: "Every GN Drive is pushing maximum output!"),
                SubCompareCue(index: 4, startMs: 84_020, endMs: 86_880, text: "Haro, engage evasive maneuver Delta."),
            ]
        )
        let track3 = SubCompareTrack(
            slotIndex: 2,
            label: "Streaming",
            sourcePath: "/Volumes/Media/SampleAnime/Episode_01_Web.srt",
            cues: [
                SubCompareCue(index: 1, startMs: 72_600, endMs: 75_050, text: "Lockon Stratos, sniping the targets!"),
                // One wrong letter and one other mark, to show the exact characters of a small difference
                SubCompareCue(index: 2, startMs: 76_250, endMs: 79_000, text: "Ptolemalos is entering the combat zone!"),
                // Intentionally omits Cue 3 to showcase Missing in Track status cleanly
                SubCompareCue(index: 3, startMs: 84_150, endMs: 86_700, text: "Haro, Switch to evasive pattern Delta."),
            ]
        )
        let jpCC = [
            SubCompareCue(index: 1, startMs: 72_400, endMs: 75_250, text: "ロックオン・ストラトス、目標を狙い撃つ！"),
            SubCompareCue(index: 2, startMs: 76_100, endMs: 79_150, text: "プトレマイオス、戦闘宙域に突入します。"),
            SubCompareCue(index: 3, startMs: 80_000, endMs: 83_050, text: "全GNドライヴ、最大出力で稼働中。"),
            SubCompareCue(index: 4, startMs: 84_000, endMs: 86_850, text: "ハロ、回避パターン・デルタへ移行しろ。"),
        ]
        let enrichedJP = [
            CachedEnrichedSTTSegment(
                startMs: 72_400, endMs: 75_250, language: "jpn",
                text: "ロックオン・ストラトス、目標を狙い撃つ！",
                romanized: "Rokkuon Sutoratosu, mokuhyou wo neraiutsu!",
                englishTranslation: "Lockon Stratos, taking aim and firing on the targets!"
            ),
            CachedEnrichedSTTSegment(
                startMs: 76_100, endMs: 79_150, language: "jpn",
                text: "プトレマイオス、戦闘宙域に突入します。",
                romanized: "Putoremaiosu, sentou chuuiki ni totsunyuu shimasu.",
                englishTranslation: "Ptolemaios is entering the combat sector."
            ),
            CachedEnrichedSTTSegment(
                startMs: 80_000, endMs: 83_050, language: "jpn",
                text: "全GNドライヴ、最大出力で稼働中。",
                romanized: "Zen GN Doraivu, saidai shutsuryoku de kadouchuu.",
                englishTranslation: "All GN Drives are running at maximum output."
            ),
            CachedEnrichedSTTSegment(
                startMs: 84_000, endMs: 86_850, language: "jpn",
                text: "ハロ、回避パターン・デルタへ移行しろ。",
                romanized: "Haro, kaihi pataan Deruta e ikou shiro.",
                englishTranslation: "Haro, switch over to evasive pattern Delta."
            ),
        ]

        model.subCompareSessionTitle = "Episode_01_1080p_HEVC"
        model.subCompareTracks = [track1, track2, track3]
        model.subCompareAnchorSlot = 0
        model.subCompareOriginalCCCues = jpCC
        model.subCompareOriginalCCSourceLabel = "Embedded ASS (jpn) (4 lines)"
        model.subCompareSceneCutMs = [72_400, 76_100, 80_000, 84_000]
        model.subCompareVideoURL = URL(fileURLWithPath: "/Volumes/Media/SampleAnime/Episode_01_1080p_HEVC.mkv")
        model.realignSubCompareTracks(autoEstimateOffsets: false, preserveMasterEdits: false)
        model.subCompareRows = OriginalCCReferenceHelper.alignReferenceLayers(
            rows: model.subCompareRows,
            enrichedSegments: enrichedJP
        )
        if model.subCompareRows.indices.contains(1) {
            let row2ID = model.subCompareRows[1].id
            model.subCompareSelectedRowID = row2ID
            model.subComparePolishSuggestions[row2ID] = [
                LinePolishSuggestion(
                    text: "The Ptolemaios is entering the combat zone.",
                    tone: "Natural",
                    note: "Smooth military bridge phrasing matching 'sentou chuuiki ni totsunyuu shimasu'."
                ),
                LinePolishSuggestion(
                    text: "Ptolemaios entering combat sector!",
                    tone: "Concise",
                    note: "Tighter 34-char readout for rapid bridge pacing."
                ),
            ]
        }
        model.subComparePlayer.setPreviewState(
            videoTitle: "Episode_01_1080p_HEVC.mkv",
            currentMs: 76_100,
            durationMs: 1_440_000,
            isPlaying: false
        )
        insertKaraokeSample(into: model, job: completedJob)
    }

    /// S-057 (11C-3a-2): original Full-size lyrics with a 4-line TV cut on Episode_01's media and OP span.
    /// Lives only in Karaoke workspace state, so Episode_01's 8 cues and probed chapters stay unchanged.
    private static func insertKaraokeSample(into model: AppModel, job: ExtractionJob) {
        typealias Mora = (text: String, romaji: String, space: Bool)
        func line(
            _ index: Int, source: Int, stanza: Int, startMs: Int, endMs: Int, text: String, japanese: String,
            translation: String, timing: KaraokeTimingSource, anchor: Double?,
            morae: [Mora], ruby: [(base: String, reading: String, kind: KaraokeRubyKind, first: Int, count: Int)]
        ) -> KaraokeLine {
            var syllables = morae.map { KaraokeSyllable(text: $0.text, romaji: $0.romaji, spaceBefore: $0.space) }
            for (r, span) in ruby.enumerated() {
                for k in span.first..<(span.first + span.count) { syllables[k].rubyIndex = r }
            }
            let total = KaraokeEngine.centiseconds(endMs) - KaraokeEngine.centiseconds(startMs)
            for (k, cs) in KaraokeEngine.fittedDurations(syllables, totalCs: total).enumerated() {
                syllables[k].durationCs = cs
            }
            return KaraokeLine(
                index: index, sourceIndex: source, stanza: stanza, startMs: startMs, endMs: endMs,
                text: text, japanese: japanese, romaji: AppModel.joinedKaraokeRomaji(syllables),
                translation: translation, syllables: syllables,
                rubySpans: ruby.map {
                    KaraokeRubySpan(base: $0.base, reading: $0.reading, kind: $0.kind, firstSyllable: $0.first, syllableCount: $0.count)
                },
                timingSource: timing, anchorScore: anchor
            )
        }

        let lines = [
            line(0, source: 0, stanza: 0, startMs: 12_000, endMs: 15_200,
                 text: "夜明け(よあけ)の空に", japanese: "夜明けの空に", translation: "Into the sky at dawn",
                 timing: .asrWords, anchor: 0.92,
                 morae: [("よ", "yo", false), ("あ", "a", false), ("け", "ke", false), ("の", "no", true),
                         ("そ", "so", true), ("ら", "ra", false), ("に", "ni", true)],
                 ruby: [("夜明け", "よあけ", .ruby, 0, 3), ("空", "そら", .reading, 4, 2)]),
            line(1, source: 1, stanza: 0, startMs: 15_400, endMs: 18_600,
                 text: "君の声が響く", japanese: "君の声が響く", translation: "Your voice rings out",
                 timing: .asrWords, anchor: 0.88,
                 morae: [("き", "ki", false), ("み", "mi", false), ("の", "no", true), ("こ", "ko", true),
                         ("え", "e", false), ("が", "ga", true), ("ひ", "hi", true), ("び", "bi", false), ("く", "ku", false)],
                 ruby: [("君", "きみ", .reading, 0, 2), ("声", "こえ", .reading, 3, 2), ("響", "ひび", .reading, 6, 2)]),
            line(2, source: 4, stanza: 1, startMs: 18_800, endMs: 22_000,
                 text: "光を追いかけて", japanese: "光を追いかけて", translation: "Chasing after the light",
                 timing: .asrSegment, anchor: 0.74,
                 morae: [("ひ", "hi", false), ("か", "ka", false), ("り", "ri", false), ("を", "o", true),
                         ("お", "o", true), ("い", "i", false), ("か", "ka", false), ("け", "ke", false), ("て", "te", false)],
                 ruby: [("光", "ひかり", .reading, 0, 3), ("追", "お", .reading, 4, 1)]),
            line(3, source: 5, stanza: 1, startMs: 22_200, endMs: 26_000,
                 text: "未来(あした)へ行こう", japanese: "未来へ行こう", translation: "Let's head toward tomorrow",
                 timing: .estimated, anchor: nil,
                 morae: [("あ", "a", false), ("し", "shi", false), ("た", "ta", false), ("へ", "e", true),
                         ("い", "i", true), ("こ", "ko", false), ("う", "u", false)],
                 ruby: [("未来", "あした", .ateji, 0, 3), ("行", "い", .reading, 4, 1)]),
        ]
        let document = KaraokeDocument(
            requestedCutMode: .auto,
            detectedCutMode: .tvSize,
            resolvedCutMode: .tvSize,
            lyricsCoverage: .fullSize,
            detectionConfidence: 0.86,
            detectionReason: "Song span is 90 s and transcript anchors cover 4 of 6 lyric lines",
            songStartMs: 0,
            songEndMs: 90_000,
            sourceLineCount: 6,
            selectedLineIndices: [0, 1, 4, 5],
            asrAnchoredLineCount: 3,
            romanizationBackend: "cutlet",
            warnings: ["Lyric 6 had no transcript anchor, so its timing was estimated from the surrounding lines."],
            lines: lines
        )

        model.karaokeJobUID = job.uid
        model.karaokeVideoURL = URL(fileURLWithPath: job.sourcePath)
        model.karaokeMediaTitle = job.title
        model.karaokeVideoWidth = job.videoWidth
        model.karaokeVideoHeight = job.videoHeight
        model.karaokeChapters = [
            MultiLockOnSystemKit.MediaChapter(id: 0, title: "Opening", startMs: 0, endMs: 90_000, kind: .opening),
            MultiLockOnSystemKit.MediaChapter(id: 1, title: "Part A", startMs: 90_000, endMs: 690_000, kind: .other),
            MultiLockOnSystemKit.MediaChapter(id: 2, title: "Ending", startMs: 1_350_000, endMs: 1_440_000, kind: .ending),
        ]
        model.setKaraokeSongSpan(startMs: 0, endMs: 90_000)
        model.karaokeLyricsText = """
        夜明け(よあけ)の空に
        君の声が響く
        風が歌う
        星を数えて

        光を追いかけて
        未来(あした)へ行こう
        """
        model.karaokeTranslationText = """
        Into the sky at dawn
        Your voice rings out
        The wind sings
        Counting the stars
        Chasing after the light
        Let's head toward tomorrow
        """
        model.karaokePreviewPlayer.setPreviewState(
            videoTitle: job.title,
            currentMs: 15_400,
            durationMs: 1_440_000,
            isPlaying: false
        )
        model.applyKaraokeDocument(document, mediaPath: job.effectiveMediaPath)
        model.karaokeSelectedLineIndex = 1
        model.karaokeStatusMessage = nil
    }

    /// S-055 (11C-2b): two more completed episodes, one on a second fansub Show Preset that shares the
    /// Show Glossary, so Season Consistency shows deterministic glossary, honorifics, QC and font drift.
    /// `SelfTest` audits this same season and uses the returned records to clean up.
    @discardableResult
    static func insertSeasonConsistencySamples(
        into context: ModelContext, animePreset: ShowPreset
    ) -> (fansubPreset: ShowPreset, jobUIDs: [UUID]) {
        let fansubPreset = ShowPreset(
            name: "Sample Anime — JPN (Fansub B)",
            sourceLanguage: "jpn",
            hasTopZone: false,
            bottomZone: .defaultBottomZone,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            glossaryEntries: [
                ShowGlossaryEntry(term: "Lockon Stratos", readingOrAlias: "ロックオン・ストラトス", category: "Name"),
                ShowGlossaryEntry(term: "Ptolemaios", readingOrAlias: "プトレマイオス", category: "Place"),
                ShowGlossaryEntry(term: "Celestial Being", readingOrAlias: "ソレスタルビーイング", category: "Organization"),
                ShowGlossaryEntry(term: "Veda", readingOrAlias: "ヴェーダ", category: "Term"),
                ShowGlossaryEntry(term: "Haro", readingOrAlias: "ハロ", category: "Name"),
            ]
        )
        fansubPreset.honorificsPolicy = .drop
        fansubPreset.assFontName = "Trebuchet MS"
        context.insert(fansubPreset)

        var jobUIDs: [UUID] = []
        func episode(_ number: Int, preset: ShowPreset, queueOrder: Int, lines: [(Int, Int, String)]) {
            let job = ExtractionJob(
                title: String(format: "Episode_%02d_1080p_HEVC.mkv", number),
                sourcePath: String(format: "/Volumes/Media/SampleAnime/Episode_%02d_1080p_HEVC.mkv", number),
                status: .completed,
                presetUID: preset.uid,
                presetName: preset.name,
                cueCount: lines.count,
                flaggedCount: 0,
                durationSeconds: 1440,
                videoCodec: "hevc",
                videoWidth: 1920,
                videoHeight: 1080,
                sampleAspectRatio: "1:1",
                displayAspectRatio: "16:9",
                frameRate: 23.976
            )
            job.queueOrder = queueOrder
            context.insert(job)
            jobUIDs.append(job.uid)
            for (offset, line) in lines.enumerated() {
                context.insert(SubtitleCue(
                    jobUID: job.uid,
                    index: offset + 1,
                    startMs: line.0,
                    endMs: line.1,
                    engineAText: line.2,
                    engineBText: line.2,
                    editedText: line.2,
                    isVerified: true
                ))
            }
        }

        // Ptolemaeos drift, casing drift, a mixed honorific, a too-fast line and two flash cues.
        episode(3, preset: animePreset, queueOrder: 5, lines: [
            (10_000, 13_200, "Setsuna-san, the Ptolemaeos is changing course."),
            (14_000, 17_000, "Setsuna-san, hold position near Veda's relay."),
            (18_000, 21_000, "celestial being will not back down."),
            (22_000, 23_400, "Haro says every GN condenser is overloading, so reroute the output through the backup array right now!"),
            (24_000, 24_300, "Go!"),
            (25_000, 25_350, "Now!"),
            (26_000, 29_000, "The Ptolemaeos crew is standing by."),
            (30_000, 33_000, "Setsuna, fall back to the hangar."),
        ])
        // Drop Honorifics policy and Trebuchet MS styles differ from the rest of the season.
        episode(4, preset: fansubPreset, queueOrder: 6, lines: [
            (10_000, 13_000, "Setsuna, the Ptolemaeos needs cover fire."),
            (14_000, 17_500, "Setsuna-san, Veda confirms the window."),
            (18_500, 21_500, "Lockon Stratos is lining up the shot."),
        ])
        return (fansubPreset, jobUIDs)
    }
}

# File Map

Read this first to find an area, open its map, then look symbols up with `swift-lsp` or a search inside of that file. When you add, move, rename or remove a file, update its row in the same commit. One row per area, no change history, 70 lines at most here.

| Map | What is in it |
| --- | --- |
| [Kit](file-maps/kit.md) | `Sources/MultiLockOnSystemKit/`: engines, exporters, solvers and formats in pure Swift, and their tests. `Sources/CLua51/`: Lua for karaoke templates |
| [App](file-maps/app.md) | `Sources/MultiLockOnSystem/`: pages, sheets, `AppModel`, design tokens and DesignKit, and their tests |
| [Worker](file-maps/worker.md) | `worker/src/multi_lock_on_system_worker/`: the Python commands, and their tests |

## Where to start

| Area | First files | Behind them |
| --- | --- | --- |
| Lines, their text and undo | `AppModel+CueEditing`, `CueEditHistory` · [App](file-maps/app.md) | `CueMutationEngine` · [Kit](file-maps/kit.md) |
| Sub Review: rows and views | `STTCompareView`, `STTCompareRows`, `STTCompareClassic` · [App](file-maps/app.md) | `CueListOrderEngine` · [Kit](file-maps/kit.md) |
| Sub Review: video and live subtitle | `STTCompareGallery`, `LineSubtitles` · [App](file-maps/app.md) | `SubtitleExporter` · [Kit](file-maps/kit.md) |
| Sub Review: timing tools and spectrogram | `SubReviewTools`, `SubReviewToolControls` · [App](file-maps/app.md) | `CueTimingTools`, `SpectrogramTiles` · [Kit](file-maps/kit.md) |
| Karaoke: fixed stage, Lyrics, Style and Lines | `KaraokeView`, `KaraokeStageTools`, `KaraokeAnimations` · [App](file-maps/app.md) | `KaraokeEngine`, `KaraokeStyling` · [Kit](file-maps/kit.md) |
| Karaoke: effects library | `KaraokeAnimationLibraryView`, `KaraokeCustomizerView`, `KaraokeSlotEditors` · [App](file-maps/app.md) | `KaraokeCuratedPresets`, `KaraokeAnimationLibrary`, `KaraokeLineAnimator`, `KaraokeEventBudget` · [Kit](file-maps/kit.md) |
| Karaoke: signature effects, handoffs, paired tracks and moving gradients | `KaraokeSignatureEditor`, `KaraokeTransitionEditor`, `KaraokeGradientEditor` · [App](file-maps/app.md) | `KaraokeSignatureFX`, `KaraokeLineTransitions`, `KaraokeTransitionStages`, `KaraokeGradientMotion` · [Kit](file-maps/kit.md) |
| Karaoke: Song Blocks and templates | `KaraokeSongs`, `KaraokeSongCards` · [App](file-maps/app.md) | `ImportedKaraokeBlockEngine`, `KaraokeTemplatePreset`, `KaraokeLuaRuntime` · [Kit](file-maps/kit.md) |
| Karaoke: tap timing, beats, notes and effects that follow the sound | `KaraokeTimingStrip`, `KaraokeTimingSession`, `KaraokeSound` · [App](file-maps/app.md) | `KaraokeTapRecorder`, `KaraokeAudioAnalysis`, `KaraokeAudioReactive` · [Kit](file-maps/kit.md) |
| Karaoke: vocalists, kanji, placement and `.gatx` presets | `KaraokeVocalists`, `KaraokeKanjiTimerSheet`, `KaraokePresetSharing` · [App](file-maps/app.md) | `KaraokeVocalistStyling`, `KaraokeKanjiTimer`, `KaraokeGATXCodec` · [Kit](file-maps/kit.md) |
| Karaoke: icons, pictures as icons and the bouncing guide | `KaraokeIconShelf`, `KaraokeIconImportSheet`, `KaraokeIconRow` · [App](file-maps/app.md) | `KaraokeImageVectorImporter`, `KaraokeBuiltInIcons`, `KaraokeBouncingGuide` · [Kit](file-maps/kit.md) |
| Karaoke: syllables and the Karaoke Pipeline | `SyllableDividers`, `AppModel+SyllableTiming`, `KaraokePipeline` · [App](file-maps/app.md) | `KaraokeSyllableEditing`, `KaraokePipelineConfiguration`, `WorkerProtocol+V130` · [Kit](file-maps/kit.md) |
| Flagged Review | `FlaggedReviewView` · [App](file-maps/app.md) | `ShowNoiseRules` · [Kit](file-maps/kit.md) |
| Sub Compare | `SubCompareView`, `AppModel+SubCompare` · [App](file-maps/app.md) | `SubCompareEngine` · [Kit](file-maps/kit.md) |
| Timing Fixer | `TimingFixerView` · [App](file-maps/app.md) | `SubtitleTimingAuditEngine` · [Kit](file-maps/kit.md) |
| Theater QC | `TheaterQCView` · [App](file-maps/app.md) | `TheaterQCEngine` · [Kit](file-maps/kit.md) |
| Capture, queue and Stage 1 | `CaptureQueueView`, `Stage1Runner` · [App](file-maps/app.md) | `FFmpegStage1Pipeline` · [Kit](file-maps/kit.md) |
| Bitmap subtitles | `BitmapSubsView` · [App](file-maps/app.md) | `PGSBitmapEncoder` · [Kit](file-maps/kit.md) |
| Speech and OCR stages | `Stage15Runner`, `Stage2Runner` · [App](file-maps/app.md) | `stage15_stt.py`, `stage2_ocr.py` · [Worker](file-maps/worker.md) |
| AI drafts and translation | `AIDraftsView`, `SubtitleTranslatorWorkspaceView` · [App](file-maps/app.md) | `ai_draft.py`, `subtitle_translator.py` · [Worker](file-maps/worker.md) |
| Presets, series and season | `PresetsGlossaryView`, `SeriesSetupSheetView` · [App](file-maps/app.md) | `SeasonIntelligenceEngine` · [Kit](file-maps/kit.md) |
| Export and mastering | `ExportSheetView`, `AppModel+Export` · [App](file-maps/app.md) | `SubtitleExporter` (`ASSExporter`), `MasteringOperationsEngine` · [Kit](file-maps/kit.md) |
| Projects and checkpoints | `AppModel+ProjectArchive`, `AppModel+ZGMFX` · [App](file-maps/app.md) | `ProjectArchiveEngine`, `ZGMFXBundle`, `EpisodeCheckpointEngine` · [Kit](file-maps/kit.md) |
| Player and zoom | `PsychoFramePlayerController`, `VideoZoom` · [App](file-maps/app.md) | `VideoFrameTimeline` · [Kit](file-maps/kit.md) |
| Settings, engines and worker | `SettingsView`, `EngineManager` · [App](file-maps/app.md) | `WorkerProtocol`, `EngineRegistry` · [Kit](file-maps/kit.md) |
| Onboarding and Field Guide | `OnboardingController`, `OnboardingWelcomeSheetView`, `MLSFieldGuideSheetView`, `OnboardingTips` · [App](file-maps/app.md) | `OnboardingSampleProjectFactory`, `OnboardingFieldGuideCatalog` · [Kit](file-maps/kit.md) |
| Tokens and shared controls | `UI/`, `DesignKit/` · [App](file-maps/app.md) | `ClassicWorkspaceLayoutSolver` · [Kit](file-maps/kit.md) |
| Command line | `Sources/MLSCLI/MLSCLIMain.swift` | `MLSCLICommandEngine` · [Kit](file-maps/kit.md) |

## Tests

A test is named after what it checks: `XTests.swift` or `test_x.py` for file `X`. The maps name the suites that don't follow this.

| Folder | What runs there |
| --- | --- |
| `Tests/MultiLockOnSystemKitTests/` | The engines, without a window |
| `Tests/MultiLockOnSystemTests/` | Hosted views, the player and the app model |
| `worker/tests/` | The worker, with `pytest` |

## Repo root, tools and docs

| Area | Files |
| --- | --- |
| Contracts | `AGENTS.md` (rules), `CLAUDE.md`, `README.md`, `CLA.md`, `LICENSE`, `THIRD_PARTY_NOTICES.md` |
| Docs | `docs/FILE-MAP.md` and `docs/file-maps/`, `docs/BRIEF.md`, `docs/DESIGN.md`, `docs/GLOSSARY.md` (visible copy), `docs/STORIES.md`, `design/DESIGN-SYSTEM.md`, `design/KIT.md`, `docs/security_memory_audit_master_manifest.md`, `docs/audit-archive/` (`docs/reference/` and `/.llm-work-log.md` are local-only/gitignored) |
| Build and release | `Package.swift`, `Info.plist.in` (version), `build.sh`, `tools/check-bundle.sh`, `tools/entitlements.plist`, `tools/make_dmg.sh`, `tools/dmgbuild_settings.py`, `.github/workflows/ci.yml` and `release.yml` (manual only) |
| Checks | `tools/selftest.sh`, `tools/snap.sh` (including `stt-scroll`, `karaoke-scroll`, `workspace-scroll` and `karaoke-activity`), `tools/isolated-app.zsh` (own bundle ID and home), `tools/grid-lint.sh`, `tools/check-layout.swift` |
| Karaoke alignment benchmark | `tools/karaoke_bench.py`, `tools/test_karaoke_bench.py`, [protocol and results](karaoke-bench.md) |
| Icons | `Icon/source/`, `Icon/AppIcon.icon`, `Icon/AppIconActive.icon`, `Resources/`, `tools/make_icon.sh`, `tools/icon_review.sh`, `tools/icon_sheet.swift`, `tools/prepare_icon_assets.swift` |

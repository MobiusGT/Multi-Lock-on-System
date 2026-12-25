# File Map

Read this first to find a file, then look symbols up with `swift-lsp` or a search inside of that file. Names without an extension are `.swift` files of the folder in the heading, and `AppModel+X` is an extension of `AppModel`. **⚠ marks a file of 1,000 lines or more: read it by symbol or line range, never whole.** When you add, move, rename or remove a file, update its row in the same commit. One row per area, no change history, 100 lines at most.

## Kit: `Sources/MultiLockOnSystemKit/` (pure Swift, no SwiftUI)

| Area | Files (key symbols) |
| --- | --- |
| Export | `SubtitleExporter` ⚠ (`SRTExporter`, `VTTExporter`, `ASSExporter`, `SubtitleExportOptions`), `HonorificsExportEngine`, `MasterConsistencyAndASSMerge` ⚠ (OP/ED merge), `MasteringExportSupport`, `MasteringOperationsEngine` ⚠, `VerifiedMasterEngine`, `MKVMuxer`, `EpisodeExportRecordStore` |
| ASS styles, tags and fonts | `ASSStyleProfile`, `ASSEffectDescriptor`, `ASSFontInspector`, `ASSTagSafeReplaceEngine`, `StyleSampleStorage`, `SubtitleStrokeTemplate`, `RenderedWidthMeasureEngine` |
| Bitmap subtitles | `PGSBitmapEncoder` ⚠ (`.sup`), `NativeBitmapSubtitleAdapter`, `BitmapRoutingPolicy`, `SoftsubExtractor`, `SubtitleTrackBuilderEngine` |
| Text cleanup and QC | `SubtitleCleanupEngine`, `SubtitleHygieneEngine`, `SubtitleQCLinter`, `SubtitleQCFixEngine`, `SubtitleRewrapper`, `SubtitleNoiseFilter`, `ShowNoiseRules` (**Show Noise**), `RenderedSubtitleQCEngine` ⚠, `AppleSubtitleText`, `MissingLineDetector` |
| Lines and selections | `CueClusterer`, `CueCoalescingEngine`, `CueListOrderEngine` (list order), `CueMutationEngine` (`CueLockFlags`), `IntelligentCueSplitEngine`, `LineSelection`, `ProjectLockGuard`, `SongTag` (`SongSection`), `CueStillDescriptor`, `SelectiveReextractionEngine` |
| Times and frames | `SubtitleTime`, `SubtitleTimingAuditEngine`, `SubtitleTimingRefiner`, `TimingRecommendationEngine`, `FansubAutoTimingEngine`, `MagneticTimelineEngine`, `VideoFrameTimeline` (`FrameRange`), `VideoFrameTimelineLoader`, `STTCompareTimingDisplay`, `CueTimingTools` (`SceneCutSnapper`, `CueShift`, `PlayheadSplit`) |
| Audio and waveform | `AudioTrackExtractor`, `AudioWaveformExtractor`, `AudioWaveformDetail`, `AudioSpectrogram` (the transform), `SpectrogramTiles` (`SpectrogramTileStore`, `SpectrogramPalette`), `WaveformTranscriptIntervalBuilder`, `SectionPlaybackState`, `SoundEventSDHEngine`, `AcousticThemeFingerprint` |
| Layout solvers | `ClassicWorkspaceLayoutSolver` (panes and dividers of **Classic**), `GalleryLayoutSolver`, `FrameLightboxLayoutSolver` (`fitted`, `grid`), `RowStackLayout`, `STTCompareViewMode` |
| Capture and Stage 1 | `FFmpegFrameCommand`, `FFmpegStage1Pipeline`, `FFprobeParser`, `Stage1Watchdog`, `CropGeometry`, `CaptureZoneAutoDetector`, `CaptureZoneHitTester`, `DynamicSignTracker`, `TemporalMedianCompositor`, `TypesetSweepEngine`, `HDRColorSamplingSupport`, `SourcePreFlightEngine` ⚠, `SubtitleCoverageInspectorEngine` |
| Sources and imports | `BatchFolderScanner`, `BDMVSupport`, `SmartDropRouter`, `MediaRelinkEngine`, `BroadcastCaptionParser` ⚠, `SpreadsheetRoundTripEngine` ⚠, `AnimeCastImportEngine`, `BundledSampleProjectEngine`, `ExtractionNextStep` |
| OCR and STT stages | `Stage2EscalationHelper`, `Stage25EnrichmentEngine`, `Stage35TranslationQAEngine`, `OCRCorrectionMemoryEngine`, `JPCCAligner`, `OriginalCCReferenceHelper`, `STTLanguageHintHelper`, `ASRModelCapabilities`, `CharacterVoiceBankEngine` ⚠ |
| Sub Compare | `SubCompareEngine` ⚠, `SubCompareSessionStore`, `SubComparePDFExporter`, `FindReplaceTrackEngine`, `HonorificsSourceMatchEngine` |
| Translation and AI text | `SubtitleRelayTranslationEngine` ⚠, `RawSignTranslationEngine`, `DialoguePolisherHelpers`, `TranslatorNotesEngine`, `GlossaryRomanizationResolver`, `GlossarySpellcheckSupport`, `SpellcheckLanguageResolver` |
| Season and presets | `ShowSeries`, `ShowPresetFingerprint`, `SeasonIntelligenceEngine` ⚠, `SeasonConsistencyAggregator`, `SeasonProgressMatrixEngine`, `SeasonReleaseReportGenerator`, `SeasonSongMarks`, `SeasonThemeLyrics` (OP/ED reference lyrics), `SeasonThemeTemplateEngine`, `SeasonTranslationMemoryEngine` |
| Songs and chapters | `KaraokeEngine`, `KaraokeStyling` (`KaraokeStyle`, `CueKaraoke`, `KaraokeSyllabifier`), `ChapterHelper`, `ChapterMetadataEngine` ⚠ |
| Engines and models | `EngineRegistry`, `EngineReadiness`, `EngineShootoutEngine`, `GeminiModelCatalog`, `LocalLLMSupport`, `LocalModelChoices`, `LocalModelGate`, `LocalModelSections`, `ModelCacheScanner`, `ModelDownloadProgress`, `RemoteServerProfile`, `MemoryBudgetPolicy`, `MetalWiredLimitPlanner`, `MetalWiredLimitLeaseManager` |
| Worker and processes | `WorkerProtocol` ⚠ (commands, credential bindings), `WorkerProtocol+V130` (`align_karaoke_syllables`), `WorkerProcessClient` ⚠, `WorkerSyncPlan`, `LocalProcessBox`, `DependencyResolver`, `DependencyCommandBuilder`, `BoundedHTTP`, `KeychainStore` |
| Projects and files | `ProjectArchiveEngine` ⚠, `ProjectArchiveArtifacts`, `ProjectArchiveRestore`, `ProjectStorageLayout`, `ZGMFXBundle`, `SafeZipArchive`, `SafeFiles`, `StageCacheManager` ⚠, `EpisodeCheckpointEngine` ⚠ |
| Theater QC | `TheaterQCEngine` ⚠ |
| App logic without UI | `AppConstants`, `CommandPaletteEngine`, `KeyboardShortcutsCatalog`, `DiagnosticLogger` (rotating `app.log`, redaction), `DiagnosticReport`, `DockIconPolicy`, `SingleInstancePolicy`, `SpotlightIndexEngine` |
| CLI | `MLSCLICommandEngine` (`versionString`). Its entry point is `Sources/MLSCLI/MLSCLIMain.swift` |

## App: `Sources/MultiLockOnSystem/` (SwiftUI, MainActor default)

| Area | Files (key symbols) |
| --- | --- |
| App shell | `App`, `AppLaunch`, `ContentView`, `WorkspacePages`, `Models` ⚠ (`AppModel`, `playbackControllers`, `makePlayer`), `DataModels` ⚠ (`SubtitleCue`, `ExtractionJob`, `ShowPreset`), `MLSAppIntents`, `AppIconController`, `MenuBarMonitorView`, `NotificationService`, `CoreSpotlightIndexService`, `AppDiagnostics` (log and error banners) |
| Palette and shortcuts | `AppModel+CommandPalette`, `CommandPaletteSheetView`, `KeyboardShortcutsHUDView` (the `?` sheet) |
| Sub Review page | `STTCompareView` (`STTComparePage`, toolbar, **Display**, `LineChangeFollower`), `EpisodeLines` (the lines of the page, read again only when some come or go; `LoadedLineCount`), `STTCompareRows` (`STTCompareList`, `LineActions`, row bodies), `AppModel+STTCompare` (rows, line edits, tags, order), `ReviewContextRailView`, `HonorificsSourceBadge`, `SeasonMemorySuggestionCard` |
| Sub Review: Classic | `STTCompareClassic` (`ClassicPanes`, `ClassicRow`), `ClassicInlineEdit` (typing in a row) |
| Sub Review: video | `STTCompareGallery` (`LineVideoView`, filmstrip), `AppModel+STTGallery` (the shared line player), `LineSubtitles` (live `.ass` over the video), `CueStageView` (`CueStageText`), `CueFrameSheet` (**Frame & Subtitle**), `CueStillLoader` (filmstrip pictures), `AppModel+FrameTiming` |
| Sub Review: tools | `SubReviewTools` (state, menu mirror, scene cuts, snap, shift, split), `SubReviewToolControls` (buttons, menus, sheets, `LineSoundPanels`), `AppModel+SyllableTiming` (**Auto-Time Syllables**, karaoke styles) |
| Line edits and undo | `AppModel+CueEditing` (`PendingCueEdit`, `flushPendingCueEdits`), `CueEditHistory` (`CueBatchState`, `changeCues`), `AppModel+CombineLines`, `AppModel+Review` ⚠, `AppModel+Spelling`, `AppModel+ClearContents` |
| Flagged Review | `FlaggedReviewView` ⚠, `AppModel+ShowNoise`, `ShowNoiseViews`, `OnionSkinVerifyOverlay` |
| Sub Compare | `SubCompareView` ⚠, `AppModel+SubCompare` ⚠, `ConflictJudgeRunner` |
| Theater QC | `TheaterQCView` ⚠, `TheaterQCCueViews`, `AppModel+TheaterQC` ⚠, `AppModel+TheaterQCEditing`, `TheaterQCGameControllerService`, `PopOutPlayerWindowView` |
| Timing Fixer | `TimingFixerView` ⚠, `AppModel+TimingFixer` ⚠, `SubtitleTimingHeatmapStrip` |
| Capture & Queue | `CaptureQueueView` ⚠, `BatchQueuePanel`, `BatchFolderImportSheet`, `BDMVPlaylistPickerSheet` ⚠, `DVDTitlePickerSheet`, `CaptureZoneSampler`, `HDRColorEyedropperControls`, `SourcePreFlightService`, `SourcePreFlightSheetView`, `SubtitleCoverageInspectorSheetView`, `MediaProbeService`, `FrameScrubberService`; `AppModel+` `BatchQueue`, `BDMV`, `BitmapSources`, `CaptureZones`, `Jobs`, `MediaRelink`, `PreFlightAndCoverage` |
| Extraction stages | `Stage1Runner` ⚠, `Stage1BitmapRunner`, `Stage1Pulse`, `Stage1SignScan`, `Stage1TimingPass`, `Stage15Runner`, `Stage2Runner`, `Stage25Runner`, `Stage35Runner`, `VisionTextRecovery`, `StreamingProcessRunner`; `AppModel+` `Stage1Extraction`, `Stage2AndQA`, `StagePreparation`, `AudioEnrichment`, `SelectiveReextraction`; `SelectiveReextractionSheetView` |
| Bitmap Subs | `BitmapSubsView`, `ASSRasterToPGSService` |
| AI and translation | `AIDraftsView`, `AppModel+AIDrafts`, `DialoguePolisherView`, `LinePolishRunner`, `AppModel+DialoguePolisher`, `SubtitleTranslatorWorkspaceView`, `AppModel+SubtitleTranslator`, `RawSignTranslationSheetView`, `AppModel+RawSigns`, `TranslatorNotesPanelView`, `AppModel+TranslatorNotes`, `AppleFoundationModelsRunner`, `AppleSpeechAnalyzerRunner`, `AppleSubtitleTranslationService` |
| Karaoke and OP/ED | `KaraokeView` ⚠, `AppModel+Karaoke`, `ThemeLyricsViews`, `AppModel+ThemeLyrics`, `SeasonSongsSection`, `AppModel+SeasonSongs`, `SeasonThemeViews`, `AppModel+SeriesThemes` |
| Presets and season | `PresetsGlossaryView` ⚠, `PresetDrafts`, `AppModel+Presets` ⚠, `ASSStyleEditorSection`, `StyleSampleStripView`, `CharacterSheetSection` ⚠, `AnimeCastImportSheetView`, `AppModel+AnimeCastImport`, `OCRCorrectionMemorySection`, `SeriesSetupSheetView`, `SeriesEpisodesSection`, `AppModel+SeriesSetup`, `AppModel+SeriesNames`, `SeasonConsistencyPanel`, `AppModel+SeasonConsistency`, `SeasonProgressMatrixView`, `AppModel+SeasonProgress`, `SeasonAutoMasterSheetView`, `AppModel+AutoMaster` ⚠ |
| Speakers and sound | `EpisodeSpeakerAssignmentSheet`, `AppModel+CharacterVoiceBank`, `AudioClipPlayerService`, `SoundAnalysisSDHService` |
| Export | `ExportSheetView` ⚠, `ExportMasteringSections` ⚠, `AppModel+Export` ⚠, `RenderedSubtitleQCSheetView` ⚠, `QCFixItSheetView` |
| Text tools | `FindReplaceSheetView`, `SmartRewrapSheetView`, `SpreadsheetRoundTripSheetView`, `AppModel+SpreadsheetRoundTrip` |
| Projects | `ProjectArchiveSheetView`, `AppModel+ProjectArchive`, `ZGMFXSyncSheetView`, `AppModel+ZGMFX`, `EpisodeCheckpointsSheetView`, `AppModel+Checkpoints` |
| Engines and worker | `EngineManager`, `DependencyManager`, `ModelCacheManager`, `WorkerSyncService`, `EngineShootoutSheetView`, `Benchmark` |
| Settings | `SettingsView`; `UI/`: `EnginesSettings` ⚠, `DependenciesSettings` ⚠, `AppearanceSettings`, `RemoteServersSettingsSection`, `WiredLimitSettings` |
| Checks in the app | `SelfTest` ⚠, `SeedData`, `Snapshot` ⚠; `Snapshot+` `ModelsAndPresets`, `Series`, `STTClassic`, `STTEditing`, `STTFrames`, `STTScroll` (frame times), `STTStage` |

### Design: `UI/` and `DesignKit/`

| Area | Files (key symbols) |
| --- | --- |
| Tokens, `UI/` | `Theme` (`Palette`), `Surfaces` (`Surface`, status, sign and song colors), `Grid` (`Space`, probes), `Layout` (`LayoutMetric`), `Radius`, `Motion`, `Components` (`StatusTone`, `StatusBadge`), `QuietKeys`, `WindowBehavior` |
| Kit, `DesignKit/` | `KitTokens` (`KitInk`), `KitConfidence` (approvals), `KitGlass`, `KitMotion`, `KitGallery`, `VideoCropOverlay` |
| Player, `DesignKit/Components/` | `PsychoFramePlayerController` ⚠ (teardown, HDR, frame steps, live `.ass`), `PsychoFramePlayerView`, `VideoZoom` (zoom, pan and **Reset**) |
| Lists and rows | `ReusedRowList` (`ReusedRows`, `RowPart`, `KeptPart`, `SteadyPart`), `RowReorder` (`RowHandle`, `RowGrip`), `STTCompareCard`, `LineMarks`, `ReviewControls` (`CueReviewIndex`, `ReviewKey`), `SplitDivider`, `EpisodeNotice` |
| Text and tags | `SubtitleTextField`, `SpellcheckControls` (`SpellcheckIndex`), `SignAndHygieneControls` (`CueHygieneIndex`), `SongTagControls`, `FrameTimingControls`, `OCRDiffStrip` |
| Audio and pictures | `AudioWaveformStripView` ⚠ (`CueWaveformPanel`), `CueSpectrogramPanel` (`SceneCutTicks`), `AudioWaveformDetailViews`, `MagneticTimelineView`, `CachedCropImage` |

## Worker: `worker/src/multi_lock_on_system_worker/` (Python, `uv`)

| Area | Files |
| --- | --- |
| Requests and safety | `main.py` ⚠ (`handle_request()`), `protocol.py`, `credentials.py`, `provider_http.py`, `safety.py`, `diagnostics.py` (logging), `rate_limit.py`, `telemetry.py`, `run_manifest.py`, `prompts.py` |
| Models and memory | `mlx_vlm_session.py`, `mlx_lm_session.py`, `memory.py` (`configure_mlx_memory_policy()`), `model_download.py`, `gemini.py` (cached Gemini clients) |
| Speech | `stage15_stt.py` ⚠, `stt_reconcile.py`, `speaker_stitcher.py` ⚠, `vocal_isolation.py`, `selective_reextract.py` |
| Pictures and bitmaps | `stage2_ocr.py` ⚠, `raw_sign_ocr.py` ⚠, `contact_sheet.py`, `dvd_bitmap.py` ⚠, `pgs_bitmap.py` |
| Text and AI commands | `stage25_enrich.py`, `stage35_qa.py`, `line_polish.py`, `ai_draft.py`, `subtitle_translator.py`, `glossary_extractor.py`, `chapter_generator.py`, `conflict_judge.py`, `hepburn.py`, `honorifics.py`, `karaoke.py` |
| Mastering | `font_mastering.py`, `frame_timing.py`, `ass_hygiene.py` |

## Tests

A test is named after what it checks: `XTests.swift` or `test_x.py` for file `X`. The rows below name only the suites that don't follow this.

| Folder | Suites with another name |
| --- | --- |
| `Tests/MultiLockOnSystemKitTests/` (add `Tests`) | `ASSTagSafeReplaceAndQCFix`, `AudioWaveformDetailed`, `BitmapSubtitleRouting`, `CharacterVoiceBank`, `Diagnostics`, `EdgeClipAndClusterer`, `FrameLayoutSolver`, `HonorificsExport`, `JPCCAlignment`, `M7CacheAndSoftsub`, `M7StylingFindReplaceRecovery`, `MagneticTimeline`, `MasteringExportSuite`, `MetalWiredLimit`, `MissingLineDetectorSignSplit`, `MossSecondPass`, `OriginalCCAndPolishProtocol`, `PGSAndEmbeddedBitmap`, `PreM5Upgrades`, `ProjectStorageSeparation`, `SeasonProgressAndShortcuts`, `SignTagExport`, `Stage15STT`, `Stage1Refinement`, `Stage25Enrichment`, `Stage25HonorificRetention`, `Stage2Pipeline`, `Stage35QA`, `SubCompareDiff`, `SubComparePDFDiff`, `SubCompareSession`, `TheaterQCRangesAndProgress`, `TokenTelemetry`, `TypesetSweep` |
| `Tests/MultiLockOnSystemTests/` (add `Tests`; hosted views, player, app model) | `AppleNativeEngines`, `BDMVAndMediaRelink`, `CLIShortcutsSpotlightAndSample`, `CaptureZoneAndCueStill`, `CharacterVoiceBankApp`, `ClearContents`, `ClearSTTResults`, `CombineLines`, `CommandPalette`, `DarkPalette`, `DependencyModels`, `ExportReleaseNotesDefault`, `ExternalToolFallback`, `FindReplaceAndCastImport`, `FlaggedReviewFlow`, `GallerySelection`, `KaraokeSpelling`, `LocalModelTarget`, `ModelPicker`, `PatchNotesAndSpellcheck`, `PreFlightCoverageAndBroadcast`, `PreReleasePolish`, `PresetSaving`, `PsychoFramePlayer`, `RawSignAndHDREyedropper`, `ReelHomeIsolation`, `ReviewErgonomicsAndTheaterQoL`, `STTCompareEditingScreen`, `STTCompareEditing`, `STTCompareFrames`, `STTCompareInteraction`, `STTCompareMarks`, `STTCompareScroll`, `STTCompareStudio`, `STTGalleryVideo`, `SeasonMemoryAndIntelligence`, `SelectiveReextractionAndShootout`, `SeriesApp`, `ShortcutCheatSheet`, `ShowPresetBundleTypography`, `SignsAndSpeakerStyling`, `Stage1Sign`, `Stage1TimingAccuracy`, `Stage1VisionFallback`, `SubCompareEmptyComparison`, `SubCompareRealignmentSafety`, `SubReviewHeader`, `SubtitleRelayTranslator`, `TheaterQCInlineEdit`, `TheaterQCWindow`, `TranslatorNotesSpreadsheetAndArchive`, `VerifiedMasterAndRenderedQC`, `ZGMFXImport` |
| `worker/tests/` | `test_asr_guardrails`, `test_gemma4_ocr`, `test_mlx_memory_policy`, `test_mlx_speech_models`, `test_token_optimizations`, `test_vocal_isolation_and_reextract`, `test_worker_package`, `test_worker_reliability` |

## Repo root, tools and docs

| Area | Files |
| --- | --- |
| Contracts | `AGENTS.md` (rules), `CLAUDE.md`, `README.md`, `CLA.md`, `LICENSE`, `THIRD_PARTY_NOTICES.md` |
| Docs | `docs/BRIEF.md`, `docs/DESIGN.md`, `docs/GLOSSARY.md` (visible copy), `docs/STORIES.md`, `design/DESIGN-SYSTEM.md`, `design/KIT.md`, `docs/reference/` (`aegisub-waveform-and-timing.md`, `foss-mastering-and-timing.md`, `honorifics-lexicon.json`), `docs/security_memory_audit_master_manifest.md`, `docs/audit-archive/` |
| Build and release | `Package.swift`, `Info.plist.in` (version), `build.sh`, `tools/check-bundle.sh`, `tools/entitlements.plist`, `tools/make_dmg.sh`, `tools/dmgbuild_settings.py`, `.github/workflows/ci.yml` and `release.yml` (manual only) |
| Checks | `tools/selftest.sh`, `tools/snap.sh`, `tools/isolated-app.zsh` (own bundle ID and home), `tools/grid-lint.sh`, `tools/check-layout.swift` |
| Icons | `Icon/source/`, `Icon/AppIcon.icon`, `Icon/AppIconActive.icon`, `Resources/`, `tools/make_icon.sh`, `tools/icon_review.sh`, `tools/icon_sheet.swift`, `tools/prepare_icon_assets.swift` |

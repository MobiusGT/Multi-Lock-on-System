# File Map: App

`Sources/MultiLockOnSystem/`: SwiftUI, MainActor by default. Back to the [index](../FILE-MAP.md). Names without an extension are `.swift` files of the folder in the heading. ⚠ marks a file of 1,000 lines or more: read it by symbol or line range, never whole. `AppModel+X` is an extension of `AppModel`.

| Area | Files (key symbols) |
| --- | --- |
| App shell | `App`, `AppLaunch`, `ContentView`, `WorkspacePages`, `Models` ⚠ (`AppModel`, `playbackControllers`, `makePlayer`), `DataModels` ⚠ (`SubtitleCue`, `ExtractionJob`, `ShowPreset`), `MLSAppIntents`, `AppIconController`, `MenuBarMonitorView`, `NotificationService`, `CoreSpotlightIndexService`, `AppDiagnostics` (log and error banners) |
| Palette and shortcuts | `AppModel+CommandPalette`, `CommandPaletteSheetView`, `KeyboardShortcutsHUDView` (the `?` sheet) |
| Sub Review page | `STTCompareView` (`STTComparePage`, toolbar, **Display**, `LineChangeFollower`), `EpisodeLines` (the lines of the page, read again only when some come or go; `LoadedLineCount`), `STTCompareRows` (`STTCompareList`, `LineActions`, row bodies), `AppModel+STTCompare` (rows, line edits, tags, order), `ReviewContextRailView`, `HonorificsSourceBadge`, `SeasonMemorySuggestionCard` |
| Sub Review: Classic | `STTCompareClassic` (`ClassicPanes`, `ClassicRow`), `ClassicInlineEdit` (typing in a row) |
| Sub Review: video | `STTCompareGallery` (`LineVideoView`, `LineVideoOwner`, filmstrip), `AppModel+STTGallery` (the shared line player), `LineSubtitles` (live `.ass` over the video, **Subtitle on Video**), `CueStageView` (`CueStageText`), `CueFrameSheet` (**Frame & Subtitle**), `CueStillLoader` (filmstrip pictures), `AppModel+FrameTiming` |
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
| Karaoke and OP/ED | `KaraokeView` ⚠, `AppModel+Karaoke`, `KaraokeAnimations` (`KaraokeAnimationShelf`, saved combinations, `setKaraokeAnimation`, `drawKaraokeScript`), `KaraokeAnimationLibraryView` (presets, effects with sliders, `KaraokeAnimationSheet`), `ThemeLyricsViews`, `AppModel+ThemeLyrics`, `SeasonSongsSection`, `AppModel+SeasonSongs`, `SeasonThemeViews`, `AppModel+SeriesThemes` |
| Presets and season | `PresetsGlossaryView` ⚠, `PresetDrafts`, `AppModel+Presets` ⚠, `ASSStyleEditorSection`, `StyleSampleStripView`, `CharacterSheetSection` ⚠, `AnimeCastImportSheetView`, `AppModel+AnimeCastImport`, `OCRCorrectionMemorySection`, `SeriesSetupSheetView`, `SeriesEpisodesSection`, `AppModel+SeriesSetup`, `AppModel+SeriesNames`, `SeasonConsistencyPanel`, `AppModel+SeasonConsistency`, `SeasonProgressMatrixView`, `AppModel+SeasonProgress`, `SeasonAutoMasterSheetView`, `AppModel+AutoMaster` ⚠ |
| Speakers and sound | `EpisodeSpeakerAssignmentSheet`, `AppModel+CharacterVoiceBank`, `AudioClipPlayerService`, `SoundAnalysisSDHService` |
| Export | `ExportSheetView` ⚠, `ExportMasteringSections` ⚠, `AppModel+Export` ⚠, `RenderedSubtitleQCSheetView` ⚠, `QCFixItSheetView` |
| Text tools | `FindReplaceSheetView`, `SmartRewrapSheetView`, `SpreadsheetRoundTripSheetView`, `AppModel+SpreadsheetRoundTrip` |
| Projects | `ProjectArchiveSheetView`, `AppModel+ProjectArchive`, `ZGMFXSyncSheetView`, `AppModel+ZGMFX`, `EpisodeCheckpointsSheetView`, `AppModel+Checkpoints` |
| Engines and worker | `EngineManager`, `DependencyManager`, `ModelCacheManager`, `WorkerSyncService`, `EngineShootoutSheetView`, `Benchmark` |
| Settings | `SettingsView`; `UI/`: `EnginesSettings` ⚠, `DependenciesSettings` ⚠, `AppearanceSettings`, `RemoteServersSettingsSection`, `WiredLimitSettings` |
| Checks in the app | `SelfTest` ⚠, `SeedData`, `Snapshot` ⚠; `Snapshot+` `ModelsAndPresets`, `Series`, `STTClassic`, `STTEditing`, `STTFrames`, `STTScroll` (frame times), `STTStage` |

## Design: `UI/` and `DesignKit/`

| Area | Files (key symbols) |
| --- | --- |
| Tokens, `UI/` | `Theme` (`Palette`), `Surfaces` (`Surface`, status, sign and song colors), `Grid` (`Space`, probes), `Layout` (`LayoutMetric`), `Radius`, `Motion`, `Components` (`StatusTone`, `StatusBadge`), `QuietKeys`, `WindowBehavior` |
| Kit, `DesignKit/` | `KitTokens` (`KitInk`), `KitConfidence` (approvals), `KitGlass`, `KitMotion`, `KitGallery`, `VideoCropOverlay` |
| Player, `DesignKit/Components/` | `PsychoFramePlayerController` ⚠ (teardown, HDR, frame steps, live `.ass`), `PsychoFramePlayerView`, `VideoZoom` (zoom, pan and **Reset**) |
| Lists and rows | `ReusedRowList` (`ReusedRows`, `RowPart`, `KeptPart`, `SteadyPart`), `RowReorder` (`RowHandle`, `RowGrip`), `STTCompareCard`, `LineMarks`, `ReviewControls` (`CueReviewIndex`, `ReviewKey`), `SplitDivider`, `EpisodeNotice` |
| Text and tags | `SubtitleTextField`, `SpellcheckControls` (`SpellcheckIndex`), `SignAndHygieneControls` (`CueHygieneIndex`), `SongTagControls`, `FrameTimingControls`, `OCRDiffStrip` |
| Audio and pictures | `AudioWaveformStripView` ⚠ (`CueWaveformPanel`), `CueSpectrogramPanel` (`SceneCutTicks`), `AudioWaveformDetailViews`, `MagneticTimelineView`, `CachedCropImage` |

## Tests: `Tests/MultiLockOnSystemTests/`

Hosted views, the player and the app model. `XTests.swift` checks file `X`. These suites have another name (add `Tests`): `AppleNativeEngines`, `BDMVAndMediaRelink`, `CLIShortcutsSpotlightAndSample`, `CaptureZoneAndCueStill`, `CharacterVoiceBankApp`, `ClearContents`, `ClearSTTResults`, `CombineLines`, `CommandPalette`, `DarkPalette`, `DependencyModels`, `ExportReleaseNotesDefault`, `ExternalToolFallback`, `FindReplaceAndCastImport`, `FlaggedReviewFlow`, `GallerySelection`, `KaraokeAnimationApp` (lines, sheet and page), `KaraokeAnimationRender` (pictures of libass), `KaraokeSpelling`, `LocalModelTarget`, `ModelPicker`, `PatchNotesAndSpellcheck`, `PreFlightCoverageAndBroadcast`, `PreReleasePolish`, `PresetSaving`, `PsychoFramePlayer`, `RawSignAndHDREyedropper`, `ReelHomeIsolation`, `ReviewErgonomicsAndTheaterQoL`, `STTCompareEditingScreen`, `STTCompareEditing`, `STTCompareFrames`, `STTCompareInteraction`, `STTCompareMarks`, `STTCompareScroll`, `STTCompareStudio`, `STTGalleryVideo`, `SeasonMemoryAndIntelligence`, `SelectiveReextractionAndShootout`, `SeriesApp`, `ShortcutCheatSheet`, `ShowPresetBundleTypography`, `SignsAndSpeakerStyling`, `Stage1Sign`, `Stage1TimingAccuracy`, `Stage1VisionFallback`, `SubCompareEmptyComparison`, `SubCompareRealignmentSafety`, `SubReviewHeader`, `SubtitleRelayTranslator`, `TheaterQCInlineEdit`, `TheaterQCWindow`, `TranslatorNotesSpreadsheetAndArchive`, `VerifiedMasterAndRenderedQC`, `ZGMFXImport`.

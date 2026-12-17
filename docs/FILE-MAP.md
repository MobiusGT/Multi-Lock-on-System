# File Map

Symbol and file lookup for agents. Read this before broad repo greps, then open only the files you need. Sibling files share a row; `+Type` is an extension. Refresh a row when a file gains or loses a top-level type.

## Swift Kit — `Sources/MultiLockOnSystemKit/` (pure Swift, no SwiftUI)

| File | Owns / Key Symbols |
| --- | --- |
| `SubtitleExporter.swift` | `SRTExporter`, `ASSExporter` (`[Script Info]` PlayRes + LayoutRes, styles, merge hooks, `styleFormatLine`/`eventFormatLine`), `SubtitleExportOptions.extraASSBundles`, 12-14a `SubtitleExportOptions.assStyleProfile` (nil = legacy styles byte for byte), 12-15a `releaseNotesAppendix` (Theater QC section), `SubtitleExporter` |
| `TheaterQCEngine.swift` | 12-15a Theater QC: `TheaterQCCategory`, `TheaterQCNote` (tolerant decode, ms-precise dates), `TheaterSlotPosition`, `TheaterQCCueSpan`, `TheaterTrackSlot`, `TheaterReferenceTrack`, `TheaterTrackSlotPair.make` (eng/enm honorifics, Master vs. Reference, single), `TheaterQCEngine.matchActiveCue` (±250 ms), `formatMarkdownSection`/`appendSection`, `TheaterQCNoteStore` (`forJob`/`forSubCompareSession`, atomic JSON, `qc_frames/` PNG path guards) |
| `ASSStyleProfile.swift` | 12-14a typography: `ASSColor` (`&HAABBGGRR` ↔ `CGColor`), `ASSStyleRole`, `ASSStyleDefinition` (style line, scaled `\blur`), `ShowPresetASSStyleProfile` (`mlsDefault`, `styleLines`, `renderSamplePreviewASS`, `sampleEvents`), `ASSSampleEvent`, `ASSStyleStarterPreset`, `ASSNumber` |
| `HonorificsExportEngine.swift` | 12-9a `HonorificsExportCue`, `HonorificsExportEngine.analyze/discoverUnknownHonorifics`, `HonorificsExportAnalysis.renderASS`, `HonorificsExportTrack.sidecarFilename/muxInput` (eng/enm), `DiscoveredHonorificCandidate` |
| `MasterConsistencyAndASSMerge.swift` | `MasterConsistencyLinter`, `ASSNonDialoguePackage`, `ASSMergeInput`, `ASSStyleMerger.merge` (styles + non-dialogue events) |
| `KaraokeEngine.swift` | S-057 `KaraokeDocument`, `KaraokeRenderConfig`, `KaraokeEngine.render/script/mergePackage`, `measuredJapanese/LatinAdvanceRatio` |
| `ASSFontInspector.swift`, `ASSEffectDescriptor.swift` | Core Text style-face/glyph checks; plain-English override-tag descriptions for Sub Compare hover |
| `SubCompareEngine.swift` | `SubCompareTrack`, `SubCompareCue`, word diff, `SubCompareTimestampMatch` (50 ms), track parsing; 12-13 optional `SubCompareRow.englishWithHonorifics`/`honorificSpans`/`honorificsSourceText` + `applicableHonorificEvidence`, `SubCompareHonorificEvidence.attach` (job-track or paired-reference Stage 2.5 spans) |
| `JPCCAligner.swift`, `SectionPlaybackState.swift` | 12-6a two-tier JP CC pairing: `JPCCAligner.align/apply` (Tier A Stage 1.5 ASR anchor, Tier B piecewise offset + 1:1/1:2/2:1 DP, SDH filter), 12-13 `JPCCAligner.speechIntervals` (shifted dialogue CC for timing scores), `JPCCAlignmentReport`, `JPCCAlignmentMethod`, `JPCCPairing`; Sub Compare `SectionPlaybackState`/`SectionPlaybackMode`/`SectionPlaybackCommand` (audio-only vs. A/V mutual exclusion) |
| `SubCompareSessionStore.swift`, `SubComparePDFExporter.swift` | `SubCompareSessionStore`, `SubCompareConsensusEngine`; S-055 CoreGraphics/CoreText vector PDF |
| `SubtitleTimingAuditEngine.swift` | S-054 `SubtitleTimingAuditEngine`, `GlobalTimingDriftRecommendation`, `SignDetector`, `Timeline` |
| `TimingRecommendationEngine.swift`, `FansubAutoTimingEngine.swift` | `SceneCutDetector`, `SpeechInterval`, `TimingRecommendationEngine`; `SceneCuts`, `ReadingSpeedPreset`, shared bottom-heavy `FansubAutoTimingEngine.bisectIndex`/`wrapRanges` |
| `SubtitleRewrapper.swift` | 12-13 strictly manual Smart Rewrap engine: `SubtitleRewrapInput` (`isLocked`), `SubtitleRewrapOptions` (`mergeShortSameZoneFragments` off by default), `SubtitleRewrapReason`, `SubtitleRewrapMetrics`, `SubtitleRewrapProposal`, `SubtitleRewrapper.propose/proposals/isSkipped/visibleText` (line breaks only, tag-safe, signs skipped) |
| `SeasonConsistencyAggregator.swift`, `ShowPresetFingerprint.swift` | `SeasonConsistencyReport`/findings; `ShowPresetSnapshot` (`customHonorifics`, 12-13 `honorificsPolicy`, 12-14a export-only `assStyleProfile`), `ShowPresetFingerprint.stagesInvalidatedByASSStyleProfileChange`, `ShowGlossaryEntry`, `CustomHonorificRule`/`CustomHonorificAction`, `TimingCleanupRules` |
| `ZGMFXBundle.swift` | v1.2.0 `.zgmfx` one-episode directory bundle: `ZGMFXManifest`, `ZGMFXMediaFingerprint`, `ZGMFXPreset`, `ZGMFXCueSheet`/`ZGMFXCue`, `ZGMFXKaraokeState`, `ZGMFXTemplateFile`, `ZGMFXBundle.write/read` (atomic staging, path guards), `ZGMFXSyncDetector`/`ZGMFXSyncMode`/`ZGMFXPayload` (12-14a `.assStyleProfile` in Season Carryover; `ZGMFXPreset.assStyleProfile(applying:)`) |
| `AcousticThemeFingerprint.swift` | `vDSP` OP/ED theme matching: `AcousticThemeSignature`, `AcousticThemeMatch`, `AcousticThemeFingerprint.makeSignature/match` |
| `SubtitleCleanupEngine.swift`, `SubtitleQCLinter.swift` | `SubtitleCleanupEngine`, `CueFlagReason`, `FindReplaceEngine` (12-18 `FindReplaceOptions.useRegex`/`preserveASSTags`, delegates to `ASSTagSafeReplaceEngine`); `SubtitleQCLinter` (12-18 leaked JP punctuation, escape-aware `{…}` braces, optional missing `[V4+ Styles]` reference, hanging dialogue > 7 s, actionable Bottom → Top `zoneCollisions`; `styleNames(inASS:)`, `isLatinDominant`), `SubtitleQCIssue.fixKind`, `SubtitleQCReport.fixableIssueCount`, `SubtitleQCZoneCollision` |
| `ASSTagSafeReplaceEngine.swift` | 12-18 `ASSTextLexer` (`segments`, `visibleLines`, `mapVisibleCharacters`; `{…}` blocks and `\N`/`\n`/`\h`/`\{`/`\}` escapes), `ASSTextSegment`, `FindReplacePatternError`, `FindReplaceItem`, `FindReplaceMatchProposal`, `FindReplacePreview`, `ASSTagSafeReplaceEngine.validate/countMatches/replace/preview` (plain, whole word, case, regex `$1`) |
| `SubtitleQCFixEngine.swift` | 12-18 strictly manual Fix-It: `SubtitleQCFixKind` (close italics, normalize JP punctuation, collapse double spaces, flip to Top `\an8`), `SubtitleQCTextChange`, `SubtitleQCFixMutation`, `SubtitleQCFixProposal`, `SubtitleQCFixResolution`, `SubtitleQCFixEngine.proposals/resolve/applying` |
| `ChapterHelper.swift`, `ChapterMetadataEngine.swift` | S-056 `MediaChapter`, `ChapterHelper` (FFMETADATA1), `ChapterDraft`, `ChapterMetadataEngine` |
| `DialoguePolisherHelpers.swift`, `OriginalCCReferenceHelper.swift` | `ASSTagPreserver`, `DialogueContextClipper`, `GlossaryConsensusPrePass`; S-034 CC reference layers |
| `MissingLineDetector.swift`, `TypesetSweepEngine.swift` | STT-vs-OCR `MissingLineGap`; `TypesetSweepClusterer`, `TypesetSweepFFmpeg` |
| `CueClusterer.swift`, `BoundaryRefiner.swift`, `TemporalMedianCompositor.swift` | Stage 1 `PerceptualHash`, `ClusteredCue`, `BoundaryRefiner`, crop compositing |
| `CropGeometry.swift`, `BitmapRoutingPolicy.swift` | `NormalizedRect`, `ExclusionMask`, `EdgeClipDetector`; `BitmapPipelinePlan` |
| `FFprobeParser.swift`, `FFmpegFrameCommand.swift`, `FFmpegStage1Pipeline.swift` | `ProbedMediaInfo`, `SubtitleTrackInfo`, `FFmpegFrameCommand`, `FFmpegStage1Pipeline` |
| `AudioTrackExtractor.swift`, `AudioWaveformExtractor.swift`, `SoftsubExtractor.swift` | Audio extraction, `AudioWaveformExtractor` (+ 12-6b `readCachedWAVSamples`, `extractPCMViaFFmpeg`, `monoFloats`), `AudioWaveformWindowCache`, `SoftsubExtractor` |
| `AudioWaveformDetail.swift`, `AudioSpectrogram.swift` | 12-6b `AudioWaveformDisplayMode`/`AudioWaveformRendererStyle`/`WaveformIntervalScript`, `WaveformVisualBoost`, `WaveformViewport`/`WaveformZoom` (pointer/cue anchoring, pan, padded cache range), `WaveformRuler`/`WaveformTimeFormat`, `WaveformLabelFitter`, Peak + RMS `AudioWaveformDetailWindow`, `AudioPCMSource`, `AudioPCMWindowCache` actor; `vDSP` STFT `AudioSpectrogram`/`SpectrogramFrame`, `SpectrogramColorStop`, `SpectrogramImageRenderer` |
| `MagneticTimelineEngine.swift` | 12-12 `MagneticSnapKind` (shotCut > chapter > neighbor > speechEdge), `MagneticSnapTarget`/`MagneticSnapResult`/`MagneticSnapSettings` (±120 ms, neighbors 150 ms), `MagneticTimelineLane`/`MagneticTimelineCue`/`MagneticCueUpdate`, `MagneticTimelineEditMode`, `MagneticSnapContext`, `MagneticSpeechEdgeDetector` (4 ms RMS hysteresis edges), `MagneticTimelineEngine` (`resolve`, `trimStart`/`trimEnd`/`move`/`chainedTrim`, `chainPair`, `solve`, `hit`), `WaveformViewport.deltaMs` |
| `WaveformTranscriptIntervalBuilder.swift` | 12-6b Super Detailed lane: `WaveformTranscriptIntervalBuilder` (word-timed → estimated → empty), `WaveformTranscriptInterval`/`Lane`/`Reference`, `WaveformIntervalProvenance`, `KanaHepburn` |
| `MKVMuxer.swift`, `LocalProcessBox.swift` | `MKVMuxer`, `MKVMuxOptions`, `MKVSubtitleTrackInput` (single or paired subtitle streams); cancellable local tool process scope |
| `StageCacheManager.swift`, `Stage2EscalationHelper.swift` | `StageCacheRecord`, `StageFingerprintSet`, cached cues, 12-13 `honorificsFingerprint` (Stage 2.5 keyed on honorifics policy + custom rules; defaults keep old caches); `Stage2EscalationHelper` tiers |
| `Stage25EnrichmentEngine.swift`, `Stage35TranslationQAEngine.swift` | `CachedEnrichedSTTSegment` (12-9b `englishWithHonorifics`/`honorificSpans`), `AlignedSTTContext`, `STTTimestampAligner` (span-shifting join); `ReleaseNotesBuilder`, `TranslationRevisionEntry` |
| `AppleSubtitleText.swift` | 12-10 `AppleSubtitleText` (compact batches, script validation, dictionary readings), `AppleTextError` (macOS 27 generation errors) |
| `EngineReadiness.swift` | `SpeechInventory`, `EngineReadinessContext` (including `foundationCheck` and `mastering()`), `EngineRequirement`, `EngineCheck`, `EngineEndpoint` and live probe evidence for Settings and preflight |
| `EngineRegistry.swift`, `GeminiModelCatalog.swift`, `ASRModelCapabilities.swift` | `PipelineStage`, `Stage1Engine`, `Stage15STTEngine`, hosted tiers; `GeminiModelCatalog`; `ASRModelCapabilities` |
| `WorkerProtocol.swift` | `WorkerCommand` and every worker payload/response type; 11C-3b `WorkerSpeakerStitchingReport` (`WorkerStage15STTResult.speakerStitching`); 12-4 `WorkerHonorificSpan`, Stage 2.5 `honorificsPolicy`/`customHonorifics`/`englishWithHonorifics`; 12-9a `WorkerCollectFontsPayload`/`WorkerFontCollectionResult`, `WorkerSnapFrameTimingPayload`/`WorkerFrameTimingResult`, `WorkerFrameRate`, `WorkerOutOfBoundsMode`, `WorkerHygieneASSPayload`/`WorkerASSHygieneResult` |
| `WorkerProcessClient.swift`, `WorkerSyncPlan.swift` | `WorkerLaunchConfiguration.validated(for:)` credential binding, `WorkerProcessClient`; `WorkerManifest`, `WorkerExtra.mastering`, `WorkerSyncPlan`, `WorkerInstallation` |
| `DependencyResolver.swift`, `DependencyCommandBuilder.swift` | `DependencyTool`, `DependencyResolver`, `ReadinessSummary`, install command plans |
| `ModelCacheScanner.swift`, `MemoryBudgetPolicy.swift` | `ModelCacheScanner`, `LocalModelSpec`; `MemoryBudgetPolicy`, `ModelFitRating` |
| `KeychainStore.swift`, `RemoteServerProfile.swift`, `BoundedHTTP.swift` | `SecretStoring`, `MacOSKeychainStore`; `RemoteServerProfile`/discovery; `RejectProviderRedirects` |
| `BatchFolderScanner.swift`, `SmartDropRouter.swift`, `STTLanguageHintHelper.swift` | `BatchFolderScanner`; `SmartDropRouter`; `STTLanguageHintHelper` |
| `StyleSampleStorage.swift`, `SafeFiles.swift`, `SubtitleTime.swift`, `AppConstants.swift`, `DockIconPolicy.swift` | Style samples; `SafeFiles`, `CropPathResolver`; time helpers; constants; `DockIconPolicy` |

## Swift App & UI — `Sources/MultiLockOnSystem/` (SwiftUI, MainActor default)

| File | Owns / Key Symbols |
| --- | --- |
| `App.swift` | `MultiLockOnSystemApp`, `AppDelegate` (`.terminateLater` teardown), `AppCommandSet` menus, 12-15a `View > Theater QC Mode…` (⌃⌘T), 12-18 `Edit > Find and Replace…` (⌥⌘F, also in Sub Compare) |
| `Models.swift`, `DataModels.swift` | `AppModel`, `ViewerPreferences` (live `hdrOutputEnabled` across `playbackControllers`, 12-18 persisted `titleSafeGuideEnabled`), `SubCompareWaveformPreferences` (12-6b mode/style/boost/script; 12-13 per-workspace key prefix for `timingFixerWaveformPreferences`), 12-12 `MagneticTimelinePreferences` (snap kinds, per-workspace lane visibility), 12-14a `assStylePreviewPlayer`, `BackgroundIO`; SwiftData `ExtractionJob`, `ShowPreset` (12-14a `assStyleProfileJSON`/`assStyleProfile`/`effectiveASSStyleProfile`), `SidebarItem` |
| `ContentView.swift`, `WorkspacePages.swift` | Root split view (`onDisappear` teardown), 12-15a window-sized Theater QC sheet; `InspectorPanel`, `PipelinePresetToolbarMenu` |
| `AppModel+TheaterQC.swift` | 12-15a `TheaterQCScope`, `TheaterQCMenuState`, `TheaterQCDraft`, `TheaterQCSession`; `openTheaterQC`/`closeTheaterQC` (mutual exclusion, `theaterQCPlayer` teardown), `buildTheaterQCSlots` (off-main), `installTheaterQCSlotsIfReady`, `flipTheaterQCTrack`, `toggleTheaterQCSubtitles`, `beginTheaterQCNote`/`saveTheaterQCNote` (bookmark + optional flag, one ⌘Z), frame grabs, `jumpToTheaterQCNote`, `copyTheaterQCMarkdown` |
| `TheaterQCView.swift` | 12-15a `TheaterQCView` (dark canvas with 12-18 `TitleSafeGuideOverlay`, glass HUDs with `TitleSafeGuideToggle`, leaf `TheaterQCScrubber` with note ticks, `TheaterHDRBadge`), composer, QC Notes drawer, `TheaterQCKey`/`TheaterQCKeyMonitor`, `TheaterQCLaunchButton` (⌘1/⌘3/⌘4/⌘6) |
| `AppModel+Export.swift`, `ExportSheetView.swift` | `ExportContext` (`karaoke` snapshot, 12-9b `presetUID`/`glossaryEntries`/`fontDirectories`, 12-15a `theaterQCStore`/`includeTheaterQCNotes`), `ExportCueTable.honorifics`/`qcInputs(rows:)`, `CueHonorificEvidence` (Stage 2.5 evidence gate), `ExportPreflight` (12-18 `styleNames`), 12-18 `ExportContext.theaterQCNoteCount`/`defaultIncludesReleaseNotes`, `extraASSBundles` wiring; export sheet, Include Karaoke toggle + chapter editor, 12-18 Review Auto-Fixes… in Pre-Export Subtitle QC |
| `ExportMasteringSections.swift` | 12-9b `ExportMasteringRequest`/`ExportMasteringReport`/`ExportOutcome`/`HonorificSidecar`, `MasteringRunner` (credential-free `collect_fonts`/`hygiene_ass`/`snap_frame_timing`), `ExportContext.exportMastered`/`analyzeHonorifics`/`applyingFrameSnap`, `AppModel.makeMasteringLaunch`/`masteringReadiness`; `ExportHonorificsSection` (dual `eng`/`enm`, unknown-suffix discovery), `ExportMasteringSection` (readiness-gated mastering toggles) |
| `AppModel+SubCompare.swift`, `SubCompareView.swift` | Sub Compare state, consensus, polish, `repairSubCompareJPCC`, 12-13 shifted `subCompareSpeechIntervals`, Transcribe Audio with JP CC kept (Tier A re-pair), `subCompareSmartRewrapInputs`/`applySubCompareSmartRewrap`, 12-18 `subCompareFindReplaceItems`/`subCompareQCInputs`/`rewriteSubCompareMasterRows`, `toggleSubCompareSectionPlayback`, 12-6b `loadSubCompareDetailWindow`/`loadSubCompareSpectrogram`/`subCompareIntervalLane`/`auditionSubCompareInterval`/`refreshSubCompareWordTimings`; `SubComparePage`, `SubCompareDiffText`, `DiffPill`, `JPCCAlignmentPopover`, `SectionPlaybackFinishObserver`, `WaveformStripHost` (`detailContext`) |
| `AppModel+TimingFixer.swift`, `TimingFixerView.swift` | S-054 `TimingFixerCueState`, dry-run preview, ignored signs, 12-13 detail waveform (`cachedTimingFixerDetailWindow`, `loadTimingFixerSpectrogram`, `refreshTimingFixerWordTimings`, `timingFixerIntervalLane`), `timingFixerSmartRewrapInputs`/`applyTimingFixerSmartRewrap`, `reloadTimingFixerFromLinkedJob`; `TimingFixerPage` (strip-reported lane axis) |
| `AppModel+AIDrafts.swift`, `AIDraftsView.swift` | S-053 `AIDraftCueRow`; `AIDraftsPage`, `AIDraftRowCard` |
| `AppModel+Karaoke.swift`, `KaraokeView.swift` | S-057 `alignAndSynthesizeKaraoke`, 12-13 `detectKaraokeShotCuts`/`cancelKaraokeShotCutDetection`, `refreshKaraokeRender`, `KaraokeRenderJob`, `KaraokeMergeSnapshot`, `exportKaraokeASS`, relaunch persistence (`currentKaraokeState`, `applyKaraokeState`, `persistKaraokeState`); `KaraokePage` (`⌘9`), `KaraokeThemeSignaturesPanel` (vDSP OP/ED save, auto-detect, Apply Span), `KaraokeLineRow`, commit/timestamp fields |
| `AppModel+ZGMFX.swift` | v1.2.0 `UTType.zgmfxBundle`; `ZGMFXLocalStore` (karaoke states, theme signatures, restored templates), `KaraokeStateWriteQueue`, `ZGMFXMediaWork` (16 kHz `f32le` ffmpeg PCM, media fingerprint); `exportZGMFXBundle`, `inspectZGMFXBundle`, `applyZGMFXBundle`, `createThemeSignature`, `detectThemeSpans` |
| `ZGMFXSyncSheetView.swift` | v1.2.0 `.zgmfx` UI: `ZGMFXImportSession` (inspect phase), `ZGMFXNotice`, `ZGMFXBundlePanels` (File menu + Capture & Queue `NSSavePanel`/`NSOpenPanel`), `ZGMFXSyncSheetView` (sync mode badge, summary, bundle metadata, Cancel/Apply), `ZGMFXSyncMode` title/symbol/tone |
| `AppModel+Review.swift`, `AppModel+CueEditing.swift`, `FlaggedReviewView.swift`, `FindReplaceBarView.swift` | Review/undo snapshots, `PendingCueEdit`, 12-13 `smartRewrapInputs(forJob:)`/`applySmartRewrap` (one `⌘Z` step with redo, `SmartRewrapFollowUp`), 12-18 `FindReplaceScope`, `CueRewriteSource`, `CueRewrite`, `findReplaceItems(for:scope:)`/`applyFindReplace`, `qcInputs(forJob:)`/`applyQCFixes` (one `⌘Z` step with redo); `FlaggedReviewPage`; 12-18 ASS-tag-safe `FindReplaceBarView` (Regex/Whole Word/Case/Preserve `{…}` Tags, Current Episode/Session vs. season scope, per-match Before → After, Replace Selected) |
| `QCFixItSheetView.swift` | 12-18 `QCFixItRequest`, `QCFixItCounter`, `QCFixItToolbarButton` (⌘3/⌘6 and the export sheet), `QCFixItSheetView` (grouped, filterable proposals, Select All/None, Apply Selected) |
| `SmartRewrapSheetView.swift` | 12-13 `SmartRewrapRequest`, `SmartRewrapToolbarButton` (⌘3/⌘4/⌘6/⌘7), `SmartRewrapSheetView` (Before → After rows, max-length and CPS badges, opt-in merge checkbox, Select All/None, Apply Selected) |
| `AppModel+SeasonConsistency.swift`, `SeasonConsistencyPanel.swift` | `SeasonScopeChoice`, `SeasonTextChange`; `SeasonConsistencyPanel` |
| `AppModel+Presets.swift`, `PresetsGlossaryView.swift`, `StyleSampleStripView.swift` | `ShowPresetBundle` (12-14a `assStyleProfile`), glossary extraction, `replaceCustomHonorifics`, 12-14a `updatePresetASSStyleProfile`/`applyASSStyleStarterPreset`/`assStylePreviewSource`; `PresetsGlossaryPage`, `CustomHonorificsCard`/`CustomHonorificRow`; style sample strip |
| `ASSStyleEditorSection.swift` | 12-14a ASS Typography & Styles editor: `ASSStylePreviewSource`, `ASSStyleEditorSection` (starters, role picker, coalesced ⌘Z), `FontFamilyCatalog`, `ASSFontStatus`, `InstalledFontMenu`, `ASSStylePreviewCard`, `ASSStyleVideoPreview`/`ASSStylePreviewSession` (PsychoFrame), `ASSTypographyFallbackPreview`/`ASSTypographyRenderer` (Core Text scrim) |
| `AppModel+DialoguePolisher.swift`, `DialoguePolisherView.swift`, `LinePolishRunner.swift`, `ConflictJudgeRunner.swift` | Polish sessions/sheet; `LinePolishRunner` (+ chapter generation); AI Conflict Judge |
| `AppModel+BatchQueue.swift`, `BatchQueuePanel.swift`, `BatchFolderImportSheet.swift` | `ImportProbe`, batch queue UI, folder import |
| `AppModel+BitmapSources.swift`, `BitmapSubsView.swift`, `DVDTitlePickerSheet.swift`, `Stage1BitmapRunner.swift` | DVD/PGS bitmap sources, `BitmapSubsPage`, title picker, bitmap Stage 1 |
| `AppModel+Stage1Extraction/Stage2AndQA/AudioEnrichment/StagePreparation/Jobs.swift` | Pipeline orchestration on `AppModel`; `StagePreparation`, cache inspection |
| `AppleSpeechAnalyzerRunner.swift` | 12-10 `AppleSpeechAnalyzerRunner` (passive inventory, explicit asset installation, timed WAV transcription) |
| `AppleFoundationModelsRunner.swift` | 12-10 `AppleTextGenerating`, `OnDeviceGenerator`, `AppleFoundationModelsRunner` (enrichment, advisory QA, polish, glossary, drafts, chapters), `AppleTranslation`, `AppleRevision`, `AppleTerm`, `AppleChapter` |
| `Stage1Runner.swift`, `Stage15Runner.swift`, `Stage2Runner.swift`, `Stage25Runner.swift`, `Stage35Runner.swift`, `StreamingProcessRunner.swift` | Off-main stage runners (`*RunRequest`/`*RunOutcome`/`*ProgressUpdate`, `Stage15RunOutcome.speakerStitching`), Vision OCR, process streaming |
| `CaptureQueueView.swift`, `FrameScrubberService.swift`, `STTCompareView.swift` | `CaptureQueuePage`, `FrameScrubberController`; `STTComparePage` |
| `EngineManager.swift`, `DependencyManager.swift`, `ModelCacheManager.swift`, `WorkerSyncService.swift`, `MediaProbeService.swift` | Engine config, dependency/model state, worker venv sync, ffprobe facade |
| `MenuBarMonitorView.swift`, `AppIconController.swift`, `NotificationService.swift`, `AudioClipPlayerService.swift` | Menu bar monitor leaves, standby/active Dock icon, notifications, audio clips |
| `SelfTest.swift`, `Snapshot.swift`, `SeedData.swift`, `Benchmark.swift` | `SelfTest` checks, `tools/snap.sh` snapshots, seeded mock data, `BenchmarkRunner` |
| `SettingsView.swift`, `UI/EnginesSettings.swift`, `UI/DependenciesSettings.swift`, `UI/RemoteServersSettingsSection.swift`, `UI/AppearanceSettings.swift` | Settings tabs, stage cards, `AppleSpeechSettings`, model rows, remote servers, accent picker |
| `UI/Grid.swift`, `UI/Layout.swift`, `UI/Motion.swift`, `UI/Radius.swift`, `UI/Surfaces.swift`, `UI/Theme.swift` | Tokens: `Space`, `GridProbes`, `LayoutMetric`, `Motion`, `Radius`, `Surface`, `Theme`/`Palette` |
| `UI/Components.swift`, `UI/WindowBehavior.swift` | `StatusBadge`, `InlineBanner`, `SectionCard`, `AdaptiveOptionPicker`, `InfoPopoverButton`; window hooks |
| `DesignKit/KitTokens.swift`, `KitMotion.swift`, `KitGlass.swift`, `KitConfidence.swift`, `KitGallery.swift` | `KitInk`, `KitMetric`, `KitMotion`, `KitGlassPill`, confidence colors, `KitGalleryView` |
| `DesignKit/Components/PsychoFramePlayerController.swift`, `PsychoFramePlayerView.swift` | PsychoFrame wrapper (`openVideo(source:)`, `playbackMessage(for:)`, `setLiveASSScript`/`clearLiveASSScript`), `ASSMatrixMismatch`, waveform slicer; player view, `PlayerHDROutputControl` (mode badge), scrubber, safe-area guides, 12-18 persisted `TitleSafeGuideToggle`/`TitleSafeGuideOverlay` |
| `DesignKit/Components/AudioWaveformStripView.swift`, `ReviewControls.swift` | `AudioWaveformStripView` (ghost bar; `.compact` default, 12-6b expanded Peak + RMS / spectrogram canvas, ruler, 4 pt drag threshold, 12-12 `onVisibleRangeChange` axis report), shared leaf `WaveformPlayhead`, `CueWaveformPanel`; `ReviewKeyMonitor` (J/K/Space/⇧Space/T/M/B/1–4), `CueReviewToolbar` (optional grid `probe`) |
| `DesignKit/Components/MagneticTimelineView.swift` | 12-12 `MagneticTimelineView` (multi-cue lane on the waveform axis, 4 pt drag threshold, snap guide + pill, `⇧`-chained trim, one commit per drag, 12-13 balanced `NSCursor.resizeLeftRight` on trim edges), `MagneticSpeechSource`, `MagneticTimelineMetric`, `MagneticSnapSettingsButton`; hosted by Sub Compare (`subCompareMagneticCues`, `applySubCompareMagneticTimingEdits`), Timing Fixer (`timingFixerMagneticCues`, `commitTimingFixerMagneticEdits`) and Karaoke (`karaokeMagneticCues`, `applyKaraokeMagneticEdits`) |
| `DesignKit/Components/AudioWaveformDetailViews.swift` | 12-6b `WaveformDetailContext`, `WaveformHeaderBar` (mode/style/script pickers, zoom, boost), `WaveformIntervalLaneView`, `WaveformHoverState`/`WaveformHoverReadout`, `WaveformScrollMonitor` (pan, ⌘-scroll/pinch zoom), `WaveformSpectrumPalette`, `SpectrogramTile`/`SpectrogramTileCache` |
| `DesignKit/Components/STTCompareCard.swift`, `OCRDiffStrip.swift`, `CachedCropImage.swift`, `DesignKit/VideoCropOverlay.swift` | STT compare card, OCR diff strip, `CropImageCache`, crop overlay |

## Kit tests

| File | Owns / Key Symbols |
| --- | --- |
| `Tests/MultiLockOnSystemKitTests/MagneticTimelineTests.swift` | 12-12 `MagneticTimelineTests` (RMS speech edges, snap priority/bypass, trims, moves, lane clamping, chained boundary, hit testing) |
| `Tests/MultiLockOnSystemKitTests/ASSStyleProfileTests.swift` | 12-14a `ASSStyleProfileTests` (`ASSColor` round-trip/invalid input, starters + sample preview PlayRes/LayoutRes, legacy goldens, profile single-track/merge/dual eng+enm export, `.zgmfx` + Season Carryover, fingerprint isolation) |
| `Tests/MultiLockOnSystemKitTests/TheaterQCEngineTests.swift` | 12-15a `TheaterQCEngineTests` (`matchActiveCue` hit/overlap/±250 ms/miss, dual eng/enm slots inheriting the style profile, single and Master vs. Reference fallback, note store round trip + ms dates, frame path traversal, Markdown table/escaping/empty, release notes appendix) |
| `Tests/MultiLockOnSystemKitTests/ASSTagSafeReplaceAndQCFixTests.swift` | 12-18 ASS-tag-safe Find & Replace (plain, whole word, case, regex `$1`, invalid regex, tag non-mutation), five new `SubtitleQCLinter` checks with existing checks preserved, `SubtitleQCFixEngine` (JP punctuation outside tags, `\an8` flip of the shorter cue, italic repair, no wording changes, clean input) |
| `Tests/MultiLockOnSystemKitTests/SubtitleRewrapperTests.swift` | 12-13 `SubtitleRewrapperTests` (bottom-heavy wraps, >2-line reflow, tag safety, sign/drawing skips, opt-in merge guards, clean input, wrap regression) |

## Apple engine tests

| File | Owns / Key Symbols |
| --- | --- |
| `Tests/MultiLockOnSystemTests/AppleNativeEnginesTests.swift` | 12-10 offline `AppleNativeEnginesTests` (inventory and availability fixtures, timed runs, structured generation, fingerprints) |

## App tests

| File | Owns / Key Symbols |
| --- | --- |
| `Tests/MultiLockOnSystemTests/ShowPresetBundleTypographyTests.swift` | 12-14a Show Preset JSON bundle typography round-trip, legacy import, private font-path guard |
| `Tests/MultiLockOnSystemTests/ExportReleaseNotesDefaultTests.swift` | 12-18 Release Notes default ON when logged Theater QC notes exist (`ExportContext.defaultIncludesReleaseNotes`, `prepare` note count) |

## Python Worker — `worker/src/multi_lock_on_system_worker/`

| File | Owns / Key Symbols |
| --- | --- |
| `main.py`, `protocol.py` | `handle_request()` command dispatch (`_handle_mastering` for 12-4 commands), `health_payload()`; `parse_request_line()`, `emit_event()` |
| `credentials.py`, `provider_http.py`, `safety.py` | `resolve_api_key()`, `validate_base_url()`; bounded HTTP `post()`; `bounded_json()`, `redact()`, atomic writes |
| `rate_limit.py`, `telemetry.py`, `memory.py` | `classify_rate_limit_error()`, `BatchCheckpointStore`; `TokenUsageAccumulator`; MLX/PyTorch memory release |
| `stage15_stt.py`, `stt_reconcile.py` | Stage 1.5 STT (`sanitize_initial_prompt()`, MOSS, Whisper, `_stitch_and_merge_chunks()`); dual-dialogue reconcile, S-038 overlap stitching (`remap_chunk_speakers_by_overlap()`, `merge_stitched_chunk_segments()`) |
| `speaker_stitcher.py` | 11C-3b Level 3 `stitch_speakers_across_chunks()`: `wavlm-base-plus-sv` x-vectors → spectral → overlap → passthrough tiers, one-to-one Hungarian matching, canonical first-appearance labels, `SpeakerStitchReport` |
| `stage2_ocr.py`, `prompts.py`, `contact_sheet.py` | Stage 2 Vision OCR providers + schema validation; prefix-cached prompts; numbered contact sheets |
| `stage25_enrich.py`, `stage35_qa.py` | Stage 2.5 romanization/enrichment batches (optional `honorificsPolicy` retention); Stage 3.5 translation QA |
| `line_polish.py`, `ai_draft.py`, `glossary_extractor.py`, `chapter_generator.py`, `conflict_judge.py` | LLM commands: `polishLine`, `generateAIDraft` (S-053), `extractGlossary`, `generateChapters` (S-056), conflict judge |
| `hepburn.py`, `karaoke.py` | Canonical ASCII Modified Hepburn; S-057 `align_karaoke` zero-AI TV/Full lyric alignment |
| `dvd_bitmap.py`, `pgs_bitmap.py` | VobSub/SPU + IFO parsing; PGS RLE decode/encode and display cues |
| `font_mastering.py` | 12-4 `collect_fonts`: thin `FontCollector` (`mastering` extra) adapter — `collect_fonts()`, `package_fonts()` (SHA-256 dedupe, `/` sanitizing, MIME), Default Ignorable filter, `mastering_extra_missing` |
| `frame_timing.py` | 12-4 `snap_frame_timing`: `video_timestamps` wrapper, `FrameClock` (Aegisub `ceil_cs(mid(k-1,k))` start / `ceil_cs(mid(k,k+1))` end), `snap_cue()`, `shift_cue_frames()`, deterministic `cfr_clock()` fallback |
| `ass_hygiene.py` | 12-4 `hygiene_ass` (zero-dep): `MasteringError` (shared 12-4 error base), `parse_ass`/`serialize_ass`, `check_merge_parity`, `merge_scripts` (style namespacing), `OutOfBoundsMode`/`resolve_out_of_bounds`/`shift_cues`, streaming-rip cleanup, `strip_bom`, paren-aware `tokenize_ass_text`/`rewrite_override_tags`, `{=mls:...}` provenance, `confined_input_path()` |
| `honorifics.py` | 12-4 3-tier honorifics lexicon (mirrors `docs/reference/honorifics-lexicon.json`), `parse_honorifics_options()`, `detect_honorifics()`, `apply_honorifics_policy()`, `discover_honorific_suffixes()`, Stage 2.5 `annotate_segments()` (`englishWithHonorifics`, `honorificSpans`) |

## Repo Root

| File | Owns / Key Symbols |
| --- | --- |
| `THIRD_PARTY_NOTICES.md` | Upstream FOSS attributions: embedded, worker packages, external tools, downloaded models and architectural references |

## Reference — `docs/reference/`

| File | Owns / Key Symbols |
| --- | --- |
| `foss-mastering-and-timing.md` | FontCollector / VideoTimestamps / muxtools-derived rules for Waves 12-4 and 12-9 |
| `honorifics-lexicon.json` | Canonical 3-tier honorifics lexicon, `standaloneProtectedWords`, `eng`/`enm` export conventions, auto-discovery rules |

import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Compact toolbar menu switching between named Pipeline Presets without animation.
struct PipelinePresetToolbarMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let current = model.engines.activePreset
        Menu {
            ForEach(PipelinePreset.selectableCases) { preset in
                Button {
                    model.engines.applyPreset(
                        preset,
                        visionBudgetGB: model.modelCache.effectiveBudgetGB,
                        undoManager: undoManager
                    )
                } label: {
                    if current == preset {
                        Label(preset.detailedTitle, systemImage: "checkmark")
                    } else {
                        Text(preset.detailedTitle)
                    }
                }
            }
            if current == .custom {
                Divider()
                Label(PipelinePreset.custom.title, systemImage: "checkmark")
                    .disabled(true)
            }
        } label: {
            Label(current.title, systemImage: "cpu")
                .labelStyle(.titleAndIcon)
        }
        .help("Choose the active extraction pipeline preset")
        .accessibilityLabel("Pipeline Preset")
        .accessibilityValue(current.title)
    }
}

// MARK: - Inspector

struct InspectorPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(sort: \ExtractionJob.createdAt, order: .reverse) private var jobs: [ExtractionJob]

    private var selectedJob: ExtractionJob? {
        if let uid = model.selectedJobUID, let match = jobs.first(where: { $0.uid == uid }) {
            return match
        }
        return jobs.first
    }

    var body: some View {
        let _ = model.cacheRevision

        Form {
            Section("Workspace") {
                LabeledContent("Active Page", value: (model.sidebar ?? .captureQueue).title)
                LabeledContent("Queued Jobs", value: "\(jobs.count)")
                LoadedLineCount()
            }

            if let job = selectedJob {
                let states = model.stageCacheStates(for: job)
                let manifest = model.stageCacheManifest(for: job)

                Section("Selected Job") {
                    LabeledContent("Title", value: job.title)
                    LabeledContent("Source", value: job.inputSourceKind.badgeTitle)
                    LabeledContent("Status", value: job.status.title)
                    if job.inputSourceKind.isBitmapSubtitle {
                        LabeledContent(
                            "Subtitle Track",
                            value: job.dvdSubtitleTrackLabel.isEmpty
                                ? String(format: "Stream 0x%02X", job.dvdSubtitleStreamID)
                                : job.dvdSubtitleTrackLabel
                        )
                        Button {
                            model.dvdPickerJobUID = job.uid
                        } label: {
                            Label(
                                job.inputSourceKind == .vobSubPair ? "Choose Subtitle Track…" : "Choose Title / Track…",
                                systemImage: "opticaldisc"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Inspect IFO tables and choose DVD PGC title(s), subtitle stream, and audio stream")
                    }
                    LabeledContent("Audio Track", value: job.selectedAudioTrackLabel)
                    if job.hasImportedSubtitleSource && !job.hasAudioMedia {
                        Button {
                            model.presentAttachVideoToImportedEpisodePanel(for: job.uid, undoManager: undoManager)
                        } label: {
                            Label("Attach Video…", systemImage: "film.badge.plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Bind a video file to this imported subtitle episode for playback and Audio STT cross-checking")
                    }
                    if job.inputSourceKind == .vobSubPair || job.inputSourceKind == .pgsSup {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            let companionName = job.companionVideoPath.isEmpty
                                ? "Standalone (No Companion Media)"
                                : URL(fileURLWithPath: job.companionVideoPath).lastPathComponent
                            LabeledContent("Companion") {
                                Text(companionName)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            HStack(spacing: Space.xs) {
                                Button(job.companionVideoPath.isEmpty ? "Attach Video/Audio…" : "Change Media…") {
                                    presentAttachCompanionPanel(for: job.uid)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Attach a companion video or audio file to enable Stage 1.5 Audio STT cross-checking")

                                if !job.companionVideoPath.isEmpty {
                                    Button("Detach", role: .destructive) {
                                        model.detachCompanionMedia(from: job.uid, undoManager: undoManager)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Detach companion media and run this VobSub job in Standalone Bitmap Mode")
                                }
                            }
                        }
                    }
                    LabeledContent("Show Preset", value: job.presetName)
                }

                Section {
                    if job.inputSourceKind.isBitmapSubtitle {
                        Toggle(
                            "Verify with Vision LLM (Stage 2)",
                            isOn: Binding(
                                get: { job.enableStage2VLM },
                                set: { newValue in
                                    job.enableStage2VLM = newValue
                                    try? model.container.mainContext.save()
                                    model.cacheRevision &+= 1
                                }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .help("Send Stage 1 crops / decoded DVD bitmaps to your Stage 2 Vision LLM for high-accuracy verification, italic detection, and dual-speaker splitting")
                    } else {
                        FastVisionToggle(job: job)
                    }

                    Toggle(
                        "Cross-check with Audio STT (Stage 1.5 + 2.5)",
                        isOn: Binding(
                            get: { job.hasAudioMedia && job.enableAudioCrossCheck },
                            set: { newValue in
                                job.enableAudioCrossCheck = newValue
                                try? model.container.mainContext.save()
                                model.cacheRevision &+= 1
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .disabled(!job.hasAudioMedia)
                    .help("Transcribe spoken audio and align Romaji + English reference lines beside OCR cues")

                    if !job.hasAudioMedia {
                        Text("Standalone mode — attach companion video or audio to enable Audio STT.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Toggle(
                        "Run Translation / Idiom QA (Stage 3.5)",
                        isOn: Binding(
                            get: { job.hasAudioMedia && job.enableAudioCrossCheck && job.enableTranslationQA },
                            set: { newValue in
                                job.enableTranslationQA = newValue
                                try? model.container.mainContext.save()
                                model.cacheRevision &+= 1
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .disabled(!job.hasAudioMedia || !job.enableAudioCrossCheck)
                    .help("Opt-in advisory translation & idiom QA comparing OCR English against Japanese STT (never overwrites subtitle text automatically)")
                } header: {
                    HStack(spacing: Space.xs) {
                        Text("Pipeline Stages")
                        InfoPopoverButton(
                            title: "Per-Job Pipeline Stages",
                            message: "Customize which verification stages run for this job. Standalone VobSub (.idx/.sub) jobs cleanly skip audio stages until a companion video or audio file is attached."
                        )
                    }
                }

                Section {
                    if states.values.contains(.stale) { PurgeStaleCacheButton(job: job) }
                    ForEach(PipelineStage.allCases) { stage in
                        let state = states[stage] ?? .pending
                        let record = manifest.record(for: stage)
                        HStack(spacing: Space.sm) {
                            VStack(alignment: .leading, spacing: 2) { // grid: ok tight label/subtitle stack
                                Text(shortStageTitle(stage))
                                    .font(.callout)
                                    .lineLimit(1)
                                if let record {
                                    Text("\(record.itemCount) items cached")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    if let usage = record.tokenUsage, !usage.isEmpty {
                                        Text(usage.compactSummary)
                                            .font(.caption2)
                                            .foregroundStyle(Surface.quietText)
                                            .monospacedDigit()
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                            }
                            Spacer(minLength: Space.xs)
                            StatusBadge(
                                title: state.title,
                                symbol: state.symbol,
                                tone: badgeTone(for: state)
                            )
                            .fixedSize()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(stage.title): \(state.title)")
                    }

                    let jobBytes = model.stageCache.jobCacheSizeBytes(for: job.uid)
                    LabeledContent("Cache Size") {
                        Text(ModelCacheScanner.formatByteCount(jobBytes))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        _ = model.stageCache.purgeHeavyCache(for: job.uid)
                        model.cacheRevision &+= 1
                    } label: {
                        Label("Purge Heavy Cache (Keep Final Subtitles)", systemImage: "trash.slash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(jobBytes == 0)
                    .help("Delete raw WAV audio, stage1 PNG crops, and contact sheets for this job while preserving SwiftData cues, manifests, and exported subtitles")

                    Menu {
                        if states.values.contains(.stale) { PurgeStaleCacheButton(job: job) }
                    ForEach(PipelineStage.allCases) { stage in
                            Button("Re-run from \(shortStageTitle(stage))") {
                                model.rerunFromStage(stage, for: job.uid)
                            }
                        }
                        Divider()
                        Button("Clear All Job Cache", role: .destructive) {
                            model.clearAllStageCache(for: job.uid)
                        }
                    } label: {
                        Label("Re-run from Stage…", systemImage: "arrow.trianglehead.2.counterclockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .menuStyle(.borderedButton)
                    .help("Invalidate a stage and its downstream dependents while reusing valid upstream caches")
                } header: {
                    HStack(spacing: Space.xs) {
                        Text("Stage Cache")
                        InfoPopoverButton(
                            title: "Resumable Per-Stage Cache",
                            message: "Each job saves stage artifacts under jobs/<jobID>/ with SHA-256 dependency fingerprints. Changing your Stage 2 VLM or Show Glossary marks Stage 2, 2.5, and 3.5 stale while keeping Stage 1 cues and Stage 1.5 audio STT cached so you never wait for redundant ffmpeg work."
                        )
                    }
                }

                let totalUsage = manifest.totalTokenUsage
                if !totalUsage.isEmpty {
                    Section {
                        LabeledContent("Input Tokens") {
                            let cachedNote = totalUsage.cachedTokens > 0
                                ? " (\(StageTokenUsage.formatCompactCount(totalUsage.cachedTokens)) cached)"
                                : ""
                            Text("\(StageTokenUsage.formatCompactCount(totalUsage.inputTokens))\(cachedNote)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        LabeledContent("Output Tokens") {
                            Text(StageTokenUsage.formatCompactCount(totalUsage.outputTokens))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        LabeledContent("API Requests") {
                            Text("\(totalUsage.requestCount)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        if totalUsage.savedCuesCount > 0 {
                            LabeledContent("Cues Saved") {
                                Text("\(totalUsage.savedCuesCount) (dedup / fast-path)")
                                    .monospacedDigit()
                                    .foregroundStyle(Surface.success)
                            }
                        }
                    } header: {
                        HStack(spacing: Space.xs) {
                            Text("API Usage")
                            InfoPopoverButton(
                                title: "Per-Episode Token & Request Telemetry",
                                message: "Actual input, prefix-cached, output tokens, and request count reported by your LLM provider for this episode. Prefix-cache ordering, sparse JSON output, whole-episode single-shot text stages, and crop deduplication minimize credit usage automatically."
                            )
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func shortStageTitle(_ stage: PipelineStage) -> String {
        switch stage {
        case .stage1CueDetection: "Stage 1 · Cue Detection"
        case .stage15AudioSTT: "Stage 1.5 · Audio STT"
        case .stage2VisionOCR: "Stage 2 · Vision OCR"
        case .stage25Enrichment: "Stage 2.5 · Enrichment"
        case .stage35TranslationQA: "Stage 3.5 · QA"
        }
    }

    private func badgeTone(for state: StageCacheState) -> StatusTone {
        switch state {
        case .cached: .ready
        case .stale: .warning
        case .running: .info
        case .pending, .disabled: .neutral
        }
    }

    private func presentAttachCompanionPanel(for jobUID: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Attach Companion Video or Audio"
        panel.message = "Choose a matching episode video (.mkv, .mp4, .mov, .vob) or audio (.wav, .m4a, .flac, .ac3, .mp3) file for Audio STT cross-checking."
        panel.prompt = "Attach Media"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .movie,
            .audio,
            .mpeg4Movie,
            .quickTimeMovie,
            UTType(filenameExtension: "mkv") ?? .data,
            UTType(filenameExtension: "vob") ?? .data,
            UTType(filenameExtension: "ac3") ?? .data,
            UTType(filenameExtension: "flac") ?? .data,
            UTType(filenameExtension: "m4a") ?? .data,
            UTType(filenameExtension: "wav") ?? .data,
        ]
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await model.attachCompanionMedia(url: url, to: jobUID, undoManager: undoManager)
            }
        }
    }
}

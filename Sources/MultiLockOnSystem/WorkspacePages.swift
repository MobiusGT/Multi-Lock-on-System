import MultiLockOnSystemKit
import SwiftData
import SwiftUI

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
    @Query(sort: \ExtractionJob.createdAt, order: .reverse) private var jobs: [ExtractionJob]
    @Query private var cues: [SubtitleCue]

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
                LabeledContent("Loaded Cues", value: "\(cues.count)")
            }

            if let job = selectedJob {
                let states = model.stageCacheStates(for: job)
                let manifest = model.stageCacheManifest(for: job)

                Section("Selected Job") {
                    LabeledContent("Title", value: job.title)
                    LabeledContent("Status", value: job.status.title)
                    LabeledContent("Audio Track", value: job.selectedAudioTrackLabel)
                    LabeledContent("Show Preset", value: job.presetName)
                }

                Section {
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
                                            .foregroundStyle(.tertiary)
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

                    Menu {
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
}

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

// MARK: - Flagged Review

struct FlaggedReviewPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(sort: \SubtitleCue.index, order: .forward) private var cues: [SubtitleCue]

    private var flaggedCues: [SubtitleCue] {
        cues.filter { cue in
            guard cue.isFlagged else { return false }
            guard !model.searchText.isEmpty else { return true }
            return cue.editedText.localizedStandardContains(model.searchText)
                || cue.engineAText.localizedStandardContains(model.searchText)
                || cue.engineBText.localizedStandardContains(model.searchText)
                || cue.sttEnglish.localizedStandardContains(model.searchText)
        }
    }

    private var subtitleText: String {
        if cues.isEmpty { return "No cues loaded" }
        return "\(flaggedCues.count) flagged of \(cues.count) cues"
    }

    var body: some View {
        Group {
            if cues.isEmpty {
                VStack(alignment: .leading, spacing: Space.lg) {
                    ContentUnavailableView {
                        Label("No Cues to Review", systemImage: SidebarItem.flaggedReview.symbol)
                    } description: {
                        Text("Extract a video in Capture & Queue to review flagged subtitles here.")
                    } actions: {
                        Button("Go to Capture & Queue") {
                            model.sidebar = .captureQueue
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("empty", area: "page")
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
            } else if flaggedCues.isEmpty {
                VStack(alignment: .leading, spacing: Space.lg) {
                    ContentUnavailableView {
                        Label("All Flagged Cues Verified", systemImage: "checkmark.seal")
                    } description: {
                        Text("Every flagged cue has been reviewed. Switch to All Cues or export your subtitles.")
                    } actions: {
                        Button("Export…") {
                            // Export wired in Milestone 6.
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("verified", area: "page")
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        ForEach(flaggedCues, id: \.uid) { cue in
                            FlaggedCueCard(
                                cue: cue,
                                isSelected: model.selectedCueUID == cue.uid,
                                onSelect: { model.selectedCueUID = cue.uid },
                                onVerify: {
                                    model.selectedCueUID = cue.uid
                                    model.verifySelectedCue(undoManager: undoManager)
                                }
                            )
                        }
                    }
                    .gridProbe("list", area: "page")
                    .padding(Space.margin)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .gridArea("page")
                }
            }
        }
        .navigationTitle(SidebarItem.flaggedReview.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItem {
                Button("Export…", systemImage: "square.and.arrow.up") {
                    // Export wired in Milestone 6.
                }
                .disabled(cues.isEmpty)
                .help("Export .srt, styled .ass, and optional release notes (Command-E)")
            }
        }
    }
}

private struct FlaggedCueCard: View {
    @Environment(\.appearsActive) private var appearsActive
    let cue: SubtitleCue
    let isSelected: Bool
    let onSelect: () -> Void
    let onVerify: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let border: Color = isSelected
            ? (appearsActive ? Palette.accent : Surface.hairline)
            : Surface.hairline

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Text("#\(String(format: "%03d", cue.index))")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(cue.formattedTimeRange)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                ForEach(cue.flagReasons, id: \.self) { reason in
                    StatusBadge(title: reason, symbol: "exclamationmark.triangle.fill", tone: .warning)
                }
                Button("Verify", action: onVerify)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Mark cue reviewed and accepted")
            }

            Text(cue.editedText)
                .font(.body)
                .foregroundStyle(.primary)

            if cue.engineAText != cue.engineBText && !cue.engineBText.isEmpty {
                HStack(spacing: Space.sm) {
                    Image(systemName: "sparkles")
                        .font(.caption)
                        .foregroundStyle(Palette.accentText)
                    Text("Engine A: \(cue.engineAText.isEmpty ? "(no cue detected)" : cue.engineAText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
    }
}

// MARK: - STT Compare

struct STTComparePage: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \SubtitleCue.index, order: .forward) private var cues: [SubtitleCue]

    private var alignedCues: [SubtitleCue] {
        let withSTT = cues.filter { !$0.sttOriginal.isEmpty || !$0.sttEnglish.isEmpty }
        guard !model.searchText.isEmpty else { return withSTT }
        return withSTT.filter {
            $0.editedText.localizedStandardContains(model.searchText)
                || $0.sttOriginal.localizedStandardContains(model.searchText)
                || $0.sttRomanized.localizedStandardContains(model.searchText)
                || $0.sttEnglish.localizedStandardContains(model.searchText)
        }
    }

    private var subtitleText: String {
        alignedCues.isEmpty ? "No transcript loaded" : "\(alignedCues.count) aligned cues"
    }

    var body: some View {
        Group {
            if alignedCues.isEmpty {
                VStack(alignment: .leading, spacing: Space.lg) {
                    ContentUnavailableView {
                        Label("No Transcript Loaded", systemImage: SidebarItem.sttCompare.symbol)
                    } description: {
                        Text("Enable an Audio STT engine and extract a job to compare spoken transcripts beside OCR cues.")
                    } actions: {
                        Button("Go to Capture & Queue") {
                            model.sidebar = .captureQueue
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("empty", area: "page")
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        ForEach(alignedCues, id: \.uid) { cue in
                            SectionCard {
                                VStack(alignment: .leading, spacing: Space.sm) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text("#\(String(format: "%03d", cue.index))")
                                            .font(.caption.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                        Text(cue.formattedTimeRange)
                                            .font(.caption)
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        if cue.isVerified {
                                            StatusBadge(title: "Verified", symbol: "checkmark.circle.fill", tone: .ready)
                                        }
                                    }

                                    Text(cue.editedText)
                                        .font(.body)
                                        .foregroundStyle(.primary)

                                    Divider()

                                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.md, verticalSpacing: Space.xs) {
                                        if !cue.sttOriginal.isEmpty {
                                            GridRow {
                                                Text("Transcript")
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(.secondary)
                                                Text(cue.sttOriginal)
                                                    .font(.callout)
                                            }
                                        }
                                        if !cue.sttRomanized.isEmpty {
                                            GridRow {
                                                Text("Romanization")
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(.secondary)
                                                Text(cue.sttRomanized)
                                                    .font(.callout)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        if !cue.sttEnglish.isEmpty {
                                            GridRow {
                                                Label("STT Translation", systemImage: "sparkles")
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(Palette.accentText)
                                                Text(cue.sttEnglish)
                                                    .font(.callout)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .gridProbe("cards", area: "page")
                    .padding(Space.margin)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .gridArea("page")
                }
            }
        }
        .navigationTitle(SidebarItem.sttCompare.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItem {
                Button("Export…", systemImage: "square.and.arrow.up") {
                    // Export wired in Milestone 6.
                }
                .disabled(alignedCues.isEmpty)
                .help("Export .srt, styled .ass, and optional release notes (Command-E)")
            }
        }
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
                                model.invalidateStageCache(from: stage, for: job.uid)
                                if stage == .stage1CueDetection {
                                    model.startStage1Extraction(for: job.uid, forceRerun: true)
                                } else if stage == .stage2VisionOCR {
                                    model.startStage2Extraction(for: job.uid, forceRerun: true)
                                }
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

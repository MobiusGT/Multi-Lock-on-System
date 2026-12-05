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

// MARK: - Capture & Queue

struct CaptureQueuePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \ExtractionJob.createdAt, order: .reverse) private var jobs: [ExtractionJob]

    private var filteredJobs: [ExtractionJob] {
        guard !model.searchText.isEmpty else { return jobs }
        return jobs.filter {
            $0.title.localizedStandardContains(model.searchText)
                || $0.presetName.localizedStandardContains(model.searchText)
        }
    }

    private var readiness: ReadinessSummary {
        model.activeReadinessSummary()
    }

    private var subtitleText: String {
        jobs.isEmpty ? "No jobs queued" : "\(jobs.count) \(jobs.count == 1 ? "job" : "jobs") in queue"
    }

    @ViewBuilder
    private var readinessBanner: some View {
        if !readiness.isReady {
            InlineBanner(
                symbol: "exclamationmark.triangle.fill",
                title: readiness.bannerTitle,
                detail: "Install or locate these tools in Settings to run extraction jobs.",
                tone: .warning,
                actionTitle: "Open Dependencies…",
                actionHelp: "Open Settings to install missing tools (⌘,)"
            ) {
                model.settingsTab = .dependencies
                openSettings()
            }
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            .gridProbe("banner", area: "page")
        }
    }

    var body: some View {
        Group {
            if jobs.isEmpty {
                VStack(alignment: .leading, spacing: Space.lg) {
                    readinessBanner
                    ContentUnavailableView {
                        Label("No Videos Queued", systemImage: SidebarItem.captureQueue.symbol)
                    } description: {
                        Text("Drop .mkv, .mp4, or .mov files here to inspect frames, configure zones, and extract subtitles.")
                    } actions: {
                        Button("Add Video…") {
                            // Video picker wired in Milestone 2.
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("empty", area: "page")
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
                .animation(Motion.appear(reduceMotion: reduceMotion), value: readiness.isReady)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        readinessBanner
                        SectionCard {
                            VStack(alignment: .leading, spacing: Space.sm) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text("Queue Overview")
                                        .font(.headline)
                                    Spacer()
                                    StatusBadge(
                                        title: model.isExtracting ? "Extracting" : "Ready",
                                        symbol: model.isExtracting ? "arrow.trianglehead.2.clockwise" : "checkmark.circle.fill",
                                        tone: model.isExtracting ? .info : .ready
                                    )
                                }
                                Text("Select a job to inspect audio tracks, configure crop zones, and run stage-cached extraction.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .gridProbe("overview", area: "page")

                        VStack(alignment: .leading, spacing: Space.sm) {
                            ForEach(filteredJobs, id: \.uid) { job in
                                JobSummaryCard(
                                    job: job,
                                    isSelected: model.selectedJobUID == job.uid
                                ) {
                                    model.selectedJobUID = job.uid
                                }
                            }
                        }
                        .gridProbe("jobs", area: "page")
                    }
                    .padding(Space.margin)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .gridArea("page")
                }
            }
        }
        .navigationTitle(SidebarItem.captureQueue.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                Button("Add Video…", systemImage: "plus") {
                    // Video file importer wired in Milestone 2.
                }
                .help("Add one or more video files to the Queue (Command-O)")

                Button(
                    model.isExtracting ? "Stop" : "Extract",
                    systemImage: model.isExtracting ? "stop.fill" : "play.fill"
                ) {
                    model.isExtracting.toggle()
                }
                .disabled(jobs.isEmpty && !model.isExtracting)
                .help(model.isExtracting ? "Stop the active extraction stage (Command-Period)" : "Run the extraction pipeline for the selected job (Command-R)")
            }
        }
    }
}

private struct JobSummaryCard: View {
    @Environment(\.appearsActive) private var appearsActive
    let job: ExtractionJob
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let border: Color = isSelected
            ? (appearsActive ? Palette.accent : Surface.hairline)
            : Surface.hairline

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: Space.md) {
                Image(systemName: "film")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Palette.accentText : .secondary)
                    .frame(width: Space.xxl)

                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                        Text(job.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        StatusBadge(
                            title: job.status.title,
                            symbol: job.status.symbol,
                            tone: job.status == .completed ? .ready : (job.status == .failed ? .error : .neutral)
                        )
                    }
                    HStack(spacing: Space.md) {
                        Text(job.selectedAudioTrackLabel)
                        Text("•")
                        Text(job.presetName)
                        if job.cueCount > 0 {
                            Text("•")
                            Text("\(job.cueCount) cues (\(job.flaggedCount) flagged)")
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.card, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        }
        .buttonStyle(.plain)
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

// MARK: - Presets & Glossary

struct PresetsGlossaryPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]

    private var subtitleText: String {
        presets.isEmpty ? "No presets saved" : "\(presets.count) show \(presets.count == 1 ? "preset" : "presets")"
    }

    var body: some View {
        Group {
            if presets.isEmpty {
                VStack(alignment: .leading, spacing: Space.lg) {
                    ContentUnavailableView {
                        Label("No Show Presets", systemImage: SidebarItem.presetsGlossary.symbol)
                    } description: {
                        Text("Save crop zones, exclusion masks, style samples, and glossary terms once to reuse across episodes.")
                    } actions: {
                        Button("New Show Preset") {
                            model.addPreset(undoManager: undoManager)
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
                        ForEach(presets, id: \.uid) { preset in
                            SectionCard {
                                VStack(alignment: .leading, spacing: Space.sm) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(preset.name)
                                            .font(.headline)
                                        Spacer()
                                        StatusBadge(
                                            title: preset.sourceLanguage.uppercased(),
                                            symbol: "globe",
                                            tone: .info
                                        )
                                    }
                                    HStack(spacing: Space.md) {
                                        Text(preset.hasTopZone ? "Bottom + Top Zones" : "Bottom Zone")
                                        Text("•")
                                        Text("\(preset.exclusionMaskCount) \(preset.exclusionMaskCount == 1 ? "Exclusion Mask" : "Exclusion Masks")")
                                            .monospacedDigit()
                                        Text("•")
                                        Text("\(preset.styleSampleCount) \(preset.styleSampleCount == 1 ? "Style Sample" : "Style Samples")")
                                            .monospacedDigit()
                                        Text("•")
                                        Text("\(preset.glossaryTerms.count) \(preset.glossaryTerms.count == 1 ? "Glossary Term" : "Glossary Terms")")
                                            .monospacedDigit()
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                    if !preset.glossaryTerms.isEmpty {
                                        Text(preset.glossaryTerms.joined(separator: ", "))
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                            .contextMenu {
                                Button("Delete", role: .destructive) {
                                    model.deletePreset(uid: preset.uid, undoManager: undoManager)
                                }
                            }
                        }
                    }
                    .gridProbe("presets", area: "page")
                    .padding(Space.margin)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .gridArea("page")
                }
            }
        }
        .navigationTitle(SidebarItem.presetsGlossary.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItem {
                Button("New Show Preset", systemImage: "plus") {
                    model.addPreset(undoManager: undoManager)
                }
                .help("Create a reusable Show Preset")
            }
        }
    }
}

// MARK: - Inspector

struct InspectorPanel: View {
    @Environment(AppModel.self) private var model
    @Query private var jobs: [ExtractionJob]
    @Query private var cues: [SubtitleCue]

    var body: some View {
        Form {
            Section("Workspace") {
                LabeledContent("Active Page", value: (model.sidebar ?? .captureQueue).title)
                LabeledContent("Queued Jobs", value: "\(jobs.count)")
                LabeledContent("Loaded Cues", value: "\(cues.count)")
            }

            if let uid = model.selectedJobUID, let job = jobs.first(where: { $0.uid == uid }) {
                Section("Selected Job") {
                    LabeledContent("Title", value: job.title)
                    LabeledContent("Status", value: job.status.title)
                    LabeledContent("Audio Track", value: job.selectedAudioTrackLabel)
                    LabeledContent("Show Preset", value: job.presetName)
                }
            }
        }
        .formStyle(.grouped)
    }
}

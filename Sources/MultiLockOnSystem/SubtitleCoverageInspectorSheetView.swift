import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 12-21a Subtitle Coverage Inspector, Broadcast CC & On-Device SoundAnalysis SDH Sheet

struct SubtitleCoverageInspectorSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    let request: CoverageInspectorRequest

    @State private var heatmapMode: TimingHeatmapMetricMode = .combined
    @State private var selectedSegment: CoverageLaneSegment? = nil
    @State private var showSoundEventsSection = true
    @State private var showGapsSection = true
    @State private var appliedSDHMessage: String? = nil

    private var scope: CoverageInspectorScope { request.scope }
    private var keyID: UUID { scope.storageKeyID }

    private var coverageReport: SubtitleCoverageReport {
        model.buildCoverageReport(for: scope)
    }

    private var heatmapReport: TimingHeatmapReport {
        model.buildTimingHeatmap(for: scope, metricMode: heatmapMode)
    }

    private var soundEvents: [SoundEventCue] {
        model.soundEventsByScopeID[keyID] ?? []
    }

    private var selectedSoundEventCount: Int {
        soundEvents.count(where: \.isIncluded)
    }

    private var broadcastCCCues: [BroadcastCaptionCue] {
        model.broadcastCCCuesByScopeID[keyID] ?? []
    }

    private var broadcastCCLabel: String? {
        model.broadcastCCSourceLabelByScopeID[keyID]
    }

    var body: some View {
        let report = coverageReport
        let heatmap = heatmapReport

        VStack(alignment: .leading, spacing: 0) {
            headerBar(report: report)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if let error = model.soundEventErrorMessage {
                        InlineBanner(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Coverage / SoundAnalysis Notice",
                            detail: error,
                            tone: .error,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss notice"
                        ) {
                            model.soundEventErrorMessage = nil
                        }
                    }

                    if let status = appliedSDHMessage ?? model.soundEventStatusMessage {
                        InlineBanner(
                            symbol: "checkmark.circle.fill",
                            title: "Coverage Inspector",
                            detail: status,
                            tone: .info,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss status message"
                        ) {
                            appliedSDHMessage = nil
                            model.soundEventStatusMessage = nil
                        }
                    }

                    summaryStrip(report: report, heatmap: heatmap)
                    heatmapSection(heatmap: heatmap)
                    lanesSection(report: report)
                    broadcastCCSection
                    uncoveredGapsSection(report: report)
                    soundEventsSection
                }
                .padding(Space.margin)
            }

            Divider()
            footerBar
        }
        .frame(width: 768, height: 680)
        .noInitialFocus()
        .onDisappear {
            if model.isScanningSoundEvents {
                model.cancelSoundEventScan()
            }
        }
    }

    // MARK: - Header & Footer

    private func headerBar(report: SubtitleCoverageReport) -> some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Subtitle Coverage & SDH Inspector")
                    .font(.title3.weight(.semibold))
                Text("\(request.workspaceTitle) · \(model.coverageScopeTitle(scope)) · \(WaveformTimeFormat.clock(report.durationMs))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Coverage Inspector & On-Device SDH",
                message: "Inspects synchronized Speech (STT), Dialogue, Embedded, Broadcast CC (.scc / ARIB), Signs, on-device SoundAnalysis events, and Uncovered Gaps on one episode axis.\n\nClick any block or heatmap hotspot to jump directly to that timestamp. SoundAnalysis SDH cues are strictly opt-in and applied in one undoable ⌘Z step."
            )
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.md)
    }

    private var footerBar: some View {
        HStack {
            Text("Click any lane block or heatmap hotspot to seek directly in \(request.workspaceTitle).")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.sm)
            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .help("Close Coverage & SDH Inspector")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.md)
    }

    // MARK: - Summary Strip

    private func summaryStrip(report: SubtitleCoverageReport, heatmap: TimingHeatmapReport) -> some View {
        HStack(spacing: Space.sm) {
            let pct = Int((report.speechCoveredFraction * 100.0).rounded())
            StatusBadge(
                title: "Speech Covered \(pct)%",
                symbol: "waveform",
                tone: pct >= 95 ? .ready : (pct >= 80 ? .warning : .error)
            )
            StatusBadge(
                title: "\(report.uncoveredGaps.count) Uncovered \(report.uncoveredGaps.count == 1 ? "Gap" : "Gaps")",
                symbol: "exclamationmark.triangle",
                tone: report.uncoveredGaps.isEmpty ? .ready : .warning
            )
            if report.maskedBySignGapCount > 0 {
                StatusBadge(
                    title: "\(report.maskedBySignGapCount) Masked by Signs",
                    symbol: "signpost.right",
                    tone: .error
                )
            }
            StatusBadge(
                title: "\(heatmap.criticalBucketCount) Critical / \(heatmap.hotBucketCount) Hot",
                symbol: "flame",
                tone: heatmap.criticalBucketCount > 0 ? .error : (heatmap.hotBucketCount > 0 ? .warning : .ready)
            )
            Spacer(minLength: Space.xs)
        }
    }

    // MARK: - Timing Heatmap

    private func heatmapSection(heatmap: TimingHeatmapReport) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Subtitle Timing Heatmap", systemImage: "flame")
                        .font(.headline)
                    Spacer()
                    AdaptiveOptionPicker(
                        "Metric",
                        options: TimingHeatmapMetricMode.allCases,
                        selection: $heatmapMode,
                        help: "Choose which timing pressure metric drives the heatmap"
                    ) { $0.title }
                    .labelsHidden()
                    .controlSize(.small)
                }

                SubtitleTimingHeatmapStrip(
                    report: heatmap,
                    stripHeight: 16
                ) { ms in
                    model.seekFromCoverageInspector(toMs: ms, scope: scope)
                }

                HStack(spacing: Space.md) {
                    if let peak = heatmap.peakBucket, peak.score > 0 {
                        Text("Peak hotspot: \(peak.tooltipSummary)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Jump to Peak") {
                            model.seekFromCoverageInspector(toMs: peak.midpointMs, scope: scope)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Seek directly to the highest-pressure timing hotspot")
                    } else {
                        Text("All buckets are calm within the \(Int(heatmap.cpsCeiling)) CPS ceiling.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Synchronized 7-Lane Coverage Canvas

    private func lanesSection(report: SubtitleCoverageReport) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                Label("Synchronized Coverage Lanes", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.headline)

                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(CoverageLaneKind.allCases) { lane in
                        let segments = report.segments(for: lane)
                        HStack(spacing: Space.sm) {
                            HStack(spacing: Space.xs) {
                                Image(systemName: lane.symbol)
                                    .font(.caption)
                                    .foregroundStyle(laneInk(lane))
                                    .frame(width: 16, alignment: .center)
                                Text(lane.title)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                            }
                            .frame(width: 120, alignment: .leading)

                            CoverageLaneTrackBar(
                                lane: lane,
                                segments: segments,
                                durationMs: report.durationMs,
                                selectedSegmentID: selectedSegment?.id,
                                tint: laneInk(lane)
                            ) { segment, clickMs in
                                selectedSegment = segment
                                model.seekFromCoverageInspector(toMs: segment?.startMs ?? clickMs, scope: scope)
                            }

                            Text("\(segments.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 32, alignment: .trailing)
                        }
                    }
                }

                if let seg = selectedSegment {
                    HStack(spacing: Space.sm) {
                        StatusBadge(title: seg.lane.title, symbol: seg.lane.symbol, tone: .info)
                        Text("\(WaveformTimeFormat.clock(seg.startMs)) → \(WaveformTimeFormat.clock(seg.endMs))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(seg.label)
                            .font(.caption)
                            .lineLimit(1)
                        if let detail = seg.detail {
                            Text("· \(detail)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Seek") {
                            model.seekFromCoverageInspector(toMs: seg.startMs, scope: scope)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Jump playback and selection to \(WaveformTimeFormat.clock(seg.startMs))")
                    }
                    .padding(.top, Space.xs)
                }
            }
        }
    }

    // MARK: - Broadcast Captions (.scc / ARIB STD-B24)

    private var broadcastCCSection: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Broadcast Captions (EIA-608 .scc & ARIB STD-B24)", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.headline)
                    Spacer()
                    if !broadcastCCCues.isEmpty {
                        StatusBadge(
                            title: "\(broadcastCCCues.count) Captions",
                            symbol: "captions.bubble.fill",
                            tone: .info
                        )
                    }
                }

                HStack(spacing: Space.sm) {
                    Button("Import Broadcast Captions (.scc / ARIB)…", systemImage: "square.and.arrow.down") {
                        presentImportBroadcastCaptionsPanel()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Import a pure-Swift decoded EIA-608 .scc or ARIB STD-B24 broadcast caption file into the CC coverage lane")

                    if !broadcastCCCues.isEmpty {
                        Button("Translate CC in AI Drafts (⌘8)", systemImage: "globe") {
                            model.handoffBroadcastCaptionsToTranslateCC(for: scope)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("Send imported broadcast captions directly into AI Drafts (⌘8) Translate CC mode")
                    }

                    Spacer()
                    if let label = broadcastCCLabel {
                        Text(label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    // MARK: - Uncovered Gaps List

    private func uncoveredGapsSection(report: SubtitleCoverageReport) -> some View {
        SectionCard {
            FullRowDisclosure(
                "Uncovered Speech Gaps (\(report.uncoveredGaps.count))",
                help: "Review spoken STT intervals missing dialogue subtitle coverage and click to seek",
                isExpanded: $showGapsSection
            ) {
                if report.uncoveredGaps.isEmpty {
                    Text("No uncovered speech gaps detected.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(report.uncoveredGaps.prefix(20)) { gap in
                            HStack(spacing: Space.sm) {
                                Text(WaveformTimeFormat.clock(gap.startMs))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(gap.sttText.isEmpty ? "Spoken interval" : gap.sttText)
                                    .font(.callout)
                                    .lineLimit(1)
                                Spacer()
                                if let masked = gap.maskedBySignCount, masked > 0 {
                                    StatusBadge(
                                        title: "Masked by \(masked) \(masked == 1 ? "Sign" : "Signs")",
                                        symbol: "signpost.right",
                                        tone: .error
                                    )
                                }
                                Button("Jump") {
                                    model.seekFromCoverageInspector(toMs: gap.startMs, scope: scope)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Jump to uncovered speech gap at \(WaveformTimeFormat.clock(gap.startMs))")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - On-Device Apple SoundAnalysis & Strictly Opt-In SDH

    private var soundEventsSection: some View {
        SectionCard {
            FullRowDisclosure(
                "On-Device Sound Events & Opt-In SDH (\(soundEvents.count))",
                help: "Scan audio locally with Apple SoundAnalysis over PsychoFrame streamPCM and optionally apply selected SDH cues with ⌘Z",
                isExpanded: $showSoundEventsSection
            ) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.sm) {
                        if model.isScanningSoundEvents {
                            let fraction = model.activityCenter.sheetSoundScan?.fraction ?? 0
                            ProgressView(value: fraction)
                                .frame(maxWidth: 200)
                            Text("\(Int((fraction * 100.0).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Button("Cancel") {
                                model.cancelSoundEventScan()
                            }
                            .controlSize(.small)
                            .help("Cancel on-device SoundAnalysis scan")
                        } else {
                            Button("Scan Sound Events (On-Device SoundAnalysis)", systemImage: "ear.and.waveform") {
                                model.runSoundEventScan(for: scope)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Stream audio locally through Apple SoundAnalysis to detect laughter, applause, music, phone rings, and other SDH cues (100% on-device)")
                        }

                        Spacer(minLength: Space.sm)

                        if !soundEvents.isEmpty {
                            Button("All") {
                                model.setAllSoundEventsIncluded(true, for: scope)
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .help("Select all detected sound events")

                            Button("None") {
                                model.setAllSoundEventsIncluded(false, for: scope)
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .help("Deselect all detected sound events")

                            Button("Export SDH Track…", systemImage: "square.and.arrow.up") {
                                presentExportSDHPanel()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(selectedSoundEventCount == 0)
                            .help("Save selected SDH sound events as a standalone .ass or .srt track")

                            Button("Apply Selected SDH Cues (⌘Z)", systemImage: "plus.bubble") {
                                let count = model.applySelectedSDHCues(for: scope, undoManager: undoManager)
                                if count > 0 {
                                    appliedSDHMessage = "Inserted \(count) opt-in SDH \(count == 1 ? "cue" : "cues"). Press ⌘Z to undo."
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(selectedSoundEventCount == 0)
                            .help("Insert checked SDH cues into the active episode or Sub Compare Master track as one atomic ⌘Z undo step")
                        }
                    }

                    if soundEvents.isEmpty && !model.isScanningSoundEvents {
                        Text("No on-device sound events scanned yet. Dialogue cues are never modified unless you click Apply Selected SDH Cues (⌘Z).")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else if !soundEvents.isEmpty {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(soundEvents) { event in
                                HStack(spacing: Space.sm) {
                                    Toggle(isOn: Binding(
                                        get: { event.isIncluded },
                                        set: { _ in model.toggleSoundEventInclusion(eventID: event.id, for: scope) }
                                    )) {
                                        HStack(spacing: Space.sm) {
                                            Text(event.sdhLabel)
                                                .font(.callout.weight(.medium))
                                            Text("\(WaveformTimeFormat.clock(event.startMs)) → \(WaveformTimeFormat.clock(event.endMs))")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                    .help("Include or exclude \(event.sdhLabel) when applying or exporting SDH cues")

                                    Spacer()
                                    Text("\(Int((event.confidence * 100.0).rounded()))%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)

                                    Button("Seek") {
                                        model.seekFromCoverageInspector(toMs: event.startMs, scope: scope)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Jump to \(event.sdhLabel) at \(WaveformTimeFormat.clock(event.startMs))")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers & Panels

    private func laneInk(_ lane: CoverageLaneKind) -> Color {
        switch lane {
        case .speech: Surface.info
        case .dialogueOCR: Surface.success
        case .embeddedSubtitles: Surface.track4Ink
        case .broadcastCC: Palette.accent
        case .signsAndTypesets: KitInk.topZone
        case .soundEvents: Surface.warning
        case .uncoveredGaps: Surface.danger
        }
    }

    private func presentImportBroadcastCaptionsPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Broadcast Captions"
        panel.message = "Choose an EIA-608 (.scc) or extracted ARIB STD-B24 (.arib, .b24, .txt) broadcast caption file."
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "scc") ?? .data,
            UTType(filenameExtension: "arib") ?? .data,
            UTType(filenameExtension: "b24") ?? .data,
            .plainText,
            .data,
        ]
        if panel.runModal() == .OK, let url = panel.url {
            Task { await model.importBroadcastCaptions(from: url, for: scope) }
        }
    }

    private func presentExportSDHPanel() {
        let panel = NSSavePanel()
        panel.title = "Export SDH Sound-Event Track"
        panel.nameFieldStringValue = "\(model.coverageScopeTitle(scope))_SDH.ass"
        panel.allowedContentTypes = [
            UTType(filenameExtension: "ass") ?? .plainText,
            UTType(filenameExtension: "srt") ?? .plainText,
        ]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try model.exportSDHTrack(for: scope, to: url, includeDialogue: false)
            } catch {
                model.soundEventErrorMessage = "Failed to export SDH track: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Synchronized Clickable Coverage Lane Bar

private struct CoverageLaneTrackBar: View {
    let lane: CoverageLaneKind
    let segments: [CoverageLaneSegment]
    let durationMs: Int
    let selectedSegmentID: UUID?
    let tint: Color
    let onTap: (CoverageLaneSegment?, Int) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        GeometryReader { geo in
            let width = Double(geo.size.width)
            let total = Double(max(1, durationMs))

            Canvas { context, size in
                guard size.width > 1 else { return }
                for seg in segments {
                    let x0 = CGFloat((Double(seg.startMs) / total) * Double(size.width))
                    let x1 = CGFloat((Double(seg.endMs) / total) * Double(size.width))
                    let w = max(2, x1 - x0)
                    let rect = CGRect(x: x0, y: 2, width: w, height: max(4, size.height - 4))
                    let fillColor: Color = seg.severity == .critical ? Surface.danger : tint.opacity(seg.id == selectedSegmentID ? 0.95 : 0.65)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(fillColor))
                    if seg.id == selectedSegmentID {
                        context.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(Palette.accent), lineWidth: 1)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onEnded { value in
                        guard width > 1 else { return }
                        let frac = min(1.0, max(0.0, Double(value.location.x) / width))
                        let clickMs = Int((frac * total).rounded())
                        let hit = segments.first { clickMs >= $0.startMs && clickMs <= $0.endMs }
                            ?? segments.min { abs($0.midpointMs - clickMs) < abs($1.midpointMs - clickMs) }
                        onTap(hit, clickMs)
                    }
            )
        }
        .frame(height: 20)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .clipShape(shape)
        .help("\(lane.title): \(segments.count) \(segments.count == 1 ? "segment" : "segments"). Click to seek.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lane.title) lane")
        .accessibilityValue("\(segments.count) segments")
    }
}

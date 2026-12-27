import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import SwiftUI

// MARK: - 12-21a Full Source Pre-Flight Sheet (`Capture & Queue` ⌘1)

struct SourcePreFlightSheetView: View {
    @Environment(AppModel.self) private var model
    private var progress: ActivityCenter.Item? { model.activityCenter.sheetPreFlight }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    let request: SourcePreFlightRequest

    @State private var integrityMode: MediaIntegrityScanMode = .demuxOnly
    @State private var includeTopZoneInApply = true
    @State private var showIntegrityIssues = false
    @State private var showContactSheet = false
    @State private var appliedCropNotice: String? = nil

    private var job: ExtractionJob? {
        model.fetchJob(uid: request.jobUID)
    }

    private var preset: ShowPreset? {
        job.flatMap { model.resolvedPreset(for: $0) }
    }

    private var report: SourcePreFlightReport? {
        model.preFlightReportByJobUID[request.jobUID]
    }

    private var contactSheetImage: NSImage? {
        guard let path = report?.contactSheet?.imagePath,
              FileManager.default.fileExists(atPath: path)
        else { return nil }
        return NSImage(contentsOfFile: path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if let error = model.preFlightErrorMessage {
                        InlineBanner(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Pre-Flight Issue",
                            detail: error,
                            tone: .error,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss this Pre-Flight error"
                        ) {
                            model.preFlightErrorMessage = nil
                        }
                    }

                    if let notice = appliedCropNotice {
                        InlineBanner(
                            symbol: "checkmark.circle.fill",
                            title: "Crop Zone Applied",
                            detail: notice,
                            tone: .ready,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss crop confirmation"
                        ) {
                            appliedCropNotice = nil
                        }
                    }

                    if model.isRunningPreFlight {
                        progressSection
                    }

                    if let report {
                        framingSection(report)
                        subtitleGuidanceSection(report)
                        commentarySection(report)
                        seasonDriftSection(report)
                        integritySection(report)
                        contactSheetSection(report)
                    } else if !model.isRunningPreFlight {
                        ContentUnavailableView(
                            "Ready to Inspect Source",
                            systemImage: "checklist.checked",
                            description: Text("Run Source Pre-Flight to detect letterbox/pillarbox bars, check embedded vs. hardsub tracks, flag commentary audio, compare Episode 1 season drift, verify packet integrity, and render a contact sheet.")
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.xxl)
                    }
                }
                .padding(Space.margin)
            }

            Divider()
            footerBar
        }
        .frame(width: LayoutMetric.sheetWide, height: 640)
        .noInitialFocus()
        .onAppear {
            if report == nil && !model.isRunningPreFlight {
                model.runSourcePreFlight(
                    forJob: request.jobUID,
                    runIntegrityScan: true,
                    integrityMode: integrityMode,
                    generateContactSheet: true
                )
            }
        }
        .onDisappear {
            if model.isRunningPreFlight {
                model.cancelSourcePreFlight()
            }
        }
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Source Pre-Flight")
                    .font(.title3.weight(.semibold))
                Text(job?.title ?? "Selected Episode")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.sm)

            AdaptiveOptionPicker(
                "Integrity",
                options: [MediaIntegrityScanMode.demuxOnly, MediaIntegrityScanMode.demuxAndDecode],
                selection: $integrityMode,
                help: "Demux Only checks packet timing and corruption flags quickly; Demux & Decode also decodes frames"
            ) { mode in
                mode == .demuxOnly ? "Fast Demux" : "Full Decode"
            }
            .labelsHidden()
            .controlSize(.small)

            if model.isRunningPreFlight {
                Button("Cancel") {
                    model.cancelSourcePreFlight()
                }
                .controlSize(.small)
                .help("Cancel the in-progress Source Pre-Flight scan")
            } else {
                Button("Re-Scan", systemImage: "arrow.clockwise") {
                    model.runSourcePreFlight(
                        forJob: request.jobUID,
                        runIntegrityScan: true,
                        integrityMode: integrityMode,
                        generateContactSheet: true
                    )
                }
                .controlSize(.small)
                .help("Re-run CropBlock framing detection, MediaIntegrityScanner, Contact Sheet, and Episode 1 drift checks")
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.md)
    }

    private var footerBar: some View {
        HStack {
            Text("Read-only diagnostic until you explicitly apply suggested Crop Zones (⌘Z).")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.sm)
            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .help("Close Source Pre-Flight")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.md)
    }

    private var progressSection: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text(progress?.summary ?? "Running Source Pre-Flight…")
                        .font(.callout.weight(.medium))
                    Spacer()
                    Text("\(Int(((progress?.fraction ?? 0) * 100.0).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: (progress?.fraction ?? 0))
            }
        }
    }

    // MARK: - Sections

    private func framingSection(_ report: SourcePreFlightReport) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Letterbox / Pillarbox & Crop Zones", systemImage: "crop")
                        .font(.headline)
                    Spacer()
                    if let crop = report.cropDetection {
                        StatusBadge(
                            title: crop.framingKind.title,
                            symbol: crop.hasMatteBars ? "rectangle.inset.filled" : "rectangle",
                            tone: crop.hasMatteBars ? .info : .ready
                        )
                    } else {
                        StatusBadge(title: "Offline Media", symbol: "film.slash", tone: .neutral)
                    }
                }

                if let crop = report.cropDetection {
                    Text(crop.matteSummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    Grid(alignment: .leading, horizontalSpacing: Space.lg, verticalSpacing: Space.xs) {
                        GridRow {
                            Text("Active Picture")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(crop.activePixelRect.summary) · \(crop.aspectRatioLabel)")
                                .font(.caption.monospacedDigit())
                        }
                        GridRow {
                            Text("Sampled Frames")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(crop.usedFrameCount) of \(crop.sampledFrameCount) frames used (\(crop.ignoredBlackFrameCount) fade-to-black skipped)")
                                .font(.caption.monospacedDigit())
                        }
                        GridRow {
                            Text("Suggested Bottom Zone")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            let px = CropFilterBuilder.codedPixelRect(
                                for: crop.suggestedBottomCropZone,
                                codedWidth: crop.codedWidth,
                                codedHeight: crop.codedHeight
                            )
                            Text(px.summary)
                                .font(.caption.monospacedDigit())
                        }
                    }

                    HStack(spacing: Space.sm) {
                        if let preset, preset.hasTopZone {
                            Toggle("Also update Top (\\an8) zone", isOn: $includeTopZoneInApply)
                                .toggleStyle(.checkbox)
                                .font(.caption)
                                .help("Apply the suggested top subtitle zone inside the active picture alongside the bottom zone")
                        }
                        Spacer(minLength: Space.sm)
                        Button("Apply Suggested Crop Zone (⌘Z)", systemImage: "viewfinder") {
                            guard let presetUID = preset?.uid else { return }
                            if model.applySuggestedCropZones(
                                crop,
                                toPresetUID: presetUID,
                                includeTopZone: includeTopZoneInApply,
                                undoManager: undoManager
                            ) {
                                appliedCropNotice = "Updated “\(preset?.name ?? "Show Preset")” Crop Zones inside \(crop.activePixelRect.width)×\(crop.activePixelRect.height) active picture. Press ⌘Z to undo."
                            } else {
                                appliedCropNotice = "Show Preset already matches the suggested Crop Zone."
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(preset == nil)
                        .help("Apply CropBlock's active-picture subtitle Crop Zone to the assigned Show Preset as one undoable ⌘Z step")
                    }
                    .padding(.top, Space.xs)
                } else {
                    Text("Video frames were not sampled (media is offline or standalone bitmap input). Attach the video to compute letterbox/pillarbox crop suggestions.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func subtitleGuidanceSection(_ report: SourcePreFlightReport) -> some View {
        let guidance = report.subtitleGuidance
        let tone: StatusTone = switch guidance.recommendation {
        case .useEmbeddedTextTrack: .ready
        case .runBitmapOCR: .info
        case .runHardsubOCR: .neutral
        }
        return SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Subtitle Source Guidance", systemImage: guidance.recommendation.symbol)
                        .font(.headline)
                    Spacer()
                    StatusBadge(
                        title: guidance.recommendation.title,
                        symbol: guidance.recommendation.symbol,
                        tone: tone
                    )
                }
                Text(guidance.headline)
                    .font(.callout.weight(.medium))
                Text(guidance.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let rec = guidance.recommendedTrack {
                    Text("Recommended track: \(rec.displayLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func commentarySection(_ report: SourcePreFlightReport) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Audio & Commentary Check", systemImage: "mic.slash")
                        .font(.headline)
                    Spacer()
                    StatusBadge(
                        title: report.commentaryWarnings.isEmpty ? "No Commentary Flagged" : "\(report.commentaryWarnings.count) Flagged",
                        symbol: report.commentaryWarnings.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                        tone: report.commentaryWarnings.isEmpty ? .ready : .warning
                    )
                }

                if report.commentaryWarnings.isEmpty {
                    Text("No director/cast commentary or mismatched secondary audio tracks were detected across \(report.probedInfo.audioTracks.count) audio \(report.probedInfo.audioTracks.count == 1 ? "stream" : "streams").")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(report.commentaryWarnings) { warning in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(warning.trackLabel)
                                .font(.callout.weight(.medium))
                            Text(warning.reasons.joined(separator: " • "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func seasonDriftSection(_ report: SourcePreFlightReport) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Episode 1 Season-Baseline Drift", systemImage: "square.stack.3d.up")
                        .font(.headline)
                    Spacer()
                    StatusBadge(
                        title: report.seasonDriftFindings.isEmpty ? "Matches Baseline" : "\(report.seasonDriftFindings.count) Drift \(report.seasonDriftFindings.count == 1 ? "Finding" : "Findings")",
                        symbol: report.seasonDriftFindings.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                        tone: report.seasonDriftFindings.isEmpty ? .ready : (report.seasonDriftFindings.contains { $0.severity == .critical } ? .error : .warning)
                    )
                }

                if let baselineTitle = report.baselineEpisodeTitle {
                    Text("Baseline: \(baselineTitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if report.seasonDriftFindings.isEmpty {
                    Text("Resolution, frame rate, aspect ratio, audio layout, and subtitle stream structure match the Episode 1 baseline.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(report.seasonDriftFindings) { finding in
                        HStack(alignment: .top, spacing: Space.sm) {
                            Image(systemName: finding.severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(finding.severity == .critical ? Surface.danger : Surface.warning)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(finding.summary)
                                    .font(.callout.weight(.medium))
                                Text("\(finding.category.title): Baseline \(finding.baselineValue) → Episode \(finding.episodeValue)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func integritySection(_ report: SourcePreFlightReport) -> some View {
        let integrity = report.integritySummary
        let tone: StatusTone = switch integrity.status {
        case .clean: .ready
        case .warnings: .warning
        case .corrupt: .error
        case .notRun, .unavailable: .neutral
        }
        return SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Media Integrity (\(integrity.scanModeLabel))", systemImage: "checkmark.shield")
                        .font(.headline)
                    Spacer()
                    StatusBadge(
                        title: integrity.status.title,
                        symbol: integrity.status == .clean ? "checkmark.circle.fill" : "exclamationmark.shield",
                        tone: tone
                    )
                }

                Text(integrity.detailMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if !integrity.sampleIssues.isEmpty {
                    FullRowDisclosure(
                        "Stream Integrity Findings (\(integrity.sampleIssues.count))",
                        help: "Inspect packet corruption, decode errors, and timestamp discontinuities found by MediaIntegrityScanner",
                        isExpanded: $showIntegrityIssues
                    ) {
                        ForEach(integrity.sampleIssues) { issue in
                            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                                Text("Stream #\(issue.streamIndex) (\(issue.mediaType))")
                                    .font(.caption.weight(.medium))
                                if let ts = issue.timestampMs {
                                    Text(WaveformTimeFormat.clock(ts))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text("\(issue.kind): \(issue.detail)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
    }

    private func contactSheetSection(_ report: SourcePreFlightReport) -> some View {
        SectionCard {
            FullRowDisclosure(
                "Contact Sheet Preview",
                collapsedTitle: report.contactSheet.map { "Contact Sheet Preview (\($0.tileCount) frames · \($0.width)×\($0.height))" } ?? "Contact Sheet Preview (Unavailable)",
                help: "Expand to inspect the sampled contact sheet stored under backup-excluded Cache/<id>/preflight/",
                isExpanded: $showContactSheet
            ) {
                if let sheet = report.contactSheet, let nsImage = contactSheetImage {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .strokeBorder(Surface.hairline, lineWidth: 1)
                            )
                            .accessibilityLabel("Contact sheet with \(sheet.tileCount) sampled frames")

                        Text("Cached in disposable preflight storage (\(sheet.columns)×\(sheet.rows) grid, \(sheet.width)×\(sheet.height) px).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("No contact sheet generated yet. Re-scan with the video file available to render a 4×3 thumbnail sheet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

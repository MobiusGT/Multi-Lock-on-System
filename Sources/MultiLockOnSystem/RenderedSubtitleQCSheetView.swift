import AppKit
import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 12-15b-2 PsychoFrame v0.4.1 Bridges (Rendered QC, 3-State Font Portability & Visual Diff)

/// Pure off-main `PsychoFrame v0.4.1` bridge for `RenderedSubtitleQCEngine`.
/// Uses the dormant video path (`mediaSource: nil`) for full-episode sweeps and requests
/// composited video frames ONLY on demand for a single flagged timestamp.
extension RenderedSubtitleQCEngine {
    nonisolated static func loadFontSources(from paths: [String]) -> [ASSFontSource] {
        var sources: [ASSFontSource] = []
        var seen: Set<String> = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let url = URL(fileURLWithPath: trimmed)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            let key = url.standardizedFileURL.path.lowercased()
            guard seen.insert(key).inserted else { continue }
            if isDir.boolValue {
                sources.append(.directory(url))
            } else if let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty {
                sources.append(.data(name: url.lastPathComponent, data: data))
            }
        }
        return sources
    }

    /// Streams `PsychoFrameTools.inspectASS` off `@MainActor` using the dormant video path (`mediaSource: nil`),
    /// honoring cooperative cancellation and optional `ResourceBudgetCoordinator` request-slot coordination.
    @concurrent
    nonisolated static func inspectWithPsychoFrame(
        script: String,
        canvasWidth: Int,
        canvasHeight: Int,
        fontSources: [ASSFontSource] = [],
        times: ASSSampleTimes = .midpoints,
        allowSystemFontFallback: Bool = true,
        budget: ResourceBudgetCoordinator? = nil
    ) async throws -> RenderedSubtitleQCReport {
        let samples = try await collectSamplesWithPsychoFrame(
            script: script,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            fontSources: fontSources,
            times: times,
            allowSystemFontFallback: allowSystemFontFallback,
            budget: budget
        )
        try Task.checkCancellation()
        return analyze(samples: samples)
    }

    @concurrent
    nonisolated static func collectSamplesWithPsychoFrame(
        script: String,
        canvasWidth: Int,
        canvasHeight: Int,
        fontSources: [ASSFontSource] = [],
        times: ASSSampleTimes = .midpoints,
        allowSystemFontFallback: Bool = true,
        budget: ResourceBudgetCoordinator? = nil
    ) async throws -> [RenderedInspectionSampleInput] {
        try Task.checkCancellation()
        var token: UUID?
        if let budget {
            token = await budget.reserve(.request, units: 1)
        }
        defer {
            if let budget, let token {
                Task { await budget.release(token) }
            }
        }

        let request = ASSBatchInspectionRequest(
            script: .string(script),
            canvasSize: VideoSize(width: max(1, canvasWidth), height: max(1, canvasHeight)),
            times: times,
            fonts: fontSources,
            mediaSource: nil,
            includeCompositedFrame: false,
            allowSystemFontFallback: allowSystemFontFallback,
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var collected: [RenderedInspectionSampleInput] = []
        for try await sample in PsychoFrameTools.inspectASS(request) {
            try Task.checkCancellation()
            collected.append(mapSample(sample))
        }
        try Task.checkCancellation()
        return collected
    }

    /// Captures an on-demand composited video + subtitle preview frame ONLY for one flagged timestamp.
    @concurrent
    nonisolated static func captureCompositedPreviewFrame(
        script: String,
        canvasWidth: Int,
        canvasHeight: Int,
        timestampMs: Int,
        fontSources: [ASSFontSource] = [],
        mediaURL: URL?
    ) async throws -> CGImage? {
        try Task.checkCancellation()
        let time = RationalTime(rawPTS: Int64(max(0, timestampMs)), timebase: Rational(1, 1_000))
        let request = ASSBatchInspectionRequest(
            script: .string(script),
            canvasSize: VideoSize(width: max(1, canvasWidth), height: max(1, canvasHeight)),
            times: .timestamps([time]),
            fonts: fontSources,
            mediaSource: mediaURL.map { .file($0) },
            includeCompositedFrame: mediaURL != nil,
            allowSystemFontFallback: true,
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        for try await sample in PsychoFrameTools.inspectASS(request) {
            try Task.checkCancellation()
            if let buffer = sample.compositedFrame {
                return makeCGImage(from: buffer)
            }
        }
        return nil
    }

    nonisolated static func mapSample(_ sample: ASSInspectionSample) -> RenderedInspectionSampleInput {
        let sec = PsychoFrameWaveformSlicer.seconds(from: sample.time)
        let ms = sec.isFinite ? max(0, Int((sec * 1_000.0).rounded())) : 0
        let events = sample.events.map { event -> RenderedEventObservation in
            RenderedEventObservation(
                eventIndex: event.index,
                isolatedBounds: event.isolatedBounds.map(mapRect),
                composedBounds: event.composedBounds.map(mapRect),
                visibleContributionBounds: event.visibleContributionBounds.map(mapRect),
                visiblePixelCount: event.visiblePixelCount,
                occludedFraction: event.occludedFraction,
                clippedEdges: event.clippedEdges.map(mapEdge),
                attributionConfidence: mapAttribution(event.attributionConfidence)
            )
        }
        let diagnostics = sample.fontDiagnostics.map { diag -> RenderedFontDiagnosticObservation in
            RenderedFontDiagnosticObservation(
                requestedFont: diag.requestedFont,
                resolvedFont: diag.resolvedFont,
                isFallback: diag.isFallback,
                missingCharacters: diag.missingCharacters,
                confidence: mapGlyphConfidence(diag.confidence),
                notes: diag.notes
            )
        }
        return RenderedInspectionSampleInput(timestampMs: ms, events: events, fontDiagnostics: diagnostics)
    }

    nonisolated static func mapRect(_ rect: CGRect) -> RenderedPixelRect {
        RenderedPixelRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
    }

    nonisolated static func mapEdge(_ edge: ASSCanvasEdge) -> RenderedCanvasEdge {
        switch edge {
        case .left: .left
        case .right: .right
        case .top: .top
        case .bottom: .bottom
        }
    }

    nonisolated static func mapAttribution(_ confidence: ASSAttributionConfidence) -> RenderedAttributionConfidence {
        switch confidence {
        case .exact: .exact
        case .composedCollisionAdjusted: .composedCollisionAdjusted
        case .occluded: .occluded
        case .ambiguous: .ambiguous
        }
    }

    nonisolated static func mapGlyphConfidence(_ confidence: ASSGlyphDiagnosticConfidence) -> RenderedGlyphDiagnosticConfidence {
        switch confidence {
        case .authoritativeLibass: .authoritativeLibass
        case .coreTextBasicMapping: .coreTextBasicMapping
        case .complexShapingQualified: .complexShapingQualified
        }
    }

    nonisolated static func makeCGImage(from buffer: HostPixelBufferInput) -> CGImage? {
        let width = buffer.size.width
        let height = buffer.size.height
        guard width > 0, height > 0, !buffer.data.isEmpty else { return nil }
        guard let provider = CGDataProvider(data: buffer.data as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: buffer.bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

/// Concrete `PsychoFrame v0.4.1` dual-pass executor for the 3-State Font Portability Simulator.
extension FontPortabilitySimulator {
    /// Runs `inspectASS` with `allowSystemFontFallback: false` (`ASS_FONTPROVIDER_NONE`, attachments only)
    /// and compares against `allowSystemFontFallback: true` (system fonts enabled) to classify every
    /// used font face into **Self-contained**, **System-dependent**, or **Missing or substituted**.
    @concurrent
    nonisolated static func simulateWithPsychoFrame(
        script: String,
        canvasWidth: Int,
        canvasHeight: Int,
        fontSources: [ASSFontSource],
        attachedFontNames: [String] = [],
        times: ASSSampleTimes = .midpoints,
        budget: ResourceBudgetCoordinator? = nil
    ) async throws -> FontPortabilityReport {
        try Task.checkCancellation()
        let strictSamples = try await RenderedSubtitleQCEngine.collectSamplesWithPsychoFrame(
            script: script,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            fontSources: fontSources,
            times: times,
            allowSystemFontFallback: false,
            budget: budget
        )
        try Task.checkCancellation()
        let systemSamples = try await RenderedSubtitleQCEngine.collectSamplesWithPsychoFrame(
            script: script,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            fontSources: fontSources,
            times: times,
            allowSystemFontFallback: true,
            budget: budget
        )
        try Task.checkCancellation()
        let names: [String] = if !attachedFontNames.isEmpty {
            attachedFontNames
        } else {
            fontSources.map { source in
                switch source {
                case .data(let name, _): name
                case .directory(let url): url.lastPathComponent
                }
            }
        }
        return classify(
            script: script,
            attachedFontNames: names,
            strictPassSamples: strictSamples,
            systemPassSamples: systemSamples
        )
    }
}

/// Off-`@MainActor` visual variant comparison wrapper around `PsychoFrameTools.diffASSVisuals` and `compareASSVisuals`.
nonisolated enum SubtitleVisualDiffEngine: Sendable {
    /// Fast streaming summary comparison via `PsychoFrameTools.compareASSVisuals` (retains no pixel buffers).
    @concurrent
    static func compareSummary(
        baselineScript: String,
        candidateScript: String,
        baselineLabel: String,
        candidateLabel: String,
        canvasWidth: Int,
        canvasHeight: Int,
        baselineFonts: [ASSFontSource] = [],
        candidateFonts: [ASSFontSource] = [],
        times: ASSSampleTimes = .transitionsAndMidpoints
    ) async throws -> SubtitleVisualDiffSummary {
        try Task.checkCancellation()
        let request = SubtitleVisualDiffRequest(
            baseline: .string(baselineScript),
            candidate: .string(candidateScript),
            canvasSize: VideoSize(width: max(1, canvasWidth), height: max(1, canvasHeight)),
            times: times,
            baselineFonts: baselineFonts,
            candidateFonts: candidateFonts,
            includeDiffBuffer: false,
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        let report = try await PsychoFrameTools.compareASSVisuals(request)
        try Task.checkCancellation()
        let diffTimesMs = report.differingTimestamps.map { ms(from: $0) }
        return SubtitleVisualDiffSummary(
            baselineLabel: baselineLabel,
            candidateLabel: candidateLabel,
            sampleCount: report.sampleCount,
            differingTimestampsMs: diffTimesMs,
            maxChannelDelta: report.maxChannelDelta,
            meanAbsoluteDelta: report.meanAbsoluteDelta,
            changedSpanCount: report.changedSpanCount,
            changedSamples: []
        )
    }

    /// Streams per-timestamp visual classifications (`SubtitleVisualChangeKind`) and connected regions
    /// via `PsychoFrameTools.diffASSVisuals` without retaining pixel buffers in memory.
    @concurrent
    static func compareDetailed(
        baselineScript: String,
        candidateScript: String,
        baselineLabel: String,
        candidateLabel: String,
        canvasWidth: Int,
        canvasHeight: Int,
        baselineFonts: [ASSFontSource] = [],
        candidateFonts: [ASSFontSource] = [],
        times: ASSSampleTimes = .midpoints,
        budget: ResourceBudgetCoordinator? = nil
    ) async throws -> SubtitleVisualDiffSummary {
        try Task.checkCancellation()
        var token: UUID?
        if let budget { token = await budget.reserve(.request, units: 1) }
        defer {
            if let budget, let token { Task { await budget.release(token) } }
        }

        let request = SubtitleVisualDiffRequest(
            baseline: .string(baselineScript),
            candidate: .string(candidateScript),
            canvasSize: VideoSize(width: max(1, canvasWidth), height: max(1, canvasHeight)),
            times: times,
            baselineFonts: baselineFonts,
            candidateFonts: candidateFonts,
            includeDiffBuffer: false,
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var sampleCount = 0
        var differingTimes: [Int] = []
        var changedSamples: [VisualDiffSampleSummary] = []
        var peakDelta = 0
        var totalMeanDelta = 0.0
        var changedSpans = 0
        var previousChanged = false

        for try await sample in PsychoFrameTools.diffASSVisuals(request) {
            try Task.checkCancellation()
            sampleCount += 1
            peakDelta = max(peakDelta, sample.maxChannelDelta)
            totalMeanDelta += sample.meanAbsoluteDelta
            let mappedKind = mapKind(sample.kind)
            if mappedKind != .identical {
                if !previousChanged { changedSpans += 1 }
                let timestampMs = ms(from: sample.time)
                differingTimes.append(timestampMs)
                changedSamples.append(
                    VisualDiffSampleSummary(
                        timestampMs: timestampMs,
                        kind: mappedKind,
                        differingPixelCount: sample.differingPixelCount,
                        differingPixelFraction: sample.differingPixelFraction,
                        maxChannelDelta: sample.maxChannelDelta,
                        meanAbsoluteDelta: sample.meanAbsoluteDelta,
                        changedBounds: sample.changedBounds.map(RenderedSubtitleQCEngine.mapRect),
                        changedRegions: sample.changedRegions.map(RenderedSubtitleQCEngine.mapRect),
                        layoutDeltaX: sample.layoutDelta.map { Double($0.dx) },
                        layoutDeltaY: sample.layoutDelta.map { Double($0.dy) }
                    )
                )
            }
            previousChanged = (mappedKind != .identical)
        }
        try Task.checkCancellation()
        return SubtitleVisualDiffSummary(
            baselineLabel: baselineLabel,
            candidateLabel: candidateLabel,
            sampleCount: sampleCount,
            differingTimestampsMs: differingTimes,
            maxChannelDelta: peakDelta,
            meanAbsoluteDelta: totalMeanDelta / Double(max(1, sampleCount)),
            changedSpanCount: changedSpans,
            changedSamples: changedSamples
        )
    }

    /// Generates an on-demand RGBA magenta highlight image for one differing timestamp via `diffASSVisuals`.
    @concurrent
    static func renderHighlightImage(
        baselineScript: String,
        candidateScript: String,
        timestampMs: Int,
        canvasWidth: Int,
        canvasHeight: Int,
        baselineFonts: [ASSFontSource] = [],
        candidateFonts: [ASSFontSource] = []
    ) async throws -> CGImage? {
        try Task.checkCancellation()
        let time = RationalTime(rawPTS: Int64(max(0, timestampMs)), timebase: Rational(1, 1_000))
        let request = SubtitleVisualDiffRequest(
            baseline: .string(baselineScript),
            candidate: .string(candidateScript),
            canvasSize: VideoSize(width: max(1, canvasWidth), height: max(1, canvasHeight)),
            times: .timestamps([time]),
            baselineFonts: baselineFonts,
            candidateFonts: candidateFonts,
            includeDiffBuffer: true,
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        for try await sample in PsychoFrameTools.diffASSVisuals(request) {
            try Task.checkCancellation()
            if let buffer = sample.diffBuffer {
                return RenderedSubtitleQCEngine.makeCGImage(from: buffer)
            }
        }
        return nil
    }

    static func mapKind(_ kind: SubtitleVisualChangeKind) -> VisualDiffChangeKind {
        switch kind {
        case .identical: .identical
        case .contentAdded: .contentAdded
        case .contentRemoved: .contentRemoved
        case .layoutShifted: .layoutShifted
        case .stylingOrGlyphChanged: .stylingOrGlyphChanged
        case .mixed: .mixed
        }
    }

    private static func ms(from time: RationalTime) -> Int {
        let sec = PsychoFrameWaveformSlicer.seconds(from: time)
        return sec.isFinite ? max(0, Int((sec * 1_000.0).rounded())) : 0
    }
}

// MARK: - Sheet Request & Mode

enum RenderedQCSheetTab: String, CaseIterable, Identifiable, Sendable {
    case renderedQC
    case fontPortability
    case visualDiff

    var id: String { rawValue }

    var title: String {
        switch self {
        case .renderedQC: "Rendered QC"
        case .fontPortability: "Font Portability"
        case .visualDiff: "Visual Diff"
        }
    }
}

struct RenderedSubtitleQCSheetRequest: Identifiable, Sendable {
    let id = UUID()
    let episodeTitle: String
    let primaryLabel: String
    let primaryScript: String
    let baselineLabel: String?
    let baselineScript: String?
    let canvasWidth: Int
    let canvasHeight: Int
    let fontAttachmentPaths: [String]
    let mediaURL: URL?
    let initialTab: RenderedQCSheetTab

    var hasVisualDiffBaseline: Bool {
        baselineScript != nil
    }
}

// MARK: - Rendered Subtitle QC, Font Portability & Visual Diff Sheet

/// Calm `4 pt`-grid sheet exposing:
/// 1. Rendered Subtitle QC (`libass` 3-tier bounds, distinct-event collisions, `.ambiguous` guard, clipped edges, font/glyph diagnostics)
/// 2. 3-State Font Portability Simulator (`allowSystemFontFallback: false` vs `true`)
/// 3. Subtitle Visual Variant Comparison (`diffASSVisuals` with connected regions & on-demand RGBA highlight preview)
struct RenderedSubtitleQCSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let request: RenderedSubtitleQCSheetRequest

    @State private var activeTab: RenderedQCSheetTab
    @State private var qcReport: RenderedSubtitleQCReport?
    @State private var isRunningQC = false
    @State private var qcError: String?

    @State private var portabilityReport: FontPortabilityReport?
    @State private var isRunningPortability = false
    @State private var portabilityError: String?

    @State private var diffSummary: SubtitleVisualDiffSummary?
    @State private var isRunningDiff = false
    @State private var diffError: String?

    @State private var previewImage: NSImage?
    @State private var previewLabel: String?
    @State private var isLoadingPreview = false
    @State private var previewError: String?

    @State private var showDiagnosticsSection = false
    @State private var workTask: Task<Void, Never>?
    @State private var previewTask: Task<Void, Never>?

    init(request: RenderedSubtitleQCSheetRequest) {
        self.request = request
        _activeTab = State(initialValue: request.initialTab)
    }

    private var availableTabs: [RenderedQCSheetTab] {
        request.hasVisualDiffBaseline
            ? RenderedQCSheetTab.allCases
            : [.renderedQC, .fontPortability]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Space.xl)
                .padding(.vertical, Space.lg)
            Divider()

            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.sm) {
                    AdaptiveOptionPicker(
                        "Inspector Mode",
                        options: availableTabs,
                        selection: $activeTab,
                        help: "Switch between Rendered Subtitle QC, 3-State Font Portability, and Visual Variant Comparison"
                    ) { $0.title }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()

                    Spacer(minLength: Space.sm)

                    Button("Re-run", systemImage: "arrow.clockwise") {
                        runActiveTab(force: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isActiveTabRunning)
                    .help("Run the selected inspection again off the main actor")
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        switch activeTab {
                        case .renderedQC:
                            renderedQCContent
                        case .fontPortability:
                            fontPortabilityContent
                        case .visualDiff:
                            visualDiffContent
                        }

                        if isLoadingPreview || previewImage != nil || previewError != nil {
                            previewCard
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()
            footer
                .padding(.horizontal, Space.xl)
                .padding(.vertical, Space.md)
        }
        .frame(width: LayoutMetric.sheetWide, height: 584) // grid: ok modal sheet proportion
        .noInitialFocus()
        .onAppear { runActiveTab(force: false) }
        .onChange(of: activeTab) { _, _ in
            previewTask?.cancel()
            previewImage = nil
            previewLabel = nil
            previewError = nil
            runActiveTab(force: false)
        }
        .onDisappear {
            workTask?.cancel()
            previewTask?.cancel()
        }
    }

    private var isActiveTabRunning: Bool {
        switch activeTab {
        case .renderedQC: isRunningQC
        case .fontPortability: isRunningPortability
        case .visualDiff: isRunningDiff
        }
    }

    // MARK: Header & Footer

    private var header: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.xs) {
                    Text("Rendered Subtitle QC & Visual Diff")
                        .font(.title3.weight(.semibold))
                    InfoPopoverButton(
                        title: "Rendered Subtitle QC (libass 0.17.5)",
                        message: "Sweeps the rendered .ass script off-clock with PsychoFrame's dormant video path (zero video decode during full-episode sweeps).\n\n• Rendered QC flags distinct-event collisions, clipped frame edges, zero-pixel events, and authoritative libass font diagnostics.\n• Font Portability compares attachments-only rendering (allowSystemFontFallback: false) against macOS system fonts to classify every face as Self-contained, System-dependent, or Missing or substituted.\n• Visual Diff compares two rendered scripts pixel-by-pixel with connected diff regions."
                    )
                }
                Text("\(request.episodeTitle) · \(request.canvasWidth)×\(request.canvasHeight) · \(request.fontAttachmentPaths.count) attached font\(request.fontAttachmentPaths.count == 1 ? "" : "s")")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Space.sm)
        }
    }

    private var footer: some View {
        HStack(spacing: Space.sm) {
            if isActiveTabRunning {
                ProgressView().controlSize(.small)
                Text("Inspecting off the main thread…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Cancel") {
                    workTask?.cancel()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Cancel the active rendered inspection")
            }
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close Rendered Subtitle QC (Escape)")
        }
    }

    // MARK: Tab 1 — Rendered QC

    @ViewBuilder
    private var renderedQCContent: some View {
        if let qcError {
            InlineBanner(
                symbol: "exclamationmark.triangle.fill",
                title: "Rendered QC Failed",
                detail: qcError,
                tone: .error,
                actionTitle: "Retry",
                actionHelp: "Run Rendered Subtitle QC again"
            ) {
                runRenderedQC()
            }
        } else if isRunningQC && qcReport == nil {
            loadingCard("Sweeping rendered subtitle frames with libass (dormant video path)…")
        } else if let report = qcReport {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.sm) {
                    StatusBadge(
                        title: report.isClean ? "Rendered QC Clean" : "\(report.errorCount) Error\(report.errorCount == 1 ? "" : "s") · \(report.warningCount) Advisory",
                        symbol: report.isClean ? "checkmark.seal.fill" : (report.errorCount > 0 ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill"),
                        tone: report.isClean ? .ready : (report.errorCount > 0 ? .error : .warning)
                    )
                    Text("\(report.sampledTimestampCount) timestamps · \(report.inspectedEventCount) active event renders")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }

                if report.isClean {
                    Text("No independent-event collisions, clipped canvas edges, invisible events, or authoritative font fallbacks were found.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(RenderedSubtitleQCCategory.allCases) { category in
                        let items = report.findings(in: category)
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Label("\(category.title) (\(items.count))", systemImage: category.symbol)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)

                                ForEach(items) { finding in
                                    renderedQCFindingRow(finding)
                                }
                            }
                        }
                    }
                }

                if !report.fontDiagnostics.isEmpty {
                    FullRowDisclosure(
                        "Renderer Font Diagnostics",
                        collapsedTitle: "Renderer Font Diagnostics (\(report.fontDiagnostics.count))",
                        help: "Inspect raw libass and CoreText font observations from this sweep",
                        isExpanded: $showDiagnosticsSection
                    ) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(Array(report.fontDiagnostics.enumerated()), id: \.offset) { _, diag in
                                HStack(alignment: .top, spacing: Space.sm) {
                                    StatusBadge(
                                        title: diag.confidence.title,
                                        symbol: diag.isFallback ? "exclamationmark.triangle" : "checkmark.circle",
                                        tone: diag.isFallback ? .warning : .neutral
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(diag.requestedFont.isEmpty ? "Provider" : diag.requestedFont) → \(diag.resolvedFont ?? "unresolved")")
                                            .font(.caption.monospaced())
                                        if !diag.notes.isEmpty {
                                            Text(diag.notes)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                    .padding(Space.md)
                    .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .strokeBorder(Surface.hairline, lineWidth: 1)
                    )
                }
            }
        }
    }

    private func renderedQCFindingRow(_ finding: RenderedSubtitleQCFinding) -> some View {
        let isError = finding.severity == .error
        let fill = isError ? Surface.dangerFill : Surface.warningFill
        let tint = isError ? Surface.danger : Surface.warning
        return HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: finding.severity.symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.xs) {
                    Text(finding.title)
                        .font(.callout.weight(.medium))
                    if finding.timestampMs > 0 {
                        Text(finding.formattedTimestamp)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let confidence = finding.attributionConfidence, confidence == .ambiguous {
                        StatusBadge(title: "Ambiguous", symbol: "questionmark.circle", tone: .warning)
                            .help("Composed mask partitioning was ambiguous; verify visually")
                    }
                }
                Text(finding.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.sm)
            if finding.timestampMs > 0, request.mediaURL != nil {
                Button("Preview Frame") {
                    captureCompositedPreview(atMs: finding.timestampMs, label: finding.title)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isLoadingPreview)
                .help("Decode and composite this single flagged timestamp over the source video")
                .accessibilityLabel("Preview composited frame at \(finding.formattedTimestamp)")
            }
        }
        .padding(Space.sm)
        .background(fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: Tab 2 — 3-State Font Portability

    @ViewBuilder
    private var fontPortabilityContent: some View {
        if let portabilityError {
            InlineBanner(
                symbol: "exclamationmark.triangle.fill",
                title: "Font Portability Check Failed",
                detail: portabilityError,
                tone: .error,
                actionTitle: "Retry",
                actionHelp: "Run the 3-State Font Portability Simulator again"
            ) {
                runFontPortability()
            }
        } else if isRunningPortability && portabilityReport == nil {
            loadingCard("Simulating attachments-only playback (allowSystemFontFallback: false) vs. macOS system fonts…")
        } else if let report = portabilityReport {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.sm) {
                    StatusBadge(
                        title: report.overallState.title,
                        symbol: report.overallState.symbol,
                        tone: portabilityTone(report.overallState)
                    )
                    Text(report.summaryLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }

                if report.entries.isEmpty {
                    Text("No font faces were referenced by active subtitle events.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        ForEach(report.entries) { entry in
                            let tone = portabilityTone(entry.state)
                            HStack(alignment: .top, spacing: Space.sm) {
                                Image(systemName: entry.state.symbol)
                                    .foregroundStyle(tone.foreground)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    HStack(spacing: Space.sm) {
                                        Text(entry.fontFamily)
                                            .font(.callout.weight(.semibold))
                                        StatusBadge(title: entry.state.title, symbol: entry.state.symbol, tone: tone)
                                    }
                                    Text(entry.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(Space.md)
                            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                    .strokeBorder(Surface.hairline, lineWidth: 1)
                            )
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }

    private func portabilityTone(_ state: FontPortabilityState) -> StatusTone {
        switch state {
        case .selfContained: .ready
        case .systemDependent: .warning
        case .missingOrSubstituted: .error
        }
    }

    // MARK: Tab 3 — Visual Variant Comparison

    @ViewBuilder
    private var visualDiffContent: some View {
        if !request.hasVisualDiffBaseline {
            Text("Select a checkpoint, Last Exported Master, or Dual Honorifics variant to compare rendered subtitle frames.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if let diffError {
            InlineBanner(
                symbol: "exclamationmark.triangle.fill",
                title: "Visual Diff Failed",
                detail: diffError,
                tone: .error,
                actionTitle: "Retry",
                actionHelp: "Re-run visual subtitle comparison"
            ) {
                runVisualDiff()
            }
        } else if isRunningDiff && diffSummary == nil {
            loadingCard("Comparing rendered subtitle bitmaps (\(request.baselineLabel ?? "Baseline") → \(request.primaryLabel))…")
        } else if let summary = diffSummary {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.sm) {
                    StatusBadge(
                        title: summary.isIdentical ? "Visually Identical" : "\(summary.differingCount) Differing Timestamp\(summary.differingCount == 1 ? "" : "s")",
                        symbol: summary.isIdentical ? "checkmark.circle.fill" : "sparkles.rectangle.stack",
                        tone: summary.isIdentical ? .ready : .info
                    )
                    Text("\(summary.baselineLabel) → \(summary.candidateLabel) · \(summary.sampleCount) samples · \(summary.changedSpanCount) span\(summary.changedSpanCount == 1 ? "" : "s")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }

                if summary.isIdentical {
                    Text("Every sampled timestamp rendered identical premultiplied RGBA pixels across both subtitle scripts.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(summary.changedSamples) { sample in
                            HStack(alignment: .center, spacing: Space.sm) {
                                Text(sample.formattedTimestamp)
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                StatusBadge(title: sample.kind.title, symbol: sample.kind.symbol, tone: .info)
                                Text("\(sample.changedRegions.count) region\(sample.changedRegions.count == 1 ? "" : "s") · \(sample.formattedPercentChanged) canvas")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: Space.sm)
                                Button("Show Diff Highlight") {
                                    captureDiffHighlight(atMs: sample.timestampMs, kindTitle: sample.kind.title)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isLoadingPreview)
                                .help("Render an RGBA magenta pixel-difference overlay for \(sample.formattedTimestamp)")
                                .accessibilityLabel("Show visual diff highlight at \(sample.formattedTimestamp)")
                            }
                            .padding(Space.sm)
                            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .strokeBorder(Surface.hairline, lineWidth: 1)
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: On-Demand Preview Stage

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text(previewLabel ?? "Frame Preview")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("Clear Preview") {
                    previewTask?.cancel()
                    previewImage = nil
                    previewLabel = nil
                    previewError = nil
                    isLoadingPreview = false
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Dismiss the rendered frame preview")
            }

            if isLoadingPreview {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Rendering preview frame…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let previewError {
                Text(previewError)
                    .font(.caption)
                    .foregroundStyle(Surface.danger)
            } else if let previewImage {
                ZStack {
                    Surface.videoCanvas
                    Image(nsImage: previewImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 224)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(Surface.hairline, lineWidth: 1)
                )
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }

    private func loadingCard(_ message: String) -> some View {
        HStack(spacing: Space.sm) {
            ProgressView().controlSize(.small)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    // MARK: Actions

    private func runActiveTab(force: Bool) {
        switch activeTab {
        case .renderedQC:
            if force || qcReport == nil { runRenderedQC() }
        case .fontPortability:
            if force || portabilityReport == nil { runFontPortability() }
        case .visualDiff:
            if request.hasVisualDiffBaseline, force || diffSummary == nil { runVisualDiff() }
        }
    }

    private func runRenderedQC() {
        workTask?.cancel()
        isRunningQC = true
        qcError = nil
        let req = request
        let run = model.activity("Rendered Subtitle QC", page: model.sidebar ?? .captureQueue, jobUID: model.selectedJobUID)
        workTask = run.task {
            defer { isRunningQC = false }
            do {
                let fonts = RenderedSubtitleQCEngine.loadFontSources(from: req.fontAttachmentPaths)
                let report = try await RenderedSubtitleQCEngine.inspectWithPsychoFrame(
                    script: req.primaryScript,
                    canvasWidth: req.canvasWidth,
                    canvasHeight: req.canvasHeight,
                    fontSources: fonts,
                    times: .midpoints,
                    allowSystemFontFallback: true
                )
                try Task.checkCancellation()
                qcReport = report
            } catch is CancellationError {
                return
            } catch {
                run.fail(error)
                qcError = error.localizedDescription
            }
        }
    }

    private func runFontPortability() {
        workTask?.cancel()
        isRunningPortability = true
        portabilityError = nil
        let req = request
        let run = model.activity("Font Portability", page: model.sidebar ?? .captureQueue, jobUID: model.selectedJobUID)
        workTask = run.task {
            defer { isRunningPortability = false }
            do {
                let fonts = RenderedSubtitleQCEngine.loadFontSources(from: req.fontAttachmentPaths)
                let names = req.fontAttachmentPaths.map { URL(fileURLWithPath: $0).lastPathComponent }
                let report = try await FontPortabilitySimulator.simulateWithPsychoFrame(
                    script: req.primaryScript,
                    canvasWidth: req.canvasWidth,
                    canvasHeight: req.canvasHeight,
                    fontSources: fonts,
                    attachedFontNames: names,
                    times: .midpoints
                )
                try Task.checkCancellation()
                portabilityReport = report
            } catch is CancellationError {
                return
            } catch {
                run.fail(error)
                portabilityError = error.localizedDescription
            }
        }
    }

    private func runVisualDiff() {
        guard let baselineScript = request.baselineScript else { return }
        workTask?.cancel()
        isRunningDiff = true
        diffError = nil
        let req = request
        let run = model.activity("Visual Diff", page: model.sidebar ?? .captureQueue, jobUID: model.selectedJobUID)
        workTask = run.task {
            defer { isRunningDiff = false }
            do {
                let fonts = RenderedSubtitleQCEngine.loadFontSources(from: req.fontAttachmentPaths)
                let summary = try await SubtitleVisualDiffEngine.compareDetailed(
                    baselineScript: baselineScript,
                    candidateScript: req.primaryScript,
                    baselineLabel: req.baselineLabel ?? "Baseline",
                    candidateLabel: req.primaryLabel,
                    canvasWidth: req.canvasWidth,
                    canvasHeight: req.canvasHeight,
                    baselineFonts: fonts,
                    candidateFonts: fonts,
                    times: .midpoints
                )
                try Task.checkCancellation()
                diffSummary = summary
            } catch is CancellationError {
                return
            } catch {
                run.fail(error)
                diffError = error.localizedDescription
            }
        }
    }

    private func captureCompositedPreview(atMs timestampMs: Int, label: String) {
        previewTask?.cancel()
        isLoadingPreview = true
        previewError = nil
        previewLabel = "\(label) · \(ChapterMetadataEngine.formatTimestampMs(timestampMs))"
        let req = request
        previewTask = Task {
            defer { isLoadingPreview = false }
            do {
                let fonts = RenderedSubtitleQCEngine.loadFontSources(from: req.fontAttachmentPaths)
                let cgImage = try await RenderedSubtitleQCEngine.captureCompositedPreviewFrame(
                    script: req.primaryScript,
                    canvasWidth: req.canvasWidth,
                    canvasHeight: req.canvasHeight,
                    timestampMs: timestampMs,
                    fontSources: fonts,
                    mediaURL: req.mediaURL
                )
                try Task.checkCancellation()
                if let cgImage {
                    previewImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                } else {
                    previewError = "No composited frame was returned at this timestamp."
                }
            } catch is CancellationError {
                return
            } catch {
                previewError = error.localizedDescription
            }
        }
    }

    private func captureDiffHighlight(atMs timestampMs: Int, kindTitle: String) {
        guard let baselineScript = request.baselineScript else { return }
        previewTask?.cancel()
        isLoadingPreview = true
        previewError = nil
        previewLabel = "Diff Highlight (\(kindTitle)) · \(ChapterMetadataEngine.formatTimestampMs(timestampMs))"
        let req = request
        previewTask = Task {
            defer { isLoadingPreview = false }
            do {
                let fonts = RenderedSubtitleQCEngine.loadFontSources(from: req.fontAttachmentPaths)
                let cgImage = try await SubtitleVisualDiffEngine.renderHighlightImage(
                    baselineScript: baselineScript,
                    candidateScript: req.primaryScript,
                    timestampMs: timestampMs,
                    canvasWidth: req.canvasWidth,
                    canvasHeight: req.canvasHeight,
                    baselineFonts: fonts,
                    candidateFonts: fonts
                )
                try Task.checkCancellation()
                if let cgImage {
                    previewImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                } else {
                    previewError = "No diff buffer was generated for this timestamp."
                }
            } catch is CancellationError {
                return
            } catch {
                previewError = error.localizedDescription
            }
        }
    }
}

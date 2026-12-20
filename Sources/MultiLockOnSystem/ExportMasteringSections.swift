import Foundation
import MultiLockOnSystemKit
import SwiftUI

// MARK: - Mastering Worker Calls (12-9b)

/// Opt-in local mastering for one export. Every worker step is zero-AI and runs without credentials.
nonisolated struct ExportMasteringRequest: Sendable {
    var launch: WorkerLaunchConfiguration?
    var dualHonorifics = false
    var honorificsEngine = HonorificsExportEngine()
    var snapFrames = false
    var collectFonts = false
    var excludeSystemFonts = true
    var hygiene = false
    var hygieneMergePaths: [String] = []

    var needsWorker: Bool { snapFrames || collectFonts || hygiene }
}

nonisolated struct HonorificSidecar: Sendable {
    let track: HonorificsExportTrack
    let url: URL
    let fileExtension: String

    init(track: HonorificsExportTrack, url: URL, fileExtension: String = "ass") {
        self.track = track
        self.url = url
        self.fileExtension = fileExtension
    }
}

nonisolated struct ExportMasteringReport: Sendable {
    var snapped: WorkerFrameTimingResult?
    var fonts: WorkerFontCollectionResult?
    var hygieneWarnings: [WorkerASSHygieneResult.Warning]?
    var issues: [String] = []
    var extraMissing = false

    /// Collected font files ready for MKV attachment (packaged copy when available).
    var fontPaths: [String] { fonts?.fonts.map { $0.outputPath ?? $0.sourcePath } ?? [] }
}

nonisolated struct ExportOutcome: Sendable {
    var result: SubtitleExportResult
    var sidecars: [HonorificSidecar] = []
    var mastering = ExportMasteringReport()

    var assSidecars: [HonorificSidecar] { sidecars.filter { $0.fileExtension == "ass" } }
    var vttSidecars: [HonorificSidecar] { sidecars.filter { $0.fileExtension == "vtt" } }
    var assURLs: [URL] { assSidecars.isEmpty ? [result.assURL].compactMap { $0 } : assSidecars.map(\.url) }
    var allWrittenURLs: [URL] { result.exportedFiles + sidecars.map(\.url) }
}

nonisolated enum MasteringRunner {
    private static let deadline: DispatchTimeInterval = .seconds(180)

    static func snapFrameTiming(_ payload: WorkerSnapFrameTimingPayload,
                                launch: WorkerLaunchConfiguration) async throws -> WorkerFrameTimingResult {
        let execution = try await WorkerProcessClient.execute(
            request: .snapFrameTiming(payload), launch: launch, deadline: .now() + deadline
        )
        guard let result = execution.terminalEvent.frameTimingResult else { throw WorkerProtocolError.missingTerminalEvent }
        return result
    }

    static func collectFonts(_ payload: WorkerCollectFontsPayload,
                             launch: WorkerLaunchConfiguration) async throws -> WorkerFontCollectionResult {
        let execution = try await WorkerProcessClient.execute(
            request: .collectFonts(payload), launch: launch, deadline: .now() + deadline
        )
        guard let result = execution.terminalEvent.fontCollectionResult else { throw WorkerProtocolError.missingTerminalEvent }
        return result
    }

    static func hygiene(_ payload: WorkerHygieneASSPayload,
                        launch: WorkerLaunchConfiguration) async throws -> WorkerASSHygieneResult {
        let execution = try await WorkerProcessClient.execute(
            request: .hygieneASS(payload), launch: launch, deadline: .now() + deadline
        )
        guard let result = execution.terminalEvent.assHygieneResult else { throw WorkerProtocolError.missingTerminalEvent }
        return result
    }
}

extension ExportContext {
    /// Snap the shifted times so the written `.ass` lands on frame boundaries, then remove the shift again.
    /// The global offset still applies once to dialogue, OP/ED templates and karaoke alike.
    nonisolated func applyingFrameSnap(_ result: WorkerFrameTimingResult) -> ExportContext {
        let offset = options.assStyle.globalTimingOffsetMs
        var snapshot = self
        var changes: [Int: (start: Int, end: Int)] = [:]
        for cue in result.cues where cue.changed {
            guard let position = Int(cue.id) else { continue }
            changes[position] = (cue.startMs - offset, cue.endMs - offset)
        }
        guard !changes.isEmpty else { return snapshot }
        for (position, times) in changes where snapshot.table.cues.indices.contains(position) {
            snapshot.table.cues[position].startMs = max(0, times.start)
            snapshot.table.cues[position].endMs = max(snapshot.table.cues[position].startMs + 10, times.end)
        }
        snapshot.table.honorifics = snapshot.table.honorifics.enumerated().map { position, input in
            guard changes[position] != nil, snapshot.table.cues.indices.contains(position) else { return input }
            return HonorificsExportCue(snapshot.table.cues[position], id: input.id,
                                       englishWithHonorifics: input.englishWithHonorifics,
                                       honorificSpans: input.honorificSpans)
        }
        return snapshot
    }

    nonisolated func frameSnapPayload(videoPath: String) -> WorkerSnapFrameTimingPayload {
        let offset = options.assStyle.globalTimingOffsetMs
        let cues = table.cues.enumerated().compactMap { position, cue -> WorkerSnapFrameTimingPayload.Cue? in
            guard !cue.isNoise, cue.startMs + offset >= 0, cue.endMs > cue.startMs else { return nil }
            return .init(id: String(position), startMs: cue.startMs + offset, endMs: cue.endMs + offset)
        }
        return WorkerSnapFrameTimingPayload(videoPath: videoPath, cues: cues, mode: .snap, outOfBoundsMode: .clamp)
    }

    /// Export with the optional 12-9b dual honorific sidecars and local mastering steps.
    @concurrent
    func exportMastered(to directory: URL, format: SubtitleExportFormat, injectTemplates: Bool,
                        includeKaraoke: Bool, mastering: ExportMasteringRequest,
                        purgeCache: StageCacheManager?) async throws -> ExportOutcome {
        try Task.checkCancellation()
        var request = self
        var report = ExportMasteringReport()
        if mastering.needsWorker && mastering.launch == nil {
            report.issues.append(Stage25RunnerError.workerEnvironmentUnavailable.localizedDescription)
        }
        if injectTemplates {
            request.options.extraASSBundles = templates.compactMap {
                ChapterHelper.loadTemplateBundle(fromPath: $0.templatePath, offsetMs: $0.chapter.startMs)
            }
        }
        if includeKaraoke, let karaoke {
            request.options.extraASSBundles.append(
                await karaoke.package(videoWidth: options.videoWidth, videoHeight: options.videoHeight)
            )
        }

        func record(_ error: any Error, step: String) throws {
            if error is CancellationError { throw error }
            if let worker = error as? WorkerProtocolError, worker.isMasteringExtraMissing {
                report.extraMissing = true
            } else {
                report.issues.append("\(step): \(error.localizedDescription)")
            }
        }

        if mastering.snapFrames, let launch = mastering.launch, let video = muxSource, !report.extraMissing {
            do {
                let snapped = try await MasteringRunner.snapFrameTiming(request.frameSnapPayload(videoPath: video.path),
                                                                        launch: launch)
                request = request.applyingFrameSnap(snapped)
                report.snapped = snapped
            } catch {
                try record(error, step: "Frame snap")
            }
        }
        try Task.checkCancellation()

        let exportsASS = format.isStandalone ? format == .ass : request.options.exportASS
        let exportsVTT = format.isStandalone ? format == .vtt : request.options.exportVTT
        let analysis = mastering.dualHonorifics && (exportsASS || exportsVTT)
            ? try mastering.honorificsEngine.analyze(request.table.honorifics) : nil
        var outcome: ExportOutcome
        if let analysis, analysis.hasHonorificVariants {
            let stem = request.stem(for: format)
            let filenameContext = ExportFilenameContext(
                show: request.options.presetName.isEmpty ? request.options.title : request.options.presetName,
                episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: request.options.title, fallbackStem: stem),
                group: request.options.staffCredits?.groupName ?? "",
                stem: stem
            )
            var single = request
            single.options.exportASS = false
            single.options.exportVTT = false
            let others = !format.isStandalone && (single.options.exportSRT || single.options.exportReleaseNotes)
            var result = others
                ? try single.write(to: directory, format: format)
                : SubtitleExportResult(exportedCueCount: 0, skippedNoiseCount: request.table.noise)
            var sidecars: [HonorificSidecar] = []
            if exportsASS {
                for rendered in try analysis.renderASS(options: request.options) {
                    try Task.checkCancellation()
                    let name = rendered.track.sidecarFilename(
                        stem: stem,
                        fileExtension: "ass",
                        template: request.filenameTemplate,
                        context: filenameContext
                    )
                    let url = directory.appending(path: name, directoryHint: .notDirectory)
                    try SubtitleExporter.writeUTF8(rendered.script, to: url, directoryPath: directory.path)
                    sidecars.append(.init(track: rendered.track, url: url, fileExtension: "ass"))
                }
            }
            if exportsVTT {
                for rendered in try analysis.renderVTT(options: request.options) {
                    try Task.checkCancellation()
                    let name = rendered.track.sidecarFilename(
                        stem: stem,
                        fileExtension: "vtt",
                        template: request.filenameTemplate,
                        context: filenameContext
                    )
                    let url = directory.appending(path: name, directoryHint: .notDirectory)
                    try SubtitleExporter.writeUTF8(rendered.script, to: url, directoryPath: directory.path)
                    sidecars.append(.init(track: rendered.track, url: url, fileExtension: "vtt"))
                }
            }
            result.exportedCueCount = SubtitleExporter.preparedCues(analysis.tracks[0].cues,
                                                                     cleanup: request.options.cleanup).count
            outcome = ExportOutcome(result: result, sidecars: sidecars)
        } else {
            outcome = ExportOutcome(result: try request.write(to: directory, format: format))
        }

        let scripts = outcome.assURLs.map(\.path)
        if mastering.hygiene, let launch = mastering.launch, !scripts.isEmpty, !report.extraMissing {
            var warnings: [WorkerASSHygieneResult.Warning] = []
            do {
                for script in scripts {
                    try Task.checkCancellation()
                    let payload = WorkerHygieneASSPayload(
                        scriptPath: script,
                        mergeScripts: mastering.hygieneMergePaths.enumerated().map { .init(path: $1, prefix: "Merge\($0 + 1)") },
                        allowBlockingMerge: true
                    )
                    for warning in try await MasteringRunner.hygiene(payload, launch: launch).warnings
                    where !warnings.contains(warning) {
                        warnings.append(warning)
                    }
                }
                report.hygieneWarnings = warnings
            } catch {
                try record(error, step: "ASS hygiene")
            }
        }
        if mastering.collectFonts, let launch = mastering.launch, !scripts.isEmpty, !report.extraMissing {
            do {
                let payload = WorkerCollectFontsPayload(
                    assPaths: scripts, fontDirs: fontDirectories.isEmpty ? nil : fontDirectories,
                    excludeSystemFonts: mastering.excludeSystemFonts
                )
                report.fonts = try await MasteringRunner.collectFonts(payload, launch: launch)
            } catch {
                try record(error, step: "Font collection")
            }
        }
        outcome.mastering = report
        if let purgeCache, !isComparison, !Task.isCancelled { _ = purgeCache.purgeHeavyCache(for: id) }
        return outcome
    }

    /// Local, zero-AI analysis for the export sheet. The preset's live custom rules are passed in.
    @concurrent
    static func analyzeHonorifics(_ cues: [HonorificsExportCue], engine: HonorificsExportEngine) async throws
        -> (analysis: HonorificsExportAnalysis, candidates: [DiscoveredHonorificCandidate])
    {
        let analysis = try engine.analyze(cues)
        try Task.checkCancellation()
        return (analysis, try engine.discoverUnknownHonorifics(cues))
    }
}

extension AppModel {
    /// Credential-free worker launch for local mastering commands.
    func makeMasteringLaunch() -> WorkerLaunchConfiguration? {
        workerSync.syncSourcesOnLaunch()
        guard var launch = workerSync.makeLaunchConfiguration(uvPath: dependencies.probes[.uv]?.executablePath) else {
            return nil
        }
        launch.clearEndpointCredentials()
        return launch
    }

    var masteringReadiness: EngineCheck {
        engines.readinessContext(modelCache).mastering()
    }
}

// MARK: - Dual eng / enm Honorifics Section

struct ExportHonorificsSection: View {
    let analysis: HonorificsExportAnalysis?
    let candidates: [DiscoveredHonorificCandidate]
    let policy: HonorificsPolicy
    let stem: String
    var fileExtension: String = "ass"
    var filenameTemplate: ExportFilenameTemplate? = nil
    var filenameContext: ExportFilenameContext? = nil
    let canEditRules: Bool
    @Binding var isDualEnabled: Bool
    @Binding var showDiscovery: Bool
    let onAddRule: (DiscoveredHonorificCandidate, CustomHonorificAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if let analysis, analysis.hasHonorificVariants {
                dualTracks(analysis)
            } else if analysis != nil {
                Label("No honorific variants detected. One English track will be exported.",
                      systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label("Checking honorifics…", systemImage: "text.magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !candidates.isEmpty {
                Divider()
                discoveryStrip
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }

    private var defaultReason: String {
        switch policy {
        case .keep: "The Show Preset keeps honorifics, so enm plays by default."
        case .drop: "The Show Preset drops honorifics, so eng plays by default."
        case .flagMismatches: "The Show Preset flags mismatches only, so eng plays by default."
        }
    }

    private func dualTracks(_ analysis: HonorificsExportAnalysis) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Toggle("Dual Honorifics Tracks (eng + enm)", isOn: $isDualEnabled)
                    .toggleStyle(.checkbox)
                    .font(.callout.weight(.medium))
                    .help("Write one .ass without honorifics and one with them, and add both to the MKV copy")
                InfoPopoverButton(
                    title: "Dual Honorifics Tracks",
                    message: "Writes two English scripts from the same cues. eng removes name honorifics such as -san and -kun. enm keeps them. Each script keeps the OP/ED templates, karaoke and LayoutRes of a single export. When MKV muxing is on, both are added as separate subtitle tracks. \(defaultReason)"
                )
                Spacer(minLength: Space.xs)
                StatusBadge(
                    title: "\(analysis.detectedCount) in \(analysis.affectedCueIDs.count) cue\(analysis.affectedCueIDs.count == 1 ? "" : "s")",
                    symbol: "person.text.rectangle",
                    tone: .info
                )
            }
            Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.xs) {
                ForEach(analysis.tracks, id: \.languageCode) { track in
                    let sidecarName = track.sidecarFilename(
                        stem: stem,
                        fileExtension: fileExtension,
                        template: filenameTemplate,
                        context: filenameContext
                    )
                    GridRow {
                        Text(track.languageCode)
                            .font(.caption.monospaced().weight(.semibold))
                        Text(track.title)
                            .font(.caption)
                        Text(sidecarName)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(sidecarName)
                        if track.isDefault {
                            StatusBadge(title: "Default", symbol: "star.fill", tone: .ready)
                        }
                    }
                }
            }
            .padding(.leading, Space.xl)
            .opacity(isDualEnabled ? 1 : 0.6)
            Text(defaultReason)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, Space.xl)
        }
    }

    private var discoveryStrip: some View {
        FullRowDisclosure(
            "Unknown Honorifics",
            collapsedTitle: "Unknown Honorifics · \(candidates.count) suffix\(candidates.count == 1 ? "" : "es") found",
            help: "Recurring Name-suffix patterns not in the honorifics lexicon or your show rules",
            isExpanded: $showDiscovery
        ) {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(candidates) { candidate in
                    HStack(spacing: Space.sm) {
                        Text("-\(candidate.suffix)")
                            .font(.caption.monospaced().weight(.semibold))
                        Text("×\(candidate.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(candidate.examples.first ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(candidate.examples.joined(separator: "\n"))
                        Spacer(minLength: Space.xs)
                        Menu {
                            Button("Strip in eng, Keep in enm") { onAddRule(candidate, .strip) }
                            Button("Keep in Both Tracks") { onAddRule(candidate, .keep) }
                        } label: {
                            Text("Add to Show Rules")
                        } primaryAction: {
                            onAddRule(candidate, .strip)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(!canEditRules)
                        .help(canEditRules
                            ? "Add -\(candidate.suffix) to this show's custom honorifics as Strip. Use the arrow to Keep it instead. ⌘Z undoes."
                            : "Select a Show Preset to save custom honorific rules")
                    }
                }
                Text("Detected locally from glossary names. No AI is used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - ASS & MKV Mastering Section

struct ExportMasteringSection: View {
    let readiness: EngineCheck
    let extraMissing: Bool
    let hasVideo: Bool
    let isMuxing: Bool
    let fontDirectories: [String]
    let mergeSourceCount: Int
    let report: ExportMasteringReport?
    @Binding var isExpanded: Bool
    @Binding var collectFonts: Bool
    @Binding var excludeSystemFonts: Bool
    @Binding var hygiene: Bool
    @Binding var snapFrames: Bool
    let onOpenDependencies: () -> Void

    private var isAvailable: Bool { readiness.status.isReady && !extraMissing }

    private var enabledCount: Int {
        [collectFonts, hygiene, snapFrames && hasVideo].filter { $0 }.count
    }

    var body: some View {
        FullRowDisclosure(
            "ASS & MKV Mastering",
            collapsedTitle: isAvailable
                ? "ASS & MKV Mastering (\(enabledCount == 0 ? "Off" : "\(enabledCount) On"))"
                : "ASS & MKV Mastering (Package Not Installed)",
            help: "Collect fonts, check merged scripts and snap timing to video frames with local tools",
            isExpanded: $isExpanded
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                if !isAvailable {
                    HStack(spacing: Space.sm) {
                        StatusBadge(title: EngineReadinessStatus.packageNotInstalled.badgeTitle,
                                    symbol: "arrow.down.circle", tone: .warning)
                        Text(extraMissing ? "The worker reported that Mastering Tools are missing." : readiness.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Space.xs)
                        Button("Open Dependencies…", action: onOpenDependencies)
                            .controlSize(.small)
                            .help("Open Settings > Dependencies to install Mastering Tools (FontCollector + VideoTimestamps)")
                    }
                }
                Group {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.xs) {
                            Toggle("Auto-Collect Fonts (FontCollector)", isOn: $collectFonts)
                                .help("Find every font the exported .ass uses and attach the files to the MKV copy")
                            InfoPopoverButton(
                                title: "Auto-Collect Fonts",
                                message: "Runs FontCollector on each exported .ass after writing it. Matching .ttf, .otf and .ttc files are deduplicated and attached to the MKV copy. Missing fonts and missing glyphs are listed here."
                            )
                        }
                        if collectFonts {
                            Toggle("Skip fonts installed with macOS", isOn: $excludeSystemFonts)
                                .padding(.leading, Space.xl)
                                .help("Do not attach fonts that ship with macOS")
                            Text(fontDirectories.isEmpty
                                ? "Searches installed fonts. Add a fonts folder beside the video to include project fonts."
                                : "Also searches \(fontDirectories.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.leading, Space.xl)
                                .help(fontDirectories.joined(separator: "\n"))
                        }
                    }
                    HStack(spacing: Space.xs) {
                        Toggle("ASS Hygiene & Merge Check", isOn: $hygiene)
                            .help("Compare PlayRes, LayoutRes and ScaledBorderAndShadow across the exported script and its merge sources")
                        InfoPopoverButton(
                            title: "ASS Hygiene & Merge Check",
                            message: mergeSourceCount == 0
                                ? "Checks each exported .ass after writing it. Add OP/ED templates or a merge track to compare script resolution and border scaling."
                                : "Checks each exported .ass against \(mergeSourceCount) merge source\(mergeSourceCount == 1 ? "" : "s"). Different PlayRes, LayoutRes or ScaledBorderAndShadow values change sign size and outline width."
                        )
                    }
                    HStack(spacing: Space.xs) {
                        Toggle("Frame-Boundary Timing Snap", isOn: $snapFrames)
                            .disabled(!hasVideo)
                            .help(hasVideo
                                ? "Move each cue start and end to the centisecond Aegisub uses for that video frame"
                                : "Attach the source video to snap timing to its frames")
                        InfoPopoverButton(
                            title: "Frame-Boundary Timing Snap",
                            message: "Reads the video's frame timestamps with VideoTimestamps and moves each cue to the frame boundary Aegisub would write, including variable frame rate video. Applies to this export only."
                        )
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(!isAvailable)

                if let report { reportView(report) }
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(isAvailable ? Surface.hairline : Surface.warning.opacity(0.45), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func reportView(_ report: ExportMasteringReport) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if let snapped = report.snapped {
                let changed = snapped.cues.filter(\.changed).count
                Label("Snapped \(changed) of \(snapped.cues.count) cues to frames · \(snapped.isVFR ? "VFR" : "CFR")\(snapped.fps.map { " \($0) fps" } ?? "")",
                      systemImage: "film")
            }
            if let fonts = report.fonts {
                Label("\(fonts.fonts.count) font file\(fonts.fonts.count == 1 ? "" : "s") collected\(isMuxing || !fonts.fonts.isEmpty ? " for the MKV copy" : "")",
                      systemImage: "textformat")
                    .help(fonts.fonts.map(\.fileName).joined(separator: "\n"))
                ForEach(Array(fonts.missingFonts.enumerated()), id: \.offset) { _, missing in
                    Label("Missing font \(missing.fontName)\(missing.italic ? " Italic" : "") (weight \(missing.weight)) · \(URL(fileURLWithPath: missing.script).lastPathComponent)",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Surface.warning)
                }
                ForEach(Array(fonts.styles.filter { !$0.missingGlyphs.isEmpty }.enumerated()), id: \.offset) { _, style in
                    Label("\(style.fontName) is missing \(style.missingGlyphs.count) glyph\(style.missingGlyphs.count == 1 ? "" : "s"): \(style.missingGlyphs.prefix(12).joined(separator: " "))",
                          systemImage: "character.cursor.ibeam")
                        .foregroundStyle(Surface.warning)
                        .help(style.missingGlyphs.joined(separator: " "))
                }
            }
            if let warnings = report.hygieneWarnings {
                if warnings.isEmpty {
                    Label("ASS hygiene passed with no resolution or border scaling differences", systemImage: "checkmark.seal")
                        .foregroundStyle(Surface.success)
                }
                ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                    Label(warning.message, systemImage: warning.severity == "blocking" ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(warning.severity == "blocking" ? Surface.danger : Surface.warning)
                }
            }
            ForEach(Array(report.issues.enumerated()), id: \.offset) { _, issue in
                Label(issue, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Surface.warning)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

import Foundation
import MultiLockOnSystemKit
import SwiftUI

// MARK: - Mastering Worker Calls (12-9b)

/// Opt-in local mastering for one export. Every worker step is zero-AI and runs without credentials.
nonisolated struct ExportMasteringRequest: Sendable {
    var launch: WorkerLaunchConfiguration?
    var dualHonorifics = false
    var honorificsEngine = HonorificsExportEngine()
    var honorificsPolicy: HonorificsPolicy = .flagMismatches
    var selectedOutputTracks: [SubtitleOutputTrackKind] = [.englishFullDialogue]
    var trackCueOverrides: [TrackCueInclusionOverride] = []
    var snapFrames = false
    var collectFonts = false
    var excludeSystemFonts = true
    var hygiene = false
    var hygieneMergePaths: [String] = []
    var includePGSSUP = false
    var pgsOptions = PGSEncodeOptions()
    var pgsFontAttachmentPaths: [String] = []

    var needsWorker: Bool { snapFrames || collectFonts || hygiene }

    var usesTrackBuilder: Bool {
        let normalized = SubtitleOutputTrackKind.allCases.filter { selectedOutputTracks.contains($0) }
        return normalized != [.englishFullDialogue] || !trackCueOverrides.isEmpty
    }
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

nonisolated struct BuiltTrackSidecar: Sendable {
    let track: BuiltSubtitleTrack
    let url: URL
    let fileExtension: String

    init(track: BuiltSubtitleTrack, url: URL, fileExtension: String = "ass") {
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
    var builtTrackSidecars: [BuiltTrackSidecar] = []
    var mastering = ExportMasteringReport()

    var assSidecars: [HonorificSidecar] { sidecars.filter { $0.fileExtension == "ass" } }
    var vttSidecars: [HonorificSidecar] { sidecars.filter { $0.fileExtension == "vtt" } }
    var supSidecars: [HonorificSidecar] { sidecars.filter { $0.fileExtension == "sup" } }
    var builtASSSidecars: [BuiltTrackSidecar] { builtTrackSidecars.filter { $0.fileExtension == "ass" } }
    var builtSUPSidecars: [BuiltTrackSidecar] { builtTrackSidecars.filter { $0.fileExtension == "sup" } }
    var assURLs: [URL] {
        if !builtASSSidecars.isEmpty { return builtASSSidecars.map(\.url) }
        return assSidecars.isEmpty ? [result.assURL].compactMap { $0 } : assSidecars.map(\.url)
    }
    var allWrittenURLs: [URL] {
        result.exportedFiles + sidecars.map(\.url) + builtTrackSidecars.map(\.url)
    }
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
        snapshot.table.trackBuilderInputs = snapshot.table.trackBuilderInputs.enumerated().map { position, input in
            guard changes[position] != nil, snapshot.table.cues.indices.contains(position) else { return input }
            var copy = input
            copy.cue = snapshot.table.cues[position]
            return copy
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

    /// Export with the optional 12-9b dual honorific sidecars, local mastering steps, and pure-Swift PGS (`.sup`) encoding.
    @concurrent
    func exportMastered(to directory: URL, format: SubtitleExportFormat, injectTemplates: Bool,
                        includeKaraoke: Bool, mastering: ExportMasteringRequest,
                        purgeCache: StageCacheManager?,
                        onPGSProgress: (@Sendable (PGSRasterProgress) -> Void)? = nil) async throws -> ExportOutcome {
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
                await karaoke.package(for: options)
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
        let exportsSRT = format.isStandalone ? format == .srt : request.options.exportSRT
        let exportsVTT = format.isStandalone ? format == .vtt : request.options.exportVTT
        let exportsSUP = format.isStandalone ? format == .pgsSUP : (request.options.exportPGSSUP || mastering.includePGSSUP)
        let requestedTrackKinds: [SubtitleOutputTrackKind] = {
            var kinds = mastering.selectedOutputTracks
            if mastering.dualHonorifics && !kinds.contains(.englishHonorifics) {
                kinds.append(.englishHonorifics)
            }
            return SubtitleOutputTrackKind.allCases.filter { kinds.contains($0) }
        }()
        let usesCustomBuilder = mastering.usesTrackBuilder && (exportsASS || exportsSRT || exportsVTT || exportsSUP)

        request.additionalInputPaths += mastering.hygieneMergePaths
        let inputs = request.protectedInputs
        func preflight(tracks: [BuiltSubtitleTrack] = [], dual: [HonorificsExportTrack] = []) throws {
            let plan = request.makeExportPlan(
                directory: directory, format: format, includeASS: exportsASS, includeSRT: exportsSRT,
                includeVTT: exportsVTT, includePGSSUP: exportsSUP,
                includeReleaseNotes: request.options.exportReleaseNotes, includeMKVMux: format == .mkv,
                dualHonorificTracks: dual, outputTracks: tracks
            )
            if let approved = request.approvedDestinations, plan.resolvedDestinations != approved {
                throw SubtitleExportError.writeFailed(fileName: request.options.title, reason: "Destinations changed. Run Dry Run again.")
            }
            try ExportFileSafety.validate(plan.targets.map(\.url), protecting: inputs)
        }

        let pgsASSOptions: SubtitleExportOptions = {
            var opts = request.options
            opts.includeReviewMetadata = false
            opts.videoWidth = mastering.pgsOptions.resolution.width
            opts.videoHeight = mastering.pgsOptions.resolution.height
            return opts
        }()
        let pgsFontSources = exportsSUP
            ? ASSRasterToPGSService.collectFontSources(
                fontPaths: mastering.pgsFontAttachmentPaths,
                fontDirectories: request.fontDirectories
            )
            : []

        /// The cues of one written track, without the repeats that `.srt` and `.vtt` leave out.
        func writtenCueCount(_ cues: [ExportableSubtitleCue], srt: Bool) -> Int {
            SubtitleExporter.writtenCueCount(
                SubtitleExporter.preparedCues(cues, cleanup: request.options.cleanup),
                drawsASS: exportsASS || exportsSUP, srt: srt, vtt: exportsVTT,
                timingOffsetMs: request.options.assStyle.globalTimingOffsetMs
            )
        }

        var outcome: ExportOutcome
        if usesCustomBuilder {
            let builtTracks = try SubtitleTrackBuilderEngine.buildTracks(
                requestedTrackKinds,
                from: request.table.trackBuilderInputs,
                overrides: mastering.trackCueOverrides,
                honorificsEngine: mastering.honorificsEngine,
                honorificsPolicy: mastering.honorificsPolicy
            ).filter { !$0.cues.isEmpty }
            guard !builtTracks.isEmpty else { throw SubtitleExportError.noExportableCues }

            let stem = request.stem(for: format)
            let filenameContext = ExportFilenameContext(
                show: request.options.presetName.isEmpty ? request.options.title : request.options.presetName,
                episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: request.options.title, fallbackStem: stem),
                group: request.options.staffCredits?.groupName ?? "",
                stem: stem
            )
            try preflight(tracks: builtTracks)
            var notesOnly = request
            notesOnly.options.exportASS = false
            notesOnly.options.exportSRT = false
            notesOnly.options.exportVTT = false
            notesOnly.options.exportPGSSUP = false
            let resultBase: SubtitleExportResult
            if !format.isStandalone && notesOnly.options.exportReleaseNotes {
                resultBase = try notesOnly.write(to: directory, format: format)
            } else {
                resultBase = SubtitleExportResult(exportedCueCount: 0, skippedNoiseCount: request.table.noise)
            }

            let isMultiTrack = builtTracks.count > 1
            var builtSidecars: [BuiltTrackSidecar] = []
            for track in builtTracks {
                try Task.checkCancellation()
                if exportsSRT {
                    let name = track.sidecarFilename(
                        stem: stem,
                        fileExtension: "srt",
                        template: request.filenameTemplate,
                        context: filenameContext,
                        isMultiTrack: isMultiTrack,
                        isStandalone: format.isStandalone
                    )
                    let url = directory.appending(path: name, directoryHint: .notDirectory)
                    let content = try track.renderSRT(options: request.options)
                    try SubtitleExporter.writeUTF8(content, to: url, directoryPath: directory.path, protecting: inputs)
                    builtSidecars.append(BuiltTrackSidecar(track: track, url: url, fileExtension: "srt"))
                }
                if exportsASS {
                    let name = track.sidecarFilename(
                        stem: stem,
                        fileExtension: "ass",
                        template: request.filenameTemplate,
                        context: filenameContext,
                        isMultiTrack: isMultiTrack,
                        isStandalone: format.isStandalone
                    )
                    let url = directory.appending(path: name, directoryHint: .notDirectory)
                    let content = try track.renderASS(options: request.options)
                    try SubtitleExporter.writeUTF8(content, to: url, directoryPath: directory.path, protecting: inputs)
                    builtSidecars.append(BuiltTrackSidecar(track: track, url: url, fileExtension: "ass"))
                }
                if exportsVTT {
                    let name = track.sidecarFilename(
                        stem: stem,
                        fileExtension: "vtt",
                        template: request.filenameTemplate,
                        context: filenameContext,
                        isMultiTrack: isMultiTrack,
                        isStandalone: format.isStandalone
                    )
                    let url = directory.appending(path: name, directoryHint: .notDirectory)
                    let content = try track.renderVTT(options: request.options)
                    try SubtitleExporter.writeUTF8(content, to: url, directoryPath: directory.path, protecting: inputs)
                    builtSidecars.append(BuiltTrackSidecar(track: track, url: url, fileExtension: "vtt"))
                }
                if exportsSUP {
                    let name = track.sidecarFilename(
                        stem: stem,
                        fileExtension: "sup",
                        template: request.filenameTemplate,
                        context: filenameContext,
                        isMultiTrack: isMultiTrack,
                        isStandalone: format.isStandalone
                    )
                    let url = directory.appending(path: name, directoryHint: .notDirectory)
                    let script = try track.renderASS(options: pgsASSOptions)
                    var trackPGSOptions = mastering.pgsOptions
                    trackPGSOptions.isForced = track.isForced || mastering.pgsOptions.isForced
                    _ = try await ASSRasterToPGSService.encodeASSToSUP(
                        script: script,
                        outputURL: url,
                        protecting: inputs,
                        options: trackPGSOptions,
                        fontSources: pgsFontSources,
                        trackLabel: isMultiTrack ? track.title : nil,
                        onProgress: onPGSProgress
                    )
                    builtSidecars.append(BuiltTrackSidecar(track: track, url: url, fileExtension: "sup"))
                }
            }
            var result = resultBase
            let primaryTrack = builtTracks.first(where: \.isDefault) ?? builtTracks[0]
            result.exportedCueCount = writtenCueCount(primaryTrack.cues, srt: exportsSRT)
            outcome = ExportOutcome(result: result, builtTrackSidecars: builtSidecars)
        } else if let analysis = (mastering.dualHonorifics && (exportsASS || exportsVTT || exportsSUP)
            ? try mastering.honorificsEngine.analyze(request.table.honorifics) : nil),
                  analysis.hasHonorificVariants
        {
            let stem = request.stem(for: format)
            let filenameContext = ExportFilenameContext(
                show: request.options.presetName.isEmpty ? request.options.title : request.options.presetName,
                episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: request.options.title, fallbackStem: stem),
                group: request.options.staffCredits?.groupName ?? "",
                stem: stem
            )
            try preflight(dual: analysis.tracks)
            var single = request
            single.options.exportASS = false
            single.options.exportVTT = false
            single.options.exportPGSSUP = false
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
                    try SubtitleExporter.writeUTF8(rendered.script, to: url, directoryPath: directory.path, protecting: inputs)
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
                    try SubtitleExporter.writeUTF8(rendered.script, to: url, directoryPath: directory.path, protecting: inputs)
                    sidecars.append(.init(track: rendered.track, url: url, fileExtension: "vtt"))
                }
            }
            if exportsSUP {
                for rendered in try analysis.renderASS(options: pgsASSOptions) {
                    try Task.checkCancellation()
                    let name = rendered.track.sidecarFilename(
                        stem: stem,
                        fileExtension: "sup",
                        template: request.filenameTemplate,
                        context: filenameContext
                    )
                    let url = directory.appending(path: name, directoryHint: .notDirectory)
                    _ = try await ASSRasterToPGSService.encodeASSToSUP(
                        script: rendered.script,
                        outputURL: url,
                        protecting: inputs,
                        options: mastering.pgsOptions,
                        fontSources: pgsFontSources,
                        trackLabel: rendered.track.title,
                        onProgress: onPGSProgress
                    )
                    sidecars.append(.init(track: rendered.track, url: url, fileExtension: "sup"))
                }
            }
            result.exportedCueCount = writtenCueCount(analysis.tracks[0].cues, srt: false)
            outcome = ExportOutcome(result: result, sidecars: sidecars)
        } else if exportsSUP {
            try preflight()
            var textRequest = request
            textRequest.options.exportPGSSUP = false
            let hasOtherFormats = !format.isStandalone && (
                textRequest.options.exportASS
                    || textRequest.options.exportSRT
                    || textRequest.options.exportVTT
                    || textRequest.options.exportReleaseNotes
            )
            var result = hasOtherFormats
                ? try textRequest.write(to: directory, format: format)
                : SubtitleExportResult(exportedCueCount: 0, skippedNoiseCount: request.table.noise)
            let prepared = SubtitleExporter.preparedCues(request.table.cues, cleanup: request.options.cleanup)
            try Task.checkCancellation()
            guard !prepared.isEmpty else { throw SubtitleExportError.noExportableCues }
            let script = ASSExporter.render(prepared, options: pgsASSOptions)
            let resolvedStem = request.stem(for: format)
            let supContext = ExportFilenameContext(
                show: request.options.presetName.isEmpty ? request.options.title : request.options.presetName,
                episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: request.options.title, fallbackStem: resolvedStem),
                group: request.options.staffCredits?.groupName ?? "",
                lang: format.isStandalone ? "en" : "",
                track: "English",
                stem: resolvedStem,
                ext: "sup",
                isStandalone: format.isStandalone
            )
            let template = request.filenameTemplate ?? ExportFilenameTemplate()
            let supURL = template.resolveURL(in: directory, context: supContext)
            _ = try await ASSRasterToPGSService.encodeASSToSUP(
                script: script,
                outputURL: supURL,
                protecting: inputs,
                options: mastering.pgsOptions,
                fontSources: pgsFontSources,
                onProgress: onPGSProgress
            )
            result.supURL = supURL
            result.exportedCueCount = prepared.count
            outcome = ExportOutcome(result: result)
        } else {
            try preflight()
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
                    .help("Write one .\(fileExtension) without honorifics and one with them, and add both to the MKV copy")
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

// MARK: - Output Tracks (Signs & Songs Builder) Section (12-20b-1)

struct ExportOutputTracksSection: View {
    let cueCounts: [SubtitleOutputTrackKind: Int]
    let totalCueCount: Int
    let overrideCount: Int
    let isExporting: Bool
    @Binding var selectedTracks: Set<SubtitleOutputTrackKind>
    @Binding var isExpanded: Bool
    let onCustomizeCueInclusion: () -> Void

    private var activeTrackCount: Int {
        SubtitleOutputTrackKind.allCases.count { kind in
            selectedTracks.contains(kind) && (cueCounts[kind] ?? 0) > 0
        }
    }

    private var collapsedSummary: String {
        let overrideBadge = overrideCount > 0 ? " · \(overrideCount) override\(overrideCount == 1 ? "" : "s")" : ""
        let countLabel = "\(activeTrackCount) track\(activeTrackCount == 1 ? "" : "s") selected"
        return "Output Tracks (Signs & Songs Builder · \(countLabel)\(overrideBadge))"
    }

    var body: some View {
        FullRowDisclosure(
            "Output Tracks (Signs & Songs Builder)",
            collapsedTitle: collapsedSummary,
            help: "Choose which independent subtitle tracks to export and mux (Full Dialogue, Honorifics, Signs & Songs, Signs Only, Japanese, Romaji)",
            isExpanded: $isExpanded
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.xs) {
                    Text("Build independent sidecar and MKV tracks from your cues without mutating dialogue or timing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    InfoPopoverButton(
                        title: "Signs & Songs Track Builder",
                        message: "Select any combination of the six independent tracks:\n• English Full Dialogue (eng)\n• English Full Dialogue with Honorifics (enm)\n• English Signs & Songs (eng — signs, typesets, forced cues, foreign lines, and OP/ED songs)\n• English Signs Only (eng — signs and forced cues, excluding songs)\n• Japanese Original (jpn — when STT/CC source text is available)\n• Romaji (jpn, Japanese (Romaji) — when romanized text is available)\n\nUse Customize Cue Inclusion… to manually include or exclude individual cues on any track (⌘Z undoable)."
                    )
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(SubtitleOutputTrackKind.allCases) { kind in
                        trackRow(kind)
                    }
                }

                Divider()

                HStack(spacing: Space.sm) {
                    Button("Customize Cue Inclusion…", systemImage: "checklist") {
                        onCustomizeCueInclusion()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isExporting || totalCueCount == 0)
                    .help("Manually include or exclude individual cues for each output track without changing cue text or timing (⌘Z to undo)")
                    .accessibilityLabel("Customize Cue Inclusion per Output Track")

                    if overrideCount > 0 {
                        StatusBadge(
                            title: "\(overrideCount) manual \(overrideCount == 1 ? "override" : "overrides")",
                            symbol: "slider.horizontal.3",
                            tone: .info
                        )
                    }

                    Spacer(minLength: 0)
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

    private func trackRow(_ kind: SubtitleOutputTrackKind) -> some View {
        let count = cueCounts[kind] ?? 0
        let unavailableAlternate = kind.requiresAlternateSourceText && count == 0
        let emptyTrack = count == 0
        let isSelected = Binding<Bool>(
            get: { selectedTracks.contains(kind) && !unavailableAlternate },
            set: { enabled in
                if enabled {
                    selectedTracks.insert(kind)
                } else {
                    // Keep at least one track selected.
                    if selectedTracks.count > 1 {
                        selectedTracks.remove(kind)
                    }
                }
            }
        )
        let rowHelp: String = {
            if unavailableAlternate {
                return kind == .japaneseOriginal
                    ? "Unavailable: no Japanese STT or closed-caption source text is present on these cues."
                    : "Unavailable: no Romaji text or lyrics are present on these cues."
            }
            if emptyTrack {
                return "0 cues matched automatically. Open Customize Cue Inclusion… to include specific cues."
            }
            return kind.summary
        }()

        return HStack(spacing: Space.sm) {
            Toggle(isOn: isSelected) {
                HStack(spacing: Space.sm) {
                    Text(kind.displayName)
                        .font(.callout)
                        .foregroundStyle(emptyTrack ? .secondary : .primary)
                    Text(kind.languageCode)
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, 2)
                        .background(Surface.cardHover, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                }
            }
            .toggleStyle(.checkbox)
            .disabled(isExporting || unavailableAlternate || (emptyTrack && !selectedTracks.contains(kind)))
            .accessibilityLabel("\(kind.displayName), \(count) cues")

            Spacer(minLength: Space.xs)

            Text("\(count) \(count == 1 ? "cue" : "cues")")
                .font(.caption.monospacedDigit())
                .foregroundStyle(emptyTrack ? Surface.quietText : .secondary)
        }
        .opacity(unavailableAlternate ? 0.55 : 1.0)
        .help(rowHelp)
    }
}

// MARK: - Per-Cue Track Inclusion Customization Sheet (12-20b-1)

struct TrackCueInclusionSheet: View {
    @Environment(\.dismiss) private var dismiss

    let inputs: [TrackBuilderCueInput]
    let overrides: [TrackCueInclusionOverride]
    let onCommitOverrides: ([TrackCueInclusionOverride], String) -> Void

    @State private var selectedTrack: SubtitleOutputTrackKind = .englishSignsAndSongs
    @State private var searchQuery: String = ""
    @State private var showOverridesOnly: Bool = false

    private var countsByTrack: [SubtitleOutputTrackKind: Int] {
        SubtitleTrackBuilderEngine.availableCueCounts(for: inputs, overrides: overrides)
    }

    private var filteredInputs: [TrackBuilderCueInput] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return inputs.filter { input in
            if showOverridesOnly && overrideFor(cueID: input.id) == nil {
                return false
            }
            guard !trimmed.isEmpty else { return true }
            if input.cue.text.localizedCaseInsensitiveContains(trimmed) { return true }
            if input.cue.speakerLabel.localizedCaseInsensitiveContains(trimmed) { return true }
            if input.cue.typesetCategory.localizedCaseInsensitiveContains(trimmed) { return true }
            if let jp = input.sttJapanese, jp.localizedCaseInsensitiveContains(trimmed) { return true }
            if let romaji = input.resolvedRomajiText, romaji.localizedCaseInsensitiveContains(trimmed) { return true }
            return false
        }
    }

    private var trackOverrideCount: Int {
        overrides.count { $0.trackKind == selectedTrack }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Customize Cue Inclusion")
                        .font(.title3.weight(.semibold))
                    Text("Override which cues appear in each output track without editing dialogue text or timing (⌘Z to undo).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.sm)
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)

            Divider()

            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    AdaptiveOptionPicker(
                        "Track",
                        options: SubtitleOutputTrackKind.allCases,
                        selection: $selectedTrack,
                        help: "Choose which output track to customize cue inclusion for"
                    ) { kind in
                        let count = countsByTrack[kind] ?? 0
                        return "\(kind.displayName) (\(count))"
                    }
                    .frame(maxWidth: 320)

                    TextField("Filter cues…", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Filter cues by text, speaker, or sign category")

                    Toggle("Overrides Only", isOn: $showOverridesOnly)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .help("Show only cues with manual inclusion overrides for this track")
                }

                HStack(spacing: Space.sm) {
                    Text(selectedTrack.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: Space.xs)
                    if trackOverrideCount > 0 {
                        Button("Reset Track Overrides (\(trackOverrideCount))") {
                            let next = overrides.filter { $0.trackKind != selectedTrack }
                            onCommitOverrides(next, "Reset \(selectedTrack.displayName) Overrides")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Restore default automatic classification for \(selectedTrack.displayName)")
                    }
                    if !overrides.isEmpty {
                        Button("Reset All") {
                            onCommitOverrides([], "Reset All Track Overrides")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .help("Remove all manual per-cue overrides across all tracks")
                    }
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)

            Divider()

            if filteredInputs.isEmpty {
                ContentUnavailableView(
                    "No Matching Cues",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text(showOverridesOnly
                        ? "No manual overrides are set for \(selectedTrack.displayName)."
                        : "Adjust the filter query to view cues.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(filteredInputs) { input in
                            cueOverrideRow(input)
                        }
                    }
                    .padding(Space.md)
                }
            }
        }
        .frame(width: LayoutMetric.sheetWide, height: 520) // grid: ok modal sheet proportion
        .noInitialFocus()
    }

    private func cueOverrideRow(_ input: TrackBuilderCueInput) -> some View {
        let hasText = SubtitleTrackBuilderEngine.hasSourceText(input, for: selectedTrack)
        let defaultIncluded = SubtitleTrackBuilderEngine.defaultIncludes(input, in: selectedTrack)
        let explicit = overrideFor(cueID: input.id)
        let effective = SubtitleTrackBuilderEngine.effectiveIncludes(
            input,
            in: selectedTrack,
            overrides: overrides
        )
        let previewText: String = {
            switch selectedTrack {
            case .japaneseOriginal:
                input.sttJapanese ?? "(No Japanese source text)"
            case .romaji:
                input.resolvedRomajiText ?? "(No Romaji text)"
            case .englishHonorifics:
                input.englishWithHonorifics ?? input.cue.text
            case .englishFullDialogue, .englishSignsAndSongs, .englishSignsOnly:
                input.cue.text
            }
        }()

        return HStack(alignment: .center, spacing: Space.sm) {
            Toggle(
                isOn: Binding(
                    get: { effective },
                    set: { newValue in
                        toggleOverride(cueID: input.id, included: newValue, defaultIncluded: defaultIncluded)
                    }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!hasText)
            .accessibilityLabel("Include cue #\(input.cue.index) in \(selectedTrack.displayName)")

            Text("#\(input.cue.index)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)

            Text(SubtitleCue.formatMs(input.cue.startMs))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(previewText.replacingOccurrences(of: "\n", with: " "))
                    .font(.callout)
                    .foregroundStyle(hasText ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: Space.xs) {
                    if SubtitleTrackBuilderEngine.isSongOrKaraoke(input) {
                        StatusBadge(title: "Song", symbol: "music.note", tone: .info)
                    } else if SubtitleTrackBuilderEngine.isSignOrTypeset(input) {
                        StatusBadge(title: "Sign", symbol: "signpost.right", tone: .neutral)
                    }
                    if input.isForced {
                        StatusBadge(title: "Forced", symbol: "exclamationmark.circle", tone: .warning)
                    }
                    if !input.cue.speakerLabel.isEmpty {
                        Text(input.cue.speakerLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if explicit != nil {
                        StatusBadge(title: effective ? "Manual +" : "Manual −", symbol: "hand.point.up.left", tone: .ready)
                    }
                }
            }

            Spacer(minLength: Space.xs)

            if explicit != nil {
                Button("Reset") {
                    let next = overrides.filter { !($0.cueID == input.id && $0.trackKind == selectedTrack) }
                    onCommitOverrides(next, "Reset Cue Inclusion Override")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Restore default automatic inclusion for cue #\(input.cue.index)")
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(explicit != nil ? Palette.accent.opacity(0.45) : Surface.hairline, lineWidth: 1)
        )
        .opacity(hasText ? 1.0 : 0.6)
    }

    private func overrideFor(cueID: UUID) -> TrackCueInclusionOverride? {
        overrides.last { $0.cueID == cueID && $0.trackKind == selectedTrack }
    }

    private func toggleOverride(cueID: UUID, included: Bool, defaultIncluded: Bool) {
        var next = overrides.filter { !($0.cueID == cueID && $0.trackKind == selectedTrack) }
        if included != defaultIncluded {
            next.append(TrackCueInclusionOverride(cueID: cueID, trackKind: selectedTrack, included: included))
        }
        onCommitOverrides(next, included ? "Include Cue in \(selectedTrack.displayName)" : "Exclude Cue from \(selectedTrack.displayName)")
    }
}

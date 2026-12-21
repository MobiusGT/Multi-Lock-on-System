import Foundation

// MARK: - Headless CLI Command Engine (12-16a)

/// Exit codes returned by `mls-cli`.
public enum MLSCLIExitCode: Int32, Equatable, Sendable {
    case success = 0
    case error = 1
    case usageOrLockConflict = 2
}

/// Structured result returned by `MLSCLICommandEngine.run(arguments:)`.
public struct MLSCLIExecutionResult: Equatable, Sendable {
    public var exitCode: MLSCLIExitCode
    public var stdout: String
    public var stderr: String

    public init(exitCode: MLSCLIExitCode, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Machine-readable JSON payload emitted by `mls-cli qc --json`.
public struct MLSCLIQCJSONReport: Codable, Equatable, Sendable {
    public struct Finding: Codable, Equatable, Sendable {
        public var severity: String
        public var category: String
        public var cueIndex: Int
        public var timecode: String
        public var summary: String
        public var measuredValue: String
    }

    public var file: String
    public var cueCount: Int
    public var maxCPS: Double
    public var errorCount: Int
    public var warningCount: Int
    public var isClean: Bool
    public var findings: [Finding]
}

/// Machine-readable JSON payload emitted by `mls-cli verify-archive --json`.
public struct MLSCLIVerifyArchiveJSONReport: Codable, Equatable, Sendable {
    public var archivePath: String
    public var verified: Bool
    public var projectID: String?
    public var projectTitle: String?
    public var episodeTitle: String?
    public var cueCount: Int
    public var checkpointCount: Int
    public var theaterQCNoteCount: Int
    public var exportRecordCount: Int
    public var translatorNoteCount: Int
    public var projectFilesCount: Int
    public var presetAssetFilesCount: Int
    public var totalPayloadBytes: Int
    public var error: String?
}

/// Machine-readable JSON payload emitted by `mls-cli export --json`.
public struct MLSCLIExportJSONReport: Codable, Equatable, Sendable {
    public var sourceFile: String
    public var format: String
    public var exportedFiles: [String]
    public var cueCount: Int
    public var honorificsENMRequested: Bool
}

/// Pure-Swift, strictly non-AI headless command engine powering `mls-cli`.
public enum MLSCLICommandEngine: Sendable {
    public static let cliName = "mls-cli"
    public static let versionString = "1.2.0"

    public static let helpText = """
    Usage: mls-cli <command> [options]

    Deterministic, offline subtitle mastering, QC, and archive CLI for Multi Lock-on System.

    Commands:
      qc <subtitle-file> [--max-cps <N>] [--json]
          Lint an .ass, .srt, or .vtt subtitle file with SubtitleQCLinter.

      export <subtitle-file> --format <ass|srt|vtt> --output <path> [--honorifics-enm] [--project-dir <Projects/id>] [--json]
          Export a subtitle file via SubtitleExporter / HonorificsExportEngine.
          Preserves enm sidecar metadata when --honorifics-enm is enabled and acquires
          Projects/.locks/<id>.lock when --project-dir is supplied.

      verify-archive <file.mlosarchive> [--json]
          Verify SHA-256 manifest digests and Zip-Slip/Zip-Bomb safety of a .mlosarchive backup.

      sample --output-dir <dir> [--json]
          Write the 100% original CC0 sample project (.ass, .srt, preset JSON, CC0 notice).

    Options:
      --version, -v    Print version and exit
      --help, -h       Show this help text and exit

    Exit Codes:
      0  Success
      1  Runtime / validation error
      2  Usage error or active project lock conflict
    """

    public static func run(arguments: [String]) -> MLSCLIExecutionResult {
        guard let first = arguments.first else {
            return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: helpText + "\n")
        }

        switch first {
        case "--version", "-v", "version":
            return MLSCLIExecutionResult(exitCode: .success, stdout: "\(cliName) \(versionString)\n")
        case "--help", "-h", "help":
            return MLSCLIExecutionResult(exitCode: .success, stdout: helpText + "\n")
        case "qc":
            return runQC(arguments: Array(arguments.dropFirst()))
        case "export":
            return runExport(arguments: Array(arguments.dropFirst()))
        case "verify-archive":
            return runVerifyArchive(arguments: Array(arguments.dropFirst()))
        case "sample":
            return runSample(arguments: Array(arguments.dropFirst()))
        default:
            return MLSCLIExecutionResult(
                exitCode: .usageOrLockConflict,
                stderr: "Unknown command '\(first)'. Run 'mls-cli --help' for usage.\n"
            )
        }
    }

    // MARK: - Subcommands

    private static func runQC(arguments: [String]) -> MLSCLIExecutionResult {
        var filePath: String?
        var maxCPS: Double = SubtitleQCLinter.warningCPSThreshold
        var maxCPSSpecified = false
        var asJSON = false

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                asJSON = true
            case "--max-cps":
                index += 1
                guard index < arguments.count, let value = Double(arguments[index]), value.isFinite, value > 0 else {
                    return MLSCLIExecutionResult(
                        exitCode: .usageOrLockConflict,
                        stderr: "Invalid or missing value for --max-cps.\n"
                    )
                }
                maxCPS = value
                maxCPSSpecified = true
            case "--help", "-h":
                return MLSCLIExecutionResult(exitCode: .success, stdout: helpText + "\n")
            default:
                if arg.hasPrefix("-") {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Unknown option '\(arg)'.\n")
                }
                if filePath == nil {
                    filePath = arg
                } else {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Unexpected argument '\(arg)'.\n")
                }
            }
            index += 1
        }

        guard let filePath else {
            return MLSCLIExecutionResult(
                exitCode: .usageOrLockConflict,
                stderr: "Usage: mls-cli qc <subtitle-file> [--max-cps <N>] [--json]\n"
            )
        }

        let url = URL(fileURLWithPath: filePath)
        let qcInputs: [SubtitleQCCueInput]
        let finalReport: SubtitleQCReport
        do {
            (qcInputs, finalReport) = try lint(url: url, data: nil, maxCPS: maxCPS, maxCPSSpecified: maxCPSSpecified)
        } catch {
            return MLSCLIExecutionResult(
                exitCode: .error,
                stderr: "Failed to read '\(filePath)': \(error.localizedDescription)\n"
            )
        }

        if asJSON {
            let payload = MLSCLIQCJSONReport(
                file: url.path,
                cueCount: qcInputs.count,
                maxCPS: maxCPS,
                errorCount: finalReport.errorCount,
                warningCount: finalReport.warningCount,
                isClean: finalReport.isClean,
                findings: finalReport.issues.map {
                    MLSCLIQCJSONReport.Finding(
                        severity: $0.severity.rawValue,
                        category: $0.category.rawValue,
                        cueIndex: $0.cueIndex,
                        timecode: $0.timecodeLabel,
                        summary: $0.summary,
                        measuredValue: $0.measuredValue
                    )
                }
            )
            return encodeJSONSuccess(payload)
        }

        let summary = formatQC(url, qcInputs, finalReport, maxCPS)
        return MLSCLIExecutionResult(exitCode: .success, stdout: summary + "\n")
    }

    public static func qcSummary(fileURL: URL?, data: Data, filename: String, maxCPS: Double) throws -> String {
        let url = fileURL ?? URL(fileURLWithPath: filename)
        let (inputs, report) = try lint(url: url, data: fileURL == nil ? data : nil,
                                        maxCPS: maxCPS, maxCPSSpecified: true)
        return formatQC(url, inputs, report, maxCPS)
    }

    private static func lint(url: URL, data: Data?, maxCPS: Double, maxCPSSpecified: Bool) throws
        -> ([SubtitleQCCueInput], SubtitleQCReport)
    {
        let limit = 16 * 1024 * 1024
        let rawData = try data ?? SafeFiles.read(url, limit: limit)
        guard rawData.count <= limit, maxCPS.isFinite, maxCPS > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let rawText = decodeText(rawData)
        let ext = url.pathExtension.lowercased()
        let isASS = ext == "ass" || ext == "ssa" || rawText.contains("[V4+ Styles]")
        let cues = SubtitleFileParser.parse(content: rawText, formatHint: ext)
        let parsed: (cues: [SubCompareCue], rawASSStyles: Set<String>?) = (cues, isASS ? SubtitleQCLinter.styleNames(inASS: rawText) : nil)
        let qcInputs: [SubtitleQCCueInput] = parsed.cues.map { cue in
            SubtitleQCCueInput(
                id: cue.id,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zone: cue.isTopZone ? .top : .bottom,
                text: cue.rawText.isEmpty ? cue.text : cue.rawText,
                isTypeset: isTypesetStyle(cue.styleName),
                isNoise: false,
                styleName: cue.styleName
            )
        }

        let baseReport = SubtitleQCLinter.lint(
            cues: qcInputs,
            globalTimingOffsetMs: 0,
            availableStyleNames: parsed.rawASSStyles
        )
        let adjustedIssues = applyCustomMaxCPS(
            to: baseReport.issues,
            cues: qcInputs,
            maxCPS: maxCPS,
            enabled: maxCPSSpecified
        )
        let finalReport = SubtitleQCReport(issues: adjustedIssues)

        return (qcInputs, finalReport)
    }

    private static func formatQC(_ url: URL, _ qcInputs: [SubtitleQCCueInput], _ finalReport: SubtitleQCReport,
                                 _ maxCPS: Double) -> String {
        var lines: [String] = [
            "QC Summary for \(url.lastPathComponent): \(qcInputs.count) cues, \(finalReport.errorCount) errors, \(finalReport.warningCount) warnings (max CPS: \(String(format: "%.1f", maxCPS)))",
        ]
        for issue in finalReport.issues {
            lines.append("  [\(issue.severity.rawValue.uppercased())] #\(issue.cueIndex) (\(issue.timecodeLabel)) \(issue.summary) [\(issue.measuredValue)]")
        }
        return lines.joined(separator: "\n")
    }

    private static func runExport(arguments: [String]) -> MLSCLIExecutionResult {
        var sourcePath: String?
        var formatRaw: String?
        var outputPath: String?
        var projectDirPath: String?
        var honorificsENM = false
        var asJSON = false

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--format":
                index += 1
                guard index < arguments.count else {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Missing value for --format.\n")
                }
                formatRaw = arguments[index].lowercased()
            case "--output", "-o":
                index += 1
                guard index < arguments.count else {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Missing value for --output.\n")
                }
                outputPath = arguments[index]
            case "--project-dir":
                index += 1
                guard index < arguments.count else {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Missing value for --project-dir.\n")
                }
                projectDirPath = arguments[index]
            case "--honorifics-enm":
                honorificsENM = true
            case "--json":
                asJSON = true
            case "--help", "-h":
                return MLSCLIExecutionResult(exitCode: .success, stdout: helpText + "\n")
            default:
                if arg.hasPrefix("-") {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Unknown option '\(arg)'.\n")
                }
                if sourcePath == nil {
                    sourcePath = arg
                } else {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Unexpected argument '\(arg)'.\n")
                }
            }
            index += 1
        }

        guard let sourcePath, let formatRaw, let outputPath else {
            return MLSCLIExecutionResult(
                exitCode: .usageOrLockConflict,
                stderr: "Usage: mls-cli export <subtitle-file> --format <ass|srt|vtt> --output <path> [--honorifics-enm] [--project-dir <Projects/id>]\n"
            )
        }

        let format: SubtitleExportFormat
        switch formatRaw {
        case "ass": format = .ass
        case "srt": format = .srt
        case "vtt": format = .vtt
        default:
            return MLSCLIExecutionResult(
                exitCode: .usageOrLockConflict,
                stderr: "Unsupported format '\(formatRaw)'. Expected ass, srt, or vtt.\n"
            )
        }

        var lockGuard: ProjectLockGuard?
        if let projectDirPath {
            do {
                lockGuard = try ProjectLockGuard.acquire(
                    projectDirectory: URL(fileURLWithPath: projectDirPath, isDirectory: true),
                    owner: .cli
                )
            } catch let lockError as ProjectLockError {
                return MLSCLIExecutionResult(
                    exitCode: .usageOrLockConflict,
                    stderr: "\(lockError.localizedDescription)\n"
                )
            } catch {
                return MLSCLIExecutionResult(
                    exitCode: .error,
                    stderr: "Project lock failed: \(error.localizedDescription)\n"
                )
            }
        }
        defer { lockGuard?.release() }

        let sourceURL = URL(fileURLWithPath: sourcePath)
        let parsedCues: [SubCompareCue]
        do {
            parsedCues = try SubtitleFileParser.parse(url: sourceURL)
        } catch {
            return MLSCLIExecutionResult(
                exitCode: .error,
                stderr: "Failed to parse '\(sourcePath)': \(error.localizedDescription)\n"
            )
        }

        let exportableCues = parsedCues.map(exportableCue(from:))
        guard !exportableCues.isEmpty else {
            return MLSCLIExecutionResult(
                exitCode: .error,
                stderr: SubtitleExportError.noExportableCues.localizedDescription + "\n"
            )
        }

        let outputURL = URL(fileURLWithPath: outputPath)
        let title = sourceURL.deletingPathExtension().lastPathComponent
        let options = SubtitleExportOptions(
            exportSRT: format == .srt,
            exportASS: format == .ass,
            exportVTT: format == .vtt,
            exportReleaseNotes: false,
            title: title
        )

        do {
            let writtenPaths = try writeExportOutputs(
                protecting: [sourceURL],
                cues: exportableCues,
                format: format,
                outputURL: outputURL,
                options: options,
                honorificsENM: honorificsENM
            )

            if asJSON {
                let payload = MLSCLIExportJSONReport(
                    sourceFile: sourceURL.path,
                    format: format.rawValue,
                    exportedFiles: writtenPaths,
                    cueCount: exportableCues.count,
                    honorificsENMRequested: honorificsENM
                )
                return encodeJSONSuccess(payload)
            }

            let summary = writtenPaths.map { "Wrote \($0)" }.joined(separator: "\n")
            return MLSCLIExecutionResult(exitCode: .success, stdout: summary + "\n")
        } catch {
            return MLSCLIExecutionResult(
                exitCode: .error,
                stderr: "Export failed: \(error.localizedDescription)\n"
            )
        }
    }

    private static func runVerifyArchive(arguments: [String]) -> MLSCLIExecutionResult {
        var archivePath: String?
        var asJSON = false

        for arg in arguments {
            switch arg {
            case "--json":
                asJSON = true
            case "--help", "-h":
                return MLSCLIExecutionResult(exitCode: .success, stdout: helpText + "\n")
            default:
                if arg.hasPrefix("-") {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Unknown option '\(arg)'.\n")
                }
                if archivePath == nil {
                    archivePath = arg
                } else {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Unexpected argument '\(arg)'.\n")
                }
            }
        }

        guard let archivePath else {
            return MLSCLIExecutionResult(
                exitCode: .usageOrLockConflict,
                stderr: "Usage: mls-cli verify-archive <file.mlosarchive> [--json]\n"
            )
        }

        let url = URL(fileURLWithPath: archivePath)
        do {
            let preview = try ProjectArchiveEngine.inspect(archiveURL: url)
            let manifest = preview.manifest
            let report = MLSCLIVerifyArchiveJSONReport(
                archivePath: url.path,
                verified: preview.integrityStatus.isVerified,
                projectID: manifest.projectID.uuidString,
                projectTitle: manifest.projectTitle,
                episodeTitle: manifest.episodeTitle,
                cueCount: manifest.cueCount,
                checkpointCount: manifest.checkpointCount,
                theaterQCNoteCount: manifest.theaterQCNoteCount,
                exportRecordCount: manifest.exportRecordCount,
                translatorNoteCount: manifest.translatorNoteCount,
                projectFilesCount: preview.projectFilesCount,
                presetAssetFilesCount: preview.presetAssetFilesCount,
                totalPayloadBytes: preview.totalPayloadBytes,
                error: nil
            )

            if asJSON {
                return encodeJSONSuccess(report)
            }

            let text = """
            Archive Verified: \(url.lastPathComponent)
              Project: \(manifest.projectTitle) (\(manifest.projectID.uuidString))
              Cues: \(manifest.cueCount) | Checkpoints: \(manifest.checkpointCount) | Theater QC Notes: \(manifest.theaterQCNoteCount)
              Export Records: \(manifest.exportRecordCount) | Translator Notes: \(manifest.translatorNoteCount)
              Project Files: \(preview.projectFilesCount) | Preset Assets: \(preview.presetAssetFilesCount) | Payload: \(preview.totalPayloadBytes) bytes
            """
            return MLSCLIExecutionResult(exitCode: .success, stdout: text + "\n")
        } catch {
            if asJSON {
                let failure = MLSCLIVerifyArchiveJSONReport(
                    archivePath: url.path,
                    verified: false,
                    projectID: nil,
                    projectTitle: nil,
                    episodeTitle: nil,
                    cueCount: 0,
                    checkpointCount: 0,
                    theaterQCNoteCount: 0,
                    exportRecordCount: 0,
                    translatorNoteCount: 0,
                    projectFilesCount: 0,
                    presetAssetFilesCount: 0,
                    totalPayloadBytes: 0,
                    error: error.localizedDescription
                )
                return encodeJSONResult(failure, exitCode: .error)
            }
            return MLSCLIExecutionResult(
                exitCode: .error,
                stderr: "Archive verification failed: \(error.localizedDescription)\n"
            )
        }
    }

    private static func runSample(arguments: [String]) -> MLSCLIExecutionResult {
        var outputDirPath: String?
        var asJSON = false

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--output-dir", "-o":
                index += 1
                guard index < arguments.count else {
                    return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Missing value for --output-dir.\n")
                }
                outputDirPath = arguments[index]
            case "--json":
                asJSON = true
            case "--help", "-h":
                return MLSCLIExecutionResult(exitCode: .success, stdout: helpText + "\n")
            default:
                return MLSCLIExecutionResult(exitCode: .usageOrLockConflict, stderr: "Unknown argument '\(arg)'.\n")
            }
            index += 1
        }

        guard let outputDirPath else {
            return MLSCLIExecutionResult(
                exitCode: .usageOrLockConflict,
                stderr: "Usage: mls-cli sample --output-dir <dir> [--json]\n"
            )
        }

        do {
            let result = try BundledSampleProjectEngine.writeSampleBundle(
                to: URL(fileURLWithPath: outputDirPath, isDirectory: true)
            )
            if asJSON {
                return encodeJSONSuccess(result)
            }
            let text = """
            Wrote CC0 Sample Project to \(result.outputDirectory)
              ASS:     \(result.assPath)
              SRT:     \(result.srtPath)
              Preset:  \(result.presetJSONPath)
              License: \(result.licensePath)
            """
            return MLSCLIExecutionResult(exitCode: .success, stdout: text + "\n")
        } catch {
            return MLSCLIExecutionResult(
                exitCode: .error,
                stderr: "Failed to write CC0 sample bundle: \(error.localizedDescription)\n"
            )
        }
    }

    // MARK: - Helpers

    /// Shared deterministic export helper reused by both `mls-cli` and non-AI `AppIntents`.
    public static func exportSubtitleFile(
        from sourceURL: URL,
        format: SubtitleExportFormat,
        to outputURL: URL,
        honorificsENM: Bool = false
    ) throws -> [String] {
        let parsed = try SubtitleFileParser.parse(url: sourceURL)
        let cues = parsed.map(exportableCue(from:))
        guard !cues.isEmpty else { throw SubtitleExportError.noExportableCues }
        let title = sourceURL.deletingPathExtension().lastPathComponent
        let options = SubtitleExportOptions(
            exportSRT: format == .srt,
            exportASS: format == .ass,
            exportVTT: format == .vtt,
            exportReleaseNotes: false,
            title: title
        )
        return try writeExportOutputs(
            protecting: [sourceURL],
            cues: cues,
            format: format,
            outputURL: outputURL,
            options: options,
            honorificsENM: honorificsENM
        )
    }

    private static func writeExportOutputs(
        protecting inputs: [URL],
        cues: [ExportableSubtitleCue],
        format: SubtitleExportFormat,
        outputURL: URL,
        options: SubtitleExportOptions,
        honorificsENM: Bool
    ) throws -> [String] {
        let parentDir = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        func render(_ trackCues: [ExportableSubtitleCue]) -> String {
            let cleaned = SubtitleExporter.preparedCues(trackCues, cleanup: options.cleanup)
            switch format {
            case .ass, .combined, .mkv, .pgsSUP:
                return ASSExporter.render(cleaned, options: options)
            case .srt:
                return SRTExporter.render(cleaned, timingOffsetMs: options.assStyle.globalTimingOffsetMs)
            case .vtt:
                return VTTExporter.render(cleaned, timingOffsetMs: options.assStyle.globalTimingOffsetMs)
            }
        }

        if honorificsENM {
            let engine = HonorificsExportEngine(policy: .keep)
            let analysis = try engine.analyze(cues.map { HonorificsExportCue($0) })
            if let enmTrack = analysis.tracks.first(where: { $0.language == .enm }),
               let engTrack = analysis.tracks.first(where: { $0.language == .eng })
            {
                let ext = format.fileExtension
                let stemURL = outputURL.deletingPathExtension()
                let baseName = stemURL.lastPathComponent
                let enmURL: URL
                if baseName.lowercased().hasSuffix(".enm") {
                    enmURL = outputURL
                } else {
                    enmURL = parentDir.appending(path: "\(baseName).enm.\(ext)", directoryHint: .notDirectory)
                }

                try ExportFileSafety.validate(enmURL == outputURL ? [enmURL] : [outputURL, enmURL], protecting: inputs)
                var paths: [String] = []
                if enmURL != outputURL {
                    try SubtitleExporter.writeUTF8(render(engTrack.cues), to: outputURL, directoryPath: parentDir.path, protecting: inputs)
                    paths.append(outputURL.path)
                }
                try SubtitleExporter.writeUTF8(render(enmTrack.cues), to: enmURL, directoryPath: parentDir.path, protecting: inputs)
                paths.append(enmURL.path)
                return paths
            }
        }

        let rendered = render(cues)
        try SubtitleExporter.writeUTF8(rendered, to: outputURL, directoryPath: parentDir.path, protecting: inputs)
        return [outputURL.path]
    }

    private static func exportableCue(from cue: SubCompareCue) -> ExportableSubtitleCue {
        ExportableSubtitleCue(
            index: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            zone: cue.isTopZone ? .top : .bottom,
            text: cue.text,
            isItalic: cue.isItalic,
            isTypeset: isTypesetStyle(cue.styleName),
            typesetCategory: isTypesetStyle(cue.styleName) ? (cue.styleName ?? "sign") : "",
            speakerLabel: cue.actorName ?? ""
        )
    }

    private static func isTypesetStyle(_ styleName: String?) -> Bool {
        guard let style = styleName?.lowercased() else { return false }
        return style.contains("sign") || style.contains("typeset") || style.contains("title")
    }

    private static func applyCustomMaxCPS(
        to baseIssues: [SubtitleQCIssue],
        cues: [SubtitleQCCueInput],
        maxCPS: Double,
        enabled: Bool
    ) -> [SubtitleQCIssue] {
        guard enabled else { return baseIssues }
        var filtered = baseIssues.filter { $0.category != .readingSpeed }
        let errorCPS = max(maxCPS + 6.0, SubtitleQCLinter.errorCPSThreshold)

        for cue in cues where !cue.isNoise && !cue.isTypeset {
            let durationMs = cue.endMs - cue.startMs
            let visibleLines = SubtitleQCLinter.extractVisibleLines(from: cue.text)
            let visibleCharCount = visibleLines.reduce(0) { $0 + $1.count }
            guard durationMs > 0, visibleCharCount > 0 else { continue }
            let cps = Double(visibleCharCount) / (Double(durationMs) / 1_000.0)
            let tc = "\(formatShortTimecode(cue.startMs)) → \(formatShortTimecode(cue.endMs))"
            if cps > errorCPS {
                filtered.append(
                    SubtitleQCIssue(
                        id: "qc-cps-err-\(cue.id.uuidString)",
                        severity: .error,
                        category: .readingSpeed,
                        cueIndex: cue.index,
                        cueID: cue.id,
                        timecodeLabel: tc,
                        summary: "Extreme reading speed (> \(String(format: "%.1f", errorCPS)) CPS)",
                        measuredValue: String(format: "%.1f CPS", cps)
                    )
                )
            } else if cps > maxCPS {
                filtered.append(
                    SubtitleQCIssue(
                        id: "qc-cps-warn-\(cue.id.uuidString)",
                        severity: .warning,
                        category: .readingSpeed,
                        cueIndex: cue.index,
                        cueID: cue.id,
                        timecodeLabel: tc,
                        summary: "Fast reading speed (> \(String(format: "%.1f", maxCPS)) CPS)",
                        measuredValue: String(format: "%.1f CPS", cps)
                    )
                )
            }
        }

        filtered.sort { lhs, rhs in
            if lhs.severity != rhs.severity { return lhs.severity == .error }
            if lhs.cueIndex != rhs.cueIndex { return lhs.cueIndex < rhs.cueIndex }
            return lhs.id < rhs.id
        }
        return filtered
    }

    private static func formatShortTimecode(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let totalSec = clamped / 1000
        let minutes = totalSec / 60
        let seconds = totalSec % 60
        let tenths = (clamped % 1000) / 100
        return String(format: "%02d:%02d.%d", minutes, seconds, tenths)
    }

    private static func decodeText(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        if let latin1 = String(data: data, encoding: .isoLatin1) { return latin1 }
        return String(decoding: data, as: UTF8.self)
    }

    private static func encodeJSONSuccess<T: Encodable>(_ value: T) -> MLSCLIExecutionResult {
        encodeJSONResult(value, exitCode: .success)
    }

    private static func encodeJSONResult<T: Encodable>(_ value: T, exitCode: MLSCLIExitCode) -> MLSCLIExecutionResult {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8)
        else {
            return MLSCLIExecutionResult(exitCode: .error, stderr: "Failed to encode JSON output.\n")
        }
        return MLSCLIExecutionResult(exitCode: exitCode, stdout: text + "\n")
    }
}

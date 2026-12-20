import AppIntents
import Foundation
import MultiLockOnSystemKit

// MARK: - Non-AI Deterministic macOS Shortcuts (12-16b)

/// Subtitle export format choice exposed to macOS Shortcuts (`AppIntents`).
nonisolated enum SubtitleShortcutFormat: String, AppEnum, Sendable {
    case ass
    case srt
    case vtt

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Subtitle Format")
    }

    static var caseDisplayRepresentations: [SubtitleShortcutFormat: DisplayRepresentation] {
        [
            .ass: DisplayRepresentation(title: "ASS (.ass)"),
            .srt: DisplayRepresentation(title: "SRT (.srt)"),
            .vtt: DisplayRepresentation(title: "WebVTT (.vtt)"),
        ]
    }

    var exportFormat: SubtitleExportFormat {
        switch self {
        case .ass: .ass
        case .srt: .srt
        case .vtt: .vtt
        }
    }
}

/// Deterministic, non-AI Shortcut action running `SubtitleQCLinter` over a local subtitle file.
struct RunSubtitleQCLintIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "Run Subtitle QC Lint" }
    nonisolated static var description: IntentDescription {
        IntentDescription(
            "Lints a local .ass, .srt, or .vtt subtitle file using Multi Lock-on System's offline SubtitleQCLinter.",
            categoryName: "Subtitles"
        )
    }
    nonisolated static var openAppWhenRun: Bool { false }

    @Parameter(title: "Subtitle File")
    var subtitleFile: IntentFile

    @Parameter(title: "Maximum CPS", default: 22.0)
    var maxCPS: Double

    nonisolated init() {}

    init(subtitleFile: IntentFile, maxCPS: Double = 22.0) {
        self.subtitleFile = subtitleFile
        self.maxCPS = maxCPS
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let fileURL = subtitleFile.fileURL
        let data = subtitleFile.data
        let filename = subtitleFile.filename
        let limitCPS = maxCPS
        let summary = try await BackgroundIO.run {
            try Self.runLint(fileURL: fileURL, data: data, filename: filename, maxCPS: limitCPS)
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }

    nonisolated static func runLint(
        fileURL: URL?,
        data: Data,
        filename: String,
        maxCPS: Double = 22.0
    ) throws -> String {
        if let fileURL {
            let result = MLSCLICommandEngine.run(arguments: [
                "qc",
                fileURL.path,
                "--max-cps",
                String(format: "%.1f", max(1.0, maxCPS)),
            ])
            guard result.exitCode == .success else {
                throw NSError(
                    domain: "com.mobiusgt.multi-lock-on-system.intents",
                    code: Int(result.exitCode.rawValue),
                    userInfo: [NSLocalizedDescriptionKey: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)]
                )
            }
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let content = String(decoding: data, as: UTF8.self)
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        let cues = SubtitleFileParser.parse(content: content, formatHint: ext)
        let inputs = cues.map { cue in
            SubtitleQCCueInput(
                id: cue.id,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zone: cue.isTopZone ? .top : .bottom,
                text: cue.rawText.isEmpty ? cue.text : cue.rawText,
                styleName: cue.styleName
            )
        }
        let styles = (ext == "ass" || ext == "ssa") ? SubtitleQCLinter.styleNames(inASS: content) : nil
        let report = SubtitleQCLinter.lint(cues: inputs, availableStyleNames: styles)
        return "QC Summary for \(filename): \(inputs.count) cues, \(report.errorCount) errors, \(report.warningCount) warnings"
    }
}

/// Deterministic, non-AI Shortcut action converting a subtitle file between `.ass`, `.srt`, and `.vtt`
/// (preserving `enm` sidecar filenames when honorifics output is requested).
struct ConvertSubtitleFormatIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "Convert Subtitle Format" }
    nonisolated static var description: IntentDescription {
        IntentDescription(
            "Converts a local .ass, .srt, or .vtt subtitle file offline via SubtitleExporter, with optional enm honorifics sidecar output.",
            categoryName: "Subtitles"
        )
    }
    nonisolated static var openAppWhenRun: Bool { false }

    @Parameter(title: "Subtitle File")
    var subtitleFile: IntentFile

    @Parameter(title: "Target Format", default: .vtt)
    var format: SubtitleShortcutFormat

    @Parameter(title: "Output File Path")
    var outputPath: String

    @Parameter(title: "Include Honorifics (enm) Sidecar", default: false)
    var includeHonorificsENM: Bool

    nonisolated init() {}

    init(
        subtitleFile: IntentFile,
        format: SubtitleShortcutFormat,
        outputPath: String,
        includeHonorificsENM: Bool = false
    ) {
        self.subtitleFile = subtitleFile
        self.format = format
        self.outputPath = outputPath
        self.includeHonorificsENM = includeHonorificsENM
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let sourceURL = subtitleFile.fileURL else {
            throw SubtitleExportError.writeFailed(fileName: subtitleFile.filename, reason: "Provide a file on disk.")
        }
        let targetFormat = format.exportFormat
        let destination = URL(fileURLWithPath: outputPath)
        let includeENM = includeHonorificsENM
        let written = try await BackgroundIO.run {
            try MLSCLICommandEngine.exportSubtitleFile(
                from: sourceURL,
                format: targetFormat,
                to: destination,
                honorificsENM: includeENM
            )
        }
        let summary = "Exported \(written.count) file(s): \(written.joined(separator: ", "))"
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

/// Deterministic, non-AI Shortcut action verifying a `.mlosarchive` backup's SHA-256 manifest offline.
struct VerifyProjectArchiveIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "Verify Project Archive" }
    nonisolated static var description: IntentDescription {
        IntentDescription(
            "Verifies the SHA-256 manifest and Zip-Slip/Zip-Bomb safety of a .mlosarchive project backup offline.",
            categoryName: "Archives"
        )
    }
    nonisolated static var openAppWhenRun: Bool { false }

    @Parameter(title: "Project Archive (.mlosarchive)")
    var archiveFile: IntentFile

    nonisolated init() {}

    init(archiveFile: IntentFile) {
        self.archiveFile = archiveFile
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let archiveURL = archiveFile.fileURL else {
            throw ProjectArchiveError.invalidDestination
        }
        let summary = try await BackgroundIO.run {
            let preview = try ProjectArchiveEngine.inspect(archiveURL: archiveURL)
            let m = preview.manifest
            return "Verified \(archiveURL.lastPathComponent): \(m.projectTitle) — \(m.cueCount) cues, \(m.checkpointCount) checkpoints, \(m.theaterQCNoteCount) Theater QC notes, \(m.translatorNoteCount) translator notes."
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

/// Deterministic, non-AI Shortcut action writing the bundled 100% original CC0 sample bundle to disk.
struct CreateCC0SampleBundleIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "Create CC0 Sample Bundle" }
    nonisolated static var description: IntentDescription {
        IntentDescription(
            "Writes Multi Lock-on System's 100% original CC0 sample subtitle, preset, and license bundle into a local folder offline.",
            categoryName: "Subtitles"
        )
    }
    nonisolated static var openAppWhenRun: Bool { false }

    @Parameter(title: "Output Folder Path")
    var outputFolderPath: String

    nonisolated init() {}

    init(outputFolderPath: String) {
        self.outputFolderPath = outputFolderPath
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let folderURL = URL(fileURLWithPath: outputFolderPath, isDirectory: true)
        let summary = try await BackgroundIO.run {
            let result = try BundledSampleProjectEngine.writeSampleBundle(to: folderURL)
            return "Created CC0 sample bundle (\(result.cueCount) cues) in \(result.outputDirectory)"
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

/// Registers deterministic, non-AI Multi Lock-on System actions in macOS Shortcuts.app.
nonisolated struct MLSAppShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RunSubtitleQCLintIntent(),
            phrases: [
                "Run subtitle QC in \(.applicationName)",
                "Lint subtitles with \(.applicationName)",
            ],
            shortTitle: "Run Subtitle QC",
            systemImageName: "checkmark.shield"
        )
        AppShortcut(
            intent: ConvertSubtitleFormatIntent(),
            phrases: [
                "Convert subtitles in \(.applicationName)",
            ],
            shortTitle: "Convert Subtitles",
            systemImageName: "arrow.triangle.2.circlepath"
        )
        AppShortcut(
            intent: VerifyProjectArchiveIntent(),
            phrases: [
                "Verify project archive in \(.applicationName)",
            ],
            shortTitle: "Verify Archive",
            systemImageName: "archivebox"
        )
        AppShortcut(
            intent: CreateCC0SampleBundleIntent(),
            phrases: [
                "Create CC0 sample project in \(.applicationName)",
            ],
            shortTitle: "Create CC0 Sample",
            systemImageName: "doc.badge.plus"
        )
    }
}

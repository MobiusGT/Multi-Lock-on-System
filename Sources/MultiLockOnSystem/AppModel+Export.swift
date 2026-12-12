import Foundation
import MultiLockOnSystemKit
import SwiftData

/// A dedicated read context is created off the main actor, after flushing the editor.
/// SwiftData objects are consumed where they were fetched. Only values leave the actor.
@ModelActor
private actor ExportCueReader {
    func read(jobUID: UUID) throws -> ExportCueTable {
        try Task.checkCancellation()
        let descriptor = FetchDescriptor<SubtitleCue>(
            predicate: #Predicate { $0.jobUID == jobUID }, sortBy: [SortDescriptor(\.index)]
        )
        let cues = try modelContext.fetch(descriptor)
        try Task.checkCancellation()
        let table = ExportCueTable(cues)
        try Task.checkCancellation()
        return table
    }
}

extension ExportableSubtitleCue {
    /// Snapshot synchronously on the model's owning actor (editor or export reader).
    nonisolated init(record cue: SubtitleCue) {
        let lowText = !cue.engineBText.isEmpty && Stage2ConfidenceTier(score: cue.stage2Confidence) == .low
        self.init(
            index: cue.index, startMs: cue.startMs, endMs: cue.endMs,
            zone: cue.zoneRaw == "top" ? .top : .bottom, text: cue.editedText,
            isItalic: cue.isItalic, isDualSpeaker: cue.isDualSpeaker, secondaryText: cue.secondaryText,
            isNoise: cue.isNoise, isTypeset: cue.isTypeset, typesetCategory: cue.typesetCategory,
            textColorHex: cue.textColorHex, typesetBounds: cue.typesetBounds, speakerLabel: cue.sttSpeakerLabel,
            hasLowTextConfidence: lowText, lowTextConfidenceReason: lowText ? "Low Stage 2 text confidence." : nil,
            hasLowTimingConfidence: cue.hasLowTimingConfidence, timingWarningReason: cue.timingWarningReason,
            userModifiedText: cue.userModifiedText, userModifiedTiming: cue.userModifiedTiming,
            userApprovedText: cue.userApprovedText, userApprovedTiming: cue.userApprovedTiming
        )
    }
}

nonisolated struct ExportCueTable: Sendable {
    var cues: [ExportableSubtitleCue] = []
    var inputs: [SubtitleQCCueInput] = []
    var exportable = 0
    var noise = 0
    var typeset = 0

    init(_ records: [SubtitleCue]) {
        cues.reserveCapacity(records.count)
        inputs.reserveCapacity(records.count)
        for cue in records {
            if Task.isCancelled { break }
            let value = ExportableSubtitleCue(record: cue)
            cues.append(value)
            inputs.append(SubtitleQCCueInput(id: cue.uid, exportable: value))
            if cue.isNoise { noise += 1; continue }
            if cue.isTypeset { typeset += 1 }
            if !cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { exportable += 1 }
        }
    }

    init(rows: [SubCompareRow], cues: [ExportableSubtitleCue]) {
        self.cues = cues
        exportable = cues.count
        inputs = rows.map { row in
            SubtitleQCCueInput(
                id: row.id, index: row.rowIndex, startMs: row.masterStartMs, endMs: row.masterEndMs,
                zone: row.masterIsTopZone ? .top : .bottom, text: row.masterText, isTypeset: false, isNoise: false
            )
        }
    }
}

/// Immutable inputs for a sheet refresh. No live models, views or manager references.
nonisolated struct ExportContext: Sendable {
    let id: UUID
    let isComparison: Bool
    let sourcePath: String
    let mediaPath: String
    let trackPath: String?
    let revisions: [TranslationRevisionEntry]
    let chapters: [MediaChapter]
    let opening: String?
    let ending: String?
    var options: SubtitleExportOptions
    var table: ExportCueTable
    var templates: [MatchedChapterTemplate] = []
    var muxSource: URL?
    var writableParent: URL?
    var directory: URL?

    func stem(for format: SubtitleExportFormat) -> String {
        if isComparison {
            let title = options.title
            return SubtitleExporter.baseFilenameStem(
                forVideoPath: mediaPath.isEmpty && !format.isStandalone ? (trackPath ?? "") : mediaPath,
                fallbackTitle: title.isEmpty ? "master_subtitles" : (format.isStandalone ? title : "\(title)_master")
            )
        }
        return SubtitleExporter.baseFilenameStem(
            forVideoPath: format.isStandalone ? mediaPath : sourcePath, fallbackTitle: options.title
        )
    }

    @concurrent
    func prepare(container: ModelContainer) async throws -> ExportContext {
        var snapshot = self
        if !isComparison {
            let reader = ExportCueReader(modelContainer: container)
            snapshot.table = try await reader.read(jobUID: id)
        }
        try Task.checkCancellation()
        snapshot.templates = ChapterHelper.matchedTemplates(
            chapters: chapters, openingTemplatePath: opening, endingTemplatePath: ending
        )
        let fm = FileManager.default
        if !mediaPath.isEmpty, fm.fileExists(atPath: mediaPath) {
            snapshot.muxSource = URL(fileURLWithPath: mediaPath)
        }
        if !sourcePath.isEmpty {
            let parent = URL(fileURLWithPath: sourcePath).deletingLastPathComponent()
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue {
                if fm.isWritableFile(atPath: parent.path) { snapshot.writableParent = parent }
                if !isComparison || snapshot.writableParent != nil { snapshot.directory = parent }
            }
        }
        if snapshot.directory == nil, let trackPath {
            let parent = URL(fileURLWithPath: trackPath).deletingLastPathComponent()
            if fm.isWritableFile(atPath: parent.path) { snapshot.directory = parent }
        }
        if snapshot.directory == nil {
            snapshot.directory = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        }
        return snapshot
    }

    func write(to directory: URL, format: SubtitleExportFormat) throws -> SubtitleExportResult {
        try Task.checkCancellation()
        if format.isStandalone {
            return try SubtitleExporter.exportStandalone(
                cues: table.cues, stem: stem(for: format), to: directory, format: format, options: options
            )
        }
        return try SubtitleExporter.export(
            cues: table.cues, revisions: revisions, stem: stem(for: format), to: directory, options: options, format: format
        )
    }

    @concurrent
    func export(to directory: URL, format: SubtitleExportFormat, injectTemplates: Bool,
                purgeCache: StageCacheManager?) async throws -> SubtitleExportResult {
        try Task.checkCancellation()
        var request = self
        if injectTemplates {
            request.options.extraASSBundles = templates.compactMap {
                ChapterHelper.loadTemplateBundle(fromPath: $0.templatePath, offsetMs: $0.chapter.startMs)
            }
        }
        let result = try request.write(to: directory, format: format)
        if let purgeCache, !isComparison, !Task.isCancelled { _ = purgeCache.purgeHeavyCache(for: id) }
        return result
    }
}

nonisolated struct ExportPreflight: Sendable {
    var check = 0
    var timing = 0
    var cueCount = 0
    var templateStatus = ""
    var fonts: [ASSFontInspector.Result] = []
    var summary = ""
}

extension ExportContext {
    @concurrent
    func preflight(style: ASSStyleOptions, cleanup: SubtitleCleanupOptions, includeASS: Bool,
                   injectTemplates: Bool) async throws -> ExportPreflight {
        var report = ExportPreflight()
        try Task.checkCancellation()
        let prepared = SubtitleExporter.preparedCues(table.cues, cleanup: cleanup)
        report.cueCount = prepared.count
        var edits: [String] = []
        for cue in prepared {
            try Task.checkCancellation()
            if cue.hasLowTextConfidence && !(cue.userModifiedText || cue.userApprovedText) { report.check += 1 }
            if cue.hasLowTimingConfidence && !(cue.userModifiedTiming || cue.userApprovedTiming) { report.timing += 1 }
            guard cue.userModifiedText || cue.userModifiedTiming else { continue }
            var parts: [String] = []
            if cue.userModifiedTiming {
                parts.append("\(SRTExporter.formatTimestamp(cue.startMs)) → \(SRTExporter.formatTimestamp(cue.endMs))")
            }
            if cue.userModifiedText {
                let text = [cue.text, cue.isDualSpeaker ? cue.secondaryText : ""].filter { !$0.isEmpty }.joined(separator: " / ")
                parts.append(text.split(whereSeparator: \.isNewline).joined(separator: " "))
            }
            edits.append("- #\(cue.index)  \(parts.joined(separator: " · "))")
        }
        report.summary = edits.joined(separator: "\n")
        guard includeASS else {
            report.templateStatus = "OP/ED requires ASS"
            return report
        }
        var draft = options
        draft.assStyle = style
        func load(_ kind: MediaChapterKind, configured: Bool) -> String {
            guard configured else { return "unset" }
            guard injectTemplates else { return "off" }
            guard let match = templates.first(where: { $0.chapter.kind == kind }),
                  let bundle = ChapterHelper.loadTemplateBundle(fromPath: match.templatePath, offsetMs: match.chapter.startMs)
            else { return "unmatched or unreadable" }
            draft.extraASSBundles.append(bundle)
            return "ready"
        }
        let op = load(.opening, configured: opening != nil)
        let ed = load(.ending, configured: ending != nil)
        report.templateStatus = "OP \(op) · ED \(ed)"
        try Task.checkCancellation()
        report.fonts = try await ASSFontInspector.inspect(ass: ASSExporter.render(prepared, options: draft))
        return report
    }
}

extension AppModel {
    func makeExportContext(jobUID: UUID? = nil, comparison: Bool = false) throws -> ExportContext {
        guard flushPendingCueEdits() else {
            throw SubtitleExportError.writeFailed(fileName: "Subtitle edits", reason: extractionErrorMessage ?? "")
        }
        if comparison {
            let preset = resolvedSubComparePreset()
            let path = subCompareVideoURL?.path ?? ""
            return ExportContext(
                id: subCompareSessionID, isComparison: true, sourcePath: path, mediaPath: path,
                trackPath: subCompareTracks.compactMap(\.sourcePath).first,
                revisions: makeSubCompareReleaseNoteEntries(), chapters: subCompareChapters,
                opening: preset?.openingTemplateASSPath, ending: preset?.endingTemplateASSPath,
                options: SubtitleExportOptions(
                    videoWidth: subCompareVideoWidth, videoHeight: subCompareVideoHeight,
                    title: subCompareSessionTitle, presetName: preset?.name ?? "Master Comparison",
                    sourceLanguage: preset?.sourceLanguage ?? "jpn", assStyle: preset?.assStyleOptions ?? .default,
                    assStyleMerge: resolvedSubCompareASSStyleMerge()
                ),
                table: ExportCueTable(rows: subCompareRows, cues: makeSubCompareExportableCues())
            )
        }
        let target = if let jobUID { fetchJob(uid: jobUID) } else { activeExportJob() }
        guard let job = target else { throw SubtitleExportError.noExportableCues }
        let preset = resolvedPreset(for: job)
        return ExportContext(
            id: job.uid, isComparison: false, sourcePath: job.sourcePath, mediaPath: job.effectiveMediaPath,
            trackPath: nil, revisions: job.translationRevisions, chapters: job.probedChapters,
            opening: preset?.openingTemplateASSPath, ending: preset?.endingTemplateASSPath,
            options: SubtitleExportOptions(
                videoWidth: job.videoWidth, videoHeight: job.videoHeight, title: job.title,
                presetName: job.presetName, sourceLanguage: preset?.sourceLanguage ?? "jpn",
                assStyle: preset?.assStyleOptions ?? .default
            ),
            table: ExportCueTable([])
        )
    }

    /// Synchronous compatibility entry points for the isolated app self-test.
    /// The export sheet and batch queue both await ExportContext.export.
    @discardableResult
    func exportJobSubtitles(
        for jobUID: UUID,
        to directory: URL,
        includeSRT: Bool = true,
        includeASS: Bool = true,
        includeReleaseNotes: Bool = false,
        styleOverride: ASSStyleOptions? = nil,
        extraASSBundles: [ASSNonDialogueBundle] = [],
        format: SubtitleExportFormat = .combined
    ) throws -> SubtitleExportResult {
        var context = try makeExportContext(jobUID: jobUID)
        context.table = ExportCueTable(fetchCues(for: jobUID))
        context.options.exportSRT = includeSRT
        context.options.exportASS = includeASS
        context.options.exportReleaseNotes = includeReleaseNotes
        context.options.assStyle = styleOverride ?? context.options.assStyle
        context.options.extraASSBundles = extraASSBundles
        let result = try context.write(to: directory, format: format)
        if autoPurgeHeavyCacheAfterExport {
            _ = stageCache.purgeHeavyCache(for: jobUID)
            cacheRevision &+= 1
        }
        return result
    }

    @discardableResult
    func exportSubCompareMaster(
        to directory: URL,
        includeSRT: Bool = true,
        includeASS: Bool = true,
        includeReleaseNotes: Bool = false,
        styleOverride: ASSStyleOptions? = nil,
        extraASSBundles: [ASSNonDialogueBundle] = [],
        format: SubtitleExportFormat = .combined
    ) throws -> SubtitleExportResult {
        var context = try makeExportContext(comparison: true)
        guard !context.table.cues.isEmpty else { throw SubtitleExportError.noExportableCues }
        context.options.exportSRT = includeSRT
        context.options.exportASS = includeASS
        context.options.exportReleaseNotes = includeReleaseNotes
        context.options.assStyle = styleOverride ?? context.options.assStyle
        context.options.extraASSBundles = extraASSBundles
        return try context.write(to: directory, format: format)
    }
}

import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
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
        let lowText = !cue.engineBText.isEmpty && Stage2ConfidenceTier(score: cue.textConfidence) == .low
        self.init(
            index: cue.index, startMs: cue.startMs, endMs: cue.endMs,
            zone: cue.zoneRaw == "top" ? .top : .bottom, text: cue.editedText,
            isItalic: cue.isItalic, isDualSpeaker: cue.isDualSpeaker, secondaryText: cue.secondaryText,
            isNoise: cue.isNoise, isTypeset: cue.isTypeset, typesetCategory: cue.typesetCategory,
            textColorHex: cue.textColorHex, typesetBounds: cue.typesetBounds, speakerLabel: cue.sttSpeakerLabel,
            hasLowTextConfidence: lowText, lowTextConfidenceReason: lowText ? "Low Stage 2 text confidence." : nil,
            hasLowTimingConfidence: cue.hasLowTimingConfidence, timingWarningReason: cue.timingWarningReason,
            userModifiedText: cue.userModifiedText, userModifiedTiming: cue.userModifiedTiming,
            userApprovedText: cue.userApprovedText, userApprovedTiming: cue.userApprovedTiming,
            isSign: cue.isTaggedSign, signComment: cue.signComment, song: cue.song, frameTiming: cue.frameTiming,
            karaoke: cue.karaoke, cueID: cue.uid, importedASS: cue.importedASSState,
            foreignReferenceText: cue.foreignReferenceText
        )
    }
}

extension SubtitleQCCueInput {
    /// One cue as every quality check sees it, with its locks and dismissed warnings.
    nonisolated init(record cue: SubtitleCue) {
        self.init(
            id: cue.uid, exportable: ExportableSubtitleCue(record: cue), locks: cue.cueLocks,
            dismissedRuleIDs: cue.dismissedHygieneRuleIDs
        )
    }
}

/// 12-9b Stage 2.5 honorific evidence stored on a cue (`SubtitleCue.sttHonorificsJSON`).
/// `english` is the policy-applied STT English the spans were computed against.
nonisolated struct CueHonorificEvidence: Codable, Equatable, Sendable {
    var english: String
    var withHonorifics: String
    var spans: [WorkerHonorificSpan]

    init?(_ aligned: AlignedSTTContext) {
        guard !aligned.honorificSpans.isEmpty, !aligned.englishWithHonorifics.isEmpty else { return nil }
        english = aligned.english
        withHonorifics = aligned.englishWithHonorifics
        spans = aligned.honorificSpans
    }

    init?(json: String) {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = value
    }

    func encoded() -> String? {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Attach evidence only while the exported text is still the Stage 2.5 English it describes.
    /// OCR text, user edits, merges and splits fall back to visible-text detection.
    static func exportCue(_ cue: ExportableSubtitleCue, id: String, json: String) -> HonorificsExportCue {
        guard let evidence = CueHonorificEvidence(json: json),
              cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
                == evidence.english.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return HonorificsExportCue(cue, id: id) }
        return HonorificsExportCue(cue, id: id, englishWithHonorifics: evidence.withHonorifics,
                                   honorificSpans: evidence.spans)
    }
}

nonisolated struct ExportCueTable: Sendable {
    var cues: [ExportableSubtitleCue] = []
    /// Mirrors `cues` one-to-one for the dual `eng` / `enm` analysis.
    var honorifics: [HonorificsExportCue] = []
    /// 12-20b-1 mirrors `cues` one-to-one for the Signs & Songs Track Builder.
    var trackBuilderInputs: [TrackBuilderCueInput] = []
    var inputs: [SubtitleQCCueInput] = []
    var chapterCues: [WorkerChapterCueInput] = []
    /// 12-15b-1 canonical snapshots saved into `EpisodeExportRecord` and hashed for `subtitleRevision`.
    var checkpointCues: [CheckpointCueSnapshot] = []
    var exportable = 0
    var noise = 0
    var signs = 0

    var subtitleRevision: Int {
        EpisodeExportRecord.computeSubtitleRevision(cues: checkpointCues)
    }

    init(_ records: [SubtitleCue]) {
        cues.reserveCapacity(records.count)
        honorifics.reserveCapacity(records.count)
        trackBuilderInputs.reserveCapacity(records.count)
        inputs.reserveCapacity(records.count)
        chapterCues.reserveCapacity(records.count)
        checkpointCues.reserveCapacity(records.count)
        for cue in records {
            if Task.isCancelled { break }
            var value = ExportableSubtitleCue(record: cue)
            value.sttOriginal = cue.sttOriginal
            value.sttRomanized = cue.sttRomanized
            value.sttEnglish = cue.sttEnglish
            value.cueLocks = cue.cueLocks
            value.isBookmarked = cue.isBookmarked
            cues.append(value)
            let honCue = CueHonorificEvidence.exportCue(value, id: cue.uid.uuidString, json: cue.sttHonorificsJSON)
            honorifics.append(honCue)
            trackBuilderInputs.append(
                TrackBuilderCueInput(
                    id: cue.uid,
                    cue: value,
                    isForced: cue.isForced,
                    sttJapanese: cue.sttOriginal,
                    romajiText: cue.sttRomanized,
                    englishWithHonorifics: honCue.englishWithHonorifics,
                    honorificSpans: honCue.honorificSpans
                )
            )
            inputs.append(SubtitleQCCueInput(
                id: cue.uid, exportable: value, locks: cue.cueLocks, dismissedRuleIDs: cue.dismissedHygieneRuleIDs
            ))
            checkpointCues.append(
                CheckpointCueSnapshot(
                    id: cue.uid,
                    index: cue.index,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    text: cue.editedText,
                    secondaryText: cue.secondaryText,
                    isItalic: cue.isItalic,
                    zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom,
                    isTypeset: cue.isTypeset,
                    isNoise: cue.isNoise,
                    isVerified: cue.isVerified,
                    textApproved: cue.userApprovedText,
                    timingApproved: cue.userApprovedTiming,
                    speakerLabel: cue.sttSpeakerLabel,
                    textModified: cue.userModifiedText,
                    timingModified: cue.userModifiedTiming,
                    isSign: cue.isTaggedSign,
                    signComment: cue.signComment,
                    song: cue.song,
                    frameTiming: cue.frameTiming,
                    karaoke: cue.karaoke
                )
            )
            if cue.isNoise { noise += 1; continue }
            if cue.isSign { signs += 1 }
            let trimmedText = cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedText.isEmpty { exportable += 1 }
            if !trimmedText.isEmpty || !cue.sttOriginal.isEmpty || !cue.sttRomanized.isEmpty {
                chapterCues.append(
                    WorkerChapterCueInput(
                        startMs: cue.startMs,
                        endMs: cue.endMs,
                        text: trimmedText,
                        sttOriginal: cue.sttOriginal,
                        sttRomaji: cue.sttRomanized
                    )
                )
            }
        }
    }

    /// QC inputs for Master rows, shared by the export sheet and Sub Compare's QC Fix-It.
    static func qcInputs(rows: [SubCompareRow]) -> [SubtitleQCCueInput] {
        rows.map { row in
            SubtitleQCCueInput(
                id: row.id, index: row.rowIndex, startMs: row.masterStartMs, endMs: row.masterEndMs,
                zone: row.masterIsTopZone ? .top : .bottom, text: row.masterText, isTypeset: false, isNoise: false,
                locks: row.cueLocks
            )
        }
    }

    init(rows: [SubCompareRow], cues: [ExportableSubtitleCue]) {
        var cues = cues
        // 12-13: `makeSubCompareExportableCues` keeps rows with visible Master text, in order.
        let exported = rows.filter { !$0.masterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if exported.count == cues.count {
            for (index, row) in exported.enumerated() {
                cues[index].cueID = row.id
                cues[index].sttOriginal = row.originalCC
                cues[index].sttRomanized = row.romaji
                cues[index].sttEnglish = row.aiTranslation
                cues[index].cueLocks = row.cueLocks
                cues[index].isBookmarked = row.isBookmarked
            }
            honorifics = zip(exported, cues).map { row, cue in
                guard let evidence = row.applicableHonorificEvidence else {
                    return HonorificsExportCue(cue, id: row.id.uuidString)
                }
                return HonorificsExportCue(cue, id: row.id.uuidString, englishWithHonorifics: evidence.englishWithHonorifics,
                                           honorificSpans: evidence.spans)
            }
            trackBuilderInputs = zip(exported, cues).map { row, cue in
                let evidence = row.applicableHonorificEvidence
                return TrackBuilderCueInput(
                    id: row.id,
                    cue: cue,
                    sttJapanese: row.originalCC,
                    romajiText: row.romaji,
                    englishWithHonorifics: evidence?.englishWithHonorifics,
                    honorificSpans: evidence?.spans ?? []
                )
            }
        } else {
            honorifics = cues.map { HonorificsExportCue($0) }
            trackBuilderInputs = cues.map { TrackBuilderCueInput(cue: $0) }
        }
        self.cues = cues
        exportable = cues.count
        inputs = Self.qcInputs(rows: rows)
        checkpointCues = rows.map { row in
            CheckpointCueSnapshot(
                id: row.id,
                index: row.rowIndex,
                startMs: row.masterStartMs,
                endMs: row.masterEndMs,
                text: row.masterText,
                isItalic: row.masterIsItalic,
                zone: row.masterIsTopZone ? .top : .bottom,
                isVerified: row.isReviewed,
                textApproved: row.userApprovedText,
                timingApproved: row.userApprovedTiming,
                speakerLabel: row.speakerLabel,
                textModified: row.userModifiedText,
                timingModified: row.userModifiedTiming
            )
        }
        chapterCues = rows.compactMap { row in
            let text = row.masterText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty || !row.originalCC.isEmpty || !row.romaji.isEmpty else { return nil }
            return WorkerChapterCueInput(
                startMs: row.masterStartMs,
                endMs: row.masterEndMs,
                text: text,
                sttOriginal: row.originalCC,
                sttRomaji: row.romaji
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
    let chapters: [MultiLockOnSystemKit.MediaChapter]
    let hasOrderedChapters: Bool
    let durationMs: Int
    let honorificsPolicy: String
    let glossary: [WorkerGlossaryTerm]
    /// 12-9b local honorifics analysis inputs. Custom rules are read live from the preset in the sheet.
    let presetUID: UUID?
    let glossaryEntries: [ShowGlossaryEntry]
    let sceneBoundaries: [SceneCutBoundary]
    let sceneCutsCacheDirectory: URL?
    let opening: String?
    let ending: String?
    var options: SubtitleExportOptions
    var table: ExportCueTable
    var resolvedSceneBoundaries: [SceneCutBoundary] = []
    var templates: [MatchedChapterTemplate] = []
    var muxSource: URL?
    var writableParent: URL?
    var directory: URL?
    /// S-057 karaoke synthesized in the Karaoke workspace, merged via `extraASSBundles` when included.
    var karaoke: KaraokeMergeSnapshot?
    /// FontCollector search folders: OP/ED template folders and a `fonts` folder beside the source.
    var fontDirectories: [String] = []
    /// 12-15a Theater QC notes appended to `_release_notes.md` when `includeTheaterQCNotes` is on.
    var theaterQCStore: TheaterQCNoteStore?
    var includeTheaterQCNotes = false
    /// 12-18 Theater QC notes logged for this job or session, read in `prepare`.
    var theaterQCNoteCount = 0
    /// 12-15b-1 persisted export record store under `Projects/<id>/export_history/`.
    var exportRecordStore: EpisodeExportRecordStore?
    /// 12-15b-1 optional Show Preset filename template (`nil` uses legacy MLS naming).
    var filenameTemplate: ExportFilenameTemplate?
    /// 12-15b-2 source container metadata for staged MKV master verification.
    var sourceVideoInfo: ProbedMediaInfo?
    /// 12-15b-2 custom Show Preset honorifics included in `MasteringFingerprint`.
    var customHonorifics: [CustomHonorificRule] = []
    /// 12-20b-1 persisted manual per-cue inclusion/exclusion overrides for the Signs & Songs Track Builder.
    var trackCueOverrides: [TrackCueInclusionOverride] = []
    /// 19d-3b: where the songs of the episode are saved. Nil when `options` has them already.
    var songStore: ZGMFXLocalStore?

    /// The songs are part of every `.ass` of the episode, in place of the lines that they show.
    mutating func readSongs() {
        guard let store = songStore else { return }
        options.importedKaraoke = store.loadKaraokeState(jobUID: id)?.importedBlocks ?? []
        songStore = nil
    }
    /// 12-21c-2 cue-attached Translator Notes store under `Projects/<id>/translator_notes/notes.json`.
    var translatorNotesStore: TranslatorNotesStore?

    var approvedDestinations: [String]?
    var additionalInputPaths: [String] = []
    var protectedInputs: [URL] {
        let paths = additionalInputPaths + [sourcePath, mediaPath, trackPath ?? "", muxSource?.path ?? ""]
        return Set(paths).filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0) }
    }

    /// Builds a deterministic Kit `MasteringExportPlan` for filename preview, collision checks, and writing.
    func makeExportPlan(
        directory: URL,
        format: SubtitleExportFormat,
        includeASS: Bool,
        includeSRT: Bool,
        includeVTT: Bool,
        includePGSSUP: Bool = false,
        includeReleaseNotes: Bool,
        includeMKVMux: Bool,
        dualHonorificTracks: [HonorificsExportTrack] = [],
        outputTracks: [BuiltSubtitleTrack] = [],
        fontAttachmentPaths: [String] = [],
        policy: MasteringPolicy = .standard
    ) -> MasteringExportPlan {
        let resolvedStem = stem(for: format)
        let request = MasteringExportPlanRequest(
            directory: directory,
            protectedInputURLs: protectedInputs,
            sourceVideoURL: muxSource,
            format: format,
            includeASS: includeASS,
            includeSRT: includeSRT,
            includeVTT: includeVTT,
            includePGSSUP: includePGSSUP,
            includeReleaseNotes: includeReleaseNotes,
            includeMKVMux: includeMKVMux,
            dualHonorificTracks: dualHonorificTracks,
            outputTracks: outputTracks,
            stem: resolvedStem,
            showName: options.presetName,
            episodeTitle: options.title,
            episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: options.title, fallbackStem: resolvedStem),
            staffCredits: options.staffCredits,
            filenameTemplate: filenameTemplate,
            fontAttachmentPaths: fontAttachmentPaths,
            assStyleProfile: options.assStyleProfile,
            speakerStyleOverrides: options.speakerStyleOverrides ?? [:],
            defaultASSFontName: options.assStyle.assFontName,
            policy: policy
        )
        return MasteringOperationsEngine.buildExportPlan(request)
    }

    /// Freeze notes and matched templates once, off the UI executor. Rendering and
    /// verification history must see the same content even if a file changes later.
    func masteringSnapshot(table: ExportCueTable, injectTemplates: Bool) throws -> ExportContext {
        var result = self
        result.table = table
        if let translatorNotesStore { result.options.translatorNotes = try translatorNotesStore.load() }
        result.templates = ChapterHelper.matchedTemplates(
            chapters: chapters, openingTemplatePath: opening, endingTemplatePath: ending
        )
        result.injectedTemplates = injectTemplates
        result.options.extraASSBundles = injectTemplates ? result.templates.compactMap {
            ChapterHelper.loadTemplateBundle(fromPath: $0.templatePath, offsetMs: $0.chapter.startMs)
        } : []
        return result
    }

    var injectedTemplates: Bool?

    private func renderedTrackIdentities(_ selection: MasteringOutputTracksInput) -> [String] {
        let prepared = SubtitleExporter.preparedCues(table.cues, cleanup: options.cleanup)
        var identities = [MasteringFingerprint.contentIdentity(ASSExporter.render(prepared, options: options))]
        guard !selection.isDefaultSingleTrack else { return identities }
        let engine = HonorificsExportEngine(policy: policy, customHonorifics: customHonorifics, glossary: glossaryEntries)
        do {
            let tracks = try SubtitleTrackBuilderEngine.buildTracks(
                selection.selectedTracks, from: table.trackBuilderInputs, overrides: selection.overrides,
                honorificsEngine: engine, honorificsPolicy: policy
            )
            for track in tracks where !track.cues.isEmpty {
                identities.append(MasteringFingerprint.contentIdentity(try track.renderASS(options: options)))
            }
        } catch {
            identities.append("unrenderable")
        }
        return identities
    }

    /// Computes the deterministic `MasteringFingerprint` covering every output-affecting mastering input.
    func computeMasteringFingerprint(
        dualHonorifics: Bool = false,
        defaultTrackLanguage: String? = nil,
        chapters chapterDrafts: [ChapterDraft]? = nil,
        fontAttachmentPaths: [String] = [],
        sourceFingerprintOverride: String? = nil,
        outputTracks: MasteringOutputTracksInput? = nil,
        exportedChapters: [MasteringChapterInput]? = nil
    ) -> (fingerprint: MasteringFingerprint, sourceFingerprint: String?, summary: MasteringExportInputsSummary) {
        let resolvedSourceFP: String? = {
            if let override = sourceFingerprintOverride, !override.isEmpty { return override }
            let path = mediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
            return (try? ZGMFXMediaFingerprint.make(fileURL: URL(fileURLWithPath: path), durationMs: effectiveDurationMs))?.partialHash
        }()

        let resolvedDefaultLang: String = {
            if let explicit = defaultTrackLanguage?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return ISO639Language.canonical(explicit) ?? explicit.lowercased()
            }
            return (dualHonorifics && policy == .keep) ? "enm" : "eng"
        }()

        let savedChapters = exportedChapters ?? chapterDrafts?.map(MasteringChapterInput.init)
        let chapterInputs = savedChapters ?? chapters.map(MasteringChapterInput.init)
        var selection = outputTracks ?? MasteringOutputTracksInput(
            selectedTracks: dualHonorifics ? [.englishFullDialogue, .englishHonorifics] : [.englishFullDialogue]
        )
        let selectedKinds = selection.selectedTracks
        selection.overrides.removeAll { !selectedKinds.contains($0.trackKind) }
        let fontInputs = fontAttachmentPaths.map(MasteringFontAttachmentInput.from(filePath:))
        var input = MasteringFingerprintInput(
            subtitleRevision: table.subtitleRevision,
            assStyleOptions: options.assStyle,
            assStyleProfile: options.assStyleProfile,
            staffCredits: options.staffCredits,
            chapters: chapterInputs,
            fontAttachments: fontInputs,
            honorifics: MasteringHonorificsInput(
                dualTracksEnabled: dualHonorifics,
                policy: policy,
                defaultTrackLanguage: resolvedDefaultLang,
                customHonorifics: customHonorifics
            ),
            sourceMediaFingerprint: resolvedSourceFP,
            speakerStyleOverrides: options.speakerStyleOverrides ?? [:],
            outputTracks: selection,
            visibleTranslatorNotes: options.translatorNotes
        )
        var renderContext = self
        renderContext.options.includeReviewMetadata = false
        if injectedTemplates == nil {
            renderContext.options.extraASSBundles += templates.compactMap {
                ChapterHelper.loadTemplateBundle(fromPath: $0.templatePath, offsetMs: $0.chapter.startMs)
            }
        }
        input.renderedTrackIdentities = renderContext.renderedTrackIdentities(selection)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        input.extraTemplateIdentities = renderContext.options.extraASSBundles.compactMap { bundle in
            guard let data = try? encoder.encode(bundle) else { return nil }
            return MasteringFingerprint.contentIdentity(String(decoding: data, as: UTF8.self))
        }
        let fp = MasteringOperationsEngine.computeMasteringFingerprint(input)
        var summary = MasteringExportInputsSummary(
            dualHonorificsEnabled: dualHonorifics,
            defaultTrackLanguage: resolvedDefaultLang,
            fontAttachmentPaths: fontAttachmentPaths,
            exportedChapters: savedChapters
        )
        summary.outputTracks = selection
        summary.injectTemplates = injectedTemplates ?? !templates.isEmpty
        summary.cleanup = .init(options.cleanup)
        return (fp, resolvedSourceFP, summary)
    }

    /// Builds and saves an `EpisodeExportRecord` atomically under `Projects/<id>/export_history/`.
    /// Throws cleanly on persistence failure instead of suppressing store errors.
    @discardableResult
    func recordExportHistory(
        format: SubtitleExportFormat,
        destinationPaths: [String],
        fontDependencies: [String] = [],
        masteringPolicy: MasteringPolicy? = nil,
        verificationStatus: ExportVerificationStatus = .unverifiedExported,
        masteringFingerprint: String? = nil,
        sourceFingerprintOverride: String? = nil,
        verificationReport: MasterVerificationReport? = nil,
        masteringInputsSummary: MasteringExportInputsSummary? = nil
    ) throws -> EpisodeExportRecord? {
        guard let store = exportRecordStore, !destinationPaths.isEmpty else { return nil }
        let computed = masteringFingerprint == nil
            ? computeMasteringFingerprint(sourceFingerprintOverride: sourceFingerprintOverride)
            : nil
        let resolvedSourceFP: String? = {
            if let override = sourceFingerprintOverride, !override.isEmpty { return override }
            if let computedFP = computed?.sourceFingerprint { return computedFP }
            let path = mediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
            return (try? ZGMFXMediaFingerprint.make(fileURL: URL(fileURLWithPath: path), durationMs: effectiveDurationMs))?.partialHash
        }()
        let record = EpisodeExportRecord(
            format: format,
            destinationPaths: destinationPaths,
            sourceFingerprint: resolvedSourceFP,
            subtitleRevision: table.subtitleRevision,
            cuesSnapshot: table.checkpointCues,
            assStyleProfile: options.assStyleProfile,
            fontDependencies: fontDependencies,
            masteringPolicy: masteringPolicy,
            verificationStatus: verificationStatus,
            masteringFingerprint: masteringFingerprint ?? computed?.fingerprint.hex,
            verificationReport: verificationReport,
            masteringInputsSummary: masteringInputsSummary ?? computed?.summary
        )
        try store.save(record)
        return record
    }

    /// 12-18: Release Notes start checked when there is something to write: approved translation
    /// revisions (or Sub Compare picks), logged Theater QC notes, or Release Notes translator notes.
    static func defaultIncludesReleaseNotes(
        revisionCount: Int,
        theaterQCNoteCount: Int,
        includeTheaterQCNotes: Bool,
        releaseNotesTranslatorCount: Int = 0
    ) -> Bool {
        revisionCount > 0 || (includeTheaterQCNotes && theaterQCNoteCount > 0) || releaseNotesTranslatorCount > 0
    }

    var defaultIncludesReleaseNotes: Bool {
        let releaseTLCount = options.translatorNotes.count { $0.visibility == .releaseNotesMarkdown }
        return Self.defaultIncludesReleaseNotes(
            revisionCount: revisions.count,
            theaterQCNoteCount: theaterQCNoteCount,
            includeTheaterQCNotes: includeTheaterQCNotes,
            releaseNotesTranslatorCount: releaseTLCount
        )
    }

    var policy: HonorificsPolicy { HonorificsPolicy(rawValue: honorificsPolicy) ?? .flagMismatches }

    var effectiveDurationMs: Int {
        max(
            durationMs,
            chapters.map(\.endMs).max() ?? 0,
            table.chapterCues.map(\.endMs).max() ?? 0
        )
    }

    var chapterDetection: ChapterDetectionSummary {
        ChapterMetadataEngine.analyze(chapters: chapters, hasOrderedChapters: hasOrderedChapters)
    }

    func proposeBaselineChapters() -> [ChapterDraft] {
        let spans = table.chapterCues.map {
            ChapterDialogueSpan(startMs: $0.startMs, endMs: $0.endMs, text: $0.text)
        }
        let boundaries = resolvedSceneBoundaries.isEmpty ? sceneBoundaries : resolvedSceneBoundaries
        return ChapterMetadataEngine.proposeBaselineChapters(
            existingChapters: chapters,
            durationMs: effectiveDurationMs,
            sceneBoundaries: boundaries,
            dialogueSpans: spans,
            hasOpeningTemplate: opening != nil,
            hasEndingTemplate: ending != nil
        )
    }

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
        snapshot.readSongs()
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
            let mediaURL = URL(fileURLWithPath: mediaPath)
            snapshot.muxSource = mediaURL
            if !sceneBoundaries.isEmpty {
                snapshot.resolvedSceneBoundaries = sceneBoundaries
            } else if let cacheDir = sceneCutsCacheDirectory,
                      let cached = SceneCutDetector.loadCachedSceneBoundaries(in: cacheDir, videoURL: mediaURL)
            {
                snapshot.resolvedSceneBoundaries = cached
            }
        }
        if !sourcePath.isEmpty {
            let parent = URL(fileURLWithPath: sourcePath).deletingLastPathComponent()
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue {
                if fm.isWritableFile(atPath: parent.path) { snapshot.writableParent = parent }
                if !isComparison || snapshot.writableParent != nil { snapshot.directory = parent }
            }
        }
        var fontDirectories: [String] = []
        let templateParents = [opening, ending].compactMap { $0 }.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
        let sourceParent = sourcePath.isEmpty ? [] : [URL(fileURLWithPath: sourcePath).deletingLastPathComponent()]
        let candidates = templateParents + sourceParent.flatMap { parent in
            ["fonts", "Fonts", "attachments"].map { parent.appending(path: $0, directoryHint: .isDirectory) }
        }
        for url in candidates where !fontDirectories.contains(url.path) {
            var isFolder: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
                fontDirectories.append(url.path)
            }
        }
        snapshot.fontDirectories = fontDirectories
        if let store = theaterQCStore, let notes = try? store.load() {
            snapshot.theaterQCNoteCount = notes.count
            if includeTheaterQCNotes {
                snapshot.options.releaseNotesAppendix = TheaterQCEngine.formatMarkdownSection(notes: notes)
            }
        }
        if let tlStore = translatorNotesStore {
            snapshot.options.translatorNotes = try tlStore.load()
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
        var effectiveOptions = options
        let resolvedStem = stem(for: format)
        effectiveOptions.protectedInputURLs = protectedInputs
        effectiveOptions.filenameTemplate = filenameTemplate
        effectiveOptions.filenameContext = ExportFilenameContext(
            show: options.presetName.isEmpty ? options.title : options.presetName,
            episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: options.title, fallbackStem: resolvedStem),
            group: options.staffCredits?.groupName ?? "",
            lang: format.isStandalone ? "en" : "",
            track: "English",
            stem: resolvedStem,
            ext: format.fileExtension,
            isStandalone: format.isStandalone
        )
        if format.isStandalone {
            return try SubtitleExporter.exportStandalone(
                cues: table.cues, stem: resolvedStem, to: directory, format: format, options: effectiveOptions
            )
        }
        return try SubtitleExporter.export(
            cues: table.cues, revisions: revisions, stem: resolvedStem, to: directory, options: effectiveOptions, format: format
        )
    }

    @concurrent
    func export(to directory: URL, format: SubtitleExportFormat, injectTemplates: Bool,
                includeKaraoke: Bool = false, purgeCache: StageCacheManager?) async throws -> SubtitleExportResult {
        try Task.checkCancellation()
        var request = self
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
        let result = try request.write(to: directory, format: format)
        let plan = request.makeExportPlan(
            directory: directory,
            format: format,
            includeASS: request.options.exportASS,
            includeSRT: request.options.exportSRT,
            includeVTT: request.options.exportVTT,
            includeReleaseNotes: request.options.exportReleaseNotes,
            includeMKVMux: false
        )
        try request.recordExportHistory(
            format: format,
            destinationPaths: result.exportedFiles.map(\.path),
            fontDependencies: plan.fontDependencies
        )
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
    /// 12-18 `[V4+ Styles]` names the rendered `.ass` defines (master, OP/ED templates and karaoke),
    /// for the QC missing-style check. Nil when the export writes no `.ass`.
    var styleNames: Set<String>?
    /// 19s rendered `.ass` payload reused by `PreExportQCEngine` & strict `inspectASS(allowSystemFontFallback: false)`.
    var renderedASS: String?
    /// 19z hash of `renderedASS`, so no view has to read the whole script to see that it is another one.
    var scriptHash = 0
}

extension ExportContext {
    @concurrent
    func preflight(style: ASSStyleOptions, cleanup: SubtitleCleanupOptions, includeASS: Bool,
                   injectTemplates: Bool, includeKaraoke: Bool = false) async throws -> ExportPreflight {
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
        if includeKaraoke, let karaoke {
            draft.extraASSBundles.append(
                await karaoke.package(for: options)
            )
            report.templateStatus += " · Karaoke \(karaoke.lineCount) lines"
        }
        try Task.checkCancellation()
        let rendered = ASSExporter.render(prepared, options: draft)
        report.renderedASS = rendered
        report.scriptHash = rendered.hashValue
        report.styleNames = SubtitleQCLinter.styleNames(inASS: rendered)
        report.fonts = try await ASSFontInspector.inspect(ass: rendered)
        return report
    }
}

extension AppModel {
    func makeExportContext(jobUID: UUID? = nil, comparison: Bool = false) throws -> ExportContext {
        guard flushPendingCueEdits() else {
            throw SubtitleExportError.writeFailed(fileName: "Subtitle edits", reason: extractionErrorMessage ?? "")
        }
        let sceneCutsCacheDir = presetAssetsRootDirectory.appending(path: "cache/scene_cuts", directoryHint: .isDirectory)
        if comparison {
            let preset = resolvedSubComparePreset()
            let path = subCompareVideoURL?.path ?? ""
            let durationMs: Int = {
                if let probed = subComparePlayer.videoInfo, probed.durationSeconds > 0 {
                    return Int((probed.durationSeconds * 1_000).rounded())
                }
                if subComparePlayer.durationMs > 0 {
                    return subComparePlayer.durationMs
                }
                return subCompareChapters.map(\.endMs).max() ?? 0
            }()
            let glossaryTerms = (preset?.glossaryEntries ?? []).map {
                WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
            }
            let speakerStyles = preset?.characterSheet.speakerDialogueStyleOverrides ?? [:]
            var context = ExportContext(
                id: subCompareSessionID, isComparison: true, sourcePath: path, mediaPath: path,
                trackPath: subCompareTracks.compactMap(\.sourcePath).first,
                revisions: makeSubCompareReleaseNoteEntries(), chapters: subCompareChapters,
                hasOrderedChapters: subCompareHasOrderedChapters, durationMs: durationMs,
                honorificsPolicy: preset?.honorificsPolicy.rawValue ?? HonorificsPolicy.flagMismatches.rawValue,
                glossary: glossaryTerms, presetUID: preset?.uid, glossaryEntries: preset?.glossaryEntries ?? [],
                sceneBoundaries: subCompareBoundaries,
                sceneCutsCacheDirectory: sceneCutsCacheDir,
                opening: preset?.openingTemplateASSPath, ending: preset?.endingTemplateASSPath,
                options: SubtitleExportOptions(
                    videoWidth: subCompareVideoWidth, videoHeight: subCompareVideoHeight,
                    title: subCompareSessionTitle, presetName: preset?.name ?? "Master Comparison",
                    sourceLanguage: preset?.sourceLanguage ?? "jpn", assStyle: preset?.assStyleOptions ?? .default,
                    assStyleProfile: preset?.assStyleProfile,
                    speakerStyleOverrides: speakerStyles.isEmpty ? nil : speakerStyles,
                    staffCredits: preset.flatMap { $0.staffCredits.isEmpty ? nil : $0.staffCredits },
                    filenameTemplate: preset?.resolvedExportFilenameTemplate,
                    assStyleMerge: resolvedSubCompareASSStyleMerge()
                ),
                table: ExportCueTable(rows: subCompareRows, cues: makeSubCompareExportableCues())
            )
            context.theaterQCStore = theaterQCStore(for: .subCompareSession(subCompareSessionID))
            context.includeTheaterQCNotes = theaterQCIncludeInReleaseNotes
            context.additionalInputPaths = subCompareTracks.compactMap(\.sourcePath)
            context.translatorNotesStore = translatorNotesStore(for: subCompareSessionID)
            context.options.translatorNotes = translatorNotes(for: subCompareSessionID)
            context.exportRecordStore = EpisodeExportRecordStore.forSubCompareSession(
                subCompareSessionID, rootDirectory: presetAssetsRootDirectory
            )
            context.filenameTemplate = preset?.resolvedExportFilenameTemplate
            context.sourceVideoInfo = subComparePlayer.videoInfo
            context.customHonorifics = preset?.customHonorifics ?? []
            return context
        }
        let target = if let jobUID { fetchJob(uid: jobUID) } else { activeExportJob() }
        guard let job = target else { throw SubtitleExportError.noExportableCues }
        return jobExportContext(job, preset: resolvedPreset(for: job))
    }

    func jobExportContext(_ job: ExtractionJob, preset: ShowPreset?) -> ExportContext {
        let sceneCutsCacheDir = presetAssetsRootDirectory.appending(path: "cache/scene_cuts", directoryHint: .isDirectory)
        let glossaryTerms = (preset?.glossaryEntries ?? []).map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }
        let matchingTimingBoundaries: [SceneCutBoundary] = {
            if let tfURL = timingFixerVideoURL, tfURL.path == job.effectiveMediaPath {
                return timingFixerSceneBoundaries
            }
            return []
        }()
        let speakerStyles = preset?.characterSheet.speakerDialogueStyleOverrides ?? [:]
        var context = ExportContext(
            id: job.uid, isComparison: false, sourcePath: job.sourcePath, mediaPath: job.effectiveMediaPath,
            trackPath: nil, revisions: job.translationRevisions, chapters: job.probedChapters,
            hasOrderedChapters: job.hasOrderedChapters,
            durationMs: max(0, Int((job.durationSeconds * 1_000).rounded())),
            honorificsPolicy: preset?.honorificsPolicy.rawValue ?? HonorificsPolicy.flagMismatches.rawValue,
            glossary: glossaryTerms, presetUID: preset?.uid, glossaryEntries: preset?.glossaryEntries ?? [],
            sceneBoundaries: matchingTimingBoundaries,
            sceneCutsCacheDirectory: sceneCutsCacheDir,
            opening: preset?.resolvedTemplateASSPath(for: .op, job: job),
            ending: preset?.resolvedTemplateASSPath(for: .ed, job: job),
            options: SubtitleExportOptions(
                videoWidth: job.videoWidth, videoHeight: job.videoHeight, title: job.title,
                presetName: preset?.name ?? job.presetName, sourceLanguage: preset?.sourceLanguage ?? "jpn",
                assStyle: preset?.assStyleOptions ?? .default,
                assStyleProfile: preset?.assStyleProfile,
                speakerStyleOverrides: speakerStyles.isEmpty ? nil : speakerStyles,
                staffCredits: preset.flatMap { $0.staffCredits.isEmpty ? nil : $0.staffCredits },
                filenameTemplate: preset?.resolvedExportFilenameTemplate
            ),
            table: ExportCueTable([])
        )
        context.theaterQCStore = theaterQCStore(for: .job(job.uid))
        context.includeTheaterQCNotes = theaterQCIncludeInReleaseNotes
        context.additionalInputPaths = job.exportInputPaths
        context.translatorNotesStore = translatorNotesStore(for: job.uid)
        context.options.translatorNotes = translatorNotes(for: job.uid)
        context.exportRecordStore = EpisodeExportRecordStore.forJob(job.uid, rootDirectory: presetAssetsRootDirectory)
        context.filenameTemplate = preset?.resolvedExportFilenameTemplate
        context.sourceVideoInfo = job.probedMediaInfo
        context.customHonorifics = preset?.customHonorifics ?? []
        context.trackCueOverrides = job.trackCueInclusionOverrides
        if let importedDoc = job.importedSubtitleDocument {
            context.options.importedASSHeader = importedDoc.assHeader
            if let pkg = importedDoc.nonDialoguePackage, !pkg.isEmpty {
                context.options.assStyleMerge = ASSMergeInput(package: pkg)
            }
        }
        if subReviewTools.songs.isLoaded(job.uid) {
            context.options.importedKaraoke = karaokeSongs(of: job.uid)
        } else {
            context.songStore = zgmfxStore
        }
        return context
    }

    /// 12-20b-1 persists manual per-cue inclusion/exclusion overrides on the owning `ExtractionJob`.
    func updateTrackCueInclusionOverrides(
        _ overrides: [TrackCueInclusionOverride],
        forJobUID jobUID: UUID
    ) {
        guard let job = fetchJob(uid: jobUID) else { return }
        guard job.trackCueInclusionOverrides != overrides else { return }
        job.trackCueInclusionOverrides = overrides
        try? container.mainContext.save()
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
        context.readSongs()
        context.table = ExportCueTable(fetchCues(for: jobUID))
        context.options.exportSRT = includeSRT
        context.options.exportASS = includeASS
        context.options.exportReleaseNotes = includeReleaseNotes
        context.options.assStyle = styleOverride ?? context.options.assStyle
        context.options.extraASSBundles = extraASSBundles
        let result = try context.write(to: directory, format: format)
        try context.recordExportHistory(
            format: format,
            destinationPaths: result.exportedFiles.map(\.path),
            fontDependencies: context.options.assStyleProfile?.fontFamilies ?? [context.options.assStyle.assFontName]
        )
        exportHistoryRevision &+= 1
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
        let result = try context.write(to: directory, format: format)
        try context.recordExportHistory(
            format: format,
            destinationPaths: result.exportedFiles.map(\.path),
            fontDependencies: context.options.assStyleProfile?.fontFamilies ?? [context.options.assStyle.assFontName]
        )
        exportHistoryRevision &+= 1
        return result
    }

    // MARK: - S-056 Hybrid Spoiler-Free Chapters Helpers

    /// Prepares a scoped `PRIMARY` worker request for opt-in `generate_chapters` execution.
    func makeChapterGenerationRequest(
        for context: ExportContext,
        mode: ChapterWorkflowMode,
        currentDrafts: [ChapterDraft],
        mockResponses: [String]? = nil
    ) throws -> ChapterGenerationRunRequest {
        let (target, launch) = try textEngineLaunch(override: nil, mocked: mockResponses != nil)

        let existingInputs: [WorkerChapterInput] = (mode == .renameExisting ? currentDrafts : []).map {
            WorkerChapterInput(startMs: $0.startMs, endMs: $0.endMs, title: $0.title, kind: $0.kind.rawValue)
        }
        let candidateInputs: [WorkerChapterInput] = (mode == .generateNew ? currentDrafts : []).map {
            WorkerChapterInput(startMs: $0.startMs, endMs: $0.endMs, title: $0.title, kind: $0.kind.rawValue)
        }
        let majorCuts = (context.resolvedSceneBoundaries.isEmpty ? context.sceneBoundaries : context.resolvedSceneBoundaries)
            .filter { $0.visualChangeScore == nil || ($0.visualChangeScore ?? 0) >= ChapterMetadataEngine.defaultMajorSceneCutThreshold }
            .map(\.timestampMs)

        return ChapterGenerationRunRequest(
            target: target,
            mode: mode,
            sourceLanguage: context.options.sourceLanguage,
            honorificsPolicy: context.honorificsPolicy,
            episodeTitle: context.options.title,
            durationMs: context.effectiveDurationMs,
            existingChapters: existingInputs,
            candidateChapters: candidateInputs,
            sceneCutMs: majorCuts,
            cues: context.table.chapterCues,
            glossary: context.glossary,
            maxRateLimitWaitSeconds: engines.configuration.geminiMaxRateLimitWaitSeconds,
            launchConfiguration: launch,
            mockResponses: mockResponses
        )
    }

    /// Captures a compact off-clock, video-only start-frame thumbnail via `PsychoFrameTools.captureFrame`
    /// without disturbing any live playback clock or controller state.
    @concurrent
    nonisolated static func captureChapterThumbnail(
        videoURL: URL,
        atMs startMs: Int,
        maxPixelWidth: Int = 192
    ) async throws -> CGImage {
        try Task.checkCancellation()
        let fullFrame = try await PsychoFrameTools.captureFrame(
            from: .file(videoURL),
            at: RationalTime(milliseconds: Double(max(0, startMs))),
            displayPolicy: .init(cropMode: .mkvPixelCrop, aspectMode: .displayDAR)
        )
        try Task.checkCancellation()
        return downsampleCGImage(fullFrame, maxWidth: maxPixelWidth) ?? fullFrame
    }

    nonisolated static func downsampleCGImage(_ image: CGImage, maxWidth: Int) -> CGImage? {
        let srcW = image.width
        let srcH = image.height
        guard srcW > maxWidth, srcW > 0, srcH > 0, maxWidth > 0 else { return image }
        let scale = Double(maxWidth) / Double(srcW)
        let dstW = max(1, Int((Double(srcW) * scale).rounded()))
        let dstH = max(1, Int((Double(srcH) * scale).rounded()))
        guard let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: dstW,
                  height: dstH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        return ctx.makeImage()
    }
}

// MARK: - 12-15b-2 VerifiedMasterEngine PsychoFrame v0.4.1 Bridge

extension VerifiedMasterEngine {
    /// Reopens a staged MKV via `PsychoFrameTools.probe` (plus optional `ffprobe` attachment metadata),
    /// spot-checks representative ASS frames via `PsychoFrameTools.inspectASS` (dormant video path),
    /// and optionally runs read-only ITU-R BS.1770 / EBU R128 `PsychoFrameTools.inspectAudio`.
    @concurrent
    nonisolated static func verifyStagedMKVWithPsychoFrame(
        at stagedURL: URL,
        expectation: MasterVerificationExpectation,
        ffprobePath: String? = nil
    ) async throws -> MasterVerificationReport {
        let probeClosure: @Sendable (URL) async throws -> MasterProbeEvidence = { url in
            try await probeMKVWithPsychoFrame(url, ffprobePath: ffprobePath)
        }
        let inspectClosure: @Sendable (ExpectedASSRenderCheck, Int, Int, [String]) async throws -> MasterASSRenderProbeResult = { check, width, height, fontPaths in
            try await inspectASSRenderProbe(check, width: width, height: height, fontPaths: fontPaths)
        }
        let audioClosure: (@Sendable (URL, Int?) async throws -> AudioQCSummary)?
        if expectation.runAudioQC {
            audioClosure = { url, trackIndex in
                try await inspectAudioQCWithPsychoFrame(url, audioTrackIndex: trackIndex)
            }
        } else {
            audioClosure = nil
        }
        return try await verifyStagedMKV(
            at: stagedURL,
            expectation: expectation,
            probeMKV: probeClosure,
            inspectASS: inspectClosure,
            inspectAudioQC: audioClosure
        )
    }

    /// Probes the staged MKV using native `PsychoFrameTools.probe` and supplements container attachments
    /// from `ffprobe` when available.
    @concurrent
    nonisolated static func probeMKVWithPsychoFrame(
        _ stagedURL: URL,
        ffprobePath: String? = nil
    ) async throws -> MasterProbeEvidence {
        try Task.checkCancellation()
        let pfProbe = try await PsychoFrameTools.probe(.file(stagedURL))
        try Task.checkCancellation()

        var ffprobeInfo: ProbedMediaInfo?
        if let ffprobePath, !ffprobePath.isEmpty, FileManager.default.isExecutableFile(atPath: ffprobePath) {
            if let proc = try? await LocalProcessBox().run(
                executable: ffprobePath,
                arguments: FFprobeParser.arguments(for: stagedURL.path),
                timeout: 30
            ), proc.status == 0 {
                ffprobeInfo = try? FFprobeParser.parse(jsonData: proc.stdout)
            }
        }
        try Task.checkCancellation()

        let durationSeconds: Double = {
            if let dur = pfProbe.duration {
                let sec = PsychoFrameWaveformSlicer.seconds(from: dur)
                if sec.isFinite && sec > 0 { return sec }
            }
            return ffprobeInfo?.durationSeconds ?? 0
        }()

        let audioTracks: [AudioTrackInfo] = pfProbe.audioTracks.enumerated().map { ordinal, track in
            AudioTrackInfo(
                streamIndex: track.streamIndex,
                audioIndex: ordinal,
                codecName: track.codec,
                languageCode: track.languageCode,
                title: track.title,
                channels: track.channels ?? 2,
                channelLayout: track.channelLayout,
                isDefault: track.isDefault
            )
        }

        let subtitleTracks: [SubtitleTrackInfo] = pfProbe.subtitleTracks.enumerated().map { ordinal, track in
            SubtitleTrackInfo(
                streamIndex: track.streamIndex,
                subtitleIndex: ordinal,
                codecName: track.codec,
                languageCode: track.languageCode,
                title: track.title,
                isDefault: track.isDefault,
                isForced: track.isForced
            )
        }

        let chapters: [MultiLockOnSystemKit.MediaChapter] = pfProbe.chapters.enumerated().map { idx, ch in
            let startSec = max(0, PsychoFrameWaveformSlicer.seconds(from: ch.start))
            let endSec = ch.end.map { max(startSec, PsychoFrameWaveformSlicer.seconds(from: $0)) } ?? startSec
            let title = (ch.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return MultiLockOnSystemKit.MediaChapter(
                id: Int(ch.id),
                title: title.isEmpty ? "Chapter \(idx + 1)" : title,
                startMs: Int((startSec * 1_000.0).rounded()),
                endMs: Int((endSec * 1_000.0).rounded())
            )
        }

        let videoStreamCount = pfProbe.codedSize != nil ? 1 : (ffprobeInfo?.videoCodec.isEmpty == false ? 1 : 0)
        let videoCodec = pfProbe.codedSize != nil ? pfProbe.codecName : ffprobeInfo?.videoCodec
        let attachments = ffprobeInfo?.attachmentFilenames.compactMap { $0 } ?? []

        return MasterProbeEvidence(
            videoCodec: videoCodec,
            videoStreamCount: videoStreamCount,
            audioTracks: audioTracks.isEmpty ? (ffprobeInfo?.audioTracks ?? []) : audioTracks,
            subtitleTracks: subtitleTracks.isEmpty ? (ffprobeInfo?.subtitleTracks ?? []) : subtitleTracks,
            attachmentFilenames: attachments,
            chapters: chapters.isEmpty ? (ffprobeInfo?.chapters ?? []) : chapters,
            durationSeconds: durationSeconds
        )
    }

    /// Runs `PsychoFrameTools.inspectASS` on representative timestamps (dormant video path, `mediaSource: nil`)
    /// to confirm the exported `.ass` parses and rasterizes without fatal `libass` errors.
    @concurrent
    nonisolated static func inspectASSRenderProbe(
        _ check: ExpectedASSRenderCheck,
        width: Int,
        height: Int,
        fontPaths: [String]
    ) async throws -> MasterASSRenderProbeResult {
        try Task.checkCancellation()
        var fontSources: [ASSFontSource] = []
        for path in fontPaths {
            try Task.checkCancellation()
            let url = URL(fileURLWithPath: path)
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty {
                fontSources.append(.data(name: url.lastPathComponent, data: data))
            }
        }
        let times: ASSSampleTimes = check.sampleTimestampsMs.isEmpty
            ? .midpoints
            : .timestamps(check.sampleTimestampsMs.map { RationalTime(rawPTS: Int64(max(0, $0)), timebase: Rational(1, 1_000)) })

        let request = ASSBatchInspectionRequest(
            script: .string(check.script),
            canvasSize: VideoSize(width: max(1, width), height: max(1, height)),
            times: times,
            fonts: fontSources,
            mediaSource: nil,
            includeCompositedFrame: false,
            allowSystemFontFallback: true,
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var count = 0
        for try await _ in PsychoFrameTools.inspectASS(request) {
            try Task.checkCancellation()
            count += 1
            if count >= 24 { break }
        }
        return MasterASSRenderProbeResult(label: check.label, sampledFrameCount: count, passed: true)
    }

    /// Strictly read-only ITU-R BS.1770 / EBU R128 `PsychoFrameTools.inspectAudio` measurement on the staged MKV.
    @concurrent
    nonisolated static func inspectAudioQCWithPsychoFrame(
        _ stagedURL: URL,
        audioTrackIndex: Int? = nil
    ) async throws -> AudioQCSummary {
        try Task.checkCancellation()
        let request = PCMExtractionRequest(
            source: .file(stagedURL),
            audioTrackIndex: audioTrackIndex,
            targetSampleRate: 48_000,
            channelLayout: .native,
            sampleFormat: .float32
        )
        let inspection = try await PsychoFrameTools.inspectAudio(request)
        try Task.checkCancellation()
        return mapAudioInspection(inspection)
    }

    nonisolated static func mapAudioInspection(_ inspection: AudioInspection) -> AudioQCSummary {
        let channels = inspection.channels.map { ch in
            let totalSilence = ch.silenceSpans.reduce(0.0) { $0 + max(0, $1.endSeconds - $1.startSeconds) }
            return AudioQCChannelSummary(
                speaker: ch.speaker,
                rmsDBFS: ch.rmsDBFS,
                samplePeakDBFS: ch.samplePeakDBFS,
                truePeakDBTP: ch.truePeakDBTP,
                clippingCount: ch.clippingCount,
                truePeakOverCount: ch.truePeakOverCount,
                silenceSpanCount: ch.silenceSpans.count,
                totalSilenceSeconds: totalSilence
            )
        }
        let maxTruePeak = channels.compactMap(\.truePeakDBTP).max()
        let totalClips = channels.reduce(0) { $0 + $1.clippingCount }
        let totalOvers = channels.reduce(0) { $0 + $1.truePeakOverCount }
        return AudioQCSummary(
            integratedLUFS: inspection.loudness.integratedLUFS,
            maxMomentaryLUFS: inspection.loudness.maxMomentaryLUFS,
            maxShortTermLUFS: inspection.loudness.maxShortTermLUFS,
            loudnessRangeLU: inspection.loudness.loudnessRangeLU,
            isLRAUnstable: inspection.loudness.isLRAUnstable,
            maxTruePeakDBTP: maxTruePeak,
            totalClippingCount: totalClips,
            totalTruePeakOverCount: totalOvers,
            leftRightImbalanceDB: inspection.leftRightImbalanceDB,
            channels: channels,
            layoutDiagnostics: inspection.layoutDiagnostics
        )
    }
}

import CryptoKit
import Foundation

// MARK: - Deterministic Mastering Fingerprint (12-15b-2)

/// Canonical representation of one font attachment included in a `MasteringFingerprint`.
public struct MasteringFontAttachmentInput: Equatable, Hashable, Codable, Sendable {
    public var filename: String
    public var byteSize: Int64?
    public var contentHash: String?

    public init(filename: String, byteSize: Int64? = nil, contentHash: String? = nil) {
        self.filename = URL(fileURLWithPath: filename).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.byteSize = byteSize.map { max(0, $0) }
        let trimmedHash = contentHash?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.contentHash = (trimmedHash?.isEmpty == false) ? trimmedHash : nil
    }

    /// Reads a local font file to compute its deterministic byte size and SHA-256 content hash.
    /// Falls back gracefully to filename-only identity when the file is unreadable or absent.
    public static func from(filePath: String) -> MasteringFontAttachmentInput {
        let url = URL(fileURLWithPath: filePath)
        let name = url.lastPathComponent
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        else {
            return MasteringFontAttachmentInput(filename: name)
        }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return MasteringFontAttachmentInput(filename: name, byteSize: size, contentHash: hash)
    }
}

/// Canonical representation of one chapter entry included in a `MasteringFingerprint`.
public struct MasteringChapterInput: Equatable, Hashable, Codable, Sendable {
    public var title: String
    public var startMs: Int
    public var endMs: Int
    public var kind: MediaChapterKind

    public init(title: String, startMs: Int, endMs: Int, kind: MediaChapterKind = .other) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.kind = kind
    }

    public init(_ draft: ChapterDraft) {
        self.init(title: draft.title, startMs: draft.startMs, endMs: draft.endMs, kind: draft.kind)
    }

    public init(_ chapter: MediaChapter) {
        self.init(title: chapter.title, startMs: chapter.startMs, endMs: chapter.endMs, kind: chapter.kind)
    }
}

/// Honorifics export mode & default track selection included in a `MasteringFingerprint`.
public struct MasteringHonorificsInput: Equatable, Hashable, Codable, Sendable {
    public var dualTracksEnabled: Bool
    public var policy: HonorificsPolicy
    public var defaultTrackLanguage: String
    public var customHonorifics: [CustomHonorificRule]

    public init(
        dualTracksEnabled: Bool = false,
        policy: HonorificsPolicy = .flagMismatches,
        defaultTrackLanguage: String = "eng",
        customHonorifics: [CustomHonorificRule] = []
    ) {
        self.dualTracksEnabled = dualTracksEnabled
        self.policy = policy
        let canonical = ISO639Language.canonical(defaultTrackLanguage) ?? defaultTrackLanguage.lowercased()
        self.defaultTrackLanguage = canonical.isEmpty ? "eng" : canonical
        self.customHonorifics = customHonorifics
    }
}

/// Every output-affecting mastering input hashed into `MasteringFingerprint`.
/// Completely decoupled from `StageCacheManager` Stage 1–3.5 extraction fingerprints and UI appearance settings.
public struct MasteringFingerprintInput: Equatable, Sendable {
    public var subtitleRevision: Int
    public var assStyleOptions: ASSStyleOptions
    public var assStyleProfile: ShowPresetASSStyleProfile?
    public var staffCredits: ShowStaffCredits?
    public var chapters: [MasteringChapterInput]
    public var fontAttachments: [MasteringFontAttachmentInput]
    public var honorifics: MasteringHonorificsInput
    public var sourceMediaFingerprint: String?
    public var extraTemplateIdentities: [String]
    public var renderedTrackIdentities: [String] = []
    /// 12-20b-1 active per-character dialogue style overrides (empty dictionary omitted from hash for zero churn).
    public var speakerStyleOverrides: [String: CharacterDialogueStyleOverride]
    /// 12-20b-1 selected Signs & Songs / multi-track output configuration (`nil` or default single-track omitted for zero churn).
    public var outputTracks: MasteringOutputTracksInput?
    /// 12-21c-2 visible `.assTopStyle` cue-attached Translator Notes (hidden / release-notes-only notes are excluded
    /// from the hash so only rendered `.ass` changes affect `MasteringFingerprint`).
    public var visibleTranslatorNotes: [TranslatorNoteRecord]

    public init(
        subtitleRevision: Int,
        assStyleOptions: ASSStyleOptions = .default,
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        staffCredits: ShowStaffCredits? = nil,
        chapters: [MasteringChapterInput] = [],
        fontAttachments: [MasteringFontAttachmentInput] = [],
        honorifics: MasteringHonorificsInput = MasteringHonorificsInput(),
        sourceMediaFingerprint: String? = nil,
        extraTemplateIdentities: [String] = [],
        speakerStyleOverrides: [String: CharacterDialogueStyleOverride] = [:],
        outputTracks: MasteringOutputTracksInput? = nil,
        visibleTranslatorNotes: [TranslatorNoteRecord] = []
    ) {
        self.subtitleRevision = subtitleRevision
        self.assStyleOptions = assStyleOptions
        self.assStyleProfile = assStyleProfile
        self.staffCredits = (staffCredits?.isEmpty == true) ? nil : staffCredits
        self.chapters = chapters
        self.fontAttachments = fontAttachments
        self.honorifics = honorifics
        let cleanedMedia = sourceMediaFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceMediaFingerprint = (cleanedMedia?.isEmpty == false) ? cleanedMedia : nil
        self.extraTemplateIdentities = extraTemplateIdentities
        self.speakerStyleOverrides = speakerStyleOverrides.filter {
            !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.value.isEmpty
        }
        self.outputTracks = (outputTracks?.isDefaultSingleTrack == true) ? nil : outputTracks
        self.visibleTranslatorNotes = TranslatorNotesExporter.visibleASSNotes(from: visibleTranslatorNotes)
    }
}

/// Deterministic SHA-256 hex digest covering every output-affecting mastering input.
/// Flipping any covered mastering input marks an existing master `Outdated` without invalidating Stage 1–3.5 caches.
public struct MasteringFingerprint: Equatable, Hashable, Codable, Sendable {
    public let hex: String

    public init(hex: String) {
        self.hex = hex.lowercased()
    }

    /// Compact 12-character hex prefix for UI badges and release reports.
    public var shortPrefix: String { String(hex.prefix(12)) }

    /// Hash effective output, including cue positioning, colors and only the confidence
    /// comments the ASS exporter actually emits. Extraction cache keys never use this.
    public static func contentIdentity(_ content: String) -> String {
        SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func compute(_ input: MasteringFingerprintInput) -> MasteringFingerprint {
        let locale = Locale(identifier: "en_US_POSIX")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        let profileJSON: String = {
            guard let profile = input.assStyleProfile,
                  let data = try? encoder.encode(profile),
                  let text = String(data: data, encoding: .utf8)
            else { return "" }
            return text
        }()

        let credits = (input.staffCredits?.isEmpty == true) ? nil : input.staffCredits
        let creditsPart: String = {
            guard let credits else { return "" }
            return [
                credits.translation ?? "",
                credits.editing ?? "",
                credits.timing ?? "",
                credits.qc ?? "",
                credits.groupName ?? "",
            ].joined(separator: "\u{1F}")
        }()

        let chaptersPart = input.chapters
            .sorted {
                if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                if $0.endMs != $1.endMs { return $0.endMs < $1.endMs }
                return $0.title < $1.title
            }
            .map { "\($0.startMs)|\($0.endMs)|\($0.kind.rawValue)|\($0.title)" }
            .joined(separator: "\u{1E}")

        let fontsPart = input.fontAttachments
            .sorted {
                let l = $0.filename.lowercased()
                let r = $1.filename.lowercased()
                if l != r { return l < r }
                if ($0.contentHash ?? "") != ($1.contentHash ?? "") {
                    return ($0.contentHash ?? "") < ($1.contentHash ?? "")
                }
                return ($0.byteSize ?? -1) < ($1.byteSize ?? -1)
            }
            .map { "\($0.filename.lowercased())|\($0.byteSize.map(String.init) ?? "")|\($0.contentHash ?? "")" }
            .joined(separator: "\u{1E}")

        let customHonorificsPart = input.honorifics.customHonorifics
            .map { "\(CustomHonorificRule.normalizedSuffix($0.suffix).lowercased())|\($0.action.rawValue)|\($0.replacement)" }
            .sorted()
            .joined(separator: "\u{1E}")

        let templatesPart = input.extraTemplateIdentities
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted()
            .joined(separator: "\u{1E}")

        let styleOpts = input.assStyleOptions
        let styleOptsPart = [
            styleOpts.assFontName,
            "\(styleOpts.assFontSize)",
            String(format: "%.3f", locale: locale, styleOpts.assOutlineWidth),
            String(format: "%.3f", locale: locale, styleOpts.assShadowDepth),
            "\(styleOpts.assMarginV)",
            "\(styleOpts.globalTimingOffsetMs)",
        ].joined(separator: "|")

        var payloadLines = [
            "mls-mastering-fp-v1",
            "subRev=\(input.subtitleRevision)",
            "styleOpts=\(styleOptsPart)",
            "styleProfile=\(profileJSON)",
            "credits=\(creditsPart)",
            "chapters=\(chaptersPart)",
            "fonts=\(fontsPart)",
            "honorificsDual=\(input.honorifics.dualTracksEnabled ? 1 : 0)",
            "honorificsPolicy=\(input.honorifics.policy.rawValue)",
            "honorificsDefault=\(input.honorifics.defaultTrackLanguage)",
            "honorificsCustom=\(customHonorificsPart)",
            "sourceMedia=\(input.sourceMediaFingerprint ?? "")",
            "templates=\(templatesPart)",
        ]

        if !input.renderedTrackIdentities.isEmpty {
            payloadLines.append("rendered=\(input.renderedTrackIdentities.joined(separator: ","))")
        }

        // 12-20b-1: Appended only when active so existing pre-12-20b-1 Verified Masters without
        // speaker styles or custom track builder selections stay byte-identical.
        let activeSpeakerStyles = input.speakerStyleOverrides
            .compactMap { key, override -> String? in
                let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !trimmed.isEmpty, !override.isEmpty else { return nil }
                let boldToken = override.isBold.map { $0 ? "1" : "0" } ?? ""
                let italicToken = override.isItalic.map { $0 ? "1" : "0" } ?? ""
                return [
                    trimmed,
                    override.primaryColorHex ?? "",
                    override.outlineColorHex ?? "",
                    override.fontName ?? "",
                    boldToken,
                    italicToken,
                ].joined(separator: "|")
            }
            .sorted()
        if !activeSpeakerStyles.isEmpty {
            payloadLines.append("speakerStyles=\(activeSpeakerStyles.joined(separator: "\u{1E}"))")
        }

        if let tracks = input.outputTracks, !tracks.isDefaultSingleTrack {
            let trackKindsPart = tracks.selectedTracks.map(\.rawValue).joined(separator: ",")
            let overridesPart = tracks.overrides
                .map { "\($0.cueID.uuidString.lowercased())|\($0.trackKind.rawValue)|\($0.included ? 1 : 0)" }
                .sorted()
                .joined(separator: "\u{1E}")
            payloadLines.append("outputTracks=\(trackKindsPart)\u{1F}\(overridesPart)")
        }

        // 12-21c-2: Appended only when visible `.assTopStyle` Translator Notes exist so episodes without
        // rendered TLNotes keep byte-identical fingerprints.
        if let tlNotesPart = TranslatorNotesExporter.masteringFingerprintPart(for: input.visibleTranslatorNotes) {
            payloadLines.append("tlNotes=\(tlNotesPart)")
        }

        let payload = payloadLines.joined(separator: "\n")

        let digest = SHA256.hash(data: Data(payload.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return MasteringFingerprint(hex: hex)
    }
}

// MARK: - Mastering Policy (12-15b-1, shared with 12-15b-2 & 12-16 CLI)

/// Shared mastering strictness tier used by Export pre-flight, `12-15b-2` Season Auto-Master,
/// and `12-16` `mls-cli`.
public enum MasteringPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
    /// Exports quickly for review/WIP; allows flagged cues, open Theater QC notes, and QC warnings/errors.
    case draft
    /// Default release policy: blocks on flagged cues, open Theater QC notes, and Pre-Export QC errors;
    /// advisory QC warnings pass.
    case standard
    /// Archival / verified-master policy: blocks on any flagged cue, open Theater QC note,
    /// Pre-Export QC error OR warning, or missing font.
    case strict

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .draft: "Draft"
        case .standard: "Standard"
        case .strict: "Strict"
        }
    }

    public var summary: String {
        switch self {
        case .draft:
            "Allows work-in-progress exports even when flagged cues, open QC notes, or QC warnings remain."
        case .standard:
            "Blocks on flagged cues, open Theater QC notes, and Pre-Export QC errors while allowing advisory warnings."
        case .strict:
            "Requires zero flagged cues, zero open Theater QC notes, zero QC errors or warnings, and zero missing fonts."
        }
    }
}

// MARK: - Readiness Evaluation

/// Pure-Swift snapshot of an episode's readiness metrics evaluated against a `MasteringPolicy`.
public struct MasteringReadinessSnapshot: Equatable, Sendable {
    public var exportableCueCount: Int
    public var flaggedCueCount: Int
    public var openTheaterQCNotes: Int
    public var preExportQCErrors: Int
    public var preExportQCWarnings: Int
    public var missingFontCount: Int
    public var hasSourceVideo: Bool

    public init(
        exportableCueCount: Int,
        flaggedCueCount: Int = 0,
        openTheaterQCNotes: Int = 0,
        preExportQCErrors: Int = 0,
        preExportQCWarnings: Int = 0,
        missingFontCount: Int = 0,
        hasSourceVideo: Bool = false
    ) {
        self.exportableCueCount = max(0, exportableCueCount)
        self.flaggedCueCount = max(0, flaggedCueCount)
        self.openTheaterQCNotes = max(0, openTheaterQCNotes)
        self.preExportQCErrors = max(0, preExportQCErrors)
        self.preExportQCWarnings = max(0, preExportQCWarnings)
        self.missingFontCount = max(0, missingFontCount)
        self.hasSourceVideo = hasSourceVideo
    }
}

/// Deterministic policy readiness evaluation returned by `MasteringOperationsEngine.evaluateReadiness`.
public struct MasteringReadinessEvaluation: Equatable, Sendable {
    public var policy: MasteringPolicy
    public var blockingReasons: [String]
    public var advisoryWarnings: [String]

    public var isReady: Bool { blockingReasons.isEmpty }

    public init(
        policy: MasteringPolicy,
        blockingReasons: [String] = [],
        advisoryWarnings: [String] = []
    ) {
        self.policy = policy
        self.blockingReasons = blockingReasons
        self.advisoryWarnings = advisoryWarnings
    }
}

// MARK: - Export Plan Request & Result

/// One resolved output file inside a `MasteringExportPlan`.
public struct MasteringExportTarget: Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case ass
        case srt
        case vtt
        case sup
        case mkv
        case releaseNotes

        public var fileExtension: String {
            switch self {
            case .ass: "ass"
            case .srt: "srt"
            case .vtt: "vtt"
            case .sup: "sup"
            case .mkv: "mkv"
            case .releaseNotes: "md"
            }
        }
    }

    public var id: String { "\(kind.rawValue):\(languageCode ?? ""):\(filename)" }
    public var kind: Kind
    public var languageCode: String?
    public var trackTitle: String?
    public var url: URL
    public var filename: String
    public var willOverwriteExisting: Bool
    public var collidesWithSourceMedia: Bool

    public init(
        kind: Kind,
        languageCode: String? = nil,
        trackTitle: String? = nil,
        url: URL,
        willOverwriteExisting: Bool = false,
        collidesWithSourceMedia: Bool = false
    ) {
        self.kind = kind
        self.languageCode = languageCode
        self.trackTitle = trackTitle
        self.url = url
        self.filename = url.lastPathComponent
        self.willOverwriteExisting = willOverwriteExisting
        self.collidesWithSourceMedia = collidesWithSourceMedia
    }
}

/// Pure-Swift inputs for computing an immutable, deterministic `MasteringExportPlan`.
public struct MasteringExportPlanRequest: Equatable, Sendable {
    public var directory: URL
    public var protectedInputURLs: [URL]
    public var sourceVideoURL: URL?
    public var format: SubtitleExportFormat
    public var includeASS: Bool
    public var includeSRT: Bool
    public var includeVTT: Bool
    public var includePGSSUP: Bool
    public var includeReleaseNotes: Bool
    public var includeMKVMux: Bool
    /// Paired honorific tracks (`eng` + `enm`) when Dual Honorifics export is enabled; empty for single-track export.
    public var dualHonorificTracks: [HonorificsExportTrack]
    /// 12-20b-1 multi-track Signs & Songs / Japanese / Romaji tracks when custom track selection is active.
    public var outputTracks: [BuiltSubtitleTrack]
    public var stem: String
    public var showName: String
    public var episodeTitle: String
    public var episodeNumber: Int?
    public var staffCredits: ShowStaffCredits?
    public var filenameTemplate: ExportFilenameTemplate?
    public var fontAttachmentPaths: [String]
    public var assStyleProfile: ShowPresetASSStyleProfile?
    public var speakerStyleOverrides: [String: CharacterDialogueStyleOverride]
    public var defaultASSFontName: String
    public var policy: MasteringPolicy

    public init(
        directory: URL,
        protectedInputURLs: [URL] = [],
        sourceVideoURL: URL? = nil,
        format: SubtitleExportFormat,
        includeASS: Bool = true,
        includeSRT: Bool = false,
        includeVTT: Bool = false,
        includePGSSUP: Bool = false,
        includeReleaseNotes: Bool = false,
        includeMKVMux: Bool = false,
        dualHonorificTracks: [HonorificsExportTrack] = [],
        outputTracks: [BuiltSubtitleTrack] = [],
        stem: String,
        showName: String = "",
        episodeTitle: String = "",
        episodeNumber: Int? = nil,
        staffCredits: ShowStaffCredits? = nil,
        filenameTemplate: ExportFilenameTemplate? = nil,
        fontAttachmentPaths: [String] = [],
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        speakerStyleOverrides: [String: CharacterDialogueStyleOverride] = [:],
        defaultASSFontName: String = "Arial",
        policy: MasteringPolicy = .standard
    ) {
        self.directory = directory
        self.protectedInputURLs = protectedInputURLs
        self.sourceVideoURL = sourceVideoURL
        self.format = format
        self.includeASS = includeASS
        self.includeSRT = includeSRT
        self.includeVTT = includeVTT
        self.includePGSSUP = includePGSSUP
        self.includeReleaseNotes = includeReleaseNotes
        self.includeMKVMux = includeMKVMux
        self.dualHonorificTracks = dualHonorificTracks
        self.outputTracks = outputTracks
        self.stem = stem
        self.showName = showName
        self.episodeTitle = episodeTitle
        self.episodeNumber = episodeNumber
        self.staffCredits = staffCredits
        self.filenameTemplate = filenameTemplate
        self.fontAttachmentPaths = fontAttachmentPaths
        self.assStyleProfile = assStyleProfile
        self.speakerStyleOverrides = speakerStyleOverrides
        self.defaultASSFontName = defaultASSFontName
        self.policy = policy
    }

    public static func == (lhs: MasteringExportPlanRequest, rhs: MasteringExportPlanRequest) -> Bool {
        lhs.directory == rhs.directory
            && lhs.protectedInputURLs == rhs.protectedInputURLs
            && lhs.sourceVideoURL == rhs.sourceVideoURL
            && lhs.format == rhs.format
            && lhs.includeASS == rhs.includeASS
            && lhs.includeSRT == rhs.includeSRT
            && lhs.includeVTT == rhs.includeVTT
            && lhs.includePGSSUP == rhs.includePGSSUP
            && lhs.includeReleaseNotes == rhs.includeReleaseNotes
            && lhs.includeMKVMux == rhs.includeMKVMux
            && lhs.dualHonorificTracks.map(\.languageCode) == rhs.dualHonorificTracks.map(\.languageCode)
            && lhs.outputTracks.map(\.kind) == rhs.outputTracks.map(\.kind)
            && lhs.stem == rhs.stem
            && lhs.showName == rhs.showName
            && lhs.episodeTitle == rhs.episodeTitle
            && lhs.episodeNumber == rhs.episodeNumber
            && lhs.staffCredits == rhs.staffCredits
            && lhs.filenameTemplate == rhs.filenameTemplate
            && lhs.fontAttachmentPaths == rhs.fontAttachmentPaths
            && lhs.assStyleProfile == rhs.assStyleProfile
            && lhs.speakerStyleOverrides == rhs.speakerStyleOverrides
            && lhs.defaultASSFontName == rhs.defaultASSFontName
            && lhs.policy == rhs.policy
    }
}

/// Deterministic export plan computed before writing any file on disk.
public struct MasteringExportPlan: Equatable, Sendable {
    public var targets: [MasteringExportTarget]
    public var fontDependencies: [String]
    public var includesReleaseNotes: Bool
    public var hasDualHonorifics: Bool
    public var overwritingPaths: [URL]
    public var duplicateFilenameCollisions: [String]
    public var sourceMediaCollisions: [URL]

    /// Capture the resolved paths at approval time. A parent symlink can change later.
    public var resolvedDestinations: [String] {
        targets.map { target in
            let url = target.url
            return url.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
        }
    }

    public var hasBlockingCollisions: Bool {
        !duplicateFilenameCollisions.isEmpty || !sourceMediaCollisions.isEmpty
    }

    public var assTargets: [MasteringExportTarget] { targets.filter { $0.kind == .ass } }
    public var vttTargets: [MasteringExportTarget] { targets.filter { $0.kind == .vtt } }
    public var supTargets: [MasteringExportTarget] { targets.filter { $0.kind == .sup } }
    public var srtTarget: MasteringExportTarget? { targets.first { $0.kind == .srt } }
    public var mkvTarget: MasteringExportTarget? { targets.first { $0.kind == .mkv } }
    public var releaseNotesTarget: MasteringExportTarget? { targets.first { $0.kind == .releaseNotes } }
    public var previewFilenames: [String] { targets.map(\.filename) }

    public init(
        targets: [MasteringExportTarget] = [],
        fontDependencies: [String] = [],
        includesReleaseNotes: Bool = false,
        hasDualHonorifics: Bool = false,
        overwritingPaths: [URL] = [],
        duplicateFilenameCollisions: [String] = [],
        sourceMediaCollisions: [URL] = []
    ) {
        self.targets = targets
        self.fontDependencies = fontDependencies
        self.includesReleaseNotes = includesReleaseNotes
        self.hasDualHonorifics = hasDualHonorifics
        self.overwritingPaths = overwritingPaths
        self.duplicateFilenameCollisions = duplicateFilenameCollisions
        self.sourceMediaCollisions = sourceMediaCollisions
    }
}

// MARK: - Mastering Operations Engine

/// UI-independent mastering validation, filename resolution, and export-plan orchestration shared by
/// SwiftUI (`ExportSheetView`, `AppModel+Export`), `12-15b-2` Auto-Master, and `12-16` `mls-cli`.
public enum MasteringOperationsEngine: Sendable {
    /// Builds a deterministic export plan resolving every output filename, Dual `eng`/`enm` sidecars,
    /// font dependencies, and pre-flight overwrite / collision checks without mutating disk state.
    public static func buildExportPlan(
        _ request: MasteringExportPlanRequest,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> MasteringExportPlan {
        let template = request.filenameTemplate ?? ExportFilenameTemplate()
        let cleanedStem = SubtitleExporter.safeStem(request.stem)
        let resolvedEpisodeNumber = request.episodeNumber
            ?? ExportFilenameContext.inferEpisodeNumber(from: request.episodeTitle, fallbackStem: cleanedStem)
        let show = request.showName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? request.episodeTitle
            : request.showName
        let group = request.staffCredits?.groupName ?? ""

        let exportsASS = request.format.isStandalone ? request.format == .ass : request.includeASS
        let exportsSRT = request.format.isStandalone ? request.format == .srt : request.includeSRT
        let exportsVTT = request.format.isStandalone ? request.format == .vtt : request.includeVTT
        let exportsSUP = request.format.isStandalone ? request.format == .pgsSUP : request.includePGSSUP
        let exportsNotes = !request.format.isStandalone && request.includeReleaseNotes
        let exportsMKV = !request.format.isStandalone
            && (request.format == .mkv || request.includeMKVMux)
            && request.sourceVideoURL != nil
        let hasCustomOutputTracks = !request.outputTracks.isEmpty
            && !(request.outputTracks.count == 1 && request.outputTracks[0].kind == .englishFullDialogue)
        let hasDual = request.dualHonorificTracks.count >= 2
            || (request.outputTracks.contains(where: { $0.kind == .englishFullDialogue })
                && request.outputTracks.contains(where: { $0.kind == .englishHonorifics }))

        func baseContext(ext: String, lang: String, track: String, isStandalone: Bool = false, isReleaseNotes: Bool = false, isMuxedMKV: Bool = false) -> ExportFilenameContext {
            ExportFilenameContext(
                show: show,
                episodeNumber: resolvedEpisodeNumber,
                group: group,
                lang: lang,
                track: track,
                stem: cleanedStem,
                ext: ext,
                isStandalone: isStandalone,
                isReleaseNotes: isReleaseNotes,
                isMuxedMKV: isMuxedMKV
            )
        }

        func makeTarget(
            kind: MasteringExportTarget.Kind,
            url: URL,
            languageCode: String? = nil,
            trackTitle: String? = nil
        ) -> MasteringExportTarget {
            let collidesSource = (request.protectedInputURLs + [request.sourceVideoURL].compactMap { $0 })
                .contains { isSamePath($0, url) || ExportFileSafety.sameFile($0, url) }
            return MasteringExportTarget(
                kind: kind,
                languageCode: languageCode,
                trackTitle: trackTitle,
                url: url,
                willOverwriteExisting: fileExists(url),
                collidesWithSourceMedia: collidesSource
            )
        }

        var targets: [MasteringExportTarget] = []

        if exportsSRT {
            if hasCustomOutputTracks {
                let isMulti = request.outputTracks.count > 1
                for track in request.outputTracks where !track.cues.isEmpty {
                    let ctx = baseContext(ext: "srt", lang: track.languageCode, track: track.kind.filenameTrackToken)
                    let filename = track.sidecarFilename(
                        stem: cleanedStem,
                        fileExtension: "srt",
                        template: template.isConfigured ? template : nil,
                        context: ctx,
                        isMultiTrack: isMulti,
                        isStandalone: request.format.isStandalone
                    )
                    let url = request.directory.appending(path: filename, directoryHint: .notDirectory)
                    targets.append(makeTarget(kind: .srt, url: url, languageCode: track.languageCode, trackTitle: track.title))
                }
            } else {
                let ctx = baseContext(
                    ext: "srt",
                    lang: request.format.isStandalone ? "en" : "",
                    track: "English",
                    isStandalone: request.format.isStandalone
                )
                let url = template.resolveURL(in: request.directory, context: ctx)
                targets.append(makeTarget(kind: .srt, url: url, languageCode: request.format.isStandalone ? "en" : nil, trackTitle: "English"))
            }
        }

        if exportsASS {
            if hasCustomOutputTracks {
                let isMulti = request.outputTracks.count > 1
                for track in request.outputTracks where !track.cues.isEmpty {
                    let ctx = baseContext(ext: "ass", lang: track.languageCode, track: track.kind.filenameTrackToken)
                    let filename = track.sidecarFilename(
                        stem: cleanedStem,
                        fileExtension: "ass",
                        template: template.isConfigured ? template : nil,
                        context: ctx,
                        isMultiTrack: isMulti,
                        isStandalone: request.format.isStandalone
                    )
                    let url = request.directory.appending(path: filename, directoryHint: .notDirectory)
                    targets.append(makeTarget(kind: .ass, url: url, languageCode: track.languageCode, trackTitle: track.title))
                }
            } else if hasDual {
                for track in request.dualHonorificTracks {
                    let ctx = baseContext(ext: "ass", lang: track.languageCode, track: track.title)
                    let filename = track.sidecarFilename(
                        stem: cleanedStem,
                        fileExtension: "ass",
                        template: template.isConfigured ? template : nil,
                        context: ctx
                    )
                    let url = request.directory.appending(path: filename, directoryHint: .notDirectory)
                    targets.append(makeTarget(kind: .ass, url: url, languageCode: track.languageCode, trackTitle: track.title))
                }
            } else {
                let ctx = baseContext(
                    ext: "ass",
                    lang: request.format.isStandalone ? "en" : "",
                    track: "English",
                    isStandalone: request.format.isStandalone
                )
                let url = template.resolveURL(in: request.directory, context: ctx)
                targets.append(makeTarget(kind: .ass, url: url, languageCode: request.format.isStandalone ? "en" : nil, trackTitle: "English"))
            }
        }

        if exportsVTT {
            if hasCustomOutputTracks {
                let isMulti = request.outputTracks.count > 1
                for track in request.outputTracks where !track.cues.isEmpty {
                    let ctx = baseContext(ext: "vtt", lang: track.languageCode, track: track.kind.filenameTrackToken)
                    let filename = track.sidecarFilename(
                        stem: cleanedStem,
                        fileExtension: "vtt",
                        template: template.isConfigured ? template : nil,
                        context: ctx,
                        isMultiTrack: isMulti,
                        isStandalone: request.format.isStandalone
                    )
                    let url = request.directory.appending(path: filename, directoryHint: .notDirectory)
                    targets.append(makeTarget(kind: .vtt, url: url, languageCode: track.languageCode, trackTitle: track.title))
                }
            } else if hasDual {
                for track in request.dualHonorificTracks {
                    let ctx = baseContext(ext: "vtt", lang: track.languageCode, track: track.title)
                    let filename = track.sidecarFilename(
                        stem: cleanedStem,
                        fileExtension: "vtt",
                        template: template.isConfigured ? template : nil,
                        context: ctx
                    )
                    let url = request.directory.appending(path: filename, directoryHint: .notDirectory)
                    targets.append(makeTarget(kind: .vtt, url: url, languageCode: track.languageCode, trackTitle: track.title))
                }
            } else {
                let ctx = baseContext(
                    ext: "vtt",
                    lang: request.format.isStandalone ? "en" : "",
                    track: "English",
                    isStandalone: request.format.isStandalone
                )
                let url = template.resolveURL(in: request.directory, context: ctx)
                targets.append(makeTarget(kind: .vtt, url: url, languageCode: request.format.isStandalone ? "en" : nil, trackTitle: "English"))
            }
        }

        if exportsSUP {
            if hasCustomOutputTracks {
                let isMulti = request.outputTracks.count > 1
                for track in request.outputTracks where !track.cues.isEmpty {
                    let ctx = baseContext(ext: "sup", lang: track.languageCode, track: track.kind.filenameTrackToken)
                    let filename = track.sidecarFilename(
                        stem: cleanedStem,
                        fileExtension: "sup",
                        template: template.isConfigured ? template : nil,
                        context: ctx,
                        isMultiTrack: isMulti,
                        isStandalone: request.format.isStandalone
                    )
                    let url = request.directory.appending(path: filename, directoryHint: .notDirectory)
                    targets.append(makeTarget(kind: .sup, url: url, languageCode: track.languageCode, trackTitle: track.title))
                }
            } else if hasDual {
                for track in request.dualHonorificTracks {
                    let ctx = baseContext(ext: "sup", lang: track.languageCode, track: track.title)
                    let filename = track.sidecarFilename(
                        stem: cleanedStem,
                        fileExtension: "sup",
                        template: template.isConfigured ? template : nil,
                        context: ctx
                    )
                    let url = request.directory.appending(path: filename, directoryHint: .notDirectory)
                    targets.append(makeTarget(kind: .sup, url: url, languageCode: track.languageCode, trackTitle: track.title))
                }
            } else {
                let ctx = baseContext(
                    ext: "sup",
                    lang: request.format.isStandalone ? "en" : "",
                    track: "English",
                    isStandalone: request.format.isStandalone
                )
                let url = template.resolveURL(in: request.directory, context: ctx)
                targets.append(makeTarget(kind: .sup, url: url, languageCode: request.format.isStandalone ? "en" : nil, trackTitle: "English"))
            }
        }

        if exportsNotes {
            let ctx = baseContext(ext: "md", lang: "", track: "Notes", isReleaseNotes: true)
            let url = template.resolveURL(in: request.directory, context: ctx)
            targets.append(makeTarget(kind: .releaseNotes, url: url))
        }

        if exportsMKV, let source = request.sourceVideoURL {
            let proposedURL: URL
            if template.isConfigured {
                let ctx = baseContext(ext: "mkv", lang: "", track: "Master", isMuxedMKV: true)
                let candidate = template.resolveURL(in: request.directory, context: ctx)
                proposedURL = safeMKVOutputURL(
                    proposed: candidate,
                    sourceVideoURL: source,
                    in: request.directory,
                    fallbackStem: cleanedStem
                )
            } else {
                proposedURL = MKVMuxer.defaultOutputURL(
                    forSourceVideo: source,
                    inDirectory: request.directory,
                    stem: cleanedStem
                )
            }
            targets.append(makeTarget(kind: .mkv, url: proposedURL))
        }

        // Detect case-insensitive filename collisions across planned targets (macOS APFS is typically case-insensitive).
        var seenNames: Set<String> = []
        var duplicates: [String] = []
        for target in targets {
            let key = target.filename.lowercased()
            if !seenNames.insert(key).inserted, !duplicates.contains(target.filename) {
                duplicates.append(target.filename)
            }
        }

        let overwriting = targets.filter(\.willOverwriteExisting).map(\.url)
        let sourceCollisions = targets.filter(\.collidesWithSourceMedia).map(\.url)

        // Collect deduplicated font dependencies (configured ASS styles + explicitly attached font files).
        var fontDeps: [String] = []
        var seenFonts: Set<String> = []
        if exportsASS || exportsSUP {
            let styleFonts = request.assStyleProfile?.fontFamilies ?? [request.defaultASSFontName]
            let speakerFonts = request.speakerStyleOverrides.values.compactMap(\.fontName)
            for family in styleFonts + speakerFonts {
                let cleaned = family.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty, seenFonts.insert(cleaned.lowercased()).inserted {
                    fontDeps.append(cleaned)
                }
            }
        }
        for path in request.fontAttachmentPaths {
            let name = URL(fileURLWithPath: path).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, seenFonts.insert(name.lowercased()).inserted {
                fontDeps.append(name)
            }
        }

        return MasteringExportPlan(
            targets: targets,
            fontDependencies: fontDeps,
            includesReleaseNotes: exportsNotes,
            hasDualHonorifics: hasDual && (exportsASS || exportsVTT || exportsSUP),
            overwritingPaths: overwriting,
            duplicateFilenameCollisions: duplicates,
            sourceMediaCollisions: sourceCollisions
        )
    }

    /// Evaluates whether an episode satisfies the requested `MasteringPolicy`.
    public static func evaluateReadiness(
        _ snapshot: MasteringReadinessSnapshot,
        policy: MasteringPolicy
    ) -> MasteringReadinessEvaluation {
        var blocking: [String] = []
        var advisory: [String] = []

        if snapshot.exportableCueCount == 0 {
            blocking.append("No exportable subtitle cues.")
        }

        switch policy {
        case .draft:
            if snapshot.flaggedCueCount > 0 {
                advisory.append("\(snapshot.flaggedCueCount) flagged cue\(snapshot.flaggedCueCount == 1 ? "" : "s") remaining.")
            }
            if snapshot.openTheaterQCNotes > 0 {
                advisory.append("\(snapshot.openTheaterQCNotes) open Theater QC note\(snapshot.openTheaterQCNotes == 1 ? "" : "s").")
            }
            if snapshot.preExportQCErrors > 0 {
                advisory.append("\(snapshot.preExportQCErrors) Pre-Export QC error\(snapshot.preExportQCErrors == 1 ? "" : "s").")
            }
            if snapshot.preExportQCWarnings > 0 {
                advisory.append("\(snapshot.preExportQCWarnings) Pre-Export QC warning\(snapshot.preExportQCWarnings == 1 ? "" : "s").")
            }
            if snapshot.missingFontCount > 0 {
                advisory.append("\(snapshot.missingFontCount) missing font\(snapshot.missingFontCount == 1 ? "" : "s").")
            }

        case .standard:
            if snapshot.flaggedCueCount > 0 {
                blocking.append("\(snapshot.flaggedCueCount) flagged cue\(snapshot.flaggedCueCount == 1 ? "" : "s") must be reviewed.")
            }
            if snapshot.openTheaterQCNotes > 0 {
                blocking.append("\(snapshot.openTheaterQCNotes) open Theater QC note\(snapshot.openTheaterQCNotes == 1 ? "" : "s") must be resolved.")
            }
            if snapshot.preExportQCErrors > 0 {
                blocking.append("\(snapshot.preExportQCErrors) Pre-Export QC error\(snapshot.preExportQCErrors == 1 ? "" : "s") must be fixed.")
            }
            if snapshot.preExportQCWarnings > 0 {
                advisory.append("\(snapshot.preExportQCWarnings) advisory Pre-Export QC warning\(snapshot.preExportQCWarnings == 1 ? "" : "s").")
            }
            if snapshot.missingFontCount > 0 {
                advisory.append("\(snapshot.missingFontCount) missing font\(snapshot.missingFontCount == 1 ? "" : "s").")
            }

        case .strict:
            if snapshot.flaggedCueCount > 0 {
                blocking.append("\(snapshot.flaggedCueCount) flagged cue\(snapshot.flaggedCueCount == 1 ? "" : "s") must be reviewed.")
            }
            if snapshot.openTheaterQCNotes > 0 {
                blocking.append("\(snapshot.openTheaterQCNotes) open Theater QC note\(snapshot.openTheaterQCNotes == 1 ? "" : "s") must be resolved.")
            }
            if snapshot.preExportQCErrors > 0 {
                blocking.append("\(snapshot.preExportQCErrors) Pre-Export QC error\(snapshot.preExportQCErrors == 1 ? "" : "s") must be fixed.")
            }
            if snapshot.preExportQCWarnings > 0 {
                blocking.append("\(snapshot.preExportQCWarnings) Pre-Export QC warning\(snapshot.preExportQCWarnings == 1 ? "" : "s") must be resolved under Strict policy.")
            }
            if snapshot.missingFontCount > 0 {
                blocking.append("\(snapshot.missingFontCount) missing font\(snapshot.missingFontCount == 1 ? "" : "s") must be installed or attached under Strict policy.")
            }
        }

        return MasteringReadinessEvaluation(policy: policy, blockingReasons: blocking, advisoryWarnings: advisory)
    }

    /// Guarantees a planned `.mkv` output URL can never collide with `sourceVideoURL`.
    public static func safeMKVOutputURL(
        proposed: URL,
        sourceVideoURL: URL?,
        in directory: URL,
        fallbackStem: String
    ) -> URL {
        guard let sourceVideoURL else { return proposed }
        guard isSamePath(proposed, sourceVideoURL) else { return proposed }
        let base = proposed.deletingPathExtension().lastPathComponent
        let candidate = directory.appending(path: "\(base).muxed.mkv", directoryHint: .notDirectory)
        if !isSamePath(candidate, sourceVideoURL) {
            return candidate
        }
        return MKVMuxer.defaultOutputURL(forSourceVideo: sourceVideoURL, inDirectory: directory, stem: fallbackStem)
    }

    /// Computes the deterministic `MasteringFingerprint` covering every output-affecting mastering input.
    public static func computeMasteringFingerprint(_ input: MasteringFingerprintInput) -> MasteringFingerprint {
        MasteringFingerprint.compute(input)
    }

    // MARK: - 12-15b-2 Strict Unattended Auto-Master Readiness & Season Dry Run

    /// Evaluates strict unattended mastering readiness for one episode under `.draft`, `.standard`, or `.strict`.
    /// Unlike `SeasonProgressMatrixEngine`'s lenient dashboard hints, unattended Auto-Master refuses corrupt
    /// project stores, missing media, and (under `.strict`) stale required stages or unapproved lines.
    public static func evaluateAutoMasterReadiness(
        _ input: AutoMasterEpisodeInput,
        policy: MasteringPolicy
    ) -> MasteringReadinessEvaluation {
        var blocking: [String] = []
        var advisory: [String] = []

        if input.readiness.exportableCueCount == 0 {
            blocking.append("No exportable subtitle cues.")
        }

        let requiresVideo = !input.planRequest.format.isStandalone
            && (input.planRequest.format == .mkv || input.planRequest.includeMKVMux)
        if requiresVideo && (!input.readiness.hasSourceVideo || !input.sourceVideoReadable) {
            blocking.append("Source video file is missing or unreadable for MKV mastering.")
        }

        if input.alreadyVerifiedMatchingFingerprint {
            return MasteringReadinessEvaluation(
                policy: policy,
                blockingReasons: ["Already has a current Verified Master matching this Mastering Fingerprint."],
                advisoryWarnings: []
            )
        }

        switch policy {
        case .draft:
            // Draft allows advisory QC issues, flagged cues, open Theater QC notes, and stale stages.
            let base = evaluateReadiness(input.readiness, policy: .draft)
            advisory.append(contentsOf: base.advisoryWarnings)
            if input.theaterQCStoreUnreadable {
                advisory.append("Theater QC notes store could not be read.")
            }
            if !input.staleRequiredStages.isEmpty {
                advisory.append("\(input.staleRequiredStages.count) required extraction stage(s) are stale.")
            }

        case .standard:
            if !input.incompleteRequiredStages.isEmpty {
                let names = input.incompleteRequiredStages.map(\.title).joined(separator: ", ")
                blocking.append("Required extraction stage(s) incomplete: \(names).")
            }
            if input.theaterQCStoreUnreadable {
                blocking.append("Theater QC notes store is unreadable or corrupt.")
            }
            if input.exportHistoryStoreUnreadable {
                blocking.append("Export history store is unreadable or corrupt.")
            }
            let base = evaluateReadiness(input.readiness, policy: .standard)
            for reason in base.blockingReasons where !blocking.contains(reason) {
                blocking.append(reason)
            }
            advisory.append(contentsOf: base.advisoryWarnings)
            if !input.staleRequiredStages.isEmpty {
                let names = input.staleRequiredStages.map(\.title).joined(separator: ", ")
                advisory.append("Stale extraction cache(s): \(names).")
            }

        case .strict:
            if !input.incompleteRequiredStages.isEmpty {
                let names = input.incompleteRequiredStages.map(\.title).joined(separator: ", ")
                blocking.append("Required extraction stage(s) incomplete: \(names).")
            }
            if !input.staleRequiredStages.isEmpty {
                let names = input.staleRequiredStages.map(\.title).joined(separator: ", ")
                blocking.append("Stale required extraction stage(s) under Strict policy: \(names).")
            }
            if input.theaterQCStoreUnreadable {
                blocking.append("Theater QC notes store is unreadable or corrupt (never treated as satisfied under Strict policy).")
            }
            if input.checkpointsStoreUnreadable {
                blocking.append("Checkpoints store under Projects/ is unreadable or corrupt under Strict policy.")
            }
            if input.exportHistoryStoreUnreadable {
                blocking.append("Export history store under Projects/ is unreadable or corrupt under Strict policy.")
            }
            let base = evaluateReadiness(input.readiness, policy: .strict)
            for reason in base.blockingReasons where !blocking.contains(reason) {
                blocking.append(reason)
            }
            advisory.append(contentsOf: base.advisoryWarnings)
            if input.requireAllTextApprovedInStrict && input.unapprovedTextCueCount > 0 {
                blocking.append("\(input.unapprovedTextCueCount) cue\(input.unapprovedTextCueCount == 1 ? "" : "s") still need Text Approval under Strict policy.")
            }
            if input.requireAllTimingApprovedInStrict && input.unapprovedTimingCueCount > 0 {
                blocking.append("\(input.unapprovedTimingCueCount) cue\(input.unapprovedTimingCueCount == 1 ? "" : "s") still need Timing Approval under Strict policy.")
            }
        }

        return MasteringReadinessEvaluation(policy: policy, blockingReasons: blocking, advisoryWarnings: advisory)
    }

    /// Zero-side-effect Season Dry Run planner. Writes ZERO files and ZERO `EpisodeExportRecord` entries.
    /// Computes per-episode action (`willMaster` vs `willSkip`), resolved filenames, estimated bytes vs.
    /// destination volume free space, and season-wide duplicate filename & source-media collisions.
    public static func buildSeasonDryRunPlan(
        episodes inputs: [AutoMasterEpisodeInput],
        policy: MasteringPolicy,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        availableVolumeBytes: (URL) -> Int64? = defaultAvailableVolumeBytes
    ) -> SeasonDryRunPlan {
        // Build canonical set of EVERY episode's source video path across the season so no episode can
        // ever clobber another episode's source video either.
        var sourcePathsByCanonical: [String: String] = [:]
        for input in inputs {
            for sourceURL in input.planRequest.protectedInputURLs + [input.planRequest.sourceVideoURL].compactMap({ $0 }) {
                let key = canonicalPathKey(sourceURL)
                sourcePathsByCanonical[key] = input.episodeTitle
            }
        }

        var exportPlans: [UUID: MasteringExportPlan] = [:]
        var evaluations: [UUID: MasteringReadinessEvaluation] = [:]
        var targetPathOccurrences: [String: [(jobID: UUID, title: String, url: URL)]] = [:]

        for input in inputs {
            let plan = buildExportPlan(input.planRequest, fileExists: fileExists)
            let evaluation = evaluateAutoMasterReadiness(input, policy: policy)
            exportPlans[input.jobID] = plan
            evaluations[input.jobID] = evaluation

            for target in plan.targets {
                let key = canonicalPathKey(target.url)
                targetPathOccurrences[key, default: []].append((input.jobID, input.episodeTitle, target.url))
            }
        }

        var collisions: [SeasonDryRunCollision] = []
        var collisionReasonsByJob: [UUID: [String]] = [:]

        // 1. Season-wide duplicate output filenames / paths across episodes (or within one episode).
        for (pathKey, occurrences) in targetPathOccurrences.sorted(by: { $0.key < $1.key }) where occurrences.count > 1 {
            let sampleURL = occurrences[0].url
            let titles = Array(Set(occurrences.map(\.title))).sorted()
            collisions.append(
                SeasonDryRunCollision(
                    id: "dup:\(pathKey)",
                    kind: .duplicateOutputFilename,
                    path: sampleURL.path,
                    filename: sampleURL.lastPathComponent,
                    involvedEpisodeTitles: titles
                )
            )
            let reason = "Filename collision: multiple episodes resolve to “\(sampleURL.lastPathComponent)”."
            for occ in occurrences {
                if collisionReasonsByJob[occ.jobID]?.contains(reason) != true {
                    collisionReasonsByJob[occ.jobID, default: []].append(reason)
                }
            }
        }

        // 2. Any planned target path colliding with ANY episode's source video path.
        for input in inputs {
            guard let plan = exportPlans[input.jobID] else { continue }
            for target in plan.targets {
                let key = canonicalPathKey(target.url)
                if target.collidesWithSourceMedia || sourcePathsByCanonical[key] != nil {
                    let ownerTitle = sourcePathsByCanonical[key] ?? input.episodeTitle
                    let collisionID = "src:\(input.jobID.uuidString):\(key)"
                    collisions.append(
                        SeasonDryRunCollision(
                            id: collisionID,
                            kind: .collidesWithSourceMedia,
                            path: target.url.path,
                            filename: target.filename,
                            involvedEpisodeTitles: Array(Set([input.episodeTitle, ownerTitle])).sorted()
                        )
                    )
                    let reason = "Target “\(target.filename)” collides with source video or another queued input."
                    if collisionReasonsByJob[input.jobID]?.contains(reason) != true {
                        collisionReasonsByJob[input.jobID, default: []].append(reason)
                    }
                }
            }
        }

        // 3. Assemble episode dry-run entries & estimate total bytes for episodes that willMaster.
        var episodePlans: [SeasonDryRunEpisodePlan] = []
        episodePlans.reserveCapacity(inputs.count)
        var totalEstimatedBytes: Int64 = 0
        var firstWritableDirectory: URL?

        for input in inputs {
            let plan = exportPlans[input.jobID] ?? MasteringExportPlan()
            let evaluation = evaluations[input.jobID] ?? MasteringReadinessEvaluation(policy: policy)
            let jobCollisions = collisionReasonsByJob[input.jobID] ?? []
            var allBlockers = evaluation.blockingReasons + jobCollisions
            if plan.targets.isEmpty && allBlockers.isEmpty {
                allBlockers.append("No output formats are selected.")
            }

            let estimatedBytes = estimateOutputBytes(plan: plan, sourceVideoByteSize: input.sourceVideoByteSize)
            let action: SeasonDryRunAction
            if allBlockers.isEmpty {
                action = .willMaster
                totalEstimatedBytes += estimatedBytes
                if firstWritableDirectory == nil {
                    firstWritableDirectory = input.planRequest.directory
                }
            } else {
                action = .willSkip(reasons: allBlockers)
            }

            episodePlans.append(
                SeasonDryRunEpisodePlan(
                    jobID: input.jobID,
                    episodeTitle: input.episodeTitle,
                    presetName: input.presetName,
                    action: action,
                    policyEvaluation: evaluation,
                    exportPlan: plan,
                    targetDirectory: input.planRequest.directory,
                    resolvedFilenames: plan.previewFilenames,
                    estimatedOutputBytes: estimatedBytes,
                    masteringFingerprint: input.masteringFingerprint
                )
            )
        }

        let probeDir = firstWritableDirectory ?? inputs.first?.planRequest.directory
        let freeBytes = probeDir.flatMap(availableVolumeBytes)

        return SeasonDryRunPlan(
            policy: policy,
            episodes: episodePlans,
            collisions: collisions,
            totalEstimatedBytes: totalEstimatedBytes,
            destinationFreeBytes: freeBytes
        )
    }

    /// Evaluates thermal state and Low Power Mode to determine calm batching behavior between episodes.
    public static func thermalBatchDecision(
        thermalState: ProcessInfo.ThermalState,
        isLowPowerMode: Bool,
        pauseOnLowPowerMode: Bool
    ) -> AutoMasterThermalAction {
        switch thermalState {
        case .critical:
            return .pauseForThermalCritical(
                reason: "macOS thermal state is Critical — Auto-Master paused automatically to protect hardware. Waiting for thermals to cool or click Resume."
            )
        case .serious:
            return .cooldown(
                seconds: 15,
                reason: "macOS thermal state is Serious — inserting a 15-second cool-down pause before the next episode."
            )
        case .nominal, .fair:
            if isLowPowerMode && pauseOnLowPowerMode {
                return .pauseForLowPowerMode(
                    reason: "macOS Low Power Mode is active — Auto-Master paused (disable Pause on Low Power Mode or click Resume to continue)."
                )
            }
            return .proceed
        @unknown default:
            return .proceed
        }
    }

    public static func defaultAvailableVolumeBytes(for directory: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        let existingDir = FileManager.default.fileExists(atPath: directory.path)
            ? directory
            : directory.deletingLastPathComponent()
        guard let values = try? existingDir.resourceValues(forKeys: keys) else { return nil }
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        if let regular = values.volumeAvailableCapacity, regular > 0 {
            return Int64(regular)
        }
        return nil
    }

    private static func estimateOutputBytes(plan: MasteringExportPlan, sourceVideoByteSize: Int64) -> Int64 {
        var bytes: Int64 = 0
        for target in plan.targets {
            switch target.kind {
            case .mkv:
                bytes += max(sourceVideoByteSize, 1_048_576) + 2_097_152
            case .sup:
                bytes += 33_554_432
            case .ass, .srt, .vtt, .releaseNotes:
                bytes += 262_144
            }
        }
        return bytes
    }

    private static func canonicalPathKey(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
    }

    private static func isSamePath(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

// MARK: - 12-15b-2 Season Auto-Master & Dry Run Domain Types

/// Full pure-Swift snapshot of one episode evaluated for unattended Season Auto-Master.
public struct AutoMasterEpisodeInput: Equatable, Identifiable, Sendable {
    public var id: UUID { jobID }
    public var jobID: UUID
    public var episodeTitle: String
    public var presetName: String
    public var planRequest: MasteringExportPlanRequest
    public var readiness: MasteringReadinessSnapshot
    public var sourceVideoReadable: Bool
    public var sourceVideoByteSize: Int64
    public var theaterQCStoreUnreadable: Bool
    public var checkpointsStoreUnreadable: Bool
    public var exportHistoryStoreUnreadable: Bool
    public var staleRequiredStages: [PipelineStage]
    public var incompleteRequiredStages: [PipelineStage]
    public var unapprovedTextCueCount: Int
    public var unapprovedTimingCueCount: Int
    public var requireAllTextApprovedInStrict: Bool
    public var requireAllTimingApprovedInStrict: Bool
    public var masteringFingerprint: String
    public var alreadyVerifiedMatchingFingerprint: Bool

    public init(
        jobID: UUID = UUID(),
        episodeTitle: String,
        presetName: String = "Default",
        planRequest: MasteringExportPlanRequest,
        readiness: MasteringReadinessSnapshot,
        sourceVideoReadable: Bool = true,
        sourceVideoByteSize: Int64 = 0,
        theaterQCStoreUnreadable: Bool = false,
        checkpointsStoreUnreadable: Bool = false,
        exportHistoryStoreUnreadable: Bool = false,
        staleRequiredStages: [PipelineStage] = [],
        incompleteRequiredStages: [PipelineStage] = [],
        unapprovedTextCueCount: Int = 0,
        unapprovedTimingCueCount: Int = 0,
        requireAllTextApprovedInStrict: Bool = false,
        requireAllTimingApprovedInStrict: Bool = false,
        masteringFingerprint: String = "",
        alreadyVerifiedMatchingFingerprint: Bool = false
    ) {
        self.jobID = jobID
        self.episodeTitle = episodeTitle
        self.presetName = presetName
        self.planRequest = planRequest
        self.readiness = readiness
        self.sourceVideoReadable = sourceVideoReadable
        self.sourceVideoByteSize = max(0, sourceVideoByteSize)
        self.theaterQCStoreUnreadable = theaterQCStoreUnreadable
        self.checkpointsStoreUnreadable = checkpointsStoreUnreadable
        self.exportHistoryStoreUnreadable = exportHistoryStoreUnreadable
        self.staleRequiredStages = staleRequiredStages
        self.incompleteRequiredStages = incompleteRequiredStages
        self.unapprovedTextCueCount = max(0, unapprovedTextCueCount)
        self.unapprovedTimingCueCount = max(0, unapprovedTimingCueCount)
        self.requireAllTextApprovedInStrict = requireAllTextApprovedInStrict
        self.requireAllTimingApprovedInStrict = requireAllTimingApprovedInStrict
        self.masteringFingerprint = masteringFingerprint
        self.alreadyVerifiedMatchingFingerprint = alreadyVerifiedMatchingFingerprint
    }
}

/// Per-episode action resolved by a zero-side-effect Season Dry Run.
public enum SeasonDryRunAction: Equatable, Hashable, Codable, Sendable {
    case willMaster
    case willSkip(reasons: [String])

    public var isWillMaster: Bool {
        if case .willMaster = self { return true }
        return false
    }

    public var skipReasons: [String] {
        if case .willSkip(let reasons) = self { return reasons }
        return []
    }
}

/// Season-wide filename or source-media collision discovered during Dry Run.
public struct SeasonDryRunCollision: Equatable, Hashable, Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case duplicateOutputFilename = "duplicate_output_filename"
        case collidesWithSourceMedia = "collides_with_source_media"
    }

    public var id: String
    public var kind: Kind
    public var path: String
    public var filename: String
    public var involvedEpisodeTitles: [String]

    public init(id: String, kind: Kind, path: String, filename: String, involvedEpisodeTitles: [String]) {
        self.id = id
        self.kind = kind
        self.path = path
        self.filename = filename
        self.involvedEpisodeTitles = involvedEpisodeTitles
    }
}

/// Dry Run resolution for one episode.
public struct SeasonDryRunEpisodePlan: Equatable, Identifiable, Sendable {
    public var id: UUID { jobID }
    public var jobID: UUID
    public var episodeTitle: String
    public var presetName: String
    public var action: SeasonDryRunAction
    public var policyEvaluation: MasteringReadinessEvaluation
    public var exportPlan: MasteringExportPlan
    public let approvedDestinations: [String]
    public var targetDirectory: URL
    public var resolvedFilenames: [String]
    public var estimatedOutputBytes: Int64
    public var masteringFingerprint: String

    public init(
        jobID: UUID,
        episodeTitle: String,
        presetName: String,
        action: SeasonDryRunAction,
        policyEvaluation: MasteringReadinessEvaluation,
        exportPlan: MasteringExportPlan,
        targetDirectory: URL,
        resolvedFilenames: [String],
        estimatedOutputBytes: Int64,
        masteringFingerprint: String
    ) {
        self.jobID = jobID
        self.episodeTitle = episodeTitle
        self.presetName = presetName
        self.action = action
        self.policyEvaluation = policyEvaluation
        self.exportPlan = exportPlan
        self.approvedDestinations = exportPlan.resolvedDestinations
        self.targetDirectory = targetDirectory
        self.resolvedFilenames = resolvedFilenames
        self.estimatedOutputBytes = max(0, estimatedOutputBytes)
        self.masteringFingerprint = masteringFingerprint
    }
}

/// Complete Season Dry Run plan computed with zero filesystem writes and zero history records.
public struct SeasonDryRunPlan: Equatable, Sendable {
    public var policy: MasteringPolicy
    public var episodes: [SeasonDryRunEpisodePlan]
    public var collisions: [SeasonDryRunCollision]
    public var totalEstimatedBytes: Int64
    public var destinationFreeBytes: Int64?

    public init(
        policy: MasteringPolicy,
        episodes: [SeasonDryRunEpisodePlan],
        collisions: [SeasonDryRunCollision] = [],
        totalEstimatedBytes: Int64 = 0,
        destinationFreeBytes: Int64? = nil
    ) {
        self.policy = policy
        self.episodes = episodes
        self.collisions = collisions
        self.totalEstimatedBytes = max(0, totalEstimatedBytes)
        self.destinationFreeBytes = destinationFreeBytes
    }

    public var willMasterCount: Int { episodes.count(where: { $0.action.isWillMaster }) }
    public var willSkipCount: Int { episodes.count(where: { !$0.action.isWillMaster }) }
    public var hasBlockingCollisions: Bool { !collisions.isEmpty }
    public var hasInsufficientDiskSpace: Bool {
        guard let free = destinationFreeBytes else { return false }
        return totalEstimatedBytes > free
    }
}

/// Distinct outcome for one episode processed by the Season Auto-Master queue.
public enum SeasonAutoMasterEpisodeOutcome: Equatable, Hashable, Codable, Sendable {
    case verified
    case exportedUnverified
    case skipped(reasons: [String])
    case failed(reason: String)

    public var title: String {
        switch self {
        case .verified: "Verified"
        case .exportedUnverified: "Exported (Unverified)"
        case .skipped: "Skipped"
        case .failed: "Failed"
        }
    }

    public var symbol: String {
        switch self {
        case .verified: "checkmark.seal.fill"
        case .exportedUnverified: "checkmark.circle.fill"
        case .skipped: "arrow.uturn.right.circle"
        case .failed: "xmark.octagon.fill"
        }
    }

    public var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    public var detailText: String {
        switch self {
        case .verified: "Verified MKV master promoted cleanly."
        case .exportedUnverified: "Exported without MKV verification."
        case .skipped(let reasons): reasons.joined(separator: " ")
        case .failed(let reason): reason
        }
    }
}

/// Per-episode outcome recorded inside a `SeasonAutoMasterRunSummary`.
public struct SeasonAutoMasterEpisodeResult: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID { jobID }
    public var jobID: UUID
    public var episodeTitle: String
    public var presetName: String
    public var outcome: SeasonAutoMasterEpisodeOutcome
    public var outputFilenames: [String]
    public var masteringFingerprint: String
    public var verificationReport: MasterVerificationReport?
    public var fontPortabilityState: FontPortabilityState?
    public var completedAtMs: Int64

    public init(
        jobID: UUID,
        episodeTitle: String,
        presetName: String,
        outcome: SeasonAutoMasterEpisodeOutcome,
        outputFilenames: [String] = [],
        masteringFingerprint: String = "",
        verificationReport: MasterVerificationReport? = nil,
        fontPortabilityState: FontPortabilityState? = nil,
        completedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) {
        self.jobID = jobID
        self.episodeTitle = episodeTitle
        self.presetName = presetName
        self.outcome = outcome
        self.outputFilenames = outputFilenames
        self.masteringFingerprint = masteringFingerprint
        self.verificationReport = verificationReport
        self.fontPortabilityState = fontPortabilityState
        self.completedAtMs = completedAtMs
    }
}

/// Summary of one Season Auto-Master queue run, strictly separating Verified, Exported (Unverified),
/// Skipped, and Failed episode counts.
public struct SeasonAutoMasterRunSummary: Codable, Equatable, Hashable, Sendable {
    public var runID: UUID
    public var startedAtMs: Int64
    public var finishedAtMs: Int64
    public var policy: MasteringPolicy
    public var wasCancelled: Bool
    public var results: [SeasonAutoMasterEpisodeResult]

    public init(
        runID: UUID = UUID(),
        startedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        finishedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        policy: MasteringPolicy,
        wasCancelled: Bool = false,
        results: [SeasonAutoMasterEpisodeResult] = []
    ) {
        self.runID = runID
        self.startedAtMs = startedAtMs
        self.finishedAtMs = finishedAtMs
        self.policy = policy
        self.wasCancelled = wasCancelled
        self.results = results
    }

    public var verifiedCount: Int {
        results.count { if case .verified = $0.outcome { true } else { false } }
    }
    public var exportedUnverifiedCount: Int {
        results.count { if case .exportedUnverified = $0.outcome { true } else { false } }
    }
    public var skippedCount: Int {
        results.count { if case .skipped = $0.outcome { true } else { false } }
    }
    public var failedCount: Int {
        results.count { if case .failed = $0.outcome { true } else { false } }
    }
    public var failedJobIDs: [UUID] {
        results.filter(\.outcome.isFailed).map(\.jobID)
    }
}

/// Thermal & Low Power Mode pacing action evaluated before each episode in the Season Auto-Master queue.
public enum AutoMasterThermalAction: Equatable, Sendable {
    case proceed
    case cooldown(seconds: Int, reason: String)
    case pauseForThermalCritical(reason: String)
    case pauseForLowPowerMode(reason: String)
}

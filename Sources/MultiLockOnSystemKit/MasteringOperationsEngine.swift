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

    public init(
        subtitleRevision: Int,
        assStyleOptions: ASSStyleOptions = .default,
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        staffCredits: ShowStaffCredits? = nil,
        chapters: [MasteringChapterInput] = [],
        fontAttachments: [MasteringFontAttachmentInput] = [],
        honorifics: MasteringHonorificsInput = MasteringHonorificsInput(),
        sourceMediaFingerprint: String? = nil,
        extraTemplateIdentities: [String] = []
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

        let payload = [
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
        ].joined(separator: "\n")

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
        case mkv
        case releaseNotes

        public var fileExtension: String {
            switch self {
            case .ass: "ass"
            case .srt: "srt"
            case .vtt: "vtt"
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
    public var sourceVideoURL: URL?
    public var format: SubtitleExportFormat
    public var includeASS: Bool
    public var includeSRT: Bool
    public var includeVTT: Bool
    public var includeReleaseNotes: Bool
    public var includeMKVMux: Bool
    /// Paired honorific tracks (`eng` + `enm`) when Dual Honorifics export is enabled; empty for single-track export.
    public var dualHonorificTracks: [HonorificsExportTrack]
    public var stem: String
    public var showName: String
    public var episodeTitle: String
    public var episodeNumber: Int?
    public var staffCredits: ShowStaffCredits?
    public var filenameTemplate: ExportFilenameTemplate?
    public var fontAttachmentPaths: [String]
    public var assStyleProfile: ShowPresetASSStyleProfile?
    public var defaultASSFontName: String
    public var policy: MasteringPolicy

    public init(
        directory: URL,
        sourceVideoURL: URL? = nil,
        format: SubtitleExportFormat,
        includeASS: Bool = true,
        includeSRT: Bool = false,
        includeVTT: Bool = false,
        includeReleaseNotes: Bool = false,
        includeMKVMux: Bool = false,
        dualHonorificTracks: [HonorificsExportTrack] = [],
        stem: String,
        showName: String = "",
        episodeTitle: String = "",
        episodeNumber: Int? = nil,
        staffCredits: ShowStaffCredits? = nil,
        filenameTemplate: ExportFilenameTemplate? = nil,
        fontAttachmentPaths: [String] = [],
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        defaultASSFontName: String = "Arial",
        policy: MasteringPolicy = .standard
    ) {
        self.directory = directory
        self.sourceVideoURL = sourceVideoURL
        self.format = format
        self.includeASS = includeASS
        self.includeSRT = includeSRT
        self.includeVTT = includeVTT
        self.includeReleaseNotes = includeReleaseNotes
        self.includeMKVMux = includeMKVMux
        self.dualHonorificTracks = dualHonorificTracks
        self.stem = stem
        self.showName = showName
        self.episodeTitle = episodeTitle
        self.episodeNumber = episodeNumber
        self.staffCredits = staffCredits
        self.filenameTemplate = filenameTemplate
        self.fontAttachmentPaths = fontAttachmentPaths
        self.assStyleProfile = assStyleProfile
        self.defaultASSFontName = defaultASSFontName
        self.policy = policy
    }

    public static func == (lhs: MasteringExportPlanRequest, rhs: MasteringExportPlanRequest) -> Bool {
        lhs.directory == rhs.directory
            && lhs.sourceVideoURL == rhs.sourceVideoURL
            && lhs.format == rhs.format
            && lhs.includeASS == rhs.includeASS
            && lhs.includeSRT == rhs.includeSRT
            && lhs.includeVTT == rhs.includeVTT
            && lhs.includeReleaseNotes == rhs.includeReleaseNotes
            && lhs.includeMKVMux == rhs.includeMKVMux
            && lhs.dualHonorificTracks.map(\.languageCode) == rhs.dualHonorificTracks.map(\.languageCode)
            && lhs.stem == rhs.stem
            && lhs.showName == rhs.showName
            && lhs.episodeTitle == rhs.episodeTitle
            && lhs.episodeNumber == rhs.episodeNumber
            && lhs.staffCredits == rhs.staffCredits
            && lhs.filenameTemplate == rhs.filenameTemplate
            && lhs.fontAttachmentPaths == rhs.fontAttachmentPaths
            && lhs.assStyleProfile == rhs.assStyleProfile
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

    public var hasBlockingCollisions: Bool {
        !duplicateFilenameCollisions.isEmpty || !sourceMediaCollisions.isEmpty
    }

    public var assTargets: [MasteringExportTarget] { targets.filter { $0.kind == .ass } }
    public var vttTargets: [MasteringExportTarget] { targets.filter { $0.kind == .vtt } }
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
        let exportsNotes = !request.format.isStandalone && request.includeReleaseNotes
        let exportsMKV = !request.format.isStandalone
            && (request.format == .mkv || request.includeMKVMux)
            && request.sourceVideoURL != nil
        let hasDual = request.dualHonorificTracks.count >= 2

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
            let collidesSource = request.sourceVideoURL.map { isSamePath($0, url) } ?? false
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
            let ctx = baseContext(
                ext: "srt",
                lang: request.format.isStandalone ? "en" : "",
                track: "English",
                isStandalone: request.format.isStandalone
            )
            let url = template.resolveURL(in: request.directory, context: ctx)
            targets.append(makeTarget(kind: .srt, url: url, languageCode: request.format.isStandalone ? "en" : nil, trackTitle: "English"))
        }

        if exportsASS {
            if hasDual {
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
            if hasDual {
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
        if exportsASS {
            let styleFonts = request.assStyleProfile?.fontFamilies ?? [request.defaultASSFontName]
            for family in styleFonts {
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
            hasDualHonorifics: hasDual && (exportsASS || exportsVTT),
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

    private static func isSamePath(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

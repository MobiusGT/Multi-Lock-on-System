import Foundation

// MARK: - Output Track Kind (12-20b-1 Signs & Songs Track Builder)

/// Independent subtitle output tracks supported by the Signs & Songs Track Builder.
public enum SubtitleOutputTrackKind: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case englishFullDialogue
    case englishHonorifics
    case englishSignsAndSongs
    case englishSignsOnly
    case japaneseOriginal
    case romaji

    public var id: String { rawValue }

    /// ISO 639-2/B Matroska language metadata code.
    /// Keeps intentional MLS `enm` metadata on Honorifics, `eng` on Signs & Songs / Signs Only,
    /// and `jpn` on Japanese Original and Romaji.
    public var languageCode: String {
        switch self {
        case .englishFullDialogue: "eng"
        case .englishHonorifics: "enm"
        case .englishSignsAndSongs: "eng"
        case .englishSignsOnly: "eng"
        case .japaneseOriginal: "jpn"
        case .romaji: "jpn"
        }
    }

    /// Canonical Matroska track title.
    public var mkvTitle: String {
        switch self {
        case .englishFullDialogue: "English"
        case .englishHonorifics: "English (Honorifics)"
        case .englishSignsAndSongs: "English (Signs & Songs)"
        case .englishSignsOnly: "English (Signs Only)"
        case .japaneseOriginal: "Japanese"
        case .romaji: "Japanese (Romaji)"
        }
    }

    /// Matroska track title accounting for paired Dual Honorifics tracks.
    public func mkvTitle(pairedWithHonorifics: Bool) -> String {
        if self == .englishFullDialogue && pairedWithHonorifics {
            return "English (No Honorifics)"
        }
        return mkvTitle
    }

    /// Human-readable label shown in the Export Sheet Track Builder.
    public var displayName: String {
        switch self {
        case .englishFullDialogue: "English Full Dialogue"
        case .englishHonorifics: "English Full Dialogue with Honorifics"
        case .englishSignsAndSongs: "English Signs & Songs"
        case .englishSignsOnly: "English Signs Only"
        case .japaneseOriginal: "Japanese Original"
        case .romaji: "Romaji"
        }
    }

    /// Concise help text explaining what cues this track includes by default.
    public var summary: String {
        switch self {
        case .englishFullDialogue:
            "All dialogue, signs, and song cues in English (honorifics follow your Show Preset policy)."
        case .englishHonorifics:
            "Full English dialogue keeping Japanese honorifics (-san, -kun, -chan, etc.) with enm metadata."
        case .englishSignsAndSongs:
            "Typeset signs, forced bitmap cues, untranslated foreign dialogue, and OP/ED song & karaoke cues."
        case .englishSignsOnly:
            "Typeset signs and forced non-dialogue cues only (excludes OP/ED songs and karaoke)."
        case .japaneseOriginal:
            "Original Japanese transcript / closed-caption lines (jpn) when available."
        case .romaji:
            "ASCII Modified Hepburn romanized lines or lyrics (jpn, Japanese (Romaji)) when available."
        }
    }

    /// Safe token substituted for `{track}` in `ExportFilenameTemplate`.
    public var filenameTrackToken: String {
        switch self {
        case .englishFullDialogue: "English"
        case .englishHonorifics: "Honorifics"
        case .englishSignsAndSongs: "Signs_Songs"
        case .englishSignsOnly: "Signs"
        case .japaneseOriginal: "Japanese"
        case .romaji: "Romaji"
        }
    }

    /// Default multi-track sidecar suffix before `.ext` when no custom filename template is configured.
    public var defaultSidecarSuffix: String {
        switch self {
        case .englishFullDialogue: ".eng"
        case .englishHonorifics: ".enm"
        case .englishSignsAndSongs: ".eng.signs_songs"
        case .englishSignsOnly: ".eng.signs"
        case .japaneseOriginal: ".jpn"
        case .romaji: ".jpn.romaji"
        }
    }

    /// Disambiguation suffix appended when a custom template omits `{track}` and multiple tracks share
    /// the same `{lang}` code (`eng` or `jpn`).
    public var trackDisambiguationSuffix: String? {
        switch self {
        case .englishSignsAndSongs: "signs_songs"
        case .englishSignsOnly: "signs"
        case .romaji: "romaji"
        case .englishFullDialogue, .englishHonorifics, .japaneseOriginal: nil
        }
    }

    /// Whether OP/ED `.ass` templates and synthesized karaoke bundles should merge into this track's `.ass`.
    public var includesSongAndKaraokeBundles: Bool {
        switch self {
        case .englishFullDialogue, .englishHonorifics, .englishSignsAndSongs: true
        case .englishSignsOnly, .japaneseOriginal, .romaji: false
        }
    }

    /// Tracks that pull from alternate source text fields (`sttJapanese` / `romajiText`) and gray out when empty.
    public var requiresAlternateSourceText: Bool {
        self == .japaneseOriginal || self == .romaji
    }
}

// MARK: - Per-Cue Inclusion Override

/// Manual per-cue inclusion/exclusion override for one output track without mutating underlying cue text/timing.
public struct TrackCueInclusionOverride: Identifiable, Hashable, Equatable, Codable, Sendable {
    public var cueID: UUID
    public var trackKind: SubtitleOutputTrackKind
    public var included: Bool

    public var id: String { "\(cueID.uuidString):\(trackKind.rawValue)" }

    public init(cueID: UUID, trackKind: SubtitleOutputTrackKind, included: Bool) {
        self.cueID = cueID
        self.trackKind = trackKind
        self.included = included
    }
}

// MARK: - Cue Input & Built Track

/// Pure-Swift cue input consumed by `SubtitleTrackBuilderEngine`.
public struct TrackBuilderCueInput: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var cue: ExportableSubtitleCue
    public var isForced: Bool
    public var isSongOrKaraoke: Bool
    public var isUntranslatedForeignDialogue: Bool
    public var styleName: String?
    public var sttJapanese: String?
    public var romajiText: String?
    public var englishWithHonorifics: String?
    public var honorificSpans: [WorkerHonorificSpan]

    public init(
        id: UUID = UUID(),
        cue: ExportableSubtitleCue,
        isForced: Bool = false,
        isSongOrKaraoke: Bool = false,
        isUntranslatedForeignDialogue: Bool = false,
        styleName: String? = nil,
        sttJapanese: String? = nil,
        romajiText: String? = nil,
        englishWithHonorifics: String? = nil,
        honorificSpans: [WorkerHonorificSpan] = []
    ) {
        self.id = id
        self.cue = cue
        self.isForced = isForced
        self.isSongOrKaraoke = isSongOrKaraoke
        self.isUntranslatedForeignDialogue = isUntranslatedForeignDialogue
        let trimmedStyle = styleName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.styleName = (trimmedStyle?.isEmpty == false) ? trimmedStyle : nil
        let trimmedJP = sttJapanese?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sttJapanese = (trimmedJP?.isEmpty == false) ? trimmedJP : nil
        let trimmedRomaji = romajiText?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.romajiText = (trimmedRomaji?.isEmpty == false) ? trimmedRomaji : nil
        let trimmedHon = englishWithHonorifics?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.englishWithHonorifics = (trimmedHon?.isEmpty == false) ? trimmedHon : nil
        self.honorificSpans = honorificSpans
    }

    /// Resolved Romaji source text, falling back to `cue.romajiComment` when present.
    public var resolvedRomajiText: String? {
        if let romajiText, !romajiText.isEmpty { return romajiText }
        let comment = cue.romajiComment?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (comment?.isEmpty == false) ? comment : nil
    }
}

/// One deterministically built output subtitle track ready for `.ass`/`.srt`/`.vtt` writing and MKV muxing.
public struct BuiltSubtitleTrack: Identifiable, Equatable, Sendable {
    public var id: String { kind.rawValue }
    public var kind: SubtitleOutputTrackKind
    public var languageCode: String
    public var title: String
    public var isDefault: Bool
    public var isForced: Bool
    public var cues: [ExportableSubtitleCue]
    public var matchedCueIDs: [UUID]

    public init(
        kind: SubtitleOutputTrackKind,
        languageCode: String? = nil,
        title: String? = nil,
        isDefault: Bool = false,
        isForced: Bool = false,
        cues: [ExportableSubtitleCue],
        matchedCueIDs: [UUID] = []
    ) {
        self.kind = kind
        self.languageCode = languageCode ?? kind.languageCode
        self.title = title ?? kind.mkvTitle
        self.isDefault = isDefault
        self.isForced = isForced
        self.cues = cues
        self.matchedCueIDs = matchedCueIDs
    }

    public func sidecarFilename(
        stem: String,
        fileExtension: String = "ass",
        template: ExportFilenameTemplate? = nil,
        context: ExportFilenameContext? = nil,
        isMultiTrack: Bool = true,
        isStandalone: Bool = false
    ) -> String {
        SubtitleTrackBuilderEngine.sidecarFilename(
            for: kind,
            stem: stem,
            fileExtension: fileExtension,
            template: template,
            context: context,
            isMultiTrack: isMultiTrack,
            isStandalone: isStandalone
        )
    }

    public func muxInput(url: URL) -> MKVSubtitleTrackInput {
        MKVSubtitleTrackInput(
            url: url,
            title: title,
            languageCode: languageCode,
            isDefault: isDefault,
            isForced: isForced
        )
    }

    /// Renders this track as an `.ass` script, automatically suppressing OP/ED & karaoke bundles on
    /// non-song tracks (`Signs Only`, `Japanese Original`, `Romaji`).
    public func renderASS(options: SubtitleExportOptions = SubtitleExportOptions()) throws -> String {
        try Task.checkCancellation()
        let prepared = SubtitleExporter.preparedCues(cues, cleanup: options.cleanup)
        try Task.checkCancellation()
        guard !prepared.isEmpty else { throw SubtitleExportError.noExportableCues }
        var effectiveOptions = options
        effectiveOptions.reviewTrack = .init(title: title, language: languageCode, isDefault: isDefault, isForced: isForced)
        if !kind.includesSongAndKaraokeBundles {
            effectiveOptions.extraASSBundles = []
            effectiveOptions.commentedKaraokeCueUIDs = []
        }
        return ASSExporter.render(prepared, options: effectiveOptions)
    }

    public func renderSRT(options: SubtitleExportOptions = SubtitleExportOptions()) throws -> String {
        try Task.checkCancellation()
        let prepared = SubtitleExporter.preparedCues(cues, cleanup: options.cleanup)
        try Task.checkCancellation()
        guard !prepared.isEmpty else { throw SubtitleExportError.noExportableCues }
        return SRTExporter.render(prepared, timingOffsetMs: options.assStyle.globalTimingOffsetMs)
    }

    public func renderVTT(options: SubtitleExportOptions = SubtitleExportOptions()) throws -> String {
        try Task.checkCancellation()
        let prepared = SubtitleExporter.preparedCues(cues, cleanup: options.cleanup)
        try Task.checkCancellation()
        guard !prepared.isEmpty else { throw SubtitleExportError.noExportableCues }
        return VTTExporter.render(prepared, timingOffsetMs: options.assStyle.globalTimingOffsetMs)
    }
}

// MARK: - Mastering Fingerprint Track Summary

/// Compact output-track configuration hashed into `MasteringFingerprint` when non-default.
public struct MasteringOutputTracksInput: Equatable, Hashable, Codable, Sendable {
    public var selectedTracks: [SubtitleOutputTrackKind]
    public var overrides: [TrackCueInclusionOverride]

    public static let defaultSingleTrack = MasteringOutputTracksInput(
        selectedTracks: [.englishFullDialogue],
        overrides: []
    )

    public init(
        selectedTracks: [SubtitleOutputTrackKind] = [.englishFullDialogue],
        overrides: [TrackCueInclusionOverride] = []
    ) {
        var seen = Set<SubtitleOutputTrackKind>()
        let ordered = SubtitleOutputTrackKind.allCases.filter {
            selectedTracks.contains($0) && seen.insert($0).inserted
        }
        self.selectedTracks = ordered.isEmpty ? [.englishFullDialogue] : ordered
        self.overrides = overrides
    }

    /// True when only the default single English Full Dialogue track is selected with zero manual overrides.
    public var isDefaultSingleTrack: Bool {
        selectedTracks == [.englishFullDialogue] && overrides.isEmpty
    }
}

// MARK: - Signs & Songs Track Builder Engine

/// Deterministic pure-Swift classifier, filter, and filename resolver for the 6 independent output tracks.
public enum SubtitleTrackBuilderEngine: Sendable {

    // MARK: Classification

    private static let songKeywords: Set<String> = [
        "song", "songs", "karaoke", "kara", "op", "ed", "opening", "ending",
        "lyric", "lyrics", "insert", "insertsong", "theme", "chorus", "oped",
        "opromaji", "edromaji", "opkanji", "edkanji", "openglish", "edenglish",
        "romajilyrics", "kanjilyrics",
    ]

    private static let signKeywords: Set<String> = [
        "sign", "signs", "typeset", "typesetting", "title", "titles", "caption",
        "captions", "screen", "eyecatch", "next", "preview", "note", "notes",
        "tl", "tlnote", "board", "phone", "text", "letter", "credit", "credits",
        "banner", "label", "placard", "location", "date", "time", "chapter",
    ]

    private static let foreignKeywords: Set<String> = [
        "foreign", "untranslated", "alien", "nonenglish", "french", "german",
        "spanish", "italian", "russian", "latin", "chinese", "korean", "arabic",
    ]

    /// True when the cue represents an OP/ED song or karaoke line.
    public static func isSongOrKaraoke(_ input: TrackBuilderCueInput) -> Bool {
        if input.isSongOrKaraoke || !input.cue.song.isEmpty { return true }
        if matchesToken(in: input.cue.typesetCategory, against: songKeywords) { return true }
        if let style = input.styleName, matchesToken(in: style, against: songKeywords) { return true }
        let raw = input.cue.text
        if containsKaraokeOverrideTag(raw) { return true }
        let visible = stripASSTags(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if !visible.isEmpty,
           (visible.hasPrefix("♪") || visible.hasSuffix("♪")
               || visible.hasPrefix("♫") || visible.hasSuffix("♫"))
        {
            return true
        }
        return false
    }

    /// True when the cue represents a sign or typeset element (strictly excluding songs/karaoke).
    public static func isSignOrTypeset(_ input: TrackBuilderCueInput) -> Bool {
        guard !isSongOrKaraoke(input) else { return false }
        if input.cue.isTypeset { return true }
        if input.cue.typesetBounds != nil { return true }
        let cat = input.cue.typesetCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cat.isEmpty && !matchesToken(in: cat, against: foreignKeywords) {
            return true
        }
        if let style = input.styleName, matchesToken(in: style, against: signKeywords) {
            return true
        }
        if containsSignPositioningTag(input.cue.text) {
            return true
        }
        return false
    }

    /// True when the cue is a forced non-dialogue cue (e.g. PGS `0x40` / DVD `FSTA_DSP` forced bitmap cue).
    public static func isForcedNonDialogue(_ input: TrackBuilderCueInput) -> Bool {
        input.isForced && !isSongOrKaraoke(input)
    }

    /// True when the cue represents untranslated foreign dialogue.
    public static func isUntranslatedForeignDialogue(_ input: TrackBuilderCueInput) -> Bool {
        if input.isUntranslatedForeignDialogue { return true }
        if matchesToken(in: input.cue.typesetCategory, against: foreignKeywords) { return true }
        if let style = input.styleName, matchesToken(in: style, against: foreignKeywords) { return true }
        return false
    }

    /// Deterministic default inclusion before manual per-cue overrides are applied.
    public static func defaultIncludes(
        _ input: TrackBuilderCueInput,
        in kind: SubtitleOutputTrackKind
    ) -> Bool {
        guard !input.cue.isNoise else { return false }
        switch kind {
        case .englishFullDialogue:
            return hasVisibleText(input.cue.text)
        case .englishHonorifics:
            return hasVisibleText(input.englishWithHonorifics ?? input.cue.text)
        case .englishSignsAndSongs:
            guard hasVisibleText(input.cue.text) else { return false }
            return isSignOrTypeset(input)
                || isForcedNonDialogue(input)
                || isUntranslatedForeignDialogue(input)
                || isSongOrKaraoke(input)
        case .englishSignsOnly:
            guard hasVisibleText(input.cue.text) else { return false }
            guard !isSongOrKaraoke(input) else { return false }
            return isSignOrTypeset(input) || isForcedNonDialogue(input)
        case .japaneseOriginal:
            return hasVisibleText(input.sttJapanese)
        case .romaji:
            return hasVisibleText(input.resolvedRomajiText)
        }
    }

    /// Whether this cue has source text available for `kind` (even if excluded by default classifier).
    public static func hasSourceText(_ input: TrackBuilderCueInput, for kind: SubtitleOutputTrackKind) -> Bool {
        switch kind {
        case .englishFullDialogue, .englishSignsAndSongs, .englishSignsOnly:
            hasVisibleText(input.cue.text)
        case .englishHonorifics:
            hasVisibleText(input.englishWithHonorifics ?? input.cue.text)
        case .japaneseOriginal:
            hasVisibleText(input.sttJapanese)
        case .romaji:
            hasVisibleText(input.resolvedRomajiText)
        }
    }

    /// Effective inclusion applying any manual `TrackCueInclusionOverride` last.
    public static func effectiveIncludes(
        _ input: TrackBuilderCueInput,
        in kind: SubtitleOutputTrackKind,
        overrides: [TrackCueInclusionOverride]
    ) -> Bool {
        let lookup = overrideMap(from: overrides)
        return effectiveIncludes(input, in: kind, overrideLookup: lookup)
    }

    private static func effectiveIncludes(
        _ input: TrackBuilderCueInput,
        in kind: SubtitleOutputTrackKind,
        overrideLookup: [OverrideKey: Bool]
    ) -> Bool {
        if let explicit = overrideLookup[OverrideKey(cueID: input.id, trackKind: kind)] {
            return explicit && hasSourceText(input, for: kind)
        }
        return defaultIncludes(input, in: kind)
    }

    /// Computes available cue counts for all 6 tracks (accounting for manual overrides).
    public static func availableCueCounts(
        for inputs: [TrackBuilderCueInput],
        overrides: [TrackCueInclusionOverride] = []
    ) -> [SubtitleOutputTrackKind: Int] {
        let lookup = overrideMap(from: overrides)
        var counts: [SubtitleOutputTrackKind: Int] = [:]
        for kind in SubtitleOutputTrackKind.allCases {
            var count = 0
            for input in inputs where effectiveIncludes(input, in: kind, overrideLookup: lookup) {
                count += 1
            }
            counts[kind] = count
        }
        return counts
    }

    // MARK: Building Tracks

    /// Builds a single output track for `kind`, applying `overrides` last without mutating `inputs`.
    public static func buildTrack(
        _ kind: SubtitleOutputTrackKind,
        from inputs: [TrackBuilderCueInput],
        overrides: [TrackCueInclusionOverride] = [],
        honorificsEngine: HonorificsExportEngine = HonorificsExportEngine(),
        pairedWithHonorifics: Bool = false,
        isDefault: Bool = false
    ) throws -> BuiltSubtitleTrack {
        try Task.checkCancellation()
        let lookup = overrideMap(from: overrides)

        let honorificPair = try resolveHonorificVariantsIfNeeded(
            kind: kind,
            inputs: inputs,
            honorificsEngine: honorificsEngine,
            pairedWithHonorifics: pairedWithHonorifics
        )

        var cues: [ExportableSubtitleCue] = []
        var matchedIDs: [UUID] = []
        cues.reserveCapacity(inputs.count)
        matchedIDs.reserveCapacity(inputs.count)

        for input in inputs {
            try Task.checkCancellation()
            guard effectiveIncludes(input, in: kind, overrideLookup: lookup) else { continue }
            guard let projected = projectCue(input, for: kind, honorificPair: honorificPair) else { continue }
            cues.append(projected)
            matchedIDs.append(input.id)
        }

        return BuiltSubtitleTrack(
            kind: kind,
            languageCode: kind.languageCode,
            title: kind.mkvTitle(pairedWithHonorifics: pairedWithHonorifics),
            isDefault: isDefault,
            isForced: false,
            cues: cues,
            matchedCueIDs: matchedIDs
        )
    }

    /// Builds every requested track in canonical `SubtitleOutputTrackKind.allCases` order.
    public static func buildTracks(
        _ requestedKinds: [SubtitleOutputTrackKind],
        from inputs: [TrackBuilderCueInput],
        overrides: [TrackCueInclusionOverride] = [],
        honorificsEngine: HonorificsExportEngine = HonorificsExportEngine(),
        honorificsPolicy: HonorificsPolicy = .flagMismatches
    ) throws -> [BuiltSubtitleTrack] {
        try Task.checkCancellation()
        var seen = Set<SubtitleOutputTrackKind>()
        let orderedKinds = SubtitleOutputTrackKind.allCases.filter {
            requestedKinds.contains($0) && seen.insert($0).inserted
        }
        guard !orderedKinds.isEmpty else { return [] }

        let pairedWithHonorifics = orderedKinds.contains(.englishFullDialogue) && orderedKinds.contains(.englishHonorifics)
        let lookup = overrideMap(from: overrides)

        // Run HonorificsExportEngine at most once when either English Full (paired) or Honorifics is requested.
        let honorificPair: HonorificVariantLookup?
        if orderedKinds.contains(.englishHonorifics) || pairedWithHonorifics {
            honorificPair = try computeHonorificVariants(inputs: inputs, engine: honorificsEngine)
        } else {
            honorificPair = nil
        }

        var built: [BuiltSubtitleTrack] = []
        built.reserveCapacity(orderedKinds.count)
        for kind in orderedKinds {
            try Task.checkCancellation()
            var cues: [ExportableSubtitleCue] = []
            var matchedIDs: [UUID] = []
            for input in inputs {
                try Task.checkCancellation()
                guard effectiveIncludes(input, in: kind, overrideLookup: lookup) else { continue }
                guard let projected = projectCue(input, for: kind, honorificPair: honorificPair) else { continue }
                cues.append(projected)
                matchedIDs.append(input.id)
            }
            built.append(
                BuiltSubtitleTrack(
                    kind: kind,
                    languageCode: kind.languageCode,
                    title: kind.mkvTitle(pairedWithHonorifics: pairedWithHonorifics),
                    isDefault: false,
                    isForced: false,
                    cues: cues,
                    matchedCueIDs: matchedIDs
                )
            )
        }

        // Assign exactly one default track among non-empty tracks.
        let preferredDefaultKind: SubtitleOutputTrackKind? = {
            if pairedWithHonorifics && honorificsPolicy == .keep,
               built.contains(where: { $0.kind == .englishHonorifics && !$0.cues.isEmpty })
            {
                return .englishHonorifics
            }
            if built.contains(where: { $0.kind == .englishFullDialogue && !$0.cues.isEmpty }) {
                return .englishFullDialogue
            }
            return built.first(where: { !$0.cues.isEmpty })?.kind
        }()
        if let preferredDefaultKind,
           let idx = built.firstIndex(where: { $0.kind == preferredDefaultKind })
        {
            built[idx].isDefault = true
        }
        return built
    }

    // MARK: Safe Sidecar Filename Resolution

    /// Resolves a collision-free, path-safe sidecar filename via `ExportFilenameTemplate` (`{track}` / `{lang}` tokens),
    /// preserving legacy MLS single-track naming and `enm` sidecar conventions.
    public static func sidecarFilename(
        for kind: SubtitleOutputTrackKind,
        stem: String,
        fileExtension: String = "ass",
        template: ExportFilenameTemplate? = nil,
        context: ExportFilenameContext? = nil,
        isMultiTrack: Bool = true,
        isStandalone: Bool = false
    ) -> String {
        let cleanedExt = fileExtension
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            .lowercased()
        let ext = cleanedExt.isEmpty ? "ass" : cleanedExt
        let safeStem = SubtitleExporter.safeStem(stem)

        if let template, template.isConfigured {
            var resolvedContext = context ?? ExportFilenameContext(stem: safeStem)
            resolvedContext.stem = safeStem
            resolvedContext.lang = (kind == .englishFullDialogue && !isMultiTrack && isStandalone) ? "en" : kind.languageCode
            resolvedContext.track = kind.filenameTrackToken
            resolvedContext.ext = ext
            resolvedContext.isStandalone = isStandalone && !isMultiTrack
            resolvedContext.isReleaseNotes = false
            resolvedContext.isMuxedMKV = false

            let resolved = template.resolve(
                context: resolvedContext,
                requiresLanguageDisambiguation: isMultiTrack || kind != .englishFullDialogue
            )
            // If multiple tracks share the same `{lang}` code (`eng` or `jpn`) and the user's template
            // omitted `{track}`, append a deterministic disambiguation suffix before `.ext` to avoid collisions.
            if (isMultiTrack || kind != .englishFullDialogue),
               !template.pattern.contains("{track}"),
               let suffix = kind.trackDisambiguationSuffix
            {
                return insertingSuffix(".\(suffix)", beforeExtension: ext, in: resolved)
            }
            return resolved
        }

        if !isMultiTrack && kind == .englishFullDialogue {
            if isStandalone {
                return "\(safeStem).en.\(ext)"
            }
            return "\(safeStem).\(ext)"
        }
        return "\(safeStem)\(kind.defaultSidecarSuffix).\(ext)"
    }

    // MARK: Internal Projection & Helpers

    private struct OverrideKey: Hashable {
        let cueID: UUID
        let trackKind: SubtitleOutputTrackKind
    }

    private struct HonorificVariantLookup {
        let engByID: [UUID: ExportableSubtitleCue]
        let enmByID: [UUID: ExportableSubtitleCue]
    }

    private static func overrideMap(from overrides: [TrackCueInclusionOverride]) -> [OverrideKey: Bool] {
        var map: [OverrideKey: Bool] = [:]
        map.reserveCapacity(overrides.count)
        for override in overrides {
            map[OverrideKey(cueID: override.cueID, trackKind: override.trackKind)] = override.included
        }
        return map
    }

    private static func resolveHonorificVariantsIfNeeded(
        kind: SubtitleOutputTrackKind,
        inputs: [TrackBuilderCueInput],
        honorificsEngine: HonorificsExportEngine,
        pairedWithHonorifics: Bool
    ) throws -> HonorificVariantLookup? {
        guard kind == .englishHonorifics || (kind == .englishFullDialogue && pairedWithHonorifics) else {
            return nil
        }
        return try computeHonorificVariants(inputs: inputs, engine: honorificsEngine)
    }

    private static func computeHonorificVariants(
        inputs: [TrackBuilderCueInput],
        engine: HonorificsExportEngine
    ) throws -> HonorificVariantLookup {
        let validInputs = inputs.filter { !$0.cue.isNoise && hasVisibleText($0.cue.text) }
        let honorificInputs = validInputs.map { input in
            HonorificsExportCue(
                input.cue,
                id: input.id.uuidString,
                englishWithHonorifics: input.englishWithHonorifics,
                honorificSpans: input.honorificSpans
            )
        }
        let analysis = try engine.analyze(honorificInputs)
        var engByID: [UUID: ExportableSubtitleCue] = [:]
        var enmByID: [UUID: ExportableSubtitleCue] = [:]

        let engTrack = analysis.tracks.first(where: { $0.language == .eng })
        let enmTrack = analysis.tracks.first(where: { $0.language == .enm }) ?? engTrack

        if let engCues = engTrack?.cues, engCues.count == validInputs.count {
            for (input, cue) in zip(validInputs, engCues) {
                engByID[input.id] = cue
            }
        }
        if let enmCues = enmTrack?.cues, enmCues.count == validInputs.count {
            for (input, cue) in zip(validInputs, enmCues) {
                enmByID[input.id] = cue
            }
        }
        return HonorificVariantLookup(engByID: engByID, enmByID: enmByID)
    }

    private static func projectCue(
        _ input: TrackBuilderCueInput,
        for kind: SubtitleOutputTrackKind,
        honorificPair: HonorificVariantLookup?
    ) -> ExportableSubtitleCue? {
        switch kind {
        case .englishFullDialogue:
            var cue = honorificPair?.engByID[input.id] ?? input.cue
            cue.isNoise = false
            return hasVisibleText(cue.text) ? cue : nil

        case .englishHonorifics:
            var cue = honorificPair?.enmByID[input.id] ?? input.cue
            if honorificPair?.enmByID[input.id] == nil, let honText = input.englishWithHonorifics {
                cue.text = honText
            }
            cue.isNoise = false
            return hasVisibleText(cue.text) ? cue : nil

        case .englishSignsAndSongs, .englishSignsOnly:
            var cue = input.cue
            cue.isNoise = false
            return hasVisibleText(cue.text) ? cue : nil

        case .japaneseOriginal:
            guard let jp = input.sttJapanese, !jp.isEmpty else { return nil }
            var cue = input.cue
            cue.text = jp
            cue.isDualSpeaker = false
            cue.secondaryText = ""
            cue.isNoise = false
            return cue

        case .romaji:
            guard let romaji = input.resolvedRomajiText, !romaji.isEmpty else { return nil }
            var cue = input.cue
            cue.text = romaji
            cue.isDualSpeaker = false
            cue.secondaryText = ""
            cue.romajiComment = nil
            cue.isNoise = false
            return cue
        }
    }

    private static func insertingSuffix(_ suffix: String, beforeExtension ext: String, in filename: String) -> String {
        let lowerExt = ".\(ext.lowercased())"
        if !ext.isEmpty, filename.lowercased().hasSuffix(lowerExt) {
            let base = String(filename.dropLast(lowerExt.count))
            if base.lowercased().hasSuffix(suffix.lowercased()) {
                return filename
            }
            return ExportFilenameTemplate.sanitizeFilenameComponent("\(base)\(suffix).\(ext)")
        }
        return ExportFilenameTemplate.sanitizeFilenameComponent("\(filename)\(suffix)")
    }

    private static func hasVisibleText(_ text: String?) -> Bool {
        guard let text else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func matchesToken(in raw: String, against keywords: Set<String>) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        if keywords.contains(trimmed) { return true }
        let collapsed = trimmed.filter { $0.isLetter || $0.isNumber }
        if keywords.contains(collapsed) { return true }
        let parts = trimmed.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        return parts.contains { keywords.contains($0) }
    }

    private static func containsKaraokeOverrideTag(_ text: String) -> Bool {
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "{",
               let close = text[idx...].firstIndex(of: "}")
            {
                let block = text[text.index(after: idx)..<close]
                if block.contains(#/\\(?:[kK][fo]?)\d/#) {
                    return true
                }
                idx = text.index(after: close)
            } else {
                idx = text.index(after: idx)
            }
        }
        return false
    }

    private static func containsSignPositioningTag(_ text: String) -> Bool {
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "{",
               let close = text[idx...].firstIndex(of: "}")
            {
                let block = text[text.index(after: idx)..<close]
                if block.contains("\\pos(") || block.contains("\\move(")
                    || block.contains("\\org(") || block.contains("\\clip(")
                    || block.contains("\\iclip(") || block.contains("\\frz")
                    || block.contains("\\p1")
                {
                    return true
                }
                idx = text.index(after: close)
            } else {
                idx = text.index(after: idx)
            }
        }
        return false
    }

    private static func stripASSTags(_ text: String) -> String {
        var out = ""
        var inTag = false
        for ch in text {
            if ch == "{" { inTag = true; continue }
            if ch == "}" { inTag = false; continue }
            if !inTag { out.append(ch) }
        }
        return out
    }
}

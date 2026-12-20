import Foundation

// MARK: - 12-21a Sound-Event Classification & Strictly Opt-In SDH Model

/// Semantic sound-event category mapped from Apple `SoundAnalysis` identifiers.
public enum SoundEventCategory: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case laughter
    case applause
    case music
    case singing
    case phoneRinging = "phone_ringing"
    case door
    case knocking
    case footsteps
    case crying
    case screaming
    case cheering
    case explosion
    case siren
    case rain
    case thunder
    case sigh
    case cough
    case bell
    case vehicle
    case other

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .laughter: "Laughter"
        case .applause: "Applause"
        case .music: "Music"
        case .singing: "Singing"
        case .phoneRinging: "Phone Ringing"
        case .door: "Door"
        case .knocking: "Knocking"
        case .footsteps: "Footsteps"
        case .crying: "Crying"
        case .screaming: "Screaming"
        case .cheering: "Cheering"
        case .explosion: "Explosion"
        case .siren: "Siren"
        case .rain: "Rain"
        case .thunder: "Thunder"
        case .sigh: "Sigh"
        case .cough: "Cough"
        case .bell: "Bell"
        case .vehicle: "Vehicle"
        case .other: "Sound Effect"
        }
    }

    public var defaultSDHLabel: String {
        switch self {
        case .laughter: "[laughter]"
        case .applause: "[applause]"
        case .music: "[music playing]"
        case .singing: "[singing]"
        case .phoneRinging: "[phone ringing]"
        case .door: "[door slams]"
        case .knocking: "[knocking]"
        case .footsteps: "[footsteps]"
        case .crying: "[crying]"
        case .screaming: "[screaming]"
        case .cheering: "[cheering]"
        case .explosion: "[explosion]"
        case .siren: "[siren wailing]"
        case .rain: "[rain falling]"
        case .thunder: "[thunder rumbling]"
        case .sigh: "[sighs]"
        case .cough: "[coughs]"
        case .bell: "[bell rings]"
        case .vehicle: "[engine rumbles]"
        case .other: "[sound effect]"
        }
    }
}

/// Raw frame-window classification emitted by a `SoundEventClassifierProtocol` implementation.
public struct RawSoundEventObservation: Equatable, Hashable, Codable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var identifier: String
    public var confidence: Double

    public init(startMs: Int, endMs: Int, identifier: String, confidence: Double) {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.identifier = identifier
        self.confidence = confidence.isFinite ? min(1.0, max(0.0, confidence)) : 0.0
    }
}

/// Coalesced, reviewable sound-event cue eligible for strictly opt-in SDH insertion or standalone SDH export.
public struct SoundEventCue: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var identifier: String
    public var category: SoundEventCategory
    public var sdhLabel: String
    public var confidence: Double
    public var isIncluded: Bool

    public var durationMs: Int { max(0, endMs - startMs) }

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        identifier: String,
        category: SoundEventCategory,
        sdhLabel: String,
        confidence: Double,
        isIncluded: Bool = true
    ) {
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 1, endMs)
        self.id = id
        self.startMs = safeStart
        self.endMs = safeEnd
        self.identifier = identifier
        self.category = category
        self.sdhLabel = sdhLabel
        self.confidence = confidence.isFinite ? min(1.0, max(0.0, confidence)) : 0.0
        self.isIncluded = isIncluded
    }
}

/// Lightweight snapshot of existing dialogue cues used to suppress duplicate SDH brackets.
public struct ExistingCueTextWindow: Equatable, Hashable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var text: String

    public init(startMs: Int, endMs: Int, text: String) {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
    }
}

/// Deterministic filtering and coalescing parameters for `SoundEventPostProcessor`.
public struct SoundEventPostProcessorOptions: Equatable, Codable, Sendable {
    public var minimumConfidence: Double
    public var mergeGapMs: Int
    public var minimumDurationMs: Int
    public var suppressOverlappingExistingSDH: Bool

    public static let `default` = SoundEventPostProcessorOptions()

    public init(
        minimumConfidence: Double = 0.55,
        mergeGapMs: Int = 750,
        minimumDurationMs: Int = 350,
        suppressOverlappingExistingSDH: Bool = true
    ) {
        self.minimumConfidence = min(max(0.0, minimumConfidence), 1.0)
        self.mergeGapMs = max(0, mergeGapMs)
        self.minimumDurationMs = max(0, minimumDurationMs)
        self.suppressOverlappingExistingSDH = suppressOverlappingExistingSDH
    }
}

/// Abstraction implemented by the App target (`SoundAnalysisSDHService` over `PsychoFrameTools.streamPCM`)
/// while Kit unit tests run offline with deterministic fixtures.
public protocol SoundEventClassifierProtocol: Sendable {
    func classify(
        mediaURL: URL,
        audioTrackIndex: Int?,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> [RawSoundEventObservation]
}

/// Pure-Swift post-processor for sound-event observations: confidence gating, 750 ms adjacent window merging,
/// sub-350 ms blip removal, existing-SDH duplicate suppression, and standalone/merged SDH cue generation.
public enum SoundEventPostProcessor: Sendable {
    private static let ignoredSpeechAndSilenceIdentifiers: Set<String> = [
        "speech", "conversation", "narration", "narration_monologue", "monologue",
        "male_speech", "female_speech", "child_speech", "babbling", "silence",
        "inside_small_room", "inside_large_room", "outside_urban_or_manmade",
        "outside_rural_or_natural", "environmental_noise", "static", "white_noise",
    ]

    /// Maps an Apple `SoundAnalysis` taxonomy identifier to a `(SoundEventCategory, sdhLabel)` pair,
    /// returning `nil` for generic speech/silence/ambience identifiers that should not become SDH cues.
    public static func mapIdentifier(_ rawIdentifier: String) -> (category: SoundEventCategory, sdhLabel: String)? {
        let key = rawIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        guard !key.isEmpty, !ignoredSpeechAndSilenceIdentifiers.contains(key) else { return nil }

        if key.contains("laugh") || key.contains("chuckle") || key.contains("giggle") || key.contains("snicker") {
            return (.laughter, SoundEventCategory.laughter.defaultSDHLabel)
        }
        if key.contains("applause") || key.contains("clap") {
            return (.applause, SoundEventCategory.applause.defaultSDHLabel)
        }
        if key.contains("sing") || key.contains("choir") || key.contains("humming") {
            return (.singing, SoundEventCategory.singing.defaultSDHLabel)
        }
        if key.contains("music") || key.contains("piano") || key.contains("guitar") || key.contains("violin") || key.contains("orchestra") || key.contains("drum") {
            return (.music, SoundEventCategory.music.defaultSDHLabel)
        }
        if key.contains("telephone") || key.contains("phone_ring") || key.contains("ringtone") {
            return (.phoneRinging, SoundEventCategory.phoneRinging.defaultSDHLabel)
        }
        if key.contains("knock") {
            return (.knocking, SoundEventCategory.knocking.defaultSDHLabel)
        }
        if key.contains("door") {
            if key.contains("slam") {
                return (.door, "[door slams]")
            }
            if key.contains("bell") {
                return (.bell, "[doorbell rings]")
            }
            return (.door, "[door opens]")
        }
        if key.contains("footstep") || key.contains("walk") || key.contains("run") {
            return (.footsteps, SoundEventCategory.footsteps.defaultSDHLabel)
        }
        if key.contains("cry") || key.contains("sob") || key.contains("whimper") {
            return (.crying, SoundEventCategory.crying.defaultSDHLabel)
        }
        if key.contains("scream") || key.contains("shriek") || key.contains("yell") {
            return (.screaming, SoundEventCategory.screaming.defaultSDHLabel)
        }
        if key.contains("cheer") || key.contains("crowd") {
            return (.cheering, SoundEventCategory.cheering.defaultSDHLabel)
        }
        if key.contains("explosion") || key.contains("boom") || key.contains("gunshot") {
            return (.explosion, key.contains("gunshot") ? "[gunshot]" : SoundEventCategory.explosion.defaultSDHLabel)
        }
        if key.contains("siren") || key.contains("alarm") {
            return (.siren, key.contains("alarm") ? "[alarm ringing]" : SoundEventCategory.siren.defaultSDHLabel)
        }
        if key.contains("thunder") {
            return (.thunder, SoundEventCategory.thunder.defaultSDHLabel)
        }
        if key.contains("rain") {
            return (.rain, SoundEventCategory.rain.defaultSDHLabel)
        }
        if key.contains("sigh") || key.contains("gasp") {
            return (.sigh, key.contains("gasp") ? "[gasps]" : SoundEventCategory.sigh.defaultSDHLabel)
        }
        if key.contains("cough") || key.contains("sneeze") {
            return (.cough, key.contains("sneeze") ? "[sneezes]" : SoundEventCategory.cough.defaultSDHLabel)
        }
        if key.contains("bell") || key.contains("chime") {
            return (.bell, SoundEventCategory.bell.defaultSDHLabel)
        }
        if key.contains("car") || key.contains("engine") || key.contains("train") || key.contains("helicopter") || key.contains("motorcycle") {
            return (.vehicle, SoundEventCategory.vehicle.defaultSDHLabel)
        }

        let readable = key.replacingOccurrences(of: "_", with: " ")
        return (.other, "[\(readable)]")
    }

    /// Filters, merges adjacent same-category windows, drops short blips, and suppresses duplicate
    /// events overlapping existing SDH/bracketed dialogue cues.
    public static func process(
        observations: [RawSoundEventObservation],
        existingCues: [ExistingCueTextWindow] = [],
        options: SoundEventPostProcessorOptions = .default
    ) -> [SoundEventCue] {
        struct MappedWindow {
            var startMs: Int
            var endMs: Int
            var identifier: String
            var category: SoundEventCategory
            var sdhLabel: String
            var peakConfidence: Double
        }

        var grouped: [String: [MappedWindow]] = [:]
        for obs in observations {
            guard obs.endMs > obs.startMs, obs.confidence >= options.minimumConfidence else { continue }
            guard let mapped = mapIdentifier(obs.identifier) else { continue }
            let groupKey = "\(mapped.category.rawValue)|\(mapped.sdhLabel)"
            grouped[groupKey, default: []].append(
                MappedWindow(
                    startMs: obs.startMs,
                    endMs: obs.endMs,
                    identifier: obs.identifier,
                    category: mapped.category,
                    sdhLabel: mapped.sdhLabel,
                    peakConfidence: obs.confidence
                )
            )
        }

        var mergedResults: [SoundEventCue] = []
        for windows in grouped.values {
            let sorted = windows.sorted {
                if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                return $0.endMs < $1.endMs
            }

            var current: MappedWindow? = nil
            for win in sorted {
                if var active = current, (win.startMs - active.endMs) <= options.mergeGapMs {
                    active.endMs = max(active.endMs, win.endMs)
                    if win.peakConfidence > active.peakConfidence {
                        active.peakConfidence = win.peakConfidence
                        active.identifier = win.identifier
                    }
                    current = active
                } else {
                    if let active = current {
                        appendIfValid(active, existingCues: existingCues, options: options, into: &mergedResults)
                    }
                    current = win
                }
            }
            if let active = current {
                appendIfValid(active, existingCues: existingCues, options: options, into: &mergedResults)
            }
        }

        return mergedResults.sorted {
            if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
            if $0.endMs != $1.endMs { return $0.endMs < $1.endMs }
            return $0.sdhLabel < $1.sdhLabel
        }

        func appendIfValid(
            _ window: MappedWindow,
            existingCues: [ExistingCueTextWindow],
            options: SoundEventPostProcessorOptions,
            into list: inout [SoundEventCue]
        ) {
            guard (window.endMs - window.startMs) >= options.minimumDurationMs else { return }
            if options.suppressOverlappingExistingSDH,
               overlapsExistingSDH(windowStart: window.startMs, windowEnd: window.endMs, category: window.category, label: window.sdhLabel, existingCues: existingCues)
            {
                return
            }
            list.append(
                SoundEventCue(
                    startMs: window.startMs,
                    endMs: window.endMs,
                    identifier: window.identifier,
                    category: window.category,
                    sdhLabel: window.sdhLabel,
                    confidence: window.peakConfidence,
                    isIncluded: true
                )
            )
        }
    }

    /// Builds a standalone SDH subtitle track from the selected sound events.
    public static func buildStandaloneSDHCues(
        from events: [SoundEventCue],
        includeOnlySelected: Bool = true
    ) -> [ExportableSubtitleCue] {
        let filtered = (includeOnlySelected ? events.filter(\.isIncluded) : events)
            .sorted {
                if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                return $0.endMs < $1.endMs
            }
        return filtered.enumerated().map { offset, event in
            ExportableSubtitleCue(
                index: offset + 1,
                startMs: event.startMs,
                endMs: event.endMs,
                zone: .top,
                text: event.sdhLabel,
                isItalic: true,
                speakerLabel: "SDH"
            )
        }
    }

    /// Combines dialogue cues and selected opt-in SDH cues chronologically for SDH track export.
    public static func buildMergedSDHCues(
        dialogueCues: [ExportableSubtitleCue],
        sdhEvents: [SoundEventCue]
    ) -> [ExportableSubtitleCue] {
        let combined = (dialogueCues + buildStandaloneSDHCues(from: sdhEvents, includeOnlySelected: true))
            .sorted {
                if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                return $0.endMs < $1.endMs
            }
        return combined.enumerated().map { offset, cue in
            var copy = cue
            copy.index = offset + 1
            return copy
        }
    }

    // MARK: - Overlap Suppression Helper

    private static func overlapsExistingSDH(
        windowStart: Int,
        windowEnd: Int,
        category: SoundEventCategory,
        label: String,
        existingCues: [ExistingCueTextWindow]
    ) -> Bool {
        let normalizedTarget = normalizeSDHToken(label)
        let categoryToken = category.displayTitle.lowercased()

        for cue in existingCues {
            guard cue.startMs < windowEnd && cue.endMs > windowStart else { continue }
            let trimmed = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // Musical note cue suppresses overlapping music/singing SDH.
            if (category == .music || category == .singing) && (trimmed.contains("♪") || trimmed.contains("♫")) {
                return true
            }

            // Bracketed/parenthesized SDH cue in existing text matching label or category.
            let bracketedTokens = extractBracketedTokens(from: trimmed)
            for token in bracketedTokens {
                let norm = normalizeSDHToken(token)
                if norm == normalizedTarget
                    || norm.contains(normalizedTarget)
                    || normalizedTarget.contains(norm)
                    || norm.contains(categoryToken)
                {
                    return true
                }
            }
        }
        return false
    }

    private static func extractBracketedTokens(from text: String) -> [String] {
        var results: [String] = []
        let pairs: [(Character, Character)] = [("[", "]"), ("(", ")"), ("（", "）"), ("【", "】")]
        for (open, close) in pairs {
            var idx = text.startIndex
            while idx < text.endIndex {
                guard let openPos = text[idx...].firstIndex(of: open),
                      let closePos = text[text.index(after: openPos)...].firstIndex(of: close)
                else { break }
                let inside = String(text[text.index(after: openPos)..<closePos])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !inside.isEmpty {
                    results.append(inside)
                }
                idx = text.index(after: closePos)
            }
        }
        return results
    }

    private static func normalizeSDHToken(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

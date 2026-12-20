import CryptoKit
import Foundation

// MARK: - Episode Speaker Centroids (Stage 1.5 Worker Output)

/// Clean single-speaker audio span (0-based normalized episode milliseconds) selected for auditioning.
public struct RepresentativeVoiceClip: Equatable, Hashable, Codable, Sendable {
    public var startMs: Int
    public var endMs: Int

    public init(startMs: Int, endMs: Int) {
        let clampedStart = max(0, startMs)
        self.startMs = clampedStart
        self.endMs = max(clampedStart, endMs)
    }

    public var durationMs: Int {
        max(0, endMs - startMs)
    }

    private enum CodingKeys: String, CodingKey {
        case startMs
        case endMs
        case start_ms
        case end_ms
    }

    public init(from decoder: Decoder) throws {
        if var array = try? decoder.unkeyedContainer(),
           let first = try? array.decode(Int.self),
           let second = try? array.decode(Int.self)
        {
            self.init(startMs: first, endMs: second)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let s = try c.decodeIfPresent(Int.self, forKey: .startMs)
            ?? c.decodeIfPresent(Int.self, forKey: .start_ms)
            ?? 0
        let e = try c.decodeIfPresent(Int.self, forKey: .endMs)
            ?? c.decodeIfPresent(Int.self, forKey: .end_ms)
            ?? s
        self.init(startMs: s, endMs: e)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(startMs, forKey: .startMs)
        try c.encode(endMs, forKey: .endMs)
    }
}

/// Per-episode speaker summary emitted optionally by Stage 1.5 (`speaker_stitcher.py`).
public struct EpisodeSpeakerCentroid: Identifiable, Equatable, Codable, Sendable {
    public var speakerID: String
    /// L2-normalized WavLM speaker centroid vector (`nil` when WavLM embeddings were unavailable).
    public var embedding: [Float]?
    public var segmentCount: Int
    public var totalDurationMs: Int
    public var representativeClip: RepresentativeVoiceClip?

    public var id: String { speakerID }

    public init(
        speakerID: String,
        embedding: [Float]? = nil,
        segmentCount: Int = 0,
        totalDurationMs: Int = 0,
        representativeClip: RepresentativeVoiceClip? = nil
    ) {
        self.speakerID = speakerID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.embedding = embedding.flatMap { CharacterVoiceBankMatcher.l2Normalized($0) }
        self.segmentCount = max(0, segmentCount)
        self.totalDurationMs = max(0, totalDurationMs)
        self.representativeClip = representativeClip
    }

    private enum CodingKeys: String, CodingKey {
        case speakerID
        case speaker_id
        case embedding
        case segmentCount
        case segment_count
        case totalDurationMs
        case total_duration_ms
        case representativeClip
        case representative_clip
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try c.decodeIfPresent(String.self, forKey: .speakerID)
            ?? c.decode(String.self, forKey: .speaker_id)
        let rawEmbedding = try c.decodeIfPresent([Float].self, forKey: .embedding)
        let count = try c.decodeIfPresent(Int.self, forKey: .segmentCount)
            ?? c.decodeIfPresent(Int.self, forKey: .segment_count)
            ?? 0
        let total = try c.decodeIfPresent(Int.self, forKey: .totalDurationMs)
            ?? c.decodeIfPresent(Int.self, forKey: .total_duration_ms)
            ?? 0
        let clip = try c.decodeIfPresent(RepresentativeVoiceClip.self, forKey: .representativeClip)
            ?? c.decodeIfPresent(RepresentativeVoiceClip.self, forKey: .representative_clip)
        self.init(
            speakerID: rawID,
            embedding: rawEmbedding,
            segmentCount: count,
            totalDurationMs: total,
            representativeClip: clip
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(speakerID, forKey: .speakerID)
        try c.encodeIfPresent(embedding, forKey: .embedding)
        try c.encode(segmentCount, forKey: .segmentCount)
        try c.encode(totalDurationMs, forKey: .totalDurationMs)
        try c.encodeIfPresent(representativeClip, forKey: .representativeClip)
    }

    /// Synthesizes metadata-only speaker entries (with clean representative clips, no embeddings) from
    /// cue timings for episodes whose Stage 1.5 cache predates `12-14b` or ran without WavLM.
    public static func synthesizedFromSegments(
        _ spans: [(speakerID: String, startMs: Int, endMs: Int)]
    ) -> [EpisodeSpeakerCentroid] {
        var bySpeaker: [String: [(startMs: Int, endMs: Int)]] = [:]
        var firstSeen: [String: Int] = [:]
        for span in spans {
            let trimmed = span.speakerID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, span.endMs > span.startMs else { continue }
            bySpeaker[trimmed, default: []].append((max(0, span.startMs), max(0, span.endMs)))
            firstSeen[trimmed] = min(firstSeen[trimmed] ?? span.startMs, max(0, span.startMs))
        }
        let ordered = bySpeaker.keys.sorted { lhs, rhs in
            let lFirst = firstSeen[lhs] ?? Int.max
            let rFirst = firstSeen[rhs] ?? Int.max
            if lFirst != rFirst { return lFirst < rFirst }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        return ordered.map { speakerID in
            let speakerSpans = bySpeaker[speakerID] ?? []
            let otherSpans = bySpeaker
                .filter { $0.key != speakerID }
                .values
                .flatMap { $0 }
            let totalMs = speakerSpans.reduce(0) { $0 + max(0, $1.endMs - $1.startMs) }
            let rep = selectRepresentativeClip(speakerSpans: speakerSpans, otherSpans: otherSpans)
            return EpisodeSpeakerCentroid(
                speakerID: speakerID,
                embedding: nil,
                segmentCount: speakerSpans.count,
                totalDurationMs: totalMs,
                representativeClip: rep
            )
        }
    }

    private static func selectRepresentativeClip(
        speakerSpans: [(startMs: Int, endMs: Int)],
        otherSpans: [(startMs: Int, endMs: Int)]
    ) -> RepresentativeVoiceClip? {
        let minMs = 1_500
        let maxMs = 5_000
        let idealMs = 3_000

        var bestIdeal: (ratio: Double, dist: Int, start: Int, end: Int)?
        var bestLong: (ratio: Double, start: Int, end: Int)?
        var bestFallback: (ratio: Double, duration: Int, start: Int, end: Int)?

        for (start, end) in speakerSpans {
            let duration = end - start
            guard duration > 0 else { continue }
            var overlap = 0
            for (oStart, oEnd) in otherSpans where oEnd > oStart {
                let ov = min(end, oEnd) - max(start, oStart)
                if ov > 0 { overlap += ov }
            }
            let ratio = Double(overlap) / Double(max(1, duration))

            if duration >= minMs && duration <= maxMs && ratio <= 0.2 {
                let dist = abs(duration - idealMs)
                if let current = bestIdeal {
                    if (ratio, dist, start) < (current.ratio, current.dist, current.start) {
                        bestIdeal = (ratio, dist, start, end)
                    }
                } else {
                    bestIdeal = (ratio, dist, start, end)
                }
            } else if duration > maxMs && ratio <= 0.2 {
                let clippedEnd = min(end, start + 4_000)
                if let current = bestLong {
                    if (ratio, start) < (current.ratio, current.start) {
                        bestLong = (ratio, start, clippedEnd)
                    }
                } else {
                    bestLong = (ratio, start, clippedEnd)
                }
            } else {
                let clippedEnd = min(end, start + maxMs)
                let clippedDuration = clippedEnd - start
                if let current = bestFallback {
                    if (ratio, -clippedDuration, start) < (current.ratio, -current.duration, current.start) {
                        bestFallback = (ratio, clippedDuration, start, clippedEnd)
                    }
                } else {
                    bestFallback = (ratio, clippedDuration, start, clippedEnd)
                }
            }
        }

        if let best = bestIdeal { return RepresentativeVoiceClip(startMs: best.start, endMs: best.end) }
        if let best = bestLong { return RepresentativeVoiceClip(startMs: best.start, endMs: best.end) }
        if let best = bestFallback { return RepresentativeVoiceClip(startMs: best.start, endMs: best.end) }
        return nil
    }
}

// MARK: - Unified Character Sheet & Confirmed Voice Bank Models

/// One enrolled voice profile belonging to a character (e.g., `"Primary VA"`, `"Young / Flashback"`,
/// `"Transformation"`). Only profiles with `isUserConfirmed == true` participate in automatic matching.
public struct CharacterVoiceProfile: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var label: String
    /// L2-normalized WavLM speaker centroid vector.
    public var centroid: [Float]
    public var enrolledSampleCount: Int
    /// Hard anti-contamination invariant: unconfirmed profiles are never auto-matched or auto-updated.
    public var isUserConfirmed: Bool
    public var sampleEpisodeTitle: String?
    public var sampleStartMs: Int?
    public var sampleEndMs: Int?
    public var updatedAtMs: Int64

    public init(
        id: UUID = UUID(),
        label: String = "Primary VA",
        centroid: [Float],
        enrolledSampleCount: Int = 1,
        isUserConfirmed: Bool,
        sampleEpisodeTitle: String? = nil,
        sampleStartMs: Int? = nil,
        sampleEndMs: Int? = nil,
        updatedAtMs: Int64 = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
    ) {
        self.id = id
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = trimmedLabel.isEmpty ? "Primary VA" : trimmedLabel
        self.centroid = CharacterVoiceBankMatcher.l2Normalized(centroid) ?? []
        self.enrolledSampleCount = max(0, enrolledSampleCount)
        self.isUserConfirmed = isUserConfirmed
        self.sampleEpisodeTitle = Self.cleanOptional(sampleEpisodeTitle)
        self.sampleStartMs = sampleStartMs.map { max(0, $0) }
        if let start = self.sampleStartMs, let end = sampleEndMs {
            self.sampleEndMs = max(start, end)
        } else {
            self.sampleEndMs = sampleEndMs.map { max(0, $0) }
        }
        self.updatedAtMs = updatedAtMs
    }

    public var representativeClip: RepresentativeVoiceClip? {
        guard let start = sampleStartMs, let end = sampleEndMs, end > start else { return nil }
        return RepresentativeVoiceClip(startMs: start, endMs: end)
    }

    public var isMatchable: Bool {
        isUserConfirmed && !centroid.isEmpty
    }

    private static func cleanOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Unified Character Sheet entry merging `S-059` character voice notes, identity metadata, confined face
/// thumbnail reference, and multiple confirmed WavLM voice profiles.
public struct CharacterSheetEntry: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var canonicalName: String
    public var aliases: [String]
    public var japaneseName: String?
    public var japaneseReading: String?
    /// Confined single-segment `.png` filename under `<base>/presets/<presetUID>/characters/` (never a path).
    public var faceThumbnailFilename: String?
    public var honorificPreference: String?
    public var firstPersonPronoun: String?
    /// Seamlessly carries `S-059` character voice notes (register, cadence, mannerisms).
    public var speechRegisterAndMannerisms: String
    public var firstAppearanceEpisode: String?
    public var firstAppearanceMs: Int?
    public var voiceProfiles: [CharacterVoiceProfile]
    /// 12-20b-1 optional per-character ASS dialogue style overrides layered over the show's base `Default` style.
    public var dialogueStyleOverride: CharacterDialogueStyleOverride?

    public init(
        id: UUID = UUID(),
        canonicalName: String,
        aliases: [String] = [],
        japaneseName: String? = nil,
        japaneseReading: String? = nil,
        faceThumbnailFilename: String? = nil,
        honorificPreference: String? = nil,
        firstPersonPronoun: String? = nil,
        speechRegisterAndMannerisms: String = "",
        firstAppearanceEpisode: String? = nil,
        firstAppearanceMs: Int? = nil,
        voiceProfiles: [CharacterVoiceProfile] = [],
        dialogueStyleOverride: CharacterDialogueStyleOverride? = nil
    ) {
        self.id = id
        self.canonicalName = canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.aliases = Self.normalizeAliases(aliases, excluding: self.canonicalName)
        self.japaneseName = Self.cleanOptional(japaneseName)
        self.japaneseReading = Self.cleanOptional(japaneseReading)
        self.faceThumbnailFilename = Self.validatedThumbnailFilename(faceThumbnailFilename)
        self.honorificPreference = Self.cleanOptional(honorificPreference)
        self.firstPersonPronoun = Self.cleanOptional(firstPersonPronoun)
        self.speechRegisterAndMannerisms = speechRegisterAndMannerisms.trimmingCharacters(in: .whitespacesAndNewlines)
        self.firstAppearanceEpisode = Self.cleanOptional(firstAppearanceEpisode)
        self.firstAppearanceMs = firstAppearanceMs.map { max(0, $0) }
        self.voiceProfiles = voiceProfiles
        self.dialogueStyleOverride = (dialogueStyleOverride?.isEmpty == false) ? dialogueStyleOverride : nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            canonicalName: try c.decode(String.self, forKey: .canonicalName),
            aliases: try c.decodeIfPresent([String].self, forKey: .aliases) ?? [],
            japaneseName: try c.decodeIfPresent(String.self, forKey: .japaneseName),
            japaneseReading: try c.decodeIfPresent(String.self, forKey: .japaneseReading),
            faceThumbnailFilename: try c.decodeIfPresent(String.self, forKey: .faceThumbnailFilename),
            honorificPreference: try c.decodeIfPresent(String.self, forKey: .honorificPreference),
            firstPersonPronoun: try c.decodeIfPresent(String.self, forKey: .firstPersonPronoun),
            speechRegisterAndMannerisms: try c.decodeIfPresent(String.self, forKey: .speechRegisterAndMannerisms) ?? "",
            firstAppearanceEpisode: try c.decodeIfPresent(String.self, forKey: .firstAppearanceEpisode),
            firstAppearanceMs: try c.decodeIfPresent(Int.self, forKey: .firstAppearanceMs),
            voiceProfiles: try c.decodeIfPresent([CharacterVoiceProfile].self, forKey: .voiceProfiles) ?? [],
            dialogueStyleOverride: try c.decodeIfPresent(CharacterDialogueStyleOverride.self, forKey: .dialogueStyleOverride)
        )
    }

    public var confirmedVoiceProfiles: [CharacterVoiceProfile] {
        voiceProfiles.filter(\.isMatchable)
    }

    public func matchesName(_ raw: String) -> Bool {
        let needle = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return false }
        if canonicalName.caseInsensitiveCompare(needle) == .orderedSame { return true }
        if let jp = japaneseName, jp.caseInsensitiveCompare(needle) == .orderedSame { return true }
        return aliases.contains { $0.caseInsensitiveCompare(needle) == .orderedSame }
    }

    /// Ensures a thumbnail filename is strictly a single visible `.png` path segment without separators or `..`.
    public static func validatedThumbnailFilename(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        guard trimmed.utf8.count <= 255,
              !trimmed.hasPrefix("."),
              !trimmed.contains(".."),
              trimmed.rangeOfCharacter(from: forbidden) == nil,
              (trimmed as NSString).pathExtension.lowercased() == "png"
        else { return nil }
        return trimmed
    }

    public static func normalizeAliases(_ aliases: [String], excluding canonicalName: String = "") -> [String] {
        var seen = Set<String>()
        if !canonicalName.isEmpty {
            seen.insert(canonicalName.lowercased())
        }
        var out: [String] = []
        for raw in aliases {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                out.append(trimmed)
            }
        }
        return out
    }

    private static func cleanOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Directed relationship rule declaring how `speakerCharacterID` addresses `addresseeCharacterID`.
public struct CharacterRelationshipRule: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var speakerCharacterID: UUID
    public var addresseeCharacterID: UUID
    /// Preferred form of address, e.g. `"Aki-chan"`, `"Tanaka-kun"`, `"Sensei"`, `"Haru"`.
    public var preferredAddressForm: String
    public var honorificNote: String?

    public init(
        id: UUID = UUID(),
        speakerCharacterID: UUID,
        addresseeCharacterID: UUID,
        preferredAddressForm: String,
        honorificNote: String? = nil
    ) {
        self.id = id
        self.speakerCharacterID = speakerCharacterID
        self.addresseeCharacterID = addresseeCharacterID
        self.preferredAddressForm = preferredAddressForm.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = honorificNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.honorificNote = (note?.isEmpty == false) ? note : nil
    }
}

/// Unified per-show Character Sheet, Relationship-Aware Honorifics table, and Confirmed Voice Bank.
public struct ShowCharacterSheet: Equatable, Hashable, Codable, Sendable {
    public var characters: [CharacterSheetEntry]
    public var relationships: [CharacterRelationshipRule]

    public static let empty = ShowCharacterSheet()

    public init(
        characters: [CharacterSheetEntry] = [],
        relationships: [CharacterRelationshipRule] = []
    ) {
        self.characters = characters
        self.relationships = relationships
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        characters = try c.decodeIfPresent([CharacterSheetEntry].self, forKey: .characters) ?? []
        relationships = try c.decodeIfPresent([CharacterRelationshipRule].self, forKey: .relationships) ?? []
    }

    public var isEmpty: Bool {
        characters.isEmpty && relationships.isEmpty
    }

    public var confirmedVoiceProfileCount: Int {
        characters.reduce(0) { $0 + $1.confirmedVoiceProfiles.count }
    }

    /// 12-20b-1 map of active speaker dialogue style overrides keyed by canonical character name, aliases,
    /// and Japanese name so `ASSExporter` and `MasteringFingerprint` resolve every attributed cue cleanly.
    public var speakerDialogueStyleOverrides: [String: CharacterDialogueStyleOverride] {
        var result: [String: CharacterDialogueStyleOverride] = [:]
        for character in characters {
            guard let override = character.dialogueStyleOverride, !override.isEmpty else { continue }
            let canonical = character.canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !canonical.isEmpty {
                result[canonical] = override
            }
            for alias in character.aliases {
                let cleaned = alias.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty, result[cleaned] == nil {
                    result[cleaned] = override
                }
            }
            if let jp = character.japaneseName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !jp.isEmpty, result[jp] == nil
            {
                result[jp] = override
            }
        }
        return result
    }

    public func character(byID id: UUID) -> CharacterSheetEntry? {
        characters.first { $0.id == id }
    }

    public func character(matchingName raw: String) -> CharacterSheetEntry? {
        let needle = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        if let exact = characters.first(where: { $0.canonicalName.caseInsensitiveCompare(needle) == .orderedSame }) {
            return exact
        }
        return characters.first { $0.matchesName(needle) }
    }

    /// Projects non-empty speaking-style notes back to the legacy `S-059` `[CharacterName: Note]` dictionary.
    public var legacyVoiceNotesDictionary: [String: String] {
        var result: [String: String] = [:]
        for character in characters {
            let name = character.canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = character.speechRegisterAndMannerisms.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !note.isEmpty else { continue }
            result[name] = note
        }
        return result
    }

    /// Deterministic UUID for lifted legacy `S-059` voice-note entries so SwiftUI identities stay stable
    /// prior to the first persisted edit.
    public static func deterministicLegacyCharacterID(forName name: String) -> UUID {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digest = Array(SHA256.hash(data: Data("mls.s059.character.\(normalized)".utf8)))
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (
            digest[0], digest[1], digest[2], digest[3],
            digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11],
            digest[12], digest[13], digest[14], digest[15]
        )
        bytes.6 = (bytes.6 & 0x0F) | 0x50
        bytes.8 = (bytes.8 & 0x3F) | 0x80
        return UUID(uuid: bytes)
    }

    /// Seamlessly lifts legacy `S-059` `[CharacterName: VoiceNote]` entries into a unified
    /// `ShowCharacterSheet` with zero data loss and without overwriting richer Character Sheet notes.
    public static func migratingLegacyVoiceNotes(
        _ notes: [String: String],
        into existing: ShowCharacterSheet? = nil
    ) -> ShowCharacterSheet {
        var sheet = existing ?? .empty
        let sortedNames = notes.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        for rawName in sortedNames {
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = (notes[rawName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !note.isEmpty else { continue }
            if let idx = sheet.characters.firstIndex(where: { $0.matchesName(name) }) {
                if sheet.characters[idx].speechRegisterAndMannerisms.isEmpty {
                    sheet.characters[idx].speechRegisterAndMannerisms = note
                }
            } else {
                sheet.characters.append(
                    CharacterSheetEntry(
                        id: deterministicLegacyCharacterID(forName: name),
                        canonicalName: name,
                        speechRegisterAndMannerisms: note
                    )
                )
            }
        }
        return sheet
    }

    /// Updates or inserts a character's `S-059` voice note directly inside the unified Character Sheet.
    public mutating func upsertVoiceNote(_ note: String, forCharacterName rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        if let idx = characters.firstIndex(where: { $0.matchesName(name) }) {
            characters[idx].speechRegisterAndMannerisms = trimmedNote
        } else if !trimmedNote.isEmpty {
            characters.append(
                CharacterSheetEntry(
                    id: Self.deterministicLegacyCharacterID(forName: name),
                    canonicalName: name,
                    speechRegisterAndMannerisms: trimmedNote
                )
            )
        }
    }

    /// Removes a character and prunes any orphaned relationship rules referencing it.
    public mutating func removeCharacter(id: UUID) {
        characters.removeAll { $0.id == id }
        relationships.removeAll { $0.speakerCharacterID == id || $0.addresseeCharacterID == id }
    }

    /// Removes local filesystem thumbnail filenames when serializing portable `.json` / `.zgmfx` bundles.
    public func strippingLocalThumbnailFilenames() -> ShowCharacterSheet {
        var copy = self
        for idx in copy.characters.indices {
            copy.characters[idx].faceThumbnailFilename = nil
        }
        return copy
    }

    /// Non-destructive season carryover merge: preserves local characters, local face thumbnails, and
    /// confirmed voice profiles while importing new characters, confirmed voice profiles, metadata, and
    /// relationships from an incoming `.zgmfx` bundle.
    public func mergingCarryover(from incoming: ShowCharacterSheet) -> ShowCharacterSheet {
        var merged = self
        var incomingToMergedID: [UUID: UUID] = [:]

        for incomingChar in incoming.characters {
            let cleanName = incomingChar.canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else { continue }

            if let existingIndex = merged.characters.firstIndex(where: {
                $0.id == incomingChar.id || $0.matchesName(cleanName)
            }) {
                let targetID = merged.characters[existingIndex].id
                incomingToMergedID[incomingChar.id] = targetID

                var target = merged.characters[existingIndex]
                target.aliases = CharacterSheetEntry.normalizeAliases(
                    target.aliases + incomingChar.aliases,
                    excluding: target.canonicalName
                )
                if target.japaneseName == nil { target.japaneseName = incomingChar.japaneseName }
                if target.japaneseReading == nil { target.japaneseReading = incomingChar.japaneseReading }
                if target.honorificPreference == nil { target.honorificPreference = incomingChar.honorificPreference }
                if target.firstPersonPronoun == nil { target.firstPersonPronoun = incomingChar.firstPersonPronoun }
                if target.speechRegisterAndMannerisms.isEmpty {
                    target.speechRegisterAndMannerisms = incomingChar.speechRegisterAndMannerisms
                }
                if target.firstAppearanceEpisode == nil {
                    target.firstAppearanceEpisode = incomingChar.firstAppearanceEpisode
                    target.firstAppearanceMs = incomingChar.firstAppearanceMs
                }
                if target.dialogueStyleOverride == nil,
                   let incomingStyle = incomingChar.dialogueStyleOverride,
                   !incomingStyle.isEmpty
                {
                    target.dialogueStyleOverride = incomingStyle
                }

                // Merge confirmed voice profiles without overwriting locally confirmed centroids of the same ID.
                for profile in incomingChar.voiceProfiles where profile.isMatchable {
                    if !target.voiceProfiles.contains(where: { $0.id == profile.id }) {
                        target.voiceProfiles.append(profile)
                    }
                }
                merged.characters[existingIndex] = target
            } else {
                var added = incomingChar
                added.faceThumbnailFilename = nil
                added.voiceProfiles = incomingChar.voiceProfiles.filter(\.isMatchable)
                incomingToMergedID[incomingChar.id] = added.id
                merged.characters.append(added)
            }
        }

        let validIDs = Set(merged.characters.map(\.id))
        for rel in incoming.relationships {
            guard let speakerID = incomingToMergedID[rel.speakerCharacterID] ?? (validIDs.contains(rel.speakerCharacterID) ? rel.speakerCharacterID : nil),
                  let addresseeID = incomingToMergedID[rel.addresseeCharacterID] ?? (validIDs.contains(rel.addresseeCharacterID) ? rel.addresseeCharacterID : nil),
                  speakerID != addresseeID,
                  !rel.preferredAddressForm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }

            let exists = merged.relationships.contains {
                $0.speakerCharacterID == speakerID && $0.addresseeCharacterID == addresseeID
            }
            if !exists {
                merged.relationships.append(
                    CharacterRelationshipRule(
                        id: rel.id,
                        speakerCharacterID: speakerID,
                        addresseeCharacterID: addresseeID,
                        preferredAddressForm: rel.preferredAddressForm,
                        honorificNote: rel.honorificNote
                    )
                )
            }
        }

        return merged
    }
}

// MARK: - Pure-Swift Cross-Episode Cosine + Hungarian Matcher

/// Thresholds governing `.confident`, `.unsure`, and `.unmatched` speaker classifications.
public struct CharacterVoiceMatchConfig: Equatable, Codable, Sendable {
    public var confidentThreshold: Double
    public var unsureThreshold: Double
    public var minRunnerUpMargin: Double

    public static let `default` = CharacterVoiceMatchConfig(
        confidentThreshold: 0.72,
        unsureThreshold: 0.55,
        minRunnerUpMargin: 0.06
    )

    public init(
        confidentThreshold: Double = 0.72,
        unsureThreshold: Double = 0.55,
        minRunnerUpMargin: Double = 0.06
    ) {
        self.confidentThreshold = min(max(0.0, confidentThreshold), 1.0)
        self.unsureThreshold = min(max(0.0, unsureThreshold), self.confidentThreshold)
        self.minRunnerUpMargin = max(0.0, minRunnerUpMargin)
    }
}

/// Classification produced for one episode speaker against the confirmed voice bank.
public enum SpeakerVoiceMatchClassification: Equatable, Hashable, Sendable {
    case confident(characterID: UUID, profileID: UUID, similarity: Double)
    case unsure(characterID: UUID, profileID: UUID, similarity: Double, runnerUpCharacterID: UUID?)
    case unmatched

    public var characterID: UUID? {
        switch self {
        case .confident(let id, _, _), .unsure(let id, _, _, _): id
        case .unmatched: nil
        }
    }

    public var profileID: UUID? {
        switch self {
        case .confident(_, let id, _), .unsure(_, let id, _, _): id
        case .unmatched: nil
        }
    }

    public var similarity: Double? {
        switch self {
        case .confident(_, _, let sim), .unsure(_, _, let sim, _): sim
        case .unmatched: nil
        }
    }

    public var runnerUpCharacterID: UUID? {
        switch self {
        case .unsure(_, _, _, let runnerUp): runnerUp
        case .confident, .unmatched: nil
        }
    }

    public var isConfident: Bool {
        if case .confident = self { return true }
        return false
    }

    public var isUnsure: Bool {
        if case .unsure = self { return true }
        return false
    }
}

/// Matching outcome for a single diarized episode speaker.
public struct SpeakerVoiceMatchResult: Identifiable, Equatable, Sendable {
    public var speakerID: String
    public var classification: SpeakerVoiceMatchClassification
    public var bestSimilarity: Double?
    public var runnerUpSimilarity: Double?

    public var id: String { speakerID }

    public init(
        speakerID: String,
        classification: SpeakerVoiceMatchClassification,
        bestSimilarity: Double? = nil,
        runnerUpSimilarity: Double? = nil
    ) {
        self.speakerID = speakerID
        self.classification = classification
        self.bestSimilarity = bestSimilarity
        self.runnerUpSimilarity = runnerUpSimilarity
    }
}

/// Pure-Swift deterministic cross-episode speaker matcher and confirmation-gated centroid enroller.
public enum CharacterVoiceBankMatcher: Sendable {
    private struct ConfirmedTarget {
        let characterID: UUID
        let profileID: UUID
        let centroid: [Float]
    }

    /// Returns an L2-normalized unit vector, or `nil` if empty, non-finite, or zero-norm.
    public static func l2Normalized(_ vector: [Float]) -> [Float]? {
        guard !vector.isEmpty else { return nil }
        var sumSquares: Double = 0
        for value in vector {
            guard value.isFinite else { return nil }
            let d = Double(value)
            sumSquares += d * d
        }
        let norm = sumSquares.squareRoot()
        guard norm.isFinite, norm > 1e-12 else { return nil }
        let inv = 1.0 / norm
        return vector.map { Float(Double($0) * inv) }
    }

    /// Cosine similarity in `[-1.0, 1.0]` for two non-empty, equal-dimensional vectors.
    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Double? {
        guard !a.isEmpty, a.count == b.count else { return nil }
        var dot: Double = 0
        var normA: Double = 0
        var normB: Double = 0
        for idx in 0..<a.count {
            let va = Double(a[idx])
            let vb = Double(b[idx])
            guard va.isFinite, vb.isFinite else { return nil }
            dot += va * vb
            normA += va * va
            normB += vb * vb
        }
        let denom = (normA * normB).squareRoot()
        guard denom.isFinite, denom > 1e-12 else { return nil }
        return min(1.0, max(-1.0, dot / denom))
    }

    /// Matches episode speakers against **confirmed** voice profiles in `sheet` using cosine similarity
    /// and optimal 1-to-1 Hungarian assignment. Unconfirmed profiles are strictly ignored.
    public static func match(
        speakers: [EpisodeSpeakerCentroid],
        against sheet: ShowCharacterSheet,
        config: CharacterVoiceMatchConfig = .default
    ) -> [SpeakerVoiceMatchResult] {
        guard !speakers.isEmpty else { return [] }

        let targets: [ConfirmedTarget] = sheet.characters.flatMap { character in
            character.confirmedVoiceProfiles.compactMap { profile in
                guard let unit = l2Normalized(profile.centroid) else { return nil }
                return ConfirmedTarget(characterID: character.id, profileID: profile.id, centroid: unit)
            }
        }

        guard !targets.isEmpty else {
            return speakers.map {
                SpeakerVoiceMatchResult(speakerID: $0.speakerID, classification: .unmatched)
            }
        }

        // Compute pairwise cosine similarities (speakers × confirmed profiles).
        let rowCount = speakers.count
        let colCount = targets.count
        var scores = Array(repeating: Array<Double?>(repeating: nil, count: colCount), count: rowCount)
        for row in 0..<rowCount {
            guard let rawVec = speakers[row].embedding, let unitVec = l2Normalized(rawVec) else { continue }
            for col in 0..<colCount {
                scores[row][col] = cosineSimilarity(unitVec, targets[col].centroid)
            }
        }

        // Optimal 1-to-1 Hungarian assignment between episode speakers and confirmed voice profiles.
        // Profile-level matching lets a single character with distinct profiles (e.g. Adult + Young)
        // match two distinct episode speakers cleanly while preventing two speakers from claiming the
        // exact same voice profile.
        let assignment = maxWeightAssignment(scores: scores, threshold: config.unsureThreshold)

        return (0..<rowCount).map { row in
            let speaker = speakers[row]
            let assignedCol = assignment[row]

            // Best similarity per distinct character (so a character's own secondary profile never
            // triggers false runner-up ambiguity).
            var bestByCharacter: [UUID: Double] = [:]
            for col in 0..<colCount {
                guard let sim = scores[row][col] else { continue }
                let charID = targets[col].characterID
                if let prev = bestByCharacter[charID] {
                    if sim > prev { bestByCharacter[charID] = sim }
                } else {
                    bestByCharacter[charID] = sim
                }
            }

            guard assignedCol >= 0,
                  assignedCol < colCount,
                  let similarity = scores[row][assignedCol],
                  similarity >= config.unsureThreshold
            else {
                let bestOverall = bestByCharacter.values.max()
                return SpeakerVoiceMatchResult(
                    speakerID: speaker.speakerID,
                    classification: .unmatched,
                    bestSimilarity: bestOverall,
                    runnerUpSimilarity: nil
                )
            }

            let matched = targets[assignedCol]
            let runnerUp = bestByCharacter
                .filter { $0.key != matched.characterID }
                .max { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value < rhs.value }
                    return lhs.key.uuidString > rhs.key.uuidString
                }
            let runnerUpSim = runnerUp?.value
            let margin = runnerUpSim.map { similarity - $0 } ?? Double.infinity

            let classification: SpeakerVoiceMatchClassification
            if similarity >= config.confidentThreshold && margin >= config.minRunnerUpMargin {
                classification = .confident(
                    characterID: matched.characterID,
                    profileID: matched.profileID,
                    similarity: similarity
                )
            } else {
                // Weak similarity (0.55..<0.72) OR narrow margin (e.g. shared VA across two characters).
                let ambiguousRunnerUp = (margin < config.minRunnerUpMargin) ? runnerUp?.key : nil
                classification = .unsure(
                    characterID: matched.characterID,
                    profileID: matched.profileID,
                    similarity: similarity,
                    runnerUpCharacterID: ambiguousRunnerUp
                )
            }

            return SpeakerVoiceMatchResult(
                speakerID: speaker.speakerID,
                classification: classification,
                bestSimilarity: similarity,
                runnerUpSimilarity: runnerUpSim
            )
        }
    }

    /// Weighted running average + L2 re-normalization strictly gated behind explicit user confirmation.
    /// Returns `nil` whenever `isUserConfirmed == false` (hard anti-contamination invariant).
    public static func enrollConfirmedCentroid(
        existing: [Float]?,
        existingSampleCount: Int = 0,
        newEmbedding: [Float],
        newWeight: Int = 1,
        isUserConfirmed: Bool
    ) -> (centroid: [Float], sampleCount: Int)? {
        guard isUserConfirmed else { return nil }
        guard let normalizedNew = l2Normalized(newEmbedding) else { return nil }
        let addedWeight = max(1, newWeight)

        guard let existing,
              existing.count == normalizedNew.count,
              let normalizedExisting = l2Normalized(existing),
              existingSampleCount > 0
        else {
            return (normalizedNew, addedWeight)
        }

        let oldWeight = Double(existingSampleCount)
        let addWeight = Double(addedWeight)
        var combined = [Float](repeating: 0, count: normalizedNew.count)
        for idx in 0..<normalizedNew.count {
            let value = Double(normalizedExisting[idx]) * oldWeight + Double(normalizedNew[idx]) * addWeight
            combined[idx] = Float(value)
        }
        guard let renormalized = l2Normalized(combined) else { return nil }
        return (renormalized, existingSampleCount + addedWeight)
    }

    /// Enrolls a confirmed episode speaker centroid into a character's existing or newly created voice
    /// profile inside `sheet`. Never mutates `sheet` when `isUserConfirmed == false`.
    @discardableResult
    public static func enrollConfirmedSpeaker(
        into sheet: inout ShowCharacterSheet,
        characterID: UUID,
        profileID: UUID? = nil,
        newProfileLabel: String = "Primary VA",
        embedding: [Float],
        newWeight: Int = 1,
        isUserConfirmed: Bool,
        sampleEpisodeTitle: String? = nil,
        representativeClip: RepresentativeVoiceClip? = nil,
        updatedAtMs: Int64 = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
    ) -> CharacterVoiceProfile? {
        guard isUserConfirmed else { return nil }
        guard let charIndex = sheet.characters.firstIndex(where: { $0.id == characterID }) else { return nil }

        if let profileID,
           let profIndex = sheet.characters[charIndex].voiceProfiles.firstIndex(where: { $0.id == profileID })
        {
            var existing = sheet.characters[charIndex].voiceProfiles[profIndex]
            guard let enrolled = enrollConfirmedCentroid(
                existing: existing.centroid,
                existingSampleCount: existing.enrolledSampleCount,
                newEmbedding: embedding,
                newWeight: newWeight,
                isUserConfirmed: isUserConfirmed
            ) else { return nil }

            existing.centroid = enrolled.centroid
            existing.enrolledSampleCount = enrolled.sampleCount
            existing.isUserConfirmed = true
            if let sampleEpisodeTitle, !sampleEpisodeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                existing.sampleEpisodeTitle = sampleEpisodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let clip = representativeClip {
                existing.sampleStartMs = clip.startMs
                existing.sampleEndMs = clip.endMs
            }
            existing.updatedAtMs = updatedAtMs
            sheet.characters[charIndex].voiceProfiles[profIndex] = existing
            return existing
        }

        guard let enrolled = enrollConfirmedCentroid(
            existing: nil,
            existingSampleCount: 0,
            newEmbedding: embedding,
            newWeight: newWeight,
            isUserConfirmed: isUserConfirmed
        ) else { return nil }

        let created = CharacterVoiceProfile(
            label: newProfileLabel,
            centroid: enrolled.centroid,
            enrolledSampleCount: enrolled.sampleCount,
            isUserConfirmed: true,
            sampleEpisodeTitle: sampleEpisodeTitle,
            sampleStartMs: representativeClip?.startMs,
            sampleEndMs: representativeClip?.endMs,
            updatedAtMs: updatedAtMs
        )
        sheet.characters[charIndex].voiceProfiles.append(created)
        return created
    }

    // MARK: - Optimal 1-to-1 Hungarian Assignment (Maximum Weight)

    /// Solves maximum-weight rectangular 1-to-1 assignment where each row may either match one distinct
    /// column with `score >= threshold` or fall back to its private dummy "unmatched" column (weight `0`).
    static func maxWeightAssignment(scores: [[Double?]], threshold: Double) -> [Int] {
        let rows = scores.count
        guard rows > 0 else { return [] }
        let cols = scores[0].count
        guard cols > 0 else { return Array(repeating: -1, count: rows) }

        // Pad with `rows` private dummy columns so every row can remain unmatched with 0 weight.
        let totalCols = cols + rows
        let scale = 1_000_000.0
        var cost = Array(repeating: Array(repeating: 0.0, count: totalCols), count: rows)
        for r in 0..<rows {
            for c in 0..<cols {
                if let sim = scores[r][c], sim.isFinite, sim >= threshold {
                    // Minimize negative similarity; prefer higher similarity.
                    cost[r][c] = -((sim * scale).rounded() / scale)
                } else {
                    // Disallow edges below threshold by giving them strictly worse cost than dummy (0).
                    cost[r][c] = 10.0
                }
            }
            // Private dummy column for row `r` costs 0; other rows' dummy columns are disallowed.
            for d in 0..<rows {
                cost[r][cols + d] = (d == r) ? 0.0 : 10.0
            }
        }

        // Standard 1-indexed Kuhn-Munkres / Jonker-Volgenant shortest augmenting path algorithm.
        var u = Array(repeating: 0.0, count: rows + 1)
        var v = Array(repeating: 0.0, count: totalCols + 1)
        var p = Array(repeating: 0, count: totalCols + 1)
        var way = Array(repeating: 0, count: totalCols + 1)

        for i in 1...rows {
            p[0] = i
            var j0 = 0
            var minv = Array(repeating: Double.infinity, count: totalCols + 1)
            var used = Array(repeating: false, count: totalCols + 1)

            repeat {
                used[j0] = true
                let i0 = p[j0]
                var delta = Double.infinity
                var j1 = 0
                for j in 1...totalCols where !used[j] {
                    let cur = cost[i0 - 1][j - 1] - u[i0] - v[j]
                    if cur < minv[j] - 1e-12 {
                        minv[j] = cur
                        way[j] = j0
                    }
                    if minv[j] < delta - 1e-12 {
                        delta = minv[j]
                        j1 = j
                    }
                }
                for j in 0...totalCols {
                    if used[j] {
                        u[p[j]] += delta
                        v[j] -= delta
                    } else {
                        minv[j] -= delta
                    }
                }
                j0 = j1
            } while p[j0] != 0

            repeat {
                let j1 = way[j0]
                p[j0] = p[j1]
                j0 = j1
            } while j0 != 0
        }

        var result = Array(repeating: -1, count: rows)
        for j in 1...cols where p[j] > 0 {
            let row = p[j] - 1
            if let sim = scores[row][j - 1], sim >= threshold {
                result[row] = j - 1
            }
        }
        return result
    }
}

// MARK: - Opt-In Dialogue Polisher & Translation QA Prompt Formatters

/// Pure-Swift prompt context formatters translating `ShowCharacterSheet` + Relationship-Aware Honorifics
/// into concise guidance for MLS's opt-in Dialogue Polisher and Translation QA prompts.
public enum CharacterSheetPromptFormatter: Sendable {
    /// Builds a concise speaker guidance string for the opt-in Dialogue Polisher (`S-059` + `12-14b`).
    public static func dialoguePolisherSpeakerDescription(
        for speakerName: String?,
        in sheet: ShowCharacterSheet,
        overrideVoiceNote: String? = nil
    ) -> String? {
        let trimmedOverride = overrideVoiceNote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let rawName = speakerName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawName.isEmpty
        else {
            return trimmedOverride.isEmpty ? nil : trimmedOverride
        }

        guard let character = sheet.character(matchingName: rawName) else {
            return trimmedOverride.isEmpty ? nil : trimmedOverride
        }

        var parts: [String] = []
        let effectiveNote = trimmedOverride.isEmpty ? character.speechRegisterAndMannerisms : trimmedOverride
        if !effectiveNote.isEmpty {
            parts.append(effectiveNote)
        }
        if let pronoun = character.firstPersonPronoun {
            parts.append("First-person pronoun: \(pronoun)")
        }
        if let honorificPref = character.honorificPreference {
            parts.append("Honorific preference: \(honorificPref)")
        }
        if let jp = character.japaneseName {
            let reading = character.japaneseReading.map { " (\($0))" } ?? ""
            parts.append("JP: \(jp)\(reading)")
        }

        let outgoing = sheet.relationships.filter { $0.speakerCharacterID == character.id }
        if !outgoing.isEmpty {
            let formatted = outgoing.compactMap { rule -> String? in
                guard let addressee = sheet.character(byID: rule.addresseeCharacterID),
                      !rule.preferredAddressForm.isEmpty
                else { return nil }
                let note = rule.honorificNote.map { " (\($0))" } ?? ""
                return "\(addressee.canonicalName) → \"\(rule.preferredAddressForm)\"\(note)"
            }
            if !formatted.isEmpty {
                parts.append("Addressing others: " + formatted.joined(separator: "; "))
            }
        }

        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }

    /// Builds a concise, token-efficient Character Sheet + Relationship-Aware Honorifics block for
    /// opt-in Stage 3.5 Translation QA prompts. Returns `nil` if the sheet adds no guidance.
    public static func translationQAContext(for sheet: ShowCharacterSheet) -> String? {
        guard !sheet.isEmpty else { return nil }
        var lines: [String] = []

        for character in sheet.characters {
            let name = character.canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            var attrs: [String] = []
            if !character.aliases.isEmpty {
                attrs.append("aliases: \(character.aliases.joined(separator: ", "))")
            }
            if let jp = character.japaneseName {
                let reading = character.japaneseReading.map { " /\($0)/" } ?? ""
                attrs.append("JP: \(jp)\(reading)")
            }
            if let pronoun = character.firstPersonPronoun {
                attrs.append("1st-person: \(pronoun)")
            }
            if let honorific = character.honorificPreference {
                attrs.append("honorifics: \(honorific)")
            }
            if !character.speechRegisterAndMannerisms.isEmpty {
                attrs.append("voice: \(character.speechRegisterAndMannerisms)")
            }
            if !attrs.isEmpty {
                lines.append("- \(name): \(attrs.joined(separator: " | "))")
            }
        }

        var relationshipLines: [String] = []
        for rule in sheet.relationships {
            guard let speaker = sheet.character(byID: rule.speakerCharacterID),
                  let addressee = sheet.character(byID: rule.addresseeCharacterID),
                  !rule.preferredAddressForm.isEmpty
            else { continue }
            let note = rule.honorificNote.map { " (\($0))" } ?? ""
            relationshipLines.append("- \(speaker.canonicalName) → \(addressee.canonicalName): \"\(rule.preferredAddressForm)\"\(note)")
        }

        if lines.isEmpty && relationshipLines.isEmpty {
            return nil
        }

        var sections: [String] = []
        if !lines.isEmpty {
            sections.append("Characters:\n" + lines.joined(separator: "\n"))
        }
        if !relationshipLines.isEmpty {
            sections.append("Relationship-Aware Honorifics:\n" + relationshipLines.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n")
    }
}

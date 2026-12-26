import Foundation

// MARK: - 19s MOSS `[Sxx]` Speaker-to-Character Mapping

/// Destination for a canonical MOSS `[Sxx]` speaker label: either a Show Character Sheet entry
/// or a free-form custom speaker name.
public enum MOSSSpeakerMappingTarget: Codable, Equatable, Hashable, Sendable {
    case character(id: UUID, name: String)
    case custom(name: String)

    /// Trimmed canonical speaker name written to `SubtitleCue.sttSpeakerLabel` (ASS `Name` / Actor)
    /// and Song Block vocalist profiles.
    public var resolvedName: String {
        switch self {
        case .character(_, let name), .custom(let name):
            name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    public var characterID: UUID? {
        switch self {
        case .character(let id, _): id
        case .custom: nil
        }
    }
}

/// One persisted mapping from a canonical MOSS speaker tag (e.g. `"[S01]"`) to a character or custom name.
public struct MOSSSpeakerMappingEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var canonicalTag: String
    public var target: MOSSSpeakerMappingTarget

    public var id: String { canonicalTag }

    public init(canonicalTag: String, target: MOSSSpeakerMappingTarget) {
        self.canonicalTag = MOSSSpeakerMappingEngine.canonicalTag(for: canonicalTag) ?? canonicalTag
        self.target = target
    }
}

/// Pure value-type cue snapshot consumed by `MOSSSpeakerMappingEngine`.
public struct MOSSSpeakerCueSnapshot: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var speakerLabel: String
    /// Preserved raw MOSS `[Sxx]` source metadata kept across re-mapping.
    public var rawSpeakerTag: String
    public var isSign: Bool
    public var isNoise: Bool
    public var locks: CueLockFlags

    public init(
        id: UUID,
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        speakerLabel: String,
        rawSpeakerTag: String = "",
        isSign: Bool = false,
        isNoise: Bool = false,
        locks: CueLockFlags = []
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.speakerLabel = speakerLabel
        self.rawSpeakerTag = rawSpeakerTag
        self.isSign = isSign
        self.isNoise = isNoise
        self.locks = locks
    }

    /// Canonical `[Sxx]` source identity for this cue, preferring preserved raw metadata so
    /// already-mapped cues can be re-mapped cleanly.
    public var effectiveSourceTag: String? {
        MOSSSpeakerMappingEngine.canonicalTag(for: rawSpeakerTag)
            ?? MOSSSpeakerMappingEngine.canonicalTag(for: speakerLabel)
    }

    /// 19z: who speaks according to MOSS, also when it heard several: `[S01] / [S02]`. Nil for a cue without a tag.
    public var sourceLabel: String? {
        MOSSSpeakerMappingEngine.canonicalSource(for: rawSpeakerTag)
            ?? MOSSSpeakerMappingEngine.canonicalSource(for: speakerLabel)
    }
}

/// Aggregated discovery summary for one canonical MOSS `[Sxx]` speaker in an episode.
public struct MOSSSpeakerSummary: Identifiable, Equatable, Sendable {
    public var canonicalTag: String
    public var cueCount: Int
    public var lockedCueCount: Int
    public var currentMappedName: String?
    public var currentTarget: MOSSSpeakerMappingTarget?
    public var songBlockLineCount: Int
    public var sampleLine: String
    public var firstCueStartMs: Int

    public var id: String { canonicalTag }

    public var isMapped: Bool {
        guard let name = currentMappedName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return false
        }
        return MOSSSpeakerMappingEngine.canonicalTag(for: name) == nil
    }

    public init(
        canonicalTag: String,
        cueCount: Int,
        lockedCueCount: Int = 0,
        currentMappedName: String? = nil,
        currentTarget: MOSSSpeakerMappingTarget? = nil,
        songBlockLineCount: Int = 0,
        sampleLine: String = "",
        firstCueStartMs: Int = 0
    ) {
        self.canonicalTag = canonicalTag
        self.cueCount = cueCount
        self.lockedCueCount = lockedCueCount
        self.currentMappedName = currentMappedName
        self.currentTarget = currentTarget
        self.songBlockLineCount = songBlockLineCount
        self.sampleLine = sampleLine
        self.firstCueStartMs = firstCueStartMs
    }
}

/// Deterministic dry-run / bulk-apply plan produced by `MOSSSpeakerMappingEngine.planBulkApply`.
public struct MOSSSpeakerMappingPlan: Equatable, Sendable {
    public struct CueUpdate: Equatable, Sendable {
        public var cueID: UUID
        public var newSpeakerLabel: String
        public var preservedRawTag: String

        public init(cueID: UUID, newSpeakerLabel: String, preservedRawTag: String) {
            self.cueID = cueID
            self.newSpeakerLabel = newSpeakerLabel
            self.preservedRawTag = preservedRawTag
        }
    }

    public struct VocalistBlockUpdate: Equatable, Sendable {
        public var blockID: UUID
        public var blockName: String
        public var updatedBlock: ImportedKaraokeBlock
        public var updatedProfileCount: Int
        public var updatedLineActorCount: Int

        public init(
            blockID: UUID,
            blockName: String,
            updatedBlock: ImportedKaraokeBlock,
            updatedProfileCount: Int,
            updatedLineActorCount: Int
        ) {
            self.blockID = blockID
            self.blockName = blockName
            self.updatedBlock = updatedBlock
            self.updatedProfileCount = updatedProfileCount
            self.updatedLineActorCount = updatedLineActorCount
        }
    }

    public var cueUpdates: [CueUpdate]
    public var skippedLockedCueCount: Int
    public var vocalistUpdates: [VocalistBlockUpdate]
    public var skippedLockedSongLineCount: Int
    public var persistedMappings: [MOSSSpeakerMappingEntry]

    public var hasChanges: Bool {
        !cueUpdates.isEmpty || !vocalistUpdates.isEmpty
    }

    public var totalUpdatedVocalists: Int {
        vocalistUpdates.reduce(0) { $0 + $1.updatedProfileCount }
    }

    public init(
        cueUpdates: [CueUpdate] = [],
        skippedLockedCueCount: Int = 0,
        vocalistUpdates: [VocalistBlockUpdate] = [],
        skippedLockedSongLineCount: Int = 0,
        persistedMappings: [MOSSSpeakerMappingEntry] = []
    ) {
        self.cueUpdates = cueUpdates
        self.skippedLockedCueCount = skippedLockedCueCount
        self.vocalistUpdates = vocalistUpdates
        self.skippedLockedSongLineCount = skippedLockedSongLineCount
        self.persistedMappings = persistedMappings
    }
}

/// Pure-Swift MOSS `[Sxx]` speaker discovery, canonical tag normalization, and bulk-apply planner
/// across episode subtitle cues and Song Block vocalists.
public enum MOSSSpeakerMappingEngine: Sendable {
    private static var standalonePattern: Regex<(Substring, Substring)> { #/^\[*[Ss](\d{1,8})\]*$/# }
    private static var embeddedBracketedPattern: Regex<(Substring, Substring)> { #/\[[Ss](\d{1,8})\]/# }

    /// Returns the canonical bracketed MOSS speaker tag (`"[S01]"`) if `raw` represents a standalone
    /// MOSS speaker identifier (`S01`, `[S01]`, `[[S01]]`, case-insensitive). Returns `nil` for
    /// custom character names or non-MOSS labels.
    public static func canonicalTag(for raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = MOSSSpeakerTagFormatter.normalize(trimmed)
        if let match = normalized.wholeMatch(of: standalonePattern) {
            return "[S\(match.output.1)]"
        }
        return nil
    }

    /// True when `raw` is an unresolved standalone MOSS speaker identifier such as `[S01]` or `S01`.
    public static func isUnresolvedTag(_ raw: String?) -> Bool {
        canonicalTag(for: raw) != nil
    }

    /// A speaker label with each of its tags in canonical form: `S01 / s02` is `[S01] / [S02]`. Nil for one without a tag.
    public static func canonicalSource(for raw: String) -> String? {
        let tags = embeddedTags(in: raw)
        guard !tags.isEmpty else { return nil }
        return canonicalTag(for: raw) ?? replaceSpeakerTags(in: raw, activeByTag: [:], revertedTags: Set(tags))
    }

    /// The name that saved mappings give a speaker label. A tag without a mapping stays in it.
    public static func mappedLabel(for raw: String, mappings: [MOSSSpeakerMappingEntry]) -> String {
        guard let source = canonicalSource(for: raw) else { return raw }
        return speakerLabel(source, activeByTag: activeEntries(mappings), revertedTags: [])
    }

    private static func activeEntries(_ mappings: [MOSSSpeakerMappingEntry]) -> [String: MOSSSpeakerMappingEntry] {
        mappings.reduce(into: [:]) { entries, entry in
            guard let tag = canonicalTag(for: entry.canonicalTag), !entry.target.resolvedName.isEmpty else { return }
            entries[tag] = MOSSSpeakerMappingEntry(canonicalTag: tag, target: entry.target)
        }
    }

    /// Two tags of one label can be the same character, who is then named once.
    private static func speakerLabel(
        _ source: String, activeByTag: [String: MOSSSpeakerMappingEntry], revertedTags: Set<String>
    ) -> String {
        let label = replaceSpeakerTags(in: source, activeByTag: activeByTag, revertedTags: revertedTags)
        let names = label.components(separatedBy: " / ")
        guard names.count > 1 else { return label }
        return names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " / ")
    }

    /// Extracts all distinct canonical `[Sxx]` tags embedded in a text or compound actor field
    /// (for example `"[S01] & [S02]"` or `"[S01] Launch now!"`), sorted in natural order.
    public static func embeddedTags(in text: String) -> [String] {
        var found: Set<String> = []
        if let standalone = canonicalTag(for: text) {
            found.insert(standalone)
        }
        for match in text.matches(of: embeddedBracketedPattern) {
            found.insert("[S\(match.output.1)]")
        }
        // Also inspect delimiter-separated actor tokens (e.g. "S01 & S02").
        if text.contains(where: { "&+/;、・,".contains($0) }) {
            for token in text.split(whereSeparator: { "&+/;、・,".contains($0) }) {
                if let tag = canonicalTag(for: String(token)) {
                    found.insert(tag)
                }
            }
        }
        return found.sorted(by: naturalSortOrder)
    }

    /// Sorts canonical tags numerically (`[S01]`, `[S02]`, `[S10]`).
    public static func naturalSortOrder(_ lhs: String, _ rhs: String) -> Bool {
        let lNum = numericSuffix(of: lhs)
        let rNum = numericSuffix(of: rhs)
        if let lNum, let rNum, lNum != rNum {
            return lNum < rNum
        }
        return lhs.localizedStandardCompare(rhs) == .orderedAscending
    }

    private static func numericSuffix(of tag: String) -> Int? {
        guard let match = tag.wholeMatch(of: standalonePattern) else { return nil }
        return Int(match.output.1)
    }

    // MARK: - Discovery

    /// Discovers every canonical MOSS `[Sxx]` speaker present across episode cues, Song Blocks,
    /// and previously saved episode mappings (including cues already mapped to character names
    /// whose raw `[Sxx]` metadata was preserved).
    public static func discoverSpeakers(
        cues: [MOSSSpeakerCueSnapshot],
        songBlocks: [ImportedKaraokeBlock] = [],
        existingMappings: [MOSSSpeakerMappingEntry] = []
    ) -> [MOSSSpeakerSummary] {
        struct Bucket {
            var cueCount = 0
            var lockedCueCount = 0
            var mappedNameCounts: [String: Int] = [:]
            var songBlockLineCount = 0
            var sampleLine = ""
            var firstCueStartMs = Int.max
        }

        var buckets: [String: Bucket] = [:]
        let mappingsByTag = Dictionary(
            existingMappings.map { (canonicalTag(for: $0.canonicalTag) ?? $0.canonicalTag, $0.target) },
            uniquingKeysWith: { _, latest in latest }
        )

        for cue in cues where !cue.isNoise && !cue.isSign {
            guard let source = cue.sourceLabel else { continue }
            let tags = embeddedTags(in: source)
            let trimmedLabel = cue.speakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanSample = cue.text
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for tag in tags {
                var bucket = buckets[tag] ?? Bucket()
                bucket.cueCount += 1
                if !cue.locks.canMutateText {
                    bucket.lockedCueCount += 1
                }
                // The label of a cue with several speakers does not say which name is whose.
                if tags.count == 1, !trimmedLabel.isEmpty, embeddedTags(in: trimmedLabel).isEmpty {
                    bucket.mappedNameCounts[trimmedLabel, default: 0] += 1
                }
                if bucket.sampleLine.isEmpty && !cleanSample.isEmpty {
                    bucket.sampleLine = String(cleanSample.prefix(120))
                }
                bucket.firstCueStartMs = min(bucket.firstCueStartMs, cue.startMs)
                buckets[tag] = bucket
            }
        }

        for block in songBlocks {
            if let cast = block.cast {
                for profile in cast.profiles {
                    if let tag = canonicalTag(for: profile.sourceSpeakerTag) ?? canonicalTag(for: profile.name) {
                        var bucket = buckets[tag] ?? Bucket()
                        let assignedLines = block.lines.count { line in
                            cast.assignments[line.id].map {
                                $0.singers.contains(profile.id) || $0.syllables.values.contains { $0.contains(profile.id) }
                            } == true
                        }
                        bucket.songBlockLineCount += max(1, assignedLines)
                        if canonicalTag(for: profile.name) == nil && !profile.name.isEmpty {
                            bucket.mappedNameCounts[profile.name, default: 0] += 1
                        }
                        buckets[tag] = bucket
                    }
                }
            }
            for line in block.lines {
                let rawActor = line.rawActorTag ?? line.event.actor
                let tags = embeddedTags(in: rawActor)
                for tag in tags {
                    var bucket = buckets[tag] ?? Bucket()
                    bucket.songBlockLineCount += 1
                    if bucket.sampleLine.isEmpty && !line.text.isEmpty {
                        bucket.sampleLine = String(line.text.prefix(120))
                    }
                    bucket.firstCueStartMs = min(bucket.firstCueStartMs, line.startMs)
                    buckets[tag] = bucket
                }
            }
        }

        for (tag, target) in mappingsByTag where buckets[tag] == nil && !target.resolvedName.isEmpty {
            buckets[tag] = Bucket()
        }

        return buckets.keys.sorted(by: naturalSortOrder).map { tag in
            let bucket = buckets[tag]!
            let explicitTarget = mappingsByTag[tag]
            let inferredName = bucket.mappedNameCounts
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value > rhs.value }
                    return lhs.key < rhs.key
                }
                .first?.key
            let mappedName = explicitTarget?.resolvedName.isEmpty == false
                ? explicitTarget?.resolvedName
                : inferredName
            return MOSSSpeakerSummary(
                canonicalTag: tag,
                cueCount: bucket.cueCount,
                lockedCueCount: bucket.lockedCueCount,
                currentMappedName: mappedName,
                currentTarget: explicitTarget,
                songBlockLineCount: bucket.songBlockLineCount,
                sampleLine: bucket.sampleLine,
                firstCueStartMs: bucket.firstCueStartMs == Int.max ? 0 : bucket.firstCueStartMs
            )
        }
    }

    // MARK: - Bulk Apply Planner

    /// Computes a deterministic, lock-respecting bulk-apply plan across matching episode cues
    /// and Song Block vocalists, preserving raw `[Sxx]` source metadata for future re-mapping.
    public static func planBulkApply(
        mappings: [MOSSSpeakerMappingEntry],
        cues: [MOSSSpeakerCueSnapshot],
        songBlocks: [ImportedKaraokeBlock] = [],
        songLineLocks: [UUID: [UUID: CueLockFlags]] = [:],
        characterSheet: ShowCharacterSheet? = nil,
        revertUnmappedTags: Set<String> = []
    ) -> MOSSSpeakerMappingPlan {
        let activeByTag = activeEntries(mappings)
        let normalizedRevert = Set(revertUnmappedTags.compactMap { canonicalTag(for: $0) })
            .subtracting(activeByTag.keys)

        // 1. Episode cues
        var cueUpdates: [MOSSSpeakerMappingPlan.CueUpdate] = []
        var skippedLockedCues = 0

        for cue in cues where !cue.isNoise && !cue.isSign {
            guard let source = cue.sourceLabel else { continue }
            let tags = embeddedTags(in: source)
            guard tags.contains(where: { activeByTag[$0] != nil || normalizedRevert.contains($0) }) else { continue }
            let desiredLabel = speakerLabel(source, activeByTag: activeByTag, revertedTags: normalizedRevert)

            let currentTrimmed = cue.speakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            // `S01` and `[S01]` are the same speaker, so a cue that never had a name has nothing to go back to.
            if desiredLabel == source, canonicalSource(for: currentTrimmed) == source { continue }
            guard currentTrimmed != desiredLabel || canonicalSource(for: cue.rawSpeakerTag) != source else { continue }

            guard cue.locks.canMutateText else {
                skippedLockedCues += 1
                continue
            }

            cueUpdates.append(
                MOSSSpeakerMappingPlan.CueUpdate(
                    cueID: cue.id,
                    newSpeakerLabel: desiredLabel,
                    preservedRawTag: source
                )
            )
        }

        // 2. Song Block vocalists & line actors
        var vocalistUpdates: [MOSSSpeakerMappingPlan.VocalistBlockUpdate] = []
        var skippedLockedSongLines = 0

        for block in songBlocks {
            var updated = block
            let locks = songLineLocks[block.id] ?? [:]
            var updatedProfiles = 0
            var updatedActors = 0
            var tagToProfileID: [String: UUID] = [:]

            // 2a. Update existing vocalist profiles linked to a `[Sxx]` tag (either by `sourceSpeakerTag` or name).
            if var cast = updated.cast {
                var castChanged = false
                for idx in cast.profiles.indices {
                    let profile = cast.profiles[idx]
                    guard let tag = canonicalTag(for: profile.sourceSpeakerTag) ?? canonicalTag(for: profile.name) else {
                        continue
                    }
                    tagToProfileID[tag] = profile.id
                    if let entry = activeByTag[tag] {
                        let targetName = entry.target.resolvedName
                        var next = profile
                        next.sourceSpeakerTag = tag
                        next.name = targetName
                        next.style.name = targetName
                        next.characterID = entry.target.characterID
                        if let charID = entry.target.characterID,
                           let hex = characterSheet?.character(byID: charID)?.dialogueStyleOverride?.primaryColorHex,
                           CharacterDialogueStyleOverride.parseColor(hex) != nil
                        {
                            next.style.primaryHex = hex
                        }
                        if next != profile {
                            cast.profiles[idx] = next
                            castChanged = true
                            updatedProfiles += 1
                        }
                    } else if normalizedRevert.contains(tag) {
                        var next = profile
                        next.sourceSpeakerTag = tag
                        next.name = tag
                        next.style.name = tag
                        next.characterID = nil
                        if next != profile {
                            cast.profiles[idx] = next
                            castChanged = true
                            updatedProfiles += 1
                        }
                    }
                }
                if castChanged {
                    updated.cast = cast
                }
            }

            // 2b. Update Song Block line `event.actor` fields containing `[Sxx]` tags and ensure vocalist profiles exist.
            var linesToAssignByProfile: [UUID: [UUID]] = [:]
            var pendingCast = updated.cast

            for idx in updated.lines.indices {
                let line = updated.lines[idx]
                let rawActorSource = line.rawActorTag ?? line.event.actor
                let lineTags = embeddedTags(in: rawActorSource)
                guard !lineTags.isEmpty else { continue }
                let touchesMappedOrReverted = lineTags.contains { activeByTag[$0] != nil || normalizedRevert.contains($0) }
                guard touchesMappedOrReverted else { continue }

                if locks[line.id]?.isTextLocked == true {
                    skippedLockedSongLines += 1
                    continue
                }

                let rewrittenActor = replaceSpeakerTags(
                    in: rawActorSource,
                    activeByTag: activeByTag,
                    revertedTags: normalizedRevert
                )
                if updated.lines[idx].rawActorTag == nil {
                    updated.lines[idx].rawActorTag = rawActorSource
                }
                if updated.lines[idx].event.actor != rewrittenActor {
                    updated.lines[idx].event.actor = rewrittenActor
                    updatedActors += 1
                }

                // Ensure mapped tags appearing on song lines have vocalist profiles in `cast` and line assignments.
                let mappedTagsOnLine = lineTags.compactMap { activeByTag[$0] }
                if !mappedTagsOnLine.isEmpty {
                    var cast = pendingCast ?? KaraokeVocalistCast()
                    var singerIDs: [UUID] = []
                    for entry in mappedTagsOnLine {
                        let tag = entry.canonicalTag
                        if let existingID = tagToProfileID[tag], cast.profile(existingID) != nil {
                            singerIDs.append(existingID)
                        } else if let byChar = entry.target.characterID.flatMap({ cid in cast.profiles.first(where: { $0.characterID == cid }) }) {
                            var matched = byChar
                            if matched.sourceSpeakerTag == nil,
                               let pos = cast.profiles.firstIndex(where: { $0.id == matched.id })
                            {
                                matched.sourceSpeakerTag = tag
                                cast.profiles[pos] = matched
                                updatedProfiles += 1
                            }
                            tagToProfileID[tag] = matched.id
                            singerIDs.append(matched.id)
                        } else if let byName = cast.profiles.first(where: { $0.name.caseInsensitiveCompare(entry.target.resolvedName) == .orderedSame }) {
                            var matched = byName
                            if matched.sourceSpeakerTag == nil,
                               let pos = cast.profiles.firstIndex(where: { $0.id == matched.id })
                            {
                                matched.sourceSpeakerTag = tag
                                cast.profiles[pos] = matched
                                updatedProfiles += 1
                            }
                            tagToProfileID[tag] = matched.id
                            singerIDs.append(matched.id)
                        } else if cast.profiles.count < KaraokeVocalistCast.maxProfiles {
                            var profile = KaraokeVocalistStyleProfile.next(
                                in: cast.profiles,
                                role: .lead,
                                name: entry.target.resolvedName,
                                characterID: entry.target.characterID,
                                base: updated.look()
                            )
                            profile.sourceSpeakerTag = tag
                            if let charID = entry.target.characterID,
                               let hex = characterSheet?.character(byID: charID)?.dialogueStyleOverride?.primaryColorHex,
                               CharacterDialogueStyleOverride.parseColor(hex) != nil
                            {
                                profile.style.primaryHex = hex
                            }
                            cast.profiles.append(profile)
                            tagToProfileID[tag] = profile.id
                            updatedProfiles += 1
                            singerIDs.append(profile.id)
                        }
                    }
                    if !singerIDs.isEmpty {
                        for pid in singerIDs {
                            linesToAssignByProfile[pid, default: []].append(line.id)
                        }
                        // Who else sings the line, and who sings which syllable, was somebody's decision.
                        var assignment = cast.assignments[line.id] ?? KaraokeVocalistAssignment()
                        let known = Set(assignment.singers).union(assignment.syllables.values.joined())
                        for id in singerIDs where !known.contains(id) && !assignment.singers.contains(id) { assignment.singers.append(id) }
                        if cast.assignments[line.id] != assignment { cast.assignments[line.id] = assignment }
                    }
                    pendingCast = cast
                }
            }

            if let pendingCast, pendingCast != updated.cast {
                updated.cast = pendingCast
            }

            if updated != block {
                vocalistUpdates.append(
                    MOSSSpeakerMappingPlan.VocalistBlockUpdate(
                        blockID: block.id,
                        blockName: block.name,
                        updatedBlock: updated,
                        updatedProfileCount: updatedProfiles,
                        updatedLineActorCount: updatedActors
                    )
                )
            }
        }

        let persisted = activeByTag.values.sorted { naturalSortOrder($0.canonicalTag, $1.canonicalTag) }
        return MOSSSpeakerMappingPlan(
            cueUpdates: cueUpdates,
            skippedLockedCueCount: skippedLockedCues,
            vocalistUpdates: vocalistUpdates,
            skippedLockedSongLineCount: skippedLockedSongLines,
            persistedMappings: persisted
        )
    }

    private static func replaceSpeakerTags(
        in rawActor: String,
        activeByTag: [String: MOSSSpeakerMappingEntry],
        revertedTags: Set<String>
    ) -> String {
        if let standalone = canonicalTag(for: rawActor) {
            if let entry = activeByTag[standalone] { return entry.target.resolvedName }
            if revertedTags.contains(standalone) { return standalone }
            return rawActor
        }

        // All tags in one pass, so nothing is replaced in a name that was just put in.
        let tags = Set(embeddedTags(in: rawActor))
        return rawActor.replacing(#/\[+[Ss](\d{1,8})\]+|\b[Ss](\d{1,8})\b/#.wordBoundaryKind(.simple)) { match in
            let tag = "[S\(match.output.1 ?? match.output.2 ?? "")]"
            guard tags.contains(tag) else { return String(match.output.0) }
            if let entry = activeByTag[tag] { return entry.target.resolvedName }
            return revertedTags.contains(tag) ? tag : String(match.output.0)
        }
    }
}

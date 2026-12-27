import Foundation

/// What happened to the cues of an episode since its Stage 1.5 transcript was made.
///
/// Only the times count. A text edit changes nothing here, and neither does a start or end that moved within the 50 ms match tolerance.
public struct Stage15CueChanges: Equatable, Sendable {
    /// Moved, added, split and merged cues: their speech must be transcribed again.
    public private(set) var changedCueIDs: Set<String> = []
    /// Cues that got a new ID at the same time (a new Stage 1 run), from the stored ID to the one of now. Their speech is the same.
    public private(set) var renamedCueIDs: [String: String] = [:]
    /// The spans the transcript was made for, with the IDs of now. Cues that are gone stay, because the subtitle windows count them.
    public private(set) var transcriptCues: [WorkerSubtitleCueSpan] = []
    /// The spans to store after the changed cues are transcribed. A kept cue keeps its stored one, so many small moves add up.
    public private(set) var updatedCues: [WorkerSubtitleCueSpan] = []

    public var isEmpty: Bool { changedCueIDs.isEmpty }

    public init(
        stored: [WorkerSubtitleCueSpan], current: [WorkerSubtitleCueSpan],
        toleranceMs: Int = SubCompareTimestampMatch.defaultTimestampMatchToleranceMs
    ) {
        func isSame(_ lhs: WorkerSubtitleCueSpan, _ rhs: WorkerSubtitleCueSpan) -> Bool {
            abs(lhs.startMs - rhs.startMs) <= toleranceMs && abs(lhs.endMs - rhs.endMs) <= toleranceMs
        }
        let currentIDs = Set(current.compactMap(\.cueID))
        let byID = Dictionary(stored.compactMap { span in span.cueID.map { ($0, span) } }, uniquingKeysWith: { first, _ in first })
        var gone = stored.filter { $0.cueID.map { !currentIDs.contains($0) } ?? false }.sorted { $0.startMs < $1.startMs }

        for cue in current where cue.endMs > cue.startMs {
            guard let id = cue.cueID else { continue }
            if var match = byID[id], isSame(match, cue) {
                match.isMusic = cue.isMusic
                updatedCues.append(match)
            } else if byID[id] == nil, let place = gone.firstIndex(where: { isSame($0, cue) }), let old = gone[place].cueID {
                var match = gone.remove(at: place)
                (match.cueID, match.isMusic) = (id, cue.isMusic)
                renamedCueIDs[old] = id
                updatedCues.append(match)
            } else {
                changedCueIDs.insert(id)
                updatedCues.append(cue)
            }
        }
        transcriptCues = stored.map { span in
            var span = span
            if let id = span.cueID, let renamed = renamedCueIDs[id] { span.cueID = renamed }
            return span
        }
    }

    /// Gives segments of renamed cues the ID of now.
    public func renaming(_ segments: [CachedSTTSegment]) -> [CachedSTTSegment] {
        guard !renamedCueIDs.isEmpty else { return segments }
        return segments.map { segment in
            var segment = segment
            if let id = segment.cueID, let renamed = renamedCueIDs[id] { segment.cueID = renamed }
            return segment
        }
    }

    public func renaming(_ segments: [CachedEnrichedSTTSegment]) -> [CachedEnrichedSTTSegment] {
        guard !renamedCueIDs.isEmpty else { return segments }
        return segments.map { segment in
            var segment = segment
            if let id = segment.cueID, let renamed = renamedCueIDs[id] { segment.cueID = renamed }
            return segment
        }
    }
}

/// How the stored transcript of an episode compares with the settings and cues of now.
public struct Stage15TranscriptStatus: Equatable, Sendable {
    /// Another engine, model, audio track, vocabulary or version made it, or a re-run was asked for and never finished.
    public var hasOtherSettings: Bool
    /// Nil for a transcript that did not store its cues: one of the whole audio, or of a version before `20n-QA8`.
    public var changes: Stage15CueChanges?

    public var retimedCueCount: Int { changes?.changedCueIDs.count ?? 0 }
    public var isOutdated: Bool { hasOtherSettings || retimedCueCount > 0 }

    public init(hasOtherSettings: Bool, changes: Stage15CueChanges? = nil) {
        self.hasOtherSettings = hasOtherSettings
        self.changes = changes
    }
}

extension [CachedEnrichedSTTSegment] {
    /// Adds the cue and window of each Stage 1.5 segment to an enrichment from before `20n-QA8`, which left them out.
    public func joiningCues(of transcript: [CachedSTTSegment]) -> Self {
        let byID = Dictionary(transcript.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return map { segment in
            guard segment.cueID == nil, segment.windowIndex == nil, let source = byID[segment.id] else { return segment }
            var segment = segment
            (segment.cueID, segment.windowIndex) = (source.cueID, source.windowIndex)
            return segment
        }
    }
}

extension StageCacheManager {
    /// Nil when the episode has no transcript. `cueSpans` are the cues of now that Stage 1.5 would transcribe.
    public func stage15TranscriptStatus(
        jobUID: UUID, fingerprint: String, cueSpans: [WorkerSubtitleCueSpan], isMarkedStale: Bool = false
    ) -> Stage15TranscriptStatus? {
        guard let record = loadManifest(for: jobUID).record(for: .stage15AudioSTT) else {
            return isMarkedStale ? Stage15TranscriptStatus(hasOtherSettings: true) : nil
        }
        return Stage15TranscriptStatus(
            hasOtherSettings: isMarkedStale || record.fingerprint != fingerprint,
            changes: loadStage15CueSpans(jobUID: jobUID).map { Stage15CueChanges(stored: $0, current: cueSpans) }
        )
    }

    /// The segments that may place karaoke lines. An outdated transcript has none: its long segments cover several lines.
    /// Of a transcript whose cues moved, only the speech of those cues is left out.
    public func currentStage15Segments(
        jobUID: UUID, fingerprint: String, cueSpans: [WorkerSubtitleCueSpan], isMarkedStale: Bool = false
    ) -> (segments: [CachedSTTSegment], isIncomplete: Bool) {
        guard let status = stage15TranscriptStatus(
            jobUID: jobUID, fingerprint: fingerprint, cueSpans: cueSpans, isMarkedStale: isMarkedStale
        ) else { return ([], false) }
        guard !status.hasOtherSettings, let segments = loadStage15STT(jobUID: jobUID) else { return ([], status.hasOtherSettings) }
        guard let changes = status.changes, !changes.isEmpty else { return (segments, false) }
        let bound = Stage15SubtitleWindowAligner.bind(changes.renaming(segments), to: changes.transcriptCues)
        return (bound.filter { !changes.changedCueIDs.contains($0.cueID ?? "") }, true)
    }
}

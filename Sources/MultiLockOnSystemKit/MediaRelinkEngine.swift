import Foundation

// MARK: - Media Availability & Change Detection

/// Structured differences observed when an existing media file no longer matches saved metadata.
public struct MediaChangeDetails: Equatable, Hashable, Sendable {
    public var expectedByteSize: Int64?
    public var actualByteSize: Int64?
    public var expectedDurationMs: Int?
    public var actualDurationMs: Int?
    public var fingerprintChanged: Bool

    public init(
        expectedByteSize: Int64? = nil,
        actualByteSize: Int64? = nil,
        expectedDurationMs: Int? = nil,
        actualDurationMs: Int? = nil,
        fingerprintChanged: Bool = false
    ) {
        self.expectedByteSize = expectedByteSize
        self.actualByteSize = actualByteSize
        self.expectedDurationMs = expectedDurationMs
        self.actualDurationMs = actualDurationMs
        self.fingerprintChanged = fingerprintChanged
    }

    public var summary: String {
        var parts: [String] = []
        if let exp = expectedByteSize, let act = actualByteSize, exp != act {
            let expStr = ByteCountFormatter.string(fromByteCount: exp, countStyle: .file)
            let actStr = ByteCountFormatter.string(fromByteCount: act, countStyle: .file)
            parts.append("size changed (\(expStr) → \(actStr))")
        }
        if let exp = expectedDurationMs, let act = actualDurationMs, abs(exp - act) > MediaRelinkEngine.durationToleranceMs {
            let deltaSec = Double(act - exp) / 1000.0
            let sign = deltaSec >= 0 ? "+" : ""
            parts.append(String(format: "duration changed (%@%.1fs)", sign, deltaSec))
        }
        if fingerprintChanged && parts.isEmpty {
            parts.append("file contents changed")
        } else if fingerprintChanged {
            parts.append("fingerprint differs")
        }
        return parts.isEmpty ? "media file changed on disk" : parts.joined(separator: ", ")
    }
}

/// Live filesystem health state for a job's or session's source media.
public enum MediaAvailabilityStatus: Equatable, Hashable, Sendable {
    case available
    case missing(expectedPath: String)
    case changed(path: String, details: MediaChangeDetails)

    public var isHealthy: Bool {
        if case .available = self { return true }
        return false
    }

    public var isMissing: Bool {
        if case .missing = self { return true }
        return false
    }

    public var isChanged: Bool {
        if case .changed = self { return true }
        return false
    }
}

/// Pure-Swift value snapshot of one job or Sub Compare session checked or relinked by `MediaRelinkEngine`.
public struct MediaRelinkJobRecord: Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var expectedPath: String
    public var expectedDurationMs: Int?
    public var expectedFingerprint: ZGMFXMediaFingerprint?
    public var descriptor: MediaSourceDescriptor?

    public init(
        id: UUID,
        title: String,
        expectedPath: String,
        expectedDurationMs: Int? = nil,
        expectedFingerprint: ZGMFXMediaFingerprint? = nil,
        descriptor: MediaSourceDescriptor? = nil
    ) {
        self.id = id
        self.title = title
        self.expectedPath = expectedPath
        self.expectedDurationMs = expectedDurationMs
        self.expectedFingerprint = expectedFingerprint
        self.descriptor = descriptor
    }

    public var expectedFilename: String {
        let trimmed = expectedPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: trimmed).lastPathComponent
        }
        return expectedFingerprint?.filename ?? title
    }
}

/// Verification result returned before replacing a single episode's media file.
public struct SingleRelinkVerification: Equatable, Sendable {
    public var candidateURL: URL
    public var newFingerprint: ZGMFXMediaFingerprint?
    public var warnings: [String]

    public init(
        candidateURL: URL,
        newFingerprint: ZGMFXMediaFingerprint? = nil,
        warnings: [String] = []
    ) {
        self.candidateURL = candidateURL
        self.newFingerprint = newFingerprint
        self.warnings = warnings
    }

    public var hasMeaningfulDifference: Bool {
        !warnings.isEmpty
    }
}

// MARK: - Season Folder Relink Preview

public enum SeasonRelinkMatchKind: String, Equatable, Hashable, Codable, Sendable {
    case exactFilename = "exact_filename"
    case fingerprintMatch = "fingerprint_match"
    case episodeStemAndDuration = "episode_stem_duration"
    case episodeStem = "episode_stem"

    public var badgeTitle: String {
        switch self {
        case .exactFilename: "Exact Filename"
        case .fingerprintMatch: "Exact Fingerprint"
        case .episodeStemAndDuration: "Episode + Duration"
        case .episodeStem: "Episode Stem"
        }
    }
}

public struct SeasonRelinkMatchedItem: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var jobTitle: String
    public var oldPath: String
    public var newURL: URL
    public var matchKind: SeasonRelinkMatchKind
    public var warnings: [String]

    public init(
        id: UUID,
        jobTitle: String,
        oldPath: String,
        newURL: URL,
        matchKind: SeasonRelinkMatchKind,
        warnings: [String] = []
    ) {
        self.id = id
        self.jobTitle = jobTitle
        self.oldPath = oldPath
        self.newURL = newURL
        self.matchKind = matchKind
        self.warnings = warnings
    }
}

public struct SeasonRelinkAmbiguousItem: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var jobTitle: String
    public var oldPath: String
    public var candidateURLs: [URL]

    public init(id: UUID, jobTitle: String, oldPath: String, candidateURLs: [URL]) {
        self.id = id
        self.jobTitle = jobTitle
        self.oldPath = oldPath
        self.candidateURLs = candidateURLs
    }
}

public struct SeasonRelinkUnmatchedItem: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var jobTitle: String
    public var oldPath: String

    public init(id: UUID, jobTitle: String, oldPath: String) {
        self.id = id
        self.jobTitle = jobTitle
        self.oldPath = oldPath
    }
}

public struct SeasonRelinkPreview: Equatable, Sendable {
    public var folderURL: URL
    public var scannedMediaCount: Int
    public var matched: [SeasonRelinkMatchedItem]
    public var ambiguous: [SeasonRelinkAmbiguousItem]
    public var unmatched: [SeasonRelinkUnmatchedItem]

    public init(
        folderURL: URL,
        scannedMediaCount: Int,
        matched: [SeasonRelinkMatchedItem],
        ambiguous: [SeasonRelinkAmbiguousItem],
        unmatched: [SeasonRelinkUnmatchedItem]
    ) {
        self.folderURL = folderURL
        self.scannedMediaCount = scannedMediaCount
        self.matched = matched
        self.ambiguous = ambiguous
        self.unmatched = unmatched
    }
}

/// Parsed episode key used to match renamed episodes across season folders.
public struct NormalizedEpisodeKey: Equatable, Hashable, Sendable {
    public var normalizedStem: String
    public var showTokens: [String]
    public var seasonNumber: Int?
    public var episodeNumber: Int?

    public init(
        normalizedStem: String,
        showTokens: [String],
        seasonNumber: Int?,
        episodeNumber: Int?
    ) {
        self.normalizedStem = normalizedStem
        self.showTokens = showTokens
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
    }
}

// MARK: - MediaRelinkEngine

/// Pure-Swift engine for missing/changed media detection, single-episode relink verification,
/// and deterministic season folder batch relinking without modifying offline review data.
public enum MediaRelinkEngine: Sendable {
    /// Allowed duration variance (ms) before flagging changed or mismatched media.
    public static let durationToleranceMs: Int = 2_000
    /// Allowed duration variance (ms) when validating episode-stem matches in a season scan.
    public static let seasonDurationMatchToleranceMs: Int = 5_000

    private static let noiseTokens: Set<String> = [
        "1080p", "720p", "2160p", "480p", "576p", "4k", "uhd", "fhd", "hd",
        "bd", "bdrip", "bluray", "blu", "ray", "brrip", "dvd", "dvdrip",
        "web", "webdl", "webrip", "hdtv", "remux", "proper", "repack", "v2", "v3",
        "x264", "x265", "h264", "h265", "hevc", "avc", "av1", "vp9",
        "10bit", "8bit", "hdr", "hdr10", "dv", "dovi", "sdr",
        "flac", "aac", "ac3", "dts", "dtshd", "truehd", "lpcm", "opus", "pcm",
        "dual", "audio", "multi", "sub", "subs", "jpn", "eng", "raw",
    ]

    // MARK: - Availability & Changed-Media Detection

    /// Inspects whether `record`'s media is present and unchanged on disk.
    /// Designed to run off `@MainActor`; never mutates files or review state.
    public static func checkAvailability(
        for record: MediaRelinkJobRecord,
        actualDurationMs: Int? = nil
    ) -> MediaAvailabilityStatus {
        let fm = FileManager.default

        // Archive basenames are relink hints, never paths relative to the launch directory.
        for path in [record.expectedPath, record.descriptor?.primaryPath ?? ""] where !path.isEmpty && !path.hasPrefix("/") {
            return .missing(expectedPath: path)
        }
        if let descriptor = record.descriptor {
            switch descriptor.kind {
            case .bdmvPlaylist(let rootPath, let playlistID, _, _):
                let rootURL = URL(fileURLWithPath: rootPath)
                guard let detected = BDMVLocationDetector.detect(rootURL) else {
                    return .missing(expectedPath: rootPath)
                }
                let expectedMPLS = String(format: "%05d.mpls", playlistID)
                let children = (try? fm.contentsOfDirectory(
                    at: detected.playlistDirectoryURL,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )) ?? []
                let hasPlaylist = children.contains {
                    $0.lastPathComponent.caseInsensitiveCompare(expectedMPLS) == .orderedSame
                }
                return hasPlaylist ? .available : .missing(expectedPath: rootPath)

            case .dvdTitle(let videoTSPath, _):
                let url = URL(fileURLWithPath: videoTSPath)
                return BatchFolderScanner.isVideoTSDirectory(url)
                    ? .available
                    : .missing(expectedPath: videoTSPath)

            case .file:
                break
            }
        }

        let trimmed = record.expectedPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .available
        }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: trimmed, isDirectory: &isDir) else {
            return .missing(expectedPath: trimmed)
        }
        if isDir.boolValue {
            return .available
        }

        let fileURL = URL(fileURLWithPath: trimmed)
        let savedFingerprint = record.expectedFingerprint ?? record.descriptor?.provenance?.mediaFingerprint
        let expectedDuration = record.expectedDurationMs ?? savedFingerprint?.durationMs

        var actualSize: Int64? = nil
        if let attrs = try? fm.attributesOfItem(atPath: trimmed),
           let sizeNum = attrs[.size] as? NSNumber
        {
            actualSize = sizeNum.int64Value
        }

        var sizeDiffers = false
        var fingerprintChanged = false
        var durationDiffers = false

        if let savedFingerprint {
            if let actualSize, savedFingerprint.byteSize > 0, actualSize != savedFingerprint.byteSize {
                sizeDiffers = true
                fingerprintChanged = true
            } else if !savedFingerprint.partialHash.isEmpty {
                if let currentFP = try? ZGMFXMediaFingerprint.make(
                    fileURL: fileURL,
                    durationMs: actualDurationMs ?? expectedDuration ?? 0
                ), currentFP.partialHash != savedFingerprint.partialHash {
                    fingerprintChanged = true
                }
            }
        }

        if let expectedDuration, expectedDuration > 0,
           let actualDurationMs, actualDurationMs > 0,
           abs(expectedDuration - actualDurationMs) > durationToleranceMs
        {
            durationDiffers = true
        }

        if sizeDiffers || fingerprintChanged || durationDiffers {
            return .changed(
                path: trimmed,
                details: MediaChangeDetails(
                    expectedByteSize: savedFingerprint?.byteSize,
                    actualByteSize: actualSize,
                    expectedDurationMs: expectedDuration,
                    actualDurationMs: actualDurationMs,
                    fingerprintChanged: fingerprintChanged
                )
            )
        }

        return .available
    }

    // MARK: - Single-Episode Relink Verification

    /// Verifies a user-chosen replacement file against a job's recorded duration and fingerprint.
    public static func verifySingleRelink(
        record: MediaRelinkJobRecord,
        replacementURL: URL,
        replacementDurationMs: Int? = nil
    ) -> SingleRelinkVerification {
        let stdURL = replacementURL.standardizedFileURL
        let savedFingerprint = record.expectedFingerprint ?? record.descriptor?.provenance?.mediaFingerprint
        let expectedDuration = record.expectedDurationMs ?? savedFingerprint?.durationMs
        let newFingerprint = try? ZGMFXMediaFingerprint.make(
            fileURL: stdURL,
            durationMs: replacementDurationMs ?? expectedDuration ?? 0
        )

        var warnings: [String] = []
        if let expectedDuration, expectedDuration > 0,
           let replacementDurationMs, replacementDurationMs > 0,
           abs(expectedDuration - replacementDurationMs) > durationToleranceMs
        {
            let deltaSec = Double(replacementDurationMs - expectedDuration) / 1000.0
            let sign = deltaSec >= 0 ? "+" : ""
            warnings.append(String(format: "Duration differs by %@%.1f s from the original episode.", sign, deltaSec))
        }

        if let savedFingerprint, let newFingerprint {
            if !savedFingerprint.partialHash.isEmpty, !newFingerprint.partialHash.isEmpty,
               savedFingerprint.partialHash != newFingerprint.partialHash
            {
                let oldSize = ByteCountFormatter.string(fromByteCount: savedFingerprint.byteSize, countStyle: .file)
                let newSize = ByteCountFormatter.string(fromByteCount: newFingerprint.byteSize, countStyle: .file)
                if savedFingerprint.byteSize != newFingerprint.byteSize {
                    warnings.append("File fingerprint and size differ (\(oldSize) → \(newSize)). Verify subtitle timing after relinking.")
                } else {
                    warnings.append("File fingerprint differs from the original media. Verify subtitle timing after relinking.")
                }
            }
        }

        return SingleRelinkVerification(
            candidateURL: stdURL,
            newFingerprint: newFingerprint,
            warnings: warnings
        )
    }

    // MARK: - Season Folder Relink Scanner & Deterministic Matcher

    /// Scans `folderURL` for candidate video/media files and returns a deterministic
    /// `matched` / `ambiguous` / `unmatched` preview for all missing records.
    public static func previewSeasonRelink(
        missingRecords: [MediaRelinkJobRecord],
        in folderURL: URL,
        includeSubfolders: Bool = true,
        candidateDurationsMs: [String: Int] = [:],
        allowedExtensions: Set<String> = BatchFolderScanner.videoExtensions
    ) -> SeasonRelinkPreview {
        let candidates = discoverCandidateFiles(
            in: folderURL,
            includeSubfolders: includeSubfolders,
            allowedExtensions: allowedExtensions
        )

        struct CandidateMeta {
            let url: URL
            let lowerFilename: String
            let byteSize: Int64?
            let episodeKey: NormalizedEpisodeKey
            let durationMs: Int?
        }

        let candidateMetas: [CandidateMeta] = candidates.map { url in
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value
            let duration = candidateDurationsMs[url.path] ?? candidateDurationsMs[url.standardizedFileURL.path]
            return CandidateMeta(
                url: url,
                lowerFilename: url.lastPathComponent.lowercased(),
                byteSize: size,
                episodeKey: normalizeEpisodeStem(url.lastPathComponent),
                durationMs: duration
            )
        }

        // Lazy fingerprint cache so we only hash candidates when byteSize matches an expected fingerprint.
        var fingerprintCache: [String: ZGMFXMediaFingerprint] = [:]
        func fingerprint(for candidate: CandidateMeta) -> ZGMFXMediaFingerprint? {
            if let cached = fingerprintCache[candidate.url.path] {
                return cached
            }
            guard let fp = try? ZGMFXMediaFingerprint.make(
                fileURL: candidate.url,
                durationMs: candidate.durationMs ?? 0
            ) else {
                return nil
            }
            fingerprintCache[candidate.url.path] = fp
            return fp
        }

        enum RawProposal {
            case matched(CandidateMeta, SeasonRelinkMatchKind)
            case ambiguous([CandidateMeta])
            case unmatched
        }

        var proposals: [(record: MediaRelinkJobRecord, proposal: RawProposal)] = []

        for record in missingRecords {
            if Task.isCancelled { break }
            let expectedLowerName = record.expectedFilename.lowercased()
            let savedFP = record.expectedFingerprint ?? record.descriptor?.provenance?.mediaFingerprint
            let expectedDuration = record.expectedDurationMs ?? savedFP?.durationMs

            // Priority 1: Exact filename match (case-insensitive).
            let exactNameMatches = candidateMetas.filter { $0.lowerFilename == expectedLowerName }
            if exactNameMatches.count == 1 {
                proposals.append((record, .matched(exactNameMatches[0], .exactFilename)))
                continue
            } else if exactNameMatches.count > 1 {
                // Disambiguate duplicate filenames in subfolders using fingerprint if available.
                if let savedFP, !savedFP.partialHash.isEmpty {
                    let fpMatches = exactNameMatches.filter { cand in
                        cand.byteSize == savedFP.byteSize && fingerprint(for: cand)?.partialHash == savedFP.partialHash
                    }
                    if fpMatches.count == 1 {
                        proposals.append((record, .matched(fpMatches[0], .exactFilename)))
                        continue
                    }
                }
                proposals.append((record, .ambiguous(exactNameMatches)))
                continue
            }

            // Priority 2: Exact fingerprint match (size + partial SHA-256, survives arbitrary renames).
            if let savedFP, savedFP.byteSize > 0, !savedFP.partialHash.isEmpty {
                let sizeMatches = candidateMetas.filter { $0.byteSize == savedFP.byteSize }
                let fpMatches = sizeMatches.filter { fingerprint(for: $0)?.partialHash == savedFP.partialHash }
                if fpMatches.count == 1 {
                    proposals.append((record, .matched(fpMatches[0], .fingerprintMatch)))
                    continue
                } else if fpMatches.count > 1 {
                    proposals.append((record, .ambiguous(fpMatches)))
                    continue
                }
            }

            // Priority 3: Normalized episode stem + optional duration/fingerprint narrowing.
            let recordKey = normalizeEpisodeStem(record.expectedFilename.isEmpty ? record.title : record.expectedFilename)
            let stemCandidates = candidateMetas.filter { candidateMatchesKey($0.episodeKey, expected: recordKey) }
            if !stemCandidates.isEmpty {
                var narrowed = stemCandidates
                var usedDurationCheck = false

                // Prefer exact normalized stem match when available.
                let exactStem = narrowed.filter {
                    !$0.episodeKey.normalizedStem.isEmpty && $0.episodeKey.normalizedStem == recordKey.normalizedStem
                }
                if exactStem.count == 1 {
                    narrowed = exactStem
                }

                // Narrow by duration when both sides have known duration.
                if let expectedDuration, expectedDuration > 0 {
                    let withDuration = narrowed.filter { cand in
                        guard let dur = cand.durationMs, dur > 0 else { return false }
                        return abs(dur - expectedDuration) <= seasonDurationMatchToleranceMs
                    }
                    if !withDuration.isEmpty {
                        narrowed = withDuration
                        usedDurationCheck = true
                    }
                }

                if narrowed.count == 1 {
                    proposals.append((record, .matched(narrowed[0], usedDurationCheck ? .episodeStemAndDuration : .episodeStem)))
                } else {
                    proposals.append((record, .ambiguous(narrowed)))
                }
                continue
            }

            proposals.append((record, .unmatched))
        }

        // One-to-one conflict resolution: if two missing jobs claimed the exact same candidate file,
        // demote conflicting claims to `ambiguous` so the user resolves them explicitly.
        var claimCounts: [String: Int] = [:]
        for (_, proposal) in proposals {
            if case .matched(let candidate, _) = proposal {
                claimCounts[candidate.url.path, default: 0] += 1
            }
        }

        var matched: [SeasonRelinkMatchedItem] = []
        var ambiguous: [SeasonRelinkAmbiguousItem] = []
        var unmatched: [SeasonRelinkUnmatchedItem] = []

        for (record, proposal) in proposals {
            switch proposal {
            case .matched(let candidate, let kind):
                if (claimCounts[candidate.url.path] ?? 0) > 1 {
                    ambiguous.append(
                        SeasonRelinkAmbiguousItem(
                            id: record.id,
                            jobTitle: record.title,
                            oldPath: record.expectedPath,
                            candidateURLs: [candidate.url]
                        )
                    )
                } else {
                    let verification = verifySingleRelink(
                        record: record,
                        replacementURL: candidate.url,
                        replacementDurationMs: candidate.durationMs
                    )
                    matched.append(
                        SeasonRelinkMatchedItem(
                            id: record.id,
                            jobTitle: record.title,
                            oldPath: record.expectedPath,
                            newURL: candidate.url,
                            matchKind: kind,
                            warnings: verification.warnings
                        )
                    )
                }
            case .ambiguous(let cands):
                ambiguous.append(
                    SeasonRelinkAmbiguousItem(
                        id: record.id,
                        jobTitle: record.title,
                        oldPath: record.expectedPath,
                        candidateURLs: cands.map(\.url)
                    )
                )
            case .unmatched:
                unmatched.append(
                    SeasonRelinkUnmatchedItem(
                        id: record.id,
                        jobTitle: record.title,
                        oldPath: record.expectedPath
                    )
                )
            }
        }

        return SeasonRelinkPreview(
            folderURL: folderURL.standardizedFileURL,
            scannedMediaCount: candidates.count,
            matched: matched,
            ambiguous: ambiguous,
            unmatched: unmatched
        )
    }

    // MARK: - Episode Stem Normalization

    /// Normalizes a media filename or title into a canonical episode key (stripping group tags,
    /// resolution/codec metadata, and extracting season/episode numbers).
    public static func normalizeEpisodeStem(_ filenameOrTitle: String) -> NormalizedEpisodeKey {
        let base = URL(fileURLWithPath: filenameOrTitle).deletingPathExtension().lastPathComponent
        let withoutBrackets = stripDelimitedGroups(in: base)
        let lowered = withoutBrackets.lowercased()

        let rawTokens = lowered
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        // Extract SxxExx first (e.g. s01e03, s2e12), then explicit ep/episode markers,
        // then dash-delimited episode numbers (e.g. "Gundam 00 - 03"), and finally
        // token-based trailing numeric fallback so numeric show titles ("Gundam 00",
        // "Mob Psycho 100") preserve their title number in `showTokens`.
        var seasonNumber: Int? = nil
        var episodeNumber: Int? = nil
        var episodeTokenIndex: Int? = nil

        if let match = lowered.firstMatch(of: /(?:^|[^a-z0-9])s(\d{1,2})\s*[.\-_]?\s*e(\d{1,3})(?:$|[^a-z0-9])/) {
            seasonNumber = Int(match.1)
            episodeNumber = Int(match.2)
        } else if let match = lowered.firstMatch(of: /(?:^|[^a-z0-9])(?:ep(?:isode)?)\s*[.\-_#]?\s*(\d{1,3})(?:$|[^a-z0-9])/) {
            episodeNumber = Int(match.1)
        } else {
            let dashMatches = lowered.matches(of: /\s[-–—]\s*(\d{1,3})(?:v\d)?(?=$|[\s\-_.])/)
            if let lastDash = dashMatches.last, let ep = Int(lastDash.1) {
                episodeNumber = ep
            } else {
                var numericCandidates: [(index: Int, value: Int)] = []
                for (idx, token) in rawTokens.enumerated() {
                    if noiseTokens.contains(token) { continue }
                    if let m = token.wholeMatch(of: /(\d{1,3})(?:v\d)?/), let value = Int(m.1) {
                        numericCandidates.append((idx, value))
                    }
                }
                if let chosen = numericCandidates.last(where: { $0.value > 0 }) ?? numericCandidates.last {
                    episodeNumber = chosen.value
                    episodeTokenIndex = chosen.index
                }
            }
        }

        if episodeTokenIndex == nil, let ep = episodeNumber {
            episodeTokenIndex = rawTokens.lastIndex { token in
                if let m = token.wholeMatch(of: /(\d{1,3})(?:v\d)?/), Int(m.1) == ep {
                    return true
                }
                return false
            }
        }

        // Filter technical noise and the matched episode marker while keeping show-title numbers.
        var showTokens: [String] = []
        for (idx, token) in rawTokens.enumerated() {
            if noiseTokens.contains(token) { continue }
            if token == "ep" || token == "episode" { continue }
            if token.wholeMatch(of: /s\d{1,2}e\d{1,3}/) != nil { continue }
            if seasonNumber != nil, token.wholeMatch(of: /s\d{1,2}/) != nil { continue }
            if episodeNumber != nil, token.wholeMatch(of: /e\d{1,3}/) != nil { continue }
            if token.wholeMatch(of: /ep\d{1,3}/) != nil { continue }
            if idx == episodeTokenIndex { continue }
            showTokens.append(token)
        }

        let normalizedStem: String
        if let season = seasonNumber, let ep = episodeNumber {
            let prefix = showTokens.joined(separator: " ")
            normalizedStem = prefix.isEmpty
                ? String(format: "s%02de%02d", season, ep)
                : "\(prefix) \(String(format: "s%02de%02d", season, ep))"
        } else if let ep = episodeNumber {
            let prefix = showTokens.joined(separator: " ")
            normalizedStem = prefix.isEmpty
                ? String(format: "e%02d", ep)
                : "\(prefix) \(String(format: "e%02d", ep))"
        } else {
            normalizedStem = showTokens.joined(separator: " ")
        }

        return NormalizedEpisodeKey(
            normalizedStem: normalizedStem,
            showTokens: showTokens,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber
        )
    }

    private static func candidateMatchesKey(_ candidate: NormalizedEpisodeKey, expected: NormalizedEpisodeKey) -> Bool {
        if !expected.normalizedStem.isEmpty && candidate.normalizedStem == expected.normalizedStem {
            return true
        }
        guard let expEp = expected.episodeNumber, let candEp = candidate.episodeNumber, expEp == candEp else {
            return false
        }
        // If both explicitly specify a season number, they must agree.
        if let expS = expected.seasonNumber, let candS = candidate.seasonNumber, expS != candS {
            return false
        }
        // If both have show tokens, require at least one shared meaningful token (or either side has no tokens).
        if !expected.showTokens.isEmpty && !candidate.showTokens.isEmpty {
            let expSet = Set(expected.showTokens)
            let candSet = Set(candidate.showTokens)
            if expSet.isDisjoint(with: candSet) {
                return false
            }
        }
        return true
    }

    private static func stripDelimitedGroups(in text: String) -> String {
        var result = ""
        var squareDepth = 0
        var parenDepth = 0
        for ch in text {
            switch ch {
            case "[":
                squareDepth += 1
            case "]":
                if squareDepth > 0 { squareDepth -= 1 }
            case "(":
                parenDepth += 1
            case ")":
                if parenDepth > 0 { parenDepth -= 1 }
            default:
                if squareDepth == 0 && parenDepth == 0 {
                    result.append(ch)
                }
            }
        }
        return result
    }

    private static func discoverCandidateFiles(
        in folderURL: URL,
        includeSubfolders: Bool,
        allowedExtensions: Set<String>
    ) -> [URL] {
        let fm = FileManager.default
        let root = folderURL.standardizedFileURL
        var queue: [URL] = [root]
        var visited: Set<String> = []
        var found: [URL] = []

        while !queue.isEmpty && !Task.isCancelled {
            let dir = queue.removeFirst()
            let key = dir.standardizedFileURL.path
            guard visited.insert(key).inserted else { continue }
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            var subdirs: [URL] = []
            for child in children {
                if Task.isCancelled { break }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: child.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    // Never descend into BDMV/STREAM/ or VIDEO_TS/ when scanning for episode video files.
                    if BDMVLocationDetector.isBDMVSource(child) || BatchFolderScanner.isVideoTSDirectory(child) {
                        continue
                    }
                    if includeSubfolders {
                        subdirs.append(child)
                    }
                } else {
                    let ext = child.pathExtension.lowercased()
                    if allowedExtensions.contains(ext), !BDMVLocationDetector.isInsideBDMVStreamDirectory(child) {
                        found.append(child.standardizedFileURL)
                    }
                }
            }
            subdirs.sort { BatchFolderScanner.naturalCompare($0.lastPathComponent, $1.lastPathComponent) }
            queue.append(contentsOf: subdirs)
        }

        found.sort { BatchFolderScanner.naturalCompare($0.path, $1.path) }
        return found
    }
}

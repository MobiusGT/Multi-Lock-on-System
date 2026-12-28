import Foundation

// MARK: - Persistent Sub Compare Session Models (S-036)

/// Complete serializable snapshot of a `Sub Compare` workspace session.
public struct SubCompareSession: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var tracks: [SubCompareTrack]
    public var anchorSlotIndex: Int
    public var alignmentMode: SubCompareAlignmentMode
    public var timingMode: SubCompareMasterTimingMode
    public var pinnedTimingSlot: Int?
    public var rows: [SubCompareRow]
    public var selectedRowID: UUID?
    public var attachedVideoPath: String?
    public var videoWidth: Int
    public var videoHeight: Int
    public var originalCCSourceLabel: String?
    public var originalCCCues: [SubCompareCue]
    public var sceneCutMs: [Int]
    public var trackScores: [TrackTimingScore]
    public var recommendedTimingSlot: Int
    /// Optional source track slot whose non-dialogue `.ass` styles & events (`Sign` / `OP` / `ED`) merge into Master `.ass` export.
    public var mergeNonDialogueSlot: Int?
    /// 12-6a: the reference layer is a video-locked transcript (paired by time) rather than JP CC.
    public var originalCCIsTranscript: Bool = false
    /// 12-6a: manual JP CC Offset Nudge in milliseconds.
    public var originalCCNudgeMs: Int = 0
    /// 12-11: unified persistent media source descriptor (local file, DVD title, or BDMV playlist + provenance).
    public var mediaSourceDescriptor: MediaSourceDescriptor? = nil

    public init(
        id: UUID = UUID(),
        title: String = "Untitled Comparison",
        createdAt: Date = Date.now,
        updatedAt: Date = Date.now,
        tracks: [SubCompareTrack] = [],
        anchorSlotIndex: Int = 0,
        alignmentMode: SubCompareAlignmentMode = .autoHybrid,
        timingMode: SubCompareMasterTimingMode = .recommendedTrack,
        pinnedTimingSlot: Int? = nil,
        rows: [SubCompareRow] = [],
        selectedRowID: UUID? = nil,
        attachedVideoPath: String? = nil,
        videoWidth: Int = 1920,
        videoHeight: Int = 1080,
        originalCCSourceLabel: String? = nil,
        originalCCCues: [SubCompareCue] = [],
        sceneCutMs: [Int] = [],
        trackScores: [TrackTimingScore] = [],
        recommendedTimingSlot: Int = 0,
        mergeNonDialogueSlot: Int? = nil,
        mediaSourceDescriptor: MediaSourceDescriptor? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tracks = tracks
        self.anchorSlotIndex = anchorSlotIndex
        self.alignmentMode = alignmentMode
        self.timingMode = timingMode
        self.pinnedTimingSlot = pinnedTimingSlot
        self.rows = rows
        self.selectedRowID = selectedRowID
        self.attachedVideoPath = attachedVideoPath
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.originalCCSourceLabel = originalCCSourceLabel
        self.originalCCCues = originalCCCues
        self.sceneCutMs = sceneCutMs
        self.trackScores = trackScores
        self.recommendedTimingSlot = recommendedTimingSlot
        self.mergeNonDialogueSlot = mergeNonDialogueSlot
        self.mediaSourceDescriptor = mediaSourceDescriptor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled Comparison"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date.now
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date.now
        var slots = Set<Int>()
        var ids = Set<UUID>()
        tracks = (try c.decodeIfPresent([SubCompareTrack].self, forKey: .tracks) ?? []).filter {
            slots.insert($0.slotIndex).inserted && ids.insert($0.id).inserted
        }
        anchorSlotIndex = try c.decodeIfPresent(Int.self, forKey: .anchorSlotIndex) ?? 0
        alignmentMode = try c.decodeIfPresent(SubCompareAlignmentMode.self, forKey: .alignmentMode) ?? .autoHybrid
        timingMode = try c.decodeIfPresent(SubCompareMasterTimingMode.self, forKey: .timingMode) ?? .recommendedTrack
        pinnedTimingSlot = try c.decodeIfPresent(Int.self, forKey: .pinnedTimingSlot)
        rows = try c.decodeIfPresent([SubCompareRow].self, forKey: .rows) ?? []
        SubCompareAligner.restoreSourceIdentities(in: &rows, tracks: tracks)
        selectedRowID = try c.decodeIfPresent(UUID.self, forKey: .selectedRowID)
        if let path = try c.decodeIfPresent(String.self, forKey: .attachedVideoPath),
           path.hasPrefix("/"), !path.contains("\0"),
           SafeFiles.regular(URL(fileURLWithPath: path), limit: Int.max, allowMissing: true) {
            attachedVideoPath = path
        } else {
            attachedVideoPath = nil
        }
        videoWidth = min(16_384, max(1, try c.decodeIfPresent(Int.self, forKey: .videoWidth) ?? 1920))
        videoHeight = min(16_384, max(1, try c.decodeIfPresent(Int.self, forKey: .videoHeight) ?? 1080))
        originalCCSourceLabel = try c.decodeIfPresent(String.self, forKey: .originalCCSourceLabel)
        originalCCCues = SubCompareTrack.bounded(try c.decodeIfPresent([SubCompareCue].self, forKey: .originalCCCues) ?? [])
        let cuts = try c.decodeIfPresent([Int].self, forKey: .sceneCutMs) ?? []
        sceneCutMs = SceneCutDetector.validCuts(cuts) ? cuts : []
        trackScores = try c.decodeIfPresent([TrackTimingScore].self, forKey: .trackScores) ?? []
        recommendedTimingSlot = try c.decodeIfPresent(Int.self, forKey: .recommendedTimingSlot) ?? 0
        mergeNonDialogueSlot = try c.decodeIfPresent(Int.self, forKey: .mergeNonDialogueSlot)
        originalCCIsTranscript = try c.decodeIfPresent(Bool.self, forKey: .originalCCIsTranscript) ?? false
        originalCCNudgeMs = max(-600_000, min(600_000, try c.decodeIfPresent(Int.self, forKey: .originalCCNudgeMs) ?? 0))
        if let decodedDescriptor = try c.decodeIfPresent(MediaSourceDescriptor.self, forKey: .mediaSourceDescriptor) {
            let primary = decodedDescriptor.primaryPath
            // Detached archive descriptors retain a single filename for explicit relinking.
            let detached = attachedVideoPath == nil && !primary.isEmpty && primary != "." && primary != ".."
                && !primary.contains("/") && !primary.contains("\\") && !primary.contains(":")
            if (primary.hasPrefix("/") || detached), !primary.contains("\0") {
                mediaSourceDescriptor = decodedDescriptor
            } else {
                mediaSourceDescriptor = nil
            }
        } else {
            mediaSourceDescriptor = nil
        }
    }

    public var summary: SubCompareSessionSummary {
        SubCompareSessionSummary(
            id: id,
            title: title,
            trackCount: tracks.count,
            rowCount: rows.count,
            reviewedCount: rows.filter(\.isReviewed).count,
            updatedAt: updatedAt
        )
    }
}

/// Lightweight session metadata surfaced inside the `Sessions` switcher menu.
public struct SubCompareSessionSummary: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var title: String
    public var trackCount: Int
    public var rowCount: Int
    public var reviewedCount: Int
    public var updatedAt: Date

    public init(
        id: UUID,
        title: String,
        trackCount: Int,
        rowCount: Int,
        reviewedCount: Int,
        updatedAt: Date
    ) {
        self.id = id
        self.title = title
        self.trackCount = trackCount
        self.rowCount = rowCount
        self.reviewedCount = reviewedCount
        self.updatedAt = updatedAt
    }
}

// MARK: - Atomic Disk Store

/// Persists `Sub Compare` sessions atomically as JSON under `<rootDirectory>/sub_compare_sessions/`.
public struct SubCompareSessionStore: Sendable {
    private let storage: ProjectStorageLayout
    public var sessionsDirectory: URL { storage.sessions }

    public init(rootDirectory: URL) {
        storage = ProjectStorageLayout(baseURL: rootDirectory)
    }

    public func sessionURL(for id: UUID) -> URL {
        sessionsDirectory.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
    }

    func contains(_ id: UUID) throws -> Bool {
        try ProjectStorageLayout.checkDirectory(sessionsDirectory)
        let url = sessionURL(for: id)
        guard SafeFiles.regular(url, limit: Int.max, allowMissing: true) else {
            throw CocoaError(.fileReadNoPermission)
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private var lastActiveFileURL: URL {
        sessionsDirectory.appendingPathComponent("last_active_session.json", isDirectory: false)
    }

    private struct LastActivePointer: Codable {
        var sessionID: UUID
    }

    public func save(_ session: SubCompareSession, markAsLastActive: Bool = true) throws {
        try ProjectStorageLayout.checkDirectory(sessionsDirectory, create: true)
        var stamped = session
        stamped.updatedAt = Date.now

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let data = try encoder.encode(stamped)
        try data.write(to: sessionURL(for: stamped.id), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sessionURL(for: stamped.id).path)

        if markAsLastActive {
            let pointerData = try encoder.encode(LastActivePointer(sessionID: stamped.id))
            try pointerData.write(to: lastActiveFileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lastActiveFileURL.path)
        }
    }

    public func load(id: UUID) throws -> SubCompareSession {
        try ProjectStorageLayout.checkDirectory(sessionsDirectory)
        let data = try SafeFiles.read(sessionURL(for: id), limit: 64 * 1024 * 1024)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SubCompareSession.self, from: data)
    }

    public func loadLastActive() -> SubCompareSession? {
        guard (try? ProjectStorageLayout.checkDirectory(sessionsDirectory)) == true else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let ptrData = try? SafeFiles.read(lastActiveFileURL, limit: 64 * 1024 * 1024),
           let ptr = try? decoder.decode(LastActivePointer.self, from: ptrData),
           let session = try? load(id: ptr.sessionID)
        {
            return session
        }
        guard let latest = listSummaries().first else { return nil }
        return try? load(id: latest.id)
    }

    /// Whether there is any saved session, without reading one.
    public var hasSessions: Bool {
        guard (try? ProjectStorageLayout.checkDirectory(sessionsDirectory)) == true,
              let names = try? FileManager.default.contentsOfDirectory(atPath: sessionsDirectory.path)
        else { return false }
        return names.contains { UUID(uuidString: ($0 as NSString).deletingPathExtension) != nil && $0.lowercased().hasSuffix(".json") }
    }

    public func listSummaries() -> [SubCompareSessionSummary] {
        guard (try? ProjectStorageLayout.checkDirectory(sessionsDirectory)) == true,
              let files = try? FileManager.default.contentsOfDirectory(
            at: sessionsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var summaries: [SubCompareSessionSummary] = []
        for url in files where url.pathExtension.lowercased() == "json" && url.lastPathComponent != "last_active_session.json" {
            if let data = try? SafeFiles.read(url, limit: 64 * 1024 * 1024),
               let session = try? decoder.decode(SubCompareSession.self, from: data)
            {
                summaries.append(session.summary)
            }
        }
        return summaries.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func delete(id: UUID) throws {
        try ProjectStorageLayout.checkDirectory(sessionsDirectory)
        let target = sessionURL(for: id)
        guard SafeFiles.regular(target, limit: Int.max, allowMissing: true) else { throw CocoaError(.fileWriteNoPermission) }
        let lock = try storage.project(id).acquireLock()
        defer { lock.release() }
        try storage.deleteProject(id, holding: lock)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        let decoder = JSONDecoder()
        if let ptrData = try? SafeFiles.read(lastActiveFileURL, limit: 64 * 1024 * 1024),
           let ptr = try? decoder.decode(LastActivePointer.self, from: ptrData),
           ptr.sessionID == id
        {
            try? FileManager.default.removeItem(at: lastActiveFileURL)
        }
    }
}

// MARK: - Consensus Auto-Fill & Conflict Stepping Engine

public enum SubCompareConsensusEngine: Sendable {
    /// Normalizes a subtitle line for consensus agreement: lowercases, normalizes quotes/dashes/ellipsis,
    /// strips punctuation differences, and collapses whitespace.
    public static func normalizeForConsensus(_ text: String) -> String {
        let unified = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "—", with: " ")
            .replacingOccurrences(of: "–", with: " ")
            .replacingOccurrences(of: "…", with: " ")
            .lowercased()

        let stripped = unified.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "'" {
                return Character(scalar)
            }
            return " "
        }
        return String(stripped)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Returns `true` when every loaded track slot is present on `row` and all loaded tracks agree
    /// after whitespace & minor punctuation normalization.
    public static func isConsensusRow(_ row: SubCompareRow, loadedSlots: [Int]) -> Bool {
        guard loadedSlots.count >= 2 else { return false }
        var baseline: String? = nil
        for slot in loadedSlots {
            guard let cell = row.cells[slot] else { return false }
            let norm = normalizeForConsensus(cell.text)
            guard !norm.isEmpty else { return false }
            if let existing = baseline {
                if existing != norm { return false }
            } else {
                baseline = norm
            }
        }
        return baseline != nil
    }

    /// Auto-fills every unreviewed consensus row with the preferred track's (`preferredSlot`, falling back
    /// to first loaded slot) exact punctuation/casing and marks those rows reviewed.
    /// Skips rows whose text is locked via `CueLockFlags.text`.
    public static func autoFillConsensusRows(
        in rows: [SubCompareRow],
        loadedSlots: [Int],
        preferredSlot: Int
    ) -> (rows: [SubCompareRow], filledCount: Int) {
        let detailed = autoFillConsensusRowsWithLockReport(in: rows, loadedSlots: loadedSlots, preferredSlot: preferredSlot)
        return (detailed.rows, detailed.filledCount)
    }

    public static func autoFillConsensusRowsWithLockReport(
        in rows: [SubCompareRow],
        loadedSlots: [Int],
        preferredSlot: Int
    ) -> (rows: [SubCompareRow], filledCount: Int, skippedLockedCount: Int) {
        guard loadedSlots.count >= 2, !rows.isEmpty else {
            return (rows, 0, 0)
        }
        var updated = rows
        var filled = 0
        var skippedLocked = 0

        for i in updated.indices {
            if updated[i].isReviewed { continue }
            guard isConsensusRow(updated[i], loadedSlots: loadedSlots) else { continue }
            if !updated[i].cueLocks.canMutateText {
                skippedLocked += 1
                continue
            }

            let chosenSlot = updated[i].cells[preferredSlot] != nil
                ? preferredSlot
                : (loadedSlots.first(where: { updated[i].cells[$0] != nil }) ?? preferredSlot)
            guard let cell = updated[i].cells[chosenSlot] else { continue }

            updated[i].selectedTrackSlot = chosenSlot
            updated[i].masterText = cell.text
            updated[i].masterIsItalic = cell.isItalic
            updated[i].masterIsTopZone = cell.isTopZone
            updated[i].isReviewed = true
            filled += 1
        }
        return (updated, filled, skippedLocked)
    }

    /// Steps strictly across conflict rows (`status != .identical`), prioritizing unreviewed conflicts first
    /// and wrapping smoothly around the list in either direction (`direction >= 0` forward, `< 0` backward).
    public static func stepConflictRowID(
        in rows: [SubCompareRow],
        currentRowID: UUID?,
        direction: Int = 1
    ) -> UUID? {
        guard !rows.isEmpty else { return nil }

        let unreviewedConflictIndices = rows.indices.filter { rows[$0].status != .identical && !rows[$0].isReviewed }
        let conflictIndices = !unreviewedConflictIndices.isEmpty
            ? unreviewedConflictIndices
            : rows.indices.filter { rows[$0].status != .identical }

        guard !conflictIndices.isEmpty else { return nil }

        guard let currentRowID,
              let currentIdx = rows.firstIndex(where: { $0.id == currentRowID })
        else {
            return direction >= 0 ? rows[conflictIndices.first!].id : rows[conflictIndices.last!].id
        }

        if direction >= 0 {
            if let next = conflictIndices.first(where: { $0 > currentIdx }) {
                return rows[next].id
            }
            return rows[conflictIndices.first!].id
        } else {
            if let prev = conflictIndices.last(where: { $0 < currentIdx }) {
                return rows[prev].id
            }
            return rows[conflictIndices.last!].id
        }
    }
}

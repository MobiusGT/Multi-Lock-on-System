import Foundation

// MARK: - Timing Mode & Speech / Score Models

/// Master Track timing mode for `Sub Compare`.
public enum SubCompareMasterTimingMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case recommendedTrack = "recommended_track"
    case bestPerLine = "best_per_line"
    case autoTiming = "auto_timing"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .recommendedTrack: "Recommended Track"
        case .bestPerLine: "Best Timing Per Line"
        case .autoTiming: "Auto-Timing (Improve Timing)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .recommendedTrack: "Recommended"
        case .bestPerLine: "Best Per Line"
        case .autoTiming: "Auto-Timing"
        }
    }
}

/// A known speech activity interval sourced from Original-Language CC or Stage 1.5 Whisper STT.
public struct SpeechInterval: Equatable, Codable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var text: String

    public init(startMs: Int, endMs: Int, text: String = "") {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
    }

    public static func fromCues(_ cues: [SubCompareCue]) -> [SpeechInterval] {
        cues
            .filter { !$0.isVectorDrawing }
            .map { SpeechInterval(startMs: $0.startMs, endMs: $0.endMs, text: $0.text) }
            .sorted { $0.startMs < $1.startMs }
    }
}

/// Detailed 0–100 timing quality breakdown for a single comparison track.
public struct TrackTimingScore: Equatable, Codable, Identifiable, Sendable {
    public var id: Int { slotIndex }
    public var slotIndex: Int
    public var label: String
    public var totalScore: Int
    public var speechAlignmentScore: Int
    public var hasSpeechReference: Bool
    public var sceneSnapScore: Int
    public var hasSceneCuts: Bool
    public var hygieneScore: Int
    public var cueCount: Int
    public var overlapCount: Int
    public var flashCueCount: Int
    public var highCPSCount: Int
    public var shotBleedCount: Int
    public var medianSpeechDeltaMs: Int?
    public var summary: String

    public init(
        slotIndex: Int,
        label: String,
        totalScore: Int,
        speechAlignmentScore: Int,
        hasSpeechReference: Bool,
        sceneSnapScore: Int,
        hasSceneCuts: Bool,
        hygieneScore: Int,
        cueCount: Int,
        overlapCount: Int,
        flashCueCount: Int,
        highCPSCount: Int,
        shotBleedCount: Int,
        medianSpeechDeltaMs: Int?,
        summary: String
    ) {
        self.slotIndex = slotIndex
        self.label = label
        self.totalScore = min(max(0, totalScore), 100)
        self.speechAlignmentScore = min(max(0, speechAlignmentScore), 100)
        self.hasSpeechReference = hasSpeechReference
        self.sceneSnapScore = min(max(0, sceneSnapScore), 100)
        self.hasSceneCuts = hasSceneCuts
        self.hygieneScore = min(max(0, hygieneScore), 100)
        self.cueCount = cueCount
        self.overlapCount = overlapCount
        self.flashCueCount = flashCueCount
        self.highCPSCount = highCPSCount
        self.shotBleedCount = shotBleedCount
        self.medianSpeechDeltaMs = medianSpeechDeltaMs
        self.summary = summary
    }
}

/// Combined track timing evaluation result.
public struct TimingRecommendationResult: Equatable, Sendable {
    public var scores: [TrackTimingScore]
    public var recommendedSlotIndex: Int

    public init(scores: [TrackTimingScore], recommendedSlotIndex: Int) {
        self.scores = scores
        self.recommendedSlotIndex = recommendedSlotIndex
    }

    public var recommendedScore: TrackTimingScore? {
        scores.first { $0.slotIndex == recommendedSlotIndex }
    }
}

// MARK: - Scene-Cut Detector & Disk Cache

public enum SceneCutDetector: Sendable {
    public static let defaultThreshold: Double = 0.20

    private static func thresholdArgument(_ threshold: Double) -> String {
        let value = threshold.isFinite ? min(1, max(0, threshold)) : defaultThreshold
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// FFmpeg arguments to detect video shot boundaries cleanly without decoding audio.
    public static func ffmpegArguments(videoURL: URL, threshold: Double = defaultThreshold) -> [String] {
        let formattedThreshold = thresholdArgument(threshold)
        return [
            "-hide_banner",
            "-nostats",
            "-an",
            "-sn",
            "-nostdin", "-protocol_whitelist", "file",
            "-i", videoURL.path,
            "-vf", "select='gte(scene,\(formattedThreshold))',showinfo,metadata=mode=print:key=lavfi.scene_score",
            "-f", "null",
            "-",
        ]
    }

    /// The select filter already computes lavfi.scene_score. Its metadata
    /// printer emits a frame header followed by the value on a separate line.
    /// Keep nearby cuts distinct so a minor cut cannot mask a major one.
    public static func parseSceneBoundaries(_ stderr: String) -> [SceneCutBoundary] {
        var scores: [Int: Double] = [:]
        var pending: Int?
        for line in stderr.split(whereSeparator: \.isNewline) {
            if line.contains("pts_time:") && (line.contains("metadata") || line.contains("frame:")) {
                pending = nil
                if let match = line.firstMatch(of: /pts_time:([0-9]{1,7}(?:\.[0-9]{1,12})?)(?![0-9.eE])/),
                   let seconds = Double(match.1) {
                    pending = Int((seconds * 1000).rounded())
                }
            } else if let time = pending, line.contains("lavfi.scene_score=") {
                if let token = line.split(separator: "=").last, let value = Double(token), (0...1).contains(value) {
                    scores[time] = max(scores[time] ?? 0, value)
                }
                pending = nil
            }
        }
        return parseShowinfoOutput(stderr, minSeparationMs: 1).map {
            SceneCutBoundary(timestampMs: $0, visualChangeScore: scores[$0])
        }
    }

    /// Parses FFmpeg `showinfo` stderr output (`pts_time:12.345`) into deduplicated sorted milliseconds.
    public static func parseShowinfoOutput(_ stderr: String, minSeparationMs: Int = 150) -> [Int] {
        guard !stderr.isEmpty else { return [] }
        let nsText = stderr as NSString
        guard let regex = try? NSRegularExpression(pattern: #"pts_time:([0-9]{1,7}(?:\.[0-9]{1,12})?)(?![0-9.eE])"#) else {
            return []
        }
        let matches = regex.matches(in: stderr, range: NSRange(location: 0, length: nsText.length))
        var rawMs: [Int] = []
        rawMs.reserveCapacity(matches.count)
        for match in matches where match.numberOfRanges >= 2 {
            let token = nsText.substring(with: match.range(at: 1))
            if let seconds = Double(token), seconds.isFinite, seconds >= 0, seconds < 1e7 {
                rawMs.append(Int((seconds * 1000.0).rounded()))
            }
        }
        rawMs.sort()

        var deduped: [Int] = []
        for ms in rawMs {
            if let last = deduped.last, ms - last < minSeparationMs {
                continue
            }
            deduped.append(ms)
        }
        return deduped
    }

    /// Deterministic file cache key combining canonical path, file size, mtime and effective threshold.
    public static func cacheFileURL(in cacheDirectory: URL, videoURL: URL, threshold: Double = defaultThreshold) -> URL {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let signature = "\(videoURL.standardizedFileURL.path)|\(size)|\(mtime)|\(thresholdArgument(threshold))"
        var hash: UInt64 = 14695981039346656037
        for byte in signature.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let hex = String(format: "%016llx", hash)
        return cacheDirectory.appendingPathComponent("scene_cuts_\(hex).json")
    }

    static func validCuts(_ cuts: [Int]) -> Bool {
        cuts.count <= 200_000 && cuts.allSatisfy { (0..<10_000_000_000).contains($0) }
            && zip(cuts, cuts.dropFirst()).allSatisfy { $0.0 < $0.1 }
    }

    public static func loadCachedSceneCuts(in cacheDirectory: URL, videoURL: URL, threshold: Double = defaultThreshold) -> [Int]? {
        loadCachedSceneBoundaries(in: cacheDirectory, videoURL: videoURL, threshold: threshold)?.map(\.timestampMs)
    }

    public static func loadCachedSceneBoundaries(
        in cacheDirectory: URL, videoURL: URL, threshold: Double = defaultThreshold
    ) -> [SceneCutBoundary]? {
        let fileURL = cacheFileURL(in: cacheDirectory, videoURL: videoURL, threshold: threshold)
        guard let data = try? SafeFiles.read(fileURL, limit: 4 * 1024 * 1024) else { return nil }
        if let cuts = try? JSONDecoder().decode([Int].self, from: data), validCuts(cuts) {
            return cuts.map { SceneCutBoundary(timestampMs: $0) }
        }
        guard let cuts = try? JSONDecoder().decode([SceneCutBoundary].self, from: data),
              validCuts(cuts.map(\.timestampMs)),
              cuts.allSatisfy({ (0...1).contains($0.visualChangeScore ?? 1) }) else { return nil }
        return cuts
    }

    public static func saveCachedSceneBoundaries(
        _ cuts: [SceneCutBoundary], in cacheDirectory: URL, videoURL: URL, threshold: Double = defaultThreshold
    ) {
        guard validCuts(cuts.map(\.timestampMs)) else { return }
        writeCache(cuts, in: cacheDirectory, videoURL: videoURL, threshold: threshold)
    }

    public static func saveCachedSceneCuts(_ cuts: [Int], in cacheDirectory: URL, videoURL: URL, threshold: Double = defaultThreshold) {
        guard validCuts(cuts) else { return }
        writeCache(cuts, in: cacheDirectory, videoURL: videoURL, threshold: threshold)
    }

    private static func writeCache<T: Encodable>(_ cuts: T, in cacheDirectory: URL, videoURL: URL, threshold: Double) {
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let fileURL = cacheFileURL(in: cacheDirectory, videoURL: videoURL, threshold: threshold)
        if let data = try? JSONEncoder().encode(cuts), data.count <= 4 * 1024 * 1024 {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Track Timing Scorer & Master Auto-Timing Engine

public enum TimingRecommendationEngine: Sendable {
    public static let flashCueThresholdMs = 600
    public static let highCPSThreshold = 25.0
    public static let overlapToleranceMs = 20
    public static let sceneSnapWindowMs = 150
    public static let sceneBleedOuterMs = 240
    public static let sceneAlignedInnerMs = 35
    public static let speechLeadInMs = 80
    public static let speechLeadOutMs = 200
    public static let defaultMinDisplayMs = 650

    /// Evaluates every loaded track on a 0–100 timing quality scale and picks the recommended track.
    public static func scoreTracks(
        _ tracks: [SubCompareTrack],
        speechIntervals: [SpeechInterval] = [],
        sceneCutMs: [Int] = []
    ) -> TimingRecommendationResult {
        guard !tracks.isEmpty else {
            return TimingRecommendationResult(scores: [], recommendedSlotIndex: 0)
        }

        let sortedSpeech = speechIntervals.sorted { $0.startMs < $1.startMs }
        let sortedCuts = sceneCutMs.sorted()

        let scores = tracks.map { track in
            scoreTrack(track, speechIntervals: sortedSpeech, sceneCutMs: sortedCuts)
        }.sorted { lhs, rhs in
            if lhs.totalScore != rhs.totalScore { return lhs.totalScore > rhs.totalScore }
            if lhs.overlapCount != rhs.overlapCount { return lhs.overlapCount < rhs.overlapCount }
            if lhs.flashCueCount != rhs.flashCueCount { return lhs.flashCueCount < rhs.flashCueCount }
            return lhs.slotIndex < rhs.slotIndex
        }

        let recommended = scores.first?.slotIndex ?? tracks[0].slotIndex
        return TimingRecommendationResult(scores: scores, recommendedSlotIndex: recommended)
    }

    /// Scores a single track across speech alignment, scene-cut snapping, and technical hygiene.
    public static func scoreTrack(
        _ track: SubCompareTrack,
        speechIntervals: [SpeechInterval] = [],
        sceneCutMs: [Int] = []
    ) -> TrackTimingScore {
        let cues = track.cues.filter { !$0.isVectorDrawing }
        guard !cues.isEmpty else {
            return TrackTimingScore(
                slotIndex: track.slotIndex,
                label: track.label,
                totalScore: 0,
                speechAlignmentScore: 0,
                hasSpeechReference: !speechIntervals.isEmpty,
                sceneSnapScore: 0,
                hasSceneCuts: !sceneCutMs.isEmpty,
                hygieneScore: 0,
                cueCount: 0,
                overlapCount: 0,
                flashCueCount: 0,
                highCPSCount: 0,
                shotBleedCount: 0,
                medianSpeechDeltaMs: nil,
                summary: "No cues in track."
            )
        }

        let adjusted: [(cue: SubCompareCue, startMs: Int, endMs: Int)] = cues.map { cue in
            let r = track.adjustedRange(for: cue)
            return (cue, r.startMs, r.endMs)
        }.sorted { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.endMs < rhs.endMs
        }

        // 1. Technical Hygiene (overlaps, flash cues < 600 ms, excessive CPS > 25, micro-gaps)
        var overlapCount = 0
        var flashCueCount = 0
        var highCPSCount = 0
        var awkwardTinyGapCount = 0

        for i in adjusted.indices {
            let item = adjusted[i]
            let durationMs = max(1, item.endMs - item.startMs)
            if durationMs < flashCueThresholdMs {
                flashCueCount += 1
            }
            let charCount = item.cue.text.replacingOccurrences(of: "\n", with: "").count
            let cps = Double(charCount) / (Double(durationMs) / 1000.0)
            if cps > highCPSThreshold && charCount >= 8 {
                highCPSCount += 1
            }

            if i + 1 < adjusted.count {
                let next = adjusted[i + 1]
                // Simultaneous top-sign + bottom-dialogue cues are intentionally overlapping in anime fansubs.
                if item.cue.isTopZone == next.cue.isTopZone {
                    if item.endMs > next.startMs + overlapToleranceMs {
                        overlapCount += 1
                    } else {
                        let gap = next.startMs - item.endMs
                        if gap > 0 && gap < 60 {
                            awkwardTinyGapCount += 1
                        }
                    }
                }
            }
        }

        let n = Double(adjusted.count)
        let overlapRate = Double(overlapCount) / n
        let flashRate = Double(flashCueCount) / n
        let cpsRate = Double(highCPSCount) / n
        let tinyGapRate = Double(awkwardTinyGapCount) / n

        let hygienePenalty = (overlapRate * 95.0) + (flashRate * 75.0) + (cpsRate * 35.0) + (tinyGapRate * 12.0)
        let hygieneScore = Int((max(0.0, min(100.0, 100.0 - hygienePenalty))).rounded())

        // 2. Speech / Original-CC Alignment
        let hasSpeech = !speechIntervals.isEmpty
        var speechScore = 75
        var medianDelta: Int? = nil
        var matchedSpeechCount = 0

        if hasSpeech {
            var boundaryDeltas: [Int] = []
            for item in adjusted {
                if let match = nearestSpeechInterval(startMs: item.startMs, endMs: item.endMs, in: speechIntervals) {
                    matchedSpeechCount += 1
                    let startDelta = abs(item.startMs - match.startMs)
                    let endDelta = abs(item.endMs - match.endMs)
                    boundaryDeltas.append((startDelta + endDelta) / 2)
                }
            }
            if !boundaryDeltas.isEmpty {
                boundaryDeltas.sort()
                let median = boundaryDeltas[boundaryDeltas.count / 2]
                medianDelta = median
                let coverage = Double(matchedSpeechCount) / n
                // 0..120 ms median error -> ~100 pts; 500 ms -> ~55 pts; 1200+ ms -> 10 pts
                let accuracyPart = max(0.0, min(100.0, 100.0 - Double(max(0, median - 90)) * 0.11))
                let coverageFactor = 0.55 + (0.45 * min(1.0, coverage))
                speechScore = Int((accuracyPart * coverageFactor).rounded())
            } else {
                speechScore = 25
            }
        }

        // 3. Scene-Change Snapping (penalize cues bleeding across a cut by 36..240 ms)
        let hasSceneCuts = !sceneCutMs.isEmpty
        var sceneSnapScore = 80
        var shotBleedCount = 0
        var nearCutBoundaryCount = 0
        var snappedBoundaryCount = 0

        if hasSceneCuts {
            for item in adjusted {
                for boundary in [item.startMs, item.endMs] {
                    if let cut = nearestCut(to: boundary, in: sceneCutMs, maxDistance: sceneBleedOuterMs) {
                        nearCutBoundaryCount += 1
                        let dist = abs(boundary - cut)
                        if dist <= sceneAlignedInnerMs {
                            snappedBoundaryCount += 1
                        } else {
                            shotBleedCount += 1
                        }
                    }
                }
            }
            if nearCutBoundaryCount > 0 {
                let snapRatio = Double(snappedBoundaryCount) / Double(nearCutBoundaryCount)
                let bleedPenalty = Double(shotBleedCount) / max(1.0, Double(nearCutBoundaryCount))
                sceneSnapScore = Int(max(10.0, min(100.0, (snapRatio * 100.0) + ((1.0 - bleedPenalty) * 20.0) - 10.0)).rounded())
            } else {
                sceneSnapScore = 85
            }
        }

        // Weighted total score adapting cleanly to available reference signals
        let totalFloat: Double
        if hasSpeech && hasSceneCuts {
            totalFloat = (Double(speechScore) * 0.45) + (Double(sceneSnapScore) * 0.25) + (Double(hygieneScore) * 0.30)
        } else if hasSpeech {
            totalFloat = (Double(speechScore) * 0.55) + (Double(hygieneScore) * 0.45)
        } else if hasSceneCuts {
            totalFloat = (Double(sceneSnapScore) * 0.40) + (Double(hygieneScore) * 0.60)
        } else {
            totalFloat = Double(hygieneScore)
        }
        let totalScore = Int(max(0.0, min(100.0, totalFloat.rounded())))

        var summaryParts: [String] = [
            "Score \(totalScore)/100",
            "\(overlapCount) overlap\(overlapCount == 1 ? "" : "s")",
            "\(flashCueCount) flash cue\(flashCueCount == 1 ? "" : "s")",
        ]
        if highCPSCount > 0 {
            summaryParts.append("\(highCPSCount) fast (>25 CPS)")
        }
        if let medianDelta {
            summaryParts.append("speech ±\(medianDelta) ms median")
        }
        if hasSceneCuts {
            summaryParts.append(shotBleedCount == 0 ? "clean shot cuts" : "\(shotBleedCount) shot bleed\(shotBleedCount == 1 ? "" : "s")")
        }

        return TrackTimingScore(
            slotIndex: track.slotIndex,
            label: track.label,
            totalScore: totalScore,
            speechAlignmentScore: speechScore,
            hasSpeechReference: hasSpeech,
            sceneSnapScore: sceneSnapScore,
            hasSceneCuts: hasSceneCuts,
            hygieneScore: hygieneScore,
            cueCount: adjusted.count,
            overlapCount: overlapCount,
            flashCueCount: flashCueCount,
            highCPSCount: highCPSCount,
            shotBleedCount: shotBleedCount,
            medianSpeechDeltaMs: medianDelta,
            summary: summaryParts.joined(separator: " · ")
        )
    }

    /// Applies the chosen Master Timing Mode across all comparison rows cleanly.
    public static func applyTimingMode(
        _ mode: SubCompareMasterTimingMode,
        pinnedSlot: Int? = nil,
        rows: [SubCompareRow],
        tracks: [SubCompareTrack],
        recommendedSlot: Int,
        speechIntervals: [SpeechInterval] = [],
        sceneCutMs: [Int] = [],
        minDisplayMs: Int = defaultMinDisplayMs,
        preserveManualOverrides: Bool = true,
        onLocked: (UUID) -> Void = { _ in }
    ) -> [SubCompareRow] {
        guard !rows.isEmpty else { return [] }
        let sortedSpeech = speechIntervals.sorted { $0.startMs < $1.startMs }
        let sortedCuts = sceneCutMs.sorted()

        var scoreOrder: [Int]
        if !tracks.isEmpty {
            scoreOrder = scoreTracks(tracks, speechIntervals: sortedSpeech, sceneCutMs: sortedCuts)
                .scores.map(\.slotIndex)
        } else {
            scoreOrder = [recommendedSlot, 0, 1, 2, 3]
        }
        var ranked = Set<Int>()
        scoreOrder = scoreOrder.filter { ranked.insert($0).inserted }

        var updated = rows

        func protect(_ index: Int, _ candidate: inout SubCompareRow) {
            let original = rows[index]
            if !original.cueLocks.permits(start: original.masterStartMs != candidate.masterStartMs,
                                          end: original.masterEndMs != candidate.masterEndMs) {
                candidate = original
                onLocked(original.id)
            }
        }

        switch mode {
        case .recommendedTrack:
            let preferredSlot = pinnedSlot ?? recommendedSlot
            for i in updated.indices {
                if preserveManualOverrides && updated[i].timingSource == .manual { continue }
                defer { protect(i, &updated[i]) }
                if let cell = updated[i].cells[preferredSlot] {
                    updated[i].masterStartMs = cell.startMs
                    updated[i].masterEndMs = cell.endMs
                    updated[i].timingSource = .track(preferredSlot)
                } else if let fallback = bestAvailableCell(in: updated[i], preferredOrder: scoreOrder) {
                    updated[i].masterStartMs = fallback.startMs
                    updated[i].masterEndMs = fallback.endMs
                    updated[i].timingSource = .track(fallback.slotIndex)
                }
            }

        case .bestPerLine:
            for i in updated.indices {
                if preserveManualOverrides && updated[i].timingSource == .manual { continue }
                defer { protect(i, &updated[i]) }
                let prevEnd = i > 0 ? updated[i - 1].masterEndMs : nil
                let nextStart = i + 1 < updated.count ? earliestStart(in: updated[i + 1]) : nil
                if let bestCell = bestCellForRow(
                    updated[i],
                    speechIntervals: sortedSpeech,
                    sceneCutMs: sortedCuts,
                    prevEndMs: prevEnd,
                    nextStartMs: nextStart,
                    tieBreakOrder: scoreOrder
                ) {
                    updated[i].masterStartMs = bestCell.startMs
                    updated[i].masterEndMs = bestCell.endMs
                    updated[i].timingSource = .track(bestCell.slotIndex)
                }
            }

        case .autoTiming:
            for i in updated.indices {
                if preserveManualOverrides && updated[i].timingSource == .manual { continue }
                defer { protect(i, &updated[i]) }
                let prevEnd = i > 0 ? updated[i - 1].masterEndMs : nil
                let nextStart = i + 1 < updated.count ? earliestStart(in: updated[i + 1]) : nil
                let baseCell = bestCellForRow(
                    updated[i],
                    speechIntervals: sortedSpeech,
                    sceneCutMs: sortedCuts,
                    prevEndMs: prevEnd,
                    nextStartMs: nextStart,
                    tieBreakOrder: scoreOrder
                )
                let baseStart = baseCell?.startMs ?? updated[i].masterStartMs
                let baseEnd = baseCell?.endMs ?? updated[i].masterEndMs
                let refined = autoTimeSingleCue(
                    startMs: baseStart,
                    endMs: baseEnd,
                    speechIntervals: sortedSpeech,
                    sceneCutMs: sortedCuts,
                    minDisplayMs: minDisplayMs
                )
                updated[i].masterStartMs = refined.startMs
                updated[i].masterEndMs = refined.endMs
                updated[i].timingSource = .autoTimed
            }

            // Forward non-overlap pass on standard dialogue rows (leaving simultaneous top signs untouched)
            resolveDialogueOverlaps(in: &updated, preserveManualOverrides: preserveManualOverrides, onLocked: onLocked)
        }

        return updated
    }

    /// Applies an explicit per-row timing override (`T1`–`T4`, `Auto`, or custom `startMs`/`endMs`).
    public static func applyRowTimingOverride(
        row: SubCompareRow,
        source: SubCompareRowTimingSource,
        customStartMs: Int? = nil,
        customEndMs: Int? = nil,
        speechIntervals: [SpeechInterval] = [],
        sceneCutMs: [Int] = [],
        minDisplayMs: Int = defaultMinDisplayMs,
        onLocked: () -> Void = {}
    ) -> SubCompareRow {
        var copy = row
        switch source {
        case .track(let slot):
            if let cell = row.cells[slot] {
                copy.masterStartMs = cell.startMs
                copy.masterEndMs = cell.endMs
                copy.timingSource = .track(slot)
            }
        case .autoTimed:
            let refined = autoTimeSingleCue(
                startMs: row.masterStartMs,
                endMs: row.masterEndMs,
                speechIntervals: speechIntervals.sorted { $0.startMs < $1.startMs },
                sceneCutMs: sceneCutMs.sorted(),
                minDisplayMs: minDisplayMs
            )
            copy.masterStartMs = refined.startMs
            copy.masterEndMs = refined.endMs
            copy.timingSource = .autoTimed
        case .manual:
            let start = max(0, customStartMs ?? row.masterStartMs)
            let end = max(start + 100, customEndMs ?? row.masterEndMs)
            copy.masterStartMs = start
            copy.masterEndMs = end
            copy.timingSource = .manual
        }
        guard row.cueLocks.permits(start: row.masterStartMs != copy.masterStartMs,
                                   end: row.masterEndMs != copy.masterEndMs) else {
            onLocked()
            return row
        }
        return copy
    }

    /// Nudges a single row's start and/or end timing by `±deltaMs` and marks it `.manual`.
    public static func nudgeRowTiming(
        row: SubCompareRow,
        deltaStartMs: Int,
        deltaEndMs: Int
    ) -> SubCompareRow {
        let newStart = max(0, row.masterStartMs + deltaStartMs)
        let newEnd = max(newStart + 100, row.masterEndMs + deltaEndMs)
        return applyRowTimingOverride(
            row: row,
            source: .manual,
            customStartMs: newStart,
            customEndMs: newEnd
        )
    }

    // MARK: - Refinement Primitives

    /// Refines a single cue range against speech onset/offset (`-80 ms` / `+200 ms`), `±150 ms` scene cuts,
    /// and minimum display duration (`minDisplayMs`).
    public static func autoTimeSingleCue(
        startMs: Int,
        endMs: Int,
        speechIntervals: [SpeechInterval],
        sceneCutMs: [Int],
        minDisplayMs: Int = defaultMinDisplayMs
    ) -> (startMs: Int, endMs: Int) {
        var s = max(0, startMs)
        var e = max(s + 100, endMs)

        // 1. Align to nearest overlapping speech interval when one clearly corresponds to this cue
        if let speech = nearestSpeechInterval(startMs: s, endMs: e, in: speechIntervals) {
            let cueDuration = max(1, e - s)
            let speechDuration = max(1, speech.endMs - speech.startMs)
            // Guard against a giant merged speech block swallowing a short single cue
            if speechDuration <= max(cueDuration * 2, cueDuration + 2_500) {
                s = max(0, speech.startMs - speechLeadInMs)
                e = max(s + 100, speech.endMs + speechLeadOutMs)
            }
        }

        // 2. Snap start & end to video scene cuts within ±150 ms
        if let startCut = nearestCut(to: s, in: sceneCutMs, maxDistance: sceneSnapWindowMs) {
            s = max(0, startCut)
        }
        if let endCut = nearestCut(to: e, in: sceneCutMs, maxDistance: sceneSnapWindowMs), endCut > s + 200 {
            e = endCut
        }

        // 3. Enforce minimum readable duration
        if e - s < minDisplayMs {
            e = s + minDisplayMs
            // Re-snap extended end if it now lands within ±150 ms of a scene cut
            if let endCut = nearestCut(to: e, in: sceneCutMs, maxDistance: sceneSnapWindowMs),
               endCut >= s + minDisplayMs
            {
                e = endCut
            }
        }

        return (s, max(s + 100, e))
    }

    private static func resolveDialogueOverlaps(
        in rows: inout [SubCompareRow],
        preserveManualOverrides: Bool,
        onLocked: (UUID) -> Void
    ) {
        var lastDialogueIndex: Int? = nil
        for i in rows.indices {
            guard !rows[i].masterIsTopZone else { continue }
            if let prevIdx = lastDialogueIndex {
                if rows[prevIdx].masterEndMs > rows[i].masterStartMs {
                    let previous = rows[prevIdx]
                    let current = rows[i]
                    let prevCanEdit = !(preserveManualOverrides && rows[prevIdx].timingSource == .manual)
                    let currCanEdit = !(preserveManualOverrides && rows[i].timingSource == .manual)
                    if prevCanEdit && rows[i].masterStartMs > rows[prevIdx].masterStartMs + 200 {
                        rows[prevIdx].masterEndMs = rows[i].masterStartMs
                    } else if currCanEdit {
                        rows[i].masterStartMs = rows[prevIdx].masterEndMs
                        rows[i].masterEndMs = max(rows[i].masterStartMs + 250, rows[i].masterEndMs)
                    } else if prevCanEdit {
                        rows[prevIdx].masterEndMs = max(rows[prevIdx].masterStartMs + 100, rows[i].masterStartMs)
                    }
                    for (index, original) in [(prevIdx, previous), (i, current)] {
                        if !original.cueLocks.permits(start: original.masterStartMs != rows[index].masterStartMs,
                                                     end: original.masterEndMs != rows[index].masterEndMs) {
                            rows[index] = original
                            onLocked(original.id)
                        }
                    }
                }
            }
            lastDialogueIndex = i
        }
    }

    private static func bestCellForRow(
        _ row: SubCompareRow,
        speechIntervals: [SpeechInterval],
        sceneCutMs: [Int],
        prevEndMs: Int?,
        nextStartMs: Int?,
        tieBreakOrder: [Int]
    ) -> SubCompareTrackCell? {
        let cells = row.cells.values
        guard !cells.isEmpty else { return nil }
        if cells.count == 1 { return cells.first }

        let rankBySlot = Dictionary(tieBreakOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })

        var bestCell: SubCompareTrackCell?
        var bestScore = -Double.infinity

        for cell in cells {
            var score = 100.0
            let duration = max(1, cell.endMs - cell.startMs)
            if duration < flashCueThresholdMs {
                score -= 28.0
            }
            let chars = cell.text.replacingOccurrences(of: "\n", with: "").count
            let cps = Double(chars) / (Double(duration) / 1000.0)
            if cps > highCPSThreshold && chars >= 8 {
                score -= 12.0
            }
            if let prevEndMs, !cell.isTopZone, cell.startMs < prevEndMs - overlapToleranceMs {
                score -= 30.0
            }
            if let nextStartMs, !cell.isTopZone, cell.endMs > nextStartMs + overlapToleranceMs {
                score -= 22.0
            }
            if let speech = nearestSpeechInterval(startMs: cell.startMs, endMs: cell.endMs, in: speechIntervals) {
                let avgErr = Double(abs(cell.startMs - speech.startMs) + abs(cell.endMs - speech.endMs)) / 2.0
                score -= min(45.0, avgErr * 0.04)
            }
            if !sceneCutMs.isEmpty {
                for boundary in [cell.startMs, cell.endMs] {
                    if let cut = nearestCut(to: boundary, in: sceneCutMs, maxDistance: sceneBleedOuterMs) {
                        let dist = abs(boundary - cut)
                        if dist <= sceneAlignedInnerMs {
                            score += 6.0
                        } else {
                            score -= 10.0
                        }
                    }
                }
            }

            // Tiny tie-breaker favoring higher-scoring overall track
            let rank = rankBySlot[cell.slotIndex] ?? 99
            score -= Double(rank) * 0.01

            if score > bestScore {
                bestScore = score
                bestCell = cell
            }
        }
        return bestCell
    }

    private static func bestAvailableCell(
        in row: SubCompareRow,
        preferredOrder: [Int]
    ) -> SubCompareTrackCell? {
        for slot in preferredOrder {
            if let cell = row.cells[slot] { return cell }
        }
        return row.cells.values.sorted { $0.slotIndex < $1.slotIndex }.first
    }

    private static func earliestStart(in row: SubCompareRow) -> Int? {
        row.cells.values.map(\.startMs).min()
    }

    /// Finds the speech interval with strongest temporal overlap (or nearest within `±650 ms`).
    private static func nearestSpeechInterval(
        startMs: Int,
        endMs: Int,
        in speechIntervals: [SpeechInterval]
    ) -> SpeechInterval? {
        guard !speechIntervals.isEmpty else { return nil }
        let cueMid = (startMs + endMs) / 2
        var best: SpeechInterval?
        var bestMetric = -Double.infinity

        // Binary search to first interval whose endMs >= startMs - 700
        var lo = 0
        var hi = speechIntervals.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if speechIntervals[mid].endMs < startMs - 700 {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        var idx = max(0, lo - 1)
        while idx < speechIntervals.count {
            let interval = speechIntervals[idx]
            if interval.startMs > endMs + 700 { break }
            let overlap = max(0, min(endMs, interval.endMs) - max(startMs, interval.startMs))
            let intervalMid = (interval.startMs + interval.endMs) / 2
            let midDist = abs(cueMid - intervalMid)
            if overlap > 0 || midDist <= 650 {
                let metric = Double(overlap) * 2.0 - Double(midDist)
                if metric > bestMetric {
                    bestMetric = metric
                    best = interval
                }
            }
            idx += 1
        }
        return best
    }

    /// Binary searches `sortedCuts` for the closest timestamp within `maxDistance` ms.
    private static func nearestCut(to ms: Int, in sortedCuts: [Int], maxDistance: Int) -> Int? {
        guard !sortedCuts.isEmpty else { return nil }
        var lo = 0
        var hi = sortedCuts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sortedCuts[mid] < ms {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        var bestCut: Int?
        var bestDist = maxDistance + 1
        for candidateIdx in [lo - 1, lo] where candidateIdx >= 0 && candidateIdx < sortedCuts.count {
            let cut = sortedCuts[candidateIdx]
            let dist = abs(cut - ms)
            if dist <= maxDistance && dist < bestDist {
                bestDist = dist
                bestCut = cut
            }
        }
        return bestCut
    }
}

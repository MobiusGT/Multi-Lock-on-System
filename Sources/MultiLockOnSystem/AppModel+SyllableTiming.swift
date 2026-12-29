import Foundation
import MultiLockOnSystemKit
import SwiftUI
import Synchronization

// MARK: - 19d Auto-Time Syllables

/// A line whose syllables the aligner looks for, in Sub Review or on the Karaoke page.
nonisolated struct SyllableRequest: Sendable {
    enum Target: Hashable, Sendable {
        case cue(UUID)
        case line(Int)
    }

    let target: Target
    let text: String
    let syllables: [String]
    let startMs: Int
    let endMs: Int
    var hasCue = true
    var wordGroups: [[Int]] = []
    /// 22e (S-197): who sings it, in a song with more than one voice.
    var lane: String? = nil

    static func songLine(
        _ line: KaraokeLine, row: KaraokeCueBlock.Row?, bounds: ClosedRange<Int>? = nil
    ) -> Self {
        let words = AppModel.sungSyllableIndices(of: line).map { index in
            line.syllables[index].alignmentText
        }
        return Self(
            target: .line(line.index), text: line.text, syllables: words,
            startMs: bounds?.lowerBound ?? row?.startMs ?? line.startMs,
            endMs: bounds?.upperBound ?? row?.endMs ?? line.endMs, hasCue: row != nil,
            wordGroups: KaraokeTimingReviewEngine.wordGroups(for: line), lane: line.vocalLane
        )
    }
}

/// When each syllable of a line is sung, from the start of the line.
nonisolated struct SyllableTiming: Equatable, Sendable {
    let leadCs: Int
    let durations: [Int]
    /// 21q: Derived non-overlapping line bounds (in episode/clip ms) from whole-song alignment.
    var lineStartMs: Int? = nil
    var lineEndMs: Int? = nil
}

private nonisolated final class SyllableResults: Sendable {
    let batch = Mutex(SyllableBatch())
}

nonisolated struct SyllableBatch: Sendable {
    var found: [SyllableRequest.Target: SyllableTiming] = [:]
    var rejected: [SyllableRequest.Target: String] = [:]
    var diagnostics: [SyllableRequest.Target: KaraokeLineAlignmentDiagnostic] = [:]
    var warnings: [String] = []
    var failure: String?
    var interruption: String?

    mutating func record(
        _ result: WorkerAlignKaraokeSyllablesResult,
        for request: SyllableRequest,
        line: WorkerKaraokeAlignmentLine,
        offsetMs: Int = 0,
        wholeSong: Bool = false,
        detectHeldNotes: Bool = false
    ) {
        guard found[request.target] == nil, rejected[request.target] == nil else { return }
        do {
            if let error = result.error { throw KaraokeSyllableAlignmentError.unusable(error) }
            let useDerivedBounds = wholeSong && !request.hasCue
                && result.startMs != nil && result.endMs != nil
                && (result.endMs ?? 0) > (result.startMs ?? 0)
            let evalStartMs = useDerivedBounds ? (result.startMs ?? line.startMs) : line.startMs
            let evalEndMs = useDerivedBounds ? (result.endMs ?? line.endMs) : line.endMs
            let timing = try result.timing(of: line.syllables.count, startMs: evalStartMs, endMs: evalEndMs)
            if let reason = KaraokeAlignmentQualityPolicy.rejectionReason(for: result, durations: timing.durations) {
                throw KaraokeSyllableAlignmentError.weakAlignment(reason)
            }
            // 22e: an end that the aligner heard is not filled up to the end of the cue.
            let durations = detectHeldNotes || result.refinedByKugiri == true ? timing.durations : KaraokeSyllableTiming.holdingLastNote(
                timing.durations, leadCs: timing.leadCs, lastEndSeconds: result.syllables.last?.endSeconds ?? 0,
                startMs: evalStartMs, endMs: evalEndMs, hasCue: request.hasCue
            )
            let diagnostic = KaraokeTimingReviewEngine.evaluateAlignment(
                result: result, durations: durations, wordGroups: request.wordGroups
            )
            if diagnostic.isSuspect {
                diagnostics[request.target] = diagnostic
            }
            found[request.target] = SyllableTiming(
                leadCs: timing.leadCs,
                durations: durations,
                lineStartMs: useDerivedBounds ? evalStartMs + offsetMs : nil,
                lineEndMs: useDerivedBounds ? evalEndMs + offsetMs : nil
            )
            for warning in result.warnings ?? [] where !warnings.contains(warning) { warnings.append(warning) }
        } catch {
            // A short line with even one collapsed span can fail the 80% quality gate.
            // Retain actionable evidence without accepting the rejected timing.
            if result.error == nil, result.syllables.count == request.syllables.count {
                let evidence = KaraokeTimingReviewEngine.evaluateAlignment(
                    result: result, durations: result.syllables.map { $0.endCs - $0.startCs },
                    wordGroups: request.wordGroups
                )
                if evidence.isSuspect { diagnostics[request.target] = evidence }
            }
            rejected[request.target] = error.localizedDescription
        }
    }
}

/// The sound that the aligner reads: the WAV of Stage 1.5, or a short WAV of the line that goes away again.
nonisolated struct SyllableSound: Sendable {
    let url: URL
    /// Where the file starts in the episode.
    let offsetMs: Int
    let isTemporary: Bool

    @concurrent
    static func make(for request: SyllableRequest, from source: AudioPCMSource) async throws -> SyllableSound {
        if source.prefersCachedWAV, let wav = source.cachedWavURL { return SyllableSound(url: wav, offsetMs: 0, isTemporary: false) }
        guard let video = source.videoURL, FileManager.default.fileExists(atPath: video.path) else {
            throw KaraokeSyllableAlignmentError.unusable("The video of this episode is not available. Relink it in Capture & Queue.")
        }
        guard let ffmpeg = source.ffmpegPath, !ffmpeg.isEmpty else {
            throw KaraokeSyllableAlignmentError.unusable("Install FFmpeg in Settings > Dependencies to read the sound of the video.")
        }
        let data = await AudioClipPlayerService.snippet(
            ffmpegPath: ffmpeg, videoPath: video.path, audioTrackIndex: source.audioTrackIndex, startMs: request.startMs, endMs: request.endMs
        )
        try Task.checkCancellation()
        guard let data else { throw KaraokeSyllableAlignmentError.unusable("The sound of this line could not be read.") }
        let url = FileManager.default.temporaryDirectory.appending(path: "mls-syllables-\(UUID().uuidString).wav")
        try data.write(to: url, options: .atomic)
        return SyllableSound(url: url, offsetMs: request.startMs, isTemporary: true)
    }

    func remove() { if isTemporary { try? FileManager.default.removeItem(at: url) } }
}

extension AppModel {
    /// The sound of an episode: the WAV of Stage 1.5 when it matches the current source video & track, or its video.
    func episodeSound(of jobUID: UUID) async -> AudioPCMSource {
        let job = fetchJob(uid: jobUID)
        let wav = stageCache.stage15AudioURL(for: jobUID, prepareForWrite: false)
        let sourcePath = job?.sourcePath ?? ""
        let trackIndex = job?.selectedAudioTrackIndex ?? 0
        let isValid = await BackgroundIO.run {
            if sourcePath.isEmpty {
                return AudioTrackExtractor.isValidWaveFile(at: wav)
            }
            return AudioTrackExtractor.matchesSource(wav, videoPath: sourcePath, track: trackIndex)
        }
        return AudioPCMSource(
            cachedWavURL: isValid ? wav : nil,
            videoURL: sourcePath.isEmpty ? nil : URL(fileURLWithPath: sourcePath),
            audioTrackIndex: trackIndex,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath
        )
    }

    /// Checks whether the selected Karaoke Pipeline models and worker audio runtime are installed on disk.
    func karaokePipelineReadiness(requiresFFmpeg: Bool = true, pipeline: KaraokePipelineConfiguration? = nil) -> KaraokePipelineReadiness {
        (pipeline ?? karaokePipeline).readiness(
            statuses: modelCache.statuses,
            downloadingModelID: modelCache.downloadingModelID,
            hasWorkerVenv: workerSync.hasVirtualEnvironment,
            installedExtras: workerSync.installedExtras,
            hasFFmpeg: requiresFFmpeg ? (dependencies.probes[.ffmpeg]?.isInstalled == true) : true
        )
    }

    /// Finds when each syllable of the lines is sung and adds the karaoke tags, all in one `⌘Z` step. The model runs on this Mac.
    /// Lines with locked timing stay as they are.
    func autoTimeSyllables(of lines: Set<UUID>, launchOverride: WorkerLaunchConfiguration? = nil, undoManager: UndoManager? = nil) {
        retrySyllables(
            of: lines,
            override: .init(),
            actionName: "Auto-Time Syllables",
            launchOverride: launchOverride,
            enforceReadiness: nil,
            undoManager: undoManager
        )
    }

    /// 21q (S-181): Re-aligns one or more Sub Review cues via the `21p` single-load per-line path with an optional
    /// one-off aligner or vocal-isolation override that NEVER mutates saved global `karaokePipeline` settings.
    func retrySyllables(
        of lines: Set<UUID>,
        override: KaraokeTimingRetryOverride = .init(),
        actionName: String? = nil,
        launchOverride: WorkerLaunchConfiguration? = nil,
        enforceReadiness: Bool? = nil,
        undoManager: UndoManager? = nil
    ) {
        guard subReviewTools.activity == nil, flushPendingCueEdits() else { return }
        let cues = lines.compactMap { fetchCue(uid: $0) }.sorted { $0.startMs < $1.startMs }, pipeline = karaokePipeline
        let open = cues.filter { !$0.cueLocks.isTimingLocked }, locked = cues.count - open.count
        let requests = open.filter { !$0.isNoise && !$0.isDualSpeaker }.compactMap { cue -> SyllableRequest? in
            let syllables = KaraokeSyllabifier.split(cue.editedText, splitsMorae: pipeline.splitsMorae)
            guard !syllables.isEmpty, cue.endMs > cue.startMs else { return nil }
            return SyllableRequest(
                target: .cue(cue.uid), text: cue.editedText, syllables: syllables,
                startMs: cue.startMs, endMs: cue.endMs,
                wordGroups: KaraokeTimingReviewEngine.wordGroups(forRawSyllables: syllables)
            )
        }
        // 21v (S-187): a tap or a divider edit can leave the text and the times of the line as they were.
        let before = Dictionary(uniqueKeysWithValues: open.map { ($0.uid, $0.karaoke.map(KaraokeTimes.init)) })
        let nothing = open.count - requests.count
        guard let jobUID = cues.first?.jobUID, !requests.isEmpty else {
            lastBatchSkippedLockedCount = locked
            return reportTool(CueToolResult(skippedLocked: locked, leftAlone: nothing).message("timed", nothing: "No line to time"), on: lines)
        }
        let resolvedAction = actionName ?? override.actionName(isBatch: requests.count > 1)
        let language = fetchJob(uid: jobUID).flatMap { resolvedPreset(for: $0)?.sourceLanguage }
        timeSyllables(
            requests, language: language, episode: jobUID, retryOverride: override,
            wholeSong: false, wholeSongSpan: nil,
            launchOverride: launchOverride, enforceReadiness: enforceReadiness, reportToKaraokePage: false
        ) { [weak self] in
            // 19k: a look that follows the sound is there with the times, in the same step.
            if let self, newKaraokeLook.style.animation.needsSound { await readKaraokeSound(for: lines) }
            return await self?.episodeSound(of: jobUID)
        } then: { [weak self, weak undoManager] found, rejected, diagnostics, fallbackWarnings in
            guard let self else { return }
            let asked = Dictionary(uniqueKeysWithValues: requests.map { ($0.target, $0) })
            let (tag, style) = newKaraokeLook
            let uids = Set(found.keys.compactMap { if case .cue(let uid) = $0 { uid } else { nil } })
            var timed: Set<UUID> = []
            let changed = changeCues(uids, name: resolvedAction, respectsTextLock: false, undoManager: undoManager) { cue in
                // Someone may have edited or locked the line since then.
                guard let request = asked[.cue(cue.uid)], let timing = found[.cue(cue.uid)], !cue.cueLocks.isTimingLocked,
                      cue.editedText == request.text, cue.startMs == request.startMs, cue.endMs == request.endMs,
                      let original = before[cue.uid], cue.karaoke.map(KaraokeTimes.init) == original
                else { return }
                timed.insert(cue.uid)
                cue.karaoke = CueKaraoke(
                    leadCs: timing.leadCs, syllables: zip(request.syllables, timing.durations).map { .init(text: $0, durationCs: $1) },
                    tagStyle: cue.karaoke?.tagStyle ?? tag, style: cue.karaoke?.style ?? style
                ).following(cue.karaoke?.sound ?? knownKaraokeSound(of: cue))
            }.changed
            // Record transient line-level suspect flags for Sub Review (clean alignment clears previous flags).
            var cueUpdates: [UUID: KaraokeLineAlignmentDiagnostic?] = [:]
            for request in requests {
                guard case .cue(let uid) = request.target else { continue }
                if found[request.target] != nil {
                    guard timed.contains(uid) else { continue }
                    cueUpdates[uid] = diagnostics[request.target]
                } else if let reason = rejected[request.target] {
                    let hadTiming = fetchCue(uid: uid)?.karaoke != nil
                    cueUpdates[uid] = KaraokeTimingReviewEngine.failedDiagnostic(
                        reason: reason, keptEarlierTiming: hadTiming, evidence: diagnostics[request.target]
                    )
                }
            }
            karaokeTimingReview.updateCueDiagnostics(cueUpdates)

            lastBatchSkippedLockedCount = locked
            let result = CueToolResult(changed: changed, skippedLocked: locked, leftAlone: open.count - changed)
            let kept = rejected.keys.count { target in
                if case .cue(let id) = target { return fetchCue(uid: id)?.karaoke != nil }
                return false
            }
            let warning = kept > 0 ? "Kept earlier timing for \(kept) \(kept == 1 ? "line" : "lines")." : rejected.values.first
            let messages = fallbackWarnings + [warning].compactMap { $0 }
            let suffix = messages.isEmpty ? "" : " (\(messages.joined(separator: " ")))"
            reportTool(result.message("timed", nothing: "Nothing timed") + suffix, on: lines)
        }
    }

    /// Indices of sung (`moraCount > 0`) syllables sent to the forced aligner, skipping spaces and punctuation.
    nonisolated static func sungSyllableIndices(of line: KaraokeLine) -> [Int] {
        let sung = line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }
        return sung.isEmpty ? Array(line.syllables.indices) : sung
    }

    /// Applies aligned syllable durations to a `KaraokeLine`. Linked lines keep their exact `startMs`/`endMs`
    /// and store leading silence in `leadCs` (with tail silence left at the end); unlinked lines move to the
    /// aligned vocal span (or whole-song derived bounds when present).
    nonisolated static func applySyllableTiming(_ timing: SyllableTiming, to line: inout KaraokeLine, preserveBounds: Bool) {
        let sungIndices = sungSyllableIndices(of: line)
        guard timing.durations.count == sungIndices.count else { return }
        for k in line.syllables.indices { line.syllables[k].durationCs = 0 }
        for (offset, syllableIndex) in sungIndices.enumerated() {
            line.syllables[syllableIndex].durationCs = timing.durations[offset]
        }
        if preserveBounds {
            line.leadCs = timing.leadCs > 0 ? timing.leadCs : nil
        } else if let derivedStart = timing.lineStartMs, let derivedEnd = timing.lineEndMs, derivedEnd > derivedStart {
            line.startMs = derivedStart + timing.leadCs * 10
            line.endMs = max(line.startMs + 10, min(derivedEnd, line.startMs + timing.durations.reduce(0, +) * 10))
            line.leadCs = nil
        } else {
            line.startMs += timing.leadCs * 10
            line.endMs = max(line.startMs + 10, line.startMs + timing.durations.reduce(0, +) * 10)
            line.leadCs = nil
        }
        line.timingSource = .aligned
    }

    /// Taps and divider edits in older documents kept the original source, even on an estimate.
    /// An untouched estimate divides the line by mora count, apart from centisecond rounding.
    nonisolated static func hasEarlierTiming(_ line: KaraokeLine) -> Bool {
        ForeignReferenceGuideEngine.hasEarlierTiming(line)
    }

    nonisolated static func rejectedTiming(
        _ line: inout KaraokeLine, previous: KaraokeLine?, reason: String
    ) -> String {
        let label = "Line \(line.index + 1) (“\(line.text)”)"
        if let previous, hasEarlierTiming(previous) {
            let used = previous.syllables.reduce(previous.effectiveLeadCs) { $0 + $1.durationCs }
            let room = KaraokeEngine.centiseconds(line.endMs) - KaraokeEngine.centiseconds(line.startMs)
            if (line.startMs == previous.startMs && line.endMs == previous.endMs) || used <= room {
                line.syllables = previous.syllables
                line.leadCs = previous.leadCs
                line.timingSource = previous.timingSource
                return "\(label) kept its earlier timing. \(reason)"
            }
        }
        line.leadCs = nil
        line.syllables = KaraokeEngine.evenlySpacedSyllables(for: line)
        line.timingSource = .estimated
        return "\(label) uses estimated timing. \(reason)"
    }

    func timingLocked(_ row: KaraokeCueBlock.Row?) -> Bool {
        row?.cues.contains { fetchCue(uid: $0)?.cueLocks.isTimingLocked == true } == true
    }

    func songLanguage(_ episode: UUID?) -> String? {
        episode.flatMap { fetchJob(uid: $0) }.flatMap { resolvedPreset(for: $0)?.sourceLanguage }
    }

    /// Aligns every line on the Karaoke page. Linked lines keep their cue's exact start and end (moving only
    /// syllables inside them via `leadCs` and trailing silence); unlinked pasted songs using MMS run one global
    /// whole-song CTC pass across the song span (falling back to full clip bounds if unset).
    func autoTimeKaraokeLines(
        fromLineIndex: Int? = nil,
        fromPlayheadMs: Int? = nil,
        launchOverride: WorkerLaunchConfiguration? = nil,
        enforceReadiness: Bool? = nil,
        undoManager: UndoManager? = nil
    ) {
        guard subReviewTools.activity == nil, !karaokeIsAligning else { return }
        synchronizeKaraokeCues()
        guard let document = karaokeDocument else { return }
        karaokeErrorMessage = nil
        let linkedByLineIndex = linkedKaraokeRows(for: document.lines)
        let partial = fromLineIndex != nil || fromPlayheadMs != nil
        let lines = document.lines.filter { line in
            if let fromLineIndex, line.index < fromLineIndex { return false }
            if let fromPlayheadMs, line.endMs <= fromPlayheadMs { return false }
            return !line.syllables.isEmpty && !timingLocked(linkedByLineIndex[line.index])
        }
        let language = songLanguage(karaokeJobUID)
        // A later verse can have a different script. Keep the song's aligner for a partial run.
        let texts = (partial ? document.lines : lines).map(\.text)
        let resolvedAligner = karaokePipeline.aligner(forSong: texts, language: language)
        let useWholeSong = linkedByLineIndex.isEmpty && resolvedAligner == .mmsKaraokeJapanese
        let requests = lines
            .map { SyllableRequest.songLine($0, row: linkedByLineIndex[$0.index]) }
            .filter { useWholeSong || $0.endMs > $0.startMs }
        guard !requests.isEmpty else { return }
        let jobUID = karaokeJobUID, source = karaokePCMSource
        let epoch = karaokeUndoEpoch
        var wholeSongSpan: ClosedRange<Int>?
        if useWholeSong {
            let lineStart = fromLineIndex == nil ? 0 : requests[0].startMs
            let start = max(karaokeSongStartMs, lineStart, fromPlayheadMs ?? 0)
            if karaokeSongEndMs > karaokeSongStartMs {
                guard start < karaokeSongEndMs else { return }
                wholeSongSpan = start...karaokeSongEndMs
            } else if partial {
                guard let end = requests.map(\.endMs).max(), end > start else { return }
                wholeSongSpan = start...end
            }
        }
        timeSyllables(
            requests,
            language: language,
            episode: jobUID,
            retryOverride: .init(aligner: partial ? resolvedAligner : nil),
            wholeSong: useWholeSong,
            wholeSongSpan: wholeSongSpan,
            launchOverride: launchOverride,
            enforceReadiness: enforceReadiness,
            reportToKaraokePage: true
        ) { [weak self] in
            if let jobUID { await self?.episodeSound(of: jobUID) } else { source }
        } then: { [weak self, weak undoManager] found, rejected, diagnostics, runWarnings in
            guard let self, karaokeUndoEpoch == epoch, karaokeJobUID == jobUID else { return }
            let liveRows = linkedKaraokeLyrics().rows
            var updatedLines: [KaraokeLine] = []
            var alignedCount = 0
            var newWarnings = runWarnings
            var runDiagnostics: [Int: KaraokeLineAlignmentDiagnostic?] = [:]

            for line in lines {
                guard karaokeLine(withIndex: line.index) == line else { continue }
                let linkedRow = linkedByLineIndex[line.index]
                guard linkedRow == nil || liveRows[line.sourceIndex] == linkedRow, !timingLocked(linkedRow) else { continue }
                var updated = line
                if let row = linkedRow {
                    updated.startMs = row.startMs
                    updated.endMs = row.endMs
                }
                if let timing = found[.line(line.index)] {
                    Self.applySyllableTiming(timing, to: &updated, preserveBounds: linkedRow != nil)
                    updatedLines.append(updated)
                    alignedCount += 1
                    runDiagnostics.updateValue(diagnostics[.line(line.index)], forKey: line.index)
                } else if let reason = rejected[.line(line.index)] {
                    let hadEarlier = Self.hasEarlierTiming(line)
                    newWarnings.append(Self.rejectedTiming(&updated, previous: line, reason: reason))
                    runDiagnostics[line.index] = KaraokeTimingReviewEngine.failedDiagnostic(
                        reason: reason,
                        keptEarlierTiming: hadEarlier && updated.timingSource != .estimated,
                        evidence: diagnostics[.line(line.index)]
                    )
                    if updated != line { updatedLines.append(updated) }
                }
            }
            if !updatedLines.isEmpty {
                replaceKaraokeLines(updatedLines, actionName: "Auto-Time Syllables", undoManager: undoManager)
            }
            if partial {
                karaokeTimingReview.updateKaraokeDiagnostics(runDiagnostics)
            } else {
                karaokeTimingReview.setKaraokeRunDiagnostics(runDiagnostics.compactMapValues { $0 })
            }
            if !newWarnings.isEmpty || partial {
                var merged = karaokeWarnings.filter { existing in
                    if partial {
                        return !runDiagnostics.keys.contains { existing.hasPrefix("Line \($0 + 1) (“") }
                    }
                    return !existing.contains("was rejected as a weak alignment")
                        && !existing.contains("kept its earlier timing.") && !existing.contains("uses estimated timing.")
                        && !existing.contains("syllables were aligned on the raw mix instead")
                }
                for w in newWarnings where !merged.contains(w) { merged.append(w) }
                karaokeWarnings = merged
            }
            karaokeStatusMessage = CueToolResult(changed: alignedCount, leftAlone: lines.count - alignedCount)
                .message("timed", nothing: "Nothing timed")
        }
    }

    /// Stage the new interval in the worker request. Only a successful retry commits
    /// the cue and syllables, so no undo group crosses an asynchronous boundary.
    func expandBoundsAndRetryKaraokeLine(
        _ index: Int, launchOverride: WorkerLaunchConfiguration? = nil, undoManager: UndoManager?
    ) {
        retryKaraokeLines(
            [index], actionName: "Expand Bounds & Retry", expandBounds: true,
            launchOverride: launchOverride, undoManager: undoManager
        )
    }

    private func expandedKaraokeBounds(_ index: Int) -> ClosedRange<Int>? {
        guard let diagnostic = karaokeTimingReview.karaokeDiagnostics[index], diagnostic.hasBoundaryShift,
              let lines = karaokeDocument?.lines, let position = lines.firstIndex(where: { $0.index == index })
        else { return nil }
        let rows = linkedKaraokeRows(for: lines)
        guard !timingLocked(rows[index]) else { return nil }
        let start = rows[index]?.startMs ?? lines[position].startMs
        let end = rows[index]?.endMs ?? lines[position].endMs
        let previous = lines.prefix(position).last
        let next = lines.dropFirst(position + 1).first
        let lower = previous.map { max($0.endMs, rows[$0.index]?.endMs ?? 0) } ?? 0
        let upper = next.map { min($0.startMs, rows[$0.index]?.startMs ?? Int.max) } ?? Int.max
        guard start >= lower, end <= upper, end > start else { return nil }
        let first = max(0, lower, start + (diagnostic.suggestedStartShiftMs ?? 0))
        let last = end + min(upper - end, diagnostic.suggestedEndShiftMs ?? 0)
        guard first < start || last > end else { return nil }
        return first...last
    }

    private func commitExpandedLine(_ line: KaraokeLine, cues: [SubtitleCue], action: String, undoManager: UndoManager?) {
        undoManager?.beginUndoGrouping()
        if let first = cues.first {
            let ids = Set(cues.map(\.uid))
            let timeline = episodeFrames(of: first.jobUID).timeline
            _ = changeCues(ids, name: action, respectsTextLock: false, undoManager: undoManager) { cue in
                cue.setTimes(line.startMs...line.endMs, in: timeline, movesSyllables: false)
            }
            karaokeTimingReview.clearSuspectFlags(forCues: ids)
        }
        replaceKaraokeLines([line], actionName: action, undoManager: undoManager)
        undoManager?.setActionName(action)
        undoManager?.endUndoGrouping()
    }

    /// 21q (S-181): Re-aligns selected Karaoke page line(s) via the `21p` single-load per-line path with an optional
    /// one-off aligner or vocal-isolation override that NEVER changes saved global `karaokePipeline` settings.
    func retryKaraokeLines(
        _ lineIndices: Set<Int>,
        override: KaraokeTimingRetryOverride = .init(),
        actionName: String? = nil,
        expandBounds: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        enforceReadiness: Bool? = nil,
        undoManager: UndoManager? = nil
    ) {
        guard subReviewTools.activity == nil, !karaokeIsAligning else { return }
        synchronizeKaraokeCues()
        guard let document = karaokeDocument else { return }
        let requestedLines = document.lines.filter { lineIndices.contains($0.index) && !$0.syllables.isEmpty }
        guard !requestedLines.isEmpty else { return }
        karaokeErrorMessage = nil

        let linkedByLineIndex = linkedKaraokeRows(for: requestedLines)
        let openLines = requestedLines.filter { !timingLocked(linkedByLineIndex[$0.index]) }
        let lockedCount = requestedLines.count - openLines.count
        let expandedBounds: ClosedRange<Int>?
        if expandBounds, let line = openLines.first {
            guard openLines.count == 1, let bounds = expandedKaraokeBounds(line.index) else {
                karaokeStatusMessage = "There’s no free space to expand this line."
                return
            }
            expandedBounds = bounds
        } else {
            expandedBounds = nil
        }
        let requests = openLines
            .map { SyllableRequest.songLine($0, row: linkedByLineIndex[$0.index], bounds: expandedBounds) }
            .filter { $0.endMs > $0.startMs }
        guard !requests.isEmpty else {
            lastBatchSkippedLockedCount = lockedCount
            if lockedCount > 0 {
                karaokeStatusMessage = lockedCount == 1
                    ? "Timing is locked for this line in Sub Review."
                    : "Timing is locked for \(lockedCount) lines in Sub Review."
            }
            return
        }

        let resolvedAction = actionName ?? override.actionName(isBatch: requests.count > 1)
        let jobUID = karaokeJobUID, source = karaokePCMSource
        let epoch = karaokeUndoEpoch
        timeSyllables(
            requests,
            language: songLanguage(jobUID),
            episode: jobUID,
            retryOverride: override,
            wholeSong: false,
            wholeSongSpan: nil,
            launchOverride: launchOverride,
            enforceReadiness: enforceReadiness,
            reportToKaraokePage: true
        ) { [weak self] in
            if let jobUID { await self?.episodeSound(of: jobUID) } else { source }
        } then: { [weak self, weak undoManager] found, rejected, diagnostics, runWarnings in
            guard let self, karaokeUndoEpoch == epoch, karaokeJobUID == jobUID else { return }
            let liveRows = linkedKaraokeLyrics().rows
            var expansionCues: [SubtitleCue] = []
            if let expandedBounds, let line = openLines.first {
                let row = linkedByLineIndex[line.index]
                expansionCues = linkedKaraokeCues(for: line)
                guard !Task.isCancelled, karaokeLine(withIndex: line.index) == line,
                      linkedKaraokeRow(for: line) == row, expansionCues.count == (row?.cues.count ?? 0),
                      expandedKaraokeBounds(line.index) == expandedBounds,
                      found[.line(line.index)] != nil else {
                    karaokeStatusMessage = "The retry could not be applied. The original bounds were kept."
                    return
                }
            }
            var updatedLines: [KaraokeLine] = []
            var alignedCount = 0
            var newWarnings = runWarnings
            var diagnosticUpdates: [Int: KaraokeLineAlignmentDiagnostic?] = [:]

            for line in openLines {
                guard karaokeLine(withIndex: line.index) == line else { continue }
                let linkedRow = linkedByLineIndex[line.index]
                guard linkedRow == nil || liveRows[line.sourceIndex] == linkedRow, !timingLocked(linkedRow) else { continue }
                var updated = line
                if let expandedBounds {
                    updated.startMs = expandedBounds.lowerBound
                    updated.endMs = expandedBounds.upperBound
                } else if let row = linkedRow {
                    updated.startMs = row.startMs
                    updated.endMs = row.endMs
                }
                if let timing = found[.line(line.index)] {
                    Self.applySyllableTiming(timing, to: &updated, preserveBounds: linkedRow != nil || expandedBounds != nil)
                    updatedLines.append(updated)
                    alignedCount += 1
                    diagnosticUpdates.updateValue(diagnostics[.line(line.index)], forKey: line.index)
                } else if let reason = rejected[.line(line.index)] {
                    let hadEarlier = Self.hasEarlierTiming(line)
                    newWarnings.append(Self.rejectedTiming(&updated, previous: line, reason: reason))
                    diagnosticUpdates[line.index] = KaraokeTimingReviewEngine.failedDiagnostic(
                        reason: reason,
                        keptEarlierTiming: hadEarlier && updated.timingSource != .estimated,
                        evidence: diagnostics[.line(line.index)]
                    )
                    if updated != line { updatedLines.append(updated) }
                }
            }
            if expandedBounds != nil, let line = updatedLines.first {
                commitExpandedLine(line, cues: expansionCues, action: resolvedAction, undoManager: undoManager)
            } else if !updatedLines.isEmpty {
                replaceKaraokeLines(updatedLines, actionName: resolvedAction, undoManager: undoManager)
            }
            karaokeTimingReview.updateKaraokeDiagnostics(diagnosticUpdates)

            let retriedPrefixes = openLines.map { "Line \($0.index + 1) (" } + openLines.map { "Line \($0.index + 1) (“" }
            var merged = karaokeWarnings.filter { existing in
                let isRetriedLineWarning = retriedPrefixes.contains { existing.hasPrefix($0) }
                if isRetriedLineWarning { return false }
                if !newWarnings.isEmpty, existing.contains("syllables were aligned on the raw mix instead") { return false }
                return true
            }
            for w in newWarnings where !merged.contains(w) { merged.append(w) }
            karaokeWarnings = merged

            lastBatchSkippedLockedCount = lockedCount
            let result = CueToolResult(changed: alignedCount, skippedLocked: lockedCount, leftAlone: openLines.count - alignedCount)
            karaokeStatusMessage = result.message("timed", nothing: "Nothing timed")
        }
    }

    /// 21q (S-181): One-click retry for only the lines that failed or were flagged suspect in the last Karaoke run.
    func retryFailedKaraokeLines(
        override: KaraokeTimingRetryOverride = .init(),
        launchOverride: WorkerLaunchConfiguration? = nil,
        enforceReadiness: Bool? = nil,
        undoManager: UndoManager? = nil
    ) {
        let targets = karaokeTimingReview.retryableKaraokeIndices(in: karaokeDocument)
        guard !targets.isEmpty else { return }
        retryKaraokeLines(
            targets,
            override: override,
            actionName: "Retry Failed Lines",
            launchOverride: launchOverride,
            enforceReadiness: enforceReadiness,
            undoManager: undoManager
        )
    }

    private func timeSyllables(
        _ requests: [SyllableRequest], language: String?, episode: UUID?,
        retryOverride: KaraokeTimingRetryOverride = .init(),
        wholeSong: Bool = false,
        wholeSongSpan: ClosedRange<Int>? = nil,
        launchOverride: WorkerLaunchConfiguration?, enforceReadiness: Bool?, reportToKaraokePage: Bool,
        sound: @escaping @MainActor () async -> AudioPCMSource?,
        then finish: @escaping @MainActor (
            [SyllableRequest.Target: SyllableTiming],
            [SyllableRequest.Target: String],
            [SyllableRequest.Target: KaraokeLineAlignmentDiagnostic],
            [String]
        ) -> Void
    ) {
        let title = "Syllables Not Timed"
        func reportFailure(_ detail: String) {
            subReviewTools.failure = .init(title: title, detail: detail)
            if reportToKaraokePage { karaokeErrorMessage = detail }
        }
        let shouldCheckReadiness = enforceReadiness ?? (launchOverride == nil)
        let isDereverbVerified = KaraokePipelineConfiguration.isModelVerified(
            repoID: KaraokeDereverbModel.bsRoformer.rawValue,
            in: modelCache.statuses,
            downloadingModelID: modelCache.downloadingModelID
        )
        let installedSeparator = KaraokePipelineConfiguration.installedVocalSeparators(
            in: modelCache.statuses,
            downloadingModelID: modelCache.downloadingModelID
        ).first
        var effectivePipeline = karaokePipeline.applying(
            retryOverride,
            texts: requests.map(\.text),
            language: language,
            fallbackSeparator: installedSeparator,
            isDereverbVerified: isDereverbVerified
        )
        effectivePipeline.retrySeparator = KaraokePipelineConfiguration.installedRetrySeparator(
            in: modelCache.statuses, downloadingModelID: modelCache.downloadingModelID
        )
        // Retry on Raw Mix means the raw mix, also for a weak line.
        if retryOverride.isolatesVocals == false { effectivePipeline.retryWeakLinesOnVocals = false }
        var preRunWarnings: [String] = []
        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        if shouldCheckReadiness {
            let readiness = karaokePipelineReadiness(requiresFFmpeg: false, pipeline: effectivePipeline)
            if let blocking = readiness.blockingErrorDescription {
                reportFailure(blocking)
                return
            }
            if let warning = readiness.refinerFallbackWarning {
                preRunWarnings.append(warning)
                effectivePipeline.refineWithKugiri = false
            }
            if retryOverride.isolatesVocals != true, let warning = readiness.rawMixFallbackWarning {
                preRunWarnings.append(warning)
                effectivePipeline = readiness.effectivePipeline(from: effectivePipeline)
            }
        }
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: dependencies.probes[.uv]?.executablePath) else {
            reportFailure(LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription)
            return
        }
        launch.clearEndpointCredentials()
        if effectivePipeline.usesKugiri {
            let pin = KaraokeRefinerModel.kugiri
            launch.environmentOverrides["KUGIRI_REVISION"] = pin.pinnedRevision
            launch.environmentOverrides["KUGIRI_FILENAME"] = pin.checkpointFilename
            launch.environmentOverrides["KUGIRI_SHA256"] = pin.checkpointSHA256
        }
        let run = activity("Timing Syllables", page: reportToKaraokePage ? .karaoke : .sttCompare, jobUID: episode) { [weak self] in
            self?.subReviewTools.stop()
        }
        let worker = launch, box = run.workerBox()
        let basePipeline = effectivePipeline
        let initialWarnings = preRunWarnings
        let forceIsolatedVocals = retryOverride.isolatesVocals == true
        let explicitSeparator = retryOverride.vocalIsolationModel
        let checkReadiness = shouldCheckReadiness
        subReviewTools.run(.timingSyllables(line: 1, of: requests.count), process: { box.terminateTreeAndClear() }) { [weak self] in
            defer { run.finish() }
            do {
                guard let source = await sound() else {
                    throw KaraokeSyllableAlignmentError.unusable("No episode audio or video is attached for syllable alignment.")
                }
                guard let self else { return }
                var pipeline = basePipeline
                if forceIsolatedVocals {
                    if let cached = await self.existingEpisodeDrySeparator(for: episode, source: source) {
                        pipeline.vocalIsolation = cached.model
                        pipeline.dereverb = cached.dereverb
                    } else if pipeline.vocalIsolation == .rawMix {
                        if checkReadiness {
                            throw KaraokeSyllableAlignmentError.unusable(
                                "Install a Vocal Separation model in Settings → Dependencies → Karaoke Models to retry on isolated vocals."
                            )
                        }
                        pipeline.vocalIsolation = explicitSeparator ?? .kimVocal2
                    } else if checkReadiness {
                        let sepReadiness = self.karaokePipelineReadiness(requiresFFmpeg: false, pipeline: pipeline)
                        if !sepReadiness.vocalIsolation.isReady {
                            throw KaraokeSyllableAlignmentError.unusable(
                                "Install \(pipeline.vocalIsolation.title) in Settings → Dependencies → Karaoke Models to retry on isolated vocals."
                            )
                        }
                    }
                }
                let subRoformerModelDir = pipeline.vocalIsolation == .fourStems
                    ? self.modelCache.localModelDirectoryURL(forRepoID: SubRoformerModelBundle.repositoryID)
                    : nil
                // Only an already finished voice may use the episode directory.
                let vocals = pipeline.isolatesVocals ? episode.map { self.stageCache.stage15VocalIsolatedDirectory(for: $0, create: false) } : nil
                let batch = try await Self.alignSyllables(
                    requests, language: language, source: source, pipeline: pipeline, vocals: vocals,
                    subRoformerModelDir: subRoformerModelDir, launch: worker, box: box, activity: run,
                    wholeSong: wholeSong, wholeSongSpan: wholeSongSpan
                )
                var warnings = [batch.interruption].compactMap { $0 } + initialWarnings + batch.warnings
                if batch.failure != nil, batch.found.count < requests.count {
                    warnings.append("Unfinished lines kept their earlier timing.")
                }
                finish(batch.found, batch.rejected, batch.diagnostics, warnings)
                if reportToKaraokePage, let message = batch.interruption { karaokeStatusMessage = message }
                if let failure = batch.failure {
                    run.finish(error: failure)
                    subReviewTools.failure = .init(title: title, detail: failure)
                    if reportToKaraokePage { karaokeErrorMessage = failure }
                }
            } catch {
                let count = requests.count
                let message = "\(count) \(count == 1 ? "line was" : "lines were") not timed."
                if Task.isCancelled {
                    finish([:], [:], [:], ["Stopped. \(message)"])
                    if reportToKaraokePage { self?.karaokeStatusMessage = "Stopped. \(message)" }
                    return
                }
                run.fail(error)
                let detail = "\(message) \(error.localizedDescription)"
                self?.subReviewTools.failure = .init(title: title, detail: detail)
                if reportToKaraokePage { self?.karaokeErrorMessage = detail }
            }
        }
    }

    /// The worker callback records results synchronously, including the last one before a crash or Stop.
    /// Only ActivityCenter sees intermediate progress. The caller commits the completed edits together.
    @concurrent
    nonisolated static func alignSyllables(
        _ requests: [SyllableRequest], language: String?, source: AudioPCMSource, pipeline: KaraokePipelineConfiguration,
        vocals: URL?, subRoformerModelDir: URL?, launch: WorkerLaunchConfiguration, box: WorkerProcessBox,
        activity: ActivityCenter.Run, synthesis: Bool = false,
        wholeSong: Bool = false, wholeSongSpan: ClosedRange<Int>? = nil
    ) async throws -> SyllableBatch {
        try Task.checkCancellation()
        guard !requests.isEmpty else { return SyllableBatch() }
        let wav = source.prefersCachedWAV ? source.cachedWavURL : nil
        guard wav != nil || source.videoURL.map({ FileManager.default.fileExists(atPath: $0.path) }) == true else {
            throw KaraokeSyllableAlignmentError.unusable("The video of this episode is not available. Relink it in Capture & Queue.")
        }
        let hasVoice: Bool = {
            guard let wav, let vocals, let name = pipeline.dryStemFileName else { return false }
            let fingerprint = AudioTrackExtractor.vocalStemSourceFingerprint(
                inputWavURL: wav, videoPath: source.videoURL?.path, track: source.audioTrackIndex
            )
            return AudioTrackExtractor.matchesVocalIsolatedDirectory(vocals, expectedFingerprint: fingerprint)
                && AudioTrackExtractor.isValidWaveFile(at: vocals.appending(path: name))
        }()
        let windows: [ClosedRange<Int>] = {
            if wholeSong {
                if let span = wholeSongSpan, span.upperBound > span.lowerBound {
                    return [span]
                }
                let lo = requests.map(\.startMs).min() ?? 0
                let hi = requests.map(\.endMs).max() ?? lo
                return hi > lo ? [lo...hi] : []
            }
            return KaraokeSyllableTiming.cuts(for: requests.map { $0.startMs...$0.endMs })
        }()
        let duration = windows.reduce(0.0) { $0 + Double($1.upperBound - $1.lowerBound) / 1_000 }
        // 22d (S-196): Whole songs are never retried. For other lines, every one of them may be weak.
        let retriesWeakLines = !wholeSong && pipeline.activelyRetriesWeakLines
        let seconds = AudioTrackExtractor.autoTimeTimeoutSeconds(
            audioDurationSeconds: max(duration, 10), isolatesVocals: pipeline.isolatesVocals || retriesWeakLines
        )
        let deadline = DispatchTime.now() + .seconds(seconds + 15 * (requests.count - 1))
        let results = SyllableResults()
        let needsCuts = wav == nil || (pipeline.isolatesVocals && !hasVoice)
        var songs: [ClosedRange<Int>: KaraokeSongSound] = [:]
        defer { for song in songs.values { song.remove() } }
        if needsCuts {
            for window in windows {
                try Task.checkCancellation()
                guard let song = await KaraokeSongSound.make(of: window, from: source) else {
                    try Task.checkCancellation()
                    results.batch.withLock { batch in
                        for request in requests where wholeSong || window.contains(request.startMs) {
                            batch.rejected[request.target] = "The sound of this song could not be read. Check the video and FFmpeg in Settings > Dependencies."
                        }
                    }
                    continue
                }
                songs[window] = song
                if pipeline.vocalIsolation == .fourStems {
                    guard let subRoformerModelDir else {
                        throw SubRoformerError.modelNotInstalled("Download archimickey/SubRoformer in Settings > Dependencies before aligning with SubRoformer.")
                    }
                    let remaining = deadline.uptimeNanoseconds - min(deadline.uptimeNanoseconds, DispatchTime.now().uptimeNanoseconds)
                    try await runNativeSubRoformer(
                        inputWAV: song.sound.url, outputWAV: song.vocals.appending(path: SubRoformerModelBundle.cachedStemFileName),
                        modelDirectory: subRoformerModelDir, timeoutSeconds: Int(remaining / 1_000_000_000), activity: activity
                    )
                }
            }
        }
        try Task.checkCancellation()
        var lineOffsets: [String: Int] = [:]
        let wholeSongCut: KaraokeSongSound? = wholeSong ? windows.first.flatMap { songs[$0] } : nil
        let lines = requests.enumerated().compactMap { index, request -> WorkerKaraokeAlignmentLine? in
            let song: KaraokeSongSound? = if needsCuts {
                wholeSong ? wholeSongCut : windows.first(where: { $0.contains(request.startMs) }).flatMap { songs[$0] }
            } else {
                nil
            }
            guard !needsCuts || song != nil else { return nil }
            let offset = song?.sound.offsetMs ?? 0
            let id = String(index)
            lineOffsets[id] = offset
            var line = WorkerKaraokeAlignmentLine(
                id: id, startMs: max(0, request.startMs - offset), endMs: max(0, request.endMs - offset),
                text: request.text, syllables: request.syllables
            )
            line.lane = request.lane
            line.audioPath = song?.sound.url.path
            if pipeline.isolatesVocals { line.vocalCacheDir = song?.vocals.path }
            return line
        }
        guard let first = lines.first, let audioPath = first.audioPath ?? wav?.path else { return results.batch.withLock { $0 } }
        var payload = WorkerAlignKaraokeSyllablesPayload(
            audioPath: audioPath, startMs: first.startMs, endMs: first.endMs, text: first.text,
            syllables: first.syllables, model: pipeline.aligner, language: language
        )
        pipeline.apply(to: &payload, vocalCacheDirectory: first.vocalCacheDir.map { URL(fileURLWithPath: $0) } ?? vocals)
        let offsetsByID = lineOffsets
        let byID = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0) }), detectsHeldNotes = payload.detectHeldNotes == true
        if wholeSong {
            payload.wholeSong = true
            (payload.retryWeakLinesOnVocals, payload.retryVocalIsolationModel) = (nil, nil)
            payload.lines = lines
            if let span = wholeSongSpan, span.upperBound > span.lowerBound {
                let offset = wholeSongCut?.sound.offsetMs ?? 0
                payload.songStartMs = max(0, span.lowerBound - offset)
                payload.songEndMs = max(payload.songStartMs ?? 0, span.upperBound - offset)
            }
        } else if requests.count > 1 {
            payload.lines = lines
        }

        do {
            _ = try await WorkerProcessClient.alignKaraokeSyllables(payload, launch: launch, processBox: box, deadline: deadline) { event in
                guard let result = event.karaokeSyllablesResult else {
                    if event.kind == .progress, let message = event.message {
                        Task { @MainActor in activity.report(message) }
                    }
                    return
                }
                let id = (requests.count == 1 && !wholeSong) ? first.id : result.id
                guard let id, let line = byID[id], let index = Int(id) else { return }
                let request = requests[index]
                let offset = offsetsByID[id] ?? 0
                let done = results.batch.withLock { batch in
                    batch.record(result, for: request, line: line, offsetMs: offset, wholeSong: wholeSong, detectHeldNotes: detectsHeldNotes)
                    return batch.found.count + batch.rejected.count
                }
                let fraction = Double(done) / Double(requests.count)
                Task { @MainActor in
                    activity.report("Line \(done) of \(requests.count)", fraction: synthesis ? 0.5 + 0.5 * fraction : fraction)
                }
            }
        } catch {
            results.batch.withLock { $0.failure = Task.isCancelled ? nil : error.localizedDescription }
        }
        var batch = results.batch.withLock { $0 }
        if retriesWeakLines, let warning = pipeline.weakLineRetryWarning { batch.warnings.append(warning) }
        let missed = requests.count - batch.found.count
        if Task.isCancelled || batch.failure != nil || missed > batch.rejected.count {
            let count = "\(missed) \(missed == 1 ? "line was" : "lines were") not timed."
            batch.interruption = Task.isCancelled ? "Stopped. \(count)" : count
        }
        return batch
    }

    @concurrent
    private nonisolated static func runNativeSubRoformer(
        inputWAV: URL,
        outputWAV: URL,
        modelDirectory: URL,
        timeoutSeconds: Int,
        activity: ActivityCenter.Run?
    ) async throws {
        try Task.checkCancellation()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try Task.checkCancellation()
                let (engine, maskModel, _) = try SubRoformerEngine.load(fromModelDirectory: modelDirectory)
                _ = try engine.separateToWAV(inputAudioURL: inputWAV, outputWavURL: outputWAV, maskModel: maskModel) { fraction, _, _ in
                    Task { @MainActor in
                        activity?.report("Separating vocals with SubRoformer Core ML (\(Int(fraction * 100))%)…")
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeoutSeconds))
                throw KaraokeSyllableAlignmentError.unusable(
                    "Vocal separation timed out after \(timeoutSeconds) seconds."
                )
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }
}

// MARK: - The karaoke of a line without the aligner

extension AppModel {
    /// 19d-3b: the look of a line that had no karaoke before: the last one that was chosen, with the combination of the Karaoke
    /// Pipeline if it has one. A line that was timed already keeps its own.
    var newKaraokeLook: (tag: KaraokeTagStyle, style: KaraokeStyle) {
        var (tag, style) = (subReviewTools.tagStyle, subReviewTools.style)
        let pipeline = karaokePipeline
        if pipeline.defaultEffect == .animation, let preset = subReviewTools.animations.preset(named: pipeline.animationName) {
            style = preset.palette?.color(style) ?? style
            style.animation = preset.animation
            tag = preset.fill ?? tag
        }
        return (tag, style)
    }

    /// Gives every syllable the same time, as a start for lines that nobody aligned.
    @discardableResult
    func spaceSyllablesEvenly(in lines: Set<UUID>, undoManager: UndoManager? = nil) -> CueToolResult {
        let (tag, style) = newKaraokeLook
        return changeKaraoke(of: lines, name: "Space Syllables Evenly", verb: "timed", undoManager: undoManager) { cue in
            guard !cue.isNoise, !cue.isDualSpeaker else { return }
            let even = CueKaraoke(
                evenly: cue.editedText, durationMs: cue.endMs - cue.startMs, tagStyle: cue.karaoke?.tagStyle ?? tag, style: cue.karaoke?.style ?? style
            )
            if let even { cue.karaoke = even.following(cue.karaoke?.sound ?? knownKaraokeSound(of: cue)) }
        }
    }

    @discardableResult
    func removeKaraokeTiming(from lines: Set<UUID>, undoManager: UndoManager? = nil) -> CueToolResult {
        changeKaraoke(of: lines, name: "Remove Karaoke Timing", verb: "cleared", undoManager: undoManager) { $0.karaoke = nil }
    }

    private func changeKaraoke(
        of lines: Set<UUID>, name: String, verb: String, undoManager: UndoManager?, _ change: (SubtitleCue) -> Void
    ) -> CueToolResult {
        guard flushPendingCueEdits() else { return CueToolResult() }
        let open = lines.filter { fetchCue(uid: $0)?.cueLocks.isTimingLocked == false }
        let changed = changeCues(open, name: name, respectsTextLock: false, undoManager: undoManager, change).changed
        if changed > 0 { karaokeTimingReview.clearSuspectFlags(forCues: open) }
        let result = CueToolResult(changed: changed, skippedLocked: lines.count - open.count)
        lastBatchSkippedLockedCount = result.skippedLocked
        reportTool(result.message(verb, nothing: "Nothing to change"), on: lines)
        return result
    }

    /// Changes how the karaoke of the lines looks. The next timed lines look the same. Lines with locked text keep their look.
    /// 19d-2: how a line moves stays, unless the style brings an animation of its own.
    func setKaraokeStyle(_ style: KaraokeStyle, of lines: Set<UUID>, undoManager: UndoManager? = nil) {
        subReviewTools.style = style.replacing(subReviewTools.style)
        restyle(lines, name: "Karaoke Style", undoManager) { karaoke, _ in karaoke.style = style.replacing(karaoke.style) }
    }

    func setKaraokeTag(_ tag: KaraokeTagStyle, of lines: Set<UUID>, undoManager: UndoManager? = nil) {
        subReviewTools.tagStyle = tag
        restyle(lines, name: "Karaoke Tag", undoManager) { karaoke, _ in karaoke.tagStyle = tag }
    }

    func restyle(_ lines: Set<UUID>, name: String, _ undoManager: UndoManager?, _ change: (inout CueKaraoke, SubtitleCue) -> Void) {
        let timed = lines.filter { fetchCue(uid: $0)?.karaokeRaw.isEmpty == false }
        guard !timed.isEmpty else { return reportTool("Used for the next timed line", on: lines) }
        let result = changeCues(timed, name: name, undoManager: undoManager) { cue in
            guard var karaoke = cue.karaoke else { return }
            change(&karaoke, cue)
            cue.karaoke = karaoke
        }
        if let message = result.message { reportTool(message, on: lines) }
    }
}

/// The part of a line's karaoke that a tap, a divider or the aligner sets. How the line looks can change during a run.
private struct KaraokeTimes: Equatable {
    let leadCs: Int
    let syllables: [CueKaraoke.Syllable]

    init(_ karaoke: CueKaraoke) { (leadCs, syllables) = (karaoke.leadCs, karaoke.syllables) }
}

extension CueKaraoke {
    /// 19k: with the sound of its line when its animation follows one.
    func following(_ sound: KaraokeSoundEnvelope?) -> Self {
        var copy = self
        copy.sound = animation.needsSound ? sound : nil
        return copy
    }
}

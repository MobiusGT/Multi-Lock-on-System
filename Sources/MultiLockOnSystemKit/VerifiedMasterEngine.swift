import Foundation

// MARK: - 12-15b-2 Verified Master Export Report & Engine

/// Discrete verification check executed against a staged MKV before promotion.
public enum MasterVerificationCheckKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case streamsIntact = "streams_intact"
    case durationMatches = "duration_matches"
    case subtitleTracks = "subtitle_tracks"
    case fontAttachments = "font_attachments"
    case chapters = "chapters"
    case cueTimingBounds = "cue_timing_bounds"
    case renderedSubtitles = "rendered_subtitles"
    case audioQC = "audio_qc"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .streamsIntact: "Video & Audio Streams"
        case .durationMatches: "Container Duration"
        case .subtitleTracks: "Subtitle Tracks & Flags"
        case .fontAttachments: "Font Attachments"
        case .chapters: "MKV Chapters"
        case .cueTimingBounds: "Subtitle Timing Bounds"
        case .renderedSubtitles: "Rendered Subtitle Frames"
        case .audioQC: "Audio QC (EBU R128 / BS.1770)"
        }
    }

    public var symbol: String {
        switch self {
        case .streamsIntact: "film.stack"
        case .durationMatches: "clock"
        case .subtitleTracks: "captions.bubble"
        case .fontAttachments: "textformat"
        case .chapters: "list.number"
        case .cueTimingBounds: "timeline.selection"
        case .renderedSubtitles: "eye.circle"
        case .audioQC: "waveform.badge.magnifyingglass"
        }
    }
}

/// Outcome of a single verification check.
public enum MasterVerificationCheckOutcome: String, Codable, Hashable, Sendable {
    case passed
    case warning
    case failed
    case skipped

    public var title: String {
        switch self {
        case .passed: "Passed"
        case .warning: "Advisory"
        case .failed: "Failed"
        case .skipped: "Skipped"
        }
    }

    public var symbol: String {
        switch self {
        case .passed: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        case .skipped: "minus.circle"
        }
    }
}

/// Structured result of one check inside `MasterVerificationReport`.
public struct MasterVerificationCheckResult: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { kind.rawValue }
    public var kind: MasterVerificationCheckKind
    public var outcome: MasterVerificationCheckOutcome
    public var summary: String
    public var details: [String]

    public init(
        kind: MasterVerificationCheckKind,
        outcome: MasterVerificationCheckOutcome,
        summary: String,
        details: [String] = []
    ) {
        self.kind = kind
        self.outcome = outcome
        self.summary = summary
        self.details = details
    }
}

/// Read-only per-channel ITU-R BS.1770 / EBU R128 metrics safe for deterministic JSON serialization.
/// Unavailable levels (e.g. `-infinity` on pure digital silence) are stored as `nil`.
public struct AudioQCChannelSummary: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { speaker }
    public var speaker: String
    public var rmsDBFS: Double?
    public var samplePeakDBFS: Double?
    public var truePeakDBTP: Double?
    public var clippingCount: Int
    public var truePeakOverCount: Int
    public var silenceSpanCount: Int
    public var totalSilenceSeconds: Double

    public init(
        speaker: String,
        rmsDBFS: Double?,
        samplePeakDBFS: Double?,
        truePeakDBTP: Double?,
        clippingCount: Int,
        truePeakOverCount: Int,
        silenceSpanCount: Int,
        totalSilenceSeconds: Double
    ) {
        self.speaker = speaker
        self.rmsDBFS = Self.finiteOrNil(rmsDBFS)
        self.samplePeakDBFS = Self.finiteOrNil(samplePeakDBFS)
        self.truePeakDBTP = Self.finiteOrNil(truePeakDBTP)
        self.clippingCount = max(0, clippingCount)
        self.truePeakOverCount = max(0, truePeakOverCount)
        self.silenceSpanCount = max(0, silenceSpanCount)
        self.totalSilenceSeconds = totalSilenceSeconds.isFinite ? max(0, totalSilenceSeconds) : 0
    }

    private static func finiteOrNil(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }
}

/// Read-only EBU R128 / ITU-R BS.1770 programme summary attached to a `MasterVerificationReport`.
/// Strictly diagnostic — never modifies audio.
public struct AudioQCSummary: Codable, Equatable, Hashable, Sendable {
    public var integratedLUFS: Double?
    public var maxMomentaryLUFS: Double?
    public var maxShortTermLUFS: Double?
    public var loudnessRangeLU: Double?
    public var isLRAUnstable: Bool
    public var maxTruePeakDBTP: Double?
    public var totalClippingCount: Int
    public var totalTruePeakOverCount: Int
    public var leftRightImbalanceDB: Double?
    public var channels: [AudioQCChannelSummary]
    public var layoutDiagnostics: [String]

    public init(
        integratedLUFS: Double?,
        maxMomentaryLUFS: Double? = nil,
        maxShortTermLUFS: Double? = nil,
        loudnessRangeLU: Double?,
        isLRAUnstable: Bool = false,
        maxTruePeakDBTP: Double?,
        totalClippingCount: Int = 0,
        totalTruePeakOverCount: Int = 0,
        leftRightImbalanceDB: Double? = nil,
        channels: [AudioQCChannelSummary] = [],
        layoutDiagnostics: [String] = []
    ) {
        self.integratedLUFS = Self.finiteOrNil(integratedLUFS)
        self.maxMomentaryLUFS = Self.finiteOrNil(maxMomentaryLUFS)
        self.maxShortTermLUFS = Self.finiteOrNil(maxShortTermLUFS)
        self.loudnessRangeLU = Self.finiteOrNil(loudnessRangeLU)
        self.isLRAUnstable = isLRAUnstable
        self.maxTruePeakDBTP = Self.finiteOrNil(maxTruePeakDBTP)
        self.totalClippingCount = max(0, totalClippingCount)
        self.totalTruePeakOverCount = max(0, totalTruePeakOverCount)
        self.leftRightImbalanceDB = Self.finiteOrNil(leftRightImbalanceDB)
        self.channels = channels
        self.layoutDiagnostics = layoutDiagnostics
    }

    public var hasAdvisoryDiagnostics: Bool {
        totalClippingCount > 0
            || totalTruePeakOverCount > 0
            || !layoutDiagnostics.isEmpty
            || (leftRightImbalanceDB.map { abs($0) >= 3.0 } ?? false)
            || channels.contains(where: { $0.silenceSpanCount > 0 })
    }

    public var compactMetricsLabel: String {
        var parts: [String] = []
        if let lufs = integratedLUFS {
            parts.append(String(format: "%.1f LUFS", lufs))
        } else {
            parts.append("Silent")
        }
        if let lra = loudnessRangeLU {
            parts.append(String(format: "LRA %.1f LU%@", lra, isLRAUnstable ? " (short)" : ""))
        }
        if let tp = maxTruePeakDBTP {
            parts.append(String(format: "TP %.1f dBTP", tp))
        }
        if totalClippingCount > 0 {
            parts.append("\(totalClippingCount) clip\(totalClippingCount == 1 ? "" : "s")")
        }
        if let imb = leftRightImbalanceDB, abs(imb) >= 1.5 {
            parts.append(String(format: "L/R %+.1f dB", imb))
        }
        return parts.joined(separator: " · ")
    }

    private static func finiteOrNil(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }
}

/// Complete verification report produced by `VerifiedMasterEngine` on a staged MKV before promotion.
public struct MasterVerificationReport: Codable, Equatable, Hashable, Sendable {
    public var verifiedAtMs: Int64
    public var outputFilename: String
    public var passed: Bool
    public var checks: [MasterVerificationCheckResult]
    public var audioQC: AudioQCSummary?
    public var summary: String
    public var failureReasons: [String]

    public init(
        verifiedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        outputFilename: String,
        passed: Bool,
        checks: [MasterVerificationCheckResult],
        audioQC: AudioQCSummary? = nil,
        summary: String,
        failureReasons: [String] = []
    ) {
        self.verifiedAtMs = verifiedAtMs
        self.outputFilename = outputFilename
        self.passed = passed
        self.checks = checks
        self.audioQC = audioQC
        self.summary = summary
        self.failureReasons = failureReasons
    }

    public var passedCheckCount: Int { checks.count(where: { $0.outcome == .passed }) }
    public var warningCheckCount: Int { checks.count(where: { $0.outcome == .warning }) }
    public var failedCheckCount: Int { checks.count(where: { $0.outcome == .failed }) }
    public var skippedCheckCount: Int { checks.count(where: { $0.outcome == .skipped }) }
}

// MARK: - Verification Expectations & Probe Evidence

/// Expected subtitle stream inside the muxed MKV container.
/// Preserves intentional MLS `enm` language metadata alongside `eng`.
public struct ExpectedMKVSubtitleTrack: Equatable, Hashable, Sendable {
    public var languageCode: String
    public var title: String
    public var isDefault: Bool
    public var isForced: Bool

    public init(languageCode: String, title: String, isDefault: Bool, isForced: Bool = false) {
        self.languageCode = languageCode
        self.title = title
        self.isDefault = isDefault
        self.isForced = isForced
    }

    public init(_ input: MKVSubtitleTrackInput) {
        self.languageCode = ISO639Language.canonical(input.languageCode) ?? input.languageCode.lowercased()
        let trimmed = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = trimmed.isEmpty ? "English (Multi Lock-on)" : trimmed
        self.isDefault = input.isDefault
        self.isForced = input.isForced
    }
}

/// One exported ASS script to spot-check with `PsychoFrameTools.inspectASS`.
public struct ExpectedASSRenderCheck: Equatable, Hashable, Sendable {
    public var label: String
    public var script: String
    public var sampleTimestampsMs: [Int]

    public static func required(_ urls: [URL], timestamps: [Int]) throws -> [Self] {
        try urls.map { url in
            try Task.checkCancellation()
            let script = try String(contentsOf: url, encoding: .utf8)
            guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw VerifiedMasterError.probeUnavailable("Empty ASS script \(url.lastPathComponent).")
            }
            return Self(label: url.lastPathComponent, script: script, sampleTimestampsMs: timestamps)
        }
    }

    public init(label: String, script: String, sampleTimestampsMs: [Int] = []) {
        self.label = label
        self.script = script
        self.sampleTimestampsMs = sampleTimestampsMs
    }
}

/// Planned master properties checked against the reopened staged MKV.
public struct MasterVerificationExpectation: Equatable, Sendable {
    public var outputFilename: String
    public var sourceVideoInfo: ProbedMediaInfo?
    public var sourceSubtitleTracks: [SubtitleTrackInfo]
    public var expectedSubtitleTracks: [ExpectedMKVSubtitleTrack]
    public var expectedFontAttachmentFilenames: [String]
    public var expectedChapters: [ChapterDraft]
    /// Maximum subtitle cue end timestamp (after global timing offset), in milliseconds.
    public var maxCueEndMs: Int
    public var assRenderChecks: [ExpectedASSRenderCheck]
    public var canvasWidth: Int
    public var canvasHeight: Int
    public var fontAttachmentPaths: [String]
    public var durationToleranceSeconds: Double
    public var chapterToleranceMs: Int
    public var cueEndToleranceMs: Int
    public var runAudioQC: Bool
    public var audioQCTrackIndex: Int?

    public init(
        outputFilename: String,
        sourceVideoInfo: ProbedMediaInfo? = nil,
        sourceSubtitleTracks: [SubtitleTrackInfo]? = nil,
        expectedSubtitleTracks: [ExpectedMKVSubtitleTrack] = [],
        expectedFontAttachmentFilenames: [String] = [],
        expectedChapters: [ChapterDraft] = [],
        maxCueEndMs: Int = 0,
        assRenderChecks: [ExpectedASSRenderCheck] = [],
        canvasWidth: Int = 1920,
        canvasHeight: Int = 1080,
        fontAttachmentPaths: [String] = [],
        durationToleranceSeconds: Double = 1.0,
        chapterToleranceMs: Int = 1_000,
        cueEndToleranceMs: Int = 100,
        runAudioQC: Bool = false,
        audioQCTrackIndex: Int? = nil
    ) {
        self.outputFilename = outputFilename
        self.sourceVideoInfo = sourceVideoInfo
        self.sourceSubtitleTracks = sourceSubtitleTracks ?? sourceVideoInfo?.subtitleTracks ?? []
        self.expectedSubtitleTracks = expectedSubtitleTracks
        self.expectedFontAttachmentFilenames = expectedFontAttachmentFilenames
        self.expectedChapters = expectedChapters
        self.maxCueEndMs = max(0, maxCueEndMs)
        self.assRenderChecks = assRenderChecks
        self.canvasWidth = max(1, canvasWidth)
        self.canvasHeight = max(1, canvasHeight)
        self.fontAttachmentPaths = fontAttachmentPaths
        self.durationToleranceSeconds = max(0.05, durationToleranceSeconds)
        self.chapterToleranceMs = max(0, chapterToleranceMs)
        self.cueEndToleranceMs = max(0, cueEndToleranceMs)
        self.runAudioQC = runAudioQC
        self.audioQCTrackIndex = audioQCTrackIndex
    }
}

/// Container evidence obtained by reopening the staged MKV file.
public struct MasterProbeEvidence: Equatable, Sendable {
    public var videoCodec: String?
    public var videoStreamCount: Int
    public var audioTracks: [AudioTrackInfo]
    public var subtitleTracks: [SubtitleTrackInfo]
    public var attachmentFilenames: [String]
    public var chapters: [MediaChapter]
    public var durationSeconds: Double

    public init(
        videoCodec: String? = nil,
        videoStreamCount: Int = 1,
        audioTracks: [AudioTrackInfo] = [],
        subtitleTracks: [SubtitleTrackInfo] = [],
        attachmentFilenames: [String] = [],
        chapters: [MediaChapter] = [],
        durationSeconds: Double = 0
    ) {
        self.videoCodec = videoCodec
        self.videoStreamCount = max(0, videoStreamCount)
        self.audioTracks = audioTracks
        self.subtitleTracks = subtitleTracks
        self.attachmentFilenames = attachmentFilenames
        self.chapters = chapters
        self.durationSeconds = max(0, durationSeconds)
    }

    public init(probed: ProbedMediaInfo, videoStreamCount: Int = 1) {
        self.init(
            videoCodec: probed.videoCodec.isEmpty ? nil : probed.videoCodec,
            videoStreamCount: probed.videoCodec.isEmpty ? 0 : max(1, videoStreamCount),
            audioTracks: probed.audioTracks,
            subtitleTracks: probed.subtitleTracks,
            attachmentFilenames: probed.attachmentFilenames.compactMap { $0 },
            chapters: probed.chapters,
            durationSeconds: probed.durationSeconds
        )
    }
}

/// Outcome of rendering representative frames of one exported ASS script through `libass`.
public struct MasterASSRenderProbeResult: Equatable, Sendable {
    public var label: String
    public var sampledFrameCount: Int
    public var passed: Bool
    public var errorMessage: String?

    public init(label: String, sampledFrameCount: Int, passed: Bool, errorMessage: String? = nil) {
        self.label = label
        self.sampledFrameCount = max(0, sampledFrameCount)
        self.passed = passed
        self.errorMessage = errorMessage
    }
}

/// Errors thrown when staged master verification fails or cannot run.
public enum VerifiedMasterError: Error, LocalizedError, Equatable, Sendable {
    case verificationFailed(MasterVerificationReport)
    case probeUnavailable(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .verificationFailed(let report):
            if report.failureReasons.isEmpty {
                return "Master verification failed for \(report.outputFilename)."
            }
            return "Master verification failed for \(report.outputFilename): \(report.failureReasons.joined(separator: " "))"
        case .probeUnavailable(let detail):
            return "Could not reopen staged MKV for verification: \(detail)"
        case .cancelled:
            return "Master verification was cancelled."
        }
    }

    public var report: MasterVerificationReport? {
        if case .verificationFailed(let report) = self { return report }
        return nil
    }
}

// MARK: - Verified Master Engine (Pure Swift Kit Core)

/// Pure-Swift, `Sendable` off-`@MainActor` verification engine for staged MKV masters.
/// Concrete `PsychoFrame` probing, `inspectASS` frame rasterization, and optional read-only `AudioQC`
/// bridges extend this namespace in the app target while keeping `MultiLockOnSystemKit` dependency-free.
public enum VerifiedMasterEngine: Sendable {
    /// Picks up to `maxSamples` evenly distributed representative cue midpoints (always including first and last).
    public static func representativeSampleTimestampsMs(
        from cues: [ExportableSubtitleCue],
        globalTimingOffsetMs: Int = 0,
        maxSamples: Int = 12
    ) -> [Int] {
        let valid = cues.filter { !$0.isNoise && $0.endMs > $0.startMs }
            .map { cue -> Int in
                let start = max(0, cue.startMs + globalTimingOffsetMs)
                let end = max(start + 10, cue.endMs + globalTimingOffsetMs)
                return start + (end - start) / 2
            }
        let sortedUnique = Array(Set(valid)).sorted()
        guard sortedUnique.count > maxSamples, maxSamples >= 2 else { return sortedUnique }
        var picked: [Int] = []
        picked.reserveCapacity(maxSamples)
        let lastIndex = sortedUnique.count - 1
        for slot in 0..<maxSamples {
            let index = Int((Double(slot) * Double(lastIndex) / Double(maxSamples - 1)).rounded())
            let ts = sortedUnique[min(lastIndex, max(0, index))]
            if picked.last != ts {
                picked.append(ts)
            }
        }
        return picked
    }

    /// Runs the full verification pipeline against a staged MKV file using injected probe/render/AudioQC closures.
    /// Throws `VerifiedMasterError.verificationFailed(report)` when any blocking check fails, ensuring callers
    /// (such as `MKVMuxer.muxAndVerify`) delete the staged temp MKV and never overwrite an existing master.
    @concurrent
    public static func verifyStagedMKV(
        at stagedURL: URL,
        expectation: MasterVerificationExpectation,
        probeMKV: @Sendable (URL) async throws -> MasterProbeEvidence,
        inspectASS: @Sendable (ExpectedASSRenderCheck, Int, Int, [String]) async throws -> MasterASSRenderProbeResult,
        inspectAudioQC: (@Sendable (URL, Int?) async throws -> AudioQCSummary)? = nil
    ) async throws -> MasterVerificationReport {
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: stagedURL.path) else {
            throw VerifiedMasterError.probeUnavailable("Staged MKV file was not found at \(stagedURL.lastPathComponent).")
        }

        let probed: MasterProbeEvidence
        do {
            probed = try await probeMKV(stagedURL)
        } catch is CancellationError {
            throw VerifiedMasterError.cancelled
        } catch {
            throw VerifiedMasterError.probeUnavailable(error.localizedDescription)
        }
        try Task.checkCancellation()

        var renderResults: [MasterASSRenderProbeResult] = []
        renderResults.reserveCapacity(expectation.assRenderChecks.count)
        for check in expectation.assRenderChecks {
            try Task.checkCancellation()
            do {
                let result = try await inspectASS(
                    check,
                    expectation.canvasWidth,
                    expectation.canvasHeight,
                    expectation.fontAttachmentPaths
                )
                renderResults.append(result)
            } catch is CancellationError {
                throw VerifiedMasterError.cancelled
            } catch {
                renderResults.append(
                    MasterASSRenderProbeResult(
                        label: check.label,
                        sampledFrameCount: 0,
                        passed: false,
                        errorMessage: error.localizedDescription
                    )
                )
            }
        }
        try Task.checkCancellation()

        var audioQCSummary: AudioQCSummary?
        var audioQCError: String?
        if expectation.runAudioQC {
            if let inspectAudioQC {
                do {
                    audioQCSummary = try await inspectAudioQC(stagedURL, expectation.audioQCTrackIndex)
                } catch is CancellationError {
                    throw VerifiedMasterError.cancelled
                } catch {
                    audioQCError = error.localizedDescription
                }
            } else {
                audioQCError = "AudioQC inspection backend is unavailable."
            }
        }
        try Task.checkCancellation()

        let report = evaluate(
            expectation: expectation,
            probed: probed,
            renderResults: renderResults,
            audioQC: audioQCSummary,
            audioQCError: audioQCError
        )
        if !report.passed {
            throw VerifiedMasterError.verificationFailed(report)
        }
        return report
    }

    /// Pure deterministic evaluation of all 8 verification checks against `MasterProbeEvidence`.
    public static func evaluate(
        expectation: MasterVerificationExpectation,
        probed: MasterProbeEvidence,
        renderResults: [MasterASSRenderProbeResult],
        audioQC: AudioQCSummary? = nil,
        audioQCError: String? = nil
    ) -> MasterVerificationReport {
        var checks: [MasterVerificationCheckResult] = []

        checks.append(checkStreams(expectation: expectation, probed: probed))
        checks.append(checkDuration(expectation: expectation, probed: probed))
        checks.append(checkSubtitleTracks(expectation: expectation, probed: probed))
        checks.append(checkFontAttachments(expectation: expectation, probed: probed))
        checks.append(checkChapters(expectation: expectation, probed: probed))
        checks.append(checkCueBounds(expectation: expectation, probed: probed))
        checks.append(checkRenderedSubtitles(expectation: expectation, renderResults: renderResults))
        checks.append(checkAudioQC(expectation: expectation, audioQC: audioQC, error: audioQCError))

        let failed = checks.filter { $0.outcome == .failed }
        let passed = failed.isEmpty
        let failureReasons = failed.map { "\($0.kind.title): \($0.summary)" }
        let activeCount = checks.count(where: { $0.outcome != .skipped })
        let passOrWarnCount = checks.count(where: { $0.outcome == .passed || $0.outcome == .warning })
        let summary: String
        if passed {
            let warnCount = checks.count(where: { $0.outcome == .warning })
            summary = warnCount > 0
                ? "Verified (\(passOrWarnCount)/\(activeCount) checks passed, \(warnCount) advisory)."
                : "Verified (\(passOrWarnCount)/\(activeCount) checks passed)."
        } else {
            summary = "Verification failed (\(failed.count) of \(activeCount) checks failed)."
        }

        return MasterVerificationReport(
            outputFilename: expectation.outputFilename,
            passed: passed,
            checks: checks,
            audioQC: audioQC,
            summary: summary,
            failureReasons: failureReasons
        )
    }

    // MARK: - Individual Checks

    private static func checkStreams(
        expectation: MasterVerificationExpectation,
        probed: MasterProbeEvidence
    ) -> MasterVerificationCheckResult {
        var failures: [String] = []
        var details: [String] = []

        if probed.videoStreamCount < 1 {
            failures.append("No video stream found in staged MKV.")
        } else if let source = expectation.sourceVideoInfo {
            let expectedVideo = source.videoCodec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let actualVideo = (probed.videoCodec ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !expectedVideo.isEmpty && !actualVideo.isEmpty && expectedVideo != actualVideo {
                failures.append("Video codec mismatch: expected \(expectedVideo), found \(actualVideo).")
            } else {
                details.append("Video: \(actualVideo.isEmpty ? "present" : actualVideo)")
            }

            if probed.audioTracks.count < source.audioTracks.count {
                failures.append("Audio stream count dropped from \(source.audioTracks.count) to \(probed.audioTracks.count).")
            } else {
                for (index, expectedAudio) in source.audioTracks.enumerated() where index < probed.audioTracks.count {
                    let actualAudio = probed.audioTracks[index]
                    let expCodec = expectedAudio.codecName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let actCodec = actualAudio.codecName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !expCodec.isEmpty && !actCodec.isEmpty && expCodec != actCodec {
                        failures.append("Audio track #\(index + 1) codec changed from \(expCodec) to \(actCodec).")
                    }
                }
                details.append("Audio streams: \(probed.audioTracks.count)")
            }
        } else {
            details.append("Video: \(probed.videoCodec ?? "present") · Audio streams: \(probed.audioTracks.count)")
        }

        if failures.isEmpty {
            return MasterVerificationCheckResult(
                kind: .streamsIntact,
                outcome: .passed,
                summary: "Video and \(probed.audioTracks.count) audio stream\(probed.audioTracks.count == 1 ? "" : "s") intact.",
                details: details
            )
        }
        return MasterVerificationCheckResult(
            kind: .streamsIntact,
            outcome: .failed,
            summary: failures.joined(separator: " "),
            details: failures
        )
    }

    private static func checkDuration(
        expectation: MasterVerificationExpectation,
        probed: MasterProbeEvidence
    ) -> MasterVerificationCheckResult {
        guard probed.durationSeconds > 0 else {
            return MasterVerificationCheckResult(
                kind: .durationMatches,
                outcome: .failed,
                summary: "Staged MKV reported zero or unreadable duration."
            )
        }
        guard let sourceDuration = expectation.sourceVideoInfo?.durationSeconds, sourceDuration > 0 else {
            return MasterVerificationCheckResult(
                kind: .durationMatches,
                outcome: .passed,
                summary: String(format: "Container duration %.2f s.", probed.durationSeconds)
            )
        }
        let delta = abs(probed.durationSeconds - sourceDuration)
        if delta > expectation.durationToleranceSeconds {
            return MasterVerificationCheckResult(
                kind: .durationMatches,
                outcome: .failed,
                summary: String(
                    format: "Container duration %.2f s differs from source %.2f s by %.2f s (limit %.2f s).",
                    probed.durationSeconds, sourceDuration, delta, expectation.durationToleranceSeconds
                )
            )
        }
        return MasterVerificationCheckResult(
            kind: .durationMatches,
            outcome: .passed,
            summary: String(format: "Duration %.2f s matches source (Δ %.2f s).", probed.durationSeconds, delta)
        )
    }

    private static func checkSubtitleTracks(
        expectation: MasterVerificationExpectation,
        probed: MasterProbeEvidence
    ) -> MasterVerificationCheckResult {
        guard !expectation.expectedSubtitleTracks.isEmpty else {
            return MasterVerificationCheckResult(
                kind: .subtitleTracks,
                outcome: .skipped,
                summary: "No new subtitle tracks expected."
            )
        }

        // Both muxers map original subtitle streams first. Metadata can be identical
        // across releases, so only the appended suffix can satisfy the new tracks.
        let originalCount = expectation.sourceSubtitleTracks.count
        let expectedCount = originalCount + expectation.expectedSubtitleTracks.count
        guard probed.subtitleTracks.count == expectedCount else {
            return MasterVerificationCheckResult(
                kind: .subtitleTracks, outcome: .failed,
                summary: "Expected \(originalCount) original and \(expectation.expectedSubtitleTracks.count) appended subtitle tracks. Found \(probed.subtitleTracks.count) total."
            )
        }
        var available = Array(probed.subtitleTracks.dropFirst(originalCount))
        var failures: [String] = []
        var matchedDetails: [String] = []

        for expected in expectation.expectedSubtitleTracks {
            let expectedLang = ISO639Language.canonical(expected.languageCode) ?? expected.languageCode.lowercased()
            let expectedTitle = expected.title.trimmingCharacters(in: .whitespacesAndNewlines)

            // Match strictly on language + title + default/forced flags, preferring newly appended tracks from the tail.
            if let exactIndex = available.lastIndex(where: { track in
                let actualLang = ISO639Language.canonical(track.languageCode) ?? (track.languageCode ?? "").lowercased()
                let actualTitle = (track.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let titleOK = expectedTitle.isEmpty || actualTitle.caseInsensitiveCompare(expectedTitle) == .orderedSame
                return actualLang == expectedLang
                    && titleOK
                    && track.isDefault == expected.isDefault
                    && track.isForced == expected.isForced
            }) {
                let matched = available.remove(at: exactIndex)
                matchedDetails.append("\(expectedLang) “\(matched.title ?? expectedTitle)” (default=\(matched.isDefault), forced=\(matched.isForced))")
            } else {
                // Diagnose closest mismatch to give a clear failure reason.
                let langMatches = available.filter {
                    (ISO639Language.canonical($0.languageCode) ?? ($0.languageCode ?? "").lowercased()) == expectedLang
                }
                if langMatches.isEmpty {
                    failures.append("Missing expected subtitle track [\(expectedLang)] “\(expectedTitle)”.")
                } else {
                    let foundDesc = langMatches.map {
                        "“\($0.title ?? "")” (default=\($0.isDefault), forced=\($0.isForced))"
                    }.joined(separator: ", ")
                    failures.append("Subtitle track [\(expectedLang)] metadata/flags mismatch: expected “\(expectedTitle)” (default=\(expected.isDefault), forced=\(expected.isForced)); found \(foundDesc).")
                }
            }
        }

        if failures.isEmpty {
            return MasterVerificationCheckResult(
                kind: .subtitleTracks,
                outcome: .passed,
                summary: "\(expectation.expectedSubtitleTracks.count) expected subtitle track\(expectation.expectedSubtitleTracks.count == 1 ? "" : "s") verified.",
                details: matchedDetails
            )
        }
        return MasterVerificationCheckResult(
            kind: .subtitleTracks,
            outcome: .failed,
            summary: failures.joined(separator: " "),
            details: failures
        )
    }

    private static func checkFontAttachments(
        expectation: MasterVerificationExpectation,
        probed: MasterProbeEvidence
    ) -> MasterVerificationCheckResult {
        let expected = expectation.expectedFontAttachmentFilenames
            .map { URL(fileURLWithPath: $0).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !expected.isEmpty else {
            return MasterVerificationCheckResult(
                kind: .fontAttachments,
                outcome: .skipped,
                summary: "No font attachments planned."
            )
        }
        let presentLower = Set(probed.attachmentFilenames.map {
            URL(fileURLWithPath: $0).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
        let missing = expected.filter { !presentLower.contains($0.lowercased()) }
        if missing.isEmpty {
            return MasterVerificationCheckResult(
                kind: .fontAttachments,
                outcome: .passed,
                summary: "All \(expected.count) expected font attachment\(expected.count == 1 ? "" : "s") present.",
                details: expected
            )
        }
        return MasterVerificationCheckResult(
            kind: .fontAttachments,
            outcome: .failed,
            summary: "Missing \(missing.count) expected font attachment\(missing.count == 1 ? "" : "s"): \(missing.joined(separator: ", ")).",
            details: missing
        )
    }

    private static func checkChapters(
        expectation: MasterVerificationExpectation,
        probed: MasterProbeEvidence
    ) -> MasterVerificationCheckResult {
        if expectation.expectedChapters.isEmpty {
            let sourceCount = expectation.sourceVideoInfo?.chapters.count ?? 0
            if sourceCount > 0 {
                if probed.chapters.count == sourceCount {
                    return MasterVerificationCheckResult(
                        kind: .chapters,
                        outcome: .passed,
                        summary: "Preserved \(sourceCount) original chapter\(sourceCount == 1 ? "" : "s")."
                    )
                }
                return MasterVerificationCheckResult(
                    kind: .chapters,
                    outcome: .failed,
                    summary: "Original chapter count changed from \(sourceCount) to \(probed.chapters.count)."
                )
            }
            return MasterVerificationCheckResult(
                kind: .chapters,
                outcome: .skipped,
                summary: "No chapters planned."
            )
        }

        let expected = ChapterMetadataEngine.normalizeChapters(expectation.expectedChapters)
        guard probed.chapters.count == expected.count else {
            return MasterVerificationCheckResult(
                kind: .chapters,
                outcome: .failed,
                summary: "Expected \(expected.count) chapter\(expected.count == 1 ? "" : "s"), found \(probed.chapters.count)."
            )
        }

        var mismatches: [String] = []
        for (idx, pair) in zip(expected, probed.chapters).enumerated() {
            let (exp, act) = pair
            let delta = abs(act.startMs - exp.startMs)
            if delta > expectation.chapterToleranceMs {
                mismatches.append("Chapter \(idx + 1) (“\(exp.title)”) start drifted by \(delta) ms.")
            }
            let expTitle = exp.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let actTitle = act.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !expTitle.isEmpty && !actTitle.isEmpty && expTitle != actTitle {
                mismatches.append("Chapter \(idx + 1) title mismatch: expected “\(expTitle)”, found “\(actTitle)”.")
            }
        }
        if mismatches.isEmpty {
            return MasterVerificationCheckResult(
                kind: .chapters,
                outcome: .passed,
                summary: "Verified \(expected.count) chapter\(expected.count == 1 ? "" : "s") and timestamps."
            )
        }
        return MasterVerificationCheckResult(
            kind: .chapters,
            outcome: .failed,
            summary: mismatches.joined(separator: " "),
            details: mismatches
        )
    }

    private static func checkCueBounds(
        expectation: MasterVerificationExpectation,
        probed: MasterProbeEvidence
    ) -> MasterVerificationCheckResult {
        guard expectation.maxCueEndMs > 0 else {
            return MasterVerificationCheckResult(
                kind: .cueTimingBounds,
                outcome: .skipped,
                summary: "No subtitle cue timings supplied."
            )
        }
        guard probed.durationSeconds > 0 else {
            return MasterVerificationCheckResult(
                kind: .cueTimingBounds,
                outcome: .failed,
                summary: "Cannot verify cue end bounds without valid container duration."
            )
        }
        let durationMs = Int((probed.durationSeconds * 1_000.0).rounded())
        if expectation.maxCueEndMs > durationMs + expectation.cueEndToleranceMs {
            let overflowMs = expectation.maxCueEndMs - durationMs
            return MasterVerificationCheckResult(
                kind: .cueTimingBounds,
                outcome: .failed,
                summary: "Subtitle cue extends \(overflowMs) ms past video duration (\(ChapterMetadataEngine.formatTimestampMs(expectation.maxCueEndMs)) > \(ChapterMetadataEngine.formatTimestampMs(durationMs)))."
            )
        }
        return MasterVerificationCheckResult(
            kind: .cueTimingBounds,
            outcome: .passed,
            summary: "All subtitle cues finish within container duration (\(ChapterMetadataEngine.formatTimestampMs(expectation.maxCueEndMs)) ≤ \(ChapterMetadataEngine.formatTimestampMs(durationMs)))."
        )
    }

    private static func checkRenderedSubtitles(
        expectation: MasterVerificationExpectation,
        renderResults: [MasterASSRenderProbeResult]
    ) -> MasterVerificationCheckResult {
        guard !expectation.assRenderChecks.isEmpty else {
            return MasterVerificationCheckResult(
                kind: .renderedSubtitles,
                outcome: .skipped,
                summary: "No ASS scripts included for frame rendering."
            )
        }
        guard renderResults.map(\.label).sorted() == expectation.assRenderChecks.map(\.label).sorted() else {
            return MasterVerificationCheckResult(
                kind: .renderedSubtitles,
                outcome: .failed,
                summary: "Missing or unexpected ASS frame rasterization results."
            )
        }
        let failed = renderResults.filter { !$0.passed || $0.sampledFrameCount == 0 }
        if failed.isEmpty {
            let totalFrames = renderResults.reduce(0) { $0 + $1.sampledFrameCount }
            return MasterVerificationCheckResult(
                kind: .renderedSubtitles,
                outcome: .passed,
                summary: "Rasterized \(totalFrames) representative frame\(totalFrames == 1 ? "" : "s") across \(renderResults.count) ASS script\(renderResults.count == 1 ? "" : "s").",
                details: renderResults.map { "\($0.label): \($0.sampledFrameCount) frames OK" }
            )
        }
        let reasons = failed.map { "\($0.label): \($0.errorMessage ?? "Fatal libass rasterization failure.")" }
        return MasterVerificationCheckResult(
            kind: .renderedSubtitles,
            outcome: .failed,
            summary: reasons.joined(separator: " "),
            details: reasons
        )
    }

    private static func checkAudioQC(
        expectation: MasterVerificationExpectation,
        audioQC: AudioQCSummary?,
        error: String?
    ) -> MasterVerificationCheckResult {
        guard expectation.runAudioQC else {
            return MasterVerificationCheckResult(
                kind: .audioQC,
                outcome: .skipped,
                summary: "Read-only AudioQC not enabled."
            )
        }
        if let error {
            return MasterVerificationCheckResult(
                kind: .audioQC,
                outcome: .failed,
                summary: "AudioQC inspection failed: \(error)"
            )
        }
        guard let audioQC else {
            return MasterVerificationCheckResult(
                kind: .audioQC,
                outcome: .failed,
                summary: "AudioQC produced no measurements."
            )
        }
        var details: [String] = [audioQC.compactMetricsLabel]
        details.append(contentsOf: audioQC.layoutDiagnostics)
        for ch in audioQC.channels where ch.clippingCount > 0 || ch.truePeakOverCount > 0 || ch.silenceSpanCount > 0 {
            var chParts: [String] = []
            if ch.clippingCount > 0 { chParts.append("\(ch.clippingCount) clipped sample\(ch.clippingCount == 1 ? "" : "s")") }
            if ch.truePeakOverCount > 0 { chParts.append("\(ch.truePeakOverCount) true-peak over\(ch.truePeakOverCount == 1 ? "" : "s")") }
            if ch.silenceSpanCount > 0 { chParts.append(String(format: "%d silence span(s) (%.1f s)", ch.silenceSpanCount, ch.totalSilenceSeconds)) }
            details.append("\(ch.speaker): \(chParts.joined(separator: ", "))")
        }
        return MasterVerificationCheckResult(
            kind: .audioQC,
            outcome: audioQC.hasAdvisoryDiagnostics ? .warning : .passed,
            summary: audioQC.compactMetricsLabel,
            details: details
        )
    }
}

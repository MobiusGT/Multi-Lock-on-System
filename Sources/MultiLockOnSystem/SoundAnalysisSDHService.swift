import AVFoundation
import CoreMedia
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SoundAnalysis
import Synchronization

// MARK: - 12-21a On-Device Apple SoundAnalysis over PsychoFrame v0.4.2 streamPCM

nonisolated enum SoundAnalysisSDHError: Error, LocalizedError, Sendable {
    case mediaUnavailable(String)
    case audioFormatUnavailable
    case analysisFailed(String)

    var errorDescription: String? {
        switch self {
        case .mediaUnavailable(let detail): detail
        case .audioFormatUnavailable: "Could not initialize 16 kHz mono float PCM buffer for SoundAnalysis."
        case .analysisFailed(let detail): "On-device sound analysis failed: \(detail)"
        }
    }
}

/// Thread-safe `SNResultsObserving` collector synchronized via Swift `Mutex`.
private nonisolated final class SoundAnalysisResultCollector: NSObject, SNResultsObserving, @unchecked Sendable {
    private struct State {
        var observations: [RawSoundEventObservation] = []
        var failureMessage: String? = nil
    }

    private let state = Mutex(State())
    private let audioOffsetMs: Int
    private let minimumConfidence: Double

    init(audioOffsetMs: Int, minimumConfidence: Double) {
        self.audioOffsetMs = audioOffsetMs
        self.minimumConfidence = minimumConfidence
        super.init()
    }

    nonisolated func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let classificationResult = result as? SNClassificationResult else { return }
        let range = classificationResult.timeRange
        let startSec = range.start.seconds
        let durSec = range.duration.seconds
        guard startSec.isFinite, durSec.isFinite, durSec > 0 else { return }

        let startMs = max(0, Int((startSec * 1000.0).rounded()) + audioOffsetMs)
        let endMs = max(startMs + 1, Int(((startSec + durSec) * 1000.0).rounded()) + audioOffsetMs)

        // Retain top sound classifications clearing the confidence floor.
        var batch: [RawSoundEventObservation] = []
        for item in classificationResult.classifications where item.confidence >= minimumConfidence {
            batch.append(
                RawSoundEventObservation(
                    startMs: startMs,
                    endMs: endMs,
                    identifier: item.identifier,
                    confidence: item.confidence
                )
            )
            if batch.count >= 4 { break }
        }
        guard !batch.isEmpty else { return }

        state.withLock { st in
            st.observations.append(contentsOf: batch)
        }
    }

    nonisolated func request(_ request: SNRequest, didFailWithError error: Error) {
        state.withLock { st in
            if st.failureMessage == nil {
                st.failureMessage = error.localizedDescription
            }
        }
    }

    nonisolated func requestDidComplete(_ request: SNRequest) {}

    nonisolated func snapshot() -> (observations: [RawSoundEventObservation], failureMessage: String?) {
        state.withLock { ($0.observations, $0.failureMessage) }
    }
}

/// Streams mono float PCM via `PsychoFrameTools.streamPCM` into Apple's on-device `SoundAnalysis`
/// (`SNAudioStreamAnalyzer` + `SNClassifySoundRequest(.version1)`), keeping peak RAM low and
/// honoring cooperative task cancellation.
nonisolated struct SoundAnalysisSDHService: SoundEventClassifierProtocol, Sendable {
    static let targetSampleRate = 16_000
    static let chunkFrameCount = 8_192

    let minimumConfidence: Double

    init(minimumConfidence: Double = SoundEventPostProcessorOptions.default.minimumConfidence) {
        self.minimumConfidence = minimumConfidence
    }

    @concurrent
    func classify(
        mediaURL: URL,
        audioTrackIndex: Int? = nil,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [RawSoundEventObservation] {
        try await Self.classify(
            source: .file(mediaURL),
            audioTrackIndex: audioTrackIndex,
            minimumConfidence: minimumConfidence,
            onProgress: onProgress
        )
    }

    @concurrent
    static func classify(
        source: MediaSource,
        audioTrackIndex: Int? = nil,
        minimumConfidence: Double = SoundEventPostProcessorOptions.default.minimumConfidence,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [RawSoundEventObservation] {
        try Task.checkCancellation()
        if case .file(let url) = source, !FileManager.default.fileExists(atPath: url.path) {
            throw SoundAnalysisSDHError.mediaUnavailable("Media file is offline or missing at \(url.lastPathComponent).")
        }

        let probe = try await PsychoFrameTools.probe(source)
        try Task.checkCancellation()

        let durationSeconds = max(1.0, probe.duration.map { PsychoFrameWaveformSlicer.seconds(from: $0) } ?? 1.0)
        let resolvedContainerStreamIndex: Int? = {
            guard let ordinal = audioTrackIndex else { return nil }
            let audioStreams = probe.audioTracks
            if audioStreams.indices.contains(ordinal) {
                return audioStreams[ordinal].streamIndex
            }
            if let direct = audioStreams.first(where: { $0.streamIndex == ordinal }) {
                return direct.streamIndex
            }
            return nil
        }()

        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(targetSampleRate),
            channels: 1,
            interleaved: false
        ) else {
            throw SoundAnalysisSDHError.audioFormatUnavailable
        }

        let request = PCMExtractionRequest(
            source: source,
            audioTrackIndex: resolvedContainerStreamIndex,
            timeRange: nil,
            targetSampleRate: targetSampleRate,
            channelLayout: .mono,
            sampleFormat: .float32,
            chunkFrameCount: chunkFrameCount
        )

        var analyzer: SNAudioStreamAnalyzer?
        var collector: SoundAnalysisResultCollector?
        var frameCursor: AVAudioFramePosition = 0

        for try await chunk in PsychoFrameTools.streamPCM(request) {
            try Task.checkCancellation()

            guard case .float32(let floats) = chunk.samples, !floats.isEmpty else { continue }

            if analyzer == nil {
                // Align raw container audio PTS against probe.startTime so SDH timestamps match normalized 0-based timeline.
                let offsetMs = PsychoFrameWaveformSlicer.audioOffsetMs(
                    peaksStartTime: chunk.startTime,
                    probeStartTime: probe.startTime
                )
                let newCollector = SoundAnalysisResultCollector(
                    audioOffsetMs: offsetMs,
                    minimumConfidence: max(0.35, minimumConfidence * 0.85)
                )
                let classifyRequest = try SNClassifySoundRequest(classifierIdentifier: .version1)
                classifyRequest.windowDuration = CMTime(seconds: 1.0, preferredTimescale: 600)
                classifyRequest.overlapFactor = 0.5

                let newAnalyzer = SNAudioStreamAnalyzer(format: format)
                try newAnalyzer.add(classifyRequest, withObserver: newCollector)
                analyzer = newAnalyzer
                collector = newCollector
            }

            let frameCount = AVAudioFrameCount(floats.count)
            guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
                  let channelPtr = pcmBuffer.floatChannelData?[0]
            else {
                throw SoundAnalysisSDHError.audioFormatUnavailable
            }
            pcmBuffer.frameLength = frameCount
            floats.withUnsafeBufferPointer { src in
                if let base = src.baseAddress {
                    channelPtr.update(from: base, count: floats.count)
                }
            }

            analyzer?.analyze(pcmBuffer, atAudioFramePosition: frameCursor)
            frameCursor += AVAudioFramePosition(frameCount)

            let elapsedSec = Double(frameCursor) / Double(targetSampleRate)
            onProgress?(min(0.96, max(0.0, elapsedSec / durationSeconds)))
        }

        try Task.checkCancellation()
        analyzer?.completeAnalysis()
        onProgress?(1.0)

        guard let snapshot = collector?.snapshot() else {
            return []
        }
        if let failure = snapshot.failureMessage, snapshot.observations.isEmpty {
            throw SoundAnalysisSDHError.analysisFailed(failure)
        }
        return snapshot.observations
    }

    /// End-to-end helper running `classify(...)` and coalescing into reviewable `[SoundEventCue]`s.
    @concurrent
    static func scanSDHEvents(
        source: MediaSource,
        audioTrackIndex: Int? = nil,
        existingCues: [ExistingCueTextWindow],
        options: SoundEventPostProcessorOptions = .default,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [SoundEventCue] {
        let raw = try await classify(
            source: source,
            audioTrackIndex: audioTrackIndex,
            minimumConfidence: options.minimumConfidence,
            onProgress: onProgress
        )
        try Task.checkCancellation()
        return SoundEventPostProcessor.process(
            observations: raw,
            existingCues: existingCues,
            options: options
        )
    }
}

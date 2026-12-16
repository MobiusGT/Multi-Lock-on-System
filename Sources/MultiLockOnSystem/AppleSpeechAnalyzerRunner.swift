import AVFAudio
import CoreMedia
import Foundation
import MultiLockOnSystemKit
import Speech

nonisolated enum AppleSpeechAnalyzerRunner {
    // A framework query can outlive its caller. Stop waiting without treating a timeout as evidence.
    @concurrent
    static func inventory() async -> SpeechInventory? {
        let (stream, continuation) = AsyncStream<SpeechInventory>.makeStream()
        let query = Task {
            guard SpeechTranscriber.isAvailable else {
                continuation.finish()
                return
            }
            async let supported = SpeechTranscriber.supportedLocales
            async let installed = SpeechTranscriber.installedLocales
            let snapshot = await SpeechInventory(supported: supported, installed: installed)
            if !Task.isCancelled { continuation.yield(snapshot) }
            continuation.finish()
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            continuation.finish()
        }
        defer {
            query.cancel()
            timeout.cancel()
        }
        for await snapshot in stream { return snapshot }
        return nil
    }

    private static func transcriber(_ identifier: String) -> SpeechTranscriber {
        SpeechTranscriber(locale: Locale(identifier: identifier), transcriptionOptions: [],
                          reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    @concurrent
    static func download(_ identifier: String, progress: @Sendable (Progress) async -> Void) async throws {
        try Task.checkCancellation()
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber(identifier)]) else { return }
        await progress(request.progress)
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await request.downloadAndInstall()
        } onCancel: {
            request.progress.cancel()
        }
    }

    static func segment(text: AttributedString, range: CMTimeRange, language: String) -> CachedSTTSegment? {
        func milliseconds(_ time: CMTime) -> Int? {
            guard time.isNumeric else { return nil }
            return Int(exactly: time.convertScale(1_000, method: .roundHalfAwayFromZero).value)
        }
        let line = String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, let start = milliseconds(range.start), let end = milliseconds(range.end),
              start >= 0, end > start else { return nil }
        let words = text.runs.compactMap { run -> STTWordTimestamp? in
            guard let timing = run.audioTimeRange, let from = milliseconds(timing.start),
                  let to = milliseconds(timing.end), from >= 0, to > from else { return nil }
            let word = String(text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
            return word.isEmpty ? nil : STTWordTimestamp(word: word, startMs: from, endMs: to)
        }
        return CachedSTTSegment(startMs: start, endMs: end, language: language, text: line,
                                words: words.isEmpty ? nil : words)
    }

    @concurrent
    static func transcribe(_ file: URL, locale: String,
                           progress: @Sendable (Stage15ProgressUpdate) -> Void) async throws -> [CachedSTTSegment] {
        let check = await inventory()?.check(locale)
        try Task.checkCancellation()
        guard check?.status.isReady == true else {
            throw Stage15RunnerError.unsupportedLocalModel(check?.detail ?? "Test Engine to verify the speech model for \(locale).")
        }
        let module = transcriber(locale)
        let analyzer = SpeechAnalyzer(modules: [module])
        return try await withTaskCancellationHandler {
            do {
                let audio = try AVAudioFile(forReading: file)
                let duration = Double(audio.length) / audio.processingFormat.sampleRate
                var segments: [CachedSTTSegment] = []
                let results = module.results
                try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
                for try await result in results where result.isFinal {
                    try Task.checkCancellation()
                    guard let item = segment(text: result.text, range: result.range, language: locale) else { continue }
                    segments.append(item)
                    progress(.init(fraction: 0.15 + 0.84 * result.range.end.seconds / max(1, duration),
                                   message: "Transcribing \(locale) on this Mac · \(segments.count) segments"))
                }
                try Task.checkCancellation()
                return segments
            } catch {
                await analyzer.cancelAndFinishNow()
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}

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

    static func offsetSegment(
        _ seg: CachedSTTSegment,
        by windowStartMs: Int,
        windowEndMs: Int,
        windowIndex: Int
    ) -> CachedSTTSegment {
        let low = max(0, windowStartMs)
        let high = max(low, windowEndMs)
        let mappedStart = min(high, max(low, seg.startMs + low))
        let mappedEnd = min(high, max(mappedStart, seg.endMs + low))
        let mappedWords = seg.words?.map { word in
            let wStart = min(high, max(low, word.startMs + low))
            let wEnd = min(high, max(wStart, word.endMs + low))
            return STTWordTimestamp(word: word.word, startMs: wStart, endMs: wEnd, confidence: word.confidence)
        }
        return CachedSTTSegment(
            id: seg.id,
            startMs: mappedStart,
            endMs: mappedEnd,
            language: seg.language,
            text: seg.text,
            romanized: seg.romanized,
            words: mappedWords,
            speakerLabel: seg.speakerLabel,
            primaryDialogueText: seg.primaryDialogueText,
            mossDialogueText: seg.mossDialogueText,
            reconciliationSource: seg.reconciliationSource,
            reconciliationNote: seg.reconciliationNote,
            windowIndex: windowIndex
        )
    }

    @concurrent
    static func transcribeWindows(
        _ file: URL,
        windows: [Stage15SubtitleWindow],
        locale: String,
        progress: @Sendable (Stage15ProgressUpdate) -> Void
    ) async throws -> [CachedSTTSegment] {
        guard !windows.isEmpty else {
            return try await transcribe(file, locale: locale, progress: progress)
        }
        let check = await inventory()?.check(locale)
        try Task.checkCancellation()
        guard check?.status.isReady == true else {
            throw Stage15RunnerError.unsupportedLocalModel(check?.detail ?? "Test Engine to verify the speech model for \(locale).")
        }
        let scratch = FileManager.default.temporaryDirectory
            .appending(path: "mls-apple-stt-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        var allSegments: [CachedSTTSegment] = []
        let total = windows.count
        var lastFraction = 0.15

        for (idx, window) in windows.enumerated() {
            try Task.checkCancellation()
            let sliceURL = scratch.appending(path: String(format: "window_%04d.wav", window.windowIndex))
            guard let actual = try AudioTrackExtractor.slicePCM16Wave(
                from: file,
                startMs: window.startMs,
                endMs: window.endMs,
                to: sliceURL
            ) else { continue }
            defer { try? FileManager.default.removeItem(at: sliceURL) }

            let baseFraction = max(lastFraction, 0.15 + 0.84 * Double(idx) / Double(total))
            lastFraction = baseFraction
            progress(.init(
                fraction: baseFraction,
                message: "Transcribing subtitle window \(idx + 1) / \(total) (\(locale))…"
            ))

            let module = transcriber(locale)
            let analyzer = SpeechAnalyzer(modules: [module])
            let windowSegments: [CachedSTTSegment] = try await withTaskCancellationHandler {
                do {
                    let audio = try AVAudioFile(forReading: sliceURL)
                    var local: [CachedSTTSegment] = []
                    let results = module.results
                    try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
                    for try await result in results where result.isFinal {
                        try Task.checkCancellation()
                        guard let item = segment(text: result.text, range: result.range, language: locale) else { continue }
                        local.append(offsetSegment(item, by: actual.actualStartMs, windowEndMs: actual.actualEndMs, windowIndex: window.windowIndex))
                    }
                    try Task.checkCancellation()
                    return local
                } catch {
                    await analyzer.cancelAndFinishNow()
                    try Task.checkCancellation()
                    throw error
                }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
            allSegments.append(contentsOf: windowSegments)
            let doneFraction = max(lastFraction, 0.15 + 0.84 * Double(idx + 1) / Double(total))
            lastFraction = doneFraction
            progress(.init(
                fraction: doneFraction,
                message: "Transcribed subtitle window \(idx + 1) / \(total) · \(allSegments.count) segments"
            ))
        }
        return allSegments.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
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

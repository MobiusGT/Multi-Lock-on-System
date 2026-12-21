import Foundation
import Testing
@testable import MultiLockOnSystem

struct Stage1VisionFallbackTests {
    /// The error macOS reports when the Neural Engine model is purged before Vision loads it.
    private static let coldCache = NSError(
        domain: "TextRecognition.CRImageReaderError", code: 13,
        userInfo: [NSLocalizedDescriptionKey: "E5RT create_precompiled_compute_operation failed (Code: 13)"]
    )

    private final class Trace {
        var steps: [String] = []
        var isCancelled = false
    }

    private func recognize(
        _ trace: Trace, perform: (VisionTextCompute) throws -> String
    ) throws -> String {
        try VisionTextRecovery.recognize(
            isCancelled: { trace.isCancelled },
            resetModelCache: { trace.steps.append("reset") },
            perform: { compute in
                trace.steps.append(compute == .cpuOnly ? "cpu" : "automatic")
                return try perform(compute)
            }
        )
    }

    @Test func healthyRequestRunsOnce() throws {
        let trace = Trace()
        #expect(try recognize(trace) { _ in "GN RELAYS ONLINE" } == "GN RELAYS ONLINE")
        #expect(trace.steps == ["automatic"])
    }

    @Test func coldCacheErrorRebuildsCacheThenReadsOnCPU() throws {
        let trace = Trace()
        let text = try recognize(trace) { compute in
            if compute == .automatic { throw Self.coldCache }
            return "GN RELAYS ONLINE"
        }
        #expect(text == "GN RELAYS ONLINE")
        #expect(trace.steps == ["automatic", "reset", "cpu"])
    }

    @Test func trulyBlankFrameIsNotAnError() throws {
        let trace = Trace()
        #expect(try recognize(trace) { _ in "" } == "")
        #expect(trace.steps == ["automatic"])
    }

    @Test func failureOfBothAttemptsIsExplicit() throws {
        let trace = Trace()
        let error = #expect(throws: Stage1RunnerError.self) {
            try recognize(trace) { _ in throw Self.coldCache }
        }
        #expect(trace.steps == ["automatic", "reset", "cpu"])
        let message = try #require(error?.errorDescription)
        #expect(message.contains("TextRecognition.CRImageReaderError 13"))
        #expect(message.contains("could not read text"))
    }

    @Test func cancellationNeverStartsAnotherAttempt() {
        let before = Trace()
        before.isCancelled = true
        #expect(throws: CancellationError.self) { try recognize(before) { _ in "unused" } }
        #expect(before.steps.isEmpty)

        let during = Trace()
        #expect(throws: CancellationError.self) {
            try recognize(during) { _ in
                during.isCancelled = true
                throw Self.coldCache
            }
        }
        #expect(during.steps == ["automatic"])

        let thrown = Trace()
        #expect(throws: CancellationError.self) { try recognize(thrown) { _ in throw CancellationError() } }
        #expect(thrown.steps == ["automatic"])
    }

    @Test func runKeepsFirstFailureAndIgnoresCancellation() throws {
        let failure = Stage1VisionFailure()
        #expect(failure.capture { "text" } == "text")
        #expect(failure.capture { () throws -> String in throw CancellationError() } == nil)
        #expect(!failure.hasFailed)
        try failure.check()

        #expect(failure.capture { () throws -> String in throw Stage1RunnerError.textRecognitionFailed("first") } == nil)
        #expect(failure.capture { () throws -> String in throw Stage1RunnerError.textRecognitionFailed("second") } == nil)
        #expect(failure.hasFailed)
        let error = #expect(throws: Stage1RunnerError.self) { try failure.check() }
        #expect(error?.errorDescription?.contains("first") == true)
    }
}

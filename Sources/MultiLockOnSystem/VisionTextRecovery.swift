import CoreML
import Foundation
import os
import Vision

/// Compute devices one Vision text recognition attempt may use.
nonisolated enum VisionTextCompute: Sendable, Equatable {
    case automatic
    case cpuOnly
}

/// Retries a failed `VNRecognizeTextRequest` once, on the CPU, before reporting an error.
///
/// Vision compiles its accurate text models for the Neural Engine on first use and keeps them in this
/// app's `com.apple.e5rt.e5bundlecache`. macOS purges that cache when disk space runs low, even between
/// compiling and loading (`E5RT ... Code: 13`). Vision then reuses the broken model for every later
/// request with the same compute devices. A CPU request loads its own model, and the damaged cache must
/// be removed first or that model fails to load too.
nonisolated enum VisionTextRecovery {
    private static let logger = Logger(subsystem: "com.mobiusgt.multi-lock-on-system", category: "vision")
    private static let didResetModelCache = OSAllocatedUnfairLock(initialState: false)

    /// `perform` must build a new request for each attempt. Cancellation never starts another attempt.
    static func recognize<Output>(
        isCancelled: () -> Bool = { Task.isCancelled },
        resetModelCache: () -> Void = { resetModelCacheOnce() },
        perform: (VisionTextCompute) throws -> Output
    ) throws -> Output {
        guard !isCancelled() else { throw CancellationError() }
        do {
            return try perform(.automatic)
        } catch {
            guard !isCancelled(), !(error is CancellationError) else { throw CancellationError() }
            resetModelCache()
        }
        Stage1Pulse.current?.modelReloads()
        guard !isCancelled() else { throw CancellationError() }
        do {
            return try perform(.cpuOnly)
        } catch {
            guard !isCancelled(), !(error is CancellationError) else { throw CancellationError() }
            let failure = error as NSError
            logger.error("Text recognition failed on every device: \(failure.domain, privacy: .public) \(failure.code)")
            throw Stage1RunnerError.textRecognitionFailed("\(failure.domain) \(failure.code)")
        }
    }

    /// Replaces the deprecated `usesCPUOnly` flag.
    static func apply(_ compute: VisionTextCompute, to request: VNRequest) throws {
        guard compute == .cpuOnly else { return }
        for (stage, devices) in try request.supportedComputeStageDevices {
            let cpu = devices.first { if case .cpu = $0 { true } else { false } }
            if let cpu { request.setComputeDevice(cpu, for: stage) }
        }
    }

    /// Runs once per launch, inside the lock, so parallel frames never delete a model that another
    /// frame's CPU attempt is loading.
    private static func resetModelCacheOnce() {
        didResetModelCache.withLock { didReset in
            guard !didReset else { return }
            didReset = true
            logger.warning("Vision text model failed to load. Rebuilding its cache and retrying on the CPU.")
            guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
            let owner = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
            try? FileManager.default.removeItem(at: caches.appending(path: "\(owner)/com.apple.e5rt.e5bundlecache"))
        }
    }
}

/// Keeps the first unrecovered Vision error of a Stage 1 run, so frame work that cannot throw still
/// fails the run instead of passing off an unread frame as blank.
nonisolated final class Stage1VisionFailure: Sendable {
    private let first = OSAllocatedUnfairLock<(any Error)?>(initialState: nil)

    var hasFailed: Bool { first.withLock { $0 != nil } }

    func capture<Output>(_ body: () throws -> Output) -> Output? {
        do {
            return try body()
        } catch is CancellationError {
            return nil
        } catch {
            first.withLock { if $0 == nil { $0 = error } }
            return nil
        }
    }

    /// Like `capture`, for a request that first waits for a permit.
    func capture<Output>(_ permits: AsyncPermits, _ body: () throws -> Output) async -> Output? {
        do {
            return try await permits.withPermit(body)
        } catch is CancellationError {
            return nil
        } catch {
            first.withLock { if $0 == nil { $0 = error } }
            return nil
        }
    }

    func check() throws {
        if let error = first.withLock({ $0 }) { throw error }
    }
}

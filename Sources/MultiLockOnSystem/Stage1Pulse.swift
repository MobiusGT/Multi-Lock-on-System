import Foundation
import MultiLockOnSystemKit
import os

/// Proof of life for long Stage 1 work. Loops that decode or read without new numbers to show call `beat()`,
/// which repeats the last progress update, so the watchdog only trips when nothing moves at all.
///
/// The current pulse is a task-local value, so every decode loop of a run reaches it, also in child tasks.
nonisolated final class Stage1Pulse: Sendable {
    @TaskLocal static var current: Stage1Pulse?

    private static let interval = Duration.milliseconds(80)
    private let state = OSAllocatedUnfairLock<(last: Stage1ProgressUpdate?, sentAt: ContinuousClock.Instant)>(
        initialState: (nil, .now)
    )
    private let report: @Sendable (Stage1ProgressUpdate) -> Void

    init(_ report: @escaping @Sendable (Stage1ProgressUpdate) -> Void) { self.report = report }

    func send(_ update: Stage1ProgressUpdate) {
        state.withLock { $0 = (update, .now) }
        report(update)
    }

    func beat() { resend(.progress, after: Self.interval) }

    /// Vision failed on the Neural Engine and now loads its model for the CPU, which can take a minute.
    func modelReloads() { resend(.modelReload, after: .zero) }

    private func resend(_ event: Stage1Watchdog.Event, after interval: Duration) {
        let due = state.withLock { state -> Stage1ProgressUpdate? in
            guard let last = state.last, .now - state.sentAt >= interval else { return nil }
            state.sentAt = .now
            return last
        }
        guard let due else { return }
        report(Stage1ProgressUpdate(
            scannedFrames: due.scannedFrames, totalFrames: due.totalFrames, fraction: due.fraction,
            message: due.message, watchdogEvent: event
        ))
    }
}

/// Limits how many tasks do something at once. A task that has to wait suspends, so it never holds a thread.
nonisolated final class AsyncPermits: Sendable {
    private struct State {
        var free: Int
        var waiting: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ count: Int) { state = OSAllocatedUnfairLock(initialState: State(free: max(1, count))) }

    /// Runs `body` with a permit. Throws `CancellationError` when the task is canceled while it waits.
    func withPermit<Output>(_ body: () throws -> Output) async throws -> Output {
        try await acquire()
        defer { release() }
        return try body()
    }

    private func acquire() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                // The canceled flag is read under the lock, so `onCancel` always finds a task that it has to wake.
                let answer: Result<Void, any Error>? = state.withLock { state in
                    if Task.isCancelled { return .failure(CancellationError()) }
                    if state.free > 0 {
                        state.free -= 1
                        return .success(())
                    }
                    state.waiting.append((id, continuation))
                    return nil
                }
                if let answer { continuation.resume(with: answer) }
            }
        } onCancel: {
            let canceled = state.withLock { state in
                state.waiting.firstIndex { $0.id == id }.map { state.waiting.remove(at: $0).continuation }
            }
            canceled?.resume(throwing: CancellationError())
        }
    }

    private func release() {
        let next = state.withLock { state -> CheckedContinuation<Void, any Error>? in
            guard !state.waiting.isEmpty else {
                state.free += 1
                return nil
            }
            return state.waiting.removeFirst().continuation
        }
        next?.resume()
    }
}

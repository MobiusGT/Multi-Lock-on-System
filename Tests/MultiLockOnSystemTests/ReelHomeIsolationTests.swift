import Darwin
import Foundation
import Testing

/// A single process-wide permit. Actor isolation alone allows reentry while a test suspends.
private actor ReelHomePermit {
    static let shared = ReelHomePermit()
    private var held = false
    private var waiters: [(UUID, CheckedContinuation<Void, any Error>)] = []

    private func cancel(_ id: UUID) {
        guard let i = waiters.firstIndex(where: { $0.0 == id }) else { return }
        waiters.remove(at: i).1.resume(throwing: CancellationError())
    }

    func run<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        if held {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { waiters.append((id, $0)) }
            } onCancel: {
                Task { await self.cancel(id) }
            }
        }
        held = true
        defer {
            if waiters.isEmpty { held = false }
            else { waiters.removeFirst().1.resume() }
        }
        try Task.checkCancellation()
        return try await body()
    }
}

private func restoreReelHome(_ path: String?) {
    if let path { setenv("REEL_HOME", path, 1) }
    else { unsetenv("REEL_HOME") }
}

func withIsolatedReelHome<T: Sendable>(
    _ label: String, body: @Sendable (URL) async throws -> T
) async throws -> T {
    try await ReelHomePermit.shared.run {
        try await withTemporaryHome(label, body: body)
    }
}

private func withTemporaryHome<T>(_ label: String, body: (URL) async throws -> T) async throws -> T {
    let root = FileManager.default.temporaryDirectory.appending(path: "mls-\(label)-\(UUID())")
    let reel = root.appending(path: "reel_home")
    let previous = ProcessInfo.processInfo.environment["REEL_HOME"]
    defer {
        restoreReelHome(previous)
        try? FileManager.default.removeItem(at: root)
    }
    try FileManager.default.createDirectory(at: reel, withIntermediateDirectories: true)
    setenv("REEL_HOME", reel.path, 1)
    return try await body(root)
}

struct ReelHomeIsolationTests {
    private actor Counter {
        var active = 0
        var peak = 0
        func enter() { active += 1; peak = max(active, peak) }
        func leave() { active -= 1 }
    }

    @Test func concurrentOwnersAndCancellation() async throws {
        let counter = Counter()
        let (started, signal) = AsyncStream<Void>.makeStream()
        let owner = Task {
            try await withIsolatedReelHome("owner") { root in
                await counter.enter()
                signal.yield()
                do { try await Task.sleep(for: .seconds(60)) }
                catch {
                    #expect(getenv("REEL_HOME").map { String(cString: $0) } == root.appending(path: "reel_home").path)
                    await counter.leave()
                    throw error
                }
            }
        }
        for await _ in started { break }
        let cancelled = Task {
            try await withIsolatedReelHome("waiting") { _ in Issue.record("Cancelled waiter entered") }
        }
        await Task.yield()
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        owner.cancel()
        await #expect(throws: CancellationError.self) { try await owner.value }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<8 {
                group.addTask {
                    try await withIsolatedReelHome("contender-\(i)") { root in
                        await counter.enter()
                        await Task.yield()
                        #expect(ProcessInfo.processInfo.environment["REEL_HOME"] == root.appending(path: "reel_home").path)
                        await counter.leave()
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(await counter.peak == 1)
    }

    @Test(arguments: [nil, "/tmp/prior-reel"] as [String?])
    func restoresEnvironmentAfterThrow(_ initial: String?) async throws {
        struct Failure: Error {}
        try await ReelHomePermit.shared.run {
            let prior = ProcessInfo.processInfo.environment["REEL_HOME"]
            defer { restoreReelHome(prior) }
            restoreReelHome(initial)
            var directory: URL?
            do {
                try await withTemporaryHome("throw") { root in
                    directory = root
                    await Task.yield()
                    throw Failure()
                }
            } catch is Failure {}
            #expect(ProcessInfo.processInfo.environment["REEL_HOME"] == initial)
            let url = try #require(directory)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }
}

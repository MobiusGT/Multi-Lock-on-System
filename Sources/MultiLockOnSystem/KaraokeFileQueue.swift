import Foundation

/// 20b: Reads and writes the file of a karaoke shelf away from the main thread, one job after the other, so nothing is written before
/// the file was read. Of several changes in a row only the newest one is written.
final class KaraokeFileQueue<Value: Sendable> {
    private let write: @Sendable (Value) throws -> Void
    /// Gets nil once the newest value is in the file.
    private let report: ((any Error)?) -> Void
    private var last: Task<Void, Never>?
    private var count = 0
    /// What the next job writes.
    private var newest: Value?
    /// What could not be written, for another try.
    private var failed: (value: Value, error: any Error)?

    init(write: @escaping @Sendable (Value) throws -> Void, report: @escaping ((any Error)?) -> Void) { (self.write, self.report) = (write, report) }

    var isWaiting: Bool { newest != nil }

    func read<Found: Sendable>(_ read: @escaping @Sendable () throws -> Found, then take: @escaping (Result<Found, any Error>) -> Void) {
        enqueue {
            do { take(.success(try await BackgroundIO.run(read))) } catch { take(.failure(error)) }
        }
    }

    func save(_ value: Value) {
        let hasJob = newest != nil
        (newest, failed) = (value, nil)
        guard !hasJob else { return }
        enqueue { [self] in
            guard let value = newest else { return }
            newest = nil
            let write = write
            do {
                try await BackgroundIO.run { try write(value) }
                if newest == nil { report(nil) }
            } catch {
                if newest == nil { failed = (value, error) }
                report(error)
            }
        }
    }

    /// Waits until everything is read and written.
    func finish() async {
        var done = -1
        while done != count {
            done = count
            await last?.value
        }
    }

    /// The same, with another try for what could not be written.
    func flush() async throws {
        await finish()
        if let failed { save(failed.value) }
        await finish()
        if let failed { throw failed.error }
    }

    /// The job keeps the queue until it is done, also when its shelf is gone by then.
    private func enqueue(_ job: @escaping () async -> Void) {
        let before = last
        count += 1
        last = Task {
            await before?.value
            await job()
        }
    }
}

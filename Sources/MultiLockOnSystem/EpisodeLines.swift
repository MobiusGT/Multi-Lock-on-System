import Foundation
import SwiftData
import SwiftUI

/// 19c: the lines of one episode, or of all of them, for a page where someone types in them. They are read again when some come or
/// go, but not for a change inside of one: `@Query` reads every line again for each letter, which takes 40 ms for 460 of them.
///
/// Every change of the list ends in a save, and the page hears of it before it is drawn the next time.
@Observable
final class EpisodeLines {
    private let container: ModelContainer
    private let descriptor: FetchDescriptor<SubtitleCue>
    @ObservationIgnored private var lines: [SubtitleCue]?
    private var changes = 0

    init(jobUID: UUID?, container: ModelContainer) {
        self.container = container
        descriptor = if let jobUID {
            FetchDescriptor(predicate: #Predicate<SubtitleCue> { $0.jobUID == jobUID }, sortBy: [SortDescriptor(\.index)])
        } else {
            FetchDescriptor(sortBy: [SortDescriptor(\.index)])
        }
        NotificationCenter.default.addObserver(self, selector: #selector(saved), name: ModelContext.didSave, object: nil)
    }

    var cues: [SubtitleCue] {
        _ = changes
        if let lines { return lines }
        let read = (try? container.mainContext.fetch(descriptor)) ?? []
        lines = read
        return read
    }

    /// Right away on the main thread, because a row must not be drawn with a line that is gone. A restored archive is saved by
    /// another context of the same container.
    @objc private nonisolated func saved(_ note: Notification) {
        guard let container = (note.object as? ModelContext)?.container else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { follow(container) }
        } else {
            Task { @MainActor in follow(container) }
        }
    }

    private func follow(_ saved: ModelContainer) {
        guard saved === container, let lines, !isUnchanged(lines) else { return }
        self.lines = nil
        changes += 1
    }

    private func isUnchanged(_ lines: [SubtitleCue]) -> Bool {
        // SwiftData finds identifiers only without an order.
        var unsorted = descriptor
        unsorted.sortBy = []
        // A line that is gone must not be asked for its number, so that comes last.
        guard let found = try? container.mainContext.fetchIdentifiers(unsorted), Set(found) == Set(lines.map(\.persistentModelID)) else { return false }
        let numbers = lines.map(\.index)
        return zip(numbers, numbers.dropFirst()).allSatisfy { $0 <= $1 }
    }
}

/// How many lines all episodes have. The database counts them without reading one.
struct LoadedLineCount: View {
    @Environment(\.modelContext) private var context
    @State private var count = 0

    var body: some View {
        LabeledContent("Loaded Cues", value: "\(count)")
            .onAppear(perform: read)
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in read() }
    }

    private func read() {
        let next = (try? context.fetchCount(FetchDescriptor<SubtitleCue>())) ?? 0
        if next != count { count = next }
    }
}

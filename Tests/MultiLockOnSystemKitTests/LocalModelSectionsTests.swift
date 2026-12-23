import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("18c Models by role and memory budget")
struct LocalModelSectionsTests {
    private func statuses(downloaded: Set<String> = []) -> [LocalModelStatus] {
        LocalModelSpec.catalog.map { spec in
            let isHere = downloaded.contains(spec.id)
            return LocalModelStatus(
                spec: spec, directoryURL: URL(filePath: "/tmp/\(spec.directoryName)"), presence: isHere ? .verified : .notDownloaded,
                sizeBytes: isHere ? 2_000_000_000 : 0, fileCount: isHere ? 2 : 0
            )
        }
    }

    private func sections(ramGB: Double, downloaded: Set<String> = []) -> LocalModelSections {
        LocalModelSections(statuses(downloaded: downloaded), budgetGB: MemoryBudgetPolicy.safeBudgetGB(totalMemoryGB: ramGB))
    }

    @Test("Every Mac lists each model once, and only the ones over its budget apart", arguments: [8.0, 16, 24, 32, 48, 64, 128])
    func partition(ramGB: Double) {
        let budget = MemoryBudgetPolicy.safeBudgetGB(totalMemoryGB: ramGB), result = sections(ramGB: ramGB)
        let fitting = result.groups.flatMap(\.models)
        #expect(Set((fitting + result.overBudget).map(\.id)) == Set(LocalModelSpec.catalog.map(\.id)))
        #expect(fitting.count + result.overBudget.count == LocalModelSpec.catalog.count)
        #expect(fitting.allSatisfy { MemoryBudgetPolicy.fitRating(for: $0.spec, budgetGB: budget) != .exceedsBudget })
        #expect(result.overBudget.allSatisfy { MemoryBudgetPolicy.fitRating(for: $0.spec, budgetGB: budget) == .exceedsBudget })
        // The order of the catalog, every time.
        let order = LocalModelSpec.catalog.map(\.id)
        #expect(result.overBudget.map(\.id) == order.filter { id in result.overBudget.contains { $0.id == id } })
        #expect(result == sections(ramGB: ramGB))
        #expect(result.overBudgetTitle.hasSuffix("(\(result.overBudget.count))"))
    }

    @Test("More memory never hides a model that a smaller Mac shows")
    func growsWithMemory() {
        let hidden = [8.0, 16, 24, 32, 48, 64, 128].map { Set(sections(ramGB: $0).overBudget.map(\.id)) }
        for (small, large) in zip(hidden, hidden.dropFirst()) { #expect(large.isSubset(of: small)) }
        #expect(hidden[0].count > 10 && hidden.last?.isEmpty == true)
        // Tight Fit still fits.
        #expect(!hidden[3].contains("qwen38-27b-4bit"))
    }

    @Test("Every role has its own models, and an empty role is left out")
    func roles() throws {
        let groups = sections(ramGB: 128).groups
        #expect(groups.map(\.role) == [.speechToText, .visionOCR, .textAndTranslation])
        #expect(groups[0].models.allSatisfy { $0.spec.kind != .visionLLM } && groups[0].models.contains { $0.spec.kind == .speakerStitching })
        #expect(groups[2].models.allSatisfy(\.spec.isJapaneseTranslator) && !groups[1].models.contains(where: \.spec.isJapaneseTranslator))
        // The translators need more than an 8 GB Mac has.
        #expect(sections(ramGB: 8).groups.map(\.role) == [.speechToText, .visionOCR])
    }

    @Test("Downloaded models are counted in their role, and the closed list says what it keeps on disk")
    func downloaded() {
        let result = sections(ramGB: 16, downloaded: ["kotoba-whisper-v22", "gemma-4-31b-jp-en-6bit"])
        #expect(result.groups[0].downloadedCount == 1)
        #expect(result.overBudget.contains { $0.id == "gemma-4-31b-jp-en-6bit" && $0.presence == .verified })
        #expect(result.overBudgetOnDisk?.hasPrefix("1 on disk, ") == true)
        #expect(sections(ramGB: 16).overBudgetOnDisk == nil)
    }
}

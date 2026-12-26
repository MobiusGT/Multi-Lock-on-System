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
        // 18g: the least RAM first in every list, whatever order the models come in.
        for list in result.groups.map(\.models) + [result.overBudget] {
            let keys = list.map { ($0.spec.peakRAMGB, $0.spec.quantizationBits ?? .max) }
            #expect(zip(keys, keys.dropFirst()).allSatisfy { $0 <= $1 }, "\(list.map(\.spec.displayName))")
        }
        #expect(result == LocalModelSections(statuses().reversed(), budgetGB: budget))
        #expect(result.overBudgetTitle.hasSuffix("(\(result.overBudget.count))"))
    }

    @Test("Qwen3-ASR on MLX follows MOSS in Dependencies and appears in STT choices only once installed")
    func qwenOnMLX() throws {
        let id = "qwen3-asr-ja-anime-mlx", repo = ASRModelCapabilities.qwen3ASRMLXRepoID
        let group = try #require(sections(ramGB: 16).groups.first { $0.role == .speechToText })
        let anime = group.models.filter { $0.spec.repoID.hasPrefix("mobiusNT/") }
        #expect(anime.map(\.spec.repoID) == [ASRModelCapabilities.animeWhisperRepoID, ASRModelCapabilities.mossDiarizeRepoID, repo])
        #expect(anime.map(\.spec.peakRAMGB) == [2.2, 2.5, 4.4])
        #expect(anime.last?.spec.estimatedStorageGB == 4.1)
        #expect(!LocalModelChoices(role: .speechToText, saved: repo, statuses: statuses()).installedIDs.contains(repo))
        let installed = statuses(downloaded: [id, "moss-diarize-ja-anime"])
        let choices = LocalModelChoices(role: .speechToText, saved: repo, statuses: installed)
        #expect(choices.installedIDs == [ASRModelCapabilities.mossDiarizeRepoID, repo])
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
        #expect(groups.map(\.role) == [.speechToText, .karaokeAndVocalAudio, .visionOCR, .textAndTranslation])
        #expect(groups[0].models.allSatisfy { $0.spec.kind != .visionLLM } && groups[0].models.contains { $0.spec.kind == .speakerStitching })
        #expect(groups[1].models.allSatisfy { [.vocalSeparation, .forcedAlignment].contains($0.spec.kind) })
        #expect(groups[3].models.allSatisfy(\.spec.isJapaneseTranslator) && !groups[2].models.contains(where: \.spec.isJapaneseTranslator))
        // The translators need more than an 8 GB Mac has.
        #expect(sections(ramGB: 8).groups.map(\.role) == [.speechToText, .karaokeAndVocalAudio, .visionOCR])
    }

    @Test("Downloaded models are counted in their role, and the closed list says what it keeps on disk")
    func downloaded() {
        let result = sections(ramGB: 16, downloaded: ["kotoba-whisper-v22", "gemma-4-31b-jp-en-6bit"])
        #expect(result.groups[0].downloadedCount == 1)
        #expect(result.overBudget.contains { $0.id == "gemma-4-31b-jp-en-6bit" && $0.presence == .verified })
        #expect(result.overBudgetOnDisk?.hasPrefix("1 on disk, ") == true)
        #expect(sections(ramGB: 16).overBudgetOnDisk == nil)
    }

    @Test("Same RAM: fewer bits first, then the name. A model without a RAM estimate comes last")
    func ties() {
        func spec(_ name: String, _ ram: Double) -> LocalModelSpec {
            .customHuggingFace(repoID: "org/\(name)", kind: .visionLLM, peakRAMGB: ram)
        }
        let sorted = ["zeta-4bit": 12.0, "Alpha-6bit": 12, "beta-4bit": 12, "tiny-8bit": 3, "unknown-2bit": 0, "plain": 12]
            .map { spec($0.key, $0.value) }.sorted(by: LocalModelSpec.precedes)
        #expect(sorted.map(\.displayName) == ["tiny-8bit", "beta-4bit", "zeta-4bit", "Alpha-6bit", "plain", "unknown-2bit"])
        let bits = Dictionary(uniqueKeysWithValues: LocalModelSpec.catalog.map { ($0.id, $0.quantizationBits) })
        #expect(bits["qwen38-27b-jp-en-5bit"] == 5 && bits["gemma-4-31b-4bit"] == 4 && bits["kotoba-whisper-v22"] == .some(nil))
        #expect(Set(LocalModelSpec.catalog.filter { $0.repoID.contains("oQ") }.map(\.quantizationBits)) == [3, 6])
    }

    @Test("18g: the six Heretic models read images and write text, and are listed once")
    func heretic() {
        let heretic = LocalModelSpec.catalog.filter { $0.isJapaneseTranslator && $0.repoID.hasPrefix("mobiusNT/") }
        #expect(heretic.count == 6 && heretic.allSatisfy { $0.capabilities == [.visionOCR, .textAndTranslation] && $0.isVisionAndText })
        #expect(Set(heretic.map(\.quantizationBits)) == [4, 5, 6])
        #expect(heretic.allSatisfy { LocalModelSpec.visionCatalog.contains($0) && LocalModelSpec.localLLMCatalog.contains($0) })
        let listed = sections(ramGB: 128).groups.flatMap(\.models).filter { $0.spec.isJapaneseTranslator && $0.spec.repoID.hasPrefix("mobiusNT/") }
        #expect(listed.count == 6)
        // Speech models and vision models that `mlx-lm` cannot load have no badge.
        let without = LocalModelSpec.catalog.filter { !$0.isVisionAndText }
        #expect(without.contains { $0.repoID.contains("PaddleOCR") } && without.contains { $0.repoID.contains("Qwen4") })
        #expect(LocalModelSpec.audioCatalog.allSatisfy { $0.capabilities == [.speechToText] })
        #expect(!LocalModelSpec.customHuggingFace(repoID: "org/any-vlm", kind: .visionLLM).isVisionAndText)
    }
}

import Testing
@testable import MultiLockOnSystemKit

@Suite("MemoryBudgetPolicy")
struct MemoryBudgetPolicyTests {
    @Test(
        "Safe Auto computes 75% across 8 GB through 128 GB Apple Silicon Macs",
        arguments: [
            (8.0, 6.0),
            (16.0, 12.0),
            (24.0, 18.0),
            (32.0, 24.0),
            (48.0, 36.0),
            (64.0, 48.0),
            (128.0, 96.0),
        ]
    )
    func safeAutoCaps(totalGB: Double, expectedSafeGB: Double) {
        #expect(MemoryBudgetPolicy.safeBudgetGB(totalMemoryGB: totalGB) == expectedSafeGB)
    }

    @Test(
        "Experimental Mode raises caps cleanly (26 GB on 32 GB, 40 GB on 48 GB, 54 GB on 64 GB)",
        arguments: [
            (8.0, 6.5),
            (16.0, 13.5),
            (24.0, 19.5),
            (32.0, 26.0),
            (48.0, 40.0),
            (64.0, 54.0),
            (128.0, 108.0),
        ]
    )
    func experimentalCaps(totalGB: Double, expectedExpGB: Double) {
        #expect(MemoryBudgetPolicy.experimentalBudgetGB(totalMemoryGB: totalGB) == expectedExpGB)
    }

    @Test("Custom allocation clamps between 4 GB and the Experimental cap")
    func customAllocationClamping() {
        #expect(MemoryBudgetPolicy.customRangeGB(totalMemoryGB: 32.0) == 4.0...26.0)
        #expect(MemoryBudgetPolicy.effectiveBudgetGB(mode: .custom, totalMemoryGB: 32.0, customBudgetGB: 2.0) == 4.0)
        #expect(MemoryBudgetPolicy.effectiveBudgetGB(mode: .custom, totalMemoryGB: 32.0, customBudgetGB: 20.0) == 20.0)
        #expect(MemoryBudgetPolicy.effectiveBudgetGB(mode: .custom, totalMemoryGB: 32.0, customBudgetGB: 30.0) == 26.0)
        #expect(MemoryBudgetPolicy.isAboveSafeCap(mode: .experimental, totalMemoryGB: 32.0, customBudgetGB: 24.0))
        #expect(!MemoryBudgetPolicy.isAboveSafeCap(mode: .safeAuto, totalMemoryGB: 32.0, customBudgetGB: 24.0))
    }

    @Test("Recommends newest flagship Vision OCR model for each RAM tier")
    func recommendsNewestVisionModelPerTier() {
        #expect(MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: 5.0) == "mlx-community/PaddleOCR-VL-1.8-8bit")
        #expect(MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: 8.0) == "mlx-community/gemma-4-e4b-it-4bit")
        #expect(MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: 12.0) == "mlx-community/gemma-4-12b-it-4bit")
        #expect(MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: 24.0) == "mlx-community/Qwen3.8-27B-4bit")
        #expect(MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: 36.0) == "mlx-community/Qwen4-35B-A3B-oQ3e-mtp")
        #expect(MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: 48.0) == "mlx-community/Qwen4-35B-A3B-oQ6e-mtp")
    }

    @Test("Fit ratings classify Recommended, Fits Budget, Tight Fit, and Exceeds Budget on a 32 GB Mac")
    func fitRatingsOn32GBMac() throws {
        let qwen38_4bit = try #require(LocalModelSpec.catalog.first { $0.repoID == "mlx-community/Qwen3.8-27B-4bit" })
        let gemma31b = try #require(LocalModelSpec.catalog.first { $0.repoID == "mlx-community/gemma-4-31b-it-4bit" })
        let qwen38_6bit = try #require(LocalModelSpec.catalog.first { $0.repoID == "mlx-community/Qwen3.8-27B-6bit" })
        let qwen4_oq3e = try #require(LocalModelSpec.catalog.first { $0.repoID == "mlx-community/Qwen4-35B-A3B-oQ3e-mtp" })

        // Safe 24 GB budget
        #expect(MemoryBudgetPolicy.fitRating(for: qwen38_4bit, budgetGB: 24.0) == .recommended)
        #expect(MemoryBudgetPolicy.fitRating(for: gemma31b, budgetGB: 24.0) == .fitsBudget)
        #expect(MemoryBudgetPolicy.fitRating(for: qwen38_6bit, budgetGB: 24.0) == .exceedsBudget)
        #expect(MemoryBudgetPolicy.fitRating(for: qwen4_oq3e, budgetGB: 24.0) == .exceedsBudget)

        // Experimental 26 GB budget unlocks Qwen3.8-27B-6bit as Tight Fit
        #expect(MemoryBudgetPolicy.fitRating(for: qwen38_6bit, budgetGB: 26.0) == .tightFit)
        // 36 GB budget (48 GB Mac Safe) makes 6-bit comfortable and recommends Qwen4 oQ3e
        #expect(MemoryBudgetPolicy.fitRating(for: qwen38_6bit, budgetGB: 36.0) == .fitsBudget)
        #expect(MemoryBudgetPolicy.fitRating(for: qwen4_oq3e, budgetGB: 36.0) == .recommended)
    }
}

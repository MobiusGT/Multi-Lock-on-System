import Foundation
import Metal

/// User-selectable RAM ceiling strategy for local MLX / Whisper models.
public enum MemoryBudgetMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case safeAuto
    case experimental
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .safeAuto: "Safe Auto (75%)"
        case .experimental: "Experimental Mode"
        case .custom: "Custom Allocation"
        }
    }

    public var shortTitle: String {
        switch self {
        case .safeAuto: "Safe Auto"
        case .experimental: "Experimental"
        case .custom: "Custom"
        }
    }
}

/// Dynamic fit classification comparing a local model's estimated peak RAM against the active budget.
public enum ModelFitRating: String, Equatable, Codable, Sendable {
    case recommended = "Recommended"
    case fitsBudget = "Fits Budget"
    case tightFit = "Tight Fit"
    case exceedsBudget = "Exceeds Budget"

    public var symbol: String {
        switch self {
        case .recommended: "star.fill"
        case .fitsBudget: "checkmark.circle.fill"
        case .tightFit: "exclamationmark.triangle.fill"
        case .exceedsBudget: "xmark.octagon.fill"
        }
    }
}

/// Hardware unified memory snapshot from `ProcessInfo` and Apple Silicon Metal.
public struct SystemMemorySnapshot: Equatable, Sendable {
    public var physicalMemoryBytes: UInt64
    public var metalRecommendedWorkingSetBytes: UInt64?

    public var totalMemoryGB: Double {
        (Double(physicalMemoryBytes) / 1_073_741_824.0).rounded()
    }

    public var metalWorkingSetGB: Double? {
        metalRecommendedWorkingSetBytes.map { (Double($0) / 1_073_741_824.0 * 10.0).rounded() / 10.0 }
    }

    public init(physicalMemoryBytes: UInt64, metalRecommendedWorkingSetBytes: UInt64? = nil) {
        self.physicalMemoryBytes = physicalMemoryBytes
        self.metalRecommendedWorkingSetBytes = metalRecommendedWorkingSetBytes
    }

    public static func current() -> SystemMemorySnapshot {
        let physical = ProcessInfo.processInfo.physicalMemory
        let metalBytes = MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize
        return SystemMemorySnapshot(
            physicalMemoryBytes: physical,
            metalRecommendedWorkingSetBytes: metalBytes
        )
    }
}

/// Pure RAM budget policy computing Safe Auto (75%), Experimental Mode (26 GB on 32 GB Macs),
/// Custom Allocation bounds, and automatic Vision OCR model recommendations.
public enum MemoryBudgetPolicy: Sendable {
    public static let minimumCustomBudgetGB: Double = 4.0

    /// 75% of physical unified memory (24 GB on 32 GB, 12 GB on 16 GB, 48 GB on 64 GB, 96 GB on 128 GB).
    public static func safeBudgetGB(totalMemoryGB: Double) -> Double {
        let raw = max(minimumCustomBudgetGB, totalMemoryGB * 0.75)
        return (raw * 2.0).rounded() / 2.0
    }

    /// Raises ceiling to `floor(min(total - 6 GB, total * 0.85))` on 32 GB+ Macs
    /// (26 GB on 32 GB, 40 GB on 48 GB, 54 GB on 64 GB, 108 GB on 128 GB),
    /// and `+1.5 GB` above Safe Auto on 16–24 GB Macs (`+0.5 GB` on 8 GB Macs).
    public static func experimentalBudgetGB(totalMemoryGB: Double) -> Double {
        if totalMemoryGB >= 32.0 {
            return max(safeBudgetGB(totalMemoryGB: totalMemoryGB), floor(min(totalMemoryGB - 6.0, totalMemoryGB * 0.85)))
        } else if totalMemoryGB >= 16.0 {
            return safeBudgetGB(totalMemoryGB: totalMemoryGB) + 1.5
        } else {
            return min(totalMemoryGB - 1.5, safeBudgetGB(totalMemoryGB: totalMemoryGB) + 0.5)
        }
    }

    public static func customRangeGB(totalMemoryGB: Double) -> ClosedRange<Double> {
        let upper = max(minimumCustomBudgetGB, experimentalBudgetGB(totalMemoryGB: totalMemoryGB))
        return minimumCustomBudgetGB...upper
    }

    public static func effectiveBudgetGB(
        mode: MemoryBudgetMode,
        totalMemoryGB: Double,
        customBudgetGB: Double
    ) -> Double {
        switch mode {
        case .safeAuto:
            return safeBudgetGB(totalMemoryGB: totalMemoryGB)
        case .experimental:
            return experimentalBudgetGB(totalMemoryGB: totalMemoryGB)
        case .custom:
            let range = customRangeGB(totalMemoryGB: totalMemoryGB)
            return min(max(customBudgetGB, range.lowerBound), range.upperBound)
        }
    }

    /// Returns true when the active budget pushes above the Safe Auto 75% threshold.
    public static func isAboveSafeCap(
        mode: MemoryBudgetMode,
        totalMemoryGB: Double,
        customBudgetGB: Double
    ) -> Bool {
        let effective = effectiveBudgetGB(
            mode: mode,
            totalMemoryGB: totalMemoryGB,
            customBudgetGB: customBudgetGB
        )
        return effective > safeBudgetGB(totalMemoryGB: totalMemoryGB) + 0.05
    }

    /// Auto-recommended Vision OCR model for a given active RAM budget.
    /// Gemma 4 is never picked: it resizes each image to a fixed token budget and misreads small, dense subtitles.
    public static func recommendedVisionModelID(forBudgetGB budgetGB: Double) -> String {
        switch budgetGB {
        case ..<6.0:
            "mlx-community/PaddleOCR-VL-1.8-8bit"
        case 6.0..<10.0:
            "mlx-community/Qwen3.5-4B-MLX-8bit"
        case 10.0..<18.0:
            "mlx-community/Qwen3.5-9B-6bit"
        case 18.0..<33.0:
            "mlx-community/Qwen3.8-27B-4bit"
        case 33.0..<46.0:
            "mlx-community/Qwen4-35B-A3B-oQ3e-mtp"
        default:
            "mlx-community/Qwen4-35B-A3B-oQ6e-mtp"
        }
    }

    /// Recommended Local LLM for Stage 2.5 and Stage 3.5. Reuses the Vision OCR pick when `mlx-lm` can load it,
    /// so one download covers both roles.
    public static func recommendedLocalLLMModelID(forBudgetGB budgetGB: Double) -> String {
        let vision = recommendedVisionModelID(forBudgetGB: budgetGB)
        if LocalLLMSupport.supports(vision) { return vision }
        return budgetGB < 18.0 ? "mlx-community/Qwen3.5-4B-MLX-8bit" : "mlx-community/Qwen3.8-27B-4bit"
    }

    /// A model this close to its ceiling is a tight fit (e.g., 25 GB of weights on a 26 GB Experimental budget).
    static let tightMarginGB = 1.5

    /// Computes live fit rating for any built-in or user-added model against the active RAM budget.
    public static func fitRating(for spec: LocalModelSpec, budgetGB: Double) -> ModelFitRating {
        if spec.kind == .visionLLM && spec.repoID == recommendedVisionModelID(forBudgetGB: budgetGB) {
            return .recommended
        }
        if spec.kind == .audioSTT && spec.peakRAMGB <= budgetGB {
            return .recommended
        }
        guard spec.peakRAMGB > 0 else {
            return .fitsBudget
        }
        if spec.peakRAMGB > budgetGB + 0.05 {
            return .exceedsBudget
        }
        if budgetGB - spec.peakRAMGB <= tightMarginGB {
            return .tightFit
        }
        return .fitsBudget
    }

    public static func formatGB(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.05 {
            return "\(Int(value.rounded())) GB"
        }
        return String(format: "%.1f GB", value)
    }
}

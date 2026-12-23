import Foundation

/// Text-model support in the locked `mlx-lm` release that runs every Local LLM stage
/// (Stage 2.5 translation, Stage 3.5 QA and the MOSS tie-breaker).
///
/// The Vision OCR list is wider because Stage 2 runs on `mlx-vlm`, which supports more architectures.
public enum LocalLLMSupport: Sendable {
    /// `mlx-lm` release the table below was read from. A test keeps it equal to `worker/uv.lock`.
    public static let verifiedVersion = "0.32.2"

    /// `config.json` `model_type` values that `mlx-lm` 0.32.2 can load, limited to the catalog's families.
    static let supportedModelTypes: Set<String> = ["gemma4", "gemma4_unified", "qwen3_5"]

    /// Published `model_type` of every built-in vision model. A new catalog entry stays out of the
    /// Local LLM list until its architecture is recorded here.
    static let catalogModelTypes: [String: String] = [
        "mlx-community/PaddleOCR-VL-1.8-8bit": "paddleocr_vl",
        "mlx-community/Qwen3.5-4B-MLX-8bit": "qwen3_5",
        "mlx-community/Qwen3.5-9B-6bit": "qwen3_5",
        "mlx-community/gemma-4-e4b-it-4bit": "gemma4",
        "mlx-community/gemma-4-12b-it-4bit": "gemma4_unified",
        "mlx-community/gemma-4-26b-a4b-it-4bit": "gemma4",
        "mlx-community/gemma-4-31b-it-4bit": "gemma4",
        "mlx-community/Qwen3.8-27B-4bit": "qwen3_5",
        "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit": "qwen3_5",
        "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit": "qwen3_5",
        "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit": "qwen3_5",
        "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-4bit": "gemma4",
        "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit": "gemma4",
        "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit": "gemma4",
        "mlx-community/Qwen4-35B-A3B-oQ3e-mtp": "qwen4_moe",
        "mlx-community/Qwen4-35B-A3B-oQ6e-mtp": "qwen4_moe",
    ]

    /// Built-in models are matched by architecture. User-added repositories and linked folders are
    /// allowed unless their name marks a family that `mlx-lm` cannot load.
    public static func supports(_ modelID: String) -> Bool {
        if let type = catalogModelTypes[modelID] { return supportedModelTypes.contains(type) }
        return !isQwen4(modelID) && !isPaddleOCRVL(modelID)
    }

    /// Supported model that replaces a saved Local LLM selection, or `nil` when the selection still works.
    public static func replacement(for modelID: String) -> String? {
        if let current = LocalModelSpec.retiredRepositories[modelID] { return current }
        guard !supports(modelID) else { return nil }
        // Qwen 4 users have the memory for Qwen 3.8 27B. PaddleOCR-VL was the pick for the smallest budgets.
        return MemoryBudgetPolicy.recommendedLocalLLMModelID(forBudgetGB: isPaddleOCRVL(modelID) ? 0 : 24)
    }

    /// When to give up on one worker request. A local model thinks before it answers, and how long that takes depends
    /// on the Mac, so only Cancel ends it early. Servers and cloud models keep `seconds`.
    public static func deadline(engine: String, baseURL: String?, seconds: Int) -> DispatchTime? {
        loadsPerRequest(engine: engine, baseURL: baseURL) ? nil : .now() + .seconds(seconds)
    }

    /// The worker process loads such a model itself and frees it at the end of the request.
    public static func loadsPerRequest(engine: String, baseURL: String?) -> Bool {
        engine == TranslatorEngine.localLLM.rawValue && (baseURL ?? "").isEmpty
    }

    static func isQwen4(_ modelID: String) -> Bool {
        // `Qwen3.5-4B` and a hypothetical `Qwen-4B` name a size, not the Qwen 4 family.
        name(modelID).range(of: #"qwen[-_ ]?4(?![0-9]*b)"#, options: .regularExpression) != nil
    }

    static func isPaddleOCRVL(_ modelID: String) -> Bool {
        name(modelID).range(of: #"paddleocr[-_ ]?vl"#, options: .regularExpression) != nil
    }

    private static func name(_ modelID: String) -> String {
        (modelID.split(separator: "/").last.map(String.init) ?? modelID).lowercased()
    }
}

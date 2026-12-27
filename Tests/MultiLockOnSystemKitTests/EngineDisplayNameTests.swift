import Testing
import MultiLockOnSystemKit

struct EngineDisplayNameTests {
    @Test("Compact labels keep the original identifier for hover", arguments: [
        ("qwen3.8-31b-4bit-heretic-extra", "Qwen 3.8"),
        ("mobiusNT/gemma-4-31B-it-uncensored-heretic-extra", "Gemma 4"),
        ("google/gemini-helium", "Gemini Helium"),
        ("Apple Vision", "Apple Vision"),
        ("mlx-community/Qwen3.8-8bit-MLX", "Qwen 3.8"),
        ("/Users/test/Models/gemma-4-bf16-instruct.gguf", "Gemma 4"),
        ("~/Models/Qwen3.8-Q4_K_M.gguf", "Qwen 3.8"),
        ("gemma4:31b", "Gemma 4"),
        ("  /Volumes/Models/gemini-helium-MLX/  ", "Gemini Helium"),
        ("PaddleOCR / RapidOCR", "PaddleOCR / RapidOCR")
    ])
    func names(raw: String, expected: String) {
        let name = EngineDisplayName(raw)
        #expect(name.short == expected)
        #expect(name.raw == raw)
    }
}

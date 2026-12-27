import Foundation

/// A compact label and the original identifier for tooltips. Never use the label to launch a model.
public struct EngineDisplayName: Equatable, Sendable {
    public let raw: String
    public let short: String

    public init(_ raw: String) {
        self.raw = raw
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Provider titles such as “PaddleOCR / RapidOCR” are not paths.
        let leaf = name.contains(" / ") ? name : name.split(separator: "/").last.map(String.init) ?? name
        let stem = leaf.replacing(/(?i)\.(gguf|safetensors|bin|onnx|mlmodelc|mlx)$/, with: "")
        var words: [String] = []
        for part in stem.split(whereSeparator: { "-_: ".contains($0) }) {
            // Everything after the first build or tuning marker belongs to the variant.
            if !words.isEmpty, part.wholeMatch(of: /(?i)(?:\d+(?:\.\d+)?[bm]|\d+bits?|bf16|fp?(?:16|32)|int[48]|q\d+[a-z]*|mlx|it|instruct|uncensored|heretic|gguf|awq|gptq)/) != nil {
                break
            }
            if let family = part.wholeMatch(of: /(?i)(qwen|gemma|gemini|llama|mistral|phi)(\d+(?:\.\d+)*)/) {
                words += [family.1.capitalized, String(family.2)]
            } else {
                words.append(part.prefix(1).uppercased() + part.dropFirst())
            }
        }
        short = words.isEmpty ? name : words.joined(separator: " ")
    }
}

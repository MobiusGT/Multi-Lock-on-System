import Foundation

public enum STTLanguageHintMode: String, CaseIterable, Codable, Sendable {
    case autoFromMKV, autoDetect, explicit

    public var title: String {
        switch self {
        case .autoFromMKV: "Auto from MKV Audio Header"
        case .autoDetect: "Auto-Detect"
        case .explicit: "Explicit Language(s)"
        }
    }
}

public enum STTLanguageHintHelper: Sendable {
    public static let commonCodes = ["ja-JP", "en-US", "ko-KR", "zh-CN", "fr-FR", "de-DE", "es-ES", "it-IT", "pt-BR", "ru-RU"]

    public static func bcp47(_ tag: String?) -> String? {
        let raw = (tag ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
        guard let prefix = parts.first else { return nil }
        let code: String
        switch prefix.lowercased() {
        case "jpn", "ja": code = "ja-JP"
        case "eng", "en": code = "en-US"
        case "kor", "ko": code = "ko-KR"
        case "zho", "chi", "zh": code = "zh-CN"
        case "fra", "fre", "fr": code = "fr-FR"
        case "deu", "ger", "de": code = "de-DE"
        case "spa", "es": code = "es-ES"
        case "ita", "it": code = "it-IT"
        case "por", "pt": code = "pt-BR"
        case "rus", "ru": code = "ru-RU"
        default:
            guard prefix.count == 2, Locale.LanguageCode.isoLanguageCodes.contains(Locale.LanguageCode(prefix.lowercased()))
            else { return nil }
            code = prefix.lowercased()
        }
        guard parts.count > 1 else { return code }
        guard parts.dropFirst().allSatisfy({ (2...8).contains($0.count) && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } })
        else { return nil }
        let suffix = parts.dropFirst().map { $0.count == 2 ? $0.uppercased() : String($0) }
        return ([String(code.prefix(2))] + suffix).joined(separator: "-")
    }

    public static func iso6391(_ tag: String?) -> String? {
        bcp47(tag).map { String($0.prefix(2)) }
    }

    public static func resolveLanguageHints(
        mode: STTLanguageHintMode, audioLanguageTag: String?, explicitCodes: [String] = []
    ) -> [String] {
        switch mode {
        case .autoDetect: return []
        case .autoFromMKV: return bcp47(audioLanguageTag).map { [$0] } ?? []
        case .explicit:
            var seen = Set<String>()
            return explicitCodes.flatMap { $0.components(separatedBy: ",") }.compactMap { bcp47($0) }
                .filter { seen.insert($0.lowercased()).inserted }
        }
    }

    public static func buildCustomVocabulary(
        showGlossaryTerms: [String], extraUserTerms: [String], forProvider model: String
    ) -> [String] {
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !ASRModelCapabilities.resolve(forModelID: id).blocksInitialPrompt else { return [] }
        let prompt = id != GeminiModelCatalog.defaultCloudSTTModelID && id != "gpt-transcribe"
        var seen = Set<String>()
        var result: [String] = []
        var remaining = 900
        for raw in showGlossaryTerms + extraUserTerms {
            let term = raw.components(separatedBy: CharacterSet(charactersIn: "<>\r\n")).joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, seen.insert(term.lowercased()).inserted else { continue }
            if prompt {
                remaining -= result.isEmpty ? 0 : 2
                guard remaining > 0 else { break }
                result.append(String(term.prefix(remaining)))
                remaining -= term.count
            } else {
                result.append(term)
            }
            if result.count == 1_000 { break }
        }
        return result
    }
}

extension EngineConfiguration {
    /// Resolve overrides in a value snapshot, leaving global Settings untouched.
    public func forEpisode(languageOverride: String?, extraVocabulary: String? = nil) -> Self {
        var copy = self
        if let languageOverride, !languageOverride.isEmpty {
            if languageOverride == STTLanguageHintMode.autoDetect.rawValue {
                copy.sttLanguageHintMode = .autoDetect
            } else {
                copy.sttLanguageHintMode = .explicit
                copy.sttExplicitLanguageCodes = languageOverride.components(separatedBy: ",")
            }
        }
        if let extraVocabulary {
            copy.sttExtraVocabularyTerms += extraVocabulary.components(separatedBy: ",")
        }
        return copy
    }

    /// SpeechTranscriber requires one concrete locale. Keep unsupported tags distinct.
    public func speechLocale(sourceLanguage: String, audioLanguageTag: String?) -> String {
        let tag: String? = switch sttLanguageHintMode {
        case .explicit: sttExplicitLanguageCodes.flatMap { $0.components(separatedBy: ",") }.first
        case .autoFromMKV: audioLanguageTag
        case .autoDetect: nil
        }
        let hint = (tag ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let source = hint.isEmpty || hint.lowercased() == "und" ? sourceLanguage : hint
        let raw = source.isEmpty ? "jpn" : source
        let short = raw.count == 3 ? Locale.LanguageCode(raw).identifier(.alpha2) : nil
        guard let code = STTLanguageHintHelper.bcp47(raw) ?? STTLanguageHintHelper.bcp47(short) else { return raw }
        guard code.count == 2 else { return code }
        let language = Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier)
        return language.region.map { "\(code)-\($0.identifier)" } ?? code
    }

    public func sttHints(audioLanguageTag: String?) -> [String] {
        STTLanguageHintHelper.resolveLanguageHints(
            mode: sttLanguageHintMode, audioLanguageTag: audioLanguageTag, explicitCodes: sttExplicitLanguageCodes
        )
    }

    public func sttVocabulary(preset: ShowPresetSnapshot, model: String) -> [String] {
        guard sttEnableCustomVocabulary else { return [] }
        var terms = sttIncludeGlossaryInVocabulary ? preset.glossaryEntries.map(\.term) : []
        if sttIncludeGlossaryInVocabulary, stage15Engine == .mlxWhisper,
           ASRModelCapabilities.resolve(forModelID: model).preferredBackend == .qwen3ASRMLX {
            let names = preset.characterSheet?.characters.map { $0.japaneseName ?? $0.canonicalName } ?? []
            terms.insert(contentsOf: names, at: 0)
        }
        return STTLanguageHintHelper.buildCustomVocabulary(
            showGlossaryTerms: terms,
            extraUserTerms: sttExtraVocabularyTerms, forProvider: model
        )
    }
}

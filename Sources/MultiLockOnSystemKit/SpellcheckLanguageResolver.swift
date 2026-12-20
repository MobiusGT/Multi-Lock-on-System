import Foundation

// MARK: - 12-20a-1 Preset-Aware Spellcheck Language Resolution

/// Maps a Show Preset language code (ISO 639-1, ISO 639-2B/T, language name, or BCP-47 tag such as
/// `pt-BR` / `en-GB`) to a matching entry in `NSSpellChecker.shared.availableLanguages`.
/// Pure Swift and `Sendable` so unit tests can verify deterministic fallback behavior without AppKit.
public enum SpellcheckLanguageResolver: Sendable {
    public static let defaultLanguage = "en"

    /// Resolves `languageCode` against `availableLanguages` using:
    /// 1. Exact tag match (case-insensitive, treating `-` and `_` as equivalent, after ISO 639-2 → 639-1 normalization),
    /// 2. Exact base-language match (e.g. `en-AU` → `en` when `en_AU` is absent),
    /// 3. Base-language prefix match (e.g. `por` / `pt` → `pt_BR` when only regional dictionaries exist),
    /// 4. Safe fallback (`"en"` by default) when unset, blank, or unavailable.
    public static func resolve(
        _ languageCode: String?,
        availableLanguages: [String],
        fallback: String = defaultLanguage
    ) -> String {
        guard let requested = parseTag(languageCode) else { return fallback }

        let catalog = availableLanguages.compactMap { raw -> (raw: String, tag: NormalizedTag)? in
            guard let parsed = parseTag(raw) else { return nil }
            return (raw, parsed)
        }

        // 1. Exact normalized tag match (e.g. "pt-BR" → "pt_BR", "spa" → "es", "eng" → "en").
        if let exact = catalog.first(where: { $0.tag.full == requested.full }) {
            return exact.raw
        }

        // 2. Exact base-language match (e.g. "en-GB" → "en" if "en_GB" is unavailable).
        if requested.full != requested.base,
           let baseExact = catalog.first(where: { $0.tag.full == requested.base })
        {
            return baseExact.raw
        }

        // 3. Base-language regional prefix match (e.g. "por" or "pt" → "pt_BR").
        if let prefixMatch = catalog.first(where: { $0.tag.base == requested.base }) {
            return prefixMatch.raw
        }

        // 4. Safe fallback when language is unavailable on this Mac.
        return fallback
    }

    private struct NormalizedTag: Equatable {
        let full: String
        let base: String
    }

    private static func parseTag(_ raw: String?) -> NormalizedTag? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else { return nil }

        let parts = trimmed
            .lowercased()
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard let first = parts.first else { return nil }

        let base = iso639TwoLetter[first] ?? first
        let rest = parts.dropFirst()
        let full = ([base] + rest).joined(separator: "-")
        return NormalizedTag(full: full, base: base)
    }

    private static let iso639TwoLetter: [String: String] = [
        "en": "en", "eng": "en", "english": "en",
        "es": "es", "spa": "es", "spanish": "es",
        "fr": "fr", "fra": "fr", "fre": "fr", "french": "fr",
        "de": "de", "deu": "de", "ger": "de", "german": "de",
        "pt": "pt", "por": "pt", "portuguese": "pt",
        "it": "it", "ita": "it", "italian": "it",
        "ja": "ja", "jp": "ja", "jpn": "ja", "japanese": "ja",
        "ru": "ru", "rus": "ru", "russian": "ru",
        "ko": "ko", "kor": "ko", "korean": "ko",
        "zh": "zh", "zho": "zh", "chi": "zh", "cmn": "zh", "yue": "zh", "chinese": "zh",
        "nl": "nl", "nld": "nl", "dut": "nl", "dutch": "nl",
        "pl": "pl", "pol": "pl", "polish": "pl",
        "sv": "sv", "swe": "sv", "swedish": "sv",
        "da": "da", "dan": "da", "danish": "da",
        "nb": "nb", "nob": "nb", "no": "nb", "nor": "nb", "norwegian": "nb",
        "fi": "fi", "fin": "fi", "finnish": "fi",
        "tr": "tr", "tur": "tr", "turkish": "tr",
        "vi": "vi", "vie": "vi", "vietnamese": "vi",
        "ro": "ro", "ron": "ro", "rum": "ro", "romanian": "ro",
        "uk": "uk", "ukr": "uk", "ukrainian": "uk",
        "cs": "cs", "ces": "cs", "cze": "cs", "czech": "cs",
        "hu": "hu", "hun": "hu", "hungarian": "hu",
        "el": "el", "ell": "el", "gre": "el", "greek": "el",
        "ar": "ar", "ara": "ar", "arabic": "ar",
        "he": "he", "heb": "he", "iw": "he", "hebrew": "he",
        "hi": "hi", "hin": "hi", "hindi": "hi",
        "id": "id", "ind": "id", "indonesian": "id",
        "th": "th", "tha": "th", "thai": "th",
    ]
}

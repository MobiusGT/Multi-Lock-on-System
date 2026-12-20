import Foundation
import MultiLockOnSystemKit
import SwiftUI
import Translation

// MARK: - 12-20c Apple On-Device Translation Framework Adapter

/// Calm, user-facing availability state for an Apple on-device `Translation` language pair.
enum AppleTranslationAvailabilityState: Equatable, Sendable {
    case unknown
    case checking
    case installed
    case needsDownload
    case unsupported(String)

    var badgeTitle: String {
        switch self {
        case .unknown: "Not Checked"
        case .checking: "Checking…"
        case .installed: "Pack Installed"
        case .needsDownload: "Download Required"
        case .unsupported: "Pair Unsupported"
        }
    }

    var symbolName: String {
        switch self {
        case .unknown: "questionmark.circle"
        case .checking: "arrow.triangle.2.circlepath"
        case .installed: "checkmark.circle.fill"
        case .needsDownload: "arrow.down.circle"
        case .unsupported: "exclamationmark.triangle.fill"
        }
    }

    var detailMessage: String {
        switch self {
        case .unknown:
            "Select a source and target language to check Apple on-device Translation availability."
        case .checking:
            "Checking on-device language pack availability…"
        case .installed:
            "On-device language pack is installed and ready for fast offline drafts."
        case .needsDownload:
            "Language pack is supported by macOS but not yet downloaded. Clicking Translate will prompt macOS to download it."
        case .unsupported(let detail):
            detail
        }
    }
}

enum AppleSubtitleTranslationError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedLanguagePair(String)
    case languagePackDownloadRequired
    case translationFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedLanguagePair(let detail):
            detail
        case .languagePackDownloadRequired:
            "macOS needs to download the on-device Translation language pack for this pair. Confirm the system download prompt or switch to MLS AI Provider."
        case .translationFailed(let detail):
            "Apple On-Device Translation failed: \(detail)"
        }
    }
}

/// Bridges Apple's native macOS `Translation` framework (`LanguageAvailability`, `TranslationSession`,
/// `TranslationSession.translate(batch:)`, `prepareTranslation()`) into `SubtitleRelayTranslationEngine`
/// for fast offline drafts in Modes 1 & 2a.
enum AppleSubtitleTranslationService {
    /// Maps ISO 639-1/2 or BCP-47 language codes to `Locale.Language`.
    nonisolated static func localeLanguage(from code: String?) -> Locale.Language? {
        guard let raw = code?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lowered = raw.lowercased()
        let mapped: String
        switch lowered {
        case "auto", "und", "unknown":
            return nil
        case "jpn", "jp", "ja", "japanese":
            mapped = "ja"
        case "eng", "en", "english":
            mapped = "en"
        case "spa", "es", "spanish":
            mapped = "es"
        case "fra", "fre", "fr", "french":
            mapped = "fr"
        case "deu", "ger", "de", "german":
            mapped = "de"
        case "por", "pt", "portuguese":
            mapped = "pt"
        case "pt-br", "pt_br":
            mapped = "pt-BR"
        case "ita", "it", "italian":
            mapped = "it"
        case "kor", "ko", "korean":
            mapped = "ko"
        case "zho", "chi", "zh", "cmn", "chinese":
            mapped = "zh-Hans"
        case "nld", "dut", "nl", "dutch":
            mapped = "nl"
        case "pol", "pl", "polish":
            mapped = "pl"
        case "rus", "ru", "russian":
            mapped = "ru"
        default:
            mapped = raw
        }
        return Locale.Language(identifier: mapped)
    }

    nonisolated static func makeConfiguration(
        sourceLanguageCode: String?,
        targetLanguage: RelayTargetLanguage
    ) -> TranslationSession.Configuration {
        let source = localeLanguage(from: sourceLanguageCode)
        let target = localeLanguage(from: targetLanguage.bcp47Tag) ?? Locale.Language(identifier: "en")
        return TranslationSession.Configuration(source: source, target: target)
    }

    /// Checks `LanguageAvailability` off the main actor so UI never stalls or crashes offline.
    @concurrent
    nonisolated static func checkAvailability(
        sourceLanguageCode: String?,
        targetLanguage: RelayTargetLanguage
    ) async -> AppleTranslationAvailabilityState {
        let target = localeLanguage(from: targetLanguage.bcp47Tag) ?? Locale.Language(identifier: "en")
        guard let source = localeLanguage(from: sourceLanguageCode) else {
            let availability = LanguageAvailability()
            let supported = await availability.supportedLanguages
            let targetSupported = supported.contains { $0.languageCode == target.languageCode }
            return targetSupported
                ? .needsDownload
                : .unsupported("Target language \(targetLanguage.displayName) is not supported by Apple On-Device Translation.")
        }

        if source.languageCode == target.languageCode {
            return .unsupported("Source and target language are the same (\(targetLanguage.displayName)).")
        }

        let availability = LanguageAvailability()
        let status = await availability.status(from: source, to: target)
        switch status {
        case .installed:
            return .installed
        case .supported:
            return .needsDownload
        case .unsupported:
            return .unsupported("Apple On-Device Translation does not support this language pair on this Mac. Switch to MLS AI Provider.")
        @unknown default:
            return .unsupported("Apple On-Device Translation availability could not be determined for this pair.")
        }
    }

    /// Translates Modes 1 & 2a cues using an active `TranslationSession` delivered by `.translationTask(...)`,
    /// preserving every ASS `{...}` override block and `\N`/`\h` escape verbatim via `ASSTagSafeTranslationEnvelope`.
    nonisolated static func translate(
        request: RelayTranslationRequest,
        using session: sending TranslationSession,
        onProgress: @escaping @Sendable (_ completed: Int, _ total: Int) -> Void
    ) async throws -> RelayTranslationRunResult {
        try Task.checkCancellation()

        guard !request.primaryCues.isEmpty else {
            throw SubtitleRelayError.emptySourceCues
        }

        let eligibility = SubtitleRelayTranslationEngine.evaluateBackendEligibility(
            backend: .appleOnDeviceTranslation,
            mode: request.mode,
            hasGlossary: !request.glossary.isEmpty,
            hasCharacterSheet: !(request.characterSheet?.isEmpty ?? true),
            dualHonorificsEnabled: request.dualHonorificsEnabled,
            targetLanguage: request.targetLanguage
        )
        guard eligibility.isEligible else {
            throw SubtitleRelayError.backendIneligible(
                eligibility.reason ?? "Apple On-Device Translation is unavailable for this mode."
            )
        }

        // Prompt language pack installation cleanly if the pair is `.supported` but not yet downloaded.
        do {
            try await session.prepareTranslation()
        } catch let error as TranslationError {
            throw mapTranslationError(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AppleSubtitleTranslationError.translationFailed(error.localizedDescription)
        }

        try Task.checkCancellation()

        let anchoredCues = request.primaryCues
        var envelopesByID: [UUID: ASSTagSafeTranslationEnvelope] = [:]
        var skippedSignIDs = Set<UUID>()
        var translatableCueIDs: [UUID] = []

        for cue in anchoredCues {
            let envelope = ASSTagSafeTranslationEnvelope.extract(from: cue.rawText)
            envelopesByID[cue.cueID] = envelope
            if cue.isVectorDrawing || (cue.isSignOrTypeset && !request.includeSignsAndTypesets) {
                skippedSignIDs.insert(cue.cueID)
                continue
            }
            if !envelope.textSlots.isEmpty {
                translatableCueIDs.append(cue.cueID)
            }
        }

        let totalCues = translatableCueIDs.count
        var translatedSegmentsByCue: [UUID: [Int: String]] = [:]
        var completedCues = 0
        onProgress(0, totalCues)

        // Translate in cooperative batches so cancellation and progress stay responsive on long episodes.
        let cueBatchSize = max(1, min(20, request.batchSize))
        var cursor = 0
        while cursor < translatableCueIDs.count {
            try Task.checkCancellation()
            let end = min(translatableCueIDs.count, cursor + cueBatchSize)
            let batchCueIDs = Array(translatableCueIDs[cursor..<end])

            var batchRequests: [TranslationSession.Request] = []
            for cueID in batchCueIDs {
                guard let envelope = envelopesByID[cueID] else { continue }
                for (segOffset, text) in envelope.translatableSegmentTexts.enumerated() {
                    batchRequests.append(TranslationSession.Request(
                        sourceText: text,
                        clientIdentifier: "\(cueID.uuidString)|\(segOffset)"
                    ))
                }
            }

            if !batchRequests.isEmpty {
                do {
                    for try await response in session.translate(batch: batchRequests) {
                        try Task.checkCancellation()
                        guard let clientID = response.clientIdentifier,
                              let splitIdx = clientID.lastIndex(of: "|"),
                              let cueID = UUID(uuidString: String(clientID[..<splitIdx])),
                              let segOffset = Int(clientID[clientID.index(after: splitIdx)...])
                        else { continue }
                        translatedSegmentsByCue[cueID, default: [:]][segOffset] = response.targetText
                    }
                } catch is CancellationError {
                    session.cancel()
                    throw CancellationError()
                } catch let error as TranslationError {
                    throw mapTranslationError(error)
                } catch {
                    throw AppleSubtitleTranslationError.translationFailed(error.localizedDescription)
                }
            }

            completedCues = end
            onProgress(completedCues, totalCues)
            cursor = end
        }

        var draftItems: [RelayCueDraftItem] = []
        draftItems.reserveCapacity(anchoredCues.count)
        for (offset, cue) in anchoredCues.enumerated() {
            let wasSkipped = skippedSignIDs.contains(cue.cueID)
            let envelope = envelopesByID[cue.cueID] ?? ASSTagSafeTranslationEnvelope.extract(from: cue.rawText)
            let translatedText: String
            if wasSkipped {
                translatedText = cue.rawText
            } else if let segMap = translatedSegmentsByCue[cue.cueID] {
                let ordered = envelope.translatableSegmentTexts.enumerated().map { idx, original in
                    segMap[idx] ?? original
                }
                translatedText = envelope.reinject(translatedSegments: ordered)
            } else {
                translatedText = cue.rawText
            }

            draftItems.append(RelayCueDraftItem(
                cueID: cue.cueID,
                index: offset + 1,
                startMs: cue.startMs,
                endMs: cue.endMs,
                styleName: cue.styleName,
                actorName: cue.actorName,
                isItalic: cue.isItalic,
                isTopZone: cue.isTopZone,
                isSignOrTypeset: cue.isSignOrTypeset,
                originalCueText: cue.rawText,
                translatedText: translatedText,
                wasSkippedAsSign: wasSkipped,
                isIncluded: !wasSkipped
            ))
        }

        return RelayTranslationRunResult(
            mode: request.mode,
            backend: .appleOnDeviceTranslation,
            targetLanguage: request.targetLanguage,
            timingAnchor: .keepForeignSubTiming,
            items: draftItems,
            omittedTranscriptIntervals: [],
            skippedSignCount: skippedSignIDs.count,
            providerLabel: "Apple On-Device Translation"
        )
    }

    private nonisolated static func mapTranslationError(_ error: TranslationError) -> Error {
        switch error {
        case .notInstalled:
            return AppleSubtitleTranslationError.languagePackDownloadRequired
        case .unsupportedSourceLanguage, .unsupportedTargetLanguage, .unsupportedLanguagePairing:
            return AppleSubtitleTranslationError.unsupportedLanguagePair(
                error.localizedDescription
            )
        case .alreadyCancelled:
            return CancellationError()
        default:
            return AppleSubtitleTranslationError.translationFailed(error.localizedDescription)
        }
    }
}

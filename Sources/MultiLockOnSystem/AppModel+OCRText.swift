import AppKit
import MultiLockOnSystemKit
import SwiftData

// MARK: - 20n-QA2 (S-158) Doubtful words and punctuation

/// The dictionary of macOS, which works offline. It remembers each word for one pass over an episode.
@MainActor
final class SystemWordChecker: @MainActor OCRWordChecker {
    private let isKnown: (String) -> Bool
    private var answers: [String: Bool] = [:]

    init(isKnown: @escaping (String) -> Bool) { self.isKnown = isKnown }

    func isKnownWord(_ word: String) -> Bool {
        if let answer = answers[word] { return answer }
        let answer = isKnown(word)
        answers[word] = answer
        return answer
    }
}

extension AppModel {
    /// Flags doubtful words, commas and periods of an episode after Stage 1 and after Stage 2, which also lowers their
    /// confidence (`SubtitleCue.textConfidence`). No text changes. Lines that somebody wrote, approved or locked and the lines
    /// of a song are left out. With `onlyFlagged`, flags can only go away.
    func checkOCRText(for jobUID: UUID, onlyFlagged: Bool = false) {
        let cues = fetchCues(for: jobUID).filter { !$0.isNoise }.sorted { $0.startMs < $1.startMs }
        let spoken = cues.filter { !$0.song.isKaraoke }
        guard !spoken.isEmpty else { return }
        let language = writtenLanguage(of: spoken.map(\.editedText)), words = SystemWordChecker(isKnown: dictionaryCheck(language: language))
        // 20n-QA7: a word that comes close to a name of the show is a doubt too.
        let names = spellingNames(for: jobUID)
        let check = OCRTextConfidence(
            vocabulary: names.vocabulary, words: words, checksPunctuation: language.hasPrefix("en"),
            names: GlossaryNameSuggester(resolver: names) { words.isKnownWord($0) }
        )
        for (place, cue) in cues.enumerated() {
            let isFlagged = cue.flagReasonsRaw.contains("“")
            guard !cue.song.isKaraoke, !cue.keepsSongText, !cue.hasSettledText else {
                if isFlagged { cue.setTextFindings([]) }
                continue
            }
            guard isFlagged || !onlyFlagged else { continue }
            // A sign is no sentence, so nothing goes on after it.
            let next = cue.isSign ? nil : cues[(place + 1)...].first { $0.zoneRaw == cue.zoneRaw && !$0.isSign }.map {
                OCRTextConfidence.NextLine(text: $0.editedText, pauseMs: $0.startMs - cue.endMs)
            }
            let text = cue.isDualSpeaker && !cue.secondaryText.isEmpty ? "\(cue.editedText)\n- \(cue.secondaryText)" : cue.editedText
            let findings = check.findings(in: text, next: next)
            if isFlagged || !findings.isEmpty { cue.setTextFindings(findings) }
            if !findings.isEmpty, !onlyFlagged { cue.isVerified = false }
        }
    }

    /// Lines whose only flags are doubts about a text that somebody has settled since. The count of a query still has them.
    func settledFindingCount(for jobUID: UUID) -> Int {
        let doubted = FetchDescriptor<SubtitleCue>(predicate: #Predicate {
            $0.jobUID == jobUID && !$0.isVerified && !$0.isNoise && $0.flagReasonsRaw.contains("“")
        })
        return ((try? container.mainContext.fetch(doubted)) ?? []).count { !$0.isFlagged }
    }
}

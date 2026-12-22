/// Recommends where to go after a job finishes in Capture & Queue.
public struct ExtractionNextStep: Equatable, Sendable {
    public enum Destination: Equatable, Sendable {
        case sttCompare
        case flaggedReview
        case theaterQC
        case export
    }

    public struct Action: Equatable, Sendable {
        public var destination: Destination
        public var title: String
        public var help: String
    }

    /// Counts for one finished job. Leave out cues marked as noise.
    public struct Counts: Equatable, Sendable {
        public var cues = 0
        /// Cues with a transcript from Stage 1.5.
        public var sttLines = 0
        /// Unverified transcript lines, including mismatches.
        public var sttUnverified = 0
        /// Unverified lines whose meaning differs from the OCR text, and lines OCR missed.
        public var sttMismatches = 0
        public var flagged = 0

        public init(cues: Int = 0, sttLines: Int = 0, sttUnverified: Int = 0, sttMismatches: Int = 0, flagged: Int = 0) {
            self.cues = cues
            self.sttLines = sttLines
            self.sttUnverified = sttUnverified
            self.sttMismatches = sttMismatches
            self.flagged = flagged
        }
    }

    public var summary: String
    public var primary: Action
    public var secondary: Action?

    /// Returns `nil` when the job has no cues to act on.
    public static func recommend(_ counts: Counts, canOpenTheaterQC: Bool) -> ExtractionNextStep? {
        guard counts.cues > 0 else { return nil }

        var facts = ["Extracted \(plural(counts.cues, "cue"))"]
        if counts.sttLines > 0 {
            facts.append(counts.sttMismatches > 0
                ? plural(counts.sttMismatches, "STT mismatch", "STT mismatches")
                : "\(plural(counts.sttUnverified, "STT line")) unverified")
        }
        facts.append(counts.flagged > 0 ? "\(counts.flagged) flagged" : "Nothing flagged")
        let summary = facts.joined(separator: " • ")

        let flagged = Action(
            destination: .flaggedReview, title: "Review Flagged Cues (\(counts.flagged))",
            help: "Open Flagged Review for this job (⌘3)"
        )
        if counts.sttUnverified > 0 {
            let count = counts.sttMismatches > 0 ? counts.sttMismatches : counts.sttUnverified
            return ExtractionNextStep(
                summary: summary,
                primary: Action(
                    destination: .sttCompare, title: "Review in STT Compare (\(count))",
                    help: "Open STT Compare for this job (⌘4)"
                ),
                secondary: counts.flagged > 0 ? flagged : nil
            )
        }
        let export = Action(destination: .export, title: "Export & Master…", help: "Open Export & Mastering for this job (⌘E)")
        if counts.flagged > 0 {
            return ExtractionNextStep(summary: summary, primary: flagged, secondary: nil)
        }
        guard canOpenTheaterQC else { return ExtractionNextStep(summary: summary, primary: export, secondary: nil) }
        return ExtractionNextStep(
            summary: summary,
            primary: Action(
                destination: .theaterQC, title: "Verify in Theater QC", help: "Watch this job with its subtitles (⌃⌘T)"
            ),
            secondary: export
        )
    }

    private static func plural(_ count: Int, _ one: String, _ many: String? = nil) -> String {
        "\(count) \(count == 1 ? one : many ?? one + "s")"
    }
}

import MultiLockOnSystemKit
import SwiftUI

extension AppModel {
    /// Reads a hardsub or bitmap episode's OCR text off the main actor. AI Drafts and text subtitles get no match.
    func refreshHonorificsSourceMatch(for jobUID: UUID) async {
        guard let job = fetchJob(uid: jobUID), !job.isAIDraft else {
            honorificsSourceMatches[jobUID] = nil
            return
        }
        let source = HonorificsSourceMatchEngine.Source(kind: job.inputSourceKind, path: job.sourcePath)
        let engine = HonorificsSourceMatchEngine(customSuffixes: resolvedPreset(for: job)?.customHonorifics.map(\.suffix) ?? [])
        let lines = fetchCues(for: jobUID).filter { !$0.isNoise }.map { $0.engineBText.isEmpty ? $0.engineAText : $0.engineBText }
        let match = await BackgroundIO.run { engine.match(lines: lines, source: source) }
        guard !Task.isCancelled, honorificsSourceMatches[jobUID] != match else { return }
        honorificsSourceMatches[jobUID] = match
    }
}

/// Marks the English track that repeats a hardsub or bitmap source. It shows nothing for any other source.
/// The page around it needs `.tracksHonorificsSource(of:)`.
struct HonorificsSourceBadge: View {
    @Environment(AppModel.self) private var model
    let jobUID: UUID?

    var body: some View {
        if let jobUID, let match = model.honorificsSourceMatches[jobUID] {
            StatusBadge(title: "Source: \(match.track.rawValue)", symbol: "star.fill", tone: .ready)
                .fixedSize()
                .help(help(match))
                .accessibilityLabel("The \(match.track.rawValue) track matches the source subtitles")
        }
    }

    private func help(_ match: HonorificsSourceMatch) -> String {
        switch match.track {
        case .enm:
            let count = "\(match.honorificCount) \(match.honorificCount == 1 ? "honorific" : "honorifics")"
            return "enm matches the source. Its on-screen subtitles use \(count), such as \(match.examples.joined(separator: ", "))."
        case .eng:
            return "eng matches the source. Its on-screen subtitles use no honorifics in \(match.lineCount) \(match.lineCount == 1 ? "line" : "lines")."
        }
    }
}

private struct HonorificsSourceTracker: ViewModifier {
    @Environment(AppModel.self) private var model
    let jobUID: UUID?

    private struct Key: Equatable {
        let jobUID: UUID?
        let cues: UInt64
        let caches: Int
    }

    func body(content: Content) -> some View {
        content.task(id: Key(jobUID: jobUID, cues: model.exportRevision, caches: model.cacheRevision)) {
            guard let jobUID else { return }
            await model.refreshHonorificsSourceMatch(for: jobUID)
        }
    }
}

extension View {
    /// Keeps the episode's `HonorificsSourceBadge` current while this view is on screen.
    func tracksHonorificsSource(of jobUID: UUID?) -> some View {
        modifier(HonorificsSourceTracker(jobUID: jobUID))
    }
}

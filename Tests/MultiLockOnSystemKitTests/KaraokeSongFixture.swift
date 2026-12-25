import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit

/// One `Dialogue:` line of a script.
struct ScriptEvent: Equatable {
    var layer: Int
    var start: Int
    var end: Int
    var style: String
    var text: String

    init(_ line: Substring) {
        let parts = line.dropFirst("Dialogue: ".count).split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false).map(String.init)
        func cs(_ time: String) -> Int {
            let digits = time.split(whereSeparator: { ":.".contains($0) }).compactMap { Int($0) }
            return ((digits[0] * 60 + digits[1]) * 60 + digits[2]) * 100 + digits[3]
        }
        (layer, start, end, style, text) = (Int(parts[0])!, cs(parts[1]), cs(parts[2]), parts[3], parts[9])
    }

    var letters: String { text.replacing(/\{[^}]*\}/, with: "") }
    var isShape: Bool { text.contains(#"\p1}"#) }

    /// All groups of numbers of a tag such as `\clip`.
    func numbers(_ tag: String) -> [[Double]] {
        text.components(separatedBy: "\\\(tag)(").dropFirst().compactMap { $0.split(separator: ")").first?.split(separator: ",").compactMap { Double($0) } }
    }
}

/// 19g: a sung line, and what `ASSExporter` makes of it.
enum Song {
    static let usual = KaraokeEffectAmount()

    /// `sora ni saku hana` in 3 seconds: 7 syllables.
    static func karaoke(_ animation: KaraokeAnimation, _ fill: KaraokeTagStyle = .kf, lead: Int = 60, style: KaraokeStyle = KaraokeStyle()) -> CueKaraoke {
        CueKaraoke(
            leadCs: lead, syllables: ["so", "ra ", "ni ", "sa", "ku ", "ha", "na"].map { .init(text: $0, durationCs: 28) }, tagStyle: fill,
            style: style.animated(animation)
        )
    }

    /// 19i: when the line of `script` is on screen, in hundredths of a second.
    static func window(_ animation: KaraokeAnimation, end: Int = 4_000) -> Range<Int> {
        let leads: (inMs: Int, outMs: Int) = animation.choreography?.leads(at: .alone, startMs: 1_000) ?? (0, 0)
        return (100 - leads.inMs / 10)..<((end + leads.outMs) / 10)
    }

    static func script(_ karaoke: CueKaraoke, end: Int = 4_000, width: Int = 1_920, height: Int = 1_080) -> String {
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: end, text: karaoke.text, karaoke: karaoke)
        return ASSExporter.render([cue], options: SubtitleExportOptions(videoWidth: width, videoHeight: height))
    }

    static func events(_ karaoke: CueKaraoke, end: Int = 4_000, width: Int = 1_920, height: Int = 1_080) -> [ScriptEvent] {
        script(karaoke, end: end, width: width, height: height).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    /// Everything that libass needs to read an event: whole override blocks, whole brackets, and numbers that are numbers.
    /// - Parameter start: 19i: a line with a choreography is there before it is sung.
    static func problems(_ event: ScriptEvent, start: Int = 100, end: Int) -> [String] {
        let text = event.text
        var problems: [String] = []
        if event.start >= event.end || event.start < start || event.end > end { problems.append("times") }
        if text.count(where: { $0 == "{" }) != text.count(where: { $0 == "}" }) || text.count(where: { $0 == "(" }) != text.count(where: { $0 == ")" }) { problems.append("brackets") }
        if text.contains("nan") || text.contains("inf") { problems.append("numbers") }
        // An event has one place, and moves once.
        if text.count(of: "\\pos(") + text.count(of: "\\move(") > 1 { problems.append("places") }
        // `\t` inside of `\t` is nothing that a player reads.
        if text.contains(#/\\t\([^()]*\\t\(/#) { problems.append("nested") }
        // 19i: a shape of straight lines has at least three points, all in whole pixels.
        for shape in text.matches(of: /\\i?clip\(m ([^)]*)\)/) {
            let parts = shape.output.1.split(separator: " "), points = parts.filter { $0 != "l" }.map { Int($0) }
            if parts.filter({ $0 == "l" }).count != 1 || points.contains(nil) || points.count < 6 || !points.count.isMultiple(of: 2) { problems.append("shape \(shape.output.1)") }
        }
        for clip in event.numbers("clip") + event.numbers("iclip") where clip.count != 4 && !(clip.isEmpty && text.contains("clip(m ")) || clip.count == 4 && (clip[0] > clip[2] || clip[1] > clip[3]) { problems.append("clip \(clip)") }
        for origin in event.numbers("org") where origin.count != 2 { problems.append("origin \(origin)") }
        for move in event.numbers("move") where move.count != 4 && move.count != 6 || move.count == 6 && (move[4] < 0 || move[5] < move[4] || move[5] > Double(event.end - event.start) * 10) {
            problems.append("move \(move)")
        }
        return problems
    }
}

extension String {
    func count(of part: String) -> Int { components(separatedBy: part).count - 1 }
}

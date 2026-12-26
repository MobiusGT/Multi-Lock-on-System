import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import Testing
@testable import MultiLockOnSystem

/// 19n: every signature effect, handoff, transition and new preset goes through the renderer that mpv and IINA have.
@Suite("19n Signature effects in libass", .serialized)
struct KaraokeSignatureRenderTests {
    private typealias Libass = KaraokeAnimeGenreRenderTests

    /// The rules of mpv and IINA that a picture does not show. The tests of the kit check the others.
    private static func problems(_ script: String) -> [Substring] { events(script).filter { $0.contains(#/\\t\([^()]*\\i?clip\(m/#) } + (events(script).count > 1_200 ? ["too many events"] : []) }

    /// The events that someone sees, by the place in the script, with where they are.
    private static func seen(_ script: String, at times: [Double]) async throws -> [[Int: CGRect]] {
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: Libass.size, times: .seconds(times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var found: [[Int: CGRect]] = []
        for try await sample in PsychoFrameTools.inspectASS(request) {
            found.append(Dictionary(sample.events.compactMap { event in event.isolatedBounds.map { (event.index, $0) } }) { first, _ in first })
        }
        return found
    }

    private static func events(_ script: String) -> [Substring] { script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") } }

    // MARK: Presets and effects

    @Test("Every new preset is drawn while its line is sung, and its shapes are drawn too", arguments: KaraokePresetCategory.signatures)
    func presets(_ category: KaraokePresetCategory) async throws {
        for preset in category.presets {
            let script = try Libass.script("kimi no koe ga", preset), times = [1.6, 1.9, 2.2, 2.5, 2.8, 3.1, 3.4], events = Self.events(script)
            #expect(Self.problems(script) == [] && events.count <= KaraokeAnimation.maxEventsPerLine)
            // What was sung is gone with some of them, so less is left at the end.
            let isGone = preset.animation.signatures.contains(where: \.changesSungText)
            for (time, frame) in zip(times, try await Libass.frames(script, at: times)) { #expect(Libass.ink(frame) > (isGone ? 500 : 1_500), "\(preset.name) at \(time): \(Libass.ink(frame))") }
            let shown = try await Self.seen(script, at: times)
            #expect(shown.count == times.count && shown.allSatisfy { !$0.isEmpty }, "\(preset.name)")
            let shapes = events.indices.filter { events[$0].contains("\\p1}") }
            #expect(shapes.isEmpty || shown.contains { !$0.keys.filter(shapes.contains).isEmpty } || preset.animation.choreography != nil, "\(preset.name) has shapes that nobody sees")
        }
    }

    @Test("Each way to set an effect changes the picture, in rows and in columns", arguments: KaraokeSignatureFXKind.allCases)
    func effects(_ kind: KaraokeSignatureFXKind) async throws {
        let times = [1.3, 1.62, 1.8, 2.4, 3.2]
        for fill in [KaraokeTagStyle.k, .ko] {
            let plain = try await Libass.frames(Libass.script("kimi no koe ga", .init(name: "", fill: fill, animation: .none)), at: times).map(\.rgbaData)
            let options: [KaraokeSignatureOption?] = kind.options.isEmpty ? [nil] : kind.options
            for option in options {
                let animation = KaraokeAnimation(signatures: [.init(kind, option: option)]), script = try Libass.script("kimi no koe ga", .init(name: "", fill: fill, animation: animation))
                let frames = try await Libass.frames(script, at: times), name = "\(kind) \(option.map(\.rawValue) ?? "") \(fill)"
                #expect(Self.problems(script) == [] && frames.allSatisfy { Libass.ink($0) > 500 } && frames.map(\.rgbaData) != plain, "\(name): \(frames.map(Libass.ink))")
            }
        }
    }

    // MARK: Two lines

    /// The first line is sung from 1 s to 2.5 s, and the next one 0.4 s later.
    private static func pair(_ transition: KaraokeLineTransitionConfig, gap: Int = 400) throws -> String {
        func cue(_ index: Int, _ start: Int, _ text: String) throws -> ExportableSubtitleCue {
            var karaoke = try #require(CueKaraoke(evenly: text, durationMs: 1_500, tagStyle: .kf, style: KaraokeStyle().animated(.init(choreography: .init(transition: transition)))))
            karaoke.leadCs = 0
            return ExportableSubtitleCue(index: index, startMs: start, endMs: start + 1_500, text: text, karaoke: karaoke)
        }
        return try ASSExporter.render([cue(1, 1_000, "kimi no koe"), cue(2, 2_500 + gap, "sora no uta")], options: SubtitleExportOptions(videoWidth: Libass.size.width, videoHeight: Libass.size.height))
    }

    /// Of all the text of one line, without its bars, blades and lights.
    private static func area(_ shown: [Int: CGRect], _ events: [Substring], of letters: Set<Character>) -> CGRect? {
        let boxes = shown.filter { place, _ in
            let text = events[place].replacing(/\{[^}]*\}/, with: "").split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false).last ?? ""
            return !events[place].contains("\\p1}") && text.contains(where: letters.contains)
        }.values
        return boxes.isEmpty ? nil : boxes.reduce(CGRect.null) { $0.union($1) }
    }

    @Test("In a knock-off both lines are there, and never on top of each other before they touch", arguments: KaraokeKnockOffPhysics.allCases)
    func knockOff(_ physics: KaraokeKnockOffPhysics) async throws {
        let times = [2.45, 2.55, 2.62, 2.68, 2.74, 2.8, 2.86, 3.2]
        for direction in KaraokeKnockOffDirection.allCases {
            let script = try Self.pair(.init(handoff: .knockOff, direction: direction, physics: physics)), events = Self.events(script), name = "\(physics) \(direction)"
            #expect(Self.problems(script) == [])
            let shown = try await Self.seen(script, at: times)
            // Only letters that one of the two lines has.
            let first = shown.map { Self.area($0, events, of: ["k", "m", "i"]) }, second = shown.map { Self.area($0, events, of: ["s", "r", "u", "t"]) }
            #expect(first[0] != nil && second[0] == nil && first[7] == nil && second[7] != nil, "\(name)")
            #expect(zip(first, second).contains { $0 != nil && $1 != nil }, "\(name)")
            // Until they touch in the middle of the gap, there is room between them. A few pixels are the soft edges.
            for (place, time) in times.enumerated() where time < 2.69 {
                guard let a = first[place], let b = second[place] else { continue }
                let both = a.insetBy(dx: 6, dy: 6).intersection(b.insetBy(dx: 6, dy: 6))
                #expect(both.isNull || both.width * both.height < 0.06 * a.width * a.height, "\(name) at \(time): \(a) \(b)")
            }
            // The same home for both.
            #expect(abs((first[0]?.midX ?? 0) - 640) < 30 && abs((second[7]?.midX ?? 0) - 640) < 30, "\(name)")
        }
    }

    @Test("A slash shows its blade, the bands of the first line, and the next one behind them", arguments: 2...4) func slash(_ bands: Int) async throws {
        for direction in [KaraokeKnockOffDirection.left, .right] {
            let script = try Self.pair(.init(handoff: .slashIntoPieces, direction: direction, bands: bands)), events = Self.events(script), times = [2.45, 2.56, 2.62, 2.7, 2.78, 2.86, 3.2]
            #expect(Self.problems(script) == [] && !script.contains("clip(m"))
            let shown = try await Self.seen(script, at: times)
            #expect(shown.contains { seen in seen.keys.contains { events[$0].contains("\\p1}") } }, "The blade")
            #expect(shown.contains { Self.area($0, events, of: ["k", "m"]) != nil && Self.area($0, events, of: ["s", "r", "u", "t"]) != nil })
            #expect(Self.area(shown[0], events, of: ["s", "r", "u", "t"]) == nil && Self.area(shown[6], events, of: ["k", "m", "i"]) == nil)
        }
    }

    @Test("Each transition brings a line in before it is sung and takes it out after it", arguments: KaraokeWholeLineTransition.allCases) func transition(_ kind: KaraokeWholeLineTransition) async throws {
        for fill in KaraokeTagStyle.allCases {
            // Sung from 1.5 s, with 0.5 s more on both sides.
            let animation = KaraokeAnimation(choreography: .init(leadInMs: 500, leadOutMs: 500, transition: .init(entry: kind, exit: kind)))
            let script = try Libass.script("kimi no koe ga", .init(name: "", fill: fill, animation: animation)), inks = try await Libass.frames(script, at: [0.45, 0.72, 0.8, 1.2, 2.5, 3.9, 4.2, 4.3, 4.6]).map(Libass.ink)
            let full = inks[4]
            #expect(Self.problems(script) == [] && full > 1_500 && inks[0] == 0 && inks[8] == 0, "\(kind) \(fill): \(inks)")
            #expect(inks[1] + inks[2] > 100 && inks[6] + inks[7] > 100 && inks[3] > full / 2 && inks[5] > full / 2, "\(kind) \(fill): \(inks)")
        }
    }

    // MARK: Colors

    @Test("A gradient has its first color at the top or at the bottom, and goes up with a letter that jumps") func gradients() async throws {
        /// The mean red and blue of the upper and the lower third.
        func thirds(_ gradient: KaraokeGradientConfig, at time: Double, beats: [KaraokeBeatEffect: KaraokeEffectAmount] = [:]) async throws -> (top: (red: Double, blue: Double), bottom: (red: Double, blue: Double)) {
            let script = try Libass.script("nn", .init(name: "", fill: .k, animation: .init(beats: beats, gradient: gradient)), style: KaraokeStyle(fontSize: 160))
            let frame = try #require(try await Libass.frames(script, at: [time]).first), data = frame.rgbaData
            var rows: [Int: (red: Double, blue: Double, count: Double)] = [:]
            for y in 0..<frame.height {
                for x in 0..<frame.width {
                    let place = y * frame.bytesPerRow + x * 4, (red, green, blue) = (Double(data[place]), Double(data[place + 1]), Double(data[place + 2]))
                    // Only the inside of the letters: the edges are dark.
                    guard data[place + 3] > 250, red + blue > 200, green < 60 else { continue }
                    let row = rows[y] ?? (0, 0, 0)
                    rows[y] = (row.red + red, row.blue + blue, row.count + 1)
                }
            }
            let used = rows.keys.sorted(), third = max(1, used.count / 3)
            func mean(_ keys: ArraySlice<Int>) -> (red: Double, blue: Double) {
                let all = keys.compactMap { rows[$0] }, count = max(1, all.reduce(0) { $0 + $1.count })
                return (all.reduce(0) { $0 + $1.red } / count, all.reduce(0) { $0 + $1.blue } / count)
            }
            return (mean(used.prefix(third)), mean(used.suffix(third)))
        }
        let stops = ["#FF0000", "#0000FF"], down = try await thirds(.init(stops: stops), at: 3.9), up = try await thirds(.init(stops: stops, isReversed: true), at: 3.9)
        #expect(down.top.red > down.bottom.red + 60 && down.bottom.blue > down.top.blue + 60, "\(down)")
        #expect(up.bottom.red > up.top.red + 60 && up.top.blue > up.bottom.blue + 60, "\(up)")
        // While the first letter is in the air, its colors are the same as on the ground.
        let jump: [KaraokeBeatEffect: KaraokeEffectAmount] = [.typeJumpHold: .init(intensity: 2)]
        let synced = try await thirds(.init(stops: stops, isMotionSynced: true), at: 2.2, beats: jump), free = try await thirds(.init(stops: stops), at: 2.2, beats: jump)
        #expect(synced.top.red > free.bottom.red || synced.bottom.blue >= free.bottom.blue, "\(synced) \(free)")
        #expect(synced.bottom.blue > synced.top.blue + 60, "\(synced)")
    }

    // MARK: Pictures

    /// Frames side by side, to look at them. `SHOTS` is the folder.
    @Test("Pictures for a look at the new effects", .enabled(if: ProcessInfo.processInfo.environment["SHOTS"] != nil), arguments: KaraokePresetCategory.signatures)
    func look(_ category: KaraokePresetCategory) async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["SHOTS"]), all = category.presets
        // `LOOK` has names of presets for a closer look, separated by commas.
        let names = ProcessInfo.processInfo.environment["LOOK"]?.split(separator: ",").map(String.init), presets = names.map { names in all.filter { names.contains($0.name) } } ?? all
        guard !presets.isEmpty else { return }
        let columns = 8, half = names == nil ? 0.5 : 0.9, (width, height) = (300, 150), usual: [Double] = category == .lineHandoffs ? [0.75, 0.95, 1.5, 2.2, 2.56, 2.68, 2.78, 2.88] : [1.2, 1.56, 1.66, 1.8, 2.0, 2.3, 3.0, 3.8]
        let times = names == nil || category == .lineHandoffs ? usual : [1.55, 1.62, 1.7, 1.78, 1.86, 1.95, 2.1, 2.4]
        let context = try #require(CGContext(
            data: nil, width: columns * width, height: presets.count * height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.24, blue: 0.32, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: columns * width, height: presets.count * height))
        for (row, preset) in presets.enumerated() {
            let script = try category == .lineHandoffs && preset.animation.lineTransition != nil ? Self.pair(preset.animation.lineTransition ?? .init()) : Libass.script("kimi no koe", preset, style: KaraokeStyle(fontSize: 80))
            for (column, frame) in try await Libass.frames(script, at: times).enumerated() {
                let cell = CGRect(x: column * width, y: (presets.count - 1 - row) * height, width: width - 4, height: height - 4)
                guard let image = KaraokePreviewThumbnailCache.image(of: frame) else { continue }
                context.saveGState()
                context.clip(to: cell)
                // The lower part of the picture, half as large.
                let left = names == nil ? cell.midX - 640 * half : cell.minX + 60 - 540 * half, foot = cell.minY + 4
                context.draw(image, in: CGRect(
                    x: left + frame.placementRect.minX * half, y: foot + (720 - frame.placementRect.maxY) * half, width: CGFloat(frame.width) * half, height: CGFloat(frame.height) * half
                ))
                context.restoreGState()
            }
        }
        try NSBitmapImageRep(cgImage: #require(context.makeImage())).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(category.rawValue).png"))
    }
}

import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import Testing
@testable import MultiLockOnSystem

@Suite("19u Elements, balloons and stagecraft in libass", .serialized)
struct Milestone19uRenderTests {
    /// The numbers of the lines that someone sees something of, at each moment.
    private static func shown(_ script: String, at times: [Double]) async throws -> [Set<Int>] {
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var found: [Set<Int>] = []
        for try await sample in PsychoFrameTools.inspectASS(request) { found.append(Set(sample.events.filter { $0.visiblePixelCount > 0 }.map(\.index))) }
        return found
    }

    private static func shapes(_ script: String) -> Set<Int> {
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        return Set(events.indices.filter { events[$0].contains("\\p1}") })
    }

    @Test("Every preset paints shapes and readable lyrics, and moves", arguments: KaraokePresetCategory.elementsAndStage)
    func render(_ category: KaraokePresetCategory) async throws {
        for preset in category.presets {
            let script = try KaraokeAnimeGenreRenderTests.script("ho shi no hi ka ri", preset), staged = preset.animation.lineTransition != nil
            let times = staged ? [0.55, 0.72, 0.88, 2.14, 4.14, 4.32, 4.49] : [1.18, 1.64, 2.24, 2.88, 3.27, 3.84]
            let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
            #expect(frames.count == times.count && frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 1_200 }, "\(preset.name)")
            #expect(Set(frames.map(\.rgbaData)).count >= times.count - 1, "\(preset.name)")

            let shapes = Self.shapes(script), shown = try await Self.shown(script, at: times), drawings = shown.map { $0.intersection(shapes).count }
            #expect(drawings.count == times.count && drawings.contains { $0 > 0 } && shown.contains { !$0.subtracting(shapes).isEmpty }, "\(preset.name) \(drawings)")
            if staged { #expect(drawings.prefix(3).contains { $0 > 0 } && drawings.suffix(3).contains { $0 > 0 }, "\(preset.name) \(drawings)") }
        }
    }

    @Test("Each of the 32 styles is a picture of its own, and the words stay on top of it")
    func styles() async throws {
        var pictures = Set<Data>()
        for style in KaraokeElementStyle.all {
            let script = try KaraokeAnimeGenreRenderTests.script("ho shi no hi ka ri", .init(name: "Test", fill: .kf, animation: .init(signatures: [.init(.elementalForce, element: style)])))
            let shown = try await Self.shown(script, at: [1.6, 1.75, 2.3]), shapes = Self.shapes(script)
            #expect(shown.count == 3 && shown.allSatisfy { !$0.subtracting(shapes).isEmpty } && shown.contains { !$0.isDisjoint(with: shapes) }, "\(style)")
            pictures.insert(try #require(try await KaraokeAnimeGenreRenderTests.frames(script, at: [2.3]).first).rgbaData)
        }
        #expect(pictures.count == 32)
    }

    @Test("Pop and vanish leaves nothing of the word, and the color reveal leaves all of it")
    func balloons() async throws {
        func ink(_ option: KaraokeSignatureOption) async throws -> [Int] {
            let script = try KaraokeAnimeGenreRenderTests.script("ho shi no hi ka ri", .init(name: "Test", fill: .kf, animation: .init(signatures: [.init(.balloonInflatePop, option: option)])))
            return try await KaraokeAnimeGenreRenderTests.frames(script, at: [1.2, 3.95]).map(KaraokeAnimeGenreRenderTests.ink)
        }
        let vanish = try await ink(.popAndVanish), reveal = try await ink(.colorReveal)
        #expect(vanish.count == 2 && vanish[0] > 2_000 && vanish[1] < vanish[0] / 10)
        #expect(reveal.count == 2 && reveal[1] > reveal[0] * 7 / 10)
    }
}

@MainActor @Suite("19u Customizer", .serialized)
struct Milestone19uAppTests {
    @Test("Effects, elements, styles, cards and shows are found by name, and the shelf of the line opens")
    func browser() {
        let browser = KaraokeEffectBrowser()
        for fx in KaraokeSignatureCategory.creative.kinds {
            browser.search = fx.title
            #expect(browser.parts.contains(.signature), "\(fx)")
            #expect(!fx.help.isEmpty && (fx.options.isEmpty || !fx.optionTitle.isEmpty) && (fx.usualToggle != nil) == (fx.toggle != nil), "\(fx)")
        }
        for title in KaraokeElementFamily.all.map(\.title) + KaraokeElementStyle.all.map(\.title) {
            browser.search = title
            #expect(browser.parts.contains(.signature), "\(title)")
        }
        for title in KaraokeWholeLineTransition.allCases[21...].map(\.title) + KaraokeCardFace.allCases.map(\.title) + KaraokeStageShow.allCases.map(\.title) {
            browser.search = title
            #expect(browser.parts.contains(.transition), "\(title)")
        }
        browser.search = ""
        var choice = KaraokeAnimationChoice()
        choice.animation = KaraokeAnimation(signatures: [.init(.elementalForce, element: .darkVortex)])
        browser.set(.part(.signature), isOpen: true, for: choice)
        #expect(browser.isOpen(.group(.signature(.creative))))
    }

    @Test("Every element, style, card and show has a name and a help of its own")
    func words() {
        let titles = KaraokeElementStyle.all.map(\.title), helps = KaraokeElementStyle.all.map(\.help)
        #expect(Set(titles).count == 32 && Set(helps).count == 32 && Set(KaraokeElementFamily.all.map(\.title)).count == 8)
        #expect((titles + KaraokeElementFamily.all.map(\.title) + KaraokeCardFace.allCases.map(\.title) + KaraokeStageShow.allCases.map(\.title)).allSatisfy { !$0.isEmpty })
        #expect(helps.allSatisfy { !$0.isEmpty && !$0.hasSuffix(".") })
    }

    @Test("One change undoes all selected lines and skips locked text")
    func undo() throws {
        let studio = try Studio()
        defer { studio.close() }
        let all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        studio.cues[1].cueLocks = .text
        var animation = KaraokeAnimation(signatures: [.init(.elementalForce, element: .realityRift), .init(.balloonInflatePop, option: .popAndVanish)])
        animation.lineTransition = .init(entry: .cardFlip, exit: .velvetCurtain, cardFace: .playingCard, stageShow: .dualSpotlights, encoreConfetti: true)
        studio.step { studio.model.setKaraokeAnimation(animation, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == animation && studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }
}

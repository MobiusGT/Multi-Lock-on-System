import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import Testing
@testable import MultiLockOnSystem

@Suite("19t Iconic effects and cinematic cuts in libass", .serialized)
struct Milestone19tRenderTests {
    @Test("Every preset paints shapes and readable lyrics", arguments: KaraokePresetCategory.iconic)
    func render(_ category: KaraokePresetCategory) async throws {
        for preset in category.presets {
            let script = try KaraokeAnimeGenreRenderTests.script("ho shi no hi ka ri", preset)
            let staged = preset.animation.lineTransition != nil
            let times = staged ? [0.55, 0.72, 0.88, 2.14, 4.14, 4.32, 4.49] : [1.18, 1.64, 2.24, 2.88, 3.27, 3.84]
            let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
            #expect(frames.count == times.count, "\(preset.name)")
            #expect(frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 1_200 }, "\(preset.name)")

            var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(times))
            request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
            let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
            let shapes = Set(events.indices.filter { events[$0].contains("\\p1}") })
            var drawings = [Int](), lyrics = false
            for try await sample in PsychoFrameTools.inspectASS(request) {
                let shown = Set(sample.events.filter { $0.visiblePixelCount > 0 }.map(\.index))
                #expect(shown.allSatisfy(events.indices.contains), "\(preset.name)")
                drawings.append(shown.intersection(shapes).count)
                if !shown.subtracting(shapes).isEmpty { lyrics = true }
            }
            #expect(drawings.count == times.count && lyrics && drawings.contains { $0 > 0 }, "\(preset.name) \(drawings)")
            if staged {
                #expect(drawings.prefix(3).contains { $0 > 0 } && drawings.suffix(3).contains { $0 > 0 }, "\(preset.name) \(drawings)")
            }
        }
    }
}

@MainActor @Suite("19t Customizer", .serialized)
struct Milestone19tAppTests {
    @Test("The signature shelf and transitions are searchable and open for the selected animation")
    func browser() {
        let browser = KaraokeEffectBrowser()
        for fx in KaraokeSignatureCategory.iconic.kinds {
            browser.search = fx.title
            #expect(browser.parts.contains(.signature))
            #expect(!fx.help.isEmpty && (fx.options.isEmpty || !fx.optionTitle.isEmpty))
            #expect((fx.usualToggle != nil) == (fx.toggle != nil))
        }
        for cut in KaraokeWholeLineTransition.allCases.suffix(14) {
            browser.search = cut.title
            #expect(browser.parts.contains(.transition))
        }
        browser.search = ""
        var choice = KaraokeAnimationChoice()
        choice.animation = KaraokeAnimation(signatures: [.init(.plasmaWings)])
        browser.set(.part(.signature), isOpen: true, for: choice)
        #expect(browser.isOpen(.group(.signature(.iconic))))
    }

    @Test("One change undoes all selected lines and skips locked text")
    func undo() throws {
        let studio = try Studio()
        defer { studio.close() }
        let all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        studio.cues[1].cueLocks = .text
        var animation = KaraokeAnimation(signatures: [.init(.octagonalBarrier, option: .barrierWall)])
        animation.lineTransition = .init(entry: .hyperBeamSweep, beamPalette: .positronCannon, emitter: .cannon, sweep: .twinClash)
        studio.step { studio.model.setKaraokeAnimation(animation, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == animation && studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }
}

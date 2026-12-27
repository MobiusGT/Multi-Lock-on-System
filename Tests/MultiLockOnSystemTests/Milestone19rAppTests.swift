import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 19r: every impact and every new preset as libass draws them.
@Suite("19r Impacts and presets in libass", .serialized)
struct Milestone19rRenderTests {
    /// Which events of a script can be seen at some moments, by their places among its `Dialogue:` lines.
    private func shown(_ script: String, at times: [Double], _ name: String) async throws -> (events: [String], shown: Set<Int>) {
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(String.init)
        var shown: Set<Int> = [], samples = 0
        for try await sample in PsychoFrameTools.inspectASS(request) {
            samples += 1
            #expect(sample.events.contains { $0.visiblePixelCount > 0 }, "\(name)")
            shown.formUnion(sample.events.filter { $0.isolatedBounds != nil }.map(\.index))
        }
        #expect(samples == times.count && shown.allSatisfy(events.indices.contains), "\(name)")
        return (events, shown)
    }

    private func start(_ event: String) -> Double? {
        event.split(separator: ",", maxSplits: 2).dropFirst().first.map { $0.split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 } }
    }

    @Test("Each of the 25 can be seen a moment after the guide landed", arguments: KaraokeBounceImpactFamily.allCases) func impacts(_ family: KaraokeBounceImpactFamily) async throws {
        for kind in family.impacts {
            func script(_ impact: KaraokeBounceImpact) throws -> String {
                let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: .catPaw, guideMotion: KaraokeGuideMotion(squashes: true, impact: impact)).varied
                return try KaraokeAnimeGenreRenderTests.script("ko ko ro no u ta", KaraokeAnimationPreset(name: kind.title, fill: .kf, animation: animation))
            }
            // 21i: the guide moves up to make room for them, so its layer is not compared.
            func rest(_ line: String) -> String { String(line.drop { $0 != "," }) }
            let with = try script(KaraokeBounceImpact(kind)), before = Set(try script(.none).split(separator: "\n").map { rest(String($0)) }), lines = with.split(separator: "\n").map(String.init)
            let sparks = lines.filter { $0.hasPrefix("Dialogue:") && $0.contains("\\p1}") && !before.contains(rest($0)) }, starts = Set(sparks.compactMap(start)).sorted()
            #expect(!sparks.isEmpty, "\(kind)")
            // Half a frame short of a tenth of a second after everything that starts.
            let times = starts.map { $0 + 0.09 }, (events, shown) = try await shown(with, at: times, kind.title)
            let hidden = events.indices.filter { sparks.contains(events[$0]) && !shown.contains($0) }
            #expect(hidden.isEmpty, "\(kind): \(hidden.count) of \(sparks.count), such as \(hidden.first.map { events[$0] } ?? "")")
        }
    }

    @Test("Every new preset is drawn by libass", arguments: [KaraokePresetCategory.bounceImpacts, .butterflyDrops, .fullTurnDrops]) func presets(_ category: KaraokePresetCategory) async throws {
        let times = [1.65, 2.0, 2.35, 2.7, 3.05, 3.35]
        for preset in category.presets {
            let script = try KaraokeAnimeGenreRenderTests.script("ho shi no hi ka ri", preset), frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
            #expect(frames.count == times.count)
            // Letters that fell already are not there any more.
            for frame in frames.prefix(4) { #expect(KaraokeAnimeGenreRenderTests.ink(frame) > 1_200, "\(preset.name): \(KaraokeAnimeGenreRenderTests.ink(frame))") }
            let (events, shown) = try await shown(script, at: Array(times.prefix(4)), preset.name)
            #expect(!shown.isDisjoint(with: events.indices.filter { events[$0].contains("\\p1}") }) && !shown.isDisjoint(with: events.indices.filter { !events[$0].contains("\\p1}") }), "\(preset.name)")
        }
    }
}

@MainActor @Suite("19r Settings of impacts and butterflies, undo and locks", .serialized)
struct Milestone19rAppTests {
    @MainActor @Observable fileprivate final class Chosen {
        var choice = KaraokeAnimationChoice()
        @ObservationIgnored var settled = 0
        var steps: KaraokeChoiceSteps { KaraokeChoiceSteps(choice: Bindable(self).choice) { _ in self.settled += 1 } }
    }

    /// Builds the steps in its body, so a row follows every change.
    private struct Host<Row: View>: View {
        let chosen: Chosen
        @ViewBuilder let row: (KaraokeChoiceSteps) -> Row

        var body: some View {
            let _ = chosen.choice
            row(chosen.steps).padding(Space.lg).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Surface.sheet)
        }
    }

    private func wells(in view: NSView?) -> Int { (view is NSColorWell ? 1 : 0) + (view?.subviews ?? []).map { wells(in: $0) }.reduce(0, +) }

    @Test("The settings of an impact come with it, each change is one step, and none takes them away", .timeLimit(.minutes(1))) func impact() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen()
        defer { page.close() }
        chosen.choice.animation = KaraokeAnimation(fillEffect: .bouncingBallGuide)
        page.show(Host(chosen: chosen) { KaraokeBounceImpactEditor(steps: $0) }.environment(page.model), size: CGSize(width: 640, height: 260))
        try await page.wait("The picker") { page.describes("Impact") }
        #expect(!page.describes("Trigger") && !page.describes("Intensity"))

        chosen.steps.change { $0.animation.setBounceImpact(.shockwaveRing) }
        #expect(chosen.settled == 1 && chosen.choice.animation.guideMotion?.impact == KaraokeBounceImpact(.shockwaveRing))
        try await page.wait("Its settings") { page.describes("Trigger") && page.describes("Intensity") && page.describes("Colors") }

        chosen.steps.change { $0.animation.setGuide(\.impact.colorMode, .customAccent) }
        try await page.wait("The color") { wells(in: page.window.contentView) == 1 }
        chosen.steps.change { $0.animation.setGuide(\.impact.accentHex, "#12AB34") }
        try await page.wait("The way back") { !page.buttons("Usual Color").isEmpty }
        try await page.press("Usual Color") { chosen.choice.animation.guideMotion?.impact.accentHex == "" }
        #expect(chosen.settled == 4)

        chosen.steps.change { $0.animation.setBounceImpact(.none) }
        #expect(chosen.settled == 5 && chosen.choice.animation.guideMotion == nil)
        try await page.wait("Only the picker") { !page.describes("Trigger") }
    }

    @Test("A butterfly is one switch, and its swarm and pollen come with it", .timeLimit(.minutes(1))) func butterfly() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen()
        defer { page.close() }
        chosen.choice.animation = KaraokeAnimation(fillEffect: .bouncingBallGuide)
        page.show(Host(chosen: chosen) { KaraokeFlutterDropEditor(steps: $0) }.environment(page.model), size: CGSize(width: 640, height: 200))
        let title = "Flutter from Syllable to Syllable", scatter = "Scatter Sung Syllables & Pollen"
        try await page.wait("The switch") { !page.buttons(title, role: .checkBox).isEmpty }
        #expect(page.buttons(scatter, role: .checkBox).isEmpty)
        _ = try #require(page.buttons(title, role: .checkBox).first).perform(NSSelectorFromString("accessibilityPerformPress"))
        #expect(chosen.settled == 1 && chosen.choice.animation.guideMotion?.flutterDrop == KaraokeFlutterDrop() && chosen.choice.animation.guideIcon == CompositeVectorIcon.luminousButterfly)
        try await page.wait("Its settings") { page.describes("Flight") && !page.buttons(scatter, role: .checkBox).isEmpty }
        _ = try #require(page.buttons(scatter, role: .checkBox).first).perform(NSSelectorFromString("accessibilityPerformPress"))
        #expect(chosen.settled == 2 && chosen.choice.animation.guideMotion?.flutterDrop?.scattersSyllables == true)
    }

    @Test("All of it is one ⌘Z step for every chosen line and leaves a line with locked text alone") func undo() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        var animation = try #require(KaraokeAnimationPreset.curated.first { $0.name == "Swarm Swallowtail Cascade" }).animation
        animation.signatures = [KaraokeSignatureFX(.rotateDown360, option: .somersault)]
        studio.step { model.setKaraokeAnimation(animation, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == animation && studio.cues[1].karaokeRaw == before[1])
        animation.setBounceImpact(.noteBurst)
        studio.step { model.setKaraokeAnimation(animation, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation.guideMotion?.impact.kind == .noteBurst && studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues[0].karaoke?.animation.guideMotion?.impact.kind == .spiritWisp)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }

    @Test("The search finds them, and their rows open for a line that has them") func browser() {
        let browser = KaraokeEffectBrowser()
        for word in ["Shockwave", "Bounce Impact", "Butterfly Flutter", "Pollen", "Held"] {
            browser.search = word
            #expect(browser.parts.contains(.fill), "\(word)")
        }
        browser.search = "360"
        #expect(!browser.parts.isEmpty)
        // Titles and explanations of the four full turns of a line, and of the ones of a syllable
        let lines: [KaraokeLineEffect] = [.cartwheelDrop360, .somersaultDrop360, .spiralDrop360, .lineDrop360]
        #expect(Set(lines.map(\.title)).count == 4 && Set(KaraokeSignatureFXKind.rotateDown360.options.map(\.title)).count == 4)
    }
}

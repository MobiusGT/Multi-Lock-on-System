import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 19q: what libass really draws, because the hitbox is only right when a player agrees with it.
@Suite("19q The guide touches the letters in libass", .serialized)
struct KaraokeOpticalGuideRenderTests {
    /// Empty rows between the guide and the letter below it, as the guide lands. The line has one syllable, sung from 1.5 s.
    private static func gap(_ text: String, _ motion: KaraokeGuideMotion?, icon: CompositeVectorIcon?) async throws -> Int {
        let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: motion)
        let script = try KaraokeAnimeGenreRenderTests.script(text, .init(name: "", fill: .k, animation: animation), style: KaraokeStyle(fontName: text.first?.isASCII == true ? "Arial" : "Hiragino Sans", fontSize: 90, shadowDepth: 0))
        let frame = try #require(try await KaraokeAnimeGenreRenderTests.frames(script, at: [1.5]).first), row = frame.bytesPerRow
        let isDrawn = frame.rgbaData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Bool] in
            (0..<frame.height).map { y in (0..<frame.width).contains { raw[y * row + $0 * 4 + 3] > 40 } }
        }
        let top = try #require(isDrawn.firstIndex(of: true)), end = isDrawn[top...].firstIndex(of: false) ?? isDrawn.endIndex
        return (isDrawn[end...].firstIndex(of: true) ?? end) - end
    }

    private static let texts = ["a", "e", "h", "d", "K", "私", "の"]

    @Test("It touches short and tall letters alike, and a gap has the pixels that it says", arguments: [nil, "Cat Paw Stamp", "Nimbus Cloud", "Ringed Kunai"])
    func contact(_ name: String?) async throws {
        let icon = try name.map { name in try #require((CompositeVectorIcon.builtIn + CompositeVectorIcon.bounceGuides).first { $0.name == name }) }
        for text in Self.texts {
            let near = try await Self.gap(text, .init(), icon: icon), far = try await Self.gap(text, .init(contactOffsetPx: 8), icon: icon)
            #expect(near <= 1 && (6...9).contains(far), "\(text): \(near), \(far)")
        }
    }

    @Test("Without the option the gap is what the letter leaves, as before") func before() async throws {
        let short = try await Self.gap("a", nil, icon: nil), tall = try await Self.gap("h", nil, icon: nil)
        #expect(short >= tall + 8, "\(short), \(tall)")
    }
}

@MainActor @Suite("19q The guide and the shapes in the Customizer", .serialized)
struct KaraokeGuideEditorTests {
    @MainActor @Observable fileprivate final class Chosen {
        var choice = KaraokeAnimationChoice()
        @ObservationIgnored var settled = 0
        var steps: KaraokeChoiceSteps { KaraokeChoiceSteps(choice: Bindable(self).choice) { _ in self.settled += 1 } }
    }

    /// The Customizer makes the steps again whenever the choice changes, and so does this.
    private struct Host<Row: View>: View {
        let chosen: Chosen
        @ViewBuilder let row: (KaraokeChoiceSteps) -> Row

        var body: some View {
            let _ = chosen.choice
            row(chosen.steps).padding(Space.lg).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Surface.sheet)
        }
    }

    private func press(_ page: Page, _ title: String) throws {
        let box = try #require(page.buttons(title, role: .checkBox).first, "\(title)")
        _ = box.perform(NSSelectorFromString("accessibilityPerformPress"))
    }

    @Test("The hitbox is one step to turn on and off, and its slider comes and goes with it", .timeLimit(.minutes(1))) func contact() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen()
        defer { page.close() }
        chosen.choice.animation = KaraokeAnimation(fillEffect: .bouncingBallGuide)
        page.show(Host(chosen: chosen) { KaraokeGuideContactRow(steps: $0) }.environment(page.model), size: CGSize(width: 640, height: 160))
        try await page.wait("The switch") { !page.buttons("Optical Hitbox", role: .checkBox).isEmpty }
        #expect(!page.describes("Guide Contact Offset"), "A line of before has it off")
        try press(page, "Optical Hitbox")
        #expect(chosen.settled == 1 && chosen.choice.animation.guideMotion == .init())
        try await page.wait("The slider") { page.describes("Guide Contact Offset") }
        KaraokeLibraryUITests.shoot(page.window.contentView, "guide-contact")
        try press(page, "Optical Hitbox")
        #expect(chosen.settled == 2 && chosen.choice.animation.guideMotion == nil)
    }

    @Test("An icon with parts has a color for each by its name, and one button for all of them to go back", .timeLimit(.minutes(1))) func parts() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen(), icon = try #require(CompositeVectorIcon.bounceGuides.first)
        defer { page.close() }
        chosen.choice.animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: .init())
        let usual = chosen.choice
        page.show(Host(chosen: chosen) { KaraokeIconRow(use: "the ball", icon: icon, steps: $0, hasPartColors: true) { $0.animation.setGuideIcon($1) } }.environment(page.model), size: CGSize(width: 640, height: 240))
        try await page.wait("The parts") { icon.parts.allSatisfy { page.describes($0.label) } }
        #expect(page.isEnabled("Reset Colors") == false && !page.describes("Layer 1"))
        chosen.steps.change { $0.animation.setGuideColor("#0A0B0C", ofPart: icon.parts[0].label) }
        #expect(chosen.settled == 1 && chosen.choice.animation.paintedGuide?.parts[0].colorHex == "#0A0B0C" && chosen.choice.animation.guideIcon == icon)
        try await page.wait("Something to reset") { page.isEnabled("Reset Colors") == true }
        KaraokeLibraryUITests.shoot(page.window.contentView, "guide-parts")
        try await page.press("Reset Colors") { chosen.choice == usual }
        #expect(chosen.settled == 2)
    }

    @Test("Shapes that someone chooses are varied in the same step, Uniform stays, and Shuffle Seed is one step", .timeLimit(.minutes(1))) func variation() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen()
        defer { page.close() }
        chosen.steps.change { $0.animation.particles = KaraokeParticleLayer(shape: .heart) }
        #expect(chosen.settled == 1 && chosen.choice.animation.variation == KaraokeEffectVariation())
        page.show(Host(chosen: chosen) { KaraokeVariationRow(steps: $0) }.environment(page.model), size: CGSize(width: 640, height: 120))
        try await page.wait("The button") { page.isEnabled("Shuffle Seed") == true }
        KaraokeLibraryUITests.shoot(page.window.contentView, "variation")
        try await page.press("Shuffle Seed") { chosen.choice.animation.variation == KaraokeEffectVariation().shuffled }
        #expect(chosen.settled == 2)
        chosen.steps.change { $0.animation.variation = nil }
        chosen.steps.change { $0.animation.particles?.density = 1 }
        #expect(chosen.settled == 4 && chosen.choice.animation.variation == nil, "Another change does not turn it on again")
        try await page.wait("Nothing to shuffle") { page.isEnabled("Shuffle Seed") == false }
        chosen.steps.change { $0.animation.variation = KaraokeEffectVariation(seed: 5) }
        chosen.steps.change { $0.animation.particles = nil }
        #expect(chosen.choice.animation == .none)
    }

    @Test("Colors, an order and a hitbox go on the lines in one undo step each, and a locked line keeps its own") func undo() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        var animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, particles: .init(shape: .star), guideIcon: CompositeVectorIcon.bounceGuides[4], guideMotion: .init()).varied, made: [String?] = []
        let changes: [(inout KaraokeAnimation) -> Void] = [
            { _ in }, { $0.setGuideColor("#0A0B0C", ofPart: CompositeVectorIcon.bounceGuides[4].parts[1].label) }, { $0.variation = $0.variation?.shuffled }, { $0.setGuide(\.contactOffsetPx, -2) },
            { $0.resetGuideColors() },
        ]
        for change in changes {
            change(&animation)
            studio.step { model.setKaraokeAnimation(animation, fill: .kf, of: all, undoManager: studio.undo) }
            #expect(studio.cues[0].karaoke?.animation == animation && studio.cues[1].karaokeRaw == before[1])
            made.append(studio.cues[0].karaokeRaw)
        }
        for step in made.dropLast().reversed() {
            studio.undo.undo()
            #expect(studio.cues[0].karaokeRaw == step && studio.cues[1].karaokeRaw == before[1])
        }
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }

    @Test("The chooser has the new guides by theme", .timeLimit(.minutes(1))) func chooser() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        var chosen: [String] = []
        page.show(KaraokeIconChooser(shelf: KaraokeIconShelf(), current: nil, undoManager: nil) { chosen.append($0.name) }.background(Surface.sheet), size: CGSize(width: 420, height: 1_600))
        let first = try #require(KaraokeGuideTheme.allCases.first?.icons.first)
        try await page.wait("The themes") { page.describes(KaraokeGuideTheme.allCases[0].title) && !page.buttons(first.name).isEmpty }
        KaraokeLibraryUITests.shoot(page.window.contentView, "guide-chooser")
        try await page.press(first.name) { chosen == [first.name] }
    }
}

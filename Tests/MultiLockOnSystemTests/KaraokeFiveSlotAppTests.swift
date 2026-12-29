import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftUI
import Synchronization
import Testing

/// Counts what the gallery asks for, and draws nothing.
private final class CountedPreviews: Sendable {
    private let names = Mutex<[String]>([])

    var drawn: [String] { names.withLock { $0 } }

    func cache() -> KaraokePreviewThumbnailCache {
        KaraokePreviewThumbnailCache(layout: nil) { sample in
            self.names.withLock { $0.append(sample.name) }
            let context = CGContext(
                data: nil, width: KaraokePreviewSample.tileWidth, height: KaraokePreviewSample.tileHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            return Array(repeating: try #require(context?.makeImage()), count: KaraokePreviewSample.frameCount)
        }
    }
}

@Suite("19h Five slots in the app", .serialized, .onScreen)
@MainActor
struct KaraokeFiveSlotAppTests {
    private static let usual = KaraokeEffectAmount()

    /// The Karaoke page with its animations open.
    private func openPage(_ previews: CountedPreviews = CountedPreviews(), height: CGFloat = 1_700) async throws -> Page {
        let page = try Page(lines: 1, mode: .compact)
        page.model.subReviewTools.animations.previews = previews.cache()
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: height))
        #expect(previews.drawn.isEmpty, "Nothing is drawn before someone opens the library")
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        return page
    }

    // MARK: Pictures

    @Test("Only the cards in view are drawn, and the others when someone filters for them", .timeLimit(.minutes(1))) func lazy() async throws {
        let previews = CountedPreviews(), page = try await openPage(previews), gallery = page.model.subReviewTools.animations.gallery
        defer { page.close() }
        for _ in 0..<12 { try await page.settle() }
        let all = gallery.shelves(of: page.model.subReviewTools.animations).flatMap(\.presets).count, first = previews.drawn
        #expect(all > 180 && !first.isEmpty && first.count < 48, "\(first.count) of \(all)")
        // **None** is the chosen one, so it has a still picture and moves.
        #expect(first.count { $0 != "None" } == Set(first).subtracting(["None"]).count && !first.contains("Neon Hollow Pulse"), "\(first)")
        gallery.filter = .category(.gradientsHollow)
        try await page.wait("The cards of the filter") { !page.buttons("Gradients & Hollow Glow").isEmpty && previews.drawn.contains("Fire Core") }
        for _ in 0..<6 { try await page.settle() }
        #expect(previews.drawn.count < 48 + KaraokePresetCategory.gradientsHollow.presets.count && !previews.drawn.contains("Letter Plunge"))
    }

    // MARK: Slots

    @Test("The gradient slot switches a palette on, and adds and takes away colors, one undo step each", .timeLimit(.minutes(1))) func gradient() async throws {
        let page = try await openPage(), model = page.model, undo = try #require(page.window.undoManager)
        defer { page.close() }
        func gradient() -> KaraokeGradientConfig? { model.karaokeRenderConfig.animation.gradient }
        model.subReviewTools.animations.gallery.page = .customize
        // Wait for the last row of the lazy palette grid to be visible.
        let last = try #require(KaraokeGradientPalette.builtIn.last)
        try await page.press("Fill & Gradients") { !page.buttons(last.name).isEmpty }
        // Theme colors also include Sakura. Identify the gradient tiles by their own help.
        for palette in KaraokeGradientPalette.builtIn {
            let tiles = page.buttons("\(palette.name) multi-color gradient")
            #expect(tiles.count == 1 && (tiles.first as AnyObject).accessibilityLabel?() == palette.name, "\(palette.name)")
        }
        #expect(page.buttons("Add Color").isEmpty)
        try await page.press("Fire") { gradient() == KaraokeGradientConfig(.fire, isMotionSynced: true) }
        try await page.press("Current Settings") { !page.buttons("Add Color").isEmpty }
        try await page.press("Add Color") { gradient()?.stops.count == 4 }
        try await page.press("Add Color") { gradient()?.stops.count == 5 }
        try await page.wait("Five are enough") { page.isEnabled("Add Color") == false }
        try await page.press("Remove Color 1") { gradient()?.stops.count == 4 && gradient()?.stops.first != KaraokeGradientPalette.fire.stops[0] }
        #expect(page.describes("The colors go from the top of the letters to the bottom (stacked \\clip)."))
        _ = try #require(page.buttons("Ultra", role: .checkBox).first).perform(NSSelectorFromString("accessibilityPerformPress"))
        try await page.wait("Twelve bands") { gradient()?.bands == 12 }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "five-slots-gradient")

        // Another direction has no bands, and only a gradient of both has two rows of colors.
        model.karaokeAnimationChoice.animation.gradient?.mode = .horizontalLine
        model.karaokeAnimationChoice.animation.gradient?.target = .both
        try await page.wait("Its own colors") { page.buttons("Ultra", role: .checkBox).isEmpty && !page.buttons("Own Colors for the Outline", role: .checkBox).isEmpty }
        _ = page.buttons("Own Colors for the Outline", role: .checkBox)[0].perform(NSSelectorFromString("accessibilityPerformPress"))
        try await page.wait("A second row") { gradient()?.outlineStops == gradient()?.stops && !page.buttons("Remove Outline Color 1").isEmpty }
        // A press here is no event of the app, so the step before may still be open.
        try await page.wait("The step before is closed") { undo.groupingLevel == 0 }
        try await page.press("Remove Outline Color 1") { gradient()?.outlineStops.count == 3 && gradient()?.stops.count == 4 }
        undo.undo()
        #expect(gradient()?.outlineStops.count == 4 && undo.undoActionName == "Karaoke Animation", "\(String(describing: gradient()))")
        try await page.press("No Gradient") { gradient() == nil }
        undo.undo()
        #expect(gradient()?.stops.count == 4)
    }

    @Test("Active sung effects and backdrop have sliders in Current Settings and selection summaries", .timeLimit(.minutes(1)))
    func slots() async throws {
        let page = try await openPage(height: 2_000), model = page.model
        defer { page.close() }
        model.subReviewTools.animations.gallery.page = .customize
        try await page.press("Outline & Beat") {
            ["Pop & Return", "Glow & Hollow Outline", "Pop-Off · What Leaves", "Pop-Off · How It Moves"].allSatisfy(page.describes)
        }
        try await page.press("Backdrop") { !page.buttons("Pop & Hold").isEmpty }
        try await page.press("Pop & Hold") { model.karaokeRenderConfig.animation.backdrop?.variant == .popAndHold }
        #expect(!page.describes("Pop & Return Intensity") && !page.describes("Backdrop Opacity"))
        model.karaokeAnimationChoice.animation = KaraokeAnimation(
            popReturn: .init(.tiltPop), glowOutline: .init(.neonPulseHollow), popOff: .init(structure: .detachOnly, physics: .windScatter), backdrop: .init(shape: .hexagon, variant: .popAndHold)
        )
        try await page.press("Current Settings") {
            ["Pop & Return Intensity", "Glow Outline Speed", "Pop-Off & Fall Speed", "Backdrop Size", "Backdrop Opacity", "Backdrop Speed"].allSatisfy(page.describes)
        }
        #expect(page.describes("Each syllable jumps up with a quick tilt.") && page.describes("Down and to the side, as in the wind."))
        #expect(page.describes("The sung letters fall away themselves, and nothing stays."))
        #expect(page.describes("The shape pops up behind each syllable and stays until the line ends."))
        try page.adjust("Backdrop Size", up: true)
        try await page.wait("Larger") { (model.karaokeRenderConfig.animation.backdrop?.scale ?? 0) > 1 }
        try page.adjust("Pop & Return Intensity", up: true)
        try await page.wait("Stronger") { (model.karaokeRenderConfig.animation.popReturn?.amount.intensity ?? 0) > 1 }
        #expect(page.window.undoManager?.undoActionName == "Karaoke Animation")
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "five-slots")
        // One that draws a shape of its own does not ask for one.
        #expect(page.describes("Backdrop Shape"))
        model.karaokeAnimationChoice.animation.backdrop?.variant = .equalizerBars
        try await page.wait("No shape to choose") { !page.describes("Backdrop Shape") }
        // 22b (S-194): what the page shows, not only what the model says.
        func value(_ tab: String) -> String? { page.buttons(tab).lazy.compactMap { $0.ask("accessibilityValue") as? String }.first }
        let choice = model.karaokeAnimationChoice, count = KaraokeEffectBrowser.activeComponents(in: choice).count
        #expect(count >= 4)
        try await page.wait("The number of active effects on the tab") { value("Current Settings") == "\(count) active" }
        #expect(value("Outline & Beat") == "Active" && value("Backdrop") == "Active")
        #expect(value("Particles") != "Active" && value("Line Scene") != "Active")
        #expect(page.describes("Backdrop Size") && page.describes("Pop-Off & Fall Speed") && !page.describes("Multi-Color Gradient"))
        func isChosen(_ option: String) -> Bool { page.buttons(option).contains { ($0 as AnyObject).isAccessibilitySelected?() == true } }
        try await page.press("Backdrop") { page.describes("Active selection on Backdrop") && !page.buttons("Equalizer").isEmpty }
        #expect(isChosen("Equalizer") && !isChosen("Pop & Hold") && !isChosen("Off"))
        try await page.press("Outline & Beat") { page.describes("Active selection on Outline & Beat") && !page.buttons("Tilt Pop").isEmpty }
        #expect(isChosen("Tilt Pop") && !isChosen("Squash Pop"))
        try await page.press("Fine-Tune in Current Settings") { page.describes("Backdrop Size") }
        // Taking the backdrop away takes its mark and its controls away.
        model.karaokeAnimationChoice.animation.backdrop = nil
        try await page.wait("No backdrop any more") { value("Backdrop") != "Active" && value("Current Settings") == "\(count - 1) active" && !page.describes("Backdrop Size") }
        #expect(KaraokeEffectBrowser.hasActiveSelection(on: .backdrop, in: choice))
        #expect(KaraokeEffectBrowser.hasActiveSelection(on: .beatAndOutline, in: choice))
        #expect(KaraokeAnimationEffects.Slot.backdrop.used(in: choice.animation) == ["Equalizer"])
        #expect(KaraokeAnimationEffects.Slot.popOff.used(in: choice.animation) == ["Letters Leave, Wind"])
        #expect(KaraokeEffectBrowser.Part.beat.used(in: choice) == ["Tilt Pop", "Neon Pulse", "Letters Leave, Wind"])
    }

    @Test("A change that changes nothing is no step, and a new shape gets the chosen colors") func steps() {
        final class Box { var choice = KaraokeAnimationChoice(), befores: [KaraokeAnimationChoice] = [] }
        let box = Box(), steps = KaraokeChoiceSteps(choice: Binding(get: { box.choice }, set: { box.choice = $0 })) { box.befores.append($0) }
        let kind = steps.binding({ $0.animation.popReturn?.kind }, { $0.animation.popReturn = $1.map { KaraokeVariant($0) } })
        kind.wrappedValue = .squashPop
        kind.wrappedValue = .squashPop
        #expect(kind.wrappedValue == .squashPop && box.befores == [KaraokeAnimationChoice()])
        kind.wrappedValue = nil
        #expect(box.choice.animation.isEmpty && box.befores.count == 2)
        #expect(KaraokeAnimationEffects.Slot.inUse(by: .none) == [.entrance])
        #expect(KaraokeAnimationEffects.Slot.inUse(by: KaraokeAnimation(gradient: .init(.ice), backdrop: .init())) == [.gradient, .backdrop])
    }

    // MARK: Sub Review

    @Test("Apply gives all five slots to the lines in one undo step, and lines with locked text keep theirs") func apply() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid))
        defer { studio.close() }
        let animation = KaraokeAnimation(
            entrances: [.mosaicTileReveal: Self.usual], beats: [.waveRipple: Self.usual], fillEffect: .liquidFill, particles: .init(shape: .butterfly, path: .snowfallDrift),
            gradient: .init(.sakura, target: .both, mode: .perCharacterStep), popReturn: .init(.squashPop), glowOutline: .init(.lingerPostSyllable), popOff: .init(physics: .floatUpEvaporate),
            backdrop: .init(shape: .crescentMoon, variant: .rotatingShapeBloom)
        )
        studio.cues[1].cueLocks = .text
        let before = studio.cues.map(\.karaokeRaw)
        studio.step { model.setKaraokeAnimation(animation, fill: .kf, palette: nil, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == animation && studio.cues[1].karaokeRaw == before[1] && studio.undo.undoActionName == "Karaoke Animation")
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
        studio.undo.redo()
        #expect(studio.cues[0].karaoke?.animation == animation && studio.cues[1].karaokeRaw == before[1])
    }

    @Test("The sheet opens the slots that a preset uses, plays it on its one stage, and fits the smallest window", .timeLimit(.minutes(1))) func sheet() async throws {
        let page = try Page(lines: 2, mode: .classic), model = page.model, shelf = model.subReviewTools.animations, cue = page.cues[0], previews = CountedPreviews()
        defer { page.close() }
        shelf.previews = previews.cache()
        cue.editedText = "ki mi no ko e"
        model.selectedCueUID = cue.uid
        model.spaceSyllablesEvenly(in: [cue.uid])
        #expect(previews.drawn.isEmpty)
        model.editKaraokeAnimation(of: [cue.uid])
        try await page.wait("The sheet") { page.window.shownSheet != nil && !page.buttons("Magical Girl").isEmpty }
        shelf.gallery.filter = .category(.popOffFall)
        try await page.wait("Pop-Off category") { !page.buttons("Falling Letters").isEmpty }
        try await page.press("Falling Letters") { shelf.draft?.choice.animation.popOff?.structure == .twoLayerLeaveBehind }
        #expect(previews.drawn.count < 48, "\(previews.drawn.count)")
        for _ in 0..<4 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.shownSheet?.contentView, "five-slots-library")
        shelf.gallery.page = .customize
        try await page.press("Current Settings") { page.describes("Pop-Off & Fall Intensity") && page.describes("Pop-Off & Fall Speed") }
        #expect(!page.buttons("Backdrop").isEmpty && !page.describes("Backdrop Size") && !page.describes("Multi-Color Gradient"))
        let size = try #require(page.window.shownSheet?.contentView?.fittingSize)
        #expect(size.width <= 832 && size.height <= 528, "\(size)")
        for _ in 0..<4 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.shownSheet?.contentView, "five-slots-sheet")
        try await page.press("Apply") { page.window.shownSheet == nil }
        #expect(cue.karaoke?.animation.popOff?.structure == .twoLayerLeaveBehind)
        page.window.undoManager?.undo()
        #expect(cue.karaoke?.animation.isEmpty == true)
    }

    // MARK: Words

    @Test("The search finds presets by the new slots, and every option has a name and an explanation of its own") func words() throws {
        let studio = try Studio(), shelf = studio.model.subReviewTools.animations, gallery = shelf.gallery
        defer { studio.close() }
        func found(_ search: String) -> [String] {
            gallery.search = search
            return gallery.shelves(of: shelf).flatMap(\.presets).map(\.name)
        }
        for (search, name) in [("shockwave", "Shockwave Hit"), ("arc drop", "Falling Letters"), ("neon pulse", "Neon Hollow Pulse"), ("letter by letter", "Pastel Mint Steps"), ("heavy glitch", "Glitch Slicer")] {
            #expect(found(search).contains(name) && found(search).count < 30, "\(search): \(found(search))")
        }
        #expect(found("light").count > 3 && found("sakura").contains("Falling Sakura"))
        func check(_ words: [(title: String, help: String)]) {
            #expect(Set(words.map(\.title)).count == words.count && Set(words.map(\.help)).count == words.count && words.allSatisfy { !$0.title.isEmpty && !$0.help.isEmpty && !$0.help.hasSuffix(".") })
        }
        check(KaraokeLineEffect.allCases.map { ($0.title, $0.help(isExit: false)) })
        check(KaraokeLineEffect.allCases.map { ($0.title, $0.help(isExit: true)) })
        check(KaraokeBeatEffect.allCases.map { ($0.title, $0.help) })
        check(KaraokeFillMode.allCases.map { ($0.title, $0.help) })
        check(KaraokeParticlePath.allCases.map { ($0.title, $0.help) })
        check(GradientMode.allCases.map { ($0.title, $0.help) })
        check(PopReturnVariant.allCases.map { ($0.title, $0.help) })
        check(GlowOutlineVariant.allCases.map { ($0.title, $0.help) })
        check(PopOffStructure.allCases.map { ($0.title, $0.help) })
        check(PopOffPhysics.allCases.map { ($0.title, $0.help) })
        check(BackdropPopVariant.allCases.map { ($0.title, $0.help) })
        check(KaraokeAnimationEffects.Slot.allCases.map { ($0.rawValue, $0.help) })
        // 19i
        check(LineDirection.allCases.map { ($0.title, $0.help) })
        check(EasingCurve.allCases.map { ($0.title, $0.help) })
        check(CascadeUnit.allCases.map { ($0.title, $0.help) })
        check(CascadeOrder.allCases.map { ($0.title, $0.help) })
        check(LineCollisionMode.allCases.map { ($0.title, $0.help) })
        check(AlternatingStagingMode.allCases.map { ($0.title, $0.help) })
        check(PairedTrackSyncMode.allCases.map { ($0.title, $0.help) })
        #expect(Set(KaraokeBackdropShape.allCases.map(\.title)).count == 23 && Set(DetachGranularity.allCases.map(\.title)).count == 3 && Set(GradientTarget.allCases.map(\.title)).count == 4)
    }
}

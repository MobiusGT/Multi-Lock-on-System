import AppKit
import Foundation
@testable import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 19n: the controls for signature effects, transitions, pairs and moving gradients.
@Suite("19n Signature effects in the app", .serialized, .onScreen)
@MainActor
struct KaraokeSignatureAppTests {
    private typealias Slot = KaraokeAnimationEffects.Slot

    /// The **Customize** page of the Karaoke page.
    private func openPage() async throws -> Page {
        let page = try Page(lines: 1, mode: .compact)
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_900))
        try await page.press("Animations · None") { !page.buttons("Magical Girl").isEmpty }
        page.model.subReviewTools.animations.gallery.page = .customize
        try await page.wait("Its slots") { !page.buttons("Signature Kinetics · None").isEmpty }
        return page
    }

    private func check(_ page: Page, _ name: String) throws {
        _ = try #require(page.buttons(name, role: .checkBox).first, "\(name)").perform(NSSelectorFromString("accessibilityPerformPress"))
    }

    /// A press in a test is no event of the app, so the step before may still be open.
    private func closeStep(_ page: Page) async throws {
        let undo = try #require(page.window.undoManager)
        try await page.wait("The step before is closed") { undo.groupingLevel == 0 }
    }

    private func undo(_ page: Page) async throws {
        try await closeStep(page)
        page.window.undoManager?.undo()
    }

    private func wells(in view: NSView?) -> Int { (view is NSColorWell ? 1 : 0) + (view?.subviews ?? []).map { wells(in: $0) }.reduce(0, +) }

    // MARK: Customize

    @Test("A signature effect is one checkbox with sliders, a switch and colors, and each change is one undo step", .timeLimit(.minutes(1))) func signatures() async throws {
        let page = try await openPage(), model = page.model
        defer { page.close() }
        func effect(_ kind: KaraokeSignatureFXKind) -> KaraokeSignatureFX? { model.karaokeRenderConfig.animation[signature: kind] }
        try await page.press("Signature Kinetics · None") { !page.buttons("3D & Camera").isEmpty && !page.buttons("Particles & Emblems").isEmpty }
        try await page.press("3D & Camera") { page.buttons("3D Seesaw", role: .checkBox).count == 1 && page.buttons("Domino Flip", role: .checkBox).count == 1 }
        #expect(!page.describes("3D Seesaw Angle"))
        try check(page, "3D Seesaw")
        try await page.wait("Its sliders") { effect(.seesaw3D) == .init(.seesaw3D) && page.describes("3D Seesaw Angle") && page.describes("3D Seesaw Beat") && page.describes("Rhythm") }
        #expect(page.window.undoManager?.undoActionName == "Karaoke Animation" && page.describes("The two ends of the line come closer in turns, like a seesaw."))
        try await closeStep(page)
        try page.adjust("3D Seesaw Angle", up: true)
        try await page.wait("Further") { (effect(.seesaw3D)?.values[0] ?? 0) > 28 }
        try await undo(page)
        #expect(effect(.seesaw3D)?.values[0] == 28)

        try check(page, "Domino Flip")
        try await page.wait("Its switch") { !page.buttons("On the Way Out", role: .checkBox).isEmpty }
        try check(page, "On the Way Out")
        try await page.wait("Out") { effect(.dominoWaveFlip)?.isOn == true }

        try await page.press("Ghosts") { !page.buttons("Pastel Fan", role: .checkBox).isEmpty }
        let shades = wells(in: page.window.contentView)
        try check(page, "Pastel Fan")
        try await page.wait("Three colors") { wells(in: page.window.contentView) == shades + 3 && page.buttons("Usual Colors").isEmpty }
        model.karaokeAnimationChoice.animation[signature: .chromaticFanSplit]?.setColor("#112233", at: 1)
        try await page.press("Usual Colors") { effect(.chromaticFanSplit)?.colors == KaraokeSignatureFXKind.chromaticFanSplit.usualColors }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "signature-effects")

        try await page.press("Particles & Emblems") { !page.buttons("Banner & Crest", role: .checkBox).isEmpty }
        try check(page, "Banner & Crest")
        try await page.wait("Its crest") { effect(.emblemBannerFrame)?.isOn == true && !page.buttons("Choose Icon…").isEmpty && !page.buttons("Beaded Rail", role: .checkBox).isEmpty }
        // A drive has its own colors, except for one.
        try check(page, "Drive Surge")
        try await page.wait("No color yet") { effect(.driveParticleSurge) != nil && page.describes("Drive Surge Height") }
        let crest = wells(in: page.window.contentView)
        model.karaokeAnimationChoice.animation[signature: .driveParticleSurge]?.setOption(.ownColor)
        try await page.wait("Its own color") { wells(in: page.window.contentView) == crest + 1 }
        try await page.press("Signature Kinetics") { !page.buttons("Signature Kinetics · 3D Seesaw, Domino Flip, Pastel Fan, Drive Surge, Banner & Crest").isEmpty }
    }

    @Test("19t An aura and transition details each undo in one step", .timeLimit(.minutes(1)))
    func iconicControls() async throws {
        let page = try await openPage(), model = page.model
        defer { page.close() }
        try await page.press("Signature Kinetics · None") { !page.buttons("Mecha, Cyber & Anime").isEmpty }
        try await page.press("Mecha, Cyber & Anime") { !page.buttons("Power-Up Ki Aura", role: .checkBox).isEmpty }
        try check(page, "Power-Up Ki Aura")
        try await page.wait("Aura controls") { page.describes("Power-Up Ki Aura Spread") && page.describes("Climax Tremor") }
        try await closeStep(page)
        try check(page, "Climax Tremor")
        try await page.wait("Tremor enabled") { model.karaokeRenderConfig.animation[signature: .powerAura]?.isOn == true }
        try await undo(page)
        #expect(model.karaokeRenderConfig.animation[signature: .powerAura]?.isOn == false)

        try await page.press("Line Entry, Exit & Handoff · None") { page.describes("Enters With") }
        model.karaokeAnimationChoice.animation.lineTransition = .init(entry: .hyperBeamSweep, exit: .mirrorShatter)
        try await page.wait("Beam and mirror controls") { page.describes("Emitter") && page.describes("Sweep") && page.describes("Mirror-Seam Flip") }
        try await page.press("Transition Details") { !page.describes("Emitter") }
        try await page.press("Transition Details") { page.describes("Emitter") }
        try await closeStep(page)
        try check(page, "Mirror-Seam Flip")
        try await page.wait("Mirror flip enabled") { model.karaokeRenderConfig.animation.lineTransition?.mirrorSeamFlip == true }
        try await undo(page)
        #expect(model.karaokeRenderConfig.animation.lineTransition == .init(entry: .hyperBeamSweep, exit: .mirrorShatter))
    }

    @Test("19u An element has styles, details open and close, and balloons, cards and shows undo in one step", .timeLimit(.minutes(1)))
    func creativeControls() async throws {
        let page = try await openPage(), model = page.model
        defer { page.close() }
        try await page.press("Signature Kinetics · None") { !page.buttons("Elements, Balloons & Creative").isEmpty }
        try await page.press("Elements, Balloons & Creative") { !page.buttons("Elemental Force", role: .checkBox).isEmpty }
        try check(page, "Elemental Force")
        try await page.wait("Element controls") { page.describes("Element") && page.describes("Style") && page.describes("Elemental Force Size") && page.describes("Flames lick up behind each syllable.") }
        #expect(model.karaokeRenderConfig.animation[signature: .elementalForce]?.element == .flameTongues)
        try await page.press("Elemental Force Details") { !page.describes("Elemental Force Size") }
        try await page.press("Elemental Force Details") { page.describes("Elemental Force Size") }
        model.karaokeAnimationChoice.animation[signature: .elementalForce]?.setElement(.eclipseCorona)
        try await page.wait("Another style") { page.describes("A black sun with a crown of light, and a diamond at its edge.") }
        try check(page, "Balloon Inflate & Pop")
        try await page.wait("Balloon controls") { page.describes("Balloon Inflate & Pop Size") || page.describes("Mode") }
        try await closeStep(page)
        try check(page, "Neon Tube Buzz & Ignite")
        try await page.wait("Neon") { model.karaokeRenderConfig.animation[signature: .neonTubeIgnite] != nil }
        try await undo(page)
        #expect(model.karaokeRenderConfig.animation[signature: .neonTubeIgnite] == nil && model.karaokeRenderConfig.animation[signature: .balloonInflatePop] != nil)

        try await page.press("Line Entry, Exit & Handoff · None") { page.describes("Enters With") }
        model.karaokeAnimationChoice.animation.lineTransition = .init(entry: .velvetCurtain, exit: .balloonFloatPop)
        try await page.wait("Show and balloons") { page.describes("Show") && !page.buttons("Encore Confetti", role: .checkBox).isEmpty && !page.buttons("Pop Together", role: .checkBox).isEmpty && !page.describes("Cards") }
        try await closeStep(page)
        try check(page, "Pop Together")
        try await page.wait("Together") { model.karaokeRenderConfig.animation.lineTransition?.balloonsPopTogether == true }
        try await undo(page)
        #expect(model.karaokeRenderConfig.animation.lineTransition == .init(entry: .velvetCurtain, exit: .balloonFloatPop))
        model.karaokeAnimationChoice.animation.lineTransition = .init(entry: .cardFlip)
        try await page.wait("Cards") { page.describes("Cards") && !page.describes("Show") && page.buttons("Pop Together", role: .checkBox).isEmpty }
    }

    @Test("Transitions, handoffs and pairs have rows of their own, and the choreography comes and goes with them", .timeLimit(.minutes(1))) func transitions() async throws {
        let page = try await openPage(), model = page.model
        defer { page.close() }
        func choreography() -> KaraokeLineChoreography? { model.karaokeRenderConfig.animation.choreography }
        try await page.press("Line Entry, Exit & Handoff · None") { page.describes("Enters With") && page.describes("Handoff") && !page.describes("Impact") }
        model.karaokeAnimationChoice.animation.lineTransition = .init(entry: .gravitySlamBounce, exit: .conveyorRibbon)
        try await page.wait("Its time") { page.describes("Line Entry, Exit & Handoff Duration") && page.describes("Enters: Falls into place, gives way and bounces.") && page.describes("Leaves: Rolls on and out of the picture.") }
        try page.adjust("Line Entry, Exit & Handoff Duration", up: true)
        try await page.wait("Slower") { (choreography()?.transition?.durationMs ?? 0) > 450 }
        try await undo(page)
        #expect(choreography()?.transition?.durationMs == 450)
        model.karaokeAnimationChoice.animation.lineTransition?.handoffMode = .knockOff
        try await page.wait("Where and how") { page.describes("Knocked") && page.describes("Impact") && page.describes("Line Entry, Exit & Handoff Longest Gap") && !page.describes("Blade") }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "transitions")
        model.karaokeAnimationChoice.animation.lineTransition?.handoffMode = .slashIntoPieces
        try await page.wait("The blade") { page.describes("Blade") && page.describes("Pieces") && !page.describes("Impact") }
        try await page.press("Line Entry, Exit & Handoff") { !page.buttons("Line Entry, Exit & Handoff · Gravity Slam → Conveyor, Slash into Pieces").isEmpty }
        // It has no effect of its own under **Whole Line**.
        #expect(!page.buttons("Whole Line · None").isEmpty)

        try await page.press("Paired Track Counter-FX · None") { !page.buttons("Swap the Colors", role: .checkBox).isEmpty }
        try check(page, "Swap the Colors")
        try await page.wait("Swapped") { choreography()?.pairedFX == .init(opposingColorInversion: true, counterPanDeltaPx: 0) }
        try page.adjust("Paired Track Counter-FX Counter-Pan", up: true)
        try await page.wait("Against each other") { (choreography()?.pairedFX?.counterPanDeltaPx ?? 0) > 0 }
        try await page.press("Paired Track Counter-FX") { !page.buttons("Paired Track Counter-FX · Swapped Colors, Counter-Pan").isEmpty }
    }

    @Test("A gradient is flipped with one click, flows, and follows the letters, one undo step each", .timeLimit(.minutes(1))) func gradient() async throws {
        let page = try await openPage(), model = page.model
        defer { page.close() }
        func gradient() -> KaraokeGradientConfig? { model.karaokeRenderConfig.animation.gradient }
        try await page.press("Fill · Instant") { !page.buttons("Multi-Color Gradients").isEmpty }
        try await page.press("Multi-Color Gradients") { !page.buttons("Fire Gradient").isEmpty }
        try await page.press("Fire Gradient") { gradient() == KaraokeGradientConfig(.fire, isMotionSynced: true) && !page.buttons("Flip Direction").isEmpty }
        try await page.press("Flip Direction") { gradient()?.isReversed == true }
        try await page.wait("Its words") { page.describes("The colors go from the foot of the letters to the top (stacked \\clip).") }
        #expect(!page.describes("Gradient Flow"))
        try check(page, "Flowing Colors")
        try await page.wait("They flow") { gradient()?.flowSeconds == KaraokeGradientConfig.usualFlow && page.describes("Gradient Flow") }
        try page.adjust("Gradient Flow", up: true)
        try await page.wait("Slower") { (gradient()?.flowSeconds ?? 0) > KaraokeGradientConfig.usualFlow }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "gradient-motion")
        try await closeStep(page)
        try check(page, "Follow Movement")
        try await page.wait("They stay") { gradient()?.isMotionSynced == false }
        try await undo(page)
        #expect(gradient()?.isMotionSynced == true)
        // Another palette brings only its colors.
        try await page.press("Ice Gradient") { gradient()?.stops == KaraokeGradientPalette.ice.stops && gradient()?.isReversed == true && gradient()?.flowSeconds != nil }
        try await page.press("Flip Direction") { gradient()?.isReversed == false }
        #expect(GradientMode.vertical.title(isReversed: true) == "Bottom to Top")
    }

    // MARK: Without a window

    @Test("A transition or a pair needs no choreography, takes it away again, and leaves one that was there") func ownership() {
        var animation = KaraokeAnimation()
        animation.lineTransition = .init(handoff: .knockOff)
        #expect(animation.choreography == KaraokeLineChoreography(entrance: nil, transition: .init(handoff: .knockOff)) && Slot.choreography.used(in: animation).isEmpty)
        animation.pairedTrackFX = .init()
        animation.lineTransition = .init()
        #expect(animation.lineTransition == nil && animation.pairedTrackFX == .init() && Slot.inUse(by: animation) == [.paired])
        animation.pairedTrackFX = .init(opposingColorInversion: false, counterPanDeltaPx: 0)
        #expect(animation == .none)
        animation.pairedTrackFX = nil
        #expect(animation == .none)
        animation.choreography = .init()
        animation.lineTransition = .init(entry: .magneticVacuum)
        #expect(Slot.choreography.used(in: animation) == ["Soft Fade"] && Slot.transition.used(in: animation) == ["Magnet → None"])
        animation.lineTransition = nil
        #expect(animation.choreography == .init())
        // The chorus shares its pair with the song, and has transitions of its own.
        let chorus = KaraokeLineChoreography(transition: .init(entry: .gravitySlamBounce)).following(.init(transition: .init(exit: .pageFlipRevolving), pairedFX: .init()))
        #expect(chorus.transition?.entryTransition == .gravitySlamBounce && chorus.pairedFX == .init())
    }

    @Test("Everything new has a name and an explanation of its own, and the search finds it") func words() throws {
        func check(_ words: [(title: String, help: String)]) {
            #expect(Set(words.map(\.title)).count == words.count && Set(words.map(\.help)).count == words.count && words.allSatisfy { !$0.title.isEmpty && !$0.help.isEmpty && !$0.help.hasSuffix(".") })
        }
        check(KaraokeSignatureFXKind.allCases.map { ($0.title, $0.help) })
        check(KaraokeSignatureDial.Role.allCases.map { ($0.title, $0.help) })
        check(KaraokeWholeLineTransition.allCases.map { ($0.title, $0.help(isExit: false)) })
        check(KaraokeWholeLineTransition.allCases.map { ($0.title, $0.help(isExit: true)) })
        check(KaraokeLineHandoffMode.allCases.map { ($0.title, $0.help) })
        check(KaraokeKnockOffPhysics.allCases.map { ($0.title, $0.help) })
        check(GradientTarget.allCases.map { ($0.title, $0.help) })
        check([false, true].flatMap { isReversed in GradientMode.allCases.map { ($0.title(isReversed: isReversed), $0.help(isReversed: isReversed)) } })
        #expect(Set(KaraokeKnockOffDirection.allCases.map(\.title)).count == 8 && Set(KaraokeSignatureOption.allCases.map(\.title)).count == KaraokeSignatureOption.allCases.count)
        for kind in KaraokeSignatureFXKind.allCases { #expect(kind.optionTitle.isEmpty == kind.options.isEmpty && (kind.toggle == nil) == (kind.usualToggle == nil), "\(kind)") }

        let browser = KaraokeEffectBrowser()
        browser.search = "seesaw"
        #expect(browser.parts == [.signature] && browser.groups(of: .signature) == [.signature(.depth)] && browser.isOpen(.group(.signature(.depth))))
        browser.search = "domino"
        #expect(browser.parts == [.transition, .signature])
        browser.search = "counter-pan"
        #expect(browser.parts == [.paired])
        let format = KaraokeSliderRow.Format.amount(.degrees, step: 5)
        #expect(format.text(28) == "28°" && format.rounded(27) == 25 && KaraokeSliderRow.Format.amount(.pixels, step: 0.5).text(3.5).hasSuffix("5 px") && KaraokeSliderRow.Format.seconds.rounded(2.44) == 2.4)
    }

    @Test("The library has a menu for the new presets and finds them by what they do") func gallery() throws {
        let studio = try Studio(), shelf = studio.model.subReviewTools.animations, gallery = shelf.gallery
        defer { studio.close() }
        func names() -> [String] { gallery.shelves(of: shelf).flatMap(\.presets).map(\.name) }
        for category in KaraokePresetCategory.signatures {
            gallery.filter = .category(category)
            #expect(names() == category.presets.map(\.name))
        }
        gallery.filter = .all
        for (search, name) in [("billiard", "Billiard Relay"), ("slash into pieces", "Sideways Slash Handoff"), ("snowflakes", nil), ("ghost launch", "Eightfold Starburst"), ("bottom to top", "Upward Sunset"), ("swapped colors", "Inverted Colors Duet")] as [(String, String?)] {
            gallery.search = search
            if let name { #expect(names().contains(name), "\(search): \(names())") }
        }
    }

    // MARK: Lines and songs

    @Test("A handoff goes to lines in one undo step, skips locked text, and the next line pushes the first one away in the export") func lines() async throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        let knock = KaraokeAnimation(choreography: .init(entrance: nil, transition: .init(handoff: .knockOff, direction: .left, windowMs: 1_000)), signatures: [.init(.ghostLaunchDirectional, option: .fourWays)])
        studio.cues[2].cueLocks = .text
        studio.step { model.setKaraokeAnimation(knock, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == knock && studio.cues[2].karaokeRaw == before[2] && studio.undo.undoActionName == "Karaoke Animation")
        // From 12.2 s, after the first line was sung, to 13 s.
        let script = try await studio.script(of: studio.job), gap = studio.cues[1].startMs - studio.cues[0].endMs
        #expect((0...1_000).contains(gap) && script.contains("\\move("), "\(gap)")
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
        #expect(try await !studio.script(of: studio.job).contains("\\move("))
    }

    @Test("The card of a song has the transitions, and pairs only when two of its lines are sung together", .timeLimit(.minutes(1))) func song() async throws {
        let studio = try Studio(), model = studio.model, page = try Page(lines: 1, mode: .compact)
        defer {
            page.close()
            studio.close()
        }
        let song = try await studio.makeSong()
        model.karaokeJobUID = studio.job.uid
        studio.shelf.open = [song.id]
        page.show(ScrollView { KaraokeSongsCard().padding(Space.margin) }.environment(model).background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_900))
        try await page.press("Choreography · None") { !page.buttons("Line Entry, Exit & Handoff · None").isEmpty }
        #expect(!song.hasPairedTracks && page.buttons("Paired Track Counter-FX · None").isEmpty)
        try await page.press("Line Entry, Exit & Handoff · None") { page.describes("Enters With") }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "song-transitions")
        // The song has them in one step, and gives them back in one.
        let staged = KaraokeLineChoreography(entrance: nil, transition: .init(entry: .crossWipeCurtain, exit: .crossWipeCurtain, handoff: .slashIntoPieces))
        await studio.work { model.setSongChoreography(staged, chorus: nil, for: song.id, of: studio.job.uid, undoManager: studio.undo) }
        #expect(studio.songs[0].choreography == staged && studio.songs[0].effects != song.effects)
        try await page.wait("Its title") { !page.buttons("Line Entry, Exit & Handoff").isEmpty && page.describes("Leaves: Goes behind a seam of light.") }
        studio.undo.undo()
        #expect(studio.songs == [song])
    }
}

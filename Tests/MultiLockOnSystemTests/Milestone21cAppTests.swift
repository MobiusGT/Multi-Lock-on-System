import AppKit
import Foundation
@testable import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// S-167: a choice never starts the video.
@Suite("21c No autoplay", .serialized, .onScreen)
@MainActor
struct Milestone21cPlaybackTests {
    private static let video = "song.mkv"

    /// The Karaoke page with one line and a video that only says where it is.
    private func page(isPlaying: Bool) throws -> Page {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        model.sidebar = .karaoke
        model.applyKaraokeDocument(KaraokeDocument(lines: [KaraokeLine(index: 0, startMs: 10_000, endMs: 13_000, text: "きみ", romaji: "ki mi", syllables: [
            KaraokeSyllable(text: "き", romaji: "ki ", durationCs: 150), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 150),
        ])]), mediaPath: nil)
        model.karaokeVideoURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: Self.video)
        model.karaokePreviewPlayer.setPreviewState(videoTitle: Self.video, currentMs: 11_500, durationMs: 60_000, isPlaying: isPlaying)
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_800))
        return page
    }

    @Test("A preset, an effect, a fill and a color leave a paused video on its frame and a playing one alone, and Preview Line plays",
          .timeLimit(.minutes(1)), arguments: [false, true])
    func choices(_ isPlaying: Bool) async throws {
        let page = try page(isPlaying: isPlaying), model = page.model, player = model.karaokePreviewPlayer, gallery = model.subReviewTools.animations.gallery
        defer { page.close() }
        func check(_ what: Comment) { #expect(player.isPlaying == isPlaying && player.currentPlayheadMs() == 11_500 && !player.abLoopEnabled, what) }
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        gallery.search = "Pop & Hop"
        try await page.press("Pop & Hop") { model.karaokeRenderConfig.animation == KaraokeAnimationPreset.combos[2].animation }
        check("A preset")
        gallery.search = ""
        gallery.page = .customize
        // The page opens **Current Settings** for a line with an animation.
        try await page.settle()
        gallery.effects.selectedTab = .fillAndGradient
        try await page.press(KaraokeFillMode.smoothSweep.title) { model.karaokeAnimationChoice.fillMode == .smoothSweep }
        check("A fill")
        gallery.effects.selectedTab = .beatAndOutline
        try await page.press(GlowOutlineVariant.neonPulseHollow.title) { model.karaokeRenderConfig.animation.glowOutline?.kind == .neonPulseHollow }
        check("An effect")
        try await page.press("Sakura") { model.karaokeAnimationChoice.palette?.name == "Sakura" }
        check("Colors")
        try await page.wait("The eyedropper is available") { page.isEnabled("Pick Sung color from video frame") == true }
        try await page.press("Pick Sung color from video frame") { page.window.shownSheet != nil }
        check("Opening the eyedropper")
        try await page.press("Cancel") { page.window.shownSheet == nil }
        check("Closing the eyedropper")
        try await page.settle()
        check("Nothing comes later")
        #expect(model.karaokePreviewScript.contains(#"\an5"#), "The video has the new script")
        model.previewKaraokeLine(0)
        #expect(player.isPlaying && player.currentPlayheadMs() == 8_500)
    }
}

/// S-167: a click on what is chosen takes it back.
@Suite("21c Click again to remove", .serialized, .onScreen)
@MainActor
struct Milestone21cClearTests {
    typealias Tab = KaraokeEffectBrowser.Tab
    typealias Choice = KaraokeAnimationChoice

    /// One tab of **Customize** on the choice of the Karaoke page, where each click is a step.
    private struct Gallery: View {
        @Environment(AppModel.self) private var model
        let tab: Tab
        let undo: UndoManager

        var body: some View {
            @Bindable var model = model
            let _ = model.karaokeAnimationChoice
            ScrollView {
                KaraokeCustomizerGallery(
                    tab: tab, choice: $model.karaokeAnimationChoice, browser: model.subReviewTools.animations.gallery.effects,
                    steps: KaraokeChoiceSteps(choice: $model.karaokeAnimationChoice) { model.keepKaraokeAnimation(from: $0, undoManager: undo) }
                )
                .padding(Space.lg)
            }
            .background(Surface.sheet)
        }
    }

    /// A tile, whether it is on, and what the choice has once it was clicked again.
    struct Tile: Sendable, CustomTestStringConvertible {
        let tab: Tab
        let title: String
        let isOn: @MainActor @Sendable (Choice) -> Bool
        let isCleared: @MainActor @Sendable (Choice) -> Bool
        var testDescription: String { "\(tab.rawValue): \(title)" }

        init(_ tab: Tab, _ title: String, _ isOn: @escaping @MainActor @Sendable (Choice) -> Bool, cleared: (@MainActor @Sendable (Choice) -> Bool)? = nil) {
            (self.tab, self.title, self.isOn) = (tab, title, isOn)
            isCleared = cleared ?? { !isOn($0) }
        }
    }

    static let tiles: [Tile] = [
        .init(.fillAndGradient, KaraokeFillMode.smoothSweep.title, { $0.fillMode == .smoothSweep }, cleared: { $0.fillMode == .instant }),
        .init(.fillAndGradient, KaraokeFillMode.calligraphyBrushReveal.title, { $0.fillMode == .calligraphyBrushReveal }, cleared: { $0.fillMode == .instant }),
        .init(.fillAndGradient, KaraokeGradientPalette.builtIn[0].name, { $0.animation.gradient?.stops == KaraokeGradientPalette.builtIn[0].stops }, cleared: { $0.animation.gradient == nil }),
        .init(.beatAndOutline, GlowOutlineVariant.neonPulseHollow.title, { $0.animation.glowOutline?.kind == .neonPulseHollow }, cleared: { $0.animation.glowOutline == nil }),
        .init(.beatAndOutline, PopReturnVariant.perCharacterWavePop.title, { $0.animation.popReturn?.kind == .perCharacterWavePop }, cleared: { $0.animation.popReturn == nil }),
        .init(.beatAndOutline, PopOffStructure.twoLayerLeaveBehind.title, { $0.animation.popOff?.structure == .twoLayerLeaveBehind }, cleared: { $0.animation.popOff == nil }),
        // A setting: the effect itself stays.
        .init(.beatAndOutline, PopOffPhysics.allCases.last!.title, { $0.animation.popOff?.physics == PopOffPhysics.allCases.last }, cleared: { $0.animation.popOff?.physics == .gravityArcDrop }),
        .init(.beatAndOutline, KaraokeBeatEffect.glow.title, { $0.animation.beats[.glow] != nil }),
        .init(.guideIcon, "Classic Ball", { $0.animation.hasGuide && $0.animation.guideIcon == nil && $0.fillMode == .instant },
              cleared: { !$0.animation.hasGuide && $0.animation.guideIcon == nil && $0.fillMode == .instant }),
        .init(.guideIcon, CompositeVectorIcon.luminousButterfly!.name, { $0.animation.hasGuide && $0.animation.guideIcon?.name == CompositeVectorIcon.luminousButterfly?.name && $0.fillMode == .instant },
              cleared: { !$0.animation.hasGuide && $0.animation.guideIcon == nil && $0.fillMode == .instant }),
        .init(.guideMovement, KaraokeGuideMovement.allCases.last!.title, { $0.animation.hasGuide && $0.animation.guideMotion?.movement == KaraokeGuideMovement.allCases.last && $0.fillMode == .instant }, cleared: {
            ($0.animation.guideMotion?.movement ?? .classicHop) == .classicHop && $0.animation.hasGuide && $0.fillMode == .instant
        }),
        .init(.guideMovement, KaraokeFlutterDropEditor.title, { $0.animation.guideMotion?.flutterDrop != nil }),
        .init(.guideTrail, KaraokeGuideTrackCategory.allCases[0].tracks[0].title, { $0.animation.guideMotion?.trackKind == KaraokeGuideTrackCategory.allCases[0].tracks[0] },
              cleared: { $0.animation.guideMotion?.trackKind.isActive != true }),
        .init(.bounceImpact, KaraokeBounceImpactKind.activeCases[0].title, { $0.animation.guideMotion?.impact.kind == KaraokeBounceImpactKind.activeCases[0] },
              cleared: { $0.animation.guideMotion?.impact.isActive != true }),
        .init(.sungFX, KaraokeSungFXKind.allCases[0].title, { $0.animation[sung: KaraokeSungFXKind.allCases[0]] != nil }),
        .init(.signatureAndPacks, KaraokeElementStyle.cinderEmbers.title, { $0.animation[signature: .elementalForce]?.element == .cinderEmbers },
              cleared: { $0.animation[signature: .elementalForce]?.element == .flameTongues }),
        .init(.signatureAndPacks, KaraokeSignatureFXKind.seesaw3D.title, { $0.animation[signature: .seesaw3D] != nil }),
        .init(.signatureAndPacks, KaraokeFoodAnimalFXCategory.allCases[0].kinds[0].title, { $0.animation[foodAnimal: KaraokeFoodAnimalFXCategory.allCases[0].kinds[0]] != nil }),
        .init(.signatureAndPacks, KaraokeThematicFXCategory.allCases[0].kinds[0].title, { $0.animation[thematic: KaraokeThematicFXCategory.allCases[0].kinds[0]] != nil }),
        .init(.entranceAndExit, KaraokeLineEffect.blur.title, { $0.animation.entrances[.blur] != nil }),
        .init(.transitions, KaraokeWholeLineTransition.Group.allCases[0].kinds[0].title, { $0.animation.lineTransition?.entryTransition == KaraokeWholeLineTransition.Group.allCases[0].kinds[0] },
              cleared: { $0.animation.lineTransition == nil }),
        .init(.handoffs, "Swap the Colors", { $0.animation.pairedTrackFX?.opposingColorInversion == true }, cleared: { $0.animation.pairedTrackFX == nil }),
        .init(.handoffs, "Counter-Pan", { ($0.animation.pairedTrackFX?.counterPanDeltaPx ?? 0) > 0 }, cleared: { $0.animation.pairedTrackFX == nil }),
        .init(.handoffs, KaraokeLineHandoffMode.Group.allCases[0].modes[0].title, { $0.animation.lineTransition?.handoffMode == KaraokeLineHandoffMode.Group.allCases[0].modes[0] },
              cleared: { $0.animation.lineTransition == nil }),
        .init(.particles, KaraokeParticleShape.confetti.title, { $0.animation.particles?.shape == .confetti }, cleared: { $0.animation.particles == nil }),
        .init(.particles, KaraokeParticlePath.sineRibbon.title, { $0.animation.particles?.path == .sineRibbon }, cleared: { $0.animation.particles?.path == .syllableTrail }),
        .init(.backdrop, BackdropPopVariant.allCases.last!.title, { $0.animation.backdrop?.variant == BackdropPopVariant.allCases.last }, cleared: { $0.animation.backdrop == nil }),
        .init(.backdrop, KaraokeBackdropShape.allCases.last!.title, { $0.animation.backdrop?.shape == KaraokeBackdropShape.allCases.last }, cleared: { $0.animation.backdrop?.shape == .hollowRing }),
        .init(.lineScene, KaraokeLineSceneKind.allCases[0].title, { $0.animation.scene?.kind == KaraokeLineSceneKind.allCases[0] }, cleared: { $0.animation.scene == nil }),
        .init(.soundAndVariation, KaraokeAudioReactiveConfig.Driver.allCases[0].title, { $0.animation.audioReactive?.driver == KaraokeAudioReactiveConfig.Driver.allCases[0] },
              cleared: { $0.animation.audioReactive == nil }),
    ]

    private static func help(_ button: NSObject) -> String { button.ask("accessibilityHelp") as? String ?? "" }

    @Test("Every kind of tile goes on with a click and off with the next, says so, and each click is one ⌘Z step", .timeLimit(.minutes(1)),
          arguments: Tab.allCases.filter { $0 != .currentSettings })
    func tiles(_ tab: Tab) async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, undo = UndoManager(), tiles = Self.tiles.filter { $0.tab == tab }
        defer { page.close() }
        undo.groupsByEvent = false
        #expect(!tiles.isEmpty)
        page.show(Gallery(tab: tab, undo: undo), size: CGSize(width: 880, height: 9_000))
        func click(_ title: String, _ isDone: () -> Bool) async throws {
            undo.beginUndoGrouping()
            defer { undo.endUndoGrouping() }
            try await page.press(title, isDone)
        }
        for tile in tiles {
            model.karaokeAnimationChoice = Choice(fill: .k)
            undo.removeAllActions()
            let before = model.karaokeAnimationChoice
            #expect(!tile.isOn(before), "\(tile.title)")
            try await click(tile.title) { tile.isOn(model.karaokeAnimationChoice) }
            let chosen = model.karaokeAnimationChoice
            let resets = [
                KaraokeFillMode.smoothSweep.title: KaraokeFillMode.instant.title,
                KaraokeFillMode.calligraphyBrushReveal.title: KaraokeFillMode.instant.title,
                PopOffPhysics.allCases.last!.title: PopOffFallConfig().physics.title,
                KaraokeGuideMovement.allCases.last!.title: KaraokeGuideMovement.classicHop.title,
                KaraokeElementStyle.cinderEmbers.title: KaraokeElementStyle.flameTongues.title,
                KaraokeParticlePath.sineRibbon.title: KaraokeParticleLayer().path.title,
                KaraokeBackdropShape.allCases.last!.title: BehindSyllableBackdrop().shape.title,
            ]
            let hint = resets[tile.title].map { "Click again to reset to \($0)" } ?? "Click again to remove it"
            try await page.wait("\(tile.title) says what the next click does") { page.buttons(tile.title).first.map(Self.help)?.hasSuffix(hint) == true }
            try await click(tile.title) { tile.isCleared(model.karaokeAnimationChoice) }
            #expect(!tile.isOn(model.karaokeAnimationChoice), "\(tile.title)")
            try await page.wait("\(tile.title) no longer says so") { page.buttons(tile.title).first.map(Self.help)?.contains("Click again") == false }
            undo.undo()
            #expect(model.karaokeAnimationChoice == chosen, "\(tile.title): one step back")
            undo.undo()
            #expect(model.karaokeAnimationChoice == before && !undo.canUndo, "\(tile.title): and the first one")
        }
    }

    @Test("Defaults have nothing to take back: a click on one that is on changes nothing", .timeLimit(.minutes(1)))
    func defaults() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, undo = UndoManager()
        defer { page.close() }
        for (tab, title, animation) in [
            (Tab.fillAndGradient, KaraokeFillMode.instant.title, KaraokeAnimation()), (.fillAndGradient, "No Gradient", .init()),
            (.guideIcon, "None", .init()),
            (.beatAndOutline, PopOffPhysics.gravityArcDrop.title, .init(popOff: .init())), (.particles, KaraokeParticlePath.syllableTrail.title, .init(particles: .init())),
            (.backdrop, KaraokeBackdropShape.hollowRing.title, .init(backdrop: .init())),
        ] {
            model.karaokeAnimationChoice = Choice(fill: .k, animation: animation)
            let before = model.karaokeAnimationChoice
            page.show(Gallery(tab: tab, undo: undo), size: CGSize(width: 880, height: 9_000))
            try await page.wait("The tile \(title)") { page.buttons(title).first != nil }
            #expect(!Self.help(page.buttons(title)[0]).contains("Click again"), "\(title)")
            _ = page.buttons(title)[0].perform(NSSelectorFromString("accessibilityPerformPress"))
            try await page.settle()
            #expect(model.karaokeAnimationChoice == before && !undo.canUndo, "\(title)")
        }
    }

    @Test("Varied turns into Uniform, and Whole Line goes without its transition and its pair") func settings() {
        var choice = Choice(fill: .k, animation: KaraokeAnimation(particles: .init()))
        choice.animation.variation = KaraokeEffectVariation()
        var settled = 0
        let steps = KaraokeChoiceSteps(choice: Binding(get: { choice }, set: { choice = $0 })) { _ in settled += 1 }
        steps.change { $0.animation.variation = nil }
        #expect(choice.animation.variation == nil && settled == 1)
        choice.animation.choreography = KaraokeLineChoreography(entrance: .usual(.slide, isExit: false))
        choice.animation.lineTransition = .init(entry: .hyperBeamSweep)
        choice.animation.pairedTrackFX = .init(opposingColorInversion: true, counterPanDeltaPx: 0)
        steps.change { $0.clearChoreography() }
        #expect(choice.animation.choreography?.entrance == nil && settled == 2)
        #expect(choice.animation.lineTransition?.entryTransition == .hyperBeamSweep && choice.animation.pairedTrackFX?.opposingColorInversion == true)
    }

    @Test("The card of a chosen preset goes back to None, keeps the fill and the colors, and is one step", .timeLimit(.minutes(1)))
    func presets() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, gallery = model.subReviewTools.animations.gallery
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_500))
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        gallery.search = "Pop & Hop"
        let undo = try #require(page.window.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try await page.press("Pop & Hop") { !model.karaokeRenderConfig.animation.isEmpty }
        undo.endUndoGrouping()
        let chosen = model.karaokeAnimationChoice
        try await page.wait("It says so") { page.buttons("Pop & Hop").first.map(Self.help)?.hasSuffix("Click again to remove it") == true }
        undo.beginUndoGrouping()
        try await page.press("Pop & Hop") { model.karaokeRenderConfig.animation.isEmpty }
        undo.endUndoGrouping()
        #expect(model.karaokeAnimationChoice.fill == chosen.fill && model.karaokeAnimationChoice.palette == chosen.palette)
        try await page.wait("Nothing is chosen") { page.buttons("Pop & Hop").first.map(Self.help)?.contains("Click again") == false }
        undo.undo()
        #expect(model.karaokeAnimationChoice == chosen)
    }

    @Test("A click on a search result that the choice has takes it back and leaves the search open", .timeLimit(.minutes(1)))
    func results() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, browser = model.subReviewTools.animations.gallery.effects
        defer { page.close() }
        struct Effects: View {
            @Environment(AppModel.self) private var model
            let browser: KaraokeEffectBrowser
            let settle: @MainActor (Choice) -> Void

            var body: some View {
                @Bindable var model = model
                ScrollView { KaraokeAnimationEffects(choice: $model.karaokeAnimationChoice, browser: browser, settle: settle).padding(Space.lg) }.background(Surface.sheet)
            }
        }
        model.karaokeAnimationChoice = Choice(fill: .k)
        await browser.prepare()
        var settled = 0
        page.show(Effects(browser: browser) { _ in settled += 1 }, size: CGSize(width: 880, height: 1_500))
        let title = KaraokeSignatureFXKind.seesaw3D.title
        func isOn() -> Bool { model.karaokeAnimationChoice.animation[signature: .seesaw3D] != nil }
        browser.search = title
        try await page.press(title) { isOn() && !browser.isSearching }
        browser.search = title
        try await page.wait("The result says so") { page.buttons(title).first.map(Self.help)?.hasSuffix("Click again to remove it") == true }
        try await page.press(title) { !isOn() }
        #expect(browser.isSearching && settled == 2 && model.karaokeAnimationChoice == Choice(fill: .k))

        // Each end of a line on its own.
        let cut = KaraokeWholeLineTransition.wakingEyes
        func ends() -> [KaraokeWholeLineTransition?] { [model.karaokeAnimationChoice.animation.lineTransition?.entryTransition, model.karaokeAnimationChoice.animation.lineTransition?.exitTransition] }
        for (name, both) in [(cut.title, [cut, nil]), ("Exit with \(cut.title)", [cut, cut])] as [(String, [KaraokeWholeLineTransition?])] {
            browser.search = cut.title
            try await page.press(name) { ends() == both }
        }
        browser.search = cut.title
        try await page.press("Exit with \(cut.title)") { ends() == [cut, nil] }
        try await page.press(cut.title) { ends() == [nil, nil] }
        #expect(settled == 6)
    }

    enum Pick: CaseIterable, Sendable { case effect, setting, fill, preset, search }

    @Test("A second click in the sheet has its own undo. Apply skips locked text and makes one edit in the parent window",
          .timeLimit(.minutes(1)), arguments: Pick.allCases)
    func sheet(_ pick: Pick) async throws {
        let page = try Page(lines: 3, mode: .compact), model = page.model, shelf = model.subReviewTools.animations
        defer { page.close() }
        let lines = Set(page.cues.map(\.uid)), locked = page.cues[1], gallery = shelf.gallery
        var chosen = Choice(fill: .k), cleared = Choice(fill: .k)
        let title: String
        switch pick {
        case .effect:
            let kind = GlowOutlineVariant.allCases[0]
            title = kind.title
            chosen.animation.glowOutline = .init(kind, .init())
        case .setting:
            let physics = try #require(PopOffPhysics.allCases.last)
            title = physics.title
            chosen.animation.popOff = .init()
            cleared = chosen
            chosen.animation.popOff?.physics = physics
        case .fill:
            title = KaraokeFillMode.smoothSweep.title
            chosen.fillMode = .smoothSweep
        case .preset:
            let preset = KaraokeAnimationPreset.combos[2]
            title = preset.name
            chosen.use(preset)
            cleared.fill = chosen.fill
        case .search:
            title = KaraokeSignatureFXKind.seesaw3D.title
            chosen.animation[signature: .seesaw3D] = .init(.seesaw3D)
        }
        model.spaceSyllablesEvenly(in: lines)
        model.setKaraokeAnimation(chosen.animation, fill: chosen.fill, of: lines)
        locked.cueLocks = .text
        let raw = page.cues.map(\.karaokeRaw)
        if pick != .preset { gallery.page = .customize }
        if pick == .setting || pick == .search { await gallery.effects.prepare() }
        model.editKaraokeAnimation(of: lines)
        try await page.wait("The animation sheet") { page.window.shownSheet != nil }
        let sheet = try #require(page.window.shownSheet), parent = try #require(page.window.undoManager)
        #expect(shelf.draft?.choice == chosen)
        if pick == .preset {
            gallery.search = "Pop & Hop More Combinations"
        } else {
            // Opening Customize selects Current Settings for an active effect and clears any previous search.
            if pick != .fill {
                try await page.wait("Customize opened on this effect") { gallery.effects.selectedTab == .currentSettings }
                if pick == .effect { gallery.effects.selectedTab = .beatAndOutline }
                else { gallery.effects.search = title }
            }
        }
        let hint = switch pick {
        case .setting: "Click again to reset to " + PopOffFallConfig().physics.title
        case .fill: "Click again to reset to " + KaraokeFillMode.instant.title
        default: "Click again to remove it"
        }
        try await page.wait("Selected \(title)") { page.buttons(title).first.map(Self.help)?.hasSuffix(hint) == true }
        try await page.press(title) { shelf.draft?.choice == cleared }
        #expect(model.shownKaraoke(of: locked) == locked.karaoke && page.cues.map(\.karaokeRaw) == raw)
        #expect(model.shownKaraoke(of: page.cues[0])?.animation == cleared.animation)
        #expect(SheetUndoRouter.perform(.undo, in: sheet))
        #expect(shelf.draft?.choice == chosen && sheet.undoManager?.canUndo == false && !parent.canUndo)
        #expect(SheetUndoRouter.perform(.redo, in: sheet))
        #expect(shelf.draft?.choice == cleared)
        try await page.press("Apply") { page.window.shownSheet == nil }
        #expect(locked.karaokeRaw == raw[1] && locked.cueLocks == .text)
        for cue in [page.cues[0], page.cues[2]] {
            #expect(cue.karaoke?.animation == cleared.animation && cue.karaoke?.tagStyle == cleared.fill)
        }
        parent.undo()
        #expect(page.cues.map(\.karaokeRaw) == raw && !parent.canUndo)
    }

    @Test("Every search result can be taken back, except defaults") func everyResult() {
        var defaults: Set<String> = []
        for entry in KaraokeEffectBrowser.entries where entry.value.apply != nil {
            for exit in entry.value.hasExit ? [false, true] : [false] {
                var choice = Choice(fill: .kf)
                entry.value.apply?(&choice, exit)
                #expect(entry.value.isOn(in: choice, exit: exit), "\(entry.id)")
                guard entry.value.canClear(in: choice, exit: exit) else {
                    defaults.insert(entry.id)
                    continue
                }
                entry.value.clear?(&choice, exit)
                #expect(!entry.value.isOn(in: choice, exit: exit) && !entry.value.canClear(in: choice, exit: exit), "\(entry.id)")
            }
        }
        // The first option of an effect is its default. The others are the ones of a fill, a gradient, Pop-Off, particles and a backdrop.
        #expect(Set(defaults.filter { !$0.hasPrefix("option.") }) == [
            "element.flameTongues", "Fill.Classic Timing.Instant", "Fill.Multi-Color Gradients.Top to Bottom", "Beat.Pop-Off & Fall.Arc Drop", "Particles.Burst & Trail.Syllable Trail", "Backdrop.Backdrop.Ring",
        ])
    }
}

/// S-167: **Show Speech on Signs**.
@Suite("21c Show Speech on Signs", .serialized, .onScreen)
@MainActor
struct Milestone21cSignSpeechTests {
    /// Every third line is a sign: one tagged by hand and the next one found by the extraction.
    private func page(_ mode: STTCompareViewMode, lines: Int = 9) throws -> Page {
        let page = try Page(lines: lines, mode: mode)
        for (place, cue) in page.cues.enumerated() {
            (cue.sttOriginal, cue.sttRomanized, cue.sttEnglish) = ("どこ\(place + 1)", "doko \(place + 1)", Self.english(place + 1))
            if place % 6 == 1 { cue.isSignMarked = true } else if place % 6 == 4 { cue.isTypeset = true }
        }
        try page.container.mainContext.save()
        page.model.selectedCueUID = page.cues[1].uid
        page.show(STTComparePage())
        return page
    }

    /// Long enough to make its row taller in every layout.
    private static func english(_ number: Int) -> String { "Where \(number), " + Array(repeating: "and what was said goes on for a while", count: 6).joined(separator: ", ") }

    /// The transcripts of a line that are on the page.
    private func speech(_ number: Int, _ page: Page) -> [Bool] { ["どこ\(number)", "doko \(number)", Self.english(number)].map(page.describes) }

    /// Every row that is there, from the top, with the height that its content needs.
    private func rows(_ list: Page.List, _ page: Page) -> [(line: Int, frame: CGRect, needed: CGFloat)] {
        page.window.contentView?.layoutSubtreeIfNeeded()
        return (list.scrollView.documentView?.subviews ?? []).compactMap { row in
            guard let handle = page.views(RowHandle.HandleView.self, in: row).first, let line = page.cues.firstIndex(where: { $0.uid == handle.rowID }) else { return nil }
            return (line, row.frame, row.intrinsicContentSize.height.rounded(.up))
        }
        .sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Whether each row is as tall as its content, with the same gap between two of them that follow each other.
    private func areTight(_ rows: [(line: Int, frame: CGRect, needed: CGFloat)]) -> Bool {
        let gaps = zip(rows, rows.dropFirst()).filter { $1.line == $0.line + 1 }.map { $1.frame.minY - $0.frame.maxY }
        return rows.allSatisfy { abs($0.frame.height - $0.needed) <= 0.5 } && gaps.allSatisfy { abs($0 - gaps[0]) <= 0.5 && (0...20).contains($0) }
    }

    @Test("Off hides all three transcripts of signs, the rows close up, and no transcript changes", .timeLimit(.minutes(1)), arguments: Page.editableModes)
    func lists(_ mode: STTCompareViewMode) async throws {
        let page = try page(mode), tools = page.model.subReviewTools
        defer { page.close() }
        // This comparison needs all nine rows mounted together. longList covers recycling in a short viewport.
        let size = CGSize(width: 900, height: 3_600)
        page.window.setContentSize(size)
        page.show(STTComparePage(), size: size)
        let list = try await page.list(), before = rows(list, page), all = page.cues.map { [$0.sttOriginal, $0.sttRomanized, $0.sttEnglish] }
        try #require(before.map(\.line) == Array(0..<9))
        #expect(tools.showsSpeechOnSigns && areTight(before))
        #expect((1...9).allSatisfy { speech($0, page) == [true, true, true] })
        tools.showsSpeechOnSigns = false
        try await page.wait("The signs are quiet") { speech(2, page) == [false, false, false] && speech(5, page) == [false, false, false] }
        try await page.wait("The rows close up") { areTight(rows(list, page)) }
        let after = rows(list, page)
        try #require(after.map(\.line) == before.map(\.line))
        #expect([1, 3, 4, 6, 7, 9].allSatisfy { speech($0, page) == [true, true, true] })
        #expect([1, 4, 7].allSatisfy { after[$0].frame.height < before[$0].frame.height } && [0, 2, 3].allSatisfy { after[$0].frame.height == before[$0].frame.height })
        #expect(page.cues.map { [$0.sttOriginal, $0.sttRomanized, $0.sttEnglish] } == all && page.window.undoManager?.canUndo != true)

        // A line that becomes a sign while it is off, and one that no longer is.
        page.cues[0].isSignMarked = true
        page.cues[1].isSignMarked = false
        try await page.wait("They follow their tags") { speech(1, page) == [false, false, false] && speech(2, page) == [true, true, true] }
        try await page.wait("With their heights") { areTight(rows(list, page)) }
        (page.cues[0].isSignMarked, page.cues[1].isSignMarked) = (false, true)
        tools.showsSpeechOnSigns = true
        try await page.wait("It is back") { (1...9).allSatisfy { speech($0, page) == [true, true, true] } && rows(list, page).map(\.frame) == before.map(\.frame) }
    }

    @Test("In a long list the heights follow above, below and out of sight, and the line in view stays", .timeLimit(.minutes(1)), arguments: Page.editableModes)
    func longList(_ mode: STTCompareViewMode) async throws {
        let page = try page(mode, lines: 120), tools = page.model.subReviewTools
        defer { page.close() }
        let list = try await page.list(), clip = list.scrollView.contentView
        func scroll(to offset: CGFloat) {
            clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: CGPoint(x: 0, y: offset), size: clip.bounds.size)).origin)
            list.scrollView.reflectScrolledClipView(clip)
        }
        func sight() -> [(line: Int, frame: CGRect, needed: CGFloat)] { rows(list, page).filter { $0.frame.intersects(clip.bounds) } }
        /// Goes through the whole list, a third of a page at a time.
        func travel(by step: CGFloat) async throws {
            for _ in 0..<400 {
                let before = clip.bounds.minY
                scroll(to: before + step)
                try await Task.sleep(for: .milliseconds(2))
                let rows = sight()
                #expect(!rows.isEmpty && areTight(rows), "At \(clip.bounds) after \(step), speech \(tools.showsSpeechOnSigns): \(rows)")
                if clip.bounds.minY == before { return }
            }
        }
        try await travel(by: 200)
        let full = try #require(list.scrollView.documentView).frame.height
        scroll(to: full / 2)
        try await page.settle()
        let first = try #require(sight().first), top = first.frame.minY - clip.bounds.minY
        tools.showsSpeechOnSigns = false
        try await page.wait("The rows close up") { areTight(rows(list, page)) && rows(list, page).contains { $0.line % 3 == 1 } }
        try await page.settle()
        let same = try #require(rows(list, page).first { $0.line == first.line })
        #expect(abs(same.frame.maxY - clip.bounds.minY - (top + first.frame.height)) <= first.frame.height, "The list does not jump: \(first) \(same)")
        try await travel(by: -200)
        try await travel(by: 200)
        #expect(try #require(list.scrollView.documentView).frame.height < full - 20 * CGFloat(20), "40 signs are lower")
        #expect(sight().last?.line == 119)
        tools.showsSpeechOnSigns = true
        try await travel(by: -200)
        try await travel(by: 200)
        #expect(abs(try #require(list.scrollView.documentView).frame.height - full) <= 1)
    }

    @Test("Classic keeps fixed-height rows while the sign editor hides and restores speech", .timeLimit(.minutes(1)))
    func classicRows() async throws {
        let page = try page(.classic), tools = page.model.subReviewTools
        defer { page.close() }
        let list = try await page.list(), before = rows(list, page)
        try #require(before.contains { $0.line == 1 })
        for visible in [false, true] {
            tools.showsSpeechOnSigns = visible
            try await page.wait("The editor follows Display") { speech(2, page) == Array(repeating: visible, count: 3) }
            let after = rows(list, page)
            #expect(after.map(\.frame) == before.map(\.frame))
            #expect(after.allSatisfy { $0.frame.height == LayoutMetric.classicRowHeight })
        }
    }

    @Test("The editors of Classic and Gallery hide it for a sign only, and a dialogue line keeps it", .timeLimit(.minutes(1)), arguments: [STTCompareViewMode.classic, .gallery])
    func editors(_ mode: STTCompareViewMode) async throws {
        let page = try page(mode), model = page.model
        defer { page.close() }
        try await page.wait("The transcripts of the sign") { speech(2, page) == [true, true, true] }
        model.subReviewTools.showsSpeechOnSigns = false
        try await page.wait("They are hidden") { speech(2, page) == [false, false, false] }
        #expect(!page.describes("No audio transcript for this line."), "There is one")
        model.goToCue(page.cues[2].uid)
        try await page.wait("Dialogue has them") { speech(3, page) == [true, true, true] }
        model.goToCue(page.cues[4].uid)
        try await page.wait("The other line") { model.selectedCueUID == page.cues[4].uid && speech(3, page) == [false, false, false] }
        try await page.settle()
        #expect(speech(5, page) == [false, false, false])
        model.subReviewTools.showsSpeechOnSigns = true
        try await page.wait("And back") { speech(5, page) == [true, true, true] }
    }

    @Test("Display has the switch, the View menu follows it, and it is on until someone turns it off for good") func remembers() async throws {
        let name = "mls-21c-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name)), page = try page(.compact), tools = page.model.subReviewTools
        defer { store.removePersistentDomain(forName: name); page.close() }
        page.show(VStack { STTDisplayMenuItems(isMoved: false, dismissed: 0, sort: {}, restore: {}) })
        for isOn in [false, true] {
            try await page.toggle("Show Speech on Signs") { tools.showsSpeechOnSigns == isOn }
        }
        #expect(page.model.showSTTOriginal && page.model.showSTTRomanized && page.model.showSTTEnglish)
        let persisted = SubReviewTools(defaults: store)
        #expect(persisted.showsSpeechOnSigns)
        page.show(SignSpeechCommand(tools: persisted))
        try await page.toggle("Show Speech on Signs") { !persisted.showsSpeechOnSigns }
        #expect(!SubReviewTools(defaults: store).showsSpeechOnSigns)
        persisted.showsSpeechOnSigns = true
        try await page.wait("View follows Display") {
            (page.buttons("Show Speech on Signs", role: .checkBox).first?.ask("accessibilityValue") as? NSNumber)?.boolValue == true
        }
        try await page.toggle("Show Speech on Signs") { !persisted.showsSpeechOnSigns }
        #expect(SubReviewTools().showsSpeechOnSigns, "A store for tests has none")
    }
}

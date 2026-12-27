import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

@Suite("21g (S-171) • Independent Guide Icon None/Toggle, Separated Pop-Off & Preview Framing", .serialized, .onScreen)
@MainActor
struct Milestone21gAppTests {
    private typealias Tab = KaraokeEffectBrowser.Tab
    private typealias Choice = KaraokeAnimationChoice

    private struct GalleryHost: View {
        @Environment(AppModel.self) private var model
        let tab: Tab
        let undo: UndoManager

        var body: some View {
            @Bindable var model = model
            let _ = model.karaokeAnimationChoice
            ScrollView {
                KaraokeCustomizerGallery(
                    tab: tab,
                    choice: $model.karaokeAnimationChoice,
                    browser: model.subReviewTools.animations.gallery.effects,
                    steps: KaraokeChoiceSteps(choice: $model.karaokeAnimationChoice) {
                        model.keepKaraokeAnimation(from: $0, undoManager: undo)
                    }
                )
                .padding(Space.lg)
            }
            .background(Surface.sheet)
        }
    }

    private struct CurrentSettingsHost: View {
        @Environment(AppModel.self) private var model
        let undo: UndoManager

        var body: some View {
            @Bindable var model = model
            let _ = model.karaokeAnimationChoice
            ScrollView {
                KaraokeCurrentSettingsTab(
                    choice: $model.karaokeAnimationChoice,
                    browser: model.subReviewTools.animations.gallery.effects,
                    steps: KaraokeChoiceSteps(choice: $model.karaokeAnimationChoice) {
                        model.keepKaraokeAnimation(from: $0, undoManager: undo)
                    }
                )
                .padding(Space.lg)
            }
            .background(Surface.sheet)
        }
    }

    private static func songDocument(
        _ parts: [String] = ["yo", "a", "ke ", "no ", "so", "ra ", "ni ", "ki", "mi ", "no ", "ko", "e ", "ga ", "hi", "bi", "ku"],
        startMs: Int = 1_000,
        endMs: Int = 4_200
    ) -> KaraokeDocument {
        let joined = parts.joined()
        let perSyllable = max(10, (endMs - startMs) / 10 / max(1, parts.count))
        return KaraokeDocument(lines: [
            KaraokeLine(
                index: 0,
                startMs: startMs,
                endMs: endMs,
                text: joined,
                romaji: joined,
                syllables: parts.map { KaraokeSyllable(text: $0, romaji: $0, durationCs: perSyllable) }
            )
        ])
    }

    private static func previewSize(stageWidth: CGFloat, videoShare: CGFloat, aspectRatio: Double = 16.0 / 9.0) -> CGSize {
        let videoWidth = stageWidth * videoShare
        let videoHeight = KaraokeStageSolver.clampedVideoHeight(videoWidth / aspectRatio)
        let solver = KaraokeStageSolver(
            aspectRatio: aspectRatio,
            maxVideoHeight: videoHeight,
            emptyHeight: LayoutMetric.karaokeEmptyStageHeight,
            minToolsWidth: LayoutMetric.karaokeStageToolsWidth,
            spacing: Space.md
        )
        let layout = solver.layout(width: stageWidth)
        let previewHeight = max(LayoutMetric.karaokeStripHeight, layout.tools.height - LayoutMetric.rowActionSize - 28 - Space.sm * 2)
        return CGSize(width: layout.tools.width, height: previewHeight)
    }

    // MARK: - 1. Independent Bouncing Guide & Guide Icon None / Second-Click Deselect

    @Test("Guide Icon None tile, second-click-to-deselect, trail/movement enablement, and Current Settings preserve Syllable Fill and no-autoplay with atomic ⌘Z", .timeLimit(.minutes(1)))
    func independentGuideAndFillFlow() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, undo = UndoManager()
        defer { page.close() }
        undo.groupsByEvent = false

        model.applyKaraokeDocument(Self.songDocument(), mediaPath: nil)
        model.karaokeVideoURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "song.mkv")
        model.karaokePreviewPlayer.setPreviewState(videoTitle: "song.mkv", currentMs: 2_000, durationMs: 60_000, isPlaying: false)

        func stepClick(_ title: String, until done: () -> Bool) async throws {
            undo.beginUndoGrouping()
            defer { undo.endUndoGrouping() }
            try await page.press(title, done)
        }
        func checkPaused(_ label: Comment) {
            #expect(!model.karaokePreviewPlayer.isPlaying && model.karaokePreviewPlayer.currentPlayheadMs() == 2_000, label)
        }

        // Start with Vertical Gradient Syllable Fill and NO guide.
        model.karaokeAnimationChoice = Choice(fill: .kf, animation: KaraokeAnimation(fillEffect: .verticalGradient))
        undo.removeAllActions()
        let initial = model.karaokeAnimationChoice

        // 1. Open Guide Icon tab: None tile is present; clicking Butterfly enables guide WITHOUT overwriting Vertical Gradient.
        page.show(GalleryHost(tab: .guideIcon, undo: undo), size: CGSize(width: 880, height: 9_000))
        let butterfly = try #require(CompositeVectorIcon.luminousButterfly).name
        try await page.wait("None and Butterfly tiles visible") { !page.buttons("None").isEmpty && !page.buttons(butterfly).isEmpty }

        try await stepClick(butterfly) {
            model.karaokeAnimationChoice.animation.hasGuide
                && model.karaokeAnimationChoice.animation.guideIcon?.name == butterfly
        }
        #expect(model.karaokeAnimationChoice.fillMode == .verticalGradient, "Enabling a Guide Icon must never overwrite Syllable Fill")
        checkPaused("Guide icon click never starts playback")

        // 2. Clicking the active Guide Icon a SECOND time turns the guide completely OFF (never falls back to Classic Ball) while keeping Vertical Gradient.
        try await stepClick(butterfly) { !model.karaokeAnimationChoice.animation.hasGuide }
        #expect(model.karaokeAnimationChoice.animation.guideIcon == nil)
        #expect(model.karaokeAnimationChoice.animation.guideMotion == nil)
        #expect(model.karaokeAnimationChoice.fillMode == .verticalGradient, "Second click off must preserve Syllable Fill")
        checkPaused("Second click off never starts playback")

        // Atomic ⌘Z restores Butterfly + Vertical Gradient in one step, and second ⌘Z restores initial state.
        undo.undo()
        #expect(model.karaokeAnimationChoice.animation.hasGuide && model.karaokeAnimationChoice.animation.guideIcon?.name == butterfly && model.karaokeAnimationChoice.fillMode == .verticalGradient)
        undo.undo()
        #expect(model.karaokeAnimationChoice == initial && !undo.canUndo)

        // 3. Switching to Classic Ball and then clicking None turns guide off while keeping Liquid Fill intact.
        model.karaokeAnimationChoice = Choice(fill: .k, animation: KaraokeAnimation(fillEffect: .liquidFill))
        undo.removeAllActions()
        try await stepClick("Classic Ball") {
            model.karaokeAnimationChoice.animation.hasGuide && model.karaokeAnimationChoice.animation.guideIcon == nil
        }
        #expect(model.karaokeAnimationChoice.fillMode == .liquidFill)

        try await stepClick(butterfly) { model.karaokeAnimationChoice.animation.guideIcon?.name == butterfly }
        #expect(model.karaokeAnimationChoice.fillMode == .liquidFill)

        try await stepClick("None") { !model.karaokeAnimationChoice.animation.hasGuide }
        #expect(model.karaokeAnimationChoice.animation.guideIcon == nil && model.karaokeAnimationChoice.fillMode == .liquidFill)
        undo.undo()
        #expect(model.karaokeAnimationChoice.animation.hasGuide && model.karaokeAnimationChoice.animation.guideIcon?.name == butterfly && model.karaokeAnimationChoice.fillMode == .liquidFill)

        // 4. Enabling a Guide Trail or Guide Movement enables the guide cleanly WITHOUT touching Syllable Fill.
        model.karaokeAnimationChoice = Choice(fill: .kf, animation: KaraokeAnimation(fillEffect: .dualLayerGlow))
        undo.removeAllActions()
        page.show(GalleryHost(tab: .guideTrail, undo: undo), size: CGSize(width: 880, height: 9_000))
        let firstTrail = KaraokeGuideTrackCategory.allCases[0].tracks[0]
        try await page.wait("Trail tile visible") { !page.buttons(firstTrail.title).isEmpty }
        try await stepClick(firstTrail.title) {
            model.karaokeAnimationChoice.animation.hasGuide && model.karaokeAnimationChoice.animation.guideMotion?.trackKind == firstTrail
        }
        #expect(model.karaokeAnimationChoice.fillMode == .dualLayerGlow, "Enabling Guide Trail must preserve Syllable Fill")

        page.show(GalleryHost(tab: .guideMovement, undo: undo), size: CGSize(width: 880, height: 9_000))
        try await page.wait("Movement tile visible") { !page.buttons(KaraokeGuideMovement.skateboard.title).isEmpty }
        try await stepClick(KaraokeGuideMovement.skateboard.title) {
            model.karaokeAnimationChoice.animation.hasGuide && model.karaokeAnimationChoice.animation.guideMotion?.movement == .skateboard
        }
        #expect(model.karaokeAnimationChoice.fillMode == .dualLayerGlow, "Choosing Guide Movement must preserve Syllable Fill")

        // 5. Fill & Gradients tab does NOT list Bouncing Ball and switching fills keeps the active guide intact.
        page.show(GalleryHost(tab: .fillAndGradient, undo: undo), size: CGSize(width: 880, height: 9_000))
        try await page.wait("Fill gallery visible") { !page.buttons(KaraokeFillMode.smoothSweep.title).isEmpty }
        #expect(page.buttons("Bouncing Ball").isEmpty, "Bouncing Ball must not appear inside Fill & Gradients")
        try await stepClick(KaraokeFillMode.calligraphyBrushReveal.title) {
            model.karaokeAnimationChoice.fillMode == .calligraphyBrushReveal
        }
        #expect(model.karaokeAnimationChoice.animation.hasGuide && model.karaokeAnimationChoice.animation.guideMotion?.movement == .skateboard)

        // 6. Current Settings shows BOTH Syllable Fill and Bouncing Guide, and removing Bouncing Guide leaves Syllable Fill intact.
        page.show(CurrentSettingsHost(undo: undo), size: CGSize(width: 880, height: 1_200))
        try await page.wait("Both Syllable Fill and Bouncing Guide cards shown") {
            !page.buttons("Turn off Bouncing Guide").isEmpty && !page.buttons("Turn off Syllable Fill").isEmpty
        }
        try await stepClick("Turn off Bouncing Guide") { !model.karaokeAnimationChoice.animation.hasGuide }
        #expect(model.karaokeAnimationChoice.fillMode == .calligraphyBrushReveal)
        checkPaused("Current Settings remove never starts playback")
    }

    // MARK: - 2. Separated Pop-Off ("What Leaves" vs. "How It Moves")

    @Test("Float Up defaults to Letters Leave with no copy left behind, switches cleanly to Copy Leaves, and keeps 21c deselect + atomic ⌘Z", .timeLimit(.minutes(1)))
    func separatedPopOffChoices() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, undo = UndoManager()
        defer { page.close() }
        undo.groupsByEvent = false

        model.applyKaraokeDocument(Self.songDocument(), mediaPath: nil)
        model.karaokeVideoURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "song.mkv")
        model.karaokePreviewPlayer.setPreviewState(videoTitle: "song.mkv", currentMs: 2_000, durationMs: 60_000, isPlaying: false)
        model.karaokeAnimationChoice = Choice(fill: .k)
        undo.removeAllActions()

        func stepClick(_ title: String, until done: () -> Bool) async throws {
            undo.beginUndoGrouping()
            defer { undo.endUndoGrouping() }
            try await page.press(title, done)
        }

        page.show(GalleryHost(tab: .beatAndOutline, undo: undo), size: CGSize(width: 880, height: 9_000))
        try await page.wait("Separated Pop-Off sections visible") {
            page.describes("Pop-Off · What Leaves")
                && page.describes("Pop-Off · How It Moves")
                && !page.buttons(PopOffPhysics.floatUpEvaporate.title).isEmpty
        }

        // 1. Clicking Float Up first defaults to Letters Leave (.detachOnly) — NOT Copy Leaves!
        try await stepClick(PopOffPhysics.floatUpEvaporate.title) {
            model.karaokeAnimationChoice.animation.popOff?.physics == .floatUpEvaporate
        }
        #expect(model.karaokeAnimationChoice.animation.popOff?.structure == .detachOnly, "Float Up must default to Letters Leave")
        #expect(!model.karaokePreviewPlayer.isPlaying && model.karaokePreviewPlayer.currentPlayheadMs() == 2_000)

        // Verify exported script has NO stationary full-duration copy on layer 0.
        let lettersLeaveScript = model.karaokePreviewScript
        #expect(!lettersLeaveScript.contains("Dialogue: 0,0:00:01.00,0:00:04.20"), "Letters Leave + Float Up must not emit a full-line stationary copy")

        // 2. Explicitly picking Copy Leaves switches structure while preserving Float Up.
        try await stepClick(PopOffStructure.twoLayerLeaveBehind.title) {
            model.karaokeAnimationChoice.animation.popOff?.structure == .twoLayerLeaveBehind
        }
        #expect(model.karaokeAnimationChoice.animation.popOff?.physics == .floatUpEvaporate)

        // 3. Clicking active Float Up a second time resets motion to Arc Drop while preserving Copy Leaves.
        try await stepClick(PopOffPhysics.floatUpEvaporate.title) {
            model.karaokeAnimationChoice.animation.popOff?.physics == .gravityArcDrop
        }
        #expect(model.karaokeAnimationChoice.animation.popOff?.structure == .twoLayerLeaveBehind)

        // 4. Clicking active Copy Leaves a second time turns Pop-Off off completely.
        try await stepClick(PopOffStructure.twoLayerLeaveBehind.title) {
            model.karaokeAnimationChoice.animation.popOff == nil
        }

        // 5. Atomic ⌘Z walks back cleanly through every step to blank.
        undo.undo()
        #expect(model.karaokeAnimationChoice.animation.popOff?.structure == .twoLayerLeaveBehind && model.karaokeAnimationChoice.animation.popOff?.physics == .gravityArcDrop)
        undo.undo()
        #expect(model.karaokeAnimationChoice.animation.popOff?.structure == .twoLayerLeaveBehind && model.karaokeAnimationChoice.animation.popOff?.physics == .floatUpEvaporate)
        undo.undo()
        #expect(model.karaokeAnimationChoice.animation.popOff?.structure == .detachOnly && model.karaokeAnimationChoice.animation.popOff?.physics == .floatUpEvaporate)
        undo.undo()
        #expect(model.karaokeAnimationChoice.animation.popOff == nil && !undo.canUndo)

        // 6. Current Settings shows separated What Leaves & How It Moves editors.
        model.karaokeAnimationChoice.animation.popOff = PopOffFallConfig(physics: .floatUpEvaporate)
        page.show(CurrentSettingsHost(undo: undo), size: CGSize(width: 880, height: 1_000))
        try await page.wait("Current Settings Pop-Off editor") {
            page.describes("What Leaves") && page.describes("How It Moves")
        }
    }

    // MARK: - 3. Effect Search & CueLockFlags.text Guard

    @Test("Effect Search applies Float Up as Letters Leave, Classic Ball without overwriting fill, and respects CueLockFlags.text in one atomic ⌘Z step")
    func searchAndCueLockGuards() async throws {
        let studio = try Studio(), model = studio.model, browser = KaraokeEffectBrowser()
        defer { studio.close() }
        await browser.prepare()

        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)

        var choice = Choice(fill: .kf, animation: KaraokeAnimation(fillEffect: .verticalGradient))
        var settled = 0
        let steps = KaraokeChoiceSteps(choice: Binding(get: { choice }, set: { choice = $0 })) { _ in
            settled += 1
            model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }

        // Search "Float Up" -> applies Letters Leave + Float Up without touching Vertical Gradient.
        browser.search = "Float Up"
        let floatHit = try #require(browser.results.first { $0.item.title == PopOffPhysics.floatUpEvaporate.title })
        studio.step { browser.select(floatHit.item, steps: steps) }
        #expect(settled == 1)
        #expect(studio.cues[0].karaoke?.animation.popOff?.structure == .detachOnly)
        #expect(studio.cues[0].karaoke?.animation.popOff?.physics == .floatUpEvaporate)
        #expect(studio.cues[0].karaoke?.animation.fillEffect == .verticalGradient)
        #expect(studio.cues[1].karaokeRaw == before[1], "CueLockFlags.text must protect locked cue")

        // Search "Bouncing Ball" -> finds Classic Ball, enables guide without overwriting Vertical Gradient or Pop-Off.
        browser.search = "Bouncing Ball"
        let ballHit = try #require(browser.results.first { $0.item.id == "guide.classicBall" })
        studio.step { browser.select(ballHit.item, steps: steps) }
        #expect(settled == 2 && browser.selectedTab == .guideIcon)
        #expect(studio.cues[0].karaoke?.animation.hasGuide == true)
        #expect(studio.cues[0].karaoke?.animation.fillEffect == .verticalGradient)
        #expect(studio.cues[0].karaoke?.animation.popOff?.structure == .detachOnly)
        #expect(studio.cues[1].karaokeRaw == before[1])

        // Clearing Classic Ball in search turns guide off while preserving Vertical Gradient & Float Up.
        studio.step { browser.clear(ballHit.item, steps: steps) }
        #expect(settled == 3)
        #expect(studio.cues[0].karaoke?.animation.hasGuide == false)
        #expect(studio.cues[0].karaoke?.animation.fillEffect == .verticalGradient)
        #expect(studio.cues[0].karaoke?.animation.popOff?.physics == .floatUpEvaporate)
        #expect(studio.cues[1].karaokeRaw == before[1])

        // Undo walks back cleanly to exact starting state.
        studio.undo.undo()
        #expect(studio.cues[0].karaoke?.animation.hasGuide == true)
        studio.undo.undo()
        #expect(studio.cues[0].karaoke?.animation.hasGuide == false && studio.cues[0].karaoke?.animation.popOff?.structure == .detachOnly)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }

    // MARK: - 4. 21f Resting-Line Preview Framing & Guardrails

    @Test("21f resting-line Design Preview stays unclipped with default Letters Leave + Float Up and decoupled Guide + Fill across video widths")
    func restingPreviewUnclippedWithDefaultLettersLeaveFloatUpAndDecoupledGuide() async throws {
        // Core guardrails intact.
        #expect(SidebarItem.allCases.count == 9)
        #expect(KaraokeAnimationPreset.curated.count == 619)
        #expect(KaraokeParticleLayer.maxPerSyllable == 12)
        #expect(KaraokeEventBudget.hardEventCeiling == 5_000)

        let document = Self.songDocument()
        var plainConfig = KaraokeRenderConfig()
        plainConfig.animation = .none
        let plainLoop = try #require(KaraokeSongLoop(document: document, selected: 0, config: plainConfig))
        let plainFilm = try #require(try await KaraokeBackdropFilm.film(.song(plainLoop), quality: .draft))
        let fullTextPlace = plainFilm.frames[plainFilm.restPlace].place
        try #require(!fullTextPlace.isEmpty)

        // Default Float Up (Letters Leave) + Decoupled Liquid Fill + Cat Paw Guide
        let defaultFloatUp = KaraokeAnimation(popOff: PopOffFallConfig(physics: .floatUpEvaporate))
        #expect(defaultFloatUp.popOff?.structure == .detachOnly)

        var decoupledGuideAndFill = KaraokeAnimation(fillEffect: .liquidFill)
        decoupledGuideAndFill.setGuideEnabled(true)
        decoupledGuideAndFill.setGuideIcon(.catPaw)
        decoupledGuideAndFill.popOff = PopOffFallConfig(physics: .floatUpEvaporate)

        let testSizes: [(String, CGSize)] = [
            ("no-video", CGSize(width: 780, height: 170)),
            ("50%-video", Self.previewSize(stageWidth: 1_100, videoShare: 0.50)),
            ("compact-880x560", CGSize(width: 420, height: LayoutMetric.karaokeStripHeight)),
        ]

        for (name, anim) in [("Default Letters Leave + Float Up", defaultFloatUp), ("Liquid Fill + Cat Paw + Float Up", decoupledGuideAndFill)] {
            var config = KaraokeRenderConfig()
            config.tagStyle = .k
            config.animation = anim
            let loop = try #require(KaraokeSongLoop(document: document, selected: 0, config: config))
            let film = try #require(try await KaraokeBackdropFilm.film(.song(loop), quality: .draft))
            for (label, size) in testSizes {
                let viewport = CGRect(origin: .zero, size: size)
                let projected = film.rect(of: fullTextPlace, in: size)
                #expect(
                    projected.minX >= viewport.minX && projected.maxX <= viewport.maxX
                        && projected.minY >= viewport.minY && projected.maxY <= viewport.maxY,
                    "\(name) @ \(label) projected=\(projected) viewport=\(viewport)"
                )
            }
        }
    }
}

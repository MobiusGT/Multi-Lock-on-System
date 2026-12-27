import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

@MainActor
@Suite("21f Karaoke Design Preview framing, zoom reset and steady text size", .serialized, .onScreen)
struct Milestone21fAppTests {
    private static func songLine(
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

    /// Rasterizes only the text events (excluding `\p1` vector drawings) of a script at one timestamp to measure true rendered letter height.
    private static func renderedTextBounds(of script: String, canvasSize: VideoSize, at seconds: Double) async throws -> CGRect {
        let textOnly = script.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("Dialogue:") || !$0.contains("\\p1") }
            .joined(separator: "\n") + "\n"
        let request = ASSBitmapRasterizationRequest(
            script: .string(textOnly),
            canvasSize: canvasSize,
            times: .seconds([seconds]),
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            let place = frame.placementRect
            guard !place.isEmpty else { return .zero }
            return CGRect(
                x: place.minX / CGFloat(canvasSize.width),
                y: place.minY / CGFloat(canvasSize.height),
                width: place.width / CGFloat(canvasSize.width),
                height: place.height / CGFloat(canvasSize.height)
            )
        }
        return .zero
    }

    @Test("Departing, arriving, transition and pop-off effects keep the full line visible at every video width including 50%")
    func fullLineVisibleAcrossEffectsAndVideoWidths() async throws {
        let document = Self.songLine()

        // Plain reference line shows the full un-animated horizontal span from first letter to last letter.
        var plainConfig = KaraokeRenderConfig()
        plainConfig.animation = .none
        let plainLoop = try #require(KaraokeSongLoop(document: document, selected: 0, config: plainConfig))
        let plainFilm = try #require(try await KaraokeBackdropFilm.film(.song(plainLoop), quality: .draft))
        let fullTextPlace = plainFilm.frames[plainFilm.restPlace].place
        try #require(!fullTextPlace.isEmpty)

        let departingSouls = try #require(KaraokeAnimationPreset.curated.first { $0.name == "Departing Souls" })
        let typewriter = try #require(KaraokeAnimationPreset.curated.first { $0.name == "Glitch Jitter" })
        let shatteredIce = try #require(KaraokeAnimationPreset.curated.first { $0.name == "Shattered Ice" })
        let curtainOpening = try #require(KaraokeAnimationPreset.curated.first { $0.name == "Stage Curtain Opening" })
        let beamTransition = KaraokeAnimationPreset(
            name: "Hyper Beam Transition",
            fill: .kf,
            animation: KaraokeAnimation(choreography: .init(entrance: nil, transition: .init(entry: .hyperBeamSweep, exit: .hyperBeamSweep)))
        )

        let testSizes: [(String, CGSize)] = [
            ("no-video", CGSize(width: 780, height: 170)),
            ("25%-video", Self.previewSize(stageWidth: 1_100, videoShare: 0.25)),
            ("40%-video", Self.previewSize(stageWidth: 1_100, videoShare: 0.40)),
            ("50%-video", Self.previewSize(stageWidth: 1_100, videoShare: 0.50)),
            ("65%-video-narrow-tools", Self.previewSize(stageWidth: 1_100, videoShare: 0.65)),
            ("compact-880x560", CGSize(width: 420, height: LayoutMetric.karaokeStripHeight)),
        ]

        for preset in [departingSouls, typewriter, shatteredIce, curtainOpening, beamTransition] {
            var config = KaraokeRenderConfig()
            config.animation = preset.animation
            config.tagStyle = preset.fill ?? .k
            let loop = try #require(KaraokeSongLoop(document: document, selected: 0, config: config))
            let film = try #require(try await KaraokeBackdropFilm.film(.song(loop), quality: .draft))

            for (label, size) in testSizes {
                let viewport = CGRect(origin: .zero, size: size)
                let projected = film.rect(of: fullTextPlace, in: size)
                #expect(
                    projected.minX >= viewport.minX && projected.maxX <= viewport.maxX
                        && projected.minY >= viewport.minY && projected.maxY <= viewport.maxY,
                    "\(preset.name) @ \(label) size=\(size) projected=\(projected) focus=\(film.focus) full=\(fullTextPlace)"
                )
            }
        }
    }

    @Test("Rising Gauge and Line Scenes keep rendered letter height matching normal presets in both sample and song previews")
    func risingGaugeAndLineScenesKeepSteadyLetterHeight() async throws {
        let plainPreset = KaraokeAnimationPreset(name: "Plain", fill: .kf, animation: .none)
        let normalPreset = KaraokeAnimationPreset.curated[0]
        let risingGaugePreset = try #require(KaraokeAnimationPreset.curated.first { $0.animation.sungFX.contains { $0.kind == .risingGauge } })
        let standaloneRisingGauge = KaraokeAnimationPreset(name: "Rising Gauge", fill: .kf, animation: KaraokeAnimation(sungFX: [.init(.risingGauge)]))
        let lineScenePreset = try #require(KaraokeAnimationPreset.curated.first { $0.animation.scene != nil })
        let previewSize = Self.previewSize(stageWidth: 1_100, videoShare: 0.5)

        // 1. Sample preview (`Ka-ra-o-ke`) — compare true libass-rendered letter height (excluding \p1 shapes).
        let sampleCanvas = VideoSize(width: KaraokePreviewSample.videoWidth, height: KaraokePreviewSample.videoHeight)
        let restSeconds = KaraokePreviewSample.frameTimes[KaraokePreviewSample.restFrame]
        let plainSample = KaraokePreviewSample(plainPreset)
        let plainSampleFilm = try #require(try await KaraokeBackdropFilm.film(.sample(plainSample), quality: .draft))
        let plainSampleTextBox = try await Self.renderedTextBounds(of: plainSample.script, canvasSize: sampleCanvas, at: restSeconds)
        let plainSampleLetterHeight = plainSampleFilm.rect(of: plainSampleTextBox, in: previewSize).height
        try #require(plainSampleLetterHeight > 12)

        for preset in [normalPreset, standaloneRisingGauge, risingGaugePreset, lineScenePreset] {
            let sample = KaraokePreviewSample(preset)
            let film = try #require(try await KaraokeBackdropFilm.film(.sample(sample), quality: .draft))
            let textBox = try await Self.renderedTextBounds(of: sample.script, canvasSize: sampleCanvas, at: restSeconds)
            let renderedHeight = film.rect(of: textBox, in: previewSize).height
            #expect(film.focus == plainSampleFilm.focus, "\(preset.name) sample focus changed: \(film.focus) vs \(plainSampleFilm.focus)")
            #expect(abs(renderedHeight - plainSampleLetterHeight) < 2.0, "\(preset.name) sample letter height: \(renderedHeight) vs \(plainSampleLetterHeight)")
        }

        // 2. Real song line — compare focus and true libass-rendered letter height at 50% video width.
        let document = Self.songLine()
        var plainConfig = KaraokeRenderConfig()
        plainConfig.animation = .none
        let plainLoop = try #require(KaraokeSongLoop(document: document, selected: 0, config: plainConfig))
        let plainSongFilm = try #require(try await KaraokeBackdropFilm.film(.song(plainLoop), quality: .draft))
        let songCanvas = VideoSize(width: 960, height: 540)
        let songMidSeconds = 2.6
        let plainSongTextBox = try await Self.renderedTextBounds(of: plainLoop.script(), canvasSize: songCanvas, at: songMidSeconds)
        let plainSongLetterHeight = plainSongFilm.rect(of: plainSongTextBox, in: previewSize).height
        try #require(plainSongLetterHeight > 12)

        for preset in [normalPreset, standaloneRisingGauge, risingGaugePreset, lineScenePreset] {
            var config = KaraokeRenderConfig()
            config.animation = preset.animation
            config.tagStyle = preset.fill ?? .kf
            let loop = try #require(KaraokeSongLoop(document: document, selected: 0, config: config))
            let film = try #require(try await KaraokeBackdropFilm.film(.song(loop), quality: .draft))
            let textBox = try await Self.renderedTextBounds(of: loop.script(), canvasSize: songCanvas, at: songMidSeconds)
            let renderedHeight = film.rect(of: textBox, in: previewSize).height
            #expect(film.focus == plainSongFilm.focus, "\(preset.name) song focus changed: \(film.focus) vs \(plainSongFilm.focus)")
            #expect(abs(renderedHeight - plainSongLetterHeight) < 2.0, "\(preset.name) song letter height: \(renderedHeight) vs \(plainSongLetterHeight)")
            if preset.animation.scene != nil {
                // Wide Line Scene graphics extend past the preview edges instead of zooming the text out.
                let drawnScene = film.rect(of: film.frames[film.restPlace].place, in: previewSize)
                #expect(drawnScene.width > previewSize.width || drawnScene.height > previewSize.height, "\(preset.name) scene should extend past preview edges: \(drawnScene)")
            }
        }
    }

    @Test("Vertical Japanese and dual-row lane-1 song lines stay fully framed without clipping at 50% video width")
    func verticalAndDualRowSongLinesStayFramed() async throws {
        let departingSouls = try #require(KaraokeAnimationPreset.curated.first { $0.name == "Departing Souls" })
        let previewSize = Self.previewSize(stageWidth: 1_100, videoShare: 0.50)
        let viewport = CGRect(origin: .zero, size: previewSize)

        // 1. Vertical Right Japanese line with Departing Souls
        let jpLine = KaraokeLine(
            index: 0,
            startMs: 1_000,
            endMs: 3_600,
            text: "夜明けの空に君の声",
            romaji: "",
            syllables: ["夜", "明", "け", "の", "空", "に", "君", "の", "声"].map { .init(text: $0, romaji: "", durationCs: 28) }
        )
        let jpDoc = KaraokeDocument(lines: [jpLine])
        var plainJP = KaraokeRenderConfig()
        plainJP.layout = .verticalRight
        plainJP.showRomaji = false
        plainJP.showJapanese = true
        plainJP.showTranslation = false
        let plainJPLoop = try #require(KaraokeSongLoop(document: jpDoc, selected: 0, config: plainJP))
        let plainJPFilm = try #require(try await KaraokeBackdropFilm.film(.song(plainJPLoop), quality: .draft))
        let fullJPBox = plainJPFilm.frames[plainJPFilm.restPlace].place
        try #require(!fullJPBox.isEmpty)

        var departingJP = plainJP
        departingJP.animation = departingSouls.animation
        let departingJPLoop = try #require(KaraokeSongLoop(document: jpDoc, selected: 0, config: departingJP))
        let departingJPFilm = try #require(try await KaraokeBackdropFilm.film(.song(departingJPLoop), quality: .draft))
        let projectedJP = departingJPFilm.rect(of: fullJPBox, in: previewSize)
        #expect(
            projectedJP.minX >= viewport.minX && projectedJP.maxX <= viewport.maxX
                && projectedJP.minY >= viewport.minY && projectedJP.maxY <= viewport.maxY,
            "Vertical JP projected=\(projectedJP) viewport=\(viewport)"
        )

        // 2. Dual-row staging places line 1 on lane 1; its resting text stays centered and unclipped.
        let dualDoc = KaraokeDocument(lines: [
            KaraokeLine(index: 0, startMs: 1_000, endMs: 3_000, text: "sora ni", romaji: "sora ni",
                        syllables: ["so", "ra ", "ni"].map { .init(text: $0, romaji: $0, durationCs: 66) }),
            KaraokeLine(index: 1, startMs: 2_500, endMs: 4_500, text: "kimi no koe", romaji: "kimi no koe",
                        syllables: ["ki", "mi ", "no ", "ko", "e"].map { .init(text: $0, romaji: $0, durationCs: 40) }),
        ])
        var dualConfig = KaraokeRenderConfig()
        dualConfig.animation = KaraokeAnimation(choreography: KaraokeLineChoreography(staging: .dualRowStaging))
        let dualLoop = try #require(KaraokeSongLoop(document: dualDoc, selected: 1, config: dualConfig))
        let dualFilm = try #require(try await KaraokeBackdropFilm.film(.song(dualLoop), quality: .draft))
        let lane1Mid = try await Self.renderedTextBounds(of: dualLoop.restingScript(), canvasSize: VideoSize(width: 960, height: 540), at: 3.5)
        let projectedLane1 = dualFilm.rect(of: lane1Mid, in: previewSize)
        #expect(
            projectedLane1.minX >= viewport.minX && projectedLane1.maxX <= viewport.maxX
                && projectedLane1.minY >= viewport.minY && projectedLane1.maxY <= viewport.maxY,
            "Dual-row lane 1 projected=\(projectedLane1) viewport=\(viewport)"
        )
    }

    @Test("Design Preview resets zoom cleanly on live window resize, vertical-only resize, stage resize and compact transition", .timeLimit(.minutes(1)))
    func previewZoomResetsOnStageAndWindowResize() async throws {
        let key = KaraokeStageSolver.videoHeightStorageKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.set(Double(KaraokeStageSolver.defaultVideoHeight), forKey: key)

        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        // Host KaraokePage flexibly inside the window so setContentSize exercises a real live window resize without recreating views.
        page.window.contentView = NSHostingView(
            rootView: KaraokePage()
                .environment(page.model)
                .modelContainer(page.container)
        )
        page.window.setContentSize(CGSize(width: 1_160, height: 900))

        try await page.wait("Design Preview zoom surface ready") {
            page.window.contentLayoutRect.size == CGSize(width: 1_160, height: 900)
                && page.frame(describedAs: "Design Preview") != nil
                && !page.views(VideoZoomSurface.Surface.self, in: page.window.contentView).isEmpty
        }

        let loopSurface = try #require(page.views(VideoZoomSurface.Surface.self, in: page.window.contentView).first)
        let loopZoom = try #require(loopSurface.zoom)

        // 1. Zoom + pan stays active while window and stage are steady, then resets cleanly on live window resize.
        loopZoom.magnify(by: 2.2, at: CGPoint(x: 120, y: 80))
        loopZoom.drag(by: CGSize(width: 30, height: -15))
        try await page.wait("Zoomed state active") { loopZoom.isChanged && !page.buttons("Reset Zoom").isEmpty }

        page.window.setContentSize(CGSize(width: 1_020, height: 820))
        try await page.wait("Window resize resets preview zoom") {
            page.window.contentLayoutRect.size == CGSize(width: 1_020, height: 820)
                && !loopZoom.isChanged
                && loopZoom.transform == .identity
                && page.buttons("Reset Zoom").isEmpty
        }

        // 2. Pure vertical window resize (even when stage height stays fixed) resets stale preview zoom.
        loopZoom.magnify(by: 1.8, at: CGPoint(x: 100, y: 60))
        try await page.wait("Zoomed before vertical window resize") { loopZoom.isChanged && !page.buttons("Reset Zoom").isEmpty }

        page.window.setContentSize(CGSize(width: 1_020, height: 920))
        try await page.wait("Vertical window resize resets preview zoom") {
            page.window.contentLayoutRect.size == CGSize(width: 1_020, height: 920)
                && !loopZoom.isChanged
                && loopZoom.transform == .identity
                && page.buttons("Reset Zoom").isEmpty
        }

        // 3. Stage divider resize (changing stageVideoHeight) resets stale preview zoom.
        loopZoom.magnify(by: 2.0, at: CGPoint(x: 100, y: 60))
        try await page.wait("Zoomed before stage resize") { loopZoom.isChanged && !page.buttons("Reset Zoom").isEmpty }

        UserDefaults.standard.set(220.0, forKey: key)
        try await page.wait("Stage height change resets preview zoom") {
            !loopZoom.isChanged
                && loopZoom.transform == .identity
                && page.buttons("Reset Zoom").isEmpty
        }

        // 4. Shrinking into compact 880×560 resets zoom cleanly and keeps Design Preview in bounds; growing to 1160×760 stays clean.
        loopZoom.magnify(by: 1.9, at: CGPoint(x: 90, y: 50))
        try await page.wait("Zoomed before compact shrink") { loopZoom.isChanged && !page.buttons("Reset Zoom").isEmpty }

        page.window.setContentSize(CGSize(width: 880, height: 560))
        try await page.wait("Compact 880×560 resets zoom and keeps preview in bounds") {
            guard page.window.contentLayoutRect.size == CGSize(width: 880, height: 560),
                  let preview = page.frame(describedAs: "Design Preview") else { return false }
            return !loopZoom.isChanged
                && loopZoom.transform == .identity
                && page.buttons("Reset Zoom").isEmpty
                && CGRect(origin: .zero, size: CGSize(width: 880, height: 560)).contains(preview)
        }

        page.window.setContentSize(CGSize(width: 1_160, height: 760))
        try await page.wait("1160×760 layout stays clean") {
            guard page.window.contentLayoutRect.size == CGSize(width: 1_160, height: 760),
                  let preview = page.frame(describedAs: "Design Preview") else { return false }
            return !loopZoom.isChanged
                && page.describes("Height of the karaoke video")
                && CGRect(origin: .zero, size: CGSize(width: 1_160, height: 760)).contains(preview)
        }
    }
}

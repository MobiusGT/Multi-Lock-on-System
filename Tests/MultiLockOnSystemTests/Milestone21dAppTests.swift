import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

extension Page {
    private var karaokePicker: NSSegmentedControl? {
        views(NSSegmentedControl.self, in: window.contentView).first { control in
            (0..<control.segmentCount).map { control.label(forSegment: $0) } == KaraokeSection.allCases.map(\.rawValue)
        }
    }

    var karaokeSection: KaraokeSection? {
        guard let picker = karaokePicker, picker.selectedSegment >= 0 else { return nil }
        return KaraokeSection.allCases[picker.selectedSegment]
    }

    func selectKaraoke(_ section: KaraokeSection, until ready: () -> Bool = { true }) async throws {
        try await wait("Karaoke section picker") { karaokePicker != nil }
        let picker = try #require(karaokePicker)
        picker.selectedSegment = try #require(KaraokeSection.allCases.firstIndex(of: section))
        try #require(picker.sendAction(picker.action, to: picker.target))
        try await wait(section.rawValue) { karaokeSection == section && ready() }
    }
}

@Suite("21d Karaoke sections", .serialized, .onScreen)
@MainActor
struct Milestone21dAppTests {
    private func page(_ size: CGSize) throws -> Page {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        model.sidebar = .karaoke
        model.karaokeLyricsText = "みず"
        model.karaokeTranslationText = "Water"
        model.applyKaraokeDocument(KaraokeDocument(lines: (0..<16).map { index in
            KaraokeLine(index: index, startMs: index * 1_000, endMs: index * 1_000 + 900, text: "みず", romaji: "mizu",
                        translation: "Water \(index)", syllables: [])
        }), mediaPath: nil)
        model.subReviewTools.animations.gallery.page = .customize
        page.show(KaraokePage(), size: size)
        return page
    }

    @Test("The same design stays visible above each scroll view and a complete row of tiles fits",
          arguments: [CGSize(width: 880, height: 560), CGSize(width: 1_160, height: 760)])
    func stage(_ size: CGSize) async throws {
        let page = try page(size)
        defer { page.close() }
        try await page.wait("Lyrics") { page.describes("Japanese Lyrics") }
        try await page.wait("Window at its requested size") { page.window.contentLayoutRect.size == size }
        let bounds = CGRect(origin: .zero, size: size)
        let preview = try #require(page.frame(describedAs: "Design Preview"))
        #expect(bounds.contains(preview) && preview.height >= LayoutMetric.karaokeOptionPicture.height)
        for section in KaraokeSection.allCases {
            try await page.selectKaraoke(section) {
                switch section {
                case .lyrics: page.describes("Japanese Lyrics")
                case .style: !page.buttons("Smooth Sweep").isEmpty
                case .lines: page.describes("Timeline")
                }
            }
            try await page.settle()
            #expect(page.frames("Pause Preview").count + page.frames("Play Preview").count == 1)
            #expect(page.frame(describedAs: "Design Preview") == preview)
            let lists = page.overflows()
            #expect(lists.count <= 1)
            if section == .style {
                try #require(lists.count == 1)
                for mode in [KaraokeFillMode.instant, .smoothSweep, .outlineLead] {
                    let tile = try #require(page.frames(mode.title).first)
                    #expect(bounds.contains(tile) && tile.minY > preview.maxY && tile.height >= LayoutMetric.karaokeOptionPicture.height, "\(mode) \(tile)")
                }
            }
            if let list = lists.first {
                let clip = list.contentView
                clip.scroll(to: NSPoint(x: 0, y: 200))
                list.reflectScrolledClipView(clip)
                try await page.settle()
                #expect(clip.bounds.minY > 0)
                #expect(page.frame(describedAs: "Design Preview") == preview)
            }
        }
    }

    @Test("Customize, search and timing jumps show the target section before scrolling")
    func jumps() async throws {
        let page = try page(CGSize(width: 880, height: 560)), model = page.model
        defer { page.close() }
        let gallery = model.subReviewTools.animations.gallery
        gallery.page = .library
        model.karaokeAnimationChoice.use(KaraokeAnimationPreset.combos[2])
        try await page.wait("Initial lyrics layout") { page.window.contentLayoutRect.width == 880 && page.describes("Japanese Lyrics") }
        try await page.press("Customize This Preset") { gallery.page == .customize }
        try await page.wait("Style selected") { page.karaokeSection == .style }
        try await page.wait("Current Settings visible") { !page.buttons("Current Settings").isEmpty }
        #expect(gallery.effects.selectedTab == .currentSettings)
        model.karaokeSound.jump = .line(14)
        try await page.wait("Line fifteen in view") {
            page.karaokeSection == .lines && page.frame(describedAs: "#15").map { $0.minY > 0 && $0.maxY <= 560 } == true
        }
        let browser = gallery.effects
        await browser.prepare()
        browser.search = "Butterfly Flutter-Drop"
        let result = try #require(browser.results.first { $0.item.title == "Butterfly Flutter-Drop" })
        let steps = KaraokeChoiceSteps(choice: Bindable(model).karaokeAnimationChoice) { _ in }
        browser.select(result.item, steps: steps)
        try await page.wait("Search returns to the matching tab") {
            page.karaokeSection == .style && browser.jump == nil && browser.selectedTab == .guideMovement && !page.buttons("Classic Hop").isEmpty
        }
    }

    @Test("The first Library row fits below the toolbar and above the Activity Bar at minimum window size")
    func compactLibraryRow() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        page.model.sidebar = .karaoke
        page.model.subReviewTools.animations.gallery.page = .library
        page.model.karaokeSound.jump = .animations
        // The snapshot's 880 × 560 window has a 220 pt sidebar and a 52 pt toolbar.
        let size = CGSize(width: LayoutMetric.windowMinWidth - LayoutMetric.sidebarIdeal,
                          height: LayoutMetric.windowMinHeight - 52 - LayoutMetric.activityBarHeight)
        page.show(KaraokePage(), size: size)
        try await page.wait("Library first row") { !page.frames("Classic Smooth Sweep").isEmpty }
        try await page.settle()
        let tile = try #require(page.frames("Classic Smooth Sweep").first)
        #expect(tile.height > LayoutMetric.karaokeOptionPicture.height)
        #expect(tile.maxY <= size.height)
    }

    @Test("Recycled tiles keep the action of the visible item across shelves and back")
    func recycleTiles() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        var selected: Int?
        page.show(ScrollView {
            KaraokeTileGrid(.preset, shelves: [("First", Array(0..<40)), ("Last", Array(40..<81))]) { (item: Int) in
                KaraokeTileFace(title: "Tile \(item)", isOn: false, help: { "" }, look: item, still: { throw CancellationError() }, frames: { [] }) { selected = item }
            }
            .frame(maxWidth: .infinity)
        }, size: CGSize(width: 560, height: 240))
        try await page.wait("First tile") { !page.buttons("Tile 0").isEmpty }
        let list = try #require(page.overflows().first)
        let document = try #require(list.documentView)
        let clip = list.contentView
        for item in [80, 0] {
            let y = item == 0 ? 0 : document.frame.height - clip.bounds.height
            clip.scroll(to: NSPoint(x: 0, y: y))
            list.reflectScrolledClipView(clip)
            try await page.wait("Reused tile") { !page.buttons("Tile \(item)").isEmpty }
            try await page.press("Tile \(item)") { selected == item }
            #expect(page.buttons("Tile \(80 - item)").isEmpty)
        }
    }

    @Test("Leaving a section keeps lyrics, translations, unsubmitted line text and the effect search")
    func drafts() async throws {
        let page = try page(CGSize(width: 1_160, height: 760)), model = page.model
        defer { page.close() }
        try await page.wait("Lyrics editors") { page.views(NSTextView.self, in: page.window.contentView).contains { $0.string == "みず" } }
        for (before, after) in [("みず", "うみ"), ("Water", "Sea")] {
            let editor = try #require(page.views(NSTextView.self, in: page.window.contentView).first { $0.string == before })
            page.window.makeFirstResponder(editor)
            editor.insertText(after, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        }
        try await page.selectKaraoke(.style) { page.describes("Search Effects") || !page.buttons("Find").isEmpty }
        let browser = model.subReviewTools.animations.gallery.effects
        browser.search = "Paper"
        model.karaokeSound.jump = .line(3)
        let field = try await page.field("Water 3")
        field.stringValue = "A draft"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        try await page.selectKaraoke(.style) { !page.buttons("Find").isEmpty }
        try await page.wait("Line committed") { model.karaokeDocument?.lines[3].translation == "A draft" }
        #expect(browser.search == "Paper")
        try await page.selectKaraoke(.lyrics) { page.describes("Japanese Lyrics") }
        #expect(model.karaokeLyricsText == "うみ" && model.karaokeTranslationText == "Sea")
    }

    @Test("Compact Library puts filters behind Filters, resizing keeps preferred stage height, and option pictures stay still while scrolling")
    func compactFiltersResizeAndScrollQuietness() async throws {
        // 1. Hover mini-animations stay suppressed while scrolling and do not read scroll state when not hovered.
        var readScrollState = false
        let idle = KaraokeOptionPicture.canAnimate(isHovered: false, reducesMotion: false, isScrolling: { readScrollState = true; return false }())
        #expect(!idle && !readScrollState, "Idle tiles must not observe gallery.isScrolling")
        #expect(!KaraokeOptionPicture.canAnimate(isHovered: true, reducesMotion: false, isScrolling: true))
        #expect(!KaraokeOptionPicture.canAnimate(isHovered: true, reducesMotion: true, isScrolling: false))
        #expect(KaraokeOptionPicture.canAnimate(isHovered: true, reducesMotion: false, isScrolling: false))

        // 2. Preserved preferred stage height across compact 880×560 -> regular 1160×900, plus compact Filters & initial jump.
        let key = KaraokeStageSolver.videoHeightStorageKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.set(320.0, forKey: key)

        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        model.sidebar = .karaoke
        model.subReviewTools.animations.gallery.page = .library
        model.karaokeSound.jump = .animations
        page.show(KaraokePage(), size: CGSize(width: 880, height: 560))
        try await page.wait("Initial jump opens Style in compact mode") {
            page.window.contentLayoutRect.size == CGSize(width: 880, height: 560)
                && page.karaokeSection == .style
                && !page.buttons("Filters").isEmpty
        }
        #expect(page.overflows().count == 1)
        #expect(!page.describes("Height of the karaoke video"), "Compact strip omits stage resize dividers")

        // Leaving Style clears any lingering scroll state even when Animations is collapsed.
        model.subReviewTools.animations.gallery.isScrolling = true
        try await page.selectKaraoke(.lyrics) { page.describes("Japanese Lyrics") }
        #expect(!model.subReviewTools.animations.gallery.isScrolling)

        // Growing back out of compact restores resize dividers without overwriting the persisted stage height.
        page.show(KaraokePage(), size: CGSize(width: 1_160, height: 900))
        try await page.wait("Regular stage restores resize dividers") {
            page.window.contentLayoutRect.size == CGSize(width: 1_160, height: 900)
                && page.describes("Height of the karaoke video")
        }
        #expect(UserDefaults.standard.double(forKey: key) == 320.0)
    }

    @Test("Timing jumps to a Song Block group open Style and expand that song")
    func songGroupJump() async throws {
        let page = try page(CGSize(width: 1_160, height: 760)), model = page.model
        defer { page.close() }
        let karaoke = CueKaraoke(evenly: "sora ni", durationMs: 3_000, tagStyle: .kf, style: KaraokeStyle())
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 4_000, text: "sora ni", karaoke: karaoke)
        let song = try #require(ImportedKaraokeBlock(cues: [cue], preset: .sparkleTrail, primaryHex: "#40C0FF", accentHex: "#FF4080"))
        let lineID = try #require(song.lines.first?.id)
        model.subReviewTools.songs.install([song], for: model.karaokeSongEpisode)
        try await page.wait("Starts on Lyrics") { page.describes("Japanese Lyrics") }
        model.karaokeSound.jump = .group(lineID)
        try await page.wait("Song group jump switches to Style and expands song") {
            page.karaokeSection == .style
                && model.subReviewTools.songs.open.contains(song.id)
                && model.karaokeSound.jump == nil
        }
        // Jumping to the song itself from another section collapses Animations to bring Song Blocks to the top of Style.
        try await page.selectKaraoke(.lines) { page.describes("Timeline") }
        model.karaokeSound.jump = .song(song.id)
        try await page.wait("Song jump switches to Style") {
            page.karaokeSection == .style && model.karaokeSound.jump == nil
        }
    }
}

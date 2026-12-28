import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// A line with everything a line can have, in the full frame and in the gallery. Nothing may scroll or be cut off.
@Suite("18h Full frame and gallery without scrolling", .serialized, .onScreen)
@MainActor
struct CueFrameSheetTests {
    /// Three badges, a lock, a warning, two tracks and three transcripts.
    private func page(english: String = "Akari, wait for me before the gate closes!") throws -> Page {
        let page = try Page(lines: 3, mode: .detailed)
        for cue in page.cues.prefix(2) {
            (cue.editedText, cue.zoneRaw, cue.cueLocks, cue.isVerified) = ("Akari-san ,  wait for me!!", "top", [.text], true)
            cue.flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue
            (cue.sttOriginal, cue.sttRomanized, cue.sttEnglish) = ("灯さん、門が閉まる前に待って！", "Akari-san, mon ga shimaru mae ni matte!", english)
        }
        page.cues[2].sttOriginal = "待って"
        try page.container.mainContext.save()
        page.model.selectedCueUID = page.cues[0].uid
        return page
    }

    /// Opens the sheet as the window would, and returns its size.
    @discardableResult
    private func openSheet(_ page: Page, in window: CGSize, _ aspect: Double) async throws -> CGSize {
        let index = CueReviewIndex(followsListOrder: true), hygiene = CueHygieneIndex()
        index.rebuild(page.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        await hygiene.refresh(page.cues)
        let sheet = CueFrameSheet(
            index: index, hygiene: hygiene, spelling: SpellcheckIndex(), layers: STTLayerVisibility(), window: window, track: .constant(.enm),
            aspect: aspect
        )
        let host = NSHostingView(rootView: sheet.environment(page.model).modelContainer(page.container)), size = host.fittingSize
        page.window.setContentSize(size)
        page.window.contentView = host
        try await page.wait("The line is there") { !page.buttons("Fix").isEmpty && !page.buttons("Copy to Editor").isEmpty }
        try await page.settle()
        return host.fittingSize
    }

    /// Every button of a line, whole and inside the window.
    private func checkButtons(_ page: Page, in size: CGSize, _ comment: Comment) {
        for name in ["Fix", "Dismiss warning", "Copy to Editor", "Unlock cue text", "Lock cue timing", "Mark as Sign", "Opening", "Ending", "Karaoke", "Delete line 1"] {
            let frames = page.frames(name)
            #expect(frames.count == 1, "\(comment): \(name)")
            #expect(frames.allSatisfy { CGRect(origin: .zero, size: size).contains($0) && $0.height > 8 }, "\(comment): \(name) at \(frames)")
        }
    }

    @Test("The full frame shows all of a line without scrolling, as large as the window allows", arguments: [
        CGSize(width: 880, height: 560), CGSize(width: 1_160, height: 760), CGSize(width: 1_160, height: 900), CGSize(width: 1_512, height: 948),
        CGSize(width: 2_200, height: 800),
    ], [16.0 / 9, 4.0 / 3])
    func showsEverything(window: CGSize, aspect: Double) async throws {
        let page = try page()
        defer { page.close() }
        let size = try await openSheet(page, in: window, aspect), layout = CueFrameSheet.layout(in: window, aspectRatio: aspect)
        #expect(size == CueFrameSheet.size(in: window, aspectRatio: aspect), "Measured as the snapshots expect it")
        #expect(size.width < window.width && size.height < window.height)
        #expect(layout.placement == (aspect > 1.5 && window.height == 900 ? .below : .trailing))
        #expect(abs(layout.media.width / layout.media.height - aspect) < 0.001, "No black bars around the picture")
        #expect(page.overflows().isEmpty)
        checkButtons(page, in: size, "\(window)")

        // The locks are in the first row of the editor, right of the tracks, and the transcripts beside or below the text.
        let text = try #require(page.frames("Unlock cue text").first), timing = try #require(page.frames("Lock cue timing").first)
        #expect(text.midY == timing.midY && timing.minX > text.maxX)
        let editor = CGPoint(
            x: layout.placement == .below ? 20 : 36 + layout.media.width,
            y: 56 + (layout.placement == .below ? layout.media.height + LayoutMetric.galleryTransportHeight + 16 : 0)
        )
        #expect(abs(text.minY - editor.y) <= 4 && text.minX > editor.x + 80, "\(text) from \(editor)")
        let copy = try #require(page.frames("Copy to Editor").first), fix = try #require(page.frames("Fix").first)
        if layout.placement == .below { #expect(copy.minX > fix.maxX) } else { #expect(copy.minY > fix.maxY) }
    }

    @Test("A line with only a few words leaves the frame where it is")
    func staysStill() async throws {
        for window in [CGSize(width: 880, height: 560), CGSize(width: 1_160, height: 760)] {
            let page = try page()
            defer { page.close() }
            let size = try await openSheet(page, in: window, 16.0 / 9)
            page.press(.right)
            page.press(.right)
            #expect(page.model.selectedCueUID == page.cues[2].uid)
            _ = try await page.field("Line 3")
            try await page.settle()
            #expect(page.window.contentView?.fittingSize == size && page.buttons("Copy to Editor").isEmpty)
            #expect(page.frames("Mark as Sign").allSatisfy { CGRect(origin: .zero, size: size).contains($0) })
        }
    }

    @Test("The page gives its sheet the whole window, with the Activity Bar below it", arguments: [
        CGSize(width: 880, height: 560), CGSize(width: 1_160, height: 760),
    ])
    func measuresWholeWindow(window: CGSize) async throws {
        let page = try page()
        defer { page.close() }
        page.model.fetchJob(uid: page.cues[0].jobUID)?.displayAspectRatio = "4:3"
        page.window.setContentSize(window)
        page.show(VStack(spacing: 0) {
            STTComparePage()
            ActivityBar()
        }, size: window)
        try await page.press("Inspect full video frame at 00:00:01.000") { page.window.shownSheet != nil }
        let sheet = try #require(page.window.shownSheet), size = CueFrameSheet.size(in: window, aspectRatio: 4.0 / 3)
        // Without the title bar, which only the stand-in window of the tests gives a sheet.
        try await page.wait("The sheet has the size that the snapshots expect, \(size)") {
            let shown = sheet.contentLayoutRect.size
            return abs(shown.width - size.width) < 1 && abs(shown.height - size.height) < 1
        }
        try await page.press("Done") { page.window.shownSheet == nil }
    }

    @Test("A much longer line takes a little of the frame before anything scrolls")
    func growsForLongLines() async throws {
        // Tall enough that the editor goes below the frame.
        let window = CGSize(width: 1_160, height: 900), page = try page(
            english: "Akari, wait for me before the gate closes, because the others have already gone home and I cannot carry all of this alone!"
        )
        defer { page.close() }
        page.cues[0].editedText = "Akari-san ,  wait for me!!\nThe others have already gone home,\nand I can't carry all of this alone."
        let size = try await openSheet(page, in: window, 16.0 / 9), usual = CueFrameSheet.size(in: window, aspectRatio: 16.0 / 9)
        #expect(size.width < usual.width && size.width > 0.8 * usual.width && size.height <= usual.height)
        #expect(page.overflows().isEmpty)
        checkButtons(page, in: size, "long line")
    }

    struct GalleryCase: CustomTestStringConvertible, Sendable {
        let testDescription: String
        /// Without the sidebar and the toolbar.
        let size: CGSize
        let shape: String
        var english = "Akari, wait for me before the gate closes!"
        var isUnderVideo = false
    }

    @Test("The gallery cuts nothing off in both window sizes, whether the transcripts are under the video or in the editor", arguments: [
        GalleryCase(testDescription: "880×560, 16:9", size: CGSize(width: 660, height: 508), shape: "16:9"),
        GalleryCase(testDescription: "880×560, 4:3", size: CGSize(width: 660, height: 508), shape: "4:3"),
        // 18q: the controls are one row again, which leaves the room under the video.
        GalleryCase(testDescription: "1160×760, 16:9", size: CGSize(width: 940, height: 708), shape: "16:9", isUnderVideo: true),
        GalleryCase(testDescription: "1160×760, 4:3", size: CGSize(width: 940, height: 708), shape: "4:3"),
        GalleryCase(
            testDescription: "1160×760, 16:9 with two rows of English", size: CGSize(width: 940, height: 708), shape: "16:9",
            english: "Akari, wait for me before the gate closes, because the others have already gone home and I cannot carry it!", isUnderVideo: true
        ),
    ])
    func fitsGallery(_ gallery: GalleryCase) async throws {
        let page = try page(english: gallery.english), size = gallery.size
        defer { page.close() }
        page.model.fetchJob(uid: page.cues[0].jobUID)?.displayAspectRatio = gallery.shape
        // A dismissed warning is in the **Display** menu, so it takes no room above the gallery.
        page.cues[2].editedText = "Two  spaces"
        page.model.dismissHygiene(uid: page.cues[2].uid)
        page.model.sttCompareViewMode = .gallery
        page.window.setContentSize(size)
        page.show(STTComparePage(), size: size)
        try await page.wait("The line is there") { !page.buttons("Fix").isEmpty && !page.buttons("Copy to Editor").isEmpty }
        try await page.settle()
        #expect(page.overflows().isEmpty, "\(page.overflows().map { ($0.documentView?.frame.size, $0.contentView.bounds.size) })")
        checkButtons(page, in: size, "\(gallery)")
        let copy = try #require(page.frames("Copy to Editor").first), text = try #require(page.frames("Unlock cue text").first)
        #expect((copy.maxX < text.minX) == gallery.isUnderVideo, "Copy at \(copy)")
    }
}

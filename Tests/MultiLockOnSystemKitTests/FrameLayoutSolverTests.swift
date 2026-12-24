import CoreGraphics
import MultiLockOnSystemKit
import Testing

@Suite("18c Frame and gallery layout")
struct FrameLayoutSolverTests {
    private typealias Lightbox = FrameLightboxLayoutSolver

    private func lightbox(_ width: CGFloat, _ height: CGFloat, _ aspect: Double) -> Lightbox {
        Lightbox(containerSize: CGSize(width: width, height: height), mediaAspectRatio: aspect, minEditorWidth: 264, maxEditorWidth: 400)
    }

    /// A line with everything it can have. The text of a wider editor wraps less.
    private static func fullLine(_ placement: Lightbox.Placement, _ width: CGFloat) -> CGFloat {
        switch placement {
        case .trailing: width < 320 ? 272 : 240
        case .below: width < 640 ? 168 : 140
        }
    }

    // MARK: Lightbox

    /// The room of the frame sheet in windows of 880×560 and 1160×760.
    private static let small = CGSize(width: 776, height: 420), regular = CGSize(width: 1_056, height: 620)

    @Test("18h: at 1160×760, a 16:9 frame has its editor below, where it is larger and nothing scrolls")
    func regularWindow() {
        let layout = lightbox(Self.regular.width, Self.regular.height, 16.0 / 9).layout(editorHeight: Self.fullLine)
        #expect(layout.placement == .below && layout.fits)
        #expect(layout.media == CGSize(width: 824, height: 463.5) && layout.editor == CGSize(width: 824, height: 140.5))
        #expect(layout.content == CGSize(width: 824, height: 620), "As wide as the frame, so nothing stands beside it")
        // Beside the editor it would be 776 wide.
        let beside = lightbox(Self.regular.width, Self.regular.height, 16.0 / 9).layout { placement, _ in placement == .below ? 400 : 272 }
        #expect(beside.placement == .trailing && beside.media.width == 776)
    }

    @Test("18h: at 880×560, a 16:9 frame is larger beside its editor, and nothing scrolls there either")
    func smallestWindow() {
        let solver = lightbox(Self.small.width, Self.small.height, 16.0 / 9), layout = solver.layout(editorHeight: Self.fullLine)
        #expect(layout.placement == .trailing && layout.fits)
        #expect(layout.media == CGSize(width: 496, height: 279) && layout.editor == CGSize(width: 264, height: 280))
        // Above the lowest strip there is, the frame would be 468 wide, which is also too narrow for two columns.
        #expect(solver.layout { placement, _ in placement == .below ? 140 : 272 }.placement == .trailing)
    }

    @Test("A 4:3 frame has its editor on the right in both windows and in larger ones", arguments: [
        small, regular, CGSize(width: 1_280, height: 720), CGSize(width: 1_600, height: 900),
    ])
    func standardFramesGoBeside(size: CGSize) {
        let layout = lightbox(size.width, size.height, 4.0 / 3).layout(editorHeight: Self.fullLine)
        #expect(layout.placement == .trailing && layout.fits)
        #expect(layout.media.width == min(size.width - 280, (size.height * 4 / 3 / 4).rounded(.down) * 4))
        #expect(layout.editor.width >= 264 && layout.editor.height >= 272)
    }

    @Test("An ultrawide window has room for the editor on the right, and a tall one below", arguments: [16.0 / 9, 1.85])
    func otherWindows(aspect: Double) {
        let ultrawide = lightbox(1_816, 660, aspect).layout(editorHeight: Self.fullLine)
        #expect(ultrawide.placement == .trailing && ultrawide.fits && ultrawide.media.height > 656 && ultrawide.editor.width == 400)
        for size in [CGSize(width: 1_000, height: 1_000), CGSize(width: 900, height: 1_200)] {
            let tall = lightbox(size.width, size.height, aspect).layout(editorHeight: Self.fullLine)
            #expect(tall.placement == .below && tall.fits && tall.media.width == size.width)
        }
    }

    @Test("18h: a place without scrolling wins over a larger frame")
    func neverScrolls() {
        let solver = lightbox(Self.regular.width, Self.regular.height, 4.0 / 3)
        // Beside the editor the frame is larger, but the line would scroll there at every width.
        let below = solver.layout { placement, _ in placement == .below ? 160 : 700 }
        #expect(below.placement == .below && below.fits && below.media.width < solver.layout(editorHeight: Self.fullLine).media.width)
        // A wider column is enough for a line that is a little too long.
        let wider = lightbox(Self.small.width, Self.small.height, 4.0 / 3).layout { $0 == .below ? 400 : $1 < 300 ? 440 : 400 }
        #expect(wider.placement == .trailing && wider.fits && wider.editor.width == 304)
        // A line that fits nowhere scrolls beside the frame, which stays as large as it was.
        let long = solver.layout { _, _ in 900 }
        #expect(!long.fits && long.placement == .trailing && long.media.width == 776 && long.content.height <= Self.regular.height)
    }

    @Test("18h: a strip that needs more height when it is narrower still shows everything")
    func stripWraps() {
        let need: (Lightbox.Placement, CGFloat) -> CGFloat = { $0 == .below ? 160 + max(0, 900 - $1) / 4 : 900 }
        let layout = lightbox(Self.regular.width, Self.regular.height, 16.0 / 9).layout(editorHeight: need)
        #expect(layout.placement == .below && layout.fits)
        #expect(layout.editor.height >= need(.below, layout.editor.width) && layout.editor.width == layout.media.width)
    }

    @Test("Every size: nothing scrolls, the larger frame wins, keeps its exact shape, and nothing is cut off or padded")
    func everyLightbox() {
        for aspect in [4.0 / 3, 1.5, 16.0 / 9, 1.85, 2.39, 0.75] {
            for width in stride(from: 640.0, through: 1_600, by: 37) {
                for height in stride(from: 360.0, through: 1_100, by: 41) {
                    let solver = lightbox(width, height, aspect), layout = solver.layout(editorHeight: Self.fullLine)
                    let other = solver.layout { ($0 == layout.placement ? 10_000 : 0) + Self.fullLine($0, $1) }
                    #expect(layout.fits && layout.editor.height >= Self.fullLine(layout.placement, layout.editor.width))
                    #expect(!other.fits || layout.media.width >= other.media.width)
                    // No letterbox: the picture's own height, not a box around it.
                    #expect(abs(layout.media.width / aspect - layout.media.height) < 0.001)
                    #expect(layout.content.width <= width && layout.content.height <= height)
                    #expect(layout.media.width.truncatingRemainder(dividingBy: 4) == 0)
                    switch layout.placement {
                    case .below:
                        // The sheet is as wide as the frame, so no pillars stand beside it.
                        #expect(layout.content.width == layout.media.width && layout.editor.width >= 544)
                        #expect(abs(layout.media.height + 16 + layout.editor.height - layout.content.height) < 0.001)
                    case .trailing:
                        #expect(layout.editor.width >= 264 && layout.media.width + 16 + layout.editor.width == layout.content.width)
                        // As tall as the frame, or as the line when that needs more.
                        #expect(layout.content.height - layout.media.height < 4 || layout.content.height == 272 || layout.content.height == 240)
                    }
                }
            }
        }
    }

    @Test("18k: the controls of the video take their height from the picture, so nothing scrolls and no bars show in both windows", arguments: [
        small, regular,
    ], [16.0 / 9, 4.0 / 3])
    func controlsBelowPicture(size: CGSize, aspect: Double) {
        let solver = Lightbox(
            containerSize: size, mediaAspectRatio: aspect, minEditorWidth: 264, maxEditorWidth: 400, transportHeight: 32
        )
        let layout = solver.layout(editorHeight: Self.fullLine), still = lightbox(size.width, size.height, aspect).layout(editorHeight: Self.fullLine)
        #expect(layout.placement == .trailing && layout.fits)
        #expect(layout.editor.height >= Self.fullLine(.trailing, layout.editor.width))
        #expect(layout.media.height + 32 <= layout.content.height && layout.content.height <= size.height && layout.content.width <= size.width)
        #expect(abs(layout.media.width / aspect - layout.media.height) < 0.001, "The picture itself, with nothing added around it")
        #expect(layout.media.width + 16 + layout.editor.width == layout.content.width)
        // At most the controls' own height is lost.
        #expect(layout.media.width <= still.media.width && layout.media.width >= still.media.width - (32 * aspect).rounded(.up) - 4)
    }

    @Test("18k: every size keeps its shape and scrolls nothing with the controls of the video below it")
    func everyLightboxWithControls() {
        for aspect in [4.0 / 3, 16.0 / 9, 2.39] {
            for width in stride(from: 640.0, through: 1_600, by: 74) {
                for height in stride(from: 380.0, through: 1_100, by: 41) {
                    let layout = Lightbox(
                        containerSize: CGSize(width: width, height: height), mediaAspectRatio: aspect, minEditorWidth: 264, maxEditorWidth: 400,
                        transportHeight: 32
                    ).layout(editorHeight: Self.fullLine)
                    #expect(layout.fits && layout.editor.height >= Self.fullLine(layout.placement, layout.editor.width))
                    #expect(abs(layout.media.width / aspect - layout.media.height) < 0.001)
                    #expect(layout.content.width <= width && layout.content.height <= height)
                    let below = layout.placement == .below ? 16 + layout.editor.height : 0
                    #expect(layout.media.height + 32 + below <= layout.content.height + 0.001)
                }
            }
        }
    }

    @Test("A broken shape counts as 16:9", arguments: [0, -1, .nan, .infinity])
    func brokenShape(aspect: Double) {
        #expect(lightbox(1_000, 700, aspect).layout(editorHeight: Self.fullLine) == lightbox(1_000, 700, 16.0 / 9).layout(editorHeight: Self.fullLine))
    }

    // MARK: Gallery

    private func gallery(_ size: CGSize, _ aspect: Double) -> GalleryLayoutSolver {
        GalleryLayoutSolver(
            containerSize: size, mediaAspectRatio: aspect, minEditorWidth: 264, minEditorHeight: 248, transportHeight: 32,
            captionHeight: 32, filmstripHeight: 80, maxFilmstripGrowth: 84, spacing: 12
        )
    }

    /// Room that no part of the gallery uses, beside and below the video.
    private func gutters(_ layout: GalleryLayoutSolver.Layout, in size: CGSize) -> (width: CGFloat, height: CGFloat) {
        let stage = size.height - 80 - layout.filmstripGrowth - 12
        let panel = (layout.hasCaption ? 32 : 0) + (layout.panelHeight > 0 ? 12 + layout.panelHeight : 0)
        switch layout.placement {
        case .trailing:
            return (size.width - layout.media.width - 12 - layout.editor.width, stage - layout.media.height - 32 - panel)
        case .below:
            return (size.width - layout.media.width, stage - layout.media.height - 32 - 12 - layout.editor.height)
        }
    }

    /// The gallery without its margins at 880×560 and 1160×760, with one and with two rows of controls above it.
    @Test("No dead gutters in the two window sizes", arguments: [
        CGSize(width: 620, height: 400), CGSize(width: 620, height: 364), CGSize(width: 900, height: 600), CGSize(width: 900, height: 564),
    ], [4.0 / 3, 16.0 / 9])
    func fillsWindow(size: CGSize, aspect: Double) {
        let layout = gallery(size, aspect).layout, gutters = gutters(layout, in: size)
        #expect(gutters.width == 0 && (0..<4).contains(gutters.height), "\(layout)")
        #expect(abs(layout.media.width / aspect - layout.media.height) < 0.001)
        #expect(layout.media.width * layout.media.height > 0.25 * size.width * size.height * (aspect > 1.5 ? 0.8 : 1))
        #expect(layout.placement == .trailing && layout.editor.width >= 264)
        #expect(layout.editor.height + (layout.hasCaption ? 32 : 0) >= 248)
    }

    @Test("A 4:3 video leaves its extra width to the editor, and a tall page puts the editor below a wide video")
    func adapts() {
        let wide = CGSize(width: 1_600, height: 760)
        let standard = gallery(wide, 4.0 / 3).layout, film = gallery(wide, 16.0 / 9).layout
        #expect(standard.placement == .trailing && standard.editor.width > film.editor.width && standard.editor.width > 700)
        let tall = gallery(CGSize(width: 900, height: 1_100), 16.0 / 9).layout
        #expect(tall.placement == .below && tall.media.width == 900 && tall.editor.width == 900 && tall.filmstripGrowth == 84)
    }

    @Test("Every size: the video keeps its shape and all of the room is used")
    func everyGallery() {
        for aspect in [4.0 / 3, 16.0 / 9, 2.39] {
            for width in stride(from: 600.0, through: 2_400, by: 53) {
                for height in stride(from: 360.0, through: 1_400, by: 37) {
                    let size = CGSize(width: width, height: height), layout = gallery(size, aspect).layout
                    let gutters = gutters(layout, in: size)
                    // In the narrowest pages, the editor needs more height than a wide video and the parts below it.
                    let most: CGFloat = width >= 700 ? 4 : aspect > 2 ? 20 : 8
                    #expect(gutters.width == 0 && (-0.001..<most).contains(gutters.height), "\(aspect) in \(size): \(layout)")
                    #expect(abs(layout.media.width / aspect - layout.media.height) < 0.001)
                    #expect(layout.editor.width >= 264 && (0...84).contains(layout.filmstripGrowth))
                    #expect(layout.panelHeight == 0 || layout.panelHeight >= 72)
                }
            }
        }
    }

    @Test("18k: a notice never makes the video cover anything, and only the lowest page has a wider editor for it", arguments: [
        CGSize(width: 628, height: 400), CGSize(width: 908, height: 600),
    ], [16.0 / 9, 4.0 / 3])
    func noticeInGallery(size: CGSize, aspect: Double) {
        func solver(_ notice: CGFloat) -> GalleryLayoutSolver {
            GalleryLayoutSolver(
                containerSize: size, mediaAspectRatio: aspect, minEditorWidth: 264, minEditorHeight: 276, noticeHeight: notice, noticeEditorWidth: 312,
                transportHeight: 32, captionHeight: 32, filmstripHeight: 80, maxFilmstripGrowth: 84, spacing: 12
            )
        }
        let usual = solver(0).layout, layout = solver(52).layout, isLow = size.height == 400
        #expect(layout.placement == .trailing && abs(layout.media.width / aspect - layout.media.height) < 0.001)
        #expect(layout.media.width + 12 + layout.editor.width == size.width && layout.editor.width >= (isLow ? 312 : 264))
        #expect(isLow || layout.media == usual.media, "With enough height the video keeps its size")
        #expect(isLow || layout.editor.height >= 276 + 52)
        #expect(layout.editor.height + layout.filmstripGrowth + 80 + 12 <= size.height)
    }
}

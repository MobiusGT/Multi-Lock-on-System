import CoreGraphics
import MultiLockOnSystemKit
import Testing

@Suite("18c Frame and gallery layout")
struct FrameLayoutSolverTests {
    private func lightbox(_ width: CGFloat, _ height: CGFloat, _ aspect: Double) -> FrameLightboxLayoutSolver {
        FrameLightboxLayoutSolver(
            containerSize: CGSize(width: width, height: height), mediaAspectRatio: aspect, minEditorHeight: 248, minEditorWidth: 264,
            maxEditorWidth: 400
        )
    }

    // MARK: Lightbox

    @Test("A wide frame in a tall or square window has its editor below", arguments: [16.0 / 9, 2.39])
    func wideFramesStack(aspect: Double) {
        #expect(lightbox(1_000, 1_000, aspect).placement == .below)
        #expect(lightbox(900, 1_200, aspect).placement == .below)
        // The whole width is the frame's.
        #expect(lightbox(1_000, 1_000, aspect).layout.media.width == 1_000)
    }

    @Test("A 4:3 frame in a wide window has its editor on the right", arguments: [CGSize(width: 1_280, height: 720), CGSize(width: 1_600, height: 900)])
    func standardFramesGoBeside(size: CGSize) {
        let layout = lightbox(size.width, size.height, 4.0 / 3).layout
        #expect(layout.placement == .trailing)
        // As tall as the window allows, to within one step of the grid.
        #expect(layout.media.height > size.height - 4 && layout.editor.width >= 264)
    }

    @Test("In the smallest window the editor goes to the right, where the frame is more than twice as large")
    func smallestWindow() {
        // 880×560 less the margins of the sheet and its title.
        let solver = lightbox(776, 420, 16.0 / 9)
        #expect(solver.placement == .trailing)
        #expect(solver.mediaSize(.trailing).height > 1.5 * solver.mediaSize(.below).height)
        #expect(solver.layout.editor.width >= 264 && solver.layout.editor.height >= 248)
    }

    @Test("Every size: the larger frame wins, keeps its exact shape, and nothing is cut off or padded")
    func everyLightbox() {
        for aspect in [4.0 / 3, 1.5, 16.0 / 9, 1.85, 2.39, 0.75] {
            for width in stride(from: 640.0, through: 1_600, by: 37) {
                for height in stride(from: 360.0, through: 1_100, by: 41) {
                    let solver = lightbox(width, height, aspect), layout = solver.layout
                    let other = solver.mediaSize(layout.placement == .below ? .trailing : .below)
                    #expect(layout.media.width >= other.width)
                    // No letterbox: the picture's own height, not a box around it.
                    #expect(abs(layout.media.width / aspect - layout.media.height) < 0.001)
                    #expect(layout.content.width <= width && layout.content.height <= height)
                    #expect(layout.editor.width >= 264 && layout.editor.height >= min(248, height) - 4)
                    #expect(layout.media.width.truncatingRemainder(dividingBy: 4) == 0)
                    switch layout.placement {
                    case .below:
                        // The sheet is as wide as the frame, so no pillars stand beside it.
                        #expect(layout.content.width == max(layout.media.width, 264))
                        #expect(abs(layout.media.height + 16 + layout.editor.height - layout.content.height) < 0.001)
                    case .trailing:
                        #expect(layout.media.width + 16 + layout.editor.width == layout.content.width)
                        #expect(layout.content.height - layout.media.height < 4 || layout.content.height <= 248)
                    }
                }
            }
        }
    }

    @Test("A broken shape counts as 16:9", arguments: [0, -1, .nan, .infinity])
    func brokenShape(aspect: Double) {
        #expect(lightbox(1_000, 700, aspect).layout == lightbox(1_000, 700, 16.0 / 9).layout)
    }

    // MARK: Gallery

    private func gallery(_ size: CGSize, _ aspect: Double) -> GalleryLayoutSolver {
        GalleryLayoutSolver(
            containerSize: size, mediaAspectRatio: aspect, minEditorWidth: 264, minEditorHeight: 248, transportHeight: 32,
            captionHeight: 32, filmstripHeight: 80, maxFilmstripGrowth: 72, spacing: 12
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
        #expect(tall.placement == .below && tall.media.width == 900 && tall.editor.width == 900 && tall.filmstripGrowth == 72)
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
                    #expect(layout.editor.width >= 264 && (0...72).contains(layout.filmstripGrowth))
                    #expect(layout.panelHeight == 0 || layout.panelHeight >= 60)
                }
            }
        }
    }
}

import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("18m The modes of STT Compare")
struct STTCompareViewModeTests {
    private struct Defaults {
        let name = "mls-18m-\(UUID().uuidString)"
        let store: UserDefaults

        init() throws { store = try #require(UserDefaults(suiteName: name)) }
        func remove() { store.removePersistentDomain(forName: name) }
    }

    @Test("The picker offers four modes in this order")
    func titles() {
        #expect(STTCompareViewMode.allCases.map(\.title) == ["Detailed", "Compact", "Gallery", "Classic"])
        #expect(STTCompareViewMode.allCases.map(\.help) == [
            "Detailed — 4-Layer Cards", "Compact — Split Table", "Gallery — Frame Filmstrip", "Classic — Video, Waveform & List",
        ])
        #expect(Set(STTCompareViewMode.allCases.map(\.symbol)).count == 4)
        #expect(STTCompareViewMode.allCases.filter { !$0.hasRows } == [.gallery])
        #expect(STTCompareViewMode.allCases.filter(\.showsVideo) == [.gallery, .classic])
    }

    @Test("What the two old pickers showed maps to one mode", arguments: [
        ("list", "cards", .detailed), ("list", "split_table", .compact), ("list", "table", .compact), (nil, "split_table", .compact),
        ("gallery", "cards", .gallery), ("gallery", "split_table", .gallery), ("gallery", nil, .gallery), ("list", nil, .detailed),
        ("carousel", "cards", .detailed), ("carousel", "split_table", .detailed), ("list", "grid", .detailed), (nil, nil, .detailed),
    ] as [(String?, String?, STTCompareViewMode)])
    func legacy(view: String?, layout: String?, mode: STTCompareViewMode) {
        #expect(STTCompareViewMode(legacyView: view, legacyLayout: layout) == mode)
    }

    @Test("Old choices are read once and replaced, and the new one wins from then on")
    func migrates() throws {
        let defaults = try Defaults()
        defer { defaults.remove() }
        defaults.store.set("list", forKey: "sttCompareMode")
        defaults.store.set("split_table", forKey: "sttCompareLayout")
        #expect(STTCompareViewMode.load(from: defaults.store) == .compact)
        #expect(defaults.store.string(forKey: STTCompareViewMode.defaultsKey) == "compact")
        #expect(defaults.store.object(forKey: "sttCompareMode") == nil && defaults.store.object(forKey: "sttCompareLayout") == nil)

        STTCompareViewMode.classic.save(to: defaults.store)
        defaults.store.set("gallery", forKey: "sttCompareMode")
        #expect(STTCompareViewMode.load(from: defaults.store) == .classic, "An old choice never beats the new one")
    }

    @Test("Every mode survives a restart, and an unknown one opens Detailed")
    func roundTrip() throws {
        let defaults = try Defaults()
        defer { defaults.remove() }
        #expect(STTCompareViewMode.load(from: defaults.store) == .detailed)
        #expect(defaults.store.object(forKey: STTCompareViewMode.defaultsKey) == nil, "Looking saves nothing")
        for mode in STTCompareViewMode.allCases {
            mode.save(to: defaults.store)
            #expect(STTCompareViewMode.load(from: defaults.store) == mode)
        }
        defaults.store.set("timeline", forKey: STTCompareViewMode.defaultsKey)
        #expect(STTCompareViewMode.load(from: defaults.store) == .detailed)
        #expect(STTCompareViewMode.load(from: nil) == .detailed)
    }
}

@Suite("18m The panes of Classic")
struct ClassicWorkspaceLayoutSolverTests {
    private typealias Solver = ClassicWorkspaceLayoutSolver

    /// The page below its two rows of controls, without its margins, in windows of 880×560 and 1160×760 and on a large display.
    static let small = CGSize(width: 620, height: 398), regular = CGSize(width: 900, height: 630), large = CGSize(width: 2_200, height: 1_200)

    private func check(_ layout: Solver.Layout, in size: CGSize, _ comment: Comment? = nil) {
        let parts = [layout.video, layout.editorDivider, layout.waveform, layout.editor, layout.listDivider, layout.list], page = CGRect(origin: .zero, size: size)
        for (place, part) in parts.enumerated() {
            #expect(page.contains(part), comment)
            for other in parts.dropFirst(place + 1) { #expect(part.intersection(other).width * part.intersection(other).height == 0, comment) }
        }
        #expect(layout.video.width + layout.editorDivider.width + layout.editor.width == size.width, comment)
        #expect(layout.listDivider.maxY == layout.list.minY && layout.list.maxY == size.height && layout.list.width == size.width, comment)
        #expect(layout.editor.maxY == layout.listDivider.minY && layout.editorDivider.maxY == layout.editor.maxY, comment)
        #expect(layout.waveform.width == (layout.isWaveformBelowVideo ? layout.video : layout.editor).width, comment)
    }

    @Test("Without a drag, the top has just under half of the height, and the video is as wide as its picture", arguments: [regular, large])
    func defaults(size: CGSize) {
        let layout = Solver(containerSize: size).layout
        check(layout, in: size)
        #expect((0.45...0.50).contains(layout.video.height / size.height) && layout.video.height == layout.listDivider.minY)
        #expect(layout.video.width == layout.picture.width && !layout.isWaveformBelowVideo)
        #expect(layout.video.width.truncatingRemainder(dividingBy: 4) == 0 && layout.video.height.truncatingRemainder(dividingBy: 4) == 0)
    }

    @Test("In the smallest window every pane has its minimum, and the waveform fills the place below the controls")
    func smallest() {
        let layout = Solver(containerSize: Self.small).layout
        check(layout, in: Self.small)
        #expect(layout.video.size == CGSize(width: 272, height: 188) && layout.waveform == CGRect(x: 0, y: 196, width: 272, height: 44))
        #expect(layout.editor.size == CGSize(width: 340, height: 240) && layout.list.size == CGSize(width: 620, height: 150))
    }

    @Test("19c: No size of the window leaves room beside the picture or below its controls", arguments: [16.0 / 9, 4.0 / 3, 2.39, 1.85])
    func leavesNoGap(aspect: Double) {
        for width in stride(from: CGFloat(620), through: 2_400, by: 44) {
            for height in stride(from: CGFloat(398), through: 1_400, by: 38) {
                let size = CGSize(width: width, height: height), layout = Solver(containerSize: size, aspectRatio: aspect).layout
                check(layout, in: size, "\(size)")
                #expect(layout.video.width - layout.picture.width <= 4, "Beside the picture, \(size)")
                #expect((0...4).contains(layout.video.height - 32 - layout.picture.height), "The controls are right below the picture, \(size)")
                let end = layout.isWaveformBelowVideo ? layout.waveform.maxY : layout.video.maxY
                #expect(layout.listDivider.minY - end <= 8, "Below the controls, \(size)")
                #expect(layout.waveform.height >= Solver.waveformHeights.lowerBound && layout.waveform.height <= Solver.waveformHeights.upperBound, "\(size)")
            }
        }
    }

    @Test("19c: While the window gets wider, the video only grows, and the list moves in small steps but where the waveform changes sides")
    func resizesSmoothly() {
        var before: Solver.Layout?, moves = 0
        for width in stride(from: CGFloat(620), through: 2_400, by: 4) {
            let layout = Solver(containerSize: CGSize(width: width, height: 630)).layout
            if let before {
                #expect((0...4).contains(layout.video.width - before.video.width), "\(width)")
                if layout.isWaveformBelowVideo == before.isWaveformBelowVideo {
                    #expect(abs(layout.listDivider.minY - before.listDivider.minY) <= 4, "\(width)")
                } else {
                    moves += 1
                }
            }
            before = layout
        }
        #expect(moves == 1)
    }

    @Test("No share makes a pane smaller than its minimum", arguments: [0.01, 0.3, 0.5, 0.8, 0.99], [regular, large])
    func clamps(share: Double, size: CGSize) {
        let layout = Solver(containerSize: size, splits: .init(top: share, video: share)).layout
        check(layout, in: size)
        #expect(layout.listDivider.minY >= Solver.minTopHeight && layout.list.height >= Solver.minListHeight)
        #expect(layout.video.width >= Solver.minVideoWidth && layout.editor.width >= Solver.minEditorWidth)
    }

    @Test("A page that is too small shares its room and still fits", arguments: [
        CGSize(width: 500, height: 300), CGSize(width: 40, height: 20), CGSize(width: 6, height: 6), .zero, CGSize(width: -10, height: -10),
    ])
    func tooSmall(size: CGSize) {
        let room = CGSize(width: max(0, size.width), height: max(0, size.height)), solver = Solver(containerSize: size, splits: .init(top: 0.9))
        check(solver.layout, in: room)
        #expect(solver.splits(moving: .list, by: 40) == solver.splits && solver.splits(moving: .editor, by: -40) == solver.splits, "Nothing to drag")
    }

    @Test("A divider follows the pointer, takes the other one along, stops at the minimums and comes back from there at once")
    func drags() {
        let solver = Solver(containerSize: Self.regular), start = solver.layout
        func moved(_ divider: Solver.Divider, _ distance: CGFloat) -> Solver {
            Solver(containerSize: Self.regular, splits: solver.splits(moving: divider, by: distance))
        }
        for distance in [CGFloat(20), -20, -40, -60] {
            let list = moved(.list, distance).layout, editor = moved(.editor, distance).layout
            #expect(list.listDivider.minY == start.listDivider.minY + distance && list.video.width == list.picture.width, "\(distance)")
            #expect((list.video.width > start.video.width) == (distance > 0), "A higher video is a wider one, \(distance)")
            #expect(editor.video.width == start.video.width + distance && editor.video.height == editor.listDivider.minY, "\(distance)")
            #expect((editor.video.height > start.video.height) == (distance > 0), "A wider video is a higher one, \(distance)")
        }
        #expect(moved(.list, 5_000).layout.list.height == Solver.minListHeight)
        #expect(moved(.list, -5_000).layout.listDivider.minY == Solver.minTopHeight)
        #expect(moved(.editor, 5_000).layout.editor.width <= Solver.minEditorWidth + 4)
        #expect(moved(.editor, -5_000).layout.video.width == Solver.minVideoWidth)
        let far = moved(.editor, 5_000)
        #expect(Solver(containerSize: Self.regular, splits: far.splits(moving: .editor, by: -20)).layout.video.width == far.layout.video.width - 20)
    }

    @Test("The picture keeps its shape above its controls, wherever the dividers are", arguments: [16.0 / 9, 4.0 / 3, 2.39, 9.0 / 16], [0.05, 0.48, 0.95])
    func picture(aspect: Double, share: Double) {
        for size in [Self.small, Self.regular, Self.large] {
            let layout = Solver(containerSize: size, aspectRatio: aspect, splits: .init(top: share, video: share)).layout, picture = layout.picture
            check(layout, in: size)
            #expect(picture.width > 0 && abs(picture.width / picture.height - aspect) < 0.001)
            #expect(picture.width <= layout.video.width && picture.height + 32 <= layout.video.height)
        }
        #expect(Solver(containerSize: .zero, aspectRatio: .nan).layout.picture.width == 0)
    }

    @Test("The dividers survive a restart, and nonsense goes back to the usual shares")
    func persistence() throws {
        let name = "mls-18m-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        #expect(Solver.Splits.load(from: store) == .init() && Solver.Splits.load(from: nil) == .init())
        let splits = Solver.Splits(top: 0.61, video: 0.4)
        splits.save(to: store)
        #expect(Solver.Splits.load(from: store) == splits)
        store.set(0, forKey: Solver.Splits.topKey)
        store.set(Double.nan, forKey: Solver.Splits.videoKey)
        #expect(Solver.Splits.load(from: store) == .init())
    }
}

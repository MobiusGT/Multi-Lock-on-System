import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 18p: outside of **Detailed**, signs, songs, locks and checked lines are symbols. Each of them says what it means to the pointer
/// and to VoiceOver, and none of them moves anything.
@Suite("18p Marks of a line as symbols with help", .serialized, .onScreen)
@MainActor
struct STTCompareMarksTests {
    private static let locks: [CueLockFlags] = [.text, .timing, .all]
    private static let marks: [LineMark] = [.top, .sign(comment: ""), .op, .ed, .karaoke, .verified] + locks.map(LineMark.locked)
    private static let comment = "Sign: STORE ROOM 03"

    /// The first line has every mark: a locked, checked sign at the top that is part of the sung opening. The second one has none.
    private func page(_ mode: STTCompareViewMode) throws -> Page {
        let page = try Page(lines: 4, mode: mode), cue = page.cues[0]
        (cue.zoneRaw, cue.isVerified, cue.cueLocks) = (ZoneKind.top.rawValue, true, .all)
        (cue.isSignMarked, cue.signComment, cue.song) = (true, Self.comment, SongTag(section: .op, isKaraoke: true))
        for cue in page.cues { cue.sttEnglish = "Transcript" }
        try page.container.mainContext.save()
        page.model.selectedCueUID = cue.uid
        page.show(STTComparePage())
        return page
    }

    /// Finds the mark as VoiceOver does it, and points at it.
    private func check(_ mark: LineMark, _ page: Page, _ comment: Comment) async throws {
        try await page.wait("\(mark)") { page.frame(describedAs: mark.help) != nil }
        let frame = try #require(page.frame(describedAs: mark.help), comment)
        #expect(frame.size == CGSize(width: LayoutMetric.markWidth, height: LayoutMetric.markHeight), "\(comment): \(mark) is \(frame.size)")
        for x in [frame.minX + 3, frame.midX, frame.maxX - 3] {
            #expect(page.help(at: CGPoint(x: x, y: frame.midY)) == mark.help, "\(comment): \(mark) at \(x)")
        }
    }

    // MARK: - The symbols

    @Test("Every symbol exists on this macOS, and every mark has its own help")
    func symbols() throws {
        for mark in Self.marks where mark != .op && mark != .ed {
            for name in [mark.symbol, mark.outlineSymbol] {
                let symbol = try #require(name)
                #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol) would be blank")
            }
        }
        for symbol in ["lock.doc.fill", "lock.open", "lock.badge.clock.fill", "clock"] {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol) would be blank")
        }
        #expect(Self.marks.allSatisfy { !$0.help.isEmpty } && Set(Self.marks.map(\.help)).count == Self.marks.count)
        #expect(Set(Self.locks.map { LineMark.locked($0).symbol }).count == 3, "A locked text and locked times look different")
        #expect(LineMark.top.help == "Top (\\an8) — positioned at top of frame")
        #expect(LineMark.sign(comment: "Sign").help == LineMark.sign(comment: "").help, "The note a tag starts with says nothing new")
        #expect(LineMark.sign(comment: Self.comment).help.hasSuffix(Self.comment))
    }

    @Test("All pills are equally wide, and a tag keeps its size when it goes on or off")
    func sizes() {
        func size(_ view: some View) -> CGSize { NSHostingView(rootView: view.fixedSize()).fittingSize }
        for mark in Self.marks {
            #expect(size(LineMarkPill(mark: mark)) == CGSize(width: LayoutMetric.markWidth, height: LayoutMetric.markHeight), "\(mark)")
            #expect(size(LineMarkToggle(mark: mark, isOn: true)) == size(LineMarkToggle(mark: mark, isOn: false)), "\(mark)")
        }
        let locks = ([[]] + Self.locks).map { size(CueLockControls(locks: $0, isCompact: true, onToggleTextLock: {}, onToggleTimingLock: {})) }
        #expect(Set(locks.map(\.width)).count == 1, "\(locks)")
    }

    // MARK: - The views

    @Test("Compact, Gallery and Classic explain every symbol to the pointer and to VoiceOver", arguments: [STTCompareViewMode.compact, .gallery, .classic])
    func compactViews(_ mode: STTCompareViewMode) async throws {
        let page = try page(mode), name = Comment(rawValue: mode.rawValue)
        defer { page.close() }
        try await page.settle()
        for mark in [LineMark.top, .sign(comment: Self.comment), .op, .karaoke, .verified] { try await check(mark, page, name) }
        if mode == .classic { try await check(.locked(.all), page, name) }
        for text in ["Top (\\an8)", "Top", "Text locked", "Verified"] { #expect(!page.describes(text), "\(mode): no words, but “\(text)”") }
        // The locked line cannot be tagged, and says why.
        try checkFirst("Marked as Sign", "Unlock the text to change the sign tag", page, name)

        // A tag that is on has a color, and the buttons of a line without a lock say what they do.
        let cue = page.cues[0]
        cue.cueLocks = []
        try await page.wait("Unlocked") { page.isEnabled("Marked as Sign") == true }
        try await page.settle()
        try checkFirst("Marked as Sign", "Remove Sign Tag", page, name)
        try checkFirst("Karaoke", "Toggle Karaoke — romaji lyrics (spell-check skipped)", page, name)
        try checkFirst("Opening", "Opening theme — click to take this line out", page, name)
        try checkFirst("Ending", "Ending theme — click to add this line", page, name)
        for button in ["Marked as Sign", "Opening", "Ending", "Karaoke"] {
            #expect(page.frames(button).first?.width == LayoutMetric.markToggleWidth, "\(mode): \(button)")
        }
        let before = page.frames("Karaoke").first
        try await page.press("Karaoke") { !cue.song.isKaraoke }
        try await page.settle()
        #expect(page.frames("Karaoke").first == before, "\(mode): nothing moves")
    }

    private func checkFirst(_ name: String, _ help: String, _ page: Page, _ comment: Comment) throws {
        let frame = try #require(page.frames(name).first, "\(comment): \(name)")
        #expect(page.help(at: CGPoint(x: frame.midX, y: frame.midY)) == help, "\(comment): \(name)")
    }

    /// The width of the page in a window of 1160 and of 880 points, beside the sidebar.
    @Test("In Compact, the number, the time and the symbols of a line are never on top of each other", arguments: [940, 660] as [CGFloat])
    func compactPlace(width: CGFloat) async throws {
        let page = try page(.compact)
        defer { page.close() }
        page.window.setContentSize(CGSize(width: width, height: 700))
        page.show(STTComparePage(), size: CGSize(width: width, height: 700))
        try await page.settle()
        let names = ["#001", "00:00:01.000"] + [LineMark.sign(comment: Self.comment), .op, .karaoke, .verified, .top].map(\.help)
        let frames: [CGRect] = try names.map { name in try #require(page.frame(describedAs: name), "\(name)") }
        for (one, frame) in frames.enumerated() {
            #expect(frame.width >= 20, "\(names[one]): \(frame)")
            for (two, other) in frames.enumerated() where two > one { #expect(!frame.intersects(other), "\(names[one]) and \(names[two])") }
        }
    }

    @Test("Frame & Subtitle has the same symbols, and its locks say what a click does")
    func frameSheet() async throws {
        let page = try page(.detailed), cue = page.cues[0], window = CGSize(width: 880, height: 560)
        defer { page.close() }
        let index = CueReviewIndex(followsListOrder: true), hygiene = CueHygieneIndex()
        index.rebuild(page.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        page.show(
            CueFrameSheet(
                index: index, hygiene: hygiene, spelling: SpellcheckIndex(), layers: STTLayerVisibility(), window: window, track: .constant(.enm),
                aspect: 16.0 / 9
            ),
            size: CueFrameSheet.size(in: window, aspectRatio: 16.0 / 9)
        )
        try await page.settle()
        for mark in [LineMark.top, .sign(comment: Self.comment), .op, .karaoke, .verified] { try await check(mark, page, "sheet") }
        #expect(!page.describes("Text locked") && !page.describes("Top (\\an8)"))
        try checkFirst("Unlock cue text", "Text Locked — click to unlock", page, "sheet")
        try checkFirst("Unlock cue timing", "Timing Locked — click to unlock", page, "sheet")
        let timing = page.frames("Unlock cue timing").first
        try await page.press("Unlock cue text") { cue.cueLocks == .timing }
        try await page.settle()
        #expect(page.frames("Unlock cue timing").first == timing, "The button beside it stays")
        try checkFirst("Marked as Sign", "Remove Sign Tag", page, "sheet")
    }

    @Test("Detailed still says it in words, and Top is only Top")
    func detailed() async throws {
        let page = try page(.detailed)
        defer { page.close() }
        try await page.settle()
        for text in ["Verified", "Sign", "Opening Karaoke"] { #expect(page.describes(text), "\(text)") }
        #expect(!page.describes("Top (\\an8)"))
        // The badge and the button of the same name.
        let badge = try #require(page.frame(describedAs: LineMark.top.help)), button = try #require(page.frames(LineMark.top.help).first)
        for frame in [badge, button] {
            #expect(frame.width > LayoutMetric.markToggleWidth + 8 && frame.width < 72, "A symbol and three letters: \(frame)")
            #expect(page.help(at: CGPoint(x: frame.midX, y: frame.midY)) == LineMark.top.help)
        }
        for name in ["Marked as Sign", "Karaoke"] {
            #expect(try #require(page.frames(name).first).width > LayoutMetric.markToggleWidth + 8, "\(name) is written out")
        }
        // Songs and locks look as before.
        try checkFirst("Unlock cue text", page.helpOfLockedText, page, "detailed")
    }

    @Test("In Classic, all of a row still selects and drags its line, also on top of a symbol")
    func classicGrip() async throws {
        let page = try page(.classic), uid = page.cues[0].uid
        defer { page.close() }
        let list = try await page.list(), row = try #require(try list.handle(uid).enclosingRow), content = try #require(page.window.contentView)
        let frame = row.convert(row.bounds, to: nil)
        for x in stride(from: frame.minX + 2, to: frame.maxX - 2, by: 4) {
            let hit = content.hitTest(content.superview?.convert(CGPoint(x: x, y: frame.midY), from: nil) ?? .zero)
            #expect((hit as? RowHandle.HandleView)?.rowID == uid, "\(x): \(String(describing: hit))")
        }
        // A click on the symbol of a sign selects its line.
        page.model.goToCue(page.cues[2].uid)
        let grips = page.views(RowHandle.HandleView.self, in: row)
        #expect(grips.count == 1 + 6, "One behind the row and one for each symbol")
        page.drag(from: try #require(grips.last), to: nil)
        #expect(page.model.selectedCueUID == uid)
    }
}

private extension NSView {
    var enclosingRow: NSView? { sequence(first: self, next: \.superview).first { $0.superview === enclosingScrollView?.documentView } }
}

extension Page {
    var helpOfLockedText: String {
        "Text is locked against Smart Rewrap, QC Fix-It, Find & Replace, Split, and batch transforms. Click to unlock (⌘Z undoable)."
    }

    /// The help that the pointer gets at a point, measured from the top of the window. SwiftUI looks it up when the pointer rests, in
    /// the tracking area of the hosting view, and that is asked here. A view on top that takes the pointer hides it there too.
    func help(at point: CGPoint) -> String? {
        guard let content = window.contentView else { return nil }
        let place = CGPoint(x: point.x, y: window.contentLayoutRect.height - point.y)
        let ask = NSSelectorFromString("dynamicToolTipStringAtPoint:trackingRect:")
        typealias Ask = @convention(c) (NSObject, Selector, NSPoint, UnsafeMutablePointer<NSRect>) -> Unmanaged<NSString>?
        let hit = content.hitTest(content.superview?.convert(place, from: nil) ?? place)
        for view in sequence(first: hit ?? content, next: \.superview) {
            for case let owner as NSObject in view.trackingAreas.map(\.owner) where owner.responds(to: ask) {
                var area = NSRect.zero
                let answer = unsafeBitCast(owner.method(for: ask), to: Ask.self)(owner, ask, view.convert(place, from: nil), &area)
                if let text = answer?.takeUnretainedValue() { return text as String }
            }
        }
        return nil
    }
}

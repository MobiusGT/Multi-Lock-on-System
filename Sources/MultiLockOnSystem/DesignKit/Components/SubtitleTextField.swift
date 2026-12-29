import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18d The text box of a line

/// The text of a subtitle, with misspelled words and wrong punctuation underlined.
///
/// Every row of a long list has one, so a box that nobody types in is only a drawn label, and AppKit's one text editor per
/// window moves into the box that has the focus. 20o: the label is a picture from the background (`PaintedView`), because a new text
/// in an `NSTextField` makes SwiftUI lay out the whole row a second time. A right-click on something underlined opens its menu in both states. Anywhere
/// else on a box without the focus, the menu of the row opens.
struct SubtitleTextField: NSViewRepresentable {
    /// Shown while the box is empty, and read by VoiceOver.
    let title: String
    @Binding var text: String
    var style = NSFont.TextStyle.body
    var isItalic = false
    var lines = 1...4
    /// 20o: nil while someone types and nobody looked for them yet. The box then leaves its underlines where they are.
    var squiggles: [SubtitleSquiggle]? = []
    /// 19c: what the pointer gets while it rests on the box. Where the box cuts its text off, it gets all of the text.
    var help = ""
    /// The line that has the focus. The box takes it when this becomes `id`, and gives it back when this becomes another one.
    var focus: Binding<UUID?>? = nil
    var id: UUID? = nil
    /// 20s: the point of the window where the cursor goes when the box takes the focus. Without one, all of the text is selected.
    var cursor: (@MainActor () -> NSPoint?)? = nil
    /// A click on a box without the focus, with the keys that were held. ⇧ and ⌘ pick lines, so they never start typing.
    var onClick: (@MainActor (NSEvent.ModifierFlags) -> Void)? = nil
    var menu: (@MainActor (SubtitleSquiggle) -> NSMenu?)? = nil
    /// 19c: a key of the text editor, such as Return. Returns whether the key is done with.
    var onCommand: (@MainActor (Selector, NSTextView) -> Bool)? = nil

    func makeNSView(context: Context) -> SubtitleField { SubtitleField() }

    func updateNSView(_ view: SubtitleField, context: Context) {
        view.show(self, isEnabled: context.environment.isEnabled)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SubtitleField, context: Context) -> CGSize? {
        let width = proposal.width.map { $0.isFinite ? max($0, 1) : LayoutMetric.sheetCompact } ?? LayoutMetric.sheetCompact
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }

    nonisolated static func font(_ style: NSFont.TextStyle, isItalic: Bool) -> NSFont {
        let font = NSFont.preferredFont(forTextStyle: style)
        return isItalic ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
    }
}

final class SubtitleField: NSTextField, NSTextViewDelegate, NSTextFieldDelegate, NSViewToolTipOwner {
    private var content: SubtitleTextField?
    /// What the label or the editor shows now, to leave it alone when nothing changed.
    private var shown: (text: String, marks: [SubtitleSquiggle])?
    private var hadFocus = false
    private var isLeaving = false
    /// Undo steps of the typing. They end with the typing, as in every text box.
    private let typing = TypingUndoManager()
    /// The end of the word that is being typed. It is not underlined before it is finished.
    private var typedEnd: Int?
    private var measured: (text: String, width: CGFloat, height: CGFloat)?
    private let face = SubtitleFace()
    /// Whether `face` shows the text and the box itself is empty.
    private var isDrawn = false

    /// Measures text for every box. One is enough, because it only answers questions.
    private static let ruler: NSTextFieldCell = {
        let ruler = NSTextFieldCell(textCell: "")
        ruler.wraps = true
        ruler.isBezeled = true
        ruler.bezelStyle = .roundedBezel
        ruler.truncatesLastVisibleLine = true
        return ruler
    }()
    /// How tall a box with so many lines is. The same for every row, so it is measured once per font.
    private static var rooms: [NSFont: [Int: CGFloat]] = [:]

    init() {
        super.init(frame: .zero)
        isEditable = true
        isSelectable = true
        isBezeled = true
        bezelStyle = .roundedBezel
        lineBreakMode = .byWordWrapping
        cell?.wraps = true
        cell?.isScrollable = false
        cell?.truncatesLastVisibleLine = true
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(face)
    }

    override class var cellClass: AnyClass? {
        get { SubtitleFieldCell.self }
        set {}
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private var editor: NSTextView? { currentEditor() as? NSTextView }

    // MARK: Showing a line

    func show(_ content: SubtitleTextField, isEnabled: Bool) {
        let previous = self.content
        self.content = content
        if self.isEnabled != isEnabled { self.isEnabled = isEnabled }
        if previous?.title != content.title { setAccessibilityLabel(content.title) }
        if previous?.style != content.style || previous?.isItalic != content.isItalic || previous?.lines != content.lines {
            font = SubtitleTextField.font(content.style, isItalic: content.isItalic)
            maximumNumberOfLines = content.lines.upperBound
            // A box with one line scrolls sideways while someone types.
            let isRow = content.lines.upperBound == 1
            usesSingleLineMode = isRow
            cell?.wraps = !isRow
            cell?.isScrollable = isRow
            (measured, shown) = (nil, nil)
            placeFace()
        }
        if previous?.help != content.help { setAccessibilityHelp(content.help) }
        delegate = content.onCommand == nil ? nil : self
        showText()
        let hasFocus = content.id != nil && content.focus?.wrappedValue == content.id
        if hasFocus != hadFocus {
            hadFocus = hasFocus
            // The focus must not move while SwiftUI is still updating its views.
            if hasFocus == (editor == nil) { Task { self.moveFocus() } }
        }
    }

    private func showText() {
        guard let content else { return }
        guard let editor else {
            face.isDimmed = !isEnabled
            let marks = content.squiggles ?? []
            if let shown, isDrawn, shown == (content.text, marks) { return }
            shown = (content.text, marks)
            face.text = Self.marked(content.text, font: font, with: marks)
            if !isDrawn {
                super.stringValue = ""
                (isDrawn, face.isHidden) = (true, false)
            }
            // The box itself always is empty, and would show it above the text.
            let hint = content.text.isEmpty ? content.title : nil
            if placeholderString != hint { placeholderString = hint }
            return
        }
        // Japanese input is still being composed.
        guard !editor.hasMarkedText() else { return }
        if editor.string != content.text {
            // ⌘Z, a correction or **Copy to Editor** changed the line. The steps of the typing no longer fit it.
            let place = min(editor.selectedRange().location, content.text.utf16.count)
            editor.string = content.text
            editor.setSelectedRange(NSRange(location: place, length: 0))
            typing.removeAllActions()
            typedEnd = nil
            shown = nil
        }
        underline(in: editor)
    }

    /// Puts the text into the box, where someone is about to type.
    private func showForTyping() {
        guard isDrawn, let content else { return }
        super.attributedStringValue = Self.marked(content.text, font: font, with: content.squiggles ?? [])
        placeholderString = content.title
        (isDrawn, face.isHidden) = (false, true)
    }

    private func placeFace() {
        guard let area = cell?.drawingRect(forBounds: bounds), face.frame != area else { return }
        face.frame = area
    }

    override var stringValue: String {
        get { isDrawn ? face.text.string : super.stringValue }
        set { super.stringValue = newValue }
    }

    override var attributedStringValue: NSAttributedString {
        get { isDrawn ? face.text : super.attributedStringValue }
        set { super.attributedStringValue = newValue }
    }

    private func underline(in editor: NSTextView) {
        guard let content, let squiggles = content.squiggles, let storage = editor.textStorage, storage.string == content.text else { return }
        let marks = squiggles.filter {
            !($0.isSpelling && $0.range.upperBound == typedEnd && editor.selectedRange() == NSRange(location: $0.range.upperBound, length: 0))
        }
        if let shown, shown == (content.text, marks) { return }
        shown = (content.text, marks)
        storage.beginEditing()
        for key in [NSAttributedString.Key.underlineStyle, .underlineColor, .backgroundColor] {
            storage.removeAttribute(key, range: NSRange(location: 0, length: storage.length))
            editor.typingAttributes[key] = nil
        }
        for mark in marks where mark.range.upperBound <= storage.length { storage.addAttributes(Self.marks.line(of: mark), range: mark.range) }
        storage.endEditing()
    }

    private static let marks = SquiggleColors(
        spelling: NSColor(Surface.danger), punctuation: NSColor(Surface.warning), ground: NSColor(Surface.warningFill)
    )

    private static func marked(_ text: String, font: NSFont?, with marks: [SubtitleSquiggle]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: font ?? .preferredFont(forTextStyle: .body), .foregroundColor: NSColor.controlTextColor,
        ])
        for mark in marks where mark.range.upperBound <= result.length { result.addAttributes(Self.marks.line(of: mark), range: mark.range) }
        return result
    }

    /// As tall as the text, within the lines the box may have.
    func height(forWidth width: CGFloat) -> CGFloat {
        let lines = content?.lines ?? 1...4, font = font ?? .preferredFont(forTextStyle: .body)
        if lines.upperBound == 1 { return Self.room(for: 1, font: font) }
        let text = editor.map(\.string) ?? content?.text ?? ""
        if let measured, measured.text == text, measured.width == width { return measured.height }
        let height = min(
            max(Self.height(of: text, font: font, width: width), Self.room(for: lines.lowerBound, font: font)),
            Self.room(for: lines.upperBound, font: font)
        )
        measured = (text, width, height)
        return height
    }

    private static func height(of text: String, font: NSFont, width: CGFloat) -> CGFloat {
        if ruler.font != font { ruler.font = font }
        ruler.stringValue = text
        return ruler.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 10_000)).height.rounded(.up)
    }

    private static func room(for lines: Int, font: NSFont) -> CGFloat {
        if let known = rooms[font]?[lines] { return known }
        // An empty line has no height, so each one gets a letter.
        let room = height(of: Array(repeating: "X", count: lines).joined(separator: "\n"), font: font, width: 10_000)
        rooms[font, default: [:]][lines] = room
        return room
    }

    /// `sizeThatFits` answers for the box. AppKit would measure the text once more for its constraints.
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

    // MARK: Help

    /// One area for the whole box. What it says is made only when the pointer rests on it, so a list that scrolls measures nothing.
    override func setFrameSize(_ newSize: NSSize) {
        let isSame = newSize == frame.size
        super.setFrameSize(newSize)
        guard !isSame else { return }
        placeFace()
        removeAllToolTips()
        addToolTip(bounds, owner: self, userData: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let content else { return "" }
        let font = font ?? .preferredFont(forTextStyle: .body)
        let isCutOff = editor == nil && Self.height(of: content.text, font: font, width: bounds.width) > Self.room(for: content.lines.upperBound, font: font)
        return isCutOff ? content.text : content.help
    }

    // MARK: Focus

    private func moveFocus() {
        guard let window, hadFocus == (editor == nil) else { return }
        window.makeFirstResponder(hadFocus ? self : nil)
        guard let editor, let point = content?.cursor?() else { return }
        editor.setSelectedRange(NSRange(location: editor.characterIndexForInsertion(at: editor.convert(point, from: nil)), length: 0))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A row that a jump has just scrolled into view.
        if window != nil, hadFocus, editor == nil { Task { self.moveFocus() } }
    }

    override func becomeFirstResponder() -> Bool {
        showForTyping()
        guard super.becomeFirstResponder() else {
            showText()
            return false
        }
        if let editor {
            // Only this box says what is wrong. The checker of macOS knows no glossary.
            editor.isContinuousSpellCheckingEnabled = false
            editor.isGrammarCheckingEnabled = false
            editor.isAutomaticSpellingCorrectionEnabled = false
            NotificationCenter.default.addObserver(
                self, selector: #selector(selectionChanged), name: NSTextView.didChangeSelectionNotification, object: editor
            )
            typing.removeAllActions()
            typedEnd = nil
            shown = nil
            underline(in: editor)
        }
        hadFocus = true
        if let content, let focus = content.focus, focus.wrappedValue != content.id { focus.wrappedValue = content.id }
        return true
    }

    override func textDidEndEditing(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
        super.textDidEndEditing(notification)
        // Return ends the editing and starts it again with everything selected.
        guard editor == nil else { return }
        shown = nil
        showText()
        hadFocus = false
        guard let content, let focus = content.focus, focus.wrappedValue == content.id else { return }
        // SwiftUI removes this row right now, and its state must not change before that is done.
        if isLeaving { Task { if focus.wrappedValue == content.id { focus.wrappedValue = nil } } } else { focus.wrappedValue = nil }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, editor != nil {
            isLeaving = true
            window?.makeFirstResponder(nil)
            isLeaving = false
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.contains(.control), let onClick = content?.onClick else { return super.mouseDown(with: event) }
        onClick(flags)
        if flags.isDisjoint(with: [.shift, .command]) { super.mouseDown(with: event) }
    }

    // MARK: Typing

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        storeTyping()
    }

    private func storeTyping() {
        guard let content, let editor, !editor.hasMarkedText() else { return }
        typedEnd = editor.selectedRange().location
        content.text = editor.string
        // A locked line takes no text.
        if content.text != editor.string { showText() }
        // One line stays one line, and SwiftUI would lay out the row for every letter.
        if content.lines.upperBound > 1 { invalidateIntrinsicContentSize() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Return and Esc belong to the Japanese input first.
        !textView.hasMarkedText() && content?.onCommand?(commandSelector, textView) == true
    }

    @objc private func selectionChanged() {
        guard typedEnd != nil, let editor, editor.selectedRange() != NSRange(location: typedEnd ?? 0, length: 0) else { return }
        typedEnd = nil
        underline(in: editor)
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        typing.window = window?.undoManager
        // The text editor reports typing that is taken back to nobody, and the line would then put it into the box again.
        typing.changed = { [weak self] in self?.storeTyping() }
        return typing
    }

    // MARK: Menus

    /// The menu of what is underlined there. Without one, the click goes on to the row.
    override func menu(for event: NSEvent) -> NSMenu? {
        squiggle(at: convert(event.locationInWindow, from: nil)).flatMap { content?.menu?($0) } ?? super.menu(for: event)
    }

    /// The same menu on top of the usual one of a text box.
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at index: Int) -> NSMenu? {
        guard let mark = content?.squiggles?.first(where: { $0.range.contains(index) || $0.range.upperBound == index }),
              let own = content?.menu?(mark) else { return menu }
        menu.insertItem(.separator(), at: 0)
        for item in own.items.reversed() {
            own.removeItem(item)
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    func squiggle(at point: CGPoint) -> SubtitleSquiggle? {
        content?.squiggles?.first { mark in frames(of: mark).contains { $0.insetBy(dx: -2, dy: -2).contains(point) } }
    }

    /// Where something underlined is drawn, one frame per visual line.
    func frames(of mark: SubtitleSquiggle) -> [CGRect] {
        guard let cell, mark.range.upperBound <= attributedStringValue.length else { return [] }
        let area = cell.drawingRect(forBounds: bounds)
        let storage = NSTextStorage(attributedString: attributedStringValue), layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: area.width, height: 10_000))
        container.lineFragmentPadding = 2
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        var frames: [CGRect] = []
        layout.enumerateEnclosingRects(
            forGlyphRange: layout.glyphRange(forCharacterRange: mark.range, actualCharacterRange: nil),
            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
        ) { frame, _ in frames.append(frame.offsetBy(dx: area.minX, dy: area.minY)) }
        return frames
    }
}

/// Tells VoiceOver the text of a box that only shows a picture of it.
private final class SubtitleFieldCell: NSTextFieldCell {
    /// The text editors of the windows, one for each as usual.
    private static let editors = NSMapTable<NSWindow, NSTextView>.weakToStrongObjects()

    /// 20o: TextKit 2 gives a line new views and measures all of it for every letter, which takes twice as long as one line of text
    /// needs in TextKit 1.
    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        guard let window = controlView.window else { return nil }
        if let known = Self.editors.object(forKey: window) { return known }
        let editor = NSTextView(usingTextLayoutManager: false)
        editor.isFieldEditor = true
        Self.editors.setObject(editor, forKey: window)
        return editor
    }

    private var text: NSAttributedString? { (controlView as? SubtitleField)?.attributedStringValue }

    override func accessibilityValue() -> Any? { text?.string ?? super.accessibilityValue() }
    override func accessibilityNumberOfCharacters() -> Int { text?.length ?? super.accessibilityNumberOfCharacters() }
    override func accessibilityVisibleCharacterRange() -> NSRange { NSRange(location: 0, length: accessibilityNumberOfCharacters()) }

    override func accessibilityString(for range: NSRange) -> String? { accessibilityAttributedString(for: range)?.string }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        guard let text else { return super.accessibilityAttributedString(for: range) }
        return range.lowerBound >= 0 && range.upperBound <= text.length ? text.attributedSubstring(from: range) : nil
    }
}

/// The text of a box that nobody types in.
private final class SubtitleFace: PaintedView {
    var text = NSAttributedString() {
        didSet { needsDisplay = true }
    }
    var isDimmed = false {
        didSet { if isDimmed != oldValue { needsDisplay = true } }
    }

    private nonisolated struct Picture: PaintedPicture, @unchecked Sendable {
        /// Never changes after it was made.
        let text: NSAttributedString
        let size: CGSize

        func paint() {
            text.draw(with: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 0), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    override func picture() -> (any PaintedPicture)? {
        guard text.length > 0 else { return nil }
        let fixed = NSMutableAttributedString(attributedString: text), whole = NSRange(location: 0, length: text.length)
        // A color of the system is another one in each appearance, and the background knows none.
        for key in [NSAttributedString.Key.foregroundColor, .underlineColor, .backgroundColor] {
            text.enumerateAttribute(key, in: whole) { color, range, _ in
                guard let color = color as? NSColor else { return }
                let shown = isDimmed && key == .foregroundColor ? NSColor.disabledControlTextColor : color
                fixed.addAttribute(key, value: NSColor(cgColor: shown.cgColor) ?? shown, range: range)
            }
        }
        return Picture(text: fixed, size: bounds.size)
    }

    override func isAccessibilityElement() -> Bool { false }
}

/// How something wrong is underlined, in a text box and in the list of Classic.
nonisolated struct SquiggleColors {
    let spelling, punctuation, ground: NSColor

    /// Red dots under a word, as everywhere on the Mac. Punctuation has an amber line on an amber ground, because a space and a
    /// comma alone leave too little to underline.
    func line(of mark: SubtitleSquiggle) -> [NSAttributedString.Key: Any] {
        guard !mark.isSpelling else {
            return [.underlineStyle: NSUnderlineStyle.thick.union(.patternDot).rawValue, .underlineColor: spelling]
        }
        return [.underlineStyle: NSUnderlineStyle.thick.rawValue, .underlineColor: punctuation, .backgroundColor: ground]
    }
}

/// Takes back the typing first, and then what the window did before, such as a correction from a menu.
private final class TypingUndoManager: UndoManager {
    weak var window: UndoManager?
    /// Runs after a step of the typing was taken back or done again.
    var changed: (() -> Void)?

    override var canUndo: Bool { super.canUndo || window?.canUndo == true }
    override var canRedo: Bool { super.canRedo || window?.canRedo == true }
    override func undo() { step(super.canUndo) { super.undo() } orElse: { window?.undo() } }
    override func redo() { step(super.canRedo) { super.redo() } orElse: { window?.redo() } }

    private func step(_ isTyping: Bool, _ typed: () -> Void, orElse other: () -> Void) {
        guard isTyping else { return other() }
        typed()
        changed?()
    }
}

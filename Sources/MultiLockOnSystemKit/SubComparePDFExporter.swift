import CoreGraphics
import CoreText
import Foundation

public struct SubComparePDFExportOptions: Sendable {
    public enum Mode: String, CaseIterable, Sendable { case full = "Full", condensed = "Condensed" }
    public enum Palette: String, CaseIterable, Sendable { case light = "Light", dark = "Dark" }
    public enum RowScope: String, CaseIterable, Sendable {
        case all = "All Rows", differencesOnly = "Differences Only", currentFilteredView = "Current Filtered View"
    }

    public var mode: Mode
    public var includeAITranslation: Bool
    public var includeRomaji: Bool
    public var includeAIJudge: Bool
    public var palette: Palette
    public var rowScope: RowScope
    public var ignorePunctuationAndCasingNoise: Bool

    public init(mode: Mode = .full, includeAITranslation: Bool = false, includeRomaji: Bool = false,
                includeAIJudge: Bool = false, palette: Palette = .light, rowScope: RowScope = .all,
                ignorePunctuationAndCasingNoise: Bool = false) {
        self.mode = mode
        self.includeAITranslation = includeAITranslation
        self.includeRomaji = includeRomaji
        self.includeAIJudge = includeAIJudge
        self.palette = palette
        self.rowScope = rowScope
        self.ignorePunctuationAndCasingNoise = ignorePunctuationAndCasingNoise
    }
}

/// A frozen comparison. No model, player, network, or font objects cross executors.
public struct SubComparePDFExporter: Sendable {
    let tracks: [SubCompareTrack]
    let rows: [SubCompareRow]
    let anchor: Int
    let verdicts: [UUID: WorkerConflictVerdict]
    let visibleIDs: Set<UUID>
    let excludedStyles: Set<String>

    public init(tracks: [SubCompareTrack], rows: [SubCompareRow], anchorSlot: Int,
                verdicts: [UUID: WorkerConflictVerdict] = [:], visibleIDs: Set<UUID> = [],
                excludedSignStyles: Set<String> = []) {
        self.tracks = tracks.sorted { $0.slotIndex < $1.slotIndex }
        self.rows = rows
        anchor = anchorSlot
        self.verdicts = verdicts
        self.visibleIDs = visibleIDs
        excludedStyles = excludedSignStyles
    }

    @concurrent
    public func export(to url: URL, options: SubComparePDFExportOptions) async throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "pdf",
              !tracks.contains(where: { $0.sourcePath == url.path }) else { throw CocoaError(.fileWriteInvalidFileName) }
        let data = try await render(options: options)
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
    }

    @concurrent
    public func render(options: SubComparePDFExportOptions) async throws -> Data {
        var sources = [UUID: [Int: Source]]()
        for track in tracks {
            try Task.checkCancellation()
            let results = try await SubtitleTimingAuditEngine.audit(
                cues: track.cues.map(TimingAuditCueInput.init), options: TimingAuditOptions(excludedSignStyles: excludedStyles)
            )
            var lookup = [Int: Source]()
            for (cue, audit) in zip(track.cues, results) {
                lookup[cue.index] = Source(cue: cue, sign: audit.status == .ignoredSign, group: audit.signGroupID)
            }
            sources[track.id] = lookup
        }

        var cards = [Card]()
        var counts = Counts()
        for var row in rows {
            try Task.checkCancellation()
            if options.rowScope == .currentFilteredView && !visibleIDs.contains(row.id) { continue }
            // Restored comparisons may still have coordinate strings in their cached cells.
            for (slot, cell) in row.cells where cell.cueIndices.contains(where: {
                sources[cell.trackID]?[$0]?.cue.isVectorDrawing == true
            }) {
                row.cells[slot]?.text = SubCompareCue.drawingSummary
            }
            SubCompareAligner.updateDiff(&row, anchorSlot: anchor, trackCount: tracks.count,
                                         ignorePunctuationAndCasingNoise: options.ignorePunctuationAndCasingNoise)
            if options.rowScope == .differencesOnly && row.status == .identical { continue }
            let source = row.cells.values.flatMap { cell in
                cell.cueIndices.compactMap { sources[cell.trackID]?[$0] }
            }
            let sign = source.contains(where: \.sign)
            let groups = Set(source.compactMap(\.group))
            let frames = Dictionary(grouping: source.compactMap(\.group), by: { $0 }).values.map(\.count).max() ?? 0
            let offset = sign ? nil : divergentOffset(row, sources: sources)
            counts.record(row.status, offset: offset)
            if let last = cards.last, last.end < Int.max, row.rowIndex == last.end + 1,
               !groups.isDisjoint(with: last.groups) {
                let i = cards.count - 1
                cards[i].end = row.rowIndex
                cards[i].frames += frames
                cards[i].groups = groups
                if row.status == .majorDiff { cards[i].major = true }
                if last.frames == 1 { counts.collapsed += 1 }
                continue
            }
            if frames > 1 { counts.collapsed += 1 }
            cards.append(Card(row: row, end: row.rowIndex, sign: sign, groups: groups, frames: frames,
                              major: row.status == .majorDiff, divergent: offset != nil))
        }
        guard !cards.isEmpty, !tracks.isEmpty else { throw ReportError.empty }
        let layout = Layout(snapshot: self, sources: sources, options: options)
        return try layout.draw(cards, counts: counts)
    }

    /// The largest signed disagreement of either endpoint, with the anchor first.
    /// A half-second end mismatch must still count when the starts agree exactly.
    private func divergentOffset(_ row: SubCompareRow, sources: [UUID: [Int: Source]]) -> Int? {
        let cells = row.cells.values.sorted { $0.slotIndex < $1.slotIndex }
        var largest = 0
        for (i, a) in cells.enumerated() {
            for b in cells.dropFirst(i + 1) {
                var differences = [SubtitleTime.clamp(b.startMs) - SubtitleTime.clamp(a.startMs),
                                   SubtitleTime.clamp(b.endMs) - SubtitleTime.clamp(a.endMs)]
                // A global shift or FPS correction may have hidden substantial source drift.
                if let ai = a.cueIndices.first, let bi = b.cueIndices.first,
                   let aStart = sources[a.trackID]?[ai]?.cue.startMs,
                   let bStart = sources[b.trackID]?[bi]?.cue.startMs {
                    differences.append(SubtitleTime.clamp(bStart) - SubtitleTime.clamp(aStart))
                }
                if let ai = a.cueIndices.last, let bi = b.cueIndices.last,
                   let aEnd = sources[a.trackID]?[ai]?.cue.endMs,
                   let bEnd = sources[b.trackID]?[bi]?.cue.endMs {
                    differences.append(SubtitleTime.clamp(bEnd) - SubtitleTime.clamp(aEnd))
                }
                for difference in differences {
                    if abs(difference) > abs(largest) { largest = b.slotIndex == anchor ? -difference : difference }
                }
            }
        }
        return abs(largest) >= 350 ? largest : nil
    }

    fileprivate enum ReportError: LocalizedError {
        case empty, render
        var errorDescription: String? {
            switch self {
            case .empty: "No rows match this export. Choose another row scope."
            case .render: "Couldn’t create the PDF. Try a smaller selection."
            }
        }
    }

    private struct Source {
        let cue: SubCompareCue
        let sign: Bool
        let group: UUID?
    }

    private struct Card {
        let row: SubCompareRow
        var end: Int
        let sign: Bool
        var groups: Set<UUID>
        var frames: Int
        var major: Bool
        let divergent: Bool
    }

    private struct Counts {
        var total = 0, exact = 0, minor = 0, major = 0, missing = 0, collapsed = 0
        var offsets: [Int] = []

        mutating func record(_ status: SubCompareRowStatus, offset: Int?) {
            total += 1
            switch status {
            case .identical: exact += 1
            case .minorDiff: minor += 1
            case .majorDiff: major += 1
            case .missingInTrack: missing += 1
            }
            if let offset { offsets.append(offset) }
        }

        var footnote: String? {
            let values = offsets.sorted()
            guard !values.isEmpty else { return nil }
            let middle = values.count / 2
            let median = (values[middle] + values[(values.count - 1) / 2]) / 2
            return "* Timing is significantly different on \(values.count) dialogue lines (≥350 ms before or after alignment). "
                + "Median signed offset of the largest start or end difference is \(median) ms. Signs are excluded."
        }
    }
}

extension SubComparePDFExporter {
    /// 18f: text as the report draws it, in the same two tiers as the Sub Compare cards.
    struct DiffRun: Equatable, Sendable {
        enum Tier: Sendable {
            /// The text matches, or it is a space between changed words.
            case plain
            /// The matching letters of a changed word, on a light tint.
            case shared
            /// The letters that differ, in bold red with a bar.
            case exact
        }

        var text: String
        var tier: Tier
    }

    static func runs(for segments: [SubCompareDiffSegment]) -> [DiffRun] {
        var runs: [DiffRun] = []
        func add(_ text: String, _ tier: DiffRun.Tier) {
            if runs.last?.tier == tier { runs[runs.count - 1].text += text } else { runs.append(DiffRun(text: text, tier: tier)) }
        }
        for segment in segments {
            var rest = segment.text[...]
            while let first = rest.first {
                let piece = rest.prefix { $0.isWhitespace == first.isWhitespace }
                let isPlain = segment.kind == .unchanged || (first.isWhitespace && segment.isExact != true)
                add(String(piece), isPlain ? .plain : segment.isExact == false ? .shared : .exact)
                rest = rest[piece.endIndex...]
            }
        }
        return runs
    }

    /// Positions use top-down distances. Core Text draws in the unflipped PDF coordinate space.
    struct Block {
        struct Mark {
            var rect: CGRect
            var tier: DiffRun.Tier
            var color: CGColor
        }

        /// The bar under the letters that differ, in page points. The tint ends above it.
        static let barHeight: CGFloat = 1.25

        var lines: [(line: CTLine, x: CGFloat, baseline: CGFloat)] = []
        var marks: [Mark] = []
        var height: CGFloat = 0

        mutating func append(_ text: NSAttributedString, x: CGFloat, top: CGFloat, width: CGFloat,
                             highlights: [(range: NSRange, tier: DiffRun.Tier, color: CGColor)] = []) throws -> CGFloat {
            guard text.length > 0 else { return top }
            let framesetter = CTFramesetterCreateWithAttributedString(text)
            let typesetter = CTFramesetterGetTypesetter(framesetter)
            var index = 0
            var y = top
            while index < text.length {
                try Task.checkCancellation()
                let count = CTTypesetterSuggestLineBreak(typesetter, index, Double(width))
                guard count > 0 else { throw ReportError.render }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: index, length: count))
                var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                let lineHeight = ceil(ascent + descent + max(leading, 2))
                lines.append((line, x, y + ascent + 1))
                for (range, tier, color) in highlights {
                    let part = NSIntersectionRange(range, NSRange(location: index, length: count))
                    guard part.length > 0 else { continue }
                    let a = CTLineGetOffsetForStringIndex(line, part.location, nil)
                    let b = CTLineGetOffsetForStringIndex(line, NSMaxRange(part), nil)
                    // Exactly as wide as its letters, so it never reaches a neighbor. A space that hangs over the edge has none.
                    let left = min(a, b), right = min(max(a, b), width)
                    guard right > left else { continue }
                    let bar = y + lineHeight - Self.barHeight
                    let rect = tier == .exact
                        ? CGRect(x: x + left, y: bar, width: right - left, height: Self.barHeight)
                        : CGRect(x: x + left, y: y, width: right - left, height: bar - y)
                    marks.append(Mark(rect: rect, tier: tier, color: color))
                }
                y += lineHeight
                index += count
            }
            height = max(height, y)
            return y
        }

        func draw(in context: CGContext, at top: CGFloat, scale: CGFloat = 1) {
            context.saveGState()
            context.translateBy(x: 0, y: top)
            context.scaleBy(x: scale, y: scale)
            for mark in marks {
                context.setFillColor(mark.color)
                let box = CGRect(x: mark.rect.minX, y: -mark.rect.maxY, width: mark.rect.width, height: mark.rect.height)
                let radius = mark.tier == .exact ? 0 : min(2, box.width / 2) // grid: ok PDF tint radius in page points
                context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)) // grid: ok PDF tint radius
                context.fillPath()
            }
            for item in lines {
                context.textPosition = CGPoint(x: item.x, y: -item.baseline)
                CTLineDraw(item.line, context)
            }
            context.restoreGState()
        }
    }
}

private extension SubComparePDFExporter {
    /// Device-independent report inks mirror DesignKit's semantic diff and confidence roles.
    struct Inks {
        let paper, card, text, muted, rule, green, red, tint, amber: CGColor
        init(dark: Bool) {
            func color(_ rgb: Int) -> CGColor {
                CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                        blue: CGFloat(rgb & 255) / 255, alpha: 1)
            }
            paper = color(dark ? 0x101116 : 0xFFFFFF)
            card = color(dark ? 0x1D2028 : 0xFAFBFC)
            text = color(dark ? 0xF5F6F8 : 0x171A21)
            muted = color(dark ? 0xBDC4D1 : 0x475569)
            rule = color(dark ? 0x414652 : 0xCBD5E1)
            green = color(dark ? 0x4ADE80 : 0x147036)
            red = color(dark ? 0xF87171 : 0xB91C1C)
            tint = red.copy(alpha: dark ? 0.24 : 0.14) ?? red
            amber = color(dark ? 0xFBBF24 : 0x995600)
        }
    }

    private struct Layout {
        let snapshot: SubComparePDFExporter
        let sources: [UUID: [Int: Source]]
        let options: SubComparePDFExportOptions
        let ink: Inks
        let page: CGRect
        let headings: [String]
        let regular: CTFont
        let boldFace: CTFont
        let margin: CGFloat = 24
        let gutter: CGFloat = 12
        let numberWidth: CGFloat = 48
        var full: Bool { options.mode == .full }
        var width: CGFloat { page.width - 2 * margin }
        var columnWidth: CGFloat { (width - numberWidth - gutter) / CGFloat(headings.count) }

        init(snapshot: SubComparePDFExporter, sources: [UUID: [Int: Source]], options: SubComparePDFExportOptions) {
            self.snapshot = snapshot
            self.sources = sources
            self.options = options
            func baseFont(_ name: String, japanese: String) -> CTFont {
                let cascade = [
                    CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute as String: japanese] as CFDictionary),
                    CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute as String: "Apple Symbols"] as CFDictionary)
                ]
                let descriptor = CTFontDescriptorCreateWithAttributes([
                    kCTFontNameAttribute as String: name,
                    kCTFontCascadeListAttribute as String: cascade
                ] as CFDictionary)
                return CTFontCreateWithFontDescriptor(descriptor, 10, nil)
            }
            regular = baseFont("Helvetica", japanese: "HiraginoSans-W3")
            boldFace = baseFont("Helvetica-Bold", japanese: "HiraginoSans-W6")
            ink = Inks(dark: options.palette == .dark)
            var titles = snapshot.tracks.map { "T\($0.slotIndex + 1) · \(String($0.label.prefix(48)))" }
            if options.includeAITranslation { titles.append("AI Translation") }
            if options.includeRomaji { titles.append("Romaji") }
            headings = titles
            page = titles.count > 2 || options.includeAITranslation || options.includeRomaji
                ? CGRect(x: 0, y: 0, width: 792, height: 612) : CGRect(x: 0, y: 0, width: 612, height: 792)
        }

        func text(_ value: String, _ size: CGFloat, _ color: CGColor, bold: Bool = false) -> NSAttributedString {
            let base = bold ? boldFace : regular
            let font = size == 10 ? base : CTFontCreateCopyWithAttributes(base, size, nil, nil)
            return NSAttributedString(string: value, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: color
            ])
        }

        func header(_ counts: Counts, first: Bool) throws -> Block {
            var block = Block()
            var y = try block.append(text("Sub Compare   /   \(options.mode.rawValue)", 15, ink.text, bold: true),
                                     x: 0, top: 0, width: width) + 8
            if first {
                let summary = "Total Lines \(counts.total)    Exact Matches \(counts.exact)    Minor Diffs \(counts.minor)    "
                    + "Major Diffs \(counts.major)    Missing \(counts.missing)\n"
                    + "Collapsed Signs \(counts.collapsed)    Significant Timing Divergences \(counts.offsets.count)"
                y = try block.append(text(summary, 10, ink.muted), x: 0, top: y, width: width) + 10
            }
            _ = try block.append(text("Line #", 9, ink.muted, bold: true), x: 6, top: y, width: numberWidth)
            for (i, title) in headings.enumerated() {
                _ = try block.append(text(title, 9, ink.text, bold: true), x: numberWidth + CGFloat(i) * columnWidth,
                                     top: y, width: columnWidth - gutter)
            }
            block.height += 8
            return block
        }

        func metadata(_ cell: SubCompareTrackCell) -> String {
            var fields: [String] = []
            for index in cell.cueIndices {
                guard let cue = sources[cell.trackID]?[index]?.cue, cue.isASSFormat else { continue }
                if let style = cue.styleName, !style.isEmpty { fields.append("Style: \(style)") }
                if let actor = cue.actorName, !actor.isEmpty { fields.append("Actor: \(actor)") }
                if let summary = ASSEffectDescriptor.describe(effectField: cue.effectField,
                                                               inlineTags: cue.inlineEffectTags).tooltipText {
                    fields.append("Effects: \(summary)")
                }
            }
            var seen = Set<String>()
            return fields.filter { seen.insert($0).inserted }.joined(separator: " · ")
        }

        func times(_ cell: SubCompareTrackCell, row: SubCompareRow) -> MarkedText {
            let anchor = row.cells[snapshot.anchor] ?? row.cells.values.min { $0.slotIndex < $1.slotIndex }
            let peers = row.cells.values.filter {
                $0.slotIndex != cell.slotIndex && (cell.slotIndex == anchor?.slotIndex || $0.slotIndex == anchor?.slotIndex)
            }
            let matches = peers.map { SubCompareTimestampMatch(cell: cell, baseline: $0) }
            func stamp(_ ms: Int) -> String { SRTExporter.formatTimestamp(ms).replacingOccurrences(of: ",", with: ".") }
            var line = MarkedText()
            func add(_ ms: Int, differsFrom others: [Int]) {
                if others.isEmpty {
                    line.append(text(stamp(ms), 8, matches.isEmpty ? ink.muted : ink.green))
                } else {
                    append(SubCompareWordDiff.compareTime(stamp(ms), to: others.map(stamp)), 8, ink.muted, to: &line)
                }
            }
            add(cell.startMs, differsFrom: matches.filter { !$0.startMatches }.map(\.baselineStartMs))
            line.append(text(" → ", 8, ink.muted))
            add(cell.endMs, differsFrom: matches.filter { !$0.endMatches }.map(\.baselineEndMs))
            return line
        }

        /// A line with the places of its highlights.
        struct MarkedText {
            var string = NSMutableAttributedString(string: "")
            var highlights: [(range: NSRange, tier: DiffRun.Tier, color: CGColor)] = []

            mutating func append(_ part: NSAttributedString, tier: DiffRun.Tier = .plain, color: CGColor? = nil) {
                if let color { highlights.append((NSRange(location: string.length, length: part.length), tier, color)) }
                string.append(part)
            }
        }

        func append(_ segments: [SubCompareDiffSegment], _ size: CGFloat, _ color: CGColor, to line: inout MarkedText) {
            for run in SubComparePDFExporter.runs(for: segments) {
                switch run.tier {
                case .plain: line.append(text(run.text, size, color))
                case .shared: line.append(text(run.text, size, color), tier: .shared, color: ink.tint)
                case .exact: line.append(text(run.text, size, ink.red, bold: true), tier: .exact, color: ink.red)
                }
            }
        }

        func block(for card: Card) throws -> Block {
            let row = card.row
            let pad: CGFloat = full ? 8 : 4
            var block = Block()
            var top = pad
            let marker = !full && card.divergent ? "*" : ""
            if card.frames > 1 {
                let title = "Lines \(row.rowIndex)–\(card.end) · [Sign · \(card.frames) frames]"
                top = try block.append(text(title, 10, ink.muted, bold: true), x: 6, top: top, width: width - gutter) + 3
            } else {
                let number = "\(row.rowIndex)\(marker)" + (card.sign ? "\n[Sign]" : "")
                _ = try block.append(text(number, 9, ink.muted, bold: true), x: 6, top: top, width: numberWidth - 8)
            }
            let maxWidth = columnWidth - gutter
            for (i, track) in snapshot.tracks.enumerated() {
                let x = numberWidth + CGFloat(i) * columnWidth
                guard let cell = row.cells[track.slotIndex] else {
                    _ = try block.append(text("—", 10, ink.muted), x: x, top: top, width: maxWidth)
                    continue
                }
                var words = MarkedText()
                append(cell.wordDiff ?? [.init(kind: .unchanged, text: cell.text)], full ? 11 : 10, ink.text, to: &words)
                var y = try block.append(words.string, x: x, top: top, width: maxWidth, highlights: words.highlights)
                if full && card.frames < 2 {
                    let details = metadata(cell)
                    if !details.isEmpty {
                        y = try block.append(text(details, 9, ink.muted), x: x, top: y + 4, width: maxWidth)
                    }
                    let times = times(cell, row: row)
                    _ = try block.append(times.string, x: x, top: y + 4, width: maxWidth, highlights: times.highlights)
                }
            }
            var references = [String]()
            if options.includeAITranslation { references.append(row.aiTranslation) }
            if options.includeRomaji { references.append(row.romaji) }
            for (i, reference) in references.enumerated() {
                let x = numberWidth + CGFloat(snapshot.tracks.count + i) * columnWidth
                _ = try block.append(text(reference, 10, ink.text), x: x, top: top, width: maxWidth)
            }
            if full && options.includeAIJudge, let verdict = snapshot.verdicts[row.id], card.frames < 2 {
                let reason = "AI Judge · Track \(verdict.recommendedTrack) · \(verdict.rationale)"
                let y = block.height + 5
                _ = try block.append(text(reason, 9, ink.muted), x: numberWidth, top: y, width: width - numberWidth - gutter)
            }
            block.height += pad
            return block
        }

        func border(for card: Card) -> CGColor {
            guard full else { return ink.rule }
            let verdict = options.includeAIJudge ? snapshot.verdicts[card.row.id] : nil
            switch card.row.textConfidence(verdict: verdict) {
            case .high: return ink.green
            case .medium: return ink.amber
            case .low: return ink.red
            case nil: return ink.rule
            }
        }

        /// Two passes retain only page breaks, never an episode's worth of CTLine objects.
        func draw(_ cards: [Card], counts: Counts) throws -> Data {
            let first = try header(counts, first: true)
            let repeated = try header(counts, first: false)
            var footnote = Block()
            if let note = counts.footnote {
                _ = try footnote.append(text(note, 10, ink.muted), x: 0, top: 8, width: width)
            }
            let gap: CGFloat = full ? 7 : 3
            let bottom = page.height - margin - 20
            let available = bottom - margin - repeated.height
            guard available > 0 else { throw ReportError.render }
            var starts = [0]
            var y = margin + first.height
            for (i, card) in cards.enumerated() {
                try Task.checkCancellation()
                let height = try autoreleasepool { try block(for: card).height }
                if y + height > bottom {
                    starts.append(i)
                    y = margin + repeated.height
                }
                y += min(available, height) + gap
            }
            if footnote.height > 0 && y + footnote.height > bottom { starts.append(cards.count) }
            let output = NSMutableData()
            var bounds = page
            guard let consumer = CGDataConsumer(data: output as CFMutableData),
                  let pdf = CGContext(consumer: consumer, mediaBox: &bounds, nil) else { throw ReportError.render }
            var outline = [[String: Any]]()
            var destinations = Set<String>()
            for (p, start) in starts.enumerated() {
                try Task.checkCancellation()
                pdf.beginPDFPage(nil)
                pdf.textMatrix = .identity
                pdf.setFillColor(ink.paper)
                pdf.fill(page)
                func destination(_ name: String, at top: CGFloat) {
                    guard destinations.insert(name).inserted else { return }
                    pdf.addDestination(name as CFString, at: CGPoint(x: margin, y: page.height - top))
                    // Quartz outlines accept a one-based page number and a destination rectangle.
                    let rect = CGRect(x: 0, y: 0, width: page.width, height: page.height - top)
                    outline.append([kCGPDFOutlineTitle as String: name, kCGPDFOutlineDestination as String: p + 1,
                                    kCGPDFOutlineDestinationRect as String: rect.dictionaryRepresentation])
                }
                if p == 0 { destination("Summary", at: 0) }
                pdf.saveGState()
                pdf.translateBy(x: margin, y: 0)
                let heading = p == 0 ? first : repeated
                heading.draw(in: pdf, at: page.height - margin)
                y = margin + heading.height
                let end = p + 1 < starts.count ? starts[p + 1] : cards.count
                for card in cards[start..<end] {
                    try Task.checkCancellation()
                    if card.major { destination("Major Diffs", at: y) }
                    if card.sign { destination("Signs", at: y) }
                    try autoreleasepool {
                        let content = try block(for: card)
                        let scale = min(1, available / max(1, content.height))
                        let height = content.height * scale
                        let box = CGRect(x: 0, y: page.height - y - height, width: width, height: height)
                        pdf.setFillColor(ink.card)
                        pdf.fill(box)
                        pdf.setStrokeColor(border(for: card))
                        pdf.stroke(box, width: full ? 0.8 : 0.3)
                        content.draw(in: pdf, at: page.height - y, scale: scale)
                        y += height + gap
                    }
                }
                if p == starts.count - 1 && footnote.height > 0 {
                    destination("Timing Divergence Footnote", at: y)
                    footnote.draw(in: pdf, at: page.height - y)
                }
                let footer = text("Page \(p + 1) of \(starts.count)", 9, ink.muted)
                pdf.textPosition = CGPoint(x: 0, y: margin)
                CTLineDraw(CTLineCreateWithAttributedString(footer), pdf)
                pdf.restoreGState()
                pdf.endPDFPage()
            }
            CGPDFContextSetOutline(pdf, [kCGPDFOutlineChildren as String: outline] as CFDictionary)
            pdf.closePDF()
            return output as Data
        }
    }
}

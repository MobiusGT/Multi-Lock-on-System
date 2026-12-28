import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20o The rows of Sub Compare

/// One row of the comparison. The object stays when the row changes, so only the card that shows it is drawn again.
@Observable
final class SubCompareLine: ReusedLine {
    @ObservationIgnored let uid: UUID
    fileprivate(set) var row: SubCompareRow

    init(_ row: SubCompareRow) { (uid, self.row) = (row.id, row) }
}

/// What the cards of Sub Compare share. The page changes it, and every card reads only the part it shows.
///
/// A card has about 25 buttons and three texts, and SwiftUI needs up to 50 ms to build one. A `LazyVStack` builds each card again
/// whenever it comes into sight. `ReusedRowList` lets a card go on to another row instead.
@Observable
final class SubCompareList {
    private(set) var lines: [SubCompareLine] = []
    var isNarrow = false
    var showsAIAssist = false
    /// Rows with nearly the same text as a neighbor.
    var repeated: Set<UUID> = []
    /// The row whose Master text is being typed.
    var focusedRowID: UUID?
    /// The row to bring into view, once.
    var reveal: CueReveal?

    func show(_ rows: [SubCompareRow]) {
        let known = Dictionary(lines.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        let next = rows.map { row in
            guard let line = known[row.id] else { return SubCompareLine(row) }
            if line.row != row { line.row = row }
            return line
        }
        if !next.elementsEqual(lines, by: ===) { lines = next }
    }

    var ids: [UUID] { lines.map(\.uid) }
}

struct SubCompareRowList: View {
    @Environment(AppModel.self) private var model
    let list: SubCompareList

    var body: some View {
        ReusedRowList(
            lines: list.lines, spacing: Space.md, estimatedHeight: LayoutMetric.compareCardHeight, probe: "sub-compare-rows", reveal: list.reveal,
            didReveal: { [list] in if list.reveal == $0 { list.reveal = nil } }, slidesToLines: true,
            shape: { [model] in Self.shape(of: $0.row, model) }
        ) {
            EmptyView()
        } row: { [model, list] line in
            WholeHeight { CardRow(line: line, list: list) }.environment(model)
        }
    }

    private static func shape(of row: SubCompareRow, _ model: AppModel) -> RowShape {
        var shape = RowShape()
        if model.subCompareShowOriginalCC && !row.originalCC.isEmpty || model.subCompareShowRomaji && !row.romaji.isEmpty
            || model.subCompareShowAITranslation && !row.aiTranslation.isEmpty { shape.insert(.transcripts) }
        if row.timingWarning != nil { shape.insert(.warning) }
        if row.masterText.contains("\n") { shape.insert(.twoLines) }
        return shape
    }

    private struct CardRow: View {
        @Environment(AppModel.self) private var model
        @Environment(\.undoManager) private var undoManager
        let line: SubCompareLine
        let list: SubCompareList
        @FocusState private var isFocused: Bool
        /// The row that the typing began in. When it ends, the card can show another one.
        @State private var focusedID: UUID?

        var body: some View {
            let row = line.row, picked = model.lineSelection.ids, isPicked = picked.contains(row.id)
            SubCompareRowCard(
                row: row,
                focus: $isFocused,
                signReason: model.reviewSourceInfo(for: row).sign,
                tracks: model.subCompareTracks,
                verdict: model.subCompareVerdicts[row.id],
                showAIAssist: list.showsAIAssist,
                isSelected: model.subCompareSelectedRowID == row.id || isPicked,
                isNearDuplicate: list.repeated.contains(row.id),
                combineCount: isPicked ? picked.count : 1,
                combineIssue: isPicked ? model.subCompareCombineIssue : nil,
                isNarrow: list.isNarrow,
                showOriginalCC: model.subCompareShowOriginalCC,
                showRomaji: model.subCompareShowRomaji,
                showAITranslation: model.subCompareShowAITranslation,
                suggestions: model.subComparePolishSuggestions[row.id] ?? [],
                isPolishing: model.subComparePolishingRowID == row.id,
                undoManager: undoManager,
                onSelect: { [model, list, id = row.id] in model.clickSubCompareRow(id, in: list.ids) },
                onRequestSplit: { [model] in model.openSplit($0) }
            )
            .onChange(of: isFocused) { _, isFocused in
                if isFocused {
                    (focusedID, list.focusedRowID) = (line.uid, line.uid)
                } else if list.focusedRowID == focusedID {
                    list.focusedRowID = nil
                }
            }
            .onChange(of: list.focusedRowID == line.uid, initial: true) { _, isWanted in
                if isWanted, !isFocused { isFocused = true }
            }
        }
    }
}

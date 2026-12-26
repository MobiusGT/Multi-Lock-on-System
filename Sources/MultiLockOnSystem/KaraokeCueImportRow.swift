import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20n-QA2 Import from OP/ED Karaoke Cues

/// The opening and ending that the episode has already. While there are no lyrics it stands out, and afterward it is one quiet row.
struct KaraokeCueImportRow: View {
    static let title = "Import from OP/ED Karaoke Cues"

    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var shelf = model.karaokeCues
        if let block = shelf.chosen {
            let isOffered = model.karaokeLyricsText.allSatisfy(\.isWhitespace), shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
            VStack(alignment: .leading, spacing: Space.xs) {
                if isOffered {
                    Label("This Episode Has Its Lyrics Already", systemImage: "music.note.list")
                        .font(.callout.weight(.medium))
                }
                WrappingRow(spacing: Space.sm) {
                    if shelf.blocks.count > 1 {
                        AdaptiveOptionPicker(
                            "Song", options: shelf.blocks.map(\.id), selection: Binding(get: { block.id }, set: { shelf.chosenID = $0 }), help: "The song to import"
                        ) { id in shelf.blocks.first { $0.id == id }?.title ?? "" }
                        .fixedSize()
                    } else {
                        Text(block.title)
                            .font(.callout.weight(.medium))
                    }
                    Text(facts(of: block))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    StatusBadge(title: block.lane.title, symbol: block.lane == .primary ? "exclamationmark.triangle" : "character.textbox", tone: block.lane == .primary ? .warning : .ready)
                        .help(explanation(of: block))
                    Button(Self.title, systemImage: "square.and.arrow.down") { model.importKaraokeCues(block, undoManager: undoManager) }
                        .controlSize(.small)
                        .fixedSize()
                        .buttonStyle(.bordered)
                        .tint(isOffered ? Palette.accent : nil)
                        .disabled(model.karaokeIsAligning)
                        .help("Put the lines of \(block.title) into the lyrics, with their translation and their time as the song span. ⌘Z brings back what was there")
                }
            }
            .padding(isOffered ? Space.md : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOffered ? Palette.accentSoft : .clear, in: shape)
            .overlay { if isOffered { shape.strokeBorder(Surface.hairline) } }
            .accessibilityElement(children: .contain)
        }
    }

    private func facts(of block: KaraokeCueBlock) -> String {
        let times = "\(ChapterMetadataEngine.formatTimestampMs(block.startMs)) → \(ChapterMetadataEngine.formatTimestampMs(block.endMs))"
        let lines = "\(block.rows.count) \(block.rows.count == 1 ? "line" : "lines")"
        return ([times, lines] + (block.translatedCount > 0 ? ["\(block.translatedCount) translated"] : [])).joined(separator: " · ")
    }

    private func explanation(of block: KaraokeCueBlock) -> String {
        switch block.lane {
        case .japanese: "The lyrics are Japanese, which splits into syllables best"
        case .romaji: "No Japanese was found for this song, so the lyrics are its Romaji"
        case .primary: "No Japanese or Romaji was found for this song, so the lyrics are its subtitle text"
        }
    }
}

/// Looks for the songs again when the lines of the episode change.
struct KaraokeCueReader: ViewModifier {
    @Environment(AppModel.self) private var model

    private struct Source: Equatable {
        let episode: UUID?
        let revision: Int
    }

    func body(content: Content) -> some View {
        content.task(id: Source(episode: model.karaokeJobUID, revision: Int(truncatingIfNeeded: model.exportRevision))) {
            if !model.karaokeCues.blocks.isEmpty { do { try await Task.sleep(for: .milliseconds(400)) } catch { return } }
            await model.readKaraokeCues()
        }
    }
}

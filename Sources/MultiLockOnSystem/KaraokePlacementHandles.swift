import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19j Where a song is on the video

/// Moves a Song Block on the video of the Karaoke page. While the pointer is down only the frame around the lyrics moves. The song
/// follows when it is let go, as one undo step.
struct KaraokePlacementHandles: View {
    @Environment(AppModel.self) private var model
    /// Of the video in the view.
    let picture: CGRect

    var body: some View {
        let episode = model.karaokeSongEpisode
        if let id = model.subReviewTools.songs.placing, let song = model.karaokeSong(id, of: episode), !picture.isEmpty {
            KaraokePlacementFrame(
                song: song, episode: episode, picture: picture, lock: AppModel.placementLock(of: song, model.subReviewTools.songs.locks), hasRows: song.hasRows,
                isBusy: model.subReviewTools.songs.working != nil
            )
        }
    }
}

private struct KaraokePlacementFrame: View {
    private struct Request: Equatable {
        let song: UUID
        let revision: Int
    }

    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: ImportedKaraokeBlock
    let episode: UUID
    let picture: CGRect
    /// Why it stays where it is.
    let lock: String?
    let hasRows: Bool
    let isBusy: Bool
    /// Around the lyrics, in parts of the picture. Measuring them takes a moment.
    @State private var box: CGRect?
    /// 19j: only these change while something is dragged, so nothing but this frame is drawn again.
    @GestureState private var offset = CGSize.zero
    @GestureState private var spacing: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let box {
                let frame = CGRect(
                    x: picture.minX + box.minX * picture.width, y: picture.minY + box.minY * picture.height, width: max(Space.section, box.width * picture.width),
                    height: max(Space.lg, box.height * picture.height)
                )
                if offset != .zero { guides(frame.offsetBy(dx: offset.width, dy: offset.height)) }
                block(frame)
                    .gesture(move, isEnabled: lock == nil && !isBusy)
                if hasRows, lock == nil { rowHandle(frame).gesture(stretch, isEnabled: !isBusy) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        .task(id: Request(song: song.id, revision: model.subReviewTools.songs.revision)) {
            let song = song
            let found = await BackgroundIO.run { song.lyricBox(song.startMs...max(song.startMs, song.endMs)) }
            if !Task.isCancelled { box = found }
        }
    }

    private static let space = "karaoke-placement"

    // MARK: The song

    private func block(_ frame: CGRect) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        return shape
            .fill(Palette.accent.opacity(0.12))
            .overlay { shape.strokeBorder(lock == nil ? Palette.accent : Surface.warning, style: StrokeStyle(lineWidth: 1, dash: lock == nil ? [] : [4, 4])) }
            .overlay(alignment: .top) {
                Image(systemName: lock == nil ? "arrow.up.and.down.and.arrow.left.and.right" : "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KitInk.scrimText)
                    .padding(Space.xs)
                    .background(lock == nil ? Palette.accent : Surface.warning, in: Circle())
                    .alignmentGuide(.top) { $0[VerticalAlignment.center] }
            }
            .frame(width: frame.width, height: frame.height)
            .contentShape(shape)
            .pointerStyle(lock == nil ? .grabIdle : nil)
            .offset(x: frame.minX + offset.width, y: frame.minY + offset.height) // grid: ok a frame on the video that follows the pointer
            .accessibilityElement()
            .accessibilityLabel("Place of \(song.name)")
            .accessibilityValue(lock ?? "\(Int(placement.x)) across, \(Int(placement.y)) down")
            .accessibilityHint("Use the fields under Place on Video in the Song Block to move it with the keyboard")
            .help(lock ?? "Drag to move \(song.name) in the picture (undo with ⌘Z)")
    }

    /// Lines through the middle of the picture, while the song is near it.
    private func guides(_ frame: CGRect) -> some View {
        Path { path in
            if abs(frame.midX - picture.midX) < Space.xs {
                path.move(to: CGPoint(x: picture.midX, y: picture.minY))
                path.addLine(to: CGPoint(x: picture.midX, y: picture.maxY))
            }
            if abs(frame.midY - picture.midY) < Space.xs {
                path.move(to: CGPoint(x: picture.minX, y: picture.midY))
                path.addLine(to: CGPoint(x: picture.maxX, y: picture.midY))
            }
        }
        .stroke(Palette.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        .allowsHitTesting(false)
    }

    private var placement: KaraokeBlockPlacement { song.placement ?? .none }
    /// Pixels of the script for each point of the view.
    private var scale: CGSize { CGSize(width: CGFloat(song.playResX) / max(1, picture.width), height: CGFloat(song.playResY) / max(1, picture.height)) }

    private var move: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .updating($offset) { value, offset, _ in offset = snapped(value.translation) }
            .onEnded { value in
                let moved = snapped(value.translation)
                guard model.placeKaraokeSong(
                    song.id, of: episode, at: .init(x: placement.x + moved.width * scale.width, y: placement.y + moved.height * scale.height, laneSpacing: placement.laneSpacing), undoManager: undoManager
                ) else { return }
                // It stays under the pointer until it is measured again.
                box = box?.offsetBy(dx: moved.width / max(1, picture.width), dy: moved.height / max(1, picture.height))
            }
    }

    /// Stays on the middle of the picture for a few points.
    private func snapped(_ translation: CGSize) -> CGSize {
        guard let box else { return translation }
        let middle = CGPoint(x: (0.5 - box.midX) * picture.width, y: (0.5 - box.midY) * picture.height)
        return CGSize(width: abs(translation.width - middle.x) < Space.xs ? middle.x : translation.width, height: abs(translation.height - middle.y) < Space.xs ? middle.y : translation.height)
    }

    // MARK: Its rows

    /// Above a song at the bottom and below one at the top, where its other row is.
    private var grows: CGFloat { (box?.midY ?? 1) > 0.5 ? -1 : 1 }

    private func rowHandle(_ frame: CGRect) -> some View {
        let y = (grows < 0 ? frame.minY - Space.xxl : frame.maxY + Space.sm) + spacing
        return Capsule()
            .fill(Palette.accent)
            .overlay {
                Image(systemName: "arrow.up.and.line.horizontal.and.arrow.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KitInk.scrimText)
            }
            .frame(width: Space.section + Space.lg, height: Space.lg)
            .contentShape(Capsule())
            .pointerStyle(.rowResize)
            .offset(x: frame.midX - (Space.section + Space.lg) / 2, y: min(max(y + offset.height, picture.minY), picture.maxY - Space.lg)) // grid: ok a handle on the video that follows the pointer
            .accessibilityElement()
            .accessibilityLabel("Space between the rows of \(song.name)")
            .accessibilityValue("\(Int(placement.laneSpacing)) more than usual")
            .help("Drag to change the space between the rows. The song is drawn again (undo with ⌘Z)")
    }

    private var stretch: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .updating($spacing) { value, spacing, _ in spacing = value.translation.height }
            .onEnded { value in
                model.placeKaraokeSong(
                    song.id, of: episode, at: .init(x: placement.x, y: placement.y, laneSpacing: placement.laneSpacing + value.translation.height * grows * scale.height), undoManager: undoManager
                )
            }
    }
}

// MARK: - The same in numbers

/// Switches the handles on the video on, and has the place of a song in numbers.
struct KaraokeSongPlace: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: ImportedKaraokeBlock
    let episode: UUID

    var body: some View {
        let shelf = model.subReviewTools.songs, place = song.placement ?? .none
        let lock = AppModel.placementLock(of: song, shelf.locks)
        WrappingRow(spacing: Space.md) {
            Toggle("Place on Video", systemImage: "arrow.up.and.down.and.arrow.left.and.right", isOn: Binding(get: { shelf.placing == song.id }, set: { shelf.placing = $0 ? song.id : nil }))
                .toggleStyle(.button)
                .help("Show a frame around the lyrics on the preview, and drag it to move the whole song")
            Group {
                number("Across", place.x, help: "How far to the right of its usual place the song is, in pixels of the script") { .init(x: $0, y: place.y, laneSpacing: place.laneSpacing) }
                number("Down", place.y, help: "How far below its usual place the song is, in pixels of the script") { .init(x: place.x, y: $0, laneSpacing: place.laneSpacing) }
                if song.hasRows {
                    number("Row Space", place.laneSpacing, help: "How much more space than usual is between two rows. The song is drawn again") { .init(x: place.x, y: place.y, laneSpacing: $0) }
                }
                Button("Usual Place") { model.placeKaraokeSong(song.id, of: episode, at: .none, undoManager: undoManager) }
                    .disabled(place == .none)
                    .help("Put the song back where its styles have it (undo with ⌘Z)")
            }
            .disabled(lock != nil)
            if let lock { KaraokeSongNote(lock) }
        }
        .controlSize(.small)
    }

    private func number(_ title: String, _ value: Double, help: String, _ make: @escaping (Double) -> KaraokeBlockPlacement) -> some View {
        HStack(spacing: Space.xs) {
            Text(title)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            KaraokeDraftField(title: title, text: String(Int(value)), help: "\(help) (undo with ⌘Z)") { text in
                guard let number = Double(text.trimmingCharacters(in: .whitespaces)) else { return }
                model.placeKaraokeSong(song.id, of: episode, at: make(number), undoManager: undoManager)
            }
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: LayoutMetric.classicTimeFieldWidth)
        }
    }
}

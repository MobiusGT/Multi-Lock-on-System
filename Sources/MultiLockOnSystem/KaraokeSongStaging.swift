import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19i The choreography of a song

extension KaraokeLineChoreography {
    /// A line of the chorus takes its turn, its row and its translation with the song, and only comes and goes in its own way.
    func following(_ song: Self) -> Self {
        var copy = self
        (copy.staging, copy.collisionMode, copy.mirrorsExit, copy.pairedSync) = (song.staging, song.collisionMode, song.mirrorsExit, song.pairedSync)
        // 19n: Romaji and Japanese have one pair of colors in all of the song.
        copy.pairedFX = song.pairedFX
        return copy
    }

    /// How a chorus starts out: louder than a verse.
    static let usualChorus = Self(entrance: .usual(.zoomOutSlam, isExit: false), exit: .usual(.shatterScatterOut, isExit: true))
}

extension ImportedKaraokeBlock {
    /// What its chorus lines do. All of them are changed together.
    var chorusChoreography: KaraokeLineChoreography? { lines.lazy.compactMap { lineChoreographyOverrides[$0.id] }.first }
}

/// How every line of a song comes and goes, and its chorus on its own. The song is drawn again with **Apply to Song**.
struct KaraokeSongStaging: View {
    private enum Part: Hashable { case song, chorus }

    /// What was tried out, and what the song had then. Another change of the song starts over.
    private struct Draft: Equatable {
        let song: KaraokeLineChoreography?
        let chorus: KaraokeLineChoreography?
        var choices: [Part: KaraokeAnimationChoice]

        init(_ block: ImportedKaraokeBlock, chorus: KaraokeLineChoreography) {
            (song, self.chorus) = (block.choreography, block.chorusChoreography)
            choices = [
                .song: .init(animation: .init(choreography: block.choreography ?? KaraokeLineChoreography(entrance: .usual(.slide, isExit: false)))),
                .chorus: .init(animation: .init(choreography: block.chorusChoreography ?? chorus)),
            ]
        }

        func fits(_ block: ImportedKaraokeBlock) -> Bool { song == block.choreography && chorus == block.chorusChoreography }
        func choreography(_ part: Part) -> KaraokeLineChoreography? { choices[part]?.animation.choreography }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: ImportedKaraokeBlock
    let episode: UUID
    @State private var isOpen = false
    @State private var part = Part.song
    @State private var draft: Draft?
    // 19n
    @State private var showsTransitions = false
    @State private var showsPairs = false

    var body: some View {
        let used = [.choreography, .transition, .paired].flatMap { (slot: KaraokeAnimationEffects.Slot) in slot.used(in: KaraokeAnimation(choreography: song.choreography)) }.joined(separator: ", ")
        FullRowDisclosure(
            "Choreography", collapsedTitle: "Choreography · \(used.isEmpty ? "None" : used)", help: "How every line of the song comes in and goes out", isExpanded: $isOpen
        ) {
            let draft = current, count = song.lineChoreographyOverrides.count
            KaraokeSongNote("With a choreography, the app draws the lines itself, in the styles of the song. The rows of the template wait, and come back when you remove it.")
            Picker("Lines", selection: $part) {
                Text("Song").tag(Part.song)
                Text("Chorus (\(count))").tag(Part.chorus)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("The chorus has a choreography of its own. Click the star of a lyric to make it a chorus line")
            KaraokeChoreographyEditor(steps: steps(of: part), isChorus: part == .chorus)
            slot(.transition, KaraokeTransitionEditor.title, KaraokeTransitionEditor.help, isOpen: $showsTransitions) { KaraokeTransitionEditor(steps: steps(of: part), isInSong: true) }
            // A song with one text has nothing that could go against it.
            if part == .song, song.hasPairedTracks {
                slot(.paired, KaraokePairedTrackEditor.title, KaraokePairedTrackEditor.help, isOpen: $showsPairs) { KaraokePairedTrackEditor(steps: steps(of: part), isInSong: true) }
            }
            WrappingRow(spacing: Space.sm) {
                Button("Apply to Song", systemImage: "wand.and.stars") { apply(draft) }
                    .disabled(model.subReviewTools.songs.working != nil || draft.choreography(.song) == nil || !hasChanges(draft))
                    .help("Draw every line of \(song.name) with this choreography, in one step (undo with ⌘Z)")
                if song.choreography != nil {
                    Button(song.templates.isEmpty ? "Remove Choreography" : "Use Template Again", systemImage: "arrow.uturn.backward") {
                        model.removeSongChoreography(song.id, of: episode, undoManager: undoManager)
                    }
                    .disabled(model.subReviewTools.songs.working != nil)
                    .help("Take the choreography away. The rows from before come back (undo with ⌘Z)")
                }
            }
            .controlSize(.small)
        }
        // A step back changes the song, and the editor shows what it has then.
        .onChange(of: song.choreography) { if let draft, !draft.fits(song) { self.draft = nil } }
        .onChange(of: song.chorusChoreography) { if let draft, !draft.fits(song) { self.draft = nil } }
    }

    /// 19n: closed, it says what is chosen in it.
    private func slot(_ slot: KaraokeAnimationEffects.Slot, _ title: String, _ help: String, isOpen: Binding<Bool>, @ViewBuilder content: () -> some View) -> some View {
        let used = slot.used(in: current.choices[part]?.animation ?? .none)
        return FullRowDisclosure(title, collapsedTitle: "\(title) · \(used.isEmpty ? "None" : used.joined(separator: ", "))", help: help, isExpanded: isOpen) {
            VStack(alignment: .leading, spacing: Space.sm, content: content)
        }
    }

    private var current: Draft { draft ?? Draft(song, chorus: model.subReviewTools.songs.chorus) }

    private func hasChanges(_ draft: Draft) -> Bool {
        draft.choreography(.song) != song.choreography || song.chorusChoreography.map { $0 != draft.choreography(.chorus)?.following(draft.choreography(.song) ?? $0) } == true
    }

    private func apply(_ draft: Draft) {
        guard let choreography = draft.choreography(.song) else { return }
        model.setSongChoreography(choreography, chorus: draft.choreography(.chorus), for: song.id, of: episode, undoManager: undoManager)
    }

    /// Nothing reaches the song before **Apply to Song**, so there is no step to take back here.
    private func steps(of part: Part) -> KaraokeChoiceSteps {
        KaraokeChoiceSteps(choice: Binding(get: { current.choices[part] ?? .init() }, set: { choice in
            var draft = current
            draft.choices[part] = choice
            self.draft = draft
            // The star of a lyric gives it what the editor shows.
            if part == .chorus, let chorus = choice.animation.choreography { model.subReviewTools.songs.chorus = chorus }
        }), settle: { _ in })
    }
}

/// Makes a lyric a line of the chorus, in one click.
struct KaraokeChorusToggle: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: UUID
    let episode: UUID
    let line: ImportedKaraokeLine
    let isLocked: Bool

    var body: some View {
        // A song of its template has no chorus, and neither has a line without syllables.
        if let block = model.karaokeSong(song, of: episode), block.choreography != nil, line.isTimed {
            let shelf = model.subReviewTools.songs
            let isChorus = block.lineChoreographyOverrides[line.id] != nil
            Toggle("Chorus Line", systemImage: isChorus ? "star.fill" : "star", isOn: Binding(get: { isChorus }, set: { isOn in
                model.setChorus(isOn ? block.chorusChoreography ?? shelf.chorus : nil, line: line.id, in: song, of: episode, undoManager: undoManager)
            }))
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .disabled(isLocked || shelf.working != nil)
            .help(isLocked ? "The text of this line is locked in Sub Review" : "Give this line the choreography of the chorus, or the one of the song again (undo with ⌘Z)")
        }
    }
}

import Foundation
import MultiLockOnSystemKit
import SwiftUI

/// The active track is edited in the existing workspace fields. Snapshot it before switching or saving.
struct KaraokeTrackList: Equatable {
    var tracks: [KaraokeSongTrack]
    var selection: UUID

    init(_ state: ZGMFXKaraokeState? = nil) {
        var seen = Set<UUID>()
        var songs = state?.tracks ?? []
        for i in songs.indices where !seen.insert(songs[i].id).inserted { songs[i].id = UUID() }
        if songs.isEmpty { songs = [.init()] }
        tracks = songs
        selection = songs.first { $0.id == state?.activeTrackID }?.id ?? songs[0].id
    }

    var activeIndex: Int { tracks.firstIndex { $0.id == selection } ?? 0 }
    var active: KaraokeSongTrack {
        get { tracks[activeIndex] }
        set { tracks[activeIndex] = newValue }
    }

    var isDefault: Bool { tracks.count == 1 && active.kind == .opening && active.label == "OP 1" }

    mutating func add(_ kind: KaraokeSongTrackKind, copying original: KaraokeSongTrack? = nil) {
        var song = original ?? KaraokeSongTrack(kind: kind)
        if original != nil { song.id = UUID() }
        var number = 1
        while tracks.contains(where: { $0.label == "\(kind.abbreviation) \(number)" }) { number += 1 }
        song.label = "\(kind.abbreviation) \(number)"
        tracks.append(song)
        selection = song.id
    }
}

extension AppModel {
    func karaokeTrackSnapshot() -> KaraokeTrackList {
        var list = karaokeCues.trackList
        let item = list.active
        list.active = KaraokeSongTrack(
            id: item.id, kind: item.kind, label: item.label, rawLyrics: karaokeLyricsText, rawTranslation: karaokeTranslationText,
            requestedCutMode: karaokeCutMode, songStartMs: karaokeSongStartMs, songEndMs: karaokeSongEndMs,
            renderConfig: karaokeRenderConfig, document: karaokeDocument, beatGrid: karaokeBeatGrid, cueLinks: currentKaraokeCueLinks()
        )
        return list
    }

    func selectKaraokeTrack(_ id: UUID) {
        var list = karaokeTrackSnapshot()
        guard id != list.selection, list.tracks.contains(where: { $0.id == id }) else { return }
        list.selection = id
        installKaraokeTracks(list, action: "", undoManager: nil)
    }

    func addKaraokeTrack(_ kind: KaraokeSongTrackKind, undoManager: UndoManager?) {
        var list = karaokeTrackSnapshot()
        list.add(kind)
        if let chapter = karaokeSongChapterPresets.first(where: {
            kind == .opening && $0.kind == .opening || kind == .ending && $0.kind == .ending
        }) {
            list.active.songStartMs = chapter.startMs
            list.active.songEndMs = chapter.endMs
        }
        installKaraokeTracks(list, action: "Add Song", undoManager: undoManager)
    }

    func duplicateKaraokeTrack(undoManager: UndoManager?) {
        var list = karaokeTrackSnapshot()
        list.add(list.active.kind, copying: list.active)
        installKaraokeTracks(list, action: "Duplicate Song", undoManager: undoManager)
    }

    func renameKaraokeTrack(_ label: String, undoManager: UndoManager?) {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = karaokeTrackSnapshot()
        guard !name.isEmpty, name != list.active.label else { return }
        list.active.label = name
        installKaraokeTracks(list, action: "Rename Song", undoManager: undoManager)
    }

    func deleteKaraokeTrack(undoManager: UndoManager?) {
        var list = karaokeTrackSnapshot()
        guard list.tracks.count > 1 else { return }
        let place = list.activeIndex
        list.tracks.remove(at: place)
        list.selection = list.tracks[min(place, list.tracks.count - 1)].id
        installKaraokeTracks(list, action: "Delete Song", undoManager: undoManager)
    }

    func installKaraokeTracks(_ list: KaraokeTrackList, action: String, undoManager: UndoManager?) {
        guard !karaokeIsAligning, !isKaraokePersistenceSuspended else { return }
        let before = karaokeTrackSnapshot(), episode = karaokeJobUID, video = karaokeVideoURL
        guard list != before else { return }
        let track = list.active
        isKaraokePersistenceSuspended = true
        karaokeCues.trackList = list
        var previous = before.active
        previous.label = track.label
        if previous != track {
            let state = ZGMFXKaraokeState(
                rawLyrics: track.rawLyrics, rawTranslation: track.rawTranslation, requestedCutMode: track.requestedCutMode,
                songStartMs: track.songStartMs, songEndMs: track.songEndMs, renderConfig: track.renderConfig,
                document: track.document, beatGrid: track.beatGrid, cueLinks: track.cueLinks
            )
            loadKaraokeTrack(state)
        }
        synchronizeKaraokeCues()
        isKaraokePersistenceSuspended = false
        invalidateExportContext()
        refreshKaraokeRender()
        persistKaraokeState()
        guard let undoManager else { return }
        let group = !undoManager.groupsByEvent && undoManager.groupingLevel == 0
        if group { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.karaokeJobUID == episode, model.karaokeVideoURL == video else { return }
            model.installKaraokeTracks(before, action: action, undoManager: undoManager)
        }
        undoManager.setActionName(action)
        if group { undoManager.endUndoGrouping() }
    }
}

struct KaraokeSongTrackBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var name = ""
    @State private var renaming = false

    var body: some View {
        let list = model.karaokeCues.trackList
        HStack(spacing: Space.xs) {
            Picker("Song Track", selection: Binding(get: { list.selection }, set: model.selectKaraokeTrack)) {
                ForEach(list.tracks) { track in Text(track.label).tag(track.id) }
            }
            .labelsHidden()
            .frame(maxWidth: LayoutMetric.karaokeCardWidth)
            .help("Choose the song to edit")
            Menu("Add Song", systemImage: "plus") {
                Button("Opening") { model.addKaraokeTrack(.opening, undoManager: undoManager) }
                Button("Ending") { model.addKaraokeTrack(.ending, undoManager: undoManager) }
                Button("Insert Song") { model.addKaraokeTrack(.insert, undoManager: undoManager) }
            }
            .labelStyle(.iconOnly)
            .help("Add Song")
            Menu("Song Track Actions", systemImage: "ellipsis.circle") {
                Button("Rename…") { name = list.active.label; renaming = true }
                Button("Duplicate") { model.duplicateKaraokeTrack(undoManager: undoManager) }
                Button("Delete", role: .destructive) { model.deleteKaraokeTrack(undoManager: undoManager) }
                    .disabled(list.tracks.count == 1)
            }
            .labelStyle(.iconOnly)
            .help("Rename, duplicate or delete the selected song")
        }
        .controlSize(.small)
        .disabled(model.karaokeIsAligning)
        .alert("Rename Song", isPresented: $renaming) {
            TextField("Song name", text: $name)
            Button("Rename") { model.renameKaraokeTrack(name, undoManager: undoManager) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
    }
}

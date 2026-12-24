import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 18d: underlined words, song tags, several selected lines and a drag in STT Compare.
extension Snapshot {
    static func captureSTTEditing(model: AppModel, dir: String, mode: String) async {
        let previous = model.selectedJobUID, context = model.container.mainContext
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }),
              let sample = await openSTTStudioSample(model: model) else { return }
        let preset = ShowPreset(name: "Sample Show", glossaryEntries: [
            ShowGlossaryEntry(term: "Yohko"), ShowGlossaryEntry(term: "Kagariya", category: "Place"),
        ])
        context.insert(preset)
        sample.job.presetUID = preset.uid
        // The rows on top: a name spelled wrong, the same name spelled right, and every kind of song line.
        let texts = [
            "Ychko , hold the gate at Kagariya.", "Yohko's lantern is still burning , you know.", "Wait for Ychko at the harbour ?",
            "STORE ROOM 03", "Over the hills we go", "Beyond the hills", "Under the evening star", "Beneath the star", "La la la",
        ]
        for (cue, text) in zip(sample.cues, texts) { cue.editedText = text }
        let songs = [SongTag(section: .op, isKaraoke: true), SongTag(section: .op), SongTag(section: .ed, isKaraoke: true),
                     SongTag(section: .ed), SongTag(isKaraoke: true)]
        for (cue, song) in zip(sample.cues.dropFirst(4), songs) { cue.song = song }
        try? context.save()
        model.sortCuesByTime(for: sample.job.uid)
        let rows = await wait({ model.sttCompareRows.count == sample.cues.count }) ? model.sttCompareRows : []
        guard rows.count == sample.cues.count else { return print("SNAPSHOT missing stt-editing-\(mode): no rows") }
        func fields() -> [SubtitleField] { views(SubtitleField.self, in: window.contentView) }
        func field(_ row: Int) -> SubtitleField? {
            let text = model.fetchCue(uid: rows[row])?.editedText
            return fields().first { $0.stringValue == text }
        }
        /// A list that is scrolled down has its top behind the filters, so its place is no use for the layout check.
        func shot(_ name: String, isScrolled: Bool = false) async {
            try? await Task.sleep(for: .seconds(0.6))
            capture(to: "\(dir)/stt-editing-\(name)-\(mode).png", probes: !isScrolled)
        }
        func clicked(_ row: Int, _ flags: NSEvent.ModifierFlags = []) { model.clickCue(rows[row], in: rows, modifiers: flags) }

        for (layout, name) in [(STTCompareViewMode.detailed, "cards"), (.compact, "table")] {
            model.sttCompareViewMode = layout
            model.goToCue(rows[0])
            try? await Task.sleep(for: .seconds(1))
            // The first row has the focus, and the ones below only draw their text.
            window.makeFirstResponder(field(0))
            await shot(name)
            window.makeFirstResponder(nil)
            // Three lines, with one between them left out.
            clicked(0)
            clicked(1, .command)
            clicked(3, .command)
            await shot("\(name)-selection")
            await drag(rows, name: name, model: model, window: window, path: "\(dir)/stt-editing-\(name)-drag-3-\(mode).png")
            model.lineSelection = LineSelection()
            clicked(0)
            await drag(rows, name: name, model: model, window: window, path: "\(dir)/stt-editing-\(name)-drag-\(mode).png")
        }
        for (cue, name) in [(6, "songs"), (8, "karaoke")] {
            model.goToCue(rows[cue])
            await shot("table-\(name)", isScrolled: true)
        }
        model.sttCompareViewMode = .detailed
        model.goToCue(rows[5])
        await shot("cards-songs", isScrolled: true)

        model.sttCompareViewMode = .gallery
        for (cue, name) in [(0, "spelling"), (4, "song")] {
            model.goToCue(rows[cue])
            try? await Task.sleep(for: .seconds(1))
            window.makeFirstResponder(field(cue))
            await shot("gallery-\(name)")
            window.makeFirstResponder(nil)
        }
        model.sttCompareViewMode = .detailed
        model.goToCue(rows[0])
        try? await Task.sleep(for: .seconds(1))
        if let handle = views(RowHandle.HandleView.self, in: window.contentView).first(where: { $0.rowID == rows[0] }) {
            let frame = handle.convert(handle.bounds, to: nil)
            await click(at: NSPoint(x: frame.maxX + Space.section, y: frame.midY), in: window)
        }
        if await wait({ window.attachedSheet != nil }), let sheet = window.attachedSheet {
            for (cue, name) in [(0, "spelling"), (4, "song")] {
                model.goToCue(rows[cue])
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/stt-editing-lightbox-\(name)-\(mode).png", window: sheet, area: "frame-sheet")
            }
            press("\u{1B}", 53, in: sheet)
            _ = await wait { window.attachedSheet == nil }
        } else {
            print("SNAPSHOT missing stt-editing-lightbox-\(mode)")
        }
        await model.waitForCacheWrites()
        sample.remove(from: context)
        context.delete(preset)
        try? context.save()
        model.selectedJobUID = previous
        try? await Task.sleep(for: .seconds(0.4))
    }

    /// Drags the first row over the second one, takes a picture on the way, and undoes the move. The handle gets the events
    /// itself, so this also works while another app has the focus.
    private static func drag(_ rows: [UUID], name: String, model: AppModel, window: NSWindow, path: String) async {
        func times() -> [Int] { rows.compactMap(model.fetchCue).flatMap { [$0.startMs, $0.endMs] } }
        func handle(_ row: Int) -> RowHandle.HandleView? {
            views(RowHandle.HandleView.self, in: window.contentView).first { $0.rowID == rows[row] }
        }
        let picked = model.lineSelection.ids.isEmpty ? [rows[0]] : model.lineSelection.ids, check = "stt-drag-\(name)-\(picked.count)"
        guard let grabbed = handle(0), let next = handle(1) else { return report(check, false, "no rows") }
        let start = grabbed.convert(CGPoint(x: grabbed.bounds.midX, y: grabbed.bounds.midY), to: nil), before = times()
        let distance = (start.y - next.convert(CGPoint(x: 0, y: next.bounds.midY), to: nil).y) * 0.7
        func event(_ type: NSEvent.EventType, _ part: CGFloat) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: start.x, y: start.y - distance * part), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1
            )
        }
        var step = 0, lifted: Double?, moved = 0.0
        grabbed.events = {
            RunLoop.main.run(mode: .eventTracking, before: .now + 0.05)
            step += 1
            if step == 3 { lifted = GridProbes.shared.probes["probe:drag-card"]?.y }
            if step < 12 { return event(.leftMouseDragged, CGFloat(min(step, 10)) / 10) }
            moved = (GridProbes.shared.probes["probe:drag-card"]?.y ?? 0) - (lifted ?? 0)
            capture(to: path)
            return event(.leftMouseUp, 1)
        }
        if let down = event(.leftMouseDown, 0) { grabbed.mouseDown(with: down) }
        grabbed.events = nil
        let expected = [rows[1]].filter { !picked.contains($0) } + rows.filter(picked.contains)
        let isOrdered = await wait { model.sttCompareRows == expected + rows.filter { !expected.contains($0) } }
        report(check, isOrdered && times() == before && moved > distance * 0.5,
               "ordered \(isOrdered), times kept \(times() == before), the row followed \(moved) of \(distance)")
        window.undoManager?.undo()
        report("\(check)-undo", await wait { model.sttCompareRows == rows }, "⌘Z did not restore the order")
        try? await Task.sleep(for: .seconds(0.6))
    }
}

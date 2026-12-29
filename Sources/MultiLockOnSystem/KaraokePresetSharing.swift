import AppKit
import MultiLockOnSystemKit
import UniformTypeIdentifiers

// MARK: - 19j Presets as files

/// The `.gatx` files that someone opened or dropped, read and made safe, before their presets are taken in.
struct KaraokePresetImport: Identifiable, Equatable {
    let id = UUID()
    var files: [String] = []
    var presets: [KaraokeAnimationPreset] = []
    /// What was changed in them, in words for people.
    var changes: [String] = []
}

/// The saved preset whose name, pack and notes are open.
struct KaraokePresetDetailsRequest: Identifiable, Equatable {
    let name: String
    var id: String { name }
}

extension KaraokeAnimationShelf {
    nonisolated private static func read(_ urls: [URL]) -> (found: KaraokePresetImport, problems: [String]) {
        var found = KaraokePresetImport(), problems: [String] = []
        for url in urls {
            do {
                let document = try KaraokeGATXCodec.read(url), file = url.lastPathComponent
                found.files.append(file)
                found.presets += document.library
                found.changes += urls.count > 1 ? document.changes.map { "\(file): \($0)" } : document.changes
            } catch {
                problems.append(urls.count > 1 ? "\(url.lastPathComponent): \(error.localizedDescription)" : error.localizedDescription)
            }
        }
        return (found, problems)
    }

    /// Reads preset files. Nothing is kept before **Import**.
    func open(files urls: [URL]) async {
        message = nil
        let (found, problems) = await BackgroundIO.run { Self.read(urls) }
        guard !Task.isCancelled else { return }
        if !problems.isEmpty { message = .init(text: problems.joined(separator: " "), isError: true) }
        if !found.presets.isEmpty { importing = found }
    }

    /// Keeps the presets of some files, in one step.
    func take(_ files: KaraokePresetImport, onConflict conflict: KaraokePresetConflict, undoManager: UndoManager?) {
        let merge = KaraokePresetLibrary.merge(files.presets, into: saved, onConflict: conflict)
        change("Import Presets", undoManager: undoManager) { $0 = merge.presets }
        func count(_ names: [String], _ what: String) -> String? { names.isEmpty ? nil : "\(what) \(names.count == 1 ? "“\(names[0])”" : "\(names.count) presets")" }
        let parts = [count(merge.added, "Added"), count(merge.replaced, "Replaced"), count(merge.skipped, "Skipped")].compactMap(\.self)
        message = .init(text: parts.joined(separator: ". ") + ".")
        if !merge.added.isEmpty || !merge.replaced.isEmpty { (gallery.page, gallery.filter, gallery.search) = (.library, .custom, "") }
    }

    /// The presets of a pack, or all saved ones, for one file.
    func document(ofPack pack: String?) -> KaraokeGATXCodec.Document {
        let presets = pack.map { pack in saved.filter { $0.pack == pack } } ?? saved, first = presets.first?.extras
        return .init(name: pack ?? "Karaoke Presets", author: pack == nil ? "" : first?.author ?? "", notes: pack == nil ? "" : first?.notes ?? "", isPack: true, presets: presets)
    }

    func write(_ document: KaraokeGATXCodec.Document, to url: URL) async {
        do {
            try await BackgroundIO.run { try KaraokeGATXCodec.write(document, to: url) }
            message = .init(text: "Exported \(document.presets.count == 1 ? "“\(document.presets[0].name)”" : "\(document.presets.count) presets") to \(url.lastPathComponent).")
        } catch {
            message = .init(text: "Couldn’t write \(url.lastPathComponent). \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: Panels

    static var fileTypes: [UTType] { [UTType(filenameExtension: KaraokeGATXCodec.pathExtension)].compactMap(\.self) }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.title = "Import Karaoke Presets"
        panel.allowedContentTypes = Self.fileTypes
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls
        Task { await open(files: urls) }
    }

    func export(_ document: KaraokeGATXCodec.Document) {
        guard !document.presets.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = document.isPack ? "Export Preset Pack" : "Export Preset"
        panel.allowedContentTypes = Self.fileTypes
        panel.nameFieldStringValue = document.fileName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await write(document, to: url) }
    }
}

extension KaraokeAnimationPreset {
    /// What it brings, for people who decide whether they want it: `Gradient · 2 icons · 3 vocalists · Lua template (12 rows)`.
    var contents: String {
        func count(_ number: Int, _ one: String) -> String? { number == 0 ? nil : "\(number) \(one)\(number == 1 ? "" : "s")" }
        let rows = (extras?.templates.count ?? 0) + (extras?.vocalists.reduce(0) { $0 + $1.templates.count } ?? 0)
        let effects = KaraokeAnimationEffects.Slot.allCases.reduce(0) { $0 + $1.used(in: animation).count }
        let parts = [
            count(effects, "effect"), count(animation.customRecipes.count, "custom recipe"), palette == nil ? nil : "Colors", animation.gradient == nil ? nil : "Gradient", extras?.style.map { "Font \($0.fontName)" },
            count(icons.count, "icon"), count(extras?.vocalists.count ?? 0, "vocalist"), rows == 0 ? nil : "Lua template (\(rows) \(rows == 1 ? "row" : "rows"))",
        ].compactMap(\.self)
        return parts.isEmpty ? "Plain fill" : parts.joined(separator: " · ")
    }
}

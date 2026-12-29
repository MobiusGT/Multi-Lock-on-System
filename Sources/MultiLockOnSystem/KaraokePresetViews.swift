import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19j Making, changing and sharing presets

/// Everything that can be done with one preset. The app's own ones can be copied and exported, and only saved ones can be changed.
struct KaraokePresetItems: View {
    let preset: KaraokeAnimationPreset
    let shelf: KaraokeAnimationShelf
    let undoManager: UndoManager?
    /// Uses it and shows its effects one by one.
    let edit: () -> Void

    var body: some View {
        let isSaved = shelf.isSaved(preset.name)
        if !preset.isOnlyForSongs { Button(isSaved ? "Edit Effects" : KaraokeCustomizeButton.title, systemImage: "slider.horizontal.3", action: edit) }
        if isSaved {
            Button("Edit Details…", systemImage: "pencil") { shelf.describing = .init(name: preset.name) }
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { shelf.duplicate(preset, undoManager: undoManager) }
        Button("Export as .gatx…", systemImage: "square.and.arrow.up") { shelf.export(.init(preset)) }
        if isSaved {
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { shelf.delete(named: preset.name, undoManager: undoManager) }
        }
    }
}

/// **Presets**: a new one, and files.
struct KaraokePresetMenu: View {
    @Environment(\.undoManager) private var undoManager
    let shelf: KaraokeAnimationShelf
    let make: () -> Void

    var body: some View {
        Menu("Presets", systemImage: "square.and.arrow.up.on.square") {
            Button("New Preset", systemImage: "plus", action: make)
            Divider()
            Button("Manage Packs…", systemImage: "shippingbox") { shelf.packShelf.managing = true }
            Button("Import .gatx…", systemImage: "square.and.arrow.down") { shelf.pickFiles() }
            if !shelf.packs.isEmpty {
                Menu("Export Pack") {
                    ForEach(shelf.packs, id: \.self) { pack in Button("\(pack)…") { shelf.export(shelf.document(ofPack: pack)) } }
                }
            }
            Button("Export All Custom Presets…", systemImage: "square.and.arrow.up") { shelf.export(shelf.document(ofPack: nil)) }
                .disabled(shelf.saved.isEmpty)
            Divider()
            Button("Import Custom Icon…", systemImage: "photo.badge.plus") {
                if let url = KaraokeIconShelf.pickFile() { Task { await shelf.icons.open(url, undoManager: undoManager) } }
            }
        }
        .fixedSize()
        .help("Make a preset of your own, share presets as .gatx files, and turn pictures into icons. You can also drop these files on the library")
    }
}

/// What the library says and asks: messages, the files to import, and the details of a preset.
struct KaraokePresetSheets: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Bindable var shelf: KaraokeAnimationShelf

    func body(content: Content) -> some View {
        @Bindable var packs = shelf.packShelf
        content
            .sheet(isPresented: $packs.managing) {
                let active = (shelf.draft?.choice ?? model.karaokeAnimationChoice).animation.customRecipes
                KaraokePackManagerSheet(shelf: packs, recipes: active.isEmpty ? shelf.saved.flatMap { $0.animation.customRecipes } : active)
                    .sheetCanvas()
                    .sheet(item: $packs.importing) { KaraokePackImportSheet(shelf: packs, preview: $0).sheetCanvas() }
            }
            .sheet(item: $shelf.importing) { KaraokePresetImportSheet(files: $0, shelf: shelf, undoManager: undoManager).sheetCanvas() }
            .sheet(item: Bindable(shelf.icons).importing) { KaraokeIconImportSheet(item: $0).sheetCanvas() }
            .sheet(item: $shelf.describing) { request in
                if let preset = shelf.savedPreset(named: request.name) { KaraokePresetDetailsSheet(preset: preset, shelf: shelf, undoManager: undoManager).sheetCanvas() }
            }
    }
}

/// The presets of some files, and what happens to names that are taken.
struct KaraokePresetImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let files: KaraokePresetImport
    let shelf: KaraokeAnimationShelf
    let undoManager: UndoManager?
    @State private var conflict = KaraokePresetConflict.keepBoth

    var body: some View {
        let taken = Set(KaraokePresetLibrary.conflicts(files.presets, with: shelf.saved)), hasScript = files.presets.contains { $0.contents.contains("Lua") }
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(files.presets.count == 1 ? "Import 1 Preset" : "Import \(files.presets.count) Presets")
                    .font(.headline)
                Text(files.files.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.sm) {
                    // Two files can have a preset with the same name.
                    ForEach(Array(files.presets.enumerated()), id: \.offset) { _, preset in row(preset, isTaken: taken.contains(preset.name)) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: LayoutMetric.karaokeCardsHeight)
            if !files.changes.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) { ForEach(files.changes, id: \.self) { KaraokeSongNote($0, isWarning: true) } }
            }
            if hasScript { KaraokeSongNote("Lua templates only run in the sandbox of the app, when you use them in a Song Block. They can’t open files or the network.") }
            if !taken.isEmpty {
                AdaptiveOptionPicker("Names That Are Taken (\(taken.count))", options: KaraokePresetConflict.allCases, selection: $conflict, help: "What happens to a preset when you have another one with its name") { $0.title }
                    .fixedSize()
            }
            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without importing (Esc)")
                Button("Import") {
                    dismiss()
                    shelf.take(files, onConflict: conflict, undoManager: undoManager)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .help("Keep these presets under Custom (undo with ⌘Z)")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetRegular)
        .gridArea("preset-import")
        .noInitialFocus()
    }

    private func row(_ preset: KaraokeAnimationPreset, isTaken: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Space.sm) {
                Text(preset.name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                if !preset.pack.isEmpty {
                    Text(preset.pack)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if isTaken { StatusBadge(title: "Name Taken", symbol: "exclamationmark.triangle", tone: .warning) }
            }
            Text(preset.contents)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .help(preset.extras?.notes.isEmpty == false ? preset.extras?.notes ?? "" : preset.contents)
    }
}

/// The name, the pack, the notes and the font of a saved preset.
struct KaraokePresetDetailsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let preset: KaraokeAnimationPreset
    let shelf: KaraokeAnimationShelf
    let undoManager: UndoManager?
    @State private var name: String
    @State private var extras: KaraokePresetExtras
    @State private var tags: String
    @State private var showsScript = false

    init(preset: KaraokeAnimationPreset, shelf: KaraokeAnimationShelf, undoManager: UndoManager?) {
        (self.preset, self.shelf, self.undoManager) = (preset, shelf, undoManager)
        let extras = preset.extras ?? KaraokePresetExtras()
        // Seeds of a form. The sheet is another one for another preset.
        (_name, _extras, _tags) = (State(initialValue: preset.name), State(initialValue: extras), State(initialValue: extras.tags.joined(separator: ", ")))
    }

    var body: some View {
        let isTaken = trimmed != preset.name && (shelf.isSaved(trimmed) || KaraokeAnimationPreset.builtIn.contains { $0.name == trimmed })
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Preset Details")
                .font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                field("Name", $name, prompt: "Name", help: "The name on its card")
                GridRow {
                    label("Pack")
                    HStack(spacing: Space.sm) {
                        TextField("Pack", text: $extras.pack, prompt: Text("None"))
                            .help("Presets of one pack have a shelf of their own, and can be exported as one file")
                        if !shelf.packs.isEmpty {
                            Menu("Choose Pack") { ForEach(shelf.packs, id: \.self) { pack in Button(pack) { extras.pack = pack } } }
                                .labelsHidden()
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .help("Choose one of your packs")
                        }
                    }
                }
                field("Author", $extras.author, prompt: "Optional", help: "Who made it. This goes into an exported file")
                field("Tags", $tags, prompt: "neon, ballad", help: "Words for the search, with commas between them")
                GridRow {
                    label("Notes")
                    TextField("Notes", text: $extras.notes, prompt: Text("Optional"), axis: .vertical)
                        .lineLimit(2...4)
                        .help("These go into an exported file")
                }
            }
            .textFieldStyle(.roundedBorder)
            VStack(alignment: .leading, spacing: Space.sm) {
                Toggle("Set Font and Edges", isOn: Binding(get: { extras.style != nil }, set: { extras.style = $0 ? KaraokeStyle(name: trimmed) : nil }))
                    .toggleStyle(.checkbox)
                    .help("Off leaves every line the font that it has")
                if let style = extras.style { KaraokeFontEditor(style: Binding(get: { style }, set: { extras.style = $0 })) }
            }
            KaraokeSlotNote(preset.contents)
            if !scripts.isEmpty {
                FullRowDisclosure("Lua Template (\(scripts.count))", help: "Read the script of this preset. It only runs in the sandbox", isExpanded: $showsScript) {
                    ScrollView {
                        Text(scripts.map { "\($0.effect): \($0.text)" }.joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: LayoutMetric.logViewerHeight)
                }
            }
            HStack(spacing: Space.sm) {
                if isTaken {
                    Label("Another preset has this name.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without a change (Esc)")
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || isTaken)
                    .help("Keep these details (undo with ⌘Z)")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetRegular)
        .gridArea("preset-details")
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var scripts: [KaraokeScriptEvent] { extras.templates + extras.vocalists.flatMap(\.templates) }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private func field(_ title: String, _ text: Binding<String>, prompt: String, help: String) -> some View {
        GridRow {
            label(title)
            TextField(title, text: text, prompt: Text(prompt))
                .help(help)
        }
    }

    private func save() {
        var extras = extras
        extras.pack = extras.pack.trimmingCharacters(in: .whitespacesAndNewlines)
        extras.tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        shelf.put(KaraokeAnimationPreset(name: trimmed, fill: preset.fill, animation: preset.animation, palette: preset.palette, extras: extras), for: preset.name, undoManager: undoManager)
        dismiss()
    }
}

// MARK: - A font

/// The font, the size and the edges of a style.
struct KaraokeFontEditor: View {
    @Binding var style: KaraokeStyle

    var body: some View {
        WrappingRow(spacing: Space.md) {
            AdaptiveOptionPicker(
                "Font", options: KaraokeFontCatalog.options(KaraokeFontCatalog.latin + KaraokeFontCatalog.japanese, current: style.fontName), selection: $style.fontName,
                help: "The font of the letters. One that is not installed is replaced by another one"
            ) { $0 }
            .fixedSize()
            stepper("Size", $style.fontSize, 20...160, step: 2, help: "The size for a video that is 1080 pixels high. Other sizes scale it")
            Toggle("Bold", isOn: $style.isBold)
                .help("Draw thick letters")
            Toggle("Italic", isOn: $style.isItalic)
                .help("Draw slanted letters")
            stepper("Outline", $style.outlineWidth, 0...10, step: 0.5, help: "How wide the edge of each letter is") // grid: ok half a pixel of the script
            stepper("Shadow", $style.shadowDepth, 0...10, step: 0.5, help: "How far the shadow is from the letters") // grid: ok half a pixel of the script
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
    }

    private func stepper(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double, help: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            Text("\(title) \(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1))))")
                .monospacedDigit()
        }
        .fixedSize()
        .help(help)
    }
}

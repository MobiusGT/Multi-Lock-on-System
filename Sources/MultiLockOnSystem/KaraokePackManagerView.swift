import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

struct KaraokePackManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let shelf: KaraokePackShelf
    let recipes: [KaraokeCustomEffectRecipe]
    @State private var deleting: KaraokePackManifest?
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Text("Manage Packs").font(.headline)
                if shelf.isLoading { ProgressView().controlSize(.small) }
            }
            KaraokeSlotNote("Enabled packs appear in Customize. Lines keep their effects even if you turn off or delete a pack.")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(shelf.manifests) { pack in
                        HStack(alignment: .top, spacing: Space.sm) {
                            Toggle(pack.name, isOn: Binding(get: { !shelf.disabledPackIDs.contains(pack.id) }, set: { enabled in
                                Task { await shelf.setEnabled(enabled, for: pack.id) }
                            }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            .accessibilityLabel("Enable \(pack.name)").help("Include this pack in Customize and search")
                            KaraokePackDetails(pack: pack)
                            Spacer(minLength: 0)
                            if !pack.isBundled {
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = pack }
                                    .labelStyle(.iconOnly).help("Delete \(pack.name) from this Mac")
                                    .accessibilityLabel("Delete \(pack.name)")
                            }
                        }
                        .padding(Space.md)
                        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.row))
                    }
                }
            }
            .frame(height: LayoutMetric.karaokeCardsHeight)
            .overlay {
                if shelf.manifests.isEmpty && !shelf.isLoading {
                    ContentUnavailableView("No Packs", systemImage: "shippingbox", description: Text("Import a .mlspack file to get started."))
                }
            }
            if let message = shelf.message { KaraokeSongNote(message, isWarning: true) }
            HStack(spacing: Space.sm) {
                Button("Import .mlspack…") { choosing = true }.help("Check a pack and review adjustments before installing")
                KaraokePackExportButton(shelf: shelf, recipes: recipes, title: "Export Custom Recipes as .mlspack…")
                Spacer(minLength: 0)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).help("Close Manage Packs")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .disabled(shelf.isLoading)
        .interactiveDismissDisabled(shelf.isLoading)
        .onExitCommand { if !shelf.isLoading { dismiss() } }
        .noInitialFocus()
        .task { await shelf.refresh() }
        .onDisappear { shelf.message = nil }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "mlspack") ?? .data]) { result in
            switch result {
            case .success(let url): Task { await shelf.openImport(url) }
            case .failure(let error): shelf.message = error.localizedDescription
            }
        }
        .confirmationDialog("Delete this pack?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { pack in
            Button("Delete \(pack.name)", role: .destructive) { Task { await shelf.deletePack(id: pack.id) } }
        } message: { _ in Text("This removes the installed copy. Existing lines keep their effects.") }
    }
}

private extension KaraokePackSlot {
    var summaryTitle: String {
        switch self {
        case .movement: "Movements"
        case .trail: "Trails"
        case .recipe: "Recipes"
        case .guide: "Guides"
        case .transition: "Transitions"
        case .handoff: "Handoffs"
        case .sungFX: "Sung FX"
        }
    }
}

private struct KaraokePackDetails: View {
    let pack: KaraokePackManifest

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Text(pack.name).font(.headline).lineLimit(1).help(pack.name)
                StatusBadge(title: pack.isBundled ? "Bundled" : "User", symbol: pack.isBundled ? "shippingbox" : "person", tone: .info)
                    .fixedSize()
            }
            Text(["Version " + pack.version, pack.author].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            WrappingRow(spacing: Space.xs) {
                ForEach(KaraokePackSlot.allCases.filter { pack.slotCounts[$0, default: 0] > 0 }, id: \.self) { slot in
                    Text("\(slot.summaryTitle) \(pack.slotCounts[slot, default: 0])")
                        .font(.caption).monospacedDigit().fixedSize()
                        .padding(.horizontal, Space.sm).padding(.vertical, Space.xs)
                        .background(Surface.sheet, in: Capsule())
                }
            }
            if !pack.notes.isEmpty { KaraokeSlotNote(pack.notes) }
        }
    }
}

struct KaraokePackImportSheet: View {
    let shelf: KaraokePackShelf
    let preview: KaraokePackImportPreview

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Import Pack").font(.headline)
            Text(preview.filename).lineLimit(1).truncationMode(.middle).help(preview.filename)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.sm) {
                    KaraokePackDetails(pack: preview.document.manifest)
                    Divider()
                    if preview.changes.isEmpty { Text("No adjustments needed.") }
                    ForEach(preview.changes, id: \.self) { KaraokeSongNote($0, isWarning: true) }
                }
            }
            .frame(maxHeight: LayoutMetric.karaokeCardsHeight)
            if let message = shelf.message { KaraokeSongNote(message, isWarning: true) }
            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { shelf.importing = nil }
                    .keyboardShortcut(.cancelAction).help("Close without installing this pack")
                Button("Install") { Task { await shelf.confirmImport(preview) } }
                    .keyboardShortcut(.defaultAction).help("Keep this copy in your karaoke packs")
            }
        }
        .disabled(shelf.isLoading)
        .interactiveDismissDisabled(shelf.isLoading)
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetRegular)
        .noInitialFocus()
    }
}

struct KaraokePackExportButton: View {
    let shelf: KaraokePackShelf
    let recipes: [KaraokeCustomEffectRecipe]
    let title: String

    var body: some View {
        Button(title) {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "mlspack") ?? .data]
            panel.nameFieldStringValue = "Custom Recipes.mlspack"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            Task {
                await shelf.exportRecipesAsPack(name: url.deletingPathExtension().lastPathComponent, author: "", notes: "",
                                                recipes: recipes, to: url)
            }
        }
        .disabled(recipes.isEmpty || shelf.isLoading)
        .help(recipes.isEmpty ? "Add a Custom Studio recipe first" : "Save \(recipes.count) recipes together. The filename becomes the pack name.")
    }
}

struct KaraokePackButton: View {
    @Environment(AppModel.self) private var model
    let slot: KaraokePackSlot
    let steps: KaraokeChoiceSteps
    var scope: KaraokePackSungScope = .all
    @State private var showing = false

    var body: some View {
        let title = switch slot {
        case .movement: "Pack Movements…"
        case .trail: "Pack Trails…"
        case .recipe: "Add from Pack…"
        case .guide: "Pack Guides…"
        case .transition: "Pack Transitions…"
        case .handoff: "Pack Handoffs…"
        case .sungFX: scope == .wholeLine ? "Pack Scenes…" : "Pack Sung FX…"
        }
        let full = slot == .sungFX && steps.now.animation.packSungFX.count >= KaraokePackSungFX.maxPerAnimation
        Button(title) { showing = true }
            .disabled(full)
            .controlSize(.small)
            .help(full ? "Remove a pack effect in Current Settings to add another" : "Choose from enabled packs in Presets → Manage Packs")
            .popover(isPresented: $showing) {
                let shelf = model.subReviewTools.animations
                KaraokePackBrowserPopover(shelf: shelf.packShelf, slot: slot, scope: scope,
                                          isExit: shelf.gallery.effects.transitionSideIsExit) { item, exit in
                    showing = false
                    shelf.gallery.effects.select(KaraokeEffectBrowser.packEntry(item), steps: steps, exit: exit)
                }
            }
    }
}

struct KaraokePackBrowserPopover: View {
    let shelf: KaraokePackShelf
    let slot: KaraokePackSlot
    @State private var scope: KaraokePackSungScope
    @State private var isExit: Bool
    let choose: (KaraokePackSearchItem, Bool) -> Void

    init(shelf: KaraokePackShelf, slot: KaraokePackSlot, scope: KaraokePackSungScope = .all, isExit: Bool,
         choose: @escaping (KaraokePackSearchItem, Bool) -> Void) {
        self.shelf = shelf
        self.slot = slot
        self.choose = choose
        _scope = State(initialValue: scope)
        _isExit = State(initialValue: isExit)
    }

    init(shelf: KaraokePackShelf, slot: KaraokePackSlot, scope: KaraokePackSungScope = .all,
         choose: @escaping (KaraokePackSearchItem) -> Void) {
        self.init(shelf: shelf, slot: slot, scope: scope, isExit: false) { item, _ in choose(item) }
    }

    private var usesGenres: Bool { slot.usesGenres }
    @State private var query = ""
    @State private var theme: String?
    @State private var groups: [String: [KaraokePackSearchItem]]?
    @State private var genres: [String] = []
    private struct Request: Equatable {
        let query: String
        let revision: Int
        let scope: KaraokePackSungScope
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            KaraokeSearchBar(title: "Search Packs", text: $query, count: nil)
            Picker(usesGenres ? "Genre" : "Theme", selection: $theme) {
                Text(usesGenres ? "All Genres" : "All Themes").tag(nil as String?)
                ForEach(filters, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.menu).help("Show effects from one theme")
            if slot == .transition {
                Picker("Apply to", selection: $isExit) {
                    Text("Enters With").tag(false)
                    Text("Leaves With").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .help("Choose which end of the line to change")
            }
            if slot == .sungFX {
                AdaptiveOptionPicker("Scope", options: KaraokePackSungScope.allCases, selection: $scope,
                                     help: "Show effects for each syllable or the whole line") { $0.rawValue }
                    .controlSize(.small)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.sm) {
                    if let groups {
                        let themes = filters.filter { (theme == nil || theme == $0) && groups[$0] != nil }
                        if themes.isEmpty {
                            KaraokeSlotNote("No matches. Check your filters or enable packs in Presets → Manage Packs.")
                        }
                        ForEach(themes, id: \.self) { bucket in
                            Text(bucket).font(.headline).accessibilityAddTraits(.isHeader)
                            ForEach(groups[bucket] ?? []) { item in
                                Button { choose(item, slot == .transition && isExit) } label: {
                                    HStack(spacing: Space.sm) {
                                        if case .guide(let guide) = item.value {
                                            KaraokeIconPicture(icon: guide.icon)
                                                .frame(width: Space.xxl, height: Space.xxl)
                                                .accessibilityHidden(true)
                                            VStack(alignment: .leading, spacing: 0) {
                                                Text(item.title).lineLimit(1)
                                                Text(item.groupTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                        } else if case .sungFX(let pack) = item.value {
                                            VStack(alignment: .leading, spacing: Space.xs) {
                                                HStack(spacing: Space.sm) {
                                                    Text(item.title).lineLimit(1)
                                                    if pack.isLineWide { KaraokeSungScopeBadge(effect: pack) }
                                                }
                                                Text(pack.help).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                            }
                                            Spacer(minLength: 0)
                                        } else if let help = transitionHelp(item) {
                                            VStack(alignment: .leading, spacing: Space.xs) {
                                                Text(item.title).lineLimit(1)
                                                Text(help).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                            }
                                            Spacer(minLength: 0)
                                        } else {
                                            Text(item.title).lineLimit(1)
                                            Spacer(minLength: 0)
                                            Text(item.groupTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    .contentShape(.rect)
                                }
                                .accessibilityLabel(item.title)
                                .accessibilityValue(item.groupTitle)
                                .buttonStyle(.plain).help("Apply \(item.title) (undo with ⌘Z)")
                            }
                        }
                    } else { ProgressView().controlSize(.small) }
                }
            }
            .frame(height: LayoutMetric.karaokeCardsHeight)
        }
        .padding(Space.lg)
        .frame(width: LayoutMetric.sheetCompact)
        .task(id: Request(query: query, revision: shelf.revision, scope: scope)) {
            groups = nil
            let hits = await shelf.search(query, in: slot, scope: scope)
            let found = await Self.group(hits, slot: slot)
            guard !Task.isCancelled else { return }
            if usesGenres, query.isEmpty {
                genres = found.keys.sorted()
                if let theme, found[theme] == nil { self.theme = nil }
            }
            groups = found
        }
    }

    private func transitionHelp(_ item: KaraokePackSearchItem) -> String? {
        switch item.value {
        case .transition(let pack): pack.help
        case .handoff(let pack): pack.help
        default: nil
        }
    }

    private var filters: [String] {
        usesGenres ? (genres.isEmpty ? groups?.keys.sorted() ?? [] : genres) : KaraokeSearchTheme.allCases.map(\.rawValue)
    }

    @concurrent nonisolated private static func group(_ hits: [KaraokeSearchResult<KaraokePackSearchItem>], slot: KaraokePackSlot) async
        -> [String: [KaraokePackSearchItem]] {
        Dictionary(grouping: hits.map(\.item)) { item in
            slot.usesGenres && !item.groupTitle.isEmpty ? item.groupTitle : item.themeBucket.rawValue
        }
    }
}

import AppKit
import MultiLockOnSystemKit
import SwiftUI

extension SidebarItem {
    /// The `KeyboardShortcutsCatalog` workspace for this sidebar tab.
    var shortcutScope: ShortcutScope {
        switch self {
        case .captureQueue: .captureQueue
        case .bitmapSubs: .bitmapSubs
        case .flaggedReview: .flaggedReview
        case .sttCompare: .sttCompare
        case .presetsGlossary: .presetsGlossary
        case .subCompare: .subCompare
        case .timingFixer: .timingFixer
        case .aiDrafts: .aiDrafts
        case .karaoke: .karaoke
        }
    }
}

extension AppModel {
    /// Help > Keyboard Shortcuts… (⌘/ or ?) opens or closes the HUD. While another sheet owns the window
    /// (Export, Theater QC, Checkpoints & Diff…), the HUD stays closed instead of queueing behind it.
    func toggleKeyboardShortcuts() {
        if showKeyboardShortcuts {
            showKeyboardShortcuts = false
            return
        }
        guard !isCommandPalettePresented, !hasPresentedCommandSheet else { return }
        showKeyboardShortcuts = true
    }
}

/// 19f-1: `?` opens the list from the main window, and closes it from the list itself, unless text is being edited.
/// It goes by the character, because `?` is on another key in many keyboard layouts.
struct ShortcutSheetKeyMonitor: NSViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) {
        view.toggle = { [model] in
            let wasShown = model.showKeyboardShortcuts
            model.toggleKeyboardShortcuts()
            return model.showKeyboardShortcuts != wasShown
        }
    }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: KeyMonitorView {
        /// Whether the list opened or closed.
        var toggle: @MainActor () -> Bool = { false }

        override func consumes(_ press: KeyDown, isEditingText: Bool) -> Bool {
            guard !isEditingText, press.key == "?", press.flags.isSubset(of: .shift) else { return false }
            // Holding the key does not open and close the list again and again.
            return press.isRepeat || toggle()
        }
    }
}

private enum ShortcutScopeFilter: String, CaseIterable, Identifiable {
    case currentWorkspace
    case all

    var id: String { rawValue }
}

/// 12-19b searchable, workspace-aware list of every verified shortcut in `KeyboardShortcutsCatalog`.
struct KeyboardShortcutsHUDView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var scopeFilter: ShortcutScopeFilter = .currentWorkspace
    @State private var category: ShortcutCategory?

    private var workspace: SidebarItem { model.sidebar ?? .captureQueue }

    /// Search and workspace results before the category chip, so chips can show their counts.
    private var scopedResults: [ShortcutEntry] {
        KeyboardShortcutsCatalog.filtered(
            query: query,
            activeScope: workspace.shortcutScope,
            category: nil,
            includeOtherScopes: scopeFilter == .all
        )
    }

    var body: some View {
        let scoped = scopedResults
        let results = category.map { chosen in scoped.filter { $0.category == chosen } } ?? scoped

        VStack(alignment: .leading, spacing: Space.lg) {
            header(count: results.count)
            searchField
            filters(scoped)
            if results.isEmpty {
                emptyState
            } else {
                list(results)
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .gridArea("shortcuts-hud")
        .noInitialFocus()
        .background { ShortcutSheetKeyMonitor() }
    }

    // MARK: Header

    private func header(count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "keyboard")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Keyboard Shortcuts")
                    .font(.headline)
                Text(summary(count: count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.sm)
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close Keyboard Shortcuts (Esc or ?)")
        }
        .gridProbe("shortcuts-header", area: "shortcuts-hud")
    }

    private func summary(count: Int) -> String {
        let noun = count == 1 ? "shortcut" : "shortcuts"
        return scopeFilter == .currentWorkspace ? "\(count) \(noun) for \(workspace.title)" : "\(count) \(noun) in every workspace"
    }

    // MARK: Search

    /// Floating glass search capsule; the grouped shortcut rows below stay on crisp cards.
    private var searchField: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search shortcuts, keys, or actions…", text: $query)
                .textFieldStyle(.plain)
                .accessibilityLabel("Search shortcuts")
                .help("Search by action, by key such as ⌥⌘K, or by a word such as option, shift or space")
            if !query.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Clear the search")
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .kitGlassPill()
        .gridProbe("shortcuts-search", area: "shortcuts-hud")
    }

    // MARK: Filters

    private func filters(_ scoped: [ShortcutEntry]) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            AdaptiveOptionPicker(
                "Show",
                options: ShortcutScopeFilter.allCases,
                selection: $scopeFilter,
                help: "Show the shortcuts for the current workspace, or every shortcut in the app"
            ) { option in
                option == .currentWorkspace ? "Current Workspace (\(workspace.title))" : "All Shortcuts"
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.xs) {
                    ShortcutCategoryChip(title: "All", count: scoped.count, isSelected: category == nil) {
                        category = nil
                    }
                    ForEach(ShortcutCategory.allCases) { option in
                        ShortcutCategoryChip(
                            title: option.chipTitle,
                            count: scoped.count { $0.category == option },
                            isSelected: category == option
                        ) {
                            category = category == option ? nil : option
                        }
                    }
                }
                // Room for the glass edge highlight inside the scroll view's clip.
                .padding(.vertical, Space.xs)
                .kitGlassContainer(spacing: Space.xs)
            }
        }
        .gridProbe("shortcuts-filters", area: "shortcuts-hud")
    }

    // MARK: List

    private struct ShortcutGroup: Identifiable {
        let category: ShortcutCategory
        let entries: [ShortcutEntry]
        var id: ShortcutCategory { category }
    }

    private func list(_ results: [ShortcutEntry]) -> some View {
        let groups = ShortcutCategory.allCases.compactMap { option -> ShortcutGroup? in
            let entries = results.filter { $0.category == option }
            return entries.isEmpty ? nil : ShortcutGroup(category: option, entries: entries)
        }
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.lg) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: Space.sm) {
                        Label(group.category.title, systemImage: group.category.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 { Divider() }
                                ShortcutRow(entry: entry, showsWorkspaces: scopeFilter == .all)
                            }
                        }
                        .background(Surface.card, in: shape)
                        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .gridProbe("shortcuts-list", area: "shortcuts-hud")
    }

    // MARK: Empty state

    private var emptyState: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return ContentUnavailableView {
            Label(trimmed.isEmpty ? "No shortcuts in this category" : "No shortcuts match “\(trimmed)”", systemImage: "keyboard")
        } description: {
            Text(scopeFilter == .currentWorkspace
                ? "Try another word, or show All Shortcuts."
                : "Try another word or key, such as option or ⌘E.")
        } actions: {
            Button("Clear Filter") {
                query = ""
                category = nil
            }
            .help("Clear the search and category filter")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gridProbe("shortcuts-empty", area: "shortcuts-hud")
    }
}

/// One shortcut: action, description, optional workspace tag, and its key caps.
private struct ShortcutRow: View {
    let entry: ShortcutEntry
    let showsWorkspaces: Bool

    private var workspaces: String? {
        guard showsWorkspaces, !entry.isGlobal else { return nil }
        return entry.scopes.map(\.title).joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.sm) {
                    Text(entry.title)
                        .font(.callout.weight(.medium))
                    if let workspaces {
                        Text(workspaces)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, 2)
                            .background(Surface.card, in: Capsule())
                            .help("Works in \(workspaces)")
                    }
                }
                Text(entry.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.sm)
            HStack(spacing: Space.xs) {
                ForEach(Array(entry.keyCaps.enumerated()), id: \.offset) { _, cap in
                    KeyCapBadge(cap: cap)
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.title), \(entry.spokenKeyCombo)")
        .accessibilityValue(workspaces.map { "\(entry.detail) Works in \($0)." } ?? entry.detail)
    }
}

/// A tactile key cap: hairline border, a one-point bottom edge and the `Radius.xs` key cap corner.
private struct KeyCapBadge: View {
    let cap: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        Text(cap)
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2)
            .frame(minWidth: Space.xxl)
            .background(Surface.cardHover, in: shape)
            .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
            .shadow(color: Surface.hairline, radius: 0, x: 0, y: 1)
    }
}

/// Category filter chip with its result count: interactive glass, accent-tinted while selected.
private struct ShortcutCategoryChip: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(title) \(count)")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(isSelected ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
        }
        .buttonStyle(.plain)
        .kitGlassPill(interactive: true, tint: isSelected ? Palette.accentSoft : nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(isSelected ? "Show every category" : "Show only \(title) shortcuts")
        .kitMotion(.snappy, value: isSelected)
    }
}

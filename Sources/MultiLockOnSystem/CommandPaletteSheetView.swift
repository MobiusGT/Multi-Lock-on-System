import MultiLockOnSystemKit
import SwiftUI

/// A single presentation slot for previews shared with workspace toolbars.
enum WorkspaceSheet: Identifiable {
    case rewrap(SmartRewrapRequest, CheckpointScope?)
    case fix(QCFixItRequest)
    case split(IntelligentCueSplitRequest)
    case coverage(CoverageInspectorRequest)
    case signs(RawSignTranslationRequest)
    case reextract(SelectiveReextractionRequest)
    case shootout(EngineShootoutRequest)
    case vocalShootout(VocalShootoutRequest)
    case preFlight(SourcePreFlightRequest)
    case note(UUID, UUID, Int, Int, Int)
    case export(renderedQC: Bool)

    var id: CommandPaletteCommandID {
        switch self {
        case .rewrap: .smartRewrap
        case .fix: .qcFixIt
        case .split: .splitCue
        case .coverage: .coverage
        case .signs: .rawSigns
        case .reextract: .reextractSelection
        case .shootout: .engineShootout
        case .vocalShootout: .vocalShootout
        case .preFlight: .sourcePreFlight
        case .note: .translatorNote
        case .export(let renderedQC): renderedQC ? .renderedQC : .export
        }
    }

    @ViewBuilder
    func content(model: AppModel, undoManager: UndoManager?) -> some View {
        switch self {
        case .rewrap(let request, let scope):
            SmartRewrapSheetView(request: request) { proposals in
                switch scope {
                case .job(let uid): model.applySmartRewrap(proposals, jobUID: uid, undoManager: undoManager)
                case .subCompareSession(let id):
                    guard id == model.subCompareSessionID else { return }
                    model.applySubCompareSmartRewrap(proposals, undoManager: undoManager)
                case nil: model.applyTimingFixerSmartRewrap(proposals, undoManager: undoManager)
                }
            }
        case .fix(let request):
            QCFixItSheetView(request: request) { proposals in
                model.applyQCFixes(proposals, source: request.source, undoManager: undoManager)
            }
        case .split(let request):
            IntelligentCueSplitSheetView(request: request) { preview in
                if let uid = request.jobUID {
                    _ = model.applyIntelligentCueSplit(preview, forJob: uid, undoManager: undoManager)
                } else {
                    _ = model.applyIntelligentSubCompareRowSplit(preview, undoManager: undoManager)
                }
            }
        case .coverage(let request): SubtitleCoverageInspectorSheetView(request: request)
        case .signs(let request): RawSignTranslationSheetView(request: request)
        case .reextract(let request): SelectiveReextractionSheetView(request: request)
        case .shootout(let request): EngineShootoutSheetView(request: request)
        case .vocalShootout(let request): VocalSeparationShootoutSheetView(request: request)
        case .preFlight(let request): SourcePreFlightSheetView(request: request)
        case .note(let project, let cue, let start, let end, let index):
            VStack(spacing: Space.sm) {
                TranslatorNotesPanelView(projectID: project, cueID: cue, startMs: start, endMs: end,
                                         cueIndex: index, undoManager: undoManager)
                Button("Done") { model.workspaceSheet = nil }
                    .keyboardShortcut(.cancelAction)
                    .help("Close Translator Notes")
                    .padding(.bottom, Space.lg)
            }
            .sheetUndoRouting(parentUndoManager: undoManager)
        case .export(let renderedQC):
            ExportSheetView(mainUndoManager: undoManager, startInRenderedQC: renderedQC)
        }
    }
}

/// Only a mounted player with active transport publishes its own toggle.
struct OnionSkinControl: PreferenceKey {
    static var defaultValue: Binding<Bool>? { nil }
    static func reduce(value: inout Binding<Bool>?, nextValue: () -> Binding<Bool>?) {
        value = nextValue() ?? value
    }
}

struct CommandPalettePresenter: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    @State private var pending: CommandPaletteCommandID?
    let onionSkin: Binding<Bool>?

    var body: some View {
        @Bindable var model = model
        Spacer().frame(width: 0, height: 0)
            .sheet(isPresented: $model.isCommandPalettePresented, onDismiss: dispatch) {
                CommandPaletteSheetView(
                    context: model.buildCommandPaletteContext(undoManager: undoManager, hasInlinePlayer: onionSkin != nil),
                    recentIDs: model.recentCommandPaletteIDs
                ) { id in
                    pending = id
                    model.isCommandPalettePresented = false
                }
                .presentationSizing(.fitted)
                .sheetCanvas()
            }
    }

    private func dispatch() {
        guard let id = pending else { return }
        pending = nil
        let toggle: (() -> Void)? = onionSkin.map { binding in { binding.wrappedValue.toggle() } }
        model.executePaletteCommand(id, undoManager: undoManager, openMonitor: {
            openWindow(id: AppWindowID.popOutMonitor)
        }, toggleOnionSkin: toggle)
    }
}

struct CommandPaletteSheetView: View {
    let context: CommandPaletteContext
    let recentIDs: [CommandPaletteCommandID]
    let finish: (CommandPaletteCommandID?) -> Void

    @State private var query = ""
    @State private var includeUnavailable = true
    @State private var selection: CommandPaletteCommandID?
    @FocusState private var searchFocused: Bool

    var body: some View {
        let results = CommandPaletteEngine.search(query: query, context: context, recentIDs: recentIDs,
                                                  includeUnavailable: includeUnavailable)
        let current = results.first { $0.id == selection } ?? results.first
        VStack(spacing: Space.md) {
            // Spotlight-style floating search capsule and filter share one glass sampling region.
            HStack(spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Type a command or search workspaces…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($searchFocused)
                        .accessibilityLabel("Search commands and workspaces")
                        .accessibilityHint(current.map { "\($0.item.title). \(detail($0.item))" } ?? "No matching commands")
                        .help("Search commands by title, shortcut or keyword")
                        .onSubmit { run(current) }
                    if !query.isEmpty {
                        Button("Clear Search", systemImage: "xmark.circle.fill") {
                            query = ""
                            searchFocused = true
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Clear the command search")
                    }
                }
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.sm)
                .kitGlassPill()
                Toggle("Unavailable", isOn: $includeUnavailable)
                    .toggleStyle(.kitGlass)
                    .accessibilityLabel("Show unavailable commands")
                    .help("Show unavailable commands and what they need")
                    .onChange(of: includeUnavailable) { searchFocused = true }
            }
            .kitGlassContainer(spacing: Space.sm)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Space.xs) {
                        ForEach(results) { match in
                            row(match, selected: match.id == current?.id)
                        }
                    }
                }
                .overlay {
                    if results.isEmpty {
                        ContentUnavailableView("No matching commands", systemImage: "magnifyingglass",
                                               description: Text("Try another word or show unavailable commands."))
                    }
                }
                .onChange(of: current?.id) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            Divider()
            HStack(spacing: Space.sm) {
                Text("↑↓ Navigate · ↩ Run · ⎋ Close")
                    .accessibilityLabel("Up and down arrows navigate. Return runs the command. Escape closes the palette.")
                    .help("Use the arrow keys to select a command, Return to run it or Escape to close")
                Spacer()
                Text(context.activeWorkspace.title)
                    .accessibilityLabel("Current workspace, \(context.activeWorkspace.title)")
                    .help("Commands reflect the current workspace and selection")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(Space.margin)
        .frame(width: LayoutMetric.sheetWide, height: LayoutMetric.sheetRegular)
        .gridArea("command-palette")
        .onAppear { searchFocused = true }
        .onChange(of: query) { selection = nil }
        .onChange(of: includeUnavailable) { selection = nil }
        .onKeyPress(keys: [.downArrow, .upArrow], phases: [.down, .repeat]) { press in
            guard let current, let index = results.firstIndex(where: { $0.id == current.id }) else { return .handled }
            let step = press.key == .downArrow ? 1 : -1
            selection = results[min(results.count - 1, max(0, index + step))].id
            return .handled
        }
        .onKeyPress(.return) { run(current); return .handled }
        .onKeyPress(.escape) { finish(nil); return .handled }
        .onExitCommand { finish(nil) }
    }

    /// An unavailable command says in its row what it needs.
    private func run(_ match: CommandPaletteMatch?) {
        guard let match, match.item.availability == .available else { return }
        finish(match.id)
    }

    private func detail(_ item: CommandPaletteItem) -> String {
        if case .unavailable(let reason) = item.availability { return reason }
        return item.subtitle
    }

    private func row(_ match: CommandPaletteMatch, selected: Bool) -> some View {
        let item = match.item
        let available = item.availability == .available
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return Button { run(match) } label: {
            HStack(spacing: Space.md) {
                Image(systemName: item.category.symbol)
                    .frame(width: Space.xxl)
                    .foregroundStyle(available ? Palette.accentText : .secondary)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(item.title).font(.body.weight(.medium))
                    Text(detail(item)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.sm)
                if let shortcut = item.shortcutDisplay {
                    Text(shortcut)
                        .font(.system(.callout, design: .monospaced))
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .background(Surface.card, in: shape)
                        .overlay { shape.strokeBorder(Surface.hairline, lineWidth: 1) }
                }
            }
            .foregroundStyle(available ? .primary : .secondary)
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .contentShape(shape)
            .background { if selected { shape.fill(Palette.accentSoft) } }
            .overlay { if selected { shape.strokeBorder(Palette.accent, lineWidth: 1) } }
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityLabel(item.title)
        .accessibilityValue([detail(item), item.id.shortcut?.spokenKeyCombo].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(detail(item))
    }
}

private extension CommandPaletteCategory {
    var symbol: String {
        switch self {
        case .navigation: "sidebar.left"
        case .reviewAndEdit: "pencil.and.list.clipboard"
        case .inspectionAndQC: "checklist.checked"
        case .translationAndAI: "globe"
        case .masteringAndExport: "square.and.arrow.up"
        case .projectAndUtilities: "folder"
        }
    }
}

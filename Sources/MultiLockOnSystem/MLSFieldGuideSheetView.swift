import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19v Layer 2 Interactive MLS Field Guide

/// Searchable, 6-chapter interactive in-app guide accessible anytime from **Help ▸ MLS Field Guide**
/// and the Command Palette (`⌘K`). Reuses `KeyboardShortcutsCatalog` live for Chapter 6 so
/// shortcut bindings never drift.
struct MLSFieldGuideSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    @State private var query: String = ""

    private var searchResults: [OnboardingFieldGuideSearchResult] {
        OnboardingFieldGuideCatalog.search(query: query)
    }

    private var activeResult: OnboardingFieldGuideSearchResult? {
        if let match = searchResults.first(where: { $0.chapter.id == model.onboarding.fieldGuideChapter }) {
            return match
        }
        return searchResults.first
    }

    private var canOpenExportSheet: Bool {
        (model.sidebar == .subCompare && !model.subCompareRows.isEmpty) || model.activeExportJob() != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Divider()
            HStack(spacing: 0) {
                chapterSidebar
                Divider()
                detailColumn
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gridArea("field-guide", inset: 0)
        .noInitialFocus()
        .onChange(of: query) { _, _ in
            if let first = searchResults.first,
               !searchResults.contains(where: { $0.chapter.id == model.onboarding.fieldGuideChapter })
            {
                model.onboarding.fieldGuideChapter = first.chapter.id
            }
        }
    }

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        HStack(alignment: .center, spacing: Space.md) {
            Image(systemName: "book.pages")
                .font(.headline)
                .foregroundStyle(Palette.accentText)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("MLS Field Guide")
                    .font(.headline)
                Text("Search workflows, quick-jump into any workspace, or check live keyboard shortcuts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: Space.sm)

            Button("Replay Welcome", systemImage: "hand.wave") {
                model.openOnboardingWelcome()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Reopen the Layer 1 Welcome Sheet and Rooftop Signal launcher")

            Button("Reset Contextual Tips", systemImage: "arrow.counterclockwise") {
                Task { await model.resetOnboardingAndTips() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Reset dismissed contextual TipKit hints and Welcome state so tips can appear again")

            Button("Done") {
                model.onboarding.closeFieldGuide()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .help("Close the MLS Field Guide (Esc)")
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
        .gridProbe("guide-header", area: "field-guide")
    }

    // MARK: - Left Rail: Search + Chapters

    private var chapterSidebar: some View {
        let isSearching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: Space.md) {
            searchField

            ScrollView {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(searchResults) { result in
                        chapterRow(result: result, showsCount: isSearching)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(Space.lg)
        .frame(width: LayoutMetric.sidebarMax, alignment: .topLeading)
        .gridProbe("guide-sidebar", area: "field-guide", edge: nil)
    }

    private var searchField: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search guide & shortcuts…", text: $query)
                .textFieldStyle(.plain)
                .accessibilityLabel("Search MLS Field Guide")
                .help("Search chapters, features, and live keyboard shortcuts (for example: Helium, EWMA, MOSS, Tap Timing, .stts, or ⌘E)")
            if !query.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") {
                    query = ""
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Clear the search query")
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .kitGlassPill()
    }

    private func chapterRow(result: OnboardingFieldGuideSearchResult, showsCount: Bool) -> some View {
        let chapter = result.chapter
        let isSelected = activeResult?.chapter.id == chapter.id
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        return Button {
            model.onboarding.fieldGuideChapter = chapter.id
        } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: chapter.symbol)
                    .font(.callout)
                    .foregroundStyle(isSelected ? Palette.accentText : .secondary)
                    .frame(width: Space.lg)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(chapter.number). \(chapter.shortTitle)")
                        .font(.callout.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: Space.xs)

                if showsCount {
                    Text("\(result.matchCount)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isSelected ? Palette.accentText : .secondary)
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, 2)
                        .background(Surface.card, in: Capsule())
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Palette.accentSoft : Color.clear, in: shape)
            .overlay(shape.strokeBorder(isSelected ? Palette.accent.opacity(0.45) : Color.clear, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(chapter.title)
    }

    // MARK: - Right Detail Column

    @ViewBuilder
    private var detailColumn: some View {
        if let result = activeResult {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if let notice = model.onboarding.statusNotice {
                        InlineBanner(
                            symbol: "checkmark.circle.fill",
                            title: notice,
                            detail: nil,
                            tone: .ready,
                            actionTitle: "Dismiss",
                            actionHelp: "Hide this confirmation notice"
                        ) {
                            model.onboarding.dismissStatusNotice()
                        }
                    }

                    chapterBanner(result.chapter)

                    if result.chapter.id == .keyboardShortcuts {
                        shortcutsChapterContent(result: result)
                    } else {
                        ForEach(result.matchedSections) { section in
                            sectionCard(section)
                        }
                    }
                }
                .padding(Space.xl)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .gridProbe("guide-detail", area: "field-guide", edge: nil)
        } else {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            ContentUnavailableView {
                Label("No guide entries match “\(trimmed)”", systemImage: "magnifyingglass")
            } description: {
                Text("Try searching for a workflow or shortcut such as Helium, Pause After Stage, MOSS, Tap Timing, Kanji Timer, .stts, or ⌘E.")
            } actions: {
                Button("Clear Search") {
                    query = ""
                }
                .help("Show all six chapters of the MLS Field Guide")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .gridProbe("guide-empty", area: "field-guide", edge: nil)
        }
    }

    private func chapterBanner(_ chapter: OnboardingFieldGuideChapter) -> some View {
        HStack(alignment: .top, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Image(systemName: chapter.symbol)
                        .font(.title3)
                        .foregroundStyle(Palette.accentText)
                        .accessibilityHidden(true)
                    Text("\(chapter.number). \(chapter.title)")
                        .font(.title3.weight(.semibold))
                }
                Text(chapter.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: Space.sm)

            if let jumpTitle = chapter.primaryJumpTitle, let action = chapter.primaryJumpAction {
                quickJumpButton(title: jumpTitle, action: action, prominent: true)
            }
        }
    }

    private func sectionCard(_ section: OnboardingFieldGuideSection) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(section.title)
                        .font(.headline)
                    Spacer(minLength: Space.sm)
                    if let jumpTitle = section.quickJumpTitle, let action = section.quickJumpAction {
                        quickJumpButton(title: jumpTitle, action: action, prominent: false)
                    }
                }

                Text(section.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(section.bullets, id: \.self) { bullet in
                        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.accentText)
                                .accessibilityHidden(true)
                            Text(bullet)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func shortcutsChapterContent(result: OnboardingFieldGuideSearchResult) -> some View {
        let groups = OnboardingFieldGuideCatalog.shortcutGroups(query: "", in: result.matchedShortcuts)
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        return VStack(alignment: .leading, spacing: Space.lg) {
            ForEach(result.matchedSections) { section in
                sectionCard(section)
            }

            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: Space.sm) {
                    Label("\(group.category.title) (\(group.entries.count))", systemImage: group.category.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)

                    VStack(spacing: 0) {
                        ForEach(Array(group.entries.enumerated()), id: \.element.id) { idx, entry in
                            if idx > 0 { Divider() }
                            guideShortcutRow(entry)
                        }
                    }
                    .background(Surface.card, in: shape)
                    .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
                }
            }
        }
    }

    private func guideShortcutRow(_ entry: ShortcutEntry) -> some View {
        let capShape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        return HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.callout.weight(.medium))
                Text(entry.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.sm)
            HStack(spacing: Space.xs) {
                ForEach(Array(entry.keyCaps.enumerated()), id: \.offset) { _, cap in
                    Text(cap)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, 2)
                        .frame(minWidth: Space.xl)
                        .background(Surface.cardHover, in: capShape)
                        .overlay(capShape.strokeBorder(Surface.hairline, lineWidth: 1))
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.title), \(entry.spokenKeyCombo)")
        .accessibilityValue(entry.detail)
    }

    @ViewBuilder
    private func quickJumpButton(title: String, action: OnboardingFieldGuideAction, prominent: Bool) -> some View {
        let disabled = action == .openExportSheet && !canOpenExportSheet
        let button = Button(title, systemImage: "arrow.up.right.square") {
            _ = model.performFieldGuideAction(action) {
                openSettings()
            }
            dismiss()
        }
        .controlSize(.small)
        .disabled(disabled)
        .help(disabled ? "Load an episode or try Rooftop Signal first to open the Export sheet" : title)

        if prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

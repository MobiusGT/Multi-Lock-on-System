import Foundation

// MARK: - 12-19b Verified Keyboard Shortcuts Catalog
//
// Every entry mirrors a binding that exists in the app today: `App.swift` menu commands, the
// `ReviewKey` monitor (Flagged Review, STT Compare, Sub Compare, Timing Fixer), `TheaterQCKey`,
// `KaraokeTimingKey`, view-level `.keyboardShortcut`/`.onKeyPress` handlers (Capture & Queue, Flagged Review, Karaoke,
// `VideoCropOverlay`) and `MagneticTimelineView` drag modifiers. Update an entry whenever its binding changes.

/// Where a shortcut works. `.global` works from every workspace.
public enum ShortcutScope: String, CaseIterable, Identifiable, Codable, Sendable {
    case global
    case captureQueue
    case bitmapSubs
    case flaggedReview
    case sttCompare
    case presetsGlossary
    case subCompare
    case timingFixer
    case aiDrafts
    case karaoke
    case theaterQC

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .global: "Everywhere"
        case .captureQueue: "Capture & Queue"
        case .bitmapSubs: "Bitmap Subs"
        case .flaggedReview: "Flagged Review"
        case .sttCompare: "Sub Review"
        case .presetsGlossary: "Presets & Glossary"
        case .subCompare: "Sub Compare"
        case .timingFixer: "Timing Fixer"
        case .aiDrafts: "AI Drafts"
        case .karaoke: "Karaoke"
        case .theaterQC: "Theater QC"
        }
    }
}

public enum ShortcutCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case navigation
    case pipelineAndFiles
    case reviewAndTriage
    case playbackAndWaveform
    case timelineAndCrop
    case theaterQC
    case editingAndTools

    public var id: String { rawValue }

    /// Section heading.
    public var title: String {
        switch self {
        case .navigation: "Navigation"
        case .pipelineAndFiles: "Pipeline & Files"
        case .reviewAndTriage: "Review & Triage"
        case .playbackAndWaveform: "Playback & Waveform"
        case .timelineAndCrop: "Timeline & Crop"
        case .theaterQC: "Theater QC"
        case .editingAndTools: "Editing & Tools"
        }
    }

    /// Filter chip label.
    public var chipTitle: String {
        switch self {
        case .navigation: "Navigation"
        case .pipelineAndFiles: "Pipeline & Files"
        case .reviewAndTriage: "Review"
        case .playbackAndWaveform: "Playback"
        case .timelineAndCrop: "Timeline"
        case .theaterQC: "Theater QC"
        case .editingAndTools: "Editing"
        }
    }

    public var symbol: String {
        switch self {
        case .navigation: "sidebar.left"
        case .pipelineAndFiles: "film.stack"
        case .reviewAndTriage: "checklist.checked"
        case .playbackAndWaveform: "waveform"
        case .timelineAndCrop: "timeline.selection"
        case .theaterQC: "theatermasks"
        case .editingAndTools: "pencil.and.list.clipboard"
        }
    }
}

public struct ShortcutEntry: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    /// Modifiers in Apple order (⌃ ⌥ ⇧ ⌘), then the key: `["⌥", "⌘", "K"]`, `["⇧", "Space"]`.
    public let keyCaps: [String]
    public let category: ShortcutCategory
    public let scopes: [ShortcutScope]

    public init(
        id: String,
        title: String,
        detail: String,
        keyCaps: [String],
        category: ShortcutCategory,
        scopes: [ShortcutScope] = [.global]
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.keyCaps = keyCaps
        self.category = category
        self.scopes = scopes
    }

    public var isGlobal: Bool { scopes.contains(.global) }

    /// Compact combo for tooltips and VoiceOver, such as `⌥⌘K` or `⇧ Space`.
    public var keyComboText: String {
        let modifiers = keyCaps.filter(KeyboardShortcutsCatalog.modifierSymbols.contains)
        let keys = keyCaps.filter { !KeyboardShortcutsCatalog.modifierSymbols.contains($0) }
        let key = keys.joined(separator: " ")
        guard !modifiers.isEmpty else { return key }
        let prefix = modifiers.joined()
        return key.count > 1 ? "\(prefix) \(key)" : prefix + key
    }

    /// Spoken combo, such as `Option Command K`.
    public var spokenKeyCombo: String {
        keyCaps.map { KeyboardShortcutsCatalog.spokenNames[$0] ?? $0 }.joined(separator: " ")
    }
}

public enum KeyboardShortcutsCatalog {
    static let modifierSymbols: Set<String> = ["⌃", "⌥", "⇧", "⌘"]
    private static let modifierOrder: [Character] = ["⌃", "⌥", "⇧", "⌘"]

    static let spokenNames: [String: String] = [
        "⌘": "Command", "⇧": "Shift", "⌥": "Option", "⌃": "Control",
        "←": "Left Arrow", "→": "Right Arrow", "↑": "Up Arrow", "↓": "Down Arrow",
        "⌫": "Delete", "Esc": "Escape", "1–4": "1 to 4", ",": "Comma", ".": "Period",
        "[": "Left Bracket", "]": "Right Bracket", "?": "Question Mark",
    ]

    /// Plain words a key cap answers to in search.
    private static let keyAliases: [String: [String]] = [
        "⌘": ["command", "cmd"],
        "⇧": ["shift"],
        "⌥": ["option", "opt", "alt"],
        "⌃": ["control", "ctrl"],
        "Space": ["space", "spacebar"],
        "Esc": ["escape", "esc"],
        "Return": ["return", "enter", "↩"],
        "⌫": ["delete", "backspace"],
        "Tab": ["tab"],
        "←": ["left", "arrow"],
        "→": ["right", "arrow"],
        "↑": ["up", "arrow"],
        "↓": ["down", "arrow"],
        "Arrow Keys": ["arrow", "arrows", "←", "→", "↑", "↓"],
        "Drag": ["drag", "mouse"],
        "1–4": ["1", "2", "3", "4", "digit", "number"],
        ",": ["comma"],
        ".": ["period", "dot"],
        "[": ["left", "bracket"],
        "]": ["right", "bracket"],
        "?": ["question", "help", "shift /", "⇧/"],
    ]

    private static let reviewTabs: [ShortcutScope] = [.flaggedReview, .sttCompare, .subCompare, .timingFixer]
    private static let cueTabs: [ShortcutScope] = [.flaggedReview, .sttCompare]
    private static let timelineTabs: [ShortcutScope] = [.subCompare, .timingFixer, .karaoke]

    public static let allEntries: [ShortcutEntry] = navigation + pipelineAndFiles + reviewAndTriage
        + playbackAndWaveform + timelineAndCrop + theaterQC + editingAndTools

    public static func duplicateGlobalShortcuts() -> [String] {
        Dictionary(grouping: allEntries.filter(\.isGlobal)) { normalizedCombo($0.keyComboText.uppercased()) }
            .compactMap { $0.value.count > 1 ? $0.key : nil }
            .sorted()
    }

    // MARK: Navigation (`App.swift` View and Help menus, Settings scene, sidebar and inspector commands)

    private static let navigation: [ShortcutEntry] = {
        let tabs: [(String, String, String)] = [
            ("capture-queue", "Capture & Queue", "1"), ("bitmap-subs", "Bitmap Subs", "2"),
            ("flagged-review", "Flagged Review", "3"), ("stt-compare", "Sub Review", "4"),
            ("presets-glossary", "Presets & Glossary", "5"), ("sub-compare", "Sub Compare", "6"),
            ("timing-fixer", "Timing Fixer", "7"), ("ai-drafts", "AI Drafts", "8"), ("karaoke", "Karaoke", "9"),
        ]
        return tabs.map { id, title, key in
            ShortcutEntry(
                id: "view.\(id)", title: "Go to \(title)", detail: "Open the \(title) workspace.",
                keyCaps: ["⌘", key], category: .navigation
            )
        } + [
            ShortcutEntry(
                id: "view.toggle-sidebar", title: "Show or Hide Sidebar", detail: "Collapse or reveal the workspace sidebar.",
                keyCaps: ["⌃", "⌘", "S"], category: .navigation
            ),
            ShortcutEntry(
                id: "view.toggle-inspector", title: "Show or Hide Inspector", detail: "Collapse or reveal the inspector.",
                keyCaps: ["⌃", "⌘", "I"], category: .navigation
            ),
            ShortcutEntry(
                id: "view.bigger", title: "Bigger Text", detail: "Increase the workspace text size.",
                keyCaps: ["⌘", "+"], category: .navigation
            ),
            ShortcutEntry(
                id: "view.smaller", title: "Smaller Text", detail: "Decrease the workspace text size.",
                keyCaps: ["⌘", "-"], category: .navigation
            ),
            ShortcutEntry(
                id: "view.actual-size", title: "Actual Size", detail: "Reset the workspace text size.",
                keyCaps: ["⌘", "0"], category: .navigation
            ),
            ShortcutEntry(
                id: "app.settings", title: "Settings…", detail: "Open Dependencies, Engines and Appearance settings.",
                keyCaps: ["⌘", ","], category: .navigation
            ),
            ShortcutEntry(
                id: "view.command-palette", title: "Open Command Palette",
                detail: "Search workspaces and run commands for the current selection.",
                keyCaps: ["⌘", "K"], category: .navigation
            ),
            ShortcutEntry(
                id: "help.keyboard-shortcuts", title: "Keyboard Shortcuts…",
                detail: "Open this searchable list of every shortcut.",
                keyCaps: ["⌘", "/"], category: .navigation
            ),
            ShortcutEntry(
                id: "help.cheat-sheet", title: "Show or Hide Keyboard Shortcuts",
                detail: "Open or close this list while no text is being edited.",
                keyCaps: ["?"], category: .navigation
            ),
        ]
    }()

    // MARK: Pipeline & Files (`App.swift` File and Pipeline menus, Capture & Queue toolbar, Karaoke toolbar)

    private static let pipelineAndFiles: [ShortcutEntry] = [
        ShortcutEntry(
            id: "file.new-project", title: "New Project", detail: "Start with an empty workspace.",
            keyCaps: ["⌘", "N"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "file.open-project", title: "Open Project…", detail: "Verify and open a .stts file.",
            keyCaps: ["⌥", "⌘", "O"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "file.save-project", title: "Save Project", detail: "Save every episode in the current project.",
            keyCaps: ["⌘", "S"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "file.save-project-as", title: "Save Project As…", detail: "Save the workspace to another .stts file.",
            keyCaps: ["⇧", "⌘", "S"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "file.import-project", title: "Import Project…", detail: "Add episodes from a .stts file as new copies.",
            keyCaps: ["⇧", "⌘", "I"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "view.previous-episode", title: "Previous Episode", detail: "Switch to the preceding episode in queue order.",
            keyCaps: ["⌃", "⌘", "["], category: .navigation
        ),
        ShortcutEntry(
            id: "view.next-episode", title: "Next Episode", detail: "Switch to the following episode in queue order.",
            keyCaps: ["⌃", "⌘", "]"], category: .navigation
        ),
        ShortcutEntry(
            id: "file.add-video", title: "Add Video…", detail: "Choose video or subtitle files to add to the Queue.",
            keyCaps: ["⌘", "O"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "file.add-folder", title: "Add Folder…", detail: "Scan a folder to batch-import videos, VobSub pairs and DVD titles.",
            keyCaps: ["⇧", "⌘", "O"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "file.export", title: "Export…", detail: "Export .srt, styled .ass and optional release notes.",
            keyCaps: ["⌘", "E"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "file.save-preset", title: "Save Show Preset",
            detail: "Save the name, the Show Glossary and every other edit of the Show Preset.",
            keyCaps: ["⌥", "⌘", "S"], category: .pipelineAndFiles, scopes: [.presetsGlossary]
        ),
        ShortcutEntry(
            id: "file.checkpoints", title: "Checkpoints & Diff…",
            detail: "Save, compare and selectively restore Episode Checkpoints.",
            keyCaps: ["⌥", "⌘", "K"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "pipeline.extract", title: "Extract Selected Job", detail: "Run the pipeline for the selected job, reusing valid cached stages.",
            keyCaps: ["⌘", "R"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "pipeline.run-batch", title: "Run Batch Queue", detail: "Extract every queued job in order.",
            keyCaps: ["⇧", "⌘", "R"], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "pipeline.stop", title: "Stop Extraction", detail: "Stop the running extraction or batch cleanly.",
            keyCaps: ["⌘", "."], category: .pipelineAndFiles
        ),
        ShortcutEntry(
            id: "capture.season-panel", title: "Show or Hide Season Panel",
            detail: "Toggle Consistency Drift and the Progress Matrix for the season.",
            keyCaps: ["⇧", "⌘", "L"], category: .pipelineAndFiles, scopes: [.captureQueue]
        ),
        ShortcutEntry(
            id: "karaoke.export", title: "Export Karaoke .ass…", detail: "Export the standalone karaoke .ass script.",
            keyCaps: ["⌥", "⌘", "E"], category: .pipelineAndFiles, scopes: [.karaoke]
        ),
    ]

    // MARK: Review & Triage (`ReviewKey`, Flagged Review arrows and Verify & Next, Cue and Sub Compare menus)

    private static let reviewAndTriage: [ShortcutEntry] = [
        ShortcutEntry(
            id: "review.next", title: "Next Cue", detail: "Select the next cue or line. Works while no text editor is focused.",
            keyCaps: ["J"], category: .reviewAndTriage, scopes: reviewTabs
        ),
        ShortcutEntry(
            id: "review.previous", title: "Previous Cue", detail: "Select the previous cue or line.",
            keyCaps: ["K"], category: .reviewAndTriage, scopes: reviewTabs
        ),
        ShortcutEntry(
            id: "review.next-command", title: "Next Cue", detail: "Same as J.",
            keyCaps: ["⌘", "↓"], category: .reviewAndTriage, scopes: reviewTabs
        ),
        ShortcutEntry(
            id: "review.previous-command", title: "Previous Cue", detail: "Same as K.",
            keyCaps: ["⌘", "↑"], category: .reviewAndTriage, scopes: reviewTabs
        ),
        ShortcutEntry(
            id: "flagged.next-arrow", title: "Next Flagged Cue", detail: "Move down the flagged list.",
            keyCaps: ["↓"], category: .reviewAndTriage, scopes: [.flaggedReview]
        ),
        ShortcutEntry(
            id: "flagged.previous-arrow", title: "Previous Flagged Cue", detail: "Move up the flagged list.",
            keyCaps: ["↑"], category: .reviewAndTriage, scopes: [.flaggedReview]
        ),
        ShortcutEntry(
            id: "review.approve-text", title: "Approve Text", detail: "Approve the selected line’s text without editing it.",
            keyCaps: ["T"], category: .reviewAndTriage, scopes: [.flaggedReview, .sttCompare, .subCompare]
        ),
        ShortcutEntry(
            id: "review.approve-timing", title: "Approve Timing", detail: "Approve the selected line’s timing without editing it.",
            keyCaps: ["M"], category: .reviewAndTriage, scopes: reviewTabs
        ),
        ShortcutEntry(
            id: "review.bookmark", title: "Bookmark Line", detail: "Bookmark the selected line to revisit later, or remove the bookmark.",
            keyCaps: ["B"], category: .reviewAndTriage, scopes: reviewTabs
        ),
        ShortcutEntry(
            id: "review.edit", title: "Edit Cue Text", detail: "Type in the text of the selected line. Classic opens it in its row.",
            keyCaps: ["Return"], category: .reviewAndTriage, scopes: [.flaggedReview, .sttCompare, .subCompare]
        ),
        ShortcutEntry(
            id: "review.verify-next", title: "Verify & Next", detail: "Verify the selected cue and move to the next one.",
            keyCaps: ["⌘", "Return"], category: .reviewAndTriage, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "cue.mark-noise", title: "Mark as Noise", detail: "Exclude a false detection or source sign from export, and from new episodes of a linked Show Preset.",
            keyCaps: ["⇧", "⌘", "N"], category: .reviewAndTriage, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "subcompare.pick-track", title: "Pick Track 1–4", detail: "Use track 1–4 for the selected line’s Master text.",
            keyCaps: ["1–4"], category: .reviewAndTriage, scopes: [.subCompare]
        ),
        ShortcutEntry(
            id: "subcompare.pick-track-option", title: "Pick Track 1–4", detail: "Same as 1–4 with Option held.",
            keyCaps: ["⌥", "1–4"], category: .reviewAndTriage, scopes: [.subCompare]
        ),
        ShortcutEntry(
            id: "subcompare.next-conflict", title: "Next Conflict", detail: "Jump to the next disagreeing or missing line and seek the video.",
            keyCaps: ["⌥", "⌘", "↓"], category: .reviewAndTriage, scopes: [.subCompare]
        ),
        ShortcutEntry(
            id: "subcompare.previous-conflict", title: "Previous Conflict",
            detail: "Jump to the previous disagreeing or missing line and seek the video.",
            keyCaps: ["⌥", "⌘", "↑"], category: .reviewAndTriage, scopes: [.subCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.next-mismatch", title: "Next Mismatch", detail: "Jump to the next line whose transcript means something else.",
            keyCaps: ["⌥", "⌘", "↓"], category: .reviewAndTriage, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.previous-mismatch", title: "Previous Mismatch",
            detail: "Jump to the previous line whose transcript means something else.",
            keyCaps: ["⌥", "⌘", "↑"], category: .reviewAndTriage, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.move-up", title: "Move Line Up", detail: "Move the selected line up in the list without changing its times.",
            keyCaps: ["⌥", "⌘", "["], category: .reviewAndTriage, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.move-down", title: "Move Line Down", detail: "Move the selected line down in the list without changing its times.",
            keyCaps: ["⌥", "⌘", "]"], category: .reviewAndTriage, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.previous-frame", title: "Previous Line in Gallery", detail: "Show the line before in Gallery or in the full frame.",
            keyCaps: ["←"], category: .reviewAndTriage, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.next-frame", title: "Next Line in Gallery", detail: "Show the next line in Gallery or in the full frame.",
            keyCaps: ["→"], category: .reviewAndTriage, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.classic-next", title: "Next Line in Classic", detail: "Show the next line in the video, the waveform and the editor of Classic.",
            keyCaps: ["↓"], category: .reviewAndTriage, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.classic-previous", title: "Previous Line in Classic", detail: "Show the line before in the video, the waveform and the editor of Classic.",
            keyCaps: ["↑"], category: .reviewAndTriage, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.back-one-frame", title: "Back One Video Frame", detail: "Step the paused video in Gallery or Classic one frame back.",
            keyCaps: [","], category: .playbackAndWaveform, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.forward-one-frame", title: "Forward One Video Frame", detail: "Step the paused video in Gallery or Classic one frame forward.",
            keyCaps: ["."], category: .playbackAndWaveform, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.start-at-frame", title: "Set Start to Video Frame", detail: "Start the line at the frame that the video in Gallery, Classic or the full frame shows.",
            keyCaps: ["["], category: .playbackAndWaveform, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "sttcompare.end-at-frame", title: "Set End to Video Frame", detail: "End the line with the frame that the video in Gallery, Classic or the full frame shows.",
            keyCaps: ["]"], category: .playbackAndWaveform, scopes: [.sttCompare]
        ),
    ]

    // MARK: Playback & Waveform (`ReviewKey` play keys, Cue menu, Timing Fixer A/B)

    private static let playbackAndWaveform: [ShortcutEntry] = [
        ShortcutEntry(
            id: "sttcompare.spectrogram", title: "Show / Hide Spectrogram", detail: "Show or hide the frequencies of the sound of a line in Sub Review.",
            keyCaps: ["⌥", "⌘", "G"], category: .playbackAndWaveform, scopes: [.sttCompare]
        ),
        ShortcutEntry(
            id: "review.preview", title: "Preview Cue", detail: "Play the selected cue with 1.5 s pre-roll, or stop it. In Gallery and Classic of Sub Review, play or pause the video.",
            keyCaps: ["Space"], category: .playbackAndWaveform, scopes: [.flaggedReview, .sttCompare, .timingFixer]
        ),
        ShortcutEntry(
            id: "cue.play-audio", title: "Play / Pause Cue Audio", detail: "Play or pause the selected cue’s audio clip.",
            keyCaps: ["⌥", "Space"], category: .playbackAndWaveform, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "subcompare.play-audio", title: "Play Audio Clip", detail: "Play or pause the selected line’s audio only.",
            keyCaps: ["Space"], category: .playbackAndWaveform, scopes: [.subCompare]
        ),
        ShortcutEntry(
            id: "subcompare.play-section", title: "Play Audio & Video Section",
            detail: "Play or pause the selected line’s section with video and audio.",
            keyCaps: ["⇧", "Space"], category: .playbackAndWaveform, scopes: [.subCompare]
        ),
        ShortcutEntry(
            id: "timingfixer.ab", title: "Toggle Original/Suggested", detail: "Switch the preview between Original and Suggested timing.",
            keyCaps: ["A"], category: .playbackAndWaveform, scopes: [.timingFixer]
        ),
        // 19k: `KaraokeTimingKey`, for the line whose sound is open on the Karaoke page.
        ShortcutEntry(
            id: "karaoke.tap", title: "Tap Timing", detail: "Play the line and time its syllables: hold Space while a syllable is sung. Return keeps the take, Esc drops it.",
            keyCaps: ["T"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.tap-syllable", title: "Time a Syllable", detail: "While Tap Timing records: press when the syllable starts and let go when it ends.",
            keyCaps: ["Space"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.tap-back", title: "Take Back a Tap", detail: "While Tap Timing records: time the last syllable again.",
            keyCaps: ["⌫"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.play-syllable", title: "Play Syllable", detail: "Play the chosen syllable at the chosen speed.",
            keyCaps: ["S"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.play-line", title: "Play Karaoke Line", detail: "Play all of the line at the chosen speed.",
            keyCaps: ["R"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.play-before", title: "Play Before Divider", detail: "Play the 300 ms before the start of the chosen syllable.",
            keyCaps: ["Q"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.play-after", title: "Play After Divider", detail: "Play the 300 ms after the start of the chosen syllable.",
            keyCaps: ["W"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.previous-syllable", title: "Previous Syllable", detail: "Choose the syllable before this one.",
            keyCaps: ["Z"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.next-syllable", title: "Next Syllable", detail: "Choose the syllable after this one.",
            keyCaps: ["X"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.scroll-left", title: "Scroll Sound Left", detail: "Show the sound before what is in view.",
            keyCaps: ["A"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.scroll-right", title: "Scroll Sound Right", detail: "Show the sound after what is in view.",
            keyCaps: ["F"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.nudge-back", title: "Divider 10 ms Earlier", detail: "Move the start of the chosen syllable. With ⇧ it moves 50 ms.",
            keyCaps: ["←"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.nudge-forward", title: "Divider 10 ms Later", detail: "Move the start of the chosen syllable. With ⇧ it moves 50 ms.",
            keyCaps: ["→"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.nudge-back-more", title: "Divider 50 ms Earlier", detail: "Move the start of the chosen syllable in a larger step.",
            keyCaps: ["⇧", "←"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.nudge-forward-more", title: "Divider 50 ms Later", detail: "Move the start of the chosen syllable in a larger step.",
            keyCaps: ["⇧", "→"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.next-line", title: "Keep and Next Line", detail: "Keep the changes, open the next line and play it. Return does the same.",
            keyCaps: ["G"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "karaoke.previous-line", title: "Previous Karaoke Line", detail: "Keep the changes and open the line before this one. ⇧Return does the same.",
            keyCaps: ["⇧", "G"], category: .playbackAndWaveform, scopes: [.karaoke]
        ),
    ]

    // MARK: Timeline & Crop (`MagneticTimelineView`, Capture & Queue frame canvas, `VideoCropOverlay`)

    private static let timelineAndCrop: [ShortcutEntry] = [
        ShortcutEntry(
            id: "timeline.bypass-snap", title: "Bypass Snapping", detail: "Hold Option while dragging a cue edge to skip magnetic snapping.",
            keyCaps: ["⌥", "Drag"], category: .timelineAndCrop, scopes: timelineTabs
        ),
        ShortcutEntry(
            id: "timeline.chained-trim", title: "Chained Trim", detail: "Shift-drag a shared boundary to trim both neighboring cues.",
            keyCaps: ["⇧", "Drag"], category: .timelineAndCrop, scopes: timelineTabs
        ),
        ShortcutEntry(
            id: "capture.step-frame-back", title: "Previous Frame", detail: "Step one frame back on the focused video frame canvas.",
            keyCaps: ["←"], category: .timelineAndCrop, scopes: [.captureQueue]
        ),
        ShortcutEntry(
            id: "capture.step-frame-forward", title: "Next Frame", detail: "Step one frame forward on the focused video frame canvas.",
            keyCaps: ["→"], category: .timelineAndCrop, scopes: [.captureQueue]
        ),
        ShortcutEntry(
            id: "capture.step-second-back", title: "Back 1 Second", detail: "Step one second back on the focused video frame canvas.",
            keyCaps: ["⇧", "←"], category: .timelineAndCrop, scopes: [.captureQueue]
        ),
        ShortcutEntry(
            id: "capture.step-second-forward", title: "Forward 1 Second", detail: "Step one second forward on the focused video frame canvas.",
            keyCaps: ["⇧", "→"], category: .timelineAndCrop, scopes: [.captureQueue]
        ),
        ShortcutEntry(
            id: "crop.nudge", title: "Nudge Zone or Mask", detail: "Move the selected Zone or Exclusion Mask by 4 px.",
            keyCaps: ["Arrow Keys"], category: .timelineAndCrop, scopes: [.captureQueue]
        ),
        ShortcutEntry(
            id: "crop.nudge-large", title: "Nudge Zone or Mask 16 px", detail: "Move the selected Zone or Exclusion Mask by 16 px.",
            keyCaps: ["⇧", "Arrow Keys"], category: .timelineAndCrop, scopes: [.captureQueue]
        ),
        ShortcutEntry(
            id: "crop.resize", title: "Resize Zone or Mask", detail: "Resize the selected Zone or Exclusion Mask by 4 px (16 px with Shift).",
            keyCaps: ["⌥", "Arrow Keys"], category: .timelineAndCrop, scopes: [.captureQueue]
        ),
        ShortcutEntry(
            id: "crop.next-region", title: "Next Zone or Mask", detail: "Select the next Zone or Exclusion Mask. Shift-Tab goes back.",
            keyCaps: ["Tab"], category: .timelineAndCrop, scopes: [.captureQueue]
        ),
    ]

    // MARK: Theater QC (`App.swift` View menu, `TheaterQCKey`, note composer)

    private static let theaterQC: [ShortcutEntry] = [
        ShortcutEntry(
            id: "theater.open", title: "Theater QC Mode…", detail: "Open distraction-free Theater QC for the current episode or session.",
            keyCaps: ["⌃", "⌘", "T"], category: .theaterQC
        ),
        ShortcutEntry(
            id: "theater.play", title: "Play / Pause", detail: "Play or pause Theater QC playback.",
            keyCaps: ["Space"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.back", title: "Back 5 Seconds", detail: "Jump 5 seconds back.",
            keyCaps: ["←"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.forward", title: "Forward 5 Seconds", detail: "Jump 5 seconds forward.",
            keyCaps: ["→"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.back-shift", title: "Back 5 Seconds", detail: "Same as ←.",
            keyCaps: ["⇧", "←"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.forward-shift", title: "Forward 5 Seconds", detail: "Same as →.",
            keyCaps: ["⇧", "→"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.previous-frame", title: "Previous Frame", detail: "Step one frame back.",
            keyCaps: [","], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.next-frame", title: "Next Frame", detail: "Step one frame forward.",
            keyCaps: ["."], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.previous-frame-option", title: "Previous Frame", detail: "Same as the comma key.",
            keyCaps: ["⌥", "←"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.next-frame-option", title: "Next Frame", detail: "Same as the period key.",
            keyCaps: ["⌥", "→"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.flip", title: "Flip Track", detail: "Flip the live subtitles between Slot A and Slot B.",
            keyCaps: ["A"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.flip-tab", title: "Flip Track", detail: "Same as A.",
            keyCaps: ["Tab"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.subtitles", title: "Show or Hide Subtitles", detail: "Toggle the live subtitles.",
            keyCaps: ["S"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.log-note", title: "Log QC Note", detail: "Pause and log a timestamped QC note with a frame grab.",
            keyCaps: ["N"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.save-note", title: "Save Note", detail: "Save the note in the composer and bookmark its cue.",
            keyCaps: ["Return"], category: .theaterQC, scopes: [.theaterQC]
        ),
        ShortcutEntry(
            id: "theater.escape", title: "Close Composer or Theater", detail: "Discard the open note, or close Theater QC Mode.",
            keyCaps: ["Esc"], category: .theaterQC, scopes: [.theaterQC]
        ),
    ]

    // MARK: Editing & Tools (`App.swift` Edit and Cue menus, toolbar search, Karaoke, full-frame sheets)

    private static let editingAndTools: [ShortcutEntry] = [
        ShortcutEntry(
            id: "edit.undo", title: "Undo", detail: "Undo the last edit, approval, fix or restore.",
            keyCaps: ["⌘", "Z"], category: .editingAndTools
        ),
        ShortcutEntry(
            id: "edit.redo", title: "Redo", detail: "Redo the last undone change.",
            keyCaps: ["⇧", "⌘", "Z"], category: .editingAndTools
        ),
        ShortcutEntry(
            id: "edit.find-replace", title: "Find and Replace…", detail: "Replace a word or name in every cue at once, with a preview. Also in Theater QC.",
            keyCaps: ["⌥", "⌘", "F"], category: .editingAndTools
        ),
        ShortcutEntry(
            id: "edit.search", title: "Search Cues & Tracks", detail: "Focus the toolbar search across OCR text and every STT track.",
            keyCaps: ["⌘", "F"], category: .editingAndTools, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "cue.italic", title: "Toggle Italic", detail: "Italicize the selected cue, or remove italics.",
            keyCaps: ["⌘", "I"], category: .editingAndTools, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "cue.top-zone", title: "Toggle Top Zone (\\an8)", detail: "Move the selected cue to the Top zone, or back.",
            keyCaps: ["⇧", "⌘", "T"], category: .editingAndTools, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "cue.dual-speaker", title: "Toggle Dual Speaker", detail: "Mark the selected cue as two speakers, or one.",
            keyCaps: ["⇧", "⌘", "D"], category: .editingAndTools, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "cue.split", title: "Split Cue", detail: "Divide the selected cue into two cues at its midpoint.",
            keyCaps: ["⌥", "⇧", "⌘", "S"], category: .editingAndTools, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "cue.combine", title: "Combine with Next",
            detail: "Keep the selected cue's text and extend it through the next cue, or combine every line you picked with ⇧-click or ⌘-click.",
            keyCaps: ["⌥", "⌘", "M"], category: .editingAndTools, scopes: [.flaggedReview, .sttCompare, .subCompare]
        ),
        ShortcutEntry(
            id: "cue.delete", title: "Delete Cue", detail: "Delete the selected cue. Undo with ⌘Z.",
            keyCaps: ["⌘", "⌫"], category: .editingAndTools, scopes: cueTabs
        ),
        ShortcutEntry(
            id: "cue.polish", title: "Polish Line…", detail: "Open the Single-Line AI Dialogue Polisher for the selected line.",
            keyCaps: ["⇧", "⌘", "P"], category: .editingAndTools, scopes: [.flaggedReview, .sttCompare, .subCompare]
        ),
        ShortcutEntry(
            id: "karaoke.align", title: "Align & Synthesize", detail: "Detect TV or Full lyrics and synthesize \\k or \\kf karaoke.",
            keyCaps: ["⌘", "Return"], category: .editingAndTools, scopes: [.karaoke]
        ),
        ShortcutEntry(
            id: "review.close-frame", title: "Close Full-Frame Preview", detail: "Close the full-frame preview sheet, or clear a selection of several lines in Sub Review.",
            keyCaps: ["Esc"], category: .editingAndTools, scopes: cueTabs
        ),
    ]

    // MARK: - Filtering

    /// Case-insensitive search over title, detail, key caps (symbols and plain words such as `option`, `shift`,
    /// `command`, `space` or `escape`), workspaces and category. Every word of the query must match.
    ///
    /// With `activeScope`, results keep only global entries and that workspace's entries unless
    /// `includeOtherScopes` is true; either way that workspace's entries come first, then global ones,
    /// each in catalog order. `category` nil keeps every category.
    public static func filtered(
        query: String,
        activeScope: ShortcutScope?,
        category: ShortcutCategory?,
        includeOtherScopes: Bool = false,
        in entries: [ShortcutEntry] = allEntries
    ) -> [ShortcutEntry] {
        let tokens = searchTokens(query)
        let phrase = normalizedCombo(query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        let matches = entries.filter { entry in
            if let activeScope, !includeOtherScopes, !entry.isGlobal, !entry.scopes.contains(activeScope) { return false }
            if let category, entry.category != category { return false }
            guard !tokens.isEmpty else { return true }
            let haystack = searchText(for: entry)
            return haystack.contains(phrase) || tokens.allSatisfy(haystack.contains)
        }
        guard let activeScope, activeScope != .global else { return matches }
        func rank(_ entry: ShortcutEntry) -> Int {
            entry.scopes.contains(activeScope) ? 0 : (entry.isGlobal ? 1 : 2)
        }
        return matches.enumerated()
            .sorted { lhs, rhs in
                let (left, right) = (rank(lhs.element), rank(rhs.element))
                return left == right ? lhs.offset < rhs.offset : left < right
            }
            .map(\.element)
    }

    static func searchText(for entry: ShortcutEntry) -> String {
        var parts = [entry.title, entry.detail, entry.keyCaps.joined(), entry.keyCaps.joined(separator: " "), entry.keyComboText,
                     entry.spokenKeyCombo, entry.category.title, entry.category.chipTitle]
        parts += entry.keyCaps.flatMap { keyAliases[$0] ?? [] }
        parts += entry.scopes.map(\.title)
        return parts.joined(separator: "\n").lowercased()
    }

    /// Splits on whitespace and `+`, and puts modifier symbols in Apple order so `⌘⌥k` finds `⌥⌘K`.
    static func searchTokens(_ query: String) -> [String] {
        query.lowercased()
            .split { $0.isWhitespace || $0 == "+" }
            .map { normalizedCombo(String($0)) }
            .filter { !$0.isEmpty }
    }

    private static func normalizedCombo(_ token: String) -> String {
        let modifiers = token.filter(modifierOrder.contains)
        guard !modifiers.isEmpty else { return token }
        let ordered = modifierOrder.filter(modifiers.contains)
        return String(ordered) + token.filter { !modifierOrder.contains($0) }
    }
}

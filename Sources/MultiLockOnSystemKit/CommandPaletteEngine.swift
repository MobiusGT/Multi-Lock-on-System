import Foundation

public enum CommandPaletteCategory: String, CaseIterable, Sendable, Hashable, Identifiable {
    case navigation, reviewAndEdit, inspectionAndQC, translationAndAI, masteringAndExport, projectAndUtilities
    public var id: Self { self }
}

public enum CommandPaletteCommandID: String, CaseIterable, Sendable, Hashable, Identifiable {
    case captureQueue = "view.capture-queue"
    case bitmapSubs = "view.bitmap-subs"
    case flaggedReview = "view.flagged-review"
    case sttCompare = "view.stt-compare"
    case presetsGlossary = "view.presets-glossary"
    case subCompare = "view.sub-compare"
    case timingFixer = "view.timing-fixer"
    case aiDrafts = "view.ai-drafts"
    case karaoke = "view.karaoke"
    case popOutMonitor, theaterQC = "theater.open", keyboardShortcuts = "help.keyboard-shortcuts"
    case findReplace = "edit.find-replace", checkpoints = "file.checkpoints"
    case smartRewrap, qcFixIt, splitCue, contextRail, onionSkin, textLock, timingLock, translatorNote
    case undo = "edit.undo", redo = "edit.redo"
    case sourcePreFlight, coverage, renderedQC, reextractSelection, engineShootout, vocalShootout
    case rawSigns, translateCC, translateForeignSubs, translateUsingTranscript
    case export = "file.export", seasonAutoMaster, exportCSV, exportXLSX, importSpreadsheet
    case newProject = "file.new-project"
    case openProject = "file.open-project"
    case saveProject = "file.save-project"
    case saveProjectAs = "file.save-project-as"
    case importProject = "file.import-project"
    case previousEpisode = "view.previous-episode"
    case nextEpisode = "view.next-episode"
    case exportArchive, restoreArchive, sampleProject, relinkMedia
    case onboardingWelcome, mlsFieldGuide, resetOnboardingTips

    public var id: Self { self }

    /// Mode links show the shortcut for their host workspace, never a second binding.
    public var shortcut: ShortcutEntry? {
        switch self {
        case .translateCC, .translateForeignSubs: Self.aiDrafts.shortcut
        default: Self.shortcuts[rawValue]
        }
    }

    private static let shortcuts = Dictionary(uniqueKeysWithValues: KeyboardShortcutsCatalog.allEntries.map { ($0.id, $0) })
}

public struct CommandPaletteContext: Sendable, Hashable {
    public var activeWorkspace: ShortcutScope
    public var hasActiveJob, hasVideoSource, hasCues, hasSelectedCue, hasActiveSubCompare: Bool
    public var hasSeasonJobs, hasMissingMedia, isTheaterQCActive, isPopOutMonitorOpen: Bool
    public var canUndo, canRedo, isBusyExporting: Bool
    public var episodeCount = 0
    public var hasInlinePlayer = false
    public var hasTimingFixerCues = false
    public var hasSignSource = false
    public var isTranslating = false
    /// 20s: some episode has a video for Theater QC, also one without lines.
    public var hasTheaterQCVideo = false

    public init(
        activeWorkspace: ShortcutScope = .captureQueue, hasActiveJob: Bool = false,
        hasVideoSource: Bool = false, hasCues: Bool = false, hasSelectedCue: Bool = false,
        hasActiveSubCompare: Bool = false, hasSeasonJobs: Bool = false, hasMissingMedia: Bool = false,
        isTheaterQCActive: Bool = false, isPopOutMonitorOpen: Bool = false, canUndo: Bool = false,
        canRedo: Bool = false, isBusyExporting: Bool = false
    ) {
        self.activeWorkspace = activeWorkspace
        self.hasActiveJob = hasActiveJob
        self.hasVideoSource = hasVideoSource
        self.hasCues = hasCues
        self.hasSelectedCue = hasSelectedCue
        self.hasActiveSubCompare = hasActiveSubCompare
        self.hasSeasonJobs = hasSeasonJobs
        self.hasMissingMedia = hasMissingMedia
        self.isTheaterQCActive = isTheaterQCActive
        self.isPopOutMonitorOpen = isPopOutMonitorOpen
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.isBusyExporting = isBusyExporting
    }
}

public enum CommandPaletteAvailability: Sendable, Hashable {
    case available
    case unavailable(reason: String)
}

public struct CommandPaletteItem: Sendable, Hashable, Identifiable {
    public let id: CommandPaletteCommandID
    public let title: String
    public let subtitle: String
    public let category: CommandPaletteCategory
    public var shortcutDisplay: String? { id.shortcut?.keyComboText }
    public let keywords: [String]
    public let availability: CommandPaletteAvailability
}

public struct CommandPaletteMatch: Sendable, Hashable, Identifiable {
    public let item: CommandPaletteItem
    public var id: CommandPaletteCommandID { item.id }
    public let matchScore: Int
    public let matchedTitleRanges: [Range<String.Index>]
}

public enum CommandPaletteEngine {
    public typealias ID = CommandPaletteCommandID

    public static func availability(for id: ID, context c: CommandPaletteContext) -> CommandPaletteAvailability {
        let job: CommandPaletteAvailability = c.hasActiveJob ? .available : .unavailable(reason: "Select an episode first")
        let video: CommandPaletteAvailability = c.hasVideoSource && !c.hasMissingMedia
            ? .available : .unavailable(reason: "Load a video source first")
        let cues: CommandPaletteAvailability = c.hasCues ? .available : .unavailable(reason: "Load subtitles first")
        let selection: CommandPaletteAvailability = c.hasSelectedCue ? .available : .unavailable(reason: "Select a cue first")
        let compare = c.activeWorkspace == .subCompare
        let busy = CommandPaletteAvailability.unavailable(reason: "Wait for export to finish")
        switch id {
        case .captureQueue, .bitmapSubs, .flaggedReview, .sttCompare, .presetsGlossary, .subCompare,
             .timingFixer, .aiDrafts, .karaoke, .keyboardShortcuts, .sampleProject,
             .onboardingWelcome, .mlsFieldGuide, .resetOnboardingTips:
            return .available
        case .popOutMonitor: return c.isPopOutMonitorOpen ? .available : video
        case .theaterQC:
            if c.isTheaterQCActive { return .unavailable(reason: "Theater QC is already open") }
            return c.hasTheaterQCVideo ? .available : video
        case .undo: return c.canUndo ? .available : .unavailable(reason: "Nothing to undo")
        case .redo: return c.canRedo ? .available : .unavailable(reason: "Nothing to redo")
        case .splitCue, .textLock, .timingLock, .translatorNote: return selection
        case .contextRail:
            guard [.flaggedReview, .sttCompare, .subCompare].contains(c.activeWorkspace) else {
                return .unavailable(reason: "Open Flagged Review, Sub Review or Sub Compare first")
            }
            return cues
        case .onionSkin: return c.hasInlinePlayer ? .available : .unavailable(reason: "Open a video in the workspace player first")
        case .smartRewrap: return c.activeWorkspace == .timingFixer && c.hasTimingFixerCues ? .available : cues
        case .findReplace, .qcFixIt, .coverage: return cues
        case .checkpoints:
            return c.isTheaterQCActive ? .unavailable(reason: "Close Theater QC first") : cues
        case .sourcePreFlight, .reextractSelection, .engineShootout, .vocalShootout:
            if compare { return .unavailable(reason: "Open an extraction episode first") }
            guard c.hasActiveJob else { return job }
            if id == .engineShootout { return cues }
            if id == .vocalShootout { return video }
            if id == .reextractSelection && !c.hasSelectedCue { return selection }
            return video
        case .rawSigns: return c.hasSignSource ? .available : video
        case .translateUsingTranscript, .translateCC, .translateForeignSubs:
            if c.isTranslating { return .unavailable(reason: "Wait for translation to finish") }
            if id == .translateUsingTranscript && !c.hasActiveSubCompare {
                return .unavailable(reason: "Open a Sub Compare session first")
            }
            return .available
        case .export, .renderedQC, .exportCSV, .exportXLSX, .importSpreadsheet: return c.isBusyExporting ? busy : cues
        case .seasonAutoMaster:
            if c.isBusyExporting { return busy }
            return c.hasSeasonJobs ? .available : .unavailable(reason: "Add episodes to the queue first")
        case .newProject, .openProject, .saveProject, .saveProjectAs, .importProject:
            return c.isBusyExporting ? busy : .available
        case .previousEpisode, .nextEpisode:
            return c.episodeCount > 1 ? .available : .unavailable(reason: "Add another episode first")
        case .exportArchive: return c.isBusyExporting ? busy : job
        case .restoreArchive: return c.isBusyExporting ? busy : .available
        case .relinkMedia: return c.hasMissingMedia ? .available : .unavailable(reason: "No missing media")
        }
    }

    public static func items(context: CommandPaletteContext) -> [CommandPaletteItem] {
        ID.allCases.compactMap { id in
            func item(_ category: CommandPaletteCategory, _ title: String, _ detail: String, _ keywords: [String] = []) -> CommandPaletteItem {
                CommandPaletteItem(id: id, title: title, subtitle: detail, category: category,
                                   keywords: keywords, availability: availability(for: id, context: context))
            }
            switch id {
            case .captureQueue, .bitmapSubs, .flaggedReview, .sttCompare, .presetsGlossary,
                 .subCompare, .timingFixer, .aiDrafts, .karaoke:
                guard let entry = id.shortcut else { return nil }
                return item(.navigation, entry.title, entry.detail)
            case .popOutMonitor:
                return item(.navigation, (context.isPopOutMonitorOpen ? "Focus" : "Open") + " Pop-Out Video & Theater Monitor",
                            "Use a second display for playback", ["window", "popout"])
            case .theaterQC: return item(.navigation, "Theater QC", "Watch and log timestamped review notes", ["tqc"])
            case .keyboardShortcuts: return item(.navigation, "Show Keyboard Shortcuts", "Search shortcuts by workspace", ["hud", "hotkeys"])
            case .findReplace: return item(.reviewAndEdit, "Find & Replace", "Preview text changes with ASS tags preserved", ["fr", "f&r", "regex"])
            case .checkpoints: return item(.reviewAndEdit, "Episode Checkpoints & Diff", "Compare or restore saved revisions", ["history"])
            case .smartRewrap: return item(.reviewAndEdit, "Smart Rewrap…", "Preview balanced line breaks", ["srm", "wrap"])
            case .qcFixIt: return item(.reviewAndEdit, "QC Fix-It…", "Review suggested corrections", ["lint", "auto-fixes"])
            case .splitCue: return item(.reviewAndEdit, "Split Active Cue…", "Preview a split at a natural break", ["scissors"])
            case .contextRail: return item(.reviewAndEdit, "Toggle Context Rail", "Show or hide surrounding lines")
            case .onionSkin: return item(.reviewAndEdit, "Toggle Onion-Skin Verify", "Compare against a reference frame", ["overlay"])
            case .textLock: return item(.reviewAndEdit, "Toggle Cue Text Lock", "Protect or unlock the selected text")
            case .timingLock: return item(.reviewAndEdit, "Toggle Cue Timing Lock", "Protect or unlock the selected timing")
            case .translatorNote: return item(.reviewAndEdit, "Attach / Edit Translator Note", "Annotate the selected cue", ["tl note"])
            case .undo, .redo:
                guard let entry = id.shortcut else { return nil }
                return item(.reviewAndEdit, entry.title, entry.detail)
            case .sourcePreFlight: return item(.inspectionAndQC, "Source Pre-Flight…", "Check framing, streams and integrity", ["preflight", "crop"])
            case .coverage: return item(.inspectionAndQC, "Subtitle Coverage & SDH Inspector…", "Inspect gaps, captions and sound events", ["heatmap"])
            case .renderedQC: return item(.inspectionAndQC, "Rendered Subtitle QC & Font Portability…", "Inspect ASS rendering in Export", ["libass"])
            case .reextractSelection: return item(.inspectionAndQC, "Re-Extract Selection…", "Review targeted OCR, STT or QA options", ["reextract"])
            case .engineShootout: return item(.inspectionAndQC, "Engine Shootout…", "Compare OCR or STT accuracy", ["benchmark", "wer", "cer"])
            case .vocalShootout: return item(.inspectionAndQC, "30s Vocal Separation Shootout…", "Benchmark vocal separators with instant A/B audition", ["roformer", "subroformer", "karaoke", "dry vocals"])
            case .rawSigns: return item(.translationAndAI, "Translate Raw JP Signs…", "Review Japanese sign crops and placement")
            case .translateCC: return item(.translationAndAI, "Translate CC", "Open video-optional caption translation in AI Drafts")
            case .translateForeignSubs: return item(.translationAndAI, "Translate Foreign Subs / Relay", "Open relay translation in AI Drafts")
            case .translateUsingTranscript: return item(.translationAndAI, "Translate Using Transcript…", "Prepare a relay draft from Sub Compare")
            case .export: return item(.masteringAndExport, "Export Subtitles / MKV / PGS", "Choose formats and review output", ["ass", "srt", "vtt", "sup", "mux"])
            case .seasonAutoMaster: return item(.masteringAndExport, "Season Auto-Master…", "Preview the season dry run", ["batch"])
            case .exportCSV: return item(.masteringAndExport, "Export Spreadsheet (.csv)…", "Save comma-separated cues")
            case .exportXLSX: return item(.masteringAndExport, "Export Spreadsheet (.xlsx)…", "Save an Excel workbook")
            case .importSpreadsheet: return item(.masteringAndExport, "Import Spreadsheet (.csv / .xlsx)…", "Preview changes and conflicts", ["excel"])
            case .newProject, .openProject, .saveProject, .saveProjectAs, .importProject, .previousEpisode, .nextEpisode:
                guard let entry = id.shortcut else { return nil }
                return item(entry.category == .navigation ? .navigation : .projectAndUtilities, entry.title, entry.detail)
            case .exportArchive: return item(.projectAndUtilities, "Export Project Archive (.stts)…", "Back up the selected episode", ["backup"])
            case .restoreArchive: return item(.projectAndUtilities, "Restore Project Archive…", "Verify a .stts before restoring", ["backup"])
            case .sampleProject: return item(.projectAndUtilities, "Open CC0 Sample Project", "Explore a bundled offline episode", ["demo"])
            case .relinkMedia: return item(.projectAndUtilities, "Relink Missing Media…", "Locate a moved or renamed source", ["offline"])
            case .onboardingWelcome: return item(.projectAndUtilities, "Welcome to Multi-Lock-on System…", "Replay the welcome sheet or load Rooftop Signal", ["onboarding", "welcome", "rooftop"])
            case .mlsFieldGuide: return item(.projectAndUtilities, "MLS Field Guide…", "Browse the searchable guide to pipelines, review, karaoke and export", ["help", "guide", "manual", "onboarding"])
            case .resetOnboardingTips: return item(.projectAndUtilities, "Reset Onboarding Tips", "Restore contextual tips and replay welcome state", ["tipkit", "tips", "onboarding", "reset"])
            }
        }
    }

    public static func search(
        query: String, context: CommandPaletteContext, recentIDs: [ID] = [], includeUnavailable: Bool = true
    ) -> [CommandPaletteMatch] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let suggested: [ID] = switch context.activeWorkspace {
        case .flaggedReview, .sttCompare: [.findReplace, .splitCue, .smartRewrap, .checkpoints]
        case .subCompare: [.translateUsingTranscript, .findReplace, .checkpoints, .export]
        case .timingFixer: [.smartRewrap, .onionSkin]
        case .aiDrafts: [.translateCC, .translateForeignSubs]
        case .karaoke: [.onionSkin, .export]
        default: [.sourcePreFlight, .export, .flaggedReview, .sampleProject]
        }
        return items(context: context).compactMap { item -> CommandPaletteMatch? in
            let available = item.availability == .available
            guard available || includeUnavailable else { return nil }
            let recent = recentIDs.prefix(8).firstIndex(of: item.id).map { 8 - $0 } ?? 0
            var score = available ? 20 : 0
            var ranges: [Range<String.Index>] = []
            if term.isEmpty {
                if available {
                    score += recent * 10
                    score += suggested.firstIndex(of: item.id).map { suggested.count - $0 } ?? 0
                }
            } else {
                guard let quality = quality(term, item: item) else { return nil }
                score += quality * 100 + recent
                if let range = item.title.range(of: term, options: .caseInsensitive) { ranges = [range] }
            }
            return CommandPaletteMatch(item: item, matchScore: score, matchedTitleRanges: ranges)
        }.sorted { $0.matchScore > $1.matchScore } // Stable ties retain declaration order.
    }

    private static func quality(_ term: String, item: CommandPaletteItem) -> Int? {
        let title = item.title.lowercased()
        if title == term || item.shortcutDisplay?.lowercased() == term { return 5 }
        if title.hasPrefix(term) { return 4 }
        let words = title.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.hasPrefix(term) }) || String(words.compactMap(\.first)) == term
            || (term.count <= 3 && item.keywords.contains(term)) { return 3 }
        var remainder = term[...]
        for character in title where character == remainder.first {
            remainder.removeFirst()
            if remainder.isEmpty { return 2 }
        }
        if item.keywords.contains(where: { $0.contains(term) }) || item.subtitle.lowercased().contains(term) { return 1 }
        return nil
    }
}

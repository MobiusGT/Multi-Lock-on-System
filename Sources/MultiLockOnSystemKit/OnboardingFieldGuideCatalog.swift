import Foundation

// MARK: - 19v Layer 2 Interactive MLS Field Guide Catalog

/// The six chapters of **Help ▸ MLS Field Guide**.
public enum OnboardingFieldGuideChapterID: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case quickStartAndModels
    case captureAndQueue
    case reviewTimingAndMOSS
    case karaokeStudio
    case preExportQCArchivesBackups
    case keyboardShortcuts

    public var id: String { rawValue }
}

/// Settings tab target for quick-jump buttons in the Field Guide.
public enum OnboardingSettingsDestination: String, Codable, Equatable, Hashable, Sendable {
    case dependencies
    case engines
    case appearance
}

/// Interactive quick-jump action embedded on a Field Guide chapter or section.
public enum OnboardingFieldGuideAction: Codable, Equatable, Hashable, Sendable {
    case openWorkspace(ShortcutScope)
    case openSettings(OnboardingSettingsDestination)
    case openExportSheet
    case openKeyboardShortcutsHUD
    case trySampleEpisode
}

/// One structured topic card inside a Field Guide chapter.
public struct OnboardingFieldGuideSection: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let bullets: [String]
    public let keywords: [String]
    public let quickJumpTitle: String?
    public let quickJumpAction: OnboardingFieldGuideAction?

    public init(
        id: String,
        title: String,
        summary: String,
        bullets: [String],
        keywords: [String] = [],
        quickJumpTitle: String? = nil,
        quickJumpAction: OnboardingFieldGuideAction? = nil
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.bullets = bullets
        self.keywords = keywords
        self.quickJumpTitle = quickJumpTitle
        self.quickJumpAction = quickJumpAction
    }
}

/// One chapter of the Interactive MLS Field Guide.
public struct OnboardingFieldGuideChapter: Identifiable, Equatable, Hashable, Sendable {
    public let id: OnboardingFieldGuideChapterID
    public let number: Int
    public let title: String
    public let shortTitle: String
    public let subtitle: String
    public let symbol: String
    public let sections: [OnboardingFieldGuideSection]
    public let primaryJumpTitle: String?
    public let primaryJumpAction: OnboardingFieldGuideAction?

    public init(
        id: OnboardingFieldGuideChapterID,
        number: Int,
        title: String,
        shortTitle: String,
        subtitle: String,
        symbol: String,
        sections: [OnboardingFieldGuideSection],
        primaryJumpTitle: String? = nil,
        primaryJumpAction: OnboardingFieldGuideAction? = nil
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.shortTitle = shortTitle
        self.subtitle = subtitle
        self.symbol = symbol
        self.sections = sections
        self.primaryJumpTitle = primaryJumpTitle
        self.primaryJumpAction = primaryJumpAction
    }
}

/// Live shortcut category group sourced directly from `KeyboardShortcutsCatalog` so Chapter 6 never drifts.
public struct OnboardingFieldGuideShortcutGroup: Identifiable, Equatable, Sendable {
    public let category: ShortcutCategory
    public let entries: [ShortcutEntry]

    public var id: ShortcutCategory { category }

    public init(category: ShortcutCategory, entries: [ShortcutEntry]) {
        self.category = category
        self.entries = entries
    }
}

/// Chapter-level search result pairing matched prose sections and matched live keyboard shortcuts.
public struct OnboardingFieldGuideSearchResult: Identifiable, Equatable, Sendable {
    public let chapter: OnboardingFieldGuideChapter
    public let matchedSections: [OnboardingFieldGuideSection]
    public let matchedShortcuts: [ShortcutEntry]

    public var id: OnboardingFieldGuideChapterID { chapter.id }

    public var matchCount: Int {
        if chapter.id == .keyboardShortcuts {
            return matchedShortcuts.count
        }
        return matchedSections.count
    }

    public init(
        chapter: OnboardingFieldGuideChapter,
        matchedSections: [OnboardingFieldGuideSection],
        matchedShortcuts: [ShortcutEntry]
    ) {
        self.chapter = chapter
        self.matchedSections = matchedSections
        self.matchedShortcuts = matchedShortcuts
    }
}

/// Pure-Swift catalog and search engine backing **Help ▸ MLS Field Guide** (`S-138`).
public enum OnboardingFieldGuideCatalog: Sendable {
    public static let chapters: [OnboardingFieldGuideChapter] = [
        OnboardingFieldGuideChapter(
            id: .quickStartAndModels,
            number: 1,
            title: "Quick Start & Model Setup",
            shortTitle: "Quick Start & Models",
            subtitle: "Install local dependencies, choose Apple Silicon MLX/Core ML models, or opt in to Helium and cloud tiers.",
            symbol: "sparkles.rectangle.stack",
            sections: [
                OnboardingFieldGuideSection(
                    id: "quickstart.dependencies",
                    title: "Dependencies & One-Click Environment Check",
                    summary: "Verify ffmpeg, mkvmerge, uv, and the bundled Python worker from Settings before your first extraction.",
                    bullets: [
                        "Open Settings ▸ Dependencies to check binary health and install missing Python worker extras on demand.",
                        "Sub Compare, Timing Fixer, Karaoke alignment, and mls-cli run completely offline without cloud keys.",
                        "Need to explore first? Load the offline Rooftop Signal sample episode with zero video files required."
                    ],
                    keywords: ["ffmpeg", "mkvmerge", "uv", "worker", "venv", "install", "setup", "offline", "sample"],
                    quickJumpTitle: "Open Dependencies Settings",
                    quickJumpAction: .openSettings(.dependencies)
                ),
                OnboardingFieldGuideSection(
                    id: "quickstart.local-models",
                    title: "MLX, Core ML & Local Apple Silicon Models",
                    summary: "Run Vision OCR, speech-to-text, vocal separation, and local LLMs right on your Mac.",
                    bullets: [
                        "Use the 100% Local Offline pipeline preset for private, zero-key extraction with Apple Vision, MLX Whisper, and local Qwen or Gemma models.",
                        "Native Core ML SubRoformer isolates dry vocals for Karaoke timing and Stage 1.5 STT without downloading a separate Python stem model.",
                        "Connect a LAN server (MLX LM, Ollama, or LM Studio) in Engines settings when sharing a larger GPU across Macs."
                    ],
                    keywords: ["mlx", "core ml", "coreml", "subroformer", "local", "whisper", "apple silicon", "lan", "ollama", "lm studio"],
                    quickJumpTitle: "Open Engines Settings",
                    quickJumpAction: .openSettings(.engines)
                ),
                OnboardingFieldGuideSection(
                    id: "quickstart.cloud-tiers",
                    title: "Helium & Cloud API Tiers (Strictly Opt-In)",
                    summary: "Pair local extraction with hosted vision, transcription, or translation models only when you choose to.",
                    bullets: [
                        "Flagship Helium tier badges highlight high-context models supporting Minimal through XHigh thinking budgets.",
                        "API keys stay in an owner-only file excluded from backups and are scoped strictly to the stage and endpoint you select.",
                        "Try Rooftop Signal anytime to walk through review, speaker mapping, and karaoke without configuring any API key."
                    ],
                    keywords: ["helium", "gemini", "cloud", "api", "secret", "tier", "opt-in", "openai", "anthropic"],
                    quickJumpTitle: "Try Sample Episode (Rooftop Signal)",
                    quickJumpAction: .trySampleEpisode
                ),
            ],
            primaryJumpTitle: "Open Dependencies Settings",
            primaryJumpAction: .openSettings(.dependencies)
        ),
        OnboardingFieldGuideChapter(
            id: .captureAndQueue,
            number: 2,
            title: "Capture & Queue (1 → 3.5)",
            shortTitle: "Capture & Queue",
            subtitle: "Choose the conversion that matches your source, follow each stage and resume from saved work.",
            symbol: "film.stack",
            sections: [
                OnboardingFieldGuideSection(
                    id: "capture.bitmap",
                    title: "Bitmap Conversion",
                    summary: "Use this path for Blu-ray PGS, DVD VobSub or an embedded picture subtitle track. Keep the original timed images as your reference.",
                    bullets: [
                        "1. In Bitmap Subs, choose the PGS stream, .sup file or .idx/.sub pair. Check the language and forced-only filter. Attach matching video or audio for speech checks on standalone files.",
                        "Stage 1 · Decode. The app extracts the selected stream without re-encoding video. It decodes the palettes, positions and display times, then reads each image with Apple Vision. This keeps the disc’s timing and avoids interference from moving backgrounds.",
                        "Stage 1.5 · Audio STT. Turn on Cross-check with Audio STT and select the Japanese track. Speech timestamps link spoken lines to the images. Without matching audio, the app skips the speech stages.",
                        "Stage 2 · OCR. Enable verification to read the images again with a local or cloud engine. It can recover italics and split speakers. The clean-bitmap shortcut can accept confident Vision readings. Check fine strokes and clipped edges against the saved images.",
                        "Stage 2.5 · Enrichment. If enabled, add Romaji or an English reference to the transcript. Comparing these with OCR can uncover a misread name even when it looks plausible.",
                        "Stage 3 · Cleanup. Review OCR disagreements, signs and clipped text in Flagged Review. Compare uncertain words with the disc images before approving text and timing.",
                        "Stage 3.5 · Translation QA. With audio and QA enabled, inspect suggested revisions against the spoken line. Accept only accurate changes, then preview and export."
                    ],
                    keywords: ["PGS", "VobSub", "Blu-ray", "bitmap", "conversion", "DVD"],
                    quickJumpTitle: "Open Bitmap Subs", quickJumpAction: .openWorkspace(.bitmapSubs)
                ),
                OnboardingFieldGuideSection(
                    id: "capture.hardsub",
                    title: "Hardsub Conversion",
                    summary: "Use this path when the subtitles are burned into the video. A tight crop and the correct audio track improve every subsequent check.",
                    bullets: [
                        "1. Add the video in Capture & Queue. Pick the Show Preset and check several frames. Set the bottom and optional top Crop Zones around all letters and exclude fixed logos to reduce false detections.",
                        "Stage 1 · Cue Scan. Apple Vision samples the zones, groups repeated readings and refines the first and last frames. Combining frames reduces background motion. Saved crops let you revisit the lettering. Vision Draft marks text awaiting verification.",
                        "Fast Mode · Optional. Turn on Fast Mode before extraction to use Vision text immediately and skip Stage 2. Check low-confidence lines in Flagged Review. Turn it off and run Stage 2 later to verify the saved crops.",
                        "Stage 1.5 · Audio STT. For Japanese dialogue, select the Japanese track and enable Cross-check with Audio STT. Overlapping cues gain the original speech and available Romaji in Sub Review. Speech also helps locate missed lines.",
                        "Stage 2 · OCR. By default the local or cloud vision engine rereads saved crops with glossary and speech context. The draft badge clears as each result arrives. Clipped letters can trigger a wider crop for another look.",
                        "Stage 2.5 · Enrichment. Choose a Romanizer or Translator to add readings or an English comparison. Time alignment keeps references beside the right cue so you can check names and meaning.",
                        "Stage 3 · Cleanup. The app cleans text and flags disagreements, clipped lines and unfamiliar words. Compare both readings in Sub Review and approve text and timing separately.",
                        "Stage 3.5 · Translation QA. Opt in to check meaning against the transcript. Review each suggestion in context, preview the finished subtitles and export to a new file."
                    ],
                    keywords: ["burned-in", "hardsub", "conversion", "Vision Draft", "Fast Mode", "Romaji"],
                    quickJumpTitle: "Open Capture & Queue", quickJumpAction: .openWorkspace(.captureQueue)
                ),
                OnboardingFieldGuideSection(
                    id: "capture.stepper",
                    title: "Unified 1 → 3.5 Pipeline Stepper & EWMA ETA",
                    summary: "Follow Stage 1 (Cue Scan), Stage 1.5 (Audio STT), Stage 2 (Vision OCR), Stage 2.5 (Enrichment), Stage 3 (Cleanup), and Stage 3.5 (QA) on one bar.",
                    bullets: [
                        "Each stage saves SHA-256 fingerprinted artifacts under Cache/ so tweaking a later stage reuses valid earlier work.",
                        "Time remaining uses the average time per completed cue for the current model. Loading and retry waits do not count.",
                        "Purge Stale Cache clears this job’s disposable files. Project edits and source media stay in place."
                    ],
                    keywords: ["stepper", "ewma", "eta", "stage 1", "stage 1.5", "stage 2", "stage 2.5", "stage 3", "stage 3.5", "cache", "orphans"],
                    quickJumpTitle: "Open Capture & Queue (⌘1)",
                    quickJumpAction: .openWorkspace(.captureQueue)
                ),
                OnboardingFieldGuideSection(
                    id: "capture.pause-resume",
                    title: "Pause and Resume",
                    summary: "Click Pause to release the worker now. Resume continues from the first unfinished checkpoint.",
                    bullets: [
                        "Click Pause After Stage during an active run to finish and checkpoint the current stage before halting.",
                        "Inspect intermediate cues, adjust Zones or your Show Glossary, then click Resume to continue from the next uncached stage.",
                        "Use Re-run from Stage… in the Inspector or Pipeline menu whenever you want to refresh one stage and its downstream outputs."
                    ],
                    keywords: ["pause", "pause after stage", "resume", "checkpoint", "batch", "queue", "rerun", "zones"],
                    quickJumpTitle: "Open Capture & Queue (⌘1)",
                    quickJumpAction: .openWorkspace(.captureQueue)
                ),
            ],
            primaryJumpTitle: "Open Capture & Queue (⌘1)",
            primaryJumpAction: .openWorkspace(.captureQueue)
        ),
        OnboardingFieldGuideChapter(
            id: .reviewTimingAndMOSS,
            number: 3,
            title: "Review, Timing & MOSS [Sxx] Mapping",
            shortTitle: "Review & MOSS [Sxx]",
            subtitle: "Triage flagged cues, map diarized [S01]/[S02] speakers across lines and songs, protect work with locks, and undo atomically.",
            symbol: "checklist.checked",
            sections: [
                OnboardingFieldGuideSection(
                    id: "review.moss-speakers",
                    title: "MOSS [Sxx] Speaker Mapping & Character Sheet",
                    summary: "Link canonical [S01], [S02], … diarization tags to Character Sheet entries or custom names in one step.",
                    bullets: [
                        "Click Speakers in Flagged Review (⌘3) or Sub Review (⌘4) to map every [Sxx] speaker tag across unlocked dialogue cues and Song Block vocalists.",
                        "Raw [Sxx] tags remain preserved behind the scenes so you can re-map a speaker later without losing group identity.",
                        "Maintain canonical character spellings, honorific relationships, and dialogue colors in Presets & Glossary (⌘5)."
                    ],
                    keywords: ["moss", "[s01]", "[s02]", "sxx", "speaker", "diarization", "character sheet", "actor", "voice bank"],
                    quickJumpTitle: "Open Sub Review (⌘4)",
                    quickJumpAction: .openWorkspace(.sttCompare)
                ),
                OnboardingFieldGuideSection(
                    id: "review.locks-undo",
                    title: "Cue Lock Flags, Atomic ⌘Z & Modal Sheet Undo",
                    summary: "Protect finished lines from batch overwrites while keeping every edit reversible.",
                    bullets: [
                        "Lock cue text or start/end timing independently; Smart Rewrap, QC Fix-It, Find & Replace, and speaker bulk-apply skip locked fields and report the count.",
                        "Approve Text (T) and Approve Timing (M) clear low-confidence export notes separately without forcing a text edit.",
                        "Batch operations and modal sheets (including Speakers, Find & Replace, and Checkpoints) route ⌘Z / ⇧⌘Z cleanly as atomic undo steps."
                    ],
                    keywords: ["lock", "cue lock", "text lock", "timing lock", "atomic", "undo", "redo", "⌘z", "sheet undo", "approve"],
                    quickJumpTitle: "Open Flagged Review (⌘3)",
                    quickJumpAction: .openWorkspace(.flaggedReview)
                ),
                OnboardingFieldGuideSection(
                    id: "review.timing-compare",
                    title: "Sub Review Modes, Timing Fixer & Sub Compare",
                    summary: "Switch seamlessly between Detailed, Compact, Gallery, and Classic views, or audit timing against scene cuts.",
                    bullets: [
                        "Use J/K to step cues, Space for 1.5 s pre-roll preview, comma/period to step paused video frames, and [ / ] to set Start or End to the shown frame.",
                        "Open Timing Fixer (⌘7) to detect global offset or FPS drift (23.976 / 24.000 / 25.000) and snap dialogue cleanly to scene cuts and speech envelopes.",
                        "Open Sub Compare (⌘6) for zero-AI word diffs across up to four tracks with clickable track picks (1–4)."
                    ],
                    keywords: ["classic", "gallery", "compact", "detailed", "scene cut", "timing fixer", "sub compare", "spectrogram", "waveform"],
                    quickJumpTitle: "Open Timing Fixer (⌘7)",
                    quickJumpAction: .openWorkspace(.timingFixer)
                ),
            ],
            primaryJumpTitle: "Open Sub Review (⌘4)",
            primaryJumpAction: .openWorkspace(.sttCompare)
        ),
        OnboardingFieldGuideChapter(
            id: .karaokeStudio,
            number: 4,
            title: "Karaoke Studio",
            shortTitle: "Karaoke Studio",
            subtitle: "Time bilingual lyrics with Tap Timing, BPM/F0 overlays, Kanji Timer, multi-vocalist profiles, custom icons, and .gatx presets.",
            symbol: "music.note.list",
            sections: [
                OnboardingFieldGuideSection(
                    id: "karaoke.tap-beats-f0",
                    title: "Tap Timing, Beats (BPM) & Pitch (F0) Overlays",
                    summary: "Time syllables by ear at half speed over live waveforms, spectrograms, beat grids, and vocal pitch curves.",
                    bullets: [
                        "Press T to start a Tap Timing take, hold Space while each syllable is sung, press Return to commit as one ⌘Z step, or Esc to cancel.",
                        "Toggle Beats to detect or tap song tempo (40–240 BPM) and enable Snap Taps to Beats; toggle Pitch over the Spectrogram to trace vocal F0 notes.",
                        "Use dry vocals from SubRoformer for the cleanest pitch curves and syllable dividers."
                    ],
                    keywords: ["tap timing", "tap-to-time", "bpm", "beat", "beats", "f0", "pitch", "spectrogram", "syllable", "subroformer"],
                    quickJumpTitle: "Open Karaoke Studio (⌘9)",
                    quickJumpAction: .openWorkspace(.karaoke)
                ),
                OnboardingFieldGuideSection(
                    id: "karaoke.vocalists-kanji",
                    title: "Multi-Vocalist Profiles & Kanji Timer",
                    summary: "Assign per-singer styles and duet lanes inside Song Blocks, and link timed readings directly to kanji.",
                    bullets: [
                        "Give each Song Block up to 12 vocalist profiles linked to your Character Sheet, with optional duet rows and colorblind-safe vocalist signs.",
                        "Open Kanji Timer on any timed Romaji or kana line to pair syllables with kanji using ←/→ and Return, emitting Aegisub #, !, and < furigana markup automatically.",
                        "Sandboxed Lua 5.1 templates (Sparkle Trail, Hearts and Petals, Starburst Pop, Character Spin-In) run safely off the main thread without file or network access."
                    ],
                    keywords: ["vocalist", "duet", "kanji timer", "furigana", "ruby", "song block", "lua", "template", "sparkle trail"],
                    quickJumpTitle: "Open Karaoke Studio (⌘9)",
                    quickJumpAction: .openWorkspace(.karaoke)
                ),
                OnboardingFieldGuideSection(
                    id: "karaoke.icons-gatx",
                    title: "Custom Icon Importer & .gatx Preset Sharing",
                    summary: "Convert artwork into multi-color ASS vector icons and share complete karaoke presets safely.",
                    bullets: [
                        "Import PNG, WebP, JPEG, or SVG files as Smooth Shapes or Pixel Sprite icons (up to 12 color layers and 400 vertices) saved locally under My Icons.",
                        "Use icons for bouncing syllable guides, particles, or behind-syllable backdrops while a line stays within 5,000 events. Above 1,500, a warning says that players may stutter.",
                        "Export and import .gatx preset packs stored beside Projects/ (never in disposable Cache/), with automatic validation and preview before saving."
                    ],
                    keywords: ["icon", "custom icon", "svg", "png", "webp", "pixel sprite", "gatx", "preset", "bouncing", "my icons"],
                    quickJumpTitle: "Open Karaoke Studio (⌘9)",
                    quickJumpAction: .openWorkspace(.karaoke)
                ),
            ],
            primaryJumpTitle: "Open Karaoke Studio (⌘9)",
            primaryJumpAction: .openWorkspace(.karaoke)
        ),
        OnboardingFieldGuideChapter(
            id: .preExportQCArchivesBackups,
            number: 5,
            title: "Pre-Export QC, .stts Archives & Backups",
            shortTitle: "Export QC & Backups",
            subtitle: "Verify libass parity and font portability before exporting, archive full projects in .stts bundles, and rely on rotating database backups.",
            symbol: "checkmark.shield",
            sections: [
                OnboardingFieldGuideSection(
                    id: "export.qc-gate",
                    title: "Pre-Export & Karaoke QC Gate + Font Portability",
                    summary: "Catch player-breaking ASS issues and missing font attachments before writing final files.",
                    bullets: [
                        "The Pre-Export QC Gate warns above 1,500 events for one karaoke line and stops above 5,000. It also checks \\blur ≤ 10, zero animated vector \\clip(m …) inside \\t(…), single-row karaoke overlaps, empty cues, and out-of-order timestamps.",
                        "Strict font portability runs libass without system font fallback so missing MKV attachments surface before release.",
                        "Unresolved [Sxx] MOSS speaker tags appear as non-blocking warnings with a one-click jump to Speaker Mapping; errors include a safe explicit override checkbox."
                    ],
                    keywords: ["pre-export", "qc", "gate", "libass", "font", "portability", "blur", "clip", "ass", "srt", "vtt", "mkv", "pgs"],
                    quickJumpTitle: "Open Export Sheet (⌘E)",
                    quickJumpAction: .openExportSheet
                ),
                OnboardingFieldGuideSection(
                    id: "export.stts-backups",
                    title: "Portable .stts Project Archives & Pre-Open Backups",
                    summary: "Move episodes between Macs cleanly and recover automatically if a database is ever damaged.",
                    bullets: [
                        "Export Project Archive (.stts) flushes pending edits, preset drafts, and Song Blocks into a SHA-256 verified zip without bundling bulky source media, caches, or API keys.",
                        "MLS rotates the last five valid pre-open SwiftData SQLite backups outside disposable Cache/ and quarantines unreadable stores without deleting user files.",
                        "Reveal your backups folder anytime from Help ▸ Reveal Database Backups Folder."
                    ],
                    keywords: ["stts", "archive", "backup", "backups", "swiftdata", "sqlite", "quarantine", "recovery", "sha-256", "zgmfx"],
                    quickJumpTitle: "Open Capture & Queue (⌘1)",
                    quickJumpAction: .openWorkspace(.captureQueue)
                ),
            ],
            primaryJumpTitle: "Open Export Sheet (⌘E)",
            primaryJumpAction: .openExportSheet
        ),
        OnboardingFieldGuideChapter(
            id: .keyboardShortcuts,
            number: 6,
            title: "Keyboard Shortcuts Reference",
            shortTitle: "Keyboard Shortcuts",
            subtitle: "Live, searchable index synced directly with the app's verified Keyboard Shortcuts catalog.",
            symbol: "keyboard",
            sections: [
                OnboardingFieldGuideSection(
                    id: "shortcuts.live-catalog",
                    title: "Live Verified Shortcuts",
                    summary: "Every shortcut below reads directly from KeyboardShortcutsCatalog so menu bindings and workspace hotkeys never drift.",
                    bullets: [
                        "Press ⌘K anytime for the Command Palette, or press ? (or ⌘/) for the floating Keyboard Shortcuts sheet.",
                        "Single-key review and karaoke hotkeys activate automatically only when no text field is focused."
                    ],
                    keywords: ["shortcut", "shortcuts", "hotkey", "hotkeys", "key", "keys", "command palette", "hud", "⌘k", "⌘/"],
                    quickJumpTitle: "Open Shortcuts HUD (⌘/)",
                    quickJumpAction: .openKeyboardShortcutsHUD
                ),
            ],
            primaryJumpTitle: "Open Shortcuts HUD (⌘/)",
            primaryJumpAction: .openKeyboardShortcutsHUD
        ),
    ]

    public static func chapter(for id: OnboardingFieldGuideChapterID) -> OnboardingFieldGuideChapter {
        chapters.first(where: { $0.id == id }) ?? chapters[0]
    }

    /// Groups live `KeyboardShortcutsCatalog` entries by category, optionally filtered by `query`.
    public static func shortcutGroups(
        query: String = "",
        in entries: [ShortcutEntry] = KeyboardShortcutsCatalog.allEntries
    ) -> [OnboardingFieldGuideShortcutGroup] {
        let filtered = KeyboardShortcutsCatalog.filtered(
            query: query,
            activeScope: nil,
            category: nil,
            includeOtherScopes: true,
            in: entries
        )
        return ShortcutCategory.allCases.compactMap { category in
            let matches = filtered.filter { $0.category == category }
            return matches.isEmpty ? nil : OnboardingFieldGuideShortcutGroup(category: category, entries: matches)
        }
    }

    /// Searches across all six chapters, their sections/bullets/keywords, and the live
    /// `KeyboardShortcutsCatalog` entries for Chapter 6. Empty query returns all chapters intact.
    public static func search(
        query: String,
        shortcutEntries: [ShortcutEntry] = KeyboardShortcutsCatalog.allEntries
    ) -> [OnboardingFieldGuideSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return chapters.map { chapter in
                OnboardingFieldGuideSearchResult(
                    chapter: chapter,
                    matchedSections: chapter.sections,
                    matchedShortcuts: chapter.id == .keyboardShortcuts ? shortcutEntries : []
                )
            }
        }

        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }

        var results: [OnboardingFieldGuideSearchResult] = []
        for chapter in chapters {
            if chapter.id == .keyboardShortcuts {
                let matchedShortcuts = KeyboardShortcutsCatalog.filtered(
                    query: trimmed,
                    activeScope: nil,
                    category: nil,
                    includeOtherScopes: true,
                    in: shortcutEntries
                )
                let chapterHaystack = (
                    [chapter.title, chapter.shortTitle, chapter.subtitle]
                        + chapter.sections.flatMap { [$0.title, $0.summary] + $0.bullets + $0.keywords }
                ).joined(separator: "\n").lowercased()
                let proseMatched = tokens.allSatisfy(chapterHaystack.contains)
                if !matchedShortcuts.isEmpty || proseMatched {
                    results.append(
                        OnboardingFieldGuideSearchResult(
                            chapter: chapter,
                            matchedSections: chapter.sections,
                            matchedShortcuts: matchedShortcuts.isEmpty ? shortcutEntries : matchedShortcuts
                        )
                    )
                }
                continue
            }

            let chapterMeta = [chapter.title, chapter.shortTitle, chapter.subtitle]
                .joined(separator: "\n")
                .lowercased()
            let matchingSections = chapter.sections.filter { section in
                let haystack = (
                    [chapterMeta, section.title, section.summary]
                        + section.bullets
                        + section.keywords
                ).joined(separator: "\n").lowercased()
                return tokens.allSatisfy(haystack.contains)
            }

            if !matchingSections.isEmpty {
                results.append(
                    OnboardingFieldGuideSearchResult(
                        chapter: chapter,
                        matchedSections: matchingSections,
                        matchedShortcuts: []
                    )
                )
            } else if tokens.allSatisfy(chapterMeta.contains) {
                results.append(
                    OnboardingFieldGuideSearchResult(
                        chapter: chapter,
                        matchedSections: chapter.sections,
                        matchedShortcuts: []
                    )
                )
            }
        }
        return results
    }
}

# Design Plan — Multi Lock-on System

## 1. Archetype
**Sidebar window (`NavigationSplitView`) + native macOS 27 toolbar + standard `Settings` window (`⌘,`).**

- **Main window:** Floating Liquid Glass sidebar (`200–240 pt`), content/detail workspace tailored to the active sidebar page, and optional trailing `.inspector` (`Control-Command-I`) for cue metadata, glossary hits, and stage cache status.
- **Settings window (`⌘,`):** Standard SwiftUI `Settings` scene with icon toolbar tabs (`Dependencies`, `Engines & Pipeline`, `Appearance`), each a grouped `Form` sized to content (`.fitsContent()`, `520 pt` wide, `.noInitialFocus()`).
- **Non-sandboxed:** App Sandbox disabled so the app can invoke `ffmpeg`, `ffprobe`, `uv`, and `multi_lock_on_system_worker` directly.
- **No forced onboarding modal:** Launch opens calmly to the main window. If required dependencies for the active Pipeline Preset are missing, a quiet inline readiness banner appears above the workspace linking directly to `Settings > Dependencies`.

## 2. Information Architecture

Six top-level sidebar pages (single level, no deep nesting):

| Sidebar Page | Shortcut | SF Symbol | Purpose |
| --- | --- | --- | --- |
| **Capture & Queue** | `⌘1` | `film.stack` | Drop/add videos or folders, extract embedded text softsubs, pick `ffprobe` Audio Track, scrub frames via `ffmpeg`, draw Bottom/Top Zones & Exclusion Masks, capture Style Samples, run single or relaunch-safe batch extraction, monitor stage cache & progress. The optional **New Series…** sheet sets up a season once, and its files wait in a card until **Queue** adds them. |
| **Bitmap Subs** | `⌘2` | `sparkles.tv` | Dedicated workspace for Blu-ray PGS (`.sup`), MKV-embedded PGS/VobSub tracks, DVD `VOB+IFO`/`VIDEO_TS`, and `.idx`/`.sub` pairs with source/track selection, `Forced Subtitles Only` toggle, live cue bitmap preview strip, proportional 16:9/4:3 Spatial Placement Minimap, and companion audio/pipeline routing. |
| **Flagged Review** | `⌘3` | `checklist.checked` | Minimal-effort fast triage of flagged cues only (`Flagged Only`, `Missing Probes`, `Typeset`, `Translation QA`, `All Cues`, `Noise`). Shows cropped frame, editable OCR text, inline Engine A/B diff strip, reason badges, a **Find & Replace** button and sheet (`⌥⌘F`), Glossary Apply-All banner, and `Return` to Verify. |
| **Sub Review** | `⌘4` | `captions.bubble` | Dedicated 4-layer aligned comparison and inline editor for non-English audio/subs: cropped frame + `⌥Space` clip playback, always-editable OCR field, a **Find & Replace** button and sheet (`⌥⌘F`), and individually toggleable Original / Romanized / English STT sub-rows (card or compact split-table view). Banners say which season opening or ending was put in, with **Undo**, and ask once how a name is spelled. |
| **Presets & Glossary** | `⌘5` | `slider.horizontal.3` | Manage reusable Show Presets (zones, exclusion masks, style samples, source language, timing/cleanup defaults, customizable ASS styling & global `±ms` timing offset) and Show Glossary terms. |
| **Sub Compare** | `⌘6` | `square.split.2x2` | Compare up to 4 subtitle tracks (`.srt`/`.ass`/`.ssa`/`.vtt` or active extraction job) side by side with embedded `PsychoFrame` playback, timing quality scoring & Auto-Timing, Original-Language CC direct Stage 2.5 reference, English+Romaji-only AI line polish (`⇧⌘P`), persistent sessions, Consensus Auto-Fill, and Master Track export. |

Every sidebar page sets `.navigationTitle` to the page/job name (never the app name) and always supplies a `.navigationSubtitle` (so toolbar height never jumps).

### Karaoke (⌘9)

The video and **Design Preview** stay above the section picker. A short window uses a compact strip with Quick Presets and **Customize** beside the video. The larger stage adds the syllable ribbon and resize handles. Resizing the window preserves the preferred video height.

Each window remembers its section. Each section scrolls vertically as one page.

- **Lyrics** brings together cue import, lyrics, translation, the song span, cut mode and Theme Signatures.
- **Style** opens with Animations. The Library and Customize grids grow with their contents. Short windows put the preset filters behind **Filters**. Collapse Animations to reach Fonts & Rendering and Song Blocks directly.
- **Lines** shows the timeline, timing warnings, left-out lines and the line list with its timing tools.

Search results and **Customize This Preset** open Style before scrolling to the controls. The timing studio goes to Lines for a document line and Style for a Song Block. The player keeps its viewport and playback position throughout.

### Toolbar Layout (≤ 3 groups, column-aligned)
- **Sidebar column:** System sidebar toggle only.
- **Detail column:**
  - Group 1 (`.principal` / leading): Compact **Pipeline Preset** picker (`Max Accuracy`, `100% Local Offline`, `Fast Draft`) with `.help`.
  - `ToolbarSpacer(.flexible)`
  - Group 2: Context actions for the active page (e.g., `Add Video…` & `Extract` / `Stop` on Capture; the view picker, **Time | Frames** and **Display** on Sub Review; `Export…` when cues exist).
  - `ToolbarSpacer(.fixed)`
  - Group 3 (trailing): Inspector toggle (`sidebar.trailing`, inside `.inspector`'s `.toolbar`) + `.searchable(text:placement: .toolbar)` (`⌘F`) searching OCR, Original STT, Romanized STT, and STT Translation simultaneously.
- No Settings button in the toolbar (`⌘,` in App menu).

## 3. Command Map

Menu bar order: **Multi Lock-on System, File, Edit, Cue, Pipeline, View, Window, Help**.

| Menu | Command | Shortcut | Notes |
| --- | --- | --- | --- |
| **App** | About Multi Lock-on System | — | Shows version + clickable GitHub link (`https://github.com/MobiusGT/Multi-Lock-on-System`). |
| **App** | Settings… | `⌘,` | Opens Settings scene on last-used tab. |
| **File** | Add Video… / Add Folder… | `⌘O` / `⇧⌘O` | Adds media/bitmap files or scans an entire folder recursively into the Batch Queue. |
| **File** | New Series… | — | Opens the sheet that finds a show, imports its cast, openings and endings, and lists its episode files. |
| **File** | Export… | `⌘E` | Exports `.srt`, customizable styled `.ass`, and optional `_release_notes.md`. |
| **Edit** | Undo / Redo (named) | `⌘Z` / `⇧⌘Z` | Every text edit, flag change, split/combine, cue delete, Replace All, Glossary Apply-All, preset edit, and Settings change registers a named undo action. |
| **Edit** | Find / Find and Replace… | `⌘F` / `⌥⌘F` | `⌘F` focuses toolbar search across OCR + all 3 STT tracks; `⌥⌘F` opens the Find & Replace sheet in Flagged Review, Sub Review, Sub Compare and Theater QC. |
| **Cue** | Verify Cue | `Return` / `⌘Return` | `Return` in Flagged Review; `⌘Return` inside Sub Review text editor to Verify & advance. |
| **Cue** | Next / Previous Cue Editor | `⌘↓` / `⌘↑` | Moves text focus directly into next/previous cue's editable field. |
| **Cue** | Play / Pause Cue Audio | `Space` / `⌥Space` | `Space` outside text field; `⌥Space` works even while typing inside a cue field. |
| **Cue** | Toggle Italic | `⌘I` | Maps to `{\i1}` in `.ass` / `<i>` in `.srt`. |
| **Cue** | Toggle Top Zone (`\an8`) | `⇧⌘T` | Toggles `Top` style placement. |
| **Cue** | Toggle Dual Speaker | `⇧⌘D` | Opens/closes secondary speaker line. |
| **Cue** | Split Cue / Combine with Next | `⌥⌘S` / `⌥⌘M` | Undoes cleanly via `⌘Z`. **Combine with Next** keeps this line's text and extends its end time through the next line. Reads **Combine Selected Lines** while several lines are picked with `⇧`-click or `⌘`-click. |
| **Cue** | Timing Tools (`Sub Review`) | — | **Snap to Scene Cuts**, **Find Scene Cuts**, **Split Cue at Playhead**, **Shift Times…**, **Auto-Time Syllables**, **Space Syllables Evenly**, **Karaoke Animation…** and **Remove Karaoke Timing** for the selected lines. Each is one `⌘Z` step, and locked lines stay. |
| **Cue** | Combine Near-Duplicates | — | Combines every group of consecutive lines with nearly the same text in one `⌘Z` step. Locked and approved lines stay as they are. |
| **Cue** | Mark as Noise / Delete Cue | `⇧⌘N` / `⌘⌫` | Non-destructive noise flag or undoable cue delete. |
| **Cue** | Ask AI to Polish Line (`Sub Compare`) | `⇧⌘P` | Requests 2–3 English + Romanization-only rewrites for the active Master row. |
| **Cue** | Pick Track 1–4 (`Sub Compare`) | `⌥1`–`⌥4` | Copies Track 1–4 text & styling into the active Master row (`⌘Z` undo). |
| **Cue** | Next / Previous Conflict (`Sub Compare`) | `⌥⌘↓` / `⌥⌘↑` | Steps strictly across disagreeing or missing rows and seeks the embedded `PsychoFrame` player. |
| **Pipeline** | Extract Selected Job | `⌘R` | Runs pipeline, reusing valid cached stages. |
| **Pipeline** | Re-run from Stage… | `⇧⌘R` | Invalidates chosen stage + downstream stages only. |
| **Pipeline** | Stop Extraction | `⌘.` | Cleanly terminates active subprocesses. |
| **Pipeline** | Previous / Next Frame | `←` / `→` | Frame-accurate scrubbing on Capture canvas. |
| **View** | Capture / Bitmap / Review / STT / Presets / Sub Compare | `⌘1`–`⌘6` | Switches directly between all 6 sidebar workspaces. |
| **View** | Show/Hide Sidebar | `⌃⌘S` | `SidebarCommands()`. |
| **View** | Show/Hide Toolbar / Customize | `⌥⌘T` | `ToolbarCommands()`. |
| **View** | Show/Hide Inspector | `⌃⌘I` | `InspectorCommands()`. |
| **View** | Show/Hide Spectrogram (`Sub Review`) | `⌥⌘G` | Below the waveform of the line, in every view. |
| **View** | Bigger / Smaller / Actual Size | `⌘+` / `⌘-` / `⌘0` | Scales subtitle reading/editing text up to 200%. |
| **Help** | Multi Lock-on System Help | `⌘?` | Standard Help menu. |
| **Help** | View on GitHub… | — | Opens `https://github.com/MobiusGT/Multi-Lock-on-System`. |

## 4. Empty States

| Page | Title | Subtitle | Primary Action |
| --- | --- | --- | --- |
| **Capture & Queue** | No Videos Queued | Drop `.mkv`, `.mp4`, or `.mov` files here to inspect frames, configure zones, and extract subtitles. | `Add Video…` |
| **Flagged Review (no job)** | No Cues to Review | Extract a video in Capture & Queue to review flagged subtitles here. | `Go to Capture & Queue` |
| **Flagged Review (all verified)** | All Flagged Cues Verified | Every flagged cue has been reviewed. Switch to All Cues or export your subtitles. | `Export…` |
| **Sub Review** | No Transcript Loaded | Enable an Audio STT engine and extract a job to compare spoken transcripts beside OCR cues. | `Go to Capture & Queue` |
| **Presets & Glossary** | No Show Presets | Save crop zones, exclusion masks, style samples, and glossary terms once to reuse across episodes. | `New Preset…` |

## 5. Feeling
**Precision studio instrument — calm, tactile, trustworthy.**
- Visual weight belongs to the video frame, the cropped subtitle image, and the text being verified — never decorative chrome.
- Motion stays brisk and purposeful via `Motion` tokens (disabled/faded under Reduce Motion; zero animation on search results or fast cue switching).
- Generated/model outputs (Engine B OCR, STT Translation, Translation QA notes) are always clearly marked (`sparkles` + source badge), never overwrite human edits automatically, and always offer one-click Edit, Undo, and Retry.

## 6. Architecture Highlights

### Audio Track Selection (`ExtractionJob`)
1. Adding a video runs `ffprobe -v quiet -print_format json -show_format -show_streams` off the main actor.
2. All audio streams are parsed (`streamIndex`, `codecName`, `languageCode`, `title`, `channels`, `isDefault`).
3. On job creation or Show Preset change, the app auto-selects the first audio stream whose ISO 639-2/639-1 language matches `ShowPreset.sourceLanguage` (e.g., `jpn` matches `jpn`/`ja`, preferring non-commentary tracks), falling back to the container default track.
4. Capture displays a native menu `Picker` showing every probed track (e.g., `Track 1 — Japanese (jpn, AAC 2.0)`), persisted on `ExtractionJob.selectedAudioTrackIndex`.

### Resumable Per-Stage Cache
Every job stores artifacts under `~/Library/Application Support/Multi Lock-on System/jobs/<jobID>/`:
```text
jobs/<jobID>/
├── manifest.json          # Stage input fingerprints & completion timestamps
├── probe.json             # ffprobe streams + duration + fps
├── stage1/
│   ├── cues.json          # Raw cues, timestamps, Engine A text, pHash
│   └── crops/cue_0001.png # Temporal-median full-color RGB cue crops
├── stage15/
│   ├── audio.wav          # 16 kHz mono WAV extracted from selectedAudioTrackIndex
│   ├── stt.json           # Timestamped word/segment transcripts
│   └── probes/            # Missing-Line Probe snapshots
├── stage2/
│   ├── sheets/            # Numbered vertical contact sheets
│   └── ocr.json           # Structured Engine B JSON responses
├── stage25/
│   └── enrich.json        # Romanized + English-translated STT segments
└── stage35/
    └── qa.json            # Optional Translation/Idiom QA audit flags
```
Each stage computes a deterministic SHA-256 fingerprint of its upstream artifact hash + stage-relevant settings (e.g., Stage 1 depends on video hash, zones, exclusion masks, Stage 1 engine/FPS; Stage 1.5 depends on video hash, `selectedAudioTrackIndex`, Stage 1.5 engine/model; Stage 2 depends on Stage 1 + 1.5 hashes, Style Samples, Show Glossary, Stage 2 engine/model/resolution; Stage 2.5 depends on Stage 1.5 hash, Show Glossary, Romanizer/Translator engines). Changing Stage 2's VLM or editing the Show Glossary invalidates Stage 2 and downstream stages only—reusing Stage 1 crops and Stage 1.5 STT instantly.

### Automatic Worker Source Sync
1. `build.sh` copies `worker/` (excluding `.venv`, `__pycache__`, `.pytest_cache`) into `Multi Lock-on System.app/Contents/Resources/worker/` and writes a `worker-manifest.json` containing SHA-256 hashes of all Python files plus separate hashes for `pyproject.toml` and `uv.lock`.
2. On app startup (and before spawning the Python worker), `WorkerSyncService` compares bundled `Resources/worker/worker-manifest.json` against `~/Library/Application Support/Multi Lock-on System/worker/worker-manifest.json`.
3. Changed `.py` files are copied atomically into the runtime worker directory immediately (no `uv sync` needed).
4. `uv sync --extra ...` runs *only* when `pyproject.toml`, `uv.lock`, or the user's selected engine extras changed (or `.venv` is missing).

### Apple Silicon Memory Handoff
Local MLX/PyTorch stages (e.g., Stage 1.5 `mlx-whisper` or `mlx-audio` followed by Stage 2 `mlx-vlm` or Stage 2.5 `mlx-lm`) run in stage-scoped worker subprocesses (or trigger explicit `mx.metal.clear_cache()` + `gc.collect()` + subprocess exit) before the next heavy local model loads, keeping unified memory headroom safe on 16–32 GB Macs.

## 7. Settings Tabs (`⌘,`)
1. **Dependencies (`shippingbox`):** `uv`, `ffmpeg`/`ffprobe`, Python Worker `.venv` + modular extras (`base`, `audio`, `mlx-vlm`, `mlx-lm`, `paddle`, `romanize`), Local Model Cache Manager (Download/Verify/Delete + disk sizes, by role, with models over the memory budget in a closed list), `Locate…` overrides, `Install / Update All`, and collapsible streaming log.
2. **Engines & Pipeline (`cpu`):** Pipeline Preset selector + 5 stage cards (Stage 1, Stage 1.5, Stage 2, Stage 2.5 Romanizer/Translator, Stage 3.5 QA) with engine picker, model picker/custom ID, status badge (`Ready`, `Not Downloaded`, `API Key Missing`, `Loaded in RAM`), Keychain API key field, `Test Engine` button, and `Advanced Parameters` disclosure. Below them the **Karaoke Pipeline**: vocal isolation, de-reverb, mora splitting, syllable aligner, comparison of raw mix and dry vocals, what the strips show, and the default effect. Pipeline Presets never change it.
3. **Appearance (`paintpalette`):** Accent color picker (`System` default + swatches via `ThemeStore`), keeping light/dark tied to macOS.

## 8. Design System & Custom DesignKit Boundary
- **Native system controls everywhere** using `design-system` tokens (`Theme.swift`, `Grid.swift`, `Surfaces.swift`, `Radius.swift`, `Layout.swift`, `Motion.swift`, `design/DESIGN-SYSTEM.md`).
- **Custom `DesignKit/` (`design/KIT.md` + `KitGallery.swift`) strictly limited to 4 specialized controls:**
  1. `VideoCropOverlay` — interactive normalized Bottom/Top include zones, red hatched Exclusion Masks, corner resize handles, keyboard-accessible nudging, and Style Sample capture highlight.
  2. `OCRDiffStrip` — inline token-level visual diff comparing Engine A baseline vs. Engine B output with contrast-safe light/dark and Differentiate Without Color cues.
  3. `STTCompareCard` — 4-layer synchronized card aligning cropped cue frame + audio playhead, live inline OCR text editor with CPS badge, and collapsible Original / Romanized / English STT sub-rows.
  4. `PsychoFramePlayerView` — embedded `PsychoFrame` Metal video player with MLS-owned Liquid Glass transport and QC controls, A-B Cue Loop, live Master `.ass` preview, and a compact layout for shorter windows.

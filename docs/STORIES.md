# User Stories — Multi Lock-on System

Each story covers one concrete user capability with checkable acceptance criteria (`[snap]` snapshot, `[unit]` Swift/Python unit test, `[self]` in-app self-test, `[manual]` human check). Milestone 1 stories include full `UX:` blocks per `ux-design`; later milestones receive their `UX:` pass inside `improve-loop` right before coding.

---

## Milestone 1 — Scaffold, Design System, Dependencies & Engine Registry

### S-001 Scaffold native macOS 26 shell with design tokens and icon
As the user, I open `Multi Lock-on System.app` into a native Liquid Glass sidebar window with four pages (`Capture & Queue`, `Flagged Review`, `STT Compare`, `Presets & Glossary`), system accent theming, and a GitHub repository link in the Help menu and About panel.
Screens: capture-queue, flagged-review, stt-compare, presets-glossary, settings-appearance
Acceptance:
- [snap] Light and dark snapshots of all four sidebar pages and Settings > Appearance render with zero focus rings, matching toolbar heights, and clean 4 pt grid checks.
- [snap] Liquid Glass `AppIcon.icon` compiles via `make_icon.sh` and renders cleanly across all icon looks in `icon_review.sh`.
- [self] Launching the app opens on Capture & Queue, restores `@SceneStorage` sidebar selection across relaunch, and exposes Help > View on GitHub… pointing to `https://github.com/MobiusGT/Multi-Lock-on-System`.
- [unit] `MultiLockOnSystemKitTests` builds and passes; `tools/grid-lint.sh` and token grep checks report zero violations.
UX:
- Flow: Open app -> sidebar shows 4 pages with Capture & Queue selected -> press `⌃⌘S` / `⌃⌘I` or click sidebar rows to switch pages -> press `⌘,` to open Settings -> Escape or `⌘W` closes Settings.
- Surface: `NavigationSplitView` sidebar window (main workspace) + standard `Settings` scene (app preferences).
- States: empty `ContentUnavailableView` with primary action button on each empty page; calm window with `.noInitialFocus()`; active/inactive dimming follows `@Environment(\.appearsActive)`.
- Words: "Capture & Queue", "Flagged Review", "STT Compare", "Presets & Glossary", "View on GitHub…", tooltips with shortcuts on every toolbar symbol button.
- Access: Full keyboard navigation across sidebar and toolbar; VoiceOver labels match visible titles; every page has non-empty subtitle and readable Increase Contrast / Reduce Motion fallbacks.
Status: done

### S-002 Probe runtime dependencies on startup and show inline readiness banner
As the user, when I open the app without `uv`, `ffmpeg`, or the active pipeline's worker extras installed, I see a quiet inline setup banner that takes me straight to Settings > Dependencies.
Screens: capture-queue-missing-deps, settings-dependencies
Depends: S-001
Acceptance:
- [unit] Dependency path resolver probes `/opt/homebrew/bin`, `~/.local/bin`, PATH, and `~/Library/Application Support/Multi Lock-on System/bin` in deterministic Apple Silicon priority order and classifies install source (`Homebrew`, `Standalone`, `App-Managed`, `Custom`).
- [snap] When a required dependency is missing, Capture & Queue displays a non-blocking inline banner with an "Open Dependencies Settings" button; when all are present, no banner appears.
- [self] Clicking the banner button opens Settings directly on the `Dependencies` tab.
UX:
- Flow: App launches -> silent background probe completes -> if active pipeline requirement is missing, inline banner slides/fades in at top of workspace -> click "Open Dependencies…" -> Settings opens to Dependencies tab.
- Surface: Inline status banner (information needing optional action; never a launch alert).
- States: checking (silent, no spinner unless >0.5s); missing dependencies (warning symbol + specific missing names + "Open Dependencies…" button); ready (banner hidden).
- Words: "Missing tools for Max Accuracy: ffmpeg, uv", button "Open Dependencies…", tooltip "Open Settings to install missing tools (⌘,)".
- Access: Banner uses icon + text (never color alone); button reachable by Tab; VoiceOver announces missing tools without stealing focus.
Status: done

### S-003 Manage uv and ffmpeg/ffprobe with one-click install, update, and custom path override
As the user, I install, update, reinstall, or locate `uv` and `ffmpeg`/`ffprobe` from `Settings > Dependencies` while watching a collapsible live command log.
Screens: settings-dependencies
Depends: S-002
Acceptance:
- [unit] `DependencyCommandBuilder` chooses `brew install/upgrade/reinstall uv` and `brew install/upgrade/reinstall ffmpeg` when Homebrew is present; otherwise it runs the `10C` verified installer that downloads the pinned arm64 `uv` tarball and static `ffmpeg`/`ffprobe` over HTTPS-only `curl`, checks each against a pinned SHA-256 (`shasum -a 256 -c`), ad-hoc re-signs with `codesign --force -s -` + `codesign --verify --strict`, and atomically moves it into `~/Library/Application Support/Multi Lock-on System/bin` (no `uv self update`).
- [snap] `Settings > Dependencies` shows version badges, detected paths, source tags (`Homebrew`, `Standalone`, `App-Managed`), per-row action button, `Locate…` button, top-level `Install / Update All`, and collapsible command log in light and dark mode.
- [self] Selecting a custom path via `Locate…` updates the stored override, re-probes version immediately, and registers an undoable change (`⌘Z`).
- [manual] Clicking `Install` / `Update` streams live command output and updates the row badge to `Ready` with no Terminal commands.
UX:
- Flow: `⌘,` -> Dependencies tab -> click `Install` / `Update` on a row or `Install / Update All` -> progress indicator + optional expanded log -> badge switches to `Ready` with version.
- Surface: Grouped `Form` tab inside `Settings` scene; `NSOpenPanel` file chooser for `Locate…`; inline `DisclosureGroup` for live log.
- States: missing (`Not Installed`, button `Install`); outdated (`Update Available`, button `Update`); running (indeterminate/determinate progress + `Stop`); ready (`Ready` + version + `Update`/`Reinstall`); error (inline message under row with retry action).
- Words: "Install / Update All", "Install", "Update", "Reinstall", "Locate…", "Show Command Log", "Hide Command Log".
- Access: Status badges combine SF Symbol + text; log uses monospaced selectable text; every row action is Tab-reachable and VoiceOver-labeled with tool name (e.g., "Update ffmpeg").
Status: done

### S-004 Sync bundled Python worker automatically and manage modular uv extras
As the user, when I launch a newly built app or toggle optional engine extras (`audio`, `mlx-vlm`, `mlx-lm`, `paddle`, `romanize`), the app automatically syncs updated Python source files into `~/Library/Application Support/Multi Lock-on System/worker/` and runs `uv sync` only when `pyproject.toml`, `uv.lock`, or selected extras change.
Screens: settings-dependencies
Depends: S-003
Acceptance:
- [unit] `WorkerSyncPlan` detects `.py`-only diffs (source copy without `uv sync`), `pyproject.toml`/`uv.lock` diffs (source copy + `uv sync`), and extra toggles (`--extra audio --extra mlx-vlm ...`).
- [unit] Python worker `pyproject.toml` defines `base` (`google-genai`, `pysubs2`, `pillow`, `numpy`, `httpx`, `openai`) and optional extras `audio`, `mlx-vlm`, `mlx-lm`, `paddle`, `romanize`, plus repository URL `https://github.com/MobiusGT/Multi-Lock-on-System`.
- [self] Reset Environment asks confirmation before deleting `.venv`, then rebuilds cleanly via `uv sync`.
- [unit] Every local package that Stage 2.5 needs has its own Dependencies entry, and readiness messages name that entry.
- [snap] Dependencies tab displays a checkbox for each optional extra, a one-click `Install` for Local Text LLM (mlx-lm), `Install / Update Selected Extras`, and destructive `Reset Environment` button cleanly aligned on the 4 pt grid.
UX:
- Flow: Dependencies tab -> toggle optional extras -> click `Install / Update Selected Extras` -> `uv sync` streams into log -> badge shows `.venv Ready` with installed extras; `Reset Environment` prompts confirmation dialog before wiping `.venv`.
- Surface: Inline section inside `Settings > Dependencies`; `.confirmationDialog` for destructive `Reset Environment`.
- States: unsynced (`Needs Sync`), syncing (`Syncing Python environment…` + `Stop`), ready (`Ready` + active extras summary), error (inline fix message + open log).
- Words: "Python Worker Environment", "Audio STT (mlx-whisper + mlx-audio)", "Local Vision LLM (mlx-vlm)", "Local Text LLM (mlx-lm)", "Local PaddleOCR (RapidOCR)", "Local Romanizers (Romaji, Pinyin, Korean)", "Install / Update Selected Extras", "Reset Environment…", confirmation "Reset Python Environment?" / "Reset".
- Access: Checkboxes use native `.toggleStyle(.checkbox)` with clear labels; confirmation dialog binds Return to confirm and Escape to Cancel.
Status: done

### S-005 Manage local Whisper and MLX VLM model cache
As the user, I view, download, verify, or delete cached local models (`kaiinui/kotoba-whisper-v2.0-mlx`, `mlx-community/whisper-large-v3-turbo`, and selected `mlx-vlm` checkpoints) with disk-size indicators in `Settings > Dependencies`.
Screens: settings-dependencies
Depends: S-004
Acceptance:
- [unit] Model cache scanner computes directory disk usage and presence state (`Not Downloaded`, `Verified`, `Incomplete`) under `~/Library/Application Support/Multi Lock-on System/models/`.
- [unit] Download progress follows real bytes, stays within 0 to 100% and never moves backward.
- [unit] Local LLM pickers list only architectures the locked `mlx-lm` can load, and saved choices it cannot load move to a supported model.
- [snap] Local Model Cache section lists each model with human-readable byte size, status badge, and `Download` / `Verify` / `Delete` actions.
- [self] Deleting a cached model asks confirmation ("Delete <Model Name>?") and updates the disk-size badge to `Not Downloaded`.
UX:
- Flow: Dependencies tab -> Local Model Cache section -> click `Download` (streams progress) or `Verify` or `Delete…` (confirmation dialog).
- Surface: Inline grouped section inside `Settings > Dependencies` + `.confirmationDialog` for deletion.
- States: not downloaded (`Download`), downloading (indeterminate bar + `Checking files…` until the size is known, then progress bar + percentage + bytes + `Stop`), ready (disk size + `Verify` + `Delete`), verification failed (inline message + `Redownload`).
- Words: "Local Model Cache", "Download", "Verify", "Delete", "Delete Model Cache?", "You can download it again later."
- Access: Progress announces stage and percent; delete confirmation repeats action name.
Status: done

### S-006 Configure pluggable stage engines and Keychain API keys
As the user, I configure independent engines, models, API keys (stored in macOS Keychain), and advanced parameters for all 5 pipeline stages in `Settings > Engines & Pipeline`, and run a 1-second `Test Engine` check on any stage.
Screens: settings-engines
Depends: S-001
Acceptance:
- [unit] `EngineRegistry` represents all 5 stages and every specified provider (`Apple Vision`, `PaddleOCR/RapidOCR`, `Frame-Delta`; `mlx-whisper`, `whisper.cpp`, `faster-whisper`, `Cloud STT`, `Disabled`; `Gemini API` with `MEDIUM`/`HIGH`/`ULTRA_HIGH`, `OpenAI/Claude/Custom`, `mlx-vlm`, `Ollama/llama.cpp`, `PaddleOCR`; `Deterministic`/`LLM`/`Disabled` Romanizer; `Cloud`/`Local`/`DeepL`/`Disabled` Translator; independent Stage 3.5 QA LLM).
- [unit] API keys persist via macOS Keychain service `com.mobiusgt.multi-lock-on-system` (never plaintext UserDefaults or SwiftData).
- [snap] `Settings > Engines & Pipeline` displays all 5 stage cards with active engine picker, model selector/custom input, status badge (`Ready`, `Not Downloaded`, `API Key Missing`, `Loaded in RAM`), `Test Engine` button, and collapsed `Advanced Parameters` disclosure in light and dark mode.
- [self] Clicking `Test Engine` updates the stage's inline result badge (latency/pass or actionable fix) without blocking the UI.
UX:
- Flow: `⌘,` -> Engines & Pipeline tab -> choose engine & model per stage -> enter API key if cloud (saved to Keychain on submit) -> click `Test Engine` -> inline status updates (`Ready — 240 ms` or actionable error).
- Surface: Grouped `Form` tab in `Settings` scene; inline `DisclosureGroup` for Advanced Parameters (temperature, batch size, scan FPS, thresholds); never nested modals.
- States: `Ready`, `Not Downloaded` (links to Dependencies), `API Key Missing` (focuses key field), `Loaded in RAM`, testing (inline spinner), test failed (inline error with fix).
- Words: "Stage 1 — Cue Detection", "Stage 1.5 — Audio Speech-to-Text", "Stage 2 — Vision OCR", "Stage 2.5 — Romanizer & STT Translator", "Stage 3.5 — Translation QA", "Test Engine", "Advanced Parameters".
- Access: Every badge pairs icon + text; SecureField has visible label and VoiceOver hint; advanced disclosure expands via Space/Return.
Status: done

### S-007 Switch Pipeline Presets from the main toolbar
As the user, I switch between `Max Accuracy (Hybrid Cloud + Local)`, `100% Local Offline (MLX)`, and `Fast Draft` from a compact picker in the main toolbar (or Pipeline menu), immediately updating active stage engines and readiness checks.
Screens: capture-queue
Depends: S-006
Acceptance:
- [unit] Switching Pipeline Preset maps deterministically to the expected stage engine combinations and preserves custom per-stage tweaks under `Custom`.
- [snap] Toolbar displays the compact Pipeline Preset picker cleanly in the leading/principal group with no overflow or clipping at minimum window width (light and dark).
- [self] Switching presets via toolbar or menu updates `Settings > Engines & Pipeline` live, recalculates missing-dependency banner, and supports `⌘Z` undo.
UX:
- Flow: Click Pipeline Preset picker in toolbar (or Pipeline > Pipeline Preset submenu) -> select preset -> engines update immediately and readiness banner refreshes -> `⌘Z` restores previous preset.
- Surface: Native toolbar `Menu` / `Picker` (a few related choices tied to one control) + mirrored menu bar submenu.
- States: named preset active; modified preset shows `Custom`; missing requirements for newly chosen preset immediately refresh inline banner.
- Words: "Max Accuracy", "100% Local Offline", "Fast Draft", tooltip "Choose the active extraction pipeline preset".
- Access: Keyboard-reachable via menu bar; VoiceOver reads current preset value.
Status: done

---

## Milestone 2 — FFmpeg Frame Scrubber, Zones, Masks, Style Samples & Show Presets

### S-008 Add videos, probe streams with ffprobe, and select Audio Track
As the user, I drop or add `.mkv`/`.mp4`/`.mov` files into Capture & Queue, see probed video/audio metadata, and have the Audio Track auto-selected from the active Show Preset's `sourceLanguage` (with a manual Audio Track picker override).
Screens: capture-queue-loaded
Depends: S-003
Acceptance:
- [unit] `FFprobeParser` parses multi-stream JSON (video codec/fps/dimensions + all audio tracks with ISO language tags, titles, channels) and auto-matches `ShowPreset.sourceLanguage` (e.g., `jpn` -> Japanese track, skipping commentary when a primary track matches).
- [snap] Capture & Queue shows video metadata bar and native Audio Track picker listing all detected tracks in light and dark mode.
- [self] Changing the active Show Preset's `sourceLanguage` updates auto-selected track unless the user manually pinned one.
UX:
- Flow: Drop `.mkv`/`.mp4`/`.mov` files, click `Add Video…`, or press `⌘O` -> off-main-actor `ffprobe` inspects video & audio streams -> job appears with video metadata bar and auto-matched Audio Track -> override Audio Track inline (pins override) or switch Show Preset (auto-updates unless pinned) -> `⌘Z` undoes track override.
- Surface: Inline metadata bar and `AdaptiveOptionPicker` inside Capture & Queue workspace; native `NSOpenPanel` for `Add Video…`; drag-and-drop onto window.
- States: empty (`No Videos Queued` + `Add Video…`), probing (`Probing streams…`), loaded (metadata + track picker or static label for single-track files), error (inline message + link to Dependencies).
- Words: "Add Video…", "Audio Track", "Show Preset", "Auto-matched", "Pinned", tooltip "Choose which audio track Stage 1.5 transcribes".
- Access: Single-track videos render static text via `AdaptiveOptionPicker` (no 1-item dropdown); full keyboard and VoiceOver labels on every control.
Status: done

### S-009 Scrub frames with FFmpeg and step frame-by-frame
As the user, I scrub any video (`.mkv`, 10-bit HEVC, AV1) smoothly using on-demand `ffmpeg` JPEG frame extraction (VideoToolbox hardware decode when available) and step one frame at a time with `←` / `→`.
Screens: capture-queue-loaded
Depends: S-008
Acceptance:
- [unit] `FFmpegFrameCommand` constructs fast seek (`-ss` before `-i`), VideoToolbox hwaccel args (with software fallback), and exact frame-timestamp math from probed FPS.
- [self] Rapid scrubbing cancels stale frame requests so memory stays flat and the latest timestamp renders without lag.
- [snap] Frame canvas shows current frame, `HH:MM:SS.mmm` timecode, scrubber bar, and `-1f` / `+1f` step buttons cleanly aligned.
UX:
- Name: Frame Scrubber (inline canvas and transport bar in `Capture & Queue`).
- Flow: Selecting a job extracts and displays the frame at the current scrub timestamp via `ffmpeg`; dragging the slider coalesces and cancels stale requests; clicking `-1s`/`-1f`/`+1f`/`+1s` or pressing `←`/`→` (`⇧←`/`⇧→`) steps cleanly by exact probed frame duration or 1 second.
- Where: Inline inside the `Capture & Queue` selected-job card above the Show Preset and Audio Track controls (no modal).
- States: Empty/missing media file message; loading indicator without flashing out the previous frame during scrubbing; decoded frame with aspect-matched letterbox and decode badge (`VideoToolbox`, `Software`, or `Preview`); non-blocking decode error banner.
- Words: `HH:MM:SS.mmm`, `Frame N`, `-1s`, `-1f`, `+1f`, `+1s`, tooltips "Back 1 second (⇧←)", "Previous frame (←)", "Next frame (→)", "Forward 1 second (⇧→)", "Drag to scrub through video frames".
- Access: VoiceOver labels on scrubber (`Timeline Position` with formatted timecode value) and all step buttons; arrow-key stepping scoped off text fields; respects Reduce Motion.
Status: done

### S-010 Draw interactive Bottom/Top Crop Zones and red Exclusion Masks
As the user, I draw, drag, and resize up to 2 Include Zones (`Bottom` default, optional `Top` for `\an8`) and 0–N red hatched Exclusion Masks on the video frame canvas using the custom `VideoCropOverlay` DesignKit component.
Screens: capture-queue-overlay, kit-gallery
Depends: S-009
Acceptance:
- [unit] Normalized coordinate math clamps rects inside `0...1`, converts cleanly to pixel rects for `ffmpeg` `crop` and `drawbox=color=black@1:t=fill`, and supports `⌘Z` undo/redo.
- [snap] `VideoCropOverlay` renders Bottom/Top zones, red hatched Exclusion Masks, corner handles, and captions in light/dark mode and in `KitGallery`.
- [self] Keyboard accessibility actions ("Move Up/Down/Left/Right", resize, toggle Top Zone, add/remove Exclusion Mask) work without a pointer.
- [unit] Each zone takes pointer input only inside its own box and handle pads. **Auto-Detect Zones** runs only on click, fits the zones to subtitles that recur across sampled frames, never cuts off the longest line, ignores corner watermarks, brief signs, vertical text and production credits, and applies as one `⌘Z` step. **Standard Scan** reads one frame every 10 s (at most 120) and **Full Scan** reads one every second.
UX:
- Name: `VideoCropOverlay` (DesignKit interactive normalized zone and mask overlay over the Capture frame canvas + `KitGallery` state viewer).
- Flow: Bottom include Zone is always active; user drags interiors to move or 8 pt corner handles to resize with live coded pixel readouts on dark scrim pills, toggles optional Top `\an8` Zone, and adds/removes 0–N red diagonally hatched Exclusion Masks. Every committed move, resize, toggle, add, or delete registers a single `⌘Z` undo step on the active Show Preset.
- Where: Directly overlaid on the aspect-fitted video frame in `Capture & Queue`, with an inline Zone & Mask control bar directly beneath the transport bar (no modal).
- States: `rest` (1.5 pt stroke, 10% fill), `hover` (2 pt stroke, handles shown), `selected` (2 pt stroke, solid corner handles), `dragging` (live pixel readout pill), `focused` (keyboard focus ring + arrow nudging), `disabled` (40% opacity).
- Words: "Bottom", "Top (\an8)", "Mask 1", "Top Zone (\an8)", "Add Exclusion Mask", "Remove Mask", "Auto-Detect Zones", "Standard Scan (Every 10 s)", "Full Scan (Every 1 s)", "Cancel Scan", "Reset Zones", plus `InfoPopoverButton` explaining Exclusion Masks (`drawbox` solid black fill before `crop`).
- Access: Distinct non-color patterns (solid = Bottom, dashed = Top, diagonal hatch = Exclusion Mask); keyboard nudging (4 px / 16 px Shift) & resize (`⌥`+arrows); VoiceOver announcements with pixel crop dimensions and named actions ("Move Up/Down/Left/Right", "Widen", "Narrow", "Increase Height", "Decrease Height", "Toggle Top Zone", "Add Exclusion Mask", "Remove Exclusion Mask").
Status: done

### S-011 Capture Target Style Samples from the current frame
As the user, I click `Capture Style Sample` on 1–2 frames showing typical target fansubs (regular and italic/secondary color) and attach them to the active Show Preset so Stage 2 distinguishes target subtitles from baked-in source signs.
Screens: capture-queue-loaded, presets-glossary
Depends: S-010
Acceptance:
- [unit] Style sample crops are saved as lossless PNGs under the preset's asset folder and referenced cleanly by relative filename.
- [snap] Captured Style Sample thumbnails appear inline under the canvas and in Presets & Glossary with remove action and hover preview.
- [self] Deleting a style sample is undoable via `⌘Z`.
UX:
- Name: Target Style Samples (inline capture button and thumbnail strip in `Capture & Queue` and `Presets & Glossary`).
- Flow: User scrubs to a frame with representative target fansubs, clicks `Capture Style Sample` to crop the active Include Zone (with Exclusion Masks applied) into a lossless PNG saved under the Show Preset's `samples/` folder, hovers a thumbnail to inspect a larger preview, and clicks Remove (`⌘Z` restores both the reference and PNG file).
- Where: Inline strip beneath the Zone & Mask control bar in `Capture & Queue` and in the active Show Preset editor in `Presets & Glossary` (hover popover for zoomed inspection; no modal dialogs).
- States: Empty hint ("Capture 1–2 frames showing regular and italic target subtitles"); 1–3 captured thumbnails with dimensions and hover preview; undoable removal.
- Words: "Target Style Samples", "Capture Style Sample", "Remove Style Sample", plus `InfoPopoverButton` explaining how Stage 2 uses Target Style Samples to reject baked-in source signs.
- Access: Every thumbnail announces its zone, timecode, and pixel dimensions; Remove button has explicit VoiceOver label and tooltip; respects Reduce Motion.
Status: done

### S-012 Manage Show Presets and Show Glossary
As the user, I create, edit, duplicate, delete, and apply Show Presets (zones, exclusion masks, style samples, source language, timing/cleanup defaults, and Show Glossary entries) across episodes.
Screens: presets-glossary
Depends: S-011
Acceptance:
- [unit] `ShowPreset` serializes/deserializes cleanly in SwiftData and exports deterministic preset & glossary hashes for Stage Cache invalidation.
- [snap] `Presets & Glossary` displays preset list, zone/mask summary, style sample strip, source language picker, timing rules, and inline editable Show Glossary table in light and dark mode.
- [self] Adding or editing a glossary term registers an undo action and marks downstream Stage 2/2.5/3.5 caches stale on jobs using that preset.
UX:
- Name: `Presets & Glossary` (two-column Show Preset manager and inline Show Glossary table).
- Flow: User picks or creates a Show Preset in the left list (or duplicates/deletes/applies it to the active job), edits its name, source language, timing/cleanup defaults, and Style Samples inline on the right, and adds/edits/removes Show Glossary entries (term, optional reading/alias, category). Every mutation registers a `⌘Z` undo action; glossary edits mark Stage 2, Stage 2.5, and Stage 3.5 caches stale on jobs using that preset.
- Where: Full workspace in the `Presets & Glossary` sidebar page (no modal dialogs; `FullRowDisclosure` for Timing & Cleanup defaults; `InfoPopoverButton` beside Glossary and Stage Cache hashes).
- States: Empty state with `New Preset…` primary button; populated master-detail view with inline editable rows, deterministic SHA-256 fingerprint summary, and stale-cache awareness.
- Words: "Show Presets", "New Preset…", "Rename…", "Save Preset", "Duplicate", "Apply to Selected Job", "Source Language", "Timing & Cleanup Defaults", "Show Glossary", "Add Term", "Term", "Reading / Alias", "Category".
- Access: Every editable field, picker, disclosure row (`FullRowDisclosure`), and row action has VoiceOver labels and `.help(...)` tooltips; `AdaptiveOptionPicker` used for all option pickers; respects Reduce Motion.
Status: done

---

## Milestone 3 — Stage 1 Cue Detection, Boundary Refinement, Temporal Median & Stage Cache

### S-013 Persist resumable per-stage cache with dependency fingerprints
As the user, each job caches its stage outputs under `~/Library/Application Support/Multi Lock-on System/jobs/<jobID>/`, automatically reusing valid cached stages and allowing `Re-run from Stage…` when I change an engine or glossary.
Screens: capture-queue-progress
Depends: S-008, S-012
Acceptance:
- [unit] `StageCacheManager` computes per-stage SHA-256 fingerprints and proves that changing Stage 2 VLM or Show Glossary invalidates Stage 2/2.5/3.5 while keeping Stage 1 and Stage 1.5 valid.
- [unit] Reopening a job reloads cached `stage1/cues.json` and `stage15/stt.json` without re-running `ffmpeg`.
- [snap] Job inspector shows per-stage cache badges (`Cached`, `Stale`, `Running`, `Pending`) and a `Re-run from Stage…` menu.
UX:
- Name: Per-Stage Cache & `Re-run from Stage…` menu (in the trailing Job Inspector and job metadata summary).
- Flow: Each job writes resumable stage outputs (`stage1/cues.json`, `stage15/stt.json`, `stage2/ocr.json`, `stage25/enrich.json`, `stage35/qa.json`) and a SHA-256 `manifest.json` under `jobs/<jobID>/`. Changing Stage 2 VLM or Show Glossary immediately flips downstream Stage 2/2.5/3.5 badges to `Stale` while keeping Stage 1 and 1.5 `Cached`; choosing an item in `Re-run from Stage…` clears that stage and its dependents and queues an immediate re-run.
- Where: Native trailing Job Inspector (`InspectorPanel`, toggleable via `⌃⌘I` or toolbar) with inline `StatusBadge` pills and a native `Menu("Re-run from Stage…")` (no modal dialog).
- States: `Cached` (green check), `Stale` (amber warning), `Running` (blue active), `Pending` (neutral clock), `Disabled` (neutral minus).
- Words: "Stage Cache", "Cached", "Stale", "Running", "Pending", "Disabled", "Re-run from Stage…", "Clear Job Cache", plus `InfoPopoverButton` explaining dependency-based cache reuse.
- Access: Every stage badge pairs color with SF Symbol and text label; `Re-run from Stage…` menu has full keyboard navigation and `.help(...)` tooltip.
Status: done

### S-014 Run pluggable Stage 1 cue detection with Apple Vision default
As the user, I run Stage 1 to pipe masked (`drawbox`), cropped frames at configurable FPS (default `4 fps`) into Apple Vision (`VNRecognizeTextRequest`, `.accurate`)—or alternatively PaddleOCR/RapidOCR or Frame-Delta—and cluster consecutive frames into subtitle cues.
Screens: capture-queue-progress
Depends: S-010, S-013
Acceptance:
- [unit] `CueClusterer` groups consecutive frames using normalized text similarity + perceptual image hash (`similarity_threshold`, `max_merge_gap`) and splits cleanly on subtitle transitions.
- [unit] `FFmpegStage1Pipeline` builds valid `drawbox` exclusion filters before `crop` so masked timestamps/watermarks never trigger cues.
- [unit] `SubtitleNoiseFilter` drops stray letters, symbols and blips under 120 ms, removes junk lines around real dialogue, and keeps short lines such as `No!`, `- Wait!` and `03`. The summary counts what was filtered.
- [self] Stage 1 executes off the main actor, streams live progress (`Scanning frame 420 / 5,760…`), and responds to `Stop` (`⌘.`) within 1 second.
UX:
- Name: Stage 1 Cue Detection & Live Extraction Progress (inline progress strip in `Capture & Queue` + Stage 1 Advanced Parameters in `Settings > Engines & Pipeline`).
- Flow: Clicking `Extract` (`⌘R`) switches the Dock icon to the active lock-on state, streams masked (`drawbox`) and cropped frames from `ffmpeg` into Apple Vision (`VNRecognizeTextRequest`, `.accurate`) off the main actor, detects edge-clipped text boxes via `EdgeClipDetector`, clusters consecutive frames into cues, writes `stage1/cues.json`, and updates live progress (`Scanning frame X / Y…`). Clicking `Stop` (`⌘.`) terminates `ffmpeg` within 1 second and restores the dark green standby Dock icon.
- Where: Inline progress bar and status row directly inside `SelectedJobMetadataCard` when active; Auto-Expand Crop toggle, edge margin, and max steps inside Stage 1 `FullRowDisclosure("Advanced Parameters")` in `Settings > Engines & Pipeline` (no modal dialogs).
- States: Idle (`Extract`), Scanning (`Scanning frame X / Y…` + determinate `ProgressView` + `Stop`), Cached reuse notice, Completed summary (`N cues detected`), Cancelled cleanly, Error banner if `ffmpeg` fails.
- Words: "Extract", "Stop", "Scanning frame X / Y…", "Auto-expand crop on clipped text", "Edge margin", "Max expansion steps", plus `InfoPopoverButton` explaining how auto-expand prevents clipped 3-line or wide subtitles.
- Access: Live progress announces stage and completion percent; `Stop` button mirrors `Pipeline > Stop` (`⌘.`); respects Reduce Motion.
Status: done

### S-015 Time every cue to the frame and generate temporal-median crops
As the user, every Stage 1 cue gets frame-accurate start/end timestamps from one sequential decode of its zone and a clean full-color RGB crop computed from the pixel-wise temporal median of 3–5 middle frames (with sharpest-frame fallback).
Screens: capture-queue-progress
Depends: S-014
Acceptance:
- [unit] `SubtitleTimingRefiner` follows the subtitle's own strokes, so a moving background, a scene cut or an OCR slip neither splits a cue nor moves its times. Cues without steady strokes fall back to reading frames.
- [unit] `Stage1TimingAccuracyTests` extracts long-GOP `.avi` and `.mkv` clips with a moving background and rapid cuts: every start and end within 100 ms and no line split.
- [unit] Only **Run Cleanup** stretches short cues or closes small gaps. Stages 2 and 3 leave cue times alone.
- [unit] Temporal median compositor reduces moving-background variance across 3–5 synthetic frames while keeping static text pixels crisp, falling back to the highest-Laplacian-variance frame when motion is minimal or cue is very short.
- [unit] Output crops are saved as full-color RGB PNGs inside `jobs/<jobID>/stage1/crops/` (no fragile binarization).
UX:
- Name: Stage 1 Boundary Refinement, Temporal-Median Crops & Auto-Expand Re-Crop (seamless phase inside Stage 1 progress bar + cue metadata).
- Flow: After scanning a zone, Stage 1 decodes it once from start to end without seeking, finds the first and last frame of each cue, composites 3–5 middle frames via pixel-wise temporal median (or sharpest Laplacian fallback), automatically expands only touched crop edges (`+15%` vertical / `+10%` horizontal, up to 2 passes while preserving all red Exclusion Masks) whenever `EdgeClipDetector` flags a clipped subtitle, and saves clean full-color RGB PNG crops inside `jobs/<jobID>/stage1/crops/`.
- Where: Inline progress text (`Timing cue X / Y…`, `Refining cue X / Y…`) inside `Capture & Queue`'s active extraction card, plus `auto-expanded` count in the completed job summary (no extra modal).
- States: Scanning -> Timing cues (`Timing cue 2 / 8…`) -> Refining cues (`Refining cue 2 / 8…`) -> Completed (`N cues, M auto-expanded, K noise filtered`) -> Cached reuse on reopen.
- Words: "Timing cue X / Y…", "Refining cue X / Y…", "Stage 1 complete (N cues, M auto-expanded, K noise filtered)".
- Access: Progress bar updates smoothly with VoiceOver status announcements; respects Reduce Motion.
Status: done

---

## Milestone 4 — Pluggable Stage 2 Python Worker & Memory Handoff

### S-016 Communicate with uv-managed Python worker over structured JSON stdio
As the user, the Swift app runs `multi_lock_on_system_worker` via `uv run` using typed NDJSON messages over `stdin`/`stdout` with streaming progress events, cancellation, and automatic worker source sync.
Screens: capture-queue-progress
Depends: S-004, S-013
Acceptance:
- [unit] Swift `WorkerProtocol` and Python `multi_lock_on_system_worker.main` pass round-trip schema tests for `test_engine`, `stage1`, `stage15_stt`, `stage2_ocr`, `stage25_enrich`, and `stage35_qa` commands and progress events.
- [unit] Canceling a job cleanly terminates the worker subprocess with zero orphaned Python processes.
- [self] App launch syncs modified worker `.py` files automatically before running `Test Engine`.
UX:
- Name: Python Worker NDJSON Bridge & Auto-Sync (invisible background bridge surfacing inline status in `Test Engine` and `Capture & Queue` progress strip).
- Flow: Before running `Test Engine` or any Python-backed pipeline stage, the app automatically syncs updated bundled `.py` files into the runtime worker directory without re-running `uv sync`, then communicates with `multi_lock_on_system_worker` over newline-delimited JSON (`stdin`/`stdout`), streaming determinate progress updates to the inline progress strip and terminating the full process tree immediately on `Stop` (`⌘.`).
- Where: Inline stage readiness badge & status note inside `Settings > Engines & Pipeline`, and inline progress strip inside `Capture & Queue` (no extra dialogs or modals).
- States: Idle, Syncing sources, Streaming progress, Ready with latency & worker version, Cancelled cleanly, Error with human-readable cause.
- Words: "Test Engine", "Python worker ready", "Stopped".
- Access: Status badges pair SF Symbols with text; `Stop` (`⌘.`) cancels in-flight Python worker jobs cleanly.
Status: done

### S-017 Build numbered contact sheets with Target Style Samples for Stage 2
As the user, Stage 2 stitches consecutive cleaned cue crops into numbered vertical contact sheets (15–20 cues per sheet, dark separator bars, bold `#001` headers) and attaches the preset's Target Style Samples for multi-line visual context.
Screens: capture-queue-progress
Depends: S-015, S-016
Acceptance:
- [unit] Python `contact_sheet.py` produces deterministic vertical PNG sheets with bold `#001`–`#020` headers, separator bars, exact ID mapping, and handles mixed Bottom/Top cue widths cleanly.
- [unit] Batch splitter preserves overlapping context metadata (neighbor cues, Show Glossary, aligned STT snippets) per sheet.
- [unit] Local vision models get one crop per call instead of a sheet. Crops under 180 px are enlarged 2x or 3x with Lanczos, so SD letter shapes stay legible.
UX:
- Name: Stage 2 Contact Sheet Builder & Context Batching (internal Stage 2 visual preprocessing persisted under `jobs/<jobID>/stage2/sheets/`).
- Flow: Before calling the selected Stage 2 Vision OCR provider, the worker batches 15–20 consecutive Stage 1 cue crops into deterministic vertical PNG contact sheets (`#001`–`#020` bold headers, dark separator bars, centered mixed Bottom/Top widths without distortion), attaches the Show Preset's Target Style Samples as visual anchors, and packages overlapping neighbor cues, Show Glossary terms, and aligned STT snippets per sheet.
- Where: Persisted inside `jobs/<jobID>/stage2/sheets/` with live progress surfaced in `Capture & Queue`'s inline extraction bar (no extra UI dialogs).
- States: Building sheet `1 / N` -> Ready for Stage 2 Vision OCR.
- Words: "Building contact sheet X / Y…".
- Access: High-contrast header bars and lossless RGB output ensure accurate machine reading without visual distortion.
Status: done

### S-018 Run pluggable Stage 2 Vision OCR providers with structured JSON output
As the user, Stage 2 transcribes contact sheets using my selected provider (`Gemini API` via `google-genai` with configurable `media_resolution`, `OpenAI / Claude / Custom Vision API`, `Local MLX Vision LLM` via `mlx-vlm`, `Ollama / llama.cpp`, or `PaddleOCR Local`) and returns strict per-cue JSON separating dual speakers and flagging baked-in source hardsubs/noise.
Screens: settings-engines, capture-queue-progress
Depends: S-006, S-017
Acceptance:
- [unit] Provider registry validates structured JSON schema (`id`, `text`, `italic`, `is_dual_speaker`, `secondary_text`, `is_source_hardsub_or_noise`, `noise_reason`, `confidence`) and retries malformed batches cleanly.
- [unit] Gemini provider wires `media_resolution` (`MEDIUM`, `HIGH`, `ULTRA_HIGH`) and prompt rules (verbatim punctuation, `♪`, casing, `I`/`l`/`1` resolution via glossary + STT context, dual speaker separation, source hardsub rejection).
- [unit] A crop without a subtitle comes back as empty text. A stray letter that Stage 1 read there is marked as noise, and real words get an `OCR Mismatch` flag.
- [unit] Local MLX/PyTorch stages invoke explicit memory handoff (`mx.metal.clear_cache()` / subprocess recycling) before handing off to the next heavy local stage.
UX:
- Name: Pluggable Stage 2 Vision OCR & Unified Memory Handoff (runs seamlessly after Stage 1 inside `Capture & Queue`'s inline progress bar and updates Job Inspector Stage 2 cache badge).
- Flow: Stage 2 streams numbered contact sheets + Target Style Samples + Show Glossary + aligned STT context to the selected provider (`Gemini API` with `media_resolution` + Gemini 4 `thinking_level`, `OpenAI / Claude / Custom`, `Local MLX Vision LLM`, `Ollama / llama.cpp`, or `PaddleOCR Local`), validates strict per-cue JSON with automatic malformed-batch retries, persists `jobs/<jobID>/stage2/ocr.json`, syncs dual-speaker / noise / clipped-text metadata onto `SubtitleCue`, and explicitly releases MLX/PyTorch unified memory (`mx.metal.clear_cache()` + subprocess exit) before the next heavy stage.
- Where: Inline progress strip (`Transcribing sheet X / Y…`) inside `Capture & Queue` and `Stage 2 · Vision OCR` cache pill in the trailing Job Inspector (no modal dialogs).
- States: Building contact sheets -> Transcribing sheet `X / Y` (local models: cue `X / Y`) -> Releasing local model memory -> Completed (`Cached`) -> Retry notice on malformed JSON -> Error banner on missing key/network error.
- Words: "Transcribing sheet X / Y…", "Transcribing cue X / Y…", "Releasing unified memory…", "Stage 2 complete".
- Access: Live progress updates VoiceOver status; `Stop` (`⌘.`) terminates the Python worker tree cleanly with zero orphaned processes.
Status: done

---

## Milestone 5 — Stage 1.5 Audio STT, Missing-Line Detector, Stage 2.5 Enrichment & Stage 3.5 QA

### S-019a Detect floating typeset signs and missed lines via fast full-episode sweep
As the user, Stage 1 samples the full frame (`0.5–4.0 fps`, default `2.0 fps`) outside my Bottom/Top zones and red Exclusion Masks, filters by script (`Latin / English Only` by default so raw in-world Japanese signs are ignored), drops single-frame flashes, finds the exact first and last frame of each sign with `SubtitleTimingRefiner`, saves exact `typesetBounds` for `.ass` `\pos(x,y)`, and queues them to Stage 2 tagged `isTypesetSweepProbe = true`.
Screens: settings-engines, capture-queue-progress
Depends: S-015
Acceptance:
- [unit] `TypesetSweepFilter` ignores pure CJK/Kana signs under `Latin / English Only` while keeping English/Latin signs, and `DynamicSignTracker` rejects single-frame flashes, credits, logos and moving text while holding stationary signs without repeating zone dialogue.
- [unit] `TypesetSweepFFmpeg` blacks out all Exclusion Masks via `drawbox` and scales frames to `≤ 720p`.
- [self] Live Stage 1 extraction catches a floating English sign outside the Bottom zone (`isTypesetSweepProbe = true` + `typesetBounds`) while ignoring a raw in-world Japanese sign (`渋谷駅`).
UX:
- Name: Full-Episode Typeset & Missing-Text Sweep (configurable inside Stage 1 `Advanced Parameters` in `Settings > Engines & Pipeline`, runs automatically at the end of Stage 1).
- Flow: After Bottom/Top cue refinement completes, Stage 1 streams a sparse 720p pass (`1.0 fps`) with Bottom/Top zones and Exclusion Masks blacked out, filters detected text by the selected script filter (`Latin / English Only` default), clusters multi-frame persistent text while dropping single-frame flashes, refines boundaries + temporal-median crops, and forwards `[TYPESET PROBE]` crops to Stage 2 with saved normalized screen bounds.
- Where: Inline inside `Settings > Engines & Pipeline` -> Stage 1 `Advanced Parameters` disclosure (`Full-episode typeset & missing-text sweep` toggle, `Sweep frame rate` slider, `Script filter` picker with `?` info popover) and `Capture & Queue` inline progress strip (`Running full-frame Typeset Sweep…`).
- States: Disabled (skipped cleanly) | Enabled (`Running full-frame Typeset Sweep…`) -> Saved in `stage1/cues.json` (`typeset_XXXX.png`) & synced to `SubtitleCue`.
- Words: "Full-episode typeset & missing-text sweep", "Sweep frame rate", "Script filter", "Latin / English Only", "Running full-frame Typeset Sweep…".
- Access: Every control has `.help(...)` tooltip and `InfoPopoverButton` explaining how raw in-world Japanese signs are ignored while floating English signs/title cards are caught.
Status: done

### S-019 Extract selected Audio Track and run pluggable Stage 1.5 STT
As the user, Stage 1.5 extracts audio from the job's selected `Audio Track` via `ffmpeg` and transcribes timestamped segments using my chosen STT engine (`mlx-whisper` with `kotoba-whisper-v2.0-mlx` / `whisper-large-v3-turbo`, `whisper.cpp`, `faster-whisper`, `Cloud STT`, or `Disabled`).
Screens: capture-queue-progress
Depends: S-008, S-016
Acceptance:
- [unit] Audio extractor maps `selectedAudioTrackIndex` (`-map 0:a:<idx>`) to 16 kHz mono WAV cached under `jobs/<jobID>/stage15/audio.wav`.
- [unit] Python `stage15_stt.py` normalizes outputs from every provider into one canonical `STTSegment` JSON schema (`start_ms`, `end_ms`, `language`, `text`, optional `words`) and releases MLX Metal cache on exit.
UX:
- Name: Stage 1.5 Audio Extraction & Pluggable STT (runs seamlessly inside `Capture & Queue`'s inline progress strip and updates the `Stage 1.5 · Audio STT` cache badge in the Job Inspector).
- Flow: Extracts the job's selected `Audio Track` (`-map 0:a:<idx>`) to 16 kHz mono WAV (`jobs/<jobID>/stage15/audio.wav`), transcribes via `mlx-whisper` (defaulting to `kotoba-whisper-v2.0-mlx` for Japanese and `whisper-large-v3-turbo` otherwise), `gemini-3.5-transcribe` (5-minute overlapping chunks with Show Glossary, `rate_limit.py` per-chunk checkpointing, and drift-free merge), LAN `/v1/audio/transcriptions`, `whisper.cpp`, or `faster-whisper`, persists canonical `jobs/<jobID>/stage15/stt.json`, and releases MLX Metal unified memory before Stage 2.
- Where: Inline extraction progress strip inside `Capture & Queue`, `Stage 1.5 · Audio STT` cache pill & `Re-run from Stage 1.5` action in the trailing Job Inspector & `Pipeline` menu (no extra modals).
- States: Disabled (skipped cleanly) | Extracting Audio Track #N -> Transcribing chunk X / Y -> Paused (Rate Limited) with Resume Now banner -> Releasing unified memory -> Cached (`N segments`).
- Words: "Extracting Audio Track #N to 16 kHz WAV…", "Transcribing audio chunk X / Y…", "Stage 1.5 STT complete".
- Access: Live progress updates VoiceOver status; `Stop` (`⌘.`) terminates the worker tree cleanly; prolonged cloud rate-limit waits restore the standby Dock icon.
Status: done

### S-020 Detect silently missed subtitle lines via STT gap cross-check
As the user, whenever spoken audio exceeds my configurable threshold (default `>= 1.0 s`) with zero overlapping Stage 1 OCR cue, the pipeline extracts a midpoint full-frame + zone snapshot and queues it to Stage 2 as a `missing_line_probe`.
Screens: flagged-review
Depends: S-015, S-019
Acceptance:
- [unit] `MissingLineDetector` finds every spoken segment `>= thresholdMs` with no overlapping OCR cue, merges adjacent gap windows cleanly, and ignores intervals inside silent/non-speech pauses.
- [unit] Probe snapshots feed into Stage 2; confirmed text creates a flagged `SubtitleCue` (`isMissingLineProbe = true`), while empty frames are discarded cleanly.
UX:
- Name: Audio-Driven Missing-Line Gap Detector (automatic Stage 1.5 -> Stage 2 cross-check governed by `Missing-line gap threshold` in Stage 1.5 `Advanced Parameters`).
- Flow: Before building Stage 2 contact sheets, `MissingLineDetector` compares Stage 1.5 STT segments against Stage 1 (+ Typeset Sweep) OCR timelines, filters music/SFX/silence hallucinations, merges adjacent uncovered speech windows, extracts a masked full-frame midpoint snapshot (`probe_<cue UUID>.png`) for each window `>= thresholdMs`, queues it to Stage 2 tagged `[MISSING PROBE]`, discards empty/noise frames cleanly, and inserts confirmed recovered lines into SwiftData flagged with `"Missed-Line Probe"` for fast review.
- Where: Inline extraction progress strip (`Extracting Missing-Line Probe X / Y…`) and completed summary (`N missed recovered`) inside `Capture & Queue`, with recovered cues highlighted by the `Missed-Line Probe` badge in `Flagged Review` (no modal alerts).
- States: No gaps -> Normal Stage 2 | Gaps found -> `Extracting Missing-Line Probe X / Y…` -> Empty/noise discarded | Confirmed text -> `Missed-Line Probe` flagged `SubtitleCue`.
- Words: "Extracting Missing-Line Probe X / Y…", "Missed-Line Probe", "N missed recovered".
- Access: Every recovered probe cue receives a clear text + SF Symbol badge (`Missed-Line Probe`) rather than color alone and enters the unverified Flagged Review queue automatically.
Status: done

### S-021 Enrich STT segments with pluggable Stage 2.5 Romanizer and English Translator
As the user, Stage 2.5 generates phonetic romanization (`cutlet`/`pykakasi`, `pypinyin`, `korean-romanizer`, or context-aware LLM) and context-aware English STT translations (batched with Show Glossary via Cloud LLM, Local LLM, or DeepL/OpenAI-compatible endpoint) aligned by timestamp to every cue.
Screens: stt-compare
Depends: S-019
Acceptance:
- [unit] Deterministic local romanizers produce accurate Romaji/Pinyin/Korean romanization offline with zero API calls; LLM romanizer/translator batches include Show Glossary terms.
- [unit] Timestamp aligner attaches overlapping `STTSegment` records to every `SubtitleCue` and persists results to `jobs/<jobID>/stage25/enrich.json`.
UX:
- Name: Stage 2.5 STT Romanization & JP→EN Translation Enrichment (runs off-main with per-batch `rate_limit.py` checkpointing and populates the 4-layer STT tracks on every `SubtitleCue`).
- Flow: Runs deterministic offline romanization (`cutlet`/`pykakasi` for Japanese, `pypinyin` for Chinese, `korean-romanizer` for Korean) with zero API calls or context-aware LLM romanization, then batches JP→EN translation with neighboring lines + Show Glossary via Cloud LLM, Local MLX/Ollama, LAN Server, or DeepL, persists `jobs/<jobID>/stage25/enrich.json`, aligns overlapping Original/Romanized/English STT onto each `SubtitleCue`, and flags obvious OCR-vs-STT meaning mismatches with `"STT Meaning Divergence"`.
- Where: Inline progress strip (`Enriching STT batch X / Y…`) inside `Capture & Queue`, `Stage 2.5 · Enrichment` cache pill & `Re-run from Stage 2.5` action in the trailing Job Inspector & `Pipeline` menu (no extra modals).
- States: Deterministic offline (instant) | Batched LLM/DeepL (`Enriching STT batch X / Y…`) | Paused (Rate Limited) with Resume Now banner | Releasing unified memory (local LLM) | Cached (`N enriched segments`).
- Words: "Romanizing N STT segments locally…", "Enriching STT batch X / Y…", "Stage 2.5 complete", "STT Meaning Divergence".
- Access: Divergence flags pair clear text badges with symbols rather than color alone; `Stop` (`⌘.`) cancels in-flight batches cleanly while preserving completed checkpoints.
Status: done

### S-022 Run optional Stage 3.5 Translation / Idiom QA and track Release Notes
As the user, when I enable Translation QA, an independent LLM compares verified OCR subtitles against aligned source STT and STT English translation to flag suspected mistranslations or mangled idioms without modifying my subtitle text, and logs approved revisions for `<filename>_release_notes.md`.
Screens: flagged-review, stt-compare
Depends: S-018, S-021
Acceptance:
- [unit] Stage 3.5 QA never mutates `SubtitleCue.editedText`; it writes advisory `qaFlagReason` and `qaSuggestion` marked as AI-generated.
- [unit] Accepting a translation edit records `(timestamp, original, revised, audioContext, rationale)` and renders a clean Markdown table in `<filename>_release_notes.md`.
UX:
- Name: Optional Stage 3.5 Translation / Idiom QA & Release Notes (disabled by default per job for verbatim rips; strictly advisory-only when run).
- Flow: Sends verified OCR English alongside aligned source STT, STT English, and Show Glossary via `rate_limit.py` checkpointing to `gemini-4-neon` (`thinking_level: medium`), OpenAI/Claude, Local MLX, or LAN LLM; returns suggestions ONLY for suspected mistranslations or mangled idioms, stores advisory `qaFlagReason` / `qaSuggestion` (`qaSuggestionIsAI = true`) without ever mutating `SubtitleCue.editedText`, and whenever the user explicitly accepts a revision, records `(timestamp, original, revised, audioContext, rationale)` for `<filename>_release_notes.md`.
- Where: Inline progress strip (`Auditing translations batch X / Y…`) inside `Capture & Queue`, `Stage 3.5 · QA` cache badge & `Re-run from Stage 3.5` action in the trailing Job Inspector & `Pipeline` menu, and advisory QA cards/badges in `Flagged Review` / `STT Compare` (no blocking dialogs).
- States: Disabled (default for verbatim rips) | Auditing translations batch X / Y | Paused (Rate Limited) | Cached (`N advisory notes`) -> User explicitly accepts/edits -> Logged to `revisions.json` & `<filename>_release_notes.md`.
- Words: "Auditing translations batch X / Y…", "AI QA Suggestion", "Stage 3.5 QA complete", "Translation Release Notes".
- Access: AI suggestions are explicitly labeled `AI QA Suggestion` (never silently applied), and badges pair SF Symbols with text.
Status: done

---

## Milestone 6 — Cleanup Engine, Dual Review Workspaces, Export & Batch Queue

### S-023 Run Subtitle Edit-style cleanup, timing polish, and multi-signal A/B cross-check
As the user, Stage 3 automatically fixes common OCR artifacts (`I`/`l`/`1` swaps, double spaces, dropped spaces, orphaned punctuation), auto-verifies high-confidence A/B agreements, and attaches structured reason badges to anomalies. **Run Cleanup** also polishes timings (minimum display duration, short gaps, overlaps).
Screens: flagged-review, kit-gallery
Depends: S-018, S-020
Acceptance:
- [unit] `SubtitleCleanup` passes comprehensive unit tests for `I`/`l`/`1` heuristics, VideOCR dropped-space recovery, Subtitle Edit punctuation/spacing rules, overlap resolution, min display time, and short-gap merging.
- [unit] Multi-signal classifier assigns exact flags (`OCR Mismatch`, `Missed-Line Probe`, `Dual Speaker`, `Source Hardsub / Noise`, `Unknown Term`, `STT Meaning Divergence`) and computes token-level A/B diff spans for `OCRDiffStrip`.
- [snap] `OCRDiffStrip` renders cleanly in light/dark mode and Increase Contrast / Differentiate Without Color in `KitGallery`.
UX:
- Name: Stage 3 Subtitle Edit-Style Cleanup & Multi-Signal Cross-Check (runs automatically right after Stage 2 Vision OCR and produces structured anomaly badges + inline diff tokens).
- Flow: Removes junk lines such as `x=WJ` or `- *`, repairs OCR spacing, punctuation, dropped spaces, and `I`/`l`/`1` confusions using Show Glossary terms, polishes per-zone timestamps only on **Run Cleanup** (minimum display time, short-gap merge, overlap clamping without colliding Top `\an8` signs with Bottom dialogue), auto-verifies high-confidence A/B matches, flags remaining anomalies with explicit text + symbol reason badges, and computes word/character-level diff spans for `OCRDiffStrip`.
- Where: Runs seamlessly after Stage 2 (and refreshes whenever Show Glossary or review edits update) with reason badges surfaced inside `Flagged Review` and `STT Compare` (no extra modal).
- States: Auto-verified (hidden from `Flagged Only` default view) | Flagged with one or more exact badges (`OCR Mismatch`, `Missed-Line Probe`, `Dual Speaker`, `Source Hardsub / Noise`, `Typeset`, `Clipped Text`, `Unknown Term`, `STT Meaning Divergence`, `Translation QA`).
- Words: "OCR Mismatch", "Missed-Line Probe", "Dual Speaker", "Typeset", "Unknown Term", "STT Meaning Divergence", "Translation QA".
- Access: Every flag pairs a distinct SF Symbol with its readable label rather than relying on color alone.
Status: done

### S-024 Triage anomalies rapidly in the Flagged Review queue
As the user, I filter cues (`Flagged Only | Missing Probes | Typeset | Translation QA | All Cues | Noise`), inspect each cue's cropped frame, inline `OCRDiffStrip`, and flag badges, edit inline if needed, and press `Return` to Verify and advance.
Screens: flagged-review
Depends: S-023
Acceptance:
- [snap] `Flagged Review` renders filter bar, cue list, cropped frame preview, editable text field, `OCRDiffStrip`, reason badges, and Verify action cleanly in light and dark mode.
- [self] Pressing `Return` marks the cue verified, advances to the next flagged cue, and `⌘Z` undoes verification and restores selection.
- [self] Context menu on every cue offers Verify, Mark as Noise, Split Cue, Combine with Next (or Combine Selected Lines), and Delete (no shortcuts in context menu; all mirrored in Cue menu).
UX:
- Name: Flagged Review Queue & `OCRDiffStrip` (keyboard-first triage workspace replacing the placeholder in the `Flagged Review` sidebar item).
- Flow: Opens on `Flagged Only` by default with live count pills (`Flagged Only`, `Missing Probes`, `Typeset`, `Translation QA`, `All Cues`, `Noise`); selecting any cue displays its cropped full-color frame (click or `Space` opens full-frame inspection sheet), always-editable subtitle text field with live CPS, inline `OCRDiffStrip`, reason badges (plus one-click `Add to Show Glossary` for unknown terms), optional Stage 3.5 AI QA suggestion card with `Accept Revision`, quick toggles (`Italic`, `Top \an8`, `Dual Speaker`, `Typeset`, `Noise`, `Delete`), audio clip playback, and `Return` / `⌘Return` Verify & Advance with full `⌘Z` undo.
- Where: `Flagged Review` sidebar workspace and `2. OCRDiffStrip` section of `KitGallery`; full-frame inspection opens in a clean dismissible sheet (`Esc` / `Done`).
- States: No Cues -> Go to Capture & Queue | All Flagged Verified -> Show All Cues / Export | Active triage with live counts, audio playback, and inline diffing.
- Words: "Flagged Only", "Missing Probes", "Typeset", "Translation QA", "All Cues", "Noise", "Verify & Next", "Accept Revision", "Full Frame (Space)".
- Access: `OCRDiffStrip` adds `[- ...]` / `[+ ...]` markers and underlines in Differentiate Without Color; context menus omit keyboard shortcuts while all actions are mirrored in the `Cue` menu bar.
Status: done

### S-025 Cross-check and inline-edit cues in the 4-layer STT Compare workspace
As the user, I inspect and edit non-English audio/subs directly in the `STT Compare` workspace (card view or compact split-table view) using the 4-layer `STTCompareCard` with live CPS indicator, `-50ms`/`+50ms` timing nudges, toggleable Original / Romanized / English STT sub-rows, `Copy to Editor` / `Insert Below`, `⌘↓`/`⌘↑` navigation, `⌘Return` Verify & advance, and `⌥Space` clip audio playback while typing.
Screens: stt-compare, stt-compare-table, kit-gallery
Depends: S-021, S-023
Acceptance:
- [snap] `STTCompareCard` and both Card and Split-Table layouts render cleanly in light/dark mode (with toolbar pills toggling Original / Romanized / English STT tracks) and in `KitGallery`.
- [unit] Every row image is cut from the same still that opens on click, also after filtering, reordering or retiming.
- [self] Pressing `⌥Space` while focused inside the cue's text editor plays/pauses the exact `[startMs, endMs]` audio clip from `stage15/audio.wav` without losing cursor position.
- [self] `⌘↓`/`⌘↑` moves focus directly between cue editors, `⌘Return` verifies & advances, `⌘I` toggles Italic, `⌘Z` undoes every text/timing/toggle edit, and `⌘F` searches OCR + Original + Romanized + English STT simultaneously.
UX:
- Name: 4-Layer STT Compare & Inline Edit Workspace + `STTCompareCard` (`DesignKit` Component #3).
- Flow: Switch between `Detailed` and `Compact` (18m, before `4-Layer Cards` and `Compact Split Table`), toggle `Original STT` / `Romanized` / `English STT` pills independently, search across OCR and all 3 STT tracks simultaneously (`⌘F`), edit subtitle text inline with live CPS, nudge start/end timestamps (`-50ms`/`+50ms`), copy/insert aligned English STT with automatic Release Notes tracking, press `⌘↓`/`⌘↑` to jump cursor between cue editors, `⌘Return` to verify & advance, and `⌥Space` to play/pause the cue's exact audio clip even while typing.
- Where: `STT Compare` sidebar workspace (`Detailed` and `Compact`) and `3. STTCompareCard` section of `KitGallery`.
- States: No Transcript -> Go to Capture & Queue | Detailed | Compact | Playing Audio Clip (`Stop`) | Meaning Divergence warning tint on English STT row.
- Words: "Detailed", "Compact", "Original STT", "Romanized", "English STT", "Copy to Editor", "Insert Below", "Play / Stop".
- Access: `⌥Space` intercepts Option-Space cleanly inside editors without typing non-breaking space or losing cursor focus; all controls carry `.help(...)` tooltips and an inline `?` shortcut legend popover.
Status: done

### S-026 Export .srt, styled .ass, and _release_notes.md with drag-out Transferable support
As the user, I press `⌘E` (or drag an exported badge to Finder) to write clean `.srt`, valid Aegisub-compatible `.ass` (`[Script Info]`, `[V4+ Styles]` with `Default`, `Top` `\an8`, optional secondary speaker style, `{\i1}` italics), and optional `<filename>_release_notes.md` beside the source video.
Screens: flagged-review, stt-compare
Depends: S-022, S-024, S-025
Acceptance:
- [unit] `SRTExporter` and `ASSExporter` emit valid UTF-8 `.srt` and ASS v4+ files mapping italics (`<i>`/`{\i1}`), top cues (`\an8` + `Top` style), dual speakers, and excluding `isNoise` cues.
- [self] Export writes files cleanly, offers Finder reveal + `Transferable` file drag-out, and handles read-only destination errors with an actionable alert.
UX:
- Name: Export Subtitles Sheet (`⌘E`, toolbar `Export…`, and `Transferable` drag-out file badges).
- Flow: Opens a clean sheet showing active job resolution, exportable cue count, excluded noise count, and format checkboxes for `.srt`, styled Aegisub `.ass` (`PlayResX`/`PlayResY`, `Default`, `Top` `\an8`, `Secondary` dual speaker, positioned BGR-colored `Typeset`), and optional `<filename>_release_notes.md`; defaults destination beside the source video (or Downloads if unavailable) with `Choose Folder…`, surfaces actionable inline recovery if the folder is read-only, and reveals exported files in Finder or lets the user drag any exported file badge straight into Finder, Aegisub, or MKVToolNix.
- Where: Presented as a sheet over `Flagged Review`, `STT Compare`, or any workspace via `File > Export…` (`⌘E`) or toolbar `Export…`.
- States: Ready to Export | Destination Read-Only warning & actionable error banner with `Choose Writable Folder…` | Exported (`Reveal in Finder` + draggable `Transferable` file chips).
- Words: "Export Subtitles", "SubRip (.srt)", "Advanced SubStation Alpha (.ass)", "Translation Release Notes (_release_notes.md)", "Beside Source Video", "Choose Folder…", "Reveal in Finder".
- Access: Every checkbox, destination control, and draggable file badge includes `.help(...)` tooltips and full keyboard support (`Return` to export, `Esc` to dismiss); color warnings pair icons and text.
Status: done

### S-027 Run multi-episode Batch Queue sequentially with per-job progress, folder batching, and memory safety
As the user, I add an entire folder (`File > Add Folder…`, toolbar button, or folder drag-and-drop) or multiple episodes into the Queue, assign a Show Preset and optional Auto-Export `.srt`/`.ass`, and extract the batch sequentially with natural alphanumeric sorting, `.idx`/`.sub` sibling pairing, deduplication, live overall `Job X of Y` progress, resumable cache reuse, rate-limit pause/resume, and automatic memory handoff between jobs.
Screens: capture-queue-batch
Depends: S-013, S-018, S-019, S-026
Acceptance:
- [unit] `BatchFolderScanner` recursively scans subfolders with natural alphanumeric sorting (`Ep 2` before `Ep 10`), deduplicates already-queued paths, auto-pairs `.idx`/`.sub` with sibling videos into one job, pairs `.vob`+`.ifo`, and recognizes `VIDEO_TS` folders.
- [self] Dropping 3 video files creates 3 queued jobs with auto-matched audio tracks; running the batch processes them sequentially, continues on single-job failure with inline error badge, supports queue reordering, `Pause After Current`, `Stop Batch (⌘.)`, and persists completed outputs per job.
- [snap] Batch Folder Import sheet and Batch Queue panel render job list, per-job status/progress, active stage label, and Stop/Retry controls cleanly in light and dark mode.
UX:
- Name: Batch Folder Import Sheet & Sequential Batch Queue (`Capture & Queue`).
- Flow: Clicking `Add Folder…` (`⇧⌘O`) or dropping a folder opens the compact `Batch Folder Import` sheet showing discovered videos, auto-paired VobSub sets, VOB+IFO pairs, and `VIDEO_TS` folders sorted naturally (`Ep 2` before `Ep 10`), with `Include Subfolders`, Show Preset picker, `Auto-Export .srt & .ass on completion`, quick `Skip Extras` filter, and checkboxes; clicking `Run Batch` executes queued jobs sequentially showing `Job X of Y` + active stage progress, `Pause After Current`, `Stop Batch (⌘.)`, and one-click `Resume Batch` if daily API quota pauses mid-batch.
- Where: `Capture & Queue` workspace (inline `Batch Queue` section + modal `Batch Folder Import` sheet).
- States: Empty | Queued (`Run Batch (N)`) | Running (`Job X of Y` + `Pause After Current` + `Stop Batch`) | Paused (Rate Limited) (`Resume Batch`) | Single-Job Failure (inline error + Retry while batch continues).
- Words: "Add Folder…", "Batch Import Folder", "Include Subfolders", "Auto-Export .srt & .ass on completion", "Skip Extras", "Run Batch", "Pause After Current", "Stop Batch", "Resume Batch".
- Access: Every queue control, reorder button, retry action, and sheet checkbox carries `.help(...)` tooltips and full keyboard support (`⇧⌘O`, `⇧⌘R`, `⌘.`).
Status: done

### S-028 Ingest DVD VOB+IFO (`VIDEO_TS` & single `.vob`/`.ifo`) and VobSub (`.idx`/`.sub`) bitmap subtitles directly
As the user, I drop or add a `.vob`+`.ifo` pair, a DVD `VIDEO_TS` folder, or a VobSub `.idx`/`.sub` pair (either standalone or paired with companion video/audio), choose titles/tracks when needed, and decode crisp DVD bitmap PNGs directly with exact built-in millisecond timings and `(x, y)` spatial coordinates—bypassing video frame scanning completely—for Apple Vision Engine A, optional Stage 2 Vision LLM verification, optional Audio STT cross-checking, and `.ass`/`.srt` export.
Screens: vobsub-inspector, capture-queue-batch
Depends: S-027
Acceptance:
- [unit] Pure-Python `dvd_bitmap.py` decodes VobSub `.idx`/`.sub`, parses `VTS_XX_0.IFO` YCbCr->RGB CLUTs and multi-PGC titles, decodes 2-bit interlaced RLE SPU packets from MPEG-2 PS Private Stream 1 (`0xBD`), renders crisp PNGs, and classifies top (`\an8`), bottom, and off-band `isTypeset` + normalized `typesetBounds`.
- [unit] `BitmapRoutingPolicy` enforces skipping video scanning for bitmap inputs, running standalone VobSub with zero audio-stage errors, enabling Stage 1.5/2.5/3.5 when companion media is attached, and auto-selecting English subtitle + Show Preset source-language audio streams.
- [self] End-to-end synthetic VobSub + VOB+IFO ingestion decodes bitmaps -> Apple Vision Engine A -> Stage 2 -> `.ass`/`.srt` preserving exact timing and spatial coordinates; standalone vs. companion-attached toggle updates routing cleanly.
- [snap] VobSub/VOB+IFO job card and Inspector (Source Type, Subtitle Track + Choose Title/Track…, Companion Media Attach/Detach, Per-Job Pipeline Stage checkboxes, API Usage telemetry) render cleanly in light and dark mode.
UX:
- Name: DVD VOB+IFO / `VIDEO_TS` & VobSub Bitmap Subtitle Ingestion + `DVDTitlePickerSheet` + Inspector Pipeline Stages.
- Flow: Dropping or adding `.idx`/`.sub`, `.vob`+`.ifo`, or `VIDEO_TS` creates a bitmap subtitle job showing a Direct Bitmap Subtitle card instead of video scrubbing; for multi-episode `VIDEO_TS` or multi-track discs, `Choose Title / Track…` opens `DVDTitlePickerSheet` listing PGC titles, English-preferred subtitle streams, and source-language-matched audio streams; VobSub jobs auto-pair sibling videos or run in Standalone Mode with one-click `Attach Companion Video/Audio…` / `Detach` and per-job Stage 2 / Audio STT / Translation QA checkboxes in the Inspector.
- Where: `Capture & Queue` selected job card, `InspectorPanel` (`Selected Job` & `Pipeline Stages` sections), and modal `DVDTitlePickerSheet`.
- States: Standalone VobSub (Audio STT disabled cleanly) | Paired VobSub (Companion media probed, Audio STT enabled) | Single `.vob`+`.ifo` | Multi-Title `VIDEO_TS` (Title/Track picker sheet).
- Words: "Direct Bitmap Subtitle Pipeline", "Choose Title / Track…", "Attach Companion Video/Audio…", "Detach", "Verify with Vision LLM (Stage 2)", "Cross-check with Audio STT (Stage 1.5 + 2.5)", "Run Translation / Idiom QA (Stage 3.5)".
- Access: Every picker, checkbox, and companion media control has `.help(...)` tooltips, `InfoPopoverButton` context, and full `⌘Z` Undo support.
Status: done

---

## Milestone 7 — Layout Grid Audit, Performance Pass & End-to-End Verification

### S-029 Pass layout-grid, accessibility, and light/dark snapshot audits on every surface
As the user, every page, Settings tab, custom DesignKit gallery part, and empty/loaded state aligns cleanly to the 4 pt grid with full keyboard/VoiceOver support in light and dark mode.
Screens: all
Depends: S-028
Acceptance:
- [snap] `tools/snap.sh` captures light and dark PNGs + layout probes for all 5 sidebar pages (`Capture & Queue`, `Bitmap Subs`, `Flagged Review`, `STT Compare`, `Presets & Glossary`), Settings tabs, and `KitGallery`, with zero `tools/check-layout.swift` errors and zero `tools/grid-lint.sh` hits.
- [manual] Repo-wide UI, accessibility, and Apple Silicon hygiene audit confirms zero raw `DisclosureGroup`, zero single-option dropdowns (`AdaptiveOptionPicker`), zero raw color literals outside tokens, zero Intel/`x86_64` or pre-macOS 26 shims, explicit VoiceOver labels on every icon-only button, and `.help(...)` tooltips across every interactive control.
Status: done

### S-030 Profile and verify full pipeline performance on a 24-minute 1080p MKV
As the user, extracting a real 24-minute 1080p `.mkv` stays responsive on the main thread (zero UI hangs), bounds memory well under the 24 GB cap with zero buffer leaks, terminates subprocesses cleanly on cancel, and completes end-to-end tests cleanly.
Screens: capture-queue-progress, bitmap-subs, flagged-review, stt-compare
Depends: S-029
Acceptance:
- [unit] `swift test` (`MultiLockOnSystemKitTests`) and `pytest` (`worker/tests`, including Blu-ray PGS `.sup`, MKV EBML `S_VOBSUB`, and DVD VOB+IFO hardening) pass 100%.
- [self] `tools/selftest.sh` prints PASS for every automated check (including Milestone 7 PGS, ASS styling/offset, softsub extraction, cache purge, sleep guard, Find & Replace, Glossary Apply-All, and batch recovery) and exits 0.
- [manual] Release `arm64` benchmark on a real 24-minute (`1440.9 s`) `1920×1080` `.mkv` verified: per-frame `autoreleasepool` scoping reduced physical memory footprint by 119× (`13,177.6 MB` -> `110.8 MB`, `337.6 MB` peak RSS), two-tier Apple Vision scan + parallel bounded cue refinement + single-spawn range decoding completed all `5,764` frames and `24/24` typeset signs cleanly, Stage 1.5 24-min WAV extraction completed in `1.756 s`, and mid-run cancel terminated in `0.112 s` with `0` orphaned child processes.
Status: done

---

## Milestone 8 — Sub Compare Studio & Embedded `libmpv` (`v1.1.0`)

### S-031 Dynamic embedded-only `libmpv` video player engine (IINA auto-reuse + updatable Homebrew `mpv`)
As the user, I can play any subtitle line directly inside Multi Lock-on System using an embedded-only `libmpv` player (`vo=libmpv`, `hwdec=videotoolbox`) that automatically reuses IINA's bundled `libmpv.2.dylib` if IINA is installed or updatable Homebrew `mpv` otherwise—never spawning an external player window and never statically bundling `libmpv`.
Screens: settings-dependencies, kit-gallery, sub-compare
Depends: S-030
Acceptance:
- [unit] `MPVLibraryResolver` resolves Auto (IINA -> Homebrew), Homebrew, IINA, and Custom `.dylib` preferences cleanly, reads IINA's `Info.plist` version, parses `brew outdated --verbose mpv`, and builds `brew install/upgrade mpv` plans.
- [self] Live `MPVDynamicLibrary.loadBestAvailable` opens IINA's bundled `libmpv.2.dylib` cleanly (`create` -> `initialize` -> `terminateDestroy`) and fails gracefully without crashing on missing custom paths.
- [snap] `Settings > Dependencies` Embedded Video Engine (`libmpv`) section and `DesignKit` Control #4 (`MPVPlayerView`) in `KitGallery` render cleanly in light and dark mode.
Note: Dynamic `libmpv` / IINA / Homebrew `mpv` was retired and superseded in Milestone 11 (`S-058`, Checkpoint `11C-0`) by native `PsychoFrame` (`PsychoFramePlayerController` / `PsychoFramePlayerView`).
Status: done

### S-032 Universal subtitle parser, auto-offset/FPS estimator, and 4-track hybrid aligner
As the user, I can load up to 4 `.srt`, `.ass`/`.ssa`, `.vtt` files or my active extraction job into `Sub Compare`, auto-estimate constant `±ms` offsets and PAL/NTSC FPS drift, and align all tracks cleanly with 1-to-2 / 2-to-1 split-line grouping, inline diffs, and status classification across `Auto (Time + Dialogue)`, `Strict Time`, and `Dialogue Only`.
Screens: sub-compare
Depends: S-031
Acceptance:
- [unit] `SubtitleFileParser`, `SubCompareOffsetEstimator`, and `SubCompareAligner` pass unit tests covering SRT/ASS/VTT parsing, constant shift & PAL/NTSC ratio detection, 1-to-2 split-line grouping, missing track flags, and all 3 alignment modes.
Status: done

### S-033 Track timing quality scorer, Master Timing Modes, scene-cut snapping, and per-line overrides
As the user, `Sub Compare` scores every loaded track (`0–100`) on overlaps, flash cues (`<600 ms`), reading speed, speech alignment, and cached FFmpeg scene cuts, recommends the best timing track with a score breakdown popover, supports 3 Master Timing Modes (`Recommended Track`, `Best Timing Per Line`, `Auto-Timing` with `-80ms/+200ms` speech bounds & `±150ms` scene-cut snapping), and lets me override or nudge any single row (`T1`–`T4`, `Auto`, `±50ms`, Set Start/End from Playhead) with `⌘Z` undo.
Screens: sub-compare
Depends: S-032
Acceptance:
- [unit] `TimingRecommendationEngine` and `SceneCutDetector` pass unit tests verifying 0–100 scoring, `bestPerLine`, `autoTiming` speech/scene-cut snapping with zero overlaps, `showinfo` parsing, and manual override preservation.
Status: done

### S-034 Original-Language CC direct-to-Stage 2.5 reference & English+Romaji-only AI line polish
As the user, when an attached video contains an embedded original-language text softsub (or I load an external JP/CJK/KO CC file), `Sub Compare` skips Whisper completely and feeds it straight into Stage 2.5 (`cutlet` Romaji + single-shot AI translation), offers 1-click "Transcribe JP Audio" when no CC exists, and lets me click `Ask AI to Polish` (`⇧⌘P`) for 2–3 natural English subtitle rewrites strictly enforced to English + Romanization only (zero CJK/Kana/Hangul output).
Screens: sub-compare
Depends: S-033
Acceptance:
- [unit] `OriginalCCReferenceHelper` detects embedded text CC tracks and aligns reference layers; `worker/tests/test_line_polish.py` and live Swift -> Python `polish_line` tests verify CJK/Kana/Hangul rejection with automatic corrective retry.
Status: done

### S-035 Dedicated `Sub Compare` (`⌘6`) workspace tab, Master Track editor, and Master export
As the user, I have a dedicated 6th sidebar tab (`Sub Compare`, `⌘6`) with Track 1–4 drop/config chips, a collapsible embedded `MPVPlayerView` pane with live Master `.ass` reload, side-by-side track diff cards (`⌥1`–`⌥4`), Original/Romaji/AI EN reference layers, a Master Track live editor with CPS counter & AI Polish chips, and `Export Master…` (`⌘E`) writing `.srt`, styled `.ass`, and `_release_notes.md`.
Screens: sub-compare
Depends: S-034
Acceptance:
- [self] Live `SelfTest` verifies 6 sidebar tabs (`⌘6`), ASS/SRT/VTT loading, embedded `libmpv` loading, JP CC direct Stage 2.5 bypass, live `polish_line` CJK retry guard + `⌘Z` undo, and Master `.srt`/`.ass`/`_release_notes.md` export.
- [snap] `sub-compare-light.png` and `sub-compare-dark.png` pass `tools/check-layout.swift` and visual inspection cleanly.
Note: The embedded `libmpv` (`MPVPlayerView`) player pane was retired and superseded in Milestone 11 (`S-058`, Checkpoint `11C-0`) by native `PsychoFrame` (`PsychoFramePlayerView`).
Status: done

### S-036 Persistent `Sub Compare` sessions, 1-click Consensus Auto-Fill & Next-Conflict stepping
As the user, my `Sub Compare` sessions auto-save atomically and restore on relaunch with a Sessions switcher menu (`New Session`, recent sessions, `Delete Session`), a 1-click `Auto-Fill Consensus` button with single atomic `⌘Z` undo, and `Previous Conflict` (`⌥⌘↑`) / `Next Conflict` (`⌥⌘↓`) stepping that jumps directly between disagreeing or missing lines while seeking embedded `libmpv`.
Screens: sub-compare
Depends: S-035
Acceptance:
- [unit] `SubCompareSessionStore` and `SubCompareConsensusEngine` pass save/load/list/delete, punctuation-tolerant consensus auto-fill, and conflict stepping tests.
- [self] Live `SelfTest` verifies Consensus Auto-Fill atomic `⌘Z` undo, Next Conflict stepping, and atomic JSON session persistence.
Note: Conflict stepping now seeks native `PsychoFrame` (`S-058`) rather than retired `libmpv`.
Status: done

---

## Milestone 9 — Japanese ASR Catalog Upgrade, MOSS Diarization & Pre-Export Tooling (`S-037`–`S-044`)

### S-037 Japanese ASR model catalog upgrade & hard per-model guardrails
As the user, I can pick from an upgraded Apple Silicon Japanese ASR catalog (`kotoba-tech/kotoba-whisper-v2.2`, `mlx-community/whisper-large-v3-turbo`, `mobiusNT/anime-whisper-mlx`, `jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf`, `mrjnzzz/Haas-ja-v1.0-mlx`, and `mobiusNT/MOSS-Transcribe-Diarize-JA-Anime-MLX-bf16`) with explicit RAM + Storage specs, inline model caveats/`InfoPopoverButton` guidance, and hard per-model inference guardrails in both Swift and Python (`anime-whisper` hard-blocking `initial_prompt` + VAD `≤ 28 s`, Kotoba v2.2 forced `ja` + optional `0.5 s` silence padding + pyannote off, Qwen3-ASR native Transformers + VAD `≤ 28 s`, Haas-ja using `haas-mlx` locally while blocking Linux/CUDA-only `third-intelligence/Haas-ja-v1.0` unless routed to LAN, and MOSS in `mlx-audio` without repository code, 60–180 s chunks, greedy decoding, `repetition_penalty=1.10`, and `[[S01]]` header normalization).
Screens: settings-engines, settings-dependencies
Depends: S-036
Acceptance:
- [unit] `ASRModelCapabilitiesTests`, updated `ModelCacheScannerTests`/`PreM5UpgradesTests`/`Stage15STTTests`, and `worker/tests/test_asr_guardrails.py` verify catalog sizing, zero Parakeet entries, hard `initial_prompt` blocking on `anime-whisper`, CUDA-only blocking on local `third-intelligence/Haas-ja-v1.0`, MOSS header normalization, and VAD `≤ 28 s` capping.
Status: done

### S-038 Optional 2nd-pass MOSS-Transcribe-Diarize-JA-Anime (speaker labels, timestamps & dual-dialogue reconciliation)
As the user, I can toggle an optional 2nd-pass `MOSS-Transcribe-Diarize-JA-Anime` diarizer under `Settings > Engines & Pipeline > Stage 1.5` (running either sequentially in local unified memory after explicit Pass 1 unload or on a configured Remote LAN Server), reconcile Primary ASR vs. MOSS dialogue turn-by-turn across 3 modes (`Auto (Glossary & Quality Heuristics)`, `Auto + LLM Tie-Breaker on Divergent Lines`, and `Always Keep Primary Dialogue`), see subtle speaker badges (`S01`, `S02`) with Primary-vs-MOSS reconciliation hover tooltips in `STT Compare` and `Sub Compare`, and export populated ASS `Name` (Actor) columns cleanly in `.ass`.
Screens: settings-engines, stt-compare, sub-compare
Depends: S-037
Acceptance:
- [unit] `MossSecondPassTests` and `worker/tests/test_stt_reconcile.py` verify backward-compatible `EngineConfiguration`/`CachedSTTSegment`/`SubCompareRow` decoding, cross-chunk speaker stitching, heuristic repetition-loop penalty + Show Glossary proper-noun boost, single-shot LLM tie-breaker batching only ambiguous divergent turns, explicit Pass 1 -> Pass 2 sequential memory release, and ASS `Name` (Actor) column export without overwriting `Typeset` categories.
Status: done

### S-039 Mixed-track honorifics/glossary consistency linter & non-dialogue `.ass` style merger
As the user, I can configure a series-level `HonorificsPolicy` (`Flag Mismatches Only`, `Keep Honorifics`, or `Drop Honorifics`) on each `ShowPreset`, review mixed honorifics, Japanese-vs-localized kinship terms, and Show Glossary variant drift via a non-blocking toolbar popover in `Sub Compare` (with 1-click **Jump to Row** and `⌘Z`-undoable **Apply Canonical Fix**), and choose any loaded `.ass` track containing non-dialogue `Sign`/`Typeset`/`OP`/`ED` styles to deduplicate and merge chronologically into my exported Master `.ass` without overwriting Master dialogue.
Screens: presets-glossary, sub-compare, export-sheet
Depends: S-038
Acceptance:
- [unit] `MasterConsistencyLinter` detects mixed honorifics (`Tanaka-san` vs `Tanaka`), kinship drift (`Onii-chan` vs `Big Brother`), policy violations, and Show Glossary alias/variant drift with 1-click fixes; `ASSStyleMerger` extracts non-dialogue `[V4+ Styles]` and `Dialogue:` events, deduplicates styles, applies aligned track + global timing offsets, and merges chronologically into exported `.ass`.
Status: done

### S-040 Pre-export Aegisub-style subtitle QC linter
As the user, whenever I open the Export sheet (`⌘E`) for an Extraction Job or a `Sub Compare` Master Track (or adjust global timing offset), `SubtitleQCLinter` automatically scans all exportable cues for reading speed spikes (`> 22.0 CPS` warning / `> 28.0 CPS` error), line count (`> 2` rows) & single-line length (`> 42` chars, skipping `isTypeset` signs), sub-minimum flashes (`< 500 ms` / negative duration), same-zone overlaps, and punctuation/italic-tag hygiene, displaying a scannable `QC Passed — 0 Issues` badge or an expandable `FullRowDisclosure("Pre-Export Subtitle QC")` list with 1-click **Jump to Line** buttons that dismiss Export and select the target cue.
Screens: export-sheet, stt-compare, sub-compare
Depends: S-039
Acceptance:
- [unit] `SubtitleQCLinter` unit tests (added in M10) verify CPS warning/error thresholds with ASS tags stripped, 2-row / 42-char limits skipping typeset cues, `< 500 ms` flash and `<= 0 ms` error detection, post-offset same-zone overlap checks, and unclosed `<i>`/`{\i1}` + punctuation hygiene rules.
Status: done

### S-041 Interactive mini audio waveform strip with shot-cut markers
As the user, in `Sub Compare` (`⌘6`) I can inspect an interactive ~64 pt audio waveform strip beneath the embedded `libmpv` player showing an 8–10 s audio envelope centered on the active cue (reading directly from cached `stage15/audio.wav` with zero subprocess or streaming an 8 kHz FFmpeg slice with a 24-window LRU cache & immediate cancellation on rapid row stepping), dimmed neighbor bounds, dashed FFmpeg shot-cut markers, and the live playhead; I can click to seek `libmpv` or drag Start/End handles with `±120 ms` magnetic shot-cut snapping (holding `Option` to bypass) to commit an atomic `⌘Z`-undoable manual timing override.
Screens: sub-compare, kit-gallery
Depends: S-040
Acceptance:
- [unit] `AudioWaveformExtractor` unit tests (added in M10) verify 8–10 s window clamping, zero-subprocess WAV header/PCM byte-offset extraction, Int16 peak downsampling, and 24-window LRU eviction.
- [snap] `KitGallery` Control #5 (`AudioWaveformStripView`) and `Sub Compare` waveform strip render cleanly in light and dark mode.
Note: Seeking and audio peak slicing were migrated in Milestone 11 (`S-058`, Checkpoint `11C-0`) from retired `libmpv` / FFmpeg slices to native `PsychoFrame` (`PsychoFramePlayerView` and `PsychoFrameWaveformSlicer` with PTS-aligned `AudioWaveformPeaks`).
Status: done

### S-042 1-click non-destructive MKV muxing with font attachment (`mkvmerge` + `ffmpeg` fallback)
As the user, I can optionally install `mkvtoolnix` (`mkvmerge`) from `Settings > Dependencies` and toggle **"Also create muxed `.mkv` copy"** inside the Export sheet (`⌘E`) whenever a source or companion video is attached, configuring Track Title, Language (`eng`), `Default`/`Forced` flags, and `.ttf`/`.otf`/`.ttc` font attachments to create a lossless, non-destructive `<stem>.muxed.mkv` (never modifying the source video) via `mkvmerge` or automatic `ffmpeg -c copy` fallback with cancellation-safe partial-file cleanup and **Reveal in Finder**.
Screens: settings-dependencies, export-sheet
Depends: S-041
Acceptance:
- [unit] `MKVMuxer` unit tests (added in M10) verify `buildMkvmergeArguments`, `buildFFmpegFallbackArguments`, font MIME types (`font/ttf`, `font/otf`, `font/collection`), hard in-place overwrite refusal, and `DependencyResolver` / `DependencyCommandBuilder` support for optional `.mkvmerge` (`mkvtoolnix`).
Status: done

### S-043 MKV chapter-aware OP/ED OCR skipping & reusable Show Preset `.ass` templates
As the user, `FFprobeParser` automatically probes MKV chapters (`-show_chapters`, `-protocol_whitelist file`) and classifies Opening/Ending (45–150 s) and Preview (5–45 s) chapters via `ChapterHelper`; I can toggle **"Skip OP / ED chapters during OCR"** and attach reusable 0:00-anchored Opening/Ending `.ass` templates under `Presets & Glossary > OP / ED Chapter Automation`, skip OCR inside detected OP/ED intervals during Stage 1 to save time and Vision API credits, and automatically shift & inject those `.ass` templates to each episode's chapter timestamps (plus global timing offset) during `.ass` export.
Screens: presets-glossary, capture-queue, export-sheet
Depends: S-042
Acceptance:
- [unit] `FFprobeParser` & `ChapterHelper` unit tests (added in M10) verify `-show_chapters`/`-protocol_whitelist file` args, backward-compatible `ProbedMediaInfo` decoding, OP/ED/Preview regex + duration sanity bounds (45–150 s / 5–45 s), `skipIntervalsMs`, `shiftASSTemplateEvents`, and chronological style-deduplicated `.ass` merging in `ASSExporter.render`.
Status: done

### S-044 Smart Stage 2 low-confidence escalation & local `llama.cpp` Qwen 4 quick-connect helper
As the user, I can run a fast primary Stage 2 Vision OCR model (such as local MLX or Gemini Flash) on an entire episode and optionally enable **Smart Low-Confidence Escalation** under `Settings > Engines & Pipeline > Stage 2` so `Stage2EscalationHelper` automatically re-verifies *only* low-confidence (`< 72%`), post-retry clipped, or severely disagreeing cues using a stronger fallback model (capped by `Max cues per episode`, default `40`, and skipping if provider+model match primary), surfacing an **Escalated** provenance badge in `Flagged Review`; and under `LAN / Remote Servers`, I get a 1-click **Add Local `llama.cpp` (Qwen 4 · 32 GB Mac)** preset (`http://127.0.0.1:9931/v1`) with a copyable `llama-server` command and `UD-IQ3_XXS` RAM-headroom tip that reuses existing `/v1/models` HTTP discovery.
Screens: settings-engines, flagged-review
Depends: S-043
Acceptance:
- [unit] `Stage2EscalationHelper` & `RemoteServerProfile` unit tests (added in M10) verify clean high/medium cue skipping, low-confidence / post-retry clipped / Stage 1–Stage 2 severe disagreement selection, same-provider+model guard, `maxCuesPerEpisode` cap, backward-compatible `EngineConfiguration` / `WorkerStage2CueOutput` decoding, and `localLlamaCppQwen4Preset()` defaults.
Status: done

---

## Milestone 10 — Security/Memory Hardening, Packaging, `S-045` & `S-050` (`10A`–`10D-Mini`)

> Checkpoints `10A`, `10B-Mini`–`10B-Mini3`, and `10C` verified and hardened Milestone 9 (`S-037`–`S-044`) alongside `LocalProcessBox`, per-role/endpoint-scoped worker credentials (`credentials.py`), `RemoteServerProfile` URL validation, `BoundedHTTP`, `safety.py`, `provider_http.py`, `memory.py` MLX cleanup, `pgs_bitmap.py`/`dvd_bitmap.py` 4K UHD & zlib caps, `FFprobeParser` `-protocol_whitelist file` & tag collision fixes, `DependencyCommandBuilder` SHA-256 verification, `dmgbuild` DMG packaging, and the manual `workflow_dispatch` release workflow.

### S-045 Diffchecker-default Sub Compare, ASS effect descriptor, 50 ms timestamp diff & opt-in AI Conflict Judge
As the user, `Sub Compare` (`⌘6`) defaults to a zero-AI, Diffchecker-style word diff across up to 4 loaded tracks with separate dialogue diffs, ASS metadata (`Style`, populated `Actor`, `Effects: Yes` with plain-English `ASSEffectDescriptor` hover summaries falling back to raw tags when verbose, omitting Layer and margins), and independent Start/End timestamp comparison against the baseline/peer cue (`50 ms` match tolerance), while keeping `ConflictJudgeRunner` (`conflict_judge.py`) strictly opt-in with English + ASCII Modified Hepburn Romaji rationales.
Screens: sub-compare
Depends: S-036
Acceptance:
- [unit] `ASSEffectDescriptor`, `SubCompareEngine`, and `WorkerProtocol` handle plain-English tag summaries, `50 ms` independent Start/End timestamp diffs, separate text/timing approval models, and `conflict_judge` payloads without firing automatic AI requests on load.
- [manual] Checkpoints `10D` and `10D-Mini` wire `ConflictJudgeRunner`, `conflict_judge.py`, and separate approval models across `SubCompareView`.
Status: done

### S-050 Gemini Transcribe 1, Q1-2027 deprecation purge, free-tier defaults & STT language hints
As the user, retiring Q1-2027 Gemini model IDs (`gemini-4-argon`, `gemini-3.5-transcribe`, `gemini-3.6-flash`, `gemini-3.7-flash`, etc.) are migrated/purged in `GeminiModelCatalog`, fresh configs and `Max Accuracy` default to `gemini-4-hydrogen` and `gemini-transcribe-1` with access/free-tier guidance badges, and `STTLanguageHintHelper` provides MKV audio language hints, episode overrides, sanitized custom vocabulary, and capability-aware Gemini/OpenAI/local ASR routing in `stage15_stt.py`.
Screens: settings-engines, capture-queue, sub-compare
Depends: S-037
Acceptance:
- [unit] `GeminiModelCatalog`, `STTLanguageHintHelper`, `ASRModelCapabilities`, and `StageCacheManager` pass deprecation filtering, BCP-47/ISO-639-1 hint normalization, and v2 Stage 1.5 fingerprinting.
- [manual] Checkpoint `10B` wires `gemini-transcribe-1` inline/Files routing, silence cuts, native word/speaker parsing, and OpenAI VAD chunking.
Status: done

---

## Milestone 11 — Swift 6/SwiftUI Modernization, `PsychoFrame` Migration & Authoring Suite (`S-046`–`S-049`, `S-051`–`S-059`)

### S-046 Swift 6 concurrency, SwiftData hardening & persistent text/timing approvals
As the user, `AppModel` operations stay cleanly isolated off the main UI executor (`AppModel+CueEditing`, `AppModel+Export`, `AppModel+StagePreparation`), `ExportContext` and `hasExportableJob` are cached without full-table `body` fetches, and separate **Approve Text** and **Approve Timing** states persist cleanly in SwiftData without breaking lightweight migrations.
Screens: all
Depends: S-045
Acceptance:
- [manual] Checkpoint `11A` splits `AppModel`, adds `extractionRunToken` / `subCompareUndoEpoch` task/undo guards, and persists text/timing approval flags cleanly.
Status: done

### S-047 SwiftUI redraw elimination & main-thread I/O offload
As the user, high-frequency progress, waveform, and cue-list updates avoid redundant view invalidations and blocking disk I/O on `@MainActor` through `CachedCropImage`, leaf progress/waveform host views, job-scoped `@Query` predicates, debounced search/saves, and off-main drop/import and export tasks.
Screens: all
Depends: S-046
Acceptance:
- [manual] Checkpoint `11B-2` isolates crop decoding (`CachedCropImage`), leaf player/waveform observers, and background file I/O.
Status: done

### S-048 DesignKit Liquid Glass surfaces, semantic confidence badges & Appearance picker
As the user, floating controls and review bars use native Liquid Glass (`KitGlass.swift` with `Reduce Transparency` fallbacks), editable cue cards carry semantic `KitConfidence` outlines (green high, amber medium, red low) plus separate timing warnings and `KitCueReviewControls` (**Approve Text** / **Approve Timing**), and `Settings > Appearance` adapts cleanly across light/dark modes.
Screens: settings-appearance, flagged-review, stt-compare, sub-compare, kit-gallery
Depends: S-047
Acceptance:
- [manual] Checkpoints `11B-1` and `11B-2` ship `KitGlass.swift`, `KitConfidence.swift`, `ReviewControls.swift`, and 3-zone Diffchecker/approval UI.
Status: done

### S-049 `KitMotion` native springs, speed-triage keys, bookmarks, sign exclusion & fansub auto-timing
As the user, UI transitions respect native Apple springs and `Reduce Motion` (`KitMotion.swift`), review tabs support key-window-scoped triage keys (`J`/`K`, `Space` 1.5 s pre-roll, `T`/`M` approve text/timing, `B` bookmark, `1`–`4` Sub Compare track, `Enter` focus editor), `FansubAutoTimingEngine` wraps dialogue at syntactic breaks in balanced bottom-heavy lines with scene-aware reading leeway, translated signs/motion-tracked runs collapse under **Ignored Signs**, and low-confidence `.ass` `Comment:` export notes are suppressed only when the corresponding text or timing is edited/approved.
Screens: flagged-review, stt-compare, sub-compare
Depends: S-048
Acceptance:
- [manual] Checkpoints `11B-Mini` and `11B-2` wire `KitMotion.swift`, `FansubAutoTimingEngine.swift`, `SubtitleExporter.swift` conditional `Comment:` notes, waveform ghost bars, and speed-triage shortcuts.
Status: done

### S-051 Show Glossary Auto-Extractor & audio snippet playback
As the user, I can discover recurring character names, places, organizations, terms, and honorifics inside `Presets & Glossary` using a zero-AI cross-track consensus pre-pass (`DialoguePolisherHelpers.swift`) plus optional single-shot AI extraction (`extract_glossary` in `glossary_extractor.py`, normalized to ASCII Modified Hepburn without macrons), preview linked audio/video snippets via `PsychoFrame` (`glossarySnippetPlayer`), and add accepted terms directly to the active Show Preset with `⌘Z` undo.
Screens: presets-glossary
Depends: S-049, S-058
Acceptance:
- [manual] Checkpoint `11C-1b` builds cleanly (`swift build` and `py_compile`) with zero-AI consensus pre-pass, opt-in `extract_glossary` worker command, and `PresetsGlossaryView` review/snippet playback UI.
Status: done

### S-052 Menu Bar progress monitor, Smart Drag-and-Drop & default `jpn` audio selection
As the user, I can monitor active extraction and batch progress from a lightweight macOS menu bar item (`MenuBarMonitorItem` in `MenuBarMonitorView.swift`), drop mixed video/subtitle/bitmap/folder payloads anywhere on the window via `SmartDropRouter` to open the matching workspace (`Capture & Queue`, `Bitmap Subs`, `Sub Compare`, or `Timing Fixer`), and rely on automatic `jpn`/`ja` primary audio track selection across multi-audio files.
Screens: capture-queue, bitmap-subs, sub-compare, timing-fixer
Depends: S-049, S-058
Acceptance:
- [manual] Checkpoint `11C-1a` builds cleanly (`swift build`) with `MenuBarMonitorView.swift`, `SmartDropRouter.swift`, and default `jpn` audio track matching.
Status: done

### S-053 Dedicated `AI Drafts` (`⌘8`) workspace for opt-in `.ass` drafts
As the user, I have a dedicated 8th sidebar tab (`AI Drafts`, `⌘8`, `AIDraftsView.swift`) that generates strictly opt-in English + ASCII Modified Hepburn Romaji subtitle drafts (`generate_ai_draft` in `ai_draft.py`) from Japanese dialogue or transcripts, displays a dismissible `.ass`-only draft banner, pairs `PsychoFramePlayerView` preview with scored editable draft cards and separate **Approve Text** / **Approve Timing** controls, and exports `.ass` only (never `.srt`).
Screens: ai-drafts
Depends: S-049, S-058
Acceptance:
- [manual] Checkpoint `11C-1b` builds cleanly (`swift build` and `py_compile`) with `AIDraftsView.swift`, `AppModel+AIDrafts.swift`, `ai_draft.py`, and `⌘8` sidebar/menu navigation.
Status: done

### S-054 Dedicated `Timing Fixer` (`⌘7`) workspace for zero-AI single-video timing audit & polish
As the user, I have a dedicated 7th sidebar tab (`Timing Fixer`, `⌘7`, `TimingFixerView.swift`) that audits `.ass` and `.srt` cues against one video's own scene cuts and local waveform RMS speech envelopes without Cloud AI (`SubtitleTimingAuditEngine.swift`, `FansubAutoTimingEngine.swift`), detects global offset and FPS drift (`23.976`, `24.000`, `25.000`) with dry-run preview and one-click shift/rescale, previews Original (A) vs. Suggested (B) live in `PsychoFramePlayerView` with a ghost bar in `AudioWaveformStripView`, collapses motion-tracked runs under **Ignored Signs**, and applies safe snaps/gap closures via **Accept All High-Confidence Suggestions** (`⌘Z` undoable).
Screens: timing-fixer
Depends: S-049, S-058
Acceptance:
- [manual] Checkpoints `11B-Mini2` and `11C-1a` build cleanly (`swift build`) with `TimingFixerView.swift`, `AppModel+TimingFixer.swift`, `SubtitleTimingAuditEngine.swift`, and `⌘7` sidebar/menu navigation.
Status: done

### S-055 Searchable vector PDF diff exporter, `.ass` font inspector, preset bundles & crop-aware safe-area overlay
As the user, I can export searchable vector `Sub Compare` diff reports using CoreGraphics + CoreText (`SubComparePDFExporter.swift`, never `ImageRenderer`) with `Full`/`Condensed` modes, `Dark`/`Light` palettes, `[Sign]` tags with collapsed motion-tracked runs, optional existing AI Translation and Romaji, a timing-divergence footnote, and clickable PDF outlines, plus run `.ass` font/glyph inspection (`ASSFontInspector.swift`), opt-in cleanup rules (`SubtitleCleanupEngine`), Export pre-flight, Show Preset `.json` bundles, and crop-aware safe-area guides.
Screens: sub-compare, export-sheet, presets-glossary
Depends: S-049
Acceptance:
- [manual] Checkpoints `11B-3` and `11B-4` compile cleanly on `arm64` with `SubComparePDFExporter.swift` and `ASSFontInspector.swift`.
Status: done

### S-056 Hybrid Spoiler-Free MKV Chapters
As the user, inside `ExportSheetView` (`⌘E`) I get zero-AI structural chapter detection/renaming (`ChapterMetadataEngine.swift`) and optional single-shot AI scene chapters (`generate_chapters` in `chapter_generator.py`) with spoiler-free dynamic multi-part names and `Unsure` flags carrying a best guess, preview the first and last 30 seconds (or one clip under 30 seconds) via `PsychoFrame`, Confirm/Edit/Delete each chapter before `FFMETADATA1` escaping and non-destructive `-map_chapters` MKV muxing (`MKVMuxer.swift`), and see clear protection warnings when Ordered Chapters are detected.
Screens: export-sheet
Depends: S-042, S-058
Acceptance:
- [manual] Checkpoint `11C-2a` builds cleanly (`swift build` and `py_compile`) with `ChapterMetadataEngine.swift`, `chapter_generator.py`, `FFMETADATA1` escaping, Ordered-Chapter protection, and `PsychoFrame` range previews.
Status: done

### S-058 `PsychoFrame v0.1.0` video/subtitle engine integration & macOS 27 upgrade
As the user, the app targets macOS 27+ (`arm64`) and replaces retired `libmpv` (`MPVLibraryLoader`, `MPVPlayerController`, `MPVPlayerView`) with native `PsychoFrame v0.1.0` (`PsychoFramePlayerController`, `PsychoFramePlayerView`) configured via explicit `enabledCapabilities` and `embeddedSubtitlePolicy = .off`, leaf `PlaybackClock` observation, deterministic `await controller.teardown()`, `audioOutputEnabled: false` in automated tests, PTS-aligned `AudioWaveformPeaks.startTime` vs. `probe.startTime`, dual live `.ass` A/B slots, in-memory font loading, MKV `PixelCrop*` geometry, GPU deinterlacing, and BT.601/709 QC controls.
Screens: sub-compare, timing-fixer, ai-drafts, presets-glossary, export-sheet, kit-gallery
Depends: S-036
Acceptance:
- [manual] Checkpoint `11C-0` removes `libmpv` and `disable-library-validation`, integrates `PsychoFrame v0.1.0` in `Package.swift`, and compiles cleanly (`swift build`).
Status: done

### S-059 Single-Line AI Dialogue Polisher (`⌘⇧P`)
As the user, I can press `⌘⇧P` in `Flagged Review`, `STT Compare`, or `Sub Compare` to open `DialoguePolisherSheet` (`DialoguePolisherView.swift`, `AppModel+DialoguePolisher.swift`, `LinePolishRunner.swift`, `line_polish.py`) with tag-safe ASS override preservation and vector-drawing guards (`DialoguePolisherHelpers.swift`), context windows clipped at `> 5 s` silence gaps or `>= 0.30` major cuts, quick tone nudges, Show Preset per-character voice notes, and strict English + ASCII Modified Hepburn Romaji rewrites applied with `⌘Z` undo.
Screens: flagged-review, stt-compare, sub-compare, presets-glossary
Depends: S-034, S-051
Acceptance:
- [manual] Checkpoint `11C-1b` builds cleanly (`swift build` and `py_compile`) with `DialoguePolisherView.swift`, `AppModel+DialoguePolisher.swift`, `DialoguePolisherHelpers.swift`, and `line_polish.py`.
Status: done

### S-055b Season-Wide Batch Consistency Dashboard
As the user, after running or loading multiple episodes from a season, I can toggle a Season Consistency panel inside `Capture & Queue` (`⌘1`) to inspect cross-episode Show Glossary drift, honorifics policy mismatches, font/style inconsistencies, and recurring timing/QC warnings in one batch overview before final mastering, with 1-click navigation to affected episodes/cues or batch glossary fixes.
Note: Shipped in `v1.1.0` Checkpoint `11C-2b` under the ID `S-055`, which belongs to the PDF diff exporter. Code and tests that say "S-055 Season Consistency" mean this story.
Screens: capture-queue
Depends: S-039, S-051, S-055
Acceptance:
- [unit] Cross-episode consistency aggregator surfaces glossary, honorifics, font/style, and QC drift across multiple jobs/sessions cleanly off `@MainActor`. Verified in `12A` (`SeasonConsistencyAggregatorTests`).
- [self] Verified in `12A`: the `Capture & Queue` Season Consistency toggle audits the seeded season off the main actor, applies batch glossary fixes with exact `⌘Z` undo, and leaves no audit running when hidden.
- [snap] Season-Wide Batch Consistency Dashboard renders cleanly inside `Capture & Queue` in light and dark mode on the 4 pt grid.
Status: done

### S-057 (11C-3a) Dedicated `Karaoke` (`⌘9`) workspace for Bilingual `\k` / `\kf` Karaoke
As the user, I have a dedicated 9th sidebar tab (`Karaoke`, `⌘9`) where I can load an OP/ED song track, detect TV vs. Full lyrics, use ASR anchors to extract the TV cut from Full lyrics, sync optional Japanese and ASCII Modified Hepburn Romaji with `\k` or `\kf` timing tags, default to Classic Fansub (`Romaji Top / Japanese Bottom`), and optionally position Vertical Left or Right Japanese using an `@` vertical font, `\frz-90`, `PlayRes`/`LayoutRes`, vertical punctuation, ruby *ateji*, and safe `\pos` with live `PsychoFrame` preview registered in app teardown.
Screens: karaoke, export-sheet
Depends: S-053, S-058
Acceptance:
- [unit] TV-vs-Full lyric alignment, ASR-anchored TV-cut extraction, `\k`/`\kf` tag synthesis, and Vertical Left/Right `@`-font `\frz-90` + safe `\pos` layout pass Swift/Python unit tests. Verified in `12A` (`KaraokeEngineTests`, `worker/tests/test_karaoke.py`, `worker/tests/test_hepburn.py`).
- [self] Live `PsychoFrame` preview renders Classic Fansub and Vertical Japanese karaoke cleanly with valid `.ass` export.
Status: done

### S-038b Level 3 Cross-Chunk Speaker Stitching
As the user, when Stage 1.5 diarizes a long episode in several audio chunks (MOSS primary or 2nd pass, Gemini Transcribe diarization), the same character keeps one speaker badge and ASS `Name` (Actor) across the whole episode because chunk-local labels are matched by voice with `microsoft/wavlm-base-plus-sv` embeddings (`speaker_stitcher.py`), with no LLM involved.
Note: Shipped in `v1.1.0` Checkpoint `11C-3b` under the ID `S-038`. Extends the `S-038` overlap-window stitcher, which remains the no-audio fallback tier.
Screens: stt-compare, sub-compare
Depends: S-038, S-050
Acceptance:
- [manual] Checkpoint `11C-3b` builds cleanly (`swift build` with 0 warnings and `py_compile`) with `speaker_stitcher.py`, the `diarization` worker extra, and `WorkerSpeakerStitchingReport` decoding in `WorkerStage15STTResult`.
- [unit] Verified in `12A` (`worker/tests/test_speaker_stitcher.py`, offline with `HF_HUB_OFFLINE=1`): one-to-one per-chunk matching never merges two speakers from one chunk, new characters under the `0.86` WavLM threshold get fresh IDs, labels are canonical by first appearance (`S01…` for MOSS, `SPEAKER_00…` otherwise), single-chunk runs are a no-op, and missing `transformers`/`torch`/weights fall back to spectral, overlap or passthrough tiers with structured warnings.
Status: done

---

## Milestone 12 — `v1.2.0` (`S-060`–`S-103`)

> Every checkpoint from `12-1a` to `12-22` plus `12s`, and the audit checkpoints that followed. Each story lists its checkpoint and commits. Third-party projects are credited in `THIRD_PARTY_NOTICES.md`. Live Human QA on the release `.dmg` precedes the `v1.2.0` tag.

### S-060 `.zgmfx` Episode Bundles, custom honorifics & OP/ED theme matching
As the user, I save one episode as a `.zgmfx` directory bundle with cues, Karaoke state and Show Preset data, import it as **Same Episode** or **Season Carryover**, edit per-show custom honorific rules, and match OP/ED themes with local `vDSP` signatures.
Checkpoint: `12-1a`, `12-1b` (`cdb171c`, `bbaca6d`, `0e2ad8c`)
Screens: capture-queue, presets-glossary, karaoke
Depends: S-043, S-057
Acceptance:
- [unit] `ZGMFXBundleTests` and `ZGMFXImportTests` cover round trips, path guards, sync detection, theme matching, locked records and failed saves.
Status: done

### S-061 `PsychoFrame v0.4.2` playback engine & live HDR output
As the user, every video pane plays through one `PsychoFrame v0.4.2` engine with HDR output that I can switch live in all open viewers, and packet indexes are cached under `Cache/packet_index/`.
Checkpoint: `12-2`, `12-11`, `12-15b-2`, `12-20b-1` (`88be448`, `f19df90`, `4471fbb`, `2abc12b`)
Screens: settings-appearance, sub-compare, timing-fixer
Depends: S-058
Acceptance:
- [unit] `PsychoFramePlayerTests` verifies enabled capabilities, packet index confinement and live HDR switching.
Status: done

### S-062 Verified engine readiness before extraction
As the user, Settings and preflight check that each selected engine has its package, weights, key and endpoint before extraction starts, and tell me what is missing.
Checkpoint: `12-3` (`aed1dae`)
Screens: settings-engines, settings-dependencies
Depends: S-006
Acceptance:
- [unit] `EngineRegistryTests`, `WorkerSyncPlanTests` and `AppleNativeEnginesTests` cover readiness states and requirements.
Status: done

### S-063 Mastering worker tools & dual `eng` / `enm` honorifics export
As the user, I collect fonts, snap cues to exact frame times and clean up ASS files with the optional `mastering` extra, and export paired tracks: `eng` without honorifics and `enm` titled `English (Honorifics)`, as sidecars or in one MKV.
Checkpoint: `12-4`, `12-9a`, `12-9b` (`928e9f8`, `795455c`, `07d6f28`)
Screens: export-sheet, presets-glossary
Depends: S-039, S-042
Acceptance:
- [unit] `HonorificsExportTests`, `Stage25HonorificRetentionTests`, `MKVMuxerTests` and the `test_font_mastering.py`, `test_frame_timing.py`, `test_ass_hygiene.py` and `test_honorifics.py` worker suites pass.
Status: done

### S-064 JP CC pairing, section playback & detailed waveform
As the user, Sub Compare pairs Japanese captions with English lines by transcript anchors or timing alignment, plays a section as audio or video, and shows a zoomable Peak + RMS waveform or spectrogram with a Japanese or Romaji interval lane.
Checkpoint: `12-6a`, `12-6b` (`43da6f7`, `f5b72c1`)
Screens: sub-compare
Depends: S-034, S-041
Acceptance:
- [unit] `JPCCAlignmentTests` and `AudioWaveformDetailedTests` pass.
Status: done

### S-065 On-device Apple SpeechAnalyzer & Foundation Models
As the user, I can choose Apple SpeechAnalyzer for Stage 1.5 and Apple Foundation Models for enrichment, QA, polish, glossary, drafts and chapters, with clear availability states and no silent fallback.
Checkpoint: `12-10` (`3d6ba71`)
Screens: settings-engines
Depends: S-062
Acceptance:
- [unit] `AppleNativeEnginesTests` covers availability fixtures, timed runs, structured generation and fingerprints offline.
Status: done

### S-066 Protected project data & exact cue mutations
As the user, my edits live under `Projects/<id>/`, rebuildable files live under the backup-excluded `Cache/<id>/`, old data migrates on first use, and realigning Sub Compare keeps my Master edits in one `⌘Z` step.
Checkpoint: `12-10b` (`c1ad794`)
Screens: sub-compare, capture-queue
Depends: S-013, S-036
Acceptance:
- [unit] `ProjectStorageSeparationTests`, `CueMutationEngineTests`, `MissingLineDetectorSignSplitTests` and `SubCompareRealignmentSafetyTests` pass.
Status: done

### S-067 Decrypted Blu-ray `BDMV/` ingestion & Media Relinking
As the user, I open a decrypted `BDMV/` folder or `.mpls` playlist, pick episodes and a chapter range, remux them losslessly to `.mkv`, read PGS directly, and relink moved or renamed media for one episode or a whole season.
Checkpoint: `12-11` (`f19df90`)
Screens: capture-queue, bitmap-subs, flagged-review, sub-compare
Depends: S-028, S-061
Acceptance:
- [unit] `BDMVAndMediaRelinkTests` covers discovery, playlist grouping, output safety, completion records, relinking and live `.sup` extraction.
Status: done

### S-068 Shared magnetic timeline
As the user, I move and trim cues on one multi-cue lane that snaps to shot cuts, chapters, neighbors and speech edges in Sub Compare, Timing Fixer and Karaoke, with one undo step per drag.
Checkpoint: `12-12` (`2744eb2`)
Screens: sub-compare, timing-fixer, karaoke
Depends: S-054, S-057, S-064
Acceptance:
- [unit] `MagneticTimelineTests` pass.
Status: done

### S-069 Manual Smart Rewrap
As the user, I preview balanced line breaks with length and CPS badges and apply only the lines I select, never signs or drawings.
Checkpoint: `12-13` (`32faec2`)
Screens: flagged-review, stt-compare, sub-compare, timing-fixer
Depends: S-049
Acceptance:
- [unit] `SubtitleRewrapperTests` pass.
Status: done

### S-070 Per-show ASS style & typography editor
As the user, I edit dialogue, top and sign styles per Show Preset with starter presets and a live preview, and the styles travel with preset and `.zgmfx` files.
Checkpoint: `12-14a` (`ee465cb`)
Screens: presets-glossary
Depends: S-012, S-026
Acceptance:
- [unit] `ASSStyleProfileTests` and `ShowPresetBundleTypographyTests` pass, including unchanged legacy output.
Status: done

### S-071 Character Sheet & confirmed Voice Bank
As the user, I keep characters, aliases, speech notes and relationship-aware honorifics on one Character Sheet, and confirm voice matches (`Confident`, `Unsure`, `Unmatched`) after hearing a clip before they become ASS Actors.
Checkpoint: `12-14b` (`8e9f534`)
Screens: presets-glossary, flagged-review, stt-compare
Depends: S-038b, S-059
Acceptance:
- [unit] `CharacterVoiceBankTests` and `CharacterVoiceBankAppTests` cover matching, confirmation gates, migration, path confinement and undo.
Status: done

### S-072 Theater QC
As the user, I watch an episode distraction-free (`⌃⌘T`), flip between tracks, log timestamped notes with frame grabs, review five range modes, resume where I left off, and control playback with a game controller.
Checkpoint: `12-15a`, `12-20a-2`, `12-21b` (`2760b19`, `a49bcdf`, `16a9e67`, `fb700f1`)
Screens: theater-qc
Depends: S-061
Acceptance:
- [unit] `TheaterQCEngineTests`, `TheaterQCRangesAndProgressTests` and `ReviewErgonomicsAndTheaterQoLTests` pass.
Status: done

### S-073 Mastering core, WebVTT & export history
As the user, I export `.vtt`, name files with templates, add staff credits, build zero-AI chapters from matched themes, import and export OGM or Matroska XML chapters, and see each episode as `Ready`, `Exported`, `Verified` or `Outdated`.
Checkpoint: `12-15b-1` (`14795da`)
Screens: export-sheet, capture-queue
Depends: S-056, S-063
Acceptance:
- [unit] `MasteringExportSuiteTests` pass.
Status: done

### S-074 Verified Master, AudioQC, Rendered Subtitle QC & Season Auto-Master
As the user, a staged MKV must pass verification before it replaces an earlier master, optional read-only AudioQC reports EBU R128 loudness, Rendered Subtitle QC checks real `libass` frames and font portability, and Season Auto-Master runs a dry run before mastering a season under a Draft, Standard or Strict policy.
Checkpoint: `12-15b-2` (`4471fbb`, `15ce138`, `be4e24a`, `bd4581b`)
Screens: export-sheet, capture-queue
Depends: S-073
Acceptance:
- [unit] `VerifiedMasterAndRenderedQCTests` covers fingerprints, staged promotion, failure and cancel paths, rendered QC, font states and Auto-Master policies.
Status: done

### S-075 ASS-safe Find & Replace and QC Fix-It
As the user, I find and replace with regex across a season without touching ASS tags, and apply selected QC fixes in one undo step.
Checkpoint: `12-18` (`298b4d2`)
Screens: flagged-review, stt-compare, sub-compare, export-sheet
Depends: S-040
Acceptance:
- [unit] `ASSTagSafeReplaceAndQCFixTests` and `ExportReleaseNotesDefaultTests` pass.
Status: done

### S-076 Episode Checkpoints, visual diff & patch notes
As the user, I save named checkpoints, compare them with another checkpoint, a `.zgmfx` bundle or the last exported master, restore text or timing per cue, and copy `v2` patch notes from the diff.
Checkpoint: `12-19a`, `12-20a-1` (`0d17594`, `9b3f827`)
Screens: flagged-review, sub-compare
Depends: S-060, S-066
Acceptance:
- [unit] `EpisodeCheckpointEngineTests` and `PatchNotesAndSpellcheckTests` pass.
Status: done

### S-077 Season Progress Matrix & Keyboard Shortcuts
As the user, the Season panel shows eight readiness stages per episode with one Next Action, and `⌘/` opens a searchable list of verified shortcuts.
Checkpoint: `12-19b` (`a422657`)
Screens: capture-queue
Depends: S-055b
Acceptance:
- [unit] `SeasonProgressAndShortcutsTests` pass.
Status: done

### S-078 Season memory & local season intelligence
As the user, I get suggestions from earlier approved translations and scoped OCR corrections, find recaps and repeated scenes, compare OP/ED versions, and search a season by meaning on this Mac.
Checkpoint: `12-20a-2` (`a49bcdf`, `16a9e67`)
Screens: flagged-review, stt-compare, sub-compare, presets-glossary, capture-queue
Depends: S-071
Acceptance:
- [unit] `SeasonMemoryAndIntelligenceTests` pass, with no Stage Cache invalidation.
Status: done

### S-079 Signs & Songs Track Builder & speaker styling
As the user, I export up to six tracks (Full Dialogue, Honorifics, Signs & Songs, Signs Only, Japanese and Romaji) with per-cue overrides, and give a character their own dialogue style.
Checkpoint: `12-20b-1` (`2abc12b`)
Screens: export-sheet, presets-glossary
Depends: S-063, S-071
Acceptance:
- [unit] `SignsAndSpeakerStylingTests` pass.
Status: done

### S-080 Raw Japanese sign translation & HDR-aware eyedropper
As the user, I opt in to OCR and translate Japanese signs into positioned `\an5\pos` cues, and sample subtitle colors from video frames with BT.2390 tone mapping and clipping warnings.
Checkpoint: `12-20b-2` (`c9fb120`, `3bb3b1a`)
Screens: flagged-review, sub-compare, presets-glossary
Depends: S-070, S-079
Acceptance:
- [unit] `RawSignAndHDREyedropperTests` and `test_raw_sign_ocr.py` pass.
Status: done

### S-081 Video-optional subtitle & relay translator
As the user, I translate original-language captions, relay a foreign subtitle file, or ground the relay in a transcript without attaching a video, using Apple Translation or a configured AI engine, with divergence flags.
Checkpoint: `12-20c` (`28e4118`, `73e5173`)
Screens: ai-drafts, sub-compare
Depends: S-053
Acceptance:
- [unit] `SubtitleRelayTranslatorTests` and `test_subtitle_translator.py` pass.
Status: done

### S-082 Source Pre-Flight, broadcast captions, SDH & coverage
As the user, I check framing, streams and media integrity before extraction, import EIA-608 `.scc` or ARIB STD-B24 captions, add opt-in SDH cues from on-device SoundAnalysis, and inspect seven coverage lanes and a timing heatmap.
Checkpoint: `12-21a` (`c5f85fe`, `2635a1e`)
Screens: capture-queue, flagged-review, sub-compare
Depends: S-061, S-068
Acceptance:
- [unit] `PreFlightCoverageAndBroadcastTests` pass.
Status: done

### S-083 Intelligent Cue Split, cue locks & Pop-Out Monitor
As the user, I split a cue at a natural break, lock text or timing so batch edits skip it, see neighboring cues, compare frames with Onion-Skin Verify, and move video to a second monitor.
Checkpoint: `12-21b` (`7893170`, `fb700f1`)
Screens: flagged-review, stt-compare, sub-compare
Depends: S-066
Acceptance:
- [unit] `ReviewErgonomicsAndTheaterQoLTests` pass, including all eight lock combinations for Run Cleanup.
Status: done

### S-084 ASS to Blu-ray PGS (`.sup`) export
As the user, I export styled `.ass` as a Blu-ray `.sup`, including paired `.eng.sup` and `.enm.sup` files, through a pure-Swift encoder.
Checkpoint: `12-21c-1` (`be0be52`)
Screens: export-sheet
Depends: S-061, S-063
Acceptance:
- [unit] `PGSBitmapEncoderTests` covers encoding limits and live round trips through `PsychoFrame`.
Status: done

### S-085 Translator Notes, spreadsheets & Project Archives
As the user, I attach notes to cues, send cues through `.csv` or `.xlsx` and review conflicts before applying them, and back up or restore a project as a SHA-256 verified `.stts`.
Checkpoint: `12-21c-2` (`38ca2f4`, `65f8cef`)
Screens: flagged-review, sub-compare, export-sheet
Depends: S-066, S-076
Acceptance:
- [unit] `TranslatorNotesSpreadsheetAndArchiveTests` covers ZIP limits, conflicts, locks, tamper rejection and rollback. **Replace Existing Project** clears earlier undo steps.
Status: done

### S-086 Selective Re-Extraction, vocal isolation & Engine Shootout
As the user, I re-run OCR, frame capture, transcription or QA on selected cues, reduce background music locally before transcription, and compare engines by WER, CER and latency.
Checkpoint: `12-22` (`2ed155a`, `0271e23`)
Screens: capture-queue, flagged-review, stt-compare, settings-engines
Depends: S-019, S-066
Acceptance:
- [unit] `SelectiveReextractionAndShootoutTests` and `test_vocal_isolation_and_reextract.py` pass.
Status: done

### S-087 `mls-cli`, Shortcuts, Spotlight & CC0 sample
As the user, I run QC, export, archive checks and the sample from the command line, use four non-AI Shortcuts actions, opt in to Spotlight per project, and explore the original *Rooftop Signal* CC0 sample offline.
Checkpoint: `12-16` (`da5d8d1`, `ada968a`)
Screens: capture-queue
Depends: S-085
Acceptance:
- [unit] `CLIShortcutsSpotlightAndSampleTests` pass and `tools/check-bundle.sh` verifies the bundled executable and App Intents metadata.
Status: done

### S-088 Global `⌘K` Command Palette
As the user, I press `⌘K` to search every workspace action, see why one is unavailable, and run it from the keyboard.
Checkpoint: `12-17` (`8a46ef5`)
Screens: all
Depends: S-077
Acceptance:
- [unit] `CommandPaletteTests` pass.
Status: done

### S-089 Native Liquid Glass chrome
As the user, floating controls, HUDs and palettes use one native Liquid Glass surface that turns opaque under Reduce Transparency.
Checkpoint: `12s` (`b60e686`)
Screens: all
Depends: S-048
Acceptance:
- [snap] All 46 Light and Dark snapshots pass `tools/check-layout.swift`.
Status: done

### S-090 Release audit fixes
As the user, my source files, archives, undo history, cue locks and credentials stay protected when work fails, overlaps or is cancelled.
Checkpoint: `13A-3a`, `14b`, `14c`, `15` (`37d74ab`, `bd31597`, `35733d1`, `4f43bc6`, `ec84f28`, `3d12b49`, `f5a9c94`, `cdfd0aa`)
Screens: all
Acceptance:
- [unit] All 48 audit findings are closed with regression coverage in the Swift and worker suites.
Status: done

### S-091 Accuracy-first extraction & Combine Lines
As the user, I get one clean cue per subtitle with exact times, even when that takes longer, and I combine leftover pieces of a line in Flagged Review, STT Compare or Sub Compare.
Checkpoint: `17a`
Screens: capture-queue, flagged-review, stt-compare, sub-compare
Depends: S-010, S-015, S-018, S-083
Acceptance:
- [unit] `CueCoalescingEngineTests`: lines split by OCR noise and karaoke bursts become one cue after Stage 1 and Stage 2. Distinct lines, such as `Unit 01` and `Unit 02`, never do.
- [unit] `CombineLinesTests`: **Combine with Next** (`⌥⌘M`), **Combine Selected Lines** and **Combine Near-Duplicates** each undo and redo in one step and refuse locked cues.
- [unit] `Stage1TimingAccuracyTests`, `SubtitleNoiseFilterTests`, `CaptureZoneAutoDetectorTests` and `test_gemma4_ocr.py` cover exact times, noise, full-width zones and one crop per OCR call.
Status: done

### S-092 Full-episode reliability & editing in Theater QC
As the user, Stage 1 finishes full episodes, signs are found without drawing a box, and I can fix a line in Theater QC while I watch it.
Checkpoint: `17b`
Screens: capture-queue, stt-compare, sub-compare, theater-qc
Depends: S-019a, S-083, S-091
Acceptance:
- [unit] `Stage1WatchdogTests`: work longer than the deadline never trips the watchdog while it makes progress. A true stall and **Stop** end it at once.
- [unit] `CaptureZoneAutoDetectorTests`: **Default Scan**, **Light Scan** and **Deep Scan** schedules, recurrence and cancellation.
- [unit] `DynamicSignTrackerTests`, `Stage1SignTests`: signs become positioned cues. Dialogue, credits and noise do not.
- [unit] `TheaterQCInlineEditTests`, `PsychoFramePlayerTests`: **Bands** and **Overlay** defaults, one-step undo, locks, volume, mute and speed.
- [unit] `ClearSTTResultsTests`: **Clear STT Results** keeps text, timing and locks, also after a reload.
- [snap] `tools/check-layout.swift` fails when a label is cut short. All pages and Theater QC pass at 880×560 and 1160×760.
Status: done

### S-093 Translator models, frame-exact timing & Clear actions
As the user, I translate with the `mobiusNT` JP→EN models, get cue times that sit on real frames, resize the window while Theater QC is open, and clear any workspace safely.
Checkpoint: `17c`
Screens: capture-queue, bitmap-subs, flagged-review, stt-compare, presets-glossary, sub-compare, timing-fixer, ai-drafts, karaoke, theater-qc, export, settings
Depends: S-083, S-091, S-092
Acceptance:
- [unit] `PreM5UpgradesTests`, `LocalLLMSupportTests`, `test_mlx_lm_session.py`: all three models resolve for translation and sign OCR with the right settings.
- [unit] `SubtitleTimingRefinerTests`, `Stage1TimingAccuracyTests`: variable frame rates, fades and scene cuts.
- [unit] `CombineLinesTests`: **Combine with Next** keeps the first line's text and extends it to the end of the next line, with one-step undo and locks.
- [unit] `HonorificsSourceMatchEngineTests`: `Source: eng` or `Source: enm` for burned-in and bitmap subtitles only.
- [unit] `ClearContentsTests`: each Clear action removes only its own contents and undoes in one step where cues or document data change.
- [unit] `TheaterQCWindowTests`: auto-hiding bars, pop-out close and reopen, playback ticks on every player.
- [snap] With Theater QC open, the window takes 880×560, 1160×760 and 1440×900 and follows a corner drag in **Bands** and **Overlay**. **Done** and the red button close the pop-out window.
Status: done

### S-094 Season OP / ED marks & a roomier Theater QC
As the user, I mark the opening and ending once while I watch, reuse them for the rest of the season, and see a larger picture in Theater QC.
Checkpoint: `17d`
Screens: theater-qc, capture-queue, flagged-review, stt-compare, sub-compare, settings
Depends: S-092, S-093
Acceptance:
- [unit] `SeasonSongEngineTests`: the end must follow the start, and the lines and chapters inside a range are found.
- [unit] `SeasonSongMarksTests`: marks survive a save, a reload and a shared Show Preset. **Apply Season OP** corrects or adds lyrics, keeps locked cues and undoes in one step.
- [unit] `LocalLLMSupportTests`, `PreM5UpgradesTests`, `test_mlx_lm_session.py`: the renamed `mobiusNT` repositories, and old names carried over from saved settings.
- [unit] `TheaterQCWindowTests`: the bars stay while paused, over a bar or band, and while a menu is open.
- [snap] The window's buttons share the first row of the top bar and stay clear of the title, also in the pop-out window. **Done** brings the normal title bar back.
- [snap] During playback the picture grows when the bars hide, and shrinks back on pause.
Status: done

### S-095 Quick line fixes in Theater QC & cast import
As the user, I delete a stray line or correct a misread name without leaving the video, fix it for the season, and fill the Character Sheet from AniList or MyAnimeList.
Checkpoint: `17e`
Screens: theater-qc, flagged-review, stt-compare, sub-compare, presets-glossary
Depends: S-092, S-094
Acceptance:
- [unit] `TheaterQCInlineEditTests`: one click deletes a line in **Bands** and **Overlay**, one `⌘Z` restores the whole cue, and a locked cue refuses with a notice.
- [unit] `TheaterQCInlineEditTests`: buttons that show their own state add no message. **Find & Replace** pauses playback.
- [unit] `FindReplaceTrackEngineTests`, `FindReplaceAndCastImportTests`: **Replace All** corrects `eng`, `enm` or both, keeps locked cues and honorifics, and undoes in one step. A season rule is saved once and corrects the next episode.
- [unit] `AnimeCastImportEngineTests`: links, titles, pages, the MyAnimeList fallback, name order, duplicates and errors, all from fixtures.
- [unit] `Stage1TimingAccuracyTests`, `Stage1DecoderTests`: a scan ends as soon as its decoder exits. It could wait forever.
- [unit] `TheaterQCWindowTests`: an adaptive color resolves off the main thread. Doing so could end the app.
- [snap] In **Overlay**, a visible bar never covers a subtitle or its delete button.
- [snap] The **Find & Replace** and **Import from AniList / MAL…** buttons and sheets fit at 880×560 and 1160×760 without cut-off labels.
Status: done

### S-096 Clean Theater QC playback & smaller JP→EN models
As the user, I watch an episode with nothing beside the subtitles, delete a line only while I edit it, move 5 seconds with the arrow keys, and run the JP→EN translator on a 32 GB Mac.
Checkpoint: `17f`
Screens: theater-qc, settings
Depends: S-093, S-095
Acceptance:
- [unit] `TheaterQCInlineEditTests`: only the open editor deletes a line. One `⌘Z` brings it back, even when it was the only line. A locked line refuses and keeps what was typed.
- [unit] `TheaterQCInlineEditTests`: the editor always takes the keyboard, and in **Overlay** the hint never covers it.
- [unit] `TheaterQCWindowTests`: `←` and `→` move 5 s per press, also in a quick row, and stay inside the episode. `,` and `.` move one frame.
- [unit] `TheaterQCInlineEditTests`, `SeasonProgressAndShortcutsTests`: each Theater QC key does what the `⌘/` list says and yields to text, and no two shortcuts in one place share keys.
- [unit] `TheaterQCWindowTests`: the speed control keeps the accent while another window has the keyboard. AppKit used to turn it white.
- [unit] `LocalLLMSupportTests`, `test_mlx_lm_session.py`: the 4-bit, 5-bit and 6-bit `mobiusNT` Qwen 3.8 models are offered for translation at temperature 0.3 and for sign OCR at 0.0, with thinking off.
- [snap] Real key presses and a real click on the delete button work in the main window and in the pop-out.
- [snap] The bars show no watch status, and the speed control has the accent at 1× and 1.5×, in front and behind another window, in Light and Dark.
- [snap] **Settings** shows the name and bit depth of the 4-bit, 5-bit and 6-bit models in full. The sizes and the repository ID are below the picker.
Status: done

### S-097 Accurate local models, an anime title picker & exact characters in Sub Compare
As the user, I extract hardsubs without a crash, run local models with the settings their makers recommend, choose the right season before I import its cast, and see at once which letter differs between two tracks.
Checkpoint: `18a`
Screens: sub-compare, presets-glossary, settings
Depends: S-045, S-095, S-096
Acceptance:
- [unit] `test_asr_guardrails.py`: each local speech model only gets the settings it accepts. `condition_on_previous_text` ended every Hugging Face Whisper run.
- [unit] `test_mlx_lm_session.py`, `test_gemma4_ocr.py`: thinking, sampling, the presence penalty, the image budget and image-before-text order reach `mlx-lm` and `mlx-vlm`. An answer that ran out of room is refused.
- [unit] `LocalLLMSupportTests`: the 4-bit Gemma 4 JP→EN model is offered for translation and sign OCR. Only local text and OCR results get a new cache key.
- [unit] `AnimeCastImportEngineTests`, `FindReplaceAndCastImportTests`: a title lists up to 10 anime from AniList, or from MyAnimeList when AniList has none. The chosen one loads its own cast, and **Back to Results** returns to the list.
- [unit] `SubCompareDiffTests`: exact characters stand apart from the rest of a changed word, also for split words, times and older saved comparisons. Without them, both lines read the same.
- [snap] A selected Sub Compare track has a 2 pt outline and the same background as the others, in Light and Dark.
- [snap] The anime results, a cast and the 4-bit, 5-bit and 6-bit model names fit at 880×560 and 1160×760 without cut-off labels.
Status: done

### S-098 STT Compare studio, sign export & punctuation fixes
As the user, I correct lines beside their frame, tag on-screen text for typesetting, join the halves of a line that another one interrupts, fix punctuation in one click, and empty the workspace for a new project.
Checkpoint: `18b`
Screens: stt-compare, export, presets-glossary
Depends: S-025, S-040, S-093, S-097
Acceptance:
- [unit] `STTCompareStudioTests`: **Clear All** empties the episode or only its audio results, and leaves no selection, filter, picture or dismissed warning behind. One `⌘Z` brings the lines back with their locks.
- [unit] `STTCompareStudioTests`, `SignTagExportTests`: a sign tag and its comment are saved and undone. `.ass` gives signs a plain `sign` style and a `Comment:` note. Without signs it stays byte-identical.
- [unit] `STTCompareStudioTests`, `CueListOrderEngineTests`: moving a line changes no time and survives a reload. **Combine with Next** joins it with the row below and leaves the line between alone.
- [unit] `STTCompareStudioTests`, `STTCompareInteractionTests`: while no episode is selected, each one keeps its lines together. Lines move and combine only inside it, and the buttons above the list work on the episode of the selected line.
- [unit] `STTCompareInteractionTests`: the new buttons of a line work in the cards, the table and the gallery, and **Auto-Fix Hygiene** also in the export sheet. Each press is one undo step.
- [unit] `STTCompareInteractionTests`: on the real page, clicking and typing never scroll the list, and **Next Mismatch** and other jumps do. A handle drags its line, scrolls at the edge and gives up on `Esc`.
- [unit] `STTCompareInteractionTests`: **List** and **Gallery** keep the selected line. `←` and `→` step through the gallery and the full frame, and belong to the text box while someone types. Locked text stays as it is. In the smallest window, the gallery shows a line with its warning and transcripts in full.
- [unit] `SubtitleHygieneEngineTests`, `STTCompareStudioTests`: spacing and punctuation errors are found, and valid dialogue, numbers and abbreviations are left alone. **Fix** and **Auto-Fix Hygiene** undo in one step and skip locked text. A dismissed warning stays away in STT Compare and Pre-Export QC until it is restored.
- [unit] `AnimeCastImportEngineTests`: Tenrai answers when AniList cannot, and jikan-edge when both cannot. A busy service is left alone for as long as it asks.
- [snap] Cards, table, Gallery, the full frame, **Clear All**, Pre-Export QC and the cast sheet fit at 880×560 and 1160×760 in Light and Dark without cut-off labels.
Status: done

### S-099 Quiet keys, Gallery video & models by role
As the user, I press keys without alert sounds, correct lines beside the real video, see a frame as large as it can be, and find the models that my Mac can run.
Checkpoint: `18c`
Screens: stt-compare, settings
Depends: S-093, S-098
Acceptance:
- [unit] `QuietKeysTests`: keys of STT Compare and Theater QC are used once, also while held or when there is nowhere to go. A key without a use ends quietly, and a text box gets every key that types.
- [unit] `FrameLayoutSolverTests`: the editor of the full frame goes below or beside it, whichever gives the larger frame. Frame and video have the exact shape of their source.
- [unit] `STTGalleryVideoTests`: another line moves the Gallery video to its start and pauses it. Only one player has sound, and leaving the Gallery closes the video. Without a video, the still frame stays.
- [unit] `FrameLayoutSolverTests`, `STTCompareInteractionTests`: the parts around the video fill the page at 880×560 and 1160×760, for 4:3 and 16:9. In the smallest window, a line with its warning and transcripts fits.
- [unit] `LocalModelSectionsTests`, `DependencyModelsTests`: models are listed by role. The ones over the memory budget are in a list that starts closed and says when one of them is on disk.
- [unit] `STTCompareStudioTests`: a page that draws while the list gets shorter does not crash.
- [snap] `stt-stage` and `settings-dependencies` in Light and Dark at 880×560 and 1160×760: no bars, no gaps, no cut-off labels.
Status: done

### S-100 Spelling, song tags, multi-select & lifted cards in STT Compare
As the user, I see misspelled words and wrong punctuation in every line without the names of the show being marked, tag openings, endings and karaoke, change several lines at once, and watch the cards make room while I drag.
Checkpoint: `18d`
Screens: stt-compare, export
Depends: S-098, S-099
Acceptance:
- [unit] `GlossarySpellcheckSupportTests`: words of the Glossary and the Character Sheet are never underlined, also as possessives. Close names come first in the menu. **Replace All** needs two or more lines. The dictionary follows the language of the lines, not the spoken one of the Show Preset.
- [unit] `SubtitleHygieneEngineTests`, `GlossarySpellcheckSupportTests`: spaces around punctuation are marked where the rules are certain, and valid dialogue, numbers and abbreviations are left alone.
- [unit] `STTCompareEditingTests`: a correction, **Replace All** and **Add to Glossary** are one undo step each and skip locked text. The word loses its underline in every line at once.
- [unit] `SongTagTests`, `STTCompareEditingTests`: **OP** and **ED** exclude each other, and **Karaoke** goes with either or none. Tags survive undo, checkpoints, archives and a store written by `18c`. `.ass` without tags stays byte-identical.
- [unit] `LineSelectionTests`, `STTCompareEditingTests`: `⇧`-click and `⌘`-click select as in Finder. Tags, **Combine Selected** and a drag change all selected lines in one undo step, respect locks and leave the lines between alone. Moving changes no time.
- [unit] `STTCompareEditingScreenTests`, `STTCompareInteractionTests`: on the real page, a right-click on an underlined word opens its menu, `Esc` clears a selection without a sound, and the lifted cards land in the slot that the others left open.
- [snap] `stt-editing` in Light and Dark at 880×560 and 1160×760: underlines, five song badges, the selection bar, a card and a deck in mid-drag, Gallery and full frame, with no cut-off labels.
Status: done

### S-101 New Series, season openings and endings & names
As the user, I set up a season once and queue any episode later, correct its opening and ending only in the first episode, and decide once how a name is spelled.
Checkpoint: `18e`
Screens: capture-queue, stt-compare
Depends: S-094, S-097, S-100
Acceptance:
- [unit] `ShowSeriesTests`: the recorded answers of Tenrai and jikan-edge give the same openings and endings. Ranges such as `eps 1-13`, open or missing ones, and episode numbers in file names are read. A choice by hand beats MyAnimeList.
- [unit] `SeriesAppTests`: the sheet saves show, cast, songs and 12 files as one undo step. One of them is queued, and all 12 stay with the series after a reload. A single video never asks anything.
- [unit] `SeasonThemeTemplateEngineTests`, `SeriesAppTests`: tags in episode 1 save the opening. Episode 2 gets the clean lines after a cold open of 95 s, with garbled and split lines, as one undo step. A skipped opening, another slot, locked lines, signs and dialogue stay as they are.
- [unit] `GlossaryRomanizationResolverTests`, `SeriesAppTests`: “Ychko” and “Ychke” become “Youko” in Stage 3. “Yohko” is never changed without the one question per series. “ran”, “may”, “ten”, “check” and “come” are left alone.
- [unit] `test_mlx_lm_session.py`, `SubtitleRelayTranslatorTests`: 75 cues in three batches load the local model once, with progress after each batch, and its memory is free after the end, an error or Cancel.
- [unit] `QuietKeysTests`: keys without a use are silent in sheets, in the text box of a line and while no window has the keyboard. Typing, selecting and `⌘Z` work as before.
- [snap] `series` in Light and Dark at 880×560 and 1160×760: the sheet empty, with results and filled in, the series card and offer in Capture & Queue, both banners in STT Compare and **Apply Season OP/ED**, with no cut-off labels.
Status: done

### S-102 Pre-release polish
As the user, I always find **Run Cleanup** and **Export…** in Flagged Review, see only true warnings and pictures, and read the same exact differences in a Diff PDF as on screen.
Checkpoint: `18f`
Screens: flagged-review, capture-queue, settings, sub-compare, stt-compare
Depends: S-097, S-099, S-100
Acceptance:
- [snap] `flagged-review` in Light and Dark at 880×560 and 1160×760: **More Tools**, **Run Cleanup** and **Export…** are always in the toolbar, which never needs the overflow button of macOS.
- [unit] `PreReleasePolishTests`, `SubtitleCleanupEngineTests`: **Unknown Term** checks the language that the lines are written in, also when the show is spoken in Spanish, Korean, French or Japanese. Contractions, and names of the Glossary and the Character Sheet, are never flagged, also as possessives.
- [unit] `TheaterQCRangesAndProgressTests`: the Season Progress Matrix and the Season Release Report say nothing about what was watched. `Verified` and `Outdated` stay, and so do the stored fields.
- [unit] `PreReleasePolishTests`: a sign scan below 2 fps shows a hint until **Use 2 fps** or **Dismiss**, also after a restart. The saved rate never changes by itself.
- [unit] `SubComparePDFDiffTests`: the Diff PDF marks the same characters as the cards, in dialogue and times, and no highlight covers another one.
- [unit] `STTCompareInteractionTests`: without its video, the full frame shows **Media Offline** with the file name, and the line can be edited, undone, tagged and left. A locked line with badges, a warning and a long transcript fits the Gallery at 880×560.
Status: done

### S-103 Installed models, GPU memory limit & saved Show Presets
As the user, I choose only among the local models on this Mac, run a large one without changing macOS for good, and always see whether my Show Preset is saved.
Checkpoint: `18g`
Screens: settings-dependencies, settings-engines, presets-glossary
Depends: S-097, S-099, S-101
Acceptance:
- [unit] `LocalModelSectionsTests`: every group of models in Dependencies, also the closed one over the memory budget, goes from the least RAM to the most, then from fewer bits to more, then by name. The six translators based on Gemma 4 31B and Qwen 3.8 27B count as **Vision + Text** and are listed once.
- [unit] `test_gemma4_ocr.py`: these six read subtitles and signs with the settings of their family, also from a folder on this Mac.
- [unit] `LocalModelChoicesTests`, `ModelPickerTests`: the pickers for STT, Vision OCR, Raw JP Sign OCR and local text models list only installed models. Without one they show **No local … models installed** and **Install Models…**. A saved model that was deleted stays saved and shows **(Not Installed)** with **Open Dependencies…**.
- [unit] `MetalWiredLimitTests`: Experimental Mode raises `iogpu.wired_limit_mb` only for a job whose local model is over the safe budget, before the worker starts, with one question per job or queue. The old value comes back after the last worker process ended, failed or was stopped, and also after a crash of the app. A higher limit set by hand is never touched. Tests never call `sudo` and never open the administrator prompt.
- [unit] `PresetSavingTests`: a new name from the header or **Rename…** is stored, survives a restart and shows in every picker. A blank name is refused. Return, leaving a field, **Save Preset**, `⌘S`, another preset and closing the window all keep every edit.
- [snap] `preset-saving`, `settings-dependencies` and `settings-engine-models` in Light and Dark at 880×560 and 1160×760: no label is cut off.
Status: done

### S-104 Smooth STT Compare, full frame without scrolling & quiet karaoke
As the user, I scroll through a whole episode in STT Compare without a stutter, see a line and its large frame at once, and get no red underlines in romanized songs.
Checkpoint: `18h`
Screens: stt-compare, flagged-review
Depends: S-097, S-098, S-100
Acceptance:
- [snap] `stt-scroll` with 460 lines, pictures, badges, warnings and underlines at 120 Hz: 95 of 100 frames take less than 8.3 ms while cards and table scroll.
- [unit] `STTCompareScrollTests`: scrolling builds no new rows and never looks up a word again. Rows that were used again drag, select, tag and open their menu for the line they show.
- [unit] `FrameLayoutSolverTests`, `CueFrameSheetTests`: the editor of the full frame goes where nothing scrolls, then where the frame is larger, without bars. A locked line with three badges, a warning and three transcripts shows whole for 16:9 and 4:3 frames, and in the Gallery **Copy** is never cut off.
- [unit] `KaraokeSpellingTests`: a line with the **Karaoke** tag, with or without **OP** or **ED**, has no red underline and no **Unknown Term**, but keeps its punctuation marks. Without the tag they are back at once.
- [snap] `stt-stage` in Light and Dark at 880×560 and 1160×760.
Status: done

### S-105 Darker Dark Mode, two-row table, preset names from the anime & native MLX speech models
As the user, I work on an almost black canvas, see about twice as many lines in the Compact Split Table, never have to name a new Show Preset after picking its anime, and run Anime Whisper and MOSS natively on Apple Silicon.
Checkpoint: `18i`
Screens: every page in Dark Mode, stt-compare, presets-glossary, settings-dependencies, settings-engines
Depends: S-037, S-038, S-101, S-103, S-104
Acceptance:
- [unit] `DarkPaletteTests`: Dark Mode goes from `#0F0F0F` up in steps that are each lighter. Text, times, badges and accents reach 4.5:1 and squiggles 3:1 on every step. Light Mode has the colors it had.
- [unit] `STTCompareScrollTests`: a line of the table is two rows tall beside the sidebar of a 1160 pt window, also when it is verified, at the top, scored or part of a song. It grows for a text that wraps or a punctuation warning, and nothing is cut off at 880 pt.
- [snap] `stt-scroll`: 95 of 100 frames still take less than 8.3 ms.
- [unit] `FindReplaceAndCastImportTests`, `SeriesAppTests`, `PresetSavingTests`: a Show Preset with a default name takes the title of the anime from **Import from AniList / MAL…** and **New Series**, in the header, the list, the pickers and its jobs, as part of the same ⌘Z step. A name that somebody typed always stays. A title that is taken gets a number.
- [unit] `ASRModelCapabilitiesTests`, `ModelCacheScannerTests`: both MLX models are listed by RAM, count as installed only with the files that their loader opens, and replace a saved `litagin/anime-whisper` or MOSS on this Mac. A LAN server keeps its own model.
- [unit] `test_mlx_speech_models.py`: Anime Whisper runs in `mlx-whisper` and MOSS in `mlx-audio` from a folder on this Mac, without a download and without code from the repository. A tiny model with the real names loads with no weight missing and none left over.
Status: done

### S-106 Local models with less memory, one at a time and offline
As the user, I translate with a large local model without the Mac running out of memory, and Line Polish, AI Draft and the other text jobs use exactly the model that is installed, also without a network.
Checkpoint: `18j`
Screens: none
Depends: S-097, S-103
Acceptance:
- [unit] `test_mlx_memory_policy.py`: Experimental Mode keeps at most 256 MB of freed GPU memory, reads the prompt in steps of 256 tokens and translates 15 lines at a time with a token limit. A model close to the safe budget gets 512 MB and 512 tokens. Every batch of a translation or of OCR gives its memory back. `kv_bits` and `max_kv_size` are never used. A text job keeps no vision weights, and OCR always keeps them.
- [unit] `LocalModelGateTests`: the worker of a local model starts only after the last process of the one before has ended, across stages and jobs. A waiting job says so and can be stopped. Cloud models and servers never wait.
- [unit] `LocalModelTargetTests`: AI Line Polish, Conflict Judge, AI Draft, Subtitle Translator and Chapters pass the folder of the installed model. A missing model shows **is not installed — install it in Settings → Dependencies**, and no worker starts. Cloud models, APIs and servers stay as they were. A model over the budget raises the GPU memory limit in Experimental Mode only while it runs.
Status: done

### S-107 Clear All that clears, one app in the Dock, live video in the full frame & a tidy Gallery
As the user, I empty STT Compare with one button, never see a second app in the Dock, watch and delete lines in **Frame & Subtitle**, and pick several lines in the Gallery's filmstrip without a banner over the video.
Checkpoint: `18k`
Screens: stt-compare, capture-queue
Depends: S-097, S-098, S-100, S-104
Acceptance:
- [unit] `STTCompareStudioTests`: **Clear All** says how many lines it removes and how many of them are locked, and also removes the lines of episodes that are no longer in the Queue. It is one `⌘Z` step, and a restart keeps the result. Deleting an episode deletes its lines in the same save.
- [unit] `SingleInstancePolicyTests`: a second copy that somebody opens hands over to the first one and quits. Test runs, command line runs and App Intents never do.
- [unit] `STTGalleryVideoTests`: the sheet opens with its video paused at the line and follows every step. A held arrow key seeks only to the line where it stops. The still frame covers the way there, and **Media Offline** leaves the line editable. The video closes with the sheet.
- [unit] `STTGalleryVideoTests`: **Trash** in the sheet deletes the line, goes on with the next one or the one before the last, and closes the sheet after the only one. Locked lines stay, and `⌘Z` works after the sheet has closed too.
- [unit] `FrameLayoutSolverTests`, `CueFrameSheetTests`: with the controls below the picture nothing scrolls and no bars show at 880×560 and 1160×760, for 16:9 and 4:3.
- [unit] `GallerySelectionTests`: `⇧`-click and `⌘`-click in the filmstrip, `Esc` without a beep, and **OP**, **ED**, **Karaoke**, **Sign**, **Combine Selected** and **Trash** for all selected lines in one `⌘Z` step each. The notices about an episode are below the transcripts and above the buttons of a line, and a line with everything a line can have is not cut off.
- [snap] `stt-stage` in Light and Dark at 880×560 and 1160×760.
Status: done

### S-108 Qwen3-ASR on MLX and a compact side-by-side Diff PDF
As the user, I can transcribe Japanese dialogue offline with names from my Show Preset and print a dense comparison of the original and revised subtitles.
Checkpoint: `18l`
Screens: settings-dependencies, settings-engines, sub-compare
Depends: S-037, S-055, S-105, S-106
Acceptance:
- [unit] ASRModelCapabilitiesTests, LocalModelSectionsTests and ModelCacheScannerTests cover RAM order, installed files, picker choices and preset vocabulary.
- [unit] test_mlx_speech_models.py loads a tiny BF16 model with the published tensor layout offline, checks Japanese speech windows and slice times, skips invalid audio and releases the model before the next pass.
- [unit] SubComparePDFDiffTests checks searchable Compact pages with at least 25 aligned rows on the first page, exact highlights, Japanese text, timing changes and one-sided gaps.
Status: done

### S-109 One mode picker and Classic, a workspace of three panes in STT Compare
As the user, I switch between Detailed, Compact, Gallery and Classic with one click. In Classic I work as in Aegisub: the video, the waveform and the editor of one line stay above a dense list of every line.
Checkpoint: `18m`
Screens: stt-compare
Depends: S-025, S-097, S-098, S-100, S-104, S-107
Acceptance:
- [unit] `STTCompareViewModeTests`: the older pair of choices becomes one mode, once. The mode survives a restart, and an unknown one opens Detailed.
- [unit] `ClassicWorkspaceLayoutSolverTests`: the top gets 48 % of the height until a divider is dragged, and the video as much width as its shape needs. No pane gets smaller than its minimum at 880×560, 1160×760 or on a large display, and a double-click on either divider puts both back (one until `19c`).
- [unit] `STTCompareClassicTests`: going through all four modes keeps the line, the filter, the search and what was typed, without a beep. A click, `↑` or `↓` shows the line in the video, the waveform and the editor, and the list moves only when the line is out of sight.
- [unit] `STTCompareClassicTests`: typed times, text, **Karaoke**, **Trash**, **Combine with Next** and **Combine Selected** are one `⌘Z` step each and show in the list at once. A locked time cannot be typed over. **Media Offline** leaves the line editable.
- [unit] `STTCompareClassicTests`: all of a row selects with `⇧` and `⌘`, drags and opens its menu, and a double-click edits the text in the row (it opened **Frame & Subtitle** until `19c`). 400 lines scroll without a new row or a dictionary lookup.
- [unit] `STTCompareClassicTests`: with either divider at either end, at 880×560 and 1160×760, for 16:9 and 4:3, no button, time or text box is cut off. Only the notes and the list scroll.
- [snap] `stt-classic` in Light and Dark at 880×560 and 1160×760. `stt-scroll` keeps the 95th percentile of a frame in Classic below 8.33 ms.
Status: done

### S-110 Reference Lyrics for openings and endings
As a reviewer, I paste the lyrics once per song and fix tagged subtitles from the first episode onward.
Checkpoint: `18n`
Screens: presets-glossary, stt-compare
Depends: S-057, S-109
Acceptance:
- [unit] Japanese, Romaji and English retain stanza breaks through preset saves, switches, archives and episode-to-preset transfer. Older songs open with empty lyrics.
- [unit] S-057 TV cuts and aligned transcript readings guide corrections. Skip uncertain or locked text, signs, dialogue and other songs. Preserve tags and timing. Both Undo controls restore the lines and season template.
- [snap] `theme-lyrics` shows the expanded preset, Gallery sheet and Gallery notice on song and dialogue in both appearances at 880×560 and 1160×760.
Status: done

### S-111 Time and edit lines in exact video frames in STT Compare
As a timer, I switch STT Compare from Time to Frames and set the first and the last frame of a line, so it never shows on a neighboring frame.
Checkpoint: `18o`
Screens: stt-compare
Depends: S-025, S-097, S-098, S-104, S-109
Acceptance:
- [unit] `VideoFrameTimelineTests`: frames follow the packet times of a video with a variable frame rate, or an exact constant rate while they are read or when the file is offline. `F 100 → 100` lasts from frame 100 to the start of frame 101. A start snaps up, an end snaps down, and a line keeps at least one frame.
- [unit] `VideoFrameTimelineTests`: 500 lines of one frame each show in `.ass` on their own frame and on no other, at constant and variable rates. Lines that were not timed in frames export byte for byte as before.
- [unit] `STTCompareFramesTests`: one saved **Time | Frames** switch changes Detailed, Compact, Gallery, Classic and **Frame & Subtitle**. No row gets taller, also with six-digit frames, and no control is cut off at 880×560 or 1160×760.
- [unit] `STTCompareFramesTests`: typed frames, `±1f`, `[`, `]`, **Snap to Frames** for one or several lines and dragged waveform handles are one `⌘Z` step each, also after **Frame & Subtitle** closes. Locked times stay and say so. No key beeps or takes a letter from a text box.
- [snap] `stt-frames` in Light and Dark at 880×560 and 1160×760. `stt-scroll` keeps the 95th percentile of a frame in Classic and Compact below 8.33 ms in **Frames**.
Status: done

### S-112 Marks of a line as symbols outside of Detailed
As a reviewer, I see at a glance that a line is a sign, sung, at the top, locked or verified, without long words taking the room of its text.
Checkpoint: `18p`
Screens: stt-compare
Depends: S-097, S-100, S-109
Acceptance:
- [unit] `STTCompareMarksTests`: every symbol exists on this macOS, all pills are equally wide, and a tag keeps its size when it goes on or off.
- [unit] `STTCompareMarksTests`: in Compact, Gallery, Classic and **Frame & Subtitle** every symbol has its help under the pointer and for VoiceOver. No badge reads “Top (\an8)”. **Detailed** keeps its words.
- [unit] `STTCompareMarksTests`: all of a row in Classic still selects and drags its line, also on top of a symbol.
- [snap] `stt-stage`, `stt-editing` and `stt-classic` in Light and Dark at 880×560 and 1160×760.
Status: done

### S-113 Sub Review with one row of controls
As a reviewer, I see one short row above the lines, and I tell the opening, the ending and karaoke apart by their color.
Checkpoint: `18q`
Screens: stt-compare, presets-glossary
Depends: S-097, S-109, S-112
Acceptance:
- [unit] `SubReviewHeaderTests`: the `⌘4` tab is **Sub Review** (STT Compare until `18q`) and keeps its place, its key and its saved view. Every mode is a symbol with its own help. **Display** switches the three transcripts, sorts moved lines and restores dismissed warnings. **Add Song** is one button.
- [unit] `STTCompareFramesTests`: the picker, **Time | Frames**, **Display**, **Fix Formatting** and **Clear All** share one row at 880×560 and 1160×760, also after a fix.
- [unit] `DarkPaletteTests`: OP is indigo, ED pink and Karaoke teal, readable in Light and Dark and unlike blue, green, amber and red.
- [snap] `stt-classic` and `theme-lyrics` in Light and Dark at 880×560 and 1160×760.
Status: done

### S-114 Worker that keeps its streams, resumes a stage and says what failed
As a reviewer, a long extraction survives a dropped connection, and a failed one tells me why.
Checkpoint: `19a-1`
Screens: capture-queue
Depends: S-064, S-106
Acceptance:
- [unit] `test_worker_reliability.py`: provider requests go through `httpx2`, a failed stream keeps its HTTP status and closes cleanly, and no key reaches a log.
- [unit] `test_worker_reliability.py`: a stopped job goes on with the stage it was in, and a damaged record of one stage never throws away the others. A stale heartbeat gives no wrong time left.
- [unit] `test_worker_reliability.py`: Gemini Helium gets the request that its two backends expect.
Status: done

### S-115 Sub Compare without leftover lines, growing Reference Lyrics & Gemini Helium
As the user, I can delete every line of a comparison, read whole lyrics at once and pick the current Gemini model.
Checkpoint: `19e-1`
Screens: sub-compare, presets-glossary, settings
Depends: S-045, S-110
Acceptance:
- [unit] `SubCompareEmptyComparisonTests`: the leftover **Original line** can be deleted, stays away after a restart or an import, and `⌘Z` restores it. A locked line says why it stays, and an empty comparison writes no file.
- [unit] `SeasonThemeLyricsTests`: any mix of TV-size and full-size sheets corrects the same lines, and equal line numbers alone never link two sheets.
- [unit] `PresetSavingTests`: Reference Lyrics are as tall as their text, without a scroll view of their own.
- [unit] `GeminiModelCatalogTests`: saved settings with Gemini 4 Hydrogen open with Gemini Helium in every stage, with its prices and limits, and it is listed once.
Status: done

### S-116 Flagged Review that goes on by itself & Show Noise
As a reviewer, I decide one line after another without picking the next one, and a channel logo is noise only once per show.
Checkpoint: `19e-2`
Screens: flagged-review, presets-glossary
Depends: S-020, S-097
Acceptance:
- [unit] `FlaggedReviewFlowTests`: every decision goes on to the next line of the filtered list, or at its end to the last one. `⌘Z` selects the line again. A locked line is neither deleted nor marked.
- [unit] `FlaggedReviewFlowTests`: **Sign** tags a line in place, in one `⌘Z` step.
- [unit] `FlaggedReviewFlowTests`, `ShowNoiseRulesTests`: noise in one episode hides the same text in the next ones of its Show Preset, also with other case, width or punctuation. **Undo** restores the cue and removes the rule. Rules can be edited and deleted, and travel with copies, bundles and archives.
Status: done

### S-117 App log, error banners that name the cause & the ? sheet
As the user, I see what went wrong and can copy it, and `?` shows every shortcut.
Checkpoint: `19f-1`
Screens: main, settings
Depends: S-064, S-114
Acceptance:
- [unit] `DiagnosticsTests`: `app.log` rotates and keeps five old files. No key, address or home folder reaches the log, a banner or the report.
- [unit] `DiagnosticsTests`: a red banner names the provider, the status and the reason, also when the worker ends early or sends an old or damaged error. **Copy Details** has the stage, the model and the status.
- [unit] `ShortcutCheatSheetTests`: `?` opens and closes the list, but never while text is edited or another sheet is open. A banner with its buttons fits a narrow page.
Status: done

### S-118 Live video at the exact line, zoom and pan, typing in Classic & smoother scrolling
As a reviewer, I see the real video at the first frame of each line, look closer with the trackpad, and correct text right in the list of Classic.
Checkpoint: `19c`
Screens: stt-compare
Depends: S-107, S-109, S-112, S-113
Acceptance:
- [unit] `STTGalleryVideoTests`: in Classic, Gallery and **Frame & Subtitle** the player shows live video only. Until it waits at the exact start of a line, the picture is dark, without a still or a frame of the line before. The filmstrip keeps its stills, and **Media Offline** stays.
- [unit] `STTGalleryVideoTests`: frame steps are silent in Sub Review. Theater QC keeps its burst of sound.
- [unit] `STTGalleryVideoTests`: pinching or scrolling zooms from 1× to 8× around the pointer, and dragging moves the picture, never past its edge. The live subtitle and karaoke move with it. **Reset** shows only while zoomed or moved, and another line resets both.
- [unit] `ClassicWorkspaceLayoutSolverTests`: the video pane has the shape of the video, so 16:9 and 4:3 leave no bars at any window size, and the transport stays below the picture.
- [unit] `ClassicInlineEditTests`: `Return` or a double-click edits the text in its row, in step with the editor above, as one `⌘Z` step. `Return` keeps it, `Esc` puts it back, and `⌥Return` adds a line break. Locked text never opens. A letter takes less than 40 ms with 400 lines in a debug build.
- [unit] `ClassicInlineEditTests`: a text that is cut off shows all of it under the pointer.
- [unit] `DarkPaletteTests`: Sign is magenta and OP indigo, at least 35° of hue apart and readable in Light, Dark and Increase Contrast.
- [unit] `EpisodeLinesTests`: a letter reads no line again, and lines that come, go or come back with `⌘Z` show right away.
- [unit] `STTCompareScrollTests`: a step of a row draws only its own part, and a row keeps its size until it is ready.
- [snap] `stt-scroll` in a release build: the 95th percentile of a frame stays below 8.33 ms while scrolling in Detailed, Compact and Classic, and in a hard flick in Detailed (7.9 ms, before 14.0). Still just above it: a hard flick in Compact with 8.6 to 8.8 ms (before 10.5), one back up in Classic with 8.6 ms, and a letter in a row of Classic with 10 ms (before 115).
Status: done

### S-119 Spectrogram, timing tools, karaoke styles & Auto-Time Syllables
As a timer and typesetter, I see the voice in the sound, put lines on scene cuts, and give songs their syllables and look without leaving Sub Review.
Checkpoint: `19d`
Screens: stt-compare, karaoke
Depends: S-054, S-057, S-118
Acceptance:
- [unit] `SpectrogramTileTests`: a tone is in the bin of its frequency, louder is always brighter, and the same part of the timeline is read once. The tiles that were not used for the longest time go first.
- [unit] `SubReviewSpectrogramTests`: **Show Spectrogram** (`⌥⌘G`, a new shortcut) shows it below the waveform in every view, with the scene cuts. Every button of the editor stays in sight in the smallest window, and without it every pane of Classic is where it was.
- [unit] `CueTimingToolsTests`: only cuts from 0.30 on count. A line never moves over its neighbors, gets too short, or moves again when it is on its cut. A shift by frames counts the real frames of a video whose frame rate changes.
- [unit] `SubReviewToolsTests`: snap, split, shift and every syllable tool is one `⌘Z` step. Lines with locked timing stay and are counted in the note.
- [unit] `KaraokeStylingTests`: `\k`, `\kf` and `\ko` fill the line to the last hundredth, styles have their four colors, and a glow is a blurred layer below the line, without drawings, clips or movement. Without karaoke that belongs to the text, the `.ass` file is the same to the last byte.
- [unit] `SubReviewToolsTests`: the live subtitle over the video shows the syllables when they are sung. The syllables stay with the sound when only the start of a line moves. Undo, checkpoints and archives keep them.
- [unit] `WorkerProtocolV130Tests`: `align_karaoke_syllables` is one typed line of the protocol, without credentials. A worker that doesn't know it yet says so in a banner, and no line changes.
- [unit] `SubReviewToolsTests`: **Auto-Time Syllables** adds the tags of every open line in one `⌘Z` step in Sub Review and on the Karaoke page (with a stand-in for the worker, its real models come with `19a-2`). A line that was edited meanwhile stays as it is, and **Stop** changes nothing.
Status: done

### S-120 Karaoke animation library
As a typesetter, I pick or mix how lines and syllables of a song move, see it on the video as the export will show it, and keep my own combinations.
Checkpoint: `19d-2`
Screens: stt-compare, karaoke
Depends: S-057, S-119
Acceptance:
- [unit] `KaraokeAnimationTests`: effects of the whole line fit into one event with the usual `\k`, `\kf` or `\ko`. A beat gives each syllable `\an5` events before, while and after it is sung. They meet at whole hundredths of a second without a gap or an overlap, and the syllable that is sung is one layer higher.
- [unit] `KaraokeAnimationTests`: spaces around a syllable keep their widths, the curtain leaves room for outline, glow, scale and movement, and one event never moves twice. No `\p` and no Lua.
- [unit] `KaraokeAnimationTests`: karaoke from before decodes without an animation, and a line without one is stored and exported to the same byte. Lines, checkpoints, archives and `.zgmfx` bundles keep it, and effects that a version does not know are left out.
- [unit] `KaraokeAnimationRenderTests`: in the pictures of libass, syllables that are drawn alone are where the whole line has them, also in Japanese and bold. Every effect shows, no frame between two events is empty, and an open curtain cuts nothing off.
- [unit] `KaraokeAnimationAppTests`: a preset, a menu item and **Apply** are one `⌘Z` step each, and so is the whole drag of a slider on the Karaoke page. Lines with locked text stay. Saved combinations are there after a restart.
- [unit] `KaraokeAnimationAppTests`: the sheet tries effects on the live video in Classic, Gallery and **Frame & Subtitle**, redraws the line after each change (it never starts the video since `S-167`), fits the smallest window and changes no line before **Apply**. The page gets its video and line back.
- [unit] `KaraokeAnimationAppTests`: the Karaoke page shows its script on the video as the export has it, follows every change, and hides it while **Subtitle on Video** is off.
Status: done

### S-121 Imported karaoke, sandboxed templates and `\p` effects
As a typesetter, I correct the lyrics of a song that came with Aegisub templates, get its effects again without Aegisub, and give new songs sparkles, petals and stars.
Checkpoint: `19d-3a`
Screens: none (engines only, their pages are `S-122`)
Depends: S-057, S-119, S-120
Acceptance:
- [unit] `CLua51SandboxTests`: files, processes, debug access, loaders and bytecode don't exist. Endless loops end at the time limit, also behind `pcall`, in the handler of an `xpcall`, in coroutines and in C. Memory, steps and lines have limits, a cancelled task stops its template, and every run starts from nothing.
- [unit] `KaraokeTemplaterTests`: `code` and `template` lines of Aegisub with `once`, `line`, `pre-line`, `syl`, `char`, `furi`, `all`, `noblank`, `notext`, `fx`, `fxgroup`, `loop`, `maxloop` and `retime`, `$` variables and `!expressions!` work as in the scripts of Aegisub. A mistake names its template.
- [unit] `KaraokeTextExtentsTests`: attached fonts are used without being installed. `LayoutRes`, `ScaleX`, `ScaleY`, `Spacing` and `Bold` count, and fonts that are missing are listed.
- [unit] `KaraokeSourceLineTests`: empty syllables before and after the words, `\k`, `\kf`, `\ko`, other tags and furigana with `|` come back to the same byte. New words keep the length of the line and the times of the words that stay.
- [unit] `ImportedKaraokeCollapseTests`, `ImportedKaraokeReapplyTests`: a script turns into one block for each song, with its lyric lines to edit and every template and `fx` line as it came. Re-Apply replaces the `fx` lines of its block only, and unchanged lyrics give the same rows.
- [unit] `BakedKaraokeTests`: a song with `fx` lines only can be shifted, its layers muted or deleted, and its lyrics read back as timed lines on request.
- [unit] `ImportedKaraokeColorTests`: the colors of the templates are listed and replaced without changing anything else in them.
- [unit] `KaraokeTemplatePresetTests`: **Sparkle Trail**, **Hearts and Petals**, **Starburst Pop** and **Character Spin-In** work on new karaoke lines in two colors of choice.
- [unit] `ImportedKaraokeExportTests`: songs go after the dialogue, and no lyric is there twice. Archives, `.zgmfx` bundles and checkpoints keep the blocks, and older ones still open. Without a block the `.ass` file is the same to the last byte.
Status: done

### S-122 Song Blocks, syllable dividers and the Karaoke Pipeline
As a typesetter, I correct a song with its effects as one block, drag its syllables on the waveform, and choose which steps prepare the sound of songs.
Checkpoint: `19d-3b`
Screens: karaoke, stt-compare, settings-engines
Depends: S-119, S-120, S-121
Acceptance:
- [unit] `KaraokeSongFlowTests`: **Make Song Block** turns timed lines into a song with a built-in template. The lines stay in Sub Review, and the export has the song in their place. **Import Karaoke .ass…** adds the songs of a script. Neither shows `fx` rows in a list.
- [unit] `KaraokeSongFlowTests`: a lyric, a color, a shift, a layer, **Re-Apply Template** and **Reconstruct Editable Lyrics** are one `⌘Z` step each. Re-Apply changes only the `fx` rows of its song, and lines with locked text or timing in Sub Review stay locked in the song.
- [unit] `KaraokeSongFlowTests`: a song is saved with its episode. **Carry to Other Episodes…** puts it where the same lyrics are, plus an offset, in one `⌘Z` step. A song that changed while its template ran keeps the change.
- [unit] `KaraokeSyllableEditingTests`, `SyllableDividerTests`: a divider stays between its neighbors, and a drag changes the line once, when it ends. **Split Syllable** and **Merge with Next** or **Previous** keep the length of the line. Locked timing can be played but not changed.
- [unit] `KaraokePipelineConfigurationTests`, `WorkerProtocolV130Tests`: every step of the Karaoke Pipeline can be off, and then its field is not in the request. Requests of `19d` still decode.
- [unit] `SubReviewToolsTests`: the worker hears about the steps that are on (with a stand-in, the real models come with `19a-2`).
- [unit] `KaraokePipelineSettingsTests`: each setting is one `⌘Z` step and is there after a restart. The strips show the dry vocals of the chosen models, and the full mix while there are none.
- [unit] `KaraokeTemplateRenderTests`: libass draws all four templates with text and shapes in every sampled frame, and finds each of their events.
- [unit] `KaraokeStudioPageTests`: the badge in Sub Review, the card on the Karaoke page, the templates in **Karaoke Animation** and the settings are on screen and work through accessibility.
Status: done

### S-123 Karaoke effects library with four slots and 36 presets
As a typesetter, I pick a look for a song from a gallery that moves under the pointer, change its parts and colors without code, and see it on the video at once.
Checkpoint: `19g`
Screens: karaoke, stt-compare
Depends: S-120, S-121, S-122
Acceptance:
- [unit] `KaraokeEffectSlotTests`: 12 entrances and exits, 6 fills, 13 beats, and 12 own (CC0) `\p1` shapes on 7 paths. Every one makes events that a player can read, also for a line that is too short. Animations of `19d-2` read and write as before.
- [unit] `KaraokeEffectSlotTests`: a syllable has at most 12 shapes and a line 400, however long it is. The same line always gets the same ones, inside of its times, and they are as large in 720p as in 4K.
- [unit] `KaraokeGalleryTests`: 36 presets in 8 categories, all different, are valid `.ass` at any size and length. The badge (**Light**, **Medium**, **Heavy FX**) follows the number of events. Without karaoke the `.ass` file is the same to the last byte.
- [unit] `KaraokeGalleryRenderTests`: libass draws 12 pictures for each preset. They move, and the line is on the one that shows at rest.
- [unit] `KaraokePreviewCacheTests`: two presets are drawn at a time at most, and one that nobody waits for is not drawn. The pictures lie in `Cache/karaoke_previews/`, out of backups and `Projects/`, and **Clear All Job Cache** takes them away.
- [unit] `KaraokeLibraryUITests`: filter pills, search, all slots, colors and **Apply** work through accessibility, in the sheet and on the Karaoke page. **Apply** is one `⌘Z` step, and lines with locked text keep their look.
- [unit] `KaraokeLibraryUITests`: every choice shows on one preview: the video of the line, which keeps still since `S-167`, or a looping dark backdrop when there is none.
- [unit] `KaraokeCheckpointTests`: a checkpoint keeps the Song Blocks, names what changed, and brings them back with the cues in one `⌘Z` step. One from before leaves them alone, and a locked line keeps its song.
- [unit] `ImportedKaraokeBlockTests`: the stars of **Sparkle Trail** are 12 px or more in 720p.
Status: done

### S-124 Karaoke effects with five slots and 129 presets
As a typesetter, I give a song gradients, glowing outlines, letters that fall off the line and shapes behind its syllables without writing a script, and no line ever gets too heavy for a player.
Checkpoint: `19h`
Screens: karaoke, stt-compare
Depends: S-120, S-123
Acceptance:
- [unit] `KaraokeGradientTests`: two to five colors go down the letters in 8 or 12 bands, along the line, along each syllable, or from letter to letter. They color the letters, the outline or both, and 12 palettes start them.
- [unit] `KaraokeNewLineEffectTests`, `KaraokeSungEffectTests`: 26 entrances and exits, 16 fills, 24 beats, 7 **Pop & Return** and 5 **Glow Outline** kinds write tags that a player can read, also for a line that is too short.
- [unit] `KaraokeSungEffectTests`: **Pop-Off & Fall** takes letters, two or three letters or whole syllables off the line in six ways. With **Copy Leaves** the line stays below, and with **Letters Leave** nothing stays.
- [unit] `KaraokeBackdropTests`: 12 kinds of backdrops in 23 shapes lie on layer 0 behind the middle of their syllable, below all text.
- [unit] `KaraokeEffectSlotTests`: 18 own (CC0) `\p1` shapes fly on 11 paths, with the limits of `S-123`.
- [unit] `KaraokeEventBudgetTests`: a line has at most 600 events over all slots, whatever is stacked. It goes without bands first (8 become 4), then without shapes, and its text always stays. More than 80 events are **Heavy FX**.
- [unit] `KaraokeFiveSlotStorageTests`: animations of `19d-2` and `19g` read as before, and one without the new slots is written as before. Colors, sizes and counts out of range are put right.
- [unit] `KaraokeGalleryTests`: 129 presets in 10 categories, all different, show every new effect and are valid `.ass` at any size. Without karaoke the `.ass` file is the same to the last byte.
- [unit] `KaraokeGalleryRenderTests`, `KaraokeAnimationRenderTests`: libass draws every preset and every effect, and they move.
- [unit] `KaraokeFiveSlotAppTests`: opening the page draws no picture, and the library draws only those of the cards in view. Every slot, its sliders and the gradient editor work through accessibility, each change is one `⌘Z` step, and **Apply** leaves lines with locked text alone.
Status: done

### S-125 Whole-line karaoke choreography, categories with favorites, and timing tools
As a typesetter, I let whole lines of a song come in one way and leave another, find an effect by its category, and split, merge, import and convert karaoke lines without losing a hundredth of a second.
Checkpoint: `19i`
Screens: karaoke, stt-compare
Depends: S-121, S-122, S-124
Acceptance:
- [unit] `KaraokeChoreographyTests`: 38 effects bring a line in and take it out, each side with its own effect, direction, time, curve and strength, as a whole line, by words, syllables or letters, in five orders. The same line always gets the same events, and never more than 600.
- [unit] `KaraokeChoreographyTests`: lead-in and lead-out shrink to the gap, so lines on one row never overlap. On two rows a line comes in while the last one is still sung. Lines can take turns with their sides, counted from the start of the song.
- [unit] `KaraokeCompanionTests`: a translation without `\k` can take the same ways or softer ones, and stays clear of the sung line. Off, it is written as before.
- [unit] `KaraokeChoreographyTests`: small `\p1` particles are centered on their syllable. Animations of `19d-2`, `19g` and `19h` open and are saved as before.
- [unit] `KaraokeSongChoreographyTests`, `KaraokeSongStagingTests`: a Song Block has one choreography, and one more for its chorus lines. It goes along to other episodes. The template rows wait, and come back without it.
- [unit] `KaraokeSplitMergeTests`, `KaraokeLeadInTests`, `KaraokeResyncTests`, `KaraokeLRCTests`, `KaraokeTimingToolTests`: split and merge keep every `\k`, `\kf` and `\ko`. Lead-ins fit into the gap. **Convert Frame Rate** scales lines, syllables and `\t` together without drift. LRC and enhanced LRC come back as they were written. Each is one `⌘Z` step and skips locked lines.
- [unit] `KaraokeGalleryTests`: 152 presets in 12 categories, with **Whole-Line Choreography & Dual-Row** and **Asymmetric Cinema**, are all different and valid `.ass` at any size.
- [unit] `KaraokeCategoryTests`, `KaraokeBrowserTests`, `KaraokeChoreographyUITests`: every part under **Customize** has categories that open, close and are searched. **Favorites** and **Recently Used** are filters and the first shelves of the Library, and no card moves under the pointer.
Status: done

### S-126 Vocalists in one song, Kanji Timer, icons from SVG, placing on the video and presets as `.gatx`
As a typesetter, I give every singer of an opening a look of their own, put kanji with their readings on the timed syllables, draw with my own icons, move the song on the video, and share my presets as files.
Checkpoint: `19j`
Screens: karaoke, stt-compare
Depends: S-121, S-124, S-125
Acceptance:
- [unit] `KaraokeVocalistStylingTests`, `KaraokeVocalistFlowTests`: a Song Block has up to 12 vocalists from the Character Sheet or as slots, each with a font, colors, a gradient, effects or a Lua template. They sing whole lines, syllables of a line, or together in the colors of all or in the style of the chorus. Nothing is drawn before the user asks. Each choice is one `⌘Z` step and skips locked lines, and without vocalists the song is what it was.
- [unit] `KaraokeVocalistStylingTests`: with **Rows for Duets** overlapping lines get rows of their own, and lead-ins and lead-outs never run into another line of the row. **Signs** put `♦ ♥ ♠ ♣ ●` in front of each part. The contrast check works without color, on black, gray and white or on the picture behind the lyrics. Other episodes get the vocalists with the lines.
- [unit] `KaraokeKanjiTimerTests`, `KaraokeVocalistPageTests`: `←`, `→` and `Return` link syllables to kanji, with suggestions from the kana between them. The line has `{\k5}明日|あ{\k10}#|し`, `!` and `<`, each style gets its `-furigana` style once, and readings never cover each other.
- [unit] `CompositeVectorIconTests`, `KaraokeVocalistRenderTests`: an SVG file becomes at most 12 colored `\p1` layers with 400 vertices around the middle, for the bouncing ball, particles and shapes behind syllables. libass draws all of its colors.
- [unit] `KaraokeKanjiAndPlaceTests`, `KaraokeVocalistPageTests`: the frame on the video is around the lyrics. A song moves with everything in it in one `⌘Z` step, another **Row Space** draws it again, and one line with locked text keeps it in its place.
- [unit] `KaraokeGATXCodecTests`, `KaraokePresetSharingTests`: presets can be made, changed, copied, deleted and put into packs, one `⌘Z` step each, in a file beside `Projects/`. `.gatx` files, also `.GATX`, come back whole. Values above the limits are clamped and named, and Lua stays in the sandbox.
- [unit] `KaraokePresetSharingTests`, `TranslatorNotesSpreadsheetAndArchiveTests`: project archives are `.stts` files, from export to restore and `mls-cli verify-archive`. No other extension is read, and no code or guide names the one of before.
Status: done

### S-127 Tap timing, beats, notes and effects that follow the sound
As a typesetter, I time a song by holding Space while it plays at half speed, check it against the beat and the notes of the voice, and let effects get stronger where the singer does, without a line of code.
Checkpoint: `19k`
Screens: Karaoke, Sub Review (**Karaoke Animation**)
Depends: S-121, S-124, S-126
Acceptance:
- [unit] `KaraokeTapRecorderTests`, `KaraokeTimingSessionTests`: holding Space stamps the start and end of each syllable in hundredths of a second, and a short tap lasts until the next one. Nothing changes before the take ends, and all of it is one `⌘Z` step. Esc leaves the line alone, Delete takes one tap back, and locked timing refuses a take, also in a Song Block.
- [unit] `KaraokeTimingKeyTests`, `KaraokeTimingStripTests`: 0.5×, 0.75× and 1× keep the pitch. `S` plays the syllable, `R` the line, `Q` and `W` 300 ms before and after the divider, `Z` and `X` choose one, `←` and `→` move it by 10 ms and with Shift by 50 ms, `A` and `F` scroll, `G` or `Return` keeps it and goes on. Text boxes keep their keys.
- [unit] `KaraokeBeatGridTests`, `KaraokeSoundAppTests`: the tempo of click tracks from 90 to 174 BPM and their first beat are found, noise has none, and three taps or more make a grid too. Beats can be moved, halved, doubled and divided, are saved with the song and never draw anything in the export.
- [unit] `KaraokePitchTests`: steady notes from 82 to 880 Hz are found within a quarter of a semitone, a melisma is followed from note to note, and noise and silence have none. All of it runs off the main thread, can be canceled and is kept for the next time.
- [unit] `KaraokeAudioReactiveTests`, `KaraokeSoundEnvelopeTests`: glows, jumps, particles and backdrops follow the loudness of the voice or the hits of the music, between a floor and a ceiling, and the same line always gets the same events, 600 at most. The line keeps its sound, so an export needs no audio. Without a sound it follows an example curve. Animations, lines, presets and projects of before read and write byte for byte as they did.
- [unit] `ASSNumberFormatTests`: `ASSNumber.format` writes the same bytes as before without `String(format:)`, also next to a half.
Status: done

### S-129 Anime genres, icons from pictures and a guide that presses syllables down
As a typesetter, I pick a look that fits the genre of my show from more than 200 presets, turn a picture of my own into an icon for it, and let a guide bounce on the syllables, and mpv and IINA draw all of it.
Checkpoint: `19l`
Screens: Karaoke, Sub Review (**Karaoke Animation**), **Import Custom Icon**
Depends: S-120, S-124, S-125, S-126
Acceptance:
- [unit] `KaraokeImageImporterTests`: a PNG, WebP or JPEG becomes an icon of 2 to 12 colors without any dependency. **Smooth Shapes** follows the edges with curves and keeps corners sharp, **Pixel Sprite** keeps every pixel of art up to 48 × 48 a whole square, also when the file is larger. No picture and no slider gets over 12 layers or 400 points, the background of an opaque picture goes away as far as the slider says, and a file that can't be used says why.
- [unit] `KaraokeIconImportTests`, `KaraokeIconStoreTests`: the sheet shows the picture beside what libass draws of its icon, with the badge Light, Medium or Heavy, and fits the smallest window. Icons are kept in `karaoke_presets/icons.json`, never in `Cache/`, and go on a guide, on particles, behind syllables and into `.gatx` files. Adding, using and deleting are `⌘Z` steps.
- [unit] `KaraokeBuiltInIconTests`: 23 icons and 11 frames and bursts, all drawn for the app (CC0), stand in the middle of their box within the limits.
- [unit] `KaraokeBouncingGuideTests`, `KaraokeAnimeGenreRenderTests`: the guide flies along a curve with all layers of its icon, and can squash, spin, flash and wobble. With **Push Syllables Down** a syllable goes down as the guide lands and is back before the next one. Without these options every guide writes the same bytes as before.
- [unit] `KaraokeAnimeGenreTests`: 78 presets in ten genres bring the app to 230. No name of a preset or an icon belongs to a franchise.
- [unit] `KaraokeAnimeGenreTests`, `KaraokeAnimeGenreRenderTests`: every new preset keeps the rules of mpv and IINA: no vector `\clip` in `\t`, `\blur` of 10 at most, `\an` and a place on every `\p1`, all five header lines, 600 events at most. libass draws each of them, and `inspectASS` sees its shapes.
Status: done

### S-130 Signature karaoke effects, line-to-line handoffs, paired tracks and gradients that move
As a typesetter, I give a song the ghosts, 3D turns, mist and emblems of hand-made karaoke, let one line knock the next one off the screen or cut it into pieces, and let its colors flow and stay on the letters, without a script, and mpv and IINA draw all of it.
Checkpoint: `19n`
Screens: Karaoke, Sub Review (**Karaoke Animation**), Song Blocks
Depends: S-124, S-125, S-127, S-129
Acceptance:
- [unit] `KaraokeSignatureFXTests`, `KaraokeSignatureRenderTests`: 22 signature effects in four groups, each with its own sliders, choices and colors, can be combined with each other and with every slot. **Camera Beat** can follow the sound, **Ghost Launch** flies in seven ways, **Turn to Mist** has six kinds and **Banner & Crest** takes any icon. The bouncing guide is the one of `S-129`. The same line always gets the same events, 600 at most, whatever is stacked.
- [unit] `KaraokeLineTransitionTests`, `KaraokeSignatureRenderTests`: a line is knocked off its place in 8 directions and 5 ways and never before it is touched, or cut into 2 to 4 bands that drift apart, each with one plain rectangle for a `\clip`. Two lines hand over only when both have a handoff, share a row and are close enough. Any other line does what it does alone, with one of 7 ways in and out.
- [unit] `KaraokeChoreographyTests`: lines on one row never overlap, except for the time of a handoff.
- [unit] `KaraokeLineTransitionTests`: Romaji and Japanese that are sung together can swap their colors and drift to different sides, on the Karaoke page, in a Song Block and in an export. One track alone stands still, and readings above kanji keep clear.
- [unit] `KaraokeGradientMotionTests`: colors go down, along the line, along each syllable, from letter to letter, from corner to corner or in a wave, each way around, on the letters, their outline, both, or the letters that come next. They can flow. The bands move with letters that move, and letters that turn have one color, so no edge cuts them.
- [unit] `KaraokeGradientMotionTests`: no event of a built-in preset is pushed aside by another one. Gradients from top to bottom that stand still have a place of their own now. Before, libass put their bands next to each other.
- [unit] `KaraokeSignatureFXTests`, `KaraokeSignatureRenderTests`, `KaraokeGalleryTests`: 63 presets in five categories bring the app to 293, with names of their own. Each keeps the rules of mpv and IINA in 720p, 1080p and 4K, and libass draws it. Animations of before read and write as they did, and a line without one is the same to the last byte.
- [unit] `KaraokeSignatureAppTests`: **Signature Kinetics**, **Line Entry, Exit & Handoff**, **Paired Track Counter-FX**, **Flip Direction**, **Flowing Colors** and **Follow Movement** work through accessibility, one `⌘Z` step each, and are found by the search. Lines with locked text keep their look, and a Song Block shows the paired tracks only when two of its lines are sung together.
Status: done

### S-131 MLX vocal separation, de-reverb, forced alignment, 30s shootout and Stage 3 `[Sxx]` injection
As a typesetter, the local Python worker isolates and de-reverbs vocals in pure MLX with single-model unified-memory discipline, aligns Japanese and multilingual karaoke syllables with `mms-300m` and `Qwen3-ForcedAligner`, benchmarks vocal separators over a 30-second window, and carries MOSS `[Sxx]` speaker tags cleanly through Stage 3 without adding any Python dependencies.
Checkpoint: `19o`
Screens: none (Python worker only)
Depends: S-122, S-128
Acceptance:
- [unit] `test_bs_roformer.py`: compact pure-MLX `BSRoFormer` matches the exact 675-key `F32` schema of all four `mobiusNT/` repos (`dim=256` and `dim=512`), parses `!!python/tuple` safely with a `yaml.SafeLoader` subclass (rejecting unsafe tags), reads `model.stft_hop_length` (`512` vs `441`, never `audio.hop_length`), passes STFT/iSTFT round-trip parity for both hops, and runs 44.1 kHz stereo Hann-windowed OLA with per-chunk `reclaim_mlx_memory()`.
- [unit] `test_v130_mlx_audio_pipeline.py`: `MelRoFormer` loads via `MelRoFormer.from_pretrained(...)` with 44.1 kHz stereo Hann OLA (`352800`/`2`) and per-chunk memory reclaim; two-stage vocal separation → `dereverb-bs-roformer-mlx` enforces `release_accelerator_memory()` between Phases A/B/C, caches under `Cache/<id>/stage15/vocal_isolated/<model>.wav`, and reuses pre-cached Swift Core ML `SubRoformer.wav` without re-separating.
- [unit] `test_v130_mlx_audio_pipeline.py`: `mms-300m` loads MLX-layout safetensors (`format == "mlx"`) via `MMSModel` + `load_weights(..., strict=True)` without `sanitize()`, aligns using CTC blank `29` (`[PAD]`, never `0`) at 20 ms (`320`-sample) stride, applies NextFire `normalize_mms_romaji` macron/apostrophe folding internally without mutating returned `payload.syllables`, auto-splits Japanese kana/kanji morae via `hepburn.py`, defaults to raw mix, and evaluates `compareRawAndDry` in a single aligner load.
- [unit] `test_v130_mlx_audio_pipeline.py`: `Qwen3-ForcedAligner` builds `<timestamp><timestamp>` sequences directly from `payload.syllables` (bypassing `encode_timestamp` / `nagisa` / `soynlp`), wraps tokenizer loading in `without_repository_code()`, repairs monotonicity, and extracts softmax boundary confidence.
- [unit] `test_v130_mlx_audio_pipeline.py`: `vocal_isolation_shootout` runs selected separators sequentially over the same 30 s window with `release_accelerator_memory()` between models and returns cached clip paths, elapsed seconds, peak RSS/Metal telemetry, and dry/residual RMS/SNR metrics; Stage 2, 2.5, 3.5, AI Draft, Translate, Polish, and Conflict Judge inject canonical MOSS `[Sxx]` speaker tags and preserve `speakerLabel` without breaking existing schemas (`worker/uv.lock` untouched).
Status: done

### S-132: Swift App & Kit v1.3.0 Wiring, Native Core ML SubRoformer, Capture Stepper/ETA/Resume & Shootout UI (`19p`)
As a subtitler running the v1.3.0 karaoke and extraction workflows on Apple Silicon, I want native Core ML `SubRoformer` vocal separation with zero Python dependencies, full Swift-to-worker wiring for `19o`'s MLX commands and `[Sxx]` speaker metadata, an upgraded Capture & Queue `1 → 3.5` stepper with EWMA ETA, pause-after-stage, and orphan cleanup/resume, Dependencies cards for all 8 v1.3.0 audio models, a 30-second Vocal Separation Shootout UI with instant A/B audition, and an accurate 3-state Engine Shootout verdict.
Acceptance:
- [unit] `V130PipelineAndSubRoformerTests`: `WorkerProtocol+V130` round-trips `align_karaoke_syllables` (extended fields `selectedSource`, `rawConfidence`, `dryConfidence`, `dryStemPath`, `compareRawAndDry`, two-stage de-reverb) and `vocal_isolation_shootout` (`vocalIsolationShootoutResult`) verbatim with zero credentials; `MOSSSpeakerTagFormatter`, Stage 2 `WorkerSTTSegmentInput`, Stage 3.5 QA, Translate, and Conflict Judge preserve canonical `[Sxx]` speaker metadata.
- [unit] `V130PipelineAndSubRoformerTests`: `SubRoformerEngine` parses `dsp.safetensors` (`f_center [128]`, `up [12000]`, `w [128, 48000]`), runs 48 kHz 2-second (`96,000`-sample, 4× OLA) subband analysis + 32-pt STFT (`[1, 128, 201, 128]`) → `MLComputeUnits.cpuAndGPU` / injectable `SubRoformerMaskInferencing` → stem `0` (vocals only) iSTFT/synthesis, and writes atomically to `Cache/<id>/stage15/vocal_isolated/SubRoformer.wav` without mutating source media.
- [unit] `V130PipelineAndSubRoformerTests` & `V130AppWiringTests`: `CapturePipelineStepperModel` (`1 → 3.5`), `EWMAETAEstimator` (warmup + spike damping), `CaptureQueuePipelineController` (`Pause After Stage`, clean resume), and `StageCacheOrphanScanner` (partial temps, stale completed checkpoints, abandoned scratch, orphaned job folders under `Cache/`, preserving valid caches and `Projects/`) work cleanly.
- [unit] `V130PipelineAndSubRoformerTests` & `V130AppWiringTests`: `LocalModelSpec.vocalAndAlignmentCatalog` exposes all 8 v1.3.0 vocal/alignment models (with license/runtime badges, MUSDB18-HQ non-commercial dataset notice on `archimickey/SubRoformer`, and `allow_patterns` Core ML package download), `VocalSeparationShootoutSheetView` / `VocalShootoutController` benchmark Core ML + MLX models with instant A/B audition, `EngineShootoutEngine` + `EngineShootoutSheetView` surface 3-state verdicts (`clearWinner`, `tie`, `inconclusive` / partial), and `ASSExporter` stays byte-identical.
Status: done

### S-133 Guides that touch the letters, shapes that take turns, and 31 more guides with colors for their parts
As a typesetter, I want the bouncing guide to land on what is really drawn of each letter, the shapes of an effect to differ from syllable to syllable without ever changing between two exports, and more guides whose parts I can color, so a song looks made by hand in mpv and IINA.
Checkpoint: `19q`
Screens: Karaoke, Sub Review (**Karaoke Animation**), Song Blocks
Depends: S-124, S-129, S-130
Acceptance:
- [unit] `KaraokeOpticalHitboxTests`, `KaraokeOpticalGuideRenderTests`: with **Optical Hitbox** the lowest painted point of a guide, also when it is turned or flat, lands on the ink of each syllable and its outline: further down on `a`, `e` and `o` than on `h`, `d`, `K` or a kanji. libass draws no gap between them, and with a **Contact Offset** of 8 a gap of 8 pixels. A syllable of only punctuation or spaces keeps the height between its neighbors.
- [unit] `KaraokeOpticalHitboxTests`: empty edges of a transparent picture are cut off before it is traced, so its icon ends where its paint ends.
- [unit] `KaraokeEffectVariationTests`: nine families have 15 decks of three to five CC0 drawings. No two neighbors in 100 syllables get the same one, and each has its turn. The words of the line, the number of the syllable and the seed decide everything, so an export is the same to the last byte. Turns, mirrors, sizes from 85 to 118 % and the way of a burst stay in safe limits, and a note is never mirrored.
- [unit] `KaraokeEffectVariationTests`: particles, backdrops, **Drop & Collide**, **Turn to Mist**, **Drive Surge** and a slashed handoff take turns without one event more, by the rules of mpv and IINA. An icon is always drawn as it is.
- [unit] `KaraokeBounceGuideTests`, `KaraokeAnimeGenreRenderTests`: 31 guides in five themes with 3 to 12 layers, at most 400 vertices, a name for each part and no name that belongs to somebody. The 23 icons of `S-129` are what they were. The colors of parts reach every layer of a part, travel in a `.gatx` file, and go back with **Reset Colors**.
- [unit] `KaraokeGuideEditorTests`: **Optical Hitbox**, **Reset Colors** and **Shuffle Seed** are one `⌘Z` step each, and lines with locked text keep their look.
- [unit] `KaraokeBouncingGuideTests`, `KaraokeGATXCodecTests`, golden `ASSExporter` suites: what was saved before has the guide of before and the same shape on every syllable, to the last byte.
Status: done

### S-134: 25 Bounce Impacts, a Butterfly Guide That Drops from Syllable to Syllable, and 360° Rotate-Downs (`19r`)
As a karaoke typesetter, I want something to jump out of the exact point where the bouncing guide touches a letter, a luminous butterfly that really flies from syllable to syllable, and syllables or whole lines that turn once around and fall away, so a song looks made by hand in mpv and IINA.
Checkpoint: `19r`
Screens: Karaoke, Sub Review (**Karaoke Animation**), Song Blocks
Depends: S-127, S-130, S-133, S-139
Acceptance:
- [unit] `KaraokeBounceImpactTests`: 25 impacts in four groups start at the optical contact point of each landing at 720p, 1080p and 2160p, and beside a column at the right edge of the ink. No two landings in a row have the same silhouette, and an export is the same to the last byte. **Trigger** takes every syllable, held ones only, or the hits of the `KaraokeSoundEnvelope` with an example curve without sound. The four color modes and three intensities do what they say.
- [unit] `KaraokeBounceImpactTests`: together with all kinds of guide tracks, a full guide, beats and a Rotate-Down on 7, 24 and 48 syllables a line stays within 600 events and 400 shapes, by `PlayerRules`.
- [unit] `KaraokeFlutterDropTests`: the wings close to 45 % and open again on every hop while the body keeps its width. The butterfly flies in arcs, leans up to 13° into its way and lands level on the ink, with **Push Syllables Down** and guide tracks too. A swarm has two smaller ones behind it. Scattered letters come off once they were sung, tumble down to the left and leave pollen.
- [unit] `KaraokeRotateDownTests`: a sung syllable turns 360° as it falls with an acceleration of 1.8, as **Cartwheel** (either way around), **Somersault** (down to 70 %), **Spiral Drift** (sway and blur) or **After the Line**. The same four are exits of a whole line, in one piece, from the left or from its middle.
- [unit] `KaraokeImpactPresetTests`, `Milestone19rRenderTests`, `KaraokeGalleryTests`: 30 presets in **Bounce Impacts** (17), **Butterfly Flutter-Drops** (5) and **360° Rotate-Downs** (8) show every impact, which makes 349 presets in 32 categories. All pass `PlayerRules`, `inspectASS` and `rasterizeASSBitmaps`, and come back from a `.gatx` file without a change. `KaraokePreviewSample.version` is 7.
- [unit] `Milestone19rAppTests`: each change in **Bounce Impact** and **Butterfly Flutter-Drop** is one `⌘Z` step, and lines with locked text keep their look.
- [unit] `KaraokeBounceImpactTests`, golden `ASSExporter` suites: a guide without them, and everything that was saved before, is what it was to the last byte.
Status: done

### S-135: MOSS `[Sxx]` Speaker Mapping, Pre-Export & Karaoke QC Gate, SRT/VTT Dedup, SwiftData Backup & Recovery, Archive Flush, Sheet `⌘Z` & Helium Badge (`19s`)
As a subtitler finishing an episode, I want to map canonical MOSS `[S01]`, `[S02]`, … speaker tags to Character Sheet entries or custom names across cues and Song Block vocalists in one atomic `⌘Z` step while preserving raw `[Sxx]` tags, audit Karaoke & `libass` parity and strict font attachments (`allowSystemFontFallback: false`) in a unified Pre-Export QC Gate card inside Export, export clean deduplicated `.srt`/`.vtt` files while keeping `ASSExporter` byte-identical, protect my SwiftData store with rotating pre-open backups and quarantine recovery outside `Cache/`, flush all pending debounced saves before `.stts` archive export, use `⌘Z` / `⇧⌘Z` reliably inside modal editing sheets without breaking text field undo, see the **Helium** tier badge consistently alongside model tier indicators, and keep `docs/reference/` gitignored without deleting local files.
Checkpoint: `19s`
Screens: **Assign Episode Speakers**, **Export**, **Karaoke** (Song Block Vocalists), **Settings > Engines & Pipeline**, **Engine Shootout**, **Dialogue Polisher**
Acceptance:
- [unit] `Milestone19sKitTests`, `Milestone19sAppTests`: `MOSSSpeakerMappingEngine` and `AppModel.applyMOSSSpeakerMappings` link `[S01]`, `[S02]`, … to Character Sheet entries or custom speaker names, bulk-apply across unlocked cues and Song Block vocalists in one atomic `⌘Z` step, respect `CueLockFlags`, and preserve raw `[Sxx]` metadata for re-mapping.
- [unit] `Milestone19sKitTests`, `Milestone19sAppTests`: `PreExportQCEngine` + `PreExportQCRunner` detect `> 600` events/line, `\blur > 10`, animated vector `\clip(m …)` in `\t(…)`, missing font attachments via `inspectASS(allowSystemFontFallback: false)`, single-row non-handoff karaoke overlaps, empty/zero-duration cues, unresolved `[Sxx]` speaker tags (warning), and out-of-order timestamps; `PreExportQCGateCard` mounts inside `ExportSheetView` with jump/fix actions and a safe error override.
- [unit] `Milestone19sKitTests`, `SubtitleExporterTests`, `MasteringExportSuiteTests`: `SRTExporter` and `VTTExporter` merge consecutive/overlapping identical cues cleanly with monotonic timestamps while preserving gapped repeats and `ASSExporter` golden byte-parity.
- [unit] `Milestone19sKitTests`, `Milestone19sAppTests`: `SwiftDataBackupManager` rotates the last 5 valid pre-open backups (`*.store` + `-wal`/`-shm`) outside `Cache/`, quarantines unreadable stores without deleting user data, and recovers automatically via `Store.makeContainer`; `exportProjectArchive` flushes pending cue edits, Show Preset drafts, SwiftData changes, and queued `sessionFiles`/`cacheFiles` saves before archiving.
- [unit] `Milestone19sKitTests`, `Milestone19sAppTests`: `SheetUndoRouter` + `SheetUndoKeyBridge` route `⌘Z` / `⇧⌘Z` inside modal sheets without breaking focused `NSTextView` undo; `ModelTierBadges` and `HostedModelDescriptor` display the **Helium** tier badge consistently; `docs/reference/` is gitignored while preserved on disk.
Status: done

### S-136 Iconic mecha, cyber and anime effects and cinematic transitions (`19t`)
As a karaoke typesetter, I want to choose an effect for the sung beats and a separate transition for the whole line, then share the result with its colors and motion intact.

Checkpoint `19t`
Screens include Karaoke, Sub Review (**Karaoke Animation**) and Song Blocks.

- [unit] `Milestone19tKitTests` covers 13 signature effects, 14 transitions and 41 presets in four categories. The two prism looks share one effect. The beam has four palettes, two emitters and four directions.
- [unit] `Milestone19tRenderTests` checks visible shapes and lyrics in libass. `PlayerRules`, gallery, storage and exporter tests cover deterministic output, rectangular wipes, blur, bilingual limits and `.gatx` round trips. Card pictures stay lazy at version 8.
- [unit] `Milestone19tAppTests` checks search, selection, undo and text locks. **Transition Details** follows the selected entry and exit.
- [unit] `KaraokeEffectSlotTests` and `KaraokeAudioReactiveTests` cover the shared steam and guide allowance for **Midnight Ramen Steam** and the sound-independent heartbeat in **Deep Sea Biolume Pulse**.

Status: done

### S-137 Eight elements in 32 styles, balloons, creative effects and stage transitions (`19u`)
As a karaoke typesetter, I want to choose an element and one of its styles, let words swell and pop like balloons, and bring lines on like a stage show, so songs look different from each other without a shape that repeats twice in a row.

Checkpoint `19u`
Screens include Karaoke, Sub Review (**Karaoke Animation**) and Song Blocks.

- [unit] `Milestone19uKitTests` covers `KaraokeElementFamily` and `KaraokeElementStyle` (8 × 4), each with a deck of three or more drawings, the same script every time and no drawing twice in a row. An unknown or missing element reads as `.none` and draws nothing. Presets, effects and transitions of before have no new keys in a file.
- [unit] `Milestone19uKitTests` covers **Balloon Inflate & Pop** (**Pop & Vanish**, **Inflate, Pop & Color Reveal**, three bursts that take turns), **Balloon Float & Pop** (one after the other or together, with strings or without), seven creative effects, and the split-flap, paper plane, card and curtain transitions with both cards, both shows and confetti. **EQ Spectrum Bars** follow the voice only with **Follow the Sound**.
- [unit] `Milestone19uKitTests` checks all 37 presets (427 in 39 categories) with `PlayerRules` at three sizes, as `.gatx` files, and as long bilingual lines with at most 400 shapes and 600 events. None of them listens to the sound.
- [unit] `Milestone19uRenderTests` draws every preset and all 32 styles with `rasterizeASSBitmaps` and `inspectASS`. Card pictures stay lazy at version 9.
- [unit] `Milestone19uAppTests` and `KaraokeSignatureAppTests` check the search by element, style, card and show, **Element** and **Style**, the details that fold, one `⌘Z` step for each change, and locked text.
- [unit] `KaraokeGATXCodecTests` packs every preset of the app with two of one's own. A `.gatx` file can have 1,000 presets.

Status: done

### S-138: 3-Layer Skippable & Replayable Onboarding (`19v`)
As a new or returning user, I want an optional first-launch Welcome Sheet with the offline CC0 *Rooftop Signal* sample episode (bilingual MOSS `[S01]`/`[S02]` cues, Character Sheet profiles, flagged QC lines, and a timed Romaji + Japanese Karaoke Song Block), a searchable 6-chapter **MLS Field Guide** with quick-jump buttons and live keyboard shortcuts synced from `KeyboardShortcutsCatalog`, and concise dismissible contextual `TipKit` hints at key discovery points — all 100% skippable, replayable from **Help** and the **Command Palette**, and resettable at any time without blocking existing users or automated tests.
Checkpoint: `19v`
Screens: **Welcome to Multi-Lock-on System…**, **MLS Field Guide**, **Capture & Queue**, **Assign Episode Speakers**, **Karaoke**, **Pre-Export QC Gate**
Acceptance:
- [unit] `Milestone19vKitTests`, `Milestone19vAppTests`: `OnboardingSampleProjectFactory` deterministically generates the offline CC0 *Rooftop Signal* sample episode with 12 bilingual cues, canonical MOSS `[S01]`/`[S02]` speaker tags, 2 Character Sheet profiles, flagged QC lines, and 1 timed Romaji + Japanese Song Block passing Pre-Export Karaoke QC; `openOnboardingSampleEpisode` is idempotent and leaves existing projects untouched.
- [unit] `Milestone19vKitTests`, `Milestone19vAppTests`: `OnboardingLaunchPolicy` and `OnboardingController` auto-present the Welcome Sheet only on fresh interactive launches with zero existing projects and zero prior dismissal, persist **Skip** cleanly across launches, and support on-demand **Replay Welcome** and **Reset Onboarding Tips** via **Help** and `⌘K`.
- [unit] `Milestone19vKitTests`, `Milestone19vAppTests`: `OnboardingFieldGuideCatalog` covers all 6 chapters with accurate keyword search, live shortcut sync against `KeyboardShortcutsCatalog.allEntries`, and working workspace/Settings/Export/Shortcuts quick jumps.
- [unit] `Milestone19vAppTests`, `CommandPaletteTests`, golden `ASSExporter` suites: `OnboardingTipRuntime` safely guards `Tips.configure(...)` and `resetDatastoreSafely()` in headless/test runs, registers 6 unique contextual `TipKit` hints, keeps all 9 sidebar tabs and `ExportSheetView.swift` untouched, and preserves golden `ASSExporter` byte-parity.
Status: done

### S-139: 15 Optional Bounce Guide Line Tracks, 39 Food & Animal Bounce Guides, 13 Food & Animal FX & 26 Curated Presets (`19w`)
As a karaoke typesetter, I want 15 optional libass-safe vector line tracks/trails behind my bouncing guide (with custom color, opacity, and width, including deterministic `KaraokeEffectVariationEngine` Lightning Tether and `19k` RMS/beat-reactive Heartbeat Waveform Line), 18 Food and 21 Animal bounce guides (including **Black Cat** and **Black Cat Silhouette**, all with named parts for per-part color pickers while leaving all 23 `19l` icons and 31 `19q` guides untouched), and 13 deterministic Food & Animal karaoke impact FX showcased across 26 curated presets — all staying strictly within `KaraokeEventBudget`'s `<= 600` events/line cap and `PlayerRules` for mpv and IINA.
Checkpoint: `19w`
Screens: Karaoke, Sub Review (**Karaoke Animation**), **Choose Icon…**
Depends: S-127, S-129, S-130, S-133
Acceptance:
- [unit] `Milestone19wKitTests`, `Milestone19wRenderTests`: all 15 active `KaraokeGuideTrackKind` tracks (Motion & Light, Elemental & Action, Playful & Stylized) emit deterministic `libass`-safe `\p1` events along the guide's parabolic hops within `<= 600` events/line (`0` animated vector `\clip`, `\blur <= 10`), pass `PlayerRules`, `inspectASS`, and `rasterizeASSBitmaps`, support custom color/opacity/width and `.gatx` round-trips, wire `lightningTether` through `KaraokeEffectVariationEngine` and `heartbeatWaveformLine` to `KaraokeSoundEnvelope` with graceful sine fallback, and decode pre-`19w` animations backward-compatibly as `.none`.
- [unit] `Milestone19wKitTests`, `KaraokeBounceGuideTests`, `KaraokeBuiltInIconTests`: all 23 `19l` icons and 31 `19q` bounce guides remain untouched; 18 Food + 21 Animal bounce guides (`KaraokeFoodAnimalGuideTheme`, including **Black Cat** and **Black Cat Silhouette**) have unique trademark-free names, `3...12` layers, `<= 400` vertices, named `partLabel`s, valid `KaraokeOpticalHitbox` hulls, per-part color override + reset, and `.gatx` round-trip parity.
- [unit] `Milestone19wKitTests`, `Milestone19wRenderTests`, `KaraokeGalleryTests`: all 13 `KaraokeFoodAnimalFXKind` impact FX (6 Food, 7 Animal) deal custom CC0 silhouettes through `KaraokeEffectVariationEngine` deterministically with zero adjacent repeats; 26 curated presets across **Food & Culinary** (12) and **Animals & Guide Tracks** (14) cover all 15 tracks, all 13 FX, and both Black Cat guides, bringing curated presets to 319 in 29 categories, passing `PlayerRules`, `inspectASS`, `rasterizeASSBitmaps`, and golden `ASSExporter` byte-parity.
- [unit] `Milestone19wAppTests`, `KaraokeGuideEditorTests`: `KaraokeGuideTrackRow`, `KaraokeFoodAnimalFXRow`, and `KaraokeIconChooser` category filter expose all controls inside `KaraokeGuideEditor` / `KaraokeCustomizerView` with atomic `⌘Z` undo, `CueLockFlags` respect, lazy `KaraokePreviewThumbnailCache` thumbnails, and zero UI state in `Models.swift`.
Status: done

### S-140: 42 Thematic Bounce Guides, 16 Thematic Karaoke / Impact FX, 32 Curated Presets & Filter-Bar Grouping (`19x`)
As a karaoke typesetter, I want 42 additional original CC0 multi-layer bounce guides across Music & Instruments (10), Japanese Festival / *Matsuri* (12), Space, Sky & Weather (10), and Gaming, Arcade & Tabletop (10) (all with named parts for per-part color pickers while leaving all `19l`, `19q`, and `19w` icons untouched), 16 deterministic matching thematic karaoke / impact FX driven by `KaraokeEffectVariationEngine`, 32 curated presets bringing MLS to 459 curated presets in 43 categories, and compact **Iconic VFX** and **Themed Packs** filter menus in the Library — all 100% mpv / IINA `libass`-safe.
Checkpoint: `19x`
Screens: Karaoke, Sub Review (**Karaoke Animation**), **Choose Icon…**
Depends: S-127, S-129, S-130, S-133, S-136, S-137, S-139
Acceptance:
- [unit] `Milestone19xKitTests`, `KaraokeBuiltInIconTests`: earlier `19l` (23), `19q` (31), and `19w` (39) guides stay untouched; 42 new thematic guides (`KaraokeThematicGuideTheme`: 10 Music, 12 Matsuri, 10 Space/Sky/Weather, 10 Gaming/Tabletop) register in `KaraokeIconStore.namesOfTheApp`, have unique trademark-free names, `3...12` layers, `<= 400` vertices, centered within `±1.5`, distinct `partLabel`s, valid `KaraokeOpticalHitbox` hulls, per-part color override + reset, and `.gatx` round-trip parity.
- [unit] `Milestone19xKitTests`, `KaraokeAudioReactiveTests`: all 16 `KaraokeThematicFXKind.activeCases` across 4 `KaraokeThematicFXCategory` groups (4×4) deal 4 distinct CC0 `\p1` silhouettes via `KaraokeEffectVariationEngine` with zero adjacent repeats, deterministic seed variation, whole-centisecond syllable motion (*Piano Key Press*, *Acoustic String Pluck Vibration*, *Lantern Warm Sway*, *RPG Critical-Hit / Combo Pop*, *8-Bit Coin Collect Bounce*), optional `19k` sound scaling, backward-compatible decode defaulting unknown kinds to `.none`, `<= 400` bilingual shapes, `<= 600` events/line, `\blur <= 10`, zero animated vector `\clip`, and `.gatx` round-trip parity.
- [unit] `Milestone19xKitTests`, `Milestone19xRenderTests`, `KaraokeGalleryTests`, `KaraokeEffectSlotTests`, `SubtitleExporterTests`: 32 curated presets appended LAST in `KaraokePresetCategory.themedPacks` (459 curated in 43 categories, 531 built-in, `KaraokePreviewSample.version == 10`, zero `audioReactive` enabled by default) cover all 4 guide categories and all 16 thematic FX, pass `PlayerRules`, `inspectASS`, and `rasterizeASSBitmaps`, preserve bilingual `<= 400` shape / `<= 600` event caps, and preserve byte-parity of earlier presets and golden `ASSExporter` output.
- [unit] `Milestone19xAppTests`, `KaraokeAnimeGenreAppTests`, `KaraokeLibraryUITests`: `KaraokeFilterPills` groups the four `19t` categories into **Iconic VFX** and the four `19x` categories into **Themed Packs**; `KaraokeIconChooser` exposes all 4 thematic guide categories while preserving `LayoutMetric.karaokeCardsHeight == 320`; `KaraokeThematicFXRow` and `KaraokeEffectBrowser` support collapsible controls, keyword search, atomic `⌘Z` undo, `CueLockFlags.text` protection, and zero UI state in `Models.swift`.
Status: done

### S-142: Audit Fixes for Data Safety, Export QC Gate, Onboarding, MOSS Speakers & Review Undo (`19z`)
As a subtitler with weeks of work in one library, I want a damaged or missing store to always come back from my own files or the latest valid backup, an Export check that is about exactly what I export and raises no false alarms, an onboarding that never touches my work, speaker names that survive new runs, splits and checkpoints, and `⌘Z` that only changes what I can see, so that nothing is lost or blocked without a reason.
Checkpoint: `19z`
Screens: Export, Sub Review, Karaoke, Welcome, MLS Field Guide, **Find & Replace**, **Checkpoints**
Depends: S-135, S-138
Acceptance:
- [unit] `Milestone19zKitTests` (`B-01`, `B-18`): when nothing opens, the original files are back at their place and the first error is thrown. A launch that ended in a recovery is wound back, a missing store comes from the latest valid backup, and a launch that recovers drops no backup. Only the new backup is validated, and `.staging-*` folders older than ten minutes go.
- [unit] `Milestone19zKitTests`, `Milestone19zAppTests` (`B-02` to `B-06`, `B-21`, `B-22`): events belong to a line by style, actor and row before time, and only events of no line are counted as a cluster. `\blur` limits hold for karaoke and `fx` rows only. **Export** waits for a report about the same script, fonts and settings, and an override ends with other issues. A font that is not attached is an error only where the file has to carry it, each pair of style and font is asked for once, and the check can be cancelled.
- [unit] `Milestone19zAppTests` (`B-07`, `B-08`, `B-23`, `B-24`): *Rooftop Signal* keeps changed and deleted songs, leaves a video or lyrics on the Karaoke page alone, and Welcome stays away from libraries with presets, comparisons or a recovery. **MLS Field Guide** from Welcome counts as seen.
- [unit] `Milestone19zKitTests`, `Milestone19zAppTests` (`B-09` to `B-11`, `B-28`): a Stage 2.5 run replaces every raw tag and gives speakers their saved names again, `S01 / S02` maps both, mapped vocalists join the singers of a line without touching its syllables, and tags survive splits, checkpoints and the Voice Bank.
- [unit] `Milestone19zKitTests`, `HonorificsExportTests`, golden `ASSExporter` suites (`B-17`, `B-19`): the lexicon is a tracked fixture, `.srt` and `.vtt` merge only repeats that overlap, in one pass, and Export says how many cues the file has. `.ass` stays byte for byte the same.
- [unit] `Milestone19zAppTests` (`B-20`, `A-07`, `A-09`, `A-10`): `⌘Z` in a sheet reaches the window behind it only when the sheet passes `parentUndoManager`. **Undo** in the season banner leaves lines alone that somebody changed or locked since. A nudge is one `⌘Z` step with redo, and Combine keeps syllables at their sound.
Status: done

### S-143: Audit Fixes for Audio (`SubRoformer`), Stem Cache, Capture Queue & Vocal Shootout (`20a`)
As a subtitler running long episodes and feature films through local vocal isolation, Auto-Time, Vocal Shootout, and multi-episode batch queues, I want `SubRoformer` to resample accurately past 2²⁴ samples with flat streaming memory and safe `NaN` handling, stale vocal stems to invalidate automatically on track change/relink/re-extraction without partial clips or flat 600 s cutoffs, Stage 3.5 pause/resume and multi-episode batch resumes to stay clean without failing offline sample jobs or deleting live Auto-Time temp files, and Vocal Shootout runs and heavy cache purges to stay race-free and reclaim disk space reliably.
Checkpoint: `20a`
Screens: **Capture & Queue**, **Sub Review**, **Karaoke**, **Vocal Separation Shootout**
Depends: S-119, S-132, S-138
Acceptance:
- [unit] `M20aAudioPipelineAndCacheAuditTests`, `SubRoformerEngineTests` (`B-12`, `B-14`, `B-35`): `SubRoformerWaveIO.resampleLinearRange` computes resampling indices in `Double` per block with zero precision drift or sample skips past `2^24` samples and clamps `vDSP_vlint` controls strictly to `<= sliceLength - 2`; `SubRoformerEngine.separateToWAV` wraps per-chunk inference in `autoreleasepool` and streams finalized OLA samples atomically to WAV matching in-memory output and metrics while cleaning up temp files on cancellation; non-finite samples clamp to `0` instead of full-scale `1.0`.
- [unit] `M20aAudioPipelineAndCacheAuditTests`, `M20aAppQueueAndShootoutAuditTests`, `Stage15STTTests` (`B-13`, `B-36`): `AudioTrackExtractor` writes extracted `audio.wav` atomically via temp files and cleans up on abort/cancellation, stores/verifies source fingerprints for `vocal_isolated` stems, and scales Auto-Time / vocal-separation deadlines proportionally to audio duration above the 600 s / 180 s floors; `episodeSound(of:)` verifies `matchesSource`, and track changes, relinks, and Stage 1.5 re-extractions delete stale `vocal_isolated` stems.
- [unit] `M20aAudioPipelineAndCacheAuditTests`, `M20aAppQueueAndShootoutAuditTests`, `CaptureQueuePipelineEngineTests`, `V130AppWiringTests` (`B-15`, `B-25`, `B-37`, `B-38`): Stage 3.5 pause passes `.stage35TranslationQA` without leaving finished jobs queued or skipping auto-export, pause-after-stage clears whenever a run finishes, and Stage 3.5 failure sets `nextResumeStage` cleanly; offline sample jobs (`videoCodec == "offline"`) are guarded across batch/retry/UI; resuming a paused episode inside a multi-episode batch keeps trailing queued episodes; `isJobBusyForCacheCleanup` includes `subReviewTools.activity != nil` to protect live Auto-Time temp files.
- [unit] `M20aAudioPipelineAndCacheAuditTests`, `M20aAppQueueAndShootoutAuditTests`, `StageCacheManagerTests` (`B-26`, `B-27`): `VocalShootoutController` guards every state mutation with a monotonic run token so cancelled prior runs never clobber freshly started runs and prunes old shootout run folders on start/cleanup; `StageCacheManager.purgeHeavyCache` reclaims both `stage15/vocal_isolated` and `shootout` folders while preserving manifests and JSON cues.
Status: done

### S-144: 5,000-Event Ceiling, Playback Warning & Audit Fixes for Karaoke, `.gatx`, LRC, Hitbox and Song Blocks (`20b`)
As a karaoke typesetter who stacks many effects on long bilingual lines, I want a line to have room for 5,000 events and a warning that I can close when players may stutter, and I want presets, lyrics files, Song Blocks, locks and vertical columns to keep what I made, so that a heavy song looks as I designed it and nothing is lost on the way to the file.
Checkpoint: `20b`
Screens: **Karaoke**, **Sub Review**, **Export**
Depends: S-057, S-120, S-124, S-126, S-133, S-136, S-137, S-140, S-142
Acceptance:
- [unit] `Milestone20bBudgetTests`, `KaraokeEventBudgetTests`, `Milestone20bCustomizerTests` (`A-05`, `B-31` to `B-33`): a line has at most 5,000 events and shapes have no lower limit of their own. This replaces the 600 events and 400 shapes of S-120 to S-140. The Customizer shows **Heavy styling may stutter in video players** above 1,500 events, **Dismiss** hides it for the session, and nothing is blocked. The QC Gate warns above 1,500 and stops only above 5,000. Every effect takes its shapes from one account and gets a fair part of it, and a guide always keeps all layers of its icon.
- [unit] `Milestone20bStorageTests`, `Milestone20bQueueTests` (`A-01` to `A-04`): any `[offset:]` and any time of a lyrics file stay on the clock, presets and icons are made safe before they are written and never written beyond what can be read, the glow of a line without an animation has a `\blur` of 10 at most, and files are read and written one after the other away from the main thread. An archive waits for them.
- [unit] `Milestone20bStorageTests`, `Milestone20bSongTests`, `Milestone20bEffectTests` (`A-06`, `A-08`, `B-16`): lead-ins never part a Song Block from its lines, so nothing is exported twice and no second song appears. Lines with locked text stay out of a new song, **Make Song Block** is off when all of them are locked, and the `\kf` sweep of **Piano Key Press**, **Acoustic String Pluck** and **8-Bit Coin Collect Bounce** is never cut.
- [unit] `Milestone20bRenderTests`, `Milestone20bEffectTests`, `Milestone20bCustomizerTests`, `Milestone20bPreviewCacheTests` (`A-11` to `A-15`, `B-29`, `B-30`): a space beside a letter of another font no longer lifts the guide off it, drawings without `\an5` start at `0 0`, a gradient without a flow stands still, every preset card keeps its picture, keeping and using an icon is one `⌘Z` step, a color picked just before its row goes is kept, scenes of a line turn with a vertical column, and Time Stop writes no change without time.
- [unit] `Milestone20bEffectTests`, `Milestone20bCustomizerTests`, `KaraokeBouncingGuideTests` (`B-34`): six titles are new and every raw value is as before. A star or a recent use of a renamed preset stays.
Status: done

### S-145: Fuzzy and semantic karaoke search (`20c`)
As a karaoke typesetter, I want to find a look by its name, mood or motion even when I misspell it, then apply it without losing other settings.
Checkpoint: `20c`
Screens: **Karaoke**, **Sub Review**
Depends: S-120, S-129, S-133, S-137, S-144
Acceptance:
- [unit] `Milestone20cKitTests` verifies the shared index, bounded spelling corrections, multi-word ranking, alias isolation, display names and the combined digest of 459 scripts from `493ae4d`.
- [unit] `Milestone20cAppTests` covers themes and moods across 43 categories, persisted favorites and recents, seven effect roles, one-step undo and locked text.
- [UI] ⌘F focuses the active search. The chooser searches all 146 built-in icons and imported icons in its 320-point grid. Clearing search restores the selected category. The Customizer keeps its playback warning and all slot disclosures.
Status: done

### S-146: Bounce guide movements (`20d`)
As a karaoke typesetter, I want to choose how my guide moves between syllables and keep its icon, colors, track and impacts.
Checkpoint: `20d`
Screens: **Karaoke**, **Sub Review**
Depends: S-129, S-133, S-134, S-144, S-145
Acceptance:
- [unit] Classic Hop preserves earlier files. All 32 movements work with built-in and custom icons, round-trip through `.gatx` and share the 5,000-event limit. Staircase follows saved pitch when available. Never Quite Lands stays above the ink.
- [unit] `Milestone20dRenderTests` checks the drawings of all 32 movements and all 16 new presets with libass inspection and bitmap rendering. The 459 earlier presets retain their encoded bytes and ASS output.
- [UI] **Guide Movement** groups Classic, General Motion and Action & Stylized. Picker and search changes take one ⌘Z step and respect locked text. **Guide Movements** brings the gallery to 475 presets.
Status: done

### S-147: Line scenes (`20e`)
As a karaoke typesetter, I want one picture behind a whole line that follows its syllables, so that a song has a stage and not only effects around each syllable.
Checkpoint: `20e`
Screens: **Karaoke**, **Sub Review**
Depends: S-120, S-124, S-126, S-130, S-144, S-145, S-146
Acceptance:
- [unit] `Milestone20eKitTests`: a line without a scene is byte for byte what it was, in all 475 earlier presets and the six Iconic VFX. Each of the 12 scenes keeps the rules of players, has at most 300 events, and leaves the text as it is. With less room a scene has fewer props, then fewer layers, and never takes an event from the line.
- [unit] `Milestone20eKitTests`: Romaji, Japanese, ruby, a translation and several singers share one scene. In a handoff the first scene fades out while the next one fades in, and both together never have more shapes than one alone. Two lines with the same scene hand it over at one moment.
- [unit] `Milestone20eRenderTests`: all 12 scenes and 8 cards draw and move in libass, and **Foreground Accents** never paint on the box of the text.
- [UI] `Milestone20eAppTests`: **Line Scene** in the Customizer has a scene, **Foreground Accents**, **Intensity** and **Density**. The picker and the search each take one ⌘Z step and leave locked text alone. **Line Scenes** brings the gallery to 483 presets.
Status: done

### S-148: Two-line handoffs (`20f`)
As a karaoke typesetter, I want 22 expressive two-line handoffs (12 general motion/physics and 10 stylized/dramatic) integrated with Line Scenes and fuzzy search, plus the 6 stale pre-`20c` app tests brought cleanly up to date.
Checkpoint: `20f`
Screens: **Karaoke**, **Sub Review**
Depends: S-125, S-129, S-130, S-144, S-145, S-147
Acceptance:
- [unit] Fixed all 6 stale pre-`20c` app tests across `KaraokeChoreographyAppTests`, `KaraokeFiveSlotAppTests`, and `KaraokeEffectsLibraryAppTests` (plus `KaraokeGallery` complexity token parsing so `"heavy …"` filters `.heavy`).
- [unit] `Milestone20fKitTests`: 22 new `KaraokeLineHandoffMode` cases (`H1`–`H22`) appended last (`Knock Off` and `Slash into Pieces` untouched), backward-compatible `Codable`, `.gatx` round-trip safe, deterministic horizontal + vertical column scripts under budget (`< 1,500` events/line, `PlayerRules` clean at 720p/1080p/2160p), `H2` Shared Letters glides matching characters via `\move`, `H19` Worldline Shift renders digits strictly as `\p1` vector strokes, handoff + `KaraokeLineScene` obeys `20e`'s `KaraokeScenePlan` seam/crossfade contract, 100% byte-for-byte parity on all 483 earlier curated presets, and `20c` fuzzy search hits all 22 handoffs and 12 showcase presets without `OwnedWords`.
- [unit] `Milestone20fRenderTests`: all 22 handoffs, all 12 curated presets, overlapping handoff + `KaraokeLineScene`, and `H19` under strict `inspectASS(allowSystemFontFallback: false)` render cleanly through `libass` (`inspectASS` and `rasterizeASSBitmaps`).
- [UI] `Milestone20fAppTests`: `KaraokeTransitionEditor` exposes all handoffs grouped into **Classic**, **Motion & Physics**, and **Stylized & Dramatic** with atomic `⌘Z` undo and `CueLockFlags.text` protection; **Two-Line Handoffs** brings the gallery to 495 presets (`KaraokePreviewSample.version == 13`).
Status: done

### S-149: 80 bounce guide trails (`20g`)
As a karaoke typesetter, I want 80 additional bounce guide trails (44 general and 36 stylized, trademark-free) that compose cleanly with every built-in/custom guide icon and every `20d` guide movement, browsable through a grouped, searchable trail picker.
Checkpoint: `20g`
Screens: **Karaoke**, **Sub Review**
Depends: S-120, S-124, S-126, S-129, S-133, S-140, S-144, S-146
Acceptance:
- [unit] `Milestone20gKitTests`: 80 new `KaraokeGuideTrackKind` cases (`R1`–`R80`) across 7 new `KaraokeGuideTrackCategory` groups appended last (all 15 `19w` tracks untouched; 95 active tracks total across 10 categories), backward-compatible `Codable` decode (unknown degrades to `.none`), `.gatx` round-trip safe, deterministic horizontal + vertical scripts respecting `trackColorHex`/`trackOpacity`/`trackWidthPx` and `20d` movements within budget (`<= 5,000` ceiling, `< 1,500` showcase lines, `PlayerRules` clean at 720p/1080p/2160p), `R1`/`R53` clone the active guide icon, `R24`/`R34`/`R80` emit pure `\p1` vector strokes with zero `\fn` tags, 100% byte-for-byte parity on all 495 earlier curated presets, and `20c` fuzzy search + `r1`–`r80` aliases locate all 80 trails and 16 showcase presets without `OwnedWords`.
- [unit] `Milestone20gRenderTests`: all 80 new trails, all 16 curated **Guide Trails** presets, and `R24`/`R34`/`R80` under strict `inspectASS(allowSystemFontFallback: false)` render cleanly through `libass` (`inspectASS` and `rasterizeASSBitmaps`).
- [UI] `Milestone20gAppTests`: `KaraokeGuideTrackRow` groups all 95 tracks by category and provides a searchable `KaraokeGuideTrackChooser` popover backed by `KaraokeSearchEngine`, with atomic `⌘Z` undo and `CueLockFlags.text` protection; **Guide Trails** brings the gallery to 511 presets (`KaraokePreviewSample.version == 14`).
Status: done

### S-150: 90 bounce guides batch 1 (`20h`)
As a karaoke typesetter, I want 90 additional trademark-free CC0 bounce guide icons (`G1`–`G90`) across six thematic packs (**Warriors**, **Mecha**, **Magical Girl**, **Yokai & Gothic**, **School & Summer**, and **Sports & Travel**), browsable in a scalable 17-group icon chooser with `20c` fuzzy search (`g1`–`g90` + mood aliases) and paired with 12 curated **Guide Packs** showcase presets.
Checkpoint: `20h`
Screens: **Karaoke**, **Sub Review**
Depends: S-120, S-124, S-126, S-129, S-133, S-140, S-144, S-146, S-149
Acceptance:
- [unit] `Milestone20hKitTests`: 90 new `CompositeVectorIcon` bounce guides (`G1`–`G90`) across 6 `KaraokeGuidePackBatch1Theme` packs (`15 + 13 + 15 + 14 + 18 + 15`; all 146 earlier icons untouched, 236 built-in app icons total in `KaraokeIconStore.namesOfTheApp` with zero name collisions and zero `OwnedWords`), each strictly within `3...12` layers, `<= 400` vertices, centered within `±1.5`, unique human-readable `partLabel`s, `KaraokeOpticalHitbox` bounds, per-part color customization and `.gatx` round-trip (`changes.isEmpty`); `.guidePacks` (`"Guide Packs"`) appended last in `KaraokePresetCategory` (48 categories, 523 curated presets, 2 per theme, zero `audioReactive`, `< 1,500` events/line, `PlayerRules` clean at 720p/1080p/2160p, `KaraokePreviewSample.version == 15`), 100% byte-for-byte parity on all 511 earlier curated presets, and `20c` fuzzy search + `g1`–`g90`/mood aliases hit all 90 guides and 12 showcase presets without `OwnedWords`.
- [unit] `Milestone20hRenderTests`: all 12 curated **Guide Packs** showcase presets and 12 representative guides (2 per theme) render cleanly through `libass` (`inspectASS` and `rasterizeASSBitmaps`) under `1,500` events/line.
- [UI] `Milestone20hAppTests`: `KaraokeIconChooser` appends all 6 new groups last (17 groups total) in a compact sectioned `Picker` beside `KaraokeSearchBar`, preserves `LayoutMetric.karaokeCardsHeight` (`320`), supports cross-group `g1`–`g90` live search, and applies presets and per-part colors with atomic `⌘Z` undo and `CueLockFlags.text` protection.
Status: done

### S-151: 96 bounce guides batch 2 (`20i`)
As a karaoke typesetter, I want 96 additional trademark-free CC0 bounce guide icons (`G91`–`G186`) — 40 expanded thematic guides (**Music & Tabletop**, **Food Treats**, **Aquatic & Wildlife**) and 56 stylized guides across **Blades & Battle**, **Masks & Wearables**, **Food & Snacks**, **Keepsakes**, **Gadgets**, **Magic & Cards**, **Vehicles**, and **Oddities** — bringing built-in app icons to 332 in a 20-group icon chooser with `20c` fuzzy search (`g91`–`g186` + query-only shorthand aliases) and 16 curated **Stylized Guides** showcase presets.
Checkpoint: `20i`
Screens: **Karaoke**, **Sub Review**
Depends: S-120, S-124, S-126, S-129, S-133, S-140, S-144, S-146, S-149, S-150
Acceptance:
- [unit] `Milestone20iKitTests`: 96 new `CompositeVectorIcon` bounce guides (`G91`–`G186`) across 11 `KaraokeGuidePackBatch2Theme` groups (`12 + 13 + 15 + 6 + 8 + 10 + 9 + 8 + 6 + 5 + 4`; all 236 earlier icons untouched, 332 built-in app icons total in `KaraokeIconStore.namesOfTheApp` with zero name collisions and zero `OwnedWords`), each strictly within `3...12` layers, `<= 400` vertices, centered within `±1.5`, unique human-readable `partLabel`s, `KaraokeOpticalHitbox` bounds, per-part color customization and `.gatx` round-trip (`changes.isEmpty`); `.stylizedGuides` (`"Stylized Guides"`) appended last in `KaraokePresetCategory` (49 categories, 539 curated presets, 16 showcases spanning all 8 domains, zero `audioReactive`, `< 1,500` events/line, `PlayerRules` clean at 720p/1080p/2160p, `KaraokePreviewSample.version == 16`), 100% byte-for-byte parity on all 523 earlier curated presets, and `20c` fuzzy search + `g91`–`g186`/shorthand aliases hit all 96 guides and 16 showcase presets without `OwnedWords`.
- [unit] `Milestone20iRenderTests`: all 16 curated **Stylized Guides** showcase presets and 12 representative Batch 2 guides render cleanly through `libass` (`inspectASS` and `rasterizeASSBitmaps`) under `1,500` events/line.
- [UI] `Milestone20iAppTests`: `KaraokeIconChooser` routes Batch 2 music/tabletop, food/snacks and wildlife cleanly and appends 3 Stylized groups last (20 groups total) under a **Stylized Guides** picker section beside `KaraokeSearchBar`, preserves `LayoutMetric.karaokeCardsHeight` (`320`), supports cross-group `g91`–`g186` live search, and applies presets and per-part colors with atomic `⌘Z` undo and `CueLockFlags.text` protection.
Status: done

---

## Seed Data

Deterministic sample data in `SeedData.swift` (loaded when `APP_SEED=1` with `APP_STORE` overridden to a temporary store, never the user's real store) covers the current 9-tab workspace (`Capture & Queue` `⌘1`, `Bitmap Subs` `⌘2`, `Flagged Review` `⌘3`, `Sub Review` `⌘4`, `Presets & Glossary` `⌘5`, `Sub Compare` `⌘6`, `Timing Fixer` `⌘7`, `AI Drafts` `⌘8`, `Karaoke` `⌘9`):
- 3 `ShowPreset` records (`Sample Anime — JPN`, `Broadcast Doc — ENG`, and the `11C-2b` `Sample Anime — JPN (Fansub B)` preset with a shared Show Glossary, `Drop Honorifics` and `Trebuchet MS` styles) with Bottom/Top zones, Exclusion Masks, Style Sample thumbnails, and Show Glossary entries.
- 6 `ExtractionJob` records: `Episode_01_1080p_HEVC.mkv` (`.completed` with 3 probed audio tracks, 8 `SubtitleCue` records covering `Verified`, `OCR Mismatch`, `Missed-Line Probe`, `Dual Speaker`, `Source Hardsub / Noise`, `Typeset`, `Unknown Term`, `STT Meaning Divergence`, `Translation QA` + aligned `STTSegment` tracks and per-stage cache telemetry), `Episode_02_1080p_HEVC.mkv` (`.queued`), `Movie_BD_Remux_1080p.mkv` (`.completed` Blu-ray MKV-embedded PGS with 3 subtitle tracks and 2 PGS cues), `OVA_Special_01_VobSub.idx` (`.queued` VobSub pair with companion `.mkv`), and the `11C-2b` S-055b Season Consistency episodes `Episode_03_1080p_HEVC.mkv` (`.completed`, 8 cues on `Sample Anime — JPN`) and `Episode_04_1080p_HEVC.mkv` (`.completed`, 3 cues on `Fansub B`) with deterministic glossary, honorifics, QC and font drift.
- Seeded local model/worker cache state (`kotoba-whisper` + `audio`/`romanize` worker extras) and a 3-track `Sub Compare` session (`Blu-ray`, `Fansub A`, `Streaming`) with embedded JP CC reference layers, scene cuts, `LinePolishSuggestion` previews, `PsychoFramePlayerController` preview state, and a `Karaoke` `⌘9` session with original Full-size lyrics and a 4-line TV cut on `Episode_01`'s OP span (`Timing Fixer` `⌘7` and `AI Drafts` `⌘8` load from jobs or dropped files on demand).

### S-152: 60 sung effects batch 1 (`20j`)
As a karaoke typesetter, I want 60 effects that react to each sung syllable or run along the whole line (`E1`–`E60`) in seven genres, from **Fist Barrage** and **Radar Sweep** to **Googly Eyes**, **Endless Gates** and **Snow Globe**, so that a song can have the mood of its show without a script of my own.
Checkpoint: `20j`
Screens: **Karaoke**, **Sub Review**
Depends: S-120, S-124, S-126, S-129, S-133, S-144, S-145, S-147, S-149, S-151
Acceptance:
- [unit] `Milestone20jKitTests`: `KaraokeSungFXKind` has 60 effects in seven `Family` groups (`11 + 10 + 9 + 10 + 7 + 5 + 8`), 44 around a syllable and 16 for the whole line; `KaraokeAnimation.sungFX` stays out of files when it is empty, leaves out effects that this version does not know, puts values into range, and goes through `.gatx` without a change; every effect keeps `PlayerRules` at 720p, 1080p and 2160p in rows and columns, runs clockwise, starts at `0 0` without `\an5`, takes at most 12 shapes for a syllable (`KaraokeParticleLayer.maxPerSyllable`), and survives syllables of 10 ms and ones that start after their line ends.
- [unit] The 16 line-wide effects share the stage and the 300 events of a Line Scene (`KaraokeStagedScene`): drawn once for Romaji, Japanese, ruby, a translation, two vocalists and paired texts, handed over at one moment or with one crossfade, with fewer props first and fewer layers next, and never fewer letters.
- [unit] `.sungEffectsPack` (**Sung FX Pack**) goes last (50 categories, 559 curated presets, 20 showcases from all seven genres, none that follows the sound, `KaraokePreviewSample.version == 17`), and the 539 presets before it are byte for byte those of `579bd57`. `e1`–`e60`, titles and everyday words find each effect without a name of others in what is shown.
- [unit] `Milestone20jRenderTests`: all 60 effects and all 20 presets draw in libass with Arial as the only font (`allowSystemFontFallback: false`), move, and stay below 1,500 events for a line. Numbers, codes, runes, sounds and calls are `\p1` drawings.
- [UI] `Milestone20jAppTests`: **Sung Effects** in **Customize** has **Browse Sung FX…** with a genre menu and a search, a disclosure for each genre, and **Intensity**, **Density** and two colors for each effect. The popover, the checkbox and **Search Effects** each take one `⌘Z` step and leave lines with locked text alone.
Status: done

### S-153: 68 stylized sung effects (`20k`)

As a karaoke typesetter, I want to find a sung effect by name, number or familiar shorthand and combine it with the rest of a line in one undoable edit.

- **Karaoke and Sub Review** offer **Shonen & Action**, **Mecha & Sci-Fi**, **Magic & Fantasy** and **Mood, Drama & Comedy** after the original seven genres. **Browse Sung FX…** and search include `E61`–`E128`. Shorthand stays in queries. A change leaves locked text alone.
- **Rendering** shares 12 shapes among effects on each syllable. The 21 whole-line effects share the 300-event stage with a Line Scene, draw once across paired text, ruby and singers, and follow the same handoff. The line keeps its letters within 5,000 events. Counters, marks and handwriting use vector paths.
- **Stylized Sung FX** adds 20 presets with Follow the Sound off, bringing the library to 579 presets in 51 categories. Card previews use version 18.
- **Verification** covers rows and columns, short notes, stage overlap and thinning, player rules, single-font libass inspection, rasterized output, sharing, search, undo and byte parity with all 559 presets of `0e687c2`.

Status: done

### S-154: 60 line transitions in nine genres (`20l`)

As a karaoke typesetter, I want to find a transition by name, genre or number and choose how a line enters and leaves independently.

- **Line Entry, Exit & Handoff** groups the original 26 transitions with **TV & Film**, **Battle**, **Mecha**, **Magic**, **Supernatural**, **Romance & Everyday Life**, **Stage**, **Games** and **Comedy & Sport**. **Browse Transitions…** and **Transitions & Handoffs** find `T1`–`T60` and shorthand. Each selection takes one undo step and leaves text locks intact.
- **Rendering** uses whole centiseconds, rectangular wipes, vector digits and ticks, a blur limit of 10 and the existing line budget. Drawings turn with the column and stay above a Line Scene.
- **Transitions Pack** adds 20 presets with Follow the Sound off, for 599 presets in 52 categories. Card previews use version 19.
- **Verification** covers entry and exit in libass, short lines, single-font inspection, preset sharing, search, undo and byte parity for the 579 earlier presets of `41c892f`.

Status: done

### S-155: 41 stylized line transitions in four genres (`20m`)

As a karaoke typesetter, I want title cards, doors, cards and stage flourishes that open or close a line, and I want to find them by name, genre or number.

- **Line Entry, Exit & Handoff** gets **Title Cards & Cinema** (11), **Doors & Worlds** (11), **Cards & Action** (12) and **Stage & Flourish** (7): 127 transitions in 16 groups. **Browse Transitions…** and **Transitions & Handoffs** also find `T61`–`T101` and shorthand. Each selection takes one undo step and leaves text locks intact.
- **Letters and digits** on cards, counters and stamps are those of the line, in the font of its track, or drawings. No transition asks for a font of its own.
- **Rendering** follows the rules of S-154: whole centiseconds, rectangular wipes only, a blur limit of 10, and drawings that turn with a column and stay above a Line Scene. The impact of **Falling Colony** is white for at most 80 ms.
- **Three-Machine Combine** and **Endless Loop** take their order, colors and second entrance from the words of the line, so lines differ and a chorus stays the same.
- **Stylized Transitions** adds 20 presets with Follow the Sound off, for 619 presets in 53 categories. Card previews use version 20.
- **Verification** covers entry and exit in libass in rows and columns, short lines, single-font inspection, preset sharing, search, undo and byte parity for the 599 earlier presets of `763a87a`.

Status: done

### S-156: Fixes before the live check of karaoke (`20n`)

As a karaoke typesetter, I want every effect to look the same in rows and columns, stay on its side of the letters and keep its sweep, so that a page in mpv or IINA matches the card I chose.

- **Line transitions** keep their drawings behind or in front of the letters on a page, which sorts events by their start: *Last Broadcast*, *Letters from the Coast* and *One More Token* show it. Hinges turn with a column, and digits and gold bands are where they belong. Handoffs such as **Zipper** and **Tug-of-War** draw behind both lines. **Shared Letters** pairs the same letters both ways, once for a line.
- **Sung Effects** leave a `\kf` sweep whole in **Return Point**, **Still-Pattern Fabric**, **Out-of-Step Reflection** and **Social Meltdown**.
- **Bouncing Ball Guide** shows both guides of **Leapfrog** while one of them lands, and both of **Catch** on a line of 90 syllables. Rails and the rubber arm have no holes. Mushrooms, drips, dominoes, ice spires and the hand of the clock follow a column. *Oni Mask Kabuki Strike* and *Boar Charge Rush* stay below 1,500 events.
- **Line Scene** goes on for the longer one of two paired lines once the other one is over.
- **Search** puts the effect that a number or a whole name stands for first, and a number is never a typo of another one. The choosers build their index away from the main thread. A new choreography of a song leaves a chorus line with locked text alone.
- **Verification** looks at the pictures of libass: draw order for 101 transitions, a column as the exact quarter turn of its row, drawings without holes, and digits around their point. The 574 presets that nobody changed are byte for byte those of `265d5e3`. Card previews use version 21.

Status: done

### S-157: Capture, conversion and review fixes from live QA (`20n-QA1`)

As a subtitler, I want to know which lines have been read, how much time is left and what will be saved if I pause a long conversion.

- **Credentials** live in an owner-only, backup-excluded `secrets.json` under Application Support. Re-enter keys and server tokens once. Project archives and diagnostic logs exclude them.
- **Capture & Queue** advances within a stage and times completed cues by model. Pause and resume at checkpoints. Fast Mode keeps Apple Vision readings, confidence and crops. Otherwise each line says **Vision Draft** until OCR or review replaces the draft. Overlapping Japanese speech and available Romaji appear after Stage 1.5.
- **Worker** retries transient Gemini outages and incomplete local JSON, uses chat templates without thinking for Stage 2.5 and reports redacted diagnostics. A single installed local LLM is selected automatically. Stale cache warnings offer a job-only purge.
- **Sub Review** remembers the spectrogram in each mode. Waveform and spectrogram pan and zoom together over the same time range. The spectrogram emphasizes speech from 80 Hz to 8 kHz.
- **Settings and help** put Local Model Cache first, group Karaoke Models separately, explain Default Effect and walk through bitmap and hardsub conversion in the Field Guide. The inspector button ends the main toolbar.

Status: done. S-158 explains the decoder test that timed out before Stage 1 reached boundary refinement.

### S-158: Doubtful OCR words, Frame & Subtitle and the Karaoke page from live QA (`20n-QA2`)

As a subtitler, I want doubtful words and wrong punctuation to stand out, and as a karaoke typesetter, I want to see my design move while I change it and start from the songs that the episode has already.

- **The decoder test** that ran out of time in S-157 was held up by macOS and not by that change. On a nearly full disk macOS removes the text models that Vision has compiled every six minutes or so, and compiling them again takes 54 seconds on an M1 Pro, or 83 when they go before they are loaded. The models belong to the system, so an app cannot keep them: copies, a kept session and the CPU were all tried. The suite now lets macOS compile them before its first test. The 60-second limit and the assertions are the same.
- **Doubtful words** are checked against the spelling of the Mac after Stage 1 and Stage 2, without AI. Names and terms of the glossary, the season and the Character Sheet, honorifics, numbers, contractions, compounds and acronyms are fine. **Possible Misspelling** names the words and lowers the confidence, down to 60% at most.
- **Commas and periods** that OCR mixed up are flagged as **Period Instead of Comma**, **Comma Instead of Period** or **Stray Punctuation**. Ellipses, decimals, sites, abbreviations and names are left alone. Nothing changes the text, and approved or locked text gets no flag.
- **Frame & Subtitle** closes with a click on the window behind it and keeps what was being typed.
- **Karaoke page** starts with the video in its own shape, without bars, and beside it a design preview that never stops: it follows every change of effects and colors, and the last film stays until the next one is drawn. **Quick Presets**, fill, colors and the syllables of the line fill the rest. The badge about AI is gone.
- **Customize This Preset** opens **Customize** with every setting of any of the 619 presets. Each group and option there shows a picture of what it does, drawn once by libass away from the main thread.
- **Import from OP/ED Karaoke Cues** takes the lyrics of an opening or ending from the lines of the episode: Japanese first, then Romaji, then the subtitle text, with its translation and its time as the song span. **Align & Synthesize** keeps the times of those lines, and **Auto-Time Syllables** isolates the vocals of that part only. **Write Timings to Cues** gives the lines their `\k` times in one `⌘Z` step and skips locked ones.
- **Transitions** `T72` and `T78` and handoffs `H15` and `H16` have their small shapes in the middle. Card previews use version 22, and all other scripts are byte for byte the same.

Status: done

### S-159: Subtitle-windowed Stage 1.5 STT, OP/ED+Karaoke Romaji import, resizable/zoomable Karaoke stage and tabbed grid Customizer (`20n-QA3`)

As a subtitler and karaoke typesetter, I want Stage 1.5 STT timestamps locked to subtitle windows without cumulative drift, OP/ED Karaoke import to use tagged Romaji rather than Japanese STT, the Karaoke stage and design preview to resize and zoom cleanly like Sub Review, and Karaoke Customize to browse options visually in tabbed grids while tuning only active settings in one place.

- **Subtitle-windowed Stage 1.5 STT** pads existing subtitle cue spans by `±300 ms` (clamped to `[0, duration]`), merges gaps up to `800 ms`, caps every window at `26 s` (`26,000 ms`) to fit inside one 30-second ASR frame, slices PTS-anchored audio (`aresample=async=1:first_pts=0` + sample-accurate PCM window slicing), restores `window_start_ms` onto every returned segment and word, performs window-scoped `attachStage15` (1:1 direct attach for single-cue windows and tight overlap/order matching with zero cross-window bleed for multi-cue windows), keeps monotonic progress and mid-stage pause/resume across windows, and falls back to full-audio STT only when a job has zero pre-existing cues.
- **OP/ED + Karaoke Romaji import** strictly filters importable song cues to cues marked BOTH OP/ED (`section != .none`) and Karaoke (`isKaraoke == true`), pulls the Romaji lyric text from those cues rather than substituting Stage 1.5 Japanese STT (`heard`), preserves Opening vs. Ending song windows and paired OP/ED translations separately, writes `\k` timings back in one atomic `⌘Z` step, and skips `CueLockFlags.text` lines.
- **Karaoke stage & preview viewports** add Classic-style aspect-coupled drag resizing (side and bottom `SplitDivider`s, double-click reset, zero black bars, min/max clamping, `@AppStorage` persistence outside `Models.swift`) and wire `1×–8×` pinch/scroll zoom, click-drag pan, and a conditional **Reset** button (plus reset on cue/song switch) clipped cleanly inside both the Karaoke video player and `KaraokeDesignLoopView`.
- **Karaoke Customize** replaces nested disclosure dropdowns with a scrollable horizontal tab bar of visual `LazyVGrid` category galleries (`KaraokeCustomizerGalleries`, preserving cached `KaraokeOptionPicture` thumbnails, hover animation, active highlights, off-main-thread search, **Customize This Preset** handoff for all 619 presets, atomic `⌘Z` undo, and `CueLockFlags.text` protection) plus a dedicated **Current Settings** tab exposing parameter controls strictly for active components.

Status: done

### S-160: Stage 1.5 per-cue Qwen3-ASR MLX repair, HF model removal, Karaoke Pipeline warnings, Dependencies steps & true forced syllable alignment (`20n-QA4`)

As a subtitler and karaoke typesetter, I want Stage 1.5 Qwen3-ASR MLX to transcribe each subtitle cue 1:1 without duplicating 26-second text blobs or katakana repetition garbage, redundant non-MLX Qwen3 HF entries removed with automatic migration, Settings → Karaoke Pipeline to warn whenever selected models or tools are missing, Dependencies → Karaoke Models organized into ordered pipeline-step subcategories, and Auto Karaoke to drive `\k`/`\kf` timings and effects off genuine forced-aligned per-syllable durations rather than constant-rate uniform spacing.

- **Stage 1.5 per-cue slicing & Qwen3-ASR MLX guardrails:** Chunk-level / non-word-timestamped local ASR backends (`Qwen3-ASR MLX`, `Anime Whisper MLX`, `Haas MLX`) slice audio tightly per subtitle cue (`±200 ms`, clamped to neighbor midpoints, chunking only single cues `> 26 s`) and attach strictly 1:1 via `cueID`. Timestamped backends keep bounded `<= 26 s` windows while isolating OP/ED music cues (`isMusic`) from dialogue and splitting word-timestamped segments cleanly without ever duplicating a multi-cue blob onto consecutive cues. `Qwen3-ASR MLX` scales `max_tokens` to clip duration, applies `repetition_penalty`, detects degenerate katakana/n-gram/low-compression loops, retries with safer decoding settings, and drops pure BGM loops instead of polluting Sub Review. Stage 1.5 cache keys (`v3`) and worker checkpoints (`qa4_v3`) invalidate stale `20n-QA3` caches automatically.
- **Removed redundant non-MLX Qwen3 HF model:** Removed `jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf` and the `qwen3_asr_hf` backend across Swift Kit, Swift App, and Python worker while automatically migrating saved preferences to `mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16`.
- **Karaoke Pipeline warnings & Dependencies subcategories:** `KaraokePipelineConfiguration.readiness` checks every selected step (Vocal Isolation, Vocal De-Reverb, Syllable Aligner, Python Audio extra, FFmpeg) against local model cache status; `KaraokePipelineCard` renders an inline warning banner with direct one-click Download and jump-to-Dependencies actions plus per-row status badges. `DependenciesSettings` keeps **Local Model Cache** pinned open at top and groups **Karaoke Models** into **Step 1 — Vocal Separation**, **Step 2 — De-Reverb / Stem Cleanup**, and **Step 3 — Forced Alignment & Syllable Timing**.
- **Auto Karaoke true per-syllable alignment:** `KaraokeAlignerModel.recommended` routes Romaji, kana, and kanji to `MMS-300M Karaoke`; `align_slice_with_qwen3` converts Japanese Romaji units to native Hiragana internally while preserving verbatim Romaji output; `ctc_forced_align_syllables` and `WorkerAlignKaraokeSyllablesResult.timing` refuse silent uniform fallback and zero-confidence outputs; `alignAndSynthesizeKaraoke` automatically runs forced alignment when audio and pipeline models are ready (or visibly marks lines as **Estimated (Unaligned)** with an actionable warning naming the missing aligner); `autoTimeKaraokeLines` and `autoTimeSyllables` fail loudly on missing models instead of fabricating uniform timings; and presets, `KaraokeBouncingGuide`, `KaraokeSungFXStage`, and `writeKaraokeTimingsToCues` preserve exact non-uniform per-syllable timings end-to-end.

Status: done

### S-161: Karaoke keeps cue times, resilient row matching, lead/tail preservation, raw-mix fallback, weak-alignment rejection & word-by-word Romaji/English splitting (`20n-QA5`)

As a karaoke typesetter, I want imported OP/ED cue times to survive relaunches and edits to lyric rows, forced alignment to keep linked cue start/end bounds intact while placing syllables inside with leading/trailing silence, missing vocal separator or de-reverb models to fall back to the raw mix with a clear warning instead of skipping alignment, weak alignments to be rejected safely to evenly spaced **Estimated** lines, and mixed Romaji/English lines to split word by word.

- **Persistent, resilient cue links:** `ZGMFXKaraokeState` stores an optional `cueLinks: [KaraokeCueLink]?` (`cues`, `startMs`, `endMs`, `lyric`, `lane`) while keeping older files decodable. `KaraokeCueImport.link(_:to:)` uses monotonic DP sequence alignment to match rows in order across deleted, added, or lightly edited rows and repeated choruses without unlinking surviving rows; saved states without `cueLinks` rebuild links via the same matching, and live cue times from Sub Review always override cached snapshots.
- **Exact cue bounds, lead/tail & Fit Line to Vocals:** Linked karaoke lines always keep their cue's exact `startMs` and `endMs` during both synthesis and **Auto-Time Syllables**. `KaraokeLine.leadCs` (optional, absent = `0`) preserves silence before the first syllable and leaves trailing silence after the last syllable across preview ribbons, ASS export, and `writeKaraokeTimingsToCues`, while lines without a lead stay byte-for-byte identical (verified across all 619 curated presets). **Fit Line to Vocals** on the Karaoke page is the sole action that tightens a linked line's start/end to the sung span in one atomic `⌘Z` step and refuses cues with `CueLockFlags.timing`.
- **Non-blocking separator fallback & explicit aligner offer:** Missing vocal separation or de-reverb models never block alignment; both `KaraokePipelineReadiness` and the Python worker fall back to the raw mix with a warning naming the missing model. Only a missing aligner, worker audio runtime, FFmpeg, or audio blocks alignment; when the selected aligner is absent while another aligner is installed, the UI names it and offers a one-click switch without ever switching silently.
- **Weak-alignment rejection & word-by-word splitting:** `KaraokeAlignmentQualityPolicy` centralizes alignment quality thresholds (`minimumMeanConfidence = 0.25`, `maximumZeroLengthFraction = 0.20`); lines below quality keep their cue times, space syllables evenly, are marked **Estimated**, and are named in warnings. `KaraokeSyllabifier.split` and `KaraokeLine.splittingRomaji` split word by word so Romaji words break into morae while English words remain whole.

Status: done

### S-162 Flagged Review keeps cues while I edit and lets me choose an OCR reading (`20n-QA6`)

I can finish editing several cues without losing my place, even when the first correction resolves the last flag.

- **Resolved** keeps the cue in order until **Verify & Next** (`⌘Return`), **Clear Resolved**, a different filter or chip, or another episode. **Flagged Only** counts open cues. Search narrows the results without forgetting edits.
- Selection continues to the next cue or back one at the end. Undoing verification selects the restored cue. Noise and deletion take effect immediately.
- When the OCR engines disagree, each reading shows its engine name and the full identifier on hover. Choosing a reading settles the mismatch in one undo step, respects text locks and leaves other flags alone.

Status: done

### S-163 Suggested glossary names for words that come close (`20n-QA7`)

As a reviewer, I get the listed name for a misread one, such as `Yehko`, `Y ohko` or `Hakuhoin`, and decide myself whether to use it.

- One ranked function (`GlossaryRomanizationResolver.suggestions` and `misreadNames`) answers for Flagged Review, the menu of an underlined word in Sub Review and the OCR text check. It gives at most three names, the best one first, also for words that read as Romaji, for other romanizations and for a name with a stray space in it.
- Dictionary words, common words, listed spellings, pairs settled with **Keep Both**, karaoke lines and noise get none. A word of four letters or fewer needs to be another spelling of the name, or have a single look-alike in a word that nobody can read.
- Flagged Review shows **Replace with “…”** and **Replace All “…” (N lines)** before **Add “…” to Show Glossary**. Both change the exact misread form only, keep tags, suffixes and possessives, are one `⌘Z` step, and leave locked text alone. **Replace All** says how many lines it skipped. Replaced cues stay as **Resolved**.
- A name suggestion raises **Possible Misspelling** on its own, unless the text is approved, edited or locked. What Stage 3 corrects by itself is the same as before.

Status: done

### S-164 Speech text stays with its own cue, and old transcripts say so (`20n-QA8`)

As a reviewer, I see only the speech of a cue beside it, and the app tells me when a transcript was made for other cues or settings.

- A Stage 1.5 segment keeps its `cueID` through Stage 2.5 and goes to that cue only. One without a `cueID` goes to a single cue by the rules of subtitle windows, or is split by its word timestamps, so a long segment is never copied onto several cues. Older caches still decode, and an older enrichment gets its cues from Stage 1.5 by segment ID.
- Two cues at the same time, such as OP lyrics and their translation, each keep a segment of their own, also when the engine heard the same words in both.
- A transcript stores the cue spans it was made for (`stage15/cue_spans.json`). Moved, added, split and merged cues make it outdated. Text edits, deleted cues and moves within 50 ms do not, but small moves add up. Stage 2 stays cached, and what Stage 2.5 made of the old transcript is dropped after the re-run.
- Sub Review and Flagged Review show **This transcript is from an earlier version or other settings** with **Re-Run Speech to Text**. Nothing runs by itself. A transcript from before `20n-QA8` has no stored spans, so only its settings are compared.
- After retiming, a per-cue engine transcribes only the changed cues and keeps the rest. Windowed engines and runs with the MOSS second pass take the whole episode.
- A re-run changes speech fields only. Edited text, approvals, locks and times stay, and a verified cue stays verified when its speech means something else.
- Karaoke places no lines by an outdated transcript, nor by the speech of cues that moved, and says so.

Status: done

### S-165 Karaoke alignment reads the sound that it cuts out (`21a`)

As a karaoke typesetter, I can align a song with vocal isolation on without **WAV exceeds the audio frame budget**.

- FFmpeg sends the sound of a line or a song as raw samples, and the app writes the WAV header with their exact length. A WAV from a pipe said `0xFFFFFFFF`, which the worker read as 37 hours. Audio clips use the same function and sound the same.
- The worker counts only the frames that are in the file, for the spectral filter, the separators and the aligner. A recording over 8 hours or 2 GB is still refused.
- A Hugging Face folder without a model in it (only `refs/`, or a snapshot without a config) no longer hides a complete copy in another folder. A config is `config.json` or the YAML file of a BS-RoFormer. Without any copy, the raw mix is used with a warning, as before.

Status: done

### S-166 One bad line no longer fails a batch of Stage 2.5 (`21b`)

As a reviewer, I get every translation that the model wrote, and the app names the few lines that it left out.

- The model gets the lines of a batch as `1`, `2`, `3` and never sees a UUID. The code maps the numbers back, in retries and saved batches too. Unknown numbers are dropped, and a number that comes twice counts for nobody.
- Local models write one short JSON object per line. Cloud and LAN servers keep the `{"segments":[…]}` envelope. One parser reads both, after thoughts of the model and Markdown fences are taken out.
- A broken line costs only itself. Lines without an answer are asked for again in two rounds of smaller groups, and every answer is saved at once. What is still missing stays empty, and the stage goes on. A model that answers none of 40 lines stops the stage early.
- **Capture & Queue** shows **Lines Without an Answer** with the time and text of up to five lines. **Ask Again** (or **Re-run from Stage 2.5**) asks for these lines only. The message goes when the app quits, the saved answers stay.
- A line without letters or digits is not sent. Its text counts as its translation.
- `worker.log` has the parse error, its position and the text around it, without secrets.
- **Deterministic Local** reads known Japanese names as the **Show Glossary** says: a reading in kana or Hepburn, or the term itself for people. A name counts only as a word of its own (花, not 花火). Apple Intelligence follows the same rules. The chosen Romanizer stays, and the help says that **LLM Context-Aware** takes longer.
- Half-finished batches of an earlier version are dropped once. Finished Stage 2.5 results stay cached.

Status: done

### S-167 Karaoke choices keep still, a second click removes them, and signs can hide their speech (`21c`)

As a typesetter, I try effects without the video starting on its own, take one back by clicking it again, and read signs without the speech that happens to run behind them.

- Choosing an effect, a preset, a fill or a color never starts the video, on the Karaoke page and in the **Karaoke Animation** sheet of Sub Review. A paused video stays on its frame and redraws, and a playing one goes on. The design preview still loops, and **Preview Line** and **Replay Line** still play.
- A click on a chosen tile, icon, preset card or search result takes it back. An effect turns off, as with its **None** tile. A setting inside an effect, such as the fall of Pop-Off, goes back to its default. **Syllable Fill** goes back to **Instant**, because a line always has a fill. A preset goes back to **None** and keeps the fill and the colors.
- Each click is one `⌘Z` step. Help and VoiceOver say **Click again to remove it** or name the setting’s default with **Click again to reset to …**. **None** and defaults have nothing to remove. Clearing a search result leaves the search open.
- The Karaoke Animation and vocalist sheets keep draft undo separate from **Apply**. Apply changes the editable lines in one step. Text-locked lines keep their own preview and styling. Opening the color eyedropper leaves playback alone.
- **Show Speech on Signs** is in the View menu and in **Display** of Sub Review, on by default and remembered. Off hides Original STT, Romanized and English STT on signs in Detailed, Compact, Classic, Gallery and **Frame & Subtitle**, and changes no transcript.
- Detailed and Compact rows resize as speech hides and returns, including rows reused after scrolling. Classic keeps its rows at their fixed height while its editor updates.

Status: done

### S-168 Keep the Karaoke preview in sight (`21d`)

As a typesetter, I can watch the design while I browse effects, edit lyrics and adjust the timing of a line.

- One video viewport and one Design Preview stay above **Lyrics**, **Style** and **Lines**. Each window remembers its section. A short window shows a compact preview and a full row of tiles at 880 × 560.
- Each section has one vertical scroll view. Preset cards and Customize tiles scroll with Style. Option pictures stay still while the gallery scrolls.
- Search results, **Customize This Preset** and timing commands open the section that owns their destination before scrolling. Changing sections keeps typed text and the loaded video.
- Hosted checks cover 880 × 560 and 1160 × 760, jumps, edits and the live viewport. At 20o, run both scroll measurements with `APP_SNAPSHOT_PAGES=stt-scroll,karaoke-scroll`.

Status: done

### S-169 Read `bfloat16` MLX outputs cleanly in karaoke alignment and vocal separation (`21e`)

As a karaoke typesetter, I can run `Qwen3-ForcedAligner-0.6B-bf16` and other `bfloat16` MLX audio models without NumPy buffer conversion errors.

- One shared helper (`mlx_to_numpy_float32` in `memory.py`) casts non-`float32` MLX arrays to `mx.float32` and evaluates them on-device before copying into a `float32` NumPy array, while passing plain NumPy arrays through directly.
- `align_slice_with_qwen3`, `align_slice_with_mms` (`karaoke.py`), and `ola_separate_stereo` (`bs_roformer.py`, shared by BS-RoFormer and Mel-RoFormer vocal separation) all convert MLX model outputs through this helper.
- Worker tests cover the cast-before-NumPy contract, real `mx.bfloat16` outputs on Qwen3 alignment, MMS alignment, and vocal separation, and a real spoken line through `Qwen3-ForcedAligner-0.6B-bf16` when installed.

Status: done

### S-170 Keep Karaoke Design Preview framed around the full line and steady in text size (`21f`)

As a karaoke typesetter, I can see the full line without start/end clipping across every video width, without stale scroll-zoom surviving a resize, and without letters shrinking when **Rising Gauge** or a **Line Scene** is active.

- `KaraokeBackdropFilm` frames a song line around its full resting text box (`KaraokeEngine.restingScript` via a single static libass raster pass that preserves vertical columns and dual-row lane placement without motion, departure, arrival, particles, neighbors, or scene graphics) instead of a single midpoint bitmap, preventing start/end cutoff at every video width including 50% full size for effects like **Departing Souls**, arrivals, pop-offs, and transitions.
- `KaraokeDesignLoopView` resets `VideoZoom` cleanly on stage and window resize (both viewport geometry changes and window size changes in `KaraokePage`) so stale scroll-zoom never leaves the preview cropped while keeping pinch/pan/reset zoom on both viewports intact.
- `KaraokePreviewSample` keeps font size `60` (version `23`) and `KaraokeBackdropFilm` keeps steady `.sample` and `.song` framing when **Rising Gauge** or **Line Scenes** are active, letting wide scene graphics extend cleanly past the preview edges while exported `.ass` scripts and font sizes remain byte-for-byte identical.

Status: done

### S-171 Independent Bouncing Guide vs. Syllable Fill, Guide Icon None tile, and separated Pop-Off choices (`21g`)

As a karaoke typesetter, I can turn a bouncing guide on, change its icon/path/trail, or turn it off without losing my chosen **Syllable Fill**, and I can pick **Float Up** or another Pop-Off motion without forcing a stationary copy to stay behind.

- `KaraokeAnimation.hasGuide` decouples the bouncing guide from `fillEffect` (`Syllable Fill`), so enabling, changing, or disabling a guide, guide icon, movement, trail, or bounce impact never overwrites or resets **Syllable Fill** (Sweep, Instant, Gradient, etc.).
- **Guide Icon** adds a **None** tile. Clicking **None**—or clicking the active **Classic Ball** or **Guide Icon** tile a second time (`21c`)—turns the bouncing guide off completely while keeping **Syllable Fill** intact.
- **Pop-Off & Fall** separates **What Leaves** (**None**, **Letters Leave**, **Copy Leaves**) from **How It Moves** (**Arc Drop**, **Straight Down**, **Wind**, **Shrink & Tumble**, **3D Flip**, **Float Up**). Picking any Pop-Off motion like **Float Up** defaults to **Letters Leave** (`PopOffStructure.detachOnly`) unless **Copy Leaves** is explicitly selected, preserving `21c` click-again-to-deselect, no-autoplay, atomic `⌘Z` undo, `CueLockFlags.text` guards, and `21f` resting-line preview framing.
- Legacy projects, `.zgmfx` bundles, `.stts` archives, `.gatx` presets, and all 619 curated presets that encoded a bouncing guide through legacy `fillEffect == .bouncingBallGuide` decode and migrate cleanly to `hasGuide == true`, keeping 619-preset export parity and byte-identical non-karaoke golden `ASSExporter` output.

Status: done

### S-172 Flash-style guide trails that stay strictly behind the bouncing guide across all 95 trails (`21h`)

As a karaoke typesetter, every bouncing guide trail flows strictly behind the moving guide like a Flash-style comet wake—brightest right behind the guide, fading cleanly toward a ~1-hop tail, and catching up cleanly on landing—without ever leaking ahead of the guide on straight arcs, high bounces, vertical drops, or looping/reversing paths.

- `KaraokeGuideTrailMotion` adds shared Flash-style timing (`KaraokeGuideTrailTiming`: ~0.88-hop flight tail with monotonic post-landing catch-up that clears cleanly within ~200 ms), reversal/drop-preserving path segmentation (`KaraokeGuideHopArc.trailSegments`), trailing-only particle drift (`trailingDrift`), and `\fad(0, lifeMs)` + exact leading-edge rectangular `\clip` emitters (`trailingSegmentEvent`, `trailingStampEvent`, `landingMarkerEvent`) that stay 100% legal under `PlayerRules`.
- All 95 active guide trails (`15` classic in `KaraokeGuideTracks`, `44` general `R1`–`R44` in `KaraokeGuideTrailsGeneral`, `36` stylized `R45`–`R80` in `KaraokeGuideTrailsStylized`, plus `R1`/`R53` guide-clone afterimages and grounded baseline math in `KaraokeGuideTrailShapes`) stay strictly behind the guide at early, mid-hop, and pre-landing timestamps in both horizontal rows and vertical columns, with **Neon Laser Sightline** showing its target reticle strictly upon landing (`startCs == hop.endCs`).
- Preserves `KaraokeEventBudget.hardEventCeiling` (`5,000`), `KaraokeParticleLayer.maxPerSyllable` (`12`), and heavy dual-guide headroom (`< 1,500` events on standard showcase lines), bumps `KaraokePreviewSample.version` to `24` so cached trail preview tiles refresh, and changes ONLY the `118` curated presets with an active guide trail while keeping all `501` non-trail presets and all non-karaoke golden `ASSExporter` fixtures 100% byte-identical.

Status: done

### S-173 Particles, sparks, bokeh, bubbles and landing debris behind the text and its glow (`21i`)

As a karaoke typesetter, whatever flies loosely around a line stays behind its letters and their glow, so the lyrics are readable in every effect, and only what is meant to cross the letters does so.

- `KaraokeLayerOrder` is the one place that says what is above what: stage (0: backdrops, Line Scenes, large shapes behind a syllable), particles (1), then every text with its glow, translation, Romaji, Japanese and ruby, then the sung syllable and the trail of the guide, then the guide and effects that cross the letters. A line with particles moves all of its texts up, and in a file, a page or a Song Block all lines move together.
- Loose bits of every emitter are on that layer: `KaraokeParticleLayer`, bounce impacts, pollen, food, animal and themed effects, signature, elemental, creative and iconic effects, sung effects, whole-line transitions, handoffs and the moving drawings of a guide, in rows and columns. An effect that draws both puts each part where it belongs.
- Blades, beams, bolts, fists, props, words, the two strokes of **Manga Cross-Glint Flash**, the guide with its `S-172` trail, and smoke or scenery that covers a line to hide a change stay in front.
- Of the 619 curated presets, `290` changed, in layer numbers only. The other `329`, all preset definitions and every file without karaoke are the same byte for byte. `KaraokePreviewSample.version` is `25`, and the limits of 12 particles for a syllable and 5,000 events for a line are what they were.

Status: done

### S-174 One progress bar for long jobs on every page (`21j`)

I can keep editing while a job runs, see what it is doing from any page, and stop just that job.

- The window reserves 32 pt at the bottom, including in Theater QC. **Ready** occupies the same space as a running job. Song and noise notices appear above it.
- The bar shows the episode, step, available percentage and time left. Click the job to return to its page or the count to see the queue. Each episode in a batch has its own **Stop**. **Pause** and **Resume** stay in Capture & Queue.
- A local model wait names the job holding the model. A failed job keeps its message and **Details** until **Dismiss**, even as the queue continues.
- The activity center coalesces updates to 10 Hz. The pages do not observe progress. Cue timing excludes model warmup and a resumed stage keeps the fraction it reached. Sheets keep their own progress controls.

Status: done

### S-175 Keep review details in ASS exports (`21k`)

I can keep my review work in the subtitle file or choose **Clean Copy** before sharing it.

- The Export sheet includes hidden `Comment:` lines by default. **Clean Copy** is off initially and remembered for each Show Preset. It leaves existing quality, sign and Romaji notes alone.
- `mls:file` records the format and app versions, source language and track. `mls:stt`, `mls:romaji` and `mls:ai` hold nonempty text. The Name field links each comment to its cue UUID, even when several lines share a start time.
- `mls:data` keeps tags, sign notes, locks, approvals, edits, bookmarks, speakers, frame edges and karaoke timing and style. The Kit reader matches every emitted dialogue event by time, style and text hash, counting duplicates even after reordering. It rejects malformed, oversized and incomplete records.
- Kit callers opt in explicitly. SRT and WebVTT carry no review comments. Save a `.zgmfx` project for those formats.

Status: done

### S-176 Start or replace work in Sub Review from an existing subtitle file (`21l`)

I can drop or open an existing `.ass`, `.ssa`, `.srt`, or `.vtt` file directly in Sub Review to start a video-optional episode or replace lines in the open episode without losing styles, signs, `\k` tags, override/fx rows, headers, or `21k` `mls:` review data.

- Dropping a single subtitle file onto Sub Review (or choosing **File ▸ Import Subtitles…**) opens it in Sub Review instead of Timing Fixer, while Timing Fixer drop routing stays intact everywhere else.
- When no episode is open, import creates a video-optional episode directly; a companion video dropped alongside or attached later binds cleanly for playback and Audio STT cross-checking.
- When an episode is already open, a confirmation sheet offers **Replace Lines** (one atomic `⌘Z` step displaying exact locked and approved line counts before confirming), **New Episode**, or **Compare** (Sub Compare).
- `SubtitleImportEngine` parses `.ass`/`.ssa` losslessly via `KaraokeScriptEvent`, `ImportedASSHeader`, `ImportedASSCueState`, and `ASSNonDialoguePackage` (`assStyleMerge`), with strict off-main-thread bounds on file size, line length, event count, and metadata payloads. Unedited imported lines export back without loss.
- `ASSReviewMetadata.readForImport` restores `mls:` review metadata by exact `(start, end, style, textHash)` first and timestamp overlap + text similarity second: external text or timing edits win and drop stale approval flags per dimension; intact animated karaoke cues restore as one line (including `leadCs`, independent `hasGuide`, and `PopOffFallConfig`) while externally modified ones stay raw lines and are noted in the dismissible Sub Review import summary; unmatched `mls:` entries are counted and never guessed onto unrelated cues.
- Imported lines feed Stage 1.5 and Stage 2.5 (`Stage15TranscriptCoverage`), Stage 1 and Stage 2 never overwrite imported lines without confirmation, async progress routes through `ActivityCenter` with zero progress state on `AppModel`, and all new SwiftData retention properties are optional with `nil` defaults.

Status: done

### S-177 Unified Songs section in Presets & Glossary and a Fix OP/ED workflow (`21m`)

I can manage every opening and ending of a show in one **Songs** section under **Presets & Glossary**, save an episode's OP or ED with its karaoke timing and effects into the show's Songs library, and run **Fix OP/ED** with a full change preview and single-step `⌘Z` undo.

- Built directly on `ShowSeries` and `ThemeSlot` (`OP1`, `ED2`, etc.) with no parallel competing storage system and no 10th sidebar tab: each song consolidates title, episode range, Japanese/Romaji/English lyrics, relative line offsets, cue tags, optional `AcousticThemeSignature`, optional `ShowSongKaraokeBundle` (centisecond syllable timings, `KaraokeLine.leadCs`, `KaraokeStyle`, `KaraokeAnimation` preserving `21g` independent `hasGuide` and `PopOffFallConfig`, and `ImportedKaraokeBlock` Song Block), and local `.ass` chapter automation templates (`songTemplateASSPathsJSON` optional with a `nil` default).
- All existing `SeasonThemeTemplate`, `SeasonSongMarks`, `ThemeLyrics`, `AcousticThemeSignature`, `.ass` chapter templates, and episode Song Block data surface inside **Songs** with zero data loss and idempotent consolidation; legacy projects, `.zgmfx` bundles, and `.stts` archives (including `21l` imported-subtitle fields) open cleanly and existing `.ass` chapter automation templates keep working on export.
- **Save to Songs** on both the Karaoke page (toolbar and Song Block cards) and Sub Review stores an episode's OP or ED into the show's Songs library, shows a clear field- and line-level diff preview before overwriting an occupied `ThemeSlot`, and protects existing saved karaoke timing/effects from automatic lyric sync (`syncSeasonThemes`, `refreshSeasonThemes`, `fixThemeLyrics`).
- **Fix OP/ED** in both Sub Review and **Songs** matches by lyrics first and then by chapter (audio matching arrives in `21n`), shows a categorized preview of lines to correct, add, remove, and leave untouched (strictly preserving `CueLockFlags.text`/`.timing` locked lines, signs, and overlapping dialogue), allows live start-offset adjustment in the preview, includes a separate **With Karaoke** checkbox OFF by default, reuses `SeasonThemeTemplateEngine.plan` and `carried(_:toStartMs:offsetMs:)` with whole-centisecond precision, routes async progress strictly through `ActivityCenter` with UI state off `Models.swift`, and applies atomically in one `⌘Z` step.

Status: done

### S-178 Recognize saved songs by audio (~10 ms fine alignment), match shortened/extended versions, and support per-song Apply Automatically (`21n`)

I can automatically recognize saved openings and endings by audio after extraction with sub-frame (`<= 10 ms`) fine alignment, repair shortened/TV-cut or extended openings by matched sections, and opt specific songs into automatic karaoke apply.

- **Save to Songs** automatically captures and stores the full `ShowSongAudioSignature` (coarse `AcousticThemeFingerprint` + compact 8 kHz bandlimited `ShowSongFineAudioReference` anchor snippets + `lyricOriginOffsetMs`) off the main thread when episode audio is available; songs in **Presets & Glossary → Songs** without an audio signature show an inline **Add Audio** menu to capture from the active episode or a chosen media/audio file in one `⌘Z` step.
- `ShowSongAudioMatcher` and `ShowSongFixEngine` upgrade **Fix OP/ED** to match by **audio first**, then lyrics, then chapter, displaying the matching method, confidence, and explicit **Exact** vs. **Approximate** precision. Second-pass `vDSP_conv` normalized cross-correlation around each coarse 64 ms hit targets `<= 10 ms` accuracy across shifted starts, gain differences, and speech overlays, falling back to the coarse offset labeled **Approximate** whenever fine correlation is low-confidence, ambiguous, or absent.
- Shortened/TV-cut and extended openings match in sections with monotonic section-offset consistency (`AcousticEpisodeIndex` single-pass episode indexing); **Fix OP/ED** places only lines belonging to matched sections (with whole-centisecond snapping for karaoke timings and `leadCs`) and lists unmatched/omitted sections clearly in the preview.
- Post-extraction background detection scans eligible show songs off `@MainActor` with cooperative cancellation, decoding episode audio at most once and reporting strictly through `ActivityCenter` (`21j`) with zero progress state on `Models.swift`. Master **Auto-Apply Season OP/ED** gates automatic apply: high-confidence **Exact** matches auto-apply lyrics/translation/timings (plus saved karaoke when the song's migration-safe optional default-`false` **Apply Automatically** switch is ON; otherwise offering a one-click **Add Karaoke** button on the confirmation banner), while weaker/Approximate matches or master-OFF runs surface a non-intrusive **Review / Dismiss** banner stacked above `ActivityBar` alongside `SeasonSongNotice` and `NoiseNoticeBar`.
- Locked lines (`CueLockFlags.text`/`.timing`), signs, overlapping dialogue, and manually tagged/timed song spans are never touched; every auto-apply, banner **Add Karaoke**, and banner **Undo** runs atomically via `inOneUndoStep` (capturing pre-apply `ZGMFXKaraokeState` before `setKaraokeSongs`), restoring cues, Song Blocks, and `ZGMFXKaraokeState`.

Status: done

### S-179 Benchmark karaoke alignment against ten real songs (`21o`)

I can run the [local benchmark](karaoke-bench.md) to compare six alignment setups against the original syllable splits, check sync on vocals, and measure timing errors, rejection quality, false accepts and sensitivity to shifted cues. The corpus stays outside the repository. App, Kit and worker behavior is unchanged.

Status: done

### S-180 Fast and safe syllable timing with one model load per song (`21p`)

I can time a song in Karaoke, Sub Review or Align & Synthesize with one aligner load. I see progress for each line and can undo the finished lines together, even after Stop or a worker failure. Rejected lines keep earlier timing that still fits. A final sung syllable within 400 ms of a real cue end lasts to that end.

MMS handles mixed Japanese songs line by line on the raw mix by default. Explicit Qwen3 and vocal isolation choices stay in effect. Isolation uses a finished episode voice or cuts the selected songs at gaps over ten seconds.

Status: done

### S-181 Whole-song timing for pasted lyrics, per-line retry menu, and jump to suspect & overlapping lines (`21q`)

I can time unlinked pasted lyrics without cue times on the Karaoke page via a single whole-song MMS CTC forced-alignment pass across the song span (falling back to full clip bounds when unset), deriving non-overlapping line bounds and syllable spans while linked Karaoke lines and Sub Review cues stay pinned on the `21p` per-line path.

I can retry timing on any Karaoke line or Sub Review cue selection via the compact **Retry Timing** menu (**Retry Line**, **Retry with MMS 300M Karaoke** / **Retry with Qwen3 ForcedAligner**, **Retry on Isolated Vocals** / **Retry on Raw Mix**) or click **Retry Failed Lines** on the Karaoke timing warning banner without changing saved global pipeline settings. Every retry respects timing locks, preserves earlier aligned/tapped/imported/hand-edited timing on failure, runs in one atomic `⌘Z` step, and reports progress strictly through `ActivityCenter`.

I see line-level **Overlap** and **Suspect** flags (never noisy per-syllable tinting) stored strictly in transient UI state, including single low-confidence outlier words ("Check lyrics or reading"), with a compact **Suspect Lines** jump bar (**Previous**, **Next Suspect**, **Mark Reviewed**) in Karaoke **Lines** and Sub Review when karaoke timing is active.

Status: done

### S-182 Stage 1 Apple Vision OCR accuracy upgrades and zero-recall-risk speedups (`21r`)

I get cleaner, faster Stage 1 Apple Vision OCR across hardsubs, bitmap tracks, signs, and dual-zone videos without losing cue recall or invalidating cached Stage 1 results when I edit my Show Glossary.

- **Confirmed Glossary `customWords` (Zero Cache Churn)**: Both `Stage1Runner` and `Stage1BitmapRunner` pass confirmed Show Glossary entries and confirmed Character Sheet names (excluding unconfirmed `S-163` guesses / OCR memory) into `VNRecognizeTextRequest.customWords` (deduplicated, trimmed, capped). `StageCacheManager` keeps glossary contents strictly out of Stage 1 fingerprints so glossary edits during Sub Review never mark Stage 1 stale.
- **Decoupled Subtitle OCR Language & Bitmap/Sign Alignment**: `ShowPreset` adds an optional, `nil`-defaulting **Subtitle OCR Language** (`Auto`, `English / Latin`, `Japanese`, `Bilingual (EN + JA)`, `Chinese (Simplified)`, `Chinese (Traditional)`, `Korean`, `European / Latin`) so spoken `jpn` audio no longer biases English hardsubs. Only an explicit non-`Auto` value enters the Stage 1 cache fingerprint. `Stage1BitmapRunner` passes the selected PGS/VobSub track's language (falling back to the preset OCR language) instead of hardcoding `en-US`, and `Stage1SignScan` aligns Vision language hints with `stage1TypesetScriptFilter`.
- **Row-Overlap Grouping, Padding, Matte/Upscale, Adaptive Min Height & Revision 3**: Relative vertical-overlap row grouping (`overlapY > 0.5 * min(h1, h2)`) joins same-row fragments with `" "` and distinct rows with `"\n"`. Hardsub crops receive 24 px edge-replicated padding with exact normalized box remapping back into unpadded coordinates; transparent bitmap PNGs are composited onto a contrasting matte, padded 24 px, and upscaled 2× when shorter than 200 px; `minimumTextHeight` scales adaptively (~11 px glyph height) across short and tall crops; and `VNRecognizeTextRequestRevision3` is pinned while keeping `VisionTextRecovery` CPU fallback intact.
- **`topCandidates(3)` Reranking, Conditional Contrast 2nd Pass & Full-Buffer Diff**: Uncertain reads (`confidence < 0.85` or doubtful words) rerank `topCandidates(3)` toward confirmed glossary matches and lower `SubtitleNoiseFilter.misreadWordCount`. In `refineAndCompositeCue`, only empty, `< 0.70`-confidence, or doubtful temporal-median reads run one conditional second Vision pass on a gentle stroke-contrast-enhanced image (continuous stretch + unsharp mask + `SubtitleStrokeTemplate` neutral-gray attenuation, never binary thresholding) without overwriting the saved clean crop. `areFramesNearlyIdentical` uses vectorized `Accelerate` (`vDSP`) full-buffer diffing so small punctuation changes cannot slip between stride samples.
- **Zero-Recall-Risk Speedups**: `Stage1BitmapRunner` runs 4-way bounded parallel OCR (`Stage1Runner.accurateReads`) preserving deterministic cue order and `ActivityCenter` progress/cancellation; `Stage1TimingPass.alignTiming` passes merged cue-bracket `ranges:`; dual-zone videos (`hasTopZone == true`) decode once per pass for both scan and timing; and `extractBatchedCueCrops` batches cue crop extraction (12 cues per FFmpeg call with single `-ss` before each `-i`).

Status: done

### S-183 Cross-language Foreign Reference Track for Guided Stage 1 OCR, Metadata/Sign/Karaoke Transfer, and Targeted Relay Rescue (`21s`)

I can attach an optional foreign-language subtitle file (`.ass`, `.ssa`, `.srt`, `.vtt`) with a constant **Time Offset (`ms`)** before Stage 1 extraction for both Hardsub and Bitmap (PGS/VobSub) jobs to accelerate scanning, transfer structural metadata, signs, and Romaji `\k` karaoke, detect dropped or truncated OCR lines, and rescue individual lines via `S-081`.

- **Attach Foreign Reference Sub & Off-Main Parsing**: Compact picker and drag-and-drop control in Capture & Queue and Bitmap Subs parses off `@MainActor` through `SubtitleImportEngine` (32 MB / 100k events / binary-NUL bounds), stores optional `nil`-defaulting job metadata (`ExtractionJob.foreignReferenceConfigJSON`, `.stts` archive compatible), and keeps all transient parse/probe/fill UI state off `Models.swift` inside `CaptureQueuePipelineController`.
- **Guided Hardsub Stage 1 Modes & Pre-OCR Sync Probe**: Defaults to **Windowed Scan (Hardsub Timing)** (expanding offset-adjusted foreign dialogue cues by `±1.0 s`, clamped to video duration, and passing merged `ranges:` into both `Stage1Runner` scan and `Stage1TimingPass`) plus **Exact Timing Overlay (Fastest)** (skipping full-episode scanning and `Stage1TimingPass`, running a Pre-OCR Sync Probe on 8–10 evenly spread cues with a warning sheet offering **Adjust Offset**, **Switch to Windowed Scan**, or **Continue Anyway** when `> 30%` return blank OCR, then sampling 3-frame `[start + 20%, mid, end - 20%]` temporal medians via `21r` batched `compositeCrop` + Vision, deduplicating consecutive identical OCR reads while preserving empty-OCR cues flagged) and **Off / Metadata Only**. All progress and cancellation route strictly through `ActivityCenter`.
- **Structural Metadata, Positioned Signs, Romaji `\k` Karaoke & Proper-Noun Hinting**: `ForeignReferenceGuideEngine` classifies events into Dialogue, Signs (`Sign`/`Title`/`Note` styles or `\pos`/`\move`/`\org`), and Japanese Romaji `\k`/`\kf`/`\ko`/`\K` Karaoke (excluding Signs and Karaoke from dialogue OCR). Transfers `Actor`, `\i1`, and `\an8` onto Hardsub and Bitmap cues (respecting `CueLockFlags.text`/`.timing`), optionally imports positioned `.ass` signs with original coordinates/styles/timings, optionally harvests Romaji `\k` lines and song span while preserving `21p` timing-source protection, and optionally extracts repeated Latin proper nouns into run-only `customWords` without mutating Show Glossary or breaking `21r` zero-glossary cache churn.
- **Empty/Truncated OCR Detection & One-Click Fill from Foreign Sub**: Optional `nil`-defaulting `SubtitleCue.foreignReferenceText` round-trips through `.stts` archives and opt-in `ASSReviewMetadata` `mls:data` with zero local path leakage while keeping Clean Copy and default-OFF `SubtitleExporter` fixtures 100% byte-identical. Sub Review flags empty or `< 30%` truncated reads on multi-word foreign lines, shows subtle foreign context when selected or flagged, and provides one-click **Fill from Foreign Sub** via `S-081` (`SubtitleRelayTranslationEngine`) in one atomic `⌘Z` step respecting `CueLockFlags.text`.

Status: done

### S-184 Pre-gate test reconciliation and Release glossary performance (`21t`)

Before the `20o` release gate, I can run the Swift suites against scratch stores and run the worker suite without changing my installed models or packages.

- Karaoke tests exercise all 619 curated presets, independent guides, live trails, two-line handoffs, explicit high-cost Pop-Off effects and the current Customizer galleries. Render checks still compare pixels and the export fixtures are unchanged.
- The app keeps automatic restoration off for scratch launches. Tests can explicitly restore a temporary comparison, use isolated preferences and read their own audio fixtures. The worker reports download progress independently on each retry.
- Glossary suggestions reuse normalized letters, compute OCR costs with three rows and rank only spellings inside the existing cutoff. On an M1 Pro, the median of five Release runs fell from 5,005.190042 ms to 147.650541 ms. Each run built a fresh resolver for 120 synthetic glossary entries and checked 90 distinct one-letter misreads. All 90 ordered suggestion lists matched byte for byte.

Status: done

### S-185 120 Hz lists, galleries and typing, and layout checker fixes

I can scroll, flick and type in every workspace of the current `1.2.0` app without the main thread holding up a 120 Hz frame.

- Karaoke Library and Customize show tiles of native layers and keep only the visible ones. A native status item with a popover replaces the `MenuBarExtra` that drew itself again with every progress report.
- Sub Compare reuses its rows, and the approval controls of a line never lie over its suggestions. Classic rows, resting text boxes, times and the transcripts of the Table are pictures drawn in the background. They follow the accent color and the appearance at once, and VoiceOver reads their text.
- Typing in Classic uses TextKit 1, looks for mistakes at a pause and leaves the other rows alone.
- `stt-scroll` stops within the length of the list, `workspace-scroll` covers all nine workspaces with Activity Bar updates, and the layout checker tells complete progress messages from cut ones.
- The final measurement of every list at 120 Hz, the release builds and the packages are still open and belong to the `20o` release gate, after `21u`.

Status: done

### S-186 Pre-release data integrity and v1.2.0 migration (`21u`)

I can restore a project as a separate copy, rerun extraction and import subtitles without losing edits or changing another episode.

- Stage 1 checks the original lines and document before replacement, respects locks, and discards conflicting cache results. Undo restores the lines and imported document together. Subtitle import also restores the previous media.
- Automatic Romaji import preserves drafts and prior timing. Exact Overlay keeps speakers and pauses separate. Song carryover preserves local consent, and full bundle import keeps fine alignment.
- Shared projects keep relink information without local paths. Review import validates nested times, bounds matching work and clears stale approvals after external edits.
- Song slots and karaoke rendering reject unsafe inputs. A populated on-disk 1.2.0 fixture migrates and reopens with all eleven defaults and no recovery.

Status: done

### S-187 Late, partial and foreign results never replace good ones (`21v`)

I can stop a run, edit a line or switch the episode while something works, and what I have stays as it is.

- Karaoke estimates never replace locked, aligned or hand-made timing. A stopped retry keeps the lines that it finished, but not over a tap or a divider that was moved meanwhile.
- **Fill from Foreign Sub**, song detection and AI Drafts belong to one run. A late, stopped or replaced run writes nothing, an ending never touches an opening on the Karaoke page, and Undo of a song banner takes back only what it applied.
- Stage 1 rejects a scan whose `ffmpeg` failed and flags bitmap lines without an image. Stage 2.5 gives answered lines to the episode and publishes only complete results to the cache.
- An AI Draft needs one answer for each line, and a retry never replaces a more complete answer.
- Previews read only valid PCM of limited length, and Stop ends their `ffmpeg`.
- The worker reads sound and models only from folders that the app trusts, through private copies of at most 2 GiB, and frees the memory of MLX after an error too.
- Rows that scroll by get no help, pointer or hover work until 150 ms after the list rests.

Status: done

### S-188 Final `v1.3.0` release gate and version bump (`20o`)

I can install one checked `1.3.0` build whose app, command line tool, README and disk image all name the same version.

- The app, `mls-cli` and the versions written into archives and `.zgmfx` bundles say `1.3.0`. Version `1.2.0` was never published, so `1.3.0` follows `1.1.0`.
- **Frame & Subtitle** measures the whole window again, with the Activity Bar, so the sheet is as large as before the bar came.
- An `.stts` archive keeps lines such as `Alert:\NRun!` and `/whispers/`, web addresses and the code of karaoke templates. Since `21u` it took them for file paths and saved them empty. The fields for files keep only names, and folders such as `/Users`, `/Volumes` and `~/Movies` are still removed from all text.
- The test of the hardsub handoff no longer replaces an edited episode and checks that Stage 1 refuses it. Fast Vision has a test of its own. The Activity Bar tests wait for a state and not for a fixed time.
- The self-test gives its worker the same trusted folders as the app, which Stage 1.5 needs since `21v`.
- 2,718 Swift tests (2,716 passed, 2 picture generators skipped), 480 worker tests (1 more skipped without its local model) and 180 self-test checks pass, and the installed app and the disk image are built from this version.
- 179 layouts of all pages pass, and 82 more of Karaoke at 880 × 560, of Classic and of the video views. **Frame & Subtitle** has the right size for 4:3 video.
- All 63 measurements at 120 Hz stay below 8.33 ms (p95) in one pass of the Release build: 7.59 ms at most, 6.33 ms in the median. Timing Fixer and AI Drafts had nothing to scroll and count for the Activity Bar only.

Status: done

### S-189 Delta audit P1 fixes (`20q`)

I can share an episode without its folders, keep every line that only looks like one, and trust that what I just typed is what the next window shows.

- The worker makes the output folder of speech recognition and of re-extraction only inside the folders that the app trusts, and checks it before anything is written. A folder that the worker made itself still works.
- Review comments in `.ass` files keep `Note:\N…`, `/whispers/`, `../..`, `Room:204`, public web addresses and karaoke styles that contain them. They follow the same rules for local folders as an `.stts` archive, and still lose relative folders, file servers, addresses of this Mac or its network, and named secrets.
- An `.stts` archive also loses `~/Anime/…` and any other folder in the home folder, `C:\NewFolder\…`, `C:\Home\…` and `D:\NAS\…`. Fonts in the export history keep only their file names, wherever they were.
- **Split Cue** shows the letters that were typed in a row of Classic a moment before.
- Hover and help come back in a list when AppKit leaves out the end of a scrolling: at once when the window or the app loses focus, otherwise 0.75 s after the last step.

Status: done

### S-190 Keep Sub Review and Karaoke in sync (`20r`)

I can correct an opening or ending in Sub Review, align it in Karaoke and see one styled performance in the preview and export.

- MMS retries a weak line shorter than two seconds once with 500 ms of audio on each side. It keeps the cue bounds, requires at least 25% confidence and accepts the retry only when every syllable has a positive span.
- A linked song follows edits to its source cues and paired translations. Other lyrics, timing locks and compatible syllable timings survive the edit and reopening the episode.
- **Include Karaoke** preserves covered episode cues as ASS comments with their review data. Sub Review and Theater QC use the same coverage rules. Without the merged song, the episode keeps its original dialogue.

Status: done

### S-191 Read, type and watch with fewer steps (`20s`)

I can compare a subtitle with burned-in text, type into a line with one click, and watch any episode in Theater QC.

- **Overlay** or **Bands** in **Frame & Subtitle** is saved. **Bands** shows the line above or below a smaller picture and nothing on the video. The sheet and the picture area keep their sizes.
- One click on the text of a **Classic** row selects the line and puts the cursor there. A click left of the text, `⌘`, `⇧`, a drag and a line with locked text work as before.
- **Theater QC** opens every episode with a video, also one without lines, from the toolbar, the View menu and `⌘K` in every workspace. On the Karaoke page it opens the episode of the song.

Status: done

### S-192 Style each song and follow the video (`20t`)

I can time and style each opening, ending and insert song separately, then watch and export them together.

- **Song Track** keeps lyrics, translation, timing, beat grid, cue links and styling together. I can add, rename, duplicate and delete songs with one undo step. Importing OP or ED cues finds their song or creates one.
- The Karaoke player, Sub Review, Theater QC and **Include Karaoke** share the same songs. Covered unstyled cues stay as ASS comments. A single rendered song keeps the original style names.
- A Romaji-only lyric appears once. Joined words and punctuation keep their spacing. Accepted MMS lines below 30% get the low-confidence warning.
- **Design Preview** follows playback, then returns to its own loop. Either divider can enlarge the video up to 760 pt when the window has room.

Status: done

### S-193 See a design at once (`22a`)

I can try presets, colors and lines on the Karaoke page, or play the song, and **Design Preview** follows without stuttering.

- Up to four parts of a preview are drawn side by side and put together in order. All 619 built-in presets give the same pictures as before, picture for picture. The first look at a change has 32 pictures, 768 pixels wide.
- The lines beside the one in view are drawn only for a choreography or a **Line Scene**. Where a line is at rest is looked for once, also for other presets and colors.
- The sharp preview is as wide as the view needs. Zooming in draws it with up to 1,920 pixels.
- The last eight previews stay in memory, up to 96 MB, and are back at once. While the video plays, the next line is drawn ahead. A pause, another design, another song or leaving the page ends that.
- The video looks for the fonts of a karaoke script again only when the script has other fonts or the video changes.

Status: done

### S-194 Nothing is lost or guessed at without a word (`22b`)

I can bring in files, archive a project and work on karaoke, and the app says when it had to guess, cuts no line short and writes only where it may.

- A `.vtt` file has to be valid UTF-8, or it is refused. An `.srt`, `.ass` or `.ssa` file that is not comes in as Latin-1, and the summary of the import says so. An `.srt` or `.vtt` cue with more text than allowed is refused with its line number, not cut.
- A line that is still a draft of Stage 1 is one again when its project comes back from an archive. Older archives open as before.
- On the Karaoke page the checkmark of a chosen tile has the current accent. No tile stays highlighted when a search changes the tiles below the pointer, or when the window or the app is no longer in front.
- A new Romaji syllable in a line with Romaji only changes the whole line, so no second lane comes back. A saved project always opens the song that is chosen in it.
- **Design Preview** draws another design at once and does not wait for the pause before the sharp film.
- Every command of the worker that writes files checks its folder first: only the folders of the app and temporary ones, and never through a symbolic link. A private copy that fails leaves no part of a file behind.

Status: done

### S-195 Uika model-independent karaoke alignment, wave 1 (`22c`)

I can correct how a syllable sounds or where a line starts and retry just the part of the song that needs work.

- Whole-song MMS uses overlapping windows for audio longer than 90 seconds. Shorter slices and slices of exactly 90 seconds keep their single pass.
- A **Suspect** line tells me when a syllable fell outside its cue. **Expand Bounds & Retry** uses up to 350 ms of free space on either side. A successful retry updates the line and its unlocked cues together in one `⌘Z` step.
- **Align from Playhead** and **Align from Here** leave earlier lines, their review flags and locked timing alone.
- I can give a syllable its own **Sung Reading**, including a number the aligner could not time. The reading stays with the project. It never changes the displayed lyrics or ASS text.

Status: done

### S-196 Uika model-independent karaoke alignment, wave 2 (`22d`)

Pasted songs are timed more exactly, and I can let the app follow long last notes and try weak lines again on the voice alone.

- A pasted song is aligned as a whole first. Each line is then aligned once more on its own sound. The app keeps that result only when it is better, and lines never overlap.
- **Detect Held Note Endings** follows the last note of each line until the voice drops or something new starts, for up to 1.2 seconds. It never runs past the cue or into the next line.
- **Retry Weak Lines on Isolated Vocals** aligns every line on the raw mix first. Only lines with an error, low confidence or collapsed syllables are tried again on their isolated voice, and the better result stays. Without a weak line no separator is loaded.
- SubRoformer cannot do the retry, because it runs in the app and not in the worker. Without another separator the lines stay on the raw mix, and the app says so.
- Both switches are in **Karaoke Pipeline** and off by default. With both off, lines with cues get exactly the same times as before.

Status: done

### S-197 Karaoke lanes for duets and overlapping vocals (`22e`)

When two singers sing at once, I can say who sings which line, so both lines are timed and shown properly.

- The **Lane** menu in the header of a line offers **Single Lane**, **Vocalist A**, **Vocalist B** and **Harmony**. A small pill shows the lane of a line that has one. A change is one `⌘Z` step.
- A pasted song with two or more lanes is aligned lane by lane on the same sound with the same loaded model, so the words of one singer never push those of the other. The results come back in the order of the song.
- Lines in two different lanes may overlap without an **Overlap** flag. Two lines in one lane are flagged as before, and so is a line without a lane that overlaps one with a lane.
- While lines of different lanes overlap, each lane keeps its own row on the video, or its own columns in the vertical layouts. A choreography that already gives lines two rows stays in charge.
- With **Detect Held Note Endings** on, the app no longer fills the gap after the end that was found.
- Songs without lanes get the same times, the same files and the same pictures as before.
- Karaoke that is restored for a file keeps its page as it is, so an open **Vocalists** section no longer closes on its own.

Status: done

### S-198 Find a foreign subtitle offset and recover missed hardsub lines (`22f`)

I can line up a foreign reference with my video and recover isolated dialogue that the first scan missed, without sending anything to an AI service.

- **Auto-Estimate** checks up to six dialogue midpoints in one-second steps within ±15 seconds of **Time Offset**. If a shift improves the result, it checks the two best offsets in 250 ms steps with three frames per cue on up to ten cues. Only a clear improvement changes the saved value.
- In the sync warning, **Auto-Estimate Offset** fills in a suggestion. **Adjust Offset** saves it and repeats the sync check. **Stop** or an inconclusive search leaves the field alone.
- **Windowed Scan** and **Off / Metadata Only** check uncovered dialogue of at least 80 ms before transferring metadata. They skip rescue when more than 40% of dialogue is missing. A new line needs readable Vision text distinct from nearby lines within 600 ms. **Exact Timing Overlay** already reads every reference line.

Status: done

### S-199 Visual Custom Effect Studio (`22g`)

I can build an effect for each sung syllable or the whole line, watch it in **Design Preview** and share it without writing Lua.

- In **Customize → Custom Studio**, start with a blank recipe or one of four templates. Combine a text transform with up to three particle emitters. Undo a slider drag in one step.
- Each animation holds up to four recipes. Loose particles stay below the glow and letters. **In Front** lets **Orbit** and **Wave Across** cross the text. Syllable emitters share 12 particles and the line keeps its 5,000-event limit.
- **Copy JSON**, **Paste JSON** and **Import JSON…** share one recipe at a time, up to 256 KB. Save or share the complete design as a `.gatx` preset. Imports report adjusted settings.

Status: done

### S-200 The same app on a tidier base (`22h`)

I notice nothing. My episodes, presets, exports and shortcuts are what they were, and later versions can change the store and the Export sheet with less risk.

- The store has a version (`MLSSchemaV1`, 1.3.0) and a migration plan without steps (`MLSMigrationPlan`). A store of 1.2.0, or one of 1.3.0 without a version, opens with every row and table as it was, without recovery, and the build before this one still opens it.
- What only lasts while the app runs left `AppModel` for three controllers: `WorkspacePresentationController` (sheets, command palette, pop-out monitor), `SeasonToolsController` (consistency, intelligence, progress, search) and `TheaterQCRuntimeController` (Theater QC and its runs). The old names on `AppModel` still work, and a view is drawn again only for the property that it reads. The players, their registry and their teardown stay on `AppModel`.
- `ExportSession` holds the choices, checks, chapters, results and running tasks of one opening of the Export sheet, so they are tested without a window. `ExportSheetView` only shows them. Closing the sheet cancels everything through `cancelAllTasks()`.

Status: done

### S-201 Fine-timing refinement with Kugiri (`22i`)

I can ask MMS 300M Karaoke to refine syllable starts and held note endings on my Mac.

- **Refine Timing with Kugiri (Stage B)** is off by default. Qwen3 skips it. **Step 4 — Fine-Timing Refinement** offers the optional ~20 MB MLX model and its non-commercial license notice.
- The worker reuses the hidden states of the MMS pass. Cue-linked lines keep their bounds. Each vocal lane keeps its own order, and a predicted release stays where Kugiri heard it.
- The download, scanner and worker check the pinned file. Missing or unusable weights leave MMS timing and vocal separation intact and show a warning. Alignment runs offline.

Status: done

### S-202 Kugiri timing and confidence on real songs (`22j`)

I can refine a batch of linked cues with the surrounding song as context and keep each cue within its original times.

- Kugiri uses fractional frames, ignores punctuation inside Japanese morae and distinguishes uppercase English from vowel interjections. In whole songs, the next refined onset limits a release. Linked cues share one padded cut for audio features, even when a weak line retries on isolated vocals.
- The pinned two-member `refiner-2.safetensors` ran on all ten songs in the [local benchmark](karaoke-bench.md). Across 1,631 syllables the mean song median / p90 fell from 49.50 / 292.40 ms with MMS to 48.40 / 97.87 ms with Kugiri. The shares within 50 / 100 ms rose from 57.33% / 81.17% to 61.24% / 85.72%. Word median fell from 57.50 to 44.05 ms. Kugiri took 4.5585 s/song versus 1.7117 for MMS. MMS may have seen these songs in training.
- Held endings averaged 111.5 ms early by signed song median, compared with 134 ms early for MMS and 97 ms late with Detect Held Notes. Shifting cues by +300 / −300 ms gave Kugiri onset medians of 51.55 / 49.80 ms.
- Preserving weak or collapsed MMS rejection signals cut wrong-lyrics accepts from 66/137 to 0/137 and instrumental accepts from 8/10 to 0/10. All 127 singing lines accepted by MMS stayed accepted. Eight more lines with good refined timing stayed flagged. Peak RSS and active MLX memory for raw Kugiri were 1,754.39 and 3,029.24 MiB.

Status: done

### S-203 Modular karaoke packs and declarative guide effects (`22k`)

I can keep guide movements, trails and Custom Studio recipes in a portable `.mlspack`. A song or shared preset keeps its guide effects even if the pack is removed.

- The Kit reads bounded JSON, skips unreadable items with import notes and clamps values on import and export. Pack files supply no scripts, ASS tags or font glyphs.
- The store scans manifests before loading items, keeps user packs and enabled state in `karaoke_presets/packs/` and indexes private aliases for search. The bundled CC0 **Harbor Lights** pack has three movements, three trails and two recipes.
- Twenty movement profiles and eighteen trail styles follow the same optical contacts, timing, layers and line budget as built-in guides. The 619 curated presets retain their sorted JSON and ASS previews.
- The Pack Shelf, Pack Manager, app search and libass checks follow in `22l`.

Status: done

### S-204 Manage and use karaoke packs (`22l`)

I can review a pack before installing it, find its effects in Customize and share my own Custom Studio recipes.

- **Presets → Manage Packs…** lists bundled and user packs. I can turn either kind on or off, review adjustments before installing a file and delete an installed copy.
- **Pack Movements…**, **Pack Trails…** and **Add from Pack…** filter by theme. Customize searches enabled packs by name, code, group, keyword and private alias. Labels and ASS omit aliases.
- Choosing a guide effect or adding one of up to four recipes takes one undo step and leaves text-locked lines alone. Current Settings shows the chosen movement and trail. **Export Pack…** saves the active recipes. Manage Packs can also export saved recipes when none are active.
- The starter pack is checked in horizontal and vertical libass renders with private fonts, including trail bounds, particle order and the line budget.

Status: done

### S-205 Movement Mega-Pack (`22m`)

I can browse 1,376 original CC0 guide movements by genre or find one by name, code or private alias.

- **Movement Mega-Pack** covers M33–M1412, with four merged entries omitted. The browser shows all 11 original genres under nine theme filters. Only the manifest loads during discovery.
- The guide can follow 20 curves with five companion modes and nine accents. **Plane-Space Bubble** pauses between hops while **Time-Bubble Drift Turn** traces an oval. **Teleport Whistle Ride** sweeps across the line while **Griffon Cliff Drop** plunges into a midair catch.
- Search aliases stay out of labels and ASS. A selection takes one undo step and leaves text-locked lines alone. Turning the pack off hides its movements.
- Kit checks the catalog, player rules and 619 curated presets. App tests inspect and rasterize every curve in horizontal and vertical layouts with private fonts.

Status: done

### S-206 Trail Mega-Pack (`22n`)

I can choose a trail that follows the bouncing guide and find it by name, code, genre or private alias.

- **Trail Mega-Pack** adds 1,361 original CC0 trails from R81–R1444. R434, R1061 and R1130 were merged. The browser keeps 11 genres under nine theme filters and reads only the manifest at discovery.
- The guide leaves ribbons, stamps and particles in 18 styles with 20 stamp shapes. **Soy Sauce Drops** follows the arc while **Soy Sauce Tears** falls and splashes at each landing. Translucent windows, spinning coins, floating cards and popping bubbles each have their own motion.
- Search aliases stay out of labels and ASS. Applying a trail takes one undo step and skips text-locked lines. Disabling the pack hides all its trails.
- Kit checks the catalog, clipping through turns and drops, particle layers and 619 curated presets. App tests inspect and rasterize every style in rows and columns with private fonts.

Status: done

### S-207 Bounce Guide Mega-Pack (`22o`)

I can pick a bouncing guide from a pack, adjust its colors by part and see the result in Design Preview.

- **Pack Guides…** in the Guide Icon row shows thumbnails from enabled packs. **Bounce Guide Mega-Pack** includes 1,441 original CC0 icons from G187–G1631. G819, G1134, G1176 and G1404 were merged.
- The four bundled packs load their manifests first. Customize finds guides by code, title, group, keyword or private alias. Aliases stay out of labels, presets and ASS. Disabling a pack hides its guides and leaves existing lines intact.
- Choosing a guide turns it on and sets its icon in one undo step. Text-locked lines stay unchanged. The aviator and racing goggles, bamboo and royal fishing rods, and metal and wooden arms each have distinct parts.
- Kit checks every drawing, the three pairs, preset sharing and 619 curated presets. App tests cover the compact Customizer, pack manager and optical contact in libass with private fonts in rows and columns.

Status: done

### S-208 Two-Line Handoff Mega-Pack (`22p`)

I can choose how one sung line hands over to the next and keep the same animation when I share a preset or disable its pack.

- **Pack Handoffs…** offers 1,367 choices from H23–H1390 across 11 genres. H1374 was merged. The five bundled packs load their manifests first. Search understands private aliases and keeps them out of labels and ASS.
- Choosing a pack handoff replaces the built-in handoff and vice versa. **Current Settings** shows the picture, name, help, **Clear** and **Longest Gap**. Each edit takes one undo step and respects text locks.
- Both lines must request a handoff on one row within the gap. The embedded settings travel with the line and its shared presets. Loose accents stay below text and glow, and a Line Scene shares one stage across the overlap.
- Kit checks all 16 motion families and 16 accents, sharing, QC, the H356/H742 pair and byte parity for 619 curated presets. App checks cover the 880×560 controls and strict private-font libass rendering in rows and columns.

Status: done

### S-209 Sung FX & Line Scenes Mega-Pack (`22q`)

I can choose effects for each syllable or a single scene for a whole line and share the result even when the recipient has no packs installed.

- **Pack Sung FX…** offers 1,481 per-syllable effects and 206 whole-line scenes across 11 genres. **Pack Scenes…** opens the same browser with **Whole Line** selected. Six bundled packs load their manifests first. Private aliases stay out of labels, match tags and ASS.
- **Current Settings** lets me tune up to four embedded effects, preview each one, change colors and control foreground accents. Each change is one undo step and respects text locks. Shared `.gatx` presets keep the drawings and settings.
- The 16 syllable styles share 12 shapes with built-in Sung FX. Eight letter motions preserve sweeps. Twelve scene styles use the shared Line Scene budget, paired-line staging and handoffs. Twelve decks supply original CC0 vector art.
- Tests cover private-font rendering in both orientations, seams and crossfades, the five earlier packs and 619 curated JSON and ASS fingerprints.

Status: done

### S-210 Whole-Line Transitions Mega-Pack (`22r`)

I can choose separate entrances and exits for a karaoke line and share both in a `.gatx` preset. The line keeps its effects if the pack is disabled or removed.

- **Pack Transitions…** offers 1,416 transitions across 11 genres. I can choose **Enters With** or **Leaves With**, search by code, name or private alias, and preview, swap or clear my choices in **Current Settings**. Each edit is one undo step and respects text locks.
- The seven bundled packs load their manifests first. Private aliases stay out of labels, match tags and ASS. Built-in transitions and pack transitions replace each other on the selected side. An active handoff takes precedence on its side.
- Sixteen motion families and sixteen accent options work in rows and columns. Words, syllables and letters can arrive in sequence. Loose shapes stay below the text and all drawings share the line’s event budget.
- Tests cover strict private-font rendering of each entrance and exit family, sharing, search, the six earlier packs and all 619 curated JSON and ASS fingerprints.

Status: done

### S-211 Pre-release verification for v1.4.0 (`22s`)

I can use all seven karaoke packs together offline and share the result as a preset.

- The bundle check verifies that every expected pack is a regular, non-empty file within the 8 MiB limit and contains a valid UTF-8 version 1 pack document.
- The offline self-test checks lazy discovery, private alias search, recipe limits, sharing and rendering alongside store health, foreign sync offsets and the Kugiri and Qwen3 settings.
- Tests check 8,656 unique item IDs, public wording and unchanged presets. All ten near-duplicate pairs and eight cross-slot pairs produce distinct ASS events.
- A two-line song combines both transitions, a handoff, a moving guide and trail, syllable effects, a scene and a custom recipe. Private-font libass inspection and rasterization cover both rows and columns.
- The pack suites share window access for accessibility checks while other tests run in parallel.

Status: done

### S-212 Project files and episode switching (`22t`)

I can save every episode together, open a different project safely, or bring in more episodes while I work on subtitles.

- New Project and Open Project… wait for extraction and Sub Review work to stop. I can save, discard or cancel before replacing the workspace.
- Save Project and Save Project As… write a SHA-256 verified `.stts` with all episodes, the Show Presets they use, songs, notes, checkpoints, export history, the selected episode and the active comparison. Media, credentials, caches and models stay out.
- Open Project… verifies and stages the entire file before replacement. Import Project… adds independent copies and keeps existing episodes. Both accept single-episode v1 and workspace v2 files.
- The toolbar shows the current episode on every tab. I can switch in queue order, add video or a folder, or import subtitles as a new episode. The window subtitle shows the project filename and **Edited** when changes need saving.

Status: done

### S-213 Stable karaoke rows and scene-cut warnings (`22u`)

I can preview and export an expanding karaoke line without a momentary extra row, and trim dialogue that briefly crosses a scene cut.

- In a `WrapStyle: 0` script, animated text uses `\q2` when it fits at rest. Explicit line breaks stay in place. Static lines, lines that need soft wrapping and all 619 preset previews retain their previous output.
- Sub Review marks dialogue that starts one to five frames before a major cut or ends one to five frames after it. The badge shows both edges when appropriate. Signs, typesetting and noise are excluded.
- Detailed, Classic, Compact, Gallery and Frame & Subtitle show the frame and millisecond differences. **Snap to Cut** trims the line in one `⌘Z` step, respects timing locks and leaves at least 100 ms.

Status: done

### S-214 Project files that never lose work (`22v`)

I can save, open and import projects of any season without a deleted Show Preset, a newer glossary or an old draft getting in the way.

- Deleting a Show Preset, also with **Clear Custom Entries**, unlinks its episodes, and undo links them again. A link to a missing Show Preset never blocks Save, New or Open.
- Each episode is a file of its own in a `.stts` file, so a long season stays under the size limit of a single file. Older v1 and v2 files still open.
- A project has only the Show Presets that its episodes use. Open Project adds missing ones, reuses identical ones and asks when a current one differs: **Keep Current Show Presets**, **Replace With Project’s Show Presets** or **Cancel**. Import Project copies only different ones.
- New Project and Open Project clear AI Drafts and Timing Fixer, and remove the files and Spotlight entries of the episodes they replace. A saved project without changes needs no question.
- Vocal Isolation and Spotlight of an episode and Clean Copy of a Show Preset come back with the project.
- Rounding of less than half a frame is no scene-cut crossing. A wrapped karaoke line that ends with a line break still wraps.

Status: done

## Dropped

- User accounts, login flows, analytics telemetry, and cloud subscription sync — single-user local Mac app.
- Vector drawing (`\p`), `\clip`, `\move` and Lua outside of Karaoke (`S-120` to `S-130` use them for songs only), frame-by-frame animation, and Aegisub Automation macros — out of scope (export `.ass` into Aegisub when needed).
- Video re-encoding or burning hardsubs into media — non-destructive `.mkv` muxing of subtitles, fonts, and hybrid spoiler-free chapters (`mkvmerge` / `ffmpeg -c copy`) is supported (`S-042`, `S-056`), while video re-encoding remains out of scope.
- Two-audio-file cross-release sync (Blu-ray ↔ WebDL batch sync — use Sushi.GS) and Finder "Open With" associations — excluded (Smart Drag-and-Drop onto the app icon/window is supported via `S-052`).
- App Sandbox entitlements — explicitly disabled so `ffmpeg`, `ffprobe`, `mkvmerge`, `uv`, and the Python worker spawn cleanly.

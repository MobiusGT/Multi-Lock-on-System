# Multi Lock-on System

A native macOS app that extracts, compares, times, translates and masters subtitles. It turns burned-in and bitmap subtitles into accurate `.srt` and styled `.ass` files with minimal manual review, combining Apple Vision, audio speech-to-text cross-checking, pluggable vision/LLM engines and inline multi-track editing, then exports verified MKVs.

- **Current Release:** `v1.2.0`
- **App Display Name:** `Multi Lock-on System` (`Multi Lock-on System.app`)
- **Bundle ID:** `com.mobiusgt.multi-lock-on-system`
- **Repository:** `https://github.com/MobiusGT/Multi-Lock-on-System`
- **Swift Targets:** `MultiLockOnSystem`, `MultiLockOnSystemKit`, `MLSCLI` (product `mls-cli`), `MultiLockOnSystemTests`, `MultiLockOnSystemKitTests`
- **Playback Engine:** `PsychoFrame v0.4.2`
- **Python Worker Package:** `multi_lock_on_system_worker`
- **Target Platform:** Requires Apple Silicon (`arm64`) and macOS 27.0 or later (Swift 6.4+, SwiftUI, non-sandboxed)

## Replaces
Fragmented multi-tool extraction workflows (VideoSubFinder, VideOCR, manual `ffmpeg`/Whisper scripts, Subtitle Edit, and Aegisub) that drop lines silently, misread `I`/`l`/`1` and punctuation, transcribe the wrong audio track on multi-audio MKVs, and require jumping across apps to verify against audio.

## Main jobs
1. **Configure & Extract:** Scrub any video via `ffmpeg` (MKV, 10-bit HEVC, AV1), pick or auto-select the matching audio track (`ffprobe`), draw Bottom/Top crop zones, red Exclusion Masks, and Target Style Samples, save Show Presets, and run single or batch extraction with resumable per-stage caches and one-click dependency/engine setup.
2. **Triage Flagged Cues Fast:** Review only anomalies flagged by multi-signal cross-checking (Engine A vs. Engine B diff, STT missed-line probes, dual speakers, source hardsub noise, unknown glossary terms, optional translation QA) and approve with `Return`.
3. **Compare STT & Inline-Edit:** Inspect non-English audio/subs in a 4-layer aligned view (cropped frame + `⌥Space` clip audio, always-editable OCR text, original STT, romanized STT, and English STT translation) and export `.srt`, styled `.ass`, and optional `_release_notes.md`.
4. **Compare, Time & Translate:** Diff up to four subtitle tracks, fix timing on a shared magnetic timeline, translate subtitle files with or without a video, and build bilingual karaoke.
5. **Review & Master:** Watch in Theater QC, lock approved cues, build Signs & Songs and `eng`/`enm` honorifics tracks, and export `.ass`, `.srt`, `.vtt`, Blu-ray `.sup` or a Verified Master `.mkv`, one episode or a season at a time.

## Data
- **ExtractionJob:** source video URL, `ffprobe` video & audio stream metadata, selected audio track index (auto-matched to `ShowPreset.sourceLanguage`), assigned `ShowPreset`, active pipeline preset, protected user data (`~/Library/Application Support/Multi Lock-on System/Projects/<id>/`) and a rebuildable, backup-excluded stage cache (`Cache/<id>/`), stage/progress state, export paths, status.
- **SubtitleCue:** start/end milliseconds, zone (`bottom`/`top`), Engine A text, Engine B text & confidence, edited final text, `isItalic`, `isDualSpeaker`, `secondaryText`, `isNoise`/`noiseReason`, `isMissingLineProbe`, verification state, flag reasons, cleaned crop frame path, revision rationale.
- **STTSegment:** start/end milliseconds, language code, raw transcript, romanized text, English translation, divergence score/flag.
- **ShowPreset:** name, source language, Bottom/Top normalized crop rects, exclusion mask rects, target style sample image paths, Show Glossary entries, timing & cleanup defaults, and customizable ASS v4+ styling & global `±ms` timing offset defaults.
- **Project Archive:** portable `.mlosarchive` backup with a SHA-256 manifest, without source media, caches, models or credentials. `.zgmfx` bundles share one episode or carry season settings forward.
- **EngineConfig:** per-stage provider selection (Stage 1, 1.5, 2, 2.5 Romanizer/Translator, 3.5 QA), model IDs, parameters, Keychain API key references, and pipeline presets (`Max Accuracy`, `100% Local Offline`, `Fast Draft`).

## Shape
Sidebar window (`NavigationSplitView`: Capture & Queue `⌘1`, Bitmap Subs `⌘2`, Flagged Review `⌘3`, Sub Review `⌘4`, Presets & Glossary `⌘5`, Sub Compare `⌘6`, Timing Fixer `⌘7`, AI Drafts `⌘8`, Karaoke `⌘9`) with native macOS 27 toolbar (including Pipeline Preset quick-switcher), standard `Settings` window (`⌘,`: Dependencies, Engines & Pipeline, Appearance), and GitHub repository link in Help menu / About panel. Local SwiftData store + local `uv`-managed Python worker auto-synced from bundled `Resources/worker/` into `~/Library/Application Support/Multi Lock-on System/worker/` on launch (`uv sync` only when `pyproject.toml`/`uv.lock` changes). Supports burned-in video OCR, pure-Python Blu-ray PGS (`.sup`), MKV-embedded PGS/VobSub, DVD `VOB+IFO`/`VIDEO_TS`, `.idx`/`.sub`, decrypted Blu-ray `BDMV/` folders and `.mpls` playlists, broadcast captions (EIA-608 `.scc`, ARIB STD-B24), and 1-click embedded text softsub extraction. Works 100% offline with local MLX/Vision engines or hybrid with user-supplied cloud API keys. No user accounts. App Sandbox disabled to spawn `ffmpeg`, `uv`, and the Python worker cleanly.

## System hooks
Drag-and-drop video, folder, PGS `.sup`, VobSub `.idx`/`.sub`, or DVD `VIDEO_TS` or decrypted `BDMV/` folders into window/queue; `Transferable` drag-out for exported `.srt`/`.ass` files; macOS Keychain for API keys; `ProcessInfo.beginActivity` Mac sleep prevention during active extraction/batching; native macOS notifications & Dock bounce; a global `⌘K` Command Palette; four non-AI Shortcuts actions; opt-in CoreSpotlight indexing per project; game controller input in Theater QC; the bundled `mls-cli`; keyboard-first menus and shortcuts (`⌘1`–`⌘9`, `⌘/`, `⌘,`, `⌘O`, `⇧⌘O`, `⌘E`, `⌘F`, `⌥⌘F`, `⌘Z`, `⌥Space`, `⌘Return`); Help menu & About panel link to `https://github.com/MobiusGT/Multi-Lock-on-System`.

## Reference
Feature and algorithm references adapted to native macOS 27 (no Windows GUI port): **VideOCR** (crop zones, deduplication, dropped-space fixes), **SubtitleYC** (unified scrubber + OCR + inline editor), **Subtitle Edit** (post-OCR cleanup, timing polish, Show Glossary), **VideoSubFinder** (clean RGB cue crops), and **Aegisub** (ASS v4+ styles, `{\i1}`, `\an8`).

## Look
Native macOS 27 Liquid Glass (`mac-design` + `design-system`), system typography (13 pt body), 4 pt layout grid, and configurable accent color in Settings > Appearance (defaulting to System). Custom `DesignKit` components are used *only* for specialized controls macOS lacks natively, such as the crop and mask overlay, OCR diff strip, STT comparison card, video player, waveform and magnetic timeline.

## Out of scope
- Vector ASS drawing (`\p`), `\clip`, `\move` and Lua for dialogue and signs, frame-by-frame animation, and Aegisub Automation macros (use Aegisub for complex typesetting). Karaoke is the one exception: songs can have syllable animations, `\p` drawings and Aegisub karaoke templates, which run in sandboxed Lua 5.1 without files, processes or network.
- Video re-encoding or burning subtitles into video. Muxing and disc remuxing are lossless and never change the source.
- Disc decryption, two-audio cross-release sync (use Sushi.GS), Aegisub round-trip sync and Finder “Open With” associations.
- User accounts, cloud storage/sync, or team collaboration features.

# Multi Lock-on System

A native macOS app that extracts hardcoded (burned-in) subtitles from video files into accurate `.srt` and styled `.ass` files with minimal manual review, combining Apple Vision, audio speech-to-text cross-checking, pluggable vision/LLM engines, and inline multi-track editing.

- **App Display Name:** `Multi Lock-on System` (`Multi Lock-on System.app`)
- **Bundle ID:** `com.mobiusgt.multi-lock-on-system`
- **Repository:** `https://github.com/MobiusGT/Multi-Lock-on-System`
- **Swift Targets:** `MultiLockOnSystem`, `MultiLockOnSystemKit`, `MultiLockOnSystemKitTests`
- **Python Worker Package:** `multi_lock_on_system_worker`
- **Target Platform:** Requires Apple Silicon (`arm64`) and macOS 26.0 or later (Swift 6.2+, SwiftUI, non-sandboxed)

## Replaces
Fragmented multi-tool extraction workflows (VideoSubFinder, VideOCR, manual `ffmpeg`/Whisper scripts, Subtitle Edit, and Aegisub) that drop lines silently, misread `I`/`l`/`1` and punctuation, transcribe the wrong audio track on multi-audio MKVs, and require jumping across apps to verify against audio.

## Main jobs
1. **Configure & Extract:** Scrub any video via `ffmpeg` (MKV, 10-bit HEVC, AV1), pick or auto-select the matching audio track (`ffprobe`), draw Bottom/Top crop zones, red Exclusion Masks, and Target Style Samples, save Show Presets, and run single or batch extraction with resumable per-stage caches and one-click dependency/engine setup.
2. **Triage Flagged Cues Fast:** Review only anomalies flagged by multi-signal cross-checking (Engine A vs. Engine B diff, STT missed-line probes, dual speakers, source hardsub noise, unknown glossary terms, optional translation QA) and approve with `Return`.
3. **Compare STT & Inline-Edit:** Inspect non-English audio/subs in a 4-layer aligned view (cropped frame + `⌥Space` clip audio, always-editable OCR text, original STT, romanized STT, and English STT translation) and export `.srt`, styled `.ass`, and optional `_release_notes.md`.

## Data
- **ExtractionJob:** source video URL, `ffprobe` video & audio stream metadata, selected audio track index (auto-matched to `ShowPreset.sourceLanguage`), assigned `ShowPreset`, active pipeline preset, resumable stage cache directory (`~/Library/Application Support/Multi Lock-on System/jobs/<jobID>/`), stage/progress state, export paths, status.
- **SubtitleCue:** start/end milliseconds, zone (`bottom`/`top`), Engine A text, Engine B text & confidence, edited final text, `isItalic`, `isDualSpeaker`, `secondaryText`, `isNoise`/`noiseReason`, `isMissingLineProbe`, verification state, flag reasons, cleaned crop frame path, revision rationale.
- **STTSegment:** start/end milliseconds, language code, raw transcript, romanized text, English translation, divergence score/flag.
- **ShowPreset:** name, source language, Bottom/Top normalized crop rects, exclusion mask rects, target style sample image paths, Show Glossary entries, timing & cleanup defaults, and customizable ASS v4+ styling & global `±ms` timing offset defaults.
- **EngineConfig:** per-stage provider selection (Stage 1, 1.5, 2, 2.5 Romanizer/Translator, 3.5 QA), model IDs, parameters, Keychain API key references, and pipeline presets (`Max Accuracy`, `100% Local Offline`, `Fast Draft`).

## Shape
Sidebar window (`NavigationSplitView`: Capture & Queue `⌘1`, Bitmap Subs `⌘2`, Flagged Review `⌘3`, STT Compare `⌘4`, Presets & Glossary `⌘5`) with native macOS 26 toolbar (including Pipeline Preset quick-switcher), standard `Settings` window (`⌘,`: Dependencies, Engines & Pipeline, Appearance), and GitHub repository link in Help menu / About panel. Local SwiftData store + local `uv`-managed Python worker auto-synced from bundled `Resources/worker/` into `~/Library/Application Support/Multi Lock-on System/worker/` on launch (`uv sync` only when `pyproject.toml`/`uv.lock` changes). Supports burned-in video OCR, pure-Python Blu-ray PGS (`.sup`), MKV-embedded PGS/VobSub, DVD `VOB+IFO`/`VIDEO_TS`, `.idx`/`.sub`, and 1-click embedded text softsub extraction. Works 100% offline with local MLX/Vision engines or hybrid with user-supplied cloud API keys. No user accounts. App Sandbox disabled to spawn `ffmpeg`, `uv`, and the Python worker cleanly.

## System hooks
Drag-and-drop video, folder, PGS `.sup`, VobSub `.idx`/`.sub`, or DVD `VIDEO_TS` files into window/queue; `Transferable` drag-out for exported `.srt`/`.ass` files; macOS Keychain for API keys; `ProcessInfo.beginActivity` Mac sleep prevention during active extraction/batching; native macOS notifications & Dock bounce; keyboard-first menus and shortcuts (`⌘1`–`⌘5`, `⌘,`, `⌘O`, `⇧⌘O`, `⌘E`, `⌘F`, `⌥⌘F`, `⌘Z`, `⌥Space`, `⌘Return`); Help menu & About panel link to `https://github.com/MobiusGT/Multi-Lock-on-System`.

## Reference
Feature and algorithm references adapted to native macOS 26 (no Windows GUI port): **VideOCR** (crop zones, deduplication, dropped-space fixes), **SubtitleYC** (unified scrubber + OCR + inline editor), **Subtitle Edit** (post-OCR cleanup, timing polish, Show Glossary), **VideoSubFinder** (clean RGB cue crops), and **Aegisub** (ASS v4+ styles, `{\i1}`, `\an8`).

## Look
Native macOS 26 Liquid Glass (`mac-design` + `design-system`), system typography (13 pt body), 4 pt layout grid, and configurable accent color in Settings > Appearance (defaulting to System). Custom `DesignKit` components are used *only* for the three specialized controls macOS lacks natively: interactive video crop/mask overlay, inline OCR A/B diff strip, and 4-layer synchronized STT comparison card.

## Not in version one
- Full timeline waveform, karaoke styling, or vector ASS drawing editor (use Aegisub for complex typesetting).
- Video re-encoding or burning/muxing subtitles back into video containers.
- User accounts, cloud storage/sync, or team collaboration features.

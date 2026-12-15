<div align="center">
  <p>
    <img src="Resources/AppIconStandbyPreview.png" width="256" height="256" alt="Multi Lock-on System macOS subtitle OCR standby app icon" />&nbsp;&nbsp;&nbsp;&nbsp;<img src="Resources/AppIconActiveDock.png" width="256" height="256" alt="Multi Lock-on System macOS subtitle OCR active lock-on app icon" />
  </p>

  <h1>Multi Lock-on System</h1>

  <p>
    Native <strong>macOS subtitle OCR, comparison, timing, and MKV mastering suite</strong> for Apple Silicon. Extract burned-in and bitmap subtitles into clean <code>.srt</code> and styled <code>.ass</code> scripts, compare multiple subtitle tracks side by side, audit and fix timing with native video playback, and export release-ready MKVs.
  </p>

  <p>
    <a href="https://github.com/MobiusGT/Multi-Lock-on-System/releases">
      <img src="https://img.shields.io/github/v/release/MobiusGT/Multi-Lock-on-System?style=for-the-badge" alt="Multi Lock-on System latest GitHub release" />
    </a>
    <a href="#requirements">
      <img src="https://img.shields.io/badge/macOS-27.0%2B_Apple_Silicon-000000?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 27.0 or later on Apple Silicon required" />
    </a>
    <a href="./LICENSE">
      <img src="https://img.shields.io/github/license/MobiusGT/Multi-Lock-on-System?style=for-the-badge" alt="Multi Lock-on System repository license" />
    </a>
  </p>
</div>

---

## The Problem

Extracting and polishing subtitles on macOS usually means juggling fragile scripts and cross-platform tools:

- **Dropped & Noisy Lines:** Single-box OCR misses top-aligned text, floating signs, and short lines while leaking watermarks, clocks, or character misreads (`I`/`l`/`1`) into the export.
- **Broken Timing & Drift:** Frame-by-frame OCR produces flickering timestamps, missed shot-cut boundaries, and lines that flash too fast to read.
- **Fragmented Toolchains:** Checking dialogue against spoken audio, comparing multiple subtitle tracks, inspecting embedded fonts, and remuxing chapters forces switching across four or five separate apps.

---

## How It Works

**Multi Lock-on System** runs a resumable, SHA-256 cached pipeline—100% offline on Apple Silicon or paired with cloud/LAN providers—so changing an engine or updating a Show Glossary only re-runs affected stages.

1. **Drop Your Media:** Drag in a video, subtitle track, disc source, or folder. Smart routing inspects streams, selects the right audio track, and opens the matching workspace automatically.
2. **Detect & Decode:** Burned-in videos scan configured crop zones and full-frame sweeps via Apple Vision (with optional red exclusion masks), while bitmap subtitles decode directly with exact timestamps and positioning intact.
3. **Speech-to-Text Cross-Check:** Extracts audio from the selected track to transcribe spoken dialogue and probe gaps where OCR missed a line.
4. **OCR, Romanization & Cleanup:** Runs pluggable local or cloud Vision OCR using your Show Glossary and style samples, then applies offline phonetic romanization, cleanup rules, and multi-signal anomaly flagging.
5. **Review, Compare & Time:** Triage flagged lines, cross-check against audio transcripts, diff up to 4 subtitle tracks in **Sub Compare**, polish timing with live A/B playback in **Timing Fixer**, generate **AI Drafts**, auto-extract **Show Glossaries**, or refine individual lines with the **Dialogue Polisher**.
6. **Pre-Flight & Export:** Inspect `.ass` fonts, run opt-in subtitle cleanup, rename or generate spoiler-free MKV chapters, and export `.srt`, styled `.ass`, searchable diff PDFs, or remuxed MKV files.

---

## Workspaces

Nine sidebar workspaces, each one keystroke away:

| Shortcut | Workspace | What It Does |
| :---: | :--- | :--- |
| `⌘1` | **Capture & Queue** | Add media, draw crop zones and exclusion masks, run the batch queue, and toggle the embedded **Season Consistency** dashboard (`⇧⌘L`) for cross-episode glossary, honorifics, font and QC drift. |
| `⌘2` | **Bitmap Subs** | Decode Blu-ray PGS, MKV-embedded PGS/VobSub, and DVD VobSub with exact timestamps and positioning. |
| `⌘3` | **Flagged Review** | Triage anomaly-flagged cues with J/K stepping, Space preview, separate Approve Text / Approve Timing, and bookmarks. |
| `⌘4` | **STT Compare** | Cross-check OCR against audio transcripts with speaker badges and inline editing. |
| `⌘5` | **Presets & Glossary** | Manage Show Presets, Show Glossaries, the Glossary Auto-Extractor, and preset bundles. |
| `⌘6` | **Sub Compare** | Zero-AI word diff across up to 4 subtitle tracks, 50 ms Start/End timing diff, and searchable vector diff PDFs; AI Conflict Judge is opt-in. |
| `⌘7` | **Timing Fixer** | Zero-AI timing audit against scene cuts and speech envelopes, with global offset/FPS drift detection and one-click shift or rescale. |
| `⌘8` | **AI Drafts** | Opt-in `.ass` drafts with confidence-scored cue cards before export. |
| `⌘9` | **Karaoke** | Bilingual `\k` / `\kf` OP/ED karaoke: TV-vs-Full lyric detection, ASR-anchored TV-cut extraction, Classic Fansub layout, and vertical Japanese. |

Settings (`⌘,`) holds Dependencies, Engines, and Keychain-backed API keys.

### New in `v1.1.0`

- **`PsychoFrame` Native Playback:** Embedded VideoToolbox player with live `.ass` overlay (`libass`), frame-accurate scrubbing, and A/B subtitle preview across review, timing and karaoke workspaces.
- **Dialogue Polisher (`⇧⌘P`):** Single-line English + Romaji rewrites with context windows, tag-safe ASS override preservation, and `⌘Z` undo.
- **Export Chapters:** Hybrid spoiler-free MKV chapters—zero-AI structural detection plus opt-in AI scene names—with Confirm, Edit and Delete before muxing.
- **App-Wide ASCII Modified Hepburn:** One romanizer (`hepburn.py` via `cutlet` + `fugashi`) for Sub Compare, Glossary, AI Drafts and Karaoke—no macrons, `ou`/`uu`/`ei` long vowels.
- **Level 3 Cross-Chunk Speaker Stitching:** Diarized chunks keep one speaker label per character across the episode using `microsoft/wavlm-base-plus-sv` embeddings (optional `diarization` extra), falling back offline to spectral and overlap matching.

---

## Supported Formats

| Category | Formats |
| :--- | :--- |
| **Video & Disc Sources** | `.mkv`, `.mp4`, `.mov`, `.webm`, `.ts`, DVD `VIDEO_TS` (`VOB`+`IFO`), DVD `.iso` |
| **Bitmap Subtitles** | Blu-ray PGS (`.sup`), MKV-embedded PGS & VobSub, VobSub (`.idx`/`.sub`) |
| **Text Subtitles** | `.ass`, `.ssa`, `.srt`, `.vtt`, MP4 `mov_text` |
| **Exports & Bundles** | `.ass`, `.srt`, remuxed `.mkv` (with fonts & chapters), searchable Diff `.pdf`, Markdown edit/release summaries, Show Preset `.json` bundles |

---

## Installation

### Requirements

- **OS & Chip:** macOS 27.0 or later on **Apple Silicon (`arm64`)** only.
- **Runtime Dependencies:** `ffmpeg`, `ffprobe`, and `uv` (detected automatically from Homebrew/`PATH` or installed via **Settings > Dependencies**; optional Python extras download on demand).
- **Permissions:** No Screen Recording or Accessibility permissions required—files are processed locally (App Sandbox is disabled to spawn `ffmpeg`, `ffprobe`, and the local Python worker). Optional API keys are stored in the macOS Keychain.
- **Build Toolchain (Source Only):** Xcode 27 / Swift 6.4+ on Apple Silicon.

### Install via DMG (Recommended)

1. Download the latest `Multi-Lock-on-System-<version>-arm64.dmg` (and optional `.sha256` checksum) from [GitHub Releases](https://github.com/MobiusGT/Multi-Lock-on-System/releases).
2. Open the `.dmg` and drag **Multi Lock-on System.app** into **Applications**.
3. Launch the app and open **Settings > Dependencies** (`⌘,`) to verify `ffmpeg`, `ffprobe`, `uv`, and the Python worker extras for your workflow.

> **First-Launch on macOS 27 (Ad-Hoc Signed):** Releases are ad-hoc signed rather than notarized, so macOS Gatekeeper will prompt on first launch:
>
> - **System Settings (Recommended):** Open the app once, click **Done** on the warning, then go to **System Settings → Privacy & Security → Open Anyway**.
> - **Terminal Fallback:**
>   ```zsh
>   xattr -dr com.apple.quarantine "/Applications/Multi Lock-on System.app"
>   ```

### Build from Source

```zsh
git clone https://github.com/MobiusGT/Multi-Lock-on-System.git
cd Multi-Lock-on-System
./build.sh --open
```

`./build.sh` builds the `arm64` release binary with SwiftPM, bundles `worker/` with a SHA-256 `worker-manifest.json`, installs `~/Applications/Multi Lock-on System.app`, and opens it (pass `--debug` for a debug build).

---

## Tech Stack

| Component | Technology | Description |
| :--- | :--- | :--- |
| **Desktop App** | Swift 6.4, SwiftUI, AppKit, SwiftData | Native macOS 27 workspace with Liquid Glass UI, local job/cue persistence, menu bar progress monitoring, undoable editing, and Keychain credential storage. |
| **Video & Subtitle Engine** | [`PsychoFrame`](https://github.com/MobiusGT/Psycho-Frame) (VideoToolbox, `AVSampleBufferDisplayLayer`, `libass`) | Native HDR/EDR playback, MKV `PixelCrop*` geometry, frame-accurate scrubbing, GPU deinterlacing, dual live `.ass` A/B slots, in-memory font loading, off-clock frame capture, and audio waveform peaks. |
| **Native OCR, PDF & Media** | Apple Vision, CoreText, CoreGraphics, `ffmpeg`, `ffprobe` | Stage 1 cue scanning (`VNRecognizeTextRequest`), `.ass` font & glyph inspection, searchable diff PDF rendering, stream probing, and MKV remuxing. |
| **Worker Runtime** | Python 3.11+, `uv`, Pillow, NumPy, `pysubs2`, `httpx` | Local NDJSON stdio worker with SHA-256 stage caching, checkpointed batching, and unified memory cleanup. |
| **Pluggable Local & Cloud AI** | Apple Silicon MLX, ONNX/RapidOCR, Local & Cloud STT / LLM APIs | Modular Speech-to-Text, Vision OCR, Translation QA, AI Drafts, Glossary Extraction, Dialogue Polishing, and Spoiler-Free Chapter Generation—fully offline or hybrid. |
| **Romanization** | `cutlet`, `fugashi`, `pykakasi`, `pypinyin`, `korean-romanizer` | Offline phonetic romanization (Japanese ASCII Modified Hepburn without macrons, Chinese, Korean). |
| **Speaker Stitching** | `microsoft/wavlm-base-plus-sv`, `transformers`, `torch` (optional `diarization` extra) | Cross-chunk speaker matching with offline spectral/overlap fallback when the extra or weights are absent. |

---

## Visuals

*Screenshots not yet committed—dark-mode captures from seeded mock data will be added once native `screencapture` output is available.*

<!--
| Capture & Queue | Flagged Review |
| :---: | :---: |
| <img src="docs/assets/capture-queue.png" alt="Multi Lock-on System Capture and Queue workspace with Bottom and Top subtitle crop zones and red Exclusion Masks on macOS" width="100%" /> | <img src="docs/assets/flagged-review.png" alt="Multi Lock-on System Flagged Review triage queue showing inline OCR diff strip and cropped subtitle frame" width="100%" /> |
| **STT Compare** | **Engines & Pipeline Settings** |
| <img src="docs/assets/stt-compare.png" alt="Multi Lock-on System 4-layer STT Compare inline editor aligning cropped subtitle frames with romanized and English audio transcripts" width="100%" /> | <img src="docs/assets/settings-engines.png" alt="Multi Lock-on System Settings panel for pluggable local MLX and cloud Vision OCR pipeline stages on Apple Silicon" width="100%" /> |
-->

---

## AI Disclosure

This app was made with Gemini 4 Neon, ChatGPT 6.3 Astra and Claude 5.5 Opus.

---

## Acknowledgements

Built with [`PsychoFrame`](https://github.com/MobiusGT/Psycho-Frame), [FFmpeg](https://ffmpeg.org/), [`libass`](https://github.com/libass/libass), [uv](https://github.com/astral-sh/uv), [MLX](https://github.com/ml-explore/mlx), [RapidOCR](https://github.com/RapidAI/RapidOCR), [`pysubs2`](https://github.com/tkarabela/pysubs2), [Pillow](https://python-pillow.org/), [NumPy](https://numpy.org/), [`cutlet`](https://github.com/polm/cutlet), [`fugashi`](https://github.com/polm/fugashi), [`pykakasi`](https://github.com/miurahr/pykakasi), [`pypinyin`](https://github.com/mozillazg/python-pinyin), and [`korean-romanizer`](https://github.com/osori/korean-romanizer).

---

## License

Licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**—see [LICENSE](./LICENSE) for full terms. Any derivative work or modified version distributed or offered as a network service must release its complete source code under AGPL-3.0.

The copyright holder retains full rights to sell official builds or offer separate commercial licenses without AGPL-3.0 obligations. External contributions require accepting the [Contributor License Agreement](./CLA.md).

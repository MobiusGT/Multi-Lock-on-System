<div align="center">
  <p>
    <img src="Resources/AppIconStandbyPreview.png" width="256" height="256" alt="Multi Lock-on System macOS subtitle OCR standby app icon" />&nbsp;&nbsp;&nbsp;&nbsp;<img src="Resources/AppIconActiveDock.png" width="256" height="256" alt="Multi Lock-on System macOS subtitle OCR active lock-on app icon" />
  </p>

  <h1>Multi Lock-on System</h1>

  <p>
    Native <strong>macOS subtitle OCR</strong> app for Apple Silicon that extracts hardcoded (burned-in) and bitmap subtitles (Blu-ray PGS <code>.sup</code>, MKV-embedded PGS/VobSub, DVD <code>VOB+IFO</code>/<code>VIDEO_TS</code>, and <code>.idx/.sub</code>) into accurate <code>.srt</code> and styled <code>.ass</code> files. Combines multi-region Apple Vision detection, pluggable Vision LLMs, and audio speech-to-text cross-checking so lines are not dropped or misread.
  </p>

  <p>
    <a href="https://github.com/MobiusGT/Multi-Lock-on-System/releases">
      <img src="https://img.shields.io/github/v/release/MobiusGT/Multi-Lock-on-System?style=for-the-badge" alt="Multi Lock-on System latest GitHub release" />
    </a>
    <a href="#requirements">
      <img src="https://img.shields.io/badge/macOS-26.0%2B_Apple_Silicon-000000?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 26.0 or later on Apple Silicon required" />
    </a>
    <a href="./LICENSE">
      <img src="https://img.shields.io/github/license/MobiusGT/Multi-Lock-on-System?style=for-the-badge" alt="Multi Lock-on System repository license" />
    </a>
  </p>
</div>

---

## The Problem

Extracting hardcoded (burned-in) subtitles on macOS typically requires chaining fragile scripts and Windows-era tools—producing noisy subtitles that still demand heavy manual cleanup:

- **Dropped Lines & Multi-Region Text:** Single-box OCR misses top-aligned (`\an8`) captions, floating typeset signs, and brief spoken lines, while leaking clocks, watermarks, and source hardsubs into the export.
- **OCR Misreads & Broken Timing:** Basic frame OCR confuses `I`/`l`/`1`, drops spaces and italics, clips wide lines at crop edges, and emits flickering timestamps over busy video backgrounds.
- **Fragmented Verification Workflows:** Picking the right audio stream in multi-audio `.mkv` files and checking non-English dialogue against spoken audio forces switching across `ffmpeg`, Whisper scripts, Subtitle Edit, and Aegisub.

---

## The Solution & How It Works

**Multi Lock-on System** pairs a native macOS 26 SwiftUI app with a local `uv`-managed Python worker to run a resumable, multi-region burned-in subtitle extraction pipeline—100% offline on Apple Silicon with MLX or hybrid with cloud Vision LLMs. Intermediate outputs are SHA-256 cached per stage under `~/Library/Application Support/Multi Lock-on System/jobs/<jobID>/`, so changing an engine or updating a Show Glossary re-runs only affected stages.

1. **Stream Probing, Softsubs & Zone Setup:** Drop `.mkv`, `.mp4`, `.mov`, folders, Blu-ray PGS `.sup`, VobSub `.idx`/`.sub`, or DVD `VIDEO_TS` folders. `ffprobe` inspects streams, auto-selects the Audio Track matching your Show Preset's source language, offers 1-click extraction for embedded text softsubs (`ASS`/`SRT`/`WebVTT`), and routes embedded PGS/VobSub tracks directly into the dedicated **Bitmap Subs** (`⌘2`) workspace while burned-in videos get Bottom/Top Crop Zones, red Exclusion Masks (`ffmpeg drawbox`), and Target Style Samples.
2. **Stage 1 — Multi-Region Cue Detection & Direct Bitmap Decoding:** Native two-tier Apple Vision (`VNRecognizeTextRequest`, or Frame-Delta) scans configured zones plus a sparse full-frame Typeset Sweep, refines start/end timestamps via binary search to frame precision, auto-expands clipped edges, and composites temporal-median full-color RGB PNG crops. Bitmap sources (`.sup`, MKV-embedded PGS/VobSub, `.idx`/`.sub`, `VOB+IFO`) bypass video scanning completely via pure-Python decoders preserving exact millisecond timestamps, forced-subtitle flags, and spatial coordinates.
3. **Stage 1.5 — Audio Speech-to-Text & Gap Probing:** Extracts a 16 kHz mono WAV of the selected audio track and transcribes it with `mlx-whisper` (defaulting to `kotoba-whisper-v2.0-mlx` for Japanese), `whisper.cpp`, `faster-whisper`, Cloud STT, or a LAN server, then automatically probes spoken gaps where no OCR cue overlapped.
4. **Stage 2 — Pluggable Vision OCR:** Packs cue crops, Target Style Samples, Show Glossary terms, and aligned STT context into numbered vertical contact sheets processed by Gemini 4 API (`gemini-4-hydrogen` / `gemini-4-neon`), OpenAI/Claude, local `mlx-vlm`, Ollama/`llama.cpp`, LAN servers, or RapidOCR (PaddleOCR), with strict JSON validation, rate-limit checkpointing, and unified memory handoff between local MLX stages.
5. **Stage 2.5 & 3 — Enrichment, Cleanup & Flagging:** Offline phonetic romanization (`cutlet`/`pykakasi`, `pypinyin`, `korean-romanizer`) and optional whole-episode English STT translation pair with Subtitle Edit-style text cleanup, timing polish, multi-signal anomaly flagging, and optional advisory Stage 3.5 Translation QA.
6. **Review, Batch Recovery & Styled Export:** Triage anomalies in **Flagged Review** (`⌘3`, `Return` to verify) or 4-layer **STT Compare** (`⌘4`, `⌥Space` cue audio playback) with inline **Find & Replace** (`⌥⌘F`) and atomic `⌘Z` Glossary Apply-All, run relaunch-safe sequential batches with Mac sleep prevention, native completion notifications, and Job Cache storage purging, and export UTF-8 `.srt`, customizable Aegisub `.ass` (font, size, outline, shadow, MarginV, global `±ms` timing offset), and optional `_release_notes.md`.
7. **Sub Compare Studio & Embedded `libmpv` (`⌘6`):** Compare up to 4 subtitle tracks (`.srt`, `.ass`/`.ssa`, `.vtt`, or active OCR jobs) side by side with 4-track hybrid alignment, automatic `±ms`/FPS offset estimation, 0–100 timing quality scoring + Auto-Timing scene-cut snapping, an embedded-only `libmpv` video player (automatically reusing IINA's bundled `libmpv.2.dylib` or updatable Homebrew `mpv`), Original-Language CC direct-to-Stage 2.5 reference (skipping Whisper when JP CC exists), English+Romaji-only AI naturalness polish (`⇧⌘P`), persistent sessions, 1-click Consensus Auto-Fill, and Next/Previous Conflict (`⌥⌘↓`/`⌥⌘↑`) stepping.

---

## Installation

### Requirements

- **OS & Chip:** macOS 26.0 or later on **Apple Silicon (`arm64`)** only.
- **Runtime Dependencies:** `ffmpeg`, `ffprobe`, and `uv` (detected automatically from Homebrew/`PATH` or installed in one click via **Settings > Dependencies**; optional Python extras and local MLX models download on demand).
- **Permissions:** No Screen Recording or Accessibility permissions are required—the app processes local video files directly (App Sandbox is disabled to spawn `ffmpeg`, `ffprobe`, and the local Python worker). Optional cloud API keys are stored in the macOS Keychain.
- **Build Toolchain (Source Only):** Xcode 26 / Swift 6.2+ on Apple Silicon.

### Install via DMG (Recommended)

1. Download the latest `Multi-Lock-on-System-<version>-arm64.dmg` (and optional `.sha256` checksum) from the [GitHub Releases](https://github.com/MobiusGT/Multi-Lock-on-System/releases) page.
2. Open the `.dmg` and drag **Multi Lock-on System.app** into **Applications**.
3. Launch **Multi Lock-on System** and open **Settings > Dependencies** (`⌘,`) to install or verify `ffmpeg`, `ffprobe`, `uv`, and the Python worker extras for your chosen Pipeline Preset (`Max Accuracy`, `100% Local Offline`, or `Fast Draft`).

> **First-Launch on macOS 26 (Ad-Hoc Signed):** Releases are ad-hoc signed rather than notarized with an Apple Developer ID, so macOS Gatekeeper will prompt on first launch:
>
> - **System Settings (Recommended):** Drag `Multi Lock-on System.app` to Applications, double-click it and click **Done** on the unverified warning, then go to **System Settings → Privacy & Security → Open Anyway** and authenticate.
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
| **Desktop App** | Swift 6.2, SwiftUI, AppKit, SwiftData | Native macOS 26 workspace, local job/cue persistence, undoable triage, and Keychain API key storage (`Security`). |
| **Native OCR & Media** | Apple Vision, AVFoundation, Metal, `ffmpeg`, `ffprobe`, dynamic `libmpv` | Stage 1 cue scanning (`VNRecognizeTextRequest`), stream probing, masked frame/crop extraction, RAM budget sizing, cue audio playback, and embedded `libmpv` playback (reusing IINA or Homebrew `mpv`). |
| **Worker Runtime** | Python 3.11+, `uv`, Pillow, NumPy, `pysubs2`, `httpx` | Auto-synced local NDJSON stdio worker for contact sheets, checkpointed batching, rate-limit recovery, and memory release. |
| **Audio STT** | `mlx-whisper`, `whisper.cpp`, `faster-whisper`, Cloud & LAN STT | Stage 1.5 timestamped speech transcription and missed-line gap detection on the selected audio track. |
| **Vision OCR & QA** | `google-genai`, `openai`, `mlx-vlm`, `rapidocr-onnxruntime`, Ollama / `llama.cpp` | Pluggable Stage 2 Vision OCR and optional Stage 3.5 advisory Translation QA across cloud APIs, local MLX, or LAN servers. |
| **Romanization & Export** | `cutlet`, `pykakasi`, `pypinyin`, `korean-romanizer` | Offline phonetic romanization (Japanese, Chinese, Korean) alongside UTF-8 `.srt`, styled `.ass`, and `_release_notes.md` export. |

---

## Visuals

*Screenshots not yet committed—run `tools/snap.sh` to generate light and dark window captures.*

<!--
| Capture & Queue | Flagged Review |
| :---: | :---: |
| <img src="docs/assets/capture-queue.png" alt="Multi Lock-on System Capture and Queue workspace with Bottom and Top subtitle crop zones and red Exclusion Masks on macOS" width="100%" /> | <img src="docs/assets/flagged-review.png" alt="Multi Lock-on System Flagged Review triage queue showing inline OCR diff strip and cropped subtitle frame" width="100%" /> |
| **STT Compare** | **Engines & Pipeline Settings** |
| <img src="docs/assets/stt-compare.png" alt="Multi Lock-on System 4-layer STT Compare inline editor aligning cropped subtitle frames with romanized and English audio transcripts" width="100%" /> | <img src="docs/assets/settings-engines.png" alt="Multi Lock-on System Settings panel for pluggable local MLX and cloud Vision OCR pipeline stages on Apple Silicon" width="100%" /> |
-->

---

## AI Disclosure

This app was made using Gemini 4 Neon and ChatGPT 6.3 Astra

---

## Acknowledgements

Built with [FFmpeg](https://ffmpeg.org/), [uv](https://github.com/astral-sh/uv), [MLX](https://github.com/ml-explore/mlx), [`mlx-whisper`](https://github.com/ml-explore/mlx-examples), [`mlx-vlm`](https://github.com/Blaizzy/mlx-vlm), [RapidOCR](https://github.com/RapidAI/RapidOCR), [`pysubs2`](https://github.com/tkarabela/pysubs2), [Pillow](https://python-pillow.org/), [NumPy](https://numpy.org/), [`cutlet`](https://github.com/polm/cutlet), [`pykakasi`](https://github.com/miurahr/pykakasi), [`pypinyin`](https://github.com/mozillazg/python-pinyin), and [`korean-romanizer`](https://github.com/osori/korean-romanizer).

---

## License

Licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**—see [LICENSE](./LICENSE) for full terms. Any derivative work or modified version distributed or offered as a network service must release its complete source code under AGPL-3.0.

The copyright holder retains full rights to sell official builds or offer separate commercial licenses without AGPL-3.0 obligations. External contributions require accepting the [Contributor License Agreement](./CLA.md).

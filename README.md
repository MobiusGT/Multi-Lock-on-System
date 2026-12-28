<div align="center">
  <p>
    <img src="Resources/AppIconStandbyPreview.png" width="256" height="256" alt="Multi Lock-on System macOS subtitle OCR standby app icon" />&nbsp;&nbsp;&nbsp;&nbsp;<img src="Resources/AppIconActiveDock.png" width="256" height="256" alt="Multi Lock-on System macOS subtitle OCR active lock-on app icon" />
  </p>

  <h1>Multi Lock-on System</h1>

  <p>
    Native <strong>macOS subtitle OCR, comparison, timing, translation, and MKV mastering suite</strong> for Apple Silicon. Extract burned-in and bitmap subtitles into clean <code>.srt</code> and styled <code>.ass</code> scripts, compare multiple subtitle tracks side by side, audit and fix timing with native video playback, and export release-ready MKVs.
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
2. **Detect & Decode:** Burned-in videos scan configured crop zones and full-frame sweeps via Apple Vision (with optional red exclusion masks), while bitmap subtitles decode directly with exact timestamps and positioning intact. A **Foreign Reference** subtitle in another language can guide the scan.
3. **Speech-to-Text Cross-Check:** Extracts audio from the selected track to transcribe spoken dialogue and probe gaps where OCR missed a line.
4. **OCR, Romanization & Cleanup:** Runs pluggable local or cloud Vision OCR using your Show Glossary and style samples, then applies offline phonetic romanization, cleanup rules, and multi-signal anomaly flagging.
5. **Review, Compare & Time:** Triage flagged lines, cross-check against audio transcripts, diff up to 4 subtitle tracks in **Sub Compare**, polish timing with live A/B playback in **Timing Fixer**, generate **AI Drafts**, auto-extract **Show Glossaries**, or refine individual lines with the **Dialogue Polisher**.
6. **QC & Export:** Watch the episode in **Theater QC**, inspect `.ass` fonts and rendered frames, rename or generate spoiler-free MKV chapters, and export `.srt`, `.vtt`, styled `.ass`, Blu-ray `.sup`, searchable diff PDFs, or a **Verified Master** MKV.

---

## Feature Highlights

Current release: **`v1.3.0`**, the first one since `v1.1.0`. Version `1.2.0` was never published, so this release brings its features too.

| Area | What You Get |
| :--- | :--- |
| **Sources** | Lossless ingestion of decrypted Blu-ray `BDMV/` folders and `.mpls` playlists, **Media Relinking** for moved files, **Source Pre-Flight** checks for framing and integrity, and broadcast captions (EIA-608 `.scc`, ARIB STD-B24). |
| **Extraction** | Apple Vision OCR that knows your confirmed glossary names and a separate **Subtitle OCR Language**, scans guided by a **Foreign Reference** subtitle with **Fill from Foreign Sub** for lost lines, **Selective Re-Extraction**, local vocal isolation, opt-in SDH cues from Apple SoundAnalysis, and an **Engine Shootout** by WER and CER. |
| **Characters & Signs** | A **Character Sheet** with a confirmed Voice Bank, a **Signs & Songs Track Builder**, opt-in raw Japanese sign OCR with positioned translations, and a BT.2390 HDR-aware eyedropper. |
| **Translation** | Translate or relay `.ass`, `.srt` and `.vtt` files with no video attached, using Apple Translation or your configured AI engine. |
| **Review** | **Sub Review** in **Classic**, **Gallery** and **Frame & Subtitle** with live video at the exact line, trackpad zoom and an Accelerate spectrogram. **Intelligent Cue Split**, per-cue text and timing locks, a Pop-Out Monitor, game controller support in Theater QC, and Translator Notes. |
| **Subtitle Files** | Lossless `.ass`/`.ssa` and clean `.srt`/`.vtt` import into Sub Review, with or without a video. Exported `.ass` files carry review data in hidden `mls:` comments, so edits, locks and approvals come back. **Clean Copy** leaves them out. |
| **Karaoke Effects** | **619 curated presets** with Line Scenes, two-line handoffs, bounce guides and trails, particles, gradients and vocalists. Aegisub `kara-templater` scripts run in a sandboxed Lua 5.1. |
| **Karaoke Timing** | Syllable timing with MMS 300M Karaoke, line by line in one batch or over a whole song for pasted lyrics. **Suspect Lines** and **Retry Timing** find and repair weak lines, **Tap Timing** sets them by hand, and SubRoformer separates vocals in native Core ML. |
| **Songs** | One **Songs** library per show. Saved openings and endings are recognized by their sound to about 10 ms, also when a version is cut short. **Fix OP/ED** previews every change, and **Apply Automatically** is off until you turn it on for a song. |
| **Mastering** | **Verified Master** exports that replace an earlier file only after every check passes, read-only AudioQC, Rendered Subtitle QC, **Season Auto-Master**, paired `eng`/`enm` honorifics tracks, and a pure-Swift ASS to Blu-ray PGS `.sup` encoder. |
| **Projects** | `.csv`/`.xlsx` round trips with conflict review, SHA-256 verified `.stts` backups, and episode checkpoints with visual diff. |
| **Everywhere** | An **Activity Bar** at the bottom of the window and a native menu bar monitor for running work, lists and galleries built for 120 Hz ProMotion, a skippable three-part introduction with the original CC0 sample *Rooftop Signal*, a **Command Palette** (`⌘K`), four non-AI Shortcuts actions, opt-in Spotlight indexing, rotating diagnostic logs without secrets, and the headless `mls-cli`. |

---

## Workspaces

Nine sidebar workspaces, each one keystroke away:

| Shortcut | Workspace | What It Does |
| :---: | :--- | :--- |
| `⌘1` | **Capture & Queue** | Add media, draw crop zones and exclusion masks, run the batch queue, and toggle the embedded **Season Consistency** dashboard (`⇧⌘L`) for cross-episode glossary, honorifics, font and QC drift. |
| `⌘2` | **Bitmap Subs** | Decode Blu-ray PGS, MKV-embedded PGS/VobSub, and DVD VobSub with exact timestamps and positioning, with an optional Foreign Reference. |
| `⌘3` | **Flagged Review** | Triage anomaly-flagged cues with J/K stepping, Space preview, separate Approve Text / Approve Timing, and bookmarks. |
| `⌘4` | **Sub Review** | Cross-check OCR against audio transcripts and live video, edit inline, and drop in an existing subtitle file to start or replace an episode. |
| `⌘5` | **Presets & Glossary** | Manage Show Presets, Show Glossaries, the Glossary Auto-Extractor, preset bundles, and the **Songs** of each show. |
| `⌘6` | **Sub Compare** | Zero-AI word diff across up to 4 subtitle tracks, 50 ms Start/End timing diff, a magnetic multi-cue timeline, and searchable vector diff PDFs; AI Conflict Judge is opt-in. |
| `⌘7` | **Timing Fixer** | Zero-AI timing audit against scene cuts and speech envelopes, with global offset/FPS drift detection and one-click shift or rescale. |
| `⌘8` | **AI Drafts** | Opt-in `.ass` drafts with confidence-scored cue cards, plus **Translate CC** and **Translate Foreign Subs** for subtitle files with no video. |
| `⌘9` | **Karaoke** | Bilingual `\k` / `\kf` OP/ED karaoke: TV-vs-Full lyric detection, syllable alignment, a preset library with live previews, a Customizer, vocalists, templates, Classic Fansub layout, and vertical Japanese. |

Press `⌘K` for the Command Palette, `⌘/` for keyboard shortcuts, and `⌃⌘T` for Theater QC. Settings (`⌘,`) holds Dependencies, Engines, and locally stored API keys.

---

## Supported Formats

| Category | Formats |
| :--- | :--- |
| **Video & Disc Sources** | `.mkv`, `.mp4`, `.mov`, `.webm`, `.ts`, DVD `VIDEO_TS` (`VOB`+`IFO`), DVD `.iso`, decrypted Blu-ray `BDMV/` and `.mpls` |
| **Bitmap Subtitles** | Blu-ray PGS (`.sup`), MKV-embedded PGS & VobSub, VobSub (`.idx`/`.sub`) |
| **Text Subtitles** | `.ass`, `.ssa`, `.srt`, `.vtt`, MP4 `mov_text` |
| **Broadcast Captions** | EIA-608 `.scc`, ARIB STD-B24 (`.arib`, `.b24`) |
| **Karaoke & Lyrics** | `.ass` with `\k`/`\kf`, Aegisub karaoke templates, `.lrc` |
| **Exports** | `.ass`, `.srt`, `.vtt`, Blu-ray `.sup`, remuxed `.mkv` (with fonts & chapters), searchable Diff `.pdf`, `.csv`, `.xlsx`, Markdown and JSON release reports |
| **Projects** | `.zgmfx` episode bundles, `.stts` project archives, Show Preset `.json` bundles, `.gatx` karaoke presets |

---

## Installation

### Requirements

- **OS & Chip:** macOS 27.0 or later on **Apple Silicon (`arm64`)** only.
- **Runtime Dependencies:** `ffmpeg`, `ffprobe`, and `uv` (detected automatically from Homebrew/`PATH` or installed via **Settings > Dependencies**; optional Python extras download on demand).
- **Permissions:** No Screen Recording or Accessibility permissions required—files are processed locally (App Sandbox is disabled to spawn `ffmpeg`, `ffprobe`, and the local Python worker). Optional API keys are stored in an owner-only plaintext secrets.json file in Application Support, excluded from backups. Re-enter previously saved keys and LAN tokens in Settings once. There is no automatic migration.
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

`./build.sh` builds the `arm64` release binary with SwiftPM, bundles `worker/` with a SHA-256 `worker-manifest.json`, runs `tools/check-bundle.sh`, and installs `~/Applications/Multi Lock-on System.app`. `--open` launches it and `--debug` makes a debug build. `./tools/make_dmg.sh` packages the `.dmg` and its `.sha256` into `dist/`.

### Run the Tests

```zsh
swift test
(cd worker && uv lock --check && uv run --locked --extra dev --extra mastering --extra romanize pytest)
./tools/grid-lint.sh
./tools/selftest.sh
```

`selftest.sh` needs a built app and the worker environment from the `pytest` step. It uses a temporary store.

### Command Line (`mls-cli`)

`mls-cli` ships inside the app, works offline and never calls AI:

```zsh
cli="/Applications/Multi Lock-on System.app/Contents/MacOS/mls-cli"
"$cli" qc episode.ass --json
"$cli" export episode.ass --format vtt --output episode.vtt
"$cli" verify-archive episode.stts
"$cli" sample --output-dir ./sample
```

Builds from source install to `~/Applications` instead.

---

## Tech Stack

| Component | Technology | Description |
| :--- | :--- | :--- |
| **Desktop App** | Swift 6.4, SwiftUI, AppKit, SwiftData | Native macOS 27 workspace with Liquid Glass UI, local job/cue persistence, a native menu bar monitor, 120 Hz lists, undoable editing, and saved credential storage. |
| **Video & Subtitle Engine** | [`PsychoFrame v0.4.2`](https://github.com/MobiusGT/Psycho-Frame) (VideoToolbox, `AVSampleBufferDisplayLayer`, `libass`) | Native HDR/EDR playback, decrypted Blu-ray and PGS reading, rendered subtitle inspection, MKV `PixelCrop*` geometry, frame-accurate scrubbing, GPU deinterlacing, dual live `.ass` A/B slots, in-memory font loading, off-clock frame capture, and audio waveform peaks. |
| **On-Device Apple Frameworks** | SpeechAnalyzer, Foundation Models, Translation, SoundAnalysis, Natural Language | Optional transcription, enrichment, translation, sound-event captions and season search that run on this Mac. |
| **Native OCR, PDF & Media** | Apple Vision, Accelerate, CoreText, CoreGraphics, `ffmpeg`, `ffprobe` | Stage 1 cue scanning (`VNRecognizeTextRequest`), spectrograms and song matching, `.ass` font & glyph inspection, searchable diff PDF rendering, stream probing, and MKV remuxing. |
| **Karaoke Engine** | Swift, `libass`, sandboxed Lua 5.1.5, Aegisub `karaskel` / `kara-templater` | Deterministic `.ass` effects with an event limit for each line. Every template runs in a new interpreter with limits for memory and time, without file or system access. |
| **Karaoke Audio (Optional)** | Core ML, MLX, SubRoformer, Mel-Band and BS-RoFormer, MMS 300M Karaoke, Qwen3-ForcedAligner | Vocal separation and forced syllable alignment on this Mac. The MMS 300M Karaoke weights are for non-commercial use only. |
| **Worker Runtime** | Python 3.11+, `uv`, Pillow, NumPy, `pysubs2`, `httpx` | Local NDJSON stdio worker with SHA-256 stage caching, checkpointed batching, and unified memory cleanup. |
| **Pluggable Local & Cloud AI** | Apple Silicon MLX, ONNX/RapidOCR, Local & Cloud STT / LLM APIs (including Gemini Helium) | Modular Speech-to-Text, Vision OCR, Translation QA, AI Drafts, Glossary Extraction, Dialogue Polishing, and Spoiler-Free Chapter Generation—fully offline or hybrid. |
| **Romanization** | `cutlet`, `fugashi`, `pykakasi`, `pypinyin`, `korean-romanizer` | Offline phonetic romanization (Japanese ASCII Modified Hepburn without macrons, Chinese, Korean). |
| **Speaker Stitching** | `microsoft/wavlm-base-plus-sv`, `transformers`, `torch` (optional `diarization` extra) | Cross-chunk speaker matching with offline spectral/overlap fallback when the extra or weights are absent. |

---

## Visuals

*Screenshots not yet committed—dark-mode captures from seeded mock data will be added once native `screencapture` output is available.*

<!--
| Capture & Queue | Flagged Review |
| :---: | :---: |
| <img src="docs/assets/capture-queue.png" alt="Multi Lock-on System Capture and Queue workspace with Bottom and Top subtitle crop zones and red Exclusion Masks on macOS" width="100%" /> | <img src="docs/assets/flagged-review.png" alt="Multi Lock-on System Flagged Review triage queue showing inline OCR diff strip and cropped subtitle frame" width="100%" /> |
| **Sub Review** | **Engines & Pipeline Settings** |
| <img src="docs/assets/stt-compare.png" alt="Multi Lock-on System 4-layer Sub Review inline editor aligning cropped subtitle frames with romanized and English audio transcripts" width="100%" /> | <img src="docs/assets/settings-engines.png" alt="Multi Lock-on System Settings panel for pluggable local MLX and cloud Vision OCR pipeline stages on Apple Silicon" width="100%" /> |
-->

---

## AI Disclosure

Multi Lock-on System was built with AI assistance from OpenAI GPT-6.3 Astra, Google Gemini 4 Neon, and Anthropic Claude Opus 5.6 for architecture, implementation, and cross-review.

AI features in the app are optional. The app ships no model weights: local models are downloaded only when you choose them, and cloud engines run only with your own API key. See [Third-Party Notices](./THIRD_PARTY_NOTICES.md) for every model, library and license.

---

## Acknowledgements

Built with [`PsychoFrame`](https://github.com/MobiusGT/Psycho-Frame), [FFmpeg](https://ffmpeg.org/), [`zimg`](https://github.com/sekrit-twc/zimg), [`dav1d`](https://code.videolan.org/videolan/dav1d), [`libass`](https://github.com/libass/libass), [uv](https://github.com/astral-sh/uv), [MLX](https://github.com/ml-explore/mlx), [RapidOCR](https://github.com/RapidAI/RapidOCR), [`pysubs2`](https://github.com/tkarabela/pysubs2), [Pillow](https://python-pillow.org/), [NumPy](https://numpy.org/), [`cutlet`](https://github.com/polm/cutlet), [`fugashi`](https://github.com/polm/fugashi), [`pykakasi`](https://github.com/miurahr/pykakasi), [`pypinyin`](https://github.com/mozillazg/python-pinyin), and [`korean-romanizer`](https://github.com/osori/korean-romanizer).

---

## License

Licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**—see [LICENSE](./LICENSE) for full terms. Any derivative work or modified version distributed or offered as a network service must release its complete source code under AGPL-3.0.

The copyright holder retains full rights to sell official builds or offer separate commercial licenses without AGPL-3.0 obligations. External contributions require accepting the [Contributor License Agreement](./CLA.md).

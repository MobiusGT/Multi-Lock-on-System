# MLS v1.2.0 FOSS Reference Brief — Mastering, Fonts, Timing & ASS Hygiene

Purpose: Distilled architecture and edge-case rules for **Wave 12-4** (Python worker) and **Wave 12-9** (Mastering & Export) so agents never clone or scan external FOSS repos.

---

## 1. Font Collection & Variable Fonts — `FontCollector` (MIT)

- **PyPI Package:** `FontCollector>=4.0` (Python `>=3.10`, import module `font_collector`, CLI scripts `fontcollector` and `mkvfontvalidator`).
- **Dependency Strategy:** Add `FontCollector>=4.0` to a dedicated worker optional extra (e.g., `mastering`) in `worker/pyproject.toml`. Once synced in Wave 12-4, inspect `font_collector`'s public Python exports (`__all__` / `font_collector.__main__`) and wrap it in a thin ~60-line adapter (`font_mastering.py`) rather than hand-rolling OpenType/cmap glyph scanning.
- **Core Capabilities to Wrap (Do NOT Reimplement):**
  - **Variable-Font OTC Synthesis:** `libass` does not natively support OpenType variable fonts; `FontCollector` automatically generates an OpenType Font Collection (`.ttc`/`.otc`) simulating VSFilter/GDI named/default instances.
  - **Glyph Coverage Validation:** Scans every character actually rendered per style and inline `\fn`/`\b`/`\i` override, while ignoring Unicode *Default Ignorable* code points (zero-width joiners, bidi controls, soft hyphens) so they never produce false "missing glyph" errors.
  - **Search Scope Controls:** Always pass project/bundle font directories recursively, support `--exclude-system-fonts` for reproducible release muxing, and expose `--collect-draw-fonts` (off by default unless vector drawings require a font).
  - **MKV Font Validation & Replacement:** Use `mkvfontvalidator` semantics (and `--delete-fonts` behavior when replacing existing MKV attachments) so stale or broken attachments never survive a remux.
- **Mandatory Hardening Rules (from `muxtools` + `FontCollector` integration):**
  - **Illegal `/` Font Names:** Sanitize `/` characters in font family or attachment filenames before writing temp files or invoking `mkvmerge` (prevents path-splitting errors on macOS).
  - **Duplicate Subset Deduping:** Hash collected font payloads (SHA-256) and deduplicate identical binaries/subsets across merged `.ass` scripts (main dialogue + OP/ED templates + `S-057` karaoke) before attaching to MKV.
  - **MIME Types for `mkvmerge`:** Attach `.ttf`/`.ttc` as `application/x-truetype-font` (or `font/ttf` / `font/collection`) and `.otf` as `application/vnd.ms-opentype` (or `font/otf`), matching existing `MKVMuxer.swift` conventions.

---

## 2. Exact Frame-Boundary & VFR Timing — `VideoTimestamps` (MIT)

- **PyPI Package:** `VideoTimestamps>=1.3.0` (import module `video_timestamps`, MIT license).
- **Why Wrap It:** Naive `round(frame * 1000 / 23.976)` drifts by 1 frame across a 24-minute episode and fails completely on VFR (hybrid 23.976/29.97/59.94) anime rips. `VideoTimestamps` recovers exact per-frame PTS in ms/ns and converts `frame <-> time` matching Aegisub / Matroska centisecond rounding.
- **Aegisub Centisecond Frame-Snapping Rule (Canonical Formula):**
  - ASS timestamps have **10 ms (centisecond)** precision, while frames sit at arbitrary PTS values `t[k]`.
  - A frame `k` owns the half-open display interval `[mid(k-1, k), mid(k, k+1))` where `mid(a, b) = (t[a] + t[b]) / 2`.
  - **Start time of frame `k`:** `ceil_cs(mid(k-1, k))` (or `0` for `k == 0`) — guarantees the subtitle first renders *on* frame `k`, never 1 frame early on `k-1`.
  - **End time (exclusive) after frame `k`:** `ceil_cs(mid(k, k+1))` — guarantees the subtitle vanishes *on* frame `k+1`, never bleeding 1 frame late.
- **Where MLS Uses It (Wave 12-4 / 12-5):**
  - Snapping `stable-ts` / CTC forced-alignment word/cue edges and `SceneCutDetector` (`0.30` major cut) keyframes to exact frame boundaries without 1-frame flashbleed.
  - Shifting merged OP/ED templates or `.zgmfx` karaoke bundles by exact frame offsets rather than floating-point milliseconds.

---

## 3. ASS Merge, Shifting & Streaming-Rip Cleanup — `muxtools` Rules (MPL-2.0)

*Reference only — do **not** add `muxtools` as a runtime dependency (it pulls VapourSynth/encoding toolchains). Implement these compact guardrails directly in MLS's Kit/Worker:*

1. **Resolution & Layout Parity on Merge (`SubFile.merge` rules):**
   - Compare `PlayResX`/`PlayResY` and `LayoutResX`/`LayoutResY` of every merged script (Main + OP/ED Templates + Karaoke).
   - Never silently merge mismatched resolutions: emit a structured warning and either scale coordinates/font sizes (`PlayRes` rescale) or block merge if `ScaledBorderAndShadow` differs (`yes` vs `no`).
   - Namespace colliding `[V4+ Styles]` names across merged scripts (e.g., if an OP template defines `Default`, rewrite its style name and `Dialogue:` references to `OP_Default` before merging).
   - Preserve `[Aegisub Project Garbage]` / `YCbCr Matrix` (`TV.709` for HD anime) consistently.

2. **Frame-Aware Shifting & Bounds Guard (`SubFile.shift` rules):**
   - Support explicit `OutOfBoundsMode` when shifting cues or OP/ED templates:
     - `clamp`: clamp negative start times to `0:00:00.00` (drop cues whose end `<= 0`).
     - `drop`: remove any cue starting before `0` or past video duration.
     - `error`: abort with a clear diagnostic rather than silently producing negative ASS timestamps.

3. **Streaming-Rip Cleanup (`unfuck_cr` / `.srt -> .ass` rules):**
   - Normalize Crunchyroll/Erai-style anomalies on imported `.ass`/`.srt` tracks:
     - Handle `Default` + `Alt` / `Overlap` / `Italics` / `Flashback` / `Top` style families cleanly (including broken capitalization variants like `default`, `italics`, `main` found in streaming rips).
     - Strip redundant leading/trailing `\N`, collapse accidental double spaces, and convert straight quotes/ellipses only when requested by preset.
     - **All-Caps Sign Heuristic (`.srt -> .ass`):** Flag lines that are purely uppercase ASCII (ignoring punctuation/numbers, length `>= 3` letters, not common acronyms like `OK`/`TV`/`DNA`/`FBI`) as candidate `Sign` / Typeset lines rather than dialogue.
     - **Chapter Parsing:** Always strip UTF-8 BOM (`\ufeff`) when reading OGM/XML chapter files so chapter 1 (`00:00:00.000`) is never silently dropped.

---

## 4. Last-Mile `.ass` Round-Trip & Bitmap OCR Patterns

- **Non-Destructive Aegisub Round-Trip Metadata (`Akatsumekusa InlineStorage` / `TypesettingTools` pattern):**
  - Store MLS provenance (`cueID`, `speakerID`, `honorificsSpan`, `confidence`) inside dedicated ASS `Comment:` lines or trailing `{=mls:...}` comment blocks using compact key-value serialization.
  - Never mutate unknown `{...}` override blocks blindly when applying bulk tag adjustments (preserve `\t(...)` transforms and `\clip(...)` / `\iclip(...)` vector drawings intact; parse tag boundaries with a parenthesis-aware tokenizer, never naive regex).
- **Bitmap Subtitle Edge Cases (`TeroSubtitler` / `subtitles-ai-ocr` patterns):**
  - **PGS (`.sup`):** Handle multi-object compositions (split top-sign + bottom-dialogue in a single Display Set) by emitting separate spatial crops/events rather than merging into one full-frame bounding box; treat empty Display Sets (0 objects) strictly as clear-screen end timestamps.
  - **Vision LLM OCR Batching:** Group consecutive identical or near-identical bitmap frames (perceptual hash distance below threshold) before OCR to cut token spend and prevent duplicated subtitle cues across fades.
# Multi Lock-on System

A native macOS 26+ (Swift 6.2 / SwiftUI) app paired with a local `uv`-managed Python worker that extracts hardcoded (burned-in) subtitles from video files into high-accuracy `.srt` and styled `.ass` files.

**Repository:** <https://github.com/MobiusGT/Multi-Lock-on-System>

## Highlights

- **Maximum OCR Accuracy:** Dual-engine verification combining fast native Apple Vision baseline detection with batched Vision LLM contact sheets, Target Style Samples, red Exclusion Masks (`ffmpeg drawbox`), temporal-median noise reduction, frame-accurate binary-search boundaries, and Subtitle Edit-style cleanup.
- **Zero Silently Missed Lines:** Audio Speech-to-Text (`mlx-whisper` by default, with `ffprobe` language-matched Audio Track Selection) cross-checks spoken segments against OCR cues and probes silent gaps automatically.
- **Pluggable Modular Pipeline:** Swap engines independently per stage (Stage 1 Cue Detection, Stage 1.5 Audio STT, Stage 2 Vision OCR, Stage 2.5 Romanizer & STT Translator, Stage 3.5 Translation QA) via `Settings > Engines & Pipeline` or toolbar Pipeline Presets (`Max Accuracy`, `100% Local Offline`, `Fast Draft`).
- **Resumable Per-Stage Cache:** Intermediate artifacts persist under `~/Library/Application Support/Multi Lock-on System/jobs/<jobID>/` so swapping an engine or editing the Show Glossary re-runs only affected stages.
- **One-Click Dependency Setup & Auto-Synced Worker:** Manage `uv`, `ffmpeg`/`ffprobe`, modular `.venv` extras, and local MLX model caches inside `Settings > Dependencies` with automatic worker source syncing on app launch.
- **Dual Review Workspaces:** Rapid `Flagged Review` triage (`Return` to verify) plus a dedicated 4-layer `STT Compare` inline editor showing cropped frames, `⌥Space` cue audio playback while typing, Original STT, Romanization, and English STT Translation side by side.

## Requirements

- macOS 26.0+ (Apple Silicon recommended for Neural Engine & MLX acceleration)
- Swift 6.2+ toolchain (to build from source)

## Build & Run

```zsh
./build.sh --open
```

`build.sh` compiles `MultiLockOnSystem`, bundles `worker/` into `Multi Lock-on System.app/Contents/Resources/worker/`, builds the Liquid Glass app icon, installs `~/Applications/Multi Lock-on System.app` (non-sandboxed), and opens it.

## Project Structure

- `docs/` — [BRIEF.md](docs/BRIEF.md), [DESIGN.md](docs/DESIGN.md), [STORIES.md](docs/STORIES.md), [GLOSSARY.md](docs/GLOSSARY.md)
- `design/` — `DESIGN-SYSTEM.md` (shared Swift tokens) and `KIT.md` (3 specialized custom controls)
- `Sources/MultiLockOnSystemKit/` — Pure Swift logic (engine registry, cleanup, diffing, exporters, cache, worker protocol)
- `Sources/MultiLockOnSystem/` — Native SwiftUI macOS 26 app
- `Tests/MultiLockOnSystemKitTests/` — Swift Testing unit tests
- `worker/` — `uv`-managed Python worker (`multi_lock_on_system_worker`)
- `tools/` — Snapshot, self-test, layout-grid lint, and icon build scripts

<!-- PROJECT_ID: multi-lock-on-system | REPO: Multi-Lock-on-System -->
Guardrail (Coding Prompts Only): Every coding or implementation prompt (any prompt that edits files, writes code, or runs builds/tests) must begin with a matching `PROJECT_ID: multi-lock-on-system` on Line 1. Exception: when continuing an already-authorized task in the same session, a standalone continuation prompt matching `^\s*(please\s+)?(continue|keep going|proceed|resume|go on|carry on)(\s+please)?[\s.!]*$` (case-insensitive, with no other instructions and no `PROJECT_ID:` header) is allowed without `PROJECT_ID:`; any prompt with extra text (e.g. "continue implementing foo") or a mismatched `PROJECT_ID:` still requires a matching `PROJECT_ID: multi-lock-on-system`. If a coding prompt is missing `PROJECT_ID` (outside that exception) or it does not match `multi-lock-on-system`, STOP IMMEDIATELY without reading files, editing code, or running commands, and reply ONLY with: `WRONG PROJECT: Prompt targets <X>, but this workspace is multi-lock-on-system.` (Do NOT trigger this guardrail on pure planning, brainstorming, or Q&A prompts.)

# Multi Lock-on System

@AGENTS.md

`AGENTS.md` is the single source of truth for project rules, invariants, verification and commit policy. This file keeps only Claude-specific quick references.

Read [docs/FILE-MAP.md](docs/FILE-MAP.md) first to find a file or symbol, and update it whenever you add, move, rename or remove a file. Link to it and never copy its contents here. Use `swift-lsp` for symbols, references and quick diagnostics before a build.

## Layout

- `Sources/MultiLockOnSystem/` — Native SwiftUI macOS 27 app (`App.swift`, views, `UI/` tokens, `DesignKit/` specialized controls).
- `Sources/MultiLockOnSystemKit/` — Pure Swift logic with no SwiftUI (dependency resolver, worker sync plan, model cache scanner, engine registry, Dock icon policy, cleanup, exporters, linters and aggregators).
- `Tests/MultiLockOnSystemKitTests/` — Swift Testing unit tests.
- `worker/` — `uv`-managed Python worker (`multi_lock_on_system_worker`) bundled into `Resources/worker/` by `build.sh`.
- `Icon/` — Source artwork (`Icon/source/`), standby Liquid Glass bundle (`Icon/AppIcon.icon`), and active lock-on Liquid Glass bundle (`Icon/AppIconActive.icon`).
- `docs/` — `BRIEF.md`, `DESIGN.md`, `FILE-MAP.md` (index of `file-maps/`), `GLOSSARY.md`, `STORIES.md`.
- `design/` — `DESIGN-SYSTEM.md` and `KIT.md`.

## Commands

- Build and install: `./build.sh` (add `--debug` while iterating, `--open` to restart the app).
- Unit tests: `swift test --scratch-path ~/Library/Developer/MultiLockOnSystem/test-build`.
- Self-test: `tools/selftest.sh` (runs against a `/tmp` store; exits 0 when every check passes).
- Snapshots: `tools/snap.sh` (writes `/tmp/MultiLockOnSystem-shots/<page>-<mode>.png` + `-layout.json`).
- Layout grid checks: `tools/grid-lint.sh` and `swift tools/check-layout.swift /tmp/MultiLockOnSystem-shots/*-layout.json`.
- App icons: `tools/make_icon.sh` and `tools/icon_review.sh`.

# Multi Lock-on System

A native macOS 26+ SwiftUI app (`Multi Lock-on System.app`) paired with a local `uv`-managed Python worker (`multi_lock_on_system_worker`) that extracts hardcoded subtitles into `.srt` and styled `.ass` files.

Design rules: `design/DESIGN-SYSTEM.md` and `design/KIT.md`. Use their tokens; never raw colors, radii, or durations.

## Layout

- `Sources/MultiLockOnSystem/` — Native SwiftUI macOS 26 app (`App.swift`, views, `UI/` tokens, `DesignKit/` specialized controls).
- `Sources/MultiLockOnSystemKit/` — Pure Swift logic with no SwiftUI (dependency resolver, worker sync plan, model cache scanner, engine registry, Dock icon policy, cleanup, exporters).
- `Tests/MultiLockOnSystemKitTests/` — Swift Testing unit tests.
- `worker/` — `uv`-managed Python worker (`multi_lock_on_system_worker`) bundled into `Resources/worker/` by `build.sh`.
- `Icon/` — Source artwork (`Icon/source/`), standby Liquid Glass bundle (`Icon/AppIcon.icon`), and active lock-on Liquid Glass bundle (`Icon/AppIconActive.icon`).
- `docs/` — `BRIEF.md`, `DESIGN.md`, `GLOSSARY.md`, `STORIES.md`.
- `design/` — `DESIGN-SYSTEM.md` and `KIT.md`.

## Build and check

- Build and install: `./build.sh` (add `--debug` while iterating, `--open` to restart the app).
- Unit tests: `swift test --scratch-path ~/Library/Developer/MultiLockOnSystem/test-build`.
- Self-test: `tools/selftest.sh` (runs against a `/tmp` store; exits 0 when every check passes).
- Snapshots: `tools/snap.sh` (writes `/tmp/MultiLockOnSystem-shots/<page>-<mode>.png` + `-layout.json`).
- Layout grid checks: `tools/grid-lint.sh` and `swift tools/check-layout.swift /tmp/MultiLockOnSystem-shots/*-layout.json`.
- App icons: `tools/make_icon.sh` and `tools/icon_review.sh`.
- Never test against the real store in `~/Library/Application Support/Multi Lock-on System/`.
- Follow `docs/GLOSSARY.md` for all visible UI copy.

## Git

- Commit one story per commit (`docs/STORIES.md`), updating the story status to `done` in the same commit.

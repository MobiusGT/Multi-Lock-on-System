<!-- PROJECT_ID: multi-lock-on-system | REPO: Multi-Lock-on-System -->
Guardrail (Coding Prompts Only): Every coding or implementation prompt (any prompt that edits files, writes code, or runs builds/tests) must begin with a matching `PROJECT_ID: multi-lock-on-system` on Line 1. If a coding prompt is missing `PROJECT_ID` or it does not match `multi-lock-on-system`, STOP IMMEDIATELY without reading files, editing code, or running commands, and reply ONLY with: `WRONG PROJECT: Prompt targets <X>, but this workspace is multi-lock-on-system.` (Do NOT trigger this guardrail on pure planning, brainstorming, or Q&A prompts.)

# Multi Lock-on System

Read [docs/FILE-MAP.md](docs/FILE-MAP.md) first for symbol and file lookup instead of broad repo greps, then the map of the area in `docs/file-maps/`. Update that map in the same commit whenever you add, move, rename or remove a file. Link to the maps and never copy their contents here. Read the files they mark as oversized by symbol (`swift-lsp`), never whole.

Build a native Swift + SwiftUI subtitle extraction and review app for macOS 27+ on Apple Silicon (arm64 only). Keep the UI in `Sources/MultiLockOnSystem/` and reusable Swift logic in `Sources/MultiLockOnSystemKit/` without SwiftUI. The app target defaults to MainActor isolation. Keep process, decoding and model work away from UI updates. Respect task cancellation and transfer Sendable values across isolation boundaries.

The local uv-managed Python package `multi_lock_on_system_worker` lives under `worker/src/` and ships in `Resources/worker/`. Keep secrets in Keychain and scope worker credentials to the selected role and endpoint. Every LLM worker command (`polishLine`, `generateAIDraft`, `extractGlossary`, `generateChapters`) needs an explicit `PRIMARY` credential-binding branch in `WorkerLaunchConfiguration.validated(for:)`; a missing branch silently clears its credentials. Preserve loopback and LAN servers and the nil initial prompt required by anime-whisper. Never overwrite source media.

`PsychoFrame v0.4.2` is the sole embedded playback engine (always verify public symbols in its `docs/INTEGRATION.md`). Opt in explicitly via `enabledCapabilities` and keep `embeddedSubtitlePolicy = .off`. Observe `PlaybackClock` only inside leaf timecode/scrubber/playhead views, always `await controller.teardown()` on close/media replacement/termination, and set `audioOutputEnabled: false` in automated tests. The player of a line in Sub Review (Classic, Gallery and Frame & Subtitle) shows live video only: it waits at the exact start of the line behind a dark canvas and never shows a still. Stills belong to the filmstrip of Gallery, and **Media Offline** stays. Its frame steps are silent. Theater QC keeps `.frameStepAudioBurst`. Register every app-owned `PsychoFramePlayerController` in `AppModel.playbackControllers` (`Models.swift`): `teardownAllPlaybackControllers()` runs from `ContentView.onDisappear` and the `.terminateLater` quit path in `App.swift`, and each owning view pauses or tears down its player in `.onDisappear`. `AudioWaveformPeaks.startTime` is raw container `rawPTS` (offset it against `probe.startTime` via `timebase`); transport, `playRange`, `captureFrame` and `VideoPacketIndex` use normalized 0-based time. Licensing: `AGPL-3.0` + `PsychoFrameDeps-gpl.xcframework` (`deps-0.4.0`, `GPL-3.0`) is Section 13 compatible for FOSS releases; proprietary commercial builds require the future LGPL `PsychoFrame` xcframework flavor.

## Performance

- **120 Hz is a permanent target:** the main thread is busy for at most 8.33 ms in a frame (p95) while someone scrolls, types, drags a divider or resizes a window. Measure Sub Review with `APP_SNAPSHOT_PAGES=stt-scroll` in a release build.
- Let each row and leaf view observe only what it shows. No page body reads what changes with every letter, frame or scroll step.
- Improve frame times opportunistically in files that a task has open already. Never widen the scope for it, and never add a cache, a layer or a dependency for speed that nobody measured.

## App and design

- Sub Compare defaults to a zero-AI, Diffchecker-style word diff across loaded subtitle tracks. AI STT transcription, translation, romanization and AI Conflict Judge are strictly opt-in.
- All Japanese romanization (S-045, S-051, S-053, S-057 and Sub Compare) uses ASCII Modified Hepburn without macrons. Use shi, chi, tsu, fu, j, particles wa/e/o, long vowels ou/uu/ei, n' before vowels or y, and tch. Set cutlet use_foreign_spelling=False.
- S-055 exports searchable vector diffs with CoreGraphics and CoreText, never ImageRenderer. Support Full and Condensed, Dark and Light, [Sign] tags with collapsed motion-tracked runs, optional existing AI Translation and Romaji, a timing-divergence footnote and clickable PDF outlines.
- S-056 Hybrid Spoiler-Free Chapters uses zero-AI structural detection and renaming. Any video can opt into single-shot AI scene chapters with spoiler-free dynamic multi-part names and Unsure flags with a best guess. Preview the first and last 30 seconds or one clip under 30 seconds. Offer Confirm, Edit and Delete before FFMETADATA1 muxing.
- S-057 Bilingual Karaoke detects TV vs. Full lyrics and uses ASR anchors to extract the TV cut from Full lyrics. Sync optional Japanese and Romaji with \k or \kf. Default to Classic Fansub (Romaji Top / Japanese Bottom). Vertical Left or Right Japanese uses an @ vertical font, \frz-90 and safe \pos.
- S-120 Karaoke animations combine line entrances and exits with syllable beats. \p drawings, \clip and \move are permitted **strictly for Karaoke** lines, imported or fresh, never for dialogue or signs. Video re-encoding stays banned. Without a beat a line stays one event, or two when it slides in and out. With one, each syllable gets \an5 events before, while and after it is sung, in whole hundredths of a second that never overlap. A line without an animation exports byte for byte as before. Nothing animates a line but the user.
- S-121 Karaoke templates (Aegisub `kara-templater`, imported or built in) run in sandboxed Lua 5.1 **strictly for Karaoke**, only through `KaraokeLuaRuntime`: a new interpreter per run, off the main thread, with limits for memory, time, steps and lines. Never add `os`, `io`, `debug`, `package` or bytecode to `Sources/CLua51/`, mark every change to its vendored files with `MLS`, and call `clua51_work` in each C loop that a script can make long. Re-Apply replaces only the `fx` lines of its own block. Template and `fx` lines are stored as they came. Without an imported block `.ass` files stay byte for byte the same. Test scripts and lyrics are original CC0, never copyrighted ones.
- Keep dialogue word diffs, ASS metadata and timestamps separate on Sub Compare cards. Show Style for ASS, Actor only when populated and `Effects: Yes` only when effects exist. Omit Layer and all margins. Describe effects in plain English on hover, falling back to raw tags when too verbose.
- Compare Start and End independently against the baseline or peer cue with a 50 ms match tolerance.
- The Timing Fixer tab (S-054) audits `.ass` and `.srt` against scene cuts and local waveform RMS speech envelopes without Cloud AI. Detect global offset and FPS drift (23.976, 24.000, 25.000) and offer a one-click shift or rescale.
- Timing Fixer works with one video and its own audio and cuts only. Leave two-audio comparison and cross-release Blu-ray ↔ WebDL batch sync to Sushi.GS. Permanently exclude Aegisub Round-Trip Sync and Finder “Open With” associations. Smart drops onto the app icon or window are allowed.
- Give long or high-CPS dialogue extra reading time and relaxed audit tolerance only within free space. Never extend through dialogue or a major visual change. Similar keyframes and low-delta cuts may be crossed. Wrap at syntactic breaks in two balanced, preferably bottom-heavy lines.
- Scope review keys to the active tab in the key window with no text editor focused. J/K move forward/back, Space previews with 1.5 s pre-roll, T/M approve text/timing, B bookmarks a line, 1–4 pick a Sub Compare track and Enter focuses the editor. In Classic, Enter or a double-click edits the text in its row as one ⌘Z step, never on a line with locked text.
- Exclude translated signs and typesetting from dialogue timing warnings. Collapse motion-tracked runs under **Ignored Signs**. Preview Original vs. Suggested in `PsychoFramePlayerView` with 1–2 s of pre-roll and a ghost bar in `AudioWaveformStripView`.
- **Accept All High-Confidence Suggestions** applies only safe snaps and gap closures with no overlap risk. Support ⌘Z undo. Reuse the timing helpers in Sub Compare, Flagged Review, Sub Review and S-053 AI Drafts where applicable.
- Before export, outline scored editable cue cards with semantic DesignKit confidence colors (green high, amber medium, red low) and warn separately about low timing confidence. AI Draft (S-053) is `.ass`-only with a dismissible draft warning.
- Offer separate **Approve Text** and **Approve Timing** controls before export. An edit or approval suppresses only the corresponding low-confidence `.ass` `Comment:` note. Approval requires no edit.
- Follow `docs/GLOSSARY.md` for visible copy and `design/DESIGN-SYSTEM.md` and `design/KIT.md` for interface rules. Reuse UI and DesignKit tokens for color, spacing, radii and motion. Avoid raw colors, radii and durations.
- Use native controls, AdaptiveOptionPicker for adaptive choices, concise help and InfoPopoverButton for explanations. Keep controls keyboard accessible and align related rows to the spacing grid.
- Keep the standby and active icon bundles under Icon. Use the existing icon tools for artwork review.
- Use swift-concurrency-pro for isolation and cancellation, swiftdata-pro for persistence, swiftui-expert-skill for views, performance for memory and latency, and design-system and layout-grid for presentation.

## Verification and release

- Use swift-testing-expert for unit tests in `Tests/` and test-mac-app for `SelfTest.swift` and live app verification. Use a temporary store, never the user's real Application Support store.
- Follow the session verification gate. Fast syntax and type checks are appropriate at major boundaries. Defer heavy .app builds, .dmg packaging and snapshot runs to milestone boundaries. Use `./build.sh`, `tools/selftest.sh`, `tools/snap.sh` and the grid and layout checks when scheduled.
- Lean gate: a feature milestone runs only debug `swift build`, filtered tests and `tools/grid-lint.sh`. Never run `swift build -c release`, frame-time or 120 Hz profiling loops, the full 15-part `swift test`, `./build.sh`, `tools/selftest.sh` or snapshots before the single release gate (`19f-2b`).
- Run worker tests with `cd worker && uv run --locked --extra dev --extra mastering --extra romanize pytest` after `uv lock --check`.
- `mls-cli` (`Sources/MLSCLI/`, logic in `MLSCLICommandEngine`) ships beside the app executable. Keep it offline, non-AI and free of SwiftUI and SwiftData, and keep `MLSCLICommandEngine.versionString` equal to `CFBundleShortVersionString`.
- `tools/check-bundle.sh <app>` must pass on every built bundle. It requires arm64-only app and `mls-cli` executables, non-empty `Metadata.appintents` and valid signatures. `build.sh` runs it before installing.
- Capture and update README screenshots only at release end after tests and audits pass, at most once per major version. README screenshots must use Dark mode and deterministic seeded mock data only. Exclude private information and copyrighted filenames. Disclose AI usage and models in README.md.
- Distribute the unsigned FOSS macOS app with ad-hoc signing only. Preserve the existing Gatekeeper installation note in `README.md`.
- Package Multi Lock-on System.app inside a .dmg using dmgbuild and a drag-to-Applications background. The GitHub release workflow runs manually via workflow_dispatch only and reads CFBundleShortVersionString from Info.plist.in.
- `.github/workflows/ci.yml` is manual only too (`workflow_dispatch`). Never add a push, pull request or schedule trigger, and never start it unless the user asks.

## Checkpoints

- Fix only issues encountered within the requested scope. Never hunt for unrelated bugs or make unrequested edits. Keep better implementation ideas to one-line notes in the handoff only.
- Keep handoffs concise. Open with one sentence covering status, checkpoint, version, work log and verification run or skipped. Group **Key Changes** by feature and **Created Files** and **Modified Files** by layer. Include **Problems Fixed & Ideas** only for in-scope findings. Close with one line on readiness.

Keep one story per commit and update its status in docs/STORIES.md when in scope. Follow explicit checkpoint boundaries. If blocked twice on the same issue, stop patching and report the root cause.

After committing, append a row to the local, gitignored `/.llm-work-log.md`. Never stage or commit it. Use this fixed schema and report skipped verification and unresolved risks honestly. Opposite-provider audits are consolidated into a single pass at the `v1.3.0` release gate; until it runs, record `Deferred (v1.3.0 release gate)` in the `Audited By` column.

| Date | Milestone | Provider | Tier | Files Changed | Verification Run | Audited By | Open Risks |
| --- | --- | --- | --- | --- | --- | --- | --- |

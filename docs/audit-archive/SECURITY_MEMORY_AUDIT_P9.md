## Pass 9 — WorkerSync, AppModel Orchestration & Scene-Cut Process Audit

Scope (read-only): `WorkerSyncService.swift`, `MediaProbeService.swift`, `AppModel+SubCompare.swift`, `AppModel+Stage1Extraction.swift`, `AppModel+Presets.swift`, and `SceneCutDetector.ffmpegArguments` (`MultiLockOnSystemKit/TimingRecommendationEngine.swift:124-181`). All paths below are relative to `Sources/MultiLockOnSystem/` unless noted. `DependencyManager.runExternalCommand` (the actual `uv` runner) was outside the allowed file list, so its pipe handling is **not** audited here.

### Findings

#### P9-01 — High — Undo closures restore stale snapshots across session or track changes
- **Location:** `AppModel+SubCompare.swift:403-409, 629-633, 657-661, 678-682, 1690-1695` (full-array `subCompareRows = snapshot`); `434-440, 460-466, 518-524, 1195-1201` (row-by-`id` restore). Triggers: `realignSubCompareTracks` (305), `removeSubCompareTrack` (259), `applySubCompareSession` (1555), `newSubCompareSession` (1590).
- **Problem:** The undo stack is never invalidated. After "New Session", "Open Session", a track add/remove or a re-align, ⌘Z writes rows from the previous session or track set back into the current model. Those rows have `cells` for slots that no longer exist, a different `rowIndex` space and different video timing. Then `refreshSubCompareLiveSubtitles()` and `notifySubCompareMutated()` persist the corrupted state to disk. The row-by-`id` variants are mostly harmless because they no-op when the id is gone.
- **Safe Fix Plan:** Add `var subCompareUndoEpoch = 0` to `AppModel`. Increment it in `applySubCompareSession`, `newSubCompareSession`, `removeSubCompareTrack`, `addSubCompareTrack`, `importActiveJobAsSubCompareTrack` and `realignSubCompareTracks`. In each snapshot-restoring closure, capture `let epoch = subCompareUndoEpoch` and start with `guard model.subCompareUndoEpoch == epoch else { return }`.

#### P9-02 — High — Fire-and-forget Sub Compare tasks apply stale results after a session switch and cannot be cancelled
- **Location:** `AppModel+SubCompare.swift:753-827` (attach, probe, softsub extract, scene cut), `964-994` (STT), `1062-1082` (Stage 2.5), `1163-1179` (polish); `newSubCompareSession` 1590-1624; `applySubCompareSession` 1555-1588.
- **Problem:**
  - None of these `Task`s is stored or cancelled. `newSubCompareSession` and `applySubCompareSession` never touch them and never reset `isSubCompareBusy` or `subComparePolishingRowID`.
  - When they finish they write into the new session. These writes include `subCompareVideoWidth/Height`, `subCompareChapters`, `subCompareSceneCutMs`, `subCompareOriginalCCCues`, `alignReferenceLayers(rows:)`, and `subCompareSessionID` (read inside the task at 777, so it is the new session's ID).
  - `procBox`, `ffmpegBox` and `procBox` (lines 961-962 and 1060) are locals with no stop path. There is no Stop action and no `withTaskCancellationHandler`. A running Whisper worker, ffmpeg or Python process keeps running to completion (orphan) and keeps holding API-key env.
  - `isSubCompareBusy` stays `true` for the whole run after a session switch, so `transcribeSubCompareJPAudio` (guard at 894) is blocked.
- **Safe Fix Plan:** Store the tasks in `subCompareAttachTask`, `subCompareSTTTask`, `subCompareEnrichTask` and `subComparePolishTask`. Keep the process boxes as properties. Add `cancelSubCompareBackgroundWork()`: cancel the tasks, call `terminateAndClear()` or `terminateTreeAndClear()` on the boxes, and reset the busy flags. Call it at the top of `newSubCompareSession`, `applySubCompareSession` and `deleteSubCompareSession`. Wrap each runner `await` in `withTaskCancellationHandler { … } onCancel: { box.terminate… }` as Stage 1 already does. After every `await`, guard that `self.subCompareSessionID == capturedSessionID` and `!Task.isCancelled`.

#### P9-03 — Medium — Scene-cut ffmpeg runner: no exit-code check, so partial output is cached permanently; no timeout or cancellation; no protocol whitelist
- **Location:** `AppModel+SubCompare.swift:802-819`; args at `MultiLockOnSystemKit/TimingRecommendationEngine.swift:124-136`.
- **Problem:**
  - `proc.terminationStatus` is never read. A crash, a kill, or a truncated or corrupt file that emits some `pts_time:` lines and then fails produces a non-empty `parsed`. `saveCachedSceneCuts` then stores it as authoritative, and `loadCachedSceneCuts` (797) serves it forever.
  - The run decodes the entire video with no timeout and no cancellation (`Task.detached` plus a bare `Process`). A stuck decode on network or odd media pins a thread, and a closed session leaves the process orphaned.
  - Missing `-protocol_whitelist file` (and `-nostdin`) in the argument list. stdin is `/dev/null`, so `-nostdin` is already mitigated in practice. The whitelist is still missing, so a user-picked `.m3u8`, `.ffconcat` or similar playlist can make ffmpeg open `http:`, `tcp:` or other protocols. Pass the path as `file:` + path.
  - The pipe handling itself does not deadlock. See the "Checked, no issue found" list.
- **Safe Fix Plan:**
  - Prepend `-nostdin`, `-protocol_whitelist`, `file` before `-i` in `ffmpegArguments`, and pass `-i "file:" + path`.
  - Cache only when `proc.terminationStatus == 0`.
  - Wrap in `withTaskCancellationHandler { proc.terminate() }`.
  - Add a watchdog (for example 10 minutes: `proc.terminate()`, then `kill(pid, SIGKILL)` after 2 s).

#### P9-04 — Medium — Stale scene cuts survive attaching a different video
- **Location:** `AppModel+SubCompare.swift:737-827`.
- **Problem:** `attachVideoToSubCompare` never clears `subCompareSceneCutMs`, `subCompareChapters`, `subCompareOriginalCCCues` from the previous video, or the `subCompareVideoWidth/Height` fallback. Scene cuts are only replaced when `!cuts.isEmpty` (821) and the cached branch always runs first. The previous video's cuts therefore keep snapping master timing (via `recomputeSubCompareTimingScores` and `applyRowTimingOverride`) when the new video has no cuts, when detection fails, or while detection is still running. Videos with no scene changes also produce an empty `parsed`, which is never cached, so a full decode reruns on every attach.
- **Safe Fix Plan:** At the top of `attachVideoToSubCompare`, set `subCompareSceneCutMs = []` and `subCompareChapters = []`, and call `recomputeSubCompareTimingScores(reapplyMode: false)`. Cache an empty result too, but only on exit status 0 (see P9-03).

#### P9-05 — Medium — Stage 1 Stop then Start race lets the old task's `finishStage1Extraction` clobber the new run
- **Location:** `AppModel+Stage1Extraction.swift:189-206` (`stopExtraction` sets `isExtracting = false` immediately and keeps `extractionTask`), `87-115` and `157-186` (catch paths), `212-221` (`finishStage1Extraction`).
- **Problem:** After Stop, `isExtracting` is `false`, so `guard !isExtracting` (20) lets a new run start while the old task is still unwinding. When the old task finishes it unconditionally sets `extractionTask = nil` and `isExtracting = false`, and zeroes the progress. This detaches or hides the in-flight new run: the progress callbacks are dropped by their `self.isExtracting` guard, and the new task can no longer be stopped via `extractionTask`. Both runs also share `extractionProcessBox` and `workerProcessBox`.
- **Safe Fix Plan:** Add `private var extractionRunToken: UUID?`. Set it to a new UUID on start and capture it in the task. In `finishStage1Extraction(token:…)`, return early if `token != extractionRunToken`. Clear the token in `stopExtraction`. Alternatively keep `isExtracting = true` until the task finishes and have `stopExtraction` only set a "stopping" flag.

#### P9-06 — Medium — `Dictionary(uniqueKeysWithValues:)` trap on duplicate `rowIndex`
- **Location:** `AppModel+SubCompare.swift:313`.
- **Problem:** `subCompareRows` can be populated from disk by `applySubCompareSession` (1563). A hand-edited, corrupted or older-format session JSON with a duplicate `rowIndex` makes the next `realignSubCompareTracks` (add, remove, anchor or offset change) crash with a fatal "Duplicate values for key" error.
- **Safe Fix Plan:** Use `Dictionary(subCompareRows.map { ($0.rowIndex, $0) }, uniquingKeysWith: { first, _ in first })`. Optionally call `reindexSubCompareRows()` after applying a loaded session.

#### P9-07 — Medium — `WorkerSyncService` has no re-entrancy guard; source copy and venv reset can run during `uv sync`
- **Location:** `WorkerSyncService.swift:206-221` (`installOrUpdateSelectedExtras`), `131-174` (`syncSourcesOnLaunch`), `260-271` (`resetEnvironment`).
- **Problem:**
  - `installOrUpdateSelectedExtras` sets `state = .syncing` but never checks it first. A double-click, or the settings button plus `resetEnvironment`, starts two `uv sync` processes in the same directory and `.venv`. The result is a corrupted `.venv` and a lock-file race.
  - `syncSourcesOnLaunch` is called from the Stage 1, STT, Stage 2.5 and polish entry points (`AppModel+Stage1Extraction.swift:45`, `AppModel+SubCompare.swift:897, 1005, 1096`). It rewrites `.py` files and the manifest while `uv sync` is mid-run, and `refreshStatus` then reports state from half-written data.
  - `resetEnvironment` deletes `.venv` with `try?`, so a failure is swallowed while the log still says "Removed…". It also runs while a worker (`uv run --no-sync` or `.venv/bin/python`) may be executing from that venv.
  - No cancellation propagates to the `uv` process from this layer. Cancelling the calling task has no defined effect, and a half-installed `.venv` is then reported as needing sync.
- **Safe Fix Plan:**
  - Add `guard state != .syncing else { return }` at the top of `installOrUpdateSelectedExtras` and `resetEnvironment`.
  - Early-return from `syncSourcesOnLaunch` when `state == .syncing`.
  - Use `do { try removeItem } catch { state = .error(...); return }` in `resetEnvironment`.
  - Have `AppModel` refuse reset while `isExtracting` or `isSubCompareBusy`.
  - Check `Task.isCancelled` after the `await` and mark the state `needsSync`.

#### P9-08 — Medium — `MediaProbeService.probe` is uncancellable, has no timeout, and parks a cooperative-pool thread
- **Location:** `MediaProbeService.swift:12-28`.
- **Problem:**
  - `Task.detached` is not linked to the caller's cancellation. If the awaiting task is cancelled (job removal, batch cancel, session switch), `ffprobe` keeps running.
  - `readDataToEndOfFile` plus `waitUntilExit` block a Swift concurrency thread. With the batch queue (`AppModel+BatchQueue.swift:95`) and bitmap sources this can starve the cooperative pool (about one thread per core), and a hung network-volume `ffprobe` blocks forever.
  - stderr goes to `/dev/null`, so every failure is reported as the same `FFprobeError.invalidJSON`.
  - The pipe handling is correct (stdout drained before `waitUntilExit`; stderr is not a pipe).
- **Safe Fix Plan:**
  - Run the work on a `DispatchQueue.global()` inside `withCheckedThrowingContinuation`, wrapped in `withTaskCancellationHandler { process.terminate() }`.
  - Add a 30 s watchdog (SIGTERM, then SIGKILL).
  - Throw a distinct error that includes `terminationStatus`.
  - Add `-protocol_whitelist file` through `FFprobeParser.arguments(for:)`. That function lives in the Kit and was not read.

#### P9-09 — Medium — Overlapping Stage 2.5 enrichment and polish runs race on shared state
- **Location:** `AppModel+SubCompare.swift:997-1083` (`runSubCompareStage25Enrichment`), `873-878`, `984-989`, `1087-1180` (`askAIToPolishSubCompareRow` with the shared `subComparePolishProcessBox` at 1161).
- **Problem:**
  - `runSubCompareStage25Enrichment` has no `isSubCompareBusy` guard. It is invoked from `loadOriginalCCReference` (auto-extracted embedded CC on attach plus a user-loaded external CC) and from the STT completion. Two runs execute concurrently with the same `jobUID` and the same `stage25Fingerprint`, so they write the same cache entries and the last finisher wins. The first finisher sets `isSubCompareBusy = false` while the other is still running.
  - `askAIToPolishSubCompareRow` can be started for several rows. They share one `subComparePolishProcessBox`, so the second launch replaces the process tracked by the first and it can no longer be terminated. `subComparePolishingRowID` is cleared by whichever finishes first.
- **Safe Fix Plan:**
  - Keep a single `subCompareEnrichTask`. Cancel and terminate the previous run before starting a new one, and bump a request counter. Only the latest completion applies results.
  - In `askAIToPolishSubCompareRow`, `guard subComparePolishingRowID == nil` (or cancel the prior task and terminate the box first).

#### P9-10 — Medium — `deletePreset` undo and `duplicatePreset` silently drop preset fields
- **Location:** `AppModel+Presets.swift:52-88` (snapshot plus restore), `117-133` (duplicate).
- **Problem:** Other code in the same file shows `ShowPreset` also carries `honorificsPolicy` (204), `skipOPEDChaptersInOCR`, `openingTemplateASSPath` and `endingTemplateASSPath` (222-235). Neither `deletePreset` nor `duplicatePreset` copies them. ⌘Z on Delete returns a preset with default honorifics and no OP/ED automation or templates, and a duplicate does the same. Also, `try? StyleSampleStorage.writePNGData` failures (107) are ignored while the `StyleSampleReference` is still appended, which leaves dangling sample references. The undo closure registered by `deletePreset` creates a fresh `ShowPreset` without registering a redo.
- **Safe Fix Plan:** Snapshot and restore the missing properties (assign after construction if the initializer lacks parameters). Append the `StyleSampleReference` only when the PNG write succeeds. Register a redo of `deletePreset(uid:)` inside the restore closure.

#### P9-11 — Low — Unvalidated relative paths in worker source sync, and a fixed `/tmp` runtime dir
- **Location:** `WorkerSyncService.swift:277-290` (`changedPythonFiles` and `removedPythonFiles` joined onto `runtimeDir`), `60-65` (`/tmp/MultiLockOnSystem-test-worker`).
- **Problem:**
  - `removedPythonFiles` is typically derived from the installed manifest (`worker-manifest.json` in the user-writable Application Support folder). A tampered manifest containing `../…` makes `fm.removeItem` delete outside the runtime dir. Bundled-manifest keys can also write outside it. The trust boundary is the same user, hence Low.
  - When `Store.isOverridden`, `makeLaunchConfiguration` will execute `/tmp/MultiLockOnSystem-test-worker/.venv/bin/python`. `/tmp` is shared, so another local user could pre-create that directory. This only applies to the test or snapshot override.
- **Safe Fix Plan:**
  - In `copySources`, compute `let dst = runtimeDir.appending(path: rel).standardizedFileURL` and skip any path where `!dst.path.hasPrefix(runtimeDir.standardizedFileURL.path + "/")`, or where the path is absolute or contains `..`.
  - Use `FileManager.default.temporaryDirectory.appending(path: "MultiLockOnSystem-test-worker-\(getuid())")` created with 0700.

#### P9-12 — Low — Main-thread blocking file I/O on hot paths
- **Location:** `AppModel+SubCompare.swift:1398-1416` (`subCompareCachedAudioWavURL` calls `AudioTrackExtractor.isValidWaveFile` for the session plus every track, and is read by `subCompareHasWaveformMedia`, which is evaluated twice per row step at 1438 and 1466 and likely from view bodies); `AppModel+Stage1Extraction.swift:253-287` (`syncSubtitleCues` runs `fetchCues()` for every job's cues, then deletes them one by one on the main context), `31-37` (`loadStage1Cues` JSON on main), `45`; `WorkerSyncService.swift:176-203` (`refreshStatus`, triggered from every `selectedExtras` toggle, reads and decodes both manifests synchronously); `AppModel+SubCompare.swift:1537-1542` (full-session JSON encode and write on main).
- **Problem:** UI hitches. With a large library, `syncSubtitleCues` is O(all cues) on the main actor.
- **Safe Fix Plan:**
  - Cache `isValidWaveFile` results keyed by URL and modification date, or compute the WAV URL once per selection change in `loadSubCompareWaveformForSelectedRow`.
  - Use `FetchDescriptor` with `#Predicate { $0.jobUID == uid }`.
  - Debounce persist, and encode off-main on a snapshot.

#### P9-13 — Low — Undo closures strongly capture `undoManager`
- **Location:** `WorkerSyncService.swift:123-125`; `AppModel+Presets.swift` (every `registerUndo` closure that captures the `undoManager` parameter, e.g. 33-35, 158-160, 175-177).
- **Problem:** `UndoManager` retains the closure, and the closure retains the same `UndoManager`, which is a retain cycle. It is freed only when the stack is cleared. The target is held unretained, so `self` is not part of the cycle. The leak is small and bounded per window.
- **Safe Fix Plan:** Capture `[weak undoManager]` in these closures.

### Bonus Static Compile Issues

I could not confirm these because the Kit sources were outside the allowed read list. Treat them as items to check when the S-039–S-044 edits are next compiled.

- `WorkerSyncService.swift:154-164, 226-233`: `WorkerManifest(...)` and `WorkerSyncPlan(changedPythonFiles:removedPythonFiles:needsDependencyFilesCopy:needsUVSync:selectedExtras:reason:)` are called from the app target. If these Kit structs rely on the synthesized memberwise init, it is `internal` and the call fails across modules. They need explicit `public init`s.
- `WorkerSyncService.swift:101, 231`: `.sorted()` on `Set<WorkerExtra>` and `[WorkerExtra]` requires `WorkerExtra: Comparable`.
- `WorkerSyncService.swift:207, 236-241, 264`: the class is not `@MainActor`. If `DependencyManager` is `@MainActor` (likely, given `@Observable` UI state), `dependencies.probes[...]` and `dependencies.appendLog(...)` in this `async` method need `await`, otherwise this is a Swift 6 isolation error.
- `AppModel+SubCompare.swift:155-170` versus `1211-1219`: `ExportableSubtitleCue` is built with two different labelled argument sets (`isDualSpeaker/secondaryText/isNoise/isTypeset/typesetCategory/textColorHex/typesetBounds` versus `isItalic/speakerLabel`). Both must be valid in declaration order in the initializer.
- `AppModel+SubCompare.swift:1346-1394` (S-039): `MasterConsistencyLine`, `MasterConsistencyLinter.lint(lines:glossary:policy:)`, `ASSMergeInput(package:trackOffsetMs:fpsScaleFactor:)`, `SubCompareTrack.effectiveOffsetMs`, `fpsScaleFactor` and `nonDialogueASS.isEmpty` signatures need confirming against the Kit.
- `AppModel+SubCompare.swift:779-786`: `ccTrack` is captured by `Task.detached`. This is a strict-concurrency error unless the probed subtitle track type is `Sendable`.
- `AppModel+SubCompare.swift:1380` (not a compile error): `setActionName` is applied even when `updateSubCompareMasterText` early-returned on unchanged text, which relabels the previous undo group.

### Checked, no issue found

- `MediaProbeService.swift`: stdout is drained before `waitUntilExit`, stdin is `/dev/null`, stderr goes to `/dev/null`, and the exit status is checked. There is no pipe deadlock.
- Scene-cut runner (`AppModel+SubCompare.swift:802-819`): stderr is the only pipe and it is fully drained before `waitUntilExit`, stdout is `/dev/null`, and stdin is `/dev/null`. There is no >64 KB deadlock, and the `select` filter keeps showinfo output small. The path is an absolute file URL path, so there is no option injection from a leading `-`, and arguments go through `Process.arguments` with no shell.
- `try? proc.run()` failure is handled by an early `return []`.
- `WorkerSyncService`: no shell invocation (`uvPath` goes straight to `Process` via `runExternalCommand`); `.atomic` writes are used for manifest and sources; the `uv` executable is taken from the dependency probe and not from user text.
- `AppModel+Stage1Extraction.swift`: `Task` closures capture `[weak self]`, so there is no cycle with `extractionTask`. `onCancel` terminates the process boxes (`terminateAndClear` and `terminateTreeAndClear`). Bitmap and video branches both register cancellation handlers.
- Unchecked indexing: `AppModel+SubCompare.swift:1130-1135` slice bounds (always `lower ≤ upper ≤ count`), `671-673` (`indices.contains`), `638-639`, and `1421-1428` are safe.
- Waveform task (`1432-1500`): the previous task is cancelled before a new one starts, cancellation errors are ignored, and the `Task.isCancelled` guard avoids stale writes. Snapshot or self-test mode uses zero subprocesses.
- `AppModel+Presets.swift`: all `first(where:)` lookups are guarded, `restoreStyleSample` clamps its insert index, and zone and mask updates are idempotent (`guard previous != new`). The `ExclusionMask` and `ShowGlossaryEntry` copies get fresh UUIDs.
- Secrets: API keys and remote tokens are injected only into `launch.environmentOverrides`, with no logging or argv exposure in these files. They are skipped for mock runs.

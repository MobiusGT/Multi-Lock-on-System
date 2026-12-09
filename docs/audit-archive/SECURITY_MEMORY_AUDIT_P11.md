# Security & Memory Audit — Pass 11

Scope: read-only static review of the 8 files listed in the request, read in full. No source edited, no build, test, grep or scan run.
Anything that depends on code outside those 8 files (`AppModel`, `MKVMuxer`, `StageCache`, `ModelCacheStore`, `EngineSettingsStore`) is marked **needs verification**.

## Pass 11 — SwiftUI View Lifecycle, Main-Thread I/O & Static UI Audit

### Summary

| ID | Severity | Area |
|----|----------|------|
| P11-01 | High | Sub Compare: full SwiftData fetch inside `body` |
| P11-02 | High | Sub Compare: playhead read in page `body` |
| P11-03 | High | Dependencies: recursive cache-size walk inside `body` |
| P11-04 | High | Export sheet: dozens of full-table fetches per `body` |
| P11-05 | Medium | Dependencies: synchronous delete, purge and verify on main |
| P11-06 | Medium | Export sheet: synchronous export and template I/O on main |
| P11-07 | Medium | Export sheet: QC linter on main per stepper tick |
| P11-08 | Medium | Export sheet: dismissing silently cancels an in-flight mux |
| P11-09 | Medium | Sub Compare: key monitor uses a stale `undoManager` and swallows keys globally |
| P11-10 | Medium | Flagged Review: O(N) `selectedCue` per row and repeated filters |
| P11-11 | Medium | Flagged Review: crop image and glossary scan in `body` |
| P11-12 | Medium | Flagged Review: `mainContext.save()` per keystroke, bypasses undo |
| P11-13 | Medium | Flagged Review: untracked full-frame `Task` can race |
| P11-14 | Medium | Flagged Review: `.onKeyPress` triage may never receive focus |
| P11-15 | Medium | `.sheet` / `.confirmationDialog` attached to `Section` |
| P11-16 | Medium | Keychain reads inside `body` (Settings) |
| P11-17 | Medium | Waveform strip: drag state can stick |
| P11-18 | Medium | Dependencies: whole command log joined into one `Text` |
| P11-19 | Low | Presets: O(n²) selection lookup, `fileExists` in `body` |
| P11-20 | Low | Stale LAN server selection |
| P11-21 | Low | `GlossaryEntryRow`: one `@FocusState` Bool for two fields |
| P11-22 | Low | Sub Compare: player never released, triple waveform load |
| P11-23 | Low | Settings: task re-entrancy, bearer token over cleartext HTTP |

---

### P11-01 — High — Full SwiftData fetch of all jobs and cues inside `SubComparePage.body`

**File:Line:** `SubCompareView.swift:126`, `SubCompareView.swift:811`, helper at `ExportSheetView.swift:36-52`

**Problem:**
- The toolbar's `.disabled(model.activeExportJob() == nil || …)` and the empty-state `if model.activeExportJob() != nil` run in view-builder context.
- `activeExportJob()` calls `fetchJobs()` and `fetchCues()` (every cue of every job). It then does an O(jobs × cues) `cues.contains` scan.
- This repeats on every `SubComparePage` body pass: each keystroke in a Master row, each filter change, and every playhead tick (see P11-02).

**Safe Fix Plan:**
- Add a cheap cached flag on `AppModel`, for example `hasExportableJob: Bool`, refreshed when jobs or cues change (`cacheRevision`) or on `.task(id: model.cacheRevision)`.
- Rewrite `activeExportJob()` to fetch jobs only. Test for cues with `FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == uid }, fetchLimit: 1)` or `fetchCount`.
- Keep the same selection precedence: selected job with cues, then first job with cues, then selected job, then first job.

### P11-02 — High — Live playhead read in page `body` redraws the whole Sub Compare page

**File:Line:** `SubCompareView.swift:737` (inside `embeddedPlayerSection`, called from `body` at line 56)

**Problem:**
- `playheadMs: model.subComparePlayer.currentTimeMs` is read in `SubComparePage`, not in a leaf view.
- While the waveform strip is visible, every libmpv time update invalidates the whole page body.
- That includes the header deck, `model.subCompareConsistencyIssues` (line 242), `visibleRows` (called at lines 62 and 768), P11-01, and the `ForEach` over 400+ rows.
- `SubCompareRowCard` takes the non-`Equatable` `undoManager` and array props, so realized rows are re-diffed each tick.

**Safe Fix Plan:**
- Extract a small `WaveformStripHost` view that owns the `AudioWaveformStripView` and reads `model.subComparePlayer.currentTimeMs` itself, so only it observes the tick.
- Keep the same arguments and closures, so `onSeek` and `onCommitTiming` are unchanged.
- Optionally throttle the player's published time to ~15 Hz for UI.
- Make `SubCompareRowCard` `Equatable` (or `.equatable()`), excluding `undoManager`.

### P11-03 — High — Recursive job-cache size walk runs inside `DependenciesSettings.body`

**File:Line:** `DependenciesSettings.swift:498-505`

**Problem:**
- `model.stageCache.totalJobsCacheSizeBytes()` is evaluated in the view builder. By name it enumerates `jobs/` (crops, WAVs, contact sheets, potentially tens of GB).
- The body also reads `deps.commandLog`, `modelCache.downloadProgress` and `deps.activeTaskLabel`. It therefore re-runs on every command-log line and every download-progress tick during installs.
- Result: Settings beach-balls exactly when the user is watching an install or download.

**Safe Fix Plan:**
- Hold `@State private var totalCacheBytes: Int64?` (nil shows "Calculating…").
- Fill it with `.task(id: model.cacheRevision)` using a nonisolated or detached enumerator.
- Support cancellation (`try Task.checkCancellation()` in the loop) and cache the last value in `StageCache`.
- Keep the Purge button's `.disabled(totalCacheBytes == 0)`, treating nil as disabled.

### P11-04 — High — `ExportSheetView` computed properties each re-fetch the entire cue table; `body` evaluates them dozens of times

**File:Line:** `ExportSheetView.swift:178-189, 191-223, 232-298, 301-343, 382, 421-459, 698-710`

**Problem:**
- `targetJob` calls `model.activeExportJob()`, which runs `fetchJobs()` and `fetchCues()` (see P11-01).
- `targetJob` is read by `hasExportTarget`, `exportWidth`, `exportHeight`, `exportTitle`, `filenameStem` (called 3× in `formatsSection`), `muxSourceVideoURL`, `activeExportPreset`, `activeExportChapters`, `matchedOPEDTemplates` (called 3× at lines 459, 461 and 467) and `styleOverrideSection`.
- `jobCues` re-fetches all cues. It is hit again by `exportableCueCount`, `skippedNoiseCount`, and `typesetCount` (twice) in the header.
- `isDestinationWritable` and `muxSourceVideoURL` run `FileManager` stat calls in `body`.
- Every keystroke in the Font Name `TextField` (`$styleDraft.assFontName`, line 723) re-runs all of this.
- With a few thousand cues this freezes typing in the sheet.

**Safe Fix Plan:**
- Add a value-type `ExportContext` (job UID, title, width, height, stem, cue counts, matched templates, mux source URL, writability) built once.
- Build it in `.onAppear` and rebuild on `.onChange` of `destinationURL`, `model.cacheRevision`, and the Sub Compare row count. Never rebuild on `styleDraft` edits.
- Move fetches off the view: the model exposes `exportSummary(for:)` with predicate fetches (`#Predicate { $0.jobUID == uid }`).
- Preserve all current labels and behavior.

### P11-05 — Medium — Synchronous delete, purge and verify on the main actor in Dependencies

**File:Line:** `DependenciesSettings.swift:444` (`modelCache.verify`), `:483` (`modelCache.delete`), `:508-509` (`stageCache.purgeAllHeavyCaches()`)

**Problem:**
- These are non-async calls made directly from `Button` actions on `@MainActor`.
- Deleting a multi-GB MLX folder, purging all heavy job caches, or verifying a model on a `/Volumes` NAS blocks the UI for seconds, or indefinitely on a dead SMB mount.
- **Needs verification:** these may already hop internally to a background queue.

**Safe Fix Plan:**
- Make them `async` and run the filesystem work in `Task.detached(priority: .utility)` or a nonisolated helper.
- Show an inline `ProgressView` and disable the buttons while running via a `busyOperation` flag.
- Bump `cacheRevision` and refresh `statuses` back on `MainActor` afterwards.
- Behavior is unchanged: same confirmation dialogs and the same purge semantics (keep manifests, cues and exports).

### P11-06 — Medium — `performExport()` does file I/O on the main actor

**File:Line:** `ExportSheetView.swift:1265-1297`, `34-139` (`exportJobSubtitles`)

**Problem:**
- `ChapterHelper.loadMatchedTemplateBundles` reads `.ass` templates from the Show Preset path.
- `exportJobSubtitles` does a full `fetchCues()` plus `.filter`, then `SubtitleExporter.export` writes the `.srt`, `.ass` and notes.
- With `autoPurgeHeavyCacheAfterExport` it runs `purgeHeavyCache` synchronously on the same path (`:134`).
- Exporting to a NAS or slow external volume freezes the sheet.

**Safe Fix Plan:**
- On the main actor, build the `[ExportableSubtitleCue]` snapshot (predicate fetch).
- Run `loadMatchedTemplateBundles`, `SubtitleExporter.export` and the purge in a detached or nonisolated async function.
- Keep `lastResult` and `errorMessage` semantics. Disable Export while running, which the existing `isMuxing`-style flag supports.

### P11-07 — Medium — QC linter runs synchronously on every stepper tick

**File:Line:** `ExportSheetView.swift:358-360`, `645-675`

**Problem:**
- `.onChange(of: styleDraft.globalTimingOffsetMs)` calls `refreshQCReport()`. That rebuilds `[SubtitleQCCueInput]` from all cues (via the P11-04 fetches) and runs `SubtitleQCLinter.lint`, all on the main actor.
- The Timing Shift `Stepper` auto-repeats (step 50 ms, range ±10 000), so holding it re-lints continuously.

**Safe Fix Plan:**
- Replace `onChange` with `.task(id: styleDraft.globalTimingOffsetMs)`.
- Inside it: `try? await Task.sleep(for: .milliseconds(200))`, build inputs on main, run `lint` in `Task.detached`, then assign `qcReport` if not cancelled. The task auto-cancels on disappear and on the next change.

### P11-08 — Medium — Dismissing the sheet silently cancels the in-flight mux

**File:Line:** `ExportSheetView.swift:361-364`, `1229-1231`, `951-954`, `1325-1343`

**Problem:**
- The footer "Done" / `.cancelAction` button stays enabled while `isMuxing`.
- Pressing it calls `dismiss()`, then `onDisappear` cancels `muxTask`. The user's `.muxed.mkv` is dropped with no warning, though the banner promised it would finish.
- `catch MKVMuxError.cancelled` only matches that type. A `CancellationError` from `Task.sleep` or `withTaskCancellationHandler` falls into the generic catch and shows "MKV Muxing Failed".
- The Cancel button sets `isMuxing = false` immediately, before the child process is confirmed dead.
- **Needs verification:** `MKVMuxer.mux` should use `withTaskCancellationHandler { process.terminate() }` and delete partial output.

**Safe Fix Plan:**
- Disable the footer button, or show a confirmation, while `isMuxing`.
- Add `catch is CancellationError` next to `MKVMuxError.cancelled`.
- Only clear `isMuxing` from the task's own completion path.
- Optionally move muxing into a model-owned task so closing the sheet doesn't kill it.

### P11-09 — Medium — Sub Compare key monitor: stale `undoManager`, global key swallowing

**File:Line:** `SubCompareView.swift:938-998` (installed at `:157`)

**Problem — lifecycle (OK):**
- The monitor token is stored in `@State keyMonitor`.
- `installKeyboardMonitor()` first calls `removeKeyboardMonitor()`.
- `onDisappear` removes it once and nils it, so there is no double `removeMonitor` and no leak while the view lifecycle fires normally.
- The closure captures `model`, which is app-lifetime, so there is no retain cycle.

**Problem — behavior:**
- `[model, undoManager]` snapshots `@Environment(\.undoManager)` at install time. If it is `nil` during the first `onAppear` or changes with the window, Option+1…4 picks and similar edits are not undoable.
- The monitor is app-wide. It only checks `model.sidebar == .subCompare`, not `event.window` or the first responder.
- Option+digit, ⌘↑/⌘↓ and ⌥Space are swallowed (`return nil`) while typing in the Master `TextField`, in the Export sheet (font name field), or in the Settings window. ⌘↓ and ⌘↑ also break text-caret navigation.

**Safe Fix Plan:**
- Capture a weak reference to a small `UndoManagerBox` updated by `.onChange(of: undoManager)`, and read `box.value` at event time.
- Guard on `event.window === hostWindow` (resolve via a `NSViewRepresentable` window accessor, or `NSApp.keyWindow` vs the main window).
- Pass the event through when `NSApp.keyWindow?.firstResponder is NSTextView` and there is no Command modifier combo owned by the page.
- Also call `removeKeyboardMonitor()` on `NSWindow.willCloseNotification`, as a safety net if `onDisappear` is skipped.

### P11-10 — Medium — Flagged Review: O(N) `selectedCue` evaluated per row, 6× filter counts per body

**File:Line:** `FlaggedReviewView.swift:52-84`, `86-91`, `225`, `277`

**Problem:**
- `@Query allCues` loads cues for every job.
- `ReviewCueRow(isSelected: selectedCue?.uid == cue.uid)` evaluates `selectedCue`, which evaluates `filteredCues`, which filters all cues (up to 6× `localizedStandardContains` while searching), once per realized row. That is O(rows × N) on each selection change or keystroke.
- `filterHeaderBar` runs `activeJobCues.filter { filter.matches($0) }` for each of the 6 filters on every body pass.
- `subtitleText` filters twice more.
- `filteredCues.map(\.uid)` is re-run in the context menus and the key handlers.

**Safe Fix Plan:**
- Hoist `let selectedUID = selectedCue?.uid` and `let cues = filteredCues` once at the top of `body`, then pass them down.
- Use a `@Query` predicate on `jobUID` (via an init-injected `selectedJobUID`) instead of filtering in memory.
- Compute the filter counts in one pass (`reduce(into:)`) and store them in `@State`, refreshed by `.onChange(of: allCues.count / model.cacheRevision)`.

### P11-11 — Medium — Flagged Review: crop-image load and glossary scan inside `body`

**File:Line:** `FlaggedReviewView.swift:433` (`model.cueCropImage(for:)`), `:373` (`model.unknownTermsForCue(cue)`)

**Problem:**
- `cueCropImage(for:)` is called in the detail-pane view builder. By name and use it loads or decodes the cropped PNG from the job cache.
- The Final Text `TextField` writes into SwiftData on every keystroke (P11-12), which invalidates `@Query`, so the PNG decode and the glossary scan re-run per character.
- **Needs verification:** these may already be backed by an `NSCache` or a memoized store.

**Safe Fix Plan:**
- Load the image with `.task(id: cue.uid)` into `@State private var cropImage: CGImage?`, using an `NSCache` keyed by cue UID and a detached decode.
- Memoize `unknownTermsForCue` keyed by `(cue.uid, editedText, glossaryHash)`.

### P11-12 — Medium — Secondary-speaker field saves `mainContext` per keystroke and bypasses undo and revision tracking

**File:Line:** `FlaggedReviewView.swift:493-499`

**Problem:**
- The `Binding.set` assigns `cue.secondaryText` and calls `try? model.container.mainContext.save()` on every character. That is a synchronous disk write on the main thread.
- Unlike `updateCueText`, it has no undo registration, no `cacheRevision` bump, and no stage-cache invalidation. Edits are not undoable and may leave exports or caches stale. The error is also swallowed.

**Safe Fix Plan:**
- Add `model.updateCueSecondaryText(uid:newText:undoManager:)` mirroring `updateCueText` (undo, revision, coalesced save).
- Call it from the binding. Keep the same visible behavior.

### P11-13 — Medium — Untracked `Task` for the full-frame preview can race and deliver the wrong frame

**File:Line:** `FlaggedReviewView.swift:779-785`

**Problem:**
- `Task { fullFrameImage = await model.loadFullFrame(for: cue) }` is never stored or cancelled.
- If the user presses Space on cue A, closes, and presses Space on cue B quickly, A's slower result can land after `fullFrameImage = nil` for B. The sheet then shows the wrong frame.
- Any ffmpeg work for a dismissed sheet also continues.

**Safe Fix Plan:**
- Drive it with `.task(id: previewCueUID)` on the sheet content, or keep `@State fullFrameTask` that is cancelled on re-open and on sheet dismiss.
- Check `Task.isCancelled` (or that the UID still matches) before assigning.

### P11-14 — Medium — `.onKeyPress` triage may never receive focus; list rows are not accessible buttons

**File:Line:** `FlaggedReviewView.swift:189-212`, `788-841` (`ReviewCueRow` uses `.onTapGesture`)

**Problem:**
- `.onKeyPress` only fires when the view or a descendant is focused. Nothing in the page is focusable except the text editor, and every handler returns `.ignored` when `isEditorFocused`.
- So ↑/↓/Return/Space may be dead until the user happens to focus something (**verify at runtime**).
- `ReviewCueRow` is a tap-gesture `VStack`, not a `Button`, so it is invisible to keyboard and VoiceOver users.

**Safe Fix Plan:**
- Add `.focusable()` and `.focusEffectDisabled()` on the page container, with a `@FocusState` or `.defaultFocus` onto it in `onAppear`.
- Make `ReviewCueRow` a `Button(action: onSelect) { … }.buttonStyle(.plain)` with `.help(...)`, or add `.accessibilityAddTraits(.isButton)`.
- No feature change.

### P11-15 — Medium — `.sheet` and `.confirmationDialog` attached to a `Section`

**File:Line:** `DependenciesSettings.swift:276` (`confirmationDialog`), `:462` (`sheet`), `:471` (`confirmationDialog`); `RemoteServersSettingsSection.swift:106`, `:111` (`.sheet(isPresented:)` / `.sheet(item:)`)

**Problem:**
- Presentation modifiers applied to a `Section` inside a `Form` are distributed to the section's child rows. Here that is every `ForEach` row, such as one `LocalModelCacheRow` per model.
- Several presenters then bind to the same state. Typical symptoms are "presenting multiple sheets" console errors, duplicate dialogs, and an item sheet presented from a row that is later removed.

**Safe Fix Plan:**
- Attach the presenters once to a single non-repeating anchor. Options: the enclosing settings `Form`/`Group`, or an `EmptyView().sheet(...)` placed in the section.
- Keep the same bindings and sheet content.

### P11-16 — Medium — Keychain lookups inside `body`

**File:Line:** `EnginesSettings.swift:1355` (`KeychainKeyRow`), `:1207` (`GeminiRefreshButton`); `RemoteServersSettingsSection.swift:27` (`hasRemoteServerToken`)

**Problem:**
- `hasAPIKey(for:)` and `hasRemoteServerToken(for:)` are called in view builders, once per row and per body pass.
- Up to ~6 key rows, plus the Gemini buttons, plus one lookup per remote server, are re-evaluated on every engine-config change (every slider tick).
- If these call `SecItemCopyMatching` directly, that is synchronous IPC to `securityd` on the main thread.
- **Needs verification:** they may already be cached in `EngineSettingsStore`.

**Safe Fix Plan:**
- Keep a cached `Set<APIKeyAccount>` and a set of server IDs with tokens in the `@Observable` store. Refresh them in `saveAPIKey`, `deleteAPIKey`, `updateRemoteServer`, and once at launch.
- Have the views read the cache only.

### P11-17 — Medium — `AudioWaveformStripView` drag state can stick if the gesture is cancelled

**File:Line:** `AudioWaveformStripView.swift:39-42`, `308-378`

**Problem:**
- `dragMode`, `draftStartMs`, `draftEndMs` and `snappedCutMs` are `@State`, reset only in `handleDragEnded`.
- If the gesture is cancelled, `onEnded` is not called. Examples: row switches, window resigns key, the strip is removed or re-identified, or `window` becomes nil.
- `dragMode` then stays `.start`/`.end`, so the next drag skips hit-testing (`if dragMode == nil`). The accent border and readout pill remain, and stale draft times can persist.

**Safe Fix Plan:**
- Use `@GestureState` for transient drag state (it resets automatically), or add `.onChange(of: activeStartMs/activeEndMs/window?.windowStartMs) { reset() }` plus `.onDisappear { reset() }`.
- Keep the commit-once-on-end semantics.

### P11-18 — Medium — Entire command log is joined into one `Text` in `body`

**File:Line:** `DependenciesSettings.swift:544`

**Problem:**
- `deps.commandLog.joined(separator: "\n")` is rendered as a single selectable `Text` and re-laid-out on every appended line while the log is expanded.
- `uv sync` or brew output has thousands of lines, so this is O(n²) layout work and a freeze during installs.

**Safe Fix Plan:**
- Cap the log in `DependencyManager` (for example, the last 1000 lines).
- Render with `LazyVStack` per line, or an `NSTextView` bridge for appends.
- Keep the Clear Log button and `.textSelection`.

### P11-19 — Low — Presets: O(n²) selection lookup, `fileExists` in `body`

**File:Line:** `PresetsGlossaryView.swift:16-32`, `74`, `778`

**Problem:**
- `PresetListRowCard(isSelected: selectedPreset?.uid == preset.uid)` re-evaluates `selectedPreset` and `filteredPresets` per row. Each filter scans `preset.glossaryEntries` (likely a decoded JSON property) with `localizedStandardContains`, on every keystroke in the global search.
- `templateFileRow` calls `FileManager.default.fileExists` for each template on every body pass. On a `/Volumes` NAS path that is a main-thread stall.

**Safe Fix Plan:**
- Hoist `let selectedUID = selectedPreset?.uid` once per body.
- Cache the glossary search blob per preset or do the match lazily.
- Cache template existence in `@State [String: Bool]`, populated by `.task(id: path)` on a background executor.

### P11-20 — Low — Stale LAN server selection

**File:Line:** `RemoteServersSettingsSection.swift:223-243`

**Problem:**
- `effectiveID = selectedServerID ?? first` is returned even when that ID is no longer in `compatibleServers`. This happens after the server is deleted or its kind is edited.
- The Picker then has a selection with no tag. **Needs verification:** whether `removeRemoteServer` also clears stage references.

**Safe Fix Plan:**
- `let valid = compatibleServers.contains { $0.id == selectedServerID } ? selectedServerID : compatibleServers.first?.id`.
- Write the repaired value back via `onAppear` or `onChange`.

### P11-21 — Low — `GlossaryEntryRow` uses one `@FocusState` Bool for two fields

**File:Line:** `PresetsGlossaryView.swift:959-973`, `1015-1019`

**Problem:**
- Two `TextField`s share `.focused($isFieldFocused)`. Tabbing from Term to Reading may never flip the Bool, so the blur-commit may not fire until the row is left entirely.
- A pending edit can also be committed after the row has been deleted.

**Safe Fix Plan:**
- Use `enum Field { case term, reading }` with `@FocusState var focus: Field?`.
- Commit on `.onChange(of: focus)` when the old value is non-nil.
- Keep `onSubmit`.

### P11-22 — Low — Sub Compare player lifecycle and redundant waveform loads

**File:Line:** `SubCompareView.swift:141-173`

**Problem:**
- `onDisappear` only pauses the player. libmpv, the demuxer cache and its render context stay resident after leaving the tab.
- Selection, video URL and strip-toggle changes each call `loadSubCompareWaveformForSelectedRow()`. Several can fire in one transaction. Whether the model cancels the previous load is **unverified**, so a stale window could overwrite a newer one.

**Safe Fix Plan:**
- Release or stop the player after the tab has been hidden for N seconds, and recreate it on `onAppear`.
- Replace the three `onChange` handlers with a single `.task(id: WaveformKey(rowID, videoURL, showStrip))`, which cancels automatically.

### P11-23 — Low — Re-entrancy windows and cleartext bearer tokens

**File:Line:** `EnginesSettings.swift:1196, 1242`; `RemoteServersSettingsSection.swift:31, 79-82, 334-342`

**Problem:**
- Refresh, Test Engine and Discover `Task`s set their `isTesting` flags inside the async function. A fast double-click can start two runs before the button is swapped for the spinner.
- The 2 s "Copied" `Task` is not cancelled. A second click gets its label reset early.
- `save()` accepts `http://` for any host and sends the stored Bearer token in cleartext. ATS usually blocks non-local hosts, but a `.local` or LAN hostname passes.

**Safe Fix Plan:**
- Set the flags synchronously before spawning the `Task`.
- Keep a `copyTask` that is cancelled before restarting.
- Show a non-blocking warning in the editor when a token is set and the scheme is `http` on a non-loopback host. Behavior stays allowed.

---

### Bonus Static Compile Issues

- `RemoteServersSettingsSection.swift:357` — `model.engines.addRemoteServer(name:baseURL:kind:bearerToken:undoManager:)` result is unused, while line 124 uses the result of the overload without `bearerToken`. Confirm `@discardableResult` and that `bearerToken` has a default. Otherwise it is an unused-result warning, which fails under warnings-as-errors.
- `ExportSheetView.swift:382` — one long `Text("…" + (cond ? … : " (\(…)\(…? …: "")"))` expression with nested interpolation. It is a type-checker "too complex" risk. Split it into a `let` string.
- `PresetsGlossaryView.swift:253` — `.onChange(of: preset.assFontName)` requires `ShowPreset.assFontName` to be an `Equatable` stored property. It is used alongside `preset.assStyleOptions.assFontName` (line 246), which suggests two sources of truth. Verify they exist and stay in sync.
- `PresetsGlossaryView.swift:1011` — `.onChange(of: entry)` requires `ShowGlossaryEntry: Equatable`. Verify.
- `DependenciesSettings.swift:462-467` — the `onAdded` closure contains only an empty `if` with a comment. It is dead code, not an error. Remove it or implement it.
- `SubCompareView.swift:940` — local-monitor closure touches `@MainActor` state. It compiles because the closure inherits `MainActor`, but it relies on AppKit invoking it on main. Mark it explicitly (`MainActor.assumeIsolated`) for Swift 6 hygiene.
- `ExportSheetView.swift:1337` — `catch MKVMuxError.cancelled` is not exhaustive for cancellation. See P11-08.
- `FlaggedReviewView.swift:796` — `Color.clear` is the only direct `Color.` token in these files. It is neutral, not a color literal, and is not a violation of the `DesignKit` rule.

### Checked, no issue found

- **Event monitors and observers:** `SubComparePage` is the only `NSEvent` monitor in the 8 files. It has no `NotificationCenter` observers and no `Timer` usage.
  - Monitor token is stored.
  - Removed exactly once (token nil'd, so no double `removeMonitor`).
  - Re-install is idempotent.
  - Holds only the app-lifetime `model`.
- **Waveform strip:** `AudioWaveformStripView` has no `Task`, `Timer` or monitor. `NSEvent.modifierFlags` is a static read, so no leak.
- **`Task` usage:** `ExportSheetView.muxTask` is cancelled in `onDisappear` and before re-launch (but see P11-08). Remaining `Task { … }` blocks (`DependenciesSettings`, `EnginesSettings`, `RemoteServersSettingsSection`) act on app-lifetime stores, hold no view-owned resources, and write only `@State`/model flags.
- **Settings `update` closures:** none of the closures passed to `engines.update { … }` read `engines.configuration` re-entrantly. They use `$0`, so no exclusivity (simultaneous access) hazard.
- **Global UI rules:**
  - No raw `DisclosureGroup`; `FullRowDisclosure` is used throughout.
  - No `Color.red`, `Color(red:)` or similar literals; all colors come from `Palette`, `Surface`, `KitInk` or semantic styles.
  - Every icon-only button (trash, xmark, ellipsis, play, refresh, copy) has `.help(...)`, and most also have `.accessibilityLabel`.
- **Canvas drawing:** `AudioWaveformStripView` snaps and clamps correctly. Divisions use `max(1, …)` and drag clamps are bounded. `switch` over `DragMode?` is exhaustive. `ExportedSubtitleFile` `Transferable` conformance is well-formed.
- **Swift 6 concurrency in views:** file-drop handler (`SubCompareView.swift:908-934`) hops to `Task { @MainActor }` before touching the model and captures only `Sendable` values.
- **Row actions:** Sub Compare row actions are wired. `masterCPS` cannot divide by zero (`masterDurationMs ≥ 1`).
- **Panels and file access:** `NSOpenPanel` usage is on main with explicit content types. No unsafe force-unwraps beyond the literal `URL(string:)!` for the AI Studio link.

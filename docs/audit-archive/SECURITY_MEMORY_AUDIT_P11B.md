# Security / Memory Audit — Pass 11B

Read-only static audit. No source files were edited, built, or grepped.

**Scope actually read:** `ContentView.swift`, `STTCompareView.swift`, `BitmapSubsView.swift`, `BatchQueuePanel.swift`.

> [!WARNING]
> **Coverage gaps**
> - `Sources/MultiLockOnSystem/AppModel.swift` **does not exist**. `AppModel` is split into `AppModel+*.swift` extensions. Those files were out of the allowed read set. Because of that, `activeExportJob()`, `cueCropImage(for:)`, `updateCueText`, `loadFullFrame`, and `WorkerProcessClient` / `MPVPlayerController` lifecycle could not be inspected. Findings that depend on them are marked **(unverified)**.
> - The "Queue / Jobs workspace view" was taken to be `BatchQueuePanel.swift` (`BatchQueueSectionView`). `CaptureQueueView.swift` is the other candidate and was not read.
> - `STTCompareCard` lives in another file. The S-037/S-038 call-site arguments (`speakerLabel:`, `reconciliationTooltip:`) could not be checked against its initializer. The pass-2 provenance indicator is not present in any file read.

## Pass 11B — AppModel, ContentView & Remaining Workspaces Audit

### P11B-01 — High — Find & Replace can target cues from every episode
- **File:Line:** `STTCompareView.swift:45-49`, `STTCompareView.swift:85-89`
- **Problem:**
  - `activeJobCues` falls back to **all cues from all jobs** when the selected job has no cues. This happens for a freshly queued, failed, or still-extracting job.
  - That unscoped array is passed as `cues:` to `FindReplaceBarView`, with `jobUID: model.selectedJobUID ?? activeJobCues.first?.jobUID`.
  - The cards and the table also show and edit other episodes' cues under the wrong job title.
  - Export and verify-advance use the same list.
  - Whether the replace actually crosses episodes depends on `FindReplaceBarView`, which was not read.
  - The data-corruption risk is real.
- **Safe Fix Plan:**
  - When `selectedJobUID` is set, return the scoped array even if it is empty. The existing `emptyStateView` already handles that case.
  - Keep the "all cues" fallback only for `selectedJobUID == nil`.
  - Pass `jobUID` and `cues` from the same scoped source.
  - No feature is lost.

### P11B-02 — Medium — `alignedCues` is a full recompute, called about 8 or more times per body
- **File:Line:** `STTCompareView.swift:45-64`, `:76`, `:93`, `:116`, `:122`, `:203`, `:340`, `:570`, `:579`, `:591`
- **Problem:**
  - `alignedCues` and `activeJobCues` are computed properties.
    - They filter the whole `@Query` array.
    - With a search term they run six `localizedStandardContains` per cue.
  - They are re-run for each of these:
    - `body`
    - `subtitleText`
    - the two `.disabled`
    - the `ForEach`
    - every keyboard event
    - `verifyAndJumpNext`
  - The `@Query` at `:38` fetches **every cue of every job**.
  - Each search keystroke mutates `model.searchText`, which is global state from `.searchable`. It then redoes N × 6 string searches several times.
  - `localizedStandardContains` is slow on large cue counts.
- **Safe Fix Plan:**
  - Scope the `@Query` by `jobUID` with a `#Predicate`. Do this through a custom `init(jobUID:)` that is re-created via `.id(jobUID)`.
  - Compute `alignedCues` once per body (`let cues = alignedCues` at the top of `body`) and pass it down.
  - Debounce `searchText` into a local `@State` with `.task(id:)`.

### P11B-03 — Medium — Window-wide key monitor swallows shortcuts outside the cue editors
- **File:Line:** `STTCompareView.swift:524-559`
- **Problem:**
  - `NSEvent.addLocalMonitorForEvents` is app-wide and not scoped to this window or to cue editors.
  - While the STT page is visible it returns `nil` for:
    - `⌘↓`
    - `⌘↑`
    - `⌘Return`
    - `⌥Space`
  - This also swallows those keys when:
    - the Find & Replace field has focus
    - the inspection sheet is key
    - Settings, the Export sheet, or another window is key
    - the inspector search field has focus
  - `⌘Return` therefore verifies a cue while the user is typing in an unrelated sheet.
  - The closure captures a **value copy of the `View` struct**, including `undoManager` and `allCues`, taken at install time.
  - `onAppear` can fire again on a window re-attach, and the monitor is only re-installed after `removeKeyboardMonitor()`. That is correct, but the monitor is not tied to window or scene teardown.
- **Safe Fix Plan:**
  - Guard the handler with `event.window === NSApp.keyWindow`. Also check that the first responder is one of the cue editors, or that `focusedCueUID != nil`, or that no sheet is attached (`inspectingCue == nil`).
  - Prefer `.onKeyPress` or `.keyboardShortcut` on the focused editors where possible. Keep the monitor only for `⌥Space`, whose NBSP insertion needs a monitor.
  - Add `NSWindow.willCloseNotification` cleanup.

### P11B-04 — Medium — Untracked frame-load `Task` writes stale state
- **File:Line:** `STTCompareView.swift:598-604`
- **Problem:**
  - `openFrameSheet` starts an unstored `Task` that assigns `inspectedFrame` unconditionally.
  - Open cue A, close it, quickly open cue B. A's slower result then overwrites B's frame, so the sheet shows the wrong image.
  - The task is never cancelled on sheet dismiss or `onDisappear`.
  - The `await model.loadFullFrame` presumably decodes video or image data. If it runs on the main actor, it freezes the UI **(unverified)**.
  - `inspectingCue` holds a live `@Model`. If the cue is deleted or merged while the sheet is open, `fullFrameInspectionSheet` reads `cue.index` on a detached model and can crash.
- **Safe Fix Plan:**
  - Store `@State var frameTask: Task<Void, Never>?`. Cancel it on open and dismiss.
  - After the `await`, check `!Task.isCancelled && inspectingCue?.uid == cue.uid` before assigning.
  - Replace `.sheet(item: $inspectingCue)` with a `UUID?` state, and resolve the cue from `alignedCues` inside the sheet. Close the sheet if it is missing.

### P11B-05 — Medium — Per-keystroke SwiftData writes, and bindings that outlive their cue
- **File:Line:** `STTCompareView.swift:209-220`, `:405-418`, `:446-452`
- **Problem:**
  - Each `Binding.set` calls `model.updateCueText(... undoManager:)` on every keystroke.
    - If it saves and registers undo per character **(unverified)**, that means a main-thread `save()` per keypress.
    - It also registers one undo step per character.
    - It triggers a full `@Query` refetch and a body rebuild, which feeds P11B-02.
  - The `get` closure captures the `@Model` instance `cue`. After `deleteCue`, `mergeCueWithNext`, or `splitCue`, SwiftUI may still evaluate a stale `get` or `set`. Reading a deleted SwiftData model can trap.
- **Safe Fix Plan:**
  - Use a local draft `@State` per row. Commit on `onSubmit`, on focus loss, or after about 400 ms of debounce, coalescing undo.
  - In the bindings, guard `cue.modelContext != nil && !cue.isDeleted`, otherwise return `""` and ignore the set.

### P11B-06 — Medium — `cueCropImage(for:)` runs inside the per-card `ForEach` closure
- **File:Line:** `STTCompareView.swift:208`
- **Problem:**
  - Each `LazyVStack` card evaluates `model.cueCropImage(for: cue)` on every parent body pass. This includes every progress tick, search keystroke, and selection change.
  - If the helper does file or image decode, it is main-thread I/O per visible card, per redraw **(unverified)**.
- **Safe Fix Plan:**
  - Make a small `CueCropImageView(cue:)` that loads asynchronously with `.task(id: cue.cropFilename)`.
  - Back it with an `NSCache` of downsampled `CGImage` values in `AppModel`. This works even if the helper is already cached; the cost is only a thin wrapper.

### P11B-07 — Medium — Synchronous `FileManager` and `NSImage(contentsOf:)` in `body`
- **File:Line:** `BitmapSubsView.swift:669-673`, `:355`, `:808`
- **Problem:**
  - `cropURL(for:in:)` calls `FileManager.default.fileExists` during body evaluation.
  - `BitmapImageCanvas.body` then does `NSImage(contentsOf: imageURL)`, a synchronous PNG decode on the main thread.
  - This repeats on every redraw. Redraw triggers include `model.cacheRevision &+= 1`, extraction progress, and `isDropTargeted` flips during a drag.
  - The decode is unconditional for large Blu-ray PGS bitmaps, up to 1920 px wide.
- **Safe Fix Plan:**
  - Pass a `URL?` without the existence check.
  - Load in `BitmapImageCanvas` with `.task(id: imageURL)` and store `@State var image: NSImage?`. Do the decode off the main actor, for example via `Task.detached` returning a `Sendable` `CGImage`. Fall back to the text view on failure.
  - Optionally add an `NSCache`.

### P11B-08 — Medium — Unscoped cue `@Query`, with filters repeated across the view
- **File:Line:** `BitmapSubsView.swift:12-14`, `:19-45`, `:345`, `:405`
- **Problem:**
  - `allCues` loads every cue of every job.
  - `activeCues` filters the full array each time it is read. It is read by `previewCue`, the count `Text`, the `ForEach`, and `selectedJob`'s dependents. `bitmapJobs` re-filters `allJobs` each time too.
  - The horizontal cue strip is an eager `HStack`, not a lazy one. Thousands of cues means thousands of buttons built, each with a `.help`. A PGS episode can have more than 1,500 cues.
- **Safe Fix Plan:**
  - Scope the query by `jobUID` (see P11B-02).
  - Compute `activeCues` and `bitmapJobs` once per body.
  - Switch the strip to `LazyHStack`.

### P11B-09 — Medium — The live-progress card invalidates every job row
- **File:Line:** `BatchQueuePanel.swift:21-49`, `:129-165`
- **Problem:**
  - `batchLiveProgressCard` is a computed property inside `BatchQueueSectionView.body`.
  - It reads `model.extractionProgressFraction`, `extractionProgressText`, and `activeRunningStage`. Those high-frequency `@Observable` values are therefore tracked by the section's body.
  - Every progress tick re-evaluates the whole section and rebuilds **all** `BatchJobRowCard`s.
    - The row inits take closure parameters, so SwiftUI cannot skip them.
    - Each row calls `job.staleStagesSummary`, `job.activeStageSummary`, and `job.selectedAudioTrackLabel`. These may decode JSON or compute stage staleness **(unverified)**.
  - This is a redraw storm during a batch run.
- **Safe Fix Plan:**
  - Move the progress card into its own `private struct BatchLiveProgressCard: View` that reads `@Environment(AppModel.self)` itself. The section body then only reads `isBatchRunning`.
  - Optionally have the rows take a small `Equatable` snapshot value instead of the `@Model`.

### P11B-10 — Medium — Destructive queue actions have no confirmation
- **File:Line:** `BatchQueuePanel.swift:112-114`, `:107-109`, `:357-359`
- **Problem:**
  - "Remove Pending Jobs" and per-row "Delete" call `removePendingJobs()` and `deleteJob(uid:)` immediately.
  - The delete is one mis-click in a context menu, and it likely removes cues and caches **(unverified)**.
  - There is no undo registration visible here either.
- **Safe Fix Plan:**
  - Add one `.confirmationDialog` at **section level** (not inside the `ForEach` or per row), driven by a `@State var pendingDestructive: DestructiveQueueAction?`.
  - Confirm bulk removals and delete of a non-completed job. Keep Remove Completed as is.

### P11B-11 — Medium — Launch tasks re-run for every window
- **File:Line:** `ContentView.swift:76-85`
- **Problem:**
  - `.task` runs once per `ContentView` instance.
    - In a `WindowGroup`, each new window (⌘N) re-runs `restoreInterruptedBatchStateIfNeeded`, `restoreLastSubCompareSessionIfNeeded`, `syncSourcesOnLaunch`, `probeAll`, `refreshAsync`, `SelfTest`, and `Snapshot`.
    - The result is duplicate probes and processes against shared state, and a possible double restore of an interrupted batch.
  - The sync calls (`SeedData`, `syncSourcesOnLaunch`, `restore*`) run on the main actor before the first `await`. If they walk directories or fetch SwiftData **(unverified)**, they delay first paint.
  - There is no teardown. No `onDisappear` or window-close hook cancels or tracks `probeAll` / `refreshAsync`. Task cancellation on view removal only helps if those `await`s are cooperative.
- **Safe Fix Plan:**
  - Add `model.didRunLaunchTasks` and guard the block with it. Alternatively move it to `App.init` or an `NSApplicationDelegate` `didFinishLaunching`.
  - Run directory-walking work through an `await` on a background actor.

### P11B-12 — Low — Export trigger can open the sheet for an unrelated job
- **File:Line:** `ContentView.swift:64-71`
- **Problem:**
  - ⌘E on a tab other than `.subCompare`, `.sttCompare`, or Capture, such as Presets & Glossary or Flagged Review, falls through to `model.activeExportJob()`.
  - It may present the export sheet for a job the user is not looking at.
  - `activeExportJob()` was not readable. If it performs a full-table `FetchDescriptor<ExtractionJob>` on the main actor, that fetch runs per ⌘E **(unverified)**.
- **Safe Fix Plan:** Restrict the trigger to export-capable sidebar items, or disable the menu command otherwise. Cache the job lookup via `model.selectedJobUID`.

### P11B-13 — Low — Inspector toolbar button disappears when the inspector is hidden
- **File:Line:** `ContentView.swift:22-50`
- **Problem:**
  - The Show/Hide Inspector and Settings buttons are declared with `.toolbar` **inside** `InspectorPanel`'s content. When `showInspector == false`, that content is gone and so are both buttons.
  - The user can only re-open the inspector via the keyboard shortcut or menu.
  - Settings becomes unreachable from the toolbar too.
- **Safe Fix Plan:** Move the `ToolbarItemGroup` to the `NavigationSplitView` level (or the detail column). Keep the same help strings.

### P11B-14 — Low — Rapid `try? save()` and `cacheRevision` bumps in toggle setters
- **File:Line:** `BitmapSubsView.swift:306-314`, `:582-589`, `:619-625`, `:641-647`
- **Problem:**
  - Each setter mutates the `@Model` and runs a synchronous `mainContext.save()`. Errors are swallowed by `try?`.
  - The Forced toggle also calls `stageCache.invalidateFrom(.stage1CueDetection, ...)`, which is file-system work on the main thread.
  - Each `cacheRevision &+= 1` broadcasts to every observer app-wide.
- **Safe Fix Plan:**
  - Run the invalidate on a background actor, then bump `cacheRevision` on the main actor once.
  - Replace `try?` with `do/catch` that surfaces a banner or log.

### P11B-15 — Low — Drop handler `Task` is untracked
- **File:Line:** `BitmapSubsView.swift:749-764`, `:716-719`, `:743-745`
- **Problem:**
  - `handleDroppedProviders` starts an unstored `Task`. It is not cancelled when the user leaves the tab.
  - It can import into the model after the page is gone. That is acceptable for an import, but a second drop races with the first.
  - The `loadFileURL` continuation always resumes exactly once.
- **Safe Fix Plan:** Hold the import `Task` in `@State` and ignore or queue a drop while one is running. Do not cancel an in-flight import on `onDisappear`, since a half-imported disc is worse than a finished one.

### P11B-16 — Low — Dangling blank sheet
- **File:Line:** `BitmapSubsView.swift:105-119`
- **Problem:**
  - The sheet content is an `if let` with no `else`. If `dvdPickerJobUID` points to a deleted job, the sheet presents blank and cannot be dismissed except by Escape.
- **Safe Fix Plan:** Add an `else { Color.clear.onAppear { model.dvdPickerJobUID = nil } }`.

### Colour-literal and DesignKit violations

Raw SwiftUI colours were found. These are Low severity, and each fix is a mechanical swap to a `DesignKit` token.

| File:Line | Literal | Fix |
|---|---|---|
| `BitmapSubsView.swift:790-791` | `Color(white: 0.08)` and `Color(white: 0.12)` | `Surface.videoCanvas`-derived checker tokens |
| `BitmapSubsView.swift:817` | `.foregroundStyle(.white)` | on-canvas text token |
| `BitmapSubsView.swift:818` | `.shadow(color: .black, …)` | overlay-shadow token |
| `BitmapSubsView.swift:884` | `Color.white.opacity(0.10)` | crosshair guide token |

### Bonus Static Compile Issues

None are certain. These are the risks worth a build check:

1. `STTCompareView.swift:526` — the `NSEvent.addLocalMonitorForEvents` handler is a nonisolated closure. It calls the `@MainActor` view methods `activeFocusedOrSelectedCue()`, `jumpFocus`, and `verifyAndJumpNext`, and reads `model`. This is a Swift 6 strict-concurrency candidate for "main actor-isolated … in a synchronous nonisolated context". Fix: annotate the closure `{ @MainActor event in … }`, or wrap in `MainActor.assumeIsolated`.
2. `STTCompareView.swift:204-302` — `STTCompareCard(...)` takes about 35 arguments and 14 closures inside `ForEach` inside `LazyVStack`. This is a type-checker-timeout candidate ("expression too complex"). Check the S-037/S-038 labels `speakerLabel:` and `reconciliationTooltip:` against `STTCompareCard.init`. They are the new, uncompiled arguments, and their position must match the declaration order. Also confirm `SubtitleCue.sttSpeakerLabel` and `sttReconciliationTooltip` are `String`, not optional, since both are used with `.isEmpty` at `:368-370`.
3. `STTCompareView.swift:494` — `cue.formattedTimeRange` and `SubtitleCue.formatMs` are assumed to exist. Verify both.
4. `STTCompareView.swift:141` — `.sheet(item:)` needs `SubtitleCue: Identifiable`. This is satisfied by `@Model` conformance.
5. `STTCompareView.swift:42-43` — `inspectedFrame: CGImage?` is `@State` and is assigned from an `await` on a `@MainActor` view `Task`. This is fine, provided `loadFullFrame` returns a `Sendable` `CGImage` (`CGImage` is `Sendable` in current SDKs).
6. `BitmapSubsView.swift:753-762` — an `[NSItemProvider]` is captured into `Task`. This is fine today because `Task` inherits the main actor. It will be an error if the closure ever becomes `Task.detached`, as P11B-07 suggests for decoding. Keep the detached part to the image decode only.

**`Dictionary(uniqueKeysWithValues:)` crash traps:** none in the read files.

### Checked, no issue found
- **Disclosure widgets:** no raw `DisclosureGroup` in any of the four files.
- **Help text:** every icon-only button has `.help(...)`.
  - STT: play/verify at `:388`/`:399`, layer pills at `:194`, Find & Replace at `:117`, Export at `:123`.
  - Queue: Retry, Move Up, Move Down, and the Clean Queue menu at `:122`.
  - Bitmap: all buttons.
- **Sheet and dialog placement:** no `.sheet` or `.confirmationDialog` inside a `Section` or a per-row loop.
  - `ContentView` has its sheet at the root of the window.
  - STT and Bitmap attach theirs at page level.
- **Keyboard monitor lifecycle:** `installKeyboardMonitor()` calls `removeKeyboardMonitor()` first, so no double install. It is removed in `onDisappear`, and `audioClipPlayer.stop()` is called on tab switch.
- **Retain cycles:** the view structs hold no strong self-reference. `model` is an environment class reference, and `@State keyMonitor` stores an opaque token. No timers, `NotificationCenter` observers, or Combine sinks appear in these files.
- **Drop handling:** `loadFileURL` resumes its continuation exactly once on every path.
- **Selection and sidebar persistence:** `SceneStorage` restore does not loop. It is guarded by `Store.isOverridden`, and the `onChange` write-back is one-way.
- **Bindings:** the `@Bindable` and `Bindable(model)` usage is valid.
- **Presets and track pickers:** `presets[0]` at `BitmapSubsView.swift:279` is guarded by `presets.isEmpty`. `trackIndices.first ?? 0` has a fallback.
- **Minimap math:** `SpatialPlacementMinimap` divides by `max(1, frameHeight)` and clamps the bounds. There is no zero-size trap.
- **Stale queue-row selection:** `BatchJobRowCard` position and move bounds checks are correct.
- **File panels:** the `NSOpenPanel.runModal()` calls are user-initiated, and no stale state results.

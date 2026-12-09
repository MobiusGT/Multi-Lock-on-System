## Pass 11C — CaptureQueue, FindReplace & AppModel Helpers Audit

Read-only pass. Scope read: `FindReplaceBarView.swift` (1–197), `CaptureQueueView.swift` (1–1100 of 1253), `ExportSheetView.swift` 15–75, `AppModel+Review.swift` 1–200. No code changed, no builds run.

**Not verified (outside the allowed read set):** the bodies of `replaceInCue` / `replaceAllInJob` / `FindReplaceEngine`, `BatchFolderScanner.resolveIndividualURLs`, `BatchQueueSectionView`, and `CaptureQueueView.swift` lines 1101–1253. Items that depend on them are marked *unverified*.

---

### P11C-01 — High — `loadFullFrame` has no cancellation or generation guard
- **File:Line:** `AppModel+Review.swift:47-93`
- **Problem:**
  - The function is `async` but never checks `Task.isCancelled` or a per-request generation token.
  - The detached ffmpeg `Process` (57-82) is not tied to the parent task. Cancelling the caller does not terminate ffmpeg, so a slow decode for cue A runs to completion.
  - Whether A's result can overwrite B depends on the caller, which assigns the returned image. Nothing in this function prevents it.
  - `readDataToEndOfFile()` blocks a cooperative-pool thread for the whole decode, and `waitUntilExit()` runs after it.
  - Rapid cue switching stacks multiple ffmpeg processes, each holding up to a 1280-px frame in memory.
  - No cache was seen in this function, so unbounded caching is not present here. The caller was not read.
  - `fetchJobs()` (line 48) is a full-table SwiftData fetch on the main actor.
- **Safe Fix Plan:**
  - Wrap the ffmpeg call in `withTaskCancellationHandler` and call `proc.terminate()` in `onCancel`.
  - Have callers hold a single `loadTask` and a `requestedCueUID`. Cancel the previous task on a new selection, and discard the result unless `requestedCueUID == cue.uid`.
  - Add `try Task.checkCancellation()` / `guard !Task.isCancelled` after the detached call.
  - Replace `fetchJobs().first` with a predicate `FetchDescriptor` (`fetchLimit = 1`).
  - If a cache is added, use `NSCache` with `countLimit` ≈ 8.

### P11C-02 — Medium — `cueCropImage` does synchronous disk I/O, redundant fetches and rendering on the main actor, and `cropFilename` is unguarded
- **File:Line:** `AppModel+Review.swift:15-43`
- **Problem:**
  - `CGImageSourceCreateWithURL` / `CreateImageAtIndex` decode a PNG synchronously, with no caching. If it is called from a row `body`, every redraw re-decodes the file.
  - The fallback path calls `fetchJobs()` (full fetch) and `SyntheticFrameRenderer.render` on every call, also uncached.
  - `cue.cropFilename` goes straight into `appending(path:)` with no check. A value containing `../` or an absolute path can escape `stage1CropsDirectory`, which is read-only path traversal. Exposure depends on whether `cropFilename` can come from imported or edited data.
- **Safe Fix Plan:**
  - Sanitize first: `let name = (cue.cropFilename as NSString).lastPathComponent`. Reject it if it is empty, `.`, `..`, or differs from the original. Then check that `url.standardizedFileURL.path` has the `cropsDir.standardizedFileURL.path + "/"` prefix.
  - Add an `NSCache<NSString, CGImage>` keyed by `jobUID/cropFilename` (count limit ~200). Invalidate it on re-extraction.
  - Move the decode to a detached task. Views should load it via `.task(id: cue.uid)` into `@State`.
  - Use a predicate fetch for the job lookup.
  - Cache the synthetic fallback per `(jobUID, zone)`.

### P11C-03 — Medium — `updateCueText` saves per call, and its undo can desync release notes
- **File:Line:** `AppModel+Review.swift:139-169`
- **Problem:**
  - `try? container.mainContext.save()` (162) runs on every call. A keystroke-bound caller causes a disk write per character, and `try?` swallows save errors.
  - `fetchCues()` fetches the whole cue table to find one uid (146).
  - Undo is registered even when `acceptQASuggestion` (154) fails or returns false.
  - In the QA-tracked branch the undo closure calls `updateCueText` with `logReleaseNoteIfTracked` defaulted to false. It reverts `editedText` but leaves the translation revision / release-note entry created by `acceptQASuggestion`, so audit data diverges from text.
  - The closure captures `undoManager` strongly, and `undoManager` retains the closure. This is a minor cycle that is cleared when the stack is pruned.
  - Undo is otherwise safe: it captures `previous` and re-registers a redo through the same path.
- **Safe Fix Plan:**
  - Commit text on submit or focus loss, or debounce saves (~0.5 s). Alternatively mutate in memory per keystroke and rely on autosave, saving explicitly on commit.
  - Register undo only if the mutation succeeded.
  - Make the QA-branch undo also revert the revision entry, or register undo with a captured revision id.
  - Capture `undoManager` weakly.
  - Use `FetchDescriptor` with `#Predicate { $0.uid == uid }`.

### P11C-04 — Medium — `activeExportJob` does two uncached full-table fetches with O(jobs × cues) scans
- **File:Line:** `ExportSheetView.swift:36-52`
- **Problem:**
  - Each call runs `fetchJobs()` and `fetchCues()`, which load every cue of every episode.
  - It then runs `cues.contains(where:)` per job, which is O(J·C) and can run twice per call.
  - It is not cached. I could not confirm whether it is called from `body` because the call sites were not read. If it is, every redraw repeats the fetch.
- **Safe Fix Plan:**
  - Build `Set(cues.map(\.jobUID))` once, or use `FetchDescriptor<SubtitleCue>` with `fetchLimit = 1` and a predicate per candidate job.
  - Resolve the job once when the sheet opens (`.task` or `@State`) and pass it down.
  - Behavior is unchanged: the selected job with cues, else the first job with cues, else the selected job, else the first job.

### P11C-05 — Medium — `CaptureQueuePage` body observes live extraction progress, so progress ticks re-evaluate the whole page
- **File:Line:** `CaptureQueueView.swift:142-169, 171-373`
- **Problem:**
  - `extractionProgressCard` reads `model.extractionProgressText` and `extractionProgressFraction` inside computed properties of the page's `body`. Those are `@Observable` reads, so every progress update invalidates the entire page. That includes `filteredJobs`, the `activePreset` lookup, and the `SelectedJobMetadataCard` initializer with about 20 closures, which cannot be diffed.
  - `readiness` (line 34-36) recomputes `activeReadinessSummary()` per body, and `model.scrubTimestamp(for:)` is also read in `body`.
- **Safe Fix Plan:**
  - Extract `extractionProgressCard` into its own `private struct ExtractionProgressCard: View` that reads the progress properties. The parent then no longer depends on them.
  - Throttle progress writes at the model (≥ 100 ms or ≥ 1 % steps).
  - Cache `readiness` via `onChange` or `@State`.
  - Optionally bundle the card's callbacks into one `Equatable` actions struct.

### P11C-06 — Medium — Drop and import paths do file I/O on the main actor, and their tasks are untracked
- **File:Line:** `CaptureQueueView.swift:503-511, 550-553, 576-583, 591-617, 603`
- **Problem:**
  - Each `Task { }` is created inside the `@MainActor` view, so it inherits the main actor.
  - The drop handler calls `FileManager.fileExists(atPath:isDirectory:)` (603). `BatchFolderScanner.resolveIndividualURLs(...)` (504, 610) is called synchronously on the main actor, and `model.existingQueuedPaths()` runs there too. If the scanner does `contentsOfDirectory`, resource-value or symlink resolution, this can beachball on a network or large volume. *Unverified* — the scanner source was not read.
  - `fileExists` follows symlinks. A symlink-to-directory drop is treated as a folder and opened in the batch sheet, which is probably intended. A dangling symlink falls through to `importVideos`.
  - None of the tasks is stored or cancelled. They survive navigation away. This is usually harmless because the work is import and enqueue and `model` outlives the view. However, `extractEmbeddedSoftsub` (578) writes to a user-chosen file with no cancel path, and the writes `model.extractionErrorMessage` after dismissal.
  - A multi-provider drop is loaded serially (594). A provider that never calls back would hang the task forever because the continuation is not guarded by a timeout.
- **Safe Fix Plan:**
  - Move scanning and `fileExists` into `Task.detached` (or a nonisolated async scanner) and hop back to the main actor only for model mutations.
  - Store the tasks in the model (`importTask`) and cancel them in `onDisappear` only where cancellation is safe. Do not cancel in-flight imports that have already begun mutating the queue.
  - Standardize and resolve symlinks (`resolvingSymlinksInPath`) for the enqueue path before dedupe against `existingQueuedPaths()`.
  - Load drop providers with a `TaskGroup`.

### P11C-07 — Low — Find & Replace "Replace" ignores `jobUID == nil`, and match counting runs on every redraw
- **File:Line:** `FindReplaceBarView.swift:23-29, 81-87, 152-182`
- **Problem:**
  - Cross-episode safety, as far as visible:
    - `Replace All` is disabled when `jobUID == nil` (94) and `replaceAll()` guards it (185).
    - Single-cue `Replace` only fires when the selected cue is in the passed-in `cues` array (`selectedCueMatches`, 31-37). An empty or other-episode selection therefore cannot be mutated from this view.
  - Whether `replaceAllInJob` filters by `jobUID` or mutates every cue is *unverified*. That is the real cross-episode risk, and the view relies on it completely.
  - `matchCount` is computed in `body`. It maps every cue to text and runs the engine on every redraw, and the match-count pill, the Replace button and the Replace All button each read it per body. `replaceCurrentOrNext` re-counts per cue.
  - `Replace` has no `jobUID == nil` gating, but it is harmless as above.
  - Undo is handled via `undoManager` passed to the model, with the "atomic ⌘Z" behavior documented in the header. Save batching (per cue vs once per replace-all) is *unverified*.
  - Regex error handling is *unverified*. The help text claims metacharacters are escaped, so user patterns are treated as literals.
  - There is no debounce on the find field.
- **Safe Fix Plan:**
  - In `replaceAllInJob`, assert `cue.jobUID == jobUID` and fetch with a predicate. Return a zero-result summary if the job has no cues.
  - Save once at the end of replace-all, and register one undo group with before/after snapshots of only the changed cues.
  - Verify the engine escapes the query with `NSRegularExpression.escapedPattern`, and handle a `nil` regex without crashing.
  - Compute the count in `@State` via `.task(id: [query, flags, cues.count])` with a ~200 ms debounce. Keep it off the render path.

### P11C-08 — Low — Destructive "Detach" companion media has no confirmation (undoable)
- **File:Line:** `CaptureQueueView.swift:929-935, 350-352`
- **Problem:**
  - `Button("Detach", role: .destructive)` immediately clears the pairing. `detachCompanionMedia(... undoManager:)` is passed an `undoManager`, so it is recoverable with ⌘Z.
  - Risk is low. Job removal and other destructive actions live in `BatchQueueSectionView`, which was not read.
- **Safe Fix Plan:**
  - Leave as is, since it is undoable. Optionally add a `.confirmationDialog` attached to the button's parent view (never a `Section`) when the job is mid-extraction.

---

### Checked, no issue found
- **`CaptureQueueView.swift` 1–1100:** `.sheet` modifiers (393, 412) attach to the root `Group`, not a `Section`. There are no `.confirmationDialog`s on `Section`s.
- **`CaptureQueueView.swift` 1–1100:** no `DisclosureGroup`.
- **`CaptureQueueView.swift` 1–1100:** no raw `Color.red`, `Color(red:)` or similar literals. Colors use `Palette` / `Surface` tokens.
- **`CaptureQueueView.swift` 1–1100:** no icon-only buttons missing `.help`. Toolbar buttons have titles and `.help`, and all `Button`s seen have `.help` or are text buttons.
- **`FindReplaceBarView.swift`:** the close `xmark` button has `.help` and an accessibility label. The toggle pills have `.help`.
- **`.task(id: selectedJob?.uid)` + `.onDisappear { frameScrubber.cancelAll() }`** (429-438) cancels in-flight scrub decodes on dismissal.
- **`NSOpenPanel` / `NSSavePanel` use** (`runModal`) is synchronous but user-initiated and standard.
- **`updateCueText`:** the guard `previous != newText` prevents no-op undo entries.
- **`updateCueText` undo:** the undo/redo chain is self-consistent for plain text edits.
- **`loadFullFrame`:** ffmpeg arguments are passed as an `[String]` array with no shell, so there is no command-injection vector. stdin is `/dev/null` and stderr is discarded, so no pipe-deadlock on stderr.
- **`loadFullFrame`:** the `fileExists` check on `job.sourcePath` precedes spawning ffmpeg, and a synthetic fallback exists.
- **`activeExportJob`:** it has a deterministic fallback chain and cannot return a job from another episode with stale cues. It only performs read-only fetches.

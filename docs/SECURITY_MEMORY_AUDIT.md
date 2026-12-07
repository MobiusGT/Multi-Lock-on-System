# Security & Memory Audit — Multi Lock-on System

Read-only static audit. No builds, tests, or git commands were run, and no source files were changed. Line numbers refer to the working tree on 2026-12-06.

## Pass 1 — Swift Memory, C-ABI & Process Lifecycle

**Scope:** `MPVLibraryLoader.swift`, `MPVPlayerController.swift`, `MPVPlayerView.swift`, `Stage1Runner.swift`, `TemporalMedianCompositor.swift`, `FrameScrubberService.swift`, `AudioWaveformExtractor.swift`, `MKVMuxer.swift`.

### Summary

| ID | Severity | Area | One-liner |
|---|---|---|---|
| P1-01 | Critical | libmpv | `mpv_terminate_destroy` can run while the event queue is still using the same `mpv_handle` (use-after-free) |
| P1-02 | High | OpenGL / libmpv | `mpv_render_context_free` runs with no CGL context current (crash or GL object leak on tab switch or close) |
| P1-03 | High | Subprocess | `MKVMuxer` reads stdout to EOF before stderr, which can deadlock at 64 KB |
| P1-04 | Medium | libmpv / Concurrency | The event drain holds the controller strongly, so `deinit` can run on the background queue and race `renderFrame` |
| P1-05 | Medium | libmpv | After `reloadEngine` the layer's `isRenderAttached` is stale, so the video stays black and never reattaches |
| P1-06 | Medium | libmpv | `ADVANCED_CONTROL=1` is set but its update contract isn't followed, so the core can stall or hang on teardown |
| P1-07 | Medium | Subprocess | `AudioWaveformExtractor` has the same sequential stdout/stderr deadlock |
| P1-08 | Medium | Subprocess | Mux and waveform cancellation can miss the process, so a cancelled job keeps running |
| P1-09 | Medium | Main thread / Subprocess | `ActiveProcessBox.terminateSafely` busy-waits up to 150 ms on the main actor during every scrub |
| P1-10 | Medium | Memory | Stage 1 bracket-probe frame cache has a high peak: up to 40 full crops × 4 concurrent cues |
| P1-11 | Low | Subprocess | Stale scrub tasks can kill the current request's `ffmpeg` through `store()` |
| P1-12 | Low | Concurrency | Blocking pipe I/O and Vision run inside cooperative-pool tasks |
| P1-13 | Low | Temp files | Live `.ass` temp file leaks after `reloadEngine`, and the live subtitle is dropped |
| P1-14 | Low | dlopen | `dlopen` handle leaks when a symbol is missing; probing creates a throwaway mpv instance on the main thread |
| P1-15 | Low | Data safety | MKV output replacement isn't atomic, so the previous output is lost if the move fails |

---

### P1-01 — Critical — `mpv_handle` use-after-free between event drain and teardown

- **Location:** `Sources/MultiLockOnSystem/DesignKit/Components/MPVPlayerController.swift:347-418` (drain), `:459-464` (`activeClient`), `:557-571` (`teardownAll` → `terminateDestroy` at `:570`)
- **Problem:** `drainEventsOnQueue` runs on `eventQueue`. It gets `(lib, ctx)` from `activeClient()`, releases the lock, and then calls `mpv_wait_event(ctx)`, `mpv_get_property*` and `readAudioTracks` (up to five property reads per track) on that raw pointer. Meanwhile `teardownAll()` runs on the main thread (from `reloadEngine` when settings change, `teardown()` when a tab closes, or `deinit`). It clears `handle` under the lock and calls `mpv_terminate_destroy(oldHandle)`. Nothing serialises the two, so the drain can be inside an mpv call on a freed handle. That is undefined behaviour and in practice an `EXC_BAD_ACCESS`, most likely during `fileLoaded` / `track-list/count` handling, which makes many calls per event. Clearing the wakeup callback first doesn't help: a drain block may already be queued or running.
- **Safe Fix Plan:** Serialise destruction with the event queue. In `teardownAll`, after taking `lib`/`oldHandle` out under the lock, do `setWakeupCallback(oldHandle, nil, nil)` and then run `lib.terminateDestroy(oldHandle)` inside `eventQueue.sync { … }`. This is safe because `eventQueue` never syncs back to main. Pass `eventQueue` into `MPVNativeStateBox` (or have it own the queue) so every caller of `teardownAll`, including `deinit`, goes through the same path. Playback behaviour doesn't change.

### P1-02 — High — `mpv_render_context_free` runs without the GL context current

- **Location:** `MPVPlayerView.swift:261-263` (`dismantleNSView`), `:289-291` (`viewDidMoveToWindow` with `window == nil`), `:408-413` (`detachFromMPV`); `MPVPlayerController.swift:543-555` (`detachRenderContext`), `:557-558` (`teardownAll`), `:78-80` (`deinit`)
- **Problem:** mpv's render API requires the OpenGL context to be current when `mpv_render_context_free` is called, because it deletes textures, FBOs and shaders. Every detach path runs outside `draw(inCGLContext:)`, so either no CGL context is current, or whichever context happens to be current is used. Results:
  - The `gl*` entry points crash, because they dispatch through the current context and it is NULL.
  - mpv deletes object names in some other context.
  - The GL objects leak for the life of the process.

  This happens on every tab switch, window close, Sub Compare dismissal, and engine reload.
- **Safe Fix Plan:**
  1. In `MPVCAOpenGLLayer.draw`, keep the layer's context: `CGLRetainContext(ctx)` once, stored in a property, released in `deinit`.
  2. In `detachFromMPV()`: `CGLLockContext(ctx)`, save `CGLGetCurrentContext()`, `CGLSetCurrentContext(ctx)`, call `controller.detachRenderContext()`, restore the previous context, `CGLUnlockContext(ctx)`.
  3. For controller-initiated teardown (`reloadEngine` / `deinit`), have the layer register a `makeCurrent`/`restore` pair (or the retained `CGLContextObj`) with `MPVNativeStateBox` when it attaches. `detachRenderContext()` then wraps `renderContextFree` with it.

  The order "render context before `terminate_destroy`" stays as it is.

### P1-03 — High — `MKVMuxer` pipe deadlock (sequential stdout→stderr reads)

- **Location:** `Sources/MultiLockOnSystemKit/MKVMuxer.swift:293-295`
- **Problem:** Both pipes are attached, but the code calls `outPipe.readDataToEndOfFile()` first and only then reads `errPipe`. If `mkvmerge`, or the `ffmpeg -c copy` fallback, writes more than about 64 KB to stderr, the child blocks on `write(2)`. It never closes stdout, so the parent waits forever. The ffmpeg fallback triggers this easily on damaged input, because it prints one error line per bad packet even with `-loglevel error`. The export then hangs with no progress until the user cancels.
- **Safe Fix Plan:** Drain both pipes at the same time. Read `errPipe` on a separate `DispatchQueue.global().async` (or a `readabilityHandler` that appends to a locked buffer), read `outPipe` on the current thread, join with a `DispatchGroup`, then call `waitUntilExit()`. Optionally keep only the last ~16 KB of each stream for the error detail. Callers see no difference.

### P1-04 — Medium — Controller `deinit` can run on `eventQueue`, off the main thread

- **Location:** `MPVPlayerController.swift:341-345`, `:347-418`, `:78-80`
- **Problem:** `eventQueue.async { [weak self] in self?.drainEventsOnQueue() }` holds a strong `self` for the whole drain. If the last outside reference goes away during a drain (for example when the view is torn down), `deinit` runs on `eventQueue`. `deinit` then calls `stateBox.teardownAll()` → `detachRenderContext()` from a background thread. That has the GL problem from P1-02, and it also races `renderFrame` on the main thread. `renderFrame` copies `rctx` under the lock and then renders without holding it, so the render context can be freed mid-render (use-after-free).
- **Safe Fix Plan:** Don't keep the controller alive across C calls. Make the drain a method on `MPVNativeStateBox`, or have it capture `stateBox` plus a `weak` controller that is only used inside the `Task { @MainActor … }` UI updates, which already use `[weak self]`. The controller then always deallocates on the main actor. With P1-01's queue serialisation, the drain can't overlap teardown.

### P1-05 — Medium — Stale `isRenderAttached` after `reloadEngine` gives a black canvas

- **Location:** `MPVPlayerView.swift:330`, `:382-392`; `MPVPlayerController.swift:93` (`teardown(keepVideoReference: true)` inside `reloadEngine`)
- **Problem:** `reloadEngine` frees the render context through `teardownAll()`, but the layer still has `isRenderAttached == true`. `loadedVideoURL` is kept, so SwiftUI doesn't rebuild the representable. From then on every `draw` calls `renderFrame`, which finds `renderContext == nil` and does nothing. The new mpv instance is never attached and the canvas stays blank until the view is rebuilt. This happens when the user switches the libmpv source in Settings.
- **Safe Fix Plan:** Add a `renderGeneration: UInt64` (or `hasRenderContext`) to `MPVNativeStateBox`, incremented on `install`/`teardownAll`. The layer stores the generation it attached to, and in `draw` reattaches when they differ. Also call `glLayer.setNeedsDisplay()` after `reloadEngine` finishes.

### P1-06 — Medium — `MPV_RENDER_PARAM_ADVANCED_CONTROL` contract not honoured

- **Location:** `MPVPlayerController.swift:475`, `:484` (`advancedControl = 1`), `:504-508` (update callback), `:519` (`renderContextUpdate` only inside `renderFrame`)
- **Problem:** With advanced control on, `render.h` requires calling `mpv_render_context_update()` whenever the update callback fires. With advanced control the core can block waiting on the renderer. Here, `update` only runs when Core Animation decides to call `draw`. A `setNeedsDisplay` on a layer in a minimized, occluded or off-screen window may never be drawn, which can stall the mpv core. A later `mpv_terminate_destroy` on the main thread then waits on that stalled core and freezes the UI. The app uses no advanced-control features (no `MPV_RENDER_PARAM_SKIP_RENDERING`, no flags inspection).
- **Safe Fix Plan:** Remove the `advancedControl` parameter, or set it to `0`. Nothing user-facing depends on it. If it must stay, call `renderContextUpdate` straight from the update callback path (on a serial render queue with the context locked), not only from `draw`.

### P1-07 — Medium — `AudioWaveformExtractor` pipe deadlock

- **Location:** `Sources/MultiLockOnSystemKit/AudioWaveformExtractor.swift:299-301`
- **Problem:** Same pattern as P1-03: stdout is read to EOF before stderr. Each slice of stdout is small (~80 KB), but a corrupt audio stream makes `ffmpeg` print one error line per packet to stderr. Once that passes 64 KB, the detached task hangs until cancellation kills it. Hung waveform loads also hold the `AudioWaveformWindowCache` actor's `loadWindow` suspended. The actor is re-entrant, so this costs resources rather than deadlocking the actor.
- **Safe Fix Plan:** Same concurrent drain as P1-03, or route stderr to `FileHandle.nullDevice` and report a generic error. The detail string is only used for display.

### P1-08 — Medium — Mux and waveform cancellation can miss the child process

- **Location:** `MKVMuxer.swift:277-292`, `:302-304`, `:365-392`; `AudioWaveformExtractor.swift:283-298`, `:310-312`, `:400-427`
- **Problem:** The box stores the `Process` *before* `run()`. If `onCancel` fires before `run()` (or before `box.set`), `terminateAndClear()` sees `isRunning == false`, does nothing, and clears the box. `run()` then starts a process nothing can reach anymore. For `mkvmerge`/`ffmpeg` that is a multi-minute mux that keeps writing a `.partial.mkv` after the user cancelled. The `try Task.checkCancellation()` calls inside the `Task.detached` closures (`MKVMuxer.swift:278`, `AudioWaveformExtractor.swift:284`, `:303`) never fire, because detached tasks don't inherit cancellation. Termination is SIGTERM only, with no escalation.
- **Safe Fix Plan:** Add an `isCancelled` flag to both boxes. `terminateAndClear()` sets it. Add a `launch(_:)` helper that, under the lock, refuses to `run()` if the flag is set and terminates right after `run()` if cancellation happened in between. Better still, reuse `ActiveProcessBox`, which already escalates SIGTERM → SIGKILL. Remove the dead `checkCancellation()` calls, or replace them with box-flag checks.

### P1-09 — Medium — Main-actor busy-wait in `ActiveProcessBox.terminateSafely`

- **Location:** `Sources/MultiLockOnSystem/FrameScrubberService.swift:74-86`, called on the main actor from `:130` (`requestFrame`) and `:200` (`cancelAll`)
- **Problem:** `terminateSafely` spins with `usleep(10_000)` for up to 150 ms waiting for SIGTERM to take effect. `requestFrame` is called for each scrub or slider step on `@MainActor`, so fast scrubbing can stall the UI for up to 150 ms per event. There is also a small PID-reuse window: `isRunning` → `kill(pid, SIGKILL)` after Foundation has already reaped the child.
- **Safe Fix Plan:** Keep the synchronous `process.terminate()` on the main actor. Move the wait-then-SIGKILL step to `DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.15)`, which checks `process.isRunning` before `kill`. For the PID race, use `process.interrupt()`/`terminate()` again, or check `processIdentifier` against `isRunning` inside the same closure. Teardown still guarantees no orphans.

### P1-10 — Medium — High peak memory from Stage 1 bracket-probe frame caches

- **Location:** `Sources/MultiLockOnSystem/Stage1Runner.swift:401-431` (`makeBracketProbe`, `maxFrames` up to 40 at `:411`), `:202` (`maxConcurrentCues` up to 4), `:210-282`
- **Problem:** Each bracket probe keeps up to 40 uncompressed RGBA crops for its whole binary search, which needs at most 4 frames. With up to 4 cue tasks at once, peak memory is about `4 × 40 × cropW × cropH × 4` bytes. Estimates: about 300 MB for a 1920×250 bottom zone, and over 1 GB for 4K sources or auto-expanded or tall top zones, on top of the composite buffers. The memory is bounded and freed afterwards, but these spikes can trigger memory pressure on 8 GB machines.
- **Safe Fix Plan:** Budget concurrency by crop size: `maxConcurrentCues = clamp(budgetBytes / (40 × bytesPerFrame), 1, 4)` with a budget of e.g. 256 MB. Or lower the cap to about 16 frames, since the binary search over ≤1500 ms at ≤4 probes doesn't need 40. Either way the output timings stay the same.

### P1-11 — Low — Stale scrub request can kill the current request's `ffmpeg`

- **Location:** `FrameScrubberService.swift:39-48` (`store`), `:314-319` (`run()` then `store`)
- **Problem:** `store()` terminates *all* other registered processes. Suppose a cancelled request N is between `process.run()` and `processBox.store(process)` when request N+1 has already stored its process. N's `store` then kills N+1's `ffmpeg`. N+1 falls back to software decode, which doubles latency, and can show "could not decode frame" if it is hit again. Separately, if cancellation lands before `store`, nothing can terminate that process. It is a single frame, so this is a minor leak.
- **Safe Fix Plan:** In `runFFmpeg`, check `Task.isCancelled` right after `run()`. If cancelled, `terminateSafely(process)` and return `nil` without calling `store`. Optionally tag stored processes with `requestID` and make `store` a no-op for older IDs.

### P1-12 — Low — Blocking work inside Swift Concurrency cooperative threads

- **Location:** `Stage1Runner.swift:210-281`, `:1132-1253` (task groups calling synchronous `reader.availableData`, `waitUntilExit`, and Vision); `:1336`, `:1611` (`DispatchQueue.concurrentPerform` from inside async contexts)
- **Problem:** Up to 4 child tasks plus their parent block cooperative-pool threads on pipe reads and Vision, while `concurrentPerform` adds more parallel work on top. On lower-core machines this can starve other `async` work in the app, such as waveform loads and actor hops, for the length of a Stage 1 run. It isn't a leak, but it is a known hazard.
- **Safe Fix Plan:** Run the synchronous helpers (`refineAndCompositeCue`'s ffmpeg and Vision body) on a dedicated `DispatchQueue`/`OperationQueue` (width = `maxConcurrentCues`) bridged with `withCheckedContinuation`. Keep the task group for ordering and cancellation.

### P1-13 — Low — Live subtitle temp file leaks after an engine reload

- **Location:** `MPVPlayerController.swift:276-283`, `:562-574`, `:78-80`, `:368-374`
- **Problem:** `teardownAll()` deletes the `.ass` file and clears `stateBox.tempSubtitleURL`, but the controller keeps `liveSubTempURL`. The next `updateLiveMasterSubtitles` writes the file again but doesn't call `setTempSubtitleURL` (that only happens on first creation). After a reload, `deinit` (which only calls `stateBox.teardownAll()`) leaves `mlos-mpv-live-*.ass` behind in the temp directory. The `.fileLoaded` re-attach also finds the file gone, so the live Master preview disappears until the next cue edit.
- **Safe Fix Plan:** In `updateLiveMasterSubtitles`, always call `stateBox.setTempSubtitleURL(url)` after writing. In `teardownAll`, don't delete the subtitle file when `keepVideoReference` is set (pass a flag), or rewrite it before `openVideo` in `reloadEngine`.

### P1-14 — Low — `dlopen` handle leak and heavy probing on the main thread

- **Location:** `Sources/MultiLockOnSystemKit/MPVLibraryLoader.swift:397-401`, `:483-495` (called from `:424`, which runs on the main actor from `MPVPlayerController.swift:95`)
- **Problem:** If `MPVDynamicLibrary.init` throws `missingSymbol`, the `rawHandle` from `dlopen` is never `dlclose`d. On every `reloadEngine`, `readRuntimeVersionString()` also builds and initialises a complete throwaway `mpv_handle` (core threads, demuxer setup) synchronously on the main thread. Keeping successful handles open for the life of the process is fine and intentional, since unloading libmpv is unsafe.
- **Safe Fix Plan:** `dlclose(rawHandle)` in a `catch` around `try MPVDynamicLibrary(...)` (it is safe here because nothing has used the library yet). Cache `runtimeVersion` per canonical path next to the library cache, so the throwaway instance is created at most once per dylib, or move the probe off the main actor.

### P1-15 — Low — Replacing an existing MKV output isn't atomic

- **Location:** `MKVMuxer.swift:318-321`
- **Problem:** The existing `outputURL` is removed before `moveItem`. If the move fails (permissions, cross-volume edge cases, sandbox), the user's previous muxed file is already gone and the new one is still a hidden `.partial.mkv`, which the generic `catch` then deletes.
- **Safe Fix Plan:** Use `FileManager.replaceItemAt(outputURL, withItemAt: partialURL)` when the destination exists, and `moveItem` otherwise.

---

### Verified OK (no action needed)

- **mpv strings:** `mpv_get_property_string` results are always released through `mpv_free` (`MPVLibraryLoader.swift:535-540`). The `strdup` argv in `runCommand` is freed in a `defer` (`:574-580`).
- **C structs:** `MPVEventC`, `MPVEventPropertyC`, `MPVRenderParamC`, `MPVOpenGLInitParamsC` and `MPVOpenGLFBOC` match the mpv 2.x C layouts, and the render-param enum values are correct.
- **Callbacks:** Both use `passUnretained`, so there are no retain cycles. Each is cleared to `nil` before its owner is freed (`MPVPlayerController.swift:552`, `:569`). mpv serialises callback invocation with set-callback internally.
- **Teardown order:** The render context is freed before `mpv_terminate_destroy` (`:557-571`).
- **`TemporalMedianCompositor`:** Every pointer loop is bounded by `expected = w × h × 4`, and frames are pre-filtered to `count >= expected`, so there are no out-of-bounds reads or writes. The median-3/4/5 networks are correct.
- **Stage 1 Vision and CGImage loops:** All wrapped in `autoreleasepool`. Read buffers are compacted, so memory stays bounded.
- **Stage 1 subprocesses:** stdout only, with stderr going to `/dev/null`, so the single pipe can't deadlock. The `defer` closes the reader and SIGTERM→SIGKILLs the child on every exit path, so no orphans.
- **`FrameScrubberService.runFFmpeg`:** Drains stdout before `waitUntilExit`, with stderr going to `/dev/null`.
- **`AudioWaveformWindowCache`:** A bounded LRU (≥4, default 24 entries).

### Bonus Static Issues

No obvious compile or type mismatches were found in `AudioWaveformExtractor.swift` or `MKVMuxer.swift`. Semantic issues:

1. **`MKVMuxer.swift:186`: wrong `-disposition` stream specifier.** `"-disposition:s:s:\(subIndex)"` produces `-disposition:s:s:0`. Unlike `-metadata`, `-disposition` takes the stream specifier directly (`-disposition:s:0 default`), so `s:s:0` is very likely rejected as an invalid stream specifier, and the whole `ffmpeg` fallback mux fails. Fix: `"-disposition:s:\(subIndex)"`. The `-metadata:s:s:N` / `-metadata:s:t:N` forms on lines 184-185 and 192 are correct.
2. **Dead cancellation checks inside `Task.detached`:** `MKVMuxer.swift:278`, `AudioWaveformExtractor.swift:284` and `:303` never fire (see P1-08).
3. **`AudioWaveformExtractor.swift:304`:** A non-zero exit with *partial* stdout counts as success, so a slice truncated by a mid-stream decode error is drawn without warning. Consider treating `terminationStatus != 0` as `ffmpegFailed` unless `outData.count` reaches about 90% of the expected `8000 × 2 × durSec` bytes.


---

## Pass 2 — Swift Security, Injection, Secrets & Packaging

**Scope (read-only, no builds, tests or repo-wide scans):** `DependencyCommandBuilder.swift`, `DependencyManager.swift`, `SoftsubExtractor.swift`, `Stage1BitmapRunner.swift`, `StageCacheManager.swift`, `SubCompareSessionStore.swift`, `MKVMuxer.swift` (security lens only), `Package.swift`, `tools/entitlements.plist`, `tools/make_dmg.sh`, `KeychainStore.swift` (the Keychain helper) and `EngineRegistry.swift` (grepped for secrets only). Paths are relative to `Sources/MultiLockOnSystemKit/` unless they start with `Sources/` or `tools/`.

### Summary

| ID | Severity | Area | One-liner |
|---|---|---|---|
| P2-01 | High | Supply chain | `uv` is installed with `curl \| sh`, and static ffmpeg is downloaded with no pinned version or checksum. Quarantine is then stripped. |
| P2-02 | High | Dylib / exec trust | User-overridable tool paths and the libmpv dylib path are saved in `UserDefaults`, then executed or `dlopen`ed with no ownership, permission or signature check. |
| P2-03 | High | Packaging | `disable-library-validation` and baked-in `LC_RPATH`s (IINA and `/opt/homebrew/lib`) allow dylib planting in the main process. |
| P2-04 | Medium | ffmpeg input | Untrusted container files go to `ffmpeg -i` with no `-protocol_whitelist` (local-file read or SSRF through crafted playlist content). |
| P2-05 | Medium | Destructive file op | `MKVMuxer` calls `removeItem(outputURL)` with no regular-file check. A directory or hardlink target is not guarded. |
| P2-06 | Medium | Subprocess | `readVersionOutput` runs a user-chosen binary on every probe with no timeout, and waits for exit before draining the pipes. |
| P2-07 | Medium | Path handling | Font attachments are filtered by extension only, so a symlink named `x.ttf` embeds any readable file into the shared MKV. |
| P2-08 | Low | Path traversal | Worker-supplied `cropPath` / `cropFilename` are trusted without a containment check. |
| P2-09 | Low | Session store | Session files have no size cap, and `listSummaries` fully decodes every session. A restored `attachedVideoPath` is unvalidated. |
| P2-10 | Low | Cache purge | The purge assumes `jobs/<uuid>` is not a symlink. |
| P2-11 | Low | Secrets | Keychain items are migratable and use the legacy keychain. No leaks were found. |
| P2-12 | Low | Packaging / logs | `codesign --deep` applies the entitlement to every nested binary. `runExternalCommand` logs the full argv. The ad-hoc DMG path has no authenticity chain. |

### Verified clean (no action needed)

- **Shell injection:** the only shell invocations are `/bin/zsh -c` in `DependencyCommandBuilder.swift:120-131`, `:161-179` and `:257-261`. Every interpolated value is the app-controlled `managedBinDirectory` or a constant URL, and both go through `shellQuote` (`:264`), which is correct for `'`. No track title, filename or URL from user data reaches a shell.
- **`brew` calls:** the arguments are fixed formula names (`uv`, `ffmpeg`, `mpv`, `mkvtoolnix`). No user text is passed, so `--` isn't needed.
- **Subtitle metadata:** `SoftsubExtractor.swift:42-48` and `Stage1BitmapRunner.swift:267-276` pass track indexes as `max(0, Int)`. Codec names only select a fixed enum value and are never forwarded. The `-i <path>` value is consumed positionally, so a leading `-` is harmless. Output paths are absolute (`/…`).
- **`MKVMuxer` track title and language:** these are separate argv elements with no shell (`MKVMuxer.swift:134-142`, `:184-185`). Language goes through `ISO639Language.canonical`. The in-place overwrite guard resolves symlinks (`:339-341`).
- **Session IDs and job IDs:** both are typed `UUID` (`SubCompareSessionStore.swift:145`, `StageCacheManager.swift:387`), so `../` can't occur. `purgeAllHeavyCaches` only descends into names that parse as UUIDs (`:937`).
- **Secrets:** no API key is passed via argv or the environment in the audited files. `EngineRegistry.swift:346` documents "zero API keys", and a grep confirmed there are no key literals, `print`, `NSLog` or `UserDefaults` writes of secrets in it.

---

### P2-01 — High — Unverified downloads executed or installed (`curl | sh`, static ffmpeg)

- **Location:** `DependencyCommandBuilder.swift:45-47` (URLs), `:119-132` (uv script), `:160-180` (ffmpeg script)
- **Problem:** When Homebrew is absent, the app runs `curl -LsSf https://astral.sh/uv/install.sh | sh` and installs whatever the "latest" script returns. It also downloads `ffmpeg7arm.zip` and `ffprobe7arm.zip` from `osxexperts.net`, a third-party host, over a redirect-following `curl -fL`. There is no pinned version, no SHA-256 check, no `--proto '=https' --tlsv1.2`, and no signature check. The script then runs `xattr -dr com.apple.quarantine` on the result, which removes Gatekeeper's last check. Those binaries are later executed by the app (it holds `disable-library-validation`, see P2-03) and the user's `PATH` ordering may prefer the App-Managed bin. A compromised host, CDN or TLS MITM therefore gives code execution as the user.
- **Safe Fix Plan:**
  1. Keep the same UI and fallback flow, but pin exact release URLs and expected SHA-256 digests as constants next to the URLs. For uv, download the pinned GitHub release tarball (`astral-sh/uv`) instead of piping the install script.
  2. In the script, run `shasum -a 256 -c` (or compare `shasum` output) before `cp`. Abort with a non-zero exit and a clear log line on mismatch.
  3. Add `--proto '=https' --tlsv1.2 --max-filesize <N>` to every `curl`.
  4. Do not strip quarantine on unverified blobs. After a checksum pass, `codesign --force -s -` the binary instead (this keeps it runnable on arm64).
  5. Keep Homebrew as the preferred path (already the case).

### P2-02 — High — User-overridable executable and dylib paths are trusted blindly

- **Location:** `DependencyManager.swift:43-56` (load from `UserDefaults`), `:75-94` (`setMPVCustomDylibPath`), `:172-198` (`setCustomPath`), `:378-382` (executed during probe); `DependencyCommandBuilder.swift:98-107` (custom `uv` run with `self update`)
- **Problem:** Custom tool paths (`dependency.override.*`) and `player.mpvCustomDylibPath` are stored in plain `UserDefaults` and used as-is. A custom `ffmpeg`, `ffprobe`, `uv` or `mkvmerge` is executed on every probe (`readVersionOutput`) and at job time. A custom `uv` also receives `self update`. A custom dylib is passed to `dlopen` (via `MPVDynamicLibrary.loadBestAvailable`) in-process. Any process that can write the user's defaults plist (a malicious script, a cloud-synced or MDM-pushed plist, another same-user app) gets persistent code execution at the app's next launch. The app deliberately holds `disable-library-validation`, so macOS will not refuse an unsigned or foreign-signed dylib.
- **Safe Fix Plan:** Add one `PathTrust.validate(url, kind:)` gate in `MultiLockOnSystemKit` and call it from `DependencyResolver` and the libmpv loader. Keep the "Locate…" feature unchanged for valid files.
  - Resolve symlinks, and require a regular file that is executable (or a Mach-O dylib).
  - Require it to be owned by the current user or root, and not group- or world-writable. The parent directory must also not be world-writable.
  - For dylibs, additionally run `SecStaticCodeCreateWithPath` and `SecStaticCodeCheckValidity`. Accept any validly signed code (including Homebrew's ad-hoc signature, which is checked against its path). Otherwise require a one-time explicit "Trust this library" confirmation that is stored by SHA-256.
  - On rejection, surface `mpvError` / `toolErrors` and fall back to auto-discovery.

### P2-03 — High — `disable-library-validation` plus baked-in `LC_RPATH`s

- **Location:** `tools/entitlements.plist:5-6`, `Package.swift:19-22`, `tools/make_dmg.sh:141`
- **Problem:**
  - The entitlement lets the hardened-runtime main process load any dylib, signed by anyone or not at all. It is needed only to load Homebrew's or IINA's libmpv.
  - `-rpath /Applications/IINA.app/Contents/Frameworks` and `-rpath /opt/homebrew/lib` are embedded in every build, including the shipped DMG. Both directories are writable by admin-group users. `/opt/homebrew` is user-owned on most setups. Anything that resolves `@rpath/…` (a `dlopen("@rpath/libmpv.2.dylib")` or a transitive dependency) searches them in order, so a dylib planted there is loaded into a process with the entitlement.
  - Together these make dylib planting a reliable local-persistence route, and the DMG ships with the weakest configuration.
- **Safe Fix Plan:**
  1. **Release only:** remove the two `-Xlinker -rpath` flags (keep them for debug builds through `#if DEBUG` in a build script or a `.when(configuration: .debug)` setting). The loader should `dlopen` fully qualified, validated paths. These are the Homebrew paths, the IINA path, or the validated custom path from P2-02. It should never use `@rpath/`.
  2. Keep the entitlement for now so nothing regresses. As a follow-up, move libmpv into a small separate helper process or XPC service that holds the entitlement and does the loading, so the main app can restore library validation.
  3. Replace `codesign --deep` (see P2-12) with explicit per-binary signing so the entitlement is not applied to nested code.
  4. At runtime, log a one-line warning when the loaded libmpv path is not one of the known roots.

### P2-04 — Medium — No `-protocol_whitelist` on ffmpeg inputs

- **Location:** `SoftsubExtractor.swift:42-48`, `Stage1BitmapRunner.swift:267-276`, `MKVMuxer.swift:174-187` (`ffmpeg -i <source>` and `-i <subtitle>`)
- **Problem:** ffmpeg detects the container by content, not extension, so an attacker-supplied `.mkv`, `.mp4` or subtitle file can actually be an HLS, DASH or `concat` playlist. By default ffmpeg then follows the `file:`, `http(s):`, `tcp:` and `subfile:` protocols named inside it. That gives a classic local-file-read (the content shows up in extracted output or error text) and SSRF to LAN hosts when the user imports a hostile video from the web. The same applies to `mkvmerge` only in part, because it reads Matroska natively and is not affected.
- **Safe Fix Plan:** Prepend `-protocol_whitelist file,pipe` before every `-i` (and `-nostdin` already prevents interactive prompts). This changes nothing for normal local files. Cover all three builders with an existing argument-builder unit test (add one assert for the flag, no new infrastructure). Also guard that `inputPath` has a leading `/` (or standardize it to an absolute `fileURL.path`) so a relative path such as `concat:…` or `http:…` can't be interpreted as a protocol.

### P2-05 — Medium — Output replacement deletes any existing item at `outputURL`

- **Location:** `MKVMuxer.swift:318-321` (and `:220` the guard)
- **Problem:** When something exists at `outputURL`, the code calls `fm.removeItem(at:)` with no check that it is a regular file. If the user (or a stale setting) points the output at an existing directory, the whole directory is recursively removed. The in-place guard (`isSameFilePath`, `:339-341`) compares resolved paths only, so a hardlink to the source video, or a path on a case-insensitive volume with different casing resolved elsewhere, is not recognised. Removing it is harmless for the source inode, but `moveItem` then leaves a second name for the data. The current delete-then-move also loses the previous output if the move fails (see P1-15).
- **Safe Fix Plan:**
  - Before replacing, read `resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileResourceIdentifierKey])`. Refuse (new `MKVMuxError`, such as `outputNotRegularFile`) if the existing item is a directory or not a regular file.
  - Also refuse when `fileResourceIdentifier` equals the source's, which catches hardlinks.
  - Replace `removeItem` + `moveItem` with `fm.replaceItemAt(outputURL, withItemAt: partialURL)`, which is atomic and fixes P1-15.

### P2-06 — Medium — Version probe: no timeout, drain-after-wait, runs untrusted binaries

- **Location:** `DependencyManager.swift:388-406` (`readVersionOutput`), `:335-352` (`probeAll`)
- **Problem:** `process.waitUntilExit()` is called before the pipes are read (`:398-400`). A tool that prints more than about 64 KB, or just hangs, blocks the probe forever. `probeAll` runs in a detached task but `isProbing` stays `true`, so the UI never finishes the initial probe and `hasCompletedInitialProbe` never flips. Every probe also runs each custom-path binary (P2-02) with the app's full environment and no resource limit. It is the same deadlock class as P1-03 and P1-07, in a file that wasn't covered.
- **Safe Fix Plan:** Read both pipes concurrently (readability handlers or two tasks). Cap output at 64 KB. Add a 5 s watchdog that calls `terminate()` and then `kill()` after 1 s. Pass a minimal environment (`PATH`, `HOME`, `LANG`) instead of inheriting everything. Return `nil` on timeout so the probe reports the tool as "unusable".

### P2-07 — Medium — Font attachments follow symlinks and trust the extension

- **Location:** `MKVMuxer.swift:224` (`fileExists`), `:349-362` (`deduplicatedFontPaths`), `:144-148`, `:189-194`
- **Problem:** Only the extension (`ttf`/`otf`/`ttc`) is checked, and `fileExists` follows symlinks. A subtitle package (zip) that ships `font.ttf -> ~/.ssh/id_rsa` (or any file the user can read) has that file embedded into the output MKV, which users routinely share. There is no size cap either, so a huge file inflates the output. Font paths themselves are not injectable (`--attach-file <value>` and `-attach <value>` consume the next argv slot).
- **Safe Fix Plan:** In `deduplicatedFontPaths` (or just before the `validFonts` filter), resolve symlinks and require `isRegularFile`. Cap the size at about 50 MB. Check the magic bytes: `00 01 00 00`, `OTTO`, `ttcf` or `true`. Skip (and log) anything that fails. Behaviour for real fonts doesn't change. Also require absolute paths so a relative `-x.ttf`-style value can't reach the positional `mkvmerge` slots.

### P2-08 — Low — Worker-supplied crop paths are not contained

- **Location:** `Stage1BitmapRunner.swift:195-196` (`item.cropPath` read directly), `:207` (`item.cropFilename` persisted into the manifest cache)
- **Problem:** The Python worker parses attacker-influenced PGS/VobSub data. If a worker bug (or modified worker bundle) emits `cropPath: "/…/elsewhere.png"` or `cropFilename: "../../x"`, the Swift side reads that path with ImageIO. The filename is stored in `CachedStage1Cue` and later joined with the crops directory by consumers (outside this audit's file list). A `../` there would escape `jobs/<id>/stage1/crops`.
- **Safe Fix Plan:** After decoding the worker result, standardise `cropPath` and require that it has the prefix `cropsDir.standardizedFileURL.path + "/"`. Require `cropFilename == (cropFilename as NSString).lastPathComponent` (no `/`, no `..`). Drop or fail any cue that violates this. Ideally, rebuild the crop URL from the validated filename and ignore `cropPath`. Pass 3 should check where `cropFilename` is consumed.

### P2-09 — Low — Session store: unbounded reads and unvalidated restored paths

- **Location:** `SubCompareSessionStore.swift:176` (`load`), `:195-216` (`listSummaries`), `:86` (`attachedVideoPath` decode), `:167` (write)
- **Problem:**
  - `load` and `listSummaries` use `Data(contentsOf:)` with no size limit. `listSummaries` fully decodes every session (rows, cues and tracks) just to build a menu, so a large or crafted session folder spikes memory.
  - `attachedVideoPath` is restored from JSON as-is and later handed to mpv and ffmpeg. A tampered session can point at any readable file or, without P2-04, a protocol URL.
  - Files are written with default permissions (0644) and contain subtitle text and file paths.
- **Safe Fix Plan:** Reject files over about 64 MB before reading (use `resourceValues(.fileSizeKey)`). Decode a small `SessionHeader` struct (id, title, updatedAt, counts) for the menu instead of the full session. On load, drop `attachedVideoPath` unless it is an absolute path to an existing regular file. Set `posixPermissions = 0o600` on write (a no-op for existing features). Session IDs themselves are UUID-safe.

### P2-10 — Low — Cache purge trusts `jobs/<uuid>` not to be a symlink

- **Location:** `StageCacheManager.swift:908-924` (`purgeHeavyCache`), `:928-942` (`purgeAllHeavyCaches`), `:832-834` (`clearJobCache`)
- **Problem:** Targets are fixed relative names under `jobs/<UUID>`, so traversal through names isn't possible, and `removeItem` on a leaf symlink only removes the link. But if `jobs/<uuid>` itself (or `stage1`, `stage2`) is a symlink, the purge removes the fixed children inside the link's target (`stage1/crops`, `stage2/sheets`, `audio.wav`). `clearJobCache` removes only the link. The risk needs write access to the cache folder, so it is low. It does matter if the cache root is ever moved to a shared location.
- **Safe Fix Plan:** In `purgeAllHeavyCaches`, skip entries where `resourceValues(.isSymbolicLinkKey)` is true. In `purgeHeavyCache`, resolve each target with `resolvingSymlinksInPath()` and require it to start with `jobsDirectory.resolvingSymlinksInPath().path + "/"` before deleting. `directorySizeBytes` already doesn't follow symlinks, so no change is needed there.

### P2-11 — Low — Keychain hardening (no leaks found)

- **Location:** `KeychainStore.swift:95-111`
- **Problem:** `kSecAttrAccessibleAfterFirstUnlock` allows items to move to a new Mac through an encrypted backup or migration. The legacy file-based login keychain is used (no `kSecUseDataProtectionKeychain`). The update path (`:101-107`) doesn't change the accessibility attribute of items created by older builds. Ad-hoc signed builds change code identity on every rebuild, which causes repeated keychain prompts or access loss (UX, and a pressure toward keeping secrets elsewhere). I confirmed that no secret is logged or passed on a command line in the audited files.
- **Safe Fix Plan:** For new items use `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and `kSecUseDataProtectionKeychain: true`. On read, if the item was found only in the legacy keychain, re-save it into the new class and delete the old one (one-time migration, no change to the user's keys). Keep `InMemorySecretStore` for tests.

### P2-12 — Low — Packaging and logging hygiene

- **Location:** `tools/make_dmg.sh:141,146,174-210`; `DependencyManager.swift:310-332` (`runExternalCommand`), `:143`, `:251`, `:288` (command echo)
- **Problem:**
  - `codesign --force --deep --entitlements …` signs every nested helper with `disable-library-validation`. `--deep` is also deprecated for signing.
  - The ad-hoc branch (`:146`) produces an unhardened, un-notarised app with no entitlements, so the DMG's authenticity rests only on the adjacent `.sha256` file. That file shares the DMG's origin and so adds no authenticity.
  - Notary credentials come from env vars. The key id and issuer appear in `ps` while `xcrun notarytool` runs (they are not secrets), and the base64 key is written to a mode-600 temp file that is cleaned by the `EXIT` trap. This is acceptable.
  - `runExternalCommand` appends the full argv to the user-visible `commandLog`. No current caller in the audited files passes a secret, but it is a footgun for future cloud-engine commands.
- **Safe Fix Plan:**
  1. Sign nested binaries and dylibs individually (inside-out), then sign the app once with the entitlements, and drop `--deep`.
  2. In the release docs and script output, state clearly that ad-hoc DMGs are unverified. Optionally refuse `--release` without `DEVELOPER_ID_APP`.
  3. Add a small redaction helper in `appendLog` for argv elements that follow flags matching `key|token|secret|authorization` (case-insensitive), and require future cloud features to pass secrets by stdin or environment, never argv.

---

### Out of scope for Pass 2 (suggested for Pass 3)

The audited files contain no HTTP clients. These items from the brief could therefore not be verified and need the network-layer files:

- OpenAI / custom base-URL handling (plain `http://`, redirects to other hosts, SSRF to loopback or LAN).
- Unbounded response-body reads for LAN/remote server profiles.
- Where `Authorization` headers are built, and whether they are ever logged.
- `MPVLibraryLoader.swift` (the `dlopen` path candidates), which is where P2-02 and P2-03 are enforced.
- Consumers of `cropFilename` (P2-08).

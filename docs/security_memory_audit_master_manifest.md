# Security, Memory & Performance Audit — Master Fix Manifest

**Synthesized from:** Passes 1–11C (`SECURITY_MEMORY_AUDIT.md` + `P3` through `P11C`, 13 read-only passes).  
**Purpose:** Single source of truth for **Milestone 10** (security, crashes, deadlocks, unified memory, data integrity, packaging) and **Milestone 11** (`S-046` Concurrency/SwiftData + `S-047` SwiftUI redraw & main-thread I/O).

---

## 1. Executive Summary & 100% ID Coverage

| Pass | Scope | Raw IDs | Count |
| :--- | :--- | :--- | :---: |
| **P1** | Swift Memory, C-ABI (`libmpv`), Subprocess | `P1-01`–`P1-15` | 15 |
| **P2** | Swift Security, Injection, Secrets, Packaging | `P2-01`–`P2-12` | 12 |
| **P3** | Python Worker Parsers, Security & Memory | `P3-01`–`P3-17` | 17 |
| **P4** | Swift HTTP, Secrets, Dylib & Crop-Path | `P4-01`–`P4-11` | 11 |
| **P5** | Python `memory.py`, `rate_limit.py`, Stage 2/2.5/3.5 | `P5-01`–`P5-13` | 13 |
| **P6** | SwiftData Migrations & Uncompiled Export/Parser | `P6-01`–`P6-15` | 15 |
| **P7** | Worker IPC, `contact_sheet.py`, Stage 1.5/3.5 Glue | `P7-01`–`P7-13` | 13 |
| **P8** | WorkerProtocol, `SubCompareEngine`, `TimingRecommendationEngine` | `P8-01`–`P8-10` | 10 |
| **P9** | `WorkerSyncService`, `AppModel+*`, Scene-Cut Runner | `P9-01`–`P9-13` | 13 |
| **P10** | `prompts.py`, `telemetry.py`, `pyproject.toml`, `build.sh`, `Info.plist.in` | `P10-01`–`P10-14` | 14 |
| **P11** | Heavy SwiftUI Views (`SubCompare`, `Export`, `Settings`, `Flagged`) | `P11-01`–`P11-23` | 23 |
| **P11B** | `ContentView`, `STTCompare`, `BitmapSubs`, `BatchQueuePanel` | `P11B-01`–`P11B-16` | 16 |
| **P11C** | `CaptureQueueView`, `FindReplaceBarView`, `AppModel+Review` | `P11C-01`–`P11C-08` | 8 |
| **Total** | **13 Audit Passes** | **170 raw findings → 100% accounted** | **170** |

* **Deduplicated Distribution:** **1 Critical**, **24 High**, **58 Medium**, **31 Low** unique actionable items (plus **7 pre-identified Static Compile / UI-Rule issues**).
* **SwiftData Lightweight Migration Verdict:** **Clean** (`P6`). All newly added `@Model` properties (`S-039`, `S-043`, `S-044`) use primitive defaults or raw `String` backing (only harden non-literal default in `P6-13`).

---

## 2. Non-Negotiable Feature-Preserving Guardrails (Pin at Top)

1. **IINA & Homebrew `libmpv`:** **KEEP** `com.apple.security.cs.disable-library-validation` and valid IINA (`/Applications/IINA.app/Contents/Frameworks`) / Homebrew (`/opt/homebrew/lib`, `/opt/homebrew/opt/mpv/lib`) loading. Mitigate dylib planting via `realpath` + ownership (`root`/current user) + no world-writable (`S_IWOTH`) + arm64 Mach-O header checks before `dlopen` (never block admin-group-writable `/opt/homebrew`).
2. **MOSS 2nd-Pass Diarization (`S-037`/`S-038`):** Automatically allowlist built-in `jaykwok/MOSS-Transcribe-Diarize-JA-Anime` and `jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf` for `trust_remote_code=True`; block arbitrary user-entered repo IDs unless an explicit off-by-default Advanced opt-in toggle is enabled.
3. **Local & LAN Servers (`127.0.0.1` / `192.168.x.x` / `*.local`):** Add `NSLocalNetworkUsageDescription` + `NSAppTransportSecurity -> NSAllowsLocalNetworking = true` (NEVER `NSAllowsArbitraryLoads`) in `Info.plist.in`. Allow plain `http://` **only** for loopback, RFC1918 (`10/8`, `172.16/12`, `192.168/16`), CGNAT/ULA, and `*.local`. Scrub inherited `*_API_KEY` env vars in `WorkerProcessClient` and bind secrets strictly per endpoint role so cloud keys never reach custom `baseURL`s and LAN Server A's token never reaches LAN Server B.
4. **4K UHD Blu-ray & VobSub Caps:** Cap PGS canvas/ODS dimensions at `4096×2160` (4K UHD safe) and Matroska `S_VOBSUB` zlib decompression at `65536` bytes per SPU (`unconsumed_tail` check) with a 256 MB total block budget.
5. **FFmpeg & `MKVMuxer`:** Place `-nostdin -protocol_whitelist file` (or `file,pipe` where `pipe:1` is used) immediately **before `-i`** on local FFmpeg/FFprobe calls. Fix `-disposition:s:s:N` → `-disposition:s:N` in `MKVMuxer.swift:186`.
6. **MLX 32 GB Unified Memory:** Clear `mlx_whisper.transcribe.ModelHolder` (`model = None; model_path = None`), call `mx.set_cache_limit(...)` + `mx.clear_cache()` (falling back to `mx.metal` on older MLX), and load MOSS / `mlx_lm` **once per stage** (never per chunk/batch).

---

## 3. Pre-Build Static Compile & Global UI-Rule Fixes (Fix First in Milestone 10)

* **`SubtitleQCLinter.swift:169, :176` (`P6 Bonus`):** Ambiguous overloads `lint(cues:assStyle:)` and `lint(cues:globalTimingOffsetMs:)` both have defaulted second parameters. Remove the default on one overload.
* **`BitmapSubsView.swift:790-791, :817-818, :884` (`P11B UI Rule`):** Replace 4 raw SwiftUI color literals (`Color(white: 0.08)`, `Color(white: 0.12)`, `.white`, `.black`, `Color.white.opacity(0.10)`) with `DesignKit` tokens (`Surface.videoCanvas`-derived checker, on-canvas text, overlay shadow, crosshair guide).
* **`STTCompareView.swift:526` & `SubCompareView.swift:940` (`P11/P11B Bonus`):** Annotate `NSEvent.addLocalMonitorForEvents` closures with `MainActor.assumeIsolated` for Swift 6 strict concurrency.
* **`WorkerSyncService.swift:101, :154-164, :207, :226-241` (`P9 Bonus`):** Confirm `public init` on `WorkerManifest`/`WorkerSyncPlan`, `WorkerExtra: Comparable`, and `@MainActor` `await` on `DependencyManager` calls.
* **`RemoteServersSettingsSection.swift:357` (`P11 Bonus`):** Confirm `@discardableResult` on `addRemoteServer(name:baseURL:kind:bearerToken:undoManager:)`.
* **`ExportSheetView.swift:382` & `STTCompareView.swift:204-302` (`P11/P11B Bonus`):** Extract complex nested string interpolation in `ExportSheetView:382` to a `let` string; verify `STTCompareCard.init` parameter order for `speakerLabel:` / `reconciliationTooltip:` and non-optional `String` types.
* **`SubtitleExporter.swift:186, :236`, `ChapterHelper.swift:74`, `FFprobeParser.swift:223`, `SubtitleQCLinter.swift:488` (`P6 Bonus`):** Use `%ld` (or `Int64`) instead of `%d` for 64-bit `Int` format arguments on `arm64`.

---

## 4. Milestone 10 Must-Fix Checklist (Security, Crashes, Deadlocks, Memory & Data Integrity)

### A. Swift Kit (`Sources/MultiLockOnSystemKit/`)

* **`MPVLibraryLoader.swift`**
  * **`[P2-02, P2-03, P4-07, P4-08, P1-14]` (High):** Add `MPVLibraryPathValidator.validate(_:)` before `dlopen`: require absolute path, resolve with `realpath()` and pass the *canonical* path to `dlopen`, require regular file owned by `root` or current user with no `S_IWOTH` on file or parent dirs, verify `libmpv*.dylib` name + arm64 Mach-O magic (`0xFEEDFACF`/fat). Call `dlclose(handle)` on throwing `init`, cache `runtimeVersion` per canonical path, and keep IINA/Homebrew roots working. **Test:** Reject relative/world-writable/non-Mach-O paths; accept valid Homebrew/IINA paths.
* **`MKVMuxer.swift`**
  * **`[P1-03, P1-08]` (High):** Drain `stdout` and `stderr` pipes concurrently (using `DispatchGroup`/handlers) before `waitUntilExit()`. Add `isCancelled` lock-guarded `launch(_:)` (or reuse `ActiveProcessBox`) so early cancellation kills child processes cleanly; remove dead `Task.checkCancellation()` in `Task.detached`.
  * **`[P1-15, P2-05]` (Medium):** Before replacing `outputURL`, check `isRegularFileKey` (refuse directories) and `fileResourceIdentifierKey` (catch hardlinks to source), then use atomic `FileManager.replaceItemAt`.
  * **`[P2-04, P1 Bonus]` (Medium):** Fix `-disposition:s:s:\(subIndex)` → `"-disposition:s:\(subIndex)"` (`:186`). Prepend `-nostdin`, `-protocol_whitelist`, `file` before `-i`.
  * **`[P2-07]` (Medium):** Resolve font attachment symlinks, require regular file ≤ 50 MB, absolute path, and font magic bytes (`00 01 00 00`, `OTTO`, `ttcf`, `true`). **Test:** Reject symlinked `.ttf`, directory output, verify `-disposition:s:0`, `-protocol_whitelist`, and >64 KB stderr drain.
* **`AudioWaveformExtractor.swift`**
  * **`[P1-07, P1-08, P1 Bonus]` (Medium):** Drain `stdout`/`stderr` concurrently (or route stderr to `/dev/null`), use cancellation-safe `launch(_:)`, prepend `-nostdin -protocol_whitelist file,pipe` before `-i`, and fail on non-zero exit with truncated stdout.
* **`WorkerProcessClient.swift`**
  * **`[P7-01, P8-01]` (High):** Scrub inherited ambient `*_API_KEY`, `*_TOKEN`, `*_SECRET`, `DYLD_*`, `PYTHONPATH`, `PYTHONSTARTUP` before applying `environmentOverrides` (or build from an explicit allowlist). **Test:** Ambient `OPENAI_API_KEY` absent from Gemini/LAN launch.
  * **`[P7-05, P7-06, P7-07, P8-08, P8-09]` (Medium):** Cap `lineBuffer` at 8 MB (single `removeSubrange` per chunk), wrap `decodeEventLine` in `do/catch` (skip/log bad lines unless no terminal event arrives), ignore `SIGPIPE`, ring-buffer last 32 KB of stderr with secret redaction, `guard proc.isRunning` in `terminateTreeAndClear`, wrap read loop in `withTaskCancellationHandler`, and throttle `descendantPIDs` to ≤ 1 Hz.
* **`RemoteServerProfile.swift`**
  * **`[P4-04, P4-11]` (Medium):** Add `RemoteServerDiscovery.validatedBaseURL(_:allowPlainHTTPForSecrets:)`: require `http`/`https`, non-empty host, no userinfo/query/fragment; reject `169.254.0.0/16` & `fe80::/10`; allow `http://` only for loopback/RFC1918/CGNAT/ULA/`*.local`. Redact userinfo in `invalidURL`.
* **`FFprobeParser.swift`**
  * **`[P6-01, P6-02]` (High):** Replace `Dictionary(uniqueKeysWithValues:)` on lowercased tags (`:439, :470, :501`) with `uniquingKeysWith: { first, _ in first }`. Add `finiteSeconds(_:)` (`isFinite && 0 <= v <= 86_400 * 7`) for chapters, duration, fps, and `formattedDuration`. **Test:** Case-colliding MKV tags + `inf`/`nan` chapter timestamps.
* **`ChapterHelper.swift` & `MasterConsistencyAndASSMerge.swift`**
  * **`[P6-03]` (High):** Guard `!secParts.isEmpty` in `parseASSTimestampMs` (`0:00:.` crash), clamp hours `0...99`, minutes/sec `< 60`, use overflow-safe arithmetic / ±100 h clamps, clamp `fpsScaleFactor` (`0.5...2.0`), and share one parser.
  * **`[P6-04]` (High):** In `ChapterHelper.swift:221`, reject symlinks/FIFOs/directories via `lstat`/`isRegularFileKey`, cap template size at 2 MiB, decode strict UTF-8 / BOM UTF-16 only, and cap events at 20k.
  * **`[P6-07, P6-08, P6-09, P6-10, P6-14]` (Medium):** Rebuild template `Style:` lines in master column order (renaming colliding styles) and use `maxSplit = keys.count - 1`; fix `replaceWholeWord` negative lookahead so `Tanaka-san` never becomes `Tanaka-san-san`; precompile glossary regexes once per entry outside the line loop; use half-open `Range<Int>` for OP/ED skip intervals and tighten bare `op`/`ed`/`intro` regexes; make `MasterConsistencyIssue.id` unique per occurrence.
* **`SubtitleExporter.swift` & `SubtitleQCLinter.swift` & `ShowPresetFingerprint.swift`**
  * **`[P6-05, P6-06, P6-12, P6-15]` (Medium):** Mix `skipOPEDChaptersInOCR` into `presetHash`; strip blank lines & Unicode line separators (`U+2028/2029/0085`) in SRT/ASS export; escape `{`/`}` in user-supplied ASS text and strip C0 controls from header/actor fields; cap regex input at 2000 UTF-16 units in `SubtitleQCLinter`.
* **`SubCompareEngine.swift` & `TimingRecommendationEngine.swift`**
  * **`[P8-02]` (High):** Replace `Dictionary(uniqueKeysWithValues:)` at `TimingRecommendationEngine.swift:656` and `SubCompareEngine.swift:957` with `uniquingKeysWith: { first, _ in first }`, and deduplicate `scoreOrder` at `:443`.
  * **`[P8-03]` (High):** Clamp `parseTimestampMs` (`hours <= 99`, `<= 100 h`), `adjustedTimestamp`, and decoded offsets so huge timestamps never overflow-trap.
  * **`[P8-04, P8-05, P8-06, P8-07, P8-10]` (Medium):** Cap subtitle file reads at 16 MB regular files; cap cues (20k), text (2000 chars), and DP table (`<= 25M` cells or banded storage) + bound `{...}`/`<...>` regexes; guard `pts_time` `< 1e7` with bounded regex; add `-nostdin -protocol_whitelist file` to `SceneCutDetector.ffmpegArguments`; validate cached scene cuts and include `threshold` in cache key.
* **`Stage2EscalationHelper.swift`**
  * **`[P6-11]` (Low):** Deduplicate candidate IDs before sorting, quantize scores to `Int((s * 1000).rounded())` for strict weak ordering, and treat `NaN` scores as `0`.
* **`DependencyCommandBuilder.swift`, `SoftsubExtractor.swift`, `StyleSampleStorage.swift`, `GeminiModelCatalog.swift`, `SubCompareSessionStore.swift`, `StageCacheManager.swift`**
  * **`[P2-01]` (High):** Pin `uv` GitHub release tarball + static `ffmpeg` URLs with SHA-256 checksum verification (`--proto '=https' --tlsv1.2 --max-filesize`), prefer Homebrew, and `codesign -s -` after checksum pass instead of stripping quarantine blindly.
  * **`[P2-04]` (Medium):** Add `-nostdin -protocol_whitelist file` before `-i` in `SoftsubExtractor.swift`.
  * **`[P7-09]` (Medium):** Reject symlinks via `lstat`, require `.png` + containment + 20 MB / 40 Mpx cap in `StyleSampleStorage.swift`.
  * **`[P7-11]` (Low):** Add ephemeral session (`timeoutIntervalForResource = 15`), redirect-cancelling delegate, 2 MB cap, `pageSize=1000` pagination, and slug charset validation in `GeminiModelCatalog.swift`.
  * **`[P2-09, P2-10]` (Low):** Cap session file reads at 64 MB, validate restored `attachedVideoPath`, set `0o600` perms; skip symlinked `jobs/<uuid>` in `StageCacheManager.purgeAllHeavyCaches`.

---

### B. Swift App & UI (`Sources/MultiLockOnSystem/`)

* **`MPVPlayerController.swift` & `MPVPlayerView.swift`**
  * **`[P1-01]` (Critical):** Serialize `mpv_terminate_destroy` onto `eventQueue.sync` inside `teardownAll` after clearing the wakeup callback.
  * **`[P1-02]` (High):** Retain `CGLContextObj` in `MPVCAOpenGLLayer`, lock & `CGLSetCurrentContext` around `mpv_render_context_free` in every detach/teardown path.
  * **`[P1-04, P1-05, P1-06, P1-13]` (Medium):** Keep controller `weak` in event drain so `deinit` runs on `@MainActor`; add `renderGeneration` so `reloadEngine` reattaches the canvas; remove `MPV_RENDER_PARAM_ADVANCED_CONTROL=1`; persist `liveSubTempURL` across `reloadEngine`.
* **`Stage2Runner.swift`, `AppModel+Stage2AndQA.swift`, `Stage15Runner.swift`, `Stage35Runner.swift`, `LinePolishRunner.swift`, `Stage1BitmapRunner.swift`**
  * **`[P2-08, P4-01]` (High):** Add `CropPathResolver.resolve(cropsDir:filename:)` (no `/`/`..`, `.png`/`.jpg`, `resolvingSymlinksInPath()` prefix, regular file ≤ 25 MB) and apply in `Stage1BitmapRunner`, `Stage2Runner`, `syncUpdatedRecrops`, and `AppModel+Review.cueCropImage` (`P11C-02`).
  * **`[P4-02, P7-08]` (High):** Replace `Dictionary(uniqueKeysWithValues:)` at `AppModel+Stage2AndQA.swift:667` and `Stage2Runner.swift:560, :646-648` with `uniquingKeysWith:`; validate/dedupe Stage 3.5 `cueID`s and Stage 1.5 `UUID`s.
  * **`[P4-03, P4-04, P4-05, P4-06, P4-10, P7-01, P7-10]` (High):** Build scoped `WorkerLaunchConfiguration` per call with role-specific key vars (`PRIMARY`/`ESCALATION`/`FALLBACK` — never share one `REMOTE_LAN_API_KEY` across two LAN servers or mix cloud/LAN keys); validate all `baseURL`s; fix `LinePolishRunner` (own baseURL, `inferenceBaseURL`, no silent Gemini fallback, no `remoteServers.first`, treat `""` as `nil`); add explicit `geminiFallbackRemoteServerID` instead of `.first`.
  * **`[P2-04, P7-13]` (Medium/Low):** Add `-nostdin -protocol_whitelist file` in `Stage1BitmapRunner`; pass explicit `asrFamily` in `WorkerStage15STTPayload` and run `localPlatformBlockReason` before audio extraction.
* **`EngineManager.swift` & `DependencyManager.swift`**
  * **`[P4-09]` (Medium):** Use ephemeral `BoundedHTTP` (`timeoutIntervalForResource = 15`, redirect delegate dropping `Authorization` & blocking cross-host redirects, 1–2 MB body cap, max 500 models / 200-char IDs).
  * **`[P2-06]` (Medium):** Drain `readVersionOutput` pipes concurrently with 64 KB cap, 5 s timeout, and minimal env.
* **`AppModel+SubCompare.swift`, `AppModel+Stage1Extraction.swift`, `AppModel+Presets.swift`, `WorkerSyncService.swift`, `AppModel+Review.swift`**
  * **`[P9-01, P9-02, P9-03, P9-04, P9-06, P9-09]` (High):** Add `subCompareUndoEpoch` guard on snapshot undo closures; track & cancel all Sub Compare background tasks/process boxes on session switch (`cancelSubCompareBackgroundWork()`); cache scene cuts only on `terminationStatus == 0` with cancellation + 10 min watchdog; clear stale `subCompareSceneCutMs`/`Chapters` on new video attach; replace `Dictionary(uniqueKeysWithValues:)` at `:313` with `uniquingKeysWith:`; serialize Stage 2.5 enrichment & polish tasks.
  * **`[P9-05, P9-07, P9-10]` (Medium):** Add `extractionRunToken` in `AppModel+Stage1Extraction` so Stop→Start never clobbers the new run; guard `WorkerSyncService` against re-entrant `uv sync`/reset; preserve `honorificsPolicy` & OP/ED fields in `deletePreset` undo and `duplicatePreset`.
  * **`[P11C-01, P11C-02]` (High):** Wrap `loadFullFrame` ffmpeg call in `withTaskCancellationHandler` + generation guard; sanitize `cropFilename` in `cueCropImage` (path traversal).
* **`Stage1Runner.swift`, `FrameScrubberService.swift`, `DataModels.swift`, `ExportSheetView.swift`, `STTCompareView.swift`**
  * **`[P1-09, P1-10]` (Medium):** Move `ActiveProcessBox.terminateSafely` 150 ms SIGKILL wait off `@MainActor`; budget Stage 1 bracket-probe concurrency by crop size (256 MB cap or 16-frame cap).
  * **`[P11-08]` (Medium):** Disable/confirm Export sheet dismissal while `isMuxing`, catch `CancellationError`, and clear `isMuxing` only on task completion.
  * **`[P11B-01, P11C-07]` (High):** In `STTCompareView.swift:45-49`, return empty array when `selectedJobUID` is set and has no cues (never fall back to all episodes); verify `replaceAllInJob` filters strictly by `jobUID` and escapes regex metacharacters.
  * **`[P6-13]` (Low):** Use literal `"flag_mismatches"` default on `ShowPreset.honorificsPolicyRaw`.

---

### C. Python Worker & Packaging (`worker/`, `build.sh`, `Info.plist.in`, `tools/`)

* **`worker/src/multi_lock_on_system_worker/memory.py`**
  * **`[P5-01]` (High):** Clear `mlx_whisper.transcribe.ModelHolder` (`model = None; model_path = None`) under `sys.modules` guard, call `mx.set_cache_limit(2 * 1024**3)` + `mx.clear_cache()` (with `mx.metal` fallback), wrap each cleanup step in `try/except`, and fix `released_any`.
* **`worker/src/multi_lock_on_system_worker/pgs_bitmap.py` & `dvd_bitmap.py`**
  * **`[P3-01, P3-02, P3-04, P3-05, P3-06, P3-07, P3-08]` (High):** Cap PGS ODS/canvas at `4096×2160` and stream PNGs per cue; cap Matroska `S_VOBSUB` `zlib.decompressobj().decompress(data, 65537)` with `unconsumed_tail` check + 256 MB total budget; use `bytearray` + streaming PNG writes for DVD SPUs; `mmap` MKV/VOBs and fail if no `S_VOBSUB` track (never fall back to video track 1); cap `_read_uint_be` at 8 bytes; bound `.idx` slice length (`262144`) and entry count (`200k`).
* **`worker/src/multi_lock_on_system_worker/stage15_stt.py`, `stt_reconcile.py`, `line_polish.py`**
  * **`[P3-03]` (High):** Allowlist `{QWEN3_ASR_ANIME_REPO, MOSS_DIARIZE_REPO}` for `trust_remote_code=True`; reject arbitrary repos unless `allowCustomRemoteCode` opt-in is set.
  * **`[P3-09, P3-10, P3-11, P3-12, P3-13, P3-14, P3-15, P3-17]` (Medium/Low):** Enforce `validate_base_url()` + vendor-only cloud keys; clamp `silencePaddingSeconds` (`0..2`), `chunkDurationSeconds` (`10..600`), and WAV size (`<= 2 GB`); load MOSS **once** outside the chunk loop with `del` in `try/finally` + `low_cpu_mem_usage=True`; eliminate ReDoS fence/MOSS regexes; guard `math.isfinite` on JSON numbers; expand `line_polish.py` NFKC/Latin-only validator; honor explicit `asrFamily` + replace `assert` with `Stage15ProviderError`; add `timeout` to `whisper-cli` and require `outputDir` / `mkdtemp`.
* **`worker/src/multi_lock_on_system_worker/stage2_ocr.py`, `stage25_enrich.py`, `stage35_qa.py`, `contact_sheet.py`, `rate_limit.py`, `protocol.py`, `main.py`, `telemetry.py`**
  * **`[P5-03, P5-04]` (High):** Add `resolve_api_key(engine, base_url)` enforcing `https` + vendor host for cloud keys and per-role/host-bound LAN tokens; never inherit `base_url` across engines on fallback.
  * **`[P7-02, P7-03, P7-04, P5-06]` (High):** Set `Image.MAX_IMAGE_PIXELS = 40_000_000`, enforce `safe_image_path(p, allowed_roots)` (resolved, no symlinks, `formats=("PNG", "JPEG")`, ≤ 25–32 MB, max edge 4096 px, sheet height ≤ 16384 px), drop unused `gray_max`/`sha`, and catch bad images per crop instead of aborting the stage.
  * **`[P5-02, P5-05, P5-07, P5-08, P5-09, P5-10]` (Medium):** Load `mlx_lm` once per stage with `del` in `try/finally`; require non-empty SHA-256 checkpoint fingerprints + validate loaded JSON shapes; move `_parse_*` *outside* `execute_with_rate_limit_guard` and exclude `JSONDecodeError`/`ValueError` from 429 retry; clamp `Retry-After` (`math.isfinite`, ≤ 86400) and set `allow_nan=False` in `emit_event`; require explicit `id` in Stage 2.5 (no positional fallback, reject duplicates, don't checkpoint incomplete batches); check `math.isfinite` on Stage 2 `confidence`.
  * **`[P3-16, P5-12, P5-13, P10-14]` (Low):** Call `release_accelerator_memory("internal_error")` in `main.py` top-level `except` + redact/truncate error strings; use `NamedTemporaryFile` + `os.replace` for checkpoints; use safe `_to_int` in `telemetry.py`.
* **`build.sh`, `Info.plist.in`, `tools/selftest.sh`, `worker/pyproject.toml`**
  * **`[P10-01, P10-02, P10-03, P10-04, P10-05, P10-10]` (Medium):** Use `mktemp -d` + `codesign --verify` in `selftest.sh`; stop swallowing `codesign` errors with `|| true` and audit `LC_RPATH` in `build.sh` (keeping IINA/Homebrew); switch worker `rsync` to an allowlist (`pyproject.toml`, `uv.lock`, `src/**/*.py`, `--no-links`) and fail if `.env`/`*.pem` present; add `NSLocalNetworkUsageDescription` + `NSAppTransportSecurity -> NSAllowsLocalNetworking = true` to `Info.plist.in`.
  * **`[P10-06, P10-07]` (Medium):** Add upper version caps (`requires-python = ">=3.11,<3.14"`, compatible major bounds matching `uv.lock`) and verify/pin `haas-mlx` against `uv.lock`.

---

## 5. Milestone 11 Must-Fix Checklist (SwiftUI Redraws, Main-Thread I/O & Concurrency Hygiene)

*(Route directly into **`S-046`** `swift-concurrency-pro` / `swiftdata-pro` and **`S-047`** `swiftui-expert-skill`.)*

* **Shared `AppModel` / `ExportSheetView` (`[P11-01, P11-04, P11C-04]` — High):** Cache `hasExportableJob` and `ExportContext` (predicate `fetchLimit: 1` queries); stop calling `activeExportJob()` / full-table `fetchCues()` from `SubCompareView` and `ExportSheetView` `body` on every keystroke/tick.
* **`SubCompareView.swift` (`P11-02` High, `P11-09, P11-22` Med/Low):** Isolate `AudioWaveformStripView` playhead reads into a leaf `WaveformStripHost` view; scope `NSEvent` key monitor to host window + non-text-field responder + live `UndoManagerBox`; coalesce triple waveform `.onChange` loads into one `.task(id:)`.
* **`DependenciesSettings.swift` (`P11-03` High, `P11-05, P11-15, P11-18` Med):** Move `totalJobsCacheSizeBytes()` walk out of `body` into `.task(id: cacheRevision)`; move delete/purge/verify off `@MainActor`; move `.sheet`/`.confirmationDialog` off `Section`; cap `commandLog` (1000 lines) and render lazily.
* **`ExportSheetView.swift` (`P11-06, P11-07` Med):** Run `performExport` & template reads off `@MainActor`; debounce `SubtitleQCLinter` via `.task(id: globalTimingOffsetMs)` with 200 ms sleep.
* **`FlaggedReviewView.swift` (`P11-10, P11-11, P11-12, P11-13, P11-14` Med):** Scope `@Query` by `jobUID`, hoist `selectedUID`/filter counts once per body; load crop images via `.task(id:)` + `NSCache` (`P11C-02` caching); route secondary-speaker edits through coalesced undoable save (`P11C-03`); cancel full-frame preview task on dismiss; add `.focusable()` + accessible `Button` rows.
* **`STTCompareView.swift`, `BitmapSubsView.swift`, `BatchQueuePanel.swift`, `CaptureQueueView.swift`, `ContentView.swift`:**
  * **`[P11B-02, P11B-03, P11B-04, P11B-05, P11B-06]`:** Scope `STTCompareView` `@Query` by `jobUID` + debounce search; scope key monitor to key window/editor; cancel frame-load task + `UUID?` sheet item; debounce per-keystroke SwiftData saves (`P11C-03`); async `CueCropImageView`.
  * **`[P11B-07, P11B-08, P11B-09, P11B-10, P11B-11]`:** Async off-main PNG decode in `BitmapImageCanvas` + `LazyHStack` cue strip; isolate `BatchLiveProgressCard` & `ExtractionProgressCard` (`P11C-05`) into leaf views; add section-level `.confirmationDialog` for destructive queue actions; guard `ContentView` `.task` with `didRunLaunchTasks`.
  * **`[P11C-06]`:** Move drop/import `FileManager` & `BatchFolderScanner` I/O off `@MainActor` into `Task.detached` / `TaskGroup`.
* **`EnginesSettings.swift`, `RemoteServersSettingsSection.swift`, `PresetsGlossaryView.swift`, `AudioWaveformStripView.swift`:**
  * **`[P11-15, P11-16, P11-17, P11-19, P11-20, P11-21, P11-23]`:** Move `.sheet` off `Section`; cache Keychain `hasAPIKey`/`hasRemoteServerToken` flags in `@Observable` store; reset `AudioWaveformStripView` drag state via `@GestureState` / `onDisappear`; hoist `PresetsGlossaryView` selection & async `fileExists`; repair stale LAN server picker ID; split `GlossaryEntryRow` `@FocusState` enum; set busy flags synchronously before spawning `Task`.
* **Concurrency & Undo Hygiene (`[P1-11, P1-12, P9-08, P9-12, P9-13]`):** Cancel/tag stale scrub requests; move Stage 1/MediaProbe blocking pipe I/O off Swift cooperative thread pool (`DispatchQueue` + continuation + 30 s watchdog); cache `isValidWaveFile` & predicate-fetch `syncSubtitleCues`; capture `[weak undoManager]` in undo closures.

---

## 6. Deferred Low-Severity Hygiene (Optional / Post-v1.1.0)

* **Swift:** `P2-11` (Data Protection Keychain migration), `P2-12` (`make_dmg.sh` inside-out signing without `--deep` + log redaction), `P4-11` (undo token memory), `P9-11` (worker source sync path check & UID-scoped test dir), `P11B-12` (⌘E tab gating), `P11B-13` (move Inspector/Settings toolbar to split view), `P11B-14` (background invalidation on Bitmap toggle), `P11B-15` (track Bitmap drop task), `P11B-16` (dangling DVD picker sheet `else`), `P11C-08` (optional Detach confirmation).
* **Python / Packaging:** `P5-11` (wall-clock `HttpOptions` timeout & client reuse), `P7-12` (skip dedup on probes + stronger hash), `P10-08` (raise `pillow` floor), `P10-09` (rename `paddle` extra to `rapidocr` with alias), `P10-11` (`/usr/bin/python3` in `build.sh`), `P10-12` (atomic staging install in `build.sh`), `P10-13` (prompt input length caps in `prompts.py`).

---

## 7. Full ID Accounting Index (170 / 170 Verified)

* **P1 (15):** `P1-01`..`P1-10`, `P1-13`..`P1-15` → **M10**; `P1-11`, `P1-12` → **M11**.
* **P2 (12):** `P2-01`..`P2-10` → **M10**; `P2-11`, `P2-12` → **Deferred**.
* **P3 (17):** `P3-01`..`P3-17` → **M10**.
* **P4 (11):** `P4-01`..`P4-10` → **M10**; `P4-11` → **M10** (redaction) / **Deferred** (undo token).
* **P5 (13):** `P5-01`..`P5-10`, `P5-12`, `P5-13` → **M10**; `P5-11` → **Deferred**.
* **P6 (15):** `P6-01`..`P6-15` → **M10**.
* **P7 (13):** `P7-01`..`P7-11`, `P7-13` → **M10**; `P7-12` → **Deferred**.
* **P8 (10):** `P8-01`..`P8-10` → **M10**.
* **P9 (13):** `P9-01`..`P9-07`, `P9-09`, `P9-10` → **M10**; `P9-08`, `P9-12`, `P9-13` → **M11**; `P9-11` → **Deferred**.
* **P10 (14):** `P10-01`..`P10-07`, `P10-10`, `P10-14` → **M10**; `P10-08`, `P10-09`, `P10-11`..`P10-13` → **Deferred**.
* **P11 (23):** `P11-08` → **M10**; `P11-01`..`P11-07`, `P11-09`..`P11-23` → **M11**.
* **P11B (16):** `P11B-01` (+ 4 raw colors) → **M10**; `P11B-02`..`P11B-11` → **M11**; `P11B-12`..`P11B-16` → **Deferred**.
* **P11C (8):** `P11C-01`, `P11C-02` (traversal), `P11C-07` (`replaceAllInJob` check) → **M10**; `P11C-02` (cache), `P11C-03`..`P11C-06` → **M11**; `P11C-08` → **Deferred**.
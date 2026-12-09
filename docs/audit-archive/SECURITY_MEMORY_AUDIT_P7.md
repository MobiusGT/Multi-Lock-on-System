# Security & Memory Audit — Pass 7

## Pass 7 — Worker IPC, Contact Sheet & Runner Glue Audit

Scope: the six glue files only (read-only). `WorkerProcessClient.swift` lives in `Sources/MultiLockOnSystemKit/`; `Stage15Runner.swift` and `Stage35Runner.swift` live in `Sources/MultiLockOnSystem/`. Findings that depend on code outside these files (Python worker internals, `WorkerProtocol.decodeEventLine`, `AudioTrackExtractor`, and the code that builds `launchConfiguration`) are marked **(needs worker-side confirmation)**.

Note: the worker is **spawned once per request** (stdin closed right after one NDJSON line), not long-lived. Keys therefore cannot persist across requests in the worker. The leak risk is within one request and from the inherited parent environment.

---

### P7-01 — High — Inherited parent env plus one shared env for primary, fallback, Moss and tie-breaker endpoints
- **Location:** `WorkerProcessClient.swift:230-243`; `Stage15Runner.swift:140-171` and `283-312`; `Stage35Runner.swift:81-119` and `158-177`
- **Problem:**
  - `runBlocking` starts from the full `ProcessInfo.processInfo.environment` and only adds overrides. It never removes `GEMINI_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `TRANSLATION_QA_API_KEY` or `REMOTE_LAN_API_KEY`.
  - If the app is launched from a shell, or a LaunchAgent exports those keys, an unrelated ambient key reaches every worker. This includes workers that talk to a LAN server.
  - `secretEnvironment` returns env for the primary engine only, but the payload also carries `fallbackBaseURL`, `mossBaseURL` and `tieBreakerBaseURL`.
  - All of these endpoints share one process env. A worker client that reads `OPENAI_API_KEY` or `REMOTE_LAN_API_KEY` for the fallback, Moss or tie-breaker call would send the primary cloud key to `http://192.168.x.x`, or send the LAN token to a cloud host. The base URLs are not tied to any key.
  - Stage 3.5 `.openAICustom` sets the same key under both `TRANSLATION_QA_API_KEY` and `OPENAI_API_KEY`, which widens the exposure.
  - Stage 1.5 `.remoteLAN` with an empty token returns `[:]`, so any ambient `REMOTE_LAN_API_KEY` is used silently.
  - **(needs worker-side confirmation)** of which env var each client reads.
- **Safe Fix Plan:**
  1. In `runBlocking`, delete the five secret names (plus `*_API_KEY` prefixes) from the inherited env before applying `environmentOverrides`. Alternatively, build an allowlist env: `PATH`, `HOME`, `TMPDIR`, `LANG`, `PYTHON*`, `HF_*`, `MLX_*` and proxy vars.
  2. Give each endpoint role its own variable, for example `PRIMARY_API_KEY`, `FALLBACK_API_KEY` and `LAN_API_KEY`. `secretEnvironment` should emit a variable only for roles whose engine and base URL are actually in the payload. Never reuse the primary key for a fallback endpoint with a different host.
  3. Keep the legacy names only for the primary role, so existing cloud and LAN flows keep working.

### P7-02 — High — No pixel or file-size bounds in Pillow paths (OOM / decompression bomb)
- **Location:** `contact_sheet.py:224-260` (`compute_crop_dedup_signature`), `175-221` (`trim_uniform_dark_padding`), `364-369` (`_load_crop_image`), `384-410` (`build_style_samples_strip`), `490-514`, `593-611` and `613` (canvas allocation)
- **Problem:**
  - `Image.MAX_IMAGE_PIXELS` is left at the default. About 89 Mpx only warns, and about 179 Mpx raises. A 170 Mpx PNG therefore still decodes to about 500 MB per RGB copy.
  - `trim_uniform_dark_padding` makes about 8 full-size copies (`gray_max`, which is unused, plus `r/g/b`, 3 masks and `non_dark`).
  - `compute_crop_dedup_signature` calls `read_bytes()` on an uncapped file. The result `sha` is never used.
  - `build_contact_sheet` holds all 24 decoded crops at once.
  - The single-column branch bounds width only (≤1920). The two-column branch, the style strip and every sheet have no height cap, so tall crops give a canvas that is `Σ heights`. `Image.new` and the PNG upload have no limit.
  - File descriptors are fine: every `Image.open` is inside `with`, and `convert()` returns a copy. Only RAM is the issue.
- **Safe Fix Plan:**
  - Set `Image.MAX_IMAGE_PIXELS = 40_000_000` at module import so bombs raise.
  - In one `_open_bounded(path)` helper:
    - `stat` the file and reject it above about 32 MB.
    - Call `Image.open(path, formats=("PNG", "JPEG"))`.
    - Check `im.size` before `convert`.
    - Call `im.draft`/`thumbnail` to cap the longest edge, for example 4096 px.
  - Drop the unused `gray_max` and `sha` work, and read bytes only if hashing is kept.
  - Cap sheet height and total pixels (for example `total_height ≤ 16384`). If a sheet exceeds the cap, downscale the crops uniformly. Do not drop cues.

### P7-03 — Medium — Arbitrary local image read via `crop_path` / `image_path` (cloud exfiltration)
- **Location:** `contact_sheet.py:58`, `80`, `230-232`, `365-367`, `386-389`
- **Problem:**
  - Paths come straight from request JSON. They are checked only with `Path.is_file()`, which follows symlinks and accepts absolute paths and `..`.
  - Any readable image on disk (a symlink in a cache folder, or a tampered cached job or preset JSON) is stitched into a sheet and uploaded to the cloud VLM.
  - Pillow's format auto-detection also opens non-PNG types, for example EPS, which can shell out to Ghostscript when loaded.
- **Safe Fix Plan:**
  - Add `allowed_roots` (the job's `crops/` directory and the preset's `samples/` directory) to the worker request.
  - Resolve each path with `Path(p).resolve(strict=True)`. Require `resolved.is_relative_to(root)`, reject symlinks (`os.lstat`), and use `formats=("PNG","JPEG")`.
  - Treat any violation as a missing crop (placeholder).
  - Local and LAN flows keep working because they use the same managed directories.

### P7-04 — Medium — One bad image aborts the whole batch/stage
- **Location:** `contact_sheet.py:364-369`, `384-389`, `490`
- **Problem:**
  - `_load_crop_image` and `build_style_samples_strip` have no `try/except`.
  - A truncated or non-image file, or a `DecompressionBombError`, raises through `build_contact_sheet` and fails the stage. `compute_crop_dedup_signature` already catches these.
  - `CueSpec.from_dict` also raises on JSON `NaN` or `Infinity` through `int(...)`.
- **Safe Fix Plan:** Wrap the open in `try/except (OSError, ValueError, Image.DecompressionBombError)` and fall through to the existing placeholder branch (or skip the sample), logging only the filename. Guard `from_dict` int casts with a finite-number check.

### P7-05 — Medium — NDJSON reader: unbounded buffering, and one bad line kills the stage
- **Location:** `WorkerProcessClient.swift:300-352`, `293-298`
- **Problem:**
  - `lineBuffer` grows with no cap if the worker prints a newline-free blob, such as a stray library print or a huge base64 value. `events` is also unbounded because every log event is retained.
  - `removeSubrange` per line is O(n²) on large chunks.
  - Lines that are not valid UTF-8 are silently dropped. Any line that fails `decodeEventLine` throws, even if a valid terminal result follows. Python's default `json.dumps` emits `NaN`, which Swift's decoder rejects unless a non-conforming-float strategy is set **(needs confirmation)**.
  - The stdin `write` happens before any stdout draining. If the worker dies at import and the pipe breaks, `write` can raise `EPIPE`. `SIGPIPE` should be ignored process-wide.
  - `descendantPIDs` (`libproc`) runs on every stdout chunk, which is costly with chatty logs.
- **Safe Fix Plan:**
  - Cap `lineBuffer` at about 8 MB. Past that, fail with `protocolViolation`.
  - Keep only the last N log events. Always keep progress, rate-limited and terminal events.
  - Skip, and log, non-JSON or undecodable lines. Fail only if no terminal event arrives.
  - Use `signal(SIGPIPE, SIG_IGN)` at startup.
  - Sample descendants at most every 500 ms.
  - Workers should emit `allow_nan=False`.

### P7-06 — Medium — Orphan worker on app quit or crash; PID-reuse kill on cancel
- **Location:** `WorkerProcessClient.swift:87-97`, `282-298`
- **Problem:**
  - Cleanup exists only through task cancellation and `defer`.
  - stdin is closed right after the request, so the worker gets no "parent gone" signal. If the app is force-quit or crashes, or exits without cancelling, the worker keeps running. It keeps spending cloud quota and unified memory until it finishes.
  - `terminateTreeAndClear` signals `proc.processIdentifier` without checking `isRunning`. After a natural exit and reap, the kernel may reuse the PID, so `SIGTERM` and `SIGKILL` could hit an unrelated process. The window is small because `defer` clears the box.
- **Safe Fix Plan:**
  - Call `WorkerProcessBox.terminateTreeAndClear()` from `applicationWillTerminate` (and from the SIGTERM handler).
  - In the worker, add a watchdog thread that exits when `os.getppid()` changes.
  - Add `guard proc.isRunning` in `terminateTreeAndClear`.
  - Prefer `setpgid`/process-group kill if the launch path allows it.

### P7-07 — Medium — stderr kept raw, truncated from the wrong end, surfaced in errors
- **Location:** `WorkerProcessClient.swift:253-262`, `376-380`
- **Problem:**
  - stderr is captured with no redaction. The first 32 KB is kept and later output is dropped, so a Python traceback at the end of a failing run is lost.
  - On a non-zero exit, the text goes into `processExitedNonZero` and on to the UI and logs. HTTP client debug lines, request URLs with `?key=`, or tracebacks can carry secrets.
  - The drain itself is deadlock-safe.
- **Safe Fix Plan:**
  - Keep a ring buffer of the last 32 KB.
  - Before storing or throwing, redact every override value longer than 8 characters. Also redact the patterns `AIza[0-9A-Za-z_-]{20,}`, `sk-[A-Za-z0-9_-]{16,}`, `Bearer\s+\S+` and `key=[^&\s]+`.
  - Export `HTTPX_LOG_LEVEL=warning` for the worker.

### P7-08 — Medium — Worker/LLM-returned IDs trusted without validation (downstream trap risk)
- **Location:** `Stage35Runner.swift:213-222`; `Stage15Runner.swift:362-376`
- **Problem:**
  - Stage 3.5 maps `cueID`, `suggestedRevision` and `rationale` straight into the cache. IDs are not checked against `request.cues`, not de-duplicated, and not length-bounded.
  - Stage 1.5 uses `UUID(uuidString: seg.id) ?? UUID()`. An invalid ID becomes random, so the cache output is non-deterministic. Duplicate valid IDs pass through unchanged.
  - Neither file uses `Dictionary(uniqueKeysWithValues:)` itself. Downstream consumers that key by `cueID` or segment `id` with that initializer would trap on a duplicate from the LLM or worker.
- **Safe Fix Plan:**
  - Stage 3.5: keep only suggestions whose `cueID` is in `Set(request.cues.map(\.id))`.
  - Keep the first suggestion per `cueID` and clamp text lengths (about 2000 characters).
  - Stage 1.5: derive a deterministic UUID (name-based or index-based) for bad or duplicate IDs.
  - Elsewhere, switch to `Dictionary(_:uniquingKeysWith: { first, _ in first })`.

### P7-09 — Medium — `StyleSampleStorage` reads follow symlinks with no size or format check
- **Location:** `StyleSampleStorage.swift:68-79`, `209-218`
- **Problem:**
  - `sampleFileURL` correctly rejects `/`, `\`, `..` and an empty name. It does not check that the final component is a regular file, or that it ends in `.png`.
  - A symlink planted in `samples/` is followed by `Data(contentsOf:)`. There is no size cap, no PNG magic check and no dimension check.
  - The same path (resolved by the caller) reaches `contact_sheet.py` and the cloud upload.
  - `cropPNGData` allocates a full-frame RGBA `CGContext` for exclusion masks with no pixel cap.
- **Safe Fix Plan:**
  - In `sampleFileURL`, `lstat` the file and reject symlinks. Require the `.png` extension and `standardizedFileURL.path.hasPrefix(samplesDir.path + "/")`.
  - In `readPNGData`, cap size at about 20 MB.
  - Check `CGImageSourceCreateWithData` for `UTType.png` and `pixelWidth × pixelHeight ≤ ~40 Mpx` before returning.

### P7-10 — Medium — Key-carrying `baseURL` values are not validated in the runners
- **Location:** `Stage15Runner.swift:289`, `299`, `304`, `308`; `Stage35Runner.swift:165`, `175`
- **Problem:**
  - `resolvedBaseURL`, `fallbackBaseURL`, `mossBaseURL` and `tieBreakerBaseURL` are passed to the worker as is.
  - There is no check of scheme or host, and no check that a cloud key is paired with an `https` provider host.
  - A tampered preset or engine setting can send `OPENAI_API_KEY` to an arbitrary host over cleartext `http`.
  - A LAN token has no binding to the selected `RemoteServerProfile` host.
- **Safe Fix Plan:**
  - Add `validatedBaseURL(_:role:)`.
  - Cloud roles (Gemini, OpenAI, Anthropic) must be `https` only. Gemini must be a `googleapis.com` host.
  - A custom OpenAI base URL is allowed over `https`.
  - LAN roles allow `http`/`https` only for loopback, `.local`, RFC1918 (`10/8`, `172.16/12`, `192.168/16`) and link-local hosts. They must equal the selected profile's host.
  - Reject userinfo and unexpected schemes.

### P7-11 — Low — `GeminiModelCatalog` request/response hardening
- **Location:** `GeminiModelCatalog.swift:86-92`, `94-137`
- **Problem:**
  - The endpoint is a hard-coded `https` constant and the key is sent in the `x-goog-api-key` header, not in the URL. That is good.
  - The 8 s timeout is a per-request idle timeout only. There is no resource timeout or response size cap, because the `URLSession` is owned by the caller.
  - A redirect would carry the custom key header, since URLSession strips only `Authorization`.
  - `nextPageToken` is ignored. The API default page size is 50, so Gemini 4 models beyond the first page may not appear.
  - Remote slugs are not charset-validated before they flow into model IDs and later URLs. `displayName` length is unbounded.
- **Safe Fix Plan:**
  - Use an ephemeral session with `timeoutIntervalForResource = 15`, a `URLSessionTaskDelegate` that cancels redirects, and a body cap of about 2 MB.
  - Set `pageSize=1000` and follow `nextPageToken` up to 5 pages.
  - Filter slugs with `^[A-Za-z0-9._-]{1,80}$` and clamp `displayName` to 80 characters.

### P7-12 — Low — Dedup can merge distinct cues; probe exclusion is documented but not implemented
- **Location:** `contact_sheet.py:263-286`, `224-258`
- **Problem:**
  - The comment at line 276 says missing-line and typeset probes are excluded from dedup, but no check exists. A probe whose crop matches a normal crop inherits another cue's OCR.
  - The key is an exact 64-bit dHash on a 9×8 grayscale thumbnail plus a 4 px size bucket. It ignores colour, zone and `is_bitmap_subtitle`. Different short lines with similar glyph mass can collide, so a cue silently receives wrong text.
- **Safe Fix Plan:**
  - Skip dedup when `cue.is_missing_line_probe or cue.is_typeset_sweep_probe`.
  - Include `cue.zone` in the key.
  - Combine the dHash with a larger hash, for example a 16×16 dHash or the SHA-256 of the trimmed pixel bytes.
  - Require byte-identical trimmed pixels, or Hamming distance 0 on the larger hash.

### P7-13 — Low — Anime-whisper family/guardrails (S-037/S-038) not explicit in the IPC payload; late platform check
- **Location:** `Stage15Runner.swift:249-312`, `260-265`
- **Problem:**
  - The payload carries only the model string, chunk size, silence padding and glossary. No family or guardrail flags travel with it. Anime-whisper behaviour depends on the worker re-deriving it from the model ID **(needs worker-side confirmation)**.
  - A model ID alias or a case difference could silently drop the guardrails.
  - `localPlatformBlockReason` runs after ffmpeg audio extraction, so a blocked model still burns time and disk.
  - `Stage35` calls `clampedThinkingLevel` with a non-Gemini `stage35Model` too. It is harmless but wasteful.
- **Safe Fix Plan:**
  - Add an optional `asrFamily` field (and any guardrail booleans) to `WorkerStage15STTPayload`, filled from `capabilities`. Old workers ignore it.
  - Move the platform block before the extraction step.
  - Apply the clamp only when the engine is `.geminiAPI`.

---

## Checked, no issue found
- `contact_sheet.py` file descriptors: all `Image.open` calls use `with`, `convert()` returns a detached copy, and no handle accumulates across 400+ cues.
- `contact_sheet.py` output path: `sheets/sheet_%03d.png` is built from an integer index, so there is no traversal. Fonts are loaded from fixed system paths.
- `contact_sheet.py` text drawing: label and OCR text are only drawn with `ImageDraw` (truncated to 72 characters on the placeholder), with no format-string or eval use.
- Process spawn: `Process` is launched with an argv array and `executableURL`, so there is no shell injection. Secrets are not put in request JSON or argv.
- Cancellation: `withTaskCancellationHandler` kills the whole tree. There are also cancel checks before launch, in the read loop and after EOF. `defer` closes pipes and `readabilityHandler`, and `waitUntilExit` reaps the child.
- stderr is drained asynchronously, so no pipe deadlock. Reads use blocking `availableData`, and EOF is forced by the kill.
- `StyleSampleStorage`: `UUID` preset path components are safe. Atomic writes replace a symlink rather than writing through it. `deleteSample` removes only the link. Crop failures are handled via `cropping(to:) == nil`.
- `GeminiModelCatalog`: the hard-coded `https` endpoint means no baseURL injection. Header-based auth. `sortKey` regex with `Int()` returns nil on overflow and does not trap. Duplicate slugs are deduplicated with a `Set`. `minimal` thinking is excluded.
- `Stage15Runner` and `Stage35Runner`: no `Dictionary(uniqueKeysWithValues:)` in either file. Progress fractions are clamped to 0…1 and the divisors use `max(1, …)`. `Task.isCancelled` is checked after extraction in Stage 1.5. A paused (rate-limited) run does not overwrite the cache with partial results.
- Stage 1.5/3.5 per-engine key routing for the primary engine is correct. Gemini, OpenAI and LAN keys are separate, and a missing key throws a typed error. Local `127.0.0.1` and LAN engines get no cloud key.

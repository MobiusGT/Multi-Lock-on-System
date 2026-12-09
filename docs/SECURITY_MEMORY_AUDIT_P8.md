# Security / Memory Audit — Pass 8

## Pass 8 — Worker IPC, SubCompare & Scene-Cut Audit

**Mode:** read-only static review. No builds, tests or edits were run.

**Files read:**
- `Sources/MultiLockOnSystemKit/WorkerProtocol.swift`, in part: lines 1–800, 860–960 and 1290–1461.
- `Sources/MultiLockOnSystemKit/SubCompareEngine.swift`, lines 1–1400.
- `Sources/MultiLockOnSystemKit/TimingRecommendationEngine.swift`. This file also holds `SceneCutDetector`, so there is no separate file.
- `Sources/MultiLockOnSystemKit/WorkerProcessClient.swift`, lines 1–120 and 222–383.
- `Sources/MultiLockOnSystem/WorkerSyncService.swift`, lines 60–200, for `makeLaunchConfiguration`.
- `Sources/MultiLockOnSystem/AppModel+SubCompare.swift`, lines 896–960, for the call site.

> [!NOTE]
> **Scope limits:**
> - `launchConfiguration` is not built in one place. `WorkerSyncService.makeLaunchConfiguration` builds the struct. The real environment is assembled in `WorkerProcessClient.swift:230-243`, so I read that instead.
> - Nothing in the files I read launches `ffmpeg` with `Process`. `SceneCutDetector` only builds argv and parses stderr. The runner that does the `Pipe` draining, timeouts and cancellation lives elsewhere and was **not audited**. Item 3 of the brief is therefore only partly covered (see P8-06, P8-07 and the "Not audited" list at the end).

---

### P8-01 — High — Ambient environment inherited by every worker; API keys cross providers
- **Location:** `WorkerProcessClient.swift:230-243`
- **Problem:** The worker env starts as `ProcessInfo.processInfo.environment` (line 230). `launch.environmentOverrides` is then merged on top (lines 240-242), so overrides can only add or replace keys; nothing is removed.
  - Any `GEMINI_API_KEY`, `OPENAI_API_KEY`, `REMOTE_LAN_API_KEY`, `HF_TOKEN`, `AWS_*` and similar variables in the user's shell or launchd environment reach every worker command. That includes `inspect_dvd`, `decode_bitmap_subtitles` and `polish_line`, and requests that use a different provider.
  - The "secrets only per selected engine" design is bypassed. A worker using the Gemini engine also receives the OpenAI and LAN keys. The Python worker, its dependencies, and any `uv run` network sync would all see them.
  - The same applies to `DYLD_*`, `PYTHONPATH`, `PYTHONSTARTUP` and `UV_*` from the parent. Only the `.venvPython` path overrides `PYTHONPATH`.
- **Safe Fix Plan:** Build `env` from an allowlist: `PATH`, `HOME`, `TMPDIR`, `LANG`, `LC_*`, `USER`, `SSL_CERT_FILE`, `UV_*`, `VIRTUAL_ENV`, plus `launch.environmentOverrides`. Alternatively, copy the full environment but delete every key matching `*_API_KEY`, `*_TOKEN`, `*_SECRET` and `DYLD_*`, then apply the overrides.
  - Overrides stay the only way a secret enters the worker, and the existing behaviour is otherwise unchanged.
  - Add a unit test that sets a fake `OPENAI_API_KEY` in the parent and asserts it is absent from a Gemini launch.

### P8-02 — High — `Dictionary(uniqueKeysWithValues:)` traps on duplicate keys in the timing engine
- **Location:** `TimingRecommendationEngine.swift:656`, fed by `:443`. Related: `SubCompareEngine.swift:957`.
- **Problem:** `bestCellForRow` builds `rankBySlot` from `tieBreakOrder`.
  - When `tracks` is empty, `applyTimingMode` sets `scoreOrder = [recommendedSlot, 0, 1, 2, 3]` (line 443).
  - `recommendedSlot` is normally in 0…3, so the array always contains a duplicate. The next call with `.bestPerLine` or `.autoTiming` on a row with at least 2 cells crashes with "Duplicate values for key".
  - This happens, for example, when rows are restored or retained after the tracks are cleared.
  - Duplicate `slotIndex` values also crash both this line and `SubCompareEngine.swift:957`. `SubCompareTrack.init(from:)` and `init` clamp the slot to 0…3 but never check uniqueness, and `align()` does not dedupe its input.
- **Safe Fix Plan:**
  - At `:656`, use `Dictionary(tieBreakOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })`.
  - At `:957`, use `uniquingKeysWith: { first, _ in first }`.
  - Optionally dedupe `scoreOrder` at `:443`.

### P8-03 — High — Untrusted timestamp → `Int` arithmetic / `Int(Double)` traps (fansub parsing)
- **Location:**
  - `SubCompareEngine.swift:627-663` (`parseTimestampMs`)
  - `:97-106` (`adjustedTimestamp` and `adjustedRange`)
  - `:54-56` (`effectiveOffsetMs`)
  - `:749` and `:755` (`Int(Double(...)*ratio)`)
- **Problem:**
  - `Int(parts[0])`, `Int(parts[1])` and `Int(secTokens.first)` accept any 64-bit value. `hours*3600 + minutes*60 + sec) * 1000 + ms` then overflows. A cue like `99999999999999:00:00,000 --> 0:00:01,000` in an `.srt`, `.ass` or `.vtt` file is an arithmetic-overflow trap. The overflow is an unconditional crash in a Swift release build, so a hostile fansub file can crash the app on load.
  - `Int((Double(ms) * fpsScaleFactor).rounded())` traps once `Double(ms)*scale >= 2^63`. This also happens at `ms == Int.max` with scale 1.0.
  - `estimatedOffsetMs + manualOffsetMs` and `s + 10` can overflow too. The Codable decoder (`init(from:)`, lines 90-91) takes unbounded `Int` values from a saved session.
  - Values that do not trap can still wrap later, for example at `+700`, `+2500` and `(a+b)/2` in the timing engine.
- **Safe Fix Plan:** Clamp at the boundary.
  - In `parseTimestampMs`, reject negative components and `hours > 99`, `minutes >= 100`, `sec >= 100`, or return `nil` when the total exceeds a cap such as 100 h (360_000_000 ms).
  - Use `multipliedReportingOverflow` and `addingReportingOverflow` if you prefer.
  - In `SubCompareCue.init`, clamp `startMs` and `endMs` to `0...maxMs`.
  - In `adjustedTimestamp`, compute the scaled value as a `Double`, check `isFinite`, clamp it to ±`maxMs`, and use `&+` or clamp the offsets.
  - On decode, clamp `estimatedOffsetMs` and `manualOffsetMs` to ±`maxMs`.

### P8-04 — Medium — Subtitle file read has no size cap and no file-type check
- **Location:** `SubCompareEngine.swift:305-317`
- **Problem:** `Data(contentsOf: url)` loads the entire file with no size limit and no check on the file type.
  - A multi-GB file or a symlink to one gives memory exhaustion. The data is then copied several times: `String(data:)`, the `\r\n` replacements, `trimmingCharacters` and `components(separatedBy:)`.
  - A FIFO or `/dev/zero`-style device blocks forever or grows unbounded on whatever thread called it. A directory throws, which is fine.
  - The UTF-16 fallback accepts almost any even-length binary, so garbage is parsed rather than rejected.
- **Safe Fix Plan:** Before reading, call `url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])` after resolving symlinks. Require a regular file with size ≤ 16 MB. Otherwise throw a new `SubtitleParseError.unsupportedSource`. Then read with `Data(contentsOf:options: .mappedIfSafe)` or a bounded `FileHandle.read(upToCount:)`.

### P8-05 — Medium — Unbounded O(n·m) memory and quadratic regex on hostile input
- **Location:**
  - `SubCompareEngine.swift:1097-1101` (DP tables)
  - `:543`, `:589`, `:602` and `:603` (regexes)
  - `:710-742` (offset estimator)
- **Problem:**
  - `alignPair` allocates `dp: [Double]` and `bt: [Move]` of `(n+1)*(m+1)` cells even though only a band of about ±64 is used. Two 20k-cue tracks need roughly 3.2 GB for `dp` and 0.4 GB for `bt`, which can cause jetsam termination. Only `n`, `m` and the band shape matter here, and there is no cap on either.
  - `\{\\[^}]*p[1-9]`, `\{[^}]*\}` and `</?[a-zA-Z][^>]*>` are O(L²) on a single long line made of repeated `{\`, `{` or `<a` with no closing character, because every start position rescans to the end of the line. Line length is unbounded because of P8-04. This is quadratic rather than catastrophic backtracking, so it stalls but does not hang forever.
  - `estimate()` runs 80 anchor samples × m target cues × Levenshtein (up to 180² characters) per call. At 1,000 lines of about 40 characters this is roughly 0.1 G operations and fine. With long lines or very large tracks it takes seconds to minutes, with no cancellation check.
- **Safe Fix Plan:**
  - Cap parsed cues per track (for example 20,000) and cue text length (for example 2,000 characters). Truncate or skip the rest.
  - Store DP rows only for the band: width `2*band+1` with an `i - center` offset. As an interim step, throw if `(n+1)*(m+1) > 25_000_000`.
  - Replace the regexes with a single pass over the string that strips `{...}` and `<...>`. Cap the match length with `[^}]{0,256}` if you keep the regexes.
  - Add `Task.checkCancellation()` in the `i` loop of `alignPair`. Move the alignment off the main actor if it is not already.

### P8-06 — Medium — `pts_time` parsing can trap on a huge numeric token
- **Location:** `TimingRecommendationEngine.swift:150-151`
- **Problem:** The guard checks `isFinite` and `>= 0`, but `Int((seconds * 1000.0).rounded())` traps once the value reaches about 9.2e18.
  - The regex `[0-9]+(\.[0-9]+)?` has no length bound. The ffmpeg stderr analysed here includes container metadata such as titles and attachment names, which a malicious media file controls.
  - Text like `pts_time:999999999999999999999999` in a tag therefore crashes the app.
- **Safe Fix Plan:** Add the guard `seconds < 1.0e7` (about 115 days) before converting. Bound the regex as `[0-9]{1,9}(?:\.[0-9]{1,6})?`. Also cap the number of accepted cuts (for example 200,000).

### P8-07 — Medium — ffmpeg argv lacks `-protocol_whitelist` and `-nostdin`
- **Location:** `TimingRecommendationEngine.swift:124-136`
- **Problem:** `-i videoURL.path` is not preceded by `-protocol_whitelist file`.
  - A hostile "video" that is really an HLS `.m3u8`, a `.sdp` or an ffconcat script can make ffmpeg open `http://`, `tcp://` or `file://` URLs. That gives SSRF and local-file reads, for example via `subfile` or `concat`.
  - There is also no `-nostdin`, so ffmpeg may read the inherited stdin.
  - Because `.path` is absolute for file URLs, argument injection through a leading `-` is not a concern here.
- **Safe Fix Plan:** Insert `"-nostdin", "-protocol_whitelist", "file"` before `-i`. If some supported container needs `pipe` or `crypto`, extend the list explicitly rather than removing the whitelist. Add `-loglevel info` explicitly so `showinfo` stays on stderr.

### P8-08 — Medium — One bad stdout line aborts the whole worker run; stdout buffer is unbounded
- **Location:** `WorkerProcessClient.swift:306-339` and `:342-352`, with `WorkerProtocol.swift:1440-1446`
- **Problem:**
  - `decodeEventLine` is called with `try` inside the read loop. A single non-JSON line, such as a stray `print()` or library warning on stdout, throws `invalidNDJSONLine`. A JSON line with an unknown `kind` or `command` (a newer worker, `Kind` is a closed enum) also throws a `DecodingError`.
  - The error discards the run even if a valid terminal `result` was already received or would follow. The `defer` kills the worker.
  - Lines that are not valid UTF-8 are silently dropped (line 310) rather than reported.
  - `lineBuffer` has no cap. A worker or dependency that streams a huge no-newline blob grows memory without limit. `lineBuffer.removeSubrange(...)` on `Data` per line is O(buffer), so many small events per chunk are O(n²). `events` is also unbounded.
  - The decoder itself is safe against `NaN`/`Inf`: `JSONDecoder` rejects them with a throw, and oversized `Int` values also throw instead of trapping.
  - Neither `protocolVersion` nor `requestID` is checked against the request.
- **Safe Fix Plan:**
  - Wrap the decode in `do/catch`. On failure, log a truncated line, count it, and `continue`. Keep going unless more than N bad lines are seen or the process exits without a terminal event.
  - Cap `lineBuffer` (for example 8 MB). Treat an overlong line as a protocol error and kill the worker.
  - Cap the retained `events` (for example keep progress events as a ring buffer).
  - Verify `event.requestID == request.requestID` and `protocolVersion == currentProtocolVersion`.
  - Consume complete lines by index, with a single `removeSubrange` per chunk.

### P8-09 — Low — Blocking `availableData` read: no timeout, delayed cancellation
- **Location:** `WorkerProcessClient.swift:323-340`
- **Problem:** `Task.isCancelled` is only checked between chunks, and `reader.availableData` blocks. A worker that goes silent (a hung network call, say) leaves the task uncancellable until it speaks or exits. There is no overall deadline. Cancellation depends on someone calling `WorkerProcessBox.terminateTreeAndClear()` from outside.
  - `descendantPIDs(of:)` runs once per received chunk. Its cost depends on its implementation (not read here), and chatty workers will multiply it.
- **Safe Fix Plan:** Use `withTaskCancellationHandler { … } onCancel: { processBox.terminateTreeAndClear() }` around the read loop, so cancel kills the process and unblocks the read with EOF. Add an optional per-request deadline and watchdog task (for example `maxRuntimeSeconds`). Sample descendants at most once per second.

### P8-10 — Low — Scene-cut cache accepts unvalidated values and ignores threshold
- **Location:** `TimingRecommendationEngine.swift:181-187`, `:764-786` (`nearestCut`), `:167-179`
- **Problem:**
  - `loadCachedSceneCuts` decodes `[Int]` with no validation. A corrupted or tampered cache file in the app cache directory can hold `Int.min` or huge values. `abs(cut - ms)` in `nearestCut` then overflows and traps. The array size is also unbounded.
  - The cache key hashes path, size and mtime but not the threshold. A changed `threshold` returns stale cuts.
- **Safe Fix Plan:** On load, filter to `0...maxMs`, sort, dedupe and cap the count. If the filtered result differs from the loaded one, treat it as a miss. Use `subtractingReportingOverflow`, or clamp as above, in `nearestCut`. Add the threshold to the signature string.

---

## Checked, no issue found
- `WorkerEvent` / `WorkerStage2CueOutput` decoding: `NaN`/`Inf` and out-of-range numbers make `JSONDecoder` throw rather than trap. Unknown or missing enum cases also throw (the throw is handled badly, see P8-08).
- API keys are never serialised in request JSON. `WorkerTestEnginePayload` carries only `apiKeyPresent: Bool`. Secrets travel via env overrides only (but see P8-01 for the inherited environment).
- `uvRunArguments` and `venvPython` use argv arrays with no shell. Paths come from `workerDirectory`, so there is no command injection.
- `stderr` is drained asynchronously via `readabilityHandler` and capped at 32 KB retained, so no stderr/stdout pipe deadlock in the worker client.
- Cancellation at launch is handled: pre-run and post-run `Task.isCancelled` checks, plus a `defer` that kills the process tree, so the worker is not orphaned on normal exit paths.
- SRT and VTT line loops always advance `i` (no infinite loop), and `NOTE`/`STYLE`/`REGION` skipping terminates.
- The ASS `Dialogue:` split is bounded by `maxSplit`. No `Dictionary(uniqueKeysWithValues:)` is used on subtitle IDs or timestamps. `fieldMap` uses last-wins assignment.
- `SubCompareCue.init`, `SpeechInterval.init` and `SubCompareRow.init` clamp negatives and enforce `end >= start`.
- `parseShowinfoOutput` handles `NaN`, `Inf` and negative seconds (apart from the overflow in P8-06). It sorts and dedupes safely.
- `scoreTrack` has no division by zero: the empty-cue case returns early and `n >= 1`. `nearestSpeechInterval` binary search is correctly bounded for normal-range values.
- The DP backtrack in `alignPair` reaches `(n, m)`. The `.none` branch always makes progress, and the band covers `|n - m|`.
- Cache writes use `.atomic`.

## Not audited (outside the permitted file set)
- The `ffmpeg` `Process` runner that consumes `SceneCutDetector.ffmpegArguments`: stdout/stderr draining, the `-i` timeout and cancellation races. Locate it and apply the P8-07 and P8-09 checks there.
- `descendantPIDs` and `terminateProcessTree` implementations, and the secret handling in `Stage15Runner.secretEnvironment`.

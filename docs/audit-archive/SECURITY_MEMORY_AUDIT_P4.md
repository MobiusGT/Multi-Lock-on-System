# Security & Memory Audit — Pass 4

Scope: the 7 files named in the request (read-only). Nothing was built or run, and no source was edited. Paths are relative to `Sources/`. `WorkerProcessClient`, `Stage1Runner`, `StageCacheManager`, `GeminiModelCatalog` and the Python worker were **not** read. Anything that depends on them is marked *verify*.

## Pass 4 — Swift HTTP, Secrets, Dylib & Crop-Path Security

### P4-01 — High — `cropFilename` is joined to a path with no containment check (arbitrary local file → cloud VLM)
- **File:Line:** `MultiLockOnSystem/Stage2Runner.swift:289` and `:586`. The values flow back in at `MultiLockOnSystem/AppModel+Stage2AndQA.swift:294-296` and `:315`.
- **Problem:**
  - `cropsDir.appending(path: $0).path` accepts `../` segments, so `../../../../Users/x/.ssh/id_rsa` resolves outside the crops dir.
  - A leading `/` is only neutralised by `appending`. Symlinks inside the crops dir are never checked.
  - The resulting `cropPath` goes to the worker as `WorkerCueInput.cropPath`. The worker reads that file and uploads it to Gemini, OpenAI or a LAN VLM.
  - Cues come from the cached Stage 1 JSON, and `syncUpdatedRecrops` copies `item.cropFilename` into SwiftData with no validation. A tampered cache, an imported job, or a compromised worker dependency can therefore name any file the app can read.
  - Whether the worker restricts the file type is *verify*.
- **Safe Fix Plan:**
  1. Add one `CropPathResolver.resolve(cropsDir:filename:) -> String?` helper and use it at both call sites.
  2. Reject empty names, names containing `/`, `\`, `..` or NUL, and names where `filename != (filename as NSString).lastPathComponent`.
  3. Require a `.png` or `.jpg` extension.
  4. Resolve with `resolvingSymlinksInPath()` and require the result to start with `cropsDir.resolvingSymlinksInPath().path + "/"`.
  5. `lstat` the file and require a regular file (not a symlink) of at most about 25 MB.
  6. On failure return `""`. That matches today's "no crop" behaviour, so features are unchanged.
  7. Apply the same filename check in `syncUpdatedRecrops` (`AppModel+Stage2AndQA.swift:294-296`, `:315`) and when loading Stage 1 cues from the cache.
  8. Have the Python worker also refuse any `cropPath` outside the job's `crops/` directory (defence in depth).

### P4-02 — High — `Dictionary(uniqueKeysWithValues:)` traps on duplicate IDs from LLM or worker output
- **File:Line:**
  - `MultiLockOnSystem/AppModel+Stage2AndQA.swift:667`: Stage 3.5 `suggestions.map { ($0.cueID, $0) }` is LLM-generated.
  - `MultiLockOnSystem/Stage2Runner.swift:646-648`: `escResult.cues.map { ($0.id, $0) }` is worker output.
  - `MultiLockOnSystem/Stage2Runner.swift:560`: built from the cached Stage 1 cues.
  - Also `AppModel+Stage2AndQA.swift:290`, `:327` and `:378`, which are lower risk because the keys are local.
- **Problem:** a duplicate key is a fatal runtime trap. Two QA suggestions for one cue (retry or batch overlap), or a repeated cue id in a worker result, crashes the whole app. The crash happens after `job.status` was set and before `save()`, so the job can be left stuck in `.extracting`.
- **Safe Fix Plan:**
  - Replace each call with `Dictionary(_, uniquingKeysWith: { first, _ in first })`. For QA suggestions, keep the last or highest-confidence entry.
  - Do the same for the worker's `result.cues` before they are applied.
  - Optionally drop and log (without content) any entries whose id is not in the job.

### P4-03 — High — Per-server tokens collide, and one environment carries every secret into every call
- **File:Line:**
  - `MultiLockOnSystem/AppModel+Stage2AndQA.swift:123-125`: `for (k, v) in escSecrets where launch.environmentOverrides[k] == nil`.
  - `MultiLockOnSystem/AppModel+Stage2AndQA.swift:89` and `:517`: the fallback server's token also goes into `REMOTE_LAN_API_KEY`.
  - `MultiLockOnSystem/Stage2Runner.swift:379`, `:529` and `:636`: all three worker calls (primary, re-crop, escalation) reuse the same `request.launchConfiguration`.
- **Problem:**
  - Both a remote primary and a remote escalation server use the single variable `REMOTE_LAN_API_KEY`. With primary = LAN server A and escalation = LAN server B, A's token wins (the `== nil` guard drops B's). The escalation request to host B is then sent with **A's Bearer token**, which is a credential leak to another host.
  - Every call also receives every secret for the run. A LAN primary with a Gemini or OpenAI escalation puts the cloud key in the environment of the LAN call, and Gemini-primary-plus-LAN-fallback puts `GEMINI_API_KEY` next to the LAN token. Whether the worker ever reads the wrong variable for a host is *verify*, but nothing on the Swift side prevents it.
- **Safe Fix Plan:**
  - Build a scoped `WorkerLaunchConfiguration` per call (primary, re-crop, escalation, fallback). Each gets only the env keys for its own provider, and `REMOTE_LAN_API_KEY` comes only from that call's own server profile.
  - Rename the variable to `REMOTE_LAN_API_KEY_PRIMARY` and `REMOTE_LAN_API_KEY_ESCALATION` (or pass the token by profile ID) so two servers cannot share a name.
  - Add a unit test that asserts the env of a LAN call never contains `GEMINI_API_KEY` or `OPENAI_API_KEY`, and vice versa.
  - Keep per-profile Keychain storage as it is.

### P4-04 — Medium — Cloud keys and Bearer tokens are sent to unvalidated base URLs, including plain `http://`
- **File:Line:**
  - `MultiLockOnSystem/Stage2Runner.swift:347-348` and `:624` (`stage2CustomBaseURL` and `escalationBaseURL` go to the worker with no checks).
  - `MultiLockOnSystemKit/RemoteServerProfile.swift:202-210` (`inferenceBaseURL` does no validation).
  - `MultiLockOnSystemKit/RemoteServerProfile.swift:152-157` (the scheme check exists only in the discovery request).
  - `MultiLockOnSystemKit/RemoteServerProfile.swift:163-165` (Bearer header over any scheme).
- **Problem:**
  - `openAICustomVision` sends the user's OpenAI/Anthropic-style key to whatever `stage2CustomBaseURL` says, with no scheme or host policy. `http://` over the internet exposes the key in clear text.
  - `file://`, `ftp://`, URLs with `user:pass@` userinfo, and query strings or fragments (which turn `…?x/models` into garbage) all pass to the worker. Only discovery filters the scheme.
  - Link-local and metadata hosts (`169.254.169.254`) are not blocked. For a user-typed URL this is only blind SSRF, so the severity stays Medium. It becomes Medium or worse if profiles or `EngineConfiguration` can be imported from shared presets (*verify*).
- **Safe Fix Plan:**
  - Add `RemoteServerDiscovery.validatedBaseURL(_:allowPlainHTTPForSecrets:) -> URL?`. Require scheme `http` or `https`, a non-empty host, and no userinfo, query or fragment.
  - Reject `169.254.0.0/16` (metadata) and `fe80::/10` outright.
  - Allow plain `http://` only when the host is loopback (`127.0.0.1`, `::1`, `localhost`), RFC1918 (`10/8`, `172.16/12`, `192.168/16`), CGNAT or ULA, or `*.local`. All of these keep working, including the placeholder URLs and the `127.0.0.1:9931` preset.
  - For any other host over `http://`, refuse to attach a key and show "Use https:// to send a key".
  - Call the validator in `inferenceBaseURL`, `Stage2Runner` and `LinePolishRunner` before building the payload. On failure, throw a user-facing error instead of passing the URL along.

### P4-05 — Medium — AI Line Polish reuses Stage 2's URL for the QA key and can silently send dialogue to Gemini
- **File:Line:** `MultiLockOnSystem/LinePolishRunner.swift:82`, `:116`, `:138-145`, `:95-96`, `:129-130`, `:100`, `:174-182`.
- **Problem:**
  1. For `openAICustom` and `cloudLLM`, `baseURL` is `stage2CustomBaseURL`, which is the *vision* endpoint, and `translationQA` / `openAICustom` keys are sent there. A key for one service goes to a different service's host.
  2. For `.deepl` or `.disabled` translators, the target falls to `geminiAPI`, so a user on a local or LAN-only pipeline sends subtitle text and context to Google as soon as a Gemini key exists (a quiet privacy regression).
  3. If the selected remote ID is missing, it silently takes `remoteServers.first(where: supportsVisionAndLLM)`. The first server can be one the user never picked, and its token is used. The lookup by ID at `:95` and `:129` also skips the `supportsVisionAndLLM` check, so a Whisper-STT-only server can be chosen.
  4. The remote target uses `normalizedBaseURL`, not `inferenceBaseURL`, so `/v1` is not appended. This is a functional bug.
  5. `translationQA ?? openAICustom` never falls through when the QA key is stored as `""`, because the result is non-nil.
- **Safe Fix Plan:**
  - Use the Stage 3.5 or Stage 2.5 engine's own base URL setting. If none exists, add `linePolishBaseURL` and fall back to nothing rather than to Stage 2's URL.
  - Replace the `.deepl` / `.disabled` default with a "no provider configured" error, or ask the user to opt in once ("Send this line to Gemini?").
  - Use only the explicitly selected server. If it is unset, throw `.missingRemoteServer`.
  - Require `supportsVisionAndLLM` on the by-ID lookup.
  - Use `inferenceBaseURL(for:)` for remote targets.
  - Treat empty key strings as `nil` before using `??`.

### P4-06 — Medium — Fallback and escalation silently pick `remoteServersForVisionLLM.first`
- **File:Line:** `MultiLockOnSystem/AppModel+Stage2AndQA.swift:84-90`, `:102-103`, `:512-518`.
- **Problem:**
  - When the Gemini daily quota is hit, or escalation is on, the app sends **video-frame crops** (Stage 2) or the dialogue (Stage 3.5) to the first server in the profile list. It also reads that server's Bearer token. The user chose "Fall back to Local / LAN", but not which host.
  - Escalation does the same through `?? engines.remoteServersForVisionLLM.first`.
  - The fallback is applied without any visible confirmation.
- **Safe Fix Plan:**
  - Add `geminiFallbackRemoteServerID` and use it. Default to the stage's own `stage*RemoteServerID`, and only if that is empty to a single server when exactly one profile exists.
  - If several profiles exist and none is selected, use local MLX and say so in the progress text.
  - Never choose "first" implicitly for a server that has a token.

### P4-07 — Medium — Custom `libmpv` path is `dlopen`ed with no path, ownership or format validation
- **File:Line:** `MultiLockOnSystemKit/MPVLibraryLoader.swift:133-136`, `:389-404`, `:415`.
- **Problem:**
  - A custom path is only tilde-expanded and then passed to `dlopen`, which runs the library's static constructors in-process before the symbol check at `:451`. In effect, any `.dylib` path in Settings (or in a tampered `UserDefaults` plist) is arbitrary code execution inside the app, with the app's TCC grants.
  - There is no `realpath`, no check for an absolute path, no owner or world-writable check on the file or parent directories, and no Mach-O check.
  - A relative or bare name (`libmpv.2.dylib`) passes `fileExists` against the working directory, but `dlopen` then searches DYLD and default library paths.
  - The IINA and Homebrew paths are fixed and legitimate. `/opt/homebrew` is admin-group-writable by design, so it cannot be forbidden outright.
- **Safe Fix Plan:**
  - Add `MPVLibraryPathValidator.validate(_:) -> String?` that runs **before** `dlopen` for `.custom`. For the IINA and Homebrew candidates, run only the realpath, ownership and mode checks.
  - Require an absolute path. Resolve it with `realpath()` and use the resolved path from then on.
  - Require a regular file whose owner is root or the current user, and without `S_IWOTH` on the file or any parent directory.
  - Require the filename to match `libmpv*.dylib` and the first bytes to be an arm64 Mach-O (`0xFEEDFACF` / fat magic).
  - For `.custom` only, show a one-time "This runs native code" confirmation in Settings.
  - Leave the IINA bundle (`/Applications/IINA.app/…`) and the Homebrew (`/opt/homebrew/lib`, `/opt/homebrew/opt/mpv/lib`) candidates exactly as they are. Group-writable admin-owned is allowed for those two roots only.

### P4-08 — Low — Loader TOCTOU, leaked handle on missing-symbol failure, `dlerror` text discarded
- **File:Line:** `MultiLockOnSystemKit/MPVLibraryLoader.swift:390-401`, `:446-479`, `:325-326`, `:398-399`.
- **Problem:**
  - The cache key uses the canonical path, but `dlopen(path, …)` gets the original non-canonical `path`. A symlink swap between the check and `dlopen` is possible.
  - If `init` throws `missingSymbol`, the already-loaded `handle` is never `dlclose`d and never cached. Each re-probe leaks a handle, and the foreign constructors have already run.
  - The `dlerror` string is stored in `.openFailed` but `errorDescription` drops it, so the UI does not leak paths (good). Support also cannot see why loading failed.
- **Safe Fix Plan:**
  - Validate, then `dlopen(canonical, …)`.
  - On a throwing `init`, call `dlclose(handle)`.
  - Log the `dlerror` text with `Logger` at `.private` privacy and keep the UI text generic.

### P4-09 — Medium — Discovery and Gemini model fetches are unbounded
- **File:Line:**
  - `MultiLockOnSystem/EngineManager.swift:210-221` (discovery) and `:289-304` (Gemini).
  - `MultiLockOnSystemKit/RemoteServerProfile.swift:161`, `:170-198`.
  - `MultiLockOnSystem/EngineManager.swift:187-193`, which persists via `:238`.
- **Problem:**
  - `URLSession.shared.data(for:)` buffers the whole body, with no size cap.
  - `timeoutInterval = 8` is an idle timeout, not a total one. A server that drips a byte every few seconds holds the request, and its memory, indefinitely.
  - The shared session follows redirects with no delegate, so a `http→https` or cross-host redirect is never inspected. Whether Authorization survives a redirect is *verify*.
  - `parseDiscoveredModels` places no limit on model count or ID length. All of it is written to `UserDefaults` through the profile array, so a hostile `/v1/models` can bloat preferences and the UI.
  - The Gemini request timeout is unknown, because `GeminiModelCatalog` was not read. If it puts the key in `?key=`, the key also appears in the URL, and URL-bearing error text or logs could expose it (*verify*).
- **Safe Fix Plan:**
  - Use a small `BoundedHTTP` helper built on an ephemeral `URLSession` with `urlCache = nil`, `httpCookieStorage = nil`, `timeoutIntervalForResource = 15`, and a redirect delegate.
  - The delegate refuses redirects that change scheme or host (and always drops `Authorization` from the redirected request).
  - Stream with `bytes(for:)` and abort above 1 MB (discovery) or 2 MB (Gemini).
  - Cap the parsed list at 500 models and each ID at 200 characters.
  - Prefer the `x-goog-api-key` header over `?key=` if the Gemini helper uses the query form.
  - Behaviour is otherwise unchanged for local servers.

### P4-10 — Low — One API key is copied into several differently named variables
- **File:Line:** `MultiLockOnSystem/Stage2Runner.swift:186-191` (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `CUSTOM_VISION_API_KEY`) and `MultiLockOnSystem/LinePolishRunner.swift:179-182` (`TRANSLATION_QA_API_KEY`, `OPENAI_API_KEY`).
- **Problem:** the same secret appears under unrelated provider names. An OpenAI-style key is exposed under the Anthropic variable, and any SDK or child process that reads one of those names can send it to a different provider. This widens the leak surface for no feature benefit.
- **Safe Fix Plan:** export only the variable the chosen worker path reads, and confirm which in the worker. Remove `ANTHROPIC_API_KEY` unless an Anthropic-native client is used.

### P4-11 — Low — Swallowed failures and URL echoing
- **File:Line:**
  - `MultiLockOnSystem/EngineManager.swift:129`, `:153`, `:167`, `:180`: `try? secretStore.saveSecret`.
  - `MultiLockOnSystem/EngineManager.swift:178-181`: the removed token is held in the undo closure.
  - `MultiLockOnSystem/AppModel+Stage2AndQA.swift:111-112`: `try? Stage2Runner.secretEnvironment`.
  - `MultiLockOnSystemKit/RemoteServerProfile.swift:107-108`: `invalidURL(raw)`.
- **Problem:**
  - A failed Keychain write is silent, so a server the user thought was authenticated is queried without a token.
  - The removed token lives in memory inside the undo closure.
  - A missing escalation key is swallowed, so escalation silently does nothing.
  - `invalidURL` prints the raw string in the UI, including any `user:pass@` the user typed.
- **Safe Fix Plan:**
  - Return a Bool from the save helpers and show "Could not save token to Keychain".
  - Surface the escalation key error as a non-fatal warning.
  - Redact the userinfo before showing a URL.
  - Drop the token from the undo closure and re-read it on undo from a saved copy that is cleared after the undo window, or stop restoring it.

## Checked, no issue found
- The remote-profile path in `Stage2Runner.secretEnvironment`, `Stage25Runner.secretEnvironment` and `LinePolishRunner.secretEnvironment` returns **only** `REMOTE_LAN_API_KEY` for a remote server. A LAN-only call never receives `GEMINI_API_KEY` or `OPENAI_API_KEY` from those functions. The leak risks are the merged environment and the shared name, not these functions (P4-03).
- Remote tokens are stored only in Keychain, keyed `api-key.remote-server.<uuid>`. `RemoteServerProfile` never encodes the token, and `UserDefaults` holds no secrets.
- `testEngine` sends only `apiKeyPresent: Bool` to the worker. No key is placed in that payload.
- Secrets are not injected on the mock paths (`mockBatchResponses != nil`).
- Job, crop and stage directories come from `jobUID` (a UUID), so they cannot be traversed. Stage 2.5 builds no paths from worker data.
- `MPVDynamicLibrary` uses `RTLD_LOCAL` and caches by canonical path. `dlopen` errors are not shown in the UI. `mpv_free` and `Darwin.free` are used correctly, and `unsafeBitCast` is applied only to resolved symbols.
- The IINA and Homebrew paths are fixed constants, `readHomebrewCellarVersion` cannot index out of range, and the default timeouts and `http`/`https` scheme filter in discovery work for `127.0.0.1` and `192.168.x.x` servers. None of the fixes above change those.
- `preset.styleSampleFilenames` goes through `StyleSampleStorage.sampleFileURL`, which was not audited. Check that it has the same containment rules as P4-01.

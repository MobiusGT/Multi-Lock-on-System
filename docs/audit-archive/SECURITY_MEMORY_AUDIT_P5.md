# Security & Memory Audit — Pass 5

Scope: read-only review of six files in `worker/src/multi_lock_on_system_worker/`: `memory.py`, `rate_limit.py`, `protocol.py`, `stage25_enrich.py`, `stage35_qa.py`, `stage2_ocr.py`.

Not read: `contact_sheet.py`, `stage15_stt.py`, the worker main loop, and the Swift side. Findings that depend on them are marked *unverified*.

## Pass 5 — Python Worker Memory & Stage 2/2.5/3.5 Security

### P5-01 — High — `memory.py` does not release the models that actually pin unified memory
- **Location:** `memory.py:23-71` (whole function; `34-47` for the MLX branch)
- **Problem:**
  - `release_accelerator_memory` only runs `gc.collect()`, `mx.metal.clear_cache()` / `mx.clear_cache()` and `torch.mps.empty_cache()`.
  - It never clears `mlx_whisper.transcribe.ModelHolder` (`model`, `model_path`). That class-level singleton keeps Whisper weights strongly referenced, so `gc` and `clear_cache` cannot free them.
  - It never sets an MLX cache or memory limit (`mx.set_cache_limit` / `mx.set_memory_limit`). The Metal buffer pool therefore grows until the next explicit call.
  - It does nothing for `mlx_lm` / `mlx_vlm` / `transformers` module-level state. `mlx_lm` / `mlx_vlm` have no obvious global model cache, so that part is only an exposure if a caller keeps references.
  - If the Whisper stage runs in the same process as MOSS or a local VLM, the Pass 1 weights stay resident. Whisper large (about 3 GB), plus the VLM, plus MOSS can exceed the budget of a 32 GB machine that also holds the video and OCR crops.
  - There is no `try/except` around the cache calls. An exception in `metal_clear()` or `is_available()` inside a caller's `finally` masks the original error and skips the second GC pass.
  - `MemoryReleaseReport.released_any` (line 20) is always true because `gc_collected >= 0`, so the telemetry is misleading.
- **Safe Fix Plan:**
  - Inside the existing `sys.modules` guard, if `"mlx_whisper.transcribe"` is loaded, set `ModelHolder.model = None` and `ModelHolder.model_path = None`. This is import-free and a no-op otherwise.
  - Call `mx.set_cache_limit(<bytes>)` once. Use something like 2 GiB, or make it configurable per stage.
  - Run `gc.collect()`, then `clear_cache`, then `gc.collect()`.
  - Wrap each step in `try/except Exception`, and record failures in `actions`.
  - Make `released_any` reflect the cleared flags.

### P5-02 — Medium — Local `mlx_lm` model is reloaded on every batch and its frame is pinned by in-flight exceptions
- **Location:** `stage25_enrich.py:395-407` (also reached from `stage35_qa.py:313-321` through the import), release at `stage25_enrich.py:744-749` and `stage35_qa.py:389-394`
- **Problem:**
  - `load(model)` runs inside every `_call_local_mlx_or_ollama` call (once per batch) with no explicit `del` and no `release_accelerator_memory` between batches. Weights and Metal buffers churn until the stage-end `finally`.
  - If `generate` raises, the exception's `__traceback__` references the frame that still holds `mlx_model`. The outer `finally` calls `release_accelerator_memory` while that exception is still in flight, so `gc.collect()` cannot free the weights.
  - Stage 2 `MLXVLMProvider` (`stage2_ocr.py:503-533`) does this correctly: it sets `model = None` and runs `del model; del processor` inside `finally`.
  - The `except ImportError` at line 408 also catches `ImportError`s raised inside `generate`, which hides real failures behind a silent fallback to Ollama.
- **Safe Fix Plan:**
  - Mirror the Stage 2 pattern: initialise `mlx_model = tokenizer = None`, wrap the body in `try/finally`, and `del` both before release.
  - Load the model once per stage run, or call `release_accelerator_memory` after each batch.
  - Narrow the `ImportError` handler to the `from mlx_lm import ...` line only.

### P5-03 — High — Cloud env keys are forwarded to any payload `baseURL` (no scheme or host policy)
- **Location:**
  - `stage25_enrich.py:635-645`: `OPENAI_API_KEY` is sent to `cur_base_url`.
  - `stage35_qa.py:287-297`: `TRANSLATION_QA_API_KEY`, falling back to `OPENAI_API_KEY`, is sent to `cur_base_url`.
  - `stage2_ocr.py:394-399` and `420-431`: `ANTHROPIC_API_KEY` is preferred over `OPENAI_API_KEY` and `CUSTOM_VISION_API_KEY`. The key is chosen regardless of `base_url` and is sent as `x-api-key` to a base URL read from the payload.
  - `stage2_ocr.py:455-458`: the OpenAI SDK client gets the same global key plus a custom `base_url`.
- **Problem:**
  - Key selection ignores the destination.
  - A custom or LAN OpenAI-compatible URL receives the real OpenAI or Anthropic key. The Anthropic key can go to a non-Anthropic endpoint, because the vendor is chosen by `"claude" in model` or the URL.
  - Any scheme is accepted, including plain `http://`, and any host, including link-local metadata addresses. A mis-typed or imported baseURL therefore exfiltrates the cloud key plus the base64 contact sheets.
  - The Gemini paths (`stage25_enrich.py:314-321`, `stage35_qa.py:156-166`, `stage2_ocr.py:355-365`) correctly never take a baseURL.
- **Safe Fix Plan:**
  - Add one `resolve_api_key(engine, base_url)` helper.
  - Cloud env keys (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`) are used only when the host is the vendor's (`api.openai.com`, `api.anthropic.com`) and the scheme is `https`.
  - Any other host uses only a dedicated custom key (`CUSTOM_VISION_API_KEY`, `TRANSLATION_QA_API_KEY`, or a per-request key), or no key.
  - Allow `http://` only for loopback and RFC1918 / `.local` hosts. This keeps `127.0.0.1` and `192.168.x.x` servers working.
  - Reject userinfo in the URL.

### P5-04 — Medium — One global `REMOTE_LAN_API_KEY` is sent to every LAN server, including the fallback server
- **Location:**
  - Key reads: `stage2_ocr.py:712`, `stage25_enrich.py:655`, `stage35_qa.py:307`.
  - Fallback switch: `stage2_ocr.py:1061-1078`, `stage25_enrich.py:708-713`, `stage35_qa.py:362-367`.
- **Problem:**
  - Server A's bearer token is attached whenever the engine is `remoteLAN`, whatever `base_url` is.
  - If A is `remoteLAN` and the quota fallback is also `remoteLAN` with a different `fallbackBaseURL`, A's token goes to Server B.
  - `stage2_ocr.py:1075` also falls back to `active_config.base_url` when `fallbackBaseURL` is absent. A primary custom-cloud URL then gets the LAN token, or the reverse.
  - The env is process-global and read at call time, so there is no per-server isolation.
- **Safe Fix Plan:**
  - Carry the token per request: `lanAPIKey` and `fallbackLanAPIKey` in the IPC payload, or `REMOTE_LAN_API_KEY` / `REMOTE_LAN_API_KEY_FALLBACK` bound to a host.
  - Send a token only when the target host equals the host it was configured for.
  - Never inherit `base_url` across engines when switching to the fallback.

### P5-05 — Medium — Checkpoints can be reused across different content, and a corrupt-shaped checkpoint crashes the stage
- **Location:**
  - `rate_limit.py:182-188`: fingerprint comparison is skipped when either side is empty.
  - `stage2_ocr.py:826`, `928-933`: Stage 2's default fingerprint is `""`.
  - `stage25_enrich.py:585` and `stage35_qa.py:242`: the default fingerprint is only `engine:model:len:batches`.
  - `stage2_ocr.py:979-982`: `entry_out["id"]` on unvalidated JSON.
  - `stage25_enrich.py:675-678` and `733-740`: `mapping` is accepted as any dict, so `entry.get(...)` or `entry["romanized"]` can raise.
  - `stage35_qa.py:327-329`: any list is extended into the output.
- **Problem:**
  - A rerun in the same `outputDir` after the text, glossary, or model changes reuses stale OCR, translations, and QA, with no invalidation. This happens whenever the Swift caller does not pass `checkpointFingerprint`. *Swift caller unverified.*
  - `load_batch` only catches `OSError` and `JSONDecodeError`. A valid JSON file of the wrong shape (for example a list of strings) raises `TypeError`, `KeyError`, or `AttributeError`.
  - The result is a crash instead of a clean recompute.
- **Safe Fix Plan:**
  - Make the fingerprint a SHA-256 over inputs: cue ids, text or crop hashes, glossary, engine, model, language, and prompt version.
  - Make an empty fingerprint always mismatch, i.e. call `clear()`.
  - Validate cached shapes. Stage 2 needs a list of dicts with a string `id` matching the expected cue ids. Stage 2.5 needs `dict[str, dict[str, str]]`. Stage 3.5 needs a list of dicts with the expected keys.
  - Treat a bad shape as a cache miss.

### P5-06 — Medium — Style-sample and crop paths from IPC are read and uploaded without containment or size limits
- **Location:**
  - `stage2_ocr.py:296-306` (Gemini), `413` and `423-428` (Anthropic), `461-466` (OpenAI), `553-555` (Ollama), `718-720` (LAN): `Path(sample.image_path).read_bytes()` followed by base64 and upload.
  - `stage2_ocr.py:625-630`: PaddleOCR `crop_path`, local only.
  - Pass 5 did not review how `contact_sheet.py` loads `crop_path`. *Unverified.*
- **Problem:**
  - Only `is_file()` is checked. `../..` or an absolute path such as `~/.ssh/id_rsa` or a keychain export is read and sent as `image/png` to a cloud or custom VLM.
  - There is no extension or magic check, no max size, and no check that the path is inside the job directory.
  - `read_bytes()` of a huge file plus base64 (about 1.33x) also spikes RSS.
  - Risk is only realised if payloads can come from an untrusted project or job file. The threat model assumes Swift sends only its own paths.
- **Safe Fix Plan:**
  - Add a shared `safe_image_path(p, allowed_roots)` helper. It calls `Path.resolve(strict=True)`, requires `is_relative_to(job_dir or output_dir)`, and allows only `.png` / `.jpg` with a magic-byte check.
  - Enforce a size cap, for example 25 MB.
  - Apply the helper to `image_path`, `crop_path`, `style_reference_sheet_path`, and the equivalent fields in `contact_sheet.py`.

### P5-07 — Medium — Parse and schema errors inside the rate-limit guard are misclassified as 429 and re-billed
- **Location:**
  - `rate_limit.py:102-109` (substring match on `"429"`, `"rate limit"`, and similar) and `140-145` (`"daily"`, `"rpd"`, `"limit: 0"`).
  - Callers: `stage25_enrich.py:696-704` with `626-629` and `646`, and `stage35_qa.py:349-358` with `269-284`. The parse step is inside the guarded lambda.
- **Problem:**
  - `json.JSONDecodeError` text like `... line 1 column 429 (char 429)` contains `"429"`. The guard treats it as a 429 and retries the same paid LLM call up to 5 times.
  - If the response text or error mentions "daily", the scope becomes `daily` and the stage is paused with a false quota error.
  - Any message that merely contains `429` triggers the retry path.
- **Safe Fix Plan:**
  - Run `_parse_*` outside `execute_with_rate_limit_guard`, so the guard wraps only the network call.
  - In `classify_rate_limit_error`, trust `status_code` / `response.status_code` when present.
  - Only fall back to substring matching for non-HTTP exceptions, and exclude `JSONDecodeError`, `ValueError`, and the stage `*ProviderError` types.

### P5-08 — Medium — `Retry-After: inf` can put non-finite JSON on the NDJSON stream
- **Location:** `rate_limit.py:116-121`, `281-286`, `307-308`, with `protocol.py:115-116` and `143`.
- **Problem:**
  - `float("inf")` parses from the header, and `max(0.0, inf)` stays `inf`.
  - That value flows into `retry_after_seconds` and `DailyQuotaExhaustedError`, then into `emit_event`.
  - `json.dumps` defaults to `allow_nan=True` and writes `Infinity`, which is not valid JSON, so Swift's decoder fails and the pause event is lost or the stream breaks.
  - `fraction` is clamped but `retry_after_seconds` and the result dicts are not.
  - `float("nan")` is harmless here: `max(0.0, nan)` returns `0.0`.
- **Safe Fix Plan:**
  - Use `math.isfinite` when parsing `Retry-After`, and cap it, for example at 86400.
  - Add `allow_nan=False` in `emit_event`.
  - Sanitize non-finite floats before encoding.

### P5-09 — Medium — Stage 2.5 silently drops, overwrites, or mis-assigns segments
- **Location:** `stage25_enrich.py:277-304`, `255`
- **Problem:**
  - A missing `id` is replaced by `expected_ids[idx]`. `idx` counts skipped non-dict entries, so one omitted segment shifts every later translation onto the wrong line.
  - A duplicate `id` silently overwrites the earlier one (line 300).
  - Segments the model omitted are simply absent, and the partial batch is checkpointed as complete (line 730), so a resume never retries it.
  - STT text is placed unescaped in the prompt (`- id=... | text`). Newlines in STT or OCR text can inject fake `- id=` lines or instructions. The impact is limited to wrong or mis-keyed output.
- **Safe Fix Plan:**
  - Require an explicit string `id`, with no positional fallback.
  - Reject duplicate ids.
  - If any expected id is missing, raise `Stage25ProviderError` so the batch is retried and not checkpointed. Alternatively, checkpoint only the ids that were returned and re-request the rest.
  - Collapse newlines in segment text (or pass segments as a JSON array) when building the prompt.

### P5-10 — Low — NaN or Infinity `confidence` becomes 1.0 and bypasses escalation
- **Location:** `stage2_ocr.py:190-192`, `226`, `897`
- **Problem:**
  - `json.loads` accepts `NaN` / `Infinity`.
  - `max(0.0, min(1.0, nan))` returns `1.0`, so the cue looks fully confident and never reaches the low-confidence escalation at line 1098.
  - A NaN `stage1_confidence` from IPC passes `qualifies_for_bitmap_fast_path` because `nan < 0.94` is `False`.
- **Safe Fix Plan:**
  - Use `math.isfinite(...)` and reject the cue with `SchemaValidationError`.
  - In the fast-path check, require `cue.stage1_confidence >= MIN` (a NaN-safe comparison) or a finite check.

### P5-11 — Low — Missing total timeouts and unbounded response bodies
- **Location:**
  - No timeout on the Gemini clients: `stage25_enrich.py:321-326`, `stage35_qa.py:166-172`, `stage2_ocr.py:365-371`.
  - The `httpx.post(..., timeout=N)` calls at `stage25_enrich.py:365`, `stage2_ocr.py:431`, `563`, `581`, `728`, `747` set per-phase timeouts, not a wall-clock limit.
  - `resp.json()` and `resp.text` read the full body.
  - `stage2_ocr.py:458`: the OpenAI SDK client uses SDK defaults (timeout, retries, redirect handling), which were not checked.
- **Problem:**
  - A slow-drip or hung LAN or Gemini server can block the worker indefinitely.
  - A large response is buffered fully in RAM.
  - `genai.Client` is created per call and never closed.
- **Safe Fix Plan:**
  - Set `types.HttpOptions(timeout=...)` for Gemini.
  - Use `httpx.Timeout(connect=10, read=120, write=60, pool=10)` and stream with a body cap, for example 8 MB.
  - Pass `follow_redirects=False` explicitly, and for the OpenAI SDK pass `http_client=httpx.Client(follow_redirects=False)`.
  - Reuse one client per stage.

### P5-12 — Low — Predictable `/tmp` defaults and fixed `.tmp` names in checkpoint writes
- **Location:**
  - Defaults: `stage2_ocr.py:825`, `stage25_enrich.py:484`, `stage35_qa.py:203` (`/tmp/mlos-stage*`).
  - Writes and deletes: `rate_limit.py:148-152` and `190-196`, and the copies at `stage25_enrich.py:66-70` and `stage35_qa.py:41-45`.
- **Problem:**
  - If `outputDir` is omitted, a local attacker can pre-create `/tmp/mlos-stageN` as a symlink, or plant `checkpoint.json.tmp` / `batches` as symlinks.
  - `write_text` follows symlinks and overwrites the target. `clear()` unlinks `batch_*.json` through a symlinked `batches/`.
  - The `.tmp` name is fixed, so concurrent runs can corrupt each other.
  - Exploitation needs a hostile local user.
- **Safe Fix Plan:**
  - Require `outputDir` and reject a missing value, or default under `~/Library/Caches/<bundle>` with mode `0700`.
  - Write with `tempfile.NamedTemporaryFile(dir=..., delete=False)` and `os.replace`.
  - Reject symlinked stage dirs with `Path.is_symlink()`.
  - Have the Stage 2.5 and 3.5 copies call the one shared helper.

### P5-13 — Low — Error strings can carry secrets or untrusted server text into events
- **Location:**
  - `rate_limit.py:136` and `303` (`detail=info.detail`, the full exception text).
  - `stage25_enrich.py:369` and `448` (`resp.text` as the exception message).
  - `stage25_enrich.py:344-350`, `stage35_qa.py` via `base_url`, and `stage2_ocr.py:420` (URLs built from the payload).
- **Problem:**
  - A baseURL containing userinfo or `?key=` would appear in `httpx` exception text.
  - The 429 body comes from the server and can be large.
  - These strings reach the `message` field and logs. Where they are emitted (worker main) was not reviewed.
- **Safe Fix Plan:**
  - Add a `redact(text)` helper. It masks `sk-…`, `AIza…`, `Bearer …`, `x-api-key`, and URL userinfo and query strings.
  - Truncate to about 500 characters.
  - Apply it in the `emit_event` message / `error_code` path and before storing `detail`.

## Checked, no issue found
- `httpx.post` here uses the default `follow_redirects=False`, so `Authorization` is not replayed across redirects on those paths.
- `rate_limit.py` retries are bounded: at most 5 attempts per call and a wait cap (`max_total_wait_seconds`, default 120 s). Stage 2 schema retries are bounded by `max_retries`.
- Gemini calls never take a `baseURL`, so `GEMINI_API_KEY` cannot reach a LAN or custom host. `DEEPL_API_KEY` goes only to fixed `api(-free).deepl.com` over HTTPS.
- Local Ollama / llama.cpp paths (`stage25_enrich.py:386-394`, `stage2_ocr.py:536-598`) send no `Authorization` header.
- The Stage 2 MLX VLM provider releases its model in `finally` with an explicit `del` (`stage2_ocr.py:530-533`). PaddleOCR deletes the `RapidOCR` instance in `finally` (`646-648`). The Stage 2 orchestrator releases accelerator memory in `finally` (`1169-1172`).
- No base64 or PIL accumulation across the cue loop in the code read. Per-batch images are locals, and only paths and small result dicts persist: `sheet_paths`, `outputs_by_id`. The `MockSequenceProvider.calls` list is test-only. Contact-sheet internals were not reviewed.
- Stage 2 validation rejects duplicate and missing labels and bad types, and ignores extra ids (`stage2_ocr.py:135-136`, `209-214`). Stage 3.5 de-duplicates `cue_id` and drops unknown ids and no-op suggestions (`stage35_qa.py:121-132`).
- `protocol.py` input validation is sound: version, `requestID`, and a command allowlist (`35-67`). Event `fraction` is clamped.
- `rate_limit.py` checkpoint indices come from a `batch_NNN` glob with an `isdigit` check. `load_batch` safely handles `OSError` and `JSONDecodeError`. Writes are atomic through `os.replace`.

## Pass 3 — Python Worker Security, Parsers & Memory

Scope: read-only review of the 6 listed files under `worker/src/multi_lock_on_system_worker/`. Line numbers refer to the current tree. No code was changed or executed.

| ID | Severity | Area |
|---|---|---|
| P3-01 | High | PGS ODS width×height allocation bomb |
| P3-02 | High | VobSub in MKV: unbounded `zlib.decompress` |
| P3-03 | High | `trust_remote_code=True` on user-editable repo strings |
| P3-04 | High | DVD SPU pixel lists: tiny SPU allocates a huge list, all retained |
| P3-05 | Medium | MKV parser reads the whole file and buffers the wrong track |
| P3-06 | Medium | EBML `_read_uint_be` has no length cap |
| P3-07 | Medium | `.idx` filepos reuse gives quadratic slicing |
| P3-08 | Medium | PGS cues keep full RGBA images in RAM |
| P3-09 | Medium | Env API key sent to arbitrary `baseURL` |
| P3-10 | Medium | Unbounded audio and numeric payload sizing |
| P3-11 | Medium | MOSS/HF model reload per chunk; cleanup runs while traceback pins the model |
| P3-12 | Medium | Quadratic regex backtracking (ReDoS) on untrusted text |
| P3-13 | Low | Non-finite or huge JSON numbers crash the stage |
| P3-14 | Low | CJK/Kana guard has script gaps |
| P3-15 | Low | `anime-whisper` guardrail is name-based only |
| P3-16 | Low | Worker safety net skips accelerator release |
| P3-17 | Low | Predictable `/tmp` defaults; `whisper-cli` has no timeout |

---

### P3-01 — High — PGS object dimensions allocate up to ~4 GB per ODS
- **Location:** `pgs_bitmap.py:480-501`, `:102`, `:166`, `:271-273`
- **Problem:** ODS `width` and `height` are 16-bit fields taken straight from the file. `decode_pgs_rle` allocates `bytearray(width*height)` (up to 65535² ≈ 4.3 GB) regardless of how much RLE data exists. `bytes(out)` then copies it, doubling the peak. `_render_pgs_object_rgba` would build a full-size RGBA image plus a Python list of tuples, which is tens of GB. A ~100-byte ODS in a hostile `.sup` is enough to get the worker OOM-killed. Objects are also keyed by 16-bit `obj_id` and only cleared at epoch start.
- **Safe Fix Plan:**
  - Reject or skip an ODS when `w*h > 1920*1080*2`, or when `w > 4096` or `h > 4096`.
  - Optionally require `w*h <= 4096 * len(rle)`.
  - Return `bytes(out)` as `out` without the extra copy.
  - Build the image with `Image.frombytes("P", ...)` plus a palette instead of `putdata` on a list.
  - Cap the total decoded bytes held in `objects`.

### P3-02 — High — Unbounded `zlib.decompress` on Matroska `S_VOBSUB` blocks
- **Location:** `dvd_bitmap.py:751`, `:759`
- **Problem:** Both the algo=0 path and the "auto-detect `0x78`" path call `zlib.decompress(payload)` with no output limit. A 1 MB block can expand to about 1 GB, and every block is appended to `raw_blocks`. A DVD SPU is at most 65535 bytes, so anything larger is invalid.
- **Safe Fix Plan:**
  - Replace both calls with `d = zlib.decompressobj(); out = d.decompress(data, 65536 + 1)`.
  - Drop the block if `d.unconsumed_tail` is non-empty or `len(out) > 65535`.
  - Also stop collecting blocks once a total-bytes budget (e.g. 256 MB) is exceeded.

### P3-03 — High — `trust_remote_code=True` with attacker- or user-controlled repo IDs
- **Location:** `stage15_stt.py:959-964` (Qwen3-ASR), `:1043-1048` (MOSS), `:1314` and `:1689` (`mossModel` passed straight in), `:176` and `:218` (`requires_trust_remote_code` is declared but never enforced)
- **Problem:**
  - `_call_qwen3_asr_hf` runs for any model string containing `qwen3-asr`.
  - `_call_moss_diarize_hf` runs for any `mossModel` string, because Pass 2 does no family check at all.
  - Both hard-code `trust_remote_code=True` and use unpinned revisions.
  - A shared project or preset that edits the HF repo string therefore gives arbitrary Python execution as the user. Local directories hit the same path.
- **Safe Fix Plan:**
  - Add an allowlist `{QWEN3_ASR_ANIME_REPO, MOSS_DIARIZE_REPO}`.
  - Raise `Stage15ProviderError` for any other repo when remote code is required.
  - Pass `trust_remote_code=model in ALLOWLIST` and a pinned `revision=<commit SHA>`.
  - Optionally add an explicit `allowCustomRemoteCode` opt-in from the Swift UI with a warning.

### P3-04 — High — DVD SPU allocates a 1920×1080 list per SPU and retains all of them
- **Location:** `dvd_bitmap.py:416-421`, `:65`; retention at `:1118`, `:1166`, `:1225`, `:1228`
- **Problem:**
  - `pixels = [0] * (width*height)` is allocated before any RLE data is validated. The size check only caps the area at 1920×1080 (≈16 MB per list).
  - An SPU only needs about 30 bytes to claim that area. A ~10 MB `.sub`, `.vob` or MKV can therefore request hundreds of GB.
  - Even legitimate typeset-heavy discs hold hundreds of MB or more, because all `DecodedSPU` objects stay alive until the render loop at `:1233`.
- **Safe Fix Plan:**
  - Use `bytearray(width*height)` (1 byte per pixel).
  - Reject the SPU when `top_offset`/`bottom_offset` leave less than about 2 bytes of RLE data per row.
  - Render each SPU to PNG as it is decoded (generator), or cap the total retained pixel bytes. Fail with `DVDBitmapError` beyond the cap.

### P3-05 — Medium — MKV parser reads the whole file, and falls back to track 1 (video)
- **Location:** `dvd_bitmap.py:720`, `:810-811`, `:744`, `:770`; same whole-file pattern at `:1026`, `:1138`, `:1208`
- **Problem:**
  - `Path.read_bytes()` loads the entire file. The suffix `.mkv` is enough to route a 30–50 GB remux here, which exceeds 32 GB.
  - Line 810 selects the first track when no `S_VOBSUB` track exists, which is normally the video track. Every video frame is then copied with `bytes(mv[...])` into `raw_blocks`.
  - VOB and `.sub` files are also fully read (up to 1 GB per VOB).
- **Safe Fix Plan:**
  - Use `mmap.mmap(f.fileno(), 0, access=ACCESS_READ)` plus `memoryview`.
  - Change the track condition to `t_codec == "S_VOBSUB"` only. If none is found, raise `DVDBitmapError("no S_VOBSUB track")`.
  - Skip blocks larger than 65 KB.
  - For VOBs, scan in streamed windows (carry over the last 64 KB) instead of one `read_bytes()`.

### P3-06 — Medium — `_read_uint_be` has no length cap (CPU hang)
- **Location:** `dvd_bitmap.py:664-668`; callers at `:779`, `:793`, `:807`, `:819`, `:829`
- **Problem:** An element such as TimestampScale or Timestamp can declare a multi-GB size. The Python byte loop shifts a growing big-int, which is quadratic, so the worker hangs for minutes or hours.
- **Safe Fix Plan:** Clamp the element size, e.g. `if end - start > 8: return 0` (or read only the first 8 bytes).

### P3-07 — Medium — Quadratic slicing from non-monotonic `.idx` filepos
- **Location:** `dvd_bitmap.py:1150-1158`
- **Problem:**
  - If `end_off <= start_off`, the slice runs to `len(sub_bytes)`.
  - An `.idx` with many entries at the same or decreasing filepos copies and scans up to the entire `.sub` per entry. 100k entries × 100 MB is effectively a hang.
  - The `extract_spus_from_mpeg2_ps(...)` fallback call at `:1158` doubles the scan.
- **Safe Fix Plan:**
  - Clamp each slice to `start_off + 262144`.
  - Use `memoryview` or mmap to avoid copies.
  - Cap `len(entries)`, e.g. to 200k.

### P3-08 — Medium — PGS keeps every cue's RGBA image until parsing ends
- **Location:** `pgs_bitmap.py:374`, `:381-392`, `:332`, `:554-562`
- **Problem:** `finished_cues` holds full RGBA canvases for the whole file. Full-frame typeset or karaoke discs are about 8 MB per cue, so 3k cues is about 24 GB. Together with P3-01, `canvas = Image.new(..., comp_w, comp_h)` can also be huge, because `ox` and `oy` are 16-bit.
- **Safe Fix Plan:**
  - Clamp `comp_w`/`comp_h` to the frame size, or skip compositing beyond 4096².
  - Convert cue images to mode `"P"`/`"LA"`, or stream them: invoke an `on_cue` callback that writes the PNG at `_close_active_cues` time and drops the image.

### P3-09 — Medium — Env API key is sent to a user-supplied `baseURL`
- **Location:** `stage15_stt.py:1509-1519` (`cloudSTT`, non-Gemini), `:1266-1275` (tie-breaker), `:1175-1177`; `line_polish.py:226-240`
- **Problem:**
  - `OPENAI_API_KEY` / `TRANSLATION_QA_API_KEY` are attached as `Authorization: Bearer` to whatever `baseURL`, `fallbackBaseURL` or `tieBreakerBaseURL` the payload carries. There is no scheme or host check.
  - A modified preset therefore exfiltrates the OpenAI key to a third-party host, and `http://` sends it in cleartext.
  - `httpx` does not follow redirects by default, which is good, but nothing else restricts the target.
- **Safe Fix Plan:**
  - Add `validate_base_url()`: scheme must be `http` or `https`, and `http` is allowed only for loopback or private/LAN hosts.
  - Send `OPENAI_API_KEY` only when the host is `api.openai.com` (or the URL is empty). For custom hosts, require a dedicated key variable (`REMOTE_LAN_API_KEY`).
  - Never reuse the OpenAI key for custom hosts.

### P3-10 — Medium — Unbounded audio buffers and numeric payload sizing
- **Location:** `stage15_stt.py:673-683`, `:763-771`, `:1300-1303`
- **Problem:**
  - `segment_audio_with_vad` calls `readframes(total_frames)`, then makes int16 → float64 mean → int16 → float32 copies of the entire file. A multi-hour 48 kHz stereo WAV needs several GB to tens of GB.
  - `silencePaddingSeconds` is unclamped: `1e6` becomes `np.zeros(16e9)`, about 32 GB, and is concatenated per segment.
  - `chunkDurationSeconds` has no upper bound.
- **Safe Fix Plan:**
  - Clamp `pad_sec` to `[0, 2]` and `chunk_seconds` to `[10, 600]`.
  - Reject WAVs whose decoded size is over, say, 2 GB, or stream the VAD through `wf.readframes(window)` with an incremental RMS pass.
  - Use `samples.astype(np.float32).mean(axis=1)` to avoid the float64 intermediate.

### P3-11 — Medium — Model reloaded per MOSS chunk; cleanup runs while the traceback pins the model
- **Location:** `stage15_stt.py:1043-1050`, `:874-884`, `:959-973`, `:1610-1615`, `:1696-1701`
- **Problem:**
  - `_call_moss_diarize_hf` calls `from_pretrained` for every 120 s chunk. There is no `del` or `empty_cache` between chunks, so the MPS caching allocator fragments and a long episode can exceed 32 GB.
  - The `.to(device)` after a CPU load temporarily holds 2× the weights.
  - When a `_call_*` function raises, the traceback keeps `hf_model`/`asr`/`processor` alive while the outer `finally` runs `release_accelerator_memory`. The `gc.collect` / cache clear therefore cannot free them.
  - Pass 2 only runs after Pass 1 returned normally, so the Pass 1 → Pass 2 handoff itself is clean on the success path.
- **Safe Fix Plan:**
  - Load MOSS once per Pass 2 and reuse it across chunks, or expose `load → loop → finally: del model; release`.
  - Wrap each `_call_*` body in `try/finally` with `del hf_model, asr, processor, inputs, generated`, then call `release_accelerator_memory` after the frame is gone.
  - Use `from_pretrained(..., low_cpu_mem_usage=True)`.

### P3-12 — Medium — Quadratic regex backtracking (ReDoS) on untrusted text
- **Location:** `stage15_stt.py:89`, `stt_reconcile.py:16`, `line_polish.py:24` (JSON fence); `stage15_stt.py:90` (`\[{2,}(S\d+)\]`) and `:92-95` (`_MOSS_TURN_RE`)
- **Problem:**
  - `^```(?:json)?\s*(.*?)\s*```$` with DOTALL goes O(n²) on a long whitespace run that is not closed by ```` ``` ````.
  - `\[{2,}(S\d+)\]` is O(n²) on a long run of `[`.
  - In `_MOSS_TURN_RE`, `(.*?)` re-evaluates `\s*$` and `\s*\[` at every position, so long whitespace runs are also quadratic.
  - Local MOSS output is capped at 2048 tokens. Remote LAN, cloud and LLM responses are not.
- **Safe Fix Plan:**
  - Cap input length before regex use, e.g. `text[:200_000]`.
  - Replace the fence regex with string ops: `s.startswith("```")`, drop the first line, `rstrip().removesuffix("```")`.
  - Use `\[{2,64}` and `\[\[+`-style bounded quantifiers.
  - Collapse whitespace runs (`re.sub(r"\s{2,}", " ", t)`) before `_MOSS_TURN_RE`, or parse MOSS lines with a linear scanner.

### P3-13 — Low — Non-finite or oversized JSON numbers crash the stage instead of being skipped
- **Location:** `stage15_stt.py:359-361`, `:367-372`, `:622`; `stt_reconcile.py:139`; unbounded text at `stage15_stt.py:394` (feeds `SequenceMatcher` at `:588` and `stt_reconcile.py:188`, `:244`, `:315`)
- **Problem:**
  - `json.loads` accepts `Infinity` and `1e999`. `int(round(inf))` then raises `OverflowError`, which is not caught.
  - A timestamp string with more than 4300 digits (`int()` limit), or a `float(parsed["duration"])` on a non-numeric string, raises uncaught `ValueError`.
  - `int(m.group(1))` on an `S<digits>` token raises the same way.
  - Any of these aborts the whole stage as `internal_error`.
  - Very long `text` values make `SequenceMatcher` quadratic.
- **Safe Fix Plan:**
  - Wrap the numeric coercion in `try/except (ValueError, OverflowError)` and use `math.isfinite`.
  - Cap hours/ms to a sane range (e.g. 100 h).
  - Truncate segment text to about 2000 chars in `normalize_stt_segments`.
  - Limit speaker tokens to `S\d{1,4}`.

### P3-14 — Low — Latin-only guard misses some CJK/Kana scripts
- **Location:** `line_polish.py:29-32`
- **Problem:** The set omits Bopomofo (U+3100–312F), CJK Radicals (2E80–2FDF), Enclosed CJK (3200–32FF), CJK Compatibility (3300–33FF), CJK Ext. B+ (U+20000–2FA1F), Kana Supplement (1B000–1B16F), Halfwidth Hangul (FFA0–FFDC) and Hangul Jamo Ext. A/B. A model (or prompt injection via `originalCC`) can emit these and pass validation.
- **Safe Fix Plan:** Add the missing ranges, or flip to an allowlist check: reject any char with `ord > 0x024F` outside general punctuation (U+2000–206F), and fold in `unicodedata.normalize("NFKC")` first.

### P3-15 — Low — `anime-whisper` prompt guardrail relies on a model-name substring
- **Location:** `stage15_stt.py:115`, `:257-260`, `:809`, `:847`
- **Problem:**
  - `sanitize_initial_prompt` and the `assert`s only trigger when `"anime-whisper"` appears in the model string.
  - Every reachable path (mlx, transformers, openai-compatible STT) goes through `sanitize_initial_prompt`, so no direct bypass was found.
  - A local path or alias (`/models/aw-ct2`, a renamed LAN deployment such as `whisper-1`) silently receives the glossary prompt.
  - The `assert` is removed under `python -O`, though `sanitize_initial_prompt` already returns `None`.
- **Safe Fix Plan:**
  - Pass an explicit `family` (from Swift's `ASRModelCapabilities`) in the payload and honour it in `resolve_model_guardrails`.
  - Replace `assert` with `if ...: raise Stage15ProviderError`.
  - Also read the model's config `_name_or_path` after loading, for local directories.

### P3-16 — Low — Worker safety net doesn't release accelerator memory
- **Location:** `main.py:691-701`
- **Problem:**
  - An unexpected exception (including `MemoryError`) during a local-model stage is reported as `internal_error`, but the long-lived worker never calls `release_accelerator_memory`.
  - Stages whose `finally` only covers selected engines leave MPS/MLX cache resident for the next request.
  - `str(exc)` also forwards raw exception text to IPC (no secrets were found in these files).
- **Safe Fix Plan:** In that `except`, add `try: release_accelerator_memory("internal_error") except Exception: pass`. Optionally truncate `message` to 500 chars.

### P3-17 — Low — Predictable `/tmp` defaults; `whisper-cli` has no timeout
- **Location:** `pgs_bitmap.py:543`, `dvd_bitmap.py:1110`, `stage15_stt.py:1297`, `:1117`
- **Problem:**
  - A missing `outputDir` falls back to fixed `/tmp/mlos-*` paths, so another local user could pre-create the directory or a symlink there.
  - `subprocess.run(whisper-cli ...)` has no `timeout` and can hang the worker indefinitely.
  - Crop filenames are fixed `cue_%04d.png`, so there is no traversal through filenames.
- **Safe Fix Plan:**
  - Require `outputDir` (raise if absent), or use `tempfile.mkdtemp(prefix="mlos-")`.
  - Add `timeout=` (e.g. 3× the audio duration) to `subprocess.run`, and catch `TimeoutExpired`.

---

### Checked, no issue found
- **Parser loop safety:** `decode_pgs_rle`, `decode_rle_field`, `_iter_ebml_children`, the SPU control-sequence loop (guarded by `visited`) and MPEG-PS reassembly all advance on every iteration and are bounded by input length. There are no infinite loops, and the SPU reassembly buffer is capped at about 64 KB per stream. Output crop names are fixed (`cue_NNNN.png`), so there is no path traversal.
- **IFO parsing:** `parse_vts_ifo` bounds-checks every offset (PGCIT, PGC and CLUT reads, stream counts capped at 8 and 32).
- **Secrets and prompt injection:** No API key reaches exception text or NDJSON output in these files (keys travel in headers only, with no tracebacks emitted). In the tie-breaker and `line_polish`, LLM output is parsed with `json.loads`. Tie-breaker winners are restricted to `{primary, moss}` and the text comes only from known candidates, so injected ASR text cannot alter the output string.
- **Pass 1 → Pass 2 handoff (in these files):** Pass 1 release runs in a `finally` before MOSS starts. MOSS release is in its own `finally`. The `anime-whisper` prompt is `None` on every `initial_prompt` path (mlx, transformers, openai-compatible).
  - Not verifiable here: `mlx_whisper` keeps its loaded model in a module-level `ModelHolder`, so confirm in `memory.py` (out of scope) that it is cleared.
- **HTTP client scope:** `httpx.post` does not follow redirects and uses a 300 s timeout. `line_polish` Latin-only validation runs on `text`, `tone` and `note`, with a corrective retry. Aside from P3-09, no other SSRF exposure exists in these 6 files.

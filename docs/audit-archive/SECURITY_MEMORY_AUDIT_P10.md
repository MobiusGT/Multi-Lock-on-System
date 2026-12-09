## Pass 10 — Remaining Worker Modules, Dependencies & Build Packaging Audit

Scope (read-only): `worker/src/multi_lock_on_system_worker/{prompts,telemetry}.py` (only non-excluded modules besides `__init__.py`), `worker/pyproject.toml`, `build.sh`, `Info.plist.in`, `tools/selftest.sh`. No builds, tests, or scripts were run. `uv.lock` was not read, so findings about pinning assume resolution happens at `uv sync` time.

---

### P10-01 — Medium — `tools/selftest.sh:5-7` — Predictable `/tmp` store path (symlink clobber / cross-run races)
**Problem:** The store is a fixed, world-guessable path, `/tmp/MultiLockOnSystem-self.store`, plus `-shm` and `-wal` siblings. Another local user or process can pre-create these as symlinks. `rm -f` removes only the link, but the app and SQLite then open the planted path and write through it, which can overwrite a user-owned file. Concurrent runs also share one store. The script uses `set -u` without `-e` or `pipefail`. Line 7 is the last command, so its exit code is the script's, but a failed `rm` is silently ignored.
**Safe Fix Plan:**
- Use `store_dir=$(mktemp -d "${TMPDIR:-/tmp}/mlos-selftest.XXXXXX")`, then `store="$store_dir/self.store"`. Add `trap 'rm -rf "$store_dir"' EXIT`.
- Use `set -euo pipefail`, except around the final app invocation, whose exit status you capture and return.
- Keep `APP_STORE` as the injection point. No change to the app is needed.

### P10-02 — Medium — `tools/selftest.sh:7` — Self-test runs the installed `~/Applications` copy, not the fresh build
**Problem:** The script hardcodes `$HOME/Applications/Multi Lock-on System.app`. If `build.sh` failed or was skipped, a stale or tampered binary is tested and "passes". Nothing verifies the signature or architecture before launch.
**Safe Fix Plan:**
- Accept an optional `$1` app path, defaulting to the current one.
- Before running, check `[[ -x "$exe" ]]` and run `codesign --verify --strict "$app"`.
- Fail loudly if either check fails.

### P10-03 — Medium — `build.sh:110-111` — Code-signing errors masked; ad-hoc fallback; no hardened runtime
**Problem:** `codesign ... | grep -v ... || true` swallows signing failures. `pipefail` turns a failure into a nonzero status, which `|| true` then discards, so a half-signed or unsigned app is still reported as "installed (signed: …)".
- Line 28 silently falls back to ad-hoc (`-`), and line 26 picks the first "Apple Development" identity, which is nondeterministic across keychains.
- There is no `--options runtime`, no `--timestamp`, and no entitlements file.
- Hardened runtime (needed for notarization or distribution) would block loading the Homebrew or IINA `libmpv` dylibs, because library validation rejects dylibs signed by a different team. A distribution build will need `com.apple.security.cs.disable-library-validation`, and nothing here prepares for it.
**Safe Fix Plan:**
- Capture codesign's exit status explicitly. Run `codesign --force --sign "$identity" "$app"` and filter only its output text.
- After signing, run `codesign --verify --strict --verbose=2 "$app"` and fail on error. Print a clear "ad-hoc signed" warning when `identity == -`.
- Add an opt-in `--release` flag using `--options runtime --timestamp --entitlements Resources/MLOS.entitlements`. The entitlements file should contain only `disable-library-validation` and network client. Leave the default dev path as is, so Homebrew and IINA `libmpv` keep working.
- Do not add `--deep`.

### P10-04 — Medium — `build.sh:49-54` — No `LC_RPATH` or dynamic-library audit of the shipped binary
**Problem:** The script enforces arm64-only via `lipo -archs` (good). It never inspects `otool -L` or `otool -l` for `LC_RPATH`. If the SwiftPM build embeds absolute rpaths such as `$HOME/Library/Developer/MultiLockOnSystem/build/...` or `/opt/homebrew/lib`, the binary's search path for dylibs includes user-writable or build-tree directories (dylib planting). `libmpv` should be resolved only from known locations (`/opt/homebrew/lib`, IINA's bundled frameworks).
**Safe Fix Plan:**
- Add a post-copy check: list `LC_RPATH` entries via `otool -l "$app/Contents/MacOS/$target_name"`, and fail if any rpath points under `$scratch`, `$HOME`, or `/tmp`.
- Allow only `/opt/homebrew/lib`, `/Applications/IINA.app/Contents/Frameworks`, and `@executable_path/../Frameworks`.
- Use `install_name_tool -delete_rpath` on offenders before signing. Do not remove the Homebrew or IINA entries.

### P10-05 — Medium — `Info.plist.in:3-18` — Missing `NSLocalNetworkUsageDescription` (LAN 192.168.x.x servers)
**Problem:** The app talks to LAN servers (192.168.x.x), but the plist has no `NSLocalNetworkUsageDescription`. On macOS 15 and later, local-network access triggers a privacy prompt, and without a purpose string the prompt has no explanation or may be denied silently. That would look like random connection failures on LAN servers. The plist also has no `NSAppTransportSecurity` block at all. `NSAllowsArbitraryLoads` is correctly absent (good), but cleartext `http://` to hostnames such as `nas.local` or an unqualified host depends on ATS defaults. Apple exempts IP literals, `.local` names, and unqualified hosts, so this is not an outright break, only an undeclared dependency.
**Safe Fix Plan:**
- Add `<key>NSLocalNetworkUsageDescription</key><string>Connects to media servers on your local network (e.g. 192.168.x.x) to fetch video and subtitles.</string>`.
- Add `<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>`.
- Do NOT add `NSAllowsArbitraryLoads`. Loopback (127.0.0.1) and LAN addresses stay covered, and cloud endpoints (Gemini/OpenAI) stay HTTPS-only.
- If Bonjour discovery is used, also add `NSBonjourServices`.

### P10-06 — Medium — `worker/pyproject.toml:10-17, 23-47` — Entirely open-ended (`>=`) specifiers on the MLX/torch/transformers stack
**Problem:**
- Every dependency uses only a lower bound, including `mlx-whisper>=0.4.0`, `mlx-vlm>=0.1.20`, `torch>=2.5.0`, `transformers>=4.48.0`, `accelerate>=1.2.0`, `numpy>=1.26.0`, `openai>=1.50.0` and `google-genai>=1.0.0`.
- A fresh resolve can jump across major versions. Likely breakage: numpy 1.x to 2.x versus `rapidocr-onnxruntime`'s opencv/onnxruntime pins, `transformers` 4.x to 5.x versus `mlx-vlm`/`mlx-whisper` internals, and a torch version with no wheel for your Python.
- `requires-python = ">=3.11"` has no upper bound. uv may select a newer Python (3.13/3.14) for which `mlx`, `torch` or onnxruntime arm64 wheels lag, forcing a source build, which is both a build-from-source and a supply-chain risk.
- The extras `audio`, `audio-hf` and `mlx-vlm` can be installed together. `mlx-vlm` and `transformers` pull overlapping and possibly incompatible ranges, and the pyproject declares no `[tool.uv] conflicts`.
- The build requirement `hatchling>=1.25.0` is also unbounded.
**Safe Fix Plan:**
- Add compatible-release caps, for example `numpy>=1.26,<3`, `transformers>=4.48,<5`, `torch>=2.5,<3`, `openai>=1.50,<3`, `google-genai>=1.0,<2`, `mlx-whisper>=0.4,<1`, and `mlx-vlm>=0.1.20,<1`. Adjust the caps to the currently locked versions.
- Set `requires-python = ">=3.11,<3.14"` (or the highest version verified on arm64).
- Add `[tool.uv] conflicts = [[{extra="audio-hf"},{extra="mlx-vlm"}]]` if they genuinely cannot co-resolve.
- Always install with `uv sync --frozen --no-dev`. Add `[tool.uv] required-environments = ["sys_platform == 'darwin' and platform_machine == 'arm64'"]`, which also keeps resolution arm64-only.
- Cap `hatchling>=1.25,<2`.

### P10-07 — Medium — `worker/pyproject.toml:32-34` — `haas-mlx` is an obscure, unverified package name (dependency-confusion / typosquat risk)
**Problem:** `haas-mlx>=0.1.0` comes from the default index and has no source pin and no `[tool.uv.sources]` entry. If the name does not map to the intended project, or the maintainer is unknown or the package is abandoned, anyone who registers or takes over the name controls code executed inside the worker, which holds API keys. With only a lower bound, any later release is accepted.
**Safe Fix Plan:**
- Verify the package owner on PyPI. Pin it exactly (`==x.y.z`) and keep it hashed in `uv.lock`.
- If it is a git dependency, pin to a full commit SHA in `[tool.uv.sources]`. Never use a branch or tag.
- Keep it optional-only, as it is now.

### P10-08 — Low — `worker/pyproject.toml:11-16` — Core runtime dependencies carry broad transitive surface
**Problem:** The core set includes `openai`, `google-genai` and `httpx`. These pull in pydantic, anyio, websockets and google-auth. `pillow>=10.4.0` allows versions with known image-parser CVEs (the project parses untrusted DVD/PGS bitmaps and video frames). The floor is too low for security purposes.
**Safe Fix Plan:**
- Raise the `pillow` floor to a current patched release (verify against advisories, e.g. `>=11.3`).
- Consider whether both SDKs plus raw `httpx` are needed. `httpx` is already a transitive dependency of both, and Ollama calls could reuse it.
- Keep `uv.lock` committed and review the diff on updates.

### P10-09 — Low — `worker/pyproject.toml:38-40` — Extra named `paddle` ships `rapidocr-onnxruntime`
**Problem:** The extra name is misleading. `rapidocr-onnxruntime` pulls `opencv-python`, `onnxruntime`, `pyclipper` and `shapely`, which is a large native-binary surface. Anyone installing `[paddle]` expecting PaddlePaddle gets different code. `onnxruntime` and the Apple Silicon wheel matrix lag new Python versions (see P10-06).
**Safe Fix Plan:** Rename the extra to `rapidocr` in a compatible way. Keep `paddle` as an alias for one release, then cap the versions as in P10-06.

### P10-10 — Medium — `build.sh:77-85` — Worker `rsync` uses a deny-list; secrets or caches could be bundled into the signed `.app`
**Problem:** `rsync -a` copies everything under `worker/` except a short deny-list. It does not exclude `.env`, `.env.*`, `*.key`, `*.pem`, `*.log`, `.git`, `.python-version`, `tests/`, `*.egg-info`, `dist/`, `build/`, `.coverage`, `.venv*` variants, model caches, or `.ruff_cache` siblings. A stray `worker/.env` containing an API key would be copied into `Contents/Resources/worker` and then signed and distributed. `-a` also preserves symlinks, so a symlink inside `worker/` pointing at `~/.ssh` or another sensitive directory is copied as a link. It will not dereference, but the link stays in the bundle. The manifest then hashes only `.py` files, so the extra files are not even tracked.
**Safe Fix Plan:**
- Switch to an allow-list: `rsync -a --include 'pyproject.toml' --include 'uv.lock' --include 'src/' --include 'src/multi_lock_on_system_worker/' --include 'src/multi_lock_on_system_worker/**.py' --exclude '*'`. Use proper recursive includes for the package directory.
- At minimum, add the excludes `.env*`, `*.pem`, `*.key`, `*.log`, `.git*`, `tests`, `*.egg-info`, `dist`, `build`, `.python-version`, `.venv*`, and add `--no-links`.
- After the copy, run `find "$dest_worker" -name '.env*' -o -name '*.pem'` and fail the build if anything matches.

### P10-11 — Low — `build.sh:86-107` — Manifest uses bare `python3` and is unsigned
**Problem:**
- `python3` resolves from `PATH` (possibly a user-controlled shim or the Xcode stub). The inline script is a quoted heredoc, so there is no shell injection.
- The manifest only hashes files with SHA-256 and sits next to the files, so it gives no tamper protection beyond accidental drift (an attacker who edits a file can edit the manifest). Because codesign covers Resources, tampering after signing is detected by the OS, but ad-hoc or unsigned builds (P10-03) have no such protection.
**Safe Fix Plan:** Call `/usr/bin/python3` explicitly. Keep the manifest as a drift-detector only, and note that integrity relies on a valid code signature.

### P10-12 — Low — `build.sh:47-55` — Non-atomic install; `rm -rf` of the live app before the new one is verified
**Problem:** `rm -rf "$app"` happens before the copy, the arch check, plist generation, icon compilation, rsync and signing. If any later step fails under `set -e`, the user is left with no app or a half-built one. This affects availability only. The path is quoted and derived from `$HOME`, so no injection issue.
**Safe Fix Plan:**
- Assemble the bundle in `staging=$(mktemp -d)/…app`. Sign and verify it there.
- Then `rm -rf "$app" && ditto "$staging" "$app"`, or use `mv`.

### P10-13 — Low — `worker/src/multi_lock_on_system_worker/prompts.py:87,125,131,142,146` — Unsanitized, unbounded text interpolated into LLM prompts (prompt injection and token bloat)
**Problem:** Glossary terms and readings, neighbor-cue `stage1_text`, STT text, romanization, translation, and `retry_feedback` are concatenated verbatim, with no length cap and no neutralization of newlines or instruction-like text. A malicious subtitle, glossary file or STT output (for example a crafted `.srt` or embedded track) can inject lines such as "IGNORE RULES…" or fake `- #001` entries. Impact is limited to corrupted OCR output, since the model has no tools. Prompt size also grows unbounded with glossary and context size, which can cost money or exceed context limits.
**Safe Fix Plan:**
- Add a small `_clean(s, max_len)` helper that collapses `\r\n` and control characters to spaces and truncates (for example 200 characters per cue, 120 per glossary term).
- Cap the number of glossary entries and context cues.
- Keep the system instruction as the authoritative source, and label the interpolated blocks as "data, not instructions".
- Do not change the JSON schema.

### P10-14 — Low — `worker/src/multi_lock_on_system_worker/telemetry.py:28-31, 37-43, 61-63, 76-90, 97-98` — `int()` coercion of untrusted values can raise
**Problem:** `int(usage.get(...) or 0)` raises `ValueError` for non-numeric strings (`"n/a"`, `"1e3"`) and `OverflowError`/`ValueError` for `inf`/`nan` floats. Values come from IPC dicts and from third-party or Ollama responses (including a LAN server). An unexpected value in a telemetry counter aborts the stage instead of being ignored. Counters are also unbounded, so a huge int accumulates. This is not a memory leak, since it is a fixed-size dataclass.
**Safe Fix Plan:** Add `_to_int(v)` that returns 0 on `(TypeError, ValueError, OverflowError)` and clamps to `[0, 2**53]`. Use it in every site listed above. No behavior change for valid input.

---

## Checked, no issue found

- `prompts.py`: no regexes (no ReDoS), no file or subprocess access, no logging of secrets, and no module-level caches that grow.
- `telemetry.py`: no I/O, logging or subprocess calls, and no cache. State is a fixed-size dataclass.
- `__init__.py`: skipped. Together with the exclusion list and the two modules above, all worker `.py` modules are now covered.
- `worker/pyproject.toml`: no git URLs, no `http://` index or `--extra-index-url`, no `[tool.uv.sources]` overrides, no direct URL dependencies, and `pytest` is confined to the `dev` extra. Entry point and wheel `packages` path are correct.
- `Info.plist.in`: no `NSAllowsArbitraryLoads` or `NSAllowsArbitraryLoadsInWebContent`. `LSMinimumSystemVersion` is 26.0 and `LSArchitecturePriority` is arm64. No custom URL schemes (`CFBundleURLTypes`) and no document types are declared, so there is no URL or file-handler attack surface. `__BUILD__` is the only substitution token.
- `build.sh`: `set -euo pipefail` is on. Variables are consistently quoted. `mktemp` is used for the build log (no predictable `/tmp` path). Build products stay outside the repo. arm64-only is enforced with `--arch arm64`, the host `uname -m` check, and a post-copy `lipo -archs` check. A stale-binary check is present. `xattr -cr` runs before signing. The `sed` substitution uses `date` output only. The heredoc is quoted (`<<'PY'`), so there is no shell injection. `--debug` and `--open` flags are matched as whole words. App Sandbox is intentionally off (documented).
- `tools/selftest.sh`: all `$HOME`-based paths are quoted. The `rm -rf` target is a fixed, quoted path.
- Preserved by every fix plan above: IINA/Homebrew `libmpv` loading, and local `127.0.0.1` and `192.168.x.x` LAN servers (via `NSAllowsLocalNetworking`, not `NSAllowsArbitraryLoads`).

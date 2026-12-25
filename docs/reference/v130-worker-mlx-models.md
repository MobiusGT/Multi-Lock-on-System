# v1.3.0 Worker MLX & Core ML Audio Models Reference (`S-128`)

Distilled implementation reference for Milestone `19n` (`worker/` MLX models) and Milestone `19o` (Swift UI / Core ML wiring). Verified directly against the locally locked `worker/` environment (`mlx==0.32.5`, `mlx-audio==0.6.9`, `safetensors==0.8.0`, `pyyaml==6.0.4`, `numpy>=2.4,<3`) and lightweight Hugging Face config/header metadata for all 8 confirmed v1.3.0 model repositories.

---

## 1. Local `worker/` Environment & `mlx-audio 0.6.9` API Audit

### 1.1 Locked Runtime Inventory (`worker/pyproject.toml` & `worker/uv.lock`)

| Package | Locked Version | Extra | Role in v1.3.0 |
| --- | --- | --- | --- |
| `mlx` | `0.32.5` (`mlx-metal` on arm64) | via `audio` / `dev` | Core MLX array/nn/fast-kernel runtime |
| `mlx-audio` | `0.6.9` (`>=0.6.9,<0.7`) | `audio`, `dev` (darwin) | `MelRoFormer`, `ForcedAlignerModel` (Qwen3), `mms`/`wav2vec`, `mlx_audio.dsp` (`stft`/`istft`/`mel_filters`), `mlx_audio.audio_io` |
| `safetensors` | `0.8.0` | transitive (`audio`/`dev`) | Safe weight inspection / loading (`mx.load` reads safetensors natively) |
| `pyyaml` | `6.0.4` | transitive (`huggingface-hub`/`transformers`) | YAML config parsing for the 4 `mobiusNT/` BS-RoFormer repos (with safe tuple tag) |
| `numpy` | `2.5.5` (py3.12) / `2.4.6` (py3.11) | core | Audio PCM/windowing, CTC DP trellis |
| `scipy` | `1.18.1` (py3.12) | transitive (`audio`) | Resampling if needed outside `mlx_audio.audio_io` / `ffmpeg` |
| `cutlet`, `fugashi`, `unidic-lite`, `pykakasi` | locked | `romanize` | Japanese reading & mora segmentation (`hepburn.py`) |

> **Not installed (do NOT assume present):** `nagisa`, `soynlp`, `mlx-audio-separator`, `mlx-spectro`, `subroformer`, `coremltools`, `einops`.

### 1.2 `MelRoFormer` in `mlx-audio 0.6.9`

- **Exact import path:**
  ```python
  from mlx_audio.sts.models.mel_roformer import (
      MelRoFormer,
      MelRoFormerConfig,
      MelRoFormerResult,
  )
  ```
- **Loader caveat:** `mlx_audio.sts.utils.load_model()` does **NOT** register `"mel_roformer"` in `MODEL_REMAPPING` or its supported set and will raise `ValueError`. Always load via `MelRoFormer.from_pretrained(local_dir, config=...)`.
- **`from_pretrained(model_path, config=None)` behavior:**
  - Scans `*.safetensors` (preferring `mel_roformer_vocals.safetensors`, `weights.safetensors`, `model.safetensors`, else first sorted match).
  - Config resolution order: explicit `config` → `<weights_stem>.config.json` → `config.json` → raises `ValueError`.
  - Runs `model.sanitize(weights)` (splits packed `to_qkv.weight`, drops `rotary_embed.freqs`, remaps mask MLP sequential indices `0, 2, 4 → 0, 1, 2`, unwraps `to_out.0.weight → to_out.weight`, renames `.gamma → .weight`).
  - Calls `model.load_weights(list(sanitized.items()), strict=False)` — `19n` should verify no model parameters remain unloaded (or check key parity in tests) and call `mx.eval(model.parameters())` + `model.eval()`.
- **Forward pass contract:**
  - `model(audio: mx.array) -> mx.array`
  - Input shape: `[B, 2, samples]`, `float32`, **44,100 Hz stereo** (duplicate mono to `[1, 2, N]`).
  - Output shape: `[B, 2, samples]`, `float32`, **44,100 Hz stereo vocals**. Derive instrumental as `mixture - vocals`.
  - Internal STFT/iSTFT: `n_fft=2048`, `hop_length=441`, `win_length=2048`, periodic Hann window (`np.hanning(n_fft + 1)[:-1]`), `mlx_audio.dsp.stft(..., center=True, pad_mode="reflect")` and `mlx_audio.dsp.istft(..., center=True, length=None, normalized=True)` trimmed/padded to `original_length`.
- **CRITICAL — No built-in chunking helper in `mlx-audio 0.6.9`:**
  - `MelRoFormer` has **no** `.separate()` or `.generate()` method. `chunk_size=352800` (8.0 s at 44.1 kHz) and `num_overlap=2` (50% overlap, hop = 176,400 samples) exist only as `MelRoFormerConfig` fields.
  - `worker/` **must** implement the Hann-windowed overlap-add (OLA) loop, running `B=1` chunk at a time, calling `mx.eval(chunk_out)` and `reclaim_mlx_memory()` periodically between chunks (e.g., every 1–2 chunks under `TIGHT_MEMORY` / `EXPERIMENTAL_MEMORY`, every 4 chunks under `NORMAL_MEMORY`), and accumulating in `float32` NumPy on CPU to bound Metal working set.
- **Presets on `MelRoFormerConfig`:** `kim_vocal_2()` (`dim=384, depth=6, num_bands=60, hop_length=441, mask_estimator_depth=2`), `viperx_vocals()` (`depth=12`), `zfturbo_bs_roformer()` (`depth=12`, **still Mel-Band**, not fixed-band BS-RoFormer), `zfturbo_vocals_v1()` (`dim=192, depth=8, hop_length=512, mask_estimator_depth=1`), and `custom(...)`.

### 1.3 `BSRoFormer` Availability in `mlx-audio 0.6.9`

- `mlx-audio 0.6.9` ships **NO `BSRoFormer` / `BSRoformer` class** anywhere in the package — only `MelRoFormer`.
- See [Section 4](#4-bs-roformer--subroformer-implementation-verdict) for the pure-MLX `BSRoFormer` design (0 new dependencies) and exact 675-key weight mapping for all 4 `mobiusNT/` BS-RoFormer repos.

### 1.4 `Qwen3-ForcedAligner` in `mlx-audio 0.6.9`

- **Exact import paths:**
  - Generic STT loader: `from mlx_audio.stt import load` (`load(local_dir, strict=True)`). `config.json` has top-level `"model_type": "qwen3_asr"` with nested `"thinker_config": {"model_type": "qwen3_forced_aligner", ...}`; `mlx_audio.stt.models.qwen3_asr.ModelConfig.from_dict` detects `thinker_config.model_type == "qwen3_forced_aligner"` and returns `ForcedAlignerConfig`, and `qwen3_asr.Model` wraps `ForcedAlignerModel`.
  - Direct module import: `from mlx_audio.stt.models.qwen3_forced_aligner import Model, ModelConfig, ForcedAlignItem, ForcedAlignResult, ForceAlignProcessor` (re-exports from `mlx_audio.stt.models.qwen3_asr.qwen3_forced_aligner`).
- **Audio & token specs:**
  - Sample rate: **16,000 Hz mono `float32`** (`model.sample_rate == 16000`).
  - Frontend: `WhisperFeatureExtractor` (`feature_size=128`, `n_fft=400`, `hop_length=160`, `return_attention_mask=True`, `truncation=False`).
  - Special IDs (`mlx-community/Qwen3-ForcedAligner-0.6B-bf16/config.json`):
    - `audio_start_token_id = 151669` (`<|audio_start|>`)
    - `audio_end_token_id = 151670` (`<|audio_end|>`)
    - `audio_token_id = 151676` (`<|audio_pad|>`)
    - `timestamp_token_id = 151705` (`<timestamp>`)
    - `timestamp_segment_time = 80.0` ms per class
    - `classify_num = 5000` (5,000 × 80 ms = 400 s hard class ceiling; keep alignment windows ≤ 300 s; per-line alignment slices with 1–2 s padding are well inside this limit).
  - Supported languages (`config.json`): `Chinese`, `Cantonese`, `English`, `German`, `Spanish`, `French`, `Italian`, `Portuguese`, `Russian`, `Korean`, `Japanese`.
- **High-level API & outputs:**
  - `model.generate(audio, text, language="English") -> ForcedAlignResult` (or `list[ForcedAlignResult]` for batched inputs).
  - `ForcedAlignResult.items: list[ForcedAlignItem(text: str, start_time: float, end_time: float)]` (seconds rounded to 3 decimals). Calls `mx.clear_cache()` after each sample.
- **CRITICAL GOTCHAS for `19n`:**
  1. **Missing optional tokenizers (`nagisa` / `soynlp`):** `ForceAlignProcessor.tokenize_japanese()` imports `nagisa` and `tokenize_korean()` imports `soynlp`. **Neither package is installed in `worker/`.** Calling `model.generate(..., language="Japanese")` or `"Korean"` will raise `ImportError`.
  2. **No confidence score on `ForcedAlignItem`:** `generate()` takes `mx.argmax(logits, axis=-1)` and discards probabilities.
  3. **Untrusted remote code guard:** `ForcedAlignerModel.post_load_hook` calls `AutoTokenizer.from_pretrained(str(model_path), trust_remote_code=True)`. Wrap model loading inside `_without_repository_code()` (already in `stage15_stt.py`, or move to a shared helper) so local repo Python code is never executed.
  4. **Recommended direct call pattern for `align_karaoke_syllables`:** Because the Swift payload already supplies ordered `syllables: list[str]` (or pre-tokenized units), bypass `ForceAlignProcessor.encode_timestamp()`'s language tokenizers:
     - Preprocess the sliced line audio via `input_features, feature_attention_mask, num_audio_tokens = model._preprocess_audio(audio_np)`.
     - Build `aligner_input_text = "<|audio_start|>" + ("<|audio_pad|>" * num_audio_tokens) + "<|audio_end|>" + "<timestamp><timestamp>".join(units) + "<timestamp><timestamp>"`.
     - Tokenize with `model._tokenizer.encode(aligner_input_text, return_tensors="np", add_special_tokens=False)`.
     - Run `logits = model(mx.array(input_ids), input_features=input_features, feature_attention_mask=feature_attention_mask)` (`[1, seq_len, 5000]`), `mx.eval(logits)`.
     - Extract rows at `input_ids == 151705` (exact count `2 * len(units)`): compute `probs = softmax(masked_logits)` for per-boundary confidence (mean of start/end peak probability → `WorkerKaraokeSyllableSpan.confidence`), take `argmax * 80.0`, repair monotonicity with `model.aligner_processor.fix_timestamp(timestamp_ms)`, convert to seconds relative to the full audio file (`slice_start_seconds + ms / 1000.0`), and call `reclaim_mlx_memory()`.
     - This eliminates the `nagisa`/`soynlp` crash, preserves exact 1:1 alignment with `payload.syllables`, and unlocks confidence scores for `compareRawAndDry`.

### 1.5 `MMS` (`Wav2Vec2ForCTC`) in `mlx-audio 0.6.9`

- **Exact import paths:**
  ```python
  from mlx_audio.stt.models.mms.mms import Model as MMSModel
  from mlx_audio.stt.models.wav2vec.wav2vec import ModelConfig as Wav2Vec2Config
  ```
- **Forward pass contract:**
  - Input: `input_values: mx.array` shaped `[B, samples]`, `float32`, **16,000 Hz mono**, zero-mean unit-variance normalized per utterance: `(x - mean(x)) / (std(x) + 1e-7)`.
  - Output: `logits = model(input_values)` shaped `[B, T_frames, 32]`, `float32`.
- **CRITICAL BUG IN `mlx_audio.stt.load()` FOR `mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32`:**
  - The safetensors header of `mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32` confirms `__metadata__: {"format": "mlx"}` and **all conv weights are ALREADY in MLX layout**:
    - `wav2vec2.feature_extractor.conv_layers.0.conv.weight`: `F32 [512, 10, 1]` (`[out_ch, kernel, in_ch]`)
    - `wav2vec2.feature_extractor.conv_layers.{1..4}.conv.weight`: `F32 [512, 3, 512]`
    - `wav2vec2.feature_extractor.conv_layers.{5..6}.conv.weight`: `F32 [512, 2, 512]`
    - `wav2vec2.encoder.pos_conv_embed.conv.weight_g`: `F32 [1, 128, 1]`
    - `wav2vec2.encoder.pos_conv_embed.conv.weight_v`: `F32 [1024, 128, 64]`
  - However, `mlx_audio/stt/models/mms/mms.py:Model.sanitize()` **unconditionally** calls `v.swapaxes(1, 2)` on every `.conv.weight`, `.conv.weight_v`, and `.conv.weight_g` key without checking if the weights are already in MLX layout! Calling `mlx_audio.stt.load()` will double-transpose those tensors and fail `load_weights` (or silently corrupt `weight_g`).
  - **Required `19n` loading path:** Read `config.json` → `cfg = Wav2Vec2Config.from_dict(config)` → `model = MMSModel(cfg)` → `weights = dict(mx.load(str(model_dir / "model.safetensors")))`. Only call `model.sanitize(weights)` if `weights["wav2vec2.feature_extractor.conv_layers.0.conv.weight"].shape == (512, 1, 10)` (PyTorch layout); when it is `(512, 10, 1)` (MLX layout), skip `sanitize()` and load directly with `model.load_weights(list(weights.items()), strict=True)`, `mx.eval(model.parameters())`, `model.eval()`.
  - Also note: `mms.py`'s `_ctc_decode()` hardcodes `token != 0` as blank and does greedy decoding only. For this model, **`pad_token_id = 29` is blank and `0` is `"|"`** — see [Section 5](#5-japanese-moraromaji--macron-normalization-for-mms-300m-karaoke).

### 1.6 Single-Model Residency & Metal Cache Caps (`worker/memory.py`)

`worker/src/multi_lock_on_system_worker/memory.py` enforces unified-memory discipline via three mechanisms:

1. **Request-scoped Metal cache cap (`configure_mlx_memory_policy`):** Called in `main.py` before any model loads:
   - `NORMAL_MEMORY`: `cache_limit = 2 GiB`
   - `TIGHT_MEMORY`: `cache_limit = 512 MiB`, `prefill_step_size = 512`
   - `EXPERIMENTAL_MEMORY`: `cache_limit = 256 MiB`, `prefill_step_size = 256`
   - Calls `mx.set_cache_limit(policy.cache_limit)` (falling back to `mx.metal.set_cache_limit`).
2. **Intra-stage reclamation (`reclaim_mlx_memory`):** Calls `gc.collect()` + `mx.clear_cache()` between chunks/batches while keeping the active model resident.
3. **Inter-stage teardown (`release_accelerator_memory(stage_label)`):** Clears `mlx_whisper.transcribe.ModelHolder`, runs `gc.collect()` twice, reapplies `set_cache_limit`, calls `mx.clear_cache()`, and clears `torch.mps.empty_cache()` if PyTorch is loaded.

**Mandatory Residency Contract for `align_karaoke_syllables` (`19n`):**
Never keep two MLX models loaded simultaneously. Execute the Karaoke Pipeline strictly as sequential load → run → `del model` → `release_accelerator_memory(...)` phases:
1. **Phase A (Vocal Isolation, if `vocalIsolationModel` set and cached dry stem absent):** Load separator (`MelRoFormer` or `BSRoFormer`) → chunked OLA over full audio → atomic write to intermediate or final dry-stem WAV → `del model` → `release_accelerator_memory("karaoke_vocal_isolation")`.
2. **Phase B (De-Reverb, if `dereverbModel` set and cached dry stem absent):** Load `dereverb-bs-roformer-mlx` → chunked OLA over isolated vocal WAV → atomic write to final `Cache/<id>/stage15/vocal_isolated/<dryStemFileName>` → `del model` → `release_accelerator_memory("karaoke_dereverb")`.
3. **Phase C (Forced Alignment):** Load single aligner (`mms-300m` or `Qwen3-ForcedAligner`) → align line (and if `compareRawAndDry=true`, align both raw and dry audio slices while this single aligner is resident, calling `reclaim_mlx_memory()` between passes) → `del model` → `release_accelerator_memory("karaoke_forced_align")`.

---

## 2. Confirmed v1.3.0 Hugging Face Repository Matrix

All 8 repositories were inspected via HF API tree, config/YAML/README, and safetensors JSON headers only (zero weight downloads).

| # | Repository ID | Role | Weight File(s) & Size | Dtype / Keys | Sample Rate & Channels | Chunk / Overlap Default | Upstream Source | License |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `mlx-community/mel-roformer-kim-vocal-2-mlx` | Default vocal separator (all voices) | `model.safetensors` (`456.5 MB`) + `config.json` | `BF16` / 708 keys | `44,100 Hz` stereo | `352,800` (8.0 s) / `num_overlap=2` (50%) | `KimberleyJSN/melbandroformer` | **MIT** (relicensed from GPL-3.0 on 2026-04-22, commit `ac9b061`) |
| 2 | `mobiusNT/karaoke-bs-roformer-mlx` | Lead vs. backing vocal split (anvuew) | `karaoke_bs_roformer_anvuew.safetensors` (`204.3 MB`) + `.yaml` | `F32` / 675 keys | `44,100 Hz` stereo | `640,000` (14.51 s) / `num_overlap=4` (75%) | `anvuew/karaoke_bs_roformer` | **GPL-3.0** |
| 3 | `mobiusNT/bs-roformer-karaoke-mlx` | Lead vs. backing vocal split (becruily) | `bs_roformer_karaoke_frazer_becruily.safetensors` (`204.3 MB`) + `.yaml` | `F32` / 675 keys | `44,100 Hz` stereo | `882,000` (20.0 s) / `num_overlap=4` (75%) | `becruily/bs-roformer-karaoke` | **Other** (upstream `becruily/bs-roformer-karaoke` terms) |
| 4 | `mobiusNT/dereverb-bs-roformer-mlx` | Vocal de-reverb (`noreverb` target) | `dereverb_bs_roformer_anvuew_sdr_22.5050.safetensors` (`204.3 MB`) + `.yaml` | `F32` / 675 keys | `44,100 Hz` stereo | `448,000` (10.16 s) / `num_overlap=2` (50%) | `anvuew/dereverb_bs_roformer` | **GPL-3.0** |
| 5 | `mobiusNT/bs-roformer-viperx-ep317-mlx-fp32` | Idol / duet full vocals (SDR 12.9755) | `model_bs_roformer_ep_317_sdr_12.9755.safetensors` (`639.1 MB`) + `.yaml` | `F32` / 675 keys | `44,100 Hz` stereo | `352,800` (8.0 s) / `num_overlap=4` (75%) | `TRvlvr/model_repo` (`viperx`) + `ZFTurbo` MIT config | **Other / Unspecified upstream** (no explicit upstream license) |
| 6 | `mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32` | Default Japanese karaoke forced aligner (raw-mix default) | `model.safetensors` (`1.26 GB`) + `config.json` + `vocab.json` | `F32` / 423 keys (`format=mlx`) | `16,000 Hz` mono | Full line slice (training max `300 s`), `20.0 ms` stride (`50 Hz`) | `NextFire/mms-300m-ForcedAligner-karaoke-ja-Latn` ← `facebook/mms-300m` | **CC-BY-NC-SA-4.0** (fine-tune) / **CC-BY-NC-4.0** (base; non-commercial) |
| 7 | `mlx-community/Qwen3-ForcedAligner-0.6B-bf16` | Multilingual forced aligner (11 languages) | `model.safetensors` (`1.84 GB`) + `config.json` + tokenizer | `BF16` / 710 keys | `16,000 Hz` mono | Line/window ≤ `300 s` (`400 s` class cap), `80.0 ms` segment | `Qwen/Qwen3-ForcedAligner-0.6B` | **Apache-2.0** |
| 8 | `archimickey/SubRoformer` | 48 kHz 4-stem separator (`vocals`, `bass`, `drums`, `other`) | Core ML default: `coreml/base-4stem-perceptual-200k-fp16-v1/` (`mask.mlmodelc` `195.8 MB` + `dsp.safetensors` `24.6 MB` + `config.yaml`) | Core ML `FP16` (mixed `FP32` norms/TimeMix); DSP `F32` (3 keys) | `48,000 Hz` stereo | `96,000` (2.0 s) / `num_overlap=4` (75%, 0.5 s hop) | `ArchiMickey/SubRoformer` (`arXiv:2611.08130`) | **MIT** (weights & code) + **MUSDB18-HQ non-commercial dataset notice** |

### 2.1 Hyperparameter Comparison of the 4 `mobiusNT/` BS-RoFormer Repos

All 4 `mobiusNT/` BS-RoFormer repos were converted losslessly via `mlx-audio-separator --save_converted_safetensors --preconvert_only` (`F32`) and share **100% identical architecture topology and 675 tensor key names**:

- **Shared across all 4:**
  - `depth = 12`, `time_transformer_depth = 1`, `freq_transformer_depth = 1`, `linear_transformer_depth = 0`
  - `heads = 8`, `dim_head = 64` (`inner_dim = 512`), `mlp_expansion_factor = 4`, `mask_estimator_depth = 2`
  - `stereo = True`, `num_stems = 1`, `dim_freqs_in = 1025`, `stft_n_fft = 2048`, `stft_win_length = 2048`, `stft_normalized = False`, `skip_connection = False`
  - `sample_rate = 44100`, `num_channels = 2`
  - **Identical 62-band `freqs_per_bands` tuple** (sums to `1025` frequency bins):
    `(2,)*24 + (4,)*12 + (12,)*8 + (24,)*8 + (48,)*8 + (128, 129)`
    - Band input dims (`f * 2 stereo * 2 real/imag = 4*f`): `24×8, 12×16, 8×48, 8×96, 8×192, 512, 516` (sums to `4100 = 1025 * 4`).
- **Per-repo differences (read from each repo's `.yaml`):**

| Repository | YAML Config File | `model.dim` | `model.stft_hop_length` | `audio.chunk_size` | `inference.num_overlap` | `training.target_instrument` |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| `mobiusNT/karaoke-bs-roformer-mlx` | `karaoke_bs_roformer_anvuew.yaml` | `256` | `512` | `640,000` (14.51 s) | `4` | `Vocals` (lead) |
| `mobiusNT/bs-roformer-karaoke-mlx` | `bs_roformer_karaoke_frazer_becruily.yaml` | `256` | `512` | `882,000` (20.00 s) | `4` | `Vocals` (lead) |
| `mobiusNT/dereverb-bs-roformer-mlx` | `dereverb_bs_roformer_anvuew_sdr_22.5050.yaml` | `256` | `512` | `448,000` (10.16 s) | `2` | `noreverb` |
| `mobiusNT/bs-roformer-viperx-ep317-mlx-fp32` | `model_bs_roformer_ep_317_sdr_12.9755.yaml` | `512` | `441` | `352,800` (8.00 s) | `4` | `Vocals` (full) |

> **YAML warning:** Notice `audio.hop_length: 441` in the `anvuew`/`becruily` YAMLs carries the comment `# don't work (use in model)`. **Always read `model.stft_hop_length`** (`512` for the 3 `dim=256` models, `441` for `viperx-ep317`), never `audio.hop_length`. Also `model.freqs_per_bands` uses the PyYAML tag `!!python/tuple` — see Section 4.1 for safe parsing.

---

## 3. Cache Directory Layout & Swift/Worker Contract

Already defined in `Sources/MultiLockOnSystemKit/KaraokePipelineConfiguration.swift` and `WorkerProtocol+V130.swift`:

- **Cache directory:** `Cache/<episode-id>/stage15/vocal_isolated/` (passed by Swift in `alignKaraokeSyllables.vocalCacheDir` when `vocalIsolation != .rawMix`; omitted/nil for single-line clips or raw mix).
- **Filename convention (`KaraokePipelineConfiguration.dryStemFileName`):**
  - Separator only: `<separator-repo-basename>.wav`
    - e.g. `mel-roformer-kim-vocal-2-mlx.wav`
    - e.g. `karaoke-bs-roformer-mlx.wav`
    - e.g. `SubRoformer.wav`
  - Separator + De-Reverb: `<separator-repo-basename>+<dereverb-repo-basename>.wav`
    - e.g. `mel-roformer-kim-vocal-2-mlx+dereverb-bs-roformer-mlx.wav`
- **Cache reuse & invariants:**
  - The cached dry stem is one WAV covering the full timeline of `audioPath` (same start offset and duration), written atomically via `safety.atomic_output` inside `safety.output_directory(vocal_cache_dir, "")` (confined to `vocalCacheDir`, never overwriting source media).
  - If `<vocalCacheDir>/<dryStemFileName>` already exists and is a valid non-empty WAV, **skip Phases A & B** and jump straight to Phase C (aligner only).
  - If De-Reverb is requested (`A+B.wav` missing) and the intermediate `<A>.wav` already exists in `vocalCacheDir`, reuse `<A>.wav` as input to Phase B rather than re-running vocal separation!
  - Recommended cached WAV format: **44.1 kHz (or 48 kHz for SubRoformer) stereo 16-bit PCM WAV** (matching `KaraokePipeline` waveform/spectrogram playback expectations in Swift, then resampled on-the-fly to 16 kHz mono for the sliced line window fed into `mms-300m` or `Qwen3-ForcedAligner`). Keep `audio_path` untouched.

---

## 4. BS-RoFormer & SubRoformer Implementation Verdict

### 4.1 BS-RoFormer Verdict: Implement Compact Pure-MLX `BSRoFormer` Directly in `worker/`

**Recommendation:** Implement a self-contained ~220-line pure-MLX `BSRoFormer` module directly in `worker/src/multi_lock_on_system_worker/bs_roformer.py` (**0 new Python dependencies**) instead of adding `mlx-audio-separator` as a `uv` extra.

| Criterion | Pure-MLX `BSRoFormer` in `worker/` (Recommended) | Optional `uv` Extra (`mlx-audio-separator`) |
| --- | --- | --- |
| New Python dependencies | **0** (`mlx`, `numpy`, `mlx_audio.dsp`, `pyyaml` already locked) | Adds `mlx-audio-separator`, `mlx-audio-io`, `mlx-spectro`, `requests`, `packaging` |
| Version lock risk | None (`mlx==0.32.5` already locked) | `mlx-audio-separator` pins `mlx>=0.32.3,<0.33` and third-party native wheels (`mlx-audio-io`, `mlx-spectro`) |
| Offline loading of the 4 `mobiusNT/` repos | Clean local `Path` loader; zero network calls | Requires monkey-patching `Separator.download_model_files` (as shown in all 4 `mobiusNT/` READMEs) because none are in its `models.json` |
| Unified-memory control | Direct `reclaim_mlx_memory()` per chunk + `release_accelerator_memory()` | Opaque internal caches and `batch_hops=8` defaults that spike RAM on 16 GB Macs |
| Maintenance surface | ~220 lines; all 4 repos share 1 identical 675-key schema | External alpha (`0.1.20`) dependency with frequent internal refactors |

#### Exact 675-Key Weight Mapping & Architecture Spec for `worker/bs_roformer.py`

Every one of the 4 `mobiusNT/` BS-RoFormer `.safetensors` files has the exact same 675 keys (`F32`):

1. **BandSplit (`62 × 3 = 186` keys):**
   - `band_split.to_features_{i}.norm.weight`: `[dim_in_i]` (for `i = 0..61`, where `dim_in_i = 4 * freqs_per_bands[i]`)
   - `band_split.to_features_{i}.linear.weight`: `[dim, dim_in_i]`
   - `band_split.to_features_{i}.linear.bias`: `[dim]`
   - **Forward:** Contiguous split along frequency×channel×ri (`mx.split(x, cumsum(dim_inputs)[:-1], axis=-1)` on `[B, T, 4100]`) → per-band `L2Norm` → `Linear` → stack `[B, T, 62, dim]`.
2. **Dual-Axis Transformer Blocks (`12 × 2 × 10 = 240` keys):**
   - For `i = 0..11`, branch `b ∈ {time_transformer, freq_transformer}`:
     - `layers_{i}.{b}.layers_0.attn.norm.weight`: `[dim]`
     - `layers_{i}.{b}.layers_0.attn.to_qkv.weight`: `[3 * 512, dim]` (packed QKV, no bias; `heads=8, dim_head=64`)
     - `layers_{i}.{b}.layers_0.attn.to_gates.weight`: `[8, dim]`, `.bias`: `[8]`
     - `layers_{i}.{b}.layers_0.attn.to_out.layers.0.weight`: `[dim, 512]` (no bias)
     - `layers_{i}.{b}.layers_0.ff.net.layers.0.weight`: `[dim]` (`L2Norm`)
     - `layers_{i}.{b}.layers_0.ff.net.layers.1.weight`: `[4 * dim, dim]`, `.bias`: `[4 * dim]`
     - `layers_{i}.{b}.layers_0.ff.net.layers.4.weight`: `[dim, 4 * dim]`, `.bias`: `[dim]`
   - **Critical math invariants (do NOT confuse with `MelRoFormer`):**
     - `L2Norm(dim)`: `x / mx.maximum(mx.sqrt(mx.sum(x * x, axis=-1, keepdims=True)), 1e-12) * math.sqrt(dim) * weight`.
     - `RoPE`: `mx.fast.rope(q, dims=64, traditional=True, base=10000.0, scale=1.0, offset=0)` on `[B_flat, heads, seq_len, 64]` (matches `rotary_embedding_torch` interleaved pairs).
     - `Attention`: `mx.fast.scaled_dot_product_attention(q, k, v, scale=1/8)` multiplied by `mx.sigmoid(to_gates(norm_x))` reshaped `[B_flat, 8, seq_len, 1]`.
     - `FFN`: `L2Norm → Linear(dim → 4*dim) → ExactGELU (0.5 * x * (1 + mx.erf(x / sqrt(2)))) → Linear(4*dim → dim)`.
     - **No per-transformer output norm** (`norm_output=False`); single `final_norm.weight` (`[dim]`, `L2Norm`) is applied **once** after all 12 dual-axis blocks!
3. **Final Norm (`1` key):**
   - `final_norm.weight`: `[dim]` (`L2Norm`).
4. **Mask Estimator (`62 × 4 = 248` keys):**
   - `mask_estimators_0.to_freqs_{i}.layers.0.weight`: `[4 * dim, dim]`, `.bias`: `[4 * dim]`
   - `mask_estimators_0.to_freqs_{i}.layers.2.weight`: `[2 * dim_in_i, 4 * dim]`, `.bias`: `[2 * dim_in_i]`
   - **Critical difference vs `mlx_audio.MelRoFormer`:** `mask_estimator_depth = 2` means **2 Linear layers total** (`Linear(dim → 4*dim) → Tanh → Linear(4*dim → 2*dim_in_i) → GLU`), **NOT** 3 Linear layers!
   - Concatenate the 62 band outputs along the last axis → `[B, T, 4100]` → reshape `[B, 2050, T, 2]` (complex mask) → complex multiply with CaC STFT `[B, 2050, T, 2]` → de-interleave `[B, 2, 1025, T]` → `mlx_audio.dsp.istft(..., hop_length=stft_hop_length, win_length=2048, window=periodic_hann_2048, center=True, length=None, normalized=True)` trimmed to `original_length`.
   - Total keys: `186 + 240 + 1 + 248 = 675` → loads with `strict=True`!
5. **Safe YAML parsing for `!!python/tuple`:**
   - Never call `yaml.unsafe_load` on downloaded YAMLs. Subclass `yaml.SafeLoader` and register **only** `tag:yaml.org,2002:python/tuple` → `lambda loader, node: tuple(loader.construct_sequence(node))` (or add `pyyaml>=6.0` explicitly to `audio` extra if needed — already locked at `6.0.4`).
6. **Memory-safe chunking cap:**
   - The `becruily` YAML specifies `chunk_size=882000` (20 s) and `anvuew` specifies `640000` (14.5 s). Under `TIGHT_MEMORY` / `EXPERIMENTAL_MEMORY`, cap effective `chunk_size` at `352800` (8 s, exact multiple of `hop_length` 441 and close to 512) and `num_overlap = 2` (50% Hann OLA) so peak Metal allocation stays well below 2 GB on 16 GB Macs; under `NORMAL_MEMORY`, honor the YAML `chunk_size` (capped at `448000`–`640000`) with `batch_size = 1` and `reclaim_mlx_memory()` after each chunk.

### 4.2 SubRoformer (`archimickey/SubRoformer`) Implementation Verdict

#### Verified Core ML Package Layout (`coreml/base-4stem-perceptual-200k-fp16-v1/`, default)

The repo ships three pre-compiled Core ML folders (`base-4stem-perceptual-200k-fp16-v1` [default, SiLU fusion], `base-4stem-fp16-v1` [GEGLU], `base-4stem-v1` [FP32]). Each contains:

| File | Size (default perceptual FP16) | Purpose |
| --- | ---: | --- |
| `mask.mlmodelc/` (`model.mil` + `weights/weight.bin`) | `195.8 MB` (`653 KB` MIL + `195.2 MB` weights) | Compiled Core ML mask network (`ios18` / macOS 15+ target, `coremltools 9.0`) |
| `dsp.safetensors` | `24.6 MB` | 3 exact `F32` subband filterbank buffers: `f_center [128]`, `up [12000]`, `w [128, 48000]` |
| `config.yaml` | `3.0 KB` | `sample_rate=48000`, `chunk_size=96000` (2.0 s), `num_overlap=4` (0.5 s hop), `n_fft=32`, `stft_hop_length=8`, `subband_n_bands=118`, `max_half_bandwidth=390`, `num_stems=4` (`vocals, bass, drums, other`) |
| `conversion.json` | `1.2 KB` | Validation metrics (`mask_relative_rms=4.89e-4`, `music` waveform relative RMS `2.42e-4`, `fp32_modules=["RMSNorm","RMSNorm2d","GRN","TimeMixBlock"]`) |

#### Exact Core ML Input / Output Tensor Spec (Verified from `model.mil` & `subroformer/inference/coreml.py`)

- **Function signature (`model.mil`):**
  - **Input:** `features` — `Float32`, fixed shape **`[1, 128, 201, 128]`** (1 chunk = `96,000` stereo samples at `48,000 Hz`, padded by `sb_factor`, run through 128-band analytic polyphase subband analysis + `stft(n_fft=32, hop=8)`).
  - **Output:** `mask` — `Float32`, fixed shape **`[1, 4, 128, 201, 128]`** (4 stems along axis 1: `0 = vocals`, `1 = bass`, `2 = drums`, `3 = other`).
  - **Compute units:** `MLComputeUnits.cpuAndGPU` (explicitly NOT Neural Engine; upstream validates `CPU_AND_GPU` only).
- **Crucial architectural fact:** `mask.mlmodelc` is **NOT** waveform-in → waveform-out. It is a **hybrid pipeline**:
  1. **Frontend DSP (`dsp.safetensors`):** `real_to_analytic(audio)` → 128-band polyphase FFT convolution with `w [128, 48000]` + decimation + frequency shift by `-f_center [128]` → short STFT (`n_fft=32, hop=8`) → pack into `features [1, 128, 201, 128]`.
  2. **Core ML neural pass:** `mask = MLModel.prediction(from: {"features": features})["mask"]` → `[1, 4, 128, 201, 128]`.
  3. **Backend DSP (vocals = stem 0 only!):** Multiply `features * mask[0, 0]` → short iSTFT (`n_fft=32, hop=8`) → polyphase FFT upsample with `up [12000]` + frequency shift `+f_center [128]` + sum bands → `analytic_to_real` → 4× overlap-add (`96,000`-sample chunks, `24,000`-sample hop) → `48,000 Hz` stereo vocal WAV. (Because MLS only needs stem `0 = vocals`, synthesis runs **4× faster** than full 4-stem synthesis!)

#### Native Swift Core ML vs. Python Fallback Verdict

| Option | Pros | Cons / Cost |
| --- | --- | --- |
| **Native Swift Core ML (`MLModel` + Accelerate `vDSP`/FFT reading `dsp.safetensors`) in `19o`** *(Recommended primary path)* | **0 Python dependencies** (no `torch`, `coremltools`, `audiomentations`, `pedalboard`, `librosa`, `museval`); directly loads `coreml/base-4stem-perceptual-200k-fp16-v1/mask.mlmodelc` on macOS 27+ via `CoreML.framework`; synthesis only computes stem `0` (vocals); writes `Cache/<id>/stage15/vocal_isolated/SubRoformer.wav` before invoking the worker aligner | Requires implementing the ~150-line analytic subband analysis/synthesis + 32-pt STFT/iSTFT in Swift `Accelerate`/`vDSP` (reading the 3 FP32 tensors from `dsp.safetensors`) and parity-testing against a reference vector |
| **Python fallback (`subroformer` package)** *(Optional external/manual fallback only)* | Zero custom DSP port | `subroformer` pulls **17 heavy packages** including `torch>=2.5`, `coremltools>=9,<10`, `audiomentations`, `pedalboard`, `librosa`, `museval`, `omegaconf`, `accelerate`, and pins `requires-python = ">=3.11,<3.13"` — incompatible with MLS's clean `worker/pyproject.toml` (`<3.14`) and bloats the venv by >1.5 GB |

**Verdict for `19n` / `19o`:**
- **Do NOT add `subroformer` or `coremltools` to `worker/pyproject.toml`.**
- In `19n`, `worker/` handles the 5 MLX separators/de-reverb (`mel-roformer-kim-vocal-2-mlx` + the 4 `mobiusNT/` BS-RoFormer repos) and both MLX aligners (`mms-300m` + `Qwen3-ForcedAligner`). If `align_karaoke_syllables` receives `vocalIsolationModel == "archimickey/SubRoformer"`, the worker first checks for the Swift-generated `Cache/<id>/stage15/vocal_isolated/SubRoformer.wav` (reusing it immediately!), and only raises a clear structured error if neither the cached stem nor an optional user-installed `subroformer` CLI exists.
- In `19o`, Swift implements the native `CoreML` (`MLComputeUnits.cpuAndGPU`) + `Accelerate`/`vDSP` SubRoformer runner in `MultiLockOnSystemKit` (downloading ONLY `coreml/base-4stem-perceptual-200k-fp16-v1/{config.yaml,conversion.json,dsp.safetensors,mask.mlmodelc/**}` — ~220 MB instead of the 1.6 GB full repo!) and writes `SubRoformer.wav` into `Cache/<id>/stage15/vocal_isolated/` prior to calling the worker aligner.

---

## 5. Japanese Mora/Romaji & Macron Normalization for `mms-300m` Karaoke

Verified directly from `mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32/{config.json,vocab.json,tokenizer_config.json}` and the upstream training notebook (`NextFire/ml-playground/mms/finetune.ipynb`).

### 5.1 Exact Vocabulary & Frame Stride

- **Vocab (`vocab.json` + `added_tokens.json`, `vocab_size = 32`):**
  - `0`: `"|"` (word delimiter, `replace_word_delimiter_char = " "`)
  - `1..26`: `"a"` .. `"z"` (strictly lowercase ASCII)
  - `27`: `"'"` (ASCII apostrophe — used for `n'` before vowels/`y` and English contractions)
  - `28`: `"[UNK]"`
  - `29`: `"[PAD]"` (**CTC blank / non-sung frame token** — `config.json: "pad_token_id": 29`)
  - `30`: `"<s>"`, `31`: `"</s>"`
- **Audio & Stride:**
  - `sampling_rate = 16000 Hz`, mono `float32`, zero-mean unit-variance normalized (`do_normalize = true`).
  - 7-layer CNN feature encoder: `conv_kernel = (10, 3, 3, 3, 3, 2, 2)`, `conv_stride = (5, 2, 2, 2, 2, 2, 2)`.
  - Total stride = `5 × 2⁶ = 320` samples = **`20.0 ms` per frame (`50.0 Hz`)**; receptive field = `400` samples (`25.0 ms`).
  - Exact output frame count for `L` input samples:
    ```python
    def feat_extract_output_length(num_samples: int) -> int:
        length = num_samples
        for kernel, stride in ((10, 5), (3, 2), (3, 2), (3, 2), (3, 2), (2, 2), (2, 2)):
            length = (length - kernel) // stride + 1
        return max(0, length)
    ```
  - Frame `t` maps to `(t * 320) / 16000.0 = t * 0.020` s (or `t * duration_sec / output_length` across the slice, matching `finetune.ipynb`'s `frames_per_ms = output_length / duration_ms`).
  - Training objective: frame-level **Focal Loss (`gamma=2`) + z-loss (`1e-4`)** over `[PAD]` (29) on non-sung frames and uniformly distributed character IDs across each syllable's `[start_frame, end_frame)`. Maximum training clip length = `300 s`.

### 5.2 Exact Normalization Rules (Training Alignment vs. MLS Display Invariant)

**Invariant:** Normalization applies **only** to the internal token IDs fed to the CTC Viterbi trellis. Returned `WorkerKaraokeSyllableSpan.text` **must preserve the exact syllable strings from `payload.syllables`** (never rewrite user lyrics).

Upstream `NextFire` training normalizer (`finetune.ipynb`):
```python
def normalize_mms_romaji(text: str) -> str:
    text = text.casefold()
    text = text.replace("’", "'").replace("‘", "'")
    text = unicodedata.normalize("NFKD", text)
    text = text.encode("ascii", "ignore").decode("ascii")
    text = re.sub(r"[^a-z']", " ", text)
    return re.sub(r" +", " ", text).strip()
```

| Input Case | MLS `hepburn.py` Output (from Kana/Kanji) | Aligner Token Sequence for `mms-300m` | Notes |
| --- | --- | --- | --- |
| Kana/Kanji input (e.g. `君の声` / `きみのこえ`) | `segment_syllables(text)` → `["ki","mi","no","ko","e"]` (ASCII Modified Hepburn) | `k i`, `m i`, `n o`, `k o`, `e` (optional `\|` between words) | `hepburn.py` (`cutlet` `use_foreign_spelling=False`) emits lowercase ASCII without macrons |
| Long vowels in ASCII Hepburn (`ou`, `uu`, `ei`, `aa`, `ii`) | `ou`, `uu`, `ei`, `aa`, `ii` | Keep as-is (`o u`, `u u`, `e i`, `a a`, `i i`) | Karaoke Mugen ASS lyrics predominantly use ASCII Hepburn (`ou`/`uu`) |
| Pre-romanized input with macrons (`ō`, `ū`, `ā`, `ē`, `ī`) or circumflexes (`ô`, `û`) | N/A (user-supplied Romaji) | **Strip combining diacritic via `NFKD` → single vowel (`o`, `u`, `a`, `e`, `i`)** | Matches `NextFire`'s exact `normalize_str` (`NFKD` + ASCII ignore) seen during training on macronized Karaoke Mugen songs! Do **not** expand `ō → ou` for the aligner tokens |
| Syllabic `ん` before vowel/`y` (`n'`, `n’`) | `n'` (e.g. `shin'ai`) | Keep `'` as token `27` (`n '`) | Apostrophe `'` is explicitly token `27` in `vocab.json`; normalize curly `’`/`‘` → `'` |
| Doubled `nn` (`konnichiwa` or `nn`) | `n` + `n...` | Keep both `n` (`14, 14`) | Valid consecutive identical tokens in CTC trellis (separated by blank `29` if repeated) |
| Sokuon `っ` before consonant (`きっと`, `こっち`) | `kitto` (`ki`, `tto`) / `kotchi` (`ko`, `tchi`) | `k i`, `t t o` / `k o`, `t c h i` | Standard Hepburn geminate (`kk`, `tt`, `pp`, `ss`, `tch`); standalone trailing `っ` (vocal glottal stop, empty after `normalize_mms_romaji`) produces 0 tokens and inherits a zero-duration boundary at the previous syllable's end (`confidence = 0.0`) |
| Prolonged sound mark `ー` (katakana) | Extended preceding vowel (`a`/`i`/`u`/`e`/`o`) | Emitted vowel token (`1..26`) | Handled automatically when romanized via `hepburn.py` |
| Punctuation / spaces / symbols | Stripped or space | Non-`[a-z']` → space (`\|`, token `0`) | Word boundaries allow optional `\|` (`0`) and `[PAD]` (`29`) in the CTC trellis; **no `\|` inside multi-mora words** when `splitMorae=true` |
| Empty syllable after normalization (e.g. punctuation-only) | `""` | Skip in trellis; emit zero-length span at previous syllable end (`confidence = 0.0`) | Matches `WorkerProtocol+V130.swift` contract |

### 5.3 Raw-Mix Default vs. Optional `compareRawAndDry`

- **Raw-mix default:** `NextFire/mms-300m-ForcedAligner-karaoke-ja-Latn` was fine-tuned on **raw unseparated karaoke songs** (`NextFire/karaoke-mugen-timings`, full BGM + vocals). Therefore `KaraokePipelineConfiguration.vocalIsolation` defaults to `.rawMix` (`"off"`).
- **CTC forced-alignment trellis & confidence score:**
  - Build expanded label sequence from the syllables of the line (recording `[char_start_idx, char_end_idx)` per syllable), interleaving `blank = 29` (`[PAD]`) between every token (and optional `0` `|` at word boundaries).
  - Run monotonic Viterbi DP over `log_probs = mx.log_softmax(logits[0], axis=-1)` (`[T, 32]`) on the padded line slice (`[max(0, startMs - 1500), min(durMs, endMs + 1500)]` ms).
  - Map each syllable's first and last aligned non-blank character frame `[f_start, f_end]` to seconds (`slice_start_s + f * 0.020`), clamping monotonically within `[startMs/1000, endMs/1000]`.
  - Compute per-syllable confidence as `float(np.exp(mean(log_probs[frame, token_id])))` across the syllable's aligned frames (`0.0..1.0`).
- **When `compareRawAndDry = true` (only active when `vocalIsolationModel != nil`):**
  1. Ensure dry stem is cached (Phases A/B) and unloaded before loading the aligner (Phase C).
  2. With the single aligner resident, align the **raw mix** slice and then the **cached dry stem** slice (calling `reclaim_mlx_memory()` between the two passes).
  3. Compare mean syllable confidence across all non-empty syllables of the line (plus sanity check that spans are non-degenerate, i.e., `end > start` for ≥ 80% of syllables). Pick the higher-confidence result; on a near-tie (`|conf_dry - conf_raw| < 0.02`), prefer raw mix for `mms-300m` (matches training domain) and dry stem for `Qwen3-ForcedAligner` (speech-trained, benefits from cleaner vocals).

---

## 6. Exact License & Attribution Strings for `THIRD_PARTY_NOTICES.md`

When `19n`/`19o` wire these models into `EngineRegistry` / Settings > Dependencies, add the following rows under `## Downloaded Models` in `THIRD_PARTY_NOTICES.md`:

| Project | License | Use in MLS |
| --- | --- | --- |
| [mlx-community/mel-roformer-kim-vocal-2-mlx](https://huggingface.co/mlx-community/mel-roformer-kim-vocal-2-mlx) (MLX conversion of [KimberleyJSN/melbandroformer](https://huggingface.co/KimberleyJSN/melbandroformer), Copyright © 2025–2026 Kimberley Jensen; conversion © 2026 Xocialize) | MIT (relicensed from GPL-3.0 on 2026-04-22) | Optional Karaoke Pipeline default vocal separator (all voices, 44.1 kHz stereo) via `mlx-audio`. |
| [mobiusNT/karaoke-bs-roformer-mlx](https://huggingface.co/mobiusNT/karaoke-bs-roformer-mlx) (MLX conversion of [anvuew/karaoke_bs_roformer](https://huggingface.co/anvuew/karaoke_bs_roformer)) and [mobiusNT/dereverb-bs-roformer-mlx](https://huggingface.co/mobiusNT/dereverb-bs-roformer-mlx) (MLX conversion of [anvuew/dereverb_bs_roformer](https://huggingface.co/anvuew/dereverb_bs_roformer)) | GPL-3.0 | Optional Karaoke Pipeline lead/backing vocal separation and vocal de-reverb (44.1 kHz stereo). |
| [mobiusNT/bs-roformer-karaoke-mlx](https://huggingface.co/mobiusNT/bs-roformer-karaoke-mlx) (MLX conversion of [becruily/bs-roformer-karaoke](https://huggingface.co/becruily/bs-roformer-karaoke)) and [mobiusNT/bs-roformer-viperx-ep317-mlx-fp32](https://huggingface.co/mobiusNT/bs-roformer-viperx-ep317-mlx-fp32) (MLX conversion of `model_bs_roformer_ep_317_sdr_12.9755.ckpt` from `TRvlvr/model_repo`, config from [ZFTurbo/Music-Source-Separation-Training](https://github.com/ZFTurbo/Music-Source-Separation-Training), MIT) | As stated by each upstream model card (unspecified upstream license; no additional rights granted) | Optional Karaoke Pipeline lead/backing and idol/duet vocal separation (44.1 kHz stereo). Downloaded on demand by the user and not redistributed. |
| [mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32](https://huggingface.co/mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32) (MLX conversion of [NextFire/mms-300m-ForcedAligner-karaoke-ja-Latn](https://huggingface.co/NextFire/mms-300m-ForcedAligner-karaoke-ja-Latn), fine-tuned from [facebook/mms-300m](https://huggingface.co/facebook/mms-300m) on [NextFire/karaoke-mugen-timings](https://huggingface.co/datasets/NextFire/karaoke-mugen-timings)) | CC-BY-NC-SA-4.0 (fine-tune) and CC-BY-NC-4.0 (base `facebook/mms-300m`; non-commercial use only) | Optional Karaoke Pipeline default Japanese romaji syllable forced aligner (16 kHz mono, raw-mix default). Downloaded on demand by the user and not redistributed. |
| [mlx-community/Qwen3-ForcedAligner-0.6B-bf16](https://huggingface.co/mlx-community/Qwen3-ForcedAligner-0.6B-bf16) (MLX conversion of [Qwen/Qwen3-ForcedAligner-0.6B](https://huggingface.co/Qwen/Qwen3-ForcedAligner-0.6B)) | Apache-2.0 | Optional Karaoke Pipeline multilingual forced aligner (11 languages, 16 kHz mono) via `mlx-audio`. |
| [archimickey/SubRoformer](https://huggingface.co/archimickey/SubRoformer) (Copyright © 2026 ArchiMickey, [ArchiMickey/SubRoformer](https://github.com/ArchiMickey/SubRoformer), [arXiv:2611.08130](https://arxiv.org/abs/2611.08130)) | MIT (weights & Core ML artifacts). **Dataset notice:** upstream training used [MUSDB18-HQ](https://sigsep.github.io/datasets/musdb.html) (academic/non-commercial dataset terms and track-level licenses) plus internal tracks; users should review dataset terms separately for their intended use. | Optional Karaoke Pipeline 48 kHz 4-stem separator (`vocals`, `bass`, `drums`, `other`) via native Core ML (`mask.mlmodelc` + `dsp.safetensors`). |

Also add to `## Architectural References` if `worker/bs_roformer.py` follows the architecture:
- **[lucidrains/BS-RoFormer](https://github.com/lucidrains/BS-RoFormer)** (MIT) and **[ssmall256/mlx-audio-separator](https://github.com/ssmall256/mlx-audio-separator)** (MIT): Reference BS-RoFormer layer structure and converted `.safetensors` key schema for the pure-MLX `bs_roformer.py` inference module (not a runtime dependency).

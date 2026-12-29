"""Opt-in local vocal isolation pre-ASR (zero new mandatory Python dependencies).

Supports three modes:
- "off" (default): no-op, passes source WAV straight through untouched.
- "spectral_vocal_focus": built-in deterministic local isolator using numpy/wave:
  center-channel vocal extraction (Mid-Side spectral subtraction for stereo) +
  speech-band (85 Hz - 8 kHz) shaping + adaptive Wiener noise-floor attenuation,
  outputting a 16 kHz mono 16-bit PCM WAV under the job's confined Cache/ directory.
- "neural_if_installed": detects a local `audio-separator` or `demucs` executable
  without triggering silent downloads, runs with explicit timeout and accelerator
  memory teardown in `finally`, and falls back cleanly to `spectral_vocal_focus`
  with a structured warning if unavailable.
"""

from __future__ import annotations

import math
import re
import resource
from concurrent.futures import CancelledError
import os
import shutil
import subprocess
import sys
import tempfile
import time
import wave
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Sequence

import numpy as np

from multi_lock_on_system_worker.bs_roformer import (
    DEFAULT_SAMPLE_RATE as MLX_STEREO_SAMPLE_RATE,
    BSRoFormerError,
    load_bs_roformer,
    ola_separate_stereo,
)
from multi_lock_on_system_worker.memory import (
    MemoryReleaseReport,
    reclaim_mlx_memory,
    release_accelerator_memory,
)
from multi_lock_on_system_worker.safety import (
    MAX_AUDIO_BYTES,
    atomic_output,
    confined_directory,
    confined_file,
    local_subprocess_environment,
    private_copy,
    redact,
    trusted_roots,
)

VOCAL_ISOLATION_MODES = frozenset({"off", "spectral_vocal_focus", "neural_if_installed"})
MAX_WAV_BYTES = MAX_AUDIO_BYTES
TARGET_SAMPLE_RATE = 16_000

# v1.3.0 confirmed Hugging Face repositories (docs/reference/v130-worker-mlx-models.md)
MEL_ROFORMER_KIM_VOCAL_2_REPO = "mlx-community/mel-roformer-kim-vocal-2-mlx"
BS_ROFORMER_KARAOKE_ANVUEW_REPO = "mobiusNT/karaoke-bs-roformer-mlx"
BS_ROFORMER_KARAOKE_BECRUILY_REPO = "mobiusNT/bs-roformer-karaoke-mlx"
BS_ROFORMER_DEREVERB_ANVUEW_REPO = "mobiusNT/dereverb-bs-roformer-mlx"
BS_ROFORMER_VIPERX_EP317_REPO = "mobiusNT/bs-roformer-viperx-ep317-mlx-fp32"
SUBROFORMER_REPO = "archimickey/SubRoformer"

MEL_ROFORMER_REPOS = frozenset({MEL_ROFORMER_KIM_VOCAL_2_REPO})
BS_ROFORMER_REPOS = frozenset(
    {
        BS_ROFORMER_KARAOKE_ANVUEW_REPO,
        BS_ROFORMER_KARAOKE_BECRUILY_REPO,
        BS_ROFORMER_DEREVERB_ANVUEW_REPO,
        BS_ROFORMER_VIPERX_EP317_REPO,
    }
)
MLX_VOCAL_ISOLATION_REPOS = MEL_ROFORMER_REPOS | BS_ROFORMER_REPOS
DEREVERB_REPOS = frozenset({BS_ROFORMER_DEREVERB_ANVUEW_REPO})
MEL_ROFORMER_DEFAULT_CHUNK_SIZE = 352_800  # 8.0 s at 44.1 kHz
MEL_ROFORMER_DEFAULT_OVERLAP = 2
SHOOTOUT_DEFAULT_DURATION_MS = 30_000
SHOOTOUT_MIN_DURATION_MS = 1_000
SHOOTOUT_MAX_DURATION_MS = 60_000


class VocalIsolationError(RuntimeError):
    """Raised when vocal isolation receives invalid/unsafe paths or unreadable audio."""


@dataclass(frozen=True)
class VocalIsolationResult:
    mode: str
    applied: bool
    backend: str
    output_wav_path: Path
    warning: str | None = None
    memory_released: bool = False

    def to_dict(self) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "mode": self.mode,
            "applied": self.applied,
            "backend": self.backend,
            "outputWavPath": str(self.output_wav_path),
            "memoryReleased": self.memory_released,
        }
        if self.warning:
            payload["warning"] = self.warning
        return payload


def normalize_vocal_isolation_mode(raw: Any) -> str:
    cleaned = str(raw or "off").strip().lower()
    if cleaned in VOCAL_ISOLATION_MODES:
        return cleaned
    return "off"


def validate_wav_input_path(
    wav_path: Path,
    allowed_roots: Sequence[Path] | None = None,
) -> Path:
    """Validates a regular, non-symlink WAV path confined to `allowed_roots` when supplied."""
    if not wav_path.is_absolute() or ".." in wav_path.parts:
        raise VocalIsolationError("Unsafe WAV path: must be absolute with no parent traversal.")
    try:
        with confined_file(wav_path, allowed_roots, MAX_WAV_BYTES) as file:
            if not os.fstat(file.fileno()).st_size:
                raise VocalIsolationError("Empty audio WAV.")
    except (OSError, ValueError, OverflowError) as exc:
        raise VocalIsolationError("Unsafe WAV input.") from exc
    return wav_path


def detect_local_neural_separator() -> tuple[str, str] | None:
    """Detects a locally installed neural vocal separator (`audio-separator` or `demucs`) without network I/O."""
    search_dirs: list[str] = []
    exe_dir = str(Path(sys.executable).resolve().parent)
    if exe_dir:
        search_dirs.append(exe_dir)
    path_env = os.environ.get("PATH", "")
    if path_env:
        search_dirs.extend(path_env.split(os.pathsep))
    combined_path = os.pathsep.join(search_dirs)

    for tool_name in ("audio-separator", "demucs"):
        found = shutil.which(tool_name, path=combined_path)
        if found:
            candidate = Path(found)
            if candidate.is_file() and os.access(candidate, os.X_OK):
                return (tool_name, str(candidate))
    return None


BLOCK_FRAMES = 32768
OVERLAP = 2048
MAX_DURATION_SECONDS = 8 * 3600


def _decode_pcm(raw: bytes, sampwidth: int, n_channels: int) -> np.ndarray:
    if sampwidth == 1:
        samples = (np.frombuffer(raw, dtype=np.uint8).astype(np.float32) - 128.0) / 128.0
    elif sampwidth == 2:
        samples = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0
    elif sampwidth == 3:
        raw_u8 = np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3)
        packed = (
            raw_u8[:, 0].astype(np.int32)
            | (raw_u8[:, 1].astype(np.int32) << 8)
            | (raw_u8[:, 2].astype(np.int32) << 16)
        )
        packed = np.where(packed >= 0x800000, packed - 0x1000000, packed)
        samples = packed.astype(np.float32) / 8388608.0
    elif sampwidth == 4:
        samples = np.frombuffer(raw, dtype="<i4").astype(np.float32) / 2147483648.0
    else:
        raise VocalIsolationError(f"Unsupported WAV sample width: {sampwidth} bytes.")

    return samples.reshape(-1, n_channels)


def _stft(signal: np.ndarray, n_fft: int, hop: int) -> tuple[np.ndarray, int]:
    orig_len = signal.size
    if orig_len == 0:
        return np.zeros((0, n_fft // 2 + 1), dtype=np.complex64), 0
    pad = n_fft // 2
    padded = np.pad(signal, (pad, pad + n_fft), mode="reflect" if orig_len > 1 else "constant")
    n_frames = 1 + max(0, (padded.size - n_fft) // hop)
    window = np.hanning(n_fft).astype(np.float32)
    indices = np.arange(n_fft, dtype=np.int64)[None, :] + (np.arange(n_frames, dtype=np.int64) * hop)[:, None]
    frames = padded[indices] * window[None, :]
    spec = np.fft.rfft(frames, n=n_fft, axis=1)
    return spec, orig_len


def _istft(spec: np.ndarray, n_fft: int, hop: int, orig_len: int) -> np.ndarray:
    if orig_len == 0 or spec.shape[0] == 0:
        return np.zeros(orig_len, dtype=np.float32)
    window = np.hanning(n_fft).astype(np.float32)
    frames = np.fft.irfft(spec, n=n_fft, axis=1).astype(np.float32) * window[None, :]
    out_len = (spec.shape[0] - 1) * hop + n_fft
    out = np.zeros(out_len, dtype=np.float64)
    win_sq = np.zeros(out_len, dtype=np.float64)
    w2 = (window * window).astype(np.float64)
    for idx in range(spec.shape[0]):
        start = idx * hop
        out[start : start + n_fft] += frames[idx]
        win_sq[start : start + n_fft] += w2
    nonzero = win_sq > 1e-8
    out[nonzero] /= win_sq[nonzero]
    pad = n_fft // 2
    return out[pad : pad + orig_len].astype(np.float32)


def _speech_band_mask(freqs: np.ndarray) -> np.ndarray:
    """Smooth speech-band mask emphasizing 85 Hz - 8 kHz and rolling off sub-bass rumble."""
    mask = np.ones_like(freqs, dtype=np.float32)
    low_cut = 85.0
    high_cut = 7800.0
    low_idx = freqs < low_cut
    if np.any(low_idx):
        ratio = np.clip(freqs[low_idx] / low_cut, 0.0, 1.0)
        mask[low_idx] = 0.08 + 0.92 * (ratio ** 2)
    high_idx = freqs > high_cut
    if np.any(high_idx):
        nyquist = max(high_cut + 1.0, float(freqs[-1]))
        ratio = np.clip((freqs[high_idx] - high_cut) / max(1.0, nyquist - high_cut), 0.0, 1.0)
        mask[high_idx] = 1.0 - 0.80 * (ratio ** 2)
    return mask


def _focus_block(samples: np.ndarray, out_rate: int) -> np.ndarray:
    n_channels = samples.shape[1]
    n_fft = 1024
    hop = 256
    eps = 1e-8

    if n_channels >= 2:
        left = samples[:, 0]
        right = samples[:, 1]
        mid = 0.5 * (left + right)
        side = 0.5 * (left - right)

        mid_spec, orig_len = _stft(mid, n_fft, hop)
        side_spec, _ = _stft(side, n_fft, hop)

        mid_mag = np.abs(mid_spec)
        side_mag = np.abs(side_spec)
        # ADRess / Mid-Side magnitude subtraction + smooth Wiener gain:
        # Center vocal has side_mag ~= 0 -> gain ~= 1.0; hard-panned or wide BGM has
        # side_mag >= mid_mag -> heavily attenuated down to a small natural floor.
        clean_mag = np.maximum(0.0, mid_mag - 0.98 * side_mag)
        ms_gain = np.clip(clean_mag / (mid_mag + eps), 0.03, 1.0)
        ms_gain = ms_gain ** 1.25

        freqs = np.fft.rfftfreq(n_fft, d=1.0 / float(out_rate))
        band = _speech_band_mask(freqs)[None, :]
        # Mild stationary noise-floor Wiener smoothing on residual center BGM
        residual_psd = (mid_mag * ms_gain) ** 2
        if residual_psd.shape[0] >= 8:
            noise_floor = np.percentile(residual_psd, 12, axis=0, keepdims=True)
            wiener = np.clip((residual_psd - 0.55 * noise_floor) / (residual_psd + eps), 0.12, 1.0)
        else:
            wiener = 1.0

        isolated_spec = mid_spec * ms_gain * band * wiener
        isolated = _istft(isolated_spec, n_fft, hop, orig_len)
    else:
        mono = samples[:, 0]
        spec, orig_len = _stft(mono, n_fft, hop)
        psd = np.abs(spec) ** 2
        freqs = np.fft.rfftfreq(n_fft, d=1.0 / float(out_rate))
        band = _speech_band_mask(freqs)[None, :]
        if psd.shape[0] >= 8:
            noise_floor = np.percentile(psd, 15, axis=0, keepdims=True)
            wiener = np.clip((psd - 0.85 * noise_floor) / (psd + eps), 0.12, 1.0)
        else:
            wiener = 1.0
        isolated = _istft(spec * band * wiener, n_fft, hop, orig_len)

    # Preserve vocal level without clipping
    peak = float(np.max(np.abs(isolated))) if isolated.size else 0.0
    if peak > 0.99 and math.isfinite(peak):
        isolated = isolated * (0.98 / peak)

    return isolated


def _wav_frames(file, wf) -> int:
    """The frames that are really in `file`. Call it right after `wave.open`, while `file` is at the first sample.

    A WAV that was written to a pipe says `0xFFFFFFFF` for the length of its data, about 37 hours at 16 kHz mono.
    """
    available = max(0, os.fstat(file.fileno()).st_size - file.tell())
    return min(wf.getnframes(), available // (wf.getnchannels() * wf.getsampwidth()))


def _wav_budget(wf, frames: int, out_rate: int) -> int:
    rate = wf.getframerate()
    channels, width = wf.getnchannels(), wf.getsampwidth()
    if not (8000 <= rate <= 192000 and 8000 <= out_rate <= 48000 and 1 <= channels <= 8 and 1 <= width <= 4):
        raise VocalIsolationError("Unsupported WAV format or sample rate.")
    total = round(frames * out_rate / rate)
    if (frames > MAX_DURATION_SECONDS * rate or frames * channels * width > MAX_WAV_BYTES
            or total * 2 > MAX_WAV_BYTES):
        raise VocalIsolationError("WAV exceeds the audio frame budget.")
    return total


def _resampled_block(wf, frames: int, start: int, end: int, out_rate: int) -> np.ndarray:
    # Use absolute sample positions, so a nonintegral rate ratio never drifts at a seam.
    positions = np.arange(start, end, dtype=np.float64) * wf.getframerate() / out_rate
    first = int(positions[0])
    count = min(frames, int(positions[-1]) + 2) - first
    wf.setpos(first)
    raw = wf.readframes(count)
    if len(raw) != count * wf.getnchannels() * wf.getsampwidth():
        raise VocalIsolationError("Truncated WAV data.")
    data = _decode_pcm(raw, wf.getsampwidth(), wf.getnchannels())
    if wf.getframerate() == out_rate:
        return data[:end - start]
    x = np.arange(first, first + count)
    return np.column_stack([np.interp(positions, x, column) for column in data.T]).astype(np.float32)


def _stream_wav(source: Path, destination: Path, roots, rate: int, *, spectral: bool,
                cancelled: Callable[[], bool] | None = None) -> Path:
    if source == destination or (destination.exists() and source.samefile(destination)):
        raise VocalIsolationError("Refusing to replace source audio.")
    try:
        with confined_file(source, roots, MAX_WAV_BYTES) as file, wave.open(file, "rb") as wf:
            frames = _wav_frames(file, wf)
            total = _wav_budget(wf, frames, rate)
            with atomic_output(destination) as output, wave.open(output, "wb") as writer:
                writer.setparams((1, 2, rate, total, "NONE", "not compressed"))
                tail = None
                fade = np.linspace(0, 1, OVERLAP, dtype=np.float32)
                start = 0
                # The analysis window has a 256-sample hop. Keep blocks phase aligned
                # and blend the carried synthesis tail before emitting each new block.
                while start < total:
                    if cancelled and cancelled():
                        raise CancelledError()
                    end = min(start + BLOCK_FRAMES, total)
                    block = _resampled_block(wf, frames, start, end, rate)
                    signal = _focus_block(block, rate) if spectral else block.mean(axis=1)
                    if tail is not None:
                        signal[:OVERLAP] = tail * (1 - fade) + signal[:OVERLAP] * fade
                    emit = end - start if end == total else BLOCK_FRAMES - OVERLAP
                    tail = signal[emit:].copy()
                    writer.writeframesraw(np.rint(np.clip(signal[:emit], -1, 1) * 32767).astype("<i2").tobytes())
                    start += emit
    except (OSError, ValueError, OverflowError, EOFError, wave.Error) as exc:
        raise VocalIsolationError("Unsafe or corrupt audio.") from exc
    return destination


def isolate_vocals_spectral(
    input_wav_path: Path, output_wav_path: Path, *,
    allowed_roots: Sequence[Path] | None = None, target_sample_rate: int = TARGET_SAMPLE_RATE,
    cancelled: Callable[[], bool] | None = None,
) -> Path:
    return _stream_wav(input_wav_path, output_wav_path, allowed_roots, target_sample_rate,
                       spectral=True, cancelled=cancelled)


def _positive_vocal(path: Path, tool: str) -> bool:
    if path.is_symlink() or not path.is_file():
        return False
    stem = path.stem.lower()
    if tool == "demucs":
        return stem == "vocals"
    if re.search(r"(^|[^a-z])(no|non|minus|instrumental|accompaniment|other|drums|bass)([^a-z]|$)", stem):
        return False
    return bool(re.fullmatch(r"vocals|.+[_ -](?:vocals|\(vocals\))(?:[_ -].+)?", stem))


def _run_neural_separator_cli(
    tool_name: str,
    executable: str,
    input_wav: Path,
    output_wav: Path,
    *,
    timeout_seconds: int = 600,
) -> Path:
    """Invokes a locally installed `audio-separator` or `demucs` binary strictly offline."""
    env = local_subprocess_environment()
    env["HF_HUB_OFFLINE"] = "1"
    env["TRANSFORMERS_OFFLINE"] = "1"

    with tempfile.TemporaryDirectory(prefix="mlos-neural-iso-", dir=str(output_wav.parent)) as work_dir:
        work_path = Path(work_dir)
        if tool_name == "demucs":
            cmd = [
                executable,
                "--two-stems",
                "vocals",
                "-o",
                str(work_path),
                str(input_wav),
            ]
        else:
            cmd = [
                executable,
                str(input_wav),
                "--single_stem",
                "Vocals",
                "--output_format",
                "WAV",
                "--output_dir",
                str(work_path),
            ]

        proc = subprocess.run(
            cmd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            timeout=timeout_seconds, check=False,
        )
        if proc.returncode != 0:
            raise VocalIsolationError(f"{tool_name} exited with status {proc.returncode}.")

        selected = None
        for candidate in work_path.rglob("*.wav"):
            if _positive_vocal(candidate, tool_name):
                if selected is not None:
                    raise VocalIsolationError("Ambiguous vocal WAV stems.")
                selected = candidate
        if selected is None:
            raise VocalIsolationError("No positive vocal WAV stem.")
        return _stream_wav(selected, output_wav, [work_path], TARGET_SAMPLE_RATE, spectral=False)


def _stem_folder(folder: str | Path | None, internal_roots: Sequence[Path] | None) -> Path:
    """Where the stems go. `internal_roots` come from the calling worker code, never from a request."""
    try:
        return confined_directory(str(folder) if folder else None, trusted_roots(*(internal_roots or ())), "vocal_isolated")
    except ValueError as exc:
        raise VocalIsolationError(f"Vocal output folder rejected: {exc}") from exc


def isolate_vocals(
    input_wav_path: Path,
    output_dir: Path,
    *,
    mode: str = "off",
    allowed_roots: Sequence[Path] | None = None,
    detect_fn: Callable[[], tuple[str, str] | None] | None = None,
    neural_runner: Callable[[str, str, Path, Path], Path] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    cancelled: Callable[[], bool] | None = None,
) -> VocalIsolationResult:
    """Applies opt-in vocal isolation into `output_dir`, preserving raw source media untouched."""
    normalized_mode = normalize_vocal_isolation_mode(mode)
    validated_in = validate_wav_input_path(input_wav_path, allowed_roots=allowed_roots)

    if normalized_mode == "off":
        return VocalIsolationResult(
            mode="off",
            applied=False,
            backend="none",
            output_wav_path=validated_in,
        )

    confined_out_dir = _stem_folder(output_dir, allowed_roots)
    stem = "".join(c if c.isalnum() or c in ("-", "_") else "_" for c in validated_in.stem)[:48] or "audio"

    warning = None
    released = False
    if normalized_mode == "neural_if_installed":
        detected = (detect_fn or detect_local_neural_separator)()
        if detected is None:
            warning = "Local neural vocal separator is not installed; fell back to Spectral Vocal Focus."
        else:
            tool_name, executable = detected
            neural_out = confined_out_dir / f"{stem}_vocal_{tool_name.replace('-', '_')}.wav"
            try:
                if cancelled and cancelled():
                    raise CancelledError()
                with confined_file(validated_in, allowed_roots, MAX_WAV_BYTES) as source, wave.open(source, "rb") as wf:
                    _wav_budget(wf, _wav_frames(source, wf), TARGET_SAMPLE_RATE)
                written = (neural_runner or _run_neural_separator_cli)(tool_name, executable, validated_in, neural_out)
            except CancelledError:
                raise
            except Exception as exc:
                warning = f"Local neural separator ({tool_name}) failed ({redact(exc)}); fell back to Spectral Vocal Focus."
            finally:
                report = release_accelerator_memory(f"vocal_isolation_{tool_name}")
                released = report.released_any
                if on_memory:
                    on_memory(report)
            if warning is None:
                return VocalIsolationResult(normalized_mode, True, tool_name, written, memory_released=released)

    spectral_out = confined_out_dir / f"{stem}_vocal_spectral.wav"
    written = isolate_vocals_spectral(validated_in, spectral_out, allowed_roots=allowed_roots, cancelled=cancelled)
    return VocalIsolationResult(normalized_mode, True, "spectral_vocal_focus", written, warning, released)


# MARK: - v1.3.0 MLX Vocal Separation, De-Reverb & 30-Second Shootout


@dataclass(frozen=True)
class KaraokeDryStemResult:
    output_wav_path: Path
    cache_hit: bool
    used_subroformer_cache: bool
    phases_run: tuple[str, ...] = ()
    memory_releases: tuple[str, ...] = ()
    warnings: tuple[str, ...] = ()


def model_cache_basename(model_spec: str) -> str:
    """Extracts the canonical basename matching `KaraokePipelineConfiguration.dryStemFileName`."""
    cleaned = str(model_spec or "").strip().rstrip("/")
    if not cleaned:
        return ""
    last = cleaned.split("/")[-1]
    if "--" in last:
        last = last.split("--", 1)[-1]
    return last


def dry_stem_filename(vocal_model: str, dereverb_model: str | None = None) -> str:
    """Builds `<sep>.wav` or `<sep>+<dereverb>.wav` matching Swift `dryStemFileName`."""
    parts = [model_cache_basename(vocal_model)]
    if dereverb_model and str(dereverb_model).strip():
        parts.append(model_cache_basename(dereverb_model))
    safe_parts = [
        "".join(c if c.isalnum() or c in ("-", "_", ".") else "_" for c in p).strip(".") or "model"
        for p in parts
        if p
    ]
    return "+".join(safe_parts) + ".wav"


def is_valid_cached_wav(path: Path, allowed_roots: Sequence[Path] | None = None) -> bool:
    """Returns True if `path` is a non-symlink, non-empty readable PCM WAV inside `allowed_roots` when supplied."""
    try:
        with confined_file(path, allowed_roots, MAX_WAV_BYTES) as file, wave.open(file, "rb") as wf:
            return wf.getnframes() > 0 and wf.getframerate() > 0 and wf.getnchannels() >= 1
    except (OSError, ValueError, OverflowError, wave.Error, EOFError):
        return False


def _has_model_config(folder: Path) -> bool:
    """BS-RoFormer repositories have a YAML config and no `config.json`. A dangling link into `blobs/` does not count."""
    return any(path.is_file() for pattern in ("config.json", "*.yaml", "*.yml") for path in folder.glob(pattern))


def resolve_local_audio_model_dir(model_spec: str) -> Path:
    """Resolves a local model directory strictly offline (never downloads from Hugging Face)."""
    raw = str(model_spec or "").strip()
    if not raw:
        raise VocalIsolationError("Missing audio separation model path or repository ID.")
    direct = Path(raw)
    env_roots = [Path(root) for key in ("MLOS_MODELS_DIR", "HF_HUB_CACHE", "HF_HOME") if (root := os.environ.get(key, "").strip())]
    if ".." in direct.parts:
        raise VocalIsolationError("Unsafe audio separation model path.")
    if direct.is_absolute() and direct.is_dir():
        # Hugging Face snapshots are links into `blobs/`, and the models folder may be on another disk, so compare real paths.
        folder = direct.resolve()
        if not any(folder.is_relative_to(root.resolve()) for root in (*env_roots, *trusted_roots())):
            raise VocalIsolationError("The audio separation model is outside the models folder.")
        return direct

    slug = raw.replace("/", "--")
    candidates: list[Path] = []
    for base in env_roots:
        candidates.extend([base / slug, base / f"models--{slug}", base / "hub" / f"models--{slug}"])
    for cand in candidates:
        if not cand.is_dir():
            continue
        snapshots = cand / "snapshots"
        revs = sorted((p for p in snapshots.iterdir() if p.is_dir()), reverse=True) if snapshots.is_dir() else []
        # The Hugging Face hub leaves folders with only `refs/` behind. They must not hide a complete copy further down.
        for folder in (*revs, cand):
            if _has_model_config(folder):
                return folder

    raise VocalIsolationError(f"{raw} is not on this Mac. Download it in Settings > Dependencies.")


def classify_separator_model(model_spec: str, model_dir: Path | None = None) -> str:
    """Classifies a separator as `subroformer`, `mel_roformer`, or `bs_roformer`."""
    base = model_cache_basename(model_spec).lower()
    raw_lower = str(model_spec or "").strip().lower()
    if "subroformer" in base or "subroformer" in raw_lower:
        return "subroformer"
    if "mel-roformer" in base or "mel_roformer" in base or "melbandroformer" in base:
        return "mel_roformer"
    if "bs-roformer" in base or "bs_roformer" in base or "dereverb-bs-roformer" in base:
        return "bs_roformer"
    if model_dir is not None and model_dir.is_dir():
        if list(model_dir.glob("*.yaml")) or list(model_dir.glob("*.yml")):
            return "bs_roformer"
        if (model_dir / "config.json").is_file():
            return "mel_roformer"
    return "bs_roformer"


def _resample_channels(samples: np.ndarray, src_rate: int, dst_rate: int) -> np.ndarray:
    """Resamples `[channels, frames]` float32 audio cleanly to `dst_rate`."""
    if src_rate == dst_rate or samples.shape[1] == 0:
        return np.ascontiguousarray(samples, dtype=np.float32)
    try:
        from scipy.signal import resample_poly  # type: ignore[import-not-found]

        g = math.gcd(int(src_rate), int(dst_rate))
        up = int(dst_rate) // g
        down = int(src_rate) // g
        out = resample_poly(samples, up, down, axis=1)
        return np.ascontiguousarray(out, dtype=np.float32)
    except Exception:
        n_in = samples.shape[1]
        n_out = max(1, int(round(n_in * float(dst_rate) / float(src_rate))))
        x_old = np.linspace(0.0, 1.0, n_in, endpoint=False, dtype=np.float64)
        x_new = np.linspace(0.0, 1.0, n_out, endpoint=False, dtype=np.float64)
        channels = [np.interp(x_new, x_old, ch).astype(np.float32) for ch in samples]
        return np.ascontiguousarray(np.stack(channels, axis=0), dtype=np.float32)


@dataclass
class PreparedPCM:
    samples: np.ndarray
    rate: int
    first_frame: int
    total_ms: int

    def stereo(self, target_sample_rate: int, start_ms: int | None = None, end_ms: int | None = None) -> np.ndarray:
        # Keep the original resampler phase and edge conditions by cutting at the native rate.
        def index(ms: int) -> int:
            return max(0, round((ms / 1000.0) * self.rate) - self.first_frame)

        decoded = self.samples[index(start_ms) if start_ms is not None else 0:index(end_ms) if end_ms is not None else None]
        right = min(1, decoded.shape[1] - 1)
        stereo = np.stack([decoded[:, 0], decoded[:, right]], axis=0)
        return _resample_channels(stereo, self.rate, target_sample_rate)


def prepare_pcm(
    wav_path: Path, *, start_ms: int | None = None, end_ms: int | None = None,
    allowed_roots: Sequence[Path] | None = None,
) -> PreparedPCM:
    validated = validate_wav_input_path(wav_path, allowed_roots=allowed_roots)
    try:
        with confined_file(validated, allowed_roots, MAX_WAV_BYTES) as file, wave.open(file, "rb") as wf:
            rate = wf.getframerate()
            n_frames = _wav_frames(file, wf)
            n_channels = wf.getnchannels()
            sampwidth = wf.getsampwidth()
            if not (8_000 <= rate <= 192_000 and 1 <= n_channels <= 8 and 1 <= sampwidth <= 4):
                raise VocalIsolationError("Unsupported WAV format or sample rate.")
            if n_frames <= 0:
                raise VocalIsolationError("Empty audio WAV.")
            if n_frames > MAX_DURATION_SECONDS * rate:
                raise VocalIsolationError("WAV exceeds the audio frame budget.")

            total_ms = int(round((n_frames * 1000.0) / float(rate)))
            first = 0 if start_ms is None else min(n_frames, max(0, int(round((max(0, start_ms) / 1000.0) * rate))))
            last = (
                n_frames
                if end_ms is None
                else min(n_frames, max(first, int(round((max(0, end_ms) / 1000.0) * rate))))
            )
            count = last - first
            if count <= 0:
                return PreparedPCM(np.empty((0, n_channels), dtype=np.float32), rate, first, total_ms)
            if count * n_channels * sampwidth > MAX_WAV_BYTES:
                raise VocalIsolationError("WAV slice exceeds the audio byte budget.")
            wf.setpos(first)
            raw = wf.readframes(count)
            if len(raw) != count * n_channels * sampwidth:
                raise VocalIsolationError("Truncated WAV data.")
            decoded = _decode_pcm(raw, sampwidth, n_channels)  # [frames, channels]
    except VocalIsolationError:
        raise
    except (OSError, ValueError, OverflowError, EOFError, wave.Error) as exc:
        raise VocalIsolationError("Unsafe or corrupt audio.") from exc

    return PreparedPCM(decoded, rate, first, total_ms)


def read_wav_stereo_f32(
    wav_path: Path,
    *,
    target_sample_rate: int = MLX_STEREO_SAMPLE_RATE,
    start_ms: int | None = None,
    end_ms: int | None = None,
    allowed_roots: Sequence[Path] | None = None,
) -> tuple[np.ndarray, int]:
    """Reads a validated PCM WAV (or time slice) as `(2, N)` float32 at `target_sample_rate`.

    Returns `(stereo_audio, total_source_duration_ms)`.
    """
    pcm = prepare_pcm(wav_path, start_ms=start_ms, end_ms=end_ms, allowed_roots=allowed_roots)
    return pcm.stereo(target_sample_rate), pcm.total_ms


def write_wav_stereo_pcm16(
    destination: Path,
    audio_stereo: np.ndarray,
    *,
    sample_rate: int = MLX_STEREO_SAMPLE_RATE,
) -> Path:
    """Atomically writes `(2, N)` float32 stereo audio as 16-bit PCM WAV."""
    arr = np.asarray(audio_stereo, dtype=np.float32)
    if arr.ndim == 1:
        arr = np.stack([arr, arr], axis=0)
    if arr.ndim != 2 or arr.shape[0] != 2:
        raise VocalIsolationError(f"Expected stereo shape (2, N), got {arr.shape}.")
    interleaved = np.empty(arr.shape[1] * 2, dtype=np.float32)
    interleaved[0::2] = arr[0]
    interleaved[1::2] = arr[1]
    pcm16 = np.rint(np.clip(interleaved, -1.0, 1.0) * 32767.0).astype("<i2")
    try:
        with atomic_output(destination) as output, wave.open(output, "wb") as wf:
            wf.setnchannels(2)
            wf.setsampwidth(2)
            wf.setframerate(int(sample_rate))
            wf.writeframes(pcm16.tobytes())
    except (OSError, ValueError, wave.Error) as exc:
        raise VocalIsolationError("Failed to write vocal isolation WAV safely.") from exc
    return destination


def load_mel_roformer_model(model_dir: Path) -> Any:
    """Loads `MelRoFormer` strictly via `MelRoFormer.from_pretrained(...)` (never `sts.utils.load_model`)."""
    try:
        import mlx.core as mx  # type: ignore[import-not-found]
        from mlx_audio.sts.models.mel_roformer import MelRoFormer  # type: ignore[import-not-found]
    except ImportError as exc:
        raise VocalIsolationError(
            "Mel-RoFormer requires mlx-audio. Install the Audio STT extra in Settings > Dependencies."
        ) from exc
    try:
        model = MelRoFormer.from_pretrained(model_dir)
        mx.eval(model.parameters())
        model.eval()
        return model
    except (OSError, ValueError, KeyError, RuntimeError) as exc:
        raise VocalIsolationError(f"Failed to load Mel-RoFormer from {model_dir.name}: {redact(exc)}") from exc


def separate_audio_with_mlx_model(
    audio_stereo: np.ndarray,
    model_spec: str,
    *,
    stage_label: str = "karaoke_vocal_isolation",
    model_loader: Callable[[str, Path], Any] | None = None,
    chunk_size_override: int | None = None,
    num_overlap_override: int | None = None,
    respect_memory_policy: bool = True,
    reclaim_fn: Callable[[], None] = reclaim_mlx_memory,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_progress: Callable[[float, int, int], None] | None = None,
    cancelled: Callable[[], bool] | None = None,
) -> tuple[np.ndarray, bool]:
    """Loads one MLX separator (`MelRoFormer` or `BSRoFormer`), runs stereo Hann OLA, and releases memory."""
    kind = classify_separator_model(model_spec)
    if kind == "subroformer":
        raise VocalIsolationError("SubRoformer must be pre-separated by Swift Core ML into SubRoformer.wav.")

    model_dir = resolve_local_audio_model_dir(model_spec)
    kind = classify_separator_model(model_spec, model_dir)

    model: Any = None
    memory_released = False
    try:
        if model_loader is not None:
            model = model_loader(kind, model_dir)
        elif kind == "mel_roformer":
            model = load_mel_roformer_model(model_dir)
        else:
            try:
                model = load_bs_roformer(model_dir, strict=True)
            except BSRoFormerError as exc:
                raise VocalIsolationError(str(exc)) from exc

        cfg = getattr(model, "config", None)
        if kind == "mel_roformer":
            default_chunk = int(getattr(cfg, "chunk_size", MEL_ROFORMER_DEFAULT_CHUNK_SIZE))
            default_overlap = int(getattr(cfg, "num_overlap", MEL_ROFORMER_DEFAULT_OVERLAP))
        else:
            default_chunk = int(getattr(cfg, "chunk_size", MEL_ROFORMER_DEFAULT_CHUNK_SIZE))
            default_overlap = int(getattr(cfg, "num_overlap", MEL_ROFORMER_DEFAULT_OVERLAP))

        chunk_size = int(chunk_size_override) if chunk_size_override is not None else default_chunk
        num_overlap = int(num_overlap_override) if num_overlap_override is not None else default_overlap

        separated = ola_separate_stereo(
            model,
            audio_stereo,
            chunk_size=chunk_size,
            num_overlap=num_overlap,
            respect_memory_policy=respect_memory_policy,
            reclaim_fn=reclaim_fn,
            cancelled=cancelled,
            on_progress=on_progress,
        )
        return separated, True
    finally:
        del model
        report = release_accelerator_memory(stage_label)
        memory_released = report.released_any
        if on_memory is not None:
            on_memory(report)
        _ = memory_released


def prepare_karaoke_dry_stem(
    audio_path: Path,
    *,
    vocal_isolation_model: str,
    dereverb_model: str | None = None,
    vocal_cache_dir: str | Path | None = None,
    allowed_roots: Sequence[Path] | None = None,
    model_loader: Callable[[str, Path], Any] | None = None,
    chunk_size_override: int | None = None,
    num_overlap_override: int | None = None,
    respect_memory_policy: bool = True,
    reclaim_fn: Callable[[], None] = reclaim_mlx_memory,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    cancelled: Callable[[], bool] | None = None,
) -> KaraokeDryStemResult:
    """Prepares or reuses `Cache/<id>/stage15/vocal_isolated/<model>[+<dereverb>].wav` with single-model residency.

    - Reuses any pre-cached `<final>.wav` without loading a separator.
    - Reuses Swift Core ML's pre-cached `SubRoformer.wav` without re-separating.
    - Enforces `release_accelerator_memory()` between Phase A (vocal separation) and Phase B (de-reverb).
    """
    validated_in = validate_wav_input_path(audio_path, allowed_roots=allowed_roots)
    cache_dir = _stem_folder(vocal_cache_dir, allowed_roots)

    dereverb_clean = str(dereverb_model or "").strip() or None
    sep_name = dry_stem_filename(vocal_isolation_model)
    final_name = dry_stem_filename(vocal_isolation_model, dereverb_clean)
    sep_path = cache_dir / sep_name
    final_path = cache_dir / final_name

    # Exact final cache hit (covers MLX separators, two-stage A+B, and Swift Core ML SubRoformer.wav)
    if is_valid_cached_wav(final_path):
        is_sub = classify_separator_model(vocal_isolation_model) == "subroformer"
        return KaraokeDryStemResult(
            output_wav_path=final_path,
            cache_hit=True,
            used_subroformer_cache=is_sub,
        )

    phases_run: list[str] = []
    memory_releases: list[str] = []
    warnings: list[str] = []
    used_subroformer = False

    def _capture_memory(report: MemoryReleaseReport) -> None:
        memory_releases.append(report.stage_label)
        if on_memory is not None:
            on_memory(report)

    sep_kind = classify_separator_model(vocal_isolation_model)
    if sep_kind == "subroformer":
        sub_path = cache_dir / "SubRoformer.wav"
        if not is_valid_cached_wav(sub_path):
            raise VocalIsolationError(
                "SubRoformer vocal isolation runs via Swift Core ML, and cached SubRoformer.wav was not found. "
                "Generate SubRoformer.wav in the app first or select an MLX vocal separator."
            )
        sep_path = sub_path
        used_subroformer = True
        if dereverb_clean is None:
            return KaraokeDryStemResult(
                output_wav_path=sub_path,
                cache_hit=True,
                used_subroformer_cache=True,
            )
    elif not is_valid_cached_wav(sep_path):
        if on_progress is not None:
            on_progress(0.05, 0, 2, f"Isolating vocals with {model_cache_basename(vocal_isolation_model)}…")
        raw_stereo, _ = read_wav_stereo_f32(
            validated_in,
            target_sample_rate=MLX_STEREO_SAMPLE_RATE,
            allowed_roots=allowed_roots,
        )
        separated, _ = separate_audio_with_mlx_model(
            raw_stereo,
            vocal_isolation_model,
            stage_label="karaoke_vocal_isolation",
            model_loader=model_loader,
            chunk_size_override=chunk_size_override,
            num_overlap_override=num_overlap_override,
            respect_memory_policy=respect_memory_policy,
            reclaim_fn=reclaim_fn,
            on_memory=_capture_memory,
            on_progress=(
                (lambda frac, cur, tot: on_progress(0.05 + 0.45 * frac, cur, tot, "Separating vocal chunks…"))
                if on_progress is not None
                else None
            ),
            cancelled=cancelled,
        )
        write_wav_stereo_pcm16(sep_path, separated, sample_rate=MLX_STEREO_SAMPLE_RATE)
        del raw_stereo, separated
        phases_run.append("vocal_isolation")

    if dereverb_clean is None:
        return KaraokeDryStemResult(
            output_wav_path=sep_path,
            cache_hit=False,
            used_subroformer_cache=used_subroformer,
            phases_run=tuple(phases_run),
            memory_releases=tuple(memory_releases),
            warnings=tuple(warnings),
        )

    # Phase B: De-reverb strictly after Phase A separator has been unloaded and reclaimed.
    if on_progress is not None:
        on_progress(0.55, 1, 2, f"Removing reverb with {model_cache_basename(dereverb_clean)}…")
    vocals_stereo, _ = read_wav_stereo_f32(
        sep_path,
        target_sample_rate=MLX_STEREO_SAMPLE_RATE,
        allowed_roots=[cache_dir],
    )
    dereverbed, _ = separate_audio_with_mlx_model(
        vocals_stereo,
        dereverb_clean,
        stage_label="karaoke_dereverb",
        model_loader=model_loader,
        chunk_size_override=chunk_size_override,
        num_overlap_override=num_overlap_override,
        respect_memory_policy=respect_memory_policy,
        reclaim_fn=reclaim_fn,
        on_memory=_capture_memory,
        on_progress=(
            (lambda frac, cur, tot: on_progress(0.55 + 0.40 * frac, cur, tot, "De-reverbing vocal chunks…"))
            if on_progress is not None
            else None
        ),
        cancelled=cancelled,
    )
    write_wav_stereo_pcm16(final_path, dereverbed, sample_rate=MLX_STEREO_SAMPLE_RATE)
    del vocals_stereo, dereverbed
    phases_run.append("dereverb")

    return KaraokeDryStemResult(
        output_wav_path=final_path,
        cache_hit=False,
        used_subroformer_cache=used_subroformer,
        phases_run=tuple(phases_run),
        memory_releases=tuple(memory_releases),
        warnings=tuple(warnings),
    )


def _peak_rss_bytes() -> int:
    try:
        rss = int(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss)
        # On macOS (Darwin), ru_maxrss is in bytes; on Linux it is KiB.
        return rss if sys.platform == "darwin" else rss * 1024
    except Exception:
        return 0


def _reset_mlx_peak_memory() -> None:
    mx = sys.modules.get("mlx.core")
    if mx is None:
        return
    for target in (mx, getattr(mx, "metal", None)):
        fn = getattr(target, "reset_peak_memory", None)
        if callable(fn):
            try:
                fn()
                return
            except Exception:
                continue


def _get_mlx_peak_memory_bytes() -> int:
    mx = sys.modules.get("mlx.core")
    if mx is None:
        return 0
    for target in (mx, getattr(mx, "metal", None)):
        fn = getattr(target, "get_peak_memory", None)
        if callable(fn):
            try:
                return max(0, int(fn()))
            except Exception:
                continue
    return 0


def compute_dry_residual_metrics(raw_stereo: np.ndarray, dry_stereo: np.ndarray) -> dict[str, Any]:
    """Computes RMS, dBFS, dry-to-residual SNR, and clipping metrics over aligned stereo windows."""
    raw = np.asarray(raw_stereo, dtype=np.float32)
    dry = np.asarray(dry_stereo, dtype=np.float32)
    length = min(int(raw.shape[-1]), int(dry.shape[-1]))
    if length <= 0:
        return {
            "rawRms": 0.0,
            "dryRms": 0.0,
            "residualRms": 0.0,
            "rawRmsDb": -120.0,
            "dryRmsDb": -120.0,
            "residualRmsDb": -120.0,
            "dryToResidualSnrDb": 0.0,
            "vocalRetentionRatio": 0.0,
            "clippingSampleCount": 0,
        }
    raw_s = raw[..., :length]
    dry_s = dry[..., :length]
    residual = raw_s - dry_s

    raw_rms = float(np.sqrt(np.mean(raw_s * raw_s)))
    dry_rms = float(np.sqrt(np.mean(dry_s * dry_s)))
    res_rms = float(np.sqrt(np.mean(residual * residual)))
    eps = 1e-12

    def _db(val: float) -> float:
        return round(float(20.0 * math.log10(max(val, eps))), 3)

    snr_db = round(float(20.0 * math.log10(max(dry_rms, eps) / max(res_rms, eps))), 3)
    retention = round(dry_rms / max(raw_rms, eps), 4) if raw_rms > eps else 0.0
    clips = int(np.sum(np.abs(dry_s) >= 0.999))
    return {
        "rawRms": round(raw_rms, 6),
        "dryRms": round(dry_rms, 6),
        "residualRms": round(res_rms, 6),
        "rawRmsDb": _db(raw_rms),
        "dryRmsDb": _db(dry_rms),
        "residualRmsDb": _db(res_rms),
        "dryToResidualSnrDb": snr_db,
        "vocalRetentionRatio": retention,
        "clippingSampleCount": clips,
    }


def run_vocal_isolation_shootout(payload: dict[str, Any], **options: Any) -> dict[str, Any]:
    """Runs the shootout on private copies of the audio and of cached stems, which go away with the run."""
    with tempfile.TemporaryDirectory(prefix="mlos-shootout-") as scratch:
        return _run_vocal_isolation_shootout(payload, Path(scratch), **options)


def _run_vocal_isolation_shootout(
    payload: dict[str, Any],
    scratch: Path,
    *,
    model_loader: Callable[[str, Path], Any] | None = None,
    reclaim_fn: Callable[[], None] = reclaim_mlx_memory,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    cancelled: Callable[[], bool] | None = None,
) -> dict[str, Any]:
    """Runs selected vocal separation models sequentially over the same 30-second window.

    Enforces strict single-model unified-memory residency (`release_accelerator_memory()` between
    every model and between separator/de-reverb passes) and reports cached clip paths, elapsed
    seconds, peak RSS/Metal telemetry, and dry/residual RMS/SNR metrics.
    """
    raw_audio_path = str(payload.get("audioPath") or payload.get("audioWavPath") or "").strip()
    if not raw_audio_path:
        raise VocalIsolationError("vocal_isolation_shootout requires audioPath.")
    try:
        roots = trusted_roots()
        out_dir = confined_directory(payload.get("outputDir"), roots, "vocal_shootout")
        cache_value = payload.get("vocalCacheDir")
        vocal_cache_dir = confined_directory(cache_value, roots, "vocal_isolated") if cache_value else None
        audio_path = private_copy(validate_wav_input_path(Path(raw_audio_path), roots), roots, scratch / "audio")
    except (OSError, ValueError, OverflowError) as exc:
        raise VocalIsolationError("Unsafe shootout input.") from exc

    raw_models = payload.get("models")
    if not isinstance(raw_models, list) or not raw_models:
        raise VocalIsolationError("vocal_isolation_shootout requires a non-empty models list.")

    start_ms = max(0, int(payload.get("startMs") or 0))
    if payload.get("endMs") is not None:
        req_dur = max(1, int(payload["endMs"]) - start_ms)
    else:
        req_dur = int(payload.get("durationMs") or SHOOTOUT_DEFAULT_DURATION_MS)
    duration_ms = max(SHOOTOUT_MIN_DURATION_MS, min(SHOOTOUT_MAX_DURATION_MS, req_dur))

    chunk_override = payload.get("chunkSize")
    overlap_override = payload.get("numOverlap")

    raw_stereo, total_source_ms = read_wav_stereo_f32(
        audio_path,
        target_sample_rate=MLX_STEREO_SAMPLE_RATE,
        start_ms=start_ms,
        end_ms=start_ms + duration_ms,
    )
    if raw_stereo.shape[1] == 0:
        raise VocalIsolationError("Shootout audio window is empty (startMs exceeds audio duration).")
    actual_duration_s = round(raw_stereo.shape[1] / float(MLX_STEREO_SAMPLE_RATE), 3)
    actual_end_ms = min(total_source_ms, start_ms + int(round(actual_duration_s * 1000.0)))

    raw_clip_path = out_dir / "raw_window.wav"
    write_wav_stereo_pcm16(raw_clip_path, raw_stereo, sample_rate=MLX_STEREO_SAMPLE_RATE)

    entries: list[dict[str, Any]] = []
    total_models = len(raw_models)

    for idx, spec in enumerate(raw_models):
        if cancelled and cancelled():
            raise CancelledError()
        if isinstance(spec, str):
            model_id = spec.strip()
            entry_id = model_cache_basename(model_id) or f"model_{idx + 1}"
            label = entry_id
            dereverb_id = None
            cached_dry_override = None
        elif isinstance(spec, dict):
            model_id = str(spec.get("model") or spec.get("vocalIsolationModel") or "").strip()
            dereverb_id = str(spec.get("dereverbModel") or "").strip() or None
            entry_id = str(spec.get("id") or "").strip() or dry_stem_filename(model_id, dereverb_id).removesuffix(".wav")
            label = str(spec.get("label") or entry_id)
            cached_dry_override = str(spec.get("cachedDryWavPath") or "").strip() or None
        else:
            raise VocalIsolationError("Each shootout model entry must be a string or JSON object.")

        if not model_id:
            raise VocalIsolationError(f"Shootout entry {idx} missing model.")

        slug = "".join(c if c.isalnum() or c in ("-", "_", "+") else "_" for c in entry_id)[:80] or f"model_{idx + 1}"
        clip_path = out_dir / f"{idx + 1:02d}_{slug}.wav"
        if on_progress is not None:
            on_progress(
                idx / max(1, total_models),
                idx,
                total_models,
                f"Shootout {idx + 1}/{total_models}: running {label}…",
            )

        _reset_mlx_peak_memory()
        t0 = time.monotonic()
        entry_warnings: list[str] = []
        used_subroformer = False
        released_any = False

        def _track_memory(report: MemoryReleaseReport) -> None:
            nonlocal released_any
            released_any = released_any or report.released_any
            if on_memory is not None:
                on_memory(report)

        try:
            kind = classify_separator_model(model_id)
            if kind == "subroformer":
                sub_candidates: list[Path] = []
                if cached_dry_override:
                    sub_candidates.append(Path(cached_dry_override))
                if vocal_cache_dir:
                    sub_candidates.append(vocal_cache_dir / "SubRoformer.wav")
                sub_candidates.append(out_dir / "SubRoformer.wav")
                sub_roots = [*roots, out_dir]
                found_sub = next((p for p in sub_candidates if is_valid_cached_wav(p, sub_roots)), None)
                if found_sub is None:
                    raise VocalIsolationError(
                        "SubRoformer shootout requires a pre-cached SubRoformer.wav produced by Swift Core ML."
                    )
                found_sub = private_copy(found_sub, sub_roots, scratch / f"stem-{idx}")
                used_subroformer = True
                dry_stereo, _ = read_wav_stereo_f32(
                    found_sub,
                    target_sample_rate=MLX_STEREO_SAMPLE_RATE,
                    start_ms=start_ms,
                    end_ms=start_ms + int(round(actual_duration_s * 1000.0)),
                )
                if dry_stereo.shape[1] == 0:
                    # Handle case where cachedSubRoformer clip is already pre-sliced to the 30s window.
                    dry_stereo, _ = read_wav_stereo_f32(
                        found_sub, target_sample_rate=MLX_STEREO_SAMPLE_RATE
                    )
            else:
                dry_stereo, _ = separate_audio_with_mlx_model(
                    raw_stereo,
                    model_id,
                    stage_label=f"shootout_{slug}",
                    model_loader=model_loader,
                    chunk_size_override=int(chunk_override) if chunk_override is not None else None,
                    num_overlap_override=int(overlap_override) if overlap_override is not None else None,
                    reclaim_fn=reclaim_fn,
                    on_memory=_track_memory,
                    cancelled=cancelled,
                )

            if dereverb_id:
                dry_stereo, _ = separate_audio_with_mlx_model(
                    dry_stereo,
                    dereverb_id,
                    stage_label=f"shootout_{slug}_dereverb",
                    model_loader=model_loader,
                    chunk_size_override=int(chunk_override) if chunk_override is not None else None,
                    num_overlap_override=int(overlap_override) if overlap_override is not None else None,
                    reclaim_fn=reclaim_fn,
                    on_memory=_track_memory,
                    cancelled=cancelled,
                )

            write_wav_stereo_pcm16(clip_path, dry_stereo, sample_rate=MLX_STEREO_SAMPLE_RATE)
            metrics = compute_dry_residual_metrics(raw_stereo, dry_stereo)
            elapsed_s = round(time.monotonic() - t0, 3)
            peak_metal = _get_mlx_peak_memory_bytes()
            peak_rss = _peak_rss_bytes()

            # Explicit inter-model residency boundary even for cached SubRoformer entries.
            boundary_report = release_accelerator_memory(f"shootout_boundary_{slug}")
            _track_memory(boundary_report)

            entries.append(
                {
                    "id": entry_id,
                    "label": label,
                    "model": model_id,
                    "dereverbModel": dereverb_id,
                    "status": "ok",
                    "dryClipPath": str(clip_path),
                    "elapsedSeconds": elapsed_s,
                    "peakRssBytes": peak_rss,
                    "peakMetalBytes": peak_metal,
                    **metrics,
                    "usedSubRoformerCache": used_subroformer,
                    "memoryReleased": released_any,
                    "warnings": entry_warnings,
                }
            )
            del dry_stereo
        except CancelledError:
            release_accelerator_memory(f"shootout_cancelled_{slug}")
            raise
        except Exception as exc:
            elapsed_s = round(time.monotonic() - t0, 3)
            peak_metal = _get_mlx_peak_memory_bytes()
            peak_rss = _peak_rss_bytes()
            boundary_report = release_accelerator_memory(f"shootout_error_{slug}")
            _track_memory(boundary_report)
            entries.append(
                {
                    "id": entry_id,
                    "label": label,
                    "model": model_id,
                    "dereverbModel": dereverb_id,
                    "status": "error",
                    "dryClipPath": None,
                    "elapsedSeconds": elapsed_s,
                    "peakRssBytes": peak_rss,
                    "peakMetalBytes": peak_metal,
                    "usedSubRoformerCache": used_subroformer,
                    "memoryReleased": released_any,
                    "warnings": entry_warnings,
                    "error": redact(exc),
                }
            )

    if on_progress is not None:
        on_progress(1.0, total_models, total_models, f"Vocal isolation shootout complete ({total_models} models).")

    return {
        "rawClipPath": str(raw_clip_path),
        "windowStartMs": start_ms,
        "windowEndMs": actual_end_ms,
        "durationSeconds": actual_duration_s,
        "sampleRate": MLX_STEREO_SAMPLE_RATE,
        "entries": entries,
    }

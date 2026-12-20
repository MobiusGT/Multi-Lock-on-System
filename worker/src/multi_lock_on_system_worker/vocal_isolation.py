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
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import wave
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Sequence

import numpy as np

from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.safety import output_directory, redact

VOCAL_ISOLATION_MODES = frozenset({"off", "spectral_vocal_focus", "neural_if_installed"})
MAX_WAV_BYTES = 2 * 1024**3
TARGET_SAMPLE_RATE = 16_000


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
    if wav_path.is_symlink():
        raise VocalIsolationError("Refusing symlinked WAV input.")
    try:
        info = wav_path.lstat()
    except OSError as exc:
        raise VocalIsolationError(f"Audio WAV file not accessible: {exc}") from exc
    if not stat.S_ISREG(info.st_mode) or info.st_size <= 0 or info.st_size > MAX_WAV_BYTES:
        raise VocalIsolationError("Expected a regular non-empty WAV file up to 2 GiB.")
    resolved = wav_path.resolve(strict=True)
    if allowed_roots is not None:
        confined = False
        for root in allowed_roots:
            if not root.exists() or root.is_symlink():
                continue
            try:
                if resolved.is_relative_to(root.resolve(strict=True)):
                    confined = True
                    break
            except OSError:
                continue
        if not confined:
            raise VocalIsolationError("Audio WAV path escapes allowed cache root.")
    return resolved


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


def _read_pcm_wav_float32(wav_path: Path) -> tuple[np.ndarray, int]:
    """Reads an uncompressed PCM WAV into float32 array of shape `(n_frames, n_channels)` in `[-1, 1]`."""
    try:
        with wave.open(str(wav_path), "rb") as wf:
            n_channels = wf.getnchannels()
            sampwidth = wf.getsampwidth()
            sample_rate = wf.getframerate()
            n_frames = wf.getnframes()
            if n_channels <= 0 or sample_rate <= 0:
                raise VocalIsolationError("WAV file has invalid audio stream parameters.")
            raw = wf.readframes(n_frames)
    except wave.Error as exc:
        raise VocalIsolationError(f"Unsupported or corrupt WAV file: {exc}") from exc

    if n_frames == 0 or not raw:
        return np.zeros((0, n_channels), dtype=np.float32), sample_rate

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

    total_samples = (samples.size // n_channels) * n_channels
    samples = samples[:total_samples].reshape(-1, n_channels)
    return samples, sample_rate


def _write_mono_wav_atomic(samples: np.ndarray, sample_rate: int, output_path: Path) -> Path:
    if output_path.is_symlink() or output_path.parent.is_symlink():
        raise VocalIsolationError("Refusing symlinked vocal isolation output path.")
    output_path.parent.mkdir(parents=True, exist_ok=True)
    clipped = np.clip(samples, -1.0, 1.0)
    pcm16 = np.round(clipped * 32767.0).astype("<i2")

    tmp_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(dir=output_path.parent, suffix=".wav.tmp", delete=False) as tmp:
            tmp_path = Path(tmp.name)
        with wave.open(str(tmp_path), "wb") as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(int(sample_rate))
            wf.writeframes(pcm16.tobytes())
        os.replace(tmp_path, output_path)
        return output_path
    finally:
        if tmp_path is not None:
            tmp_path.unlink(missing_ok=True)


def _resample_linear(signal: np.ndarray, src_rate: int, dst_rate: int) -> np.ndarray:
    if src_rate == dst_rate or signal.size == 0:
        return signal.astype(np.float32, copy=False)
    dst_len = max(1, int(round(signal.size * (dst_rate / float(src_rate)))))
    if dst_len == 1:
        return signal[:1].astype(np.float32, copy=False)
    x_old = np.linspace(0.0, 1.0, num=signal.size, endpoint=True, dtype=np.float64)
    x_new = np.linspace(0.0, 1.0, num=dst_len, endpoint=True, dtype=np.float64)
    return np.interp(x_new, x_old, signal.astype(np.float64)).astype(np.float32)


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


def isolate_vocals_spectral(
    input_wav_path: Path,
    output_wav_path: Path,
    *,
    allowed_roots: Sequence[Path] | None = None,
    target_sample_rate: int = TARGET_SAMPLE_RATE,
) -> Path:
    """Runs deterministic zero-extra-dependency local vocal isolation.

    - Stereo inputs use Mid-Side STFT vocal focusing (suppressing panned/wide BGM while
      preserving center-panned dialogue) plus speech-band (85 Hz - 8 kHz) filtering.
    - Mono inputs apply speech-band shaping and conservative stationary-noise Wiener masking.
    """
    validated_in = validate_wav_input_path(input_wav_path, allowed_roots=allowed_roots)
    samples, sample_rate = _read_pcm_wav_float32(validated_in)

    out_rate = int(target_sample_rate) if target_sample_rate > 0 else sample_rate
    if samples.shape[0] == 0:
        return _write_mono_wav_atomic(np.zeros(0, dtype=np.float32), out_rate, output_wav_path)

    n_channels = samples.shape[1]
    n_fft = 1024
    hop = 256
    eps = 1e-8

    if n_channels >= 2:
        left = _resample_linear(samples[:, 0], sample_rate, out_rate)
        right = _resample_linear(samples[:, 1], sample_rate, out_rate)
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
        mono = _resample_linear(samples[:, 0], sample_rate, out_rate)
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

    return _write_mono_wav_atomic(isolated, out_rate, output_wav_path)


def _run_neural_separator_cli(
    tool_name: str,
    executable: str,
    input_wav: Path,
    output_wav: Path,
    *,
    timeout_seconds: int = 600,
) -> Path:
    """Invokes a locally installed `audio-separator` or `demucs` binary strictly offline."""
    env = os.environ.copy()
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
            cmd,
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout_seconds,
            check=False,
        )
        if proc.returncode != 0:
            detail = redact(proc.stderr or proc.stdout or f"exit {proc.returncode}")
            raise VocalIsolationError(f"{tool_name} failed: {detail}")

        candidates = sorted(
            p for p in work_path.rglob("*.wav")
            if p.is_file() and not p.is_symlink() and "vocal" in p.name.lower()
        )
        if not candidates:
            candidates = sorted(p for p in work_path.rglob("*.wav") if p.is_file() and not p.is_symlink())
        if not candidates:
            raise VocalIsolationError(f"{tool_name} finished without producing a vocal WAV stem.")

        samples, rate = _read_pcm_wav_float32(candidates[0])
        mono = np.mean(samples, axis=1) if samples.ndim == 2 and samples.shape[1] > 1 else samples.reshape(-1)
        resampled = _resample_linear(mono, rate, TARGET_SAMPLE_RATE)
        return _write_mono_wav_atomic(resampled, TARGET_SAMPLE_RATE, output_wav)


def isolate_vocals(
    input_wav_path: Path,
    output_dir: Path,
    *,
    mode: str = "off",
    allowed_roots: Sequence[Path] | None = None,
    detect_fn: Callable[[], tuple[str, str] | None] | None = None,
    neural_runner: Callable[[str, str, Path, Path], Path] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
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

    confined_out_dir = output_directory(str(output_dir), "vocal_isolated")
    stem = "".join(c if c.isalnum() or c in ("-", "_") else "_" for c in validated_in.stem)[:48] or "audio"

    if normalized_mode == "neural_if_installed":
        detector = detect_local_neural_separator if detect_fn is None else detect_fn
        detected = detector()
        if detected is not None:
            tool_name, executable = detected
            neural_out = confined_out_dir / f"{stem}_vocal_{tool_name.replace('-', '_')}.wav"
            runner = _run_neural_separator_cli if neural_runner is None else neural_runner
            memory_released = False
            try:
                written = runner(tool_name, executable, validated_in, neural_out)
                return VocalIsolationResult(
                    mode=normalized_mode,
                    applied=True,
                    backend=tool_name,
                    output_wav_path=written,
                    memory_released=True,
                )
            except Exception as exc:
                warning = (
                    f"Local neural separator ({tool_name}) could not run offline ({redact(exc)}); "
                    "fell back to Spectral Vocal Focus."
                )
                spectral_out = confined_out_dir / f"{stem}_vocal_spectral.wav"
                written = isolate_vocals_spectral(validated_in, spectral_out, allowed_roots=allowed_roots)
                return VocalIsolationResult(
                    mode=normalized_mode,
                    applied=True,
                    backend="spectral_vocal_focus",
                    output_wav_path=written,
                    warning=warning,
                    memory_released=memory_released,
                )
            finally:
                report = release_accelerator_memory(f"vocal_isolation_{tool_name}")
                memory_released = report.released_any
                if on_memory is not None:
                    on_memory(report)
        else:
            warning = (
                "Local neural vocal separator (demucs / audio-separator) is not installed; "
                "fell back to Spectral Vocal Focus."
            )
            spectral_out = confined_out_dir / f"{stem}_vocal_spectral.wav"
            written = isolate_vocals_spectral(validated_in, spectral_out, allowed_roots=allowed_roots)
            return VocalIsolationResult(
                mode=normalized_mode,
                applied=True,
                backend="spectral_vocal_focus",
                output_wav_path=written,
                warning=warning,
            )

    spectral_out = confined_out_dir / f"{stem}_vocal_spectral.wav"
    written = isolate_vocals_spectral(validated_in, spectral_out, allowed_roots=allowed_roots)
    return VocalIsolationResult(
        mode="spectral_vocal_focus",
        applied=True,
        backend="spectral_vocal_focus",
        output_wav_path=written,
    )

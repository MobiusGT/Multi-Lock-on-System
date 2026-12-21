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
from concurrent.futures import CancelledError
import os
import shutil
import subprocess
import sys
import tempfile
import wave
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Sequence

import numpy as np

from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.safety import atomic_output, confined_file, local_subprocess_environment, output_directory, redact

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


def _wav_budget(wf, out_rate: int) -> int:
    rate, frames = wf.getframerate(), wf.getnframes()
    channels, width = wf.getnchannels(), wf.getsampwidth()
    if not (8000 <= rate <= 192000 and 8000 <= out_rate <= 48000 and 1 <= channels <= 8 and 1 <= width <= 4):
        raise VocalIsolationError("Unsupported WAV format or sample rate.")
    total = round(frames * out_rate / rate)
    if (frames > MAX_DURATION_SECONDS * rate or frames * channels * width > MAX_WAV_BYTES
            or total * 2 > MAX_WAV_BYTES):
        raise VocalIsolationError("WAV exceeds the audio frame budget.")
    return total


def _resampled_block(wf, start: int, end: int, out_rate: int) -> np.ndarray:
    # Use absolute sample positions, so a nonintegral rate ratio never drifts at a seam.
    positions = np.arange(start, end, dtype=np.float64) * wf.getframerate() / out_rate
    first = int(positions[0])
    count = min(wf.getnframes(), int(positions[-1]) + 2) - first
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
            total = _wav_budget(wf, rate)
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
                    block = _resampled_block(wf, start, end, rate)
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

    confined_out_dir = output_directory(str(output_dir), "vocal_isolated")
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
                    _wav_budget(wf, TARGET_SAMPLE_RATE)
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

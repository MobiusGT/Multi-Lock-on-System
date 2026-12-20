"""Level 3 cross-chunk speaker stitching for chunked Stage 1.5 diarization (11C-3b).

Chunked diarizers (MOSS-Transcribe-Diarize, Gemini Transcribe) restart their speaker labels in every
audio chunk, so `S01` in chunk 3 is not necessarily `S01` in chunk 1. This module reconciles those
chunk-local labels into episode-wide speaker IDs without any LLM:

1. Collect one unit per `(chunk, local speaker)` and pick clean, representative voiced clips from the
   episode WAV (no crosstalk, no ultra-short, silent or clipped spans, capped per unit).
2. Embed each unit with `microsoft/wavlm-base-plus-sv` x-vectors (Apple Silicon MPS or CPU). When the
   optional ML packages or weights are unavailable offline, fall back to a deterministic numpy
   MFCC + spectral-centroid embedding, then to the S-038 overlap-window text/time stitcher, then to an
   untouched passthrough. Every downgrade adds a structured warning and never raises.
3. Match each chunk's speakers against running global centroids with cosine similarity and an optimal
   one-to-one assignment, so two speakers inside one chunk never collapse into one global ID and
   anything under the strict threshold becomes a new speaker. Utterances transcribed twice inside an
   overlap window add an anchor bonus.
4. Relabel global speakers canonically by first appearance (`S01, S02, …` for MOSS-style labels,
   otherwise `SPEAKER_00, SPEAKER_01, …`).

Segment timing is never modified: segments carry 0-based episode milliseconds that index the WAV
directly, so `rawPTS` offsets stay with the Swift side.
"""

from __future__ import annotations

import logging
import os
import re
import wave
from collections import Counter
from dataclasses import dataclass, field
from difflib import SequenceMatcher
from functools import lru_cache
from pathlib import Path
from typing import Any, Callable, Protocol, Sequence

import numpy as np

from .memory import MemoryReleaseReport, release_accelerator_memory
from .stt_reconcile import normalize_japanese_for_compare, remap_chunk_speakers_by_overlap

WAVLM_SV_REPO = "microsoft/wavlm-base-plus-sv"
SAMPLE_RATE = 16_000

BACKEND_WAVLM = "wavlm"
BACKEND_SPECTRAL = "spectral"
BACKEND_OVERLAP = "overlap"
BACKEND_PASSTHROUGH = "passthrough"
BACKEND_NONE = "none"

STITCHING_MODES = ("auto", "spectral", "off")

_MOSS_LABEL_RE = re.compile(r"^S\d{1,8}$")
_OFFLINE_ENV_VARS = ("HF_HUB_OFFLINE", "TRANSFORMERS_OFFLINE")

ChunkResults = list[tuple[Any, list[dict[str, Any]]]]


@dataclass(frozen=True)
class StitchingConfig:
    """Clip-selection and matching thresholds. All durations are milliseconds."""

    min_clip_ms: int = 800
    max_clip_ms: int = 6_000
    edge_trim_ms: int = 120
    min_voiced_ms: int = 1_500
    max_voiced_ms: int = 18_000
    max_crosstalk_ratio: float = 0.2
    min_clip_rms: float = 0.004
    max_clipped_ratio: float = 0.02
    wavlm_threshold: float = 0.86
    spectral_threshold: float = 0.80
    spectral_min_units: int = 4
    anchor_bonus: float = 0.20
    anchor_window_pad_ms: int = 500
    anchor_min_overlap_ratio: float = 0.5
    anchor_min_text_similarity: float = 0.6
    allow_model_download: bool = True


class SpeakerEmbedder(Protocol):
    """Turns one mono 16 kHz float32 clip into a fixed-size speaker vector."""

    def embed(self, clip: np.ndarray) -> np.ndarray: ...

    def close(self) -> None: ...


@dataclass
class SpeakerStitchReport:
    backend: str
    source: str
    chunk_count: int
    local_speaker_count: int
    global_speaker_count: int
    model: str | None = None
    mapping: list[dict[str, Any]] = field(default_factory=list)
    warnings: list[dict[str, str]] = field(default_factory=list)
    speaker_centroids: list[dict[str, Any]] = field(default_factory=list)

    def to_payload(self) -> dict[str, Any]:
        """Serializes to the camelCase `speakerStitching` object decoded by Swift's `WorkerSpeakerStitchingReport`."""
        payload: dict[str, Any] = {
            "backend": self.backend,
            "source": self.source,
            "chunkCount": self.chunk_count,
            "localSpeakerCount": self.local_speaker_count,
            "globalSpeakerCount": self.global_speaker_count,
            "mapping": [dict(row) for row in self.mapping],
            "warnings": [dict(w) for w in self.warnings],
        }
        if self.model:
            payload["model"] = self.model
        if self.speaker_centroids:
            payload["speaker_centroids"] = [dict(row) for row in self.speaker_centroids]
        return payload


@dataclass
class SpeakerStitchResult:
    chunk_results: ChunkResults
    report: SpeakerStitchReport


@dataclass
class _Unit:
    chunk_pos: int
    local_label: str
    first_start_ms: int
    segments: list[dict[str, Any]]
    voiced_ms: int = 0
    vector: np.ndarray | None = None


def stitch_speakers_across_chunks(
    chunk_results: Sequence[tuple[Any, list[dict[str, Any]]]],
    *,
    wav_path: str | Path | None,
    mode: str = "auto",
    source: str = "primary",
    config: StitchingConfig | None = None,
    embedder_factory: Callable[[], SpeakerEmbedder] | None = None,
    on_progress: Callable[[str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
) -> SpeakerStitchResult:
    """Reconciles chunk-local speaker labels into consistent episode-wide IDs.

    Returns relabeled copies of `chunk_results` (inputs are never mutated) plus a structured report.
    Single-chunk or unlabeled input is a fast no-op. Never raises for model, package or audio problems.
    """
    cfg = config or StitchingConfig()
    chunks: ChunkResults = [(spec, list(segs)) for spec, segs in chunk_results]
    normalized_mode = (mode or "auto").strip().lower()
    if normalized_mode not in STITCHING_MODES:
        normalized_mode = "auto"
    units = _collect_units(chunks)

    if len(chunks) <= 1 or not units or normalized_mode == "off":
        flat_segments = [seg for _spec, segs in chunks for seg in segs]
        if units and len(chunks) == 1 and normalized_mode == "auto":
            centroids = extract_speaker_centroids(
                flat_segments,
                wav_path=wav_path,
                mode=normalized_mode,
                config=cfg,
                embedder_factory=embedder_factory,
                on_memory=on_memory,
            )
        elif units:
            centroids = build_speaker_centroids(flat_segments, embeddings_by_speaker=None, wav_path=wav_path, config=cfg)
        else:
            centroids = []
        report = SpeakerStitchReport(
            backend=BACKEND_NONE,
            source=source,
            chunk_count=len(chunks),
            local_speaker_count=len(units),
            global_speaker_count=len({u.local_label for u in units}),
            mapping=[_mapping_row(u, u.local_label, "unchanged") for u in units],
            speaker_centroids=centroids,
        )
        return SpeakerStitchResult(chunks, report)

    if on_progress:
        on_progress(f"Matching speakers across {len(chunks)} audio chunks…")
    try:
        return _stitch(chunks, units, wav_path=wav_path, cfg=cfg, mode=normalized_mode, source=source,
                       embedder_factory=embedder_factory, on_memory=on_memory)
    except Exception as exc:  # Stage 1.5 must always finish; keep chunk-local labels untouched.
        warnings = [_warning(
            "speaker_stitch_failed",
            f"Speaker matching stopped ({type(exc).__name__}). Speaker labels were kept per audio chunk.",
        )]
        _log_warnings(warnings)
        flat_segments = [seg for _spec, segs in chunks for seg in segs]
        report = SpeakerStitchReport(
            backend=BACKEND_PASSTHROUGH,
            source=source,
            chunk_count=len(chunks),
            local_speaker_count=len(units),
            global_speaker_count=len({u.local_label for u in units}),
            mapping=[_mapping_row(u, u.local_label, "passthrough") for u in units],
            warnings=warnings,
            speaker_centroids=build_speaker_centroids(flat_segments, embeddings_by_speaker=None, config=cfg),
        )
        return SpeakerStitchResult(chunks, report)


def _stitch(
    chunks: ChunkResults,
    units: list[_Unit],
    *,
    wav_path: str | Path | None,
    cfg: StitchingConfig,
    mode: str,
    source: str,
    embedder_factory: Callable[[], SpeakerEmbedder] | None,
    on_memory: Callable[[MemoryReleaseReport], None] | None,
) -> SpeakerStitchResult:
    warnings: list[dict[str, str]] = []
    backend: str | None = None
    try:
        backend = _embed_units(
            units,
            wav_path=wav_path,
            cfg=cfg,
            mode=mode,
            warnings=warnings,
            embedder_factory=embedder_factory,
            on_memory=on_memory,
        )
    except Exception as exc:  # Stage 1.5 must finish even if an optional backend misbehaves.
        backend = None
        for unit in units:
            unit.vector = None
        warnings.append(_warning(
            "speaker_stitch_failed",
            f"Acoustic speaker matching stopped ({type(exc).__name__}). Using the fallback matcher.",
        ))

    centroid_sums: list[np.ndarray | None] = []
    if backend is None:
        if _chunks_overlap(chunks):
            backend = BACKEND_OVERLAP
            assignment, methods, similarities = _overlap_assignment(chunks, units)
        else:
            backend = BACKEND_PASSTHROUGH
            warnings.append(_warning(
                "speaker_stitch_passthrough",
                "Speaker labels were kept per audio chunk because no voice match was possible.",
            ))
            mapping = [_mapping_row(u, u.local_label, "passthrough") for u in units]
            flat_segments = [seg for _spec, segs in chunks for seg in segs]
            report = SpeakerStitchReport(
                backend=backend,
                source=source,
                chunk_count=len(chunks),
                local_speaker_count=len(units),
                global_speaker_count=len({u.local_label for u in units}),
                mapping=mapping,
                warnings=warnings,
                speaker_centroids=build_speaker_centroids(flat_segments, embeddings_by_speaker=None, wav_path=wav_path, config=cfg),
            )
            _log_warnings(warnings)
            return SpeakerStitchResult(chunks, report)
    else:
        assignment, methods, similarities, centroid_sums = _acoustic_assignment(chunks, units, cfg, backend)
        short = sum(1 for u in units if u.vector is None)
        if short:
            warnings.append(_warning(
                "speaker_stitch_short_speakers",
                f"{short} chunk speaker(s) had under {cfg.min_voiced_ms / 1000:.1f} s of clean speech and were "
                "matched only by overlapping lines, otherwise kept as new speakers.",
            ))

    labels = _canonical_labels(units, assignment, _label_style(units))
    relabeled = _apply_labels(chunks, units, assignment, labels)
    embeddings_by_speaker: dict[str, np.ndarray] | None = None
    if backend == BACKEND_WAVLM:
        embeddings_by_speaker = {}
        for g, raw_sum in enumerate(centroid_sums):
            if raw_sum is None or g not in labels:
                continue
            norm_vec = _l2(raw_sum)
            if norm_vec is not None:
                embeddings_by_speaker[labels[g]] = norm_vec
    flat_relabeled = [seg for _spec, segs in relabeled for seg in segs]
    speaker_centroids = build_speaker_centroids(
        flat_relabeled,
        embeddings_by_speaker=embeddings_by_speaker,
        wav_path=wav_path,
        config=cfg,
    )
    mapping = [
        _mapping_row(u, labels[assignment[(u.chunk_pos, u.local_label)]], methods[(u.chunk_pos, u.local_label)],
                     similarities.get((u.chunk_pos, u.local_label)))
        for u in units
    ]
    report = SpeakerStitchReport(
        backend=backend,
        source=source,
        chunk_count=len(chunks),
        local_speaker_count=len(units),
        global_speaker_count=len(labels),
        model=WAVLM_SV_REPO if backend == BACKEND_WAVLM else None,
        mapping=mapping,
        warnings=warnings,
        speaker_centroids=speaker_centroids,
    )
    _log_warnings(warnings)
    return SpeakerStitchResult(relabeled, report)


# MARK: - Units & clip selection


def _segment_label(seg: dict[str, Any]) -> str:
    return str(seg.get("speakerLabel") or "").strip()


def _collect_units(chunks: ChunkResults) -> list[_Unit]:
    """One unit per (chunk, local speaker), ordered by chunk then first appearance inside the chunk."""
    units: list[_Unit] = []
    for pos, (_spec, segs) in enumerate(chunks):
        by_label: dict[str, _Unit] = {}
        for seg in segs:
            label = _segment_label(seg)
            if not label:
                continue
            start = int(seg.get("startMs") or 0)
            unit = by_label.get(label)
            if unit is None:
                by_label[label] = _Unit(chunk_pos=pos, local_label=label, first_start_ms=start, segments=[seg])
            else:
                unit.first_start_ms = min(unit.first_start_ms, start)
                unit.segments.append(seg)
        units.extend(sorted(by_label.values(), key=lambda u: (u.first_start_ms, u.local_label)))
    return units


def _overlap_ms(a_start: int, a_end: int, b_start: int, b_end: int) -> int:
    return max(0, min(a_end, b_end) - max(a_start, b_start))


def _candidate_clips(unit: _Unit, others: list[dict[str, Any]], cfg: StitchingConfig) -> list[tuple[int, int]]:
    """Longest crosstalk-free spans first (ties by start), edge-trimmed and capped at `max_clip_ms`."""
    candidates: list[tuple[int, int, int]] = []
    for seg in unit.segments:
        start, end = int(seg.get("startMs") or 0), int(seg.get("endMs") or 0)
        duration = end - start
        if duration < cfg.min_clip_ms:
            continue
        crosstalk = sum(_overlap_ms(start, end, int(o.get("startMs") or 0), int(o.get("endMs") or 0)) for o in others)
        if crosstalk > cfg.max_crosstalk_ratio * duration:
            continue
        trim = max(0, min(cfg.edge_trim_ms, (duration - cfg.min_clip_ms) // 2))
        start, end = start + trim, end - trim
        if end - start > cfg.max_clip_ms:
            mid = (start + end) // 2
            start, end = mid - cfg.max_clip_ms // 2, mid + cfg.max_clip_ms // 2
        candidates.append((end - start, start, end))
    candidates.sort(key=lambda c: (-c[0], c[1]))
    return [(s, e) for _d, s, e in candidates]


class _WavReader:
    """Reads bounded clips from a 16 kHz mono PCM16 WAV without loading the whole episode."""

    def __init__(self, path: Path) -> None:
        self._wf = wave.open(str(path), "rb")
        params = (self._wf.getframerate(), self._wf.getnchannels(), self._wf.getsampwidth())
        if params != (SAMPLE_RATE, 1, 2):
            self._wf.close()
            raise ValueError(f"expected 16 kHz mono PCM16 audio, found {params}")
        self._frames = self._wf.getnframes()

    def read(self, start_ms: int, end_ms: int) -> np.ndarray:
        start = max(0, min(self._frames, start_ms * SAMPLE_RATE // 1000))
        end = max(start, min(self._frames, end_ms * SAMPLE_RATE // 1000))
        if end <= start:
            return np.zeros(0, dtype=np.float32)
        self._wf.setpos(start)
        raw = self._wf.readframes(end - start)
        return np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0

    def close(self) -> None:
        self._wf.close()


def _clean_clip(clip: np.ndarray, cfg: StitchingConfig) -> bool:
    if clip.size < cfg.min_clip_ms * SAMPLE_RATE // 1000:
        return False
    rms = float(np.sqrt(np.mean(clip.astype(np.float64) ** 2)))
    if rms < cfg.min_clip_rms:
        return False
    clipped = float(np.mean(np.abs(clip) >= 0.98))
    return clipped <= cfg.max_clipped_ratio


def _gather_unit_clips(
    unit: _Unit, others: list[dict[str, Any]], reader: _WavReader, cfg: StitchingConfig
) -> list[np.ndarray]:
    clips: list[np.ndarray] = []
    total = 0
    for start, end in _candidate_clips(unit, others, cfg):
        if total >= cfg.max_voiced_ms:
            break
        end = min(end, start + cfg.max_voiced_ms - total)
        if end - start < cfg.min_clip_ms:
            continue
        clip = reader.read(start, end)
        if not _clean_clip(clip, cfg):
            continue
        clips.append(clip)
        total += end - start
    unit.voiced_ms = total
    return clips if total >= cfg.min_voiced_ms else []


# MARK: - Embedding backends


def _l2(vec: np.ndarray) -> np.ndarray | None:
    vec = np.asarray(vec, dtype=np.float64).reshape(-1)
    if not np.all(np.isfinite(vec)):
        return None
    norm = float(np.linalg.norm(vec))
    return vec / norm if norm > 1e-9 else None


def _hf_offline() -> bool:
    return any(os.environ.get(name, "").strip().lower() in {"1", "true", "yes", "on"} for name in _OFFLINE_ENV_VARS)


class _WavLMEmbedder:
    """`microsoft/wavlm-base-plus-sv` x-vectors on Apple Silicon MPS (CPU fallback), one clip at a time."""

    def __init__(self, *, allow_download: bool) -> None:
        import torch  # type: ignore[import-not-found]
        from transformers import AutoFeatureExtractor, WavLMForXVector  # type: ignore[import-not-found]

        self._torch = torch
        self.feature_extractor: Any = _from_pretrained(AutoFeatureExtractor, allow_download=allow_download)
        self.model: Any = _from_pretrained(WavLMForXVector, allow_download=allow_download)
        self.device = "mps" if torch.backends.mps.is_available() else "cpu"
        self.model.to(self.device).eval()

    def embed(self, clip: np.ndarray) -> np.ndarray:
        try:
            return self._embed_on(self.device, clip)
        except RuntimeError:
            if self.device == "cpu":
                raise
            self.device = "cpu"
            self.model.to("cpu")
            return self._embed_on("cpu", clip)

    def _embed_on(self, device: str, clip: np.ndarray) -> np.ndarray:
        torch = self._torch
        inputs = self.feature_extractor(clip, sampling_rate=SAMPLE_RATE, return_tensors="pt")
        tensors = {k: v.to(device) for k, v in inputs.items() if torch.is_tensor(v)}
        with torch.inference_mode():
            embeddings = self.model(**tensors).embeddings
        return embeddings[0].detach().to("cpu", dtype=torch.float32).numpy()

    def close(self) -> None:
        self.model = None
        self.feature_extractor = None


def _from_pretrained(loader: Any, *, allow_download: bool) -> Any:
    """Prefers the local Hugging Face cache, downloading only when allowed and not forced offline."""
    try:
        return loader.from_pretrained(WAVLM_SV_REPO, local_files_only=True)
    except OSError:
        if not allow_download or _hf_offline():
            raise
        return loader.from_pretrained(WAVLM_SV_REPO)


_N_FFT = 512
_WIN = 400
_HOP = 160
_MEL_BANDS = 40
_N_MFCC = 20


@lru_cache(maxsize=1)
def _mel_filterbank() -> np.ndarray:
    def hz_to_mel(hz: np.ndarray | float) -> np.ndarray:
        return 2595.0 * np.log10(1.0 + np.asarray(hz) / 700.0)

    def mel_to_hz(mel: np.ndarray) -> np.ndarray:
        return 700.0 * (10.0 ** (mel / 2595.0) - 1.0)

    hz = mel_to_hz(np.linspace(hz_to_mel(60.0), hz_to_mel(7_600.0), _MEL_BANDS + 2))
    bins = np.floor((_N_FFT + 1) * hz / SAMPLE_RATE).astype(int)
    bank = np.zeros((_MEL_BANDS, _N_FFT // 2 + 1))
    for m in range(1, _MEL_BANDS + 1):
        left, center, right = bins[m - 1], bins[m], bins[m + 1]
        for k in range(left, center):
            bank[m - 1, k] = (k - left) / max(1, center - left)
        for k in range(center, right):
            bank[m - 1, k] = (right - k) / max(1, right - center)
    return bank


@lru_cache(maxsize=1)
def _dct_matrix() -> np.ndarray:
    n = np.arange(_MEL_BANDS)
    k = np.arange(_N_MFCC)[:, None]
    mat = np.cos(np.pi / _MEL_BANDS * (n + 0.5) * k) * np.sqrt(2.0 / _MEL_BANDS)
    mat[0] /= np.sqrt(2.0)
    return mat


def spectral_features(clip: np.ndarray) -> np.ndarray | None:
    """Deterministic numpy-only timbre statistics: MFCC 1–19 mean/std plus spectral-centroid mean/std."""
    if clip.size < _WIN * 4:
        return None
    frames = np.lib.stride_tricks.sliding_window_view(clip.astype(np.float64), _WIN)[::_HOP] * np.hanning(_WIN)
    power = np.abs(np.fft.rfft(frames, n=_N_FFT, axis=1)) ** 2
    energy = power.sum(axis=1)
    power = power[energy >= np.percentile(energy, 30)]
    if power.shape[0] < 4:
        return None
    mfcc = (np.log(power @ _mel_filterbank().T + 1e-10) @ _dct_matrix().T)[:, 1:]
    freqs = np.fft.rfftfreq(_N_FFT, 1.0 / SAMPLE_RATE)
    centroid = (power @ freqs) / np.maximum(power.sum(axis=1), 1e-10) / (SAMPLE_RATE / 2)
    return np.concatenate([mfcc.mean(axis=0), mfcc.std(axis=0), [centroid.mean(), centroid.std()]])


def _weighted_mean(vectors: list[tuple[np.ndarray, int]]) -> np.ndarray | None:
    if not vectors:
        return None
    weights = np.array([w for _v, w in vectors], dtype=np.float64)
    stacked = np.stack([v for v, _w in vectors])
    return (stacked * weights[:, None]).sum(axis=0) / max(1.0, float(weights.sum()))


def _embed_units(
    units: list[_Unit],
    *,
    wav_path: str | Path | None,
    cfg: StitchingConfig,
    mode: str,
    warnings: list[dict[str, str]],
    embedder_factory: Callable[[], SpeakerEmbedder] | None,
    on_memory: Callable[[MemoryReleaseReport], None] | None,
) -> str | None:
    """Fills `unit.vector` and returns the acoustic backend used, or None when no acoustic match is possible."""
    path = Path(wav_path) if wav_path else None
    if path is None or not path.is_file():
        warnings.append(_warning("speaker_stitch_no_audio", "The episode audio was unavailable for voice matching."))
        return None
    try:
        reader = _WavReader(path)
    except (OSError, EOFError, ValueError, wave.Error):
        warnings.append(_warning("speaker_stitch_no_audio", "The episode audio could not be read for voice matching."))
        return None

    segments_by_chunk: dict[int, list[dict[str, Any]]] = {}
    for unit in units:
        segments_by_chunk.setdefault(unit.chunk_pos, []).extend(unit.segments)
    try:
        clips_by_unit: list[list[np.ndarray]] = []
        for unit in units:
            others = [s for s in segments_by_chunk[unit.chunk_pos] if _segment_label(s) != unit.local_label]
            clips_by_unit.append(_gather_unit_clips(unit, others, reader, cfg))
    finally:
        reader.close()

    if sum(1 for clips in clips_by_unit if clips) < 2:
        warnings.append(_warning(
            "speaker_stitch_insufficient_audio",
            "Too little clean speech was found for voice matching.",
        ))
        return None

    if mode == "auto":
        embedder: SpeakerEmbedder | None = None
        loaded_wavlm = False
        try:
            if embedder_factory is not None:
                embedder = embedder_factory()
            else:
                embedder = _WavLMEmbedder(allow_download=cfg.allow_model_download)
                loaded_wavlm = True
            for unit, clips in zip(units, clips_by_unit):
                vectors = [(vec, clip.size) for clip in clips if (vec := _l2(embedder.embed(clip))) is not None]
                mean = _weighted_mean(vectors)
                unit.vector = _l2(mean) if mean is not None else None
            if sum(1 for u in units if u.vector is not None) >= 2:
                return BACKEND_WAVLM
            warnings.append(_warning(
                "speaker_stitch_wavlm_unavailable",
                "WavLM returned too few usable voice embeddings. Using the spectral fallback.",
            ))
        except ImportError:
            warnings.append(_warning(
                "speaker_stitch_wavlm_unavailable",
                "WavLM voice matching needs transformers and torch (worker diarization extra). "
                "Using the spectral fallback.",
            ))
        except OSError:
            warnings.append(_warning(
                "speaker_stitch_wavlm_unavailable",
                f"{WAVLM_SV_REPO} is not cached and could not be downloaded. Using the spectral fallback.",
            ))
        except Exception as exc:
            warnings.append(_warning(
                "speaker_stitch_wavlm_unavailable",
                f"WavLM voice matching failed ({type(exc).__name__}). Using the spectral fallback.",
            ))
        finally:
            if embedder is not None:
                embedder.close()
            del embedder
            if loaded_wavlm:
                report = release_accelerator_memory("stage15_speaker_stitching")
                if on_memory:
                    on_memory(report)
        for unit in units:
            unit.vector = None

    raw: list[np.ndarray | None] = []
    for clips in clips_by_unit:
        feats = [(f, clip.size) for clip in clips if (f := spectral_features(clip)) is not None]
        raw.append(_weighted_mean(feats))
    present = [(i, vec) for i, vec in enumerate(raw) if vec is not None]
    if len(present) < cfg.spectral_min_units:
        warnings.append(_warning(
            "speaker_stitch_insufficient_audio",
            "Too few chunk speakers had clean speech for spectral voice matching.",
        ))
        return None
    # Episode-level standardization makes cosine similarity discriminative for raw timbre statistics.
    matrix = np.stack([vec for _i, vec in present])
    standardized = (matrix - matrix.mean(axis=0)) / (matrix.std(axis=0) + 1e-6)
    for row, (idx, _vec) in enumerate(present):
        units[idx].vector = _l2(standardized[row])
    return BACKEND_SPECTRAL


# MARK: - Matching


def _overlap_anchor_votes(
    prev: tuple[Any, list[dict[str, Any]]],
    cur: tuple[Any, list[dict[str, Any]]],
    cfg: StitchingConfig,
) -> dict[str, Counter[str]]:
    """Counts utterances transcribed in both chunks of an overlap window: `{cur_local: {prev_local: votes}}`."""
    window_start = int(getattr(cur[0], "start_offset_ms", 0) or 0)
    window_end = int(getattr(prev[0], "end_offset_ms", 0) or 0)
    if window_end <= window_start:
        return {}
    pad = cfg.anchor_window_pad_ms

    def in_window(seg: dict[str, Any]) -> bool:
        return bool(_segment_label(seg)) and int(seg["endMs"]) >= window_start - pad and int(seg["startMs"]) <= window_end + pad

    prev_segs = [s for s in prev[1] if in_window(s)]
    votes: dict[str, Counter[str]] = {}
    for c in (s for s in cur[1] if in_window(s)):
        c_start, c_end = int(c["startMs"]), int(c["endMs"])
        c_norm = normalize_japanese_for_compare(str(c.get("text") or ""))
        best: str | None = None
        best_score = 0.0
        for p in prev_segs:
            p_start, p_end = int(p["startMs"]), int(p["endMs"])
            ratio = _overlap_ms(c_start, c_end, p_start, p_end) / max(1, min(c_end - c_start, p_end - p_start))
            if ratio < cfg.anchor_min_overlap_ratio:
                continue
            p_norm = normalize_japanese_for_compare(str(p.get("text") or ""))
            text_sim = SequenceMatcher(None, c_norm, p_norm).ratio() if c_norm and p_norm else 0.0
            if text_sim < cfg.anchor_min_text_similarity:
                continue
            score = 0.5 * ratio + 0.5 * text_sim
            if score > best_score:
                best, best_score = _segment_label(p), score
        if best:
            votes.setdefault(_segment_label(c), Counter())[best] += 1
    return votes


def _max_weight_assignment(scores: list[list[float | None]], threshold: float) -> list[int]:
    """Optimal one-to-one assignment maximizing Σ(score − threshold) over pairs at or above `threshold`.

    Returns the matched column per row or -1. Each row also owns a private zero-gain "new speaker"
    column, so the Hungarian solve never forces a below-threshold match.
    """
    rows = len(scores)
    cols = len(scores[0]) if rows else 0
    if not rows or not cols:
        return [-1] * rows
    big = 1e6
    width = cols + rows
    cost = [[big] * width for _ in range(rows)]
    for i in range(rows):
        for j in range(cols):
            score = scores[i][j]
            if score is not None and score >= threshold:
                cost[i][j] = -(score - threshold)
        cost[i][cols + i] = 0.0
    columns = _hungarian(cost)
    return [col if col < cols and cost[i][col] < big else -1 for i, col in enumerate(columns)]


def _hungarian(cost: list[list[float]]) -> list[int]:
    """Kuhn–Munkres with potentials for an n × m cost matrix (n ≤ m); deterministic, O(n²·m)."""
    n, m = len(cost), len(cost[0])
    inf = float("inf")
    u = [0.0] * (n + 1)
    v = [0.0] * (m + 1)
    p = [0] * (m + 1)
    way = [0] * (m + 1)
    for i in range(1, n + 1):
        p[0] = i
        j0 = 0
        minv = [inf] * (m + 1)
        used = [False] * (m + 1)
        while True:
            used[j0] = True
            i0 = p[j0]
            delta = inf
            j1 = 0
            for j in range(1, m + 1):
                if used[j]:
                    continue
                cur = cost[i0 - 1][j - 1] - u[i0] - v[j]
                if cur < minv[j]:
                    minv[j] = cur
                    way[j] = j0
                if minv[j] < delta:
                    delta = minv[j]
                    j1 = j
            for j in range(m + 1):
                if used[j]:
                    u[p[j]] += delta
                    v[j] -= delta
                else:
                    minv[j] -= delta
            j0 = j1
            if p[j0] == 0:
                break
        while True:
            j1 = way[j0]
            p[j0] = p[j1]
            j0 = j1
            if j0 == 0:
                break
    result = [-1] * n
    for j in range(1, m + 1):
        if p[j]:
            result[p[j] - 1] = j - 1
    return result


UnitKey = tuple[int, str]


def _acoustic_assignment(
    chunks: ChunkResults, units: list[_Unit], cfg: StitchingConfig, backend: str
) -> tuple[dict[UnitKey, int], dict[UnitKey, str], dict[UnitKey, float], list[np.ndarray | None]]:
    threshold = cfg.wavlm_threshold if backend == BACKEND_WAVLM else cfg.spectral_threshold
    assignment: dict[UnitKey, int] = {}
    methods: dict[UnitKey, str] = {}
    similarities: dict[UnitKey, float] = {}
    # Duration-weighted sums of unit vectors; the running centroid is the normalized sum.
    centroid_sums: list[np.ndarray | None] = []

    def new_global(unit: _Unit, method: str) -> None:
        assignment[(unit.chunk_pos, unit.local_label)] = len(centroid_sums)
        methods[(unit.chunk_pos, unit.local_label)] = method
        centroid_sums.append(unit.vector * float(max(1, unit.voiced_ms)) if unit.vector is not None else None)

    for pos in range(len(chunks)):
        chunk_units = [u for u in units if u.chunk_pos == pos]
        if pos == 0 or not centroid_sums:
            for unit in chunk_units:
                new_global(unit, "new_speaker" if unit.vector is not None else "insufficient_audio")
            continue

        anchors: dict[str, int] = {}
        for cur_label, counter in _overlap_anchor_votes(chunks[pos - 1], chunks[pos], cfg).items():
            prev_label = sorted(counter.items(), key=lambda kv: (-kv[1], kv[0]))[0][0]
            prev_global = assignment.get((pos - 1, prev_label))
            if prev_global is not None:
                anchors[cur_label] = prev_global

        centroids = [_l2(s) if s is not None else None for s in centroid_sums]
        scores: list[list[float | None]] = []
        raw_cos: list[list[float | None]] = []
        for unit in chunk_units:
            row: list[float | None] = []
            cos_row: list[float | None] = []
            for g, centroid in enumerate(centroids):
                cos = float(np.dot(unit.vector, centroid)) if unit.vector is not None and centroid is not None else None
                cos_row.append(cos)
                if anchors.get(unit.local_label) == g:
                    row.append((cos if cos is not None else threshold) + cfg.anchor_bonus)
                else:
                    row.append(cos)
            scores.append(row)
            raw_cos.append(cos_row)

        matched = _max_weight_assignment(scores, threshold)
        for unit, g, cos_row in zip(chunk_units, matched, raw_cos):
            key = (unit.chunk_pos, unit.local_label)
            if g < 0:
                new_global(unit, "new_speaker" if unit.vector is not None else "insufficient_audio")
                continue
            assignment[key] = g
            anchored = anchors.get(unit.local_label) == g
            cos = cos_row[g]
            if cos is not None:
                similarities[key] = cos
            methods[key] = ("embedding_anchor" if cos is not None else "overlap_anchor") if anchored else "embedding"
            if unit.vector is not None:
                weight = float(max(1, unit.voiced_ms))
                current = centroid_sums[g]
                centroid_sums[g] = unit.vector * weight if current is None else current + unit.vector * weight
    return assignment, methods, similarities, centroid_sums


def _overlap_assignment(
    chunks: ChunkResults, units: list[_Unit]
) -> tuple[dict[UnitKey, int], dict[UnitKey, str], dict[UnitKey, float]]:
    """S-038 overlap-window text/time stitching, re-expressed as a unit → provisional global mapping."""
    remapped = remap_chunk_speakers_by_overlap(chunks)
    provisional: dict[str, int] = {}
    assignment: dict[UnitKey, int] = {}
    for pos, ((_spec, original), (_spec2, updated)) in enumerate(zip(chunks, remapped)):
        for before, after in zip(original, updated):
            local = _segment_label(before)
            if not local or (pos, local) in assignment:
                continue
            target = _segment_label(after) or local
            assignment[(pos, local)] = provisional.setdefault(target, len(provisional))
    methods = {(u.chunk_pos, u.local_label): "overlap" for u in units}
    return assignment, methods, {}


# MARK: - Canonical labels & output


def _label_style(units: list[_Unit]) -> str:
    return "moss" if units and all(_MOSS_LABEL_RE.match(u.local_label) for u in units) else "speaker"


def _canonical_labels(units: list[_Unit], assignment: dict[UnitKey, int], style: str) -> dict[int, str]:
    """Orders provisional globals by first appearance across the episode (ties by creation order)."""
    first_seen: dict[int, int] = {}
    for unit in units:
        g = assignment[(unit.chunk_pos, unit.local_label)]
        first_seen[g] = min(first_seen.get(g, unit.first_start_ms), unit.first_start_ms)
    ordered = sorted(first_seen, key=lambda g: (first_seen[g], g))
    if style == "moss":
        return {g: f"S{rank + 1:02d}" for rank, g in enumerate(ordered)}
    return {g: f"SPEAKER_{rank:02d}" for rank, g in enumerate(ordered)}


def _apply_labels(
    chunks: ChunkResults, units: list[_Unit], assignment: dict[UnitKey, int], labels: dict[int, str]
) -> ChunkResults:
    out: ChunkResults = []
    for pos, (spec, segs) in enumerate(chunks):
        updated: list[dict[str, Any]] = []
        for seg in segs:
            cloned = dict(seg)
            local = _segment_label(seg)
            g = assignment.get((pos, local)) if local else None
            if g is not None:
                cloned["speakerLabel"] = labels[g]
            updated.append(cloned)
        out.append((spec, updated))
    return out


def _chunks_overlap(chunks: ChunkResults) -> bool:
    for (prev, _a), (cur, _b) in zip(chunks, chunks[1:]):
        if int(getattr(cur, "start_offset_ms", 0) or 0) < int(getattr(prev, "end_offset_ms", 0) or 0):
            return True
    return False


def _mapping_row(unit: _Unit, global_label: str, method: str, similarity: float | None = None) -> dict[str, Any]:
    row: dict[str, Any] = {
        "chunkIndex": unit.chunk_pos,
        "localLabel": unit.local_label,
        "globalLabel": global_label,
        "method": method,
        "voicedMs": int(unit.voiced_ms),
    }
    if similarity is not None and np.isfinite(similarity):
        row["similarity"] = round(float(similarity), 4)
    return row


def _warning(code: str, message: str) -> dict[str, str]:
    return {"code": code, "message": message}


def _log_warnings(warnings: list[dict[str, str]]) -> None:
    for item in warnings:
        logging.warning("speaker_stitch %s: %s", item["code"], item["message"])


# MARK: - Episode Speaker Centroids & Representative Clips (12-14b)


def select_representative_clip(
    segments: Sequence[dict[str, Any]],
    other_segments: Sequence[dict[str, Any]],
    *,
    min_ms: int = 1_500,
    max_ms: int = 5_000,
    ideal_ms: int = 3_000,
    max_crosstalk_ratio: float = 0.2,
    wav_reader: _WavReader | None = None,
    config: StitchingConfig | None = None,
) -> dict[str, int] | None:
    """Selects the cleanest mid-length (1.5 s–5.0 s) single-speaker clip suitable for auditioning."""
    cfg = config or StitchingConfig()
    ideal_candidates: list[tuple[int, float, int, int, int, int]] = []
    long_candidates: list[tuple[int, float, int, int, int]] = []
    fallback_candidates: list[tuple[float, int, int, int, int]] = []

    other_spans = [
        (max(0, int(o.get("startMs") or 0)), max(0, int(o.get("endMs") or 0)))
        for o in other_segments
    ]

    for seg in segments:
        start = max(0, int(seg.get("startMs") or 0))
        end = max(0, int(seg.get("endMs") or 0))
        duration = end - start
        if duration <= 0:
            continue
        crosstalk = sum(_overlap_ms(start, end, os_, oe_) for os_, oe_ in other_spans if oe_ > os_)
        ratio = crosstalk / max(1, duration)

        if min_ms <= duration <= max_ms and ratio <= max_crosstalk_ratio:
            clean_rank = 0
            if wav_reader is not None:
                clip = wav_reader.read(start, end)
                clean_rank = 0 if _clean_clip(clip, cfg) else 1
            ideal_candidates.append((clean_rank, round(ratio, 4), abs(duration - ideal_ms), start, start, end))
        elif duration > max_ms and ratio <= max_crosstalk_ratio:
            clip_end = min(end, start + min(max_ms, 4_000))
            clean_rank = 0
            if wav_reader is not None:
                clip = wav_reader.read(start, clip_end)
                clean_rank = 0 if _clean_clip(clip, cfg) else 1
            long_candidates.append((clean_rank, round(ratio, 4), start, start, clip_end))
        else:
            clip_end = min(end, start + max_ms)
            fallback_candidates.append((round(ratio, 4), -(clip_end - start), start, start, clip_end))

    if ideal_candidates:
        ideal_candidates.sort()
        _c, _r, _d, _s0, s, e = ideal_candidates[0]
        return {"start_ms": int(s), "end_ms": int(e)}
    if long_candidates:
        long_candidates.sort()
        _c, _r, _s0, s, e = long_candidates[0]
        return {"start_ms": int(s), "end_ms": int(e)}
    if fallback_candidates:
        fallback_candidates.sort()
        _r, _neg, _s0, s, e = fallback_candidates[0]
        return {"start_ms": int(s), "end_ms": int(e)}
    return None


def build_speaker_centroids(
    segments: Sequence[dict[str, Any]],
    *,
    embeddings_by_speaker: dict[str, np.ndarray] | None = None,
    wav_path: str | Path | None = None,
    config: StitchingConfig | None = None,
) -> list[dict[str, Any]]:
    """Builds per-episode speaker summaries (`speaker_centroids`) with optional L2-normalized WavLM embeddings."""
    cfg = config or StitchingConfig()
    by_speaker: dict[str, list[dict[str, Any]]] = {}
    first_seen: dict[str, int] = {}

    for seg in segments:
        label = _segment_label(seg)
        if not label:
            continue
        start = max(0, int(seg.get("startMs") or 0))
        by_speaker.setdefault(label, []).append(seg)
        first_seen[label] = min(first_seen.get(label, start), start)

    if not by_speaker:
        return []

    reader: _WavReader | None = None
    path = Path(wav_path) if wav_path else None
    if path is not None and path.is_file():
        try:
            reader = _WavReader(path)
        except (OSError, EOFError, ValueError, wave.Error):
            reader = None

    ordered_ids = sorted(by_speaker, key=lambda sid: (first_seen[sid], sid))
    results: list[dict[str, Any]] = []
    try:
        for speaker_id in ordered_ids:
            segs = by_speaker[speaker_id]
            others = [s for other_id, other_segs in by_speaker.items() if other_id != speaker_id for s in other_segs]
            total_ms = sum(max(0, int(s.get("endMs") or 0) - int(s.get("startMs") or 0)) for s in segs)
            rep = select_representative_clip(segs, others, wav_reader=reader, config=cfg)

            row: dict[str, Any] = {
                "speaker_id": speaker_id,
                "segment_count": len(segs),
                "total_duration_ms": int(total_ms),
            }
            if rep is not None:
                row["representative_clip"] = rep
            if embeddings_by_speaker is not None and speaker_id in embeddings_by_speaker:
                norm_vec = _l2(embeddings_by_speaker[speaker_id])
                if norm_vec is not None:
                    row["embedding"] = [float(x) for x in norm_vec]
            results.append(row)
    finally:
        if reader is not None:
            reader.close()
    return results


def extract_speaker_centroids(
    segments: Sequence[dict[str, Any]],
    *,
    wav_path: str | Path | None = None,
    mode: str = "auto",
    config: StitchingConfig | None = None,
    embedder_factory: Callable[[], SpeakerEmbedder] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
) -> list[dict[str, Any]]:
    """Extracts per-speaker WavLM centroids & representative clips for a single-chunk diarized episode.

    Omits `embedding` cleanly when audio or WavLM weights are unavailable and never raises.
    """
    cfg = config or StitchingConfig()
    seg_list = list(segments)
    units = _collect_units([(None, seg_list)])
    if not units:
        return []

    normalized_mode = (mode or "auto").strip().lower()
    embeddings_by_speaker: dict[str, np.ndarray] | None = None
    path = Path(wav_path) if wav_path else None

    if normalized_mode == "auto" and path is not None and path.is_file():
        reader: _WavReader | None = None
        try:
            reader = _WavReader(path)
            clips_by_unit: list[list[np.ndarray]] = []
            for unit in units:
                others = [s for s in seg_list if _segment_label(s) != unit.local_label]
                clips_by_unit.append(_gather_unit_clips(unit, others, reader, cfg))
        except (OSError, EOFError, ValueError, wave.Error):
            clips_by_unit = []
        finally:
            if reader is not None:
                reader.close()

        if any(clips_by_unit):
            embedder: SpeakerEmbedder | None = None
            loaded_wavlm = False
            try:
                if embedder_factory is not None:
                    embedder = embedder_factory()
                else:
                    embedder = _WavLMEmbedder(allow_download=cfg.allow_model_download)
                    loaded_wavlm = True
                computed: dict[str, np.ndarray] = {}
                for unit, clips in zip(units, clips_by_unit):
                    if not clips:
                        continue
                    vectors = [(vec, clip.size) for clip in clips if (vec := _l2(embedder.embed(clip))) is not None]
                    mean = _weighted_mean(vectors)
                    norm_vec = _l2(mean) if mean is not None else None
                    if norm_vec is not None:
                        computed[unit.local_label] = norm_vec
                if computed:
                    embeddings_by_speaker = computed
            except Exception:
                embeddings_by_speaker = None
            finally:
                if embedder is not None:
                    embedder.close()
                del embedder
                if loaded_wavlm:
                    report = release_accelerator_memory("stage15_speaker_centroids")
                    if on_memory:
                        on_memory(report)

    return build_speaker_centroids(
        seg_list,
        embeddings_by_speaker=embeddings_by_speaker,
        wav_path=wav_path,
        config=cfg,
    )

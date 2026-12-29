"""Targeted Selective Re-Extraction worker handler (`selective_reextract`).

Supports four bounded, strictly path-confined operations without touching full-episode
Stage 1-3.5 caches:
- `re_ocr`: re-runs Stage 2 Vision OCR on selected cue crops using the requested engine/model.
- `rebuild_temporal_median`: computes per-pixel RGB temporal-median PNG composites across 3-5
  frame grabs per cue (suppressing moving backgrounds behind static hardsubs), optionally
  running OCR on the rebuilt composites.
- `re_transcribe_slice`: extracts `[startMs, endMs]` from the episode WAV (with optional
  `vocalIsolationMode`) and runs Stage 1.5 STT strictly on that slice, offsetting timestamps
  back onto the episode timeline.
- `re_run_qa_slice`: runs Stage 3.5 Translation QA strictly on the selected cue slice.
"""

from __future__ import annotations

from io import BytesIO
import tempfile
import time
import wave
from pathlib import Path
from typing import Any, Callable, Sequence

import numpy as np
from PIL import Image

from .gemini import canonical_model
from multi_lock_on_system_worker.contact_sheet import safe_image_bytes
from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.rate_limit import RateLimitEvent
from multi_lock_on_system_worker.safety import atomic_output, confined_directory, confined_file, trusted_roots
from multi_lock_on_system_worker.stage15_stt import Stage15ProviderError, run_stage15_stt
from multi_lock_on_system_worker.stage2_ocr import Stage2Provider, Stage2ProviderError, run_stage2_ocr
from multi_lock_on_system_worker.stage35_qa import Stage35ProviderError, run_stage35_qa
from multi_lock_on_system_worker.vocal_isolation import (
    VOCAL_ISOLATION_MODES,
    VocalIsolationError,
    MAX_WAV_BYTES,
)

SELECTIVE_REEXTRACT_OPERATIONS = frozenset(
    {
        "re_ocr",
        "rebuild_temporal_median",
        "re_transcribe_slice",
        "re_run_qa_slice",
    }
)
MAX_MEDIAN_FRAMES_PER_CUE = 9
MAX_SELECTIVE_CUES = 120


class SelectiveReextractError(RuntimeError):
    """Raised when a selective re-extraction request is invalid or fails."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code


def _safe_filename_stem(raw: str, fallback: str) -> str:
    cleaned = "".join(c if c.isalnum() or c in ("-", "_") else "_" for c in str(raw or ""))[:64]
    return cleaned or fallback


def _allowed_crop_roots(output_dir: Path, job_id: str) -> list[Path]:
    """Confines crop/frame paths strictly to `output_dir` (and optionally sibling `stage1/crops` under `Cache/<jobID>`)."""
    roots = [output_dir]
    if job_id:
        for parent in output_dir.parents:
            if parent.name == job_id and parent.parent.name == "Cache":
                stage1_dir = parent / "stage1"
                crops_dir = stage1_dir / "crops"
                if not stage1_dir.is_symlink() and not crops_dir.is_symlink() and crops_dir.is_dir():
                    roots.append(crops_dir)
                break
    return roots


def _allowed_audio_roots(output_dir: Path, job_id: str) -> list[Path]:
    """Confines audio WAV inputs to `output_dir` (and optionally sibling `stage15` under `Cache/<jobID>`)."""
    roots = [output_dir]
    if job_id:
        for parent in output_dir.parents:
            if parent.name == job_id and parent.parent.name == "Cache":
                stage15_dir = parent / "stage15"
                if not stage15_dir.is_symlink() and stage15_dir.is_dir():
                    roots.append(stage15_dir)
                break
    return roots


def _validate_explicit_crop_path(raw_path: str, allowed_roots: Sequence[Path]) -> bytes:
    data = safe_image_bytes(Path(raw_path.strip()), allowed_roots)
    if not data:
        raise SelectiveReextractError("invalid_path", "Crop image is invalid or outside confined root.")
    return data


def _retain(snapshots: dict[str, bytes], key: str, data: bytes) -> None:
    if key in snapshots or sum(map(len, snapshots.values())) + len(data) > 256 * 1024**2:
        raise SelectiveReextractError("invalid_frames", "Duplicate crop or batch over 256 MiB.")
    snapshots[key] = data


def compute_temporal_median_png(
    frame_paths: Sequence[Path],
    output_path: Path,
    *,
    allowed_roots: Sequence[Path],
    snapshots: dict[str, bytes] | None = None,
    cue_id: str = "",
) -> Path:
    """Computes a per-pixel RGB temporal-median PNG composite across 2-9 validated frame crops."""
    if not frame_paths:
        raise SelectiveReextractError("invalid_frames", "At least one frame path is required for temporal median.")
    if len(frame_paths) > MAX_MEDIAN_FRAMES_PER_CUE:
        raise SelectiveReextractError(
            "invalid_frames",
            f"Temporal median accepts at most {MAX_MEDIAN_FRAMES_PER_CUE} frames per cue.",
        )
    if output_path.is_symlink() or output_path.parent.is_symlink():
        raise SelectiveReextractError("invalid_path", "Refusing symlinked temporal median output.")

    arrays: list[np.ndarray] = []
    target_size: tuple[int, int] | None = None

    for path in frame_paths:
        data = _validate_explicit_crop_path(str(path), allowed_roots)
        with Image.open(BytesIO(data), formats=("PNG", "JPEG")) as img:
            rgb = img.convert("RGB")
            if target_size is None:
                target_size = rgb.size
            elif rgb.size != target_size:
                rgb = rgb.resize(target_size, Image.Resampling.BILINEAR)
            arrays.append(np.asarray(rgb, dtype=np.uint8))

    if len(arrays) == 1:
        median_arr = arrays[0]
    else:
        stack = np.stack(arrays, axis=0)
        median_arr = np.median(stack, axis=0).astype(np.uint8)

    buffer = BytesIO()
    Image.fromarray(median_arr).save(buffer, format="PNG", compress_level=6)
    if snapshots is not None:
        _retain(snapshots, cue_id, buffer.getvalue())
    try:
        with atomic_output(output_path) as out:
            out.write(buffer.getvalue())
    except (OSError, ValueError) as exc:
        raise SelectiveReextractError("invalid_path", "Unsafe temporal median output.") from exc
    return output_path


def slice_wav_range(
    source_wav: Path,
    output_wav: Path,
    *,
    start_ms: int,
    end_ms: int,
    allowed_roots: Sequence[Path],
) -> tuple[Path, int, int]:
    """Sample-accurately slices `[start_ms, end_ms]` from a validated WAV file into `output_wav`."""
    if output_wav.is_symlink() or output_wav.parent.is_symlink():
        raise SelectiveReextractError("invalid_path", "Refusing symlinked audio slice output.")

    clamped_start = max(0, int(start_ms))
    clamped_end = max(clamped_start + 100, int(end_ms))

    with confined_file(source_wav, allowed_roots, MAX_WAV_BYTES) as source, wave.open(source, "rb") as wf:
        rate = wf.getframerate()
        total_frames = wf.getnframes()
        n_channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        if rate <= 0 or total_frames <= 0:
            raise SelectiveReextractError("empty_audio", "Audio WAV has zero frames.")
        start_frame = min(total_frames, int(round((clamped_start / 1000.0) * rate)))
        end_frame = min(total_frames, max(start_frame + 1, int(round((clamped_end / 1000.0) * rate))))
        if start_frame >= total_frames:
            raise SelectiveReextractError("invalid_time_range", "Audio slice start exceeds track duration.")
        wf.setpos(start_frame)
        if not (8000 <= rate <= 192000 and 1 <= n_channels <= 8 and 1 <= sampwidth <= 4):
            raise VocalIsolationError("Invalid audio format.")
        with atomic_output(output_wav) as file, wave.open(file, "wb") as out_wf:
            out_wf.setnchannels(n_channels)
            out_wf.setsampwidth(sampwidth)
            out_wf.setframerate(rate)
            remaining = end_frame - start_frame
            while remaining:
                count = min(remaining, 32768)
                pcm = wf.readframes(count)
                if len(pcm) != count * n_channels * sampwidth:
                    raise VocalIsolationError("Truncated audio slice.")
                out_wf.writeframesraw(pcm)
                remaining -= count
    return output_wav, round(start_frame * 1000 / rate), round(end_frame * 1000 / rate)


def run_selective_reextract(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    stage2_provider_override: Stage2Provider | None = None,
    stt_provider_call: Callable[..., Any] | None = None,
    qa_llm_call: Callable[..., str] | None = None,
) -> dict[str, Any]:
    """Executes one targeted selective re-extraction operation with strict path confinement and memory cleanup."""
    started = time.monotonic()
    operation = str(payload.get("operation") or "").strip().lower()
    if operation not in SELECTIVE_REEXTRACT_OPERATIONS:
        raise SelectiveReextractError(
            "invalid_operation",
            f"Unsupported selective_reextract operation {operation!r}.",
        )

    raw_output_dir = payload.get("outputDir")
    try:
        output_dir = confined_directory(raw_output_dir, trusted_roots(), "reextract")
    except ValueError as exc:
        raise SelectiveReextractError("invalid_path", str(exc)) from exc

    job_id = str(payload.get("jobID") or "").strip()
    crop_roots = _allowed_crop_roots(output_dir, job_id)
    audio_roots = _allowed_audio_roots(output_dir, job_id)

    snapshots: dict[str, bytes] = {}
    memory_released = False

    def _forward_memory(report: MemoryReleaseReport) -> None:
        nonlocal memory_released
        memory_released = memory_released or report.released_any
        if on_memory is not None:
            on_memory(report)

    try:
        if operation == "re_ocr":
            raw_cues = list(payload.get("cues") or [])
            if not raw_cues:
                raise SelectiveReextractError("empty_selection", "No cues supplied for selective re-OCR.")
            if len(raw_cues) > MAX_SELECTIVE_CUES:
                raise SelectiveReextractError("selection_too_large", f"Selective re-OCR supports at most {MAX_SELECTIVE_CUES} cues.")

            validated_cues: list[dict[str, Any]] = []
            for raw in raw_cues:
                if not isinstance(raw, dict):
                    raise SelectiveReextractError("invalid_cue", "Each cue entry must be a JSON object.")
                crop_path = str(raw.get("cropPath") or "").strip()
                if crop_path:
                    _retain(snapshots, str(raw.get("id")), _validate_explicit_crop_path(crop_path, crop_roots))
                validated_cues.append(dict(raw))

            stage2_payload: dict[str, Any] = {
                "jobID": job_id,
                "engine": str(payload.get("engine") or "geminiAPI"),
                "model": canonical_model(str(payload.get("model") or "gemini-helium")),
                "mediaResolution": str(payload.get("mediaResolution") or "HIGH"),
                "thinkingLevel": str(payload.get("thinkingLevel") or "low"),
                "batchSize": int(payload.get("batchSize") or min(12, max(1, len(validated_cues)))),
                "temperature": float(payload.get("temperature") or 0.0),
                "baseURL": payload.get("baseURL"),
                "sourceLanguage": str(payload.get("sourceLanguage") or "jpn"),
                "cues": validated_cues,
                "styleSamples": [],
                "glossary": list(payload.get("glossary") or []),
                "sttSegments": list(payload.get("sttSegments") or []),
                "outputDir": str(output_dir),
                "mockBatchResponses": payload.get("mockBatchResponses"),
            }
            try:
                stage2_res = run_stage2_ocr(
                    stage2_payload,
                    provider_override=stage2_provider_override, crop_snapshots=snapshots,
                    on_progress=on_progress,
                    on_memory=_forward_memory,
                    on_rate_limited=on_rate_limited,
                )
            except Stage2ProviderError as exc:
                raise SelectiveReextractError("re_ocr_failed", str(exc)) from exc

            elapsed_ms = max(1, int((time.monotonic() - started) * 1000))
            return {
                "operation": operation,
                "ocrCues": stage2_res.get("cues") or [],
                "rebuiltCrops": [],
                "sttSegments": [],
                "qaSuggestions": [],
                "provider": str(stage2_res.get("provider") or stage2_payload["engine"]),
                "model": str(stage2_res.get("model") or stage2_payload["model"]),
                "elapsedMs": elapsed_ms,
                "memoryReleased": memory_released or bool(stage2_res.get("memoryReleased")),
                "usage": stage2_res.get("usage"),
            }

        if operation == "rebuild_temporal_median":
            targets = list(payload.get("medianTargets") or [])
            if not targets:
                raise SelectiveReextractError("empty_selection", "No medianTargets supplied for rebuild_temporal_median.")
            if len(targets) > MAX_SELECTIVE_CUES:
                raise SelectiveReextractError("selection_too_large", f"At most {MAX_SELECTIVE_CUES} median targets supported.")

            medians_dir = output_dir / "medians"
            rebuilt_crops: list[dict[str, Any]] = []
            ocr_cues_input: list[dict[str, Any]] = []

            run_ocr = bool(payload.get("runOCR", True)) and str(payload.get("engine") or "").strip().lower() not in ("", "none", "disabled")
            for idx, target in enumerate(targets):
                if not isinstance(target, dict):
                    raise SelectiveReextractError("invalid_target", "Each median target must be a JSON object.")
                cue_id = str(target.get("cueID") or target.get("id") or "").strip()
                if not cue_id:
                    raise SelectiveReextractError("invalid_target", "Median target missing cueID.")
                raw_frames = target.get("framePaths")
                if not isinstance(raw_frames, list) or not raw_frames:
                    raise SelectiveReextractError("invalid_frames", f"Median target {cue_id} missing framePaths.")
                frame_paths = [Path(str(fp)) for fp in raw_frames]
                out_png = medians_dir / f"median_{idx:03d}_{_safe_filename_stem(cue_id, 'cue')}.png"
                written = compute_temporal_median_png(
                    frame_paths, out_png, allowed_roots=crop_roots, snapshots=snapshots if run_ocr else None, cue_id=cue_id
                )
                rebuilt_crops.append(
                    {
                        "cueID": cue_id,
                        "medianCropPath": str(written),
                        "frameCount": len(frame_paths),
                    }
                )
                ocr_cues_input.append(
                    {
                        "id": cue_id,
                        "index": int(target.get("index") or (idx + 1)),
                        "startMs": int(target.get("startMs") or 0),
                        "endMs": int(target.get("endMs") or 1000),
                        "zone": str(target.get("zone") or "bottom"),
                        "cropPath": str(written),
                        "stage1Text": str(target.get("stage1Text") or ""),
                    }
                )
                if on_progress is not None:
                    on_progress(
                        0.45 * ((idx + 1) / max(1, len(targets))),
                        idx + 1,
                        len(targets),
                        f"Rebuilt temporal median {idx + 1} / {len(targets)}…",
                    )

            ocr_results: list[dict[str, Any]] = []
            usage = None
            provider_name = str(payload.get("engine") or "none")
            model_name = canonical_model(str(payload.get("model") or ""))

            if run_ocr:
                stage2_payload = {
                    "jobID": job_id,
                    "engine": provider_name,
                    "model": model_name or "gemini-helium",
                    "mediaResolution": str(payload.get("mediaResolution") or "HIGH"),
                    "thinkingLevel": str(payload.get("thinkingLevel") or "low"),
                    "batchSize": int(payload.get("batchSize") or min(12, max(1, len(ocr_cues_input)))),
                    "temperature": float(payload.get("temperature") or 0.0),
                    "baseURL": payload.get("baseURL"),
                    "sourceLanguage": str(payload.get("sourceLanguage") or "jpn"),
                    "cues": ocr_cues_input,
                    "styleSamples": [],
                    "glossary": list(payload.get("glossary") or []),
                    "sttSegments": list(payload.get("sttSegments") or []),
                    "outputDir": str(output_dir),
                    "mockBatchResponses": payload.get("mockBatchResponses"),
                }
                try:
                    stage2_res = run_stage2_ocr(
                        stage2_payload,
                        provider_override=stage2_provider_override, crop_snapshots=snapshots,
                        on_progress=(
                            (lambda frac, cur, tot, msg: on_progress(0.45 + frac * 0.55, cur, tot, msg))
                            if on_progress is not None
                            else None
                        ),
                        on_memory=_forward_memory,
                        on_rate_limited=on_rate_limited,
                    )
                except Stage2ProviderError as exc:
                    raise SelectiveReextractError("median_ocr_failed", str(exc)) from exc
                ocr_results = list(stage2_res.get("cues") or [])
                provider_name = str(stage2_res.get("provider") or provider_name)
                model_name = str(stage2_res.get("model") or model_name)
                usage = stage2_res.get("usage")
                memory_released = memory_released or bool(stage2_res.get("memoryReleased"))

            elapsed_ms = max(1, int((time.monotonic() - started) * 1000))
            return {
                "operation": operation,
                "ocrCues": ocr_results,
                "rebuiltCrops": rebuilt_crops,
                "sttSegments": [],
                "qaSuggestions": [],
                "provider": provider_name,
                "model": model_name,
                "elapsedMs": elapsed_ms,
                "memoryReleased": memory_released,
                "usage": usage,
            }

        if operation == "re_transcribe_slice":
            raw_audio = str(payload.get("audioWavPath") or "").strip()
            if not raw_audio:
                raise SelectiveReextractError("missing_audio", "re_transcribe_slice requires audioWavPath.")
            start_ms = int(payload.get("startMs") or 0)
            end_ms = int(payload.get("endMs") or 0)
            if end_ms <= start_ms:
                raise SelectiveReextractError("invalid_time_range", "endMs must be strictly greater than startMs.")

            vocal_mode = str(payload.get("vocalIsolationMode") or "off").strip().lower()
            if vocal_mode not in VOCAL_ISOLATION_MODES:
                raise SelectiveReextractError("invalid_vocal_mode", f"Unsupported vocalIsolationMode {vocal_mode!r}.")

            # Path-only STT adapters receive the output of the descriptor-based slice in a
            # fresh private directory, never a caller-selected or reusable slice pathname.
            with tempfile.TemporaryDirectory(prefix="mlos-stt-slice-") as scratch:
                slice_wav = Path(scratch) / f"slice_{start_ms}_{end_ms}.wav"
                try:
                    written_slice, actual_start_ms, actual_end_ms = slice_wav_range(
                        Path(raw_audio),
                        slice_wav,
                        start_ms=start_ms,
                        end_ms=end_ms,
                        allowed_roots=audio_roots,
                    )
                except (VocalIsolationError, OSError, ValueError, OverflowError, wave.Error) as exc:
                    raise SelectiveReextractError("invalid_path", str(exc)) from exc

                stt_out = output_dir / "stt_slice"
                stt_payload: dict[str, Any] = {
                    "jobID": job_id,
                    "audioWavPath": str(written_slice),
                    "sourceLanguage": str(payload.get("sourceLanguage") or "jpn"),
                    "engine": str(payload.get("engine") or "mlxWhisper"),
                    "model": str(payload.get("model") or ""),
                    "asrFamily": payload.get("asrFamily"),
                    "baseURL": payload.get("baseURL"),
                    "glossary": list(payload.get("glossary") or []),
                    "outputDir": str(stt_out),
                    "vocalIsolationMode": vocal_mode,
                    "mockChunkResponses": payload.get("mockChunkResponses"),
                }
                try:
                    stt_res = run_stage15_stt(
                        stt_payload,
                        on_progress=on_progress,
                        on_memory=_forward_memory,
                        on_rate_limited=on_rate_limited,
                        provider_call=stt_provider_call,
                        # Without an `outputDir`, the folder is one that the worker made in its temporary folder.
                        internal_roots=[Path(scratch), output_dir],
                    )
                except Stage15ProviderError as exc:
                    raise SelectiveReextractError("re_transcribe_failed", str(exc)) from exc

            shifted_segments: list[dict[str, Any]] = []
            for seg in stt_res.get("segments") or []:
                shifted = dict(seg)
                shifted["startMs"] = int(seg.get("startMs", 0)) + actual_start_ms
                shifted["endMs"] = int(seg.get("endMs", 0)) + actual_start_ms
                if isinstance(seg.get("words"), list):
                    shifted["words"] = [
                        {
                            **w,
                            "startMs": int(w.get("startMs", 0)) + actual_start_ms,
                            "endMs": int(w.get("endMs", 0)) + actual_start_ms,
                        }
                        for w in seg["words"]
                        if isinstance(w, dict)
                    ]
                shifted_segments.append(shifted)

            elapsed_ms = max(1, int((time.monotonic() - started) * 1000))
            result_dict: dict[str, Any] = {
                "operation": operation,
                "ocrCues": [],
                "rebuiltCrops": [],
                "sttSegments": shifted_segments,
                "qaSuggestions": [],
                "sliceStartMs": actual_start_ms,
                "sliceEndMs": actual_end_ms,
                "provider": str(stt_res.get("provider") or stt_payload["engine"]),
                "model": str(stt_res.get("model") or stt_payload["model"]),
                "vocalIsolationApplied": bool(stt_res.get("vocalIsolationApplied", False)),
                "vocalIsolationBackend": str(stt_res.get("vocalIsolationBackend") or "none"),
                "elapsedMs": elapsed_ms,
                "memoryReleased": memory_released or bool(stt_res.get("memoryReleased")),
            }
            if stt_res.get("vocalIsolationWarning"):
                result_dict["vocalIsolationWarning"] = str(stt_res["vocalIsolationWarning"])
            return result_dict

        # operation == "re_run_qa_slice"
        qa_cues = list(payload.get("qaCues") or payload.get("cues") or [])
        if not qa_cues:
            raise SelectiveReextractError("empty_selection", "No qaCues supplied for re_run_qa_slice.")
        if len(qa_cues) > MAX_SELECTIVE_CUES:
            raise SelectiveReextractError("selection_too_large", f"At most {MAX_SELECTIVE_CUES} QA cues supported.")

        qa_payload: dict[str, Any] = {
            "jobID": job_id,
            "sourceLanguage": str(payload.get("sourceLanguage") or "jpn"),
            "engine": str(payload.get("engine") or "geminiAPI"),
            "model": canonical_model(str(payload.get("model") or "gemini-helium")),
            "thinkingLevel": str(payload.get("thinkingLevel") or "medium"),
            "temperature": float(payload.get("temperature") if payload.get("temperature") is not None else 0.1),
            "baseURL": payload.get("baseURL"),
            "batchSize": int(payload.get("batchSize") or min(20, max(1, len(qa_cues)))),
            "glossary": list(payload.get("glossary") or []),
            "characterSheetContext": payload.get("characterSheetContext"),
            "cues": qa_cues,
            "outputDir": str(output_dir / "qa_slice"),
            "mockBatchResponses": payload.get("mockBatchResponses"),
        }
        try:
            qa_res = run_stage35_qa(
                qa_payload,
                on_progress=on_progress,
                on_memory=_forward_memory,
                on_rate_limited=on_rate_limited,
                llm_call=qa_llm_call,
            )
        except Stage35ProviderError as exc:
            raise SelectiveReextractError("re_qa_failed", str(exc)) from exc

        elapsed_ms = max(1, int((time.monotonic() - started) * 1000))
        return {
            "operation": operation,
            "ocrCues": [],
            "rebuiltCrops": [],
            "sttSegments": [],
            "qaSuggestions": list(qa_res.get("suggestions") or []),
            "provider": str(qa_res.get("provider") or qa_payload["engine"]),
            "model": str(qa_res.get("model") or qa_payload["model"]),
            "elapsedMs": elapsed_ms,
            "memoryReleased": memory_released or bool(qa_res.get("memoryReleased")),
            "usage": qa_res.get("usage"),
        }
    finally:
        # Always guarantee unified-memory release on exit of selective re-extraction
        final_report = release_accelerator_memory(f"selective_reextract_{operation}")
        if final_report.released_any:
            memory_released = True
            if on_memory is not None:
                on_memory(final_report)

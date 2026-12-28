"""Entry point for the Multi Lock-on System local Python worker."""

from __future__ import annotations

import importlib.util
import json
import logging
import os
import signal
import sys
import threading
import time
from typing import Any, TextIO

from multi_lock_on_system_worker import __version__
from multi_lock_on_system_worker.diagnostics import capture, request_context
from multi_lock_on_system_worker.gemini import canonical_model
from multi_lock_on_system_worker.ai_draft import AIDraftError, run_generate_ai_draft
from multi_lock_on_system_worker.chapter_generator import ChapterGenerationError, run_generate_chapters
from multi_lock_on_system_worker.conflict_judge import run_judge_conflicts
from multi_lock_on_system_worker.glossary_extractor import GlossaryExtractError, run_extract_glossary
from multi_lock_on_system_worker.karaoke import KaraokeError, run_align_karaoke, run_align_karaoke_syllables
from multi_lock_on_system_worker.vocal_isolation import VocalIsolationError, run_vocal_isolation_shootout
from multi_lock_on_system_worker.ass_hygiene import MasteringError, run_hygiene_ass
from multi_lock_on_system_worker.font_mastering import run_collect_fonts
from multi_lock_on_system_worker.frame_timing import run_snap_frame_timing
from multi_lock_on_system_worker.dvd_bitmap import (
    DVDBitmapError,
    decode_bitmap_subtitles,
    inspect_dvd_source,
)
from multi_lock_on_system_worker.pgs_bitmap import (
    PGSBitmapError,
    decode_pgs_subtitles,
)
from multi_lock_on_system_worker.line_polish import LinePolishError, run_polish_line
from multi_lock_on_system_worker.safety import MAX_BODY, redact
from multi_lock_on_system_worker.memory import MemoryReleaseReport, configure_mlx_memory_policy, release_accelerator_memory
from multi_lock_on_system_worker.protocol import ProtocolError, emit_event, parse_request_line
from multi_lock_on_system_worker.rate_limit import RateLimitEvent
from multi_lock_on_system_worker.stage15_stt import Stage15ProviderError, run_stage15_stt
from multi_lock_on_system_worker.stage2_ocr import Stage2ProviderError, run_stage2_ocr
from multi_lock_on_system_worker.raw_sign_ocr import RawSignOCRError, run_raw_sign_ocr
from multi_lock_on_system_worker.stage25_enrich import Stage25ProviderError, run_stage25_enrich
from multi_lock_on_system_worker.stage35_qa import Stage35ProviderError, run_stage35_qa
from multi_lock_on_system_worker.subtitle_translator import (
    SubtitleTranslateError,
    run_translate_subtitles,
)
from multi_lock_on_system_worker.selective_reextract import (
    SelectiveReextractError,
    run_selective_reextract,
)

_CANCEL_EVENT = threading.Event()


def health_payload() -> dict[str, object]:
    return {
        "ok": True,
        "package": "multi_lock_on_system_worker",
        "version": __version__,
    }


def detect_available_extras() -> list[str]:
    """Inspects installed optional worker extras without importing heavy ML runtimes."""
    checks = {
        "audio": "mlx_whisper",
        "mlx-vlm": "mlx_vlm",
        "mlx-lm": "mlx_lm",
        "paddle": "rapidocr_onnxruntime",
        "romanize": "cutlet",
        "mastering": "font_collector",
        "google-genai": "google.genai",
        "openai": "openai",
        "pillow": "PIL",
    }
    available: list[str] = []
    for label, module_name in sorted(checks.items()):
        try:
            if importlib.util.find_spec(module_name) is not None:
                available.append(label)
        except (ImportError, ValueError):
            continue
    return available


def _sleep_cancelable(seconds: float) -> bool:
    """Sleeps up to `seconds` in small increments, returning True if cancelled."""
    deadline = time.monotonic() + max(0.0, seconds)
    while time.monotonic() < deadline:
        if _CANCEL_EVENT.is_set():
            return True
        remaining = deadline - time.monotonic()
        time.sleep(min(0.05, max(0.0, remaining)))
    return _CANCEL_EVENT.is_set()


def handle_request(request: dict[str, Any], *, out_stream: TextIO | None = None) -> dict[str, Any]:
    stage = request["command"]
    payload = next((v for k, v in request.items() if k != "memoryPolicy" and isinstance(v, dict)), {})
    model = payload.get("model") or payload.get("translatorModel") or ""
    if not model and stage in {"stage2_ocr", "stage25_enrich", "stage35_qa", "polish_line",
                                "judge_conflicts", "generate_ai_draft", "extract_glossary",
                                "generate_chapters", "raw_sign_ocr", "translate_subtitles"}:
        model = "gemini-helium"
    token = request_context.set((stage, canonical_model(str(model))))
    try:
        return _dispatch(request, out_stream=out_stream)
    except Exception as exc:
        capture(exc)
        raise
    finally:
        request_context.reset(token)


def _dispatch(
    request: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    """Dispatches one validated NDJSON WorkerRequest and returns the terminal event payload."""
    request_id: str = request["requestID"]
    command: str = request["command"]
    memory = request.get("memoryPolicy") or {}
    configure_mlx_memory_policy(
        experimental_ram=memory.get("experimentalRAM") is True, tight_budget=memory.get("tightBudget") is True
    )

    if command in {"stage15_stt", "stage2_ocr", "stage25_enrich", "stage35_qa"}:
        emit_event(request_id=request_id, command=command, kind="progress", phase="loading",
                   message="Loading stage inputs…", stream=out_stream)
    if command == "test_engine":
        return _handle_test_engine(request_id, request.get("testEngine") or {}, out_stream=out_stream)
    if command == "stage1":
        return _handle_stage1(request_id, request.get("stage1") or {}, out_stream=out_stream)
    if command == "stage15_stt":
        return _handle_stage15_stt(request_id, request.get("stage15STT") or {}, out_stream=out_stream)
    if command == "stage2_ocr":
        return _handle_stage2_ocr(request_id, request.get("stage2OCR") or {}, out_stream=out_stream)
    if command == "stage25_enrich":
        return _handle_stage25_enrich(request_id, request.get("stage25Enrich") or {}, out_stream=out_stream)
    if command == "stage35_qa":
        return _handle_stage35_qa(request_id, request.get("stage35QA") or {}, out_stream=out_stream)
    if command == "inspect_dvd":
        return _handle_inspect_dvd(request_id, request.get("inspectDVD") or {}, out_stream=out_stream)
    if command == "decode_bitmap_subtitles":
        return _handle_decode_bitmap_subtitles(
            request_id,
            request.get("decodeBitmapSubtitles") or {},
            out_stream=out_stream,
        )
    if command == "judge_conflicts":
        return _handle_judge_conflicts(request_id, request["judgeConflicts"], out_stream)
    if command == "polish_line":
        return _handle_polish_line(
            request_id,
            request.get("polishLine") or {},
            out_stream=out_stream,
        )
    if command == "generate_ai_draft":
        return _handle_generate_ai_draft(
            request_id,
            request.get("generateAIDraft") or {},
            out_stream=out_stream,
        )
    if command == "extract_glossary":
        return _handle_extract_glossary(
            request_id,
            request.get("extractGlossary") or {},
            out_stream=out_stream,
        )
    if command == "generate_chapters":
        return _handle_generate_chapters(
            request_id,
            request.get("generateChapters") or {},
            out_stream=out_stream,
        )
    if command == "align_karaoke":
        return _handle_align_karaoke(request_id, request["alignKaraoke"], out_stream=out_stream)
    if command == "align_karaoke_syllables":
        return _handle_align_karaoke_syllables(request_id, request["alignKaraokeSyllables"], out_stream=out_stream)
    if command == "vocal_isolation_shootout":
        return _handle_vocal_isolation_shootout(request_id, request["vocalIsolationShootout"], out_stream=out_stream)
    if command == "raw_sign_ocr":
        return _handle_raw_sign_ocr(request_id, request.get("rawSignOCR") or {}, out_stream=out_stream)
    if command == "translate_subtitles":
        return _handle_translate_subtitles(
            request_id,
            request.get("translateSubtitles") or {},
            out_stream=out_stream,
        )
    if command == "selective_reextract":
        return _handle_selective_reextract(
            request_id,
            request.get("selectiveReextract") or {},
            out_stream=out_stream,
        )
    if command in _MASTERING_COMMANDS:
        return _handle_mastering(request_id, command, request, out_stream=out_stream)

    return emit_event(
        request_id=request_id,
        command=command,
        kind="error",
        error_code="unknown_command",
        message=f"Unsupported worker command: {command}",
        stream=out_stream,
    )


def _handle_test_engine(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    start = time.monotonic()
    stage = str(payload.get("stage", "stage2VisionOCR"))
    engine = str(payload.get("engine", "geminiAPI"))
    model = canonical_model(str(payload.get("model", "")))
    api_key_present = bool(payload.get("apiKeyPresent", False))
    simulate_delay = payload.get("simulateDelaySeconds")

    emit_event(
        request_id=request_id,
        command="test_engine",
        kind="progress",
        fraction=0.25,
        current=1,
        total=2,
        message=f"Checking {engine} in Python worker…",
        stream=out_stream,
    )

    if isinstance(simulate_delay, (int, float)) and simulate_delay > 0:
        if _sleep_cancelable(float(simulate_delay)):
            return emit_event(
                request_id=request_id,
                command="test_engine",
                kind="error",
                error_code="cancelled",
                message="Worker test_engine cancelled.",
                stream=out_stream,
            )

    extras = detect_available_extras()
    ready = True
    detail = f"Python worker {__version__} ready for {engine} ({model or 'default'})."

    if engine in {"geminiAPI", "openAICustomVision", "cloudSTT", "cloudLLM", "deepl", "openAICustom"} and not api_key_present:
        ready = False
        detail = f"API key required for {engine}."
    elif engine == "mlxWhisper" and "audio" not in extras:
        ready = False
        detail = "Install the Audio STT (mlx-whisper + mlx-audio) extra in Settings > Dependencies."
    elif engine == "mlxVLM" and "mlx-vlm" not in extras:
        ready = False
        detail = "Install the Local Vision LLM (mlx-vlm) extra in Settings > Dependencies."
    elif engine == "localLLM" and "mlx-lm" not in extras and not payload.get("baseURL"):
        ready = False
        detail = "Install the Local Text LLM (mlx-lm) extra in Settings > Dependencies."
    elif engine == "paddleOCR" and "paddle" not in extras:
        ready = False
        detail = "Install the Local PaddleOCR (RapidOCR) extra in Settings > Dependencies."

    latency_ms = max(1, int((time.monotonic() - start) * 1000))
    emit_event(
        request_id=request_id,
        command="test_engine",
        kind="progress",
        fraction=1.0,
        current=2,
        total=2,
        message="Engine check complete.",
        stream=out_stream,
    )
    return emit_event(
        request_id=request_id,
        command="test_engine",
        kind="result",
        message=detail,
        test_engine_result={
            "ok": True,
            "stage": stage,
            "engine": engine,
            "model": model,
            "ready": ready,
            "latencyMs": latency_ms,
            "detail": redact(detail),
            "workerVersion": __version__,
            "availableExtras": extras,
        },
        stream=out_stream,
    )


def _handle_stage1(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    engine = str(payload.get("engine", "paddleOCR"))
    emit_event(
        request_id=request_id,
        command="stage1",
        kind="progress",
        fraction=0.5,
        current=1,
        total=2,
        message=f"Preparing Stage 1 ({engine})…",
        stream=out_stream,
    )
    return emit_event(
        request_id=request_id,
        command="stage1",
        kind="result",
        message=f"Stage 1 schema validated for {engine}.",
        generic_result={
            "command": "stage1",
            "status": "ok",
            "itemCount": 0,
            "outputPath": str(payload.get("outputDir", "")),
            "detail": f"Stage 1 worker handler ready ({engine}).",
            "memoryReleased": False,
        },
        stream=out_stream,
    )


def _handle_stage15_stt(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def _on_progress(fraction: float, current: int, total: int, message: str) -> None:
        emit_event(
            request_id=request_id,
            command="stage15_stt",
            kind="progress",
            fraction=fraction,
            current=current,
            total=total,
            message=message,
            stream=out_stream,
        )

    def _on_memory(report: MemoryReleaseReport) -> None:
        emit_event(
            request_id=request_id,
            command="stage15_stt",
            kind="memory",
            memory_action=", ".join(report.actions),
            message=f"Released unified memory after {report.stage_label}",
            stream=out_stream,
        )

    def _on_rate_limited(event: RateLimitEvent) -> None:
        emit_event(
            request_id=request_id,
            command="stage15_stt",
            kind="rate_limited",
            retry_after_seconds=event.retry_after_seconds,
            completed_batches=event.completed_batches,
            total_batches=event.total_batches,
            quota_scope=event.quota_scope,
            message=event.message,
            stream=out_stream,
        )

    try:
        result = run_stage15_stt(
            payload, cancelled=_CANCEL_EVENT.is_set,
            on_progress=_on_progress,
            on_memory=_on_memory,
            on_rate_limited=_on_rate_limited,
        )
    except Stage15ProviderError as exc:
        return emit_event(
            request_id=request_id,
            command="stage15_stt",
            kind="error",
            error_code="stage15_provider_error",
            message=redact(exc),
            stream=out_stream,
        )

    return emit_event(
        request_id=request_id,
        command="stage15_stt",
        kind="result",
        message=(
            f"Paused (Rate Limited): {result.get('completedBatches', 0)}/{result.get('totalBatches', 0)} audio chunks checkpointed."
            if result.get("pausedRateLimited")
            else f"Stage 1.5 Audio STT complete ({len(result['segments'])} segments)."
        ),
        stage15_result=result,
        stream=out_stream,
    )


def _handle_stage2_ocr(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def _on_progress(fraction: float, current: int, total: int, message: str) -> None:
        emit_event(
            request_id=request_id,
            command="stage2_ocr",
            kind="progress",
            fraction=fraction,
            current=current,
            total=total,
            message=message,
            stream=out_stream,
        )

    def _on_memory(report: MemoryReleaseReport) -> None:
        emit_event(
            request_id=request_id,
            command="stage2_ocr",
            kind="memory",
            memory_action=", ".join(report.actions),
            message=f"Released unified memory after {report.stage_label}",
            stream=out_stream,
        )

    def _on_rate_limited(event: RateLimitEvent) -> None:
        emit_event(
            request_id=request_id,
            command="stage2_ocr",
            kind="rate_limited",
            retry_after_seconds=event.retry_after_seconds,
            completed_batches=event.completed_batches,
            total_batches=event.total_batches,
            quota_scope=event.quota_scope,
            message=event.message,
            stream=out_stream,
        )

    try:
        result = run_stage2_ocr(
            payload,
            on_completion=lambda sample: emit_event(
                request_id=request_id, command="stage2_ocr", kind="progress", stream=out_stream,
                fraction=0.95 * sample["completed"] / max(1, sample["total"]),
                current=sample["completed"], total=sample["total"], cue_completion=sample,
                message=f'OCR saved {sample["completed"]} / {sample["total"]} cues',
            ),
            on_progress=_on_progress,
            on_memory=_on_memory,
            on_rate_limited=_on_rate_limited,
        )
    except Stage2ProviderError as exc:
        return emit_event(
            request_id=request_id,
            command="stage2_ocr",
            kind="error",
            error_code="stage2_provider_error",
            message=redact(exc),
            stream=out_stream,
        )

    return emit_event(
        request_id=request_id,
        command="stage2_ocr",
        kind="result",
        message=(
            f"Paused (Rate Limited): {result.get('completedBatches', 0)}/{result.get('totalBatches', 0)} sheets checkpointed."
            if result.get("pausedRateLimited")
            else f"Stage 2 Vision OCR complete ({len(result['cues'])} cues)."
        ),
        stage2_result=result,
        stream=out_stream,
    )


def _handle_stage25_enrich(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def _on_progress(fraction: float, current: int, total: int, message: str) -> None:
        emit_event(
            request_id=request_id,
            command="stage25_enrich",
            kind="progress",
            fraction=fraction,
            current=current,
            total=total,
            message=message,
            stream=out_stream,
        )

    def _on_memory(report: MemoryReleaseReport) -> None:
        emit_event(
            request_id=request_id,
            command="stage25_enrich",
            kind="memory",
            memory_action=", ".join(report.actions),
            message=f"Released unified memory after {report.stage_label}",
            stream=out_stream,
        )

    def _on_rate_limited(event: RateLimitEvent) -> None:
        emit_event(
            request_id=request_id,
            command="stage25_enrich",
            kind="rate_limited",
            retry_after_seconds=event.retry_after_seconds,
            completed_batches=event.completed_batches,
            total_batches=event.total_batches,
            quota_scope=event.quota_scope,
            message=event.message,
            stream=out_stream,
        )

    try:
        result = run_stage25_enrich(
            payload,
            on_completion=lambda sample: emit_event(
                request_id=request_id, command="stage25_enrich", kind="progress", stream=out_stream,
                current=sample["completed"], total=sample["total"], cue_completion=sample,
                message=f'Enrichment saved {sample["completed"]} / {sample["total"]} lines',
            ),
            on_progress=_on_progress,
            on_memory=_on_memory,
            on_rate_limited=_on_rate_limited,
        )
    except Stage25ProviderError as exc:
        return emit_event(
            request_id=request_id,
            command="stage25_enrich",
            kind="error",
            error_code="stage25_provider_error",
            message=redact(exc),
            stream=out_stream,
        )

    count = len(result.get("missingLines", []))
    missing = f", {count} line{'' if count == 1 else 's'} without an answer" if count else ""
    return emit_event(
        request_id=request_id,
        command="stage25_enrich",
        kind="result",
        message=(
            f"Paused (Rate Limited): {result.get('completedBatches', 0)}/{result.get('totalBatches', 0)} enrichment batches checkpointed."
            if result.get("pausedRateLimited")
            else f"Stage 2.5 STT Enrichment complete ({len(result['segments'])} segments{missing})."
        ),
        stage25_result=result,
        stream=out_stream,
    )


def _handle_stage35_qa(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def _on_progress(fraction: float, current: int, total: int, message: str) -> None:
        emit_event(
            request_id=request_id,
            command="stage35_qa",
            kind="progress",
            fraction=fraction,
            current=current,
            total=total,
            message=message,
            stream=out_stream,
        )

    def _on_memory(report: MemoryReleaseReport) -> None:
        emit_event(
            request_id=request_id,
            command="stage35_qa",
            kind="memory",
            memory_action=", ".join(report.actions),
            message=f"Released unified memory after {report.stage_label}",
            stream=out_stream,
        )

    def _on_rate_limited(event: RateLimitEvent) -> None:
        emit_event(
            request_id=request_id,
            command="stage35_qa",
            kind="rate_limited",
            retry_after_seconds=event.retry_after_seconds,
            completed_batches=event.completed_batches,
            total_batches=event.total_batches,
            quota_scope=event.quota_scope,
            message=event.message,
            stream=out_stream,
        )

    try:
        result = run_stage35_qa(
            payload,
            on_completion=lambda sample: emit_event(
                request_id=request_id, command="stage35_qa", kind="progress", stream=out_stream,
                current=sample["completed"], total=sample["total"], cue_completion=sample,
                message=f'QA saved {sample["completed"]} / {sample["total"]} lines',
            ),
            on_progress=_on_progress,
            on_memory=_on_memory,
            on_rate_limited=_on_rate_limited,
        )
    except Stage35ProviderError as exc:
        return emit_event(
            request_id=request_id,
            command="stage35_qa",
            kind="error",
            error_code="stage35_provider_error",
            message=redact(exc),
            stream=out_stream,
        )

    return emit_event(
        request_id=request_id,
        command="stage35_qa",
        kind="result",
        message=(
            f"Paused (Rate Limited): {result.get('completedBatches', 0)}/{result.get('totalBatches', 0)} QA batches checkpointed."
            if result.get("pausedRateLimited")
            else f"Stage 3.5 Translation QA complete ({len(result['suggestions'])} advisory suggestions)."
        ),
        stage35_result=result,
        stream=out_stream,
    )


def _handle_inspect_dvd(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    try:
        result = inspect_dvd_source(payload)
    except DVDBitmapError as exc:
        return emit_event(
            request_id=request_id,
            command="inspect_dvd",
            kind="error",
            error_code="dvd_inspect_error",
            message=redact(exc),
            stream=out_stream,
        )
    return emit_event(
        request_id=request_id,
        command="inspect_dvd",
        kind="result",
        message=f"Inspected DVD subtitle source ({len(result.get('titles') or [])} titles).",
        dvd_inspect_result=result,
        stream=out_stream,
    )


def _handle_decode_bitmap_subtitles(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def _on_progress(fraction: float, current: int, total: int, message: str) -> None:
        emit_event(
            request_id=request_id,
            command="decode_bitmap_subtitles",
            kind="progress",
            fraction=fraction,
            current=current,
            total=total,
            message=message,
            stream=out_stream,
        )

    try:
        source_kind = str(payload.get("sourceKind") or "")
        source_path = str(payload.get("sourcePath") or "")
        if source_kind == "pgs_sup" or source_path.lower().endswith(".sup"):
            result = decode_pgs_subtitles(payload, on_progress=_on_progress)
        else:
            result = decode_bitmap_subtitles(payload, on_progress=_on_progress)
    except (DVDBitmapError, PGSBitmapError) as exc:
        return emit_event(
            request_id=request_id,
            command="decode_bitmap_subtitles",
            kind="error",
            error_code="bitmap_decode_error",
            message=redact(exc),
            stream=out_stream,
        )
    return emit_event(
        request_id=request_id,
        command="decode_bitmap_subtitles",
        kind="result",
        message=f"Decoded {len(result.get('cues') or [])} bitmap subtitle cues.",
        bitmap_decode_result=result,
        stream=out_stream,
    )


def _handle_judge_conflicts(request_id: str, payload: dict[str, Any], stream: TextIO | None) -> dict[str, Any]:
    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(request_id=request_id, command="judge_conflicts", kind=kind, stream=stream, **kwargs)

    try:
        result = run_judge_conflicts(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message),
            on_memory=lambda report: emit("memory", memory_action=", ".join(report.actions)),
            on_rate_limited=lambda event: emit(
                "rate_limited", retry_after_seconds=event.retry_after_seconds,
                completed_batches=event.completed_batches, total_batches=event.total_batches,
                quota_scope=event.quota_scope, message=event.message),
        )
    except Exception as exc:
        return emit("error", error_code="judge_conflicts_error", message=redact(exc))
    return emit("result", judge_conflicts_result=result)


def _handle_polish_line(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def _on_progress(fraction: float, current: int, total: int, message: str) -> None:
        emit_event(
            request_id=request_id,
            command="polish_line",
            kind="progress",
            fraction=fraction,
            current=current,
            total=total,
            message=message,
            stream=out_stream,
        )

    def _on_memory(report: MemoryReleaseReport) -> None:
        emit_event(
            request_id=request_id,
            command="polish_line",
            kind="memory",
            memory_action=", ".join(report.actions),
            message=f"Released unified memory after {report.stage_label}",
            stream=out_stream,
        )

    def _on_rate_limited(event: RateLimitEvent) -> None:
        emit_event(
            request_id=request_id,
            command="polish_line",
            kind="rate_limited",
            retry_after_seconds=event.retry_after_seconds,
            completed_batches=event.completed_batches,
            total_batches=event.total_batches,
            quota_scope=event.quota_scope,
            message=event.message,
            stream=out_stream,
        )

    try:
        result = run_polish_line(
            payload,
            on_progress=_on_progress,
            on_memory=_on_memory,
            on_rate_limited=_on_rate_limited,
        )
    except LinePolishError as exc:
        return emit_event(
            request_id=request_id,
            command="polish_line",
            kind="error",
            error_code="polish_line_error",
            message=redact(exc),
            stream=out_stream,
        )

    return emit_event(
        request_id=request_id,
        command="polish_line",
        kind="result",
        message=f"Generated {len(result.get('suggestions') or [])} English polish suggestions.",
        polish_line_result=result,
        stream=out_stream,
    )


def _handle_generate_ai_draft(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(request_id=request_id, command="generate_ai_draft", kind=kind, stream=out_stream, **kwargs)

    try:
        result = run_generate_ai_draft(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message
            ),
            on_memory=lambda report: emit(
                "memory",
                memory_action=", ".join(report.actions),
                message=f"Released unified memory after {report.stage_label}",
            ),
            on_rate_limited=lambda event: emit(
                "rate_limited",
                retry_after_seconds=event.retry_after_seconds,
                completed_batches=event.completed_batches,
                total_batches=event.total_batches,
                quota_scope=event.quota_scope,
                message=event.message,
            ),
        )
    except AIDraftError as exc:
        return emit("error", error_code="generate_ai_draft_error", message=redact(exc))

    return emit(
        "result",
        message=f"Generated {len(result.get('cues') or [])} AI draft cues.",
        ai_draft_result=result,
    )


def _handle_extract_glossary(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(request_id=request_id, command="extract_glossary", kind=kind, stream=out_stream, **kwargs)

    try:
        result = run_extract_glossary(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message
            ),
            on_memory=lambda report: emit(
                "memory",
                memory_action=", ".join(report.actions),
                message=f"Released unified memory after {report.stage_label}",
            ),
            on_rate_limited=lambda event: emit(
                "rate_limited",
                retry_after_seconds=event.retry_after_seconds,
                completed_batches=event.completed_batches,
                total_batches=event.total_batches,
                quota_scope=event.quota_scope,
                message=event.message,
            ),
        )
    except GlossaryExtractError as exc:
        return emit("error", error_code="extract_glossary_error", message=redact(exc))

    return emit(
        "result",
        message=f"Extracted {len(result.get('candidates') or [])} Show Glossary candidates.",
        glossary_extract_result=result,
    )


def _handle_generate_chapters(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(request_id=request_id, command="generate_chapters", kind=kind, stream=out_stream, **kwargs)

    try:
        result = run_generate_chapters(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message
            ),
            on_memory=lambda report: emit(
                "memory",
                memory_action=", ".join(report.actions),
                message=f"Released unified memory after {report.stage_label}",
            ),
            on_rate_limited=lambda event: emit(
                "rate_limited",
                retry_after_seconds=event.retry_after_seconds,
                completed_batches=event.completed_batches,
                total_batches=event.total_batches,
                quota_scope=event.quota_scope,
                message=event.message,
            ),
        )
    except ChapterGenerationError as exc:
        return emit("error", error_code="generate_chapters_error", message=redact(exc))

    return emit(
        "result",
        message=f"Prepared {len(result.get('chapters') or [])} spoiler-free chapters.",
        chapters_result=result,
    )


def _handle_align_karaoke(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    """S-057 zero-AI karaoke alignment: no provider credentials, no network, no accelerator memory."""

    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(request_id=request_id, command="align_karaoke", kind=kind, stream=out_stream, **kwargs)

    try:
        result = run_align_karaoke(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message
            ),
        )
    except KaraokeError as exc:
        return emit("error", error_code="align_karaoke_error", message=redact(exc))

    return emit(
        "result",
        message=f"Aligned {len(result.get('lines') or [])} karaoke lines.",
        karaoke_result=result,
    )


def _handle_align_karaoke_syllables(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    """v1.3.0 local MLX karaoke syllable forced alignment with optional vocal separation & de-reverb."""

    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(
            request_id=request_id,
            command="align_karaoke_syllables",
            kind=kind,
            stream=out_stream,
            **kwargs,
        )

    try:
        result = run_align_karaoke_syllables(
            payload,
            on_line=lambda line, done, total: emit(
                "progress", fraction=done / total, current=done, total=total,
                message=f"Line {done} of {total}", karaoke_syllables_result=line,
            ),
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message
            ),
            on_memory=lambda report: emit(
                "memory",
                memory_action=", ".join(report.actions),
                message=f"Released unified memory after {report.stage_label}",
            ),
        )
    except KaraokeError as exc:
        return emit("error", error_code="align_karaoke_syllables_error", message=redact(exc))

    return emit(
        "result",
        message=(f"Finished {len(payload['lines'])} karaoke lines." if payload.get("lines")
                 else f"Aligned {len(result.get('syllables') or [])} karaoke syllables."),
        karaoke_syllables_result=result,
    )


def _handle_vocal_isolation_shootout(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    """v1.3.0 30-second sequential vocal separation shootout with single-model residency telemetry."""

    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(
            request_id=request_id,
            command="vocal_isolation_shootout",
            kind=kind,
            stream=out_stream,
            **kwargs,
        )

    try:
        result = run_vocal_isolation_shootout(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message
            ),
            on_memory=lambda report: emit(
                "memory",
                memory_action=", ".join(report.actions),
                message=f"Released unified memory after {report.stage_label}",
            ),
        )
    except VocalIsolationError as exc:
        return emit("error", error_code="vocal_isolation_shootout_error", message=redact(exc))

    return emit(
        "result",
        message=f"Vocal isolation shootout complete ({len(result.get('entries') or [])} models).",
        vocal_shootout_result=result,
    )


def _handle_raw_sign_ocr(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    """12-20b-2 opt-in Raw Japanese Sign OCR & Translation handler."""

    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(request_id=request_id, command="raw_sign_ocr", kind=kind, stream=out_stream, **kwargs)

    try:
        result = run_raw_sign_ocr(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message
            ),
            on_memory=lambda report: emit(
                "memory",
                memory_action=", ".join(report.actions),
                message=f"Released unified memory after {report.stage_label}",
            ),
        )
    except RawSignOCRError as exc:
        return emit("error", error_code=exc.code, message=redact(exc))

    return emit(
        "result",
        message=f"Processed {len(result.get('signs') or [])} raw Japanese sign crops.",
        raw_sign_ocr_result=result,
    )


def _handle_translate_subtitles(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(
            request_id=request_id,
            command="translate_subtitles",
            kind=kind,
            stream=out_stream,
            **kwargs,
        )

    try:
        result = run_translate_subtitles(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message,
                phase="loading" if current == 0 and payload.get("engine") == "localLLM" else None,
            ),
            on_memory=lambda report: emit(
                "memory",
                memory_action=", ".join(report.actions),
                message=f"Released unified memory after {report.stage_label}",
            ),
            on_rate_limited=lambda event: emit(
                "rate_limited",
                retry_after_seconds=event.retry_after_seconds,
                completed_batches=event.completed_batches,
                total_batches=event.total_batches,
                quota_scope=event.quota_scope,
                message=event.message,
            ),
        )
    except SubtitleTranslateError as exc:
        return emit("error", error_code="translate_subtitles_error", message=redact(exc))

    return emit(
        "result",
        message=f"Translated {len(result.get('cues') or [])} subtitle cues.",
        translate_subtitles_result=result,
    )


def _handle_selective_reextract(
    request_id: str,
    payload: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    def emit(kind: str, **kwargs: Any) -> dict[str, Any]:
        return emit_event(
            request_id=request_id,
            command="selective_reextract",
            kind=kind,
            stream=out_stream,
            **kwargs,
        )

    try:
        result = run_selective_reextract(
            payload,
            on_progress=lambda fraction, current, total, message: emit(
                "progress", fraction=fraction, current=current, total=total, message=message
            ),
            on_memory=lambda report: emit(
                "memory",
                memory_action=", ".join(report.actions),
                message=f"Released unified memory after {report.stage_label}",
            ),
            on_rate_limited=lambda event: emit(
                "rate_limited",
                retry_after_seconds=event.retry_after_seconds,
                completed_batches=event.completed_batches,
                total_batches=event.total_batches,
                quota_scope=event.quota_scope,
                message=event.message,
            ),
        )
    except SelectiveReextractError as exc:
        return emit("error", error_code=exc.code, message=redact(exc))

    op = str(result.get("operation") or "selective_reextract")
    return emit(
        "result",
        message=f"Selective re-extraction ({op}) complete.",
        selective_reextract_result=result,
    )


# 12-4 zero-AI mastering commands: (request payload key, runner, result event key).
_MASTERING_COMMANDS: dict[str, tuple[str, Any, str]] = {
    "collect_fonts": ("collectFonts", run_collect_fonts, "fontCollectionResult"),
    "snap_frame_timing": ("snapFrameTiming", run_snap_frame_timing, "frameTimingResult"),
    "hygiene_ass": ("hygieneASS", run_hygiene_ass, "assHygieneResult"),
}


def _handle_mastering(
    request_id: str,
    command: str,
    request: dict[str, Any],
    *,
    out_stream: TextIO | None = None,
) -> dict[str, Any]:
    """Local-only mastering helpers: no provider credentials, no network, structured `errorCode` on failure."""
    payload_key, runner, result_key = _MASTERING_COMMANDS[command]
    try:
        result = runner(request.get(payload_key) or {})
    except MasteringError as exc:
        return emit_event(request_id=request_id, command=command, kind="error", error_code=exc.code,
                          message=redact(exc), stream=out_stream)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        return emit_event(request_id=request_id, command=command, kind="error", error_code=f"{command}_error",
                          message=redact(exc), stream=out_stream)
    return emit_event(request_id=request_id, command=command, kind="result", stream=out_stream,
                      result_key=result_key, result=result)


def run_stdio_loop(
    in_stream: TextIO | None = None,
    out_stream: TextIO | None = None,
) -> int:
    """Reads NDJSON requests line by line from stdin and writes NDJSON events to stdout."""
    reader = sys.stdin.buffer if in_stream is None else in_stream
    writer = sys.stdout if out_stream is None else out_stream

    while True:
        if _CANCEL_EVENT.is_set():
            return 143
        raw_line = reader.readline(MAX_BODY + 1)
        if not raw_line:
            break
        try:
            if len(raw_line) > MAX_BODY:
                while raw_line and not raw_line.endswith(b"\n" if isinstance(raw_line, bytes) else "\n"):
                    if _CANCEL_EVENT.is_set():
                        return 143
                    raw_line = reader.readline(64 * 1024)
                raise ProtocolError("request_too_large", "NDJSON record exceeds 8 MiB.")
            if isinstance(raw_line, bytes):
                try:
                    raw_line = raw_line.decode("utf-8")
                except UnicodeError as exc:
                    raise ProtocolError("invalid_json", "Invalid UTF-8.") from exc
            request = parse_request_line(raw_line)
        except ProtocolError as exc:
            emit_event(
                request_id="unknown",
                command="test_engine",
                kind="error",
                error_code=exc.code,
                message=exc.message,
                stream=writer,
            )
            continue

        try:
            handle_request(request, out_stream=writer)
        except Exception as exc:  # pragma: no cover - safety net for unexpected worker crashes
            try:
                release_accelerator_memory("internal_error")
            except Exception as cleanup:
                capture(cleanup, "cleanup_error")
            emit_event(
                request_id=str(request.get("requestID", "unknown")),
                command=str(request.get("command", "test_engine")),
                kind="error",
                error_code="internal_error",
                message=redact(exc),
                stream=writer,
            )
    return 0


def _watch_parent(parent: int) -> None:
    # uv can be the immediate parent. Also watch the app in case uv outlives it.
    app_pid = int(os.environ.get("MLOS_PARENT_PID", "0"))
    while True:
        if parent <= 1 or os.getppid() != parent:
            os._exit(143)
        if app_pid > 1:
            try:
                os.kill(app_pid, 0)
            except ProcessLookupError:
                os._exit(143)
        time.sleep(1)


def _install_signal_handlers() -> None:
    def _on_signal(signum: int, _frame: object) -> None:
        _CANCEL_EVENT.set()
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, _on_signal)
    signal.signal(signal.SIGINT, _on_signal)


def cli(argv: list[str] | None = None) -> int:
    _CANCEL_EVENT.clear()
    args = sys.argv[1:] if argv is None else argv
    if "--health" in args:
        print(json.dumps(health_payload()))
        return 0
    if "--stdio" in args:
        _install_signal_handlers()
        logging.getLogger("httpx").setLevel(logging.WARNING)
        logging.getLogger("httpx2").setLevel(logging.WARNING)
        threading.Thread(target=_watch_parent, args=(os.getppid(),), daemon=True).start()
        return run_stdio_loop()
    print(json.dumps({"ok": True, "ready": True, "version": __version__}))
    return 0


if __name__ == "__main__":
    raise SystemExit(cli())

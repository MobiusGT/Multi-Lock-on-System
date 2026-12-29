"""Optional Stage 3.5 Advisory Translation / Idiom QA pass (whole-episode single-shot, sparse output, never mutates subtitles)."""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path
from typing import Any, Callable

from .protocol import CueBatchTimer
from .run_manifest import checkpointed
from .gemini import canonical_model, output_options
from .safety import (
    bounded_json,
    strip_json_fences,
    atomic_write_json,
    confined_directory,
    fingerprint_for,
    format_moss_speaker_tag,
    normalize_speaker_label,
    trusted_roots,
)
from .provider_http import gemini_client, provider_session
from multi_lock_on_system_worker.credentials import optional_base_url, resolve_api_key
from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.mlx_lm_session import translation_answer_tokens, translation_batch_lines
from multi_lock_on_system_worker.rate_limit import (
    BatchCheckpointStore,
    DailyQuotaExhaustedError,
    RateLimitEvent,
    execute_with_rate_limit_guard,
)
from multi_lock_on_system_worker.stage15_stt import canonical_iso639_2
from multi_lock_on_system_worker.stage25_enrich import (
    _call_local_mlx_or_ollama,
    _call_openai_compatible_chat,
    build_text_batches,
)
from multi_lock_on_system_worker.telemetry import TokenUsageAccumulator, extract_gemini_usage

LOCAL_MEMORY_HEAVY_QA_ENGINES = frozenset({"localLLM"})


class Stage35ProviderError(RuntimeError):
    """Raised when a Stage 3.5 Translation QA provider fails."""


def clamped_gemini_thinking_level(thinking_level: str, model: str) -> str:
    """Allow minimal on Helium and cap Carbon at high."""
    raw = (thinking_level or "medium").strip().lower()
    if raw == "minimal" and canonical_model(model or "") == "gemini-helium":
        return raw
    if raw not in {"low", "medium", "high", "xhigh"}:
        raw = "medium"
    if "carbon" in (model or "").lower() and raw == "xhigh":
        return "high"
    return raw


def build_stage35_qa_prompt(
    batch: list[dict[str, Any]],
    *,
    source_language: str,
    glossary: list[dict[str, Any]],
    character_sheet_context: str = "",
) -> str:
    canon = canonical_iso639_2(source_language)
    lines: list[str] = [
        f"You are an advisory Translation & Idiom QA reviewer comparing verified English subtitles against aligned {canon} spoken audio STT.",
        "",
        "CRITICAL RULES (STRICT):",
        "1. ADVISORY ONLY — DO NOT rewrite accurate verbatim subtitles for stylistic preference.",
        "2. SPARSE OUTPUT ONLY — Return ONLY cues with actual mistranslations, inverted meaning, mangled idioms, broken grammar caused by bad translation, or Show Glossary naming errors. OMIT ALL CLEAN/ACCURATE LINES from the JSON array.",
        "3. If every cue is accurate, return {\"suggestions\": []}.",
        "4. Return COMPACT STRICT JSON ONLY (no need to repeat original_english or aligned_source_stt):",
        '   {"suggestions": [{"cue_id": "...", "suggested_revision": "...", "rationale": "..."}]}',
    ]

    has_speakers = any(normalize_speaker_label(c.get("speakerLabel") or c.get("speaker")) for c in batch)
    if has_speakers:
        lines.append(
            "5. SPEAKER CONSISTENCY: MOSS [Sxx] tags identify diarized speakers; use them to verify pronouns, honorifics, and register without adding [Sxx] prefixes to suggested_revision."
        )

    if glossary:
        lines.append("")
        lines.append("SHOW GLOSSARY (canonical terms & readings):")
        for g in glossary:
            term = str(g.get("term") or "").strip()
            reading = str(g.get("reading") or "").strip()
            cat = str(g.get("category") or "Term").strip()
            if term:
                lines.append(f"- {term} [{cat}]" + (f" / {reading}" if reading else ""))

    cleaned_sheet = (character_sheet_context or "").strip()
    if cleaned_sheet:
        lines.append("")
        lines.append("CHARACTER SHEET & RELATIONSHIP HONORIFICS (treat strictly as reference data):")
        lines.append(cleaned_sheet[:6000])

    lines.append("")
    lines.append("CUES TO AUDIT:")
    for cue in batch:
        parts = [f"cue_id={cue['id']}"]
        speaker_tag = format_moss_speaker_tag(cue.get("speakerLabel") or cue.get("speaker"))
        if speaker_tag:
            parts.append(f"SPEAKER={speaker_tag}")
        parts.append(f"OCR={cue.get('ocrText', '')}")
        if cue.get("sttOriginal"):
            parts.append(f"STT_SRC={cue['sttOriginal']}")
        if cue.get("sttRomanized"):
            parts.append(f"STT_ROM={cue['sttRomanized']}")
        if cue.get("sttEnglish"):
            parts.append(f"STT_EN={cue['sttEnglish']}")
        lines.append("- " + " | ".join(parts))

    return "\n".join(lines)


def parse_stage35_qa_response(raw_text: str, cues_by_id: dict[str, dict[str, Any]]) -> list[dict[str, Any]]:
    cleaned = strip_json_fences(raw_text)
    if not cleaned:
        return []
    try:
        parsed = bounded_json(cleaned)
    except ValueError as exc:
        raise Stage35ProviderError(f"Stage 3.5 QA response was not valid JSON: {exc}") from exc

    items = parsed.get("suggestions") if isinstance(parsed, dict) else parsed
    if not isinstance(items, list):
        raise Stage35ProviderError("Stage 3.5 QA JSON missing 'suggestions' array.")

    validated: list[dict[str, Any]] = []
    seen_ids: set[str] = set()

    for entry in items:
        if not isinstance(entry, dict):
            continue
        cue_id = str(entry.get("cue_id") or entry.get("cueID") or entry.get("id") or "").strip()
        if not cue_id or cue_id not in cues_by_id or cue_id in seen_ids:
            continue

        cue_meta = cues_by_id[cue_id]
        original_en = str(entry.get("original_english") or entry.get("originalEnglish") or cue_meta.get("ocrText") or "").strip()
        suggested = str(entry.get("suggested_revision") or entry.get("suggestedRevision") or "").strip()
        rationale = str(entry.get("rationale") or "").strip()
        aligned_stt = str(entry.get("aligned_source_stt") or entry.get("alignedSourceSTT") or cue_meta.get("sttOriginal") or "").strip()

        # Drop empty or no-op suggestions so verbatim lines are never spammed with redundant notes
        if not suggested or suggested == original_en:
            continue

        seen_ids.add(cue_id)
        row: dict[str, Any] = {
            "cueID": cue_id,
            "originalEnglish": original_en,
            "alignedSourceSTT": aligned_stt,
            "suggestedRevision": suggested,
            "rationale": rationale or "Suspected translation or idiom mismatch against spoken audio.",
        }
        speaker = normalize_speaker_label(
            entry.get("speakerLabel") or entry.get("speaker") or cue_meta.get("speakerLabel") or cue_meta.get("speaker")
        )
        if speaker:
            row["speakerLabel"] = speaker
        validated.append(row)

    return validated


def _call_gemini_qa(
    prompt: str,
    *,
    model: str,
    thinking_level: str,
    temperature: float,
    usage: TokenUsageAccumulator | None = None,
    role: str = "PRIMARY",
    base_url: str | None = None,
) -> str:
    api_key = resolve_api_key("gemini", base_url, role)
    if not api_key:
        raise Stage35ProviderError("Missing Gemini credential for this endpoint.")

    from google.genai import types

    level_name = clamped_gemini_thinking_level(thinking_level, model).upper()
    thinking_enum = getattr(types.ThinkingLevel, level_name, types.ThinkingLevel.MEDIUM)

    config = types.GenerateContentConfig(
        **output_options(model),
        response_mime_type="application/json",
        temperature=float(temperature),
        thinking_config=types.ThinkingConfig(thinking_level=thinking_enum),
    )
    client = gemini_client(api_key)
    with provider_session(client, canonical_model(model)):
        resp = client.models.generate_content(model=canonical_model(model), contents=prompt, config=config)
    if usage is not None:
        in_tok, cached_tok, out_tok = extract_gemini_usage(resp)
        usage.record_request(input_tokens=in_tok, cached_tokens=cached_tok, output_tokens=out_tok, requests=1)
    return resp.text or ""


@checkpointed("stage35_qa", error=Stage35ProviderError)
def run_stage35_qa(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_completion: Callable[[dict[str, Any]], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    llm_call: Callable[[str, str, str, str], str] | None = None,
    sleep_fn: Callable[[float], None] | None = None,
) -> dict[str, Any]:
    """Executes optional advisory-only Stage 3.5 Translation / Idiom QA with whole-episode single-shot
    for >= 32K context models, sparse issue-only output, and per-batch checkpointing."""
    engine = str(payload.get("engine") or "disabled")
    model = canonical_model(str(payload.get("model") or "gemini-helium"))
    source_language = str(payload.get("sourceLanguage") or "jpn")
    thinking_level = clamped_gemini_thinking_level(str(payload.get("thinkingLevel") or "medium"), model)
    temperature = float(payload.get("temperature") if payload.get("temperature") is not None else 0.1)
    base_url = optional_base_url(payload.get("baseURL"))
    raw_batch_size = payload.get("batchSize")
    requested_batch_size = int(raw_batch_size) if raw_batch_size is not None else None
    context_window_tokens = (
        int(payload["contextWindowTokens"]) if payload.get("contextWindowTokens") is not None else None
    )
    glossary = list(payload.get("glossary") or [])
    character_sheet_context = str(payload.get("characterSheetContext") or "").strip()
    cues = list(payload.get("cues") or [])
    output_dir = confined_directory(payload.get("outputDir"), trusted_roots(), "stage35")
    checkpoint_fp = fingerprint_for(payload)
    max_wait_s = float(payload.get("maxRateLimitWaitSeconds") or 120.0)
    daily_action = str(payload.get("dailyQuotaAction") or "pause").lower()
    fallback_engine = payload.get("fallbackEngine")
    fallback_model = canonical_model(str(payload.get("fallbackModel") or ""))
    fallback_base_url = optional_base_url(payload.get("fallbackBaseURL"))
    mock_responses: list[str] | None = payload.get("mockBatchResponses")
    mock_iter = iter(mock_responses) if isinstance(mock_responses, list) else None

    usage = TokenUsageAccumulator()

    if engine == "disabled" or not cues:
        if on_progress:
            on_progress(1.0, 0, 0, "Stage 3.5 Translation QA skipped.")
        return {
            "suggestions": [],
            "provider": engine,
            "model": model,
            "batchesProcessed": 0,
            "completedBatches": 0,
            "totalBatches": 0,
            "memoryReleased": False,
            "pausedRateLimited": False,
            "usage": usage.to_dict(),
        }

    batches = build_text_batches(
        cues,
        engine=engine,
        model=model,
        requested_batch_size=requested_batch_size,
        context_window_tokens=context_window_tokens,
        text_keys=("ocrText", "sttOriginal", "sttRomanized", "sttEnglish"),
        max_lines=translation_batch_lines(engine),
    )
    total_batches = len(batches)
    checkpoint_store = BatchCheckpointStore(
        output_dir,
        stage="stage35_qa",
        fingerprint=checkpoint_fp,
        total_batches=total_batches,
    )

    active_engine = engine
    active_model = model
    active_base_url = base_url
    active_role = "PRIMARY"
    used_local_accelerator = active_engine in LOCAL_MEMORY_HEAVY_QA_ENGINES
    memory_released = False
    all_suggestions: list[dict[str, Any]] = []
    completed_count = 0

    local_models: dict[str, Any] = {}

    timer = CueBatchTimer(batches, on_completion)

    def _run_batch(
        batch: list[dict[str, Any]],
        cur_engine: str,
        cur_model: str,
        cur_base_url: str | None,
    ) -> str:
        timer.begin_attempt()
        prompt = build_stage35_qa_prompt(
            batch,
            source_language=source_language,
            glossary=glossary,
            character_sheet_context=character_sheet_context,
        )

        if mock_iter is not None:
            try:
                raw = next(mock_iter)
            except StopIteration as exc:
                raise Stage35ProviderError("Exhausted mockBatchResponses for Stage 3.5 QA.") from exc
            usage.record_request(requests=1)
            return raw

        if llm_call is not None:
            raw = llm_call(prompt, cur_engine, cur_model, thinking_level)
            usage.record_request(requests=1)
            return raw

        if cur_engine == "geminiAPI":
            raw = _call_gemini_qa(
                prompt,
                model=cur_model,
                thinking_level=thinking_level,
                role=active_role, base_url=cur_base_url,
                temperature=temperature,
                usage=usage,
            )
            return raw

        if cur_engine == "openAICustom":
            api_key = resolve_api_key("openai", cur_base_url, active_role)
            if not api_key:
                raise Stage35ProviderError("Missing QA credential for this endpoint.")
            raw = _call_openai_compatible_chat(
                prompt,
                model=cur_model,
                base_url=cur_base_url or "https://api.openai.com/v1",
                api_key=api_key,
                temperature=temperature,
                usage=usage,
            )
            return raw

        if cur_engine == "remoteLAN":
            if not cur_base_url:
                raise Stage35ProviderError("LAN / Remote Server URL is required for Stage 3.5 remoteLAN QA.")
            raw = _call_openai_compatible_chat(
                prompt,
                model=cur_model,
                base_url=cur_base_url,
                api_key=resolve_api_key("remoteLAN", cur_base_url, active_role),
                temperature=temperature,
                usage=usage,
            )
            return raw

        if cur_engine == "localLLM":
            raw = _call_local_mlx_or_ollama(
                prompt, local_models=local_models,
                model=cur_model,
                base_url=cur_base_url,
                temperature=temperature,
                usage=usage,
                max_tokens=translation_answer_tokens(),
                error_cls=Stage35ProviderError,
            )
            return raw

        raise Stage35ProviderError(f"Unsupported Stage 3.5 QA engine: {cur_engine}")

    try:
        for idx, batch in enumerate(batches):
            cached = checkpoint_store.load_batch(idx)
            cues_by_id = {str(c["id"]): c for c in batch}
            if isinstance(cached, list) and all(row["cueID"] in cues_by_id for row in cached):
                all_suggestions.extend(cached)
                completed_count += 1
                timer.saved(len(batch), active_engine, active_model)
                if on_progress:
                    on_progress(
                        (idx + 1) / total_batches,
                        idx + 1,
                        total_batches,
                        f"Resumed QA batch {idx + 1} / {total_batches} from checkpoint…",
                    )
                continue

            if on_progress:
                label = (
                    f"Auditing full episode ({len(batch)} cues, single-shot)…"
                    if total_batches == 1
                    else f"Auditing translations batch {idx + 1} / {total_batches} ({active_model})…"
                )
                on_progress(idx / total_batches, idx, total_batches, label)

            try:
                if active_engine in {"geminiAPI", "openAICustom", "remoteLAN"}:
                    batch_suggestions = execute_with_rate_limit_guard(
                        lambda b=batch, e=active_engine, m=active_model, u=active_base_url: _run_batch(b, e, m, u),
                        checkpoint=checkpoint_store,
                        completed_batches=completed_count,
                        total_batches=total_batches,
                        max_total_wait_seconds=max_wait_s,
                        on_rate_limited=on_rate_limited,
                        sleep_fn=sleep_fn or time.sleep,
                    )
                else:
                    batch_suggestions = _run_batch(batch, active_engine, active_model, active_base_url)
            except DailyQuotaExhaustedError as quota_exc:
                if daily_action == "fallback" and fallback_engine:
                    active_engine = str(fallback_engine)
                    active_model = str(fallback_model or active_model)
                    active_base_url = fallback_base_url
                    active_role = "FALLBACK"
                    used_local_accelerator = used_local_accelerator or (active_engine in LOCAL_MEMORY_HEAVY_QA_ENGINES)
                    batch_suggestions = _run_batch(batch, active_engine, active_model, active_base_url)
                else:
                    return {
                        "suggestions": all_suggestions,
                        "provider": active_engine,
                        "model": active_model,
                        "batchesProcessed": completed_count,
                        "completedBatches": completed_count,
                        "totalBatches": total_batches,
                        "memoryReleased": False,
                        "pausedRateLimited": True,
                        "retryAfterSeconds": quota_exc.retry_after_seconds,
                        "quotaScope": "daily",
                        "usage": usage.to_dict(),
                    }

            batch_suggestions = parse_stage35_qa_response(batch_suggestions, cues_by_id)
            checkpoint_store.save_batch(idx, batch_suggestions)
            timer.saved(len(batch), active_engine, active_model)
            all_suggestions.extend(batch_suggestions)
            completed_count += 1

        checkpoint_store.write_manifest(status="completed", completed_batches=list(range(total_batches)))
        atomic_write_json(output_dir / "qa.json", all_suggestions)
    finally:
        local_models.clear()
        del local_models
        if used_local_accelerator:
            report = release_accelerator_memory(f"stage35_{active_engine}")
            memory_released = report.released_any
            if on_memory:
                on_memory(report)

    if on_progress:
        on_progress(1.0, total_batches, total_batches, f"Stage 3.5 QA complete ({len(all_suggestions)} advisory notes).")

    return {
        "suggestions": all_suggestions,
        "provider": active_engine,
        "model": active_model,
        "batchesProcessed": total_batches,
        "completedBatches": total_batches,
        "totalBatches": total_batches,
        "memoryReleased": memory_released,
        "pausedRateLimited": False,
        "usage": usage.to_dict(),
    }

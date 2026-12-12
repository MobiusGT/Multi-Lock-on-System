"""S-034 AI Naturalness Polish (`polish_line`) with strict English + Romanization-only enforcement."""

from __future__ import annotations

from .safety import bounded_json, strip_json_fences

import time
import json
import re
import unicodedata
from typing import Any, Callable

from multi_lock_on_system_worker.credentials import optional_base_url, resolve_api_key
from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.rate_limit import (
    RateLimitError,
    RateLimitEvent,
    execute_with_rate_limit_guard,
)
from multi_lock_on_system_worker.stage15_stt import canonical_iso639_2
from multi_lock_on_system_worker.stage25_enrich import (
    _call_gemini_text,
    _call_local_mlx_or_ollama,
    _call_openai_compatible_chat,
)
from multi_lock_on_system_worker.telemetry import TokenUsageAccumulator


LOCAL_MEMORY_HEAVY_POLISH_ENGINES = frozenset({"localLLM"})

ENGLISH_AND_ROMAJI_ONLY_RULE = (
    "STRICT OUTPUT SCRIPT RULE: Respond ONLY in English and Latin-script Romanization "
    "(e.g. Hepburn Romaji, Pinyin, or Revised Romanization). NEVER output Japanese Hiragana, "
    "Katakana, Kanji, Chinese characters, Korean Hangul, or CJK fullwidth punctuation anywhere "
    "in 'text', 'tone', or 'note'. When referencing the original wording in 'note', write the "
    "Romanized form and English meaning only."
)


class LinePolishError(RuntimeError):
    """Raised when AI line polish fails or violates the English + Romanization-only guard."""


def contains_disallowed_script(text: str) -> list[str]:
    bad = []
    latin_base = False
    for ch in unicodedata.normalize("NFKC", text):
        category = unicodedata.category(ch)
        if category.startswith("M") and latin_base and 0x300 <= ord(ch) <= 0x36F:
            continue
        latin_base = category.startswith("L") and unicodedata.name(ch, "").startswith("LATIN ")
        if latin_base or ch in "\n\r\t" or ch.isascii() and ch.isprintable():
            continue
        if ch not in "’‘“”–—…·‑♪♫":
            bad.append(ch)
    return bad


def validate_english_romaji_only(text: str) -> bool:
    """Accept Latin letters and romanization marks, ASCII digits and subtitle punctuation after NFKC."""
    return isinstance(text, str) and not contains_disallowed_script(text)


def build_polish_line_prompt(payload: dict[str, Any]) -> str:
    source_lang = canonical_iso639_2(str(payload.get("sourceLanguage") or "jpn"))
    tone_hint = str(payload.get("toneHint") or "").strip()
    current_master = str(payload.get("currentMasterText") or "").strip()
    candidates = list(payload.get("candidateLines") or [])
    original_cc = str(payload.get("originalCC") or "").strip()
    romaji = str(payload.get("romaji") or "").strip()
    ai_translation = str(payload.get("aiTranslation") or "").strip()
    prev_ctx = list(payload.get("prevContext") or [])
    next_ctx = list(payload.get("nextContext") or [])
    glossary = list(payload.get("glossary") or [])

    lines: list[str] = [
        "You are an expert English subtitle dialogue editor polishing one subtitle cue for natural, idiomatic English flow.",
        ENGLISH_AND_ROMAJI_ONLY_RULE,
        "",
        "TASK:",
        "Propose 2 to 3 distinct English rewrites tailored to subtitle readability (natural spoken cadence, concise timing, faithful nuance).",
        "Return STRICT JSON ONLY with this exact schema:",
        '{"suggestions": [{"text": "<polished English subtitle>", "tone": "Natural | Concise | Closer to Original", "note": "<brief English + Romanization-only rationale>"}]}',
        "Keep subtitle lines punchy (ideally 1-2 short lines, <= 42 chars per line when possible).",
    ]

    if tone_hint:
        lines.append(f"USER TONE PREFERENCE: {tone_hint}")

    if glossary:
        lines.append("")
        lines.append("SHOW GLOSSARY (mandatory exact spellings):")
        for g in glossary:
            term = str(g.get("term") or "").strip()
            reading = str(g.get("reading") or "").strip()
            cat = str(g.get("category") or "Term").strip()
            if term:
                lines.append(f"- {term} [{cat}]" + (f" / {reading}" if reading else ""))

    if prev_ctx:
        lines.append("")
        lines.append("PRECEDING LINES (context only):")
        for ctx in prev_ctx[-2:]:
            txt = str(ctx.get("text") or "").strip()
            rom = str(ctx.get("romaji") or "").strip()
            if txt:
                lines.append(f"- {txt}" + (f" (Romaji: {rom})" if rom else ""))

    lines.append("")
    lines.append("TARGET CUE TO POLISH:")
    if current_master:
        lines.append(f"- Current Master Draft: {current_master}")
    for cand in candidates:
        label = str(cand.get("label") or f"Track {int(cand.get('slotIndex', 0)) + 1}").strip()
        txt = str(cand.get("text") or "").strip()
        if txt:
            lines.append(f"- Candidate [{label}]: {txt}")

    if original_cc or romaji or ai_translation:
        lines.append("")
        lines.append(f"ORIGINAL-LANGUAGE REFERENCE ({source_lang}):")
        if original_cc:
            lines.append(f"- Original Script (reference input only — DO NOT repeat non-Latin chars in output): {original_cc}")
        if romaji:
            lines.append(f"- Romanization: {romaji}")
        if ai_translation:
            lines.append(f"- AI Literal/Reference English: {ai_translation}")

    if next_ctx:
        lines.append("")
        lines.append("FOLLOWING LINES (context only):")
        for ctx in next_ctx[:2]:
            txt = str(ctx.get("text") or "").strip()
            rom = str(ctx.get("romaji") or "").strip()
            if txt:
                lines.append(f"- {txt}" + (f" (Romaji: {rom})" if rom else ""))

    lines.append("")
    lines.append("REMINDER: Output ONLY English and Latin-script Romanization in JSON. Zero Japanese/Chinese/Korean characters.")
    return "\n".join(lines)


def parse_and_validate_polish_response(raw_text: str) -> tuple[list[dict[str, str]], list[str]]:
    """Parses `polish_line` JSON and validates every suggestion field against non-Latin scripts.

    Returns `(suggestions, disallowed_chars)`.
    """
    cleaned = strip_json_fences(raw_text)
    if not cleaned:
        raise LinePolishError("AI polish returned an empty response.")

    try:
        parsed = bounded_json(cleaned)
    except ValueError as exc:
        raise LinePolishError(f"AI polish returned malformed JSON: {exc}") from exc

    raw_items = parsed.get("suggestions") if isinstance(parsed, dict) else parsed
    if not isinstance(raw_items, list):
        raise LinePolishError("AI polish JSON missing 'suggestions' list.")

    suggestions: list[dict[str, str]] = []
    disallowed: list[str] = []
    seen_texts: set[str] = set()

    for entry in raw_items:
        if not isinstance(entry, dict):
            continue
        text = str(entry.get("text") or "").strip()
        tone = str(entry.get("tone") or "Natural").strip() or "Natural"
        note = str(entry.get("note") or "").strip()
        text, tone, note = (unicodedata.normalize("NFKC", s) for s in (text, tone, note))
        if not text:
            continue

        for field_val in (text, tone, note):
            if not validate_english_romaji_only(field_val):
                disallowed.extend(contains_disallowed_script(field_val))

        key = text.lower()
        if key in seen_texts:
            continue
        seen_texts.add(key)

        suggestions.append(
            {
                "text": text,
                "tone": tone,
                "note": note or "Natural subtitle phrasing.",
            }
        )
        if len(suggestions) >= 3:
            break

    if not suggestions:
        raise LinePolishError("AI polish returned zero usable English suggestions.")

    return suggestions, disallowed


def _dispatch_polish_llm(
    prompt: str,
    *,
    engine: str,
    model: str,
    base_url: str | None,
    temperature: float,
    usage: TokenUsageAccumulator,
    local_models: dict[str, Any],
) -> str:
    if engine == "geminiAPI" or (engine == "cloudLLM" and (model.lower().startswith("gemini") or not model)):
        return _call_gemini_text(
            prompt,
            model=model or "gemini-4-hydrogen",
            role="PRIMARY", base_url=base_url,
            temperature=temperature,
            usage=usage,
        )
    if engine == "remoteLAN":
        if not base_url:
            raise LinePolishError("Remote / LAN baseURL is missing for AI line polish.")
        token = resolve_api_key("remoteLAN", base_url, "PRIMARY")
        return _call_openai_compatible_chat(
            prompt,
            model=model,
            base_url=base_url,
            api_key=token,
            temperature=temperature,
            usage=usage,
        )
    if engine in {"openAICustom", "cloudLLM"}:
        api_key = resolve_api_key("openai", base_url, "PRIMARY")
        if not api_key:
            raise LinePolishError("Missing OpenAI credential for this endpoint.")
        return _call_openai_compatible_chat(
            prompt,
            model=model or "gpt-6-luna",
            base_url=base_url or "https://api.openai.com/v1",
            api_key=api_key,
            temperature=temperature,
            usage=usage,
        )
    if engine == "localLLM":
        return _call_local_mlx_or_ollama(
            prompt, local_models=local_models,
            model=model,
            base_url=base_url,
            temperature=temperature,
            usage=usage,
        )
    raise LinePolishError(f"Unsupported polish_line engine: {engine!r}")


def run_polish_line(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    llm_call: Callable[[str, str, str], str] | None = None,
    sleep_fn: Callable[[float], None] | None = None,
) -> dict[str, Any]:
    """Generates 2–3 natural English subtitle rewrites with English + Romanization-only enforcement."""
    engine = str(payload.get("engine") or "geminiAPI")
    model = str(payload.get("model") or "gemini-4-hydrogen")
    base_url = optional_base_url(payload.get("baseURL"))
    temperature = float(payload.get("temperature") if payload.get("temperature") is not None else 0.35)
    max_wait_s = float(payload.get("maxRateLimitWaitSeconds") or 60.0)
    mock_responses: list[str] | None = payload.get("mockResponses")
    mock_iter = iter(mock_responses) if isinstance(mock_responses, list) else None

    usage = TokenUsageAccumulator()
    base_prompt = build_polish_line_prompt(payload)

    local_models: dict[str, Any] = {}

    def _invoke(prompt_text: str) -> str:
        if mock_iter is not None:
            try:
                raw = next(mock_iter)
            except StopIteration as exc:
                raise LinePolishError("Exhausted mockResponses for polish_line.") from exc
            usage.record_request(requests=1)
            return raw

        if llm_call is not None:
            raw = llm_call(prompt_text, engine, model)
            usage.record_request(requests=1)
            return raw

        return execute_with_rate_limit_guard(
            lambda: _dispatch_polish_llm(
                prompt_text,
                local_models=local_models,
                engine=engine,
                model=model,
                base_url=base_url,
                temperature=temperature,
                usage=usage,
            ),
            completed_batches=0,
            total_batches=1,
            max_total_wait_seconds=max_wait_s,
            on_rate_limited=on_rate_limited,
            sleep_fn=sleep_fn or time.sleep,
        )

    if on_progress:
        on_progress(0.25, 0, 1, f"Asking {model} for natural English suggestions…")

    retried_for_script = False
    memory_released = False

    try:
        first_raw = _invoke(base_prompt)
        try:
            suggestions, bad_chars = parse_and_validate_polish_response(first_raw)
        except LinePolishError as first_err:
            # One automatic corrective retry on malformed JSON
            retried_for_script = True
            if on_progress:
                on_progress(0.6, 0, 1, "Retrying AI polish for strict JSON format…")
            retry_prompt = (
                base_prompt
                + f"\n\nCORRECTION REQUIRED: Previous output failed validation ({first_err}). "
                + "Return valid strict JSON matching the schema with ONLY English and Latin-script Romanization."
            )
            second_raw = _invoke(retry_prompt)
            suggestions, bad_chars = parse_and_validate_polish_response(second_raw)
            if bad_chars:
                sample = "".join(dict.fromkeys(bad_chars))[:12]
                raise LinePolishError(
                    f"AI polish violated English + Romanization-only rule after retry (found '{sample}')."
                ) from first_err
        else:
            if bad_chars:
                # Strict English + Romanization-only guard triggered -> 1 automatic corrective retry
                retried_for_script = True
                sample = "".join(dict.fromkeys(bad_chars))[:12]
                if on_progress:
                    on_progress(
                        0.6,
                        0,
                        1,
                        "Non-Latin script detected — retrying with strict English + Romaji-only rule…",
                    )
                retry_prompt = (
                    base_prompt
                    + f"\n\nSTRICT VALIDATION ERROR: Your previous response contained disallowed non-Latin characters ({sample}). "
                    + "Rewrite the exact JSON response using ONLY English and Latin-script Romanization (Romaji/Pinyin/RR). "
                    + "Remove EVERY Hiragana, Katakana, Kanji, Hanzi, Hangul, and CJK fullwidth punctuation character."
                )
                second_raw = _invoke(retry_prompt)
                suggestions, second_bad = parse_and_validate_polish_response(second_raw)
                if second_bad:
                    sample2 = "".join(dict.fromkeys(second_bad))[:12]
                    raise LinePolishError(
                        f"AI polish still contained disallowed non-Latin script after retry ('{sample2}')."
                    )
    except RateLimitError as exc:
        raise LinePolishError(f"Rate limited while polishing line: {exc}") from exc
    finally:
        local_models.clear()
        del local_models
        if engine in LOCAL_MEMORY_HEAVY_POLISH_ENGINES and mock_iter is None and llm_call is None:
            report = release_accelerator_memory("polish_line")
            memory_released = report.released_any
            if on_memory:
                on_memory(report)

    if on_progress:
        on_progress(1.0, 1, 1, f"Generated {len(suggestions)} English polish suggestions.")

    return {
        "suggestions": suggestions,
        "provider": engine,
        "model": model,
        "retriedForScript": retried_for_script,
        "memoryReleased": memory_released,
        "usage": usage.to_dict(),
    }

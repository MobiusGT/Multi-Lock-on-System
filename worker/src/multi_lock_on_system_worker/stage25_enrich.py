"""Stage 2.5 STT Romanization (deterministic local & context-aware LLM) and batched JP->EN Translation Enrichment."""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path
from typing import Any, Callable

from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.rate_limit import (
    BatchCheckpointStore,
    DailyQuotaExhaustedError,
    RateLimitError,
    RateLimitEvent,
    execute_with_rate_limit_guard,
)
from multi_lock_on_system_worker.stage15_stt import canonical_iso639_2

_JSON_FENCE_RE = re.compile(r"^```(?:json)?\s*(.*?)\s*```$", re.DOTALL | re.IGNORECASE)
_CUTLET_INSTANCE: Any = None
_KAKASI_INSTANCE: Any = None

LOCAL_MEMORY_HEAVY_TRANSLATORS = frozenset({"localLLM"})


class Stage25ProviderError(RuntimeError):
    """Raised when a Stage 2.5 romanizer or translator provider fails."""


def _strip_json_fences(raw_text: str) -> str:
    cleaned = raw_text.strip()
    m = _JSON_FENCE_RE.match(cleaned)
    return m.group(1).strip() if m else cleaned


def _atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, path)


# MARK: - Deterministic Local Romanizers (Zero API calls, 100% offline)


def romanize_deterministic(text: str, source_language: str) -> str:
    """Offline phonetic romanizer: cutlet/pykakasi for Japanese, pypinyin for Chinese, korean-romanizer for Korean."""
    stripped = (text or "").strip()
    if not stripped:
        return ""

    lang = canonical_iso639_2(source_language)
    if lang == "jpn":
        return _romanize_japanese(stripped)
    if lang == "zho":
        return _romanize_chinese(stripped)
    if lang == "kor":
        return _romanize_korean(stripped)
    return ""


def _romanize_japanese(text: str) -> str:
    global _CUTLET_INSTANCE, _KAKASI_INSTANCE
    try:
        if _CUTLET_INSTANCE is None:
            import cutlet  # type: ignore[import-not-found]

            katsu = cutlet.Cutlet()
            katsu.use_foreign_spelling = False
            _CUTLET_INSTANCE = katsu
        out = str(_CUTLET_INSTANCE.romaji(text)).strip()
        if out:
            return out
    except Exception:
        pass

    try:
        if _KAKASI_INSTANCE is None:
            import pykakasi  # type: ignore[import-not-found]

            _KAKASI_INSTANCE = pykakasi.kakasi()
        tokens = _KAKASI_INSTANCE.convert(text)
        joined = " ".join(str(tok.get("hepburn") or "").strip() for tok in tokens if str(tok.get("hepburn") or "").strip())
        if joined:
            return re.sub(r"\s+([,.!?])", r"\1", joined)
    except Exception:
        pass

    return ""


def _romanize_chinese(text: str) -> str:
    try:
        from pypinyin import Style, lazy_pinyin  # type: ignore[import-not-found]

        syllables = lazy_pinyin(text, style=Style.TONE)
        return " ".join(s.strip() for s in syllables if s.strip())
    except Exception:
        return ""


def _romanize_korean(text: str) -> str:
    try:
        from korean_romanizer.romanizer import Romanizer  # type: ignore[import-not-found]

        return str(Romanizer(text).romanize()).strip()
    except Exception:
        return ""


# MARK: - Batched LLM / DeepL Prompts & Providers


def build_stage25_batch_prompt(
    batch: list[dict[str, Any]],
    *,
    prev_context: list[dict[str, Any]],
    next_context: list[dict[str, Any]],
    source_language: str,
    glossary: list[dict[str, Any]],
    include_romanization: bool,
    include_translation: bool,
) -> str:
    canon = canonical_iso639_2(source_language)
    tasks: list[str] = []
    if include_romanization:
        tasks.append(
            "phonetic romanization ('romanized') using natural Hepurn Romaji/Pinyin/RR and respecting Show Glossary readings for character/mecha/place kanji"
        )
    if include_translation:
        tasks.append(
            "accurate, natural English dialogue translation ('english_translation') preserving nuance, idioms, speaker tone, and exact Show Glossary terms"
        )

    lines: list[str] = [
        f"You are enriching timestamped Audio STT dialogue segments from {canon} audio.",
        "For EVERY segment listed under TARGET SEGMENTS, return " + " AND ".join(tasks) + ".",
        "",
        "STRICT JSON OUTPUT FORMAT:",
        '{"segments": [{"id": "<exact segment id>", "romanized": "...", "english_translation": "..."}]}',
        "Return one object per TARGET SEGMENT in the exact same order. Do NOT include context-only neighbors.",
    ]

    if glossary:
        lines.append("")
        lines.append("SHOW GLOSSARY (mandatory exact proper-noun spellings and readings):")
        for g in glossary:
            term = str(g.get("term") or "").strip()
            reading = str(g.get("reading") or "").strip()
            cat = str(g.get("category") or "Term").strip()
            if term:
                lines.append(f"- {term} [{cat}]" + (f" / {reading}" if reading else ""))

    if prev_context:
        lines.append("")
        lines.append("PRECEDING DIALOGUE (context only — do NOT output):")
        for seg in prev_context:
            lines.append(f"- {seg.get('text', '')}")

    lines.append("")
    lines.append("TARGET SEGMENTS:")
    for seg in batch:
        lines.append(f"- id={seg['id']} | {seg['text']}")

    if next_context:
        lines.append("")
        lines.append("FOLLOWING DIALOGUE (context only — do NOT output):")
        for seg in next_context:
            lines.append(f"- {seg.get('text', '')}")

    return "\n".join(lines)


def _parse_enrichment_json(raw_text: str, expected_ids: list[str]) -> dict[str, dict[str, str]]:
    cleaned = _strip_json_fences(raw_text)
    try:
        parsed = json.loads(cleaned)
    except json.JSONDecodeError as exc:
        raise Stage25ProviderError(f"Stage 2.5 LLM response was not valid JSON: {exc}") from exc

    items = parsed.get("segments") if isinstance(parsed, dict) else parsed
    if not isinstance(items, list):
        raise Stage25ProviderError("Stage 2.5 JSON missing 'segments' list.")

    by_id: dict[str, dict[str, str]] = {}
    for idx, entry in enumerate(items):
        if not isinstance(entry, dict):
            continue
        seg_id = str(entry.get("id") or "").strip()
        if not seg_id and idx < len(expected_ids):
            seg_id = expected_ids[idx]
        if seg_id not in expected_ids:
            continue
        by_id[seg_id] = {
            "romanized": str(entry.get("romanized") or "").strip(),
            "english_translation": str(
                entry.get("english_translation")
                if entry.get("english_translation") is not None
                else (entry.get("englishTranslation") or "")
            ).strip(),
        }
    return by_id


def _call_gemini_text(prompt: str, *, model: str, temperature: float) -> str:
    api_key = os.environ.get("GEMINI_API_KEY", "").strip()
    if not api_key:
        raise Stage25ProviderError("GEMINI_API_KEY is missing from the worker environment.")

    from google import genai
    from google.genai import types

    client = genai.Client(api_key=api_key)
    config = types.GenerateContentConfig(
        response_mime_type="application/json",
        temperature=float(temperature),
    )
    resp = client.models.generate_content(model=model, contents=prompt, config=config)
    return resp.text or ""


def _call_openai_compatible_chat(
    prompt: str,
    *,
    model: str,
    base_url: str,
    api_key: str,
    temperature: float,
) -> str:
    import httpx

    cleaned_base = base_url.rstrip("/")
    if cleaned_base.endswith("/chat/completions"):
        endpoint = cleaned_base
    elif cleaned_base.endswith("/v1"):
        endpoint = f"{cleaned_base}/chat/completions"
    else:
        endpoint = f"{cleaned_base}/v1/chat/completions"

    headers = {"Content-Type": "application/json"}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"

    body = {
        "model": model,
        "temperature": float(temperature),
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": "Return strict JSON only."},
            {"role": "user", "content": prompt},
        ],
    }
    resp = httpx.post(endpoint, headers=headers, json=body, timeout=240.0)
    if resp.status_code == 429:
        retry_hdr = resp.headers.get("Retry-After")
        retry_s = float(retry_hdr) if retry_hdr and retry_hdr.replace(".", "", 1).isdigit() else None
        raise RateLimitError(resp.text or "429 Too Many Requests", status_code=429, retry_after_seconds=retry_s)
    resp.raise_for_status()
    data = resp.json()
    return str(data["choices"][0]["message"]["content"])


def _call_local_mlx_or_ollama(prompt: str, *, model: str, base_url: str | None, temperature: float) -> str:
    if base_url:
        return _call_openai_compatible_chat(prompt, model=model, base_url=base_url, api_key="", temperature=temperature)
    try:
        from mlx_lm import generate, load  # type: ignore[import-not-found]

        mlx_model, tokenizer = load(model)
        messages = [{"role": "user", "content": prompt}]
        if hasattr(tokenizer, "apply_chat_template"):
            formatted = tokenizer.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
        else:
            formatted = prompt
        return str(generate(mlx_model, tokenizer, prompt=formatted, max_tokens=2048))
    except ImportError:
        return _call_openai_compatible_chat(
            prompt,
            model=model,
            base_url="http://127.0.0.1:11434/v1",
            api_key="",
            temperature=temperature,
        )


def _call_deepl_batch(batch: list[dict[str, Any]], *, source_language: str) -> dict[str, dict[str, str]]:
    import httpx

    api_key = os.environ.get("DEEPL_API_KEY", "").strip()
    if not api_key:
        raise Stage25ProviderError("DEEPL_API_KEY is missing from the worker environment.")

    host = "https://api-free.deepl.com" if api_key.endswith(":fx") else "https://api.deepl.com"
    lang_map = {"jpn": "JA", "zho": "ZH", "kor": "KO", "spa": "ES", "fra": "FR", "deu": "DE"}
    src = lang_map.get(canonical_iso639_2(source_language))
    payload: dict[str, Any] = {
        "text": [str(s["text"]) for s in batch],
        "target_lang": "EN",
    }
    if src:
        payload["source_lang"] = src

    resp = httpx.post(
        f"{host}/v2/translate",
        headers={"Authorization": f"DeepL-Auth-Key {api_key}", "Content-Type": "application/json"},
        json=payload,
        timeout=120.0,
    )
    if resp.status_code == 429:
        raise RateLimitError(resp.text or "429 DeepL rate limited", status_code=429)
    resp.raise_for_status()
    translations = resp.json().get("translations") or []
    mapped: dict[str, dict[str, str]] = {}
    for seg, tr in zip(batch, translations):
        mapped[seg["id"]] = {"romanized": "", "english_translation": str(tr.get("text") or "").strip()}
    return mapped


def run_stage25_enrich(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    llm_call: Callable[[str, str, str], str] | None = None,
    sleep_fn: Callable[[float], None] | None = None,
) -> dict[str, Any]:
    """Executes Stage 2.5 STT Romanization and JP->EN Translation Enrichment with per-batch checkpointing."""
    source_language = str(payload.get("sourceLanguage") or "jpn")
    canon_lang = canonical_iso639_2(source_language)
    romanizer_engine = str(payload.get("romanizerEngine") or "deterministic")
    translator_engine = str(payload.get("translatorEngine") or "cloudLLM")
    translator_model = str(payload.get("translatorModel") or "gemini-4-hydrogen")
    base_url = payload.get("baseURL")
    batch_size = max(1, min(100, int(payload.get("batchSize") or 25)))
    temperature = float(payload.get("temperature") if payload.get("temperature") is not None else 0.1)
    glossary = list(payload.get("glossary") or [])
    raw_segments = list(payload.get("segments") or [])
    output_dir = Path(str(payload.get("outputDir") or "/tmp/mlos-stage25"))
    checkpoint_fp = str(payload.get("checkpointFingerprint") or "")
    max_wait_s = float(payload.get("maxRateLimitWaitSeconds") or 120.0)
    daily_action = str(payload.get("dailyQuotaAction") or "pause").lower()
    fallback_engine = payload.get("fallbackEngine")
    fallback_model = payload.get("fallbackModel")
    fallback_base_url = payload.get("fallbackBaseURL")
    mock_responses: list[str] | None = payload.get("mockBatchResponses")
    mock_iter = iter(mock_responses) if isinstance(mock_responses, list) else None

    if not raw_segments:
        if on_progress:
            on_progress(1.0, 0, 0, "No STT segments to enrich.")
        return {
            "segments": [],
            "romanizerProvider": romanizer_engine,
            "translatorProvider": translator_engine,
            "translatorModel": translator_model,
            "batchesProcessed": 0,
            "completedBatches": 0,
            "totalBatches": 0,
            "memoryReleased": False,
            "pausedRateLimited": False,
        }

    # Normalize incoming segments while preserving IDs and existing fields
    segments: list[dict[str, Any]] = []
    for idx, seg in enumerate(raw_segments):
        segments.append(
            {
                "id": str(seg.get("id") or f"seg-{idx + 1}"),
                "startMs": int(seg.get("startMs") or 0),
                "endMs": int(seg.get("endMs") or 0),
                "language": canonical_iso639_2(str(seg.get("language") or canon_lang)),
                "text": str(seg.get("text") or "").strip(),
                "romanized": str(seg.get("romanized") or "").strip(),
                "englishTranslation": str(seg.get("englishTranslation") or "").strip(),
            }
        )

    # Step 1: Deterministic local romanization runs offline in milliseconds with zero API calls.
    if romanizer_engine == "deterministic":
        if on_progress:
            on_progress(0.15, 0, len(segments), f"Romanizing {len(segments)} STT segments locally…")
        for seg in segments:
            seg["romanized"] = romanize_deterministic(seg["text"], seg["language"])

    needs_llm_romanize = romanizer_engine == "llm"
    needs_translate = translator_engine != "disabled"

    if not needs_llm_romanize and not needs_translate:
        _atomic_write_json(output_dir / "enrich.json", segments)
        if on_progress:
            on_progress(1.0, len(segments), len(segments), f"Stage 2.5 complete ({len(segments)} segments).")
        return {
            "segments": segments,
            "romanizerProvider": romanizer_engine,
            "translatorProvider": translator_engine,
            "translatorModel": translator_model,
            "batchesProcessed": 1,
            "completedBatches": 1,
            "totalBatches": 1,
            "memoryReleased": False,
            "pausedRateLimited": False,
        }

    # Step 2: Split into context-preserving batches for LLM romanization and/or JP->EN translation.
    batches: list[list[dict[str, Any]]] = [
        segments[i : i + batch_size] for i in range(0, len(segments), batch_size)
    ]
    total_batches = len(batches)
    checkpoint_store = BatchCheckpointStore(
        output_dir,
        stage="stage25_enrich",
        fingerprint=checkpoint_fp or f"{romanizer_engine}:{translator_engine}:{translator_model}:{len(segments)}",
        total_batches=total_batches,
    )

    active_engine = translator_engine if needs_translate else "cloudLLM"
    active_model = translator_model
    active_base_url = base_url
    used_local_accelerator = active_engine in LOCAL_MEMORY_HEAVY_TRANSLATORS
    memory_released = False
    completed_count = 0

    def _run_batch(
        batch_idx: int,
        batch: list[dict[str, Any]],
        cur_engine: str,
        cur_model: str,
        cur_base_url: str | None,
    ) -> dict[str, dict[str, str]]:
        start_pos = batch_idx * batch_size
        prev_ctx = segments[max(0, start_pos - 2) : start_pos]
        next_ctx = segments[start_pos + len(batch) : start_pos + len(batch) + 2]
        expected_ids = [s["id"] for s in batch]

        if cur_engine == "deepl" and not needs_llm_romanize and mock_iter is None and llm_call is None:
            return _call_deepl_batch(batch, source_language=canon_lang)

        prompt = build_stage25_batch_prompt(
            batch,
            prev_context=prev_ctx,
            next_context=next_ctx,
            source_language=canon_lang,
            glossary=glossary,
            include_romanization=needs_llm_romanize,
            include_translation=needs_translate,
        )

        if mock_iter is not None:
            try:
                raw = next(mock_iter)
            except StopIteration as exc:
                raise Stage25ProviderError("Exhausted mockBatchResponses for Stage 2.5.") from exc
            return _parse_enrichment_json(raw, expected_ids)

        if llm_call is not None:
            raw = llm_call(prompt, cur_engine, cur_model)
            return _parse_enrichment_json(raw, expected_ids)

        if cur_engine == "cloudLLM":
            if cur_model.lower().startswith("gemini"):
                raw = _call_gemini_text(prompt, model=cur_model, temperature=temperature)
            else:
                api_key = os.environ.get("OPENAI_API_KEY", "").strip()
                if not api_key:
                    raise Stage25ProviderError("OPENAI_API_KEY is missing from the worker environment.")
                raw = _call_openai_compatible_chat(
                    prompt,
                    model=cur_model,
                    base_url=cur_base_url or "https://api.openai.com/v1",
                    api_key=api_key,
                    temperature=temperature,
                )
            return _parse_enrichment_json(raw, expected_ids)

        if cur_engine == "remoteLAN":
            if not cur_base_url:
                raise Stage25ProviderError("LAN / Remote Server URL is required for Stage 2.5 remoteLAN.")
            raw = _call_openai_compatible_chat(
                prompt,
                model=cur_model,
                base_url=cur_base_url,
                api_key=os.environ.get("REMOTE_LAN_API_KEY", "").strip(),
                temperature=temperature,
            )
            return _parse_enrichment_json(raw, expected_ids)

        if cur_engine == "localLLM":
            raw = _call_local_mlx_or_ollama(prompt, model=cur_model, base_url=cur_base_url, temperature=temperature)
            return _parse_enrichment_json(raw, expected_ids)

        raise Stage25ProviderError(f"Unsupported Stage 2.5 engine: {cur_engine}")

    try:
        for idx, batch in enumerate(batches):
            cached = checkpoint_store.load_batch(idx)
            if isinstance(cached, dict):
                mapping = cached
                completed_count += 1
                if on_progress:
                    on_progress(
                        0.20 + 0.78 * ((idx + 1) / total_batches),
                        idx + 1,
                        total_batches,
                        f"Resumed Stage 2.5 batch {idx + 1} / {total_batches} from checkpoint…",
                    )
            else:
                if on_progress:
                    on_progress(
                        0.20 + 0.78 * (idx / total_batches),
                        idx,
                        total_batches,
                        f"Enriching STT batch {idx + 1} / {total_batches} ({active_engine})…",
                    )
                try:
                    if active_engine in {"cloudLLM", "deepl", "remoteLAN"}:
                        mapping = execute_with_rate_limit_guard(
                            lambda i=idx, b=batch, e=active_engine, m=active_model, u=active_base_url: _run_batch(i, b, e, m, u),
                            checkpoint=checkpoint_store,
                            completed_batches=completed_count,
                            total_batches=total_batches,
                            max_total_wait_seconds=max_wait_s,
                            on_rate_limited=on_rate_limited,
                            sleep_fn=sleep_fn or time.sleep,
                        )
                    else:
                        mapping = _run_batch(idx, batch, active_engine, active_model, active_base_url)
                except DailyQuotaExhaustedError as quota_exc:
                    if daily_action == "fallback" and fallback_engine:
                        active_engine = str(fallback_engine)
                        active_model = str(fallback_model or active_model)
                        active_base_url = fallback_base_url
                        used_local_accelerator = used_local_accelerator or (active_engine in LOCAL_MEMORY_HEAVY_TRANSLATORS)
                        mapping = _run_batch(idx, batch, active_engine, active_model, active_base_url)
                    else:
                        return {
                            "segments": segments,
                            "romanizerProvider": romanizer_engine,
                            "translatorProvider": active_engine,
                            "translatorModel": active_model,
                            "batchesProcessed": completed_count,
                            "completedBatches": completed_count,
                            "totalBatches": total_batches,
                            "memoryReleased": False,
                            "pausedRateLimited": True,
                            "retryAfterSeconds": quota_exc.retry_after_seconds,
                            "quotaScope": "daily",
                        }

                checkpoint_store.save_batch(idx, mapping)
                completed_count += 1

            for seg in batch:
                entry = mapping.get(seg["id"])
                if not entry:
                    continue
                if needs_llm_romanize and entry.get("romanized"):
                    seg["romanized"] = entry["romanized"]
                if needs_translate and entry.get("english_translation"):
                    seg["englishTranslation"] = entry["english_translation"]

        checkpoint_store.write_manifest(status="completed", completed_batches=list(range(total_batches)))
        _atomic_write_json(output_dir / "enrich.json", segments)
    finally:
        if used_local_accelerator:
            report = release_accelerator_memory(f"stage25_{active_engine}")
            memory_released = True
            if on_memory:
                on_memory(report)

    if on_progress:
        on_progress(1.0, total_batches, total_batches, f"Stage 2.5 complete ({len(segments)} segments).")

    return {
        "segments": segments,
        "romanizerProvider": romanizer_engine,
        "translatorProvider": active_engine,
        "translatorModel": active_model,
        "batchesProcessed": total_batches,
        "completedBatches": total_batches,
        "totalBatches": total_batches,
        "memoryReleased": memory_released,
        "pausedRateLimited": False,
    }

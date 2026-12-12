"""Pluggable Stage 1.5 Audio Speech-to-Text providers, WAV chunking, drift-free merging & memory handoff."""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import time
import uuid
import wave
from dataclasses import dataclass
from difflib import SequenceMatcher
from pathlib import Path
from typing import Any, Callable

from multi_lock_on_system_worker.credentials import gemini_client, optional_base_url, resolve_api_key, validate_base_url
from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.rate_limit import (
    BatchCheckpointStore,
    DailyQuotaExhaustedError,
    RateLimitEvent,
    execute_with_rate_limit_guard,
)
from multi_lock_on_system_worker.stt_reconcile import (
    build_tie_breaker_prompt,
    parse_tie_breaker_response,
    reconcile_dialogue_turns,
    stitch_chunk_speakers,
)

KOTOBA_V22_REPO = "kotoba-tech/kotoba-whisper-v2.2"
JAPANESE_DEFAULT_MLX_MODEL = KOTOBA_V22_REPO
MULTILINGUAL_FALLBACK_MLX_MODEL = "mlx-community/whisper-large-v3-turbo"
ANIME_WHISPER_REPO = "litagin/anime-whisper"
QWEN3_ASR_ANIME_REPO = "jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"
HAAS_MLX_REPO = "mrjnzzz/Haas-ja-v1.0-mlx"
HAAS_CUDA_REPO = "third-intelligence/Haas-ja-v1.0"
MOSS_DIARIZE_REPO = "jaykwok/MOSS-Transcribe-Diarize-JA-Anime"
DEFAULT_CLOUD_STT_MODEL = "gemini-3.5-transcribe"

LOCAL_MEMORY_HEAVY_ENGINES = frozenset({"mlxWhisper", "fasterWhisper"})

ISO2_TO_ISO3 = {
    "ja": "jpn",
    "jp": "jpn",
    "jpn": "jpn",
    "japanese": "jpn",
    "zh": "zho",
    "zho": "zho",
    "chi": "zho",
    "chinese": "zho",
    "ko": "kor",
    "kor": "kor",
    "korean": "kor",
    "en": "eng",
    "eng": "eng",
    "english": "eng",
    "es": "spa",
    "spa": "spa",
    "fr": "fra",
    "fra": "fra",
    "fre": "fra",
    "de": "deu",
    "deu": "deu",
    "ger": "deu",
    "it": "ita",
    "ita": "ita",
    "pt": "por",
    "por": "por",
    "ru": "rus",
    "rus": "rus",
}

ISO3_TO_WHISPER = {
    "jpn": "ja",
    "zho": "zh",
    "kor": "ko",
    "eng": "en",
    "spa": "es",
    "fra": "fr",
    "deu": "de",
    "ita": "it",
    "por": "pt",
    "rus": "ru",
}

_TS_CLOCK_RE = re.compile(r"^(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?$")
_JSON_FENCE_RE = re.compile(r"^```(?:json)?\s*(.*?)\s*```$", re.DOTALL | re.IGNORECASE)
_MOSS_DOUBLE_OPEN_RE = re.compile(r"\[{2,}(S\d+)\]")
_MOSS_DOUBLE_CLOSE_RE = re.compile(r"\[(S\d+)\]{2,}")
_MOSS_TURN_RE = re.compile(
    r"\[([0-9:.]+)\]\s*\[(S\d+)\]\s*(.*?)(?:\[([0-9:.]+)\])?(?=\s*\[[0-9:.]+\]\s*\[S\d+\]|\s*$)",
    re.DOTALL,
)


class Stage15ProviderError(RuntimeError):
    """Raised when a Stage 1.5 STT provider fails or cannot produce canonical segments."""


@dataclass(frozen=True)
class AudioChunkSpec:
    chunk_index: int
    start_offset_ms: int
    end_offset_ms: int
    path: str
    pad_ms: int = 0


def resolve_model_guardrails(model_id: str, engine: str = "mlxWhisper") -> dict[str, Any]:
    """Resolves hard per-model inference guardrails matching `ASRModelCapabilities.resolve` in Swift."""
    lower = (model_id or "").strip().lower()

    if "anime-whisper" in lower:
        backend = "remote_lan" if engine == "remoteLAN" else ("mlx_whisper" if "mlx" in lower else "transformers_whisper")
        return {
            "family": "anime-whisper",
            "backend": backend,
            "blocks_initial_prompt": True,
            "forces_vad": True,
            "max_vad_seconds": 28,
            "condition_on_previous_text": False,
            "no_repeat_ngram_size": 5,
            "default_silence_padding_seconds": 0.0,
            "requires_trust_remote_code": False,
            "recommended_chunk_seconds": None,
            "min_chunk_seconds": None,
            "max_chunk_seconds": None,
            "repetition_penalty": None,
            "do_sample": False,
            "supports_diarization": False,
            "is_linux_cuda_only": False,
        }

    if "kotoba-whisper" in lower:
        if engine == "remoteLAN":
            backend = "remote_lan"
        elif engine == "whisperCpp" or "ggml" in lower:
            backend = "whisper_cpp"
        elif engine == "fasterWhisper" or "faster" in lower:
            backend = "faster_whisper"
        elif "mlx" in lower:
            backend = "mlx_whisper"
        else:
            backend = "transformers_whisper"
        return {
            "family": "kotoba-whisper-v2.2",
            "backend": backend,
            "blocks_initial_prompt": False,
            "forces_vad": True,
            "max_vad_seconds": 30,
            "condition_on_previous_text": False,
            "no_repeat_ngram_size": None,
            "default_silence_padding_seconds": 0.5,
            "requires_trust_remote_code": False,
            "recommended_chunk_seconds": None,
            "min_chunk_seconds": None,
            "max_chunk_seconds": None,
            "repetition_penalty": None,
            "do_sample": False,
            "supports_diarization": False,
            "is_linux_cuda_only": False,
        }

    if "qwen3-asr" in lower:
        return {
            "family": "qwen3-asr-ja-anime",
            "backend": "remote_lan" if engine == "remoteLAN" else "qwen3_asr_hf",
            "blocks_initial_prompt": False,
            "forces_vad": True,
            "max_vad_seconds": 28,
            "condition_on_previous_text": False,
            "no_repeat_ngram_size": None,
            "default_silence_padding_seconds": 0.0,
            "requires_trust_remote_code": True,
            "recommended_chunk_seconds": None,
            "min_chunk_seconds": None,
            "max_chunk_seconds": None,
            "repetition_penalty": None,
            "do_sample": False,
            "supports_diarization": False,
            "is_linux_cuda_only": False,
        }

    if "haas-ja" in lower or "haas_ja" in lower or "haas-asr" in lower:
        is_mlx = "mlx" in lower
        is_official_cuda = (not is_mlx) and ("third-intelligence" in lower or engine != "remoteLAN")
        return {
            "family": "haas-ja-v1.0-mlx" if is_mlx else "haas-ja-v1.0",
            "backend": "remote_lan" if engine == "remoteLAN" else "haas_mlx",
            "blocks_initial_prompt": True,
            "forces_vad": False,
            "max_vad_seconds": 30,
            "condition_on_previous_text": False,
            "no_repeat_ngram_size": None,
            "default_silence_padding_seconds": 0.0,
            "requires_trust_remote_code": False,
            "recommended_chunk_seconds": None,
            "min_chunk_seconds": None,
            "max_chunk_seconds": None,
            "repetition_penalty": None,
            "do_sample": False,
            "supports_diarization": False,
            "is_linux_cuda_only": is_official_cuda and engine != "remoteLAN",
        }

    if "moss-transcribe-diarize" in lower or "moss_transcribe_diarize" in lower:
        return {
            "family": "moss-transcribe-diarize-ja-anime",
            "backend": "remote_lan" if engine == "remoteLAN" else "moss_diarize_hf",
            "blocks_initial_prompt": False,
            "forces_vad": False,
            "max_vad_seconds": 180,
            "condition_on_previous_text": False,
            "no_repeat_ngram_size": None,
            "default_silence_padding_seconds": 0.0,
            "requires_trust_remote_code": True,
            "recommended_chunk_seconds": 120,
            "min_chunk_seconds": 60,
            "max_chunk_seconds": 180,
            "repetition_penalty": 1.10,
            "do_sample": False,
            "supports_diarization": True,
            "is_linux_cuda_only": False,
        }

    backend_map = {
        "mlxWhisper": "mlx_whisper",
        "whisperCpp": "whisper_cpp",
        "fasterWhisper": "faster_whisper",
        "cloudSTT": "gemini_transcribe",
        "remoteLAN": "remote_lan",
    }
    return {
        "family": "whisper-large-v3-turbo" if "whisper-large-v3-turbo" in lower else "generic-asr",
        "backend": backend_map.get(engine, "mlx_whisper"),
        "blocks_initial_prompt": False,
        "forces_vad": False,
        "max_vad_seconds": 30,
        "condition_on_previous_text": False,
        "no_repeat_ngram_size": None,
        "default_silence_padding_seconds": 0.0,
        "requires_trust_remote_code": False,
        "recommended_chunk_seconds": None,
        "min_chunk_seconds": None,
        "max_chunk_seconds": None,
        "repetition_penalty": None,
        "do_sample": False,
        "supports_diarization": False,
        "is_linux_cuda_only": False,
    }


def sanitize_initial_prompt(prompt: str | None, model_id: str) -> str | None:
    """Hard guardrail: strips any initial_prompt / Show Glossary prompt to None for models that ban prompts."""
    if resolve_model_guardrails(model_id)["blocks_initial_prompt"]:
        return None
    cleaned = (prompt or "").strip()
    return cleaned or None


def normalize_moss_output_headers(text: str) -> str:
    """Normalizes known MOSS double-bracket speaker artifacts (e.g. `[[S01]]` -> `[S01]`)."""
    cleaned = _MOSS_DOUBLE_OPEN_RE.sub(r"[\1]", text or "")
    cleaned = _MOSS_DOUBLE_CLOSE_RE.sub(r"[\1]", cleaned)
    return cleaned


def parse_moss_transcript(
    raw_text: str,
    *,
    default_language: str = "jpn",
    offset_ms: int = 0,
) -> list[dict[str, Any]]:
    """Parses MOSS `[start][S01]text[end]` output (or JSON fallback) into canonical diarized segments."""
    stripped = (raw_text or "").strip()
    if not stripped:
        return []
    if stripped.startswith("{") or stripped.startswith("[") and not re.match(r"^\[\d", stripped):
        try:
            parsed_json = _parse_stt_json_response(stripped)
            return normalize_stt_segments(parsed_json, default_language=default_language, offset_ms=offset_ms)
        except Stage15ProviderError:
            pass

    normalized_text = normalize_moss_output_headers(stripped)
    matches = list(_MOSS_TURN_RE.finditer(normalized_text))
    raw_items: list[dict[str, Any]] = []
    for idx, m in enumerate(matches):
        start_tok, speaker_tok, body, end_tok = m.group(1), m.group(2), m.group(3), m.group(4)
        dialogue = " ".join(body.strip().split())
        if not dialogue:
            continue
        start_assume_sec = ":" not in start_tok
        start_ms = parse_timestamp_to_ms(start_tok, assume_seconds=start_assume_sec)
        if end_tok:
            end_assume_sec = ":" not in end_tok
            end_ms = parse_timestamp_to_ms(end_tok, assume_seconds=end_assume_sec)
        elif idx + 1 < len(matches):
            next_start = matches[idx + 1].group(1)
            end_ms = parse_timestamp_to_ms(next_start, assume_seconds=":" not in next_start)
        else:
            end_ms = start_ms + 2000
        raw_items.append(
            {
                "startMs": start_ms,
                "endMs": max(start_ms + 100, end_ms),
                "text": dialogue,
                "speakerLabel": speaker_tok,
            }
        )
    return normalize_stt_segments(raw_items, default_language=default_language, offset_ms=offset_ms)


def canonical_iso639_2(language: str) -> str:
    cleaned = (language or "").strip().lower()
    if not cleaned:
        return "jpn"
    if cleaned in ISO2_TO_ISO3:
        return ISO2_TO_ISO3[cleaned]
    prefix = cleaned.split("-")[0].split("_")[0]
    return ISO2_TO_ISO3.get(prefix, prefix[:3] or "und")


def whisper_iso639_1(language: str) -> str:
    iso3 = canonical_iso639_2(language)
    return ISO3_TO_WHISPER.get(iso3, iso3[:2])


def resolve_stt_model(engine: str, model: str, source_language: str) -> str:
    trimmed = (model or "").strip()
    if trimmed and trimmed.lower() != "auto":
        return trimmed
    if engine == "mlxWhisper":
        return (
            JAPANESE_DEFAULT_MLX_MODEL
            if whisper_iso639_1(source_language) == "ja"
            else MULTILINGUAL_FALLBACK_MLX_MODEL
        )
    if engine == "cloudSTT":
        return DEFAULT_CLOUD_STT_MODEL
    if engine == "fasterWhisper":
        return "large-v3-turbo"
    if engine == "whisperCpp":
        return "ggml-large-v3-turbo.bin"
    return trimmed or DEFAULT_CLOUD_STT_MODEL


def parse_timestamp_to_ms(value: Any, *, assume_seconds: bool = False) -> int:
    """Parses millisecond ints, float seconds, or `HH:MM:SS.mmm` / `MM:SS.mmm` strings into integer ms."""
    if value is None:
        return 0
    if isinstance(value, bool):
        return 0
    if isinstance(value, int):
        return max(0, int(round(value * 1000)) if assume_seconds else value)
    if isinstance(value, float):
        if assume_seconds:
            return max(0, int(round(value * 1000.0)))
        return max(0, int(round(value)))
    raw = str(value).strip()
    if not raw:
        return 0
    clock_match = _TS_CLOCK_RE.match(raw)
    if clock_match:
        hours = int(clock_match.group(1) or 0)
        minutes = int(clock_match.group(2))
        seconds = int(clock_match.group(3))
        frac = clock_match.group(4) or "0"
        millis = int(frac.ljust(3, "0")[:3])
        return max(0, ((hours * 3600 + minutes * 60 + seconds) * 1000) + millis)
    try:
        num = float(raw)
        return max(0, int(round(num * 1000.0)) if assume_seconds else int(round(num)))
    except ValueError:
        return 0


def normalize_stt_segments(
    raw_items: list[dict[str, Any]],
    *,
    default_language: str = "jpn",
    offset_ms: int = 0,
) -> list[dict[str, Any]]:
    """Normalizes segments from mlx-whisper, whisper.cpp, faster-whisper, Gemini, or OpenAI verbose_json
    into the canonical Multi Lock-on System `STTSegment` schema."""
    canon_lang = canonical_iso639_2(default_language)
    normalized: list[dict[str, Any]] = []

    for item in raw_items:
        if not isinstance(item, dict):
            continue
        text = str(item.get("text") or "").strip()
        if not text:
            continue

        # Support every common timestamp convention cleanly:
        # 1) Canonical ms keys (`startMs`/`endMs`, `start_ms`/`end_ms`)
        # 2) whisper.cpp `offsets: {"from": ms, "to": ms}`
        # 3) Whisper/OpenAI float seconds (`start`/`end`) or clock strings (`timestamps`)
        if "startMs" in item or "endMs" in item:
            start_ms = parse_timestamp_to_ms(item.get("startMs"), assume_seconds=False)
            end_ms = parse_timestamp_to_ms(item.get("endMs"), assume_seconds=False)
        elif "start_ms" in item or "end_ms" in item:
            start_ms = parse_timestamp_to_ms(item.get("start_ms"), assume_seconds=False)
            end_ms = parse_timestamp_to_ms(item.get("end_ms"), assume_seconds=False)
        elif isinstance(item.get("offsets"), dict):
            offsets = item["offsets"]
            start_ms = parse_timestamp_to_ms(offsets.get("from"), assume_seconds=False)
            end_ms = parse_timestamp_to_ms(offsets.get("to"), assume_seconds=False)
        elif "start" in item or "end" in item:
            start_ms = parse_timestamp_to_ms(item.get("start"), assume_seconds=True)
            end_ms = parse_timestamp_to_ms(item.get("end"), assume_seconds=True)
        elif isinstance(item.get("timestamps"), dict):
            ts = item["timestamps"]
            start_ms = parse_timestamp_to_ms(ts.get("from"), assume_seconds=False)
            end_ms = parse_timestamp_to_ms(ts.get("to"), assume_seconds=False)
        else:
            start_ms = 0
            end_ms = 0

        start_ms = max(0, start_ms + offset_ms)
        end_ms = max(start_ms, end_ms + offset_ms)

        seg_lang = canonical_iso639_2(str(item.get("language") or canon_lang))
        seg_id = str(item.get("id") or "").strip()
        try:
            uuid.UUID(seg_id)
        except ValueError:
            seg_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"mlos-stt:{start_ms}:{end_ms}:{text}"))

        raw_words = item.get("words")
        norm_words: list[dict[str, Any]] | None = None
        if isinstance(raw_words, list) and raw_words:
            parsed_words: list[dict[str, Any]] = []
            for w in raw_words:
                if not isinstance(w, dict):
                    continue
                word_text = str(w.get("word") or w.get("text") or "").strip()
                if not word_text:
                    continue
                if "startMs" in w or "endMs" in w:
                    w_start = parse_timestamp_to_ms(w.get("startMs"), assume_seconds=False) + offset_ms
                    w_end = parse_timestamp_to_ms(w.get("endMs"), assume_seconds=False) + offset_ms
                elif "start_ms" in w or "end_ms" in w:
                    w_start = parse_timestamp_to_ms(w.get("start_ms"), assume_seconds=False) + offset_ms
                    w_end = parse_timestamp_to_ms(w.get("end_ms"), assume_seconds=False) + offset_ms
                else:
                    w_start = parse_timestamp_to_ms(w.get("start"), assume_seconds=True) + offset_ms
                    w_end = parse_timestamp_to_ms(w.get("end"), assume_seconds=True) + offset_ms
                entry: dict[str, Any] = {
                    "word": word_text,
                    "startMs": max(0, w_start),
                    "endMs": max(max(0, w_start), w_end),
                }
                conf = w.get("confidence", w.get("probability"))
                if isinstance(conf, (int, float)):
                    entry["confidence"] = max(0.0, min(1.0, float(conf)))
                parsed_words.append(entry)
            if parsed_words:
                norm_words = parsed_words

        record: dict[str, Any] = {
            "id": seg_id,
            "startMs": start_ms,
            "endMs": end_ms,
            "language": seg_lang,
            "text": text,
        }
        if norm_words is not None:
            record["words"] = norm_words
        speaker = str(item.get("speakerLabel") or item.get("speaker") or "").strip()
        if speaker:
            record["speakerLabel"] = speaker
        for opt_key in (
            "primaryDialogueText",
            "mossDialogueText",
            "reconciliationSource",
            "reconciliationNote",
        ):
            opt_val = item.get(opt_key)
            if isinstance(opt_val, str) and opt_val.strip():
                record[opt_key] = opt_val.strip()
        normalized.append(record)

    normalized.sort(key=lambda s: (s["startMs"], s["endMs"]))
    return normalized


def split_wav_chunks(
    wav_path: Path,
    chunks_dir: Path,
    *,
    chunk_duration_seconds: int = 300,
    overlap_seconds: int = 5,
) -> list[AudioChunkSpec]:
    """Splits a PCM WAV file sample-accurately into overlapping chunks with zero timestamp drift."""
    chunk_sec = max(10, int(chunk_duration_seconds))
    overlap_sec = max(0, min(int(overlap_seconds), chunk_sec // 4))

    with wave.open(str(wav_path), "rb") as wf:
        n_channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        framerate = wf.getframerate()
        total_frames = wf.getnframes()

        if framerate <= 0 or total_frames <= 0:
            return []

        chunk_frames = chunk_sec * framerate
        step_frames = max(1, (chunk_sec - overlap_sec) * framerate)

        if total_frames <= chunk_frames:
            duration_ms = int(round((total_frames * 1000.0) / framerate))
            return [
                AudioChunkSpec(
                    chunk_index=0,
                    start_offset_ms=0,
                    end_offset_ms=duration_ms,
                    path=str(wav_path),
                )
            ]

        chunks_dir.mkdir(parents=True, exist_ok=True)
        specs: list[AudioChunkSpec] = []
        start_frame = 0
        chunk_idx = 0

        while start_frame < total_frames:
            end_frame = min(total_frames, start_frame + chunk_frames)
            wf.setpos(start_frame)
            pcm_bytes = wf.readframes(end_frame - start_frame)

            out_file = chunks_dir / f"chunk_{chunk_idx + 1:03d}.wav"
            with wave.open(str(out_file), "wb") as out_wf:
                out_wf.setnchannels(n_channels)
                out_wf.setsampwidth(sampwidth)
                out_wf.setframerate(framerate)
                out_wf.writeframes(pcm_bytes)

            start_ms = int(round((start_frame * 1000.0) / framerate))
            end_ms = int(round((end_frame * 1000.0) / framerate))
            specs.append(
                AudioChunkSpec(
                    chunk_index=chunk_idx,
                    start_offset_ms=start_ms,
                    end_offset_ms=end_ms,
                    path=str(out_file),
                )
            )
            if end_frame >= total_frames:
                break
            start_frame += step_frames
            chunk_idx += 1

        return specs


def merge_chunk_segments(
    chunk_results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]],
    *,
    overlap_seconds: int = 5,
) -> list[dict[str, Any]]:
    """Merges chunk-offset STT segments across overlapping windows without duplicate lines or drift."""
    merged: list[dict[str, Any]] = []
    overlap_ms = max(0, overlap_seconds * 1000)

    for idx, (spec, segs) in enumerate(chunk_results):
        prev_end = chunk_results[idx - 1][0].end_offset_ms if idx > 0 else 0
        next_start = chunk_results[idx + 1][0].start_offset_ms if idx + 1 < len(chunk_results) else None

        lower_cut = (spec.start_offset_ms + prev_end) // 2 if idx > 0 and prev_end > spec.start_offset_ms else None
        upper_cut = (next_start + spec.end_offset_ms) // 2 if next_start is not None and spec.end_offset_ms > next_start else None

        for seg in segs:
            mid = (seg["startMs"] + seg["endMs"]) // 2
            if lower_cut is not None and mid < lower_cut:
                continue
            if upper_cut is not None and mid >= upper_cut:
                continue

            # Guard against near-duplicate segments straddling the exact midpoint cutoff
            if merged and overlap_ms > 0:
                prev = merged[-1]
                close_in_time = abs(seg["startMs"] - prev["startMs"]) <= 1500 or seg["startMs"] < prev["endMs"]
                if close_in_time:
                    sim = SequenceMatcher(None, prev["text"], seg["text"]).ratio()
                    if sim >= 0.78:
                        if len(seg["text"]) > len(prev["text"]):
                            merged[-1] = seg
                        continue
            merged.append(seg)

    merged.sort(key=lambda s: (s["startMs"], s["endMs"]))
    return merged


def _strip_json_fences(raw_text: str) -> str:
    cleaned = raw_text.strip()
    m = _JSON_FENCE_RE.match(cleaned)
    return m.group(1).strip() if m else cleaned


def _parse_stt_json_response(raw_text: str) -> list[dict[str, Any]]:
    cleaned = _strip_json_fences(raw_text)
    if not cleaned:
        return []
    try:
        parsed = json.loads(cleaned)
    except json.JSONDecodeError as exc:
        raise Stage15ProviderError(f"STT response was not valid JSON: {exc}") from exc

    if isinstance(parsed, list):
        return [item for item in parsed if isinstance(item, dict)]
    if isinstance(parsed, dict):
        for key in ("segments", "transcription", "cues"):
            val = parsed.get(key)
            if isinstance(val, list):
                return [item for item in val if isinstance(item, dict)]
        if "text" in parsed and isinstance(parsed["text"], str) and parsed["text"].strip():
            return [{"start": 0.0, "end": float(parsed.get("duration") or 0.0), "text": parsed["text"]}]
    raise Stage15ProviderError("STT JSON response missing 'segments' array.")


def build_gemini_transcribe_prompt(source_language: str, glossary: list[dict[str, Any]]) -> str:
    canon = canonical_iso639_2(source_language)
    lines = [
        f"Transcribe all spoken dialogue in this audio clip verbatim in its original language ({canon}).",
        "Return ONLY strict JSON matching:",
        '{"segments": [{"start_ms": 0, "end_ms": 2400, "text": "..."}]}',
        "Rules:",
        "- Timestamps start_ms and end_ms must be integer milliseconds relative to the start of THIS audio clip.",
        "- Keep natural sentence/clause segments (1–6 seconds each) and omit pure silence or music-only passages.",
        "- Never translate into another language; transcribe spoken words accurately.",
    ]
    if glossary:
        lines.append("")
        lines.append("SHOW GLOSSARY (prefer these exact spellings/readings for proper nouns):")
        for g in glossary:
            term = str(g.get("term") or "").strip()
            reading = str(g.get("reading") or "").strip()
            if term:
                lines.append(f"- {term}" + (f" ({reading})" if reading else ""))
    return "\n".join(lines)


def segment_audio_with_vad(
    wav_path: Path,
    out_dir: Path,
    *,
    max_segment_seconds: int = 28,
    silence_padding_seconds: float = 0.0,
    energy_threshold: float = 0.012,
    min_silence_ms: int = 350,
) -> list[AudioChunkSpec]:
    """Pre-segments 16 kHz mono WAV into speech utterances strictly `<= max_segment_seconds`
    using Silero VAD when available or deterministic PCM RMS energy VAD otherwise.
    Optionally pads each utterance with `silence_padding_seconds` of zero PCM while tracking
    `pad_ms` so downstream segment timestamps map back cleanly with zero drift."""
    import numpy as np

    max_sec = max(5, int(max_segment_seconds))
    pad_sec = max(0.0, float(silence_padding_seconds))

    with wave.open(str(wav_path), "rb") as wf:
        n_channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        framerate = wf.getframerate()
        total_frames = wf.getnframes()
        if framerate <= 0 or total_frames <= 0:
            return []
        raw_pcm = wf.readframes(total_frames)

    if sampwidth != 2:
        # Non-16-bit fallback: deterministic fixed window slicing <= max_sec
        return split_wav_chunks(wav_path, out_dir, chunk_duration_seconds=max_sec, overlap_seconds=0)

    samples = np.frombuffer(raw_pcm, dtype=np.int16)
    if n_channels > 1:
        samples = samples.reshape(-1, n_channels).mean(axis=1).astype(np.int16)
    float_samples = samples.astype(np.float32) / 32768.0
    total_samples = len(samples)

    spans_samples: list[tuple[int, int]] = []
    # Optional Silero VAD fast path when installed in the worker venv
    try:
        from silero_vad import get_speech_timestamps, load_silero_vad  # type: ignore[import-not-found]
        import torch  # type: ignore[import-not-found]

        vad_model = load_silero_vad()
        ts_list = get_speech_timestamps(
            torch.from_numpy(float_samples),
            vad_model,
            sampling_rate=framerate,
            max_speech_duration_s=max_sec,
            min_silence_duration_ms=min_silence_ms,
        )
        for ts in ts_list:
            s = max(0, int(ts["start"]))
            e = min(total_samples, int(ts["end"]))
            if e > s:
                spans_samples.append((s, e))
    except Exception:
        # Pure-Python deterministic RMS energy VAD (30 ms frames)
        frame_len = max(1, int(round(framerate * 0.03)))
        min_silence_frames = max(1, int(round(min_silence_ms / 30.0)))
        n_frames = (total_samples + frame_len - 1) // frame_len
        voiced = [False] * n_frames
        for fi in range(n_frames):
            seg = float_samples[fi * frame_len : min(total_samples, (fi + 1) * frame_len)]
            if seg.size > 0 and float(np.sqrt(np.mean(seg * seg))) >= energy_threshold:
                voiced[fi] = True

        # Bridge short internal pauses (< min_silence_frames)
        in_speech = False
        seg_start = 0
        silent_run = 0
        for fi, is_v in enumerate(voiced):
            if is_v:
                if not in_speech:
                    in_speech = True
                    seg_start = fi
                silent_run = 0
            elif in_speech:
                silent_run += 1
                if silent_run >= min_silence_frames:
                    seg_end = fi - silent_run + 1
                    spans_samples.append((seg_start * frame_len, min(total_samples, seg_end * frame_len)))
                    in_speech = False
                    silent_run = 0
        if in_speech:
            spans_samples.append((seg_start * frame_len, total_samples))

    if not spans_samples:
        spans_samples = [(0, total_samples)]

    # Hard cap every utterance strictly <= max_sec (splitting at lowest-energy frame near limit)
    max_samples = max_sec * framerate
    capped_spans: list[tuple[int, int]] = []
    for start_s, end_s in spans_samples:
        cur = start_s
        while end_s - cur > max_samples:
            window_end = cur + max_samples
            # Look back up to 2 s for the quietest split point
            search_start = max(cur + framerate, window_end - 2 * framerate)
            step = max(1, int(round(framerate * 0.05)))
            best_pos = window_end
            best_rms = float("inf")
            for pos in range(search_start, window_end, step):
                chunk = float_samples[pos : min(end_s, pos + step)]
                if chunk.size > 0:
                    rms = float(np.sqrt(np.mean(chunk * chunk)))
                    if rms < best_rms:
                        best_rms = rms
                        best_pos = pos
            capped_spans.append((cur, best_pos))
            cur = best_pos
        if end_s > cur:
            capped_spans.append((cur, end_s))

    out_dir.mkdir(parents=True, exist_ok=True)
    pad_samples = int(round(pad_sec * framerate))
    pad_ms = int(round((pad_samples * 1000.0) / framerate))
    zero_pad = np.zeros(pad_samples, dtype=np.int16) if pad_samples > 0 else None

    specs: list[AudioChunkSpec] = []
    for idx, (s, e) in enumerate(capped_spans):
        slice_pcm = samples[s:e]
        if zero_pad is not None:
            slice_pcm = np.concatenate([zero_pad, slice_pcm, zero_pad])
        seg_file = out_dir / f"vad_{idx + 1:04d}.wav"
        with wave.open(str(seg_file), "wb") as out_wf:
            out_wf.setnchannels(1)
            out_wf.setsampwidth(2)
            out_wf.setframerate(framerate)
            out_wf.writeframes(slice_pcm.tobytes())
        start_ms = int(round((s * 1000.0) / framerate))
        end_ms = int(round((e * 1000.0) / framerate))
        specs.append(
            AudioChunkSpec(
                chunk_index=idx,
                start_offset_ms=start_ms,
                end_offset_ms=end_ms,
                path=str(seg_file),
                pad_ms=pad_ms,
            )
        )
    return specs


def _call_mlx_whisper(
    wav_path: str,
    *,
    model: str,
    source_language: str,
    initial_prompt: str | None = None,
) -> list[dict[str, Any]]:
    try:
        import mlx_whisper  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            "mlx-whisper is not installed. Install the Audio STT extra in Settings > Dependencies."
        ) from exc

    guardrails = resolve_model_guardrails(model, "mlxWhisper")
    safe_prompt = sanitize_initial_prompt(initial_prompt, model)
    if guardrails["blocks_initial_prompt"]:
        assert safe_prompt is None, f"initial_prompt must be None for {model}"

    whisper_lang = whisper_iso639_1(source_language)
    kwargs: dict[str, Any] = {
        "path_or_hf_repo": model,
        "language": whisper_lang,
        "condition_on_previous_text": False,
        "word_timestamps": True,
    }
    if safe_prompt:
        kwargs["initial_prompt"] = safe_prompt
    try:
        result = mlx_whisper.transcribe(wav_path, **kwargs)
    except TypeError:
        kwargs.pop("word_timestamps", None)
        kwargs.pop("initial_prompt", None)
        result = mlx_whisper.transcribe(wav_path, **kwargs)
    if isinstance(result, dict):
        return list(result.get("segments") or [])
    return []


def _call_transformers_whisper(
    wav_path: str,
    *,
    model: str,
    source_language: str,
    output_dir: Path,
    initial_prompt: str | None = None,
    silence_padding_seconds: float | None = None,
) -> list[dict[str, Any]]:
    """Runs Hugging Face Transformers Whisper models on Apple Silicon MPS/CPU with hard guardrails:
    - `kotoba-tech/kotoba-whisper-v2.2`: forced `ja`, VAD chunking, optional 0.5 s silence padding, pyannote disabled.
    - `litagin/anime-whisper`: HARD BLOCK on `initial_prompt`, forced VAD <= 28 s, `condition_on_previous_text=False`,
      and `no_repeat_ngram_size=5`."""
    guardrails = resolve_model_guardrails(model, "mlxWhisper")
    safe_prompt = sanitize_initial_prompt(initial_prompt, model)
    if guardrails["blocks_initial_prompt"]:
        assert safe_prompt is None, f"Hard guardrail violation: initial_prompt must be None for {model}"

    try:
        import torch  # type: ignore[import-not-found]
        from transformers import AutoModelForSpeechSeq2Seq, AutoProcessor, pipeline  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            f"Model '{model}' requires transformers + torch + accelerate. "
            "Run `uv sync --extra audio --extra audio-hf` inside the worker environment."
        ) from exc

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    torch_dtype = torch.float16 if device == "mps" else torch.float32
    whisper_lang = "ja" if guardrails["family"] in {"kotoba-whisper-v2.2", "anime-whisper"} else whisper_iso639_1(source_language)

    vad_pad = (
        float(silence_padding_seconds)
        if silence_padding_seconds is not None
        else float(guardrails["default_silence_padding_seconds"] or 0.0)
    )
    vad_specs = segment_audio_with_vad(
        Path(wav_path),
        output_dir / "vad_segments",
        max_segment_seconds=int(guardrails["max_vad_seconds"]),
        silence_padding_seconds=vad_pad,
    )

    processor = AutoProcessor.from_pretrained(model)
    hf_model = AutoModelForSpeechSeq2Seq.from_pretrained(model, torch_dtype=torch_dtype)
    hf_model.to(device)
    asr = pipeline(
        "automatic-speech-recognition",
        model=hf_model,
        tokenizer=processor.tokenizer,
        feature_extractor=processor.feature_extractor,
        torch_dtype=torch_dtype,
        device=device,
    )

    generate_kwargs: dict[str, Any] = {
        "language": whisper_lang,
        "task": "transcribe",
        "condition_on_previous_text": False,
    }
    if guardrails["no_repeat_ngram_size"] is not None:
        generate_kwargs["no_repeat_ngram_size"] = int(guardrails["no_repeat_ngram_size"])
    if safe_prompt is not None and not guardrails["blocks_initial_prompt"]:
        prompt_ids = processor.get_prompt_ids(safe_prompt, return_tensors="pt")
        generate_kwargs["prompt_ids"] = prompt_ids.to(device)

    items: list[dict[str, Any]] = []
    for seg_spec in vad_specs:
        out = asr(seg_spec.path, generate_kwargs=generate_kwargs, return_timestamps=True)
        chunks_out = out.get("chunks") if isinstance(out, dict) else None
        if isinstance(chunks_out, list) and chunks_out:
            for ch in chunks_out:
                text = str(ch.get("text") or "").strip()
                if not text:
                    continue
                ts = ch.get("timestamp") or (0.0, None)
                rel_start_ms = max(0, int(round((float(ts[0] or 0.0)) * 1000.0)) - seg_spec.pad_ms)
                raw_end = ts[1]
                if raw_end is None:
                    rel_end_ms = max(rel_start_ms + 200, seg_spec.end_offset_ms - seg_spec.start_offset_ms)
                else:
                    rel_end_ms = max(rel_start_ms + 100, int(round(float(raw_end) * 1000.0)) - seg_spec.pad_ms)
                items.append(
                    {
                        "startMs": seg_spec.start_offset_ms + rel_start_ms,
                        "endMs": min(seg_spec.end_offset_ms, seg_spec.start_offset_ms + rel_end_ms),
                        "text": text,
                    }
                )
        elif isinstance(out, dict) and str(out.get("text") or "").strip():
            items.append(
                {
                    "startMs": seg_spec.start_offset_ms,
                    "endMs": seg_spec.end_offset_ms,
                    "text": str(out["text"]).strip(),
                }
            )
    return items


def _call_qwen3_asr_hf(
    wav_path: str,
    *,
    model: str,
    source_language: str,
    output_dir: Path,
) -> list[dict[str, Any]]:
    """Loads `jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf` natively via transformers + accelerate on MPS/CPU
    with forced VAD pre-segmentation <= 28 s."""
    guardrails = resolve_model_guardrails(model, "mlxWhisper")
    try:
        import torch  # type: ignore[import-not-found]
        from transformers import AutoModelForSpeechSeq2Seq, AutoProcessor, pipeline  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            f"Qwen3-ASR model '{model}' requires transformers + accelerate + torch. "
            "Run `uv sync --extra audio --extra audio-hf` inside the worker environment."
        ) from exc

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    torch_dtype = torch.float16 if device == "mps" else torch.float32
    vad_specs = segment_audio_with_vad(
        Path(wav_path),
        output_dir / "vad_segments_qwen3",
        max_segment_seconds=int(guardrails["max_vad_seconds"]),
        silence_padding_seconds=0.0,
    )

    processor = AutoProcessor.from_pretrained(model, trust_remote_code=True)
    hf_model = AutoModelForSpeechSeq2Seq.from_pretrained(
        model,
        torch_dtype=torch_dtype,
        trust_remote_code=True,
    )
    hf_model.to(device)
    asr = pipeline(
        "automatic-speech-recognition",
        model=hf_model,
        tokenizer=getattr(processor, "tokenizer", None),
        feature_extractor=getattr(processor, "feature_extractor", None),
        torch_dtype=torch_dtype,
        device=device,
    )

    items: list[dict[str, Any]] = []
    for seg_spec in vad_specs:
        out = asr(seg_spec.path)
        text = str(out.get("text") if isinstance(out, dict) else out or "").strip()
        if text:
            items.append(
                {
                    "startMs": seg_spec.start_offset_ms,
                    "endMs": seg_spec.end_offset_ms,
                    "text": text,
                }
            )
    return items


def _call_haas_mlx(wav_path: str, *, model: str, source_language: str) -> list[dict[str, Any]]:
    """Runs Apple Silicon `haas-mlx` (`mrjnzzz/Haas-ja-v1.0-mlx`).
    Explicitly refuses Linux/CUDA-only `third-intelligence/Haas-ja-v1.0` locally on macOS and
    NEVER imports CUDA-only `flash_linear_attention` / `Haas-ASR`."""
    guardrails = resolve_model_guardrails(model, "mlxWhisper")
    if guardrails["is_linux_cuda_only"]:
        raise Stage15ProviderError(
            f"{model} requires Linux/CUDA (flash-linear-attention) and cannot run locally on macOS. "
            f"Use {HAAS_MLX_REPO} via haas-mlx locally, or configure a Linux/CUDA Remote LAN Server."
        )
    try:
        import haas_mlx  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            "haas-mlx is not installed. Run `uv sync --extra audio-haas` inside the worker environment "
            f"to run {model} on Apple Silicon."
        ) from exc

    transcribe_fn = getattr(haas_mlx, "transcribe", None)
    if transcribe_fn is None:
        raise Stage15ProviderError("Installed haas_mlx module does not expose a transcribe() entrypoint.")
    result = transcribe_fn(wav_path, model=model)
    if isinstance(result, dict):
        if isinstance(result.get("segments"), list):
            return list(result["segments"])
        text = str(result.get("text") or "").strip()
        return [{"start": 0.0, "end": float(result.get("duration") or 0.0), "text": text}] if text else []
    if isinstance(result, list):
        return [item for item in result if isinstance(item, dict)]
    text = str(result or "").strip()
    return [{"start": 0.0, "end": 0.0, "text": text}] if text else []


def _call_moss_diarize_hf(
    wav_path: str,
    *,
    model: str,
    source_language: str,
) -> list[dict[str, Any]]:
    """Runs `jaykwok/MOSS-Transcribe-Diarize-JA-Anime` locally with mandatory model-card guardrails:
    `trust_remote_code=True`, greedy decoding (`do_sample=False`), `repetition_penalty=1.10`, and
    double-bracket speaker header normalization (`[[S01]]` -> `[S01]`)."""
    try:
        import torch  # type: ignore[import-not-found]
        from transformers import AutoModelForCausalLM, AutoProcessor  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            f"MOSS Diarize model '{model}' requires transformers + accelerate + torch. "
            "Run `uv sync --extra audio --extra audio-hf` inside the worker environment."
        ) from exc

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    torch_dtype = torch.float16 if device == "mps" else torch.float32
    processor = AutoProcessor.from_pretrained(model, trust_remote_code=True)
    hf_model = AutoModelForCausalLM.from_pretrained(
        model,
        torch_dtype=torch_dtype,
        trust_remote_code=True,
    )
    hf_model.to(device)
    hf_model.eval()

    inputs = processor(audio=wav_path, return_tensors="pt")
    inputs = {k: (v.to(device) if hasattr(v, "to") else v) for k, v in inputs.items()}
    with torch.no_grad():
        generated = hf_model.generate(
            **inputs,
            do_sample=False,
            repetition_penalty=1.10,
            max_new_tokens=2048,
        )
    decoded = processor.batch_decode(generated, skip_special_tokens=True)[0]
    return parse_moss_transcript(decoded, default_language=canonical_iso639_2(source_language), offset_ms=0)


def _call_faster_whisper(wav_path: str, *, model: str, source_language: str) -> list[dict[str, Any]]:
    try:
        from faster_whisper import WhisperModel  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            "faster-whisper is not installed in the Python worker environment."
        ) from exc

    whisper_lang = whisper_iso639_1(source_language)
    wm = WhisperModel(model, device="cpu", compute_type="int8")
    segments_iter, _info = wm.transcribe(wav_path, language=whisper_lang, vad_filter=True, word_timestamps=True)
    items: list[dict[str, Any]] = []
    for seg in segments_iter:
        words = None
        if getattr(seg, "words", None):
            words = [
                {
                    "word": getattr(w, "word", ""),
                    "start": getattr(w, "start", 0.0),
                    "end": getattr(w, "end", 0.0),
                    "probability": getattr(w, "probability", None),
                }
                for w in seg.words
            ]
        items.append(
            {
                "start": getattr(seg, "start", 0.0),
                "end": getattr(seg, "end", 0.0),
                "text": getattr(seg, "text", ""),
                "words": words,
            }
        )
    return items


def _call_whisper_cpp(wav_path: str, *, model: str, source_language: str, output_dir: Path) -> list[dict[str, Any]]:
    binary = shutil.which("whisper-cli") or shutil.which("whisper-cpp")
    if not binary:
        raise Stage15ProviderError("whisper-cli / whisper-cpp was not found on PATH.")
    out_prefix = output_dir / "whisper_cpp_out"
    cmd = [
        binary,
        "-m",
        model,
        "-f",
        wav_path,
        "-l",
        whisper_iso639_1(source_language),
        "-oj",
        "-of",
        str(out_prefix),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        raise Stage15ProviderError(f"whisper.cpp failed ({proc.returncode}): {proc.stderr.strip()}")
    json_path = Path(f"{out_prefix}.json")
    if not json_path.is_file():
        raise Stage15ProviderError("whisper.cpp exited cleanly but did not write JSON output.")
    parsed = json.loads(json_path.read_text(encoding="utf-8"))
    return list(parsed.get("transcription") or [])


def _call_gemini_stt_chunk(
    chunk_path: str,
    *,
    model: str,
    source_language: str,
    glossary: list[dict[str, Any]],
    role: str = "PRIMARY",
    base_url: str | None = None,
) -> str:
    api_key = resolve_api_key("gemini", base_url, role)
    if not api_key:
        raise Stage15ProviderError("Missing Gemini credential for this endpoint.")

    from google.genai import types

    client = gemini_client(api_key)
    prompt = build_gemini_transcribe_prompt(source_language, glossary)
    audio_bytes = Path(chunk_path).read_bytes()
    parts = [
        types.Part.from_bytes(data=audio_bytes, mime_type="audio/wav"),
        types.Part.from_text(text=prompt),
    ]
    config = types.GenerateContentConfig(
        response_mime_type="application/json",
        temperature=0.0,
    )
    response = client.models.generate_content(model=model, contents=parts, config=config)
    return response.text or ""


def _call_openai_compatible_stt(
    audio_path: str,
    *,
    model: str,
    source_language: str,
    base_url: str | None,
    api_key: str,
    glossary: list[dict[str, Any]],
) -> str:
    import httpx

    cleaned_base = validate_base_url(base_url or "https://api.openai.com/v1")
    if cleaned_base.endswith("/audio/transcriptions"):
        endpoint = cleaned_base
    elif cleaned_base.endswith("/v1"):
        endpoint = f"{cleaned_base}/audio/transcriptions"
    else:
        endpoint = f"{cleaned_base}/v1/audio/transcriptions"

    headers: dict[str, str] = {}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"

    prompt_terms = ", ".join(str(g.get("term") or "").strip() for g in glossary if str(g.get("term") or "").strip())
    safe_prompt = sanitize_initial_prompt(prompt_terms[:800] if prompt_terms else None, model)
    data: list[tuple[str, str]] = [
        ("model", model),
        ("language", whisper_iso639_1(source_language)),
        ("response_format", "verbose_json"),
        ("timestamp_granularities[]", "segment"),
        ("timestamp_granularities[]", "word"),
    ]
    if safe_prompt:
        data.append(("prompt", safe_prompt))

    with open(audio_path, "rb") as audio_file:
        files = {"file": (Path(audio_path).name, audio_file, "audio/wav")}
        resp = httpx.post(endpoint, headers=headers, data=data, files=files, timeout=300.0)
        if resp.status_code == 429:
            from multi_lock_on_system_worker.rate_limit import RateLimitError

            retry_hdr = resp.headers.get("Retry-After")
            retry_s = float(retry_hdr) if retry_hdr and retry_hdr.replace(".", "", 1).isdigit() else None
            raise RateLimitError(resp.text or "429 Too Many Requests", status_code=429, retry_after_seconds=retry_s)
        resp.raise_for_status()
        return resp.text


def _atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def _invoke_tie_breaker_llm(
    divergent_turns: list[dict[str, Any]],
    *,
    glossary: list[dict[str, Any]],
    engine: str,
    model: str,
    base_url: str | None,
    mock_response: str | None = None,
    custom_call: Callable[[str], str] | None = None,
) -> dict[str, tuple[str, str]]:
    """Single-shot LLM tie-breaker resolving ONLY ambiguous divergent Primary vs. MOSS turns."""
    if not divergent_turns:
        return {}
    prompt = build_tie_breaker_prompt(divergent_turns, glossary=glossary)
    if mock_response is not None:
        return parse_tie_breaker_response(mock_response)
    if custom_call is not None:
        return parse_tie_breaker_response(custom_call(prompt))

    from multi_lock_on_system_worker.stage25_enrich import (
        _call_gemini_text,
        _call_local_mlx_or_ollama,
        _call_openai_compatible_chat,
    )

    if engine == "remoteLAN":
        if not base_url:
            return {}
        raw = _call_openai_compatible_chat(
            prompt,
            model=model,
            base_url=base_url,
            api_key=resolve_api_key("remoteLAN", base_url, "TIE_BREAKER"),
            temperature=0.0,
        )
        return parse_tie_breaker_response(raw)

    if engine == "localLLM":
        raw = _call_local_mlx_or_ollama(
            prompt,
            model=model,
            base_url=base_url,
            temperature=0.0,
        )
        return parse_tie_breaker_response(raw)

    # Cloud LLM default (Gemini or OpenAI-compatible)
    if (model or "").lower().startswith("gemini") or not model:
        raw = _call_gemini_text(
            prompt,
            model=model or "gemini-4-hydrogen",
            role="TIE_BREAKER", base_url=base_url,
            temperature=0.0,
        )
        return parse_tie_breaker_response(raw)

    api_key = resolve_api_key("openai", base_url, "TIE_BREAKER")
    if not api_key:
        return {}
    raw = _call_openai_compatible_chat(
        prompt,
        model=model,
        base_url=base_url or "https://api.openai.com/v1",
        api_key=api_key,
        temperature=0.0,
    )
    return parse_tie_breaker_response(raw)


def run_stage15_stt(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    provider_call: Callable[[AudioChunkSpec, str, str], Any] | None = None,
    moss_provider_call: Callable[[AudioChunkSpec, str], Any] | None = None,
    tie_breaker_call: Callable[[str], str] | None = None,
    sleep_fn: Callable[[float], None] | None = None,
) -> dict[str, Any]:
    """Executes Stage 1.5 Audio Speech-to-Text across all supported engines with canonical output,
    chunked cloud checkpointing & rate-limit recovery, and explicit MLX Metal cache release."""
    engine = str(payload.get("engine") or "mlxWhisper")
    source_language = str(payload.get("sourceLanguage") or "jpn")
    canon_lang = canonical_iso639_2(source_language)
    model = resolve_stt_model(engine, str(payload.get("model") or ""), source_language)
    audio_wav_path = str(payload.get("audioWavPath") or "")
    output_dir = Path(str(payload.get("outputDir") or "/tmp/mlos-stage15"))
    base_url = optional_base_url(payload.get("baseURL"))
    glossary = list(payload.get("glossary") or [])
    chunk_seconds = int(payload.get("chunkDurationSeconds") or 300)
    overlap_seconds = int(payload.get("chunkOverlapSeconds") or 5)
    silence_padding_raw = payload.get("silencePaddingSeconds")
    silence_padding_seconds: float | None = float(silence_padding_raw) if silence_padding_raw is not None else None
    checkpoint_fp = str(payload.get("checkpointFingerprint") or "")
    max_wait_s = float(payload.get("maxRateLimitWaitSeconds") or 900.0)
    daily_action = str(payload.get("dailyQuotaAction") or "pause").lower()
    fallback_engine = payload.get("fallbackEngine")
    fallback_model = payload.get("fallbackModel")
    fallback_base_url = optional_base_url(payload.get("fallbackBaseURL"))
    mock_responses: list[str] | None = payload.get("mockChunkResponses")
    mock_iter = iter(mock_responses) if isinstance(mock_responses, list) else None
    enable_moss_second_pass = bool(payload.get("enableMossSecondPass"))
    moss_execution_mode = str(payload.get("mossExecutionMode") or "local_sequential")
    moss_model = str(payload.get("mossModel") or MOSS_DIARIZE_REPO)
    moss_base_url = optional_base_url(payload.get("mossBaseURL"))
    moss_reconciliation_mode = str(payload.get("mossReconciliationMode") or "auto_heuristics")
    tie_breaker_engine = str(payload.get("tieBreakerEngine") or "cloudLLM")
    tie_breaker_model = str(payload.get("tieBreakerModel") or "gemini-4-hydrogen")
    tie_breaker_base_url = optional_base_url(payload.get("tieBreakerBaseURL"))
    mock_moss_responses: list[str] | None = payload.get("mockMossChunkResponses")
    mock_tie_breaker_response: str | None = payload.get("mockTieBreakerResponse")

    if engine == "disabled":
        if on_progress:
            on_progress(1.0, 1, 1, "Stage 1.5 Audio STT disabled — skipped.")
        return {
            "segments": [],
            "provider": "disabled",
            "model": "",
            "language": canon_lang,
            "chunksProcessed": 0,
            "completedBatches": 0,
            "totalBatches": 0,
            "memoryReleased": False,
        }

    primary_guardrails = resolve_model_guardrails(model, engine)
    if primary_guardrails["is_linux_cuda_only"]:
        raise Stage15ProviderError(
            f"{model} requires Linux/CUDA (flash-linear-attention) and cannot run locally on macOS. "
            f"Switch to {HAAS_MLX_REPO} locally or select Engine: LAN / Remote Server."
        )

    if primary_guardrails["backend"] == "moss_diarize_hf":
        min_c = int(primary_guardrails["min_chunk_seconds"] or 60)
        max_c = int(primary_guardrails["max_chunk_seconds"] or 180)
        default_c = int(primary_guardrails["recommended_chunk_seconds"] or 120)
        chunk_seconds = max(min_c, min(max_c, chunk_seconds if min_c <= chunk_seconds <= max_c else default_c))

    wav_file = Path(audio_wav_path) if audio_wav_path else None
    is_chunked_mode = engine == "cloudSTT" or primary_guardrails["backend"] == "moss_diarize_hf"

    # Build chunk schedule (real WAV slicing when file exists, or virtual chunk list for offline mock tests).
    chunks: list[AudioChunkSpec]
    if wav_file is not None and wav_file.is_file():
        if is_chunked_mode:
            chunks = split_wav_chunks(
                wav_file,
                output_dir / "chunks",
                chunk_duration_seconds=chunk_seconds,
                overlap_seconds=overlap_seconds,
            )
        else:
            with wave.open(str(wav_file), "rb") as wf:
                dur_ms = int(round((wf.getnframes() * 1000.0) / max(1, wf.getframerate())))
            chunks = [AudioChunkSpec(chunk_index=0, start_offset_ms=0, end_offset_ms=dur_ms, path=str(wav_file))]
    elif mock_responses is not None or provider_call is not None:
        count = max(1, len(mock_responses)) if isinstance(mock_responses, list) and is_chunked_mode else 1
        step_ms = max(1000, (chunk_seconds - overlap_seconds) * 1000)
        chunks = [
            AudioChunkSpec(
                chunk_index=i,
                start_offset_ms=i * step_ms,
                end_offset_ms=i * step_ms + chunk_seconds * 1000,
                path=audio_wav_path or f"/tmp/virtual_chunk_{i + 1:03d}.wav",
            )
            for i in range(count)
        ]
    else:
        raise Stage15ProviderError(f"Audio WAV file not found at '{audio_wav_path}'.")

    if not chunks:
        return {
            "segments": [],
            "provider": engine,
            "model": model,
            "language": canon_lang,
            "chunksProcessed": 0,
            "completedBatches": 0,
            "totalBatches": 0,
            "memoryReleased": False,
        }

    checkpoint_store = BatchCheckpointStore(
        output_dir,
        stage="stage15_stt",
        fingerprint=checkpoint_fp or f"{engine}:{model}:{canon_lang}:{len(chunks)}",
        total_batches=len(chunks),
    )

    active_engine = engine
    active_model = model
    active_base_url = base_url
    active_role = "PRIMARY"
    memory_released = False
    used_local_accelerator = active_engine in LOCAL_MEMORY_HEAVY_ENGINES
    chunk_results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]] = []

    def _invoke_chunk(spec: AudioChunkSpec, cur_engine: str, cur_model: str, cur_base_url: str | None) -> list[dict[str, Any]]:
        if mock_iter is not None:
            try:
                raw = next(mock_iter)
            except StopIteration as exc:
                raise Stage15ProviderError("Exhausted mockChunkResponses.") from exc
            if resolve_model_guardrails(cur_model, cur_engine)["supports_diarization"]:
                return parse_moss_transcript(raw, default_language=canon_lang, offset_ms=spec.start_offset_ms)
            parsed = _parse_stt_json_response(raw)
            return normalize_stt_segments(parsed, default_language=canon_lang, offset_ms=spec.start_offset_ms)

        if provider_call is not None:
            raw_out = provider_call(spec, cur_engine, cur_model)
            if isinstance(raw_out, str):
                parsed = _parse_stt_json_response(raw_out)
            elif isinstance(raw_out, list):
                parsed = raw_out
            elif isinstance(raw_out, dict):
                parsed = list(raw_out.get("segments") or raw_out.get("transcription") or [])
            else:
                raise Stage15ProviderError(f"Unexpected STT provider output type: {type(raw_out).__name__}")
            return normalize_stt_segments(parsed, default_language=canon_lang, offset_ms=spec.start_offset_ms)

        if cur_engine == "mlxWhisper":
            cur_guardrails = resolve_model_guardrails(cur_model, cur_engine)
            if cur_guardrails["is_linux_cuda_only"]:
                raise Stage15ProviderError(
                    f"{cur_model} requires Linux/CUDA and cannot run locally on macOS. Use {HAAS_MLX_REPO} locally."
                )
            glossary_prompt_terms = ", ".join(
                str(g.get("term") or "").strip() for g in glossary if str(g.get("term") or "").strip()
            )
            safe_prompt = sanitize_initial_prompt(glossary_prompt_terms[:800] if glossary_prompt_terms else None, cur_model)
            backend = cur_guardrails["backend"]
            if backend == "transformers_whisper":
                raw_items = _call_transformers_whisper(
                    spec.path,
                    model=cur_model,
                    source_language=source_language,
                    output_dir=output_dir,
                    initial_prompt=safe_prompt,
                    silence_padding_seconds=silence_padding_seconds,
                )
            elif backend == "qwen3_asr_hf":
                raw_items = _call_qwen3_asr_hf(
                    spec.path,
                    model=cur_model,
                    source_language=source_language,
                    output_dir=output_dir,
                )
            elif backend == "haas_mlx":
                raw_items = _call_haas_mlx(
                    spec.path,
                    model=cur_model,
                    source_language=source_language,
                )
            elif backend == "moss_diarize_hf":
                raw_items = _call_moss_diarize_hf(
                    spec.path,
                    model=cur_model,
                    source_language=source_language,
                )
            else:
                raw_items = _call_mlx_whisper(
                    spec.path,
                    model=cur_model,
                    source_language=source_language,
                    initial_prompt=safe_prompt,
                )
            return normalize_stt_segments(raw_items, default_language=canon_lang, offset_ms=spec.start_offset_ms)

        if cur_engine == "fasterWhisper":
            raw_items = _call_faster_whisper(spec.path, model=cur_model, source_language=source_language)
            return normalize_stt_segments(raw_items, default_language=canon_lang, offset_ms=spec.start_offset_ms)

        if cur_engine == "whisperCpp":
            raw_items = _call_whisper_cpp(spec.path, model=cur_model, source_language=source_language, output_dir=output_dir)
            return normalize_stt_segments(raw_items, default_language=canon_lang, offset_ms=spec.start_offset_ms)

        if cur_engine == "remoteLAN":
            if not cur_base_url:
                raise Stage15ProviderError("LAN / Remote Server URL is required for Stage 1.5 remoteLAN STT.")
            raw_text = _call_openai_compatible_stt(
                spec.path,
                model=cur_model,
                source_language=source_language,
                base_url=cur_base_url,
                api_key=resolve_api_key("remoteLAN", cur_base_url, active_role),
                glossary=glossary,
            )
            return normalize_stt_segments(_parse_stt_json_response(raw_text), default_language=canon_lang, offset_ms=spec.start_offset_ms)

        if cur_engine == "cloudSTT":
            if cur_model.lower().startswith("gemini"):
                raw_text = _call_gemini_stt_chunk(
                    spec.path,
                    model=cur_model,
                    source_language=source_language,
                    glossary=glossary,
                    role=active_role, base_url=cur_base_url,
                )
            else:
                api_key = resolve_api_key("openai", cur_base_url, active_role)
                if not api_key:
                    raise Stage15ProviderError("Missing OpenAI credential for this endpoint.")
                raw_text = _call_openai_compatible_stt(
                    spec.path,
                    model=cur_model,
                    source_language=source_language,
                    base_url=cur_base_url or "https://api.openai.com/v1",
                    api_key=api_key,
                    glossary=glossary,
                )
            return normalize_stt_segments(_parse_stt_json_response(raw_text), default_language=canon_lang, offset_ms=spec.start_offset_ms)

        raise Stage15ProviderError(f"Unsupported Stage 1.5 STT engine: {cur_engine}")

    try:
        total_chunks = len(chunks)
        for idx, spec in enumerate(chunks):
            cached = checkpoint_store.load_batch(idx)
            if isinstance(cached, list):
                chunk_results.append((spec, cached))
                if on_progress:
                    on_progress(
                        (idx + 1) / total_chunks,
                        idx + 1,
                        total_chunks,
                        f"Resumed STT chunk {idx + 1} / {total_chunks} from checkpoint…",
                    )
                continue

            if on_progress:
                on_progress(
                    idx / total_chunks,
                    idx,
                    total_chunks,
                    f"Transcribing audio chunk {idx + 1} / {total_chunks} ({active_engine})…"
                    if total_chunks > 1
                    else f"Transcribing audio ({active_engine} · {active_model})…",
                )

            try:
                if active_engine in {"cloudSTT", "remoteLAN"}:
                    segs = execute_with_rate_limit_guard(
                        lambda s=spec, e=active_engine, m=active_model, b=active_base_url: _invoke_chunk(s, e, m, b),
                        checkpoint=checkpoint_store,
                        completed_batches=len(chunk_results),
                        total_batches=total_chunks,
                        max_total_wait_seconds=max_wait_s,
                        on_rate_limited=on_rate_limited,
                        sleep_fn=sleep_fn or time.sleep,
                    )
                else:
                    segs = _invoke_chunk(spec, active_engine, active_model, active_base_url)
            except DailyQuotaExhaustedError as quota_exc:
                if daily_action == "fallback" and fallback_engine:
                    active_engine = str(fallback_engine)
                    active_model = resolve_stt_model(active_engine, str(fallback_model or ""), source_language)
                    active_base_url = fallback_base_url
                    active_role = "FALLBACK"
                    used_local_accelerator = used_local_accelerator or (active_engine in LOCAL_MEMORY_HEAVY_ENGINES)
                    if on_progress:
                        on_progress(
                            idx / total_chunks,
                            idx,
                            total_chunks,
                            f"Cloud STT quota reached — falling back to {active_engine} ({active_model})…",
                        )
                    segs = _invoke_chunk(spec, active_engine, active_model, active_base_url)
                else:
                    partial = merge_chunk_segments(chunk_results, overlap_seconds=overlap_seconds)
                    return {
                        "segments": partial,
                        "provider": active_engine,
                        "model": active_model,
                        "language": canon_lang,
                        "chunksProcessed": len(chunk_results),
                        "completedBatches": len(chunk_results),
                        "totalBatches": total_chunks,
                        "memoryReleased": False,
                        "pausedRateLimited": True,
                        "retryAfterSeconds": quota_exc.retry_after_seconds,
                        "quotaScope": "daily",
                    }

            checkpoint_store.save_batch(idx, segs)
            chunk_results.append((spec, segs))
            if on_progress:
                on_progress(
                    (idx + 1) / total_chunks,
                    idx + 1,
                    total_chunks,
                    f"Transcribed chunk {idx + 1} / {total_chunks} ({len(segs)} segments)…",
                )

        if primary_guardrails["supports_diarization"] and len(chunk_results) > 1:
            merged_segments = stitch_chunk_speakers(chunk_results, overlap_seconds=overlap_seconds)
        else:
            merged_segments = merge_chunk_segments(chunk_results, overlap_seconds=overlap_seconds)
        checkpoint_store.write_manifest(
            status="completed",
            completed_batches=list(range(total_chunks)),
        )
    finally:
        if used_local_accelerator:
            report = release_accelerator_memory(f"stage15_pass1_{active_engine}" if enable_moss_second_pass else f"stage15_{active_engine}")
            memory_released = True
            if on_memory:
                on_memory(report)

    # Optional S-038 Pass 2: MOSS-Transcribe-Diarize-JA-Anime (strictly AFTER Pass 1 memory unload!)
    if enable_moss_second_pass and not primary_guardrails["supports_diarization"]:
        moss_chunk_seconds = 120
        moss_overlap_seconds = 5
        moss_chunks: list[AudioChunkSpec]
        if wav_file is not None and wav_file.is_file():
            moss_chunks = split_wav_chunks(
                wav_file,
                output_dir / "moss_chunks",
                chunk_duration_seconds=moss_chunk_seconds,
                overlap_seconds=moss_overlap_seconds,
            )
        elif mock_moss_responses is not None or moss_provider_call is not None:
            m_count = max(1, len(mock_moss_responses)) if isinstance(mock_moss_responses, list) else 1
            step_ms = (moss_chunk_seconds - moss_overlap_seconds) * 1000
            moss_chunks = [
                AudioChunkSpec(
                    chunk_index=i,
                    start_offset_ms=i * step_ms,
                    end_offset_ms=i * step_ms + moss_chunk_seconds * 1000,
                    path=audio_wav_path or f"/tmp/virtual_moss_{i + 1:03d}.wav",
                )
                for i in range(m_count)
            ]
        else:
            moss_chunks = []

        moss_mock_iter = iter(mock_moss_responses) if isinstance(mock_moss_responses, list) else None
        moss_results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]] = []
        used_local_moss = moss_execution_mode != "remote_lan"

        try:
            total_moss = max(1, len(moss_chunks))
            for m_idx, m_spec in enumerate(moss_chunks):
                if on_progress:
                    on_progress(
                        0.65 + (m_idx / total_moss) * 0.25,
                        m_idx,
                        total_moss,
                        f"Pass 2 MOSS Diarizer chunk {m_idx + 1} / {total_moss}…",
                    )
                if moss_mock_iter is not None:
                    try:
                        raw_m = next(moss_mock_iter)
                    except StopIteration as exc:
                        raise Stage15ProviderError("Exhausted mockMossChunkResponses.") from exc
                    m_segs = parse_moss_transcript(raw_m, default_language=canon_lang, offset_ms=m_spec.start_offset_ms)
                elif moss_provider_call is not None:
                    raw_out = moss_provider_call(m_spec, moss_model)
                    if isinstance(raw_out, str):
                        m_segs = parse_moss_transcript(raw_out, default_language=canon_lang, offset_ms=m_spec.start_offset_ms)
                    elif isinstance(raw_out, list):
                        m_segs = normalize_stt_segments(raw_out, default_language=canon_lang, offset_ms=m_spec.start_offset_ms)
                    else:
                        raise Stage15ProviderError(f"Unexpected MOSS provider output: {type(raw_out).__name__}")
                elif moss_execution_mode == "remote_lan":
                    if not moss_base_url:
                        raise Stage15ProviderError("MOSS 2nd-Pass Remote LAN URL is not configured.")
                    lan_key = resolve_api_key("remoteLAN", moss_base_url, "MOSS")
                    raw_lan = _call_openai_compatible_stt(
                        m_spec.path,
                        model=moss_model,
                        source_language=source_language,
                        base_url=moss_base_url,
                        api_key=lan_key,
                        glossary=glossary,
                    )
                    m_segs = parse_moss_transcript(raw_lan, default_language=canon_lang, offset_ms=m_spec.start_offset_ms)
                else:
                    raw_m_items = _call_moss_diarize_hf(
                        m_spec.path,
                        model=moss_model,
                        source_language=source_language,
                    )
                    m_segs = normalize_stt_segments(raw_m_items, default_language=canon_lang, offset_ms=m_spec.start_offset_ms)
                moss_results.append((m_spec, m_segs))
        finally:
            if used_local_moss:
                moss_report = release_accelerator_memory("stage15_pass2_moss")
                memory_released = True
                if on_memory:
                    on_memory(moss_report)

        if moss_results:
            stitched_moss = stitch_chunk_speakers(moss_results, overlap_seconds=moss_overlap_seconds)
            if on_progress:
                on_progress(0.94, len(moss_chunks), len(moss_chunks), "Reconciling Primary ASR & MOSS speaker turns…")

            tb_fn: Callable[[list[dict[str, Any]]], dict[str, tuple[str, str]]] | None = None
            if moss_reconciliation_mode == "auto_llm_tie_breaker" and (
                payload.get("tieBreakerEngine") or mock_tie_breaker_response is not None or tie_breaker_call is not None
            ):
                def _run_tie_breaker(turns: list[dict[str, Any]]) -> dict[str, tuple[str, str]]:
                    return _invoke_tie_breaker_llm(
                        turns,
                        glossary=glossary,
                        engine=tie_breaker_engine,
                        model=tie_breaker_model,
                        base_url=tie_breaker_base_url,
                        mock_response=mock_tie_breaker_response,
                        custom_call=tie_breaker_call,
                    )
                tb_fn = _run_tie_breaker

            merged_segments = reconcile_dialogue_turns(
                merged_segments,
                stitched_moss,
                mode=moss_reconciliation_mode,
                glossary=glossary,
                tie_breaker_fn=tb_fn,
            )

    _atomic_write_json(output_dir / "stt.json", merged_segments)

    return {
        "segments": merged_segments,
        "provider": active_engine,
        "model": active_model,
        "language": canon_lang,
        "chunksProcessed": len(chunks),
        "completedBatches": len(chunks),
        "totalBatches": len(chunks),
        "memoryReleased": memory_released,
        "pausedRateLimited": False,
    }

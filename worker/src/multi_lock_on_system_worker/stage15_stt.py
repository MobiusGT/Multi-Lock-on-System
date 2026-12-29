"""Pluggable Stage 1.5 Audio Speech-to-Text providers, WAV chunking, drift-free merging & memory handoff."""

from __future__ import annotations

import contextlib
import hashlib
import inspect
import json
import logging
import math
import os
import re
import shutil
import subprocess
import tempfile
import time
import uuid
import wave
import zlib
from dataclasses import dataclass, replace
from difflib import SequenceMatcher
from pathlib import Path
from typing import Any, Callable, Iterator, Sequence

from .run_manifest import checkpointed
from .gemini import canonical_model
from .diagnostics import capture
from .safety import (
    MAX_AUDIO_BYTES,
    confined_directory,
    confined_file,
    private_copy,
    trusted_roots,
    local_subprocess_environment,
    bounded_json,
    strip_json_fences,
    atomic_write_json,
    fingerprint_for,
    read_json,
    redact,
    normalize_speaker_label,
    without_repository_code,
)
from .provider_http import gemini_client, post, safe_close
from multi_lock_on_system_worker.credentials import optional_base_url, resolve_api_key, validate_base_url
from multi_lock_on_system_worker.memory import MemoryReleaseReport, mlx_memory_policy, reclaim_mlx_memory, release_accelerator_memory
from multi_lock_on_system_worker.rate_limit import (
    BatchCheckpointStore,
    DailyQuotaExhaustedError,
    RateLimitEvent,
    execute_with_rate_limit_guard,
)
from multi_lock_on_system_worker.speaker_stitcher import (
    STITCHING_MODES,
    build_speaker_centroids,
    extract_speaker_centroids,
    stitch_speakers_across_chunks,
)
from multi_lock_on_system_worker.stt_reconcile import (
    build_tie_breaker_prompt,
    merge_stitched_chunk_segments,
    parse_tie_breaker_response,
    reconcile_dialogue_turns,
    stitch_chunk_speakers,
)
from multi_lock_on_system_worker.vocal_isolation import (
    VocalIsolationError,
    isolate_vocals,
    normalize_vocal_isolation_mode,
)

KOTOBA_V22_REPO = "kotoba-tech/kotoba-whisper-v2.2"
JAPANESE_DEFAULT_MLX_MODEL = KOTOBA_V22_REPO
MULTILINGUAL_FALLBACK_MLX_MODEL = "mlx-community/whisper-large-v3-turbo"
ANIME_WHISPER_REPO = "mobiusNT/anime-whisper-mlx"
QWEN3_ASR_MLX_REPO = "mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16"
# Retired non-MLX Transformers repo ID kept internal solely for backwards-compatible migration to MLX.
_LEGACY_QWEN3_ASR_HF_REPO = "jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"
HAAS_MLX_REPO = "mrjnzzz/Haas-ja-v1.0-mlx"
HAAS_CUDA_REPO = "third-intelligence/Haas-ja-v1.0"
MOSS_DIARIZE_REPO = "mobiusNT/MOSS-Transcribe-Diarize-JA-Anime-MLX-bf16"
DEFAULT_CLOUD_STT_MODEL = "gemini-transcribe-1"
GEMINI_INLINE_BYTES = 19_500_000
OPENAI_MAX_BYTES = 24_000_000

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
_MOSS_DOUBLE_OPEN_RE = re.compile(r"\[{2,8}(S\d{1,8})\]")
_MOSS_DOUBLE_CLOSE_RE = re.compile(r"\[(S\d{1,8})\]{2,8}")
_MOSS_TURN_RE = re.compile(r"\[([0-9:.]{1,24})\]\s{0,32}\[(S\d{1,8})\]")
_MOSS_END_RE = re.compile(r"\[([0-9:.]{1,24})\]$")
_REPEATED_RUN_RE = re.compile(r"(.{1,30}?)\1{3,}", re.DOTALL)
_DEGENERATE_CHAR_RUN_RE = re.compile(r"(\S)\1{9,}")
_DEGENERATE_NGRAM_RUN_RE = re.compile(r"(.{1,24}?)\1{4,}", re.DOTALL)
WHISPER_COMPRESSION_LIMIT = 2.4
QWEN_DEGENERATE_COMPRESSION_LIMIT = 2.6
SUBTITLE_WINDOW_PAD_MS = 300
PER_CUE_WINDOW_PAD_MS = 200
SUBTITLE_WINDOW_MERGE_GAP_MS = 800
SUBTITLE_WINDOW_MAX_MS = 26_000


class Stage15ProviderError(RuntimeError):
    """Raised when a Stage 1.5 STT provider fails or cannot produce canonical segments."""


@dataclass(frozen=True)
class AudioChunkSpec:
    chunk_index: int
    start_offset_ms: int
    end_offset_ms: int
    path: str
    pad_ms: int = 0
    window_index: int | None = None
    cue_ids: tuple[str, ...] = ()
    cue_id: str | None = None


@dataclass(frozen=True)
class SubtitleWindowSpec:
    window_index: int
    start_ms: int
    end_ms: int
    cue_ids: tuple[str, ...] = ()
    cue_id: str | None = None

    @property
    def duration_ms(self) -> int:
        return max(0, self.end_ms - self.start_ms)


def resolve_model_guardrails(model_id: str, engine: str = "mlxWhisper", family: str | None = None) -> dict[str, Any]:
    """Resolves hard per-model inference guardrails matching `ASRModelCapabilities.resolve` in Swift."""
    lower = (model_id or "").strip().lower()

    explicit = (family or "").strip().lower()
    if lower.rstrip("/").endswith(QWEN3_ASR_MLX_REPO.split("/")[-1].lower()) or lower == _LEGACY_QWEN3_ASR_HF_REPO.lower():
        explicit = "qwen3-asr-ja-anime-mlx"
    if engine == "mlxWhisper" and Path(model_id).is_dir():
        config_path = Path(model_id) / "config.json"
        if config_path.is_file():
            config = read_json(config_path)
            config = config if isinstance(config, dict) else {}
            if "anime-whisper" in str(config.get("_name_or_path", "")).lower():
                explicit = "anime-whisper"
            elif config.get("model_type") == "moss_transcribe_diarize":
                explicit = "moss-transcribe-diarize-ja-anime"
    if "anime-whisper" not in lower and explicit in {
        "anime-whisper", "kotoba-whisper-v2.2", "qwen3-asr-ja-anime-mlx",
        "moss-transcribe-diarize-ja-anime", "haas-ja-v1.0-mlx", "haas-ja-v1.0",
    }:
        lower = explicit + ("-mlx" if "mlx" in lower and "whisper" in explicit else "")

    if "anime-whisper" in lower:
        # The files of a folder say which backend can load it. Without one, the name of the repository does.
        folder = Path(model_id)
        is_mlx = (any((folder / name).is_file() for name in ("weights.safetensors", "weights.npz"))
                  if folder.is_dir() else "mlx" in lower)
        backend = "remote_lan" if engine == "remoteLAN" else ("mlx_whisper" if is_mlx else "transformers_whisper")
        return {
            "family": "anime-whisper",
            "backend": backend,
            "blocks_initial_prompt": True,
            "forces_vad": True,
            "max_vad_seconds": 28,
            "condition_on_previous_text": False,
            # mlx-whisper has no such setting. `_call_anime_whisper_mlx` guards against loops by itself.
            "no_repeat_ngram_size": 5 if backend == "transformers_whisper" else None,
            "default_silence_padding_seconds": 0.0,
            "requires_trust_remote_code": False,
            "recommended_chunk_seconds": None,
            "min_chunk_seconds": None,
            "max_chunk_seconds": None,
            "repetition_penalty": None,
            "do_sample": False,
            "supports_diarization": False,
            "is_linux_cuda_only": False,
            "per_cue_slicing": backend == "mlx_whisper",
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
            "per_cue_slicing": False,
        }

    if "qwen3-asr" in lower:
        return {
            "family": "qwen3-asr-ja-anime-mlx",
            "backend": "remote_lan" if engine == "remoteLAN" else "qwen3_asr_mlx",
            "blocks_initial_prompt": False,
            "forces_vad": True,
            "max_vad_seconds": 28,
            "condition_on_previous_text": False,
            "no_repeat_ngram_size": None,
            "default_silence_padding_seconds": 0.0,
            "requires_trust_remote_code": False,
            "recommended_chunk_seconds": None,
            "min_chunk_seconds": None,
            "max_chunk_seconds": None,
            "repetition_penalty": 1.08,
            "do_sample": False,
            "supports_diarization": False,
            "is_linux_cuda_only": False,
            "per_cue_slicing": engine != "remoteLAN",
        }

    if "haas-ja" in lower or "haas_ja" in lower or "haas-asr" in lower or "haas-mlx" in lower:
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
            "per_cue_slicing": engine != "remoteLAN",
        }

    if "moss-transcribe-diarize" in lower or "moss_transcribe_diarize" in lower:
        return {
            "family": "moss-transcribe-diarize-ja-anime",
            "backend": "remote_lan" if engine == "remoteLAN" else "moss_diarize_mlx",
            "blocks_initial_prompt": False,
            "forces_vad": False,
            "max_vad_seconds": 180,
            "condition_on_previous_text": False,
            "no_repeat_ngram_size": None,
            "default_silence_padding_seconds": 0.0,
            "requires_trust_remote_code": False,
            "recommended_chunk_seconds": 120,
            "min_chunk_seconds": 60,
            "max_chunk_seconds": 180,
            "repetition_penalty": 1.10,
            "do_sample": False,
            "supports_diarization": True,
            "is_linux_cuda_only": False,
        }

    gemini = engine == "cloudSTT" and lower.startswith("gemini")
    gpt = lower == "gpt-transcribe"
    backend_map = {
        "mlxWhisper": "mlx_whisper",
        "whisperCpp": "whisper_cpp",
        "fasterWhisper": "faster_whisper",
        "cloudSTT": "gemini_transcribe" if lower.startswith("gemini") else "openai_transcribe",
        "remoteLAN": "remote_lan",
    }
    return {
        "family": lower if gemini or gpt else ("whisper-large-v3-turbo" if "whisper-large-v3-turbo" in lower else "generic-asr"),
        "backend": backend_map.get(engine, "mlx_whisper"),
        "blocks_initial_prompt": False,
        "forces_vad": gpt,
        "max_vad_seconds": 7 if gpt else 30,
        "condition_on_previous_text": False,
        "no_repeat_ngram_size": None,
        "default_silence_padding_seconds": 0.0,
        "requires_trust_remote_code": False,
        "recommended_chunk_seconds": None,
        "min_chunk_seconds": None,
        "max_chunk_seconds": None,
        "repetition_penalty": None,
        "do_sample": False,
        "supports_diarization": gemini,
        "is_linux_cuda_only": False,
    }


def sanitize_initial_prompt(prompt: str | None, model_id: str) -> str | None:
    """Hard guardrail: strips any initial_prompt / Show Glossary prompt to None for models that ban prompts."""
    if resolve_model_guardrails(model_id)["blocks_initial_prompt"]:
        return None
    cleaned = (prompt or "").strip()
    return cleaned[:900] or None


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
    stripped = strip_json_fences(raw_text)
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
        start_tok, speaker_tok = m.groups()
        stop = matches[idx + 1].start() if idx + 1 < len(matches) else len(normalized_text)
        body = normalized_text[m.end():stop].strip()
        end = _MOSS_END_RE.search(body)
        end_tok = end.group(1) if end else None
        if end:
            body = body[:end.start()]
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
        if engine != "remoteLAN" and trimmed.lower() == _LEGACY_QWEN3_ASR_HF_REPO.lower():
            return QWEN3_ASR_MLX_REPO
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
    raw = str(value).strip()
    if not raw or len(raw) > 32:
        return 0
    clock_match = _TS_CLOCK_RE.match(raw)
    if clock_match:
        hours = int(clock_match.group(1) or 0)
        minutes = int(clock_match.group(2))
        seconds = int(clock_match.group(3))
        frac = clock_match.group(4) or "0"
        millis = int(frac.ljust(3, "0")[:3])
        return min(604_800_000, ((hours * 3600 + minutes * 60 + seconds) * 1000) + millis)
    try:
        num = float(raw)
        if not math.isfinite(num):
            return 0
        return round(min(604_800_000, max(0, num * (1000 if assume_seconds else 1))))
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

        start_ms = min(604_800_000, max(0, start_ms + offset_ms))
        end_ms = min(604_800_000, max(start_ms, end_ms + offset_ms))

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
                    "startMs": min(604_800_000, max(0, w_start)),
                    "endMs": min(604_800_000, max(0, w_start, w_end)),
                }
                conf = w.get("confidence", w.get("probability"))
                if type(conf) in (int, float) and math.isfinite(conf):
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
        speaker = normalize_speaker_label(item.get("speakerLabel") or item.get("speaker"))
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
        win_idx = item.get("windowIndex")
        if isinstance(win_idx, int) and not isinstance(win_idx, bool) and win_idx >= 0:
            record["windowIndex"] = win_idx
        cue_id = item.get("cueID")
        if isinstance(cue_id, str) and cue_id.strip():
            record["cueID"] = cue_id.strip()
        normalized.append(record)

    normalized.sort(key=lambda s: (s["startMs"], s["endMs"]))
    return normalized


def _stt_audio(path: Path | str, limit: int = MAX_AUDIO_BYTES):
    """Opens sound for reading: only from a trusted folder or from the private folder of this run, and never through a link."""
    return confined_file(Path(path), trusted_roots(Path(tempfile.gettempdir())), limit)


def _check_wav(path: Path) -> None:
    try:
        with _stt_audio(path):
            pass
    except (OSError, ValueError, OverflowError) as exc:
        raise Stage15ProviderError("Expected a regular WAV file up to 2 GiB in a folder of the app.") from exc


def _private_wav(path: Path, roots: list[Path], folder: Path) -> Path:
    try:
        return private_copy(path, roots, folder)
    except (OSError, ValueError, OverflowError) as exc:
        raise Stage15ProviderError("Expected a regular WAV file up to 2 GiB in a folder of the app.") from exc


def _normalize_subtitle_cue_spans(
    subtitle_cues: list[dict[str, Any]],
    *,
    dur_cap: int | None,
) -> list[tuple[int, int, str, bool]]:
    normalized: list[tuple[int, int, str, bool]] = []
    for cue in subtitle_cues:
        if not isinstance(cue, dict):
            continue
        raw_start = cue.get("startMs", cue.get("start_ms"))
        raw_end = cue.get("endMs", cue.get("end_ms"))
        if raw_start is None or raw_end is None:
            continue
        start = max(0, int(round(float(raw_start))))
        end = max(start, int(round(float(raw_end))))
        if dur_cap is not None:
            start = min(start, dur_cap)
            end = min(end, dur_cap)
        if end <= start:
            continue
        cue_id = str(cue.get("cueID") or cue.get("cue_id") or "").strip()
        is_music = bool(cue.get("isMusic") or cue.get("is_music"))
        normalized.append((start, end, cue_id, is_music))
    normalized.sort(key=lambda item: (item[0], item[1], item[2]))
    return normalized


def build_per_cue_windows(
    subtitle_cues: list[dict[str, Any]],
    *,
    media_duration_ms: int | None = None,
    pad_ms: int = PER_CUE_WINDOW_PAD_MS,
    max_window_ms: int = SUBTITLE_WINDOW_MAX_MS,
) -> list[SubtitleWindowSpec]:
    """Builds strictly 1:1 per-cue audio spans (`±200 ms`, clamped to neighbor midpoints and
    media bounds, chunked only if a single cue exceeds `max_window_ms`) for chunk-level /
    non-word-timestamped ASR backends such as Qwen3-ASR MLX."""
    safe_pad = max(0, int(pad_ms))
    safe_max = max(1000, int(max_window_ms))
    dur_cap = int(media_duration_ms) if isinstance(media_duration_ms, (int, float)) and media_duration_ms > 0 else None
    normalized = _normalize_subtitle_cue_spans(subtitle_cues, dur_cap=dur_cap)
    if not normalized:
        return []

    windows: list[SubtitleWindowSpec] = []
    total = len(normalized)
    for idx, (start, end, cue_id, _is_music) in enumerate(normalized):
        pad_start = max(0, start - safe_pad)
        pad_end = min(dur_cap, end + safe_pad) if dur_cap is not None else (end + safe_pad)

        if idx > 0:
            prev_end = normalized[idx - 1][1]
            if prev_end <= start:
                pad_start = max(pad_start, prev_end + (start - prev_end) // 2)
            else:
                pad_start = max(pad_start, start)
        if idx + 1 < total:
            next_start = normalized[idx + 1][0]
            if end <= next_start:
                pad_end = min(pad_end, end + (next_start - end) // 2)
            else:
                pad_end = min(pad_end, end)

        pad_start = min(pad_start, start)
        pad_end = max(pad_end, end)
        if dur_cap is not None:
            pad_start = min(pad_start, dur_cap)
            pad_end = min(pad_end, dur_cap)
        if pad_end <= pad_start:
            continue

        cue_ids = (cue_id,) if cue_id else ()
        direct_id = cue_id or None
        if pad_end - pad_start <= safe_max:
            windows.append(
                SubtitleWindowSpec(
                    window_index=len(windows),
                    start_ms=pad_start,
                    end_ms=pad_end,
                    cue_ids=cue_ids,
                    cue_id=direct_id,
                )
            )
        else:
            cursor = pad_start
            while cursor < pad_end:
                piece_end = min(pad_end, cursor + safe_max)
                windows.append(
                    SubtitleWindowSpec(
                        window_index=len(windows),
                        start_ms=cursor,
                        end_ms=piece_end,
                        cue_ids=cue_ids,
                        cue_id=direct_id,
                    )
                )
                cursor = piece_end
    return windows


def build_subtitle_windows(
    subtitle_cues: list[dict[str, Any]],
    *,
    media_duration_ms: int | None = None,
    pad_ms: int = SUBTITLE_WINDOW_PAD_MS,
    merge_gap_ms: int = SUBTITLE_WINDOW_MERGE_GAP_MS,
    max_window_ms: int = SUBTITLE_WINDOW_MAX_MS,
) -> list[SubtitleWindowSpec]:
    """Pads subtitle cue spans (`±pad_ms`, clamped to `[0, media_duration_ms]`), merges
    overlapping or closely spaced padded spans (`gap <= merge_gap_ms`) ONLY within the same
    dialogue vs. OP/ED music domain, and caps every window strictly at `<= max_window_ms` (26 s)
    so every window fits inside a single 30-second ASR encoder frame with zero cumulative drift."""
    safe_pad = max(0, int(pad_ms))
    safe_gap = max(0, int(merge_gap_ms))
    safe_max = max(1000, int(max_window_ms))
    dur_cap = int(media_duration_ms) if isinstance(media_duration_ms, (int, float)) and media_duration_ms > 0 else None

    normalized = _normalize_subtitle_cue_spans(subtitle_cues, dur_cap=dur_cap)
    if not normalized:
        return []

    atoms: list[tuple[int, int, str, bool]] = []
    total = len(normalized)
    for idx, (start, end, cue_id, is_music) in enumerate(normalized):
        pad_start = max(0, start - safe_pad)
        pad_end = end + safe_pad
        if dur_cap is not None:
            pad_end = min(dur_cap, pad_end)

        # Keep OP/ED singing audio isolated from adjacent dialogue pads.
        if idx > 0 and normalized[idx - 1][3] != is_music:
            prev_end = normalized[idx - 1][1]
            bound = prev_end + (start - prev_end) // 2 if prev_end <= start else start
            pad_start = min(start, max(pad_start, bound))
        if idx + 1 < total and normalized[idx + 1][3] != is_music:
            next_start = normalized[idx + 1][0]
            bound = end + (next_start - end) // 2 if end <= next_start else end
            pad_end = max(end, min(pad_end, bound))

        if pad_end <= pad_start:
            continue
        if pad_end - pad_start <= safe_max:
            atoms.append((pad_start, pad_end, cue_id, is_music))
        else:
            cursor = pad_start
            while cursor < pad_end:
                piece_end = min(pad_end, cursor + safe_max)
                atoms.append((cursor, piece_end, cue_id, is_music))
                cursor = piece_end

    if not atoms:
        return []

    windows: list[SubtitleWindowSpec] = []
    cur_start, cur_end, first_id, cur_is_music = atoms[0]
    cur_ids: list[str] = [first_id] if first_id else []

    for atom_start, atom_end, cue_id, is_music in atoms[1:]:
        merged_end = max(cur_end, atom_end)
        if cur_is_music == is_music and atom_start <= cur_end + safe_gap and (merged_end - cur_start) <= safe_max:
            cur_end = merged_end
            if cue_id and cue_id not in cur_ids:
                cur_ids.append(cue_id)
        else:
            windows.append(
                SubtitleWindowSpec(
                    window_index=len(windows),
                    start_ms=cur_start,
                    end_ms=cur_end,
                    cue_ids=tuple(cur_ids),
                )
            )
            cur_start, cur_end, cur_is_music = atom_start, atom_end, is_music
            cur_ids = [cue_id] if cue_id else []

    windows.append(
        SubtitleWindowSpec(
            window_index=len(windows),
            start_ms=cur_start,
            end_ms=cur_end,
            cue_ids=tuple(cur_ids),
        )
    )
    return windows


def select_cue_windows(windows: list[SubtitleWindowSpec], cue_ids: Any) -> list[SubtitleWindowSpec]:
    """Keeps the per-cue windows of a partial re-run (`transcribeCueIDs`). `None` keeps them all.
    The windows are built from every cue first, so the kept ones still end between their neighbors."""
    if cue_ids is None:
        return windows
    wanted = {str(cue_id) for cue_id in cue_ids}
    return [window for window in windows if window.cue_id in wanted]


def slice_subtitle_windows(
    wav_path: Path,
    windows_dir: Path,
    windows: list[SubtitleWindowSpec],
) -> list[AudioChunkSpec]:
    """Sample-accurately slices each subtitle window from a PTS-anchored PCM WAV file."""
    _check_wav(wav_path)
    if not windows:
        return []

    with wave.open(str(wav_path), "rb") as wf:
        n_channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        framerate = wf.getframerate()
        total_frames = wf.getnframes()

        if framerate <= 0 or total_frames <= 0 or n_channels <= 0 or sampwidth not in (1, 2, 3, 4):
            return []

        frame_stride = n_channels * sampwidth
        windows_dir.mkdir(parents=True, exist_ok=True)
        specs: list[AudioChunkSpec] = []

        for window in windows:
            start_frame = max(0, min(total_frames, int(round((window.start_ms * framerate) / 1000.0))))
            end_frame = max(start_frame, min(total_frames, int(round((window.end_ms * framerate) / 1000.0))))
            if end_frame <= start_frame:
                continue
            wf.setpos(start_frame)
            pcm_bytes = wf.readframes(end_frame - start_frame)
            actual_frames = len(pcm_bytes) // frame_stride
            if actual_frames <= 0:
                continue
            aligned_pcm = pcm_bytes[: actual_frames * frame_stride]
            out_file = windows_dir / f"window_{window.window_index + 1:04d}.wav"
            with wave.open(str(out_file), "wb") as out_wf:
                out_wf.setnchannels(n_channels)
                out_wf.setsampwidth(sampwidth)
                out_wf.setframerate(framerate)
                out_wf.writeframes(aligned_pcm)

            actual_start_ms = int(round((start_frame * 1000.0) / framerate))
            actual_end_ms = int(round(((start_frame + actual_frames) * 1000.0) / framerate))
            specs.append(
                AudioChunkSpec(
                    chunk_index=len(specs),
                    start_offset_ms=actual_start_ms,
                    end_offset_ms=actual_end_ms,
                    path=str(out_file),
                    window_index=window.window_index,
                    cue_ids=window.cue_ids,
                    cue_id=window.cue_id,
                )
            )
        return specs


def _clamp_window_segments(
    segments: list[dict[str, Any]],
    spec: AudioChunkSpec,
) -> list[dict[str, Any]]:
    """Locks mapped window segments and word timestamps inside `[spec.start_offset_ms, spec.end_offset_ms]`
    and tags each segment with its `windowIndex` (and strict `cueID` when per-cue sliced)."""
    low = max(0, spec.start_offset_ms)
    high = max(low, spec.end_offset_ms)
    clamped: list[dict[str, Any]] = []
    for seg in segments:
        rec = dict(seg)
        s = int(rec.get("startMs", low))
        e = int(rec.get("endMs", low))
        if s == low and e == low and high > low:
            s, e = low, high
        else:
            s = min(high, max(low, s))
            e = min(high, max(s, e))
        rec["startMs"] = s
        rec["endMs"] = e
        if spec.window_index is not None:
            rec["windowIndex"] = spec.window_index
        if spec.cue_id:
            rec["cueID"] = spec.cue_id
            # Two cues at the same time, such as a lyric and its translation, hear the same words. Each keeps its own segment.
            rec["id"] = str(uuid.uuid5(uuid.NAMESPACE_URL, f"mlos-stt-cue:{rec.get('id')}:{spec.cue_id}"))
        words = rec.get("words")
        if isinstance(words, list) and words:
            norm_words = []
            for w in words:
                w_rec = dict(w)
                ws = min(high, max(low, int(w_rec.get("startMs", s))))
                we = min(high, max(ws, int(w_rec.get("endMs", e))))
                w_rec["startMs"] = ws
                w_rec["endMs"] = we
                norm_words.append(w_rec)
            rec["words"] = norm_words
        clamped.append(rec)
    return clamped


def split_wav_chunks(
    wav_path: Path,
    chunks_dir: Path,
    *,
    chunk_duration_seconds: int = 300,
    overlap_seconds: int = 5,
) -> list[AudioChunkSpec]:
    """Splits a PCM WAV file sample-accurately into overlapping chunks with zero timestamp drift."""
    _check_wav(wav_path)
    chunk_sec = min(600, max(10, int(chunk_duration_seconds)))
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


def _parse_stt_json_response(raw_text: str) -> list[dict[str, Any]]:
    cleaned = strip_json_fences(raw_text)
    if not cleaned:
        return []
    try:
        parsed = bounded_json(cleaned)
    except ValueError as exc:
        raise Stage15ProviderError(f"STT response was not valid JSON: {exc}") from exc

    if isinstance(parsed, list):
        return [item for item in parsed if isinstance(item, dict)]
    if isinstance(parsed, dict):
        for key in ("segments", "transcription", "cues"):
            val = parsed.get(key)
            if isinstance(val, list):
                return [item for item in val if isinstance(item, dict)]
        if isinstance(parsed.get("text"), str):
            if not parsed["text"].strip():
                return []
            item = {"start": 0.0, "end": float(parsed.get("duration") or 0.0), "text": parsed["text"]}
            langs = parsed.get("languages") or []
            if langs and isinstance(langs[0], dict):
                item["language"] = langs[0].get("code")
            return [item]
    raise Stage15ProviderError("STT JSON response missing 'segments' array.")


def _language_hints(payload: dict[str, Any]) -> list[str]:
    mode = payload.get("sttLanguageHintMode", "autoFromMKV")
    if mode == "autoDetect":
        return []
    raw = payload.get("sttLanguageHints")
    if raw is None:
        raw = payload.get("sttExplicitLanguageCodes") if mode == "explicit" else []
    codes = []
    for entry in raw or []:
        for value in entry.split(","):
            code = value.strip().replace("_", "-")
            if re.fullmatch(r"[A-Za-z]{2}(?:-[A-Za-z0-9]{2,8})*", code) and code not in codes:
                codes.append(code)
    return codes


def _vocabulary(payload: dict[str, Any], model: str, *, primary: bool) -> list[str]:
    if not payload.get("sttEnableCustomVocabulary", True) or resolve_model_guardrails(model)["blocks_initial_prompt"]:
        return []
    terms = payload.get("sttCustomVocabulary") if primary else None
    if terms is None:
        terms = []
        if payload.get("sttIncludeGlossaryInVocabulary", True):
            terms = [g.get("term") for g in payload.get("glossary") or [] if isinstance(g, dict)]
        terms.extend(payload.get("sttExtraVocabularyTerms") or [])
    seen: set[str] = set()
    result = []
    for raw in terms:
        term = re.sub(r"[<>\r\n]", "", str(raw or "")).strip()
        if term and term.casefold() not in seen:
            result.append(term)
            seen.add(term.casefold())
            if len(result) >= 1000:
                break
    return result


def _quiet_boundary(wf: wave.Wave_read, target: int, lookback: int) -> int:
    """Search a bounded PCM window for a quiet 200 ms interval near the cut."""
    import numpy as np

    if wf.getsampwidth() != 2:
        return target
    step = max(1, wf.getframerate() // 5)
    count = lookback // step
    if not count:
        return target
    start = target - count * step
    wf.setpos(start)
    samples = np.frombuffer(wf.readframes(count * step), dtype="<i2").astype(np.float32)
    energy = np.mean(samples.reshape(count, -1) ** 2, axis=1)
    quietest = count - 1 - int(np.argmin(energy[::-1]))
    return start + quietest * step + step // 2


def _gemini_chunks(path: Path, directory: Path, diarization: bool) -> list[AudioChunkSpec]:
    with wave.open(str(path), "rb") as wf:
        rate, total = wf.getframerate(), wf.getnframes()
        limit = (840 if diarization else 8 * 3600) * rate
        if total <= limit:
            return [AudioChunkSpec(0, 0, round(total * 1000 / rate), str(path))]
        directory.mkdir(parents=True, exist_ok=True)
        start = 0
        specs = []
        while start < total:
            end = total
            if total - start > limit:
                target = (780 if diarization else 8 * 3600 - 1) * rate
                end = _quiet_boundary(wf, start + target, 60 * rate)
            dest = directory / f"gemini_{len(specs):04d}.wav"
            wf.setpos(start)
            with wave.open(str(dest), "wb") as out:
                out.setparams(wf.getparams())
                remaining = end - start
                while remaining:
                    frames = min(rate * 30, remaining)
                    out.writeframesraw(wf.readframes(frames))
                    remaining -= frames
            specs.append(AudioChunkSpec(len(specs), round(start * 1000 / rate), round(end * 1000 / rate), str(dest)))
            if end == total:
                break
            start = end
        return specs


def _openai_chunks(path: Path, directory: Path, model: str) -> list[AudioChunkSpec]:
    """Split before VAD to bound memory. Read actual frame counts after ffmpeg packet rounding."""
    with wave.open(str(path), "rb") as wf:
        rate, total = wf.getframerate(), wf.getnframes()
        limit = (OPENAI_MAX_BYTES - 128_000) // (wf.getnchannels() * wf.getsampwidth())
        cuts: list[int] = []
        if path.stat().st_size > OPENAI_MAX_BYTES:
            start = 0
            while total - start > limit:
                start = _quiet_boundary(wf, start + limit, min(20 * rate, limit // 4))
                cuts.append(start)
    paths = [path]
    if cuts:
        directory.mkdir(parents=True, exist_ok=True)
        subprocess.run([
            "ffmpeg", "-y", "-v", "error", "-nostdin", "-protocol_whitelist", "file", "-i", str(path),
            "-map", "0:a:0", "-c:a", "copy", "-f", "segment", "-segment_times",
            ",".join(f"{cut / rate:.6f}" for cut in cuts), "-reset_timestamps", "1",
            str(directory / "part_%04d.wav"),
        ], check=True, env=local_subprocess_environment(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=600)
        paths = [directory / f"part_{idx:04d}.wav" for idx in range(len(cuts) + 1)]
    specs = []
    frames = 0
    for idx, part in enumerate(paths):
        with wave.open(str(part), "rb") as wf:
            offset = round(frames * 1000 / rate)
            frames += wf.getnframes()
        if model.lower() == "gpt-transcribe":
            speech = segment_audio_with_vad(part, directory / f"speech_{idx}", max_segment_seconds=7,
                                            skip_silence=True)
            for span in speech:
                specs.append(replace(span, chunk_index=len(specs), start_offset_ms=offset + span.start_offset_ms,
                                     end_offset_ms=offset + span.end_offset_ms))
        else:
            specs.append(AudioChunkSpec(idx, offset, round(frames * 1000 / rate), str(part)))
    return specs


def segment_audio_with_vad(
    wav_path: Path,
    out_dir: Path,
    *,
    max_segment_seconds: int = 28,
    silence_padding_seconds: float = 0.0,
    energy_threshold: float = 0.012,
    min_silence_ms: int = 350,
    skip_silence: bool = False,
) -> list[AudioChunkSpec]:
    """Pre-segments 16 kHz mono WAV into speech utterances strictly `<= max_segment_seconds`
    using Silero VAD when available or deterministic PCM RMS energy VAD otherwise.
    Optionally pads each utterance with `silence_padding_seconds` of zero PCM while tracking
    `pad_ms` so downstream segment timestamps map back cleanly with zero drift."""
    import numpy as np

    _check_wav(wav_path)
    max_sec = min(600, max(5, int(max_segment_seconds)))
    pad_sec = min(2.0, max(0.0, float(silence_padding_seconds)))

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
        samples = samples.reshape(-1, n_channels).mean(axis=1, dtype=np.float32).astype(np.int16)
    float_samples = samples.astype(np.float32)
    float_samples /= np.float32(32768)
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
        if skip_silence:
            return []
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


def supported_options(function: Callable[..., Any], options: dict[str, Any], config: Any = None) -> dict[str, Any]:
    """Keeps the optional settings a speech backend takes, by argument name or generation setting, and logs the rest.

    Backends spell the same setting differently, and transformers raises on a name it does not know. Only settings a
    run can do without belong here. Pass required ones to the backend directly, so a wrong name still fails."""
    wanted = {name: value for name, value in options.items() if value is not None}
    accepted = inspect.signature(function).parameters
    kept = {name: value for name, value in wanted.items() if name in accepted or hasattr(config, name)}
    if dropped := sorted(wanted.keys() - kept.keys()):
        logging.warning("This speech model does not take these settings, so it runs without them: %s", ", ".join(dropped))
    return kept


def _call_mlx_whisper(
    wav_path: str,
    *,
    model: str,
    source_language: str,
    family: str | None = None,
    initial_prompt: str | None = None,
) -> list[dict[str, Any]]:
    try:
        import mlx_whisper  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            "mlx-whisper is not installed. Install the Audio STT extra in Settings > Dependencies."
        ) from exc

    guardrails = resolve_model_guardrails(model, "mlxWhisper", family)
    if guardrails["blocks_initial_prompt"]:
        initial_prompt = None
    safe_prompt = sanitize_initial_prompt(initial_prompt, model)
    if guardrails["blocks_initial_prompt"]:
        if safe_prompt is not None:
            raise Stage15ProviderError("This ASR family forbids an initial prompt.")

    whisper_lang = whisper_iso639_1(source_language) if source_language else None
    result = mlx_whisper.transcribe(
        wav_path,
        path_or_hf_repo=model,
        language=whisper_lang,
        **supported_options(mlx_whisper.transcribe, {
            "condition_on_previous_text": guardrails["condition_on_previous_text"],
            "word_timestamps": True,
            "initial_prompt": safe_prompt,
        }),
    )
    if isinstance(result, dict):
        return list(result.get("segments") or [])
    return []


def _local_model_folder(model: str) -> Path:
    """The folder of a model that Settings > Dependencies downloaded. A run never downloads gigabytes by itself."""
    folder = Path(model)
    if not folder.is_dir():
        raise Stage15ProviderError(f"{model} is not on this Mac. Download it in Settings > Dependencies.")
    return folder


def _pcm_samples(path: str, family: str) -> Any:
    """16 kHz mono speech as float32. Both MLX backends take it like this, so neither needs ffmpeg."""
    import numpy as np

    with wave.open(path, "rb") as wf:
        if (wf.getframerate(), wf.getnchannels(), wf.getsampwidth()) != (16000, 1, 2):
            raise Stage15ProviderError(f"{family} expects 16 kHz mono PCM16 audio.")
        return np.frombuffer(wf.readframes(wf.getnframes()), dtype="<i2").astype(np.float32) / 32768


def collapse_runaway_repetition(text: str) -> str:
    """Keeps three copies of a phrase that a speech model repeats without an end. Shorter runs, like a long scream, are speech."""
    return _REPEATED_RUN_RE.sub(lambda run: run[1] * 3 if len(run[0]) >= 20 else run[0], text)


def _call_anime_whisper_mlx(wav_path: str, *, model: str, output_dir: Path) -> list[dict[str, Any]]:
    """Runs `mobiusNT/anime-whisper-mlx` on the GPU, one stretch of speech of up to 28 s at a time.

    The model knows Japanese only and was trained without timestamps and without a prompt, so the times come from the voice
    detection and the names of the show never reach it."""
    folder = _local_model_folder(model)
    try:
        import mlx_whisper  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            "mlx-whisper is not installed. Install the Audio STT extra in Settings > Dependencies."
        ) from exc

    seconds = int(resolve_model_guardrails(model)["max_vad_seconds"])
    items: list[dict[str, Any]] = []
    for spec in segment_audio_with_vad(Path(wav_path), output_dir / "vad_segments_anime", max_segment_seconds=seconds):
        # `language`, `task` and `without_timestamps` are decoding options, which `supported_options` cannot see.
        result = mlx_whisper.transcribe(
            _pcm_samples(spec.path, "Anime Whisper"),
            path_or_hf_repo=str(folder),
            language="ja",
            task="transcribe",
            without_timestamps=True,
            word_timestamps=False,
            initial_prompt=None,
            condition_on_previous_text=False,
            compression_ratio_threshold=WHISPER_COMPRESSION_LIMIT,
            logprob_threshold=-1.0,
            no_speech_threshold=0.6,
        )
        parts = []
        for segment in result.get("segments") or []:
            text = str(segment.get("text") or "").strip()
            # mlx-whisper tries again with more variety and then returns the last answer, also when that one still loops.
            if float(segment.get("compression_ratio") or 0) > WHISPER_COMPRESSION_LIMIT:
                text = collapse_runaway_repetition(text)
            parts.append(text)
        if text := "".join(parts):
            items.append({"startMs": spec.start_offset_ms, "endMs": spec.end_offset_ms, "text": text})
    return items


def _load_transformers_whisper(
    *,
    model: str,
    source_language: str,
    family: str | None = None,
    initial_prompt: str | None = None,
    silence_padding_seconds: float | None = None,
) -> tuple[Any, dict[str, Any], dict[str, Any], float]:
    guardrails = resolve_model_guardrails(model, "mlxWhisper", family)
    if guardrails["blocks_initial_prompt"]:
        initial_prompt = None
        if guardrails["family"] == "anime-whisper":
            source_language = source_language or "ja"
    safe_prompt = sanitize_initial_prompt(initial_prompt, model)
    if guardrails["blocks_initial_prompt"]:
        if safe_prompt is not None:
            raise Stage15ProviderError("This ASR family forbids an initial prompt.")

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
    whisper_lang = whisper_iso639_1(source_language) if source_language else None

    vad_pad = (
        float(silence_padding_seconds)
        if silence_padding_seconds is not None
        else float(guardrails["default_silence_padding_seconds"] or 0.0)
    )

    processor = AutoProcessor.from_pretrained(model)
    hf_model = AutoModelForSpeechSeq2Seq.from_pretrained(model, torch_dtype=torch_dtype)
    if "anime-whisper" in str(getattr(hf_model.config, "_name_or_path", "")).lower():
        initial_prompt = safe_prompt = None
        guardrails = resolve_model_guardrails(model, "mlxWhisper", "anime-whisper")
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
        **supported_options(hf_model.generate, {
            "condition_on_prev_tokens": guardrails["condition_on_previous_text"],
            "no_repeat_ngram_size": guardrails["no_repeat_ngram_size"],
        }, config=hf_model.generation_config),
    }
    if safe_prompt is not None and not guardrails["blocks_initial_prompt"]:
        prompt_ids = processor.get_prompt_ids(safe_prompt, return_tensors="pt")
        generate_kwargs["prompt_ids"] = prompt_ids.to(device)

    return asr, generate_kwargs, guardrails, vad_pad


def _call_transformers_whisper(
    wav_path: str,
    *,
    model: str,
    source_language: str,
    output_dir: Path,
    family: str | None = None,
    initial_prompt: str | None = None,
    silence_padding_seconds: float | None = None,
    loaded: tuple[Any, dict[str, Any], dict[str, Any], float] | None = None,
) -> list[dict[str, Any]]:
    """Runs Hugging Face Transformers Whisper models on Apple Silicon MPS/CPU with hard guardrails:
    - `kotoba-tech/kotoba-whisper-v2.2`: language hints, VAD chunking, optional 0.5 s silence padding, pyannote disabled.
    - Anime Whisper with PyTorch weights: HARD BLOCK on `initial_prompt`, forced VAD <= 28 s and `no_repeat_ngram_size=5`.
    - Both run with `condition_on_prev_tokens=False`, the transformers name for `condition_on_previous_text`."""
    if loaded is None:
        asr, generate_kwargs, guardrails, vad_pad = _load_transformers_whisper(
            model=model,
            source_language=source_language,
            family=family,
            initial_prompt=initial_prompt,
            silence_padding_seconds=silence_padding_seconds,
        )
    else:
        asr, generate_kwargs, guardrails, vad_pad = loaded

    vad_specs = segment_audio_with_vad(
        Path(wav_path),
        output_dir / f"vad_segments_{Path(wav_path).stem}",
        max_segment_seconds=int(guardrails["max_vad_seconds"]),
        silence_padding_seconds=vad_pad,
    )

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
                rel_start_ms = max(0, parse_timestamp_to_ms(ts[0], assume_seconds=True) - seg_spec.pad_ms)
                raw_end = ts[1]
                if raw_end is None:
                    rel_end_ms = max(rel_start_ms + 200, seg_spec.end_offset_ms - seg_spec.start_offset_ms)
                else:
                    rel_end_ms = max(rel_start_ms + 100, parse_timestamp_to_ms(raw_end, assume_seconds=True) - seg_spec.pad_ms)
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


def _require_remote_code(model: str, approved: str, allow_custom: bool) -> None:
    if (model != approved and allow_custom is not True) or Path(model).exists() or not re.fullmatch(
        r"[\w.-]+/[\w.-]+", model, flags=re.ASCII
    ) or any(part in {".", ".."} for part in model.split("/")):
        raise Stage15ProviderError("Custom ASR repository code requires explicit opt-in in Advanced Parameters.")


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
    if not callable(transcribe_fn):
        from haas_mlx.longform import transcribe_text
        from haas_mlx.transcribe import load_waveform
        from huggingface_hub import snapshot_download
        import sentencepiece as spm

        root = Path(model) if Path(model).is_dir() else Path(snapshot_download(repo_id=model))
        tokenizer = spm.SentencePieceProcessor(model_file=str(root / "tokenizer.model"))
        network = haas_mlx.HaasModel.load(str(root))
        try:
            text = transcribe_text(network, load_waveform(Path(wav_path)), tokenizer)
            with wave.open(wav_path, "rb") as audio:
                duration = audio.getnframes() / audio.getframerate()
            return [{"start": 0.0, "end": duration, "text": text}] if text else []
        finally:
            del network, tokenizer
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


def _moss_prompt(source_language: str, vocabulary: str | None) -> str:
    prompt = "Transcribe the audio with timestamps and speaker labels."
    if source_language:
        prompt += f" Language: {source_language}."
    if vocabulary:
        prompt += f"\n热词提示：{vocabulary[:900]}"
    return prompt


_without_repository_code = without_repository_code


def _load_moss(model: str) -> Any:
    return _load_mlx_audio(model, "MOSS")


def _load_mlx_audio(model: str, name: str) -> Any:
    """Pass a Path so mlx-audio bypasses Hub resolution, and refuse missing or unexpected weights."""
    folder = _local_model_folder(model)
    try:
        from mlx_audio.stt import load  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            f"{name} needs mlx-audio, which is not installed. Install the Audio STT extra in Settings > Dependencies."
        ) from exc
    try:
        with _without_repository_code():
            return load(folder, strict=True)
    except (OSError, KeyError, ValueError) as exc:
        raise Stage15ProviderError(
            f"{name} could not load. Delete {folder.name} in Settings > Dependencies and download it again. ({redact(str(exc))[:300]})"
        ) from exc


def qwen_max_tokens_for_duration(duration_ms: int) -> int:
    """Scales Qwen3-ASR MLX `max_tokens` proportionally to clip duration (generous Japanese
    speech ceiling per second, bounded to `[24, 512]`) so noisy/BGM clips cannot spiral into
    hundreds of repeated katakana tokens."""
    clip_seconds = max(0.25, float(max(0, int(duration_ms))) / 1000.0)
    return max(24, min(512, int(math.ceil(clip_seconds * 16.0)) + 16))


def is_degenerate_asr_repetition(text: str) -> bool:
    """Detects runaway ASR decoding loops (e.g. `ァァァァ...`, `ーーーー...`, repeated n-grams,
    or abnormally high zlib compression ratio) so Qwen3-ASR MLX retries cleanly or drops pure BGM noise."""
    compact = re.sub(r"\s+", "", str(text or ""))
    if not compact:
        return False
    # 10+ consecutive identical non-whitespace characters (e.g. `ァァァァァァァァァァ`).
    if _DEGENERATE_CHAR_RUN_RE.search(compact):
        return True
    # Repeated substring of 1..24 characters appearing 5+ times in a row.
    for match in _DEGENERATE_NGRAM_RUN_RE.finditer(compact):
        run_len = len(match.group(0))
        if run_len >= 16 or (len(compact) >= 12 and run_len * 2 >= len(compact)):
            return True
    raw_bytes = compact.encode("utf-8")
    if len(raw_bytes) >= 36:
        compressed = zlib.compress(raw_bytes, level=6)
        if compressed and (len(raw_bytes) / float(len(compressed))) > QWEN_DEGENERATE_COMPRESSION_LIMIT:
            return True
    return False


def _qwen_options(
    generate: Callable[..., Any],
    terms: list[str],
    *,
    duration_ms: int | None = None,
    retry: bool = False,
) -> dict[str, Any]:
    accepted = inspect.signature(generate).parameters
    accepts_var_kw = any(p.kind == inspect.Parameter.VAR_KEYWORD for p in accepted.values())

    def supports(name: str) -> bool:
        return name in accepted or accepts_var_kw

    options: dict[str, Any] = {}
    if supports("max_tokens"):
        options["max_tokens"] = qwen_max_tokens_for_duration(duration_ms) if duration_ms is not None else 512
    if supports("prefill_step_size") and (step := mlx_memory_policy().prefill_step_size):
        options["prefill_step_size"] = step
    if supports("repetition_penalty"):
        options["repetition_penalty"] = 1.25 if retry else 1.08
    if supports("repetition_context_size"):
        options["repetition_context_size"] = 64
    if supports("temperature"):
        options["temperature"] = 0.2 if retry else 0.0
    if retry and supports("top_p"):
        options["top_p"] = 0.9
    hotwords: list[str] = []
    remaining = 900
    for term in terms:
        if len(term) <= remaining:
            hotwords.append(term)
            remaining -= len(term) + 2
    if hotwords:
        # mlx-audio 0.6.9 folds hotwords into system_prompt. Never assume **kwargs consumes context.
        for key in ("hotwords", "context", "system_prompt", "prompt"):
            if key in accepted:
                options[key] = hotwords if key == "hotwords" else ", ".join(hotwords)
                break
    return options


def _qwen_extract_clean_text(result: Any) -> str | None:
    language = getattr(result, "language", "Japanese")
    if not language or (isinstance(language, list) and not any(language)):
        return None
    text = (getattr(result, "text", None) or "").strip()
    if not text or text.startswith("language None<asr_text>"):
        return None
    return text


def _qwen_window(
    spec: AudioChunkSpec,
    loaded: Any,
    options: dict[str, Any],
    *,
    terms: list[str] | None = None,
) -> dict[str, Any] | None:
    """Qwen recognizes text only. The speech window owns both endpoints, even if a backend returns segments.
    Scales `max_tokens` to clip duration and retries/drops degenerate repetition loops cleanly."""
    import numpy as np

    audio = _pcm_samples(spec.path, "Qwen3-ASR")
    duration_ms = spec.end_offset_ms - spec.start_offset_ms
    if duration_ms <= 0 or not audio.size or not np.isfinite(audio).all() or not audio.any():
        return None

    accepted = inspect.signature(loaded.generate).parameters
    accepts_var_kw = any(p.kind == inspect.Parameter.VAR_KEYWORD for p in accepted.values())
    call_options = dict(options)
    if "max_tokens" in accepted or accepts_var_kw:
        call_options["max_tokens"] = qwen_max_tokens_for_duration(duration_ms)

    result = loaded.generate(audio, language="Japanese", **call_options)
    text = _qwen_extract_clean_text(result)
    if not text:
        return None

    if is_degenerate_asr_repetition(text):
        logging.warning("qwen3_degenerate_repetition_detected retrying with stronger penalty/temperature")
        retry_options = _qwen_options(loaded.generate, terms or [], duration_ms=duration_ms, retry=True)
        for key in ("hotwords", "context", "system_prompt", "prompt", "prefill_step_size"):
            if key in call_options and key not in retry_options:
                retry_options[key] = call_options[key]
        retry_result = loaded.generate(audio, language="Japanese", **retry_options)
        retry_text = _qwen_extract_clean_text(retry_result)
        if not retry_text or is_degenerate_asr_repetition(retry_text):
            logging.warning("qwen3_degenerate_repetition_dropped pure BGM/noise loop rejected")
            return None
        text = retry_text

    item: dict[str, Any] = {
        "startMs": spec.start_offset_ms,
        "endMs": spec.end_offset_ms,
        "text": text,
        "language": "jpn",
    }
    if spec.cue_id:
        item["cueID"] = spec.cue_id
    return item


def _call_moss_diarize_mlx(
    wav_path: str, *, loaded: Any, source_language: str, vocabulary: str | None = None,
) -> list[dict[str, Any]]:
    result = loaded.generate(
        _pcm_samples(wav_path, "MOSS"),
        prompt=_moss_prompt(source_language, vocabulary),
        max_tokens=2048,
        temperature=0.0,
        # As in the model card, the penalty covers everything so far. mlx-audio looks back 100 tokens by default.
        repetition_penalty=1.10,
        repetition_context_size=1 << 16,
    )
    return parse_moss_transcript(str(result.text or ""), default_language=source_language or "und")


def _call_faster_whisper(
    wav_path: str,
    *,
    model: str,
    source_language: str,
    initial_prompt: str | None = None,
    loaded: Any | None = None,
) -> list[dict[str, Any]]:
    wm = loaded
    if wm is None:
        try:
            from faster_whisper import WhisperModel  # type: ignore[import-not-found]
        except ImportError as exc:
            raise Stage15ProviderError(
                "faster-whisper is not installed in the Python worker environment."
            ) from exc
        wm = WhisperModel(model, device="cpu", compute_type="int8")

    whisper_lang = whisper_iso639_1(source_language) if source_language else None
    segments_iter, _info = wm.transcribe(
        wav_path, language=whisper_lang, vad_filter=True, word_timestamps=True,
        initial_prompt=sanitize_initial_prompt(initial_prompt, model), condition_on_previous_text=False,
    )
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


def _call_whisper_cpp(wav_path: str, *, model: str, source_language: str, output_dir: Path, initial_prompt: str | None = None) -> list[dict[str, Any]]:
    binary = shutil.which("whisper-cli") or shutil.which("whisper-cpp")
    if not binary:
        raise Stage15ProviderError("whisper-cli / whisper-cpp was not found on PATH.")
    out_prefix = Path(tempfile.mkdtemp(dir=output_dir, prefix="whisper-")) / "result"
    cmd = [
        binary,
        "-m",
        model,
        "-f",
        wav_path,
        "-l",
        whisper_iso639_1(source_language) if source_language else "auto",
        "-oj",
        "-of",
        str(out_prefix),
    ]
    if prompt := sanitize_initial_prompt(initial_prompt, model):
        cmd.extend(["--prompt", prompt[:900]])
    proc = subprocess.run(cmd, env=local_subprocess_environment(), capture_output=True, text=True, check=False, timeout=1800)
    if proc.returncode != 0:
        raise Stage15ProviderError(f"whisper.cpp failed ({proc.returncode}): {proc.stderr.strip()}")
    json_path = Path(f"{out_prefix}.json")
    if not json_path.is_file():
        raise Stage15ProviderError("whisper.cpp exited cleanly but did not write JSON output.")
    parsed = read_json(json_path)
    return list(parsed.get("transcription") or [])


def _gemini_ms(value: Any) -> int:
    return parse_timestamp_to_ms(str(value or "0").removesuffix("s"), assume_seconds=True)


def _gemini_segments(response: Any, duration_ms: int, language: str) -> list[dict[str, Any]]:
    """The SDK exposes Transcription per candidate part, with protobuf Duration strings."""
    candidates = getattr(response, "candidates", None) or []
    parts = getattr(getattr(candidates[0], "content", None), "parts", None) if candidates else None
    turns = [part.audio_transcription for part in parts or [] if getattr(part, "audio_transcription", None)]
    if not turns:
        text = (getattr(response, "text", None) or "").strip()
        if not text:
            raise Stage15ProviderError("Gemini returned no audio transcription.")
        return [{"text": text, "startMs": 0, "endMs": duration_ms}]

    result = []
    for turn in turns:
        lang = getattr(turn, "language_code", None) or language
        speaker = getattr(turn, "speaker_label", None)
        text = (getattr(turn, "text", None) or "").strip()
        words = []
        for word in getattr(turn, "words", None) or []:
            token = getattr(word, "word", None)
            if token and token.strip():
                words.append({"word": token, "startMs": _gemini_ms(word.start_offset),
                              "endMs": _gemini_ms(word.end_offset)})
        if not words or not words[-1]["endMs"]:
            if text:
                result.append({"text": text, "language": lang, "speakerLabel": speaker,
                               "startMs": _gemini_ms(getattr(turn, "start_offset", None)),
                               "endMs": _gemini_ms(getattr(turn, "end_offset", None)) or duration_ms})
            continue

        # Keep punctuation and spacing from the transcript when the word spans align.
        positions = []
        cursor = 0
        for w in words:
            token = w["word"].strip()
            position = text.find(token, cursor)
            if position < 0:
                positions = []
                break
            positions.append(position)
            cursor = position + len(token)
        if positions:
            positions[0] = 0
            positions.append(len(text))

        start = 0
        for idx, word in enumerate(words):
            next_word = words[idx + 1] if idx + 1 < len(words) else None
            if (next_word and next_word["endMs"] - words[start]["startMs"] <= 6000
                    and next_word["startMs"] - word["endMs"] < 650 and idx - start < 15
                    and not word["word"].rstrip().endswith(("。", "！", "？", ".", "!", "?"))):
                continue
            group = words[start:idx + 1]
            sep = "" if canonical_iso639_2(lang) in {"jpn", "zho"} else " "
            line = sep.join(w["word"].strip() for w in group)
            if positions:
                line = text[positions[start]:positions[idx + 1]].strip() or line
            result.append({"text": line, "language": lang, "speakerLabel": speaker, "words": group,
                           "startMs": group[0]["startMs"], "endMs": group[-1]["endMs"]})
            start = idx + 1
    return result


def _call_gemini_stt_chunk(
    spec: AudioChunkSpec, *, model: str, api_key: str, hints: list[str], vocabulary: list[str],
    mode: str, diarization: bool, word_timestamp: bool, guarded: Callable, warn: Callable,
) -> Any:
    from google.genai import types

    model = canonical_model(model)
    client = gemini_client(api_key)
    audio_path = Path(spec.path)
    uploaded = None
    try:
        with _stt_audio(audio_path) as file:
            data = file.read(GEMINI_INLINE_BYTES + 1)
        if len(data) <= GEMINI_INLINE_BYTES:
            audio = types.Part.from_bytes(data=data, mime_type="audio/wav")
        else:
            del data
            uploaded = client.files.upload(file=str(audio_path))
            audio = uploaded
            deadline = time.monotonic() + 120
            while True:
                state = getattr(audio, "state", None)
                status = str(getattr(state, "name", state)).upper()
                if status == "ACTIVE":
                    break
                if status == "FAILED" or time.monotonic() >= deadline:
                    raise Stage15ProviderError("Gemini audio upload failed or timed out before activation.")
                time.sleep(1)
                remaining_ms = max(1, int((deadline - time.monotonic()) * 1000))
                audio = client.files.get(
                    name=uploaded.name, config={"http_options": {"timeout": min(10_000, remaining_ms)}},
                )

        options: dict[str, Any] = {"mode": mode, "word_timestamp": word_timestamp, "diarization": diarization}
        if hints:
            options["language_codes"] = hints
        if vocabulary:
            options["custom_vocabulary"] = vocabulary

        def generate() -> Any:
            config = types.GenerateContentConfig(audio_transcription_config=types.AudioTranscriptionConfig(**options))
            return guarded(lambda: client.models.generate_content(model=model, contents=[audio], config=config))

        try:
            return generate()
        except Exception as exc:
            status = (getattr(exc, "code", None) or getattr(exc, "status_code", None)
                      or getattr(getattr(exc, "response", None), "status_code", None))
            detail = str(exc).lower()
            if not (status == 400 and vocabulary and (word_timestamp or diarization)
                    and ("vocab" in detail or "adaptation_phrases" in detail)):
                raise
            warn("stt_vocabulary_incompatible", "Gemini rejected vocabulary with timing or speakers. Retrying without vocabulary.")
            del options["custom_vocabulary"]
            return generate()
    except Exception as exc:
        capture(exc, "api_error", model=model)
        raise
    finally:
        if uploaded is not None:
            try:
                client.files.delete(name=uploaded.name)
            except Exception as exc:
                capture(exc, "cleanup_error")
                try:
                    warn("stt_file_cleanup_failed", "Gemini could not confirm deletion of the uploaded audio.")
                except Exception as warning_error:
                    capture(warning_error, "cleanup_error")
        safe_close(client)


def _call_openai_compatible_stt(
    audio_path: str, *, model: str, hints: list[str], base_url: str | None, api_key: str,
    vocabulary: list[str], prompt: str | None = None,
) -> str:
    try:
        with _stt_audio(audio_path, OPENAI_MAX_BYTES):
            pass
    except OverflowError as exc:
        raise Stage15ProviderError("STT chunk exceeds the safe 24 MB upload limit.") from exc
    cleaned_base = validate_base_url(base_url or "https://api.openai.com/v1")
    if cleaned_base.endswith("/audio/transcriptions"):
        endpoint = cleaned_base
    elif cleaned_base.endswith("/v1"):
        endpoint = f"{cleaned_base}/audio/transcriptions"
    else:
        endpoint = f"{cleaned_base}/v1/audio/transcriptions"

    headers = {"Authorization": f"Bearer {api_key}"} if api_key else {}
    languages = list(dict.fromkeys(whisper_iso639_1(code) for code in hints))
    # httpx encodes list values as repeated multipart fields. Only GPT accepts plural languages.
    data: dict[str, Any] = {"model": model}
    if model.lower() == "gpt-transcribe":
        if languages:
            data["languages[]"] = languages
        if vocabulary:
            data["keywords[]"] = vocabulary
        if prompt:
            data["prompt"] = prompt[:900]
    else:
        data["response_format"] = "verbose_json"
        if "whisper" in model.lower():
            data["timestamp_granularities[]"] = ["segment", "word"]
        if languages:
            data["language"] = languages[0]
        elif "anime-whisper" in model.lower():
            data["language"] = "ja"
        safe_prompt = sanitize_initial_prompt(", ".join(vocabulary)[:900], model)
        if "moss-transcribe-diarize" in model.lower():
            data["prompt"] = _moss_prompt(languages[0] if languages else "", safe_prompt)
        elif safe_prompt:
            data["prompt"] = safe_prompt

    with _stt_audio(audio_path, OPENAI_MAX_BYTES) as audio_file:
        files = {"file": (Path(audio_path).name, audio_file, "audio/wav")}
        resp = post(endpoint, headers=headers, data=data, files=files, timeout=300.0, trust_env=False)
        if resp.status_code == 429:
            from multi_lock_on_system_worker.rate_limit import RateLimitError

            retry_hdr = resp.headers.get("Retry-After")
            retry_s = float(retry_hdr) if retry_hdr and retry_hdr.replace(".", "", 1).isdigit() else None
            raise RateLimitError(resp.text or "429 Too Many Requests", status_code=429, retry_after_seconds=retry_s)
        resp.raise_for_status()
        return resp.text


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
        local_models: dict[str, Any] = {}
        try:
            raw = _call_local_mlx_or_ollama(
                prompt, model=model, base_url=base_url, temperature=0.0, local_models=local_models
            )
        finally:
            local_models.clear()
            del local_models
            release_accelerator_memory("stage15_tie_breaker")
        return parse_tie_breaker_response(raw)

    # Cloud LLM default (Gemini or OpenAI-compatible)
    if (model or "").lower().startswith("gemini") or not model:
        raw = _call_gemini_text(
            prompt,
            model=model or "gemini-helium",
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


ChunkMerge = Callable[[list[tuple[AudioChunkSpec, list[dict[str, Any]]]]], list[dict[str, Any]]]


def _stitch_and_merge_chunks(
    chunk_results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]],
    *,
    legacy_merge: ChunkMerge,
    stitched_merge: ChunkMerge,
    wav_file: Path | None,
    mode: str,
    source: str,
    on_status: Callable[[str], None] | None,
    on_memory: Callable[[MemoryReleaseReport], None] | None,
) -> tuple[list[dict[str, Any]], dict[str, Any] | None, list[dict[str, Any]]]:
    """11C-3b Level 3: stitches multi-chunk diarized speaker labels into episode-wide IDs, then merges.

    Single-chunk, unlabeled, or `speakerStitchingMode: off` runs keep the caller's pre-11C-3b merge exactly.
    12-14b: also returns additive per-episode `speaker_centroids` (reusing WavLM centroids when available).
    """
    has_speakers = any(seg.get("speakerLabel") for _spec, segs in chunk_results for seg in segs)
    valid_wav = wav_file if wav_file is not None and wav_file.is_file() else None
    labeled_multi = len(chunk_results) > 1 and has_speakers
    if not labeled_multi or mode == "off":
        merged = legacy_merge(chunk_results)
        centroids = (
            extract_speaker_centroids(
                merged,
                wav_path=valid_wav,
                mode=mode,
                on_memory=on_memory,
            )
            if has_speakers
            else []
        )
        return merged, None, centroids

    stitched = stitch_speakers_across_chunks(
        chunk_results,
        wav_path=valid_wav,
        mode=mode,
        source=source,
        on_progress=on_status,
        on_memory=on_memory,
    )
    merged = stitched_merge(stitched.chunk_results)
    report_payload = stitched.report.to_payload()
    embeddings_by_speaker: dict[str, Any] = {}
    for row in stitched.report.speaker_centroids:
        sid = row.get("speaker_id")
        emb = row.get("embedding")
        if isinstance(sid, str) and isinstance(emb, list) and emb:
            embeddings_by_speaker[sid] = emb
    centroids = build_speaker_centroids(
        merged,
        embeddings_by_speaker=embeddings_by_speaker or None,
        wav_path=valid_wav,
    )
    if centroids:
        report_payload["speaker_centroids"] = [dict(row) for row in centroids]
    return merged, report_payload, centroids


def _confined_output(value: Any, internal_roots: Sequence[Path]) -> Path:
    try:
        return confined_directory(value, trusted_roots(*internal_roots), "stage15")
    except ValueError as exc:
        raise Stage15ProviderError(f"Stage 1.5 output folder rejected: {exc}") from exc


def run_stage15_stt(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    provider_call: Callable[[AudioChunkSpec, str, str], Any] | None = None,
    moss_provider_call: Callable[[AudioChunkSpec, str], Any] | None = None,
    tie_breaker_call: Callable[[str], str] | None = None,
    cancelled: Callable[[], bool] | None = None,
    sleep_fn: Callable[[float], None] | None = None,
    internal_roots: Sequence[Path] = (),
) -> dict[str, Any]:
    """Executes Stage 1.5 Audio Speech-to-Text across all supported engines with canonical output,
    chunked cloud checkpointing & rate-limit recovery, and explicit MLX Metal cache release.

    `internal_roots` are private folders of the calling worker code. They never come from a request."""
    # 20q (S-189): `checkpointed` makes the folder and writes into it, so the folder is checked before that.
    output_dir = _confined_output(payload.get("outputDir") or payload.get("checkpointDir"), internal_roots)
    return _checkpointed_stage15_stt(
        {**payload, "outputDir": str(output_dir)}, on_progress=on_progress, on_memory=on_memory, on_rate_limited=on_rate_limited,
        provider_call=provider_call, moss_provider_call=moss_provider_call, tie_breaker_call=tie_breaker_call,
        cancelled=cancelled, sleep_fn=sleep_fn, internal_roots=(*internal_roots, output_dir),
    )


@checkpointed("stage15_stt")
def _checkpointed_stage15_stt(payload: dict[str, Any], **options: Any) -> dict[str, Any]:
    # Only checkpoint JSON and the original WAV need to survive pauses. Never retain speech crops.
    with tempfile.TemporaryDirectory(prefix="mlos-stt-") as scratch:
        return _run_stage15_stt(payload, Path(scratch), **options)


def _run_stage15_stt(
    payload: dict[str, Any], scratch: Path, *,
    on_progress: Callable | None, on_memory: Callable | None, on_rate_limited: Callable | None,
    provider_call: Callable | None, moss_provider_call: Callable | None, tie_breaker_call: Callable | None,
    sleep_fn: Callable | None, cancelled: Callable[[], bool] | None, internal_roots: Sequence[Path] = (),
) -> dict[str, Any]:
    engine = str(payload.get("engine") or "mlxWhisper")
    source_language = str(payload.get("sourceLanguage") or "jpn")
    hints = _language_hints(payload)
    hint = hints[0] if hints else ""
    canon_lang = canonical_iso639_2(hint or source_language)
    mode = str(payload.get("geminiTranscribeMode") or "verbatim").upper()
    diarization = mode == "VERBATIM" and payload.get("geminiTranscribeEnableDiarization", True)
    word_timestamp = mode == "VERBATIM" and payload.get("geminiTranscribeEnableWordTimestamps", True)
    model = canonical_model(resolve_stt_model(engine, str(payload.get("model") or ""), source_language))
    audio_wav_path = str(payload.get("audioWavPath") or "")
    output_dir = _confined_output(payload.get("outputDir"), internal_roots)
    base_url = optional_base_url(payload.get("baseURL"))
    glossary = list(payload.get("glossary") or [])
    chunk_seconds = min(600, max(10, int(payload.get("chunkDurationSeconds", 300))))
    overlap_seconds = min(chunk_seconds // 4, max(0, int(payload.get("chunkOverlapSeconds", 5))))
    silence_padding_raw = payload.get("silencePaddingSeconds")
    silence_padding_seconds: float | None = min(2.0, max(0.0, float(silence_padding_raw))) if silence_padding_raw is not None else None
    checkpoint_fp = fingerprint_for(payload)
    max_wait_s = float(payload.get("maxRateLimitWaitSeconds") or 900.0)
    daily_action = str(payload.get("dailyQuotaAction") or "pause").lower()
    fallback_engine = payload.get("fallbackEngine")
    fallback_model = canonical_model(str(payload.get("fallbackModel") or ""))
    fallback_base_url = optional_base_url(payload.get("fallbackBaseURL"))
    mock_responses: list[str] | None = payload.get("mockChunkResponses")
    mock_iter = iter(mock_responses) if isinstance(mock_responses, list) else None
    enable_moss_second_pass = bool(payload.get("enableMossSecondPass"))
    moss_execution_mode = str(payload.get("mossExecutionMode") or "local_sequential")
    moss_model = str(payload.get("mossModel") or MOSS_DIARIZE_REPO)
    moss_base_url = optional_base_url(payload.get("mossBaseURL"))
    moss_reconciliation_mode = str(payload.get("mossReconciliationMode") or "auto_heuristics")
    tie_breaker_engine = str(payload.get("tieBreakerEngine") or "cloudLLM")
    tie_breaker_model = canonical_model(str(payload.get("tieBreakerModel") or "gemini-helium"))
    tie_breaker_base_url = optional_base_url(payload.get("tieBreakerBaseURL"))
    mock_moss_responses: list[str] | None = payload.get("mockMossChunkResponses")
    mock_tie_breaker_response: str | None = payload.get("mockTieBreakerResponse")
    stitching_mode = str(payload.get("speakerStitchingMode") or "auto").strip().lower()
    if stitching_mode not in STITCHING_MODES:
        stitching_mode = "auto"
    speaker_stitching: dict[str, Any] | None = None
    vocal_isolation_mode = normalize_vocal_isolation_mode(payload.get("vocalIsolationMode"))
    vocal_isolation_applied = False
    vocal_isolation_backend = "none"
    vocal_isolation_warning: str | None = None
    vocal_isolation_memory_released = False

    last_progress = 0.0

    def _emit_progress(fraction: float, current: int, total: int, message: str) -> None:
        nonlocal last_progress
        if on_progress is None:
            return
        clamped = max(last_progress, min(1.0, max(0.0, float(fraction))))
        last_progress = clamped
        on_progress(clamped, current, total, message)

    if engine == "disabled":
        _emit_progress(1.0, 1, 1, "Stage 1.5 Audio STT disabled — skipped.")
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

    family = str(payload.get("asrFamily") or payload.get("family") or "")
    allow_custom = payload.get("allowCustomRemoteCode") is True
    primary_guardrails = resolve_model_guardrails(model, engine, family)
    is_gemini = engine == "cloudSTT" and model.lower().startswith("gemini")
    native_speakers = diarization if is_gemini else primary_guardrails["supports_diarization"]
    if primary_guardrails["is_linux_cuda_only"]:
        raise Stage15ProviderError(
            f"{model} requires Linux/CUDA (flash-linear-attention) and cannot run locally on macOS. "
            f"Switch to {HAAS_MLX_REPO} locally or select Engine: LAN / Remote Server."
        )

    is_moss = primary_guardrails["family"] == "moss-transcribe-diarize-ja-anime"
    if is_moss:
        min_c = int(primary_guardrails["min_chunk_seconds"] or 60)
        max_c = int(primary_guardrails["max_chunk_seconds"] or 180)
        default_c = int(primary_guardrails["recommended_chunk_seconds"] or 120)
        chunk_seconds = max(min_c, min(max_c, chunk_seconds if min_c <= chunk_seconds <= max_c else default_c))

    wav_file = Path(audio_wav_path) if audio_wav_path else None
    if wav_file is not None and os.path.lexists(wav_file):
        # 21v (S-187): isolation, slices and providers all read this copy, so nobody can swap the sound under them.
        wav_file = _private_wav(wav_file, trusted_roots(*internal_roots), scratch / "input")

    effective_wav_file = wav_file
    if vocal_isolation_mode != "off" and wav_file is not None and wav_file.is_file():
        _emit_progress(0.05, 0, 1, f"Isolating vocals before STT ({vocal_isolation_mode})…")
        try:
            iso_result = isolate_vocals(
                wav_file,
                output_dir / "vocal_isolated",
                mode=vocal_isolation_mode, cancelled=cancelled,
                on_memory=on_memory,
            )
        except VocalIsolationError as exc:
            raise Stage15ProviderError(f"Vocal isolation failed: {exc}") from exc
        effective_wav_file = _private_wav(iso_result.output_wav_path, [output_dir], scratch / "vocal_isolated")
        vocal_isolation_applied = iso_result.applied
        vocal_isolation_backend = iso_result.backend
        vocal_isolation_warning = iso_result.warning
        vocal_isolation_memory_released = iso_result.memory_released
        if vocal_isolation_warning:
            _emit_progress(0.08, 0, 1, f"Warning (vocal_isolation_fallback): {vocal_isolation_warning}")

    if primary_guardrails["backend"] == "qwen3_asr_mlx":
        # VAD windows never overlap. Two adjacent utterances may legitimately repeat the same words.
        overlap_seconds = 0
    is_chunked_mode = engine == "cloudSTT" or is_moss
    raw_subtitle_cues = payload.get("subtitleCues")
    if raw_subtitle_cues is None:
        raw_subtitle_cues = payload.get("subtitle_cues")
    is_windowed = False

    use_per_cue = bool(primary_guardrails.get("per_cue_slicing"))
    transcribe_cue_ids = payload.get("transcribeCueIDs") if use_per_cue else None

    # Build chunk schedule:
    # - Per-cue tight spans (<= 26 s, clamped to neighbor midpoints) for chunk-level / non-timestamped
    #   ASR backends (Qwen3-ASR MLX, Anime Whisper MLX, Haas MLX) so consecutive cues attach strictly 1:1.
    # - Bounded merged subtitle windows (<= 26 s, isolating OP/ED music) for timestamped ASR backends.
    # - Full-audio fallback only when zero subtitle cues are supplied.
    chunks: list[AudioChunkSpec] = []
    if effective_wav_file is not None and effective_wav_file.is_file():
        with wave.open(str(effective_wav_file), "rb") as wf:
            media_duration_ms = int(round((wf.getnframes() * 1000.0) / max(1, wf.getframerate())))
        if isinstance(raw_subtitle_cues, list) and raw_subtitle_cues:
            subtitle_windows = (
                select_cue_windows(build_per_cue_windows(raw_subtitle_cues, media_duration_ms=media_duration_ms), transcribe_cue_ids)
                if use_per_cue
                else build_subtitle_windows(raw_subtitle_cues, media_duration_ms=media_duration_ms)
            )
            if subtitle_windows:
                chunks = slice_subtitle_windows(
                    effective_wav_file,
                    scratch / "subtitle_windows",
                    subtitle_windows,
                )
                if chunks:
                    is_windowed = True
                    overlap_seconds = 0
        if not is_windowed and transcribe_cue_ids is None:
            if is_gemini:
                overlap_seconds = 0
                chunks = _gemini_chunks(effective_wav_file, scratch / "chunks", diarization)
            elif engine in {"cloudSTT", "remoteLAN"} and not is_moss:
                overlap_seconds = 0
                chunks = _openai_chunks(effective_wav_file, scratch / "chunks", model)
            elif is_chunked_mode:
                chunks = split_wav_chunks(
                    effective_wav_file,
                    scratch / "chunks",
                    chunk_duration_seconds=chunk_seconds,
                    overlap_seconds=overlap_seconds,
                )
            else:
                chunks = [
                    AudioChunkSpec(
                        chunk_index=0,
                        start_offset_ms=0,
                        end_offset_ms=media_duration_ms,
                        path=str(effective_wav_file),
                    )
                ]
    elif mock_responses is not None or provider_call is not None:
        if isinstance(raw_subtitle_cues, list) and raw_subtitle_cues:
            subtitle_windows = (
                select_cue_windows(build_per_cue_windows(raw_subtitle_cues, media_duration_ms=payload.get("mediaDurationMs")), transcribe_cue_ids)
                if use_per_cue
                else build_subtitle_windows(raw_subtitle_cues, media_duration_ms=payload.get("mediaDurationMs"))
            )
            if subtitle_windows:
                is_windowed = True
                overlap_seconds = 0
                chunks = [
                    AudioChunkSpec(
                        chunk_index=i,
                        start_offset_ms=w.start_ms,
                        end_offset_ms=w.end_ms,
                        path=audio_wav_path or f"/tmp/virtual_window_{i + 1:04d}.wav",
                        window_index=w.window_index,
                        cue_ids=w.cue_ids,
                        cue_id=w.cue_id,
                    )
                    for i, w in enumerate(subtitle_windows)
                ]
        if not is_windowed and transcribe_cue_ids is None:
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
        if transcribe_cue_ids is None:
            atomic_write_json(output_dir / "stt.json", [])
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

    vocabulary = _vocabulary(payload, model, primary=True)
    moss_terms = _vocabulary(payload, moss_model, primary=False) if enable_moss_second_pass else []
    # The version tag and the cue IDs keep older worker checkpoints out.
    material = ["qa8_v4", checkpoint_fp, engine, model, canon_lang, hints, vocabulary, moss_terms, mode,
                diarization, word_timestamp, payload.get("prompt"), use_per_cue,
                [(c.start_offset_ms, c.end_offset_ms, c.cue_id) for c in chunks]]
    checkpoint_fp = hashlib.sha256(json.dumps(material, allow_nan=False).encode()).hexdigest()
    checkpoint_store = BatchCheckpointStore(
        output_dir,
        stage="stage15_stt",
        fingerprint=checkpoint_fp,
        total_batches=len(chunks),
    )

    active_engine = engine
    active_model = model
    active_base_url = base_url
    active_role = "PRIMARY"
    memory_released = False
    used_local_accelerator = active_engine in LOCAL_MEMORY_HEAVY_ENGINES
    chunk_results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]] = []

    def guarded(call: Callable[[], Any]) -> Any:
        return execute_with_rate_limit_guard(
            call, checkpoint=checkpoint_store, completed_batches=len(chunk_results), total_batches=len(chunks),
            max_total_wait_seconds=max_wait_s, on_rate_limited=on_rate_limited, sleep_fn=sleep_fn or time.sleep,
        )

    rejected_vocabulary = False

    def warn(code: str, message: str) -> None:
        nonlocal rejected_vocabulary
        if code == "stt_vocabulary_incompatible":
            rejected_vocabulary = True
        message = redact(message)
        logging.warning("%s", json.dumps({"code": code, "message": message}, allow_nan=False))
        done = len(chunk_results)
        _emit_progress(done / len(chunks), done, len(chunks), f"Warning ({code}): {message}")

    primary_moss = None
    qwen = None
    qwen_options: dict[str, Any] = {}
    hf_whisper_cache: dict[tuple[str, str], tuple[Any, dict[str, Any], dict[str, Any], float]] = {}
    faster_whisper_cache: dict[str, Any] = {}

    def _invoke_chunk(spec: AudioChunkSpec, cur_engine: str, cur_model: str, cur_base_url: str | None) -> list[dict[str, Any]]:
        nonlocal primary_moss, qwen, qwen_options
        guardrails = primary_guardrails if active_role == "PRIMARY" else resolve_model_guardrails(cur_model, cur_engine)
        if mock_iter is not None:
            try:
                raw = next(mock_iter)
            except StopIteration as exc:
                raise Stage15ProviderError("Exhausted mockChunkResponses.") from exc
            if guardrails["family"] == "moss-transcribe-diarize-ja-anime":
                segs = parse_moss_transcript(raw, default_language=canon_lang, offset_ms=spec.start_offset_ms)
            else:
                parsed = _parse_stt_json_response(raw)
                segs = normalize_stt_segments(parsed, default_language=canon_lang, offset_ms=spec.start_offset_ms)
            return _clamp_window_segments(segs, spec) if spec.window_index is not None else segs

        if provider_call is not None:
            raw_out = guarded(lambda: provider_call(spec, cur_engine, cur_model))
            if isinstance(raw_out, str):
                parsed = _parse_stt_json_response(raw_out)
            elif isinstance(raw_out, list):
                parsed = raw_out
            elif isinstance(raw_out, dict):
                parsed = list(raw_out.get("segments") or raw_out.get("transcription") or [])
            else:
                raise Stage15ProviderError(f"Unexpected STT provider output type: {type(raw_out).__name__}")
            segs = normalize_stt_segments(parsed, default_language=canon_lang, offset_ms=spec.start_offset_ms)
            return _clamp_window_segments(segs, spec) if spec.window_index is not None else segs

        terms = vocabulary if active_role == "PRIMARY" else _vocabulary(payload, cur_model, primary=False)
        if guardrails["blocks_initial_prompt"]:
            terms = []
        safe_prompt = sanitize_initial_prompt(", ".join(terms), cur_model)
        language = hint or ("ja" if guardrails["family"] == "anime-whisper" else "")

        if cur_engine == "mlxWhisper":
            if guardrails["is_linux_cuda_only"]:
                raise Stage15ProviderError(f"{cur_model} requires Linux/CUDA. Use {HAAS_MLX_REPO} locally.")
            backend = guardrails["backend"]
            if backend == "transformers_whisper":
                cache_key = (cur_model, language)
                if cache_key not in hf_whisper_cache:
                    hf_whisper_cache[cache_key] = _load_transformers_whisper(
                        model=cur_model,
                        source_language=language,
                        family=guardrails["family"],
                        initial_prompt=safe_prompt,
                        silence_padding_seconds=silence_padding_seconds,
                    )
                raw_items = _call_transformers_whisper(
                    spec.path, family=guardrails["family"], model=cur_model, source_language=language, output_dir=scratch,
                    initial_prompt=safe_prompt, silence_padding_seconds=silence_padding_seconds,
                    loaded=hf_whisper_cache[cache_key],
                )
            elif backend == "qwen3_asr_mlx":
                _local_model_folder(cur_model)
                if is_windowed and use_per_cue and (spec.end_offset_ms - spec.start_offset_ms) <= guardrails["max_vad_seconds"] * 1000:
                    # Per-cue tightly sliced window: transcribe directly 1:1 without merging or dropping quiet dialogue.
                    windows = [
                        AudioChunkSpec(
                            chunk_index=0,
                            start_offset_ms=0,
                            end_offset_ms=spec.end_offset_ms - spec.start_offset_ms,
                            path=spec.path,
                            window_index=spec.window_index,
                            cue_ids=spec.cue_ids,
                            cue_id=spec.cue_id,
                        )
                    ]
                else:
                    # Full-audio fallback or long unwindowed chunk: VAD pre-segmentation <= 28 s.
                    windows = segment_audio_with_vad(
                        Path(spec.path),
                        scratch / f"vad_segments_qwen3_{spec.chunk_index}",
                        max_segment_seconds=guardrails["max_vad_seconds"],
                        skip_silence=True,
                    )
                raw_items = []
                for window in windows:
                    if cancelled and cancelled():
                        raise Stage15ProviderError("Qwen3-ASR transcription cancelled.")
                    if qwen is None:
                        qwen = _load_mlx_audio(cur_model, "Qwen3-ASR")
                        qwen_options = _qwen_options(qwen.generate, terms)
                    if item := _qwen_window(window, qwen, qwen_options, terms=terms):
                        raw_items.append(item)
            elif backend == "haas_mlx":
                raw_items = _call_haas_mlx(spec.path, model=cur_model, source_language=language)
            elif backend == "moss_diarize_mlx":
                if primary_moss is None:
                    primary_moss = _load_moss(cur_model)
                raw_items = _call_moss_diarize_mlx(
                    spec.path, loaded=primary_moss, source_language=language, vocabulary=safe_prompt,
                )
            elif guardrails["family"] == "anime-whisper":
                raw_items = _call_anime_whisper_mlx(spec.path, model=cur_model, output_dir=scratch / f"anime_{spec.chunk_index}")
            else:
                raw_items = _call_mlx_whisper(
                    spec.path, family=guardrails["family"], model=cur_model, source_language=language, initial_prompt=safe_prompt,
                )
        elif cur_engine == "fasterWhisper":
            if cur_model not in faster_whisper_cache:
                try:
                    from faster_whisper import WhisperModel  # type: ignore[import-not-found]
                except ImportError as exc:
                    raise Stage15ProviderError(
                        "faster-whisper is not installed in the Python worker environment."
                    ) from exc
                faster_whisper_cache[cur_model] = WhisperModel(cur_model, device="cpu", compute_type="int8")
            raw_items = _call_faster_whisper(
                spec.path, model=cur_model, source_language=language, initial_prompt=safe_prompt,
                loaded=faster_whisper_cache[cur_model],
            )
        elif cur_engine == "whisperCpp":
            raw_items = _call_whisper_cpp(
                spec.path, model=cur_model, source_language=language, output_dir=scratch, initial_prompt=safe_prompt,
            )
        elif cur_engine == "cloudSTT" and cur_model.lower().startswith("gemini"):
            key = resolve_api_key("gemini", cur_base_url, active_role)
            if not key:
                raise Stage15ProviderError("Missing Gemini credential for this endpoint.")
            response = _call_gemini_stt_chunk(
                spec, model=cur_model, api_key=key, hints=hints, vocabulary=[] if rejected_vocabulary else terms, mode=mode,
                diarization=diarization, word_timestamp=word_timestamp, guarded=guarded, warn=warn,
            )
            raw_items = _gemini_segments(response, spec.end_offset_ms - spec.start_offset_ms, canon_lang)
        elif cur_engine in {"cloudSTT", "remoteLAN"}:
            lan = cur_engine == "remoteLAN"
            key = resolve_api_key("remoteLAN" if lan else "openai", cur_base_url, active_role)
            if not lan and not key:
                raise Stage15ProviderError("Missing OpenAI credential for this endpoint.")
            # A quota fallback may arrive with an eight-hour Gemini window.
            parts = (_openai_chunks(Path(spec.path), scratch / "fallback_chunks", cur_model)
                     if active_role == "FALLBACK" else [replace(spec, start_offset_ms=0,
                         end_offset_ms=spec.end_offset_ms - spec.start_offset_ms)])
            results = []
            for part in parts:
                raw = guarded(lambda: _call_openai_compatible_stt(
                    part.path, model=cur_model, hints=hints, base_url=cur_base_url, api_key=key,
                    vocabulary=terms, prompt=payload.get("prompt") if active_role == "PRIMARY" and not guardrails["blocks_initial_prompt"] else None,
                ))
                offset = spec.start_offset_ms + part.start_offset_ms
                if guardrails["family"] == "moss-transcribe-diarize-ja-anime":
                    results.extend(parse_moss_transcript(raw, default_language=canon_lang, offset_ms=offset))
                    continue
                items = _parse_stt_json_response(raw)
                if len(items) == 1 and items[0].get("end") == 0:
                    items[0]["endMs"] = part.end_offset_ms - part.start_offset_ms
                    items[0]["startMs"] = 0
                results.extend(normalize_stt_segments(items, default_language=canon_lang, offset_ms=offset))
            return _clamp_window_segments(results, spec) if spec.window_index is not None else results
        else:
            raise Stage15ProviderError(f"Unsupported Stage 1.5 STT engine: {cur_engine}")
        segs = normalize_stt_segments(raw_items, default_language=canon_lang, offset_ms=spec.start_offset_ms)
        return _clamp_window_segments(segs, spec) if spec.window_index is not None else segs

    try:
        total_chunks = len(chunks)
        unit_label = "subtitle window" if is_windowed else "audio chunk"
        for idx, spec in enumerate(chunks):
            cached = checkpoint_store.load_batch(idx)
            if isinstance(cached, list):
                chunk_results.append((spec, cached))
                _emit_progress(
                    (idx + 1) / total_chunks,
                    idx + 1,
                    total_chunks,
                    f"Resumed {unit_label} {idx + 1} / {total_chunks} from checkpoint…",
                )
                continue

            if cancelled and cancelled():
                raise Stage15ProviderError("Stage 1.5 STT cancelled.")

            _emit_progress(
                idx / total_chunks,
                idx,
                total_chunks,
                f"Transcribing {unit_label} {idx + 1} / {total_chunks} ({active_engine})…"
                if total_chunks > 1
                else f"Transcribing audio ({active_engine} · {active_model})…",
            )

            try:
                segs = _invoke_chunk(spec, active_engine, active_model, active_base_url)
            except DailyQuotaExhaustedError as quota_exc:
                if daily_action == "fallback" and fallback_engine:
                    active_engine = str(fallback_engine)
                    active_model = resolve_stt_model(active_engine, str(fallback_model or ""), source_language)
                    active_base_url = fallback_base_url
                    active_role = "FALLBACK"
                    used_local_accelerator = used_local_accelerator or (active_engine in LOCAL_MEMORY_HEAVY_ENGINES)
                    _emit_progress(
                        idx / total_chunks,
                        idx,
                        total_chunks,
                        f"Cloud STT quota reached — falling back to {active_engine} ({active_model})…",
                    )
                    segs = _invoke_chunk(spec, active_engine, active_model, active_base_url)
                else:
                    partial = (
                        [seg for _, s_list in chunk_results for seg in s_list]
                        if is_windowed
                        else merge_chunk_segments(chunk_results, overlap_seconds=overlap_seconds)
                    )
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
            _emit_progress(
                (idx + 1) / total_chunks,
                idx + 1,
                total_chunks,
                f"Transcribed {unit_label} {idx + 1} / {total_chunks} ({len(segs)} segments)…",
            )

        checkpoint_store.write_manifest(
            status="completed",
            completed_batches=list(range(total_chunks)),
        )
    finally:
        del primary_moss
        hf_whisper_cache.clear()
        faster_whisper_cache.clear()
        if qwen is not None:
            qwen = None
            reclaim_mlx_memory()
        if used_local_accelerator:
            report = release_accelerator_memory(f"stage15_pass1_{active_engine}" if enable_moss_second_pass else f"stage15_{active_engine}")
            memory_released = report.released_any
            if on_memory:
                on_memory(report)

    def _stitch_status(fraction: float) -> Callable[[str], None] | None:
        if on_progress is None:
            return None
        return lambda message: _emit_progress(fraction, len(chunks), len(chunks), message)

    def _on_stitch_memory(report: MemoryReleaseReport) -> None:
        nonlocal memory_released
        memory_released = memory_released or report.released_any
        if on_memory:
            on_memory(report)

    def _report_stitch_warnings(report: dict[str, Any] | None, fraction: float) -> None:
        for item in (report or {}).get("warnings") or []:
            _emit_progress(fraction, len(chunks), len(chunks), f"Warning ({item['code']}): {redact(item['message'])}")

    # Level 3 speaker stitching runs strictly after Pass 1 unload so WavLM never stacks on ASR weights.
    def _plain_merge(results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]]) -> list[dict[str, Any]]:
        if is_windowed:
            flat = [seg for _, segs in results for seg in segs]
            flat.sort(key=lambda s: (s["startMs"], s["endMs"], s.get("windowIndex", -1)))
            return flat
        return merge_chunk_segments(results, overlap_seconds=overlap_seconds)

    def _pass1_legacy_merge(results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]]) -> list[dict[str, Any]]:
        if is_moss and len(results) > 1:
            return stitch_chunk_speakers(results, overlap_seconds=overlap_seconds)
        return _plain_merge(results)

    def _pass1_stitched_merge(results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]]) -> list[dict[str, Any]]:
        if is_moss:
            return merge_stitched_chunk_segments(results, overlap_seconds=overlap_seconds)
        return _plain_merge(results)

    merged_segments, speaker_stitching, speaker_centroids = _stitch_and_merge_chunks(
        chunk_results,
        legacy_merge=_pass1_legacy_merge,
        stitched_merge=_pass1_stitched_merge,
        wav_file=effective_wav_file,
        mode=stitching_mode,
        source="primary",
        on_status=_stitch_status(1.0),
        on_memory=_on_stitch_memory,
    )
    _report_stitch_warnings(speaker_stitching, 1.0)

    # Optional S-038 Pass 2: MOSS-Transcribe-Diarize-JA-Anime (strictly AFTER Pass 1 memory unload!)
    if enable_moss_second_pass and not native_speakers:
        moss_chunk_seconds = 120
        moss_overlap_seconds = 5
        moss_chunks: list[AudioChunkSpec]
        if effective_wav_file is not None and effective_wav_file.is_file():
            moss_chunks = split_wav_chunks(
                effective_wav_file,
                scratch / "moss_chunks",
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

        loaded_moss = None
        try:
            if used_local_moss and moss_chunks and moss_mock_iter is None and moss_provider_call is None:
                loaded_moss = _load_moss(moss_model)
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
                        hints=hints,
                        base_url=moss_base_url,
                        api_key=lan_key,
                        vocabulary=moss_terms,
                    )
                    m_segs = parse_moss_transcript(raw_lan, default_language=canon_lang, offset_ms=m_spec.start_offset_ms)
                else:
                    raw_m_items = _call_moss_diarize_mlx(
                        m_spec.path,
                        loaded=loaded_moss,
                        source_language=hint,
                        vocabulary=", ".join(moss_terms)[:900],
                    )
                    m_segs = normalize_stt_segments(raw_m_items, default_language=canon_lang, offset_ms=m_spec.start_offset_ms)
                moss_results.append((m_spec, m_segs))
        finally:
            del loaded_moss
            if used_local_moss:
                moss_report = release_accelerator_memory("stage15_pass2_moss")
                memory_released = memory_released or moss_report.released_any
                if on_memory:
                    on_memory(moss_report)

        if moss_results:
            stitched_moss, moss_stitching, moss_centroids = _stitch_and_merge_chunks(
                moss_results,
                legacy_merge=lambda results: stitch_chunk_speakers(results, overlap_seconds=moss_overlap_seconds),
                stitched_merge=lambda results: merge_stitched_chunk_segments(results, overlap_seconds=moss_overlap_seconds),
                wav_file=effective_wav_file,
                mode=stitching_mode,
                source="mossSecondPass",
                on_status=_stitch_status(0.92),
                on_memory=_on_stitch_memory,
            )
            _report_stitch_warnings(moss_stitching, 0.92)
            speaker_stitching = moss_stitching or speaker_stitching
            if moss_centroids:
                speaker_centroids = moss_centroids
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

    if payload.get("includeRomaji") and canon_lang == "jpn":
        from .hepburn import glossary_readings, romanize_japanese
        names = glossary_readings(glossary)
        for segment in merged_segments:
            segment["romanized"] = romanize_japanese(segment["text"], names=names)
    # A partial re-run has only the retimed cues. The app merges them, so the whole transcript stays on disk until then.
    if transcribe_cue_ids is None:
        atomic_write_json(output_dir / "stt.json", merged_segments)

    result: dict[str, Any] = {
        "segments": merged_segments,
        "provider": active_engine,
        "model": active_model,
        "language": canon_lang,
        "chunksProcessed": len(chunks),
        "completedBatches": len(chunks),
        "totalBatches": len(chunks),
        "memoryReleased": memory_released or vocal_isolation_memory_released,
        "pausedRateLimited": False,
        "vocalIsolationApplied": vocal_isolation_applied,
        "vocalIsolationBackend": vocal_isolation_backend,
    }
    if vocal_isolation_warning:
        result["vocalIsolationWarning"] = vocal_isolation_warning
    if speaker_stitching is not None:
        result["speakerStitching"] = speaker_stitching
    if speaker_centroids:
        result["speaker_centroids"] = speaker_centroids
    return result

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

from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.rate_limit import (
    BatchCheckpointStore,
    DailyQuotaExhaustedError,
    RateLimitEvent,
    execute_with_rate_limit_guard,
)

JAPANESE_DEFAULT_MLX_MODEL = "kaiinui/kotoba-whisper-v2.0-mlx"
MULTILINGUAL_FALLBACK_MLX_MODEL = "mlx-community/whisper-large-v3-turbo"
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


class Stage15ProviderError(RuntimeError):
    """Raised when a Stage 1.5 STT provider fails or cannot produce canonical segments."""


@dataclass(frozen=True)
class AudioChunkSpec:
    chunk_index: int
    start_offset_ms: int
    end_offset_ms: int
    path: str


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


def _call_mlx_whisper(wav_path: str, *, model: str, source_language: str) -> list[dict[str, Any]]:
    try:
        import mlx_whisper  # type: ignore[import-not-found]
    except ImportError as exc:
        raise Stage15ProviderError(
            "mlx-whisper is not installed. Install the Audio STT extra in Settings > Dependencies."
        ) from exc

    whisper_lang = whisper_iso639_1(source_language)
    kwargs: dict[str, Any] = {
        "path_or_hf_repo": model,
        "language": whisper_lang,
        "condition_on_previous_text": False,
        "word_timestamps": True,
    }
    try:
        result = mlx_whisper.transcribe(wav_path, **kwargs)
    except TypeError:
        kwargs.pop("word_timestamps", None)
        result = mlx_whisper.transcribe(wav_path, **kwargs)
    if isinstance(result, dict):
        return list(result.get("segments") or [])
    return []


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
) -> str:
    api_key = os.environ.get("GEMINI_API_KEY", "").strip()
    if not api_key:
        raise Stage15ProviderError("GEMINI_API_KEY is missing from the worker environment.")

    from google import genai
    from google.genai import types

    client = genai.Client(api_key=api_key)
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

    cleaned_base = (base_url or "https://api.openai.com/v1").rstrip("/")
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
    data: list[tuple[str, str]] = [
        ("model", model),
        ("language", whisper_iso639_1(source_language)),
        ("response_format", "verbose_json"),
        ("timestamp_granularities[]", "segment"),
        ("timestamp_granularities[]", "word"),
    ]
    if prompt_terms:
        data.append(("prompt", prompt_terms[:800]))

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


def run_stage15_stt(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    provider_call: Callable[[AudioChunkSpec, str, str], Any] | None = None,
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
    base_url = payload.get("baseURL")
    glossary = list(payload.get("glossary") or [])
    chunk_seconds = int(payload.get("chunkDurationSeconds") or 300)
    overlap_seconds = int(payload.get("chunkOverlapSeconds") or 5)
    checkpoint_fp = str(payload.get("checkpointFingerprint") or "")
    max_wait_s = float(payload.get("maxRateLimitWaitSeconds") or 900.0)
    daily_action = str(payload.get("dailyQuotaAction") or "pause").lower()
    fallback_engine = payload.get("fallbackEngine")
    fallback_model = payload.get("fallbackModel")
    fallback_base_url = payload.get("fallbackBaseURL")
    mock_responses: list[str] | None = payload.get("mockChunkResponses")
    mock_iter = iter(mock_responses) if isinstance(mock_responses, list) else None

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

    wav_file = Path(audio_wav_path) if audio_wav_path else None
    is_chunked_cloud = engine == "cloudSTT"

    # Build chunk schedule (real WAV slicing when file exists, or virtual chunk list for offline mock tests).
    chunks: list[AudioChunkSpec]
    if wav_file is not None and wav_file.is_file():
        if is_chunked_cloud:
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
        count = max(1, len(mock_responses)) if isinstance(mock_responses, list) and is_chunked_cloud else 1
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
    memory_released = False
    used_local_accelerator = active_engine in LOCAL_MEMORY_HEAVY_ENGINES
    chunk_results: list[tuple[AudioChunkSpec, list[dict[str, Any]]]] = []

    def _invoke_chunk(spec: AudioChunkSpec, cur_engine: str, cur_model: str, cur_base_url: str | None) -> list[dict[str, Any]]:
        if mock_iter is not None:
            try:
                raw = next(mock_iter)
            except StopIteration as exc:
                raise Stage15ProviderError("Exhausted mockChunkResponses.") from exc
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
            raw_items = _call_mlx_whisper(spec.path, model=cur_model, source_language=source_language)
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
                api_key=os.environ.get("REMOTE_LAN_API_KEY", "").strip(),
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
                )
            else:
                api_key = os.environ.get("OPENAI_API_KEY", "").strip()
                if not api_key:
                    raise Stage15ProviderError("OPENAI_API_KEY is missing from the worker environment.")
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

        merged_segments = merge_chunk_segments(chunk_results, overlap_seconds=overlap_seconds)
        checkpoint_store.write_manifest(
            status="completed",
            completed_batches=list(range(total_chunks)),
        )
        _atomic_write_json(output_dir / "stt.json", merged_segments)
    finally:
        if used_local_accelerator:
            report = release_accelerator_memory(f"stage15_{active_engine}")
            memory_released = True
            if on_memory:
                on_memory(report)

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

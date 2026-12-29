"""Structured NDJSON stdio protocol matching Swift's MultiLockOnSystemKit.WorkerProtocol."""

from __future__ import annotations

from .safety import MAX_BODY, bounded_json, redact

import json
import math
import time
from .diagnostics import capture
import sys
from typing import Any, Callable, TextIO

PROTOCOL_VERSION = 1

VALID_COMMANDS = frozenset(
    {
        "test_engine",
        "stage1",
        "stage15_stt",
        "stage2_ocr",
        "stage25_enrich",
        "stage35_qa",
        "inspect_dvd",
        "decode_bitmap_subtitles",
        "polish_line",
        "judge_conflicts",
        "generate_ai_draft",
        "extract_glossary",
        "generate_chapters",
        "align_karaoke",
        "align_karaoke_syllables",
        "vocal_isolation_shootout",
        "collect_fonts",
        "snap_frame_timing",
        "hygiene_ass",
        "raw_sign_ocr",
        "translate_subtitles",
        "selective_reextract",
    }
)


class ProtocolError(ValueError):
    """Raised when an incoming NDJSON request violates the WorkerProtocol schema."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


def parse_request_line(raw_line: str) -> dict[str, Any]:
    """Parses and validates a single NDJSON request line from Swift."""
    try:
        if len(raw_line) > MAX_BODY or len(raw_line.encode()) > MAX_BODY:
            raise ProtocolError("request_too_large", "NDJSON record exceeds 8 MiB.")
    except UnicodeError as exc:
        raise ProtocolError("invalid_json", "Invalid UTF-8.") from exc
    stripped = raw_line.strip()
    if not stripped:
        raise ProtocolError("empty_request", "Received empty NDJSON request line.")

    try:
        obj = bounded_json(stripped)
    except ValueError as exc:
        raise ProtocolError("invalid_json", f"Malformed NDJSON request: {exc}") from exc

    if not isinstance(obj, dict):
        raise ProtocolError("invalid_envelope", "Worker request must be a JSON object.")

    version = obj.get("protocolVersion")
    if version != PROTOCOL_VERSION:
        raise ProtocolError(
            "unsupported_protocol_version",
            f"Unsupported protocolVersion {version!r}; expected {PROTOCOL_VERSION}.",
        )

    request_id = obj.get("requestID")
    if not isinstance(request_id, str) or not request_id.strip():
        raise ProtocolError("missing_request_id", "Worker request missing non-empty requestID.")

    command = obj.get("command")
    if not isinstance(command, str) or command not in VALID_COMMANDS:
        raise ProtocolError(
            "unknown_command",
            f"Unsupported command {command!r}. Valid commands: {sorted(VALID_COMMANDS)}",
        )

    if not isinstance(obj.get("memoryPolicy") or {}, dict):
        raise ProtocolError("invalid_memory_policy", "Expected memoryPolicy to be an object.")

    if command == "judge_conflicts":
        payload = obj.get("judgeConflicts")
        if (not isinstance(payload, dict) or not isinstance(payload.get("rows"), list)
                or not isinstance(payload.get("glossary", []), list)):
            raise ProtocolError("invalid_conflicts", "Expected conflict rows and a Show Glossary.")

    if command == "stage15_stt" and "stage15STT" in obj:
        payload = obj["stage15STT"]
        if not isinstance(payload, dict):
            raise ProtocolError("invalid_stt", "Expected a Stage 1.5 payload object.")
        if payload.get("prompt") is not None and not isinstance(payload["prompt"], str):
            raise ProtocolError("invalid_stt", "Transcription prompt must be a string.")
        for key in ("sttExplicitLanguageCodes", "sttLanguageHints", "sttExtraVocabularyTerms", "sttCustomVocabulary",
                    "transcribeCueIDs"):
            values = payload.get(key)
            if values is not None and (not isinstance(values, list) or not all(isinstance(v, str) for v in values)):
                raise ProtocolError("invalid_stt", f"{key} must be a list of strings.")
        for key in ("sttEnableCustomVocabulary", "sttIncludeGlossaryInVocabulary",
                    "geminiTranscribeEnableDiarization", "geminiTranscribeEnableWordTimestamps"):
            if key in payload and not isinstance(payload[key], bool):
                raise ProtocolError("invalid_stt", f"{key} must be a boolean.")
        if payload.get("sttLanguageHintMode", "autoFromMKV") not in ("autoFromMKV", "autoDetect", "explicit"):
            raise ProtocolError("invalid_stt", "Invalid language hint mode.")
        if str(payload.get("geminiTranscribeMode", "verbatim")).lower() not in ("verbatim", "smart"):
            raise ProtocolError("invalid_stt", "Invalid Gemini transcription mode.")
        # 11C-3b Level 3 speaker stitching override (auto = WavLM with fallbacks; result ships as `speakerStitching`).
        if str(payload.get("speakerStitchingMode") or "auto").strip().lower() not in ("auto", "spectral", "off"):
            raise ProtocolError("invalid_stt", "Speaker stitching mode must be auto, spectral or off.")
        # 12-22 opt-in local vocal isolation pre-ASR (default off).
        if str(payload.get("vocalIsolationMode") or "off").strip().lower() not in (
            "off",
            "spectral_vocal_focus",
            "neural_if_installed",
        ):
            raise ProtocolError(
                "invalid_stt",
                "Vocal isolation mode must be off, spectral_vocal_focus, or neural_if_installed.",
            )
        # 20n-QA3 optional subtitle cue spans for buffered <= 26 s windowed STT.
        raw_sub_cues = payload.get("subtitleCues")
        if raw_sub_cues is not None:
            if not isinstance(raw_sub_cues, list):
                raise ProtocolError("invalid_stt", "subtitleCues must be a list of cue span objects.")
            for span in raw_sub_cues:
                if not isinstance(span, dict):
                    raise ProtocolError("invalid_stt", "Each subtitleCues entry must be an object.")
                s_val = span.get("startMs", span.get("start_ms"))
                e_val = span.get("endMs", span.get("end_ms"))
                if not isinstance(s_val, (int, float)) or isinstance(s_val, bool) or not isinstance(e_val, (int, float)) or isinstance(e_val, bool):
                    raise ProtocolError("invalid_stt", "Each subtitleCues entry requires numeric startMs and endMs.")

    if command == "generate_chapters":
        payload = obj.get("generateChapters")
        if not isinstance(payload, dict):
            raise ProtocolError("invalid_chapters", "Expected a generateChapters payload object.")
        if str(payload.get("mode", "rename")).strip().lower() not in ("rename", "generate"):
            raise ProtocolError("invalid_chapters", "Chapter generation mode must be 'rename' or 'generate'.")

    if command == "align_karaoke":
        payload = obj.get("alignKaraoke")
        if (not isinstance(payload, dict) or not isinstance(payload.get("lyrics"), list)
                or not isinstance(payload.get("asrSegments", []), list)):
            raise ProtocolError("invalid_karaoke", "Expected karaoke lyrics and ASR segment lists.")
        if payload.get("cutMode", "auto") not in ("auto", "tvSize", "fullSize"):
            raise ProtocolError("invalid_karaoke", "Karaoke cut mode must be auto, tvSize or fullSize.")

    if command == "align_karaoke_syllables":
        payload = obj.get("alignKaraokeSyllables")
        if not isinstance(payload, dict):
            raise ProtocolError("invalid_karaoke_syllables", "Expected an alignKaraokeSyllables payload object.")
        if not isinstance(payload.get("audioPath"), str) or not payload["audioPath"].strip():
            raise ProtocolError("invalid_karaoke_syllables", "alignKaraokeSyllables requires non-empty audioPath.")
        for bool_key in ("splitMorae", "compareRawAndDry", "wholeSong", "detectHeldNotes", "retryWeakLinesOnVocals"):
            if payload.get(bool_key) is not None and not isinstance(payload[bool_key], bool):
                raise ProtocolError("invalid_karaoke_syllables", f"alignKaraokeSyllables.{bool_key} must be a boolean.")
        for model_key in ("retryVocalIsolationModel", "kugiriRefinerModel"):
            model = payload.get(model_key)
            if model is not None and (not isinstance(model, str) or not model.strip()):
                raise ProtocolError("invalid_karaoke_syllables", f"alignKaraokeSyllables.{model_key} must be a non-empty string.")
        whole_song = bool(payload.get("wholeSong", False))
        for ms_key in ("songStartMs", "songEndMs"):
            val = payload.get(ms_key)
            if val is not None and (isinstance(val, bool) or not isinstance(val, (int, float)) or not math.isfinite(val) or val < 0):
                raise ProtocolError("invalid_karaoke_syllables", f"alignKaraokeSyllables.{ms_key} must be a non-negative number.")
        if (payload.get("songStartMs") is not None and payload.get("songEndMs") is not None
                and payload["songEndMs"] > 0 and payload["songEndMs"] <= payload["songStartMs"]):
            raise ProtocolError("invalid_karaoke_syllables", "alignKaraokeSyllables requires songEndMs > songStartMs.")
        lines = payload.get("lines")
        if whole_song and lines is None:
            raise ProtocolError("invalid_karaoke_syllables", "wholeSong alignment requires a non-empty list of lines.")
        if lines is not None:
            if not isinstance(lines, list) or not lines:
                raise ProtocolError("invalid_karaoke_syllables", "Expected a non-empty list of lines.")
            ids = set()
            for line in lines:
                if (not isinstance(line, dict) or not isinstance(line.get("id"), str)
                        or not line["id"] or line["id"] in ids):
                    raise ProtocolError("invalid_karaoke_syllables", "Each line needs a unique string ID.")
                if any(line.get(key) is not None and not isinstance(line[key], str) for key in ("audioPath", "vocalCacheDir", "model", "lane")):
                    raise ProtocolError("invalid_karaoke_syllables", "The audio, cache, model and lane of a line must be strings.")
                ids.add(line["id"])
        else:
            start_ms = payload.get("startMs")
            end_ms = payload.get("endMs")
            if (isinstance(start_ms, bool) or not isinstance(start_ms, (int, float))
                    or isinstance(end_ms, bool) or not isinstance(end_ms, (int, float)) or end_ms <= start_ms):
                raise ProtocolError("invalid_karaoke_syllables", "alignKaraokeSyllables requires numeric endMs > startMs.")
            if payload.get("syllables") is not None and not _string_list(payload.get("syllables")):
                raise ProtocolError("invalid_karaoke_syllables", "alignKaraokeSyllables.syllables must be a list of strings.")
        for str_key in ("model", "language", "vocalIsolationModel", "dereverbModel", "vocalCacheDir"):
            if payload.get(str_key) is not None and not isinstance(payload[str_key], str):
                raise ProtocolError("invalid_karaoke_syllables", f"alignKaraokeSyllables.{str_key} must be a string.")

    if command == "vocal_isolation_shootout":
        payload = obj.get("vocalIsolationShootout")
        if not isinstance(payload, dict):
            raise ProtocolError("invalid_shootout", "Expected a vocalIsolationShootout payload object.")
        audio_raw = payload.get("audioPath") or payload.get("audioWavPath")
        if not isinstance(audio_raw, str) or not audio_raw.strip():
            raise ProtocolError("invalid_shootout", "vocalIsolationShootout requires non-empty audioPath.")
        models = payload.get("models")
        if not isinstance(models, list) or not models or not all(isinstance(m, (str, dict)) for m in models):
            raise ProtocolError("invalid_shootout", "vocalIsolationShootout.models must be a non-empty list.")
        paths = [payload.get("outputDir"), payload.get("vocalCacheDir")]
        paths += [model.get("cachedDryWavPath") for model in models if isinstance(model, dict)]
        if any(path is not None and not isinstance(path, str) for path in paths):
            raise ProtocolError("invalid_shootout", "The folders and cached stems of a shootout must be strings.")

    # 12-4 mastering commands: zero credentials, local paths only. Shape checks only here; each module owns its
    # domain rules (modes, timebases, bounds, honorifics policy) and reports them with stable error codes.
    if command == "collect_fonts":
        payload = obj.get("collectFonts")
        if (not isinstance(payload, dict) or not _string_list(payload.get("assPaths"), non_empty=True)
                or not _string_list(payload.get("fontDirs", []))):
            raise ProtocolError("invalid_fonts", "Expected collectFonts.assPaths (1+) and optional fontDirs string lists.")

    if command == "snap_frame_timing":
        payload = obj.get("snapFrameTiming")
        if not isinstance(payload, dict) or not isinstance(payload.get("cues", []), list):
            raise ProtocolError("invalid_frame_timing", "Expected a snapFrameTiming payload with a cues list.")

    if command == "hygiene_ass":
        payload = obj.get("hygieneASS")
        if (not isinstance(payload, dict) or not (isinstance(payload.get("scriptPath"), str)
                                                  or isinstance(payload.get("scriptText"), str))
                or not isinstance(payload.get("mergeScripts", []), list)):
            raise ProtocolError("invalid_hygiene", "Expected hygieneASS.scriptPath or scriptText and a mergeScripts list.")

    if command == "raw_sign_ocr":
        payload = obj.get("rawSignOCR")
        if not isinstance(payload, dict) or not isinstance(payload.get("crops"), list):
            raise ProtocolError("invalid_raw_sign_ocr", "Expected rawSignOCR payload with a crops list.")

    if command == "translate_subtitles":
        payload = obj.get("translateSubtitles")
        if not isinstance(payload, dict) or not isinstance(payload.get("cues"), list):
            raise ProtocolError("invalid_translate_subtitles", "Expected translateSubtitles payload with a cues list.")

    if command == "selective_reextract":
        payload = obj.get("selectiveReextract")
        if not isinstance(payload, dict):
            raise ProtocolError("invalid_selective_reextract", "Expected selectiveReextract payload object.")
        op = str(payload.get("operation") or "").strip().lower()
        if op not in ("re_ocr", "rebuild_temporal_median", "re_transcribe_slice", "re_run_qa_slice"):
            raise ProtocolError(
                "invalid_selective_reextract",
                "selectiveReextract.operation must be re_ocr, rebuild_temporal_median, re_transcribe_slice, or re_run_qa_slice.",
            )
        if str(payload.get("vocalIsolationMode") or "off").strip().lower() not in (
            "off",
            "spectral_vocal_focus",
            "neural_if_installed",
        ):
            raise ProtocolError(
                "invalid_selective_reextract",
                "selectiveReextract.vocalIsolationMode must be off, spectral_vocal_focus, or neural_if_installed.",
            )

    return obj


def _string_list(value: Any, *, non_empty: bool = False) -> bool:
    return isinstance(value, list) and (bool(value) or not non_empty) and all(isinstance(v, str) for v in value)


# The running request's latest progress event, for `repeat_progress`. The worker handles one request at a time.
_latest_progress: dict[str, Any] | None = None


class CueBatchTimer:
    """Record only successful inference attempts after the first local model load."""

    def __init__(self, batches: list, callback: Callable[[dict[str, Any]], None] | None):
        self.total = sum(map(len, batches))
        self.completed = 0
        self.callback = callback
        self.warm: set[str] = set()
        self.start: float | None = None

    def begin_attempt(self) -> None:
        self.start = time.monotonic()

    def saved(self, count: int, engine: str, model: str) -> None:
        key = f"{engine}/{model}"
        seconds = 0.0
        if self.start is not None:
            if engine != "localLLM" or key in self.warm:
                seconds = time.monotonic() - self.start
            self.warm.add(key)
        self.start = None
        self.completed += count
        if self.callback:
            self.callback(dict(modelID=key, completed=self.completed, total=self.total,
                               count=count, seconds=seconds, cues=[]))



_stage_progress: dict[tuple[str, str], float] = {}


def progress_phase(message, fraction):
    text = (message or "").lower()
    if text.startswith(("loading", "preparing", "initializing", "downloading", "warming")):
        return "loading"
    if text.startswith(("scanning", "building contact sheet", "checking", "isolating")):
        return "scanning"
    if fraction == 1 or text.startswith(("finalizing", "reconciling", "stitching")):
        return "finalizing"
    return "running"


def repeat_progress(detail: str) -> None:
    """Sends the latest progress event again with more detail, so one long local model reply does not look frozen."""
    global _latest_progress
    if latest := _latest_progress:
        emit_event(**{**latest, "message": f"{latest['message']} {detail}"})
        _latest_progress = latest


def emit_event(
    *,
    request_id: str,
    command: str,
    kind: str,
    stream: TextIO | None = None,
    phase: str | None = None,
    fraction: float | None = None,
    current: int | None = None,
    total: int | None = None,
    message: str | None = None,
    error_code: str | None = None,
    memory_action: str | None = None,
    retry_after_seconds: float | None = None,
    completed_batches: int | None = None,
    total_batches: int | None = None,
    quota_scope: str | None = None,
    test_engine_result: dict[str, Any] | None = None,
    stage15_result: dict[str, Any] | None = None,
    stage2_result: dict[str, Any] | None = None,
    cue_completion: dict[str, Any] | None = None,
    stage25_result: dict[str, Any] | None = None,
    stage35_result: dict[str, Any] | None = None,
    dvd_inspect_result: dict[str, Any] | None = None,
    bitmap_decode_result: dict[str, Any] | None = None,
    polish_line_result: dict[str, Any] | None = None,
    judge_conflicts_result: dict[str, Any] | None = None,
    ai_draft_result: dict[str, Any] | None = None,
    glossary_extract_result: dict[str, Any] | None = None,
    chapters_result: dict[str, Any] | None = None,
    karaoke_result: dict[str, Any] | None = None,
    karaoke_syllables_result: dict[str, Any] | None = None,
    vocal_shootout_result: dict[str, Any] | None = None,
    raw_sign_ocr_result: dict[str, Any] | None = None,
    translate_subtitles_result: dict[str, Any] | None = None,
    selective_reextract_result: dict[str, Any] | None = None,
    result_key: str | None = None,
    result: dict[str, Any] | None = None,
    generic_result: dict[str, Any] | None = None,
    downloaded_bytes: int | None = None,
    total_bytes: int | None = None,
) -> dict[str, Any]:
    """Serializes and flushes one compact NDJSON WorkerEvent line to stdout (or stream)."""
    global _latest_progress
    key = (request_id, command)
    if kind in ("result", "error"):
        _stage_progress.pop(key, None)
    # DownloadReporter tracks monotonic bytes per transfer. Its repository ID is reused
    # on retries and it emits no terminal result/error to clear the stage cache.
    elif fraction is not None and command != "download_model":
        fraction = max(_stage_progress.get(key, 0.0), min(1.0, fraction))
        _stage_progress[key] = fraction
    if kind == "progress" and message:
        _latest_progress = {
            "request_id": request_id, "command": command, "kind": kind, "stream": stream,
            "phase": phase, "fraction": fraction, "current": current, "total": total, "message": message,
        }
    elif kind in ("result", "error"):
        _latest_progress = None
    try:
        request_id.encode("utf-8")
    except (AttributeError, UnicodeError):
        request_id = "unknown"
    payload: dict[str, Any] = {
        "protocolVersion": PROTOCOL_VERSION,
        "requestID": request_id,
        "command": command,
        "kind": kind,
    }
    if kind == "progress":
        phase = phase or progress_phase(message, fraction)
        percent = eta = None
        if phase == "running":
            if fraction is not None:
                percent = 100.0 * fraction
            elif key in _stage_progress:
                percent = 100.0 * _stage_progress[key]
            elif total and total > 0 and current is not None:
                percent = min(100.0, max(0.0, 100 * current / total))
            # Token heartbeats and batch counters do not measure throughput.
            # The app smooths multiple samples for this stage and model.
            if cue_completion and cue_completion["seconds"] > 0:
                count = cue_completion.get("count") or len(cue_completion["cues"])
                remaining = cue_completion["total"] - cue_completion["completed"]
                if count:
                    eta = cue_completion["seconds"] / count * max(0, remaining)
        payload.update(stage=command, phase=phase, current=current, total=total,
                       percent=percent, eta_seconds=eta, message="")
    if kind == "error":
        exc = sys.exception() or RuntimeError(message or error_code or "Worker error")
        details = capture(exc, stage=command)
        payload.update(details)
        if details.get("http_status"):
            status = details["http_status"]
            message = f"HTTP {status} · {details.get('error_body') or details['root_cause']}"
            if error_code == "internal_error":
                error_code = "provider_error"
    if cue_completion is not None:
        payload["cueCompletion"] = cue_completion
    if fraction is not None:
        payload["fraction"] = max(0.0, min(1.0, float(fraction)))
    if current is not None:
        payload["current"] = int(current)
    if total is not None:
        payload["total"] = int(total)
    if downloaded_bytes is not None:
        payload["downloadedBytes"] = int(downloaded_bytes)
    if total_bytes is not None:
        payload["totalBytes"] = int(total_bytes)
    if message is not None:
        payload["message"] = redact(message)
    if error_code is not None:
        payload["errorCode"] = redact(error_code)
    if memory_action is not None:
        payload["memoryAction"] = str(memory_action)
    if retry_after_seconds is not None:
        seconds = float(retry_after_seconds)
        if math.isfinite(seconds):
            payload["retryAfterSeconds"] = min(86_400.0, max(0.0, seconds))
    if completed_batches is not None:
        payload["completedBatches"] = int(completed_batches)
    if total_batches is not None:
        payload["totalBatches"] = int(total_batches)
    if quota_scope is not None:
        payload["quotaScope"] = str(quota_scope)
    if test_engine_result is not None:
        payload["testEngineResult"] = test_engine_result
    if stage15_result is not None:
        payload["stage15Result"] = stage15_result
    if stage2_result is not None:
        payload["stage2Result"] = stage2_result
    if stage25_result is not None:
        payload["stage25Result"] = stage25_result
    if stage35_result is not None:
        payload["stage35Result"] = stage35_result
    if dvd_inspect_result is not None:
        payload["dvdInspectResult"] = dvd_inspect_result
    if bitmap_decode_result is not None:
        payload["bitmapDecodeResult"] = bitmap_decode_result
    if judge_conflicts_result is not None:
        payload["judgeConflictsResult"] = judge_conflicts_result
    if polish_line_result is not None:
        payload["polishLineResult"] = polish_line_result
    if ai_draft_result is not None:
        payload["aiDraftResult"] = ai_draft_result
    if glossary_extract_result is not None:
        payload["glossaryExtractResult"] = glossary_extract_result
    if chapters_result is not None:
        payload["chaptersResult"] = chapters_result
    if karaoke_result is not None:
        payload["karaokeResult"] = karaoke_result
    if karaoke_syllables_result is not None:
        payload["karaokeSyllablesResult"] = karaoke_syllables_result
    if vocal_shootout_result is not None:
        payload["vocalIsolationShootoutResult"] = vocal_shootout_result
    if raw_sign_ocr_result is not None:
        payload["rawSignOCRResult"] = raw_sign_ocr_result
    if translate_subtitles_result is not None:
        payload["translateSubtitlesResult"] = translate_subtitles_result
    if selective_reextract_result is not None:
        payload["selectiveReextractResult"] = selective_reextract_result
    if result_key is not None and result is not None:  # table-driven commands (e.g. 12-4 mastering)
        payload[result_key] = result
    if generic_result is not None:
        payload["genericResult"] = generic_result

    out = sys.stdout if stream is None else stream
    encoded = json.dumps(payload, allow_nan=False, ensure_ascii=False, separators=(",", ":"))
    out.write(encoded.encode("utf-8", "replace").decode("utf-8") + "\n")
    out.flush()
    return payload

"""Reusable per-batch disk checkpointing and Gemini / cloud API rate-limit & quota recovery layer."""

from __future__ import annotations

from .diagnostics import capture, log
from .run_manifest import active_run, digest

from .safety import read_json, atomic_write_json, redact

import math
import hashlib
import uuid
import random
import re
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, TypeVar

T = TypeVar("T")

BACKOFF_SCHEDULE_SECONDS = (5.0, 15.0, 30.0, 60.0)
RETRY_DELAY_RE = re.compile(r"retry(?:Delay|_delay|[-_\s]after)[\"':=\s]+(\d+(?:\.\d+)?)s?", re.IGNORECASE)
DAILY_QUOTA_PATTERNS = (
    "perday",
    "per_day",
    "rpd",
    "daily",
    "generaterequestsperday",
    "quota exceeded for metric",
    "limit: 0",
)


@dataclass(frozen=True)
class RateLimitInfo:
    is_rate_limit: bool
    quota_scope: str  # "per_minute" | "daily"
    retry_after_seconds: float | None
    detail: str


@dataclass(frozen=True)
class RateLimitEvent:
    retry_after_seconds: float
    completed_batches: int
    total_batches: int
    quota_scope: str  # "per_minute" | "daily"
    message: str


class RateLimitError(RuntimeError):
    """Structured rate-limit exception usable by HTTP wrappers or tests."""

    def __init__(
        self,
        message: str,
        *,
        status_code: int = 429,
        retry_after_seconds: float | None = None,
        quota_scope: str | None = None,
    ) -> None:
        super().__init__(redact(message))
        self.status_code = status_code
        self.retry_after_seconds = _retry_seconds(retry_after_seconds)
        self.quota_scope = quota_scope


class DailyQuotaExhaustedError(RuntimeError):
    """Raised when daily quota (RPD) is exhausted or wait cap is exceeded; completed batches remain checkpointed."""

    def __init__(
        self,
        *,
        completed_batches: int,
        total_batches: int,
        retry_after_seconds: float,
        checkpoint_path: str,
        detail: str,
    ) -> None:
        detail = redact(detail)
        super().__init__(detail)
        self.completed_batches = completed_batches
        self.total_batches = total_batches
        self.retry_after_seconds = _retry_seconds(retry_after_seconds) or 0.0
        self.checkpoint_path = checkpoint_path
        self.detail = detail


def _retry_seconds(value: Any) -> float | None:
    try:
        seconds = float(value)
        return min(86400.0, max(0.0, seconds)) if math.isfinite(seconds) else None
    except (ValueError, TypeError, OverflowError):
        return None


def _unavailable(exc: Exception) -> bool:
    status = (getattr(exc, "status_code", None) or getattr(exc, "code", None)
              or getattr(getattr(exc, "response", None), "status_code", None))
    return str(status) == "503" or bool(re.search(r"\b503\b.*\bunavailable\b", str(exc), re.I))


def classify_rate_limit_error(exc: Exception) -> RateLimitInfo:
    """Inspects HTTP status, headers, and Google RetryInfo to distinguish short RPM/TPM vs. daily RPD exhaustion."""
    if isinstance(exc, ValueError):
        return RateLimitInfo(False, "per_minute", None, redact(exc))
    if isinstance(exc, RateLimitError):
        scope = exc.quota_scope or _infer_quota_scope(str(exc))
        return RateLimitInfo(
            is_rate_limit=True,
            quota_scope=scope,
            retry_after_seconds=_retry_seconds(exc.retry_after_seconds),
            detail=redact(exc),
        )

    msg = redact(exc)
    lower = msg.lower()
    status_code = getattr(exc, "status_code", None) or getattr(exc, "code", None)
    response = getattr(exc, "response", None)
    if status_code is None and response is not None:
        status_code = getattr(response, "status_code", None)

    is_429 = (
        status_code == 429
        or re.search(r"\b(?:http(?: error)?[ :]+)?429\b", lower) is not None and "char 429" not in lower
        or "resource_exhausted" in lower
        or "too many requests" in lower
        or "rate limit" in lower
        or "quota exceeded" in lower
    )
    if not is_429 and not _unavailable(exc):
        return RateLimitInfo(is_rate_limit=False, quota_scope="per_minute", retry_after_seconds=None, detail=msg)

    retry_after: float | None = None
    headers = getattr(response, "headers", None) if response is not None else None
    if headers and hasattr(headers, "get"):
        raw_hdr = headers.get("Retry-After") or headers.get("retry-after")
        if raw_hdr:
            try:
                retry_after = _retry_seconds(raw_hdr)
            except ValueError:
                retry_after = None

    if retry_after is None:
        match = RETRY_DELAY_RE.search(msg)
        if match:
            try:
                retry_after = _retry_seconds(match.group(1))
            except ValueError:
                retry_after = None

    scope = _infer_quota_scope(msg)
    return RateLimitInfo(
        is_rate_limit=True,
        quota_scope=scope,
        retry_after_seconds=retry_after,
        detail=msg,
    )


def _infer_quota_scope(message: str) -> str:
    lower = message.lower()
    for pat in DAILY_QUOTA_PATTERNS:
        if pat in lower:
            return "daily"
    return "per_minute"


def _valid_interval(row: dict[str, Any]) -> bool:
    return (type(row.get("startMs")) is int and type(row.get("endMs")) is int
            and 0 <= row["startMs"] <= row["endMs"] <= 604_800_000)


class BatchCheckpointStore:
    """Persists completed per-batch JSON outputs immediately under `<stage_dir>/batches/batch_NNN.json`
    with an atomic `checkpoint.json` manifest so zero API work is ever lost across pauses or restarts."""

    def __init__(self, stage_dir: Path, *, stage: str, fingerprint: str = "", total_batches: int = 0) -> None:
        self.stage_dir = stage_dir
        self.batches_dir = stage_dir / "batches"
        self.manifest_path = stage_dir / "checkpoint.json"
        self.stage = stage
        if self.batches_dir.is_symlink() or stage_dir.is_symlink() or self.manifest_path.is_symlink():
            raise ValueError("Unsafe checkpoint directory.")
        if not fingerprint.strip():
            raise ValueError("Missing checkpoint fingerprint.")
        self.fingerprint = hashlib.sha256(fingerprint.encode()).hexdigest()
        self.total_batches = total_batches

        self._partial: dict[str, Any] = {}
        self._completed: set[int] = set()
        self._digests: dict[str, str] = {}
        self.run = active_run.get()
        if self.run and self.run.restart:
            self.clear()
        else:
            self._ensure_compatible_manifest()
        if self.run:
            self.run.checkpoint(self)

    def _ensure_compatible_manifest(self) -> None:
        if not self.manifest_path.is_file():
            self.clear()
            return
        try:
            existing = read_json(self.manifest_path)
        except (OSError, ValueError):
            self.clear()
            return

        if not isinstance(existing, dict) or existing.get("stage") != self.stage:
            self.clear()
            return

        existing_fp = str(existing.get("fingerprint") or "")
        if existing_fp != self.fingerprint:
            self.clear()
            return

        indices = existing.get("completed_batches")
        if (type(existing.get("total_batches")) is not int or existing["total_batches"] != self.total_batches
                or existing.get("status") not in ("completed", "in_progress", "paused_rate_limited")
                or not isinstance(indices, list)
                or any(type(i) is not int or not 0 <= i < self.total_batches for i in indices)
                or len(indices) != len(set(indices))):
            self.clear()
            return
        checks = existing.get("batch_sha256")
        if checks is not None and not isinstance(checks, dict):
            self.clear()
            return
        partial = existing.get("partial_ocr")
        if self.stage == "stage2_ocr" and isinstance(partial, dict) and type(partial.get("index")) is int:
            self._partial = partial
        for index in indices:
            try:
                checksum = digest(self.batch_path(index), self.stage_dir)
            except (OSError, ValueError, OverflowError):
                continue
            if checks is None or checks.get(str(index)) == checksum:
                self._completed.add(index)
                self._digests[str(index)] = checksum

    def clear(self) -> None:
        self._partial.clear()
        self._completed.clear()
        self._digests.clear()
        if self.batches_dir.is_dir():
            for child in self.batches_dir.glob("batch_*.json"):
                try:
                    child.unlink()
                except OSError:
                    pass
        if self.manifest_path.is_file():
            try:
                self.manifest_path.unlink()
            except OSError:
                pass

    def batch_path(self, batch_index: int) -> Path:
        return self.batches_dir / f"batch_{batch_index + 1:03d}.json"

    def load_batch(self, batch_index: int) -> Any | None:
        p = self.batch_path(batch_index)
        try:
            if batch_index in self._completed and p.is_file():
                data = read_json(p)
            elif self._partial.get("index") == batch_index:
                data = self._partial.get("rows")
            else:
                return None
            if self.stage == "stage25_enrich":
                if not isinstance(data, dict) or not all(
                    key and isinstance(row, dict) and all(isinstance(row.get(k), str)
                    for k in ("romanized", "english_translation")) for key, row in data.items()
                ):
                    return None
            else:
                if not isinstance(data, list) or not all(isinstance(row, dict) for row in data):
                    return None
                id_key = "cueID" if self.stage == "stage35_qa" else "id"
                ids = [row.get(id_key) for row in data]
                if not all(isinstance(key, str) and key for key in ids) or len(set(ids)) != len(ids):
                    return None
                for row in data:
                    if self.stage == "stage35_qa":
                        if not all(isinstance(row.get(k), str) for k in (
                                "originalEnglish", "alignedSourceSTT", "suggestedRevision", "rationale")):
                            return None
                    elif self.stage == "translate_subtitles":
                        if not isinstance(row.get("translatedText"), str) or not isinstance(row.get("divergenceFlags"), list):
                            return None
                    elif not isinstance(row.get("text"), str):
                        return None
                    elif self.stage == "stage15_stt":
                        uuid.UUID(row["id"])
                        if not isinstance(row.get("language"), str) or not _valid_interval(row):
                            return None
                        words = row.get("words", [])
                        if not isinstance(words, list) or not all(
                            isinstance(w, dict) and isinstance(w.get("word"), str) and _valid_interval(w)
                            and ("confidence" not in w or type(w["confidence"]) in (float, int)
                                 and 0 <= w["confidence"] <= 1) for w in words
                        ):
                            return None
                        if any(k in row and not isinstance(row[k], str) for k in (
                                "speakerLabel", "primaryDialogueText", "mossDialogueText",
                                "reconciliationSource", "reconciliationNote")):
                            return None
                    elif self.stage == "stage2_ocr":
                        if any(row.get(k) is not None and not isinstance(row[k], str) for k in (
                                "sheetLabel", "secondaryText", "noiseReason", "typesetCategory", "textColorHex")):
                            return None
                        if type(row.get("confidence")) not in (int, float) or not 0 <= row["confidence"] <= 1:
                            return None
                        if not all(type(row.get(k)) is bool for k in (
                                "italic", "isDualSpeaker", "isTextClipped", "isTypeset", "isSourceHardsubOrNoise")):
                            return None
            return data
        except (OSError, ValueError):
            return None

    def save_ocr_prefix(self, batch_index: int, rows: list[dict[str, Any]]) -> None:
        # Commit the small active sheet in the manifest itself. Killing the
        # worker can never separate its latest rows from their fingerprint.
        self._partial = {"index": batch_index, "rows": list(rows)}
        self.write_manifest(status="in_progress")

    def save_batch(self, batch_index: int, payload: Any) -> Path:
        if self._partial.get("index") == batch_index:
            self._partial.clear()
        p = self.batch_path(batch_index)
        atomic_write_json(p, payload)
        self._digests[str(batch_index)] = digest(p, self.stage_dir)
        self._completed.add(batch_index)
        completed = self.completed_batch_indices()
        self.write_manifest(status="in_progress", completed_batches=completed)
        return p

    def completed_batch_indices(self) -> list[int]:
        return sorted(self._completed)

    def write_manifest(
        self,
        *,
        status: str,
        completed_batches: list[int] | None = None,
        quota_scope: str | None = None,
        retry_after_seconds: float = 0.0,
    ) -> dict[str, Any]:
        completed = self.completed_batch_indices() if completed_batches is None else list(completed_batches)
        manifest = {
            "stage": self.stage,
            "fingerprint": self.fingerprint,
            "total_batches": self.total_batches,
            "completed_batches": completed,
            "batch_sha256": self._digests,
            "status": status,
            "quota_scope": quota_scope,
            "retry_after_seconds": _retry_seconds(retry_after_seconds) or 0.0,
            "updated_at": datetime.now(timezone.utc).isoformat(),
        }
        if self._partial:
            manifest["partial_ocr"] = self._partial
        atomic_write_json(self.manifest_path, manifest)
        if self.run:
            self.run.checkpoint(self)
        return manifest


def execute_with_rate_limit_guard(
    fn: Callable[[], T],
    *,
    completed_batches: int,
    total_batches: int,
    checkpoint: BatchCheckpointStore | None = None,
    max_total_wait_seconds: float = 120.0,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    sleep_fn: Callable[[float], None] = time.sleep,
    jitter_fn: Callable[[float], float] | None = None,
) -> T:
    """Executes `fn()` with automatic 429 RPM/TPM Retry-After + jittered exponential backoff and daily-quota pause."""
    attempt = 0
    total_waited = 0.0
    max_total_wait_seconds = _retry_seconds(max_total_wait_seconds) or 0.0

    while True:
        try:
            return fn()
        except Exception as exc:
            if not hasattr(exc, "_worker_error"):
                capture(exc, "api_error")
            info = classify_rate_limit_error(exc)
            if not info.is_rate_limit:
                raise

            unavailable = _unavailable(exc)
            if info.quota_scope == "daily" and not unavailable:
                retry_hint = info.retry_after_seconds if info.retry_after_seconds is not None else 3600.0
                if checkpoint is not None:
                    checkpoint.write_manifest(
                        status="paused_rate_limited",
                        quota_scope="daily",
                        retry_after_seconds=retry_hint,
                    )
                if on_rate_limited is not None:
                    on_rate_limited(
                        RateLimitEvent(
                            retry_after_seconds=retry_hint,
                            completed_batches=completed_batches,
                            total_batches=total_batches,
                            quota_scope="daily",
                            message=f"Daily API quota reached after {completed_batches}/{total_batches} batches. Progress checkpointed.",
                        )
                    )
                raise DailyQuotaExhaustedError(
                    completed_batches=completed_batches,
                    total_batches=total_batches,
                    retry_after_seconds=retry_hint,
                    checkpoint_path=str(checkpoint.manifest_path) if checkpoint is not None else "",
                    detail=info.detail,
                ) from exc

            # Short RPM / TPM rate limit or overloaded service: compute wait from Retry-After header or 5->15->30->60s backoff + jitter.
            if info.retry_after_seconds is not None and not unavailable:
                delay = max(1.0, info.retry_after_seconds)
            else:
                base_delay = BACKOFF_SCHEDULE_SECONDS[min(attempt, len(BACKOFF_SCHEDULE_SECONDS) - 1)]
                if unavailable:
                    base_delay = max(2.0 * 2**attempt, info.retry_after_seconds or 0)
                jitter = jitter_fn(base_delay) if jitter_fn is not None else random.uniform(0.0, min(2.0, base_delay * 0.2))
                delay = base_delay + max(0.0, jitter)

            if attempt >= len(BACKOFF_SCHEDULE_SECONDS) or (total_waited + delay) > max_total_wait_seconds:
                if unavailable:
                    # Preserve the original HTTP error for the structured error card.
                    raise
                if checkpoint is not None:
                    checkpoint.write_manifest(
                        status="paused_rate_limited",
                        quota_scope="daily",
                        retry_after_seconds=delay,
                    )
                if on_rate_limited is not None:
                    on_rate_limited(
                        RateLimitEvent(
                            retry_after_seconds=delay,
                            completed_batches=completed_batches,
                            total_batches=total_batches,
                            quota_scope="daily",
                            message=f"Rate limit persisted past {int(max_total_wait_seconds)}s wait cap ({completed_batches}/{total_batches} batches saved). Paused for resume.",
                        )
                    )
                raise DailyQuotaExhaustedError(
                    completed_batches=completed_batches,
                    total_batches=total_batches,
                    retry_after_seconds=delay,
                    checkpoint_path=str(checkpoint.manifest_path) if checkpoint is not None else "",
                    detail=f"Rate limit persisted past wait cap ({int(max_total_wait_seconds)}s): {info.detail}",
                ) from exc

            status = "Service unavailable (503)" if unavailable else "Rate limited (429)"
            log("provider_retry", status=503 if unavailable else 429, attempt=attempt + 1,
                delay_seconds=round(delay, 3), completed_batches=completed_batches)
            if on_rate_limited is not None:
                on_rate_limited(
                    RateLimitEvent(
                        retry_after_seconds=delay,
                        completed_batches=completed_batches,
                        total_batches=total_batches,
                        quota_scope="per_minute",
                        message=f"{status} — retrying in {int(round(delay))}s ({completed_batches}/{total_batches} batches saved)…",
                    )
                )

            sleep_fn(delay)
            total_waited += delay
            attempt += 1

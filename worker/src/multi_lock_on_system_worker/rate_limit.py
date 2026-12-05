"""Reusable per-batch disk checkpointing and Gemini / cloud API rate-limit & quota recovery layer."""

from __future__ import annotations

import json
import os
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
        super().__init__(message)
        self.status_code = status_code
        self.retry_after_seconds = retry_after_seconds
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
        super().__init__(detail)
        self.completed_batches = completed_batches
        self.total_batches = total_batches
        self.retry_after_seconds = retry_after_seconds
        self.checkpoint_path = checkpoint_path
        self.detail = detail


def classify_rate_limit_error(exc: Exception) -> RateLimitInfo:
    """Inspects HTTP status, headers, and Google RetryInfo to distinguish short RPM/TPM vs. daily RPD exhaustion."""
    if isinstance(exc, RateLimitError):
        scope = exc.quota_scope or _infer_quota_scope(str(exc))
        return RateLimitInfo(
            is_rate_limit=True,
            quota_scope=scope,
            retry_after_seconds=exc.retry_after_seconds,
            detail=str(exc),
        )

    msg = str(exc)
    lower = msg.lower()
    status_code = getattr(exc, "status_code", None) or getattr(exc, "code", None)
    response = getattr(exc, "response", None)
    if status_code is None and response is not None:
        status_code = getattr(response, "status_code", None)

    is_429 = (
        status_code == 429
        or "429" in lower
        or "resource_exhausted" in lower
        or "too many requests" in lower
        or "rate limit" in lower
        or "quota exceeded" in lower
    )
    if not is_429:
        return RateLimitInfo(is_rate_limit=False, quota_scope="per_minute", retry_after_seconds=None, detail=msg)

    retry_after: float | None = None
    headers = getattr(response, "headers", None) if response is not None else None
    if headers and hasattr(headers, "get"):
        raw_hdr = headers.get("Retry-After") or headers.get("retry-after")
        if raw_hdr:
            try:
                retry_after = max(0.0, float(raw_hdr))
            except ValueError:
                retry_after = None

    if retry_after is None:
        match = RETRY_DELAY_RE.search(msg)
        if match:
            try:
                retry_after = max(0.0, float(match.group(1)))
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


def _atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(tmp, path)


class BatchCheckpointStore:
    """Persists completed per-batch JSON outputs immediately under `<stage_dir>/batches/batch_NNN.json`
    with an atomic `checkpoint.json` manifest so zero API work is ever lost across pauses or restarts."""

    def __init__(self, stage_dir: Path, *, stage: str, fingerprint: str = "", total_batches: int = 0) -> None:
        self.stage_dir = stage_dir
        self.batches_dir = stage_dir / "batches"
        self.manifest_path = stage_dir / "checkpoint.json"
        self.stage = stage
        self.fingerprint = fingerprint
        self.total_batches = total_batches

        self._ensure_compatible_manifest()

    def _ensure_compatible_manifest(self) -> None:
        if not self.manifest_path.is_file():
            return
        try:
            existing = json.loads(self.manifest_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            self.clear()
            return

        if existing.get("stage") != self.stage:
            self.clear()
            return

        existing_fp = str(existing.get("fingerprint") or "")
        if self.fingerprint and existing_fp and existing_fp != self.fingerprint:
            self.clear()
            return

        if self.total_batches > 0 and existing.get("total_batches") not in (None, self.total_batches):
            self.clear()

    def clear(self) -> None:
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
        if not p.is_file():
            return None
        try:
            return json.loads(p.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return None

    def save_batch(self, batch_index: int, payload: Any) -> Path:
        p = self.batch_path(batch_index)
        _atomic_write_json(p, payload)
        completed = self.completed_batch_indices()
        self.write_manifest(status="in_progress", completed_batches=completed)
        return p

    def completed_batch_indices(self) -> list[int]:
        if not self.batches_dir.is_dir():
            return []
        found: list[int] = []
        for path in sorted(self.batches_dir.glob("batch_*.json")):
            stem = path.stem.replace("batch_", "")
            if stem.isdigit():
                idx = int(stem) - 1
                if idx >= 0:
                    found.append(idx)
        return found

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
            "status": status,
            "quota_scope": quota_scope,
            "retry_after_seconds": float(retry_after_seconds),
            "updated_at": datetime.now(timezone.utc).isoformat(),
        }
        _atomic_write_json(self.manifest_path, manifest)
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

    while True:
        try:
            return fn()
        except Exception as exc:
            info = classify_rate_limit_error(exc)
            if not info.is_rate_limit:
                raise

            if info.quota_scope == "daily":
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

            # Short RPM / TPM rate limit: compute wait from Retry-After header or 5->15->30->60s backoff + jitter.
            if info.retry_after_seconds is not None:
                delay = max(1.0, info.retry_after_seconds)
            else:
                base_delay = BACKOFF_SCHEDULE_SECONDS[min(attempt, len(BACKOFF_SCHEDULE_SECONDS) - 1)]
                jitter = jitter_fn(base_delay) if jitter_fn is not None else random.uniform(0.0, min(2.0, base_delay * 0.2))
                delay = base_delay + max(0.0, jitter)

            if attempt >= len(BACKOFF_SCHEDULE_SECONDS) or (total_waited + delay) > max_total_wait_seconds:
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

            if on_rate_limited is not None:
                on_rate_limited(
                    RateLimitEvent(
                        retry_after_seconds=delay,
                        completed_batches=completed_batches,
                        total_batches=total_batches,
                        quota_scope="per_minute",
                        message=f"Rate limited (429) — retrying in {int(round(delay))}s ({completed_batches}/{total_batches} batches saved)…",
                    )
                )

            sleep_fn(delay)
            total_waited += delay
            attempt += 1

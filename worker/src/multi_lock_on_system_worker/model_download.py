"""Hugging Face snapshot download that reports real byte progress as NDJSON.

Stdout carries only `download_model` progress events. Human-readable lines and tracebacks go to stderr.
This module must import without optional extras: the app runs it with only `huggingface-hub` layered in.
"""

from __future__ import annotations

import argparse
from contextlib import redirect_stdout
import hashlib
import io
from pathlib import Path
import sys
import threading
import time
from typing import Any, Callable, TextIO

from .protocol import emit_event

COMMAND = "download_model"
MIN_INTERVAL_SECONDS = 0.25


class DownloadReporter:
    """Merges the hub's progress bars into one throttled stream that never moves backwards."""

    def __init__(
        self,
        repo_id: str,
        *,
        stream: TextIO,
        min_interval: float = MIN_INTERVAL_SECONDS,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self.lock = threading.RLock()
        self._repo_id = repo_id
        self._stream = stream
        self._min_interval = min_interval
        self._clock = clock
        self._last_emit: float | None = None
        self._last_state: tuple[int, int] | None = None
        self._cached_bytes = 0
        self._total_bytes: int | None = None
        self._downloaded = 0
        self._files_done = 0
        self._files_total: int | None = None

    def begin(self) -> None:
        """Announces the metadata lookup. No fraction, because nothing is measurable yet."""
        with self.lock:
            self._emit(message="Checking model files")

    def plan(self, files: list[Any]) -> None:
        """Records totals from a dry run. Files already on disk count as downloaded."""
        with self.lock:
            self._files_total = len(files)
            self._cached_bytes = sum(int(f.file_size or 0) for f in files if not f.will_download)
            self._downloaded = self._cached_bytes
            if files and all(f.file_size is not None for f in files):
                self._total_bytes = sum(int(f.file_size) for f in files) or None
            self._emit()

    def advance_bytes(self, received: float) -> None:
        with self.lock:
            self._downloaded = max(self._downloaded, self._capped(self._cached_bytes + int(received)))
            self._emit_throttled()

    def advance_files(self, done: float, total: float | None) -> None:
        with self.lock:
            self._files_done = max(self._files_done, int(done))
            if total:
                self._files_total = int(total)
            self._emit_throttled()

    def finish(self) -> None:
        with self.lock:
            if self._total_bytes is not None:
                self._downloaded = self._total_bytes
            self._files_done = self._files_total or self._files_done
            self._emit(fraction=1.0)

    def _capped(self, value: int) -> int:
        return value if self._total_bytes is None else min(value, self._total_bytes)

    def _emit_throttled(self) -> None:
        if self._last_emit is not None and self._clock() - self._last_emit < self._min_interval:
            return
        if (self._downloaded, self._files_done) != self._last_state:
            self._emit()

    def _emit(self, *, fraction: float | None = None, message: str | None = None) -> None:
        if fraction is None and self._total_bytes:
            fraction = self._downloaded / self._total_bytes
        self._last_emit = self._clock()
        self._last_state = (self._downloaded, self._files_done)
        emit_event(
            request_id=self._repo_id,
            command=COMMAND,
            kind="progress",
            stream=self._stream,
            fraction=fraction,
            current=self._files_done,
            total=self._files_total,
            message=message,
            downloaded_bytes=self._downloaded,
            total_bytes=self._total_bytes,
        )


def progress_class(reporter: DownloadReporter | None) -> type:
    """Builds a `tqdm_class` for `snapshot_download` that draws nothing and feeds the reporter, if any."""
    from tqdm import tqdm

    class ReportingTqdm(tqdm):
        monitor_interval = 0  # No refresh thread, because nothing is drawn.

        def __init__(self, *args: Any, **kwargs: Any) -> None:
            kwargs.pop("name", None)
            kwargs["file"] = io.StringIO()
            self._counts_bytes = kwargs.get("unit") == "B"
            super().__init__(*args, **kwargs)

        def display(self, *args: Any, **kwargs: Any) -> bool:
            return True

        def update(self, n: float | None = 1) -> bool | None:
            if reporter is None:
                return super().update(n)
            # Hub worker threads share these bars. `n` must not be read between another thread's writes.
            with reporter.lock:
                shown = super().update(n)
                # The hub keeps separate network and disk byte bars. The furthest one wins.
                if self._counts_bytes:
                    reporter.advance_bytes(self.n)
                else:
                    reporter.advance_files(self.n, self.total)
            return shown

    return ReportingTqdm


def download_model(
    repo_id: str,
    destination: str,
    *,
    uses_hub_cache: bool,
    revision: str | None = None,
    allow_patterns: list[str] | None = None,
    expected_file_sha256: dict[str, str] | None = None,
    stream: TextIO | None = None,
    snapshot_download: Callable[..., Any] | None = None,
    min_interval: float = MIN_INTERVAL_SECONDS,
) -> None:
    out = sys.stdout if stream is None else stream
    reporter = DownloadReporter(repo_id, stream=out, min_interval=min_interval)
    reporter.begin()
    if snapshot_download is None:
        from huggingface_hub import snapshot_download

    target: dict[str, Any] = (
        {"cache_dir": str(Path(destination).parent)} if uses_hub_cache else {"local_dir": destination}
    )
    if revision:
        target["revision"] = revision
    if allow_patterns:
        target["allow_patterns"] = allow_patterns
    with redirect_stdout(sys.stderr):  # Library prints must not break the event stream.
        try:
            files = snapshot_download(repo_id=repo_id, dry_run=True, tqdm_class=progress_class(None), **target)
            reporter.plan(list(files))
        except Exception as exc:  # noqa: BLE001 - sizes are optional, and the real download reports real errors
            print(f"Could not read model sizes first: {exc}", file=sys.stderr, flush=True)
        snapshot = snapshot_download(repo_id=repo_id, tqdm_class=progress_class(reporter), **target)
    for name, expected in (expected_file_sha256 or {}).items():
        if Path(name).name != name or not name.endswith(".safetensors"):
            raise ValueError("Invalid checkpoint filename.")
        file = Path(snapshot if uses_hub_cache else destination) / name
        resolved = file.resolve(strict=True)
        if not resolved.is_relative_to(Path(destination).resolve()) or not resolved.is_file():
            raise ValueError("Checkpoint outside download folder.")
        with resolved.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        if digest != expected.lower():
            file.unlink()
            if uses_hub_cache and resolved.parent == Path(destination).resolve() / "blobs":
                resolved.unlink(missing_ok=True)
            raise ValueError("Checkpoint SHA-256 mismatch. Download again.")
    reporter.finish()


def cli(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("repo_id")
    parser.add_argument("destination")
    parser.add_argument("mode", choices=("directory", "hub"))
    parser.add_argument("--revision")
    parser.add_argument("--allow_patterns", nargs="+")
    parser.add_argument("--expected_file_sha256", nargs=2, action="append")
    args = parser.parse_args(argv)
    print(f"Downloading {args.repo_id} into {args.destination}...", file=sys.stderr, flush=True)
    download_model(args.repo_id, args.destination, uses_hub_cache=args.mode == "hub",
                   revision=args.revision, allow_patterns=args.allow_patterns,
                   expected_file_sha256=dict(args.expected_file_sha256 or []))
    print("Download complete.", file=sys.stderr, flush=True)
    return 0

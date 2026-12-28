from __future__ import annotations

import io
import json
from pathlib import Path
import subprocess
import sys
from types import SimpleNamespace
from typing import Any

import pytest

from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.model_download import DownloadReporter, download_model

MB = 1_000_000
REPO = "mlx-community/example-4bit"


def _file(size: int | None, *, cached: bool = False) -> SimpleNamespace:
    return SimpleNamespace(file_size=size, will_download=not cached)


def _events(stream: io.StringIO) -> list[dict[str, Any]]:
    return [json.loads(line) for line in stream.getvalue().splitlines()]  # every line must be JSON


def _hub(files: list[SimpleNamespace], *, chunk: int = MB, dry_run_error: Exception | None = None, calls: list | None = None):
    """Mimics `snapshot_download`: network and disk byte bars plus one file-count bar."""

    def snapshot_download(*, repo_id: str, dry_run: bool = False, tqdm_class: Any = None, **target: Any) -> Any:
        if calls is not None:
            calls.append((dry_run, target))
        if dry_run:
            if dry_run_error:
                raise dry_run_error
            with tqdm_class(total=len(files), desc="[dry-run]") as count:
                count.update(len(files))
            return files
        print("a library line that must stay off stdout")
        transfer = tqdm_class(desc="Downloading bytes", total=0, initial=0, unit="B", unit_scale=True)
        disk = tqdm_class(desc="Reconstructing", total=0, initial=0, unit="B", unit_scale=True)
        with tqdm_class(total=len(files), desc=f"Fetching {len(files)} files") as count:
            for item in files:
                if item.will_download:
                    disk.total += item.file_size or 0
                    disk.refresh()
                    for _ in range((item.file_size or 5 * chunk) // chunk):
                        transfer.update(chunk)
                        disk.update(chunk)
                count.update(1)
        disk.set_description("Reconstruction complete")
        return "/models/example"

    return snapshot_download


def _run(files: list[SimpleNamespace], *, min_interval: float = 0.0, **hub: Any) -> list[dict[str, Any]]:
    out = io.StringIO()
    download_model(REPO, "/models/example", uses_hub_cache=False, stream=out,
                   snapshot_download=_hub(files, **hub), min_interval=min_interval)
    return _events(out)


def test_progress_events_carry_real_monotonic_bytes() -> None:
    events = _run([_file(2 * MB, cached=True), _file(10 * MB), _file(8 * MB)])

    assert {(e["command"], e["kind"], e["requestID"]) for e in events} == {("download_model", "progress", REPO)}
    assert "fraction" not in events[0] and "totalBytes" not in events[0]  # metadata lookup is indeterminate
    sized = events[1:]
    assert {e["totalBytes"] for e in sized} == {20 * MB}
    assert sized[0]["downloadedBytes"] == 2 * MB  # cached files count from the start
    downloaded = [e["downloadedBytes"] for e in sized]
    fractions = [e["fraction"] for e in sized]
    assert downloaded == sorted(downloaded) and fractions == sorted(fractions)
    assert fractions == pytest.approx([b / (20 * MB) for b in downloaded])
    assert len({f for f in fractions if 0.1 < f < 1.0}) >= 15
    assert (sized[-1]["fraction"], sized[-1]["current"], sized[-1]["total"]) == (1.0, 3, 3)


def test_nothing_but_events_is_drawn(capfd: pytest.CaptureFixture[str]) -> None:
    # The app reads stdout and stderr through one pipe, so a drawn bar would corrupt event lines.
    _run([_file(2 * MB)])
    captured = capfd.readouterr()
    assert captured.out == ""
    assert captured.err == "a library line that must stay off stdout\n"


def test_repeated_download_starts_at_its_own_cached_bytes() -> None:
    assert _run([_file(MB)])[-1]["fraction"] == 1.0
    retry = _run([_file(MB, cached=True), _file(3 * MB)])
    assert retry[1]["fraction"] == 0.25
    assert retry[-1]["fraction"] == 1.0


def test_events_are_throttled() -> None:
    # 5,000 chunk updates inside one interval leave only the lookup, the plan and the final event.
    events = _run([_file(5 * MB)], min_interval=3600, chunk=1000)
    assert [e.get("fraction") for e in events] == [None, 0.0, 1.0]


def test_throttle_interval_and_retry_rollback() -> None:
    now = [0.0]
    out = io.StringIO()
    reporter = DownloadReporter(REPO, stream=out, min_interval=0.25, clock=lambda: now[0])
    reporter.plan([_file(100)])
    for step, received in enumerate([10, 20, 30, 40, 5, 150], start=1):
        now[0] = step * 0.125
        reporter.advance_bytes(received)
    # The rollback to 5 is not shown, and overshoot stops at the total.
    assert [e["downloadedBytes"] for e in _events(out)] == [0, 20, 40, 100]


def test_fully_cached_model_reaches_100_percent() -> None:
    events = _run([_file(3 * MB, cached=True), _file(MB, cached=True)])
    assert events[-1]["fraction"] == 1.0
    assert events[-1]["downloadedBytes"] == events[-1]["totalBytes"] == 4 * MB


@pytest.mark.parametrize("hub", [{"dry_run_error": TypeError("unexpected keyword 'dry_run'")}, {}])
def test_unknown_sizes_report_bytes_without_a_fraction(hub: dict[str, Any]) -> None:
    events = _run([_file(None)], **hub)
    assert all("fraction" not in e and "totalBytes" not in e for e in events[:-1])
    assert [e["downloadedBytes"] for e in events][-1] == 5 * MB
    assert events[-1]["fraction"] == 1.0


def test_failed_download_raises_without_a_final_event() -> None:
    def snapshot_download(*, dry_run: bool = False, **_: Any) -> Any:
        if dry_run:
            return [_file(MB)]
        raise OSError("connection reset")

    out = io.StringIO()
    with pytest.raises(OSError):
        download_model(REPO, "/models/example", uses_hub_cache=False, stream=out, snapshot_download=snapshot_download)
    assert [e.get("fraction") for e in _events(out)] == [None, 0.0]


def test_download_location_matches_the_loader() -> None:
    for uses_hub_cache, target in [(True, {"cache_dir": "/models"}), (False, {"local_dir": "/models/example"})]:
        calls: list = []
        download_model(REPO, "/models/example", uses_hub_cache=uses_hub_cache, stream=io.StringIO(),
                       snapshot_download=_hub([_file(MB)], calls=calls))
        assert calls == [(True, target), (False, target)]


def test_module_imports_without_third_party_packages() -> None:
    src = Path(__file__).resolve().parents[1] / "src"
    code = f"import sys; sys.path.insert(0, {str(src)!r}); from multi_lock_on_system_worker.model_download import cli"
    subprocess.run([sys.executable, "-I", "-S", "-c", code], check=True, timeout=60)


@pytest.mark.parametrize("installed,base_url,ready", [
    (False, None, False), (True, None, True), (False, "http://127.0.0.1:11434/v1", True),
])
def test_local_text_llm_readiness_names_the_dependencies_item(
    monkeypatch: pytest.MonkeyPatch, installed: bool, base_url: str | None, ready: bool
) -> None:
    monkeypatch.setattr("multi_lock_on_system_worker.main.importlib.util.find_spec",
                        lambda name: object() if installed and name == "mlx_lm" else None)
    result = handle_request({
        "requestID": "r1", "command": "test_engine",
        "testEngine": {"stage": "stage25Enrichment", "engine": "localLLM", "model": "m", "baseURL": base_url},
    }, out_stream=io.StringIO())["testEngineResult"]
    assert result["ready"] is ready
    assert ("mlx-lm" in result["availableExtras"]) is installed
    if not ready:
        assert "Local Text LLM (mlx-lm)" in result["detail"]

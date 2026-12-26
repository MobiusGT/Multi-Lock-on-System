from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import pytest
from PIL import Image

from multi_lock_on_system_worker.contact_sheet import ContactSheetArtifact
from multi_lock_on_system_worker.rate_limit import (
    BatchCheckpointStore,
    RateLimitError,
    RateLimitEvent,
    classify_rate_limit_error,
)
from multi_lock_on_system_worker.stage2_ocr import (
    SchemaValidationError,
    Stage2ProviderConfig,
    parse_and_validate_stage2_response,
    run_stage2_ocr,
)


def _make_png(path: Path) -> str:
    Image.new("RGB", (320, 60), color=(20, 28, 42)).save(path, format="PNG")
    return str(path)


def _cue_json(label: str, text: str, **extra: Any) -> dict[str, Any]:
    base = {
        "id": label,
        "text": text,
        "italic": False,
        "is_dual_speaker": False,
        "secondary_text": None,
        "is_source_hardsub_or_noise": False,
        "noise_reason": None,
        "is_text_clipped": False,
        "is_typeset": False,
        "typeset_category": None,
        "text_color_hex": None,
        "confidence": 0.98,
    }
    base.update(extra)
    return base


class _ScriptedRateLimitProvider:
    name = "geminiAPI"
    uses_local_accelerator = False

    def __init__(self, outcomes: list[str | Exception]) -> None:
        self._outcomes = list(outcomes)
        self.call_batches: list[int] = []

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        self.call_batches.append(artifact.batch_index)
        outcome = self._outcomes.pop(0)
        if isinstance(outcome, Exception):
            raise outcome
        return outcome


def test_429_per_minute_recovers_with_retry_after_and_backoff(tmp_path: Path) -> None:
    c1 = _make_png(tmp_path / "c1.png")
    good = json.dumps({"cues": [_cue_json("#001", "Relays online.")]})
    provider = _ScriptedRateLimitProvider(
        [
            RateLimitError("429 RESOURCE_EXHAUSTED retryDelay: 7s", retry_after_seconds=7.0, quota_scope="per_minute"),
            RateLimitError("429 Too Many Requests", quota_scope="per_minute"),
            good,
        ]
    )

    sleeps: list[float] = []
    rl_events: list[RateLimitEvent] = []

    res = run_stage2_ocr(
        {
            "jobID": "rl-rpm",
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "batchSize": 1,
            "outputDir": str(tmp_path / "stage2"),
            "checkpointFingerprint": "fp-rpm",
            "maxRateLimitWaitSeconds": 120,
            "cues": [{"id": "u1", "index": 1, "startMs": 0, "endMs": 1000, "cropPath": c1}],
        },
        provider_override=provider,
        on_rate_limited=lambda ev: rl_events.append(ev),
        sleep_fn=lambda s: sleeps.append(s),
    )

    assert res["pausedRateLimited"] is False
    assert len(res["cues"]) == 1
    assert res["cues"][0]["text"] == "Relays online."
    assert len(sleeps) == 2
    assert sleeps[0] == 7.0
    assert sleeps[1] >= 15.0  # 2nd backoff slot (15s + jitter)
    assert all(ev.quota_scope == "per_minute" for ev in rl_events)


def test_daily_quota_pauses_cleanly_and_resumes_from_checkpoint_without_duplicate_api_calls(tmp_path: Path) -> None:
    crops = [_make_png(tmp_path / f"c{i}.png") for i in range(3)]
    stage2_dir = tmp_path / "stage2"
    cues_payload = [
        {"id": f"u{i + 1}", "index": i + 1, "startMs": i * 2000, "endMs": i * 2000 + 1000, "cropPath": crops[i]}
        for i in range(3)
    ]

    # Run 1: Batch 0 succeeds, Batch 1 hits daily RPD quota -> pauses cleanly with Batch 0 saved on disk!
    provider_run1 = _ScriptedRateLimitProvider(
        [
            json.dumps({"cues": [_cue_json("#001", "Line One")]}),
            RateLimitError("429 RESOURCE_EXHAUSTED GenerateRequestsPerDayPerProjectPerModel", quota_scope="daily"),
        ]
    )
    rl_events: list[RateLimitEvent] = []
    res1 = run_stage2_ocr(
        {
            "jobID": "rl-rpd",
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "batchSize": 1,
            "outputDir": str(stage2_dir),
            "checkpointFingerprint": "fp-rpd",
            "dailyQuotaAction": "pause_and_resume",
            "cues": cues_payload,
        },
        provider_override=provider_run1,
        on_rate_limited=lambda ev: rl_events.append(ev),
        sleep_fn=lambda _s: None,
    )

    assert res1["pausedRateLimited"] is True
    assert res1["completedBatches"] == 1
    assert res1["totalBatches"] == 3
    assert res1["quotaScope"] == "daily"
    assert (stage2_dir / "batches" / "batch_001.json").is_file()
    assert (stage2_dir / "checkpoint.json").is_file()
    manifest = json.loads((stage2_dir / "checkpoint.json").read_text(encoding="utf-8"))
    assert manifest["status"] == "paused_rate_limited"
    assert manifest["completed_batches"] == [0]
    assert any(ev.quota_scope == "daily" for ev in rl_events)

    # Run 2 (Resume): Provider must ONLY be called for batches 1 and 2 — NEVER batch 0!
    provider_run2 = _ScriptedRateLimitProvider(
        [
            json.dumps({"cues": [_cue_json("#001", "Line Two")]}),
            json.dumps({"cues": [_cue_json("#001", "Line Three")]}),
        ]
    )
    res2 = run_stage2_ocr(
        {
            "jobID": "rl-rpd",
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "batchSize": 1,
            "outputDir": str(stage2_dir),
            "checkpointFingerprint": "fp-rpd",
            "dailyQuotaAction": "pause_and_resume",
            "cues": cues_payload,
        },
        provider_override=provider_run2,
        sleep_fn=lambda _s: None,
    )

    assert res2["pausedRateLimited"] is False
    assert provider_run2.call_batches == [1, 2]
    assert [c["text"] for c in res2["cues"]] == ["Line One", "Line Two", "Line Three"]


def test_daily_quota_fallback_to_local_or_lan_completes_remaining_batches(tmp_path: Path) -> None:
    crops = [_make_png(tmp_path / f"c{i}.png") for i in range(2)]
    primary = _ScriptedRateLimitProvider(
        [
            json.dumps({"cues": [_cue_json("#001", "Cloud Batch 1")]}),
            RateLimitError("429 Daily quota exceeded", quota_scope="daily"),
        ]
    )
    fallback = _ScriptedRateLimitProvider(
        [
            json.dumps({"cues": [_cue_json("#001", "Local Fallback Batch 2")]}),
        ]
    )

    res = run_stage2_ocr(
        {
            "jobID": "rl-fb",
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "batchSize": 1,
            "outputDir": str(tmp_path / "stage2"),
            "checkpointFingerprint": "fp-fb",
            "dailyQuotaAction": "fallback_local_or_lan",
            "fallbackEngine": "remoteLAN",
            "fallbackModel": "qwen3.8:27b",
            "cues": [
                {"id": "u1", "index": 1, "startMs": 0, "endMs": 1000, "cropPath": crops[0]},
                {"id": "u2", "index": 2, "startMs": 2000, "endMs": 3000, "cropPath": crops[1]},
            ],
        },
        provider_override=primary,
        fallback_provider_override=fallback,
        sleep_fn=lambda _s: None,
    )

    assert res["pausedRateLimited"] is False
    assert res["provider"] == "remoteLAN"
    assert [c["text"] for c in res["cues"]] == ["Cloud Batch 1", "Local Fallback Batch 2"]
    assert fallback.call_batches == [1]


def test_typeset_classification_and_color_hex_validation() -> None:
    raw = json.dumps(
        {
            "cues": [
                _cue_json(
                    "#001",
                    "EPISODE 01: CELESTIAL BEING",
                    is_typeset=True,
                    typeset_category="title_card",
                    text_color_hex="ffcc00",
                )
            ]
        }
    )
    parsed = parse_and_validate_stage2_response(raw, ["#001"])
    assert parsed[0]["is_typeset"] is True
    assert parsed[0]["typeset_category"] == "title_card"
    assert parsed[0]["text_color_hex"] == "#FFCC00"

    bad_cat = json.dumps({"cues": [_cue_json("#001", "Test", is_typeset=True, typeset_category="bogus_kind")]})
    with pytest.raises(SchemaValidationError, match="typeset_category"):
        parse_and_validate_stage2_response(bad_cat, ["#001"])

    bad_hex = json.dumps({"cues": [_cue_json("#001", "Test", is_typeset=True, text_color_hex="not-hex")]})
    with pytest.raises(SchemaValidationError, match="text_color_hex"):
        parse_and_validate_stage2_response(bad_hex, ["#001"])

    info = classify_rate_limit_error(RuntimeError("HTTP 429 RESOURCE_EXHAUSTED RetryInfo retryDelay: 12s"))
    assert info.is_rate_limit is True
    assert info.retry_after_seconds == 12.0
    assert info.quota_scope == "per_minute"


def test_503_backoff_jitter_logged_and_excluded_from_ocr_latency(tmp_path, monkeypatch):
    monkeypatch.setenv("MLS_LOG_DIR", str(tmp_path))
    monkeypatch.setattr("multi_lock_on_system_worker.rate_limit.random.uniform", lambda lo, hi: hi)
    good = json.dumps({"cues": [_cue_json("#001", "Clear sky.")]})
    provider = _ScriptedRateLimitProvider([RuntimeError("503 UNAVAILABLE") for _ in range(3)] + [good])
    payload = {
        "jobID": "overload", "engine": "geminiAPI", "model": "gemini-helium", "batchSize": 1,
        "outputDir": str(tmp_path / "stage2"), "checkpointFingerprint": "overload",
        "cues": [{"id": "c", "index": 1, "startMs": 0, "endMs": 1000, "cropPath": _make_png(tmp_path / "c.png")}],
    }
    delays, samples, events = [], [], []
    run_stage2_ocr(payload, provider_override=provider, sleep_fn=delays.append, on_completion=samples.append,
                   on_rate_limited=events.append)
    assert delays == pytest.approx([2.4, 4.8, 9.6])
    assert len(samples) == 1 and samples[0]["seconds"] < min(delays)
    assert all("503" in event.message for event in events)
    logged = [json.loads(line) for line in (tmp_path / "worker.log").read_text().splitlines()]
    assert [row["attempt"] for row in logged if row["event"] == "provider_retry"] == [1, 2, 3]
    payload["outputDir"] = str(tmp_path / "bounded")
    provider = _ScriptedRateLimitProvider([RuntimeError("503 UNAVAILABLE")] * 5)
    with pytest.raises(RuntimeError, match="503"):
        run_stage2_ocr(payload, provider_override=provider, sleep_fn=delays.append)
    assert len(provider.call_batches) == 5

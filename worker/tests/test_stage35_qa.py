from __future__ import annotations

import json
import sys
import types
from pathlib import Path

from multi_lock_on_system_worker.rate_limit import RateLimitError
from multi_lock_on_system_worker.stage35_qa import (
    clamped_gemini_thinking_level,
    parse_stage35_qa_response,
    run_stage35_qa,
)


def test_thinking_level_never_sends_minimal_and_clamps_carbon() -> None:
    assert clamped_gemini_thinking_level("minimal", "gemini-4-neon") == "medium"
    assert clamped_gemini_thinking_level("xhigh", "gemini-4-neon") == "xhigh"
    assert clamped_gemini_thinking_level("xhigh", "gemini-4-carbon") == "high"


def test_parse_stage35_qa_drops_noop_and_unknown_cue_ids() -> None:
    cues_by_id = {
        "c1": {"id": "c1", "ocrText": "Don't pull my leg.", "sttOriginal": "足を引っ張るな。"},
        "c2": {"id": "c2", "ocrText": "All relays online.", "sttOriginal": "全リレー稼働。"},
    }
    raw = json.dumps(
        {
            "suggestions": [
                {
                    "cue_id": "c1",
                    "original_english": "Don't pull my leg.",
                    "aligned_source_stt": "足を引っ張るな。",
                    "suggested_revision": "Don't hold me back.",
                    "rationale": "Idiom mistranslation.",
                },
                {
                    # No-op suggestion identical to original -> must be dropped
                    "cue_id": "c2",
                    "original_english": "All relays online.",
                    "aligned_source_stt": "全リレー稼働。",
                    "suggested_revision": "All relays online.",
                    "rationale": "No change.",
                },
                {
                    # Unknown cue_id -> must be dropped
                    "cue_id": "unknown-99",
                    "original_english": "Ghost",
                    "suggested_revision": "Phantom",
                    "rationale": "Hallucinated ID.",
                },
            ]
        }
    )

    parsed = parse_stage35_qa_response(raw, cues_by_id)
    assert len(parsed) == 1
    assert parsed[0]["cueID"] == "c1"
    assert parsed[0]["suggestedRevision"] == "Don't hold me back."


def test_stage35_qa_checkpoints_batches_across_daily_quota_and_returns_advisory_only(tmp_path: Path) -> None:
    out_dir = tmp_path / "stage35"
    cues = [
        {"id": "c1", "index": 1, "startMs": 1000, "endMs": 2500, "ocrText": "Don't pull my leg.", "sttOriginal": "足を引っ張るな。", "sttEnglish": "Don't hold me back."},
        {"id": "c2", "index": 2, "startMs": 3000, "endMs": 4500, "ocrText": "All relays online.", "sttOriginal": "全リレー稼働。", "sttEnglish": "All relays online."},
        {"id": "c3", "index": 3, "startMs": 5000, "endMs": 6500, "ocrText": "Fire at Ptolemaios!", "sttOriginal": "プトレマイオスを守るぞ！", "sttEnglish": "Protect the Ptolemaios!"},
    ]
    glossary = [{"term": "Ptolemaios", "reading": "プトレマイオス", "category": "Ship"}]
    prompts_seen: list[str] = []

    def flaky_qa(prompt: str, _engine: str, _model: str, thinking: str) -> str:
        prompts_seen.append(prompt)
        assert thinking == "medium"
        if "c3" in prompt:
            raise RateLimitError("Daily RPD limit reached", quota_scope="daily")
        return json.dumps(
            {
                "suggestions": [
                    {
                        "cue_id": "c1",
                        "original_english": "Don't pull my leg.",
                        "aligned_source_stt": "足を引っ張るな。",
                        "suggested_revision": "Don't hold me back.",
                        "rationale": "Idiom: 足を引っ張る means hold back.",
                    }
                ]
            }
        )

    samples = []
    paused = run_stage35_qa(
        {
            "jobID": "job-qa",
            "sourceLanguage": "jpn",
            "engine": "geminiAPI",
            "model": "gemini-4-neon",
            "thinkingLevel": "medium",
            "batchSize": 2,
            "glossary": glossary,
            "cues": cues,
            "outputDir": str(out_dir),
            "dailyQuotaAction": "pause",
        },
        on_completion=samples.append,
        llm_call=flaky_qa,
        sleep_fn=lambda _s: None,
    )

    assert [(s["count"], s["completed"], s["total"]) for s in samples] == [(2, 2, 3)]
    assert paused["pausedRateLimited"] is True
    assert paused["completedBatches"] == 1
    assert paused["totalBatches"] == 2
    assert "Ptolemaios" in prompts_seen[0]

    resumed_calls = 0

    def healthy_qa(prompt: str, _engine: str, _model: str, _thinking: str) -> str:
        nonlocal resumed_calls
        resumed_calls += 1
        return json.dumps(
            {
                "suggestions": [
                    {
                        "cue_id": "c3",
                        "original_english": "Fire at Ptolemaios!",
                        "aligned_source_stt": "プトレマイオスを守るぞ！",
                        "suggested_revision": "Protect the Ptolemaios!",
                        "rationale": "Inverted verb: 守る means protect, not fire at.",
                    }
                ]
            }
        )

    done = run_stage35_qa(
        {
            "jobID": "job-qa",
            "sourceLanguage": "jpn",
            "engine": "geminiAPI",
            "model": "gemini-4-neon",
            "thinkingLevel": "medium",
            "batchSize": 2,
            "glossary": glossary,
            "cues": cues,
            "outputDir": str(out_dir),
            "dailyQuotaAction": "pause",
        },
        llm_call=healthy_qa,
        sleep_fn=lambda _s: None,
    )

    assert done["pausedRateLimited"] is False
    assert resumed_calls == 1
    assert [s["cueID"] for s in done["suggestions"]] == ["c1", "c3"]
    assert (out_dir / "qa.json").is_file()


def test_stage35_local_llm_releases_mlx_cache(tmp_path: Path, monkeypatch) -> None:
    cleared = {"called": False}
    fake_mlx_core = types.ModuleType("mlx.core")
    fake_mlx_core.metal = types.SimpleNamespace(clear_cache=lambda: cleared.__setitem__("called", True))
    monkeypatch.setitem(sys.modules, "mlx.core", fake_mlx_core)

    res = run_stage35_qa(
        {
            "jobID": "job-qa-local",
            "sourceLanguage": "jpn",
            "engine": "localLLM",
            "model": "mlx-community/Qwen3.8-27B-4bit",
            "cues": [{"id": "c1", "index": 1, "startMs": 0, "endMs": 1500, "ocrText": "Hello."}],
            "outputDir": str(tmp_path / "out"),
        },
        llm_call=lambda *_a: json.dumps({"suggestions": []}),
    )
    assert res["memoryReleased"] is True
    assert cleared["called"] is True

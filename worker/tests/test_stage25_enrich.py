from __future__ import annotations

import json
import sys
import types
from pathlib import Path

from multi_lock_on_system_worker.rate_limit import RateLimitError
from multi_lock_on_system_worker.stage25_enrich import (
    build_stage25_batch_prompt,
    romanize_deterministic,
    run_stage25_enrich,
)


def test_deterministic_romanizers_run_offline_for_japanese_chinese_and_korean() -> None:
    jp_romaji = romanize_deterministic("目標を駆逐する", "jpn")
    assert jp_romaji
    # cutlet / pykakasi produces accurate Latin Hepburn romaji offline
    assert any(tok in jp_romaji.lower() for tok in ("mokuhyo", "mokuhyou", "kuchiku"))

    zh_pinyin = romanize_deterministic("你好世界", "zho")
    assert zh_pinyin
    assert "nǐ" in zh_pinyin.lower() or "ni" in zh_pinyin.lower()

    ko_rom = romanize_deterministic("안녕하세요", "kor")
    assert ko_rom
    assert "annyeong" in ko_rom.lower()

    # English needs no redundant romanization
    assert romanize_deterministic("All systems green.", "eng") == ""


def test_stage25_deterministic_romanizer_with_disabled_translator_makes_zero_api_calls(tmp_path: Path) -> None:
    called = {"count": 0}

    def should_not_call(*_args):
        called["count"] += 1
        return "{}"

    out_dir = tmp_path / "stage25"
    res = run_stage25_enrich(
        {
            "jobID": "job-offline-rom",
            "sourceLanguage": "jpn",
            "romanizerEngine": "deterministic",
            "translatorEngine": "disabled",
            "translatorModel": "",
            "segments": [
                {"id": "s1", "startMs": 500, "endMs": 2000, "language": "jpn", "text": "東京タワーへ行く"},
            ],
            "outputDir": str(out_dir),
        },
        llm_call=should_not_call,
    )

    assert called["count"] == 0
    assert res["pausedRateLimited"] is False
    assert len(res["segments"]) == 1
    assert res["segments"][0]["romanized"]
    assert res["segments"][0]["englishTranslation"] == ""
    assert (out_dir / "enrich.json").is_file()


def test_stage25_llm_batches_include_show_glossary_and_checkpoint_across_daily_quota(tmp_path: Path) -> None:
    out_dir = tmp_path / "stage25_cloud"
    seen_prompts: list[str] = []

    segments = [
        {"id": "s1", "startMs": 500, "endMs": 2000, "language": "jpn", "text": "プトレマイオスへ帰艦する。"},
        {"id": "s2", "startMs": 2500, "endMs": 4000, "language": "jpn", "text": "ヴェーダの予測通りだ。"},
        {"id": "s3", "startMs": 4500, "endMs": 6000, "language": "jpn", "text": "トランザムを起動しろ！"},
    ]
    glossary = [
        {"term": "Ptolemaios", "reading": "プトレマイオス", "category": "Ship"},
        {"term": "Veda", "reading": "ヴェーダ", "category": "System"},
    ]

    # Batch size 2 -> 2 batches ([s1, s2], [s3]); batch 2 hits daily quota first time
    def flaky_llm(prompt: str, _engine: str, _model: str) -> str:
        seen_prompts.append(prompt)
        targets = prompt.split("FOLLOWING DIALOGUE")[0]
        if '"s3"' in targets:
            raise RateLimitError("Daily quota exceeded (RPD)", quota_scope="daily")
        return json.dumps(
            {
                "segments": [
                    {"id": "s1", "romanized": "Putoremaiosu e kikan suru.", "english_translation": "Returning to the Ptolemaios."},
                    {"id": "s2", "romanized": "Veeda no yosoku doori da.", "english_translation": "Just as Veda predicted."},
                ]
            }
        )

    samples = []
    paused = run_stage25_enrich(
        {
            "jobID": "job-s25",
            "sourceLanguage": "jpn",
            "romanizerEngine": "llm",
            "translatorEngine": "cloudLLM",
            "translatorModel": "gemini-helium",
            "batchSize": 2,
            "glossary": glossary,
            "segments": segments,
            "outputDir": str(out_dir),
            "dailyQuotaAction": "pause",
        },
        on_completion=samples.append,
        llm_call=flaky_llm,
        sleep_fn=lambda _s: None,
    )

    assert [(s["count"], s["completed"], s["total"]) for s in samples] == [(2, 2, 3)]
    assert paused["pausedRateLimited"] is True
    assert paused["completedBatches"] == 1
    assert paused["totalBatches"] == 2
    assert "Ptolemaios" in seen_prompts[0] and "プトレマイオス" in seen_prompts[0]
    assert "Veda" in seen_prompts[0]

    # Resume -> batch 1 loads from checkpoint without re-calling LLM; batch 2 finishes cleanly!
    resumed_prompts: list[str] = []

    def healthy_llm(prompt: str, _engine: str, _model: str) -> str:
        resumed_prompts.append(prompt)
        return json.dumps(
            {
                "segments": [
                    {"id": "s3", "romanized": "Toranzamu o kidou shiro!", "english_translation": "Activate Trans-Am!"}
                ]
            }
        )

    completed = run_stage25_enrich(
        {
            "jobID": "job-s25",
            "sourceLanguage": "jpn",
            "romanizerEngine": "llm",
            "translatorEngine": "cloudLLM",
            "translatorModel": "gemini-helium",
            "batchSize": 2,
            "glossary": glossary,
            "segments": segments,
            "outputDir": str(out_dir),
            "dailyQuotaAction": "pause",
        },
        llm_call=healthy_llm,
        sleep_fn=lambda _s: None,
    )

    assert completed["pausedRateLimited"] is False
    assert len(resumed_prompts) == 1
    assert "プトレマイオス" in resumed_prompts[0]  # neighboring context + glossary preserved
    assert [s["englishTranslation"] for s in completed["segments"]] == [
        "Returning to the Ptolemaios.",
        "Just as Veda predicted.",
        "Activate Trans-Am!",
    ]
    assert completed["segments"][0]["romanized"] == "Putoremaiosu e kikan suru."
    assert (out_dir / "enrich.json").is_file()


def test_stage25_local_llm_releases_mlx_metal_cache(tmp_path: Path, monkeypatch) -> None:
    cleared = {"called": False}
    fake_mlx_core = types.ModuleType("mlx.core")
    fake_mlx_core.metal = types.SimpleNamespace(clear_cache=lambda: cleared.__setitem__("called", True))
    monkeypatch.setitem(sys.modules, "mlx.core", fake_mlx_core)

    res = run_stage25_enrich(
        {
            "jobID": "job-local-25",
            "sourceLanguage": "jpn",
            "romanizerEngine": "deterministic",
            "translatorEngine": "localLLM",
            "translatorModel": "mlx-community/Qwen3.8-27B-4bit",
            "segments": [{"id": "s1", "startMs": 0, "endMs": 1500, "language": "jpn", "text": "発進する！"}],
            "outputDir": str(tmp_path / "out"),
        },
        llm_call=lambda _p, _e, _m: json.dumps({"segments": [{"id": "s1", "romanized": "", "english_translation": "Launching!"}]}),
    )

    assert res["memoryReleased"] is True
    assert cleared["called"] is True
    assert res["segments"][0]["englishTranslation"] == "Launching!"
    assert res["segments"][0]["romanized"]

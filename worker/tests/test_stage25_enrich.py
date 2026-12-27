from __future__ import annotations

import io
import json
import re
import sys
import types
from pathlib import Path
from typing import Any, Callable

import pytest

from multi_lock_on_system_worker import mlx_lm_session, stage25_enrich
from multi_lock_on_system_worker.hepburn import romanization_backend
from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.mlx_lm_session import reply_text, text_around
from multi_lock_on_system_worker.rate_limit import RateLimitError
from multi_lock_on_system_worker.run_manifest import checkpointed
from multi_lock_on_system_worker.stage25_enrich import (
    Stage25ProviderError,
    build_stage25_batch_prompt,
    parse_enrichment,
    retry_groups,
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
        if "トランザムを起動しろ" in targets:
            raise RateLimitError("Daily quota exceeded (RPD)", quota_scope="daily")
        return json.dumps(
            {
                "segments": [
                    {"id": "1", "romanized": "Putoremaiosu e kikan suru.", "english_translation": "Returning to the Ptolemaios."},
                    {"id": "2", "romanized": "Veeda no yosoku doori da.", "english_translation": "Just as Veda predicted."},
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
                    {"id": "1", "romanized": "Toranzamu o kidou shiro!", "english_translation": "Activate Trans-Am!"}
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
        llm_call=lambda _p, _e, _m: json.dumps({"segments": [{"id": "1", "romanized": "", "english_translation": "Launching!"}]}),
    )

    assert res["memoryReleased"] is True
    assert cleared["called"] is True
    assert res["segments"][0]["englishTranslation"] == "Launching!"
    assert res["segments"][0]["romanized"]


# MARK: - 21b (S-166) One bad line costs one line. All lines are written for these tests (CC0).


@pytest.fixture
def worker_log(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> Callable[[], list[dict[str, Any]]]:
    monkeypatch.setenv("MLS_LOG_DIR", str(tmp_path / "logs"))
    path = tmp_path / "logs" / "worker.log"
    return lambda: [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []


def _job(folder: Path, texts: list[str], **extra: Any) -> dict[str, Any]:
    return {
        "jobID": "j", "sourceLanguage": "jpn", "romanizerEngine": "disabled", "translatorEngine": "localLLM",
        "translatorModel": "m", "outputDir": str(folder), "segments": [
            {"id": f"00000000-0000-4000-8000-{i:012d}", "startMs": i * 1000, "endMs": i * 1000 + 900, "text": text,
             "cueID": f"cue-{i}"} for i, text in enumerate(texts, start=1)
        ], **extra,
    }


def _targets(prompt: str) -> list[dict[str, str]]:
    return json.loads(prompt.split("TARGET SEGMENTS:\n")[1].split("\n")[0])


class Model:
    """Answers `EN <text>` for each line it is asked for. `spoil` may change the lines of one request, counted from 0."""

    def __init__(self, spoil: Callable[[int, list[str]], list[str]] | None = None) -> None:
        self.asked: list[list[str]] = []
        self.prompts: list[str] = []
        self.spoil = spoil or (lambda _turn, lines: lines)

    def __call__(self, prompt: str, *_: Any) -> str:
        targets = _targets(prompt)
        self.prompts.append(prompt)
        self.asked.append([t["id"] for t in targets])
        lines = [json.dumps({"id": t["id"], "en": f"EN {t['text']}"}, ensure_ascii=False) for t in targets]
        return "\n".join(self.spoil(len(self.asked) - 1, lines))


def _english(result: dict[str, Any]) -> list[str]:
    return [segment["englishTranslation"] for segment in result["segments"]]


@pytest.mark.parametrize("broken", [
    '{"id":"3","en":"He said "go" to me"}',  # Quotes without a backslash.
    '{"id":"3","en":"no end}',
    '{"id":"3" "en":"no comma"}',
    '{"id":"3","en":"no brace"',
    "I cannot translate this one.",
])
def test_a_broken_line_in_the_middle_costs_only_itself(tmp_path: Path, worker_log: Any, broken: str) -> None:
    model = Model(lambda turn, lines: [*lines[:2], broken, *lines[3:]] if turn == 0 else lines)
    result = run_stage25_enrich(_job(tmp_path / "s", ["一", "二", "三", "四", "五"]), llm_call=model)
    assert _english(result) == ["EN 一", "EN 二", "EN 三", "EN 四", "EN 五"]
    assert model.asked == [["1", "2", "3", "4", "5"], ["3"]], "only the broken line is asked for again, by the same number"
    assert "missingLines" not in result
    [entry] = [e for e in worker_log() if e["event"] == "stage25_invalid_response"]
    assert entry["missing_ids"] == ["3"] and entry["requested"] == 5
    if broken.startswith("{"):
        assert entry["position"] > len('{"id": "1", "en": "EN 一"}\n') * 2, "the position is that of the slip, not of the start"
        assert broken[-12:] in entry["around"]


def test_a_broken_record_in_the_envelope_of_a_server_keeps_its_neighbors(tmp_path: Path) -> None:
    replies = iter([
        '{"segments":[{"id":"1","en":"One"},{"id":"2","en":"T"wo"},{"id":3,"en":"Three"}]}', '{"segments":[{"id":"2","en":"Two"}]}',
    ])
    prompts: list[str] = []
    result = run_stage25_enrich(
        _job(tmp_path / "s", ["一", "二", "三"], translatorEngine="cloudLLM", translatorModel="gemini-helium"),
        llm_call=lambda prompt, *_: prompts.append(prompt) or next(replies),
    )
    assert _english(result) == ["One", "Two", "Three"]
    assert all('{"segments":[{"id":"1","en":"..."}]}' in prompt for prompt in prompts), "servers keep the envelope"


def test_a_reply_that_was_cut_off_keeps_its_whole_lines_and_the_rest_comes_in_smaller_groups(tmp_path: Path) -> None:
    model = Model(lambda turn, lines: [*lines[:14], lines[14][:12]] if turn == 0 else lines)
    result = run_stage25_enrich(_job(tmp_path / "s", [f"行{i}" for i in range(40)], batchSize=40), llm_call=model)
    assert _english(result) == [f"EN 行{i}" for i in range(40)]
    assert [len(ids) for ids in model.asked] == [40, 7, 7, 7, 5]
    assert model.asked[1] == [str(i) for i in range(15, 22)]


def test_a_line_without_an_answer_is_named_and_the_stage_goes_on(tmp_path: Path, worker_log: Any) -> None:
    def spoil(_turn: int, lines: list[str]) -> list[str]:
        return [line for line in lines if "四" not in line]

    model = Model(spoil)
    stream, job = io.StringIO(), _job(tmp_path / "s", ["一", "二", "三", "四", "五", "六"], batchSize=4)
    result = run_stage25_enrich(job, llm_call=model)
    assert _english(result) == ["EN 一", "EN 二", "EN 三", "", "EN 五", "EN 六"], "no text is made up"
    assert result["missingLines"] == [{"id": job["segments"][3]["id"], "cueID": "cue-4", "startMs": 4000, "text": "四"}]
    assert model.asked == [["1", "2", "3", "4"], ["4"], ["4"], ["1", "2"]], "two more tries, then the next batch"
    assert [e["ids"] for e in worker_log() if e["event"] == "stage25_missing_lines"] == [[job["segments"][3]["id"]]]
    # The next run asks for this line only, and a run after that finds everything done.
    healthy = Model()
    assert _english(run_stage25_enrich(job, llm_call=healthy))[3] == "EN 四"
    assert healthy.asked == [["4"]]
    assert "missingLines" not in run_stage25_enrich(job, llm_call=healthy) and len(healthy.asked) == 1

    event = handle_request({"requestID": "r", "command": "stage25_enrich", "stage25Enrich": _job(
        tmp_path / "t", ["一", "二"], mockBatchResponses=['{"id":1,"en":"One"}', "", ""],
    )}, out_stream=stream)
    assert event["stage25Result"]["missingLines"][0]["text"] == "二" and "1 line without an answer" in event["message"]


def test_a_model_that_answers_nothing_stops_the_stage_early(tmp_path: Path, worker_log: Any) -> None:
    model = Model(lambda *_: ["Sorry."])
    with pytest.raises(Stage25ProviderError, match="not valid JSON for any of 40 lines"):
        run_stage25_enrich(_job(tmp_path / "s", ["行"] * 200, batchSize=40), llm_call=model)
    assert [len(ids) for ids in model.asked] == [40, 10, 10, 10, 10], "one batch and one round, not all five batches"


@pytest.mark.parametrize("count", [1, 2, 5, 9, 40, 500])
def test_retries_are_bounded_and_ask_for_each_line_once(count: int) -> None:
    lines = [{"id": str(i)} for i in range(count)]
    for attempt in (1, 2):
        groups = retry_groups(lines, count, attempt)
        assert [line for group in groups for line in group] == lines and len(groups) <= 4 * attempt
        assert count == 1 or max(map(len, groups)) < count


def test_unknown_and_duplicate_ids_are_rejected(tmp_path: Path) -> None:
    text = "\n".join([
        '{"id":"1","en":"One"}', '{"id":"2","en":"Two"}', '{"id":2,"en":"Other two"}', '{"id":"9","en":"Nobody asked"}',
        '{"en":"No id"}', '{"id":true,"en":"True"}', '{"id":"4","en":7}', '{"id":"5","en":" "}', '{"id":"6","en":"\\ud800"}',
    ])
    rows, faults = parse_enrichment(text, {str(i) for i in range(1, 7)})
    assert {key: row["english_translation"] for key, row in rows.items()} == {"1": "One"}, "a number that came twice counts for nobody"
    assert [fault.error for fault in faults] == [
        "Duplicate id 2", "Unknown id '9'", "A record without an id", "A record without an id", "Invalid text for id 4", "No text for id 5",
        "Invalid text for id 6",
    ]
    model = Model(lambda turn, lines: [lines[0], lines[0].replace("一", "二"), lines[1].replace('"2"', '"7"')] if turn == 0 else lines)
    result = run_stage25_enrich(_job(tmp_path / "s", ["一", "二"]), llm_call=model)
    assert _english(result) == ["EN 一", "EN 二"] and model.asked == [["1", "2"], ["1"], ["2"]]
    # The IDs of the segments are never sent, so an answer cannot use them.
    assert not any("00000000-0000" in prompt for prompt in model.prompts)
    assert parse_enrichment('{"id":"00000000-0000-4000-8000-000000000001","en":"x"}', {"1"})[0] == {}


@pytest.mark.parametrize("wrapped", [
    '<|channel>thought\nDraft: {"id":"1","en":"Draft"}\n<channel|>\n```json\n%s\n```',
    '<thought>{"id":"2","en":"Draft"}</thought>\n```\n%s\n```\nDone.',
    "<think>\nshort\n</think>\n  ```ndjson\n%s\n  ```  ",
    "<|channel>thought\nnever closed\n%s",
    "Here are the lines:\n%s",
])
def test_gemma_thoughts_and_fences_go_before_the_lines_are_read(tmp_path: Path, wrapped: str) -> None:
    replies = iter([wrapped % '{"id":"1","en":"One"}\n{"id":"2","en":"Use ``` here"}'])
    result = run_stage25_enrich(_job(tmp_path / "s", ["一", "二"]), llm_call=lambda *_: next(replies))
    assert _english(result) == ["One", "Use ``` here"]


def test_local_models_write_one_object_per_line_and_never_think(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    from test_mlx_lm_session import GEMMA_4, FakeLM

    def reply(prompt: str) -> str:
        lines = [json.dumps({"id": t["id"], "en": t["text"]}, ensure_ascii=False) for t in _targets(prompt)]
        if len(fake.prompts) == 1:
            lines[2] = lines[2].replace('"}', "")
        return "<|channel>thought\n<channel|>```json\n" + "\n".join(lines) + "\n```"

    fake = FakeLM(monkeypatch, reply)
    result = run_stage25_enrich(_job(tmp_path / "s", ["一", "二", "三", "四"], translatorModel=GEMMA_4))
    assert _english(result) == ["一", "二", "三", "四"]
    assert fake.thinking == [False, False], "an answer with whole lines is used, and only the broken one is asked for again"
    assert fake.budgets == [16_384, 1_024 + 512], "a line that never ends cannot take the room of a whole batch again"
    assert '{"id":"1","en":"..."}' in fake.prompts[0] and '"segments"' not in fake.prompts[0]


@pytest.mark.parametrize("engine", ["localLLM", "remoteLAN"])
def test_a_server_only_gets_json_mode_for_the_envelope(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, engine: str) -> None:
    bodies: list[dict[str, Any]] = []

    def post(_url: str, *, json: dict[str, Any], **_: Any) -> Any:
        bodies.append(json)
        content = '{"id":"1","en":"One"}\n{"id":"2","en":"Two"}'
        return types.SimpleNamespace(
            status_code=200, headers={}, raise_for_status=lambda: None,
            content=stage25_enrich.json.dumps({"choices": [{"message": {"content": content}}]}).encode(),
        )

    monkeypatch.setattr(stage25_enrich, "post", post)
    result = run_stage25_enrich(_job(tmp_path / "s", ["一", "二"], translatorEngine=engine, baseURL="http://127.0.0.1:1234"))
    assert _english(result) == ["One", "Two"], "either format is read from either engine"
    assert ("response_format" in bodies[0]) == (engine == "remoteLAN"), "JSON mode ends an answer after its first object"


def test_lines_without_words_are_never_sent(tmp_path: Path) -> None:
    def never(*_: Any) -> str:
        raise AssertionError("nothing to translate")

    samples: list[dict[str, Any]] = []
    quiet = run_stage25_enrich(
        _job(tmp_path / "quiet", ["……", "！？", "♪〜", ""], romanizerEngine="llm"), llm_call=never, on_completion=samples.append,
    )
    assert _english(quiet) == ["……", "！？", "♪〜", ""] == [segment["romanized"] for segment in quiet["segments"]]
    assert "missingLines" not in quiet and quiet["usage"]["requestCount"] == 0
    assert [segment["cueID"] for segment in quiet["segments"]] == ["cue-1", "cue-2", "cue-3", "cue-4"]

    model = Model()
    mixed = run_stage25_enrich(_job(tmp_path / "mixed", ["一", "……", "２", "！"]), llm_call=model, on_completion=samples.append)
    assert _english(mixed) == ["EN 一", "……", "EN 2", "！"] and model.asked == [["1", "2"]]
    assert "……" not in model.prompts[0] and [(s["completed"], s["total"]) for s in samples] == [(4, 4)]


def test_a_partial_checkpoint_resumes_with_the_cue_of_each_line(tmp_path: Path) -> None:
    """An opening lyric and its translation have the same times and words. Each stays with its own cue."""
    job = _job(tmp_path / "s", ["夜を越えて", "夜を越えて", "……", "朝が来る", "朝が来る"])
    for left, right in ((0, 1), (3, 4)):
        for key in ("startMs", "endMs"):
            job["segments"][right][key] = job["segments"][left][key]
    cues = ["op-jp-1", "op-en-1", "op-quiet", "op-jp-2", "op-en-2"]
    for segment, cue in zip(job["segments"], cues):
        segment["cueID"] = cue

    def killed(prompt: str, *_: Any) -> str:
        if len(_targets(prompt)) < 4:
            raise KeyboardInterrupt
        return '{"id":"1","en":"Past the night (JP)"}\n{"id":"2","en":"Past the night (EN)"}\n{"id":"3","en":"Bro"ken"}'

    with pytest.raises(KeyboardInterrupt):
        run_stage25_enrich(job, llm_call=killed)
    asked: list[list[dict[str, str]]] = []

    def resumed(prompt: str, *_: Any) -> str:
        asked.append(_targets(prompt))
        return '{"id":"4","en":"Morning comes (EN)"}\n{"id":"3","en":"Morning comes (JP)"}'

    result = run_stage25_enrich(job, llm_call=resumed)
    assert asked == [[{"id": "3", "text": "朝が来る"}, {"id": "4", "text": "朝が来る"}]], "saved lines are not asked for again"
    assert [(s["cueID"], s["englishTranslation"]) for s in result["segments"]] == [
        ("op-jp-1", "Past the night (JP)"), ("op-en-1", "Past the night (EN)"), ("op-quiet", "……"),
        ("op-jp-2", "Morning comes (JP)"), ("op-en-2", "Morning comes (EN)"),
    ]
    assert [s["cueID"] for s in json.loads((tmp_path / "s" / "enrich.json").read_text())] == cues


def test_a_daily_quota_during_a_retry_keeps_the_lines_that_came(tmp_path: Path) -> None:
    job = _job(tmp_path / "s", ["一", "二", "三"], translatorEngine="cloudLLM", translatorModel="gemini-helium")

    def cloud(prompt: str, *_: Any) -> str:
        if len(_targets(prompt)) == 1:
            raise RateLimitError("Daily quota exceeded (RPD)", quota_scope="daily")
        return '{"segments":[{"id":"1","en":"One"},{"id":"3","en":"Three"}]}'

    paused = run_stage25_enrich(job, llm_call=cloud, sleep_fn=lambda _s: None)
    assert paused["pausedRateLimited"] and _english(paused) == ["One", "", "Three"] and "missingLines" not in paused
    model = Model()
    assert _english(run_stage25_enrich(job, llm_call=model)) == ["One", "EN 二", "Three"] and model.asked == [["2"]]


def test_checkpoints_of_the_old_format_are_dropped(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    job = _job(tmp_path / "s", ["一", "二"], batchSize=1)
    old = checkpointed("stage25_enrich")(run_stage25_enrich.__wrapped__)

    def stops(prompt: str, *_: Any) -> str:
        if "二" in json.dumps(_targets(prompt), ensure_ascii=False):
            raise KeyboardInterrupt
        return '{"id":"1","en":"Old"}'

    with pytest.raises(KeyboardInterrupt):
        old(job, llm_call=stops)
    assert (tmp_path / "s" / "batches" / "batch_001.json").is_file()
    model = Model()
    assert _english(run_stage25_enrich(job, llm_call=model)) == ["EN 一", "EN 二"] and len(model.asked) == 2


def test_half_an_answer_is_kept_while_the_other_half_is_asked_for(tmp_path: Path) -> None:
    replies = iter(['{"id":"1","romaji":"","en":"Okay"}', '{"id":"1","romaji":"Oukei","en":""}'])
    result = run_stage25_enrich(_job(tmp_path / "s", ["ＯＫ"], romanizerEngine="llm"), llm_call=lambda *_: next(replies))
    assert (result["segments"][0]["romanized"], _english(result)) == ("Oukei", ["Okay"])


def test_deepl_answers_by_position_only_when_none_is_missing(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    monkeypatch.setattr(stage25_enrich, "resolve_api_key", lambda *_: "key")
    sizes: list[int] = []

    def post(_url: str, *, json: dict[str, Any], **_: Any) -> Any:
        sizes.append(len(json["text"]))
        texts = json["text"][1:] if len(sizes) == 1 else json["text"]
        return types.SimpleNamespace(status_code=200, headers={}, raise_for_status=lambda: None, content=stage25_enrich.json.dumps(
            {"translations": [{"text": f"EN {text}"} for text in texts]}).encode())

    monkeypatch.setattr(stage25_enrich, "post", post)
    result = run_stage25_enrich(_job(tmp_path / "s", ["一", "二", "三"], translatorEngine="deepl"))
    assert _english(result) == ["EN 一", "EN 二", "EN 三"] and sizes == [3, 1, 1, 1]


def test_the_log_shows_the_place_of_the_slip_without_secrets(monkeypatch: pytest.MonkeyPatch, worker_log: Any) -> None:
    monkeypatch.setenv("MLS_PRIMARY_API_KEY", "sensitive-value")
    lines = [f'{{"id":"{i}","en":"Line {i} is fine"}}' for i in range(1, 40)]
    lines[29] = '{"id":"30","en":"sensitive-value "quoted" word"}'
    text = reply_text("\n".join(lines))
    _rows, [fault, *_] = parse_enrichment(text, {str(i) for i in range(1, 40)})
    assert text[fault.position:].startswith('quoted" word') and "delimiter" in fault.error
    mlx_lm_session.log_invalid_answer(text, text, "stop", error=fault.error, position=fault.position)
    # A cut through the middle of a secret must not let half of it pass.
    middle = text.index("sensitive-value") + 6
    mlx_lm_session.log_invalid_answer(text, text, "stop", error="x", position=middle)
    first, second = worker_log()
    assert first["position"] == fault.position > 300 and first["error"] == fault.error
    assert '"quoted" word' in first["around"] and len(first["around"]) <= 160 and "Line 1 " not in first["around"]
    assert not re.search("sensit|e-value", json.dumps([first, second])) and "[redacted]" in second["around"]
    assert text_around("abc", 99) == "abc"


@pytest.mark.skipif(romanization_backend() != "cutlet", reason="needs the romanize extra")
def test_deterministic_local_reads_names_as_the_show_glossary_says(tmp_path: Path) -> None:
    glossary = [
        {"term": "Hikaru Amano", "reading": "天野 光", "category": "Name"},
        {"term": "Yukari", "reading": "優花里", "category": "Name"},
        {"term": "Rooftop Observatory", "reading": "屋上観測所", "category": "Place"},
        {"term": "零", "reading": "ゼロ", "category": "Organization"},
    ]
    result = run_stage25_enrich(_job(
        tmp_path / "s", ["光が来た", "優花里さん、零へ", "光通信だ", "屋上観測所の天野先生"],
        romanizerEngine="deterministic", translatorEngine="disabled", glossary=glossary,
    ))
    assert [segment["romanized"] for segment in result["segments"]] == [
        "Hikaru ga kita", "Yukarisan, Zero e", "Hikari tsuushin da", "Okujou kansokusho no Amano sensei",
    ]
    assert result["romanizerProvider"] == "deterministic" and result["usage"]["requestCount"] == 0

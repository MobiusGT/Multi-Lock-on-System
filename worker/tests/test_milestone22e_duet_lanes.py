"""Milestone 22e (S-197): two singers at once in a whole song, and the types of the options that came with 22d."""

from __future__ import annotations

import json
from pathlib import Path
import wave

import numpy as np
import pytest

from multi_lock_on_system_worker import karaoke
from multi_lock_on_system_worker.karaoke import (
    MMS_BLANK_TOKEN_ID,
    MMS_KARAOKE_JA_REPO,
    MMS_VOCAB,
    KaraokeError,
    run_align_karaoke_syllables,
)
from multi_lock_on_system_worker.protocol import ProtocolError, parse_request_line

RATE = 16_000

# Frames of 20 ms in which each letter is sung. "ka" and "so" are one voice, "mi" and "ne" the other one, at the same time.
DUET = [(50, 60, "k"), (60, 90, "a"), (70, 80, "m"), (80, 110, "i"), (150, 160, "s"), (160, 200, "o"), (170, 180, "n"), (180, 220, "e")]
ROWS = [
    {"id": "a1", "text": "ka", "syllables": ["ka"], "lane": "Vocalist A"},
    {"id": "b1", "text": "mi", "syllables": ["mi"], "lane": "Vocalist B"},
    {"id": "a2", "text": "so", "syllables": ["so"], "lane": " Vocalist A "},
    {"id": "b2", "text": "ne", "syllables": ["ne"], "lane": "Vocalist B"},
]


def _wav(path: Path, seconds: float = 6.0) -> Path:
    t = np.arange(int(seconds * RATE)) / RATE
    with wave.open(str(path), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes((np.sin(2 * np.pi * 220 * t) * 9_000).astype("<i2").tobytes())
    return path


def _run(tmp_path: Path, rows: list[dict], schedule=DUET, **options):
    """The lines, how often the aligner was loaded, and how many frames each of its passes had."""
    loads: list[str] = []
    passes: list[int] = []

    def encoder(batch):
        frames = karaoke.feat_extract_output_length(np.asarray(batch).shape[1])
        passes.append(frames)
        logits = np.full((frames, 32), -6.0, dtype=np.float32)
        if len(passes) - 1 not in options_global:
            return logits[None] * 0  # A local pass that knows nothing, so the global result stays.
        logits[:, MMS_BLANK_TOKEN_ID] = 2.0
        for first, last, letter in schedule:
            logits[first:last, MMS_VOCAB[letter]] = 5.0
        return logits[None]

    def loader(family: str, _spec: str):
        loads.append(family)
        return encoder, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID

    options_global = options.pop("global_passes", {0})
    path = tmp_path / "song.wav"
    if not path.exists():
        _wav(path)
    result = run_align_karaoke_syllables(
        {"audioPath": str(path), "model": MMS_KARAOKE_JA_REPO, "wholeSong": True, "lines": rows, **options},
        aligner_loader=loader, reclaim_fn=lambda: None,
    )
    return result["lines"], loads, passes


# MARK: - Lanes


def test_two_singers_overlap_with_one_load_and_one_pass_over_the_song(tmp_path: Path) -> None:
    lines, loads, passes = _run(tmp_path, ROWS)
    assert [line["id"] for line in lines] == ["a1", "b1", "a2", "b2"]
    assert not any(line.get("error") for line in lines)
    assert loads == ["mms"]
    # One pass for the song, then one short one for each line.
    assert len(passes) == 5 and max(passes[1:]) < passes[0]

    at = {line["id"]: (line["startMs"], line["endMs"]) for line in lines}
    for one, other in (("a1", "b1"), ("a2", "b2")):
        assert max(at[one][0], at[other][0]) < min(at[one][1], at[other][1]), "The two singers overlap"
    for name, (first, last) in {"a1": (50, 90), "b1": (70, 110), "a2": (150, 200), "b2": (170, 220)}.items():
        assert abs(at[name][0] - first * 20) <= 60 and abs(at[name][1] - last * 20) <= 60, name


def test_lines_of_one_lane_stay_in_order(tmp_path: Path) -> None:
    lines, _, _ = _run(tmp_path, ROWS, detectHeldNotes=True)
    for lane in ("a", "b"):
        own = [line for line in lines if line["id"].startswith(lane)]
        assert own[0]["endMs"] <= own[1]["startMs"]
        for line in own:
            edges = [edge for span in line["syllables"] for edge in (span["startSeconds"], span["endSeconds"])]
            assert edges == sorted(edges)
            assert line["startMs"] <= edges[0] * 1_000 + 10 and edges[-1] * 1_000 <= line["endMs"] + 10


def test_each_lane_is_what_it_would_be_alone(tmp_path: Path) -> None:
    together, _, _ = _run(tmp_path, ROWS)
    for lane in ("a", "b"):
        alone, _, _ = _run(tmp_path, [row for row in ROWS if row["id"].startswith(lane)])
        assert [line for line in together if line["id"].startswith(lane)] == alone


def test_lines_without_a_lane_are_a_lane_of_their_own(tmp_path: Path) -> None:
    rows = [{k: v for k, v in row.items() if k != "lane" or v == "Vocalist B"} for row in ROWS]
    assert _run(tmp_path, rows)[0] == _run(tmp_path, ROWS)[0]


@pytest.mark.parametrize("lane", ["", "  ", None, "Vocalist A"])
def test_one_lane_is_aligned_as_before(tmp_path: Path, lane: str | None, monkeypatch: pytest.MonkeyPatch) -> None:
    plain = [{k: v for k, v in row.items() if k != "lane"} for row in ROWS]
    before, _, passes = _run(tmp_path, plain)
    seen: list[list[str]] = []
    original = karaoke._align_song_lane_mms

    def spy(payload, rows, *rest):
        seen.append([row["id"] for row in rows])
        return original(payload, rows, *rest)

    monkeypatch.setattr(karaoke, "_align_song_lane_mms", spy)
    after, _, again = _run(tmp_path, [dict(row, lane=lane) for row in plain])
    assert json.dumps(after) == json.dumps(before) and again == passes
    assert seen == [["a1", "b1", "a2", "b2"]]


def test_a_lane_without_words_takes_no_other_singer_with_it(tmp_path: Path) -> None:
    rows = [ROWS[0], {"id": "x", "text": "♪", "syllables": ["♪"], "lane": "Harmony"}, ROWS[2]]
    lines, _, _ = _run(tmp_path, rows)
    assert [line["id"] for line in lines] == ["a1", "x", "a2"]
    assert "no alignable" in lines[1]["error"] and lines[1]["syllables"] == []
    assert not lines[0].get("error") and not lines[2].get("error")
    with pytest.raises(KaraokeError, match="no alignable"):
        _run(tmp_path, [dict(row, text="♪", syllables=["♪"]) for row in ROWS])


# MARK: - What a request may hold


def _request(line: dict | None = None, **options) -> str:
    return json.dumps({
        "protocolVersion": 1, "command": "align_karaoke_syllables", "requestID": "22e",
        "alignKaraokeSyllables": {
            "audioPath": "/tmp/song.wav", "wholeSong": True, "lines": [{"id": "0", "text": "ka", **(line or {})}], **options,
        },
    })


@pytest.mark.parametrize("options", [
    {"detectHeldNotes": "yes"}, {"detectHeldNotes": 1}, {"retryWeakLinesOnVocals": "true"}, {"retryWeakLinesOnVocals": 0},
    {"retryVocalIsolationModel": 3}, {"retryVocalIsolationModel": ""}, {"retryVocalIsolationModel": "  "},
    {"line": {"lane": 1}}, {"line": {"lane": ["Vocalist A"]}}, {"line": {"lane": False}},
])
def test_wrong_types_are_rejected(options: dict) -> None:
    with pytest.raises(ProtocolError) as caught:
        parse_request_line(_request(**options))
    assert caught.value.code == "invalid_karaoke_syllables"


@pytest.mark.parametrize("options", [
    {}, {"detectHeldNotes": True, "retryWeakLinesOnVocals": False, "retryVocalIsolationModel": "org/model"},
    {"detectHeldNotes": None, "retryWeakLinesOnVocals": None, "retryVocalIsolationModel": None, "line": {"lane": None}},
    {"line": {"lane": "Vocalist A"}}, {"line": {"lane": ""}},
])
def test_right_types_and_missing_ones_are_accepted(options: dict) -> None:
    parse_request_line(_request(**options))

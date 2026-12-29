from __future__ import annotations

from typing import Any

import pytest

from multi_lock_on_system_worker.karaoke import KaraokeError, run_align_karaoke

# Kana-only lyrics (no は/へ/を particles) give the same Romaji letter keys on every hepburn tier,
# so these alignment tests stay deterministic with or without the optional romanize extra.
VERSE_A = ["あさやけの そらに", "ひかりが ふりそそぐ", "まだ みぬ せかいの ゆめ", "ぼくらも あるきだす"]
CHORUS = ["とどけ この こえよ", "きみの もとまで", "なみだも わらって", "いま つばさ ひろげて"]
VERSE_B = ["かぜが ささやく よる", "ほしくず あつめて", "ねむれない まちで", "きみと すごした ひび"]
BRIDGE = ["さよなら きのうの ぼく", "もう にどと もどらない"]

# Full lyrics with blank-line stanza breaks: A, chorus 1, B, chorus 2, bridge (18 sung lines).
# Source indices count the blank entries, so chorus 1 is 5–8 and chorus 2 is 15–18.
VERSE_A_IDX = [0, 1, 2, 3]
CHORUS_1_IDX = [5, 6, 7, 8]
CHORUS_2_IDX = [15, 16, 17, 18]


def _full_lyrics() -> list[dict[str, Any]]:
    lyrics: list[dict[str, Any]] = []
    for stanza in (VERSE_A, CHORUS, VERSE_B, CHORUS, BRIDGE):
        if lyrics:
            lyrics.append({"text": ""})
        lyrics.extend({"text": text} for text in stanza)
    return lyrics


def _sung(lines: list[str], start_ms: int, *, step_ms: int = 4_500, length_ms: int = 4_000) -> list[dict[str, Any]]:
    return [
        {"startMs": start_ms + k * step_ms, "endMs": start_ms + k * step_ms + length_ms, "text": text}
        for k, text in enumerate(lines)
    ]


def _cs(ms: int) -> int:
    return (ms + 5) // 10


def _assert_exact_k_sums(result: dict[str, Any]) -> None:
    """Every line's \\k / \\kf centiseconds sum to its rounded ASS event span, and sung morae never get 0."""
    for line in result["lines"]:
        durations = [s["durationCs"] for s in line["syllables"]]
        assert sum(durations) == _cs(line["endMs"]) - _cs(line["startMs"]), line["text"]
        assert all(d >= 0 for d in durations)
        assert all(s["durationCs"] >= 1 for s in line["syllables"] if s["moraCount"])


# MARK: - TV vs. Full size detection


@pytest.mark.parametrize(
    ("span_ms", "cut", "confidence"),
    [
        (89_000, "tvSize", 0.9),
        (105_000, "tvSize", 0.75),
        (120_000, "tvSize", 0.55),
        (140_000, "fullSize", 0.55),
        (165_000, "fullSize", 0.75),
        (240_000, "fullSize", 0.9),
    ],
)
def test_song_span_classifies_tv_and_full_cuts(span_ms: int, cut: str, confidence: float) -> None:
    result = run_align_karaoke(
        {"lyrics": [{"text": t} for t in VERSE_A + CHORUS], "songStartMs": 1_000, "songEndMs": 1_000 + span_ms}
    )
    assert result["detectedCutMode"] == cut
    assert result["resolvedCutMode"] == cut
    assert result["detectionConfidence"] == confidence
    assert result["songStartMs"] == 1_000 and result["songEndMs"] == 1_000 + span_ms


def test_full_lyrics_over_a_tv_span_are_flagged_full_coverage() -> None:
    result = run_align_karaoke({"lyrics": _full_lyrics(), "songStartMs": 0, "songEndMs": 60_000})
    assert result["detectedCutMode"] == "tvSize"
    assert result["lyricsCoverage"] == "fullSize"
    assert result["sourceLineCount"] == 18


def test_explicit_full_cut_keeps_every_line_even_on_a_tv_span() -> None:
    result = run_align_karaoke(
        {"lyrics": _full_lyrics(), "songStartMs": 0, "songEndMs": 60_000, "cutMode": "fullSize"}
    )
    assert result["requestedCutMode"] == "fullSize"
    assert result["detectedCutMode"] == "tvSize"
    assert result["resolvedCutMode"] == "fullSize"
    assert len(result["selectedLineIndices"]) == 18
    _assert_exact_k_sums(result)


def test_rejects_unknown_cut_mode_missing_lyrics_and_untimed_input() -> None:
    with pytest.raises(KaraokeError, match="cut mode"):
        run_align_karaoke({"lyrics": [{"text": VERSE_A[0]}], "cutMode": "radioEdit"})
    with pytest.raises(KaraokeError, match="lyrics"):
        run_align_karaoke({"lyrics": [{"text": "   "}]})
    with pytest.raises(KaraokeError, match="song range"):
        run_align_karaoke({"lyrics": [{"text": t} for t in VERSE_A]})


# MARK: - TV-cut extraction from Full lyrics with ASR anchors


def test_tv_cut_anchors_the_sung_chorus_onto_chorus_one_not_its_later_repeat() -> None:
    asr = _sung(VERSE_A, 4_000) + _sung(CHORUS, 22_000)
    result = run_align_karaoke({"lyrics": _full_lyrics(), "songStartMs": 0, "songEndMs": 60_000, "asrSegments": asr})

    assert result["resolvedCutMode"] == "tvSize"
    assert result["selectedLineIndices"] == VERSE_A_IDX + CHORUS_1_IDX
    assert result["asrAnchoredLineCount"] == 8
    assert not result["warnings"]
    by_source = {line["sourceIndex"]: line for line in result["lines"]}
    assert [by_source[i]["startMs"] for i in CHORUS_1_IDX] == [22_000, 26_500, 31_000, 35_500]
    assert all(by_source[i]["timingSource"] == "asrSegment" for i in VERSE_A_IDX + CHORUS_1_IDX)
    assert [line["text"] for line in result["lines"]] == VERSE_A + CHORUS
    _assert_exact_k_sums(result)


def test_monotonic_alignment_maps_a_repeated_sung_chorus_onto_the_later_lyric_chorus() -> None:
    # The audio sings A, the chorus, then the chorus again (verse B skipped). Each lyric line anchors
    # once and anchors only move forward, so the second sung chorus lands on chorus 2, never back on chorus 1.
    asr = _sung(VERSE_A, 2_000) + _sung(CHORUS, 20_000) + _sung(CHORUS, 40_000)
    result = run_align_karaoke({"lyrics": _full_lyrics(), "songStartMs": 0, "songEndMs": 62_000, "asrSegments": asr})

    assert result["selectedLineIndices"] == VERSE_A_IDX + CHORUS_1_IDX + CHORUS_2_IDX
    assert result["asrAnchoredLineCount"] == 12
    by_source = {line["sourceIndex"]: line for line in result["lines"]}
    assert [by_source[i]["startMs"] for i in CHORUS_1_IDX] == [20_000, 24_500, 29_000, 33_500]
    assert [by_source[i]["startMs"] for i in CHORUS_2_IDX] == [40_000, 44_500, 49_000, 53_500]
    starts = [line["startMs"] for line in result["lines"]]
    assert starts == sorted(starts) and len(set(starts)) == len(starts)
    _assert_exact_k_sums(result)


def test_word_level_asr_drives_syllable_timing_inside_a_line() -> None:
    line = "とどけ この こえよ"
    words = [
        {"word": "とどけ", "startMs": 10_000, "endMs": 12_400},
        {"word": "この", "startMs": 12_400, "endMs": 13_000},
        {"word": "こえよ", "startMs": 13_000, "endMs": 14_000},
    ]
    result = run_align_karaoke(
        {
            "lyrics": [{"text": line}],
            "songStartMs": 9_000,
            "songEndMs": 15_000,
            "asrSegments": [{"startMs": 10_000, "endMs": 14_000, "text": line, "words": words}],
        }
    )
    timed = result["lines"][0]
    assert timed["timingSource"] == "asrWords"
    assert (timed["startMs"], timed["endMs"]) == (10_000, 14_000)
    durations = [s["durationCs"] for s in timed["syllables"] if s["moraCount"]]
    # とどけ is sung over 2.4 s, こ・の over 0.6 s: word timing, not even mora weights, sets each \k.
    assert sum(durations[:3]) == 240
    assert sum(durations[3:5]) == 60
    _assert_exact_k_sums(result)


# MARK: - No-ASR fallback and stanza parsing


def test_no_asr_tv_cut_stops_after_the_first_recurring_chorus() -> None:
    result = run_align_karaoke({"lyrics": _full_lyrics(), "songStartMs": 0, "songEndMs": 60_000})

    assert result["asrAnchoredLineCount"] == 0
    assert result["selectedLineIndices"] == VERSE_A_IDX + CHORUS_1_IDX
    assert any("No ASR anchors matched" in w for w in result["warnings"])
    assert all(line["timingSource"] == "estimated" for line in result["lines"])
    starts = [line["startMs"] for line in result["lines"]]
    assert starts == sorted(starts)
    assert 0 <= starts[0] and result["lines"][-1]["endMs"] <= 60_000
    _assert_exact_k_sums(result)


def test_blank_lines_split_stanzas_and_explicit_stanzas_win() -> None:
    result = run_align_karaoke(
        {
            "lyrics": [
                {"text": ""},  # leading blank does not open a new stanza
                {"text": VERSE_A[0]},
                {"text": VERSE_A[1]},
                {"text": ""},
                {"text": ""},  # consecutive blanks count once
                {"text": CHORUS[0]},
                {"text": "\n"},
                {"text": VERSE_B[0]},
                {"text": VERSE_B[1], "stanza": 7},
            ],
            "songStartMs": 0,
            "songEndMs": 30_000,
            "cutMode": "fullSize",
        }
    )
    assert [(line["sourceIndex"], line["stanza"]) for line in result["lines"]] == [
        (1, 0), (2, 0), (5, 1), (7, 2), (8, 7),
    ]
    assert result["selectedLineIndices"] == [1, 2, 5, 7, 8]


# MARK: - Centisecond \k / \kf sums


def test_provided_line_timings_produce_exact_centisecond_k_sums() -> None:
    result = run_align_karaoke(
        {
            "lyrics": [
                {"text": "ちょっと まって", "startMs": 1_234, "endMs": 4_567},
                {"text": "らーめん たべたい", "startMs": 4_995, "endMs": 7_005},
                {"text": "がっこう", "startMs": 9_001, "endMs": 9_219},
            ],
            "songStartMs": 0,
            "songEndMs": 10_000,
            "cutMode": "fullSize",  # keep every user-timed line; this test is about \k sums, not selection
        }
    )
    lines = result["lines"]
    assert [line["timingSource"] for line in lines] == ["provided"] * 3
    assert [sum(s["durationCs"] for s in line["syllables"]) for line in lines] == [334, 201, 22]
    # っ-geminates weigh two morae, so "っと" gets about twice the time of "ちょ".
    first = {s["text"]: s["durationCs"] for s in lines[0]["syllables"]}
    assert first["っと"] > first["ちょ"]
    _assert_exact_k_sums(result)


def test_provided_cue_bounds_are_never_shifted_even_when_adjacent_cues_overlap() -> None:
    result = run_align_karaoke(
        {
            "lyrics": [
                {"text": "そら に ひびく", "startMs": 10_000, "endMs": 13_200},
                {"text": "きみ の こえ", "startMs": 13_100, "endMs": 16_000},
            ],
            "songStartMs": 10_000,
            "songEndMs": 16_000,
            "cutMode": "fullSize",
        }
    )
    lines = result["lines"]
    assert [(line["startMs"], line["endMs"]) for line in lines] == [(10_000, 13_200), (13_100, 16_000)]
    assert [line["timingSource"] for line in lines] == ["provided", "provided"]
    _assert_exact_k_sums(result)


def test_latin_lyrics_keep_joiners_and_punctuation_in_timed_lines() -> None:
    lyrics = ["cho-dai", "OH MY GOD!!"]
    result = run_align_karaoke({"lyrics": [{"text": t} for t in lyrics], "songStartMs": 0, "songEndMs": 6_000, "cutMode": "fullSize"})
    assert [line["romaji"] for line in result["lines"]] == lyrics
    _assert_exact_k_sums(result)

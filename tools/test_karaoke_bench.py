"""Synthetic references only. No media, worker, or model needed."""
import pytest

from karaoke_bench import aggregate, judge, parse_k, passes, reference, summarize, words


def test_tags_pauses_and_word_boundaries():
    units = parse_k(r"{\an8\k5}{\K12}ra{\kf8}mi {\ko3}{\i1}{\k4} {\k9}su", 1000)
    assert [(u["start"], u["end"]) for u in units] == [(1050, 1170), (1170, 1250), (1320, 1410)]
    assert [len(w) for w in words(dict(units=units))] == [2, 1]


def test_effect_filter_distinct_singers_and_overlaps():
    def event(kind="Comment", effect="karaoke", actor="a", syllable="ta"):
        return f"{kind}: 0,0:00:01.00,0:00:02.00,S,{actor},0,0,0,{effect},{{\\k30}}{syllable}"

    ass = "\n".join([event(), event("Dialogue"), event(actor="b"), event(syllable="ma"),
                     event("Dialogue", "", "c"), event(effect="template syl", actor="d"),
                     event(effect="fx", actor="e"), event(effect="code once", actor="f")])
    assert len(reference(ass, dict(styles=["S"]))) == 4
    lines = reference(ass, dict(styles=["S"], comments=True))
    assert len(lines) == 3
    assert passes(lines) == [[0], [1], [2]]


def test_offset_and_word_starts():
    units = parse_k(r"{\k7}to{\k15}mi {\k70}se", 0)
    for i, u in enumerate(units):
        u.update(en=i == 2)
    row = [dict(start=s, end=e, confidence=.7) for s, e in [(30, 90), (150, 230), (350, 720)]]
    result = summarize([dict(units=units)], [row], "A", 30)
    scores = result["scores"]
    assert scores["syllable"]["median"] == 50
    assert scores["signedRaw"]["signed"] == 80
    assert scores["syllable"]["p90"] == 90
    assert scores["word"]["within50"] == .5
    assert scores["en"]["within100"] == 1
    assert scores["lastHeld"]["signed"] == -230
    assert result["stats"]["short"] == 1
    only = summarize([dict(units=units)], [row[::2]], "C", 30)
    assert only["scores"]["syllable"] is None
    assert only["scores"]["word"] == scores["word"]


def test_rule_boundaries_and_equal_song_weight():
    spans = [dict(start=0, end=i, confidence=.25) for i in range(5)]
    assert not judge(spans, [100])["reject"]
    assert judge(spans[:-1], [100])["wrong"]
    assert judge(spans, [101])["bad"]
    spans[-1]["confidence"] = .24
    assert judge(spans, [101])["right"]

    def song(count, error):
        return dict(scores={"word": {"n": count, "median": error}}, seconds=1,
                    counts={"bad": 1}, lines=[{}] * count, stats={})

    total = aggregate([song(1, 0), song(10, 100)])
    assert total["scores"]["word"]["median"] == 50
    assert total["rates"]["bad"] == pytest.approx(.55)

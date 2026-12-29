"""Synthetic references only. No media, worker, or model needed."""
from concurrent.futures import Future
from contextlib import nullcontext
import sys
from types import SimpleNamespace

import pytest

import karaoke_bench as bench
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


def test_mounts_only_for_extract(tmp_path, monkeypatch):
    monkeypatch.setattr(bench, "ROOT", tmp_path)
    monkeypatch.setattr(bench.os.path, "ismount", lambda path: False)
    for name in ("MLOS_MODELS_DIR", "HF_HUB_OFFLINE"):
        monkeypatch.setenv(name, "")
    bench.save(tmp_path / "songs.json", [{}] * 10)
    calls = []
    monkeypatch.setattr(bench, "dispatch", lambda stage, *_: calls.append(stage))
    for stage in ("kugiri", "score", "checks", "raw"):
        monkeypatch.setattr(sys, "argv", ["bench", "--stage", stage])
        bench.main()
    assert calls == ["kugiri", "score", "checks", "raw"]
    monkeypatch.setattr(sys, "argv", ["bench", "--stage", "extract"])
    with pytest.raises(SystemExit, match="Missing volume"):
        bench.main()


def test_kugiri_stage_keeps_prior_results(tmp_path, monkeypatch):
    monkeypatch.setattr(bench, "ROOT", tmp_path)
    monkeypatch.setattr(bench, "prepare", lambda n, spec: ([{"start": n}], []))
    old = tmp_path / "results.json"
    old.write_bytes(b"old report")
    def submit(fn, name, numbers, refs):
        assert fn == bench.kugiri_setup and numbers == [1, 2] and set(refs) == {1, 2}
        future = Future()
        future.set_result(dict(seconds=1))
        return future
    monkeypatch.setattr(bench, "ProcessPoolExecutor", lambda **kwargs: nullcontext(SimpleNamespace(submit=submit)))
    bench.kugiri_benchmark([1, 2], [1, 2], {1: {}, 2: {}})
    assert list(bench.read(tmp_path / "kugiri.json")) == [
        "rawA", "rawH", "rawG", "plusG", "minusG", "wrongG", "instrumentalG"]
    assert old.read_bytes() == b"old report"


def test_kugiri_inputs_are_cues_only_and_results_follow_ids(monkeypatch, tmp_path):
    lines = [dict(start=s, end=s + 500, units=[dict(text="ka", start=s + 10, end=s + 250)]) for s in (500, 1500)]
    requests = []
    def align(payload, **kwargs):
        requests.append(payload)
        return dict(lines=[dict(id=str(i), warnings=[], refinedByKugiri=True,
                                syllables=[dict(startSeconds=i + .9, endSeconds=i + 1., confidence=.8)])
                           for i in (1, 0)])
    worker = SimpleNamespace(karaoke=SimpleNamespace(run_align_karaoke_syllables=align),
                             kugiri_refiner=SimpleNamespace(REPO="synthetic"))
    monkeypatch.setitem(sys.modules, "multi_lock_on_system_worker", worker)
    for setup in ("G", "H"):
        shifted = bench.challenge(1, "plus", lines, {}, {})
        predictions = bench.cue_predictions(None, tmp_path / "raw.wav", shifted, setup)
        assert [row[0]["start"] for row in predictions] == [900, 1900]
        assert requests[-1]["lines"][0] == dict(id="0", startMs=800, endMs=1300, syllables=["ka"])
        assert requests[-1]["detectHeldNotes"] == (setup == "H")
        assert ("kugiriRefinerModel" in requests[-1]) == (setup == "G")
    assert lines[0]["start"] == 500


def test_control_counts_track_new_accepts_and_losses():
    yes = [dict(start=0, end=100, confidence=.25)]
    low = [dict(yes[0], confidence=.24)]
    collapsed = [dict(yes[0], end=0)]
    assert bench.acceptance_changes([yes, low, collapsed, yes], [yes, yes, yes, low]) == dict(
        total=4, stageAAccepted=2, accepted=3, rescued=2, lost=1)

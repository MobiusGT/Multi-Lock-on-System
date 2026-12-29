"""Milestone 22d (S-196): local refinement of whole songs, held last notes, and a 2nd try for weak lines on the voice alone."""

from __future__ import annotations

import math
from pathlib import Path
import tempfile
import wave

import numpy as np
import pytest

from multi_lock_on_system_worker import karaoke
from multi_lock_on_system_worker.karaoke import (
    MMS_BLANK_TOKEN_ID,
    MMS_KARAOKE_JA_REPO,
    MMS_VOCAB,
    detect_held_note_release,
    run_align_karaoke_syllables,
)
from multi_lock_on_system_worker.vocal_isolation import MEL_ROFORMER_KIM_VOCAL_2_REPO

RATE = 16_000
FRAME = 320


def _write(path: Path, sound: np.ndarray) -> Path:
    pcm = np.clip(np.round(sound * 32767.0), -32768, 32767).astype("<i2")
    with wave.open(str(path), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(pcm.tobytes())
    return path


def _voice(seconds: float, pitch: float = 220.0, vibrato: float = 0.0) -> np.ndarray:
    """A sung vowel: a few harmonics in the band of the voice."""
    t = np.arange(int(round(seconds * RATE))) / RATE
    phase = 2 * math.pi * pitch * t + vibrato * np.sin(2 * math.pi * 5.5 * t)
    return sum(0.12 / n * np.sin(n * phase) for n in range(1, 7))


def _logits(frames: int, schedule: list[tuple[int, int, str]], peak: float) -> np.ndarray:
    logits = np.full((frames, 32), -6.0, dtype=np.float32)
    logits[:, MMS_BLANK_TOKEN_ID] = 4.0
    for first, last, letter in schedule:
        logits[first:last, MMS_BLANK_TOKEN_ID] = -6.0
        logits[first:last, MMS_VOCAB[letter]] = peak
    return logits[None]


def _aligner(answer):
    return lambda _family, _spec: (answer, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID)


def _mean(line: dict) -> float:
    return float(np.mean([s["confidence"] for s in line["syllables"]]))


# MARK: - Whole songs: global, then local


SONG_ROWS = [
    {"id": "0", "text": "ka", "syllables": ["ka"]},
    {"id": "1", "text": "mi", "syllables": ["mi"]},
    {"id": "2", "text": "so", "syllables": ["so"]},
]


def _song(tmp_path: Path, local, *, song_seconds: float = 6.0, **options):
    """Lines at 1.00–1.40, 2.00–2.40 and 4.00–4.40 s in the global pass. `local(place, frames)` answers for each line."""
    path = tmp_path / "song.wav"
    if not path.exists():
        _write(path, _voice(song_seconds))
    calls: list[int] = []

    def encoder(batch):
        frames = karaoke.feat_extract_output_length(np.asarray(batch).shape[1])
        calls.append(frames)
        if len(calls) == 1:
            return _logits(frames, [
                (50, 60, "k"), (60, 70, "a"), (100, 110, "m"), (110, 120, "i"), (200, 210, "s"), (210, 220, "o"),
            ], 5.0)
        return local(len(calls) - 2, frames)

    result = run_align_karaoke_syllables(
        {"audioPath": str(path), "model": MMS_KARAOKE_JA_REPO, "wholeSong": True, "lines": SONG_ROWS, **options},
        aligner_loader=_aligner(encoder), reclaim_fn=lambda: None,
    )
    return result["lines"], calls


def _worse(_place: int, frames: int) -> np.ndarray:
    return np.zeros((1, frames, 32), dtype=np.float32)


LETTERS = ["ka", "mi", "so"]


def test_a_better_local_result_replaces_the_global_one(tmp_path: Path) -> None:
    known, _ = _song(tmp_path, _worse)

    def local(place: int, frames: int) -> np.ndarray:
        if place != 1:
            return _worse(place, frames)
        # The slice starts at 1.65 s, so this is 2.05–2.55 s.
        return _logits(frames, [(20, 30, "m"), (30, 45, "i")], 9.0)

    lines, calls = _song(tmp_path, local)
    assert len(calls) == 1 + 3
    assert calls[1:] == [karaoke.feat_extract_output_length(int(1.1 * RATE))] * 3, "Each line with 350 ms on both sides"
    assert lines[0] == known[0] and lines[2] == known[2]
    assert (lines[1]["startMs"], lines[1]["endMs"]) == (2_050, 2_550)
    assert _mean(lines[1]) > _mean(known[1])


def test_a_worse_equal_or_failed_local_result_keeps_the_global_one(tmp_path: Path) -> None:
    lines, _ = _song(tmp_path, _worse)
    assert [(line["startMs"], line["endMs"]) for line in lines] == [(1_000, 1_400), (2_000, 2_400), (4_000, 4_400)]
    # The same score in another place is not better.
    same, _ = _song(tmp_path, lambda n, frames: _logits(
        frames, [(20, 30, LETTERS[n][0]), (30, 40, LETTERS[n][1])], 5.0))
    assert same == lines

    def fails(_place: int, _frames: int) -> np.ndarray:
        raise RuntimeError("out of memory")

    assert _song(tmp_path, fails)[0] == lines


def test_refined_lines_never_leave_their_corridor(tmp_path: Path) -> None:
    # Every local pass is very sure of a place that reaches over both edges of its slice.
    lines, _ = _song(tmp_path, lambda n, frames: _logits(
        frames, [(0, frames // 2, LETTERS[n][0]), (frames // 2, frames, LETTERS[n][1])], 9.0),
        songStartMs=900, songEndMs=5_000)
    assert all(_mean(line) > 0.95 for line in lines)
    assert lines[0]["startMs"] >= 900 and lines[-1]["endMs"] <= 5_000
    for line, following in zip(lines, lines[1:]):
        assert line["endMs"] <= following["startMs"]
    for line in lines:
        assert line["startMs"] < line["endMs"]
        for span in line["syllables"]:
            assert line["startMs"] <= span["startSeconds"] * 1000 + 1e-6
            assert span["endSeconds"] * 1000 <= line["endMs"] + 1e-6


def test_a_local_pass_recovers_a_collapsed_syllable_unless_it_is_too_unsure(tmp_path: Path) -> None:
    path = _write(tmp_path / "edge.wav", _voice(3.0))
    # The song ends at 1.40 s for the global pass, which hears the last syllable after it.
    rows = [{"id": "0", "text": "kami", "syllables": ["ka", "mi"]}]

    def run(peak: float) -> dict:
        calls = []

        def encoder(batch):
            frames = karaoke.feat_extract_output_length(np.asarray(batch).shape[1])
            calls.append(frames)
            if len(calls) == 1:
                return _logits(frames, [(50, 58, "k"), (58, 68, "a"), (72, 76, "m"), (76, 80, "i")], 9.0)
            # From 0.65 s.
            return _logits(frames, [(18, 22, "k"), (22, 26, "a"), (26, 30, "m"), (30, 34, "i")], peak)

        return run_align_karaoke_syllables(
            {"audioPath": str(path), "wholeSong": True, "songEndMs": 1_400, "lines": rows},
            aligner_loader=_aligner(encoder), reclaim_fn=lambda: None,
        )["lines"][0]

    sure, unsure = run(6.0), run(-6.0)
    assert not karaoke._collapsed_syllables(sure["syllables"]) and sure["endMs"] <= 1_400
    assert karaoke._collapsed_syllables(unsure["syllables"]) == {1}


def test_a_line_over_most_of_a_long_song_is_not_run_in_one_piece(tmp_path: Path) -> None:
    path = _write(tmp_path / "long.wav", np.tile(_voice(1.0), 100))
    lengths = []

    def encoder(batch):
        lengths.append(np.asarray(batch).shape[1])
        frames = karaoke.feat_extract_output_length(lengths[-1])
        schedule = [(10, 20, "k"), (20, 30, "a")] if len(lengths) == 1 else [(frames - 30, frames - 20, "m"), (frames - 20, frames - 10, "i")]
        return _logits(frames, schedule, 9.0)

    line = run_align_karaoke_syllables(
        {"audioPath": str(path), "wholeSong": True, "lines": [{"id": "0", "text": "kami", "syllables": ["ka", "mi"]}]},
        aligner_loader=_aligner(encoder), reclaim_fn=lambda: None,
    )["lines"][0]
    assert line["endMs"] - line["startMs"] > 90_000
    assert len(lengths) == 2 and max(lengths) <= 90 * RATE


# MARK: - Held last notes


def _release(sound: np.ndarray, end: float = 0.6, limit: float = 10.0, offset: float = 5.0) -> float:
    return detect_held_note_release(sound.astype(np.float32), offset, offset + 0.4, offset + end, offset + limit) - offset


def _silence(seconds: float) -> np.ndarray:
    return np.zeros(int(round(seconds * RATE)))


@pytest.mark.parametrize("vibrato", [0.0, 0.4])
@pytest.mark.parametrize("pitch", [140.0, 220.0, 440.0, 700.0])
def test_a_held_note_ends_where_the_voice_stops(pitch: float, vibrato: float) -> None:
    sound = np.concatenate([_silence(0.4), _voice(0.9, pitch, vibrato), _silence(1.0)])
    assert _release(sound) == pytest.approx(1.3, abs=0.021)


def test_a_fading_note_ends_14_db_below_its_peak() -> None:
    t = np.arange(int(2.0 * RATE)) / RATE
    # 20 dB for each second after 0.6 s, so 14 dB are gone at 1.3 s.
    sound = _voice(2.0) * 10 ** (-np.maximum(0, t - 0.6))
    assert _release(sound) == pytest.approx(1.3, abs=0.045)


def test_noise_under_the_voice_is_no_new_sound() -> None:
    noise = np.random.default_rng(22).standard_normal(int(2.3 * RATE)) * 0.01
    sound = np.concatenate([_silence(0.4), _voice(0.9), _silence(1.0)]) + noise
    assert _release(sound) == pytest.approx(1.3, abs=0.021)


def test_the_next_attack_ends_the_note() -> None:
    sound = _voice(2.0)
    hit = np.random.default_rng(1).standard_normal(int(0.05 * RATE)) * np.linspace(0.6, 0, int(0.05 * RATE))
    at = int(1.0 * RATE)
    sound[at : at + len(hit)] += hit
    assert _release(sound) == pytest.approx(1.0, abs=0.021)
    assert _release(_voice(2.0)) == pytest.approx(1.8, abs=1e-6), "Without the hit it goes on"


def test_limits_of_a_held_note() -> None:
    long_note = _voice(4.0)
    assert _release(long_note) == pytest.approx(0.6 + 1.2)
    assert _release(long_note, limit=0.95) == pytest.approx(0.95)
    assert _release(long_note, limit=0.65) == pytest.approx(0.6), "Less than 60 ms of room"
    assert _release(long_note, limit=0.3) == pytest.approx(0.6), "Never before the aligned end"
    assert _release(_voice(0.8)) == pytest.approx(0.8, abs=0.021), "The sound may end before the limit"
    assert _release(long_note * 0.001) == pytest.approx(0.6), "Too quiet to be a voice"
    assert _release(np.concatenate([_voice(0.6), _silence(1)])) == pytest.approx(0.6)


def _held_line(tmp_path: Path, **options) -> dict:
    # The voice goes on until 1.50 s. The aligner hears its last letter until 1.05 s.
    path = tmp_path / "held.wav"
    if not path.exists():
        _write(path, np.concatenate([_silence(0.6), _voice(0.9), _silence(1.5)]))
    syllables = options.pop("syllables", ["ka", "mi"])
    answer = lambda batch: _logits(  # noqa: E731
        karaoke.feat_extract_output_length(np.asarray(batch).shape[1]),
        [(22, 26, "k"), (26, 32, "a"), (32, 36, "m"), (36, 45, "i")], 9.0)
    row = {"startMs": 500, "endMs": 2_000, "text": "kami", "syllables": syllables, **options.pop("row", {})}
    return run_align_karaoke_syllables(
        {"audioPath": str(path), "model": MMS_KARAOKE_JA_REPO, **row, **options},
        aligner_loader=_aligner(answer), reclaim_fn=lambda: None,
    )


def test_held_notes_are_only_looked_for_when_asked(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    held = _held_line(tmp_path, detectHeldNotes=True)
    monkeypatch.setattr(karaoke, "detect_held_note_release", lambda *_: pytest.fail("Off by default"))
    known = _held_line(tmp_path)
    assert known == _held_line(tmp_path, detectHeldNotes=False)
    assert "startMs" not in known and set(known) == {"model", "syllables", "warnings", "selectedSource", "rawConfidence"}
    assert held["syllables"][0] == known["syllables"][0]
    assert known["syllables"][1]["endSeconds"] == pytest.approx(1.05)
    assert held["syllables"][1] == dict(known["syllables"][1], endSeconds=held["syllables"][1]["endSeconds"])
    assert held["syllables"][1]["endSeconds"] == pytest.approx(1.5, abs=0.021)
    assert held["rawConfidence"] == known["rawConfidence"]


def test_a_held_note_stays_in_its_cue_and_signs_stay_behind_it(tmp_path: Path) -> None:
    short = _held_line(tmp_path, detectHeldNotes=True, row={"endMs": 1_300})
    assert short["syllables"][-1]["endSeconds"] == 1.3
    signs = _held_line(tmp_path, detectHeldNotes=True, syllables=["ka", "mi", "♪"])["syllables"]
    assert signs[2]["startSeconds"] == signs[2]["endSeconds"] == signs[1]["endSeconds"] > 1.4


def test_a_syllable_outside_its_cue_is_not_covered_by_a_held_note(tmp_path: Path) -> None:
    spans = [
        {"text": "ka", "startSeconds": 0.6, "endSeconds": 0.8, "confidence": 0.9},
        {"text": "mi", "startSeconds": 1.0, "endSeconds": 1.0, "confidence": 0.9, "boundaryClamped": "afterEnd"},
    ]
    assert karaoke._hold_last_syllable(spans, _voice(3.0), 0.0, 1.0) is spans


def test_a_held_note_of_a_song_ends_before_the_next_line(tmp_path: Path) -> None:
    known, _ = _song(tmp_path, _worse)
    held, _ = _song(tmp_path, _worse, detectHeldNotes=True)
    assert [line["startMs"] for line in held] == [line["startMs"] for line in known]
    # The voice never stops: up to the next line, and at most 1.2 s.
    assert [line["endMs"] for line in held] == [2_000, 3_600, 5_600]
    for line in held:
        assert line["syllables"][-1]["endSeconds"] * 1000 == pytest.approx(line["endMs"])


# MARK: - Weak lines on isolated vocals


def _tone(pitch: float, seconds: float = 1.0) -> np.ndarray:
    return 0.3 * np.sin(2 * math.pi * pitch * np.arange(int(seconds * RATE)) / RATE)


class _Bench:
    """Lines of one second with a tone of their own at 1, 3 and 5 s. The aligner knows a line by its tone, and the voice alone
    from the high tone that this separator adds."""

    def __init__(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch, raw: dict, dry: dict, starts=(1_000, 3_000, 5_000)) -> None:
        models = tmp_path / "models"
        folder = models / MEL_ROFORMER_KIM_VOCAL_2_REPO.replace("/", "--")
        folder.mkdir(parents=True)
        (folder / "config.json").write_text("{}")
        monkeypatch.setenv("MLOS_MODELS_DIR", str(models))
        scratch = tmp_path / "scratch"
        scratch.mkdir()
        monkeypatch.setattr(tempfile, "tempdir", str(scratch))
        self.scratch, self.raw, self.dry = scratch, raw, dry
        self.events: list[str] = []
        self.heard: list[float] = []
        self.lines = [
            {"id": str(n), "startMs": start, "endMs": start + 1_000, "text": "kami", "syllables": ["ka", "mi"]}
            for n, start in enumerate(starts)
        ]
        sound = np.zeros(RATE * (starts[-1] // 1000 + 3))
        for n, start in enumerate(starts):
            at = start * RATE // 1000
            sound[at : at + RATE] = _tone(500.0 * (n + 1))
        self.path = _write(scratch / "song.wav", sound)

    def separator(self, kind: str, _folder: Path):
        self.events.append(f"separator {kind}")

        def isolate(batch):
            sound = np.asarray(batch)
            self.heard.append(sound.shape[-1] / 44_100)
            t = np.arange(sound.shape[-1]) / 44_100
            return (sound + 0.05 * np.sin(2 * math.pi * 6_000 * t)).astype(np.float32)

        return isolate

    def aligner(self, _family: str, _spec: str):
        self.events.append("aligner")

        def encoder(batch):
            sound = np.asarray(batch)[0]
            power = np.abs(np.fft.rfft(sound))
            hertz = np.fft.rfftfreq(len(sound), 1 / RATE)
            low, high = hertz < 2_000, (hertz > 5_900) & (hertz < 6_100)
            line = int(round(hertz[low][np.argmax(power[low])] / 500)) - 1
            is_dry = np.max(power[high]) > 0.05 * np.max(power[low])
            self.events.append(f"{'dry' if is_dry else 'raw'} {line}")
            answer = (self.dry if is_dry else self.raw)[line]
            if isinstance(answer, Exception):
                raise answer
            peak, moved = answer
            frames = karaoke.feat_extract_output_length(len(sound))
            # The cue starts at frame 17.5. A moved start puts the 1st syllable before it.
            schedule = [(2, 6, "k"), (6, 10, "a")] if moved else [(22, 26, "k"), (26, 34, "a")]
            return _logits(frames, [*schedule, (36, 40, "m"), (40, 50, "i")], peak)

        return encoder, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID

    def run(self, single: int | None = None, **options) -> list[dict]:
        self.published: list[dict] = []
        self.messages: list[str] = []
        rows = {"lines": self.lines} if single is None else self.lines[single]
        result = run_align_karaoke_syllables(
            {"audioPath": str(self.path), "model": MMS_KARAOKE_JA_REPO, "retryWeakLinesOnVocals": True,
             "retryVocalIsolationModel": MEL_ROFORMER_KIM_VOCAL_2_REPO, **rows, **options},
            separator_loader=self.separator, aligner_loader=self.aligner, reclaim_fn=lambda: None,
            on_progress=lambda _fraction, _done, _total, message: self.messages.append(message),
            on_line=lambda line, _done, _total: (self.events.append(f"line {line['id']}"), self.published.append(line)),
        )
        assert [path.name for path in self.scratch.iterdir()] == ["song.wav"], "Nothing stays in the temporary folder"
        return self.published if single is None else [result]


GOOD, POOR, FAIR, MOVED = (9.0, False), (4.0, False), (5.0, False), (9.0, True)


def _conf(peak: float) -> float:
    """The probability of a letter over the blank and 30 others."""
    return math.exp(peak) / (math.exp(peak) + 31 * math.exp(-6.0))


def _score(peak: float) -> float:
    return pytest.approx(_conf(peak), abs=0.01)


def test_strong_lines_never_load_the_separator(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    bench = _Bench(tmp_path, monkeypatch, raw={0: GOOD, 1: GOOD, 2: GOOD}, dry={})
    lines = bench.run()
    assert bench.events == ["aligner", "raw 0", "line 0", "raw 1", "line 1", "raw 2", "line 2"]
    assert lines == bench.run(retryWeakLinesOnVocals=False), "The same results as without the option"


@pytest.mark.parametrize("options", [
    {"retryWeakLinesOnVocals": False}, {"retryVocalIsolationModel": None},
])
def test_without_the_option_a_weak_line_stays_raw(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, options: dict) -> None:
    bench = _Bench(tmp_path, monkeypatch, raw={0: GOOD, 1: MOVED, 2: GOOD}, dry={})
    bench.run(**options)
    assert "separator mel_roformer" not in bench.events and bench.events.count("aligner") == 1


def test_only_the_window_of_the_weak_line_is_isolated_and_a_better_voice_wins(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    bench = _Bench(tmp_path, monkeypatch, raw={0: GOOD, 1: MOVED, 2: GOOD}, dry={1: GOOD})
    lines = bench.run()
    assert bench.events == [
        "aligner", "raw 0", "line 0", "raw 1", "raw 2", "line 2", "separator mel_roformer", "aligner", "dry 1", "line 1",
    ]
    assert bench.heard == [pytest.approx(2.0, abs=0.001)], "One second with 500 ms on both sides"
    by_id = {line["id"]: line for line in lines}
    assert [by_id[n]["selectedSource"] for n in "012"] == ["raw", "dry", "raw"]
    assert "dryConfidence" not in by_id["0"] and by_id["1"]["dryConfidence"] > 0.9 and "rawConfidence" in by_id["1"]
    # The cut begins at 2.5 s, and the times are still those of the song.
    assert by_id["1"]["syllables"][0]["startSeconds"] == pytest.approx(3.09, abs=0.021)
    assert by_id["1"]["syllables"][1]["endSeconds"] == pytest.approx(3.65, abs=0.021)


def test_a_worse_voice_keeps_the_raw_mix(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    bench = _Bench(tmp_path, monkeypatch, raw={0: GOOD, 1: MOVED, 2: GOOD}, dry={1: (0.5, True)})
    known = bench.run(retryWeakLinesOnVocals=False)[1]
    line = bench.run()[-1]
    assert line["id"] == "1" and line["selectedSource"] == "raw"
    assert line["syllables"] == known["syllables"] and line["dryConfidence"] < line["rawConfidence"]


def test_errors_are_recovered_or_stay_errors(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    broken = RuntimeError("no letters")
    bench = _Bench(tmp_path, monkeypatch, raw={0: broken, 1: broken, 2: GOOD}, dry={0: GOOD, 1: broken})
    lines = {line["id"]: line for line in bench.run()}
    assert "error" not in lines["0"] and lines["0"]["selectedSource"] == "dry" and len(lines["0"]["syllables"]) == 2
    assert lines["0"]["rawConfidence"] == 0
    assert "no letters" in lines["1"]["error"] and lines["1"]["selectedSource"] == "raw"
    assert len(lines) == 3 and bench.events.count("separator mel_roformer") == 1


def test_weak_lines_far_apart_get_windows_of_their_own_with_one_load(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    # Between the 1st two windows are 5 s, and between the last two 5.001 s.
    bench = _Bench(tmp_path, monkeypatch, raw=dict.fromkeys(range(3), MOVED), dry=dict.fromkeys(range(3), GOOD),
                   starts=(1_000, 8_000, 15_001))
    assert [line["selectedSource"] for line in bench.run()] == ["dry"] * 3
    assert [message for message in bench.messages if "Isolating" in message] == [
        "Isolating vocals for weak lines (1 of 2)…", "Isolating vocals for weak lines (2 of 2)…",
    ]
    assert bench.heard[-1] == pytest.approx(2.0, abs=0.001)
    assert bench.events.count("separator mel_roformer") == 1 and bench.events.count("aligner") == 2


def test_one_line_without_a_batch_is_retried_too(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    bench = _Bench(tmp_path, monkeypatch, raw={0: GOOD, 1: MOVED, 2: GOOD}, dry={1: GOOD})
    assert bench.run(single=1)[0]["selectedSource"] == "dry"
    assert bench.run(single=0)[0]["selectedSource"] == "raw"
    bench.raw[1] = bench.dry[1] = RuntimeError("no letters")
    with pytest.raises(karaoke.KaraokeError, match="no letters"):
        bench.run(single=1)


@pytest.mark.parametrize("model", ["archimickey/SubRoformer", "mobiusNT/not-here-bs-roformer"])
def test_a_separator_that_cannot_run_leaves_the_raw_result_with_a_warning(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, model: str
) -> None:
    bench = _Bench(tmp_path, monkeypatch, raw={0: GOOD, 1: MOVED, 2: GOOD}, dry={})
    line = bench.run(retryVocalIsolationModel=model)[-1]
    assert line["id"] == "1" and line["selectedSource"] == "raw" and len(line["syllables"]) == 2
    assert any("aligned on the raw mix instead" in warning for warning in line["warnings"])
    assert "dryConfidence" not in line and bench.events.count("aligner") == 1


def _result(*spans: tuple[float, bool], error: str | None = None) -> dict:
    result = {"syllables": [
        {"text": "a", "startSeconds": 1.0, "endSeconds": 1.0 if gone else 1.5, "confidence": confidence}
        for confidence, gone in spans
    ]}
    return dict(result, error=error) if error else result


@pytest.mark.parametrize(("raw", "dry", "expected"), [
    (_result(error="x"), _result((0.1, False)), True),
    (_result((0.2, False)), _result(error="x"), False),
    (_result((0.8, False), (0.0, True)), _result((0.3, False), (0.3, False)), True),
    (_result((0.8, False), (0.0, True)), _result((0.2, False), (0.2, False)), False),
    (_result((0.2, False), (0.2, False)), _result((0.21, False), (0.2, False)), True),
    (_result((0.2, False), (0.2, False)), _result((0.2, False), (0.2, False)), False),
    (_result((0.2, False), (0.2, False)), _result((0.9, False), (0.9, True)), False),
    (_result((0.2, True), (0.2, False)), _result((0.9, False), (0.9, True)), False),
])
def test_the_voice_has_to_be_strictly_better(raw: dict, dry: dict, expected: bool) -> None:
    assert karaoke._dry_is_better(raw, dry) is expected

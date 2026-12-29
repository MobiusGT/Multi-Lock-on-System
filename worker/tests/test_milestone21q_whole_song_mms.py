"""Milestone 21q (S-181): Whole-song MMS forced alignment for unlinked pasted lyrics."""

from __future__ import annotations

import io
import json
import math
from pathlib import Path
import weakref

import numpy as np
import pytest

from multi_lock_on_system_worker import karaoke
from multi_lock_on_system_worker.karaoke import (
    MMS_BLANK_TOKEN_ID,
    MMS_KARAOKE_JA_REPO,
    MMS_VOCAB,
    QWEN3_FORCED_ALIGNER_REPO,
    KaraokeError,
    run_align_karaoke_syllables,
)
from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.protocol import PROTOCOL_VERSION, ProtocolError, parse_request_line


def _write_test_wav(path: Path, *, duration_s: float = 8.0, sample_rate: int = 16_000) -> Path:
    import wave

    n_frames = int(round(duration_s * sample_rate))
    t = np.arange(n_frames, dtype=np.float32) / float(sample_rate)
    sig = (0.15 * np.sin(2.0 * math.pi * 440.0 * t)).astype(np.float32)
    pcm = np.clip(np.round(sig * 32767.0), -32768, 32767).astype("<i2")
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm.tobytes())
    return path


def _ctc_logits(num_frames: int, schedule: list[tuple[int, int, int]]) -> np.ndarray:
    """Constructs synthetic [1, T, 32] MMS logits peaking on scheduled character intervals."""
    logits = np.full((num_frames, 32), -6.0, dtype=np.float32)
    logits[:, MMS_BLANK_TOKEN_ID] = 4.0
    for f0, f1, tok in schedule:
        a = max(0, min(num_frames, f0))
        b = max(a, min(num_frames, f1))
        if b > a:
            logits[a:b, MMS_BLANK_TOKEN_ID] = -6.0
            logits[a:b, tok] = 9.0
    return logits[None, :, :]


def test_protocol_validates_whole_song_fields_and_keeps_legacy_compatible() -> None:
    # Legacy single-line request without wholeSong still parses cleanly.
    legacy = parse_request_line(
        json.dumps(
            {
                "protocolVersion": PROTOCOL_VERSION,
                "requestID": "legacy-1",
                "command": "align_karaoke_syllables",
                "alignKaraokeSyllables": {
                    "audioPath": "/tmp/a.wav",
                    "startMs": 0,
                    "endMs": 2000,
                    "text": "kumo",
                    "syllables": ["ku", "mo"],
                    "model": MMS_KARAOKE_JA_REPO,
                },
            }
        )
    )
    assert legacy["alignKaraokeSyllables"].get("wholeSong") is None

    # Whole-song request with lines (even without per-line startMs/endMs) parses cleanly.
    whole = parse_request_line(
        json.dumps(
            {
                "protocolVersion": PROTOCOL_VERSION,
                "requestID": "ws-1",
                "command": "align_karaoke_syllables",
                "alignKaraokeSyllables": {
                    "audioPath": "/tmp/a.wav",
                    "wholeSong": True,
                    "songStartMs": 1000,
                    "songEndMs": 7000,
                    "model": MMS_KARAOKE_JA_REPO,
                    "lines": [
                        {"id": "0", "text": "kumo", "syllables": ["ku", "mo"]},
                        {"id": "1", "text": "sora", "syllables": ["so", "ra"]},
                    ],
                },
            }
        )
    )
    assert whole["alignKaraokeSyllables"]["wholeSong"] is True

    # Invalid wholeSong without lines fails validation.
    with pytest.raises(ProtocolError, match="wholeSong"):
        parse_request_line(
            json.dumps(
                {
                    "protocolVersion": PROTOCOL_VERSION,
                    "requestID": "ws-bad",
                    "command": "align_karaoke_syllables",
                    "alignKaraokeSyllables": {
                        "audioPath": "/tmp/a.wav",
                        "startMs": 0,
                        "endMs": 2000,
                        "wholeSong": True,
                    },
                }
            )
        )

    # Invalid inverted song span fails validation.
    with pytest.raises(ProtocolError, match="songEndMs > songStartMs"):
        parse_request_line(
            json.dumps(
                {
                    "protocolVersion": PROTOCOL_VERSION,
                    "requestID": "ws-inv",
                    "command": "align_karaoke_syllables",
                    "alignKaraokeSyllables": {
                        "audioPath": "/tmp/a.wav",
                        "wholeSong": True,
                        "songStartMs": 5000,
                        "songEndMs": 2000,
                        "lines": [{"id": "0", "text": "kumo", "syllables": ["ku", "mo"]}],
                    },
                }
            )
        )


def test_whole_song_mms_aligns_unlinked_lines_monotonically_with_single_load_residency(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    wav = _write_test_wav(tmp_path / "song.wav", duration_s=8.0)

    # Frame stride is 20 ms (50 Hz). With songStartMs=1000 and ALIGN_SLICE_PAD_MS=350,
    # slice starts at 650 ms (frame 0 = 0.65 s).
    # Schedule line 0 ("ku", "mo") at 1.45s..2.25s (frames 40..80),
    # line 1 ("so", "ra") at 3.25s..4.05s (frames 130..170),
    # line 2 ("ki", "mi") at 5.25s..6.05s (frames 230..270).
    schedule = [
        (40, 50, MMS_VOCAB["k"]),
        (50, 60, MMS_VOCAB["u"]),
        (60, 70, MMS_VOCAB["m"]),
        (70, 80, MMS_VOCAB["o"]),
        (130, 140, MMS_VOCAB["s"]),
        (140, 150, MMS_VOCAB["o"]),
        (150, 160, MMS_VOCAB["r"]),
        (160, 170, MMS_VOCAB["a"]),
        (230, 240, MMS_VOCAB["k"]),
        (240, 250, MMS_VOCAB["i"]),
        (250, 260, MMS_VOCAB["m"]),
        (260, 270, MMS_VOCAB["i"]),
    ]

    model_refs: list[weakref.ref[object]] = []
    forward_calls = 0
    reclaim_calls = 0

    class _FakeMMS:
        def __call__(self, batch_in: object) -> np.ndarray:
            nonlocal forward_calls
            forward_calls += 1
            arr = np.asarray(batch_in, dtype=np.float32)
            t_frames = max(300, arr.shape[1] // 320)
            return _ctc_logits(t_frames, schedule)

    def _loader(family: str, spec: str) -> tuple[object, dict[str, int], int]:
        assert family == "mms"
        assert all(ref() is None for ref in model_refs)
        m = _FakeMMS()
        model_refs.append(weakref.ref(m))
        return (m, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID)

    def _reclaim() -> None:
        nonlocal reclaim_calls
        reclaim_calls += 1

    rows = [
        {"id": "0", "text": "kumo", "syllables": ["ku", "mo"], "startMs": 0, "endMs": 0},
        {"id": "1", "text": "sora", "syllables": ["so", "ra"], "startMs": 0, "endMs": 0},
        {"id": "2", "text": "kimi", "syllables": ["ki", "mi"], "startMs": 0, "endMs": 0},
    ]

    streamed: list[dict] = []
    summary = run_align_karaoke_syllables(
        {
            "audioPath": str(wav),
            "model": MMS_KARAOKE_JA_REPO,
            "wholeSong": True,
            "songStartMs": 1_000,
            "songEndMs": 7_000,
            "lines": rows,
        },
        aligner_loader=_loader,
        reclaim_fn=_reclaim,
        on_line=lambda line, done, total: streamed.append(line),
    )

    assert summary["model"] == MMS_KARAOKE_JA_REPO
    assert len(streamed) == 3
    assert [r["id"] for r in streamed] == ["0", "1", "2"]
    assert forward_calls == 1 + 3, "One global pass, and since 22d a local one for each line"
    assert reclaim_calls >= 1, "Must call reclaim_mlx_memory() right after encoder pass"
    assert len(model_refs) == 1 and model_refs[0]() is None, "Model must be loaded once and released on exit"

    # Line bounds must be monotonic, non-overlapping, within [1000, 7000], and match scheduled vocals.
    starts = [r["startMs"] for r in streamed]
    ends = [r["endMs"] for r in streamed]
    assert starts[0] >= 1_000 and ends[-1] <= 7_000
    for i in range(len(streamed)):
        assert ends[i] > starts[i]
        if i > 0:
            assert starts[i] >= ends[i - 1], "Adjacent non-duet lines must never overlap"
        syls = streamed[i]["syllables"]
        assert len(syls) == 2
        assert syls[0]["startSeconds"] * 1000 >= starts[i] - 1
        assert syls[-1]["endSeconds"] * 1000 <= ends[i] + 1
        assert all(s["confidence"] > 0.8 for s in syls)

    # Check derived timestamps land right on the scheduled regions (~1450..2250, 3250..4050, 5250..6050).
    assert abs(starts[0] - 1_450) <= 40 and abs(ends[0] - 2_250) <= 40
    assert abs(starts[1] - 3_250) <= 40 and abs(ends[1] - 4_050) <= 40
    assert abs(starts[2] - 5_250) <= 40 and abs(ends[2] - 6_050) <= 40


def test_whole_song_mms_falls_back_to_full_clip_bounds_and_handles_unalignable_line(tmp_path: Path) -> None:
    wav = _write_test_wav(tmp_path / "clip.wav", duration_s=4.0)
    # Without songStartMs/songEndMs, slice starts at 0.0 s.
    schedule = [
        (25, 35, MMS_VOCAB["k"]),
        (35, 45, MMS_VOCAB["u"]),
        (110, 120, MMS_VOCAB["m"]),
        (120, 130, MMS_VOCAB["o"]),
    ]

    def _fake_mms(batch_in: object) -> np.ndarray:
        arr = np.asarray(batch_in, dtype=np.float32)
        t_frames = max(200, arr.shape[1] // 320)
        return _ctc_logits(t_frames, schedule)

    res = run_align_karaoke_syllables(
        {
            "audioPath": str(wav),
            "model": MMS_KARAOKE_JA_REPO,
            "wholeSong": True,
            "lines": [
                {"id": "l0", "text": "ku", "syllables": ["ku"]},
                {"id": "l1", "text": "♪", "syllables": ["♪"]},
                {"id": "l2", "text": "mo", "syllables": ["mo"]},
            ],
        },
        aligner_loader=lambda _fam, _spec: (_fake_mms, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID),
        reclaim_fn=lambda: None,
    )
    lines = res["lines"]
    assert [l["id"] for l in lines] == ["l0", "l1", "l2"]
    assert "error" not in lines[0] and abs(lines[0]["startMs"] - 500) <= 40
    assert "error" in lines[1], "Unalignable symbol-only line should report an error without tainting neighbors"
    assert "error" not in lines[2] and abs(lines[2]["startMs"] - 2_200) <= 40
    assert lines[2]["startMs"] >= lines[0]["endMs"]


def test_single_line_and_21p_batch_per_line_mms_stay_span_identical(tmp_path: Path) -> None:
    wav = _write_test_wav(tmp_path / "parity.wav", duration_s=5.0)

    def _deterministic_mms(batch_in: object) -> np.ndarray:
        arr = np.asarray(batch_in, dtype=np.float32)
        t_frames = max(80, arr.shape[1] // 320)
        schedule = [
            (20, 30, MMS_VOCAB["k"]),
            (30, 40, MMS_VOCAB["u"]),
            (45, 55, MMS_VOCAB["m"]),
            (55, 65, MMS_VOCAB["o"]),
        ]
        return _ctc_logits(t_frames, schedule)

    loader = lambda _fam, _spec: (_deterministic_mms, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID)
    line_a = {"id": "a", "startMs": 500, "endMs": 2_000, "text": "kumo", "syllables": ["ku", "mo"]}
    line_b = {"id": "b", "startMs": 2_500, "endMs": 4_000, "text": "kumo", "syllables": ["ku", "mo"]}

    single_a = run_align_karaoke_syllables(
        {"audioPath": str(wav), "model": MMS_KARAOKE_JA_REPO, **line_a},
        aligner_loader=loader,
        reclaim_fn=lambda: None,
    )
    single_b = run_align_karaoke_syllables(
        {"audioPath": str(wav), "model": MMS_KARAOKE_JA_REPO, **line_b},
        aligner_loader=loader,
        reclaim_fn=lambda: None,
    )
    batch = run_align_karaoke_syllables(
        {"audioPath": str(wav), "model": MMS_KARAOKE_JA_REPO, "lines": [line_a, line_b]},
        aligner_loader=loader,
        reclaim_fn=lambda: None,
    )
    assert "startMs" not in single_a and "endMs" not in single_a
    assert batch["lines"][0] == dict(single_a, id="a")
    assert batch["lines"][1] == dict(single_b, id="b")


def test_whole_song_rejects_non_mms_model_loudly(tmp_path: Path) -> None:
    wav = _write_test_wav(tmp_path / "song.wav", duration_s=3.0)
    with pytest.raises(KaraokeError, match="MMS forced aligner"):
        run_align_karaoke_syllables(
            {
                "audioPath": str(wav),
                "model": QWEN3_FORCED_ALIGNER_REPO,
                "wholeSong": True,
                "lines": [{"id": "0", "text": "hello", "syllables": ["hello"]}],
            }
        )


def test_whole_song_stdio_streams_progress_events_per_line(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    wav = _write_test_wav(tmp_path / "stdio.wav", duration_s=4.0)
    schedule = [
        (20, 30, MMS_VOCAB["k"]),
        (30, 40, MMS_VOCAB["u"]),
        (90, 100, MMS_VOCAB["m"]),
        (100, 110, MMS_VOCAB["o"]),
    ]

    monkeypatch.setattr(
        karaoke,
        "load_mms_aligner_model",
        lambda _spec: (
            lambda batch_in: _ctc_logits(max(150, np.asarray(batch_in).shape[1] // 320), schedule),
            dict(MMS_VOCAB),
            MMS_BLANK_TOKEN_ID,
        ),
    )

    req = {
        "protocolVersion": PROTOCOL_VERSION,
        "requestID": "ws-stdio",
        "command": "align_karaoke_syllables",
        "alignKaraokeSyllables": {
            "audioPath": str(wav),
            "model": MMS_KARAOKE_JA_REPO,
            "wholeSong": True,
            "songStartMs": 0,
            "songEndMs": 4_000,
            "lines": [
                {"id": "0", "text": "ku", "syllables": ["ku"]},
                {"id": "1", "text": "mo", "syllables": ["mo"]},
            ],
        },
    }
    stream = io.StringIO()
    handle_request(parse_request_line(json.dumps(req)), out_stream=stream)
    events = [json.loads(line) for line in stream.getvalue().splitlines()]
    assert events[-1]["kind"] == "result"
    line_replies = [e["karaokeSyllablesResult"] for e in events if e["kind"] == "progress" and e.get("karaokeSyllablesResult")]
    assert [r["id"] for r in line_replies] == ["0", "1"]
    assert line_replies[1]["startMs"] >= line_replies[0]["endMs"]

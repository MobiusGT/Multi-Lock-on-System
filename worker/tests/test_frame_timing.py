from __future__ import annotations

from io import StringIO
from fractions import Fraction
from math import ceil

import pytest

from multi_lock_on_system_worker import frame_timing as ft
from multi_lock_on_system_worker.ass_hygiene import MasteringError
from multi_lock_on_system_worker.main import handle_request


def test_canonical_aegisub_centisecond_rule_at_23976() -> None:
    clock = ft.cfr_clock("24000/1001")
    assert [clock.time_of(k) for k in range(4)] == [0, 42, 83, 125]  # Matroska 1 ms ROUND timescale
    for k in range(1, 500):
        mid_prev = (clock.time_of(k - 1) + clock.time_of(k)) / 2
        mid_next = (clock.time_of(k) + clock.time_of(k + 1)) / 2
        assert clock.start_ms(k) == ceil(mid_prev / 10) * 10
        assert clock.end_ms(k) == ceil(mid_next / 10) * 10
        # The cue starts after frame k-1 is shown and no later than frame k; it ends before k+1.
        assert clock.time_of(k - 1) < clock.start_ms(k) <= clock.time_of(k)
        assert clock.time_of(k) < clock.end_ms(k) <= clock.time_of(k + 1)
        assert clock.end_ms(k - 1) == clock.start_ms(k)  # adjacent frames share one edge: no gap, no bleed
    assert clock.start_ms(0) == 0
    assert [clock.start_ms(k) for k in range(4)] == [0, 30, 70, 110]


def test_cfr_fallback_matches_video_timestamps_exactly() -> None:
    for fps in ("24000/1001", "25", 23.976, "30000/1001", 60):
        library = ft.cfr_clock(fps)
        fallback = ft.cfr_clock(fps, prefer_library=False)
        assert library.source == "videoTimestamps.fps" and fallback.source == "cfrFallback"
        assert all(library.time_of(k) == fallback.time_of(k) for k in range(0, 50_000, 13))
    assert ft.parse_fps(23.976) == Fraction(24000, 1001)
    with pytest.raises(ft.FrameTimingError):
        ft.parse_fps("nope")


def test_vfr_timestamps_use_exact_per_frame_pts() -> None:
    # 3 frames at 23.976, then 59.94 -> hybrid VFR (list ends with the last frame's end time).
    pts = [1000, 1041.708, 1083.417, 1125.125, 1141.808, 1158.492, 1175.175]
    clock = ft.clock_from_timestamps_ms(pts)
    assert clock.source == "videoTimestamps.pts" and clock.is_vfr and clock.frame_count == 6
    assert clock.time_of(0) == 0  # normalized to 0-based transport time
    assert [clock.start_ms(k) for k in range(6)] == [0, 30, 70, 110, 140, 160]
    assert clock.first_frame_at_or_after(141.808) == 4
    assert clock.time_of(8) - clock.time_of(7) == clock.time_of(6) - clock.time_of(5)  # extrapolates past the end
    cfr = ft.clock_from_timestamps_ms([0, 40, 80, 120])
    assert not cfr.is_vfr


def test_vfr_fallback_without_library(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(ft, "video_timestamps_available", lambda: False)
    clock = ft.clock_from_timestamps_ms([0, 41.708, 83.417, 100.1])
    assert clock.source == "ptsFallback" and clock.is_vfr
    assert ft.cfr_clock(25).source == "cfrFallback"
    with pytest.raises(ft.FrameTimingError) as exc:
        ft.clock_from_timestamps_file("/tmp/none.txt")
    assert exc.value.code == "mastering_extra_missing"


def test_snap_and_exact_frame_offset_shift() -> None:
    clock = ft.cfr_clock("24000/1001")
    snapped = ft.snap_cue(clock, 1000, 2000)
    assert snapped == {"startFrame": 24, "endFrame": 48, "startMs": 980, "endMs": 1990}
    # A zero-length cue still owns one frame.
    assert ft.snap_cue(clock, 1000, 1001)["endFrame"] == 25

    shifted = ft.shift_cue_frames(clock, snapped["startMs"], snapped["endMs"], 24)
    assert (shifted["startFrame"], shifted["endFrame"]) == (48, 72)
    assert shifted["startMs"] == clock.start_ms(48) and shifted["endMs"] == clock.end_ms(71)
    back = ft.shift_cue_frames(clock, shifted["startMs"], shifted["endMs"], -24)
    assert (back["startMs"], back["endMs"]) == (980, 1990)  # frame shifts are lossless round trips


def test_run_snap_frame_timing_bounds_modes_and_protocol() -> None:
    cues = [{"id": "a", "startMs": 100, "endMs": 900}, {"id": "b", "startMs": 2000, "endMs": 3000}]
    base = {"fps": "24000/1001", "mode": "shift", "frameOffset": -12, "cues": cues}
    clamped = ft.run_snap_frame_timing({**base, "outOfBoundsMode": "clamp"})
    assert clamped["clampedCount"] == 1 and clamped["cues"][0]["startMs"] == 0
    dropped = ft.run_snap_frame_timing({**base, "outOfBoundsMode": "drop"})
    assert dropped["droppedCueIDs"] == ["a"] and [c["id"] for c in dropped["cues"]] == ["b"]
    with pytest.raises(MasteringError) as exc:
        ft.run_snap_frame_timing({**base, "outOfBoundsMode": "error"})
    assert exc.value.code == "out_of_bounds"
    assert all(c["startMs"] >= 0 for c in clamped["cues"])

    snapped = handle_request({"protocolVersion": 1, "requestID": "r", "command": "snap_frame_timing",
                              "snapFrameTiming": {"fps": 25, "cues": cues}}, out_stream=StringIO())
    result = snapped["frameTimingResult"]
    assert snapped["kind"] == "result" and result["fps"] == "25/1" and result["isVFR"] is False
    # 100 ms ties frames 2/3 at 25 fps -> earlier frame 2, whose start is ceil_cs(mid(1, 2) = 60).
    assert [c["startMs"] for c in result["cues"]] == [60, 1980]
    missing = handle_request({"protocolVersion": 1, "requestID": "r", "command": "snap_frame_timing",
                              "snapFrameTiming": {"cues": cues}}, out_stream=StringIO())
    assert missing["errorCode"] == "missing_timebase"

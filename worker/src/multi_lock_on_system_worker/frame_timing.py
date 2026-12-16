"""Exact VFR/CFR frame timing via `video_timestamps` (mastering extra) with Aegisub centisecond snapping.

Frame `k` owns the display interval `[mid(k-1, k), mid(k, k+1))`, `mid(a, b) = (t[a] + t[b]) / 2`.
ASS start of frame `k` is `ceil_cs(mid(k-1, k))` (0 for `k == 0`); the exclusive end after frame `k` is
`ceil_cs(mid(k, k+1))`, so a cue never flashes on `k-1` and never bleeds onto `k+1`. Without the extra,
a deterministic CFR clock mirrors `FPSTimestamps(RoundingMethod.ROUND, time_scale=1000)` exactly.
"""

from __future__ import annotations

import importlib.util
from bisect import bisect_left
from dataclasses import dataclass
from fractions import Fraction
from math import ceil, floor
from typing import Any, Callable

from .ass_hygiene import MasteringError, OutOfBoundsMode, confined_input_path, resolve_out_of_bounds

MATROSKA_TIME_SCALE = Fraction(1000)
MAX_FRAME = 2**31


class FrameTimingError(MasteringError):
    pass


def video_timestamps_available() -> bool:
    try:
        return importlib.util.find_spec("video_timestamps") is not None
    except (ImportError, ValueError):
        return False


def parse_fps(value: Any) -> Fraction:
    """Accepts 23.976 / "24000/1001" / 25 and snaps NTSC decimals to their exact `/1001` rationals."""
    try:
        fps = Fraction(str(value).strip()) if not isinstance(value, Fraction) else value
    except (ValueError, ZeroDivisionError) as exc:
        raise FrameTimingError("invalid_fps", f"Invalid fps {value!r}.") from exc
    for ntsc in (24, 30, 48, 60, 120):
        exact = Fraction(ntsc * 1000, 1001)
        if fps != exact and abs(fps - exact) < Fraction(1, 200):
            return exact
    if fps <= 0:
        raise FrameTimingError("invalid_fps", "fps must be positive.")
    return fps


def ceil_cs(ms: Fraction) -> int:
    """Rounds an exact millisecond time up to the next centisecond, returned in ms."""
    return ceil(ms / 10) * 10


@dataclass(frozen=True)
class FrameClock:
    """Exact per-frame display times (ms, `Fraction`) plus canonical Aegisub snapping."""

    time_of: Callable[[int], Fraction]
    source: str
    is_vfr: bool
    fps: Fraction | None = None
    frame_count: int | None = None
    times: tuple[Fraction, ...] | None = None  # list clocks: enables O(log n) bisect lookups

    def mid(self, a: int, b: int) -> Fraction:
        return (self.time_of(a) + self.time_of(b)) / 2

    def start_ms(self, k: int) -> int:
        return 0 if k <= 0 else ceil_cs(self.mid(k - 1, k))

    def end_ms(self, k: int) -> int:
        """Exclusive end after frame `k` (the cue vanishes on `k + 1`)."""
        return ceil_cs(self.mid(k, k + 1))

    def first_frame_at_or_after(self, ms: float | Fraction) -> int:
        """Smallest `k` with `t[k] >= ms`: the first frame a renderer shows for a cue starting at `ms`."""
        target = Fraction(ms)
        if target <= self.time_of(0):
            return 0
        if self.times is not None and target <= self.times[-1]:
            return bisect_left(self.times, target)
        hi = 1
        while self.time_of(hi) < target:
            hi *= 2
            if hi > MAX_FRAME:
                raise FrameTimingError("out_of_range", "Time is beyond the supported frame range.")
        lo = hi // 2
        while lo < hi:
            mid = (lo + hi) // 2
            if self.time_of(mid) < target:
                lo = mid + 1
            else:
                hi = mid
        return lo

    def nearest_frame(self, ms: float | Fraction) -> int:
        target = Fraction(ms)
        k = self.first_frame_at_or_after(target)
        if k > 0 and target - self.time_of(k - 1) <= self.time_of(k) - target:
            return k - 1
        return k


def _list_clock(times_ms: list[Fraction], source: str, fps: Fraction | None = None) -> FrameClock:
    """`times_ms` holds every frame start plus the end of the last frame; extrapolates past the end."""
    if len(times_ms) < 2 or any(b <= a for a, b in zip(times_ms, times_ms[1:])):
        raise FrameTimingError("invalid_timestamps", "Need at least 2 strictly increasing frame timestamps.")
    last_step = times_ms[-1] - times_ms[-2]
    durations = {round(float(b - a), 1) for a, b in zip(times_ms, times_ms[1:])}

    def time_of(k: int) -> Fraction:
        return times_ms[k] if k < len(times_ms) else times_ms[-1] + last_step * (k - len(times_ms) + 1)

    if fps is None:
        fps = Fraction(len(times_ms) - 1) * 1000 / (times_ms[-1] - times_ms[0])
    return FrameClock(time_of, source, is_vfr=max(durations) - min(durations) > 1.0, fps=fps,
                      frame_count=len(times_ms) - 1, times=tuple(times_ms))


def cfr_clock(fps: Any, *, prefer_library: bool = True) -> FrameClock:
    rate, time_scale = parse_fps(fps), MATROSKA_TIME_SCALE
    if prefer_library and video_timestamps_available():
        from video_timestamps import FPSTimestamps, RoundingMethod, TimeType  # type: ignore[import-not-found]

        ts = FPSTimestamps(RoundingMethod.ROUND, time_scale, rate)
        return FrameClock(lambda k: ts.frame_to_time(k, TimeType.EXACT) * 1000, "videoTimestamps.fps", False, rate)

    def time_of(k: int) -> Fraction:  # identical to FPSTimestamps ROUND: floor(x + 1/2) / time_scale
        return Fraction(floor(Fraction(k) / rate * time_scale + Fraction(1, 2))) / time_scale * 1000

    return FrameClock(time_of, "cfrFallback", False, rate)


def clock_from_timestamps_ms(values: list[Any], *, normalize: bool = True) -> FrameClock:
    """Explicit PTS list in ms (all frame starts + the end of the last frame), e.g. from Swift's packet index."""
    micros = [round(Fraction(str(v)) * 1000) for v in values]
    if video_timestamps_available():
        from video_timestamps import VideoTimestamps  # type: ignore[import-not-found]

        try:
            vt = VideoTimestamps(micros, Fraction(1_000_000), normalize=normalize)
        except ValueError as exc:
            raise FrameTimingError("invalid_timestamps", str(exc)) from exc
        return _list_clock([t * 1000 for t in vt.timestamps], "videoTimestamps.pts")
    if normalize and micros:
        micros = [m - micros[0] for m in micros]
    return _list_clock([Fraction(m, 1000) for m in micros], "ptsFallback")


def _require_library(feature: str) -> None:
    if not video_timestamps_available():
        raise FrameTimingError("mastering_extra_missing",
                               f"{feature} needs the Mastering extra (VideoTimestamps). Install it in Settings > Dependencies.")


def clock_from_timestamps_file(path: Any) -> FrameClock:
    """mkvmerge v1/v2/v4 timestamps file (rounded to Matroska's 1 ms timescale like mkvmerge does)."""
    _require_library("Timestamps files")
    from video_timestamps import RoundingMethod, TextFileTimestamps, TimeType  # type: ignore[import-not-found]

    safe = confined_input_path(path, suffixes=(".txt", ".tc", ".timestamps"), max_bytes=64 * 1024**2)
    ts = TextFileTimestamps(safe, MATROSKA_TIME_SCALE, RoundingMethod.ROUND)
    count = ts.nbr_frames
    return _list_clock([ts.frame_to_time(k, TimeType.EXACT) * 1000 for k in range(count + 1)], "videoTimestamps.file")


def clock_from_video(path: Any, *, video_stream_index: int = 0) -> FrameClock:
    """Indexes the video with the library's FFMS2 provider for exact per-frame PTS (slow on first run)."""
    _require_library("Video indexing")
    from video_timestamps import VideoTimestamps  # type: ignore[import-not-found]

    safe = confined_input_path(path, suffixes=(".mkv", ".mp4", ".m4v", ".mov", ".webm", ".ts", ".m2ts", ".avi"),
                               max_bytes=256 * 1024**3)
    vt = VideoTimestamps.from_video_file(safe, index=None, video_stream_index=int(video_stream_index))
    return _list_clock([t * 1000 for t in vt.timestamps], "videoTimestamps.video", Fraction(vt.fps))


def clock_from_payload(payload: dict[str, Any]) -> FrameClock:
    if payload.get("timestampsMs") is not None:
        return clock_from_timestamps_ms(list(payload["timestampsMs"]), normalize=payload.get("normalize", True) is not False)
    if payload.get("timestampsPath"):
        return clock_from_timestamps_file(payload["timestampsPath"])
    if payload.get("videoPath"):
        return clock_from_video(payload["videoPath"], video_stream_index=int(payload.get("videoStreamIndex") or 0))
    if payload.get("fps") is not None:
        return cfr_clock(payload["fps"])
    raise FrameTimingError("missing_timebase", "Provide timestampsMs, timestampsPath, videoPath or fps.")


# MARK: - Cue operations


def snap_cue(clock: FrameClock, start_ms: float | Fraction, end_ms: float | Fraction) -> dict[str, int]:
    """Snaps both edges to the nearest frame; shared edges between cues stay identical (no gap/flashbleed)."""
    first = clock.nearest_frame(start_ms)
    after = max(first + 1, clock.nearest_frame(end_ms))
    return {"startFrame": first, "endFrame": after, "startMs": clock.start_ms(first), "endMs": clock.start_ms(after)}


def shift_cue_frames(clock: FrameClock, start_ms: float | Fraction, end_ms: float | Fraction, frames: int) -> dict[str, int]:
    """Moves a cue by an exact frame count, preserving its rendered frame span."""
    first = clock.first_frame_at_or_after(start_ms) + frames
    after = max(clock.first_frame_at_or_after(end_ms) + frames, first + 1)
    return {"startFrame": first, "endFrame": after,
            "startMs": clock.start_ms(first) if first >= 0 else -1, "endMs": clock.start_ms(after) if after > 0 else 0}


def run_snap_frame_timing(payload: dict[str, Any]) -> dict[str, Any]:
    """`snap_frame_timing`: mode `snap` (nearest frame edges) or `shift` (`frameOffset` frames, bounds-guarded)."""
    clock = clock_from_payload(payload)
    mode = str(payload.get("mode") or "snap").lower()
    if mode not in ("snap", "shift"):
        raise FrameTimingError("invalid_mode", "mode must be snap or shift.")
    offset = int(payload.get("frameOffset") or 0)
    bounds = OutOfBoundsMode.parse(payload.get("outOfBoundsMode"))
    cues_out: list[dict[str, Any]] = []
    dropped, clamped = [], 0
    for cue in payload.get("cues") or []:
        cue_id = str(cue.get("id", len(cues_out)))
        start, end = Fraction(str(cue["startMs"])), Fraction(str(cue["endMs"]))  # exact, no float denominators
        snapped = snap_cue(clock, start, end) if mode == "snap" else shift_cue_frames(clock, start, end, offset)
        if snapped["startFrame"] < 0:
            if resolve_out_of_bounds(snapped["startFrame"], snapped["endFrame"], bounds, label=cue_id) is None:
                dropped.append(cue_id)
                continue
            snapped.update(startFrame=0, startMs=0)
            clamped += 1
        cues_out.append({"id": cue_id, **snapped,
                         "changed": (snapped["startMs"], snapped["endMs"]) != (round(start), round(end))})
    return {
        "cues": cues_out,
        "droppedCueIDs": dropped,
        "clampedCount": clamped,
        "source": clock.source,
        "isVFR": clock.is_vfr,
        "fps": f"{clock.fps.numerator}/{clock.fps.denominator}" if clock.fps else None,
        "frameCount": clock.frame_count,
    }

"""S-057 Bilingual Karaoke (`align_karaoke`): deterministic, zero-AI lyric alignment.

Classifies the song as a TV or Full cut, extracts the TV cut from Full lyrics with ASR anchors,
and splits each line into mora syllables with ASCII Modified Hepburn (`hepburn.py`) and
centisecond `\\k` / `\\kf` durations. Lyric lines are only selected and timed, never rewritten;
`.ass` rendering lives in Swift (`KaraokeEngine`).
"""

from __future__ import annotations

from bisect import bisect_right
from contextlib import nullcontext
import difflib
import math
import os
from pathlib import Path
import re
import tempfile
from dataclasses import dataclass, field
from typing import Any, Callable, Sequence
import unicodedata

import numpy as np

from multi_lock_on_system_worker.bs_roformer import BSRoFormerError, load_bs_roformer
from multi_lock_on_system_worker.hepburn import SegmentedLine, normalize_ascii_hepburn, romanization_backend, segment_syllables
from multi_lock_on_system_worker.memory import (
    MemoryReleaseReport,
    mlx_to_numpy_float32,
    reclaim_mlx_memory,
    release_accelerator_memory,
)
from multi_lock_on_system_worker.safety import confined_directory, confined_path, read_json, redact, trusted_roots, without_repository_code
from multi_lock_on_system_worker.vocal_isolation import (
    VocalIsolationError,
    MLX_STEREO_SAMPLE_RATE,
    PreparedPCM,
    load_mel_roformer_model,
    prepare_pcm,
    prepare_karaoke_dry_stem,
    read_wav_stereo_f32,
    resolve_local_audio_model_dir,
    validate_wav_input_path,
    write_wav_stereo_pcm16,
)

CUT_MODES = ("auto", "tvSize", "fullSize")
TV_MAX_MS = 110_000  # TV-size openings and endings run about 89-90 s
FULL_MIN_MS = 150_000
MS_PER_SUNG_LINE = 4_500
INTRO_ALLOWANCE_MS = 8_000
FULL_LYRICS_FACTOR = 1.35
ANCHOR_MIN_SCORE = 0.6
MIN_ANCHOR_LETTERS = 4
MIN_LINE_MS = 200
MAX_LINES = 400
MAX_TEXT = 400
MAX_WARNINGS = 24


class KaraokeError(RuntimeError):
    """Raised when karaoke alignment input cannot produce a timed document."""


@dataclass
class _Lyric:
    source_index: int
    text: str
    translation: str
    stanza: int
    start_ms: int | None
    end_ms: int | None
    line: SegmentedLine
    key: str
    offsets: list[int]


@dataclass
class _Segment:
    start_ms: int
    end_ms: int
    key: str
    times: list[float]
    has_words: bool


@dataclass
class _Anchor:
    start_ms: int
    end_ms: int
    score: float
    source: str
    pairs: list[tuple[int, float]]


def _int(value: Any) -> int:
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        return 0
    return max(0, int(value))


def _cs(ms: int) -> int:
    """Centiseconds as ASSExporter.formatTimestamp rounds them, so \\k sums match the event."""
    return (max(0, ms) + 5) // 10


def _letters(text: str) -> str:
    return "".join(ch for ch in text.lower() if "a" <= ch <= "z")


def _clean(value: Any) -> str:
    text = str(value or "").replace("\r", " ").replace("\n", " ")
    return "".join(ch for ch in text if ch >= " " and ch != "\x7f").strip()[:MAX_TEXT]


# MARK: - Input


def _parse_lyrics(raw: Any) -> list[_Lyric]:
    lyrics: list[_Lyric] = []
    blank_stanza, after_blank = 0, False
    for index, item in enumerate(raw if isinstance(raw, list) else []):
        if not isinstance(item, dict) or len(lyrics) >= MAX_LINES:
            continue
        text = _clean(item.get("text"))
        if not text:
            # Blank lines separate stanzas when the caller sends no explicit stanza numbers.
            after_blank = bool(lyrics)
            continue
        if after_blank:
            blank_stanza, after_blank = blank_stanza + 1, False
        line = segment_syllables(text)
        offsets = [0]
        for syllable in line.syllables:
            offsets.append(offsets[-1] + len(_letters(syllable["romaji"])))
        start = item.get("startMs")
        end = item.get("endMs")
        lyrics.append(
            _Lyric(
                index, text, _clean(item.get("translation")),
                _int(item["stanza"]) if item.get("stanza") is not None else blank_stanza,
                _int(start) if start is not None else None, _int(end) if end is not None else None,
                line, _letters(line.romaji), offsets,
            )
        )
    return lyrics


def _timed_key(text: str, words: list[dict[str, Any]], start: int, end: int) -> tuple[str, list[float], bool]:
    pieces: list[tuple[str, float, float]] = []
    for word in sorted(words, key=lambda w: _int(w.get("startMs"))):
        key = _letters(segment_syllables(_clean(word.get("word"))).romaji)
        ws = min(max(_int(word.get("startMs")), start), end)
        we = min(max(_int(word.get("endMs")), ws), end)
        if key:
            pieces.append((key, float(ws), float(we)))
    has_words = bool(pieces)
    if not pieces:
        key = _letters(segment_syllables(_clean(text)).romaji)
        pieces = [(key, float(start), float(end))] if key else []
    key, times = "", []
    for piece, ws, we in pieces:
        step = (we - ws) / len(piece)
        times.extend(ws + step * i for i in range(len(piece)))
        key += piece
    if key:
        times.append(pieces[-1][2])
        for i in range(1, len(times)):
            times[i] = max(times[i], times[i - 1])
    return key, times, has_words


def _parse_asr(raw: Any, song_start: int, song_end: int) -> list[_Segment]:
    segments: list[_Segment] = []
    for item in raw if isinstance(raw, list) else []:
        if not isinstance(item, dict):
            continue
        start, end = _int(item.get("startMs")), _int(item.get("endMs"))
        if end <= start or (song_end > song_start and (end <= song_start or start >= song_end)):
            continue
        words = [w for w in item.get("words") or [] if isinstance(w, dict)]
        key, times, has_words = _timed_key(str(item.get("text") or ""), words, start, end)
        if key:
            segments.append(_Segment(start, end, key, times, has_words))
    segments.sort(key=lambda s: (s.start_ms, s.end_ms))
    return segments


# MARK: - ASR anchors (monotonic line-to-segment alignment)


def _match(line_key: str, seg_key: str) -> tuple[float, list[tuple[int, int, int]]]:
    """Share of the line's letters found in a compact region of the ASR span."""
    if len(line_key) < MIN_ANCHOR_LETTERS or not seg_key:
        return 0.0, []
    matcher = difflib.SequenceMatcher(None, line_key, seg_key, autojunk=False)
    blocks = [(b.a, b.b, b.size) for b in matcher.get_matching_blocks() if b.size >= 2]
    if not blocks:
        return 0.0, []
    matched = sum(size for _, _, size in blocks)
    spread = blocks[-1][1] + blocks[-1][2] - blocks[0][1]
    compact = min(1.0, 1.5 * len(line_key) / max(1, spread))
    return matched / len(line_key) * compact, blocks


def _anchor_lines(lyrics: list[_Lyric], segments: list[_Segment]) -> dict[int, _Anchor]:
    if not lyrics or not segments:
        return {}
    spans = [(j, j) for j in range(len(segments))] + [(j, j + 1) for j in range(len(segments) - 1)]
    joined: dict[tuple[int, int], tuple[str, list[float], bool]] = {}
    for j, k in spans:
        parts = segments[j : k + 1]
        times: list[float] = []
        for part in parts:
            times.extend(part.times[:-1])
        times.append(parts[-1].times[-1])
        joined[(j, k)] = ("".join(p.key for p in parts), times, any(p.has_words for p in parts))

    Hit = tuple[tuple[int, int], float, list[tuple[int, int, int]], float, float]
    hits: list[list[Hit]] = []
    for lyric in lyrics:
        row: list[Hit] = []
        for span in spans:
            score, blocks = _match(lyric.key, joined[span][0])
            if score >= ANCHOR_MIN_SCORE:
                times = joined[span][1]
                a, b, size = blocks[-1]
                row.append((span, score, blocks, times[blocks[0][1]], times[b + size]))
        hits.append(row)

    # State: (last ASR segment, end time of the last matched region). Lines may be skipped, which
    # is how the TV cut drops verses the audio never sings, and matches must move forward in time
    # so a repeated chorus cannot reuse the same sung passage. Ties favor earlier lines.
    State = tuple[int, float]
    states: dict[State, float] = {(-1, -math.inf): 0.0}
    back: list[dict[State, tuple[State, int | None]]] = []
    for i, row in enumerate(hits):
        nxt: dict[State, float] = {}
        pointers: dict[State, tuple[State, int | None]] = {}

        def offer(state: State, total: float, pointer: tuple[State, int | None]) -> None:
            if total > nxt.get(state, -math.inf) + 1e-12:
                nxt[state], pointers[state] = total, pointer

        for state, score in states.items():
            offer(state, score, (state, None))
            for h, (span, hit_score, _, t_start, t_end) in enumerate(row):
                if span[0] >= state[0] and t_start >= state[1] - 250:
                    offer((span[1], t_end), score + hit_score - i * 1e-6, (state, h))
        states = nxt
        back.append(pointers)

    state = max(states, key=lambda key: states[key])
    anchors: dict[int, _Anchor] = {}
    for i in range(len(lyrics) - 1, -1, -1):
        prev, choice = back[i][state]
        if choice is not None:
            span, score, blocks, _, _ = hits[i][choice]
            anchors[i] = _anchor(lyrics[i], joined[span], segments[span[0]], segments[span[1]], score, blocks)
        state = prev
    return anchors


def _anchor(
    lyric: _Lyric,
    joined: tuple[str, list[float], bool],
    first: _Segment,
    last: _Segment,
    score: float,
    blocks: list[tuple[int, int, int]],
) -> _Anchor:
    _, times, has_words = joined
    pairs: list[tuple[int, float]] = []
    for a, b, size in blocks:
        pairs.extend((a + t, times[b + t]) for t in range(size))
        pairs.append((a + size, times[b + size]))
    lo_a, lo_t = pairs[0]
    hi_a, hi_t = pairs[-1]
    per_letter = (hi_t - lo_t) / max(1, hi_a - lo_a)
    start = max(float(first.start_ms), lo_t - lo_a * per_letter)
    end = min(float(last.end_ms), hi_t + (len(lyric.key) - hi_a) * per_letter)
    return _Anchor(
        int(round(start)), int(round(max(end, start + MIN_LINE_MS))), round(score, 3),
        "asrWords" if has_words else "asrSegment", pairs,
    )


# MARK: - TV vs. Full


def _detect_cut(
    span: tuple[int, int] | None, lyrics: list[_Lyric], anchors: dict[int, _Anchor], has_asr: bool
) -> tuple[str, float, str, bool, float | None]:
    count = len(lyrics)
    duration = span[1] - span[0] if span else None
    intro = min(INTRO_ALLOWANCE_MS, duration // 10) if duration else 0
    capacity = max(1.0, (duration - intro) / MS_PER_SUNG_LINE) if duration else None
    lyrics_full = count > capacity * FULL_LYRICS_FACTOR if capacity else count > 24

    if duration is None:
        cut, confidence = ("tvSize", 0.4) if count <= 20 else ("fullSize", 0.4)
        reason = f"No song span or ASR; {count} lyric lines suggest a {'TV' if cut == 'tvSize' else 'Full'} cut."
    elif duration <= TV_MAX_MS:
        cut, confidence = "tvSize", 0.9 if 80_000 <= duration <= 100_000 else 0.75
        reason = f"Song span {duration / 1000:.1f} s fits a TV-size cut (up to {TV_MAX_MS // 1000} s)."
    elif duration >= FULL_MIN_MS:
        cut, confidence = "fullSize", 0.9 if duration >= 180_000 else 0.75
        reason = f"Song span {duration / 1000:.1f} s is a Full-size cut (from {FULL_MIN_MS // 1000} s)."
    else:
        cut, confidence = ("tvSize" if duration < 130_000 else "fullSize"), 0.55
        reason = f"Song span {duration / 1000:.1f} s is between TV and Full sizes; confirm the cut."
    if has_asr:
        reason += f" {len(anchors)} of {count} lyric lines matched ASR anchors."
    return cut, confidence, reason, lyrics_full, capacity


def _select(
    lyrics: list[_Lyric],
    anchors: dict[int, _Anchor],
    resolved: str,
    lyrics_full: bool,
    capacity: float | None,
    span: tuple[int, int] | None,
    warnings: list[str],
) -> list[int]:
    every = list(range(len(lyrics)))
    if resolved == "fullSize" or not lyrics_full:
        return every
    matched = sorted(anchors)
    if len(matched) >= 2:
        chosen = set(matched)
        # ASR often misses a line inside a sung passage. Keep up to two such lines when the
        # audio has room for them, but never bridge a skipped verse or cross a stanza edge.
        for a, b in zip(matched, matched[1:]):
            gap = list(range(a + 1, b))
            if 0 < len(gap) <= 2 and anchors[b].start_ms - anchors[a].end_ms >= 1_500 * len(gap):
                chosen.update(gap)
        first, last = matched[0], matched[-1]
        lead = [i for i in range(max(0, first - 2), first) if lyrics[i].stanza == lyrics[first].stanza]
        trail = [i for i in range(last + 1, min(len(lyrics), last + 3)) if lyrics[i].stanza == lyrics[last].stanza]
        if span and lead and anchors[first].start_ms - span[0] >= 1_500 * len(lead):
            chosen.update(lead)
        if span and trail and span[1] - anchors[last].end_ms >= 1_500 * len(trail):
            chosen.update(trail)
        return sorted(chosen)
    limit = max(1, round(capacity)) if capacity else 12
    stanzas: dict[int, list[int]] = {}
    for i in every:
        stanzas.setdefault(lyrics[i].stanza, []).append(i)
    chorus_end = _first_chorus_end(lyrics, stanzas)
    chosen: list[int] = []
    if chorus_end is not None and chorus_end < limit + 2:
        chosen = every[: chorus_end + 1]
    elif len(stanzas) == 1:
        chosen = every[:limit]
    else:
        for members in stanzas.values():
            if chosen and len(chosen) + len(members) > limit + 2:
                break
            chosen.extend(members)
    warnings.append("No ASR anchors matched these lyrics, so the TV cut uses the opening stanzas. Review it before export.")
    return chosen


def _first_chorus_end(lyrics: list[_Lyric], stanzas: dict[int, list[int]]) -> int | None:
    """Last line of the first stanza that recurs later; TV cuts usually end on that chorus."""
    order = list(stanzas)
    for n, stanza in enumerate(order):
        mine = {lyrics[i].key for i in stanzas[stanza] if lyrics[i].key}
        if len(mine) < 2:
            continue
        for later in order[n + 1 :]:
            if len(mine & {lyrics[i].key for i in stanzas[later]}) >= max(2, int(0.75 * len(mine))):
                return stanzas[stanza][-1]
    return None


# MARK: - Timing


def _weight(lyric: _Lyric) -> int:
    return max(1, sum(s["moraCount"] for s in lyric.line.syllables))


def _time_lines(
    lyrics: list[_Lyric],
    selected: list[int],
    anchors: dict[int, _Anchor],
    span: tuple[int, int] | None,
    warnings: list[str],
) -> dict[int, tuple[int, int, str, float | None]]:
    fixed: dict[int, tuple[int, int, str, float | None]] = {}
    for i in selected:
        lyric = lyrics[i]
        if lyric.start_ms is not None and lyric.end_ms is not None and lyric.end_ms > lyric.start_ms:
            fixed[i] = (lyric.start_ms, lyric.end_ms, "provided", None)
        elif i in anchors:
            anchor = anchors[i]
            fixed[i] = (anchor.start_ms, anchor.end_ms, anchor.source, anchor.score)
    if span is None:
        if not fixed:
            raise KaraokeError("Set the song range, add ASR segments, or time the lyric lines before aligning.")
        span = (min(v[0] for v in fixed.values()), max(v[1] for v in fixed.values()))

    timed: dict[int, tuple[int, int, str, float | None]] = {}
    run: list[int] = []
    prev_end = span[0]
    for i in [*selected, None]:
        if i is not None and i not in fixed:
            run.append(i)
            continue
        next_start = fixed[i][0] if i is not None else span[1]
        if run:
            window = next_start - prev_end
            if window < MIN_LINE_MS * 3 * len(run):
                window = MIN_LINE_MS * 3 * len(run)
                warnings.append(f"Not enough room for {len(run)} untimed line(s) near {prev_end / 1000:.1f} s.")
            gap = window * 0.08 / len(run)
            weights = [_weight(lyrics[k]) for k in run]
            usable = window - gap * len(run)
            cursor = prev_end + gap / 2
            for k, weight in zip(run, weights):
                length = usable * weight / sum(weights)
                timed[k] = (int(round(cursor)), int(round(cursor + length)), "estimated", None)
                cursor += length + gap
            run = []
        if i is not None:
            timed[i] = fixed[i]
            prev_end = fixed[i][1]

    previous = 0
    for i in selected:
        start, end, source, score = timed[i]
        # 20n-QA5 (S-161): Keep cue-linked (`provided`) line bounds exact instead of shifting them.
        if source != "provided":
            start = max(start, previous)
            end = max(end, start + MIN_LINE_MS)
            timed[i] = (start, end, source, score)
        previous = max(previous, end)
    return timed


def _durations(lyric: _Lyric, start: int, end: int, anchor: _Anchor | None) -> list[int]:
    """Non-negative centisecond durations that sum to the line's rounded ASS span exactly."""
    syllables = lyric.line.syllables
    total = max(1, _cs(end) - _cs(start))
    if not syllables:
        return []
    lettered = all(lyric.offsets[k + 1] > lyric.offsets[k] for k, s in enumerate(syllables) if s["moraCount"])
    if anchor is not None and anchor.pairs and lettered:
        # Piecewise-linear map from Romaji letter offset to ASR time (word or segment level).
        points = [(0, float(start)), *[(a, t) for a, t in anchor.pairs if 0 < a < len(lyric.key)],
                  (len(lyric.key), float(end))]
        times = []
        for offset in lyric.offsets:
            lo = max((p for p in points if p[0] <= offset), key=lambda p: p[0])
            hi = min((p for p in points if p[0] >= offset), key=lambda p: p[0])
            ratio = 0.0 if hi[0] == lo[0] else (offset - lo[0]) / (hi[0] - lo[0])
            times.append(lo[1] + (hi[1] - lo[1]) * ratio)
        fractions = [(t - start) / max(1.0, end - start) for t in times]
    else:
        weights = [s["moraCount"] for s in syllables]
        whole = sum(weights) or 1
        fractions, acc = [0.0], 0
        for weight in weights:
            acc += weight
            fractions.append(acc / whole)

    bounds = [0]
    for fraction in fractions[1:-1]:
        bounds.append(min(total, max(bounds[-1], int(round(fraction * total)))))
    bounds.append(total)
    durations = [b - a for a, b in zip(bounds, bounds[1:])]
    for k, syllable in enumerate(syllables):
        if syllable["moraCount"] and durations[k] == 0:
            donor = max(range(len(durations)), key=lambda d: durations[d])
            if durations[donor] <= 1:
                break
            durations[donor] -= 1
            durations[k] += 1
    return durations


# MARK: - Command


def run_align_karaoke(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
) -> dict[str, Any]:
    """Builds a timed bilingual karaoke document from lyrics, an optional song range and ASR."""
    requested = str(payload.get("cutMode") or "auto")
    if requested not in CUT_MODES:
        raise KaraokeError(f"Unsupported karaoke cut mode {requested!r}.")
    song_start, song_end = _int(payload.get("songStartMs")), _int(payload.get("songEndMs"))

    if on_progress:
        on_progress(0.1, 0, 3, "Splitting lyrics into syllables…")
    lyrics = _parse_lyrics(payload.get("lyrics"))
    if not lyrics:
        raise KaraokeError("Paste the song lyrics before aligning karaoke.")
    segments = _parse_asr(payload.get("asrSegments"), song_start, song_end)

    if on_progress:
        on_progress(0.4, 1, 3, f"Matching {len(lyrics)} lyric lines against {len(segments)} ASR segments…")
    anchors = _anchor_lines(lyrics, segments)
    if song_end > song_start:
        span: tuple[int, int] | None = (song_start, song_end)
    elif segments:
        span = (segments[0].start_ms, max(s.end_ms for s in segments))
    else:
        timed = [(ly.start_ms, ly.end_ms) for ly in lyrics
                 if ly.start_ms is not None and ly.end_ms is not None and ly.end_ms > ly.start_ms]
        span = (min(s for s, _ in timed), max(e for _, e in timed)) if timed else None

    warnings: list[str] = []
    detected, confidence, reason, lyrics_full, capacity = _detect_cut(span, lyrics, anchors, bool(segments))
    resolved = detected if requested == "auto" else requested
    selected = _select(lyrics, anchors, resolved, lyrics_full, capacity, span, warnings)

    if on_progress:
        on_progress(0.75, 2, 3, f"Timing {len(selected)} karaoke lines…")
    timing = _time_lines(lyrics, selected, anchors, span, warnings)
    lines: list[dict[str, Any]] = []
    for i in selected:
        lyric = lyrics[i]
        start, end, source, score = timing[i]
        durations = _durations(lyric, start, end, anchors.get(i) if source.startswith("asr") else None)
        if lyric.line.unread:
            warnings.append(
                f"Line {i + 1}: no reading for {'、'.join(lyric.line.unread)}. Add ruby like 漢字(かな) "
                "or install the romanize extra."
            )
        lines.append(
            {
                "index": len(lines),
                "sourceIndex": lyric.source_index,
                "stanza": lyric.stanza,
                "startMs": start,
                "endMs": end,
                "text": lyric.text,
                "japanese": lyric.line.japanese,
                "romaji": lyric.line.romaji,
                "translation": lyric.translation,
                "syllables": [{**s, "durationCs": d} for s, d in zip(lyric.line.syllables, durations)],
                "rubySpans": [dict(r) for r in lyric.line.ruby_spans],
                "timingSource": source,
                "anchorScore": score,
            }
        )

    if on_progress:
        on_progress(1.0, 3, 3, f"Aligned {len(lines)} karaoke lines ({'TV' if resolved == 'tvSize' else 'Full'} size).")
    return {
        "requestedCutMode": requested,
        "detectedCutMode": detected,
        "resolvedCutMode": resolved,
        "lyricsCoverage": "fullSize" if lyrics_full else "tvSize",
        "detectionConfidence": round(confidence, 2),
        "detectionReason": reason,
        "songStartMs": span[0] if span else 0,
        "songEndMs": span[1] if span else 0,
        "sourceLineCount": len(lyrics),
        "selectedLineIndices": [lyrics[i].source_index for i in selected],
        "asrAnchoredLineCount": len(anchors),
        "romanizationBackend": romanization_backend(),
        "warnings": warnings[:MAX_WARNINGS],
        "lines": lines,
    }


# MARK: - v1.3.0 MLX Syllable Forced Alignment (`align_karaoke_syllables`)

MMS_KARAOKE_JA_REPO = "mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32"
QWEN3_FORCED_ALIGNER_REPO = "mlx-community/Qwen3-ForcedAligner-0.6B-bf16"

MMS_SAMPLE_RATE = 16_000
MMS_FRAME_STRIDE_SAMPLES = 320  # 20.0 ms / 50 Hz at 16 kHz
MMS_FRAME_DURATION_SECONDS = MMS_FRAME_STRIDE_SAMPLES / float(MMS_SAMPLE_RATE)
MMS_WORD_DELIM_ID = 0
MMS_APOSTROPHE_ID = 27
MMS_UNK_ID = 28
MMS_BLANK_TOKEN_ID = 29  # "[PAD]" is CTC blank, never 0 ("|")
MMS_BOS_ID = 30
MMS_EOS_ID = 31

MMS_VOCAB: dict[str, int] = {
    "|": 0,
    **{chr(ord("a") + i): i + 1 for i in range(26)},
    "'": 27,
    "[UNK]": 28,
    "[PAD]": 29,
    "<s>": 30,
    "</s>": 31,
}

QWEN3_TIMESTAMP_TOKEN_ID = 151705
QWEN3_TIMESTAMP_SEGMENT_MS = 80.0
QWEN3_MAX_WINDOW_SECONDS = 300.0
# Tight 350 ms onset/release pad prevents neighboring anime OP/ED lines (often 200-500 ms away)
# from bleeding into the current line's acoustic forced-alignment window.
ALIGN_SLICE_PAD_MS = 350
# Short lines can lose acoustic evidence at the edges as the 20 ms encoder grid shifts.
# Match the Swift acceptance floor. A retry must also place every syllable inside the cue.
MMS_SHORT_LINE_MS = 2_000
MMS_RETRY_PAD_MS = 500
MMS_CONFIDENCE_FLOOR = 0.25
COMPARE_TIE_EPSILON = 0.02
MMS_SINGLE_PASS_SAMPLES = 90 * MMS_SAMPLE_RATE  # Longer sound goes through the encoder in windows.

# 22d (S-196): Retry Weak Lines on Isolated Vocals. The same limit as `lowLineConfidenceThreshold` in Swift.
WEAK_LINE_CONFIDENCE = 0.30
RETRY_WINDOW_GAP_MS = 5_000

# 22d (S-196): Detect Held Note Endings.
HELD_NOTE_BAND_HZ = (200.0, 3_400.0)
HELD_NOTE_MIN_ROOM_SECONDS = 0.06
HELD_NOTE_MAX_SECONDS = 1.2
HELD_NOTE_DROP_DB = 14.0
HELD_NOTE_FLOOR_RMS = 0.002  # About -54 dBFS: nobody sings this quietly.
HELD_NOTE_ONSET_RATIO = 1.0  # New sound as strong as the last frames together. Steady noise stays near 0.3.

_HAS_JAPANESE_SCRIPT_RE = re.compile(r"[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff々〆ヵヶ]")
_NON_MMS_CHARS_RE = re.compile(r"[^a-z']")
_MULTI_SPACE_RE = re.compile(r" +")
_LATIN_ONLY_RE = re.compile(r"^[a-zA-Z'’\-]+$")

_ROMAJI_TO_HIRAGANA: tuple[tuple[str, str], ...] = (
    # 3-letter palatalized / special Hepburn syllables first (longest match)
    ("kya", "きゃ"), ("kyu", "きゅ"), ("kyo", "きょ"),
    ("gya", "ぎゃ"), ("gyu", "ぎゅ"), ("gyo", "ぎょ"),
    ("sha", "しゃ"), ("shu", "しゅ"), ("sho", "しょ"),
    ("sya", "しゃ"), ("syu", "しゅ"), ("syo", "しょ"),
    ("cha", "ちゃ"), ("chu", "ちゅ"), ("cho", "ちょ"),
    ("tya", "ちゃ"), ("tyu", "ちゅ"), ("tyo", "ちょ"),
    ("nya", "にゃ"), ("nyu", "にゅ"), ("nyo", "にょ"),
    ("hya", "ひゃ"), ("hyu", "ひゅ"), ("hyo", "ひょ"),
    ("bya", "びゃ"), ("byu", "びゅ"), ("byo", "びょ"),
    ("pya", "ぴゃ"), ("pyu", "ぴゅ"), ("pyo", "ぴょ"),
    ("mya", "みゃ"), ("myu", "みゅ"), ("myo", "みょ"),
    ("rya", "りゃ"), ("ryu", "りゅ"), ("ryo", "りょ"),
    ("jya", "じゃ"), ("jyu", "じゅ"), ("jyo", "じょ"),
    ("dya", "ぢゃ"), ("dyu", "ぢゅ"), ("dyo", "ぢょ"),
    ("shi", "し"), ("chi", "ち"), ("tsu", "つ"),
    ("she", "しぇ"), ("che", "ちぇ"), ("tsa", "つぁ"), ("tsi", "つぃ"), ("tse", "つぇ"), ("tso", "つぉ"),
    # 2-letter syllables
    ("ja", "じゃ"), ("ju", "じゅ"), ("jo", "じょ"), ("je", "じぇ"),
    ("fa", "ふぁ"), ("fi", "ふぃ"), ("fe", "ふぇ"), ("fo", "ふぉ"), ("fu", "ふ"),
    ("va", "ゔぁ"), ("vi", "ゔぃ"), ("vu", "ゔ"), ("ve", "ゔぇ"), ("vo", "ゔぉ"),
    ("wi", "うぃ"), ("we", "うぇ"), ("wo", "を"), ("wa", "わ"),
    ("ka", "か"), ("ki", "き"), ("ku", "く"), ("ke", "け"), ("ko", "こ"),
    ("ga", "が"), ("gi", "ぎ"), ("gu", "ぐ"), ("ge", "げ"), ("go", "ご"),
    ("sa", "さ"), ("si", "し"), ("su", "す"), ("se", "せ"), ("so", "そ"),
    ("za", "ざ"), ("zi", "じ"), ("ji", "じ"), ("zu", "ず"), ("ze", "ぜ"), ("zo", "ぞ"),
    ("ta", "た"), ("ti", "ち"), ("tu", "つ"), ("te", "て"), ("to", "と"),
    ("da", "だ"), ("di", "ぢ"), ("du", "づ"), ("de", "で"), ("do", "ど"),
    ("na", "な"), ("ni", "に"), ("nu", "ぬ"), ("ne", "ね"), ("no", "の"),
    ("ha", "は"), ("hi", "ひ"), ("hu", "ふ"), ("he", "へ"), ("ho", "ほ"),
    ("ba", "ば"), ("bi", "び"), ("bu", "ぶ"), ("be", "べ"), ("bo", "ぼ"),
    ("pa", "ぱ"), ("pi", "ぴ"), ("pu", "ぷ"), ("pe", "ぺ"), ("po", "ぽ"),
    ("ma", "ま"), ("mi", "み"), ("mu", "む"), ("me", "め"), ("mo", "も"),
    ("ya", "や"), ("yu", "ゆ"), ("yo", "よ"),
    ("ra", "ら"), ("ri", "り"), ("ru", "る"), ("re", "れ"), ("ro", "ろ"),
    # 1-letter vowels & syllabic n
    ("a", "あ"), ("i", "い"), ("u", "う"), ("e", "え"), ("o", "お"),
    ("n'", "ん"), ("n", "ん"),
)


def romaji_syllable_to_hiragana(text: str) -> str:
    """Deterministically converts a Latin Hepburn Romaji syllable/word into Hiragana for
    script-native aligners (`Qwen3-ForcedAligner`), returning the original string unchanged
    if any part is not valid Japanese Romaji (e.g. English words)."""
    raw = str(text or "").strip()
    if not raw or _HAS_JAPANESE_SCRIPT_RE.search(raw):
        return raw
    folded = normalize_ascii_hepburn(raw).lower().replace("\u2019", "'").replace("\u2018", "'")
    if not folded or not _LATIN_ONLY_RE.match(folded):
        return raw

    out: list[str] = []
    i = 0
    n = len(folded)
    while i < n:
        ch = folded[i]
        if ch in ("'", "-"):
            i += 1
            continue
        # Handle Hepburn `tch` -> `っち` geminate
        if folded.startswith("tch", i):
            out.append("っ")
            i += 1
            continue
        # Handle doubled consonants (kk, ss, tt, pp, etc., excluding nn/aa/ii/uu/ee/oo)
        if i + 1 < n and ch == folded[i + 1] and ch not in "aeioun'-":
            out.append("っ")
            i += 1
            continue
        matched = False
        for rom, hira in _ROMAJI_TO_HIRAGANA:
            if folded.startswith(rom, i):
                # Do not swallow `n` as `ん` if followed by a vowel or `y` without apostrophe (let `na`/`nya` match first, which precedes `n`)
                out.append(hira)
                i += len(rom)
                matched = True
                break
        if not matched:
            return raw
    return "".join(out) or raw


def feat_extract_output_length(num_samples: int) -> int:
    """Exact 7-layer wav2vec2/MMS CNN output frame count for `num_samples` at 16 kHz."""
    length = int(num_samples)
    for kernel, stride in ((10, 5), (3, 2), (3, 2), (3, 2), (3, 2), (2, 2), (2, 2)):
        length = (length - kernel) // stride + 1
    return max(0, length)


def normalize_mms_romaji(text: str) -> str:
    """Internal `normalize_str` matching NextFire's `mms-300m` karaoke training normalizer.

    Lowercases, converts curly apostrophes (`’`/`‘` -> `'` preserving `n'` token `27`),
    applies `NFKD` + ASCII strip (folding macrons `ō`/`ū`/`ā`/`ē`/`ī` to single vowels
    for internal CTC alignment only, never mutating returned `payload.syllables`).
    """
    cleaned = (text or "").casefold()
    cleaned = cleaned.replace("\u2019", "'").replace("\u2018", "'")
    cleaned = unicodedata.normalize("NFKD", cleaned)
    cleaned = cleaned.encode("ascii", "ignore").decode("ascii")
    cleaned = _NON_MMS_CHARS_RE.sub(" ", cleaned)
    return _MULTI_SPACE_RE.sub(" ", cleaned).strip()


def split_japanese_morae_for_alignment(text: str, *, split_morae: bool = True) -> list[str]:
    """Auto-splits Japanese kana/kanji (or Latin fallback) lyrics into alignment units via `hepburn.py`."""
    raw = str(text or "").strip()
    if not raw:
        return []
    if _HAS_JAPANESE_SCRIPT_RE.search(raw):
        segmented = segment_syllables(raw)
        if split_morae:
            return [str(s["text"]) for s in segmented.syllables if int(s.get("moraCount") or 0) > 0]
        # Word-grouped mode (`splitMorae=False`): keep each Japanese/Romaji word together.
        words: list[str] = []
        current: list[str] = []
        for s in segmented.syllables:
            if int(s.get("moraCount") or 0) <= 0:
                if current:
                    words.append("".join(current))
                    current = []
                continue
            if s.get("spaceBefore") and current:
                words.append("".join(current))
                current = []
            current.append(str(s["text"]))
        if current:
            words.append("".join(current))
        return words
    return [tok for tok in raw.split() if tok]


def syllable_to_mms_tokens(
    syllable: str,
    vocab: dict[str, int] | None = None,
    *,
    split_morae: bool = True,
) -> list[int]:
    """Maps one syllable string to internal `mms-300m` token IDs without mutating display text."""
    table = vocab if vocab is not None else MMS_VOCAB
    raw = str(syllable or "").strip()
    if not raw:
        return []
    if _HAS_JAPANESE_SCRIPT_RE.search(raw):
        raw = segment_syllables(raw).romaji
    normalized = normalize_mms_romaji(raw)
    if not normalized:
        return []
    delim_id = table.get("|", MMS_WORD_DELIM_ID)
    tokens: list[int] = []
    for ch in normalized:
        if ch == " ":
            if not split_morae and tokens and tokens[-1] != delim_id:
                tokens.append(delim_id)
        elif ch in table:
            tokens.append(int(table[ch]))
    return tokens


def _read_audio_16k_mono_slice(
    wav_path: Path | PreparedPCM,
    *,
    start_ms: int,
    end_ms: int,
    pad_ms: int = ALIGN_SLICE_PAD_MS,
    allowed_roots: Sequence[Path] | None = None,
) -> tuple[np.ndarray, float]:
    """Reads `[max(0, start_ms - pad_ms), end_ms + pad_ms]` as 16 kHz mono `float32`.

    Returns `(mono_16k, actual_slice_start_seconds)`.
    """
    slice_start_ms = max(0, int(start_ms) - max(0, int(pad_ms)))
    slice_end_ms = max(slice_start_ms + 100, int(end_ms) + max(0, int(pad_ms)))
    if isinstance(wav_path, PreparedPCM):
        stereo = wav_path.stereo(MMS_SAMPLE_RATE, slice_start_ms, slice_end_ms)
    else:
        stereo, _ = read_wav_stereo_f32(
            wav_path,
            target_sample_rate=MMS_SAMPLE_RATE,
            start_ms=slice_start_ms,
            end_ms=slice_end_ms,
            allowed_roots=allowed_roots,
        )
    if stereo.shape[1] == 0:
        raise KaraokeError("Audio slice is empty for the requested line timing.")
    mono = np.ascontiguousarray(0.5 * (stereo[0] + stereo[1]), dtype=np.float32)
    return mono, slice_start_ms / 1000.0


def _read_safetensors_format_metadata(weight_path: Path) -> dict[str, str]:
    """Reads safetensors `__metadata__` cheaply without touching weights or extra deps."""
    try:
        from safetensors import safe_open  # type: ignore[import-not-found]

        with safe_open(str(weight_path), framework="numpy") as fh:
            meta = fh.metadata() or {}
            return {str(k): str(v) for k, v in meta.items()}
    except Exception:
        return {}


def _is_mlx_conv_layout(weights: dict[str, Any], metadata: dict[str, str]) -> bool:
    """Returns True when safetensors weights are already in MLX conv layout (`format == 'mlx'`)."""
    if str(metadata.get("format") or "").strip().lower() == "mlx":
        return True
    conv0 = weights.get("wav2vec2.feature_extractor.conv_layers.0.conv.weight")
    if conv0 is not None and hasattr(conv0, "shape") and len(conv0.shape) == 3:
        # MLX Conv1d: [out_ch, kernel=10, in_ch=1]; PyTorch Conv1d: [out_ch, in_ch=1, kernel=10]
        if int(conv0.shape[2]) == 1 and int(conv0.shape[1]) > 1:
            return True
    return False


def load_mms_aligner_model(model_spec: str) -> tuple[Any, dict[str, int], int]:
    """Loads `MMSModel(Wav2Vec2Config.from_dict(config))` offline with MLX layout guard.

    CRITICAL: Never calls `model.sanitize()` when safetensors `__metadata__.format == "mlx"`
    (or conv weights are already in MLX `[out_ch, kernel, in_ch]` layout), because `mlx-audio`
    0.6.9's `MMSModel.sanitize()` unconditionally swaps axes `(1, 2)` and corrupts MLX weights.
    """
    try:
        model_dir = resolve_local_audio_model_dir(model_spec)
    except VocalIsolationError as exc:
        raise KaraokeError(str(exc)) from exc

    config_path = model_dir / "config.json"
    if not config_path.is_file():
        raise KaraokeError(f"MMS-300M model folder {model_dir.name} is missing config.json.")
    config_dict = read_json(config_path)
    if not isinstance(config_dict, dict):
        raise KaraokeError("MMS-300M config.json must be a JSON object.")

    weight_path = model_dir / "model.safetensors"
    if not weight_path.is_file():
        candidates = sorted(model_dir.glob("*.safetensors"))
        if not candidates:
            raise KaraokeError(f"MMS-300M model folder {model_dir.name} has no .safetensors weights.")
        weight_path = candidates[0]

    try:
        import mlx.core as mx  # type: ignore[import-not-found]
        from mlx_audio.stt.models.mms.mms import Model as MMSModel  # type: ignore[import-not-found]
        from mlx_audio.stt.models.wav2vec.wav2vec import (  # type: ignore[import-not-found]
            ModelConfig as Wav2Vec2Config,
        )
    except ImportError as exc:
        raise KaraokeError(
            "MMS-300M forced alignment requires mlx-audio. Install the Audio STT extra in Settings > Dependencies."
        ) from exc

    cfg = Wav2Vec2Config.from_dict(config_dict)
    model = MMSModel(cfg)

    metadata: dict[str, str] = {}
    try:
        loaded = mx.load(str(weight_path), return_metadata=True)
        if isinstance(loaded, tuple) and len(loaded) == 2:
            weights = dict(loaded[0])
            metadata = {str(k): str(v) for k, v in (loaded[1] or {}).items()}
        else:
            weights = dict(loaded)
    except TypeError:
        weights = dict(mx.load(str(weight_path)))

    if not metadata:
        metadata = _read_safetensors_format_metadata(weight_path)

    if not _is_mlx_conv_layout(weights, metadata):
        weights = model.sanitize(weights)

    model.load_weights(list(weights.items()), strict=True)
    mx.eval(model.parameters())
    model.eval()

    vocab = dict(MMS_VOCAB)
    vocab_path = model_dir / "vocab.json"
    if vocab_path.is_file():
        raw_vocab = read_json(vocab_path)
        if isinstance(raw_vocab, dict) and raw_vocab:
            first_val = next(iter(raw_vocab.values()))
            if isinstance(first_val, dict):
                raw_vocab = raw_vocab.get("ja") or raw_vocab.get("jpn") or first_val
            vocab = {str(k): int(v) for k, v in raw_vocab.items() if isinstance(v, (int, float))}

    blank_id = int(config_dict.get("pad_token_id", vocab.get("[PAD]", MMS_BLANK_TOKEN_ID)))
    return model, vocab, blank_id


def ctc_forced_align_syllables(
    log_probs: np.ndarray,
    syllables: Sequence[str],
    syllable_token_ids: Sequence[Sequence[int]],
    *,
    slice_start_seconds: float,
    line_start_seconds: float,
    line_end_seconds: float,
    blank_id: int = MMS_BLANK_TOKEN_ID,
    frame_stride_seconds: float = MMS_FRAME_DURATION_SECONDS,
) -> tuple[list[dict[str, Any]], list[str]]:
    """Runs exact monotonic CTC Viterbi alignment with `blank_id = 29` (`[PAD]`, never `0`).

    Preserves verbatim input `syllables` strings and emits one span per requested syllable.
    """
    lp = np.asarray(log_probs, dtype=np.float64)
    if lp.ndim != 2 or lp.shape[0] == 0:
        raise KaraokeError("MMS-300M returned empty frame log-probabilities.")
    num_frames, vocab_size = lp.shape
    if not (0 <= blank_id < vocab_size):
        raise KaraokeError(f"CTC blank_id {blank_id} out of range for vocab size {vocab_size}.")

    line_start = max(0.0, float(line_start_seconds))
    line_end = max(line_start, float(line_end_seconds))
    warnings: list[str] = []

    tokens: list[int] = []
    syl_ranges: list[tuple[int, int] | None] = []
    for tok_seq in syllable_token_ids:
        valid = [int(t) for t in tok_seq if 0 <= int(t) < vocab_size and int(t) != blank_id]
        if not valid:
            syl_ranges.append(None)
            continue
        start_idx = len(tokens)
        tokens.extend(valid)
        syl_ranges.append((start_idx, len(tokens)))

    num_tokens = len(tokens)
    repeats = sum(1 for a, b in zip(tokens, tokens[1:]) if a == b)
    min_required_frames = num_tokens + repeats

    if num_tokens == 0:
        raise KaraokeError(
            "MMS-300M forced alignment failed: no alignable Romaji or Japanese kana characters were found in this line."
        )
    if num_frames < min_required_frames:
        raise KaraokeError(
            f"MMS-300M forced alignment failed: audio slice ({num_frames} frames) is too short for {num_tokens} target characters."
        )

    # Expanded CTC state sequence: even = blank_id (29), odd = tokens[k]
    num_states = 2 * num_tokens + 1
    state_tokens = np.full(num_states, blank_id, dtype=np.int64)
    state_tokens[1::2] = np.asarray(tokens, dtype=np.int64)
    emit = lp[:, state_tokens]  # [T, S]

    # Skip-blank (s - 2 -> s) is allowed only for odd states where tokens[k] != tokens[k - 1]
    can_skip = np.zeros(num_states, dtype=bool)
    for k in range(1, num_tokens):
        if tokens[k] != tokens[k - 1]:
            can_skip[2 * k + 1] = True
    skip_indices = np.nonzero(can_skip)[0]

    neg_inf = -1e30
    dp = np.full(num_states, neg_inf, dtype=np.float64)
    dp[0] = emit[0, 0]
    dp[1] = emit[0, 1]
    backptr = np.zeros((num_frames, num_states), dtype=np.int32)
    state_arange = np.arange(num_states, dtype=np.int32)

    for t in range(1, num_frames):
        c0 = dp
        c1 = np.empty(num_states, dtype=np.float64)
        c1[0] = neg_inf
        c1[1:] = dp[:-1]

        best_val = np.where(c1 > c0, c1, c0)
        best_step = np.where(c1 > c0, 1, 0)

        if skip_indices.size > 0:
            c2_vals = dp[skip_indices - 2]
            better = c2_vals > best_val[skip_indices]
            if np.any(better):
                chosen = skip_indices[better]
                best_val[chosen] = c2_vals[better]
                best_step[chosen] = 2

        dp = best_val + emit[t]
        backptr[t] = state_arange - best_step

    cur_state = num_states - 1 if dp[num_states - 1] >= dp[num_states - 2] else (num_states - 2)
    path = np.empty(num_frames, dtype=np.int32)
    for t in range(num_frames - 1, -1, -1):
        path[t] = cur_state
        cur_state = int(backptr[t, cur_state])

    # Map each token's odd state (2 * k + 1) to its aligned frame indices
    token_frames: list[list[int]] = [[] for _ in range(num_tokens)]
    for t, st in enumerate(path.tolist()):
        if st % 2 == 1:
            token_frames[(st - 1) // 2].append(t)

    spans = []
    prev_end = line_start
    for idx, text in enumerate(syllables):
        rng = syl_ranges[idx]
        if rng is None:
            spans.append(
                {
                    "index": idx,
                    "text": str(text),
                    "startSeconds": round(prev_end, 4),
                    "endSeconds": round(prev_end, 4),
                    "confidence": 0.0,
                }
            )
            continue

        tok_start, tok_end = rng
        frames_and_tokens: list[tuple[int, int]] = []
        for k in range(tok_start, tok_end):
            tok_id = tokens[k]
            for f in token_frames[k]:
                frames_and_tokens.append((f, tok_id))

        if not frames_and_tokens:
            spans.append(
                {
                    "index": idx,
                    "text": str(text),
                    "startSeconds": round(prev_end, 4),
                    "endSeconds": round(prev_end, 4),
                    "confidence": 0.0,
                }
            )
            continue

        f_start = min(f for f, _ in frames_and_tokens)
        f_end = max(f for f, _ in frames_and_tokens) + 1
        raw_start = slice_start_seconds + f_start * frame_stride_seconds
        raw_end = slice_start_seconds + f_end * frame_stride_seconds

        clamped_start = min(line_end, max(prev_end, raw_start))
        clamped_end = min(line_end, max(clamped_start, raw_end))
        mean_lp = float(np.mean([lp[f, tid] for f, tid in frames_and_tokens]))
        conf = max(0.0, min(1.0, float(math.exp(mean_lp))))
        spans.append(
            {
                "index": idx,
                "text": str(text),
                "startSeconds": round(clamped_start, 4),
                "endSeconds": round(clamped_end, 4),
                "confidence": round(conf, 4),
            }
        )
        if raw_end > raw_start and clamped_end <= clamped_start:
            if raw_end <= line_start or raw_start >= line_end:
                spans[-1].update(
                    rawStartSeconds=round(raw_start, 4),
                    rawEndSeconds=round(raw_end, 4),
                    boundaryClamped="beforeStart" if raw_end <= line_start else "afterEnd",
                )
        prev_end = clamped_end

    if not any(float(s["endSeconds"]) > float(s["startSeconds"]) for s in spans):
        raise KaraokeError(
            "MMS-300M forced alignment failed: could not locate any syllables inside the line's audio span."
        )
    return spans, warnings


def _log_softmax_np(logits: np.ndarray) -> np.ndarray:
    shifted = logits - np.max(logits, axis=-1, keepdims=True)
    log_sum = np.log(np.sum(np.exp(shifted), axis=-1, keepdims=True))
    return shifted - log_sum


def _softmax_np(logits: np.ndarray) -> np.ndarray:
    shifted = logits - np.max(logits, axis=-1, keepdims=True)
    exp_l = np.exp(shifted)
    return exp_l / np.sum(exp_l, axis=-1, keepdims=True)


def _fix_monotonic_timestamps(values: np.ndarray) -> list[int]:
    """LNDS monotonicity repair matching `ForceAlignProcessor.fix_timestamp`."""
    data = [float(v) for v in np.asarray(values).tolist()]
    n = len(data)
    if n == 0:
        return []
    tails: list[float] = []
    levels: list[list[int]] = [[]]
    for i, val in enumerate(data):
        if math.isnan(val):
            levels[0].append(i)
            continue
        pos = bisect_right(tails, val)
        if pos == len(tails):
            tails.append(val)
            if pos == len(levels):
                levels.append([])
        else:
            tails[pos] = val
        levels[pos].append(i)

    is_normal = [False] * n
    idx = levels[-1][0]
    is_normal[idx] = True
    for level in reversed(levels[:-1]):
        idx = next(i for i in level if data[i] <= data[idx])
        is_normal[idx] = True

    result = list(data)
    i = 0
    while i < n:
        if not is_normal[i]:
            j = i
            while j < n and not is_normal[j]:
                j += 1
            left_val = next((result[k] for k in range(i - 1, -1, -1) if is_normal[k]), None)
            right_val = next((result[k] for k in range(j, n) if is_normal[k]), None)
            count = j - i
            if count <= 2:
                for k in range(i, j):
                    if left_val is None:
                        result[k] = right_val if right_val is not None else 0.0
                    elif right_val is None:
                        result[k] = left_val
                    else:
                        result[k] = left_val if (k - (i - 1)) <= (j - k) else right_val
            else:
                if left_val is not None and right_val is not None:
                    step = (right_val - left_val) / (count + 1)
                    for k in range(i, j):
                        result[k] = left_val + step * (k - i + 1)
                elif left_val is not None:
                    for k in range(i, j):
                        result[k] = left_val
                elif right_val is not None:
                    for k in range(i, j):
                        result[k] = right_val
            i = j
        else:
            i += 1
    return [int(round(v)) for v in result]


def load_qwen3_aligner_model(model_spec: str) -> Any:
    """Loads `Qwen3-ForcedAligner` offline wrapped in `without_repository_code()`."""
    try:
        model_dir = resolve_local_audio_model_dir(model_spec)
    except VocalIsolationError as exc:
        raise KaraokeError(str(exc)) from exc

    try:
        from mlx_audio.stt import load  # type: ignore[import-not-found]
    except ImportError as exc:
        raise KaraokeError(
            "Qwen3-ForcedAligner requires mlx-audio. Install the Audio STT extra in Settings > Dependencies."
        ) from exc

    try:
        with without_repository_code():
            model = load(model_dir, strict=True)
    except (OSError, KeyError, ValueError, RuntimeError) as exc:
        raise KaraokeError(
            f"Qwen3-ForcedAligner failed to load from {model_dir.name}: {redact(exc)}"
        ) from exc
    return model


@dataclass
class _MMSCut:
    """Stage B input, kept with the exact Stage A pass that won source and padding selection."""
    mix: PreparedPCM | Path
    origin_ms: int
    stop_ms: int
    pca: dict[str, np.ndarray]
    logp: np.ndarray | None = None
    ssl: np.ndarray | None = None
    hold_audio: np.ndarray | None = None

    def encode(self, aligner, audio, reclaim_fn):
        self.logp, self.ssl = _run_mms_encoder_log_probs(aligner, audio, reclaim_fn=reclaim_fn, ssl_pca=self.pca)
        return self.logp


def align_slice_with_mms(
    model: Any,
    audio_16k: np.ndarray,
    syllables: Sequence[str],
    *,
    vocab: dict[str, int],
    blank_id: int,
    split_morae: bool,
    slice_start_seconds: float,
    line_start_seconds: float,
    line_end_seconds: float,
    reclaim_fn: Callable[[], None] = reclaim_mlx_memory,
    cut: _MMSCut | None = None,
) -> tuple[list[dict[str, Any]], list[str]]:
    """Runs one `mms-300m` forward pass + CTC Viterbi alignment on a 16 kHz mono audio slice."""
    log_probs = (cut.encode(model, audio_16k, reclaim_fn) if cut is not None
                 else _mms_window_log_probs(model, audio_16k, reclaim_fn))
    token_lists = [syllable_to_mms_tokens(syl, vocab, split_morae=split_morae) for syl in syllables]
    return ctc_forced_align_syllables(
        log_probs,
        syllables,
        token_lists,
        slice_start_seconds=slice_start_seconds,
        line_start_seconds=line_start_seconds,
        line_end_seconds=line_end_seconds,
        blank_id=blank_id,
        frame_stride_seconds=MMS_FRAME_DURATION_SECONDS,
    )


def align_slice_with_qwen3(
    model: Any,
    audio_16k: np.ndarray,
    syllables: Sequence[str],
    *,
    slice_start_seconds: float,
    line_start_seconds: float,
    line_end_seconds: float,
    language: str | None = None,
    reclaim_fn: Callable[[], None] = reclaim_mlx_memory,
) -> tuple[list[dict[str, Any]], list[str]]:
    """Direct `Qwen3-ForcedAligner` forward pass bypassing `ForceAlignProcessor.encode_timestamp()`.

    Eliminates uninstalled `nagisa`/`soynlp` imports, converts Japanese Romaji tokens to native
    Hiragana targets internally (preserving verbatim `payload.syllables` display text), and
    extracts per-boundary softmax confidence for `compareRawAndDry`.
    """
    warnings: list[str] = []
    line_start = max(0.0, float(line_start_seconds))
    line_end = max(line_start, float(line_end_seconds))

    max_samples = int(QWEN3_MAX_WINDOW_SECONDS * MMS_SAMPLE_RATE)
    audio_np = np.asarray(audio_16k, dtype=np.float32)
    if audio_np.shape[0] > max_samples:
        audio_np = audio_np[:max_samples]
        warnings.append("Audio slice exceeded 300 s Qwen3 window limit and was clamped.")

    lang_norm = str(language or "").strip().lower()
    is_japanese_target = lang_norm in ("ja", "jp", "jpn", "japanese")

    non_empty_indices: list[int] = []
    non_empty_units: list[str] = []
    for idx, syl in enumerate(syllables):
        cleaned = (
            str(syl or "")
            .replace("<timestamp>", "")
            .replace("<|audio_start|>", "")
            .replace("<|audio_end|>", "")
            .replace("<|audio_pad|>", "")
            .strip()
        )
        if cleaned:
            unit = romaji_syllable_to_hiragana(cleaned) if is_japanese_target else cleaned
            non_empty_indices.append(idx)
            non_empty_units.append(unit)

    if not non_empty_units:
        raise KaraokeError("Qwen3-ForcedAligner failed: no alignable syllables were provided.")

    input_features = feature_attention_mask = input_ids_arg = logits = None
    try:
        input_features, feature_attention_mask, num_audio_tokens = model._preprocess_audio(audio_np)
        aligner_input_text = (
            "<|audio_start|>"
            + ("<|audio_pad|>" * int(num_audio_tokens))
            + "<|audio_end|>"
            + "<timestamp><timestamp>".join(non_empty_units)
            + "<timestamp><timestamp>"
        )

        encoded = model._tokenizer.encode(aligner_input_text, return_tensors="np", add_special_tokens=False)
        input_ids_np = np.asarray(encoded, dtype=np.int64)
        if input_ids_np.ndim == 1:
            input_ids_np = input_ids_np[None, :]

        mx_mod: Any = None
        try:
            import mlx.core as mx  # type: ignore[import-not-found]

            if callable(getattr(mx, "array", None)):
                mx_mod = mx
        except Exception:
            mx_mod = None

        input_ids_arg = mx_mod.array(input_ids_np) if mx_mod is not None else input_ids_np
        logits = model(
            input_ids_arg,
            input_features=input_features,
            feature_attention_mask=feature_attention_mask,
        )
        logits_np = mlx_to_numpy_float32(logits)
    finally:
        del input_ids_arg, logits, input_features, feature_attention_mask
        reclaim_fn()

    cfg = getattr(model, "config", None)
    timestamp_token_id = int(getattr(cfg, "timestamp_token_id", QWEN3_TIMESTAMP_TOKEN_ID))
    segment_ms = float(getattr(cfg, "timestamp_segment_time", QWEN3_TIMESTAMP_SEGMENT_MS))

    ids_1d = input_ids_np[0]
    logits_2d = logits_np[0] if logits_np.ndim == 3 else logits_np
    ts_mask = ids_1d == timestamp_token_id
    ts_logits = logits_2d[ts_mask]

    expected_boundaries = 2 * len(non_empty_units)
    if ts_logits.shape[0] != expected_boundaries:
        raise KaraokeError(
            f"Qwen3-ForcedAligner expected {expected_boundaries} <timestamp> tokens, got {ts_logits.shape[0]}."
        )

    probs = _softmax_np(ts_logits.astype(np.float64))
    pred_classes = np.argmax(ts_logits, axis=-1)
    peak_probs = probs[np.arange(expected_boundaries), pred_classes]
    raw_ms = pred_classes.astype(np.float64) * segment_ms

    processor = getattr(model, "aligner_processor", None)
    if processor is not None and callable(getattr(processor, "fix_timestamp", None)):
        fixed_ms = processor.fix_timestamp(raw_ms)
    else:
        fixed_ms = _fix_monotonic_timestamps(raw_ms)

    unit_map: dict[int, tuple[float, float, float]] = {}
    for j, orig_idx in enumerate(non_empty_indices):
        s_sec = slice_start_seconds + float(fixed_ms[2 * j]) / 1000.0
        e_sec = slice_start_seconds + float(fixed_ms[2 * j + 1]) / 1000.0
        conf = float(0.5 * (peak_probs[2 * j] + peak_probs[2 * j + 1]))
        unit_map[orig_idx] = (s_sec, e_sec, max(0.0, min(1.0, conf)))

    spans: list[dict[str, Any]] = []
    prev_end = line_start
    for idx, text in enumerate(syllables):
        if idx not in unit_map:
            spans.append(
                {
                    "index": idx,
                    "text": str(text),
                    "startSeconds": round(prev_end, 4),
                    "endSeconds": round(prev_end, 4),
                    "confidence": 0.0,
                }
            )
            continue
        raw_s, raw_e, conf = unit_map[idx]
        clamped_s = min(line_end, max(prev_end, raw_s))
        clamped_e = min(line_end, max(clamped_s, raw_e))
        spans.append(
            {
                "index": idx,
                "text": str(text),
                "startSeconds": round(clamped_s, 4),
                "endSeconds": round(clamped_e, 4),
                "confidence": round(conf, 4),
            }
        )
        prev_end = clamped_e

    if not any(float(s["endSeconds"]) > float(s["startSeconds"]) for s in spans):
        raise KaraokeError(
            "Qwen3-ForcedAligner failed: could not locate any syllables inside the line's audio span."
        )
    return spans, warnings


def _mean_syllable_confidence(spans: Sequence[dict[str, Any]]) -> tuple[float, bool]:
    """Computes mean confidence across non-empty syllables and checks non-degeneracy (>= 80% positive spans)."""
    confs = [float(s["confidence"]) for s in spans if s.get("confidence") is not None and str(s.get("text") or "").strip()]
    mean_conf = float(np.mean(confs)) if confs else 0.0
    non_empty = [s for s in spans if str(s.get("text") or "").strip()]
    positive = sum(1 for s in non_empty if float(s["endSeconds"]) > float(s["startSeconds"]))
    non_degenerate = (positive / max(1, len(non_empty))) >= 0.8 if non_empty else True
    return mean_conf, non_degenerate


def _collapsed_syllables(spans: Sequence[dict[str, Any]]) -> set[int]:
    """The places of sung syllables that have no length."""
    return {
        place for place, span in enumerate(spans)
        if str(span.get("text") or "").strip() and float(span["endSeconds"]) <= float(span["startSeconds"])
    }


def detect_held_note_release(
    mono_16k: np.ndarray, slice_start_seconds: float, syllable_start_s: float, syllable_end_s: float, max_end_s: float,
) -> float:
    """22d (S-196): Where a held last note is let go, from the sound in the band of the voice.

    Steps in 20 ms frames from the aligned end until the voice is 14 dB below the peak of its syllable for two frames, or
    until something new starts. Never before the aligned end, and never after `max_end_s` or 1.2 s later.
    """
    if max_end_s - syllable_end_s < HELD_NOTE_MIN_ROOM_SECONDS - 1e-9:
        return syllable_end_s
    stride, seconds = MMS_FRAME_STRIDE_SAMPLES, MMS_FRAME_DURATION_SECONDS
    limit = min(max_end_s, syllable_end_s + HELD_NOTE_MAX_SECONDS)
    first = max(0, math.floor((syllable_start_s - slice_start_seconds) / seconds + 1e-6))
    begin = max(first + 1, math.ceil((syllable_end_s - slice_start_seconds) / seconds - 1e-6))
    stop = min(len(mono_16k) // stride, math.ceil((limit - slice_start_seconds) / seconds - 1e-6))
    if stop <= begin:
        return syllable_end_s

    window = np.hanning(stride + 2)[1:-1]
    frames = np.asarray(mono_16k[first * stride : stop * stride], dtype=np.float64).reshape(-1, stride)
    frequencies = np.fft.rfftfreq(stride, 1.0 / MMS_SAMPLE_RATE)
    band = (frequencies >= HELD_NOTE_BAND_HZ[0]) & (frequencies <= HELD_NOTE_BAND_HZ[1])
    magnitudes = np.abs(np.fft.rfft(frames * window, axis=1))[:, band]
    loudness = np.sqrt(2.0 * np.sum(magnitudes**2, axis=1) / (stride * np.sum(window**2)))
    totals = np.sum(magnitudes, axis=1)

    peak = float(np.max(loudness[: begin - first]))
    if peak < HELD_NOTE_FLOOR_RMS:
        return syllable_end_s
    threshold = peak * 10.0 ** (-HELD_NOTE_DROP_DB / 20.0)
    release = min(limit, slice_start_seconds + stop * seconds)
    quiet = 0
    for t in range(begin - first, stop - first):
        if loudness[t] < threshold:
            quiet += 1
            if quiet == 2:
                release = slice_start_seconds + (first + t - 1) * seconds
                break
            continue
        quiet = 0
        rise = float(np.sum(np.maximum(0.0, magnitudes[t] - magnitudes[t - 1])))
        if rise > HELD_NOTE_ONSET_RATIO * float(np.mean(totals[max(0, t - 3) : t])):
            release = slice_start_seconds + (first + t) * seconds
            break
    return max(syllable_end_s, min(limit, release))


def _hold_last_syllable(
    spans: list[dict[str, Any]], mono_16k: np.ndarray, slice_start_seconds: float, max_end_s: float,
) -> list[dict[str, Any]]:
    """Ends the last sung syllable where its note ends. A syllable that was cut at the edge of its cue stays as it is."""
    last = len(spans) - 1
    while last >= 0:
        span = spans[last]
        if span.get("boundaryClamped"):
            return spans
        if str(span.get("text") or "").strip() and float(span["endSeconds"]) > float(span["startSeconds"]):
            break
        last -= 1
    if last < 0:
        return spans
    end = float(spans[last]["endSeconds"])
    release = round(
        detect_held_note_release(mono_16k, slice_start_seconds, float(spans[last]["startSeconds"]), end, max_end_s), 4
    )
    if release <= end:
        return spans
    # Signs without a sound after the note have no length, and stay behind it.
    return [
        *spans[:last], dict(spans[last], endSeconds=release),
        *(dict(span, startSeconds=release, endSeconds=release) for span in spans[last + 1 :]),
    ]


def _classify_aligner_family(model_spec: str) -> str:
    lower = str(model_spec or "").strip().lower()
    if "qwen3" in lower or "qwen" in lower:
        return "qwen3"
    return "mms"


@dataclass
class _SongSound:
    raw: PreparedPCM | None
    dry: PreparedPCM | None
    saved_stem: Path | None
    warnings: list[str]


def _check_song_folders(options: dict[str, Any]) -> None:
    """The sound and the cache of the whole song or of one line have to be in a trusted folder."""
    for key in ("audioPath", "vocalCacheDir"):
        value = options.get(key)
        if value is None or value == "":
            continue
        try:
            confined_path(Path(value), trusted_roots())
        except (TypeError, ValueError) as exc:
            raise KaraokeError(f"{key} is outside the folders of the app.") from exc


def _prepare_song(
    payload: dict[str, Any], lines: list[dict[str, Any]], temp_dir: str | None,
    separator_loader: Callable[[str, Path], Any] | None, reclaim_fn: Callable[[], None],
    on_progress: Callable[[float, int, int, str], None] | None,
    on_memory: Callable[[MemoryReleaseReport], None] | None,
    *,
    whole_song: bool = False,
) -> _SongSound:
    raw_audio = str(payload.get("audioPath") or "").strip()
    if not raw_audio:
        raise KaraokeError("align_karaoke_syllables requires audioPath.")
    _check_song_folders(payload)
    roots = trusted_roots(*([Path(temp_dir)] if temp_dir else []))
    try:
        audio_path = validate_wav_input_path(Path(raw_audio), roots)
    except VocalIsolationError as exc:
        raise KaraokeError(str(exc)) from exc

    vocal_model = str(payload.get("vocalIsolationModel") or "").strip()
    if vocal_model.lower() == "off":
        vocal_model = ""
    dereverb_model = str(payload.get("dereverbModel") or "").strip() if vocal_model else ""
    compare_raw_and_dry = bool(payload.get("compareRawAndDry", False)) and bool(vocal_model)
    vocal_cache_dir = str(payload.get("vocalCacheDir") or "").strip() or None

    warnings: list[str] = []
    dry_stem_path: Path | None = None
    if vocal_model:
        target_cache = vocal_cache_dir or temp_dir
        try:
            dry_res = prepare_karaoke_dry_stem(
                audio_path,
                vocal_isolation_model=vocal_model,
                dereverb_model=dereverb_model or None,
                vocal_cache_dir=confined_directory(target_cache, roots, "vocal_isolated"),
                allowed_roots=roots,
                model_loader=separator_loader,
                reclaim_fn=reclaim_fn,
                on_memory=on_memory,
                on_progress=(
                    (lambda frac, cur, tot, msg: on_progress(0.55 * frac, cur, tot, msg))
                    if on_progress is not None
                    else None
                ),
            )
        except VocalIsolationError as exc:
            msg = str(exc)
            # 20n-QA5 (S-161): Missing vocal separator or de-reverb model degrades to raw mix with a clear warning.
            if "is not on this Mac" in msg or "SubRoformer.wav was not found" in msg:
                missing_models = [m for m in (vocal_model, dereverb_model) if m and m in msg]
                named = ", ".join(missing_models) if missing_models else (dereverb_model or vocal_model)
                warnings.append(f"{named} is not installed on this Mac; syllables were aligned on the raw mix instead.")
                dry_stem_path = None
                compare_raw_and_dry = False
            else:
                raise KaraokeError(msg) from exc
        else:
            dry_stem_path = dry_res.output_wav_path
            warnings.extend(dry_res.warnings)

    if whole_song:
        raw_start = payload.get("songStartMs")
        raw_end = payload.get("songEndMs")
        start_opt: int | None = max(0, _int(raw_start) - ALIGN_SLICE_PAD_MS) if raw_start is not None else None
        end_opt: int | None = (
            max((start_opt or 0) + 100, _int(raw_end) + ALIGN_SLICE_PAD_MS)
            if raw_end is not None and _int(raw_end) > 0
            else None
        )

        def prepare(path: Path) -> PreparedPCM:
            return prepare_pcm(path, start_ms=start_opt, end_ms=end_opt, allowed_roots=roots)
    else:
        # Prepare the extra context once, even for the first or last line of a batch.
        start = max(0, min(_int(row.get("startMs")) for row in lines) - MMS_RETRY_PAD_MS)
        end = max(_int(row.get("endMs")) for row in lines) + MMS_RETRY_PAD_MS

        def prepare(path: Path) -> PreparedPCM:
            return prepare_pcm(path, start_ms=start, end_ms=max(start + 100, end), allowed_roots=roots)

    return _SongSound(
        prepare(audio_path) if dry_stem_path is None or compare_raw_and_dry else None,
        prepare(dry_stem_path) if dry_stem_path else None,
        dry_stem_path if vocal_cache_dir else None, warnings,
    )


def _whole_song_span_ms(payload: dict[str, Any], total_ms: int) -> tuple[int, int]:
    """Resolves `[songStartMs, songEndMs]` for whole-song alignment, falling back to full clip bounds."""
    raw_start = payload.get("songStartMs")
    raw_end = payload.get("songEndMs")
    start_ms = _int(raw_start) if raw_start is not None else 0
    if raw_end is not None and _int(raw_end) > 0:
        end_ms = min(total_ms, _int(raw_end)) if total_ms > 0 else _int(raw_end)
    else:
        end_ms = total_ms
    if end_ms <= start_ms:
        raise KaraokeError("Whole-song alignment requires a song span with endMs > startMs.")
    return start_ms, end_ms


def _local_refiner_paths(spec, repo, revision, filename):
    """Check the final file too. A hub symlink may point into blobs, never outside a trusted root."""
    roots = [Path(value) for key in ("MLOS_MODELS_DIR", "HF_HUB_CACHE", "HF_HOME")
             if (value := os.environ.get(key, "").strip())]
    roots.extend(trusted_roots())
    if spec == repo:
        slug = repo.replace("/", "--")
        candidates = []
        for root in roots:
            candidates.append(root / slug / filename)
            for cache in (root, root / "hub"):
                candidates.append(cache / f"models--{slug}" / "snapshots" / revision / filename)
    else:
        path = Path(spec)
        if not path.is_absolute() or ".." in path.parts:
            raise ValueError("Invalid refiner location")
        candidates = [path if path.suffix == ".safetensors" else path / filename]
    for path in candidates:
        resolved = path.resolve()
        if not any(resolved.is_relative_to(root.resolve()) for root in roots):
            raise ValueError("Untrusted checkpoint")
        if resolved.is_file():
            yield resolved


def _project_ssl(states, pca):
    from .kugiri_refiner import SSL_LAYERS

    parts = []
    for layer in SSL_LAYERS:
        h = mlx_to_numpy_float32(states[layer][0])
        parts.append((h - pca[f"mean_{layer}"]) @ pca[f"proj_{layer}"])
    values = np.concatenate(parts, axis=1)
    if not np.isfinite(values).all():
        raise ValueError("Invalid hidden states")
    return np.clip(np.rint(values * 25 + 128), 0, 255).astype(np.uint8)


def _run_mms_encoder_log_probs(
    aligner: Any,
    audio_16k: np.ndarray,
    *,
    reclaim_fn: Callable[[], None] = reclaim_mlx_memory,
    ssl_pca: dict | None = None,
) -> np.ndarray | tuple[np.ndarray, np.ndarray | None]:
    """Keep one global CTC frame grid even when the encoder needs several windows."""
    if len(audio_16k) <= MMS_SINGLE_PASS_SAMPLES:
        return _mms_window_log_probs(aligner, audio_16k, reclaim_fn, ssl_pca)

    # The CNN needs 400 samples for a frame, but advances only 320. Partition by
    # frame starts, not by the number a bare 60-second slice would produce.
    stride = MMS_FRAME_STRIDE_SAMPLES
    core = 60 * MMS_SAMPLE_RATE // stride
    context = 10 * MMS_SAMPLE_RATE // stride
    total = feat_extract_output_length(len(audio_16k))
    pieces, projected = [], []
    for first in range(0, total, core):
        stop = min(first + core, total)
        left = max(0, first - context)
        window = audio_16k[left * stride : (stop + context) * stride]
        result = _mms_window_log_probs(aligner, window, reclaim_fn, ssl_pca)
        if ssl_pca is None:
            probs = result
        else:
            probs, ssl = result
            if ssl is not None:
                projected.append(ssl[first - left:stop - left])
        if len(probs) < stop - left:
            raise KaraokeError("MMS-300M returned too few frames for a song window.")
        pieces.append(probs[first - left : stop - left])
    logp = np.concatenate(pieces, axis=0)
    if ssl_pca is None:
        return logp
    return logp, np.concatenate(projected) if len(projected) == len(pieces) else None


def _mms_window_log_probs(
    aligner: Any, audio_16k: np.ndarray, reclaim_fn: Callable[[], None], ssl_pca: dict | None = None,
) -> np.ndarray | tuple[np.ndarray, np.ndarray | None]:
    """Runs one MMS forward pass on 16 kHz mono audio, converts to NumPy float64 log-probs, and frees MLX buffers."""
    x = np.asarray(audio_16k, dtype=np.float32)
    x_norm = (x - float(np.mean(x))) / (float(np.std(x)) + 1e-7)

    mx_mod: Any = None
    try:
        import mlx.core as mx  # type: ignore[import-not-found]

        if callable(getattr(mx, "array", None)):
            mx_mod = mx
    except Exception:
        mx_mod = None

    batch_in = logits = outputs = ssl = None
    try:
        batch_in = mx_mod.array(x_norm[None, :]) if mx_mod is not None else x_norm[None, :]
        if ssl_pca and hasattr(aligner, "wav2vec2") and hasattr(aligner, "lm_head"):
            try:
                outputs = aligner.wav2vec2(batch_in, output_hidden_states=True, return_dict=True)
            except Exception:
                outputs = None  # A backend without hidden-state support still has its normal CTC interface.
        logits = aligner.lm_head(outputs.last_hidden_state) if outputs is not None else aligner(batch_in)
        logits_np = mlx_to_numpy_float32(logits)
        if ssl_pca == {}:
            ssl = np.empty((logits_np.shape[-2], 0), dtype=np.uint8)
        elif outputs is not None:
            try:
                ssl = _project_ssl(outputs.hidden_states, ssl_pca)
                if len(ssl) != logits_np.shape[-2]:
                    ssl = None
            except Exception:
                ssl = None  # Projection failure must never invalidate usable CTC logits.
    finally:
        del batch_in, logits, outputs
        reclaim_fn()

    if logits_np.ndim == 3:
        logits_np = logits_np[0]
    logp = _log_softmax_np(logits_np.astype(np.float64))
    return logp if ssl_pca is None else (logp, ssl)


def _fit_song_line(
    raw_spans: Sequence[dict[str, Any]], syllables: Sequence[str], has_tokens: Sequence[bool], low_cs: int, high_cs: int,
) -> tuple[int, int, list[dict[str, Any]]]:
    """The start, the end and the spans of one line of a song, in order and inside `[low_cs, high_cs]`."""
    matched = [
        s for j, s in enumerate(raw_spans) if has_tokens[j] and float(s["endSeconds"]) > float(s["startSeconds"])
    ]
    if not syllables or not matched:
        raise KaraokeError("Could not locate this line's syllables in the song audio.")
    start_cs = max(low_cs, int(round(float(matched[0]["startSeconds"]) * 100.0)))
    end_cs = min(high_cs, int(round(float(matched[-1]["endSeconds"]) * 100.0)))
    if end_cs <= start_cs:
        if start_cs >= high_cs:
            raise KaraokeError("Line timing collapsed at the end of the song span.")
        end_cs = start_cs + 1

    line_end = end_cs * 10 / 1000.0
    cursor = start_cs * 10 / 1000.0
    spans: list[dict[str, Any]] = []
    for j, s in enumerate(raw_spans):
        if not has_tokens[j] or float(s["endSeconds"]) <= float(s["startSeconds"]):
            spans.append(
                {
                    **s,  # Preserve optional acoustic bounds for review.
                    "index": j,
                    "text": str(syllables[j]),
                    "startSeconds": round(cursor, 4),
                    "endSeconds": round(cursor, 4),
                    "confidence": 0.0,
                }
            )
        else:
            start = min(line_end, max(cursor, float(s["startSeconds"])))
            end = min(line_end, max(start, float(s["endSeconds"])))
            spans.append(
                {
                    "index": j,
                    "text": str(syllables[j]),
                    "startSeconds": round(start, 4),
                    "endSeconds": round(end, 4),
                    "confidence": round(float(s["confidence"]), 4),
                }
            )
            cursor = end
    return start_cs, end_cs, spans


class _KugiriStage:
    """One checkpoint per job. A failed prediction commits no changes to the lane or cue."""

    def __init__(self, spec, reclaim_fn):
        self.reclaim_fn = reclaim_fn
        self.pca = self.models = None
        self.warning = "Kugiri could not refine timing. Kept MMS-300M timings."
        try:
            from . import kugiri_refiner as kg

            pin = {key: os.environ.get("KUGIRI_" + key.upper(), value) for key, value in kg.DEFAULT_PIN.items()}
            path = kg.resolve_local_kugiri_checkpoint(spec, pin)
            self.models, self.pca, self.infer = kg.load_kugiri_checkpoint(path)
        except FileNotFoundError:
            self.warning = "Kugiri is missing. Kept MMS-300M timings."
        except Exception:
            self.warning = "Kugiri could not be verified or loaded. Kept MMS-300M timings."

    def apply(self, lines, features, bounds, *, cue=False):
        found = [line for line in lines if line.get("syllables") and not line.get("error")]
        if not found:
            return False
        try:
            updates = self._predict(found, features, bounds, cue)
        except Exception:
            for line in found:
                line["warnings"] = [*line.get("warnings", [])[:MAX_WARNINGS - 1], self.warning]
            return False
        for line, update in zip(found, updates):
            line.update(update)
        return True

    def _predict(self, lines, cut: _MMSCut | None, bounds, cue):
        if self.models is None or cut is None:
            raise ValueError("No features")
        from . import kugiri_refiner as kg

        mix, origin, stop = cut.mix, cut.origin_ms, cut.stop_ms
        if cut.ssl is None:
            raise ValueError("No hidden states")
        if isinstance(mix, Path):
            mix = prepare_pcm(mix, start_ms=origin, end_ms=stop, allowed_roots=trusted_roots())
        wav = mix.stereo(kg.SR, origin, stop).mean(axis=0, dtype=np.float32)
        song = kg.make_song(wav, cut.logp, cut.ssl, lines, origin)
        starts, ends, bad = kg.predict_as_set(self.models, song, self.infer, self.reclaim_fn)
        if not np.isfinite([starts, ends, bad]).all() or len(starts) != len(song["line"]):
            raise ValueError("Invalid timing")
        if not cue:
            # Round once on the absolute grid. A late release yields to the next
            # refined onset, including across line boundaries within this lane.
            low, high = math.ceil(bounds[0] / 10), bounds[1] // 10
            starts = np.maximum.accumulate(np.rint((starts + origin) / 10).clip(low, high)) * 10
            ends = np.rint((ends + origin) / 10).clip(low, high) * 10
            ends[:-1] = np.minimum(ends[:-1], starts[1:])
        updates = []
        unit = 0
        for line in lines:
            # Kugiri measures onset certainty even for unrelated text. Preserve
            # MMS's rejection of a weak or degenerate alignment after retiming.
            mean, non_degenerate = _mean_syllable_confidence(line["syllables"])
            if cue:
                low, high = line.get("startMs", bounds[0]), line.get("endMs", bounds[1])
                cursor = low
            spans = []
            for span in line["syllables"]:
                if cue:
                    start = min(high, max(cursor, origin + round(float(starts[unit]))))
                    end = min(high, max(start, origin + round(float(ends[unit]))))
                else:
                    start = int(starts[unit])
                    end = max(start, int(ends[unit]))
                confidence = float(np.clip(1 - bad[unit], 0, 1))
                if not non_degenerate:
                    confidence = 0.0
                elif mean < MMS_CONFIDENCE_FLOOR:
                    confidence = min(confidence, span["confidence"])
                spans.append(dict(span, startSeconds=start / 1000, endSeconds=end / 1000, confidence=confidence))
                cursor = end
                unit += 1
            first = round(spans[0]["startSeconds"] * 1000)
            if cursor <= first:
                if cue:
                    # A prediction outside one cue must not discard its neighbors.
                    updates.append({})
                    continue
                raise ValueError("Collapsed line")
            start_ms, end_ms = (low, high) if cue else (first, cursor)
            updates.append(dict(syllables=spans, refinedByKugiri=True, startMs=start_ms, endMs=end_ms))
        return updates

    def cue_cut(self, sound, path, rows, loaded):
        """Keep Stage A line-local. Share one extra encoder grid for the full mix."""
        start = min(_int(row["startMs"]) for row in rows)
        end = max(_int(row["endMs"]) for row in rows)
        mix = sound.raw or Path(path)
        try:
            audio, origin = _read_audio_16k_mono_slice(
                mix, start_ms=start, end_ms=end, allowed_roots=trusted_roots())
            cut = _MMSCut(mix, round(origin * 1000), end + ALIGN_SLICE_PAD_MS, self.pca)
            cut.encode(loaded[0] if isinstance(loaded, tuple) else loaded, audio, self.reclaim_fn)
            return cut
        except Exception:
            return None  # apply() issues the same private-data-safe warning as for a missing projection.

    def finish_cues(self, entries, cut):
        # Predict in song order and publish in request order. Cue bounds may overlap.
        lines = []
        for options, result in entries:
            if not result.get("error"):
                result.update(startMs=_int(options["startMs"]), endMs=_int(options["endMs"]))
                lines.append(result)
        ordered = sorted(lines, key=lambda line: line["startMs"])
        self.apply(ordered, cut, (0, 0), cue=True)
        for line in lines:
            local = line.pop("_kugiri", None)
            if not line.get("refinedByKugiri"):
                line.pop("startMs")
                end = line.pop("endMs")
                if local and local.hold_audio is not None:
                    line["syllables"] = _hold_last_syllable(
                        line["syllables"], local.hold_audio, local.origin_ms / 1000, end / 1000)

    def finish_cue(self, result, options):
        self.finish_cues([(options, result)], result.get("_kugiri"))


def _align_whole_song_mms(
    payload: dict[str, Any],
    rows: list[dict[str, Any]],
    sound: _SongSound,
    model_spec: str,
    loaded: Any,
    reclaim_fn: Callable[[], None],
    stage: _KugiriStage | None = None,
) -> list[dict[str, Any]]:
    """22e (S-197): Aligns every vocal lane of the song on its own, and gives the lines back in the order of `rows`.

    Lines of one lane never overlap, but two singers may sing at the same time. All lanes share the sound, the aligner and
    what its encoder made of the whole song. A song with one lane is aligned as before.
    """
    lanes: dict[str, list[int]] = {}
    for place, row in enumerate(rows):
        lanes.setdefault(str(row.get("lane") or "").strip(), []).append(place)
    log_probs: dict[str, tuple] = {}
    if len(lanes) < 2:
        return _align_song_lane_mms(payload, rows, sound, model_spec, loaded, reclaim_fn, log_probs, stage)

    results: list[dict[str, Any]] = [{} for _ in rows]
    failures: list[KaraokeError] = []
    for places in lanes.values():
        try:
            found = _align_song_lane_mms(
                payload, [rows[place] for place in places], sound, model_spec, loaded, reclaim_fn, log_probs, stage
            )
        except KaraokeError as exc:
            # A lane that cannot be aligned, such as one without any words, takes no other singer with it.
            failures.append(exc)
            found = [
                dict(model=model_spec, syllables=[], warnings=sound.warnings[:MAX_WARNINGS], error=str(exc)) for _ in places
            ]
        for place, result in zip(places, found):
            results[place] = result
    if len(failures) == len(lanes):
        raise failures[0]
    return results


def _align_song_lane_mms(
    payload: dict[str, Any],
    rows: list[dict[str, Any]],
    sound: _SongSound,
    model_spec: str,
    loaded: Any,
    reclaim_fn: Callable[[], None],
    song_log_probs: dict[str, tuple],
    stage: _KugiriStage | None = None,
) -> list[dict[str, Any]]:
    """21q (S-181): Whole-song MMS CTC forced alignment for unlinked pasted lyrics without real cue times.

    Joins all lines' syllables in sequence across `[songStartMs, songEndMs]` (falling back to full clip bounds
    when unset), runs the MMS encoder and one global CTC Viterbi alignment, and derives monotonic,
    non-overlapping per-line `startMs`, `endMs`, and syllable spans. 22d (S-196): each line is then aligned once more on
    its own sound, inside the bounds that its neighbors leave. `song_log_probs` keeps the global pass over each sound for the
    next lane.
    """
    if isinstance(loaded, tuple) and len(loaded) == 3:
        aligner, vocab, blank_id = loaded
    else:
        aligner, vocab, blank_id = loaded, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID

    split_morae = True if payload.get("splitMorae") is None else bool(payload.get("splitMorae"))
    raw, dry = sound.raw, sound.dry
    compare_raw_and_dry = raw is not None and dry is not None
    base_warnings = sound.warnings.copy()

    # Prepare per-line syllable lists and global flattened token sequences once.
    all_syllables: list[str] = []
    all_token_lists: list[list[int]] = []
    row_meta: list[tuple[list[str], int, int, list[bool]]] = []
    for row in rows:
        raw_syllables = row.get("syllables")
        if raw_syllables is not None and (
            not isinstance(raw_syllables, list) or not all(isinstance(s, str) for s in raw_syllables)
        ):
            raise KaraokeError("Expected a list of syllables.")
        if isinstance(raw_syllables, list) and raw_syllables:
            syls = [str(s) for s in raw_syllables]
        else:
            syls = split_japanese_morae_for_alignment(str(row.get("text") or ""), split_morae=split_morae)
        sl_start = len(all_syllables)
        has_tokens: list[bool] = []
        for syl in syls:
            toks = syllable_to_mms_tokens(syl, vocab, split_morae=split_morae)
            all_syllables.append(syl)
            all_token_lists.append(toks)
            has_tokens.append(bool(toks))
        row_meta.append((syls, sl_start, len(all_syllables), has_tokens))

    if not any(all_token_lists):
        raise KaraokeError(
            "MMS-300M whole-song alignment failed: no alignable Romaji or Japanese kana characters were found."
        )

    def _align_source(source_wav: PreparedPCM, name: str) -> tuple[list[dict[str, Any]], list[str], float, bool]:
        span_start_ms, span_end_ms = _whole_song_span_ms(payload, source_wav.total_ms)
        mono_16k, slice_start_s = _read_audio_16k_mono_slice(
            source_wav,
            start_ms=span_start_ms,
            end_ms=span_end_ms,
            pad_ms=ALIGN_SLICE_PAD_MS,
        )
        span_start_s = span_start_ms / 1000.0
        actual_clip_end_s = slice_start_s + len(mono_16k) / float(MMS_SAMPLE_RATE)
        span_end_s = min(span_end_ms / 1000.0, actual_clip_end_s)
        if span_end_s <= span_start_s:
            raise KaraokeError("Audio slice is empty for the requested whole-song span.")

        if name not in song_log_probs:
            features = None
            if stage is not None and stage.pca is not None:
                features = _MMSCut(raw or Path(payload["audioPath"]), round(slice_start_s * 1000),
                                   span_end_ms + ALIGN_SLICE_PAD_MS, stage.pca)
                log_probs = features.encode(aligner, mono_16k, reclaim_fn)
            else:
                log_probs = _run_mms_encoder_log_probs(aligner, mono_16k, reclaim_fn=reclaim_fn)
            song_log_probs[name] = log_probs, features
        log_probs, _ = song_log_probs[name]
        global_spans, ctc_warnings = ctc_forced_align_syllables(
            log_probs,
            all_syllables,
            all_token_lists,
            slice_start_seconds=slice_start_s,
            line_start_seconds=span_start_s,
            line_end_seconds=span_end_s,
            blank_id=blank_id,
            frame_stride_seconds=MMS_FRAME_DURATION_SECONDS,
        )
        mean_conf, non_degenerate = _mean_syllable_confidence(global_spans)

        # Slice global monotonic spans into non-overlapping per-line bounds & spans.
        prev_end_cs = int(round(span_start_s * 100.0))
        corridor = (prev_end_cs, int(round(span_end_s * 100.0)))
        per_line: list[dict[str, Any]] = []
        for syls, sl_start, sl_end, has_tokens in row_meta:
            entry: dict[str, Any] = {
                "model": model_spec, "syllables": [], "warnings": (base_warnings + ctc_warnings)[:MAX_WARNINGS],
            }
            try:
                start_cs, prev_end_cs, spans = _fit_song_line(
                    global_spans[sl_start:sl_end], syls, has_tokens, prev_end_cs, corridor[1]
                )
                entry.update(startMs=start_cs * 10, endMs=prev_end_cs * 10, syllables=spans)
            except KaraokeError as exc:
                entry["error"] = str(exc)
            per_line.append(entry)
        return per_line, corridor, mean_conf, non_degenerate

    def _corridors(lines: list[dict[str, Any]], bounds: tuple[int, int]):
        """Each line that was found, with the end of the line before it and the start of the next one."""
        found = [(line, meta) for line, meta in zip(lines, row_meta) if "error" not in line]
        for place, (line, meta) in enumerate(found):
            low = found[place - 1][0]["endMs"] // 10 if place else bounds[0]
            high = found[place + 1][0]["startMs"] // 10 if place + 1 < len(found) else bounds[1]
            yield line, meta, low, high

    def _refine_lines(source_wav: PreparedPCM, lines: list[dict[str, Any]], bounds: tuple[int, int]) -> None:
        """22d (S-196): Aligns each line again on its own sound, and keeps what is better. No line leaves its corridor."""
        for line, (syls, _, _, has_tokens), low, high in _corridors(lines, bounds):
            # One line over most of a song would need a forward pass that the global one had to divide.
            if (line["endMs"] - line["startMs"] + 2 * ALIGN_SLICE_PAD_MS) * MMS_SAMPLE_RATE // 1000 > MMS_SINGLE_PASS_SAMPLES:
                continue
            failed = False
            try:
                mono_16k, slice_start_s = _read_audio_16k_mono_slice(
                    source_wav, start_ms=line["startMs"], end_ms=line["endMs"], pad_ms=ALIGN_SLICE_PAD_MS
                )
                local, _ = align_slice_with_mms(
                    aligner, mono_16k, syls, vocab=vocab, blank_id=blank_id, split_morae=split_morae,
                    slice_start_seconds=slice_start_s, line_start_seconds=low / 100.0, line_end_seconds=high / 100.0,
                    reclaim_fn=reclaim_fn,
                )
                start_cs, end_cs, spans = _fit_song_line(local, syls, has_tokens, low, high)
            except Exception:
                failed = True  # The global result is still good.
            if failed:
                # Until here the exception itself held on to the tensors of the line that failed.
                reclaim_fn()
                continue
            confidence, _ = _mean_syllable_confidence(spans)
            known, _ = _mean_syllable_confidence(line["syllables"])
            fewer = len(_collapsed_syllables(line["syllables"])) - len(_collapsed_syllables(spans))
            if (fewer > 0 and confidence >= MMS_CONFIDENCE_FLOOR) or (fewer == 0 and confidence > known):
                line.update(startMs=start_cs * 10, endMs=end_cs * 10, syllables=spans)

    def _hold_last_notes(source_wav: PreparedPCM, lines: list[dict[str, Any]], bounds: tuple[int, int]) -> None:
        for line, _, _, high in _corridors(lines, bounds):
            end_ms = min(high * 10, line["endMs"] + int(HELD_NOTE_MAX_SECONDS * 1000))
            mono_16k, slice_start_s = _read_audio_16k_mono_slice(source_wav, start_ms=line["startMs"], end_ms=end_ms)
            spans = _hold_last_syllable(line["syllables"], mono_16k, slice_start_s, high / 100.0)
            if spans is not line["syllables"]:
                end_cs = min(high, math.ceil(float(spans[-1]["endSeconds"]) * 100.0 - 1e-6))
                line.update(endMs=max(line["endMs"], end_cs * 10), syllables=spans)

    raw_conf: float | None = None
    dry_conf: float | None = None
    if dry is None:
        chosen_lines, bounds, raw_conf, _ = _align_source(raw, "raw")
        selected_source = "raw"
    elif not compare_raw_and_dry:
        chosen_lines, bounds, dry_conf, _ = _align_source(dry, "dry")
        selected_source = "dry"
    else:
        raw_lines, raw_bounds, raw_conf, raw_ok = _align_source(raw, "raw")
        reclaim_fn()
        dry_lines, dry_bounds, dry_conf, dry_ok = _align_source(dry, "dry")
        if raw_ok != dry_ok:
            pick_dry = dry_ok
        elif abs(dry_conf - raw_conf) < COMPARE_TIE_EPSILON:
            pick_dry = False  # Near-tie: MMS-300M favors raw mix.
        else:
            pick_dry = dry_conf > raw_conf
        chosen_lines, bounds = (dry_lines, dry_bounds) if pick_dry else (raw_lines, raw_bounds)
        selected_source = "dry" if pick_dry else "raw"

    chosen_source = dry if selected_source == "dry" else raw
    _refine_lines(chosen_source, chosen_lines, bounds)
    refined = stage is not None and stage.apply(
        chosen_lines, song_log_probs[selected_source][1], (bounds[0] * 10, bounds[1] * 10)
    )
    if not refined and payload.get("detectHeldNotes") is True:
        _hold_last_notes(chosen_source, chosen_lines, bounds)

    out: list[dict[str, Any]] = []
    for entry in chosen_lines:
        item = dict(entry)
        item["selectedSource"] = selected_source
        if raw_conf is not None:
            item["rawConfidence"] = round(raw_conf, 4)
        if dry_conf is not None:
            item["dryConfidence"] = round(dry_conf, 4)
        if sound.saved_stem is not None:
            item["dryStemPath"] = str(sound.saved_stem)
        out.append(item)
    return out


def _align_line(
    payload: dict[str, Any], sound: _SongSound, model_spec: str, loaded: Any,
    reclaim_fn: Callable[[], None], on_progress: Callable[[float, int, int, str], None] | None,
    stage: _KugiriStage | None = None, *, shared_cut: bool = False,
) -> dict[str, Any]:
    aligner_family = _classify_aligner_family(model_spec)
    if aligner_family == "mms" and isinstance(loaded, tuple) and len(loaded) == 3:
        aligner, vocab, blank_id = loaded
    else:
        aligner, vocab, blank_id = loaded, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID
    raw, dry = sound.raw, sound.dry
    compare_raw_and_dry = raw is not None and dry is not None
    warnings = sound.warnings.copy()
    start_ms = _int(payload.get("startMs"))
    end_ms = _int(payload.get("endMs"))
    if end_ms <= start_ms:
        raise KaraokeError("align_karaoke_syllables requires endMs > startMs.")

    text = str(payload.get("text") or "")
    split_morae = True if payload.get("splitMorae") is None else bool(payload.get("splitMorae"))
    raw_syllables = payload.get("syllables")
    if raw_syllables is not None and (not isinstance(raw_syllables, list) or
                                      not all(isinstance(s, str) for s in raw_syllables)):
        raise KaraokeError("Expected a list of syllables.")
    if isinstance(raw_syllables, list) and raw_syllables:
        syllables = [str(s) for s in raw_syllables]
    else:
        syllables = split_japanese_morae_for_alignment(text, split_morae=split_morae)
    if not syllables:
        raise KaraokeError("align_karaoke_syllables requires at least one syllable or lyric text.")

    line_start_s = start_ms / 1000.0
    line_end_s = end_ms / 1000.0

    def _align_slice(source_wav: PreparedPCM, pad_ms: int) -> tuple[list[dict[str, Any]], list[str], _MMSCut | None]:
        cut = None
        mono_16k, slice_start_s = _read_audio_16k_mono_slice(
            source_wav,
            start_ms=start_ms,
            end_ms=end_ms,
            pad_ms=pad_ms,
        )
        if aligner_family == "qwen3":
            spans, notes = align_slice_with_qwen3(
                aligner,
                mono_16k,
                syllables,
                slice_start_seconds=slice_start_s,
                line_start_seconds=line_start_s,
                line_end_seconds=line_end_s,
                language=str(payload.get("language") or "") or None,
                reclaim_fn=reclaim_fn,
            )
        else:
            if stage and stage.pca is not None:
                cut = _MMSCut(raw or Path(payload["audioPath"]), round(slice_start_s * 1000), end_ms + pad_ms, stage.pca)
                if payload.get("detectHeldNotes") is True:
                    cut.hold_audio = mono_16k
            spans, notes = align_slice_with_mms(
                aligner,
                mono_16k,
                syllables,
                vocab=vocab,
                blank_id=blank_id,
                split_morae=split_morae,
                slice_start_seconds=slice_start_s,
                line_start_seconds=line_start_s,
                line_end_seconds=line_end_s,
                reclaim_fn=reclaim_fn,
                **({"cut": cut} if cut is not None and not shared_cut else {}),
            )
        if cut is None and payload.get("detectHeldNotes") is True:
            spans = _hold_last_syllable(spans, mono_16k, slice_start_s, line_end_s)
        return spans, notes, cut

    def _align_one(source_wav: PreparedPCM) -> tuple[list[dict[str, Any]], list[str], _MMSCut | None]:
        primary = _align_slice(source_wav, ALIGN_SLICE_PAD_MS)
        if aligner_family != "mms" or end_ms - start_ms >= MMS_SHORT_LINE_MS:
            return primary
        confidence, _ = _mean_syllable_confidence(primary[0])
        if confidence >= MMS_CONFIDENCE_FLOOR:
            return primary
        # One more per-line pass on the same source, with a different frame origin.
        # Never widen the cue or accept a path collapsed against either boundary.
        try:
            retry = _align_slice(source_wav, MMS_RETRY_PAD_MS)
        except KaraokeError:
            return primary
        score, _ = _mean_syllable_confidence(retry[0])
        if score >= MMS_CONFIDENCE_FLOOR and all(s["endSeconds"] > s["startSeconds"] for s in retry[0]):
            return retry
        return primary

    raw_conf: float | None = None
    dry_conf: float | None = None

    if dry is None:
        if on_progress is not None:
            on_progress(0.75, 1, 2, "Aligning syllables on raw mix…")
        chosen_spans, pass_warnings, chosen_cut = _align_one(raw)
        raw_conf, _ = _mean_syllable_confidence(chosen_spans)
        selected_source = "raw"
        warnings.extend(pass_warnings)
    elif not compare_raw_and_dry:
        if on_progress is not None:
            on_progress(0.75, 1, 2, "Aligning syllables on isolated vocal stem…")
        chosen_spans, pass_warnings, chosen_cut = _align_one(dry)
        dry_conf, _ = _mean_syllable_confidence(chosen_spans)
        selected_source = "dry"
        warnings.extend(pass_warnings)
    else:
        if on_progress is not None:
            on_progress(0.70, 1, 3, "Aligning raw mix for raw-vs-dry comparison…")
        raw_spans, raw_warnings, raw_cut = _align_one(raw)
        raw_conf, raw_ok = _mean_syllable_confidence(raw_spans)
        reclaim_fn()

        if on_progress is not None:
            on_progress(0.85, 2, 3, "Aligning isolated dry vocal stem for comparison…")
        dry_spans, dry_warnings, dry_cut = _align_one(dry)
        dry_conf, dry_ok = _mean_syllable_confidence(dry_spans)

        if raw_ok != dry_ok:
            pick_dry = dry_ok
        elif abs(dry_conf - raw_conf) < COMPARE_TIE_EPSILON:
            # Near-tie: MMS-300M favors raw mix; Qwen3 favors dry vocals.
            pick_dry = aligner_family == "qwen3"
        else:
            pick_dry = dry_conf > raw_conf

        if pick_dry:
            chosen_spans, chosen_cut = dry_spans, dry_cut
            selected_source = "dry"
            warnings.extend(dry_warnings)
        else:
            chosen_spans, chosen_cut = raw_spans, raw_cut
            selected_source = "raw"
            warnings.extend(raw_warnings)
    if on_progress is not None:
        on_progress(1.0, 2, 2, f"Aligned {len(chosen_spans)} karaoke syllables ({selected_source}).")

    result: dict[str, Any] = {
        "model": model_spec,
        "syllables": chosen_spans,
        "warnings": warnings[:MAX_WARNINGS],
        "selectedSource": selected_source,
    }
    if chosen_cut is not None:
        result["_kugiri"] = chosen_cut
    if raw_conf is not None:
        result["rawConfidence"] = round(raw_conf, 4)
    if dry_conf is not None:
        result["dryConfidence"] = round(dry_conf, 4)
    if sound.saved_stem is not None:
        result["dryStemPath"] = str(sound.saved_stem)
    return result


@dataclass
class _WeakLine:
    row: dict[str, Any]
    options: dict[str, Any]
    spec: str
    path: str
    raw: dict[str, Any]
    dry: PreparedPCM | None = None
    notes: list[str] = field(default_factory=list)


def _is_weak(result: dict[str, Any]) -> bool:
    return (
        bool(result.get("error"))
        or _mean_syllable_confidence(result["syllables"])[0] < WEAK_LINE_CONFIDENCE
        or bool(_collapsed_syllables(result["syllables"]))
    )


def _dry_is_better(raw: dict[str, Any], dry: dict[str, Any]) -> bool:
    if dry.get("error"):
        return False
    if raw.get("error"):
        return True
    raw_gone, dry_gone = _collapsed_syllables(raw["syllables"]), _collapsed_syllables(dry["syllables"])
    raw_confidence, _ = _mean_syllable_confidence(raw["syllables"])
    dry_confidence, _ = _mean_syllable_confidence(dry["syllables"])
    if len(dry_gone) < len(raw_gone) and dry_confidence >= MMS_CONFIDENCE_FLOOR:
        return True
    return dry_gone <= raw_gone and dry_confidence > raw_confidence


def _load_separator(kind: str, model_dir: Path) -> Any:
    if kind == "mel_roformer":
        return load_mel_roformer_model(model_dir)
    try:
        return load_bs_roformer(model_dir, strict=True)
    except BSRoFormerError as exc:
        raise VocalIsolationError(str(exc)) from exc


def _isolate_weak_lines(
    weak: list[_WeakLine], model: str, sounds: dict[str, _SongSound],
    separator_loader: Callable[[str, Path], Any] | None, reclaim_fn: Callable[[], None],
    on_message: Callable[[str], None], on_memory: Callable[[MemoryReleaseReport], None] | None,
) -> None:
    """Takes the voice out of the sound around the weak lines only, with one load of the separator."""
    windows: list[tuple[str, int, int, list[_WeakLine]]] = []
    for line in sorted(weak, key=lambda line: (line.path, _int(line.row.get("startMs")))):
        # As wide as the widest slice that `_align_line` reads.
        start = max(0, _int(line.row.get("startMs")) - MMS_RETRY_PAD_MS)
        end = _int(line.row.get("endMs")) + MMS_RETRY_PAD_MS
        if windows and windows[-1][0] == line.path and start - windows[-1][2] <= RETRY_WINDOW_GAP_MS:
            path, first, last, members = windows[-1]
            windows[-1] = (path, first, max(last, end), [*members, line])
        else:
            windows.append((line.path, start, end, [line]))

    separator: Any = None

    def load_once(kind: str, model_dir: Path) -> Any:
        nonlocal separator
        if separator is None:
            separator = (separator_loader or _load_separator)(kind, model_dir)
        return separator

    try:
        with tempfile.TemporaryDirectory(prefix="mlos-karaoke-retry-") as temp:
            roots = trusted_roots(Path(temp))
            for number, (path, start, end, members) in enumerate(windows, 1):
                on_message(f"Isolating vocals for weak lines ({number} of {len(windows)})…")
                problem = ""
                try:
                    raw = sounds[path].raw
                    folder = confined_directory(Path(temp) / str(number), roots, "vocal_isolated")
                    cut = write_wav_stereo_pcm16(folder / "cut.wav", raw.stereo(MLX_STEREO_SAMPLE_RATE, start, end))
                    stem = prepare_karaoke_dry_stem(
                        cut, vocal_isolation_model=model, vocal_cache_dir=folder, allowed_roots=roots,
                        model_loader=load_once, reclaim_fn=reclaim_fn, on_memory=on_memory,
                    )
                    voice = prepare_pcm(stem.output_wav_path, allowed_roots=roots)
                    # The cut starts later than the song, and lines keep the time of the song.
                    voice = PreparedPCM(voice.samples, voice.rate, round((start / 1000.0) * voice.rate), raw.total_ms)
                    for line in members:
                        line.dry = voice
                except Exception as exc:
                    problem = redact(exc)
                if problem:
                    # Until here the exception itself held on to the tensors of the window that failed.
                    reclaim_fn()
                    for line in members:
                        line.notes.append(
                            f"Weak lines could not be retried on isolated vocals; syllables were aligned on the raw mix instead. {problem}"
                        )
    finally:
        loaded = separator is not None
        separator = None
        if loaded:
            report = release_accelerator_memory("karaoke_weak_line_isolation")
            if on_memory:
                on_memory(report)


def _finish_weak_line(line: _WeakLine, dry: dict[str, Any] | None) -> dict[str, Any]:
    """The better one of the two results, with what both of them scored."""
    pick_dry = dry is not None and _dry_is_better(line.raw, dry)
    result = dict(dry if pick_dry else line.raw)
    result["selectedSource"] = "dry" if pick_dry else "raw"
    result["rawConfidence"] = round(_mean_syllable_confidence(line.raw["syllables"])[0], 4)
    if dry is not None:
        result["dryConfidence"] = round(_mean_syllable_confidence(dry["syllables"])[0], 4)
    if line.notes:
        result["warnings"] = [*(result.get("warnings") or []), *line.notes][:MAX_WARNINGS]
    return result


def _supports_kugiri(spec: str) -> bool:
    name = spec.strip().lower()
    return name == "mms" or ("mms-300m" in name and _classify_aligner_family(name) == "mms")


def run_align_karaoke_syllables(
    payload: dict[str, Any],
    *,
    separator_loader: Callable[[str, Path], Any] | None = None,
    aligner_loader: Callable[[str, str], Any] | None = None,
    reclaim_fn: Callable[[], None] = reclaim_mlx_memory,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_line: Callable[[dict[str, Any], int, int], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
) -> dict[str, Any]:
    """Prepare each cut once, then stream independent lines in model order (or one whole-song MMS pass)."""
    stage = None
    model = payload.get("kugiriRefinerModel")
    try:
        if model:
            rows = [payload] if payload.get("wholeSong") else payload.get("lines") or [payload]
            if any(_supports_kugiri(row.get("model") or payload.get("model") or MMS_KARAOKE_JA_REPO) for row in rows):
                stage = _KugiriStage(model, reclaim_fn)
        return _run_syllable_job(payload, separator_loader, aligner_loader, reclaim_fn, on_progress, on_line, on_memory, stage)
    finally:
        if stage is not None:
            stage.models = stage.pca = None
            report = release_accelerator_memory("karaoke_kugiri_refiner")
            if on_memory:
                on_memory(report)


def _run_syllable_job(payload, separator_loader, aligner_loader, reclaim_fn, on_progress, on_line, on_memory, stage):
    batch = payload.get("lines") is not None
    whole_song = bool(payload.get("wholeSong", False))
    rows = payload["lines"] if batch else [payload]
    if not rows:
        raise KaraokeError("Expected at least one line.")
    progress = None if batch else on_progress
    done = 0
    collected: list[dict[str, Any]] = []

    def publish(row: dict[str, Any], result: dict[str, Any]) -> None:
        nonlocal done
        done += 1
        reply = dict(result, id=row["id"])
        if on_line:
            on_line(reply, done, len(rows))
        else:
            collected.append(reply)

    if whole_song:
        if not batch:
            raise KaraokeError("Whole-song alignment requires a non-empty list of lines.")
        spec = str(payload.get("model") or MMS_KARAOKE_JA_REPO).strip() or MMS_KARAOKE_JA_REPO
        family = _classify_aligner_family(spec)
        if family != "mms":
            raise KaraokeError("Whole-song alignment requires an MMS forced aligner.")
        path = str(payload.get("audioPath") or "").strip()
        if not path:
            raise KaraokeError("align_karaoke_syllables requires audioPath.")
        for row in rows:
            _check_song_folders(row)
        options = dict(payload, audioPath=path)
        if "vocalCacheDir" in rows[0]:
            options["vocalCacheDir"] = rows[0]["vocalCacheDir"]
        needs_temp = bool(options.get("vocalIsolationModel")) and not options.get("vocalCacheDir")
        with (tempfile.TemporaryDirectory(prefix="mlos-karaoke-dry-") if needs_temp else nullcontext()) as temp:
            sound = _prepare_song(
                options, rows, temp, separator_loader, reclaim_fn,
                (lambda _frac, cur, tot, msg: on_progress(0.0, cur, tot, msg)) if on_progress else None,
                on_memory, whole_song=True,
            )
        if on_progress:
            on_progress(0.0, 0, len(rows), "Loading MMS forced aligner…")
        loaded = None
        try:
            if aligner_loader:
                loaded = aligner_loader(family, spec)
            else:
                loaded = load_mms_aligner_model(spec)
            if on_progress:
                on_progress(0.0, 0, len(rows), f"Aligning {len(rows)} unlinked lines across song…")
            line_results = _align_whole_song_mms(options, rows, sound, spec, loaded, reclaim_fn, stage)
            for row, result in zip(rows, line_results):
                publish(row, result)
        finally:
            del loaded
            report = release_accelerator_memory("karaoke_forced_align")
            if on_memory:
                on_memory(report)
        summary: dict[str, Any] = dict(model=spec, syllables=[])
        if collected:
            summary["lines"] = collected
        return summary

    cuts: dict[str, list[dict]] = {}
    groups: dict[str, list[dict]] = {}
    for row in rows:
        path = row.get("audioPath") or payload.get("audioPath")
        if batch and (not isinstance(path, str)
                      or any(isinstance(row.get(key), bool) or not isinstance(row.get(key), (float, int))
                             for key in ("startMs", "endMs"))
                      or _int(row["endMs"]) <= _int(row["startMs"])):
            publish(row, dict(model="", syllables=[], error="Expected audio and a line end after its start."))
            continue
        try:
            _check_song_folders(row)
        except KaraokeError as exc:
            if not batch:
                raise
            publish(row, dict(model="", syllables=[], error=str(exc)))
            continue
        spec = str(row.get("model") or payload.get("model") or MMS_KARAOKE_JA_REPO).strip()
        cuts.setdefault(path, []).append(row)
        groups.setdefault(spec or MMS_KARAOKE_JA_REPO, []).append(row)

    sounds: dict[str, _SongSound] = {}
    errors: dict[str, str] = {}
    weak: list[_WeakLine] = []
    retry_model = ""
    if (payload.get("retryWeakLinesOnVocals") is True
            and str(payload.get("vocalIsolationModel") or "").strip().lower() in ("", "off")):
        retry_model = str(payload.get("retryVocalIsolationModel") or "").strip()

    def load_aligner(family: str, spec: str) -> Any:
        if aligner_loader:
            return aligner_loader(family, spec)
        return load_qwen3_aligner_model(spec) if family == "qwen3" else load_mms_aligner_model(spec)

    for path, lines in cuts.items():
        options = dict(payload, audioPath=path)
        if "vocalCacheDir" in lines[0]:
            options["vocalCacheDir"] = lines[0]["vocalCacheDir"]
        try:
            needs_temp = options.get("vocalIsolationModel") and not options.get("vocalCacheDir")
            with (tempfile.TemporaryDirectory(prefix="mlos-karaoke-dry-") if needs_temp else nullcontext()) as temp:
                sounds[path] = _prepare_song(options, lines, temp, separator_loader, reclaim_fn, progress, on_memory)
        except Exception as exc:
            if not batch:
                raise
            errors[path] = redact(exc)

    pending = {}
    features = {}
    for spec, lines in groups.items():
        family = _classify_aligner_family(spec)
        if progress:
            progress(0.60, 0, 2, f"Loading {family.upper()} forced aligner…")
        loaded = None
        try:
            try:
                loaded = load_aligner(family, spec)
            except Exception as exc:
                if not batch:
                    raise
                for row in lines:
                    publish(row, dict(model=spec, syllables=[], error=redact(exc)))
                continue
            refiner = stage if stage and _supports_kugiri(spec) else None
            by_path = {}
            if batch and refiner and refiner.pca is not None:
                for row in lines:
                    path = row.get("audioPath") or payload.get("audioPath")
                    by_path.setdefault(path, []).append(row)
                for path, members in by_path.items():
                    if len(members) > 1 and path in sounds:
                        pending[spec, path] = []
            for row in lines:
                path = row.get("audioPath") or payload.get("audioPath")
                shared = (spec, path) in pending
                options = dict(
                    row, audioPath=path, language=payload.get("language"), splitMorae=payload.get("splitMorae"),
                    detectHeldNotes=payload.get("detectHeldNotes"),
                )
                try:
                    if path in errors:
                        raise KaraokeError(errors[path])
                    result = _align_line(options, sounds[path], spec, loaded, reclaim_fn, progress, refiner,
                                         shared_cut=shared)
                except Exception as exc:
                    if not batch and not retry_model:
                        raise
                    result = dict(model=spec, syllables=[], error=redact(exc))
                if result.get("error"):
                    # Until here the exception itself held on to the tensors of the line that failed.
                    reclaim_fn()
                if shared:
                    pending[spec, path].append((options, result))
                if retry_model and path in sounds and _is_weak(result):
                    weak.append(_WeakLine(row, options, spec, path, result))
                    continue
                if shared:
                    continue
                if refiner:
                    refiner.finish_cue(result, options)
                if not batch:
                    return result
                publish(row, result)
            for path, members in by_path.items():
                if (spec, path) in pending:
                    features[spec, path] = refiner.cue_cut(sounds[path], path, members, loaded)
        finally:
            del loaded
            report = release_accelerator_memory("karaoke_forced_align")
            if on_memory:
                on_memory(report)

    # 22d (S-196): The 2nd pass. Without a weak line, neither the separator nor the aligner is loaded again.
    def tell(message: str) -> None:
        if on_progress:
            on_progress(done / len(rows), done, len(rows), message)

    if weak:
        _isolate_weak_lines(weak, retry_model, sounds, separator_loader, reclaim_fn, tell, on_memory)
    for spec in dict.fromkeys(line.spec for line in weak):
        lines = [line for line in weak if line.spec == spec]
        loaded = None
        try:
            if any(line.dry is not None for line in lines):
                tell("Aligning weak lines on isolated vocals…")
                problem = ""
                try:
                    loaded = load_aligner(_classify_aligner_family(spec), spec)
                except Exception as exc:
                    problem = redact(exc)
                if problem:
                    for line in lines:
                        line.dry = None
                        line.notes.append(f"Weak lines could not be retried on isolated vocals. {problem}")
            refiner = stage if stage and _supports_kugiri(spec) else None
            for line in lines:
                dry = None
                shared = (spec, line.path) in pending
                if line.dry is not None:
                    try:
                        dry = _align_line(
                            line.options, _SongSound(None, line.dry, None, []), spec, loaded, reclaim_fn, None, refiner,
                            shared_cut=shared,
                        )
                    except Exception as exc:
                        dry = dict(model=spec, syllables=[], error=redact(exc))
                    if dry.get("error"):
                        reclaim_fn()
                    line.dry = None
                result = _finish_weak_line(line, dry)
                if shared:
                    # Replace the pending Stage A row in place after source selection.
                    line.raw.clear()
                    line.raw.update(result)
                    continue
                if refiner:
                    refiner.finish_cue(result, line.options)
                    line.raw.pop("_kugiri", None)
                if not batch:
                    if result.get("error"):
                        raise KaraokeError(result["error"])
                    return result
                publish(line.row, result)
        finally:
            if loaded is not None:
                del loaded
                report = release_accelerator_memory("karaoke_forced_align")
                if on_memory:
                    on_memory(report)

    for key, entries in pending.items():
        stage.finish_cues(entries, features.pop(key))
        for options, result in entries:
            publish(options, result)

    summary = dict(model=payload.get("model") or MMS_KARAOKE_JA_REPO, syllables=[])
    if collected:
        summary["lines"] = collected
    return summary

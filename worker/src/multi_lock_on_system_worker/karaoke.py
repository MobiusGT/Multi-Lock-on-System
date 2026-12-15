"""S-057 Bilingual Karaoke (`align_karaoke`): deterministic, zero-AI lyric alignment.

Classifies the song as a TV or Full cut, extracts the TV cut from Full lyrics with ASR anchors,
and splits each line into mora syllables with ASCII Modified Hepburn (`hepburn.py`) and
centisecond `\\k` / `\\kf` durations. Lyric lines are only selected and timed, never rewritten;
`.ass` rendering lives in Swift (`KaraokeEngine`).
"""

from __future__ import annotations

import difflib
import math
from dataclasses import dataclass
from typing import Any, Callable

from multi_lock_on_system_worker.hepburn import SegmentedLine, romanization_backend, segment_syllables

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
        start = max(start, previous)
        end = max(end, start + MIN_LINE_MS)
        timed[i] = (start, end, source, score)
        previous = end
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

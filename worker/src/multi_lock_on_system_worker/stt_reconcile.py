"""Dual-dialogue reconciliation & cross-chunk speaker stitching for 2nd-pass MOSS diarization (S-038)."""

from __future__ import annotations

from .safety import bounded_json, strip_json_fences

import json
import re
import unicodedata
import uuid
from collections import Counter
from difflib import SequenceMatcher
from typing import Any, Callable

_PUNCT_STRIP_RE = re.compile(
    r"[\s。、！？!?…・「」『』（）()【】\[\].,:;\"'~～ー―—\-_]+"
)
_CONSECUTIVE_REPEAT_RE = re.compile(r"(.{2,10}?)\1{2,}")


def normalize_japanese_for_compare(text: str) -> str:
    """Normalizes Japanese/multilingual dialogue for punctuation- & whitespace-tolerant equality checks."""
    nfkc = unicodedata.normalize("NFKC", text or "").strip().lower()
    return _PUNCT_STRIP_RE.sub("", nfkc)


def detect_repetition_loop(text: str) -> bool:
    """Detects Whisper/ASR hallucination repetition loops (e.g. 'ありがとうありがとうありがとう')."""
    cleaned = unicodedata.normalize("NFKC", text or "").strip()
    if not cleaned:
        return False
    norm = normalize_japanese_for_compare(cleaned)
    if len(norm) < 6:
        return False

    # 1. Direct consecutive repeated substring (3+ consecutive repetitions of 2..10 chars)
    if _CONSECUTIVE_REPEAT_RE.search(norm):
        return True

    # 2. Punctuation-separated or spaced clause repeated >= 4 times covering most of the utterance
    parts = [p for p in _PUNCT_STRIP_RE.split(cleaned) if len(p) >= 2]
    if len(parts) >= 4:
        counts = Counter(parts)
        top_token, top_count = counts.most_common(1)[0]
        if top_count >= 4 and (len(top_token) * top_count) >= int(len(norm) * 0.55):
            return True

    return False


def glossary_matches_in_text(text: str, glossary: list[dict[str, Any]] | None) -> list[str]:
    """Returns distinct Show Glossary terms/readings matched inside `text`."""
    if not text or not glossary:
        return []
    haystack = unicodedata.normalize("NFKC", text).lower()
    hits: list[str] = []
    seen: set[str] = set()
    for entry in glossary:
        if not isinstance(entry, dict):
            continue
        term = unicodedata.normalize("NFKC", str(entry.get("term") or "").strip())
        reading = unicodedata.normalize("NFKC", str(entry.get("reading") or "").strip())
        canonical_key = term or reading
        if not canonical_key or canonical_key.lower() in seen:
            continue
        matched = False
        if len(term) >= 2 and term.lower() in haystack:
            matched = True
        elif len(reading) >= 2 and reading.lower() in haystack:
            matched = True
        if matched:
            seen.add(canonical_key.lower())
            hits.append(canonical_key)
    return hits


def score_dialogue_candidate(
    text: str,
    *,
    duration_ms: int,
    glossary: list[dict[str, Any]] | None = None,
    is_primary: bool = True,
) -> tuple[float, list[str]]:
    """Deterministic quality & Show Glossary scorer comparing Primary ASR vs. MOSS dialogue candidates.

    Penalizes empty text, repetition/hallucination loops, suspicious truncation, and runaway CPS;
    rewards Show Glossary & proper-noun hits (directly counteracting `anime-whisper` proper-noun bias);
    applies a modest Primary preference when both candidates are otherwise equally clean.
    """
    cleaned = (text or "").strip()
    if not cleaned:
        return -10.0, ["empty"]

    score = 0.35 if is_primary else 0.0
    reasons: list[str] = []

    if detect_repetition_loop(cleaned):
        score -= 4.5
        reasons.append("repetition_loop")

    norm = normalize_japanese_for_compare(cleaned)
    dur_s = max(0.25, duration_ms / 1000.0)
    cps = len(norm) / dur_s

    if duration_ms >= 1800 and len(norm) <= 2:
        score -= 2.2
        reasons.append("truncated")

    if len(norm) >= 18 and cps > 26.0:
        score -= 3.0
        reasons.append("runaway_cps")

    g_hits = glossary_matches_in_text(cleaned, glossary)
    if g_hits:
        score += 2.2 * len(g_hits)
        reasons.append("glossary:" + ",".join(g_hits[:3]))

    return score, reasons


def stitch_chunk_speakers(
    chunk_results: list[tuple[Any, list[dict[str, Any]]]],
    *,
    overlap_seconds: int = 5,
) -> list[dict[str, Any]]:
    """Stitches chunk-local MOSS speaker IDs (`S01`, `S02`, ...) consistently across overlapping
    60–180 s audio chunk boundaries and merges overlapping duplicate segments cleanly."""
    if not chunk_results:
        return []
    return merge_stitched_chunk_segments(
        remap_chunk_speakers_by_overlap(chunk_results),
        overlap_seconds=overlap_seconds,
    )


def remap_chunk_speakers_by_overlap(
    chunk_results: list[tuple[Any, list[dict[str, Any]]]],
) -> list[tuple[Any, list[dict[str, Any]]]]:
    """S-038 text/time voting inside overlap windows: returns per-chunk segment copies relabeled with
    stitched speaker IDs (the 11C-3b `speaker_stitcher` uses this as its no-audio fallback tier)."""
    global_counter = 0
    seen_global: set[str] = set()

    def _allocate_global(preferred: str | None = None) -> str:
        nonlocal global_counter
        if preferred and preferred not in seen_global:
            seen_global.add(preferred)
            m = re.match(r"^S(\d+)$", preferred)
            if m:
                global_counter = max(global_counter, int(m.group(1)))
            return preferred
        while True:
            global_counter += 1
            cand = f"S{global_counter:02d}"
            if cand not in seen_global:
                seen_global.add(cand)
                return cand

    remapped_chunks: list[tuple[Any, list[dict[str, Any]]]] = []

    for idx, (spec, segs) in enumerate(chunk_results):
        local_to_global: dict[str, str] = {}

        if idx == 0:
            for seg in segs:
                loc = str(seg.get("speakerLabel") or "").strip()
                if loc and loc not in local_to_global:
                    local_to_global[loc] = _allocate_global(loc)
        else:
            prev_spec, prev_segs = remapped_chunks[idx - 1]
            overlap_start = spec.start_offset_ms
            overlap_end = max(overlap_start, prev_spec.end_offset_ms)

            prev_overlap = [
                s for s in prev_segs
                if s["endMs"] >= overlap_start - 1500 and s["startMs"] <= overlap_end + 1500
            ]
            cur_overlap = [
                s for s in segs
                if s["endMs"] >= overlap_start - 1500 and s["startMs"] <= overlap_end + 1500
            ]

            votes: dict[str, Counter[str]] = {}
            for c_seg in cur_overlap:
                loc = str(c_seg.get("speakerLabel") or "").strip()
                if not loc:
                    continue
                c_norm = normalize_japanese_for_compare(str(c_seg.get("text") or ""))
                best_global: str | None = None
                best_score = 0.0
                for p_seg in prev_overlap:
                    glob = str(p_seg.get("speakerLabel") or "").strip()
                    if not glob:
                        continue
                    ov = max(0, min(c_seg["endMs"], p_seg["endMs"]) - max(c_seg["startMs"], p_seg["startMs"]))
                    min_dur = max(1, min(c_seg["endMs"] - c_seg["startMs"], p_seg["endMs"] - p_seg["startMs"]))
                    ov_ratio = ov / min_dur
                    p_norm = normalize_japanese_for_compare(str(p_seg.get("text") or ""))
                    text_sim = SequenceMatcher(None, c_norm, p_norm).ratio() if (c_norm and p_norm) else 0.0
                    close_time = abs(c_seg["startMs"] - p_seg["startMs"]) <= 1500 or ov > 0
                    if not close_time:
                        continue
                    comb = 0.6 * text_sim + 0.4 * ov_ratio
                    if (text_sim >= 0.55 or ov_ratio >= 0.45) and comb > best_score:
                        best_score = comb
                        best_global = glob
                if best_global:
                    votes.setdefault(loc, Counter())[best_global] += 1

            used_targets: set[str] = set()
            for loc, counter in sorted(votes.items(), key=lambda kv: kv[1].most_common(1)[0][1], reverse=True):
                for target_glob, _cnt in counter.most_common():
                    if target_glob not in used_targets:
                        local_to_global[loc] = target_glob
                        used_targets.add(target_glob)
                        break

            # Allocate fresh global IDs for any new speakers appearing after the overlap window
            for seg in segs:
                loc = str(seg.get("speakerLabel") or "").strip()
                if loc and loc not in local_to_global:
                    local_to_global[loc] = _allocate_global(None)

        updated: list[dict[str, Any]] = []
        for seg in segs:
            cloned = dict(seg)
            loc = str(cloned.get("speakerLabel") or "").strip()
            if loc and loc in local_to_global:
                cloned["speakerLabel"] = local_to_global[loc]
            updated.append(cloned)
        remapped_chunks.append((spec, updated))
    return remapped_chunks


def merge_stitched_chunk_segments(
    remapped_chunks: list[tuple[Any, list[dict[str, Any]]]],
    *,
    overlap_seconds: int = 5,
) -> list[dict[str, Any]]:
    """Merges speaker-stitched chunks across overlap midpoints with near-duplicate suppression."""
    merged: list[dict[str, Any]] = []
    overlap_ms = max(0, overlap_seconds * 1000)

    for idx, (spec, segs) in enumerate(remapped_chunks):
        prev_end = remapped_chunks[idx - 1][0].end_offset_ms if idx > 0 else 0
        next_start = remapped_chunks[idx + 1][0].start_offset_ms if idx + 1 < len(remapped_chunks) else None

        lower_cut = (spec.start_offset_ms + prev_end) // 2 if idx > 0 and prev_end > spec.start_offset_ms else None
        upper_cut = (next_start + spec.end_offset_ms) // 2 if next_start is not None and spec.end_offset_ms > next_start else None

        for seg in segs:
            mid = (seg["startMs"] + seg["endMs"]) // 2
            if lower_cut is not None and mid < lower_cut:
                continue
            if upper_cut is not None and mid >= upper_cut:
                continue

            if merged and overlap_ms > 0:
                prev = merged[-1]
                close = abs(seg["startMs"] - prev["startMs"]) <= 1500 or seg["startMs"] < prev["endMs"]
                if close:
                    sim = SequenceMatcher(
                        None,
                        normalize_japanese_for_compare(str(prev.get("text") or "")),
                        normalize_japanese_for_compare(str(seg.get("text") or "")),
                    ).ratio()
                    if sim >= 0.78:
                        if len(str(seg.get("text") or "")) > len(str(prev.get("text") or "")):
                            merged[-1] = seg
                        continue
            merged.append(seg)

    merged.sort(key=lambda s: (s["startMs"], s["endMs"]))
    return merged


def _interval_iou(a_start: int, a_end: int, b_start: int, b_end: int) -> float:
    inter = max(0, min(a_end, b_end) - max(a_start, b_start))
    if inter <= 0:
        return 0.0
    union = max(1, max(a_end, b_end) - min(a_start, b_start))
    return inter / union


def align_primary_to_moss(
    primary_segments: list[dict[str, Any]],
    moss_segments: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    """Aligns Pass 1 Primary ASR segments onto Pass 2 MOSS speaker turns via time-overlap IoU +
    normalized Japanese text similarity, handling 1-to-many / many-to-1 splits while preserving
    any Primary speech segment that MOSS missed."""
    primaries = sorted(primary_segments, key=lambda s: (int(s["startMs"]), int(s["endMs"])))
    mosses = sorted(moss_segments, key=lambda s: (int(s["startMs"]), int(s["endMs"])))

    if not mosses:
        return [
            {
                "moss": None,
                "primaries": [p],
                "startMs": int(p["startMs"]),
                "endMs": int(p["endMs"]),
                "language": str(p.get("language") or "jpn"),
                "speakerLabel": p.get("speakerLabel"),
            }
            for p in primaries
        ]

    # Map each Primary segment to its best-matching MOSS turn(s)
    moss_buckets: list[list[dict[str, Any]]] = [[] for _ in mosses]
    unmatched_primaries: list[dict[str, Any]] = []

    for p in primaries:
        p_s, p_e = int(p["startMs"]), max(int(p["startMs"]) + 1, int(p["endMs"]))
        p_norm = normalize_japanese_for_compare(str(p.get("text") or ""))
        candidates: list[tuple[int, float, int]] = []  # (moss_idx, score, overlap_ms)

        for m_idx, m in enumerate(mosses):
            m_s, m_e = int(m["startMs"]), max(int(m["startMs"]) + 1, int(m["endMs"]))
            overlap_ms = max(0, min(p_e, m_e) - max(p_s, m_s))
            min_dur = max(1, min(p_e - p_s, m_e - m_s))
            ov_ratio = overlap_ms / min_dur
            iou = _interval_iou(p_s, p_e, m_s, m_e)

            if overlap_ms <= 0:
                gap = max(m_s - p_e, p_s - m_e)
                if gap > 250:
                    continue
                proximity = max(0.0, 1.0 - (gap / 250.0)) * 0.25
            else:
                proximity = max(iou, ov_ratio * 0.85)

            m_norm = normalize_japanese_for_compare(str(m.get("text") or ""))
            text_sim = SequenceMatcher(None, p_norm, m_norm).ratio() if (p_norm and m_norm) else 0.0
            score = 0.65 * proximity + 0.35 * text_sim
            if overlap_ms > 0 or text_sim >= 0.45:
                candidates.append((m_idx, score, overlap_ms))

        if not candidates:
            unmatched_primaries.append(p)
            continue

        # Handle many-to-1 (several Primary pieces in one MOSS turn) AND 1-to-many (one wide Primary covering 2 MOSS turns)
        candidates.sort(key=lambda item: item[1], reverse=True)
        best_idx, _best_score, _best_ov = candidates[0]
        moss_buckets[best_idx].append(p)

        # If this Primary segment substantially spans an additional MOSS turn (>= 50% of that MOSS turn),
        # attach it only if that MOSS turn wouldn't otherwise get a dedicated Primary segment later.
        for extra_idx, _sc, ov_ms in candidates[1:]:
            m = mosses[extra_idx]
            m_dur = max(1, int(m["endMs"]) - int(m["startMs"]))
            if ov_ms / m_dur >= 0.55 and len(moss_buckets[extra_idx]) == 0:
                moss_buckets[extra_idx].append(p)

    aligned: list[dict[str, Any]] = []
    for m_idx, m in enumerate(mosses):
        bucket = sorted(moss_buckets[m_idx], key=lambda s: (int(s["startMs"]), int(s["endMs"])))
        aligned.append(
            {
                "moss": m,
                "primaries": bucket,
                "startMs": int(m["startMs"]),
                "endMs": max(int(m["startMs"]) + 100, int(m["endMs"])),
                "language": str(m.get("language") or (bucket[0].get("language") if bucket else "jpn") or "jpn"),
                "speakerLabel": str(m.get("speakerLabel") or "").strip() or None,
            }
        )

    for p in unmatched_primaries:
        aligned.append(
            {
                "moss": None,
                "primaries": [p],
                "startMs": int(p["startMs"]),
                "endMs": max(int(p["startMs"]) + 100, int(p["endMs"])),
                "language": str(p.get("language") or "jpn"),
                "speakerLabel": str(p.get("speakerLabel") or "").strip() or None,
            }
        )

    aligned.sort(key=lambda item: (item["startMs"], item["endMs"]))
    return aligned


def build_tie_breaker_prompt(
    divergent_turns: list[dict[str, Any]],
    *,
    glossary: list[dict[str, Any]] | None = None,
) -> str:
    """Builds ONE single-shot prompt to resolve only genuinely divergent Primary vs. MOSS turns."""
    lines: list[str] = [
        "You are an expert Japanese anime transcription editor reconciling two ASR hypotheses per dialogue turn:",
        "- `primary`: Primary Japanese ASR output (usually very accurate on dialogue, but may misspell out-of-domain anime terms or occasionally loop).",
        "- `moss`: 2nd-pass MOSS-Transcribe-Diarize-JA-Anime output (diarized Japanese anime model).",
        "",
        "For EACH turn below, choose the single better Japanese transcription (`primary` or `moss`) and give a concise English reason (<= 12 words).",
        'Return ONLY strict JSON matching: {"choices": [{"turn_id": "t1", "winner": "primary", "reason": "..."}]}',
    ]
    if glossary:
        lines.append("")
        lines.append("SHOW GLOSSARY (strongly prefer whichever candidate preserves these proper nouns/readings):")
        for g in glossary:
            term = str(g.get("term") or "").strip()
            reading = str(g.get("reading") or "").strip()
            if term:
                lines.append(f"- {term}" + (f" ({reading})" if reading else ""))

    lines.append("")
    lines.append("DIVERGENT TURNS:")
    for t in divergent_turns:
        spk = f" [{t['speakerLabel']}]" if t.get("speakerLabel") else ""
        lines.append(
            f"- turn_id={t['turn_id']}{spk} ({t['startMs']}..{t['endMs']}ms) | "
            f"primary: {t['primaryText']} || moss: {t['mossText']}"
        )
    return "\n".join(lines)


def parse_tie_breaker_response(raw_text: str) -> dict[str, tuple[str, str]]:
    """Parses strict JSON tie-breaker response into `{turn_id: (winner, reason)}`."""
    cleaned = strip_json_fences(raw_text)
    if not cleaned:
        return {}
    parsed = bounded_json(cleaned)
    items = parsed.get("choices") if isinstance(parsed, dict) else parsed
    if not isinstance(items, list):
        return {}
    decisions: dict[str, tuple[str, str]] = {}
    for entry in items:
        if not isinstance(entry, dict):
            continue
        tid = str(entry.get("turn_id") or entry.get("id") or "").strip()
        winner = str(entry.get("winner") or "").strip().lower()
        reason = str(entry.get("reason") or "").strip()
        if tid and winner in {"primary", "moss"}:
            decisions[tid] = (winner, reason)
    return decisions


def reconcile_dialogue_turns(
    primary_segments: list[dict[str, Any]],
    moss_segments: list[dict[str, Any]],
    *,
    mode: str = "auto_heuristics",
    glossary: list[dict[str, Any]] | None = None,
    tie_breaker_fn: Callable[[list[dict[str, Any]]], dict[str, tuple[str, str]]] | None = None,
) -> list[dict[str, Any]]:
    """Reconciles Pass 1 Primary ASR segments with Pass 2 MOSS diarized speaker turns.

    Preserves MOSS `startMs`, `endMs`, and `speakerLabel` (falling back to Primary timestamps for
    turns MOSS missed) and tags every output segment with `primaryDialogueText`, `mossDialogueText`,
    `reconciliationSource` (`"agreed"`, `"primary"`, `"moss"`, or `"llm_chosen"`), and `reconciliationNote`.
    """
    normalized_mode = (mode or "auto_heuristics").strip().lower()
    aligned = align_primary_to_moss(primary_segments, moss_segments)
    glossary_list = list(glossary or [])

    provisional: list[dict[str, Any]] = []
    ambiguous_for_llm: list[dict[str, Any]] = []

    for idx, item in enumerate(aligned):
        turn_id = f"t{idx + 1}"
        moss = item["moss"]
        primaries: list[dict[str, Any]] = item["primaries"]
        start_ms = int(item["startMs"])
        end_ms = int(item["endMs"])
        duration_ms = max(100, end_ms - start_ms)
        lang = str(item["language"] or "jpn")
        speaker_label = item.get("speakerLabel")

        primary_text = " ".join(str(p.get("text") or "").strip() for p in primaries if str(p.get("text") or "").strip()).strip()
        moss_text = str(moss.get("text") or "").strip() if isinstance(moss, dict) else ""

        p_norm = normalize_japanese_for_compare(primary_text)
        m_norm = normalize_japanese_for_compare(moss_text)

        chosen_text = primary_text or moss_text
        source = "primary"
        note = ""
        needs_llm = False

        if not moss_text:
            chosen_text = primary_text
            source = "primary"
            note = "Preserved Primary turn (not detected in MOSS pass)"
        elif not primary_text:
            chosen_text = moss_text
            source = "moss"
            note = "MOSS rescued speech missed by Primary ASR"
        elif p_norm == m_norm:
            chosen_text = primary_text
            source = "agreed"
            note = "Primary and MOSS agreed"
        elif normalized_mode == "always_primary":
            chosen_text = primary_text
            source = "primary"
            note = "Kept Primary dialogue (MOSS timing & speaker only)"
        else:
            p_score, p_reasons = score_dialogue_candidate(
                primary_text,
                duration_ms=duration_ms,
                glossary=glossary_list,
                is_primary=True,
            )
            m_score, m_reasons = score_dialogue_candidate(
                moss_text,
                duration_ms=duration_ms,
                glossary=glossary_list,
                is_primary=False,
            )
            margin = p_score - m_score

            if m_score > p_score:
                chosen_text = moss_text
                source = "moss"
                reason_bits = [r for r in m_reasons if r.startswith("glossary:")] + [
                    f"primary_{r}" for r in p_reasons if r in {"repetition_loop", "truncated", "runaway_cps"}
                ]
                note = "MOSS preferred (" + ", ".join(reason_bits) + ")" if reason_bits else "MOSS scored higher"
            else:
                chosen_text = primary_text
                source = "primary"
                reason_bits = [r for r in p_reasons if r.startswith("glossary:")] + [
                    f"moss_{r}" for r in m_reasons if r in {"repetition_loop", "truncated", "runaway_cps"}
                ]
                note = "Primary preferred (" + ", ".join(reason_bits) + ")" if reason_bits else "Primary preferred by heuristic"

            # In LLM tie-breaker mode, escalate ONLY genuinely ambiguous divergent lines (skip clear wins!)
            if normalized_mode == "auto_llm_tie_breaker" and abs(margin) < 1.8:
                needs_llm = True

        # Preserve Primary word timestamps only when Primary dialogue won and has single source segment
        words = None
        if source in {"agreed", "primary"} and len(primaries) == 1 and primaries[0].get("words"):
            words = primaries[0]["words"]

        rec_id = (
            str(moss.get("id"))
            if isinstance(moss, dict) and moss.get("id")
            else str(uuid.uuid5(uuid.NAMESPACE_URL, f"mlos-reconciled:{start_ms}:{end_ms}:{chosen_text}"))
        )

        record: dict[str, Any] = {
            "turn_id": turn_id,
            "id": rec_id,
            "startMs": start_ms,
            "endMs": end_ms,
            "language": lang,
            "text": chosen_text,
            "primaryDialogueText": primary_text,
            "mossDialogueText": moss_text,
            "reconciliationSource": source,
            "reconciliationNote": note,
        }
        if speaker_label:
            record["speakerLabel"] = speaker_label
        if words is not None:
            record["words"] = words

        provisional.append(record)
        if needs_llm:
            ambiguous_for_llm.append(
                {
                    "turn_id": turn_id,
                    "startMs": start_ms,
                    "endMs": end_ms,
                    "speakerLabel": speaker_label or "",
                    "primaryText": primary_text,
                    "mossText": moss_text,
                }
            )

    if ambiguous_for_llm and tie_breaker_fn is not None:
        try:
            decisions = tie_breaker_fn(ambiguous_for_llm)
        except Exception:
            decisions = {}
        for rec in provisional:
            tid = rec["turn_id"]
            if tid not in decisions:
                continue
            winner, reason = decisions[tid]
            if winner == "moss" and rec.get("mossDialogueText"):
                rec["text"] = rec["mossDialogueText"]
                rec.pop("words", None)
                rec["reconciliationSource"] = "llm_chosen"
                rec["reconciliationNote"] = f"LLM chose MOSS: {reason}" if reason else "LLM chose MOSS"
            elif winner == "primary" and rec.get("primaryDialogueText"):
                rec["text"] = rec["primaryDialogueText"]
                rec["reconciliationSource"] = "llm_chosen"
                rec["reconciliationNote"] = f"LLM chose Primary: {reason}" if reason else "LLM chose Primary"

    # Strip internal turn_id and omit empty optional strings to keep stt.json super tidy
    final_segments: list[dict[str, Any]] = []
    for rec in provisional:
        rec.pop("turn_id", None)
        if not rec.get("text"):
            continue
        for opt in ("primaryDialogueText", "mossDialogueText", "reconciliationNote"):
            if not rec.get(opt):
                rec.pop(opt, None)
        final_segments.append(rec)

    final_segments.sort(key=lambda s: (s["startMs"], s["endMs"]))
    return final_segments

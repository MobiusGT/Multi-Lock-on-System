"""Prompt construction, prefix-cache splitting, and sparse JSON schema definitions for Stage 2 Vision OCR."""

from __future__ import annotations

from typing import Any, Sequence

from .safety import format_moss_speaker_tag, prompt_field

from multi_lock_on_system_worker.contact_sheet import (
    ContactSheetArtifact,
    GlossaryEntrySpec,
    StyleSampleSpec,
    format_timestamp_ms,
)

STAGE2_SYSTEM_INSTRUCTION = """You are a precision burned-in subtitle OCR engine for Multi Lock-on System.

TRANSCRIPTION RULES (STRICT):
1. VERBATIM ACCURACY: Transcribe visible target subtitles verbatim. Preserve exact punctuation, ellipses (...), musical notes (♪), capitalization/casing, hyphenation, contractions, and intentional line breaks (\\n). Never paraphrase, summarize, censor, or translate target subtitles.
2. INTENTIONAL SUBTITLES ONLY: Transcribe only text that a subtitler placed on the picture: dialogue, song lyrics, and translated signs or titles. Strictly ignore background artwork, animation lines, film grain, compression artifacts, watermarks, channel logos, and unrelated Japanese production credits. Never add a stray letter, symbol, or line from them to a subtitle.
3. EMPTY CROPS: If a crop shows no subtitle, "text" MUST be an empty string (""). Never guess a letter, and never fill "text" from a header label, a timestamp, a Style Sample, the Show Glossary, or the Audio STT context.
4. AMBIGUOUS GLYPH RESOLUTION (I / l / 1, 0 / O): Use the Show Glossary, surrounding neighbor cues, and aligned Audio STT context to resolve visually ambiguous characters accurately without hallucinating words not visible in the image.
5. TARGET STYLE SAMPLES & NOISE REJECTION: Compare each numbered crop against the attached Target Style Samples. If the only visible text is a baked-in source hardsub (different language/font), background sign, credits, broadcast clock, or watermark rather than the target subtitle style, set "is_source_hardsub_or_noise": true and give a concise "noise_reason".
6. DUAL SPEAKER SEPARATION: When two speakers appear simultaneously in one cue (for example, stacked dialogue dashes "- Hold on.\\n- Wait for me!"), set "is_dual_speaker": true, put the primary speaker's line in "text", and put the second speaker's line in "secondary_text".
7. ITALICS: Set "italic": true when the subtitle text is italicized (off-screen voice, flashback, internal thoughts, radio comms).
8. SPECIAL TYPESETTING CLASSIFICATION: Compare each cue's typography, color, outline, and placement against the attached Target Style Samples. Set "is_typeset": true when the cue uses non-standard styling (sign translation, title card, screen/phone overlay, song lyric, colored speaker dialogue, or custom font) rather than normal dialogue; set "typeset_category" to one of "sign", "title_card", "screen_overlay", "lyric", "colored_dialogue", "custom_font"; and set "text_color_hex" to the approximate "#RRGGBB" fill color if visually distinct from standard white dialogue.
9. CLIPPED TEXT SAFETY NET: Only set "is_text_clipped": true if characters or words remain visibly cut off at the border of the cropped frame even after Stage 1 Auto-Expand.
10. SPARSE STRICT JSON OUTPUT: Return ONLY a single valid JSON object matching {"cues": [...]} with one entry for EVERY expected cue ID (#001..#0NN) in order, including empty crops. Always include "id", "text", and "confidence". OMIT all optional boolean/nullable fields ("italic", "is_dual_speaker", "secondary_text", "is_source_hardsub_or_noise", "noise_reason", "is_text_clipped", "is_typeset", "typeset_category", "text_color_hex") whenever they are false or null. No markdown commentary outside the JSON."""


TYPESET_CATEGORIES = frozenset(
    {"sign", "title_card", "screen_overlay", "lyric", "colored_dialogue", "custom_font"}
)


# Sparse Stage 2 schema: only id, text, and confidence are required; all boolean/nullable flags
# are omitted when false/null (defaulting cleanly on decode) to save ~60% of output tokens.
STAGE2_RESPONSE_JSON_SCHEMA: dict[str, Any] = {
    "type": "object",
    "required": ["cues"],
    "properties": {
        "cues": {
            "type": "array",
            "items": {
                "type": "object",
                "required": ["id", "text", "confidence"],
                "properties": {
                    "id": {"type": "string", "description": "Exact contact-sheet header label such as #001"},
                    "text": {"type": "string", "description": "Verbatim primary target subtitle text (use \\n for multi-line)"},
                    "confidence": {"type": "number", "minimum": 0.0, "maximum": 1.0},
                    "italic": {"type": "boolean"},
                    "is_dual_speaker": {"type": "boolean"},
                    "secondary_text": {"type": ["string", "null"]},
                    "is_source_hardsub_or_noise": {"type": "boolean"},
                    "noise_reason": {"type": ["string", "null"]},
                    "is_text_clipped": {"type": "boolean"},
                    "is_typeset": {"type": "boolean"},
                    "typeset_category": {
                        "type": ["string", "null"],
                        "enum": ["sign", "title_card", "screen_overlay", "lyric", "colored_dialogue", "custom_font", None],
                    },
                    "text_color_hex": {"type": ["string", "null"], "description": "Approximate #RRGGBB fill color when distinct from normal dialogue"},
                },
            },
        }
    },
}


def build_static_prefix_text(
    *,
    style_samples: Sequence[StyleSampleSpec],
    glossary: Sequence[GlossaryEntrySpec],
    source_language: str = "jpn",
) -> str:
    """Builds the episode-invariant prompt prefix placed BEFORE the variable contact sheet for prefix caching."""
    lines: list[str] = [
        f"Audio source language: {prompt_field(source_language)}.",
    ]
    if style_samples:
        lines.append("")
        lines.append("ATTACHED TARGET STYLE SAMPLES (visual reference for target subtitle font/outline/color):")
        for idx, sample in enumerate(style_samples[:2], start=1):
            lines.append(f"- Style Sample #{idx}: {prompt_field(sample.label)} ({prompt_field(sample.zone)})")

    if glossary:
        lines.append("")
        lines.append("SHOW GLOSSARY (use exact spelling for names, places, and terminology; resolve I/l/1 accordingly):")
        for entry in glossary[:200]:
            reading_part = f" / {prompt_field(entry.reading)}" if entry.reading else ""
            lines.append(f"- {prompt_field(entry.term)} [{prompt_field(entry.category)}]{reading_part}")

    return "\n".join(lines)


def build_variable_batch_prompt(
    artifact: ContactSheetArtifact,
    *,
    retry_feedback: str | None = None,
) -> str:
    """Builds the variable per-sheet prompt placed AFTER the static prefix and contact sheet image."""
    layout_note = "2-column grid" if getattr(artifact, "columns", 1) == 2 else "vertical"
    if artifact.is_single_crop:
        lines: list[str] = [
            f"The {'last ' if artifact.style_data else ''}attached image is the crop of one subtitle cue. "
            "Transcribe the subtitle in it.",
            'If it shows no subtitle, return "text": "".',
            "",
            "EXPECTED CUE ID (return exactly this one entry):",
        ]
    else:
        lines = [
            f"Transcribe every numbered subtitle cue on the attached {layout_note} contact sheet (Sheet #{artifact.batch_index + 1}).",
            "",
            "EXPECTED CUE IDS ON THIS SHEET (return all in exact order):",
        ]
    for entry in artifact.entries:
        cue = entry.cue
        zone_note = "top (\\an8)" if cue.zone == "top" else "bottom"
        flags: list[str] = []
        if cue.was_auto_expanded:
            flags.append("auto-expanded")
        if cue.is_missing_line_probe:
            flags.append("missing-line-probe")
        if cue.is_typeset_sweep_probe:
            flags.append("typeset-sweep-probe")
        if cue.is_bitmap_subtitle:
            flags.append("dvd-bitmap")
        flag_str = f" [{', '.join(flags)}]" if flags else ""
        lines.append(
            f"- {entry.sheet_label} ({format_timestamp_ms(cue.start_ms)} -> {format_timestamp_ms(cue.end_ms)}, {zone_note}){flag_str}"
        )

    if artifact.prev_context_cues:
        lines.append("")
        lines.append("PRECEDING NEIGHBOR CUES (context only — do NOT output these IDs):")
        for prev in artifact.prev_context_cues[:5]:
            lines.append(f"- [{format_timestamp_ms(prev.start_ms)}] {prompt_field(prev.stage1_text)}")

    if artifact.next_context_cues:
        lines.append("")
        lines.append("FOLLOWING NEIGHBOR CUES (context only — do NOT output these IDs):")
        for nxt in artifact.next_context_cues[:5]:
            lines.append(f"- [{format_timestamp_ms(nxt.start_ms)}] {prompt_field(nxt.stage1_text)}")

    if artifact.aligned_stt:
        lines.append("")
        lines.append("ALIGNED AUDIO STT CONTEXT (for disambiguation only — always transcribe what is visually printed):")
        for seg in artifact.aligned_stt[:64]:
            parts = [prompt_field(seg.text)]
            if seg.romanized:
                parts.append(f"Romaji: {prompt_field(seg.romanized)}")
            if seg.english_translation:
                parts.append(f"EN: {prompt_field(seg.english_translation)}")
            speaker_tag = format_moss_speaker_tag(seg.speaker_label)
            prefix = f"{prompt_field(speaker_tag, 80)} " if speaker_tag else ""
            lines.append(
                f"- [{format_timestamp_ms(seg.start_ms)}-{format_timestamp_ms(seg.end_ms)}] {prefix}"
                + " | ".join(parts)
            )

    if retry_feedback:
        lines.append("")
        lines.append(f"IMPORTANT RETRY CORRECTION: {prompt_field(retry_feedback)}")

    lines.append("")
    first_label = artifact.entries[0].sheet_label if artifact.entries else "#001"
    lines.append(
        'Return SPARSE strict JSON only (omit false/null optional flags): '
        f'{{"cues": [{{"id": "{first_label}", "text": "...", "confidence": 0.99}}]}}'
    )
    return "\n".join(lines)


def build_batch_prompt(
    artifact: ContactSheetArtifact,
    *,
    source_language: str = "jpn",
    retry_feedback: str | None = None,
) -> str:
    """Combines the static episode prefix followed by the variable sheet prompt in prefix-cache-friendly order."""
    prefix = build_static_prefix_text(
        style_samples=artifact.style_samples,
        glossary=artifact.glossary,
        source_language=source_language,
    )
    variable = build_variable_batch_prompt(artifact, retry_feedback=retry_feedback)
    return f"{prefix}\n\n{variable}"

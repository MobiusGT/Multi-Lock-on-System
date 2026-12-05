"""Deterministic numbered vertical contact sheet builder and context-preserving batch splitter for Stage 2."""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Sequence

from PIL import Image, ImageDraw, ImageFont

MIN_SHEET_CONTENT_WIDTH = 640
MAX_SHEET_CONTENT_WIDTH = 1920
OUTER_PADDING = 16
HEADER_HEIGHT = 36
SEPARATOR_HEIGHT = 14
CROP_PADDING_Y = 8

BG_CANVAS = (14, 18, 24)
BG_HEADER = (26, 33, 45)
BG_SEPARATOR = (9, 11, 15)
BORDER_DIVIDER = (72, 86, 108)
BORDER_CROP = (52, 62, 78)
COLOR_LABEL = (255, 214, 70)
COLOR_META = (210, 220, 232)
COLOR_TOP_BADGE = (110, 198, 255)
COLOR_EXPANDED_BADGE = (112, 232, 162)
COLOR_PROBE_BADGE = (255, 168, 92)


@dataclass(frozen=True)
class CueSpec:
    id: str
    index: int
    start_ms: int
    end_ms: int
    zone: str
    crop_path: str
    stage1_text: str = ""
    was_auto_expanded: bool = False
    clipped_edges: tuple[str, ...] = ()
    is_missing_line_probe: bool = False
    is_typeset_sweep_probe: bool = False

    @classmethod
    def from_dict(cls, raw: dict[str, Any]) -> CueSpec:
        return cls(
            id=str(raw.get("id", "")),
            index=int(raw.get("index", 0)),
            start_ms=int(raw.get("startMs", 0)),
            end_ms=int(raw.get("endMs", 0)),
            zone=str(raw.get("zone", "bottom")),
            crop_path=str(raw.get("cropPath", "")),
            stage1_text=str(raw.get("stage1Text", "")),
            was_auto_expanded=bool(raw.get("wasAutoExpanded", False)),
            clipped_edges=tuple(str(e) for e in (raw.get("clippedEdges") or [])),
            is_missing_line_probe=bool(raw.get("isMissingLineProbe", False)),
            is_typeset_sweep_probe=bool(raw.get("isTypesetSweepProbe", False)),
        )


@dataclass(frozen=True)
class StyleSampleSpec:
    label: str
    zone: str
    image_path: str

    @classmethod
    def from_dict(cls, raw: dict[str, Any]) -> StyleSampleSpec:
        return cls(
            label=str(raw.get("label", "Regular")),
            zone=str(raw.get("zone", "bottom")),
            image_path=str(raw.get("imagePath", "")),
        )


@dataclass(frozen=True)
class GlossaryEntrySpec:
    term: str
    reading: str = ""
    category: str = "Name"

    @classmethod
    def from_dict(cls, raw: dict[str, Any]) -> GlossaryEntrySpec:
        return cls(
            term=str(raw.get("term", "")),
            reading=str(raw.get("reading", "")),
            category=str(raw.get("category", "Name")),
        )


@dataclass(frozen=True)
class STTSnippetSpec:
    id: str
    start_ms: int
    end_ms: int
    language: str
    text: str
    romanized: str | None = None
    english_translation: str | None = None

    @classmethod
    def from_dict(cls, raw: dict[str, Any]) -> STTSnippetSpec:
        return cls(
            id=str(raw.get("id", "")),
            start_ms=int(raw.get("startMs", 0)),
            end_ms=int(raw.get("endMs", 0)),
            language=str(raw.get("language", "")),
            text=str(raw.get("text", "")),
            romanized=raw.get("romanized"),
            english_translation=raw.get("englishTranslation"),
        )


@dataclass(frozen=True)
class SheetEntry:
    sheet_label: str
    cue: CueSpec
    crop_box: tuple[int, int, int, int]


@dataclass(frozen=True)
class Stage2Batch:
    batch_index: int
    cues: list[CueSpec]
    prev_context_cues: list[CueSpec]
    next_context_cues: list[CueSpec]
    glossary: list[GlossaryEntrySpec]
    aligned_stt: list[STTSnippetSpec]
    style_samples: list[StyleSampleSpec]

    @property
    def start_ms(self) -> int:
        return min((c.start_ms for c in self.cues), default=0)

    @property
    def end_ms(self) -> int:
        return max((c.end_ms for c in self.cues), default=0)


@dataclass(frozen=True)
class ContactSheetArtifact:
    batch_index: int
    sheet_path: str
    width: int
    height: int
    entries: list[SheetEntry]
    id_map: dict[str, str]
    prev_context_cues: list[CueSpec] = field(default_factory=list)
    next_context_cues: list[CueSpec] = field(default_factory=list)
    glossary: list[GlossaryEntrySpec] = field(default_factory=list)
    aligned_stt: list[STTSnippetSpec] = field(default_factory=list)
    style_samples: list[StyleSampleSpec] = field(default_factory=list)
    style_reference_sheet_path: str | None = None


def format_timestamp_ms(ms: int) -> str:
    clamped = max(0, int(ms))
    total_seconds, millis = divmod(clamped, 1000)
    minutes, seconds = divmod(total_seconds, 60)
    hours, minutes = divmod(minutes, 60)
    if hours > 0:
        return f"{hours:02d}:{minutes:02d}:{seconds:02d}.{millis:03d}"
    return f"{minutes:02d}:{seconds:02d}.{millis:03d}"


def _load_font(size: int, *, bold: bool = False) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = (
        [
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
            "/System/Library/Fonts/HelveticaNeue.ttc",
            "/System/Library/Fonts/Helvetica.ttc",
        ]
        if bold
        else [
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/System/Library/Fonts/HelveticaNeue.ttc",
            "/System/Library/Fonts/Helvetica.ttc",
        ]
    )
    for path in candidates:
        if Path(path).is_file():
            try:
                index = 1 if bold and path.endswith("HelveticaNeue.ttc") else 0
                return ImageFont.truetype(path, size=size, index=index)
            except OSError:
                continue
    return ImageFont.load_default(size=size)


def split_into_batches(
    cues: Sequence[CueSpec],
    *,
    batch_size: int = 18,
    overlap_cues: int = 2,
    glossary: Sequence[GlossaryEntrySpec] = (),
    stt_segments: Sequence[STTSnippetSpec] = (),
    style_samples: Sequence[StyleSampleSpec] = (),
    stt_padding_ms: int = 2000,
) -> list[Stage2Batch]:
    """Splits cues into sheets of `batch_size` while preserving neighbor cues, glossary, style samples, and aligned STT."""
    if not cues:
        return []

    clamped_batch = max(1, min(int(batch_size), 25))
    clamped_overlap = max(0, min(int(overlap_cues), 5))
    ordered_cues = list(cues)
    glossary_list = list(glossary)
    valid_samples = [s for s in style_samples if s.image_path]
    ordered_stt = sorted(stt_segments, key=lambda s: (s.start_ms, s.end_ms))

    batches: list[Stage2Batch] = []
    for batch_idx, start in enumerate(range(0, len(ordered_cues), clamped_batch)):
        end = min(len(ordered_cues), start + clamped_batch)
        chunk = ordered_cues[start:end]

        prev_ctx = ordered_cues[max(0, start - clamped_overlap) : start] if clamped_overlap > 0 else []
        next_ctx = ordered_cues[end : min(len(ordered_cues), end + clamped_overlap)] if clamped_overlap > 0 else []

        window_start = min(c.start_ms for c in chunk) - max(0, stt_padding_ms)
        window_end = max(c.end_ms for c in chunk) + max(0, stt_padding_ms)
        aligned_stt = [
            seg
            for seg in ordered_stt
            if seg.end_ms >= window_start and seg.start_ms <= window_end
        ]

        batches.append(
            Stage2Batch(
                batch_index=batch_idx,
                cues=chunk,
                prev_context_cues=prev_ctx,
                next_context_cues=next_ctx,
                glossary=glossary_list,
                aligned_stt=aligned_stt,
                style_samples=valid_samples,
            )
        )
    return batches


def _load_crop_image(cue: CueSpec) -> Image.Image:
    path = Path(cue.crop_path)
    if path.is_file():
        with Image.open(path) as img:
            return img.convert("RGB")
    # Graceful deterministic placeholder if a synthetic test cue has no image file on disk.
    placeholder = Image.new("RGB", (640, 72), color=(20, 26, 36))
    draw = ImageDraw.Draw(placeholder)
    font = _load_font(18, bold=False)
    label = cue.stage1_text.strip() or f"Missing crop for cue {cue.index}"
    draw.text((16, 24), label[:72], fill=(220, 226, 236), font=font)
    return placeholder


def build_style_samples_strip(
    style_samples: Sequence[StyleSampleSpec],
    output_path: Path,
) -> str | None:
    """Builds a compact vertical labeled PNG of Target Style Samples for single-image VLM endpoints."""
    loaded: list[tuple[StyleSampleSpec, Image.Image]] = []
    for sample in style_samples:
        p = Path(sample.image_path)
        if p.is_file():
            with Image.open(p) as img:
                loaded.append((sample, img.convert("RGB")))
    if not loaded:
        return None

    content_w = max(MIN_SHEET_CONTENT_WIDTH, min(MAX_SHEET_CONTENT_WIDTH, max(im.width for _, im in loaded)))
    resized: list[tuple[StyleSampleSpec, Image.Image]] = []
    for sample, im in loaded:
        if im.width > content_w:
            scale = content_w / float(im.width)
            new_h = max(1, int(round(im.height * scale)))
            im = im.resize((content_w, new_h), Image.Resampling.LANCZOS)
        resized.append((sample, im))

    sheet_w = content_w + 2 * OUTER_PADDING
    total_h = OUTER_PADDING + HEADER_HEIGHT
    for idx, (_, im) in enumerate(resized):
        if idx > 0:
            total_h += SEPARATOR_HEIGHT
        total_h += HEADER_HEIGHT + im.height + CROP_PADDING_Y * 2
    total_h += OUTER_PADDING

    canvas = Image.new("RGB", (sheet_w, total_h), color=BG_CANVAS)
    draw = ImageDraw.Draw(canvas)
    bold_font = _load_font(20, bold=True)
    meta_font = _load_font(16, bold=False)

    y = OUTER_PADDING
    draw.rectangle([0, y, sheet_w, y + HEADER_HEIGHT], fill=BG_HEADER)
    draw.text((OUTER_PADDING, y + 7), "TARGET STYLE SAMPLES — TRANSCRIBE MATCHING FONT/STYLE ONLY", fill=COLOR_LABEL, font=bold_font)
    y += HEADER_HEIGHT

    for idx, (sample, im) in enumerate(resized):
        if idx > 0:
            draw.rectangle([0, y, sheet_w, y + SEPARATOR_HEIGHT], fill=BG_SEPARATOR)
            mid_y = y + SEPARATOR_HEIGHT // 2
            draw.line([(0, mid_y), (sheet_w, mid_y)], fill=BORDER_DIVIDER, width=2)
            y += SEPARATOR_HEIGHT

        draw.rectangle([0, y, sheet_w, y + HEADER_HEIGHT], fill=BG_HEADER)
        zone_tag = "TOP (\\an8)" if sample.zone == "top" else "BOTTOM"
        draw.text((OUTER_PADDING, y + 9), f"STYLE SAMPLE #{idx + 1}: {sample.label}  [{zone_tag}]", fill=COLOR_META, font=meta_font)
        y += HEADER_HEIGHT + CROP_PADDING_Y

        crop_x = OUTER_PADDING + (content_w - im.width) // 2
        canvas.paste(im, (crop_x, y))
        draw.rectangle([crop_x - 1, y - 1, crop_x + im.width, y + im.height], outline=BORDER_CROP, width=1)
        y += im.height + CROP_PADDING_Y

    output_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(output_path, format="PNG", compress_level=6, optimize=False)
    return str(output_path)


def build_contact_sheet(
    batch: Stage2Batch,
    output_dir: Path,
    *,
    style_reference_sheet_path: str | None = None,
) -> ContactSheetArtifact:
    """Stitches a `Stage2Batch` into a deterministic vertical PNG with bold `#001`–`#0NN` headers and dark separators."""
    if not batch.cues:
        raise ValueError("Cannot build a contact sheet from an empty Stage2Batch.")

    raw_images = [_load_crop_image(cue) for cue in batch.cues]
    max_raw_width = max(im.width for im in raw_images)
    content_width = max(MIN_SHEET_CONTENT_WIDTH, min(MAX_SHEET_CONTENT_WIDTH, max_raw_width))

    # Downscale oversized crops proportionally; NEVER stretch narrower Top (\an8) crops.
    normalized_images: list[Image.Image] = []
    for im in raw_images:
        if im.width > content_width:
            scale = content_width / float(im.width)
            new_h = max(1, int(round(im.height * scale)))
            normalized_images.append(im.resize((content_width, new_h), Image.Resampling.LANCZOS))
        else:
            normalized_images.append(im)

    sheet_width = content_width + 2 * OUTER_PADDING
    total_height = OUTER_PADDING
    for idx, im in enumerate(normalized_images):
        if idx > 0:
            total_height += SEPARATOR_HEIGHT
        total_height += HEADER_HEIGHT + CROP_PADDING_Y + im.height + CROP_PADDING_Y
    total_height += OUTER_PADDING

    canvas = Image.new("RGB", (sheet_width, total_height), color=BG_CANVAS)
    draw = ImageDraw.Draw(canvas)
    header_font = _load_font(22, bold=True)
    meta_font = _load_font(15, bold=False)

    entries: list[SheetEntry] = []
    id_map: dict[str, str] = {}

    y = OUTER_PADDING
    for idx, (cue, im) in enumerate(zip(batch.cues, normalized_images, strict=True)):
        if idx > 0:
            # Dark separator bar + crisp 2 px divider line between cues
            draw.rectangle([0, y, sheet_width, y + SEPARATOR_HEIGHT], fill=BG_SEPARATOR)
            mid_y = y + SEPARATOR_HEIGHT // 2
            draw.line([(0, mid_y), (sheet_width, mid_y)], fill=BORDER_DIVIDER, width=2)
            y += SEPARATOR_HEIGHT

        label = f"#{idx + 1:03d}"
        id_map[label] = cue.id

        # High-contrast header bar with bold #001..#020 label + timestamp + optional zone/expand tags
        draw.rectangle([0, y, sheet_width, y + HEADER_HEIGHT], fill=BG_HEADER)
        draw.line([(0, y + HEADER_HEIGHT - 1), (sheet_width, y + HEADER_HEIGHT - 1)], fill=BORDER_CROP, width=1)
        draw.text((OUTER_PADDING, y + 5), label, fill=COLOR_LABEL, font=header_font)

        time_span = f"{format_timestamp_ms(cue.start_ms)} -> {format_timestamp_ms(cue.end_ms)}"
        cursor_x = OUTER_PADDING + 78
        draw.text((cursor_x, y + 9), time_span, fill=COLOR_META, font=meta_font)
        cursor_x += 205

        if cue.zone == "top":
            draw.text((cursor_x, y + 9), "[TOP \\an8]", fill=COLOR_TOP_BADGE, font=meta_font)
            cursor_x += 92
        if cue.was_auto_expanded:
            draw.text((cursor_x, y + 9), "[AUTO-EXPANDED]", fill=COLOR_EXPANDED_BADGE, font=meta_font)
            cursor_x += 145
        if cue.is_missing_line_probe:
            draw.text((cursor_x, y + 9), "[MISSING-LINE PROBE]", fill=COLOR_PROBE_BADGE, font=meta_font)
            cursor_x += 185
        if cue.is_typeset_sweep_probe:
            draw.text((cursor_x, y + 9), "[TYPESET PROBE]", fill=COLOR_TOP_BADGE, font=meta_font)

        y += HEADER_HEIGHT + CROP_PADDING_Y

        # Center crop horizontally to preserve natural aspect ratio for mixed Bottom / Top widths.
        crop_x = OUTER_PADDING + (content_width - im.width) // 2
        canvas.paste(im, (crop_x, y))
        draw.rectangle(
            [crop_x - 1, y - 1, crop_x + im.width, y + im.height],
            outline=BORDER_CROP,
            width=1,
        )
        entries.append(
            SheetEntry(
                sheet_label=label,
                cue=cue,
                crop_box=(crop_x, y, im.width, im.height),
            )
        )
        y += im.height + CROP_PADDING_Y

    sheets_dir = output_dir / "sheets"
    sheets_dir.mkdir(parents=True, exist_ok=True)
    sheet_path = sheets_dir / f"sheet_{batch.batch_index + 1:03d}.png"
    canvas.save(sheet_path, format="PNG", compress_level=6, optimize=False)

    return ContactSheetArtifact(
        batch_index=batch.batch_index,
        sheet_path=str(sheet_path),
        width=sheet_width,
        height=total_height,
        entries=entries,
        id_map=id_map,
        prev_context_cues=batch.prev_context_cues,
        next_context_cues=batch.next_context_cues,
        glossary=batch.glossary,
        aligned_stt=batch.aligned_stt,
        style_samples=batch.style_samples,
        style_reference_sheet_path=style_reference_sheet_path,
    )

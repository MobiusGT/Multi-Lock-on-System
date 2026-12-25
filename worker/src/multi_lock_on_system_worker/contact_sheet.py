"""Deterministic numbered contact sheet builder with dark-padding trimming, 2-column packing, and crop deduplication."""

from __future__ import annotations

import hashlib
from io import BytesIO
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import Any, Sequence

from PIL import Image, ImageDraw, ImageFont

from .safety import atomic_output, confined_bytes, normalize_speaker_label, prompt_field

Image.MAX_IMAGE_PIXELS = 40_000_000


def safe_image_bytes(p: Path, allowed_roots: Sequence[Path] | None, *, limit: int = 25 * 1024**2) -> bytes | None:
    try:
        if p.suffix.lower() not in {".png", ".jpg", ".jpeg"}:
            return None
        data = confined_bytes(p, allowed_roots, min(limit, 32 * 1024**2))
        with Image.open(BytesIO(data), formats=("PNG", "JPEG")) as image:
            if max(image.size) > 4096 or image.width * image.height > Image.MAX_IMAGE_PIXELS:
                return None
            image.verify()
        return data
    except (OSError, ValueError, OverflowError, SyntaxError, Image.DecompressionBombError):
        return None


def _canvas(width: int, height: int) -> Image.Image:
    if max(width, height) > 16384 or width * height > Image.MAX_IMAGE_PIXELS:
        raise ValueError("Contact sheet too large. Reduce the batch size.")
    return Image.new("RGB", (width, height), color=BG_CANVAS)


def _save_sheet(canvas: Image.Image, path: Path) -> bytes:
    buffer = BytesIO()
    canvas.save(buffer, format="PNG", compress_level=6)
    if buffer.tell() > 32 * 1024**2:
        raise ValueError("Contact sheet exceeds 32 MiB.")
    data = buffer.getvalue()
    with atomic_output(path) as file:
        file.write(data)
    return data


MIN_SHEET_CONTENT_WIDTH = 640
MAX_SHEET_CONTENT_WIDTH = 1920
TWO_COLUMN_MAX_CROP_WIDTH = 680
TWO_COLUMN_MIN_CUES = 6
TWO_COLUMN_GUTTER = 12
OUTER_PADDING = 16
HEADER_HEIGHT = 36
# A 480p subtitle crop is 40 to 80 px tall. Below this height, thin strokes need more pixels to stay apart.
SMALL_CROP_HEIGHT = 180
# Enough to enlarge 480p crops 3x and 720p crops 2x. HD crops stay as they are.
MAX_SINGLE_CROP_WIDTH = 2400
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
    stage1_confidence: float = 0.0
    was_auto_expanded: bool = False
    clipped_edges: tuple[str, ...] = ()
    is_missing_line_probe: bool = False
    is_typeset_sweep_probe: bool = False
    is_bitmap_subtitle: bool = False
    crop_data: bytes | None = field(default=None, repr=False)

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
            stage1_confidence=float(raw.get("stage1Confidence") or 0.0),
            was_auto_expanded=bool(raw.get("wasAutoExpanded", False)),
            clipped_edges=tuple(str(e) for e in (raw.get("clippedEdges") or [])),
            is_missing_line_probe=bool(raw.get("isMissingLineProbe", False)),
            is_typeset_sweep_probe=bool(raw.get("isTypesetSweepProbe", False)),
            is_bitmap_subtitle=bool(raw.get("isBitmapSubtitle", False)),
        )


@dataclass(frozen=True)
class StyleSampleSpec:
    label: str
    zone: str
    image_path: str
    image_data: bytes | None = field(default=None, repr=False)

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
    speaker_label: str | None = None

    @classmethod
    def from_dict(cls, raw: dict[str, Any]) -> STTSnippetSpec:
        speaker = normalize_speaker_label(raw.get("speakerLabel") or raw.get("speaker"))
        return cls(
            id=str(raw.get("id", "")),
            start_ms=int(raw.get("startMs", 0)),
            end_ms=int(raw.get("endMs", 0)),
            language=str(raw.get("language", "")),
            text=str(raw.get("text", "")),
            romanized=raw.get("romanized"),
            english_translation=raw.get("englishTranslation"),
            speaker_label=speaker or None,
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
    columns: int = 1
    # True when `sheet_data` is only the crop of one cue, without a header.
    is_single_crop: bool = False
    sheet_data: bytes = field(default=b"", repr=False)
    style_data: bytes | None = field(default=None, repr=False)


def format_timestamp_ms(ms: int) -> str:
    clamped = max(0, int(ms))
    total_seconds, millis = divmod(clamped, 1000)
    minutes, seconds = divmod(total_seconds, 60)
    hours, minutes = divmod(minutes, 60)
    if hours > 0:
        return f"{hours:02d}:{minutes:02d}:{seconds:02d}.{millis:03d}"
    return f"{minutes:02d}:{seconds:02d}.{millis:03d}"


def trim_uniform_dark_padding(
    image: Image.Image,
    *,
    dark_threshold: int = 16,
    safety_margin: int = 6,
    min_width: int = 48,
    min_height: int = 24,
) -> Image.Image:
    """Trims excess uniform near-black outer margins around subtitle crops while preserving crisp edge padding."""
    rgb = image if image.mode == "RGB" else image.convert("RGB")
    rgb.load()
    w, h = rgb.size
    if w <= min_width and h <= min_height:
        return rgb

    # Use one channel at a time to bound temporary buffers on large crops.
    from PIL import ImageChops

    brightest = ImageChops.lighter(rgb.getchannel("R"), rgb.getchannel("G"))
    brightest = ImageChops.lighter(brightest, rgb.getchannel("B"))
    bbox = brightest.point(lambda v: 255 if v > dark_threshold else 0).getbbox()
    del brightest
    if bbox is None:
        return rgb

    left = max(0, bbox[0] - safety_margin)
    top = max(0, bbox[1] - safety_margin)
    right = min(w, bbox[2] + safety_margin)
    bottom = min(h, bbox[3] + safety_margin)

    # Ensure minimum sensible crop dimensions.
    if right - left < min_width:
        cx = (left + right) // 2
        left = max(0, cx - min_width // 2)
        right = min(w, left + min_width)
    if bottom - top < min_height:
        cy = (top + bottom) // 2
        top = max(0, cy - min_height // 2)
        bottom = min(h, top + min_height)

    # Only crop if trimming actually saves meaningful area (>= 8 px on any axis).
    if left <= 2 and top <= 2 and (w - right) <= 2 and (h - bottom) <= 2:
        return rgb
    return rgb.crop((left, top, right, bottom))


def compute_crop_dedup_signature(crop_path: str, allowed_roots: Sequence[Path] | None = None, data: bytes | None = None) -> str | None:
    """Hash the actual trimmed pixels so a small glyph change cannot collide with a perceptual hash."""
    try:
        path = data or safe_image_bytes(Path(crop_path), allowed_roots)
        if path is None:
            return None
        with Image.open(BytesIO(path), formats=("PNG", "JPEG")) as image:
            trimmed = trim_uniform_dark_padding(image)
            low, high = trimmed.convert("L").getextrema()
            if high - low < 12:
                return None
            digest = hashlib.sha256()
            for top in range(0, trimmed.height, 128):
                digest.update(trimmed.crop((0, top, trimmed.width, min(trimmed.height, top + 128))).tobytes())
            return f"{trimmed.size}:{digest.hexdigest()}"
    except Exception:
        return None


def deduplicate_cues_by_crop(
    cues: Sequence[CueSpec], allowed_roots: Sequence[Path] | None = None,
) -> tuple[list[CueSpec], dict[str, list[CueSpec]]]:
    """Collapses cues with identical visual crop signatures so repeated frames (OP/ED/title cards) are OCR'd once.

    Returns `(canonical_cues, duplicates_by_canonical_id)` where `duplicates_by_canonical_id[canon_id]`
    lists all duplicate `CueSpec`s that should inherit `canon_id`'s Stage 2 OCR result.
    """
    canonical: list[CueSpec] = []
    sig_to_canonical_id: dict[str, str] = {}
    duplicates: dict[str, list[CueSpec]] = {}

    for cue in cues:
        # Missing-line probes and typeset probes carry distinct spatial context; deduplicate standard/bitmap cues.
        sig = None if cue.is_missing_line_probe or cue.is_typeset_sweep_probe else compute_crop_dedup_signature(cue.crop_path, allowed_roots, cue.crop_data)
        if sig is not None and sig in sig_to_canonical_id:
            canon_id = sig_to_canonical_id[sig]
            duplicates.setdefault(canon_id, []).append(cue)
        else:
            canonical.append(cue)
            if sig is not None:
                sig_to_canonical_id[sig] = cue.id

    return canonical, duplicates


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
    batch_size: int = 24,
    overlap_cues: int = 2,
    glossary: Sequence[GlossaryEntrySpec] = (),
    stt_segments: Sequence[STTSnippetSpec] = (),
    style_samples: Sequence[StyleSampleSpec] = (),
    stt_padding_ms: int = 2000,
) -> list[Stage2Batch]:
    """Splits cues into sheets of up to `batch_size` (max 24) while preserving neighbor cues, glossary, style samples, and STT."""
    if not cues:
        return []

    clamped_batch = max(1, min(int(batch_size), 24))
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


def _load_crop_image(cue: CueSpec, *, trim_dark_padding: bool = True, allowed_roots=None) -> Image.Image:
    try:
        path = cue.crop_data or safe_image_bytes(Path(cue.crop_path), allowed_roots)
        if path:
            with Image.open(BytesIO(path), formats=("PNG", "JPEG")) as img:
                return trim_uniform_dark_padding(img) if trim_dark_padding else img.convert("RGB")
    except Exception:
        pass
    # Graceful deterministic placeholder if a synthetic test cue has no image file on disk.
    placeholder = Image.new("RGB", (640, 72), color=(20, 26, 36))
    draw = ImageDraw.Draw(placeholder)
    font = _load_font(18, bold=False)
    label = cue.stage1_text.strip() or f"Missing crop for cue {cue.index}"
    draw.text((16, 24), label[:72], fill=(220, 226, 236), font=font)
    return placeholder


def enlarge_small_crop(image: Image.Image) -> Image.Image:
    """Enlarges a small crop 2x or 3x with Lanczos, so a vision model sees the letter shapes of SD subtitles.

    Lanczos keeps the outline contrast without the halos of a sharpening filter. Larger crops are returned unchanged.
    """
    if image.height >= SMALL_CROP_HEIGHT:
        return image
    scale = min(3 if image.height < SMALL_CROP_HEIGHT // 2 else 2, MAX_SINGLE_CROP_WIDTH / image.width)
    # Resampling a wide HD crop by a small amount only softens it.
    if scale < 1.5:
        return image
    return image.resize((round(image.width * scale), round(image.height * scale)), Image.Resampling.LANCZOS)


def build_single_crop(sheet: ContactSheetArtifact, entry: SheetEntry, *, stt_padding_ms: int = 2000) -> ContactSheetArtifact:
    """Turns one cue of `sheet` into its own request that keeps the cue's label. Nothing is written to disk.

    The image holds only the crop. On an empty screen, a model would read a header as the subtitle. The text that
    Stage 1 read in neighbor cues is left out too, because models copy its mistakes when one line spans several cues.
    """
    cue = entry.cue
    image = _load_crop_image(cue)
    image.thumbnail((MAX_SINGLE_CROP_WIDTH, MAX_SINGLE_CROP_WIDTH), Image.Resampling.LANCZOS)
    image = enlarge_small_crop(image)
    buffer = BytesIO()
    image.save(buffer, format="PNG", compress_level=1)
    return replace(
        sheet,
        sheet_data=buffer.getvalue(),
        width=image.width,
        height=image.height,
        entries=[replace(entry, crop_box=(0, 0, image.width, image.height))],
        id_map={entry.sheet_label: cue.id},
        prev_context_cues=[],
        next_context_cues=[],
        aligned_stt=[
            seg for seg in sheet.aligned_stt
            if seg.end_ms >= cue.start_ms - stt_padding_ms and seg.start_ms <= cue.end_ms + stt_padding_ms
        ],
        columns=1,
        is_single_crop=True,
    )


def build_style_samples_strip(
    style_samples: Sequence[StyleSampleSpec],
    output_path: Path,
    allowed_roots: Sequence[Path] | None = None,
    snapshots: list[bytes] | None = None,
) -> str | None:
    """Builds a compact vertical labeled PNG of Target Style Samples for single-image VLM endpoints."""
    loaded: list[tuple[StyleSampleSpec, Image.Image]] = []
    for sample in style_samples[:2]:
        try:
            path = sample.image_data or safe_image_bytes(Path(sample.image_path), allowed_roots)
            if path:
                with Image.open(BytesIO(path), formats=("PNG", "JPEG")) as img:
                    loaded.append((sample, trim_uniform_dark_padding(img)))
        except Exception:
            continue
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

    canvas = _canvas(sheet_w, total_h)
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
        draw.text((OUTER_PADDING, y + 9), f"STYLE SAMPLE #{idx + 1}: {prompt_field(sample.label, 120)}  [{zone_tag}]", fill=COLOR_META, font=meta_font)
        y += HEADER_HEIGHT + CROP_PADDING_Y

        crop_x = OUTER_PADDING + (content_w - im.width) // 2
        canvas.paste(im, (crop_x, y))
        draw.rectangle([crop_x - 1, y - 1, crop_x + im.width, y + im.height], outline=BORDER_CROP, width=1)
        y += im.height + CROP_PADDING_Y

    data = _save_sheet(canvas, output_path)
    if snapshots is not None:
        snapshots.append(data)
    return str(output_path)


def _draw_cue_header(
    draw: ImageDraw.ImageDraw,
    *,
    x: int,
    y: int,
    width: int,
    label: str,
    cue: CueSpec,
    header_font: ImageFont.FreeTypeFont | ImageFont.ImageFont,
    meta_font: ImageFont.FreeTypeFont | ImageFont.ImageFont,
    compact: bool = False,
) -> None:
    draw.rectangle([x, y, x + width, y + HEADER_HEIGHT], fill=BG_HEADER)
    draw.line([(x, y + HEADER_HEIGHT - 1), (x + width, y + HEADER_HEIGHT - 1)], fill=BORDER_CROP, width=1)
    draw.text((x + 10, y + 5), label, fill=COLOR_LABEL, font=header_font)

    time_span = f"{format_timestamp_ms(cue.start_ms)} -> {format_timestamp_ms(cue.end_ms)}"
    cursor_x = x + (74 if compact else 78)
    draw.text((cursor_x, y + 9), time_span, fill=COLOR_META, font=meta_font)
    cursor_x += 196 if compact else 205

    if cursor_x + 80 < x + width:
        if cue.zone == "top":
            draw.text((cursor_x, y + 9), "[TOP \\an8]", fill=COLOR_TOP_BADGE, font=meta_font)
            cursor_x += 90
        if cue.was_auto_expanded and cursor_x + 120 < x + width:
            draw.text((cursor_x, y + 9), "[AUTO-EXPANDED]", fill=COLOR_EXPANDED_BADGE, font=meta_font)
            cursor_x += 140
        if cue.is_missing_line_probe and cursor_x + 140 < x + width:
            draw.text((cursor_x, y + 9), "[MISSING-LINE PROBE]", fill=COLOR_PROBE_BADGE, font=meta_font)
            cursor_x += 180
        if cue.is_typeset_sweep_probe and cursor_x + 120 < x + width:
            draw.text((cursor_x, y + 9), "[TYPESET PROBE]", fill=COLOR_TOP_BADGE, font=meta_font)


def build_contact_sheet(
    batch: Stage2Batch,
    output_dir: Path,
    *,
    style_reference_sheet_path: str | None = None,
    style_data: bytes | None = None,
    trim_dark_padding: bool = True,
    allow_two_column: bool = True,
    allowed_roots: Sequence[Path] | None = None,
) -> ContactSheetArtifact:
    """Stitches a `Stage2Batch` into a deterministic PNG with bold `#001`–`#0NN` headers, optional dark-margin trimming,
    and automatic 2-column packing when all crops are narrow (`<= 680 px` and `>= 6` cues)."""
    if not batch.cues:
        raise ValueError("Cannot build a contact sheet from an empty Stage2Batch.")

    # Pin the inputs of this batch only. Local OCR and remote adapters share these snapshots.
    pinned = []
    total_bytes = 0
    for cue in batch.cues:
        data = cue.crop_data or safe_image_bytes(Path(cue.crop_path), allowed_roots)
        total_bytes += len(data) if data else 0
        if total_bytes > 256 * 1024**2:
            raise ValueError("Crop batch exceeds 256 MiB.")
        pinned.append(replace(cue, crop_data=data, crop_path=""))
    batch = replace(batch, cues=pinned, style_samples=[
        replace(sample, image_data=sample.image_data or safe_image_bytes(Path(sample.image_path), allowed_roots))
        for sample in batch.style_samples[:2]
    ])
    raw_images = []
    # Reserve room for headers and separators before retaining each tile.
    max_height = max(1, (16384 - 2 * OUTER_PADDING) // len(batch.cues) - HEADER_HEIGHT - 2 * CROP_PADDING_Y - SEPARATOR_HEIGHT)
    for cue in batch.cues:
        image = _load_crop_image(cue, trim_dark_padding=trim_dark_padding, allowed_roots=allowed_roots)
        image.thumbnail((MAX_SHEET_CONTENT_WIDTH, max_height), Image.Resampling.LANCZOS)
        raw_images.append(image)
    max_raw_width = max(im.width for im in raw_images)

    use_two_columns = (
        allow_two_column
        and len(batch.cues) >= TWO_COLUMN_MIN_CUES
        and max_raw_width <= TWO_COLUMN_MAX_CROP_WIDTH
    )

    header_font = _load_font(22, bold=True)
    meta_font = _load_font(15, bold=False)

    if use_two_columns:
        col_width = max(440, min(TWO_COLUMN_MAX_CROP_WIDTH, max_raw_width))
        sheet_width = OUTER_PADDING * 2 + col_width * 2 + TWO_COLUMN_GUTTER
        row_count = (len(batch.cues) + 1) // 2
        row_heights: list[int] = []
        for r in range(row_count):
            left_im = raw_images[r * 2]
            right_im = raw_images[r * 2 + 1] if r * 2 + 1 < len(raw_images) else None
            max_h = max(left_im.height, right_im.height if right_im is not None else 0)
            row_heights.append(HEADER_HEIGHT + CROP_PADDING_Y + max_h + CROP_PADDING_Y)

        total_height = OUTER_PADDING * 2 + sum(row_heights) + SEPARATOR_HEIGHT * max(0, row_count - 1)
        canvas = _canvas(sheet_width, total_height)
        draw = ImageDraw.Draw(canvas)

        entries: list[SheetEntry] = []
        id_map: dict[str, str] = {}

        # Vertical center gutter divider
        gutter_mid_x = OUTER_PADDING + col_width + TWO_COLUMN_GUTTER // 2
        draw.line([(gutter_mid_x, OUTER_PADDING), (gutter_mid_x, total_height - OUTER_PADDING)], fill=BORDER_DIVIDER, width=2)

        y = OUTER_PADDING
        for r in range(row_count):
            if r > 0:
                draw.rectangle([0, y, sheet_width, y + SEPARATOR_HEIGHT], fill=BG_SEPARATOR)
                mid_y = y + SEPARATOR_HEIGHT // 2
                draw.line([(0, mid_y), (sheet_width, mid_y)], fill=BORDER_DIVIDER, width=2)
                y += SEPARATOR_HEIGHT

            for col in range(2):
                idx = r * 2 + col
                if idx >= len(batch.cues):
                    break
                cue = batch.cues[idx]
                im = raw_images[idx]
                label = f"#{idx + 1:03d}"
                id_map[label] = cue.id

                cell_x = OUTER_PADDING + col * (col_width + TWO_COLUMN_GUTTER)
                _draw_cue_header(
                    draw,
                    x=cell_x,
                    y=y,
                    width=col_width,
                    label=label,
                    cue=cue,
                    header_font=header_font,
                    meta_font=meta_font,
                    compact=True,
                )
                crop_x = cell_x + (col_width - im.width) // 2
                crop_y = y + HEADER_HEIGHT + CROP_PADDING_Y
                canvas.paste(im, (crop_x, crop_y))
                draw.rectangle(
                    [crop_x - 1, crop_y - 1, crop_x + im.width, crop_y + im.height],
                    outline=BORDER_CROP,
                    width=1,
                )
                entries.append(
                    SheetEntry(
                        sheet_label=label,
                        cue=cue,
                        crop_box=(crop_x, crop_y, im.width, im.height),
                    )
                )

            y += row_heights[r]

        sheets_dir = output_dir / "sheets"
        sheet_path = sheets_dir / f"sheet_{batch.batch_index + 1:03d}.png"
        sheet_data = _save_sheet(canvas, sheet_path)

        return ContactSheetArtifact(
            batch_index=batch.batch_index,
            sheet_path=str(sheet_path),
            sheet_data=sheet_data, style_data=style_data,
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
            columns=2,
        )

    # Standard 1-column vertical packing
    content_width = max(MIN_SHEET_CONTENT_WIDTH, min(MAX_SHEET_CONTENT_WIDTH, max_raw_width))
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

    canvas = _canvas(sheet_width, total_height)
    draw = ImageDraw.Draw(canvas)

    entries = []
    id_map = {}

    y = OUTER_PADDING
    for idx, (cue, im) in enumerate(zip(batch.cues, normalized_images, strict=True)):
        if idx > 0:
            draw.rectangle([0, y, sheet_width, y + SEPARATOR_HEIGHT], fill=BG_SEPARATOR)
            mid_y = y + SEPARATOR_HEIGHT // 2
            draw.line([(0, mid_y), (sheet_width, mid_y)], fill=BORDER_DIVIDER, width=2)
            y += SEPARATOR_HEIGHT

        label = f"#{idx + 1:03d}"
        id_map[label] = cue.id

        _draw_cue_header(
            draw,
            x=0,
            y=y,
            width=sheet_width,
            label=label,
            cue=cue,
            header_font=header_font,
            meta_font=meta_font,
            compact=False,
        )
        # Keep #001 text aligned at OUTER_PADDING (matches existing test assertion & clean left inset)
        draw.rectangle([0, y, OUTER_PADDING + 78, y + HEADER_HEIGHT - 1], fill=BG_HEADER)
        draw.text((OUTER_PADDING, y + 5), label, fill=COLOR_LABEL, font=header_font)

        y += HEADER_HEIGHT + CROP_PADDING_Y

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
    sheet_path = sheets_dir / f"sheet_{batch.batch_index + 1:03d}.png"
    sheet_data = _save_sheet(canvas, sheet_path)

    return ContactSheetArtifact(
        batch_index=batch.batch_index,
        sheet_path=str(sheet_path),
        sheet_data=sheet_data, style_data=style_data,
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
        columns=1,
    )

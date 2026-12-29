"""Pure-Python Blu-ray PGS (.sup) bitmap subtitle decoder and synthetic test builder."""

from __future__ import annotations

import mmap
import struct
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Sequence

from PIL import Image

from .safety import confined_directory, trusted_roots
from multi_lock_on_system_worker.dvd_bitmap import (
    BG_RENDER_CANVAS,
    PNG_PADDING_PX,
    classify_spatial_placement,
    save_indexed_png,
)

PGS_MAGIC = b"PG"
SEG_PDS = 0x14  # Palette Definition Segment
SEG_ODS = 0x15  # Object Definition Segment
SEG_PCS = 0x16  # Presentation Composition Segment
SEG_WDS = 0x17  # Window Definition Segment
SEG_END = 0x80  # End of Display Set Segment


class PGSBitmapError(RuntimeError):
    """Raised when Blu-ray PGS (.sup) decoding fails."""


@dataclass(frozen=True)
class PGSCompositionObject:
    object_id: int
    window_id: int
    x: int
    y: int
    is_forced: bool = False
    is_cropped: bool = False
    crop_x: int = 0
    crop_y: int = 0
    crop_w: int = 0
    crop_h: int = 0


@dataclass(frozen=True)
class PGSDecodedObject:
    object_id: int
    width: int
    height: int
    indices: bytes  # 8-bit palette index per pixel, len == width * height


@dataclass
class _ActiveDisplayCue:
    start_ms: int
    x1: int
    y1: int
    x2: int
    y2: int
    image: Image.Image  # RGBA image positioned at (x1, y1)
    is_forced: bool


@dataclass(frozen=True)
class PGSCue:
    start_ms: int
    end_ms: int
    x1: int
    y1: int
    x2: int
    y2: int
    image: Image.Image  # RGBA
    is_forced: bool = False


# MARK: - Palette Conversion (BT.709 for HD / BT.601 for SD)


def pgs_ycbcr_to_rgb(y: int, cr: int, cb: int, *, use_bt709: bool = True) -> tuple[int, int, int]:
    """Converts Blu-ray PGS limited-range YCrCb to clamped 8-bit sRGB using BT.709 (HD) or BT.601 (SD)."""
    yf = 1.16438356 * (float(y) - 16.0)
    crf = float(cr) - 128.0
    cbf = float(cb) - 128.0
    if use_bt709:
        r = int(round(yf + 1.79274107 * crf))
        g = int(round(yf - 0.53290933 * crf - 0.21324861 * cbf))
        b = int(round(yf + 2.11240179 * cbf))
    else:
        r = int(round(yf + 1.59602678 * crf))
        g = int(round(yf - 0.81296765 * crf - 0.39176229 * cbf))
        b = int(round(yf + 2.01723214 * cbf))
    return (max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))


# MARK: - PGS RLE Codec


def _check_size(width: int, height: int) -> None:
    if not (0 < width <= 4096 and 0 < height <= 2160):
        raise PGSBitmapError("Invalid PGS dimensions (maximum 4096 × 2160).")


def decode_pgs_rle(rle_data: bytes, width: int, height: int) -> bytes:
    """Decodes Blu-ray PGS 8-bit RLE bitmap payload into a flat `width * height` palette-index byte array."""
    if width <= 0 or height <= 0:
        return b""

    _check_size(width, height)
    out = bytearray(width * height)
    data = memoryview(rle_data)
    n = len(data)
    pos = 0
    x = 0
    y = 0

    while pos < n and y < height:
        b0 = data[pos]
        pos += 1
        if b0 != 0:
            if x < width:
                out[y * width + x] = b0
                x += 1
            continue

        if pos >= n:
            break
        flag = data[pos]
        pos += 1

        if flag == 0:
            # End of line
            y += 1
            x = 0
            continue

        mode = flag & 0xC0
        if mode == 0x00:
            # Short run of color 0 (1..63)
            count = flag & 0x3F
            color = 0
        elif mode == 0x40:
            # Long run of color 0 (14-bit count)
            if pos >= n:
                break
            count = ((flag & 0x3F) << 8) | data[pos]
            pos += 1
            color = 0
        elif mode == 0x80:
            # Short run of explicit color
            if pos >= n:
                break
            count = flag & 0x3F
            color = data[pos]
            pos += 1
        else:
            # Long run of explicit color (14-bit count)
            if pos + 1 >= n:
                break
            count = ((flag & 0x3F) << 8) | data[pos]
            color = data[pos + 1]
            pos += 2

        if count <= 0:
            continue
        remaining_in_row = width - x
        if remaining_in_row > 0:
            fill_len = min(count, remaining_in_row)
            if color != 0:
                row_off = y * width + x
                out[row_off : row_off + fill_len] = bytes([color]) * fill_len
            x += fill_len

    return bytes(out)


def encode_pgs_rle(indices: Sequence[int], width: int, height: int) -> bytes:
    """Encodes a flat `width * height` 8-bit palette-index grid into valid Blu-ray PGS RLE bytes."""
    out = bytearray()
    for y in range(height):
        row = indices[y * width : (y + 1) * width]
        x = 0
        while x < width:
            color = int(row[x]) & 0xFF
            run = 1
            while x + run < width and (int(row[x + run]) & 0xFF) == color and run < 16383:
                run += 1

            if color == 0:
                if run <= 63:
                    out.extend([0x00, run])
                else:
                    out.extend([0x00, 0x40 | ((run >> 8) & 0x3F), run & 0xFF])
            else:
                if run == 1:
                    out.append(color)
                elif run <= 63:
                    out.extend([0x00, 0x80 | run, color])
                else:
                    out.extend([0x00, 0xC0 | ((run >> 8) & 0x3F), run & 0xFF, color])
            x += run
        # End-of-line marker
        out.extend([0x00, 0x00])
    return bytes(out)


# MARK: - PGS Binary Stream Parser


def _parse_pcs_payload(payload: bytes) -> dict[str, Any]:
    if len(payload) < 11:
        raise PGSBitmapError(f"Truncated PGS PCS segment ({len(payload)} bytes).")
    video_w, video_h, frame_rate, comp_num, comp_state, pal_update, pal_id, num_objs = struct.unpack_from(
        ">HHBHBBBB", payload, 0
    )
    offset = 11
    objects: list[PGSCompositionObject] = []
    for _ in range(num_objs):
        if offset + 8 > len(payload):
            break
        obj_id, win_id, flags, ox, oy = struct.unpack_from(">HBBHH", payload, offset)
        offset += 8
        is_forced = bool(flags & 0x40)
        is_cropped = bool(flags & 0x80)
        cx = cy = cw = ch = 0
        if is_cropped:
            if offset + 8 > len(payload):
                break
            cx, cy, cw, ch = struct.unpack_from(">HHHH", payload, offset)
            offset += 8
        objects.append(
            PGSCompositionObject(
                object_id=obj_id,
                window_id=win_id,
                x=ox,
                y=oy,
                is_forced=is_forced,
                is_cropped=is_cropped,
                crop_x=cx,
                crop_y=cy,
                crop_w=cw,
                crop_h=ch,
            )
        )
    return {
        "videoWidth": video_w,
        "videoHeight": video_h,
        "frameRate": frame_rate,
        "compositionNumber": comp_num,
        "compositionState": comp_state,
        "paletteUpdate": bool(pal_update),
        "paletteID": pal_id,
        "objects": objects,
    }


def _parse_pds_payload(payload: bytes, *, use_bt709: bool) -> tuple[int, dict[int, tuple[int, int, int, int]]]:
    if len(payload) < 2:
        raise PGSBitmapError("Truncated PGS PDS segment.")
    palette_id = payload[0]
    entries: dict[int, tuple[int, int, int, int]] = {}
    offset = 2
    while offset + 5 <= len(payload):
        entry_id, y_val, cr_val, cb_val, alpha = struct.unpack_from(">BBBBB", payload, offset)
        offset += 5
        r, g, b = pgs_ycbcr_to_rgb(y_val, cr_val, cb_val, use_bt709=use_bt709)
        entries[entry_id] = (r, g, b, alpha)
    return palette_id, entries


def _render_pgs_object_rgba(
    obj: PGSDecodedObject,
    palette: dict[int, tuple[int, int, int, int]],
    comp: PGSCompositionObject,
) -> tuple[Image.Image, int, int] | None:
    if obj.width <= 0 or obj.height <= 0:
        return None
    default_rgba = (0, 0, 0, 0)
    lut = [palette.get(i, default_rgba) for i in range(256)]
    indexed = Image.frombytes("P", (obj.width, obj.height), obj.indices)
    indexed.putpalette(bytes(channel for entry in lut for channel in entry), rawmode="RGBA")
    rgba = indexed.convert("RGBA")

    pos_x = comp.x
    pos_y = comp.y
    if comp.is_cropped and comp.crop_w > 0 and comp.crop_h > 0:
        left = max(0, min(obj.width, comp.crop_x))
        top = max(0, min(obj.height, comp.crop_y))
        right = max(left, min(obj.width, comp.crop_x + comp.crop_w))
        bottom = max(top, min(obj.height, comp.crop_y + comp.crop_h))
        if right <= left or bottom <= top:
            return None
        rgba = rgba.crop((left, top, right, bottom))

    bbox = rgba.getbbox()
    if bbox is None:
        return None
    bx1, by1, bx2, by2 = bbox
    cropped = rgba.crop(bbox)
    return cropped, pos_x + bx1, pos_y + by1


def _group_and_composite_objects(
    rendered: list[tuple[Image.Image, int, int, bool]],
    frame_height: int,
) -> list[_ActiveDisplayCue]:
    """Splits vertically separated objects (e.g. top sign + bottom dialogue) into distinct cues while
    compositing tightly stacked objects (e.g. 2-line subtitle split into two ODS strips) into one block."""
    if not rendered:
        return []

    # Sort top-to-bottom, left-to-right
    ordered = sorted(rendered, key=lambda item: (item[2], item[1]))
    merge_vertical_gap = max(48, int(round(frame_height * 0.08)))

    groups: list[list[tuple[Image.Image, int, int, bool]]] = []
    for item in ordered:
        img, ox, oy, forced = item
        oy2 = oy + img.height
        placed = False
        for group in groups:
            g_min_y = min(g[2] for g in group)
            g_max_y = max(g[2] + g[0].height for g in group)
            # Keep forced and non-forced cues separate if vertically separated; otherwise merge nearby lines.
            if oy <= g_max_y + merge_vertical_gap and oy2 >= g_min_y - merge_vertical_gap:
                group.append(item)
                placed = True
                break
        if not placed:
            groups.append([item])

    result: list[_ActiveDisplayCue] = []
    canvas_pixels = 0
    for group in groups:
        min_x = min(g[1] for g in group)
        min_y = min(g[2] for g in group)
        max_x = max(g[1] + g[0].width for g in group)
        max_y = max(g[2] + g[0].height for g in group)
        is_forced = any(g[3] for g in group)
        comp_w = max(1, max_x - min_x)
        comp_h = max(1, max_y - min_y)
        _check_size(comp_w, comp_h)
        canvas_pixels += comp_w * comp_h
        if canvas_pixels > 2 * 4096 * 2160:
            raise PGSBitmapError("PGS composite budget exceeded.")
        canvas = Image.new("RGBA", (comp_w, comp_h), (0, 0, 0, 0))
        for img, ox, oy, _ in group:
            canvas.alpha_composite(img, (ox - min_x, oy - min_y))
        result.append(
            _ActiveDisplayCue(
                start_ms=0,
                x1=min_x,
                y1=min_y,
                x2=max_x - 1,
                y2=max_y - 1,
                image=canvas,
                is_forced=is_forced,
            )
        )
    return result


def parse_pgs_sup(
    raw_bytes: bytes,
    *,
    forced_only: bool = False,
    on_cue: Callable[[PGSCue, int, int], None] | None = None,
) -> tuple[int, int, list[PGSCue]]:
    """Parses a complete Blu-ray PGS (`.sup`) binary buffer into positioned RGBA `PGSCue` objects."""
    if not raw_bytes:
        return (1920, 1080, [])

    data = raw_bytes
    n = len(data)
    pos = 0

    frame_width = 1920
    frame_height = 1080

    # Epoch-scoped state
    palettes: dict[int, dict[int, tuple[int, int, int, int]]] = {}
    objects: dict[int, PGSDecodedObject] = {}
    ods_fragments: dict[int, dict[str, Any]] = {}

    current_pcs: dict[str, Any] | None = None
    current_pts_ms: int = 0

    active_cues: list[_ActiveDisplayCue] = []
    finished_cues: list[PGSCue] = []

    def _close_active_cues(end_ms: int) -> None:
        nonlocal active_cues
        for cue in active_cues:
            resolved_end = end_ms if end_ms > cue.start_ms else cue.start_ms + 2500
            if not forced_only or cue.is_forced:
                finished = PGSCue(
                    start_ms=cue.start_ms,
                    end_ms=resolved_end,
                    x1=cue.x1,
                    y1=cue.y1,
                    x2=cue.x2,
                    y2=cue.y2,
                    image=cue.image,
                    is_forced=cue.is_forced,
                )
                if on_cue:
                    on_cue(finished, frame_width, frame_height)
                else:
                    finished_cues.append(finished)
        active_cues = []

    def _finalize_display_set() -> None:
        nonlocal current_pcs, active_cues
        if current_pcs is None:
            return
        pcs = current_pcs
        current_pcs = None

        comp_objs: list[PGSCompositionObject] = pcs["objects"]
        if not comp_objs:
            # Empty display set -> exact clear timestamp for active cue(s)
            _close_active_cues(current_pts_ms)
            return

        # Close any previously active display set cleanly at the new display set's PTS
        if active_cues:
            _close_active_cues(current_pts_ms)

        palette = palettes.get(pcs["paletteID"], {})
        rendered: list[tuple[Image.Image, int, int, bool]] = []
        display_pixels = 0
        for comp in comp_objs:
            obj = objects.get(comp.object_id)
            if obj is None:
                continue
            display_pixels += obj.width * obj.height
            if display_pixels > 2 * 4096 * 2160:
                raise PGSBitmapError("PGS display set too large.")
            out = _render_pgs_object_rgba(obj, palette, comp)
            if out is not None:
                img, ox, oy = out
                rendered.append((img, ox, oy, comp.is_forced))

        if not rendered:
            return

        grouped = _group_and_composite_objects(rendered, frame_height)
        for item in grouped:
            item.start_ms = current_pts_ms
        active_cues = grouped

    while pos + 13 <= n:
        if bytes(data[pos : pos + 2]) != PGS_MAGIC:
            # Scan forward to next PG sync header if padding/garbage precedes it
            next_idx = raw_bytes.find(PGS_MAGIC, pos + 1)
            if next_idx < 0:
                break
            pos = next_idx
            if pos + 13 > n:
                break

        pts_90k, _dts_90k, seg_type, seg_size = struct.unpack_from(">IIBH", data, pos + 2)
        seg_start = pos + 13
        seg_end = seg_start + seg_size
        if seg_end > n:
            break
        payload = bytes(data[seg_start:seg_end])
        pos = seg_end
        pts_ms = int(round(pts_90k / 90.0))

        if seg_type == SEG_PCS:
            pcs = _parse_pcs_payload(payload)
            _check_size(pcs["videoWidth"], pcs["videoHeight"])
            if pcs["videoWidth"] > 0 and pcs["videoHeight"] > 0:
                frame_width = pcs["videoWidth"]
                frame_height = pcs["videoHeight"]
            # Epoch Start (0x80) clears cached epoch palettes & objects cleanly
            if pcs["compositionState"] == 0x80:
                palettes.clear()
                objects.clear()
                ods_fragments.clear()
            current_pcs = pcs
            current_pts_ms = pts_ms

        elif seg_type == SEG_PDS:
            use_bt709 = frame_height >= 720
            pal_id, entries = _parse_pds_payload(payload, use_bt709=use_bt709)
            existing = palettes.setdefault(pal_id, {})
            existing.update(entries)

        elif seg_type == SEG_ODS:
            if len(payload) < 4:
                continue
            obj_id, _obj_ver, seq_flag = struct.unpack_from(">HBB", payload, 0)
            is_first = bool(seq_flag & 0x80)
            is_last = bool(seq_flag & 0x40)

            if is_first:
                if len(payload) < 11:
                    continue
                # 3-byte object_data_length covers (width(2) + height(2) + rle_data)
                obj_w, obj_h = struct.unpack_from(">HH", payload, 7)
                _check_size(obj_w, obj_h)
                ods_fragments[obj_id] = {
                    "width": obj_w,
                    "height": obj_h,
                    "chunks": bytearray(payload[11:]),
                }
            else:
                frag = ods_fragments.get(obj_id)
                if frag is not None:
                    frag["chunks"].extend(payload[4:])

            if (len(ods_fragments) > 256 or len(objects) > 256
                    or sum(len(f["chunks"]) for f in ods_fragments.values()) > 32 * 1024**2
                    or sum(len(o.indices) for o in objects.values()) > 64 * 1024**2):
                raise PGSBitmapError("PGS epoch budget exceeded.")
            if is_last and obj_id in ods_fragments:
                frag = ods_fragments.pop(obj_id)
                w = int(frag["width"])
                h = int(frag["height"])
                decoded_indices = decode_pgs_rle(bytes(frag["chunks"]), w, h)
                objects[obj_id] = PGSDecodedObject(
                    object_id=obj_id,
                    width=w,
                    height=h,
                    indices=decoded_indices,
                )

        elif seg_type == SEG_WDS:
            # Window definitions are informational; composition coordinates give exact canvas placement.
            continue

        elif seg_type == SEG_END:
            _finalize_display_set()

    # Flush any unclosed trailing cue cleanly with a sensible duration fallback
    if active_cues:
        _close_active_cues(active_cues[0].start_ms + 3000)

    return (frame_width, frame_height, finished_cues)


def render_pgs_cue_to_png(cue: PGSCue, output_path: Path) -> tuple[int, int]:
    """Renders a decoded Blu-ray PGS RGBA cue onto a padded dark high-contrast RGB PNG for Apple Vision & VLM OCR."""
    rgba = cue.image
    bbox = rgba.getbbox()
    if bbox is not None:
        rgba = rgba.crop(bbox)
    if rgba.height < 48 and rgba.width <= 2048:
        rgba = rgba.resize((rgba.width * 2, rgba.height * 2), Image.Resampling.LANCZOS)

    out_w = min(4096, rgba.width + PNG_PADDING_PX * 2)
    out_h = min(2160, rgba.height + PNG_PADDING_PX * 2)
    canvas = Image.new("RGBA", (out_w, out_h), (*BG_RENDER_CANVAS, 255))
    canvas.alpha_composite(rgba, ((out_w - rgba.width) // 2, (out_h - rgba.height) // 2))
    rgb_out = canvas.convert("RGB")
    output_path.parent.mkdir(parents=True, exist_ok=True)
    save_indexed_png(rgb_out, output_path)
    return rgb_out.size


def decode_pgs_subtitles(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
) -> dict[str, Any]:
    """Worker entry point decoding a `.sup` Blu-ray PGS file into crisp PNGs with exact timestamps & placement."""
    source_path = Path(str(payload.get("sourcePath") or ""))
    try:
        output_dir = confined_directory(payload.get("outputDir"), trusted_roots(), "pgs")
    except ValueError as exc:
        raise PGSBitmapError(f"Output folder rejected: {exc}") from exc
    forced_only = bool(payload.get("forcedOnly") or False)
    stream_id = int(payload.get("subtitleStreamID") if payload.get("subtitleStreamID") is not None else 0)

    if not source_path.is_file():
        raise PGSBitmapError(f"PGS subtitle file not found: {source_path}")

    if on_progress:
        on_progress(0.1, 0, 1, f"Parsing Blu-ray PGS segments in {source_path.name}…")

    cues_out: list[dict[str, Any]] = []

    def emit(cue: PGSCue, frame_w: int, frame_h: int) -> None:
        idx = len(cues_out) + 1
        filename = f"cue_{idx:04d}.png"
        out_path = output_dir / filename
        render_pgs_cue_to_png(cue, out_path)
        zone, is_typeset, norm_bounds = classify_spatial_placement(
            cue.x1, cue.y1, cue.x2, cue.y2, frame_w, frame_h
        )
        cues_out.append(
            {
                "index": idx,
                "startMs": cue.start_ms,
                "endMs": max(cue.start_ms + 100, cue.end_ms),
                "zone": zone,
                "isTypeset": is_typeset,
                "isForced": cue.is_forced,
                "cropFilename": filename,
                "cropPath": str(out_path),
                "typesetBounds": norm_bounds,
            }
        )
        if on_progress and idx % 50 == 0:
            on_progress(0.5, idx, idx, f"Rendered {idx} PGS cues…")

    with source_path.open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
        frame_w, frame_h, _ = parse_pgs_sup(data, forced_only=forced_only, on_cue=emit)
    total = len(cues_out)
    if on_progress:
        on_progress(1.0, total, total, f"Decoded {total} Blu-ray PGS subtitle cues.")

    return {
        "sourceKind": str(payload.get("sourceKind") or "pgs_sup"),
        "streamID": stream_id,
        "frameWidth": frame_w,
        "frameHeight": frame_h,
        "cues": cues_out,
    }


# MARK: - Synthetic Blu-ray PGS (.sup) Binary Builders (Used by Automated Verification Tests)


def build_pgs_segment(seg_type: int, pts_ms: int, payload: bytes, dts_ms: int = 0) -> bytes:
    """Packs one valid Blu-ray PGS segment (`PG` magic + 90 kHz PTS/DTS + type + size + payload)."""
    pts_90k = int(round(max(0, pts_ms) * 90.0))
    dts_90k = int(round(max(0, dts_ms) * 90.0))
    return PGS_MAGIC + struct.pack(">IIBH", pts_90k, dts_90k, seg_type & 0xFF, len(payload)) + payload


def build_synthetic_pgs_display_set(
    *,
    pts_ms: int,
    video_width: int = 1920,
    video_height: int = 1080,
    palette_entries: Sequence[tuple[int, int, int, int, int]] = (
        (0, 16, 128, 128, 0),
        (1, 235, 128, 128, 255),
        (2, 24, 128, 128, 255),
    ),
    objects: Sequence[dict[str, Any]] = (),
    composition_number: int = 0,
    composition_state: int = 0x80,
    split_ods_chunk_size: int | None = None,
) -> bytes:
    """Builds a complete PGS Display Set (`PCS` + `WDS` + `PDS` + 1+ `ODS` + `END`).
    Pass empty `objects` to emit an exact clear Display Set at `pts_ms`.
    Each object dict accepts: `object_id`, `width`, `height`, `indices`, `x`, `y`, `is_forced` (optional).
    """
    out = bytearray()

    # 1. PCS (0x16)
    pcs = bytearray(
        struct.pack(
            ">HHBHBBBB",
            video_width,
            video_height,
            0x10,  # 23.976 fps
            composition_number & 0xFFFF,
            composition_state & 0xFF,
            0x00,
            0x00,  # palette_id = 0
            len(objects),
        )
    )
    for idx, obj in enumerate(objects):
        flags = 0x40 if obj.get("is_forced") else 0x00
        pcs.extend(
            struct.pack(
                ">HBBHH",
                int(obj.get("object_id", idx)),
                int(obj.get("window_id", 0)),
                flags,
                int(obj.get("x", 0)),
                int(obj.get("y", 0)),
            )
        )
    out.extend(build_pgs_segment(SEG_PCS, pts_ms, bytes(pcs)))

    # 2. WDS (0x17)
    if objects:
        wds = bytearray([1])
        first = objects[0]
        wds.extend(
            struct.pack(
                ">BHHHH",
                0,
                int(first.get("x", 0)),
                int(first.get("y", 0)),
                int(first.get("width", 1)),
                int(first.get("height", 1)),
            )
        )
        out.extend(build_pgs_segment(SEG_WDS, pts_ms, bytes(wds)))

        # 3. PDS (0x14)
        pds = bytearray([0x00, 0x00])  # palette_id=0, version=0
        for entry_id, y_v, cr_v, cb_v, alpha in palette_entries:
            pds.extend(struct.pack(">BBBBB", entry_id, y_v, cr_v, cb_v, alpha))
        out.extend(build_pgs_segment(SEG_PDS, pts_ms, bytes(pds)))

        # 4. ODS (0x15), optionally fragmented across multiple ODS packets to test multi-fragment reassembly!
        for idx, obj in enumerate(objects):
            obj_id = int(obj.get("object_id", idx))
            w = int(obj["width"])
            h = int(obj["height"])
            rle = encode_pgs_rle(obj["indices"], w, h)
            total_obj_len = 4 + len(rle)
            len_3b = bytes([(total_obj_len >> 16) & 0xFF, (total_obj_len >> 8) & 0xFF, total_obj_len & 0xFF])

            if split_ods_chunk_size is None or len(rle) <= split_ods_chunk_size:
                ods_payload = struct.pack(">HBB", obj_id, 0, 0xC0) + len_3b + struct.pack(">HH", w, h) + rle
                out.extend(build_pgs_segment(SEG_ODS, pts_ms, ods_payload))
            else:
                chunks = [rle[i : i + split_ods_chunk_size] for i in range(0, len(rle), split_ods_chunk_size)]
                for c_idx, chunk in enumerate(chunks):
                    is_first = c_idx == 0
                    is_last = c_idx == len(chunks) - 1
                    seq_flag = (0x80 if is_first else 0x00) | (0x40 if is_last else 0x00)
                    if is_first:
                        ods_payload = struct.pack(">HBB", obj_id, 0, seq_flag) + len_3b + struct.pack(">HH", w, h) + chunk
                    else:
                        ods_payload = struct.pack(">HBB", obj_id, 0, seq_flag) + chunk
                    out.extend(build_pgs_segment(SEG_ODS, pts_ms, ods_payload))

    # 5. END (0x80)
    out.extend(build_pgs_segment(SEG_END, pts_ms, b""))
    return bytes(out)

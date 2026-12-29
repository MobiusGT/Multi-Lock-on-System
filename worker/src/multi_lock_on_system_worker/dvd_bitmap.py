"""Pure-Python DVD VobSub (.idx/.sub) and VOB+IFO (single .vob/.ifo & VIDEO_TS) bitmap subtitle decoder."""

from __future__ import annotations

import mmap
import tempfile
import os
import re
import struct
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Sequence

from PIL import Image

from .safety import confined_directory, trusted_roots
from multi_lock_on_system_worker.stage15_stt import canonical_iso639_2

# High-contrast fallback 16-color RGB palette when a lone .vob has no companion .ifo or .idx omits palette.
DEFAULT_HIGH_CONTRAST_PALETTE: list[tuple[int, int, int]] = [
    (0, 0, 0),        # 0: black outline / background
    (255, 255, 255),  # 1: crisp white fill
    (220, 220, 220),  # 2: light anti-alias edge
    (16, 16, 16),     # 3: dark border
    (255, 230, 80),   # 4: yellow highlight
    (128, 128, 128),  # 5: mid gray
    (56, 189, 248),   # 6: sky cyan
    (248, 113, 113),  # 7: coral red
    (74, 222, 128),   # 8: green
    (192, 192, 192),  # 9: silver
    (64, 64, 64),     # 10: charcoal
    (255, 255, 255),  # 11: white
    (240, 240, 240),  # 12: off-white
    (32, 32, 32),     # 13: dark gray
    (180, 180, 180),  # 14: gray
    (255, 255, 255),  # 15: white
]

BG_RENDER_CANVAS = (14, 18, 24)
PNG_PADDING_PX = 16

_IDX_SIZE_RE = re.compile(r"^size:\s*(\d+)\s*x\s*(\d+)", re.IGNORECASE)
_IDX_PALETTE_RE = re.compile(r"^palette:\s*(.+)$", re.IGNORECASE)
_IDX_ID_RE = re.compile(r"^id:\s*([A-Za-z0-9_-]+)\s*,\s*index:\s*(\d+)", re.IGNORECASE)
_IDX_TS_RE = re.compile(
    r"^timestamp:\s*([+-]?)(\d+):(\d+):(\d+):(\d+)\s*,\s*filepos:\s*([0-9a-fA-F]+)",
    re.IGNORECASE,
)
_IDX_DELAY_RE = re.compile(r"^delay:\s*([+-]?)(\d+):(\d+):(\d+):(\d+)", re.IGNORECASE)
_VTS_VOB_RE = re.compile(r"^VTS_(\d{2})_(\d)\.VOB$", re.IGNORECASE)


class DVDBitmapError(RuntimeError):
    """Raised when VobSub or DVD VOB/IFO decoding fails."""


@dataclass(frozen=True)
class DecodedSPU:
    start_ms: int
    end_ms: int
    x1: int
    y1: int
    x2: int
    y2: int
    width: int
    height: int
    pixels: bytearray  # 2-bit pixel values 0..3, length = width * height
    color_indices: tuple[int, int, int, int]  # palette index for pixel 0, 1, 2, 3
    alphas: tuple[int, int, int, int]         # 4-bit alpha (0..15) for pixel 0, 1, 2, 3
    is_forced: bool = False


@dataclass(frozen=True)
class VTSIFOInfo:
    vts_number: int
    ifo_path: str
    frame_width: int
    frame_height: int
    aspect_ratio: str
    audio_streams: list[dict[str, Any]]
    subtitle_streams: list[dict[str, Any]]
    pgcs: list[dict[str, Any]]


# MARK: - Palette & Color Utilities


def ycbcr_to_rgb(y: int, cr: int, cb: int) -> tuple[int, int, int]:
    """Converts ITU-R BT.601 DVD CLUT (Y, Cr, Cb) to clamped 8-bit sRGB (R, G, B)."""
    yf = float(y) - 16.0
    crf = float(cr) - 128.0
    cbf = float(cb) - 128.0
    r = int(round(1.164 * yf + 1.596 * crf))
    g = int(round(1.164 * yf - 0.813 * crf - 0.391 * cbf))
    b = int(round(1.164 * yf + 2.018 * cbf))
    return (max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))


def _decode_bcd(byte_val: int) -> int:
    return ((byte_val >> 4) & 0x0F) * 10 + (byte_val & 0x0F)


def _decode_dvd_duration_seconds(bcd_bytes: bytes) -> float:
    if len(bcd_bytes) < 4:
        return 0.0
    hours = _decode_bcd(bcd_bytes[0])
    minutes = _decode_bcd(bcd_bytes[1])
    seconds = _decode_bcd(bcd_bytes[2])
    fps_bits = (bcd_bytes[3] >> 6) & 0x03
    frames = _decode_bcd(bcd_bytes[3] & 0x3F)
    fps = 25.0 if fps_bits == 1 else 29.97
    return float(hours * 3600 + minutes * 60 + seconds) + (float(frames) / fps)


def _parse_iso_lang_2(raw: bytes) -> str:
    if len(raw) < 2:
        return "und"
    try:
        code = raw[:2].decode("ascii").strip("\x00 ").lower()
    except UnicodeDecodeError:
        return "und"
    if not code or not code.isalpha():
        return "und"
    return canonical_iso639_2(code)


# MARK: - Pure-Python VTS_XX_0.IFO Parser (Zero libdvdread Dependency)


def parse_vts_ifo(ifo_path: str | Path, *, vts_number: int = 1) -> VTSIFOInfo:
    """Parses a DVD-Video `VTS_XX_0.IFO` directly to extract PGCs, 16-color YCbCr->RGB CLUTs,
    video dimensions, subtitle stream languages (0x20..0x3F), and audio stream languages."""
    p = Path(ifo_path)
    data = p.read_bytes()
    if len(data) < 0x0300 or not data.startswith(b"DVDVIDEO-VTS"):
        raise DVDBitmapError(f"'{p.name}' is not a valid DVD-Video VTS IFO file (missing DVDVIDEO-VTS header).")

    # Video attributes at 0x0200 (uint16 BE)
    video_attr = struct.unpack_from(">H", data, 0x0200)[0]
    tv_system = (video_attr >> 12) & 0x03  # 0 = NTSC (720x480), 1 = PAL (720x576)
    aspect_bits = (video_attr >> 10) & 0x03
    frame_width = 720
    frame_height = 576 if tv_system == 1 else 480
    aspect_ratio = "16:9" if aspect_bits == 3 else "4:3"

    # Audio stream attributes: count at 0x0202, 8 bytes each starting at 0x0204 (max 8 streams)
    nr_audio = min(8, struct.unpack_from(">H", data, 0x0202)[0])
    audio_streams: list[dict[str, Any]] = []
    coding_names = {0: "AC3", 2: "MPEG1", 3: "MPEG2", 4: "LPCM", 6: "DTS"}
    for i in range(nr_audio):
        off = 0x0204 + i * 8
        if off + 8 > len(data):
            break
        b0, b1 = data[off], data[off + 1]
        coding = coding_names.get((b0 >> 5) & 0x07, "Audio")
        channels = (b1 & 0x07) + 1
        lang = _parse_iso_lang_2(data[off + 2 : off + 4])
        audio_streams.append(
            {
                "audioIndex": i,
                "language": lang,
                "codec": coding,
                "channels": channels,
                "label": f"Track {i + 1} — {lang.upper()}, {coding} {channels}ch",
            }
        )

    # Subpicture stream attributes: count at 0x0254, 6 bytes each starting at 0x0256 (max 32 streams)
    nr_subp = min(32, struct.unpack_from(">H", data, 0x0254)[0])
    subtitle_streams: list[dict[str, Any]] = []
    for i in range(nr_subp):
        off = 0x0256 + i * 6
        if off + 6 > len(data):
            break
        lang = _parse_iso_lang_2(data[off + 2 : off + 4])
        stream_id = 0x20 + i
        subtitle_streams.append(
            {
                "streamID": stream_id,
                "index": i,
                "language": lang,
                "label": f"Sub {i + 1} (0x{stream_id:02X}) — {lang.upper()}",
            }
        )

    # Program Chain Information Table (VTS_PGCIT) sector pointer at 0x00CC
    pgcit_sector = struct.unpack_from(">I", data, 0x00CC)[0]
    pgcit_offset = pgcit_sector * 2048
    pgcs: list[dict[str, Any]] = []

    if pgcit_sector > 0 and pgcit_offset + 8 <= len(data):
        nr_pgcs = struct.unpack_from(">H", data, pgcit_offset)[0]
        for pgc_idx in range(nr_pgcs):
            srp_off = pgcit_offset + 8 + pgc_idx * 8
            if srp_off + 8 > len(data):
                break
            pgc_rel = struct.unpack_from(">I", data, srp_off + 4)[0]
            pgc_off = pgcit_offset + pgc_rel
            if pgc_off + 0xE4 > len(data):
                continue

            duration_s = _decode_dvd_duration_seconds(data[pgc_off + 4 : pgc_off + 8])

            # 16-color YCbCr CLUT palette at pgc_off + 0xA4 (16 x 4 bytes: [0x00, Y, Cr, Cb])
            palette_rgb: list[tuple[int, int, int]] = []
            for color_idx in range(16):
                c_off = pgc_off + 0xA4 + color_idx * 4
                y_val = data[c_off + 1]
                cr_val = data[c_off + 2]
                cb_val = data[c_off + 3]
                palette_rgb.append(ycbcr_to_rgb(y_val, cr_val, cb_val))

            # Active subpicture stream IDs for this PGC (32 x 4 bytes at pgc_off + 0x1C)
            pgc_sub_ids: list[int] = []
            for s_idx in range(min(32, max(1, nr_subp))):
                s_off = pgc_off + 0x1C + s_idx * 4
                if s_off + 4 > len(data):
                    break
                ctrl = struct.unpack_from(">I", data, s_off)[0]
                if ctrl & 0x80000000:
                    # Prefer wide (bits 16..20) or 4:3 (bits 24..28) stream ID
                    wide_id = (ctrl >> 16) & 0x1F
                    normal_id = (ctrl >> 24) & 0x1F
                    chosen = wide_id if aspect_ratio == "16:9" else normal_id
                    pgc_sub_ids.append(0x20 + chosen)

            if not pgc_sub_ids and subtitle_streams:
                pgc_sub_ids = [s["streamID"] for s in subtitle_streams]

            pgcs.append(
                {
                    "pgcNumber": pgc_idx + 1,
                    "durationSeconds": round(duration_s, 3),
                    "paletteRGB": palette_rgb,
                    "subtitleStreamIDs": pgc_sub_ids,
                }
            )

    if not pgcs:
        pgcs.append(
            {
                "pgcNumber": 1,
                "durationSeconds": 0.0,
                "paletteRGB": list(DEFAULT_HIGH_CONTRAST_PALETTE),
                "subtitleStreamIDs": [s["streamID"] for s in subtitle_streams] or [0x20],
            }
        )

    return VTSIFOInfo(
        vts_number=vts_number,
        ifo_path=str(p),
        frame_width=frame_width,
        frame_height=frame_height,
        aspect_ratio=aspect_ratio,
        audio_streams=audio_streams,
        subtitle_streams=subtitle_streams,
        pgcs=pgcs,
    )


# MARK: - DVD SPU 2-Bit Interlaced RLE Decoder & Control Sequence Parser


class _NibbleReader:
    __slots__ = ("data", "pos", "end", "high")

    def __init__(self, data: bytes, start: int, end: int) -> None:
        self.data = data
        self.pos = start
        self.end = min(len(data), end)
        self.high = True

    def read_nibble(self) -> int:
        if self.pos >= self.end:
            return 0
        b = self.data[self.pos]
        if self.high:
            self.high = False
            return (b >> 4) & 0x0F
        self.high = True
        self.pos += 1
        return b & 0x0F

    def align_byte(self) -> None:
        if not self.high:
            self.high = True
            self.pos += 1


def decode_rle_field(
    data: bytes,
    start_offset: int,
    end_offset: int,
    width: int,
    height: int,
    row_start: int,
    pixels: bytearray,
) -> None:
    """Decodes one interlaced field (even or odd scanlines) of DVD 2-bit RLE subpicture data."""
    reader = _NibbleReader(data, start_offset, end_offset)
    y = row_start
    while y < height and reader.pos < reader.end:
        x = 0
        row_offset = y * width
        while x < width and reader.pos < reader.end:
            n0 = reader.read_nibble()
            if n0 & 0x0C:
                # 1-nibble code: count = 1..3
                count = n0 >> 2
                color = n0 & 0x03
            else:
                v = (n0 << 4) | reader.read_nibble()
                if v & 0x30:
                    # 2-nibble code: count = 4..15
                    count = v >> 2
                    color = v & 0x03
                else:
                    v = (v << 4) | reader.read_nibble()
                    if v & 0xC0:
                        # 3-nibble code: count = 16..63
                        count = v >> 2
                        color = v & 0x03
                    else:
                        v = (v << 4) | reader.read_nibble()
                        # 4-nibble code: count = 0 means fill rest of scanline; else 64..255
                        count = v >> 2
                        color = v & 0x03
                        if count == 0:
                            count = width - x
            run_end = min(width, x + count)
            for px in range(x, run_end):
                pixels[row_offset + px] = color
            x = run_end
        reader.align_byte()
        y += 2


def parse_spu_packet(spu_bytes: bytes, *, base_pts_ms: int, fallback_duration_ms: int = 3000) -> DecodedSPU | None:
    """Parses a complete DVD SPU packet (control sequences + 2-bit interlaced RLE bitmap)."""
    if len(spu_bytes) < 4:
        return None
    spu_size, ctrl_offset = struct.unpack_from(">HH", spu_bytes, 0)
    if ctrl_offset < 4 or ctrl_offset >= len(spu_bytes):
        return None

    limit = min(len(spu_bytes), spu_size) if spu_size >= 4 else len(spu_bytes)

    color_indices: tuple[int, int, int, int] = (0, 1, 2, 3)
    alphas: tuple[int, int, int, int] = (0, 15, 15, 15)
    x1, y1, x2, y2 = 0, 0, 0, 0
    top_offset = 0
    bottom_offset = 0
    start_delay_ms = 0
    stop_delay_ms: int | None = None
    is_forced = False

    seq_pos = ctrl_offset
    visited: set[int] = set()
    while seq_pos + 4 <= limit and seq_pos not in visited:
        visited.add(seq_pos)
        stm, next_seq = struct.unpack_from(">HH", spu_bytes, seq_pos)
        delay_ms = int(round((stm * 1024.0) / 90.0))
        cmd_pos = seq_pos + 4

        while cmd_pos < limit:
            cmd = spu_bytes[cmd_pos]
            cmd_pos += 1
            if cmd == 0xFF:  # CMD_END
                break
            elif cmd == 0x00:  # FSTA_DSP (forced display start)
                is_forced = True
                start_delay_ms = delay_ms
            elif cmd == 0x01:  # STA_DSP (normal display start)
                start_delay_ms = delay_ms
            elif cmd == 0x02:  # STP_DSP (stop display)
                stop_delay_ms = delay_ms
            elif cmd == 0x03:  # SET_COLOR (2 bytes: e2, e1, p, b)
                if cmd_pos + 2 > limit:
                    break
                b0, b1 = spu_bytes[cmd_pos], spu_bytes[cmd_pos + 1]
                cmd_pos += 2
                # Pixel 3 = high nibble b0, Pixel 2 = low nibble b0, Pixel 1 = high nibble b1, Pixel 0 = low nibble b1
                color_indices = (b1 & 0x0F, (b1 >> 4) & 0x0F, b0 & 0x0F, (b0 >> 4) & 0x0F)
            elif cmd == 0x04:  # SET_CONTR (2 bytes: alpha3, alpha2, alpha1, alpha0)
                if cmd_pos + 2 > limit:
                    break
                b0, b1 = spu_bytes[cmd_pos], spu_bytes[cmd_pos + 1]
                cmd_pos += 2
                alphas = (b1 & 0x0F, (b1 >> 4) & 0x0F, b0 & 0x0F, (b0 >> 4) & 0x0F)
            elif cmd == 0x05:  # SET_DAREA (6 bytes: x1, x2, y1, y2)
                if cmd_pos + 6 > limit:
                    break
                b = spu_bytes[cmd_pos : cmd_pos + 6]
                cmd_pos += 6
                x1 = (b[0] << 4) | ((b[1] >> 4) & 0x0F)
                x2 = ((b[1] & 0x0F) << 8) | b[2]
                y1 = (b[3] << 4) | ((b[4] >> 4) & 0x0F)
                y2 = ((b[4] & 0x0F) << 8) | b[5]
            elif cmd == 0x06:  # SET_DSPXA (4 bytes: top field offset, bottom field offset)
                if cmd_pos + 4 > limit:
                    break
                top_offset, bottom_offset = struct.unpack_from(">HH", spu_bytes, cmd_pos)
                cmd_pos += 4
            elif cmd == 0x07:  # CHG_COLCON (2-byte length + variable table)
                if cmd_pos + 2 > limit:
                    break
                chg_len = struct.unpack_from(">H", spu_bytes, cmd_pos)[0]
                cmd_pos += max(2, chg_len)
            else:
                break

        if next_seq == seq_pos or next_seq >= limit:
            break
        seq_pos = next_seq

    width = x2 - x1 + 1
    height = y2 - y1 + 1
    if width <= 0 or height <= 0 or width > 1920 or height > 1080:
        return None
    if top_offset < 4 or top_offset >= ctrl_offset:
        return None

    pixels = bytearray(width * height)
    top_end = bottom_offset if bottom_offset > top_offset else ctrl_offset
    bottom_end = top_offset if (4 <= bottom_offset < top_offset) else ctrl_offset
    decode_rle_field(spu_bytes, top_offset, top_end, width, height, 0, pixels)
    if 4 <= bottom_offset < ctrl_offset and height > 1:
        decode_rle_field(spu_bytes, bottom_offset, bottom_end, width, height, 1, pixels)

    start_ms = max(0, base_pts_ms + start_delay_ms)
    if stop_delay_ms is not None and stop_delay_ms > start_delay_ms:
        end_ms = base_pts_ms + stop_delay_ms
    else:
        end_ms = start_ms + max(500, fallback_duration_ms)

    return DecodedSPU(
        start_ms=start_ms,
        end_ms=end_ms,
        x1=x1,
        y1=y1,
        x2=x2,
        y2=y2,
        width=width,
        height=height,
        pixels=pixels,
        color_indices=color_indices,
        alphas=alphas,
        is_forced=is_forced,
    )


# MARK: - MPEG-2 Program Stream Private Stream 1 (0xBD) Extractor


def _parse_pes_pts_ms(header: bytes) -> int | None:
    if len(header) < 5:
        return None
    p0, p1, p2, p3, p4 = header[0], header[1], header[2], header[3], header[4]
    pts = (
        (((p0 >> 1) & 0x07) << 30)
        | (p1 << 22)
        | (((p2 >> 1) & 0x7F) << 15)
        | (p3 << 7)
        | ((p4 >> 1) & 0x7F)
    )
    return int(round(pts / 90.0))


def extract_spus_from_mpeg2_ps(
    data: bytes,
    *,
    target_stream_id: int | None = None,
) -> list[tuple[int, int, bytes]]:
    """Extracts complete `(stream_id, pts_ms, spu_bytes)` packets from MPEG-2 PS Private Stream 1 (0xBD) data."""
    n = len(data)
    pos = 0
    # Per-stream assembly buffer: stream_id -> [pts_ms, expected_size, bytearray]
    assembling: dict[int, list[Any]] = {}
    completed: list[tuple[int, int, bytes]] = []
    packet_bytes = 0

    while True:
        idx = data.find(b"\x00\x00\x01\xbd", pos)
        if idx < 0 or idx + 9 > n:
            break
        pes_len = struct.unpack_from(">H", data, idx + 4)[0]
        if pes_len < 4:
            pos = idx + 4
            continue
        packet_end = min(n, idx + 6 + pes_len)
        flags2 = data[idx + 7]
        header_len = data[idx + 8]
        payload_start = idx + 9 + header_len
        if payload_start >= packet_end:
            pos = packet_end
            continue

        pts_ms: int | None = None
        if (flags2 & 0x80) != 0 and idx + 14 <= packet_end:
            pts_ms = _parse_pes_pts_ms(data[idx + 9 : idx + 14])

        substream_id = data[payload_start]
        pos = packet_end

        if not (0x20 <= substream_id <= 0x3F):
            continue
        if target_stream_id is not None and substream_id != target_stream_id:
            continue

        chunk = data[payload_start + 1 : packet_end]
        if not chunk:
            continue

        state = assembling.get(substream_id)
        if state is None:
            if len(chunk) < 2:
                continue
            expected_size = struct.unpack_from(">H", chunk, 0)[0]
            if expected_size < 4:
                continue
            buf = bytearray(chunk)
            assembling[substream_id] = [pts_ms or 0, expected_size, buf]
        else:
            if pts_ms is not None and state[0] == 0:
                state[0] = pts_ms
            state[2].extend(chunk)

        state = assembling[substream_id]
        if len(state[2]) >= state[1]:
            expected_size = state[1]
            packet_bytes += expected_size
            if packet_bytes > 256 * 1024**2 or len(completed) >= 200_000:
                raise DVDBitmapError("Too many DVD packets.")
            completed.append((substream_id, int(state[0]), bytes(state[2][:expected_size])))
            del assembling[substream_id]

    return completed


# MARK: - VobSub (.idx + .sub) Parser


def _parse_idx_timestamp_ms(sign: str, h: str, m: str, s: str, ms: str) -> int:
    total = ((int(h) * 3600 + int(m) * 60 + int(s)) * 1000) + int(ms)
    return -total if sign == "-" else total


def parse_vobsub_idx(idx_path: str | Path) -> dict[str, Any]:
    """Parses a VobSub `.idx` file for frame dimensions, 16-color palette, language tracks, and timestamp/filepos entries."""
    p = Path(idx_path)
    if p.is_symlink() or not p.is_file() or p.stat().st_size > 16 * 1024**2:
        raise DVDBitmapError("Expected a regular IDX file up to 16 MiB.")
    entry_count = 0
    text = p.read_text(encoding="utf-8", errors="replace")

    frame_w, frame_h = 720, 480
    palette: list[tuple[int, int, int]] = list(DEFAULT_HIGH_CONTRAST_PALETTE)
    tracks: list[dict[str, Any]] = []
    current_track: dict[str, Any] | None = None
    delay_ms = 0

    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue

        m_size = _IDX_SIZE_RE.match(line)
        if m_size:
            frame_w = max(160, int(m_size.group(1)))
            frame_h = max(120, int(m_size.group(2)))
            continue

        m_pal = _IDX_PALETTE_RE.match(line)
        if m_pal:
            parsed_colors: list[tuple[int, int, int]] = []
            for tok in m_pal.group(1).split(","):
                hx = tok.strip().lstrip("#")
                if len(hx) == 6:
                    try:
                        parsed_colors.append((int(hx[0:2], 16), int(hx[2:4], 16), int(hx[4:6], 16)))
                    except ValueError:
                        parsed_colors.append((255, 255, 255))
            if len(parsed_colors) == 16:
                palette = parsed_colors
            continue

        m_id = _IDX_ID_RE.match(line)
        if m_id:
            lang = canonical_iso639_2(m_id.group(1))
            t_idx = int(m_id.group(2))
            delay_ms = 0
            current_track = {
                "index": t_idx,
                "streamID": 0x20 + t_idx,
                "language": lang,
                "label": f"Sub {t_idx + 1} (0x{0x20 + t_idx:02X}) — {lang.upper()}",
                "entries": [],
            }
            tracks.append(current_track)
            continue

        m_delay = _IDX_DELAY_RE.match(line)
        if m_delay:
            delay_ms = _parse_idx_timestamp_ms(*m_delay.groups())
            continue

        m_ts = _IDX_TS_RE.match(line)
        if m_ts:
            if current_track is None:
                current_track = {
                    "index": 0,
                    "streamID": 0x20,
                    "language": "und",
                    "label": "Sub 1 (0x20) — UND",
                    "entries": [],
                }
                tracks.append(current_track)
            ts_ms = max(0, _parse_idx_timestamp_ms(*m_ts.groups()[:5]) + delay_ms)
            filepos = int(m_ts.group(6), 16)
            entry_count += 1
            if entry_count > 200_000:
                raise DVDBitmapError("Too many IDX entries.")
            current_track["entries"].append({"timestampMs": ts_ms, "filepos": filepos})

    return {
        "frameWidth": frame_w,
        "frameHeight": frame_h,
        "paletteRGB": palette,
        "tracks": tracks,
    }


# MARK: - Matroska EBML Embedded VobSub (S_VOBSUB) Parser


def _read_ebml_id(data: bytes | memoryview, pos: int, end: int) -> tuple[int, int] | None:
    if pos >= end:
        return None
    first = data[pos]
    if first == 0:
        return None
    length = 1
    mask = 0x80
    while length <= 4 and (first & mask) == 0:
        mask >>= 1
        length += 1
    if length > 4 or pos + length > end:
        return None
    val = 0
    for i in range(length):
        val = (val << 8) | data[pos + i]
    return val, pos + length


def _read_ebml_vint(data: bytes | memoryview, pos: int, end: int) -> tuple[int, int, bool] | None:
    """Returns `(value, next_pos, is_unknown_size)` for an EBML VINT data size or track number."""
    if pos >= end:
        return None
    first = data[pos]
    if first == 0:
        return None
    length = 1
    mask = 0x80
    while length <= 8 and (first & mask) == 0:
        mask >>= 1
        length += 1
    if length > 8 or pos + length > end:
        return None
    val = first & (mask - 1)
    all_ones = (1 << (7 * length)) - 1
    for i in range(1, length):
        val = (val << 8) | data[pos + i]
    return val, pos + length, (val == all_ones)


def _read_uint_be(data: bytes | memoryview, start: int, end: int) -> int:
    if not 0 <= start <= end <= len(data) or end - start > 8:
        raise DVDBitmapError("Invalid EBML integer.")
    val = 0
    for b in data[start:end]:
        val = (val << 8) | b
    return val


def _iter_ebml_children(data: bytes | memoryview, start: int, end: int):
    pos = start
    while pos < end:
        id_res = _read_ebml_id(data, pos, end)
        if id_res is None:
            break
        elem_id, pos = id_res
        size_res = _read_ebml_vint(data, pos, end)
        if size_res is None:
            break
        size, pos, is_unknown = size_res
        child_end = end if is_unknown else min(end, pos + size)
        yield elem_id, pos, child_end
        if is_unknown:
            break
        pos = child_end


def _parse_vobsub_codec_private_text(text: str) -> tuple[int, int, list[tuple[int, int, int]]]:
    frame_w, frame_h = 720, 480
    palette = list(DEFAULT_HIGH_CONTRAST_PALETTE)
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        m_size = _IDX_SIZE_RE.match(line)
        if m_size:
            frame_w = max(160, int(m_size.group(1)))
            frame_h = max(120, int(m_size.group(2)))
            continue
        m_pal = _IDX_PALETTE_RE.match(line)
        if m_pal:
            parsed: list[tuple[int, int, int]] = []
            for tok in m_pal.group(1).split(","):
                hx = tok.strip().lstrip("#")
                if len(hx) == 6:
                    try:
                        parsed.append((int(hx[0:2], 16), int(hx[2:4], 16), int(hx[4:6], 16)))
                    except ValueError:
                        parsed.append((255, 255, 255))
            if len(parsed) == 16:
                palette = parsed
    return frame_w, frame_h, palette


def parse_mkv_vobsub(mkv_path: str | Path, *, on_spu: Callable[..., None] | None = None) -> dict[str, Any]:
    """Pure-Python Matroska EBML parser for subtitle-only `.mkv` files carrying `S_VOBSUB` (`dvd_subtitle`).
    Extracts `CodecPrivate` (`.idx` size + 16-color palette) and every `Cluster`/`SimpleBlock`/`BlockGroup`
    timestamp + zlib-compressed or raw SPU packet directly into `DecodedSPU` objects."""
    with Path(mkv_path).open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
        return _parse_mkv(data, on_spu)


def _parse_mkv(mv: mmap.mmap, on_spu: Callable[..., None] | None) -> dict[str, Any]:
    n = len(mv)
    total = 0
    timestamp_scale_ns = 1_000_000  # Matroska default: 1 tick = 1 ms
    codec_private_text = ""
    comp_algo: int | None = None
    header_strip_prefix = b""
    target_track_num: int | None = None

    raw_blocks: list[tuple[int, int | None, bytes]] = []  # (pts_ms, duration_ms, spu_bytes)

    def _decode_block_payload(block_start: int, block_end: int, cluster_ts: int, duration_ticks: int | None) -> None:
        nonlocal total
        tr_res = _read_ebml_vint(mv, block_start, block_end)
        if tr_res is None:
            return
        track_num, p, _ = tr_res
        if target_track_num is None or track_num != target_track_num:
            return
        if p + 3 > block_end:
            return
        rel_ts = struct.unpack_from(">h", mv, p)[0]
        flags = mv[p + 2]
        lacing = (flags >> 1) & 0x03
        if block_end - p - 3 > 65536 + 64:
            raise DVDBitmapError("Oversized VobSub block.")
        payload_bytes = mv[p + 3 : block_end]
        if lacing != 0 or not payload_bytes:
            return

        # Decompress Matroska ContentEncoding (zlib algo=0 or header-stripping algo=3)
        if comp_algo == 0 or (comp_algo is None and payload_bytes[:2] in (b"\x78\x01", b"\x78\x5e", b"\x78\x9c", b"\x78\xda")):
            decoder = zlib.decompressobj()
            try:
                payload_bytes = decoder.decompress(payload_bytes, 65537)
            except zlib.error as exc:
                raise DVDBitmapError("Invalid zlib subtitle block.") from exc
            if decoder.unconsumed_tail or decoder.unused_data or not decoder.eof:
                raise DVDBitmapError("Truncated or oversized zlib subtitle block.")
        elif comp_algo == 3:
            payload_bytes = header_strip_prefix + payload_bytes
        total += len(payload_bytes)
        if len(payload_bytes) > 65536 or total > 16 * 1024**2 or len(raw_blocks) >= 200_000:
            raise DVDBitmapError("VobSub block budget exceeded.")

        abs_ticks = max(0, cluster_ts + rel_ts)
        pts_ms = int(round((abs_ticks * timestamp_scale_ns) / 1_000_000.0))
        dur_ms = (
            int(round((duration_ticks * timestamp_scale_ns) / 1_000_000.0))
            if duration_ticks is not None and duration_ticks > 0
            else None
        )
        if pts_ms > 604_800_000 or (dur_ms is not None and dur_ms > 604_800_000):
            raise DVDBitmapError("Invalid Matroska subtitle timestamp.")
        raw_blocks.append((pts_ms, dur_ms, payload_bytes))

    for top_id, top_start, top_end in _iter_ebml_children(mv, 0, n):
        if top_id != 0x18538067:  # Segment
            continue
        for seg_id, seg_start, seg_end in _iter_ebml_children(mv, top_start, top_end):
            if seg_id == 0x1549A966:  # Info
                for info_id, i_start, i_end in _iter_ebml_children(mv, seg_start, seg_end):
                    if info_id == 0x2AD7B1:  # TimestampScale
                        val = _read_uint_be(mv, i_start, i_end)
                        if val > 0:
                            timestamp_scale_ns = val
            elif seg_id == 0x1654AE6B:  # Tracks
                for tr_id, tr_start, tr_end in _iter_ebml_children(mv, seg_start, seg_end):
                    if tr_id != 0xAE:  # TrackEntry
                        continue
                    t_num: int | None = None
                    t_codec = ""
                    t_priv = ""
                    t_algo: int | None = None
                    t_strip = b""
                    for field_id, f_start, f_end in _iter_ebml_children(mv, tr_start, tr_end):
                        if field_id == 0xD7:  # TrackNumber
                            t_num = _read_uint_be(mv, f_start, f_end)
                        elif field_id == 0x86:  # CodecID
                            t_codec = mv[f_start:min(f_end, f_start + 128)].decode("ascii", errors="ignore").strip("\x00")
                        elif field_id == 0x63A2:  # CodecPrivate
                            t_priv = mv[f_start:min(f_end, f_start + 262144)].decode("utf-8", errors="replace")
                        elif field_id == 0x6D80:  # ContentEncodings
                            for enc_id, e_start, e_end in _iter_ebml_children(mv, f_start, f_end):
                                if enc_id != 0x6240:  # ContentEncoding
                                    continue
                                for ce_id, c_start, c_end in _iter_ebml_children(mv, e_start, e_end):
                                    if ce_id == 0x5034:  # ContentCompression
                                        t_algo = 0  # Matroska spec default algo = 0 (zlib)
                                        for cc_id, cc_start, cc_end in _iter_ebml_children(mv, c_start, c_end):
                                            if cc_id == 0x4254:  # ContentCompAlgo
                                                t_algo = _read_uint_be(mv, cc_start, cc_end)
                                            elif cc_id == 0x4255:  # ContentCompSettings
                                                t_strip = mv[cc_start:min(cc_end, cc_start + 65537)]
                    if t_codec == "S_VOBSUB" and t_num and target_track_num is None:
                        target_track_num = t_num
                        codec_private_text = t_priv
                        comp_algo = t_algo
                        header_strip_prefix = t_strip
            elif seg_id == 0x1F43B675:  # Cluster
                cluster_ts = 0
                for cl_id, c_start, c_end in _iter_ebml_children(mv, seg_start, seg_end):
                    if cl_id == 0xE7:  # Timestamp
                        cluster_ts = _read_uint_be(mv, c_start, c_end)
                    elif cl_id == 0xA3:  # SimpleBlock
                        _decode_block_payload(c_start, c_end, cluster_ts, None)
                    elif cl_id == 0xA0:  # BlockGroup
                        blk_span: tuple[int, int] | None = None
                        blk_dur: int | None = None
                        for bg_id, bg_start, bg_end in _iter_ebml_children(mv, c_start, c_end):
                            if bg_id == 0xA1:  # Block
                                blk_span = (bg_start, bg_end)
                            elif bg_id == 0x9B:  # BlockDuration
                                blk_dur = _read_uint_be(mv, bg_start, bg_end)
                        if blk_span is not None:
                            _decode_block_payload(blk_span[0], blk_span[1], cluster_ts, blk_dur)

    if target_track_num is None:
        raise DVDBitmapError("No S_VOBSUB track found.")
    frame_w, frame_h, palette_rgb = _parse_vobsub_codec_private_text(codec_private_text)
    decoded_spus: list[DecodedSPU] = []
    for idx, (pts_ms, dur_ms, spu_bytes) in enumerate(raw_blocks):
        if dur_ms is not None and dur_ms > 0:
            fallback_dur = dur_ms
        elif idx + 1 < len(raw_blocks):
            fallback_dur = max(600, min(5000, raw_blocks[idx + 1][0] - pts_ms))
        else:
            fallback_dur = 3000
        spu = parse_spu_packet(spu_bytes, base_pts_ms=pts_ms, fallback_duration_ms=fallback_dur)
        if spu is not None:
            if on_spu:
                on_spu(spu, frame_w, frame_h, palette_rgb)
            else:
                decoded_spus.append(spu)

    return {
        "frameWidth": frame_w,
        "frameHeight": frame_h,
        "paletteRGB": palette_rgb,
        "spus": decoded_spus,
    }


# MARK: - Spatial Placement & Crisp High-Contrast PNG Renderer


def classify_spatial_placement(
    x1: int,
    y1: int,
    x2: int,
    y2: int,
    frame_w: int,
    frame_h: int,
) -> tuple[str, bool, dict[str, float]]:
    """Classifies DVD bitmap bounding box into `(zone, is_typeset, normalized_bounds)`:
    - Upper ~25% centered -> zone='top', is_typeset=False (\\an8)
    - Lower standard dialogue -> zone='bottom', is_typeset=False
    - Mid-screen or significantly off-center -> is_typeset=True with exact (x, y, width, height) preserved!
    """
    fw = float(max(1, frame_w))
    fh = float(max(1, frame_h))
    nx = max(0.0, min(1.0, float(x1) / fw))
    ny = max(0.0, min(1.0, float(y1) / fh))
    nw = max(0.01, min(1.0 - nx, float(x2 - x1 + 1) / fw))
    nh = max(0.01, min(1.0 - ny, float(y2 - y1 + 1) / fh))

    center_x = nx + nw / 2.0
    center_y = ny + nh / 2.0
    off_center = abs(center_x - 0.5) > 0.22

    if center_y <= 0.28:
        zone = "top"
        is_typeset = off_center
    elif center_y >= 0.62 and not off_center:
        zone = "bottom"
        is_typeset = False
    else:
        zone = "top" if center_y < 0.50 else "bottom"
        is_typeset = True

    return (
        zone,
        is_typeset,
        {
            "x": round(nx, 5),
            "y": round(ny, 5),
            "width": round(nw, 5),
            "height": round(nh, 5),
        },
    )


def save_indexed_png(image: Image.Image, output_path: Path) -> None:
    if output_path.is_symlink() or output_path.parent.is_symlink():
        raise DVDBitmapError("Refusing symlinked bitmap output.")
    with tempfile.NamedTemporaryFile(dir=output_path.parent, delete=False) as file:
        tmp = Path(file.name)
    try:
        image.convert("P", palette=Image.Palette.ADAPTIVE).save(tmp, format="PNG")
        os.replace(tmp, output_path)
    finally:
        tmp.unlink(missing_ok=True)


def render_spu_to_png(
    spu: DecodedSPU,
    palette_rgb: Sequence[tuple[int, int, int]],
    output_path: Path,
) -> tuple[int, int]:
    """Renders a decoded 2-bit SPU bitmap onto a clean, padded, high-contrast PNG for Apple Vision & VLM OCR."""
    pal = list(palette_rgb) if len(palette_rgb) >= 16 else list(DEFAULT_HIGH_CONTRAST_PALETTE)
    color_table: list[tuple[int, int, int, int]] = []
    for p_idx in range(4):
        pal_idx = spu.color_indices[p_idx] & 0x0F
        r, g, b = pal[pal_idx]
        alpha = min(255, max(0, spu.alphas[p_idx] * 17))
        color_table.append((r, g, b, alpha))

    # Fallback visibility guard: if every pixel alpha decoded to 0, keep pixel values 1..3 opaque.
    if all(a == 0 for (_, _, _, a) in color_table):
        color_table = [
            (0, 0, 0, 0),
            (255, 255, 255, 255),
            (215, 215, 215, 255),
            (18, 18, 18, 255),
        ]

    indexed = Image.frombytes("P", (spu.width, spu.height), bytes(spu.pixels))
    indexed.putpalette(bytes(channel for entry in color_table for channel in entry), rawmode="RGBA")
    rgba = indexed.convert("RGBA")

    # Trim fully transparent margin around glyphs so PNG stays crisp and tight.
    bbox = rgba.getbbox()
    if bbox is not None:
        rgba = rgba.crop(bbox)

    # Upscale tiny DVD SD bitmaps cleanly (2x Lanczos) so thin serifs/punctuation read razor-sharp in Apple Vision.
    if rgba.height < 48:
        rgba = rgba.resize((rgba.width * 2, rgba.height * 2), Image.Resampling.LANCZOS)

    out_w = rgba.width + PNG_PADDING_PX * 2
    out_h = rgba.height + PNG_PADDING_PX * 2
    canvas = Image.new("RGBA", (out_w, out_h), (*BG_RENDER_CANVAS, 255))
    canvas.alpha_composite(rgba, (PNG_PADDING_PX, PNG_PADDING_PX))
    rgb_out = canvas.convert("RGB")

    output_path.parent.mkdir(parents=True, exist_ok=True)
    save_indexed_png(rgb_out, output_path)
    return rgb_out.size


# MARK: - DVD Inspection & Unified Decode Entry Points


def _discover_vts_vobs(video_ts_dir: Path, vts_number: int) -> list[str]:
    prefix = f"VTS_{vts_number:02d}_"
    vobs: list[Path] = []
    for child in sorted(video_ts_dir.iterdir(), key=lambda c: c.name.upper()):
        if not child.is_file():
            continue
        upper = child.name.upper()
        m = _VTS_VOB_RE.match(upper)
        if m and int(m.group(1)) == vts_number and int(m.group(2)) >= 1:
            vobs.append(child)
    return [str(v) for v in vobs]


def inspect_dvd_source(payload: dict[str, Any]) -> dict[str, Any]:
    """Inspects a VobSub (.idx), single .vob (+ optional .ifo), or full DVD VIDEO_TS folder."""
    source_kind = str(payload.get("sourceKind") or "dvd_video_ts")
    source_path = Path(str(payload.get("sourcePath") or ""))
    companion_ifo = str(payload.get("companionIFOPath") or "").strip()

    if not source_path.exists():
        raise DVDBitmapError(f"Subtitle source not found: {source_path}")

    if source_kind == "vobsub_pair" or source_path.suffix.lower() == ".idx":
        parsed = parse_vobsub_idx(source_path)
        tracks = [
            {
                "streamID": t["streamID"],
                "index": t["index"],
                "language": t["language"],
                "label": f"{t['label']} ({len(t['entries'])} cues)",
                "cueCount": len(t["entries"]),
            }
            for t in parsed["tracks"]
        ]
        return {
            "sourceKind": "vobsub_pair",
            "frameWidth": parsed["frameWidth"],
            "frameHeight": parsed["frameHeight"],
            "titles": [
                {
                    "titleNumber": 1,
                    "vtsNumber": 1,
                    "durationSeconds": 0.0,
                    "vobPaths": [str(source_path)],
                    "subtitleStreams": tracks,
                    "audioStreams": [],
                }
            ],
        }

    if source_kind == "vob_ifo_single" or source_path.suffix.lower() == ".vob":
        if companion_ifo and Path(companion_ifo).is_file():
            ifo = parse_vts_ifo(companion_ifo, vts_number=1)
            dur = max((p["durationSeconds"] for p in ifo.pgcs), default=0.0)
            return {
                "sourceKind": "vob_ifo_single",
                "frameWidth": ifo.frame_width,
                "frameHeight": ifo.frame_height,
                "titles": [
                    {
                        "titleNumber": 1,
                        "vtsNumber": 1,
                        "durationSeconds": dur,
                        "vobPaths": [str(source_path)],
                        "subtitleStreams": ifo.subtitle_streams or [{"streamID": 0x20, "index": 0, "language": "und", "label": "Sub 1 (0x20)"}],
                        "audioStreams": ifo.audio_streams,
                    }
                ],
            }
        # Lone .vob without .ifo -> inspect raw SPU stream IDs present inside VOB
        with source_path.open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
            raw_spus = extract_spus_from_mpeg2_ps(data)
        found_ids = sorted({sid for sid, _, _ in raw_spus}) or [0x20]
        return {
            "sourceKind": "vob_ifo_single",
            "frameWidth": 720,
            "frameHeight": 480,
            "titles": [
                {
                    "titleNumber": 1,
                    "vtsNumber": 1,
                    "durationSeconds": 0.0,
                    "vobPaths": [str(source_path)],
                    "subtitleStreams": [
                        {"streamID": sid, "index": sid - 0x20, "language": "und", "label": f"Sub {sid - 0x1F} (0x{sid:02X})"}
                        for sid in found_ids
                    ],
                    "audioStreams": [],
                }
            ],
        }

    # Full DVD VIDEO_TS directory: parse every VTS_XX_0.IFO and list every PGC / Title cleanly.
    video_ts_dir = source_path if source_path.is_dir() else source_path.parent
    ifo_files = sorted(
        [
            c
            for c in video_ts_dir.iterdir()
            if c.is_file() and c.name.upper().startswith("VTS_") and c.name.upper().endswith("_0.IFO")
        ],
        key=lambda c: c.name.upper(),
    )
    if not ifo_files:
        raise DVDBitmapError(f"No VTS_XX_0.IFO files found inside '{video_ts_dir}'.")

    titles: list[dict[str, Any]] = []
    frame_w, frame_h = 720, 480
    next_title_num = 1

    for ifo_file in ifo_files:
        m = re.match(r"^VTS_(\d{2})_0\.IFO$", ifo_file.name, re.IGNORECASE)
        vts_num = int(m.group(1)) if m else 1
        try:
            info = parse_vts_ifo(ifo_file, vts_number=vts_num)
        except DVDBitmapError:
            continue
        frame_w, frame_h = info.frame_width, info.frame_height
        vob_paths = _discover_vts_vobs(video_ts_dir, vts_num)
        for pgc in info.pgcs:
            titles.append(
                {
                    "titleNumber": next_title_num,
                    "vtsNumber": vts_num,
                    "pgcNumber": pgc["pgcNumber"],
                    "ifoPath": info.ifo_path,
                    "durationSeconds": pgc["durationSeconds"],
                    "vobPaths": vob_paths,
                    "subtitleStreams": info.subtitle_streams
                    or [{"streamID": 0x20, "index": 0, "language": "und", "label": "Sub 1 (0x20)"}],
                    "audioStreams": info.audio_streams,
                }
            )
            next_title_num += 1

    return {
        "sourceKind": "dvd_video_ts",
        "frameWidth": frame_w,
        "frameHeight": frame_h,
        "titles": titles,
    }


def decode_bitmap_subtitles(
    payload: dict[str, Any],
    *,
    on_progress: Callable[[float, int, int, str], None] | None = None,
) -> dict[str, Any]:
    """Decodes all SPU bitmap subtitles from VobSub (.idx/.sub), single .vob+.ifo, or VIDEO_TS into crisp PNGs."""
    source_kind = str(payload.get("sourceKind") or "vobsub_pair")
    source_path = Path(str(payload.get("sourcePath") or ""))
    companion_sub_raw = str(payload.get("companionSubPath") or "").strip()
    companion_ifo_raw = str(payload.get("companionIFOPath") or "").strip()
    stream_id = int(payload.get("subtitleStreamID") if payload.get("subtitleStreamID") is not None else 0x20)
    title_number = int(payload.get("titleNumber") or 1)
    forced_only = bool(payload.get("forcedOnly") or False)
    try:
        output_dir = confined_directory(payload.get("outputDir"), trusted_roots(), "bitmap")
    except ValueError as exc:
        raise DVDBitmapError(f"Output folder rejected: {exc}") from exc

    if not source_path.exists():
        raise DVDBitmapError(f"Bitmap subtitle source not found: {source_path}")

    frame_w, frame_h = 720, 480
    palette_rgb: list[tuple[int, int, int]] = list(DEFAULT_HIGH_CONTRAST_PALETTE)
    cues_out: list[dict[str, Any]] = []

    def emit(spu: DecodedSPU, frame_w: int, frame_h: int, palette_rgb: Sequence[tuple[int, int, int]]) -> None:
        if forced_only and not spu.is_forced:
            return
        idx = len(cues_out) + 1
        filename = f"cue_{idx:04d}.png"
        out_path = output_dir / filename
        render_spu_to_png(spu, palette_rgb, out_path)
        zone, is_typeset, norm_bounds = classify_spatial_placement(
            spu.x1, spu.y1, spu.x2, spu.y2, frame_w, frame_h
        )
        cues_out.append(
            {
                "index": idx,
                "startMs": spu.start_ms,
                "endMs": max(spu.start_ms + 100, spu.end_ms),
                "zone": zone,
                "isTypeset": is_typeset,
                "isForced": spu.is_forced,
                "cropFilename": filename,
                "cropPath": str(out_path),
                "typesetBounds": norm_bounds,
            }
        )
        if on_progress and idx % 50 == 0:
            on_progress(0.45, idx, idx, f"Rendered {idx} DVD bitmap cues…")


    if source_kind == "mkv_embedded_vobsub" or source_path.suffix.lower() in (".mkv", ".mks"):
        if on_progress:
            on_progress(0.15, 0, 1, f"Parsing Matroska EBML VobSub packets in {source_path.name}…")
        parsed_mkv = parse_mkv_vobsub(source_path, on_spu=emit)
        frame_w = parsed_mkv["frameWidth"]
        frame_h = parsed_mkv["frameHeight"]
        palette_rgb = parsed_mkv["paletteRGB"]

    elif source_kind == "vobsub_pair" or source_path.suffix.lower() == ".idx":
        idx_meta = parse_vobsub_idx(source_path)
        frame_w = idx_meta["frameWidth"]
        frame_h = idx_meta["frameHeight"]
        palette_rgb = idx_meta["paletteRGB"]

        sub_path = Path(companion_sub_raw) if companion_sub_raw else source_path.with_suffix(".sub")
        if not sub_path.is_file():
            raise DVDBitmapError(f"Matching VobSub .sub file not found alongside '{source_path.name}'.")

        tracks = idx_meta["tracks"]
        chosen_track = next((t for t in tracks if t["streamID"] == stream_id), None)
        if chosen_track is None and tracks:
            chosen_track = tracks[0]
            stream_id = chosen_track["streamID"]
        entries = chosen_track["entries"] if chosen_track else []

        if on_progress:
            on_progress(0.1, 0, len(entries), f"Decoding {len(entries)} VobSub bitmap cues…")

        with sub_path.open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as sub_bytes:
            for i, entry in enumerate(entries):
                start_off = entry["filepos"]
                end_off = entries[i + 1]["filepos"] if i + 1 < len(entries) else len(sub_bytes)
                if end_off <= start_off:
                    end_off = len(sub_bytes)
                if not 0 <= start_off < len(sub_bytes):
                    continue
                slice_bytes = sub_bytes[start_off:min(end_off, start_off + 262144)]
                extracted = extract_spus_from_mpeg2_ps(slice_bytes, target_stream_id=stream_id)
                if not extracted:
                    extracted = extract_spus_from_mpeg2_ps(slice_bytes, target_stream_id=None)
                if not extracted:
                    continue
                _, _pts, spu_bytes = extracted[0]
                next_ts = entries[i + 1]["timestampMs"] if i + 1 < len(entries) else entry["timestampMs"] + 3000
                fallback_dur = max(600, min(5000, next_ts - entry["timestampMs"]))
                spu = parse_spu_packet(spu_bytes, base_pts_ms=entry["timestampMs"], fallback_duration_ms=fallback_dur)
                if spu is not None:
                    emit(spu, frame_w, frame_h, palette_rgb)

    else:
        # VOB+IFO (single .vob or VIDEO_TS folder)
        vob_paths: list[Path] = []
        ifo_path: Path | None = None

        if source_kind == "dvd_video_ts" or source_path.is_dir():
            inspected = inspect_dvd_source({"sourceKind": "dvd_video_ts", "sourcePath": str(source_path)})
            titles = inspected.get("titles") or []
            chosen_title = next((t for t in titles if t["titleNumber"] == title_number), None) or (titles[0] if titles else None)
            if chosen_title is None:
                raise DVDBitmapError(f"No playable titles found inside VIDEO_TS folder '{source_path}'.")
            if chosen_title.get("ifoPath"):
                ifo_path = Path(chosen_title["ifoPath"])
            vob_paths = [Path(vp) for vp in (chosen_title.get("vobPaths") or []) if Path(vp).is_file()]
            pgc_number = int(chosen_title.get("pgcNumber") or 1)
        else:
            vob_paths = [source_path]
            if companion_ifo_raw and Path(companion_ifo_raw).is_file():
                ifo_path = Path(companion_ifo_raw)
            pgc_number = 1

        if ifo_path is not None:
            ifo_info = parse_vts_ifo(ifo_path)
            frame_w = ifo_info.frame_width
            frame_h = ifo_info.frame_height
            pgc = next((p for p in ifo_info.pgcs if p["pgcNumber"] == pgc_number), None) or ifo_info.pgcs[0]
            palette_rgb = pgc["paletteRGB"]

        if not vob_paths:
            raise DVDBitmapError(f"No VOB streams found to decode for '{source_path}'.")

        raw_packets: list[tuple[int, int, bytes]] = []
        for vob_idx, vp in enumerate(vob_paths):
            if on_progress:
                on_progress(
                    0.05 + 0.35 * (vob_idx / max(1, len(vob_paths))),
                    vob_idx,
                    len(vob_paths),
                    f"Scanning MPEG-2 SPU packets in {vp.name}…",
                )
            with vp.open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as vob_bytes:
                raw_packets.extend(extract_spus_from_mpeg2_ps(vob_bytes, target_stream_id=stream_id))
            if len(raw_packets) > 200_000 or sum(len(packet[2]) for packet in raw_packets) > 256 * 1024**2:
                raise DVDBitmapError("DVD packet budget exceeded.")

        # Normalize timeline relative to first PTS if DVD starts at a non-zero SCR/PTS offset (> 10 min)
        if raw_packets:
            min_pts = min(pts for _, pts, _ in raw_packets)
            pts_base_offset = min_pts if min_pts > 600_000 else 0
            for idx_pkt, (_sid, pts_ms, spu_bytes) in enumerate(raw_packets):
                rel_pts = max(0, pts_ms - pts_base_offset)
                next_rel = (
                    max(rel_pts + 500, raw_packets[idx_pkt + 1][1] - pts_base_offset)
                    if idx_pkt + 1 < len(raw_packets)
                    else rel_pts + 3000
                )
                fallback_dur = max(600, min(5000, next_rel - rel_pts))
                spu = parse_spu_packet(spu_bytes, base_pts_ms=rel_pts, fallback_duration_ms=fallback_dur)
                if spu is not None:
                    emit(spu, frame_w, frame_h, palette_rgb)

    total = len(cues_out)
    if on_progress:
        on_progress(1.0, total, total, f"Decoded {total} DVD bitmap subtitle cues.")

    return {
        "sourceKind": source_kind,
        "streamID": stream_id,
        "frameWidth": frame_w,
        "frameHeight": frame_h,
        "cues": cues_out,
    }


# MARK: - Synthetic DVD/VobSub Binary Builders (Used by Automated Verification Tests)


def encode_rle_field(pixels: Sequence[int], width: int, height: int, row_start: int) -> bytes:
    """Encodes one interlaced field of 2-bit pixels (0..3) into valid DVD SPU RLE nibble stream."""
    nibbles: list[int] = []
    for y in range(row_start, height, 2):
        row = pixels[y * width : (y + 1) * width]
        x = 0
        while x < width:
            color = row[x] & 0x03
            run = 1
            while x + run < width and (row[x + run] & 0x03) == color and run < 255:
                run += 1
            if x + run == width and run >= 4:
                # 4-nibble end-of-line run (count = 0)
                nibbles.extend([0, 0, 0, color])
            elif run <= 3:
                nibbles.append((run << 2) | color)
            elif run <= 15:
                val = (run << 2) | color
                nibbles.extend([(val >> 4) & 0x0F, val & 0x0F])
            elif run <= 63:
                val = (run << 2) | color
                nibbles.extend([(val >> 8) & 0x0F, (val >> 4) & 0x0F, val & 0x0F])
            else:
                val = (run << 2) | color
                nibbles.extend([(val >> 12) & 0x0F, (val >> 8) & 0x0F, (val >> 4) & 0x0F, val & 0x0F])
            x += run
        if len(nibbles) % 2 == 1:
            nibbles.append(0)

    out = bytearray()
    for i in range(0, len(nibbles), 2):
        hi = nibbles[i]
        lo = nibbles[i + 1] if i + 1 < len(nibbles) else 0
        out.append((hi << 4) | lo)
    return bytes(out)


def build_synthetic_spu_packet(
    *,
    width: int,
    height: int,
    pixels: Sequence[int],
    x1: int,
    y1: int,
    duration_ms: int = 2000,
    color_indices: tuple[int, int, int, int] = (0, 1, 2, 3),
    alphas: tuple[int, int, int, int] = (0, 15, 15, 15),
    is_forced: bool = False,
) -> bytes:
    """Encodes a valid DVD SPU packet containing 2-bit RLE top/bottom fields and display control sequences."""
    top_rle = encode_rle_field(pixels, width, height, 0)
    bot_rle = encode_rle_field(pixels, width, height, 1)
    top_off = 4
    bot_off = top_off + len(top_rle)
    ctrl_off = bot_off + len(bot_rle)

    x2 = x1 + width - 1
    y2 = y1 + height - 1
    c0, c1, c2, c3 = color_indices
    a0, a1, a2, a3 = alphas

    # Sequence 1 (start at delay=0)
    seq1_cmds = bytearray()
    seq1_cmds.append(0x00 if is_forced else 0x01)  # FSTA_DSP or STA_DSP
    seq1_cmds.extend([0x03, ((c3 & 0x0F) << 4) | (c2 & 0x0F), ((c1 & 0x0F) << 4) | (c0 & 0x0F)])
    seq1_cmds.extend([0x04, ((a3 & 0x0F) << 4) | (a2 & 0x0F), ((a1 & 0x0F) << 4) | (a0 & 0x0F)])
    seq1_cmds.extend(
        [
            0x05,
            (x1 >> 4) & 0xFF,
            ((x1 & 0x0F) << 4) | ((x2 >> 8) & 0x0F),
            x2 & 0xFF,
            (y1 >> 4) & 0xFF,
            ((y1 & 0x0F) << 4) | ((y2 >> 8) & 0x0F),
            y2 & 0xFF,
        ]
    )
    seq1_cmds.extend(struct.pack(">BHH", 0x06, top_off, bot_off))
    seq1_cmds.append(0xFF)

    seq2_off = ctrl_off + 4 + len(seq1_cmds)
    stm_stop = max(1, int(round((duration_ms * 90.0) / 1024.0)))
    seq1 = struct.pack(">HH", 0, seq2_off) + bytes(seq1_cmds)
    seq2 = struct.pack(">HHBB", stm_stop, seq2_off, 0x02, 0xFF)  # STP_DSP + CMD_END

    body = top_rle + bot_rle + seq1 + seq2
    spu_size = 4 + len(body)
    return struct.pack(">HH", spu_size, ctrl_off) + body


def wrap_spu_in_mpeg2_ps(spu_bytes: bytes, *, pts_ms: int, stream_id: int = 0x20) -> bytes:
    """Wraps an SPU packet inside a valid MPEG-2 PS Pack + Private Stream 1 (0xBD) PES packet with 90 kHz PTS."""
    pts = int(round(max(0, pts_ms) * 90.0))
    p0 = 0x21 | (((pts >> 30) & 0x07) << 1)
    p1 = (pts >> 22) & 0xFF
    p2 = 0x01 | (((pts >> 15) & 0x7F) << 1)
    p3 = (pts >> 7) & 0xFF
    p4 = 0x01 | ((pts & 0x7F) << 1)
    pts_bytes = bytes([p0, p1, p2, p3, p4])

    # Pack header (14 bytes, MPEG-2 PS)
    pack = b"\x00\x00\x01\xba\x44\x00\x04\x00\x04\x01\x01\x89\xc3\xf8"
    payload = bytes([stream_id]) + spu_bytes
    pes_header = bytes([0x80, 0x80, 5]) + pts_bytes
    pes_len = len(pes_header) + len(payload)
    return pack + b"\x00\x00\x01\xbd" + struct.pack(">H", pes_len) + pes_header + payload


def build_synthetic_vts_ifo(
    *,
    palette_ycbcr: Sequence[tuple[int, int, int]],
    audio_langs: Sequence[str] = ("ja", "en"),
    sub_langs: Sequence[str] = ("en", "ja"),
    pgc_durations_hms: Sequence[tuple[int, int, int]] = ((0, 24, 0),),
    is_pal: bool = False,
) -> bytes:
    """Builds a minimal valid DVD-Video `VTS_01_0.IFO` binary buffer for unit and self-test verification."""
    sector0 = bytearray(2048)
    sector0[0:12] = b"DVDVIDEO-VTS"
    struct.pack_into(">I", sector0, 0x00CC, 1)  # VTS_PGCIT starts at sector 1 (offset 2048)

    video_attr = ((1 if is_pal else 0) << 12) | (3 << 10)  # 16:9 NTSC or PAL
    struct.pack_into(">H", sector0, 0x0200, video_attr)

    struct.pack_into(">H", sector0, 0x0202, len(audio_langs))
    for i, lang in enumerate(audio_langs[:8]):
        off = 0x0204 + i * 8
        sector0[off] = 0x00  # AC3
        sector0[off + 1] = 0x01  # 2ch
        sector0[off + 2 : off + 4] = lang[:2].encode("ascii")

    struct.pack_into(">H", sector0, 0x0254, len(sub_langs))
    for i, lang in enumerate(sub_langs[:32]):
        off = 0x0256 + i * 6
        sector0[off + 2 : off + 4] = lang[:2].encode("ascii")

    # Build VTS_PGCIT in sector 1
    pgcit = bytearray(4096)
    nr_pgcs = len(pgc_durations_hms)
    struct.pack_into(">H", pgcit, 0, nr_pgcs)

    pgc_cursor = 8 + nr_pgcs * 8
    for idx, (hh, mm, ss) in enumerate(pgc_durations_hms):
        srp_off = 8 + idx * 8
        struct.pack_into(">I", pgcit, srp_off + 4, pgc_cursor)

        def to_bcd(v: int) -> int:
            return ((v // 10) << 4) | (v % 10)

        pgcit[pgc_cursor + 4] = to_bcd(hh)
        pgcit[pgc_cursor + 5] = to_bcd(mm)
        pgcit[pgc_cursor + 6] = to_bcd(ss)
        pgcit[pgc_cursor + 7] = 0xC0  # 29.97 fps, 0 frames

        for s_idx in range(len(sub_langs[:32])):
            ctrl = 0x80000000 | (s_idx << 24) | (s_idx << 16)
            struct.pack_into(">I", pgcit, pgc_cursor + 0x1C + s_idx * 4, ctrl)

        for c_idx in range(16):
            y_v, cr_v, cb_v = palette_ycbcr[c_idx] if c_idx < len(palette_ycbcr) else (16, 128, 128)
            c_off = pgc_cursor + 0xA4 + c_idx * 4
            pgcit[c_off : c_off + 4] = bytes([0x00, y_v & 0xFF, cr_v & 0xFF, cb_v & 0xFF])

        pgc_cursor += 0x100

    return bytes(sector0) + bytes(pgcit[:pgc_cursor])


def wrap_spu_in_multipack_mpeg2_ps(
    spu_bytes: bytes,
    *,
    pts_ms: int,
    stream_id: int = 0x20,
    max_chunk_bytes: int = 128,
) -> bytes:
    """Splits one SPU packet across multiple MPEG-2 PS Private Stream 1 (0xBD) packs to test multi-pack reassembly."""
    chunks = [spu_bytes[i : i + max_chunk_bytes] for i in range(0, len(spu_bytes), max_chunk_bytes)] or [spu_bytes]
    out = bytearray()
    for idx, chunk in enumerate(chunks):
        pack = b"\x00\x00\x01\xba\x44\x00\x04\x00\x04\x01\x01\x89\xc3\xf8"
        payload = bytes([stream_id]) + chunk
        if idx == 0:
            pts = int(round(max(0, pts_ms) * 90.0))
            pts_bytes = bytes(
                [
                    0x21 | (((pts >> 30) & 0x07) << 1),
                    (pts >> 22) & 0xFF,
                    0x01 | (((pts >> 15) & 0x7F) << 1),
                    (pts >> 7) & 0xFF,
                    0x01 | ((pts & 0x7F) << 1),
                ]
            )
            pes_header = bytes([0x80, 0x80, 5]) + pts_bytes
        else:
            pes_header = bytes([0x80, 0x00, 0])
        pes_len = len(pes_header) + len(payload)
        out.extend(pack + b"\x00\x00\x01\xbd" + struct.pack(">H", pes_len) + pes_header + payload)
    return bytes(out)


def _ebml_vint_size(size: int) -> bytes:
    if size < 0x7F:
        return bytes([0x80 | size])
    if size < 0x3FFF:
        return struct.pack(">H", 0x4000 | size)
    if size < 0x1FFFFF:
        val = 0x200000 | size
        return bytes([(val >> 16) & 0xFF, (val >> 8) & 0xFF, val & 0xFF])
    return struct.pack(">I", 0x10000000 | size)


def _ebml_elem(elem_id: bytes, body: bytes) -> bytes:
    return elem_id + _ebml_vint_size(len(body)) + body


def build_synthetic_mkv_vobsub(
    *,
    cues: Sequence[tuple[int, int | None, bytes]],
    frame_width: int = 720,
    frame_height: int = 480,
    palette_hex: Sequence[str] = (
        "000000", "ffffff", "101010", "808080", "000000", "000000", "000000", "000000",
        "000000", "000000", "000000", "000000", "000000", "000000", "000000", "000000",
    ),
    zlib_compress: bool = True,
) -> bytes:
    """Builds a minimal valid Matroska EBML `.mkv` carrying an `S_VOBSUB` track (`CodecPrivate` + zlib/raw clusters)."""
    ebml_header = _ebml_elem(b"\x1a\x45\xdf\xa3", _ebml_elem(b"\x42\x82", b"matroska"))
    info = _ebml_elem(b"\x15\x49\xa9\x66", _ebml_elem(b"\x2a\xd7\xb1", struct.pack(">I", 1_000_000)))

    codec_private = (
        f"size: {frame_width}x{frame_height}\n"
        f"palette: {', '.join(palette_hex)}\n"
    ).encode("utf-8")

    track_children = bytearray()
    track_children.extend(_ebml_elem(b"\xd7", b"\x01"))  # TrackNumber = 1
    track_children.extend(_ebml_elem(b"\x83", b"\x11"))  # TrackType = subtitle (17)
    track_children.extend(_ebml_elem(b"\x86", b"S_VOBSUB"))
    track_children.extend(_ebml_elem(b"\x63\xa2", codec_private))
    if zlib_compress:
        comp = _ebml_elem(b"\x50\x34", _ebml_elem(b"\x42\x54", b"\x00"))
        enc = _ebml_elem(b"\x62\x40", comp)
        track_children.extend(_ebml_elem(b"\x6d\x80", enc))

    tracks = _ebml_elem(b"\x16\x54\xae\x6b", _ebml_elem(b"\xae", bytes(track_children)))

    cluster_body = bytearray()
    cluster_body.extend(_ebml_elem(b"\xe7", struct.pack(">I", 0)))  # Cluster Timestamp = 0 ms
    for pts_ms, dur_ms, spu_bytes in cues:
        payload = zlib.compress(spu_bytes) if zlib_compress else spu_bytes
        block_bytes = bytes([0x81]) + struct.pack(">hB", int(pts_ms), 0x00) + payload
        if dur_ms is not None:
            bg = _ebml_elem(b"\xa1", block_bytes) + _ebml_elem(b"\x9b", struct.pack(">H", int(dur_ms)))
            cluster_body.extend(_ebml_elem(b"\xa0", bg))
        else:
            cluster_body.extend(_ebml_elem(b"\xa3", block_bytes))

    cluster = _ebml_elem(b"\x1f\x43\xb6\x75", bytes(cluster_body))
    segment = _ebml_elem(b"\x18\x53\x80\x67", info + tracks + cluster)
    return ebml_header + segment

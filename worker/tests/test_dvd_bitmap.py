from __future__ import annotations

import json
import struct
from pathlib import Path

from PIL import Image

from multi_lock_on_system_worker.dvd_bitmap import (
    build_synthetic_mkv_vobsub,
    build_synthetic_spu_packet,
    build_synthetic_vts_ifo,
    classify_spatial_placement,
    decode_bitmap_subtitles,
    encode_rle_field,
    extract_spus_from_mpeg2_ps,
    inspect_dvd_source,
    parse_mkv_vobsub,
    parse_spu_packet,
    parse_vts_ifo,
    wrap_spu_in_mpeg2_ps,
    wrap_spu_in_multipack_mpeg2_ps,
    ycbcr_to_rgb,
)


def _make_2bit_glyph_bitmap(width: int = 120, height: int = 24) -> list[int]:
    """Creates a crisp 2-bit subtitle glyph pattern (color 1 white interior, color 3 dark border, color 0 transparent)."""
    pixels = [0] * (width * height)
    for y in range(4, height - 4):
        for x in range(8, width - 8):
            if y in (4, height - 5) or x in (8, width - 9):
                pixels[y * width + x] = 3
            else:
                pixels[y * width + x] = 1
    return pixels


def test_vts_ifo_palette_ycbcr_conversion_and_multi_pgc_titles(tmp_path: Path) -> None:
    # Build synthetic VTS_01_0.IFO with bright white (Y=235, Cr=128, Cb=128), bright cyan, and 2 episode PGCs
    palette_ycbcr = [
        (16, 128, 128),   # 0: black
        (235, 128, 128),  # 1: pure white
        (180, 128, 128),  # 2: light gray
        (20, 128, 128),   # 3: near-black outline
        (170, 50, 190),   # 4: cyan/blue tint
    ] + [(16, 128, 128)] * 11

    ifo_bytes = build_synthetic_vts_ifo(
        palette_ycbcr=palette_ycbcr,
        audio_langs=("ja", "en"),
        sub_langs=("en", "ja"),
        pgc_durations_hms=((0, 23, 45), (0, 24, 10)),
    )
    video_ts = tmp_path / "VIDEO_TS"
    video_ts.mkdir()
    ifo_path = video_ts / "VTS_01_0.IFO"
    ifo_path.write_bytes(ifo_bytes)
    (video_ts / "VIDEO_TS.IFO").write_bytes(b"DVDVIDEO-VMG" + b"\x00" * 2036)
    (video_ts / "VTS_01_1.VOB").write_bytes(b"\x00" * 64)

    info = parse_vts_ifo(ifo_path, vts_number=1)
    assert info.frame_width == 720
    assert info.frame_height == 480
    assert [a["language"] for a in info.audio_streams] == ["jpn", "eng"]
    assert [s["language"] for s in info.subtitle_streams] == ["eng", "jpn"]
    assert len(info.pgcs) == 2
    assert abs(info.pgcs[0]["durationSeconds"] - (23 * 60 + 45)) < 0.5
    assert abs(info.pgcs[1]["durationSeconds"] - (24 * 60 + 10)) < 0.5

    # Verify exact BT.601 YCbCr -> RGB conversion (white ~ 255,255,255; black ~ 0,0,0)
    assert info.pgcs[0]["paletteRGB"][0] == (0, 0, 0)
    assert info.pgcs[0]["paletteRGB"][1] == (255, 255, 255)
    assert ycbcr_to_rgb(16, 128, 128) == (0, 0, 0)
    assert ycbcr_to_rgb(235, 128, 128) == (255, 255, 255)

    inspected = inspect_dvd_source({"sourceKind": "dvd_video_ts", "sourcePath": str(video_ts)})
    assert len(inspected["titles"]) == 2
    assert inspected["titles"][0]["titleNumber"] == 1
    assert inspected["titles"][1]["titleNumber"] == 2


def test_vobsub_idx_sub_rle_decoding_timing_and_spatial_classification(tmp_path: Path) -> None:
    pixels = _make_2bit_glyph_bitmap(120, 24)

    # Cue 1: Bottom centered dialogue (y=390..413 in 720x480)
    spu1 = build_synthetic_spu_packet(width=120, height=24, pixels=pixels, x1=300, y1=390, duration_ms=2200)
    pkt1 = wrap_spu_in_mpeg2_ps(spu1, pts_ms=12_400, stream_id=0x20)

    # Cue 2: Top centered (\an8) caption (y=36..59 in 720x480)
    spu2 = build_synthetic_spu_packet(width=120, height=24, pixels=pixels, x1=300, y1=36, duration_ms=1800)
    pkt2 = wrap_spu_in_mpeg2_ps(spu2, pts_ms=20_000, stream_id=0x20)

    # Cue 3: Mid-screen off-center sign -> classified as isTypeset=True with exact (x, y) preserved!
    spu3 = build_synthetic_spu_packet(width=120, height=24, pixels=pixels, x1=60, y1=210, duration_ms=2500, is_forced=True)
    pkt3 = wrap_spu_in_mpeg2_ps(spu3, pts_ms=30_500, stream_id=0x20)

    sub_path = tmp_path / "Ep01.sub"
    pos1 = 0
    pos2 = len(pkt1)
    pos3 = len(pkt1) + len(pkt2)
    sub_path.write_bytes(pkt1 + pkt2 + pkt3)

    idx_path = tmp_path / "Ep01.idx"
    idx_path.write_text(
        "\n".join(
            [
                "# VobSub index file, v7",
                "size: 720x480",
                "palette: 000000, ffffff, cccccc, 101010, ffe650, 808080, 38bdf8, f87171, 4ade80, c0c0c0, 404040, ffffff, f0f0f0, 202020, b4b4b4, ffffff",
                "id: en, index: 0",
                f"timestamp: 00:00:12:400, filepos: {pos1:09x}",
                f"timestamp: 00:00:20:000, filepos: {pos2:09x}",
                f"timestamp: 00:00:30:500, filepos: {pos3:09x}",
            ]
        )
        + "\n",
        encoding="utf-8",
    )

    out_dir = tmp_path / "crops"
    result = decode_bitmap_subtitles(
        {
            "sourceKind": "vobsub_pair",
            "sourcePath": str(idx_path),
            "companionSubPath": str(sub_path),
            "subtitleStreamID": 0x20,
            "outputDir": str(out_dir),
        }
    )

    assert result["frameWidth"] == 720
    assert result["frameHeight"] == 480
    cues = result["cues"]
    assert len(cues) == 3

    # Exact millisecond timing preserved from SPU STA_DSP / STP_DSP
    assert cues[0]["startMs"] == 12_400
    assert abs(cues[0]["endMs"] - 14_600) <= 20
    assert cues[0]["zone"] == "bottom"
    assert cues[0]["isTypeset"] is False

    assert cues[1]["startMs"] == 20_000
    assert cues[1]["zone"] == "top"
    assert cues[1]["isTypeset"] is False

    assert cues[2]["startMs"] == 30_500
    assert cues[2]["isTypeset"] is True
    assert cues[2]["isForced"] is True
    assert abs(cues[2]["typesetBounds"]["x"] - (60 / 720.0)) < 0.01
    assert abs(cues[2]["typesetBounds"]["y"] - (210 / 480.0)) < 0.01

    # Verify crisp rendered PNG exists with bright white pixels from palette[1]
    crop1 = Path(cues[0]["cropPath"])
    assert crop1.is_file()
    with Image.open(crop1) as img:
        assert img.mode == "P"  # save_indexed_png writes compact palette PNGs
        assert img.width > 120 and img.height >= 48
        extrema = img.convert("L").getextrema()
        assert extrema[1] > 230  # crisp white glyph pixels rendered cleanly


def test_single_vob_plus_ifo_decoding_extracts_exact_stream_and_palette(tmp_path: Path) -> None:
    pixels = _make_2bit_glyph_bitmap(100, 20)
    spu_en = build_synthetic_spu_packet(width=100, height=20, pixels=pixels, x1=310, y1=400, duration_ms=1500)
    spu_ja = build_synthetic_spu_packet(width=100, height=20, pixels=pixels, x1=310, y1=400, duration_ms=1500)
    vob_bytes = wrap_spu_in_mpeg2_ps(spu_en, pts_ms=5_000, stream_id=0x20) + wrap_spu_in_mpeg2_ps(
        spu_ja, pts_ms=9_000, stream_id=0x21
    )

    vob_path = tmp_path / "Episode01.vob"
    vob_path.write_bytes(vob_bytes)
    ifo_path = tmp_path / "Episode01.ifo"
    ifo_path.write_bytes(
        build_synthetic_vts_ifo(
            palette_ycbcr=[(16, 128, 128), (235, 128, 128), (180, 128, 128), (20, 128, 128)],
            audio_langs=("ja",),
            sub_langs=("en", "ja"),
        )
    )

    res = decode_bitmap_subtitles(
        {
            "sourceKind": "vob_ifo_single",
            "sourcePath": str(vob_path),
            "companionIFOPath": str(ifo_path),
            "subtitleStreamID": 0x20,
            "outputDir": str(tmp_path / "vob_crops"),
        }
    )
    assert len(res["cues"]) == 1
    assert res["cues"][0]["startMs"] == 5_000
    assert Path(res["cues"][0]["cropPath"]).is_file()


def test_dvd_hardening_multipack_odd_darea_missing_stp_dsp_and_forced_only(tmp_path: Path) -> None:
    # 1. Odd SET_DAREA dimensions (117x23) + multi-pack MPEG-2 PS reassembly across tiny 48-byte packs
    odd_w, odd_h = 117, 23
    odd_pixels = _make_2bit_glyph_bitmap(odd_w, odd_h)
    spu_odd = build_synthetic_spu_packet(
        width=odd_w, height=odd_h, pixels=odd_pixels, x1=301, y1=395, duration_ms=1800, is_forced=True
    )
    multipack_bytes = wrap_spu_in_multipack_mpeg2_ps(spu_odd, pts_ms=8_200, stream_id=0x20, max_chunk_bytes=48)
    extracted = extract_spus_from_mpeg2_ps(multipack_bytes, target_stream_id=0x20)
    assert len(extracted) == 1
    sid, pts_ms, reassembled = extracted[0]
    assert sid == 0x20 and pts_ms == 8_200 and reassembled == spu_odd

    decoded_odd = parse_spu_packet(reassembled, base_pts_ms=pts_ms)
    assert decoded_odd is not None
    assert decoded_odd.width == odd_w and decoded_odd.height == odd_h
    assert decoded_odd.is_forced is True

    # 2. SPU missing STP_DSP stop command -> falls back cleanly to fallback_duration_ms
    top_rle = encode_rle_field(odd_pixels, odd_w, odd_h, 0)
    bot_rle = encode_rle_field(odd_pixels, odd_w, odd_h, 1)
    top_off = 4
    bot_off = top_off + len(top_rle)
    ctrl_off = bot_off + len(bot_rle)
    x1, y1 = 300, 390
    x2, y2 = x1 + odd_w - 1, y1 + odd_h - 1
    seq_cmds = bytearray([0x01])  # STA_DSP only — NO STP_DSP!
    seq_cmds.extend([0x03, 0x32, 0x10, 0x04, 0xFF, 0xF0])
    seq_cmds.extend(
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
    seq_cmds.extend(struct.pack(">BHH", 0x06, top_off, bot_off))
    seq_cmds.append(0xFF)
    seq1 = struct.pack(">HH", 0, ctrl_off) + bytes(seq_cmds)
    body = top_rle + bot_rle + seq1
    spu_no_stop = struct.pack(">HH", 4 + len(body), ctrl_off) + body
    decoded_no_stop = parse_spu_packet(spu_no_stop, base_pts_ms=10_000, fallback_duration_ms=2400)
    assert decoded_no_stop is not None
    assert decoded_no_stop.start_ms == 10_000
    assert decoded_no_stop.end_ms == 12_400

    # 3. forcedOnly=True filters out non-forced cues cleanly
    vob_bytes = multipack_bytes + wrap_spu_in_mpeg2_ps(spu_no_stop, pts_ms=12_000, stream_id=0x20)
    vob_path = tmp_path / "ForcedMix.vob"
    vob_path.write_bytes(vob_bytes)
    res_forced = decode_bitmap_subtitles(
        {
            "sourceKind": "vob_ifo_single",
            "sourcePath": str(vob_path),
            "subtitleStreamID": 0x20,
            "forcedOnly": True,
            "outputDir": str(tmp_path / "forced_only"),
        }
    )
    assert len(res_forced["cues"]) == 1
    assert res_forced["cues"][0]["isForced"] is True
    assert res_forced["cues"][0]["startMs"] == 8_200


def test_mkv_embedded_vobsub_ebml_zlib_and_raw_decoding(tmp_path: Path) -> None:
    pixels = _make_2bit_glyph_bitmap(120, 24)
    spu1 = build_synthetic_spu_packet(width=120, height=24, pixels=pixels, x1=300, y1=390, duration_ms=1900)
    spu2 = build_synthetic_spu_packet(width=120, height=24, pixels=pixels, x1=300, y1=34, duration_ms=2100, is_forced=True)

    # Test zlib-compressed Matroska S_VOBSUB with BlockGroup + BlockDuration
    mkv_zlib = tmp_path / "extracted_vobsub_zlib.mkv"
    mkv_zlib.write_bytes(
        build_synthetic_mkv_vobsub(
            cues=[(1500, 1900, spu1), (5000, 2100, spu2)],
            frame_width=720,
            frame_height=480,
            zlib_compress=True,
        )
    )
    parsed = parse_mkv_vobsub(mkv_zlib)
    assert parsed["frameWidth"] == 720 and parsed["frameHeight"] == 480
    assert len(parsed["spus"]) == 2
    assert parsed["spus"][0].start_ms == 1500
    assert parsed["spus"][1].start_ms == 5000 and parsed["spus"][1].is_forced is True

    decoded = decode_bitmap_subtitles(
        {
            "sourceKind": "mkv_embedded_vobsub",
            "sourcePath": str(mkv_zlib),
            "outputDir": str(tmp_path / "mkv_crops"),
        }
    )
    assert len(decoded["cues"]) == 2
    assert decoded["cues"][0]["zone"] == "bottom"
    assert decoded["cues"][1]["zone"] == "top"
    assert decoded["cues"][1]["isForced"] is True
    assert Path(decoded["cues"][0]["cropPath"]).is_file()

    # Test uncompressed SimpleBlock Matroska S_VOBSUB
    mkv_raw = tmp_path / "extracted_vobsub_raw.mkv"
    mkv_raw.write_bytes(
        build_synthetic_mkv_vobsub(
            cues=[(2000, None, spu1)],
            zlib_compress=False,
        )
    )
    parsed_raw = parse_mkv_vobsub(mkv_raw)
    assert len(parsed_raw["spus"]) == 1 and parsed_raw["spus"][0].start_ms == 2000

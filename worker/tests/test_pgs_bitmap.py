"""Unit and hardening tests for pure-Python Blu-ray PGS (.sup) bitmap subtitle decoding."""

from __future__ import annotations

import io
import json
from pathlib import Path

from PIL import Image

from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.pgs_bitmap import (
    build_synthetic_pgs_display_set,
    decode_pgs_rle,
    decode_pgs_subtitles,
    encode_pgs_rle,
    parse_pgs_sup,
    pgs_ycbcr_to_rgb,
)


def _filled_box(width: int, height: int, color: int = 1) -> list[int]:
    """Builds a solid bordered 8-bit palette-index rectangle."""
    px = [0] * (width * height)
    for y in range(2, height - 2):
        for x in range(4, width - 4):
            px[y * width + x] = color
    return px


def test_pgs_palette_bt709_vs_bt601_and_rle_roundtrip() -> None:
    # White (Y=235, Cr=128, Cb=128) maps to crisp white under both matrices
    assert pgs_ycbcr_to_rgb(235, 128, 128, use_bt709=True) == (255, 255, 255)
    assert pgs_ycbcr_to_rgb(235, 128, 128, use_bt709=False) == (255, 255, 255)

    # Saturated green differs cleanly between BT.709 (HD) and BT.601 (SD)
    hd_rgb = pgs_ycbcr_to_rgb(173, 42, 26, use_bt709=True)
    sd_rgb = pgs_ycbcr_to_rgb(173, 42, 26, use_bt709=False)
    assert hd_rgb[1] > 200 and sd_rgb[1] > 200
    assert hd_rgb != sd_rgb

    # Long runs (> 63 px) and single-pixel runs round-trip losslessly
    width, height = 180, 12
    grid = [0] * (width * height)
    for y in range(height):
        for x in range(10, 160):
            grid[y * width + x] = 1 if (x + y) % 5 != 0 else 2
    rle = encode_pgs_rle(grid, width, height)
    decoded = decode_pgs_rle(rle, width, height)
    assert list(decoded) == grid


def test_pgs_multifragment_ods_empty_clear_and_forced_filter(tmp_path: Path) -> None:
    # Fragment ODS payload into tiny 32-byte chunks to prove multi-fragment reassembly (0x80 -> 0x00 -> 0x40)
    w, h = 240, 44
    box1 = _filled_box(w, h, color=1)
    box2 = _filled_box(w, h, color=1)

    ds1 = build_synthetic_pgs_display_set(
        pts_ms=1500,
        video_width=1920,
        video_height=1080,
        objects=[{"object_id": 1, "width": w, "height": h, "indices": box1, "x": 840, "y": 920, "is_forced": False}],
        composition_number=1,
        split_ods_chunk_size=32,
    )
    ds1_clear = build_synthetic_pgs_display_set(
        pts_ms=4200,
        video_width=1920,
        video_height=1080,
        objects=[],
        composition_number=2,
        composition_state=0x00,
    )
    ds2_forced = build_synthetic_pgs_display_set(
        pts_ms=6000,
        video_width=1920,
        video_height=1080,
        objects=[{"object_id": 2, "width": w, "height": h, "indices": box2, "x": 840, "y": 70, "is_forced": True}],
        composition_number=3,
        split_ods_chunk_size=24,
    )
    ds2_clear = build_synthetic_pgs_display_set(
        pts_ms=8750,
        video_width=1920,
        video_height=1080,
        objects=[],
        composition_number=4,
        composition_state=0x00,
    )

    sup_path = tmp_path / "bluray_track.sup"
    sup_path.write_bytes(ds1 + ds1_clear + ds2_forced + ds2_clear)

    # Full decode (all cues)
    out_all = decode_pgs_subtitles(
        {
            "sourceKind": "pgs_sup",
            "sourcePath": str(sup_path),
            "outputDir": str(tmp_path / "crops_all"),
            "forcedOnly": False,
        }
    )
    assert out_all["frameWidth"] == 1920
    assert out_all["frameHeight"] == 1080
    assert len(out_all["cues"]) == 2
    c1, c2 = out_all["cues"]
    assert c1["startMs"] == 1500 and c1["endMs"] == 4200
    assert c1["zone"] == "bottom" and c1["isForced"] is False
    assert c2["startMs"] == 6000 and c2["endMs"] == 8750
    assert c2["zone"] == "top" and c2["isForced"] is True
    assert Path(c1["cropPath"]).is_file()
    with Image.open(c1["cropPath"]) as img:
        assert img.width > 100 and img.height > 40

    # Forced-only filter via NDJSON worker protocol
    buf = io.StringIO()
    event = handle_request(
        {
            "protocolVersion": 1,
            "requestID": "pgs-forced-1",
            "command": "decode_bitmap_subtitles",
            "decodeBitmapSubtitles": {
                "jobID": "job-pgs",
                "sourceKind": "pgs_sup",
                "sourcePath": str(sup_path),
                "subtitleStreamID": 0,
                "titleNumber": 1,
                "forcedOnly": True,
                "outputDir": str(tmp_path / "crops_forced"),
            },
        },
        out_stream=buf,
    )
    assert event["kind"] == "result"
    forced_cues = event["bitmapDecodeResult"]["cues"]
    assert len(forced_cues) == 1
    assert forced_cues[0]["isForced"] is True
    assert forced_cues[0]["startMs"] == 6000 and forced_cues[0]["endMs"] == 8750


def test_pgs_multi_object_pcs_splits_top_and_bottom_but_composites_adjacent_lines() -> None:
    line_px = _filled_box(260, 36, color=1)

    # Display set 1: simultaneous top sign (y=80) + bottom dialogue (y=920) -> MUST split into 2 distinct cues
    ds_split = build_synthetic_pgs_display_set(
        pts_ms=2000,
        video_width=1920,
        video_height=1080,
        objects=[
            {"object_id": 10, "width": 260, "height": 36, "indices": line_px, "x": 830, "y": 80, "is_forced": True},
            {"object_id": 11, "width": 260, "height": 36, "indices": line_px, "x": 830, "y": 920, "is_forced": False},
        ],
        composition_number=1,
    )
    ds_split_clear = build_synthetic_pgs_display_set(
        pts_ms=4500,
        video_width=1920,
        video_height=1080,
        objects=[],
        composition_number=2,
        composition_state=0x00,
    )

    # Display set 2: two stacked lines of one bottom subtitle (y=870 & y=920, gap=14px) -> MUST composite into 1 cue
    ds_merged = build_synthetic_pgs_display_set(
        pts_ms=5000,
        video_width=1920,
        video_height=1080,
        objects=[
            {"object_id": 20, "width": 260, "height": 36, "indices": line_px, "x": 830, "y": 870, "is_forced": False},
            {"object_id": 21, "width": 260, "height": 36, "indices": line_px, "x": 830, "y": 920, "is_forced": False},
        ],
        composition_number=3,
    )
    ds_merged_clear = build_synthetic_pgs_display_set(
        pts_ms=7000,
        video_width=1920,
        video_height=1080,
        objects=[],
        composition_number=4,
        composition_state=0x00,
    )

    fw, fh, cues = parse_pgs_sup(ds_split + ds_split_clear + ds_merged + ds_merged_clear)
    assert (fw, fh) == (1920, 1080)
    assert len(cues) == 3  # 2 split cues from ds_split + 1 composited cue from ds_merged
    assert cues[0].start_ms == 2000 and cues[0].y1 < 200 and cues[0].is_forced is True
    assert cues[1].start_ms == 2000 and cues[1].y1 > 800 and cues[1].is_forced is False
    assert cues[2].start_ms == 5000 and cues[2].end_ms == 7000 and cues[2].image.height >= 70

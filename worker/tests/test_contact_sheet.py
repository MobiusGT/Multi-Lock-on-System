from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

from multi_lock_on_system_worker.contact_sheet import (
    BG_SEPARATOR,
    COLOR_LABEL,
    HEADER_HEIGHT,
    OUTER_PADDING,
    SEPARATOR_HEIGHT,
    CueSpec,
    GlossaryEntrySpec,
    STTSnippetSpec,
    StyleSampleSpec,
    build_contact_sheet,
    build_style_samples_strip,
    split_into_batches,
)


def _make_crop(path: Path, width: int, height: int, fill: tuple[int, int, int], text_color: tuple[int, int, int]) -> str:
    img = Image.new("RGB", (width, height), color=fill)
    draw = ImageDraw.Draw(img)
    draw.rectangle([width // 6, height // 3, (width * 5) // 6, (height * 2) // 3], fill=text_color)
    img.save(path, format="PNG")
    return str(path)


def test_contact_sheet_deterministic_20_cues_mixed_widths_and_exact_id_map(tmp_path: Path) -> None:
    crops_dir = tmp_path / "crops"
    crops_dir.mkdir()

    cues: list[CueSpec] = []
    for i in range(20):
        is_top = (i % 4 == 1)
        w, h = (520, 64) if is_top else (960, 96)
        crop_path = _make_crop(
            crops_dir / f"cue_{i + 1:04d}.png",
            w,
            h,
            fill=(18, 28, 44) if not is_top else (28, 22, 42),
            text_color=(245, 245, 245) if not is_top else (255, 230, 120),
        )
        cues.append(
            CueSpec(
                id=f"uuid-{i + 1:03d}",
                index=i + 1,
                start_ms=i * 1500,
                end_ms=i * 1500 + 1200,
                zone="top" if is_top else "bottom",
                crop_path=crop_path,
                stage1_text=f"Line {i + 1}",
                was_auto_expanded=(i == 5),
            )
        )

    sample_path = _make_crop(tmp_path / "sample_regular.png", 600, 70, (16, 20, 30), (255, 255, 255))
    samples = [StyleSampleSpec(label="Regular", zone="bottom", image_path=sample_path)]

    batches = split_into_batches(cues, batch_size=20, style_samples=samples)
    assert len(batches) == 1

    style_strip = build_style_samples_strip(samples, tmp_path / "out_a" / "sheets" / "style_samples.png")
    assert style_strip is not None and Path(style_strip).is_file()

    artifact_a = build_contact_sheet(batches[0], tmp_path / "out_a", style_reference_sheet_path=style_strip)
    artifact_b = build_contact_sheet(batches[0], tmp_path / "out_b", style_reference_sheet_path=style_strip)

    # Exact #001-#020 ID mapping
    assert len(artifact_a.entries) == 20
    assert list(artifact_a.id_map.keys()) == [f"#{n:03d}" for n in range(1, 21)]
    assert artifact_a.id_map["#001"] == "uuid-001"
    assert artifact_a.id_map["#020"] == "uuid-020"

    # Mixed Bottom (960px) / Top (520px) widths handled cleanly without stretching Top crops
    assert artifact_a.width == 960 + 2 * OUTER_PADDING
    bottom_entry = artifact_a.entries[0]
    top_entry = artifact_a.entries[1]
    assert bottom_entry.crop_box[2:] == (960, 96)
    assert top_entry.crop_box[2:] == (520, 64)
    assert top_entry.crop_box[0] == OUTER_PADDING + (960 - 520) // 2

    # Byte-for-byte deterministic PNG output
    bytes_a = Path(artifact_a.sheet_path).read_bytes()
    bytes_b = Path(artifact_b.sheet_path).read_bytes()
    assert bytes_a == bytes_b

    # Verify dark separator bar and bold header label ink appear in rendered pixels
    with Image.open(artifact_a.sheet_path) as sheet_img:
        assert sheet_img.mode == "RGB"
        assert sheet_img.size == (artifact_a.width, artifact_a.height)

        # Header #001 region contains bright amber-gold label pixels
        header_crop = sheet_img.crop((OUTER_PADDING, OUTER_PADDING, OUTER_PADDING + 80, OUTER_PADDING + HEADER_HEIGHT))
        header_pixels = list(header_crop.get_flattened_data())
        assert any(
            abs(r - COLOR_LABEL[0]) < 30 and abs(g - COLOR_LABEL[1]) < 30 and abs(b - COLOR_LABEL[2]) < 40
            for (r, g, b) in header_pixels
        )

        # Separator bar above entry #002 uses dark BG_SEPARATOR
        sep_y = top_entry.crop_box[1] - HEADER_HEIGHT - 8 - SEPARATOR_HEIGHT + 2
        assert sheet_img.getpixel((4, sep_y)) == BG_SEPARATOR


def test_batch_splitter_preserves_neighbor_overlap_glossary_and_aligned_stt() -> None:
    cues = [
        CueSpec(
            id=f"cue-{i + 1:02d}",
            index=i + 1,
            start_ms=i * 2000,
            end_ms=i * 2000 + 1500,
            zone="bottom",
            crop_path=f"/tmp/cue_{i + 1:04d}.png",
            stage1_text=f"Dialogue line {i + 1}",
        )
        for i in range(42)
    ]
    glossary = [
        GlossaryEntrySpec(term="Celestial Being", reading="ソレスタルビーイング", category="Organization"),
        GlossaryEntrySpec(term="Veda", reading="ヴェーダ", category="System"),
    ]
    stt_segments = [
        STTSnippetSpec(id="stt-early", start_ms=1000, end_ms=3000, language="jpn", text="目標を確認", english_translation="Target confirmed"),
        STTSnippetSpec(id="stt-mid", start_ms=40000, end_ms=43000, language="jpn", text="トランザム起動", english_translation="Trans-Am activated"),
        STTSnippetSpec(id="stt-late", start_ms=78000, end_ms=82000, language="jpn", text="撤退する", english_translation="Withdrawing"),
    ]
    samples = [StyleSampleSpec(label="Regular", zone="bottom", image_path="/tmp/sample.png")]

    batches = split_into_batches(
        cues,
        batch_size=18,
        overlap_cues=2,
        glossary=glossary,
        stt_segments=stt_segments,
        style_samples=samples,
        stt_padding_ms=2000,
    )

    assert [len(b.cues) for b in batches] == [18, 18, 6]

    # Overlapping neighbor cues across sheet boundaries
    assert batches[0].prev_context_cues == []
    assert [c.id for c in batches[0].next_context_cues] == ["cue-19", "cue-20"]

    assert [c.id for c in batches[1].prev_context_cues] == ["cue-17", "cue-18"]
    assert [c.id for c in batches[1].next_context_cues] == ["cue-37", "cue-38"]

    assert [c.id for c in batches[2].prev_context_cues] == ["cue-35", "cue-36"]
    assert batches[2].next_context_cues == []

    # Show Glossary and Target Style Samples preserved on every sheet
    for batch in batches:
        assert batch.glossary == glossary
        assert batch.style_samples == samples

    # Aligned STT snippets filtered accurately to each sheet's time window
    assert [s.id for s in batches[0].aligned_stt] == ["stt-early"]
    assert [s.id for s in batches[1].aligned_stt] == ["stt-mid"]
    assert [s.id for s in batches[2].aligned_stt] == ["stt-late"]


def test_typeset_sweep_probe_flag_propagates_to_contact_sheet_and_prompt(tmp_path: Path) -> None:
    from multi_lock_on_system_worker.prompts import build_batch_prompt

    crop_path = _make_crop(tmp_path / "typeset_0001.png", 420, 64, (20, 24, 34), (255, 220, 90))
    cues = [
        CueSpec(
            id="typeset-1",
            index=1,
            start_ms=3000,
            end_ms=4200,
            zone="top",
            crop_path=crop_path,
            stage1_text="SECTOR SEVEN",
            is_typeset_sweep_probe=True,
        )
    ]
    batches = split_into_batches(cues, batch_size=18)
    artifact = build_contact_sheet(batches[0], tmp_path / "sheets_out")
    assert Path(artifact.sheet_path).is_file()
    prompt = build_batch_prompt(artifact, source_language="jpn")
    assert "typeset-sweep-probe" in prompt

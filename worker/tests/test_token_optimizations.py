from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from PIL import Image, ImageDraw

from multi_lock_on_system_worker.contact_sheet import (
    CueSpec,
    GlossaryEntrySpec,
    StyleSampleSpec,
    build_contact_sheet,
    deduplicate_cues_by_crop,
    split_into_batches,
    trim_uniform_dark_padding,
)
from multi_lock_on_system_worker.prompts import STAGE2_RESPONSE_JSON_SCHEMA, build_batch_prompt
from multi_lock_on_system_worker.stage25_enrich import build_text_batches, run_stage25_enrich
from multi_lock_on_system_worker.stage2_ocr import (
    MockSequenceProvider,
    Stage2ProviderConfig,
    build_gemini_request_spec,
    parse_and_validate_stage2_response,
    run_stage2_ocr,
)
from multi_lock_on_system_worker.stage35_qa import build_stage35_qa_prompt, run_stage35_qa


def _make_distinct_crop(path: Path, text_seed: int, size: tuple[int, int] = (520, 72), dark_pad: int = 0) -> str:
    w, h = size
    img = Image.new("RGB", (w + dark_pad * 2, h + dark_pad * 2), color=(4, 6, 8))
    draw = ImageDraw.Draw(img)
    # Draw distinct bright geometric glyph bars so dHash differs per seed and contrast >= 12
    x0 = dark_pad + 24 + (text_seed * 19) % 120
    y0 = dark_pad + 16
    draw.rectangle([x0, y0, x0 + 90 + (text_seed % 5) * 28, y0 + 28], fill=(245, 245, 245))
    draw.rectangle([dark_pad + 280, y0 + 4, dark_pad + 340 + (text_seed % 7) * 14, y0 + 24], fill=(210, 235, 255))
    img.save(path, format="PNG")
    return str(path)


def test_stage25_whole_episode_single_shot_and_unified_romaji_en(tmp_path: Path) -> None:
    segments = [
        {"id": f"s{i}", "startMs": i * 2000, "endMs": i * 2000 + 1600, "language": "jpn", "text": f"セリフ番号{i}"}
        for i in range(1, 321)
    ]
    calls = 0

    def single_shot_llm(prompt: str, _engine: str, _model: str) -> str:
        nonlocal calls
        calls += 1
        assert '"romaji"' in prompt and '"en"' in prompt
        return json.dumps(
            {
                "segments": [
                    {"id": s["id"], "romaji": f"Serifu {idx}", "en": f"Line {idx}"}
                    for idx, s in enumerate(segments, start=1)
                ]
            }
        )

    res = run_stage25_enrich(
        {
            "jobID": "job-single-shot-25",
            "sourceLanguage": "jpn",
            "romanizerEngine": "llm",
            "translatorEngine": "cloudLLM",
            "translatorModel": "gemini-4-hydrogen",
            "batchSize": 25,
            "segments": segments,
            "outputDir": str(tmp_path / "stage25"),
        },
        llm_call=single_shot_llm,
    )

    assert calls == 1
    assert res["totalBatches"] == 1
    assert res["usage"]["requestCount"] == 1
    assert res["segments"][0]["romanized"] == "Serifu 1"
    assert res["segments"][-1]["englishTranslation"] == "Line 320"

    # Long movies (> 500 lines) chunk cleanly into 2 batches
    movie_batches = build_text_batches(
        [{"id": f"m{i}", "text": "短いセリフ"} for i in range(620)],
        engine="cloudLLM",
        model="gemini-4-hydrogen",
        requested_batch_size=25,
    )
    assert [len(b) for b in movie_batches] == [500, 120]

    # Small-context local model chunks cleanly at requested batchSize
    small_batches = build_text_batches(
        [{"id": f"l{i}", "text": "短いセリフ"} for i in range(60)],
        engine="localLLM",
        model="tiny-8k-model",
        requested_batch_size=25,
        context_window_tokens=8192,
    )
    assert [len(b) for b in small_batches] == [25, 25, 10]


def test_stage35_single_shot_sparse_output_omits_clean_lines(tmp_path: Path) -> None:
    cues = [
        {"id": f"c{i}", "index": i, "startMs": i * 2000, "endMs": i * 2000 + 1500, "ocrText": f"Line {i}", "sttOriginal": f"音声{i}"}
        for i in range(1, 241)
    ]
    calls = 0

    def qa_llm(prompt: str, _engine: str, _model: str, _thinking: str) -> str:
        nonlocal calls
        calls += 1
        assert "OMIT ALL CLEAN" in prompt
        # Compact sparse output: only 1 issue out of 240 lines, without repeating original_english
        return json.dumps(
            {
                "suggestions": [
                    {
                        "cue_id": "c42",
                        "suggested_revision": "Corrected idiom line 42",
                        "rationale": "Idiom mismatch",
                    }
                ]
            }
        )

    res = run_stage35_qa(
        {
            "jobID": "job-qa-single-shot",
            "sourceLanguage": "jpn",
            "engine": "geminiAPI",
            "model": "gemini-4-neon",
            "thinkingLevel": "medium",
            "batchSize": 20,
            "cues": cues,
            "outputDir": str(tmp_path / "stage35"),
        },
        llm_call=qa_llm,
    )

    assert calls == 1
    assert res["totalBatches"] == 1
    assert res["usage"]["requestCount"] == 1
    assert len(res["suggestions"]) == 1
    assert res["suggestions"][0]["cueID"] == "c42"
    assert res["suggestions"][0]["originalEnglish"] == "Line 42"
    assert res["suggestions"][0]["alignedSourceSTT"] == "音声42"


def test_stage2_sparse_json_schema_and_prefix_cache_ordering(tmp_path: Path) -> None:
    assert STAGE2_RESPONSE_JSON_SCHEMA["properties"]["cues"]["items"]["required"] == ["id", "text", "confidence"]

    # Sparse payload omitting all false/null optional keys decodes cleanly with defaults
    sparse_json = json.dumps(
        {
            "cues": [
                {"id": "#001", "text": "All relays online.", "confidence": 0.99},
                {"id": "#002", "text": "SECTOR 07", "is_typeset": True, "typeset_category": "sign", "text_color_hex": "#38bdf8", "confidence": 0.97},
            ]
        }
    )
    parsed = parse_and_validate_stage2_response(sparse_json, ["#001", "#002"])
    assert parsed[0]["italic"] is False
    assert parsed[0]["is_dual_speaker"] is False
    assert parsed[0]["secondary_text"] is None
    assert parsed[0]["is_source_hardsub_or_noise"] is False
    assert parsed[0]["is_typeset"] is False
    assert parsed[1]["is_typeset"] is True
    assert parsed[1]["typeset_category"] == "sign"
    assert parsed[1]["text_color_hex"] == "#38BDF8"

    # Prefix-cache ordering: Target Style Sample images + static Show Glossary MUST precede the contact sheet image
    c1 = _make_distinct_crop(tmp_path / "c1.png", text_seed=1)
    sample = _make_distinct_crop(tmp_path / "sample.png", text_seed=99)
    batch = split_into_batches(
        [CueSpec(id="u1", index=1, start_ms=500, end_ms=2000, zone="bottom", crop_path=c1, stage1_text="Hello")],
        glossary=[GlossaryEntrySpec(term="Lockon Stratos", reading="ロックオン", category="Name")],
        style_samples=[StyleSampleSpec(label="Regular", zone="bottom", image_path=sample)],
    )[0]
    artifact = build_contact_sheet(batch, tmp_path / "out")
    prompt = build_batch_prompt(artifact, source_language="jpn")
    contents, _cfg = build_gemini_request_spec(
        artifact,
        prompt,
        Stage2ProviderConfig(engine="geminiAPI", model="gemini-4-hydrogen", media_resolution="HIGH"),
    )

    sample_idx = next(i for i, c in enumerate(contents) if isinstance(c, str) and "Target Style Sample" in c)
    glossary_idx = next(i for i, c in enumerate(contents) if isinstance(c, str) and "Lockon Stratos" in c)
    sheet_idx = next(i for i, c in enumerate(contents) if isinstance(c, str) and "Numbered Subtitle Contact Sheet" in c)
    variable_idx = next(i for i, c in enumerate(contents) if isinstance(c, str) and "EXPECTED CUE IDS" in c)
    assert sample_idx < glossary_idx < sheet_idx < variable_idx


def test_tight_contact_sheet_dark_trim_two_column_packing_and_crop_dedup(tmp_path: Path) -> None:
    # 1. Dark padding trim shrinks excess black border down to compact margin
    padded_path = _make_distinct_crop(tmp_path / "padded.png", text_seed=3, size=(320, 48), dark_pad=40)
    with Image.open(padded_path) as padded_im:
        trimmed = trim_uniform_dark_padding(padded_im)
        assert trimmed.width < padded_im.width - 40
        assert trimmed.height < padded_im.height - 40

    # 2. Narrow crops with >= 6 cues pack automatically into 2 columns (supporting up to 24 cues/sheet)
    narrow_cues: list[CueSpec] = []
    for i in range(24):
        p = _make_distinct_crop(tmp_path / f"narrow_{i:02d}.png", text_seed=i + 1, size=(480, 54))
        narrow_cues.append(CueSpec(id=f"n-{i}", index=i + 1, start_ms=i * 1500, end_ms=i * 1500 + 1000, zone="bottom", crop_path=p))
    batches = split_into_batches(narrow_cues, batch_size=24)
    assert len(batches) == 1
    sheet = build_contact_sheet(batches[0], tmp_path / "two_col")
    assert sheet.columns == 2
    assert len(sheet.entries) == 24

    # 3. Crop deduplication OCRs repeated OP/ED frames once and clones result across duplicates
    # Stage 2 only reads crops inside its output directory (or the job's stage1/crops).
    dedup_dir = tmp_path / "stage2_dedup"
    dedup_dir.mkdir()
    op_crop = _make_distinct_crop(dedup_dir / "op_line.png", text_seed=7, size=(520, 64))
    op_crop_copy = dedup_dir / "op_line_copy.png"
    op_crop_copy.write_bytes(Path(op_crop).read_bytes())
    unique_crop = _make_distinct_crop(dedup_dir / "unique.png", text_seed=19, size=(520, 64))

    provider = MockSequenceProvider(
        [
            json.dumps(
                {
                    "cues": [
                        {"id": "#001", "text": "♪ Daybreak's Bell ♪", "is_typeset": True, "typeset_category": "lyric", "confidence": 0.99},
                        {"id": "#002", "text": "Target acquired.", "confidence": 0.98},
                    ]
                }
            )
        ],
        usages=[(4200, 2800, 180)],
    )
    res = run_stage2_ocr(
        {
            "jobID": "job-dedup",
            "engine": "geminiAPI",
            "model": "gemini-4-hydrogen",
            "outputDir": str(dedup_dir),
            "cues": [
                {"id": "c1", "index": 1, "startMs": 1000, "endMs": 3000, "zone": "top", "cropPath": op_crop},
                {"id": "c2", "index": 2, "startMs": 5000, "endMs": 7000, "zone": "bottom", "cropPath": unique_crop},
                {"id": "c3", "index": 3, "startMs": 90000, "endMs": 92000, "zone": "top", "cropPath": str(op_crop_copy)},
            ],
        },
        provider_override=provider,
    )

    # Provider saw ONLY 2 unique cues, yet all 3 cues returned in original order!
    assert len(provider.calls) == 1
    assert len(provider.calls[0][0].entries) == 2
    assert [c["id"] for c in res["cues"]] == ["c1", "c2", "c3"]
    assert res["cues"][0]["text"] == "♪ Daybreak's Bell ♪"
    assert res["cues"][2]["text"] == "♪ Daybreak's Bell ♪"
    assert res["usage"]["deduplicatedCues"] == 1
    assert res["usage"]["inputTokens"] == 4200
    assert res["usage"]["cachedTokens"] == 2800
    assert res["usage"]["outputTokens"] == 180
    assert res["usage"]["requestCount"] == 1


def test_bitmap_smart_media_resolution_escalation_and_optional_fast_path(tmp_path: Path) -> None:
    c1 = _make_distinct_crop(tmp_path / "bmp1.png", text_seed=11)
    c2 = _make_distinct_crop(tmp_path / "bmp2.png", text_seed=22)

    # Call 1 runs at MEDIUM on bitmap input; c2 returns low confidence (0.72) -> auto-escalates c2 to HIGH!
    provider = MockSequenceProvider(
        [
            json.dumps({"cues": [{"id": "#001", "text": "Low confidence guess", "confidence": 0.72}]}),
            json.dumps({"cues": [{"id": "#001", "text": "Exact HIGH resolution reading.", "confidence": 0.98}]}),
        ],
        usages=[(1200, 0, 90), (2400, 800, 95)],
    )
    res = run_stage2_ocr(
        {
            "jobID": "job-bitmap-opt",
            "engine": "geminiAPI",
            "model": "gemini-4-hydrogen",
            "mediaResolution": "HIGH",
            "isBitmapInput": True,
            "skipVLMOnHighConfidenceBitmap": True,
            "outputDir": str(tmp_path / "stage2_bmp"),
            "cues": [
                {
                    "id": "fast-1",
                    "index": 1,
                    "startMs": 1000,
                    "endMs": 2500,
                    "zone": "bottom",
                    "cropPath": c1,
                    "stage1Text": "All systems nominal.",
                    "stage1Confidence": 0.98,
                    "isBitmapSubtitle": True,
                },
                {
                    "id": "vlm-2",
                    "index": 2,
                    "startMs": 3000,
                    "endMs": 5000,
                    "zone": "bottom",
                    "cropPath": c2,
                    "stage1Text": "Unreadable sign",
                    "stage1Confidence": 0.65,
                    "isBitmapSubtitle": True,
                },
            ],
        },
        provider_override=provider,
    )

    assert res["usage"]["skippedFastPathCues"] == 1
    assert len(provider.calls) == 2
    assert provider.calls[0][2].media_resolution == "MEDIUM"
    assert provider.calls[1][2].media_resolution == "HIGH"
    assert res["cues"][0]["id"] == "fast-1"
    assert res["cues"][0]["text"] == "All systems nominal."
    assert res["cues"][1]["id"] == "vlm-2"
    assert res["cues"][1]["text"] == "Exact HIGH resolution reading."
    assert res["usage"]["requestCount"] == 2
    assert res["usage"]["inputTokens"] == 3600
    assert res["usage"]["cachedTokens"] == 800

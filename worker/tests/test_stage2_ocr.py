from __future__ import annotations

import json
import sys
import types as py_types
from pathlib import Path
from typing import Any

import pytest
from PIL import Image

from multi_lock_on_system_worker.contact_sheet import (
    CueSpec,
    GlossaryEntrySpec,
    STTSnippetSpec,
    StyleSampleSpec,
    build_contact_sheet,
    split_into_batches,
)
from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.prompts import STAGE2_SYSTEM_INSTRUCTION, build_batch_prompt
from multi_lock_on_system_worker.stage2_ocr import (
    DEFAULT_PROVIDER_REGISTRY,
    GeminiVisionProvider,
    MockSequenceProvider,
    SchemaValidationError,
    Stage2ProviderConfig,
    Stage2ProviderError,
    build_gemini_request_spec,
    normalize_gemini_thinking_level,
    parse_and_validate_stage2_response,
    run_stage2_ocr,
)


def _make_png(path: Path, size: tuple[int, int] = (640, 80), color: tuple[int, int, int] = (20, 30, 45)) -> str:
    Image.new("RGB", size, color=color).save(path, format="PNG")
    return str(path)


def test_provider_registry_covers_all_stage2_engines() -> None:
    expected = {"geminiAPI", "mlxVLM", "ollamaLlamaCpp", "openAICustomVision", "paddleOCR", "remoteLAN"}
    assert set(DEFAULT_PROVIDER_REGISTRY.supported_engines) == expected
    for name in expected:
        assert DEFAULT_PROVIDER_REGISTRY.resolve(name).name == name

    with pytest.raises(Stage2ProviderError):
        DEFAULT_PROVIDER_REGISTRY.resolve("nonexistent_engine")


def test_strict_schema_validation_accepts_valid_and_rejects_malformed() -> None:
    valid_json = json.dumps(
        {
            "cues": [
                {
                    "id": "#002",
                    "text": "♪ Shining through the night ♪",
                    "italic": True,
                    "is_dual_speaker": False,
                    "secondary_text": None,
                    "is_source_hardsub_or_noise": False,
                    "noise_reason": None,
                    "is_text_clipped": False,
                    "confidence": 0.98,
                },
                {
                    "id": "#001",
                    "text": "- Lock on!",
                    "italic": False,
                    "is_dual_speaker": True,
                    "secondary_text": "- Target acquired.",
                    "is_source_hardsub_or_noise": False,
                    "noise_reason": None,
                    "is_text_clipped": False,
                    "confidence": 0.96,
                },
            ]
        }
    )

    # Accepts markdown fences and normalizes ordering to expected_labels
    parsed = parse_and_validate_stage2_response(f"```json\n{valid_json}\n```", ["#001", "#002"])
    assert [c["id"] for c in parsed] == ["#001", "#002"]
    assert parsed[0]["is_dual_speaker"] is True
    assert parsed[0]["secondary_text"] == "- Target acquired."
    assert parsed[1]["italic"] is True
    assert "♪" in parsed[1]["text"]

    # Rejects malformed JSON
    with pytest.raises(SchemaValidationError, match="Malformed JSON"):
        parse_and_validate_stage2_response("{bad json", ["#001"])

    # Rejects missing expected ID
    with pytest.raises(SchemaValidationError, match="Missing expected cue IDs"):
        parse_and_validate_stage2_response(valid_json, ["#001", "#002", "#003"])

    # Rejects wrong boolean type
    bad_type = json.dumps(
        {
            "cues": [
                {
                    "id": "#001",
                    "text": "Test",
                    "italic": "yes",
                    "is_dual_speaker": False,
                    "secondary_text": None,
                    "is_source_hardsub_or_noise": False,
                    "noise_reason": None,
                    "confidence": 0.9,
                }
            ]
        }
    )
    with pytest.raises(SchemaValidationError, match="'italic' must be a boolean"):
        parse_and_validate_stage2_response(bad_type, ["#001"])


def test_malformed_batch_retries_cleanly_and_separates_dual_speaker_and_noise(tmp_path: Path) -> None:
    c1 = _make_png(tmp_path / "cue_0001.png")
    c2 = _make_png(tmp_path / "cue_0002.png")
    sample = _make_png(tmp_path / "style.png", size=(480, 64))

    bad_attempt_1 = "not valid json at all"
    bad_attempt_2 = json.dumps(
        {
            "cues": [
                {
                    "id": "#001",
                    "text": "Missing second cue",
                    "italic": False,
                    "is_dual_speaker": False,
                    "secondary_text": None,
                    "is_source_hardsub_or_noise": False,
                    "noise_reason": None,
                    "is_text_clipped": False,
                    "confidence": 0.9,
                }
            ]
        }
    )
    good_attempt_3 = json.dumps(
        {
            "cues": [
                {
                    "id": "#001",
                    "text": "- Wait for Veda!",
                    "italic": False,
                    "is_dual_speaker": True,
                    "secondary_text": "- Launching now.",
                    "is_source_hardsub_or_noise": False,
                    "noise_reason": None,
                    "is_text_clipped": False,
                    "confidence": 0.97,
                },
                {
                    "id": "#002",
                    "text": "制作委員会",
                    "italic": False,
                    "is_dual_speaker": False,
                    "secondary_text": None,
                    "is_source_hardsub_or_noise": True,
                    "noise_reason": "Baked-in Japanese broadcast credit outside target English font style",
                    "is_text_clipped": False,
                    "confidence": 0.94,
                },
            ]
        }
    )

    mock_provider = MockSequenceProvider([bad_attempt_1, bad_attempt_2, good_attempt_3])
    progress_log: list[str] = []
    memory_reports: list[MemoryReleaseReport] = []

    result = run_stage2_ocr(
        {
            "jobID": "job-retry",
            "engine": "geminiAPI",
            "model": "gemini-4-hydrogen",
            "mediaResolution": "HIGH",
            "thinkingLevel": "low",
            "batchSize": 18,
            "sourceLanguage": "jpn",
            "outputDir": str(tmp_path / "stage2"),
            "cues": [
                {"id": "uuid-1", "index": 1, "startMs": 500, "endMs": 2000, "zone": "bottom", "cropPath": c1, "stage1Text": "Wait for Veda"},
                {"id": "uuid-2", "index": 2, "startMs": 2500, "endMs": 4000, "zone": "top", "cropPath": c2, "stage1Text": "制作委員会"},
            ],
            "styleSamples": [{"label": "Regular", "zone": "bottom", "imagePath": sample}],
            "glossary": [{"term": "Veda", "reading": "ヴェーダ", "category": "System"}],
            "sttSegments": [{"id": "stt-1", "startMs": 600, "endMs": 1900, "language": "jpn", "text": "ヴェーダを待て", "englishTranslation": "Wait for Veda"}],
        },
        provider_override=mock_provider,
        on_progress=lambda _f, _c, _t, msg: progress_log.append(msg),
        on_memory=lambda rep: memory_reports.append(rep),
    )

    assert result["retriesUsed"] == 2
    assert result["batchesProcessed"] == 1
    assert len(result["sheetPaths"]) == 1
    assert Path(result["sheetPaths"][0]).is_file()
    assert len(mock_provider.calls) == 3
    assert "IMPORTANT RETRY CORRECTION" in mock_provider.calls[1][1]
    assert "IMPORTANT RETRY CORRECTION" in mock_provider.calls[2][1]

    cues_out = result["cues"]
    assert [c["id"] for c in cues_out] == ["uuid-1", "uuid-2"]
    assert cues_out[0]["isDualSpeaker"] is True
    assert cues_out[0]["secondaryText"] == "- Launching now."
    assert cues_out[1]["isSourceHardsubOrNoise"] is True
    assert "broadcast credit" in (cues_out[1]["noiseReason"] or "")
    assert len(memory_reports) == 1
    assert any("Transcribing sheet 1 / 1" in m for m in progress_log)


@pytest.mark.parametrize("resolution", ["MEDIUM", "HIGH", "ULTRA_HIGH"])
def test_gemini_provider_wires_media_resolution_thinking_level_and_prompt_rules(
    tmp_path: Path,
    resolution: str,
) -> None:
    from google.genai import types as genai_types

    c1 = _make_png(tmp_path / "cue_0001.png")
    sample = _make_png(tmp_path / "sample.png", size=(480, 64))
    batch = split_into_batches(
        [CueSpec(id="u1", index=1, start_ms=500, end_ms=2000, zone="bottom", crop_path=c1, stage1_text="I'll be there")],
        glossary=[GlossaryEntrySpec(term="Lockon Stratos", reading="ロックオン", category="Character")],
        stt_segments=[STTSnippetSpec(id="s1", start_ms=500, end_ms=2000, language="jpn", text="ロックオン", romanized="Rokkuon", english_translation="Lockon")],
        style_samples=[StyleSampleSpec(label="Regular", zone="bottom", image_path=sample)],
    )[0]
    artifact = build_contact_sheet(batch, tmp_path / "out")
    prompt = build_batch_prompt(artifact, source_language="jpn")

    # Verify prompt rules cover every S-018 requirement
    for expected_phrase in ("♪", "I / l / 1", "is_dual_speaker", "is_source_hardsub_or_noise", "Target Style Samples", "is_text_clipped"):
        assert expected_phrase in STAGE2_SYSTEM_INSTRUCTION
    # Only subtitles are transcribed, and an empty screen gives an empty string.
    for ignored in ("background artwork", "animation lines", "film grain", "watermarks", "Japanese production credits"):
        assert ignored in STAGE2_SYSTEM_INSTRUCTION
    assert 'shows no subtitle, "text" MUST be an empty string ("")' in STAGE2_SYSTEM_INSTRUCTION
    assert "Lockon Stratos" in prompt
    assert "Rokkuon" in prompt
    assert "#001" in prompt

    cfg = Stage2ProviderConfig(
        engine="geminiAPI",
        model="gemini-4-hydrogen",
        media_resolution=resolution,
        thinking_level="low",
        temperature=0.0,
    )
    contents, gen_config = build_gemini_request_spec(artifact, prompt, cfg)

    assert gen_config.response_mime_type == "application/json"
    assert gen_config.system_instruction == STAGE2_SYSTEM_INSTRUCTION
    assert gen_config.thinking_config.thinking_level == genai_types.ThinkingLevel.LOW

    # Confirm image parts carry exact PartMediaResolutionLevel for MEDIUM, HIGH, and ULTRA_HIGH
    image_parts = [p for p in contents if isinstance(p, genai_types.Part)]
    assert len(image_parts) == 2  # 1 Target Style Sample + 1 contact sheet
    expected_part_res = getattr(genai_types.PartMediaResolutionLevel, f"MEDIA_RESOLUTION_{resolution}")
    for part in image_parts:
        assert part.media_resolution.level == expected_part_res

    if resolution in {"MEDIUM", "HIGH"}:
        expected_cfg_res = getattr(genai_types.MediaResolution, f"MEDIA_RESOLUTION_{resolution}")
        assert gen_config.media_resolution == expected_cfg_res

    # Verify Gemini 4 thinking_level never sends MINIMAL and clamps xhigh on gemini-4-carbon
    assert normalize_gemini_thinking_level("minimal", "gemini-4-hydrogen") == "low"
    assert normalize_gemini_thinking_level("xhigh", "gemini-4-carbon") == "high"
    assert normalize_gemini_thinking_level("xhigh", "gemini-4-neon") == "xhigh"

    # Verify GeminiVisionProvider executes cleanly against a fake google-genai client
    captured: dict[str, Any] = {}

    class FakeModels:
        def generate_content(self, *, model: str, contents: Any, config: Any) -> Any:
            captured["model"] = model
            captured["contents"] = contents
            captured["config"] = config
            return py_types.SimpleNamespace(text='{"cues":[]}')

    fake_client = py_types.SimpleNamespace(models=FakeModels())
    provider = GeminiVisionProvider(client_factory=lambda _key: fake_client)
    raw = provider.transcribe_sheet(artifact, prompt, cfg)
    assert raw == '{"cues":[]}'
    assert captured["model"] == "gemini-4-hydrogen"


def test_local_mlx_and_pytorch_stages_invoke_explicit_memory_handoff(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    calls: list[str] = []

    fake_mlx_core = py_types.ModuleType("mlx.core")
    fake_mlx_core.metal = py_types.SimpleNamespace(clear_cache=lambda: calls.append("mx.metal.clear_cache"))  # type: ignore[attr-defined]

    fake_torch = py_types.ModuleType("torch")
    fake_torch.mps = py_types.SimpleNamespace(  # type: ignore[attr-defined]
        is_available=lambda: True,
        empty_cache=lambda: calls.append("torch.mps.empty_cache"),
    )

    monkeypatch.setitem(sys.modules, "mlx.core", fake_mlx_core)
    monkeypatch.setitem(sys.modules, "torch", fake_torch)

    report = release_accelerator_memory("stage2_mlx_vlm")
    assert report.mlx_cache_cleared is True
    assert report.torch_mps_cleared is True
    assert calls == ["mx.metal.clear_cache", "torch.mps.empty_cache"]

    # Also verify run_stage2_ocr invokes memory handoff cleanly in finally even on provider runs
    calls.clear()
    c1 = _make_png(tmp_path / "cue_0001.png")
    good = json.dumps(
        {
            "cues": [
                {
                    "id": "#001",
                    "text": "Local MLX line",
                    "italic": False,
                    "is_dual_speaker": False,
                    "secondary_text": None,
                    "is_source_hardsub_or_noise": False,
                    "noise_reason": None,
                    "is_text_clipped": False,
                    "confidence": 0.95,
                }
            ]
        }
    )
    seen_reports: list[MemoryReleaseReport] = []
    run_stage2_ocr(
        {
            "jobID": "job-mlx",
            "engine": "mlxVLM",
            "model": "mlx-community/gemma-4-26b-a4b-it-4bit",
            "outputDir": str(tmp_path / "s2"),
            "cues": [{"id": "u1", "index": 1, "startMs": 0, "endMs": 1000, "cropPath": c1}],
        },
        provider_override=MockSequenceProvider([good], uses_local_accelerator=True),
        on_memory=lambda r: seen_reports.append(r),
    )
    assert calls == ["mx.metal.clear_cache", "mx.metal.clear_cache", "torch.mps.empty_cache"], "after the batch, then at the end"
    assert len(seen_reports) == 1
    assert seen_reports[0].mlx_cache_cleared is True

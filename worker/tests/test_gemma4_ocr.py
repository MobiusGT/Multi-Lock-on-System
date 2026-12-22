"""Gemma 4 local OCR: vision budget, small sheets, greedy decoding and thinking off. No weights are downloaded."""

from __future__ import annotations

import json
import math
import re
import sys
import tomllib
import types as py_types
from pathlib import Path
from typing import Any

import pytest
from PIL import Image

from multi_lock_on_system_worker.mlx_vlm_session import (
    GEMMA4_OCR_SOFT_TOKENS,
    GEMMA4_VERBATIM_INSTRUCTION,
    MLXVLMSession,
    focused_sheet_cues,
    is_gemma4,
    strip_reasoning,
)
from multi_lock_on_system_worker.rate_limit import DailyQuotaExhaustedError
from multi_lock_on_system_worker.stage2_ocr import MLXVLMProvider, Stage2ProviderError, run_stage2_ocr

GEMMA = "mlx-community/gemma-4-31b-it-4bit"
QWEN = "mlx-community/Qwen3.8-27B-4bit"


class FakeVLM:
    """Records calls the way locked mlx-vlm 0.8.3 consumes them."""

    def __init__(self, monkeypatch: pytest.MonkeyPatch, model_type: str, reply: Any = None) -> None:
        self.loads: list[str] = []
        self.templates: list[dict[str, Any]] = []
        self.generations: list[dict[str, Any]] = []
        self.prompts: list[str] = []
        self.budgets: list[int | None] = []
        self._reply = reply or self._numbered_reply
        module = py_types.ModuleType("mlx_vlm")
        prompt_utils = py_types.ModuleType("mlx_vlm.prompt_utils")

        def load(name: str) -> tuple[Any, Any]:
            self.loads.append(name)
            image_processor = py_types.SimpleNamespace()
            if model_type.startswith("gemma4"):
                image_processor.max_soft_tokens = 280
            return (
                py_types.SimpleNamespace(config=py_types.SimpleNamespace(model_type=model_type)),
                py_types.SimpleNamespace(image_processor=image_processor),
            )

        def apply_chat_template(_processor: Any, _config: Any, prompt: str, **kwargs: Any) -> str:
            self.templates.append(kwargs)
            return prompt

        def generate(_model: Any, processor: Any, prompt: str, **kwargs: Any) -> Any:
            self.prompts.append(prompt)
            self.generations.append(kwargs)
            self.budgets.append(getattr(processor.image_processor, "max_soft_tokens", None))
            return py_types.SimpleNamespace(text=self._reply(prompt))

        module.load = load  # type: ignore[attr-defined]
        module.generate = generate  # type: ignore[attr-defined]
        prompt_utils.apply_chat_template = apply_chat_template  # type: ignore[attr-defined]
        module.prompt_utils = prompt_utils  # type: ignore[attr-defined]
        monkeypatch.setitem(sys.modules, "mlx_vlm", module)
        monkeypatch.setitem(sys.modules, "mlx_vlm.prompt_utils", prompt_utils)

    @staticmethod
    def _numbered_reply(prompt: str) -> str:
        # Echo each expected cue's start time so the test can prove that labels map back to the right cue.
        cues = re.findall(r"^- (#\d{3}) \((\S+) ->", prompt, re.MULTILINE)
        return json.dumps({"cues": [{"id": label, "text": start, "confidence": 0.9} for label, start in cues]})


def _payload(tmp_path: Path, count: int, model: str, **extra: Any) -> dict[str, Any]:
    cues = []
    for i in range(count):
        path = tmp_path / "s2" / f"cue_{i:04d}.png"
        path.parent.mkdir(parents=True, exist_ok=True)
        # Real 1080p bottom-zone crop size. The varying fill keeps crop deduplication out of the way.
        image = Image.new("RGB", (1612, 172), (40 + i, 60, 80))
        image.paste((255, 255, 255), (200, 60, 1400, 110))
        image.save(path)
        cues.append({"id": f"cue-{i}", "index": i + 1, "startMs": i * 1000, "endMs": i * 1000 + 900, "cropPath": str(path)})
    return {
        "jobID": "job", "engine": "mlxVLM", "model": model, "outputDir": str(tmp_path / "s2"),
        "checkpointFingerprint": "fp", "cues": cues, **extra,
    }


def _expected_texts(count: int) -> list[str]:
    return [f"00:{i:02d}.000" for i in range(count)]


@pytest.mark.parametrize("model_type", ["gemma4", "gemma4_unified"])
def test_gemma4_uses_full_vision_budget_small_sheets_and_greedy_decoding(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, model_type: str
) -> None:
    fake = FakeVLM(monkeypatch, model_type)
    result = run_stage2_ocr(_payload(tmp_path, 7, GEMMA))

    # Results return to their own cues in order, although the model saw four separate sheets.
    assert [row["id"] for row in result["cues"]] == [f"cue-{i}" for i in range(7)]
    assert [row["text"] for row in result["cues"]] == _expected_texts(7)
    assert [row["sheetLabel"] for row in result["cues"]] == [f"#{i + 1:03d}" for i in range(7)]
    assert len(fake.generations) == math.ceil(7 / 2)
    assert fake.loads == [GEMMA], "one model load must serve every sheet"

    assert set(fake.budgets) == {GEMMA4_OCR_SOFT_TOKENS} == {1120}
    for call, template, prompt in zip(fake.generations, fake.templates, fake.prompts):
        assert call["temperature"] == 0.0
        assert "temp" not in call, "mlx-vlm 0.8 ignores `temp` and samples at the checkpoint temperature"
        assert template["enable_thinking"] is False
        assert GEMMA4_VERBATIM_INSTRUCTION in prompt
        sheet = call["image"][-1]
        # Gemma scales each image to at most `budget * 48 * 48` pixels. Crops must not shrink below native size.
        assert math.sqrt(GEMMA4_OCR_SOFT_TOKENS * 48 * 48 / (sheet.width * sheet.height)) >= 1.0


def test_other_local_models_keep_full_sheets_but_decode_greedily(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeVLM(monkeypatch, "qwen3_5")
    result = run_stage2_ocr(_payload(tmp_path, 7, QWEN))
    assert [row["text"] for row in result["cues"]] == _expected_texts(7)
    assert len(fake.generations) == 1
    assert fake.budgets == [None]
    assert fake.generations[0]["temperature"] == 0.0
    assert fake.templates[0]["enable_thinking"] is False
    assert GEMMA4_VERBATIM_INSTRUCTION not in fake.prompts[0]


def test_quota_fallback_to_gemma4_also_splits_the_large_sheet(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeVLM(monkeypatch, "gemma4")

    class ExhaustedCloud:
        name = "geminiAPI"
        uses_local_accelerator = False

        def transcribe_sheet(self, *_: Any) -> str:
            raise DailyQuotaExhaustedError(
                completed_batches=0, total_batches=1, retry_after_seconds=60, checkpoint_path="", detail="daily quota"
            )

    payload = _payload(
        tmp_path, 5, "gemini-4-hydrogen",
        dailyQuotaAction="fallback_local_or_lan", fallbackEngine="mlxVLM", fallbackModel=GEMMA,
    )
    payload["engine"] = "geminiAPI"
    result = run_stage2_ocr(payload, provider_override=ExhaustedCloud())
    assert [row["text"] for row in result["cues"]] == _expected_texts(5)
    assert len(fake.generations) == 3
    assert set(fake.budgets) == {1120}


def test_model_is_dropped_before_accelerator_memory_is_released(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    FakeVLM(monkeypatch, "gemma4")
    from multi_lock_on_system_worker import stage2_ocr

    provider = MLXVLMProvider()
    loaded_at_release: list[Any] = []
    release = stage2_ocr.release_accelerator_memory
    monkeypatch.setattr(
        stage2_ocr, "release_accelerator_memory",
        lambda label: (loaded_at_release.append(provider._session._model), release(label))[1],
    )
    run_stage2_ocr(_payload(tmp_path, 3, GEMMA), provider_override=provider)
    assert loaded_at_release == [None]


def test_raw_sign_ocr_uses_the_same_gemma4_settings(monkeypatch: pytest.MonkeyPatch) -> None:
    from io import BytesIO

    from multi_lock_on_system_worker.raw_sign_ocr import (
        MLXVLMRawSignProvider, NormalizedBBox, RawSignCropSpec, RawSignProviderConfig,
    )

    fake = FakeVLM(monkeypatch, "gemma4", reply=lambda _prompt: '<|channel>thought\n<channel|>{"signs": []}')
    buffer = BytesIO()
    Image.new("RGB", (320, 120)).save(buffer, format="PNG")
    crops = [
        (RawSignCropSpec(f"s{i}", "", NormalizedBBox(0, 0, 1, 1), 0, 1000), buffer.getvalue()) for i in range(3)
    ]
    text = MLXVLMRawSignProvider().recognize_and_translate(crops, "Read", RawSignProviderConfig("mlxVLM", GEMMA))
    assert text == '{"signs": []}'
    assert fake.budgets == [1120]
    assert fake.generations[0]["temperature"] == 0.0
    assert len(fake.generations[0]["image"]) == 3, "one image per sign"
    assert fake.templates[0] == {"num_images": 3, "enable_thinking": False}


def test_family_detection_and_sheet_limits(tmp_path: Path) -> None:
    assert is_gemma4("gemma4:12b") and is_gemma4("/m/models--mlx-community--gemma-4-12b-it-4bit/snapshots/a")
    assert not is_gemma4("gemma-3-12b") and not is_gemma4(QWEN) and not is_gemma4("gemma-40b")
    linked = tmp_path / "my-model"
    linked.mkdir()
    (linked / "config.json").write_text('{"model_type": "gemma4_unified"}')
    assert is_gemma4(str(linked))
    assert focused_sheet_cues("ollamaLlamaCpp", "gemma4:31b") == 2
    assert focused_sheet_cues("mlxVLM", "mlx-community/PaddleOCR-VL-1.8-8bit") == 2
    assert focused_sheet_cues("mlxVLM", QWEN) is None
    assert focused_sheet_cues("geminiAPI", "gemma-4-31b-it") is None
    assert strip_reasoning("<think>\n\n</think>\n{}") == "{}"


def test_missing_mlx_vlm_reports_the_install_step(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    monkeypatch.setitem(sys.modules, "mlx_vlm", None)
    with pytest.raises(Stage2ProviderError, match="mlx-vlm is not installed"):
        run_stage2_ocr(_payload(tmp_path, 1, GEMMA))


def test_session_swaps_models_without_keeping_both(monkeypatch: pytest.MonkeyPatch) -> None:
    fake = FakeVLM(monkeypatch, "gemma4", reply=lambda _prompt: "ok")
    session = MLXVLMSession()
    image = Image.new("RGB", (64, 32))
    for name in (GEMMA, GEMMA, "other/gemma-4-e4b"):
        session.transcribe(name, system="s", prompt="p", images=[image], temperature=0.0)
    assert fake.loads == [GEMMA, "other/gemma-4-e4b"]


def test_locked_mlx_vlm_version_matches_the_verified_api() -> None:
    lock = tomllib.loads((Path(__file__).parents[1] / "uv.lock").read_text(encoding="utf-8"))
    version = next(p["version"] for p in lock["package"] if p["name"] == "mlx-vlm")
    assert version.startswith("0.8."), "Recheck `temperature` and `max_soft_tokens` in mlx_vlm_session.py"

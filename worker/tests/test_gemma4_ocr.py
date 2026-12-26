"""Local OCR models: one enlarged crop per call, vision budget, greedy decoding and thinking off. No weights are downloaded."""

from __future__ import annotations

import json
import re
import sys
import tomllib
import types as py_types
from pathlib import Path
from typing import Any

import numpy as np
import pytest
from PIL import Image, ImageChops, ImageDraw, ImageFont, ImageStat

from multi_lock_on_system_worker.mlx_vlm_session import (
    GEMMA4_OCR_SOFT_TOKENS,
    GEMMA4_VERBATIM_INSTRUCTION,
    QWEN4_CHAT_TEMPLATE,
    MLXVLMSession,
    is_gemma4,
    is_qwen4,
    reads_one_cue_per_image,
    strip_reasoning,
)
from multi_lock_on_system_worker.rate_limit import DailyQuotaExhaustedError
from multi_lock_on_system_worker.stage2_ocr import MLXVLMProvider, MockSequenceProvider, Stage2ProviderError, run_stage2_ocr

GEMMA = "mlx-community/gemma-4-31b-it-4bit"
QWEN = "mlx-community/Qwen3.8-27B-4bit"
QWEN_4 = "mlx-community/Qwen4-35B-A3B-oQ3e-mtp"
PADDLE = "mlx-community/PaddleOCR-VL-1.8-8bit"


class FakeVLM:
    """Records calls the way locked mlx-vlm 0.8.3 consumes them. A reply may be a pair of text and finish reason."""

    def __init__(self, monkeypatch: pytest.MonkeyPatch, model_type: str, reply: Any = None, certainty: float = 0.9) -> None:
        self.loads: list[str] = []
        self.load_options: list[dict[str, Any]] = []
        self.templates: list[dict[str, Any]] = []
        self.layouts: list[list[str]] = []
        self.generations: list[dict[str, Any]] = []
        self.prompts: list[str] = []
        self.budgets: list[int | None] = []
        self._reply = reply or self._numbered_reply
        module = py_types.ModuleType("mlx_vlm")
        prompt_utils = py_types.ModuleType("mlx_vlm.prompt_utils")

        def load(name: str, **options: Any) -> tuple[Any, Any]:
            self.loads.append(name)
            self.load_options.append(options)
            image_processor = py_types.SimpleNamespace()
            if model_type.startswith("gemma4"):
                image_processor.max_soft_tokens = 280
            return (
                py_types.SimpleNamespace(config=py_types.SimpleNamespace(model_type=model_type)),
                py_types.SimpleNamespace(
                    image_processor=image_processor, chat_template=None if model_type.startswith("qwen4") else "template"
                ),
            )

        def apply_chat_template(_processor: Any, _config: Any, prompt: Any, **kwargs: Any) -> str:
            self.templates.append(kwargs)
            if isinstance(prompt, str):
                return prompt
            (message,) = prompt
            self.layouts.append([part["type"] for part in message["content"]])
            return "".join(part.get("text", "") for part in message["content"])

        def answer(processor: Any, prompt: str, kwargs: dict[str, Any]) -> tuple[str, str]:
            self.prompts.append(prompt)
            self.generations.append(kwargs)
            self.budgets.append(getattr(processor.image_processor, "max_soft_tokens", None))
            reply = self._reply(prompt)
            return reply if isinstance(reply, tuple) else (reply, "stop")

        def generate(_model: Any, processor: Any, prompt: str, **kwargs: Any) -> Any:
            text, finish_reason = answer(processor, prompt, kwargs)
            return py_types.SimpleNamespace(text=text, finish_reason=finish_reason)

        def stream_generate(_model: Any, processor: Any, prompt: str, **kwargs: Any) -> Any:
            text, finish_reason = answer(processor, prompt, kwargs)
            logprobs = np.log(np.array([1 - certainty, certainty]))
            for word in re.findall(r"\s*\S+", text):
                yield py_types.SimpleNamespace(text=word, token=1, logprobs=logprobs, finish_reason=None)
            yield py_types.SimpleNamespace(text="", token=1, logprobs=logprobs, finish_reason=finish_reason)

        module.load = load  # type: ignore[attr-defined]
        module.generate = generate  # type: ignore[attr-defined]
        module.stream_generate = stream_generate  # type: ignore[attr-defined]
        prompt_utils.apply_chat_template = apply_chat_template  # type: ignore[attr-defined]
        module.prompt_utils = prompt_utils  # type: ignore[attr-defined]
        monkeypatch.setitem(sys.modules, "mlx_vlm", module)
        monkeypatch.setitem(sys.modules, "mlx_vlm.prompt_utils", prompt_utils)

    @staticmethod
    def _numbered_reply(prompt: str) -> str:
        # Echo each expected cue's start time so the test can prove that labels map back to the right cue.
        cues = re.findall(r"^- (#\d{3}) \((\S+) ->", prompt, re.MULTILINE)
        return json.dumps({"cues": [{"id": label, "text": start, "confidence": 0.9} for label, start in cues]})


def _payload(tmp_path: Path, count: int, model: str, size: tuple[int, int] = (1612, 172), **extra: Any) -> dict[str, Any]:
    cues = []
    for i in range(count):
        path = tmp_path / "s2" / f"cue_{i:04d}.png"
        path.parent.mkdir(parents=True, exist_ok=True)
        # The varying fill keeps crop deduplication out of the way.
        image = Image.new("RGB", size, (40 + i, 60, 80))
        image.paste((255, 255, 255), (size[0] // 8, size[1] // 3, size[0] * 7 // 8, size[1] * 2 // 3))
        image.save(path)
        cues.append({
            "id": f"cue-{i}", "index": i + 1, "startMs": i * 1000, "endMs": i * 1000 + 900, "cropPath": str(path),
            "stage1Text": f"StDfE room {i:02d}",
        })
    return {
        "jobID": "job", "engine": "mlxVLM", "model": model, "outputDir": str(tmp_path / "s2"),
        "checkpointFingerprint": "fp", "cues": cues, **extra,
    }


def _expected_texts(count: int) -> list[str]:
    return [f"00:{i:02d}.000" for i in range(count)]


@pytest.mark.parametrize("model_type", ["gemma4", "gemma4_unified"])
def test_gemma4_reads_one_enlarged_crop_per_call_with_its_full_vision_budget(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, model_type: str
) -> None:
    fake = FakeVLM(monkeypatch, model_type)
    progress: list[str] = []
    result = run_stage2_ocr(
        _payload(tmp_path, 7, GEMMA, size=(420, 56), batchSize=4),
        on_progress=lambda _fraction, _current, _total, message: progress.append(message),
    )

    # Every result returns to its own cue in order, although the model saw seven separate images.
    assert [row["id"] for row in result["cues"]] == [f"cue-{i}" for i in range(7)]
    assert [row["text"] for row in result["cues"]] == _expected_texts(7)
    assert [row["sheetLabel"] for row in result["cues"]] == ["#001", "#002", "#003", "#004", "#001", "#002", "#003"]
    assert len(fake.generations) == 7
    assert fake.loads == [GEMMA], "one model load must serve every cue"
    assert [m for m in progress if m.startswith("Transcribing cue")] == [f"Transcribing cue {i} / 7 (mlxVLM)…" for i in range(1, 8)]

    assert set(fake.budgets) == {GEMMA4_OCR_SOFT_TOKENS} == {1120}
    for i, (call, template, prompt) in enumerate(zip(fake.generations, fake.templates, fake.prompts)):
        assert call["temperature"] == 0.0
        assert "temp" not in call, "mlx-vlm 0.8 ignores `temp` and samples at the checkpoint temperature"
        assert template == {"num_images": 1, "enable_thinking": False}
        assert fake.layouts[i] == ["image", "text"], "the Gemma 4 card asks for images first"
        assert GEMMA4_VERBATIM_INSTRUCTION in prompt
        assert [image.size for image in call["image"]] == [(1260, 168)], "the crop alone, enlarged 3x"
        assert call["image"][0].getpixel((3, 3)) == (40 + i, 60, 80), "no header above the crop"
        assert len(re.findall(r"^- #\d{3} ", prompt, re.MULTILINE)) == 1
        assert "StDfE" not in prompt, "a misread neighbor cue must not be copied"
    assert not list(tmp_path.rglob("focused_*")), "single crops need no files"


def test_small_crops_are_enlarged_cleanly_and_hd_crops_stay_untouched(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeVLM(monkeypatch, "gemma4")
    payload = _payload(tmp_path, 3, GEMMA)
    font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 30)
    originals = []
    for cue, size in zip(payload["cues"], [(420, 56), (1200, 110), (1612, 172)]):
        image = Image.new("RGB", size, (70, 90, 120))
        ImageDraw.Draw(image).text((20, 10), f"Store room 0{len(originals)}", font=font, fill="white", stroke_width=2, stroke_fill="black")
        image.save(cue["cropPath"])
        originals.append(image)
    run_stage2_ocr(payload)

    sent = [call["image"][0] for call in fake.generations]
    assert [image.size for image in sent] == [(1260, 168), (2400, 220), (1612, 172)]
    assert ImageChops.difference(sent[2], originals[2]).getbbox() is None
    for image, original in zip(sent[:2], originals):
        # Shrinking the enlarged crop gives the original back, so no detail was lost or invented.
        restored = image.resize(original.size, Image.Resampling.LANCZOS)
        assert max(ImageStat.Stat(ImageChops.difference(restored, original)).mean) < 1.5
        assert image.convert("L").getextrema() == (0, 255), "outline and fill keep their contrast"


@pytest.mark.parametrize("reply", [
    '{"cues": [{"id": "#002", "text": "", "confidence": 0.98}]}', '{"cues": []}', '```json\n""\n```', "[]", "", " \n",
])
def test_an_empty_screen_comes_back_as_empty_text(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, reply: str) -> None:
    fake = FakeVLM(
        monkeypatch, "gemma4",
        reply=lambda prompt: reply if "- #002 " in prompt else FakeVLM._numbered_reply(prompt),
    )
    result = run_stage2_ocr(_payload(tmp_path, 3, GEMMA, size=(420, 56)))
    assert [row["text"] for row in result["cues"]] == ["00:00.000", "", "00:02.000"]
    assert not any(row["isSourceHardsubOrNoise"] for row in result["cues"]), "the app decides what an empty cue means"
    assert result["retriesUsed"] == (0 if reply.strip() else 2), "silence is checked again, an answer is not"
    assert len(fake.generations) == 3 + result["retriesUsed"]


def test_a_model_that_never_answers_fails_instead_of_emptying_every_cue(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    FakeVLM(monkeypatch, "gemma4", reply=lambda _prompt: "")
    with pytest.raises(Stage2ProviderError, match="Cue #5 .*empty response"):
        run_stage2_ocr(_payload(tmp_path, 8, GEMMA, size=(420, 56)))


@pytest.mark.parametrize("reply", [
    '{"cues": [{"id": "#001", "text": "Store room 03", "confidence": 0.97}]}',
    '{"id": "1", "text": "Store room 03", "confidence": 0.97}',
])
def test_the_only_entry_belongs_to_the_only_crop(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, reply: str) -> None:
    FakeVLM(monkeypatch, "gemma4", reply=lambda _prompt: reply)
    result = run_stage2_ocr(_payload(tmp_path, 3, GEMMA))
    assert [(row["id"], row["text"]) for row in result["cues"]] == [(f"cue-{i}", "Store room 03") for i in range(3)]
    assert result["retriesUsed"] == 0


def test_every_local_model_reads_one_cue_per_call_and_decodes_greedily(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeVLM(monkeypatch, "qwen3_5")
    result = run_stage2_ocr(_payload(tmp_path, 7, QWEN))
    assert [row["text"] for row in result["cues"]] == _expected_texts(7)
    assert len(fake.generations) == 7
    assert fake.budgets == [None] * 7
    assert {call["temperature"] for call in fake.generations} == {0.0}
    assert fake.templates[0]["enable_thinking"] is False
    assert fake.layouts == [["image", "text"]] * 7
    assert fake.load_options == [{}]
    assert GEMMA4_VERBATIM_INSTRUCTION not in fake.prompts[0]


@pytest.mark.parametrize(("model", "model_type", "sampling"), [
    (GEMMA, "gemma4", {"temperature": 1.0, "top_p": 0.95, "top_k": 64}),
    (QWEN, "qwen3_5", {"temperature": 0.7, "top_p": 0.8, "top_k": 20, "presence_penalty": 1.5, "presence_context_size": 1024}),
])
def test_a_read_that_loops_is_read_once_more_with_the_cards_sampling(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, model: str, model_type: str, sampling: dict[str, Any]
) -> None:
    fake = FakeVLM(monkeypatch, model_type, reply=lambda prompt: (
        ('{"cues": [{"id": "#001", "text": "go go go go', "length") if len(fake.generations) == 1 else FakeVLM._numbered_reply(prompt)
    ))
    result = run_stage2_ocr(_payload(tmp_path, 2, model))
    assert [row["text"] for row in result["cues"]] == _expected_texts(2)
    assert result["retriesUsed"] == 0
    settings = [{k: v for k, v in call.items() if k != "image"} for call in fake.generations]
    assert settings == [{"temperature": 0.0, "max_tokens": 1024}, {**sampling, "max_tokens": 1024}, {"temperature": 0.0, "max_tokens": 1024}]


HERETIC_GEMMA = "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-{}bit"
HERETIC_QWEN = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-{}bit"


@pytest.mark.parametrize("installed", [False, True], ids=["repository", "folder"])
@pytest.mark.parametrize("bits", [4, 5, 6])
@pytest.mark.parametrize(("name", "model_type"), [(HERETIC_GEMMA, "gemma4"), (HERETIC_QWEN, "qwen3_5")])
def test_heretic_translators_read_subtitles_and_signs_with_the_settings_of_their_family(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, name: str, model_type: str, bits: int, installed: bool
) -> None:
    """18g: they keep their vision encoder. The app names an installed model by its folder, `owner--name`."""
    from io import BytesIO

    from multi_lock_on_system_worker.raw_sign_ocr import (
        MLXVLMRawSignProvider, NormalizedBBox, RawSignCropSpec, RawSignProviderConfig,
    )

    model = name.format(bits)
    if installed:
        model = str(tmp_path / "models" / model.replace("/", "--"))
    gemma = model_type == "gemma4"
    assert is_gemma4(model) is gemma
    assert reads_one_cue_per_image("mlxVLM", model)

    # The second read loops, so it is read once more with the sampling of the model card.
    fake = FakeVLM(monkeypatch, model_type, reply=lambda prompt: (
        ('{"cues": [{"id": "#001", "text": "go go go', "length") if len(fake.generations) == 2 else FakeVLM._numbered_reply(prompt)
    ))
    result = run_stage2_ocr(_payload(tmp_path, 3, model, size=(420, 56)))
    assert [row["text"] for row in result["cues"]] == _expected_texts(3)
    assert fake.loads == [model]
    assert fake.layouts == [["image", "text"]] * 3, "the second try sends the same prompt"
    assert fake.budgets == [1120 if gemma else None] * 4
    assert all(template["enable_thinking"] is False and template["num_images"] == 1 for template in fake.templates)
    assert [call["temperature"] for call in fake.generations] == [0.0, 0.0, 1.0 if gemma else 0.7, 0.0]

    signs = FakeVLM(monkeypatch, model_type, reply=lambda _prompt: '{"signs": []}')
    buffer = BytesIO()
    Image.new("RGB", (320, 120)).save(buffer, format="PNG")
    crops = [(RawSignCropSpec(f"s{i}", "", NormalizedBBox(0, 0, 1, 1), 0, 1000), buffer.getvalue()) for i in range(2)]
    assert MLXVLMRawSignProvider().recognize_and_translate(crops, "Read", RawSignProviderConfig("mlxVLM", model)) == '{"signs": []}'
    assert signs.layouts == [["image", "image", "text"]]
    assert signs.budgets == [1120 if gemma else None]
    assert signs.templates[0]["enable_thinking"] is False


def test_paddleocr_vl_gets_its_fixed_prompt_and_answers_in_plain_text(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    lines = iter(["Fight! I'll handle room 03.", "第12話「紅葉」", *[""] * 3])
    fake = FakeVLM(monkeypatch, "paddleocr_vl", reply=lambda _prompt: next(lines), certainty=0.8)
    sample = tmp_path / "s2" / "style.png"
    payload = _payload(tmp_path, 3, PADDLE, size=(420, 56), styleSamples=[{"imagePath": str(sample), "label": "Dialogue"}])
    Image.new("RGB", (200, 80)).save(sample)
    result = run_stage2_ocr(payload)
    assert [row["text"] for row in result["cues"]] == ["Fight! I'll handle room 03.", "第12話「紅葉」", ""]
    assert [row["confidence"] for row in result["cues"]] == [pytest.approx(0.8), pytest.approx(0.8), 0.0]
    assert set(fake.prompts) == {"OCR:"}, "it repeats any other instruction instead of reading"
    for call in fake.generations:
        assert [image.size for image in call["image"]] == [(1260, 168)], "the crop alone, without a style sample"
        assert (call["temperature"], call["max_tokens"]) == (0.0, 1024)


def test_qwen4_loads_without_repository_code_and_gets_its_chat_format(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeVLM(monkeypatch, "qwen4_moe")
    assert [row["text"] for row in run_stage2_ocr(_payload(tmp_path, 2, QWEN_4))["cues"]] == _expected_texts(2)
    assert fake.load_options == [{"trust_remote_code": False}], "that code needs a package the worker does not have"
    assert fake.templates == [{"num_images": 1, "enable_thinking": False, "chat_template": QWEN4_CHAT_TEMPLATE}] * 2
    assert QWEN4_CHAT_TEMPLATE.startswith("<|im_start|>system\nReasoning effort is set to off.<|im_end|>\n<|im_start|>user\n")
    assert QWEN4_CHAT_TEMPLATE.endswith("<|im_end|>\n<|im_start|>assistant\n<think></think>")


@pytest.mark.parametrize(("engine", "model", "calls"), [
    ("remoteLAN", "gemma4:31b", 5), ("ollamaLlamaCpp", "gemma4:12b", 5), ("remoteLAN", "qwen3.8:27b", 1), ("geminiAPI", "gemini-helium", 1),
])
def test_servers_get_single_crops_only_for_models_that_need_them(tmp_path: Path, engine: str, model: str, calls: int) -> None:
    reply = json.dumps({"cues": [{"id": f"#{i + 1:03d}", "text": f"Line {i}", "confidence": 0.9} for i in range(5)]})
    provider = MockSequenceProvider([reply])
    payload = _payload(tmp_path, 5, model, size=(420, 56))
    payload["engine"] = engine
    result = run_stage2_ocr(payload, provider_override=provider)
    assert [row["text"] for row in result["cues"]] == [f"Line {i}" for i in range(5)]
    assert [artifact.is_single_crop for artifact, _, _ in provider.calls] == [calls == 5] * calls


def test_quota_fallback_to_gemma4_also_reads_one_cue_per_call(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeVLM(monkeypatch, "gemma4")

    class ExhaustedCloud:
        name = "geminiAPI"
        uses_local_accelerator = False

        def transcribe_sheet(self, *_: Any) -> str:
            raise DailyQuotaExhaustedError(
                completed_batches=0, total_batches=1, retry_after_seconds=60, checkpoint_path="", detail="daily quota"
            )

    payload = _payload(
        tmp_path, 5, "gemini-helium",
        dailyQuotaAction="fallback_local_or_lan", fallbackEngine="mlxVLM", fallbackModel=GEMMA,
    )
    payload["engine"] = "geminiAPI"
    result = run_stage2_ocr(payload, provider_override=ExhaustedCloud())
    assert [row["text"] for row in result["cues"]] == _expected_texts(5)
    assert len(fake.generations) == 5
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
    assert fake.layouts == [["image", "image", "image", "text"]]

    names = iter(["本日休業", "", "出口"])
    paddle = FakeVLM(monkeypatch, "paddleocr_vl", reply=lambda _prompt: next(names), certainty=0.7)
    signs = json.loads(MLXVLMRawSignProvider().recognize_and_translate(crops, "Read", RawSignProviderConfig("mlxVLM", PADDLE)))["signs"]
    assert [(s["sign_id"], s["source_japanese"], s["skipped_reason"]) for s in signs] == [("s0", "本日休業", None), ("s1", "", "no_text"), ("s2", "出口", None)]
    assert {s["translated_text"] for s in signs} == {""} and signs[0]["confidence"] == pytest.approx(0.7)
    assert paddle.prompts == ["OCR:"] * 3 and [len(call["image"]) for call in paddle.generations] == [1, 1, 1]


def test_family_detection_and_single_crop_rule(tmp_path: Path) -> None:
    assert is_gemma4("gemma4:12b") and is_gemma4("/m/models--mlx-community--gemma-4-12b-it-4bit/snapshots/a")
    assert not is_gemma4("gemma-3-12b") and not is_gemma4(QWEN) and not is_gemma4("gemma-40b")
    linked = tmp_path / "my-model"
    linked.mkdir()
    (linked / "config.json").write_text('{"model_type": "gemma4_unified"}')
    assert is_gemma4(str(linked))
    # Keep in step with `StageCacheManager.rereadsLocalOCR` in the app.
    assert reads_one_cue_per_image("ollamaLlamaCpp", "gemma4:31b")
    assert reads_one_cue_per_image("remoteLAN", "PaddleOCR-VL-1.8-8bit")
    assert reads_one_cue_per_image("mlxVLM", QWEN) and reads_one_cue_per_image("mlxVLM", str(linked))
    assert not reads_one_cue_per_image("remoteLAN", "qwen3.8:27b")
    assert not reads_one_cue_per_image("geminiAPI", "gemma-4-31b-it") and not reads_one_cue_per_image("paddleOCR", "PP-OCRv6")
    assert strip_reasoning("<think>\n\n</think>\n{}") == "{}"
    assert is_qwen4(QWEN_4) and is_qwen4(f"/Models/{QWEN_4.replace('/', '--')}")
    assert not any(map(is_qwen4, (QWEN, "mlx-community/Qwen3.5-4B-MLX-8bit", "Qwen-4B", GEMMA)))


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


def test_pause_mid_sheet_resumes_at_next_unfinished_crop(tmp_path, monkeypatch):
    fake = FakeVLM(monkeypatch, "gemma4")
    payload = _payload(tmp_path, 6, GEMMA, size=(420, 56), batchSize=4)
    samples, fractions = [], []

    def pause(sample):
        samples.append(sample)
        if sample["completed"] == 2:
            raise InterruptedError("cancel after checkpoint")

    with pytest.raises(InterruptedError):
        run_stage2_ocr(payload, on_completion=pause)
    assert len(fake.generations) == 2
    assert samples[0]["seconds"] == 0 and samples[1]["seconds"] > 0
    resumed = []
    result = run_stage2_ocr(payload, on_completion=resumed.append, on_progress=lambda f, *_: fractions.append(f))
    assert resumed[0]["completed"] == 2 and resumed[0]["seconds"] == 0
    assert resumed[1]["seconds"] == 0  # cold model on resume
    assert fractions == sorted(fractions)
    assert [cue["text"] for cue in result["cues"]] == _expected_texts(6)
    assert len(fake.generations) == 6

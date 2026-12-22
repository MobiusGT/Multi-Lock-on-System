"""JP→EN translator conversions and the local text session. No weights are downloaded and `mlx-lm` is mocked."""

from __future__ import annotations

import json
import sys
import types as py_types
from pathlib import Path
from typing import Any

import pytest

from multi_lock_on_system_worker.mlx_lm_session import (
    LOCAL_MAX_TOKENS,
    LOCAL_TRANSLATION_BATCH_LINES,
    is_jp_en_translator,
    load_text_model,
    model_config_overrides,
    translation_temperature,
)
from multi_lock_on_system_worker.mlx_vlm_session import MLXVLMSession, is_gemma4, reads_one_cue_per_image
from multi_lock_on_system_worker.stage25_enrich import build_text_batches, run_stage25_enrich
from multi_lock_on_system_worker.subtitle_translator import run_translate_subtitles

QWEN_4 = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit"
QWEN_5 = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit"
QWEN_6 = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit"
GEMMA_6 = "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit"
GEMMA_5 = "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit"
TRANSLATORS = [QWEN_4, QWEN_5, QWEN_6, GEMMA_6, GEMMA_5]


def _gemma_config(**text: Any) -> dict[str, Any]:
    """The attention fields of the published `mobiusNT` Gemma 4 31B `config.json`."""
    layers = ["full_attention" if (i + 1) % 6 == 0 else "sliding_attention" for i in range(60)]
    return {
        "model_type": "gemma4",
        "text_config": {
            "head_dim": 256,
            "num_attention_heads": 32,
            "num_key_value_heads": 16,
            "num_hidden_layers": 60,
            "layer_types": layers,
            "per_layer_config": {
                f"{i:02d}": {"head_dim": 512, "num_key_value_heads": 4}
                for i, kind in enumerate(layers) if kind == "full_attention"
            },
            **text,
        },
    }


class FakeLM:
    """Records calls the way locked mlx-lm 0.32.2 consumes them."""

    def __init__(self, monkeypatch: pytest.MonkeyPatch, reply: Any) -> None:
        self.loads: list[tuple[str, dict[str, Any]]] = []
        self.templates: list[dict[str, Any]] = []
        self.generations: list[dict[str, Any]] = []
        module = py_types.ModuleType("mlx_lm")
        sampling = py_types.ModuleType("mlx_lm.sample_utils")
        outer = self

        class Tokenizer:
            chat_template = "template"

            def apply_chat_template(self, messages: list[dict[str, str]], **kwargs: Any) -> str:
                outer.templates.append(kwargs)
                return messages[0]["content"]

        def load(name: str, **kwargs: Any) -> tuple[Any, Any]:
            self.loads.append((name, kwargs))
            return object(), Tokenizer()

        def generate(_model: Any, _tokenizer: Any, *, prompt: str, **kwargs: Any) -> str:
            self.generations.append(kwargs)
            return reply(prompt)

        module.load, module.generate = load, generate  # type: ignore[attr-defined]
        sampling.make_sampler = lambda temp: ("sampler", temp)  # type: ignore[attr-defined]
        module.sample_utils = sampling  # type: ignore[attr-defined]
        monkeypatch.setitem(sys.modules, "mlx_lm", module)
        monkeypatch.setitem(sys.modules, "mlx_lm.sample_utils", sampling)


def _local_copy(tmp_path: Path, repo: str) -> str:
    """The app passes the downloaded folder, not the repository ID."""
    folder = tmp_path / repo.replace("/", "--")
    folder.mkdir()
    config = _gemma_config() if "gemma" in repo else {"model_type": "qwen3_5", "text_config": {}}
    (folder / "config.json").write_text(json.dumps(config))
    return str(folder)


@pytest.mark.parametrize("repo", TRANSLATORS)
def test_translators_are_recognized_by_repository_and_folder_name(repo: str) -> None:
    for name in (repo, f"/Models/{repo.replace('/', '--')}", repo.lower()):
        assert is_jp_en_translator(name)
        assert translation_temperature(name, 0.1) == 0.3
        assert is_gemma4(name) == ("gemma" in name.lower())
        assert reads_one_cue_per_image("mlxVLM", name)


@pytest.mark.parametrize("model", ["mlx-community/Qwen3.8-27B-4bit", "mlx-community/gemma-4-31b-it-4bit", "gemini-4-hydrogen", ""])
def test_other_models_keep_the_requested_temperature(model: str) -> None:
    assert translation_temperature(model, 0.1) == 0.1


def test_per_layer_config_becomes_the_fields_mlx_lm_reads() -> None:
    config = _gemma_config()
    text = model_config_overrides(config)["text_config"]
    assert (text["global_head_dim"], text["num_global_key_value_heads"]) == (512, 4)
    assert {k: text[k] for k in config["text_config"]} == config["text_config"], "every other field is unchanged"

    # Older conversions already have the fields. Unequal layers have no single shape to pass on.
    assert model_config_overrides(_gemma_config(per_layer_config=None, num_global_key_value_heads=4)) == {}
    assert model_config_overrides(_gemma_config(num_global_key_value_heads=4)) == {}
    assert model_config_overrides(_gemma_config(per_layer_config={"05": {"num_key_value_heads": 4}})) == {}
    assert model_config_overrides({"model_type": "qwen3_5", "text_config": {"per_layer_config": {}}}) == {}


def test_load_passes_overrides_only_when_the_conversion_needs_them(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeLM(monkeypatch, lambda _prompt: "")
    gemma, qwen = _local_copy(tmp_path, GEMMA_5), _local_copy(tmp_path, QWEN_6)
    load_text_model(gemma)
    load_text_model(qwen)
    load_text_model(str(tmp_path / "missing"))
    assert fake.loads[0][1]["model_config"]["text_config"]["num_global_key_value_heads"] == 4
    assert fake.loads[1:] == [(qwen, {}), (str(tmp_path / "missing"), {})]


@pytest.mark.parametrize("repo", TRANSLATORS)
def test_episode_translation_uses_batches_with_thinking_off(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, repo: str) -> None:
    def reply(prompt: str) -> str:
        ids = dict.fromkeys(part.split('"')[0] for part in prompt.split('"id": "')[1:])
        return "<think>\n\n</think>\n\n" + json.dumps(
            {"cues": [{"id": i, "translated_text": f"EN {i}", "translatedText": f"EN {i}"} for i in ids if i.startswith("cue-")]}
        )

    fake = FakeLM(monkeypatch, reply)
    count = LOCAL_TRANSLATION_BATCH_LINES * 2 + 5
    result = run_translate_subtitles({
        "engine": "localLLM", "model": _local_copy(tmp_path, repo), "temperature": 0.25,
        "cues": [{"id": f"cue-{i}", "index": i + 1, "startMs": i * 1000, "endMs": i * 1000 + 900, "text": "行くぞ"} for i in range(count)],
    })
    assert [cue["translatedText"] for cue in result["cues"]] == [f"EN cue-{i}" for i in range(count)]
    assert len(fake.generations) == 3 and len(fake.loads) == 1, "one model load serves every batch"
    assert all(call == {"max_tokens": LOCAL_MAX_TOKENS, "sampler": ("sampler", 0.3)} for call in fake.generations)
    assert all(t == {"tokenize": False, "add_generation_prompt": True, "enable_thinking": False} for t in fake.templates)


@pytest.mark.parametrize(("repo", "temperature"), [(QWEN_4, 0.3), (QWEN_5, 0.3), (GEMMA_6, 0.3), ("mlx-community/Qwen3.8-27B-4bit", 0.1)])
def test_stage25_sends_the_models_own_temperature(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, repo: str, temperature: float) -> None:
    fake = FakeLM(monkeypatch, lambda prompt: json.dumps({"segments": [{"id": "s1", "english": "Let's go", "english_translation": "Let's go"}]}))
    result = run_stage25_enrich({
        "translatorEngine": "localLLM", "translatorModel": _local_copy(tmp_path, repo), "romanizerEngine": "disabled",
        "outputDir": str(tmp_path / "s25"), "temperature": 0.1,
        "segments": [{"id": "s1", "startMs": 0, "endMs": 900, "text": "行くぞ"}],
    })
    assert result["segments"][0]["englishTranslation"] == "Let's go"
    assert fake.generations[0]["sampler"] == ("sampler", temperature)


def test_only_local_batches_are_capped() -> None:
    lines = [{"id": str(i), "text": "行くぞ"} for i in range(100)]
    assert [len(b) for b in build_text_batches(lines, engine="localLLM", model=QWEN_6, max_lines=40)] == [40, 40, 20]
    assert [len(b) for b in build_text_batches(lines, engine="geminiAPI", model="gemini-4-hydrogen")] == [100]


@pytest.mark.parametrize("repo", TRANSLATORS)
def test_ocr_session_settings(monkeypatch: pytest.MonkeyPatch, repo: str) -> None:
    from test_gemma4_ocr import FakeVLM

    gemma = "gemma" in repo
    fake = FakeVLM(monkeypatch, "gemma4" if gemma else "qwen3_5", reply=lambda _prompt: "ok")
    assert MLXVLMSession().transcribe(repo, system="s", prompt="p", images=["image"], temperature=0.0) == "ok"
    assert fake.budgets == [1120 if gemma else None]
    assert fake.templates == [{"num_images": 1, "enable_thinking": False}]
    assert fake.generations[0]["temperature"] == 0.0

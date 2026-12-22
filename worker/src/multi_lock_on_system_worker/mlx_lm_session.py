"""Local `mlx-lm` text generation shared by translation, QA and AI Conflict Judge.

Written against the locked `mlx-lm` 0.32.x API:
- `load()` does not know `per_layer_config`, which newer Gemma 4 conversions write in place of
  `num_global_key_value_heads` and `global_head_dim`. Without them it rejects the weights.
- The tokenizer wrapper turns thinking on for every model that supports it unless `enable_thinking` is passed.
- `generate()` has no temperature argument. It decodes greedily unless it gets a sampler.
"""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any

from multi_lock_on_system_worker.mlx_vlm_session import strip_reasoning

# Temperature the JP→EN translator conversions recommend on their model cards.
JP_EN_TRANSLATOR_TEMPERATURE = 0.3

# One local call writes at most this many tokens, so translation batches stay small enough to finish in it.
LOCAL_MAX_TOKENS = 8192
LOCAL_TRANSLATION_BATCH_LINES = 40

_JP_EN_TRANSLATOR = re.compile(r"(?:jp|ja|japanese)[-_ ](?:to[-_ ])?(?:en|english)[-_ ]translator", re.IGNORECASE)


def is_jp_en_translator(model: str) -> bool:
    return bool(_JP_EN_TRANSLATOR.search(model or ""))


def translation_temperature(model: str, requested: float) -> float:
    """Uses the model card's temperature for the JP→EN fine-tunes and the caller's value for every other model."""
    return JP_EN_TRANSLATOR_TEMPERATURE if is_jp_en_translator(model) else float(requested)


def translation_batch_lines(engine: str) -> int | None:
    """Longest batch for models that run in this process, or `None` when the provider has no such limit."""
    return LOCAL_TRANSLATION_BATCH_LINES if engine == "localLLM" else None


def model_config_overrides(config: dict[str, Any]) -> dict[str, Any]:
    """Restores the two Gemma 4 fields that `mlx-lm` reads from a conversion that only has `per_layer_config`."""
    text = config.get("text_config")
    if not str(config.get("model_type") or "").startswith("gemma4") or not isinstance(text, dict):
        return {}
    per_layer = text.get("per_layer_config")
    if not isinstance(per_layer, dict) or text.get("num_global_key_value_heads") is not None:
        return {}
    try:
        overrides = {int(index): dict(values) for index, values in per_layer.items()}
        full = [i for i, kind in enumerate(text.get("layer_types") or []) if kind == "full_attention"]
        shapes = {
            (
                overrides.get(i, {}).get("head_dim", text.get("head_dim")),
                overrides.get(i, {}).get("num_key_value_heads", text.get("num_key_value_heads")),
            )
            for i in full
        }
    except (TypeError, ValueError):
        return {}
    # `mlx-lm` takes one shape for all full-attention layers. It reports its own error for anything else.
    if len(shapes) != 1 or set(overrides) - set(full):
        return {}
    head_dim, kv_heads = shapes.pop()
    return {"text_config": {**text, "global_head_dim": head_dim, "num_global_key_value_heads": kv_heads}}


def _read_config(name: str) -> dict[str, Any]:
    path = Path(name) / "config.json"
    try:
        if not path.is_file():
            if Path(name).is_absolute():
                return {}
            from huggingface_hub import hf_hub_download

            path = Path(hf_hub_download(name, "config.json"))
        config = json.loads(path.read_text(encoding="utf-8"))
    except Exception:  # `load()` reports a missing or unreadable model better than this lookup can.
        return {}
    return config if isinstance(config, dict) else {}


def load_text_model(name: str) -> tuple[Any, Any]:
    """Loads a local text model. The vision weights of an image-text conversion are skipped by `mlx-lm`."""
    from mlx_lm import load

    overrides = model_config_overrides(_read_config(name))
    return load(name, model_config=overrides) if overrides else load(name)


def generate_text(model: Any, tokenizer: Any, prompt: str, *, temperature: float, max_tokens: int = LOCAL_MAX_TOKENS) -> str:
    """Runs one request with thinking off, so the token budget goes to the answer."""
    from mlx_lm import generate
    from mlx_lm.sample_utils import make_sampler

    if getattr(tokenizer, "chat_template", None):
        prompt = tokenizer.apply_chat_template(
            [{"role": "user", "content": prompt}], tokenize=False, add_generation_prompt=True, enable_thinking=False
        )
    text = generate(model, tokenizer, prompt=prompt, max_tokens=max_tokens, sampler=make_sampler(temp=float(temperature)))
    return strip_reasoning(str(text))

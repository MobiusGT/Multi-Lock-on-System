"""Local `mlx-lm` text generation shared by translation, QA and AI Conflict Judge.

Stage 2.5 requests direct structured answers. Other tasks retain their model-specific sampling.

Written against the locked `mlx-lm` 0.32.x API:
- `load()` does not know `per_layer_config`, which newer Gemma 4 conversions write in place of
  `num_global_key_value_heads` and `global_head_dim`. Without them it rejects the weights.
- The tokenizer wrapper turns thinking on by default, but a conversion's own template may turn it off.
  Pass enable_thinking when the template accepts it.
- Generation takes a sampler and logits processors. It has no `temperature` or `top_p` argument.
- Penalties cover the last 20 tokens unless told otherwise, and those tokens may still belong to the prompt.
"""

from __future__ import annotations

import inspect
import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable

from .diagnostics import log
from .safety import scrub
from multi_lock_on_system_worker.memory import mlx_memory_policy, prefill_options, reclaim_mlx_memory
from multi_lock_on_system_worker.mlx_vlm_session import is_gemma4, linked_model_type, strip_reasoning
from multi_lock_on_system_worker.protocol import repeat_progress
from multi_lock_on_system_worker.safety import bounded_json, strip_json_fences

# Temperature the JP→EN translator conversions show in their usage example. Only servers still get it.
JP_EN_TRANSLATOR_TEMPERATURE = 0.3

# The Qwen 3.5 card recommends 32,768 output tokens for most requests, and the 3.8 card a separate limit for the
# thought and the answer. Each gets half.
LOCAL_THINKING_TOKENS = 16_384
LOCAL_MAX_TOKENS = 16_384
# A local model reasons about every line, so a batch has to stay small enough for the thought to cover all of it.
LOCAL_TRANSLATION_BATCH_LINES = 40

# The parts of an image-text model that only look at images.
VISION_MODULES = (
    "vision_tower", "vision_model", "visual", "vision_embedder", "multi_modal_projector", "mm_projector", "embed_vision"
)


@dataclass(frozen=True)
class Sampling:
    """A model card's decoding settings. Every card leaves the repetition penalty at 1.0, which is off."""

    temperature: float
    top_p: float = 1.0
    top_k: int = 0
    min_p: float = 0.0
    presence_penalty: float = 0.0


# Each card's settings for thinking mode on general tasks.
GEMMA4_THINKING = Sampling(temperature=1.0, top_p=0.95, top_k=64)
QWEN38_THINKING = Sampling(temperature=1.0, top_p=0.95, top_k=20)
QWEN35_THINKING = Sampling(temperature=1.0, top_p=0.95, top_k=20, presence_penalty=1.5)

_QWEN35_NAME = re.compile(r"qwen[-_ ]?3[._]5(?![0-9])", re.IGNORECASE)
_QWEN_NAME = re.compile(r"qwen[-_ ]?3[._][6-9](?![0-9])", re.IGNORECASE)
_OPEN_THOUGHT = re.compile(r"<\|channel>thought|<think>")
_JP_EN_TRANSLATOR = re.compile(r"(?:jp|ja|japanese)[-_ ](?:to[-_ ])?(?:en|english)[-_ ]translator", re.IGNORECASE)


def is_jp_en_translator(model: str) -> bool:
    return bool(_JP_EN_TRANSLATOR.search(model or ""))


def translation_temperature(model: str, requested: float) -> float:
    """The temperature a server gets: the JP→EN conversions' own value, or the caller's for every other model."""
    return JP_EN_TRANSLATOR_TEMPERATURE if is_jp_en_translator(model) else float(requested)


def thinking_sampling(model: str) -> Sampling | None:
    """The model card's settings for thinking mode, or `None` for a model without a known card."""
    if is_gemma4(model):
        return GEMMA4_THINKING
    if _QWEN35_NAME.search(model):
        return QWEN35_THINKING
    # Qwen 3.8 kept the `qwen3_5` architecture, so a linked folder without a telling name gets the newer card.
    if _QWEN_NAME.search(model) or linked_model_type(model).startswith("qwen3_5"):
        return QWEN38_THINKING
    return None


def translation_batch_lines(engine: str) -> int | None:
    """Longest batch for models that run in this process, or `None` when the provider has no such limit."""
    if engine != "localLLM":
        return None
    return min(LOCAL_TRANSLATION_BATCH_LINES, mlx_memory_policy().batch_lines or LOCAL_TRANSLATION_BATCH_LINES)


def translation_answer_tokens() -> int:
    """Room for the answer to one batch of lines. A shorter batch needs less of it."""
    return mlx_memory_policy().answer_tokens or LOCAL_MAX_TOKENS


def model_label(model: str) -> str:
    """The model's name for messages. The app passes an installed model as its folder, `owner--name`."""
    path = Path(model)
    return path.name.replace("--", "/", 1) if path.is_absolute() else model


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
    """Loads a local model for text only.

    `mlx-lm` already skips the vision weights of Gemma 4 and Qwen 3.5 to 3.8, so they never take memory. A model class that
    keeps its vision part loses it here. OCR loads its models through `MLXVLMSession`, which never calls this.
    """
    from mlx_lm import load

    overrides = model_config_overrides(_read_config(name))
    model, tokenizer = load(name, model_config=overrides) if overrides else load(name)
    if drop_vision_modules(model):
        reclaim_mlx_memory()
    return model, tokenizer


def drop_vision_modules(model: Any) -> list[str]:
    """Removes the vision part of a loaded model and returns the names of what it removed."""
    dropped = []
    for owner in (model, getattr(model, "model", None)):
        for name in VISION_MODULES:
            if getattr(owner, name, None) is not None:
                setattr(owner, name, None)
                dropped.append(name)
    return dropped


def _generated_only(processor: Callable[[Any, Any], Any]) -> Callable[[Any, Any], Any]:
    """Hides the prompt from a logits processor. `mlx-lm` passes the prompt and the reply as one array."""
    prompt_size: int | None = None

    def wrapped(tokens: Any, logits: Any) -> Any:
        nonlocal prompt_size
        if prompt_size is None:
            prompt_size = tokens.size
        return processor(tokens[prompt_size:], logits)

    return wrapped


def _end_long_thought(tokenizer: Any, opened: str, budget: int) -> Callable[[Any, Any], Any]:
    """Closes a thought that has used its whole budget, so it cannot take the tokens meant for the answer."""
    closing: list[int] = []

    def processor(generated: Any, logits: Any) -> Any:
        # Reading the tokens waits for the GPU, so it happens at this one step only.
        if generated.size == budget and _OPEN_THOUGHT.search(
            strip_reasoning(opened + tokenizer.decode(generated.tolist()))
        ):
            closing.extend([*tokenizer.encode("\n", add_special_tokens=False), *tokenizer.think_end_tokens])
        if closing:
            logits[:] = -math.inf
            logits[:, closing.pop(0)] = 0.0
        return logits

    return processor


def _thinking_tokens() -> int:
    return min(LOCAL_THINKING_TOKENS, mlx_memory_policy().thinking_tokens or LOCAL_THINKING_TOKENS)


def _logits_processors(tokenizer: Any, sampling: Sampling, opened: str, max_tokens: int) -> list[Callable[[Any, Any], Any]]:
    from mlx_lm.sample_utils import make_logits_processors

    # The cards mean the whole reply so far, as servers do. `mlx-lm` would only look at the last 20 tokens.
    processors = make_logits_processors(
        presence_penalty=sampling.presence_penalty or None, presence_context_size=max_tokens
    )
    if getattr(tokenizer, "think_end_tokens", None):
        processors.append(_end_long_thought(tokenizer, opened, _thinking_tokens()))
    return [_generated_only(processor) for processor in processors]


def _answer(text: str) -> str:
    """The reply without its thoughts, or an empty string when the model never got to its answer."""
    answer = strip_reasoning(text)
    thought = _OPEN_THOUGHT.search(answer)
    if thought is None:
        return answer
    # Some fine-tunes answer right away inside the thought that the prompt opened for them.
    answer = answer[thought.end():].strip()
    return answer if answer.startswith(("{", "[", "```")) else ""


def is_json(answer: str) -> bool:
    try:
        return isinstance(bounded_json(strip_json_fences(answer)), (dict, list))
    except ValueError:
        return False


_THOUGHT_BLOCK = re.compile(
    r"<(?:thought|think)>.*?</(?:thought|think)>|<\|channel>thought.*?<channel\|>", re.I | re.S
)
_FENCE_LINE = re.compile(r"^[ \t]*```[\w-]*[ \t]*$", re.M)


def reply_text(raw: str) -> str:
    """The reply without closed thoughts and Markdown fence lines. A missing closing thought tag must not consume the
    answer behind it, so an open thought stays, and the parser steps over it."""
    return _FENCE_LINE.sub("", _THOUGHT_BLOCK.sub("", raw)).strip()


def _chat_prompt(tokenizer: Any, prompt: str, thinking: bool) -> str:
    # A single user turn works with templates that prohibit a system role. Let
    # the tokenizer own the assistant prefix and EOS ids (never use pad as EOS).
    template = getattr(tokenizer, "apply_chat_template", None)
    if not callable(template) or getattr(tokenizer, "chat_template", True) is None:
        return prompt
    messages = [{"role": "user", "content": prompt}]
    kwargs = dict(tokenize=False, add_generation_prompt=True, enable_thinking=thinking)
    try:
        parameters = inspect.signature(template).parameters
    except (TypeError, ValueError):
        parameters = None
    if parameters is not None and not any(p.kind == inspect.Parameter.VAR_KEYWORD for p in parameters.values()):
        kwargs = {k: v for k, v in kwargs.items() if k in parameters}
    try:
        return template(messages, **kwargs)
    except TypeError as exc:
        if "enable_thinking" not in kwargs or "enable_thinking" not in str(exc):
            raise
        del kwargs["enable_thinking"]
        return template(messages, **kwargs)


def _json_fault(text: str) -> tuple[str, int]:
    """Why the first JSON value of a reply cannot be read, and the character where it breaks."""
    start = min((i for i in (text.find("{"), text.find("[")) if i >= 0), default=-1)
    if start < 0:
        return "No JSON in the reply", 0
    try:
        json.JSONDecoder().raw_decode(text, start)
    except json.JSONDecodeError as exc:
        return exc.msg, exc.pos
    except (ValueError, RecursionError) as exc:
        return type(exc).__name__, start
    return "No requested line in the reply", start


def text_around(text: str, position: int, reach: int = 80) -> str:
    """Scrubs the whole text before it cuts, so a cut never hides half of a secret from the scrubber."""
    clean = scrub(text)
    if clean != text:
        position = len(scrub(text[:position]))
    position = min(position, len(clean))
    return clean[max(0, position - reach):position + reach]


def log_invalid_answer(
    raw: str, cleaned: str, finish_reason: str | None, *, error: str | None = None, position: int = 0, **fields: Any
) -> None:
    """`position` counts characters in `cleaned`, or in `raw` when nothing is left of it."""
    source = cleaned or raw
    if error is None:
        error, position = _json_fault(source)
    log("stage25_invalid_response", raw_len=len(raw), cleaned_len=len(cleaned), finish_reason=finish_reason or "empty",
        error=error, position=position, around=text_around(source, position), preview=scrub(raw)[:300], **fields)


def generate_text(
    model: Any,
    tokenizer: Any,
    prompt: str,
    *,
    name: str,
    temperature: float,
    max_tokens: int = LOCAL_MAX_TOKENS,
    accept: Callable[[str], bool] = is_json,
    error_cls: type[Exception] = RuntimeError,
    direct_json: bool = False,
) -> str:
    """Runs one request and returns the answer without its thoughts.

    A model with a known card thinks first and samples as its card says. Any other model answers right away at the
    caller's `temperature`. `max_tokens` is the room for the answer alone. An answer that `accept` turns down gets one
    more try, and one that was cut off raises `error_cls` instead of passing for a short answer.

    With `direct_json` the model never thinks, and `accept` also gets a reply that was cut off, because its whole records
    count. It returns the reply as it came, without thoughts and fences.
    """
    from mlx_lm import stream_generate
    from mlx_lm.sample_utils import make_sampler

    card = None if direct_json else thinking_sampling(name)
    sampling = card or Sampling(temperature=float(temperature))
    sampler = make_sampler(temp=sampling.temperature, top_p=sampling.top_p, min_p=sampling.min_p, top_k=sampling.top_k)
    budget = max_tokens + (_thinking_tokens() if card is not None else 0)
    answer, finished = "", False
    for attempt in range(2 if direct_json or sampling.temperature > 0 else 1):
        reminder = ""
        if attempt and direct_json:
            reminder = "\nReply with JSON only. Start with { and include all requested IDs. No reasoning or Markdown."
            budget += max(512, max_tokens // 2)
        formatted = _chat_prompt(tokenizer, prompt + reminder, card is not None)
        opened = "<think>" if formatted.rstrip().endswith("<think>") else ""
        text, reason = opened, None
        processors = _logits_processors(tokenizer, sampling, opened, budget) if card is not None else None
        try:
            for step in stream_generate(
                model, tokenizer, formatted, max_tokens=budget, sampler=sampler, logits_processors=processors,
                **prefill_options("mlx_lm"),
            ):
                text += step.text
                reason = step.finish_reason
                if step.generation_tokens % 50 == 0:
                    repeat_progress(f"{step.generation_tokens:,} tokens written.")
        finally:
            reclaim_mlx_memory()
        finished = reason == "stop"
        answer = reply_text(text) if direct_json else _answer(text)
        if accept(answer):
            return answer
        if direct_json:
            log_invalid_answer(text, answer, reason)
    if direct_json:
        raise error_cls("Stage 2.5 LLM response was not valid JSON after two attempts. "
                        "Try another model. See worker.log for the finish reason.")
    if not finished or not answer:
        raise error_cls("The local model stopped before it finished its answer. Run this step again or choose another model.")
    return answer

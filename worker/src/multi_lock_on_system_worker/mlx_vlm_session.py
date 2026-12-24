"""Local `mlx-vlm` OCR session shared by Stage 2 and Raw Sign OCR.

Images go before the text, as the Gemma 4 card asks, and thinking stays off. Every model reads greedily first: the
MLX cards of Gemma 4, Qwen 3.5, Qwen 3.8 and PaddleOCR-VL all show `--temperature 0.0` with an image.

Written against the locked `mlx-vlm` 0.8.x API:
- `generate()` reads `temperature`. A `temp` keyword is ignored, and the checkpoint default (1.0 for Gemma 4) wins.
- `generate()` drops `max_soft_tokens`, so the Gemma 4 vision budget has to be set on the image processor.
- With an image, Gemma 4 always takes the whole prompt in one pass, whatever `prefill_step_size` says. Its image tokens look
  at each other in both directions, so a prompt cut inside the image would read differently.
- A processor without a chat template gets the bare text, and `enable_thinking` then does nothing.
"""

from __future__ import annotations

import json
import math
import re
from pathlib import Path
from typing import Any, Callable, Sequence

from multi_lock_on_system_worker.memory import prefill_options

# Gemma 4 defaults to 280 soft tokens per image (about 645k px). 1120 is the highest budget it supports.
GEMMA4_OCR_SOFT_TOKENS = 1120

GEMMA4_VERBATIM_INSTRUCTION = (
    "VERBATIM OCR: When you transcribe, copy the printed characters exactly, one glyph at a time. Keep every letter, "
    "digit, space, punctuation mark and line break as shown. Never correct, complete or guess a character."
)

# PaddleOCR-VL knows one fixed prompt per task and answers in plain text. It repeats any other instruction.
PADDLEOCR_VL_PROMPT = "OCR:"
PADDLEOCR_VL_MAX_TOKENS = 1024

# Each card's sampling with thinking off, for a second read after greedy decoding got stuck in a loop.
GEMMA4_REREAD = {"temperature": 1.0, "top_p": 0.95, "top_k": 64}
QWEN_REREAD = {"temperature": 0.7, "top_p": 0.8, "top_k": 20, "presence_penalty": 1.5, "presence_context_size": 1024}

# The part of Qwen 4's official chat template that an OCR request uses. The MLX conversions leave the file out.
QWEN4_CHAT_TEMPLATE = (
    "<|im_start|>system\nReasoning effort is set to off.<|im_end|>\n<|im_start|>user\n"
    "{% for part in messages[0]['content'] %}{% if part['type'] == 'image' %}<|vision_start|><|image_pad|><|vision_end|>"
    "{% else %}{{ part['text'] }}{% endif %}{% endfor %}<|im_end|>\n<|im_start|>assistant\n<think></think>"
)

_GEMMA4_NAME = re.compile(r"gemma[-_ ]?4(?![0-9])", re.IGNORECASE)
_PADDLE_VL_NAME = re.compile(r"paddleocr[-_]?vl", re.IGNORECASE)
# `Qwen-4B` names a size, not the Qwen 4 family.
_QWEN4_NAME = re.compile(r"qwen[-_ ]?4(?![0-9]*b)", re.IGNORECASE)
_REASONING = re.compile(r"<\|channel>thought.*?<channel\|>|<think>.*?</think>", re.DOTALL)


def linked_model_type(model: str) -> str:
    """Reads `model_type` from a linked model folder, whose name may not identify the family."""
    try:
        path = Path(model) / "config.json"
        if not Path(model).is_absolute() or path.stat().st_size > 1024 * 1024:
            return ""
        config = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return ""
    return str(config.get("model_type") or "") if isinstance(config, dict) else ""


def is_gemma4(model: str) -> bool:
    return bool(_GEMMA4_NAME.search(model)) or linked_model_type(model).startswith("gemma4")


def is_paddleocr_vl(model: str) -> bool:
    return bool(_PADDLE_VL_NAME.search(model)) or linked_model_type(model) == "paddleocr_vl"


def is_qwen4(model: str) -> bool:
    return bool(_QWEN4_NAME.search(model)) or linked_model_type(model).startswith("qwen4")


def reads_one_cue_per_image(engine: str, model: str) -> bool:
    """True when every cue gets an image of its own instead of a place on a contact sheet.

    Local models scale each image to a small pixel budget, so cues that share an image lose letter detail. This is
    slower and more accurate. `StageCacheManager.rereadsLocalOCR` mirrors this rule in Swift.
    """
    if engine in {"geminiAPI", "paddleOCR"}:
        return False
    return engine == "mlxVLM" or is_gemma4(model) or is_paddleocr_vl(model)


def strip_reasoning(text: str) -> str:
    """Removes closed thought blocks. Some models emit an empty one even when thinking is off."""
    return _REASONING.sub("", text).strip()


class MLXVLMNotInstalledError(RuntimeError):
    """Raised when the optional `mlx-vlm` package is missing from the worker environment."""


class MLXVLMSession:
    """Keeps one local model loaded between sheets. Call `close()` before releasing accelerator memory."""

    def __init__(self) -> None:
        self._name: str | None = None
        self._model: Any = None
        self._processor: Any = None

    def _open(self, name: str) -> tuple[Any, Callable[..., str]]:
        """Loads `name` unless it is loaded already. Returns `mlx_vlm` and its prompt formatter."""
        try:
            import mlx_vlm
            from mlx_vlm.prompt_utils import apply_chat_template
        except ImportError as exc:
            raise MLXVLMNotInstalledError(
                "mlx-vlm is not installed. Enable 'Local Vision LLM (mlx-vlm)' in Settings > Dependencies."
            ) from exc
        if self._name != name:
            self.close()
            # `mlx-vlm` runs the tokenizer code of a repository by default. Qwen 4's needs a package that the worker does
            # not have. With that code off, the built-in processor loads and writes the same tokens.
            options = {"trust_remote_code": False} if is_qwen4(name) else {}
            self._model, self._processor = mlx_vlm.load(name, **options)
            self._name = name
            image_processor = getattr(self._processor, "image_processor", None)
            if self._is_gemma4() and hasattr(image_processor, "max_soft_tokens"):
                image_processor.max_soft_tokens = GEMMA4_OCR_SOFT_TOKENS
        return mlx_vlm, apply_chat_template

    def _model_type(self) -> str:
        config = getattr(self._model, "config", None)
        kind = config.get("model_type") if isinstance(config, dict) else getattr(config, "model_type", None)
        return str(kind or "")

    def _is_gemma4(self) -> bool:
        return self._model_type().startswith("gemma4") or is_gemma4(self._name or "")

    def transcribe(
        self, name: str, *, system: str, prompt: str, images: Sequence[Any], temperature: float, max_tokens: int = 4096
    ) -> str:
        """Reads the images in one request with thinking off."""
        mlx_vlm, apply_chat_template = self._open(name)
        parts = [system, GEMMA4_VERBATIM_INSTRUCTION, prompt] if self._is_gemma4() else [system, prompt]
        content = [*({"type": "image"} for _ in images), {"type": "text", "text": "\n\n".join(parts)}]
        template: dict[str, Any] = {}
        if is_qwen4(name) and not getattr(self._processor, "chat_template", None):
            template["chat_template"] = QWEN4_CHAT_TEMPLATE
        formatted = apply_chat_template(
            self._processor,
            self._model.config,
            [{"role": "user", "content": content}],
            num_images=len(images),
            enable_thinking=False,
            **template,
        )

        def read(**sampling: Any) -> Any:
            return mlx_vlm.generate(
                self._model, self._processor, formatted, image=list(images), max_tokens=max_tokens,
                **prefill_options("mlx_vlm"), **sampling,
            )

        output = read(temperature=float(temperature))
        if getattr(output, "finish_reason", None) == "length":
            # A greedy reader that starts to repeat itself cannot stop, and asking again would repeat the loop.
            output = read(**(GEMMA4_REREAD if self._is_gemma4() else QWEN_REREAD))
        return strip_reasoning(output if isinstance(output, str) else str(getattr(output, "text", output)))

    def read_text(self, name: str, image: Any) -> tuple[str, float]:
        """Reads one image with PaddleOCR-VL. Returns the text and the model's average certainty per token."""
        mlx_vlm, apply_chat_template = self._open(name)
        formatted = apply_chat_template(self._processor, self._model.config, PADDLEOCR_VL_PROMPT, num_images=1)
        text = ""
        scores: list[float] = []
        for step in mlx_vlm.stream_generate(
            self._model, self._processor, formatted, image=[image], temperature=0.0, max_tokens=PADDLEOCR_VL_MAX_TOKENS,
            **prefill_options("mlx_vlm"),
        ):
            text += step.text
            if step.logprobs is not None:
                scores.append(float(step.logprobs[step.token]))
        return text.strip(), math.exp(sum(scores) / len(scores)) if scores else 0.0

    def close(self) -> None:
        self._name = None
        self._model = None
        self._processor = None

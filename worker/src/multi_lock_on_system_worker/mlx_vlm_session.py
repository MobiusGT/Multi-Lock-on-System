"""Local `mlx-vlm` OCR session shared by Stage 2 and Raw Sign OCR.

Written against the locked `mlx-vlm` 0.8.x API:
- `generate()` reads `temperature`. A `temp` keyword is ignored, and the checkpoint default (1.0 for Gemma 4) wins.
- `generate()` drops `max_soft_tokens`, so the Gemma 4 vision budget has to be set on the image processor.
"""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any, Sequence

# Gemma 4 defaults to 280 soft tokens per image (about 645k px). 1120 is the highest budget it supports.
GEMMA4_OCR_SOFT_TOKENS = 1120

GEMMA4_VERBATIM_INSTRUCTION = (
    "VERBATIM OCR: When you transcribe, copy the printed characters exactly, one glyph at a time. Keep every letter, "
    "digit, space, punctuation mark and line break as shown. Never correct, complete or guess a character."
)

_GEMMA4_NAME = re.compile(r"gemma[-_ ]?4(?![0-9])", re.IGNORECASE)
_PADDLE_VL_NAME = re.compile(r"paddleocr[-_]?vl", re.IGNORECASE)
_REASONING = re.compile(r"<\|channel>thought.*?<channel\|>|<think>.*?</think>", re.DOTALL)


def _linked_model_type(model: str) -> str:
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
    return bool(_GEMMA4_NAME.search(model)) or _linked_model_type(model).startswith("gemma4")


def reads_one_cue_per_image(engine: str, model: str) -> bool:
    """True when every cue gets an image of its own instead of a place on a contact sheet.

    Local models scale each image to a small pixel budget, so cues that share an image lose letter detail. This is
    slower and more accurate. `StageCacheManager.rereadsLocalOCR` mirrors this rule in Swift.
    """
    if engine in {"geminiAPI", "paddleOCR"}:
        return False
    return (
        engine == "mlxVLM"
        or is_gemma4(model)
        or bool(_PADDLE_VL_NAME.search(model))
        or _linked_model_type(model) == "paddleocr_vl"
    )


def strip_reasoning(text: str) -> str:
    """Removes the empty thought block some models emit even when thinking is off."""
    return _REASONING.sub("", text).strip()


class MLXVLMNotInstalledError(RuntimeError):
    """Raised when the optional `mlx-vlm` package is missing from the worker environment."""


class MLXVLMSession:
    """Keeps one local model loaded between sheets. Call `close()` before releasing accelerator memory."""

    def __init__(self) -> None:
        self._name: str | None = None
        self._model: Any = None
        self._processor: Any = None

    def _load(self, name: str) -> None:
        if self._name == name:
            return
        self.close()
        import mlx_vlm

        self._model, self._processor = mlx_vlm.load(name)
        self._name = name
        if self._is_gemma4():
            image_processor = getattr(self._processor, "image_processor", None)
            if hasattr(image_processor, "max_soft_tokens"):
                image_processor.max_soft_tokens = GEMMA4_OCR_SOFT_TOKENS

    def _is_gemma4(self) -> bool:
        config = getattr(self._model, "config", None)
        kind = config.get("model_type") if isinstance(config, dict) else getattr(config, "model_type", None)
        return str(kind or "").startswith("gemma4") or is_gemma4(self._name or "")

    def transcribe(self, name: str, *, system: str, prompt: str, images: Sequence[Any], temperature: float) -> str:
        """Runs one deterministic OCR request with thinking disabled."""
        try:
            import mlx_vlm
            from mlx_vlm.prompt_utils import apply_chat_template
        except ImportError as exc:
            raise MLXVLMNotInstalledError(
                "mlx-vlm is not installed. Enable 'Local Vision LLM (mlx-vlm)' in Settings > Dependencies."
            ) from exc

        self._load(name)
        parts = [system, GEMMA4_VERBATIM_INSTRUCTION, prompt] if self._is_gemma4() else [system, prompt]
        formatted = apply_chat_template(
            self._processor,
            self._model.config,
            "\n\n".join(parts),
            num_images=len(images),
            enable_thinking=False,
        )
        output = mlx_vlm.generate(
            self._model,
            self._processor,
            formatted,
            image=list(images),
            temperature=float(temperature),
            max_tokens=4096,
        )
        return strip_reasoning(output if isinstance(output, str) else str(getattr(output, "text", output)))

    def close(self) -> None:
        self._name = None
        self._model = None
        self._processor = None

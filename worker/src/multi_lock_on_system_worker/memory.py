"""Explicit Apple Silicon unified memory handoff between heavy local MLX/PyTorch stages, and how careful one request is.

The app sends a memory policy with a request that loads a local model in Experimental Mode, or one close to the safe budget.
It only changes how the work is cut up. KV cache quantization (`kv_bits`) and eviction (`max_kv_size`) stay off, because both make
Gemma 4 and Qwen 3.8 worse.
"""

from __future__ import annotations

import gc
import importlib
import inspect
import sys
from dataclasses import dataclass, field
from typing import Any

import numpy as np


@dataclass(frozen=True)
class MLXMemoryPolicy:
    """`None` keeps the normal value of the caller or of the library."""

    # Freed buffers that MLX keeps for the next allocation instead of giving them back to macOS.
    cache_limit: int = 2 * 1024**3
    # Prompt tokens per pass. Fewer need less memory at once, and the result is the same up to rounding.
    prefill_step_size: int | None = None
    batch_lines: int | None = None
    thinking_tokens: int | None = None
    answer_tokens: int | None = None


NORMAL_MEMORY = MLXMemoryPolicy()
TIGHT_MEMORY = MLXMemoryPolicy(cache_limit=512 * 1024**2, prefill_step_size=512)
# 15 lines with half the tokens still leave more thought and more answer for each line than 40 lines with all of them.
EXPERIMENTAL_MEMORY = MLXMemoryPolicy(
    cache_limit=256 * 1024**2, prefill_step_size=256, batch_lines=15, thinking_tokens=8_192, answer_tokens=8_192
)

_policy = NORMAL_MEMORY


def mlx_memory_policy() -> MLXMemoryPolicy:
    return _policy


def configure_mlx_memory_policy(*, experimental_ram: bool = False, tight_budget: bool = False) -> MLXMemoryPolicy:
    """Sets the policy of the request that starts now, before anything loads."""
    global _policy
    _policy = EXPERIMENTAL_MEMORY if experimental_ram else TIGHT_MEMORY if tight_budget else NORMAL_MEMORY
    if _policy is not NORMAL_MEMORY:
        try:
            importlib.import_module("mlx.core")
        except Exception:  # Without MLX there is no cache to limit, and the loader reports the missing package.
            pass
    _call_mlx("set_cache_limit", _policy.cache_limit)
    return _policy


def reclaim_mlx_memory() -> None:
    """Gives the memory of a finished batch back to macOS. The model stays loaded."""
    gc.collect()
    _call_mlx("clear_cache")


def mlx_to_numpy_float32(array: Any) -> np.ndarray:
    """Evaluates an MLX array as `float32` on-device and returns a `float32` NumPy array.

    NumPy has no PEP 3118 buffer format for `bfloat16`, so `np.asarray(mlx_bf16, dtype=np.float32)`
    fails before casting. Casting non-`float32` MLX arrays with `.astype(mx.float32)` and evaluating
    on-device first avoids that crash while detaching the returned NumPy buffer from MLX memory.
    """
    mx = sys.modules.get("mlx.core")
    mx_array_type = getattr(mx, "array", None) if mx is not None else None
    if isinstance(mx_array_type, type) and isinstance(array, mx_array_type):
        mx_f32 = getattr(mx, "float32", None)
        if mx_f32 is not None and getattr(array, "dtype", None) != mx_f32:
            array = array.astype(mx_f32)
        eval_fn = getattr(mx, "eval", None)
        if callable(eval_fn):
            eval_fn(array)
        return np.array(array, dtype=np.float32, copy=True)
    return np.asarray(array, dtype=np.float32)


def prefill_options(package: str) -> dict[str, int]:
    """The policy's `prefill_step_size` for `mlx_lm` or `mlx_vlm`, or nothing for a version that does not take it."""
    step = _policy.prefill_step_size
    if step is None:
        return {}
    try:
        accepted = inspect.signature(importlib.import_module(f"{package}.generate").generate_step).parameters
    except (ImportError, AttributeError, TypeError, ValueError):
        return {}
    return {"prefill_step_size": step} if "prefill_step_size" in accepted else {}


def _call_mlx(method: str, *args: Any) -> str | None:
    """Calls a memory function of MLX if it is loaded. Older versions have it in `mx.metal`. Returns the name it used."""
    mx = sys.modules.get("mlx.core")
    for backend in ("mx", "mx.metal"):
        try:
            getattr(mx if backend == "mx" else mx.metal, method)(*args)
            return f"{backend}.{method}()"
        except Exception:
            continue
    return None


@dataclass(frozen=True)
class MemoryReleaseReport:
    stage_label: str
    gc_collected: int
    mlx_cache_cleared: bool
    torch_mps_cleared: bool
    actions: tuple[str, ...] = field(default_factory=tuple)

    @property
    def released_any(self) -> bool:
        return self.mlx_cache_cleared or self.torch_mps_cleared or self.gc_collected > 0 or "ModelHolder.model" in self.actions


def release_accelerator_memory(stage_label: str = "") -> MemoryReleaseReport:
    """Explicitly releases Python, MLX Metal, and PyTorch MPS caches before handing off to the next stage.

    Combined with per-stage subprocess recycling from Swift's WorkerProcessClient, this prevents
    Stage 1.5 Whisper and Stage 2 MLX Vision weights from stacking simultaneously in unified memory.
    """
    actions: list[str] = []
    try:
        holder = getattr(sys.modules.get("mlx_whisper.transcribe"), "ModelHolder", None)
    except Exception:
        holder = None
    for field_name in ("model", "model_path"):
        try:
            if holder is not None:
                populated = getattr(holder, field_name, None) is not None
                setattr(holder, field_name, None)
                if populated:
                    actions.append(f"ModelHolder.{field_name}")
        except Exception:
            pass

    def collect() -> int:
        try:
            count = gc.collect()
            actions.append(f"gc.collect({count})")
            return count
        except Exception:
            return 0

    collected = collect()
    limited, cleared = _call_mlx("set_cache_limit", _policy.cache_limit), _call_mlx("clear_cache")
    actions += [action for action in (limited, cleared) if action]
    torch_cleared = False
    try:
        mps = getattr(sys.modules.get("torch"), "mps", None)
        if mps is not None and getattr(mps, "is_available", lambda: True)():
            mps.empty_cache()
            torch_cleared = True
            actions.append("torch.mps.empty_cache()")
    except Exception:
        pass
    return MemoryReleaseReport(stage_label, collected + collect(), cleared is not None, torch_cleared, tuple(actions))

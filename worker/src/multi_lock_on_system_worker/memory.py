"""Explicit Apple Silicon unified memory handoff between heavy local MLX/PyTorch stages."""

from __future__ import annotations

import gc
import sys
from dataclasses import dataclass, field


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
    mx = sys.modules.get("mlx.core")
    mlx_cleared = False
    for method, args in (("set_cache_limit", (2 * 1024**3,)), ("clear_cache", ())):
        for backend in ("mx", "mx.metal"):
            try:
                target = mx if backend == "mx" else mx.metal
                getattr(target, method)(*args)
                actions.append(f"{backend}.{method}()")
                mlx_cleared = method == "clear_cache"
                break
            except Exception:
                continue
    torch_cleared = False
    try:
        mps = getattr(sys.modules.get("torch"), "mps", None)
        if mps is not None and getattr(mps, "is_available", lambda: True)():
            mps.empty_cache()
            torch_cleared = True
            actions.append("torch.mps.empty_cache()")
    except Exception:
        pass
    return MemoryReleaseReport(stage_label, collected + collect(), mlx_cleared, torch_cleared, tuple(actions))

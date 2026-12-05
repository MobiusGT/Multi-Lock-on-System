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
        return self.mlx_cache_cleared or self.torch_mps_cleared or self.gc_collected >= 0


def release_accelerator_memory(stage_label: str = "") -> MemoryReleaseReport:
    """Explicitly releases Python, MLX Metal, and PyTorch MPS caches before handing off to the next stage.

    Combined with per-stage subprocess recycling from Swift's WorkerProcessClient, this prevents
    Stage 1.5 Whisper and Stage 2 MLX Vision weights from stacking simultaneously in unified memory.
    """
    actions: list[str] = []
    collected = gc.collect()
    actions.append(f"gc.collect({collected})")

    mlx_cleared = False
    mx = sys.modules.get("mlx.core")
    if mx is not None:
        metal = getattr(mx, "metal", None)
        metal_clear = getattr(metal, "clear_cache", None) if metal is not None else None
        if callable(metal_clear):
            metal_clear()
            mlx_cleared = True
            actions.append("mx.metal.clear_cache()")
        else:
            top_clear = getattr(mx, "clear_cache", None)
            if callable(top_clear):
                top_clear()
                mlx_cleared = True
                actions.append("mx.clear_cache()")

    torch_mps_cleared = False
    torch_mod = sys.modules.get("torch")
    if torch_mod is not None:
        mps = getattr(torch_mod, "mps", None)
        empty_cache = getattr(mps, "empty_cache", None) if mps is not None else None
        is_available = getattr(mps, "is_available", None) if mps is not None else None
        if callable(empty_cache):
            available = True if not callable(is_available) else bool(is_available())
            if available:
                empty_cache()
                torch_mps_cleared = True
                actions.append("torch.mps.empty_cache()")

    # Second GC pass after releasing Metal/MPS buffers to finalize native wrappers promptly.
    collected += gc.collect()

    return MemoryReleaseReport(
        stage_label=stage_label,
        gc_collected=collected,
        mlx_cache_cleared=mlx_cleared,
        torch_mps_cleared=torch_mps_cleared,
        actions=tuple(actions),
    )

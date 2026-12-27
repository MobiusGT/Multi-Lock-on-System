"""Unit tests for pure-MLX BS-RoFormer (675-key schema, safe YAML, STFT/iSTFT hop parity, and OLA)."""

from __future__ import annotations

import math
from pathlib import Path
from typing import Any

import numpy as np
import pytest

from multi_lock_on_system_worker import bs_roformer
from multi_lock_on_system_worker.bs_roformer import (
    BSRoFormerConfig,
    BSRoFormerError,
    DEFAULT_FREQS_PER_BANDS,
    create_bs_roformer,
    effective_ola_parameters,
    load_bs_roformer,
    load_bs_roformer_yaml,
    ola_separate_stereo,
)
from multi_lock_on_system_worker.memory import configure_mlx_memory_policy


def _upstream_yaml(*, dim: int, stft_hop: int, audio_hop: int, chunk_size: int, overlap: int, target: str) -> str:
    bands_lines = "\n".join(f"  - {b}" for b in DEFAULT_FREQS_PER_BANDS)
    return f"""
audio:
  chunk_size: {chunk_size}
  dim_f: 1024
  dim_t: 1101
  hop_length: {audio_hop} # don't work (use in model)
  n_fft: 2048
  num_channels: 2
  sample_rate: 44100
model:
  dim: {dim}
  depth: 12
  stereo: true
  num_stems: 1
  time_transformer_depth: 1
  freq_transformer_depth: 1
  linear_transformer_depth: 0
  dim_freqs_in: 1025
  freqs_per_bands: !!python/tuple
{bands_lines}
  dim_head: 64
  heads: 8
  mlp_expansion_factor: 4
  mask_estimator_depth: 2
  stft_n_fft: 2048
  stft_hop_length: {stft_hop}
  stft_win_length: 2048
  stft_normalized: false
  skip_connection: false
training:
  target_instrument: {target}
inference:
  num_overlap: {overlap}
"""


# MARK: - Safe YAML Loader & Hop-Length Rules


@pytest.mark.parametrize(
    ("name", "dim", "stft_hop", "audio_hop", "chunk_size", "overlap", "target"),
    [
        ("anvuew_karaoke", 256, 512, 441, 640_000, 4, "Vocals"),
        ("becruily_karaoke", 256, 512, 441, 882_000, 4, "Vocals"),
        ("anvuew_dereverb", 256, 512, 441, 448_000, 2, "noreverb"),
        ("viperx_ep317", 512, 441, 441, 352_800, 4, "Vocals"),
    ],
)
def test_yaml_safe_loader_parses_python_tuple_and_uses_model_stft_hop_length(
    tmp_path: Path,
    name: str,
    dim: int,
    stft_hop: int,
    audio_hop: int,
    chunk_size: int,
    overlap: int,
    target: str,
) -> None:
    yaml_path = tmp_path / f"{name}.yaml"
    yaml_path.write_text(
        _upstream_yaml(
            dim=dim,
            stft_hop=stft_hop,
            audio_hop=audio_hop,
            chunk_size=chunk_size,
            overlap=overlap,
            target=target,
        ),
        encoding="utf-8",
    )
    cfg = BSRoFormerConfig.from_yaml(yaml_path)
    assert cfg.dim == dim
    assert cfg.stft_hop_length == stft_hop, "must read model.stft_hop_length, never audio.hop_length"
    assert cfg.freqs_per_bands == DEFAULT_FREQS_PER_BANDS
    assert len(cfg.freqs_per_bands) == 62
    assert sum(cfg.freqs_per_bands) == 1025
    assert sum(cfg.band_dims) == 4100
    assert cfg.chunk_size == chunk_size
    assert cfg.num_overlap == overlap
    assert cfg.target_instrument == target


def test_yaml_safe_loader_rejects_arbitrary_python_object_tags() -> None:
    malicious = "model:\n  exploit: !!python/object/apply:os.system ['echo pwned']\n"
    with pytest.raises(BSRoFormerError, match="Invalid or unsafe"):
        load_bs_roformer_yaml(malicious)

    malicious_name = "model:\n  exploit: !!python/name:builtins.eval\n"
    with pytest.raises(BSRoFormerError, match="Invalid or unsafe"):
        load_bs_roformer_yaml(malicious_name)


# MARK: - Exact 675-Key Weight Schema & Strict Loading


def _expected_675_keys(dim: int) -> dict[str, tuple[int, ...]]:
    band_dims = [f * 4 for f in DEFAULT_FREQS_PER_BANDS]
    shapes: dict[str, tuple[int, ...]] = {}
    for i, bd in enumerate(band_dims):
        shapes[f"band_split.to_features_{i}.norm.weight"] = (bd,)
        shapes[f"band_split.to_features_{i}.linear.weight"] = (dim, bd)
        shapes[f"band_split.to_features_{i}.linear.bias"] = (dim,)
    for i in range(12):
        for branch in ("time_transformer", "freq_transformer"):
            p = f"layers_{i}.{branch}.layers_0"
            shapes[f"{p}.attn.norm.weight"] = (dim,)
            shapes[f"{p}.attn.to_qkv.weight"] = (3 * 512, dim)
            shapes[f"{p}.attn.to_gates.weight"] = (8, dim)
            shapes[f"{p}.attn.to_gates.bias"] = (8,)
            shapes[f"{p}.attn.to_out.layers.0.weight"] = (dim, 512)
            shapes[f"{p}.ff.net.layers.0.weight"] = (dim,)
            shapes[f"{p}.ff.net.layers.1.weight"] = (4 * dim, dim)
            shapes[f"{p}.ff.net.layers.1.bias"] = (4 * dim,)
            shapes[f"{p}.ff.net.layers.4.weight"] = (dim, 4 * dim)
            shapes[f"{p}.ff.net.layers.4.bias"] = (dim,)
    shapes["final_norm.weight"] = (dim,)
    for i, bd in enumerate(band_dims):
        shapes[f"mask_estimators_0.to_freqs_{i}.layers.0.weight"] = (4 * dim, dim)
        shapes[f"mask_estimators_0.to_freqs_{i}.layers.0.bias"] = (4 * dim,)
        shapes[f"mask_estimators_0.to_freqs_{i}.layers.2.weight"] = (2 * bd, 4 * dim)
        shapes[f"mask_estimators_0.to_freqs_{i}.layers.2.bias"] = (2 * bd,)
    return shapes


@pytest.mark.parametrize("dim", [256, 512])
def test_bs_roformer_exact_675_key_schema_parity(dim: int) -> None:
    mlx_utils = pytest.importorskip("mlx.utils")
    cfg = BSRoFormerConfig(dim=dim, stft_hop_length=512 if dim == 256 else 441)
    model = create_bs_roformer(cfg)
    actual = {k: tuple(v.shape) for k, v in mlx_utils.tree_flatten(model.parameters())}
    expected = _expected_675_keys(dim)

    assert len(expected) == 675
    assert len(actual) == 675
    assert actual == expected


def test_bs_roformer_strict_safetensors_load_and_forward_hop_parity(tmp_path: Path) -> None:
    mx = pytest.importorskip("mlx.core")
    mlx_utils = pytest.importorskip("mlx.utils")

    # Tiny config keeping exact module topology (4 bands summing to 129 bins for n_fft=256)
    small_bands = (16, 32, 32, 49)
    for hop in (64, 55):  # mirrors 512 vs 441 (power-of-two and non-power-of-two hops)
        model_dir = tmp_path / f"bs_hop_{hop}"
        model_dir.mkdir()
        yaml_text = (
            "audio:\n  chunk_size: 4096\n  hop_length: 999\n  sample_rate: 44100\n"
            "model:\n  dim: 16\n  depth: 1\n  stereo: true\n  num_stems: 1\n"
            "  time_transformer_depth: 1\n  freq_transformer_depth: 1\n"
            "  dim_freqs_in: 129\n  freqs_per_bands: !!python/tuple [16, 32, 32, 49]\n"
            "  dim_head: 8\n  heads: 2\n  mlp_expansion_factor: 2\n  mask_estimator_depth: 2\n"
            f"  stft_n_fft: 256\n  stft_hop_length: {hop}\n  stft_win_length: 256\n"
            "inference:\n  num_overlap: 2\n"
        )
        (model_dir / "model.yaml").write_text(yaml_text, encoding="utf-8")

        ref_cfg = BSRoFormerConfig(
            dim=16,
            depth=1,
            dim_freqs_in=129,
            freqs_per_bands=small_bands,
            dim_head=8,
            heads=2,
            mlp_expansion_factor=2,
            mask_estimator_depth=2,
            stft_n_fft=256,
            stft_hop_length=hop,
            stft_win_length=256,
            chunk_size=4096,
            num_overlap=2,
        )
        seed_model = create_bs_roformer(ref_cfg)
        mx.eval(seed_model.parameters())
        flat_weights = dict(mlx_utils.tree_flatten(seed_model.parameters()))
        mx.save_safetensors(str(model_dir / "weights.safetensors"), flat_weights)

        loaded = load_bs_roformer(model_dir, strict=True)
        assert loaded.config.stft_hop_length == hop

        # Test exact length preservation including odd / non-multiple-of-hop lengths
        rng = np.random.default_rng(hop)
        audio_np = rng.standard_normal((1, 2, 1027)).astype(np.float32) * 0.2
        out = loaded(mx.array(audio_np))
        mx.eval(out)
        out_np = np.asarray(out, dtype=np.float32)
        assert out_np.shape == (1, 2, 1027)
        assert np.isfinite(out_np).all()

        # Verify strict=True rejects missing weights
        bad_dir = tmp_path / f"bs_missing_{hop}"
        bad_dir.mkdir()
        (bad_dir / "model.yaml").write_text(yaml_text, encoding="utf-8")
        incomplete = {k: v for k, v in flat_weights.items() if k != "final_norm.weight"}
        mx.save_safetensors(str(bad_dir / "weights.safetensors"), incomplete)
        with pytest.raises(ValueError, match="Missing 1 parameters"):
            load_bs_roformer(bad_dir, strict=True)


@pytest.mark.parametrize("hop_length", [512, 441])
def test_bs_roformer_stft_cac_istft_identity_roundtrip_for_512_and_441_hops(hop_length: int) -> None:
    mx = pytest.importorskip("mlx.core")
    cfg = BSRoFormerConfig(dim=16, depth=1, dim_head=8, heads=2, stft_hop_length=hop_length)
    model = create_bs_roformer(cfg)

    n_samples = 16_384 + 73  # non-multiple of both 512 and 441
    t = np.arange(n_samples, dtype=np.float32) / 44_100.0
    left = 0.4 * np.sin(2.0 * math.pi * 440.0 * t)
    right = 0.3 * np.cos(2.0 * math.pi * 880.0 * t)
    audio = mx.array(np.stack([left, right], axis=0)[None, :, :].astype(np.float32))

    window = mx.array(model._window_np)
    stft_real, stft_imag = model._stft(audio, window)
    bsz, ch, freq_bins, frames = stft_real.shape

    # Exact CaC interleave -> band split -> concat -> de-interleave round-trip with unity complex mask (1 + 0j)
    real_cac = stft_real.transpose(0, 2, 1, 3).reshape(bsz, freq_bins * ch, frames)
    imag_cac = stft_imag.transpose(0, 2, 1, 3).reshape(bsz, freq_bins * ch, frames)
    stft_repr = mx.stack([real_cac, imag_cac], axis=-1)
    flat = stft_repr.transpose(0, 2, 1, 3).reshape(bsz, frames, freq_bins * ch * 2)
    bands = mx.split(flat, model.band_split._split_indices, axis=-1)
    rejoined = mx.concatenate(bands, axis=-1).reshape(bsz, frames, freq_bins * ch, 2).transpose(0, 2, 1, 3)

    real_deint = rejoined[..., 0].reshape(bsz, freq_bins, ch, frames).transpose(0, 2, 1, 3)
    imag_deint = rejoined[..., 1].reshape(bsz, freq_bins, ch, frames).transpose(0, 2, 1, 3)
    recon = model._istft(real_deint, imag_deint, window, n_samples)
    mx.eval(recon)

    err = np.max(np.abs(np.asarray(recon) - np.asarray(audio)))
    assert err < 1e-4, f"STFT/iSTFT round-trip error {err} too high for hop_length={hop_length}"


# MARK: - 44.1 kHz Stereo Hann-Windowed OLA Chunking & Memory Policy


def test_ola_separate_stereo_hann_reconstructs_and_reclaims_memory_per_chunk() -> None:
    t = np.arange(15_000, dtype=np.float32) / 44_100.0
    stereo = np.stack(
        [0.5 * np.sin(2.0 * math.pi * 330.0 * t), 0.35 * np.sin(2.0 * math.pi * 660.0 * t)],
        axis=0,
    ).astype(np.float32)

    reclaim_calls = 0
    seen_shapes: list[tuple[int, ...]] = []
    progress_events: list[tuple[float, int, int]] = []

    def identity_model(batch: Any) -> Any:
        seen_shapes.append(tuple(batch.shape))
        return batch * 0.75

    def track_reclaim() -> None:
        nonlocal reclaim_calls
        reclaim_calls += 1

    out = ola_separate_stereo(
        identity_model,
        stereo,
        chunk_size=4096,
        num_overlap=2,
        reclaim_fn=track_reclaim,
        on_progress=lambda f, c, tot: progress_events.append((f, c, tot)),
    )

    assert out.shape == stereo.shape
    assert len(seen_shapes) >= 6
    assert all(shape == (1, 2, 4096) for shape in seen_shapes)
    assert reclaim_calls == len(seen_shapes), "reclaim_mlx_memory must run after every chunk"
    assert progress_events[-1][0] == 1.0
    assert np.allclose(out, stereo * 0.75, atol=1e-4)


def test_ola_separate_stereo_handles_bfloat16_mlx_output() -> None:
    mx = pytest.importorskip("mlx.core")

    def bf16_model(batch: Any) -> Any:
        return (batch * 0.75).astype(mx.bfloat16)

    for n_samples in (3_000, 10_000):  # single-chunk and multi-chunk OLA paths
        t = np.arange(n_samples, dtype=np.float32) / 44_100.0
        stereo = np.stack(
            [0.5 * np.sin(2.0 * math.pi * 330.0 * t), 0.35 * np.cos(2.0 * math.pi * 660.0 * t)],
            axis=0,
        ).astype(np.float32)

        out = ola_separate_stereo(
            bf16_model,
            stereo,
            chunk_size=4096,
            num_overlap=2,
            reclaim_fn=lambda: None,
        )
        assert isinstance(out, np.ndarray)
        assert out.dtype == np.float32
        assert out.shape == stereo.shape
        assert np.isfinite(out).all()
        assert np.allclose(out, stereo * 0.75, atol=2e-2)


def test_effective_ola_parameters_respects_tight_and_experimental_memory_policies() -> None:
    try:
        configure_mlx_memory_policy(experimental_ram=False, tight_budget=False)
        assert effective_ola_parameters(882_000, 4) == (640_000, 4)

        configure_mlx_memory_policy(experimental_ram=False, tight_budget=True)
        assert effective_ola_parameters(882_000, 4) == (352_800, 2)

        configure_mlx_memory_policy(experimental_ram=True, tight_budget=False)
        assert effective_ola_parameters(640_000, 4) == (352_800, 2)
    finally:
        configure_mlx_memory_policy(experimental_ram=False, tight_budget=False)

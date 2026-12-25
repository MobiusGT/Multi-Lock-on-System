"""Compact pure-MLX BS-RoFormer inference module (zero new Python dependencies).

Implements the exact 675-key F32 weight schema shared by all four `mobiusNT/` BS-RoFormer repos:
- `mobiusNT/karaoke-bs-roformer-mlx` (dim=256, stft_hop_length=512)
- `mobiusNT/bs-roformer-karaoke-mlx` (dim=256, stft_hop_length=512)
- `mobiusNT/dereverb-bs-roformer-mlx` (dim=256, stft_hop_length=512)
- `mobiusNT/bs-roformer-viperx-ep317-mlx-fp32` (dim=512, stft_hop_length=441)

Also provides the shared 44.1 kHz stereo Hann-windowed overlap-add (`ola_separate_stereo`) loop
used by both `BSRoFormer` and `mlx_audio`'s `MelRoFormer` with per-chunk `reclaim_mlx_memory()`.
"""

from __future__ import annotations

from concurrent.futures import CancelledError
from dataclasses import dataclass
import math
from pathlib import Path
from typing import Any, Callable

import numpy as np
import yaml

from multi_lock_on_system_worker.memory import (
    NORMAL_MEMORY,
    mlx_memory_policy,
    reclaim_mlx_memory,
)
from multi_lock_on_system_worker.safety import read_json

DEFAULT_FREQS_PER_BANDS: tuple[int, ...] = (
    (2,) * 24 + (4,) * 12 + (12,) * 8 + (24,) * 8 + (48,) * 8 + (128, 129)
)
DEFAULT_SAMPLE_RATE = 44_100
TIGHT_MEMORY_MAX_CHUNK_SAMPLES = 352_800  # 8.0 s at 44.1 kHz
NORMAL_MEMORY_MAX_CHUNK_SAMPLES = 640_000  # ~14.51 s at 44.1 kHz


class BSRoFormerError(RuntimeError):
    """Raised when a BS-RoFormer YAML config, weight file, or forward pass is invalid."""


class BSRoFormerSafeLoader(yaml.SafeLoader):
    """`yaml.SafeLoader` subclass supporting ONLY `!!python/tuple` used in upstream RoFormer YAMLs."""


def _construct_python_tuple(loader: yaml.SafeLoader, node: yaml.Node) -> tuple[Any, ...]:
    if not isinstance(node, yaml.SequenceNode):
        raise yaml.constructor.ConstructorError(
            None, None, f"expected a sequence node for !!python/tuple, found {node.id}", node.start_mark
        )
    return tuple(loader.construct_sequence(node))


BSRoFormerSafeLoader.add_constructor("tag:yaml.org,2002:python/tuple", _construct_python_tuple)


def load_bs_roformer_yaml(source: Path | str) -> dict[str, Any]:
    """Safely parses a BS-RoFormer YAML file or raw YAML text (never calls `yaml.unsafe_load`)."""
    raw_text = source.read_text(encoding="utf-8") if isinstance(source, Path) else str(source)
    try:
        parsed = yaml.load(raw_text, Loader=BSRoFormerSafeLoader)  # noqa: S506 - SafeLoader subclass
    except yaml.YAMLError as exc:
        raise BSRoFormerError(f"Invalid or unsafe BS-RoFormer YAML config: {exc}") from exc
    if not isinstance(parsed, dict):
        raise BSRoFormerError("BS-RoFormer YAML config must decode to a mapping.")
    return parsed


@dataclass(frozen=True)
class BSRoFormerConfig:
    """Hyperparameters matching the 4 `mobiusNT/` BS-RoFormer MLX F32 repositories."""

    dim: int = 256
    depth: int = 12
    stereo: bool = True
    num_stems: int = 1
    time_transformer_depth: int = 1
    freq_transformer_depth: int = 1
    linear_transformer_depth: int = 0
    dim_freqs_in: int = 1025
    freqs_per_bands: tuple[int, ...] = DEFAULT_FREQS_PER_BANDS
    dim_head: int = 64
    heads: int = 8
    mlp_expansion_factor: int = 4
    mask_estimator_depth: int = 2
    stft_n_fft: int = 2048
    stft_hop_length: int = 512
    stft_win_length: int = 2048
    stft_normalized: bool = False
    skip_connection: bool = False
    sample_rate: int = DEFAULT_SAMPLE_RATE
    num_channels: int = 2
    chunk_size: int = 352_800
    num_overlap: int = 2
    target_instrument: str = "Vocals"

    def __post_init__(self) -> None:
        if self.dim <= 0 or self.depth <= 0:
            raise BSRoFormerError("BSRoFormerConfig dim and depth must be positive.")
        if self.stft_n_fft <= 0 or self.stft_hop_length <= 0 or self.stft_win_length <= 0:
            raise BSRoFormerError("BSRoFormerConfig STFT parameters must be positive.")
        expected_bins = self.stft_n_fft // 2 + 1
        if self.dim_freqs_in != expected_bins:
            raise BSRoFormerError(
                f"BSRoFormerConfig dim_freqs_in ({self.dim_freqs_in}) must equal stft_n_fft // 2 + 1 ({expected_bins})."
            )
        if sum(self.freqs_per_bands) != self.dim_freqs_in:
            raise BSRoFormerError(
                f"BSRoFormerConfig freqs_per_bands sum ({sum(self.freqs_per_bands)}) != dim_freqs_in ({self.dim_freqs_in})."
            )
        if self.mask_estimator_depth < 1:
            raise BSRoFormerError("BSRoFormerConfig mask_estimator_depth must be >= 1.")

    @property
    def band_dims(self) -> tuple[int, ...]:
        channels = 2 if self.stereo else 1
        return tuple(int(f) * channels * 2 for f in self.freqs_per_bands)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> BSRoFormerConfig:
        """Parses either a nested upstream YAML dict (`model`/`audio`/`inference`/`training`) or flat dict.

        CRITICAL: Always reads `model.stft_hop_length` (512 vs 441) and NEVER `audio.hop_length`
        because upstream anvuew/becruily YAMLs carry a stale `audio.hop_length: 441` entry.
        """
        model = data.get("model") if isinstance(data.get("model"), dict) else data
        audio = data.get("audio") if isinstance(data.get("audio"), dict) else {}
        inference = data.get("inference") if isinstance(data.get("inference"), dict) else {}
        training = data.get("training") if isinstance(data.get("training"), dict) else {}

        raw_bands = model.get("freqs_per_bands", DEFAULT_FREQS_PER_BANDS)
        bands = tuple(int(v) for v in raw_bands)

        stft_n_fft = int(model.get("stft_n_fft", 2048))
        dim_freqs_in = int(model.get("dim_freqs_in", stft_n_fft // 2 + 1))

        # Strictly read `model.stft_hop_length`, never `audio.hop_length`.
        raw_hop = model.get("stft_hop_length")
        if raw_hop is None:
            raw_hop = 441
        stft_hop_length = int(raw_hop)

        return cls(
            dim=int(model.get("dim", 256)),
            depth=int(model.get("depth", 12)),
            stereo=bool(model.get("stereo", True)),
            num_stems=int(model.get("num_stems", 1)),
            time_transformer_depth=int(model.get("time_transformer_depth", 1)),
            freq_transformer_depth=int(model.get("freq_transformer_depth", 1)),
            linear_transformer_depth=int(model.get("linear_transformer_depth", 0)),
            dim_freqs_in=dim_freqs_in,
            freqs_per_bands=bands,
            dim_head=int(model.get("dim_head", 64)),
            heads=int(model.get("heads", 8)),
            mlp_expansion_factor=int(model.get("mlp_expansion_factor", 4)),
            mask_estimator_depth=int(model.get("mask_estimator_depth", 2)),
            stft_n_fft=stft_n_fft,
            stft_hop_length=stft_hop_length,
            stft_win_length=int(model.get("stft_win_length", stft_n_fft)),
            stft_normalized=bool(model.get("stft_normalized", False)),
            skip_connection=bool(model.get("skip_connection", False)),
            sample_rate=int(audio.get("sample_rate", model.get("sample_rate", DEFAULT_SAMPLE_RATE))),
            num_channels=int(audio.get("num_channels", 2 if model.get("stereo", True) else 1)),
            chunk_size=int(audio.get("chunk_size", model.get("chunk_size", 352_800))),
            num_overlap=max(1, int(inference.get("num_overlap", model.get("num_overlap", 2)))),
            target_instrument=str(training.get("target_instrument", model.get("target_instrument", "Vocals"))),
        )

    @classmethod
    def from_yaml(cls, path: Path) -> BSRoFormerConfig:
        return cls.from_dict(load_bs_roformer_yaml(path))


def _import_mlx() -> tuple[Any, Any]:
    try:
        import mlx.core as mx  # type: ignore[import-not-found]
        import mlx.nn as nn  # type: ignore[import-not-found]
    except ImportError as exc:
        raise BSRoFormerError(
            "BS-RoFormer requires MLX (`mlx` / `mlx-audio`). Install the Audio STT extra in Settings > Dependencies."
        ) from exc
    return mx, nn


def _build_bs_roformer_class() -> type:
    """Constructs the `BSRoFormer(nn.Module)` class hierarchy lazily so importing `bs_roformer` works without Metal."""
    mx, nn = _import_mlx()

    _INV_SQRT_2 = 1.0 / math.sqrt(2.0)

    class _ExactGELU(nn.Module):
        def __call__(self, x: Any) -> Any:
            return 0.5 * x * (1.0 + mx.erf(x * _INV_SQRT_2))

    class _Identity(nn.Module):
        def __call__(self, x: Any) -> Any:
            return x

    class _Tanh(nn.Module):
        def __call__(self, x: Any) -> Any:
            return mx.tanh(x)

    class BSRoFormerL2Norm(nn.Module):
        """Matches PyTorch `F.normalize(x, dim=-1, eps=1e-12) * sqrt(dim) * weight`."""

        def __init__(self, dim: int) -> None:
            super().__init__()
            self._scale = math.sqrt(dim)
            self.weight = mx.ones((dim,), dtype=mx.float32)

        def __call__(self, x: Any) -> Any:
            norm = mx.sqrt(mx.sum(x * x, axis=-1, keepdims=True))
            return (x / mx.maximum(norm, 1e-12)) * self._scale * self.weight

    class _BandFeatureProjection(nn.Module):
        def __init__(self, dim_in: int, dim_out: int) -> None:
            super().__init__()
            self.norm = BSRoFormerL2Norm(dim_in)
            self.linear = nn.Linear(dim_in, dim_out, bias=True)

        def __call__(self, x: Any) -> Any:
            return self.linear(self.norm(x))

    class BSRoFormerBandSplit(nn.Module):
        def __init__(self, config: BSRoFormerConfig) -> None:
            super().__init__()
            band_dims = config.band_dims
            self._band_dims = band_dims
            self._num_bands = len(band_dims)
            splits: list[int] = []
            acc = 0
            for bd in band_dims[:-1]:
                acc += bd
                splits.append(acc)
            self._split_indices = splits
            for idx, bd in enumerate(band_dims):
                setattr(self, f"to_features_{idx}", _BandFeatureProjection(bd, config.dim))

        def __call__(self, x: Any) -> Any:
            # x: [B, T, sum(band_dims)] -> [B, T, num_bands, dim]
            chunks = mx.split(x, self._split_indices, axis=-1) if self._split_indices else [x]
            projected = [getattr(self, f"to_features_{i}")(chunk) for i, chunk in enumerate(chunks)]
            return mx.stack(projected, axis=2)

    class _BSRoFormerAttention(nn.Module):
        def __init__(self, dim: int, heads: int, dim_head: int) -> None:
            super().__init__()
            self._heads = heads
            self._dim_head = dim_head
            self._scale = 1.0 / math.sqrt(dim_head)
            inner_dim = heads * dim_head

            self.norm = BSRoFormerL2Norm(dim)
            self.to_qkv = nn.Linear(dim, 3 * inner_dim, bias=False)
            self.to_gates = nn.Linear(dim, heads, bias=True)
            self.to_out = nn.Sequential(nn.Linear(inner_dim, dim, bias=False))

        def __call__(self, x: Any) -> Any:
            bsz, seq_len, _ = x.shape
            h = self.norm(x)
            qkv = self.to_qkv(h)
            q, k, v = mx.split(qkv, 3, axis=-1)
            q = q.reshape(bsz, seq_len, self._heads, self._dim_head).transpose(0, 2, 1, 3)
            k = k.reshape(bsz, seq_len, self._heads, self._dim_head).transpose(0, 2, 1, 3)
            v = v.reshape(bsz, seq_len, self._heads, self._dim_head).transpose(0, 2, 1, 3)

            # Interleaved-pair RoPE matching `rotary_embedding_torch`.
            q = mx.fast.rope(q, self._dim_head, traditional=True, base=10000.0, scale=1.0, offset=0)
            k = mx.fast.rope(k, self._dim_head, traditional=True, base=10000.0, scale=1.0, offset=0)

            attn = mx.fast.scaled_dot_product_attention(q, k, v, scale=self._scale)
            gates = mx.sigmoid(self.to_gates(h)).transpose(0, 2, 1)[..., None]
            attn = attn * gates
            attn = attn.transpose(0, 2, 1, 3).reshape(bsz, seq_len, self._heads * self._dim_head)
            return self.to_out(attn)

    class _BSRoFormerFeedForward(nn.Module):
        def __init__(self, dim: int, mult: int) -> None:
            super().__init__()
            hidden = dim * mult
            # Indices match PyTorch Sequential: 0=L2Norm, 1=Linear, 2=ExactGELU, 3=Identity(Dropout), 4=Linear
            self.net = nn.Sequential(
                BSRoFormerL2Norm(dim),
                nn.Linear(dim, hidden, bias=True),
                _ExactGELU(),
                _Identity(),
                nn.Linear(hidden, dim, bias=True),
            )

        def __call__(self, x: Any) -> Any:
            return self.net(x)

    class _TransformerLayer(nn.Module):
        def __init__(self, config: BSRoFormerConfig) -> None:
            super().__init__()
            self.attn = _BSRoFormerAttention(config.dim, config.heads, config.dim_head)
            self.ff = _BSRoFormerFeedForward(config.dim, config.mlp_expansion_factor)

        def __call__(self, x: Any) -> Any:
            x = self.attn(x) + x
            x = self.ff(x) + x
            return x

    class _AxisTransformer(nn.Module):
        """Single-axis transformer without per-block output norm (`final_norm` runs once at top level)."""

        def __init__(self, config: BSRoFormerConfig, depth: int) -> None:
            super().__init__()
            self._depth = depth
            for idx in range(depth):
                setattr(self, f"layers_{idx}", _TransformerLayer(config))

        def __call__(self, x: Any) -> Any:
            for idx in range(self._depth):
                x = getattr(self, f"layers_{idx}")(x)
            return x

    class _DualAxisBlock(nn.Module):
        def __init__(self, config: BSRoFormerConfig) -> None:
            super().__init__()
            self.time_transformer = _AxisTransformer(config, depth=config.time_transformer_depth)
            self.freq_transformer = _AxisTransformer(config, depth=config.freq_transformer_depth)

        def __call__(self, x: Any) -> Any:
            bsz, frames, bands, dim = x.shape
            time_in = x.transpose(0, 2, 1, 3).reshape(bsz * bands, frames, dim)
            time_out = self.time_transformer(time_in)
            x = time_out.reshape(bsz, bands, frames, dim).transpose(0, 2, 1, 3)

            freq_in = x.reshape(bsz * frames, bands, dim)
            freq_out = self.freq_transformer(freq_in)
            return freq_out.reshape(bsz, frames, bands, dim)

    class BSRoFormerMaskEstimator(nn.Module):
        """Per-band MLP + GLU mask estimator (`mask_estimator_depth=2` => 2 Linear layers: index 0 and 2)."""

        def __init__(self, config: BSRoFormerConfig) -> None:
            super().__init__()
            band_dims = config.band_dims
            self._num_bands = len(band_dims)
            hidden = config.dim * config.mlp_expansion_factor
            for idx, bd in enumerate(band_dims):
                if config.mask_estimator_depth == 1:
                    seq_layers: list[Any] = [nn.Linear(config.dim, 2 * bd, bias=True)]
                else:
                    seq_layers = [nn.Linear(config.dim, hidden, bias=True), _Tanh()]
                    for _ in range(config.mask_estimator_depth - 2):
                        seq_layers.extend([nn.Linear(hidden, hidden, bias=True), _Tanh()])
                    seq_layers.append(nn.Linear(hidden, 2 * bd, bias=True))
                setattr(self, f"to_freqs_{idx}", nn.Sequential(*seq_layers))

        def __call__(self, x: Any) -> Any:
            # x: [B, T, num_bands, dim] -> [B, T, sum(band_dims)]
            band_masks = []
            for idx in range(self._num_bands):
                h = getattr(self, f"to_freqs_{idx}")(x[:, :, idx, :])
                half = h.shape[-1] // 2
                band_masks.append(h[..., :half] * mx.sigmoid(h[..., half:]))
            return mx.concatenate(band_masks, axis=-1)

    class BSRoFormer(nn.Module):
        """Pure-MLX fixed-band BS-RoFormer matching the exact 675-key `mobiusNT/` schema."""

        def __init__(self, config: BSRoFormerConfig = BSRoFormerConfig()) -> None:
            super().__init__()
            self.config = config
            self._depth = config.depth
            self._num_stems = config.num_stems
            self._window_np = np.hanning(config.stft_win_length + 1)[:-1].astype(np.float32)

            self.band_split = BSRoFormerBandSplit(config)
            for idx in range(config.depth):
                setattr(self, f"layers_{idx}", _DualAxisBlock(config))
            self.final_norm = BSRoFormerL2Norm(config.dim)
            for stem_idx in range(config.num_stems):
                setattr(self, f"mask_estimators_{stem_idx}", BSRoFormerMaskEstimator(config))

        def _stft(self, audio: Any, window: Any) -> tuple[Any, Any]:
            from mlx_audio.dsp import stft as _dsp_stft  # type: ignore[import-not-found]

            bsz, channels, _ = audio.shape
            spectra = [
                _dsp_stft(
                    audio[b, c],
                    n_fft=self.config.stft_n_fft,
                    hop_length=self.config.stft_hop_length,
                    win_length=self.config.stft_win_length,
                    window=window,
                    center=True,
                    pad_mode="reflect",
                )
                for b in range(bsz)
                for c in range(channels)
            ]
            stacked = mx.stack(spectra, axis=0)  # [B*C, T, F]
            num_frames = stacked.shape[1]
            real = stacked.real.reshape(bsz, channels, num_frames, -1).transpose(0, 1, 3, 2)
            imag = stacked.imag.reshape(bsz, channels, num_frames, -1).transpose(0, 1, 3, 2)
            return real, imag

        def _istft(self, real: Any, imag: Any, window: Any, length: int) -> Any:
            from mlx_audio.dsp import istft as _dsp_istft  # type: ignore[import-not-found]

            bsz, channels, _, _ = real.shape
            complex_spectra = real + 1j * imag
            waveforms = []
            for b in range(bsz):
                for c in range(channels):
                    recon = _dsp_istft(
                        complex_spectra[b, c],
                        hop_length=self.config.stft_hop_length,
                        win_length=self.config.stft_win_length,
                        window=window,
                        center=True,
                        length=length,
                        normalized=True,
                    )
                    if recon.shape[0] < length:
                        recon = mx.concatenate(
                            [recon, mx.zeros((length - recon.shape[0],), dtype=recon.dtype)]
                        )
                    waveforms.append(recon[:length])
            return mx.stack(waveforms, axis=0).reshape(bsz, channels, length)

        def __call__(self, audio: Any) -> Any:
            """Separates `[B, 2, samples]` (or `[2, samples]`) stereo 44.1 kHz audio -> `[B, 2, samples]`."""
            squeeze_batch = audio.ndim == 2
            if squeeze_batch:
                audio = audio[None, :, :]
            if audio.ndim != 3:
                raise BSRoFormerError(f"Expected 2D or 3D audio tensor, got shape {audio.shape}.")
            expected_channels = 2 if self.config.stereo else 1
            if audio.shape[1] == 1 and expected_channels == 2:
                audio = mx.concatenate([audio, audio], axis=1)
            elif audio.shape[1] != expected_channels:
                raise BSRoFormerError(
                    f"Expected {expected_channels} audio channels for BS-RoFormer, got {audio.shape[1]}."
                )

            original_length = int(audio.shape[2])
            window = mx.array(self._window_np)
            stft_real, stft_imag = self._stft(audio, window)
            bsz, channels, freq_bins, frames = stft_real.shape

            # CaC interleave: [B, C, F, T] -> [B, F*C, T, 2]
            real_cac = stft_real.transpose(0, 2, 1, 3).reshape(bsz, freq_bins * channels, frames)
            imag_cac = stft_imag.transpose(0, 2, 1, 3).reshape(bsz, freq_bins * channels, frames)
            stft_repr = mx.stack([real_cac, imag_cac], axis=-1)

            # [B, F*C, T, 2] -> [B, T, F*C*2]
            flat_repr = stft_repr.transpose(0, 2, 1, 3).reshape(bsz, frames, freq_bins * channels * 2)
            x = self.band_split(flat_repr)

            skip = None
            for idx in range(self._depth):
                if self.config.skip_connection:
                    skip = x if skip is None else (skip + x)
                x = getattr(self, f"layers_{idx}")(x)
            if self.config.skip_connection and skip is not None:
                x = x + skip

            x = self.final_norm(x)
            mask_flat = getattr(self, "mask_estimators_0")(x)  # [B, T, F*C*2]
            full_mask = mask_flat.reshape(bsz, frames, freq_bins * channels, 2).transpose(0, 2, 1, 3)

            in_r, in_i = stft_repr[..., 0], stft_repr[..., 1]
            m_r, m_i = full_mask[..., 0], full_mask[..., 1]
            out_r = in_r * m_r - in_i * m_i
            out_i = in_r * m_i + in_i * m_r

            real_deint = out_r.reshape(bsz, freq_bins, channels, frames).transpose(0, 2, 1, 3)
            imag_deint = out_i.reshape(bsz, freq_bins, channels, frames).transpose(0, 2, 1, 3)
            separated = self._istft(real_deint, imag_deint, window, original_length)
            return separated[0] if squeeze_batch else separated

        @classmethod
        def from_pretrained(
            cls,
            model_path: str | Path,
            config: BSRoFormerConfig | None = None,
            *,
            strict: bool = True,
        ) -> Any:
            """Loads a local BS-RoFormer directory offline with strict 675-key verification."""
            folder = Path(model_path)
            if not folder.is_dir():
                raise BSRoFormerError(f"{model_path} is not on this Mac. Download it in Settings > Dependencies.")

            if config is None:
                yaml_files = sorted([*folder.glob("*.yaml"), *folder.glob("*.yml")])
                if yaml_files:
                    config = BSRoFormerConfig.from_yaml(yaml_files[0])
                elif (folder / "config.json").is_file():
                    raw_cfg = read_json(folder / "config.json")
                    if not isinstance(raw_cfg, dict):
                        raise BSRoFormerError("BS-RoFormer config.json must be a JSON object.")
                    config = BSRoFormerConfig.from_dict(raw_cfg)
                else:
                    raise BSRoFormerError(f"No BS-RoFormer YAML or config.json found in {folder}.")

            weight_files = sorted(folder.glob("*.safetensors"))
            if not weight_files:
                raise BSRoFormerError(f"No .safetensors weight file found in {folder}.")
            weight_file = weight_files[0]

            model = cls(config)
            raw_weights = mx.load(str(weight_file))
            weights = dict(raw_weights) if isinstance(raw_weights, dict) else dict(raw_weights[0])
            model.load_weights(list(weights.items()), strict=strict)
            mx.eval(model.parameters())
            model.eval()
            return model

    return BSRoFormer


_BS_ROFORMER_CLS: type | None = None


def get_bs_roformer_class() -> type:
    """Returns the lazily built `BSRoFormer` MLX module class."""
    global _BS_ROFORMER_CLS
    if _BS_ROFORMER_CLS is None:
        _BS_ROFORMER_CLS = _build_bs_roformer_class()
    return _BS_ROFORMER_CLS


def create_bs_roformer(config: BSRoFormerConfig = BSRoFormerConfig()) -> Any:
    """Instantiates `BSRoFormer(config)`."""
    return get_bs_roformer_class()(config)


def load_bs_roformer(
    model_path: str | Path,
    config: BSRoFormerConfig | None = None,
    *,
    strict: bool = True,
) -> Any:
    """Loads a local BS-RoFormer model directory with strict weight parity."""
    return get_bs_roformer_class().from_pretrained(model_path, config=config, strict=strict)


def effective_ola_parameters(
    chunk_size: int,
    num_overlap: int,
    *,
    respect_memory_policy: bool = True,
) -> tuple[int, int]:
    """Caps chunk size and overlap factor under tight/experimental unified-memory policies."""
    eff_chunk = max(2048, int(chunk_size))
    eff_overlap = max(1, int(num_overlap))
    if respect_memory_policy:
        policy = mlx_memory_policy()
        if policy is not NORMAL_MEMORY:
            eff_chunk = min(eff_chunk, TIGHT_MEMORY_MAX_CHUNK_SAMPLES)
            eff_overlap = min(eff_overlap, 2)
        else:
            eff_chunk = min(eff_chunk, NORMAL_MEMORY_MAX_CHUNK_SAMPLES)
    return eff_chunk, eff_overlap


def ola_separate_stereo(
    model: Callable[[Any], Any],
    audio_stereo: np.ndarray,
    *,
    chunk_size: int = 352_800,
    num_overlap: int = 2,
    min_chunk_samples: int = 2048,
    respect_memory_policy: bool = True,
    reclaim_fn: Callable[[], None] = reclaim_mlx_memory,
    cancelled: Callable[[], bool] | None = None,
    on_progress: Callable[[float, int, int], None] | None = None,
) -> np.ndarray:
    """Runs 44.1 kHz stereo Hann-windowed overlap-add (OLA) chunking with per-chunk `reclaim_mlx_memory()`.

    Args:
        model: Callable accepting `[1, 2, chunk_samples]` MLX array (or NumPy fallback in unit tests)
            and returning `[1, 2, chunk_samples]`.
        audio_stereo: Stereo `float32` NumPy array of shape `(2, N)`.
    Returns:
        Separated stereo `float32` NumPy array of shape `(2, N)`.
    """
    arr = np.asarray(audio_stereo, dtype=np.float32)
    if arr.ndim == 1:
        arr = np.stack([arr, arr], axis=0)
    elif arr.ndim == 2 and arr.shape[0] == 1:
        arr = np.concatenate([arr, arr], axis=0)
    if arr.ndim != 2 or arr.shape[0] != 2:
        raise BSRoFormerError(f"Expected stereo audio of shape (2, N), got {arr.shape}.")

    total_samples = int(arr.shape[1])
    if total_samples == 0:
        return np.zeros((2, 0), dtype=np.float32)

    eff_chunk, eff_overlap = effective_ola_parameters(
        chunk_size, num_overlap, respect_memory_policy=respect_memory_policy
    )
    eff_chunk = max(int(min_chunk_samples), eff_chunk)

    mx_mod: Any = None
    try:
        import mlx.core as mx  # type: ignore[import-not-found]

        mx_mod = mx
    except Exception:
        mx_mod = None

    def _run_chunk(chunk_2d: np.ndarray) -> np.ndarray:
        batch_np = np.ascontiguousarray(chunk_2d[None, :, :], dtype=np.float32)
        chunk_in = mx_mod.array(batch_np) if mx_mod is not None else batch_np
        chunk_out = model(chunk_in)
        if mx_mod is not None and isinstance(chunk_out, mx_mod.array):
            mx_mod.eval(chunk_out)
        out_np = np.asarray(chunk_out, dtype=np.float32)
        del chunk_in, chunk_out
        if out_np.ndim == 3:
            out_np = out_np[0]
        return out_np

    if total_samples <= eff_chunk:
        if cancelled and cancelled():
            raise CancelledError()
        padded_len = max(total_samples, int(min_chunk_samples))
        if padded_len > total_samples:
            padded = np.pad(arr, ((0, 0), (0, padded_len - total_samples)), mode="constant")
        else:
            padded = arr
        out = _run_chunk(padded)[:, :total_samples].copy()
        reclaim_fn()
        if on_progress is not None:
            on_progress(1.0, 1, 1)
        return out

    step = max(1, eff_chunk // eff_overlap)
    # Strictly positive Hann window prevents zero weights at extreme edges; reflect-padding removes edge droop.
    window = np.hanning(eff_chunk + 2)[1:-1].astype(np.float32)
    pad = min(eff_chunk - step, max(0, total_samples - 1))
    padded = np.pad(arr, ((0, 0), (pad, pad)), mode="reflect") if pad > 0 else arr
    padded_len = int(padded.shape[1])

    starts = list(range(0, max(1, padded_len - eff_chunk + 1), step))
    if starts[-1] + eff_chunk < padded_len:
        starts.append(padded_len - eff_chunk)
    total_chunks = len(starts)

    acc = np.zeros((2, padded_len), dtype=np.float32)
    weights = np.zeros(padded_len, dtype=np.float32)

    for idx, start in enumerate(starts):
        if cancelled and cancelled():
            raise CancelledError()
        end = start + eff_chunk
        chunk = padded[:, start:end]
        out_chunk = _run_chunk(chunk)
        acc[:, start:end] += out_chunk[:, :eff_chunk] * window[None, :]
        weights[start:end] += window
        del out_chunk
        reclaim_fn()
        if on_progress is not None:
            on_progress((idx + 1) / total_chunks, idx + 1, total_chunks)

    normalized = acc / np.maximum(weights[None, :], 1e-8)
    return np.ascontiguousarray(normalized[:, pad : pad + total_samples], dtype=np.float32)

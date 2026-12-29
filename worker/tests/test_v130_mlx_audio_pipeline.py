"""Comprehensive unit tests for Milestone 19o (S-131):
- MelRoFormer OLA chunking & memory reclaim
- 2-stage vocal isolation -> de-reverb + cache + Swift Core ML SubRoformer.wav reuse
- MMS-300M MLX-layout load without sanitize(), CTC blank 29, macron/mora normalization, raw-vs-dry single load
- Qwen3-ForcedAligner direct forward pass without nagisa/soynlp & without_repository_code
- 30-second vocal separation shootout sequential residency & RMS/SNR telemetry
- Stage 3 [Sxx] MOSS speaker tag preservation & prompt injection across pipeline stages
"""

from __future__ import annotations

import io
import json
import math
import shutil
import subprocess
import sys
import types
import wave
from pathlib import Path
from typing import Any

import numpy as np
import pytest

from multi_lock_on_system_worker import karaoke, stage15_stt, vocal_isolation
from multi_lock_on_system_worker.ai_draft import build_ai_draft_prompt, run_generate_ai_draft
from multi_lock_on_system_worker.conflict_judge import run_judge_conflicts
from multi_lock_on_system_worker.contact_sheet import (
    ContactSheetArtifact,
    CueSpec,
    STTSnippetSpec,
    SheetEntry,
)
from multi_lock_on_system_worker.karaoke import (
    MMS_BLANK_TOKEN_ID,
    MMS_KARAOKE_JA_REPO,
    MMS_VOCAB,
    QWEN3_FORCED_ALIGNER_REPO,
    QWEN3_TIMESTAMP_TOKEN_ID,
    KaraokeError,
    align_slice_with_mms,
    align_slice_with_qwen3,
    ctc_forced_align_syllables,
    feat_extract_output_length,
    load_mms_aligner_model,
    load_qwen3_aligner_model,
    normalize_mms_romaji,
    run_align_karaoke_syllables,
    split_japanese_morae_for_alignment,
    syllable_to_mms_tokens,
)
from multi_lock_on_system_worker.line_polish import build_polish_line_prompt
from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.memory import mlx_to_numpy_float32
from multi_lock_on_system_worker.prompts import build_variable_batch_prompt
from multi_lock_on_system_worker.protocol import ProtocolError, parse_request_line
from multi_lock_on_system_worker.safety import format_moss_speaker_tag, normalize_speaker_label
from multi_lock_on_system_worker.selective_reextract import run_selective_reextract
from multi_lock_on_system_worker.stage15_stt import normalize_stt_segments
from multi_lock_on_system_worker.stage25_enrich import build_stage25_batch_prompt, run_stage25_enrich
from multi_lock_on_system_worker.stage35_qa import build_stage35_qa_prompt, run_stage35_qa
from multi_lock_on_system_worker.subtitle_translator import build_translate_subtitles_prompt, run_translate_subtitles
from multi_lock_on_system_worker.vocal_isolation import (
    BS_ROFORMER_DEREVERB_ANVUEW_REPO,
    BS_ROFORMER_KARAOKE_ANVUEW_REPO,
    BS_ROFORMER_KARAOKE_BECRUILY_REPO,
    BS_ROFORMER_VIPERX_EP317_REPO,
    MEL_ROFORMER_KIM_VOCAL_2_REPO,
    SUBROFORMER_REPO,
    VocalIsolationError,
    classify_separator_model,
    dry_stem_filename,
    load_mel_roformer_model,
    prepare_karaoke_dry_stem,
    run_vocal_isolation_shootout,
    separate_audio_with_mlx_model,
    write_wav_stereo_pcm16,
)


def _make_stereo_wav(path: Path, *, duration_s: float = 4.0, sample_rate: int = 44_100, freq_l: float = 440.0, freq_r: float = 550.0) -> Path:
    n = int(round(duration_s * sample_rate))
    t = np.arange(n, dtype=np.float32) / float(sample_rate)
    left = 0.35 * np.sin(2.0 * math.pi * freq_l * t)
    right = 0.25 * np.sin(2.0 * math.pi * freq_r * t)
    return write_wav_stereo_pcm16(path, np.stack([left, right], axis=0), sample_rate=sample_rate)


def _make_model_dir(root: Path, repo: str, *, yaml_hop: int | None = None, json_cfg: dict[str, Any] | None = None) -> Path:
    folder = root / "models" / repo.replace("/", "--")
    folder.mkdir(parents=True, exist_ok=True)
    if yaml_hop is not None:
        (folder / "model.yaml").write_text(f"model:\n  stft_hop_length: {yaml_hop}\n", encoding="utf-8")
    if json_cfg is not None:
        (folder / "config.json").write_text(json.dumps(json_cfg), encoding="utf-8")
    return folder


# MARK: - MelRoFormer OLA & Two-Stage Vocal Isolation + SubRoformer Cache


def test_mel_roformer_loader_uses_from_pretrained_and_ola_reclaims_memory(tmp_path: Path) -> None:
    mx = pytest.importorskip("mlx.core")
    mlx_utils = pytest.importorskip("mlx.utils")
    from mlx_audio.sts.models.mel_roformer import MelRoFormer, MelRoFormerConfig

    # Build a tiny real MelRoFormer on disk (config.json + model.safetensors)
    model_dir = tmp_path / "mlx-community--mel-roformer-kim-vocal-2-mlx"
    model_dir.mkdir()
    tiny_cfg = MelRoFormerConfig(
        dim=16,
        depth=1,
        heads=2,
        dim_head=8,
        num_bands=8,
        n_fft=256,
        hop_length=64,
        win_length=256,
        sample_rate=44_100,
        chunk_size=4096,
        num_overlap=2,
    )
    seed = MelRoFormer(tiny_cfg)
    mx.eval(seed.parameters())
    (model_dir / "config.json").write_text(
        json.dumps(
            {
                "dim": 16,
                "depth": 1,
                "heads": 2,
                "dim_head": 8,
                "num_bands": 8,
                "n_fft": 256,
                "hop_length": 64,
                "win_length": 256,
                "sample_rate": 44_100,
                "chunk_size": 4096,
                "num_overlap": 2,
            }
        ),
        encoding="utf-8",
    )
    mx.save_safetensors(str(model_dir / "model.safetensors"), dict(mlx_utils.tree_flatten(seed.parameters())))

    loaded = load_mel_roformer_model(model_dir)
    assert isinstance(loaded, MelRoFormer)

    # Run custom OLA chunking over > 2 chunks and assert per-chunk reclaim + release_accelerator_memory
    t = np.arange(10_000, dtype=np.float32) / 44_100.0
    stereo = np.stack([0.2 * np.sin(2.0 * math.pi * 440.0 * t)] * 2, axis=0).astype(np.float32)
    reclaims = 0
    memory_reports: list[str] = []

    def _count_reclaim() -> None:
        nonlocal reclaims
        reclaims += 1

    separated, _ = separate_audio_with_mlx_model(
        stereo,
        str(model_dir),
        stage_label="karaoke_vocal_isolation",
        reclaim_fn=_count_reclaim,
        on_memory=lambda r: memory_reports.append(r.stage_label),
    )
    assert separated.shape == stereo.shape
    assert np.isfinite(separated).all()
    assert memory_reports == ["karaoke_vocal_isolation"]
    assert reclaims >= 4


def test_two_stage_vocal_isolation_dereverb_cache_and_subroformer_reuse(tmp_path: Path) -> None:
    audio_wav = _make_stereo_wav(tmp_path / "song.wav", duration_s=1.0)
    raw_bytes = audio_wav.read_bytes()
    cache_dir = tmp_path / "Cache" / "ep1" / "stage15" / "vocal_isolated"

    sep_dir = _make_model_dir(tmp_path, BS_ROFORMER_KARAOKE_ANVUEW_REPO, yaml_hop=512)
    der_dir = _make_model_dir(tmp_path, BS_ROFORMER_DEREVERB_ANVUEW_REPO, yaml_hop=512)

    assert classify_separator_model(MEL_ROFORMER_KIM_VOCAL_2_REPO) == "mel_roformer"
    for repo in (
        BS_ROFORMER_KARAOKE_ANVUEW_REPO,
        BS_ROFORMER_KARAOKE_BECRUILY_REPO,
        BS_ROFORMER_DEREVERB_ANVUEW_REPO,
        BS_ROFORMER_VIPERX_EP317_REPO,
    ):
        assert classify_separator_model(repo) == "bs_roformer"
    assert classify_separator_model(SUBROFORMER_REPO) == "subroformer"

    assert dry_stem_filename(MEL_ROFORMER_KIM_VOCAL_2_REPO) == "mel-roformer-kim-vocal-2-mlx.wav"
    assert (
        dry_stem_filename(MEL_ROFORMER_KIM_VOCAL_2_REPO, BS_ROFORMER_DEREVERB_ANVUEW_REPO)
        == "mel-roformer-kim-vocal-2-mlx+dereverb-bs-roformer-mlx.wav"
    )
    assert dry_stem_filename(SUBROFORMER_REPO) == "SubRoformer.wav"

    # Track strict single-model residency across Phase A -> release -> Phase B -> release
    timeline: list[str] = []

    def fake_loader(kind: str, model_dir: Path) -> Any:
        timeline.append(f"load:{kind}:{model_dir.name}")
        gain = 0.6 if "dereverb" not in model_dir.name else 0.8
        model = lambda x: x * gain  # noqa: E731
        model.config = types.SimpleNamespace(chunk_size=16_384, num_overlap=2)
        return model

    res1 = prepare_karaoke_dry_stem(
        audio_wav,
        vocal_isolation_model=str(sep_dir),
        dereverb_model=str(der_dir),
        vocal_cache_dir=cache_dir,
        model_loader=fake_loader,
        on_memory=lambda r: timeline.append(f"release:{r.stage_label}"),
    )
    assert res1.cache_hit is False
    assert res1.phases_run == ("vocal_isolation", "dereverb")
    assert res1.output_wav_path == cache_dir / "karaoke-bs-roformer-mlx+dereverb-bs-roformer-mlx.wav"
    assert res1.output_wav_path.is_file()
    assert (cache_dir / "karaoke-bs-roformer-mlx.wav").is_file()
    assert timeline == [
        f"load:bs_roformer:{sep_dir.name}",
        "release:karaoke_vocal_isolation",
        f"load:bs_roformer:{der_dir.name}",
        "release:karaoke_dereverb",
    ]
    assert audio_wav.read_bytes() == raw_bytes, "source audio must never be modified"

    # Second run hits cache directly with ZERO model loads
    timeline.clear()
    res2 = prepare_karaoke_dry_stem(
        audio_wav,
        vocal_isolation_model=str(sep_dir),
        dereverb_model=str(der_dir),
        vocal_cache_dir=cache_dir,
        model_loader=fake_loader,
    )
    assert res2.cache_hit is True
    assert timeline == []

    # Swift Core ML pre-cached SubRoformer.wav is reused without re-separating
    sub_wav = _make_stereo_wav(cache_dir / "SubRoformer.wav", duration_s=1.0, freq_l=500.0, freq_r=500.0)
    sub_res = prepare_karaoke_dry_stem(
        audio_wav,
        vocal_isolation_model=SUBROFORMER_REPO,
        vocal_cache_dir=cache_dir,
        model_loader=lambda *_a: pytest.fail("must never run a separator when SubRoformer.wav exists"),
    )
    assert sub_res.cache_hit is True
    assert sub_res.used_subroformer_cache is True
    assert sub_res.output_wav_path == sub_wav

    # SubRoformer.wav + optional de-reverb reuses SubRoformer.wav and runs ONLY Phase B
    timeline.clear()
    sub_der = prepare_karaoke_dry_stem(
        audio_wav,
        vocal_isolation_model=SUBROFORMER_REPO,
        dereverb_model=str(der_dir),
        vocal_cache_dir=cache_dir,
        model_loader=fake_loader,
        on_memory=lambda r: timeline.append(f"release:{r.stage_label}"),
    )
    assert sub_der.used_subroformer_cache is True
    assert sub_der.phases_run == ("dereverb",)
    assert sub_der.output_wav_path == cache_dir / "SubRoformer+dereverb-bs-roformer-mlx.wav"
    assert timeline == [f"load:bs_roformer:{der_dir.name}", "release:karaoke_dereverb"]

    # Missing SubRoformer.wav produces a clear structured error
    with pytest.raises(VocalIsolationError, match="SubRoformer.wav was not found"):
        prepare_karaoke_dry_stem(
            audio_wav,
            vocal_isolation_model=SUBROFORMER_REPO,
            vocal_cache_dir=tmp_path / "empty_cache",
        )


# MARK: - MMS-300M Forced Aligner: MLX-Layout Load, CTC Blank 29, Macron/Mora Normalization & Compare


def _tiny_wav2vec_config() -> dict[str, Any]:
    return {
        "model_type": "wav2vec2",
        "vocab_size": 32,
        "hidden_size": 16,
        "num_hidden_layers": 1,
        "num_attention_heads": 2,
        "intermediate_size": 32,
        "conv_dim": [16, 16, 16, 16, 16, 16, 16],
        "conv_stride": [5, 2, 2, 2, 2, 2, 2],
        "conv_kernel": [10, 3, 3, 3, 3, 2, 2],
        "num_feat_extract_layers": 7,
        "num_conv_pos_embeddings": 16,
        "num_conv_pos_embedding_groups": 4,
        "pad_token_id": 29,
        "bos_token_id": 30,
        "eos_token_id": 31,
    }


def test_mms_aligner_loads_mlx_format_without_sanitize_and_pytorch_with_sanitize(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    mx = pytest.importorskip("mlx.core")
    mlx_utils = pytest.importorskip("mlx.utils")
    from mlx_audio.stt.models.mms.mms import Model as MMSModel
    from mlx_audio.stt.models.wav2vec.wav2vec import ModelConfig as Wav2Vec2Config

    cfg_dict = _tiny_wav2vec_config()
    seed = MMSModel(Wav2Vec2Config.from_dict(cfg_dict))
    mx.eval(seed.parameters())
    mlx_weights = dict(mlx_utils.tree_flatten(seed.parameters()))

    # 1. MLX format (__metadata__.format == "mlx"): sanitize() MUST NOT be called!
    mlx_dir = tmp_path / "mms-mlx"
    mlx_dir.mkdir()
    (mlx_dir / "config.json").write_text(json.dumps(cfg_dict), encoding="utf-8")
    (mlx_dir / "vocab.json").write_text(json.dumps(MMS_VOCAB), encoding="utf-8")
    mx.save_safetensors(str(mlx_dir / "model.safetensors"), mlx_weights, metadata={"format": "mlx"})

    sanitize_calls = 0
    orig_sanitize = MMSModel.sanitize

    def _spy_sanitize(self: Any, weights: dict[str, Any]) -> dict[str, Any]:
        nonlocal sanitize_calls
        sanitize_calls += 1
        return orig_sanitize(self, weights)

    monkeypatch.setattr(MMSModel, "sanitize", _spy_sanitize)

    model, vocab, blank_id = load_mms_aligner_model(str(mlx_dir))
    assert sanitize_calls == 0, "sanitize() must NEVER run on format=='mlx' safetensors"
    assert blank_id == 29
    assert vocab["[PAD]"] == 29
    assert vocab["|"] == 0
    assert vocab["'"] == 27

    # Forward pass verifies conv shapes weren't corrupted and 320-sample stride matches feat_extract_output_length
    x = mx.zeros((1, 16_000), dtype=mx.float32)
    logits = model(x)
    mx.eval(logits)
    assert logits.shape == (1, feat_extract_output_length(16_000), 32)
    assert feat_extract_output_length(16_000) == 49

    # 2. PyTorch layout (no format=="mlx", conv weights transposed): sanitize() MUST run and load cleanly!
    pt_dir = tmp_path / "mms-pytorch"
    pt_dir.mkdir()
    (pt_dir / "config.json").write_text(json.dumps(cfg_dict), encoding="utf-8")
    (pt_dir / "vocab.json").write_text(json.dumps(MMS_VOCAB), encoding="utf-8")
    pt_weights = {}
    for k, v in mlx_weights.items():
        if k.endswith(".conv.weight") or k.endswith(".conv.weight_v") or k.endswith(".conv.weight_g"):
            pt_weights[k] = v.swapaxes(1, 2)
        else:
            pt_weights[k] = v
    mx.save_safetensors(str(pt_dir / "model.safetensors"), pt_weights)

    model_pt, _, blank_pt = load_mms_aligner_model(str(pt_dir))
    assert sanitize_calls == 1
    assert blank_pt == 29
    out_pt = model_pt(x)
    mx.eval(out_pt)
    assert out_pt.shape == (1, 49, 32)


def test_mms_normalization_macrons_apostrophe_and_mora_splitting() -> None:
    # Macron folding via NFKD + curly apostrophe preservation matching NextFire normalize_str
    assert normalize_mms_romaji("Tōkyō Shin’ai") == "tokyo shin'ai"
    assert normalize_mms_romaji("Kōkū-ki") == "koku ki"
    assert normalize_mms_romaji("ā ī ū ē ō â û") == "a i u e o a u"

    # Apostrophe token is 27; macrons fold internally without mutating original syllable strings
    assert syllable_to_mms_tokens("shin’ai") == [
        MMS_VOCAB["s"],
        MMS_VOCAB["h"],
        MMS_VOCAB["i"],
        MMS_VOCAB["n"],
        27,
        MMS_VOCAB["a"],
        MMS_VOCAB["i"],
    ]
    assert syllable_to_mms_tokens("tō") == [MMS_VOCAB["t"], MMS_VOCAB["o"]]
    assert syllable_to_mms_tokens("き") == [MMS_VOCAB["k"], MMS_VOCAB["i"]]
    assert syllable_to_mms_tokens("っ") == []
    assert syllable_to_mms_tokens("♪") == []

    # Japanese mora auto-splitter (splitMorae=True vs False)
    morae = split_japanese_morae_for_alignment("きみの こえ", split_morae=True)
    assert morae == ["き", "み", "の", "こ", "え"]
    words = split_japanese_morae_for_alignment("きみの こえ", split_morae=False)
    assert words == ["きみ", "の", "こえ"]


def _synthetic_ctc_log_probs(
    num_frames: int,
    schedule: list[tuple[int, int, int]],
    *,
    peak_logit: float = 8.0,
    blank_logit: float = 7.0,
    pipe_noise: float = 2.0,
) -> np.ndarray:
    """Builds [T, 32] log-probs with `[PAD]=29` as blank and decoy energy on `0='|'` to prove blank==29."""
    logits = np.full((num_frames, 32), -4.0, dtype=np.float64)
    logits[:, MMS_BLANK_TOKEN_ID] = blank_logit
    # Put decoy probability on token 0 ("|") so any buggy blank=0 decoder would fail!
    logits[:, 0] = pipe_noise
    for f0, f1, tok in schedule:
        logits[f0:f1, MMS_BLANK_TOKEN_ID] = -3.0
        logits[f0:f1, tok] = peak_logit
    shifted = logits - np.max(logits, axis=-1, keepdims=True)
    return shifted - np.log(np.sum(np.exp(shifted), axis=-1, keepdims=True))


def test_ctc_forced_align_uses_blank_29_preserves_macrons_and_handles_empty_syllables() -> None:
    syllables = ["tō", "kyō", "♪", "shin’ai"]
    token_lists = [syllable_to_mms_tokens(s) for s in syllables]
    # Schedule: "to" frames 10..20, "kyo" frames 30..45, "shin'ai" frames 60..95 (50 Hz => 20 ms/frame)
    schedule = [
        (10, 15, MMS_VOCAB["t"]),
        (15, 20, MMS_VOCAB["o"]),
        (30, 35, MMS_VOCAB["k"]),
        (35, 40, MMS_VOCAB["y"]),
        (40, 45, MMS_VOCAB["o"]),
        (60, 65, MMS_VOCAB["s"]),
        (65, 70, MMS_VOCAB["h"]),
        (70, 75, MMS_VOCAB["i"]),
        (75, 80, MMS_VOCAB["n"]),
        (80, 85, 27),
        (85, 90, MMS_VOCAB["a"]),
        (90, 95, MMS_VOCAB["i"]),
    ]
    lp = _synthetic_ctc_log_probs(120, schedule)
    spans, warnings = ctc_forced_align_syllables(
        lp,
        syllables,
        token_lists,
        slice_start_seconds=10.0,
        line_start_seconds=10.0,
        line_end_seconds=13.0,
        blank_id=MMS_BLANK_TOKEN_ID,
    )
    assert not warnings
    # Exact verbatim syllable text preserved (macrons & curly apostrophe untouched!)
    assert [s["text"] for s in spans] == syllables
    assert [s["index"] for s in spans] == [0, 1, 2, 3]
    # Exact 20 ms frame mapping
    assert spans[0]["startSeconds"] == pytest.approx(10.20, abs=0.025)
    assert spans[0]["endSeconds"] == pytest.approx(10.40, abs=0.025)
    assert spans[1]["startSeconds"] == pytest.approx(10.60, abs=0.025)
    assert spans[1]["endSeconds"] == pytest.approx(10.90, abs=0.025)
    # Punctuation-only syllable repeats previous end with confidence 0.0
    assert spans[2]["startSeconds"] == spans[1]["endSeconds"]
    assert spans[2]["endSeconds"] == spans[1]["endSeconds"]
    assert spans[2]["confidence"] == 0.0
    assert spans[3]["startSeconds"] == pytest.approx(11.20, abs=0.025)
    assert spans[3]["endSeconds"] == pytest.approx(11.90, abs=0.025)
    assert spans[0]["confidence"] > 0.9 and spans[3]["confidence"] > 0.9


def test_mms_raw_default_and_compare_raw_and_dry_loads_aligner_once(tmp_path: Path) -> None:
    audio_wav = _make_stereo_wav(tmp_path / "song.wav", duration_s=5.0)
    cache_dir = tmp_path / "Cache" / "ep1" / "stage15" / "vocal_isolated"
    sep_dir = _make_model_dir(tmp_path, MEL_ROFORMER_KIM_VOCAL_2_REPO, json_cfg={})

    # 1. Default raw mix: 0 separator loads, 1 aligner load
    sep_loads = 0
    aligner_loads = 0
    reclaims = 0
    releases: list[str] = []

    def _sep_loader(kind: str, model_dir: Path) -> Any:
        nonlocal sep_loads
        sep_loads += 1
        fn = lambda x: x * 0.5  # noqa: E731
        fn.config = types.SimpleNamespace(chunk_size=65_536, num_overlap=2)
        return fn

    def _mms_loader(family: str, model_spec: str) -> Any:
        nonlocal aligner_loads
        aligner_loads += 1
        assert family == "mms"

        def fake_mms(batch_in: Any) -> np.ndarray:
            arr = np.asarray(batch_in, dtype=np.float32)
            # Distinguish dry vs raw by signal amplitude before norm: use deterministic schedule
            # Notice dry stem has lower peak than raw mix, or test via call count (call 1=raw, call 2=dry)
            fake_mms.calls += 1
            t_frames = max(60, arr.shape[1] // 320)
            # Raw pass gets modest confidence; dry pass gets high confidence
            peak = 2.0 if fake_mms.calls == 1 else 9.0
            schedule = [
                (10, 20, MMS_VOCAB["k"]),
                (20, 30, MMS_VOCAB["i"]),
                (35, 45, MMS_VOCAB["m"]),
                (45, 55, MMS_VOCAB["i"]),
            ]
            lp = _synthetic_ctc_log_probs(t_frames, schedule, peak_logit=peak, blank_logit=4.0)
            return lp[None, :, :].astype(np.float32)

        fake_mms.calls = 0
        return fake_mms, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID

    raw_only = run_align_karaoke_syllables(
        {
            "audioPath": str(audio_wav),
            "startMs": 1_000,
            "endMs": 3_000,
            "text": "kimi",
            "syllables": ["ki", "mi"],
            "model": MMS_KARAOKE_JA_REPO,
            "language": "ja",
        },
        separator_loader=_sep_loader,
        aligner_loader=_mms_loader,
        on_memory=lambda r: releases.append(r.stage_label),
    )
    assert sep_loads == 0
    assert aligner_loads == 1
    assert raw_only["selectedSource"] == "raw"
    assert [s["text"] for s in raw_only["syllables"]] == ["ki", "mi"]
    assert releases == ["karaoke_forced_align"]

    # 2. compareRawAndDry=True: separator runs & unloads BEFORE aligner loads ONCE for BOTH passes!
    aligner_loads = 0
    releases.clear()

    def _count_reclaim() -> None:
        nonlocal reclaims
        reclaims += 1

    compared = run_align_karaoke_syllables(
        {
            "audioPath": str(audio_wav),
            "startMs": 1_000,
            "endMs": 3_000,
            "text": "kimi",
            "syllables": ["ki", "mi"],
            "model": MMS_KARAOKE_JA_REPO,
            "vocalIsolationModel": str(sep_dir),
            "compareRawAndDry": True,
            "vocalCacheDir": str(cache_dir),
        },
        separator_loader=_sep_loader,
        aligner_loader=_mms_loader,
        reclaim_fn=_count_reclaim,
        on_memory=lambda r: releases.append(r.stage_label),
    )
    assert sep_loads == 1
    assert aligner_loads == 1, "compareRawAndDry must align BOTH raw and dry in a SINGLE aligner load"
    assert compared["selectedSource"] == "dry"
    assert compared["dryConfidence"] > compared["rawConfidence"]
    assert releases == ["karaoke_vocal_isolation", "karaoke_forced_align"]
    assert reclaims >= 3

    # 3. Near-tie (< 0.02 confidence delta): MMS-300M favors raw mix; Qwen3 favors dry stem
    def _tied_mms_loader(_family: str, _spec: str) -> Any:
        def fake_tied(batch_in: Any) -> np.ndarray:
            arr = np.asarray(batch_in, dtype=np.float32)
            t_frames = max(60, arr.shape[1] // 320)
            schedule = [
                (10, 20, MMS_VOCAB["k"]),
                (20, 30, MMS_VOCAB["i"]),
                (35, 45, MMS_VOCAB["m"]),
                (45, 55, MMS_VOCAB["i"]),
            ]
            lp = _synthetic_ctc_log_probs(t_frames, schedule, peak_logit=8.0, blank_logit=5.0)
            return lp[None, :, :].astype(np.float32)

        return fake_tied, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID

    tied_mms = run_align_karaoke_syllables(
        {
            "audioPath": str(audio_wav),
            "startMs": 1_000,
            "endMs": 3_000,
            "text": "kimi",
            "syllables": ["ki", "mi"],
            "model": MMS_KARAOKE_JA_REPO,
            "vocalIsolationModel": str(sep_dir),
            "compareRawAndDry": True,
            "vocalCacheDir": str(cache_dir),
        },
        separator_loader=_sep_loader,
        aligner_loader=_tied_mms_loader,
    )
    assert tied_mms["selectedSource"] == "raw"

    tied_qwen = run_align_karaoke_syllables(
        {
            "audioPath": str(audio_wav),
            "startMs": 1_000,
            "endMs": 3_000,
            "text": "kimi",
            "syllables": ["ki", "mi"],
            "model": QWEN3_FORCED_ALIGNER_REPO,
            "vocalIsolationModel": str(sep_dir),
            "compareRawAndDry": True,
            "vocalCacheDir": str(cache_dir),
        },
        separator_loader=_sep_loader,
        aligner_loader=lambda _f, _s: _FakeQwen3Aligner([10, 15, 16, 22], peak_logit=9.0),
    )
    assert tied_qwen["selectedSource"] == "dry"


# MARK: - Qwen3-ForcedAligner Direct Forward Pass (Zero nagisa / soynlp)


class _FakeQwen3Tokenizer:
    """Minimal tokenizer assigning `151705` to `<timestamp>` without external tokenizers."""

    def encode(self, text: str, return_tensors: str = "np", add_special_tokens: bool = False) -> np.ndarray:
        assert add_special_tokens is False
        tokens: list[int] = []
        i = 0
        while i < len(text):
            if text.startswith("<|audio_start|>", i):
                tokens.append(151669)
                i += len("<|audio_start|>")
            elif text.startswith("<|audio_pad|>", i):
                tokens.append(151676)
                i += len("<|audio_pad|>")
            elif text.startswith("<|audio_end|>", i):
                tokens.append(151670)
                i += len("<|audio_end|>")
            elif text.startswith("<timestamp>", i):
                tokens.append(QWEN3_TIMESTAMP_TOKEN_ID)
                i += len("<timestamp>")
            else:
                tokens.append(100 + (ord(text[i]) % 1000))
                i += 1
        return np.asarray([tokens], dtype=np.int64)


class _FakeQwen3Aligner:
    def __init__(self, target_classes: list[int], peak_logit: float = 10.0) -> None:
        self.config = types.SimpleNamespace(
            timestamp_token_id=QWEN3_TIMESTAMP_TOKEN_ID,
            timestamp_segment_time=80.0,
            classify_num=200,
        )
        self._tokenizer = _FakeQwen3Tokenizer()
        self.aligner_processor = types.SimpleNamespace(
            encode_timestamp=self._forbid_encode_timestamp,
            fix_timestamp=lambda arr: karaoke._fix_monotonic_timestamps(arr),
        )
        self._target_classes = target_classes
        self._peak_logit = peak_logit
        self.forward_calls = 0

    @staticmethod
    def _forbid_encode_timestamp(*_a: Any, **_kw: Any) -> Any:
        raise AssertionError("ForceAlignProcessor.encode_timestamp() must NEVER be called!")

    def generate(self, *_a: Any, **_kw: Any) -> Any:
        raise AssertionError("Qwen3 model.generate() must NEVER be called (triggers nagisa/soynlp)!")

    def _preprocess_audio(self, audio_np: np.ndarray) -> tuple[np.ndarray, np.ndarray, int]:
        assert audio_np.ndim == 1
        return np.zeros((1, 128, 10), dtype=np.float32), np.ones((1, 10), dtype=np.int32), 4

    def __call__(self, input_ids: Any, input_features: Any = None, feature_attention_mask: Any = None) -> np.ndarray:
        self.forward_calls += 1
        ids = np.asarray(input_ids, dtype=np.int64)
        seq_len = ids.shape[1]
        logits = np.zeros((1, seq_len, 200), dtype=np.float32)
        ts_positions = np.where(ids[0] == QWEN3_TIMESTAMP_TOKEN_ID)[0]
        assert len(ts_positions) == len(self._target_classes)
        for pos, cls_idx in zip(ts_positions, self._target_classes):
            logits[0, pos, cls_idx] = self._peak_logit
        return logits


def test_qwen3_forced_aligner_direct_forward_bypasses_nagisa_soynlp_and_extracts_confidence(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # Explicitly block nagisa and soynlp in sys.modules to guarantee zero import attempts
    monkeypatch.setitem(sys.modules, "nagisa", None)
    monkeypatch.setitem(sys.modules, "soynlp", None)

    # Include a slight non-monotonic glitch (class 20 -> 18) to verify fix_timestamp repair!
    # 3 syllables ("君", "の", "声") => 6 timestamp boundaries (in 80 ms classes)
    model = _FakeQwen3Aligner([10, 14, 15, 22, 19, 30], peak_logit=10.0)
    spans, warnings = align_slice_with_qwen3(
        model,
        np.zeros(32_000, dtype=np.float32),
        ["君", "の", "声"],
        slice_start_seconds=5.0,
        line_start_seconds=5.0,
        line_end_seconds=9.0,
    )
    assert not warnings
    assert model.forward_calls == 1
    assert [s["text"] for s in spans] == ["君", "の", "声"]
    # Monotonic after fix_timestamp repair
    starts = [s["startSeconds"] for s in spans]
    ends = [s["endSeconds"] for s in spans]
    assert starts == sorted(starts)
    assert all(e >= s for s, e in zip(starts, ends))
    # Softmax boundary confidence extracted cleanly (~0.99 for peak_logit=10 over 200 classes)
    assert all(0.9 < s["confidence"] <= 1.0 for s in spans)


def test_qwen3_loader_wraps_tokenizer_in_without_repository_code(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    model_dir = _make_model_dir(tmp_path, QWEN3_FORCED_ALIGNER_REPO, json_cfg={})
    seen_options: list[dict[str, Any]] = []

    from transformers import AutoTokenizer

    def fake_from_pretrained(*args: Any, **kwargs: Any) -> str:
        seen_options.append(dict(kwargs))
        return "tok"

    monkeypatch.setattr(AutoTokenizer, "from_pretrained", staticmethod(fake_from_pretrained))

    def fake_stt_load(folder: Path, *, strict: bool = True) -> Any:
        assert folder == model_dir and strict is True
        # Simulate ForcedAlignerModel.post_load_hook passing trust_remote_code=True
        AutoTokenizer.from_pretrained(str(folder), trust_remote_code=True)
        return "qwen3_model"

    fake_stt_mod = types.ModuleType("mlx_audio.stt")
    fake_stt_mod.load = fake_stt_load
    monkeypatch.setitem(sys.modules, "mlx_audio.stt", fake_stt_mod)

    loaded = load_qwen3_aligner_model(str(model_dir))
    assert loaded == "qwen3_model"
    assert seen_options == [{"trust_remote_code": False, "local_files_only": True}]


def test_ndjson_align_karaoke_syllables_round_trip(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    audio_wav = _make_stereo_wav(tmp_path / "op.wav", duration_s=4.0)
    fake_qwen = _FakeQwen3Aligner([10, 14, 15, 20], peak_logit=9.0)
    monkeypatch.setattr(karaoke, "load_qwen3_aligner_model", lambda _spec: fake_qwen)

    req_line = json.dumps(
        {
            "protocolVersion": 1,
            "requestID": "req-ksyl-1",
            "command": "align_karaoke_syllables",
            "alignKaraokeSyllables": {
                "audioPath": str(audio_wav),
                "startMs": 500,
                "endMs": 3_500,
                "text": "hello world",
                "syllables": ["hello", "world"],
                "model": QWEN3_FORCED_ALIGNER_REPO,
                "language": "en",
            },
        }
    )
    req = parse_request_line(req_line)
    out = io.StringIO()
    terminal = handle_request(req, out_stream=out)
    assert terminal["kind"] == "result"
    res = terminal["karaokeSyllablesResult"]
    assert res["model"] == QWEN3_FORCED_ALIGNER_REPO
    assert [s["text"] for s in res["syllables"]] == ["hello", "world"]
    assert all(s["confidence"] > 0.9 for s in res["syllables"])

    # Protocol validation rejects invalid endMs <= startMs
    bad_line = json.dumps(
        {
            "protocolVersion": 1,
            "requestID": "req-ksyl-bad",
            "command": "align_karaoke_syllables",
            "alignKaraokeSyllables": {"audioPath": str(audio_wav), "startMs": 2000, "endMs": 1000},
        }
    )
    with pytest.raises(ProtocolError, match="endMs > startMs"):
        parse_request_line(bad_line)


# MARK: - 30-Second Vocal Separation Shootout


def test_30s_vocal_shootout_sequential_residency_metrics_and_ndjson_roundtrip(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    # 6 s clip with shootout window [1000, 4000] ms (fast in pytest while exercising exact windowing)
    audio_wav = _make_stereo_wav(tmp_path / "full_song.wav", duration_s=6.0)
    out_dir = tmp_path / "shootout"
    cache_dir = tmp_path / "Cache" / "ep1" / "stage15" / "vocal_isolated"
    sub_wav = _make_stereo_wav(cache_dir / "SubRoformer.wav", duration_s=6.0, freq_l=440.0, freq_r=440.0)

    mel_dir = _make_model_dir(tmp_path, MEL_ROFORMER_KIM_VOCAL_2_REPO, json_cfg={})
    bs_dir = _make_model_dir(tmp_path, BS_ROFORMER_KARAOKE_ANVUEW_REPO, yaml_hop=512)
    der_dir = _make_model_dir(tmp_path, BS_ROFORMER_DEREVERB_ANVUEW_REPO, yaml_hop=512)

    active_models = 0
    max_concurrent = 0
    release_events: list[str] = []

    orig_release = vocal_isolation.release_accelerator_memory

    def spy_release(stage_label: str = "") -> Any:
        nonlocal active_models
        active_models = 0
        release_events.append(stage_label)
        return orig_release(stage_label)

    monkeypatch.setattr(vocal_isolation, "release_accelerator_memory", spy_release)

    def fake_loader(kind: str, model_dir: Path) -> Any:
        nonlocal active_models, max_concurrent
        active_models += 1
        max_concurrent = max(max_concurrent, active_models)
        gain = 0.7 if kind == "mel_roformer" else 0.5
        fn = lambda x: x * gain  # noqa: E731
        fn.config = types.SimpleNamespace(chunk_size=32_768, num_overlap=2)
        return fn

    result = run_vocal_isolation_shootout(
        {
            "audioPath": str(audio_wav),
            "startMs": 1_000,
            "durationMs": 3_000,
            "outputDir": str(out_dir),
            "vocalCacheDir": str(cache_dir),
            "models": [
                {"id": "kim2", "model": str(mel_dir)},
                {"id": "anvuew-dry", "model": str(bs_dir), "dereverbModel": str(der_dir)},
                {"id": "subroformer", "model": SUBROFORMER_REPO},
                {"id": "missing-model", "model": "/nonexistent/model/path"},
            ],
        },
        model_loader=fake_loader,
    )

    assert max_concurrent == 1, "single-model residency violated during shootout!"
    assert Path(result["rawClipPath"]).is_file()
    assert result["sampleRate"] == 44_100
    assert result["windowStartMs"] == 1_000
    assert result["durationSeconds"] == pytest.approx(3.0, abs=0.05)

    entries = {e["id"]: e for e in result["entries"]}
    assert entries["kim2"]["status"] == "ok"
    assert Path(entries["kim2"]["dryClipPath"]).is_file()
    assert entries["kim2"]["dryRms"] > 0.0 and entries["kim2"]["residualRms"] > 0.0
    assert entries["kim2"]["vocalRetentionRatio"] == pytest.approx(0.7, abs=0.02)
    assert math.isfinite(entries["kim2"]["dryToResidualSnrDb"])
    assert entries["kim2"]["peakRssBytes"] > 0
    assert entries["kim2"]["elapsedSeconds"] >= 0.0

    assert entries["anvuew-dry"]["status"] == "ok"
    # Two-stage (0.5 * 0.5 = 0.25 gain) ran sequentially with memory release between separator and dereverb
    assert entries["anvuew-dry"]["vocalRetentionRatio"] == pytest.approx(0.25, abs=0.02)
    assert entries["subroformer"]["status"] == "ok"
    assert entries["subroformer"]["usedSubRoformerCache"] is True
    assert sub_wav.is_file()
    assert entries["missing-model"]["status"] == "error"
    assert "not on this Mac" in entries["missing-model"]["error"]
    assert len(release_events) >= 5

    # NDJSON dispatch round-trip via main.handle_request
    monkeypatch.setattr(vocal_isolation, "load_mel_roformer_model", lambda d: fake_loader("mel_roformer", d))
    req_line = json.dumps(
        {
            "protocolVersion": 1,
            "requestID": "req-shootout-1",
            "command": "vocal_isolation_shootout",
            "vocalIsolationShootout": {
                "audioPath": str(audio_wav),
                "startMs": 0,
                "durationMs": 1_000,
                "outputDir": str(tmp_path / "shootout_ndjson"),
                "models": [str(mel_dir)],
            },
        }
    )
    req = parse_request_line(req_line)
    buf = io.StringIO()
    terminal = handle_request(req, out_stream=buf)
    assert terminal["kind"] == "result"
    assert terminal["vocalIsolationShootoutResult"]["entries"][0]["status"] == "ok"


# MARK: - Stage 3 [Sxx] MOSS Speaker Tag Injection & Preservation


def test_stage3_moss_speaker_tag_normalization_and_pipeline_injection(tmp_path: Path) -> None:
    # Helper normalization & canonical [Sxx] formatting
    assert normalize_speaker_label("[[S01]]") == "S01"
    assert normalize_speaker_label("[S02]") == "S02"
    assert normalize_speaker_label("S01 / S02") == "S01 / S02"
    assert format_moss_speaker_tag("S01") == "[S01]"
    assert format_moss_speaker_tag("[[S01]]") == "[S01]"
    assert format_moss_speaker_tag("S01 / S02") == "[S01] / [S02]"
    assert format_moss_speaker_tag("Setsuna") == "Setsuna"

    # Stage 1.5 normalizes bracketed MOSS labels cleanly
    s15 = normalize_stt_segments(
        [{"startMs": 1000, "endMs": 2500, "text": "目標を確認した！", "speakerLabel": "[[S01]]"}]
    )
    assert s15[0]["speakerLabel"] == "S01"

    # Stage 2 contact sheet & prompt inject [S01] into ALIGNED AUDIO STT CONTEXT
    snippet = STTSnippetSpec.from_dict(s15[0])
    assert snippet.speaker_label == "S01"
    artifact = ContactSheetArtifact(
        batch_index=0,
        sheet_path="/tmp/sheet.png",
        width=640,
        height=120,
        entries=[
            SheetEntry(
                sheet_label="#001",
                cue=CueSpec(id="c1", index=1, start_ms=1000, end_ms=2500, zone="bottom", crop_path="/tmp/c1.png"),
                crop_box=(0, 0, 100, 40),
            )
        ],
        id_map={"#001": "c1"},
        aligned_stt=[snippet],
    )
    s2_prompt = build_variable_batch_prompt(artifact)
    assert "[S01] 目標を確認した!" in s2_prompt

    # Stage 2.5 prompt injects [S01] speaker tags and preserves speakerLabel in output + enrich.json
    s25_prompts: list[str] = []
    s25_res = run_stage25_enrich(
        {
            "jobID": "job-sxx-25",
            "sourceLanguage": "jpn",
            "romanizerEngine": "deterministic",
            "translatorEngine": "cloudLLM",
            "translatorModel": "gemini-helium",
            "segments": [
                {"id": "s1", "startMs": 1000, "endMs": 2500, "language": "jpn", "text": "行くぞ！", "speakerLabel": "[[S01]]"},
                {"id": "s2", "startMs": 2600, "endMs": 4000, "language": "jpn", "text": "了解！", "speakerLabel": "S02"},
            ],
            "outputDir": str(tmp_path / "stage25"),
        },
        llm_call=lambda prompt, _e, _m: s25_prompts.append(prompt)
        or json.dumps({"segments": [{"id": "1", "en": "Let's go!"}, {"id": "2", "en": "Roger!"}]}),
    )
    assert '"speaker": "[S01]"' in s25_prompts[0]
    assert '"speaker": "[S02]"' in s25_prompts[0]
    assert [s["speakerLabel"] for s in s25_res["segments"]] == ["S01", "S02"]

    # Stage 3.5 QA prompt injects SPEAKER=[S01] and preserves speakerLabel in suggestions & qa.json
    s35_prompts: list[str] = []
    s35_res = run_stage35_qa(
        {
            "jobID": "job-sxx-35",
            "sourceLanguage": "jpn",
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "cues": [
                {
                    "id": "c1",
                    "index": 1,
                    "startMs": 1000,
                    "endMs": 2500,
                    "ocrText": "Don't pull my leg.",
                    "sttOriginal": "足を引っ張るな。",
                    "speakerLabel": "[[S01]]",
                },
                {
                    "id": "c2",
                    "index": 2,
                    "startMs": 3000,
                    "endMs": 4500,
                    "ocrText": "Roger that.",
                    "sttOriginal": "了解。",
                },
            ],
            "outputDir": str(tmp_path / "stage35"),
        },
        llm_call=lambda prompt, _e, _m, _t: s35_prompts.append(prompt)
        or json.dumps(
            {
                "suggestions": [
                    {"cue_id": "c1", "suggested_revision": "Don't hold me back.", "rationale": "Idiom fix."},
                    {"cue_id": "c2", "suggested_revision": "Understood.", "rationale": "Register check."},
                ]
            }
        ),
    )
    assert "SPEAKER=[S01]" in s35_prompts[0]
    assert "SPEAKER CONSISTENCY" in s35_prompts[0]
    by_cid = {s["cueID"]: s for s in s35_res["suggestions"]}
    assert by_cid["c1"]["speakerLabel"] == "S01"
    assert "speakerLabel" not in by_cid["c2"], "speaker-less cues keep original schema cleanly"

    # Selective re-run QA slice forwards and preserves Stage 3.5 [Sxx] speaker tags
    re_qa = run_selective_reextract(
        {
            "jobID": "job-sxx-re",
            "operation": "re_run_qa_slice",
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "outputDir": str(tmp_path / "reextract"),
            "qaCues": [
                {
                    "id": "c9",
                    "index": 9,
                    "startMs": 1000,
                    "endMs": 2500,
                    "ocrText": "Bad line.",
                    "sttOriginal": "違う。",
                    "speakerLabel": "S03",
                }
            ],
            "mockBatchResponses": [
                json.dumps({"suggestions": [{"cue_id": "c9", "suggested_revision": "No, that's wrong.", "rationale": "Fix."}]})
            ],
        }
    )
    assert re_qa["qaSuggestions"][0]["speakerLabel"] == "S03"

    # AI Draft, Subtitle Translator, Line Polish & Conflict Judge inject canonical [Sxx] tags
    draft_prompts: list[str] = []
    draft_res = run_generate_ai_draft(
        {
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "cues": [{"id": "d1", "index": 1, "startMs": 0, "endMs": 1500, "text": "行くぞ", "speakerLabel": "[S01]"}],
        },
        llm_call=lambda p, _e, _m: draft_prompts.append(p)
        or json.dumps({"cues": [{"id": "d1", "englishText": "Let's go", "romajiText": "Iku zo", "confidence": "high"}]}),
    )
    assert '"speaker": "[S01]"' in draft_prompts[0]
    assert draft_res["cues"][0]["speakerLabel"] == "S01"

    tr_prompts: list[str] = []
    tr_res = run_translate_subtitles(
        {
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "outputDir": str(tmp_path / "tr"),
            "cues": [{"id": "t1", "index": 1, "startMs": 0, "endMs": 1500, "text": "Hola", "speakerLabel": "S02"}],
        },
        llm_call=lambda p, _e, _m: tr_prompts.append(p)
        or json.dumps({"cues": [{"id": "t1", "translatedText": "Hello", "divergenceFlags": []}]}),
    )
    assert '"speaker": "[S02]"' in tr_prompts[0]
    assert tr_res["cues"][0]["speakerLabel"] == "S02"

    polish_prompt = build_polish_line_prompt({"currentMasterText": "Go now.", "speakerLabel": "S01"})
    assert "- Speaker Label: [S01]" in polish_prompt

    judge_prompts: list[str] = []
    run_judge_conflicts(
        {
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "rows": [
                {
                    "rowID": "r1",
                    "status": "major_diff",
                    "originalCC": "行くぞ",
                    "speakerLabel": "S01",
                    "candidates": [{"track": 1, "text": "Let's go."}, {"track": 2, "text": "Stop."}],
                }
            ],
        },
        llm_call=lambda p, _e, _m: judge_prompts.append(p)
        or json.dumps({"verdicts": [{"row_id": "r1", "recommended_track": 1, "confidence": "high", "mistranslation_tracks": [2], "rationale": "Matches iku zo."}]}),
    )
    assert '"speaker": "[S01]"' in judge_prompts[0]


# MARK: - 20n-QA4 True Variable Per-Syllable Alignment & Zero Silent Uniform Fallback


def test_qa4_romaji_to_hiragana_and_qwen3_japanese_romaji_alignment() -> None:
    assert karaoke.romaji_syllable_to_hiragana("sora") == "そら"
    assert karaoke.romaji_syllable_to_hiragana("shi") == "し"
    assert karaoke.romaji_syllable_to_hiragana("tsu") == "つ"
    assert karaoke.romaji_syllable_to_hiragana("kya") == "きゃ"
    assert karaoke.romaji_syllable_to_hiragana("matte") == "まって"
    assert karaoke.romaji_syllable_to_hiragana("matchi") == "まっち"
    assert karaoke.romaji_syllable_to_hiragana("shin'ai") == "しんあい"
    assert karaoke.romaji_syllable_to_hiragana("tōkyō") == "とうきょう"
    assert karaoke.romaji_syllable_to_hiragana("hello") == "hello"

    # Capture exact prompt text fed into Qwen3-ForcedAligner for Japanese Romaji syllables
    seen_texts: list[str] = []

    class _CapturingTokenizer(_FakeQwen3Tokenizer):
        def encode(self, text: str, return_tensors: str = "np", add_special_tokens: bool = False) -> np.ndarray:
            seen_texts.append(text)
            return super().encode(text, return_tensors=return_tensors, add_special_tokens=add_special_tokens)

    # Non-uniform syllable grid (80 ms classes):
    # "so" = 2..4 (160 ms), "ra" = 4..6 (160 ms), "ni" = 10..26 (1280 ms held note + rest!), "to" = 26..29 (240 ms)
    model = _FakeQwen3Aligner([2, 4, 4, 6, 10, 26, 26, 29], peak_logit=10.0)
    model._tokenizer = _CapturingTokenizer()

    spans, warnings = align_slice_with_qwen3(
        model,
        np.zeros(64_000, dtype=np.float32),
        ["so", "ra", "ni", "to"],
        slice_start_seconds=10.0,
        line_start_seconds=10.0,
        line_end_seconds=13.0,
        language="ja",
    )
    assert not warnings
    # Internal aligner prompt received native Hiragana targets instead of raw split Romaji!
    assert len(seen_texts) == 1
    assert "そ<timestamp><timestamp>ら<timestamp><timestamp>に<timestamp><timestamp>と" in seen_texts[0]
    # Returned display text stays verbatim Romaji, with genuinely variable durations (NOT constant rate!)
    assert [s["text"] for s in spans] == ["so", "ra", "ni", "to"]
    durations = [round(s["endSeconds"] - s["startSeconds"], 3) for s in spans]
    assert durations == [0.16, 0.16, 1.28, 0.24]
    assert durations[2] > durations[0] * 5.0, "Held syllable must be much longer than rapid cluster"


def test_qa4_ctc_aligner_refuses_silent_uniform_fallback_and_missing_model_fails_loudly(tmp_path: Path) -> None:
    # 1. Zero alignable characters raises KaraokeError (never silently fabricates uniform timing!)
    lp = _synthetic_ctc_log_probs(60, [(5, 10, MMS_VOCAB["a"])])
    with pytest.raises(karaoke.KaraokeError, match="no alignable Romaji"):
        ctc_forced_align_syllables(
            lp,
            ["♪", "…"],
            [[], []],
            slice_start_seconds=0.0,
            line_start_seconds=0.0,
            line_end_seconds=2.0,
            blank_id=MMS_BLANK_TOKEN_ID,
        )

    # 2. Audio slice too short for target tokens raises KaraokeError (never silently distributes uniformly!)
    short_lp = _synthetic_ctc_log_probs(3, [(0, 1, MMS_VOCAB["k"])])
    with pytest.raises(karaoke.KaraokeError, match="too short"):
        ctc_forced_align_syllables(
            short_lp,
            ["so", "ra", "ni", "hi", "bi", "ku"],
            [syllable_to_mms_tokens(s) for s in ["so", "ra", "ni", "hi", "bi", "ku"]],
            slice_start_seconds=0.0,
            line_start_seconds=0.0,
            line_end_seconds=2.0,
            blank_id=MMS_BLANK_TOKEN_ID,
        )

    # 3. Missing aligner model on disk fails loudly instead of falling back silently
    audio_wav = _make_stereo_wav(tmp_path / "song.wav", duration_s=3.0)
    with pytest.raises(karaoke.KaraokeError, match="Download it in Settings > Dependencies"):
        run_align_karaoke_syllables(
            {
                "audioPath": str(audio_wav),
                "startMs": 500,
                "endMs": 2_500,
                "text": "sora ni",
                "syllables": ["so", "ra", "ni"],
                "model": str(tmp_path / "nonexistent-aligner-model"),
                "language": "ja",
            }
        )


def test_qa5_missing_separator_falls_back_to_raw_mix(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    audio_wav = _make_stereo_wav(tmp_path / "song.wav", duration_s=3.0)
    missing_sep = "mobiusNT/karaoke-bs-roformer-mlx"
    empty_models = tmp_path / "empty-models"
    empty_models.mkdir(parents=True, exist_ok=True)
    monkeypatch.setenv("MLOS_MODELS_DIR", str(empty_models))
    monkeypatch.setenv("HF_HUB_CACHE", str(empty_models))
    monkeypatch.setenv("HF_HOME", str(empty_models))

    def fake_mms(batch_in: Any) -> np.ndarray:
        arr = np.asarray(batch_in, dtype=np.float32)
        t_frames = max(60, arr.shape[1] // 320)
        schedule = [
            (10, 20, MMS_VOCAB["s"]),
            (20, 30, MMS_VOCAB["o"]),
            (35, 45, MMS_VOCAB["r"]),
            (45, 55, MMS_VOCAB["a"]),
        ]
        return _synthetic_ctc_log_probs(t_frames, schedule, peak_logit=8.0, blank_logit=4.0)[None, :, :].astype(np.float32)

    fallback_res = run_align_karaoke_syllables(
        {
            "audioPath": str(audio_wav),
            "startMs": 500,
            "endMs": 2_500,
            "text": "so ra",
            "syllables": ["so", "ra"],
            "model": MMS_KARAOKE_JA_REPO,
            "language": "ja",
            "vocalIsolationModel": missing_sep,
        },
        aligner_loader=lambda _fam, _spec: (fake_mms, dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID),
        reclaim_fn=lambda: None,
    )
    assert fallback_res["selectedSource"] == "raw"
    assert [s["text"] for s in fallback_res["syllables"]] == ["so", "ra"]
    assert any(missing_sep in w for w in fallback_res["warnings"])


# MARK: - 21e (S-169) Shared MLX bfloat16-to-NumPy float32 Conversion


def test_mlx_to_numpy_float32_helper_casts_bfloat16_before_numpy(monkeypatch: pytest.MonkeyPatch) -> None:
    """Deterministic unit check of the cast-and-eval contract (independent of Metal)."""
    # Plain NumPy and Python sequence inputs pass through cleanly as float32
    f64 = mlx_to_numpy_float32(np.array([1.25, -2.5], dtype=np.float64))
    assert f64.dtype == np.float32 and np.allclose(f64, [1.25, -2.5])
    seq = mlx_to_numpy_float32([3, 4])
    assert seq.dtype == np.float32 and np.allclose(seq, [3.0, 4.0])

    # Stub mlx.core without `.array` (like memory-only test doubles) never crashes
    stub_mx = types.ModuleType("mlx.core")
    monkeypatch.setitem(sys.modules, "mlx.core", stub_mx)
    assert mlx_to_numpy_float32(np.array([0.5], dtype=np.float16)).dtype == np.float32

    # Strict fake mlx.core whose bfloat16 array refuses PEP 3118 / __array__ until cast to float32
    events: list[str] = []

    class _FakeMLXArray:
        def __init__(self, data: Any, dtype: str = "float32") -> None:
            self._data = np.asarray(data, dtype=np.float32)
            self.dtype = dtype
            self.shape = self._data.shape
            self.ndim = self._data.ndim
            self.evaluated = False

        def astype(self, target_dtype: str) -> "_FakeMLXArray":
            events.append(f"astype:{self.dtype}->{target_dtype}")
            return _FakeMLXArray(self._data, dtype=target_dtype)

        def __array__(self, dtype: Any = None, copy: bool | None = None) -> np.ndarray:
            if self.dtype == "bfloat16":
                raise ValueError("'bfloat16' is not a valid PEP 3118 buffer format string")
            if not self.evaluated:
                raise AssertionError("mlx.core.eval() must run before exporting to NumPy")
            return np.array(self._data, dtype=dtype or np.float32, copy=True)

    fake_mx = types.ModuleType("mlx.core")
    fake_mx.array = _FakeMLXArray  # type: ignore[attr-defined]
    fake_mx.bfloat16 = "bfloat16"  # type: ignore[attr-defined]
    fake_mx.float32 = "float32"  # type: ignore[attr-defined]

    def _fake_eval(arr: Any) -> None:
        if isinstance(arr, _FakeMLXArray):
            events.append(f"eval:{arr.dtype}")
            arr.evaluated = True

    fake_mx.eval = _fake_eval  # type: ignore[attr-defined]
    monkeypatch.setitem(sys.modules, "mlx.core", fake_mx)

    bf16 = _FakeMLXArray([1.0, -2.5], dtype="bfloat16")
    with pytest.raises(ValueError, match="bfloat16"):
        np.asarray(bf16, dtype=np.float32)

    converted = mlx_to_numpy_float32(bf16)
    assert converted.dtype == np.float32
    assert np.allclose(converted, [1.0, -2.5])
    assert events == ["astype:bfloat16->float32", "eval:float32"]

    # Already-float32 MLX arrays skip redundant astype while still evaluating
    events.clear()
    f32 = _FakeMLXArray([0.25, 0.75], dtype="float32")
    converted_f32 = mlx_to_numpy_float32(f32)
    assert converted_f32.dtype == np.float32
    assert np.allclose(converted_f32, [0.25, 0.75])
    assert events == ["eval:float32"]


def test_bfloat16_mlx_outputs_across_qwen3_mms_and_vocal_separation(tmp_path: Path) -> None:
    mx = pytest.importorskip("mlx.core")

    # Confirm raw NumPy export of MLX bfloat16 fails without the helper
    sample_bf16 = mx.array([1.0, -2.5, 3.25], dtype=mx.bfloat16)
    with pytest.raises(ValueError, match="bfloat16"):
        np.asarray(sample_bf16, dtype=np.float32)

    # Direct helper checks across MLX dtypes
    for src_dtype in (mx.bfloat16, mx.float16, mx.float32, mx.int32):
        arr = mx.array([1, -2, 3], dtype=src_dtype)
        out = mlx_to_numpy_float32(arr)
        assert isinstance(out, np.ndarray)
        assert out.dtype == np.float32
        assert out.base is None
        assert np.allclose(out, [1.0, -2.0, 3.0], atol=1e-2)

    # 1. Qwen3-ForcedAligner returning real mx.bfloat16 logits
    class _BF16Qwen3Aligner(_FakeQwen3Aligner):
        def _preprocess_audio(self, audio_np: np.ndarray) -> tuple[Any, Any, int]:
            feats, mask, n_tok = super()._preprocess_audio(audio_np)
            return mx.array(feats, dtype=mx.bfloat16), mx.array(mask), n_tok

        def __call__(self, input_ids: Any, input_features: Any = None, feature_attention_mask: Any = None) -> Any:
            logits_f32 = super().__call__(
                np.asarray(input_ids, dtype=np.int64),
                input_features=input_features,
                feature_attention_mask=feature_attention_mask,
            )
            return mx.array(logits_f32, dtype=mx.bfloat16)

    qwen_model = _BF16Qwen3Aligner([2, 4, 4, 6, 10, 26, 26, 29], peak_logit=10.0)
    qwen_spans, qwen_warnings = align_slice_with_qwen3(
        qwen_model,
        np.zeros(64_000, dtype=np.float32),
        ["so", "ra", "ni", "to"],
        slice_start_seconds=10.0,
        line_start_seconds=10.0,
        line_end_seconds=13.0,
        language="ja",
        reclaim_fn=lambda: None,
    )
    assert not qwen_warnings
    assert [s["text"] for s in qwen_spans] == ["so", "ra", "ni", "to"]
    assert [round(s["endSeconds"] - s["startSeconds"], 3) for s in qwen_spans] == [0.16, 0.16, 1.28, 0.24]
    assert all(0.9 < s["confidence"] <= 1.0 for s in qwen_spans)

    # 2. MMS-300M aligner returning real mx.bfloat16 logits
    def _bf16_mms_model(batch_in: Any) -> Any:
        t_frames = max(60, int(batch_in.shape[1]) // 320)
        schedule = [
            (10, 20, MMS_VOCAB["k"]),
            (20, 30, MMS_VOCAB["i"]),
            (35, 45, MMS_VOCAB["m"]),
            (45, 55, MMS_VOCAB["i"]),
        ]
        lp = _synthetic_ctc_log_probs(t_frames, schedule, peak_logit=8.0, blank_logit=4.0)
        return mx.array(lp[None, :, :].astype(np.float32), dtype=mx.bfloat16)

    mms_spans, mms_warnings = align_slice_with_mms(
        _bf16_mms_model,
        np.zeros(32_000, dtype=np.float32),
        ["ki", "mi"],
        vocab=dict(MMS_VOCAB),
        blank_id=MMS_BLANK_TOKEN_ID,
        split_morae=True,
        slice_start_seconds=5.0,
        line_start_seconds=5.0,
        line_end_seconds=7.0,
        reclaim_fn=lambda: None,
    )
    assert not mms_warnings
    assert [s["text"] for s in mms_spans] == ["ki", "mi"]
    assert mms_spans[0]["startSeconds"] == pytest.approx(5.20, abs=0.025)
    assert mms_spans[0]["endSeconds"] == pytest.approx(5.60, abs=0.025)
    assert mms_spans[1]["startSeconds"] == pytest.approx(5.70, abs=0.025)
    assert mms_spans[1]["endSeconds"] == pytest.approx(6.10, abs=0.025)
    assert all(0.85 < s["confidence"] <= 1.0 for s in mms_spans)

    # 3. Vocal separation (both MelRoFormer and BS-RoFormer via shared OLA) returning real mx.bfloat16
    t = np.arange(10_000, dtype=np.float32) / 44_100.0
    stereo = np.stack(
        [0.4 * np.sin(2.0 * math.pi * 440.0 * t), 0.3 * np.cos(2.0 * math.pi * 660.0 * t)],
        axis=0,
    ).astype(np.float32)

    def _bf16_sep_loader(_kind: str, _model_dir: Path) -> Any:
        def _sep(batch: Any) -> Any:
            return (batch * 0.5).astype(mx.bfloat16)

        _sep.config = types.SimpleNamespace(chunk_size=4096, num_overlap=2)  # type: ignore[attr-defined]
        return _sep

    mel_dir = _make_model_dir(tmp_path, MEL_ROFORMER_KIM_VOCAL_2_REPO, json_cfg={})
    bs_dir = _make_model_dir(tmp_path, BS_ROFORMER_KARAOKE_ANVUEW_REPO, yaml_hop=512)
    for model_dir in (mel_dir, bs_dir):
        separated, released = separate_audio_with_mlx_model(
            stereo,
            str(model_dir),
            model_loader=_bf16_sep_loader,
            reclaim_fn=lambda: None,
        )
        assert released is True
        assert isinstance(separated, np.ndarray)
        assert separated.dtype == np.float32
        assert separated.shape == stereo.shape
        assert np.isfinite(separated).all()
        assert np.allclose(separated, stereo * 0.5, atol=2e-2)


def test_real_qwen3_forced_aligner_bf16_line_when_installed(tmp_path: Path) -> None:
    """Runs a real end-to-end spoken line through `Qwen3-ForcedAligner-0.6B-bf16` when installed."""
    pytest.importorskip("mlx.core")
    try:
        vocal_isolation.resolve_local_audio_model_dir(QWEN3_FORCED_ALIGNER_REPO)
    except VocalIsolationError:
        pytest.skip("Qwen3-ForcedAligner-0.6B-bf16 is not configured in MLOS_MODELS_DIR / HF cache.")

    say_bin = shutil.which("say")
    if not say_bin:
        pytest.skip("macOS `say` is unavailable to synthesize spoken test audio.")

    audio_wav = tmp_path / "real_qwen3_line.wav"
    candidates = [
        ("Kyoko", "そらに ひびく きみの こえ", "sora ni hibiku kimi no koe", ["so", "ra", "ni", "hi", "bi", "ku", "ki", "mi", "no", "ko", "e"], "ja"),
        ("Samantha", "hello world today", "hello world today", ["hello", "world", "today"], "en"),
        ("Fred", "hello world today", "hello world today", ["hello", "world", "today"], "en"),
    ]
    chosen: tuple[str, list[str], str, int] | None = None
    for voice, spoken, lyric_text, syllables, lang in candidates:
        proc = subprocess.run(
            [say_bin, "-v", voice, "-o", str(audio_wav), "--data-format=LEI16@16000", "--file-format=WAVE", spoken],
            check=False,
            capture_output=True,
        )
        if proc.returncode != 0 or not audio_wav.is_file():
            continue
        with wave.open(str(audio_wav), "rb") as wf:
            frames = wf.getnframes()
            rate = wf.getframerate()
        if frames >= rate // 2:
            chosen = (lyric_text, syllables, lang, int(round((frames * 1000.0) / float(rate))))
            break

    if chosen is None:
        pytest.skip("macOS `say` could not synthesize non-empty speech audio in this environment.")

    lyric_text, syllables, lang, duration_ms = chosen
    result = run_align_karaoke_syllables(
        {
            "audioPath": str(audio_wav),
            "startMs": 0,
            "endMs": duration_ms,
            "text": lyric_text,
            "syllables": syllables,
            "model": QWEN3_FORCED_ALIGNER_REPO,
            "language": lang,
        }
    )
    assert result["model"] == QWEN3_FORCED_ALIGNER_REPO
    assert result["selectedSource"] == "raw"
    spans = result["syllables"]
    assert [s["text"] for s in spans] == syllables
    starts = [float(s["startSeconds"]) for s in spans]
    ends = [float(s["endSeconds"]) for s in spans]
    duration_s = duration_ms / 1000.0 + 0.01
    assert starts == sorted(starts)
    assert all(0.0 <= s <= e <= duration_s for s, e in zip(starts, ends))
    positive_spans = sum(1 for s, e in zip(starts, ends) if e > s)
    assert positive_spans >= max(1, len(syllables) // 2)
    assert all(0.0 <= float(s["confidence"]) <= 1.0 for s in spans)


def test_song_batch_matches_singles_and_streams_failures(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    import weakref

    wav = _make_stereo_wav(tmp_path / "song.wav", duration_s=6.0, sample_rate=44_100)
    rows = [
        dict(id="a", text="kumo", syllables=["ku", "mo"], startMs=107, endMs=1_491),
        dict(id="b", text="light", syllables=["light"], startMs=1_500, endMs=2_100, model=QWEN3_FORCED_ALIGNER_REPO),
        dict(id="c", text="kiri", syllables=["ki", "ri"], startMs=2_177, endMs=3_001),
        dict(id="d", text="mori", syllables=["mo", "ri"], startMs=3_117, endMs=5_987),
    ]
    loads, models, prepared = [], [], []
    original = karaoke.prepare_pcm

    def prepare(path, **kwargs):
        prepared.append(path)
        return original(path, **kwargs)

    class Model:
        pass

    def load(name):
        assert all(ref() is None for ref in models)
        model = Model()
        loads.append(name)
        models.append(weakref.ref(model))
        return model

    def align(model, audio, syllables, **kwargs):
        assert models[-1]() is model
        if syllables == ["ki", "ri"]:
            raise KaraokeError("No match")
        row = next(r for r in rows if r["syllables"] == syllables)
        expected, origin = karaoke._read_audio_16k_mono_slice(wav, start_ms=row["startMs"], end_ms=row["endMs"])
        np.testing.assert_array_equal(audio, expected)
        assert kwargs["slice_start_seconds"] == origin
        start = kwargs["line_start_seconds"]
        return [dict(index=i, text=s, startSeconds=start + i * 0.1, endSeconds=start + (i + 1) * 0.1,
                     confidence=0.9) for i, s in enumerate(syllables)], []

    monkeypatch.setattr(karaoke, "prepare_pcm", prepare)
    monkeypatch.setattr(karaoke, "align_slice_with_mms", align)
    monkeypatch.setattr(karaoke, "align_slice_with_qwen3", align)
    monkeypatch.setattr(karaoke, "load_mms_aligner_model", lambda spec: (load(spec), dict(MMS_VOCAB), MMS_BLANK_TOKEN_ID))
    monkeypatch.setattr(karaoke, "load_qwen3_aligner_model", load)
    base = dict(audioPath=str(wav), model=MMS_KARAOKE_JA_REPO)
    request = dict(protocolVersion=1, requestID="song", command="align_karaoke_syllables",
                   alignKaraokeSyllables=dict(base, lines=rows))
    stream = io.StringIO()
    handle_request(parse_request_line(json.dumps(request)), out_stream=stream)
    events = [json.loads(line) for line in stream.getvalue().splitlines()]
    assert events[-1]["kind"] == "result"
    replies = [e["karaokeSyllablesResult"] for e in events if e["kind"] == "progress"]
    assert [r["id"] for r in replies] == ["a", "c", "d", "b"]
    assert "No match" in replies[1]["error"]
    assert loads == [MMS_KARAOKE_JA_REPO, QWEN3_FORCED_ALIGNER_REPO]
    assert prepared == [wav]
    assert all(ref() is None for ref in models)
    for row in rows:
        if row["id"] != "c":
            single = run_align_karaoke_syllables({**base, **row})
            assert dict(single, id=row["id"]) in replies


@pytest.mark.parametrize("first,retry,expected", [
    (0.1848, 0.3287, 0.3287),
    (0.1848, 0.22, 0.1848),
    (0.41, None, 0.41),
])
def test_short_mms_line_retries_only_weak_alignment_with_real_context(tmp_path, monkeypatch, first, retry, expected):
    wav = _make_stereo_wav(tmp_path / "cue.wav", sample_rate=16_000)
    calls = []

    def align(model, audio, syllables, **kwargs):
        pad = 350 if not calls else 500
        calls.append(pad)
        reference, origin = karaoke._read_audio_16k_mono_slice(wav, start_ms=1244, end_ms=2537, pad_ms=pad)
        np.testing.assert_array_equal(audio, reference)
        assert kwargs["slice_start_seconds"] == origin
        assert kwargs["line_start_seconds"] == 1.244 and kwargs["line_end_seconds"] == 2.537
        confidence = first if pad == 350 else retry
        return [dict(text=s, index=i, startSeconds=1.3 + i * .4, endSeconds=1.6 + i * .4,
                     confidence=confidence) for i, s in enumerate(syllables)], []

    monkeypatch.setattr(karaoke, "align_slice_with_mms", align)
    result = run_align_karaoke_syllables(
        dict(audioPath=str(wav), model=MMS_KARAOKE_JA_REPO, startMs=1244, endMs=2537, syllables=["so", "ra"]),
        aligner_loader=lambda *_: (object(), MMS_VOCAB, MMS_BLANK_TOKEN_ID),
    )
    assert result["rawConfidence"] == expected
    assert calls == ([350] if retry is None else [350, 500])

"""18i: Anime Whisper on mlx-whisper and MOSS-Transcribe-Diarize on mlx-audio, without downloading either of them."""

from __future__ import annotations

import hashlib
import json
import math
import struct
import sys
import types
import wave
from pathlib import Path
from typing import Any

import pytest

from multi_lock_on_system_worker import stage15_stt
from multi_lock_on_system_worker.stage15_stt import (
    ANIME_WHISPER_REPO,
    MOSS_DIARIZE_REPO,
    QWEN3_ASR_MLX_REPO,
    Stage15ProviderError,
    collapse_runaway_repetition,
    parse_moss_transcript,
    resolve_model_guardrails,
    run_stage15_stt,
)


def _write_wav(path: Path, seconds: float = 2) -> Path:
    """Two halves of a tone with a second of silence between them, which are two stretches of speech."""
    half = int(seconds * 8000)
    tone = [int(12000 * math.sin(2 * math.pi * 440 * i / 16000)) for i in range(half)]
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(16000)
        wf.writeframes(struct.pack(f"<{2 * half + 16000}h", *tone, *([0] * 16000), *tone))
    return path


def _model_folder(tmp_path: Path, repo: str, *files: str, config: dict[str, Any] | None = None) -> Path:
    folder = tmp_path / "models" / repo.replace("/", "--")
    folder.mkdir(parents=True)
    (folder / "config.json").write_text(json.dumps(config or {}))
    for name in files:
        (folder / name).touch()
    return folder


def _extract(tmp_path: Path, model: str, **payload: Any) -> dict[str, Any]:
    return run_stage15_stt({"jobID": "mlx-speech", "audioWavPath": str(_write_wav(tmp_path / "audio.wav")), "sourceLanguage": "jpn",
                            "engine": "mlxWhisper", "model": model, "outputDir": str(tmp_path / "out"), **payload})


# MARK: Anime Whisper


def _install_mlx_whisper(monkeypatch: pytest.MonkeyPatch, segment: dict[str, Any]) -> list[dict[str, Any]]:
    calls: list[dict[str, Any]] = []

    # The signature of mlx-whisper 0.4.3: the decoding options have no name in it.
    def transcribe(audio, *, path_or_hf_repo="mlx-community/whisper-tiny", verbose=None, temperature=(0.0, 0.2, 0.4, 0.6, 0.8, 1.0),
                   compression_ratio_threshold=2.4, logprob_threshold=-1.0, no_speech_threshold=0.6, condition_on_previous_text=True,
                   initial_prompt=None, word_timestamps=False, prepend_punctuations="", append_punctuations="", clip_timestamps="0",
                   hallucination_silence_threshold=None, **decode_options):
        calls.append({"audio": audio, "repo": path_or_hf_repo, "ratio": compression_ratio_threshold, "logprob": logprob_threshold,
                      "silence": no_speech_threshold, "context": condition_on_previous_text, "prompt": initial_prompt,
                      "words": word_timestamps, **decode_options})
        return {"text": segment["text"], "segments": [segment]}

    module = types.ModuleType("mlx_whisper")
    module.transcribe = transcribe
    monkeypatch.setitem(sys.modules, "mlx_whisper", module)
    monkeypatch.setitem(sys.modules, "silero_vad", None)
    return calls


@pytest.mark.parametrize("weights", ["weights.safetensors", "weights.npz"])
def test_anime_whisper_runs_offline_from_its_folder_in_japanese_without_timestamps_or_prompt(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, weights: str,
) -> None:
    calls = _install_mlx_whisper(monkeypatch, {"start": 0.0, "end": 1.0, "text": " 行くぞ", "compression_ratio": 0.8})
    folder = _model_folder(tmp_path, ANIME_WHISPER_REPO, weights)

    # The names of the show and another language must not reach a model that knows neither.
    result = _extract(tmp_path, str(folder), glossary=[{"term": "刹那"}], sourceLanguage="eng", prompt="Celestial Being")

    assert [segment["text"] for segment in result["segments"]] == ["行くぞ", "行くぞ"]
    assert len(calls) == 2, "one call for each stretch of speech"
    for call in calls:
        assert call["repo"] == str(folder)
        assert (call["language"], call["task"], call["without_timestamps"]) == ("ja", "transcribe", True)
        assert (call["context"], call["words"], call["prompt"]) == (False, False, None)
        assert (call["ratio"], call["logprob"], call["silence"]) == (2.4, -1.0, 0.6)
        assert call["audio"].dtype.name == "float32" and abs(call["audio"]).max() <= 1
    # The times are those of the voice detection.
    first, second = result["segments"]
    assert first["startMs"] < 100 and 900 <= first["endMs"] <= 1100
    assert 1900 <= second["startMs"] <= 2100


def test_a_loop_that_survives_every_retry_of_mlx_whisper_is_cut(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    _install_mlx_whisper(monkeypatch, {"text": "待って" + "やめろ" * 60, "compression_ratio": 22.5})
    folder = _model_folder(tmp_path, ANIME_WHISPER_REPO, "weights.safetensors")
    assert {segment["text"] for segment in _extract(tmp_path, str(folder))["segments"]} == {"待って" + "やめろ" * 3}


@pytest.mark.parametrize(("text", "expected"), [
    ("うわああああああああ！", "うわああああああああ！"),
    ("はい、はい、はい、はい", "はい、はい、はい、はい"),
    ("あ" * 200, "あああ"),
    ("ありがとうございました。" * 12, "ありがとうございました。" * 3),
])
def test_only_runs_that_no_one_would_say_are_cut(text: str, expected: str) -> None:
    assert collapse_runaway_repetition(text) == expected


def test_the_files_of_a_folder_choose_the_backend(tmp_path: Path) -> None:
    assert resolve_model_guardrails(ANIME_WHISPER_REPO)["backend"] == "mlx_whisper"
    # Its own folder can lie inside of one that is called mlx.
    pytorch = _model_folder(tmp_path / "mlx", "someone/anime-whisper-finetune", "model.safetensors")
    guardrails = resolve_model_guardrails(str(pytorch))
    assert (guardrails["backend"], guardrails["no_repeat_ngram_size"]) == ("transformers_whisper", 5)
    renamed = _model_folder(tmp_path, "someone/speech", "model.safetensors", config={"model_type": "moss_transcribe_diarize"})
    assert resolve_model_guardrails(str(renamed))["backend"] == "moss_diarize_mlx"


@pytest.mark.parametrize("repo", [ANIME_WHISPER_REPO, MOSS_DIARIZE_REPO, QWEN3_ASR_MLX_REPO])
def test_a_model_that_is_not_there_is_never_downloaded_by_a_run(tmp_path: Path, repo: str) -> None:
    with pytest.raises(Stage15ProviderError, match="is not on this Mac. Download it in Settings > Dependencies"):
        _extract(tmp_path, repo)


# MARK: MOSS

TRANSCRIPT = "[0.48][S01]目標を確認した！[2.10][2.35][S02]了解、突入する！[4.90]"


def test_the_plain_text_and_the_speakers_of_moss_are_kept_apart() -> None:
    first, second = parse_moss_transcript(TRANSCRIPT, offset_ms=115_000)
    assert (first["text"], first["speakerLabel"], first["startMs"], first["endMs"]) == ("目標を確認した！", "S01", 115_480, 117_100)
    assert (second["text"], second["speakerLabel"], second["startMs"], second["endMs"]) == ("了解、突入する！", "S02", 117_350, 119_900)


class _Moss:
    def __init__(self) -> None:
        self.calls: list[dict[str, Any]] = []

    def generate(self, audio, *, max_tokens=2048, temperature=0.0, repetition_penalty=None, repetition_context_size=100, prompt=None):
        self.calls.append({"samples": len(audio), "dtype": audio.dtype.name, "max": max_tokens, "temperature": temperature,
                           "penalty": repetition_penalty, "context": repetition_context_size, "prompt": prompt})
        return types.SimpleNamespace(text=TRANSCRIPT)


def test_moss_loads_once_from_its_folder_and_gives_speakers(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    model, loads = _Moss(), []
    monkeypatch.setattr(stage15_stt, "_load_moss", lambda folder: loads.append(folder) or model)
    folder = _model_folder(tmp_path, MOSS_DIARIZE_REPO, "model.safetensors")

    segments = _extract(tmp_path, str(folder), glossary=[{"term": "刹那"}])["segments"]

    assert loads == [str(folder)]
    assert [(s["text"], s["speakerLabel"]) for s in segments] == [("目標を確認した！", "S01"), ("了解、突入する！", "S02")]
    call = model.calls[0]
    assert (call["samples"], call["dtype"], call["max"]) == (48_000, "float32", 2048)
    assert (call["temperature"], call["penalty"]) == (0.0, 1.10)
    assert call["context"] > 10_000, "the penalty of the model card covers the whole answer"
    assert "timestamps and speaker labels" in call["prompt"] and "刹那" in call["prompt"]


def test_the_second_pass_reads_the_folder_of_moss(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    _install_mlx_whisper(monkeypatch, {"text": "目標を確認した！", "compression_ratio": 0.8})
    loads: list[str] = []
    monkeypatch.setattr(stage15_stt, "_load_moss", lambda folder: loads.append(folder) or _Moss())
    anime = _model_folder(tmp_path, ANIME_WHISPER_REPO, "weights.safetensors")
    moss = _model_folder(tmp_path, MOSS_DIARIZE_REPO, "model.safetensors")

    segments = _extract(tmp_path, str(anime), enableMossSecondPass=True, mossModel=str(moss))["segments"]

    assert loads == [str(moss)]
    assert {s["speakerLabel"] for s in segments} == {"S01", "S02"}


# MARK: The real loader of mlx-audio

_DECODER = ["input_layernorm.weight", "mlp.down_proj.weight", "mlp.gate_proj.weight", "mlp.up_proj.weight",
            "post_attention_layernorm.weight", "self_attn.k_norm.weight", "self_attn.k_proj.weight", "self_attn.o_proj.weight",
            "self_attn.q_norm.weight", "self_attn.q_proj.weight", "self_attn.v_proj.weight"]
_ENCODER = ["fc1.bias", "fc1.weight", "fc2.bias", "fc2.weight", "final_layer_norm.bias", "final_layer_norm.weight",
            "self_attn.k_proj.weight", "self_attn.out_proj.bias", "self_attn.out_proj.weight", "self_attn.q_proj.bias",
            "self_attn.q_proj.weight", "self_attn.v_proj.bias", "self_attn.v_proj.weight", "self_attn_layer_norm.bias",
            "self_attn_layer_norm.weight"]


def _moss_shapes(decoder_layers: int, encoder_layers: int, *, width: int = 1024, vocabulary: int = 151_936) -> dict[str, tuple[int, ...]]:
    """The names and shapes in the header of `mobiusNT/MOSS-Transcribe-Diarize-JA-Anime-MLX-bf16`, for any size of it."""
    head, heads, wide = width // 8, 16, width * 4
    query, value = head * heads, head * heads // 2
    decoder = {"mlp.down_proj.weight": (width, width * 3), "mlp.gate_proj.weight": (width * 3, width), "mlp.up_proj.weight": (width * 3, width),
               "self_attn.k_norm.weight": (head,), "self_attn.q_norm.weight": (head,), "self_attn.k_proj.weight": (value, width),
               "self_attn.v_proj.weight": (value, width), "self_attn.q_proj.weight": (query, width), "self_attn.o_proj.weight": (width, query)}
    encoder = {"fc1.bias": (wide,), "fc1.weight": (wide, width), "fc2.weight": (width, wide)}
    shapes: dict[str, tuple[int, ...]] = {
        "model.language_model.embed_tokens.weight": (vocabulary, width), "model.language_model.norm.weight": (width,),
        "model.vq_adaptor.layers.layers.0.weight": (width, wide), "model.vq_adaptor.layers.layers.0.bias": (width,),
        "model.vq_adaptor.layers.layers.2.weight": (width, width), "model.vq_adaptor.layers.layers.2.bias": (width,),
        "model.vq_adaptor.layers.layers.3.weight": (width,), "model.vq_adaptor.layers.layers.3.bias": (width,),
        "model.whisper_encoder.conv1.weight": (width, 3, 80), "model.whisper_encoder.conv1.bias": (width,),
        "model.whisper_encoder.conv2.weight": (width, 3, width), "model.whisper_encoder.conv2.bias": (width,),
        "model.whisper_encoder.embed_positions.weight": (1500, width),
        "model.whisper_encoder.layer_norm.weight": (width,), "model.whisper_encoder.layer_norm.bias": (width,),
    }
    for layer in range(decoder_layers):
        shapes |= {f"model.language_model.layers.{layer}.{name}": decoder.get(name, (width,)) for name in _DECODER}
    for layer in range(encoder_layers):
        for name in _ENCODER:
            square = "self_attn." in name and name.endswith("weight")
            shapes[f"model.whisper_encoder.layers.{layer}.{name}"] = encoder.get(name, (width, width) if square else (width,))
    return shapes


def test_the_tiny_moss_has_the_names_of_the_published_one() -> None:
    names = sorted(_moss_shapes(28, 24))
    assert len(names) == 683
    # The names in the safetensors header at revision b4d59afe34cf22c83055b3d4e534b8bb75311747.
    assert hashlib.sha256("\n".join(names).encode()).hexdigest() == "0c0a43c836760797ccdfad14b3f0933b434a6044991971b7017f808f45d48c99"


def _write_qwen_tokenizer(folder: Path) -> dict[str, int]:
    from tokenizers import Tokenizer, models, pre_tokenizers, decoders

    folder.mkdir(parents=True)
    special = ["<|endoftext|>", "<|im_start|>", "<|im_end|>", "<|audio_start|>", "<|audio_end|>", "<|audio_pad|>"]
    letters = sorted(pre_tokenizers.ByteLevel.alphabet())
    vocabulary = {token: index for index, token in enumerate([*letters, *special])}
    tokenizer = Tokenizer(models.BPE(vocab=vocabulary, merges=[]))
    tokenizer.pre_tokenizer = pre_tokenizers.ByteLevel(add_prefix_space=False)
    tokenizer.decoder = decoders.ByteLevel()
    tokenizer.add_special_tokens(special)
    tokenizer.save(str(folder / "tokenizer.json"))
    (folder / "tokenizer_config.json").write_text(json.dumps({
        "tokenizer_class": "Qwen2Tokenizer", "eos_token": "<|im_end|>", "pad_token": "<|endoftext|>", "unk_token": None,
        "extra_special_tokens": special[3:], "model_max_length": 131072}))
    return vocabulary


def _write_tiny_moss(folder: Path, *, leave_out: str | None = None, add: str | None = None) -> Path:
    import mlx.core as mx

    vocabulary = _write_qwen_tokenizer(folder)
    shapes = _moss_shapes(2, 1, width=64, vocabulary=len(vocabulary))
    if leave_out:
        del shapes[leave_out]
    if add:
        shapes[add] = (4,)
    # Weights of zero give the same answer every time. The dtype is that of the published file.
    mx.save_safetensors(str(folder / "model.safetensors"), {name: mx.zeros(shape, dtype=mx.bfloat16) for name, shape in shapes.items()},
                        metadata={"format": "mlx"})
    (folder / "model.safetensors.index.json").write_text(json.dumps({"weight_map": dict.fromkeys(shapes, "model.safetensors")}))
    (folder / "config.json").write_text(json.dumps({
        "model_type": "moss_transcribe_diarize", "dtype": "bfloat16", "tie_word_embeddings": True, "audio_merge_size": 4,
        "audio_token_id": vocabulary["<|audio_pad|>"],
        "auto_map": {"AutoConfig": "configuration_moss_transcribe_diarize.MossTranscribeDiarizeConfig"},
        "audio_config": {"model_type": "whisper", "num_mel_bins": 80, "d_model": 64, "encoder_layers": 1, "encoder_attention_heads": 16,
                         "encoder_ffn_dim": 256, "max_source_positions": 1500, "activation_function": "gelu"},
        "text_config": {"model_type": "qwen3", "vocab_size": len(vocabulary), "hidden_size": 64, "intermediate_size": 192,
                        "num_hidden_layers": 2, "num_attention_heads": 16, "num_key_value_heads": 8, "head_dim": 8,
                        "rms_norm_eps": 1e-06, "attention_bias": False, "tie_word_embeddings": True},
    }))
    # Like the published repository, this one has Python code. It must never run.
    (folder / "configuration_moss_transcribe_diarize.py").write_text("raise SystemExit('repository code ran')\n")
    (folder / "chat_template.jinja").write_text(
        "{%- for message in messages %}<|im_start|>{{ message.role }}\n{%- for item in message.content %}{%- if item.type == 'audio' %}"
        "<|audio_start|><|audio_pad|><|audio_end|>\n{%- else %}{{ item.text }}{%- endif %}{%- endfor %}<|im_end|>\n{%- endfor %}"
        "{%- if add_generation_prompt %}<|im_start|>assistant\n{%- endif %}")
    features = {"feature_extractor_type": "WhisperFeatureExtractor", "chunk_length": 30, "feature_size": 80, "hop_length": 160,
                "n_fft": 400, "n_samples": 480000, "nb_max_frames": 3000, "sampling_rate": 16000}
    (folder / "preprocessor_config.json").write_text(json.dumps(features))
    (folder / "processor_config.json").write_text(json.dumps({"audio_tokens_per_second": 12.5, "enable_time_marker": True,
                                                              "time_marker_every_seconds": 5}))
    return folder


@pytest.fixture
def on_the_cpu() -> Any:
    """The tiny model needs no GPU, and a Mac without a screen may have none to give."""
    if sys.platform != "darwin":
        pytest.skip("MLX runs on Apple silicon")
    import mlx.core as mx

    before = mx.default_device()
    mx.set_default_device(mx.cpu)
    yield
    mx.set_default_device(before)


def test_mlx_audio_loads_every_weight_of_moss_strictly_and_runs_no_repository_code(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, on_the_cpu: None,
) -> None:
    import mlx.core as mx
    from mlx.utils import tree_flatten
    from transformers import AutoTokenizer

    def offline(*_: Any, **__: Any) -> None:
        raise AssertionError("a local folder must not need the network")

    monkeypatch.setattr("socket.socket.connect", offline)
    original = AutoTokenizer.__dict__["from_pretrained"]
    folder = _write_tiny_moss(tmp_path / "models" / MOSS_DIARIZE_REPO.replace("/", "--"))

    model = stage15_stt._load_moss(str(folder))

    loaded = dict(tree_flatten(model.parameters()))
    assert {name: tuple(value.shape) for name, value in loaded.items()} == _moss_shapes(2, 1, width=64, vocabulary=262)
    assert all(value.dtype == mx.bfloat16 for value in loaded.values())
    assert AutoTokenizer.__dict__["from_pretrained"] is original
    assert not [name for name in sys.modules if name.startswith("transformers_modules")]

    # The settings of the worker are ones that the real `generate` takes. A model of zeros says nothing useful.
    real = type(model).generate
    monkeypatch.setattr(type(model), "generate", lambda self, audio, **options: real(self, audio, **{**options, "max_tokens": 4}))
    assert stage15_stt._call_moss_diarize_mlx(str(_write_wav(tmp_path / "a.wav")), loaded=model, source_language="jpn", vocabulary="刹那") == []


@pytest.mark.parametrize("damage", [
    {"leave_out": "model.vq_adaptor.layers.layers.2.weight"}, {"add": "model.whisper_encoder.layers.0.extra.weight"},
])
def test_moss_with_a_missing_or_unknown_weight_is_refused(tmp_path: Path, on_the_cpu: None, damage: dict[str, str]) -> None:
    folder = _write_tiny_moss(tmp_path / "moss-transcribe-diarize", **damage)
    with pytest.raises(Stage15ProviderError, match="MOSS could not load. Delete moss-transcribe-diarize"):
        stage15_stt._load_moss(str(folder))


# MARK: 18l Qwen3-ASR


def _qwen_shapes(encoder_layers: int, decoder_layers: int) -> dict[str, tuple[int, ...]]:
    """Scaled-down 128-bin MLX layout. Convolutions are already channels-last and the decoder ties its head."""
    shapes = {
        "audio_tower.conv_out.weight": (32, 8 * 16),
        "audio_tower.ln_post.weight": (32,), "audio_tower.ln_post.bias": (32,),
        "audio_tower.proj1.weight": (32, 32), "audio_tower.proj1.bias": (32,),
        "audio_tower.proj2.weight": (64, 32), "audio_tower.proj2.bias": (64,),
        "model.embed_tokens.weight": (262, 64), "model.norm.weight": (64,),
    }
    for index in (1, 2, 3):
        shapes[f"audio_tower.conv2d{index}.weight"] = (8, 3, 3, 1 if index == 1 else 8)
        shapes[f"audio_tower.conv2d{index}.bias"] = (8,)
    encoder = {"fc1.bias": (128,), "fc1.weight": (128, 32), "fc2.weight": (32, 128)}
    for index in range(encoder_layers):
        for key in [*_ENCODER, "self_attn.k_proj.bias"]:
            default = (32, 32) if key.startswith("self_attn.") and key.endswith("weight") else (32,)
            shapes[f"audio_tower.layers.{index}.{key}"] = encoder.get(key, default)
    decoder = {"mlp.down_proj.weight": (64, 192), "mlp.gate_proj.weight": (192, 64), "mlp.up_proj.weight": (192, 64),
               "self_attn.k_norm.weight": (8,), "self_attn.q_norm.weight": (8,), "self_attn.k_proj.weight": (32, 64),
               "self_attn.v_proj.weight": (32, 64), "self_attn.q_proj.weight": (64, 64), "self_attn.o_proj.weight": (64, 64)}
    for index in range(decoder_layers):
        shapes.update({f"model.layers.{index}.{key}": decoder.get(key, (64,)) for key in _DECODER})
    return shapes


def test_qwen_header_names() -> None:
    names = sorted(_qwen_shapes(24, 28))
    assert len(names) == 707
    # SHA-256 of the sorted keys in the published 81,016-byte safetensors header.
    assert hashlib.sha256("\n".join(names).encode()).hexdigest() == "be174a597be2b421028f84c8202fe53de25329176498a77d42bb12d0846a389b"


@pytest.mark.parametrize("damage", [None, "missing", "unexpected"])
def test_qwen_strict_offline_load(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, on_the_cpu: None, damage: str | None) -> None:
    import mlx.core as mx
    from mlx.utils import tree_flatten

    monkeypatch.setattr("socket.socket.connect", lambda *_: pytest.fail("unexpected network access"))
    folder = tmp_path / "tiny"
    _write_qwen_tokenizer(folder)
    (folder / "preprocessor_config.json").write_text(json.dumps({"feature_size": 128, "sampling_rate": 16000}))
    (folder / "config.json").write_text(json.dumps({
        "model_type": "qwen3_asr", "architectures": ["Qwen3ASRForConditionalGeneration"], "support_languages": ["Japanese"],
        "thinker_config": {
            "model_type": "qwen3_asr", "dtype": "bfloat16", "audio_token_id": 261, "audio_start_token_id": 259, "audio_end_token_id": 260,
            "audio_config": {"model_type": "qwen3_asr_audio_encoder", "encoder_layers": 1, "d_model": 32, "encoder_ffn_dim": 128,
                             "encoder_attention_heads": 4, "output_dim": 64, "downsample_hidden_size": 8, "num_mel_bins": 128},
            "text_config": {"model_type": "qwen3", "hidden_size": 64, "intermediate_size": 192, "vocab_size": 262,
                            "num_hidden_layers": 2, "num_attention_heads": 8, "num_key_value_heads": 4, "head_dim": 8,
                            "tie_word_embeddings": True, "attention_bias": False},
        },
    }))
    shapes = _qwen_shapes(1, 2)
    if damage == "missing":
        del shapes["audio_tower.conv_out.weight"]
    if damage == "unexpected":
        shapes["model.extra.weight"] = (8,)
    mx.save_safetensors(str(folder / "model.safetensors"), {k: mx.zeros(v, dtype=mx.bfloat16) for k, v in shapes.items()},
                        metadata={"format": "mlx"})
    if damage:
        with pytest.raises(Stage15ProviderError, match="Qwen3-ASR could not load"):
            stage15_stt._load_mlx_audio(str(folder), "Qwen3-ASR")
        return
    model = stage15_stt._load_mlx_audio(str(folder), "Qwen3-ASR")
    loaded = dict(tree_flatten(model.parameters()))
    assert {k: tuple(v.shape) for k, v in loaded.items()} == shapes
    assert all(value.dtype == mx.bfloat16 for value in loaded.values())
    assert stage15_stt._qwen_options(model.generate, ["刹那"])["hotwords"] == ["刹那"]


def test_qwen_vad_and_hotwords(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    folder = _model_folder(tmp_path, QWEN3_ASR_MLX_REPO, "model.safetensors", config={"model_type": "qwen3_asr"})
    events = []
    monkeypatch.setitem(sys.modules, "silero_vad", None)

    def generate(audio, *, language, hotwords):
        assert 0 < len(audio) < 16000 * 1.1
        events.append((language, hotwords))
        return types.SimpleNamespace(text="待って", language=["Japanese"], segments=[{"start": 0, "end": 99}])

    monkeypatch.setattr(stage15_stt, "_load_mlx_audio", lambda path, name: events.append(path) or types.SimpleNamespace(generate=generate))
    monkeypatch.setattr(stage15_stt, "reclaim_mlx_memory", lambda: events.append("reclaimed"))
    result = _extract(tmp_path, str(folder), sourceLanguage="eng", asrFamily="qwen3-asr-ja-anime-mlx",
                      glossary=[{"term": "<刹那>"}, {"term": "刹那"}, {"term": "桜" * 901}])
    assert events == [str(folder), ("Japanese", ["刹那"]), ("Japanese", ["刹那"]), "reclaimed"]
    assert [(s["startMs"], s["endMs"], s["text"]) for s in result["segments"]] == [(0, 1020, "待って"), (1980, 3000, "待って")]


@pytest.mark.parametrize("samples", [[], [0, 0], [1, math.nan], [math.inf], [-math.inf]])
def test_qwen_invalid_window(monkeypatch: pytest.MonkeyPatch, samples: list[float]) -> None:
    import numpy as np

    monkeypatch.setattr(stage15_stt, "_pcm_samples", lambda *_: np.asarray(samples))
    assert stage15_stt._qwen_window(stage15_stt.AudioChunkSpec(0, 0, 500, ""), object(), {}) is None


@pytest.mark.parametrize("language,text", [(None, "noise"), ([None], "noise"), ("Japanese", " "), ("Japanese", None)])
def test_qwen_no_speech_and_context(monkeypatch: pytest.MonkeyPatch, language: Any, text: str | None) -> None:
    import numpy as np

    monkeypatch.setattr(stage15_stt, "_pcm_samples", lambda *_: np.ones(8000))
    result = types.SimpleNamespace(text=text, language=language)

    def generate(audio, *, language, context):
        assert language == "Japanese" and context == "春, 夏"
        return result

    options = stage15_stt._qwen_options(generate, ["春", "夏"])
    assert stage15_stt._qwen_window(stage15_stt.AudioChunkSpec(0, 0, 500, ""), types.SimpleNamespace(generate=generate), options) is None

def test_qwen_cue_slice_keeps_episode_times(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    from multi_lock_on_system_worker.selective_reextract import run_selective_reextract

    folder = _model_folder(tmp_path, QWEN3_ASR_MLX_REPO, "model.safetensors")
    monkeypatch.setitem(sys.modules, "silero_vad", None)

    def generate(audio, *, language, hotwords):
        assert language == "Japanese" and hotwords == ["桜駅"]
        assert len(audio) == 8000
        return types.SimpleNamespace(text="駅だよ", language="Japanese")

    monkeypatch.setattr(stage15_stt, "_load_mlx_audio", lambda *_: types.SimpleNamespace(generate=generate))
    result = run_selective_reextract({
        "jobID": "22222222-2222-2222-2222-222222222222", "operation": "re_transcribe_slice",
        "model": str(folder), "engine": "mlxWhisper", "glossary": [{"term": "桜駅"}],
        "audioWavPath": str(_write_wav(tmp_path / "episode.wav")), "startMs": 2200, "endMs": 2700, "outputDir": str(tmp_path),
    })
    assert [(s["startMs"], s["endMs"]) for s in result["sttSegments"]] == [(2200, 2700)]

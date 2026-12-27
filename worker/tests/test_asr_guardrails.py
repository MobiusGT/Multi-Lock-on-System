from __future__ import annotations

import math
import struct
import sys
import types
import wave
from pathlib import Path
from typing import Any

import pytest

from multi_lock_on_system_worker.stage15_stt import (
    ANIME_WHISPER_REPO,
    HAAS_CUDA_REPO,
    HAAS_MLX_REPO,
    JAPANESE_DEFAULT_MLX_MODEL,
    KOTOBA_V22_REPO,
    MOSS_DIARIZE_REPO,
    QWEN3_ASR_MLX_REPO,
    Stage15ProviderError,
    normalize_moss_output_headers,
    parse_moss_transcript,
    resolve_model_guardrails,
    run_stage15_stt,
    sanitize_initial_prompt,
    segment_audio_with_vad,
)


# A fine-tuned Anime Whisper with the weights of PyTorch still runs on transformers.
ANIME_PYTORCH_REPO = "someone/anime-whisper-finetune"


def _write_tone_and_silence_wav(path: Path, *, total_seconds: int = 40, sample_rate: int = 16000) -> Path:
    """Writes a 16 kHz mono 16-bit PCM WAV containing continuous speech-level tone so VAD must cap <= max_s."""
    path.parent.mkdir(parents=True, exist_ok=True)
    frames = bytearray()
    for i in range(total_seconds * sample_rate):
        val = int(12000 * math.sin(2.0 * math.pi * 440.0 * (i / sample_rate)))
        frames.extend(struct.pack("<h", val))
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(bytes(frames))
    return path


def test_japanese_default_is_kotoba_v22_and_guardrails_match_model_cards() -> None:
    assert JAPANESE_DEFAULT_MLX_MODEL == KOTOBA_V22_REPO

    kotoba = resolve_model_guardrails(KOTOBA_V22_REPO, "mlxWhisper")
    assert kotoba["backend"] == "transformers_whisper"
    assert kotoba["forces_vad"] is True
    assert kotoba["condition_on_previous_text"] is False
    assert kotoba["default_silence_padding_seconds"] == 0.5
    assert kotoba["blocks_initial_prompt"] is False

    anime = resolve_model_guardrails(ANIME_WHISPER_REPO, "mlxWhisper")
    assert anime["blocks_initial_prompt"] is True
    assert anime["forces_vad"] is True
    assert anime["max_vad_seconds"] == 28
    assert anime["backend"] == "mlx_whisper"
    assert anime["no_repeat_ngram_size"] is None
    assert anime["condition_on_previous_text"] is False

    qwen3 = resolve_model_guardrails(QWEN3_ASR_MLX_REPO, "mlxWhisper")
    assert qwen3["backend"] == "qwen3_asr_mlx"
    assert qwen3["forces_vad"] is True
    assert qwen3["max_vad_seconds"] == 28
    assert qwen3["requires_trust_remote_code"] is False
    assert qwen3["per_cue_slicing"] is True

    # Retired non-MLX HF ID migrates seamlessly to MLX without trust_remote_code
    qwen3_legacy = resolve_model_guardrails("jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf", "mlxWhisper")
    assert qwen3_legacy["backend"] == "qwen3_asr_mlx"
    assert qwen3_legacy["requires_trust_remote_code"] is False

    haas_mlx = resolve_model_guardrails(HAAS_MLX_REPO, "mlxWhisper")
    assert haas_mlx["backend"] == "haas_mlx"
    assert haas_mlx["is_linux_cuda_only"] is False

    haas_cuda_local = resolve_model_guardrails(HAAS_CUDA_REPO, "mlxWhisper")
    assert haas_cuda_local["is_linux_cuda_only"] is True
    haas_cuda_lan = resolve_model_guardrails(HAAS_CUDA_REPO, "remoteLAN")
    assert haas_cuda_lan["is_linux_cuda_only"] is False

    moss = resolve_model_guardrails(MOSS_DIARIZE_REPO, "mlxWhisper")
    assert moss["backend"] == "moss_diarize_mlx"
    assert moss["requires_trust_remote_code"] is False
    assert moss["recommended_chunk_seconds"] == 120
    assert moss["repetition_penalty"] == 1.10
    assert moss["do_sample"] is False
    assert moss["supports_diarization"] is True


def test_anime_whisper_hard_blocks_initial_prompt() -> None:
    assert sanitize_initial_prompt("Veda, Celestial Being", ANIME_WHISPER_REPO) is None
    assert sanitize_initial_prompt("Veda, Celestial Being", HAAS_MLX_REPO) is None
    assert sanitize_initial_prompt("Veda, Celestial Being", KOTOBA_V22_REPO) == "Veda, Celestial Being"


def test_official_haas_cuda_repo_is_blocked_locally_on_macos(tmp_path: Path) -> None:
    wav_path = _write_tone_and_silence_wav(tmp_path / "audio.wav", total_seconds=2)
    with pytest.raises(Stage15ProviderError) as exc:
        run_stage15_stt(
            {
                "jobID": "haas-cuda-guard",
                "audioWavPath": str(wav_path),
                "sourceLanguage": "jpn",
                "engine": "mlxWhisper",
                "model": HAAS_CUDA_REPO,
                "outputDir": str(tmp_path / "out"),
            }
        )
    assert "Linux/CUDA" in str(exc.value)
    assert HAAS_MLX_REPO in str(exc.value)


def test_moss_header_normalization_and_bracket_parsing() -> None:
    raw = "[[S01]] [00:01.200][[S01]] 目標を確認した！ [00:03.400] [00:03.800][[[S02]]] 了解、突入する！ [00:05.900]"
    cleaned = normalize_moss_output_headers(raw)
    assert "[[" not in cleaned
    assert "]]" not in cleaned
    assert "[S01]" in cleaned and "[S02]" in cleaned

    segs = parse_moss_transcript(
        "[00:01.200][[S01]]目標を確認した！[00:03.400]\n[00:03.800][S02]了解、突入する！[00:05.900]",
        default_language="jpn",
        offset_ms=1000,
    )
    assert len(segs) == 2
    assert segs[0]["speakerLabel"] == "S01"
    assert segs[0]["startMs"] == 2200
    assert segs[0]["endMs"] == 4400
    assert segs[0]["text"] == "目標を確認した！"
    assert segs[1]["speakerLabel"] == "S02"
    assert segs[1]["startMs"] == 4800
    assert segs[1]["endMs"] == 6900


def test_vad_presegmentation_caps_every_utterance_under_28s_and_tracks_padding(tmp_path: Path) -> None:
    wav_path = _write_tone_and_silence_wav(tmp_path / "long_speech.wav", total_seconds=40)
    specs = segment_audio_with_vad(
        wav_path,
        tmp_path / "vad",
        max_segment_seconds=28,
        silence_padding_seconds=0.5,
    )
    assert len(specs) >= 2
    for sp in specs:
        assert (sp.end_offset_ms - sp.start_offset_ms) <= 28_000
        assert sp.pad_ms == 500
        assert Path(sp.path).is_file()


class _GenerationConfig:
    """Only the names this run touches. transformers 5.26 lists `no_repeat_ngram_size` here, not on `generate`."""

    no_repeat_ngram_size = None
    repetition_penalty = None


class _Seq2SeqModel:
    """As strict as transformers 5.26: a name that is neither an argument nor a generation setting raises."""

    config = types.SimpleNamespace(_name_or_path="")

    def __init__(self) -> None:
        self.generation_config = _GenerationConfig()
        self.calls: list[dict[str, Any]] = []

    def to(self, _device: str) -> "_Seq2SeqModel":
        return self

    def _run(self, given: dict[str, Any], kwargs: dict[str, Any]) -> None:
        if unused := [name for name in kwargs if not hasattr(self.generation_config, name)]:
            raise ValueError(
                f"The following `model_kwargs` are not used by the model: {unused} "
                "(note: typos in the generate arguments will also show up in this list)"
            )
        self.calls.append({name: value for name, value in {**given, **kwargs}.items() if value is not None})

    def generate(self, input_features=None, language=None, task=None, return_timestamps=None, **kwargs):
        self._run({"language": language, "task": task, "return_timestamps": return_timestamps}, kwargs)


class _WhisperModel(_Seq2SeqModel):
    def generate(self, input_features=None, generation_config=None, return_timestamps=None, task=None, language=None,
                 prompt_ids=None, condition_on_prev_tokens=None, temperature=None, **kwargs):
        self._run({"language": language, "task": task, "return_timestamps": return_timestamps, "prompt_ids": prompt_ids,
                   "condition_on_prev_tokens": condition_on_prev_tokens, "temperature": temperature}, kwargs)


def _install_transformers(monkeypatch: pytest.MonkeyPatch, model: _Seq2SeqModel) -> None:
    class Processor:
        tokenizer = feature_extractor = None

        def get_prompt_ids(self, text: str, return_tensors: str) -> Any:
            return types.SimpleNamespace(to=lambda _device: f"ids:{text}")

    def pipeline(_task: str, *, model: _Seq2SeqModel, **_: Any) -> Any:
        def run(_path: str, *, generate_kwargs: dict[str, Any], return_timestamps: bool) -> dict[str, Any]:
            model.generate(object(), return_timestamps=return_timestamps, **generate_kwargs)
            return {"text": "行くぞ", "chunks": [{"text": "行くぞ", "timestamp": (0.0, 1.0)}]}
        return run

    torch = types.ModuleType("torch")
    torch.backends = types.SimpleNamespace(mps=types.SimpleNamespace(is_available=lambda: False))
    torch.float16, torch.float32 = "float16", "float32"
    transformers = types.ModuleType("transformers")
    transformers.AutoProcessor = types.SimpleNamespace(from_pretrained=lambda _model: Processor())
    transformers.AutoModelForSpeechSeq2Seq = types.SimpleNamespace(from_pretrained=lambda _model, **_: model)
    transformers.pipeline = pipeline
    monkeypatch.setitem(sys.modules, "torch", torch)
    monkeypatch.setitem(sys.modules, "transformers", transformers)
    monkeypatch.setitem(sys.modules, "silero_vad", None)


def _extract(tmp_path: Path, model: str, **payload: Any) -> dict[str, Any]:
    wav_path = _write_tone_and_silence_wav(tmp_path / "audio.wav", total_seconds=2)
    return run_stage15_stt({"jobID": "guardrails", "audioWavPath": str(wav_path), "sourceLanguage": "jpn", "engine": "mlxWhisper",
                            "model": model, "outputDir": str(tmp_path / "out"), **payload})


def test_transformers_whisper_rejects_the_mlx_whisper_name() -> None:
    """The reported failure: transformers has this guardrail under another name and raises on this one."""
    with pytest.raises(ValueError, match=r"`model_kwargs` are not used by the model: \['condition_on_previous_text'\]"):
        _WhisperModel().generate(object(), language="ja", task="transcribe", condition_on_previous_text=False)


@pytest.mark.parametrize(("repo", "ngram"), [(ANIME_PYTORCH_REPO, 5), (KOTOBA_V22_REPO, None)])
def test_transformers_whisper_extracts_with_its_guardrails_on(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, repo: str, ngram: int | None,
) -> None:
    model = _WhisperModel()
    _install_transformers(monkeypatch, model)

    result = _extract(tmp_path, repo)

    assert [segment["text"] for segment in result["segments"]] == ["行くぞ"]
    assert model.calls, "the model never ran"
    for call in model.calls:
        assert "condition_on_previous_text" not in call
        assert call["condition_on_prev_tokens"] is False
        assert call.get("no_repeat_ngram_size") == ngram
        assert call["task"] == "transcribe"
        assert "prompt_ids" not in call


def test_a_model_without_a_guardrail_runs_and_logs_it(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture,
) -> None:
    model = _Seq2SeqModel()
    _install_transformers(monkeypatch, model)

    assert _extract(tmp_path, ANIME_PYTORCH_REPO)["segments"]
    assert "condition_on_prev_tokens" not in model.calls[0]
    assert model.calls[0]["no_repeat_ngram_size"] == 5
    assert "condition_on_prev_tokens" in caplog.text


def test_a_required_setting_is_never_filtered(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    class NoLanguage(_WhisperModel):
        def generate(self, input_features=None, return_timestamps=None, condition_on_prev_tokens=None, **kwargs):
            self._run({}, kwargs)

    _install_transformers(monkeypatch, NoLanguage())
    with pytest.raises(ValueError, match="language"):
        _extract(tmp_path, ANIME_PYTORCH_REPO)


def _install_mlx_whisper(monkeypatch: pytest.MonkeyPatch, transcribe: Any) -> None:
    module = types.ModuleType("mlx_whisper")
    module.transcribe = transcribe
    monkeypatch.setitem(sys.modules, "mlx_whisper", module)


def test_mlx_whisper_keeps_its_own_guardrail_name_and_the_vocabulary(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[dict[str, Any]] = []

    def transcribe(audio, *, path_or_hf_repo="", condition_on_previous_text=True, initial_prompt=None, word_timestamps=False, **decode_options):
        calls.append({"repo": path_or_hf_repo, "context": condition_on_previous_text, "prompt": initial_prompt,
                      "words": word_timestamps, **decode_options})
        return {"segments": [{"start": 0.0, "end": 1.0, "text": "行くぞ"}]}

    _install_mlx_whisper(monkeypatch, transcribe)
    _extract(tmp_path, "mlx-community/whisper-large-v3-turbo", glossary=[{"term": "刹那"}])

    assert calls[0]["context"] is False
    assert calls[0]["words"] is True
    assert calls[0]["prompt"] == "刹那"


def test_mlx_whisper_does_not_hide_a_type_error(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    """A blanket retry used to answer any TypeError by dropping the show's vocabulary without a word."""
    calls: list[str] = []

    def transcribe(audio, *, path_or_hf_repo="", condition_on_previous_text=True, initial_prompt=None, word_timestamps=False, **decode_options):
        calls.append(path_or_hf_repo)
        raise TypeError("unsupported operand type")

    _install_mlx_whisper(monkeypatch, transcribe)
    with pytest.raises(TypeError, match="unsupported operand"):
        _extract(tmp_path, "mlx-community/whisper-large-v3-turbo")
    assert len(calls) == 1

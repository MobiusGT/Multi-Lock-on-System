from __future__ import annotations

import math
import struct
import wave
from pathlib import Path

import pytest

from multi_lock_on_system_worker.stage15_stt import (
    ANIME_WHISPER_REPO,
    HAAS_CUDA_REPO,
    HAAS_MLX_REPO,
    JAPANESE_DEFAULT_MLX_MODEL,
    KOTOBA_V22_REPO,
    MOSS_DIARIZE_REPO,
    QWEN3_ASR_ANIME_REPO,
    Stage15ProviderError,
    normalize_moss_output_headers,
    parse_moss_transcript,
    resolve_model_guardrails,
    run_stage15_stt,
    sanitize_initial_prompt,
    segment_audio_with_vad,
)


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
    assert anime["no_repeat_ngram_size"] == 5
    assert anime["condition_on_previous_text"] is False

    qwen3 = resolve_model_guardrails(QWEN3_ASR_ANIME_REPO, "mlxWhisper")
    assert qwen3["backend"] == "qwen3_asr_hf"
    assert qwen3["forces_vad"] is True
    assert qwen3["max_vad_seconds"] == 28
    assert qwen3["requires_trust_remote_code"] is True

    haas_mlx = resolve_model_guardrails(HAAS_MLX_REPO, "mlxWhisper")
    assert haas_mlx["backend"] == "haas_mlx"
    assert haas_mlx["is_linux_cuda_only"] is False

    haas_cuda_local = resolve_model_guardrails(HAAS_CUDA_REPO, "mlxWhisper")
    assert haas_cuda_local["is_linux_cuda_only"] is True
    haas_cuda_lan = resolve_model_guardrails(HAAS_CUDA_REPO, "remoteLAN")
    assert haas_cuda_lan["is_linux_cuda_only"] is False

    moss = resolve_model_guardrails(MOSS_DIARIZE_REPO, "mlxWhisper")
    assert moss["backend"] == "moss_diarize_hf"
    assert moss["requires_trust_remote_code"] is True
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

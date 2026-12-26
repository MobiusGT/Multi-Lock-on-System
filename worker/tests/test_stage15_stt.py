from __future__ import annotations

import json
import sys
import types
import wave
from pathlib import Path

from multi_lock_on_system_worker import stage15_stt
from multi_lock_on_system_worker.rate_limit import RateLimitError
from multi_lock_on_system_worker.stage15_stt import (
    JAPANESE_DEFAULT_MLX_MODEL,
    MULTILINGUAL_FALLBACK_MLX_MODEL,
    merge_chunk_segments,
    normalize_stt_segments,
    resolve_stt_model,
    run_stage15_stt,
    split_wav_chunks,
)


def _write_pcm_wav(path: Path, *, duration_seconds: int, sample_rate: int = 16000) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        # 16-bit silence PCM frames (2 bytes per sample)
        wf.writeframes(b"\x00\x00" * (sample_rate * duration_seconds))
    return path


def test_resolve_stt_model_defaults_to_kotoba_for_japanese_and_turbo_otherwise() -> None:
    assert resolve_stt_model("mlxWhisper", "", "jpn") == JAPANESE_DEFAULT_MLX_MODEL
    assert resolve_stt_model("mlxWhisper", "auto", "ja") == JAPANESE_DEFAULT_MLX_MODEL
    assert resolve_stt_model("mlxWhisper", "", "eng") == MULTILINGUAL_FALLBACK_MLX_MODEL
    assert resolve_stt_model("mlxWhisper", "", "kor") == MULTILINGUAL_FALLBACK_MLX_MODEL
    assert resolve_stt_model("cloudSTT", "", "jpn") == "gemini-transcribe-1"


def test_normalize_stt_segments_unifies_all_provider_formats() -> None:
    raw = [
        # mlx-whisper / faster-whisper float seconds with words
        {
            "start": 0.5,
            "end": 2.25,
            "text": "目標を駆逐する。",
            "words": [{"word": "目標", "start": 0.5, "end": 1.1, "probability": 0.96}],
        },
        # whisper.cpp offsets in ms
        {
            "offsets": {"from": 2500, "to": 4100},
            "text": "ロックオン、発進！",
        },
        # Gemini / canonical ms keys with clock string
        {
            "start_ms": "00:04.500",
            "end_ms": "00:06.200",
            "text": "トランザム起動。",
        },
    ]

    normalized = normalize_stt_segments(raw, default_language="ja")
    assert len(normalized) == 3
    assert [s["language"] for s in normalized] == ["jpn", "jpn", "jpn"]
    assert normalized[0]["startMs"] == 500 and normalized[0]["endMs"] == 2250
    assert normalized[0]["words"][0]["word"] == "目標"
    assert normalized[0]["words"][0]["startMs"] == 500
    assert normalized[1]["startMs"] == 2500 and normalized[1]["endMs"] == 4100
    assert normalized[2]["startMs"] == 4500 and normalized[2]["endMs"] == 6200


def test_wav_chunk_split_and_drift_free_overlap_merge(tmp_path: Path) -> None:
    # 125-second 16 kHz mono WAV split into 60s chunks with 5s overlap -> 3 chunks (0..60s, 55..115s, 110..125s)
    wav_path = _write_pcm_wav(tmp_path / "audio.wav", duration_seconds=125)
    chunks = split_wav_chunks(wav_path, tmp_path / "chunks", chunk_duration_seconds=60, overlap_seconds=5)
    assert len(chunks) == 3
    assert chunks[0].start_offset_ms == 0 and chunks[0].end_offset_ms == 60_000
    assert chunks[1].start_offset_ms == 55_000 and chunks[1].end_offset_ms == 115_000
    assert chunks[2].start_offset_ms == 110_000 and chunks[2].end_offset_ms == 125_000

    # Simulate duplicate spoken line inside the 55s..60s overlap window (local 56s..58s in chunk 0, 1s..3s in chunk 1)
    c0 = normalize_stt_segments(
        [{"start_ms": 1000, "end_ms": 3000, "text": "開始する"}, {"start_ms": 56_000, "end_ms": 58_000, "text": "境界のセリフ"}],
        default_language="jpn",
        offset_ms=chunks[0].start_offset_ms,
    )
    c1 = normalize_stt_segments(
        [{"start_ms": 1000, "end_ms": 3000, "text": "境界のセリフ"}, {"start_ms": 50_000, "end_ms": 52_000, "text": "後半のセリフ"}],
        default_language="jpn",
        offset_ms=chunks[1].start_offset_ms,
    )
    c2 = normalize_stt_segments(
        [{"start_ms": 8000, "end_ms": 10_000, "text": "最後のセリフ"}],
        default_language="jpn",
        offset_ms=chunks[2].start_offset_ms,
    )

    merged = merge_chunk_segments([(chunks[0], c0), (chunks[1], c1), (chunks[2], c2)], overlap_seconds=5)
    texts = [s["text"] for s in merged]
    assert texts == ["開始する", "境界のセリフ", "後半のセリフ", "最後のセリフ"]
    # Zero drift: chunk 2's 8000ms segment lands at exact global 118,000ms
    assert merged[-1]["startMs"] == 118_000
    assert merged[-1]["endMs"] == 120_000


def test_cloud_stt_checkpoints_chunks_and_resumes_after_daily_quota_pause(tmp_path: Path, monkeypatch) -> None:
    wav_path = _write_pcm_wav(tmp_path / "episode.wav", duration_seconds=125)
    # Gemini uploads audio whole until it exceeds 14 min (diarized) or 8 h; pin a 3-chunk schedule so the
    # per-chunk checkpoint and resume path stays covered without writing a 30-minute WAV.
    monkeypatch.setattr(
        stage15_stt,
        "_gemini_chunks",
        lambda path, directory, _diarization: split_wav_chunks(
            path, directory, chunk_duration_seconds=50, overlap_seconds=0
        ),
    )
    out_dir = tmp_path / "stage15"
    calls: list[int] = []

    def flaky_provider(spec, _engine, _model):
        calls.append(spec.chunk_index)
        if spec.chunk_index == 1:
            raise RateLimitError("Quota exceeded for GenerateRequestsPerDay", quota_scope="daily")
        return json.dumps({"segments": [{"start_ms": 8000, "end_ms": 10000, "text": f"Chunk {spec.chunk_index}"}]})

    paused_result = run_stage15_stt(
        {
            "jobID": "job-q",
            "audioWavPath": str(wav_path),
            "sourceLanguage": "jpn",
            "engine": "cloudSTT",
            "model": "gemini-transcribe-1",
            "chunkDurationSeconds": 60,
            "chunkOverlapSeconds": 5,
            "outputDir": str(out_dir),
            "dailyQuotaAction": "pause",
        },
        provider_call=flaky_provider,
        sleep_fn=lambda _s: None,
    )

    assert paused_result["pausedRateLimited"] is True
    assert paused_result["completedBatches"] == 1
    assert paused_result["totalBatches"] == 3
    assert (out_dir / "batches" / "batch_001.json").is_file()

    # Resume: chunk 0 is loaded from disk checkpoint (zero duplicate API call!), chunks 1 & 2 finish cleanly
    resumed_calls: list[int] = []

    def healthy_provider(spec, _engine, _model):
        resumed_calls.append(spec.chunk_index)
        return json.dumps({"segments": [{"start_ms": 8000, "end_ms": 10000, "text": f"Chunk {spec.chunk_index}"}]})

    resumed_result = run_stage15_stt(
        {
            "jobID": "job-q",
            "audioWavPath": str(wav_path),
            "sourceLanguage": "jpn",
            "engine": "cloudSTT",
            "model": "gemini-transcribe-1",
            "chunkDurationSeconds": 60,
            "chunkOverlapSeconds": 5,
            "outputDir": str(out_dir),
            "dailyQuotaAction": "pause",
        },
        provider_call=healthy_provider,
        sleep_fn=lambda _s: None,
    )

    assert resumed_result["pausedRateLimited"] is False
    assert resumed_calls == [1, 2]
    assert [s["text"] for s in resumed_result["segments"]] == ["Chunk 0", "Chunk 1", "Chunk 2"]
    assert (out_dir / "stt.json").is_file()


def test_mlx_whisper_releases_mlx_metal_cache_on_exit(tmp_path: Path, monkeypatch) -> None:
    wav_path = _write_pcm_wav(tmp_path / "short.wav", duration_seconds=2)
    cleared = {"called": False}

    fake_mlx_core = types.ModuleType("mlx.core")
    fake_metal = types.SimpleNamespace(clear_cache=lambda: cleared.__setitem__("called", True))
    fake_mlx_core.metal = fake_metal
    monkeypatch.setitem(sys.modules, "mlx.core", fake_mlx_core)

    memory_events: list[str] = []
    res = run_stage15_stt(
        {
            "jobID": "job-mlx",
            "audioWavPath": str(wav_path),
            "sourceLanguage": "jpn",
            "engine": "mlxWhisper",
            "model": "",
            "outputDir": str(tmp_path / "out"),
        },
        provider_call=lambda _spec, _e, _m: [{"start": 0.2, "end": 1.4, "text": "確認完了"}],
        on_memory=lambda report: memory_events.extend(report.actions),
    )

    assert res["model"] == JAPANESE_DEFAULT_MLX_MODEL
    assert res["memoryReleased"] is True
    assert cleared["called"] is True
    assert "mx.metal.clear_cache()" in memory_events


def test_hardsub_japanese_and_romaji_are_available_before_stage2(tmp_path):
    wav = _write_pcm_wav(tmp_path / "line.wav", duration_seconds=2)
    result = run_stage15_stt({
        "jobID": "hardsub", "audioWavPath": str(wav), "sourceLanguage": "jpn", "includeRomaji": True,
        "engine": "mlxWhisper", "model": "", "outputDir": str(tmp_path / "out"),
    }, provider_call=lambda *_: [{"start": 0.2, "end": 1.4, "text": "あおい"}])
    segment = result["segments"][0]
    assert segment["text"] == "あおい" and segment["romanized"].lower() == "aoi"
    assert (segment["startMs"], segment["endMs"]) == (200, 1400)

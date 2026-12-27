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
    SUBTITLE_WINDOW_MAX_MS,
    build_subtitle_windows,
    merge_chunk_segments,
    normalize_stt_segments,
    resolve_stt_model,
    run_stage15_stt,
    slice_subtitle_windows,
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


def test_subtitle_window_padding_merging_and_26s_cap() -> None:
    cues = [
        # Near start: pads to 0 (clamped) .. 2300
        {"cueID": "c1", "startMs": 100, "endMs": 2_000},
        # Padded start 2400 <= 2300 + 800 -> merges into window 0 (0..5300)
        {"cueID": "c2", "startMs": 2_700, "endMs": 5_000},
        # 90-second non-dialogue OP/BGM gap skipped cleanly
        # Dense chain of dialogue cues that exceeds 26 s -> must split strictly <= 26_000 ms
        {"cueID": "c3", "startMs": 95_000, "endMs": 105_000},
        {"cueID": "c4", "startMs": 105_400, "endMs": 115_000},
        {"cueID": "c5", "startMs": 115_400, "endMs": 124_000},
        # Single long cue > 26 s near end of media (200_000 ms) -> splits & clamps end to media_duration_ms
        {"cueID": "c6", "startMs": 165_000, "endMs": 199_900},
    ]

    windows = build_subtitle_windows(cues, media_duration_ms=200_000)
    assert len(windows) == 5
    # Every window strictly <= 26 s and within [0, 200_000]
    for idx, win in enumerate(windows):
        assert win.window_index == idx
        assert 0 <= win.start_ms < win.end_ms <= 200_000
        assert win.duration_ms <= SUBTITLE_WINDOW_MAX_MS

    # Window 0 merged c1 + c2, clamped at 0
    assert (windows[0].start_ms, windows[0].end_ms) == (0, 5_300)
    assert windows[0].cue_ids == ("c1", "c2")

    # 90 s OP/BGM gap skipped: window 1 starts at 94_700, holds c3 + c4 (20.6 s <= 26 s)
    assert (windows[1].start_ms, windows[1].end_ms) == (94_700, 115_300)
    assert windows[1].cue_ids == ("c3", "c4")
    # c5 pushed into independent window 2 so window 1 never exceeds 26 s
    assert (windows[2].start_ms, windows[2].end_ms) == (115_100, 124_300)
    assert windows[2].cue_ids == ("c5",)
    # Long cue c6 split into <= 26 s sub-windows clamped at 200_000 ms
    assert windows[3].start_ms == 164_700 and windows[3].duration_ms == 26_000
    assert windows[4].end_ms == 200_000 and windows[4].duration_ms <= 26_000
    assert windows[3].cue_ids == ("c6",) and windows[4].cue_ids == ("c6",)


def test_subtitle_windowed_stt_remaps_window_start_ms_without_drift(tmp_path: Path) -> None:
    # 180 s WAV; two dialogue islands at 5..9.5 s and 150..152 s, with 140 s silence/BGM skipped.
    wav_path = _write_pcm_wav(tmp_path / "episode.wav", duration_seconds=180)
    cues = [
        {"cueID": "c1", "startMs": 5_000, "endMs": 7_000},
        {"cueID": "c2", "startMs": 7_500, "endMs": 9_500},
        {"cueID": "c3", "startMs": 150_000, "endMs": 152_000},
    ]

    seen_specs = []

    def provider(spec, _engine, _model):
        seen_specs.append(spec)
        # Verify the sliced WAV matches the window duration (never the 180 s full file)
        with wave.open(spec.path, "rb") as wf:
            dur_ms = int(round((wf.getnframes() * 1000.0) / wf.getframerate()))
        assert abs(dur_ms - (spec.end_offset_ms - spec.start_offset_ms)) <= 2
        if spec.window_index == 0:
            return [
                {"start": 0.3, "end": 2.3, "text": "一行目"},
                {"start": 2.8, "end": 4.8, "text": "二行目"},
            ]
        # Window 1 starts at 149_700; include word timestamps and an overrun end timestamp to verify clamping
        return [
            {
                "start": 0.3,
                "end": 5.0,
                "text": "後半のセリフ",
                "words": [
                    {"word": "後半の", "start": 0.3, "end": 1.2},
                    {"word": "セリフ", "start": 1.2, "end": 2.2},
                ],
            }
        ]

    res = run_stage15_stt(
        {
            "jobID": "job-win",
            "audioWavPath": str(wav_path),
            "sourceLanguage": "jpn",
            "engine": "mlxWhisper",
            "model": "",
            "outputDir": str(tmp_path / "stage15"),
            "subtitleCues": cues,
        },
        provider_call=provider,
    )

    assert len(seen_specs) == 2
    assert (seen_specs[0].start_offset_ms, seen_specs[0].end_offset_ms) == (4_700, 9_800)
    assert (seen_specs[1].start_offset_ms, seen_specs[1].end_offset_ms) == (149_700, 152_300)

    segs = res["segments"]
    assert len(segs) == 3
    assert (segs[0]["startMs"], segs[0]["endMs"], segs[0]["windowIndex"]) == (5_000, 7_000, 0)
    assert (segs[1]["startMs"], segs[1]["endMs"], segs[1]["windowIndex"]) == (7_500, 9_500, 0)
    # Zero drift at 2.5 min: 149_700 + 300 = 150_000, overrun end clamped to window end 152_300
    assert (segs[2]["startMs"], segs[2]["endMs"], segs[2]["windowIndex"]) == (150_000, 152_300, 1)
    assert [(w["startMs"], w["endMs"]) for w in segs[2]["words"]] == [
        (150_000, 150_900),
        (150_900, 151_900),
    ]


def test_subtitle_windowed_stt_falls_back_to_full_audio_with_zero_cues(tmp_path: Path) -> None:
    wav_path = _write_pcm_wav(tmp_path / "full.wav", duration_seconds=12)
    seen = []

    def provider(spec, _engine, _model):
        seen.append(spec)
        return [{"start": 1.0, "end": 3.0, "text": "全編音声"}]

    res = run_stage15_stt(
        {
            "jobID": "job-full",
            "audioWavPath": str(wav_path),
            "sourceLanguage": "jpn",
            "engine": "mlxWhisper",
            "model": "",
            "outputDir": str(tmp_path / "stage15"),
            "subtitleCues": [],
        },
        provider_call=provider,
    )

    assert len(seen) == 1
    assert seen[0].window_index is None
    assert (seen[0].start_offset_ms, seen[0].end_offset_ms) == (0, 12_000)
    assert len(res["segments"]) == 1
    assert "windowIndex" not in res["segments"][0]


def test_subtitle_windowed_stt_pause_resume_and_monotonic_progress(tmp_path: Path) -> None:
    wav_path = _write_pcm_wav(tmp_path / "episode.wav", duration_seconds=90)
    cues = [
        {"cueID": "c1", "startMs": 1_000, "endMs": 3_000},
        {"cueID": "c2", "startMs": 30_000, "endMs": 32_000},
        {"cueID": "c3", "startMs": 60_000, "endMs": 62_000},
    ]
    out_dir = tmp_path / "stage15"
    run1_calls: list[int] = []
    run1_progress: list[float] = []

    def cancel_after_first() -> bool:
        return len(run1_calls) >= 1

    try:
        run_stage15_stt(
            {
                "jobID": "job-pr",
                "audioWavPath": str(wav_path),
                "sourceLanguage": "jpn",
                "engine": "mlxWhisper",
                "model": "",
                "outputDir": str(out_dir),
                "subtitleCues": cues,
            },
            provider_call=lambda spec, _e, _m: (
                run1_calls.append(spec.window_index)
                or [{"start": 0.3, "end": 1.8, "text": f"Win {spec.window_index}"}]
            ),
            cancelled=cancel_after_first,
            on_progress=lambda frac, _cur, _tot, _msg: run1_progress.append(frac),
        )
        raise AssertionError("Expected cancellation after window 0")
    except stage15_stt.Stage15ProviderError as exc:
        assert "cancelled" in str(exc).lower()

    assert run1_calls == [0]
    assert run1_progress == sorted(run1_progress)

    # Resume: window 0 reloads from checkpoint with zero re-transcription; windows 1 & 2 finish monotonically
    run2_calls: list[int] = []
    run2_progress: list[float] = []
    res = run_stage15_stt(
        {
            "jobID": "job-pr",
            "audioWavPath": str(wav_path),
            "sourceLanguage": "jpn",
            "engine": "mlxWhisper",
            "model": "",
            "outputDir": str(out_dir),
            "subtitleCues": cues,
        },
        provider_call=lambda spec, _e, _m: (
            run2_calls.append(spec.window_index)
            or [{"start": 0.3, "end": 1.8, "text": f"Win {spec.window_index}"}]
        ),
        on_progress=lambda frac, _cur, _tot, _msg: run2_progress.append(frac),
    )

    assert run2_calls == [1, 2]
    assert run2_progress == sorted(run2_progress)
    assert run2_progress[-1] == 1.0
    assert [s["text"] for s in res["segments"]] == ["Win 0", "Win 1", "Win 2"]
    assert [s["windowIndex"] for s in res["segments"]] == [0, 1, 2]
    assert [s["startMs"] for s in res["segments"]] == [1_000, 30_000, 60_000]


# MARK: - 20n-QA4 Per-Cue Qwen3-ASR MLX Slicing, Repetition Guardrails & HF Removal


def test_qa4_per_cue_windows_clamp_to_neighbor_midpoints_and_isolate_oped_music() -> None:
    cues = [
        {"cueID": "c11", "startMs": 107_482, "endMs": 109_500},
        {"cueID": "c12", "startMs": 109_600, "endMs": 111_800},
        {"cueID": "c13", "startMs": 111_700, "endMs": 113_000},
    ]
    per_cue = stage15_stt.build_per_cue_windows(cues, media_duration_ms=200_000)
    assert len(per_cue) == 3
    assert (per_cue[0].cue_id, per_cue[0].start_ms, per_cue[0].end_ms) == ("c11", 107_282, 109_550)
    assert (per_cue[1].cue_id, per_cue[1].start_ms, per_cue[1].end_ms) == ("c12", 109_550, 111_800)
    assert (per_cue[2].cue_id, per_cue[2].start_ms, per_cue[2].end_ms) == ("c13", 111_700, 113_200)

    # OP/ED music isolation in timestamped merged windows
    mixed = [
        {"cueID": "dlg1", "startMs": 88_000, "endMs": 89_800, "isMusic": False},
        {"cueID": "op1", "startMs": 90_000, "endMs": 93_000, "isMusic": True},
        {"cueID": "op2", "startMs": 93_300, "endMs": 96_000, "isMusic": True},
        {"cueID": "dlg2", "startMs": 96_200, "endMs": 98_000, "isMusic": False},
    ]
    merged = stage15_stt.build_subtitle_windows(mixed, media_duration_ms=200_000)
    assert [w.cue_ids for w in merged] == [("dlg1",), ("op1", "op2"), ("dlg2",)]
    assert merged[0].end_ms <= 89_900 and merged[1].start_ms >= 89_900
    assert merged[1].end_ms <= 96_100 and merged[2].start_ms >= 96_100


def test_qa4_qwen3_mlx_transcribes_per_cue_1_to_1_with_scaled_max_tokens_and_exact_wav_offsets(
    tmp_path: Path, monkeypatch
) -> None:
    import struct
    import types

    # Write a 12 s 16 kHz mono WAV with distinct amplitude encoded per second so sliced audio is verifiable
    wav_path = tmp_path / "episode.wav"
    sr = 16_000
    samples = bytearray()
    for sec in range(12):
        amp = (sec + 1) * 1_500
        samples.extend(struct.pack("<h", amp) * sr)
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(bytes(samples))

    model_dir = tmp_path / "mobiusNT--Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16"
    model_dir.mkdir(parents=True)
    (model_dir / "config.json").write_text('{"model_type": "qwen3_asr"}', encoding="utf-8")
    (model_dir / "model.safetensors").write_bytes(b"weights")

    calls: list[dict] = []

    def fake_generate(audio, *, language, max_tokens=512, repetition_penalty=None, repetition_context_size=100, temperature=0.0, top_p=1.0):
        # Recover which second this audio slice came from using mean amplitude
        mean_val = float(audio.mean()) * 32768.0
        calls.append({
            "samples": len(audio),
            "max_tokens": max_tokens,
            "rep_pen": repetition_penalty,
            "temp": temperature,
            "mean_amp": mean_val,
        })
        idx = len(calls)
        return types.SimpleNamespace(text=f"セリフ{idx}", language="Japanese")

    monkeypatch.setattr(stage15_stt, "_load_mlx_audio", lambda _p, _n: types.SimpleNamespace(generate=fake_generate))

    cues = [
        {"cueID": "cue-011", "startMs": 2_000, "endMs": 4_000},
        {"cueID": "cue-012", "startMs": 4_100, "endMs": 6_000},
    ]
    res = run_stage15_stt(
        {
            "jobID": "qa4-qwen3-per-cue",
            "audioWavPath": str(wav_path),
            "sourceLanguage": "jpn",
            "engine": "mlxWhisper",
            "model": str(model_dir),
            "asrFamily": "qwen3-asr-ja-anime-mlx",
            "outputDir": str(tmp_path / "stage15"),
            "subtitleCues": cues,
        }
    )

    # Strictly 2 independent per-cue calls (NOT merged into one multi-cue window!)
    assert len(calls) == 2
    assert calls[0]["max_tokens"] < 100 and calls[1]["max_tokens"] < 100
    assert calls[0]["rep_pen"] == 1.08 and calls[0]["temp"] == 0.0
    # Cue 1 covers ~[1.80, 4.05] s -> mean amplitude around seconds 2..4 (much lower than Cue 2 at seconds 4..6)
    assert calls[1]["mean_amp"] > calls[0]["mean_amp"] + 1500.0

    segs = res["segments"]
    assert len(segs) == 2
    assert (segs[0]["cueID"], segs[0]["text"], segs[0]["startMs"], segs[0]["endMs"]) == ("cue-011", "セリフ1", 1_800, 4_050)
    assert (segs[1]["cueID"], segs[1]["text"], segs[1]["startMs"], segs[1]["endMs"]) == ("cue-012", "セリフ2", 4_050, 6_200)


def test_qa4_qwen3_degenerate_repetition_detector_retry_and_drop(tmp_path: Path) -> None:
    import types

    assert stage15_stt.is_degenerate_asr_repetition("ァ" * 40) is True
    assert stage15_stt.is_degenerate_asr_repetition("ー" * 15) is True
    assert stage15_stt.is_degenerate_asr_repetition("たたた" * 10) is True
    assert stage15_stt.is_degenerate_asr_repetition("待って、待ってよ！行かないで！") is False
    assert stage15_stt.qwen_max_tokens_for_duration(2_000) == 48
    assert stage15_stt.qwen_max_tokens_for_duration(26_000) == 432

    wav_path = _write_pcm_wav(tmp_path / "clip.wav", duration_seconds=2)
    # Write non-zero PCM so silence filter does not skip it
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(16_000)
        wf.writeframes(b"\x00\x10" * 32_000)

    spec = stage15_stt.AudioChunkSpec(0, 10_000, 12_000, str(wav_path), cue_id="cue-bgm")

    # Case 1: First pass loops katakana, retry with stronger penalty & temperature recovers clean line
    seen_kwargs: list[dict] = []

    def recover_generate(audio, *, language, max_tokens=512, repetition_penalty=None, repetition_context_size=100, temperature=0.0, top_p=1.0):
        seen_kwargs.append({"max_tokens": max_tokens, "rep": repetition_penalty, "temp": temperature, "top_p": top_p})
        if len(seen_kwargs) == 1:
            return types.SimpleNamespace(text="ァ" * 60, language="Japanese")
        return types.SimpleNamespace(text="本当に行くの？", language="Japanese")

    recovered = stage15_stt._qwen_window(
        spec,
        types.SimpleNamespace(generate=recover_generate),
        stage15_stt._qwen_options(recover_generate, []),
    )
    assert recovered is not None and recovered["text"] == "本当に行くの？" and recovered["cueID"] == "cue-bgm"
    assert len(seen_kwargs) == 2
    assert seen_kwargs[0]["max_tokens"] == 48
    assert seen_kwargs[1]["rep"] == 1.25 and seen_kwargs[1]["temp"] == 0.2 and seen_kwargs[1]["top_p"] == 0.9

    # Case 2: Both passes still loop on pure BGM/noise -> dropped cleanly (returns None, zero katakana spam)
    def always_loop(audio, *, language, max_tokens=512, repetition_penalty=None, temperature=0.0, top_p=1.0):
        return types.SimpleNamespace(text="ァ" * 80, language="Japanese")

    dropped = stage15_stt._qwen_window(
        spec,
        types.SimpleNamespace(generate=always_loop),
        stage15_stt._qwen_options(always_loop, []),
    )
    assert dropped is None

    # Zero HF Qwen3 model references remain, and legacy HF ID migrates cleanly to MLX
    assert not hasattr(stage15_stt, "QWEN3_ASR_ANIME_REPO")
    assert not hasattr(stage15_stt, "_call_qwen3_asr_hf")
    assert (
        stage15_stt.resolve_stt_model("mlxWhisper", "jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf", "jpn")
        == stage15_stt.QWEN3_ASR_MLX_REPO
    )


# MARK: - 20n-QA8 Cues at the same time, and re-runs after retiming


def _qa8_payload(tmp_path: Path, cues: list[dict], **extra) -> dict:
    return {
        "jobID": "qa8",
        "audioWavPath": str(tmp_path / "missing.wav"),
        "sourceLanguage": "jpn",
        "engine": "mlxWhisper",
        "model": "mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16",
        "outputDir": str(tmp_path / "stage15"),
        "subtitleCues": cues,
        **extra,
    }


def test_qa8_cues_at_the_same_time_keep_a_segment_each(tmp_path: Path) -> None:
    cues = [{"cueID": name, "startMs": 90_000, "endMs": 94_000} for name in ("lyric", "translation")]
    res = run_stage15_stt(_qa8_payload(tmp_path, cues), provider_call=lambda *_: [{"start": 0, "end": 4, "text": "雲を叩けば"}])
    segs = res["segments"]
    assert sorted(s["cueID"] for s in segs) == ["lyric", "translation"]
    assert len({s["id"] for s in segs}) == 2


def test_qa8_partial_rerun_transcribes_only_the_named_cues_between_their_neighbors(tmp_path: Path) -> None:
    cues = [
        {"cueID": "a", "startMs": 1_000, "endMs": 2_000},
        {"cueID": "b", "startMs": 2_100, "endMs": 3_000},
        {"cueID": "c", "startMs": 3_100, "endMs": 4_000},
    ]
    seen = []

    def provider(spec, _engine, _model):
        seen.append((spec.cue_id, spec.start_offset_ms, spec.end_offset_ms))
        return [{"start": 0, "end": 0.5, "text": "待って"}]

    whole = run_stage15_stt(_qa8_payload(tmp_path, cues), provider_call=provider)
    stored = (tmp_path / "stage15" / "stt.json").read_bytes()
    assert [cue for cue, _, _ in seen] == ["a", "b", "c"]
    full_window = seen[1]

    seen.clear()
    partial = run_stage15_stt(_qa8_payload(tmp_path, cues, transcribeCueIDs=["b"]), provider_call=provider)
    # The window is the one of a full run, so it still ends halfway to both neighbors.
    assert seen == [full_window] == [("b", 2_050, 3_050)]
    assert partial["segments"] == [s for s in whole["segments"] if s["cueID"] == "b"]
    # The app merges the cues, so the whole transcript is still there.
    assert (tmp_path / "stage15" / "stt.json").read_bytes() == stored

    # A cue outside the audio never turns into a run over the whole episode.
    seen.clear()
    assert run_stage15_stt(_qa8_payload(tmp_path, cues, transcribeCueIDs=["gone"]), provider_call=provider)["segments"] == []
    assert not seen

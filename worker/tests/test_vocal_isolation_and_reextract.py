"""Unit tests for 12-22 opt-in local vocal isolation and selective re-extraction handlers."""

from __future__ import annotations

import io
import json
import math
import wave
from pathlib import Path

import numpy as np
import pytest
from PIL import Image

from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.protocol import ProtocolError, parse_request_line
from multi_lock_on_system_worker.selective_reextract import (
    SelectiveReextractError,
    compute_temporal_median_png,
    run_selective_reextract,
)
from multi_lock_on_system_worker.stage15_stt import run_stage15_stt
from multi_lock_on_system_worker.vocal_isolation import (
    VocalIsolationError,
    isolate_vocals,
    isolate_vocals_spectral,
    prepare_karaoke_dry_stem,
    read_wav_stereo_f32,
    resolve_local_audio_model_dir,
)


def _write_stereo_wav(path: Path, left: np.ndarray, right: np.ndarray, sample_rate: int = 16_000) -> Path:
    interleaved = np.empty(left.size * 2, dtype=np.float32)
    interleaved[0::2] = np.clip(left, -1.0, 1.0)
    interleaved[1::2] = np.clip(right, -1.0, 1.0)
    pcm16 = np.round(interleaved * 32767.0).astype("<i2")
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm16.tobytes())
    return path


def _read_mono_wav(path: Path) -> tuple[np.ndarray, int]:
    with wave.open(str(path), "rb") as wf:
        assert wf.getnchannels() == 1
        assert wf.getsampwidth() == 2
        rate = wf.getframerate()
        raw = wf.readframes(wf.getnframes())
    return np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0, rate


def _band_power(signal: np.ndarray, sample_rate: int, f_low: float, f_high: float) -> float:
    spec = np.fft.rfft(signal * np.hanning(signal.size))
    freqs = np.fft.rfftfreq(signal.size, d=1.0 / sample_rate)
    mask = (freqs >= f_low) & (freqs <= f_high)
    return float(np.sum(np.abs(spec[mask]) ** 2))


def test_spectral_vocal_focus_improves_snr_and_preserves_rate_and_duration(tmp_path: Path) -> None:
    sample_rate = 16_000
    duration_sec = 2.0
    n_samples = int(sample_rate * duration_sec)
    t = np.arange(n_samples, dtype=np.float32) / float(sample_rate)

    # Center-panned vocal tone at 500 Hz (modulated so it's not stationary across all frames)
    envelope = (0.5 + 0.5 * np.sin(2.0 * math.pi * 2.5 * t)).astype(np.float32)
    vocal = 0.35 * envelope * np.sin(2.0 * math.pi * 500.0 * t).astype(np.float32)

    # Panned BGM noise/chords concentrated in left channel + high-frequency panned band (2400 Hz)
    rng = np.random.default_rng(42)
    bgm_left = 0.30 * np.sin(2.0 * math.pi * 2400.0 * t).astype(np.float32) + 0.12 * rng.standard_normal(n_samples).astype(np.float32)
    bgm_right = -0.25 * np.sin(2.0 * math.pi * 2400.0 * t).astype(np.float32) + 0.12 * rng.standard_normal(n_samples).astype(np.float32)

    left = vocal + bgm_left
    right = vocal + bgm_right
    raw_wav = _write_stereo_wav(tmp_path / "source.wav", left, right, sample_rate=sample_rate)
    raw_bytes_before = raw_wav.read_bytes()

    out_wav_1 = tmp_path / "isolated_1.wav"
    out_wav_2 = tmp_path / "isolated_2.wav"
    isolate_vocals_spectral(raw_wav, out_wav_1, allowed_roots=[tmp_path])
    isolate_vocals_spectral(raw_wav, out_wav_2, allowed_roots=[tmp_path])

    # Deterministic output & raw source untouched
    assert out_wav_1.read_bytes() == out_wav_2.read_bytes()
    assert raw_wav.read_bytes() == raw_bytes_before

    iso_samples, out_rate = _read_mono_wav(out_wav_1)
    assert out_rate == sample_rate
    assert iso_samples.size == n_samples

    # Compare vocal-band (450-550 Hz) vs BGM-band (2200-2600 Hz) SNR before (mono mixdown) vs after
    mono_mix = 0.5 * (left + right)
    snr_before = _band_power(mono_mix, sample_rate, 450.0, 550.0) / max(
        1e-12, _band_power(mono_mix, sample_rate, 2200.0, 2600.0)
    )
    snr_after = _band_power(iso_samples, sample_rate, 450.0, 550.0) / max(
        1e-12, _band_power(iso_samples, sample_rate, 2200.0, 2600.0)
    )
    assert snr_after > snr_before * 4.0


def test_spectral_vocal_focus_rejects_symlink_and_out_of_root(tmp_path: Path) -> None:
    allowed = tmp_path / "allowed"
    outside = tmp_path / "outside"
    allowed.mkdir()
    outside.mkdir()

    t = np.zeros(1600, dtype=np.float32)
    outside_wav = _write_stereo_wav(outside / "secret.wav", t, t)
    symlink_wav = allowed / "link.wav"
    symlink_wav.symlink_to(outside_wav)

    with pytest.raises(VocalIsolationError):
        isolate_vocals_spectral(symlink_wav, allowed / "out.wav", allowed_roots=[allowed])

    with pytest.raises(VocalIsolationError):
        isolate_vocals_spectral(outside_wav, allowed / "out.wav", allowed_roots=[allowed])

    with pytest.raises(VocalIsolationError):
        isolate_vocals_spectral(Path(str(allowed) + "/../outside/secret.wav"), allowed / "out.wav", allowed_roots=[allowed])


def test_neural_if_installed_falls_back_cleanly_when_unavailable(tmp_path: Path) -> None:
    t = np.linspace(0, 0.5, 8000, dtype=np.float32)
    vocal = 0.3 * np.sin(2.0 * math.pi * 440.0 * t).astype(np.float32)
    wav = _write_stereo_wav(tmp_path / "ep01.wav", vocal, vocal)

    res = isolate_vocals(
        wav,
        tmp_path / "vocal_isolated",
        mode="neural_if_installed",
        allowed_roots=[tmp_path],
        detect_fn=lambda: None,
    )
    assert res.applied is True
    assert res.backend == "spectral_vocal_focus"
    assert res.warning is not None
    assert "not installed" in res.warning.lower()
    assert res.output_wav_path.is_file()
    assert res.output_wav_path.parent == (tmp_path / "vocal_isolated").resolve()


def test_stage15_stt_applies_vocal_isolation_into_confined_subdir(tmp_path: Path) -> None:
    t = np.linspace(0, 1.0, 16_000, dtype=np.float32)
    vocal = 0.3 * np.sin(2.0 * math.pi * 440.0 * t).astype(np.float32)
    raw_wav = _write_stereo_wav(tmp_path / "audio.wav", vocal, vocal)
    raw_bytes = raw_wav.read_bytes()

    observed_paths: list[str] = []

    def fake_provider(spec, engine, model):
        observed_paths.append(spec.path)
        return [{"start": 0.1, "end": 0.9, "text": "テスト音声"}]

    out_dir = tmp_path / "stage15"
    result = run_stage15_stt(
        {
            "jobID": "11111111-1111-1111-1111-111111111111",
            "audioWavPath": str(raw_wav),
            "sourceLanguage": "jpn",
            "engine": "mlxWhisper",
            "model": "kotoba-tech/kotoba-whisper-v2.2",
            "outputDir": str(out_dir),
            "vocalIsolationMode": "spectral_vocal_focus",
        },
        provider_call=fake_provider,
    )

    assert result["vocalIsolationApplied"] is True
    assert result["vocalIsolationBackend"] == "spectral_vocal_focus"
    assert len(result["segments"]) == 1
    assert observed_paths
    assert "vocal_isolated" in observed_paths[0]
    assert raw_wav.read_bytes() == raw_bytes


def test_rebuild_temporal_median_removes_transient_artifact(tmp_path: Path) -> None:
    frames_dir = tmp_path / "frames"
    frames_dir.mkdir()

    # 3 frames: static bright subtitle band (240, 240, 240) on dark bg (20, 20, 20),
    # with frame #2 corrupted by a bright red transient flash (255, 0, 0) in the background.
    base = np.full((64, 128, 3), 20, dtype=np.uint8)
    base[40:56, 20:108] = (240, 240, 240)

    f1 = frames_dir / "f1.png"
    f2 = frames_dir / "f2.png"
    f3 = frames_dir / "f3.png"
    Image.fromarray(base, mode="RGB").save(f1)
    corrupted = base.copy()
    corrupted[4:28, 10:60] = (255, 0, 0)
    Image.fromarray(corrupted, mode="RGB").save(f2)
    Image.fromarray(base, mode="RGB").save(f3)

    median_out = tmp_path / "medians" / "cue1.png"
    written = compute_temporal_median_png([f1, f2, f3], median_out, allowed_roots=[tmp_path])
    assert written.is_file()

    result_arr = np.asarray(Image.open(written).convert("RGB"), dtype=np.uint8)
    # Transient red flash must be completely eliminated
    assert tuple(int(v) for v in result_arr[12, 24]) == (20, 20, 20)
    # Static subtitle glyph band must stay intact
    assert tuple(int(v) for v in result_arr[48, 50]) == (240, 240, 240)


def test_selective_reextract_operations_and_path_traversal_rejection(tmp_path: Path) -> None:
    out_dir = tmp_path / "reextract"
    out_dir.mkdir()

    # 1. Valid crop inside output_dir for re_ocr
    crop = out_dir / "crop_001.png"
    Image.new("RGB", (120, 48), color=(240, 240, 240)).save(crop)

    res = run_selective_reextract(
        {
            "jobID": "22222222-2222-2222-2222-222222222222",
            "operation": "re_ocr",
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "outputDir": str(out_dir),
            "cues": [
                {
                    "id": "cue-1",
                    "index": 1,
                    "startMs": 1000,
                    "endMs": 3000,
                    "zone": "bottom",
                    "cropPath": str(crop),
                }
            ],
            "mockBatchResponses": [
                json.dumps({"cues": [{"id": "#001", "text": "Corrected line!", "confidence": 0.97}]})
            ],
        }
    )
    assert res["operation"] == "re_ocr"
    assert len(res["ocrCues"]) == 1
    assert res["ocrCues"][0]["text"] == "Corrected line!"

    # 2. Path traversal rejection on re_ocr
    outside_crop = tmp_path / "escape.png"
    Image.new("RGB", (120, 48), color=(10, 10, 10)).save(outside_crop)
    with pytest.raises(SelectiveReextractError) as exc_info:
        run_selective_reextract(
            {
                "jobID": "22222222-2222-2222-2222-222222222222",
                "operation": "re_ocr",
                "outputDir": str(out_dir),
                "cues": [
                    {
                        "id": "cue-escape",
                        "index": 1,
                        "startMs": 0,
                        "endMs": 1000,
                        "cropPath": str(out_dir / ".." / "escape.png"),
                    }
                ],
            }
        )
    assert exc_info.value.code == "invalid_path"

    # 3. Symlink crop rejection
    symlink_crop = out_dir / "sym.png"
    symlink_crop.symlink_to(outside_crop)
    with pytest.raises(SelectiveReextractError) as sym_exc:
        run_selective_reextract(
            {
                "jobID": "22222222-2222-2222-2222-222222222222",
                "operation": "re_ocr",
                "outputDir": str(out_dir),
                "cues": [
                    {
                        "id": "cue-sym",
                        "index": 1,
                        "startMs": 0,
                        "endMs": 1000,
                        "cropPath": str(symlink_crop),
                    }
                ],
            }
        )
    assert sym_exc.value.code == "invalid_path"

    # 4. Audio slice re-transcription shifts timestamps onto episode timeline & supports vocal isolation
    t = np.linspace(0, 4.0, 64_000, dtype=np.float32)
    sig = 0.25 * np.sin(2.0 * math.pi * 440.0 * t).astype(np.float32)
    wav_in = _write_stereo_wav(out_dir / "episode.wav", sig, sig)
    stt_res = run_selective_reextract(
        {
            "jobID": "22222222-2222-2222-2222-222222222222",
            "operation": "re_transcribe_slice",
            "engine": "mlxWhisper",
            "model": "kotoba-tech/kotoba-whisper-v2.2",
            "audioWavPath": str(wav_in),
            "startMs": 1500,
            "endMs": 3500,
            "vocalIsolationMode": "spectral_vocal_focus",
            "outputDir": str(out_dir),
        },
        stt_provider_call=lambda spec, eng, mod: [{"start": 0.2, "end": 1.1, "text": "スライス確認"}],
    )
    assert stt_res["vocalIsolationApplied"] is True
    assert stt_res["vocalIsolationBackend"] == "spectral_vocal_focus"
    assert len(stt_res["sttSegments"]) == 1
    assert stt_res["sttSegments"][0]["startMs"] == 1700
    assert stt_res["sttSegments"][0]["endMs"] == 2600

    # 5. Targeted Stage 3.5 QA slice
    qa_res = run_selective_reextract(
        {
            "jobID": "22222222-2222-2222-2222-222222222222",
            "operation": "re_run_qa_slice",
            "engine": "geminiAPI",
            "model": "gemini-helium",
            "outputDir": str(out_dir),
            "qaCues": [
                {
                    "id": "cue-qa-1",
                    "index": 1,
                    "startMs": 1000,
                    "endMs": 2500,
                    "ocrText": "He ran away fast.",
                    "sttOriginal": "彼は急いで逃げた。",
                }
            ],
            "mockBatchResponses": [
                json.dumps(
                    {
                        "suggestions": [
                            {
                                "cue_id": "cue-qa-1",
                                "suggested_revision": "He fled in a hurry.",
                                "rationale": "More natural phrasing for 急いで逃げた.",
                            }
                        ]
                    }
                )
            ],
        }
    )
    assert qa_res["operation"] == "re_run_qa_slice"
    assert len(qa_res["qaSuggestions"]) == 1
    assert qa_res["qaSuggestions"][0]["suggestedRevision"] == "He fled in a hurry."


def test_protocol_and_main_dispatch_selective_reextract(tmp_path: Path) -> None:
    out_dir = tmp_path / "dispatch"
    out_dir.mkdir()
    crop = out_dir / "c1.png"
    Image.new("RGB", (96, 40), color=(250, 250, 250)).save(crop)

    line = json.dumps(
        {
            "protocolVersion": 1,
            "requestID": "req-reextract-1",
            "command": "selective_reextract",
            "selectiveReextract": {
                "jobID": "33333333-3333-3333-3333-333333333333",
                "operation": "re_ocr",
                "engine": "geminiAPI",
                "model": "gemini-helium",
                "outputDir": str(out_dir),
                "cues": [
                    {
                        "id": "cue-1",
                        "index": 1,
                        "startMs": 0,
                        "endMs": 1200,
                        "cropPath": str(crop),
                    }
                ],
                "mockBatchResponses": [
                    json.dumps({"cues": [{"id": "#001", "text": "Dispatched OK", "confidence": 0.99}]})
                ],
            },
        }
    )
    req = parse_request_line(line)
    buf = io.StringIO()
    terminal = handle_request(req, out_stream=buf)
    assert terminal["kind"] == "result"
    assert terminal["selectiveReextractResult"]["ocrCues"][0]["text"] == "Dispatched OK"

    # Reject unknown operation
    bad_line = json.dumps(
        {
            "protocolVersion": 1,
            "requestID": "req-bad",
            "command": "selective_reextract",
            "selectiveReextract": {"operation": "drop_tables"},
        }
    )
    with pytest.raises(ProtocolError):
        parse_request_line(bad_line)


def test_selective_paths_and_immutable_provider_input(tmp_path):
    from multi_lock_on_system_worker.stage2_ocr import MockSequenceProvider

    out, outside = tmp_path / "out", tmp_path / "outside"
    out.mkdir()
    outside.mkdir()
    alias = out / "link"
    alias.symlink_to(outside)
    crop = out / "input.png"
    Image.new("RGB", (64, 32), "red").save(crop)
    before = crop.read_bytes()
    payload = {"operation": "re_ocr", "outputDir": str(out), "cues": [{"id": "c", "cropPath": str(crop)}]}
    with pytest.raises(SelectiveReextractError):
        run_selective_reextract(dict(payload, outputDir=str(alias / "new")))
    with pytest.raises(SelectiveReextractError):
        compute_temporal_median_png([crop], alias / "sub/output.png", allowed_roots=[out])
    assert not list(outside.iterdir())
    (out / "medians").symlink_to(outside)
    with pytest.raises(SelectiveReextractError):
        run_selective_reextract(dict(payload, operation="rebuild_temporal_median", runOCR=False,
                                     medianTargets=[{"cueID": "c", "framePaths": [str(crop)]}]))
    assert not list(outside.iterdir())

    class Provider(MockSequenceProvider):
        def transcribe_sheet(self, artifact, prompt, config):
            assert artifact.entries[0].cue.crop_data == before
            assert artifact.sheet_data == Path(artifact.sheet_path).read_bytes()
            return super().transcribe_sheet(artifact, prompt, config)

    def replace(*args):
        Image.new("RGB", (64, 32), "blue").save(crop)

    provider = Provider(['{"cues":[{"id":"#001","text":"ok","confidence":0.98}]}'])
    run_selective_reextract(payload, on_progress=replace, stage2_provider_override=provider)
    assert crop.read_bytes() != before
    with crop.open("wb") as file:
        file.truncate(25 * 1024**2 + 1)
    with pytest.raises(SelectiveReextractError):
        run_selective_reextract(payload, stage2_provider_override=provider)


@pytest.mark.parametrize("tool,stems,positive", [
    ("demucs", ["no_vocals", "vocals"], True),
    ("demucs", ["no_vocals", "other", "bass", "drums", "instrumental", "accompaniment"], False),
    ("audio-separator", ["song_(Vocals)_model", "song_(No_Vocals)_model"], True),
    ("audio-separator", ["a_(Vocals)_model", "b_(Vocals)_model"], False),
])
def test_audio_children_and_unambiguous_vocals(tmp_path, monkeypatch, tool, stems, positive):
    import os
    import subprocess
    from multi_lock_on_system_worker import stage15_stt
    from multi_lock_on_system_worker.credentials import resolve_api_key

    for role in ("PRIMARY", "MOSS", "TIE_BREAKER", "FALLBACK", "ESCALATION"):
        for suffix, value in (("API_KEY", "secret-" + role), ("PROVIDER", "openai"), ("BASE_URL", "https://api.openai.com/v1")):
            monkeypatch.setenv(f"MLOS_{role}_{suffix}", value)
    for name in ("OPENAI_API_KEY", "HF_TOKEN", "PASSWORD", "AWS_SECRET_ACCESS_KEY", "MLOS_REQUEST_ROLE", "LC_SECRET"):
        monkeypatch.setenv(name, "secret-canary")
    monkeypatch.setenv("LANG", "C")
    samples = np.zeros(40000, dtype=np.float32)
    source = _write_stereo_wav(tmp_path / "test.wav", samples, samples)
    calls = []

    def fake(cmd, **kwargs):
        calls.append(cmd[0])
        env = kwargs["env"]
        assert env["LANG"] == "C" and env["PATH"]
        assert not any(k.startswith("MLOS_") or "secret-" in v for k, v in env.items())
        assert kwargs["stdout"] == kwargs["stderr"] == subprocess.DEVNULL and not kwargs.get("capture_output")
        if cmd[0] == "ffmpeg":
            raise InterruptedError()
        assert env["HF_HUB_OFFLINE"] == "1"
        dest = Path(cmd[cmd.index("-o" if tool == "demucs" else "--output_dir") + 1])
        for stem in stems:
            x = samples + (0.45 if stem in ("vocals", "song_(Vocals)_model") else -0.45)
            _write_stereo_wav(dest / (stem + ".wav"), x, x)
        return subprocess.CompletedProcess(cmd, 0)

    monkeypatch.setattr(subprocess, "run", fake)
    reports = []
    result = isolate_vocals(source, tmp_path / "out", mode="neural_if_installed", detect_fn=lambda: (tool, tool),
                            on_memory=reports.append)
    assert len(reports) == 1
    audio, _ = _read_mono_wav(result.output_wav_path)
    if positive:
        assert result.backend == tool and np.allclose(audio, 0.45, atol=0.001)
    else:
        assert result.backend == "spectral_vocal_focus" and result.warning and not np.any(audio)
    monkeypatch.setattr(stage15_stt, "OPENAI_MAX_BYTES", 150000)
    monkeypatch.setattr(stage15_stt, "_quiet_boundary", lambda wf, target, lookback: target)
    with pytest.raises(InterruptedError):
        stage15_stt._openai_chunks(source, tmp_path / "parts", "whisper")
    assert calls == [tool, "ffmpeg"]
    assert resolve_api_key("openai", None, "PRIMARY") == "secret-PRIMARY"


def test_bounded_spectral_blocks_seams_rates_and_cancellation(tmp_path, monkeypatch):
    from concurrent.futures import CancelledError
    from multi_lock_on_system_worker import vocal_isolation as vi

    rate = 44100
    t = np.arange(rate * 45) / rate
    x = 0.4 * np.sin(2 * np.pi * 437 * t)
    src = _write_stereo_wav(tmp_path / "episode.wav", x, x, rate)
    sizes, reads = [], []
    focus, read = vi._focus_block, wave.Wave_read.readframes

    def tracked(data, rate):
        sizes.append(len(data))
        return focus(data, rate)

    def tracked_read(self, frames):
        reads.append(frames)
        return read(self, frames)

    monkeypatch.setattr(vi, "_focus_block", tracked)
    with monkeypatch.context() as m:
        m.setattr(wave.Wave_read, "readframes", tracked_read)
        path = isolate_vocals_spectral(src, tmp_path / "out.wav")
    assert len(sizes) > 20 and max(sizes) <= vi.BLOCK_FRAMES
    assert max(reads) <= math.ceil(vi.BLOCK_FRAMES * rate / 16000) + 2
    audio, sr = _read_mono_wav(path)
    assert len(audio) == 45 * sr
    for seam in range(vi.BLOCK_FRAMES - vi.OVERLAP, len(audio) - 256, vi.BLOCK_FRAMES - vi.OVERLAP):
        assert abs(audio[seam] - audio[seam - 1]) < 0.09
        assert np.std(audio[seam - 128:seam + 128]) > 0.01
    with pytest.raises(CancelledError):
        isolate_vocals_spectral(src, tmp_path / "cancel.wav", cancelled=lambda: True)
    assert not (tmp_path / "cancel.wav").exists()
    for invalid in (1, 999999):
        bad = _write_stereo_wav(tmp_path / "bad.wav", x[:100], x[:100], invalid)
        with pytest.raises(VocalIsolationError):
            isolate_vocals_spectral(bad, tmp_path / "bad-output.wav")
    monkeypatch.setattr(vi, "MAX_DURATION_SECONDS", 1)
    with pytest.raises(VocalIsolationError):
        isolate_vocals_spectral(src, tmp_path / "over-budget.wav")


def _as_streamed(path: Path) -> Path:
    """The header that FFmpeg writes to a pipe: no RIFF length, a LIST chunk and no data length."""
    raw = path.read_bytes()
    unknown = b"\xff" * 4
    info = b"INFOISFT\x0e\x00\x00\x00Lavf62.3.100\x00\x00"
    streamed = b"RIFF" + unknown + raw[8:36] + b"LIST" + len(info).to_bytes(4, "little") + info + b"data" + unknown + raw[44:]
    path.write_bytes(streamed)
    with wave.open(str(path), "rb") as wf:
        assert wf.getnframes() * wf.getnchannels() * wf.getsampwidth() > 4_000_000_000
    return path


@pytest.mark.parametrize("rate", [16_000, 44_100])
def test_streaming_wav_header_reads_only_the_frames_of_the_file(tmp_path: Path, rate: int) -> None:
    t = np.arange(rate * 3) / rate
    left, right = 0.4 * np.sin(2 * np.pi * 440 * t), 0.2 * np.sin(2 * np.pi * 660 * t)
    plain = _write_stereo_wav(tmp_path / "plain.wav", left, right, rate)
    streamed = _as_streamed(_write_stereo_wav(tmp_path / "streamed.wav", left, right, rate))

    want, want_ms = read_wav_stereo_f32(plain, target_sample_rate=rate)
    got, got_ms = read_wav_stereo_f32(streamed, target_sample_rate=rate)
    assert got_ms == want_ms == 3000
    np.testing.assert_array_equal(got, want)
    part, _ = read_wav_stereo_f32(streamed, target_sample_rate=rate, start_ms=2_500, end_ms=9_000)
    np.testing.assert_array_equal(part, want[:, round(rate * 2.5):])

    outputs = [isolate_vocals_spectral(p, tmp_path / f"out-{p.name}").read_bytes() for p in (plain, streamed)]
    assert outputs[0] == outputs[1]

    # The check before a local separator runs lets the file through too.
    ran: list[Path] = []

    def runner(_tool: str, _exe: str, source: Path, output: Path) -> Path:
        ran.append(source)
        output.write_bytes(plain.read_bytes())
        return output

    result = isolate_vocals(streamed, tmp_path / "iso", mode="neural_if_installed",
                            detect_fn=lambda: ("demucs", "/usr/bin/true"), neural_runner=runner)
    assert ran == [streamed] and result.backend == "demucs" and result.warning is None


def test_karaoke_dry_stem_accepts_a_streaming_wav(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    folder = tmp_path / "models" / "mobiusNT--bs-roformer-viperx-ep317-mlx-fp32"
    folder.mkdir(parents=True)
    (folder / "model.yaml").write_text("model: {}")
    monkeypatch.setenv("MLOS_MODELS_DIR", str(tmp_path / "models"))
    x = 0.3 * np.sin(np.arange(16_000 * 2) / 6)
    source = _as_streamed(_write_stereo_wav(tmp_path / "song.wav", x, x))
    stem = prepare_karaoke_dry_stem(
        source, vocal_isolation_model="mobiusNT/bs-roformer-viperx-ep317-mlx-fp32", vocal_cache_dir=tmp_path / "vocals",
        model_loader=lambda _kind, _dir: (lambda chunk: chunk), reclaim_fn=lambda: None,
    )
    with wave.open(str(stem.output_wav_path), "rb") as wf:
        assert wf.getnframes() == 2 * wf.getframerate()


@pytest.mark.parametrize("streaming", [False, True])
def test_oversized_audio_still_exceeds_the_frame_budget(tmp_path: Path, streaming: bool) -> None:
    # Really longer than 8 hours: 8-bit mono at 8 kHz, a sparse file of 231 MB that takes no room.
    path, frames = tmp_path / "long.wav", 8_000 * (8 * 3600 + 60)
    with wave.open(str(path), "wb") as wf:
        wf.setparams((1, 1, 8_000, 0, "NONE", "not compressed"))
    size = b"\xff" * 4 if streaming else frames.to_bytes(4, "little")
    with path.open("r+b") as file:
        file.seek(40)
        file.write(size)
        file.truncate(44 + frames)
    with pytest.raises(VocalIsolationError, match="exceeds the audio frame budget"):
        read_wav_stereo_f32(path)
    with pytest.raises(VocalIsolationError, match="exceeds the audio frame budget"):
        isolate_vocals_spectral(path, tmp_path / "out.wav")
    assert not (tmp_path / "out.wav").exists()


def test_model_folders_without_a_model_never_hide_a_complete_copy(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    app, hub, home = (tmp_path / name for name in ("app", "hub", "home"))
    for key, root in (("MLOS_MODELS_DIR", app), ("HF_HUB_CACHE", hub), ("HF_HOME", home)):
        root.mkdir()
        monkeypatch.setenv(key, str(root))
    repo = "mobiusNT/dereverb-bs-roformer-mlx"
    name = "models--mobiusNT--dereverb-bs-roformer-mlx"

    # Only refs/, then a snapshot whose links lead nowhere.
    (app / name / "refs").mkdir(parents=True)
    (app / name / "refs" / "main").write_text("abc")
    (hub / name / "snapshots" / "abc").mkdir(parents=True)
    (hub / name / "snapshots" / "abc" / "config.json").symlink_to(hub / name / "blobs" / "gone")
    with pytest.raises(VocalIsolationError, match="is not on this Mac"):
        resolve_local_audio_model_dir(repo)

    # A complete one further down wins, also when a newer revision beside it is empty.
    good = home / "hub" / name / "snapshots" / "123"
    good.mkdir(parents=True)
    (good.parent / "fff").mkdir()
    (good / "config.json").write_text("{}")
    assert resolve_local_audio_model_dir(repo) == good

    # The folder of the app comes first again once it has a model. This one has YAML and no config.json.
    flat = app / "mobiusNT--dereverb-bs-roformer-mlx"
    flat.mkdir()
    (flat / "config.yaml").write_text("model: {}")
    assert resolve_local_audio_model_dir(repo) == flat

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
            "model": "gemini-4-hydrogen",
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
            "model": "gemini-4-hydrogen",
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
                "model": "gemini-4-hydrogen",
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

from __future__ import annotations

import io
import json
import signal
import subprocess
import sys
import time

import pytest

from multi_lock_on_system_worker.main import run_stdio_loop
from multi_lock_on_system_worker.protocol import PROTOCOL_VERSION, ProtocolError, parse_request_line


def test_parse_request_line_rejects_malformed_envelopes() -> None:
    with pytest.raises(ProtocolError) as empty_exc:
        parse_request_line("   \n")
    assert empty_exc.value.code == "empty_request"

    with pytest.raises(ProtocolError) as json_exc:
        parse_request_line("{not valid json")
    assert json_exc.value.code == "invalid_json"

    with pytest.raises(ProtocolError) as ver_exc:
        parse_request_line(json.dumps({"protocolVersion": 99, "requestID": "r1", "command": "test_engine"}))
    assert ver_exc.value.code == "unsupported_protocol_version"

    with pytest.raises(ProtocolError) as id_exc:
        parse_request_line(json.dumps({"protocolVersion": PROTOCOL_VERSION, "requestID": "", "command": "test_engine"}))
    assert id_exc.value.code == "missing_request_id"

    with pytest.raises(ProtocolError) as cmd_exc:
        parse_request_line(json.dumps({"protocolVersion": PROTOCOL_VERSION, "requestID": "r1", "command": "bogus"}))
    assert cmd_exc.value.code == "unknown_command"


@pytest.mark.parametrize(
    "command,payload_key,payload",
    [
        ("test_engine", "testEngine", {"stage": "stage2VisionOCR", "engine": "geminiAPI", "model": "gemini-4-hydrogen", "apiKeyPresent": True}),
        ("stage1", "stage1", {"jobID": "j1", "videoPath": "/tmp/v.mkv", "engine": "paddleOCR", "outputDir": "/tmp"}),
        (
            "stage15_stt",
            "stage15STT",
            {
                "jobID": "j1",
                "audioWavPath": "/tmp/a.wav",
                "sourceLanguage": "jpn",
                "engine": "mlxWhisper",
                "model": "kaiinui/kotoba-whisper-v2.0-mlx",
                "outputDir": "/tmp/mlos-pytest-protocol-s15",
                "mockChunkResponses": [
                    json.dumps({"segments": [{"start_ms": 500, "end_ms": 2000, "text": "全リレー稼働"}]})
                ],
            },
        ),
        (
            "stage2_ocr",
            "stage2OCR",
            {
                "jobID": "j1",
                "engine": "geminiAPI",
                "model": "gemini-4-hydrogen",
                "cues": [{"id": "c1", "index": 1, "startMs": 500, "endMs": 2000, "cropPath": "/tmp/c1.png", "stage1Text": "Hello"}],
                "outputDir": "/tmp/mlos-pytest-protocol-s2",
                "mockBatchResponses": [
                    json.dumps(
                        {
                            "cues": [
                                {
                                    "id": "#001",
                                    "text": "Hello",
                                    "italic": False,
                                    "is_dual_speaker": False,
                                    "secondary_text": None,
                                    "is_source_hardsub_or_noise": False,
                                    "noise_reason": None,
                                    "is_text_clipped": False,
                                    "confidence": 0.99,
                                }
                            ]
                        }
                    )
                ],
            },
        ),
        (
            "stage25_enrich",
            "stage25Enrich",
            {
                "jobID": "j1",
                "sourceLanguage": "jpn",
                "romanizerEngine": "deterministic",
                "translatorEngine": "cloudLLM",
                "translatorModel": "gemini-4-hydrogen",
                "segments": [{"id": "s1", "startMs": 500, "endMs": 2000, "language": "jpn", "text": "テスト"}],
                "outputDir": "/tmp/mlos-pytest-protocol-s25",
                "mockBatchResponses": [
                    json.dumps({"segments": [{"id": "s1", "romanized": "", "english_translation": "Test."}]})
                ],
            },
        ),
        (
            "stage35_qa",
            "stage35QA",
            {
                "jobID": "j1",
                "sourceLanguage": "jpn",
                "engine": "geminiAPI",
                "model": "gemini-4-neon",
                "cues": [{"id": "c1", "index": 1, "startMs": 500, "endMs": 2000, "ocrText": "Hello"}],
                "outputDir": "/tmp/mlos-pytest-protocol-s35",
                "mockBatchResponses": [json.dumps({"suggestions": []})],
            },
        ),
    ],
)
def test_stdio_round_trip_all_commands(command: str, payload_key: str, payload: dict) -> None:
    req = {
        "protocolVersion": PROTOCOL_VERSION,
        "requestID": f"req-{command}",
        "command": command,
        payload_key: payload,
    }
    in_buf = io.StringIO(json.dumps(req) + "\n")
    out_buf = io.StringIO()

    rc = run_stdio_loop(in_stream=in_buf, out_stream=out_buf)
    assert rc == 0

    lines = [line for line in out_buf.getvalue().splitlines() if line.strip()]
    assert len(lines) >= 2
    events = [json.loads(line) for line in lines]

    assert any(ev["kind"] == "progress" for ev in events)
    terminal = events[-1]
    assert terminal["kind"] == "result"
    assert terminal["command"] == command
    assert terminal["requestID"] == f"req-{command}"
    assert terminal["protocolVersion"] == PROTOCOL_VERSION


def test_stdio_subprocess_exits_cleanly_on_sigterm() -> None:
    proc = subprocess.Popen(
        [sys.executable, "-m", "multi_lock_on_system_worker.main", "--stdio"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    assert proc.stdin is not None
    req = {
        "protocolVersion": PROTOCOL_VERSION,
        "requestID": "sigterm-test",
        "command": "test_engine",
        "testEngine": {
            "stage": "stage2VisionOCR",
            "engine": "geminiAPI",
            "model": "gemini-4-hydrogen",
            "apiKeyPresent": True,
            "simulateDelaySeconds": 10.0,
        },
    }
    proc.stdin.write(json.dumps(req) + "\n")
    proc.stdin.flush()

    # Read initial progress event to confirm worker is actively executing the request.
    assert proc.stdout is not None
    first_line = proc.stdout.readline()
    first_event = json.loads(first_line)
    assert first_event["kind"] == "progress"

    t0 = time.monotonic()
    proc.send_signal(signal.SIGTERM)
    proc.wait(timeout=2.0)
    elapsed = time.monotonic() - t0
    assert elapsed < 1.0
    assert proc.poll() is not None

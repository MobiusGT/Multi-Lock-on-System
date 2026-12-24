import asyncio
import io
import json
import os
import time
from pathlib import Path

import httpx
import pytest

from multi_lock_on_system_worker import diagnostics, main, provider_http, stage35_qa
from multi_lock_on_system_worker.gemini import MODELS, canonical_model
from multi_lock_on_system_worker.protocol import emit_event
from multi_lock_on_system_worker.run_manifest import inspect_manifest
from multi_lock_on_system_worker.safety import atomic_write_json
from multi_lock_on_system_worker.subtitle_translator import run_translate_subtitles


@pytest.mark.parametrize("name", ["httpx", "httpx2"])
def test_async_failure_preserves_status_and_awaits_cleanup(name):
    backend = pytest.importorskip(name)
    closed = []

    class Stream(backend.AsyncByteStream):
        async def __aiter__(self):
            yield b'{"message":"budget exhausted"}'

        def close(self):
            pytest.fail("synchronous cleanup")

        async def aclose(self):
            closed.append(True)
            raise RuntimeError("async cleanup failed")

    async def run():
        transport = backend.MockTransport(lambda _: backend.Response(403, stream=Stream()))
        async with backend.AsyncClient(transport=transport, **provider_http.client_args(asynchronous=True)) as client:
            response = await client.get("https://example.invalid")
            try:
                response.raise_for_status()
            except backend.HTTPStatusError:
                return emit_event(kind="error", command="stage2_ocr", request_id="1", stream=io.StringIO())

    event = asyncio.run(run())
    assert closed == [True]
    assert event["http_status"] == 403 and "budget exhausted" in event["message"]
    log = Path(event["log_path"]).read_text()
    assert "async cleanup failed" in log and "sync close on an async stream" not in log


@pytest.mark.parametrize("backend", ["httpx", "httpx2"])
@pytest.mark.parametrize("model", ["gemini-helium", "models/gemini-helium", "gemini-4-hydrogen"])
def test_gemini_wire_request(monkeypatch, backend, model):
    module = pytest.importorskip(backend)
    monkeypatch.setenv("GOOGLE_GENAI_HTTP_CLIENT", backend)
    monkeypatch.setattr(stage35_qa, "resolve_api_key", lambda *_: "fake")
    requests = []

    def send(self, request):
        requests.append(request)
        body = json.dumps({"candidates": [{"content": {"parts": [{"text": "ok"}]}}]}).encode()
        return module.Response(200, stream=module.ByteStream(body))

    monkeypatch.setattr(module.HTTPTransport, "handle_request", send)
    assert stage35_qa._call_gemini_qa("test", model=model, thinking_level="minimal", temperature=0) == "ok"
    request, = requests
    assert request.url.path.endswith("/models/gemini-helium:generateContent")
    assert "models/models/" not in request.url.path
    config = json.loads(request.content)["generationConfig"]
    assert config["thinkingConfig"] == {"thinking_level": "MINIMAL"}
    assert config["maxOutputTokens"] == 65536
    spec = MODELS[canonical_model(model)]
    assert (spec.input_per_million, spec.output_per_million, spec.context_tokens) == (1.5, 7.5, 1_000_000)
    assert spec.cost_usd(2_000_000, 100_000) == 3.75
    if "hydrogen" in model:
        assert "legacy_model_alias" in (Path(os.environ["MLS_LOG_DIR"]) / "worker.log").read_text()


def test_diagnostics_preserve_chain_and_redact(monkeypatch, tmp_path):
    secrets = "AIzaExample sk-abc Bearer opaque Authorization: Bearer header Authorization: Basic sensitive123 x-goog-api-key: vendor123 api_key=value123"

    class Client:
        def close(self):
            raise RuntimeError("cleanup failed")

    def fail(*args, **kwargs):
        try:
            with provider_http.provider_session(Client(), "gemini-helium"):
                httpx.Response(400, text="bad input " + secrets, request=httpx.Request("POST", "https://invalid")).raise_for_status()
        except Exception as exc:
            raise RuntimeError("outer failure " + secrets) from exc

    monkeypatch.setattr(main, "run_stage2_ocr", fail)
    out = io.StringIO()
    request = dict(command="stage2_ocr", protocolVersion=1, requestID="r", stage2OCR={"model": "gemini-helium"})
    main.run_stdio_loop(io.StringIO(json.dumps(request)), out)
    event = json.loads(out.getvalue().splitlines()[-1])
    assert event["errorCode"] == "provider_error" and event["http_status"] == 400
    assert event["model_id"] == "gemini-helium" and event["stage"] == "stage2_ocr"
    assert "HTTPStatusError" in event["root_cause"] and "bad input" in event["message"]
    assert Path(event["log_path"]) == tmp_path / "logs/worker.log"
    handler, = diagnostics._logger.handlers
    assert (handler.maxBytes, handler.backupCount) == (5 * 1024**2, 5)
    log = Path(event["log_path"]).read_text()
    assert all(json.loads(line)["timestamp"] for line in log.splitlines())
    assert "direct cause" in log and "outer failure" in log and "cleanup failed" in log
    for secret in ("AIzaExample", "sk-abc", "opaque", "header", "sensitive123", "vendor123", "value123"):
        assert secret not in log + out.getvalue()


def test_atomic_failure_and_dead_pid(tmp_path, monkeypatch):
    path = tmp_path / "run_manifest.json"
    data = dict(run_id="r", pid=123, stages={}, completed_stages=[], status="running", heartbeat_at=time.time())
    atomic_write_json(path, data)

    def fail(*args):
        raise ProcessLookupError()

    monkeypatch.setattr(os, "kill", fail)
    assert inspect_manifest(path)["status"] == "interrupted"
    monkeypatch.setattr(os, "fsync", fail)
    with pytest.raises(ProcessLookupError):
        atomic_write_json(path, {})
    assert json.loads(path.read_text()) == data
    assert list(tmp_path.iterdir()) == [path]


@pytest.mark.parametrize("damage", ["missing", "corrupt"])
def test_translation_resume_and_stage_validation(tmp_path, damage):
    payload = dict(outputDir=str(tmp_path), batchLines=1, cues=[dict(id=i, text=i) for i in ("a", "b")])
    path = tmp_path / "run_manifest.json"
    calls = []

    def translate(prompt, engine, model):
        index = len(calls)
        calls.append(prompt)
        if index == 1:
            raise RuntimeError("interrupted call")
        return json.dumps({"cues": [{"id": "a" if index in (0, 3) else "b", "translatedText": "Hi"}]})

    with pytest.raises(RuntimeError):
        run_translate_subtitles(payload, llm_call=translate)
    run = inspect_manifest(path)
    assert run["status"] == "failed"
    assert run["stages"]["translate_subtitles"]["completed_items"] == 1
    expected = run_translate_subtitles(payload, llm_call=translate)
    assert len(calls) == 3 and calls[1] == calls[2]
    assert run_translate_subtitles(payload, llm_call=translate) == expected
    assert len(calls) == 3
    done = inspect_manifest(path)
    assert done["completed_stages"] == ["translate_subtitles"] and done["run_id"] == run["run_id"]
    artifact = Path(done["stages"]["translate_subtitles"]["artifact_paths"][0])
    if damage == "missing":
        artifact.unlink()
    else:
        artifact.write_text("[]")
    run_translate_subtitles(payload, llm_call=translate)
    assert len(calls) == 5


@pytest.mark.parametrize("phase", ["loading", "scanning", "running", "finalizing"])
def test_progress(phase):
    event = emit_event(command="stage15_stt", kind="progress", request_id="x", stream=io.StringIO(),
                       phase=phase, current=1, total=4, fraction=.25, message="Test")
    assert event["stage"] == "stage15_stt" and event["fraction"] == .25
    assert event["percent"] == (25 if phase == "running" else None)
    assert event["eta_seconds"] is None


def test_job_recovers_one_stage_without_invalidating_peers(tmp_path):
    job = tmp_path / "jobs" / "example"
    qa = dict(jobID="example", outputDir=str(job / "stage35"), engine="geminiAPI",
              cues=[{"id": "a", "ocrText": "hello", "sttOriginal": "hello"}])
    translation = dict(jobID="example", outputDir=str(job / "stage3"), cues=[dict(id="a", text="hello")])
    manifest = job / "run_manifest.json"

    def translate(*args):
        state = inspect_manifest(manifest)
        assert state["status"] == "running" and state["pid"] == os.getpid()
        assert state["active_stage"] == "translate_subtitles"
        assert state["heartbeat_at"] >= state["started_at"]
        return '{"cues":[{"id":"a","translatedText":"hello"}]}'

    run_translate_subtitles(translation, llm_call=translate)
    qa_calls = []

    def judge(*args):
        qa_calls.append(args)
        return '{"suggestions":[]}'

    stage35_qa.run_stage35_qa(qa, llm_call=judge)
    assert inspect_manifest(manifest)["completed_stages"] == ["translate_subtitles", "stage35_qa"]
    (job / "stage35" / "qa.json").unlink()
    stage35_qa.run_stage35_qa(qa, llm_call=judge)
    assert len(qa_calls) == 2
    run_translate_subtitles(translation, llm_call=lambda *_: pytest.fail("unnecessary translation"))
    assert len(inspect_manifest(manifest)["completed_stages"]) == 2


def test_sdk_http_error_survives_sync_stream_teardown(monkeypatch):
    backend = pytest.importorskip("httpx2")
    monkeypatch.setenv("GOOGLE_GENAI_HTTP_CLIENT", "httpx2")
    monkeypatch.setattr(stage35_qa, "resolve_api_key", lambda *_: "fake")

    class Stream(backend.SyncByteStream):
        def __iter__(self):
            yield b'{"error":{"code":400,"message":"unsupported setting","status":"INVALID_ARGUMENT"}}'

        def close(self):
            raise RuntimeError("transport shutdown failed")

    def send(self, request):
        return backend.Response(400, stream=Stream())

    monkeypatch.setattr(backend.HTTPTransport, "handle_request", send)
    from google.genai.errors import ClientError
    with pytest.raises(ClientError) as failure:
        stage35_qa._call_gemini_qa("test", model="gemini-helium", thinking_level="high", temperature=0)
    fields = diagnostics.capture(failure.value)
    assert fields["http_status"] == 400 and "unsupported setting" in fields["error_body"]
    log = Path(fields["log_path"]).read_text()
    assert "transport shutdown failed" in log and "sync close on an async stream" not in log


def test_stale_heartbeat_and_eta(tmp_path, monkeypatch):
    path = tmp_path / "run_manifest.json"
    atomic_write_json(path, dict(run_id="r", stages={}, completed_stages=[], pid=os.getpid(),
                                 status="running", heartbeat_at=time.time() - 300))
    assert inspect_manifest(path)["status"] == "interrupted"
    events = dict(command="stage2_ocr", kind="progress", request_id="eta", stream=io.StringIO(), total=4)
    from multi_lock_on_system_worker import protocol
    from types import SimpleNamespace
    ticks = iter([10, 13])
    monkeypatch.setattr(protocol, "time", SimpleNamespace(monotonic=lambda: next(ticks)))
    loading = emit_event(**events, current=0, message="Loading model…")
    assert loading["phase"] == "loading" and loading["percent"] is loading["eta_seconds"] is None
    emit_event(**events, current=1, message="Transcribing…")
    running = emit_event(**events, current=2, message="Transcribing…")
    assert running["percent"] == 50 and running["eta_seconds"] == 6

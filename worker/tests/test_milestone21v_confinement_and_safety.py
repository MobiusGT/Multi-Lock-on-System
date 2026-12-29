"""21v (S-187): trusted folders, private copies of sound, complete AI drafts and MLX memory after a failed line."""

import json
import os
import tempfile
import wave
from contextlib import nullcontext
from pathlib import Path

import numpy as np
import pytest

from multi_lock_on_system_worker import karaoke, safety, selective_reextract, stage15_stt, vocal_isolation
from multi_lock_on_system_worker.ai_draft import AIDraftError, run_generate_ai_draft
from multi_lock_on_system_worker.protocol import ProtocolError, parse_request_line
from multi_lock_on_system_worker.safety import confined_directory, private_copy, trusted_roots
from multi_lock_on_system_worker.selective_reextract import SelectiveReextractError, run_selective_reextract
from multi_lock_on_system_worker.stage15_stt import Stage15ProviderError, run_stage15_stt
from multi_lock_on_system_worker.stage25_enrich import run_stage25_enrich
from multi_lock_on_system_worker.vocal_isolation import VocalIsolationError, resolve_local_audio_model_dir, run_vocal_isolation_shootout

SUBROFORMER = vocal_isolation.SUBROFORMER_REPO


def _wav(path: Path, value: int = 1000, seconds: float = 2.0, channels: int = 1) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as file:
        file.setparams((channels, 2, 16_000, 0, "NONE", "not compressed"))
        file.writeframes(np.full(int(16_000 * seconds) * channels, value, dtype="<i2").tobytes())
    return path


def _first(path: str) -> int:
    with wave.open(path, "rb") as file:
        return int(np.frombuffer(file.readframes(1), dtype="<i2")[0])


@pytest.fixture
def places(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> tuple[Path, Path]:
    """A trusted `Cache/` and a folder beside it that a request may not use."""
    cache, outside = tmp_path / "Cache", tmp_path / "outside"
    cache.mkdir()
    outside.mkdir()
    monkeypatch.setenv(safety.TRUSTED_ROOTS_KEY, json.dumps([str(cache)]))
    return cache, outside


def test_trusted_roots_come_only_from_the_environment(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv(safety.TRUSTED_ROOTS_KEY, raising=False)
    assert trusted_roots() == [safety._absolute(Path(safety.tempfile.gettempdir()))]
    monkeypatch.setenv(safety.TRUSTED_ROOTS_KEY, json.dumps([str(tmp_path / "a")]))
    assert trusted_roots(tmp_path / "scratch") == [safety._absolute(tmp_path / name) for name in ("a", "scratch")]
    for broken in ('"/"', '["relative"]', '[""]', "[1]", "{}"):
        monkeypatch.setenv(safety.TRUSTED_ROOTS_KEY, broken)
        with pytest.raises(ValueError):
            trusted_roots()


def test_private_copy_keeps_its_bytes_and_stops_at_the_limit(places: tuple[Path, Path], tmp_path: Path) -> None:
    cache, outside = places
    source = _wav(cache / "episode.wav")
    copy = private_copy(source, [cache], tmp_path / "scratch")
    before = copy.read_bytes()
    _wav(source, value=9)
    assert copy.read_bytes() == before and copy.stat().st_mode & 0o777 == 0o600
    with pytest.raises(OverflowError):
        private_copy(source, [cache], tmp_path / "small", limit=1000)
    (cache / "link").symlink_to(outside)
    _wav(outside / "a.wav")
    for path in (cache / "link" / "a.wav", outside / "a.wav", cache / ".." / "outside" / "a.wav"):
        with pytest.raises((OSError, ValueError)):
            private_copy(path, [cache], tmp_path / "bad")


def _stt(audio: Path, out: Path, **extra) -> dict:
    return {"jobID": "j", "audioWavPath": str(audio), "engine": "mlxWhisper", "model": "", "sourceLanguage": "jpn",
            "outputDir": str(out), **extra}


def test_stt_and_shootout_confine_inputs_and_preserve_valid_private_slices(places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    cache, outside = places
    secret = _wav(outside / "secret.wav", value=7)
    link = cache / "link.wav"
    link.symlink_to(secret)
    (cache / "folder").symlink_to(outside)
    calls: list[str] = []

    def provider(spec, _engine, _model):
        calls.append(spec.path)
        return [{"start": 0, "end": 1, "text": "行くぞ"}]

    for number, path in enumerate((secret, link, cache / "folder" / "secret.wav")):
        with pytest.raises(Stage15ProviderError):
            run_stage15_stt(_stt(path, cache / f"bad{number}"), provider_call=provider)
        with pytest.raises(VocalIsolationError):
            run_vocal_isolation_shootout({"audioPath": str(path), "models": [SUBROFORMER], "outputDir": str(cache / "clips")})
    assert calls == []

    # The sound is replaced after the check. Slices and the provider still get the sound that was checked.
    audio = _wav(cache / "episode.wav", value=1000)
    real = stage15_stt._private_wav

    def replaced(path, roots, folder):
        copy = real(path, roots, folder)
        if path == audio:
            audio.unlink()
            audio.symlink_to(secret)
        return copy

    monkeypatch.setattr(stage15_stt, "_private_wav", replaced)
    heard: list[int] = []

    def listening(spec, _engine, _model):
        heard.append(_first(spec.path))
        assert not Path(spec.path).is_relative_to(cache)
        return [{"start": 0, "end": 1, "text": "行くぞ"}]

    for number, extra in enumerate(({}, {"subtitleCues": [{"cueID": "a", "startMs": 100, "endMs": 900}]})):
        audio.unlink(missing_ok=True)
        _wav(audio, value=1000)
        result = run_stage15_stt(_stt(audio, cache / f"good{number}", **extra), provider_call=listening)
        assert result["segments"][0]["text"] == "行くぞ"
    assert heard == [1000, 1000]

    # The shootout: its folders and cached stems have the same limits, and a good stem still works.
    monkeypatch.setattr(stage15_stt, "_private_wav", real)
    audio.unlink()
    _wav(audio, seconds=6, channels=2)
    stem = _wav(cache / "stems" / "SubRoformer.wav", value=500, seconds=6, channels=2)
    base = {"audioPath": str(audio), "outputDir": str(cache / "clips"), "durationMs": 5000}
    good = run_vocal_isolation_shootout({**base, "models": [{"id": "s", "model": SUBROFORMER, "cachedDryWavPath": str(stem)}]})
    assert good["entries"][0]["status"] == "ok" and Path(good["entries"][0]["dryClipPath"]).parent == cache / "clips"
    _wav(outside / "SubRoformer.wav", seconds=6, channels=2)
    bad = run_vocal_isolation_shootout(
        {**base, "models": [{"id": "s", "model": SUBROFORMER, "cachedDryWavPath": str(outside / "SubRoformer.wav")}]}
    )
    assert bad["entries"][0]["status"] == "error"
    for key in ("outputDir", "vocalCacheDir"):
        with pytest.raises(VocalIsolationError):
            run_vocal_isolation_shootout({**base, key: str(outside / "new"), "models": [SUBROFORMER]})
    assert not (outside / "new").exists()


def test_provider_reads_refuse_links_and_foreign_folders(places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    cache, outside = places
    monkeypatch.setattr(safety.tempfile, "gettempdir", lambda: str(cache))
    secret = _wav(outside / "secret.wav")
    (cache / "link.wav").symlink_to(secret)
    monkeypatch.setattr(stage15_stt, "post", lambda *_args, **_kwargs: pytest.fail("Nothing may be sent."))
    for path in (secret, cache / "link.wav"):
        with pytest.raises((OSError, ValueError)):
            stage15_stt._call_openai_compatible_stt(
                str(path), model="whisper-1", hints=[], base_url="http://127.0.0.1:9/v1", api_key="", vocabulary=[],
            )
        with pytest.raises(Stage15ProviderError):
            stage15_stt._check_wav(path)


def test_a_slice_of_selective_reextraction_is_trusted_by_the_worker_itself(places: tuple[Path, Path]) -> None:
    cache, _ = places
    out = cache / "selective"
    audio = _wav(out / "audio.wav", seconds=3)
    heard: list[int] = []

    def provider(spec, _engine, _model):
        heard.append(_first(spec.path))
        return [{"start": 0, "end": 0.5, "text": "行くぞ"}]

    # Only `Cache/` is in the list, and the slice of the worker is in its temporary folder.
    result = run_selective_reextract(
        {"jobID": "j", "operation": "re_transcribe_slice", "audioWavPath": str(audio), "startMs": 500, "endMs": 1500,
         "outputDir": str(out), "engine": "mlxWhisper"},
        stt_provider_call=provider,
    )
    assert heard == [1000] and result["sttSegments"][0]["startMs"] >= 300


def _heard(_spec, _engine, _model):
    return [{"start": 0, "end": 0.5, "text": "行くぞ"}]


def test_stt_output_folder_stays_inside_the_trusted_roots(places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    """20q (S-189): `checkpointed` used to make the folder before anybody looked at it."""
    cache, outside = places
    audio = _wav(cache / "episode.wav")
    (cache / "link").symlink_to(outside)
    base = {"jobID": "j", "audioWavPath": str(audio), "engine": "mlxWhisper", "sourceLanguage": "jpn"}
    bad = [str(outside / "new"), str(cache / "link" / "new"), str(cache / ".." / "outside" / "new"), "relative/new", str(tempfile.gettempdir())]
    for key in ("outputDir", "checkpointDir"):
        for path in bad:
            with pytest.raises(Stage15ProviderError, match="output folder"):
                run_stage15_stt({**base, key: path}, provider_call=lambda *_: pytest.fail("Nothing may be heard."))
    assert os.listdir(outside) == []

    # A trusted folder, a folder of the calling worker code and no folder at all still work.
    for extra, roots in (({"outputDir": str(cache / "good")}, ()), ({"outputDir": str(outside / "own")}, (outside / "own",)), ({}, ())):
        result = run_stage15_stt({**base, **extra}, provider_call=_heard, internal_roots=roots)
        assert result["segments"][0]["text"] == "行くぞ"
        assert not extra or (Path(extra["outputDir"]) / "stt.json").is_file()

    # Without a list of the app, the temporary folder counts.
    monkeypatch.delenv(safety.TRUSTED_ROOTS_KEY)
    monkeypatch.setattr(safety.tempfile, "gettempdir", lambda: str(cache))
    assert run_stage15_stt({**base, "outputDir": str(cache / "default")}, provider_call=_heard)["segments"]
    with pytest.raises(Stage15ProviderError, match="output folder"):
        run_stage15_stt({**base, "outputDir": str(outside / "new")}, provider_call=_heard)
    assert os.listdir(outside) == ["own"]


def test_reextraction_output_folder_stays_inside_the_trusted_roots(places: tuple[Path, Path]) -> None:
    cache, outside = places
    (cache / "link").symlink_to(outside)
    _wav(outside / "audio.wav", seconds=3)
    base = {"jobID": "j", "operation": "re_transcribe_slice", "startMs": 500, "endMs": 1500, "engine": "mlxWhisper"}
    for folder in (outside, outside / "new", cache / "link", cache / ".." / "outside"):
        with pytest.raises(SelectiveReextractError) as error:
            run_selective_reextract({**base, "audioWavPath": str(outside / "audio.wav"), "outputDir": str(folder)}, stt_provider_call=_heard)
        assert error.value.code == "invalid_path"
    assert os.listdir(outside) == ["audio.wav"]

    good = _wav(cache / "selective" / "audio.wav", seconds=3)
    result = run_selective_reextract({**base, "audioWavPath": str(good), "outputDir": str(good.parent)}, stt_provider_call=_heard)
    assert result["sttSegments"] and (good.parent / "stt_slice" / "stt.json").is_file()


def test_reextraction_without_a_folder_uses_its_own_private_one(places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    """Only `Cache/` is in the list here, and the private folder is in the temporary one."""
    _, outside = places
    private = outside / "private"
    private.mkdir()
    audio = _wav(private / "audio.wav", seconds=3)
    monkeypatch.setattr(safety.tempfile, "mkdtemp", lambda *_args, **_kwargs: str(private))
    monkeypatch.setattr(selective_reextract.tempfile, "TemporaryDirectory", lambda **_kwargs: nullcontext(str(private / "scratch")))
    (private / "scratch").mkdir()
    result = run_selective_reextract(
        {"jobID": "j", "operation": "re_transcribe_slice", "audioWavPath": str(audio), "startMs": 500, "endMs": 1500, "engine": "mlxWhisper"},
        stt_provider_call=_heard,
    )
    assert result["sttSegments"]


def _aligner(fails: int | None = None):
    class Model:
        calls = 0

        def __call__(self, batch):
            type(self).calls += 1
            if type(self).calls == fails:
                raise RuntimeError("[METAL] out of memory")
            frames = np.asarray(batch).shape[-1] // 320
            logits = np.zeros((1, frames, len(karaoke.MMS_VOCAB) + 4), dtype=np.float32)
            logits[..., karaoke.MMS_VOCAB["a"]] = 5
            return logits

    return lambda _family, _spec: (Model(), dict(karaoke.MMS_VOCAB), karaoke.MMS_BLANK_TOKEN_ID)


def _line(name: str, **extra) -> dict:
    return {"id": name, "startMs": 200, "endMs": 1200, "text": "a", "syllables": ["a"], **extra}


def test_karaoke_batches_confine_every_override_of_a_line(places: tuple[Path, Path]) -> None:
    cache, outside = places
    good, secret = _wav(cache / "song.wav"), _wav(outside / "secret.wav")
    model = outside / "model"
    model.mkdir()
    (model / "config.json").write_text("{}")
    lines = [
        _line("good"), _line("sound", audioPath=str(secret)), _line("cache", vocalCacheDir=str(outside / "voice")),
        _line("both", audioPath=str(good), vocalCacheDir=str(cache / "voice")),
    ]
    result = karaoke.run_align_karaoke_syllables({"audioPath": str(good), "lines": lines}, aligner_loader=_aligner())
    errors = {line["id"]: line.get("error") for line in result["lines"]}
    assert errors["good"] is None and errors["both"] is None
    assert "audioPath is outside" in errors["sound"] and "vocalCacheDir is outside" in errors["cache"]
    assert not (outside / "voice").exists()

    # A model of one line, the whole song and a single line have the same limits.
    result = karaoke.run_align_karaoke_syllables({"audioPath": str(good), "lines": [_line("model", model=str(model))]})
    assert "outside the models folder" in result["lines"][0]["error"]
    for payload in (
        {"audioPath": str(secret), **_line("one")},
        {"audioPath": str(good), "vocalCacheDir": str(outside / "voice"), **_line("one")},
        {"audioPath": str(good), "wholeSong": True, "lines": [_line("a"), _line("b", vocalCacheDir=str(outside / "voice"))]},
    ):
        with pytest.raises(karaoke.KaraokeError):
            karaoke.run_align_karaoke_syllables(payload, aligner_loader=_aligner())
    with pytest.raises(ProtocolError):
        parse_request_line(json.dumps({
            "requestID": "r", "command": "align_karaoke_syllables",
            "alignKaraokeSyllables": {"audioPath": str(good), "lines": [_line("a", vocalCacheDir=["x"])]},
        }))


def test_model_folders_may_be_links_inside_the_models_folder_only(places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    cache, outside = places
    disk = cache.parent / "disk"
    (disk / "org--model").mkdir(parents=True)
    (disk / "org--model" / "config.json").write_text("{}")
    models = cache.parent / "models"
    models.symlink_to(disk)
    monkeypatch.setenv("HF_HUB_CACHE", str(models))
    assert resolve_local_audio_model_dir("org/model") == models / "org--model"
    assert resolve_local_audio_model_dir(str(models / "org--model")) == models / "org--model"
    for spec in (str(outside), "..", "../outside"):
        with pytest.raises(VocalIsolationError):
            resolve_local_audio_model_dir(spec)


@pytest.mark.parametrize("whole_song", [False, True])
def test_a_failed_forward_pass_gives_its_memory_back(places: tuple[Path, Path], whole_song: bool) -> None:
    cache, _ = places
    song, reclaimed = _wav(cache / "song.wav"), []
    payload = {"audioPath": str(song), "lines": [_line("a"), _line("b"), _line("c")], "wholeSong": whole_song}
    if whole_song:
        with pytest.raises(RuntimeError, match="out of memory"):
            karaoke.run_align_karaoke_syllables(payload, aligner_loader=_aligner(fails=1), reclaim_fn=lambda: reclaimed.append(1))
        assert reclaimed
        return
    result = karaoke.run_align_karaoke_syllables(payload, aligner_loader=_aligner(fails=2), reclaim_fn=lambda: reclaimed.append(1))
    assert ["error" in line for line in result["lines"]] == [False, True, False]
    assert len(reclaimed) == 4, "Once for each line, and again when the error let go of its tensors"


def test_a_failed_numpy_conversion_or_qwen3_pass_gives_its_memory_back(monkeypatch: pytest.MonkeyPatch) -> None:
    def broken(*_args, **_kwargs):
        raise RuntimeError("conversion")

    monkeypatch.setattr(karaoke, "mlx_to_numpy_float32", broken)
    reclaimed: list[str] = []
    sound, times = np.zeros(16_000, dtype=np.float32), dict(slice_start_seconds=0.0, line_start_seconds=0.0, line_end_seconds=1.0)
    with pytest.raises(RuntimeError):
        karaoke.align_slice_with_mms(
            lambda batch: batch, sound, ["a"], vocab=dict(karaoke.MMS_VOCAB), blank_id=0, split_morae=True,
            reclaim_fn=lambda: reclaimed.append("mms"), **times,
        )

    class Qwen:
        def _preprocess_audio(self, _audio):
            raise RuntimeError("features")

    with pytest.raises(RuntimeError, match="features"):
        karaoke.align_slice_with_qwen3(Qwen(), sound, ["a"], reclaim_fn=lambda: reclaimed.append("qwen3"), **times)
    assert reclaimed == ["mms", "qwen3"]


def _draft(*replies: list[dict], cues: int = 2) -> dict:
    return run_generate_ai_draft({
        "engine": "geminiAPI", "model": "gemini-helium", "sourceLanguage": "jpn",
        "cues": [{"id": f"c{i}", "startMs": i * 1000, "endMs": i * 1000 + 900, "text": "行くぞ"} for i in range(cues)],
        "mockResponses": [json.dumps({"cues": reply}) for reply in replies],
    })


def _row(number: int, english: str = "Go!", romaji: str = "iku zo") -> dict:
    return {"id": f"c{number}", "englishText": english, "romajiText": romaji, "confidence": "high"}


def test_ai_draft_never_accepts_missing_or_double_rows() -> None:
    for first in ([_row(0)], [_row(0), _row(1), _row(1, "Stop!")], [_row(0), _row(1, "")]):
        with pytest.raises(AIDraftError, match="1 of 2 lines"):
            _draft(first)
        assert [cue["englishText"] for cue in _draft(first, [_row(1, "Again")])["cues"]] == ["Go!", "Again"]


def test_an_incomplete_retry_never_replaces_a_more_complete_answer() -> None:
    result = _draft([_row(0, "First"), _row(1, "行け")], [_row(1, "Fixed")])
    assert [cue["englishText"] for cue in result["cues"]] == ["First", "Fixed"] and result["retriedForScript"]
    # The second answer has only foreign letters or nothing: both rows of the first one stay.
    for retry in ([_row(1, "行け")], []):
        result = _draft([_row(0, "First"), _row(1, "Second 行け")], retry)
        assert [cue["englishText"] for cue in result["cues"]] == ["First", "Second 行け"]
    # A row that only lacks Romaji is asked for once more and keeps its English.
    result = _draft([_row(0), _row(1, "Second", "")], [_row(0, "Other")])
    assert [cue["englishText"] for cue in result["cues"]] == ["Go!", "Second"] and not result["retriedForScript"]


def test_partial_enrichment_leaves_no_complete_file(tmp_path: Path) -> None:
    out = tmp_path / "run"
    segments = [{"id": f"s{i}", "startMs": i * 1000, "endMs": i * 1000 + 900, "text": "行くぞ"} for i in range(2)]
    payload = {"jobID": "j", "translatorEngine": "cloudLLM", "translatorModel": "gemini-helium", "outputDir": str(out), "segments": segments}

    def answer(count: int) -> str:
        return json.dumps({"segments": [{"id": str(i + 1), "english_translation": "Go!"} for i in range(count)]})

    partial = run_stage25_enrich(payload, llm_call=lambda *_: answer(1))
    assert partial["missingLines"] and not (out / "enrich.json").exists()
    whole = run_stage25_enrich(payload, llm_call=lambda *_: answer(2))
    assert not whole.get("missingLines") and (out / "enrich.json").is_file()


def test_a_folder_of_a_request_is_made_only_inside_the_roots(places: tuple[Path, Path]) -> None:
    cache, outside = places
    assert confined_directory(str(cache / "new"), [cache], "x").is_dir()
    with pytest.raises(ValueError):
        confined_directory(str(outside / "new"), [cache], "x")
    assert os.listdir(outside) == []

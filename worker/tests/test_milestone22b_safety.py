"""22b (S-194): every output folder of a request stays inside the trusted folders, and a copy that fails leaves nothing behind."""

import json
import os
import wave
from pathlib import Path

import pytest

from multi_lock_on_system_worker import safety, vocal_isolation
from multi_lock_on_system_worker.ass_hygiene import AssHygieneError, run_hygiene_ass
from multi_lock_on_system_worker.dvd_bitmap import DVDBitmapError, decode_bitmap_subtitles
from multi_lock_on_system_worker.font_mastering import FontMasteringError, collect_fonts
from multi_lock_on_system_worker.pgs_bitmap import PGSBitmapError, decode_pgs_subtitles
from multi_lock_on_system_worker.raw_sign_ocr import RawSignOCRError, run_raw_sign_ocr
from multi_lock_on_system_worker.run_manifest import checkpointed
from multi_lock_on_system_worker.safety import confined_directory, private_copy, trusted_roots
from multi_lock_on_system_worker.stage25_enrich import Stage25ProviderError, run_stage25_enrich
from multi_lock_on_system_worker.stage2_ocr import Stage2ProviderError, run_stage2_ocr
from multi_lock_on_system_worker.stage35_qa import Stage35ProviderError, run_stage35_qa
from multi_lock_on_system_worker.subtitle_translator import run_translate_subtitles
from multi_lock_on_system_worker.vocal_isolation import VocalIsolationError, isolate_vocals, prepare_karaoke_dry_stem

ASS = """[Script Info]
ScriptType: v4.00+

[V4+ Styles]
Format: Name, Fontname, Fontsize
Style: Default,Arial,40

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Dawn
"""


@pytest.fixture
def places(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> tuple[Path, Path]:
    """A trusted `Cache/`, and a folder beside it that a request may not use. The temporary folder is not in the list."""
    cache, outside = tmp_path / "Cache", tmp_path / "outside"
    cache.mkdir()
    outside.mkdir()
    (cache / "link").symlink_to(outside)
    monkeypatch.setenv(safety.TRUSTED_ROOTS_KEY, json.dumps([str(cache)]))
    return cache, outside


def _wav(path: Path) -> Path:
    with wave.open(str(path), "wb") as file:
        file.setparams((1, 2, 16_000, 0, "NONE", "not compressed"))
        file.writeframes(b"\x10\x00" * 16_000)
    return path


def _hygiene(folder):
    return run_hygiene_ass({"scriptText": ASS, "outputFileName": "clean.ass", "outputDir": folder})


def _fonts(folder):
    script = Path(os.environ["MLS_TEST_SCRIPT"])
    script.write_text(ASS)
    return collect_fonts([str(script)], output_dir=folder)


def _isolate(folder):
    return isolate_vocals(Path(os.environ["MLS_TEST_WAV"]), Path(folder), mode="spectral_vocal_focus")


def _dry_stem(folder):
    return prepare_karaoke_dry_stem(Path(os.environ["MLS_TEST_WAV"]), vocal_isolation_model=vocal_isolation.SUBROFORMER_REPO, vocal_cache_dir=folder)


@checkpointed("some_stage")
def _some_stage(payload):
    return {"outputDir": payload["outputDir"]}


CALLS = {
    "ass_hygiene": (_hygiene, AssHygieneError),
    "dvd_bitmap": (lambda folder: decode_bitmap_subtitles({"sourcePath": "/nothing.idx", "outputDir": folder}), DVDBitmapError),
    "font_mastering": (_fonts, FontMasteringError),
    "pgs_bitmap": (lambda folder: decode_pgs_subtitles({"sourcePath": "/nothing.sup", "outputDir": folder}), PGSBitmapError),
    "raw_sign_ocr": (lambda folder: run_raw_sign_ocr({"jobID": "j", "crops": [], "outputDir": folder}), RawSignOCRError),
    "run_manifest": (lambda folder: _some_stage({"outputDir": folder}), ValueError),
    "run_manifest checkpointDir": (lambda folder: _some_stage({"checkpointDir": folder}), ValueError),
    "stage25_enrich": (lambda folder: run_stage25_enrich({"jobID": "j", "segments": [], "outputDir": folder}), Stage25ProviderError),
    "stage2_ocr": (lambda folder: run_stage2_ocr({"jobID": "j", "cues": [], "outputDir": folder}), Stage2ProviderError),
    "stage35_qa": (lambda folder: run_stage35_qa({"jobID": "j", "cues": [], "outputDir": folder}), Stage35ProviderError),
    "isolate_vocals": (_isolate, VocalIsolationError),
    "prepare_karaoke_dry_stem": (_dry_stem, VocalIsolationError),
}


@pytest.fixture
def inputs(places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> tuple[Path, Path]:
    cache, outside = places
    monkeypatch.setenv("MLS_TEST_WAV", str(_wav(cache / "song.wav")))
    monkeypatch.setenv("MLS_TEST_SCRIPT", str(cache / "script.ass"))
    return cache, outside


@pytest.mark.parametrize("name", CALLS)
def test_output_folder_outside_the_roots_is_refused_before_it_is_made(name: str, inputs: tuple[Path, Path]) -> None:
    cache, outside = inputs
    call, error = CALLS[name]
    if name == "font_mastering":
        pytest.importorskip("font_collector")
    for folder in (outside, outside / "new", cache / "link" / "new", cache / ".." / "outside" / "new", "relative/new"):
        # `Expected`, `escapes` and `Unsafe` are the three answers of `safety`, so nothing else failed first.
        with pytest.raises(error, match="rejected|escapes|Expected|Unsafe worker"):
            call(str(folder))
    assert os.listdir(outside) == []


@pytest.mark.parametrize("name", ["ass_hygiene", "run_manifest", "stage25_enrich", "stage2_ocr", "stage35_qa", "raw_sign_ocr", "isolate_vocals"])
def test_output_folder_inside_the_roots_works(name: str, inputs: tuple[Path, Path]) -> None:
    cache, _ = inputs
    CALLS[name][0](str(cache / "job" / "stage"))
    assert (cache / "job" / "stage").is_dir()


@pytest.mark.parametrize("name", ["ass_hygiene", "run_manifest", "stage25_enrich", "stage2_ocr", "stage35_qa", "raw_sign_ocr"])
def test_no_folder_is_a_new_private_one(name: str, inputs: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    """Also when the app does not list the temporary folder, and for the stage that gets it from `checkpointed`."""
    _, outside = inputs
    made: list[str] = []

    def mkdtemp(prefix: str = "") -> str:
        made.append(str(outside / f"{prefix}{len(made)}"))
        os.mkdir(made[-1], 0o700)
        return made[-1]

    monkeypatch.setattr(safety.tempfile, "mkdtemp", mkdtemp)
    CALLS[name][0](None)
    assert len(made) == 1 and os.stat(made[0]).st_mode & 0o777 == 0o700
    # It is one folder, and the ones beside it stay closed.
    assert confined_directory(f"{made[0]}/inner", trusted_roots(), "x").is_dir()
    with pytest.raises(ValueError):
        confined_directory(f"{made[0]}-beside", trusted_roots(), "x")


def test_translation_scratch_needs_no_listed_temporary_folder(places: tuple[Path, Path]) -> None:
    cue = {"id": "c", "startMs": 0, "endMs": 1000, "text": "夜"}
    result = run_translate_subtitles({"jobID": "j", "cues": [cue]}, llm_call=lambda *_: json.dumps({"translations": [{"id": "c", "text": "Night"}]}))
    assert isinstance(result, dict)


def test_broken_list_of_folders_is_an_error_of_the_module(places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv(safety.TRUSTED_ROOTS_KEY, '["relative"]')
    with pytest.raises(PGSBitmapError):
        CALLS["pgs_bitmap"][0](None)


# MARK: - Private copies


@pytest.mark.parametrize("failure", [OSError("disk full"), KeyboardInterrupt(), OverflowError("too large")])
def test_private_copy_that_fails_leaves_nothing(failure: BaseException, places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    cache, _ = places
    source, folder = cache / "a.wav", cache / "scratch"
    source.write_bytes(b"x" * 100)
    real = os.fdopen

    class Broken:
        def __init__(self, file):
            self.file = file

        def __enter__(self):
            self.file.__enter__()
            return self

        def __exit__(self, *info):
            return self.file.__exit__(*info)

        def write(self, block):
            self.file.write(block[:10])
            self.file.flush()
            assert [path.stat().st_size for path in folder.iterdir()] == [10]
            raise failure

    monkeypatch.setattr(safety.os, "fdopen", lambda fd, mode="r", *rest: Broken(real(fd, mode, *rest)) if "w" in mode else real(fd, mode, *rest))
    with pytest.raises(type(failure)):
        private_copy(source, [cache], folder)
    assert list(folder.iterdir()) == [] and source.read_bytes() == b"x" * 100


def test_private_copy_of_a_file_that_grows_leaves_nothing(places: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch) -> None:
    """The size was fine when the file was opened, and more than the limit came while it was read."""
    cache, _ = places
    source, folder = cache / "a.wav", cache / "scratch"
    source.write_bytes(b"x" * 100)
    real = os.fstat

    def small(fd):
        info = list(real(fd))
        info[6] = 1
        return os.stat_result(info)

    monkeypatch.setattr(safety.os, "fstat", small)
    with pytest.raises(OverflowError, match="grew"):
        private_copy(source, [cache], folder, limit=50)
    assert list(folder.iterdir()) == []


def test_private_copy_keeps_a_file_that_was_there_before(places: tuple[Path, Path]) -> None:
    cache, _ = places
    source, folder = cache / "a.wav", cache / "scratch"
    source.write_bytes(b"new")
    folder.mkdir()
    (folder / "a.wav").write_bytes(b"old")
    with pytest.raises(FileExistsError):
        private_copy(source, [cache], folder)
    assert (folder / "a.wav").read_bytes() == b"old"

"""Small shared limits for worker input, provider output and checkpoints."""

from contextlib import contextmanager
import hashlib
import secrets
import sys
import json
import math
import os
from pathlib import Path
import re
import stat
import tempfile
import unicodedata
from typing import Any

MAX_BODY = 8 * 1024**2


def _number(token: str) -> int | float:
    if len(token) > 64:
        raise ValueError("Oversized JSON number.")
    value = float(token) if any(c in token for c in ".eE") else int(token)
    if not math.isfinite(value) or abs(value) > 2**53 - 1:
        raise ValueError("Invalid JSON number.")
    return value


def _validate_strings(value: Any) -> None:
    # json.loads combines valid surrogate pairs, but retains isolated halves.
    if isinstance(value, str):
        value.encode("utf-8")
    elif isinstance(value, list):
        for child in value:
            _validate_strings(child)
    elif isinstance(value, dict):
        for key, child in value.items():
            key.encode("utf-8")
            _validate_strings(child)


def bounded_json(raw: str | bytes) -> Any:
    if len(raw) > MAX_BODY or isinstance(raw, str) and len(raw.encode()) > MAX_BODY:
        raise ValueError("JSON exceeds 8 MiB.")
    try:
        value = json.loads(raw, parse_int=_number, parse_float=_number, parse_constant=_number)
        _validate_strings(value)
        return value
    except RecursionError as exc:
        raise ValueError("JSON nesting too deep.") from exc


def strip_json_fences(raw: str) -> str:
    text = (raw or "").strip()
    if text.startswith("\x60\x60\x60") and text.endswith("\x60\x60\x60"):
        text = text[3:-3].strip()
        if text[:4].lower() == "json":
            text = text[4:].strip()
    return text


def prompt_field(value: Any, limit: int = 512) -> str:
    text = unicodedata.normalize("NFKC", str(value)[:limit])
    return " ".join("".join(" " if unicodedata.category(c).startswith("C") or c in "<>\x60" else c
                            for c in text).split())[:limit]


def scrub(value: Any) -> str:
    text = str(value)
    for name, secret in os.environ.items():
        if name.endswith(("_API_KEY", "_TOKEN", "_SECRET")) and secret:
            text = text.replace(secret, "[redacted]")
    text = re.sub(r"(?i)https?://\S+|(?:sk-|AIza)[\w-]+", "[redacted]", text)
    text = re.sub(r"""(?i)(?:bearer|authorization|(?:x-goog-)?api[-_]?key|token|secret|key)["'\s:=]+(?:(?:bearer|basic)\s+)?[^\s,;]+""",
                  "[redacted]", text)
    return text


def redact(value: Any) -> str:
    return scrub(value)[:1024]


_LOCAL_ENV = frozenset({
    "PATH", "HOME", "TMPDIR", "TEMP", "TMP", "USER", "LOGNAME", "LANG", "LANGUAGE", "TZ",
    "LC_ALL", "LC_CTYPE", "LC_COLLATE", "LC_MESSAGES", "LC_MONETARY", "LC_NUMERIC", "LC_TIME",
    "VIRTUAL_ENV", "XDG_CACHE_HOME", "HF_HOME", "TORCH_HOME", "HF_HUB_CACHE", "HF_HUB_OFFLINE",
    "TRANSFORMERS_OFFLINE", "PYTHONIOENCODING", "PYTHONUNBUFFERED", "OMP_NUM_THREADS",
})


def local_subprocess_environment() -> dict[str, str]:
    return {k: v for k, v in os.environ.items() if k in _LOCAL_ENV}


def _absolute(path: Path) -> Path:
    if not path.is_absolute() or ".." in path.parts or "\0" in str(path):
        raise ValueError("Expected a confined absolute path.")
    # macOS system aliases only. Never resolve a user-controlled component.
    if sys.platform == "darwin" and path.parts[1:2] in (("var",), ("tmp",)):
        return Path("/private").joinpath(*path.parts[1:])
    return path


@contextmanager
def directory_fd(path: Path, *, create: bool = False):
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    parts = _absolute(path).parts[1:]
    fd = os.open("/", flags)
    try:
        for name in parts:
            if create:
                try:
                    os.mkdir(name, mode=0o700, dir_fd=fd)
                except FileExistsError:
                    pass
            child = os.open(name, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        yield fd
    finally:
        os.close(fd)


def output_directory(value: Any, label: str) -> Path:
    path = _absolute(Path(value) if value else Path(tempfile.mkdtemp(prefix=f"mlos-{label}-")))
    try:
        with directory_fd(path, create=True):
            return path
    except OSError as exc:
        raise ValueError("Unsafe worker output directory.") from exc


MAX_AUDIO_BYTES = 2 * 1024**3
TRUSTED_ROOTS_KEY = "MLS_TRUSTED_ROOTS"


def trusted_roots(*internal: Path) -> list[Path]:
    """Folders from which a request may name sound, caches and models. The app lists its own in the environment, as a JSON
    list. A request can never add one. Without a list, only the temporary folder counts. `internal` is for folders that the
    worker made itself."""
    listed = os.environ.get(TRUSTED_ROOTS_KEY, "").strip()
    folders = bounded_json(listed) if listed else [tempfile.gettempdir()]
    if not isinstance(folders, list) or not all(isinstance(folder, str) and folder for folder in folders):
        raise ValueError("Invalid list of trusted folders.")
    return [_absolute(Path(folder)) for folder in (*folders, *internal)]


def confined_path(path: Path, roots) -> Path:
    path = _absolute(path)
    if roots is not None and not any(path.is_relative_to(_absolute(root)) for root in roots):
        raise ValueError("Input escapes the allowed root.")
    return path


# New private folders of this process. A stage hands its own on to the next step, also when the app does not list the temporary folder.
_private_folders: set[Path] = set()


def confined_directory(value: Any, roots, label: str) -> Path:
    """An output folder that a request chose, or a new private one."""
    if not value:
        folder = output_directory(None, label)
        _private_folders.add(folder)
        return folder
    path = _absolute(Path(value))
    if not any(path.is_relative_to(folder) for folder in _private_folders):
        path = confined_path(path, roots)
    return output_directory(path, label)


@contextmanager
def confined_file(path: Path, roots, limit: int):
    path = confined_path(path, roots)
    with directory_fd(path.parent) as parent:
        fd = os.open(path.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
        with os.fdopen(fd, "rb") as file:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode):
                raise ValueError("Expected a regular file.")
            if info.st_size > limit:
                raise OverflowError("File exceeds its size limit.")
            yield file


def confined_bytes(path: Path, roots, limit: int) -> bytes:
    with confined_file(path, roots, limit) as file:
        data = file.read(limit + 1)
        if len(data) > limit:
            raise OverflowError("File grew beyond its size limit.")
        return data


def private_copy(source: Path, roots, folder: Path, limit: int = MAX_AUDIO_BYTES) -> Path:
    """Copies the file behind one open descriptor into a folder of this run, so that every later step reads the same bytes even
    if somebody replaces the source or a folder above it. A copy that fails leaves nothing behind."""
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    stem = "".join(c if c.isalnum() or c in "-_" else "_" for c in source.stem)[:64] or "audio"
    target = folder / f"{stem}.wav"
    size = 0
    with confined_file(source, roots, limit) as file:
        # A file that was there before is not ours, so this fails before anything is deleted.
        fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        try:
            with os.fdopen(fd, "wb") as copy:
                while block := file.read(4 * 1024**2):
                    size += len(block)
                    if size > limit:
                        raise OverflowError("File grew beyond its size limit.")
                    copy.write(block)
        except BaseException:
            target.unlink(missing_ok=True)
            raise
    return target


@contextmanager
def atomic_output(path: Path):
    """Create and promote through the same open directory, even if an ancestor is replaced."""
    with directory_fd(path.parent, create=True) as parent:
        name = ".mls-" + secrets.token_hex(16)
        fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=parent)
        try:
            with os.fdopen(fd, "wb") as file:
                yield file
            try:
                info = os.stat(path.name, dir_fd=parent, follow_symlinks=False)
                if not stat.S_ISREG(info.st_mode):
                    raise ValueError("Unsafe output file.")
            except FileNotFoundError:
                pass
            os.replace(name, path.name, src_dir_fd=parent, dst_dir_fd=parent)
        finally:
            try:
                os.unlink(name, dir_fd=parent)
            except FileNotFoundError:
                pass


def read_json(path: Path) -> Any:
    try:
        return bounded_json(confined_bytes(path, None, MAX_BODY))
    except OverflowError as exc:
        raise ValueError("Invalid JSON file.") from exc


def atomic_write_json(path: Path, data: Any) -> None:
    with atomic_output(path) as file:
        for chunk in json.JSONEncoder(ensure_ascii=False, allow_nan=False, sort_keys=True).iterencode(data):
            file.write(chunk.encode())
        file.write(b"\n")
        file.flush()
        os.fsync(file.fileno())


def fingerprint_for(payload: dict[str, Any]) -> str:
    inputs = {k: v for k, v in payload.items() if not k.startswith("mock") and k != "maxRateLimitWaitSeconds"}
    return hashlib.sha256(json.dumps(inputs, sort_keys=True, allow_nan=False).encode()).hexdigest()


_SPEAKER_BRACKET_RE = re.compile(r"\[+(S\d{1,8})\]+")
_SPEAKER_TOKEN_RE = re.compile(r"(?<!\[)\b(S\d{1,8})\b(?!\])")


def normalize_speaker_label(raw: Any) -> str:
    """Normalizes speaker labels (`[[S01]]`, `[S01]`, `S01` -> `S01`; preserves custom names)."""
    text = str(raw or "").strip()
    if not text:
        return ""
    cleaned = _SPEAKER_BRACKET_RE.sub(r"\1", text)
    return " ".join(cleaned.split())


def format_moss_speaker_tag(raw: Any) -> str:
    """Formats MOSS speaker labels with canonical `[Sxx]` tags for downstream LLM prompts."""
    normalized = normalize_speaker_label(raw)
    if not normalized:
        return ""
    return _SPEAKER_TOKEN_RE.sub(r"[\1]", normalized)


@contextmanager
def without_repository_code():
    """Blocks `trust_remote_code=True` when `mlx-audio` loads tokenizers from local model folders."""
    from transformers import AutoTokenizer  # type: ignore[import-not-found]

    original = AutoTokenizer.__dict__["from_pretrained"]
    load = AutoTokenizer.from_pretrained
    AutoTokenizer.from_pretrained = staticmethod(
        lambda *args, **options: load(*args, **{**options, "trust_remote_code": False, "local_files_only": True})
    )
    try:
        yield
    finally:
        AutoTokenizer.from_pretrained = original

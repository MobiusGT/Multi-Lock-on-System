"""Small shared limits for worker input, provider output and checkpoints."""

import hashlib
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


def bounded_json(raw: str | bytes) -> Any:
    if len(raw) > MAX_BODY or isinstance(raw, str) and len(raw.encode()) > MAX_BODY:
        raise ValueError("JSON exceeds 8 MiB.")
    try:
        return json.loads(raw, parse_int=_number, parse_float=_number, parse_constant=_number)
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


def redact(value: Any) -> str:
    text = str(value)[:8192]
    for name, secret in os.environ.items():
        if name.endswith(("_API_KEY", "_TOKEN", "_SECRET")) and secret:
            text = text.replace(secret, "[redacted]")
    text = re.sub(r"(?i)https?://\S+|(?:sk-|AIza)[\w-]+", "[redacted]", text)
    text = re.sub(r"""(?i)(?:bearer|authorization|(?:x-goog-)?api[-_]?key|token|secret|key)["'\s:=]+(?:bearer\s+)?[^\s,;]+""",
                  "[redacted]", text)
    return text[:1024]


def output_directory(value: Any, label: str) -> Path:
    path = Path(value) if value else Path(tempfile.mkdtemp(prefix=f"mlos-{label}-"))
    if path.is_symlink() or ".." in path.parts:
        raise ValueError("Unsafe worker output directory.")
    path.mkdir(parents=True, exist_ok=True)
    return path.resolve(strict=True)


def read_json(path: Path) -> Any:
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_BODY:
        raise ValueError("Invalid JSON file.")
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as file:
        return bounded_json(file.read(MAX_BODY + 1))


def atomic_write_json(path: Path, data: Any) -> None:
    if path.is_symlink() or path.parent.is_symlink():
        raise ValueError("Refusing symlinked checkpoint.")
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = None
    try:
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=path.parent, delete=False) as file:
            tmp = Path(file.name)
            json.dump(data, file, ensure_ascii=False, allow_nan=False, sort_keys=True)
            file.write("\n")
        os.replace(tmp, path)
    finally:
        if tmp is not None:
            tmp.unlink(missing_ok=True)


def fingerprint_for(payload: dict[str, Any]) -> str:
    inputs = {k: v for k, v in payload.items() if not k.startswith("mock") and k != "maxRateLimitWaitSeconds"}
    return hashlib.sha256(json.dumps(inputs, sort_keys=True, allow_nan=False).encode()).hexdigest()

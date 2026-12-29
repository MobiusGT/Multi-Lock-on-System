"""muxtools-inspired ASS hygiene guardrails (zero external dependencies).

Merge parity + style namespacing, bounds-safe shifting (`OutOfBoundsMode`), streaming-rip cleanup,
chapter BOM guard, a parenthesis-aware `{...}` override tokenizer and `{=mls:...}` provenance helpers.
Unknown sections and lines are preserved verbatim; only parsed `Style:`/`Dialogue:`/`Comment:` lines are rewritten.
"""

from __future__ import annotations

import os
import re
import tempfile
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any, Callable, Iterable, Sequence
from urllib.parse import quote, unquote

MAX_SCRIPT_BYTES = 32 * 1024**2
PROTECTED_TAGS = ("t", "clip", "iclip")
PARITY_KEYS = ("PlayResX", "PlayResY", "LayoutResX", "LayoutResY", "ScaledBorderAndShadow", "YCbCr Matrix")
STREAMING_STYLE_NAMES = ("Default", "Alt", "Overlap", "Italics", "Flashback", "Top")
STREAMING_STYLE_ALIASES = {"main": "Default", "italic": "Italics", "dialogue": "Default"}
COMMON_ACRONYMS = frozenset({
    "OK", "TV", "DNA", "FBI", "CIA", "USA", "UK", "EU", "UN", "NASA", "AI", "ID", "PC", "CD", "DVD", "UFO",
    "SOS", "VIP", "HQ", "NPC", "MVP", "LOL", "OMG", "ASAP", "ATM", "GPS", "CEO", "DJ", "BGM", "OP", "ED",
    "NG", "KO", "PE", "HP", "MP", "EXP", "LV", "VS", "VR", "AM", "PM", "TNT", "CPU", "SNS", "PTA",
})


class MasteringError(ValueError):
    """Base for 12-4 mastering failures (`hygiene_ass`, `snap_frame_timing`, `collect_fonts`) with a stable `code`."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code


class AssHygieneError(MasteringError):
    pass


class OutOfBoundsMode(str, Enum):
    CLAMP = "clamp"  # clamp start to 0; drop cues whose end <= 0 (or start >= duration)
    DROP = "drop"    # drop any cue starting before 0 or past the duration
    ERROR = "error"  # abort instead of emitting negative ASS timestamps

    @classmethod
    def parse(cls, value: Any) -> "OutOfBoundsMode":
        if isinstance(value, cls):
            return value
        try:
            return cls(str(value or "clamp").strip().lower())
        except ValueError as exc:
            raise AssHygieneError("invalid_out_of_bounds_mode", "outOfBoundsMode must be clamp, drop or error.") from exc


def confined_input_path(value: Any, *, suffixes: Iterable[str], max_bytes: int = MAX_SCRIPT_BYTES) -> Path:
    """Absolute, non-symlinked regular file with an allowed suffix and bounded size."""
    path = Path(str(value or ""))
    if not path.is_absolute() or ".." in path.parts or path.suffix.lower() not in set(suffixes):
        raise AssHygieneError("unsafe_path", f"Rejected input path ({path.suffix or 'no suffix'}).")
    try:
        info = path.lstat()
    except OSError as exc:
        raise AssHygieneError("missing_input", "Input file not found.") from exc
    if path.is_symlink() or not path.is_file() or info.st_size > max_bytes:
        raise AssHygieneError("unsafe_path", "Input must be a regular, non-symlinked file within size limits.")
    return path


# MARK: - Timestamps & BOM


def strip_bom(text: str) -> str:
    """Drops every UTF-8 BOM (`\\ufeff`) so chapter 1 at `00:00:00.000` is never silently lost."""
    return text.replace("﻿", "")


def read_text_strip_bom(path: Path) -> str:
    return strip_bom(path.read_bytes().decode("utf-8", errors="replace"))


def read_chapter_text(path: Any) -> str:
    """Reads an OGM/XML chapter file with BOM stripping and line-ending normalization."""
    return read_text_strip_bom(confined_input_path(path, suffixes=(".txt", ".xml", ".ogm", ".chapters"))).replace("\r\n", "\n")


def parse_ass_time(value: str) -> int:
    match = re.fullmatch(r"\s*(-?)(\d+):(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?\s*", value)
    if not match:
        raise AssHygieneError("invalid_timestamp", f"Invalid ASS timestamp {value!r}.")
    sign, h, m, s, frac = match.groups()
    ms = ((int(h) * 60 + int(m)) * 60 + int(s)) * 1000 + int((frac or "0").ljust(3, "0")[:3])
    return -ms if sign else ms


def format_ass_time(ms: int) -> str:
    """Centisecond ASS timestamp; refuses negative values instead of emitting them."""
    if ms < 0:
        raise AssHygieneError("negative_timestamp", "Refusing to emit a negative ASS timestamp.")
    cs = (int(ms) + 5) // 10
    return f"{cs // 360000}:{cs // 6000 % 60:02d}:{cs // 100 % 60:02d}.{cs % 100:02d}"


# MARK: - Parenthesis-aware override tokenizer


@dataclass(frozen=True)
class AssToken:
    kind: str  # "text" | "override"
    raw: str


def tokenize_ass_text(text: str) -> list[AssToken]:
    """Splits event text into literal text and `{...}` blocks; parentheses guard `}` inside `\\t(...)`/`\\clip(...)`.

    An unterminated `{` is kept as literal text, matching libass/VSFilter rendering.
    """
    tokens: list[AssToken] = []
    i, start, n = 0, 0, len(text)
    while i < n:
        if text[i] != "{":
            i += 1
            continue
        depth, j = 0, i + 1
        while j < n and not (text[j] == "}" and depth == 0):
            if text[j] == "(":
                depth += 1
            elif text[j] == ")":
                depth = max(0, depth - 1)
            j += 1
        if j >= n:  # unbalanced "(" (e.g. `{\pos(1,2}`): fall back to the first "}" like libass
            j = text.find("}", i)
            if j < 0:
                break
        if i > start:
            tokens.append(AssToken("text", text[start:i]))
        tokens.append(AssToken("override", text[i:j + 1]))
        i = start = j + 1
    if start < n:
        tokens.append(AssToken("text", text[start:]))
    return tokens


def split_override_tags(block_inner: str) -> tuple[str, list[str]]:
    """Splits a block body into (leading comment, `\\tag` list) on backslashes at paren depth 0 only."""
    first = block_inner.find("\\")
    if first < 0:
        return block_inner, []
    prefix, body = block_inner[:first], block_inner[first:]
    tags: list[str] = []
    depth, current = 0, ""
    for ch in body:
        if ch == "\\" and depth == 0 and current:
            tags.append(current)
            current = ""
        current += ch
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth = max(0, depth - 1)
    if current:
        tags.append(current)
    return prefix, tags


def tag_name(tag: str) -> str:
    match = re.match(r"\\(i?clip|t|[a-z]+[0-9]?|[0-9][a-z]+)", tag)
    return match.group(1) if match else ""


def rewrite_override_tags(text: str, transform: Callable[[str], str | None]) -> str:
    """Applies `transform` to every top-level tag (None deletes it); `\\t`, `\\clip`, `\\iclip` pass through untouched."""
    out: list[str] = []
    for token in tokenize_ass_text(text):
        if token.kind != "override" or token.raw.startswith("{=mls:"):
            out.append(token.raw)
            continue
        prefix, tags = split_override_tags(token.raw[1:-1])
        kept = [tag if tag_name(tag) in PROTECTED_TAGS else transform(tag) for tag in tags]
        out.append("{" + prefix + "".join(t for t in kept if t) + "}")
    return "".join(out)


def plain_text(text: str) -> str:
    return "".join(t.raw for t in tokenize_ass_text(text) if t.kind == "text").replace("\\N", " ").replace("\\n", " ").replace("\\h", " ")


# MARK: - Provenance (`{=mls:...}` + `Comment:` lines)


def encode_mls_provenance(data: dict[str, Any]) -> str:
    body = ";".join(f"{quote(str(k), safe='')}={quote(str(v), safe=' .-_')}" for k, v in sorted(data.items()) if v is not None)
    return "{=mls:" + body + "}"


def parse_mls_provenance(text: str) -> dict[str, str]:
    for token in tokenize_ass_text(text):
        if token.kind == "override" and token.raw.startswith("{=mls:"):
            pairs = (p.split("=", 1) for p in token.raw[6:-1].split(";") if "=" in p)
            return {unquote(k): unquote(v) for k, v in pairs}
    return {}


def strip_mls_provenance(text: str) -> str:
    return "".join(t.raw for t in tokenize_ass_text(text) if not (t.kind == "override" and t.raw.startswith("{=mls:")))


def attach_mls_provenance(text: str, data: dict[str, Any]) -> str:
    """Replaces any existing trailing `{=mls:...}` block; renderers ignore it as an override comment."""
    return strip_mls_provenance(text) + encode_mls_provenance(data)


def provenance_comment_line(start_ms: int, end_ms: int, style: str, data: dict[str, Any]) -> str:
    """Non-rendered `Comment:` event (Effect `mls`) that Aegisub round-trips untouched."""
    return (f"Comment: 0,{format_ass_time(start_ms)},{format_ass_time(end_ms)},{style},,0,0,0,mls,"
            + encode_mls_provenance(data))


# MARK: - Script model (lossless for unknown lines)


@dataclass
class AssEvent:
    kind: str  # "Dialogue" | "Comment"
    fields: dict[str, str]

    @property
    def start_ms(self) -> int:
        return parse_ass_time(self.fields.get("Start", "0:00:00.00"))

    @property
    def end_ms(self) -> int:
        return parse_ass_time(self.fields.get("End", "0:00:00.00"))


@dataclass
class AssScript:
    info: list[str] = field(default_factory=list)            # raw [Script Info] lines
    style_format: list[str] = field(default_factory=list)
    styles: list[dict[str, str]] = field(default_factory=list)
    event_format: list[str] = field(default_factory=list)
    events: list[AssEvent] = field(default_factory=list)
    extra_sections: list[tuple[str, list[str]]] = field(default_factory=list)

    def info_value(self, key: str) -> str | None:
        for line in self.info:
            name, sep, value = line.partition(":")
            if sep and name.strip().lower() == key.lower():
                return value.strip()
        return None

    def set_info_value(self, key: str, value: str) -> None:
        for idx, line in enumerate(self.info):
            name, sep, _ = line.partition(":")
            if sep and name.strip().lower() == key.lower():
                self.info[idx] = f"{key}: {value}"
                return
        self.info.append(f"{key}: {value}")

    def style_names(self) -> list[str]:
        return [s.get("Name", "") for s in self.styles]


DEFAULT_STYLE_FORMAT = ("Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, "
                        "Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, "
                        "Alignment, MarginL, MarginR, MarginV, Encoding").split(", ")
DEFAULT_EVENT_FORMAT = "Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text".split(", ")


def _split_fields(body: str, names: Sequence[str]) -> dict[str, str]:
    parts = body.split(",", len(names) - 1)
    parts += [""] * (len(names) - len(parts))
    return {name: value.strip() if name != "Text" else value for name, value in zip(names, parts)}


def parse_ass(text: str) -> AssScript:
    script = AssScript()
    section = ""
    for raw in strip_bom(text).replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        line = raw.rstrip()
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            section = stripped[1:-1].strip()
            if section.lower() not in ("script info", "v4+ styles", "v4 styles", "events"):
                script.extra_sections.append((section, []))
            continue
        lowered = section.lower()
        key, sep, body = line.partition(":")
        if lowered == "script info":
            if stripped:
                script.info.append(line)
        elif lowered in ("v4+ styles", "v4 styles") and sep:
            if key.strip() == "Format":
                script.style_format = [f.strip() for f in body.split(",")]
            elif key.strip() == "Style":
                script.styles.append(_split_fields(body.lstrip(), script.style_format or DEFAULT_STYLE_FORMAT))
        elif lowered == "events" and sep:
            if key.strip() == "Format":
                script.event_format = [f.strip() for f in body.split(",")]
            elif key.strip() in ("Dialogue", "Comment"):
                script.events.append(AssEvent(key.strip(), _split_fields(body.lstrip(), script.event_format or DEFAULT_EVENT_FORMAT)))
        elif script.extra_sections and stripped:
            script.extra_sections[-1][1].append(line)
    return script


def serialize_ass(script: AssScript) -> str:
    style_format = script.style_format or DEFAULT_STYLE_FORMAT
    event_format = script.event_format or DEFAULT_EVENT_FORMAT
    out = ["[Script Info]", *script.info, "", "[V4+ Styles]", "Format: " + ", ".join(style_format)]
    out += ["Style: " + ",".join(s.get(k, "") for k in style_format) for s in script.styles]
    for name, lines in script.extra_sections:
        out += ["", f"[{name}]", *lines]
    out += ["", "[Events]", "Format: " + ", ".join(event_format)]
    out += [f"{e.kind}: " + ",".join(e.fields.get(k, "") for k in event_format) for e in script.events]
    return "\n".join(out) + "\n"


# MARK: - Merge parity & style namespacing


def check_merge_parity(scripts: list[tuple[str, AssScript]]) -> list[dict[str, Any]]:
    """Structured warnings for PlayRes/LayoutRes/ScaledBorderAndShadow/YCbCr Matrix drift across merged scripts.

    `ScaledBorderAndShadow` drift is `blocking` (outline/shadow widths would change); the rest are warnings.
    """
    warnings: list[dict[str, Any]] = []
    for key in PARITY_KEYS:
        values = {label: (script.info_value(key) or "") for label, script in scripts}
        normalized = {v.strip().lower() for v in values.values() if v.strip()}
        if len(normalized) > 1:
            blocking = key == "ScaledBorderAndShadow"
            warnings.append({
                "code": f"{key.replace(' ', '').lower()}_mismatch",
                "key": key,
                "values": values,
                "severity": "blocking" if blocking else "warning",
                "message": f"{key} differs across merged scripts" + (" — merge blocked." if blocking else "."),
            })
    return warnings


def _style_signature(style: dict[str, str]) -> tuple[tuple[str, str], ...]:
    return tuple(sorted((k, v.strip().lower()) for k, v in style.items() if k != "Name"))


def rename_style_references(script: AssScript, mapping: dict[str, str]) -> None:
    """Rewrites `Style:` names, event Style fields and inline `\\r<Style>` resets."""
    if not mapping:
        return
    for style in script.styles:
        style["Name"] = mapping.get(style.get("Name", ""), style.get("Name", ""))

    def _reset(tag: str) -> str:
        if tag.startswith("\\r") and tag[2:] in mapping:
            return "\\r" + mapping[tag[2:]]
        return tag

    for event in script.events:
        event.fields["Style"] = mapping.get(event.fields.get("Style", ""), event.fields.get("Style", ""))
        if "\\r" in event.fields.get("Text", ""):
            event.fields["Text"] = rewrite_override_tags(event.fields["Text"], _reset)


def merge_scripts(base: AssScript, others: list[tuple[str, AssScript]], *, allow_blocking: bool = False) -> tuple[AssScript, dict[str, Any]]:
    """Merges `others` (prefix, script) into `base`, namespacing colliding style names as `<prefix>_<Name>`.

    Identical style definitions are shared, `base` keeps its `YCbCr Matrix`, and a blocking parity warning
    raises `AssHygieneError` unless `allow_blocking` is set.
    """
    warnings = check_merge_parity([("base", base), *others])
    if not allow_blocking and any(w["severity"] == "blocking" for w in warnings):
        raise AssHygieneError("merge_blocked", "ScaledBorderAndShadow differs across merged scripts.")
    renamed: dict[str, dict[str, str]] = {}
    existing = {s.get("Name", ""): s for s in base.styles}
    for prefix, script in others:
        safe_prefix = re.sub(r"[^A-Za-z0-9]+", "_", prefix).strip("_") or "Merged"
        mapping: dict[str, str] = {}
        for style in script.styles:
            name = style.get("Name", "")
            if name in existing and _style_signature(existing[name]) != _style_signature(style):
                candidate, n = f"{safe_prefix}_{name}", 2
                while candidate in existing:
                    candidate, n = f"{safe_prefix}_{name}_{n}", n + 1
                mapping[name] = candidate
        rename_style_references(script, mapping)
        for style in script.styles:
            if style.get("Name", "") not in existing:
                existing[style["Name"]] = style
                base.styles.append(style)
        base.events.extend(script.events)
        if mapping:
            renamed[prefix] = mapping
    return base, {"warnings": warnings, "renamedStyles": renamed}


# MARK: - Bounds-safe shifting


def resolve_out_of_bounds(start: int, end: int, mode: OutOfBoundsMode, *, limit: int | None = None,
                          label: str = "?") -> tuple[int, int] | None:
    """Shared clamp/drop/error rule for shifted ms or frame spans; None means drop, start 0 means clamped."""
    past_end = limit is not None and start >= limit
    if start < 0 or past_end:
        if mode is OutOfBoundsMode.ERROR:
            raise MasteringError("out_of_bounds", f"Cue {label} would start at {start} after shifting.")
        if mode is OutOfBoundsMode.DROP or end <= 0 or past_end:
            return None
        start = 0
    if limit is not None and end > limit and mode is OutOfBoundsMode.CLAMP:
        end = limit
    return start, end


def shift_cues(cues: list[dict[str, Any]], offset_ms: int, mode: OutOfBoundsMode | str = OutOfBoundsMode.CLAMP,
               *, duration_ms: int | None = None) -> tuple[list[dict[str, Any]], dict[str, int]]:
    """Shifts `{startMs, endMs, ...}` cues without ever emitting negative timestamps."""
    mode = OutOfBoundsMode.parse(mode)
    shifted: list[dict[str, Any]] = []
    stats = {"dropped": 0, "clamped": 0}
    for cue in cues:
        start = int(cue["startMs"]) + offset_ms
        span = resolve_out_of_bounds(start, int(cue["endMs"]) + offset_ms, mode, limit=duration_ms,
                                     label=str(cue.get("id", "?")))
        if span is None:
            stats["dropped"] += 1
            continue
        stats["clamped"] += span[0] != start
        shifted.append({**cue, "startMs": span[0], "endMs": span[1]})
    return shifted, stats


def shift_script(script: AssScript, offset_ms: int, mode: OutOfBoundsMode | str = OutOfBoundsMode.CLAMP,
                 *, duration_ms: int | None = None) -> dict[str, int]:
    cues = [{"startMs": e.start_ms, "endMs": e.end_ms, "event": e} for e in script.events]
    shifted, stats = shift_cues(cues, offset_ms, mode, duration_ms=duration_ms)
    script.events = []
    for cue in shifted:
        event: AssEvent = cue["event"]
        event.fields["Start"], event.fields["End"] = format_ass_time(cue["startMs"]), format_ass_time(cue["endMs"])
        script.events.append(event)
    return stats


# MARK: - Streaming-rip cleanup


def canonical_streaming_style(name: str) -> str | None:
    key = re.sub(r"\s+", " ", name).strip().lower()
    for canonical in STREAMING_STYLE_NAMES:
        if key == canonical.lower():
            return canonical
    return STREAMING_STYLE_ALIASES.get(key)


def normalize_streaming_styles(script: AssScript) -> dict[str, str]:
    """Folds case-variant streaming styles (`default`, `ITALICS`, `main`) onto canonical names, de-duplicating styles."""
    mapping = {name: canon for name in script.style_names()
               if (canon := canonical_streaming_style(name)) and canon != name}
    rename_style_references(script, mapping)
    seen: set[str] = set()
    unique = []
    for style in script.styles:
        if style.get("Name", "") not in seen:
            seen.add(style.get("Name", ""))
            unique.append(style)
    script.styles = unique
    return mapping


_EDGE_BREAKS = (re.compile(r"^(?:\s|\\N|\\n)+"), re.compile(r"(?:\s|\\N|\\n)+$"))


def strip_redundant_line_breaks(text: str) -> str:
    """Strips leading/trailing `\\N` (and whitespace) around override blocks without touching tags."""
    tokens = tokenize_ass_text(text)
    raws = [t.raw for t in tokens]
    texts = [i for i, t in enumerate(tokens) if t.kind == "text"]
    for order, pattern in ((texts, _EDGE_BREAKS[0]), (texts[::-1], _EDGE_BREAKS[1])):
        for i in order:  # walk inward until the first text token with visible content
            raws[i] = pattern.sub("", raws[i])
            if raws[i]:
                break
    return "".join(raws)


def is_all_caps_sign_candidate(text: str, *, acronyms: frozenset[str] = COMMON_ACRONYMS) -> bool:
    """Opt-in `.srt -> .ass` heuristic: purely uppercase ASCII letters (>= 3), not only common acronyms."""
    plain = plain_text(text)
    letters = [c for c in plain if c.isalpha()]
    if len(letters) < 3 or not all("A" <= c <= "Z" for c in letters):
        return False
    words = re.findall(r"[A-Z]+", plain)
    return not all(w in acronyms for w in words)


# MARK: - Worker command


def _load_script(entry: dict[str, Any]) -> tuple[AssScript, Path | None]:
    if isinstance(entry.get("text"), str):
        if len(entry["text"].encode()) > MAX_SCRIPT_BYTES:
            raise AssHygieneError("script_too_large", "Script text exceeds the size limit.")
        return parse_ass(entry["text"]), None
    path = confined_input_path(entry.get("path"), suffixes=(".ass", ".ssa"))
    return parse_ass(path.read_bytes().decode("utf-8", errors="replace")), path  # parse_ass strips BOMs


def run_hygiene_ass(payload: dict[str, Any]) -> dict[str, Any]:
    """`hygiene_ass`: optional merge, shift, streaming cleanup and sign detection on one primary script."""
    from .safety import confined_directory, trusted_roots

    script, primary_path = _load_script({"path": payload.get("scriptPath"), "text": payload.get("scriptText")})
    input_paths = {p.resolve() for p in [primary_path] if p}
    others: list[tuple[str, AssScript]] = []
    for idx, entry in enumerate(payload.get("mergeScripts") or []):
        if not isinstance(entry, dict):
            raise AssHygieneError("invalid_merge", "mergeScripts entries must be objects.")
        other, other_path = _load_script(entry)
        if other_path:
            input_paths.add(other_path.resolve())
        others.append((str(entry.get("prefix") or f"Merged{idx + 1}"), other))

    report: dict[str, Any] = {"warnings": [], "renamedStyles": {}, "normalizedStyles": {}, "dropped": 0, "clamped": 0,
                              "strippedLineBreaks": 0, "signCandidates": []}
    if others:
        script, merge_report = merge_scripts(script, others, allow_blocking=bool(payload.get("allowBlockingMerge")))
        report.update(merge_report)
    if payload.get("normalizeStreamingStyles"):
        report["normalizedStyles"] = normalize_streaming_styles(script)
    if payload.get("stripRedundantLineBreaks"):
        for event in script.events:
            cleaned = strip_redundant_line_breaks(event.fields.get("Text", ""))
            if cleaned != event.fields.get("Text", ""):
                event.fields["Text"] = cleaned
                report["strippedLineBreaks"] += 1
    shift_ms = int(payload.get("shiftMs") or 0)
    if shift_ms:
        duration = payload.get("durationMs")
        report.update(shift_script(script, shift_ms, payload.get("outOfBoundsMode") or "clamp",
                                   duration_ms=int(duration) if duration is not None else None))
    if payload.get("detectAllCapsSigns"):
        report["signCandidates"] = [i for i, e in enumerate(script.events)
                                    if e.kind == "Dialogue" and is_all_caps_sign_candidate(e.fields.get("Text", ""))]

    text = serialize_ass(script)
    result: dict[str, Any] = {**report, "eventCount": len(script.events), "styleCount": len(script.styles)}
    output_name = payload.get("outputFileName")
    if output_name:
        name = Path(str(output_name)).name
        if name != str(output_name) or Path(name).suffix.lower() != ".ass":
            raise AssHygieneError("unsafe_path", "outputFileName must be a bare .ass file name.")
        try:
            target = confined_directory(payload.get("outputDir"), trusted_roots(), "hygiene") / name
        except ValueError as exc:
            raise AssHygieneError("unsafe_path", f"Output folder rejected: {exc}") from exc
        if target.is_symlink() or target.resolve() in input_paths:
            raise AssHygieneError("unsafe_path", "Refusing to overwrite a source script.")
        tmp = None
        try:
            with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=target.parent, suffix=".tmp", delete=False) as file:
                tmp = Path(file.name)
                file.write(text)
            os.replace(tmp, target)
        finally:
            if tmp is not None:
                tmp.unlink(missing_ok=True)
        result["outputPath"] = str(target)
    else:
        result["assText"] = text
    return result

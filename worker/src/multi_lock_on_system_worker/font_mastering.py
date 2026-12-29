"""Thin `FontCollector` (mastering extra) adapter: ASS font collection across merged scripts.

FontCollector owns style→face matching (libass strategy), cmap glyph coverage and variable-font → `.ttc`
synthesis. This module only orchestrates it and adds MLS hardening: Unicode Default Ignorables are dropped
before coverage checks, attachment names are sanitized (`/`), payloads are SHA-256 de-duplicated and every
font is MIME-classified from its sfnt header.
"""

from __future__ import annotations

import hashlib
import os
import re
import shutil
import tempfile
import unicodedata
from pathlib import Path
from typing import Any

from .ass_hygiene import MasteringError, confined_input_path
from .safety import confined_directory, trusted_roots

# Unicode 16 DerivedCoreProperties Default_Ignorable_Code_Point ranges (never rendered, never "missing").
_DEFAULT_IGNORABLE = (
    (0x00AD, 0x00AD), (0x034F, 0x034F), (0x061C, 0x061C), (0x115F, 0x1160), (0x17B4, 0x17B5), (0x180B, 0x180F),
    (0x200B, 0x200F), (0x202A, 0x202E), (0x2060, 0x206F), (0x3164, 0x3164), (0xFE00, 0xFE0F), (0xFEFF, 0xFEFF),
    (0xFFA0, 0xFFA0), (0xFFF0, 0xFFF8), (0x1BCA0, 0x1BCA3), (0x1D173, 0x1D17A), (0xE0000, 0xE0FFF),
)
# kind -> (IANA MIME, MKVMuxer.fontMIMEType(forPath:) mkvmerge MIME, attachment extension)
FONT_KINDS = {
    "collection": ("font/collection", "application/x-truetype-font", ".ttc"),
    "otf": ("font/otf", "application/vnd.ms-opentype", ".otf"),
    "ttf": ("font/ttf", "application/x-truetype-font", ".ttf"),
}


class FontMasteringError(MasteringError):
    pass


def is_default_ignorable(char: str) -> bool:
    cp = ord(char)
    return cp >= 0xAD and any(lo <= cp <= hi for lo, hi in _DEFAULT_IGNORABLE)


def renderable_characters(chars: set[str]) -> set[str]:
    """Drops Default Ignorables, line controls and `\\h`-style spaces' control siblings before glyph checks."""
    return {c for c in chars if not is_default_ignorable(c) and unicodedata.category(c) not in ("Cc", "Zl", "Zp")}


def sanitize_font_filename(name: str) -> str:
    """Attachment-safe file name: `/`, `\\`, `:` and control characters become `_` (macOS path splitting)."""
    cleaned = "".join("_" if c in '/\\:' or unicodedata.category(c).startswith("C") else c
                      for c in unicodedata.normalize("NFC", name))
    cleaned = re.sub(r"\s+", " ", cleaned).strip(" .") or "font"
    stem, dot, ext = cleaned.rpartition(".")
    return (stem[:180] + dot + ext[:8]) if dot and stem else cleaned[:190]


def classify_font_bytes(head: bytes, suffix: str = "") -> str:
    """`collection` | `otf` | `ttf` from the sfnt tag, falling back to the file suffix."""
    tag = head[:4]
    if tag == b"ttcf":
        return "collection"
    if tag == b"OTTO":
        return "otf"
    if tag in (b"\x00\x01\x00\x00", b"true"):
        return "ttf"
    return {".ttc": "collection", ".otc": "collection", ".otf": "otf"}.get(suffix.lower(), "ttf")


def _hash_and_stage(path: Path, target_dir: Path | None) -> tuple[str, bytes, Path | None]:
    """One read pass: SHA-256, sfnt head and (with `target_dir`) a staged temp copy."""
    digest, head = hashlib.sha256(), b""
    with path.open("rb") as source, (tempfile.NamedTemporaryFile(dir=target_dir, suffix=".tmp", delete=False)
                                     if target_dir else open(os.devnull, "wb")) as sink:
        for chunk in iter(lambda: source.read(1 << 20), b""):
            head = head or chunk[:4]
            digest.update(chunk)
            sink.write(chunk)
    return digest.hexdigest(), head, Path(sink.name) if target_dir else None


def _import_font_collector() -> Any:
    try:
        import font_collector  # type: ignore[import-not-found]
    except ImportError as exc:
        raise FontMasteringError(
            "mastering_extra_missing",
            "Font collection needs the Mastering extra (FontCollector). Install it in Settings > Dependencies.",
        ) from exc
    return font_collector


def _font_dirs(values: list[Any]) -> list[Path]:
    dirs: list[Path] = []
    for value in values:
        path = Path(str(value))
        if not path.is_absolute() or ".." in path.parts or path.is_symlink() or not path.is_dir():
            raise FontMasteringError("unsafe_path", "Font directories must be absolute, existing, non-symlinked folders.")
        dirs.append(path)
    return dirs


def package_fonts(used_files: dict[Path, dict[str, Any]], target_dir: Path | None) -> list[dict[str, Any]]:
    """SHA-256 de-duplicates font payloads across merged scripts, names them safely and copies them out."""
    fonts: list[dict[str, Any]] = []
    by_hash: dict[str, dict[str, Any]] = {}
    taken: set[str] = set()
    for path, info in sorted(used_files.items(), key=lambda item: str(item[0])):
        digest, head, staged = _hash_and_stage(path, target_dir)
        try:
            if digest in by_hash:  # identical binary reached via another path/script: attach once
                by_hash[digest]["styles"] = sorted(set(by_hash[digest]["styles"]) | set(info["styles"]))
                by_hash[digest]["duplicatePaths"].append(str(path))
                continue
            kind = classify_font_bytes(head, path.suffix)
            mime, mkv_mime, extension = FONT_KINDS[kind]
            name = sanitize_font_filename(path.stem) + extension
            if name.lower() in taken:
                name = f"{Path(name).stem}-{digest[:8]}{Path(name).suffix}"
            taken.add(name.lower())
            record = {"fileName": name, "sourcePath": str(path), "sha256": digest, "sizeBytes": path.stat().st_size,
                      "kind": kind, "mimeType": mime, "mkvMimeType": mkv_mime, "styles": sorted(info["styles"]),
                      "variableCollection": bool(info.get("variableCollection")), "duplicatePaths": []}
            if staged is not None and target_dir is not None:
                destination = target_dir / name
                if destination.is_symlink():
                    raise FontMasteringError("unsafe_path", "Refusing to write through a symlinked font path.")
                os.replace(staged, destination)
                record["outputPath"] = str(destination)
            by_hash[digest] = record
            fonts.append(record)
        finally:
            if staged is not None:
                staged.unlink(missing_ok=True)
    return fonts


def collect_fonts(
    ass_paths: list[Any],
    *,
    font_dirs: list[Any] | None = None,
    exclude_system_fonts: bool = False,
    collect_draw_fonts: bool = False,
    convert_variable_to_collection: bool = True,
    output_dir: Any = None,
) -> dict[str, Any]:
    fc = _import_font_collector()
    if not ass_paths:
        raise FontMasteringError("invalid_payload", "collect_fonts needs at least one .ass script.")
    scripts = [confined_input_path(p, suffixes=(".ass", ".ssa")) for p in ass_paths]
    additional = fc.FontLoader.load_additional_fonts(_font_dirs(list(font_dirs or [])), True)
    # use_generated_fonts=False: never read FontCollector's shared /tmp cache, so results stay reproducible.
    collection = fc.FontCollection(use_system_font=not exclude_system_fonts, use_generated_fonts=False,
                                   additional_fonts=additional)
    strategy = fc.FontSelectionStrategyLibass()
    try:
        roots = trusted_roots()
        target_dir = confined_directory(output_dir, roots, "fonts") if output_dir else None
        synth_dir = confined_directory(None, roots, "varfonts")
    except ValueError as exc:
        raise FontMasteringError("unsafe_path", f"Output folder rejected: {exc}") from exc
    keep_synth = False
    fonts: list[dict[str, Any]] = []
    styles: list[dict[str, Any]] = []
    missing_fonts: list[dict[str, Any]] = []
    used_files: dict[Path, dict[str, Any]] = {}
    try:
        for script in scripts:
            document = fc.AssDocument.from_file(script)
            for style, usage in document.get_used_style(collect_draw_fonts).items():
                lines = usage.ordered_lines
                result = collection.get_used_font_by_style(style, strategy)
                base = {"script": script.name, "fontName": style.fontname, "weight": style.weight,
                        "italic": style.italic, "lines": lines}
                if result is None:
                    missing_fonts.append(base)
                    continue
                face = result.font_face
                glyphs = sorted(face.get_missing_glyphs(renderable_characters(usage.characters_used), True))
                variable = convert_variable_to_collection and isinstance(face, fc.VariableFontFace)
                if variable:
                    family = sanitize_font_filename(face.get_best_family_prefix_from_lang().value)
                    key = hashlib.sha256(f"{face.font_file.filename}:{face.font_index}".encode()).hexdigest()[:8]
                    out = synth_dir / f"{family}-{key}.ttc"
                    font_path = out if out.is_file() else face.variable_font_to_collection(out, False).filename
                else:
                    font_path = face.font_file.filename
                entry = used_files.setdefault(Path(font_path), {"styles": set(), "variableCollection": variable})
                entry["styles"].add(style.fontname)
                styles.append({**base, "resolvedFamily": face.get_best_family_name().value,
                               "fontPath": str(font_path), "fauxBold": result.need_faux_bold,
                               "mismatchBold": result.mismatch_bold, "mismatchItalic": result.mismatch_italic,
                               "missingGlyphs": glyphs})

        fonts = package_fonts(used_files, target_dir)
        # Synthesized .ttc files are copied into outputDir; without one, keep them so `sourcePath` stays valid.
        keep_synth = target_dir is None and any(f["variableCollection"] for f in fonts)
    finally:
        if not keep_synth:
            shutil.rmtree(synth_dir, ignore_errors=True)

    return {
        "fonts": fonts,
        "styles": styles,
        "missingFonts": missing_fonts,
        "missingGlyphCount": sum(len(s["missingGlyphs"]) for s in styles),
        "scriptCount": len(scripts),
        "fontCollectorVersion": getattr(fc, "__version__", ""),
    }


def run_collect_fonts(payload: dict[str, Any]) -> dict[str, Any]:
    paths = payload.get("assPaths")
    if not isinstance(paths, list) or not all(isinstance(p, str) for p in paths):
        raise FontMasteringError("invalid_payload", "assPaths must be a list of .ass paths.")
    return collect_fonts(
        paths,
        font_dirs=payload.get("fontDirs") or [],
        exclude_system_fonts=bool(payload.get("excludeSystemFonts", False)),
        collect_draw_fonts=bool(payload.get("collectDrawFonts", False)),
        convert_variable_to_collection=payload.get("convertVariableToCollection", True) is not False,
        output_dir=payload.get("outputDir"),
    )

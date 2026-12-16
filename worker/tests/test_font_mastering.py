from __future__ import annotations

import builtins
import json
from io import StringIO
from pathlib import Path

import pytest

from multi_lock_on_system_worker import font_mastering as fm
from multi_lock_on_system_worker.main import handle_request

ASS_TEMPLATE = """[Script Info]
ScriptType: v4.00+
PlayResX: 1920
PlayResY: 1080

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,{font},60,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,10,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{text}
"""


def build_font(path: Path, family: str, chars: str = "ABCDEFGHIJKLMNOPQRSTUVWXYZ ") -> Path:
    from fontTools.fontBuilder import FontBuilder
    from fontTools.pens.ttGlyphPen import TTGlyphPen

    names = [f"g{ord(c):04X}" for c in chars]
    order = [".notdef", *names]
    pen = TTGlyphPen(None)
    pen.moveTo((0, 0)); pen.lineTo((0, 500)); pen.lineTo((400, 500)); pen.lineTo((400, 0)); pen.closePath()
    glyph = pen.glyph()
    builder = FontBuilder(1000, isTTF=True)
    builder.setupGlyphOrder(order)
    builder.setupCharacterMap({ord(c): n for c, n in zip(chars, names)})
    builder.setupGlyf({n: glyph for n in order})
    builder.setupHorizontalMetrics({n: (500, 0) for n in order})
    builder.setupHorizontalHeader(ascent=800, descent=-200)
    builder.setupNameTable({"familyName": family, "styleName": "Regular"})
    builder.setupOS2(sTypoAscender=800, usWinAscent=800, usWinDescent=200, usWeightClass=400)
    builder.setupPost()
    builder.save(str(path))
    return path


def write_ass(path: Path, font: str, text: str) -> Path:
    path.write_text(ASS_TEMPLATE.format(font=font, text=text), encoding="utf-8")
    return path


def test_collects_fonts_across_merged_scripts_with_glyph_report_and_mime(tmp_path: Path) -> None:
    fonts = tmp_path / "fonts" / "nested"
    fonts.mkdir(parents=True)
    build_font(fonts / "Alpha.ttf", "MLS Alpha")
    build_font(fonts / "Beta.ttf", "MLS Beta")
    main = write_ass(tmp_path / "main.ass", "MLS Alpha", "ABC​D﻿­Z")  # ignorables are not "missing"
    op = write_ass(tmp_path / "op.ass", "MLS Beta", "ABC xyz")  # lowercase glyphs are missing
    gone = write_ass(tmp_path / "ed.ass", "Not Installed Anywhere", "ABC")
    out = tmp_path / "attachments"

    result = fm.run_collect_fonts({"assPaths": [str(main), str(op), str(gone)], "fontDirs": [str(tmp_path / "fonts")],
                                   "excludeSystemFonts": True, "outputDir": str(out)})

    by_name = {f["fileName"]: f for f in result["fonts"]}
    assert set(by_name) == {"Alpha.ttf", "Beta.ttf"}
    alpha = by_name["Alpha.ttf"]
    assert (alpha["kind"], alpha["mimeType"], alpha["mkvMimeType"]) == ("ttf", "font/ttf", "application/x-truetype-font")
    assert len(alpha["sha256"]) == 64 and Path(alpha["outputPath"]).read_bytes() == (fonts / "Alpha.ttf").read_bytes()
    styles = {s["script"]: s for s in result["styles"]}
    assert styles["main.ass"]["missingGlyphs"] == []
    assert styles["op.ass"]["missingGlyphs"] == ["x", "y", "z"]
    assert [m["fontName"] for m in result["missingFonts"]] == ["Not Installed Anywhere"]
    assert result["scriptCount"] == 3 and result["missingGlyphCount"] == 3


def test_sha256_dedupes_identical_payloads_and_sanitizes_names(tmp_path: Path) -> None:
    a = build_font(tmp_path / "Same.ttf", "MLS Same")
    b = tmp_path / "copy" / "Same Copy.ttf"
    b.parent.mkdir()
    b.write_bytes(a.read_bytes())
    fonts = fm.package_fonts({a: {"styles": {"Main"}}, b: {"styles": {"OP"}}}, None)

    assert len(fonts) == 1
    assert fonts[0]["styles"] == ["Main", "OP"] and fonts[0]["duplicatePaths"] == [str(b)]
    assert fm.sanitize_font_filename("AC/DC Bold.ttf") == "AC_DC Bold.ttf"
    assert fm.sanitize_font_filename("a\\b:c\x00d.otf") == "a_b_c_d.otf"
    assert fm.sanitize_font_filename("///") == "___"


def test_mime_classification_uses_sfnt_tags() -> None:
    assert fm.classify_font_bytes(b"ttcf") == "collection"
    assert fm.classify_font_bytes(b"OTTO") == "otf"
    assert fm.classify_font_bytes(b"\x00\x01\x00\x00") == "ttf"
    assert fm.classify_font_bytes(b"junk", ".otc") == "collection"
    assert fm.FONT_KINDS["collection"] == ("font/collection", "application/x-truetype-font", ".ttc")
    assert fm.FONT_KINDS["otf"][1] == "application/vnd.ms-opentype"


def test_default_ignorables_are_filtered() -> None:
    assert fm.renderable_characters({"A", "‍", "⁦", "️", "\U000e0041", "\n"}) == {"A"}


def test_missing_extra_degrades_with_structured_error(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    real_import = builtins.__import__

    def fake_import(name: str, *args, **kwargs):
        if name == "font_collector":
            raise ImportError("No module named 'font_collector'")
        return real_import(name, *args, **kwargs)

    monkeypatch.setattr(builtins, "__import__", fake_import)
    script = write_ass(tmp_path / "main.ass", "Arial", "Hi")
    with pytest.raises(fm.FontMasteringError) as exc:
        fm.run_collect_fonts({"assPaths": [str(script)]})
    assert exc.value.code == "mastering_extra_missing"

    stream = StringIO()
    event = handle_request({"protocolVersion": 1, "requestID": "r1", "command": "collect_fonts",
                            "collectFonts": {"assPaths": [str(script)]}}, out_stream=stream)
    assert event["kind"] == "error" and event["errorCode"] == "mastering_extra_missing"
    assert json.loads(stream.getvalue())["errorCode"] == "mastering_extra_missing"


def test_rejects_relative_and_symlinked_inputs(tmp_path: Path) -> None:
    script = write_ass(tmp_path / "main.ass", "Arial", "Hi")
    link = tmp_path / "link.ass"
    link.symlink_to(script)
    for bad in ("main.ass", str(link), str(tmp_path / ".." / "main.ass")):
        with pytest.raises(fm.MasteringError) as exc:
            fm.run_collect_fonts({"assPaths": [bad]})
        assert exc.value.code == "unsafe_path"

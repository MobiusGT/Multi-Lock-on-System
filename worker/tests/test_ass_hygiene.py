from __future__ import annotations

from io import StringIO
from pathlib import Path

import pytest

from multi_lock_on_system_worker import ass_hygiene as ah
from multi_lock_on_system_worker.main import handle_request

STYLE_FORMAT = ("Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, "
                "Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, "
                "MarginL, MarginR, MarginV, Encoding")
EVENT_FORMAT = "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"


def script(*, play_res=(1920, 1080), layout_res=None, scaled="yes", matrix="TV.709", styles=(), events=()) -> str:
    info = ["[Script Info]", "ScriptType: v4.00+", f"PlayResX: {play_res[0]}", f"PlayResY: {play_res[1]}",
            f"ScaledBorderAndShadow: {scaled}", f"YCbCr Matrix: {matrix}"]
    if layout_res:
        info += [f"LayoutResX: {layout_res[0]}", f"LayoutResY: {layout_res[1]}"]
    style_lines = [f"Style: {name},{font},60,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,10,1"
                   for name, font in styles]
    return "\n".join([*info, "", "[V4+ Styles]", STYLE_FORMAT, *style_lines, "", "[Aegisub Project Garbage]",
                      "Video File: ep01.mkv", "", "[Events]", EVENT_FORMAT, *events]) + "\n"


def dialogue(start: str, end: str, style: str, text: str, kind: str = "Dialogue") -> str:
    return f"{kind}: 0,{start},{end},{style},,0,0,0,,{text}"


def test_merge_warns_on_playres_layoutres_mismatch_and_blocks_scaled_border_drift() -> None:
    main = ah.parse_ass(script(layout_res=(1920, 1080)))
    op = ah.parse_ass(script(play_res=(1280, 720), layout_res=(1280, 720)))
    warnings = {w["key"]: w for w in ah.check_merge_parity([("main", main), ("op", op)])}
    assert set(warnings) == {"PlayResX", "PlayResY", "LayoutResX", "LayoutResY"}
    assert warnings["PlayResX"]["severity"] == "warning" and warnings["PlayResX"]["values"] == {"main": "1920", "op": "1280"}

    ed = ah.parse_ass(script(scaled="no", matrix="TV.601"))
    with pytest.raises(ah.AssHygieneError) as exc:
        ah.merge_scripts(ah.parse_ass(script()), [("ED", ed)])
    assert exc.value.code == "merge_blocked"
    merged, report = ah.merge_scripts(ah.parse_ass(script()), [("ED", ah.parse_ass(script(scaled="no", matrix="TV.601")))],
                                      allow_blocking=True)
    assert merged.info_value("YCbCr Matrix") == "TV.709"  # base matrix preserved
    assert {w["key"] for w in report["warnings"]} == {"ScaledBorderAndShadow", "YCbCr Matrix"}


def test_colliding_styles_are_namespaced_with_dialogue_and_reset_references() -> None:
    main = ah.parse_ass(script(styles=[("Default", "Arial"), ("Sign", "Impact")],
                               events=[dialogue("0:00:01.00", "0:00:02.00", "Default", "Hello")]))
    op = ah.parse_ass(script(styles=[("Default", "Comic Sans MS"), ("Sign", "Impact"), ("Romaji", "Arial")],
                             events=[dialogue("0:01:00.00", "0:01:05.00", "Default", r"{\rRomaji}ka{\rDefault}ra")]))
    merged, report = ah.merge_scripts(main, [("OP", op)])

    assert merged.style_names() == ["Default", "Sign", "OP_Default", "Romaji"]  # identical Sign is shared
    assert report["renamedStyles"] == {"OP": {"Default": "OP_Default"}}
    op_event = merged.events[1]
    assert op_event.fields["Style"] == "OP_Default"
    assert op_event.fields["Text"] == r"{\rRomaji}ka{\rOP_Default}ra"
    text = ah.serialize_ass(merged)
    assert "[Aegisub Project Garbage]\nVideo File: ep01.mkv" in text and "YCbCr Matrix: TV.709" in text


@pytest.mark.parametrize(("mode", "expected_starts", "dropped", "clamped"), [
    ("clamp", [0, 500], 1, 1),
    ("drop", [500], 2, 0),
])
def test_out_of_bounds_modes_never_emit_negative_timestamps(mode, expected_starts, dropped, clamped) -> None:
    cues = [{"id": "gone", "startMs": 0, "endMs": 400}, {"id": "edge", "startMs": 300, "endMs": 1500},
            {"id": "ok", "startMs": 1000, "endMs": 2000}]
    shifted, stats = ah.shift_cues(cues, -500, mode)
    assert [c["startMs"] for c in shifted] == expected_starts
    assert stats == {"dropped": dropped, "clamped": clamped}
    with pytest.raises(ah.MasteringError) as exc:
        ah.shift_cues(cues, -500, ah.OutOfBoundsMode.ERROR)
    assert exc.value.code == "out_of_bounds"
    with pytest.raises(ah.AssHygieneError):
        ah.format_ass_time(-10)
    with pytest.raises(ah.AssHygieneError):
        ah.OutOfBoundsMode.parse("wrap")


def test_shift_drops_cues_past_duration_and_rewrites_script_times() -> None:
    parsed = ah.parse_ass(script(styles=[("Default", "Arial")], events=[
        dialogue("0:00:00.20", "0:00:01.00", "Default", "a"), dialogue("0:23:59.00", "0:24:10.00", "Default", "b")]))
    stats = ah.shift_script(parsed, 1000, "clamp", duration_ms=1_440_000)
    assert stats == {"dropped": 1, "clamped": 0}
    assert [(e.fields["Start"], e.fields["End"]) for e in parsed.events] == [("0:00:01.20", "0:00:02.00")]


def test_streaming_rip_cleanup_bom_and_all_caps_sign_heuristic(tmp_path: Path) -> None:
    rip = ah.parse_ass(script(styles=[("default", "Arial"), ("Default", "Arial"), ("ITALICS", "Arial"), ("main", "Arial"),
                                      ("Sign-Board", "Impact")],
                              events=[dialogue("0:00:01.00", "0:00:02.00", "default", r"\N{\an8}\NHello\N"),
                                      dialogue("0:00:01.00", "0:00:02.00", "main", r"{\i1}Hi{\i0}")]))
    mapping = ah.normalize_streaming_styles(rip)
    assert mapping == {"default": "Default", "ITALICS": "Italics", "main": "Default"}
    assert rip.style_names() == ["Default", "Italics", "Sign-Board"]
    assert [e.fields["Style"] for e in rip.events] == ["Default", "Default"]
    assert ah.strip_redundant_line_breaks(r"\N{\an8}\NHello\N") == r"{\an8}Hello"
    assert ah.strip_redundant_line_breaks(r"Line one\NLine two") == r"Line one\NLine two"

    assert ah.is_all_caps_sign_candidate("DANGER: HIGH VOLTAGE")
    assert ah.is_all_caps_sign_candidate(r"{\an8}CLOSED")
    for not_sign in ("OK!", "FBI", "TV DNA", "Hi", "NO", "WAIT, Mom!", "危険"):
        assert not ah.is_all_caps_sign_candidate(not_sign), not_sign

    chapters = tmp_path / "chapters.txt"
    chapters.write_bytes("﻿CHAPTER01=00:00:00.000\r\nCHAPTER01NAME=Prologue\r\n".encode())
    assert ah.read_chapter_text(chapters).startswith("CHAPTER01=00:00:00.000\n")
    assert ah.parse_ass("﻿" + script()).info[0] == "ScriptType: v4.00+"


def test_tokenizer_preserves_transforms_and_clips() -> None:
    text = r"{\an8\t(0,500,\fs20\c&H0000FF&)\clip(m 0 0 l 100 0 100 100)\iclip(1,2,3,4)\fs40}Hi {\b1}there"
    tokens = ah.tokenize_ass_text(text)
    assert [t.kind for t in tokens] == ["override", "text", "override", "text"]
    prefix, tags = ah.split_override_tags(tokens[0].raw[1:-1])
    assert prefix == "" and tags == [r"\an8", r"\t(0,500,\fs20\c&H0000FF&)", r"\clip(m 0 0 l 100 0 100 100)",
                                     r"\iclip(1,2,3,4)", r"\fs40"]

    seen: list[str] = []

    def scale_font(tag: str) -> str | None:
        seen.append(tag)
        return r"\fs80" if tag.startswith(r"\fs") else tag

    rewritten = ah.rewrite_override_tags(text, scale_font)
    assert rewritten == text.replace(r"\fs40}", r"\fs80}")  # \fs20 inside \t(...) untouched
    assert not any(tag.startswith((r"\t(", r"\clip", r"\iclip")) for tag in seen)
    assert ah.tokenize_ass_text("{unterminated") == [ah.AssToken("text", "{unterminated")]
    assert [t.raw for t in ah.tokenize_ass_text(r"{\pos(1,2}x")] == [r"{\pos(1,2}", "x"]  # libass-style fallback


def test_mls_provenance_round_trip_is_non_destructive() -> None:
    data = {"cueID": "c-1", "speakerID": "A;B", "honorificsSpan": "0-10", "confidence": 0.82}
    tagged = ah.attach_mls_provenance(r"{\i1}Hello{\i0}", data)
    assert tagged.startswith(r"{\i1}Hello{\i0}{=mls:")
    assert ah.parse_mls_provenance(tagged) == {k: str(v) for k, v in data.items()}
    assert ah.attach_mls_provenance(tagged, {"cueID": "c-2"}).count("{=mls:") == 1
    assert ah.strip_mls_provenance(tagged) == r"{\i1}Hello{\i0}"
    assert ah.rewrite_override_tags(tagged, lambda tag: tag) == tagged
    comment = ah.provenance_comment_line(1000, 2500, "Default", {"cueID": "c-1"})
    assert comment == "Comment: 0,0:00:01.00,0:00:02.50,Default,,0,0,0,mls,{=mls:cueID=c-1}"


def test_hygiene_ass_command_writes_new_file_and_never_overwrites_source(tmp_path: Path) -> None:
    source = tmp_path / "ep01.ass"
    source.write_text(script(styles=[("default", "Arial")], events=[
        dialogue("0:00:00.10", "0:00:01.00", "default", r"WARNING\N"),
        dialogue("0:00:02.00", "0:00:03.00", "default", "fine")]), encoding="utf-8")
    original = source.read_text(encoding="utf-8")
    request = {"protocolVersion": 1, "requestID": "r", "command": "hygiene_ass", "hygieneASS": {
        "scriptPath": str(source), "normalizeStreamingStyles": True, "stripRedundantLineBreaks": True,
        "detectAllCapsSigns": True, "shiftMs": -500, "outOfBoundsMode": "drop",
        "outputDir": str(tmp_path / "out"), "outputFileName": "ep01.clean.ass"}}
    event = handle_request(request, out_stream=StringIO())
    result = event["assHygieneResult"]
    assert event["kind"] == "result" and result["dropped"] == 1 and result["eventCount"] == 1
    assert result["normalizedStyles"] == {"default": "Default"} and result["strippedLineBreaks"] == 1
    assert result["signCandidates"] == []  # the WARNING cue was dropped before sign detection
    assert "Dialogue: 0,0:00:01.50,0:00:02.50,Default,,0,0,0,,fine" in Path(result["outputPath"]).read_text()
    assert source.read_text(encoding="utf-8") == original

    overwrite = {**request["hygieneASS"], "outputDir": str(tmp_path), "outputFileName": "ep01.ass"}
    blocked = handle_request({**request, "hygieneASS": overwrite}, out_stream=StringIO())
    assert blocked["kind"] == "error" and blocked["errorCode"] == "unsafe_path"
    bad_mode = handle_request({**request, "hygieneASS": {**request["hygieneASS"], "outOfBoundsMode": "error"}},
                              out_stream=StringIO())
    assert bad_mode["errorCode"] == "out_of_bounds"

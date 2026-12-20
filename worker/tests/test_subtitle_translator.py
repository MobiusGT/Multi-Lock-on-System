"""Targeted unit tests for 12-20c `translate_subtitles` worker handler."""

from __future__ import annotations

import io
import json

import pytest

from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.protocol import ProtocolError, parse_request_line
from multi_lock_on_system_worker.subtitle_translator import (
    SubtitleTranslateError,
    build_translate_subtitles_prompt,
    parse_translate_subtitles_batch,
    run_translate_subtitles,
)


def test_transcript_grounded_relay_prompt_and_structured_json() -> None:
    captured_prompts: list[str] = []

    def fake_llm(prompt: str, engine: str, model: str) -> str:
        captured_prompts.append(prompt)
        return json.dumps(
            {
                "cues": [
                    {
                        "id": "cue-1",
                        "translatedText": "Good morning, Tanaka.",
                        "honorificsTranslatedText": "Good morning, Tanaka-senpai.",
                        "divergenceFlags": [
                            {
                                "kind": "honorifics_or_register_shift",
                                "explanation": "Foreign track dropped '-senpai' present in JP transcript.",
                            }
                        ],
                    }
                ]
            }
        )

    result = run_translate_subtitles(
        {
            "engine": "geminiAPI",
            "model": "gemini-4-hydrogen",
            "mode": "transcript_grounded_relay",
            "timingAnchor": "keep_foreign_sub_timing",
            "sourceLanguage": "spa",
            "targetLanguageCode": "eng",
            "targetLanguageName": "English",
            "dualHonorifics": True,
            "glossary": [{"term": "Tanaka", "reading": "Tanaka", "category": "Name"}],
            "characterSheetContext": "Yuki -> Tanaka: Tanaka-senpai",
            "cues": [
                {
                    "id": "cue-1",
                    "index": 1,
                    "startMs": 1000,
                    "endMs": 3200,
                    "text": "Buenos dias, Tanaka.",
                    "overlappingTranscriptLines": ["おはよう、田中先輩。"],
                    "memoryHints": ["おはよう -> Good morning"],
                }
            ],
        },
        llm_call=fake_llm,
    )

    assert len(captured_prompts) == 1
    assert "Transcript-Grounded Relay" in captured_prompts[0]
    assert "Tanaka-senpai" in captured_prompts[0]
    assert "DUAL ENGLISH HONORIFICS" in captured_prompts[0]
    assert "おはよう、田中先輩。" in captured_prompts[0]

    assert len(result["cues"]) == 1
    cue = result["cues"][0]
    assert cue["translatedText"] == "Good morning, Tanaka."
    assert cue["honorificsTranslatedText"] == "Good morning, Tanaka-senpai."
    assert cue["divergenceFlags"][0]["kind"] == "honorifics_or_register_shift"


def test_plain_text_fallback_parsing() -> None:
    batch = [
        {"id": "c1", "text": "Hola"},
        {"id": "c2", "text": "Adios"},
    ]
    parsed = parse_translate_subtitles_batch("1. Hello\n2. Goodbye", batch)
    assert parsed["c1"]["translatedText"] == "Hello"
    assert parsed["c2"]["translatedText"] == "Goodbye"


def test_protocol_ndjson_round_trip_and_validation() -> None:
    line = json.dumps(
        {
            "protocolVersion": 1,
            "requestID": "req-12-20c",
            "command": "translate_subtitles",
            "translateSubtitles": {
                "engine": "geminiAPI",
                "model": "gemini-4-hydrogen",
                "mode": "original_cc",
                "targetLanguageCode": "spa",
                "targetLanguageName": "Spanish",
                "cues": [
                    {"id": "u1", "index": 1, "startMs": 500, "endMs": 2000, "text": "Hello world"}
                ],
                "mockResponses": [
                    json.dumps(
                        {"cues": [{"id": "u1", "translatedText": "Hola mundo", "divergenceFlags": []}]}
                    )
                ],
            },
        }
    )
    req = parse_request_line(line)
    out = io.StringIO()
    terminal = handle_request(req, out_stream=out)
    assert terminal["kind"] == "result"
    assert terminal["translateSubtitlesResult"]["cues"][0]["translatedText"] == "Hola mundo"

    with pytest.raises(ProtocolError):
        parse_request_line(
            json.dumps(
                {
                    "protocolVersion": 1,
                    "requestID": "bad",
                    "command": "translate_subtitles",
                    "translateSubtitles": {"cues": "not-a-list"},
                }
            )
        )


def test_empty_cues_rejected() -> None:
    with pytest.raises(SubtitleTranslateError):
        run_translate_subtitles({"cues": []})


def test_prompt_builder_direct_relay_mode() -> None:
    prompt = build_translate_subtitles_prompt(
        [{"id": "a", "index": 1, "startMs": 0, "endMs": 1000, "text": "Bonjour ⟪ASS_0⟫monde"}],
        mode="direct_relay",
        timing_anchor="keep_foreign_sub_timing",
        source_language="fra",
        target_language_code="eng",
        target_language_name="English",
        dual_honorifics=False,
        honorifics_policy="drop",
        glossary=[],
        character_sheet_context="",
    )
    assert "⟪ASS_k⟫" in prompt
    assert "Bonjour ⟪ASS_0⟫monde" in prompt

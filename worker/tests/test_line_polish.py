"""Unit tests for S-034 AI naturalness line polish and English + Romanization-only guard."""

from __future__ import annotations

import io
import json

import pytest

from multi_lock_on_system_worker.line_polish import (
    LinePolishError,
    build_polish_line_prompt,
    contains_disallowed_script,
    run_polish_line,
)
from multi_lock_on_system_worker.main import run_stdio_loop


def test_disallowed_script_detector_catches_kana_kanji_hangul_and_allows_english_romaji() -> None:
    assert contains_disallowed_script("Hurry up! Matches 'Hayaku!' ('Quickly!') naturally.") == []
    assert contains_disallowed_script("Shingeki no Kyojin — Attack on Titan (2026).") == []
    assert contains_disallowed_script("Matches 早く!") != []
    assert contains_disallowed_script("Uses カタカナ term") != []
    assert contains_disallowed_script("Korean 한글 leak") != []
    assert contains_disallowed_script("Fullwidth punctuation。「」") != []


def test_polish_line_accepts_clean_english_and_romaji_response() -> None:
    payload = {
        "engine": "geminiAPI",
        "model": "gemini-4-hydrogen",
        "sourceLanguage": "jpn",
        "currentMasterText": "It is not like I wanted to save you or anything.",
        "candidateLines": [
            {"slotIndex": 0, "label": "Blu-ray", "text": "It is not like I wanted to save you."},
            {"slotIndex": 1, "label": "Fansub A", "text": "Don't get the wrong idea—I didn't save you for your sake."},
        ],
        "originalCC": "べつにあんたを助けたかったわけじゃないんだからね！",
        "romaji": "Betsu ni anta wo tasuketakatta wake ja nain da kara ne!",
        "aiTranslation": "It's not like I wanted to save you, okay!",
        "toneHint": "Natural Spoken",
        "mockResponses": [
            json.dumps(
                {
                    "suggestions": [
                        {
                            "text": "Don't get the wrong idea—I didn't save you for your sake!",
                            "tone": "Natural",
                            "note": "Captures the defensive cadence of 'Betsu ni... wake ja nai' smoothly.",
                        },
                        {
                            "text": "I didn't save you because I wanted to!",
                            "tone": "Concise",
                            "note": "Trimmed for fast reading speed while keeping the sharp pushback.",
                        },
                    ]
                }
            )
        ],
    }

    prompt = build_polish_line_prompt(payload)
    assert "STRICT OUTPUT SCRIPT RULE" in prompt
    assert "NEVER output Japanese Hiragana" in prompt

    result = run_polish_line(payload)
    assert result["retriedForScript"] is False
    assert len(result["suggestions"]) == 2
    assert result["suggestions"][0]["tone"] == "Natural"
    for item in result["suggestions"]:
        assert contains_disallowed_script(item["text"]) == []
        assert contains_disallowed_script(item["note"]) == []


def test_polish_line_rejects_cjk_leak_and_succeeds_after_automatic_corrective_retry() -> None:
    prompts_seen: list[str] = []

    def fake_llm(prompt: str, _engine: str, _model: str) -> str:
        prompts_seen.append(prompt)
        if len(prompts_seen) == 1:
            return json.dumps(
                {
                    "suggestions": [
                        {
                            "text": "Hurry up, we have to move!",
                            "tone": "Natural",
                            "note": "Reflects 早く行こう (let's go quickly) accurately.",
                        }
                    ]
                }
            )
        return json.dumps(
            {
                "suggestions": [
                    {
                        "text": "Hurry up, let's move!",
                        "tone": "Natural",
                        "note": "Reflects 'Hayaku ikou' ('let's go quickly') with urgent flow.",
                    },
                    {
                        "text": "Move it, now!",
                        "tone": "Concise",
                        "note": "Short punchy wording for fast action pacing.",
                    },
                ]
            }
        )

    result = run_polish_line(
        {
            "engine": "geminiAPI",
            "model": "gemini-4-hydrogen",
            "currentMasterText": "Let us go quickly.",
            "originalCC": "早く行こう！",
            "romaji": "Hayaku ikou!",
        },
        llm_call=fake_llm,
    )

    assert len(prompts_seen) == 2
    assert "STRICT VALIDATION ERROR" in prompts_seen[1]
    assert result["retriedForScript"] is True
    assert len(result["suggestions"]) == 2
    for item in result["suggestions"]:
        assert contains_disallowed_script(item["text"]) == []
        assert contains_disallowed_script(item["note"]) == []


def test_polish_line_fails_cleanly_if_retry_still_contains_cjk() -> None:
    bad_json = json.dumps(
        {
            "suggestions": [
                {
                    "text": "We must win 勝つ!",
                    "tone": "Natural",
                    "note": "Still leaked kanji.",
                }
            ]
        }
    )
    with pytest.raises(LinePolishError, match="disallowed non-Latin script"):
        run_polish_line(
            {
                "engine": "geminiAPI",
                "model": "gemini-4-hydrogen",
                "currentMasterText": "We must win.",
                "mockResponses": [bad_json, bad_json],
            }
        )


def test_stdio_polish_line_round_trip() -> None:
    req = {
        "protocolVersion": 1,
        "requestID": "req-polish-1",
        "command": "polish_line",
        "polishLine": {
            "engine": "geminiAPI",
            "model": "gemini-4-hydrogen",
            "currentMasterText": "All units, fire!",
            "romaji": "Zentai, ute!",
            "mockResponses": [
                json.dumps(
                    {
                        "suggestions": [
                            {
                                "text": "All units, open fire!",
                                "tone": "Natural",
                                "note": "Matches military cadence of 'Zentai, ute!' cleanly.",
                            }
                        ]
                    }
                )
            ],
        },
    }
    in_buf = io.StringIO(json.dumps(req) + "\n")
    out_buf = io.StringIO()

    code = run_stdio_loop(in_stream=in_buf, out_stream=out_buf)
    assert code == 0

    events = [json.loads(line) for line in out_buf.getvalue().splitlines() if line.strip()]
    terminal = events[-1]
    assert terminal["kind"] == "result"
    assert terminal["command"] == "polish_line"
    assert terminal["polishLineResult"]["suggestions"][0]["text"] == "All units, open fire!"
    assert terminal["polishLineResult"]["retriedForScript"] is False

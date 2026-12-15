from __future__ import annotations

import json
import wave
from pathlib import Path
from typing import Any

from multi_lock_on_system_worker.stage15_stt import (
    ANIME_WHISPER_REPO,
    AudioChunkSpec,
    MOSS_DIARIZE_REPO,
    run_stage15_stt,
)
from multi_lock_on_system_worker.stt_reconcile import (
    align_primary_to_moss,
    detect_repetition_loop,
    reconcile_dialogue_turns,
    stitch_chunk_speakers,
)


def _write_silence_wav(path: Path, *, duration_seconds: int = 10, sample_rate: int = 16000) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(b"\x00\x00" * (sample_rate * duration_seconds))
    return path


def test_stitch_chunk_speakers_maps_swapped_local_ids_across_chunk_boundary() -> None:
    chunk0 = AudioChunkSpec(chunk_index=0, start_offset_ms=0, end_offset_ms=120_000, path="/tmp/c0.wav")
    chunk1 = AudioChunkSpec(chunk_index=1, start_offset_ms=115_000, end_offset_ms=235_000, path="/tmp/c1.wav")

    segs0 = [
        {"id": "a1", "startMs": 10_000, "endMs": 13_000, "language": "jpn", "text": "開始する。", "speakerLabel": "S01"},
        {"id": "a2", "startMs": 116_000, "endMs": 119_000, "language": "jpn", "text": "了解した！", "speakerLabel": "S02"},
    ]
    # In chunk 1, local S01 is actually chunk 0's S02 ("了解した！"), and local S02 is a brand-new speaker -> global S03
    segs1 = [
        {"id": "b1", "startMs": 116_100, "endMs": 119_100, "language": "jpn", "text": "了解した！", "speakerLabel": "S01"},
        {"id": "b2", "startMs": 122_000, "endMs": 125_000, "language": "jpn", "text": "援護を頼む。", "speakerLabel": "S01"},
        {"id": "b3", "startMs": 126_000, "endMs": 129_000, "language": "jpn", "text": "任せておけ！", "speakerLabel": "S02"},
    ]

    stitched = stitch_chunk_speakers([(chunk0, segs0), (chunk1, segs1)], overlap_seconds=5)
    assert len(stitched) == 4
    by_text = {s["text"]: s["speakerLabel"] for s in stitched}
    assert by_text["開始する。"] == "S01"
    assert by_text["了解した！"] == "S02"
    assert by_text["援護を頼む。"] == "S02"
    assert by_text["任せておけ！"] == "S03"


def test_align_primary_to_moss_handles_many_to_one_and_preserves_unmatched_primary() -> None:
    primary = [
        {"id": "p1", "startMs": 1000, "endMs": 2000, "language": "jpn", "text": "待て、"},
        {"id": "p2", "startMs": 2050, "endMs": 3100, "language": "jpn", "text": "今行く！"},
        {"id": "p3", "startMs": 8000, "endMs": 9500, "language": "jpn", "text": "聞こえるか？"},
    ]
    moss = [
        {"id": "m1", "startMs": 950, "endMs": 3200, "language": "jpn", "text": "待て、今行く！", "speakerLabel": "S01"},
    ]

    aligned = align_primary_to_moss(primary, moss)
    assert len(aligned) == 2
    assert aligned[0]["speakerLabel"] == "S01"
    assert len(aligned[0]["primaries"]) == 2
    assert aligned[1]["moss"] is None
    assert aligned[1]["primaries"][0]["text"] == "聞こえるか？"


def test_reconcile_heuristics_agreement_repetition_penalty_and_glossary_boost() -> None:
    assert detect_repetition_loop("ありがとうありがとうありがとう") is True
    assert detect_repetition_loop("ありがとう、助かったよ。") is False

    glossary = [{"term": "ヴェーダ", "reading": "Veda", "category": "System"}]
    primary = [
        # 1. Punctuation-only difference -> agreed, keep Primary
        {"id": "p1", "startMs": 1000, "endMs": 2500, "language": "jpn", "text": "行くぞ！"},
        # 2. Repetition hallucination loop in Primary -> pick MOSS
        {"id": "p2", "startMs": 3000, "endMs": 5500, "language": "jpn", "text": "待って待って待って待って"},
        # 3. anime-whisper misspelled Show Glossary proper noun ("ベーダー") -> MOSS ("ヴェーダ") wins!
        {"id": "p3", "startMs": 6000, "endMs": 8500, "language": "jpn", "text": "ベーダーと接続した。"},
    ]
    moss = [
        {"id": "m1", "startMs": 950, "endMs": 2450, "language": "jpn", "text": "行くぞ", "speakerLabel": "S01"},
        {"id": "m2", "startMs": 3050, "endMs": 5400, "language": "jpn", "text": "待ってくれ、まだ早い！", "speakerLabel": "S02"},
        {"id": "m3", "startMs": 6050, "endMs": 8450, "language": "jpn", "text": "ヴェーダと接続した。", "speakerLabel": "S01"},
    ]

    reconciled = reconcile_dialogue_turns(primary, moss, mode="auto_heuristics", glossary=glossary)
    assert len(reconciled) == 3

    # Turn 1: agreed, keeps MOSS timing + S01 speaker + Primary text
    assert reconciled[0]["reconciliationSource"] == "agreed"
    assert reconciled[0]["text"] == "行くぞ！"
    assert reconciled[0]["startMs"] == 950
    assert reconciled[0]["speakerLabel"] == "S01"

    # Turn 2: MOSS rescues repetition loop
    assert reconciled[1]["reconciliationSource"] == "moss"
    assert reconciled[1]["text"] == "待ってくれ、まだ早い！"
    assert reconciled[1]["speakerLabel"] == "S02"
    assert reconciled[1]["primaryDialogueText"] == "待って待って待って待って"

    # Turn 3: Show Glossary boost picks MOSS over misspelled proper noun
    assert reconciled[2]["reconciliationSource"] == "moss"
    assert reconciled[2]["text"] == "ヴェーダと接続した。"
    assert reconciled[2]["speakerLabel"] == "S01"

    # Always-primary mode keeps Primary dialogue while applying MOSS timing & speakers
    primary_only = reconcile_dialogue_turns(primary, moss, mode="always_primary", glossary=glossary)
    assert primary_only[1]["text"] == "待って待って待って待って"
    assert primary_only[1]["speakerLabel"] == "S02"
    assert primary_only[1]["startMs"] == 3050


def test_reconcile_llm_tie_breaker_batches_only_ambiguous_divergent_turns_in_one_call() -> None:
    glossary = [{"term": "ソレスタルビーイング", "reading": "Celestial Being", "category": "Org"}]
    primary = [
        # Agreed -> MUST NOT go to LLM
        {"id": "p1", "startMs": 1000, "endMs": 2000, "language": "jpn", "text": "了解した。"},
        # Clear glossary heuristic win for MOSS -> MUST NOT go to LLM
        {"id": "p2", "startMs": 2500, "endMs": 4500, "language": "jpn", "text": "それが目標だ。"},
        # Genuinely ambiguous divergence -> MUST go to LLM
        {"id": "p3", "startMs": 5000, "endMs": 7000, "language": "jpn", "text": "敵は北から来る。"},
    ]
    moss = [
        {"id": "m1", "startMs": 1000, "endMs": 2000, "language": "jpn", "text": "了解した", "speakerLabel": "S01"},
        {"id": "m2", "startMs": 2500, "endMs": 4500, "language": "jpn", "text": "ソレスタルビーイングが目標だ。", "speakerLabel": "S02"},
        {"id": "m3", "startMs": 5000, "endMs": 7000, "language": "jpn", "text": "敵は南から来る。", "speakerLabel": "S01"},
    ]

    llm_calls: list[list[dict[str, Any]]] = []

    def fake_tie_breaker(turns: list[dict[str, Any]]) -> dict[str, tuple[str, str]]:
        llm_calls.append(turns)
        return {turns[0]["turn_id"]: ("moss", "Matches tactical direction context")}

    out = reconcile_dialogue_turns(
        primary,
        moss,
        mode="auto_llm_tie_breaker",
        glossary=glossary,
        tie_breaker_fn=fake_tie_breaker,
    )
    assert len(llm_calls) == 1
    assert len(llm_calls[0]) == 1
    assert llm_calls[0][0]["primaryText"] == "敵は北から来る。"

    assert out[0]["reconciliationSource"] == "agreed"
    assert out[1]["reconciliationSource"] == "moss"
    assert out[2]["reconciliationSource"] == "llm_chosen"
    assert out[2]["text"] == "敵は南から来る。"


def test_run_stage15_stt_releases_pass1_memory_before_loading_moss_second_pass(tmp_path: Path) -> None:
    wav_path = _write_silence_wav(tmp_path / "ep01.wav", duration_seconds=10)
    events: list[str] = []

    def fake_primary(_spec: AudioChunkSpec, _engine: str, _model: str) -> list[dict[str, Any]]:
        events.append("pass1_run")
        return [
            {"startMs": 1000, "endMs": 3000, "text": "ベーダーに繋げ！"},
        ]

    def fake_moss(_spec: AudioChunkSpec, _model: str) -> str:
        events.append("pass2_moss_run")
        return "[00:00.950][[S01]]ヴェーダに繋げ！[00:03.100]"

    def on_memory(report: Any) -> None:
        events.append(f"memory:{report.stage_label}")

    result = run_stage15_stt(
        {
            "jobID": "s038-seq",
            "audioWavPath": str(wav_path),
            "sourceLanguage": "jpn",
            "engine": "mlxWhisper",
            "model": ANIME_WHISPER_REPO,
            "glossary": [{"term": "ヴェーダ", "reading": "Veda", "category": "System"}],
            "outputDir": str(tmp_path / "out"),
            "enableMossSecondPass": True,
            "mossExecutionMode": "local_sequential",
            "mossModel": MOSS_DIARIZE_REPO,
            "mossReconciliationMode": "auto_heuristics",
        },
        on_memory=on_memory,
        provider_call=fake_primary,
        moss_provider_call=fake_moss,
    )

    assert events == [
        "pass1_run",
        "memory:stage15_pass1_mlxWhisper",
        "pass2_moss_run",
        "memory:stage15_pass2_moss",
    ]
    assert result["memoryReleased"] is True
    assert len(result["segments"]) == 1
    seg = result["segments"][0]
    assert seg["speakerLabel"] == "S01"
    assert seg["text"] == "ヴェーダに繋げ！"
    assert seg["reconciliationSource"] == "moss"
    assert seg["primaryDialogueText"] == "ベーダーに繋げ！"

    persisted = json.loads((tmp_path / "out" / "stt.json").read_text(encoding="utf-8"))
    assert persisted[0]["speakerLabel"] == "S01"

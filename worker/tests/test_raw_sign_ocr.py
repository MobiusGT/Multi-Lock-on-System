"""Unit tests for 12-20b-2 opt-in raw_sign_ocr worker handler."""

from __future__ import annotations

import io
import json
from pathlib import Path

import pytest
from PIL import Image

from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.protocol import ProtocolError, parse_request_line
from multi_lock_on_system_worker.raw_sign_ocr import (
    MockRawSignProvider,
    RawSignOCRError,
    parse_and_normalize_bbox,
    run_raw_sign_ocr,
)


def _write_png(path: Path, size: tuple[int, int] = (32, 16), color: tuple[int, int, int] = (240, 240, 240)) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.new("RGB", size, color=color).save(path, format="PNG")
    return path


def test_protocol_accepts_and_validates_raw_sign_ocr() -> None:
    good = json.dumps(
        {
            "protocolVersion": 1,
            "requestID": "req-raw-1",
            "command": "raw_sign_ocr",
            "rawSignOCR": {"crops": []},
        }
    )
    parsed = parse_request_line(good)
    assert parsed["command"] == "raw_sign_ocr"

    bad = json.dumps(
        {
            "protocolVersion": 1,
            "requestID": "req-raw-2",
            "command": "raw_sign_ocr",
            "rawSignOCR": {"crops": "not-a-list"},
        }
    )
    with pytest.raises(ProtocolError) as exc_info:
        parse_request_line(bad)
    assert exc_info.value.code == "invalid_raw_sign_ocr"


def test_bbox_normalization_clamps_and_rejects_invalid() -> None:
    clamped = parse_and_normalize_bbox({"x": -0.2, "y": 0.95, "width": 0.25, "height": 0.20})
    assert clamped.x == pytest.approx(0.0)
    assert clamped.width == pytest.approx(0.25)
    assert clamped.y == pytest.approx(0.80)
    assert clamped.height == pytest.approx(0.20)
    assert clamped.x + clamped.width <= 1.0
    assert clamped.y + clamped.height <= 1.0

    tiny = parse_and_normalize_bbox({"x": 0.5, "y": 0.5, "width": 0.0001, "height": 0.0001})
    assert tiny.width >= 0.005
    assert tiny.height >= 0.005

    with pytest.raises(RawSignOCRError) as exc_neg:
        parse_and_normalize_bbox({"x": 0.1, "y": 0.1, "width": 0.0, "height": 0.2})
    assert exc_neg.value.code == "invalid_bbox"

    with pytest.raises(RawSignOCRError) as exc_nan:
        parse_and_normalize_bbox({"x": float("nan"), "y": 0.1, "width": 0.2, "height": 0.2})
    assert exc_nan.value.code == "invalid_bbox"


def test_rejects_symlink_traversal_and_outside_paths(tmp_path: Path) -> None:
    out_dir = tmp_path / "Cache" / "JOB-1" / "raw_sign_ocr"
    staged_dir = out_dir / "staged_inputs" / "crops"
    staged_dir.mkdir(parents=True)
    outside = _write_png(tmp_path / "outside.png")

    # 1. Direct path outside outputDir
    with pytest.raises(RawSignOCRError) as exc_outside:
        run_raw_sign_ocr(
            {
                "jobID": "JOB-1",
                "outputDir": str(out_dir),
                "crops": [
                    {
                        "sign_id": "s1",
                        "crop_path": str(outside),
                        "bbox_normalized": {"x": 0.2, "y": 0.1, "width": 0.3, "height": 0.1},
                        "start_ms": 1000,
                        "end_ms": 3000,
                    }
                ],
                "mockResponses": ['{"signs":[]}'],
            }
        )
    assert exc_outside.value.code == "unsafe_crop_path"

    # 2. Parent traversal via ..
    traversal_path = str(staged_dir / ".." / ".." / ".." / ".." / "outside.png")
    with pytest.raises(RawSignOCRError) as exc_trav:
        run_raw_sign_ocr(
            {
                "jobID": "JOB-1",
                "outputDir": str(out_dir),
                "crops": [
                    {
                        "sign_id": "s1",
                        "crop_path": traversal_path,
                        "bbox_normalized": {"x": 0.2, "y": 0.1, "width": 0.3, "height": 0.1},
                        "start_ms": 1000,
                        "end_ms": 3000,
                    }
                ],
                "mockResponses": ['{"signs":[]}'],
            }
        )
    assert exc_trav.value.code == "unsafe_crop_path"

    # 3. Symlink inside staged_inputs pointing outside
    sym_file = staged_dir / "link.png"
    sym_file.symlink_to(outside)
    with pytest.raises(RawSignOCRError) as exc_sym:
        run_raw_sign_ocr(
            {
                "jobID": "JOB-1",
                "outputDir": str(out_dir),
                "crops": [
                    {
                        "sign_id": "s1",
                        "crop_path": str(sym_file),
                        "bbox_normalized": {"x": 0.2, "y": 0.1, "width": 0.3, "height": 0.1},
                        "start_ms": 1000,
                        "end_ms": 3000,
                    }
                ],
                "mockResponses": ['{"signs":[]}'],
            }
        )
    assert exc_sym.value.code == "unsafe_crop_path"


def test_handles_empty_missing_and_unreadable_crops_cleanly(tmp_path: Path) -> None:
    out_dir = tmp_path / "Cache" / "JOB-2" / "raw_sign_ocr"
    crops_dir = out_dir / "staged_inputs" / "crops"
    valid_png = _write_png(crops_dir / "valid.png")
    empty_png = crops_dir / "empty.png"
    empty_png.write_bytes(b"")
    corrupt_png = crops_dir / "corrupt.png"
    corrupt_png.write_bytes(b"not a real png file at all")
    missing_png = crops_dir / "missing.png"

    provider = MockRawSignProvider(
        [
            json.dumps(
                {
                    "signs": [
                        {
                            "sign_id": "sign-valid",
                            "source_japanese": "立入禁止",
                            "translated_text": "KEEP OUT",
                            "confidence": 0.96,
                            "suggested_kind": "sign",
                            "skipped_reason": None,
                        }
                    ]
                }
            )
        ]
    )

    memory_events: list[str] = []
    result = run_raw_sign_ocr(
        {
            "jobID": "JOB-2",
            "engine": "mlxVLM",
            "model": "mlx-community/Qwen3.5-VL-7B",
            "outputDir": str(out_dir),
            "targetLanguage": "English",
            "frameWidth": 1920,
            "frameHeight": 1080,
            "glossary": [{"term": "Neo Tokyo", "reading": "ネオ東京", "category": "Place"}],
            "characterSheetContext": "Haru: protagonist",
            "crops": [
                {
                    "sign_id": "sign-empty",
                    "crop_path": str(empty_png),
                    "bbox_normalized": {"x": 0.1, "y": 0.1, "width": 0.2, "height": 0.1},
                    "start_ms": 1000,
                    "end_ms": 2000,
                },
                {
                    "sign_id": "sign-valid",
                    "crop_path": str(valid_png),
                    "bbox_normalized": {"x": 0.4, "y": 0.2, "width": 0.2, "height": 0.1},
                    "start_ms": 3000,
                    "end_ms": 6000,
                },
                {
                    "sign_id": "sign-corrupt",
                    "crop_path": str(corrupt_png),
                    "bbox_normalized": {"x": 0.6, "y": 0.3, "width": 0.2, "height": 0.1},
                    "start_ms": 7000,
                    "end_ms": 8000,
                },
                {
                    "sign_id": "sign-missing",
                    "crop_path": str(missing_png),
                    "bbox_normalized": {"x": 0.2, "y": 0.7, "width": 0.2, "height": 0.1},
                    "start_ms": 9000,
                    "end_ms": 10000,
                },
            ],
        },
        provider_override=provider,
        on_memory=lambda r: memory_events.append(r.stage_label),
    )

    assert memory_events == ["raw_sign_ocr_mlxVLM"]
    assert len(provider.calls) == 1
    assert provider.calls[0][0] == ["sign-valid"]
    assert "Neo Tokyo" in provider.calls[0][1]
    assert "Haru: protagonist" in provider.calls[0][1]

    by_id = {item["sign_id"]: item for item in result["signs"]}
    assert [item["sign_id"] for item in result["signs"]] == [
        "sign-empty",
        "sign-valid",
        "sign-corrupt",
        "sign-missing",
    ]
    assert by_id["sign-empty"]["skipped_reason"] == "empty_crop"
    assert by_id["sign-corrupt"]["skipped_reason"] == "unreadable_crop"
    assert by_id["sign-missing"]["skipped_reason"] == "missing_crop"
    assert by_id["sign-valid"]["source_japanese"] == "立入禁止"
    assert by_id["sign-valid"]["translated_text"] == "KEEP OUT"
    assert by_id["sign-valid"]["suggested_kind"] == "sign"
    assert by_id["sign-valid"]["skipped_reason"] is None


def test_ndjson_dispatch_round_trip_and_schema_retry(tmp_path: Path) -> None:
    out_dir = tmp_path / "Cache" / "JOB-3" / "raw_sign_ocr"
    crop_path = _write_png(out_dir / "staged_inputs" / "crops" / "title.png")
    stream = io.StringIO()

    request = {
        "protocolVersion": 1,
        "requestID": "req-raw-ndjson",
        "command": "raw_sign_ocr",
        "rawSignOCR": {
            "jobID": "JOB-3",
            "engine": "geminiAPI",
            "model": "gemini-4-hydrogen",
            "outputDir": str(out_dir),
            "frameWidth": 1920,
            "frameHeight": 1080,
            "crops": [
                {
                    "signId": "title-1",
                    "cropPath": str(crop_path),
                    "bboxNormalized": {"x": 0.25, "y": 0.4, "width": 0.5, "height": 0.15},
                    "startMs": 5000,
                    "endMs": 9000,
                }
            ],
            "mockResponses": [
                "not valid json",
                json.dumps(
                    {
                        "signs": [
                            {
                                "sign_id": "title-1",
                                "source_japanese": "第1話 始まりの朝",
                                "translated_text": "Episode 1: The First Morning",
                                "confidence": 0.98,
                                "suggested_kind": "titleCard",
                                "skipped_reason": None,
                            }
                        ]
                    }
                ),
            ],
        },
    }

    terminal = handle_request(request, out_stream=stream)
    assert terminal["kind"] == "result"
    assert terminal["command"] == "raw_sign_ocr"
    signs = terminal["rawSignOCRResult"]["signs"]
    assert len(signs) == 1
    assert signs[0]["sign_id"] == "title-1"
    assert signs[0]["suggested_kind"] == "title_card"
    assert signs[0]["translated_text"] == "Episode 1: The First Morning"

    events = [json.loads(line) for line in stream.getvalue().splitlines() if line.strip()]
    assert any(ev["kind"] == "memory" for ev in events)
    assert events[-1]["kind"] == "result"


def test_rejects_duplicate_sign_ids_and_inverted_timestamps(tmp_path: Path) -> None:
    out_dir = tmp_path / "out"
    out_dir.mkdir()
    crop_path = _write_png(out_dir / "a.png")

    with pytest.raises(RawSignOCRError) as exc_dup:
        run_raw_sign_ocr(
            {
                "outputDir": str(out_dir),
                "crops": [
                    {
                        "sign_id": "dup",
                        "crop_path": str(crop_path),
                        "bbox_normalized": {"x": 0.1, "y": 0.1, "width": 0.2, "height": 0.1},
                        "start_ms": 0,
                        "end_ms": 1000,
                    },
                    {
                        "sign_id": "dup",
                        "crop_path": str(crop_path),
                        "bbox_normalized": {"x": 0.2, "y": 0.2, "width": 0.2, "height": 0.1},
                        "start_ms": 1000,
                        "end_ms": 2000,
                    },
                ],
                "mockResponses": ['{"signs":[]}'],
            }
        )
    assert exc_dup.value.code == "invalid_payload"

    with pytest.raises(RawSignOCRError) as exc_time:
        run_raw_sign_ocr(
            {
                "outputDir": str(out_dir),
                "crops": [
                    {
                        "sign_id": "bad-time",
                        "crop_path": str(crop_path),
                        "bbox_normalized": {"x": 0.1, "y": 0.1, "width": 0.2, "height": 0.1},
                        "start_ms": 5000,
                        "end_ms": 2000,
                    }
                ],
                "mockResponses": ['{"signs":[]}'],
            }
        )
    assert exc_time.value.code == "invalid_payload"


def test_raw_sign_descriptor_snapshot_and_ancestor_confinement(tmp_path, monkeypatch):
    from multi_lock_on_system_worker import safety
    from multi_lock_on_system_worker.raw_sign_ocr import MAX_CROP_BYTES

    out = tmp_path / "out"
    crop = _write_png(out / "frame.png")
    original = crop.read_bytes()
    outside = tmp_path / "outside"
    outside.mkdir()
    (tmp_path / "alias").symlink_to(outside)
    payload = {"outputDir": str(out), "crops": [{"signId": "s", "cropPath": str(crop),
               "bboxNormalized": {"x": 0, "y": 0, "width": 1, "height": 1}}]}
    with pytest.raises(RawSignOCRError):
        run_raw_sign_ocr(dict(payload, outputDir=str(tmp_path / "alias/new/raw")))
    assert not list(outside.iterdir())
    replacement = _write_png(outside / "other.png", color=(20, 30, 40))
    real_fstat = safety.os.fstat
    inode = crop.stat().st_ino

    def swap(fd):
        info = real_fstat(fd)
        if info.st_ino == inode and replacement.exists():
            replacement.replace(crop)
        return info

    monkeypatch.setattr(safety.os, "fstat", swap)
    observed = []

    class Provider(MockRawSignProvider):
        def recognize_and_translate(self, crops, prompt, config):
            observed.append(crops[0][1])
            return '{"signs":[{"sign_id":"s","source_japanese":"字"}]}'

    provider = Provider([])
    run_raw_sign_ocr(payload, provider_override=provider)
    assert observed == [original] and crop.read_bytes() != original
    with crop.open("wb") as file:
        file.truncate(MAX_CROP_BYTES + 1)
    result = run_raw_sign_ocr(payload, provider_override=provider)
    assert observed == [original]
    assert result["signs"][0]["skipped_reason"] == "oversized_crop"

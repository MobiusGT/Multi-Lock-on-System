from __future__ import annotations

import sys
import wave
from pathlib import Path
from typing import Any

import numpy as np
import pytest

from multi_lock_on_system_worker import speaker_stitcher
from multi_lock_on_system_worker.speaker_stitcher import (
    BACKEND_NONE,
    BACKEND_OVERLAP,
    BACKEND_PASSTHROUGH,
    BACKEND_SPECTRAL,
    BACKEND_WAVLM,
    WAVLM_SV_REPO,
    _from_pretrained,
    _max_weight_assignment,
    build_speaker_centroids,
    extract_speaker_centroids,
    select_representative_clip,
    stitch_speakers_across_chunks,
)
from multi_lock_on_system_worker.stage15_stt import AudioChunkSpec

SAMPLE_RATE = 16_000
VOICE_F0 = {"alice": 220.0, "bob": 110.0, "carol": 330.0}

# Episode turns as (voice, startMs, endMs). Chunk 0 covers 0–20 s and chunk 1 covers 20–40 s.
CHUNK_0_TURNS = [("alice", 1_000, 3_500), ("bob", 4_000, 6_500), ("alice", 7_000, 9_500), ("bob", 10_000, 12_500)]
CHUNK_1_TURNS = [
    ("bob", 21_000, 23_500), ("alice", 24_000, 26_500), ("carol", 27_000, 29_500),
    ("bob", 30_000, 32_500), ("alice", 33_000, 35_500), ("carol", 36_000, 38_500),
]

Chunks = list[tuple[AudioChunkSpec, list[dict[str, Any]]]]


@pytest.fixture(autouse=True)
def _hf_offline(monkeypatch: pytest.MonkeyPatch) -> None:
    """No test in this module may reach the network or the Hugging Face hub."""
    monkeypatch.setenv("HF_HUB_OFFLINE", "1")
    monkeypatch.setenv("TRANSFORMERS_OFFLINE", "1")


def _voice(f0: float, frames: int, rng: np.random.Generator) -> np.ndarray:
    """A harmonic "voice" with a 4 Hz syllable envelope and faint noise: clean, unclipped and above RMS gates."""
    t = np.arange(frames) / SAMPLE_RATE
    harmonics = sum((0.5 / k) * np.sin(2 * np.pi * f0 * k * t) for k in range(1, 6))
    envelope = 0.6 + 0.4 * np.sin(2 * np.pi * 4 * t)
    return 0.2 * harmonics * envelope + 0.002 * rng.standard_normal(frames)


@pytest.fixture(scope="module")
def episode_wav(tmp_path_factory: pytest.TempPathFactory) -> Path:
    rng = np.random.default_rng(7)
    audio = np.zeros(40 * SAMPLE_RATE)
    for voice, start_ms, end_ms in CHUNK_0_TURNS + CHUNK_1_TURNS:
        a, b = start_ms * SAMPLE_RATE // 1000, end_ms * SAMPLE_RATE // 1000
        audio[a:b] = _voice(VOICE_F0[voice], b - a, rng)
    path = tmp_path_factory.mktemp("stitch") / "episode.wav"
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        wf.writeframes((np.clip(audio, -1.0, 1.0) * 32767).astype("<i2").tobytes())
    return path


def _segments(turns: list[tuple[str, int, int]], labels: dict[str, str], prefix: str) -> list[dict[str, Any]]:
    # `text` carries the ground-truth voice so assertions can read it back after relabeling.
    return [
        {"id": f"{prefix}{i}", "startMs": s, "endMs": e, "language": "jpn", "text": voice, "speakerLabel": labels[voice]}
        for i, (voice, s, e) in enumerate(turns)
        if voice in labels
    ]


def _two_chunks(wav: Path, labels0: dict[str, str], labels1: dict[str, str]) -> Chunks:
    return [
        (AudioChunkSpec(0, 0, 20_000, str(wav)), _segments(CHUNK_0_TURNS, labels0, "a")),
        (AudioChunkSpec(1, 20_000, 40_000, str(wav)), _segments(CHUNK_1_TURNS, labels1, "b")),
    ]


def _labels_by_voice(chunks: Chunks) -> dict[str, set[str]]:
    out: dict[str, set[str]] = {}
    for _spec, segs in chunks:
        for seg in segs:
            out.setdefault(seg["text"], set()).add(seg["speakerLabel"])
    return out


def _snapshot(chunks: Chunks) -> list[list[tuple[str, str]]]:
    return [[(s["id"], s["speakerLabel"]) for s in segs] for _spec, segs in chunks]


class _PitchEmbedder:
    """Stub speaker embedder: a one-hot vector on the clip's dominant F0 (no torch, no model weights)."""

    def __init__(self) -> None:
        self.closed = False
        self.clips = 0

    def embed(self, clip: np.ndarray) -> np.ndarray:
        self.clips += 1
        spectrum = np.abs(np.fft.rfft(clip))
        freqs = np.fft.rfftfreq(clip.size, 1.0 / SAMPLE_RATE)
        voiced = freqs > 60.0
        peak = freqs[voiced][np.argmax(spectrum[voiced])]
        return np.array([1.0 if abs(peak - f0) < 20 else 0.0 for f0 in sorted(VOICE_F0.values())] + [0.01])

    def close(self) -> None:
        self.closed = True


# MARK: - Acoustic matching with a stub embedder


@pytest.mark.parametrize(
    ("labels0", "labels1", "expected"),
    [
        (
            {"alice": "S01", "bob": "S02"},
            {"bob": "S01", "alice": "S02", "carol": "S03"},
            {"alice": "S01", "bob": "S02", "carol": "S03"},
        ),
        (
            {"alice": "SPEAKER_00", "bob": "SPEAKER_01"},
            {"bob": "SPEAKER_00", "alice": "SPEAKER_01", "carol": "SPEAKER_02"},
            {"alice": "SPEAKER_00", "bob": "SPEAKER_01", "carol": "SPEAKER_02"},
        ),
        (
            {"alice": "Speaker A", "bob": "Speaker B"},
            {"bob": "Speaker A", "alice": "Speaker B", "carol": "Speaker C"},
            {"alice": "SPEAKER_00", "bob": "SPEAKER_01", "carol": "SPEAKER_02"},
        ),
    ],
    ids=["moss-S01", "pyannote-SPEAKER_00", "freeform-labels"],
)
def test_stub_embedder_matches_swapped_chunk_labels_one_to_one(
    episode_wav: Path, labels0: dict[str, str], labels1: dict[str, str], expected: dict[str, str]
) -> None:
    chunks = _two_chunks(episode_wav, labels0, labels1)
    before = _snapshot(chunks)
    stubs: list[_PitchEmbedder] = []

    def factory() -> _PitchEmbedder:
        stubs.append(_PitchEmbedder())
        return stubs[-1]

    result = stitch_speakers_across_chunks(chunks, wav_path=episode_wav, embedder_factory=factory)

    assert result.report.backend == BACKEND_WAVLM
    assert _labels_by_voice(result.chunk_results) == {voice: {label} for voice, label in expected.items()}
    assert _snapshot(chunks) == before  # inputs are never mutated
    assert len(stubs) == 1 and stubs[0].closed and stubs[0].clips > 0

    payload = result.report.to_payload()
    assert (payload["chunkCount"], payload["localSpeakerCount"], payload["globalSpeakerCount"]) == (2, 5, 3)
    rows = {(row["chunkIndex"], row["localLabel"]): row for row in payload["mapping"]}
    assert rows[(1, labels1["alice"])]["method"] == "embedding"
    assert rows[(1, labels1["alice"])]["similarity"] == pytest.approx(1.0)
    assert rows[(1, labels1["carol"])]["method"] == "new_speaker"
    assert payload["warnings"] == []


def test_one_to_one_matching_never_merges_two_speakers_from_the_same_chunk(episode_wav: Path) -> None:
    # The chunk 1 diarizer split Alice into two local speakers; both match Alice's centroid perfectly,
    # but a one-to-one assignment can give Alice's global ID to only one of them.
    chunks: Chunks = [
        (AudioChunkSpec(0, 0, 20_000, str(episode_wav)), _segments(CHUNK_0_TURNS, {"alice": "S01", "bob": "S02"}, "a")),
        (
            AudioChunkSpec(1, 20_000, 40_000, str(episode_wav)),
            [
                {"id": "b0", "startMs": 21_000, "endMs": 23_500, "text": "bob", "speakerLabel": "S03"},
                {"id": "b1", "startMs": 24_000, "endMs": 26_500, "text": "alice", "speakerLabel": "S01"},
                {"id": "b2", "startMs": 30_000, "endMs": 32_500, "text": "bob", "speakerLabel": "S03"},
                {"id": "b3", "startMs": 33_000, "endMs": 35_500, "text": "alice", "speakerLabel": "S02"},
            ],
        ),
    ]

    result = stitch_speakers_across_chunks(chunks, wav_path=episode_wav, embedder_factory=_PitchEmbedder)

    chunk1 = {seg["id"]: seg["speakerLabel"] for seg in result.chunk_results[1][1]}
    assert chunk1["b0"] == chunk1["b2"] == "S02"
    assert {chunk1["b1"], chunk1["b3"]} == {"S01", "S03"}
    assert result.report.global_speaker_count == 3
    methods = sorted(row["method"] for row in result.report.mapping if row["chunkIndex"] == 1)
    assert methods == ["embedding", "embedding", "new_speaker"]


def test_max_weight_assignment_is_optimal_rather_than_greedy() -> None:
    # Greedy would give row 0 its best column (0.95) and strand row 1; the optimum pairs both.
    assert _max_weight_assignment([[0.95, 0.94], [0.93, 0.50]], 0.86) == [1, 0]
    # Below-threshold or missing scores always fall to the private "new speaker" column.
    assert _max_weight_assignment([[0.85, None], [None, 0.99]], 0.86) == [-1, 1]
    assert _max_weight_assignment([[0.9]], 0.86) == [0]
    assert _max_weight_assignment([], 0.86) == []


# MARK: - Offline fallback tiers


@pytest.mark.parametrize(
    ("mode", "warning_codes"),
    [("auto", ["speaker_stitch_wavlm_unavailable"]), ("spectral", [])],
)
def test_spectral_fallback_matches_synthetic_voices_offline(
    episode_wav: Path, monkeypatch: pytest.MonkeyPatch, mode: str, warning_codes: list[str]
) -> None:
    # Simulate a worker without the `diarization` extra so `auto` cannot load WavLM.
    monkeypatch.setitem(sys.modules, "torch", None)
    chunks = _two_chunks(
        episode_wav, {"alice": "S01", "bob": "S02"}, {"bob": "S01", "alice": "S02", "carol": "S03"}
    )

    result = stitch_speakers_across_chunks(chunks, wav_path=episode_wav, mode=mode)

    assert result.report.backend == BACKEND_SPECTRAL
    assert result.report.model is None
    assert [w["code"] for w in result.report.warnings] == warning_codes
    assert _labels_by_voice(result.chunk_results) == {"alice": {"S01"}, "bob": {"S02"}, "carol": {"S03"}}
    rows = {(row["chunkIndex"], row["localLabel"]): row for row in result.report.mapping}
    assert rows[(1, "S01")]["globalLabel"] == "S02"
    assert rows[(1, "S01")]["similarity"] >= 0.80  # spectral threshold


def test_from_pretrained_never_downloads_while_hf_hub_offline() -> None:
    calls: list[dict[str, Any]] = []

    class _UncachedLoader:
        @staticmethod
        def from_pretrained(repo: str, **kwargs: Any) -> Any:
            calls.append({"repo": repo, **kwargs})
            raise OSError("not in the local Hugging Face cache")

    with pytest.raises(OSError):
        _from_pretrained(_UncachedLoader, allow_download=True)
    assert calls == [{"repo": WAVLM_SV_REPO, "local_files_only": True}]


def test_crashing_embedder_downgrades_to_spectral_without_raising(episode_wav: Path) -> None:
    class _Broken(_PitchEmbedder):
        def embed(self, clip: np.ndarray) -> np.ndarray:
            raise RuntimeError("MPS kernel failed")

    chunks = _two_chunks(
        episode_wav, {"alice": "S01", "bob": "S02"}, {"bob": "S01", "alice": "S02", "carol": "S03"}
    )
    result = stitch_speakers_across_chunks(chunks, wav_path=episode_wav, embedder_factory=_Broken)

    assert result.report.backend == BACKEND_SPECTRAL
    assert [w["code"] for w in result.report.warnings] == ["speaker_stitch_wavlm_unavailable"]
    assert "RuntimeError" in result.report.warnings[0]["message"]
    assert _labels_by_voice(result.chunk_results) == {"alice": {"S01"}, "bob": {"S02"}, "carol": {"S03"}}


def _overlap_window_chunks() -> Chunks:
    # Mirrors the S-038 fixture: chunk 1's local S01 re-transcribes chunk 0's S02 inside the 5 s overlap.
    chunk0 = AudioChunkSpec(0, 0, 120_000, "/nonexistent/c0.wav")
    chunk1 = AudioChunkSpec(1, 115_000, 235_000, "/nonexistent/c1.wav")
    return [
        (chunk0, [
            {"id": "a1", "startMs": 10_000, "endMs": 13_000, "text": "開始する。", "speakerLabel": "S01"},
            {"id": "a2", "startMs": 116_000, "endMs": 119_000, "text": "了解した！", "speakerLabel": "S02"},
        ]),
        (chunk1, [
            {"id": "b1", "startMs": 116_100, "endMs": 119_100, "text": "了解した！", "speakerLabel": "S01"},
            {"id": "b2", "startMs": 122_000, "endMs": 125_000, "text": "援護を頼む。", "speakerLabel": "S01"},
            {"id": "b3", "startMs": 126_000, "endMs": 129_000, "text": "任せておけ！", "speakerLabel": "S02"},
        ]),
    ]


def test_overlap_fallback_without_audio_uses_overlap_window_stitching() -> None:
    result = stitch_speakers_across_chunks(_overlap_window_chunks(), wav_path=None)

    assert result.report.backend == BACKEND_OVERLAP
    assert [w["code"] for w in result.report.warnings] == ["speaker_stitch_no_audio"]
    assert _snapshot(result.chunk_results) == [
        [("a1", "S01"), ("a2", "S02")],
        [("b1", "S02"), ("b2", "S02"), ("b3", "S03")],
    ]
    assert {row["method"] for row in result.report.mapping} == {"overlap"}
    assert result.report.global_speaker_count == 3


def test_passthrough_keeps_chunk_labels_when_no_voice_match_is_possible(tmp_path: Path) -> None:
    chunks = _overlap_window_chunks()
    chunks[1] = (AudioChunkSpec(1, 120_000, 240_000, "/nonexistent/c1.wav"), chunks[1][1])  # no overlap window
    before = _snapshot(chunks)

    result = stitch_speakers_across_chunks(chunks, wav_path=tmp_path / "missing.wav")

    assert result.report.backend == BACKEND_PASSTHROUGH
    assert [w["code"] for w in result.report.warnings] == ["speaker_stitch_no_audio", "speaker_stitch_passthrough"]
    assert _snapshot(result.chunk_results) == before
    assert {row["method"] for row in result.report.mapping} == {"passthrough"}


def test_unexpected_internal_error_never_raises_and_passes_labels_through(
    episode_wav: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    def explode(*_args: Any, **_kwargs: Any) -> Any:
        raise RuntimeError("unexpected relabel failure")

    monkeypatch.setattr(speaker_stitcher, "_canonical_labels", explode)
    chunks = _two_chunks(
        episode_wav, {"alice": "S01", "bob": "S02"}, {"bob": "S01", "alice": "S02", "carol": "S03"}
    )
    before = _snapshot(chunks)

    result = stitch_speakers_across_chunks(chunks, wav_path=episode_wav, embedder_factory=_PitchEmbedder)

    assert result.report.backend == BACKEND_PASSTHROUGH
    assert [w["code"] for w in result.report.warnings] == ["speaker_stitch_failed"]
    assert "RuntimeError" in result.report.warnings[0]["message"]
    assert _snapshot(result.chunk_results) == before
    assert result.report.global_speaker_count == 3  # distinct local labels: S01, S02, S03


# MARK: - No-op parity


def test_single_chunk_off_mode_and_unlabeled_input_are_no_op() -> None:
    single = _overlap_window_chunks()[:1]
    result = stitch_speakers_across_chunks(single, wav_path=None)
    assert result.report.backend == BACKEND_NONE
    assert result.chunk_results == single
    assert result.report.warnings == []
    assert [(r["localLabel"], r["globalLabel"], r["method"]) for r in result.report.mapping] == [
        ("S01", "S01", "unchanged"), ("S02", "S02", "unchanged"),
    ]

    chunks = _overlap_window_chunks()
    off = stitch_speakers_across_chunks(chunks, wav_path=None, mode="off")
    assert off.report.backend == BACKEND_NONE
    assert off.chunk_results == chunks

    unlabeled = [(spec, [{**seg, "speakerLabel": ""} for seg in segs]) for spec, segs in _overlap_window_chunks()]
    empty = stitch_speakers_across_chunks(unlabeled, wav_path=None)
    assert empty.report.backend == BACKEND_NONE
    assert empty.report.local_speaker_count == 0
    assert empty.chunk_results == unlabeled


# MARK: - Milestone 12-14b: Speaker centroids & representative clips


def test_wavlm_stitch_emits_l2_normalized_centroids_and_representative_clips(episode_wav: Path) -> None:
    chunks = _two_chunks(
        episode_wav,
        {"alice": "S01", "bob": "S02"},
        {"bob": "S01", "alice": "S02", "carol": "S03"},
    )
    result = stitch_speakers_across_chunks(chunks, wav_path=episode_wav, embedder_factory=_PitchEmbedder)
    payload = result.report.to_payload()

    centroids = payload["speaker_centroids"]
    assert [entry["speaker_id"] for entry in centroids] == ["S01", "S02", "S03"]

    by_id = {entry["speaker_id"]: entry for entry in centroids}
    assert by_id["S01"]["segment_count"] == 4
    assert by_id["S01"]["total_duration_ms"] == 10_000
    assert by_id["S02"]["segment_count"] == 4
    assert by_id["S03"]["segment_count"] == 2

    for spk in ("S01", "S02", "S03"):
        entry = by_id[spk]
        vec = np.asarray(entry["embedding"], dtype=np.float64)
        assert vec.ndim == 1 and vec.size == 4
        assert float(np.linalg.norm(vec)) == pytest.approx(1.0, abs=1e-5)
        clip = entry["representative_clip"]
        span = clip["end_ms"] - clip["start_ms"]
        assert 1_500 <= span <= 5_000

    # Alice (S01) and Bob (S02) have distinct orthogonal one-hot pitch centroids.
    cos_ab = float(np.dot(by_id["S01"]["embedding"], by_id["S02"]["embedding"]))
    assert cos_ab < 0.05


def test_spectral_and_overlap_fallbacks_omit_embedding_without_breakage(
    episode_wav: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setitem(sys.modules, "torch", None)
    chunks = _two_chunks(
        episode_wav,
        {"alice": "S01", "bob": "S02"},
        {"bob": "S01", "alice": "S02", "carol": "S03"},
    )
    spectral = stitch_speakers_across_chunks(chunks, wav_path=episode_wav, mode="spectral")
    assert spectral.report.backend == BACKEND_SPECTRAL
    spectral_centroids = spectral.report.to_payload()["speaker_centroids"]
    assert [entry["speaker_id"] for entry in spectral_centroids] == ["S01", "S02", "S03"]
    for entry in spectral_centroids:
        assert "embedding" not in entry
        assert entry["segment_count"] >= 2
        assert "representative_clip" in entry

    overlap = stitch_speakers_across_chunks(_overlap_window_chunks(), wav_path=None)
    assert overlap.report.backend == BACKEND_OVERLAP
    overlap_centroids = overlap.report.to_payload()["speaker_centroids"]
    assert [entry["speaker_id"] for entry in overlap_centroids] == ["S01", "S02", "S03"]
    for entry in overlap_centroids:
        assert "embedding" not in entry
        assert "representative_clip" in entry


def test_extract_speaker_centroids_single_chunk_with_and_without_embeddings(
    episode_wav: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    segs = _segments(CHUNK_0_TURNS, {"alice": "S01", "bob": "S02"}, "single")

    with_embedder = extract_speaker_centroids(segs, wav_path=episode_wav, embedder_factory=_PitchEmbedder)
    assert [entry["speaker_id"] for entry in with_embedder] == ["S01", "S02"]
    for entry in with_embedder:
        vec = np.asarray(entry["embedding"], dtype=np.float64)
        assert float(np.linalg.norm(vec)) == pytest.approx(1.0, abs=1e-5)
        assert entry["segment_count"] == 2
        assert entry["total_duration_ms"] == 5_000
        assert entry["representative_clip"]["end_ms"] - entry["representative_clip"]["start_ms"] == 2_500

    # When audio is absent or torch is unavailable, metadata & clips still emit cleanly with no embedding key.
    without_audio = extract_speaker_centroids(segs, wav_path=None)
    assert [entry["speaker_id"] for entry in without_audio] == ["S01", "S02"]
    assert all("embedding" not in entry and "representative_clip" in entry for entry in without_audio)

    monkeypatch.setitem(sys.modules, "torch", None)
    without_torch = extract_speaker_centroids(segs, wav_path=episode_wav, mode="auto")
    assert [entry["speaker_id"] for entry in without_torch] == ["S01", "S02"]
    assert all("embedding" not in entry and "representative_clip" in entry for entry in without_torch)


def test_select_representative_clip_prefers_clean_mid_length_single_speaker_span() -> None:
    # S01 has:
    # - 0..600 ms: too short (< 1.5 s)
    # - 1000..4000 ms: overlaps with S02 (crosstalk!)
    # - 5000..8200 ms: clean 3.2 s solo clip -> MUST be chosen
    # - 10000..22000 ms: 12 s overlong solo clip
    s01_segments = [
        {"startMs": 0, "endMs": 600, "speakerLabel": "S01"},
        {"startMs": 1_000, "endMs": 4_000, "speakerLabel": "S01"},
        {"startMs": 5_000, "endMs": 8_200, "speakerLabel": "S01"},
        {"startMs": 10_000, "endMs": 22_000, "speakerLabel": "S01"},
    ]
    s02_segments = [
        {"startMs": 1_200, "endMs": 3_800, "speakerLabel": "S02"},
    ]
    clip = select_representative_clip(s01_segments, s02_segments, wav_reader=None)
    assert clip == {"start_ms": 5_000, "end_ms": 8_200}

    # When only an overlong (> 5 s) clean segment exists, clamp to a 4 s window inside it.
    long_only = [{"startMs": 10_000, "endMs": 22_000, "speakerLabel": "S01"}]
    clamped = select_representative_clip(long_only, [], wav_reader=None)
    assert clamped == {"start_ms": 10_000, "end_ms": 14_000}

    # build_speaker_centroids ignores non-finite or zero-norm vectors safely.
    built = build_speaker_centroids(
        long_only,
        embeddings_by_speaker={"S01": np.zeros(4, dtype=np.float64)},
        wav_path=None,
    )
    assert len(built) == 1
    assert "embedding" not in built[0]
    assert built[0]["representative_clip"] == {"start_ms": 10_000, "end_ms": 14_000}

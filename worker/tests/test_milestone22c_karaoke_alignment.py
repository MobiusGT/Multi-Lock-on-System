"""Model-free checks for the MMS frame grid and acoustic bounds."""

import numpy as np
import pytest

from multi_lock_on_system_worker import karaoke


def _frame_logits(batch):
    # Encode each frame's absolute identity in the signs of its first 16 samples.
    # Signs survive independent normalization, unlike amplitude.
    samples = np.asarray(batch)[0]
    count = karaoke.feat_extract_output_length(len(samples))
    frames = samples[: count * 320].reshape(count, 320)
    return (frames[:, :16] > 0).astype(np.float32)[None, :, :]


@pytest.mark.parametrize("samples", [90 * 16000 + 1, 120 * 16000 + 79, 150 * 16000, 210 * 16000 + 173])
def test_long_song_frame_grid(samples):
    frames = np.arange((samples + 319) // 320)
    audio = np.ones((len(frames), 320), dtype=np.float32)
    audio[:, :16] = np.where(frames[:, None] & (1 << np.arange(16)), 1, -1)
    audio[:, 16:] = np.tile([1, -1], 152)
    audio = audio.ravel()[:samples]
    calls = []

    def encoder(batch):
        calls.append(batch.shape[1])
        assert np.isfinite(np.asarray(batch)).all()
        return _frame_logits(batch)

    actual = karaoke._run_mms_encoder_log_probs(encoder, audio, reclaim_fn=lambda: calls.append("reclaim"))
    expected = karaoke._log_softmax_np(_frame_logits(audio[None, :])[0].astype(np.float64))
    assert actual.shape == (karaoke.feat_extract_output_length(samples), 16)
    assert actual.dtype == np.float64
    np.testing.assert_array_equal(actual, expected)
    lengths = [
        min(samples, start + 70 * 16000) - max(0, start - 10 * 16000)
        for start in range(0, samples - 399, 60 * 16000)
    ]
    assert calls == [event for length in lengths for event in (length, "reclaim")]


@pytest.mark.parametrize("samples", [16001, 90 * 16000])
def test_single_pass_parity(samples):
    audio = np.random.default_rng(22).standard_normal(samples, dtype=np.float32)
    baseline = (audio - float(np.mean(audio))) / (float(np.std(audio)) + 1e-7)
    calls = []

    def encoder(batch):
        calls.append("forward")
        assert np.asarray(batch).tobytes() == baseline.tobytes()
        return _frame_logits(batch)

    actual = karaoke._run_mms_encoder_log_probs(encoder, audio, reclaim_fn=lambda: calls.append("reclaim"))
    expected = karaoke._log_softmax_np(_frame_logits(baseline[None, :])[0].astype(np.float64))
    assert actual.tobytes() == expected.tobytes()
    assert calls == ["forward", "reclaim"]


def test_padded_frames_report_only_real_collapses():
    logits = np.full((50, 32), -20.0)
    logits[:, karaoke.MMS_BLANK_TOKEN_ID] = 0
    for frame, token in [(2, 1), (20, 2), (46, 3)]:
        logits[frame, token] = 20
    spans, _ = karaoke.ctc_forced_align_syllables(
        karaoke._log_softmax_np(logits), ["a", "3", "i", "u"], [[1], [], [2], [3]],
        slice_start_seconds=1, line_start_seconds=1.2, line_end_seconds=1.8,
    )
    assert [(s["startSeconds"], s["endSeconds"]) for s in spans] == [
        (1.2, 1.2), (1.2, 1.2), (1.4, 1.42), (1.8, 1.8)
    ]
    assert [(s["boundaryClamped"], s["rawStartSeconds"], s["rawEndSeconds"])
            for s in spans if "boundaryClamped" in s] == [
        ("beforeStart", 1.04, 1.06), ("afterEnd", 1.92, 1.94)
    ]
    for s in spans[1:3]:
        assert not {"boundaryClamped", "rawStartSeconds", "rawEndSeconds"}.intersection(s)

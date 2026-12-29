"""22i–22j / S-201–202. Small synthetic packed ensembles, fake MMS and local PCM only."""

import hashlib
import io
import json
from types import SimpleNamespace
import wave

import mlx.core as mx
from mlx.utils import tree_flatten
import numpy as np
import pytest
from safetensors.numpy import save_file

from multi_lock_on_system_worker import karaoke as ka, kugiri_refiner as kg, model_download
from multi_lock_on_system_worker.protocol import ProtocolError, parse_request_line

CFG = dict(n_tok=144, n_mel=256, n_em=32, n_ssl=512, d=8, heads=2, layers=1,
           kernel=5, drop=0.1, stem_dil=[1, 2, 4])


def pca():
    data = {}
    for layer in kg.SSL_LAYERS:
        data[f"mean_{layer}"] = np.zeros(1, np.float32)
        data[f"proj_{layer}"] = np.ones((1, 128), np.float32)
    return data


def checkpoint(path, members=1, fault=None):
    info = dict(kind="joint", cfg=CFG, infer={"doubt_power": 1.2}, note="synthetic")
    weights = {"pca/" + k: v.astype(np.float16) for k, v in pca().items()}
    for i in range(members):
        for name, tensor in tree_flatten(kg.JointModel(**CFG).parameters()):
            name = name.replace("_ff_0.", "_ff.0.").replace("_ff_3.", "_ff.3.")
            name = name.replace("scal_0.", "scal.0.").replace("scal_2.", "scal.2.")
            key = f"{i}/{name}"
            value = np.zeros(tensor.shape, np.float16)
            if value.ndim == 3:
                value = value.swapaxes(1, 2)
            if name == "mel.weight":
                weights[key + "|q8"] = np.arange(value.size).astype(np.int8).reshape(value.shape)
                weights[key + "|s"] = np.full((8, 2), 0.25, np.float16)
            elif name == "tok.weight":
                weights[key + "|q4"] = np.full((144, 4), 0xF1, np.uint8)
                weights[key + "|s"] = np.tile(np.array([[1, 2]], np.float16), (144, 1))
            else:
                weights[key] = value.astype(np.float32) if name == "scale" else value
    if fault == "missing":
        del weights["0/trust.bias"]
    if fault == "unexpected":
        weights["0/other"] = np.ones(1, np.float16)
    path.parent.mkdir(parents=True, exist_ok=True)
    save_file(weights, path, metadata={"kugiri": "kugiri-packed-1", "info": json.dumps(info)})
    return path


@pytest.mark.parametrize("members", [1, 2])
def test_load_and_forward(tmp_path, members):
    models, projection, infer = kg.load_kugiri_checkpoint(checkpoint(tmp_path / "tiny.safetensors", members))
    assert len(models) == members and infer == {"doubt_power": 1.2}
    assert projection["proj_24"].dtype == np.float32
    model = models[-1]
    assert np.array_equal(np.asarray(model.tok.weight[1]), [-7, 7, -7, 7, -14, 14, -14, 14])
    assert not np.asarray(model.tok.weight[0]).any()
    assert model.mel.weight.shape == (8, 5, 256)
    assert float(model.mel.weight[0, 3, 1]) == 2.0
    assert model.blocks[0].conv.dw.weight.shape == (8, 5, 1)
    song = tiny_song()
    batch = kg.collate(song, [(0, np.array([0, 1]), [0]), (0, np.array([0]), [0])], kg.CHUNK)
    batch["alen"] = mx.array([40, 30])
    logits = model(batch)
    mx.eval(logits)
    assert logits.shape == (2, 2, 2, 40) and logits.dtype == mx.float32
    probs = np.exp(np.array(logits))
    np.testing.assert_allclose(probs.sum(axis=-1), 1, atol=1e-5)
    assert not probs[1, :, :, 30:].any()
    assert probs[0, 0, 0].argmax() == 5 and probs[0, 1, 1].argmax() == 35
    # With zero trust and logits the prior alone determines the probabilities.
    prior = 0.25 * np.exp(-abs(np.arange(40) - 5)) + 0.5 / 40
    np.testing.assert_allclose(probs[0, 0, 0], prior / prior.sum(), atol=1e-6)
    # The left edge truncates this median window, so the median is one frame past the mode.
    assert np.searchsorted(np.cumsum(prior[:36]), prior[:36].sum() / 2) == 6
    starts, ends, bad = kg.predict_as_set(models, song, infer, lambda: None)
    # Two passes with the fractional first-pass medians fed back into the prior.
    np.testing.assert_allclose(starts, [62.64102, 246.20331], atol=1e-3)
    assert ends[-1] >= starts[-1] and (bad >= 0).all()


@pytest.mark.parametrize("fault", ["missing", "unexpected"])
def test_strict_loading(tmp_path, fault):
    with pytest.raises(ValueError):
        kg.load_kugiri_checkpoint(checkpoint(tmp_path / "tiny.safetensors", fault=fault))


def test_confinement_revision_and_digest(tmp_path, monkeypatch):
    root = tmp_path / "models"
    monkeypatch.setenv("MLS_TRUSTED_ROOTS", json.dumps([str(root)]))
    monkeypatch.setenv("HF_HOME", str(root))
    for key in ("HF_HUB_CACHE", "MLOS_MODELS_DIR"):
        monkeypatch.delenv(key, raising=False)
    pin = kg.DEFAULT_PIN
    path = checkpoint(root / "hub/models--boonyakorn-tan--kugiri/snapshots" / pin["revision"] / pin["filename"])
    with pytest.raises(ValueError, match="SHA-256"):
        kg.resolve_local_kugiri_checkpoint(kg.REPO)
    assert kg.resolve_local_kugiri_checkpoint(kg.REPO, dict(pin, sha256=hashlib.sha256(path.read_bytes()).hexdigest())) == path
    outside = tmp_path / "outside"
    path.rename(outside)
    path.symlink_to(outside)
    with pytest.raises(ValueError, match="Untrusted"):
        kg.resolve_local_kugiri_checkpoint(kg.REPO)


def test_log_mel_and_packing():
    wav = np.sin(2 * np.pi * 440 * np.arange(24000) / 24000)
    f = kg.compute_log_mel_24k(wav)
    assert f.shape == (201, 128) and f.dtype == np.float32 and f.min() >= -2
    assert np.percentile(f, 99.5) == pytest.approx(1, abs=1e-5)
    assert f[100, :64].argmax() in (9, 10) and f[100, 64:].argmax() in (9, 10)
    packed = kg.pack_mel(f)
    assert packed.shape == (100, 256) and packed.dtype == np.uint8
    np.testing.assert_array_equal(packed[0], np.clip(np.rint((f[:2].flatten() + 2) * 64), 0, 255))
    np.testing.assert_array_equal(kg.pack_em(np.array([0, -1, -20])), [0, 20, 255])
    assert np.allclose(kg.compute_log_mel_24k(np.zeros(12)), 1)


def test_masked_text_cannot_change_the_real_units():
    model = kg.JointModel(**CFG)
    model.eval()
    song = tiny_song()
    batch = kg.collate(song, [(0, np.array([0, 1]), [0]), (0, np.array([0]), [0])], kg.CHUNK)
    baseline = np.array(model(batch))
    batch["tok"][1, 1] = 12
    batch["scal"][1, 1] = -500
    np.testing.assert_allclose(np.array(model(batch))[1, 0], baseline[1, 0], atol=1e-5)


def test_vocabulary_and_scalars():
    t = kg.token_table()
    assert len(t) == 144 and len(kg.MORA_VOCAB) == 115
    assert [t[k] for k in ("a", "N", "Q", "_a", "_'")] == [2, 115, 116, 117, 143]
    for text, tokens in [
        ("シンガー", "shi N ga a"), ("がっきゅう", "ga Q kyu u"), ("ファティ", "fa ti"),
        ("matcha", "ma Q cha"), ("shyō", "sho o"), ("sen'ai", "se N a i"),
        ("konnichi", "ko N ni chi"), ("sampō", "sa N po o"), ("sitihudzi", "shi chi fu ji"),
        ("can't", "_c _a _n _' _t"), ("strength", "_s _t _r _g _t _h"), ("aiueokaku", "a i u o ka ku"),
        ("tameni.", "ta me ni"), ("cho-dai", "cho da i"), ("suki,", "su ki"), ("su-!", "su u"),
        ("♪su\u200b ki\u0301。", "su ki"), ("NO!", "_n _o"), ("BE", "_b _e"),
        ("MY", "_m _y"), ("GOD!!", "_g _o _d"), ("AH", "a"), ("OH", "o"), ("AAH", "a a"),
    ]:
        ids = [t[m] for m in tokens.split()]
        assert kg.syllable_tokens(text) == ids + [0] * (6 - len(ids)), text
    assert kg.syllable_tokens("sea", english=True) == [t["_s"], t["_e"], t["_a"], 0, 0, 0]
    assert kg.syllable_tokens("ー", previous="ko")[0] == t["o"]
    assert kg.syllable_tokens("♪") == [1, 0, 0, 0, 0, 0]
    scalars = kg.compute_scalars(*map(np.array, ([0, 3000, 3300], [4000, 3100, 3600], [1, .7, .5], [0, 1, 0], [0, 0, 1])))
    np.testing.assert_allclose(scalars, [[3, 0, 2, 1, 0, 1, 0, 1], [.1, 2, .3, .7, 1, 0, 1, 1],
                                        [.3, .3, 0, .5, 0, 1, 1, 1]])
    assert scalars.dtype == np.float32


def tiny_song():
    spans = [dict(startSeconds=s, endSeconds=e, confidence=.8, text="ka") for s, e in ((.05, .15), (.25, .35))]
    return kg.make_song(np.zeros(9600), np.zeros((19, 32)), np.zeros((19, 512), np.uint8), [dict(syllables=spans)], 0)


def test_dual_window_and_offsets(monkeypatch):
    song = tiny_song()
    assert np.all(song["em"][-1] == 255) and np.all(song["ssl"][-1] == 128)
    calls = []

    def mock(model, current, chunk, reclaim):
        calls.append((model, chunk, current["hyp_s"][0]))
        probs = np.full((2, 80), 1e-20)
        probs[:, [8, 66]] = [.8, .2]
        return [(0, np.log(probs)), (0, np.log(probs[:, ::-1]))]

    monkeypatch.setattr(kg, "predict_song", mock)
    _, _, bad = kg.predict_as_set(["a", "b"], song, {"doubt_power": 1.2})
    assert calls == [("a", 2560, 50), ("a", 2560, 80), ("b", 5120, 50), ("b", 5120, 80)]
    np.testing.assert_allclose(bad, .2 ** 1.2)
    calls.clear()
    kg.predict_as_set(["a"], song, {"passes": 3})
    assert len(calls) == 3
    lp = np.log([[.1, .2, .7], [.1, .2, .7]])
    merged = kg.mean_prob([[(1, lp)], [(0, lp)]])
    np.testing.assert_allclose(np.exp(merged[0][1][0]), np.array([.3, .9, .7]) / 1.9)


def test_chunk_ownership_and_batch_limits():
    song = tiny_song()
    song.update(mel=np.zeros((23040, 256), np.uint8), em=np.zeros((11520, 32), np.uint8),
                ssl=np.zeros((11520, 512), np.uint8))
    n = 480
    for k in ("tok", "conf", "flag"):
        song[k] = np.repeat(song[k][:1], n, axis=0)
    song.update(hyp_s=np.arange(n) * 475, hyp_e=np.arange(n) * 475 + 300, line=np.arange(n) // 2)
    for chunk, limit in [(2560, 4), (5120, 2)]:
        items = list(kg.infer_items(song, chunk))
        assert all(f0 % 2 == 0 and len(ids) <= 224 * chunk // 2560 for f0, ids, _ in items)
        assert sorted(i for _, _, targets in items for i in targets) == list(range(n))
        calls = []
        def mock(batch):
            b, u = batch["mask"].shape
            assert b <= limit
            return mx.zeros((b, u, 2, chunk))
        assert len(kg.predict_song(mock, song, chunk, lambda: calls.append(True))) == n
        assert len(calls) == (len(items) + limit - 1) // limit


def test_decoder():
    ls = np.full((3, 150), -100.0)
    ls[range(3), [5, 30, 90]] = 0
    le = np.roll(ls, 45, axis=1)
    le[0] = np.roll(ls[0], 27)
    np.testing.assert_array_equal(kg.order_path(ls), [5, 30, 90])
    np.testing.assert_allclose(kg.window_median(ls, [3, 28, 91]), [5, 30, 90])
    assert kg.least_error(le[-1], 90) == 135
    s, e = kg.decode_line(ls, le)
    np.testing.assert_allclose(s, [5, 30, 90])
    np.testing.assert_allclose(e, [30, 75, 135])
    scores = np.array([[0, 7, 0, 0, 8, 0, 0, 0], [0, 0, 0, 0, 9, 0, 0, 0]])
    np.testing.assert_array_equal(kg.order_path(scores), [1, 4])


def test_fractional_window_and_release():
    p = np.log(np.array([[.25, .75, 1], [1, .75, .25]], np.float32))
    # Rounding puts half the window off the grid. Outside mass must not repeat an edge.
    medians = kg.window_median(p, [.49, 1.51], half=1)
    assert medians.dtype == np.float64
    np.testing.assert_allclose(medians, [5 / 6, 7 / 6])
    ls = np.full((2, 40), -100, np.float32)
    ls[0, 4:6] = ls[1, 25:27] = np.log([.25, .75])
    starts, ends = kg.decode_line(ls, np.roll(ls, 5, axis=1), half=5)
    assert starts.dtype == ends.dtype == np.float64
    np.testing.assert_allclose(starts, [4 + 5 / 6, 25 + 5 / 6])
    np.testing.assert_allclose(ends, [9 + 5 / 6, 31])
    # A large peak before the onset must have no influence even within the cap.
    release = np.log(np.array([.98, .001, .001, .018]))
    assert kg.least_error(release, .5) == 3.
    assert kg.least_error(release, 4) == kg.least_error(release, 9) == 3.


class MMS:
    def __init__(self):
        self.forward = self.hidden = self.head = 0

    def __call__(self, batch):
        self.forward += 1
        return self.logits(batch)

    def logits(self, batch):
        n = ka.feat_extract_output_length(batch.shape[1])
        logits = np.full((1, n, 32), -30, np.float32)
        logits[:, :, 29] = 0
        for lo, hi, letter in [(20, 25, "k"), (25, 40, "a"), (85, 90, "m"), (90, 100, "i")]:
            logits[:, lo:hi, ka.MMS_VOCAB[letter]] = 30
        return logits

    def wav2vec2(self, batch, *, output_hidden_states, return_dict):
        assert output_hidden_states and return_dict
        self.hidden += 1
        logits = self.logits(batch)
        frames = np.asarray(batch)[:, :logits.shape[1] * 320:320, None]
        return SimpleNamespace(last_hidden_state=logits, hidden_states=[frames] * 25)

    def lm_head(self, logits):
        self.head += 1
        return logits


@pytest.mark.parametrize("seconds", [3, 91])
def test_one_encoder_pass_per_window(seconds):
    audio = np.tile(np.repeat(np.array([-1, 1], np.float32), 320), seconds * 25)
    model = MMS()
    releases = []
    probs, ssl = ka._run_mms_encoder_log_probs(model, audio, ssl_pca=pca(), reclaim_fn=lambda: releases.append(1))
    assert len(releases) == model.hidden == model.head == (2 if seconds > 90 else 1)
    assert not model.forward
    assert ssl.shape == (ka.feat_extract_output_length(len(audio)), 512) and ssl.dtype == np.uint8
    assert len(ssl) == len(probs)
    np.testing.assert_array_equal(ssl[:, 0], audio[::320][:len(probs)] * 25 + 128)
    np.testing.assert_array_equal(ssl[:, 0], ssl[:, -1])


@pytest.fixture
def audio(tmp_path, monkeypatch):
    monkeypatch.setenv("MLS_TRUSTED_ROOTS", json.dumps([str(tmp_path)]))
    path = tmp_path / "song.wav"
    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(16000)
        out.writeframes((np.sin(np.arange(64000) * .22) * 9000).astype("<i2").tobytes())
    return dict(audioPath=str(path), startMs=150, endMs=3000, text="ka mi", syllables=["ka", "mi"])


def run(payload, model):
    return ka.run_align_karaoke_syllables(payload, aligner_loader=lambda *_: model, reclaim_fn=lambda: None)


@pytest.mark.parametrize("batch_size", [None, 1, 2])
def test_cue_linked(tmp_path, audio, monkeypatch, batch_size):
    model = MMS()
    file = checkpoint(tmp_path / "ref.safetensors")
    events = []
    monkeypatch.setattr(ka, "release_accelerator_memory", events.append)
    monkeypatch.setattr(ka, "detect_held_note_release", lambda *_: pytest.fail("heuristic overrode Stage B"))
    def refine(models, song, *_):
        count = batch_size or 1
        assert len(song["line"]) == 2 * count
        return np.tile([-30, 800], count), np.tile([900, 4000], count), np.tile([.2, .8], count)
    monkeypatch.setattr(kg, "predict_as_set", refine)
    payload = dict(audio, kugiriRefinerModel=str(file), detectHeldNotes=True)
    if batch_size:
        payload["lines"] = [dict(audio, id=str(i)) for i in range(batch_size)]
    result = run(payload, model)
    lines = result["lines"] if batch_size else [result]
    assert model.hidden == model.head == 1 and model.forward == (2 if batch_size == 2 else 0)
    assert events.count("karaoke_kugiri_refiner") == 1
    for line in lines:
        assert (line["startMs"], line["endMs"]) == (150, 3000) and line["refinedByKugiri"]
        a, b = line["syllables"]
        assert (a["startSeconds"], a["endSeconds"], b["startSeconds"], b["endSeconds"]) == (.15, .9, .9, 3)
        assert [a["confidence"], b["confidence"]] == pytest.approx([.8, .2])


def test_whole_song_lanes(tmp_path, audio, monkeypatch):
    model = MMS()
    rows = [dict(id=lane + syl, syllables=[syl], lane=lane) for syl in ("ka", "mi") for lane in ("a", "b")]
    calls = []
    def refine(models, song, infer, reclaim):
        calls.append(song["line"].tolist())
        return song["hyp_s"], song["hyp_e"] + 2000, np.array([.05, .2])
    monkeypatch.setattr(kg, "predict_as_set", refine)
    payload = dict(audio, wholeSong=True, lines=rows, kugiriRefinerModel=str(checkpoint(tmp_path / "test.safetensors")))
    results = run(payload, model)["lines"]
    assert calls == [[0, 1], [0, 1]] and model.hidden == 1 and model.forward == 4
    assert all(line["refinedByKugiri"] for line in results)
    assert [r["id"] for r in results] == [r["id"] for r in rows]
    assert results[0]["startMs"] == results[1]["startMs"]
    for a, b in zip(results[:2], results[2:]):
        assert 0 <= a["startMs"] < a["endMs"] <= b["startMs"] < b["endMs"] <= 4000


@pytest.mark.parametrize("boundary", [610, 2230])
def test_whole_song_uses_refined_neighbors(tmp_path, audio, monkeypatch, boundary):
    rows = [dict(id=syl, syllables=[syl]) for syl in ("ka", "mi")]
    def refine(models, song, *_):
        assert song["hyp_e"][0] > 610 and song["hyp_s"][1] < 2230
        return np.array([124.6, boundary + 3.]), np.array([2900., 5000.]), np.zeros(2)
    monkeypatch.setattr(kg, "predict_as_set", refine)
    payload = dict(audio, wholeSong=True, lines=rows, kugiriRefinerModel=str(checkpoint(tmp_path / "test.safetensors")))
    a, b = run(payload, MMS())["lines"]
    assert (a["startMs"], a["endMs"], b["startMs"], b["endMs"]) == (120, boundary, boundary, 4000)
    assert a["syllables"][-1]["endSeconds"] == b["syllables"][0]["startSeconds"] == boundary / 1000


@pytest.mark.parametrize("retry", [False, True])
def test_full_cut_once_per_path_after_source_selection(tmp_path, audio, monkeypatch, retry):
    model = MMS()
    file = checkpoint(tmp_path / "ref.safetensors")
    other = tmp_path / "other.wav"
    other.write_bytes((tmp_path / "song.wav").read_bytes())
    rows = [dict(id=f"{i}-{start}", audioPath=path, syllables=["ka"], startMs=start, endMs=end)
            for i, path in enumerate((audio["audioPath"], str(other)))
            for start, end in [(1900, 3400), (600, 2350)]]
    calls, sizes = [], []
    mel = kg.compute_log_mel_24k
    def full_mel(wav):
        sizes.append(len(wav))
        return mel(wav)
    def refine(models, song, *_):
        calls.append(song["line"].tolist())
        assert len(song["mel"]) == 350 and len(song["em"]) == len(song["ssl"]) == 175
        assert song["hyp_s"][0] < song["hyp_s"][1]
        # Times are relative to the shared 250 ms origin. The cues overlap.
        return np.array([0., 1700.]), np.array([2500., 4000.]), np.zeros(2)
    monkeypatch.setattr(kg, "compute_log_mel_24k", full_mel)
    monkeypatch.setattr(kg, "predict_as_set", refine)
    if retry:
        def isolate(weak, name, sounds, *_):
            assert len(weak) == 4
            for line in weak:
                line.raw["syllables"][0]["confidence"] = .1
                line.dry = sounds[line.path].raw
        monkeypatch.setattr(ka, "_is_weak", lambda result: True)
        monkeypatch.setattr(ka, "_isolate_weak_lines", isolate)
    payload = dict(lines=rows, kugiriRefinerModel=str(file), retryWeakLinesOnVocals=retry,
                   retryVocalIsolationModel="fake")
    results = run(payload, model)["lines"]
    assert model.hidden == model.head == 2 and model.forward == (8 if retry else 4)
    assert calls == [[0, 1], [0, 1]] and sizes == [84000, 84000]
    assert [line["id"] for line in results] == [row["id"] for row in rows]
    for row, line in zip(rows, results, strict=True):
        assert line["selectedSource"] == ("dry" if retry else "raw")
        assert "_kugiri" not in line and line["refinedByKugiri"]
        assert (line["startMs"], line["endMs"]) == (row["startMs"], row["endMs"])
        span, = line["syllables"]
        assert span["startSeconds"] == (.6 if row["startMs"] == 600 else 1.95)
        assert span["endSeconds"] == row["endMs"] / 1000


def test_full_cut_failure_restores_each_held_note(tmp_path, audio, monkeypatch):
    payload = dict(lines=[dict(audio, id=str(i)) for i in range(2)], detectHeldNotes=True)
    monkeypatch.setattr(ka, "detect_held_note_release", lambda *_: 2.55)
    baseline = run(payload, MMS())["lines"]
    def fail(*_):
        raise ValueError("private")
    monkeypatch.setattr(kg, "predict_as_set", fail)
    actual = run(dict(payload, kugiriRefinerModel=str(checkpoint(tmp_path / "ref.safetensors"))), MMS())["lines"]
    for row in actual:
        assert "Kugiri" in row["warnings"].pop()
        assert row["syllables"][-1]["endSeconds"] == 2.55
    assert actual == baseline


@pytest.mark.parametrize("confidence, collapsed, expected", [
    (.24, 0, .24),  # Concentrated timing cannot establish a match to unrelated words.
    (.95, 2, 0.),   # Repairing zero durations must not erase a Stage A rejection.
    (.25, 1, .90),  # Both boundaries are inclusive in KaraokeAlignmentQualityPolicy.
])
def test_refinement_preserves_mms_rejections(tmp_path, audio, monkeypatch, confidence, collapsed, expected):
    def align(*args, **kwargs):
        return [dict(index=i, text="ka", startSeconds=.2 + i / 10,
                     endSeconds=.2 + (i + int(i >= collapsed)) / 10, confidence=confidence)
                for i in range(5)], []
    def refine(models, song, *_):
        return np.arange(5) * 200 + 300, np.arange(5) * 200 + 450, np.full(5, .1)
    monkeypatch.setattr(ka, "ctc_forced_align_syllables", align)
    monkeypatch.setattr(kg, "predict_as_set", refine)
    payload = dict(audio, syllables=["ka"] * 5, kugiriRefinerModel=str(checkpoint(tmp_path / "ref.safetensors")))
    result = run(payload, MMS())
    assert result["refinedByKugiri"] and result["rawConfidence"] == confidence
    assert [s["confidence"] for s in result["syllables"]] == pytest.approx([expected] * 5)
    assert all(s["endSeconds"] > s["startSeconds"] for s in result["syllables"])
    assert result["syllables"][-1]["endSeconds"] == 1.25


def test_off_and_qwen_never_load(audio, monkeypatch):
    monkeypatch.setattr(kg, "load_kugiri_checkpoint", lambda *_: pytest.fail("unexpected Kugiri load"))
    monkeypatch.setattr(ka, "_KugiriStage", lambda *_: pytest.fail("unexpected Stage B"))
    model = MMS()
    expected = dict(model=ka.MMS_KARAOKE_JA_REPO, syllables=[
        dict(index=0, text="ka", startSeconds=.4, endSeconds=.8, confidence=1.0),
        dict(index=1, text="mi", startSeconds=1.7, endSeconds=2.0, confidence=1.0),
    ], warnings=[], selectedSource="raw", rawConfidence=1.0)
    for payload in (audio, dict(audio, kugiriRefinerModel=None)):
        assert json.dumps(run(payload, model)).encode() == json.dumps(expected).encode()
    assert model.forward == 2 and not model.hidden
    rows = [dict(audio, id=str(i)) for i in range(2)]
    batch = run(dict(lines=rows), model)
    assert json.dumps(batch["lines"]).encode() == json.dumps([dict(expected, id=r["id"]) for r in rows]).encode()
    assert model.forward == 4 and not model.hidden
    monkeypatch.setattr(ka, "align_slice_with_qwen3", lambda *a, **kw: (expected["syllables"], []))
    assert "refinedByKugiri" not in run(dict(audio, model="Qwen3", kugiriRefinerModel=kg.REPO), model)


@pytest.mark.parametrize("failure", ["missing", "digest", "corrupt", "projection", "predict"])
def test_stage_a_survives(tmp_path, audio, monkeypatch, failure):
    model = MMS()
    audio["detectHeldNotes"] = True
    expected = run(audio, model)
    releases = []
    monkeypatch.setattr(ka, "release_accelerator_memory", releases.append)
    file = tmp_path / "private.safetensors"
    if failure == "digest":
        monkeypatch.setenv("MLOS_MODELS_DIR", str(tmp_path))
        checkpoint(tmp_path / kg.REPO.replace("/", "--") / kg.DEFAULT_PIN["filename"])
        file = kg.REPO
    elif failure == "corrupt":
        file.write_bytes(b"invalid")
    elif failure in ("projection", "predict"):
        checkpoint(file)
        def fail(*args):
            raise RuntimeError("/private/model token=secret")
        monkeypatch.setattr(ka if failure == "projection" else kg,
                            "_project_ssl" if failure == "projection" else "predict_as_set", fail)
    result = run(dict(audio, kugiriRefinerModel=str(file)), model)
    assert releases.count("karaoke_kugiri_refiner") == 1
    warning = result["warnings"].pop()
    assert "Kugiri" in warning and "private" not in warning and "secret" not in warning
    assert result == expected
    assert model.forward + model.hidden == 2


@pytest.mark.parametrize("bad", ["", " ", True, 1, {}])
def test_protocol(bad):
    with pytest.raises(ProtocolError):
        parse_request_line(json.dumps(dict(protocolVersion=1, requestID="test", command="align_karaoke_syllables",
            alignKaraokeSyllables=dict(audioPath="/song", startMs=0, endMs=200, kugiriRefinerModel=bad))))


def test_download_sha_and_revision(tmp_path):
    calls = []
    file = tmp_path / "test.safetensors"
    def snapshot(**kw):
        calls.append((kw["revision"], kw["allow_patterns"]))
        if kw.get("dry_run"):
            return []
        file.write_bytes(b"test")
        return str(tmp_path)

    def download(digest):
        model_download.download_model(kg.REPO, str(tmp_path), uses_hub_cache=False, snapshot_download=snapshot,
                                      stream=io.StringIO(), revision="rev", allow_patterns=[file.name],
                                      expected_file_sha256={file.name: digest})

    download(hashlib.sha256(b"test").hexdigest())
    assert file.exists() and calls == [("rev", [file.name])] * 2
    with pytest.raises(ValueError, match="SHA-256"):
        download("0" * 64)
    assert not file.exists()


def test_catalog_end_to_end_without_a_download(audio, tmp_path, monkeypatch):
    # A replacement pin from the launch environment, independent of the standalone default.
    file = checkpoint(tmp_path / "boonyakorn-tan--kugiri/next.safetensors", members=2)
    monkeypatch.setenv("MLOS_MODELS_DIR", str(tmp_path))
    monkeypatch.setenv("KUGIRI_FILENAME", file.name)
    monkeypatch.setenv("KUGIRI_SHA256", hashlib.sha256(file.read_bytes()).hexdigest())
    model = MMS()
    output = run(dict(audio, kugiriRefinerModel=kg.REPO), model)
    assert output["refinedByKugiri"] and not output["warnings"]
    assert model.hidden == 1 and model.forward == 0
    assert all(0 <= s["confidence"] <= 1 for s in output["syllables"])


def test_cli_options(monkeypatch):
    calls = []
    monkeypatch.setattr(model_download, "download_model", lambda *args, **kw: calls.append((args, kw)))
    model_download.cli([kg.REPO, "/tmp/fake", "directory", "--revision", "r", "--allow_patterns",
                        "x.safetensors", "--expected_file_sha256", "x.safetensors", "digest"])
    assert calls == [((kg.REPO, "/tmp/fake"), dict(uses_hub_cache=False, revision="r",
                      allow_patterns=["x.safetensors"], expected_file_sha256={"x.safetensors": "digest"}))]


def test_streamed_mixed_cuts_do_not_leak_features(audio, tmp_path, monkeypatch):
    file = checkpoint(tmp_path / "model.safetensors")
    model = MMS()
    other = tmp_path / "second.wav"
    other.write_bytes((tmp_path / "song.wav").read_bytes())
    rows = [dict(audio, id="a"), dict(audio, id="b", audioPath=str(other), startMs=650, endMs=3150),
            dict(audio, id="c", model="Qwen3")]
    monkeypatch.setattr(ka, "align_slice_with_qwen3", lambda *a, **kw: (
        [dict(text="ka", index=0, startSeconds=.4, endSeconds=.9, confidence=1.)], []))
    seen = {}
    ka.run_align_karaoke_syllables(
        dict(audio, lines=rows, kugiriRefinerModel=str(file)), aligner_loader=lambda *_: model,
        on_line=lambda line, *_: seen.update({line["id"]: json.loads(json.dumps(line))}), reclaim_fn=lambda: None,
    )
    assert model.hidden == 2 and model.forward == 0
    assert seen["a"]["refinedByKugiri"] and seen["b"]["refinedByKugiri"]
    assert seen["a"]["startMs"] == 150 and seen["b"]["startMs"] == 650
    assert "refinedByKugiri" not in seen["c"] and all("_kugiri" not in row for row in seen.values())


def test_reclaim_on_inference_error():
    events = []
    def fail(batch):
        raise RuntimeError("inference")
    with pytest.raises(RuntimeError, match="inference"):
        kg.predict_song(fail, tiny_song(), reclaim_fn=lambda: events.append(True))
    assert events == [True]

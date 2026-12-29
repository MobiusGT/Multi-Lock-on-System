"""Offline Kugiri Stage B. See docs/reference/kugiri_mlx_refiner.md for the packed format."""

import hashlib
import json
import math
import re
import unicodedata

import mlx.core as mx
import mlx.nn as nn
import numpy as np
from safetensors import safe_open

from . import hepburn
from .memory import reclaim_mlx_memory

SR, HOP = 24_000, 120
VIEWS = ((512, 64), (1024, 64))
SSL_LAYERS = (6, 12, 18, 24)
MAX_TOK, N_SCAL = 6, 8
FRAME_MS, CHUNK, MAX_UNITS, LINE_MARGIN = 10.0, 2560, 224, 100

# Standalone worker clients may send just the repository ID. The app supplies its catalog pin.
REPO = "boonyakorn-tan/kugiri"
DEFAULT_PIN = {
    "revision": "4727708732f99dbd4d262c29fe2585ddbf945bba",
    "filename": "refiner-2.safetensors",
    "sha256": "da72eb3f386fc4002f457e16987a7ce4eac491d362b2bda1ed563a16a7566bb4",
}


def resolve_local_kugiri_checkpoint(spec, pin=None):
    from .karaoke import _local_refiner_paths

    pin = DEFAULT_PIN if pin is None else pin
    for path in _local_refiner_paths(spec, REPO, pin["revision"], pin["filename"]):
        if spec == REPO:
            with path.open("rb") as stream:
                if hashlib.file_digest(stream, "sha256").hexdigest() != pin["sha256"]:
                    raise ValueError("Kugiri SHA-256 mismatch.")
        return path
    raise FileNotFoundError("Kugiri is not installed.")


def _unpack(tensors, prefix):
    result = {}
    for key, t in tensors.items():
        name, sep, kind = key.partition("|")
        if kind == "s":
            if not any(name + tag in tensors for tag in ("|q4", "|q8")):
                raise ValueError("Orphan scale")
            continue
        if sep:
            if kind == "q4" and t.dtype == np.uint8:
                t = np.stack((t & 15, t >> 4), axis=-1).reshape(*t.shape[:-1], -1).astype(np.int8) - 8
            elif kind != "q8" or t.dtype != np.int8:
                raise ValueError("Unsupported quantization")
            scales = tensors[name + "|s"].astype(np.float32)
            if scales.shape[0] != t.shape[0]:
                raise ValueError("Bad row scales")
            w = (t.reshape(*scales.shape, -1).astype(np.float32) * scales[..., None]).reshape(t.shape)
        elif t.dtype in (np.float16, np.float32):
            w = t.astype(np.float32)
        else:
            raise ValueError("Unsupported tensor type")
        if not np.isfinite(w).all():
            raise ValueError("Non-finite weights")
        if prefix != "pca":
            if w.ndim == 3 and name.endswith(".weight"):
                w = w.swapaxes(1, 2)
            if name == "tok.weight":
                w[0] = 0
            for layer, last in (("a_ff", 3), ("t_ff", 3), ("scal", 2)):
                name = name.replace(f"{layer}.0.", f"{layer}_0.").replace(f"{layer}.{last}.", f"{layer}_{last}.")
            w = mx.array(w)
        if name in result:
            raise ValueError("Duplicate parameter")
        result[name] = w
    return result


def load_kugiri_checkpoint(path):
    groups = {}
    with safe_open(str(path), framework="numpy") as file:
        metadata = file.metadata() or {}
        if metadata.get("kugiri") != "kugiri-packed-1":
            raise ValueError("Unknown Kugiri format")
        info = json.loads(metadata["info"])
        if info["kind"] != "joint":
            raise ValueError("Unknown Kugiri architecture")
        for key in file.keys():
            prefix, name = key.split("/", 1)
            groups.setdefault(prefix, {})[name] = file.get_tensor(key)

    cfg = info["cfg"]
    pca = _unpack(groups.pop("pca", {}), "pca")
    if cfg["n_ssl"]:
        expected = {f"{k}_{i}" for i in SSL_LAYERS for k in ("mean", "proj")}
        if set(pca) != expected:
            raise ValueError("Incomplete PCA")
        for i in SSL_LAYERS:
            mean, proj = pca[f"mean_{i}"], pca[f"proj_{i}"]
            if mean.ndim != 1 or proj.shape != (len(mean), cfg["n_ssl"] // len(SSL_LAYERS)):
                raise ValueError("Invalid PCA dimensions")
    if not groups or set(groups) != {str(i) for i in range(len(groups))}:
        raise ValueError("Invalid ensemble indices")
    models = []
    for i in range(len(groups)):
        model = JointModel(**cfg)
        weights = _unpack(groups.pop(str(i)), str(i))
        model.load_weights(list(weights.items()), strict=True)
        model.eval()
        mx.eval(model.parameters())
        models.append(model)
    return models, pca, info["infer"]


def compute_log_mel_24k(wav24):
    """Dual resolution, periodic Hann, centered STFT with an unnormalized HTK bank."""
    wav = np.asarray(wav24, dtype=np.float32)
    if wav.ndim != 1 or not len(wav):
        raise ValueError("Expected nonempty mono audio")
    features = []
    for n, bands in VIEWS:
        pad = n // 2
        padded = np.pad(wav, pad, mode="reflect" if len(wav) > pad else "edge")
        frames = np.lib.stride_tricks.sliding_window_view(padded, n)[::HOP]
        hann = (0.5 * (1 - np.cos(2 * math.pi * np.arange(n) / n))).astype(np.float32)
        mel = 2595 * np.log10(1 + np.array([30.0, 11500.0]) / 700)
        points = 700 * (10 ** (np.linspace(*mel, bands + 2) / 2595) - 1)
        slopes = np.linspace(0, SR / 2, pad + 1)[:, None] - points
        widths = np.diff(points)
        fb = np.maximum(0, np.minimum(slopes[:, :-2] / widths[:-1], -slopes[:, 2:] / widths[1:])).astype(np.float32)
        out = np.empty((len(frames), bands), np.float32)
        for i in range(0, len(frames), 2048):
            power = np.abs(np.fft.rfft(frames[i:i + 2048] * hann)) ** 2
            out[i:i + 2048] = np.log(power @ fb + 1e-8)
        features.append(out)
    f = np.concatenate(features, axis=1)
    return np.maximum((f - float(np.percentile(f, 99.5))) / 8 + 1, -2)


def _byte(x):
    return np.clip(np.rint(x), 0, 255).astype(np.uint8)


def pack_mel(f):
    return _byte((f[:len(f) // 2 * 2] + 2) * 64).reshape(-1, 256)


def pack_em(logp):
    return _byte(-logp * 20)


def make_song(wav24, logp, ssl, lines, origin_ms):
    mel = pack_mel(compute_log_mel_24k(wav24))
    n2 = (len(mel) + 1) // 2
    if not n2:
        raise ValueError("Empty audio")

    def fit(x, length, fill):
        return np.pad(x[:length], ((0, max(length - len(x), 0)), (0, 0)), constant_values=fill)

    spans = [(i, s) for i, line in enumerate(lines) for s in line["syllables"]]
    tokens = []
    for line in lines:
        previous = ""
        for span in line["syllables"]:
            ids = syllable_tokens(span["text"], previous=previous)
            tokens.append(ids)
            last = next((i for i in reversed(ids) if i), 1)
            previous = MORA_VOCAB[last - 2] if 2 <= last < 2 + len(MORA_VOCAB) else ""
    return dict(
        mel=fit(mel, 2 * n2, 0), em=fit(pack_em(logp), n2, 255), ssl=fit(ssl, n2, 128),
        line=np.array([i for i, s in spans]),
        tok=np.array(tokens, np.int32),
        hyp_s=np.array([s["startSeconds"] * 1000 - origin_ms for i, s in spans], np.float32),
        hyp_e=np.array([s["endSeconds"] * 1000 - origin_ms for i, s in spans], np.float32),
        conf=np.array([s["confidence"] for i, s in spans], np.float32),
        flag=np.array([s["endSeconds"] <= s["startSeconds"] for i, s in spans]),
    )


MORA_VOCAB = (
    list("aiueo") + "ka ki ku ke ko ga gi gu ge go sa su se so shi sha shu she sho za zu ze zo ji ja ju je jo "
    "ta te to ti chi cha chu che cho tsu da de do di na ni nu ne no ha hi he ho fu fa fi fe fo "
    "ba bi bu be bo pa pi pu pe po ma mi mu me mo ya yu yo ye ra ri ru re ro wa wo wi we".split()
    + [p + v for p in ("ky", "gy", "ny", "hy", "by", "py", "my", "ry") for v in "aou"] + ["N", "Q"]
)


def token_table():
    return {s: i for i, s in enumerate(["<pad>", "<unk>", *MORA_VOCAB, *("_" + c for c in "abcdefghijklmnopqrstuvwxyz'")])}


_TABLE = token_table()
_ALIASES = dict(si="shi", ti="chi", tu="tsu", hu="fu", zi="ji", di="ji", dzi="ji", du="zu", dzu="zu")
for _stem, _target in (("sy", "sh"), ("shy", "sh"), ("ty", "ch"), ("cy", "ch"), ("chy", "ch"),
                       ("zy", "j"), ("jy", "j"), ("dy", "j")):
    for _vowel in "aueo":
        _ALIASES[_stem + _vowel] = _target + _vowel
_LONG = str.maketrans({c: v * 2 for c, v in zip("āīūēōâîûêô", "aiueoaiueo")})


def _morae(text, previous):
    result = []
    rest = hepburn._hira(text.translate(_LONG))
    rest = "".join(c for c in rest if c in "'-" or (
        not c.isspace() and unicodedata.category(c)[0] not in "PSMC"))
    rest = re.sub(r"(?<!n)'", "", rest)
    rest = re.sub(r"(?<=[aiueo])-$", "ー", rest).replace("-", "")
    if re.fullmatch(r"[aiueo]+h", rest):
        rest = rest[:-1]
    while rest:
        c, following = rest[0], rest[1:2]
        size = 1
        if c == "ー":
            token = previous[-1:] if previous and previous[-1] in "aiueo" else "?"
        elif c == "っ" or rest.startswith("tch"):
            token = "Q"
        elif c == "ん":
            token = "N"
        elif "ぁ" <= c <= "ゖ":
            size += int(following in hepburn._SMALL_Y or following in hepburn._SMALL_VOWEL)
            kana = rest[:size]
            token = {"を": "wo", "ゐ": "wi", "ゑ": "we"}.get(kana, hepburn._mora_romaji(kana))
        elif c == "n" and (not following or following not in "aiueoy"):
            token = "N"
            if following == "'" or (following == "n" and (len(rest) == 2 or rest[2] not in "aiueoy")):
                size = 2
        elif c == "m" and following and following in "bpm":
            token = "N"
        elif c == following and c not in "aiueo":
            token = "Q"
        else:
            for size in range(min(4, len(rest)), 0, -1):
                part = rest[:size]
                token = _ALIASES.get(part, part)
                if token in _TABLE and not token.startswith("_"):
                    break
            else:
                return []
        result.append(token)
        previous = token
        rest = rest[size:]
    return result


def syllable_tokens(text, table=None, *, english=False, previous=""):
    table = _TABLE if table is None else table
    letters = re.sub("[^a-zA-Z]", "", text)
    if letters.isupper() and not re.fullmatch(r"[AIUEO]+H?", letters):
        english = True
    text = text.strip().lower().replace("’", "'")
    morae = [] if english else _morae(text, previous)
    ids = [table.get(m, 1) for m in morae] or [table["_" + c] for c in text if "_" + c in table] or [1]
    if len(ids) > MAX_TOK:
        ids = ids[:3] + ids[-3:]
    return ids + [0] * (MAX_TOK - len(ids))


def compute_scalars(hyp_s, hyp_e, conf, flag, line):
    gap = np.clip(np.diff(hyp_s) / 1000, -2, 2)
    boundary = line[1:] != line[:-1]
    return np.column_stack((
        np.clip((hyp_e - hyp_s) / 1000, 0, 3), np.r_[0, gap], np.r_[gap, 0], conf,
        flag, np.r_[True, boundary], np.r_[boundary, True], np.ones(len(line)),
    )).astype(np.float32)


def _rope(x, pos, base):
    half = x.shape[-1] // 2
    inv = base ** (-mx.arange(half, dtype=mx.float32) / half)
    angle = pos[:, None, :, None] * inv
    c, s = mx.cos(angle), mx.sin(angle)
    a, b = mx.split(x, 2, axis=-1)
    return mx.concatenate((a * c - b * s, a * s + b * c), axis=-1)


class Attn(nn.Module):
    def __init__(self, d, heads, base=10000):
        super().__init__()
        self.heads, self.base = heads, base
        self.q = nn.Linear(d, d, bias=False)
        self.kv = nn.Linear(d, 2 * d, bias=False)
        self.o = nn.Linear(d, d, bias=False)

    def __call__(self, x, y, px, py, mask=None):
        def heads(z):
            return z.reshape(*z.shape[:2], self.heads, -1).transpose(0, 2, 1, 3)

        q = _rope(heads(self.q(x)), px, self.base)
        k, v = mx.split(self.kv(y), 2, axis=-1)
        att = mx.fast.scaled_dot_product_attention(
            q, _rope(heads(k), py, self.base), heads(v), scale=1 / math.sqrt(q.shape[-1]), mask=mask
        )
        return self.o(att.transpose(0, 2, 1, 3).reshape(x.shape))


class ConvMod(nn.Module):
    def __init__(self, d, kernel):
        super().__init__()
        self.a = nn.Linear(d, 2 * d)
        self.dw = nn.Conv1d(d, d, kernel, padding=kernel // 2, groups=d)
        self.n = nn.LayerNorm(d)
        self.b = nn.Linear(d, d)

    def __call__(self, x):
        a, b = mx.split(self.a(x), 2, axis=-1)
        return self.b(nn.gelu(self.n(self.dw(a * mx.sigmoid(b)))))


class Block(nn.Module):
    def __init__(self, d, heads, kernel):
        super().__init__()
        self.na = [nn.LayerNorm(d) for _ in range(4)]
        self.nt = [nn.LayerNorm(d) for _ in range(3)]
        self.nk = [nn.LayerNorm(d) for _ in range(2)]
        self.conv = ConvMod(d, kernel)
        self.a_self, self.a_text = Attn(d, heads), Attn(d, heads)
        self.t_self, self.t_audio = Attn(d, heads, 1000), Attn(d, heads)
        self.a_ff_0, self.a_ff_3 = nn.Linear(d, 2 * d), nn.Linear(2 * d, d)
        self.t_ff_0, self.t_ff_3 = nn.Linear(d, 2 * d), nn.Linear(2 * d, d)

    def __call__(self, a, t, pa, pt, pi, tm):
        a = a + self.conv(self.na[0](a))
        n = self.na[1](a)
        a = a + self.a_self(n, n, pa, pa)
        a = a + self.a_text(self.na[2](a), self.nk[0](t), pa, pt, tm)
        a = a + self.a_ff_3(nn.gelu(self.a_ff_0(self.na[3](a))))
        n = self.nt[0](t)
        t = t + self.t_self(n, n, pi, pi, tm)
        t = t + self.t_audio(self.nt[1](t), self.nk[1](a), pt, pa)
        return a, t + self.t_ff_3(nn.gelu(self.t_ff_0(self.nt[2](t))))


class JointModel(nn.Module):
    """Inference only. Dropout and the training-only sequential slots have no parameters."""

    def __init__(self, n_tok=144, n_mel=256, n_em=32, n_ssl=512, d=256, heads=4, layers=4,
                 kernel=31, drop=0.1, stem_dil=(1, 2, 4)):
        super().__init__()
        self.mel = nn.Conv1d(n_mel, d, 5, padding=2)
        self.em = nn.Linear(n_em, 2 * d)
        self.ssl = nn.Linear(n_ssl, 2 * d) if n_ssl else None
        self.stem_n = [nn.LayerNorm(d) for _ in stem_dil]
        self.stem = [nn.Conv1d(d, d, 5, dilation=i, padding=2 * i) for i in stem_dil]
        self.tok = nn.Embedding(n_tok, d)
        self.slot = mx.zeros((MAX_TOK, d))
        self.scal_0, self.scal_2 = nn.Linear(N_SCAL, d), nn.Linear(d, d)
        self.tconv = nn.Conv1d(d, d, 3, padding=1)
        self.blocks = [Block(d, heads, kernel) for _ in range(layers)]
        self.out_a, self.out_t = nn.LayerNorm(d), nn.LayerNorm(d)
        self.key, self.query = nn.Linear(d, 2 * d), nn.Linear(d, 2 * d)
        self.trust = nn.Linear(d, 4)
        self.scale = mx.array(1.0)

    def __call__(self, b):
        x = self.mel(b["mel"].astype(mx.float32) / 64 - 2)
        B, T, d = x.shape
        x = x + self.em(mx.exp(-b["em"].astype(mx.float32) / 20)).reshape(B, T, d)
        if self.ssl is not None:
            x = x + self.ssl((b["ssl"].astype(mx.float32) - 128) / 25).reshape(B, T, d)
        for n, c in zip(self.stem_n, self.stem):
            x = x + nn.gelu(c(n(x)))

        tok, mask, pos = b["tok"], b["mask"], b["pos"]
        U = tok.shape[1]
        t = ((self.tok(tok) + self.slot) * (tok > 0)[..., None]).sum(axis=2)
        t = (t + self.scal_2(nn.gelu(self.scal_0(b["scal"])))) * mask[..., None]
        t = t + self.tconv(t)
        pa, pt, pi = mx.arange(T)[None], pos[..., 0], mx.arange(U)[None]
        tm = mx.where(mask[:, None, None, :], 0.0, -1e9)
        for block in self.blocks:
            x, t = block(x, t, pa, pt, pi, tm)
        x, t = self.out_a(x), self.out_t(t)
        k = self.key(x).reshape(B, T, 2, d).transpose(0, 2, 3, 1)
        q = self.query(t).reshape(B, U, 2, d).transpose(0, 2, 1, 3)
        score = (q @ k) * self.scale / math.sqrt(d)
        tr = self.trust(t).reshape(B, U, 2, 2).transpose(0, 2, 1, 3)
        w = mx.clip(tr[..., :1], -1, 6)
        dt = mx.abs(pa[:, None, None, :] - pos.transpose(0, 2, 1)[..., None])
        peak = -nn.softplus(-tr[..., 1:]) - dt * mx.exp(-w) - w - math.log(2)
        flat = -nn.softplus(tr[..., 1:]) - math.log(T)
        score = score + mx.logaddexp(peak, flat)
        pad = pa[:, None, None, :] >= b["alen"][:, None, None, None]
        score = mx.where(pad, -1e4, score)
        return (score - mx.logsumexp(score, axis=-1, keepdims=True)).transpose(0, 2, 1, 3)


def _lines(line):
    return np.split(np.arange(len(line)), np.flatnonzero(np.diff(line)) + 1)


def infer_items(song, chunk=CHUNK):
    """Each item owns a subset of the syllables, with neighboring units as context."""
    length = len(song["mel"])
    last = max(0, length - chunk)
    offsets = np.unique(np.r_[np.arange(0, last, chunk // 2), last] // 2 * 2)
    centers = offsets + min(length, chunk) / 2
    starts, ends = song["hyp_s"] / FRAME_MS, song["hyp_e"] / FRAME_MS
    mid = (starts + ends) / 2
    owner = np.empty(len(mid), np.int32)
    for ids in _lines(song["line"]):
        a, b = starts[ids].min(), ends[ids].max()
        valid = ((offsets == 0) | (a >= offsets + LINE_MARGIN)) & (
            (offsets == last) | (b <= offsets + chunk - LINE_MARGIN))
        if valid.any():
            owner[ids] = np.argmin(np.where(valid, abs(centers - (a + b) / 2), np.inf))
        else:
            owner[ids] = np.argmin(abs(mid[ids, None] - centers), axis=1)

    most = MAX_UNITS * chunk // CHUNK
    for i, f0 in enumerate(offsets):
        owned = np.flatnonzero(owner == i)
        nearby = np.flatnonzero((ends >= f0) & (starts < f0 + chunk))
        for j in range(0, len(owned), most):
            targets = owned[j:j + most]
            others = np.setdiff1d(nearby, targets)
            order = np.argsort(abs(mid[others] - mid[targets].mean()), kind="stable")
            context = np.sort(np.r_[targets, others[order[:most - len(targets)]]])
            yield int(f0), context, targets


def collate(song, items, chunk, scalars=None):
    if scalars is None:
        scalars = compute_scalars(*(song[k] for k in ("hyp_s", "hyp_e", "conf", "flag", "line")))
    B, T = len(items), min(chunk, len(song["mel"]))
    U = max(len(ids) for _, ids, _ in items)
    batch = dict(tok=np.zeros((B, U, MAX_TOK), np.int32), scal=np.zeros((B, U, N_SCAL), np.float32),
                 pos=np.zeros((B, U, 2), np.float32), mask=np.zeros((B, U), bool), alen=np.zeros(B, np.int32))
    for name, step, fill in (("mel", 1, 0), ("em", 2, 255), ("ssl", 2, 128)):
        batch[name] = np.full((B, T // step, song[name].shape[1]), fill, np.uint8)
        for j, (f0, _, _) in enumerate(items):
            cut = song[name][f0 // step:(f0 + T) // step]
            batch[name][j, :len(cut)] = cut
    for j, (f0, ids, _) in enumerate(items):
        n = len(ids)
        batch["tok"][j, :n] = song["tok"][ids]
        batch["scal"][j, :n] = scalars[ids]
        batch["mask"][j, :n] = True
        batch["alen"][j] = min(T, len(song["mel"]) - f0)
        batch["pos"][j, :n] = np.stack((song["hyp_s"][ids], song["hyp_e"][ids]), axis=1) / FRAME_MS - f0
    return {k: mx.array(v) for k, v in batch.items()}


def predict_song(model, song, chunk=CHUNK, reclaim_fn=reclaim_mlx_memory):
    items = list(infer_items(song, chunk))
    scalars = compute_scalars(*(song[k] for k in ("hyp_s", "hyp_e", "conf", "flag", "line")))
    results = [None] * len(scalars)
    size = 4 if chunk <= CHUNK else 2
    for i in range(0, len(items), size):
        group = items[i:i + size]
        batch = output = None
        try:
            batch = collate(song, group, chunk, scalars)
            output = model(batch)
            mx.eval(output)
            values = np.array(output, dtype=np.float32)
            if not np.isfinite(values).all():
                raise ValueError("Invalid Kugiri predictions")
            for j, (f0, ids, targets) in enumerate(group):
                for unit, index in zip(targets, np.searchsorted(ids, targets)):
                    results[unit] = (f0, values[j, index].copy())
        finally:
            del batch, output
            reclaim_fn()
    return results


def mean_prob(runs):
    """Average probability, aligning each unit to the first pass by absolute frame number."""
    merged = []
    for unit_runs in zip(*runs, strict=True):
        f0, base = unit_runs[0]
        p = np.zeros_like(base)
        for offset, logp in unit_runs:
            a, b = max(f0, offset), min(f0 + base.shape[-1], offset + logp.shape[-1])
            if b > a:
                p[:, a - f0:b - f0] += np.exp(logp[:, a - offset:b - offset])
        p /= p.sum(axis=-1, keepdims=True)
        merged.append((f0, np.log(np.maximum(p, 1e-30))))
    return merged


def smooth(logp, k=2):
    sums = np.pad(np.exp(logp), ((0, 0), (k, k)))
    mass = np.lib.stride_tricks.sliding_window_view(sums, 2 * k + 1, axis=-1).sum(axis=-1)
    return np.log(np.maximum(mass, 1e-12))


def order_path(scores, min_gap=3):
    """Max-sum Viterbi with a running prefix maximum, linear in units times frames."""
    units, frames = scores.shape
    if (units - 1) * min_gap >= frames:
        raise ValueError("Too few frames for a monotonic path")
    back = np.zeros((units, frames), dtype=np.int32)
    best = scores[0].copy()
    indices = np.arange(frames)
    for i in range(1, units):
        prefix = np.maximum.accumulate(best)
        choices = np.maximum.accumulate(np.where(best == prefix, indices, 0))
        back[i, min_gap:] = choices[:frames - min_gap]
        best = np.full(frames, -np.inf)
        best[min_gap:] = prefix[:frames - min_gap] + scores[i, min_gap:]
    path = np.empty(units, np.int32)
    path[-1] = np.argmax(best)
    for i in range(units - 1, 0, -1):
        path[i - 1] = back[i, path[i]]
    return path


def window_median(logp, centers, half=30):
    rows = np.arange(len(logp))
    frames = np.rint(centers).astype(np.int64)[:, None] + np.arange(-half, half + 1)
    width = logp.shape[1]
    p = np.exp(logp[rows[:, None], frames.clip(0, width - 1)].astype(np.float64))
    p[(frames < 0) | (frames >= width)] = 0.0
    p += 1e-12
    p /= p.sum(axis=1, keepdims=True)
    c = p.cumsum(axis=1)
    j = (c < 0.5).sum(axis=1)
    prev = np.where(j > 0, c[rows, j - 1], 0.0)
    return frames[rows, j] - 0.5 + np.clip((0.5 - prev) / p[rows, j], 0, 1)


def least_error(logp, first, cap=50):
    if first >= len(logp):
        return float(len(logp) - 1)
    p = np.exp(logp.astype(np.float64))
    before = np.arange(len(p)) < first
    p[before] = 0.0
    kernel = cap - np.abs(np.arange(-cap, cap + 1))
    near = np.convolve(p, kernel)[cap:-cap]
    near[before] = -1.0
    return float(np.argmax(near))


def decode_line(ls, le, half=30):
    path = order_path(smooth(ls), min_gap=3)
    starts = np.maximum.accumulate(window_median(ls, path, half))
    ends = np.empty_like(starts)
    ends[-1] = max(least_error(le[-1], starts[-1]), starts[-1])
    scores = smooth(le)
    for i in range(len(starts) - 1):
        lo, hi = starts[i], starts[i + 1]
        first = min(scores.shape[1] - 1, max(0, math.ceil(lo)))
        peak = first + np.argmax(scores[i, first:math.ceil(hi) + 1])
        ends[i] = np.clip(window_median(le[i:i + 1], [peak], half)[0], lo, hi)
    return starts, ends


def to_ms(f, f0):
    return (f + f0) * FRAME_MS


def decode_song(song, predictions):
    starts, ends = (np.empty(len(predictions), np.float32) for _ in range(2))
    for ids in _lines(song["line"]):
        f0 = min(predictions[i][0] for i in ids)
        stop = max(predictions[i][0] + predictions[i][1].shape[-1] for i in ids)
        grid = np.full((len(ids), 2, stop - f0), -1e4, np.float32)
        for j, i in enumerate(ids):
            offset, logp = predictions[i]
            grid[j, :, offset - f0:offset - f0 + logp.shape[-1]] = logp
        s, e = decode_line(grid[:, 0], grid[:, 1])
        starts[ids], ends[ids] = to_ms(s, f0), to_ms(e, f0)
    return starts, ends


def p_off(predictions, starts, within_ms=200.0):
    """Posterior mass outside the tolerance around each decoded onset."""
    bad = []
    for (f0, logp), start in zip(predictions, starts, strict=True):
        inside = abs(to_ms(np.arange(logp.shape[-1]), f0) - start) <= within_ms
        bad.append(1 - np.exp(logp[0, inside]).sum())
    return np.clip(bad, 0, 1)


def _passes(model, song, chunk, passes, reclaim_fn):
    current = song
    for i in range(passes):
        predictions = predict_song(model, current, chunk, reclaim_fn)
        yield predictions
        if i + 1 < passes:
            starts, ends = decode_song(song, predictions)
            current = dict(song, hyp_s=starts, hyp_e=ends)


def _finish(song, runs):
    merged = mean_prob(runs)
    starts, ends = decode_song(song, merged)
    return starts, ends, p_off(merged, starts)


def predict_mean(models, song, reclaim_fn=reclaim_mlx_memory):
    runs = []
    for model, chunk in ((models[0], CHUNK), (models[-1], 2 * CHUNK)):
        runs.extend(_passes(model, song, chunk, 2, reclaim_fn))
    return _finish(song, runs)


def predict(model, song, passes, reclaim_fn=reclaim_mlx_memory):
    return _finish(song, list(_passes(model, song, CHUNK, passes, reclaim_fn)))


def predict_as_set(models, song, infer, reclaim_fn=reclaim_mlx_memory):
    if "passes" in infer:
        result = predict(models[0], song, int(infer["passes"]), reclaim_fn)
    else:
        result = predict_mean(models, song, reclaim_fn)
    starts, ends, bad = result
    return starts, ends, bad ** float(infer.get("doubt_power", 1.0))

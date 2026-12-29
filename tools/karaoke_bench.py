"""Offline, resumable karaoke benchmark. See docs/karaoke-bench.md."""
import argparse
from concurrent.futures import ProcessPoolExecutor
import fcntl
import hashlib
import inspect
import json
import os
from pathlib import Path
import re
import resource
import subprocess
from time import perf_counter

import numpy as np

ROOT = Path.home() / "Library/Developer/MultiLockOnSystem/karaoke-bench"
MODELS = Path.home() / "Library/Application Support/Multi Lock-on System/models"
MODEL = {
    "wet": "mobiusNT--bs-roformer-viperx-ep317-mlx-fp32",
    "dry": "mobiusNT--dereverb-bs-roformer-mlx",
    "mms": "mobiusNT--mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32",
    "qwen": "mlx-community--Qwen3-ForcedAligner-0.6B-bf16",
}
STEMS = ("wet16", "wet44", "dry16", "dry44")
SONGS = range(1, 11)


def read(path):
    return json.loads(path.read_text())


def save(path, data):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1, allow_nan=False, default=int))
    tmp.replace(path)


def key(*items):
    return hashlib.sha256(json.dumps([
        inspect.getsource(x) if callable(x) else x for x in items
    ], sort_keys=True).encode()).hexdigest()


def folder(n):
    return ROOT / str(n)


def cached(n, name, signature, run, files=()):
    path = folder(n) / (name + ".json")
    if path.exists() and all((folder(n) / f).is_file() for f in files):
        old = read(path)
        if old["key"] == signature:
            return old
    print(f"Song {n} {name}", flush=True)
    path.unlink(missing_ok=True)
    start = perf_counter()
    value = run()
    record = dict(key=signature, seconds=round(perf_counter() - start, 4), data=value)
    save(path, record)
    print(f"  {record['seconds']} s", flush=True)
    return record


def ms(t):
    h, m, s = t.split(":")
    return int(h) * 3600000 + int(m) * 60000 + round(float(s) * 1000)


def parse_k(text, start):
    """Consume override blocks in order. Keep intervening spaces across timed pauses."""
    units = []
    clock = start
    duration = None
    buf = ""
    space = True
    for token in re.split(r"(\{[^}]*\})", text) + [r"{\k0}"]:
        if not token.startswith("{"):
            buf += re.sub(r"\\[Nnh]", " ", token)
            continue
        for digits in re.findall(r"\\(?:kf|ko|k|K)\s*(\d+)", token):
            if duration is not None:
                clean = buf.strip()
                if clean:
                    units.append(dict(text=clean, start=clock, end=clock + duration,
                                      first=space or buf[0].isspace()))
                    space = buf[-1].isspace()
                elif buf:
                    space = True
                clock += duration
            buf = ""
            duration = int(digits) * 10
    return units


def reference(ass, spec):
    lines, seen = [], set()
    for row in ass.splitlines():
        kind, _, body = row.partition(":")
        if kind not in ("Dialogue", "Comment"):
            continue
        _, a, b, style, actor, _, _, _, effect, text = body.lstrip().split(",", 9)
        effect = effect.strip().lower()
        if style not in spec["styles"] or re.match(r"^(template|code|fx)\b", effect):
            continue
        if spec.get("comments") and (kind != "Comment" or effect != "karaoke"):
            continue
        start, end = ms(a), ms(b)
        units = parse_k(text, start)
        singer = (style, actor.strip())
        identity = (start, end, singer, re.sub(r"\{[^}]*\}", "", text).strip())
        if units and identity not in seen:
            seen.add(identity)
            lines.append(dict(start=start, end=end, singer=list(singer), units=units))
    return sorted(lines, key=lambda x: x["start"])


def words(line):
    groups = []
    for u in line["units"]:
        if u["first"]:
            groups.append([])
        groups[-1].append(u)
    return groups


def extract(n, spec):
    dest = folder(n)
    video = Path(spec["video"])
    source = video.with_name(spec["ass"]) if "ass" in spec else video
    settings = {k: v for k, v in spec.items() if k not in ("english", "kana")}
    sig = key(settings, [p.stat().st_mtime_ns for p in (video, source)],
              extract, reference, ms, parse_k)
    ff = ["ffmpeg", "-nostdin", "-loglevel", "error", "-y"]
    sub = dest / "source.ass"

    def run():
        if source != video:
            ass = source
        else:
            subprocess.run(ff + ["-i", video, "-map", f"0:s:{spec.get('track', 0)}",
                                 "-c:s", "copy", sub], check=True)
            ass = sub
        lines = reference(ass.read_text(encoding="utf-8-sig"), spec)
        if not lines:
            raise ValueError(f"Song {n} has no matching timed lines")
        origin = max(0, lines[0]["start"] - 8000)
        stop = max(x["end"] for x in lines) + 8000
        for line in lines:
            for item in [line, *line["units"]]:
                item["start"] -= origin
                item["end"] -= origin
        cmd = ff + ["-ss", str(origin / 1000), "-i", video]
        for name, channels, rate in [("raw", 1, 16000), ("stereo", 2, 44100)]:
            cmd += ["-t", str((stop - origin) / 1000), "-map", "0:a:0", "-ac", str(channels),
                    "-ar", str(rate), "-c:a", "pcm_s16le", dest / (name + ".wav")]
        subprocess.run(cmd, check=True)
        return dict(lines=lines, origin=origin)

    return cached(n, "extract", sig, run, ["raw.wav", "stereo.wav"] + (["source.ass"] if source == video else []))


def model_key(kind):
    path = MODELS / MODEL[kind]
    return key(MODEL[kind], sorted((p.name, p.stat().st_mtime_ns) for p in path.iterdir()
                                   if p.suffix in (".safetensors", ".yaml", ".json", ".txt")))


def load(kind, stage):
    from multi_lock_on_system_worker import karaoke as k, vocal_isolation as v
    import mlx.core as mx

    path = MODELS / MODEL[kind]
    start = perf_counter()
    if kind == "qwen":
        model = k.load_qwen3_aligner_model(str(path))
    elif kind == "mms":
        model = k.load_mms_aligner_model(str(path))
    else:
        model = v.load_bs_roformer(path, strict=True)
    mx.eval((model[0] if kind == "mms" else model).parameters())
    seconds = round(perf_counter() - start, 4)
    print(f"Loaded {kind} in {seconds}s", flush=True)
    with (ROOT / "loads.jsonl").open("a") as log:
        print(json.dumps(dict(stage=stage, model=kind, seconds=seconds)), file=log)
    return model


def worker_key(*modules):
    import multi_lock_on_system_worker as worker

    return key(*[(Path(worker.__file__).parent / (module + ".py")).read_text()
                 for module in (*modules, "memory")], Path("worker/uv.lock").read_text())


def separate(model, n, stem, source):
    from multi_lock_on_system_worker import vocal_isolation as v

    stereo, _ = v.read_wav_stereo_f32(folder(n) / (source + ".wav"), allowed_roots=[ROOT])
    kind = stem[:-2]
    signal, _ = v.separate_audio_with_mlx_model(
        stereo, str(MODELS / MODEL[kind]), model_loader=lambda *_: model)
    v.write_wav_stereo_pcm16(folder(n) / (stem + ".wav"), signal, sample_rate=44100)
    return dict(samples=signal.shape[1])


def stem_key(n, stem):
    source = ("raw" if stem.endswith("16") else "stereo") if stem.startswith("wet") else "wet" + stem[-2:]
    parent = "extract" if source in ("raw", "stereo") else source
    return source, key(stem, source, read(folder(n) / (parent + ".json"))["key"],
                       model_key(stem[:-2]), load, separate, worker_key("vocal_isolation", "bs_roformer"))


def separate_all(numbers):
    from multi_lock_on_system_worker.memory import release_accelerator_memory

    for kind in ("wet", "dry"):
        model = None
        for n in numbers:
            for stem in STEMS:
                if not stem.startswith(kind):
                    continue
                source, sig = stem_key(n, stem)
                path = folder(n) / (stem + ".json")
                if path.exists() and read(path)["key"] == sig and path.with_suffix(".wav").exists():
                    continue
                if model is None:
                    model = load(kind, "separate")
                cached(n, stem, sig, lambda: separate(model, n, stem, source))
        del model
        release_accelerator_memory("benchmark")


def dispatch(stage, numbers, specs):
    if stage == "separate":
        separate_all(numbers)
    else:
        evaluate(stage, numbers, specs)


def audio(n, name):
    from multi_lock_on_system_worker import vocal_isolation as v

    stereo, _ = v.read_wav_stereo_f32(folder(n) / (name + ".wav"), target_sample_rate=16000,
                                      allowed_roots=[ROOT])
    return stereo.mean(axis=0)


def onset_strength(samples):
    # Positive changes in compressed vocal spectra, centered every 10 ms.
    frames = np.lib.stride_tricks.sliding_window_view(np.pad(samples, 256), 512)[::160]
    spectrum = np.abs(np.fft.rfft(frames * np.hanning(512), axis=1))[:, 3:200]
    flux = np.maximum(0, np.diff(np.log1p(spectrum * 5), axis=0)).mean(axis=1)
    return np.convolve(np.minimum(flux, np.quantile(flux, .99)), [1, 2, 3, 2, 1], "same") / 9


def sync(lines, vocals):
    strength = onset_strength(vocals)
    offsets = np.arange(-50, 51)
    curves = []
    for line in lines:
        frames = np.array([u["start"] // 10 for u in line["units"]])
        indices = frames[:, None] + offsets
        curve = np.where((indices >= 0) & (indices < len(strength)),
                         strength[indices.clip(0, len(strength) - 1)], 0).mean(axis=0)
        curves.append((curve - curve.mean()) / max(curve.std(), 1e-8))
    curves = np.array(curves)
    consensus = curves.mean(axis=0)
    best = int(consensus.argmax())
    # Resample whole lines. Diffuse peaks alone aren't evidence of conflicting clocks.
    draws = np.random.default_rng(0).integers(len(lines), size=(1000, len(lines)))
    modes = offsets[curves[draws].mean(axis=1).argmax(axis=1)]
    support = float(np.mean(abs(modes - offsets[best]) <= 5))
    details = [dict(line=i, peak=int(offsets[c.argmax()] * 10), atOffset=round(float(c[best]), 3),
                    z=round(float(c.max()), 3)) for i, c in enumerate(curves)]
    status = "clear" if support >= .8 and abs(offsets[best]) < 50 else "unclear"
    # Exclude only two distinct, independently well-supported clock regimes.
    for cut in range(4, len(lines) - 3):
        peaks = []
        for block in (curves[:cut], curves[cut:]):
            b = block.mean(axis=0)
            peaks.append(int(b.argmax()) if b.max() >= 1.5 and
                         np.mean(block[:, b.argmax()] > .7) >= .8 else None)
        if None not in peaks and abs(peaks[0] - peaks[1]) >= 20:
            status = "inconsistent"
            break
    return dict(offset=int(offsets[best] * 10), support=support, status=status, lines=details)


def clean(text):
    return re.sub("[^a-zāēīōū']", "", text.lower().replace("’", "'")).strip("'")


def prepare(n, spec):
    from multi_lock_on_system_worker.karaoke import romaji_syllable_to_hiragana as convert

    lines = read(folder(n) / "extract.json")["data"]["lines"]
    english = set()
    for i, line in enumerate(lines):
        for j, group in enumerate(words(line)):
            word = clean("".join(u["text"] for u in group))
            en = word in spec.get("english", []) or [i, j] in spec.get("english_at", [])
            if en:
                english.add(word)
            for unit in group:
                text = clean(unit["text"])
                kana = spec.get("kana", {}).get(text, convert(text))
                if not en and text in {"c", "d", "k", "s", "t"}:
                    kana = "っ"
                if not text or (not en and not re.fullmatch("[ぁ-ゖ]+", kana)):
                    raise ValueError(f"Song {n} line {i}, word {j} needs a language or kana entry")
                unit.update(en=en, target=text if en else kana)
            native = convert(word)
            group[0]["word"] = word if en else (
                native if re.fullmatch("[ぁ-ゖ]+", native) else "".join(u["target"] for u in group))
    return lines, sorted(english)


def passes(lines):
    lanes = []
    for i, line in enumerate(lines):
        for lane in lanes:
            last = lines[lane[-1]]
            if last["singer"] == line["singer"] and last["end"] <= line["start"]:
                lane.append(i)
                break
        else:
            lanes.append([i])
    return lanes


def sync_key(n, lines):
    return key(sync, onset_strength, audio, lines, read(folder(n) / "wet44.json")["key"])


def evaluate(stage, numbers, specs):
    if stage == "sync":
        for n in numbers:
            lines, english = prepare(n, specs[n])
            sig = sync_key(n, lines)
            result = cached(n, "sync", sig, lambda: dict(sync(lines, audio(n, "wet44")), english=english))
            data = result["data"]
            print(n, data["status"], data["offset"], data["support"])
        if len(numbers) == 1:
            return
    for n in SONGS:
        if (folder(n) / "sync.json").exists():
            if read(folder(n) / "sync.json")["key"] != sync_key(n, prepare(n, specs[n])[0]):
                raise SystemExit(f"Stale sync for Song {n}. Run --stage sync")
    usable = [n for n in SONGS if (folder(n) / "sync.json").exists() and
              read(folder(n) / "sync.json")["data"]["status"] != "inconsistent"]
    if len(usable) < 5:
        raise SystemExit(f"Only {len(usable)} usable songs. Stop before scoring.")
    if stage == "sync":
        return
    numbers = [n for n in numbers if n in usable]
    if not numbers:
        raise SystemExit("No usable songs in selection")
    if stage == "score":
        score(numbers, usable, specs)
    elif stage == "kugiri":
        kugiri_benchmark(numbers, usable, specs)
    else:
        align_all(stage, numbers, usable, specs)


class TraceQwen:
    """Observe the installed processor's repair without modifying the model or worker."""
    def __init__(self, model):
        self.model = model
        self.aligner_processor = self
        self.trace = []

    def __getattr__(self, name):
        return getattr(self.model, name)

    def __call__(self, *args, **kwargs):
        return self.model(*args, **kwargs)

    def fix_timestamp(self, values):
        from multi_lock_on_system_worker import karaoke as k

        processor = getattr(self.model, "aligner_processor", None)
        raw = values.astype(int).tolist()
        fixed = getattr(processor, "fix_timestamp", k._fix_monotonic_timestamps)(values)
        for i in range(0, len(raw), 2):
            copies = sum(raw[j] != fixed[j] and fixed[j] in
                         (fixed[max(j - 1, 0):j] + fixed[j + 1:j + 2]) for j in (i, i + 1))
            self.trace.append(dict(raw=raw[i:i + 2], fixed=fixed[i:i + 2], copies=copies))
        return fixed


def constrained_mms(model, signal, origin, lines):
    """One encoder and one worker CTC path per lane, line-specific emission columns."""
    import mlx.core as mx
    from multi_lock_on_system_worker import karaoke as k

    encoder, vocab, blank = model
    x = (signal - signal.mean()) / (signal.std() + 1e-7)
    logits = k.mlx_to_numpy_float32(encoder(mx.array(x[None, :])))
    lp = k._log_softmax_np(logits.reshape(-1, logits.shape[-1]).astype(float))
    k.reclaim_mlx_memory()
    times = origin * 1000 + np.arange(len(lp)) * k.MMS_FRAME_DURATION_SECONDS * 1000
    columns = [lp[:, blank]]
    labels, tokens = [], []
    for line in lines:
        margin = k.ALIGN_SLICE_PAD_MS
        allowed = (times >= line["start"] - margin) & (times + 20 <= line["end"] + margin)
        ids = {}
        for unit in line["units"]:
            labels.append(unit["text"])
            token = []
            for t in k.syllable_to_mms_tokens(unit["text"], vocab):
                if t not in ids:
                    ids[t] = len(columns)
                    columns.append(np.where(allowed, lp[:, t], -np.inf))
                token.append(ids[t])
            tokens.append(token)
    spans, _ = k.ctc_forced_align_syllables(
        np.column_stack(columns), labels, tokens, blank_id=0, slice_start_seconds=origin,
        line_start_seconds=origin, line_end_seconds=origin + len(signal) / 16000)
    return spans


def align_pass(model, wav, setup, lines):
    from multi_lock_on_system_worker import karaoke as k

    start, end = lines[0]["start"], lines[-1]["end"]
    groups = [words(line) if setup in "CE" else [[u] for u in line["units"]] for line in lines]
    targets = [g[0][{"B": "target", "C": "word", "E": "word"}.get(setup, "text")]
               for row in groups for g in row]
    trace = []
    failure = None
    try:
        if end <= start:
            raise k.KaraokeError("Empty word interval")
        signal, origin = k._read_audio_16k_mono_slice(
            wav, start_ms=start, end_ms=end, allowed_roots=[ROOT])
        times = dict(slice_start_seconds=origin, line_start_seconds=start / 1000,
                     line_end_seconds=end / 1000)
        if setup == "D":
            spans = constrained_mms(model, signal, origin, lines)
        elif setup in "AF":
            encoder, vocab, blank = model
            spans, _ = k.align_slice_with_mms(encoder, signal, targets, vocab=vocab,
                                               blank_id=blank, split_morae=True, **times)
        else:
            proxy = TraceQwen(model)
            trace = proxy.trace
            try:
                spans, _ = k.align_slice_with_qwen3(proxy, signal, targets, **times)
            finally:
                proxy.aligner_processor = None
    except k.KaraokeError as exc:
        if not any(t in str(exc) for t in ("Empty word", "too short", "could not locate", "no alignable")):
            raise
        failure = str(exc)
        spans = [dict(startSeconds=start / 1000, endSeconds=start / 1000, confidence=0)] * len(targets)
    if len(spans) != len(targets):
        raise ValueError("Lost alignment targets")
    result = []
    for i, span in enumerate(spans):
        unit = dict(start=round(1000 * span["startSeconds"]), end=round(1000 * span["endSeconds"]),
                    confidence=span["confidence"])
        if failure:
            unit["failure"] = failure
        if trace:
            unit.update(trace[i], origin=round(1000 * origin))
        result.append(unit)
    boundaries = np.cumsum([0] + list(map(len, groups)))
    return [result[a:b] for a, b in zip(boundaries, boundaries[1:])]


def predict(model, wav, setup, lines, parent):
    if setup == "F":
        result = []
        for line, anchors in zip(lines, parent["data"], strict=True):
            row = []
            for group, anchor in zip(words(line), anchors, strict=True):
                word = dict(anchor, units=group)
                row.extend(align_pass(model, wav, "F", [word])[0])
            result.append(row)
        return result
    result = [None] * len(lines)
    for lane in passes(lines) if setup in "DE" else [[i] for i in range(len(lines))]:
        rows = align_pass(model, wav, setup, [lines[i] for i in lane])
        for index, row in zip(lane, rows, strict=True):
            result[index] = row
    return result


def instrumental(n, lines):
    """One three-second gap with audible backing and little vocal energy."""
    mix, voice = audio(n, "raw"), audio(n, "wet44")
    stop = min(len(mix), len(voice)) // 16
    candidates = []
    for start in range(0, stop - 2999, 100):
        if any(start < l["end"] + 200 and start + 3200 > l["start"] for l in lines):
            continue
        window = slice(start * 16, (start + 3000) * 16)
        backing = np.mean(mix[window].reshape(6, -1) ** 2, axis=1)
        vocals = np.mean(voice[window].reshape(6, -1) ** 2, axis=1)
        if backing.min() > 1e-5:
            candidates.append((float(np.max(vocals / backing)), start))
    if not candidates:
        return None
    ratio, start = min(candidates)
    return dict(start=start, end=start + 3000, ratio=ratio) if ratio < .05 else None


def challenge(n, case, lines, refs, pairs):
    if case == "wrong":
        donor = refs[pairs[n]]
        return [dict(line, units=donor[i % len(donor)]["units"]) for i, line in enumerate(lines)]
    if case == "instrumental":
        gap = instrumental(n, lines)
        if not gap:
            return []
        line = min(lines, key=lambda x: abs(x["end"] - x["start"] - 3000))
        return [dict(line, **gap)]
    if case in ("plus", "minus"):
        shift = 300 if case == "plus" else -300
        return [dict(l, start=l["start"] + shift, end=l["end"] + shift) for l in lines]
    return lines


def pairs_for(refs):
    def rate(n):
        lines = refs[n]
        return sum(len(l["units"]) for l in lines) / (max(l["end"] for l in lines) - lines[0]["start"])

    ordered = sorted(refs, key=rate)
    return {n: ordered[i ^ 1] if (i ^ 1) < len(ordered) else ordered[i - 1]
            for i, n in enumerate(ordered)}


def experiments(stage, winners):
    if stage == "raw":
        return {"raw": "ABCDEF"}
    if stage == "vocals":
        return {stem: winners["syllable"] + winners["word"] for stem in STEMS}
    # Include D even if A wins, for a controlled context comparison under cue shifts.
    shifted = "".join(sorted(set("AD" + winners["syllable"])))
    false = "".join(sorted(set("A" + winners["qwen"] + winners["syllable"])))
    return dict(plus=shifted, minus=shifted, wrong=false, instrumental=false)


def plan(stage, numbers, refs, winners):
    common = key(load, TraceQwen, align_pass, constrained_mms, predict, passes, words, prepare,
                 clean, worker_key("karaoke", "vocal_isolation"))
    pairs = pairs_for(refs)
    for n in numbers:
        for case, setups in experiments(stage, winners).items():
            lines = challenge(n, case, refs[n], refs, pairs)
            source = case if case in STEMS else "raw"
            audio_key = read(folder(n) / (case + ".json" if case in STEMS else "extract.json"))["key"]
            for setup in sorted(set(setups + ("E" if "F" in setups else ""))):
                kind = "qwen" if setup in "BCE" else "mms"
                sig = key(common, model_key(kind), case, setup, audio_key, lines,
                          model_key("qwen") if setup == "F" else None)
                yield n, case, setup, kind, sig, lines, folder(n) / (source + ".wav")


def align_all(stage, numbers, usable, specs):
    from multi_lock_on_system_worker.memory import release_accelerator_memory

    refs = {n: prepare(n, specs[n])[0] for n in usable}
    winners = {} if stage == "raw" else read(ROOT / "winners.json")
    jobs = list(plan(stage, numbers, refs, winners))
    for kind in ("qwen", "mms"):
        model = None
        for n, case, setup, family, sig, lines, wav in jobs:
            if family != kind:
                continue
            name = case + setup
            path = folder(n) / (name + ".json")
            if path.exists() and read(path)["key"] == sig:
                continue
            if model is None and lines:
                model = load(kind, stage)
            parent = read(folder(n) / (case + "E.json")) if setup == "F" else None
            cached(n, name, sig, lambda: predict(model, wav, setup, lines, parent))
        del model
        release_accelerator_memory("benchmark")


def distribution(errors):
    if not errors:
        return None
    absolute = np.abs(errors)
    return dict(n=len(errors), median=float(np.median(absolute)), p90=float(np.percentile(absolute, 90)),
                within50=float(np.mean(absolute <= 50)), within100=float(np.mean(absolute <= 100)),
                signed=float(np.median(errors)))


def judge(row, errors):
    conf = float(np.mean([s["confidence"] for s in row]))
    zero = sum(s["end"] <= s["start"] for s in row) / len(row)
    good = bool(np.median(np.abs(errors)) <= 100) if errors else False
    reject = conf < .25 or zero > .2
    return dict(conf=conf, zero=zero, good=good, reject=reject,
                right=int(reject and not good), wrong=int(reject and good), bad=int(not reject and not good),
                lowOnly=int(conf < .25 and zero <= .2), zeroOnly=int(conf >= .25 and zero > .2),
                both=int(conf < .25 and zero > .2))


def summarize(lines, predictions, setup, offset):
    bins = {k: [] for k in ("signedRaw", "wordRaw", "word", "ja", "en", "last", "held", "lastHeld",
                             "syllable", "lt100", "100to200", "200to400", "gt400", "lt80", "ge80",
                             "beforeRepair", "afterRepair")}
    verdicts = []
    stats = dict(units=0, short=0, zeros=0, shortZeros=0, copied=0, rawZero=0, repairZero=0,
                 newZero=0, copyZero=0, clipZero=0, failedUnits=0, noShort=0, noShortRejected=0)
    word_only = setup in "CE"
    for line, row in zip(lines, predictions, strict=True):
        groups = words(line) if word_only else [[u] for u in line["units"]]
        errors = []
        has_short = False
        for i, (g, p) in enumerate(zip(groups, row, strict=True)):
            ref = g[0]
            signed = p["start"] - ref["start"]
            error = signed - offset
            errors.append(error)
            bins["signedRaw"].append(signed)
            if ref["first"]:
                bins["wordRaw"].append(signed)
                bins["word"].append(error)
                bins["en" if ref["en"] else "ja"].append(error)
            zero = p["end"] <= p["start"]
            stats["units"] += 1
            stats["zeros"] += int(zero)
            stats["failedUnits"] += int("failure" in p)
            if "raw" in p:
                raw, fixed = p["raw"], p["fixed"]
                bins["beforeRepair"].append(p["origin"] + raw[0] - ref["start"] - offset)
                bins["afterRepair"].append(p["origin"] + fixed[0] - ref["start"] - offset)
                stats["copied"] += p["copies"]
                stats["rawZero"] += int(raw[0] == raw[1])
                stats["repairZero"] += int(fixed[0] == fixed[1])
                new = raw[0] != raw[1] and fixed[0] == fixed[1]
                stats["newZero"] += int(new)
                stats["copyZero"] += int(new and p["copies"] > 0)
                stats["clipZero"] += int(zero and fixed[0] != fixed[1])
            if word_only:
                continue
            duration = ref["end"] - ref["start"]
            if duration < 80:
                has_short = True
                stats["short"] += 1
                stats["shortZeros"] += int(zero)
            bins["syllable"].append(error)
            bins["lt80" if duration < 80 else "ge80"].append(error)
            bucket = "lt100" if duration < 100 else "100to200" if duration < 200 else (
                "200to400" if duration <= 400 else "gt400")
            bins[bucket].append(error)
            end = p["end"] - ref["end"] - offset
            if i == len(row) - 1:
                bins["last"].append(end)
                if duration >= 600:
                    bins["lastHeld"].append(end)
            if duration >= 600:
                bins["held"].append(end)
        verdict = judge(row, errors)
        verdicts.append(verdict)
        if not word_only and not has_short:
            stats["noShort"] += 1
            stats["noShortRejected"] += int(verdict["reject"])
    return dict(scores={k: distribution(v) for k, v in bins.items()}, stats=stats,
                lines=verdicts, counts={k: sum(int(l[k]) for l in verdicts)
                                       for k in ("good", "reject", "right", "wrong", "bad",
                                                 "lowOnly", "zeroOnly", "both")})


def aggregate(rows):
    def combine(items):
        return {k: sum(d[k] for d in items) if k == "n" else float(np.mean([d[k] for d in items]))
                for k in items[0]} if items else None

    scores = {k: combine([r["scores"][k] for r in rows if r["scores"][k]])
              for k in rows[0]["scores"]}
    counts = {k: sum(r["counts"][k] for r in rows) for k in rows[0]["counts"]}
    stats = {k: sum(r["stats"][k] for r in rows) for k in rows[0]["stats"]}
    return dict(scores=scores, counts=counts, stats=stats,
                seconds=float(np.mean([r["seconds"] for r in rows])),
                rates=combine([{k: v / len(r["lines"]) for k, v in r["counts"].items()} for r in rows]))


def select(overall):
    def best(setups, metric):
        return min(setups, key=lambda s: tuple(overall["raw" + s]["scores"][metric][k]
                                               for k in ("median", "p90")))

    return dict(syllable=best("ABDF", "syllable"), word=best("CE", "word"), qwen=best("BCE", "word"))


def threshold(by_song, name):
    # Balance sensitivity and specificity. Each song carries equal mass in the confusion matrix.
    def performance(parity, limit, veto=False):
        confusion = np.zeros((2, 2))
        per_song = {}
        for n, results in by_song.items():
            if n % 2 != parity:
                continue
            rows = results[name]["lines"]
            counts = np.zeros((2, 2), dtype=int)
            for row in rows:
                accept = row["conf"] >= limit and (not veto or row["zero"] <= .2)
                counts[int(row["good"]), int(accept)] += 1
            confusion += counts / len(rows)
            per_song[n] = counts.tolist()
        totals = confusion.sum(axis=1)
        recall = np.divide(confusion.diagonal(), totals, where=totals > 0, out=np.zeros(2))
        return dict(balanced=float(np.mean(recall[totals > 0])), bothClasses=bool(np.all(totals)),
                    confusion=per_song)

    limit = max(range(101), key=lambda i: performance(1, i / 100)["balanced"]) / 100
    return dict(limit=limit, train=performance(1, limit), test=performance(0, limit),
                current=performance(0, .25, True), confidenceOnly=performance(0, .25))


def table(data):
    out = ["MMS trained on Karaoke Mugen timings. Some songs may overlap its training data.",
           "All errors in ms. Overall is the mean of per-song statistics. Counts are totals.", "",
           "case | syllable median | p90 | ≤50 % | ≤100 % | word median | p90 | ≤50 % | ≤100 % | "
           "signed raw | final held signed | right rejects | wrong rejects | bad accepts | s",
           "---|" + "---:|" * 14]
    for label, r in sorted(data.items()):
        s = r["scores"]
        cols = []
        for kind in ("syllable", "word"):
            v = s[kind]
            cols += [f"{v['median']:.1f}", f"{v['p90']:.1f}", f"{100*v['within50']:.1f}",
                     f"{100*v['within100']:.1f}"] if v else ["–"] * 4
        cols += [f"{s[k]['signed']:.1f}" if s[k] else "–" for k in ("signedRaw", "lastHeld")]
        cols += [str(r["counts"][k]) for k in ("right", "wrong", "bad")]
        out.append(" | ".join([label, *cols, f"{r['seconds']:.2f}"]))
    return "\n".join(out)


def score(numbers, usable, specs):
    refs = {n: prepare(n, specs[n])[0] for n in usable}
    old = {n: read(folder(n) / "score.json") if (folder(n) / "score.json").exists() else {}
           for n in numbers}
    scoring = key(distribution, judge, summarize, words)
    by_song = {n: {} for n in numbers}
    checks = {n: {} for n in numbers}
    syncs = {n: read(folder(n) / "sync.json")["data"] for n in numbers}
    times = {n: {s: read(folder(n) / (s + ".json"))["seconds"] for s in ("extract", *STEMS, "sync")}
             for n in numbers}
    winners = {}
    overall = {}
    for stage in ("raw", "vocals", "checks"):
        for n, case, setup, _, sig, lines, _ in plan(stage, numbers, refs, winners):
            name = case + setup
            if setup not in experiments(stage, winners)[case]:
                continue
            path = folder(n) / (name + ".json")
            record = read(path) if path.exists() else None
            if record is None or record["key"] != sig:
                if stage == "raw":
                    raise SystemExit(f"Missing or stale {name} for Song {n}. Run --stage raw")
                continue
            seconds = record["seconds"]
            if setup == "F":
                seconds += read(folder(n) / (case + "E.json"))["seconds"]
            times[n][name] = seconds
            score_key = key(scoring, sig, syncs[n]["offset"], record["data"])
            previous = old[n].get("metrics", {}).get(name)
            if previous and previous.get("key") == score_key:
                by_song[n][name] = dict(previous, seconds=seconds)
                continue
            if case in ("instrumental", "wrong"):
                accepts = sum(not judge(row, [])["reject"] for row in record["data"])
                checks[n][name] = dict(accepted=accepts, total=len(lines))
                if case == "instrumental" and lines:
                    checks[n][name].update({k: lines[0][k] for k in ("start", "end", "ratio")})
                continue
            row = summarize(refs[n], record["data"], setup, syncs[n]["offset"])
            by_song[n][name] = dict(row, seconds=seconds, key=score_key)
        common = set.intersection(*(set(r) for r in by_song.values()))
        overall = {name: aggregate([r[name] for r in by_song.values()]) for name in sorted(common)}
        if stage == "raw":
            winners = select(overall)
    for n in numbers:
        result = dict(metrics=by_song[n], checks=checks[n], seconds=times[n], sync=syncs[n])
        if result != old[n]:
            save(folder(n) / "score.json", result)
        markdown = folder(n) / "score.md"
        summary = detailed(by_song[n])
        if not markdown.exists() or markdown.read_text() != summary:
            markdown.write_text(summary)
    if numbers != usable:
        return
    save(ROOT / "winners.json", winners)
    limits = {s: threshold(by_song, "raw" + s) for s in "ABCDEF"}
    false = {}
    for name in set.intersection(*(set(r) for r in checks.values())):
        rows = [r[name] for r in checks.values() if r[name]["total"]]
        false[name] = dict(accepted=sum(r["accepted"] for r in rows), total=sum(r["total"] for r in rows),
                           rate=float(np.mean([r["accepted"] / r["total"] for r in rows])) if rows else None)
    report = dict(overall=overall, threshold=limits, falseAccepts=false, pairs=pairs_for(refs),
                  seconds=times, loads=[json.loads(l) for l in (ROOT / "loads.jsonl").read_text().splitlines()],
                  winners=winners, caveat="MMS trained on Karaoke Mugen timings and may have seen these songs.")
    report["sync"] = {n: read(folder(n) / "sync.json")["data"] for n in SONGS
                      if (folder(n) / "sync.json").exists()}
    save(ROOT / "results.json", report)
    (ROOT / "results.md").write_text(report_markdown(report, by_song, checks))
    print(table(overall), winners, false, sep="\n")


def detailed(metrics):
    out = [table(metrics), "", "### Errors by group", "",
           "Case | Group | n | Median | P90 | Within 50 % | Within 100 % | Signed median",
           "---|---|---:|---:|---:|---:|---:|---:"]
    for name, data in sorted(metrics.items()):
        for group, v in data["scores"].items():
            if v:
                out.append(f"{name} | {group} | {v['n']} | {v['median']:.1f} | {v['p90']:.1f} | "
                           f"{100*v['within50']:.1f} | {100*v['within100']:.1f} | {v['signed']:.1f}")
    for section in ("counts", "stats"):
        fields = list(next(iter(metrics.values()))[section])
        out.extend(["", "Case | " + " | ".join(fields), "---|" + "---:|" * len(fields)])
        for name, data in sorted(metrics.items()):
            out.append(name + " | " + " | ".join(str(data[section][f]) for f in fields))
    return "\n".join(out)


def report_markdown(report, by_song, checks):
    out = ["# Karaoke alignment", "", detailed(report["overall"]), "",
           "## Reference alignment to separated vocals", "",
           "Song | Offset (ms) | Bootstrap support | Status | English words",
           "---|---:|---:|---|---"]
    for n, data in report["sync"].items():
        out.append(f"Song {n} | {data['offset']:+} | {data['support']:.1%} | {data['status']} | "
                   + ", ".join(data["english"]))
    out.extend(["", "## Raw confidence", "", "Balanced accuracy on even songs after training on odd songs.",
                "", "Setup | Limit | Train | Test | 25% alone | Current rule",
                "---|---:|---:|---:|---:|---:"])
    for s, data in report["threshold"].items():
        out.append(f"{s} | {data['limit']:.0%} | " + " | ".join(
            f"{data[k]['balanced']:.1%}" if data[k]["bothClasses"] else "One class"
            for k in ("train", "test", "confidenceOnly", "current")))
    out.extend(["", "## False accepts", "", "Case | Accepted lines | Tested lines | Mean song rate",
                "---|---:|---:|---:"])
    for case, r in sorted(report["falseAccepts"].items()):
        rate = "–" if r["rate"] is None else f"{r['rate']:.1%}"
        out.append(f"{case} | {r['accepted']} | {r['total']} | {rate}")
    out.extend(["", "## Model loading", "", "Stage | Model | Seconds", "---|---|---:"])
    for r in report["loads"]:
        out.append(f"{r['stage']} | {r['model']} | {r['seconds']:.3f}")
    out.extend(["", "## Mean rates per song", "",
                "Case | Good | Rejected | Right rejects | Wrong rejects | Bad accepts",
                "---|---:|---:|---:|---:|---:"])
    for name, data in sorted(report["overall"].items()):
        out.append(name + " | " + " | ".join(f"{data['rates'][field]:.1%}"
                                              for field in ("good", "reject", "right", "wrong", "bad")))
    for n, data in by_song.items():
        out.extend(["", f"## Song {n}", "", f"Donor for mismatched lyrics is Song {report['pairs'][n]}.",
                    "", detailed(data), "", "Line | Best vocal lag (ms) | Strength at song offset (z)",
                    "---:|---:|---:"])
        for line in report["sync"][n]["lines"]:
            out.append(f"{line['line'] + 1} | {line['peak']} | {line['atOffset']}")
        for case, result in sorted(checks[n].items()):
            out.append(f"\n{case} accepted {result['accepted']} of {result['total']} lines.")
        out.append("\nSeconds per stage and setup\n")
        out.append(", ".join(f"{name} {seconds:.2f}" for name, seconds in report["seconds"][n].items()))
    return "\n".join(out) + "\n"


def cue_predictions(model, wav, lines, setup):
    """Exercise the worker's cue batch without exposing reference syllable times."""
    from multi_lock_on_system_worker import karaoke as k, kugiri_refiner as kg

    rows = [dict(id=str(i), startMs=line["start"], endMs=line["end"],
                 syllables=[u["text"] for u in line["units"]]) for i, line in enumerate(lines)]
    payload = dict(audioPath=str(wav), lines=rows, detectHeldNotes=setup == "H")
    if setup == "G":
        payload["kugiriRefinerModel"] = kg.REPO
    response = k.run_align_karaoke_syllables(payload, aligner_loader=lambda *_: model)
    results = {line["id"]: line for line in response["lines"]}
    predictions = []
    for row in rows:
        result = results[row["id"]]
        if result.get("error"):
            if not any(s in result["error"] for s in ("too short", "could not locate", "no alignable")):
                raise RuntimeError(result["error"])
            predictions.append([dict(start=row["startMs"], end=row["startMs"], confidence=0,
                                     failure=True)] * len(row["syllables"]))
            continue
        if setup == "G" and any("Kugiri" in w for w in result["warnings"]):
            raise RuntimeError(f"Kugiri fallback on cue {row['id']}: {result['warnings']}")
        predictions.append([dict(start=round(s["startSeconds"] * 1000), end=round(s["endSeconds"] * 1000),
                                 confidence=s["confidence"]) for s in result["syllables"]])
    return predictions


def acceptance_changes(before, after):
    pairs = [(judge(a, [])["reject"], judge(b, [])["reject"]) for a, b in zip(before, after, strict=True)]
    return dict(total=len(pairs), stageAAccepted=sum(not a for a, b in pairs),
                accepted=sum(not b for a, b in pairs), rescued=sum(a and not b for a, b in pairs),
                lost=sum(not a and b for a, b in pairs))


def kugiri_setup(name, numbers, refs):
    """A fresh process per setup gives independent macOS RSS and MLX high-water marks."""
    import mlx.core as mx
    from multi_lock_on_system_worker import karaoke as k
    from multi_lock_on_system_worker.memory import release_accelerator_memory

    os.environ["MLS_TRUSTED_ROOTS"] = json.dumps([str(ROOT)])
    case, setup = name[:-1], name[-1]
    controls = case in ("wrong", "instrumental")
    pairs = pairs_for(refs)
    model = k.load_mms_aligner_model(str(MODELS / MODEL["mms"]))
    mx.reset_peak_memory()
    metrics, times, changes = [], {}, []
    for n in numbers:
        lines = challenge(n, case, refs[n], refs, pairs)
        if not lines:
            continue
        wav = folder(n) / "raw.wav"
        start = perf_counter()
        if setup == "A":
            predictions = predict(model, wav, "A", lines, None)
        else:
            predictions = cue_predictions(model, wav, lines, setup)
        mx.synchronize()
        times[n] = perf_counter() - start
        print(f"Song {n} {name} {times[n]:.3f}s", flush=True)
        if controls or name == "rawG":
            # Use today's Stage A including its short-line retry, outside the timed run.
            before = cue_predictions(model, wav, lines, "A")
            changes.append(acceptance_changes(before, predictions))
        if not controls:
            offset = read(folder(n) / "sync.json")["data"]["offset"]
            metrics.append(dict(summarize(refs[n], predictions, setup, offset), seconds=times[n]))
    result = aggregate(metrics) if metrics else {}
    if changes:
        result["acceptance"] = {k: sum(row[k] for row in changes) for k in changes[0]}
    del model
    release_accelerator_memory("kugiri_benchmark")
    mx.synchronize()
    result.update(times=times, seconds=float(np.mean(list(times.values()))) if times else None,
                  peakRSS=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
                  peakMLX=mx.get_peak_memory(), activeAfter=mx.get_active_memory(), cacheAfter=mx.get_cache_memory())
    return result


def kugiri_benchmark(numbers, usable, specs):
    # Independent of the A–F planner, prediction files, load log and winners.
    refs = {n: prepare(n, specs[n])[0] for n in usable}
    report = {}
    for name in ("rawA", "rawH", "rawG", "plusG", "minusG", "wrongG", "instrumentalG"):
        with ProcessPoolExecutor(max_workers=1) as pool:
            row = pool.submit(kugiri_setup, name, numbers, refs).result()
        report[name] = row
        scores = row.get("scores", {})
        print(name, {k: scores.get(k) for k in ("syllable", "word", "lastHeld")},
              {k: v for k, v in row.items() if k not in ("scores", "times", "stats")}, flush=True)
    save((ROOT if numbers == usable else folder(numbers[0])) / "kugiri.json", report)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", choices="extract separate sync raw score vocals checks kugiri".split(), required=True)
    parser.add_argument("--song", type=int, choices=SONGS)
    args = parser.parse_args()
    if args.stage == "extract":
        for volume in ("Media", "Media2", "Downloads"):
            if not os.path.ismount("/Volumes/" + volume):
                raise SystemExit(f"Missing volume {volume}")
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["MLOS_MODELS_DIR"] = str(MODELS)
    with (ROOT / "lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        specs = dict(enumerate(read(ROOT / "songs.json"), 1))
        numbers = [args.song] if args.song else list(SONGS)
        for n in numbers:
            folder(n).mkdir(exist_ok=True)
        if args.stage == "extract":
            for n in numbers:
                # Language decisions affect aligner input only, never the media cut.
                extract(n, {k: v for k, v in specs[n].items() if k != "english_at"})
        else:
            dispatch(args.stage, numbers, specs)


if __name__ == "__main__":
    main()

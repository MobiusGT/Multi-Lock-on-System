#!/usr/bin/env python3
"""Compile the local CC0 catalog into portable, reproducible KaraokePackCodec data."""

import argparse
import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "docs/reference/post_v130/catalog_master.json"
PACKS = ROOT / "Resources/karaoke_packs"

THEMES = {"Comedy & Slice of Life": "Food & Cozy", "Horror & Supernatural": "Magical & Fantasy"}


def clean(text):
    return " ".join(re.sub(r"[{}\\]", "", text).split())


def aliases(item):
    # Preserve phrases as well as short search terms. Split long titles at word boundaries.
    names = [item["anime_reference"]]
    if item["original_title"] != item["title"]:
        names.append(item["original_title"])
    result = [item["code"].lower()]
    for name in names:
        name = clean(name).lower()
        phrase = ""
        for word in name.split():
            if len(phrase) + 1 + len(word) > 64 and phrase:
                result.append(phrase)
                phrase = ""
            phrase = (phrase + " " + word).strip()
        result.append(phrase)
        words = re.findall(r"[^\W_]+", name)
        result.extend(w for w in words if len(w) >= 2 and w not in {"a", "in", "of", "to", "the", "and", "for", "from", "with"})
        if 3 <= len(words) <= 8:
            result.append("".join(w[0] for w in words))
    if any(not word or len(word) > 64 for word in result):
        raise ValueError(f"Invalid search alias for {item['code']}")
    return list(dict.fromkeys(result))[:32]


# Condense the four paired editorial notes and clarify terse or named references.
TOOLTIPS = {
    339: "Hops from step to step, pausing inside a time bubble at each landing.",
    340: "Drifts in a slow, continuous oval and rebounds gently off the bubble’s soft walls.",
    819: "A whistle calls a griffon to swoop low and carry the guide across the row.",
    820: "At the whistle, the guide plunges straight down the cliff until a griffon catches it in midair.",
    1052: "Runs across a field to call out a confession.",
    1276: "A white puffball hops twice.",
}


def metadata(item, tags):
    group = item["theme_bucket"]
    description = clean(item["internal_description"]).rstrip(".")
    description = re.sub(r"\bone punch\b", "single strike", description, flags=re.I)
    note = item["differentiation_note"]
    if item["num"] in TOOLTIPS:
        description = TOOLTIPS[item["num"]]
    elif note:
        # Editorial cross-references belong in the catalog, never in the tooltip.
        detail = re.sub(r"^Differentiate from M\d+: ", "", clean(note)).rstrip(".")
        description += ". " + detail[:1].upper() + detail[1:]
    if not description.endswith((".", "!", "?")):
        description += "."
    keywords = group.lower().split(" & ") + tags
    return dict(id=item["code"].lower(), title=item["title"], groupTitle=group,
                help=description[:1].upper() + description[1:],
                themeBucket=THEMES.get(group, group), keywords=list(dict.fromkeys(keywords)),
                searchAliases=aliases(item))


# Nominal lift, signed travel offset, tilt, cycles, timing bias and segment count.
# The renderer scales lift by the profile (e.g. hoverSkim uses only 18% at rest).
# Prefer a distinctive trajectory to a generic verb like "run" or "jump".
PROFILES = {
    "blinkWarp":      (8, 2, 10, 1, .12, 8, "teleport warp blink vanish phase flicker transform change afterimage disappear reappear instant"),
    "figureEight":    (30, 5, 28, 2, .04, 12, "infinity figure-eight crossover crisscross intersect cross-step entwine braid waltz"),
    "ceilingBounce":  (43, 4, 35, 2, .06, 12, "ceiling ricochet rebound wall-kick wall-jump pinball trampoline parkour"),
    "slingshotSnap":  (25, 6, -24, 1, -.09, 11, "slingshot sling catapult recoil spring launch snap bash shove swipe slash cut ambush elastic wind-up lunge thrust pounce drawstring"),
    "boomerangLoop":  (45, 8, 41, 1, .03, 12, "boomerang rewind return reverse retreat peek backtrack overshoot retrace loop recall u-turn"),
    "spiralOrbit":    (33, 6, 60, 1.6, .03, 13, "spiral rotation spinning windmill twister orbit corkscrew whirl vortex tornado cyclone twirl pirouette spin drill circle gyroscope"),
    "pendulumSwing":  (48, 6, 36, 1, .08, 11, "swing pendulum rope trapeze yo-yo bungee hang dangle grapple grappling tether bow curtsy hammock chain vine string"),
    "diveTunnel":     (20, 4, -26, 1, -.03, 10, "dive tunnel upside-down submerge below burrow underground sink swimming diving plunge dip underside under duck swim"),
    "spikeDrop":      (41, 4, -20, 1, .09, 11, "drop slam plummet crash smash fall descent stomp crush slump kneel collapse flop thud hammer meteor strike"),
    "tumbleRoll":     (28, 5, 22, 1, .05, 12, "roll tumble somersault cartwheel backflip flip barrel wheel trip tripping topple stumble skid-out tumbleweed"),
    "zigzagWeave":    (23, 9, 26, 2.2, -.03, 12, "zigzag weave dodge feint swerve sidestep side-step stagger wobble fake panic waddle flail juke rattle twitch shake scramble scuttle"),
    "waveSurf":       (24, 6, 16, 1.65, .04, 12, "surf wave ripple sway sail undulate slither snake flutter rock bob swaying floaty"),
    "stepStaircase":  (31, 2, 8, 2, .01, 12, "stair staircase box-step climb ladder tick clock pixel robot mechanical grid block march escalator rung ascend"),
    "highFloat":      (44, 6, 12, 1, .19, 11, "float soar flight fly flying broom wing airborne balloon bubble sky levitate levitation midair uplift cloud weightless rise lift glide-up aerial zero-g"),
    "hoverSkim":      (29, 3, 7, 2.1, .06, 10, "hover skim drift tiptoe prowl snoop hide still sneak creep crawl quiet stealth balance lazy slow nap doze sleep"),
    "doubleHop":      (19, 4, 15, 2, .02, 10, "bounce skip double twice dribble rabbit bunny springy gallop lope loping trot prance hop bound"),
    "tripleStep":     (14, 3, 12, 3, .02, 12, "triple three step stepping shuffle walk jog stroll strut dance feet beat tap rhythm scamper trudge shamble toddle patter hike trek pace pacing cadence stride"),
    "flatGlide":      (3, 4, 8, 1, .05, 7, "slide glide skate ski skid coast rail sled board ride bike motorbike scooter slip pedal drag drive brake smooth flat"),
    "dashLean":       (25, 4, 9, 1, -.09, 9, "dash sprint rush run charge chase zoom zip flash speed burst fast quick rocket jet boost bolt racing chasing scurry hustle escape beeline"),
    "parabolicArc":   (29, 3, 14, 1, .02, 9, "leap jump vault arc hurdle toss throw kick punch shot lob"),
}

# Genres provide a gait when the cue names a pose or an object instead of a path.
# The original genre also determines the ink, even when two genres share a filter.
GENRES = {
    "Action & Battle": ("slingshotSnap", "landingSparks", "FF6645 FFA333 FFE258"),
    "Mecha & Sci-Fi": ("dashLean", "speedStreaks", "49DBFF 8AABFF 88FFF1"),
    "Nature & Weather": ("waveSurf", "airRings", "71DDBA A6E9FF 77BBFF"),
    "Festival & Old Japan": ("pendulumSwing", "ribbonTail", "FF7474 FFC651 FFA9BD"),
    "Comedy & Slice of Life": ("parabolicArc", "none", "FFB06A FFD37D 83DECE"),
    "Horror & Supernatural": ("hoverSkim", "shadowUnder", "B38CEE 9893FF C36289"),
    "Magical & Fantasy": ("highFloat", "haloPulse", "E3ABFF FFA8F1 FFE570"),
    "Animals & Cute": ("doubleHop", "dustPuff", "FFBFD7 FFD89A B4F3CF"),
    "Music & Stage": ("tripleStep", "ribbonTail", "FF77C9 A18CFF 70EDFF"),
    "Gaming & Retro": ("stepStaircase", "landingSparks", "6CFDA5 FA75FF 5BC4FF"),
    "Food & Cozy": ("hoverSkim", "none", "FAC779 FF927B FFE6AD"),
}


def pattern(words):
    # Match inflections but keep short roots out of unrelated words (e.g. "air" in "chair").
    return re.compile(r"\b(?:" + "|".join(words.split()) + r")(?:s|es|ed|ing|er|ers|ly|y|ies)?\b")


CURVES = {name: pattern(spec[-1]) for name, spec in PROFILES.items()}
COMPANIONS = {
    "mirrorGhost": pattern("mirror ghost reflection reverse opposite shadow phantom clone doppelganger mimic"),
    "relayPass": pattern("relay pass handoff hand-off partner exchange transfer tag-team swap catch carry carried linked"),
    "twinOrbit": pattern("twin pair duo dual two-guides two\\s+guides second\\s+guide doubles synchronized together paired"),
    "afterimageEcho": pattern("after-image afterimage echo copy copies several blur streak rush lightning flash vanish speed follow mirage"),
}
ACCENTS = {
    "tetherLine": pattern("rope line-hook chain web grappling grapple hook string yo-yo cable tether vine wire leash whip link"),
    "airRings": pattern("ring bubble air sonic shockwave wind pulse splash water wave breath ripple whistle"),
    "landingSparks": pattern("fire burn spark flame blast explosion lightning sword blade slash strike punch kick crash thunder hit"),
    "dustPuff": pattern("dust dusty smoke sand stomp dirt stumble skid heavy thud ground mud trudge gravel"),
    "ribbonTail": pattern("ribbon scarf cloak cape tail silk cloth dance waltz swirl twirl skirt flutter petals"),
    "haloPulse": pattern("halo shine light glow moon star magic spell spirit angel radiant holy gleam"),
    "shadowUnder": pattern("shadow ghost dark night sneak stealth demon phantom black hide invisible"),
    "speedStreaks": pattern("race dash sprint rush jet run boost streak zip speed zoom accelerate fast turbo rocket"),
}


def choose(rules, text, default):
    return next((name for name, rule in rules.items() if rule.search(text)), default)


# Interior poses (time, distance, lift in 720p pixels, local tilt). The engine supplies
# the optical contacts at both ends. Preserve the order of beats in compound actions.
SIGNATURES = {
    33: ("parabolicArc", "single", "none",
         [(.2, .32, 16, 6), (.39, .72, 12, 11), (.56, 1, 0, 4), (.66, 1, 0, -8),
          (.75, .94, 2, -108), (.86, .95, 2, -104), (.95, 1, 0, -21)]),
    34: ("zigzagWeave", "single", "speedStreaks",
         [(.16, .22, 6, -23), (.33, .45, 11, -36), (.48, .54, 7, 0),
          (.68, .68, 3, 35), (.86, .87, 5, 21)]),
    35: ("dashLean", "single", "landingSparks",
         [(.18, .45, 2, -24), (.36, .8, 1, -31), (.53, .94, 0, -12),
          (.62, .94, 0, 55), (.76, .94, 2, 105), (.91, .99, 1, 24)]),
    36: ("zigzagWeave", "mirrorGhost", "shadowUnder",
         [(.24, .15, 3, 4), (.39, .65, 23, -30), (.6, .48, 18, 21), (.8, .89, 4, 9)]),
    37: ("spiralOrbit", "single", "airRings",
         [(.13, .47, 12, 22), (.25, .67, 26, 42), (.39, .42, 35, 16),
          (.52, .21, 25, -23), (.64, .48, 12, -8), (.76, .59, 20, 18), (.89, .48, 15, 6)]),
    42: ("tripleStep", "single", "haloPulse",
         [(.11, .13, 8, 9), (.22, .25, 0, 0), (.34, .37, 17, -12), (.46, .5, 0, 0),
          (.58, .62, 29, 17), (.7, .75, 0, 0), (.85, .87, 46, -25)]),
    46: ("slingshotSnap", "afterimageEcho", "speedStreaks",
         [(.32, .04, 1, 4), (.58, -.08, 2, 16), (.73, .2, 5, -32), (.89, .86, 4, -18)]),
    49: ("highFloat", "single", "shadowUnder",
         [(.12, .27, 34, 8), (.26, .42, 52, 15), (.5, .5, 54, 18), (.74, .58, 52, 14), (.88, .73, 34, 7)]),
    53: ("diveTunnel", "single", "airRings",
         [(.15, .2, 5, -22), (.35, .38, -14, -39), (.54, .56, -19, 4),
          (.72, .79, 1, 36), (.86, .9, 9, 24)]),
    63: ("pendulumSwing", "single", "tetherLine",
         [(.17, .2, -5, -32), (.47, .49, -31, -158), (.63, .52, -33, -218),
          (.79, .72, -10, -94), (.9, .91, 6, 16)]),
    91: ("highFloat", "single", "shadowUnder",
         [(.27, .01, 0, 0), (.44, .02, 0, 8), (.57, .2, 39, 18), (.7, .49, 61, 9), (.85, .82, 43, -12)]),
    247: ("parabolicArc", "twinOrbit", "airRings",
          [(.16, .11, 19, -18), (.38, .42, 31, -37), (.58, .68, 30, -32), (.84, .96, 12, -14)]),
    339: ("stepStaircase", "single", "haloPulse",
          [(.1, .03, 2, 0), (.2, .16, 18, 8), (.3, .33, 0, 0), (.4, .33, 0, 0),
           (.5, .5, 21, -8), (.6, .67, 0, 0), (.7, .67, 0, 0), (.83, .84, 18, 8)]),
    340: ("boomerangLoop", "single", "airRings",
          [(.1, .08, 13, 12), (.2, .31, 27, 19), (.32, .7, 32, 22), (.43, 1.05, 26, 14),
           (.51, 1.13, 17, -4), (.62, .96, 9, -19), (.73, .68, 6, -17), (.85, .58, 9, -6), (.94, .8, 6, 7)]),
    427: ("zigzagWeave", "afterimageEcho", "landingSparks",
          [(.18, .33, 19, -24), (.34, .21, 5, 12), (.49, .69, 24, -31),
           (.65, .56, 8, 16), (.79, 1.1, 2, -36), (.91, .94, 0, 4)]),
    819: ("waveSurf", "relayPass", "ribbonTail",
          [(.12, .05, 8, 14), (.24, .19, 15, 7), (.38, .35, 3, -19), (.48, .48, 1, -4),
           (.62, .68, 6, 9), (.78, .85, 8, 5), (.91, .96, 5, -5)]),
    820: ("spikeDrop", "single", "airRings",
          [(.12, .28, 32, 11), (.27, .57, 55, 5), (.43, .62, 53, -19),
           (.56, .63, 14, -67), (.63, .64, 6, -29), (.72, .69, 17, 18), (.84, .84, 15, 8)]),
    940: ("dashLean", "single", "landingSparks",
          [(.18, .42, 4, -26), (.38, .72, 1, -8), (.57, .73, 3, 91),
           (.7, .7, 6, 33), (.82, 1.08, 0, -32), (.92, .97, 1, -4)]),
    1136: ("slingshotSnap", "afterimageEcho", "landingSparks",
           [(.23, -.14, 7, 32), (.4, .28, 16, -40), (.53, .82, 5, -29), (.64, .91, 0, -17), (.89, .99, 0, -3)]),
    1412: ("figureEight", "twinOrbit", "tetherLine",
           [(.15, .27, 18, -28), (.31, .61, 26, -48), (.46, .5, 10, 3),
            (.58, .39, 17, 33), (.73, .73, 28, 48), (.88, .9, 5, -27)]),
}


def words(name):
    return re.sub(r"([A-Z])", r" \1", name).lower()


def movement(item):
    title = item["title"].lower()
    text = " ".join((title, item["internal_description"], item["differentiation_note"])).lower()
    gait, ink, palette = GENRES[item["theme_bucket"]]
    # The named action usually wins. Let the description specify a more precise
    # motion for generic hops or a title that only names a prop.
    profile = choose(CURVES, title, None)
    if profile in (None, "parabolicArc", "tripleStep", "doubleHop"):
        profile = choose(CURVES, text, gait)
    companion = choose(COMPANIONS, text, "single")
    accent = choose(ACCENTS, text, ink)
    if profile == "highFloat" and accent == "dustPuff":
        accent = "airRings"
    frames = None
    if item["num"] in SIGNATURES:
        profile, companion, accent, poses = SIGNATURES[item["num"]]
        frames = [dict(time=t, progress=p, lift=h, tiltDeg=a) for t, p, h, a in poses]

    # Independent byte positions keep each parameter stable across catalog edits.
    seed = hashlib.sha256(item["code"].encode("ascii")).digest()

    def vary(index, amount):
        return (2 * seed[index] / 255 - 1) * amount

    lift, drift, tilt, cycles, bias, segments, _ = PROFILES[profile]
    gentle = pattern("gentle soft slow lazy calm careful tiny small quiet delicate").search(text)
    forceful = pattern("giant huge big high explosive mighty heavy grand towering").search(text)
    fast = pattern("quick fast sudden dart burst dash snap rush sprint speed").search(text)
    if gentle:
        tilt *= .52
        bias += .06
    if pattern("low tiny short small flat").search(text):
        lift *= .56
    elif forceful:
        lift *= 1.15
    if fast:
        bias -= .07
        drift += 2
    direction = (-1, 1)[seed[0] % 2]
    if pattern("backward left").search(text):
        direction = -1
    elif pattern("right").search(text):
        direction = 1
    spin = pattern("twirl spin spinning pirouette rotation twist corkscrew turn pivot").search(text)
    fade = profile == "blinkWarp" or pattern("ghost smoke transparent invisible phantom fade").search(text)
    stretch = (.2 if fast or forceful else .09) + vary(6, .05)
    if profile in ("spikeDrop", "highFloat", "diveTunnel"):
        stretch *= -1
    tags = [words(profile)] + [words(value) for value in (companion, accent) if value not in ("single", "none")]
    tags += [tag for tag, present in (("gentle", gentle), ("powerful", forceful), ("fast", fast),
                                      ("turn", spin), ("fade", fade)) if present]
    result = metadata(item, tags)
    result.update(curveProfile=profile, companionMode=companion, propAccent=accent,
                  peakLift=round(lift * (1 + vary(1, .14)), 2),
                  lateralDrift=round(direction * (.18 if frames else drift) * (1 + vary(2, .45)), 2),
                  oscillations=round(cycles + vary(3, .29), 2),
                  tiltPeakDeg=round(direction * tilt * (1 + vary(4, .4)), 2),
                  yawTurns=1 + seed[5] % 2 if spin else round(.01 + seed[5] / 20000, 4),
                  squashX=round(1 + stretch, 3), squashY=round(1 - stretch + vary(7, .03), 3),
                  hangBias=round(bias + vary(8, .044), 3),
                  midAlpha=(125 if fade else 2) + seed[9] % (80 if fade else 19),
                  segments=len(frames) + 1 if frames else segments - seed[10] % 2,
                  staysOnPlane=profile in ("flatGlide", "blinkWarp"),
                  accentColorHex="#" + palette.split()[seed[11] % 3])
    if frames:
        result["keyframes"] = frames
    return result


def movements(items):
    rows = sorted((i for i in items if i["slot"] == "M"), key=lambda i: i["num"])
    expected = [n for n in range(33, 1413) if n not in {248, 866, 903, 1137}]
    if [(i["num"], i["code"]) for i in rows] != [(n, f"M{n}") for n in expected]:
        raise ValueError("Missing, duplicated or unexpected movement codes")
    moves = [movement(row) for row in rows]
    if {move["curveProfile"] for move in moves} != PROFILES.keys():
        raise ValueError("Incomplete movement profile coverage")
    return "mls.mega.movements", "Movement Mega-Pack", "1,376 original CC0 guide movements (M33–M1412).", moves


COMPILERS = {"movement": movements}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--slot", choices=COMPILERS, required=True)
    slot = parser.parse_args().slot
    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    pack_id, name, notes, items = COMPILERS[slot](catalog["items"])
    counts = dict(movement=0, trail=0, recipe=0)
    counts[slot] = len(items)
    manifest = dict(id=pack_id, name=name, version="1.0", author="Multi Lock-on System",
                    notes=notes, slotCounts=counts)
    pack = dict(format="mls-pack", schemaVersion=1, manifest=manifest, movements=[], recipes=[], trails=[])
    pack[slot + "s"] = items
    data = json.dumps(pack, sort_keys=True, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode("utf-8") + b"\n"
    if len(data) >= 8 * 1024 * 1024:
        raise ValueError("Pack exceeds the 8 MB limit")
    output = PACKS / f"{slot}-mega-pack.mlspack"
    output.write_bytes(data)
    print(f"{output.name}: {len(items):,} items, {len(data):,} bytes")


if __name__ == "__main__":
    main()

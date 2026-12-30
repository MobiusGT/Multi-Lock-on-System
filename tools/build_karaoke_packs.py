#!/usr/bin/env python3
"""Compile the local CC0 catalog into portable, reproducible KaraokePackCodec data."""

import argparse
import hashlib
import json
import math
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


def movement_help(item):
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
    return description


def metadata(item, tags, description):
    group = item["theme_bucket"]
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
    result = metadata(item, tags, movement_help(item))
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


# Ordered by specificity. Match a named motif before generic words such as “line” or
# “light”. Only stampTrail and landingMarkers let the catalog pick the actual contour.
TRAIL_STYLES = {
    "landingMarkers": (None, "marks each landing with {shape}", "footprint handprint print paw step dent crater landing stamp boot hoof heel"),
    "prismSpectrum": ("diamond", "splits the guide’s path into three bands of light", "rainbow prism prismatic aurora seven-color five-color spectrum"),
    "bubbleWake": ("ring", "leaves bubbles that swell and fade", "bubble fizz fizzy foam froth"),
    "braidHelix": ("hexagon", "weaves two strands around the guide’s path", "braid helix dna weave crossing chain twist rope thread vine genome tangled net"),
    "shardScatter": ("shard", "scatters sharp fragments behind the guide", "shard splinter sliver shattered shatter fragment broken debris rubble shreds scrap husk"),
    "petalStream": ("petal", "sheds petals that flutter down behind the guide", "petal leaf leaves feather confetti flake peel"),
    "ringPulses": ("ring", "sends out widening rings along the hop", "ring ripple halo pulse shockwave sonar orbit circle loop swirl wheel"),
    "stampTrail": (None, "leaves a row of {shape} along the arc",
                   "butterfly butterflies moth swallowtail bird fish goldfish glowfish shark penguin pigeon dove heart puzzle "
                   "arrow crosses star blossom flower rose lotus camellia poppy hexagon hex triangle triangular card window "
                   "coin glyph sigil symbol rune crystal gear cog flag lantern eye casino pentagram shell receipt banknote sticker"),
    "lightningArc": ("bolt", "traces a jagged arc behind the guide", "lightning electric bolt thunder crackle railgun rail-gun plasma crack rift"),
    "pixelBlocks": ("square", "breaks the path into little blocks", "pixel cube block grid gridline data digital glitch code square tile panel arcade static bit digit cell"),
    "sparkleWake": ("spark", "sheds little flashes of light", "spark sparkle sparkler glint shine shimmer flash glitter firework firefly fireflies mote speck stardust"),
    "flameExhaust": ("flame", "trails tongues of flame behind the guide", "fire fiery flame flaming ember burn burnt hellfire bonfire campfire heat molten magma torch exhaust"),
    "inkBrush": ("shard", "paints a stroke that narrows to a fine point", "ink brush charcoal chalk paint pen pencil sketch sketched scribble scrawl smudge watercolor crayon stroke slash smear blot script doodle cut cross-hatching"),
    "dottedBeads": ("disc", "strings beads along the arc", "bead pearl dot drone drop droplet drip tear drool spray splash splat puddle rain raindrop orb dust powder seed crumb grain pellet spore ash soot pebble sweat particle fleck sand snow pollen turf dirt"),
    "sineWave": ("ring", "draws a wave that curls along the path", "wave tone music rhythm note sound heartbeat wind steam gust noodle curl tendril wisp cable current river smoke mist haze fog plume tentacle whip"),
    "doubleRibbon": ("square", "draws two parallel bands behind the guide", "rail track lane seam stripe twin pair string lines doubles speed"),
    "dashedLine": ("triangle", "traces the hop in short dashes", "dash chart tick morse road route skid bar stitch tread row scanline scan"),
    "ribbon": ("diamond", "draws a flowing band behind the guide", "ribbon line stream streak beam sash scarf tape cloth silk shadow tail path arc trail glow aura light ray blur icing banner curtain fold outline"),
}
STYLE_RULES = {style: pattern(spec[-1]) for style, spec in TRAIL_STYLES.items()}
GENRE_TRAILS = {
    "Action & Battle": "lightningArc", "Mecha & Sci-Fi": "doubleRibbon", "Nature & Weather": "sineWave",
    "Festival & Old Japan": "inkBrush", "Comedy & Slice of Life": "stampTrail", "Horror & Supernatural": "inkBrush",
    "Magical & Fantasy": "sparkleWake", "Animals & Cute": "stampTrail", "Music & Stage": "sineWave",
    "Gaming & Retro": "pixelBlocks", "Food & Cozy": "dottedBeads",
}
STAMP_RULES = {
    "butterfly": pattern("butterfly butterflies moth swallowtail dragonfly"),
    "fish": pattern("fish goldfish glowfish shark salmon tadpole"),
    "bird": pattern("bird crow raven pigeon dove seagull penguin wing owl"),
    "arrow": pattern("arrow pointer marker flag direction"),
    "puzzle": pattern("puzzle riddle clue controller"),
    "heart": pattern("heart love valentine kiss like blush"),
    "cross": pattern("cross plus medical healing bandage x"),
    "blossom": pattern("blossom flower rose lotus camellia poppy sakura lily clover bloom"),
    "bolt": pattern("electric bolt lightning thunder"),
    "flame": pattern("fire flame burning heat torch"),
    "petal": pattern("leaf leaves petal feather"),
    "shard": pattern("shard sword fang claw thorn blade nail shell cartridge"),
    "hexagon": pattern("hex hexagon honeycomb coin gear cog nut"),
    "star": pattern("star wish constellation pentagram pentacle"),
    "triangle": pattern("triangle triangular cone mountain fin roof cat ear"),
    "square": pattern("square card paper letter window page book sticker tag ticket slip sheet frame box cube plate bill bag file banner receipt banknote coupon flyer"),
    "ring": pattern("ring wheel bell roll clock loop hole eye button"),
    "spark": pattern("spark glow flash light shine"),
    "diamond": pattern("diamond crystal stone gem jewel quartz sigil rune seal charm magic symbol glyph lantern scale"),
    "disc": pattern("ball seed pearl dot drop bean paw cookie fruit chip"),
}
STAMP_NAMES = {"fish": "fish", "cross": "crosses", "butterfly": "butterflies"}

# A named hue takes precedence over material, then the original genre supplies
# a coordinated fallback. Order within a triad is body, second strand, highlight.
HUE = pattern("red crimson vermilion blue azure cobalt purple violet lilac green emerald jade pink gold golden "
              "amber yellow black white silver orange")
INKS = {
    "FF6472 B82750 FFC09A": pattern("red crimson vermilion blood rose tomato wine strawberry"),
    "54B5FF 5864E8 A5F6FF": pattern("blue azure cobalt"),
    "BE87FF 784BCA F9B8FF": pattern("purple violet lilac"),
    "66E8AD 249884 C4FF89": pattern("green emerald jade matcha"),
    "FF96C6 E75DA4 FFE0EB": pattern("pink peach cherry sakura blossom petal"),
    "FFCB43 F28A24 FFF7AF": pattern("gold golden amber yellow coin honey sun"),
    "59628C 333355 A38DD3": pattern("black shadow dark charcoal soot"),
    "F9FDFF B6CEE4 DAFAFF": pattern("white silver snow ice frost frozen chalk"),
    "FF772D F73536 FFE981": pattern("orange fire fiery burning burn flame ember torch heat magma"),
    "64ECFF 5488FF F5FEFF": pattern("water ocean sea rain wave bubble foam mist lightning electric bolt"),
    "B6E669 4AB780 FFF4B5": pattern("leaf leaves forest tree herb grass clover"),
    "CE8651 894234 FFD293": pattern("coffee chocolate mud bread wood sand dirt"),
}

# Turn the catalog’s noun phrases and paired notes into plain descriptions of
# what the vector renderer can show (no actual lettering, objects or UI controls).
TRAIL_HELP = {
    138: "Little squares flutter behind the guide like the pages of an old book.",
    139: "A thin line hangs between syllables like a clothesline.",
    141: "A coiled line bobs behind the guide like a speaker cable.",
    144: "Parallel stripes trace the hop like lines on a playing field.",
    148: "Glowing symbols follow the guide across the sky.",
    150: "Red blossoms drift away from the guide.",
    151: "Colored orbs repeat in groups of three along the arc.",
    152: "Small lights follow the guide in formation.",
    153: "Two fine lines follow the guide like harp strings.",
    154: "Soft pen strokes taper along the guide’s path.",
    156: "Small arrows follow the guide like marks in a sketchbook.",
    157: "Thin circles of light expand and fade behind the guide.",
    158: "Twin strands trace the arch of a bridge.",
    169: "Amber droplets trace the arc of each hop.",
    463: "Teardrops fall behind the guide and splash at each landing.",
    682: "Translucent windows glow along the guide’s path.",
    683: "Golden shrine coins spin behind the guide.",
    959: "Flat cards float up from the guide’s path.",
    960: "Round speech bubbles swell and pop as the guide lands.",
}

# Keep the deliberately paired catalog entries distinct in the rendered geometry.
# Positive normal drift rises on a left-to-right hop. A spinning coin needs facets.
TRAIL_PAIRS = {
    169: ("dottedBeads", "disc", "D78124 A54B16 FFB845", dict(driftVerticalPx=0, waveAmplitudePx=0, driftSpeedPx=0)),
    463: ("stampTrail", "petal", "A64F1C 72341B E69138", dict(driftVerticalPx=-24, spinDeg=-80, landingBurst=True, usesParticlesLayer=True)),
    682: ("stampTrail", "square", "87FFF5 5CA8FF DBDFFF", dict(widthPx=7, opacity=.46, blur=1.4, spinDeg=0, taperTail=False)),
    683: ("stampTrail", "hexagon", "FFC838 ED9229 FFF5A3", dict(spinDeg=320, blur=.2, landingBurst=True)),
    959: ("stampTrail", "square", "F6E6BF FFA5A5 FFFBF0", dict(spinDeg=0, blur=0, driftVerticalPx=5, taperTail=False)),
    960: ("bubbleWake", "ring", "76E6FF F897E8 F9F4FF", dict(driftVerticalPx=14, tailScale=1.42, taperTail=True, landingBurst=True)),
}


def trail(item):
    group = item["theme_bucket"]
    detail = re.sub(r"^Differentiate from R[0-9]+: ", "", clean(item["differentiation_note"])).rstrip(".")
    description = clean(item["internal_description"]).rstrip(".")
    title = item["title"]
    text = " ".join((title, description, detail)).lower()
    seed = hashlib.sha256(item["code"].encode("ascii")).digest()

    def between(index, low, high):
        return round(low + (high - low) * seed[index] / 255, 2)

    style = choose(STYLE_RULES, text, GENRE_TRAILS[group])
    shape = TRAIL_STYLES[style][0]
    if shape is None:
        shape = choose(STAMP_RULES, text, "disc")
    hue = HUE.search(text)
    palette = choose(INKS, hue.group() if hue else text, GENRES[group][2])
    overrides = {}
    if item["num"] in TRAIL_PAIRS:
        style, shape, palette, overrides = TRAIL_PAIRS[item["num"]]
    if item["num"] in TRAIL_HELP:
        help_text = TRAIL_HELP[item["num"]]
    elif detail:
        help_text = "The guide leaves " + detail + "."
    elif description:
        help_text = "The guide leaves " + description[:1].lower() + description[1:] + "."
    else:
        action = TRAIL_STYLES[style][1]
        help_text = f"“{title}” " + action.format(shape=STAMP_NAMES.get(shape, shape + "s")) + "."

    loose = style in {"sparkleWake", "petalStream", "flameExhaust", "pixelBlocks", "shardScatter", "bubbleWake"}
    loose |= bool(pattern("dust rain snow crumb drop droplet drip tear ash soot particle powder confetti spore seed sand "
                          "fleck spray splash turf dirt pollen sweat debris spark petal shard").search(text))
    loose |= style == "stampTrail" and bool(pattern("flutter drift blossom flower butterfly moth feather leaf petal fallen").search(text))
    if style in {"petalStream", "shardScatter"} or pattern("fall fallen rain snow tear drip").search(text):
        drift = between(6, -16, -5)
    elif style in {"bubbleWake", "flameExhaust"} or pattern("steam smoke rise float").search(text):
        drift = between(6, 5, 14)
    else:
        drift = between(6, -2, 2)
    burst = style != "landingMarkers" and bool(pattern("burst hit impact blast spark splash pop crash").search(text))
    soft = pattern("mist smoke soft ghost cloud fog glow haze").search(text)
    wide = style in {"stampTrail", "petalStream", "bubbleWake", "shardScatter", "dottedBeads"}
    primary, secondary, accent = palette.split()
    tags = [words(style)]
    if style in {"stampTrail", "landingMarkers"}:
        tags.append(shape)
    if burst or overrides.get("landingBurst"):
        tags.append("landing burst")
    result = metadata(item, tags, help_text)
    result.update(renderStyle=style, stampShape=shape, primaryColorHex="#" + primary,
                  secondaryColorHex="#" + secondary, accentColorHex="#" + accent,
                  widthPx=between(0, 3.6, 6.4) if wide else between(0, 2.2, 4.3),
                  blur=between(1, 1.6, 3.2) if soft else between(1, .1, .95),
                  opacity=between(2, .5, .72) if soft else between(2, .76, .98),
                  density=(5 if wide else 6) + seed[3] % 4,
                  tailScale=between(4, 1.1, 1.48) if style == "bubbleWake" else between(4, .45, .88),
                  driftSpeedPx=between(5, 3, 12) if loose else between(5, 0, 2),
                  driftVerticalPx=drift,
                  waveAmplitudePx=between(7, 3, 8) if loose or style in {"sineWave", "lightningArc", "braidHelix"} else between(7, 1, 3),
                  waveCycles=between(8, 1, 3.5), spinDeg=between(9, -165, 165) if loose else between(9, -24, 24),
                  taperTail=style in {"inkBrush", "bubbleWake"} or seed[10] % 4 != 0,
                  landingBurst=burst, usesParticlesLayer=loose)
    result.update(overrides)
    return result


def trails(items):
    rows = sorted((i for i in items if i["slot"] == "R"), key=lambda i: i["num"])
    expected = [n for n in range(81, 1445) if n not in {434, 1061, 1130}]
    if [(i["num"], i["code"]) for i in rows] != [(n, f"R{n}") for n in expected]:
        raise ValueError("Missing, duplicated or unexpected trail codes")
    specs = [trail(row) for row in rows]
    if {t["renderStyle"] for t in specs} != TRAIL_STYLES.keys():
        raise ValueError("Incomplete trail style coverage")
    if {t["stampShape"] for t in specs if t["renderStyle"] in {"stampTrail", "landingMarkers"}} != STAMP_RULES.keys():
        raise ValueError("Incomplete trail stamp coverage")
    return "mls.mega.trails", "Trail Mega-Pack", "1,361 original CC0 Flash-style guide trails (R81–R1444).", specs


# Guide art is drawn at a nominal radius of 100. A contour is a flat list of x,y
# pairs. Compound paths allow e.g. both lenses to be repainted with one swatch.
def oval(x, y, w, h=None, sides=16):
    h = w if h is None else h
    return [v for i in range(sides) for v in
            (x + w * math.cos(math.tau * i / sides), y + h * math.sin(math.tau * i / sides))]


def box(x, y, w, h):
    return [x-w, y-h, x+w, y-h, x+w, y+h, x-w, y+h]


def star(x, y, r, tips=4, inset=.38):
    points = oval(0, 0, r, sides=2*tips)
    return [c + v * (1 if i // 2 % 2 == 0 else inset)
            for i, (c, v) in enumerate(zip([x, y] * (2*tips), points))]


def mirror(path):
    return [v if i % 2 else -v for i, v in enumerate(path)]


def pair(path):
    return path, mirror(path)


def band(x, y, w, h):
    # Opposite winding cuts out the centre, including on a transparent canvas.
    return oval(x, y, w, h), oval(x, y, 8-w, h-8)


def mix(a, b, share):
    return "".join(f"{round(int(a[i:i+2], 16)*(1-share) + int(b[i:i+2], 16)*share):02X}" for i in (0, 2, 4))


GUIDE_INKS = {
    "red": "EF3449", "crimson": "BD1640", "scarlet": "FA392A", "vermilion": "EB4523",
    "blue": "328DF7", "azure": "1DA8FA", "navy": "223B77", "cobalt": "2456D0", "cyan": "22E0F4",
    "gold": "FFC53B", "golden": "FFC53B", "silver": "BECFDF", "metal": "91A5BE", "iron": "77869E",
    "steel": "819AB8", "bronze": "C48247", "brass": "E6AC41", "copper": "D88055",
    "black": "222434", "obsidian": "29223D", "white": "F7F9FF", "ivory": "FFF2CB", "bone": "F8E5BD",
    "green": "49C568", "jade": "17BC95", "emerald": "18B57D", "teal": "1BB9AE", "lime": "B3E840",
    "purple": "9955DE", "violet": "8546DF", "lavender": "BAA0FA", "pink": "FE82B8",
    "orange": "FF8135", "amber": "F89A20", "yellow": "FFE04A", "brown": "98542D", "wooden": "BF804D",
    "bamboo": "D4AE53", "gray": "818798", "grey": "818798", "rainbow": "FF659B",
}

# Prefer the object noun over a modifier ("cat bell", "bell cat"). A less
# specific object can still inherit an earlier subject ("cat in a box").
SUBJECTS = {
    "scythe": "scythe",
    "hourglass": "hourglass",
    "lock": "lock padlock",
    "blade": "blade sword greatsword knife knives gunblade katana dagger lance arrow spear tooth cleaver saber longsword scabbard rapier halberd razor harpoon tanto weapon claw sheath dart hilt",
    "blaster": "gun blaster cannon revolver pistol rifle musket sidearm launcher magnum sniper",
    "shield": "shield emblem crest badge mark sigil seal plaque logo glyph rune guard patch clan",
    "eyewear": "goggles glasses sunglasses visor eyewear eyepatch",
    "crown": "crown tiara circlet",
    "hat": "fedora pompadour ponytail curls hat cap beret hood bandanna bandana headband wig topknot hairpiece veil clip",
    "mask": "mask faceplate balaclava skull",
    "helmet": "helmet helm armor",
    "orb": "yo pill drops grape button pebble sphere marble orb ball planet bubble core balloon pearl egg slime capsule globe",
    "radar": "radar clock watch wristwatch compass dial",
    "halo": "halo loop",
    "moon": "moon crescent",
    "star": "star spark firework comet",
    "animal": "turtle snake mummy yokai bee tanuki spider moth puffball animal wolf cat housecat kitten kitty dog puppy pup fox squirrel hamster rabbit bunny cub goat panda bear horse racehorse boar pig piglet dinosaur dino triceratops lion hound tiger dragon reindeer cow alpaca raccoon monster demon pet beast plush teddy familiar mascot puppet pal spirit ghost friend creature fairy buddy imp microbe frog bug beetle monkey lizard unicorn hatchling serval ears tail head jaguar gorilla walrus snail mouse",
    "fish": "fish goldfish shark squid crab whale dolphin",
    "bird": "bird duck goose penguin crow rooster auk falcon",
    "bowl": "mortar ladle bowl pan plate pot dish lunch dinner curry rice porridge sushi soup skillet stew breakfast ramen gyoza bento tray toppings",
    "treat": "lollipop dango slice potato cob chips watermelon cake cupcake apple bread tomato candy pie bun puff dessert pastry snack fruit sweet loaf tart mushroom jelly doughnut sandwich pizza sandwich banana seed bar chocolate plum pumpkin potatoes cabbage nut acorn",
    "drink": "drink cup coffee tea mug glass beer soda juice cocktail milk water",
    "bottle": "thermos tin bottle jar potion flask vial elixir canister can shaker poison ink sanitizer",
    "book": "grimoire manga book notebook diary binder tome paperback journal playbook volume magazine",
    "scroll": "scroll talisman contract parchment tapestry",
    "card": "bookmark forgery notice resume card sign tag letter paper ticket pass note page fortune deck file poster photo envelope license sticker slip score nametag stamp signboard",
    "bell": "bell",
    "whistle": "cigarette kiseru whistle horn trumpet euphonium saxophone harmonica pipe",
    "strings": "lute guitar cello biwa violin bass harp koto banjo",
    "headphones": "earphones headphones headset",
    "speaker": "speaker amp drum mic microphone mixer theremin radio cassette resonator bagpipes",
    "key": "key keychain",
    "light": "lamp lantern light flashlight bulb candle lighter torch",
    "camera": "mirror camera lens telescope projector finder",
    "device": "recorder installer gadget usb tape phone tablet laptop handheld computer terminal tv display screen console game calculator device panel remote app controller machine typewriter",
    "ribbon": "ribbon tie bow scarf belt neckerchief strap flag banner braid cord",
    "clothing": "carpet cushion bed clothes dress uniform hoodie coat suit shirt jersey cloak shawl cape vest jacket apron parka costume skirt blanket overalls tracksuit bib tee",
    "glove": "hand glove mitt fist gauntlet mitten thumb knuckles palm bracer",
    "jewel": "heart moonstone scale stud plectrum gem pendant necklace charm amulet earring stone jewel brooch relic shard prism crystal pin clasp ornament medal diamond",
    "ring": "tire magnet torque ring armband band bracelet bangle collar choker cuff armlet horseshoe",
    "flower": "bellflower lily flower bloom rose blossom bouquet lotus clover",
    "feather": "root broom pinwheel wing feather leaf branch quill wheat leek sprout petal",
    "flame": "fire flame blaze burning",
    "snow": "snow snowflake frost ice",
    "pen": "rod bat club crop clothespin swab stake skewer comb pen pencil brush nib needle baton staff wand stick cane pointer syringe",
    "rod": "pole fishing",
    "fan": "fan umbrella parasol",
    "hammer": "hammer sledgehammer gavel axe tool wrench",
    "doll": "king chef pierrot samurai doll figure figurine statue idol girl boy child baby puppet",
    "die": "dice die cube block puzzle eraser",
    "robot": "cockpit robot bot mecha mech droid unit android ai",
    "vehicle": "car racer bike bicycle racer taxi coupe rover moped motorcycle cart train tank track locomotive sidecar skateboard hoverboard",
    "flight": "jetpack missile plane seaplane glider fighter jet rocket starship ship boat rowboat warship craft shuttle pod flyer",
    "gear": "coin token disk reel top shell fossil gear cog wheel sprocket",
    "arm": "limb arm prosthetic leg shoulder knee",
    "case": "bucket desk birdcage stapler coffin bag purse box chest backpack case pack suitcase satchel pouch toolbox tote randoseru basket sack trunk gift",
    "shoe": "slippers shoe skate boot sneaker sandal cleat",
    "eye": "eye iris grin mouth",
    "house": "house home hut tent room café castle roof tower village booth",
}
NOUN = {word: family for family, nouns in SUBJECTS.items() for word in nouns.split()}
PREFERRED = {187: "halo", 188: "moon", 189: "radar", 191: "doll", 192: "die", 193: "feather",
             199: "eyewear", 239: "eyewear", 274: "rod", 516: "arm", 675: "arm", 729: "flame", 914: "rod"}
PAIR_HELP = {
    199: "Round aviator lenses sit in a thick leather strap.",
    239: "Low racing lenses taper into a split blue swim strap.",
    274: "A red bobber hangs from a jointed bamboo pole.",
    914: "A silk bow and a gold finial dress a royal fishing rod.",
    516: "Dark metal plates lock around a luminous wrist hinge.",
    675: "Carved wooden fingers pivot on round brass joints.",
}


def guide_subject(item, tokens):
    if item["num"] in PREFERRED:
        return PREFERRED[item["num"]]
    # Keep a trailing owner or setting from replacing the subject of the title.
    for i, word in enumerate(tokens):
        if word in {"of", "with", "from", "for", "on"} and any(t in NOUN for t in tokens[:i]):
            tokens = tokens[:i]
            break
    for word in reversed(tokens):
        for form in (word, word.removesuffix("s"), word.removesuffix("es")):
            if form in NOUN:
                return NOUN[form]
    return {"Animals & Cute": "animal", "Mecha & Sci-Fi": "device", "Food & Cozy": "treat",
            "Nature & Weather": "feather", "Music & Stage": "speaker", "Gaming & Retro": "die",
            "Horror & Supernatural": "mask", "Magical & Fantasy": "jewel",
            "Festival & Old Japan": "fan", "Action & Battle": "shield"}.get(item["theme_bucket"], "doll")


NIGHT, ICE, GOLD = "222239", "F8FCFF", "FFD464"


class GuideArt:
    def __init__(self, item):
        self.number = item["num"]
        self.tokens = re.findall(r"[a-z]+", item["title"].lower())
        self.kind = guide_subject(item, self.tokens)
        self.layers = []
        self.seed = hashlib.sha256(item["code"].encode("ascii")).digest()
        palette = GENRES[item["theme_bucket"]][2].split()
        hues = [GUIDE_INKS[t] for t in self.tokens if t in GUIDE_INKS]
        self.body = hues[0] if hues else palette[self.seed[0] % 3]
        self.trim = hues[1] if len(hues) > 1 else palette[(self.seed[0]+1) % 3]
        if self.trim == self.body:
            self.trim = GOLD
        self.shade = mix(self.body, NIGHT, .49)
        self.shine = mix(self.body, ICE, .6)

    def add(self, label, color, *paths, opacity=1):
        self.layers.append((label, color, paths, opacity))

    def finish(self):
        # Keep outlines crisp in a 24 pt swatch. Vary proportions, including
        # those of the inner details, before fitting the common drawing box.
        sx = .88 + self.seed[2] / 1024
        points = [path for _, _, paths, _ in self.layers for path in paths]
        xs = [x*sx for p in points for x in p[::2]]
        ys = [y for p in points for y in p[1::2]]
        cx, cy = (max(xs)+min(xs))/2, (max(ys)+min(ys))/2
        scale = 196 / max(max(xs)-min(xs), max(ys)-min(ys))
        layers = []
        for label, color, paths, opacity in self.layers:
            contours = []
            for path in paths:
                coords = [(round((x*sx-cx)*scale), round((y-cy)*scale)) for x, y in zip(path[::2], path[1::2])]
                if len(path) % 2 or len(set(coords)) < 3 or any(a == b for a, b in zip(coords, coords[1:]+coords[:1])):
                    raise ValueError(f"G{self.number} degenerate contour in {label}")
                xy = [f"{x} {y}" for x, y in coords]
                contours.append(f"m {xy[0]} l " + " ".join(xy[1:]))
            if not (0 < len(label) <= 40 and re.fullmatch("[0-9A-F]{6}", color) and .2 <= opacity <= 1):
                raise ValueError(f"G{self.number} invalid layer {label}")
            layers.append(dict(partLabel=label, colorHex="#" + color, drawing=" ".join(contours), opacity=opacity))
        if not 3 <= len(layers) <= 12 or sum(map(len, points)) > 800 or len(set(x["partLabel"] for x in layers)) != len(layers):
            raise ValueError(f"G{self.number} invalid vector budget or parts")
        return layers

    def draw(self):
        k, n, add = self.kind, self.number, self.add
        body, trim, dark, light = self.body, self.trim, self.shade, self.shine
        a, b = self.seed[3] % 14, self.seed[4] % 10
        if k == "eyewear":
            swim = n == 239 or "swim" in self.tokens
            if "eyepatch" in self.tokens:
                add("Strap", dark, [-99,23, 97,-77, 99,-61, -96,39])
                add("Patch", body, [-68,-40, 58,-40, 62,25, 31,61, -16,63, -54,37])
                add("Binding", light, box(-4,-28,58,6))
            elif swim:
                add("Split strap", "2169CB", *pair([52,-16, 102,-30, 102,-21, 63,0, 102,17, 102,26, 52,13]))
                add("Nose bridge", "115392", [-24,-6, 0,-15, 24,-6, 24,9, 0,0, -24,9])
                add("Silicone seals", "56EDFC", *pair([6,-11, 40,-30, 85,-22, 70,16, 28,29, 8,15]))
                add("Racing lenses", "253983", *pair([15,-7, 43,-22, 74,-16, 62,10, 30,21, 15,10]))
                add("Water glint", ICE, *pair([23,-6, 45,-16, 55,-14, 25,3]))
            else:
                aviator = n == 199
                rx, ry = (44, 45) if aviator else (42, 22+a)
                add("Leather strap" if aviator else "Frame", "733D29" if aviator else dark, box(0,0,104,24 if aviator else 9))
                add("Bridge", GOLD if aviator else trim, box(0,-3,25,9))
                add("Rims", "DF9F56" if aviator else body, *pair(oval(48,0,rx,ry)))
                add("Lenses", "244468" if aviator else NIGHT, *pair(oval(48,0,rx-9,ry-9)))
                add("Reflection", "85DFF5" if aviator else light, *pair([25,-3, 40,-ry+12, 62,-ry+15, 32,11]))
        elif k == "rod":
            royal = n == 914
            add("Line", ICE, [58,-79, 64,-79, 64,44, 58,44])
            if royal:
                add("Gilded shaft", GOLD, [-94,80, -54,-19, 8,-73, 73,-86, 65,-72, 13,-59, -41,-10, -73,86])
                add("Finial", "F366A4", star(62,-81,20))
                add("Silk tails", "AB2963", [-49,-9, -25,40, -47,29, -63,55, -60,-9])
                add("Royal bow", "FD7EAC", [-47,-12, -91,-42, -87,3, -47,0, -9,11, -3,-34])
                add("Knot", GOLD, oval(-47,-8,12))
            else:
                add("Bamboo", "D9AD5C", [-90,77, -18,-62, 63,-86, 66,-77, -6,-50, -68,89])
                add("Nodes", "867439", *[box(-68+i*25,59-i*49,14,5) for i in range(3)])
                add("Grip", "7D4227", [-96,76, -74,32, -51,43, -72,91])
            add("Float", "FC4C50" if not royal else "AB66E7", oval(61,44,16,22))
            add("Waterline", ICE, box(61,44,16,5))
        elif k == "arm":
            wood = n == 675 or "wooden" in self.tokens
            if wood:
                add("Carved forearm", "B76530", [-86,75, -69,11, -15,-28, 20,1, -9,69, -56,92])
                add("Wood grain", "F8BB70", [-70,65, -54,19, -18,-12, -39,28, -46,58])
                add("Jointed fingers", "E99C56", *[oval(9+24*i,-56,11,31-i*4) for i in range(4)])
                add("Palm", "A9572A", oval(39,-25,46,32))
                add("Hinge", GOLD, oval(1,-4,23), oval(48,-27,12))
                add("Pins", "673828", oval(1,-4,10), oval(48,-27,5))
            else:
                add("Arm plates", body, [-97,57, -54,-11, -4,-39, 36,2, 8,56, -57,96])
                add("Bevel", "64718E", [-97,57, -54,-11, -4,-39, -22,-10, -72,70])
                add("Gauntlet", dark, [-9,-25, 2,-75, 56,-94, 96,-56, 77,-9, 23,7])
                add("Knuckles", "8A99AB", *[box(15+i*21,-59-i*3,8,17) for i in range(4)])
                add("Wrist hinge", "47F3EB" if n == 516 else trim, oval(7,-9,20,20,8))
                add("Axle", NIGHT, oval(7,-9,10,10,8))
                add("Inlay", light, [-69,47, -35,1, -43,42])
        elif k == "halo":
            add("Wire", "A4BCD6", [-38,72, -21,63, -44,-8, -36,-8, -11,66, -35,83],
                [38,72, 21,63, 44,-8, 36,-8, 11,66, 35,83])
            add("Lower rim", "CD8338", *band(0,-20,95,42))
            add("Halo", "FFE676" if n == 187 else body, *band(0,-31,96,43))
            add("Glimmer", ICE, star(64,-60,21))
        elif k == "moon":
            add("Moon", "FFE073" if n == 188 else body, oval(0,0,91))
            add("Craters", "F3B043", oval(-51,-48,18), oval(53,-34,12), oval(29,-65,8))
            add("Eyes", NIGHT, [-59,-12, -12,-2, -21,10, -40,7], [14,-7, 46,-30, 37,-4, 22,3])
            add("Grin", NIGHT, [-73,12, -25,29, 22,23, 71,-5, 48,45, 9,66, -36,58])
            add("Teeth", ICE, [-48,29, 0,37, 53,14, 30,42, -10,54, -34,45])
        elif k in ("radar", "gear", "ring", "orb", "eye", "star", "snow", "flower"):
            self.round_art(a, b)
        elif k in ("animal", "fish", "bird", "doll", "robot", "helmet", "hat", "mask", "crown"):
            self.faces(a, b)
        else:
            self.objects(a, b)
        self.decorate()
        return self.finish()

    def round_art(self, a, b):
        k, add = self.kind, self.add
        body, trim, dark, light = self.body, self.trim, self.shade, self.shine
        if k == "radar":
            radar = "radar" in self.tokens
            add("Bezel", body, oval(0,0,95))
            add("Dial", NIGHT, oval(0,0,79))
            add("Markers", light, box(0,-62,5,10), box(0,62,5,10), *pair(box(62,0,10,5)))
            if radar:
                add("Range", "29B985", *band(0,0,45,45))
                add("Sweep", "64FFB1", [0,0, 18,-72, 51,-54, 69,-27], opacity=.75)
                add("Signals", GOLD, oval(32,-36,12), oval(-39,24,8))
            else:
                add("Hands", ICE, [-6,6, -36,-24-a, -28,-32-a, 0,-8, 43,-53+b, 51,-45+b, 5,6])
                add("Pivot", trim, oval(0,0,12))
        elif k == "gear":
            add("Teeth", dark, star(0,0,98,8+b%4,.74))
            add("Rim", body, oval(0,0,73))
            add("Spokes", NIGHT, *pair(oval(45,0,16)), *pair(oval(23,39,16)), *pair(oval(23,-39,16)))
            add("Hub", trim, oval(0,0,27,27,8))
            add("Axle", dark, oval(0,0,12,12,8))
        elif k == "ring":
            add("Band", dark, *band(0,9,80,69))
            add("Metal", body, *band(0,0,82,69))
            add("Setting", light, [-44,-67, 0,-96, 44,-67, 0,-29])
            add("Stone", trim, [0,-89, 30,-67, 0,-40, -25,-65])
            add("Facet", ICE, [-23,-66, 0,-88, -4,-65])
        elif k == "orb":
            add("Edge", dark, oval(0,0,92))
            add("Sphere", body, oval(-5,-7,83))
            add("Refraction", light, oval(-25,-29,43,36), opacity=.64)
            if "ball" in self.tokens:
                add("Panels", dark, oval(0,0,29,29,6), *pair(oval(62,28,16,20,6)), oval(0,-68,19,14,6))
            elif "planet" in self.tokens:
                add("Orbit", trim, [-118,38, -70,4, -86,31, 6,11, 110,-42, 76,-5, -28,37, -99,51])
            else:
                add("Core", trim, star(15,14,36+b,4+a%4))
            add("Specular", ICE, oval(-41,-47,17,12), oval(-11,-59,7))
        elif k == "eye":
            add("Eyelid", dark, [-104,0, -44,-51, 14,-66, 55,-48, 104,1, 39,53, -27,55, -70,32])
            add("White", ICE, [-85,0, -32,-40, 20,-47, 81,2, 25,39, -36,34])
            add("Iris", body, oval(a-6,-1,40))
            add("Pupil", NIGHT, oval(a-6,-1,14+b,28))
            add("Catchlight", ICE, oval(-9,-14,11))
        elif k == "flower":
            count = 5+b%4
            petals = [(53*math.cos(i*math.tau/count), 53*math.sin(i*math.tau/count)) for i in range(count)]
            add("Petals", body, *[oval(x,y,37,37,12) for x,y in petals])
            add("Inner bloom", dark, star(0,0,64,count,.52))
            add("Pollen", GOLD, oval(0,0,29+a))
            add("Dew", ICE, oval(-13,-14,9))
        elif k == "snow":
            add("Ice arms", body, star(0,0,99,6,.19))
            add("Frost", light, star(0,0,68,6,.5))
            add("Centre", trim, oval(0,0,30,30,6))
            add("Spark", ICE, star(0,0,21))
        else:
            tips = 5+a%4
            add("Points", dark, star(0,0,99,tips,.57))
            add("Star", body, star(0,-4,84,tips,.53))
            add("Heart", trim, star(0,-5,51,tips,.68))
            add("Flare", ICE, star(-9,-18,27))

    def faces(self, a, b):
        k, add = self.kind, self.add
        body, trim, dark, light = self.body, self.trim, self.shade, self.shine
        if k == "fish":
            add("Tail", trim, [-44,0, -104,-58, -87,0, -104,54])
            add("Dorsal fin", dark, [-40,-24, -10,-77-a, 26,-37])
            add("Scales", body, oval(17,0,81,47+b))
            add("Fin", dark, [-1,3, -40,-9, -21,29])
            add("Belly", light, [-48,25, 21,33, 80,23, 38,44, -3,45])
            add("Eye", NIGHT, oval(58,-9,12))
            add("Glint", ICE, oval(62,-13,5))
        elif k == "crown":
            add("Tines", body, [-95,-58, -45,-14, 0,-90, 45,-14, 95,-58, 70,51, -70,51])
            add("Band", dark, box(0,48,78,15))
            add("Filigree", light, box(0,43,79,5), *pair(oval(95,-58,10)))
            add("Jewel", trim, [0,-40, 23,0, 0,26, -23,0])
        elif k == "hat":
            if "witch" in self.tokens or "pointed" in self.tokens:
                add("Peak", body, [-67,28, -13,-82, 63,-99, 14,-63, 66,29])
            else:
                add("Crown", body, [-67,28, -60,-44-a, -30,-67, 35,-63, 64,-41, 72,28])
            add("Ribbon", dark, box(1,10,66,14))
            add("Brim", trim, oval(0,34,102,18+b))
            add("Pin", GOLD, star(29,10,22,5,.6))
        elif k in ("helmet", "robot"):
            if k == "robot":
                add("Antenna", dark, box(a,-66,6,28), *pair(box(83,4,15,31)))
                add("Signal", trim, oval(a,-91,13))
                add("Housing", body, box(0,4,79,65))
            else:
                add("Shell", body, [-83,42, -83,-41, -43,-89, 42,-89, 83,-41, 83,42, 29,85, -29,85])
                add("Crest", trim, [-24,-89, 24,-89, 8,-30, -8,-30])
            add("Visor", NIGHT, [-68,-28, 68,-28, 52,20, -52,20])
            add("Optics", "69FFF5", *pair([10,-2, 57,-18, 45,4, 12,10]))
            add("Vents", dark, *[box(i*18,44,5,11) for i in (-1,0,1)])
        elif k == "mask":
            add("Lacquer", body, [-94,-84, -43,-57, 0,-70, 43,-57, 94,-84, 71,33, 31,79, 0,91, -31,79, -71,33])
            add("Cheeks", dark, *pair([25,29, 73,6, 57,42, 20,63]))
            add("Eyes", NIGHT, *pair([12,-4, 73,-37, 52,1, 18,13]))
            add("Brow", trim, [0,-54, 18,-31, 0,-8, -18,-31])
            add("Mouth", NIGHT, [-24,52, 0,42, 24,52, 0,67])
        elif k == "doll":
            add("Tunic", body, [-43,8, 44,8, 79,66, 47,60, 54,96, -54,96, -47,60, -79,66])
            add("Hair", dark, oval(0,-31,71,62))
            add("Face", "FFDCB9", oval(0,-21,54,47))
            add("Fringe", dark, [-57,-35, -22,-73, 47,-65, 60,-28, 19,-42, 1,-25, -16,-42])
            add("Eyes", NIGHT, *pair(oval(22,-15,7,12)))
            add("Sash", trim, box(0,60,46,9))
            add("Button", GOLD, oval(0,37,8))
        else:
            bird = k == "bird"
            if not bird:
                if {"bear","panda","teddy","hamster","monkey","pig","piglet","mouse"} & set(self.tokens):
                    ears = oval(60,-51,32+a)
                elif {"bunny","rabbit","hare"} & set(self.tokens):
                    ears = oval(35,-69,24,75)
                elif {"dog","puppy","hound","pup"} & set(self.tokens):
                    ears = oval(75,-5,28,66)
                else:
                    ears = [18,-44, 77,-92-a, 72,6]
                add("Ears", dark, *pair(ears))
                add("Inner ears", trim, *pair([.81*x if i%2 else .91*x for i,x in enumerate(ears)]))
            else:
                add("Tuft", trim, [-27,-46, -36,-100, 0,-79, 31,-95, 13,-43])
            add("Head", body, oval(0,7,82,66+b))
            add("Muzzle" if not bird else "Bib", light, oval(0,33,47,32))
            add("Eyes", NIGHT, *pair(oval(31+a,-3,10,14)))
            add("Catchlights", ICE, *pair(oval(28+a,-8,4)))
            if bird:
                add("Beak", "FF993C", [-31,21, 0,12, 31,21, 0,46])
            else:
                add("Nose", dark, [-16,20, 16,20, 0,37])
                add("Smile", NIGHT, [-24,39, 0,44, 24,39, 10,52, -10,52])

    def objects(self, a, b):
        k, add = self.kind, self.add
        body, trim, dark, light = self.body, self.trim, self.shade, self.shine
        words = set(self.tokens)
        if k == "blade" and words & {"spear", "lance", "arrow", "harpoon", "dart"}:
            add("Shaft", dark, [-90,78, 34,-47, 49,-32, -75,93])
            add("Point", body, [-8,-49, 92,-95, 49,5, 33,-31])
            add("Edge", light, [92,-95, 49,5, 33,-31])
            add("Binding", trim, [1,-36, 36,-1, 22,12, -12,-22])
            add("Fletching", body, [-91,97, -96,50, -58,12, -54,57, -12,62, -49,98])
        elif k == "blade" and words & {"claws", "claw", "tooth"}:
            add("Knuckle", dark, [-94,44, -23,96, 42,37, -39,-12])
            add("Talons", body, *[[x-20,y+39, x-11,y-22, x+28,y-55, x+10,y-12, x+7,y+45]
                                 for x,y in [(-49,-34),(0,-17),(46,3)]])
            add("Rivets", trim, *[oval(-55+i*32,33+i*16,9) for i in range(3)])
        elif k == "blade":
            if "halberd" in self.tokens:
                add("Axe head", trim, [-29,-72, 40,-72, 81,-33, 90,29, 56,2, 22,-12, 3,-48])
            add("Grip", dark, [-99,79, -40,20, -20,40, -78,99])
            add("Blade", body, [-53,20, 50,-73, 98,-98, 69,-36, -18,50])
            add("Edge", ICE, [-36,31, 98,-98, 69,-36, -18,50], opacity=.67)
            add("Guard", trim, [-82,0, -67,-14, 10,64, -5,78])
            add("Rivet", GOLD, oval(-36,32,12,12,8))
        elif k == "blaster":
            add("Grip", dark, [-68,0, -12,0, -34,80, -89,80])
            add("Barrel", body, [-93,-46, -70,-66, 96,-66, 96,-10, -20,-10, -30,11, -90,11])
            add("Muzzle", dark, box(81,-37,10,33))
            add("Sight", trim, box(-41,-72,15,8))
            add("Rail", light, box(-5,-40,51+a,6))
        elif k == "shield":
            add("Border", trim, [-88,-59, 0,-91, 88,-59, 69,41, 0,98, -69,41])
            add("Shield", body, [-73,-49, 0,-75, 73,-49, 55,33, 0,79, -55,33])
            add("Shadow", dark, [0,-75, 73,-49, 55,33, 0,79])
            add("Insignia", light, star(0,-6,52,4+b%4,.51))
            add("Stud", trim, oval(0,-6,12,12,6))
        elif k in ("book", "card", "scroll"):
            if k == "book":
                add("Cover", body, box(0,0,74,92))
                add("Pages", ICE, box(8,77,66,8))
                add("Spine", dark, box(-57,-2,10,90))
                add("Bookmark", trim, [23,72, 46,72, 46,107, 34,95, 23,107])
            elif k == "scroll":
                add("Paper", light, box(0,0,56,87))
                add("Rollers", dark, box(0,-84,80,13), box(0,84,80,13))
                add("Bindings", body, box(0,-84,59,13), box(0,84,59,13))
            else:
                add("Border", dark, box(0,0,66,92))
                add("Card", body, box(0,0,58,84))
                add("Top stripe", light, box(0,-68,50,6))
            add("Seal", trim, star(6,-16,41,4+b%5,.72))
            add("Lettering", NIGHT, box(6,37,35+a,4), box(0,51,28,4))
        elif k == "bowl":
            add("Foot", dark, box(0,66,43,9))
            add("Bowl", body, [-95,-11, 95,-11, 73,37, 43,63, -43,63, -73,37])
            add("Rim", dark, oval(0,-10,97,27))
            add("Filling", "FFF2D7", oval(0,-22,82,29))
            add("Garnish", "62B769", *[oval(-51+i*41,-25+i*3,15,9,8) for i in range(3)])
            add("Topping", "FF9E3D", oval(7,-39,24,19))
            add("Stripe", trim, [-91,6, -51,23, 51,23, 91,6, 82,24, 47,39, -47,39, -82,24])
        elif k == "treat" and words & {"doughnut", "ring", "baumkuchen"}:
            add("Dough", "C6773B", oval(0,0,94), oval(0,0,-31,31))
            add("Frosting", body, oval(0,-7,89,84), oval(0,0,-36,36))
            add("Sugar", ICE, box(-45,-39,13,5), box(8,60,12,5), box(54,-29,5,10))
            add("Sprinkles", trim, oval(-48,27,10), oval(8,-63,9), oval(49,29,11))
        elif k == "treat" and words & {"apple", "tomato", "pumpkin", "fruit", "cabbage", "acorn", "seed"}:
            add("Skin", body, oval(0,16,88,77))
            add("Shading", dark, [-72,54, 3,73, 71,46, 36,84, -16,91])
            add("Stem", "88552F", [-9,-38, -20,-91, -3,-95, 6,-45])
            add("Leaf", "63C762", [0,-53, 29,-88, 76,-90, 49,-54])
            add("Shine", ICE, oval(-47,-12,13,18))
        elif k == "treat" and words & {"bread", "bun", "loaf", "puff", "sandwich", "pie"}:
            add("Crust", "B66732", [-95,2, -74,-44, -29,-62, 36,-62, 79,-43, 97,5, 66,58, -65,58])
            add("Top", body, oval(0,-10,93,54))
            add("Scoring", light, *[[x,-50, x+17,-50, x-1,-4, x-20,-4] for x in (-39,0,39)])
            add("Filling", trim, box(0,25,81,7))
        elif k == "treat":
            add("Wrapper", dark, [-83,-4, 83,-4, 57,70, -56,70])
            add("Pleats", trim, *[box(i*22,34,6,31) for i in range(-2,3)])
            add("Top", body, oval(0,-17,93,49+b))
            add("Icing", light, [-83,-30, -57,-51, -22,-26, 18,-53, 47,-29, 79,-40, 59,-5, 18,-22, -17,-3, -54,-24])
            add("Cherry", "EF4563", oval(a,-65,19))
        elif k == "drink":
            add("Handle", dark, *band(55,0,44,46))
            add("Cup", body, [-86,-49, 59,-49, 49,56, 25,79, -46,79, -73,55])
            add("Lip", light, oval(-14,-47,74,22))
            add("Drink", "8C4C34", oval(-14,-46,62,15))
            add("Pattern", trim, star(-14,22,35,5))
        elif k == "bottle":
            add("Glass", light, [-30,-79, 30,-79, 30,-37, 67,-9, 67,72, 49,90, -49,90, -67,72, -67,-9, -30,-37])
            add("Cap", dark, box(0,-80,37,14))
            add("Liquid", body, [-57,-4, -26,7, 26,-7, 57,1, 57,68, 44,80, -44,80, -57,68])
            add("Label", trim, oval(0,42,31,31,8))
            add("Highlight", ICE, box(-41,23,6,26), oval(30,21,6))
        elif k == "bell":
            add("Loop", trim, *band(0,-72,24,24))
            add("Clapper", dark, oval(0,61,27))
            add("Bell", body, [-86,55, -59,17, -50,-40, -25,-62, 25,-62, 50,-40, 59,17, 86,55])
            add("Lip", trim, box(0,52,88,11))
            add("Shine", light, [-40,10, -33,-33, -15,-45, -23,10])
        elif k == "whistle" and words & {"horn", "horns", "trumpet", "euphonium", "saxophone"}:
            add("Tube", dark, [-95,-21, -29,-20, 25,-33, 25,33, -21,12, -95,1])
            add("Flare", body, [-5,-27, 83,-79, 83,79, -5,21])
            add("Bell", light, oval(81,0,16,79))
            add("Opening", dark, oval(81,0,9,58))
            add("Mouthpiece", trim, box(-92,-9,8,21))
        elif k == "whistle":
            add("Mouthpiece", dark, box(-54,-22,48,22))
            add("Lip", trim, box(-95,-22,7,25))
            add("Chamber", body, oval(29,0,64,60))
            add("Hole", NIGHT, oval(29,0,30,29))
            add("Ridge", light, [0,-37, 26,-51, 57,-39, 23,-34])
        elif k == "strings":
            add("Body", body, oval(-39,40,57,54), oval(-4,3,42,42))
            add("Sound hole", dark, oval(-23,25,25))
            add("Neck", "8A4F3A", [-20,3, 67,-84, 84,-67, -3,20])
            add("Headstock", trim, [43,-70, 75,-102, 102,-75, 70,-43])
            add("Bridge", dark, [-76,39, -65,29, -28,66, -38,76])
            add("Strings", ICE, [-54,47, 76,-83, 83,-76, -47,54])
        elif k == "headphones":
            add("Band", dark, [-95,27, -90,-40, -61,-79, -21,-92, 21,-92, 61,-79, 90,-40, 95,27,
                               73,27, 68,-29, 48,-57, 16,-69, -16,-69, -48,-57, -68,-29, -73,27])
            add("Cups", body, *pair(oval(74,34,31,48)))
            add("Pads", NIGHT, *pair(box(51,35,12,48)))
            add("Accents", trim, *pair(oval(82,32,11,23)))
        elif k == "speaker":
            add("Cabinet", dark, box(0,0,70,96))
            add("Cone", body, oval(0,25,59))
            add("Driver", NIGHT, oval(0,25,43))
            add("Centre", trim, oval(0,25,21))
            add("Lights", light, *[box(i*21,-61,7,8+b) for i in range(-2,3)])
        elif k == "key":
            add("Shaft", body, [-78,53, 26,-51, 49,-28, -55,76])
            add("Teeth", dark, [-78,53, -40,91, -26,77, -42,61, -29,48, -10,64, 5,49, -34,10])
            add("Bow", trim, *band(42,-42,51,51), *band(42,-42,43,43))
            add("Shine", ICE, star(63,-78,17))
        elif k == "light":
            add("Handle", dark, *band(0,-60,38,39))
            add("Top", body, [-72,-35, -41,-69, 41,-69, 72,-35])
            add("Frame", dark, [-65,-37, 65,-37, 48,67, -48,67])
            add("Glass", GOLD, [-46,-26, 46,-26, 33,56, -33,56])
            add("Flame", ICE, [0,45, -22,21, 7,-20, 4,8, 21,21])
            add("Base", body, box(0,76,61,15))
        elif k == "camera":
            add("Housing", dark, box(0,5,96,64), box(-15,-63,39,16))
            add("Body", body, box(0,14,96,39))
            add("Rim", light, oval(13,7,52))
            add("Lens", NIGHT, oval(13,7,41))
            add("Glass", trim, oval(13,7,26))
            add("Flash", ICE, box(-67,-36,15,9), oval(4,-3,9))
        elif k == "device":
            w, h = (57,96) if {"phone","tablet","app"} & set(self.tokens) else (94,69)
            add("Housing", body, box(0,0,w,h))
            add("Screen", NIGHT, box(0,-10,w-12,h-23))
            add("Display", trim, box(-11,-17,w-30,h-41))
            add("Reflection", ICE, [-w+20,-h+21, -w+44,-h+21, -w+20,-h+48])
            add("Controls", dark, *pair(oval(w-20,h-16,9,9,8)), box(0,h-16,18,6))
        else:
            self.accessories(a, b)

    def accessories(self, a, b):
        k, add = self.kind, self.add
        body, trim, dark, light = self.body, self.trim, self.shade, self.shine
        if k == "ribbon":
            if {"flag","banner"} & set(self.tokens):
                add("Pole", dark, box(-76,0,7,94))
                add("Cloth", body, [-71,-76, 92,-76, 59,-23, 92,34, -71,34])
                add("Crest", trim, star(0,-21,40,5))
                add("Finial", GOLD, oval(-76,-92,12))
            else:
                add("Tails", dark, *pair([4,0, 38,0, 67,91, 28,68, 17,86]))
                add("Loops", body, *pair([0,-12, 74,-61, 91,-42, 84,37, 64,45, 0,14]))
                add("Pleats", light, *pair([13,-8, 66,-29, 52,-7, 20,3]))
                add("Knot", trim, oval(0,0,25,26,8))
        elif k == "clothing":
            add("Fabric", body, [-31,-91, -90,-48, -67,1, -46,-12, -68,90, 68,90, 46,-12, 67,1, 90,-48, 31,-91])
            add("Collar", dark, [-31,-91, 31,-91, 0,-42])
            add("Lapel", light, *pair([0,-42, 30,-91, 46,-57, 26,-62, 0,-28]))
            add("Hem", trim, box(0,74,65,7))
            add("Buttons", GOLD, *[oval(0,i*25-14,6,6,8) for i in range(3)])
        elif k == "glove":
            add("Fingers", body, *[box(-58+32*i,-28,14,45+10*(i%3)) for i in range(4)])
            add("Palm", body, [-72,-21, 54,-21, 54,0, 84,-30, 95,-3, 42,64, -45,64, -72,31])
            add("Cuff", dark, box(-1,71,55,20))
            add("Seam", light, box(0,61,53,6))
            add("Patch", trim, star(0,9,32,5,.59))
        elif k == "jewel":
            add("Setting", dark, [0,-98, 76,-22, 55,54, 0,98, -55,54, -76,-22])
            add("Gem", body, [0,-83, 62,-18, 44,47, 0,82, -44,47, -62,-18])
            add("Facet", light, [0,-83, -62,-18, -24,-8, 0,82])
            add("Cut", trim, [0,-83, 62,-18, 18,-10])
            add("Glint", ICE, star(-20,-27,23+b))
        elif k == "feather":
            add("Vane", body, [-61,64, -71,-9, -22,-62, 86,-91, 75,-31, 39,-15, 66,-13, 14,42, -9,37, -4,54])
            add("Barbs", dark, [-52,54, 67,-72, 39,-15, 66,-13, 14,42, -9,37, -4,54])
            add("Quill", trim, [-92,86, 55,-54, -75,94])
            add("Vein", light, [-49,14, -47,-20, -8,-52])
        elif k == "flame":
            add("Lantern frame", dark, box(0,90,91,9), box(0,-98,91,8), *pair(box(84,-4,7,96)))
            add("Fire", body, [-70,32, -65,-43, -37,-17, 7,-97, 48,-2, 65,-31, 76,35, 37,87, -24,92])
            add("Embers", "FF773A", [-49,44, -17,-21, -6,15, 27,-31, 47,39, 16,85, -21,82])
            add("Heart", GOLD, [-23,55, 8,19, 19,63, 0,87])
        elif k == "pen" and {"wand", "staff", "rod", "cane"} & set(self.tokens):
            add("Shaft", body, [-92,82, 33,-58, 49,-42, -74,98])
            add("Collar", dark, [-3,-48, 46,-2, 30,14, -18,-31])
            add("Finial", trim, star(47,-46,57,5,.62))
            add("Crystal", light, oval(47,-46,22,22,6))
        elif k == "pen":
            add("Barrel", body, [-70,25, 46,-91, 91,-46, -25,70])
            add("Clip", light, [-13,-24, 37,-74, 48,-63, -2,-13])
            add("Ferrule", dark, [-75,26, -56,7, -8,55, -27,74])
            add("Nib", trim, [-68,33, -32,69, -96,97])
            add("Point", NIGHT, [-85,70, -69,86, -96,97])
        elif k == "fan":
            umbrella = "umbrella" in self.tokens or "parasol" in self.tokens
            if umbrella:
                add("Handle", dark, [-7,-86, 7,-86, 7,73, -13,96, -42,78, -36,65, -15,77, -7,69])
                add("Canopy", body, [-99,0, -73,-53, 0,-80, 73,-53, 99,0, 40,-11, 0,3, -40,-11])
                add("Panels", trim, *pair([0,-80, 74,-53, 40,-11]))
            else:
                add("Paper", body, [0,73, -101,-17, -66,-60, 0,-85, 66,-60, 101,-17])
                add("Folds", dark, *pair([0,73, 40,-68, 66,-60]))
                add("Spokes", light, *pair([0,73, 77,-46, 87,-33]))
            add("Hub", GOLD, oval(0,69,14))
        elif k == "hammer":
            add("Handle", dark, [-75,85, 22,-56, 47,-35, -49,99])
            add("Head", body, [-50,-58, -15,-100, 99,-15, 65,35])
            add("Cap", trim, [-50,-58, -15,-100, 6,-84, -29,-41])
            add("Reflection", light, [13,-67, 78,-17, 70,-8, 6,-58])
        elif k == "die":
            add("Left", body, [-84,-48, 0,-2, 0,95, -84,48])
            add("Right", dark, [0,-2, 84,-48, 84,48, 0,95])
            add("Top", light, [-84,-48, 0,-93, 84,-48, 0,-2])
            add("Pips", NIGHT, oval(0,-47,15,9), oval(-59,-7,9), oval(-25,52,9))
            add("Spots", ICE, *[oval(22+i*21,55-i*31,9,10,8) for i in range(3)])
        elif k == "vehicle" and {"bike", "bicycle", "moped", "handlebar"} & set(self.tokens):
            add("Tyres", dark, *band(-61,33,40,40), *band(61,33,40,40))
            add("Frame", body, [-71,37, -30,-33, 42,-33, 9,40, -66,40, -53,27, -4,27, 23,-21, -25,-21, -57,37])
            add("Forks", trim, [26,-73, 39,-73, 69,37, 56,37], [-46,-51, -32,-51, 7,36, -6,36])
            add("Saddle", NIGHT, box(-39,-51,23,8))
            add("Handlebars", light, box(49,-70,24,7))
        elif k == "vehicle":
            add("Cabin", dark, [-69,3, -41,-55, 26,-55, 66,3])
            add("Windows", light, [-50,-6, -32,-45, -11,-45, -11,-6], [0,-45, 19,-45, 47,-6, 0,-6])
            add("Body", body, [-99,2, 62,-13, 99,5, 95,42, -99,42])
            add("Wheels", NIGHT, *pair(oval(57,42,27)))
            add("Hubs", trim, *pair(oval(57,42,13)))
            add("Headlight", ICE, box(84,11,12,7))
        elif k == "flight":
            if {"ship","boat","warship","rowboat"} & set(self.tokens):
                add("Mast", dark, box(0,-28,6,71))
                add("Sail", body, [-10,-86, -10,15, -82,15], [10,-56, 10,15, 70,15])
                add("Hull", trim, [-100,26, 100,26, 52,78, -64,78])
                add("Keel", dark, [-77,59, 69,59, 52,78, -64,78])
            else:
                add("Wings", dark, [-94,-18, -27,-16, 13,-44, 48,-11, 23,36, 17,94])
                add("Fuselage", body, [-59,42, 31,-61, 94,-93, 70,-27, -39,65])
                add("Cockpit", trim, [9,-19, 49,-59, 67,-42, 24,-6])
                add("Exhaust", GOLD, [-62,55, -45,70, -93,96])
        elif k == "case":
            add("Handle", dark, box(0,-69,48,27))
            add("Opening", NIGHT, box(0,-68,32,13))
            add("Case", body, box(0,8,88,70))
            add("Flap", light, [-88,-62, 88,-62, 73,-1, 0,24, -73,-1])
            add("Seams", dark, *pair(box(57,9,7,68)))
            add("Clasp", trim, box(0,16,16,20))
        elif k == "shoe":
            add("Upper", body, [-86,-66, -9,-66, 13,-6, 80,12, 96,44, -91,44])
            add("Sole", light, box(2,51,95,13))
            add("Heel", dark, box(-74,12,16,32))
            add("Laces", trim, *[box(-16+i*11,-32+i*18,22,5) for i in range(3)])
        elif k == "house":
            add("Walls", body, box(0,24,75,59))
            add("Roof", dark, [-99,-22, 0,-96, 99,-22])
            add("Door", trim, box(0,47,18,36))
            add("Windows", GOLD, *pair(box(48,17,13,22)))
        elif k == "hourglass":
            add("Glass", light, [-64,-83, 64,-83, 9,0, 64,83, -64,83, -9,0])
            add("Sand", GOLD, [-33,-45, 33,-45, 0,0], [-46,74, 0,29, 46,74])
            add("Frame", body, box(0,-84,79,12), box(0,84,79,12))
            add("Trickle", dark, box(0,17,4,22))
        elif k == "lock":
            add("Shackle", light, *band(0,-38,56,61), *band(0,-38,48,53))
            add("Lock", body, box(0,32,75,58))
            add("Keyhole", dark, oval(0,18,21), [-7,26, 7,26, 15,67, -15,67])
        elif k == "scythe":
            add("Shaft", dark, [-99,89, 16,-96, 31,-87, -83,99])
            add("Blade", body, [-24,-79, 45,-69, 92,-19, 99,61, 59,0, 11,-35])
            add("Edge", light, [0,-59, 61,-24, 99,61, 59,0, 11,-35])
            add("Pivot", trim, oval(8,-58,14))
        else:
            raise ValueError(k)

    def decorate(self):
        # Secondary, independently paintable motifs. Preserve the six paired
        # designs and let the named central subject read first at preview size.
        if self.number == 191:
            self.add("Nail", "7B91B2", [-42,23, -8,44, -34,16, -28,9, -44,3, -54,20])
        if self.number == 192:
            self.add("Iris", self.trim, oval(0,-47,10,8))
            self.add("Pupil", NIGHT, oval(0,-47,4,7))
        if self.number in PREFERRED:
            return
        words = set(self.tokens)
        a, b = self.seed[6] % 32, self.seed[7] % 19
        if "winged" in words:
            self.add("Wing tips", ICE, *pair([52,6, 117,-55, 106,-15, 121,-17, 88,17, 52,25]))
        elif words & {"heart", "love", "sweetheart"}:
            self.add("Heart", "FF6082", [0,-9, 15,-22, 31,-17, 33,0, 0,32, -33,0, -31,-17, -15,-22])
        elif words & {"cross", "medical", "healing"}:
            self.add("Cross", "FF505D", box(0,0,8,30), box(0,0,30,8))
        elif words & {"spiked", "horned", "devil"}:
            self.add("Horns", self.trim, *pair([39,-53, 96,-105, 70,-23]))
        elif words & {"cracked", "broken", "shattered"}:
            self.add("Crack", NIGHT, [-22,-70, 18,-17, -6,-14, 15,50, -22,-21, 1,-23])
        elif words & {"striped", "taped", "bandaged"}:
            self.add("Bands", ICE, [-52,1, 39,31, 36,42, -55,12], [-42,30, 42,-15, 45,-5, -38,41])
        elif words & {"flower", "floral", "rose", "lily"} and self.kind != "flower":
            self.add("Blossom", self.trim, star(43,-39,29,6,.68))
        elif words & {"magic", "magical", "enchanted", "fairy", "witch"}:
            self.add("Stardust", GOLD, star(-69,42,19), star(65,-61,26))
        elif words & {"spotted", "dotted"}:
            self.add("Spots", self.shade, oval(-25,-21,12), oval(10,-33,9), oval(38,-13,15))
        else:
            self.add("Sparkle", ICE, star(41+a,-32-b,10+b/2), opacity=.88)


def guide(item):
    art = GuideArt(item)
    layers = art.draw()
    description = PAIR_HELP.get(item["num"], f'{item["title"]} bounces on each sung syllable. '
                                f'Adjust the {layers[0]["partLabel"].lower()} and {layers[1]["partLabel"].lower()} separately.')
    result = metadata(item, ["bounce guide", art.kind], description)
    result["icon"] = dict(name=item["title"], layers=layers)
    return result


def guides(items):
    rows = sorted((i for i in items if i["slot"] == "G"), key=lambda i: i["num"])
    expected = [n for n in range(187, 1632) if n not in {819, 1134, 1176, 1404}]
    if [(i["num"], i["code"]) for i in rows] != [(n, f"G{n}") for n in expected]:
        raise ValueError("Missing, duplicated or unexpected guide codes")
    specs = [guide(row) for row in rows]
    if {g["keywords"][-1] for g in specs} != SUBJECTS.keys():
        raise ValueError("Incomplete guide silhouette coverage")
    if len({tuple(l["drawing"] for l in g["icon"]["layers"]) for g in specs}) != len(specs):
        raise ValueError("Repeated guide geometry")
    return "mls.mega.guides", "Bounce Guide Mega-Pack", "1,441 original CC0 multi-layer vector bounce guides (G187–G1631).", specs


# Titles and editorial descriptions guide the choreography. Generate help from
# what is actually drawn, keeping story references in the private index only.
HANDOFFS = {
    # Default accent, travel, lift, turn, public description, action roots
    "beamTransfer": ("beamSweep", 195, 12, 4, "Stretch into a streak of light",
                     "beam laser thunder lightning energy ray electricity signal shoot fired gun blast cannon"),
    "zipperSeam": ("cogMesh", 86, 12, 8, "Interlock alternating pieces along a seam",
                   "zip seam gear teeth sew stitch zipper machine engine metal robot weave braid"),
    "liquidMeltPool": ("dropletSplash", 64, 38, 4, "Melt into a pool as the next line rises",
                       "melt pool liquid drip splash swim rain sea ocean river tear water drink cup puddle wave soup"),
    "origamiFold": ("prismShard", 68, 32, 18, "Fold the pieces over like paper",
                    "fold paper page book letter origami card envelope note diary fan wing"),
    "mirrorConverge": ("hexSeal", 58, 8, 6, "Draw the pieces together at the center",
                       "mirror twin identical reflection match same double merge shared copy halves split fuse together"),
    "orbitExchange": ("portalRing", 116, 38, 52, "Circle past the incoming line",
                      "spin orbit planet turn round circle spiral wheel rotate dance waltz star moon world loop"),
    "hingeSwing": ("vectorDial", 95, 20, 34, "Swing around the leading edge",
                   "hinge door gate swing pendulum clock time bell knock opening flip"),
    "seesawLaunch": ("wingSpread", 126, 74, 28, "Dip and spring up into the air",
                     "launch jump leap lift sky rocket throw bounce spring rise fly toss flip climb wing high"),
    "magneticRepel": ("shockRing", 128, 18, 12, "Draw close and snap apart",
                      "push repel magnet opposite reject refuse bounce separate leave break force away"),
    "eclipseVeil": ("crescentHalo", 84, 16, 18, "Narrow to a sliver behind the next line",
                    "eclipse sun mask cover hide hidden shadow dark black night veil blind sleep curtain"),
    "tugPull": ("ribbonTether", 124, 20, 9, "Pull back once before stretching away",
                "tug pull drag rope tie string thread scarf link chain hook ribbon rescue hold hand reach grab"),
    "phantomPhase": ("smokePuff", 96, 36, 10, "Fade, shimmer back and drift away",
                     "phantom phase ghost illusion spirit soul fade memory lost dream mist disappear vanish demon dead death curse"),
    "instantSwap": ("sparkBurst", 58, 0, 3, "Switch places in a quick flash",
                    "swap instant blink flash change trade teleport flicker transform replace switch speed quick"),
    "crossClash": ("slashArc", 162, 54, 25, "Cross on a sharp diagonal",
                   "cross slash clash sword blade knife fight duel rival cut battle attack strike slice block shield"),
    "collisionKnock": ("shockRing", 170, 28, 38, "Recoil and knock the old line away",
                       "smash collision crash slam punch kick hit fist beat bite bump impact fall explode bang"),
    "relayPass": ("sparkBurst", 110, 42, 12, "Pass the line along a gentle arc",
                  "relay pass carry share give handoff offer gift send catch run next deliver exchange friend"),
}
HANDOFF_RULES = {key: pattern(value[-1]) for key, value in HANDOFFS.items()}
HANDOFF_GENRES = {
    "Action & Battle": ("crossClash", "collisionKnock", "magneticRepel"),
    "Mecha & Sci-Fi": ("beamTransfer", "zipperSeam", "orbitExchange"),
    "Nature & Weather": ("liquidMeltPool", "orbitExchange", "seesawLaunch"),
    "Festival & Old Japan": ("origamiFold", "hingeSwing", "tugPull"),
    "Comedy & Slice of Life": ("instantSwap", "relayPass", "seesawLaunch"),
    "Horror & Supernatural": ("phantomPhase", "eclipseVeil", "mirrorConverge"),
    "Magical & Fantasy": ("eclipseVeil", "orbitExchange", "mirrorConverge"),
    "Animals & Cute": ("seesawLaunch", "tugPull", "relayPass"),
    "Music & Stage": ("orbitExchange", "hingeSwing", "relayPass"),
    "Gaming & Retro": ("instantSwap", "zipperSeam", "beamTransfer"),
    "Food & Cozy": ("liquidMeltPool", "relayPass", "hingeSwing"),
}
HANDOFF_ACCENTS = {
    "none": "silent quiet plain still empty nothing alone",
    "petalScatter": "petal flower bloom blossom rose love kiss pink cherry garden spring bride heart",
    "dropletSplash": "rain water drink sea lake splash tear wave pool",
    "prismShard": "ice glass mirror shard split broken jewel crystal diamond",
    "smokePuff": "smoke cloud dust steam fire burn cook food mist fog",
    "wingSpread": "wing bird fly feather sky angel dragon",
    "ribbonTether": "tie ribbon string thread rope chain link scarf bind",
    "vectorDial": "clock dial watch hour minute count score timer",
    "hexSeal": "seal spell magic circle sign ritual witch summon",
    "crescentHalo": "moon night halo lunar eclipse",
    "portalRing": "portal world space gate window door",
    "cogMesh": "gear metal machine motor robot tool engine",
    "beamSweep": "beam laser ray light lightning sword",
    "slashArc": "cut slash blade knife sword",
    "shockRing": "punch hit impact slam crash loud shout sound echo",
    "sparkBurst": "spark star flash burst shine gold sun",
}
HANDOFF_INK = {key: pattern(value) for key, value in HANDOFF_ACCENTS.items()}
HANDOFF_DETAILS = {
    "sparkBurst": "Sparks burst behind the letters.",
    "shockRing": "A bright ring expands at contact.",
    "slashArc": "Curved blades sweep across the letters.",
    "ribbonTether": "Ribbons stretch between the lines.",
    "portalRing": "The ends of the line glow with oval rings.",
    "cogMesh": "Gears turn in opposite directions.",
    "dropletSplash": "Droplets scatter behind the letters.",
    "petalScatter": "Petals turn behind the letters.",
    "wingSpread": "Wings open at both ends.",
    "beamSweep": "Light streaks across the line.",
    "hexSeal": "A six-pointed seal turns behind the line.",
    "prismShard": "Bright shards catch the light.",
    "smokePuff": "Soft puffs expand behind the letters.",
    "crescentHalo": "Crescents turn behind the letters.",
    "vectorDial": "A dial turns at the center.",
}
HANDOFF_PAIRS = {
    356: ("mirrorConverge", "hexSeal", "65C7FF B29CFF A1F8F1", "Instinct, memory and logic converge in a blue seal."),
    742: ("crossClash", "prismShard", "FF756E EF5DAB FFD992", "Seven bright shards scatter as the two lines cross."),
}


def handoff(item):
    group = item["theme_bucket"]
    text = (item["title"] + " " + item["internal_description"]).lower()
    seed = hashlib.sha256(item["code"].encode("ascii")).digest()
    defaults = HANDOFF_GENRES[group]
    motion = choose(HANDOFF_RULES, text, defaults[seed[0] % len(defaults)])
    accent = choose(HANDOFF_INK, text, HANDOFFS[motion][0])
    palette = choose(INKS, text, GENRES[group][2])
    if item["num"] in HANDOFF_PAIRS:
        motion, accent, palette, help_text = HANDOFF_PAIRS[item["num"]]
    else:
        help_text = HANDOFFS[motion][4] + "."
        if accent != "none":
            help_text += " " + HANDOFF_DETAILS[accent]
        if item["num"] == 731:
            help_text = "Two friends wait ahead. " + help_text
    _, travel, lift, turn, _, _ = HANDOFFS[motion]
    shared = bool(re.search(r"\b(same|shared|match|letters|name|twin|copy|identical|echo)\b", text))
    scope = "wholeLine"
    if shared or motion in ("mirrorConverge", "zipperSeam"):
        scope = "perCharacter"
    elif motion in ("origamiFold", "liquidMeltPool") or seed[1] % 4 == 0:
        scope = "perSyllable"
    if shared:
        help_text += " Matching letters glide into place."
    tags = ["handoff", words(motion), words(scope)]
    if accent != "none":
        tags.append(words(accent))
    if shared:
        tags.append("shared letters")
    result = metadata(item, tags, help_text)
    result["id"] = "pack.handoff." + result["id"]
    directions = ("right", "left", "topRight", "topLeft", "bottomLeft", "bottomRight", "top", "bottom")
    direction = choose({"top": pattern("up rise sky lift"), "bottom": pattern("fall sink down"),
                        "left": pattern("left back reverse"), "right": pattern("right ahead")}, text, directions[seed[2] % 8])
    soft = motion in ("phantomPhase", "liquidMeltPool", "eclipseVeil")
    loose = accent in ("sparkBurst", "dropletSplash", "petalScatter", "prismShard", "smokePuff")
    count = 3 + seed[3] % 6 if loose else 2 + seed[3] % 2
    if accent == "none":
        count = 0
    behind = loose or accent in ("portalRing", "cogMesh", "wingSpread", "hexSeal", "crescentHalo", "vectorDial", "ribbonTether")
    primary, secondary, highlight = ["#" + color for color in palette.split()]
    result.update(archetype=motion, accent=accent, unitScope=scope, usesSharedLetters=shared, direction=direction,
                  motionDistancePx=travel + seed[4] % 61 - 30, arcLiftPx=lift + seed[5] % 29 - 14,
                  spinDegrees=(turn + seed[6] % 11) * (-1 if seed[7] % 2 else 1),
                  scalePulse=round((.8 if soft else 1.04) + seed[8] % 23 / 100, 2),
                  blurPx=round((2.3 if soft else .4) + seed[9] / 160, 2),
                  flashIntensity=round((.12 if soft else .55) + seed[10] / 600, 2),
                  accentCount=7 if item["num"] == 742 else count, drawsBehind=behind,
                  primaryColorHex=primary, secondaryColorHex=secondary, accentColorHex=highlight, seedOffset=item["num"])
    return result


def handoffs(items):
    rows = sorted((i for i in items if i["slot"] == "H"), key=lambda i: i["num"])
    if [(i["num"], i["code"]) for i in rows] != [(n, f"H{n}") for n in range(23, 1391) if n != 1374]:
        raise ValueError("Missing, duplicated or unexpected handoff codes")
    specs = [handoff(row) for row in rows]
    if {s["archetype"] for s in specs} != HANDOFFS.keys() or {s["accent"] for s in specs} != HANDOFF_ACCENTS.keys():
        raise ValueError("Incomplete handoff coverage")
    check_public_fields(specs)
    return ("mls.bundled.handoff-mega-pack", "Two-Line Handoff Mega-Pack",
            "1,367 two-line handoffs with original CC0 vector accents. Choose one for both lines on the same row.", specs)


def check_public_fields(specs, ascii_only=False):
    # Use the same policy as the app tests, including punctuation-sensitive phrases.
    source = (ROOT / "Tests/MultiLockOnSystemKitTests/KaraokeBouncingGuideTests.swift").read_text(encoding="utf-8")
    owned = re.findall(r'"([^"]+)"', source.split("enum OwnedWords {")[1].split("]")[0])
    if not owned:
        raise ValueError("Missing OwnedWords policy")
    for spec in specs:
        for field in [spec["title"], spec["help"], spec["groupTitle"], *spec["keywords"]]:
            if ascii_only and not field.isascii():
                raise ValueError(f"Non-ASCII copy in {spec['id']}: {field}")
            exact = field.lower()
            tokens = (" " + re.sub(r"[\W_]", " ", exact) + " ").replace(" please stand by ", " ")
            if any(f" {term} " in tokens or (not term.isalpha() and term in exact) for term in owned):
                raise ValueError(f"Private reference in {spec['id']}: {field}")


# The word rules choose the main gesture. When a description is figurative,
# use the genre's vocabulary and the stable catalog code to break ties.
SYLLABLES = {
    "vectorCounter": "counter number score digit count timer clock level meter point",
    "lightningArc": "lightning bolt electric thunder zap shock voltage circuit",
    "petalScatter": "petal blossom flower rose cherry leaf leaves feather butterfly",
    "dropletSplash": "drop rain tear sweat splash water bubble ocean sea flood liquid",
    "prismShard": "shard prism glass mirror crystal ice diamond shatter fragment",
    "frameLock": "lock target scan camera frame lens box screen focus grid",
    "ribbonTether": "ribbon string thread tie rope chain wire knot line bind",
    "sealGlyph": "seal glyph rune writing stamp sign symbol mark charm spell circle",
    "slashCross": "blade strike sword cut cross slash slice knife claw spear",
    "orbitalRing": "ring moon orbit planet spin halo star sun ball eye wheel",
    "shockwavePulse": "pulse ripple wave quake shake beat sound echo boom",
    "risingSparks": "spark light shine glow flash glint particle dust rise gold",
    "shadowTendril": "shadow dark black haunt ghost hand tentacle spirit smoke",
    "elementalSwirl": "fire flame wind cloud storm swirl twist magic fly wing",
    "comicMark": "comic heart love smile face laugh shout surprise food pop",
    "impactBurst": "hit impact burst explode punch kick smash crash crack blast",
}
SCENES = {
    "festivalLanterns": "lantern lamp festival paper parade firework candle shrine",
    "clockworkGears": "clock gear wheel time machine engine cog train car",
    "retroGrid": "grid game digital screen pixel neon city street map data",
    "gateCorridor": "gate door portal hall arch wall tunnel room corridor bridge",
    "bloomField": "flower bloom petal blossom garden forest field tree grass rose leaf",
    "celestialOrbit": "star planet orbit sun moon sky space galaxy comet eclipse",
    "weaponArmory": "sword blade weapon shield gun strike arrow spear battle arm",
    "cloudScroll": "cloud fog rain storm sea wind ocean water smoke wave snow",
    "arenaSpotlights": "light stage concert arena song beam dance show spotlight",
    "spiritProcession": "spirit ghost crowd army people shadow march walk monster",
    "energyConvergence": "energy power magic fire blast gather converge glow",
    "horizonPillars": "tower horizon pillar column mountain rise building castle",
}
# Syllable gestures, stage settings and silhouette deck by genre.
SUNG_GENRES = {
    "Action & Battle": ("impactBurst slashCross shockwavePulse", "weaponArmory energyConvergence", "blades"),
    "Mecha & Sci-Fi": ("frameLock lightningArc prismShard", "gateCorridor clockworkGears", "instruments"),
    "Nature & Weather": ("dropletSplash elementalSwirl", "cloudScroll horizonPillars", "weather"),
    "Festival & Old Japan": ("sealGlyph ribbonTether", "festivalLanterns gateCorridor", "crests"),
    "Comedy & Slice of Life": ("comicMark impactBurst", "spiritProcession arenaSpotlights", "comics"),
    "Horror & Supernatural": ("shadowTendril sealGlyph", "spiritProcession gateCorridor", "phantoms"),
    "Magical & Fantasy": ("orbitalRing petalScatter elementalSwirl", "celestialOrbit energyConvergence", "stars"),
    "Animals & Cute": ("comicMark petalScatter", "bloomField spiritProcession", "blooms"),
    "Music & Stage": ("risingSparks ribbonTether", "arenaSpotlights festivalLanterns", "ribbons"),
    "Gaming & Retro": ("vectorCounter frameLock", "retroGrid clockworkGears", "gems"),
    "Food & Cozy": ("comicMark dropletSplash", "bloomField cloudScroll", "bubbles"),
}
DECKS = {
    "flames": "fire flame heat burn explosion", "blades": "sword knife blade slash",
    "blooms": "flower leaf rose blossom", "weather": "ice wind snow storm",
    "instruments": "machine camera scan", "crests": "seal rune symbol",
    "comics": "comic laugh heart", "phantoms": "shadow ghost spirit",
    "stars": "star sun shine", "ribbons": "string ribbon thread",
    "gems": "glass gem crystal diamond", "bubbles": "bubble drop water",
}
MOTIONS = {
    "recoilShake": "shake crack lightning hit quake", "impactSquash": "smash squash crush fall",
    "liftPop": "rise fly jump pop lift", "flashRim": "flash spark light shine",
    "hollowPhase": "fade ghost vanish shadow", "tintPulse": "color paint pulse glow",
    "tiltSwing": "tilt swing spin turn", "none": "still stop freeze wait",
}
SUNG_RULES = [{key: pattern(value) for key, value in rules.items()}
              for rules in (SYLLABLES, SCENES, DECKS, MOTIONS)]


def sung_effect(item):
    group = item["theme_bucket"]
    wide = item["requires_scene_slot"]
    description = clean(item["internal_description"])
    for original, safe in [("One punch", "A single strike"), ("one punch", "a single strike"),
                           ("stand still", "freeze still"), ("stand equal", "face equal"),
                           ("ざわ… ざわ…", "rustling murmurs"), ("é", "e"), ("…", "...")]:
        description = description.replace(original, safe)
    text = (item["title"] + " " + description).lower()
    seed = hashlib.sha256(item["code"].encode("ascii")).digest()
    gestures, stages, default_deck = SUNG_GENRES[group]
    def select(index, defaults):
        options = defaults.split()
        return choose(SUNG_RULES[index], text, options[seed[index] % len(options)])
    gesture = select(0, gestures)
    scene = select(1, stages)
    deck = select(2, default_deck)
    motion = "none" if wide else select(3, " ".join(MOTIONS))
    tags = ["sung fx", "whole line" if wide else "per syllable", words(scene if wide else gesture), deck]
    result = metadata(item, tags, description.rstrip(".") + ".")
    result["title"] = clean(result["title"]).replace("é", "e")
    primary, secondary, accent = ["#" + color for color in choose(INKS, text, GENRES[group][2]).split()]
    result.update(id="pack.sungfx." + result["id"], isLineWide=wide, syllableStyle=gesture,
                  sceneStyle=scene, textMotion=motion, shapeDeck=deck, intensity=(80 + seed[4] % 61) / 100,
                  density=(80 + seed[5] % 51) / 100, blurPx=(seed[6] % 15) / 10,
                  shapeCount=4 + seed[7] % 7, primaryHex=primary, secondaryHex=secondary,
                  accentHex=accent, foregroundEnabled=wide and seed[8] % 2 == 0, seedOffset=item["num"])
    return result


def sungfx(items):
    rows = sorted((i for i in items if i["slot"] == "E"), key=lambda i: i["num"])
    if [(i["num"], i["code"]) for i in rows] != [(n, f"E{n}") for n in range(129, 1817) if n != 1814]:
        raise ValueError("Missing, duplicated or unexpected Sung FX codes")
    specs = [sung_effect(row) for row in rows]
    scenes = [s for s in specs if s["isLineWide"]]
    syllables = [s for s in specs if not s["isLineWide"]]
    if (len(scenes) != 206 or {s["sceneStyle"] for s in scenes} != SCENES.keys()
            or {s["syllableStyle"] for s in syllables} != SYLLABLES.keys()
            or {s["textMotion"] for s in syllables} != MOTIONS.keys()
            or {s["shapeDeck"] for s in specs} != DECKS.keys()):
        raise ValueError("Incomplete Sung FX coverage")
    check_public_fields(specs, ascii_only=True)
    return ("mls.bundled.sungfx-mega-pack", "Sung FX & Line Scenes Mega-Pack",
            "1,481 per-syllable effects and 206 whole-line scenes with original CC0 vector art.", specs)


# Motion, natural accent, travel, lift and turn at 720p. Concrete actions take
# precedence over genre, which fills in descriptions that only name a setting.
TRANSITIONS = {
    "bladeSlash": ("slashBeam", 120, 30, 9, "blade sword cut slice slash claw tear spear arrow"),
    "shatterGather": ("prismShards", 180, 84, 60, "shatter fragment shard break crack explode glass scatter"),
    "spiralVortex": ("sealRing", 105, 70, 95, "spiral twist spin vortex swirl tornado orbit whirl"),
    "glitchSnap": ("frameBracket", 68, 10, 4, "glitch pixel static flicker snap screen data code reset"),
    "portalEmerge": ("sealRing", 98, 26, 36, "portal gate warp tunnel summon emerge teleport dimension"),
    "flipCard3D": ("paperFold", 88, 14, 4, "card flip page book photo tile turn"),
    "curtainWipe": ("curtainPanel", 100, 15, 3, "curtain door window wipe close open split"),
    "filmBurnFade": ("smokeCloud", 62, 20, 5, "burn flame fire smoke fade dissolve film sepia ash"),
    "irisReveal": ("frameBracket", 80, 12, 0, "iris lens eye moon eclipse circle blink camera"),
    "beamWash": ("slashBeam", 122, 40, 4, "beam ray laser flash gleam lightning glow shine"),
    "spotlightPan": ("spotlightCone", 190, 18, 0, "spotlight stage sing dance pan concert light"),
    "dropRoll": ("rainStreaks", 165, 36, 68, "drop rain roll fall tumble plunge sink dive"),
    "slamBounce": ("sparkTrail", 186, 64, 14, "slam hit bounce punch crash kick impact jump land smash"),
    "accordionScale": ("none", 90, 15, 0, "squeeze bounce stretch shrink grow expand squash pop spring"),
    "ribbonUnfurl": ("paperFold", 118, 65, 12, "ribbon cloth wrap scroll unfold unfurl wave flag wind"),
    "glideSweep": ("speedLines", 220, 40, 6, "glide slide rush race sweep run speed pass fly train"),
}
TRANSITION_GENRES = {
    "Action & Battle": "bladeSlash slamBounce shatterGather",
    "Mecha & Sci-Fi": "beamWash glitchSnap glideSweep",
    "Nature & Weather": "dropRoll ribbonUnfurl glideSweep",
    "Festival & Old Japan": "curtainWipe flipCard3D ribbonUnfurl",
    "Comedy & Slice of Life": "accordionScale dropRoll flipCard3D",
    "Horror & Supernatural": "filmBurnFade irisReveal portalEmerge",
    "Magical & Fantasy": "portalEmerge spiralVortex irisReveal",
    "Animals & Cute": "slamBounce accordionScale glideSweep",
    "Music & Stage": "spotlightPan curtainWipe beamWash",
    "Gaming & Retro": "glitchSnap flipCard3D spiralVortex",
    "Food & Cozy": "accordionScale irisReveal filmBurnFade",
}
TRANSITION_ACCENTS = {
    "rainStreaks": "rain storm drizzle shower", "waterSplash": "water sea river pool ocean splash wave lake",
    "petalGust": "flower petal bloom cherry leaf leaves rose blossom", "cogFrame": "gear cog robot engine machine clock",
    "starBurst": "star fireworks sky galaxy space", "prismShards": "glass shard ice crystal mirror diamond",
    "paperFold": "paper letter book fan page scroll", "frameBracket": "screen frame monitor display target camera",
    "smokeCloud": "smoke steam fog dust mist cloud ash", "sealRing": "seal magic spell ring moon rune",
    "slashBeam": "sword slash laser blade beam", "speedLines": "rush speed train race fast dash",
    "curtainPanel": "curtain door wall panel", "spotlightCone": "stage spotlight concert lamp",
    "sparkTrail": "spark fire flash bolt lightning", "none": "silence still quiet freeze",
}
TRANSITION_RULES = {key: pattern(value[-1]) for key, value in TRANSITIONS.items()}
TRANSITION_ART = {key: pattern(value) for key, value in TRANSITION_ACCENTS.items()}
TRANSITION_COPY = {
    351: "Dark rain falls as a stolen crate drops into the trench.",
    352: "Spades rise from opposing trench lines as smoke trails a passing train.",
    465: "A moonlit cat and a shadow silhouette sweep past.",
    538: "A sweet cafe bursts into flame.",
}


def transition(item):
    group, number = item["theme_bucket"], item["num"]
    description = TRANSITION_COPY.get(number, clean(item["internal_description"]).rstrip(".") + ".")
    text = (item["title"] + " " + description).lower()
    seed = hashlib.sha256(item["code"].encode("ascii")).digest()
    defaults = TRANSITION_GENRES[group].split()
    motion = choose(TRANSITION_RULES, text, defaults[seed[0] % len(defaults)])
    accent = choose(TRANSITION_ART, text, TRANSITIONS[motion][0])
    palette = choose(INKS, text, GENRES[group][2])
    if number == 351:
        motion, accent, palette = "dropRoll", "rainStreaks", "446085 82AFD1 D7EDFF"
    elif number == 352:
        motion, accent, palette = "glideSweep", "smokeCloud", "806446 D6AB73 FAE5BC"
    _, travel, lift, tilt, _ = TRANSITIONS[motion]
    directions = ("right", "left", "topRight", "topLeft", "bottomLeft", "bottomRight", "top", "bottom")
    direction = choose({"top": pattern("up rise sky lift"), "bottom": pattern("fall drop sink down"),
                        "left": pattern("left back reverse"), "right": pattern("right ahead")}, text, directions[seed[2] % 8])
    if motion in ("shatterGather", "glitchSnap"):
        scope = "perCharacter"
    elif motion in ("accordionScale", "slamBounce", "flipCard3D"):
        scope = "perSyllable" if seed[1] % 2 else "perWord"
    else:
        scope = "wholeLine"
    tags = ["transition", "entry", "exit", words(motion), words(scope)]
    if accent != "none":
        tags.append(words(accent))
    result = metadata(item, tags, description)
    primary, secondary, highlight = ["#" + color for color in palette.split()]
    loose = accent in ("sparkTrail", "prismShards", "petalGust", "rainStreaks", "smokeCloud", "starBurst", "waterSplash")
    soft = motion in ("filmBurnFade", "spiralVortex", "portalEmerge")
    result.update(id="pack.transition." + result["id"], archetype=motion, accent=accent, unitScope=scope,
                  direction=direction, travelPx=travel + seed[3] % 61 - 30, arcLiftPx=lift + seed[4] % 45 - 22,
                  tiltDegrees=(tilt + seed[5] % 10) * (-1 if seed[6] % 2 else 1),
                  scaleFactor=((34 if soft else 82) + seed[7] % 45) / 100,
                  blurPx=((20 if soft else 2) + seed[8] % 20) / 10,
                  flashIntensity=((55 if motion in ("beamWash", "filmBurnFade") else 12) + seed[9] % 41) / 100,
                  accentCount=0 if accent == "none" else 4 + seed[10] % 5 if loose else 2 + seed[10] % 2,
                  drawsBehind=accent not in ("none", "slashBeam", "curtainPanel", "paperFold"),
                  primaryHex=primary, secondaryHex=secondary, accentHex=highlight, seedOffset=number)
    return result


def transitions(items):
    rows = sorted((i for i in items if i["slot"] == "T"), key=lambda i: i["num"])
    if [(i["num"], i["code"]) for i in rows] != [(n, f"T{n}") for n in range(102, 1520) if n not in (266, 517)]:
        raise ValueError("Missing, duplicated or unexpected transition codes")
    specs = [transition(row) for row in rows]
    if ({s["archetype"] for s in specs} != TRANSITIONS.keys() or {s["accent"] for s in specs} != TRANSITION_ACCENTS.keys()
            or {s["groupTitle"] for s in specs} != TRANSITION_GENRES.keys()):
        raise ValueError("Incomplete transition coverage")
    check_public_fields(specs)
    return ("mls.bundled.transition-mega-pack", "Whole-Line Transitions Mega-Pack",
            "1,416 whole-line entrances and exits across 11 genres with original CC0 vector accents.", specs)


COMPILERS = {"movement": movements, "trail": trails, "guide": guides, "handoff": handoffs, "sungfx": sungfx,
             "transition": transitions}


def compile_pack(slot, items):
    pack_id, name, notes, items = COMPILERS[slot](items)
    counts = dict(movement=0, trail=0, recipe=0)
    counts["sungFX" if slot == "sungfx" else slot] = len(items)
    manifest = dict(id=pack_id, name=name, version="1.0.0" if slot in ("handoff", "sungfx", "transition") else "1.0", author="Multi Lock-on System",
                    notes=notes, slotCounts=counts)
    pack = dict(format="mls-pack", schemaVersion=1, manifest=manifest, movements=[], recipes=[], trails=[])
    pack["sungFX" if slot == "sungfx" else slot + "s"] = items
    data = json.dumps(pack, sort_keys=True, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode("utf-8") + b"\n"
    if len(data) >= 8 * 1024 * 1024:
        raise ValueError("Pack exceeds the 8 MB limit")
    output = PACKS / f"{slot}-mega-pack.mlspack"
    if not output.exists() or output.read_bytes() != data:
        output.write_bytes(data)
    print(f"{output.name}: {len(items):,} items, {len(data):,} bytes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--slot", choices=[*COMPILERS, "all"], required=True)
    slot = parser.parse_args().slot
    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    slots = COMPILERS if slot == "all" else [slot]
    for name in slots:
        compile_pack(name, catalog["items"])


if __name__ == "__main__":
    main()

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


COMPILERS = {"movement": movements, "trail": trails}


def compile_pack(slot, items):
    pack_id, name, notes, items = COMPILERS[slot](items)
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

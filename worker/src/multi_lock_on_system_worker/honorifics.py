"""Curated 3-tier Japanese + anime slang honorifics lexicon and deterministic `enm` → `eng` stripping.

Pure Python data mirroring `docs/reference/honorifics-lexicon.json` (schemaVersion 1) so the `.py`-only
`WorkerSyncPlan` always deploys it. Detection is zero-AI: a lexicon suffix hyphen-attached to a capitalized
name (or space-attached to a Show Glossary name for Tier 1), never inside `{...}` override blocks and never a
standalone protected form such as `Onii-chan`, `Sensei!` or `Waka!`.
"""

from __future__ import annotations

import re
from collections import Counter
from dataclasses import dataclass
from typing import Any, Iterable

from .ass_hygiene import tokenize_ass_text

LEXICON_SCHEMA_VERSION = 1
HONORIFICS_POLICIES = ("keep", "drop", "flag")
# Swift `HonorificsPolicy` raw values that map onto worker policies.
POLICY_ALIASES = {"flag_mismatches": "flag"}
CUSTOM_ACTIONS = ("strip", "keep", "replaceWith")

# tier -> (default `eng` action, ((suffix, kana, aliases), ...))
TIERS: dict[str, tuple[str, tuple[tuple[str, str, tuple[str, ...]], ...]]] = {
    "standard": ("strip", (
        ("san", "さん", ()), ("kun", "くん", ()), ("chan", "ちゃん", ()), ("sama", "さま", ()),
        ("dono", "どの", ()), ("senpai", "せんぱい", ("sempai",)), ("kouhai", "こうはい", ("kohai",)),
        ("sensei", "せんせい", ()), ("shi", "し", ()), ("jou", "じょう", ("jo",)), ("han", "はん", ()),
        ("don", "どん", ()),
    )),
    "role_kinship": ("flag", (
        ("waka", "わか", ("wakasama", "wakadanna", "wakagimi")), ("danna", "だんな", ("dannasama",)),
        ("tono", "との", ("tonosama",)), ("ue", "うえ", ("aniue", "aneue", "chichiue", "hahaue")),
        ("gimi", "ぎみ", ("himegimi", "anigimi")), ("gozen", "ごぜん", ()), ("kyou", "きょう", ("kyo", "kou")),
        ("okami", "おかみ", ("okamisan",)), ("okusan", "おくさん", ("okusama",)), ("oyabun", "おやぶん", ()),
        ("kashira", "かしら", ()), ("kumichou", "くみちょう", ("kumicho",)), ("souchou", "そうちょう", ("socho",)),
        ("shishou", "ししょう", ("shisho",)), ("shihan", "しはん", ()), ("roushi", "ろうし", ("roshi",)),
        ("aniki", "あにき", ("anki", "anchan")), ("anego", "あねご", ()), ("anija", "あにじゃ", ()),
        ("nii", "にい", ("niisan", "niichan", "niisama", "niichama", "niitan", "niini", "niyan")),
        ("nee", "ねえ", ("neesan", "neechan", "neesama", "neechama", "neetan", "neene", "neeyan")),
        ("ojou", "おじょう", ("ojousama", "ojouchan")), ("bocchan", "ぼっちゃん", ("botchan",)),
        ("hime", "ひめ", ("himesama",)), ("ouji", "おうじ", ("oujisama",)), ("ousama", "おうさま", ("osama",)),
        ("joou", "じょおう", ("joousama",)), ("taichou", "たいちょう", ("taicho",)), ("buchou", "ぶちょう", ("bucho",)),
        ("kaichou", "かいちょう", ("kaicho",)), ("shachou", "しゃちょう", ("shacho",)),
        ("fukuchou", "ふくちょう", ("fukucho",)), ("danchou", "だんちょう", ("dancho",)),
        ("senchou", "せんちょう", ("sencho",)), ("tenchou", "てんちょう", ("tencho",)), ("kachou", "かちょう", ("kacho",)),
        ("iinchou", "いいんちょう", ("inchou", "incho")), ("ryouchou", "りょうちょう", ("ryocho",)),
        ("kouchou", "こうちょう", ("kocho",)), ("kantoku", "かんとく", ()), ("senshu", "せんしゅ", ()),
        ("kyouju", "きょうじゅ", ("kyoju",)), ("hakase", "はかせ", ()), ("shogun", "しょうぐん", ("shougun",)),
        ("heika", "へいか", ()), ("denka", "でんか", ()), ("kakka", "かっか", ()), ("gunsou", "ぐんそう", ("gunso",)),
        ("taii", "たいい", ()), ("shousa", "しょうさ", ("shosa",)), ("chuusa", "ちゅうさ", ("chusa",)),
        ("taisa", "たいさ", ()), ("teitoku", "ていとく", ()), ("gensui", "げんすい", ("daigensui",)),
        ("oyaji", "おやじ", ()), ("tousan", "とうさん", ("touchan", "otousan", "otouchan")),
        ("kaasan", "かあさん", ("kaachan", "okaasan", "okaachan")),
        ("obasan", "おばさん", ("obachan", "obaasan", "obaachan")),
        ("ojisan", "おじさん", ("ojichan", "ojiisan", "ojiichan")),
        ("jiisan", "じいさん", ("jiichan", "jiji", "jijii")), ("baasan", "ばあさん", ("baachan", "baba", "babaa")),
    )),
    "anime_slang_diminutive": ("flag", (
        ("paisen", "パイセン", ()), ("chwan", "ちゅわん", ("chuwan",)), ("swan", "すわん", ("suwan",)),
        ("ssan", "っさん", ()), ("tan", "たん", ()), ("chin", "ちん", ("cchin",)), ("cchi", "っち", ("chi", "chii")),
        ("chama", "ちゃま", ()), ("pyon", "ぴょん", ()), ("pi", "ぴ", ("pii", "ppi")), ("yan", "やん", ()),
        ("rin", "りん", ()), ("min", "みん", ()), ("run", "るん", ()), ("bou", "ぼう", ("bo", "bouzu", "bouya")),
        ("kyun", "きゅん", ()), ("nyan", "にゃん", ("nyon",)), ("poyo", "ぽよ", ()), ("tama", "たま", ()),
        ("ko", "こ", ()), ("suke", "すけ", ("nosuke",)), ("maru", "まる", ()), ("kichi", "きち", ()),
        ("zou", "ぞう", ("zo",)), ("tarou", "たろう", ("taro",)), ("pon", "ぽん", ()), ("pei", "ぺい", ()),
        ("kko", "っこ", ()), ("nyo", "にょ", ()), ("sha", "しゃ", ()), ("bocchi", "ぼっち", ()),
    )),
}

STANDALONE_PROTECTED_WORDS = frozenset("""
sensei senpai sempai kouhai kohai shishou shihan roushi waka wakasama wakadanna wakagimi danna dannasama tono
tonosama okami okamisan okusan okusama oyabun kashira kumichou souchou aniki anego anija anchan aniue aneue
chichiue hahaue niisan niichan niisama niichama niitan oniisan oniichan oniisama neesan neechan neesama neechama
neetan oneesan oneechan oneesama jiisan jiichan ojiisan ojiichan baasan baachan obaasan obaachan oyaji tousan
touchan kaasan kaachan ojousama bocchan hime himesama ouji oujisama ousama joou taichou buchou kaichou shachou
fukuchou danchou senchou tenchou kachou iinchou ryouchou kouchou kantoku senshu hakase kyouju heika denka kakka
gunsou taii shousa chuusa taisa teitoku gensui paisen
""".split())

AUTO_DISCOVERY_RULES = {"minOccurrencesPerEpisode": 2, "minSuffixLength": 2, "maxSuffixLength": 12}
EXCLUDED_ENGLISH_COMPOUNDS = frozenset(
    "like style themed level tier free made based bound side ish esque only type".split())
# Capitalized English prefixes that are not names (`Re-run`, `Co-pilot`, `Ex-kun` false positives).
_NON_NAME_PREFIXES = frozenset(
    "re co pre non anti self ex sub multi semi post mid over under well half all high low long short one two three "
    "mini super ultra mega hyper un in out up down off big old new top x t no so oh uh ah um eh".split())


@dataclass(frozen=True)
class HonorificEntry:
    suffix: str
    kana: str
    tier: str
    default_action: str


def _build_index() -> dict[str, HonorificEntry]:
    index: dict[str, HonorificEntry] = {}
    for tier, (action, entries) in TIERS.items():
        for suffix, kana, aliases in entries:
            entry = HonorificEntry(suffix, kana, tier, action)
            for form in (suffix, *aliases):
                index.setdefault(form, entry)  # first tier wins for shared aliases
    return index


INDEX = _build_index()


def lookup_suffix(raw: str) -> HonorificEntry | None:
    return INDEX.get(normalize_suffix(raw))


def normalize_suffix(raw: str) -> str:
    return str(raw or "").strip().lstrip("-‐").strip().lower()


def is_protected_standalone(word: str) -> bool:
    return re.sub(r"[^a-z]", "", word.lower()) in STANDALONE_PROTECTED_WORDS


def normalize_custom_rules(rules: Iterable[Any] | None) -> dict[str, dict[str, str]]:
    """`ShowPreset.customHonorifics` → `{suffix: {action, replacement}}`; invalid rows raise `ValueError`."""
    normalized: dict[str, dict[str, str]] = {}
    for rule in rules or []:
        if not isinstance(rule, dict):
            raise ValueError("customHonorifics entries must be objects.")
        suffix, action = normalize_suffix(rule.get("suffix", "")), str(rule.get("action") or "")
        if not re.fullmatch(r"[a-z]{1,24}", suffix) or action not in CUSTOM_ACTIONS:
            raise ValueError("customHonorifics need an ASCII suffix and action strip, keep or replaceWith.")
        normalized[suffix] = {"action": action, "replacement": str(rule.get("replacement") or "").strip()}
    return normalized


def parse_honorifics_options(policy: Any, custom_honorifics: Any) -> tuple[str, dict[str, dict[str, str]]] | None:
    """Single validator for Stage 2.5 honorific options; None when no policy is requested (legacy behavior)."""
    if custom_honorifics is not None and not isinstance(custom_honorifics, list):
        raise ValueError("customHonorifics must be a list.")
    rules = normalize_custom_rules(custom_honorifics)
    if policy is None:
        return None
    resolved = POLICY_ALIASES.get(str(policy), str(policy))
    if resolved not in HONORIFICS_POLICIES:
        raise ValueError("honorificsPolicy must be keep, drop or flag.")
    return resolved, rules


def glossary_character_names(glossary: Iterable[Any] | None) -> set[str]:
    """ASCII, capitalized Show Glossary terms/readings in name-like categories."""
    names: set[str] = set()
    for entry in glossary or []:
        if not isinstance(entry, dict) or str(entry.get("category") or "Name").lower() not in ("name", "character", "person"):
            continue
        for value in (entry.get("term"), entry.get("reading")):
            for word in str(value or "").split():
                if re.fullmatch(r"[A-Z][A-Za-z']+", word):
                    names.add(word)
    return names


_HYPHEN_PATTERN = re.compile(r"(?<![\w-])([A-Z][A-Za-z']*)-([a-z]{1,14})(?![\w-])", re.ASCII)
_SPACE_PATTERN = re.compile(r"(?<![\w-])([A-Z][A-Za-z']*) ([a-z]{2,8})(?![\w-])", re.ASCII)


def _text_ranges(text: str) -> list[tuple[int, int]]:
    ranges, pos = [], 0
    for token in tokenize_ass_text(text):
        if token.kind == "text":
            ranges.append((pos, pos + len(token.raw)))
        pos += len(token.raw)
    return ranges


def detect_honorifics(
    text: str,
    *,
    glossary_names: set[str] | None = None,
    custom_rules: dict[str, dict[str, str]] | None = None,
    discovered: Iterable[str] = (),
) -> list[dict[str, Any]]:
    """Spans (offsets into `text`) of name-attached honorifics with their resolved action."""
    names, custom = glossary_names or set(), custom_rules or {}
    extra = discovered if isinstance(discovered, (set, frozenset)) else frozenset(discovered)
    spans: list[dict[str, Any]] = []
    for lo, hi in _text_ranges(text):
        segment = text[lo:hi]
        candidates = [(m, "-") for m in _HYPHEN_PATTERN.finditer(segment)]
        if names:
            candidates += [(m, " ") for m in _SPACE_PATTERN.finditer(segment) if m.group(1) in names]
        for match, joiner in candidates:
            name, suffix = match.group(1), match.group(2).lower()
            if name.lower() in _NON_NAME_PREFIXES or is_protected_standalone(name + suffix):
                continue
            entry = INDEX.get(suffix)
            if suffix in custom:
                tier, source, action = entry.tier if entry else "custom", "custom", custom[suffix]["action"]
            elif entry and (joiner == "-" or entry.tier == "standard"):
                tier, source, action = entry.tier, "lexicon", entry.default_action
            elif joiner == "-" and suffix in extra and name in names:
                tier, source, action = "discovered", "discovered", "flag"
            else:
                continue
            span = {"start": lo + match.start(), "end": lo + match.end(), "name": name, "suffix": suffix, "canonicalSuffix": entry.suffix if entry else suffix,
                    "tier": tier, "action": action, "source": source, "glossaryName": name in names}
            if action == "replaceWith":
                span["replacement"] = custom[suffix]["replacement"]
            spans.append(span)
    spans.sort(key=lambda s: s["start"])
    return [s for i, s in enumerate(spans) if i == 0 or s["start"] >= spans[i - 1]["end"]]


def apply_honorifics_policy(text: str, spans: list[dict[str, Any]], policy: str) -> str:
    """Deterministic `enm` → `eng`: under `drop`, strip/replaceWith spans are rewritten; `flag`/`keep` spans stay."""
    if policy != "drop":
        return text
    out, cursor = [], 0
    for span in spans:
        if span["action"] not in ("strip", "replaceWith"):
            continue
        out.append(text[cursor:span["start"]])
        if span["action"] == "replaceWith" and span.get("replacement"):
            out.append(f"{span['replacement']} {span['name']}")
        else:
            out.append(span["name"])
        cursor = span["end"]
    out.append(text[cursor:])
    return "".join(out)


def strip_honorifics(text: str, **kwargs: Any) -> str:
    return apply_honorifics_policy(text, detect_honorifics(text, **kwargs), "drop")


def discover_honorific_suffixes(
    lines: Iterable[str],
    glossary_names: set[str],
    *,
    min_occurrences: int = AUTO_DISCOVERY_RULES["minOccurrencesPerEpisode"],
) -> list[dict[str, Any]]:
    """Zero-AI `<GlossaryCharacterName>-<suffix>` discovery of suffixes missing from the lexicon."""
    counts: Counter[str] = Counter()
    examples: dict[str, set[str]] = {}
    lo, hi = AUTO_DISCOVERY_RULES["minSuffixLength"], AUTO_DISCOVERY_RULES["maxSuffixLength"]
    for line in lines:
        for start, end in _text_ranges(line):
            for match in _HYPHEN_PATTERN.finditer(line[start:end]):
                name, suffix = match.group(1), match.group(2)
                if (name in glossary_names and lo <= len(suffix) <= hi and suffix not in INDEX
                        and suffix not in EXCLUDED_ENGLISH_COMPOUNDS and not is_protected_standalone(name + suffix)):
                    counts[suffix] += 1
                    examples.setdefault(suffix, set()).add(name)
    return [{"suffix": s, "count": c, "names": sorted(examples[s])}
            for s, c in sorted(counts.items(), key=lambda item: (-item[1], item[0])) if c >= min_occurrences]


def annotate_segments(
    segments: list[dict[str, Any]],
    *,
    policy: str,
    glossary: Iterable[Any] | None = None,
    custom_rules: dict[str, dict[str, str]] | None = None,
) -> list[dict[str, Any]]:
    """Stage 2.5 retention: adds `englishWithHonorifics` + `honorificSpans` to segments whose English carries
    honorifics and, under `drop`, rewrites `englishTranslation` deterministically. Returns discovered suffixes.
    `policy` and `custom_rules` come pre-validated from `parse_honorifics_options`."""
    custom = custom_rules or {}
    names = glossary_character_names(glossary)
    discovered = discover_honorific_suffixes((s.get("englishTranslation") or "" for s in segments), names)
    discovered_suffixes = frozenset(d["suffix"] for d in discovered)
    for seg in segments:
        english = seg.get("englishTranslation") or ""
        spans = detect_honorifics(english, glossary_names=names, custom_rules=custom, discovered=discovered_suffixes)
        if not spans:
            continue
        seg["englishWithHonorifics"] = english
        seg["honorificSpans"] = spans
        seg["englishTranslation"] = apply_honorifics_policy(english, spans, policy)
    return discovered

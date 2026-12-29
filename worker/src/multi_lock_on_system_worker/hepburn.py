"""Canonical ASCII Modified Hepburn shared by every worker path that writes Japanese Romaji.

Used by Stage 2.5 romanization, AI Line Polish, AI Drafts (S-053), the Glossary Auto-Extractor
(S-051), Spoiler-Free Chapters (S-056), the AI Conflict Judge (S-045) and S-057 Bilingual
Karaoke. Rules (AGENTS.md): shi, chi, tsu, fu, j; particles wa/e/o; long vowels ou/uu/ei with no
macrons; n' before vowels or y; tch for っち.

Readings come from cutlet (`use_foreign_spelling=False`) on fugashi + unidic-lite, then pykakasi,
then a pure kana table. The last tier keeps output deterministic without the optional `romanize`
extra; it can only read kana, so kanji it cannot read are reported instead of guessed.
"""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass, field
from typing import Any

# MARK: - ASCII normalization

_MACRONS = str.maketrans(
    {
        "ā": "aa", "ī": "ii", "ū": "uu", "ē": "ei", "ō": "ou",
        "Ā": "Aa", "Ī": "Ii", "Ū": "Uu", "Ē": "Ei", "Ō": "Ou",
        "â": "aa", "î": "ii", "û": "uu", "ê": "ei", "ô": "ou",
    }
)
_ROMAJI_APOSTROPHE = re.compile(r"(?<=[nN])[‘’ʼ´`](?=[aeiouyAEIOUY])")
_ASCII_PUNCTUATION = str.maketrans(
    {
        "、": ",", "。": ".", "・": " ", "「": '"', "」": '"', "『": '"', "』": '"',
        "【": "[", "】": "]", "〔": "(", "〕": ")", "〈": "", "〉": "", "《": "", "》": "",
        "〜": "~", "―": "-", "—": "-", "–": "-", "‐": "-", "ー": "-",
        "‘": "'", "’": "'", "“": '"', "”": '"',
    }
)
_SPACE_RUN = re.compile(r"[ \t]{2,}")


def normalize_ascii_hepburn(text: str) -> str:
    """Fold macrons and circumflexes to doubled vowels (ou/uu/ei) and strip other Latin diacritics.

    Non-Latin script is left in place so callers' script validators still catch leaks, and kana
    keep their dakuten.
    """
    if not text:
        return ""
    folded = unicodedata.normalize("NFKC", text).translate(_MACRONS)
    kept: list[str] = []
    latin = False
    for ch in unicodedata.normalize("NFD", folded):
        if unicodedata.category(ch) == "Mn":
            if latin:
                continue
        else:
            latin = ch.isascii() or unicodedata.name(ch, "").startswith("LATIN ")
        kept.append(ch)
    return _ROMAJI_APOSTROPHE.sub("'", unicodedata.normalize("NFKC", "".join(kept))).strip()


def to_strict_ascii(text: str) -> str:
    """`normalize_ascii_hepburn`, Japanese punctuation folded to ASCII, everything else dropped."""
    folded = normalize_ascii_hepburn(text).translate(_ASCII_PUNCTUATION)
    printable = "".join(ch for ch in folded if " " <= ch <= "~" and ch not in "{}\\")
    return _SPACE_RUN.sub(" ", printable).strip()


# MARK: - Kana table

_VOWELS = "aiueo"
_KANA: dict[str, str] = {
    kana: consonant + vowel
    for consonant, row in (
        ("", "あいうえお"), ("k", "かきくけこ"), ("g", "がぎぐげご"), ("s", "さしすせそ"),
        ("z", "ざじずぜぞ"), ("t", "たちつてと"), ("d", "だぢづでど"), ("n", "なにぬねの"),
        ("h", "はひふへほ"), ("b", "ばびぶべぼ"), ("p", "ぱぴぷぺぽ"), ("m", "まみむめも"),
        ("r", "らりるれろ"),
    )
    for kana, vowel in zip(row, _VOWELS)
}
_KANA.update(
    {
        "し": "shi", "じ": "ji", "ち": "chi", "ぢ": "ji", "つ": "tsu", "づ": "zu", "ふ": "fu",
        "や": "ya", "ゆ": "yu", "よ": "yo", "わ": "wa", "ゐ": "i", "ゑ": "e", "を": "o", "ん": "n",
        "ゔ": "vu", "ゕ": "ka", "ゖ": "ke", "ぁ": "a", "ぃ": "i", "ぅ": "u", "ぇ": "e", "ぉ": "o",
        "ゃ": "ya", "ゅ": "yu", "ょ": "yo", "ゎ": "wa", "ヷ": "va", "ヸ": "vi", "ヹ": "ve", "ヺ": "vo",
    }
)
_SMALL_Y = {"ゃ": "a", "ゅ": "u", "ょ": "o"}
_SMALL_VOWEL = {"ぁ": "a", "ぃ": "i", "ぅ": "u", "ぇ": "e", "ぉ": "o", "ゎ": "wa"}
_PALATAL = ("shi", "chi", "ji")
_NO_ONSET = frozenset({*_SMALL_Y, *_SMALL_VOWEL, "っ", "ー", "ん"})
_PARTICLES = {"は": "wa", "へ": "e", "を": "o"}

_KANA_CLASS = "ぁ-ゖァ-ヺー"
_KANJI_CLASS = "㐀-䶿一-鿿豈-﫿々〆ヵヶ"
_KANA_RUN = re.compile(f"[{_KANA_CLASS}]+")
_KANJI_RUN = re.compile(f"[{_KANJI_CLASS}]+")
_KANA_SPLIT = re.compile(f"[{_KANA_CLASS}]+|[^{_KANA_CLASS}]+")


def _hira(text: str) -> str:
    return "".join(chr(ord(ch) - 0x60) if "ァ" <= ch <= "ヶ" else ch for ch in text)


def _mora_romaji(mora: str) -> str:
    """Romaji for one mora: a kana plus optional small kana and a leading or trailing っ."""
    hira = _hira(mora)
    core = hira.strip("っ")
    roman = _KANA.get(core[:1], "")
    for small in core[1:]:
        if not roman:
            break
        if small in _SMALL_Y:
            stem = roman[:-1]
            roman = stem + _SMALL_Y[small] if roman in _PALATAL else stem + "y" + _SMALL_Y[small]
        elif small in _SMALL_VOWEL:
            vowel = _SMALL_VOWEL[small]
            if roman == "u":
                stem = "w"
            elif roman == "i":
                stem = "y"
            elif roman in ("ku", "gu") and vowel in ("a", "i", "e", "o"):
                stem = roman[0] + "w"
            else:
                stem = roman[:-1]
            roman = stem + vowel
    if hira.startswith("っ") and roman and roman[0] not in _VOWELS:
        roman = ("t" if roman.startswith("ch") else roman[0]) + roman
    return roman


def _last_vowel(previous: str) -> str:
    return previous[-1] if previous[-1:] in tuple(_VOWELS) else ""


def split_morae(kana: str) -> list[str]:
    """Split kana into morae: digraphs (きゃ, しゃ, ちょ, ファ) stay whole, っ joins the next mora
    (or the previous one at the end), and ん and ー stand alone."""
    morae: list[str] = []
    geminate = ""
    for ch in kana:
        hira = _hira(ch)
        if hira == "っ":
            geminate += ch
        elif (hira in _SMALL_Y or hira in _SMALL_VOWEL) and morae and not geminate:
            morae[-1] += ch
        else:
            morae.append(geminate + ch)
            geminate = ""
    if geminate:
        if morae:
            morae[-1] += geminate
        else:
            morae.append(geminate)
    return morae


def romanize_morae(morae: list[str]) -> list[str]:
    """Romaji per mora with ー repeating the previous vowel and n' before vowels or y."""
    roman = [_mora_romaji(mora) for mora in morae]
    for i, mora in enumerate(morae):
        if _hira(mora).strip("っ") == "ー" and i:
            roman[i] = _last_vowel(roman[i - 1])
    for i in range(len(morae) - 1):
        if _hira(morae[i]) == "ん" and roman[i + 1][:1] in ("a", "i", "u", "e", "o", "y"):
            roman[i] = "n'"
    return roman


def kana_to_hepburn(text: str) -> str:
    """Romanize every kana run with the Modified Hepburn table; other characters pass through."""
    return _KANA_RUN.sub(lambda m: "".join(romanize_morae(split_morae(m.group()))), text or "")


# MARK: - Ruby / ateji markup


@dataclass(frozen=True)
class RubyMark:
    start: int
    end: int
    base: str
    reading: str


# ｜base《reading》 or ｜base(reading) take any base (ateji); 漢字(かな) / 漢字《かな》 need kana readings.
_RUBY = re.compile(
    r"[|｜](?P<xb>[^|｜《》()（）\s]+)[《(（](?P<xr>[^《》()（）]+)[》)）]"
    f"|(?P<b>[{_KANJI_CLASS}]+)[《(（](?P<r>[{_KANA_CLASS}]+)[》)）]"
)


def parse_ruby(text: str) -> tuple[str, list[RubyMark]]:
    """Strip ruby markup, returning the display text and the marks with their offsets in it."""
    pieces: list[str] = []
    marks: list[RubyMark] = []
    cursor = length = 0
    for match in _RUBY.finditer(text or ""):
        before = text[cursor : match.start()]
        pieces.append(before)
        length += len(before)
        base = match.group("xb") or match.group("b")
        reading = (match.group("xr") or match.group("r")).strip()
        marks.append(RubyMark(length, length + len(base), base, reading))
        pieces.append(base)
        length += len(base)
        cursor = match.end()
    pieces.append((text or "")[cursor:])
    return "".join(pieces), marks


def apply_ruby_readings(text: str) -> str:
    """Replace each ruby base with its reading so the reading drives Romaji."""
    return _RUBY.sub(lambda m: (m.group("xr") or m.group("r")).strip(), text or "")


# MARK: - Backends

_UNSET: Any = object()
_cutlet_cache: Any = _UNSET
_tagger_cache: Any = _UNSET
_kakasi_cache: Any = _UNSET


def _cutlet() -> Any:
    global _cutlet_cache
    if _cutlet_cache is _UNSET:
        try:
            import cutlet  # type: ignore[import-not-found]

            try:
                katsu = cutlet.Cutlet(use_foreign_spelling=False)
            except TypeError:
                katsu = cutlet.Cutlet()
                katsu.use_foreign_spelling = False
            katsu.use_wo = False  # particle を is "o"
            katsu.exceptions = {}  # no "Tokyo"/"bento" spellings: long vowels stay ou/uu/ei
            _cutlet_cache = katsu
        except Exception:
            _cutlet_cache = None
    return _cutlet_cache


def _tagger() -> Any:
    global _tagger_cache
    if _tagger_cache is _UNSET:
        tagger = getattr(_cutlet(), "tagger", None)
        if tagger is None:
            try:
                import fugashi  # type: ignore[import-not-found]

                tagger = fugashi.Tagger()
            except Exception:
                tagger = None
        _tagger_cache = tagger
    return _tagger_cache


def _kakasi() -> Any:
    global _kakasi_cache
    if _kakasi_cache is _UNSET:
        try:
            import pykakasi  # type: ignore[import-not-found]

            _kakasi_cache = pykakasi.kakasi()
        except Exception:
            _kakasi_cache = None
    return _kakasi_cache


def romanization_backend() -> str:
    """The reading source in use: cutlet, fugashi, pykakasi or kana (table only)."""
    if _cutlet() is not None:
        return "cutlet"
    if _tagger() is not None:
        return "fugashi"
    return "pykakasi" if _kakasi() is not None else "kana"


def romanize_japanese(text: str, *, capitalize: bool = True, names: dict[str, str] | None = None) -> str:
    """Japanese to ASCII Modified Hepburn; "" when some kanji cannot be read by any backend.
    `names` holds the Romaji of known names from `glossary_readings`."""
    source = apply_ruby_readings(text).strip()
    if not source:
        return ""
    if names:
        source = text = _with_known_names(source, names)
    roman = ""
    katsu = _cutlet()
    if katsu is not None:
        try:
            roman = str(katsu.romaji(source, capitalize=capitalize))
        except Exception:
            roman = ""
    if not roman:
        line = segment_syllables(text)
        roman = "" if line.unread else line.romaji
    # cutlet spells っち across word boundaries as "cch"; Hepburn uses "tch".
    roman = to_strict_ascii(roman).replace("cch", "tch")
    return roman[:1].upper() + roman[1:] if capitalize else roman


# MARK: - Show Glossary names

_NAME_CATEGORIES = frozenset({"name", "character", "person"})
_GLOSSARY_SPLIT = re.compile(r"[/,、;|()\[\]【】「」]+")
_NAME_SPACE = re.compile(r"[\s・=＝]+")
_JAPANESE_NAME = re.compile(f"[{_KANJI_CLASS}{_KANA_CLASS}\\s・=＝]+")
_KANA_NAME = re.compile(f"[{_KANA_CLASS}\\s・=＝]+")
_HEPBURN_NAME = re.compile(
    r"(?:(?:([kgsztdhbpmrjf])\1|t?ch|s?sh|t?ts|[kgnhbpmr]y|[kgsztdnhbpmrjfwyv])?[aiueo]|n'?|[ -])+", re.I
)


def _same_sound(romaji: str) -> str:
    """Folds what spellings of one reading differ in: case, spaces and long o and u."""
    return re.sub(r"o[uo]", "o", re.sub(r"[^a-z]", "", romaji.lower())).replace("uu", "u")


def _latin_name(surface: str, romaji: str) -> str:
    """The Latin reading of the glossary, or that of the dictionary where only long vowels differ (Tokyo, Toukyou)."""
    known = romanize_japanese(surface, capitalize=False)
    return known.lower() if known and _same_sound(known) == _same_sound(romaji) else romaji


def glossary_readings(glossary: Any) -> dict[str, str]:
    """Romaji for the Japanese names of a Show Glossary, by the name as it is written.

    A reading in kana counts for every entry, and one in Latin letters when it is Hepburn. The term itself is only a
    reading for people (`Hana` for 花), because other terms are translations (`Rooftop Observatory` for 屋上観測所).
    Names in kana are their own reading (`Rokkuon` for ロックオン, whatever the term says). Family and given names count on
    their own too, when the entry separates them.
    """
    readings: dict[str, str] = {}
    for entry in glossary or []:
        if not isinstance(entry, dict):
            continue
        category = str(entry.get("category") or "Name").strip().lower()
        term, reading = (
            [part.strip() for part in _GLOSSARY_SPLIT.split(unicodedata.normalize("NFKC", str(entry.get(key) or "")))]
            for key in ("term", "reading")
        )
        surfaces = [p for p in (*term, *reading) if _JAPANESE_NAME.fullmatch(p) and (len(p) > 1 or _KANJI_RUN.search(p))]
        if not surfaces:
            continue
        kana = next((p for p in (*reading, *term) if p and _KANA_NAME.fullmatch(p)), "")
        latin = next((
            p for p in map(normalize_ascii_hepburn, [*reading, *(term if category in _NAME_CATEGORIES else ())])
            if p and _HEPBURN_NAME.fullmatch(p)
        ), "")
        for surface in surfaces:
            words = [word for word in _NAME_SPACE.split(surface) if word]
            own = kana if _KANJI_RUN.search(surface) else surface
            order = [kana_to_hepburn(_hira(word)) for word in _NAME_SPACE.split(own) if word] if own else latin.split()
            if not order:
                continue
            if not own and len(order) == 2 and category in _NAME_CATEGORIES:
                # Cast lists write the given name first, and Japanese writes it last.
                parts = words if len(words) == 2 else ["".join(words)]
                heard = [_same_sound(romanize_japanese(part)) for part in parts]
                order = max((order, order[::-1]), key=lambda names: sum((
                    heard[0].startswith(_same_sound(names[0])), heard[-1].endswith(_same_sound(names[1])),
                )))
            if len(words) == len(order):
                order = order if own else [_latin_name(word, romaji) for word, romaji in zip(words, order)]
            elif not own:
                order = _latin_name("".join(words), " ".join(order)).split()
            if category != "term":
                order = [romaji[:1].upper() + romaji[1:] for romaji in order]
            if len(words) == len(order):
                for word, romaji in zip(words, order):
                    readings.setdefault(word, romaji)
            for joined in ("".join(words), "・".join(words)):
                readings.setdefault(joined, " ".join(order))
    return readings


def _with_known_names(text: str, names: dict[str, str]) -> str:
    """Writes known names in Romaji, where they stand as words of their own: 花 in 花が, never in 花火."""
    if not any(name in text for name in names):
        return text
    words = [word for word in _words(text) if word.kind == "word"]
    starts, ends = {word.start: word for word in words}, {word.end: word for word in words}
    one_script = re.compile(f"[{_KANJI_CLASS}]{{2}}|[ァ-ヺー]{{2}}")
    ordered = sorted(names, key=len, reverse=True)
    out, at, after_name = "", 0, False

    def stands_alone(start: int, end: int) -> bool:
        if start not in starts or end not in ends:
            return False
        before, after = ends.get(start), starts.get(end)
        touches_before = not after_name and start > 0 and one_script.match(text, start - 1)
        touches_after = end < len(text) and one_script.match(text, end - 1)
        is_long = end - start > 1
        # 優花里 is not 優 and the name 花里, but 隊長花里 and 花里先生 are two words each.
        if touches_before and not (is_long and before is not None and before.end - before.start > 1):
            return False
        return not touches_after or (after is not None and (
            after.pos1 == "接尾辞" or any(text.startswith(name, end) for name in ordered)
            or (is_long and after.end - after.start > 1)
        ))

    while at < len(text):
        name = next((n for n in ordered if text.startswith(n, at) and stands_alone(at, at + len(n))), None)
        piece = names[name] if name else text[at]
        if out[-1:].isascii() and out[-1:].isalnum() and piece[0].isascii() and piece[0].isalnum() and (name or after_name):
            out += " "
        out += piece
        at += len(name) if name else 1
        after_name = name is not None
    return out


# MARK: - Karaoke syllable segmentation


@dataclass
class _Word:
    start: int
    end: int
    kind: str  # word | punct | space | latin
    reading: str = ""
    particle: str = ""
    joins: bool = False
    pos1: str = ""
    pos2: str = ""


@dataclass
class _Slot:
    surface: str
    hira: str
    group: int | None
    word_start: bool
    particle: str = ""


@dataclass
class _Atom:
    kind: str  # punct | space | latin | unread
    surface: str
    word_start: bool
    group: int | None = None


@dataclass
class SegmentedLine:
    japanese: str
    syllables: list[dict[str, Any]]
    ruby_spans: list[dict[str, Any]]
    unread: list[str] = field(default_factory=list)

    @property
    def romaji(self) -> str:
        return join_romaji(self.syllables)


_PLAIN_RUN = re.compile(
    rf"\s+|[ァ-ヺ][ァ-ヺー]*|[ぁ-ゖー]+|[{_KANJI_CLASS}]+|[A-Za-z0-9'Ａ-Ｚａ-ｚ０-９]+|.", re.S
)
_OPENING = frozenset("「『（(【〔〈《\"“‘[")
_FALLBACK_PARTICLES = frozenset("はへをのがにともでやかねよ")


def join_romaji(syllables: list[dict[str, Any]]) -> str:
    text = "".join((" " if s.get("spaceBefore") else "") + str(s.get("romaji") or "") for s in syllables)
    return _SPACE_RUN.sub(" ", text).strip()


def _classify(surface: str) -> str:
    if surface.isspace():
        return "space"
    folded = unicodedata.normalize("NFKC", surface)
    if folded.isascii() and any(ch.isalnum() for ch in folded):
        return "latin"
    if all(unicodedata.category(ch)[0] in "PSZ" for ch in surface):
        return "punct"
    return "word"


def _cutlet_joins(prev: _Word | None, word: _Word, surface: str) -> bool:
    """cutlet's spacing rules: お酒 -> osake, 思えば -> omoeba, 飲みたい -> nomitai."""
    if prev is None or prev.kind != "word" or word.kind != "word":
        return False
    return (
        prev.pos1 == "接頭辞"
        or word.pos1 == "接尾辞"
        or word.pos2 == "接続助詞"
        or (prev.pos1 in ("動詞", "助動詞", "形容詞") and word.pos1 == "助動詞" and surface != "です")
    )


def _tagged_words(base: str, tagger: Any) -> list[_Word] | None:
    words: list[_Word] = []
    cursor = 0
    prev: _Word | None = None
    for node in tagger(base):
        surface = node.surface
        if not surface:
            continue
        at = base.find(surface, cursor)
        if at < 0:
            return None
        if at > cursor:
            words.extend(_plain_words(base, cursor, at))
            prev = words[-1]
        feature = node.feature
        pos1 = str(getattr(feature, "pos1", "") or "")
        kind = "space" if pos1 == "空白" else "punct" if pos1 == "補助記号" else _classify(surface)
        kana = str(getattr(feature, "kana", "") or "")
        if kana in ("", "*") and _KANA_RUN.fullmatch(surface):
            kana = surface
        word = _Word(
            at, at + len(surface), kind, _hira(kana) if kana != "*" else "",
            particle=_PARTICLES.get(surface, "") if pos1 == "助詞" else "",
            pos1=pos1, pos2=str(getattr(feature, "pos2", "") or ""),
        )
        word.joins = _cutlet_joins(prev, word, surface)
        words.append(word)
        prev = word
        cursor = word.end
    if cursor < len(base):
        words.extend(_plain_words(base, cursor, len(base)))
    return words


def _plain_words(base: str, start: int, end: int) -> list[_Word]:
    """Character-class runs with kana readings only (pykakasi fills kanji readings when present)."""
    words: list[_Word] = []
    kakasi = _kakasi()
    chunks: list[tuple[int, int, str]] = []
    if kakasi is not None:
        cursor = start
        try:
            for token in kakasi.convert(base[start:end]):
                orig = str(token.get("orig") or "")
                at = base.find(orig, cursor, end) if orig else -1
                if at < 0:
                    continue
                if at > cursor:
                    chunks.extend((m.start() + cursor, m.end() + cursor, "") for m in _PLAIN_RUN.finditer(base[cursor:at]))
                chunks.append((at, at + len(orig), str(token.get("hira") or "")))
                cursor = at + len(orig)
        except Exception:
            chunks, cursor = [], start
        chunks.extend((m.start() + cursor, m.end() + cursor, "") for m in _PLAIN_RUN.finditer(base[cursor:end]))
    else:
        chunks = [(m.start() + start, m.end() + start, "") for m in _PLAIN_RUN.finditer(base[start:end])]

    prev: _Word | None = None
    for s, e, reading in chunks:
        surface = base[s:e]
        kind = _classify(surface)
        if not reading and _KANA_RUN.fullmatch(surface):
            reading = _hira(surface)
        word = _Word(s, e, kind, reading if kind == "word" else "")
        if kind == "word" and _KANA_RUN.fullmatch(surface) and prev is not None and prev.kind == "word":
            if surface in _PARTICLES:
                word.particle = _PARTICLES[surface]
            elif not (len(surface) == 1 and surface in _FALLBACK_PARTICLES):
                # Okurigana after kanji, a word-final っ or a lone ending continues the word.
                tail = base[prev.end - 1 : prev.end]
                word.joins = bool(_KANJI_RUN.fullmatch(tail)) or tail in "っッ" or len(surface) == 1
        words.append(word)
        prev = word
    return words


def _words(base: str) -> list[_Word]:
    tagger = _tagger()
    if tagger is not None:
        try:
            tagged = _tagged_words(base, tagger)
        except Exception:
            tagged = None
        if tagged is not None:
            return tagged
    return _plain_words(base, 0, len(base))


def _dictionary_reading(text: str) -> str:
    """Hiragana reading for a standalone kanji fragment, or "" when no backend can read it."""
    tagger = _tagger()
    if tagger is not None:
        try:
            parts = []
            for node in tagger(text):
                kana = str(getattr(node.feature, "kana", "") or "")
                if kana in ("", "*"):
                    return ""
                parts.append(_hira(kana))
            return "".join(parts)
        except Exception:
            return ""
    words = _plain_words(text, 0, len(text))
    if all(w.reading for w in words if w.kind == "word"):
        return "".join(w.reading for w in words)
    return ""


def _word_parts(word: _Word, base: str) -> list[tuple[int, int, str, str]]:
    """Split a word into kana runs and kanji groups, aligning the reading around okurigana."""
    if word.kind != "word":
        return [(word.start, word.end, word.kind, "")]
    surface = base[word.start : word.end]
    runs = [
        (word.start + m.start(), word.start + m.end(), bool(_KANA_RUN.fullmatch(m.group())))
        for m in _KANA_SPLIT.finditer(surface)
    ]
    if all(kana for _, _, kana in runs):
        return [(s, e, "kana", "") for s, e, _ in runs]
    if word.reading:
        pattern = "".join(re.escape(_hira(base[s:e])) if kana else "(.+?)" for s, e, kana in runs)
        match = re.fullmatch(pattern, word.reading)
        if match is None:
            return [(word.start, word.end, "group", word.reading)]
        readings = iter(match.groups())
        return [(s, e, "kana", "") if kana else (s, e, "group", next(readings)) for s, e, kana in runs]
    return [(s, e, "kana" if kana else "unread", "") for s, e, kana in runs]


def _reading_items(reading: str, group: int, word_start: bool) -> list[_Slot | _Atom]:
    items: list[_Slot | _Atom] = []
    for match in _KANA_SPLIT.finditer(reading):
        run = match.group()
        if _KANA_RUN.fullmatch(run):
            items.extend(_Slot(ch, _hira(ch), group, word_start and not items) for ch in run)
        elif run.strip():
            items.append(_Atom("latin", run.strip(), word_start and not items, group))
    return items


def _line_items(base: str, marks: list[RubyMark]) -> tuple[list[_Slot | _Atom], list[dict[str, Any]]]:
    spans: list[dict[str, Any]] = []
    items: list[_Slot | _Atom] = []
    mark_at = {p: i for i, mark in enumerate(marks) for p in range(mark.start, mark.end)}
    emitted: set[int] = set()

    def add_span(text: str, reading: str, kind: str, word_start: bool) -> None:
        spans.append({"base": text, "reading": reading, "kind": kind})
        items.extend(_reading_items(reading, len(spans) - 1, word_start))

    for word in _words(base):
        word_start = not word.joins
        for start, end, kind, reading in _word_parts(word, base):
            p = start
            while p < end:
                mi = mark_at.get(p)
                if mi is not None:
                    mark = marks[mi]
                    if mi not in emitted:
                        emitted.add(mi)
                        # Prefer the in-context reading (走る -> はし) over a standalone lookup (そう).
                        exact = kind == "group" and (mark.start, mark.end) == (start, end)
                        dictionary = reading if exact else _dictionary_reading(mark.base)
                        ateji = bool(dictionary) and dictionary != _hira(mark.reading)
                        add_span(mark.base, mark.reading, "ateji" if ateji else "ruby", word_start)
                        word_start = False
                    p = max(p + 1, mark.end)
                    continue
                q = p
                while q < end and q not in mark_at:
                    q += 1
                text = base[p:q]
                if kind == "kana":
                    particle = word.particle if q - p == 1 else ""
                    items.extend(
                        _Slot(ch, _hira(ch), None, word_start and i == 0, particle) for i, ch in enumerate(text)
                    )
                elif kind == "group":
                    fragment = reading if (p, q) == (start, end) else _dictionary_reading(text)
                    if fragment:
                        add_span(text, _hira(fragment), "reading", word_start)
                    else:
                        items.append(_Atom("unread", text, word_start))
                else:
                    items.append(_Atom(kind, text, word_start))
                word_start = False
                p = q
    return items, spans


def _latin_morae(text: str) -> int:
    lowered = to_strict_ascii(text).lower()
    return max(1, len(re.findall(r"[aeiouy]+", lowered)) + len(re.findall(r"[0-9]", lowered)))


def segment_syllables(text: str) -> SegmentedLine:
    """Segment one lyric line into karaoke syllables (one mora each, っ-geminates two).

    Ruby bases (explicit `漢字(かな)`, `漢字《かな》`, `｜base《reading》` or implicit dictionary
    readings for kanji) render once on the Japanese line while their reading morae carry the
    timing and the Romaji. Punctuation and spaces are zero-weight syllables.
    """
    base, marks = parse_ruby(text)
    items, spans = _line_items(base, marks)
    syllables: list[dict[str, Any]] = []
    nasal: set[int] = set()
    kana_syllable: set[int] = set()
    unread: list[str] = []
    pending_space = False
    suppress_space = False

    def has_romaji() -> bool:
        return any(s["romaji"] for s in syllables)

    def emit(surface: str, romaji: str, morae: int, group: int | None, space: bool) -> int:
        nonlocal pending_space, suppress_space
        spaced = space and not suppress_space and has_romaji()
        syllables.append(
            {"text": surface, "romaji": romaji, "moraCount": morae, "durationCs": 0,
             "rubyIndex": group, "spaceBefore": spaced}
        )
        if romaji:
            pending_space = suppress_space = False
        return len(syllables) - 1

    i = 0
    while i < len(items):
        item = items[i]
        if isinstance(item, _Atom):
            if item.kind == "space":
                emit(item.surface, "", 0, item.group, False)
                pending_space, suppress_space = True, False
            elif item.kind == "punct":
                opening = item.surface[:1] in _OPENING
                # Spaces are explicit atoms. A punctuation run stays attached, even when
                # the dictionary splits it into separate tokens or treats a quote as opening.
                previous = items[i - 1] if i else None
                space = isinstance(previous, _Atom) and previous.kind == "space"
                emit(item.surface, to_strict_ascii(item.surface), 0, item.group, space)
                pending_space, suppress_space = not opening, opening
            elif item.kind == "latin":
                previous = items[i - 1] if i else None
                space = not isinstance(previous, _Atom) or previous.kind not in ("punct", "latin")
                emit(item.surface, to_strict_ascii(item.surface), _latin_morae(item.surface), item.group, space)
            else:
                unread.append(item.surface)
                emit(item.surface, "", 2 * len(item.surface), item.group, item.word_start or pending_space)
            i += 1
            continue

        slots = [item]
        j = i + 1
        if item.hira == "っ":
            nxt = items[j] if j < len(items) else None
            if (isinstance(nxt, _Slot) and nxt.group == item.group and not nxt.word_start
                    and nxt.hira not in _NO_ONSET):
                slots.append(nxt)
                j += 1
            elif syllables and len(syllables) - 1 in kana_syllable and syllables[-1]["rubyIndex"] == item.group:
                syllables[-1]["text"] += item.surface
                syllables[-1]["moraCount"] += 1
                i = j
                continue
        while (j < len(items) and isinstance(items[j], _Slot) and items[j].group == item.group
               and (items[j].hira in _SMALL_Y or items[j].hira in _SMALL_VOWEL)):
            slots.append(items[j])
            j += 1
        surface = "".join(s.surface for s in slots)
        hira = "".join(s.hira for s in slots)
        if item.particle and len(slots) == 1:
            romaji = item.particle
        elif hira == "ー":
            romaji = _last_vowel(syllables[-1]["romaji"]) if syllables else ""
        else:
            romaji = _mora_romaji(hira)
        morae = 2 if hira.startswith("っ") and len(hira) > 1 else 1
        index = emit(surface, romaji, morae, item.group, item.word_start or pending_space)
        kana_syllable.add(index)
        if hira == "ん":
            nasal.add(index)
        i = j

    for index in nasal:
        if index + 1 < len(syllables):
            nxt = syllables[index + 1]
            if not nxt["spaceBefore"] and nxt["romaji"][:1] in ("a", "i", "u", "e", "o", "y"):
                syllables[index]["romaji"] = "n'"

    for group, span in enumerate(spans):
        members = [k for k, s in enumerate(syllables) if s["rubyIndex"] == group]
        span["firstSyllable"] = members[0] if members else len(syllables)
        span["syllableCount"] = len(members)
    return SegmentedLine(base, syllables, spans, unread)

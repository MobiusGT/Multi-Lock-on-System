from __future__ import annotations

import pytest

from multi_lock_on_system_worker import hepburn
from multi_lock_on_system_worker.hepburn import (
    RubyMark,
    apply_ruby_readings,
    glossary_readings,
    kana_to_hepburn,
    normalize_ascii_hepburn,
    parse_ruby,
    romanization_backend,
    romanize_japanese,
    segment_syllables,
    split_morae,
)

_MACRON_CHARS = set("āīūēōĀĪŪĒŌâîûêô")


@pytest.fixture
def cutlet_tier() -> None:
    """The canonical tier needs the worker `romanize` extra (cutlet + fugashi + unidic-lite)."""
    pytest.importorskip("cutlet")
    pytest.importorskip("fugashi")
    assert romanization_backend() == "cutlet"


def _force_tier(monkeypatch: pytest.MonkeyPatch, tier: str) -> None:
    """Pins the backend caches so a lower fallback tier runs; monkeypatch restores them afterwards."""
    monkeypatch.setattr(hepburn, "_cutlet_cache", None)
    monkeypatch.setattr(hepburn, "_tagger_cache", hepburn._UNSET if tier == "fugashi" else None)
    if tier == "kana":
        monkeypatch.setattr(hepburn, "_kakasi_cache", None)
    assert romanization_backend() == tier


# MARK: - Canonical cutlet tier


@pytest.mark.parametrize(
    ("japanese", "romaji"),
    [
        ("私は東京へ行きます", "Watakushi wa Toukyou e ikimasu"),
        ("本を読む", "Hon o yomu"),
        ("学校へ行こう", "Gakkou e ikou"),
    ],
)
@pytest.mark.usefixtures("cutlet_tier")
def test_cutlet_tier_spells_particles_wa_e_o(japanese: str, romaji: str) -> None:
    assert romanize_japanese(japanese) == romaji


@pytest.mark.usefixtures("cutlet_tier")
def test_cutlet_tier_drops_tokyo_exception_for_canonical_long_vowels() -> None:
    # cutlet ships "Tokyo"/"bento" exception spellings; AGENTS.md requires ou/uu/ei with no macrons.
    assert romanize_japanese("東京") == "Toukyou"
    roman = romanize_japanese("勉強は空気、先生")
    assert roman == "Benkyou wa kuuki, sensei"
    assert roman.isascii() and not _MACRON_CHARS & set(roman)
    assert romanize_japanese("大きい") == "Ookii"
    assert romanize_japanese("ぎゅうにゅう") == "Gyuunyuu"


@pytest.mark.parametrize(
    ("japanese", "romaji"),
    [("全員", "Zen'in"), ("原因", "Gen'in"), ("本屋", "Hon'ya"), ("金曜日", "Kin'you hi")],
)
@pytest.mark.usefixtures("cutlet_tier")
def test_cutlet_tier_marks_syllabic_n_before_vowels_and_y(japanese: str, romaji: str) -> None:
    assert romanize_japanese(japanese) == romaji


@pytest.mark.usefixtures("cutlet_tier")
def test_cutlet_tier_spells_geminate_chi_as_tch() -> None:
    roman = romanize_japanese("抹茶とぼっちゃんのマッチ")
    assert roman == "Matcha to botchan no matchi"
    assert "cch" not in roman.lower()
    assert romanize_japanese("ちょっと待って") == "Chotto matte"


@pytest.mark.usefixtures("cutlet_tier")
def test_capitalize_flag_only_touches_the_first_letter() -> None:
    assert romanize_japanese("本を読む", capitalize=False) == "hon o yomu"
    assert romanize_japanese("") == ""


# MARK: - Kana table and ASCII normalization


def test_kana_table_uses_modified_hepburn_consonants_and_keeps_dakuten_rows() -> None:
    assert kana_to_hepburn("しちつふじぢづ") == "shichitsufujijizu"
    assert kana_to_hepburn("がぎぐげご ざじずぜぞ だぢづでど ばびぶべぼ ぱぴぷぺぽ") == (
        "gagigugego zajizuzezo dajizudedo babibubebo papipupepo"
    )
    assert kana_to_hepburn("ジェット ファイト ティー") == "jetto faito tii"
    assert kana_to_hepburn("らーめん") == "raamen"


def test_kana_table_spells_n_apostrophe_and_tch() -> None:
    assert kana_to_hepburn("きんえん しんよう") == "kin'en shin'you"
    assert kana_to_hepburn("まっちゃ ぼっちゃん") == "matcha botchan"
    assert kana_to_hepburn("がっこう") == "gakkou"


def test_split_morae_keeps_digraphs_whole_and_attaches_sokuon() -> None:
    assert split_morae("ちょっと") == ["ちょ", "っと"]
    assert split_morae("きゃっぷっ") == ["きゃ", "っぷっ"]
    assert split_morae("ファイト") == ["ファ", "イ", "ト"]


def test_normalize_ascii_hepburn_folds_macrons_but_preserves_kana_dakuten() -> None:
    # Latin diacritics fold to doubled vowels; non-Latin script keeps its combining marks so
    # callers' script validators still see ガ/パ, never a stripped カ/ハ.
    assert normalize_ascii_hepburn("ガンダム パズル Tōkyō café sensē") == "ガンダム パズル Toukyou cafe sensei"
    assert normalize_ascii_hepburn("Ōsaka Kyōto kūki") == "Ousaka Kyouto kuuki"
    assert normalize_ascii_hepburn("hon’ya") == "hon'ya"


# MARK: - Ruby and ateji markup


def test_parse_ruby_accepts_parenthesis_double_angle_and_bar_forms() -> None:
    display, marks = parse_ruby("雨(あめ)が降る、運命《さだめ》と走(はし)る ｜本気《マジ》")
    assert display == "雨が降る、運命と走る 本気"
    assert marks == [
        RubyMark(0, 1, "雨", "あめ"),
        RubyMark(5, 7, "運命", "さだめ"),
        RubyMark(8, 9, "走", "はし"),
        RubyMark(11, 13, "本気", "マジ"),
    ]
    assert apply_ruby_readings("運命《さだめ》と走(はし)る ｜本気《マジ》") == "さだめとはしる マジ"


def test_parse_ruby_ignores_non_kana_parentheticals_without_a_bar() -> None:
    display, marks = parse_ruby("東京(Tokyo)と京都（きょうと）")
    assert display == "東京(Tokyo)と京都"
    assert marks == [RubyMark(10, 12, "京都", "きょうと")]


@pytest.mark.usefixtures("cutlet_tier")
def test_segment_syllables_flags_ateji_when_the_reading_differs_from_the_dictionary() -> None:
    line = segment_syllables("運命《さだめ》を信じて")
    assert line.japanese == "運命を信じて"
    assert line.romaji == "sadame o shinjite"
    assert line.ruby_spans[0] == {
        "base": "運命", "reading": "さだめ", "kind": "ateji", "firstSyllable": 0, "syllableCount": 3,
    }
    assert [(s["text"], s["romaji"], s["rubyIndex"]) for s in line.syllables[:4]] == [
        ("さ", "sa", 0), ("だ", "da", 0), ("め", "me", 0), ("を", "o", None),
    ]

    explicit = segment_syllables("｜本気《マジ》で")
    assert explicit.ruby_spans[0]["kind"] == "ateji"
    assert explicit.romaji == "maji de"


@pytest.mark.usefixtures("cutlet_tier")
def test_segment_syllables_keeps_matching_ruby_as_plain_ruby() -> None:
    rain = segment_syllables("雨(あめ)が降る")
    assert rain.japanese == "雨が降る"
    assert rain.romaji == "ame ga furu"
    assert rain.ruby_spans[0]["kind"] == "ruby"

    # 走(はし)る: the in-context reading (はしる) wins over the standalone 走 lookup (そう), so it is not ateji.
    run = segment_syllables("走(はし)る")
    assert run.japanese == "走る"
    assert run.romaji == "hashiru"
    assert run.ruby_spans == [
        {"base": "走", "reading": "はし", "kind": "ruby", "firstSyllable": 0, "syllableCount": 2},
    ]
    assert [(s["text"], s["rubyIndex"]) for s in run.syllables] == [("は", 0), ("し", 0), ("る", None)]
    assert not run.unread


@pytest.mark.usefixtures("cutlet_tier")
def test_segment_syllables_counts_sokuon_as_two_morae() -> None:
    line = segment_syllables("ちょっと待って")
    assert [(s["text"], s["romaji"], s["moraCount"]) for s in line.syllables] == [
        ("ちょ", "cho", 1), ("っと", "tto", 2), ("ま", "ma", 1), ("って", "tte", 2),
    ]
    assert line.romaji == "chotto matte"


# MARK: - Fallback tiers


@pytest.mark.parametrize("tier", ["fugashi", "pykakasi"])
def test_dictionary_fallback_tiers_still_read_kanji(monkeypatch: pytest.MonkeyPatch, tier: str) -> None:
    pytest.importorskip(tier)
    _force_tier(monkeypatch, tier)
    assert romanize_japanese("東京へ行く") == "Toukyou e iku"
    assert romanize_japanese("走(はし)る") == "Hashiru"


def test_kana_tier_reports_unread_kanji_instead_of_guessing(monkeypatch: pytest.MonkeyPatch) -> None:
    _force_tier(monkeypatch, "kana")
    assert romanize_japanese("東京へ行く") == ""
    assert segment_syllables("東京へ行く").unread == ["東京", "行"]
    # Ruby readings and plain kana stay fully deterministic without the romanize extra.
    assert romanize_japanese("東京(とうきょう)へ行(い)く") == "Toukyou e iku"
    assert romanize_japanese("きんえん ちょっと まっちゃ") == "Kin'en chotto matcha"
    assert romanize_japanese("ガンダム") == "Gandamu"


# MARK: - Show Glossary names


def test_glossary_readings_by_kana_hepburn_and_name_order(cutlet_tier: None) -> None:
    def names(term: str, reading: str = "", category: str = "Name") -> dict[str, str]:
        return glossary_readings([{"term": term, "reading": reading, "category": category}])

    assert names("朝霧 海斗", "あさぎり かいと")["朝霧海斗"] == "Asagiri Kaito"
    # Cast lists write the given name first.
    assert names("Hana Sakuragi", "桜木 花") == {"桜木": "Sakuragi", "花": "Hana", "桜木花": "Sakuragi Hana", "桜木・花": "Sakuragi Hana"}
    assert names("Tokyo", "東京") == {"東京": "Toukyou"}, "long vowels stay ou/uu/ei"
    assert names("Green-Leaf Signal", "青葉の合図 (Aoba no Aizu)", "Term") == {"青葉の合図": "aoba no aizu"}
    assert names("Rooftop Observatory", "屋上観測所", "Place") == {} == names("Lily", "百合"), "a translation is no reading"
    assert names("Lockon Stratos", "ロックオン・ストラトス")["ロックオン"] == "Rokkuon"
    assert glossary_readings(None) == {} == glossary_readings(["x", {"term": None}, {"term": "Haro", "reading": ""}])


def test_known_names_stand_as_words_of_their_own(cutlet_tier: None) -> None:
    names = glossary_readings([
        {"term": "Hana", "reading": "花"}, {"term": "Hikaru", "reading": "光"}, {"term": "Haro", "reading": "ハロ"},
        {"term": "Kasato", "reading": "花里"}, {"term": "純也", "reading": "Jun'ya"},
    ])
    for line, romaji in {
        "花が花火を見た": "Hana ga hanabi o mita", "光通信と光": "Hikari tsuushin to Hikaru", "ハロウィンのハロ": "Haroin no Haro",
        "優花里が来た": romanize_japanese("優花里が来た"), "隊長花里！": "Taichou Kasato!", "純也、行くぞ": "Jun'ya, iku zo",
        "花(はなこ)が来た": romanize_japanese("花(はなこ)が来た"), "行くぞ": "Iku zo",
    }.items():
        assert romanize_japanese(line, names=names) == romaji
    assert romanize_japanese("光が見える") == "Hikari ga mieru", "nothing changes without a glossary"


def test_known_names_help_where_no_dictionary_reads_kanji(monkeypatch: pytest.MonkeyPatch) -> None:
    _force_tier(monkeypatch, "kana")
    names = {"花": "Hana"}
    assert romanize_japanese("花が") == "" and romanize_japanese("花が", names=names) == "Hana ga"


@pytest.mark.parametrize(("source", "expected"), [
    ("OH MY GOD!!", "OH MY GOD!!"), ("What?!", "What?!"), ("Wait... now", "Wait... now"),
    ('"Go!")', '"Go!")'), ("cho-dai", "cho-dai"), ("don't", "don't"), ("rock'n'roll", "rock'n'roll"),
    ("it’s", "it's"), ("left—right", "left-right"), ("one - two", "one - two"), ("Hey! !", "Hey! !"),
])
def test_lyric_spacing(source: str, expected: str, monkeypatch: pytest.MonkeyPatch) -> None:
    assert segment_syllables(source).romaji == expected
    _force_tier(monkeypatch, "kana")
    assert segment_syllables(source).romaji == expected


def test_kana_word_after_comma_keeps_hepburn_spacing(cutlet_tier: None) -> None:
    assert segment_syllables("君は、今").romaji == "kimi wa, ima"

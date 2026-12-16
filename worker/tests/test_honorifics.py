from __future__ import annotations

import json
from pathlib import Path

import pytest

from multi_lock_on_system_worker import honorifics as h
from multi_lock_on_system_worker.protocol import parse_request_line
from multi_lock_on_system_worker.stage25_enrich import (
    Stage25ProviderError,
    build_stage25_batch_prompt,
    run_stage25_enrich,
)

REFERENCE = Path(__file__).resolve().parents[2] / "docs" / "reference" / "honorifics-lexicon.json"


def detect(text: str, **kwargs):
    return [(s["suffix"], s["tier"], s["action"]) for s in h.detect_honorifics(text, **kwargs)]


@pytest.mark.skipif(not REFERENCE.is_file(), reason="reference lexicon not present")
def test_embedded_lexicon_mirrors_reference_json() -> None:
    reference = json.loads(REFERENCE.read_text(encoding="utf-8"))
    assert reference["schemaVersion"] == h.LEXICON_SCHEMA_VERSION
    for tier, data in reference["tiers"].items():
        action, entries = h.TIERS[tier]
        assert action == data["defaultEngAction"]
        assert [(e["suffix"], e["kana"], tuple(e["aliases"])) for e in data["entries"]] == list(entries)
    assert set(reference["standaloneProtectedWords"]) == h.STANDALONE_PROTECTED_WORDS
    assert set(reference["autoDiscoveryRules"]["excludeEnglishCompounds"]) == h.EXCLUDED_ENGLISH_COMPOUNDS
    rules = reference["autoDiscoveryRules"]
    assert {k: rules[k] for k in h.AUTO_DISCOVERY_RULES} == h.AUTO_DISCOVERY_RULES


def test_three_tier_lookup_including_slang_variants() -> None:
    expected = {"san": "standard", "sempai": "standard", "waka": "role_kinship", "wakasama": "role_kinship",
                "aniue": "role_kinship", "taicho": "role_kinship", "paisen": "anime_slang_diminutive",
                "chwan": "anime_slang_diminutive", "chuwan": "anime_slang_diminutive", "swan": "anime_slang_diminutive",
                "suwan": "anime_slang_diminutive", "-Bouzu": "anime_slang_diminutive"}
    for suffix, tier in expected.items():
        entry = h.lookup_suffix(suffix)
        assert entry is not None and entry.tier == tier, suffix
    assert h.lookup_suffix("sempai").suffix == "senpai"
    assert h.lookup_suffix("like") is None

    line = "Rin-waka, Kenji-paisen, Mio-chwan and Nami-swan met Tanaka-san."
    assert detect(line) == [("waka", "role_kinship", "flag"), ("paisen", "anime_slang_diminutive", "flag"),
                            ("chwan", "anime_slang_diminutive", "flag"), ("swan", "anime_slang_diminutive", "flag"),
                            ("san", "standard", "strip")]
    assert h.strip_honorifics(line) == "Rin-waka, Kenji-paisen, Mio-chwan and Nami-swan met Tanaka."


def test_standalone_protected_words_and_english_false_positives_are_never_stripped() -> None:
    for text in ("Waka!", "Sensei!", "Wait, Senpai!", "Onii-chan, look!", "Nee-san?", "Ojou-sama.", "Kaa-san",
                 "Re-run the tape.", "Co-op mode", "a well-known kun", "Ani-ue!"):
        assert h.detect_honorifics(text) == [], text
        assert h.strip_honorifics(text) == text
    # Override blocks are never scanned or rewritten.
    assert h.strip_honorifics(r"{\fnTanaka-san}Mai-sensei!") == r"{\fnTanaka-san}Mai!"
    # Space-attached honorifics only after a Show Glossary name, Tier 1 only.
    names = {"Tanaka"}
    assert h.strip_honorifics("Tanaka san, hello", glossary_names=names) == "Tanaka, hello"
    assert h.strip_honorifics("Ask Mary san", glossary_names=names) == "Ask Mary san"
    assert h.strip_honorifics("Tanaka run", glossary_names=names) == "Tanaka run"


def test_custom_per_show_overrides_win_over_tier_defaults() -> None:
    rules = h.normalize_custom_rules([
        {"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "suffix": "-dono", "action": "replaceWith", "replacement": "Lord", "notes": ""},
        {"suffix": "chan", "action": "keep"},
        {"suffix": "waka", "action": "strip"},
    ])
    text = "Hiro-dono, Mai-chan and Rin-waka arrived with Ken-kun."
    assert detect(text, custom_rules=rules) == [("dono", "standard", "replaceWith"), ("chan", "standard", "keep"),
                                                ("waka", "role_kinship", "strip"), ("kun", "standard", "strip")]
    assert h.strip_honorifics(text, custom_rules=rules) == "Lord Hiro, Mai-chan and Rin arrived with Ken."
    with pytest.raises(ValueError):
        h.normalize_custom_rules([{"suffix": "dono", "action": "nuke"}])


def test_glossary_name_suffix_auto_discovery_excludes_english_compounds() -> None:
    names = h.glossary_character_names([{"term": "Asuka", "reading": "", "category": "Name"},
                                        {"term": "Rei Ayanami", "category": "Character"},
                                        {"term": "Unit-01", "category": "Mecha"}])
    assert names == {"Asuka", "Rei", "Ayanami"}
    lines = ["Asuka-pyonpyon, again?", "Asuka-pyonpyon!", "Rei-like calm.", "Rei-like again.", "Asuka-boo once",
             "Ayanami-style and Ayanami-style", "Asuka-san"]
    assert h.discover_honorific_suffixes(lines, names) == [{"suffix": "pyonpyon", "count": 2, "names": ["Asuka"]}]
    spans = h.detect_honorifics("Asuka-pyonpyon!", glossary_names=names, discovered=["pyonpyon"])
    assert [(s["tier"], s["action"], s["source"], s["glossaryName"]) for s in spans] == [
        ("discovered", "flag", "discovered", True)]
    assert h.detect_honorifics("Bob-pyonpyon!", glossary_names=names, discovered=["pyonpyon"]) == []


def test_stage25_drop_retains_english_with_honorifics_and_spans(tmp_path: Path) -> None:
    segments = [
        {"id": "s1", "startMs": 0, "endMs": 1000, "language": "jpn", "text": "田中さん、待って！",
         "englishTranslation": "Tanaka-san, wait!"},
        {"id": "s2", "startMs": 1000, "endMs": 2000, "language": "jpn", "text": "若！", "englishTranslation": "Waka!"},
        {"id": "s3", "startMs": 2000, "endMs": 3000, "language": "jpn", "text": "若様",
         "englishTranslation": "Rin-waka is late, Hiro-dono."},
    ]
    payload = {"jobID": "j", "sourceLanguage": "jpn", "romanizerEngine": "none", "translatorEngine": "disabled",
               "translatorModel": "", "segments": segments, "outputDir": str(tmp_path / "s25"),
               "honorificsPolicy": "drop",
               "customHonorifics": [{"suffix": "dono", "action": "replaceWith", "replacement": "Lord"}]}
    result = run_stage25_enrich(payload)
    s1, s2, s3 = result["segments"]
    assert (s1["englishTranslation"], s1["englishWithHonorifics"]) == ("Tanaka, wait!", "Tanaka-san, wait!")
    expected_span = {"start": 0, "end": 10, "name": "Tanaka", "suffix": "san", "tier": "standard", "action": "strip"}
    assert expected_span.items() <= s1["honorificSpans"][0].items()
    assert s2["englishTranslation"] == "Waka!" and "honorificSpans" not in s2
    assert s3["englishTranslation"] == "Rin-waka is late, Lord Hiro."  # Tier 2 flags, never auto-strips
    assert s3["englishWithHonorifics"] == "Rin-waka is late, Hiro-dono."
    assert result["honorificsPolicy"] == "drop" and result["discoveredHonorifics"] == []
    persisted = json.loads((tmp_path / "s25" / "enrich.json").read_text())
    assert persisted[0]["englishWithHonorifics"] == "Tanaka-san, wait!"

    kept = run_stage25_enrich({**payload, "honorificsPolicy": "keep", "outputDir": str(tmp_path / "keep")})
    assert kept["segments"][0]["englishTranslation"] == "Tanaka-san, wait!"
    assert kept["segments"][0]["honorificSpans"][0]["suffix"] == "san"


def test_stage25_without_policy_is_byte_compatible(tmp_path: Path) -> None:
    payload = {"jobID": "j", "sourceLanguage": "jpn", "romanizerEngine": "none", "translatorEngine": "disabled",
               "translatorModel": "", "outputDir": str(tmp_path),
               "segments": [{"id": "s1", "startMs": 0, "endMs": 1, "text": "x", "englishTranslation": "Tanaka-san!"}]}
    result = run_stage25_enrich(payload)
    assert "honorificsPolicy" not in result and "discoveredHonorifics" not in result
    assert set(result["segments"][0]) == {"id", "startMs", "endMs", "language", "text", "romanized", "englishTranslation"}
    assert result["segments"][0]["englishTranslation"] == "Tanaka-san!"

    common = dict(prev_context=[], next_context=[], source_language="jpn", glossary=[], include_romanization=False,
                  include_translation=True)
    batch = [{"id": "s1", "text": "x"}]
    assert "honorific" not in build_stage25_batch_prompt(batch, **common)
    assert "honorific" in build_stage25_batch_prompt(batch, **common, preserve_honorifics=True)

    for bad in ({"honorificsPolicy": "strip"}, {"customHonorifics": "dono"},
                {"customHonorifics": [{"suffix": "dono", "action": "nuke"}]}):
        with pytest.raises(Stage25ProviderError):
            run_stage25_enrich({**payload, **bad})
    # Swift `HonorificsPolicy.flagMismatches` encodes as `flag_mismatches`, read as `flag`.
    flagged = run_stage25_enrich({**payload, "honorificsPolicy": "flag_mismatches"})
    assert flagged["honorificsPolicy"] == "flag" and flagged["segments"][0]["englishTranslation"] == "Tanaka-san!"
    request = {"protocolVersion": 1, "requestID": "r", "command": "stage25_enrich",
               "stage25Enrich": {"honorificsPolicy": "flag_mismatches"}}
    assert parse_request_line(json.dumps(request))["command"] == "stage25_enrich"

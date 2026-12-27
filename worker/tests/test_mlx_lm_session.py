"""Local text models: thinking mode, model-card sampling and complete answers. No weights are downloaded and `mlx-lm` is mocked."""

from __future__ import annotations

import io
import json
import re
import sys
import tomllib
import types as py_types
import weakref
from pathlib import Path
from typing import Any

import numpy as np
import pytest

from multi_lock_on_system_worker import mlx_lm_session as session
from multi_lock_on_system_worker.conflict_judge import run_judge_conflicts
from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.mlx_lm_session import (
    GEMMA4_THINKING,
    LOCAL_MAX_TOKENS,
    LOCAL_THINKING_TOKENS,
    LOCAL_TRANSLATION_BATCH_LINES,
    QWEN35_THINKING,
    QWEN38_THINKING,
    Sampling,
    generate_text,
    is_jp_en_translator,
    load_text_model,
    model_config_overrides,
    thinking_sampling,
    translation_temperature,
)
from multi_lock_on_system_worker.mlx_vlm_session import MLXVLMSession, is_gemma4, reads_one_cue_per_image
from multi_lock_on_system_worker.stage25_enrich import (
    Stage25ProviderError,
    _call_local_mlx_or_ollama,
    build_text_batches,
    parse_enrichment,
    run_stage25_enrich,
)
from multi_lock_on_system_worker.stage35_qa import run_stage35_qa
from multi_lock_on_system_worker.subtitle_translator import SubtitleTranslateError, run_translate_subtitles

QWEN_4 = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit"
QWEN_5 = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit"
QWEN_6 = "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit"
GEMMA_6 = "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit"
GEMMA_5 = "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit"
GEMMA_4 = "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-4bit"
TRANSLATORS = [QWEN_4, QWEN_5, QWEN_6, GEMMA_6, GEMMA_5, GEMMA_4]
QWEN_35 = "mlx-community/Qwen3.5-9B-6bit"
OTHER = "someone/Llama-4-8B-4bit"


class Weights:
    """Stands for the loaded model."""


def _gemma_config(**text: Any) -> dict[str, Any]:
    """The attention fields of the published `mobiusNT` Gemma 4 31B `config.json`."""
    layers = ["full_attention" if (i + 1) % 6 == 0 else "sliding_attention" for i in range(60)]
    return {
        "model_type": "gemma4",
        "text_config": {
            "head_dim": 256,
            "num_attention_heads": 32,
            "num_key_value_heads": 16,
            "num_hidden_layers": 60,
            "layer_types": layers,
            "per_layer_config": {
                f"{i:02d}": {"head_dim": 512, "num_key_value_heads": 4}
                for i, kind in enumerate(layers) if kind == "full_attention"
            },
            **text,
        },
    }


class FakeLM:
    """Locked mlx-lm 0.32.2 with a scripted model. It has the same argument names, so a wrong one raises here too, and
    its logits processors get real arrays that hold the prompt and the reply.

    `reply(prompt)` returns the text to write. `Endless` writes a thought that only a forced closing tag can end.
    """

    class Endless(str):
        """The answer that follows once something closes the thought."""

    def __init__(self, monkeypatch: pytest.MonkeyPatch, reply: Any) -> None:
        self.loads: list[tuple[str, dict[str, Any]]] = []
        self.weights: list[weakref.ref[Any]] = []
        self.thinking: list[bool] = []
        self.samplers: list[dict[str, Any]] = []
        self.penalties: list[dict[str, Any]] = []
        self.budgets: list[int] = []
        self.prefills: list[int] = []
        self.prompts: list[str] = []
        self.vocab = ["<eos>"]
        self.reply = reply
        module = py_types.ModuleType("mlx_lm")
        sampling = py_types.ModuleType("mlx_lm.sample_utils")
        sampler = object()

        def load(name: str, *, model_config: dict[str, Any] | None = None) -> tuple[Any, Any]:
            self.loads.append((name, {"model_config": model_config} if model_config else {}))
            weights = Weights()
            self.weights = [ref for ref in self.weights if ref() is not None] + [weakref.ref(weights)]
            return weights, self.tokenizer(name)

        def make_sampler(*, temp: float = 0.0, top_p: float = 0.0, min_p: float = 0.0, top_k: int = 0) -> Any:
            self.samplers.append({"temp": temp, "top_p": top_p, "min_p": min_p, "top_k": top_k})
            return sampler

        def make_logits_processors(
            *, repetition_penalty: float | None = None, presence_penalty: float | None = None, presence_context_size: int = 20
        ) -> list[Any]:
            self.penalties.append({"presence_penalty": presence_penalty, "presence_context_size": presence_context_size})
            if not presence_penalty:
                return []

            def processor(tokens: Any, logits: Any) -> Any:
                if len(tokens) > 0:
                    logits[:, tokens[-presence_context_size:]] -= presence_penalty
                return logits

            return [processor]

        def stream_generate(
            _model: Any, tokenizer: Any, prompt: str, max_tokens: int = 256, *, sampler: Any = None, logits_processors: Any = None,
            prefill_step_size: int = 2048,
        ) -> Any:
            assert sampler is not None, "mlx-lm decodes greedily without a sampler"
            self.budgets.append(max_tokens)
            self.prefills.append(prefill_step_size)
            self.prompts.append(prompt)
            reply = self.reply(prompt)
            answer = [*tokenizer.encode(reply), 0]
            tokens = np.array(tokenizer.encode(prompt))
            written: list[int] = []
            closing = tokenizer.think_end_tokens[0]
            for count in range(1, max_tokens + 1):
                if not isinstance(reply, FakeLM.Endless):
                    target = answer[len(written)]
                elif closing in written:
                    target = answer[len(written) - written.index(closing) - 1]
                else:
                    thought = tokenizer.encode(tokenizer.opening + "hmm")
                    target = thought[min(len(written), len(thought) - 1)]
                logits = np.full((1, 6000), -20.0)
                logits[0, target] = 20.0
                for processor in logits_processors or []:
                    logits = processor(tokens, logits)
                token = int(logits.argmax())
                if token != 0:
                    written.append(token)
                    tokens = np.append(tokens, token)
                yield py_types.SimpleNamespace(
                    text=tokenizer.decode([token]) if token else "", generation_tokens=count,
                    finish_reason="stop" if token == 0 else "length" if count == max_tokens else None,
                )
                if token == 0:
                    return

        module.load, module.stream_generate = load, stream_generate  # type: ignore[attr-defined]
        sampling.make_sampler = make_sampler  # type: ignore[attr-defined]
        sampling.make_logits_processors = make_logits_processors  # type: ignore[attr-defined]
        module.sample_utils = sampling  # type: ignore[attr-defined]
        monkeypatch.setitem(sys.modules, "mlx_lm", module)
        monkeypatch.setitem(sys.modules, "mlx_lm.sample_utils", sampling)

    def tokenizer(self, name: str) -> Any:
        """Gemma 4 opens its thought itself. Qwen templates open it at the end of the prompt."""
        gemma = "gemma" in name.lower()

        def encode(text: str, add_special_tokens: bool = True) -> list[int]:
            pieces = re.findall(r"<\|channel>thought|<[^<>\s]*>|\s+|[^\s<]+|<", text)
            self.vocab += [piece for piece in dict.fromkeys(pieces) if piece not in self.vocab]
            return [self.vocab.index(piece) for piece in pieces]

        def apply_chat_template(
            messages: list[dict[str, str]], *, tokenize: bool, add_generation_prompt: bool, enable_thinking: bool
        ) -> str:
            assert add_generation_prompt and not tokenize
            self.thinking.append(enable_thinking)
            return messages[0]["content"] + "\n<assistant>\n" + ("" if gemma else "<think>\n" if enable_thinking else "<think>\n\n</think>\n\n")

        return py_types.SimpleNamespace(
            chat_template="template", encode=encode, apply_chat_template=apply_chat_template,
            decode=lambda ids: "".join(self.vocab[i] for i in ids),
            think_end_tokens=encode("<channel|>" if gemma else "</think>"),
            opening="<|channel>thought\n" if gemma else "",
        )

    def run(self, name: str, **kwargs: Any) -> str:
        return generate_text(object(), self.tokenizer(name), "PROMPT", name=name, **{"temperature": 0.1, **kwargs})


def _thought(repo: str, answer: str) -> str:
    """A reply with a thought, the way each family writes it with thinking on."""
    return f"<|channel>thought\nGo means go.\n<channel|>{answer}" if "gemma" in repo else f"Go means go.\n</think>\n\n{answer}"


def _local_copy(tmp_path: Path, repo: str) -> str:
    """The app passes the downloaded folder, not the repository ID."""
    folder = tmp_path / repo.replace("/", "--")
    folder.mkdir()
    config = _gemma_config() if "gemma" in repo else {"model_type": "llama" if repo == OTHER else "qwen3_5", "text_config": {}}
    (folder / "config.json").write_text(json.dumps(config))
    return str(folder)


def _cues(count: int) -> list[dict[str, Any]]:
    return [{"id": f"cue-{i}", "index": i + 1, "startMs": i * 1000, "endMs": i * 1000 + 900, "text": "行くぞ"} for i in range(count)]


def _translation(prompt: str) -> str:
    ids = dict.fromkeys(part.split('"')[0] for part in prompt.split('"id": "')[1:])
    return json.dumps({"cues": [{"id": i, "translatedText": f"EN {i}"} for i in ids if i.startswith("cue-")]})


@pytest.mark.parametrize("repo", TRANSLATORS)
def test_translators_are_recognized_by_repository_and_folder_name(repo: str) -> None:
    for name in (repo, f"/Models/{repo.replace('/', '--')}", repo.lower()):
        assert is_jp_en_translator(name)
        assert translation_temperature(name, 0.1) == 0.3, "a server only takes a temperature"
        assert is_gemma4(name) == ("gemma" in name.lower())
        assert reads_one_cue_per_image("mlxVLM", name)


@pytest.mark.parametrize("model", ["mlx-community/Qwen3.8-27B-4bit", "mlx-community/gemma-4-31b-it-4bit", "gemini-helium", ""])
def test_other_models_keep_the_requested_temperature(model: str) -> None:
    assert translation_temperature(model, 0.1) == 0.1


def test_per_layer_config_becomes_the_fields_mlx_lm_reads() -> None:
    config = _gemma_config()
    text = model_config_overrides(config)["text_config"]
    assert (text["global_head_dim"], text["num_global_key_value_heads"]) == (512, 4)
    assert {k: text[k] for k in config["text_config"]} == config["text_config"], "every other field is unchanged"

    # Older conversions already have the fields. Unequal layers have no single shape to pass on.
    assert model_config_overrides(_gemma_config(per_layer_config=None, num_global_key_value_heads=4)) == {}
    assert model_config_overrides(_gemma_config(num_global_key_value_heads=4)) == {}
    assert model_config_overrides(_gemma_config(per_layer_config={"05": {"num_key_value_heads": 4}})) == {}
    assert model_config_overrides({"model_type": "qwen3_5", "text_config": {"per_layer_config": {}}}) == {}


def test_load_passes_overrides_only_when_the_conversion_needs_them(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeLM(monkeypatch, lambda _prompt: "")
    for repo in (GEMMA_4, GEMMA_5, QWEN_6):
        load_text_model(_local_copy(tmp_path, repo))
    load_text_model(str(tmp_path / "missing"))
    for _name, options in fake.loads[:2]:
        assert options["model_config"]["text_config"]["num_global_key_value_heads"] == 4
    assert [options for _name, options in fake.loads[2:]] == [{}, {}]


# MARK: - Model cards


@pytest.mark.parametrize(("card", "models"), [
    (GEMMA4_THINKING, [GEMMA_4, GEMMA_5, GEMMA_6, *(f"mlx-community/gemma-4-{size}-it-4bit" for size in ("e4b", "12b", "26b-a4b", "31b"))]),
    (QWEN38_THINKING, [QWEN_4, QWEN_5, QWEN_6, "mlx-community/Qwen3.8-27B-4bit"]),
    (QWEN35_THINKING, [QWEN_35, "mlx-community/Qwen3.5-4B-MLX-8bit"]),
    (None, [OTHER, "mlx-community/gemma-3-12b-it-4bit", "mlx-community/Qwen3-8B-4bit", ""]),
])
def test_every_local_text_model_follows_its_model_card(card: Sampling | None, models: list[str]) -> None:
    for model in models:
        assert thinking_sampling(model) == card
        assert thinking_sampling(f"/Models/{model.replace('/', '--')}") == card


def test_the_cards_say_what_the_app_uses(tmp_path: Path) -> None:
    assert GEMMA4_THINKING == Sampling(temperature=1.0, top_p=0.95, top_k=64, min_p=0.0, presence_penalty=0.0)
    assert QWEN38_THINKING == Sampling(temperature=1.0, top_p=0.95, top_k=20, min_p=0.0, presence_penalty=0.0)
    assert QWEN35_THINKING == Sampling(temperature=1.0, top_p=0.95, top_k=20, min_p=0.0, presence_penalty=1.5)
    assert LOCAL_THINKING_TOKENS + LOCAL_MAX_TOKENS == 32_768, "the output length the Qwen 3.5 card recommends"
    # A linked folder may have any name, so its architecture decides.
    for model_type, card in {"gemma4_unified": GEMMA4_THINKING, "qwen3_5": QWEN38_THINKING, "llama": None}.items():
        folder = tmp_path / f"my-model-{len(list(tmp_path.iterdir()))}"
        folder.mkdir()
        (folder / "config.json").write_text(json.dumps({"model_type": model_type}))
        assert thinking_sampling(str(folder)) == card


@pytest.mark.parametrize("repo", [*TRANSLATORS, QWEN_35])
def test_episode_translation_thinks_first_with_the_cards_sampling(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, repo: str) -> None:
    fake = FakeLM(monkeypatch, lambda prompt: _thought(repo, _translation(prompt)))
    count = LOCAL_TRANSLATION_BATCH_LINES * 2 + 5
    result = run_translate_subtitles({
        "engine": "localLLM", "model": _local_copy(tmp_path, repo), "temperature": 0.25, "cues": _cues(count),
    })
    assert [cue["translatedText"] for cue in result["cues"]] == [f"EN cue-{i}" for i in range(count)]
    assert len(fake.budgets) == 3 and len(fake.loads) == 1, "one model load serves every batch"
    assert fake.thinking == [True] * 3
    assert fake.budgets == [32_768] * 3, "the thought cannot take the tokens meant for the answer"
    gemma, qwen35 = "gemma" in repo, repo == QWEN_35
    assert fake.samplers == [{"temp": 1.0, "top_p": 0.95, "min_p": 0.0, "top_k": 64 if gemma else 20}] * 3
    assert fake.penalties == [{"presence_penalty": 1.5 if qwen35 else None, "presence_context_size": 32_768}] * 3


class Releases(list[tuple[str, bool]]):
    """Notes each release of memory, and whether the weights were gone by then."""

    def watch(self, monkeypatch: pytest.MonkeyPatch, fake: FakeLM) -> Releases:
        def release(stage: str = "") -> MemoryReleaseReport:
            report = release_accelerator_memory(stage)
            self.append((stage, all(weights() is None for weights in fake.weights)))
            return report

        for module in ("subtitle_translator", "stage25_enrich"):
            monkeypatch.setattr(f"multi_lock_on_system_worker.{module}.release_accelerator_memory", release)
        return self


def test_a_whole_episode_in_one_request_loads_the_model_once(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeLM(monkeypatch, lambda prompt: _thought(QWEN_4, _translation(prompt)))
    releases, progress = Releases().watch(monkeypatch, fake), []
    result = run_translate_subtitles(
        {"engine": "localLLM", "model": _local_copy(tmp_path, QWEN_4), "cues": _cues(75), "batchLines": 25},
        on_progress=lambda fraction, *_: progress.append(round(fraction * 75)),
    )
    assert len(fake.budgets) == 3 and len(fake.loads) == 1, "75 cues are three batches and one load"
    assert [cue["translatedText"] for cue in result["cues"]] == [f"EN cue-{i}" for i in range(75)]
    assert progress == [0, 25, 50, 75], "the app counts finished cues"
    assert releases == [("translate_subtitles", True)], "the memory is free once the episode is done"


def test_batch_lines_only_make_batches_shorter(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeLM(monkeypatch, lambda prompt: _thought(QWEN_4, _translation(prompt)))
    run_translate_subtitles({
        "engine": "localLLM", "model": _local_copy(tmp_path, QWEN_4), "cues": _cues(75), "batchLines": 500,
    })
    assert len(fake.budgets) == 2, "a local model keeps its own limit"


@pytest.mark.parametrize("failure", [RuntimeError("out of memory"), KeyboardInterrupt()])
def test_a_failed_or_cancelled_translation_frees_the_model(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, failure: BaseException
) -> None:
    def reply(prompt: str) -> str:
        if '"cue-25"' in prompt:
            raise failure
        return _thought(QWEN_4, _translation(prompt))

    fake = FakeLM(monkeypatch, reply)
    releases = Releases().watch(monkeypatch, fake)
    with pytest.raises(type(failure)):
        run_translate_subtitles({
            "engine": "localLLM", "model": _local_copy(tmp_path, QWEN_4), "cues": _cues(75), "batchLines": 25,
        })
    assert len(fake.loads) == 1 and [stage for stage, _ in releases] == ["translate_subtitles"]


def test_another_model_replaces_the_warm_one(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    fake = FakeLM(monkeypatch, lambda prompt: _thought(QWEN_4, "{}"))
    releases, warm = Releases().watch(monkeypatch, fake), {}
    first, second = _local_copy(tmp_path, QWEN_4), _local_copy(tmp_path, QWEN_35)
    for model in (first, first, second, second, first):
        _call_local_mlx_or_ollama("PROMPT", model=model, base_url=None, temperature=0.1, local_models=warm)
        assert list(warm) == [model], "one set of weights at a time"
    assert [name for name, _ in fake.loads] == [first, second, first]
    assert releases == [("local_model_change", True)] * 2, "the old weights go before the new ones load"


@pytest.mark.parametrize("temperature", [0.0, 0.25])
def test_a_model_without_a_known_card_answers_right_away(monkeypatch: pytest.MonkeyPatch, temperature: float) -> None:
    fake = FakeLM(monkeypatch, lambda _prompt: '{"cues": []}')
    assert fake.run(OTHER, temperature=temperature) == '{"cues": []}'
    assert fake.thinking == [False]
    assert fake.samplers == [{"temp": temperature, "top_p": 1.0, "min_p": 0.0, "top_k": 0}]
    assert fake.budgets == [LOCAL_MAX_TOKENS] and fake.penalties == []


def test_presence_penalty_covers_the_whole_reply_and_not_the_prompt(monkeypatch: pytest.MonkeyPatch) -> None:
    fake = FakeLM(monkeypatch, None)
    penalty = session._logits_processors(fake.tokenizer(QWEN_35), QWEN35_THINKING, "<think>", max_tokens=1000)[0]
    prompt = np.arange(30)
    assert not penalty(prompt, np.zeros((1, 100))).any(), "words from the subtitles stay free to use"
    reply = [40, 41, 40, *[42] * 30]  # The first two lie further back than the 20 tokens mlx-lm covers by default.
    logits = penalty(np.array([*prompt, *reply]), np.zeros((1, 100)))
    assert {i: float(v) for i, v in enumerate(logits[0]) if v} == {40: -1.5, 41: -1.5, 42: -1.5}, "each token counts once"


# MARK: - Complete answers


@pytest.mark.parametrize(("repo", "reply"), [
    (GEMMA_4, '<|channel>thought\n<channel|>{"cues": []}'),
    (GEMMA_4, '{"cues": []}'),
    (GEMMA_4, '<|channel>thought\none\n<channel|>\n<|channel>thought\ntwo\n<channel|>\n{"cues": []}\n'),
    (QWEN_4, '\n</think>\n\n{"cues": []}'),
    (QWEN_4, 'First "cues", then {ids}.\n</think>\n\n```json\n{"cues": []}\n```'),
    # Some fine-tunes skip the thought and answer inside the block that the prompt opened.
    (QWEN_4, '{"cues": []}'),
])
def test_thoughts_never_reach_the_answer(monkeypatch: pytest.MonkeyPatch, repo: str, reply: str) -> None:
    answer = FakeLM(monkeypatch, lambda _prompt: reply).run(repo)
    assert answer.removeprefix("```json\n").removesuffix("\n```") == '{"cues": []}'


@pytest.mark.parametrize("repo", [GEMMA_4, QWEN_4, QWEN_35])
def test_an_endless_thought_is_closed_so_the_answer_stays_whole(monkeypatch: pytest.MonkeyPatch, repo: str) -> None:
    monkeypatch.setattr(session, "LOCAL_THINKING_TOKENS", 60)
    answer = json.dumps({"cues": [{"id": f"cue-{i}", "translatedText": "Let's go now."} for i in range(6)]})
    fake = FakeLM(monkeypatch, lambda _prompt: FakeLM.Endless(answer))
    assert fake.run(repo, max_tokens=100) == answer
    assert fake.budgets == [160], "one try was enough"


@pytest.mark.parametrize("reply", [
    " ".join(["and"] * 400),  # The thought never ends by itself, and the answer after it does not either.
    'Fine.\n</think>\n\n{"cues": [{"id": "cue-0", "translatedText": "' + " ".join(["go"] * 400),
    "I would say go.",  # The model stops inside its thought.
    "Fine.\n</think>\n\n",  # The model stops after its thought.
])
def test_an_unfinished_reply_never_becomes_subtitles(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, reply: str) -> None:
    monkeypatch.setattr(session, "LOCAL_THINKING_TOKENS", 40)
    monkeypatch.setattr(session, "generate_text", lambda *a, max_tokens, **k: generate_text(*a, max_tokens=60, **k))
    monkeypatch.setattr("multi_lock_on_system_worker.stage25_enrich.generate_text", session.generate_text)
    fake = FakeLM(monkeypatch, lambda _prompt: reply)
    with pytest.raises(SubtitleTranslateError, match="stopped before it finished its answer"):
        run_translate_subtitles({"engine": "localLLM", "model": _local_copy(tmp_path, QWEN_4), "cues": _cues(2)})
    assert len(fake.budgets) == 2, "it gets one more try first"


def test_a_second_try_replaces_an_incomplete_batch(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    lines = [{"id": "1", "english_translation": "Let's go"}, {"id": "2", "english_translation": "Wait"}]
    replies = iter([json.dumps({"segments": lines[:1]}), json.dumps({"segments": lines[1:]}), *["not JSON"] * 10])
    fake = FakeLM(monkeypatch, lambda _prompt: _thought(QWEN_4, next(replies)))
    payload = {
        "translatorEngine": "localLLM", "translatorModel": _local_copy(tmp_path, QWEN_4), "romanizerEngine": "disabled",
        "segments": [{"id": f"s{i}", "startMs": i * 1000, "endMs": i * 1000 + 900, "text": "行くぞ"} for i in (1, 2)],
    }
    result = run_stage25_enrich({**payload, "outputDir": str(tmp_path / "one")})
    assert [segment["englishTranslation"] for segment in result["segments"]] == ["Let's go", "Wait"]
    assert len(fake.budgets) == 2
    with pytest.raises(Stage25ProviderError, match="not valid JSON"):
        run_stage25_enrich({**payload, "outputDir": str(tmp_path / "two")})
    assert len(fake.budgets) == 12, "five requests with two tries each, then the stage reports the reply"


def test_greedy_decoding_gets_no_second_try(monkeypatch: pytest.MonkeyPatch) -> None:
    fake = FakeLM(monkeypatch, lambda _prompt: "Plain text.")
    assert fake.run(OTHER, temperature=0.0) == "Plain text.", "a finished reply goes to the caller's own parser"
    assert len(fake.budgets) == 1


def test_long_replies_repeat_the_progress_message_with_a_token_count(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    FakeLM(monkeypatch, lambda prompt: _thought(QWEN_4, " ".join(["so"] * 60) + "</think>" + _translation(prompt)))
    stream = io.StringIO()
    handle_request({
        "requestID": "r", "command": "translate_subtitles",
        "translateSubtitles": {"engine": "localLLM", "model": _local_copy(tmp_path, QWEN_4), "cues": _cues(1)},
    }, out_stream=stream)
    events = [json.loads(line) for line in stream.getvalue().splitlines()]
    assert events[-1]["kind"] == "result"
    first, *repeats = [event for event in events if event["kind"] == "progress"][:3]
    assert [event["message"] for event in repeats] == [f"{first['message']} {count} tokens written." for count in (50, 100)]
    assert all({**event, "message": ""} == {**first, "message": ""} for event in repeats), "the bar does not move"


# MARK: - Batch size and OCR


def test_only_local_batches_are_capped(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    lines = [{"id": str(i), "text": "行くぞ"} for i in range(100)]
    assert [len(b) for b in build_text_batches(lines, engine="localLLM", model=QWEN_6, max_lines=40)] == [40, 40, 20]
    assert [len(b) for b in build_text_batches(lines, engine="geminiAPI", model="gemini-helium")] == [100]

    def qa(engine: str, model: str) -> int:
        cues = [{"id": f"c{i}", "ocrText": "Go!", "sttOriginal": "行くぞ"} for i in range(100)]
        return run_stage35_qa(
            {"engine": engine, "model": model, "cues": cues, "outputDir": str(tmp_path / engine)},
            llm_call=lambda *_: '{"suggestions": []}',
        )["batchesProcessed"]

    assert (qa("localLLM", QWEN_6), qa("geminiAPI", "gemini-helium")) == (3, 1)

    def judge(engine: str, model: str) -> list[int]:
        sizes: list[int] = []

        def verdicts(prompt: str, *_: Any) -> str:
            rows = json.loads(prompt[prompt.index('{"glossary"'):])["rows"]
            sizes.append(len(rows))
            return json.dumps({"verdicts": [
                {"row_id": r["row_id"], "recommended_track": 1, "confidence": "high", "mistranslation_tracks": [], "rationale": "Closer."}
                for r in rows
            ]})

        rows = [{
            "rowID": f"r{i}", "status": "major_diff", "originalCC": "行くぞ",
            "candidates": [{"track": 1, "text": "Go!"}, {"track": 2, "text": "Wait!"}],
        } for i in range(100)]
        assert len(run_judge_conflicts({"engine": engine, "model": model, "rows": rows}, llm_call=verdicts)["verdicts"]) == 100
        return sizes

    assert judge("localLLM", QWEN_6) == [40, 40, 20]
    assert judge("geminiAPI", "gemini-helium") == [80, 20]


@pytest.mark.parametrize("repo", TRANSLATORS)
def test_ocr_session_settings(monkeypatch: pytest.MonkeyPatch, repo: str) -> None:
    from test_gemma4_ocr import FakeVLM

    gemma = "gemma" in repo
    fake = FakeVLM(monkeypatch, "gemma4" if gemma else "qwen3_5", reply=lambda _prompt: "ok")
    assert MLXVLMSession().transcribe(repo, system="s", prompt="p", images=["image"], temperature=0.0) == "ok"
    assert fake.budgets == [1120 if gemma else None]
    assert fake.templates == [{"num_images": 1, "enable_thinking": False}]
    assert fake.layouts == [["image", "text"]]
    assert fake.generations[0]["temperature"] == 0.0


def test_locked_mlx_lm_version_matches_the_verified_api() -> None:
    lock = tomllib.loads((Path(__file__).parents[1] / "uv.lock").read_text(encoding="utf-8"))
    version = next(p["version"] for p in lock["package"] if p["name"] == "mlx-lm")
    assert version.startswith("0.32."), "Recheck the sampler, the penalties and `stream_generate` in mlx_lm_session.py"


@pytest.mark.parametrize("first", ["", "not JSON", "<thought>unfinished", "<|channel>thought\ntoo long", '{"segments": ['])
def test_stage25_gemma_direct_json_retry(monkeypatch, tmp_path, first):
    monkeypatch.setenv("MLS_LOG_DIR", str(tmp_path))
    answer = json.dumps({"segments": [{"id": "s", "en": 'Clouds [clear] "soon" }'}]})
    replies = iter([first, "<thought>hidden {}</thought><|channel>thought\nignore []<channel|>\n" + answer + "\nDone."])
    fake = FakeLM(monkeypatch, lambda _: next(replies))
    rows = {"s": {"romanized": "", "english_translation": 'Clouds [clear] "soon" }'}}

    def read(reply: str) -> Any:
        return parse_enrichment(session.reply_text(reply), {"s"})[0]

    assert read(fake.run(GEMMA_4, direct_json=True, max_tokens=96, accept=lambda reply: bool(read(reply)))) == rows
    assert fake.thinking == [False, False]
    assert fake.budgets[1] > fake.budgets[0]
    assert "JSON only" in fake.prompts[-1]
    assert read("<thought>incomplete\n" + answer) == rows
    assert read('<|channel>thought\nunfinished\n[{"id":"s","en":"a]b"}]')["s"]["english_translation"] == "a]b"


def test_direct_json_legacy_template_and_diagnostics(tmp_path, monkeypatch):
    monkeypatch.setenv("MLS_LOG_DIR", str(tmp_path))
    monkeypatch.setenv("MLS_PRIMARY_API_KEY", "sensitive-value")
    # Two tokens per word. The first budget (32) cuts off, the retry (544) reaches EOS.
    fake = FakeLM(monkeypatch, lambda _: "sensitive-value " + "x " * 180)
    tokenizer = fake.tokenizer(GEMMA_4)

    def old_template(messages, *, tokenize, add_generation_prompt):
        assert not tokenize and add_generation_prompt
        assert [m["role"] for m in messages] == ["user"]
        return messages[0]["content"] + "\n<assistant>\n"

    tokenizer.apply_chat_template = old_template
    with pytest.raises(Stage25ProviderError, match="not valid JSON"):
        generate_text(object(), tokenizer, "prompt", name=GEMMA_4, temperature=0, max_tokens=32,
                      direct_json=True, error_cls=Stage25ProviderError)
    raw = (tmp_path / "worker.log").read_text()
    assert "sensitive-value" not in raw
    rows = [json.loads(line) for line in raw.splitlines()]
    assert [r["finish_reason"] for r in rows] == ["length", "stop"]
    assert rows[-1]["raw_len"] > 300 and rows[-1]["error"] == "No JSON in the reply"
    assert len(rows[-1]["preview"]) <= 300

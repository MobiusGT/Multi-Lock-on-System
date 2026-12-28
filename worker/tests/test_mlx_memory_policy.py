"""What the memory policy of a request changes for local MLX models, and what it must never change."""

from __future__ import annotations

import ast
import io
import json
import re
import sys
import types as py_types
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import pytest

from multi_lock_on_system_worker import memory
from multi_lock_on_system_worker.ai_draft import run_generate_ai_draft
from multi_lock_on_system_worker.main import handle_request
from multi_lock_on_system_worker.memory import configure_mlx_memory_policy, prefill_options, release_accelerator_memory
from multi_lock_on_system_worker.mlx_lm_session import load_text_model, model_label
from multi_lock_on_system_worker.mlx_vlm_session import MLXVLMSession
from multi_lock_on_system_worker.protocol import PROTOCOL_VERSION, ProtocolError, parse_request_line
from multi_lock_on_system_worker.stage25_enrich import run_stage25_enrich
from multi_lock_on_system_worker.stage2_ocr import run_stage2_ocr
from multi_lock_on_system_worker.stage35_qa import run_stage35_qa
from test_gemma4_ocr import GEMMA, FakeVLM, _expected_texts, _payload
from test_mlx_lm_session import GEMMA_4, QWEN_4, QWEN_5, FakeLM, _cues, _local_copy, _thought, _translation

MIB = 1024**2
SOURCES = Path(memory.__file__).parent


@pytest.fixture(autouse=True)
def _normal_policy() -> Iterator[None]:
    yield
    configure_mlx_memory_policy()


@pytest.fixture
def steps(monkeypatch: pytest.MonkeyPatch) -> list[Any]:
    """Every memory call in order, with a stand-in for `mlx.core`."""
    calls: list[Any] = []
    core = py_types.ModuleType("mlx.core")
    core.set_cache_limit = lambda limit: calls.append(limit // MIB)  # type: ignore[attr-defined]
    core.clear_cache = lambda: calls.append("clear_cache")  # type: ignore[attr-defined]
    monkeypatch.setitem(sys.modules, "mlx.core", core)
    monkeypatch.setattr(memory, "gc", py_types.SimpleNamespace(collect=lambda: calls.append("gc.collect") or 0))
    return calls


def _generation(monkeypatch: pytest.MonkeyPatch, package: str, *, takes_step: bool = True) -> None:
    """The library's own `generate_step`, which says whether this version can take the prompt in smaller steps."""
    module = py_types.ModuleType(f"{package}.generate")
    if takes_step:
        def generate_step(prompt: Any, model: Any, *, max_tokens: int = 256, prefill_step_size: int = 2048) -> None: ...
    else:
        def generate_step(prompt: Any, model: Any, *, max_tokens: int = 256) -> None: ...  # type: ignore[misc]
    module.generate_step = generate_step  # type: ignore[attr-defined]
    monkeypatch.setitem(sys.modules, f"{package}.generate", module)


def _translate(model: str, count: int, policy: dict[str, bool] | None) -> dict[str, Any]:
    stream = io.StringIO()
    handle_request({
        "requestID": "r", "command": "translate_subtitles", **({"memoryPolicy": policy} if policy is not None else {}),
        "translateSubtitles": {"engine": "localLLM", "model": model, "cues": _cues(count)},
    }, out_stream=stream)
    event = json.loads(stream.getvalue().splitlines()[-1])
    assert event["kind"] == "result", event
    return event


# MARK: - Cache limit, prompt steps and batches


@pytest.mark.parametrize("repo", [GEMMA_4, QWEN_5])
@pytest.mark.parametrize(("policy", "cache", "prefill", "batches", "budget"), [
    (None, 2048, 2048, 2, 32_768),
    ({"experimentalRAM": False, "tightBudget": False}, 2048, 2048, 2, 32_768),
    ({"tightBudget": True}, 512, 512, 2, 32_768),
    ({"experimentalRAM": True}, 256, 256, 4, 16_384),
    ({"experimentalRAM": True, "tightBudget": True}, 256, 256, 4, 16_384),
])
def test_a_request_translates_within_its_memory_policy(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, steps: list[Any], repo: str,
    policy: dict[str, bool] | None, cache: int, prefill: int, batches: int, budget: int,
) -> None:
    def reply(prompt: str) -> str:
        steps.append("batch")
        return _thought(repo, _translation(prompt))

    fake = FakeLM(monkeypatch, reply)
    _generation(monkeypatch, "mlx_lm")
    _translate(_local_copy(tmp_path, repo), 60, policy)
    assert steps[0] == cache and steps.index("batch") > 0, "the cache is limited before anything loads"
    assert {step for step in steps if isinstance(step, int)} == {cache}, "nothing loosens the limit later"
    assert steps[1:1 + 3 * batches] == ["batch", "gc.collect", "clear_cache"] * batches, "every batch gives its memory back"
    assert "clear_cache" in steps[1 + 3 * batches:], "and so does the end of the job"
    assert fake.prefills == [prefill] * batches
    # `FakeLM` has the real argument names without `kv_bits` and `max_kv_size`, so either one would have raised.
    assert fake.budgets == [budget] * batches
    assert len(fake.loads) == 1


def test_the_next_request_starts_from_the_normal_policy(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, steps: list[Any]) -> None:
    fake = FakeLM(monkeypatch, lambda prompt: _thought(QWEN_4, _translation(prompt)))
    _generation(monkeypatch, "mlx_lm")
    model = _local_copy(tmp_path, QWEN_4)
    _translate(model, 40, {"experimentalRAM": True})
    _translate(model, 40, None)
    assert fake.prefills == [256] * 3 + [2048]
    assert fake.budgets == [16_384] * 3 + [32_768]


def test_every_translation_stage_uses_the_smaller_batch(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    """The pipeline and AI Draft share the policy with the Subtitle Translator."""
    def batches(run: Any, reply: Any = _translation) -> list[int]:
        counts = []
        for experimental in (False, True):
            configure_mlx_memory_policy(experimental_ram=experimental)
            fake = FakeLM(monkeypatch, lambda prompt: _thought(QWEN_4, reply(prompt)))
            run(str(tmp_path / f"{run.__name__}-{experimental}"))
            # Stage 2.5 answers right away, so it needs no room for a thought.
            assert set(fake.budgets) == {(16_384 if experimental else 32_768) // (2 if run is enrich else 1)}
            counts.append(len(fake.budgets))
        return counts

    model = _local_copy(tmp_path, QWEN_4)

    def enrich(folder: str) -> None:
        run_stage25_enrich({
            "jobID": "j", "translatorEngine": "localLLM", "translatorModel": model, "outputDir": folder,
            "segments": [{"id": f"s{i}", "startMs": i * 1000, "endMs": i * 1000 + 900, "text": "行くぞ"} for i in range(60)],
        })

    def enriched(prompt: str) -> str:
        ids = dict.fromkeys(re.findall(r'"id": "(\d+)"', prompt.split("TARGET SEGMENTS:")[1].split("\n")[1]))
        return json.dumps({"segments": [{"id": i, "english_translation": f"EN {i}"} for i in ids]})

    def draft(_folder: str) -> None:
        run_generate_ai_draft({"engine": "localLLM", "model": model, "cues": _cues(60)})

    assert batches(enrich, enriched) == [2, 4]

    def drafted(prompt: str) -> str:
        # 21v: a row without English or Romaji is asked for again, so this answer has both.
        rows = json.loads(_translation(prompt))["cues"]
        return json.dumps({"cues": [{"id": row["id"], "englishText": row["translatedText"], "romajiText": "iku zo"} for row in rows]})

    assert batches(draft, drafted) == [2, 4]

    def qa(experimental: bool) -> int:
        configure_mlx_memory_policy(experimental_ram=experimental)
        cues = [{"id": f"c{i}", "ocrText": "Go!", "sttOriginal": "行くぞ"} for i in range(60)]
        return run_stage35_qa(
            {"engine": "localLLM", "model": model, "cues": cues, "outputDir": str(tmp_path / f"qa-{experimental}")},
            llm_call=lambda *_: '{"suggestions": []}',
        )["batchesProcessed"]

    assert (qa(False), qa(True)) == (2, 4)


@pytest.mark.parametrize("package", ["mlx_lm", "mlx_vlm"])
def test_versions_without_the_prompt_step_keep_their_own(monkeypatch: pytest.MonkeyPatch, package: str) -> None:
    _generation(monkeypatch, package)
    assert prefill_options(package) == {}, "a normal request leaves the library's default"
    configure_mlx_memory_policy(tight_budget=True)
    assert prefill_options(package) == {"prefill_step_size": 512}
    configure_mlx_memory_policy(experimental_ram=True)
    assert prefill_options(package) == {"prefill_step_size": 256}
    _generation(monkeypatch, package, takes_step=False)
    assert prefill_options(package) == {}
    monkeypatch.setitem(sys.modules, f"{package}.generate", None)
    assert prefill_options(package) == {}


def test_the_kv_cache_is_never_quantized_or_evicted() -> None:
    """`kv_bits` and `max_kv_size` make Gemma 4 and Qwen 3.8 worse, so no call and no option may name them."""
    found = []
    for source in SOURCES.rglob("*.py"):
        for node in ast.walk(ast.parse(source.read_text(encoding="utf-8"))):
            name = node.arg if isinstance(node, ast.keyword) else node.value if isinstance(node, ast.Constant) else None
            if name in {"kv_bits", "max_kv_size", "kv_group_size", "quantized_kv_start"}:
                found.append(f"{source.name}:{node.lineno}")
    assert found == []


def test_older_mlx_and_no_mlx_are_fine(monkeypatch: pytest.MonkeyPatch, steps: list[Any]) -> None:
    core = sys.modules["mlx.core"]
    core.metal = py_types.SimpleNamespace(  # type: ignore[attr-defined]
        set_cache_limit=lambda limit: steps.append(("metal", limit // MIB)), clear_cache=lambda: steps.append(("metal", "clear"))
    )
    del core.set_cache_limit, core.clear_cache
    configure_mlx_memory_policy(tight_budget=True)
    memory.reclaim_mlx_memory()
    assert steps == [("metal", 512), "gc.collect", ("metal", "clear")]
    del core.metal
    configure_mlx_memory_policy(experimental_ram=True)
    memory.reclaim_mlx_memory()
    monkeypatch.setitem(sys.modules, "mlx.core", None)
    configure_mlx_memory_policy(experimental_ram=True)
    memory.reclaim_mlx_memory()
    assert steps[3:] == ["gc.collect"] * 2


def test_releasing_memory_keeps_the_limit_of_the_request(steps: list[Any]) -> None:
    configure_mlx_memory_policy(experimental_ram=True)
    release_accelerator_memory("stage15_mlxWhisper")
    assert [step for step in steps if isinstance(step, int)] == [256, 256]


# MARK: - Vision


def _image_text_model() -> Any:
    nn = pytest.importorskip("mlx.nn")

    class LanguageModel(nn.Module):  # type: ignore[misc, name-defined]
        def __init__(self) -> None:
            super().__init__()
            self.head = nn.Linear(8, 8)

    class ImageTextModel(nn.Module):  # type: ignore[misc, name-defined]
        """Keeps its vision part after loading, unlike the classes in `mlx-lm`."""

        def __init__(self) -> None:
            super().__init__()
            self.config = py_types.SimpleNamespace(model_type="gemma4")
            self.vision_tower = nn.Linear(1024, 1024)
            self.multi_modal_projector = nn.Linear(1024, 1024)
            self.embed_vision = nn.Linear(1024, 1024)
            self.language_model = LanguageModel()

        def __call__(self, tokens: Any) -> Any:
            return self.language_model.head(tokens)

    return ImageTextModel()


@pytest.mark.parametrize("repo", [GEMMA_4, QWEN_5])
def test_a_text_job_drops_the_vision_part_and_answers_the_same(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, repo: str) -> None:
    mx = pytest.importorskip("mlx.core")
    from mlx.utils import tree_flatten

    network = _image_text_model()
    mx.eval(network.parameters())
    prompt = mx.arange(8, dtype=mx.float32)
    before, active = network(prompt).tolist(), mx.get_active_memory()
    fake = FakeLM(monkeypatch, lambda _prompt: "")
    tokenizer = object()
    monkeypatch.setattr(sys.modules["mlx_lm"], "load", lambda _name, **_options: (network, tokenizer))
    cleared: list[int] = []
    clear_cache = mx.clear_cache
    monkeypatch.setattr(mx, "clear_cache", lambda: (clear_cache(), cleared.append(mx.get_cache_memory())))

    model, loaded_tokenizer = load_text_model(_local_copy(tmp_path, repo))
    assert model is network and loaded_tokenizer is tokenizer and not fake.loads
    assert [name for name, _ in tree_flatten(model.parameters())] == ["language_model.head.weight", "language_model.head.bias"]
    assert active - mx.get_active_memory() >= 3 * 1024 * 1024 * 4, "the vision weights are gone, not only unlinked"
    assert cleared == [0], "and they did not move to the cache"
    assert model(prompt).tolist() == before


def test_a_text_model_without_a_vision_part_stays_as_it_is(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, steps: list[Any]) -> None:
    FakeLM(monkeypatch, lambda _prompt: "")
    model, _ = load_text_model(_local_copy(tmp_path, QWEN_4))
    assert vars(model) == {} and steps == []


def test_ocr_keeps_the_vision_part_even_under_experimental(monkeypatch: pytest.MonkeyPatch, steps: list[Any]) -> None:
    network = _image_text_model()
    towers = (network.vision_tower, network.multi_modal_projector, network.embed_vision)
    fake = FakeVLM(monkeypatch, "gemma4", reply=lambda _prompt: "ok")
    _generation(monkeypatch, "mlx_vlm")
    load = sys.modules["mlx_vlm"].load  # type: ignore[attr-defined]
    monkeypatch.setattr(sys.modules["mlx_vlm"], "load", lambda name, **options: (network, load(name, **options)[1]))
    configure_mlx_memory_policy(experimental_ram=True, tight_budget=True)
    session = MLXVLMSession()
    assert session.transcribe(GEMMA, system="s", prompt="p", images=["image"], temperature=0.0) == "ok"
    assert (network.vision_tower, network.multi_modal_projector, network.embed_vision) == towers
    assert fake.generations[0]["image"] == ["image"] and fake.generations[0]["prefill_step_size"] == 256
    assert not {"kv_bits", "max_kv_size"} & fake.generations[0].keys()


def test_ocr_gives_memory_back_after_every_batch(monkeypatch: pytest.MonkeyPatch, tmp_path: Path, steps: list[Any]) -> None:
    def reply(prompt: str) -> str:
        steps.append("cue")
        return FakeVLM._numbered_reply(prompt)

    FakeVLM(monkeypatch, "gemma4", reply=reply)
    _generation(monkeypatch, "mlx_vlm")
    configure_mlx_memory_policy(experimental_ram=True)
    result = run_stage2_ocr(_payload(tmp_path, 5, GEMMA, batchSize=2))
    assert [row["text"] for row in result["cues"]] == _expected_texts(5)
    batch = ["cue", "cue", "gc.collect", "clear_cache"]
    assert steps[:11] == [256, *batch, *batch, "cue", "gc.collect"] and steps[11] == "clear_cache"


# MARK: - Request


def test_only_an_object_is_a_memory_policy() -> None:
    request = {"protocolVersion": PROTOCOL_VERSION, "requestID": "r", "command": "translate_subtitles", "translateSubtitles": {"cues": []}}
    assert parse_request_line(json.dumps(request))["requestID"] == "r"
    assert parse_request_line(json.dumps({**request, "memoryPolicy": {"tightBudget": True}}))["memoryPolicy"] == {"tightBudget": True}
    with pytest.raises(ProtocolError):
        parse_request_line(json.dumps({**request, "memoryPolicy": "experimental"}))


@pytest.mark.parametrize("name", [QWEN_5, "mlx-community/Qwen3-8B--4bit"])
def test_messages_name_the_model_and_not_its_folder(name: str) -> None:
    assert model_label(name) == name
    assert model_label(f"/Users/me/Library/Models/{name.replace('/', '--', 1)}") == name


def test_a_translation_from_a_folder_reports_the_model_name(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    FakeLM(monkeypatch, lambda prompt: _thought(QWEN_5, _translation(prompt)))
    event = _translate(_local_copy(tmp_path, QWEN_5), 1, None)
    assert QWEN_5 in json.dumps(event) and str(tmp_path) not in json.dumps(event)

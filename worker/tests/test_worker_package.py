import pathlib
import tomllib

from multi_lock_on_system_worker.main import health_payload


def test_health_payload():
    payload = health_payload()
    assert payload["ok"] is True
    assert payload["package"] == "multi_lock_on_system_worker"


def test_pyproject_defines_base_deps_extras_and_repo():
    pyproject_path = pathlib.Path(__file__).resolve().parents[1] / "pyproject.toml"
    data = tomllib.loads(pyproject_path.read_text(encoding="utf-8"))

    deps = " ".join(data["project"]["dependencies"])
    for pkg in ["google-genai", "pysubs2", "pillow", "numpy", "httpx", "openai"]:
        assert pkg in deps

    extras = data["project"]["optional-dependencies"]
    for extra in ["audio", "mlx-vlm", "paddle", "romanize"]:
        assert extra in extras

    assert data["project"]["urls"]["Repository"] == "https://github.com/MobiusGT/Multi-Lock-on-System"

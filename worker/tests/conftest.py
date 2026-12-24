import pytest


@pytest.fixture(autouse=True)
def isolate_worker_logs(tmp_path, monkeypatch):
    monkeypatch.setenv("MLS_LOG_DIR", str(tmp_path / "logs"))

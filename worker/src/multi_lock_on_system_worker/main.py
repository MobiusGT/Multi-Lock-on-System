"""Entry point for the Multi Lock-on System local Python worker."""

from __future__ import annotations

import json
import sys
from multi_lock_on_system_worker import __version__


def health_payload() -> dict[str, object]:
    return {
        "ok": True,
        "package": "multi_lock_on_system_worker",
        "version": __version__,
    }


def cli(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if "--health" in args:
        print(json.dumps(health_payload()))
        return 0
    print(json.dumps({"ok": True, "ready": True, "version": __version__}))
    return 0


if __name__ == "__main__":
    raise SystemExit(cli())

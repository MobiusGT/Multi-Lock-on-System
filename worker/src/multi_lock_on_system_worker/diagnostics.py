"""Request-local diagnostics. Never pass raw provider data to a log handler."""
import json
import logging
import os
import threading
import traceback
from contextvars import ContextVar
from datetime import datetime, timezone
from logging.handlers import RotatingFileHandler
from pathlib import Path

from .safety import redact, scrub

request_context = ContextVar("worker_request", default=("", ""))
_lock = threading.Lock()
_logger = logging.Logger("mls.worker")
_logger.propagate = False
_logger.setLevel(logging.INFO)


def log(event, **fields):
    path = Path(os.environ.get("MLS_LOG_DIR") or Path.home() / "Library/Logs/Multi Lock-on System") / "worker.log"
    try:
        with _lock:
            if not _logger.handlers or _logger.handlers[0].baseFilename != str(path.absolute()):
                for handler in _logger.handlers[:]:
                    _logger.removeHandler(handler)
                    handler.close()
                path.parent.mkdir(parents=True, exist_ok=True)
                _logger.addHandler(RotatingFileHandler(path, maxBytes=5 * 1024 * 1024, backupCount=5, encoding="utf-8"))
            level = logging.ERROR if "traceback" in fields else logging.INFO
            record = {"timestamp": datetime.now(timezone.utc).isoformat(), "event": event,
                      "level": logging.getLevelName(level)}
            record.update({k: scrub(v) if isinstance(v, str) else v for k, v in fields.items()})
            _logger.log(level, json.dumps(record))
        return redact(path)
    except (OSError, ValueError):
        return None


def capture(exc, event="worker_error", *, stage=None, model=None):
    """Diagnostics must never replace the exception being handled."""
    try:
        return _capture(exc, event, stage, model)
    except Exception:
        return {"root_cause": type(exc).__name__, "stage": redact(stage or request_context.get()[0])}


def _capture(exc, event, stage, model):
    active, selected = request_context.get()
    chain = []
    current = exc
    while current is not None and all(current is not item for item in chain):
        chain.append(current)
        current = current.__cause__ or current.__context__
    fields = {"stage": redact(stage or active), "model_id": redact(model or selected)}
    root = exc
    for item in chain:
        saved = getattr(item, "_worker_error", None)
        if saved and event != "cleanup_error":
            fields.update({k: v for k, v in saved.items() if v})
            if item is exc and saved == fields:
                return fields
            break
        response = getattr(item, "response", None)
        status = (getattr(response, "status_code", None) or getattr(item, "status_code", None)
                  or getattr(item, "code", None))
        root = item
        if isinstance(status, int) and 100 <= status <= 599:
            fields["http_status"] = status
            try:
                body = response.text
            except Exception:
                body = getattr(item, "details", None) or getattr(item, "body", None)
            if body:
                fields["error_body"] = redact(body)
            break
        if event == "cleanup_error":
            break
    fields.setdefault("root_cause", redact(f"{type(root).__name__}: {root}"))
    trace = "".join(traceback.format_exception(exc))
    # A provider may have suppressed the original exception with "from None".
    for item in chain:
        if item.__suppress_context__ and item.__context__ and item.__context__ is not item.__cause__:
            trace += "\nSuppressed context:\n" + "".join(traceback.format_exception(item.__context__))
    fields["log_path"] = log(event, **fields, traceback=trace)
    if exc is not None:
        exc._worker_error = fields
    return fields

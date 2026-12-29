"""Crash recovery for sequential worker commands sharing a job directory."""
import fcntl
import hashlib
import os
import threading
import time
import uuid
from contextvars import ContextVar
from functools import wraps
from pathlib import Path
from tempfile import TemporaryDirectory

from .diagnostics import capture, request_context
from .gemini import canonical_model
from .safety import atomic_write_json, confined_directory, confined_file, directory_fd, fingerprint_for, read_json, trusted_roots

active_run = ContextVar("active_run", default=None)


def inspect_manifest(path, *, stale_seconds=120):
    try:
        data = read_json(path)
        if not (isinstance(data, dict) and isinstance(data.get("stages"), dict)
                and isinstance(data.get("completed_stages"), list) and data.get("run_id")):
            return {}
        if data.get("status") == "running":
            pid = data.get("pid")
            if type(pid) is not int or pid <= 0 or time.time() - data.get("heartbeat_at", 0) > stale_seconds:
                data["status"] = "interrupted"
            else:
                try:
                    os.kill(pid, 0)
                except ProcessLookupError:
                    data["status"] = "interrupted"
                except PermissionError:
                    pass
        return data
    except (OSError, ValueError, TypeError, OverflowError):
        return {}


def digest(path, root):
    with confined_file(path, [root], 64 * 1024**2) as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


class RunManifest:
    def __init__(self, root, output, stage, fingerprint):
        self.path = root / "run_manifest.json"
        self.output = output
        self.stage = stage
        self.result = output / f"{stage}_result.json"
        self.lock = threading.RLock()
        self.stop = threading.Event()
        self.data = inspect_manifest(self.path)
        if self.data.get("status") == "running":
            raise RuntimeError("Another worker is running this job.")
        if not self.data:
            self.data = dict(run_id=uuid.uuid4().hex, started_at=time.time(), stages={}, completed_stages=[])
        self.data.update(pid=os.getpid(), status="running", active_stage=stage)
        self.completed = self.data["completed_stages"]
        self.previous = self.data["stages"].get(stage)
        self.entry = dict(fingerprint=fingerprint, completed_items=0, total_items=0,
                          artifact_paths=[], checkpoint_path=None)
        self.restart = False

    def persist(self):
        with self.lock:
            self.data["heartbeat_at"] = time.time()
            atomic_write_json(self.path, self.data)

    def heartbeat(self):
        while not self.stop.wait(15):
            try:
                self.persist()
            except Exception as exc:
                capture(exc, "heartbeat_error", stage=self.stage)

    def checkpoint(self, store):
        with self.lock:
            indices = store.completed_batch_indices()
            self.entry.update(completed_items=len(indices), total_items=store.total_batches,
                              checkpoint_path=str(store.manifest_path),
                              artifact_paths=[str(store.batch_path(i)) for i in indices])
            self.persist()

    def resume(self):
        old = self.previous
        if self.stage in self.completed:
            self.restart = True
            self.completed.remove(self.stage)
            try:
                paths = old["artifact_paths"]
                if (old["fingerprint"] == self.entry["fingerprint"] and str(self.result) in paths
                        and old["completed_items"] == old["total_items"]
                        and (not old["checkpoint_path"] or old["checkpoint_path"] in paths)
                        and set(paths) == set(old["digests"])
                        and all(digest(Path(p), self.output) == old["digests"][p] for p in paths)):
                    result = read_json(self.result)
                    if isinstance(result, dict):
                        self.completed.append(self.stage)
                        return result
            except (KeyError, TypeError, OSError, ValueError, OverflowError):
                pass
        self.data["stages"][self.stage] = self.entry
        return None

    def complete(self, result):
        atomic_write_json(self.result, result)
        paths = [*self.entry["artifact_paths"], str(self.result), *result.get("sheetPaths", [])]
        if checkpoint := self.entry["checkpoint_path"]:
            paths.append(checkpoint)
        name = {"stage15_stt": "stt.json", "stage25_enrich": "enrich.json", "stage35_qa": "qa.json"}.get(self.stage)
        if name and (self.output / name).is_file():
            paths.append(str(self.output / name))
        hashes = {p: digest(Path(p), self.output) for p in paths}
        with self.lock:
            if not self.entry["checkpoint_path"]:
                self.entry.update(completed_items=result.get("completedBatches", 0),
                                  total_items=result.get("totalBatches", 0))
            self.entry.update(artifact_paths=paths, digests=hashes)
            self.completed.append(self.stage)

    def execute(self, func, payload, kwargs):
        cached = self.resume()
        if cached is not None:
            self.data.update(status="completed", active_stage=None)
            self.persist()
            return cached
        self.persist()
        thread = threading.Thread(target=self.heartbeat, daemon=True)
        thread.start()
        token = active_run.set(self)
        model = payload.get("model") or payload.get("translatorModel") or request_context.get()[1]
        context = request_context.set((self.stage, model))
        status = "failed"
        try:
            result = func(payload, **kwargs)
            if result.get("pausedRateLimited") or result.get("missingLines"):
                # The next run keeps the batches and asks only for what is missing.
                status = "interrupted"
            else:
                self.complete(result)
                status = "completed"
            return result
        except BaseException as exc:
            if not isinstance(exc, Exception) or "cancel" in str(exc).lower():
                status = "interrupted"
            capture(exc, stage=self.stage)
            raise
        finally:
            request_context.reset(context)
            active_run.reset(token)
            self.stop.set()
            thread.join()
            self.data.update(status=status, active_stage=None if status == "completed" else self.stage)
            try:
                self.persist()
            except Exception as exc:
                if status == "completed":
                    raise
                capture(exc, "cleanup_error", stage=self.stage)


def _file_identity(path):
    if not path:
        return None
    try:
        stat = os.stat(path, follow_symlinks=False)
        return (stat.st_size, stat.st_mtime_ns, stat.st_ino)
    except (OSError, ValueError, TypeError):
        return None


def _identify_inputs(stage, payload, snapshots):
    # Include in-memory crops and source replacements at an unchanged path.
    for key in ("model", "translatorModel", "fallbackModel", "tieBreakerModel"):
        if isinstance(payload.get(key), str):
            payload[key] = canonical_model(payload[key])
    inputs = []
    if stage == "stage15_stt":
        inputs.append(payload.get("audioWavPath"))
    elif stage == "stage2_ocr":
        inputs.extend(c.get("cropPath") for c in payload.get("cues") or [] if isinstance(c, dict))
        inputs.extend(c.get("imagePath") for c in payload.get("styleSamples") or [] if isinstance(c, dict))
    if inputs:
        payload["_sourceStats"] = [_file_identity(path) for path in inputs]
    if snapshots:
        payload["_snapshotHashes"] = {k: hashlib.sha256(v).hexdigest() for k, v in snapshots.items()}


def checkpointed(stage, version=1, error=ValueError):
    """Track a stage through final output publication, including post-batch processing.
    A new `version` drops the checkpoints that an older format left behind.
    A folder outside the trusted ones is refused with `error` before anything is made. `internal_roots` of the call are folders
    of the worker itself."""
    def decorate(func):
        @wraps(func)
        def run(payload, **kwargs):
            directory = payload.get("outputDir") or payload.get("checkpointDir")
            internal = kwargs.get("internal_roots", ())
            if not directory and stage == "translate_subtitles":
                with TemporaryDirectory(prefix="mlos-translation-") as scratch:
                    return tracked(payload, scratch, (*internal, Path(scratch)), kwargs)
            return tracked(payload, directory, internal, kwargs)

        def tracked(payload, directory, internal, kwargs):
            try:
                output = confined_directory(directory, trusted_roots(*internal), stage)
            except ValueError as exc:
                raise error(f"Output folder rejected: {exc}") from exc
            root = output
            for parent in (output, output.parent, output.parent.parent):
                if parent.parent.name == "jobs" and parent.name == str(payload.get("jobID")):
                    root = parent
                    break
            payload = {**payload, "outputDir": str(output)}
            if version > 1:
                payload["_checkpointVersion"] = version
            _identify_inputs(stage, payload, kwargs.get("crop_snapshots"))
            with directory_fd(root) as fd:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                manifest = RunManifest(root, output, stage, fingerprint_for(payload))
                return manifest.execute(func, payload, kwargs)
        return run
    return decorate

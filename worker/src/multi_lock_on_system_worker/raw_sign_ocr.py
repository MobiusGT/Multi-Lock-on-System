"""Opt-in Raw Japanese Sign OCR & Translation worker handler (12-20b-2).

Zero new Python dependencies: reuses existing Stage 2 VLM/OCR provider clients,
path-confinement guards, rate-limit handling, token telemetry, and explicit
unified-memory cleanup. Never invoked automatically by extraction or export.
"""

from __future__ import annotations

import base64
import json
import math
import os
import stat
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Protocol, Sequence

from PIL import Image

from multi_lock_on_system_worker.credentials import optional_base_url, resolve_api_key, validate_base_url
from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.provider_http import client_args, gemini_client, post
from multi_lock_on_system_worker.safety import bounded_json, output_directory, prompt_field, strip_json_fences
from multi_lock_on_system_worker.stage2_ocr import normalize_gemini_thinking_level
from multi_lock_on_system_worker.telemetry import (
    TokenUsageAccumulator,
    extract_gemini_usage,
    extract_ollama_usage,
    extract_openai_usage,
)

Image.MAX_IMAGE_PIXELS = 40_000_000

VALID_SIGN_KINDS = frozenset({"title_card", "sign", "caption", "label"})
_KIND_ALIASES: dict[str, str] = {
    "title_card": "title_card",
    "titlecard": "title_card",
    "title": "title_card",
    "episode_title": "title_card",
    "sign": "sign",
    "board": "sign",
    "banner": "sign",
    "placard": "sign",
    "caption": "caption",
    "note": "caption",
    "text": "caption",
    "label": "label",
    "badge": "label",
    "nameplate": "label",
}

MAX_CROP_BYTES = 25 * 1024 * 1024
MAX_CROP_DIMENSION = 4096
MIN_BBOX_DIM = 0.005
DEFAULT_BATCH_SIZE = 8
MAX_CROPS_PER_REQUEST = 128

RAW_SIGN_SYSTEM_INSTRUCTION = (
    "You are an expert anime fansub typesetter and Japanese-to-target-language sign translator. "
    "For each numbered raw video sign crop, transcribe the visible Japanese text accurately and provide "
    "a concise, natural sign translation suitable for clean positioned ASS subtitles (\\an5\\pos). "
    "Classify each sign's suggested_kind as one of: title_card, sign, caption, label. "
    "If a crop has no readable Japanese text, is pure artwork/background noise, or is unreadable, "
    "return empty source_japanese and translated_text with a short skipped_reason (for example: "
    "'no_text', 'unreadable', or 'non_japanese_noise'). "
    "Return ONLY valid JSON matching the requested schema."
)

RAW_SIGN_RESPONSE_JSON_SCHEMA: dict[str, Any] = {
    "type": "object",
    "required": ["signs"],
    "properties": {
        "signs": {
            "type": "array",
            "items": {
                "type": "object",
                "required": [
                    "sign_id",
                    "source_japanese",
                    "translated_text",
                    "confidence",
                    "suggested_kind",
                ],
                "properties": {
                    "sign_id": {"type": "string"},
                    "source_japanese": {"type": "string"},
                    "translated_text": {"type": "string"},
                    "confidence": {"type": "number"},
                    "suggested_kind": {
                        "type": "string",
                        "enum": ["title_card", "sign", "caption", "label"],
                    },
                    "skipped_reason": {"type": ["string", "null"]},
                },
            },
        }
    },
}


class RawSignOCRError(RuntimeError):
    """Raised when raw sign OCR validation, path confinement, or provider execution fails."""

    def __init__(self, message: str, *, code: str = "raw_sign_ocr_error") -> None:
        super().__init__(message)
        self.code = code


class RawSignSchemaError(ValueError):
    """Raised when a VLM response violates the raw sign JSON schema."""


@dataclass(frozen=True)
class NormalizedBBox:
    x: float
    y: float
    width: float
    height: float

    def to_dict(self) -> dict[str, float]:
        return {
            "x": round(self.x, 6),
            "y": round(self.y, 6),
            "width": round(self.width, 6),
            "height": round(self.height, 6),
        }


@dataclass(frozen=True)
class RawSignCropSpec:
    sign_id: str
    crop_path: str
    bbox: NormalizedBBox
    start_ms: int
    end_ms: int
    hint_text: str = ""


@dataclass(frozen=True)
class RawSignProviderConfig:
    engine: str
    model: str
    target_language: str = "English"
    source_language: str = "jpn"
    media_resolution: str = "HIGH"
    thinking_level: str = "low"
    temperature: float = 0.0
    base_url: str | None = None
    role: str = "PRIMARY"


class RawSignProvider(Protocol):
    name: str
    uses_local_accelerator: bool
    last_usage: tuple[int, int, int]

    def recognize_and_translate(
        self,
        crops: Sequence[tuple[RawSignCropSpec, Path]],
        prompt: str,
        config: RawSignProviderConfig,
    ) -> str: ...


# MARK: - Validation & Path Confinement


def parse_and_normalize_bbox(raw: Any) -> NormalizedBBox:
    """Validates and clamps a normalized bounding box `(x, y, width, height)` into `[0.0, 1.0]`."""
    if not isinstance(raw, dict):
        raise RawSignOCRError("Each sign crop must include a bbox_normalized object.", code="invalid_bbox")

    values: dict[str, float] = {}
    for key in ("x", "y", "width", "height"):
        val = raw.get(key)
        if not isinstance(val, (int, float)) or isinstance(val, bool) or not math.isfinite(float(val)):
            raise RawSignOCRError(f"Bounding box field '{key}' must be a finite number.", code="invalid_bbox")
        values[key] = float(val)

    if values["width"] <= 0.0 or values["height"] <= 0.0:
        raise RawSignOCRError("Bounding box width and height must be positive.", code="invalid_bbox")

    x = min(1.0, max(0.0, values["x"]))
    y = min(1.0, max(0.0, values["y"]))
    w = min(1.0, max(MIN_BBOX_DIM, values["width"]))
    h = min(1.0, max(MIN_BBOX_DIM, values["height"]))

    if x + w > 1.0:
        if w >= 1.0:
            x = 0.0
            w = 1.0
        else:
            x = max(0.0, 1.0 - w)
    if y + h > 1.0:
        if h >= 1.0:
            y = 0.0
            h = 1.0
        else:
            y = max(0.0, 1.0 - h)

    return NormalizedBBox(x=x, y=y, width=w, height=h)


def _allowed_crop_roots(output_dir: Path, job_id: str) -> list[Path]:
    """Confines crop inputs to the job's `outputDir` (incl. `staged_inputs/`) and optional job `stage1/crops`."""
    roots: list[Path] = [output_dir]
    if output_dir.name == "raw_sign_ocr":
        job_dir = output_dir.parent
        parent_name = job_dir.parent.name
        if parent_name in {"Cache", "jobs"} and job_id and job_dir.name == job_id:
            stage1_dir = job_dir / "stage1"
            if stage1_dir.is_symlink():
                raise RawSignOCRError("Unsafe symlinked stage1 directory.", code="unsafe_crop_path")
            crops_dir = stage1_dir / "crops"
            if crops_dir.is_symlink():
                raise RawSignOCRError("Unsafe symlinked crops directory.", code="unsafe_crop_path")
            if crops_dir.is_dir():
                roots.append(crops_dir.resolve(strict=True))
    return roots


def validate_confined_crop_path(
    raw_path: str,
    allowed_roots: Sequence[Path],
) -> tuple[Path | None, str | None]:
    """Enforces strict symlink/traversal/root confinement, returning `(resolved_path, skipped_reason)`.

    Raises `RawSignOCRError(code="unsafe_crop_path")` for path-escape, relative path, `..` traversal,
    null-byte, non-regular file, or symlink attempts. Returns `(None, reason)` for missing/empty/corrupt
    files that are safely inside the allowed directory.
    """
    cleaned = raw_path.strip()
    if not cleaned:
        return None, "missing_crop"
    if "\x00" in cleaned:
        raise RawSignOCRError("Null byte in crop path.", code="unsafe_crop_path")

    candidate = Path(cleaned)
    if not candidate.is_absolute() or ".." in candidate.parts:
        raise RawSignOCRError("Crop path must be absolute without parent traversal.", code="unsafe_crop_path")

    resolved_roots: list[Path] = []
    for root in allowed_roots:
        if root.is_symlink():
            raise RawSignOCRError("Allowed crop root cannot be a symlink.", code="unsafe_crop_path")
        if root.exists():
            resolved_roots.append(root.resolve(strict=True))
    if not resolved_roots:
        raise RawSignOCRError("No valid confined crop root available.", code="unsafe_crop_path")

    # Reject symlinks anywhere along the path from the candidate upward until we reach an allowed root.
    cursor = candidate
    while True:
        if cursor.is_symlink():
            raise RawSignOCRError("Symlinked crop path or ancestor rejected.", code="unsafe_crop_path")
        if cursor in resolved_roots or cursor.parent == cursor:
            break
        cursor = cursor.parent

    resolved_candidate = candidate.resolve(strict=False)
    if not any(resolved_candidate.is_relative_to(root) for root in resolved_roots):
        raise RawSignOCRError("Crop path escapes allowed Cache/staged_inputs directory.", code="unsafe_crop_path")

    try:
        info = candidate.lstat()
    except FileNotFoundError:
        return None, "missing_crop"
    except OSError as exc:
        raise RawSignOCRError(f"Unable to inspect crop path: {exc}", code="unsafe_crop_path") from exc

    if stat.S_ISLNK(info.st_mode):
        raise RawSignOCRError("Symlinked crop file rejected.", code="unsafe_crop_path")
    if not stat.S_ISREG(info.st_mode):
        raise RawSignOCRError("Crop path must refer to a regular file.", code="unsafe_crop_path")
    if info.st_size == 0:
        return None, "empty_crop"
    if info.st_size > MAX_CROP_BYTES:
        return None, "oversized_crop"
    if candidate.suffix.lower() not in {".png", ".jpg", ".jpeg"}:
        return None, "unreadable_crop"

    try:
        with resolved_candidate.open("rb") as fh:
            header = fh.read(8)
        if header != b"\x89PNG\r\n\x1a\n" and not header.startswith(b"\xff\xd8\xff"):
            return None, "unreadable_crop"
        with Image.open(resolved_candidate, formats=("PNG", "JPEG")) as img:
            w, h = img.size
            if w <= 0 or h <= 0 or max(w, h) > MAX_CROP_DIMENSION or w * h > Image.MAX_IMAGE_PIXELS:
                return None, "unreadable_crop"
            img.verify()
    except Exception:
        return None, "unreadable_crop"

    return resolved_candidate, None


def _normalize_sign_kind(raw: Any) -> str:
    if not isinstance(raw, str):
        return "sign"
    cleaned = raw.strip().lower().replace("-", "_").replace(" ", "_")
    return _KIND_ALIASES.get(cleaned, "sign")


def parse_and_validate_raw_sign_response(
    raw_text: str,
    expected_sign_ids: Sequence[str],
) -> dict[str, dict[str, Any]]:
    """Parses and validates a raw sign OCR/translation JSON response keyed by `sign_id`."""
    cleaned = strip_json_fences(raw_text.strip())
    if not cleaned:
        raise RawSignSchemaError("Provider returned empty response text.")
    try:
        parsed = bounded_json(cleaned)
    except ValueError as exc:
        raise RawSignSchemaError(f"Malformed JSON from provider: {exc}") from exc

    if isinstance(parsed, dict):
        items = parsed.get("signs")
    elif isinstance(parsed, list):
        items = parsed
    else:
        raise RawSignSchemaError("Response must be a JSON object with 'signs' or a JSON array.")

    if not isinstance(items, list):
        raise RawSignSchemaError("Field 'signs' must be a JSON array.")

    expected_set = set(expected_sign_ids)
    by_id: dict[str, dict[str, Any]] = {}
    for idx, item in enumerate(items):
        if not isinstance(item, dict):
            raise RawSignSchemaError(f"Sign entry at index {idx} must be a JSON object.")
        raw_id = item.get("sign_id") if item.get("sign_id") is not None else item.get("signId")
        if raw_id is None:
            raw_id = item.get("id")
        if not isinstance(raw_id, str) or not raw_id.strip():
            raise RawSignSchemaError(f"Sign entry at index {idx} is missing string 'sign_id'.")
        sign_id = raw_id.strip()
        if sign_id not in expected_set:
            continue
        if sign_id in by_id:
            raise RawSignSchemaError(f"Duplicate sign_id {sign_id!r} in response.")

        source_jp = item.get("source_japanese")
        if source_jp is None:
            source_jp = item.get("sourceJapanese", "")
        if not isinstance(source_jp, str):
            raise RawSignSchemaError(f"Sign {sign_id} 'source_japanese' must be a string.")

        translated = item.get("translated_text")
        if translated is None:
            translated = item.get("translatedText", "")
        if not isinstance(translated, str):
            raise RawSignSchemaError(f"Sign {sign_id} 'translated_text' must be a string.")

        raw_conf = item.get("confidence", 0.0)
        if not isinstance(raw_conf, (int, float)) or isinstance(raw_conf, bool) or not math.isfinite(float(raw_conf)):
            raise RawSignSchemaError(f"Sign {sign_id} 'confidence' must be a finite number.")
        confidence = max(0.0, min(1.0, float(raw_conf)))

        raw_kind = item.get("suggested_kind") if item.get("suggested_kind") is not None else item.get("suggestedKind")
        suggested_kind = _normalize_sign_kind(raw_kind)

        raw_skip = item.get("skipped_reason") if "skipped_reason" in item else item.get("skippedReason")
        if raw_skip is not None and not isinstance(raw_skip, str):
            raise RawSignSchemaError(f"Sign {sign_id} 'skipped_reason' must be a string or null.")
        skipped_reason = raw_skip.strip() if isinstance(raw_skip, str) and raw_skip.strip() else None

        source_jp = source_jp.strip()
        translated = translated.strip()
        if not source_jp and not translated and skipped_reason is None:
            skipped_reason = "no_text"

        by_id[sign_id] = {
            "source_japanese": source_jp,
            "translated_text": translated,
            "confidence": confidence,
            "suggested_kind": suggested_kind,
            "skipped_reason": skipped_reason,
        }

    missing = [sid for sid in expected_sign_ids if sid not in by_id]
    if missing:
        raise RawSignSchemaError(f"Missing expected sign_id entries: {missing}")

    return by_id


def _build_raw_sign_prompt(
    crops: Sequence[RawSignCropSpec],
    *,
    target_language: str,
    glossary: Sequence[dict[str, str]],
    character_sheet_context: str,
    frame_width: int,
    frame_height: int,
    retry_feedback: str | None = None,
) -> str:
    lines: list[str] = [
        f"Target translation language: {prompt_field(target_language, 64)}",
        f"Source video frame dimensions: {frame_width}x{frame_height}",
        "Read the raw Japanese text in each attached sign crop and translate it cleanly for positioned ASS typesetting.",
    ]
    if glossary:
        lines.append("Show Glossary (use exact canonical spellings):")
        for entry in glossary[:40]:
            term = prompt_field(entry.get("term", ""), 96)
            reading = prompt_field(entry.get("reading", ""), 96)
            cat = prompt_field(entry.get("category", "Term"), 32)
            if term:
                suffix = f" ({reading})" if reading else ""
                lines.append(f"- [{cat}] {term}{suffix}")
    if character_sheet_context:
        lines.append("Character Sheet Hints:")
        lines.append(prompt_field(character_sheet_context, 1024))

    lines.append("Sign crops in attached image order:")
    for idx, spec in enumerate(crops, start=1):
        hint = f" | hint={prompt_field(spec.hint_text, 128)}" if spec.hint_text else ""
        lines.append(
            f"{idx}. sign_id={spec.sign_id!r} "
            f"time={spec.start_ms}..{spec.end_ms}ms "
            f"bbox=({spec.bbox.x:.3f},{spec.bbox.y:.3f},{spec.bbox.width:.3f},{spec.bbox.height:.3f}){hint}"
        )

    lines.append(
        'Return ONLY JSON: {"signs":[{"sign_id":"...","source_japanese":"...","translated_text":"...",'
        '"confidence":0.95,"suggested_kind":"sign","skipped_reason":null}]}'
    )
    if retry_feedback:
        lines.append(f"Correction required: {prompt_field(retry_feedback, 320)}")
    return "\n".join(lines)


# MARK: - Provider Implementations (Zero New Dependencies)


def _image_mime_type(path: Path) -> str:
    return "image/jpeg" if path.suffix.lower() in {".jpg", ".jpeg"} else "image/png"


class GeminiRawSignProvider:
    name = "geminiAPI"
    uses_local_accelerator = False

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def recognize_and_translate(
        self,
        crops: Sequence[tuple[RawSignCropSpec, Path]],
        prompt: str,
        config: RawSignProviderConfig,
    ) -> str:
        from google.genai import types

        api_key = resolve_api_key("gemini", config.base_url, config.role)
        if not api_key:
            raise RawSignOCRError("Missing Gemini credential for raw sign OCR.")

        res_map = {
            "MEDIUM": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_MEDIUM,
            "HIGH": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_HIGH,
            "ULTRA_HIGH": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_ULTRA_HIGH,
        }
        part_res = res_map.get(config.media_resolution.upper(), types.PartMediaResolutionLevel.MEDIA_RESOLUTION_HIGH)
        clamped_thinking = normalize_gemini_thinking_level(config.thinking_level, config.model)
        thinking_map = {
            "low": types.ThinkingLevel.LOW,
            "medium": types.ThinkingLevel.MEDIUM,
            "high": types.ThinkingLevel.HIGH,
            "xhigh": types.ThinkingLevel.XHIGH,
        }

        contents: list[Any] = []
        for spec, path in crops:
            contents.append(f"Sign crop {spec.sign_id}:")
            contents.append(
                types.Part.from_bytes(
                    data=path.read_bytes(),
                    mime_type=_image_mime_type(path),
                    media_resolution=part_res,
                )
            )
        contents.append(prompt)

        gen_config = types.GenerateContentConfig(
            system_instruction=RAW_SIGN_SYSTEM_INSTRUCTION,
            temperature=float(config.temperature),
            response_mime_type="application/json",
            response_json_schema=RAW_SIGN_RESPONSE_JSON_SCHEMA,
            thinking_config=types.ThinkingConfig(thinking_level=thinking_map[clamped_thinking]),
        )
        client = gemini_client(api_key)
        try:
            response = client.models.generate_content(
                model=config.model,
                contents=contents,
                config=gen_config,
            )
        finally:
            client.close()
        self.last_usage = extract_gemini_usage(response)
        text = getattr(response, "text", None)
        if not isinstance(text, str) or not text.strip():
            raise RawSignOCRError("Gemini API returned an empty response.")
        return text


class OpenAICustomRawSignProvider:
    name = "openAICustomVision"
    uses_local_accelerator = False

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def recognize_and_translate(
        self,
        crops: Sequence[tuple[RawSignCropSpec, Path]],
        prompt: str,
        config: RawSignProviderConfig,
    ) -> str:
        from urllib.parse import urlsplit

        base_url = optional_base_url(config.base_url)
        host = urlsplit(base_url).hostname if base_url else None
        if host and host not in {"api.anthropic.com", "api.openai.com"}:
            provider = RemoteLANRawSignProvider()
            text = provider.recognize_and_translate(crops, prompt, config)
            self.last_usage = provider.last_usage
            return text

        is_anthropic = host == "api.anthropic.com" if host else "claude" in config.model.lower()
        api_key = resolve_api_key("anthropic" if is_anthropic else "openai", base_url, config.role)
        if not api_key:
            raise RawSignOCRError("Vision API key is missing from worker environment.")

        if is_anthropic:
            endpoint = (base_url or "https://api.anthropic.com").removesuffix("/v1") + "/v1/messages"
            blocks: list[dict[str, Any]] = []
            for spec, path in crops:
                b64 = base64.b64encode(path.read_bytes()).decode("ascii")
                blocks.append({"type": "text", "text": f"Sign crop {spec.sign_id}:"})
                blocks.append(
                    {"type": "image", "source": {"type": "base64", "media_type": _image_mime_type(path), "data": b64}}
                )
            blocks.append({"type": "text", "text": prompt})
            resp = post(
                endpoint,
                headers={
                    "x-api-key": api_key,
                    "anthropic-version": "2023-06-01",
                    "content-type": "application/json",
                },
                json={
                    "model": config.model,
                    "max_tokens": 4096,
                    "temperature": float(config.temperature),
                    "system": RAW_SIGN_SYSTEM_INSTRUCTION,
                    "messages": [{"role": "user", "content": blocks}],
                },
                timeout=120.0,
            )
            resp.raise_for_status()
            data = bounded_json(resp.content)
            self.last_usage = extract_openai_usage(data)
            return "\n".join(b.get("text", "") for b in data.get("content", []) if b.get("type") == "text").strip()

        import httpx
        from openai import OpenAI

        detail = "low" if config.media_resolution.upper() == "MEDIUM" else "high"
        user_content: list[dict[str, Any]] = []
        for spec, path in crops:
            b64 = base64.b64encode(path.read_bytes()).decode("ascii")
            mime = _image_mime_type(path)
            user_content.append({"type": "text", "text": f"Sign crop {spec.sign_id}:"})
            user_content.append({"type": "image_url", "image_url": {"url": f"data:{mime};base64,{b64}", "detail": detail}})
        user_content.append({"type": "text", "text": prompt})

        with OpenAI(
            api_key=api_key,
            base_url=base_url or "https://api.openai.com/v1",
            http_client=httpx.Client(timeout=120.0, **client_args()),
            timeout=120.0,
            max_retries=0,
        ) as client:
            completion = client.chat.completions.create(
                model=config.model,
                temperature=float(config.temperature),
                response_format={"type": "json_object"},
                messages=[
                    {"role": "system", "content": RAW_SIGN_SYSTEM_INSTRUCTION},
                    {"role": "user", "content": user_content},
                ],
            )
        self.last_usage = extract_openai_usage(completion)
        return (completion.choices[0].message.content or "").strip()


class MLXVLMRawSignProvider:
    name = "mlxVLM"
    uses_local_accelerator = True

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def recognize_and_translate(
        self,
        crops: Sequence[tuple[RawSignCropSpec, Path]],
        prompt: str,
        config: RawSignProviderConfig,
    ) -> str:
        try:
            import mlx_vlm
            from mlx_vlm.prompt_utils import apply_chat_template
        except ImportError as exc:
            raise RawSignOCRError(
                "mlx-vlm is not installed. Enable 'Local Vision LLM (mlx-vlm)' in Settings > Dependencies."
            ) from exc

        model = None
        processor = None
        try:
            model, processor = mlx_vlm.load(config.model)
            image_paths = [str(path) for _, path in crops]
            full_prompt = f"{RAW_SIGN_SYSTEM_INSTRUCTION}\n\n{prompt}"
            formatted = apply_chat_template(
                processor,
                model.config,
                full_prompt,
                num_images=len(image_paths),
            )
            output = mlx_vlm.generate(
                model,
                processor,
                formatted,
                image=image_paths,
                temp=float(config.temperature),
                max_tokens=4096,
            )
            self.last_usage = (0, 0, 0)
            if isinstance(output, str):
                return output
            return str(getattr(output, "text", output))
        finally:
            del model
            del processor
            release_accelerator_memory("raw_sign_ocr_mlx_vlm")


class OllamaLlamaCppRawSignProvider:
    name = "ollamaLlamaCpp"
    uses_local_accelerator = False

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def recognize_and_translate(
        self,
        crops: Sequence[tuple[RawSignCropSpec, Path]],
        prompt: str,
        config: RawSignProviderConfig,
    ) -> str:
        base_url = validate_base_url(config.base_url or "http://127.0.0.1:11434")
        images_b64 = [base64.b64encode(path.read_bytes()).decode("ascii") for _, path in crops]

        if base_url.endswith("/v1"):
            content: list[dict[str, Any]] = []
            for (spec, path), b64 in zip(crops, images_b64):
                content.append({"type": "text", "text": f"Sign crop {spec.sign_id}:"})
                content.append({"type": "image_url", "image_url": {"url": f"data:{_image_mime_type(path)};base64,{b64}"}})
            content.append({"type": "text", "text": prompt})
            resp = post(
                f"{base_url}/chat/completions",
                json={
                    "model": config.model,
                    "temperature": float(config.temperature),
                    "response_format": {"type": "json_object"},
                    "messages": [
                        {"role": "system", "content": RAW_SIGN_SYSTEM_INSTRUCTION},
                        {"role": "user", "content": content},
                    ],
                },
                timeout=180.0,
            )
            resp.raise_for_status()
            data = bounded_json(resp.content)
            self.last_usage = extract_openai_usage(data)
            return (data["choices"][0]["message"]["content"] or "").strip()

        resp = post(
            f"{base_url}/api/chat",
            json={
                "model": config.model,
                "stream": False,
                "format": "json",
                "options": {"temperature": float(config.temperature)},
                "messages": [
                    {"role": "system", "content": RAW_SIGN_SYSTEM_INSTRUCTION},
                    {"role": "user", "content": prompt, "images": images_b64},
                ],
            },
            timeout=180.0,
        )
        resp.raise_for_status()
        data = bounded_json(resp.content)
        self.last_usage = extract_ollama_usage(data)
        return str(data.get("message", {}).get("content", "")).strip()


class RemoteLANRawSignProvider:
    name = "remoteLAN"
    uses_local_accelerator = False

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def recognize_and_translate(
        self,
        crops: Sequence[tuple[RawSignCropSpec, Path]],
        prompt: str,
        config: RawSignProviderConfig,
    ) -> str:
        base_url = optional_base_url(config.base_url)
        if not base_url:
            raise RawSignOCRError("LAN / Remote Server URL is missing.")
        token = resolve_api_key("remoteLAN", base_url, config.role) if config.engine == "remoteLAN" else ""
        headers: dict[str, str] = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"

        images_b64 = [base64.b64encode(path.read_bytes()).decode("ascii") for _, path in crops]
        if config.engine == "openAICustomVision" or base_url.endswith("/v1"):
            content: list[dict[str, Any]] = []
            for (spec, path), b64 in zip(crops, images_b64):
                content.append({"type": "text", "text": f"Sign crop {spec.sign_id}:"})
                content.append({"type": "image_url", "image_url": {"url": f"data:{_image_mime_type(path)};base64,{b64}"}})
            content.append({"type": "text", "text": prompt})
            resp = post(
                f"{base_url}/chat/completions",
                headers=headers,
                json={
                    "model": config.model,
                    "temperature": float(config.temperature),
                    "response_format": {"type": "json_object"},
                    "messages": [
                        {"role": "system", "content": RAW_SIGN_SYSTEM_INSTRUCTION},
                        {"role": "user", "content": content},
                    ],
                },
                timeout=180.0,
            )
            resp.raise_for_status()
            data = bounded_json(resp.content)
            self.last_usage = extract_openai_usage(data)
            return (data["choices"][0]["message"]["content"] or "").strip()

        resp = post(
            f"{base_url}/api/chat",
            headers=headers,
            json={
                "model": config.model,
                "stream": False,
                "format": "json",
                "options": {"temperature": float(config.temperature)},
                "messages": [
                    {"role": "system", "content": RAW_SIGN_SYSTEM_INSTRUCTION},
                    {"role": "user", "content": prompt, "images": images_b64},
                ],
            },
            timeout=180.0,
        )
        resp.raise_for_status()
        data = bounded_json(resp.content)
        self.last_usage = extract_ollama_usage(data)
        return str(data.get("message", {}).get("content", "")).strip()


class PaddleOCRRawSignProvider:
    name = "paddleOCR"
    uses_local_accelerator = True

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def recognize_and_translate(
        self,
        crops: Sequence[tuple[RawSignCropSpec, Path]],
        prompt: str,
        config: RawSignProviderConfig,
    ) -> str:
        try:
            from rapidocr_onnxruntime import RapidOCR
        except ImportError as exc:
            raise RawSignOCRError(
                "rapidocr-onnxruntime is not installed. Enable 'Local PaddleOCR (RapidOCR)' in Settings > Dependencies."
            ) from exc

        ocr = RapidOCR()
        out: list[dict[str, Any]] = []
        try:
            for spec, path in crops:
                raw_out, _ = ocr(str(path))
                if raw_out:
                    lines = [str(row[1]).strip() for row in raw_out if len(row) >= 3 and str(row[1]).strip()]
                    scores = [float(row[2]) for row in raw_out if len(row) >= 3]
                    text = "\n".join(lines).strip()
                    conf = sum(scores) / len(scores) if scores else 0.8
                else:
                    text = ""
                    conf = 0.0
                out.append(
                    {
                        "sign_id": spec.sign_id,
                        "source_japanese": text,
                        "translated_text": "",
                        "confidence": max(0.0, min(1.0, conf)),
                        "suggested_kind": "sign",
                        "skipped_reason": None if text else "no_text",
                    }
                )
        finally:
            del ocr
            release_accelerator_memory("raw_sign_ocr_paddle")
        self.last_usage = (0, 0, 0)
        return json.dumps({"signs": out}, ensure_ascii=False)


class MockRawSignProvider:
    name = "mock"
    uses_local_accelerator = False

    def __init__(self, responses: Sequence[str]) -> None:
        self._responses = list(responses)
        self._cursor = 0
        self.last_usage: tuple[int, int, int] = (0, 0, 0)
        self.calls: list[tuple[list[str], str, RawSignProviderConfig]] = []

    def recognize_and_translate(
        self,
        crops: Sequence[tuple[RawSignCropSpec, Path]],
        prompt: str,
        config: RawSignProviderConfig,
    ) -> str:
        self.calls.append(([spec.sign_id for spec, _ in crops], prompt, config))
        if not self._responses:
            raise RawSignOCRError("MockRawSignProvider has no scripted responses.")
        idx = min(self._cursor, len(self._responses) - 1)
        self._cursor += 1
        return self._responses[idx]


_PROVIDERS: dict[str, Callable[[], RawSignProvider]] = {
    "geminiAPI": GeminiRawSignProvider,
    "openAICustomVision": OpenAICustomRawSignProvider,
    "mlxVLM": MLXVLMRawSignProvider,
    "ollamaLlamaCpp": OllamaLlamaCppRawSignProvider,
    "remoteLAN": RemoteLANRawSignProvider,
    "paddleOCR": PaddleOCRRawSignProvider,
}


# MARK: - Entry Point


def _parse_int(raw: Any, field_name: str, *, minimum: int = 0) -> int:
    if isinstance(raw, bool) or not isinstance(raw, int):
        raise RawSignOCRError(f"Field '{field_name}' must be an integer.", code="invalid_payload")
    if raw < minimum:
        raise RawSignOCRError(f"Field '{field_name}' must be >= {minimum}.", code="invalid_payload")
    return raw


def run_raw_sign_ocr(
    payload: dict[str, Any],
    *,
    provider_override: RawSignProvider | None = None,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
) -> dict[str, Any]:
    """Executes opt-in raw Japanese sign OCR & translation on confined sign crops."""
    if not isinstance(payload, dict):
        raise RawSignOCRError("rawSignOCR payload must be a JSON object.", code="invalid_payload")

    job_id = str(payload.get("jobID") or "").strip()
    engine = str(payload.get("engine") or "geminiAPI").strip()
    model = str(payload.get("model") or "gemini-4-hydrogen").strip()
    target_language = str(payload.get("targetLanguage") or "English").strip() or "English"
    source_language = str(payload.get("sourceLanguage") or "jpn").strip() or "jpn"
    media_resolution = str(payload.get("mediaResolution") or "HIGH").strip()
    thinking_level = str(payload.get("thinkingLevel") or "low").strip()
    temperature = float(payload.get("temperature") or 0.0)
    base_url = optional_base_url(payload.get("baseURL"))
    frame_width = _parse_int(payload.get("frameWidth", 1920), "frameWidth", minimum=2)
    frame_height = _parse_int(payload.get("frameHeight", 1080), "frameHeight", minimum=2)
    batch_size = max(1, min(16, int(payload.get("batchSize") or DEFAULT_BATCH_SIZE)))

    try:
        output_dir = output_directory(payload.get("outputDir"), "raw-sign-ocr")
    except ValueError as exc:
        raise RawSignOCRError(str(exc), code="unsafe_crop_path") from exc

    raw_crops = payload.get("crops")
    if not isinstance(raw_crops, list):
        raise RawSignOCRError("Field 'crops' must be a list of sign crop objects.", code="invalid_payload")
    if len(raw_crops) > MAX_CROPS_PER_REQUEST:
        raise RawSignOCRError(
            f"Too many sign crops ({len(raw_crops)}); maximum is {MAX_CROPS_PER_REQUEST}.",
            code="invalid_payload",
        )

    allowed_roots = _allowed_crop_roots(output_dir, job_id)
    specs: list[RawSignCropSpec] = []
    seen_ids: set[str] = set()
    for idx, item in enumerate(raw_crops):
        if not isinstance(item, dict):
            raise RawSignOCRError(f"Sign crop at index {idx} must be a JSON object.", code="invalid_payload")
        sign_id = str(item.get("sign_id") or item.get("signId") or "").strip()
        if not sign_id:
            raise RawSignOCRError(f"Sign crop at index {idx} is missing non-empty 'sign_id'.", code="invalid_payload")
        if sign_id in seen_ids:
            raise RawSignOCRError(f"Duplicate sign_id {sign_id!r} in rawSignOCR request.", code="invalid_payload")
        seen_ids.add(sign_id)

        raw_crop_path = item.get("crop_path") if "crop_path" in item else item.get("cropPath", "")
        if not isinstance(raw_crop_path, str):
            raise RawSignOCRError(f"Sign crop {sign_id} 'crop_path' must be a string.", code="invalid_payload")

        bbox_raw = item.get("bbox_normalized") if "bbox_normalized" in item else item.get("bboxNormalized")
        bbox = parse_and_normalize_bbox(bbox_raw)

        start_raw = item.get("start_ms") if "start_ms" in item else item.get("startMs", 0)
        end_raw = item.get("end_ms") if "end_ms" in item else item.get("endMs", start_raw)
        start_ms = _parse_int(start_raw, "start_ms", minimum=0)
        end_ms = _parse_int(end_raw, "end_ms", minimum=start_ms)
        hint_text = str(item.get("hint_text") or item.get("hintText") or "").strip()

        specs.append(
            RawSignCropSpec(
                sign_id=sign_id,
                crop_path=raw_crop_path,
                bbox=bbox,
                start_ms=start_ms,
                end_ms=end_ms,
                hint_text=hint_text,
            )
        )

    glossary = [
        {
            "term": str(g.get("term", "")),
            "reading": str(g.get("reading", "")),
            "category": str(g.get("category", "Term")),
        }
        for g in (payload.get("glossary") or [])
        if isinstance(g, dict)
    ]
    character_sheet_context = str(payload.get("characterSheetContext") or "").strip()

    config = RawSignProviderConfig(
        engine=engine,
        model=model,
        target_language=target_language,
        source_language=source_language,
        media_resolution=media_resolution,
        thinking_level=thinking_level,
        temperature=temperature,
        base_url=base_url,
        role=os.environ.get("MLOS_REQUEST_ROLE", "PRIMARY"),
    )

    usage = TokenUsageAccumulator()
    valid_crops: list[tuple[RawSignCropSpec, Path]] = []
    skipped_records: dict[str, dict[str, Any]] = {}

    for spec in specs:
        resolved_path, skip_reason = validate_confined_crop_path(spec.crop_path, allowed_roots)
        if resolved_path is None:
            skipped_records[spec.sign_id] = {
                "sign_id": spec.sign_id,
                "source_japanese": "",
                "translated_text": "",
                "confidence": 0.0,
                "bbox_normalized": spec.bbox.to_dict(),
                "start_ms": spec.start_ms,
                "end_ms": spec.end_ms,
                "suggested_kind": "sign",
                "skipped_reason": skip_reason or "unreadable_crop",
            }
        else:
            valid_crops.append((spec, resolved_path))

    mock_responses = payload.get("mockResponses")
    if provider_override is not None:
        provider: RawSignProvider = provider_override
    elif isinstance(mock_responses, list) and mock_responses:
        provider = MockRawSignProvider([str(r) for r in mock_responses])
    elif engine in _PROVIDERS:
        provider = _PROVIDERS[engine]()
    else:
        raise RawSignOCRError(
            f"Unsupported raw sign OCR provider {engine!r}. Supported: {sorted(_PROVIDERS)}",
            code="unsupported_provider",
        )

    recognized_by_id: dict[str, dict[str, Any]] = {}
    batches = [valid_crops[i : i + batch_size] for i in range(0, len(valid_crops), batch_size)]
    total_batches = len(batches)

    try:
        for batch_idx, batch in enumerate(batches):
            if on_progress is not None:
                on_progress(
                    batch_idx / max(1, total_batches),
                    batch_idx + 1,
                    total_batches,
                    f"Reading raw Japanese signs (batch {batch_idx + 1}/{total_batches})…",
                )
            batch_specs = [spec for spec, _ in batch]
            expected_ids = [spec.sign_id for spec in batch_specs]

            last_schema_err: Exception | None = None
            retry_feedback: str | None = None
            validated: dict[str, dict[str, Any]] | None = None

            for attempt in range(2):
                prompt = _build_raw_sign_prompt(
                    batch_specs,
                    target_language=target_language,
                    glossary=glossary,
                    character_sheet_context=character_sheet_context,
                    frame_width=frame_width,
                    frame_height=frame_height,
                    retry_feedback=retry_feedback,
                )
                raw_response = provider.recognize_and_translate(batch, prompt, config)
                in_tok, cached_tok, out_tok = getattr(provider, "last_usage", (0, 0, 0))
                usage.record_request(
                    input_tokens=in_tok,
                    cached_tokens=cached_tok,
                    output_tokens=out_tok,
                    requests=1,
                )
                try:
                    validated = parse_and_validate_raw_sign_response(raw_response, expected_ids)
                    break
                except RawSignSchemaError as exc:
                    last_schema_err = exc
                    retry_feedback = f"Schema error: {exc}. Include exact sign_id values {expected_ids}."

            if validated is None:
                raise RawSignOCRError(
                    f"Raw sign OCR batch {batch_idx + 1} failed schema validation: {last_schema_err}",
                    code="schema_validation_error",
                )

            for spec in batch_specs:
                rec = validated[spec.sign_id]
                recognized_by_id[spec.sign_id] = {
                    "sign_id": spec.sign_id,
                    "source_japanese": rec["source_japanese"],
                    "translated_text": rec["translated_text"],
                    "confidence": rec["confidence"],
                    "bbox_normalized": spec.bbox.to_dict(),
                    "start_ms": spec.start_ms,
                    "end_ms": spec.end_ms,
                    "suggested_kind": rec["suggested_kind"],
                    "skipped_reason": rec["skipped_reason"],
                }
    finally:
        report = release_accelerator_memory(f"raw_sign_ocr_{engine}")
        if on_memory is not None:
            on_memory(report)

    ordered_signs = [
        recognized_by_id[spec.sign_id] if spec.sign_id in recognized_by_id else skipped_records[spec.sign_id]
        for spec in specs
    ]

    if on_progress is not None:
        on_progress(1.0, max(1, total_batches), max(1, total_batches), f"Processed {len(ordered_signs)} sign crops.")

    return {
        "signs": ordered_signs,
        "provider": engine,
        "model": model,
        "targetLanguage": target_language,
        "frameWidth": frame_width,
        "frameHeight": frame_height,
        "memoryReleased": report.released_any,
        "usage": usage.to_dict(),
    }

"""Pluggable Stage 2 Vision OCR with sparse JSON decoding, prefix-cache ordering, crop dedup, bitmap smart-res, and token telemetry."""

from __future__ import annotations

import base64
import math
import json
import os
import re
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any, Callable, Protocol, Sequence

from .run_manifest import checkpointed
from .gemini import canonical_model, output_options
from .safety import bounded_json, confined_directory, fingerprint_for, strip_json_fences, trusted_roots
from .provider_http import gemini_client, post, client_args, provider_session, safe_close
from multi_lock_on_system_worker.credentials import optional_base_url, resolve_api_key, validate_base_url
from multi_lock_on_system_worker.contact_sheet import (
    ContactSheetArtifact,
    CueSpec,
    GlossaryEntrySpec,
    STTSnippetSpec,
    StyleSampleSpec,
    safe_image_bytes,
    build_contact_sheet,
    build_single_crop,
    build_style_samples_strip,
    deduplicate_cues_by_crop,
    split_into_batches,
)
from multi_lock_on_system_worker.memory import MemoryReleaseReport, reclaim_mlx_memory, release_accelerator_memory
from multi_lock_on_system_worker.mlx_vlm_session import (
    MLXVLMNotInstalledError,
    MLXVLMSession,
    is_paddleocr_vl,
    reads_one_cue_per_image,
)
from multi_lock_on_system_worker.prompts import (
    STAGE2_RESPONSE_JSON_SCHEMA,
    STAGE2_SYSTEM_INSTRUCTION,
    TYPESET_CATEGORIES,
    build_batch_prompt,
    build_static_prefix_text,
    build_variable_batch_prompt,
)
from multi_lock_on_system_worker.rate_limit import (
    BatchCheckpointStore,
    DailyQuotaExhaustedError,
    RateLimitEvent,
    execute_with_rate_limit_guard,
)
from multi_lock_on_system_worker.telemetry import (
    TokenUsageAccumulator,
    extract_gemini_usage,
    extract_ollama_usage,
    extract_openai_usage,
)

HEX_COLOR_RE = re.compile(r"^#?[0-9A-Fa-f]{6}$")
BITMAP_FAST_PATH_MIN_CONFIDENCE = 0.94
BITMAP_ESCALATE_CONFIDENCE = 0.85
# This many blank replies without a single answer in between point to a broken model, not to empty screens.
MAX_BLANK_REPLIES = 5


class SchemaValidationError(ValueError):
    """Raised when a Stage 2 provider returns malformed JSON or violates required cue fields."""


class Stage2ProviderError(RuntimeError):
    """Raised when a Stage 2 provider cannot complete transcription."""


@dataclass(frozen=True)
class Stage2ProviderConfig:
    engine: str
    model: str
    media_resolution: str = "HIGH"
    thinking_level: str = "low"
    temperature: float = 0.0
    base_url: str | None = None
    source_language: str = "jpn"
    batch_size: int = 24
    max_retries: int = 2
    role: str = "PRIMARY"


class Stage2Provider(Protocol):
    name: str
    uses_local_accelerator: bool

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str: ...


# MARK: - Sparse Strict JSON Validation


def _extract_json_text(raw_text: str) -> str:
    stripped = raw_text.strip()
    if not stripped:
        raise SchemaValidationError("Provider returned empty response text.")
    return strip_json_fences(stripped)


def parse_and_validate_stage2_response(
    raw_text: str,
    expected_labels: Sequence[str],
) -> list[dict[str, Any]]:
    """Validates a Stage 2 JSON payload (sparse or full) against required id/text/confidence and exact #001..#0NN labels.

    Omitted boolean fields default to False and omitted nullable fields default to None, cutting output tokens ~60%
    while strictly rejecting invalid types when a field IS provided.
    """
    candidate = _extract_json_text(raw_text)
    try:
        parsed = bounded_json(candidate)
    except ValueError as exc:
        raise SchemaValidationError(f"Malformed JSON from provider: {exc}") from exc

    if isinstance(parsed, dict):
        cues_raw = parsed.get("cues")
    elif isinstance(parsed, list):
        cues_raw = parsed
    else:
        raise SchemaValidationError("Response root must be a JSON object with 'cues' array or a JSON list.")

    if not isinstance(cues_raw, list):
        raise SchemaValidationError("Field 'cues' must be a JSON array.")

    by_label: dict[str, dict[str, Any]] = {}
    for idx, item in enumerate(cues_raw):
        if not isinstance(item, dict):
            raise SchemaValidationError(f"Cue item at index {idx} must be a JSON object.")

        label = item.get("id")
        if not isinstance(label, str) or not label.strip():
            raise SchemaValidationError(f"Cue item at index {idx} is missing string 'id'.")
        normalized_label = label.strip()
        if not normalized_label.startswith("#") and normalized_label.isdigit():
            normalized_label = f"#{int(normalized_label):03d}"

        if normalized_label in by_label:
            raise SchemaValidationError(f"Duplicate cue id {normalized_label!r} in provider response.")

        text = item.get("text")
        if not isinstance(text, str):
            raise SchemaValidationError(f"Cue {normalized_label} field 'text' must be a string.")

        parsed_bools: dict[str, bool] = {}
        for bool_field in (
            "italic",
            "is_dual_speaker",
            "is_source_hardsub_or_noise",
            "is_text_clipped",
            "is_typeset",
        ):
            raw_val = item.get(bool_field)
            if raw_val is None:
                parsed_bools[bool_field] = False
            elif isinstance(raw_val, bool):
                parsed_bools[bool_field] = raw_val
            else:
                raise SchemaValidationError(f"Cue {normalized_label} field '{bool_field}' must be a boolean.")

        raw_typeset_category = item.get("typeset_category")
        typeset_category: str | None = None
        if raw_typeset_category is not None:
            if not isinstance(raw_typeset_category, str):
                raise SchemaValidationError(f"Cue {normalized_label} field 'typeset_category' must be string or null.")
            cleaned_cat = raw_typeset_category.strip().lower()
            if cleaned_cat:
                if cleaned_cat not in TYPESET_CATEGORIES:
                    raise SchemaValidationError(
                        f"Cue {normalized_label} field 'typeset_category' {cleaned_cat!r} must be one of {sorted(TYPESET_CATEGORIES)}."
                    )
                typeset_category = cleaned_cat

        raw_color = item.get("text_color_hex")
        text_color_hex: str | None = None
        if raw_color is not None:
            if not isinstance(raw_color, str):
                raise SchemaValidationError(f"Cue {normalized_label} field 'text_color_hex' must be string or null.")
            cleaned_hex = raw_color.strip()
            if cleaned_hex:
                if not HEX_COLOR_RE.match(cleaned_hex):
                    raise SchemaValidationError(f"Cue {normalized_label} field 'text_color_hex' must be #RRGGBB.")
                text_color_hex = ("#" + cleaned_hex.lstrip("#")).upper()

        secondary_text = item.get("secondary_text")
        if secondary_text is not None and not isinstance(secondary_text, str):
            raise SchemaValidationError(f"Cue {normalized_label} field 'secondary_text' must be string or null.")

        noise_reason = item.get("noise_reason")
        if noise_reason is not None and not isinstance(noise_reason, str):
            raise SchemaValidationError(f"Cue {normalized_label} field 'noise_reason' must be string or null.")

        if "confidence" not in item or not isinstance(item["confidence"], (int, float)) or isinstance(item["confidence"], bool):
            raise SchemaValidationError(f"Cue {normalized_label} field 'confidence' must be numeric (0.0...1.0).")
        if not math.isfinite(item["confidence"]):
            raise SchemaValidationError("Non-finite confidence.")
        confidence = max(0.0, min(1.0, float(item["confidence"])))

        by_label[normalized_label] = {
            "id": normalized_label,
            "text": text,
            "italic": parsed_bools["italic"],
            "is_dual_speaker": parsed_bools["is_dual_speaker"],
            "secondary_text": secondary_text,
            "is_source_hardsub_or_noise": parsed_bools["is_source_hardsub_or_noise"],
            "noise_reason": noise_reason,
            "is_text_clipped": parsed_bools["is_text_clipped"],
            "is_typeset": parsed_bools["is_typeset"],
            "typeset_category": typeset_category,
            "text_color_hex": text_color_hex,
            "confidence": confidence,
        }

    expected_order = list(expected_labels)
    missing = [lbl for lbl in expected_order if lbl not in by_label]
    if missing:
        raise SchemaValidationError(f"Missing expected cue IDs in provider response: {missing}")

    return [by_label[lbl] for lbl in expected_order]


def parse_single_crop_response(raw_text: str, label: str) -> list[dict[str, Any]]:
    """Validates the reply for one crop. The only entry belongs to `label`, whatever ID the model gave it.
    `""`, `[]` and `{"cues": []}` are short ways to say that the crop shows no subtitle."""
    try:
        parsed = bounded_json(_extract_json_text(raw_text))
    except ValueError:
        return parse_and_validate_stage2_response(raw_text, [label])
    cues = [parsed] if isinstance(parsed, dict) and "text" in parsed else parsed.get("cues") if isinstance(parsed, dict) else parsed
    if cues == [] or cues == "":
        cues = [{"text": "", "confidence": 0.0}]
    if isinstance(cues, list) and len(cues) == 1 and isinstance(cues[0], dict):
        raw_text = json.dumps({"cues": [{**cues[0], "id": label}]})
    return parse_and_validate_stage2_response(raw_text, [label])


# MARK: - Bitmap Fast-Path Eligibility


def qualifies_for_bitmap_fast_path(cue: CueSpec) -> bool:
    """Returns True when a clean DVD bitmap cue already has very high Engine A (Apple Vision) confidence."""
    if not cue.is_bitmap_subtitle:
        return False
    if cue.is_typeset_sweep_probe or cue.is_missing_line_probe:
        return False
    if cue.stage1_confidence < BITMAP_FAST_PATH_MIN_CONFIDENCE:
        return False
    text = cue.stage1_text.strip()
    if len(text) < 2:
        return False
    if "\ufffd" in text:
        return False
    # Avoid skipping lines with ambiguous isolated 'l' or suspicious OCR swaps like "l'll" / "I1".
    if re.search(r"\bl'[a-z]+|\b[a-z]+I[a-z]+\b|\b1[a-z]{2,}\b", text):
        return False
    return True


# MARK: - Gemini Provider Request Specification (Prefix-Cache Ordered)


def normalize_gemini_thinking_level(level: str, model: str) -> str:
    """Allow minimal on Helium and cap Carbon at high."""
    cleaned = level.strip().lower()
    if cleaned == "minimal" and canonical_model(model) == "gemini-helium":
        return cleaned
    if cleaned not in {"low", "medium", "high", "xhigh"}:
        cleaned = "low"
    if "carbon" in model.lower() and cleaned == "xhigh":
        return "high"
    return cleaned


def build_gemini_request_spec(
    artifact: ContactSheetArtifact,
    prompt: str,
    config: Stage2ProviderConfig,
    *,
    retry_feedback: str | None = None,
) -> tuple[list[Any], Any]:
    """Constructs `google.genai.types` contents + GenerateContentConfig in strict prefix-cache order:
    [Static Target Style Sample Images + Static Glossary/Source Prefix] BEFORE [Variable Contact Sheet + Batch Prompt].
    """
    from google.genai import types

    resolution = config.media_resolution.strip().upper()
    part_res_map = {
        "MEDIUM": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_MEDIUM,
        "HIGH": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_HIGH,
        "ULTRA_HIGH": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_ULTRA_HIGH,
    }
    part_resolution = part_res_map.get(resolution, types.PartMediaResolutionLevel.MEDIA_RESOLUTION_HIGH)

    config_res_map = {
        "MEDIUM": types.MediaResolution.MEDIA_RESOLUTION_MEDIUM,
        "HIGH": types.MediaResolution.MEDIA_RESOLUTION_HIGH,
    }
    config_resolution = config_res_map.get(resolution)

    clamped_thinking = normalize_gemini_thinking_level(config.thinking_level, config.model)
    thinking_enum_map = {
        "minimal": types.ThinkingLevel.MINIMAL,
        "low": types.ThinkingLevel.LOW,
        "medium": types.ThinkingLevel.MEDIUM,
        "high": types.ThinkingLevel.HIGH,
        "xhigh": types.ThinkingLevel.XHIGH,
    }
    thinking_cfg = types.ThinkingConfig(thinking_level=thinking_enum_map[clamped_thinking])

    static_prefix = build_static_prefix_text(
        style_samples=artifact.style_samples,
        glossary=artifact.glossary,
        source_language=config.source_language,
    )
    variable_prompt = build_variable_batch_prompt(artifact, retry_feedback=retry_feedback)

    # 1. STATIC PREFIX FIRST (identical across all sheets in the episode -> Gemini implicit prefix cache hit!)
    contents: list[Any] = []
    for sample in artifact.style_samples:
        if sample.image_data:
            contents.append(f"Target Style Sample ({sample.label}, {sample.zone}):")
            contents.append(
                types.Part.from_bytes(
                    data=sample.image_data,
                    mime_type="image/png",
                    media_resolution=part_resolution,
                )
            )
    contents.append(static_prefix)

    # 2. VARIABLE SUFFIX LAST (per-sheet contact sheet image + variable cue IDs / neighbor cues / aligned STT)
    sheet_bytes = artifact.sheet_data
    contents.append("Numbered Subtitle Contact Sheet:")
    contents.append(
        types.Part.from_bytes(
            data=sheet_bytes,
            mime_type="image/png",
            media_resolution=part_resolution,
        )
    )
    # Use the variable suffix unless caller passed a custom pre-composed prompt containing unique instructions.
    if prompt and retry_feedback is None and prompt.startswith(static_prefix):
        contents.append(prompt[len(static_prefix) :].lstrip())
    elif prompt and static_prefix not in prompt:
        contents.append(prompt)
    else:
        contents.append(variable_prompt)

    gen_config_kwargs: dict[str, Any] = {
        **output_options(config.model),
        "system_instruction": STAGE2_SYSTEM_INSTRUCTION,
        "temperature": float(config.temperature),
        "response_mime_type": "application/json",
        "response_json_schema": STAGE2_RESPONSE_JSON_SCHEMA,
        "thinking_config": thinking_cfg,
    }
    if config_resolution is not None:
        gen_config_kwargs["media_resolution"] = config_resolution

    gen_config = types.GenerateContentConfig(**gen_config_kwargs)
    return contents, gen_config


class GeminiVisionProvider:
    name = "geminiAPI"
    uses_local_accelerator = False

    def __init__(self, client_factory: Callable[[str], Any] | None = None) -> None:
        self._client_factory = client_factory
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        api_key = resolve_api_key("gemini", config.base_url, config.role)
        if not api_key and self._client_factory is None:
            raise Stage2ProviderError("Missing Gemini credential for this endpoint.")

        contents, gen_config = build_gemini_request_spec(artifact, prompt, config)
        if self._client_factory is not None:
            client = self._client_factory(api_key)
        else:
            client = gemini_client(api_key)

        with provider_session(client, canonical_model(config.model), owned=self._client_factory is None):
            response = client.models.generate_content(
                model=canonical_model(config.model),
                contents=contents,
                config=gen_config,
            )
        self.last_usage = extract_gemini_usage(response)
        text = getattr(response, "text", None)
        if not isinstance(text, str) or not text.strip():
            raise Stage2ProviderError("Gemini API returned an empty response.")
        return text


class OpenAICustomVisionProvider:
    name = "openAICustomVision"
    uses_local_accelerator = False

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        from urllib.parse import urlsplit

        base_url = optional_base_url(config.base_url)
        host = urlsplit(base_url).hostname if base_url else None
        if host and host not in {"api.anthropic.com", "api.openai.com"}:
            # Anonymous custom vision. A named LAN profile is required for a Bearer token.
            provider = RemoteLANVisionProvider()
            text = provider.transcribe_sheet(artifact, prompt, config)
            self.last_usage = provider.last_usage
            return text
        is_anthropic = host == "api.anthropic.com" if host else "claude" in config.model.lower()
        api_key = resolve_api_key("anthropic" if is_anthropic else "openai", base_url, config.role)
        if not api_key:
            raise Stage2ProviderError("Vision API key is missing from worker environment.")

        static_prefix = build_static_prefix_text(
            style_samples=artifact.style_samples,
            glossary=artifact.glossary,
            source_language=config.source_language,
        )
        variable_prompt = (
            prompt[len(static_prefix) :].lstrip()
            if prompt.startswith(static_prefix)
            else prompt
        )
        samples = [s.image_data for s in artifact.style_samples if s.image_data]
        detail = "low" if config.media_resolution.upper() == "MEDIUM" else "high"

        if is_anthropic:

            endpoint = (base_url or "https://api.anthropic.com").removesuffix("/v1") + "/v1/messages"
            blocks: list[dict[str, Any]] = []
            # Static prefix first (style samples + glossary) with cache_control hint
            for data in samples:
                b64 = base64.b64encode(data).decode("ascii")
                blocks.append({"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": b64}})
            blocks.append({"type": "text", "text": static_prefix, "cache_control": {"type": "ephemeral"}})
            # Variable sheet + variable prompt last
            sheet_b64 = base64.b64encode(artifact.sheet_data).decode("ascii")
            blocks.append({"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": sheet_b64}})
            blocks.append({"type": "text", "text": variable_prompt})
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
                    "system": STAGE2_SYSTEM_INSTRUCTION,
                    "messages": [{"role": "user", "content": blocks}],
                },
                timeout=120.0,
            )
            resp.raise_for_status()
            data = bounded_json(resp.content)
            self.last_usage = extract_openai_usage(data)
            text_parts = [b.get("text", "") for b in data.get("content", []) if b.get("type") == "text"]
            return "\n".join(text_parts).strip()

        import httpx
        from openai import OpenAI

        user_content: list[dict[str, Any]] = []
        for data in samples:
            b64 = base64.b64encode(data).decode("ascii")
            user_content.append({"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}", "detail": detail}})
        user_content.append({"type": "text", "text": static_prefix})
        sheet_b64 = base64.b64encode(artifact.sheet_data).decode("ascii")
        user_content.append({"type": "image_url", "image_url": {"url": f"data:image/png;base64,{sheet_b64}", "detail": detail}})
        user_content.append({"type": "text", "text": variable_prompt})

        with provider_session(OpenAI(api_key=api_key, base_url=base_url or "https://api.openai.com/v1",
                        http_client=httpx.Client(timeout=120.0, **client_args()), timeout=120.0, max_retries=0), config.model) as client:
            completion = client.chat.completions.create(
                model=config.model,
                temperature=float(config.temperature),
                response_format={"type": "json_object"},
                messages=[
                    {"role": "system", "content": STAGE2_SYSTEM_INSTRUCTION},
                    {"role": "user", "content": user_content},
                ],
            )
        self.last_usage = extract_openai_usage(completion)
        return (completion.choices[0].message.content or "").strip()


class MLXVLMProvider:
    name = "mlxVLM"
    uses_local_accelerator = True

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)
        self._session = MLXVLMSession()

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        from io import BytesIO
        from PIL import Image

        image_list = [Image.open(BytesIO(artifact.sheet_data)).convert("RGB")]
        self.last_usage = (0, 0, 0)
        try:
            if is_paddleocr_vl(config.model):
                text, confidence = self._session.read_text(config.model, image_list[0])
                cue = {"id": artifact.entries[0].sheet_label, "text": text, "confidence": confidence}
                return json.dumps({"cues": [cue]}, ensure_ascii=False) if text else ""
            if artifact.style_data:
                image_list.insert(0, Image.open(BytesIO(artifact.style_data)).convert("RGB"))
            return self._session.transcribe(
                config.model,
                system=STAGE2_SYSTEM_INSTRUCTION,
                prompt=prompt,
                images=image_list,
                temperature=config.temperature,
                max_tokens=1024,  # One cue needs far less. A longer reply is a loop.
            )
        except MLXVLMNotInstalledError as exc:
            raise Stage2ProviderError(str(exc)) from exc

    def close(self) -> None:
        """Drops the loaded model. `run_stage2_ocr` calls this before it releases accelerator memory."""
        self._session.close()


class OllamaLlamaCppProvider:
    name = "ollamaLlamaCpp"
    uses_local_accelerator = False

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:

        base_url = validate_base_url(config.base_url or "http://127.0.0.1:11434")
        images_b64: list[str] = []
        if artifact.style_data:
            images_b64.append(base64.b64encode(artifact.style_data).decode("ascii"))
        images_b64.append(base64.b64encode(artifact.sheet_data).decode("ascii"))

        if base_url.endswith("/v1"):
            content: list[dict[str, Any]] = [
                {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}}
                for b64 in images_b64
            ]
            content.append({"type": "text", "text": prompt})
            resp = post(
                f"{base_url}/chat/completions",
                json={
                    "model": config.model,
                    "temperature": float(config.temperature),
                    "response_format": {"type": "json_object"},
                    "messages": [
                        {"role": "system", "content": STAGE2_SYSTEM_INSTRUCTION},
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
                    {"role": "system", "content": STAGE2_SYSTEM_INSTRUCTION},
                    {"role": "user", "content": prompt, "images": images_b64},
                ],
            },
            timeout=180.0,
        )
        resp.raise_for_status()
        data = bounded_json(resp.content)
        self.last_usage = extract_ollama_usage(data)
        return str(data.get("message", {}).get("content", "")).strip()


class PaddleOCRStage2Provider:
    name = "paddleOCR"
    uses_local_accelerator = True

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        try:
            from rapidocr_onnxruntime import RapidOCR
        except ImportError as exc:
            raise Stage2ProviderError(
                "rapidocr-onnxruntime is not installed. Enable 'Local PaddleOCR (RapidOCR)' in Settings > Dependencies."
            ) from exc

        ocr = RapidOCR()
        results: list[dict[str, Any]] = []
        try:
            for entry in artifact.entries:
                crop = entry.cue.crop_data
                if not crop:
                    text = entry.cue.stage1_text
                    conf = 0.75 if text else 0.0
                else:
                    raw_out, _ = ocr(crop)
                    if raw_out:
                        lines = [str(row[1]).strip() for row in raw_out if len(row) >= 3 and str(row[1]).strip()]
                        scores = [float(row[2]) for row in raw_out if len(row) >= 3]
                        text = "\n".join(lines)
                        conf = sum(scores) / len(scores) if scores else 0.85
                    else:
                        text = ""
                        conf = 0.0
                results.append(
                    {
                        "id": entry.sheet_label,
                        "text": text,
                        "confidence": max(0.0, min(1.0, conf)),
                    }
                )
        finally:
            del ocr
            release_accelerator_memory("stage2_paddle_ocr")
        self.last_usage = (0, 0, 0)
        return json.dumps({"cues": results}, ensure_ascii=False)


class MockSequenceProvider:
    """Deterministic offline provider backed by pre-scripted JSON responses (used in automated tests)."""

    name = "mock"
    uses_local_accelerator = False

    def __init__(
        self,
        responses: Sequence[str],
        *,
        uses_local_accelerator: bool = False,
        usages: Sequence[tuple[int, int, int]] | None = None,
    ) -> None:
        self._responses = list(responses)
        self._usages = list(usages) if usages is not None else []
        self._cursor = 0
        self.uses_local_accelerator = uses_local_accelerator
        self.calls: list[tuple[ContactSheetArtifact, str, Stage2ProviderConfig]] = []
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        self.calls.append((artifact, prompt, config))
        if not self._responses:
            raise Stage2ProviderError("MockSequenceProvider has no scripted responses.")
        idx = min(self._cursor, len(self._responses) - 1)
        if self._usages:
            self.last_usage = self._usages[min(self._cursor, len(self._usages) - 1)]
        else:
            self.last_usage = (0, 0, 0)
        self._cursor += 1
        return self._responses[idx]


class RemoteLANVisionProvider:
    """Connects to a user-configured LAN / NAS OpenAI-compatible, Ollama, llama.cpp, or oMLX server."""

    name = "remoteLAN"
    uses_local_accelerator = False

    def __init__(self) -> None:
        self.last_usage: tuple[int, int, int] = (0, 0, 0)

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:

        base_url = optional_base_url(config.base_url)
        if not base_url:
            raise Stage2ProviderError("LAN / Remote Server URL is missing. Configure a server in Settings > Engines & Pipeline.")

        token = resolve_api_key("remoteLAN", base_url, config.role) if config.engine == "remoteLAN" else ""
        headers: dict[str, str] = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"

        images_b64: list[str] = []
        if artifact.style_data:
            images_b64.append(base64.b64encode(artifact.style_data).decode("ascii"))
        images_b64.append(base64.b64encode(artifact.sheet_data).decode("ascii"))

        if config.engine == "openAICustomVision" or base_url.endswith("/v1"):
            content: list[dict[str, Any]] = [
                {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}}
                for b64 in images_b64
            ]
            content.append({"type": "text", "text": prompt})
            resp = post(
                f"{base_url}/chat/completions",
                headers=headers,
                json={
                    "model": config.model,
                    "temperature": float(config.temperature),
                    "response_format": {"type": "json_object"},
                    "messages": [
                        {"role": "system", "content": STAGE2_SYSTEM_INSTRUCTION},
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
                    {"role": "system", "content": STAGE2_SYSTEM_INSTRUCTION},
                    {"role": "user", "content": prompt, "images": images_b64},
                ],
            },
            timeout=180.0,
        )
        resp.raise_for_status()
        data = bounded_json(resp.content)
        self.last_usage = extract_ollama_usage(data)
        return str(data.get("message", {}).get("content", "")).strip()


class Stage2ProviderRegistry:
    """Maps `Stage2VisionEngine` slugs to concrete Stage 2 Vision OCR provider implementations."""

    def __init__(self) -> None:
        self._providers: dict[str, Stage2Provider] = {
            "geminiAPI": GeminiVisionProvider(),
            "openAICustomVision": OpenAICustomVisionProvider(),
            "mlxVLM": MLXVLMProvider(),
            "ollamaLlamaCpp": OllamaLlamaCppProvider(),
            "remoteLAN": RemoteLANVisionProvider(),
            "paddleOCR": PaddleOCRStage2Provider(),
        }

    def register(self, engine_key: str, provider: Stage2Provider) -> None:
        self._providers[engine_key] = provider

    def resolve(self, engine_key: str) -> Stage2Provider:
        if engine_key not in self._providers:
            raise Stage2ProviderError(
                f"Unknown Stage 2 Vision OCR provider {engine_key!r}. Supported: {sorted(self._providers)}"
            )
        return self._providers[engine_key]

    @property
    def supported_engines(self) -> list[str]:
        return sorted(self._providers.keys())


DEFAULT_PROVIDER_REGISTRY = Stage2ProviderRegistry()


# MARK: - Stage 2 Orchestrator


_OCR_FIELDS = {
    "text": "text",
    "italic": "italic",
    "isDualSpeaker": "is_dual_speaker",
    "secondaryText": "secondary_text",
    "isSourceHardsubOrNoise": "is_source_hardsub_or_noise",
    "noiseReason": "noise_reason",
    "isTextClipped": "is_text_clipped",
    "isTypeset": "is_typeset",
    "typesetCategory": "typeset_category",
    "textColorHex": "text_color_hex",
    "confidence": "confidence",
}


def _output_row(artifact, item):
    label = item["id"]
    return {"id": artifact.id_map[label], "sheetLabel": label,
            **{key: item[field] for key, field in _OCR_FIELDS.items()}}


@checkpointed("stage2_ocr", error=Stage2ProviderError)
def run_stage2_ocr(
    payload: dict[str, Any],
    *,
    registry: Stage2ProviderRegistry = DEFAULT_PROVIDER_REGISTRY,
    crop_snapshots: dict[str, bytes] | None = None,
    provider_override: Stage2Provider | None = None,
    on_completion: Callable[[dict[str, Any]], None] | None = None,
    fallback_provider_override: Stage2Provider | None = None,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    sleep_fn: Callable[[float], None] | None = None,
) -> dict[str, Any]:
    """Executes Stage 2 Vision OCR with crop deduplication, optional bitmap fast-path, smart bitmap media_resolution,
    prefix-cache-ordered contact sheets, sparse JSON validation, 429 checkpointing, token telemetry, and memory handoff."""
    import time as _time

    engine = str(payload.get("engine", "geminiAPI"))
    model = canonical_model(str(payload.get("model", "gemini-helium")))
    media_resolution = str(payload.get("mediaResolution", "HIGH"))
    thinking_level = str(payload.get("thinkingLevel", "low"))
    batch_size = int(payload.get("batchSize", 24))
    temperature = float(payload.get("temperature", 0.0))
    base_url = optional_base_url(payload.get("baseURL"))
    source_language = str(payload.get("sourceLanguage", "jpn"))
    output_dir = confined_directory(payload.get("outputDir"), trusted_roots(), "stage2")
    fingerprint = fingerprint_for(payload)
    max_wait_seconds = float(payload.get("maxRateLimitWaitSeconds", 120.0))
    daily_quota_action = str(payload.get("dailyQuotaAction") or "pause_and_resume")
    fallback_engine = str(payload.get("fallbackEngine") or "")
    fallback_model = canonical_model(str(payload.get("fallbackModel") or ""))
    fallback_base_url = optional_base_url(payload.get("fallbackBaseURL"))
    is_bitmap_input = bool(payload.get("isBitmapInput", False))
    skip_vlm_on_clean_bitmap = bool(payload.get("skipVLMOnHighConfidenceBitmap", False))

    stage_dir = output_dir if output_dir.name == "stage2" else output_dir.parent
    job = stage_dir.parent
    crop_roots = [output_dir]
    sample_roots = [output_dir]
    if stage_dir.name == "stage2" and job.parent.name == "jobs" and job.name == str(payload.get("jobID")):
        crop_roots = [job / "stage1" / "crops"]
        sample_roots = [job.parent.parent / "presets"]
        if (job / "stage1").is_symlink():
            raise Stage2ProviderError("Unsafe crop directory.")
    cues = []
    ids = set()
    for raw in payload.get("cues") or []:
        cue = CueSpec.from_dict(raw)
        if not cue.id or cue.id in ids:
            continue
        ids.add(cue.id)
        if crop_snapshots is not None:
            data = crop_snapshots.get(cue.id)
            cues.append(replace(cue, crop_data=data, crop_path=""))
        else:
            data = safe_image_bytes(Path(cue.crop_path), crop_roots)
            cues.append(replace(cue, crop_path=cue.crop_path if data else ""))
    if is_bitmap_input:
        cues = [replace(c, is_bitmap_subtitle=True) for c in cues]
    style_samples = []
    for raw in (payload.get("styleSamples") or [])[:2]:
        sample = StyleSampleSpec.from_dict(raw)
        data = safe_image_bytes(Path(sample.image_path), sample_roots, limit=20 * 1024**2)
        if data and Path(sample.image_path).suffix.lower() == ".png":
            style_samples.append(replace(sample, image_data=data))
    glossary = [GlossaryEntrySpec.from_dict(g) for g in (payload.get("glossary") or [])]
    stt_segments = [STTSnippetSpec.from_dict(s) for s in (payload.get("sttSegments") or [])]

    config = Stage2ProviderConfig(
        engine=engine,
        model=model,
        media_resolution=media_resolution,
        thinking_level=thinking_level,
        temperature=temperature,
        base_url=base_url,
        role=os.environ.get("MLOS_REQUEST_ROLE", "PRIMARY"),
        source_language=source_language,
        batch_size=batch_size,
    )

    usage = TokenUsageAccumulator()

    if not cues:
        report = release_accelerator_memory("stage2_empty")
        if on_memory is not None:
            on_memory(report)
        return {
            "cues": [],
            "sheetPaths": [],
            "batchesProcessed": 0,
            "completedBatches": 0,
            "totalBatches": 0,
            "retriesUsed": 0,
            "provider": engine,
            "model": model,
            "memoryReleased": report.released_any,
            "pausedRateLimited": False,
            "usage": usage.to_dict(),
        }

    # Step 1: Crop hash deduplication — identical repeated frames (OP/ED/title cards) are OCR'd once and reused.
    canonical_cues, duplicates_by_canonical = deduplicate_cues_by_crop(cues, crop_roots)
    dedup_count = sum(len(dups) for dups in duplicates_by_canonical.values())
    usage.deduplicated_cues = dedup_count

    # Step 2: Optional Bitmap Fast-Path — skip VLM for very high-confidence clean DVD bitmap cues.
    outputs_by_id: dict[str, dict[str, Any]] = {}
    vlm_cues: list[CueSpec] = []
    for cue in canonical_cues:
        if skip_vlm_on_clean_bitmap and qualifies_for_bitmap_fast_path(cue):
            usage.skipped_fast_path_cues += 1
            outputs_by_id[cue.id] = {
                "id": cue.id,
                "sheetLabel": f"FAST-{cue.index:03d}",
                "text": cue.stage1_text.strip(),
                "italic": False,
                "isDualSpeaker": False,
                "secondaryText": None,
                "isSourceHardsubOrNoise": False,
                "noiseReason": None,
                "isTextClipped": False,
                "isTypeset": False,
                "typesetCategory": None,
                "textColorHex": None,
                "confidence": max(0.0, min(1.0, float(cue.stage1_confidence))),
            }
        else:
            vlm_cues.append(cue)

    mock_responses = payload.get("mockBatchResponses")
    if provider_override is not None:
        provider: Stage2Provider = provider_override
    elif isinstance(mock_responses, list) and mock_responses:
        provider = MockSequenceProvider(
            [str(r) for r in mock_responses],
            uses_local_accelerator=(engine in {"mlxVLM", "paddleOCR"}),
        )
    else:
        provider = registry.resolve(engine)

    batches = split_into_batches(
        vlm_cues,
        batch_size=config.batch_size,
        overlap_cues=2,
        glossary=glossary,
        stt_segments=stt_segments,
        style_samples=style_samples,
    )

    snapshots: list[bytes] = []
    style_strip_path = build_style_samples_strip(
        style_samples,
        output_dir / "sheets" / "style_samples.png",
        allowed_roots=sample_roots, snapshots=snapshots,
    )

    total_batches = len(batches)
    checkpoint = BatchCheckpointStore(
        output_dir,
        stage="stage2_ocr",
        fingerprint=fingerprint,
        total_batches=total_batches,
    )

    sheet_paths: list[str] = []
    retries_used = 0
    completed_batches = 0
    paused_rate_limited = False
    retry_after_seconds: float | None = None
    quota_scope: str | None = None
    active_provider = provider
    active_config = config
    blank_replies = 0
    has_answer = False
    effective_sleep = _time.sleep if sleep_fn is None else sleep_fn

    # Time successful inference only. A cold accelerator's first call includes
    # model loading, so it advances the count without contributing a sample.
    warm: set[tuple[str, str]] = set()
    elapsed = 0.0
    finished = 0

    def _publish(rows, cfg, seconds):
        nonlocal finished
        finished += len(rows)
        if on_completion and rows:
            on_completion(dict(modelID=f"{cfg.engine}/{cfg.model}", completed=finished,
                               total=len(vlm_cues), seconds=seconds, cues=rows))
        elif on_progress and rows:
            on_progress(0.95 * finished / max(1, len(vlm_cues)), finished, len(vlm_cues),
                        f"OCR saved {finished} / {len(vlm_cues)} cues")

    def _invoke_provider(
        target_provider: Stage2Provider,
        sheet_artifact: ContactSheetArtifact,
        prompt_text: str,
        target_config: Stage2ProviderConfig,
    ) -> str:
        nonlocal elapsed
        started = _time.monotonic()
        raw = target_provider.transcribe_sheet(sheet_artifact, prompt_text, target_config)
        key = (target_config.engine, target_config.model)
        elapsed = _time.monotonic() - started if key in warm or not target_provider.uses_local_accelerator else 0.0
        warm.add(key)
        in_tok, cached_tok, out_tok = getattr(target_provider, "last_usage", (0, 0, 0))
        usage.record_request(
            input_tokens=in_tok,
            cached_tokens=cached_tok,
            output_tokens=out_tok,
            requests=1,
        )
        return raw

    try:
        for batch_idx, batch in enumerate(batches):
            if on_progress is not None:
                on_progress(
                    0.95 * finished / max(1, len(vlm_cues)),
                    batch_idx + 1,
                    total_batches,
                    f"Building contact sheet {batch_idx + 1} / {total_batches}…",
                )

            artifact = build_contact_sheet(
                batch,
                output_dir,
                style_reference_sheet_path=style_strip_path, style_data=snapshots[0] if snapshots else None,
                allowed_roots=crop_roots,
            )
            sheet_paths.append(artifact.sheet_path)

            cached_batch = checkpoint.load_batch(batch_idx)
            if isinstance(cached_batch, list) and {row["id"] for row in cached_batch} == {cue.id for cue in batch.cues}:
                if batch_idx not in checkpoint.completed_batch_indices():
                    checkpoint.save_batch(batch_idx, cached_batch)
                for entry_out in cached_batch:
                    outputs_by_id[str(entry_out["id"])] = entry_out
                completed_batches += 1
                _publish(cached_batch, active_config, 0.0)
                continue

            if on_progress is not None:
                on_progress(
                    0.95 * finished / max(1, len(vlm_cues)),
                    batch_idx + 1,
                    total_batches,
                    f"Transcribing sheet {batch_idx + 1} / {total_batches} ({active_config.engine})…",
                )

            # Smart media_resolution: use MEDIUM first on clean DVD bitmap batches; escalate to HIGH on retry or low confidence.
            batch_is_clean_bitmap = is_bitmap_input or all(c.is_bitmap_subtitle for c in batch.cues)
            initial_config = (
                replace(active_config, media_resolution="MEDIUM")
                if batch_is_clean_bitmap and active_config.media_resolution.upper() == "HIGH"
                else active_config
            )

            def _run_with_schema_retries(
                target_provider: Stage2Provider,
                target_config: Stage2ProviderConfig,
                target_artifact: ContactSheetArtifact,
            ) -> list[dict[str, Any]]:
                nonlocal retries_used, blank_replies, has_answer
                labels = [entry.sheet_label for entry in target_artifact.entries]
                last_error: Exception | None = None
                retry_feedback: str | None = None
                raw_response = ""
                cur_cfg = target_config

                for attempt in range(target_config.max_retries + 1):
                    if attempt > 0 and batch_is_clean_bitmap and cur_cfg.media_resolution.upper() == "MEDIUM":
                        cur_cfg = replace(cur_cfg, media_resolution="HIGH")

                    prompt = build_batch_prompt(
                        target_artifact,
                        source_language=cur_cfg.source_language,
                        retry_feedback=retry_feedback,
                    )
                    raw_response = execute_with_rate_limit_guard(
                        lambda p=prompt, prov=target_provider, cfg=cur_cfg, art=target_artifact: _invoke_provider(prov, art, p, cfg),
                        completed_batches=completed_batches,
                        total_batches=total_batches,
                        checkpoint=checkpoint,
                        max_total_wait_seconds=max_wait_seconds,
                        on_rate_limited=on_rate_limited,
                        sleep_fn=effective_sleep,
                    )
                    try:
                        rows = (
                            parse_single_crop_response(raw_response, labels[0])
                            if target_artifact.is_single_crop
                            else parse_and_validate_stage2_response(raw_response, labels)
                        )
                        has_answer = True
                        return rows
                    except SchemaValidationError as exc:
                        last_error = exc
                        if attempt < target_config.max_retries:
                            retries_used += 1
                            retry_feedback = (
                                f"Previous attempt failed strict JSON schema validation: {exc}. "
                                f"Return ONLY valid JSON with exact IDs {labels}."
                            )

                if target_artifact.is_single_crop and not raw_response.strip():
                    # Some models stay silent on an empty screen, even when asked again.
                    blank_replies += 1
                    if has_answer or blank_replies < MAX_BLANK_REPLIES:
                        return parse_single_crop_response('""', labels[0])
                subject = (
                    f"Cue #{target_artifact.entries[0].cue.index}" if target_artifact.is_single_crop else f"Sheet #{batch_idx + 1}"
                )
                raise Stage2ProviderError(
                    f"{subject} failed schema validation after {target_config.max_retries + 1} attempts: {last_error}"
                )

            partial = cached_batch if isinstance(cached_batch, list) else []
            # Only a strictly matching prefix can be reused after a mid-sheet pause.
            if len(partial) > len(batch.cues) or any(
                row["id"] != cue.id or artifact.id_map.get(row.get("sheetLabel")) != cue.id
                for row, cue in zip(partial, batch.cues)
            ):
                partial = []
            streamed = False

            def _transcribe_batch(
                target_provider: Stage2Provider,
                target_config: Stage2ProviderConfig,
                target_artifact: ContactSheetArtifact,
            ) -> list[dict[str, Any]]:
                """Sends the whole contact sheet, or one enlarged crop per call when the model needs all its pixels for one cue."""
                nonlocal streamed
                if not reads_one_cue_per_image(target_config.engine, target_config.model):
                    return _run_with_schema_retries(target_provider, target_config, target_artifact)

                first_cue = sum(len(b.cues) for b in batches[:batch_idx]) + 1
                rows: list[dict[str, Any]] = []
                if target_artifact is artifact:
                    streamed = True
                    _publish(partial, target_config, 0.0)
                for offset, entry in enumerate(target_artifact.entries):
                    if target_artifact is artifact and offset < len(partial):
                        saved = partial[offset]
                        rows.append({"id": saved["sheetLabel"], **{field: saved[key] for key, field in _OCR_FIELDS.items()}})
                        continue
                    if on_progress is not None:
                        on_progress(
                            0.95 * finished / max(1, len(vlm_cues)),
                            batch_idx + 1,
                            total_batches,
                            f"Transcribing cue {first_cue + offset} / {len(vlm_cues)} ({target_config.engine})…",
                        )
                    rows += _run_with_schema_retries(target_provider, target_config, build_single_crop(target_artifact, entry))
                    if target_artifact is artifact:
                        item = _output_row(artifact, rows[-1])
                        partial.append(item)
                        checkpoint.save_ocr_prefix(batch_idx, partial)
                        _publish([item], target_config, elapsed)
                return rows

            try:
                validated_batch = _transcribe_batch(active_provider, initial_config, artifact)
            except DailyQuotaExhaustedError as exc:
                if daily_quota_action == "fallback_local_or_lan" and (
                    fallback_provider_override is not None or fallback_engine
                ):
                    active_provider = (
                        fallback_provider_override
                        if fallback_provider_override is not None
                        else registry.resolve(fallback_engine)
                    )
                    active_config = Stage2ProviderConfig(
                        engine=fallback_engine or active_provider.name,
                        model=fallback_model or active_config.model,
                        media_resolution=active_config.media_resolution,
                        thinking_level=active_config.thinking_level,
                        temperature=active_config.temperature,
                        base_url=fallback_base_url,
                        role="FALLBACK",
                        source_language=active_config.source_language,
                        batch_size=active_config.batch_size,
                    )
                    has_answer = False
                    validated_batch = _transcribe_batch(active_provider, active_config, artifact)
                else:
                    paused_rate_limited = True
                    retry_after_seconds = exc.retry_after_seconds
                    quota_scope = "daily"
                    break

            sheet_seconds = elapsed
            # Escalate low-confidence clean bitmap cues from MEDIUM -> HIGH resolution once.
            if (
                batch_is_clean_bitmap
                and initial_config.media_resolution.upper() == "MEDIUM"
                and active_config.media_resolution.upper() == "HIGH"
            ):
                low_conf_labels = [
                    item["id"] for item in validated_batch if float(item["confidence"]) < BITMAP_ESCALATE_CONFIDENCE
                ]
                if low_conf_labels:
                    low_conf_cues = [
                        entry.cue for entry in artifact.entries if entry.sheet_label in low_conf_labels
                    ]
                    esc_batch = split_into_batches(
                        low_conf_cues,
                        batch_size=len(low_conf_cues),
                        overlap_cues=0,
                        glossary=glossary,
                        stt_segments=stt_segments,
                        style_samples=style_samples,
                    )[0]
                    esc_artifact = build_contact_sheet(
                        esc_batch,
                        output_dir / "escalated",
                        style_reference_sheet_path=style_strip_path, style_data=snapshots[0] if snapshots else None,
                        allowed_roots=crop_roots,
                    )
                    try:
                        escalated = _transcribe_batch(
                            active_provider,
                            replace(active_config, media_resolution="HIGH"),
                            esc_artifact,
                        )
                        esc_by_cue_id = {
                            esc_artifact.id_map[item["id"]]: item for item in escalated
                        }
                        merged: list[dict[str, Any]] = []
                        for item in validated_batch:
                            cid = artifact.id_map[item["id"]]
                            if cid in esc_by_cue_id:
                                upgraded = dict(esc_by_cue_id[cid])
                                upgraded["id"] = item["id"]
                                merged.append(upgraded)
                            else:
                                merged.append(item)
                        validated_batch = merged
                    except Exception:
                        # Keep MEDIUM results cleanly if escalation encounters a transient failure.
                        pass

            batch_outputs = [_output_row(artifact, item) for item in validated_batch]
            for out_row in batch_outputs:
                outputs_by_id[out_row["id"]] = out_row

            checkpoint.save_batch(batch_idx, batch_outputs)
            if not streamed:
                _publish(batch_outputs, active_config, sheet_seconds)
            completed_batches += 1
            if active_provider.uses_local_accelerator:
                reclaim_mlx_memory()

        if not paused_rate_limited:
            checkpoint.write_manifest(status="completed")
    finally:
        for used in ((provider,) if provider is active_provider else (provider, active_provider)):
            close = getattr(used, "close", None)
            if callable(close):
                safe_close(used)
        report = release_accelerator_memory(f"stage2_{active_config.engine}")
        if on_memory is not None:
            on_memory(report)

    # Re-expand canonical results onto deduplicated sibling cues in exact original input order!
    for canon_id, dup_list in duplicates_by_canonical.items():
        base_out = outputs_by_id.get(canon_id)
        if base_out is None:
            continue
        for dup_cue in dup_list:
            cloned = dict(base_out)
            cloned["id"] = dup_cue.id
            cloned["sheetLabel"] = f"DUP-{base_out.get('sheetLabel', '')}"
            outputs_by_id[dup_cue.id] = cloned

    all_outputs = [outputs_by_id[c.id] for c in cues if c.id in outputs_by_id]

    if on_progress is not None and not paused_rate_limited:
        on_progress(1.0, max(1, total_batches), max(1, total_batches), f"Stage 2 complete ({len(all_outputs)} cues)")

    result: dict[str, Any] = {
        "cues": all_outputs,
        "sheetPaths": sheet_paths,
        "batchesProcessed": completed_batches,
        "completedBatches": completed_batches,
        "totalBatches": total_batches,
        "retriesUsed": retries_used,
        "provider": active_config.engine,
        "model": active_config.model,
        "memoryReleased": report.released_any,
        "pausedRateLimited": paused_rate_limited,
        "usage": usage.to_dict(),
    }
    if retry_after_seconds is not None:
        result["retryAfterSeconds"] = retry_after_seconds
    if quota_scope is not None:
        result["quotaScope"] = quota_scope
    return result

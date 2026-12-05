"""Pluggable Stage 2 Vision OCR providers, strict JSON schema validation with retries, and memory handoff."""

from __future__ import annotations

import base64
import json
import os
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Protocol, Sequence

from multi_lock_on_system_worker.contact_sheet import (
    ContactSheetArtifact,
    CueSpec,
    GlossaryEntrySpec,
    STTSnippetSpec,
    StyleSampleSpec,
    build_contact_sheet,
    build_style_samples_strip,
    split_into_batches,
)
from multi_lock_on_system_worker.memory import MemoryReleaseReport, release_accelerator_memory
from multi_lock_on_system_worker.prompts import (
    STAGE2_RESPONSE_JSON_SCHEMA,
    STAGE2_SYSTEM_INSTRUCTION,
    TYPESET_CATEGORIES,
    build_batch_prompt,
)
from multi_lock_on_system_worker.rate_limit import (
    BatchCheckpointStore,
    DailyQuotaExhaustedError,
    RateLimitEvent,
    execute_with_rate_limit_guard,
)

JSON_FENCE_RE = re.compile(r"```(?:json)?\s*([\s\S]*?)```", re.IGNORECASE)
HEX_COLOR_RE = re.compile(r"^#?[0-9A-Fa-f]{6}$")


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
    batch_size: int = 18
    max_retries: int = 2


class Stage2Provider(Protocol):
    name: str
    uses_local_accelerator: bool

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str: ...


# MARK: - Strict Structured JSON Validation


def _extract_json_text(raw_text: str) -> str:
    stripped = raw_text.strip()
    if not stripped:
        raise SchemaValidationError("Provider returned empty response text.")
    fenced = JSON_FENCE_RE.search(stripped)
    if fenced:
        return fenced.group(1).strip()
    return stripped


def parse_and_validate_stage2_response(
    raw_text: str,
    expected_labels: Sequence[str],
) -> list[dict[str, Any]]:
    """Strictly validates a provider's Stage 2 JSON payload against required fields and exact #001..#0NN labels."""
    candidate = _extract_json_text(raw_text)
    try:
        parsed = json.loads(candidate)
    except json.JSONDecodeError as exc:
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

        for bool_field in ("italic", "is_dual_speaker", "is_source_hardsub_or_noise"):
            if bool_field not in item or not isinstance(item[bool_field], bool):
                raise SchemaValidationError(f"Cue {normalized_label} field '{bool_field}' must be a boolean.")

        is_text_clipped = item.get("is_text_clipped", False)
        if not isinstance(is_text_clipped, bool):
            raise SchemaValidationError(f"Cue {normalized_label} field 'is_text_clipped' must be a boolean.")

        is_typeset = item.get("is_typeset", False)
        if not isinstance(is_typeset, bool):
            raise SchemaValidationError(f"Cue {normalized_label} field 'is_typeset' must be a boolean.")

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
        confidence = max(0.0, min(1.0, float(item["confidence"])))

        by_label[normalized_label] = {
            "id": normalized_label,
            "text": text,
            "italic": item["italic"],
            "is_dual_speaker": item["is_dual_speaker"],
            "secondary_text": secondary_text,
            "is_source_hardsub_or_noise": item["is_source_hardsub_or_noise"],
            "noise_reason": noise_reason,
            "is_text_clipped": is_text_clipped,
            "is_typeset": is_typeset,
            "typeset_category": typeset_category,
            "text_color_hex": text_color_hex,
            "confidence": confidence,
        }

    expected_order = list(expected_labels)
    missing = [lbl for lbl in expected_order if lbl not in by_label]
    if missing:
        raise SchemaValidationError(f"Missing expected cue IDs in provider response: {missing}")

    return [by_label[lbl] for lbl in expected_order]


# MARK: - Gemini Provider Request Specification & Implementation


def normalize_gemini_thinking_level(level: str, model: str) -> str:
    """Clamps Gemini 4 thinking_level cleanly (never MINIMAL; gemini-4-carbon caps at HIGH)."""
    cleaned = level.strip().lower()
    if cleaned not in {"low", "medium", "high", "xhigh"}:
        cleaned = "low"
    if "carbon" in model.lower() and cleaned == "xhigh":
        return "high"
    return cleaned


def build_gemini_request_spec(
    artifact: ContactSheetArtifact,
    prompt: str,
    config: Stage2ProviderConfig,
) -> tuple[list[Any], Any]:
    """Constructs `google.genai.types` contents + GenerateContentConfig with media_resolution & Gemini 4 thinking."""
    from google.genai import types

    resolution = config.media_resolution.strip().upper()
    part_res_map = {
        "MEDIUM": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_MEDIUM,
        "HIGH": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_HIGH,
        "ULTRA_HIGH": types.PartMediaResolutionLevel.MEDIA_RESOLUTION_ULTRA_HIGH,
    }
    part_resolution = part_res_map.get(resolution, types.PartMediaResolutionLevel.MEDIA_RESOLUTION_HIGH)

    # Top-level MediaResolution supports LOW/MEDIUM/HIGH; ULTRA_HIGH is applied via per-Part media_resolution.
    config_res_map = {
        "MEDIUM": types.MediaResolution.MEDIA_RESOLUTION_MEDIUM,
        "HIGH": types.MediaResolution.MEDIA_RESOLUTION_HIGH,
    }
    config_resolution = config_res_map.get(resolution)

    clamped_thinking = normalize_gemini_thinking_level(config.thinking_level, config.model)
    thinking_enum_map = {
        "low": types.ThinkingLevel.LOW,
        "medium": types.ThinkingLevel.MEDIUM,
        "high": types.ThinkingLevel.HIGH,
        "xhigh": types.ThinkingLevel.XHIGH,
    }
    thinking_cfg = types.ThinkingConfig(thinking_level=thinking_enum_map[clamped_thinking])

    contents: list[Any] = []
    # Attach Target Style Samples as visual anchors before the numbered contact sheet.
    for sample in artifact.style_samples:
        sample_path = Path(sample.image_path)
        if sample_path.is_file():
            contents.append(f"Target Style Sample ({sample.label}, {sample.zone}):")
            contents.append(
                types.Part.from_bytes(
                    data=sample_path.read_bytes(),
                    mime_type="image/png",
                    media_resolution=part_resolution,
                )
            )

    sheet_bytes = Path(artifact.sheet_path).read_bytes()
    contents.append("Numbered Subtitle Contact Sheet:")
    contents.append(
        types.Part.from_bytes(
            data=sheet_bytes,
            mime_type="image/png",
            media_resolution=part_resolution,
        )
    )
    contents.append(prompt)

    gen_config_kwargs: dict[str, Any] = {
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

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        api_key = os.environ.get("GEMINI_API_KEY", "").strip()
        if not api_key and self._client_factory is None:
            raise Stage2ProviderError("GEMINI_API_KEY is not set in worker environment.")

        contents, gen_config = build_gemini_request_spec(artifact, prompt, config)
        if self._client_factory is not None:
            client = self._client_factory(api_key)
        else:
            from google import genai

            client = genai.Client(api_key=api_key)

        response = client.models.generate_content(
            model=config.model,
            contents=contents,
            config=gen_config,
        )
        text = getattr(response, "text", None)
        if not isinstance(text, str) or not text.strip():
            raise Stage2ProviderError("Gemini API returned an empty response.")
        return text


class OpenAICustomVisionProvider:
    name = "openAICustomVision"
    uses_local_accelerator = False

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        base_url = (config.base_url or "").strip()
        is_anthropic = "claude" in config.model.lower() or "anthropic.com" in base_url.lower()
        api_key = (
            os.environ.get("ANTHROPIC_API_KEY")
            or os.environ.get("OPENAI_API_KEY")
            or os.environ.get("CUSTOM_VISION_API_KEY")
            or ""
        ).strip()
        if not api_key:
            raise Stage2ProviderError("Vision API key is missing from worker environment.")

        image_paths: list[Path] = []
        for sample in artifact.style_samples:
            p = Path(sample.image_path)
            if p.is_file():
                image_paths.append(p)
        image_paths.append(Path(artifact.sheet_path))

        if is_anthropic:
            import httpx

            endpoint = (base_url.rstrip("/") or "https://api.anthropic.com") + "/v1/messages"
            blocks: list[dict[str, Any]] = []
            for p in image_paths:
                b64 = base64.b64encode(p.read_bytes()).decode("ascii")
                blocks.append(
                    {
                        "type": "image",
                        "source": {"type": "base64", "media_type": "image/png", "data": b64},
                    }
                )
            blocks.append({"type": "text", "text": prompt})
            resp = httpx.post(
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
            data = resp.json()
            text_parts = [b.get("text", "") for b in data.get("content", []) if b.get("type") == "text"]
            return "\n".join(text_parts).strip()

        from openai import OpenAI

        client_kwargs: dict[str, Any] = {"api_key": api_key}
        if base_url:
            client_kwargs["base_url"] = base_url
        client = OpenAI(**client_kwargs)

        user_content: list[dict[str, Any]] = []
        for p in image_paths:
            b64 = base64.b64encode(p.read_bytes()).decode("ascii")
            user_content.append(
                {
                    "type": "image_url",
                    "image_url": {"url": f"data:image/png;base64,{b64}", "detail": "high"},
                }
            )
        user_content.append({"type": "text", "text": prompt})

        completion = client.chat.completions.create(
            model=config.model,
            temperature=float(config.temperature),
            response_format={"type": "json_object"},
            messages=[
                {"role": "system", "content": STAGE2_SYSTEM_INSTRUCTION},
                {"role": "user", "content": user_content},
            ],
        )
        return (completion.choices[0].message.content or "").strip()


class MLXVLMProvider:
    name = "mlxVLM"
    uses_local_accelerator = True

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        try:
            import mlx_vlm
            from mlx_vlm.prompt_utils import apply_chat_template
        except ImportError as exc:
            raise Stage2ProviderError(
                "mlx-vlm is not installed. Enable 'Local Vision LLM (mlx-vlm)' in Settings > Dependencies."
            ) from exc

        model = None
        processor = None
        try:
            model, processor = mlx_vlm.load(config.model)
            image_list = [artifact.sheet_path]
            if artifact.style_reference_sheet_path and Path(artifact.style_reference_sheet_path).is_file():
                image_list.insert(0, artifact.style_reference_sheet_path)

            full_prompt = f"{STAGE2_SYSTEM_INSTRUCTION}\n\n{prompt}"
            formatted = apply_chat_template(
                processor,
                model.config,
                full_prompt,
                num_images=len(image_list),
            )
            output = mlx_vlm.generate(
                model,
                processor,
                formatted,
                image=image_list,
                temp=float(config.temperature),
                max_tokens=4096,
            )
            if isinstance(output, str):
                return output
            return str(getattr(output, "text", output))
        finally:
            del model
            del processor
            release_accelerator_memory("stage2_mlx_vlm")


class OllamaLlamaCppProvider:
    name = "ollamaLlamaCpp"
    uses_local_accelerator = False

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        import httpx

        base_url = (config.base_url or "http://127.0.0.1:11434").rstrip("/")
        images_b64: list[str] = []
        if artifact.style_reference_sheet_path and Path(artifact.style_reference_sheet_path).is_file():
            images_b64.append(base64.b64encode(Path(artifact.style_reference_sheet_path).read_bytes()).decode("ascii"))
        images_b64.append(base64.b64encode(Path(artifact.sheet_path).read_bytes()).decode("ascii"))

        if base_url.endswith("/v1"):
            content: list[dict[str, Any]] = [
                {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}}
                for b64 in images_b64
            ]
            content.append({"type": "text", "text": prompt})
            resp = httpx.post(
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
            return (resp.json()["choices"][0]["message"]["content"] or "").strip()

        resp = httpx.post(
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
        return str(resp.json().get("message", {}).get("content", "")).strip()


class PaddleOCRStage2Provider:
    name = "paddleOCR"
    uses_local_accelerator = True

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
                crop_path = Path(entry.cue.crop_path)
                if not crop_path.is_file():
                    text = entry.cue.stage1_text
                    conf = 0.75 if text else 0.0
                else:
                    raw_out, _ = ocr(str(crop_path))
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
                        "italic": False,
                        "is_dual_speaker": False,
                        "secondary_text": None,
                        "is_source_hardsub_or_noise": False,
                        "noise_reason": None,
                        "is_text_clipped": False,
                        "confidence": max(0.0, min(1.0, conf)),
                    }
                )
        finally:
            del ocr
            release_accelerator_memory("stage2_paddle_ocr")
        return json.dumps({"cues": results}, ensure_ascii=False)


class MockSequenceProvider:
    """Deterministic offline provider backed by pre-scripted JSON responses (used in automated tests)."""

    name = "mock"
    uses_local_accelerator = False

    def __init__(self, responses: Sequence[str], *, uses_local_accelerator: bool = False) -> None:
        self._responses = list(responses)
        self._cursor = 0
        self.uses_local_accelerator = uses_local_accelerator
        self.calls: list[tuple[ContactSheetArtifact, str, Stage2ProviderConfig]] = []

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
        self._cursor += 1
        return self._responses[idx]


class RemoteLANVisionProvider:
    """Connects to a user-configured LAN / NAS OpenAI-compatible, Ollama, llama.cpp, or oMLX server."""

    name = "remoteLAN"
    uses_local_accelerator = False

    def transcribe_sheet(
        self,
        artifact: ContactSheetArtifact,
        prompt: str,
        config: Stage2ProviderConfig,
    ) -> str:
        import httpx

        base_url = (config.base_url or "").strip().rstrip("/")
        if not base_url:
            raise Stage2ProviderError("LAN / Remote Server URL is missing. Configure a server in Settings > Engines & Pipeline.")

        token = (os.environ.get("REMOTE_LAN_API_KEY") or "").strip()
        headers: dict[str, str] = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"

        images_b64: list[str] = []
        if artifact.style_reference_sheet_path and Path(artifact.style_reference_sheet_path).is_file():
            images_b64.append(base64.b64encode(Path(artifact.style_reference_sheet_path).read_bytes()).decode("ascii"))
        images_b64.append(base64.b64encode(Path(artifact.sheet_path).read_bytes()).decode("ascii"))

        if base_url.endswith("/v1"):
            content: list[dict[str, Any]] = [
                {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}}
                for b64 in images_b64
            ]
            content.append({"type": "text", "text": prompt})
            resp = httpx.post(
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
            return (resp.json()["choices"][0]["message"]["content"] or "").strip()

        resp = httpx.post(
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
        return str(resp.json().get("message", {}).get("content", "")).strip()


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


def run_stage2_ocr(
    payload: dict[str, Any],
    *,
    registry: Stage2ProviderRegistry = DEFAULT_PROVIDER_REGISTRY,
    provider_override: Stage2Provider | None = None,
    fallback_provider_override: Stage2Provider | None = None,
    on_progress: Callable[[float, int, int, str], None] | None = None,
    on_memory: Callable[[MemoryReleaseReport], None] | None = None,
    on_rate_limited: Callable[[RateLimitEvent], None] | None = None,
    sleep_fn: Callable[[float], None] | None = None,
) -> dict[str, Any]:
    """Executes full Stage 2 Vision OCR: batching, per-batch checkpointing, contact sheets, 429 retry, and memory handoff."""
    import time as _time

    engine = str(payload.get("engine", "geminiAPI"))
    model = str(payload.get("model", "gemini-4-hydrogen"))
    media_resolution = str(payload.get("mediaResolution", "HIGH"))
    thinking_level = str(payload.get("thinkingLevel", "low"))
    batch_size = int(payload.get("batchSize", 18))
    temperature = float(payload.get("temperature", 0.0))
    base_url = payload.get("baseURL")
    source_language = str(payload.get("sourceLanguage", "jpn"))
    output_dir = Path(str(payload.get("outputDir") or "/tmp/mlos-stage2"))
    fingerprint = str(payload.get("checkpointFingerprint") or "")
    max_wait_seconds = float(payload.get("maxRateLimitWaitSeconds", 120.0))
    daily_quota_action = str(payload.get("dailyQuotaAction") or "pause_and_resume")
    fallback_engine = str(payload.get("fallbackEngine") or "")
    fallback_model = str(payload.get("fallbackModel") or "")
    fallback_base_url = payload.get("fallbackBaseURL")

    cues = [CueSpec.from_dict(c) for c in (payload.get("cues") or [])]
    style_samples = [StyleSampleSpec.from_dict(s) for s in (payload.get("styleSamples") or [])]
    glossary = [GlossaryEntrySpec.from_dict(g) for g in (payload.get("glossary") or [])]
    stt_segments = [STTSnippetSpec.from_dict(s) for s in (payload.get("sttSegments") or [])]

    config = Stage2ProviderConfig(
        engine=engine,
        model=model,
        media_resolution=media_resolution,
        thinking_level=thinking_level,
        temperature=temperature,
        base_url=str(base_url) if base_url else None,
        source_language=source_language,
        batch_size=batch_size,
    )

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
            "memoryReleased": True,
            "pausedRateLimited": False,
        }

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
        cues,
        batch_size=config.batch_size,
        overlap_cues=2,
        glossary=glossary,
        stt_segments=stt_segments,
        style_samples=style_samples,
    )

    style_strip_path = build_style_samples_strip(
        style_samples,
        output_dir / "sheets" / "style_samples.png",
    )

    total_batches = len(batches)
    checkpoint = BatchCheckpointStore(
        output_dir,
        stage="stage2_ocr",
        fingerprint=fingerprint,
        total_batches=total_batches,
    )

    sheet_paths: list[str] = []
    all_outputs: list[dict[str, Any]] = []
    retries_used = 0
    completed_batches = 0
    paused_rate_limited = False
    retry_after_seconds: float | None = None
    quota_scope: str | None = None
    active_provider = provider
    active_config = config
    effective_sleep = _time.sleep if sleep_fn is None else sleep_fn

    try:
        for batch_idx, batch in enumerate(batches):
            if on_progress is not None:
                on_progress(
                    (batch_idx / max(1, total_batches)) * 0.25,
                    batch_idx + 1,
                    total_batches,
                    f"Building contact sheet {batch_idx + 1} / {total_batches}…",
                )

            artifact = build_contact_sheet(
                batch,
                output_dir,
                style_reference_sheet_path=style_strip_path,
            )
            sheet_paths.append(artifact.sheet_path)
            expected_labels = [entry.sheet_label for entry in artifact.entries]

            # Resume cleanly from checkpointed batch if already completed in a prior run!
            cached_batch = checkpoint.load_batch(batch_idx)
            if isinstance(cached_batch, list) and len(cached_batch) == len(batch.cues):
                all_outputs.extend(cached_batch)
                completed_batches += 1
                if on_progress is not None:
                    on_progress(
                        0.25 + ((batch_idx + 1) / max(1, total_batches)) * 0.70,
                        batch_idx + 1,
                        total_batches,
                        f"Reused checkpointed sheet {batch_idx + 1} / {total_batches}…",
                    )
                continue

            if on_progress is not None:
                on_progress(
                    0.25 + (batch_idx / max(1, total_batches)) * 0.70,
                    batch_idx + 1,
                    total_batches,
                    f"Transcribing sheet {batch_idx + 1} / {total_batches} ({active_config.engine})…",
                )

            def _run_batch_with_schema_retries(
                target_provider: Stage2Provider,
                target_config: Stage2ProviderConfig,
            ) -> list[dict[str, Any]]:
                nonlocal retries_used
                last_error: Exception | None = None
                retry_feedback: str | None = None

                for attempt in range(target_config.max_retries + 1):
                    prompt = build_batch_prompt(
                        artifact,
                        source_language=target_config.source_language,
                        retry_feedback=retry_feedback,
                    )
                    raw_response = execute_with_rate_limit_guard(
                        lambda p=prompt, prov=target_provider, cfg=target_config: prov.transcribe_sheet(artifact, p, cfg),
                        completed_batches=completed_batches,
                        total_batches=total_batches,
                        checkpoint=checkpoint,
                        max_total_wait_seconds=max_wait_seconds,
                        on_rate_limited=on_rate_limited,
                        sleep_fn=effective_sleep,
                    )
                    try:
                        return parse_and_validate_stage2_response(raw_response, expected_labels)
                    except SchemaValidationError as exc:
                        last_error = exc
                        if attempt < target_config.max_retries:
                            retries_used += 1
                            retry_feedback = (
                                f"Previous attempt failed strict JSON schema validation: {exc}. "
                                f"Return ONLY valid JSON with exact IDs {expected_labels}."
                            )

                raise Stage2ProviderError(
                    f"Sheet #{batch_idx + 1} failed schema validation after {target_config.max_retries + 1} attempts: {last_error}"
                )

            try:
                validated_batch = _run_batch_with_schema_retries(active_provider, active_config)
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
                        base_url=str(fallback_base_url) if fallback_base_url else active_config.base_url,
                        source_language=active_config.source_language,
                        batch_size=active_config.batch_size,
                    )
                    validated_batch = _run_batch_with_schema_retries(active_provider, active_config)
                else:
                    paused_rate_limited = True
                    retry_after_seconds = exc.retry_after_seconds
                    quota_scope = "daily"
                    break

            batch_outputs: list[dict[str, Any]] = []
            for item in validated_batch:
                label = item["id"]
                batch_outputs.append(
                    {
                        "id": artifact.id_map[label],
                        "sheetLabel": label,
                        "text": item["text"],
                        "italic": item["italic"],
                        "isDualSpeaker": item["is_dual_speaker"],
                        "secondaryText": item["secondary_text"],
                        "isSourceHardsubOrNoise": item["is_source_hardsub_or_noise"],
                        "noiseReason": item["noise_reason"],
                        "isTextClipped": item["is_text_clipped"],
                        "isTypeset": item["is_typeset"],
                        "typesetCategory": item["typeset_category"],
                        "textColorHex": item["text_color_hex"],
                        "confidence": item["confidence"],
                    }
                )

            checkpoint.save_batch(batch_idx, batch_outputs)
            all_outputs.extend(batch_outputs)
            completed_batches += 1

        if not paused_rate_limited:
            checkpoint.write_manifest(status="completed")
    finally:
        # Always perform explicit unified memory handoff before exiting or moving to the next stage.
        report = release_accelerator_memory(f"stage2_{active_config.engine}")
        if on_memory is not None:
            on_memory(report)

    if on_progress is not None and not paused_rate_limited:
        on_progress(1.0, total_batches, total_batches, f"Stage 2 complete ({len(all_outputs)} cues)")

    result: dict[str, Any] = {
        "cues": all_outputs,
        "sheetPaths": sheet_paths,
        "batchesProcessed": completed_batches,
        "completedBatches": completed_batches,
        "totalBatches": total_batches,
        "retriesUsed": retries_used,
        "provider": active_config.engine,
        "model": active_config.model,
        "memoryReleased": True,
        "pausedRateLimited": paused_rate_limited,
    }
    if retry_after_seconds is not None:
        result["retryAfterSeconds"] = retry_after_seconds
    if quota_scope is not None:
        result["quotaScope"] = quota_scope
    return result

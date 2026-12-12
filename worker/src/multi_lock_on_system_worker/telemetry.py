"""API token, prefix-cache, request, and deduplication telemetry helpers for cloud and local LLM stages."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any


def _to_int(value: Any) -> int:
    try:
        if isinstance(value, (str, bytes)) and len(value) > 32:
            return 0
        return min(2**31 - 1, max(0, int(value)))
    except (TypeError, OverflowError, ValueError):
        return 0


@dataclass
class TokenUsageAccumulator:
    """Tracks actual SDK-reported token usage and optimization savings across a stage execution."""

    input_tokens: int = 0
    cached_tokens: int = 0
    output_tokens: int = 0
    request_count: int = 0
    deduplicated_cues: int = 0
    skipped_fast_path_cues: int = 0

    def record_request(
        self,
        *,
        input_tokens: int = 0,
        cached_tokens: int = 0,
        output_tokens: int = 0,
        requests: int = 1,
    ) -> None:
        self.input_tokens += max(0, _to_int(input_tokens))
        self.cached_tokens += max(0, _to_int(cached_tokens))
        self.output_tokens += max(0, _to_int(output_tokens))
        self.request_count += max(0, _to_int(requests))

    def record_from_dict(self, usage: dict[str, Any] | None) -> None:
        if not isinstance(usage, dict):
            return
        self.record_request(
            input_tokens=_to_int(usage.get("inputTokens") or usage.get("input_tokens") or 0),
            cached_tokens=_to_int(usage.get("cachedTokens") or usage.get("cached_tokens") or 0),
            output_tokens=_to_int(usage.get("outputTokens") or usage.get("output_tokens") or 0),
            requests=_to_int(usage.get("requestCount") or usage.get("request_count") or 0),
        )
        self.deduplicated_cues += max(0, _to_int(usage.get("deduplicatedCues") or 0))
        self.skipped_fast_path_cues += max(0, _to_int(usage.get("skippedFastPathCues") or 0))

    def to_dict(self) -> dict[str, int]:
        return {
            "inputTokens": self.input_tokens,
            "cachedTokens": self.cached_tokens,
            "outputTokens": self.output_tokens,
            "requestCount": self.request_count,
            "deduplicatedCues": self.deduplicated_cues,
            "skippedFastPathCues": self.skipped_fast_path_cues,
        }


def extract_gemini_usage(response: Any) -> tuple[int, int, int]:
    """Extracts (input_tokens, cached_tokens, output_tokens) from a google-genai response."""
    meta = getattr(response, "usage_metadata", None)
    if meta is None:
        return (0, 0, 0)
    prompt_tokens = _to_int(getattr(meta, "prompt_token_count", None) or 0)
    cached_tokens = _to_int(getattr(meta, "cached_content_token_count", None) or 0)
    output_tokens = _to_int(getattr(meta, "candidates_token_count", None) or 0)
    return (max(0, prompt_tokens), max(0, cached_tokens), max(0, output_tokens))


def extract_openai_usage(payload: Any) -> tuple[int, int, int]:
    """Extracts (input_tokens, cached_tokens, output_tokens) from OpenAI SDK or JSON response."""
    usage = getattr(payload, "usage", None)
    if usage is None and isinstance(payload, dict):
        usage = payload.get("usage")
    if usage is None:
        return (0, 0, 0)

    if isinstance(usage, dict):
        prompt_tokens = _to_int(usage.get("prompt_tokens") or usage.get("input_tokens") or 0)
        output_tokens = _to_int(usage.get("completion_tokens") or usage.get("output_tokens") or 0)
        details = usage.get("prompt_tokens_details") or {}
        cached_tokens = _to_int(
            (details.get("cached_tokens") if isinstance(details, dict) else 0)
            or usage.get("cache_read_input_tokens")
            or 0
        )
        return (max(0, prompt_tokens), max(0, cached_tokens), max(0, output_tokens))

    prompt_tokens = _to_int(getattr(usage, "prompt_tokens", None) or getattr(usage, "input_tokens", None) or 0)
    output_tokens = _to_int(getattr(usage, "completion_tokens", None) or getattr(usage, "output_tokens", None) or 0)
    details = getattr(usage, "prompt_tokens_details", None)
    cached_tokens = _to_int(getattr(details, "cached_tokens", None) or 0) if details is not None else 0
    return (max(0, prompt_tokens), max(0, cached_tokens), max(0, output_tokens))


def extract_ollama_usage(data: dict[str, Any]) -> tuple[int, int, int]:
    """Extracts (input_tokens, 0, output_tokens) from Ollama /api/chat JSON."""
    if not isinstance(data, dict):
        return (0, 0, 0)
    prompt_tokens = _to_int(data.get("prompt_eval_count") or 0)
    output_tokens = _to_int(data.get("eval_count") or 0)
    return (max(0, prompt_tokens), 0, max(0, output_tokens))

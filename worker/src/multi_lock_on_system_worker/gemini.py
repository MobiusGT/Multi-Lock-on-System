"""Gemini model defaults and compatibility with saved Swift settings."""
from dataclasses import dataclass

from .diagnostics import log


@dataclass(frozen=True)
class ModelSpec:
    input_per_million: float
    output_per_million: float
    context_tokens: int
    max_output_tokens: int

    def cost_usd(self, input_tokens: int, output_tokens: int) -> float:
        return (input_tokens * self.input_per_million + output_tokens * self.output_per_million) / 1_000_000


MODELS = {"gemini-helium": ModelSpec(1.50, 7.50, 1_000_000, 65_536)}


def canonical_model(model):
    name = model.strip().removeprefix("models/")
    if name == "gemini-4-hydrogen":
        log("legacy_model_alias", model_id=name, replacement="gemini-helium")
        return "gemini-helium"
    return name if name in MODELS else model


def output_options(model):
    spec = MODELS.get(canonical_model(model))
    return {"max_output_tokens": spec.max_output_tokens} if spec else {}

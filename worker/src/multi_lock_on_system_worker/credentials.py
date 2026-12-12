"""Endpoint policy shared by every network provider. Keep in sync with WorkerEndpointRole."""

from __future__ import annotations

import ipaddress
import os
import re
import socket
from urllib.parse import urlsplit

_ROLES = {"PRIMARY", "ESCALATION", "FALLBACK", "MOSS", "TIE_BREAKER"}
_VENDOR_BASES = {
    "gemini": ("https://generativelanguage.googleapis.com",),
    "openai": ("https://api.openai.com/v1",),
    "anthropic": ("https://api.anthropic.com",),
    "deepl": ("https://api.deepl.com", "https://api-free.deepl.com"),
}
_LOCAL_NETWORKS = tuple(ipaddress.ip_network(net) for net in (
    "127.0.0.1/32", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
    "100.64.0.0/10", "::1/128", "fc00::/7",
))
_LABEL = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")


def validate_base_url(raw: str) -> str:
    """Accept HTTPS or literal local/Bonjour HTTP. Never echo a credential-bearing URL."""
    invalid = ValueError("Invalid provider base URL.")
    if not isinstance(raw, str):
        raise invalid
    value = raw.strip().rstrip("/")
    if any(not 33 <= ord(c) <= 126 or c in "\\?#" for c in value):
        raise invalid
    try:
        parts = urlsplit(value)
        host = parts.hostname
        port = parts.port
    except ValueError:
        raise invalid from None
    if (parts.scheme not in {"http", "https"} or not host or "@" in parts.netloc
            or "%" in parts.netloc or parts.netloc.endswith(":") or port == 0):
        raise invalid
    authority = f"[{host}]" if ":" in host else host
    if port is not None:
        authority += f":{port}"
    if parts.netloc.lower() != authority:
        raise invalid

    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        if len(host) > 253 or not all(_LABEL.fullmatch(part) for part in host.split(".")):
            raise invalid
        try:
            socket.inet_aton(host)  # reject ambiguous, octal, hex and abbreviated IPv4
        except OSError:
            pass
        else:
            raise invalid
        local = host == "localhost" or host.endswith(".local")
    else:
        if address.is_link_local or (address.version == 6 and address.ipv4_mapped is not None):
            raise invalid
        local = any(address in network for network in _LOCAL_NETWORKS)
    if parts.scheme == "http" and not local:
        raise invalid
    return value


def optional_base_url(raw: str | None) -> str | None:
    return None if raw is None or raw == "" else validate_base_url(raw)


def resolve_api_key(engine: str, base_url: str | None, role: str) -> str:
    """Match the actual wire provider, role, scheme, authority, port and base path."""
    role = role.upper()
    if role not in _ROLES:
        raise ValueError("Unknown worker endpoint role.")
    prefix = f"MLOS_{role}_"
    provider = os.environ.get(prefix + "PROVIDER")
    bound = os.environ.get(prefix + "BASE_URL")
    key = os.environ.get(prefix + "API_KEY", "").strip()
    target = optional_base_url(base_url)
    if engine == "remoteLAN":
        if not target:
            raise ValueError("A remote server URL is required.")
    elif engine in _VENDOR_BASES:
        bases = _VENDOR_BASES[engine]
        if not target:
            target = bases[-1] if engine == "deepl" and key.endswith(":fx") else bases[0]
        parsed = urlsplit(target)
        if (parsed.scheme != "https" or parsed.port not in (None, 443)
                or parsed.hostname not in {urlsplit(base).hostname for base in bases}):
            raise ValueError("Cloud credentials require the provider's HTTPS endpoint.")
    else:
        raise ValueError("Unknown worker credential provider.")

    if not key and not provider and not bound:
        return ""
    if provider != engine or not bound or validate_base_url(bound) != target:
        raise ValueError("Worker credential does not match this endpoint.")
    if any(ord(c) < 32 or ord(c) == 127 for c in key):
        raise ValueError("Invalid worker credential.")
    return key


def gemini_client(api_key: str):
    from google import genai

    return genai.Client(
        api_key=api_key,
        vertexai=False,
        http_options={
            "base_url": _VENDOR_BASES["gemini"][0],
            "client_args": {"follow_redirects": False, "trust_env": False},
        },
    )

"""Bound synchronous SDK and direct HTTP responses before parsing."""

import httpx

from .safety import MAX_BODY


class _LimitedStream(httpx.SyncByteStream):
    def __init__(self, stream):
        self.stream = stream

    def __iter__(self):
        remaining = MAX_BODY
        for chunk in self.stream:
            remaining -= len(chunk)
            if remaining < 0:
                raise ValueError("Provider response exceeds 8 MiB.")
            yield chunk

    def close(self):
        self.stream.close()


def _request(request):
    request.headers["Accept-Encoding"] = "identity"


def _response(response):
    if response.headers.get("content-encoding", "identity").lower() != "identity":
        response.close()
        raise ValueError("Unexpected compressed provider response.")
    response.stream = _LimitedStream(response.stream)


def client_args():
    return dict(follow_redirects=False, trust_env=False, event_hooks={"request": [_request], "response": [_response]})


def gemini_client(api_key: str):
    from google import genai
    return genai.Client(api_key=api_key, vertexai=False, http_options={
        "base_url": "https://generativelanguage.googleapis.com",
        "timeout": 300_000, "client_args": client_args(),
    })


def post(url, *, timeout=120.0, trust_env=False, **kwargs):
    with httpx.Client(timeout=timeout, **client_args()) as client:
        return client.post(url, **kwargs)

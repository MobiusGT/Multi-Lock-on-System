"""Bound provider responses without changing the transport's stream protocol."""
from contextlib import contextmanager

import httpx

from .diagnostics import capture
from .safety import MAX_BODY


def safe_close(client):
    try:
        client.close()
    except Exception as exc:
        capture(exc, "cleanup_error")


async def safe_aclose(client):
    try:
        await client.aclose()
    except Exception as exc:
        capture(exc, "cleanup_error")


@contextmanager
def provider_session(client, model=None, *, owned=True):
    """Only synchronous SDKs. Snapshot a failure while the response is still available."""
    try:
        yield client
    except Exception as exc:
        capture(exc, "api_error", model=model)
        raise
    finally:
        if owned:
            safe_close(client)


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
        safe_close(self.stream)


class _LimitedAsyncStream(httpx.AsyncByteStream):
    def __init__(self, stream):
        self.stream = stream

    async def __aiter__(self):
        remaining = MAX_BODY
        async for chunk in self.stream:
            remaining -= len(chunk)
            if remaining < 0:
                raise ValueError("Provider response exceeds 8 MiB.")
            yield chunk

    async def aclose(self):
        await safe_aclose(self.stream)


# google-genai can select its bundled httpx2 backend. Its isinstance checks
# require its own byte stream bases even for otherwise identical streams.
try:
    import httpx2
except ImportError:
    httpx2 = None
else:
    class _Sync2(_LimitedStream, httpx2.SyncByteStream):
        pass

    class _Async2(_LimitedAsyncStream, httpx2.AsyncByteStream):
        pass


def _request(request):
    request.headers["Accept-Encoding"] = "identity"


def _response(response):
    wrapper = _Sync2 if httpx2 and isinstance(response, httpx2.Response) else _LimitedStream
    response.stream = wrapper(response.stream)
    if response.headers.get("content-encoding", "identity").lower() != "identity":
        # The owning client closes the wrapped stream if a hook raises.
        raise ValueError("Unexpected compressed provider response.")


async def _async_request(request):
    _request(request)


async def _async_response(response):
    wrapper = _Async2 if httpx2 and isinstance(response, httpx2.Response) else _LimitedAsyncStream
    response.stream = wrapper(response.stream)
    if response.headers.get("content-encoding", "identity").lower() != "identity":
        raise ValueError("Unexpected compressed provider response.")


def client_args(*, asynchronous=False):
    hooks = (_async_request, _async_response) if asynchronous else (_request, _response)
    return dict(follow_redirects=False, trust_env=False, event_hooks={"request": [hooks[0]], "response": [hooks[1]]})


def gemini_client(api_key: str):
    from google import genai
    return genai.Client(api_key=api_key, vertexai=False, http_options={
        "base_url": "https://generativelanguage.googleapis.com",
        "timeout": 300_000, "client_args": client_args(), "async_client_args": client_args(asynchronous=True),
    })


def post(url, *, timeout=120.0, trust_env=False, **kwargs):
    with provider_session(httpx.Client(timeout=timeout, **client_args())) as client:
        response = client.post(url, **kwargs)
        if response.is_error:
            try:
                response.raise_for_status()
            except httpx.HTTPStatusError as exc:
                capture(exc, "api_error")
        return response

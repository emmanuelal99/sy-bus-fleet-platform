"""Fetching retries when it should, gives up when it should, and never leaks the key."""

import httpx
import pytest

from collector import fetch
from collector.fetch import FetchError, fetch_feed

KEY = "SECRET-KEY-123"


@pytest.fixture(autouse=True)
def no_waiting(monkeypatch):
    monkeypatch.setattr(fetch.time, "sleep", lambda seconds: None)


def client(handler) -> httpx.Client:
    return httpx.Client(transport=httpx.MockTransport(handler))


def test_retries_a_server_error_then_succeeds():
    calls = []

    def handler(request):
        calls.append(request)
        return (
            httpx.Response(503)
            if len(calls) == 1
            else httpx.Response(200, content=b"<ok/>")
        )

    assert fetch_feed(client(handler), KEY, "bbox", 5) == b"<ok/>"
    assert len(calls) == 2


def test_bad_key_is_not_retried_and_key_is_not_in_the_error():
    calls = []

    def handler(request):
        calls.append(request)
        return httpx.Response(403)

    with pytest.raises(FetchError) as error:
        fetch_feed(client(handler), KEY, "bbox", 5)
    assert str(error.value) == "http_403"
    assert KEY not in str(error.value)
    assert len(calls) == 1


def test_gives_up_after_three_timeouts():
    calls = []

    def handler(request):
        calls.append(request)
        raise httpx.ReadTimeout("slow", request=request)

    with pytest.raises(FetchError, match="timeout"):
        fetch_feed(client(handler), KEY, "bbox", 5)
    assert len(calls) == 3

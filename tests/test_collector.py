"""One poll saves buses, and failures are logged without crashing."""

import json

import httpx

from collector import fetch
from collector.config import Settings
from collector.main import poll_once
from collector.store import get_table

# max_age_seconds=None: the saved sample is old, so do not drop it as stale.
SETTINGS = Settings(bods_api_key="SECRET-KEY-123", max_age_seconds=None)


def client(response: httpx.Response) -> httpx.Client:
    return httpx.Client(transport=httpx.MockTransport(lambda request: response))


def last_log(capsys) -> dict:
    return json.loads(capsys.readouterr().out.strip().splitlines()[-1])


def test_poll_saves_buses(bus_table, sample_xml, capsys):
    result = poll_once(
        SETTINGS,
        client(httpx.Response(200, content=sample_xml)),
        get_table(SETTINGS),
        None,
    )
    assert result is not None
    assert last_log(capsys)["event"] == "poll_ok"
    assert bus_table.scan()["Count"] > 0


def test_failed_feed_is_logged_and_does_not_crash(bus_table, capsys, monkeypatch):
    monkeypatch.setattr(fetch.time, "sleep", lambda seconds: None)
    result = poll_once(
        SETTINGS, client(httpx.Response(503)), get_table(SETTINGS), "earlier"
    )
    log = last_log(capsys)
    assert result == "earlier"  # last success is kept
    assert log["event"] == "poll_failed"
    assert "SECRET-KEY-123" not in json.dumps(log)


def test_broken_xml_is_logged_and_does_not_crash(bus_table, capsys):
    result = poll_once(
        SETTINGS,
        client(httpx.Response(200, content=b"<not xml")),
        get_table(SETTINGS),
        None,
    )
    assert result is None
    assert last_log(capsys)["error"] == "XMLSyntaxError"

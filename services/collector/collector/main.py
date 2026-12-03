"""Collector loop: fetch, parse, store, wait. Runs until stopped.

Run locally from services/collector:
    python -m collector.main          # keeps running
    python -m collector.main --once   # one poll, then exit
"""

import argparse
import json
import signal
import sys
import time
from datetime import UTC, datetime

import httpx
from botocore.exceptions import BotoCoreError, ClientError
from lxml import etree

from .config import load_settings
from .fetch import FetchError, fetch_feed
from .parse import parse_buses
from .store import ensure_table, get_table, save_buses

running = True


def log(event: str, **fields) -> None:
    """One JSON line per event, easy to search in CloudWatch later."""
    entry = {
        "ts": datetime.now(UTC).isoformat(timespec="seconds"),
        "event": event,
    }
    entry.update(fields)
    print(json.dumps(entry), flush=True)


def stop(signum, _frame) -> None:
    # ECS sends SIGTERM when it stops a task: finish the current poll, then exit.
    global running
    running = False
    log("shutdown_requested", signal=signal.Signals(signum).name)


def poll_once(settings, http_client, table, last_success: str | None) -> str | None:
    started = time.monotonic()
    try:
        xml_bytes = fetch_feed(
            http_client, settings.bods_api_key, settings.bbox, settings.http_timeout
        )
        buses = parse_buses(
            xml_bytes, int(time.time()), settings.ttl_seconds, settings.max_age_seconds
        )
        saved = save_buses(table, buses)
    except FetchError as exc:
        log("poll_failed", stage="fetch", error=str(exc), last_success=last_success)
        return last_success
    except (etree.XMLSyntaxError, BotoCoreError, ClientError) as exc:
        # Bad XML or a DynamoDB problem: log it and keep going
        log(
            "poll_failed",
            stage="parse_or_store",
            error=type(exc).__name__,
            last_success=last_success,
        )
        return last_success
    now = datetime.now(UTC).isoformat(timespec="seconds")
    log(
        "poll_ok",
        buses=saved,
        duration_ms=int((time.monotonic() - started) * 1000),
        last_success=now,
    )
    return now


def main() -> None:
    parser = argparse.ArgumentParser(description="BODS bus collector")
    parser.add_argument("--once", action="store_true", help="poll once and exit")
    args = parser.parse_args()

    settings = load_settings()
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    ensure_table(settings)
    table = get_table(settings)
    log(
        "collector_started",
        bbox=settings.bbox,
        table=settings.table_name,
        poll_seconds=settings.poll_seconds,
    )

    last_success = None
    with httpx.Client() as http_client:  # one client, reused for every poll
        while running:
            cycle_start = time.monotonic()
            last_success = poll_once(settings, http_client, table, last_success)
            if args.once:
                break
            # Sleep the rest of the interval in small steps so a stop is quick.
            while running and time.monotonic() - cycle_start < settings.poll_seconds:
                time.sleep(0.5)
    log("collector_stopped")
    sys.exit(0)


if __name__ == "__main__":
    main()

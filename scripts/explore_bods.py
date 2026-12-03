"""Explore the live BODS bus location feed for Sheffield and Rotherham.

Prints a table of buses and the total count. With --save, also writes a small
real sample of the feed to tests/fixtures/sample_siri.xml for offline tests.

Usage (from the repo root, with the virtual environment active):
    python scripts/explore_bods.py
    python scripts/explore_bods.py --limit 50
    python scripts/explore_bods.py --save
"""

import argparse
import os
import sys
from pathlib import Path

import httpx
from lxml import etree

FEED_URL = "https://data.bus-data.dft.gov.uk/api/v1/datafeed/"
DEFAULT_BBOX = "-1.60,53.30,-1.25,53.50"  # Sheffield and Rotherham
NS = {"s": "http://www.siri.org.uk/siri"}
FIXTURE_PATH = Path("tests/fixtures/sample_siri.xml")
FIXTURE_BUSES = 20  # keep the saved sample small


def load_env_file(path: Path = Path(".env")) -> None:
    """Read KEY=value lines from .env into the environment (if not already set)."""
    if not path.exists():
        return
    for line in path.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


def fetch_feed(api_key: str, bbox: str) -> bytes:
    """Download the SIRI-VM XML for the area. Never lets the API key reach the output."""
    try:
        response = httpx.get(
            FEED_URL,
            params={"boundingBox": bbox, "api_key": api_key},
            timeout=10.0,
        )
        response.raise_for_status()
    except httpx.HTTPStatusError as exc:
        # The error text includes the full URL (and the key), so print only the status.
        sys.exit(
            f"BODS returned HTTP {exc.response.status_code}. Check your API key and bounding box."
        )
    except httpx.RequestError as exc:
        sys.exit(
            f"Could not reach BODS ({type(exc).__name__}). Check your internet connection."
        )
    return response.content


def text(node, path: str) -> str:
    """Return the text at an XPath under node, or '-' if it is missing."""
    found = node.find(path, NS)
    return found.text.strip() if found is not None and found.text else "-"


def parse_buses(xml_bytes: bytes) -> list[dict]:
    """Turn the SIRI-VM XML into a list of simple bus records."""
    root = etree.fromstring(xml_bytes)
    buses = []
    for activity in root.iterfind(".//s:VehicleActivity", NS):
        journey = activity.find("s:MonitoredVehicleJourney", NS)
        if journey is None:
            continue
        buses.append(
            {
                "vehicle_id": text(journey, "s:VehicleRef"),
                "operator": text(journey, "s:OperatorRef"),
                "line": text(journey, "s:PublishedLineName"),
                "lat": text(journey, "s:VehicleLocation/s:Latitude"),
                "lon": text(journey, "s:VehicleLocation/s:Longitude"),
                "recorded_at": text(activity, "s:RecordedAtTime"),
            }
        )
    return buses


def print_table(buses: list[dict], limit: int) -> None:
    header = (
        f"{'VEHICLE':<14}{'OPERATOR':<10}{'LINE':<8}{'LAT':<11}{'LON':<11}RECORDED AT"
    )
    print(header)
    print("-" * len(header))
    for bus in buses[:limit]:
        print(
            f"{bus['vehicle_id'][:13]:<14}{bus['operator'][:9]:<10}{bus['line'][:7]:<8}"
            f"{bus['lat'][:10]:<11}{bus['lon'][:10]:<11}{bus['recorded_at']}"
        )
    if len(buses) > limit:
        print(f"... and {len(buses) - limit} more")


def save_fixture(xml_bytes: bytes) -> None:
    """Save a real but trimmed copy of the feed (first 20 buses) for offline tests."""
    root = etree.fromstring(xml_bytes)
    activities = root.findall(".//s:VehicleActivity", NS)
    for extra in activities[FIXTURE_BUSES:]:
        extra.getparent().remove(extra)
    FIXTURE_PATH.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE_PATH.write_bytes(
        etree.tostring(root, xml_declaration=True, encoding="UTF-8", pretty_print=True)
    )
    print(f"\nSaved {min(len(activities), FIXTURE_BUSES)} buses to {FIXTURE_PATH}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Explore live BODS bus locations.")
    parser.add_argument(
        "--limit", type=int, default=25, help="rows to print (default 25)"
    )
    parser.add_argument(
        "--save", action="store_true", help="save a small sample to tests/fixtures"
    )
    args = parser.parse_args()

    load_env_file()
    api_key = os.environ.get("BODS_API_KEY", "")
    if not api_key or api_key.startswith("paste-"):
        sys.exit("BODS_API_KEY is missing. Add it to your .env file.")
    bbox = os.environ.get("BBOX", DEFAULT_BBOX)

    xml_bytes = fetch_feed(api_key, bbox)
    buses = parse_buses(xml_bytes)

    print_table(buses, args.limit)
    lines = {b["line"] for b in buses}
    operators = {b["operator"] for b in buses}
    print(
        f"\nTotal buses: {len(buses)}  |  Lines: {len(lines)}  |  Operators: {len(operators)}"
    )

    if args.save:
        save_fixture(xml_bytes)


if __name__ == "__main__":
    main()

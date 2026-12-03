"""Turn SIRI-VM XML into one clean record per bus."""

from datetime import datetime
from decimal import Decimal, InvalidOperation

from lxml import etree

NS = {"s": "http://www.siri.org.uk/siri"}


def _text(node, path: str) -> str | None:
    found = node.find(path, NS)
    if found is None or found.text is None:
        return None
    value = found.text.strip()
    return value or None


def _number(value: str | None) -> Decimal | None:
    # DynamoDB stores numbers as Decimal, not float.
    if value is None:
        return None
    try:
        return Decimal(value)
    except InvalidOperation:
        return None


def _epoch(timestamp: str | None) -> float | None:
    """'2026-12-03T18:37:49+00:00' -> seconds since 1970, or None if unreadable."""
    if not timestamp:
        return None
    try:
        return datetime.fromisoformat(timestamp).timestamp()
    except ValueError:
        return None


def _vehicle_key(operator: str, vehicle_ref: str) -> str:
    """Operator + vehicle, without doubling it when the feed already includes it."""
    if vehicle_ref.upper().startswith(f"{operator.upper()}-"):
        return vehicle_ref
    return f"{operator}-{vehicle_ref}"


def parse_buses(
    xml_bytes: bytes,
    now_epoch: int,
    ttl_seconds: int,
    max_age_seconds: int | None = None,
) -> list[dict]:
    """Return one record per vehicle.

    Skips records with no ID or no position, and (if max_age_seconds is set)
    reports older than that, because the feed can still list buses that
    stopped reporting hours ago.
    """
    root = etree.fromstring(xml_bytes)
    latest: dict[str, dict] = {}
    for activity in root.iterfind(".//s:VehicleActivity", NS):
        journey = activity.find("s:MonitoredVehicleJourney", NS)
        if journey is None:
            continue
        vehicle_id = _text(journey, "s:VehicleRef")
        operator = _text(journey, "s:OperatorRef")
        lat = _number(_text(journey, "s:VehicleLocation/s:Latitude"))
        lon = _number(_text(journey, "s:VehicleLocation/s:Longitude"))
        if not vehicle_id or lat is None or lon is None:
            continue
        recorded_at = _text(activity, "s:RecordedAtTime") or ""
        if max_age_seconds is not None:
            recorded_epoch = _epoch(recorded_at)
            if recorded_epoch is None or now_epoch - recorded_epoch > max_age_seconds:
                continue  # stale or unreadable time: not a live bus
        record = {
            # Operator + vehicle, because two companies can use the same fleet number.
            "vehicle_id": _vehicle_key(operator or "UNKNOWN", vehicle_id),
            "operator": operator or "UNKNOWN",
            "line": _text(journey, "s:PublishedLineName")
            or _text(journey, "s:LineRef")
            or "-",
            "lat": lat,
            "lon": lon,
            "recorded_at": recorded_at,
            "expires_at": now_epoch + ttl_seconds,
        }
        bearing = _number(_text(journey, "s:Bearing"))
        if bearing is not None:
            record["bearing"] = bearing
        # The feed can list the same bus twice: keep the most recent report.
        existing = latest.get(record["vehicle_id"])
        if existing is None or record["recorded_at"] > existing["recorded_at"]:
            latest[record["vehicle_id"]] = record
    return list(latest.values())

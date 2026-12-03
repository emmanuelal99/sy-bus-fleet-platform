"""The parser turns real SIRI-VM XML into clean bus records."""

from collector.parse import parse_buses

NOW = 1_800_000_000
NOW_DEC_3 = 1_796_292_060  # 2026-12-03T10:01:00Z
TTL = 600


def test_parses_real_sample(sample_xml):
    buses = parse_buses(sample_xml, NOW, TTL)
    assert 1 <= len(buses) <= 20
    for bus in buses:
        assert set(bus) >= {
            "vehicle_id",
            "operator",
            "line",
            "lat",
            "lon",
            "recorded_at",
        }
        assert "-" in bus["vehicle_id"]  # operator + vehicle number
        assert 53.0 < float(bus["lat"]) < 54.0  # around Sheffield and Rotherham
        assert -2.0 < float(bus["lon"]) < -1.0
        assert bus["expires_at"] == NOW + TTL


def _xml(*activities: str) -> bytes:
    body = "".join(activities)
    return (
        '<Siri xmlns="http://www.siri.org.uk/siri"><ServiceDelivery>'
        f"<VehicleMonitoringDelivery>{body}</VehicleMonitoringDelivery>"
        "</ServiceDelivery></Siri>"
    ).encode()


def _activity(vehicle="1", time="2026-12-03T10:00:00Z", lat="53.38", lon="-1.47"):
    location = (
        f"<VehicleLocation><Longitude>{lon}</Longitude><Latitude>{lat}</Latitude>"
        "</VehicleLocation>"
        if lat
        else ""
    )
    return (
        f"<VehicleActivity><RecordedAtTime>{time}</RecordedAtTime>"
        "<MonitoredVehicleJourney><PublishedLineName>X1</PublishedLineName>"
        f"<OperatorRef>FSYO</OperatorRef>{location}<VehicleRef>{vehicle}</VehicleRef>"
        "</MonitoredVehicleJourney></VehicleActivity>"
    )


def test_keeps_newest_report_when_a_bus_appears_twice():
    xml = _xml(
        _activity(time="2026-12-03T10:00:00Z", lat="53.10"),
        _activity(time="2026-12-03T10:00:30Z", lat="53.20"),
    )
    buses = parse_buses(xml, NOW, TTL)
    assert len(buses) == 1
    assert str(buses[0]["lat"]) == "53.20"


def test_skips_buses_with_no_position():
    buses = parse_buses(
        _xml(_activity(vehicle="1"), _activity(vehicle="2", lat="")), NOW, TTL
    )
    assert [b["vehicle_id"] for b in buses] == ["FSYO-1"]


def test_empty_feed_gives_no_buses():
    assert parse_buses(_xml(), NOW, TTL) == []


def test_does_not_double_the_operator_in_the_id():
    xml = _xml(_activity(vehicle="FSYO-37430"))
    assert parse_buses(xml, NOW, TTL)[0]["vehicle_id"] == "FSYO-37430"


def test_skips_stale_reports_when_max_age_is_set():
    fresh = _activity(vehicle="1", time="2026-12-03T10:00:30Z")  # 30 s old
    stale = _activity(vehicle="2", time="2026-12-03T07:00:00Z")  # 3 hours old
    buses = parse_buses(_xml(fresh, stale), NOW_DEC_3, TTL, max_age_seconds=600)
    assert [b["vehicle_id"] for b in buses] == ["FSYO-1"]

"""The Fleet API returns buses, validates input and reports its health."""

from decimal import Decimal

import boto3
import pytest
from fastapi.testclient import TestClient

from fleet_api.main import app, get_table


@pytest.fixture
def api(bus_table):
    bus_table.put_item(
        Item={
            "vehicle_id": "FSYO-1",
            "operator": "FSYO",
            "line": "X1",
            "lat": Decimal("53.38"),
            "lon": Decimal("-1.47"),
            "recorded_at": "2026-12-03T10:00:00Z",
            "expires_at": 1_800_000_000,
        }
    )
    bus_table.put_item(
        Item={
            "vehicle_id": "SYRK-2",
            "operator": "SYRK",
            "line": "52",
            "lat": Decimal("53.43"),
            "lon": Decimal("-1.35"),
            "bearing": Decimal(90),
            "recorded_at": "2026-12-03T10:00:05Z",
            "expires_at": 1_800_000_000,
        }
    )
    bus_table.put_item(
        Item={
            "vehicle_id": "TMTL-YD63_VDM__502_",
            "operator": "TMTL",
            "line": "252",
            "lat": Decimal("53.31"),
            "lon": Decimal("-1.35"),
            "recorded_at": "2026-12-03T10:00:10Z",
            "expires_at": 1_800_000_000,
        }
    )
    bus_table.put_item(
        Item={
            "vehicle_id": "OLD-1",
            "operator": "OLD",
            "line": "9",
            "lat": Decimal("53.30"),
            "lon": Decimal("-1.40"),
            "recorded_at": "2026-12-03T07:00:00Z",
            "expires_at": 1_000,  # long expired
        }
    )
    app.dependency_overrides[get_table] = lambda: bus_table
    yield TestClient(app)
    app.dependency_overrides.clear()


def test_health_ok(api):
    assert api.get("/health").json() == {"status": "ok"}


def test_health_503_when_table_is_missing(bus_table):
    missing = boto3.resource("dynamodb", region_name="eu-west-2").Table(
        "does_not_exist"
    )
    app.dependency_overrides[get_table] = lambda: missing
    response = TestClient(app).get("/health")
    app.dependency_overrides.clear()
    assert response.status_code == 503


def test_version(api):
    assert "version" in api.get("/version").json()


def test_lists_all_buses(api):
    body = api.get("/buses").json()
    assert body["count"] == 3
    assert {bus["vehicle_id"] for bus in body["buses"]} == {
        "FSYO-1",
        "SYRK-2",
        "TMTL-YD63_VDM__502_",
    }
    assert "expires_at" not in body["buses"][0]  # internal fields never leave the API


def test_filters_by_line(api):
    body = api.get("/buses", params={"line": "X1"}).json()
    assert [bus["vehicle_id"] for bus in body["buses"]] == ["FSYO-1"]


@pytest.mark.parametrize("bad", ["<script>", "X1;DROP", "a" * 11, "X 1"])
def test_rejects_bad_line_input(api, bad):
    assert api.get("/buses", params={"line": bad}).status_code == 422


def test_one_bus(api):
    assert api.get("/buses/SYRK-2").json()["line"] == "52"


def test_unknown_bus_is_404(api):
    assert api.get("/buses/NOPE-999").status_code == 404


def test_expired_buses_are_hidden(api):
    assert "OLD-1" not in {b["vehicle_id"] for b in api.get("/buses").json()["buses"]}
    assert api.get("/buses/OLD-1").status_code == 404


def test_ids_with_underscores_work(api):
    assert api.get("/buses/TMTL-YD63_VDM__502_").status_code == 200

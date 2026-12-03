"""Fleet API: read-only access to live bus positions.

Run locally from services/api:
    uvicorn fleet_api.main:app --port 8080 --reload
"""

from functools import lru_cache
from typing import Annotated

from botocore.exceptions import BotoCoreError, ClientError
from fastapi import Depends, FastAPI, HTTPException, Path, Query
from fastapi.responses import JSONResponse

from . import db
from .config import Settings, load_settings
from .models import Bus, BusList, Health, Version

# Inputs are checked before any database call: short, letters/numbers/hyphens only.
LineParam = Annotated[
    str | None,
    Query(max_length=10, pattern=r"^[A-Za-z0-9-]+$", description="Bus line, e.g. X1"),
]
OperatorParam = Annotated[
    str | None,
    Query(max_length=8, pattern=r"^[A-Za-z0-9]+$", description="Operator code"),
]
VehicleIdParam = Annotated[str, Path(max_length=60, pattern=r"^[A-Za-z0-9_-]+$")]

app = FastAPI(
    title="Fleet API",
    description="Live bus positions for Sheffield and Rotherham, from the Bus Open Data Service.",
    version="1.0",
)


@lru_cache
def get_settings() -> Settings:
    return load_settings()


@lru_cache
def get_table():
    return db.get_table(get_settings())


SettingsDep = Annotated[Settings, Depends(get_settings)]
TableDep = Annotated[object, Depends(get_table)]


@app.get("/health", response_model=Health, responses={503: {"model": Health}})
def health(table: TableDep):
    """200 if the database answers, 503 if not. Used by the load balancer and ECS."""
    if db.is_reachable(table):
        return Health(status="ok")
    return JSONResponse(status_code=503, content={"status": "unavailable"})


@app.get("/version", response_model=Version)
def version(settings: SettingsDep):
    """Which release is running."""
    return Version(version=settings.app_version)


@app.get("/buses", response_model=BusList)
def buses(
    table: TableDep,
    settings: SettingsDep,
    line: LineParam = None,
    operator: OperatorParam = None,
):
    """All live buses, optionally filtered by line and/or operator."""
    try:
        items = db.list_buses(table, settings.max_results, line=line, operator=operator)
    except (BotoCoreError, ClientError):
        # Never pass database errors to the visitor.
        raise HTTPException(
            status_code=503, detail="Bus data is temporarily unavailable"
        ) from None
    return BusList(count=len(items), buses=[Bus(**item) for item in items])


@app.get(
    "/buses/{vehicle_id}",
    response_model=Bus,
    responses={404: {"description": "Not found"}},
)
def bus(vehicle_id: VehicleIdParam, table: TableDep):
    """One bus by ID, e.g. FSYO-12345."""
    try:
        item = db.get_bus(table, vehicle_id)
    except (BotoCoreError, ClientError):
        raise HTTPException(
            status_code=503, detail="Bus data is temporarily unavailable"
        ) from None
    if item is None:
        raise HTTPException(status_code=404, detail="Bus not found")
    return Bus(**item)

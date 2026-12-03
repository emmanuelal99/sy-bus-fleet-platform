"""Response shapes. Only these fields ever leave the API."""

from pydantic import BaseModel


class Bus(BaseModel):
    vehicle_id: str
    operator: str
    line: str
    lat: float
    lon: float
    bearing: float | None = None
    recorded_at: str


class BusList(BaseModel):
    count: int
    buses: list[Bus]


class Health(BaseModel):
    status: str


class Version(BaseModel):
    version: str

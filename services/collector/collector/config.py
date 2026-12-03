"""Collector settings, read from environment variables.

The same code runs on your Mac (Docker Compose) and on AWS Fargate.
Only the environment variables change.
"""

import os
from dataclasses import dataclass, field

DEFAULT_BBOX = "-1.60,53.30,-1.25,53.50"  # Sheffield and Rotherham


@dataclass(frozen=True)
class Settings:
    # repr=False keeps the key out of logs and error messages if Settings is printed.
    bods_api_key: str = field(repr=False)
    bbox: str = DEFAULT_BBOX
    table_name: str = "bus_positions"
    dynamodb_endpoint: str | None = None  # set locally; left empty in AWS
    aws_region: str = "eu-west-2"
    poll_seconds: int = 30
    http_timeout: float = 10.0
    ttl_seconds: int = 600  # buses not seen for 10 minutes are removed
    max_age_seconds: int | None = 600  # ignore reports older than 10 minutes


def load_settings() -> Settings:
    api_key = os.environ.get("BODS_API_KEY", "").strip()
    if not api_key or api_key.startswith("paste-"):
        raise SystemExit("BODS_API_KEY is not set. Add it to your .env file.")
    return Settings(
        bods_api_key=api_key,
        bbox=os.environ.get("BBOX", DEFAULT_BBOX),
        table_name=os.environ.get("TABLE_NAME", "bus_positions"),
        dynamodb_endpoint=os.environ.get("DYNAMODB_ENDPOINT") or None,
        aws_region=os.environ.get("AWS_REGION", "eu-west-2"),
        poll_seconds=int(os.environ.get("POLL_SECONDS", "30")),
        http_timeout=float(os.environ.get("HTTP_TIMEOUT", "10")),
        ttl_seconds=int(os.environ.get("TTL_SECONDS", "600")),
        max_age_seconds=int(os.environ.get("MAX_AGE_SECONDS", "600")),
    )

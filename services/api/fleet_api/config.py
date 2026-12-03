"""Fleet API settings, read from environment variables."""

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    table_name: str = "bus_positions"
    dynamodb_endpoint: str | None = None  # set locally; left empty in AWS
    aws_region: str = "eu-west-2"
    app_version: str = "dev"
    max_results: int = 1000  # never return more than this in one response


def load_settings() -> Settings:
    return Settings(
        table_name=os.environ.get("TABLE_NAME", "bus_positions"),
        dynamodb_endpoint=os.environ.get("DYNAMODB_ENDPOINT") or None,
        aws_region=os.environ.get("AWS_REGION", "eu-west-2"),
        app_version=os.environ.get("APP_VERSION", "dev"),
        max_results=int(os.environ.get("MAX_RESULTS", "1000")),
    )

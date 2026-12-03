"""Read bus positions from DynamoDB. The API only ever reads."""

import time

import boto3
from boto3.dynamodb.conditions import Attr

from .config import Settings


def get_table(settings: Settings):
    kwargs = {"region_name": settings.aws_region}
    if settings.dynamodb_endpoint:
        # Local only: DynamoDB Local accepts any keys.
        kwargs.update(
            endpoint_url=settings.dynamodb_endpoint,
            aws_access_key_id="local",
            aws_secret_access_key="local",
        )
    # In AWS there is no endpoint and no keys: the Fargate task role is used.
    return boto3.resource("dynamodb", **kwargs).Table(settings.table_name)


def is_reachable(table) -> bool:
    try:
        table.load()  # one small call that proves the table exists and answers
        return True
    except Exception:  # noqa: BLE001 - any failure means "not healthy"
        return False


def list_buses(
    table, limit: int, line: str | None = None, operator: str | None = None
) -> list[dict]:
    # Only live buses: DynamoDB can take hours to delete expired items,
    # so the API hides them itself.
    filters = Attr("expires_at").gt(int(time.time()))
    if line:
        filters = filters & Attr("line").eq(line)
    if operator:
        filters = filters & Attr("operator").eq(operator)

    kwargs = {"FilterExpression": filters}

    buses: list[dict] = []
    # A scan returns results in pages; keep reading until we have enough.
    while True:
        page = table.scan(**kwargs)
        buses.extend(page.get("Items", []))
        if len(buses) >= limit or "LastEvaluatedKey" not in page:
            return buses[:limit]
        kwargs["ExclusiveStartKey"] = page["LastEvaluatedKey"]


def get_bus(table, vehicle_id: str) -> dict | None:
    item = table.get_item(Key={"vehicle_id": vehicle_id}).get("Item")
    if item is None or int(item.get("expires_at", 0)) <= int(time.time()):
        return None  # missing or expired
    return item

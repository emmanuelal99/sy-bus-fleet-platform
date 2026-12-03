"""Save bus records to DynamoDB."""

import boto3
from botocore.exceptions import ClientError

from .config import Settings


def get_table(settings: Settings):
    kwargs = {"region_name": settings.aws_region}
    if settings.dynamodb_endpoint:
        # Local only: DynamoDB Local accepts any keys, so fake ones keep
        # your real AWS account out of local development.
        kwargs.update(
            endpoint_url=settings.dynamodb_endpoint,
            aws_access_key_id="local",
            aws_secret_access_key="local",
        )
    # In AWS there is no endpoint and no keys: the Fargate task role is used.
    return boto3.resource("dynamodb", **kwargs).Table(settings.table_name)


def ensure_table(settings: Settings) -> None:
    """Create the table if missing (local only; in AWS, Terraform creates it)."""
    if not settings.dynamodb_endpoint:
        return
    table = get_table(settings)
    try:
        table.load()
        return
    except ClientError as exc:
        if exc.response["Error"]["Code"] != "ResourceNotFoundException":
            raise
    client = table.meta.client
    client.create_table(
        TableName=settings.table_name,
        KeySchema=[{"AttributeName": "vehicle_id", "KeyType": "HASH"}],
        AttributeDefinitions=[{"AttributeName": "vehicle_id", "AttributeType": "S"}],
        BillingMode="PAY_PER_REQUEST",
    )
    client.get_waiter("table_exists").wait(TableName=settings.table_name)


def save_buses(table, buses: list[dict]) -> int:
    # batch_writer groups writes into batches of 25, the DynamoDB limit,
    # and retries any that are throttled.
    with table.batch_writer(overwrite_by_pkeys=["vehicle_id"]) as batch:
        for bus in buses:
            batch.put_item(Item=bus)
    return len(buses)

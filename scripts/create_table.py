"""Create the bus_positions table in DynamoDB Local.

Safe to run more than once: if the table already exists, say so and stop.

Usage (from the repo root, with DynamoDB Local running):
    python scripts/create_table.py
    python scripts/create_table.py --endpoint http://localhost:8001
"""

import argparse
import os

import boto3
from botocore.exceptions import ClientError, EndpointConnectionError

DEFAULT_ENDPOINT = "http://localhost:8001"
DEFAULT_TABLE = "bus_positions"
REGION = "eu-west-2"


def make_client(endpoint: str):
    # DynamoDB Local accepts any credentials, so we can use fake ones.
    # Keep the AWS account completely out of local development.
    return boto3.client(
        "dynamodb",
        endpoint_url=endpoint,
        region_name=REGION,
        aws_access_key_id="local",
        aws_secret_access_key="local",
    )


def create_table(client, table_name: str) -> bool:
    """Create the table. Returns True if created, False if it already existed."""
    try:
        client.create_table(
            TableName=table_name,
            KeySchema=[{"AttributeName": "vehicle_id", "KeyType": "HASH"}],
            AttributeDefinitions=[
                {"AttributeName": "vehicle_id", "AttributeType": "S"}
            ],
            BillingMode="PAY_PER_REQUEST",
        )
    except ClientError as exc:
        if exc.response["Error"]["Code"] == "ResourceInUseException":
            return False
        raise
    client.get_waiter("table_exists").wait(TableName=table_name)
    return True


def enable_ttl(client, table_name: str) -> None:
    """Turn on TTL so buses that stop reporting are removed automatically in AWS."""
    try:
        client.update_time_to_live(
            TableName=table_name,
            TimeToLiveSpecification={"Enabled": True, "AttributeName": "expires_at"},
        )
        print("TTL enabled on 'expires_at'")
    except ClientError as exc:
        # Already enabled, or not supported by this DynamoDB Local version. Not fatal locally.
        print(f"TTL not changed ({exc.response['Error']['Code']})")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Create the bus_positions table locally."
    )
    parser.add_argument("--endpoint", default=DEFAULT_ENDPOINT)
    parser.add_argument("--table", default=os.environ.get("TABLE_NAME", DEFAULT_TABLE))
    args = parser.parse_args()

    client = make_client(args.endpoint)
    try:
        created = create_table(client, args.table)
    except EndpointConnectionError:
        raise SystemExit(
            f"Cannot reach DynamoDB Local at {args.endpoint}. "
            "Start it with: docker compose up -d dynamodb"
        )

    print(f"Table '{args.table}' {'created' if created else 'already exists'}")
    enable_ttl(client, args.table)
    print("Tables now:", ", ".join(client.list_tables()["TableNames"]))


if __name__ == "__main__":
    main()

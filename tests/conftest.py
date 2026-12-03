"""Shared test setup. Tests never touch the internet or a real AWS account."""

from pathlib import Path

import boto3
import pytest
from moto import mock_aws

FIXTURES = Path(__file__).parent / "fixtures"


@pytest.fixture(autouse=True)
def fake_aws_credentials(monkeypatch):
    # Fake keys for every test, so nothing can ever reach your real AWS account.
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "testing")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "testing")
    monkeypatch.setenv("AWS_SESSION_TOKEN", "testing")
    monkeypatch.setenv("AWS_DEFAULT_REGION", "eu-west-2")
    monkeypatch.delenv("DYNAMODB_ENDPOINT", raising=False)


@pytest.fixture
def sample_xml() -> bytes:
    """The real BODS sample saved by scripts/explore_bods.py --save."""
    return (FIXTURES / "sample_siri.xml").read_bytes()


@pytest.fixture
def bus_table():
    """A fake DynamoDB table (moto), created fresh for each test."""
    with mock_aws():
        boto3.client("dynamodb", region_name="eu-west-2").create_table(
            TableName="bus_positions",
            KeySchema=[{"AttributeName": "vehicle_id", "KeyType": "HASH"}],
            AttributeDefinitions=[
                {"AttributeName": "vehicle_id", "AttributeType": "S"}
            ],
            BillingMode="PAY_PER_REQUEST",
        )
        yield boto3.resource("dynamodb", region_name="eu-west-2").Table("bus_positions")

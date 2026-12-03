"""Download the live SIRI-VM feed from BODS, with a timeout and retries."""

import time

import httpx

FEED_URL = "https://data.bus-data.dft.gov.uk/api/v1/datafeed/"
MAX_ATTEMPTS = 3
RETRY_STATUS = {429, 500, 502, 503, 504}  # worth trying again


class FetchError(Exception):
    """A fetch failure with a safe message (never contains the API key)."""


def fetch_feed(client: httpx.Client, api_key: str, bbox: str, timeout: float) -> bytes:
    params = {"boundingBox": bbox, "api_key": api_key}
    last_error = "unknown"
    for attempt in range(1, MAX_ATTEMPTS + 1):
        try:
            response = client.get(FEED_URL, params=params, timeout=timeout)
        except httpx.TimeoutException:
            last_error = "timeout"
        except httpx.RequestError as exc:
            last_error = type(exc).__name__  # e.g. ConnectError, no URL or key
        else:
            if response.status_code == 200:
                return response.content
            if response.status_code not in RETRY_STATUS:
                # 401/403 = bad key, 400 = bad request: retrying will not help.
                raise FetchError(f"http_{response.status_code}")
            last_error = f"http_{response.status_code}"
        if attempt < MAX_ATTEMPTS:
            time.sleep(2 ** (attempt - 1))  # wait 1 s, then 2 s
    raise FetchError(last_error)

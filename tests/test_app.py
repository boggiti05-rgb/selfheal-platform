import pytest
from fastapi.testclient import TestClient

from app.main import create_app


@pytest.fixture
def client():
    return TestClient(create_app(chaos_enabled=True))


def test_quote(client):
    assert client.get("/quote?sku=keyboard&qty=2").json()["total_cents"] == 15800


@pytest.mark.parametrize(("qty", "total"), [(9, 71100), (10, 75050)])
def test_bulk_discount_starts_at_ten(client, qty, total):
    assert client.get(f"/quote?sku=keyboard&qty={qty}").json()["total_cents"] == total


@pytest.mark.parametrize(("query", "status"), [("sku=nope", 404), ("sku=webcam&qty=0", 422)])
def test_bad_requests(client, query, status):
    assert client.get(f"/quote?{query}").status_code == status


def test_error_fault_and_reset(client):
    client.post("/chaos/errors?rate=1")
    assert client.get("/quote?sku=webcam").status_code == 500
    assert client.get("/healthz").status_code == 200, "errors must not look like a dead process"
    client.post("/chaos/reset")
    assert client.get("/quote?sku=webcam").status_code == 200


def test_unready_fails_readiness_but_not_liveness(client):
    client.post("/chaos/unready?seconds=60")
    assert client.get("/readyz").status_code == 503
    assert client.get("/healthz").status_code == 200


def test_chaos_routes_do_not_exist_by_default(monkeypatch):
    monkeypatch.delenv("CHAOS_ENABLED", raising=False)
    client = TestClient(create_app())
    for fault in ("errors", "latency", "unready", "crash", "hang", "reset"):
        assert client.post(f"/chaos/{fault}").status_code == 404


def test_metrics_do_not_leak_raw_paths(client):
    client.get("/some/random/path-123")
    body = client.get("/metrics").text
    assert 'route="unmatched"' in body
    assert "path-123" not in body

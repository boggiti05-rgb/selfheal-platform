"""quote-api: a small stateless pricing service that can be broken on purpose.

It holds no state, so any replica can serve any request. That keeps the focus
on how the platform reacts when a replica fails.
"""

import asyncio
import os
import random
import time
from dataclasses import dataclass

from fastapi import FastAPI, HTTPException, Query, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, Histogram, generate_latest

REQUESTS = Counter("http_requests_total", "HTTP requests", ["method", "route", "status"])
LATENCY = Histogram(
    "http_request_duration_seconds",
    "Request latency in seconds",
    ["route"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5),
)
FAULT = Gauge("chaos_fault_active", "1 while a fault is being injected", ["fault"])

PRICES_CENTS = {"keyboard": 7900, "monitor": 24900, "webcam": 5900}
BULK_QTY, BULK_DISCOUNT_PCT = 10, 5


@dataclass
class Faults:
    """Faults live in process memory, so restarting the pod clears them."""

    error_rate: float = 0.0
    latency_seconds: float = 0.0
    unready_until: float = 0.0


def create_app(chaos_enabled: bool | None = None) -> FastAPI:
    if chaos_enabled is None:
        chaos_enabled = os.getenv("CHAOS_ENABLED", "false").lower() == "true"

    app = FastAPI(title="quote-api")
    faults = Faults()
    app.state.faults = faults

    @app.middleware("http")
    async def record_metrics(request: Request, call_next):
        start = time.perf_counter()
        status = 500
        try:
            response = await call_next(request)
            status = response.status_code
            return response
        finally:
            # Use the route template, never the raw path: raw paths would let
            # any client create unlimited time series.
            route = getattr(request.scope.get("route"), "path", "unmatched")
            REQUESTS.labels(request.method, route, str(status)).inc()
            LATENCY.labels(route).observe(time.perf_counter() - start)

    @app.get("/healthz")
    async def healthz():
        """Liveness: can this process still answer at all?"""
        return {"status": "ok"}

    @app.get("/readyz")
    async def readyz():
        """Readiness: should this replica receive traffic right now?"""
        if time.monotonic() < faults.unready_until:
            raise HTTPException(503, "not ready")
        return {"status": "ready"}

    @app.get("/metrics")
    async def metrics():
        FAULT.labels("errors").set(faults.error_rate > 0)
        FAULT.labels("latency").set(faults.latency_seconds > 0)
        FAULT.labels("unready").set(time.monotonic() < faults.unready_until)
        return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)

    @app.get("/quote")
    async def quote(sku: str, qty: int = Query(1, ge=1, le=1000)):
        if faults.latency_seconds:
            await asyncio.sleep(faults.latency_seconds)
        if random.random() < faults.error_rate:
            raise HTTPException(500, "injected failure")
        if sku not in PRICES_CENTS:
            raise HTTPException(404, "unknown sku")
        subtotal = PRICES_CENTS[sku] * qty
        discount = subtotal * BULK_DISCOUNT_PCT // 100 if qty >= BULK_QTY else 0
        return {"sku": sku, "qty": qty, "total_cents": subtotal - discount}

    if chaos_enabled:
        _add_chaos_routes(app, faults)
    return app


def _add_chaos_routes(app: FastAPI, faults: Faults) -> None:
    """Registered only when CHAOS_ENABLED=true; otherwise these routes are 404."""

    @app.post("/chaos/errors")
    async def errors(rate: float = Query(1.0, ge=0, le=1)):
        faults.error_rate = rate
        return {"error_rate": rate}

    @app.post("/chaos/latency")
    async def latency(seconds: float = Query(1.0, ge=0, le=30)):
        faults.latency_seconds = seconds
        return {"latency_seconds": seconds}

    @app.post("/chaos/unready")
    async def unready(seconds: float = Query(30, ge=0, le=600)):
        faults.unready_until = time.monotonic() + seconds
        return {"unready_seconds": seconds}

    # The two below fire after a short delay so the caller still gets a reply.
    @app.post("/chaos/crash")
    async def crash():
        asyncio.get_running_loop().call_later(0.2, os._exit, 1)
        return {"crash": "scheduled"}

    @app.post("/chaos/hang")
    async def hang():
        # A real hang: this blocks the event loop, so nothing is served,
        # including /healthz. It is not a flag that fakes a failing probe.
        asyncio.get_running_loop().call_later(0.2, time.sleep, 3600)
        return {"hang": "scheduled"}

    @app.post("/chaos/reset")
    async def reset():
        faults.error_rate = faults.latency_seconds = faults.unready_until = 0.0
        return {"reset": True}


app = create_app()

"""대시보드용 읽기 API (FastAPI).

모든 경로는 /api 아래 (ALB가 /api를 이 서비스로 보냄). k8s 확인용 /healthz, 지표 /metrics.
실행: uvicorn app.main:app --port 8000   (services/dashboard-api 에서)
API 문서: /api/docs
"""

from __future__ import annotations

import time
from decimal import Decimal
from typing import Literal

import boto3
from fastapi import FastAPI, HTTPException, Query, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from pydantic import BaseModel

from .config import Settings
from .repo import Repo

Connection = Literal["online", "stale", "offline"]

REQUESTS = Counter("dashboard_api_requests_total", "요청 수", ["route", "status"])
LATENCY = Histogram("dashboard_api_request_seconds", "요청 처리 시간", ["route"],
                    buckets=(.005, .01, .025, .05, .1, .25, .5, 1, 2.5))


# --- 응답 모델 (API 문서에 그대로 나옴) ---

class Sensor(BaseModel):
    sensor_id: str
    sensor_type: str
    unit: str
    value: float
    level: str                     # 지금 값의 판정 ok / warn / crit
    alert_level: str               # 현재 걸려 있는 알림 수준
    breach_count: int              # 연속으로 기준을 넘은 횟수
    last_ts: str                   # 측정 시각 (센서 기준, UTC)
    last_seen_ms: int              # 마지막 수신 시각 (서버 기준)
    seconds_since_seen: float
    connection: Connection         # online ≤ stale_after < stale ≤ offline_after < offline


class Summary(BaseModel):
    total: int
    online: int
    stale: int
    offline: int
    alerting: int                  # alert_level이 ok가 아닌 센서 수
    pipeline_down: bool            # 전체 offline → 개별 고장이 아니라 수집 경로 장애
    stale_after_seconds: int
    offline_after_seconds: int
    generated_at_ms: int


class SensorsResponse(BaseModel):
    summary: Summary
    sensors: list[Sensor]


class Point(BaseModel):
    ts_ms: int
    value: float


class Threshold(BaseModel):
    sensor_type: str
    unit: str
    warn_high: float | None = None
    crit_high: float | None = None
    warn_low: float | None = None
    crit_low: float | None = None
    consecutive_n: int
    dedup_seconds: int


class ReadingsResponse(BaseModel):
    sensor_id: str
    unit: str
    minutes: int
    threshold: Threshold | None
    points: list[Point]


class Series(BaseModel):
    sensor_id: str
    sensor_type: str
    unit: str
    points: list[Point]


class AllReadingsResponse(BaseModel):
    minutes: int
    from_ms: int                   # 그래프 x축 시작 (서버 시각 기준)
    to_ms: int                     # 그래프 x축 끝
    thresholds: list[Threshold]
    series: list[Series]


class Event(BaseModel):
    at_ms: int
    sensor_id: str
    sensor_type: str
    event: str                     # opened / escalated / resolved
    level: str
    prev_level: str | None = None
    value: float
    unit: str
    ts: str
    limit: float | None = None
    notified: bool | None = None   # 이상징후: 알림을 보냈는가 (중복 방지로 생략됐으면 false)
    subject: str | None = None     # 알림 이력: 제목


class EventsResponse(BaseModel):
    hours: int
    items: list[Event]


# --- 변환 ---

def _num(x) -> float | None:
    return float(x) if isinstance(x, (Decimal, int, float)) else None


def connection(seconds: float, s: Settings) -> Connection:
    if seconds <= s.stale_after_seconds:
        return "online"
    if seconds <= s.offline_after_seconds:
        return "stale"
    return "offline"


def to_threshold(t: dict) -> Threshold:
    return Threshold(
        sensor_type=t["sensor_type"], unit=t.get("unit", ""),
        warn_high=_num(t.get("warn_high")), crit_high=_num(t.get("crit_high")),
        warn_low=_num(t.get("warn_low")), crit_low=_num(t.get("crit_low")),
        consecutive_n=int(t.get("consecutive_n", 3)), dedup_seconds=int(t.get("dedup_seconds", 300)),
    )


def to_event(i: dict) -> Event:
    return Event(
        at_ms=int(i["at_ms"]), sensor_id=i["sensor_id"], sensor_type=i.get("sensor_type", ""),
        event=i["event"], level=i["level"], prev_level=i.get("prev_level"),
        value=float(i["value"]), unit=i.get("unit", ""), ts=i.get("ts", ""),
        limit=_num(i.get("limit")), notified=i.get("notified"), subject=i.get("subject"),
    )


# --- 앱 ---

def create_app(repo: Repo | None = None, settings: Settings | None = None, clock=time.time) -> FastAPI:
    settings = settings or Settings.from_env()
    repo = repo or Repo(boto3.resource("dynamodb"), settings)
    app = FastAPI(title="IoT dashboard-api", docs_url="/api/docs", openapi_url="/api/openapi.json")

    if settings.cors_origins:
        app.add_middleware(CORSMiddleware, allow_origins=list(settings.cors_origins), allow_methods=["GET"])

    @app.middleware("http")
    async def measure(request: Request, call_next):
        started = time.perf_counter()
        response = await call_next(request)
        route = request.scope.get("route")
        path = getattr(route, "path", "unmatched")     # /api/sensors/{sensor_id}/readings 처럼 템플릿으로 (라벨 폭증 방지)
        if path not in ("/metrics", "/healthz"):
            REQUESTS.labels(path, str(response.status_code)).inc()
            LATENCY.labels(path).observe(time.perf_counter() - started)
        return response

    def now_ms() -> int:
        return int(clock() * 1000)

    @app.get("/healthz", include_in_schema=False)
    def healthz():
        return {"status": "ok"}

    @app.get("/metrics", include_in_schema=False)
    def metrics():
        return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)

    @app.get("/api/sensors", response_model=SensorsResponse, summary="센서별 현재 상태 + 끊김 판정")
    def sensors():
        now = now_ms()
        out = []
        for s in sorted(repo.sensor_states(), key=lambda x: x["sensor_id"]):
            ago = max(0.0, (now - int(s["last_seen"])) / 1000)
            out.append(Sensor(
                sensor_id=s["sensor_id"], sensor_type=s.get("sensor_type", ""), unit=s.get("unit", ""),
                value=float(s["last_value"]), level=s.get("level", "ok"), alert_level=s.get("alert_level", "ok"),
                breach_count=int(s.get("breach_count", 0)), last_ts=s.get("last_ts", ""),
                last_seen_ms=int(s["last_seen"]), seconds_since_seen=round(ago, 1),
                connection=connection(ago, settings),
            ))
        counts = {c: sum(1 for x in out if x.connection == c) for c in ("online", "stale", "offline")}
        return SensorsResponse(
            summary=Summary(
                total=len(out), **counts,
                alerting=sum(1 for x in out if x.alert_level != "ok"),
                pipeline_down=bool(out) and counts["offline"] == len(out),
                stale_after_seconds=settings.stale_after_seconds,
                offline_after_seconds=settings.offline_after_seconds,
                generated_at_ms=now,
            ),
            sensors=out,
        )

    @app.get("/api/sensors/{sensor_id}/readings", response_model=ReadingsResponse, summary="최근 N분 측정값")
    def readings(sensor_id: str, minutes: int = Query(60, ge=1, le=60)):
        state = repo.sensor_state(sensor_id)
        if state is None:
            raise HTTPException(404, f"센서 없음: {sensor_id}")
        items = repo.readings_since(sensor_id, now_ms() - minutes * 60_000)
        th = next((t for t in repo.all_thresholds() if t["sensor_type"] == state.get("sensor_type")), None)
        return ReadingsResponse(
            sensor_id=sensor_id, unit=state.get("unit", ""), minutes=minutes,
            threshold=to_threshold(th) if th else None,
            points=[Point(ts_ms=int(i["ts_ms"]), value=float(i["value"])) for i in items],
        )

    @app.get("/api/readings", response_model=AllReadingsResponse, summary="모든 센서의 최근 N분 측정값 (대시보드 한 화면용)")
    def all_readings(minutes: int = Query(15, ge=1, le=60)):
        now = now_ms()
        from_ms = now - minutes * 60_000
        series = [
            Series(
                sensor_id=s["sensor_id"], sensor_type=s.get("sensor_type", ""), unit=s.get("unit", ""),
                points=[Point(ts_ms=int(i["ts_ms"]), value=float(i["value"]))
                        for i in repo.readings_since(s["sensor_id"], from_ms)],
            )
            for s in sorted(repo.sensor_states(), key=lambda x: x["sensor_id"])
        ]
        thresholds = [to_threshold(t) for t in sorted(repo.all_thresholds(), key=lambda t: t["sensor_type"])]
        return AllReadingsResponse(minutes=minutes, from_ms=from_ms, to_ms=now, thresholds=thresholds, series=series)

    @app.get("/api/anomalies", response_model=EventsResponse, summary="최근 N시간 이상징후 (발생 · 악화 · 복구)")
    def anomalies(hours: int = Query(24, ge=1, le=settings.max_hours)):
        now = now_ms()
        items = sorted(repo.anomalies_since(now - hours * 3_600_000, now), key=lambda i: int(i["at_ms"]), reverse=True)
        return EventsResponse(hours=hours, items=[to_event(i) for i in items])

    @app.get("/api/alerts", response_model=EventsResponse, summary="최근 N시간 보낸 알림")
    def alerts(hours: int = Query(24, ge=1, le=settings.max_hours)):
        now = now_ms()
        items = sorted(repo.alerts_since(now - hours * 3_600_000, now), key=lambda i: int(i["at_ms"]), reverse=True)
        return EventsResponse(hours=hours, items=[to_event(i) for i in items])

    @app.get("/api/thresholds", response_model=list[Threshold], summary="임계치")
    def thresholds():
        return [to_threshold(t) for t in sorted(repo.all_thresholds(), key=lambda t: t["sensor_type"])]

    return app


def __getattr__(name):
    # `uvicorn app.main:app`으로 띄울 때만 실제 AWS 연결을 만든다 (테스트에서 import해도 연결하지 않음)
    if name == "app":
        global app
        app = create_app()
        return app
    raise AttributeError(name)

import sys
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path

import boto3
import pytest
from fastapi.testclient import TestClient
from moto import mock_aws

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "local"))
import init_aws  # noqa: E402

from app.config import Settings  # noqa: E402
from app.main import create_app  # noqa: E402
from app.repo import Repo, utc_days_between  # noqa: E402

# 2026-11-16 00:30 UTC = KST 09:30. 24시간 범위가 UTC 11-15 · 11-16 두 날짜에 걸침
NOW_MS = int(datetime(2026, 11, 16, 0, 30, tzinfo=timezone.utc).timestamp() * 1000)


@pytest.fixture
def ddb(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", "ap-northeast-2")
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "test")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "test")
    monkeypatch.delenv("AWS_ENDPOINT_URL", raising=False)
    with mock_aws():
        init_aws.create_tables(boto3.client("dynamodb"))
        res = boto3.resource("dynamodb")
        init_aws.seed_thresholds(res.Table("iot_thresholds"))
        yield res


def put_state(ddb, sensor_id, seconds_ago, value="24.5", level="ok", alert="ok", breach=0):
    typ = sensor_id.split("-")[0]
    ddb.Table("iot_sensor_state").put_item(Item={
        "sensor_id": sensor_id, "sensor_type": typ, "unit": {"temp": "C", "humidity": "%", "power": "kW"}[typ],
        "last_value": Decimal(value), "level": level, "alert_level": alert, "breach_count": breach,
        "last_ts": "2026-11-16T00:29:59.000Z", "last_seen": NOW_MS - int(seconds_ago * 1000),
        "last_seq": 1, "last_msg_id": "x",
    })


def put_event(ddb, table, minutes_ago, sensor_id="temp-r01-01", event="opened", **extra):
    at = NOW_MS - minutes_ago * 60_000
    day = datetime.fromtimestamp(at / 1000, timezone.utc).strftime("%Y-%m-%d")
    ddb.Table(table).put_item(Item={
        "day": day, "sk": f"{at:013d}#{sensor_id}#1", "at_ms": at, "sensor_id": sensor_id, "sensor_type": "temp",
        "event": event, "level": "crit", "prev_level": "ok", "value": Decimal("35.2"), "unit": "C",
        "ts": "2026-11-16T00:00:00.000Z", "seq": 1, **extra,
    })


@pytest.fixture
def client(ddb):
    settings = Settings(cors_origins=("http://localhost:5173",))
    return TestClient(create_app(Repo(ddb, settings), settings, clock=lambda: NOW_MS / 1000))


def test_utc_days_between_crosses_midnight():
    assert utc_days_between(NOW_MS - 24 * 3_600_000, NOW_MS) == ["2026-11-15", "2026-11-16"]


def test_sensors_connection_and_summary(ddb, client):
    put_state(ddb, "temp-r01-01", 3, value="35.2", level="crit", alert="crit", breach=5)
    put_state(ddb, "humidity-r01-01", 30)        # stale
    put_state(ddb, "power-r01-01", 120)          # offline
    r = client.get("/api/sensors").json()
    by = {s["sensor_id"]: s for s in r["sensors"]}
    assert by["temp-r01-01"]["connection"] == "online" and by["temp-r01-01"]["value"] == 35.2
    assert by["humidity-r01-01"]["connection"] == "stale"
    assert by["power-r01-01"]["connection"] == "offline"
    s = r["summary"]
    assert (s["total"], s["online"], s["stale"], s["offline"], s["alerting"]) == (3, 1, 1, 1, 1)
    assert s["pipeline_down"] is False


def test_pipeline_down_when_all_offline(ddb, client):
    for sid in ["temp-r01-01", "humidity-r01-01"]:
        put_state(ddb, sid, 300)
    assert client.get("/api/sensors").json()["summary"]["pipeline_down"] is True


def test_no_sensors_is_not_pipeline_down(client):
    assert client.get("/api/sensors").json()["summary"]["pipeline_down"] is False


def test_readings_window_and_threshold(ddb, client):
    put_state(ddb, "temp-r01-01", 1)
    t = ddb.Table("iot_sensor_readings")
    for i, minutes_ago in enumerate([90, 50, 10, 1]):          # 90분 전은 60분 범위 밖 (TTL 지연으로 남아 있는 경우)
        ts = NOW_MS - minutes_ago * 60_000
        t.put_item(Item={"sensor_id": "temp-r01-01", "sk": f"{ts:013d}#{i}", "ts_ms": ts, "value": Decimal("24.0") + i})
    r = client.get("/api/sensors/temp-r01-01/readings").json()
    assert [p["value"] for p in r["points"]] == [25.0, 26.0, 27.0]
    assert r["threshold"]["warn_high"] == 30 and r["threshold"]["crit_high"] == 33
    r = client.get("/api/sensors/temp-r01-01/readings?minutes=5").json()
    assert [p["value"] for p in r["points"]] == [27.0]


def test_all_readings_in_one_request(ddb, client):
    put_state(ddb, "temp-r01-01", 1)
    put_state(ddb, "humidity-r01-01", 1)
    t = ddb.Table("iot_sensor_readings")
    for sid, minutes_ago, v in [("temp-r01-01", 20, "24"), ("temp-r01-01", 2, "25"), ("humidity-r01-01", 1, "50")]:
        ts = NOW_MS - minutes_ago * 60_000
        t.put_item(Item={"sensor_id": sid, "sk": f"{ts:013d}#1", "ts_ms": ts, "value": Decimal(v)})
    r = client.get("/api/readings?minutes=15").json()
    assert r["minutes"] == 15 and r["to_ms"] == NOW_MS and r["from_ms"] == NOW_MS - 15 * 60_000
    by = {s["sensor_id"]: s for s in r["series"]}
    assert [p["value"] for p in by["temp-r01-01"]["points"]] == [25.0]          # 20분 전은 범위 밖
    assert [p["value"] for p in by["humidity-r01-01"]["points"]] == [50.0]
    assert by["humidity-r01-01"]["unit"] == "%"
    assert {th["sensor_type"] for th in r["thresholds"]} == {"temp", "humidity", "power"}
    assert client.get("/api/readings?minutes=0").status_code == 422


def test_readings_errors(ddb, client):
    assert client.get("/api/sensors/temp-r09-01/readings").status_code == 404
    put_state(ddb, "temp-r01-01", 1)
    assert client.get("/api/sensors/temp-r01-01/readings?minutes=61").status_code == 422


def test_anomalies_across_utc_days_newest_first(ddb, client):
    put_event(ddb, "iot_anomalies", 20 * 60, event="opened", notified=True)      # 20시간 전 = UTC 11-15
    put_event(ddb, "iot_anomalies", 10, event="resolved", notified=True)         # 10분 전 = UTC 11-16
    put_event(ddb, "iot_anomalies", 30 * 60, event="opened", notified=True)      # 30시간 전 → 범위 밖
    r = client.get("/api/anomalies").json()
    assert [e["event"] for e in r["items"]] == ["resolved", "opened"]
    assert r["items"][0]["value"] == 35.2 and r["items"][0]["notified"] is True
    assert len(client.get("/api/anomalies?hours=48").json()["items"]) == 3


def test_alerts(ddb, client):
    put_event(ddb, "iot_alert_history", 5, subject="[IoT CRIT] temp-r01-01 35.2C", sns_message_id="m-1")
    r = client.get("/api/alerts?hours=1").json()
    assert r["hours"] == 1 and r["items"][0]["subject"].startswith("[IoT CRIT]")


def test_thresholds(client):
    r = client.get("/api/thresholds").json()
    assert [t["sensor_type"] for t in r] == ["humidity", "power", "temp"]
    hum = r[0]
    assert (hum["warn_low"], hum["crit_low"], hum["warn_high"], hum["crit_high"]) == (30, 20, 70, 78)


def test_health_metrics_cors(client):
    assert client.get("/healthz").json() == {"status": "ok"}
    client.get("/api/thresholds")
    body = client.get("/metrics").text
    assert 'dashboard_api_requests_total{route="/api/thresholds",status="200"}' in body
    r = client.get("/api/thresholds", headers={"Origin": "http://localhost:5173"})
    assert r.headers.get("access-control-allow-origin") == "http://localhost:5173"
    assert client.get("/api/docs").status_code == 200

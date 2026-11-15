"""DynamoDB 읽기 전용 접근. dashboard-api는 아무것도 쓰지 않는다."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

from boto3.dynamodb.conditions import Key

from .config import Settings


def _scan_all(table) -> list[dict]:
    items, kwargs = [], {}
    while True:
        page = table.scan(**kwargs)
        items += page.get("Items", [])
        if "LastEvaluatedKey" not in page:
            return items
        kwargs["ExclusiveStartKey"] = page["LastEvaluatedKey"]


def _query_all(table, **kwargs) -> list[dict]:
    items = []
    while True:
        page = table.query(**kwargs)
        items += page.get("Items", [])
        if "LastEvaluatedKey" not in page:
            return items
        kwargs["ExclusiveStartKey"] = page["LastEvaluatedKey"]


def utc_days_between(from_ms: int, to_ms: int) -> list[str]:
    """두 시각 사이에 걸친 UTC 날짜 파티션들 (예: KST 오늘 = UTC 어제+오늘)."""
    d = datetime.fromtimestamp(from_ms / 1000, timezone.utc).date()
    end = datetime.fromtimestamp(to_ms / 1000, timezone.utc).date()
    days = []
    while d <= end:
        days.append(d.strftime("%Y-%m-%d"))
        d += timedelta(days=1)
    return days


class Repo:
    def __init__(self, dynamodb, settings: Settings):
        t = settings.table
        self.state = dynamodb.Table(t("sensor_state"))
        self.readings = dynamodb.Table(t("sensor_readings"))
        self.anomalies = dynamodb.Table(t("anomalies"))
        self.history = dynamodb.Table(t("alert_history"))
        self.thresholds = dynamodb.Table(t("thresholds"))

    def sensor_states(self) -> list[dict]:
        return _scan_all(self.state)                 # 센서 수십 개 규모라 Scan으로 충분

    def sensor_state(self, sensor_id: str) -> dict | None:
        return self.state.get_item(Key={"sensor_id": sensor_id}).get("Item")

    def readings_since(self, sensor_id: str, from_ms: int) -> list[dict]:
        # 정렬 키 sk = "<ts_ms 13자리>#<seq>" → 문자열 비교로 시간 범위 조회
        items = _query_all(
            self.readings,
            KeyConditionExpression=Key("sensor_id").eq(sensor_id) & Key("sk").gte(f"{from_ms:013d}"),
        )
        # TTL 삭제는 최대 수일 늦을 수 있어 시각 조건으로 한 번 더 거른다 (sk 조건이 이미 걸러 주지만 명시)
        return [i for i in items if int(i["ts_ms"]) >= from_ms]

    def _events_since(self, table, from_ms: int, to_ms: int) -> list[dict]:
        out = []
        for day in utc_days_between(from_ms, to_ms):
            out += _query_all(table, KeyConditionExpression=Key("day").eq(day) & Key("sk").gte(f"{from_ms:013d}"))
        return [i for i in out if int(i["at_ms"]) >= from_ms]

    def anomalies_since(self, from_ms: int, to_ms: int) -> list[dict]:
        return self._events_since(self.anomalies, from_ms, to_ms)

    def alerts_since(self, from_ms: int, to_ms: int) -> list[dict]:
        return self._events_since(self.history, from_ms, to_ms)

    def all_thresholds(self) -> list[dict]:
        return _scan_all(self.thresholds)

"""DynamoDB 접근. 동시성 · 순서 · 중복은 모두 조건부 쓰기로 처리한다 (worker는 상태를 갖지 않음)."""

from __future__ import annotations

from dataclasses import dataclass
from decimal import Decimal

from botocore.exceptions import ClientError

from .thresholds import OK

READINGS_TTL_SECONDS = 3600


def _conditional_failed(e: ClientError) -> bool:
    return e.response.get("Error", {}).get("Code") == "ConditionalCheckFailedException"


@dataclass(frozen=True)
class StateResult:
    state: dict
    applied: bool          # 이번 메시지로 상태가 갱신됐는가
    redelivered: bool      # 같은 msg_id가 이미 반영된 상태 (SQS 재전달 또는 duplicate)


def sort_key(at_ms: int, sensor_id: str, seq: int) -> str:
    """시각순 정렬 + 같은 ms에 여러 건이어도 겹치지 않게 sensor_id · seq를 붙인다."""
    return f"{at_ms:013d}#{sensor_id}#{seq}"


class Store:
    def __init__(self, dynamodb, settings):
        t = settings.table
        self.thresholds = dynamodb.Table(t("thresholds"))
        self.state = dynamodb.Table(t("sensor_state"))
        self.readings = dynamodb.Table(t("sensor_readings"))
        self.anomalies = dynamodb.Table(t("anomalies"))
        self.dedup = dynamodb.Table(t("alert_dedup"))
        self.history = dynamodb.Table(t("alert_history"))

    # --- 이력: 항상 저장 ---
    # 정렬 키 = <측정 시각 ms 13자리>#<seq>: 시각순 정렬 + 같은 ms에 여러 건(burst)이어도 겹치지 않음.
    # duplicate(같은 seq)는 같은 키라 덮어써져 한 줄. 시간 범위 조회는 문자열 비교로 가능 (sk >= "<from_ms 13자리>")
    def put_reading(self, msg: dict, ts_ms: int) -> None:
        self.readings.put_item(Item={
            "sensor_id": msg["sensor_id"],
            "sk": f"{ts_ms:013d}#{msg['seq']}",
            "ts_ms": ts_ms,
            "value": msg["value"],
            "seq": msg["seq"],
            "msg_id": msg["msg_id"],
            "received_at": msg["received_at"],
            "expires_at": msg["received_at"] // 1000 + READINGS_TTL_SECONDS,
        })

    # --- 상태: seq가 더 클 때만 갱신 ---
    def update_state(self, msg: dict, level: str) -> StateResult:
        values = {
            ":seq": msg["seq"], ":mid": msg["msg_id"], ":v": msg["value"], ":ts": msg["ts"],
            ":seen": msg["received_at"], ":lvl": level, ":type": msg["type"], ":unit": msg["unit"],
            ":ok": OK,
        }
        sets = ("last_seq = :seq, last_msg_id = :mid, last_value = :v, last_ts = :ts, last_seen = :seen, "
                "#lvl = :lvl, sensor_type = :type, #unit = :unit, alert_level = if_not_exists(alert_level, :ok)")
        if level == OK:
            expr = f"SET {sets}, breach_count = :zero"
            values[":zero"] = 0
        else:
            expr = f"SET {sets} ADD breach_count :one"
            values[":one"] = 1
        try:
            out = self.state.update_item(
                Key={"sensor_id": msg["sensor_id"]},
                UpdateExpression=expr,
                ConditionExpression="attribute_not_exists(sensor_id) OR last_seq < :seq",
                ExpressionAttributeNames={"#lvl": "level", "#unit": "unit"},  # DynamoDB 예약어
                ExpressionAttributeValues=values,
                ReturnValues="ALL_NEW",
            )
            return StateResult(out["Attributes"], applied=True, redelivered=False)
        except ClientError as e:
            if not _conditional_failed(e):
                raise
        stored = self.state.get_item(Key={"sensor_id": msg["sensor_id"]}, ConsistentRead=True).get("Item", {})
        return StateResult(stored, applied=False, redelivered=stored.get("last_msg_id") == msg["msg_id"])

    def set_alert_level(self, sensor_id: str, old: str, new: str) -> bool:
        """알림 수준 전환. 동시에 여러 worker가 시도해도 한 곳만 성공."""
        try:
            self.state.update_item(
                Key={"sensor_id": sensor_id},
                UpdateExpression="SET alert_level = :new",
                ConditionExpression="alert_level = :old",
                ExpressionAttributeValues={":new": new, ":old": old},
            )
            return True
        except ClientError as e:
            if _conditional_failed(e):
                return False
            raise

    # --- 알림 중복 방지: 키가 없거나 만료됐을 때만 성공 ---
    def acquire_dedup(self, key: str, now_s: int, ttl_s: int) -> bool:
        try:
            self.dedup.put_item(
                Item={"alert_key": key, "expires_at": now_s + ttl_s},
                ConditionExpression="attribute_not_exists(alert_key) OR expires_at < :now",
                ExpressionAttributeValues={":now": now_s},
            )
            return True
        except ClientError as e:
            if _conditional_failed(e):
                return False
            raise

    def release_dedup(self, key: str) -> None:
        """SNS 발행이 실패하면 키를 지워 재전달 때 다시 보낼 수 있게 한다."""
        self.dedup.delete_item(Key={"alert_key": key})

    def put_anomaly(self, day: str, at_ms: int, item: dict) -> None:
        self.anomalies.put_item(Item={"day": day, "sk": sort_key(at_ms, item["sensor_id"], item["seq"]), "at_ms": at_ms, **item})

    def put_alert_history(self, day: str, at_ms: int, item: dict) -> None:
        self.history.put_item(Item={"day": day, "sk": sort_key(at_ms, item["sensor_id"], item["seq"]), "at_ms": at_ms, **item})


def as_decimal(x) -> Decimal:
    return x if isinstance(x, Decimal) else Decimal(str(x))

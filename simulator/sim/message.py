"""메시지 생성과 seq (sensor-worker와의 계약: iot-app/schema/telemetry.v1.json).

received_at은 IoT Rule(로컬에서는 브리지)이 붙이므로 센서는 보내지 않는다.
"""

from __future__ import annotations

import json
import threading
import time
import uuid
from datetime import datetime, timezone

SCHEMA_VERSION = 1


def utc_now_iso() -> str:
    """UTC ISO8601, 밀리초까지 (예: 2026-11-19T05:12:30.123Z)."""
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


class SeqCounter:
    """센서별 seq.

    부팅 시각(epoch ms)에서 시작해 1씩 증가한다. 재시작해도 이전 실행보다 큰 값에서
    시작하므로 worker의 'seq가 저장값보다 클 때만 갱신' 조건과 충돌하지 않는다.
    (전제: 한 실행에서 보내는 건수가 재시작까지 걸린 밀리초보다 적음)
    """

    def __init__(self, start: int | None = None):
        self._start = start if start is not None else int(time.time() * 1000)
        self._next: dict[str, int] = {}
        self._lock = threading.Lock()

    @property
    def start(self) -> int:
        return self._start

    def next(self, sensor_id: str) -> int:
        with self._lock:
            value = self._next.get(sensor_id, self._start)
            self._next[sensor_id] = value + 1
            return value


def build(sensor_id: str, sensor_type: str, value: float, unit: str, seq: int, ts: str | None = None) -> dict:
    return {
        "v": SCHEMA_VERSION,
        "msg_id": str(uuid.uuid4()),
        "sensor_id": sensor_id,
        "type": sensor_type,
        "value": value,
        "unit": unit,
        "ts": ts or utc_now_iso(),
        "seq": seq,
    }


def encode(message: dict) -> bytes:
    return json.dumps(message, ensure_ascii=False, separators=(",", ":")).encode("utf-8")

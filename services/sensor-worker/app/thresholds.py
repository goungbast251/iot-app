"""임계치 판정. iot_thresholds를 읽어 메모리에 두고 주기적으로 다시 읽는다."""

from __future__ import annotations

import logging
import threading
import time
from dataclasses import dataclass
from decimal import Decimal

log = logging.getLogger(__name__)

OK, WARN, CRIT = "ok", "warn", "crit"
SEVERITY = {OK: 0, WARN: 1, CRIT: 2}


@dataclass(frozen=True)
class Threshold:
    sensor_type: str
    unit: str
    consecutive_n: int
    dedup_seconds: int
    warn_high: Decimal | None = None
    crit_high: Decimal | None = None
    warn_low: Decimal | None = None
    crit_low: Decimal | None = None

    @classmethod
    def from_item(cls, item: dict) -> "Threshold":
        return cls(
            sensor_type=item["sensor_type"],
            unit=item.get("unit", ""),
            consecutive_n=int(item.get("consecutive_n", 3)),
            dedup_seconds=int(item.get("dedup_seconds", 300)),
            warn_high=item.get("warn_high"),
            crit_high=item.get("crit_high"),
            warn_low=item.get("warn_low"),
            crit_low=item.get("crit_low"),
        )

    def level(self, value: Decimal) -> str:
        if (self.crit_high is not None and value >= self.crit_high) or \
           (self.crit_low is not None and value <= self.crit_low):
            return CRIT
        if (self.warn_high is not None and value >= self.warn_high) or \
           (self.warn_low is not None and value <= self.warn_low):
            return WARN
        return OK

    def limit_for(self, level: str, value: Decimal) -> Decimal | None:
        """알림 문구용: 이 값이 넘은 기준값."""
        if level == CRIT:
            return self.crit_high if self.crit_high is not None and value >= self.crit_high else self.crit_low
        if level == WARN:
            return self.warn_high if self.warn_high is not None and value >= self.warn_high else self.warn_low
        return None


class ThresholdCache:
    def __init__(self, table, refresh_seconds: float = 60, clock=time.monotonic):
        self.table = table
        self.refresh_seconds = refresh_seconds
        self.clock = clock
        self._items: dict[str, Threshold] = {}
        self._loaded_at: float | None = None
        self._lock = threading.Lock()

    def _load(self) -> None:
        items, kwargs = [], {}
        while True:
            page = self.table.scan(**kwargs)
            items += page.get("Items", [])
            if "LastEvaluatedKey" not in page:
                break
            kwargs["ExclusiveStartKey"] = page["LastEvaluatedKey"]
        self._items = {i["sensor_type"]: Threshold.from_item(i) for i in items}
        self._loaded_at = self.clock()
        log.info("임계치 %d개 로드: %s", len(self._items), ", ".join(sorted(self._items)))

    def get(self, sensor_type: str) -> Threshold | None:
        with self._lock:
            stale = self._loaded_at is None or self.clock() - self._loaded_at >= self.refresh_seconds
            if stale:
                try:
                    self._load()
                except Exception:
                    if self._loaded_at is None:
                        raise                       # 처음 로드 실패는 처리 실패로 (재전달)
                    log.exception("임계치 다시 읽기 실패, 이전 값 사용")
                    self._loaded_at = self.clock()
            return self._items.get(sensor_type)

"""메시지 하나 처리.

① 스키마 검증 → ② 이력 저장 → ③ 수준 판정 → ④ 상태 갱신(seq 조건)
→ ⑤ 알림 수준 전환 판단 → ⑥ 중복 방지 · SNS · 이상징후 · 알림 이력

반환값: 처리 결과 문자열 (메시지를 지워도 됨)
예외:   일시적 실패 (메시지를 지우지 않음 → SQS 재전달 → 3번 실패 시 DLQ)
"""

from __future__ import annotations

import json
import logging
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path

from jsonschema import Draft202012Validator

from . import metrics
from .notifier import Alert, Notifier
from .store import Store
from .thresholds import CRIT, OK, SEVERITY, WARN, ThresholdCache

log = logging.getLogger(__name__)

PROCESSED, STALE, DUPLICATE, INVALID = "processed", "stale", "duplicate", "invalid"


@dataclass(frozen=True)
class Transition:
    event: str          # opened / escalated / resolved
    old: str
    new: str


def decide(level: str, breach_count: int, alert_level: str, n: int) -> Transition | None:
    """알림 수준을 바꿀지 결정 (순수 함수).

    - 연속 n회 이상 넘었고 지금 알림이 없으면 opened
    - 더 심해지면(warn→crit) escalated. 덜해지는 건(crit→warn) 알리지 않음 (깜빡임 방지)
    - 정상으로 돌아오면 resolved
    """
    if level != OK and breach_count >= n:
        if alert_level == OK:
            return Transition("opened", OK, level)
        if SEVERITY[level] > SEVERITY[alert_level]:
            return Transition("escalated", alert_level, level)
        return None
    if level == OK and alert_level != OK:
        return Transition("resolved", alert_level, OK)
    return None


def load_validator(path: Path) -> Draft202012Validator:
    return Draft202012Validator(json.loads(path.read_text(encoding="utf-8")))


def ts_to_ms(ts: str) -> int:
    return int(datetime.fromisoformat(ts.replace("Z", "+00:00")).timestamp() * 1000)


def utc_day(ms: int) -> str:
    return datetime.fromtimestamp(ms / 1000, timezone.utc).strftime("%Y-%m-%d")


class Processor:
    def __init__(self, store: Store, thresholds: ThresholdCache, notifier: Notifier,
                 validator: Draft202012Validator, clock=time.time):
        self.store = store
        self.thresholds = thresholds
        self.notifier = notifier
        self.validator = validator
        self.clock = clock

    # --- ① 검증 ---
    def _parse(self, body: str) -> tuple[dict | None, str | None]:
        try:
            msg = json.loads(body, parse_float=Decimal)
        except ValueError:
            return None, "json"
        if not isinstance(msg, dict):
            return None, "json"
        errors = sorted(self.validator.iter_errors(msg), key=lambda e: e.path)
        if errors:
            return msg, errors[0].validator          # required / const / type / maximum / pattern ...
        return msg, None

    def process(self, body: str) -> str:
        started = time.perf_counter()
        msg, reason = self._parse(body)
        if reason:
            metrics.INVALID.labels(reason).inc()
            metrics.MESSAGES.labels(INVALID).inc()
            log.warning("스키마 위반(%s), 버림: %s", reason, body[:300])
            return INVALID

        now_ms = int(self.clock() * 1000)
        msg.setdefault("received_at", now_ms)        # IoT Rule을 거치지 않은 경우 대비
        ts_ms = ts_to_ms(msg["ts"])

        # ② 이력 (늦은 · 중복 메시지도 저장)
        self.store.put_reading(msg, ts_ms)

        # ③ 판정
        th = self.thresholds.get(msg["type"])
        if th is None:
            log.warning("%s 타입 임계치 없음 → 정상으로 처리", msg["type"])
        level = th.level(msg["value"]) if th else OK

        # ④ 상태
        res = self.store.update_state(msg, level)
        if not res.applied and not res.redelivered:
            metrics.MESSAGES.labels(STALE).inc()
            log.debug("늦은 메시지 %s seq=%s (저장된 seq=%s)", msg["sensor_id"], msg["seq"], res.state.get("last_seq"))
            return STALE

        # ⑤ · ⑥ (재전달이면 저장된 상태로 다시 판단 → 이전 시도가 알림 전에 죽었어도 복구)
        if th is not None:
            st = res.state
            t = decide(st.get("level", OK), int(st.get("breach_count", 0)), st.get("alert_level", OK), th.consecutive_n)
            if t:
                self._apply(t, msg, th, now_ms)

        result = PROCESSED if res.applied else DUPLICATE
        metrics.MESSAGES.labels(result).inc()
        metrics.PROCESS_SECONDS.observe(time.perf_counter() - started)
        metrics.END_TO_END_SECONDS.observe(max(0.0, now_ms / 1000 - ts_ms / 1000))
        return result

    def _apply(self, t: Transition, msg: dict, th, now_ms: int) -> None:
        alert = Alert(
            event=t.event, level=t.new, prev_level=t.old,
            sensor_id=msg["sensor_id"], sensor_type=msg["type"], unit=msg["unit"],
            value=msg["value"], limit=th.limit_for(t.new, msg["value"]) if t.new != OK else None,
            consecutive_n=th.consecutive_n, ts=msg["ts"],
        )
        key = f"{msg['sensor_id']}#{'resolved' if t.event == 'resolved' else t.new}"
        notified = self.store.acquire_dedup(key, now_ms // 1000, th.dedup_seconds)
        sns_id = None
        if notified:
            try:
                sns_id = self.notifier.publish(alert)
            except Exception:
                self.store.release_dedup(key)       # 재전달 때 다시 보낼 수 있게
                raise

        won = self.store.set_alert_level(msg["sensor_id"], t.old, t.new)
        day = utc_day(now_ms)
        base = {"sensor_id": msg["sensor_id"], "sensor_type": msg["type"], "value": msg["value"],
                "unit": msg["unit"], "ts": msg["ts"], "seq": msg["seq"]}
        if won:
            self.store.put_anomaly(day, now_ms, {**base, "event": t.event, "level": t.new, "prev_level": t.old,
                                                 "limit": alert.limit, "notified": notified})
        if sns_id:
            self.store.put_alert_history(day, now_ms, {**base, "event": t.event, "level": t.new,
                                                       "sns_message_id": sns_id, "subject": alert.subject()})
        metrics.ALERTS.labels(t.event, t.new, str(notified).lower()).inc()
        log.info("%s %s %s→%s 값=%s 알림=%s", t.event, msg["sensor_id"], t.old, t.new, msg["value"],
                 "보냄" if sns_id else "중복 방지로 생략")


__all__ = ["Processor", "decide", "Transition", "PROCESSED", "STALE", "DUPLICATE", "INVALID", "CRIT", "WARN"]

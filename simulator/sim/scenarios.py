"""시나리오: 한 주기에 센서 하나가 보낼 페이로드 목록을 만든다.

시나리오는 사람이 직접 고른다 (기본값은 normal).
drop/resume은 시나리오가 아니라 별도 플래그다 (값 생성은 멈추고 발행만 안 함).
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field

from . import message
from .message import SeqCounter
from .sensors import SensorModel

NORMAL = "normal"
SPIKE = "spike"
SUSTAINED = "sustained"
DRIFT = "drift"
INVALID = "invalid"
DUPLICATE = "duplicate"
OUT_OF_ORDER = "out_of_order"
BURST = "burst"

SCENARIOS = (NORMAL, SPIKE, SUSTAINED, DRIFT, INVALID, DUPLICATE, OUT_OF_ORDER, BURST)

DESCRIPTIONS = {
    NORMAL: "정상 범위",
    SPIKE: "1회만 임계 초과, 이후 자동으로 normal",
    SUSTAINED: "계속 임계 초과",
    DRIFT: "매 주기 조금씩 상승",
    INVALID: "잘못된 메시지 (필드 누락, 타입 오류, ID 불일치, JSON 아님)",
    DUPLICATE: "같은 메시지(같은 seq)를 2번 발행",
    OUT_OF_ORDER: "2건씩 묶어 순서를 뒤집어 발행",
    BURST: "한 주기에 burst_per_tick건 발행",
}


@dataclass
class SensorRuntime:
    """센서 하나의 실행 상태."""

    sensor: SensorModel
    topic: str
    scenario: str = NORMAL
    dropped: bool = False
    _held: bytes | None = field(default=None, repr=False)   # out_of_order용 보류 메시지
    _invalid_idx: int = field(default=0, repr=False)

    def set_scenario(self, name: str) -> None:
        if name not in SCENARIOS:
            raise ValueError(f"알 수 없는 시나리오: {name}")
        if self.scenario == DRIFT and name != DRIFT:
            self.sensor.recover()
        self._held = None
        self.scenario = name


def _valid(rt: SensorRuntime, seqs: SeqCounter, value: float) -> dict:
    s = rt.sensor
    return message.build(s.sensor_id, s.sensor_type, value, s.model.unit, seqs.next(s.sensor_id))


def _invalid_payload(rt: SensorRuntime, seqs: SeqCounter) -> bytes:
    """잘못된 메시지를 종류별로 돌아가며 만든다."""
    base = _valid(rt, seqs, rt.sensor.next_normal())
    kind = rt._invalid_idx % 5
    rt._invalid_idx += 1
    if kind == 0:                       # 필수 필드 누락
        base.pop("value")
    elif kind == 1:                     # 값 타입 오류
        base["value"] = "not-a-number"
    elif kind == 2:                     # 토픽과 본문의 sensor_id 불일치
        base["sensor_id"] = "unknown-sensor"
    elif kind == 3:                     # ts 형식 오류
        base["ts"] = "yesterday"
    else:                               # JSON이 아님
        return b"this is not json"
    return message.encode(base)


def produce(rt: SensorRuntime, seqs: SeqCounter, burst_per_tick: int) -> list[bytes]:
    """한 주기 동안 이 센서가 발행할 페이로드들. dropped면 빈 목록."""
    if rt.dropped:
        return []

    s = rt.sensor
    sc = rt.scenario

    if sc == NORMAL:
        return [message.encode(_valid(rt, seqs, s.next_normal()))]

    if sc == SPIKE:
        rt.set_scenario(NORMAL)         # 1회성
        return [message.encode(_valid(rt, seqs, s.anomaly_value()))]

    if sc == SUSTAINED:
        return [message.encode(_valid(rt, seqs, s.anomaly_value()))]

    if sc == DRIFT:
        return [message.encode(_valid(rt, seqs, s.next_drift()))]

    if sc == INVALID:
        return [_invalid_payload(rt, seqs)]

    if sc == DUPLICATE:
        payload = message.encode(_valid(rt, seqs, s.next_normal()))
        return [payload, payload]

    if sc == OUT_OF_ORDER:
        payload = message.encode(_valid(rt, seqs, s.next_normal()))
        if rt._held is None:            # 이번 건은 보류, 다음 주기에 뒤집어서 보냄
            rt._held = payload
            return []
        earlier, rt._held = rt._held, None
        return [payload, earlier]       # 늦게 만든 것(큰 seq)이 먼저 나감

    if sc == BURST:
        return [message.encode(_valid(rt, seqs, s.next_normal())) for _ in range(burst_per_tick)]

    raise ValueError(f"알 수 없는 시나리오: {sc}")


def decode_for_display(payload: bytes) -> object:
    """로그 · stdout 표시용. JSON이 아니면 문자열 그대로."""
    try:
        return json.loads(payload)
    except (ValueError, UnicodeDecodeError):
        return payload.decode("utf-8", errors="replace")

"""시뮬레이터 본체: 센서 상태를 들고 주기마다 발행한다. 콘솔 스레드와 상태를 공유하므로 lock으로 보호."""

from __future__ import annotations

import logging
import random
import threading
import time

from . import scenarios
from .config import SimConfig
from .message import SeqCounter
from .publishers import Publisher
from .scenarios import SensorRuntime
from .sensors import SensorModel

log = logging.getLogger(__name__)

ALL = "all"


class Simulator:
    def __init__(self, cfg: SimConfig, publisher: Publisher, *, seed: int | None = None,
                 seqs: SeqCounter | None = None):
        self.cfg = cfg
        self.publisher = publisher
        self.seqs = seqs or SeqCounter()
        self.stop_event = threading.Event()
        self._lock = threading.Lock()
        self.sent = 0

        rng = random.Random(seed)
        self.runtimes: dict[str, SensorRuntime] = {}
        for spec in cfg.sensors:
            model = SensorModel(spec.id, spec.type, cfg.types[spec.type], random.Random(rng.random()))
            self.runtimes[spec.id] = SensorRuntime(sensor=model, topic=cfg.topic_for(spec.id))
        for sid, name in cfg.initial_scenarios.items():
            self.runtimes[sid].set_scenario(name)

    # --- 제어 (콘솔에서 호출) ---
    def _targets(self, target: str) -> list[SensorRuntime]:
        if target == ALL:
            return list(self.runtimes.values())
        if target not in self.runtimes:
            raise KeyError(f"없는 센서: {target}")
        return [self.runtimes[target]]

    def set_scenario(self, target: str, name: str) -> list[str]:
        with self._lock:
            rts = self._targets(target)
            for rt in rts:
                rt.set_scenario(name)
            return [rt.sensor.sensor_id for rt in rts]

    def set_dropped(self, target: str, dropped: bool) -> list[str]:
        with self._lock:
            rts = self._targets(target)
            for rt in rts:
                rt.dropped = dropped
            return [rt.sensor.sensor_id for rt in rts]

    def status(self) -> list[tuple[str, str, bool]]:
        with self._lock:
            return [(sid, rt.scenario, rt.dropped) for sid, rt in self.runtimes.items()]

    # --- 실행 ---
    def tick(self) -> int:
        """모든 센서를 한 번씩 돌린다. 발행한 건수를 돌려준다."""
        with self._lock:
            batch = [
                (rt.topic, payload)
                for rt in self.runtimes.values()
                for payload in scenarios.produce(rt, self.seqs, self.cfg.burst_per_tick)
            ]
        for topic, payload in batch:        # 발행은 lock 밖에서 (네트워크 지연이 콘솔을 막지 않게)
            self.publisher.publish(topic, payload)
        self.sent += len(batch)
        return len(batch)

    def run(self, duration: float | None = None) -> None:
        log.info("시작: 센서 %d개, 주기 %.1f초, seq 시작값 %d",
                 len(self.runtimes), self.cfg.interval_seconds, self.seqs.start)
        deadline = time.monotonic() + duration if duration else None
        next_tick = time.monotonic()
        while not self.stop_event.is_set():
            self.tick()
            next_tick += self.cfg.interval_seconds
            if deadline and time.monotonic() >= deadline:
                break
            wait = next_tick - time.monotonic()
            if wait < 0:                    # 발행이 주기보다 오래 걸리면 밀린 주기는 건너뜀
                next_tick = time.monotonic()
                wait = 0
            if deadline:
                wait = min(wait, max(0.0, deadline - time.monotonic()))
            self.stop_event.wait(wait)
        log.info("종료: 총 %d건 발행", self.sent)

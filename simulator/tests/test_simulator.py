import io
import json
import time
from datetime import datetime

import pytest

from sim import console, scenarios
from sim.config import load_config
from sim.message import SeqCounter
from sim.publishers.base import Publisher
from sim.simulator import Simulator

REQUIRED = {"schema_version", "sensor_id", "type", "value", "unit", "ts", "seq"}


class Collect(Publisher):
    def __init__(self):
        self.items: list[tuple[str, bytes]] = []

    def publish(self, topic, payload):
        self.items.append((topic, payload))

    def messages(self, sensor_id=None):
        out = []
        for topic, payload in self.items:
            m = json.loads(payload)
            if sensor_id is None or m["sensor_id"] == sensor_id:
                out.append((topic, m))
        return out


@pytest.fixture
def cfg():
    return load_config()


@pytest.fixture
def sim(cfg):
    return Simulator(cfg, Collect(), seed=42, seqs=SeqCounter(start=1_000))


T = "rack-a01-temp"


def ticks(sim, n):
    for _ in range(n):
        sim.tick()


# --- 설정 · 스키마 · seq ---

def test_config_has_six_sensors(cfg):
    assert [s.id for s in cfg.sensors] == [
        "rack-a01-temp", "rack-a01-hum", "rack-a01-pwr",
        "rack-b02-temp", "rack-b02-hum", "rack-b02-pwr",
    ]


def test_schema_and_topic(sim):
    sim.tick()
    for topic, m in sim.publisher.messages():
        assert set(m) == REQUIRED
        assert topic == f"sensors/{m['sensor_id']}/telemetry"
        assert m["ts"].endswith("Z")
        datetime.fromisoformat(m["ts"].replace("Z", "+00:00"))
        assert isinstance(m["value"], float)


def test_seq_increments_per_sensor(sim):
    ticks(sim, 3)
    assert [m["seq"] for _, m in sim.publisher.messages(T)] == [1000, 1001, 1002]


def test_seq_starts_from_epoch_ms_so_restart_is_larger():
    first = SeqCounter()
    last = [first.next(T) for _ in range(3)][-1]
    time.sleep(0.01)               # 재시작에는 최소 수 ms가 걸림
    second = SeqCounter()
    assert second.next(T) > last


def test_normal_stays_in_range(sim, cfg):
    ticks(sim, 300)
    m = cfg.types["temperature"]
    vals = [x["value"] for _, x in sim.publisher.messages(T)]
    margin = 4 * m.noise
    assert all(m.min - margin <= v <= m.max + margin for v in vals)


# --- 시나리오 ---

def test_spike_is_one_shot(sim, cfg):
    sim.set_scenario(T, "spike")
    ticks(sim, 3)
    vals = [m["value"] for _, m in sim.publisher.messages(T)]
    assert vals[0] > cfg.types["temperature"].max
    assert all(v <= cfg.types["temperature"].max + 1 for v in vals[1:])
    assert sim.runtimes[T].scenario == "normal"


def test_sustained_keeps_exceeding(sim, cfg):
    sim.set_scenario(T, "sustained")
    ticks(sim, 5)
    assert all(m["value"] > cfg.types["temperature"].max for _, m in sim.publisher.messages(T))


def test_drift_rises_and_recovers(sim, cfg):
    sim.set_scenario(T, "drift")
    ticks(sim, 30)
    vals = [m["value"] for _, m in sim.publisher.messages(T)]
    assert vals[-1] > cfg.types["temperature"].max
    sim.set_scenario(T, "normal")
    assert sim.runtimes[T].sensor.value <= cfg.types["temperature"].max


def test_invalid_cycles_through_kinds(sim):
    sim.set_scenario(T, "invalid")
    ticks(sim, 5)
    payloads = [p for topic, p in sim.publisher.items if topic == f"sensors/{T}/telemetry"]
    assert len(payloads) == 5
    assert payloads[4] == b"this is not json"
    parsed = [json.loads(p) for p in payloads[:4]]
    assert "value" not in parsed[0]
    assert parsed[1]["value"] == "not-a-number"
    assert parsed[2]["sensor_id"] != T
    assert parsed[3]["ts"] == "yesterday"


def test_duplicate_sends_same_seq_twice(sim):
    sim.set_scenario(T, "duplicate")
    sim.tick()
    msgs = [m for _, m in sim.publisher.messages(T)]
    assert len(msgs) == 2 and msgs[0] == msgs[1]


def test_out_of_order_reverses_pairs(sim):
    sim.set_scenario(T, "out_of_order")
    ticks(sim, 4)
    seqs = [m["seq"] for _, m in sim.publisher.messages(T)]
    assert seqs == [1001, 1000, 1003, 1002]


def test_burst_sends_many(sim, cfg):
    sim.set_scenario(T, "burst")
    sim.tick()
    assert len(sim.publisher.messages(T)) == cfg.burst_per_tick


def test_drop_and_resume(sim):
    sim.set_dropped(T, True)
    ticks(sim, 2)
    assert sim.publisher.messages(T) == []
    assert len(sim.publisher.messages("rack-a01-hum")) == 2
    sim.set_dropped(T, False)
    sim.tick()
    assert len(sim.publisher.messages(T)) == 1


def test_all_target(sim):
    sim.set_scenario("all", "sustained")
    assert {sc for _, sc, _ in sim.status()} == {"sustained"}
    sim.set_dropped("all", True)
    sim.tick()
    assert sim.publisher.items == []


def test_unknown_scenario_rejected():
    with pytest.raises(ValueError):
        scenarios.SensorRuntime(sensor=None, topic="t").set_scenario("nope")


# --- 콘솔 명령 ---

def test_console_commands(sim):
    assert "sustained" in console.handle(f"set {T} sustained", sim)
    assert sim.runtimes[T].scenario == "sustained"
    assert "발행 중지" in console.handle("drop all", sim)
    assert "DROPPED" in console.handle("list", sim)
    assert "발행 재개" in console.handle(f"resume {T}", sim)
    assert "알 수 없는 시나리오" in console.handle(f"set {T} boom", sim)
    assert "없는 센서" in console.handle("set rack-z99 normal", sim)
    assert "사용법" in console.handle("set only-one-arg", sim)
    assert "알 수 없는 명령" in console.handle("dance", sim)
    console.handle("quit", sim)
    assert sim.stop_event.is_set()


def test_console_thread_reads_stream(sim):
    out = io.StringIO()
    t = console.start(sim, stream=io.StringIO(f"set {T} drift\nquit\n"), out=out)
    t.join(timeout=2)
    assert sim.runtimes[T].scenario == "drift"
    assert sim.stop_event.is_set()

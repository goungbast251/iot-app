"""테스트 시나리오 자동 검증: python -m sim.verify

docs/test-scenarios.md의 TC-01 ~ TC-16을 차례로 실행하고 통과(PASS) · 실패(FAIL)를 찍는다.

- 센서 쪽: 시뮬레이터와 같은 MQTT 연결(SIM_MQTT_* 환경 변수, client ID 포함)로 직접 발행한다.
  그래서 실행하는 동안에는 시뮬레이터를 꺼 둬야 한다 (같은 client ID는 동시에 하나만 연결).
- 확인 쪽: dashboard-api(DASHBOARD_API_URL, 기본 http://localhost:8000)만 본다.
  로컬 전용 도구(show.py, 로컬 알림함)를 쓰지 않으므로 step1 · step2 · AWS 어디서나 같은 기준으로 확인한다.
- 시험하지 않는 센서도 5초마다 정상 값을 보내 "연결 정상"을 유지한다.
"""

from __future__ import annotations

import argparse
import json
import logging
import random
import sys
import threading
import time
import urllib.error
import urllib.request
import os

from . import message
from .config import MqttSettings, load_config
from .publishers.mqtt import MqttPublisher
from .scenarios import INVALID_KINDS, SensorRuntime, _invalid_payload
from .sensors import SensorModel

DEDUP_SECONDS = 300          # sensor-worker thresholds.json의 dedup_seconds
STALE_AFTER = 15             # dashboard-api 기본값
OFFLINE_AFTER = 60
ALERT_SENSORS = ("temp-r01-01", "temp-r02-01", "humidity-r01-01")


class Rig:
    """발행 · 조회 도구 + 배경 정상 발행."""

    def __init__(self, api: str, interval: float = 5.0):
        self.api = api.rstrip("/")
        self.cfg = load_config()
        self.interval = interval
        rng = random.Random(7)
        self.models = {s.id: SensorModel(s.id, s.type, self.cfg.types[s.type], rng) for s in self.cfg.sensors}
        self.seqs = message.SeqCounter()
        self.held: set[str] = set()       # 시나리오가 직접 다루는 센서 (배경 발행 안 함)
        self.dropped: set[str] = set()    # 끊김 흉내
        self.lock = threading.Lock()
        self.stop = threading.Event()
        self.pub = MqttPublisher(MqttSettings.from_env())

    # --- 발행 ---
    def topic(self, sid: str) -> str:
        return self.cfg.topic_for(sid)

    def make(self, sid: str, value: float, seq: int | None = None) -> dict:
        m = self.models[sid]
        return message.build(sid, m.sensor_type, value, m.model.unit, seq if seq is not None else self.seqs.next(sid))

    def send(self, msg: dict) -> dict:
        self.pub.publish(self.topic(msg["sensor_id"]), message.encode(msg))
        return msg

    def value(self, sid: str, value: float, seq: int | None = None) -> dict:
        return self.send(self.make(sid, value, seq))

    def raw(self, sid: str, payload: bytes) -> None:
        self.pub.publish(self.topic(sid), payload)

    def _background(self) -> None:
        while not self.stop.is_set():
            with self.lock:
                targets = [s for s in self.models if s not in self.held and s not in self.dropped]
            for sid in targets:
                self.value(sid, self.models[sid].next_normal())
            self.stop.wait(self.interval)

    def start(self) -> None:
        self.pub.connect()
        threading.Thread(target=self._background, name="background", daemon=True).start()

    def close(self) -> None:
        self.stop.set()
        self.pub.close()

    # --- 조회 ---
    def get(self, path: str) -> tuple[int, object]:
        try:
            with urllib.request.urlopen(self.api + path, timeout=10) as r:
                return r.status, json.loads(r.read())
        except urllib.error.HTTPError as e:
            try:
                return e.code, json.loads(e.read())
            except ValueError:
                return e.code, None

    def sensor(self, sid: str) -> dict | None:
        _, body = self.get("/api/sensors")
        return next((s for s in body["sensors"] if s["sensor_id"] == sid), None)

    def summary(self) -> dict:
        return self.get("/api/sensors")[1]["summary"]

    def events(self, kind: str, sid: str, since_ms: int) -> list[dict]:
        """kind = anomalies | alerts. 오래된 것부터."""
        _, body = self.get(f"/api/{kind}?hours=1")
        return sorted((e for e in body["items"] if e["sensor_id"] == sid and e["at_ms"] >= since_ms),
                      key=lambda e: e["at_ms"])


def wait_for(check, timeout: float, step: float = 1.0):
    """check()가 참 같은 값을 돌려줄 때까지 기다린다. 시간이 다 되면 마지막 값."""
    end = time.monotonic() + timeout
    while True:
        got = check()
        if got or time.monotonic() >= end:
            return got
        time.sleep(step)


def now_ms() -> int:
    return int(time.time() * 1000)


class Run:
    def __init__(self, rig: Rig):
        self.rig = rig
        self.results: list[tuple[str, bool]] = []

    def report(self, tc: str, title: str, ok: bool, detail: str) -> None:
        self.results.append((tc, ok))
        mark = "PASS" if ok else "FAIL"
        print(f"[{mark}] {tc} {title}\n       {detail}", flush=True)

    # 각 시나리오: (번호, 제목, 함수). 함수는 (통과 여부, 설명)을 돌려준다
    def tc01_register(self):
        _, body = self.rig.get("/api/sensors")
        ids = {s["sensor_id"] for s in body["sensors"] if s["connection"] == "online"}
        need = set(self.rig.models)
        return need <= ids, f"연결 정상인 센서 {len(need & ids)}/{len(need)}개"

    def tc02_query(self):
        sid = "temp-r01-01"
        sent = [self.rig.value(sid, v) for v in (24.1, 24.2, 24.3)]
        with self.rig.lock:
            self.rig.held.add(sid)
        try:
            def got():
                _, r = self.rig.get(f"/api/sensors/{sid}/readings?minutes=5")
                pts = {p["value"] for p in r["points"]}
                return {24.1, 24.2, 24.3} <= pts and r
            r = wait_for(got, 15)
            _, all_ = self.rig.get("/api/readings?minutes=5")
            n_series = len([s for s in all_["series"] if s["points"]])
        finally:
            with self.rig.lock:
                self.rig.held.discard(sid)
        ok = bool(r) and n_series >= 6
        ts = [p["ts_ms"] for p in r["points"]] if r else []
        return ok and ts == sorted(ts), f"보낸 값 3개가 그래프 조회에 있음={bool(r)}, 시각 순서={ts == sorted(ts)}, 전체 조회 센서 {n_series}개"

    def tc03_update(self):
        sid = "power-r01-01"
        with self.rig.lock:
            self.rig.held.add(sid)
        try:
            first = self.rig.value(sid, 4.11)
            a = wait_for(lambda: (s := self.rig.sensor(sid)) and s["value"] == 4.11 and s, 15)
            time.sleep(1)
            second = self.rig.value(sid, 4.37)
            b = wait_for(lambda: (s := self.rig.sensor(sid)) and s["value"] == 4.37 and s, 15)
        finally:
            with self.rig.lock:
                self.rig.held.discard(sid)
        ok = bool(a) and bool(b) and b["last_ts"] == second["ts"]
        return ok, f"현재 값 4.11 → 4.37 로 바뀜={ok}, 측정 시각도 새 메시지 것({second['ts']})"

    def tc04_invalid(self):
        sid = "power-r01-01"
        with self.rig.lock:
            self.rig.held.add(sid)
        try:
            base = self.rig.value(sid, 4.22)
            wait_for(lambda: (s := self.rig.sensor(sid)) and s["value"] == 4.22, 15)
            rt = SensorRuntime(sensor=self.rig.models[sid], topic=self.rig.topic(sid))
            for _ in INVALID_KINDS:
                self.rig.raw(sid, _invalid_payload(rt, self.rig.seqs))
            time.sleep(6)
            s = self.rig.sensor(sid)
        finally:
            with self.rig.lock:
                self.rig.held.discard(sid)
        ok = s["value"] == 4.22 and s["last_ts"] == base["ts"]
        return ok, f"잘못된 메시지 {len(INVALID_KINDS)}종({', '.join(INVALID_KINDS)}) 뒤에도 현재 값 {s['value']} (기대 4.22)"

    def tc05_dup_order(self):
        sid = "power-r02-01"
        with self.rig.lock:
            self.rig.held.add(sid)
        try:
            old_seq = self.rig.seqs.next(sid)          # 먼저 번호를 받아 두고 나중에 보냄 = 늦게 도착한 메시지
            latest = self.rig.make(sid, 4.05)
            self.rig.send(latest)
            self.rig.send(latest)                      # 같은 메시지 두 번
            self.rig.value(sid, 6.9, seq=old_seq)      # 경고 수준 값이지만 옛 번호
            time.sleep(6)
            s = self.rig.sensor(sid)
        finally:
            with self.rig.lock:
                self.rig.held.discard(sid)
        ok = s["value"] == 4.05 and s["level"] == "ok" and s["breach_count"] == 0
        return ok, f"중복 2번 + 늦게 온 6.9 뒤 현재 값 {s['value']} · 수준 {s['level']} · 연속 {s['breach_count']} (기대 4.05 · ok · 0)"

    def _alert_tc(self, sid, values, expect, wait=20):
        """values를 1초 간격으로 보내고, 기대한 알림 제목 접두사들이 순서대로 오는지 본다."""
        t0 = now_ms()
        with self.rig.lock:
            self.rig.held.add(sid)
        try:
            for v in values:
                self.rig.value(sid, v)
                time.sleep(1)
            got = wait_for(lambda: (a := self.rig.events("alerts", sid, t0)) and len(a) >= len(expect) and a, wait)
        finally:
            with self.rig.lock:
                self.rig.held.discard(sid)
        subjects = [a["subject"] for a in (got or self.rig.events("alerts", sid, t0))]
        ok = len(subjects) == len(expect) and all(s.startswith(e) for s, e in zip(subjects, expect))
        return ok, subjects, t0

    def tc06_spike(self):
        sid = "temp-r01-01"
        t0 = now_ms()
        with self.rig.lock:
            self.rig.held.add(sid)
        try:
            for v in (35.0, 24.0, 24.1):
                self.rig.value(sid, v)
                time.sleep(1)
            time.sleep(4)
        finally:
            with self.rig.lock:
                self.rig.held.discard(sid)
        a = self.rig.events("anomalies", sid, t0)
        return not a, f"35.0 한 번 → 이상징후 {len(a)}건, 알림 {len(self.rig.events('alerts', sid, t0))}건 (기대 0)"

    def tc07_sustained(self):
        ok, subjects, t0 = self._alert_tc("temp-r01-01", (35.0, 35.0, 35.0), ["[IoT CRIT] temp-r01-01"])
        an = self.rig.events("anomalies", "temp-r01-01", t0)
        s = self.rig.sensor("temp-r01-01")
        ok = ok and an and an[0]["event"] == "opened" and an[0]["notified"] is True and s["alert_level"] == "crit"
        return ok, f"35.0 × 3 → 알림 {subjects}, 이상징후 {[(e['event'], e['level']) for e in an]}"

    def tc08_resolved(self):
        ok, subjects, t0 = self._alert_tc("temp-r01-01", (24.0,), ["[IoT RESOLVED] temp-r01-01"])
        s = self.rig.sensor("temp-r01-01")
        return ok and s["alert_level"] == "ok", f"24.0 한 번 → 알림 {subjects}, 알림 수준 {s['alert_level']}"

    def tc09_dedup(self):
        sid = "temp-r01-01"
        t0 = now_ms()
        with self.rig.lock:
            self.rig.held.add(sid)
        try:
            for v in (35.0, 35.0, 35.0):
                self.rig.value(sid, v)
                time.sleep(1)
            an = wait_for(lambda: self.rig.events("anomalies", sid, t0), 15)
            alerts = self.rig.events("alerts", sid, t0)
            self.rig.value(sid, 24.0)               # 되돌리기 (복구 알림도 5분 안이라 생략된다)
            time.sleep(3)
        finally:
            with self.rig.lock:
                self.rig.held.discard(sid)
        ok = bool(an) and an[0]["event"] == "opened" and an[0]["notified"] is False and not alerts
        return ok, f"5분 안 재발 → 이상징후 {[(e['event'], '알림 보냄' if e['notified'] else '알림 생략') for e in an or []]}, 새 알림 {len(alerts)}건"

    def tc10_escalate(self):
        ok, subjects, _ = self._alert_tc("temp-r02-01", (31.0, 31.0, 31.0, 34.0, 24.0),
                                         ["[IoT WARN]", "[IoT CRIT]", "[IoT RESOLVED]"])
        return ok, f"31 × 3 → 34 → 24 → 알림 {subjects}"

    def tc11_low(self):
        ok, subjects, _ = self._alert_tc("humidity-r01-01", (15.0, 15.0, 15.0, 50.0), ["[IoT CRIT]", "[IoT RESOLVED]"])
        return ok, f"습도 15% × 3 → 50% → 알림 {subjects}"

    def tc12_burst(self):
        sid = "power-r02-01"
        t0 = now_ms()
        with self.rig.lock:
            self.rig.held.add(sid)
        try:
            for _ in range(50):
                self.rig.value(sid, self.rig.models[sid].next_normal())

            def count():
                _, r = self.rig.get(f"/api/sensors/{sid}/readings?minutes=5")
                return len([p for p in r["points"] if p["ts_ms"] >= t0])
            n = wait_for(lambda: count() >= 50, 30) and count()
        finally:
            with self.rig.lock:
                self.rig.held.discard(sid)
        n = n or count()
        return n >= 50, f"50건을 한꺼번에 → 저장된 측정값 {n}건"

    def tc13_one_drop(self):
        sid = "humidity-r02-01"
        with self.rig.lock:
            self.rig.dropped.add(sid)
        print(f"       ({sid} 발행을 멈추고 약 70초 기다립니다)", flush=True)
        time.sleep(STALE_AFTER + 5)
        s1 = self.rig.sensor(sid)["connection"]
        time.sleep(OFFLINE_AFTER - STALE_AFTER - 5 + 7)
        s2 = self.rig.sensor(sid)["connection"]
        with self.rig.lock:
            self.rig.dropped.discard(sid)
        self.rig.value(sid, self.rig.models[sid].next_normal())
        s3 = wait_for(lambda: self.rig.sensor(sid)["connection"] == "online" and "online", 15) or self.rig.sensor(sid)["connection"]
        ok = (s1, s2, s3) == ("stale", "offline", "online")
        return ok, f"멈춘 뒤 20초 {s1} → 67초 {s2} → 다시 보내면 {s3} (기대 stale → offline → online)"

    def tc14_all_drop(self):
        with self.rig.lock:
            self.rig.dropped.update(self.rig.models)
        print("       (모든 센서 발행을 멈추고 약 70초 기다립니다)", flush=True)
        time.sleep(OFFLINE_AFTER + 7)
        down = self.rig.summary()
        with self.rig.lock:
            self.rig.dropped.clear()
        for sid in self.rig.models:
            self.rig.value(sid, self.rig.models[sid].next_normal())
        up = wait_for(lambda: (s := self.rig.summary())["online"] == len(self.rig.models) and s, 15) or self.rig.summary()
        ok = down["pipeline_down"] is True and up["pipeline_down"] is False
        return ok, (f"모두 멈춤 67초 → offline {down['offline']}개, 수집 경로 장애 {down['pipeline_down']} / "
                    f"다시 보내면 online {up['online']}개, 수집 경로 장애 {up['pipeline_down']}")

    def tc15_errors(self):
        c1, b1 = self.rig.get("/api/sensors/no-such-sensor/readings")
        c2, _ = self.rig.get("/api/readings?minutes=61")
        c3, _ = self.rig.get("/api/anomalies?hours=73")
        return (c1, c2, c3) == (404, 422, 422), f"없는 센서 {c1} {b1.get('detail') if isinstance(b1, dict) else ''} · minutes=61 {c2} · hours=73 {c3} (기대 404 · 422 · 422)"

    def tc16_thresholds(self):
        _, body = self.rig.get("/api/thresholds")
        got = {t["sensor_type"]: (t["warn_low"], t["crit_low"], t["warn_high"], t["crit_high"], t["consecutive_n"], t["dedup_seconds"]) for t in body}
        want = {"temp": (None, None, 30.0, 33.0, 3, 300), "humidity": (30.0, 20.0, 70.0, 78.0, 3, 300), "power": (None, None, 6.0, 7.0, 3, 300)}
        return got == want, "온도 30/33 · 습도 ≤30 ≥70 / ≤20 ≥78 · 전력 6/7 · 연속 3 · 중복 방지 300초 " + ("일치" if got == want else f"불일치: {got}")

    PLAN = [
        ("TC-01", "센서 6개 측정값 등록", "tc01_register"),
        ("TC-02", "측정값 조회 (그래프 · 전체)", "tc02_query"),
        ("TC-03", "현재 상태 수정 (새 값 반영)", "tc03_update"),
        ("TC-04", "잘못된 메시지 거르기", "tc04_invalid"),
        ("TC-05", "중복 · 늦게 온 메시지", "tc05_dup_order"),
        ("TC-06", "한 번 튄 값은 알림 없음", "tc06_spike"),
        ("TC-07", "3번 연속 위험 → 위험 알림", "tc07_sustained"),
        ("TC-08", "정상으로 돌아오면 복구 알림", "tc08_resolved"),
        ("TC-09", "5분 안 재발은 알림 생략", "tc09_dedup"),
        ("TC-10", "경고 → 위험 악화 → 복구", "tc10_escalate"),
        ("TC-11", "낮은 쪽 기준 (습도)", "tc11_low"),
        ("TC-12", "한꺼번에 50건", "tc12_burst"),
        ("TC-13", "센서 하나 끊김: 지연 → 응답 없음 → 회복", "tc13_one_drop"),
        ("TC-14", "센서 전부 끊김: 수집 경로 장애", "tc14_all_drop"),
        ("TC-15", "조회 오류 응답", "tc15_errors"),
        ("TC-16", "임계치 조회", "tc16_thresholds"),
    ]


def wait_dedup_window(rig: Rig) -> None:
    """이전 알림 뒤 5분이 안 지났으면 TC-07 등이 '생략'되므로 기다린다."""
    since = now_ms() - DEDUP_SECONDS * 1000
    last = max((e["at_ms"] for sid in ALERT_SENSORS for e in rig.events("anomalies", sid, since)), default=None)
    if last is None:
        return
    left = int((last + DEDUP_SECONDS * 1000 - now_ms()) / 1000) + 2
    print(f"최근 5분 안에 알림이 있었습니다. 알림 중복 방지 시간이 끝나도록 {left}초 기다립니다...", flush=True)
    time.sleep(max(0, left))


def main(argv=None) -> int:
    p = argparse.ArgumentParser(prog="python -m sim.verify", description="테스트 시나리오 TC-01 ~ TC-16 자동 검증")
    p.add_argument("--api", default=os.getenv("DASHBOARD_API_URL", "http://localhost:8000"), help="dashboard-api 주소")
    p.add_argument("--only", nargs="*", help="이 번호만 실행 (예: TC-07 TC-08)")
    args = p.parse_args(argv)
    logging.basicConfig(level=logging.WARNING, format="%(levelname)s %(message)s")

    rig = Rig(args.api)
    for i in range(20):                     # 막 띄운 직후면 몇 초 기다린다
        try:
            rig.get("/healthz")
            break
        except OSError as e:
            if i == 19:
                print(f"dashboard-api({args.api})에 연결하지 못했습니다: {e}\n먼저 시스템을 모두 띄웠는지 확인하세요.")
                return 2
            time.sleep(1)
    try:
        rig.start()
    except (ConnectionError, OSError) as e:
        print(f"MQTT 연결 실패: {e}")
        return 2

    print(f"시나리오 검증 시작 (API {args.api}). 약 4분 걸립니다 (5분 안에 다시 돌리면 더 걸림). 시뮬레이터는 꺼 둔 상태여야 합니다.", flush=True)
    print("센서 6개에 정상 값을 보내며 15초 준비합니다...", flush=True)
    time.sleep(15)
    run = Run(rig)
    plan = [t for t in Run.PLAN if not args.only or t[0] in args.only]
    try:
        if any(t[0] in ("TC-07", "TC-08", "TC-09", "TC-10", "TC-11") for t in plan):
            wait_dedup_window(rig)
        for tc, title, fn in plan:
            try:
                ok, detail = getattr(run, fn)()
            except Exception as e:          # 한 시나리오가 깨져도 나머지는 계속
                ok, detail = False, f"실행 중 오류: {type(e).__name__}: {e}"
            run.report(tc, title, bool(ok), detail)
    finally:
        rig.close()
    passed = sum(ok for _, ok in run.results)
    print(f"\n결과: {len(run.results)}개 중 {passed}개 통과" + ("" if passed == len(run.results) else
          f", 실패 {', '.join(tc for tc, ok in run.results if not ok)}"))
    return 0 if passed == len(run.results) else 1


if __name__ == "__main__":
    sys.exit(main())

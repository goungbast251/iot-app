"""실행: python -m sim [옵션]

예)
  python -m sim                                   # stdout, 콘솔 명령 사용
  python -m sim --publisher mqtt                  # 환경 변수의 MQTT 브로커로
  python -m sim --set rack-a01-temp=drift --duration 60 --no-console
"""

from __future__ import annotations

import argparse
import logging
import signal
import sys

from . import console, publishers
from .config import load_config
from .scenarios import SCENARIOS
from .simulator import Simulator


def parse_args(argv=None) -> argparse.Namespace:
    p = argparse.ArgumentParser(prog="python -m sim", description="가상 IoT 센서 시뮬레이터")
    p.add_argument("--config", help="센서 설정 YAML (기본: config/sensors.yaml)")
    p.add_argument("--publisher", choices=["stdout", "file", "mqtt"], default="stdout")
    p.add_argument("--out", default="out/messages.jsonl", help="file publisher 출력 경로")
    p.add_argument("--interval", type=float, help="발행 주기(초), 설정 파일 값 덮어쓰기")
    p.add_argument("--set", action="append", default=[], metavar="SENSOR=SCENARIO",
                   help="시작 시나리오 (여러 번 가능, SENSOR에 all 가능)")
    p.add_argument("--duration", type=float, help="이 시간(초)만 실행하고 종료")
    p.add_argument("--no-console", action="store_true", help="터미널 명령 입력 끄기")
    p.add_argument("--seed", type=int, help="난수 시드 (재현용)")
    p.add_argument("-v", "--verbose", action="store_true")
    return p.parse_args(argv)


def main(argv=None) -> int:
    args = parse_args(argv)
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
        stream=sys.stderr,
    )
    log = logging.getLogger("sim")

    try:
        cfg = load_config(args.config)
        if args.interval:
            from dataclasses import replace
            cfg = replace(cfg, interval_seconds=args.interval)
        pub = publishers.create(args.publisher, file_path=args.out)
    except (ValueError, OSError) as e:
        log.error("설정 오류: %s", e)
        return 2

    sim = Simulator(cfg, pub, seed=args.seed)
    for item in args.set:
        target, sep, name = item.partition("=")
        if not sep or name not in SCENARIOS:
            log.error("--set 형식 오류: %s (예: rack-a01-temp=sustained)", item)
            return 2
        try:
            sim.set_scenario(target, name)
        except KeyError as e:
            log.error("%s", e.args[0])
            return 2

    signal.signal(signal.SIGINT, lambda *_: sim.stop_event.set())
    signal.signal(signal.SIGTERM, lambda *_: sim.stop_event.set())

    try:
        pub.connect()
    except (ConnectionError, OSError) as e:
        log.error("연결 실패: %s", e)
        return 1

    if not args.no_console:
        console.start(sim)
    try:
        sim.run(duration=args.duration)
    finally:
        pub.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

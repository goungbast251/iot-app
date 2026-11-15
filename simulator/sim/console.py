"""실행 중 시나리오 전환: 터미널 명령을 별도 스레드에서 받는다."""

from __future__ import annotations

import sys
import threading

from .scenarios import DESCRIPTIONS, SCENARIOS
from .simulator import Simulator

HELP = """명령:
  set <sensor_id|all> <scenario>   시나리오 전환
  drop <sensor_id|all>             발행 중지 (센서 끊김)
  resume <sensor_id|all>           발행 재개
  list                             센서별 현재 상태
  scenarios                        시나리오 목록
  help                             이 도움말
  quit                             종료"""


def handle(line: str, sim: Simulator) -> str:
    """명령 한 줄을 처리하고 화면에 보여줄 응답을 돌려준다."""
    parts = line.split()
    if not parts:
        return ""
    cmd, args = parts[0].lower(), parts[1:]

    try:
        if cmd == "set":
            if len(args) != 2:
                return "사용법: set <sensor_id|all> <scenario>"
            target, name = args
            if name not in SCENARIOS:
                return f"알 수 없는 시나리오: {name} (가능: {', '.join(SCENARIOS)})"
            ids = sim.set_scenario(target, name)
            return f"{name} ← {', '.join(ids)}"
        if cmd in ("drop", "resume"):
            if len(args) != 1:
                return f"사용법: {cmd} <sensor_id|all>"
            ids = sim.set_dropped(args[0], cmd == "drop")
            return f"{'발행 중지' if cmd == 'drop' else '발행 재개'}: {', '.join(ids)}"
        if cmd == "list":
            rows = [f"  {sid:<16} {sc:<13} {'DROPPED' if dropped else ''}" for sid, sc, dropped in sim.status()]
            return "\n".join([f"  {'sensor':<16} {'scenario':<13}"] + rows)
        if cmd == "scenarios":
            return "\n".join(f"  {n:<13} {DESCRIPTIONS[n]}" for n in SCENARIOS)
        if cmd == "help":
            return HELP
        if cmd in ("quit", "exit"):
            sim.stop_event.set()
            return "종료합니다"
    except KeyError as e:
        return str(e.args[0])
    return f"알 수 없는 명령: {cmd} (help 입력)"


def start(sim: Simulator, stream=None, out=None) -> threading.Thread:
    """콘솔 스레드 시작. 응답은 stderr로 (stdout은 메시지 출력용)."""
    stream = stream or sys.stdin
    out = out or sys.stderr

    def loop():
        print(HELP, file=out, flush=True)
        for line in stream:                 # EOF(파이프 끝)면 입력만 멈추고 시뮬레이터는 계속
            reply = handle(line, sim)
            if reply:
                print(reply, file=out, flush=True)
            if sim.stop_event.is_set():
                return

    t = threading.Thread(target=loop, name="console", daemon=True)
    t.start()
    return t

"""step3.9 sensor-worker 교체 중 데이터 누락 확인 (WSL에서 실행).

지정한 시간대의 iot_sensor_readings 를 센서별로 조회해 seq가 1씩 빠짐없이 이어지는지 본다.
- 같은 seq는 같은 정렬 키(<측정 시각 ms>#<seq>)라 다시 처리돼도 한 줄로 덮어써진다 → 중복은 세지 않는다.
- simulator를 다시 켜면 seq가 그 시각(epoch ms)부터 새로 시작한다 → 큰 건너뜀은 "실행 구간"으로 나누고 빠짐으로 세지 않는다.
- normal 시나리오 기준이다. invalid 시나리오는 seq를 쓰고도 저장되지 않으므로 빠짐으로 나온다.
- readings TTL은 1시간이다. 교체 직후에 실행한다.

사용 (레포 맨 위, .venv):
  .venv/bin/python infra/step3/check/check-seq.py --minutes 5
  .venv/bin/python infra/step3/check/check-seq.py --start 10:20 --end 10:26     (오늘, 이 컴퓨터 시간대)
종료 코드: 0 = 빠짐 0, 1 = 빠짐 있음, 2 = 조회된 것이 없음
자격 증명 · 리전은 WSL의 AWS CLI 설정(3.5와 같은 관리자 키)을 쓴다.
"""

from __future__ import annotations

import argparse
import os
import sys
import time
from datetime import datetime
from itertools import pairwise

import boto3
from boto3.dynamodb.conditions import Key

RESTART_GAP = 10_000      # 이보다 크게 건너뛰면 simulator 재시작으로 본다 (seq는 시작 시각 ms에서 시작)
TAIL_SKIP_MS = 15_000     # 끝 쪽 15초는 아직 처리 중일 수 있어 기본으로 뺀다 (--minutes 일 때)


LOCAL = datetime.now().astimezone().tzinfo   # 이 컴퓨터의 시간대 (WSL: Asia/Seoul)


def clock_to_ms(hhmm: str) -> int:
    parts = [int(x) for x in hhmm.split(":")] + [0]
    h, m, s = parts[:3]
    t = datetime.now(LOCAL).replace(hour=h, minute=m, second=s, microsecond=0)
    return int(t.timestamp() * 1000)


def parse_args() -> tuple[int, int]:
    p = argparse.ArgumentParser(description="iot_sensor_readings seq 연속성 확인")
    p.add_argument("--minutes", type=float, help="지금부터 N분 전 ~ 15초 전")
    p.add_argument("--start", help="시작 시각 HH:MM[:SS] (오늘)")
    p.add_argument("--end", help="끝 시각 HH:MM[:SS] (오늘, 기본 지금)")
    a = p.parse_args()
    now = int(time.time() * 1000)
    if a.start:
        return clock_to_ms(a.start), clock_to_ms(a.end) if a.end else now
    minutes = a.minutes or 10
    return now - int(minutes * 60_000), now - TAIL_SKIP_MS


def sensor_ids(ddb, prefix: str) -> list[str]:
    items, kw = [], {"ProjectionExpression": "sensor_id"}
    table = ddb.Table(prefix + "sensor_state")
    while True:
        r = table.scan(**kw)
        items += [i["sensor_id"] for i in r["Items"]]
        if "LastEvaluatedKey" not in r:
            return sorted(items)
        kw["ExclusiveStartKey"] = r["LastEvaluatedKey"]


def seqs_in(table, sid: str, from_ms: int, to_ms: int) -> list[int]:
    cond = Key("sensor_id").eq(sid) & Key("sk").between(f"{from_ms:013d}", f"{to_ms:013d}~")  # '~' > '#'
    out, kw = [], {"KeyConditionExpression": cond, "ProjectionExpression": "seq"}
    while True:
        r = table.query(**kw)
        out += [int(i["seq"]) for i in r["Items"]]
        if "LastEvaluatedKey" not in r:
            return sorted(set(out))
        kw["ExclusiveStartKey"] = r["LastEvaluatedKey"]


def check(seqs: list[int]) -> tuple[int, list[int]]:
    """(실행 구간 수, 빠진 seq 목록)."""
    runs, missing = 1, []
    for a, b in pairwise(seqs):
        if b - a > RESTART_GAP:
            runs += 1
        elif b - a > 1:
            missing += range(a + 1, b)
    return runs, missing


def main() -> int:
    from_ms, to_ms = parse_args()
    region = os.environ.get("AWS_REGION", "ap-northeast-2")
    prefix = os.environ.get("TABLE_PREFIX", "iot_")
    ddb = boto3.resource("dynamodb", region_name=region)
    table = ddb.Table(prefix + "sensor_readings")

    def fmt(ms: int) -> str:
        return datetime.fromtimestamp(ms / 1000, LOCAL).strftime("%H:%M:%S")

    print(f"구간 {fmt(from_ms)} ~ {fmt(to_ms)} ({(to_ms - from_ms) / 1000:.0f}초)  테이블 {table.name}")
    print(f"{'센서':<16} {'건수':>5}  {'첫 seq':>15}  {'끝 seq':>15}  구간  빠짐")

    total = total_missing = 0
    for sid in sensor_ids(ddb, prefix):
        seqs = seqs_in(table, sid, from_ms, to_ms)
        if not seqs:
            print(f"{sid:<16} {0:>5}  {'-':>15}  {'-':>15}     -  -")
            continue
        runs, missing = check(seqs)
        total += len(seqs)
        total_missing += len(missing)
        print(f"{sid:<16} {len(seqs):>5}  {seqs[0]:>15}  {seqs[-1]:>15}  {runs:>4}  {len(missing)}")
        if missing:
            shown = ", ".join(map(str, missing[:10])) + (" ..." if len(missing) > 10 else "")
            print(f"{'':<16} 빠진 seq: {shown}")

    print(f"합계 {total}건 · 빠진 seq {total_missing}")
    if total == 0:
        print("조회된 것이 없다: 그 시간에 simulator가 켜져 있었는지, 1시간(TTL)이 지나지 않았는지 확인", file=sys.stderr)
        return 2
    return 0 if total_missing == 0 else 1


if __name__ == "__main__":
    sys.exit(main())

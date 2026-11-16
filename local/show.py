"""로컬 결과 보기 (worker가 쓴 DynamoDB · 보낸 알림).

  python local/show.py state       센서별 현재 상태 (iot_sensor_state)
  python local/show.py alerts      받은 알림 (iot-alert-inbox에서 꺼내 출력하고 삭제)
  python local/show.py anomalies   오늘 이상징후 (iot_anomalies)
  python local/show.py thresholds  임계치 (iot_thresholds)
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from datetime import datetime, timezone

import boto3
from boto3.dynamodb.conditions import Key


def state(ddb) -> None:
    items = sorted(ddb.Table("iot_sensor_state").scan()["Items"], key=lambda x: x["sensor_id"])
    now_ms = int(time.time() * 1000)
    print(f"{'sensor':<16} {'값':>8} {'수준':<5} {'알림':<5} {'연속':>4}  {'마지막 수신':>10}")
    for s in items:
        ago = (now_ms - int(s["last_seen"])) / 1000
        print(f"{s['sensor_id']:<16} {str(s['last_value']) + s['unit']:>8} {s['level']:<5} {s['alert_level']:<5} "
              f"{int(s['breach_count']):>4}  {ago:>8.0f}초 전")


def alerts(sqs) -> None:
    url = sqs.get_queue_url(QueueName="iot-alert-inbox")["QueueUrl"]
    n = 0
    while True:
        msgs = sqs.receive_message(QueueUrl=url, MaxNumberOfMessages=10, WaitTimeSeconds=1).get("Messages", [])
        if not msgs:
            break
        for m in msgs:
            env = json.loads(m["Body"])
            p = json.loads(env["Message"])
            print(f"{env.get('Timestamp', '')}  {p['content']['title']}")
            print(f"    {p['content']['description'].splitlines()[0]}")
            sqs.delete_message(QueueUrl=url, ReceiptHandle=m["ReceiptHandle"])
            n += 1
    print(f"-- 알림 {n}건 (꺼내서 삭제함)", file=sys.stderr)


def anomalies(ddb) -> None:
    day = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    items = ddb.Table("iot_anomalies").query(KeyConditionExpression=Key("day").eq(day))["Items"]
    for a in items:
        t = datetime.fromtimestamp(int(a["at_ms"]) / 1000, timezone.utc).strftime("%H:%M:%S")
        print(f"{t}Z  {a['event']:<9} {a['sensor_id']:<16} {a['prev_level']}→{a['level']:<4} "
              f"값={a['value']}{a['unit']}  알림={'보냄' if a['notified'] else '생략(중복 방지)'}")
    print(f"-- {day} (UTC) 이상징후 {len(items)}건", file=sys.stderr)


def thresholds(ddb) -> None:
    for t in sorted(ddb.Table("iot_thresholds").scan()["Items"], key=lambda x: x["sensor_type"]):
        print(json.dumps(t, default=str, ensure_ascii=False))


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("what", choices=["state", "alerts", "anomalies", "thresholds"])
    args = p.parse_args()
    if not os.getenv("AWS_ENDPOINT_URL"):
        print("AWS_ENDPOINT_URL이 비어 있습니다 (source local/env.local.sh)", file=sys.stderr)
        return 2
    ddb = boto3.resource("dynamodb")
    {"state": lambda: state(ddb), "alerts": lambda: alerts(boto3.client("sqs", endpoint_url=os.getenv("AWS_ENDPOINT_URL_SNS") or None)),
     "anomalies": lambda: anomalies(ddb), "thresholds": lambda: thresholds(ddb)}[args.what]()
    return 0


if __name__ == "__main__":
    sys.exit(main())

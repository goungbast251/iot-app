"""로컬 SQS 확인 도구 (worker가 생기기 전 확인용).

  python local/sqs_tool.py stats            큐 · DLQ 메시지 수
  python local/sqs_tool.py drain [-n 20]    받아서 출력하고 삭제 (worker 대신 소비)
  python local/sqs_tool.py purge            큐 비우기

주의: 받기만 하고 삭제하지 않으면 받은 횟수가 쌓여 3번째에 DLQ로 간다.
그래서 '훔쳐보기'는 없고, 받으면 바로 삭제한다.
"""

from __future__ import annotations

import argparse
import json
import os
import sys

import boto3


def queue_url(sqs, name: str) -> str:
    return sqs.get_queue_url(QueueName=name)["QueueUrl"]


def stats(sqs, names: list[str]) -> None:
    for name in names:
        a = sqs.get_queue_attributes(
            QueueUrl=queue_url(sqs, name),
            AttributeNames=["ApproximateNumberOfMessages", "ApproximateNumberOfMessagesNotVisible"],
        )["Attributes"]
        print(f"{name:<20} 대기 {a['ApproximateNumberOfMessages']:>6}  처리중 {a['ApproximateNumberOfMessagesNotVisible']:>4}")


def drain(sqs, name: str, limit: int | None) -> None:
    url, n = queue_url(sqs, name), 0
    while limit is None or n < limit:
        batch = min(10, limit - n) if limit else 10
        msgs = sqs.receive_message(QueueUrl=url, MaxNumberOfMessages=batch, WaitTimeSeconds=1).get("Messages", [])
        if not msgs:
            break
        for m in msgs:
            print(m["Body"])
            sqs.delete_message(QueueUrl=url, ReceiptHandle=m["ReceiptHandle"])
            n += 1
    print(f"-- {n}건 받아서 삭제", file=sys.stderr)


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("cmd", choices=["stats", "drain", "purge"])
    p.add_argument("-n", type=int, help="drain 최대 건수 (기본: 전부)")
    p.add_argument("--queue", default=os.getenv("INGEST_QUEUE_NAME", "iot-ingest-queue"))
    args = p.parse_args()

    if not os.getenv("AWS_ENDPOINT_URL"):
        print("AWS_ENDPOINT_URL이 비어 있습니다 (source local/env.local.sh)", file=sys.stderr)
        return 2
    sqs = boto3.client("sqs")
    if args.cmd == "stats":
        stats(sqs, [args.queue, os.getenv("INGEST_DLQ_NAME", "iot-ingest-dlq")])
    elif args.cmd == "drain":
        drain(sqs, args.queue, args.n)
    else:
        sqs.purge_queue(QueueUrl=queue_url(sqs, args.queue))
        print("purged", args.queue)
    return 0


if __name__ == "__main__":
    sys.exit(main())

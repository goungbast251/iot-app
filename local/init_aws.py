"""로컬 AWS 대체물(moto 서버)에 큐 · 토픽을 만든다. 여러 번 실행해도 안전(idempotent).

moto 서버는 메모리에만 저장하므로 재시작할 때마다 다시 실행해야 한다.
실제 AWS 설정과 같게 맞춘다:
  - iot-ingest-queue: 보관 4일, 3번 받고도 삭제되지 않으면 DLQ로 (maxReceiveCount 3)
  - iot-ingest-dlq:   보관 14일
  - iot-alert-topic:  SNS 알림 토픽
DynamoDB 테이블은 sensor-worker 단계에서 추가한다.

사용: source local/env.local.sh && python local/init_aws.py
"""

from __future__ import annotations

import json
import os
import sys

import boto3

FOUR_DAYS = 4 * 24 * 3600
FOURTEEN_DAYS = 14 * 24 * 3600
MAX_RECEIVE_COUNT = 3
VISIBILITY_TIMEOUT = 30


def create_resources(sqs, sns, queue_name: str, dlq_name: str, topic_name: str) -> dict:
    dlq_url = sqs.create_queue(
        QueueName=dlq_name,
        Attributes={"MessageRetentionPeriod": str(FOURTEEN_DAYS)},
    )["QueueUrl"]
    dlq_arn = sqs.get_queue_attributes(QueueUrl=dlq_url, AttributeNames=["QueueArn"])["Attributes"]["QueueArn"]

    queue_url = sqs.create_queue(
        QueueName=queue_name,
        Attributes={
            "MessageRetentionPeriod": str(FOUR_DAYS),
            "VisibilityTimeout": str(VISIBILITY_TIMEOUT),
            "RedrivePolicy": json.dumps({"deadLetterTargetArn": dlq_arn, "maxReceiveCount": MAX_RECEIVE_COUNT}),
        },
    )["QueueUrl"]

    topic_arn = sns.create_topic(Name=topic_name)["TopicArn"]
    return {"queue_url": queue_url, "dlq_url": dlq_url, "topic_arn": topic_arn}


def main() -> int:
    endpoint = os.getenv("AWS_ENDPOINT_URL")
    if not endpoint:
        print("AWS_ENDPOINT_URL이 비어 있습니다. 실제 AWS에 만들지 않도록 중단합니다.", file=sys.stderr)
        return 2

    r = create_resources(
        boto3.client("sqs"),
        boto3.client("sns"),
        os.getenv("INGEST_QUEUE_NAME", "iot-ingest-queue"),
        os.getenv("INGEST_DLQ_NAME", "iot-ingest-dlq"),
        os.getenv("ALERT_TOPIC_NAME", "iot-alert-topic"),
    )
    print(f"endpoint   {endpoint}")
    print(f"queue      {r['queue_url']}  (보관 4일, maxReceiveCount {MAX_RECEIVE_COUNT})")
    print(f"dlq        {r['dlq_url']}")
    print(f"sns topic  {r['topic_arn']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

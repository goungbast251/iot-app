"""로컬 AWS 대체물(moto 서버)에 큐 · 토픽 · 테이블을 만든다. 여러 번 실행해도 안전(idempotent).

moto 서버(step1) · ElasticMQ · DynamoDB Local(step2)은 메모리에만 저장하므로 재시작할 때마다 다시 실행해야 한다.
서비스별 대상은 boto3 표준 변수 AWS_ENDPOINT_URL_SQS / _SNS / _DYNAMODB가 있으면 그것, 없으면 AWS_ENDPOINT_URL.
실제 AWS 설정과 같게 맞춘다:
  - iot-ingest-queue: 보관 4일, 3번 받고도 삭제되지 않으면 DLQ로 (maxReceiveCount 3)
  - iot-ingest-dlq:   보관 14일
  - iot-alert-topic:  SNS 알림 토픽
  - DynamoDB 테이블 6개 (온디맨드, 측정 이력 · 알림 중복 방지 테이블은 TTL)
  - iot_thresholds 초기값: services/sensor-worker/thresholds.json (이미 있는 항목은 덮어쓰지 않음)
로컬 전용:
  - iot-alert-inbox: SNS를 구독하는 SQS 큐. 실제 Slack · 이메일 대신 알림을 여기서 확인한다

사용: source local/env.local.sh && python local/init_aws.py
"""

from __future__ import annotations

import json
import os
import sys
from decimal import Decimal
from pathlib import Path

import boto3

FOUR_DAYS = 4 * 24 * 3600
FOURTEEN_DAYS = 14 * 24 * 3600
MAX_RECEIVE_COUNT = 3
VISIBILITY_TIMEOUT = 30
ALERT_INBOX = "iot-alert-inbox"
THRESHOLDS_FILE = Path(__file__).resolve().parents[1] / "services" / "sensor-worker" / "thresholds.json"

# (테이블, 파티션 키, 정렬 키, TTL 속성)
TABLES = [
    ("iot_thresholds",      ("sensor_type", "S"), None,              None),
    ("iot_sensor_state",    ("sensor_id", "S"),   None,              None),
    ("iot_sensor_readings", ("sensor_id", "S"),   ("sk", "S"),       "expires_at"),  # sk = <ts_ms 13자리>#<seq>
    ("iot_anomalies",       ("day", "S"),         ("sk", "S"),       None),
    ("iot_alert_dedup",     ("alert_key", "S"),   None,              "expires_at"),
    ("iot_alert_history",   ("day", "S"),         ("sk", "S"),       None),
]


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


def create_alert_inbox(sqs, sns, topic_arn: str) -> str:
    """로컬 전용: SNS 알림을 받아 두는 큐 (Slack · 이메일 대신)."""
    url = sqs.create_queue(QueueName=ALERT_INBOX)["QueueUrl"]
    arn = sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["QueueArn"])["Attributes"]["QueueArn"]
    subs = sns.list_subscriptions_by_topic(TopicArn=topic_arn)["Subscriptions"]
    if not any(s["Endpoint"] == arn for s in subs):
        sns.subscribe(TopicArn=topic_arn, Protocol="sqs", Endpoint=arn)
    return url


def create_tables(ddb) -> list[str]:
    existing = set(ddb.list_tables()["TableNames"])
    created = []
    for name, pk, sk, ttl in TABLES:
        if name in existing:
            continue
        keys = [{"AttributeName": pk[0], "KeyType": "HASH"}]
        attrs = [{"AttributeName": pk[0], "AttributeType": pk[1]}]
        if sk:
            keys.append({"AttributeName": sk[0], "KeyType": "RANGE"})
            attrs.append({"AttributeName": sk[0], "AttributeType": sk[1]})
        ddb.create_table(TableName=name, KeySchema=keys, AttributeDefinitions=attrs, BillingMode="PAY_PER_REQUEST")
        ddb.get_waiter("table_exists").wait(TableName=name)
        if ttl:
            ddb.update_time_to_live(TableName=name, TimeToLiveSpecification={"Enabled": True, "AttributeName": ttl})
        created.append(name)
    return created


def seed_thresholds(table, path: Path = THRESHOLDS_FILE) -> int:
    """없는 타입만 넣는다 (손으로 바꾼 값을 덮어쓰지 않도록)."""
    items = json.loads(path.read_text(encoding="utf-8"), parse_float=Decimal)["items"]
    added = 0
    for item in items:
        try:
            table.put_item(Item=item, ConditionExpression="attribute_not_exists(sensor_type)")
            added += 1
        except table.meta.client.exceptions.ConditionalCheckFailedException:
            pass
    return added


def main() -> int:
    endpoint = os.getenv("AWS_ENDPOINT_URL")
    if not endpoint:
        print("AWS_ENDPOINT_URL이 비어 있습니다. 실제 AWS에 만들지 않도록 중단합니다.", file=sys.stderr)
        return 2

    sqs, sns = boto3.client("sqs"), boto3.client("sns")
    # SNS가 SQS로 배달하려면 받는 큐가 SNS와 같은 서버에 있어야 한다.
    # step2처럼 SNS(moto)와 SQS(ElasticMQ)가 다른 컨테이너면 알림함은 SNS 쪽에 만든다.
    inbox_sqs = boto3.client("sqs", endpoint_url=os.getenv("AWS_ENDPOINT_URL_SNS") or None)
    r = create_resources(
        sqs, sns,
        os.getenv("INGEST_QUEUE_NAME", "iot-ingest-queue"),
        os.getenv("INGEST_DLQ_NAME", "iot-ingest-dlq"),
        os.getenv("ALERT_TOPIC_NAME", "iot-alert-topic"),
    )
    inbox = create_alert_inbox(inbox_sqs, sns, r["topic_arn"])
    created = create_tables(boto3.client("dynamodb"))
    seeded = seed_thresholds(boto3.resource("dynamodb").Table("iot_thresholds"))

    for svc in ("SQS", "SNS", "DYNAMODB"):
        print(f"{svc.lower():<10} {os.getenv('AWS_ENDPOINT_URL_' + svc) or endpoint}")
    print(f"queue      {r['queue_url']}  (보관 4일, maxReceiveCount {MAX_RECEIVE_COUNT})")
    print(f"dlq        {r['dlq_url']}")
    print(f"sns topic  {r['topic_arn']}")
    print(f"inbox      {inbox}  (로컬 전용: 알림 확인용)")
    print(f"tables     새로 만듦 {len(created)}개, 전체 {len(TABLES)}개")
    print(f"thresholds 새로 넣음 {seeded}건")
    return 0


if __name__ == "__main__":
    sys.exit(main())

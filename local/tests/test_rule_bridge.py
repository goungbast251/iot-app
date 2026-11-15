import base64
import json
import sys
from pathlib import Path

import boto3
import pytest
from moto import mock_aws

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import init_aws  # noqa: E402
import rule_bridge  # noqa: E402


@pytest.fixture(autouse=True)
def aws_env(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", "ap-northeast-2")
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "test")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "test")
    monkeypatch.delenv("AWS_ENDPOINT_URL", raising=False)    # mock_aws는 기본 엔드포인트만 가로챈다
    with mock_aws():
        yield


def _init():
    return init_aws.create_resources(boto3.client("sqs"), boto3.client("sns"),
                                     "iot-ingest-queue", "iot-ingest-dlq", "iot-alert-topic")


def test_transform_adds_received_at():
    doc = rule_bridge.transform(b'{"v":1,"seq":5}', 1_700_000_000_000)
    assert doc == {"v": 1, "seq": 5, "received_at": 1_700_000_000_000}


@pytest.mark.parametrize("payload", [b"this is not json", b"[1,2]", b"\xff\xfe"])
def test_transform_rejects_non_object(payload):
    with pytest.raises(ValueError, match="JSONParseError"):
        rule_bridge.transform(payload, 0)


def test_init_refuses_without_local_endpoint():
    assert init_aws.main() == 2                  # 실제 AWS에 만들지 않도록


def test_init_creates_queue_with_dlq():
    _init()
    _init()                                      # 두 번 실행해도 안전
    sqs = boto3.client("sqs")
    url = sqs.get_queue_url(QueueName="iot-ingest-queue")["QueueUrl"]
    attrs = sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["All"])["Attributes"]
    assert attrs["MessageRetentionPeriod"] == str(4 * 24 * 3600)
    redrive = json.loads(attrs["RedrivePolicy"])
    assert redrive["maxReceiveCount"] == 3 and redrive["deadLetterTargetArn"].endswith(":iot-ingest-dlq")


def test_bridge_forwards_json_and_logs_errors(tmp_path):
    _init()
    errors = rule_bridge.ErrorLog(tmp_path / "errors.jsonl")
    bridge = rule_bridge.Bridge("iot-ingest-queue", errors)

    bridge.handle("sensors/temp-r01-01/telemetry", b'{"v":1,"sensor_id":"temp-r01-01","seq":7}')
    bridge.handle("sensors/temp-r01-01/telemetry", b"this is not json")

    sqs = boto3.client("sqs")
    msgs = sqs.receive_message(QueueUrl=bridge.queue_url, MaxNumberOfMessages=10)["Messages"]
    assert len(msgs) == 1
    body = json.loads(msgs[0]["Body"])
    assert body["seq"] == 7 and isinstance(body["received_at"], int)

    lines = (tmp_path / "errors.jsonl").read_text().splitlines()
    assert len(lines) == 1
    rec = json.loads(lines[0])
    assert rec["ruleName"] == "iot_ingest_to_sqs" and rec["error"].startswith("JSONParseError")
    assert base64.b64decode(rec["payloadBase64"]) == b"this is not json"
    assert bridge.forwarded == 1 and errors.count == 1


def test_tables_and_threshold_seed_are_idempotent():
    ddb = boto3.client("dynamodb")
    assert len(init_aws.create_tables(ddb)) == 6
    assert init_aws.create_tables(ddb) == []                       # 두 번째는 만들 것 없음
    table = boto3.resource("dynamodb").Table("iot_thresholds")
    assert init_aws.seed_thresholds(table) == 3
    table.update_item(Key={"sensor_type": "temp"}, UpdateExpression="SET crit_high = :v",
                      ExpressionAttributeValues={":v": 40})
    assert init_aws.seed_thresholds(table) == 0                    # 손으로 바꾼 값을 덮어쓰지 않음
    assert table.get_item(Key={"sensor_type": "temp"})["Item"]["crit_high"] == 40
    ttl = ddb.describe_time_to_live(TableName="iot_sensor_readings")["TimeToLiveDescription"]
    assert ttl["AttributeName"] == "expires_at"

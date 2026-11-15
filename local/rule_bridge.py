"""IoT Rule `iot_ingest_to_sqs`를 로컬에서 흉내 내는 브리지 (step1 · step2 전용, AWS에서는 쓰지 않음).

실제 규칙:
    SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry'
    → 액션: SQS iot-ingest-queue
    → 에러 액션: CloudWatch Logs iot-rule-errors

흉내 내는 동작:
  - JSON 객체 → received_at(Unix ms)을 붙여 SQS로 전송
  - JSON이 아님 → 실제 규칙은 SELECT에 * 외의 값이 있어 JSON 파싱이 필요하므로 실패한다.
    SQS로 보내지 않고 에러 로그(JSONL)에 남긴다.
  - SQS 전송 실패 → 실제와 같이 에러 액션(에러 로그)으로
  - 스키마 검증은 하지 않는다 (worker의 일)

사용: source local/env.local.sh && python local/rule_bridge.py
"""

from __future__ import annotations

import argparse
import base64
import json
import logging
import os
import signal
import sys
import threading
import time
from datetime import datetime, timezone
from pathlib import Path

import boto3
import paho.mqtt.client as mqtt
from botocore.exceptions import BotoCoreError, ClientError

RULE_NAME = "iot_ingest_to_sqs"
TOPIC_FILTER = "sensors/+/telemetry"

log = logging.getLogger("rule_bridge")


def transform(payload: bytes, now_ms: int) -> dict:
    """규칙 SQL 적용. 실패하면 ValueError (실제 규칙의 JSONParseError에 해당)."""
    try:
        doc = json.loads(payload)
    except (ValueError, UnicodeDecodeError) as e:
        raise ValueError(f"JSONParseError: {e}") from e
    if not isinstance(doc, dict):
        raise ValueError("JSONParseError: payload is not a JSON object")
    doc["received_at"] = now_ms
    return doc


class ErrorLog:
    """에러 액션 대체: CloudWatch Logs 대신 JSONL 파일."""

    def __init__(self, path: Path):
        self.path = path
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()
        self.count = 0

    def write(self, topic: str, payload: bytes, error: str) -> None:
        record = {
            "time": datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
            "ruleName": RULE_NAME,
            "topic": topic,
            "error": error,
            "payloadBase64": base64.b64encode(payload).decode(),
        }
        with self._lock:
            with self.path.open("a", encoding="utf-8") as fh:
                fh.write(json.dumps(record, ensure_ascii=False) + "\n")
            self.count += 1


class Bridge:
    def __init__(self, queue_name: str, error_log: ErrorLog):
        self.sqs = boto3.client("sqs")
        self.queue_url = self.sqs.get_queue_url(QueueName=queue_name)["QueueUrl"]
        self.errors = error_log
        self.forwarded = 0

    def handle(self, topic: str, payload: bytes) -> None:
        try:
            doc = transform(payload, int(time.time() * 1000))
        except ValueError as e:
            log.warning("규칙 실패 %s: %s", topic, e)
            self.errors.write(topic, payload, str(e))
            return
        try:
            self.sqs.send_message(QueueUrl=self.queue_url, MessageBody=json.dumps(doc, ensure_ascii=False))
            self.forwarded += 1
        except (BotoCoreError, ClientError) as e:
            log.error("SQS 전송 실패 %s: %s", topic, e)
            self.errors.write(topic, payload, f"SQSActionFailed: {e}")


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description="IoT Rule 로컬 대체 (MQTT → SQS)")
    p.add_argument("--error-log", default="out/iot-rule-errors.jsonl")
    args = p.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")

    if not os.getenv("AWS_ENDPOINT_URL"):
        log.error("AWS_ENDPOINT_URL이 비어 있습니다. 이 브리지는 로컬 전용입니다 (source local/env.local.sh)")
        return 2

    try:
        bridge = Bridge(os.getenv("INGEST_QUEUE_NAME", "iot-ingest-queue"), ErrorLog(Path(args.error_log)))
    except (BotoCoreError, ClientError) as e:
        log.error("큐를 찾지 못했습니다. init_aws.py를 먼저 실행하세요: %s", e)
        return 1

    host, port = os.getenv("MQTT_HOST", "localhost"), int(os.getenv("MQTT_PORT", "1883"))
    client = mqtt.Client(callback_api_version=mqtt.CallbackAPIVersion.VERSION2,
                         client_id="iot-rule-bridge", clean_session=False)

    def on_connect(c, userdata, flags, reason_code, properties):
        if reason_code.is_failure:
            log.error("MQTT 연결 거부: %s", reason_code)
            return
        c.subscribe(TOPIC_FILTER, qos=1)
        log.info("구독 시작: %s (브로커 %s:%s) → SQS %s", TOPIC_FILTER, host, port, bridge.queue_url)

    client.on_connect = on_connect
    client.on_message = lambda c, u, msg: bridge.handle(msg.topic, msg.payload)
    client.reconnect_delay_set(1, 30)

    stop = threading.Event()
    signal.signal(signal.SIGINT, lambda *_: stop.set())
    signal.signal(signal.SIGTERM, lambda *_: stop.set())

    client.connect_async(host, port, keepalive=60)
    client.loop_start()
    stop.wait()
    client.disconnect()
    client.loop_stop()
    log.info("종료: SQS 전송 %d건, 규칙 에러 %d건", bridge.forwarded, bridge.errors.count)
    return 0


if __name__ == "__main__":
    sys.exit(main())

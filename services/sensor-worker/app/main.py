"""SQS 소비 루프 + /healthz · /metrics.

실행: python -m app.main  (services/sensor-worker 에서)
"""

from __future__ import annotations

import logging
import os
import signal
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import boto3
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest

from . import metrics
from .config import Settings
from .notifier import Notifier
from .processor import Processor, load_validator
from .store import Store
from .thresholds import ThresholdCache

log = logging.getLogger("sensor_worker")

HEALTHY_IF_POLLED_WITHIN = 90   # 초. long poll(20초)보다 넉넉하게


class Worker:
    def __init__(self, settings: Settings, sqs, processor: Processor):
        self.s = settings
        self.sqs = sqs
        self.processor = processor
        self.queue_url = settings.queue_url or sqs.get_queue_url(QueueName=settings.queue_name)["QueueUrl"]
        self.stop = threading.Event()
        self.last_poll = time.monotonic()

    def healthy(self) -> bool:
        return time.monotonic() - self.last_poll < HEALTHY_IF_POLLED_WITHIN

    def run_once(self) -> int:
        """한 번 받아서 처리. 처리한(지운) 건수를 돌려준다."""
        resp = self.sqs.receive_message(
            QueueUrl=self.queue_url,
            MaxNumberOfMessages=self.s.max_messages,
            WaitTimeSeconds=self.s.wait_seconds,
        )
        self.last_poll = time.monotonic()
        done = []
        for m in resp.get("Messages", []):
            try:
                self.processor.process(m["Body"])
                done.append({"Id": m["MessageId"], "ReceiptHandle": m["ReceiptHandle"]})
            except Exception:
                metrics.FAILURES.inc()
                log.exception("처리 실패 → 지우지 않음 (재전달 예정) message_id=%s", m["MessageId"])
        if done:
            out = self.sqs.delete_message_batch(QueueUrl=self.queue_url, Entries=done)
            for f in out.get("Failed", []):
                log.error("삭제 실패 %s: %s", f.get("Id"), f.get("Message"))
        return len(done)

    def run(self) -> None:
        log.info("시작: 큐 %s", self.queue_url)
        while not self.stop.is_set():
            try:
                self.run_once()
            except Exception:
                log.exception("SQS 수신 실패, 5초 뒤 재시도")
                self.stop.wait(5)
        log.info("종료")


def serve_http(worker: Worker, port: int) -> ThreadingHTTPServer:
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/healthz":
                ok = worker.healthy()
                body, code, ctype = (b"ok" if ok else b"stalled"), (200 if ok else 503), "text/plain"
            elif self.path == "/metrics":
                body, code, ctype = generate_latest(), 200, CONTENT_TYPE_LATEST
            else:
                body, code, ctype = b"not found", 404, "text/plain"
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    threading.Thread(target=server.serve_forever, name="http", daemon=True).start()
    return server


def build(settings: Settings) -> Worker:
    ddb = boto3.resource("dynamodb")
    store = Store(ddb, settings)
    processor = Processor(
        store=store,
        thresholds=ThresholdCache(store.thresholds, settings.threshold_refresh_seconds),
        notifier=Notifier(boto3.client("sns"), settings.alert_topic_arn),
        validator=load_validator(settings.schema_path),
    )
    return Worker(settings, boto3.client("sqs"), processor)


def main() -> int:
    logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"),
                        format="%(asctime)s %(levelname)s %(name)s: %(message)s", stream=sys.stdout)
    try:
        settings = Settings.from_env()
        worker = build(settings)
    except Exception as e:
        log.error("시작 실패: %s", e)
        return 1

    def shutdown(*_):
        log.info("종료 신호: 지금 받은 묶음까지 처리하고 멈춤")
        worker.stop.set()

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)
    server = serve_http(worker, settings.http_port)
    log.info("HTTP :%d (/healthz, /metrics)", settings.http_port)
    worker.run()
    server.shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())

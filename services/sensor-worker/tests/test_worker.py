import json
import sys
import uuid
from decimal import Decimal
from pathlib import Path

import boto3
import pytest
from moto import mock_aws

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "local"))
import init_aws  # noqa: E402

from app.config import Settings  # noqa: E402
from app.main import Worker  # noqa: E402
from app.notifier import Notifier  # noqa: E402
from app.processor import DUPLICATE, INVALID, PROCESSED, STALE, Processor, decide, load_validator  # noqa: E402
from app.store import Store  # noqa: E402
from app.thresholds import CRIT, OK, WARN, ThresholdCache  # noqa: E402

S = "temp-r01-01"
T0 = 1_794_000_000          # 고정 시각(초)


class Clock:
    def __init__(self, t=T0):
        self.t = t

    def __call__(self):
        return self.t


@pytest.fixture
def aws(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", "ap-northeast-2")
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "test")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "test")
    monkeypatch.delenv("AWS_ENDPOINT_URL", raising=False)
    with mock_aws():
        sqs, sns = boto3.client("sqs"), boto3.client("sns")
        r = init_aws.create_resources(sqs, sns, "iot-ingest-queue", "iot-ingest-dlq", "iot-alert-topic")
        r["inbox"] = init_aws.create_alert_inbox(sqs, sns, r["topic_arn"])
        init_aws.create_tables(boto3.client("dynamodb"))
        init_aws.seed_thresholds(boto3.resource("dynamodb").Table("iot_thresholds"))
        yield r


@pytest.fixture
def settings(aws):
    return Settings(queue_name="iot-ingest-queue", queue_url=None, alert_topic_arn=aws["topic_arn"],
                    table_prefix="iot_", schema_path=ROOT / "schema" / "telemetry.v1.json", http_port=0,
                    threshold_refresh_seconds=60, max_messages=10, wait_seconds=0)


class FlakySNS:
    """처음 fail_times번은 실패하는 SNS."""
    def __init__(self, real, fail_times=0):
        self.real, self.fail_times = real, fail_times

    def publish(self, **kw):
        if self.fail_times > 0:
            self.fail_times -= 1
            raise RuntimeError("SNS 일시 장애")
        return self.real.publish(**kw)


@pytest.fixture
def env(aws, settings):
    clock = Clock()
    store = Store(boto3.resource("dynamodb"), settings)
    sns = FlakySNS(boto3.client("sns"))
    proc = Processor(store, ThresholdCache(store.thresholds), Notifier(sns, aws["topic_arn"]),
                     load_validator(settings.schema_path), clock=clock)
    return type("Env", (), {"proc": proc, "store": store, "clock": clock, "sns": sns, "aws": aws})


class Seq:
    def __init__(self):
        self.n = 1_794_000_000_000

    def msg(self, value, sensor=S, typ="temp", unit="C", seq=None, **over):
        self.n += 1
        m = {"v": 1, "msg_id": str(uuid.uuid4()), "sensor_id": sensor, "type": typ, "value": value,
             "unit": unit, "ts": "2026-11-16T00:00:00.000Z", "seq": seq or self.n, "received_at": T0 * 1000}
        m["ts"] = f"2026-11-16T00:{(self.n // 60) % 60:02d}:{self.n % 60:02d}.{self.n % 1000:03d}Z"
        m.update(over)
        return m


def dumps(m):
    return json.dumps(m, default=lambda d: float(d) if isinstance(d, Decimal) else str(d))


def send(env, m):
    return env.proc.process(dumps(m))


def state(env, sensor=S):
    return env.store.state.get_item(Key={"sensor_id": sensor})["Item"]


def inbox(env):
    """로컬 알림 inbox(SNS→SQS)에 온 알림들의 default 본문."""
    sqs = boto3.client("sqs")
    out = []
    while True:
        msgs = sqs.receive_message(QueueUrl=env.aws["inbox"], MaxNumberOfMessages=10).get("Messages", [])
        if not msgs:
            return out
        for m in msgs:
            envelope = json.loads(m["Body"])
            out.append({"subject": envelope.get("Subject"), "payload": json.loads(envelope["Message"])})
            sqs.delete_message(QueueUrl=env.aws["inbox"], ReceiptHandle=m["ReceiptHandle"])


def rows(table):
    return table.scan()["Items"]


# --- decide (순수 함수) ---

@pytest.mark.parametrize("level,count,alert,expected", [
    (OK, 0, OK, None),
    (WARN, 2, OK, None),                        # 아직 n회 미만
    (WARN, 3, OK, ("opened", OK, WARN)),
    (CRIT, 3, OK, ("opened", OK, CRIT)),
    (CRIT, 5, WARN, ("escalated", WARN, CRIT)),
    (WARN, 5, CRIT, None),                      # 완화는 알리지 않음
    (CRIT, 9, CRIT, None),                      # 이미 알림 중
    (OK, 0, CRIT, ("resolved", CRIT, OK)),
])
def test_decide(level, count, alert, expected):
    t = decide(level, count, alert, 3)
    assert (t and (t.event, t.old, t.new)) == expected


# --- 검증 ---

@pytest.mark.parametrize("body", [
    "not json",
    '{"v":1}',
    json.dumps({"v": 1, "msg_id": str(uuid.uuid4()), "sensor_id": S, "type": "temp", "value": 999,
                "unit": "C", "ts": "2026-11-16T00:00:00.000Z", "seq": 5}),
    json.dumps({"v": 1, "msg_id": str(uuid.uuid4()), "sensor_id": S, "type": "temp", "value": 20,
                "unit": "%", "ts": "2026-11-16T00:00:00.000Z", "seq": 5}),
])
def test_invalid_is_dropped_without_writes(env, body):
    assert env.proc.process(body) == INVALID
    assert rows(env.store.readings) == [] and rows(env.store.state) == []


# --- 정상 흐름 ---

def test_normal_writes_state_and_reading(env):
    q = Seq()
    m = q.msg(Decimal("24.5"))
    assert send(env, m) == PROCESSED
    st = state(env)
    assert st["level"] == OK and st["alert_level"] == OK and st["breach_count"] == 0
    assert st["last_seq"] == m["seq"] and st["last_seen"] == T0 * 1000
    r = rows(env.store.readings)
    assert len(r) == 1 and r[0]["expires_at"] == T0 + 3600
    assert inbox(env) == []


def test_spike_does_not_alert(env):
    q = Seq()
    for v in ["24", "35", "24", "24"]:
        send(env, q.msg(Decimal(v)))
    assert inbox(env) == [] and rows(env.store.anomalies) == []


def test_sustained_alerts_once_after_n(env):
    q = Seq()
    for i in range(2):
        send(env, q.msg(Decimal("35")))
    assert inbox(env) == []
    send(env, q.msg(Decimal("35")))             # 3번째
    alerts = inbox(env)
    assert len(alerts) == 1
    p = alerts[0]["payload"]
    assert p["version"] == "1.0" and p["source"] == "custom"
    assert "[CRIT]" in p["content"]["title"] and "33" in p["content"]["description"]
    assert alerts[0]["subject"].startswith("[IoT CRIT] temp-r01-01")
    for _ in range(5):
        send(env, q.msg(Decimal("35")))         # 계속 넘어도 다시 안 보냄
    assert inbox(env) == []
    assert state(env)["alert_level"] == CRIT
    an = rows(env.store.anomalies)
    assert [(a["event"], a["level"], a["notified"]) for a in an] == [("opened", CRIT, True)]
    assert len(rows(env.store.history)) == 1


def test_drift_escalates_then_resolves(env):
    q = Seq()
    for v in ["31", "31", "31"]:                # warn 3회 → opened warn
        send(env, q.msg(Decimal(v)))
    for v in ["34"]:                            # crit (연속 4회째) → escalated
        send(env, q.msg(Decimal(v)))
    send(env, q.msg(Decimal("31")))             # crit→warn: 알리지 않음
    send(env, q.msg(Decimal("24")))             # 정상 → resolved
    titles = [a["payload"]["content"]["title"] for a in inbox(env)]
    assert len(titles) == 3
    assert "[WARN]" in titles[0] and "[CRIT]" in titles[1] and "[RESOLVED]" in titles[2]
    events = sorted(rows(env.store.anomalies), key=lambda a: a["sk"])
    assert [e["event"] for e in events] == ["opened", "escalated", "resolved"]
    assert state(env)["alert_level"] == OK


def test_humidity_low_side(env):
    q = Seq()
    for _ in range(3):
        send(env, q.msg(Decimal("15"), sensor="humidity-r01-01", typ="humidity", unit="%"))
    alerts = inbox(env)
    assert len(alerts) == 1 and "[CRIT]" in alerts[0]["payload"]["content"]["title"]
    assert "20" in alerts[0]["payload"]["content"]["description"]     # crit_low


def test_dedup_suppresses_flapping_within_window(env):
    q = Seq()
    for _ in range(3):
        send(env, q.msg(Decimal("35")))
    send(env, q.msg(Decimal("24")))             # resolved
    for _ in range(3):
        send(env, q.msg(Decimal("35")))         # 5분 안에 다시 crit
    titles = [a["payload"]["content"]["title"] for a in inbox(env)]
    assert len(titles) == 2                     # opened, resolved만. 두 번째 opened는 생략
    assert state(env)["alert_level"] == CRIT    # 수준은 반영
    last = sorted(rows(env.store.anomalies), key=lambda a: a["sk"])[-1]
    assert last["event"] == "opened" and last["notified"] is False

    env.clock.t += 301                          # 5분 지나면 다시 보냄
    send(env, q.msg(Decimal("24")))
    for _ in range(3):
        send(env, q.msg(Decimal("35")))
    titles = [a["payload"]["content"]["title"] for a in inbox(env)]
    assert len(titles) == 2 and "[RESOLVED]" in titles[0] and "[CRIT]" in titles[1]


# --- 순서 · 중복 · 재전달 ---

def test_stale_message_ignored_but_history_kept(env):
    q = Seq()
    new = q.msg(Decimal("24"))
    old = q.msg(Decimal("35"), seq=new["seq"] - 10)
    send(env, new)
    assert send(env, old) == STALE
    assert state(env)["last_seq"] == new["seq"] and state(env)["breach_count"] == 0
    assert len(rows(env.store.readings)) == 2


def test_duplicate_counts_once(env):
    q = Seq()
    m = q.msg(Decimal("35"))
    assert send(env, m) == PROCESSED
    assert send(env, m) == DUPLICATE
    assert state(env)["breach_count"] == 1
    assert len(rows(env.store.readings)) == 1


def test_sns_failure_then_redelivery_still_alerts(env):
    q = Seq()
    send(env, q.msg(Decimal("35")))
    send(env, q.msg(Decimal("35")))
    third = q.msg(Decimal("35"))
    env.sns.fail_times = 1
    with pytest.raises(RuntimeError):
        send(env, third)                        # 상태는 갱신됐지만 알림 실패 → 예외 → SQS 재전달
    assert inbox(env) == [] and state(env)["alert_level"] == OK
    assert send(env, third) == DUPLICATE        # 재전달: 같은 msg_id → 저장된 상태로 다시 판단
    assert len(inbox(env)) == 1 and state(env)["alert_level"] == CRIT


def test_burst_same_ms_keeps_every_reading(env):
    q = Seq()
    for _ in range(5):
        send(env, q.msg(Decimal("24"), ts="2026-11-16T00:00:00.000Z"))   # 같은 측정 시각
    assert len(rows(env.store.readings)) == 5


def test_unknown_type_without_threshold_is_ok(env):
    q = Seq()
    for _ in range(3):
        assert send(env, q.msg(Decimal("50"), sensor="vibration-r01-01", typ="vibration", unit="mm/s")) == PROCESSED
    assert inbox(env) == []


# --- SQS 루프 ---

def test_worker_deletes_processed_and_keeps_failed(env, settings):
    sqs = boto3.client("sqs")
    url = sqs.get_queue_url(QueueName="iot-ingest-queue")["QueueUrl"]
    q = Seq()
    sqs.send_message(QueueUrl=url, MessageBody=dumps(q.msg(Decimal("24"))))
    sqs.send_message(QueueUrl=url, MessageBody="not json")

    class Boom:
        def process(self, body):
            raise RuntimeError("DynamoDB 장애")

    w = Worker(settings, sqs, env.proc)
    assert w.run_once() == 2                     # 정상 1 + invalid 1 → 둘 다 삭제
    sqs.send_message(QueueUrl=url, MessageBody=dumps(q.msg(Decimal("24"))))
    w_fail = Worker(settings, sqs, Boom())
    assert w_fail.run_once() == 0                # 일시적 실패 → 지우지 않음
    attrs = sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["ApproximateNumberOfMessagesNotVisible"])
    assert attrs["Attributes"]["ApproximateNumberOfMessagesNotVisible"] == "1"
    assert w.healthy()

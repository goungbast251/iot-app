"""환경 변수 설정. AWS 연결 대상은 boto3 표준 변수(AWS_ENDPOINT_URL, AWS_REGION 등)를 그대로 쓴다."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

# 레포 안에서 실행할 때의 기본 위치 (컨테이너에서는 SCHEMA_PATH로 지정).
# 컨테이너(/app/app/config.py)처럼 폴더가 얕으면 parents[3]이 없으므로 그때는 /app/schema
_HERE = Path(__file__).resolve()
_DEFAULT_SCHEMA = (_HERE.parents[3] if len(_HERE.parents) > 3 else Path("/app")) / "schema" / "telemetry.v1.json"


@dataclass(frozen=True)
class Settings:
    queue_name: str
    queue_url: str | None
    alert_topic_arn: str
    table_prefix: str
    schema_path: Path
    http_port: int
    threshold_refresh_seconds: float
    max_messages: int
    wait_seconds: int

    def table(self, name: str) -> str:
        return f"{self.table_prefix}{name}"

    @classmethod
    def from_env(cls) -> "Settings":
        topic = os.getenv("ALERT_TOPIC_ARN")
        if not topic:
            raise ValueError("ALERT_TOPIC_ARN이 필요합니다")
        return cls(
            queue_name=os.getenv("INGEST_QUEUE_NAME", "iot-ingest-queue"),
            queue_url=os.getenv("INGEST_QUEUE_URL") or None,
            alert_topic_arn=topic,
            table_prefix=os.getenv("TABLE_PREFIX", "iot_"),
            schema_path=Path(os.getenv("SCHEMA_PATH", str(_DEFAULT_SCHEMA))),
            http_port=int(os.getenv("WORKER_HTTP_PORT", "8080")),
            threshold_refresh_seconds=float(os.getenv("THRESHOLD_REFRESH_SECONDS", "60")),
            max_messages=int(os.getenv("SQS_MAX_MESSAGES", "10")),
            wait_seconds=int(os.getenv("SQS_WAIT_SECONDS", "20")),
        )

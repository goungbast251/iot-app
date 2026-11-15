"""환경 변수 설정. AWS 연결 대상은 boto3 표준 변수(AWS_ENDPOINT_URL 등)를 그대로 쓴다."""

from __future__ import annotations

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    table_prefix: str = "iot_"
    stale_after_seconds: int = 15        # 5초 주기 × 3번 못 받으면 지연
    offline_after_seconds: int = 60      # 1분 동안 못 받으면 응답 없음
    max_readings_minutes: int = 60       # 이력 TTL이 1시간이라 그 이상은 의미 없음
    max_hours: int = 72
    cors_origins: tuple[str, ...] = ()   # 로컬 개발용 (예: http://localhost:5173). 운영은 같은 ALB라 필요 없음

    def table(self, name: str) -> str:
        return f"{self.table_prefix}{name}"

    @classmethod
    def from_env(cls) -> "Settings":
        origins = tuple(o.strip() for o in os.getenv("CORS_ORIGINS", "").split(",") if o.strip())
        return cls(
            table_prefix=os.getenv("TABLE_PREFIX", "iot_"),
            stale_after_seconds=int(os.getenv("STALE_AFTER_SECONDS", "15")),
            offline_after_seconds=int(os.getenv("OFFLINE_AFTER_SECONDS", "60")),
            cors_origins=origins,
        )

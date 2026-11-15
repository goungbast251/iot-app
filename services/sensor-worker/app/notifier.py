"""SNS 알림. 한 메시지에 받는 곳별 본문을 넣는다 (MessageStructure=json).

- default: Amazon Q Developer in chat applications 사용자 정의 알림 형식 → Slack
  (version "1.0", source "custom", content.title/description, textType client-markdown)
- email:   한국어 문장
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from decimal import Decimal

TYPE_KO = {"temp": "온도", "humidity": "습도", "power": "전력", "vibration": "진동", "leak": "누수"}
LEVEL_KO = {"warn": "경고", "crit": "위험"}
EMOJI = {"opened": {"warn": ":warning:", "crit": ":red_circle:"}, "escalated": {"crit": ":red_circle:"},
         "resolved": {"ok": ":white_check_mark:"}}


@dataclass(frozen=True)
class Alert:
    event: str              # opened / escalated / resolved
    level: str              # 새 알림 수준 (resolved면 ok)
    prev_level: str
    sensor_id: str
    sensor_type: str
    unit: str
    value: Decimal
    limit: Decimal | None
    consecutive_n: int
    ts: str                 # 측정 시각 (센서 기준, UTC)

    @property
    def rack(self) -> str:
        parts = self.sensor_id.split("-")
        return parts[1] if len(parts) == 3 else "?"

    def subject(self) -> str:
        tag = "RESOLVED" if self.event == "resolved" else self.level.upper()
        return f"[IoT {tag}] {self.sensor_id} {self.value}{self.unit}"[:100]   # SNS 이메일 제목 100자 제한

    def sentence(self) -> str:
        who = f"랙 {self.rack} {TYPE_KO.get(self.sensor_type, self.sensor_type)} 센서({self.sensor_id})"
        if self.event == "resolved":
            return f"{who}가 {self.value}{self.unit}로 정상 범위로 돌아왔습니다. (이전 수준: {LEVEL_KO.get(self.prev_level, self.prev_level)})"
        verb = "더 나빠져 " if self.event == "escalated" else ""
        return (f"{who}가 {verb}{self.value}{self.unit}로 {LEVEL_KO[self.level]} 기준({self.limit}{self.unit})을 "
                f"{self.consecutive_n}회 연속 넘었습니다.")

    def chat_payload(self) -> dict:
        emoji = EMOJI.get(self.event, {}).get(self.level, ":bell:")
        tag = "RESOLVED" if self.event == "resolved" else self.level.upper()
        return {
            "version": "1.0",
            "source": "custom",
            "content": {
                "textType": "client-markdown",
                "title": f"{emoji} [{tag}] {self.sensor_id} {self.value}{self.unit}",
                "description": f"{self.sentence()}\n측정 시각(UTC): `{self.ts}`",
                "keywords": [self.sensor_type, f"rack-{self.rack}", tag],
            },
            "metadata": {"threadId": self.sensor_id},   # 같은 센서 알림은 한 스레드로
        }

    def email_body(self) -> str:
        return f"{self.sentence()}\n\n센서: {self.sensor_id}\n측정 시각(UTC): {self.ts}\n"


class Notifier:
    def __init__(self, sns, topic_arn: str):
        self.sns = sns
        self.topic_arn = topic_arn

    def publish(self, alert: Alert) -> str:
        message = {
            "default": json.dumps(alert.chat_payload(), ensure_ascii=False, default=str),
            "email": alert.email_body(),
        }
        out = self.sns.publish(
            TopicArn=self.topic_arn,
            Subject=alert.subject(),
            MessageStructure="json",
            Message=json.dumps(message, ensure_ascii=False),
        )
        return out["MessageId"]

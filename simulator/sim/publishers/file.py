from __future__ import annotations

import json
import threading
from pathlib import Path

from .base import Publisher


class FilePublisher(Publisher):
    """JSONL 파일: {"topic": ..., "payload": "<원문 문자열>"} 한 줄씩.

    payload를 원문 문자열로 남기므로 잘못된 JSON(invalid 시나리오)도 그대로 재생할 수 있다.
    worker 테스트 입력으로 재사용 가능.
    """

    def __init__(self, path: str | Path):
        self.path = Path(path)
        self._fh = None
        self._lock = threading.Lock()

    def connect(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._fh = self.path.open("a", encoding="utf-8")

    def publish(self, topic: str, payload: bytes) -> None:
        record = {"topic": topic, "payload": payload.decode("utf-8", errors="replace")}
        with self._lock:
            self._fh.write(json.dumps(record, ensure_ascii=False) + "\n")
            self._fh.flush()

    def close(self) -> None:
        if self._fh:
            self._fh.close()
            self._fh = None

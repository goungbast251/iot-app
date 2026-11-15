from __future__ import annotations

import sys
import threading

from .base import Publisher


class StdoutPublisher(Publisher):
    """터미널 출력: `<topic> <payload>` 한 줄씩."""

    def __init__(self, stream=None):
        self.stream = stream or sys.stdout
        self._lock = threading.Lock()

    def publish(self, topic: str, payload: bytes) -> None:
        line = f"{topic} {payload.decode('utf-8', errors='replace')}\n"
        with self._lock:
            self.stream.write(line)
            self.stream.flush()

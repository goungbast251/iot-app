from __future__ import annotations

from abc import ABC, abstractmethod


class Publisher(ABC):
    """발행 대상 인터페이스. 단계(step1~4)가 바뀌어도 시뮬레이터 본체는 그대로 둔다."""

    def connect(self) -> None:  # noqa: B027 - 필요한 구현체만 재정의
        pass

    @abstractmethod
    def publish(self, topic: str, payload: bytes) -> None: ...

    def close(self) -> None:  # noqa: B027
        pass

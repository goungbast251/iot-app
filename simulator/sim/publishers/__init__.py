from __future__ import annotations

from .base import Publisher


def create(kind: str, *, file_path: str | None = None) -> Publisher:
    """--publisher 값으로 구현체를 만든다. mqtt는 paho가 필요할 때만 import."""
    if kind == "stdout":
        from .stdout import StdoutPublisher

        return StdoutPublisher()
    if kind == "file":
        from .file import FilePublisher

        return FilePublisher(file_path or "out/messages.jsonl")
    if kind == "mqtt":
        from ..config import MqttSettings
        from .mqtt import MqttPublisher

        return MqttPublisher(MqttSettings.from_env())
    raise ValueError(f"알 수 없는 publisher: {kind}")


__all__ = ["Publisher", "create"]
